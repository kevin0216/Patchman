//! r42: the session's audio cache. YouTube songs of the queue that is playing are kept on the
//! Walkman's own storage while that queue lasts: the song playing is written as it is fetched (one
//! download: http.rs hands each chunk on in order, then fetches the rest of the song for the cache
//! once the playback buffer is full), and the next songs of the queue are fetched ahead
//! (`spawn_prefetch`). Going back, repeat and next then play from the file: no YouTube request, no
//! solve (jsc.rs), no download. The audio itself is kept, never a stream address (YouTube's expire).
//!
//! Where: /contents/.nextman-cache (NETPLAY_CACHE overrides it), the internal storage's FAT
//! partition (11 GB free on the owner's), not RAM. Only while /contents is mounted (a computer
//! may have it); every file is opened for one read or one write and closed again, so nothing of
//! netplayd's keeps /contents from being unmounted. Names are the video id in hex (FAT does not
//! tell "aB" from "Ab") with ".nmc" (not a music file to Sony's media scanner); ".part" until
//! complete. A song is used only when complete: its length on disk is YouTube's content length.
//! Flash wear: each song is written once, in order (FAT has no sparse files: a write past the end
//! would write zeros first), and a song interrupted is resumed from where it stopped.
//!
//! How long: from netplayd's start (the folder is emptied then) while the queue stays the same.
//! A new queue keeps only its own songs (playing on from Up next keeps them all; another album or
//! radio drops the rest), and a song removed from Up next goes. Size: `cap` (netplay.conf
//! cache_mb=, 512 MB by default), the song used longest ago out first, and never past the free
//! space less FREE_FLOOR: a song that would leave less free is not kept (it plays from the network
//! as before). Always on (owner: no switch; the first r42 builds' Up next switch is gone).
//!
//! DLNA is not cached: its songs come from the owner's own network, quickly and without expiring
//! addresses or solves, and a controller manages its own queue; caching them would only wear the
//! flash.

use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

pub const DEFAULT_DIR: &str = "/contents/.nextman-cache";
/// the storage the folder must be on (its mount), unless NETPLAY_CACHE names another folder
const MOUNT: &str = "/contents";
pub const DEFAULT_CAP_MB: u64 = 512;
/// never fill the owner's storage: this much stays free
const FREE_FLOOR: u64 = 512 * 1024 * 1024;
/// the songs after the current one fetched ahead
pub const AHEAD: usize = 2;

/// What a cached song plays with, from its stream (yt::Stream): the player needs no YouTube request
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Meta {
    pub mime: String,
    pub title: String,
    pub author: String,
    pub seconds: u32,
    pub th: String,
    pub loudness_db: f64,
}

impl Meta {
    pub fn of(s: &crate::yt::Stream) -> Meta {
        Meta { mime: s.mime.clone(), title: s.title.clone(), author: s.author.clone(), seconds: s.seconds, th: s.th.clone(), loudness_db: s.loudness_db }
    }
    /// YouTube's normalisation for the meter (yt::Stream::meter_gain)
    pub fn meter_gain(&self) -> f64 {
        if self.loudness_db > 0.0 { -((self.loudness_db * 10.0).round() / 10.0) } else { 0.0 }
    }
}

#[derive(Debug)]
struct Entry {
    key: String,
    /// the song's length (YouTube's content length)
    len: u64,
    /// bytes on disk, from the start
    written: u64,
    meta: Meta,
    used: u64,
    /// the writer's token while one writes (0: none)
    writer: u64,
}

#[derive(Default)]
struct Inner {
    entries: Vec<Entry>,
    clock: u64,
    tokens: u64,
}

pub struct AudioCache {
    dir: PathBuf,
    /// the folder must be on a mounted storage (the default folder: /contents)
    mount: Option<PathBuf>,
    pub enabled: AtomicBool,
    cap: AtomicU64,
    inner: Mutex<Inner>,
    /// the folder emptied in this run (at start, or at the first song kept if /contents was not
    /// mounted then)
    emptied: AtomicBool,
}

/// A complete song in the cache
#[derive(Clone, Debug)]
pub struct Hit {
    pub path: PathBuf,
    pub len: u64,
    pub meta: Meta,
}

pub fn valid_key(k: &str) -> bool {
    !k.is_empty() && k.len() <= 64 && k.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

fn hex(k: &str) -> String {
    k.bytes().map(|b| format!("{b:02x}")).collect()
}

impl AudioCache {
    /// The cache in `dir` (NETPLAY_CACHE, else DEFAULT_DIR on /contents); nothing is touched yet
    pub fn from_env() -> AudioCache {
        match std::env::var("NETPLAY_CACHE") {
            Ok(d) if !d.is_empty() => AudioCache::new(d.into(), None),
            _ => AudioCache::new(DEFAULT_DIR.into(), Some(MOUNT.into())),
        }
    }

    pub fn new(dir: PathBuf, mount: Option<PathBuf>) -> AudioCache {
        AudioCache { dir, mount, enabled: AtomicBool::new(true), cap: AtomicU64::new(DEFAULT_CAP_MB << 20), inner: Mutex::new(Inner::default()), emptied: AtomicBool::new(false) }
    }

    pub fn set_cap_mb(&self, mb: u64) {
        self.cap.store(mb.clamp(64, 8192) << 20, Ordering::SeqCst);
    }

    pub fn cap_mb(&self) -> u64 {
        self.cap.load(Ordering::SeqCst) >> 20
    }

    /// On or off; off empties it
    pub fn set_enabled(&self, on: bool) {
        self.enabled.store(on, Ordering::SeqCst);
        if !on {
            self.clear();
        }
    }

    fn final_path(&self, key: &str) -> PathBuf {
        self.dir.join(format!("{}.nmc", hex(key)))
    }

    fn part_path(&self, key: &str) -> PathBuf {
        self.dir.join(format!("{}.part", hex(key)))
    }

    /// Whether the folder's storage is there: /contents mounted (not the bare mount point on the
    /// system partition, which is what is left while a computer has it)
    fn mounted(&self) -> bool {
        let Some(m) = &self.mount else { return true };
        #[cfg(target_os = "linux")]
        {
            use std::os::unix::fs::MetadataExt;
            match (std::fs::metadata(m), std::fs::metadata("/")) {
                (Ok(a), Ok(b)) => a.dev() != b.dev(),
                _ => false,
            }
        }
        #[cfg(not(target_os = "linux"))]
        {
            m.is_dir()
        }
    }

    /// On and its storage there
    pub fn usable(&self) -> bool {
        self.enabled.load(Ordering::SeqCst) && self.mounted()
    }

    /// At netplayd's start: the folder made and emptied (songs of an earlier run are not kept)
    pub fn start(&self) {
        if !self.mounted() {
            return;
        }
        if self.enabled.load(Ordering::SeqCst) {
            let _ = std::fs::create_dir_all(&self.dir);
        }
        self.clear();
    }

    /// Everything out, files too
    pub fn clear(&self) {
        let mut g = self.inner.lock().unwrap();
        g.entries.clear();
        drop(g);
        if !self.mounted() {
            return;
        }
        self.emptied.store(true, Ordering::SeqCst);
        for e in std::fs::read_dir(&self.dir).into_iter().flatten().flatten() {
            let n = e.file_name();
            let n = n.to_string_lossy();
            if n.ends_with(".nmc") || n.ends_with(".part") {
                let _ = std::fs::remove_file(e.path());
            }
        }
    }

    fn remove_files(&self, key: &str) {
        let _ = std::fs::remove_file(self.final_path(key));
        let _ = std::fs::remove_file(self.part_path(key));
    }

    /// A new queue (or one changed): only its songs are kept
    pub fn retain(&self, keys: &[String]) {
        let mut gone = vec![];
        {
            let mut g = self.inner.lock().unwrap();
            g.entries.retain(|e| {
                let keep = keys.iter().any(|k| *k == e.key);
                if !keep {
                    gone.push(e.key.clone());
                }
                keep
            });
        }
        for k in gone {
            self.remove_files(&k);
        }
    }

    /// The song `key` if it is complete (its file's length checked); a broken entry is dropped
    pub fn hit(&self, key: &str) -> Option<Hit> {
        if !valid_key(key) || !self.usable() {
            return None;
        }
        let mut g = self.inner.lock().unwrap();
        g.clock += 1;
        let clock = g.clock;
        let i = g.entries.iter().position(|e| e.key == key)?;
        let e = &mut g.entries[i];
        if e.written != e.len || e.writer != 0 {
            return None;
        }
        let path = self.final_path(key);
        if std::fs::metadata(&path).map(|m| m.len()).ok() != Some(e.len) {
            g.entries.remove(i);
            drop(g);
            self.remove_files(key);
            return None;
        }
        e.used = clock;
        Some(Hit { path, len: e.len, meta: e.meta.clone() })
    }

    /// a writer has it now (the prefetch, which stops at its next range once the song loads)
    pub fn writing(&self, key: &str) -> bool {
        self.inner.lock().unwrap().entries.iter().any(|e| e.key == key && e.writer != 0)
    }

    pub fn is_complete(&self, key: &str) -> bool {
        self.inner.lock().unwrap().entries.iter().any(|e| e.key == key && e.written == e.len && e.writer == 0)
    }

    /// A song that cannot be played from its file (it did not open): out
    pub fn forget(&self, key: &str) {
        self.inner.lock().unwrap().entries.retain(|e| e.key != key);
        self.remove_files(key);
    }

    /// (complete songs, MB on disk) for state.json
    pub fn stats(&self) -> (usize, u64) {
        let g = self.inner.lock().unwrap();
        (g.entries.iter().filter(|e| e.written == e.len).count(), g.entries.iter().map(|e| e.written).sum::<u64>() >> 20)
    }

    /// r42: a song being written now (the one playing as it is fetched, or one fetched ahead): the
    /// status bar's activity mark shows meanwhile (state.json `caching`)
    pub fn busy(&self) -> bool {
        self.inner.lock().unwrap().entries.iter().any(|e| e.writer != 0 && e.written < e.len)
    }

    fn free_bytes(&self) -> Option<u64> {
        let c = std::ffi::CString::new(self.dir.as_os_str().to_string_lossy().as_bytes()).ok()?;
        let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(c.as_ptr(), &mut s) } != 0 {
            return None;
        }
        Some(s.f_bavail as u64 * s.f_frsize as u64)
    }

    /// Start (or resume) writing the song `key` of `len` bytes; None when it is not to be cached
    /// (off, no storage, too big, no room, complete already or being written). Room is made by
    /// dropping the songs used longest ago (not one being written).
    pub fn begin(self: &Arc<Self>, key: &str, len: u64, meta: &Meta) -> Option<Writer> {
        if !valid_key(key) || len == 0 || !self.usable() || len > self.cap.load(Ordering::SeqCst) {
            return None;
        }
        if !self.emptied.load(Ordering::SeqCst) {
            self.clear();   // (an earlier run's songs, /contents not mounted at start)
        }
        let cap = self.cap.load(Ordering::SeqCst);
        let mut gone = vec![];
        let (token, written) = {
            let mut g = self.inner.lock().unwrap();
            let mut written = 0;
            if let Some(i) = g.entries.iter().position(|e| e.key == key) {
                let e = &g.entries[i];
                if e.writer != 0 || e.written == e.len && e.len == len {
                    return None;
                }
                if e.len == len && e.meta.mime == meta.mime {
                    written = e.written;   // resumed: the same stream
                } else {
                    gone.push(g.entries.remove(i).key);
                }
            }
            // room: what the entries take when complete, this one included
            let mut room = true;
            loop {
                let total: u64 = g.entries.iter().filter(|e| e.key != key).map(|e| e.len).sum::<u64>() + len;
                if total <= cap {
                    break;
                }
                match g.entries.iter().enumerate().filter(|(_, e)| e.writer == 0 && e.key != key).min_by_key(|(_, e)| e.used).map(|(i, _)| i) {
                    Some(old) => gone.push(g.entries.remove(old).key),
                    None => { room = false; break; }
                }
            }
            if !room {
                drop(g);
                for k in gone {
                    self.remove_files(&k);
                }
                return None;
            }
            g.tokens += 1;
            g.clock += 1;
            let (token, clock) = (g.tokens, g.clock);
            match g.entries.iter_mut().find(|e| e.key == key) {
                Some(e) => { e.writer = token; e.used = clock; }
                None => g.entries.push(Entry { key: key.to_string(), len, written: 0, meta: meta.clone(), used: clock, writer: token }),
            }
            (token, written)
        };
        for k in gone {
            self.remove_files(&k);
        }
        let need = len - written + FREE_FLOOR;
        let start = || -> io::Result<()> {
            std::fs::create_dir_all(&self.dir)?;
            if self.free_bytes().map_or(false, |f| f < need) {
                return Err(io::Error::new(io::ErrorKind::Other, "no room"));
            }
            if written == 0 {
                std::fs::File::create(self.part_path(key))?;
            } else if std::fs::metadata(self.part_path(key))?.len() != written {
                return Err(io::Error::new(io::ErrorKind::Other, "partial file changed"));
            }
            Ok(())
        };
        if let Err(e) = start() {
            eprintln!("[netplayd] cache: not kept ({e})");
            self.inner.lock().unwrap().entries.retain(|x| x.key != key);
            self.remove_files(key);
            return None;
        }
        Some(Writer { cache: self.clone(), key: key.to_string(), token, len, written, done: false, dead: false })
    }

    /// whether the writer `token` still owns `key` (not dropped by retain, clear or forget)
    fn owns(&self, key: &str, token: u64) -> bool {
        self.inner.lock().unwrap().entries.iter().any(|e| e.key == key && e.writer == token)
    }
}

/// A song being written, in order from its start: `append` takes the bytes at `written` (others
/// are not taken); complete, the file is renamed and the song can be played from it.
pub struct Writer {
    cache: Arc<AudioCache>,
    key: String,
    token: u64,
    len: u64,
    written: u64,
    done: bool,
    dead: bool,
}

impl Writer {
    pub fn len(&self) -> u64 {
        self.len
    }
    /// bytes on disk, from the start
    pub fn written(&self) -> u64 {
        self.written
    }
    pub fn done(&self) -> bool {
        self.done
    }
    /// still writing (not complete, not given up)
    pub fn open(&self) -> bool {
        !self.done && !self.dead
    }

    /// Given up: the entry and its file go
    pub fn abort(&mut self) {
        if self.dead || self.done {
            return;
        }
        self.dead = true;
        let owned = self.cache.owns(&self.key, self.token);
        if owned {
            self.cache.inner.lock().unwrap().entries.retain(|e| e.key != self.key);
            self.cache.remove_files(&self.key);
        }
    }

    /// The bytes at `at` written if they are the next ones; true when taken
    pub fn append(&mut self, at: u64, data: &[u8]) -> bool {
        if !self.open() || at != self.written || data.is_empty() || at + data.len() as u64 > self.len {
            return false;
        }
        if !self.cache.owns(&self.key, self.token) || !self.cache.mounted() {
            self.dead = true;
            return false;
        }
        let part = self.cache.part_path(&self.key);
        let r = std::fs::OpenOptions::new().append(true).open(&part).and_then(|mut f| f.write_all(data));
        if let Err(e) = r {
            eprintln!("[netplayd] cache: write failed ({e})");
            self.abort();
            return false;
        }
        self.written += data.len() as u64;
        let complete = self.written == self.len;
        if complete {
            let fin = self.cache.final_path(&self.key);
            let ok = std::fs::metadata(&part).map(|m| m.len()).ok() == Some(self.len) && std::fs::rename(&part, &fin).is_ok();
            if !ok {
                self.abort();
                return false;
            }
            self.done = true;
        }
        let mut g = self.cache.inner.lock().unwrap();
        if let Some(e) = g.entries.iter_mut().find(|e| e.key == self.key && e.writer == self.token) {
            e.written = self.written;
            if complete {
                e.writer = 0;
            }
        }
        true
    }

    /// `n` bytes at `at` from what is written (the song played back from its own file)
    pub fn read(&self, at: u64, n: u64) -> io::Result<Vec<u8>> {
        if at + n > self.written {
            return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "not written"));
        }
        let path = if self.done { self.cache.final_path(&self.key) } else { self.cache.part_path(&self.key) };
        read_at(&path, at, n as usize)
    }
}

impl Drop for Writer {
    /// a song not complete stays as far as it got, to be resumed (it counts towards the cap)
    fn drop(&mut self) {
        if self.done || self.dead {
            return;
        }
        let mut g = self.cache.inner.lock().unwrap();
        if let Some(e) = g.entries.iter_mut().find(|e| e.key == self.key && e.writer == self.token) {
            e.writer = 0;
            e.written = self.written;
        }
    }
}

fn read_at(path: &Path, at: u64, n: usize) -> io::Result<Vec<u8>> {
    use std::os::unix::fs::FileExt;
    let f = std::fs::File::open(path)?;
    let mut v = vec![0u8; n];
    let mut got = 0;
    while got < n {
        let k = f.read_at(&mut v[got..], at + got as u64)?;
        if k == 0 {
            return Err(io::Error::new(io::ErrorKind::UnexpectedEof, "short file"));
        }
        got += k;
    }
    Ok(v)
}

/// A cached song as the decoder's byte source. The file is opened for each read and closed again
/// (a read is 64 KiB: one every two seconds at 256 kbit/s), so /contents can always be unmounted.
pub struct FileSource {
    path: PathBuf,
    pos: u64,
    len: u64,
}

impl FileSource {
    pub fn new(hit: &Hit) -> FileSource {
        FileSource { path: hit.path.clone(), pos: 0, len: hit.len }
    }
}

impl Read for FileSource {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if self.pos >= self.len || out.is_empty() {
            return Ok(0);
        }
        use std::os::unix::fs::FileExt;
        let n = out.len().min((self.len - self.pos) as usize);
        let f = std::fs::File::open(&self.path)?;
        let k = f.read_at(&mut out[..n], self.pos)?;
        self.pos += k as u64;
        Ok(k)
    }
}

impl Seek for FileSource {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let new = match to {
            SeekFrom::Start(n) => n as i64,
            SeekFrom::Current(d) => self.pos as i64 + d,
            SeekFrom::End(d) => self.len as i64 + d,
        };
        if new < 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "before start"));
        }
        self.pos = new as u64;
        Ok(self.pos)
    }
}

impl symphonia::core::io::MediaSource for FileSource {
    fn is_seekable(&self) -> bool {
        true
    }
    fn byte_len(&self) -> Option<u64> {
        Some(self.len)
    }
}

/// The songs to fetch ahead: the next AHEAD YouTube songs after `idx` in play order (the queue's
/// order: shuffle reorders the queue itself), round to the start with repeat all; not `idx` itself.
pub fn ahead(queue: &[crate::player::QItem], idx: usize, repeat_all: bool, n: usize) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    let len = queue.len();
    for k in 1..=len {
        if out.len() >= n {
            break;
        }
        let j = idx + k;
        if j >= len && !repeat_all {
            break;
        }
        let it = &queue[j % len];
        if j % len == idx {
            break;
        }
        if it.src == "yt" && valid_key(&it.v) && !out.contains(&it.v) {
            out.push(it.v.clone());
        }
    }
    out
}

/// Fetching ahead: while the song playing plays from its complete file (so its own download is
/// over and nothing else of netplayd's uses the network), the next songs of the queue are fetched
/// one at a time, a 256 KiB range at most every PACE (about 1 MB/s: Wi-Fi shares its 2.4 GHz
/// radio with Bluetooth, and wifid's move to 5 GHz is not always possible), each chunk only while
/// that still holds. A signed-in song needs a solve first: only with PREFETCH_EXTRA_KIB more to
/// spare than a song's solve (jsc.rs). YouTube refusing (its bot check) ends fetching ahead for
/// 15 minutes; it never makes the player's own requests wait.
pub fn spawn_prefetch(yt: Arc<crate::yt::Client>, sh: Arc<crate::player::Shared>) {
    std::thread::Builder::new()
        .name("prefetch".into())
        .stack_size(256 * 1024)
        .spawn(move || prefetch_loop(yt, sh))
        .ok();
}

const PACE: Duration = Duration::from_millis(250);
/// r44 (owner's request: fewer wake-ups): how often it looks whether to fetch ahead (was every
/// second; a song plays SETTLE_SECS before anything is fetched anyway)
const LOOK: Duration = Duration::from_secs(5);
/// a song plays this long before anything is fetched ahead (a skip right away fetches nothing)
const SETTLE_SECS: f64 = 8.0;

/// what the prefetch may do now, read from the player's state: (the current key, the songs ahead)
fn prefetch_moment(sh: &crate::player::Shared) -> Option<(String, Vec<String>)> {
    let (st, src, pos, idx, repeat) = {
        let s = sh.state.lock().unwrap();
        (s.st.clone(), s.src.clone(), s.pos, s.idx, s.repeat)
    };
    if st != "playing" || src != "yt" || pos < SETTLE_SECS || !sh.cache.usable() {
        return None;
    }
    let q = sh.queue.lock().unwrap();
    let cur = q.get(idx).filter(|it| it.src == "yt").map(|it| it.v.clone())?;
    // r46: a downloaded song (offline.rs) plays from its file too
    if !sh.cache.is_complete(&cur) && !crate::offline::store().has(&cur) {
        return None;   // the song playing still downloads (or is not kept): nothing in parallel
    }
    // r46: nor while a download fetches (one download at a time over the Walkman's radio), and not
    // the songs downloaded
    if crate::offline::store().fetching() {
        return None;
    }
    let targets = ahead(&q, idx, repeat == 2, AHEAD).into_iter().filter(|k| !crate::offline::store().has(k)).collect();
    Some((cur, targets))
}

fn prefetch_loop(yt: Arc<crate::yt::Client>, sh: Arc<crate::player::Shared>) {
    let mut blocked_until: Option<Instant> = None;
    // songs that would not come: (key, tries)
    let mut failed: Vec<(String, u32)> = vec![];
    loop {
        std::thread::sleep(LOOK);
        if blocked_until.map_or(false, |t| Instant::now() < t) {
            continue;
        }
        let Some((_, targets)) = prefetch_moment(&sh) else { continue };
        failed.retain(|(k, _)| targets.contains(k));
        let Some(key) = targets.into_iter().find(|k| !sh.cache.is_complete(k) && failed.iter().all(|(f, n)| f != k || *n < 2)) else { continue };
        let signed = yt.signed_in();
        if signed && !crate::jsc::prefetch_memory_ok() {
            continue;
        }
        // r45: nothing fetched ahead while YouTube refuses the sign-in (yt.rs set_refused)
        if signed && yt.refused.load(std::sync::atomic::Ordering::SeqCst) {
            continue;
        }
        let stream = if signed { yt.stream_tv(&key) } else { yt.stream(&key) };
        let s = match stream {
            Ok(s) if s.length > 0 => s,
            Ok(_) => { note_failure(&mut failed, &key); continue; }
            Err(e) => {
                let l = e.to_lowercase();
                if l.contains("not a bot") || l.contains("sign in to confirm") || l.contains("http 403") {
                    eprintln!("[netplayd] prefetch: youtube refused; not fetching ahead for 15 min");
                    blocked_until = Some(Instant::now() + Duration::from_secs(15 * 60));
                } else if e != crate::jsc::SHORT_OF_MEMORY {
                    note_failure(&mut failed, &key);
                }
                continue;
            }
        };
        let Some(mut w) = sh.cache.begin(&key, s.length, &Meta::of(&s)) else { note_failure(&mut failed, &key); continue };
        let headers = vec![("User-Agent".to_string(), s.ua.clone())];
        let still = || matches!(prefetch_moment(&sh), Some((_, t)) if t.contains(&key));
        match fetch_ahead(yt.agent(), &s.url, &headers, &mut w, PACE, &still) {
            Ok(true) => eprintln!("[netplayd] prefetch: a song ahead is kept ({} KiB)", w.len() / 1024),
            Ok(false) => {}   // (the moment passed: kept as far as it got)
            // r45: YouTube Music's web client's address refused: that client is off for this
            // sign-in (yt.rs web_refused); the song is asked for again at the next look
            Err(e) if s.web && e.contains("HTTP 403") => yt.web_refused(),
            Err(_) => note_failure(&mut failed, &key),
        }
    }
}

/// The rest of the song `w` writes, one range at a time at most every `pace`, while `still()`
/// holds; Ok(true) when complete, Ok(false) when it stopped for `still` (the song stays as far as
/// it got, to be resumed)
pub(crate) fn fetch_ahead(agent: &ureq::Agent, url: &str, headers: &[(String, String)], w: &mut Writer, pace: Duration, still: &dyn Fn() -> bool) -> Result<bool, String> {
    let mut last = Instant::now() - pace;
    while w.open() {
        if !still() {
            return Ok(false);
        }
        let wait = pace.saturating_sub(last.elapsed());
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
        last = Instant::now();
        let a = w.written();
        let b = (a + crate::http::CHUNK).min(w.len()) - 1;
        let v = crate::http::fetch_range(agent, url, headers, a, b)?;
        if !w.append(a, &v) {
            return Err("not kept".into());
        }
    }
    Ok(w.done())
}

fn note_failure(failed: &mut Vec<(String, u32)>, key: &str) {
    match failed.iter_mut().find(|(k, _)| k == key) {
        Some((_, n)) => *n += 1,
        None => failed.push((key.to_string(), 1)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::player::QItem;

    fn dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("netplay-cache-test-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    fn cache(name: &str, cap_mb: u64) -> (Arc<AudioCache>, PathBuf) {
        let d = dir(name);
        let c = Arc::new(AudioCache::new(d.clone(), None));
        c.set_cap_mb(cap_mb);
        c.start();
        (c, d)
    }

    fn meta() -> Meta {
        Meta { mime: "audio/mp4; codecs=\"mp4a.40.2\"".into(), title: "T".into(), author: "A".into(), seconds: 200, th: String::new(), loudness_db: 3.04 }
    }

    fn song(len: usize, seed: u8) -> Vec<u8> {
        (0..len).map(|i| (i as u8).wrapping_mul(31).wrapping_add(seed)).collect()
    }

    /// the rest of `data` from what the writer has, `chunk` bytes at a time
    fn write_all(w: &mut Writer, data: &[u8], chunk: usize) {
        let mut at = w.written() as usize;
        while at < data.len() {
            let end = (at + chunk).min(data.len());
            assert!(w.append(at as u64, &data[at..end]));
            at = end;
        }
    }

    #[test]
    fn complete_songs_only() {
        let (c, d) = cache("complete", 64);
        let data = song(1_000_000, 1);
        let mut w = c.begin("vidAAAAAAAA", data.len() as u64, &meta()).expect("a writer");
        assert!(c.begin("vidAAAAAAAA", data.len() as u64, &meta()).is_none(), "one writer a song");
        assert!(c.busy(), "a song being written");
        // out of order bytes are not taken (FAT: written in order only)
        assert!(!w.append(300_000, &data[300_000..400_000]));
        assert!(w.append(0, &data[..300_000]));
        assert!(c.hit("vidAAAAAAAA").is_none(), "incomplete: not played from");
        assert!(!c.is_complete("vidAAAAAAAA"));
        assert_eq!(w.read(100, 50).unwrap(), &data[100..150], "read back what is written");
        assert!(w.read(299_990, 20).is_err(), "not past what is written");
        assert!(d.join(format!("{}.part", hex("vidAAAAAAAA"))).exists());
        write_all(&mut w, &data, 262_144 / 4);
        assert!(w.done());
        assert!(!c.busy(), "complete: nothing being written");
        drop(w);
        let h = c.hit("vidAAAAAAAA").expect("complete");
        assert_eq!(h.len, data.len() as u64);
        assert_eq!(h.meta.meter_gain(), -3.0);
        assert!(h.path.ends_with(format!("{}.nmc", hex("vidAAAAAAAA"))));
        assert_eq!(std::fs::read(&h.path).unwrap(), data);
        // a file that changed on disk is not played
        std::fs::write(&h.path, &data[..10]).unwrap();
        assert!(c.hit("vidAAAAAAAA").is_none());
        assert!(!h.path.exists(), "and it is removed");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn played_back_through_the_file_source() {
        let (c, d) = cache("source", 64);
        let data = song(700_000, 7);
        let mut w = c.begin("vid_B-12345", data.len() as u64, &meta()).unwrap();
        write_all(&mut w, &data, 262_144);
        drop(w);
        let h = c.hit("vid_B-12345").unwrap();
        let mut s = FileSource::new(&h);
        let mut out = vec![];
        s.read_to_end(&mut out).unwrap();
        assert_eq!(out, data);
        s.seek(SeekFrom::Start(123_456)).unwrap();
        let mut b = [0u8; 10];
        assert_eq!(s.read(&mut b).unwrap(), 10);
        assert_eq!(&b, &data[123_456..123_466]);
        assert_eq!(s.seek(SeekFrom::End(-4)).unwrap(), data.len() as u64 - 4);
        assert_eq!(s.read(&mut b).unwrap(), 4);
        assert_eq!(s.read(&mut b).unwrap(), 0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn oldest_out_first_within_the_cap() {
        let (c, d) = cache("evict", 64);
        let mb = 1 << 20;
        for (i, k) in ["song1", "song2", "song3"].iter().enumerate() {
            let mut w = c.begin(k, 20 * mb, &meta()).unwrap();
            write_all(&mut w, &song(20 * mb as usize, i as u8), 4 * mb as usize);
        }
        assert_eq!(c.stats(), (3, 60));
        // song1 played again: song2 is now the one used longest ago
        assert!(c.hit("song1").is_some());
        let mut w = c.begin("song4", 20 * mb, &meta()).unwrap();
        assert!(c.hit("song2").is_none() && c.hit("song1").is_some() && c.hit("song3").is_some());
        assert!(!d.join(format!("{}.nmc", hex("song2"))).exists(), "its file gone");
        // a song bigger than the cap is not kept; nor one while another is being written past the cap
        assert!(c.begin("huge", 65 * mb, &meta()).is_none());
        w.abort();
        assert!(!c.is_complete("song4") && !d.join(format!("{}.part", hex("song4"))).exists());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn a_new_queue_keeps_only_its_songs() {
        let (c, d) = cache("queue", 64);
        for k in ["a1", "b2", "c3"] {
            let mut w = c.begin(k, 1000, &meta()).unwrap();
            write_all(&mut w, &song(1000, 0), 1000);
        }
        // a writer of a song that leaves the queue gives up
        let mut w = c.begin("d4", 1000, &meta()).unwrap();
        assert!(w.append(0, &song(500, 0)));
        c.retain(&["b2".to_string(), "x9".to_string()]);
        assert!(c.hit("a1").is_none() && c.hit("c3").is_none() && c.hit("b2").is_some());
        assert!(!w.append(500, &song(500, 0)), "dropped meanwhile");
        assert!(!w.open());
        let names: Vec<String> = std::fs::read_dir(&d).unwrap().flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect();
        assert_eq!(names, vec![format!("{}.nmc", hex("b2"))]);
        // off: everything goes; a new start empties the folder of an earlier run
        c.set_enabled(false);
        assert!(c.hit("b2").is_none() && std::fs::read_dir(&d).unwrap().count() == 0);
        assert!(c.begin("e5", 10, &meta()).is_none(), "off: nothing kept");
        c.set_enabled(true);
        std::fs::write(d.join(format!("{}.nmc", hex("old"))), b"x").unwrap();
        c.start();
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn an_interrupted_song_resumes() {
        let (c, d) = cache("resume", 64);
        let data = song(600_000, 3);
        let mut w = c.begin("vidR", data.len() as u64, &meta()).unwrap();
        assert!(w.append(0, &data[..262_144]));
        drop(w);   // the prefetch stopped (a skip): kept as far as it got
        assert!(c.hit("vidR").is_none());
        let mut w = c.begin("vidR", data.len() as u64, &meta()).unwrap();
        assert_eq!(w.written(), 262_144, "resumed where it stopped");
        assert!(w.append(262_144, &data[262_144..]));
        assert!(w.done());
        drop(w);
        assert_eq!(std::fs::read(c.hit("vidR").unwrap().path).unwrap(), data);
        // another stream of the same song (another length) starts over
        let mut w = c.begin("vidS", 1000, &meta()).unwrap();
        assert!(w.append(0, &song(400, 0)));
        drop(w);
        let w = c.begin("vidS", 2000, &meta()).unwrap();
        assert_eq!(w.written(), 0);
        // names are the id in hex: FAT does not tell "aB" from "Ab"
        assert_ne!(hex("aB"), hex("Ab"));
        assert!(!valid_key("../x") && !valid_key("") && valid_key("dQw4w9WgXcQ"));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn songs_ahead_in_play_order() {
        let q: Vec<QItem> = ["a", "b", "c", "d"].iter().map(|v| QItem { src: "yt".into(), v: v.to_string(), ..Default::default() }).collect();
        assert_eq!(ahead(&q, 0, false, 2), ["b", "c"]);
        assert_eq!(ahead(&q, 2, false, 2), ["d"]);
        assert_eq!(ahead(&q, 3, false, 2), Vec::<String>::new());
        assert_eq!(ahead(&q, 3, true, 2), ["a", "b"], "repeat all: round to the start");
        assert_eq!(ahead(&q[..1], 0, true, 2), Vec::<String>::new(), "never the song itself");
        let mut mixed = q.clone();
        mixed[1].src = "url".into();
        assert_eq!(ahead(&mixed, 0, false, 2), ["c", "d"], "DLNA entries are not fetched");
    }

    #[test]
    fn fetched_ahead_in_order_and_resumed() {
        use crate::http::test_server::{serve, Opts};
        let (c, d) = cache("ahead", 64);
        let data = song(700_000, 9);
        let s = serve(data.clone(), "audio/mp4", Opts::default());
        let agent = ureq::AgentBuilder::new().build();
        let mut w = c.begin("vidAHEAD", data.len() as u64, &meta()).unwrap();
        // the moment passes after the first range (a skip, a song loading): kept as far as it got
        let n = std::sync::atomic::AtomicUsize::new(0);
        let once = || n.fetch_add(1, Ordering::SeqCst) < 1;
        assert_eq!(fetch_ahead(&agent, &s.url, &[], &mut w, Duration::ZERO, &once), Ok(false));
        assert_eq!(w.written(), crate::http::CHUNK);
        drop(w);
        assert!(c.hit("vidAHEAD").is_none(), "not complete");
        // later: resumed from there, the rest in order, then complete
        let mut w = c.begin("vidAHEAD", data.len() as u64, &meta()).unwrap();
        let t = Instant::now();
        assert_eq!(fetch_ahead(&agent, &s.url, &[], &mut w, Duration::from_millis(100), &|| true), Ok(true));
        assert!(t.elapsed() >= Duration::from_millis(100), "paced");
        drop(w);
        assert_eq!(std::fs::read(c.hit("vidAHEAD").unwrap().path).unwrap(), data);
        let asked: Vec<u64> = s.ranges.lock().unwrap().iter().map(|r| r.0).collect();
        assert_eq!(asked, [0, crate::http::CHUNK, 2 * crate::http::CHUNK], "each range once, in order");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn nothing_without_its_storage() {
        let d = dir("unmounted");
        let c = Arc::new(AudioCache::new(d.join("cache"), Some(d.join("no-mount"))));
        c.start();
        assert!(!c.usable());
        assert!(c.begin("vidX", 10, &meta()).is_none());
        assert!(!d.join("cache").exists(), "nothing made on the bare mount point");
    }
}

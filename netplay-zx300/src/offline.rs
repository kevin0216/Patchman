//! offline downloads of YouTube songs

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

//////////////////////
// Paths and pacing //
//////////////////////

pub const DEFAULT_DIR: &str = "/contents/.nextman-offline";
/// mount the folder must be on (unless NETPLAY_OFFLINE names another one)
const MOUNT: &str = "/contents";
/// free space always kept, as for the session cache
const FREE_FLOOR: u64 = 512 * 1024 * 1024;
const PACE: Duration = Duration::from_millis(250);
/// recheck interval while waiting
const LOOK: Duration = Duration::from_secs(5);
/// at most one address asked of YouTube in this time
const GAP: Duration = Duration::from_secs(10);
/// reuse a song's address this long (YouTube's last about six hours)
const ADDRESS_FOR: Duration = Duration::from_secs(3600);
const ART_MAX: u64 = 1024 * 1024;
const TRIES: u32 = 3;

///////////
// Index //
///////////

/// song downloaded (len > 0) or waiting (len 0)
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Song {
    pub v: String,
    #[serde(default)]
    pub t: String,
    #[serde(default)]
    pub a: String,
    #[serde(default)]
    pub al: String,
    /// artwork url (YouTube's)
    #[serde(default)]
    pub th: String,
    #[serde(default)]
    pub d: u32,
    #[serde(default)]
    pub mime: String,
    /// audio file length in bytes
    #[serde(default)]
    pub len: u64,
    /// YouTube loudness (cache::Meta::loudness_db)
    #[serde(default)]
    pub loud: f64,
    /// artwork kept beside it
    #[serde(default)]
    pub art: bool,
    /// time asked for, in seconds since 1970 (newest first on the page)
    #[serde(default)]
    pub added: u64,
    /// downloaded on its own (not only inside an album)
    #[serde(default)]
    pub single: bool,
    /// lyrics: "yes" (kept in <hex>.lyr), "no" (none), "" (not looked up yet)
    #[serde(default)]
    pub ly: String,
}

/// album or playlist downloaded whole
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Album {
    /// YouTube Music page id (MPREb_…, VL…)
    pub b: String,
    /// album, single, ep or playlist
    #[serde(default)]
    pub k: String,
    #[serde(default)]
    pub t: String,
    #[serde(default)]
    pub a: String,
    #[serde(default)]
    pub th: String,
    #[serde(default)]
    pub art: bool,
    /// songs in order
    #[serde(default)]
    pub tracks: Vec<String>,
    #[serde(default)]
    pub added: u64,
}

#[derive(Default, Serialize, Deserialize)]
struct Index {
    #[serde(default)]
    songs: Vec<Song>,
    #[serde(default)]
    waiting: Vec<Song>,
    #[serde(default)]
    albums: Vec<Album>,
    #[serde(skip)]
    loaded: bool,
}

impl Index {
    fn song(&self, v: &str) -> Option<&Song> {
        self.songs.iter().chain(self.waiting.iter()).find(|s| s.v == v)
    }
    /// song still wanted (on its own, or in a kept album)
    fn kept(&self, s: &Song) -> bool {
        s.single || self.albums.iter().any(|a| a.tracks.contains(&s.v))
    }
}

/// download status for state.json "dl" (n = songs waiting)
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Progress {
    pub n: usize,
    pub v: String,
    pub got: u64,
    pub len: u64,
    pub wait: String,
}

///////////
// Store //
///////////

pub struct Offline {
    dir: PathBuf,
    mount: Option<PathBuf>,
    inner: Mutex<Index>,
    version: AtomicU64,
    progress: Mutex<Progress>,
    /// song removed while downloading (stops at its next range)
    cancel: Mutex<Vec<String>>,
    fetching: AtomicBool,
    /// offline.json path (QML's list of songs)
    list: Mutex<Option<PathBuf>>,
    waker: Mutex<Option<std::thread::Thread>>,
    /// failures this run: (song, count)
    failures: Mutex<Vec<(String, u32)>>,
}

/// the downloads store (NETPLAY_OFFLINE, else DEFAULT_DIR)
pub fn store() -> &'static Offline {
    static S: OnceLock<Offline> = OnceLock::new();
    S.get_or_init(Offline::from_env)
}

fn hex(k: &str) -> String {
    k.bytes().map(|b| format!("{b:02x}")).collect()
}

fn file_len(p: &Path) -> Option<u64> {
    std::fs::metadata(p).ok().map(|m| m.len())
}

fn now_secs() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

fn write_atomic(path: &Path, data: &[u8]) -> bool {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, data).is_ok() && std::fs::rename(&tmp, path).is_ok()
}

/// file's data onto the storage (a power cut after the rename keeps it)
fn sync_file(path: &Path) -> bool {
    std::fs::OpenOptions::new().append(true).open(path).and_then(|f| f.sync_all()).is_ok()
}

impl Offline {
    pub fn from_env() -> Offline {
        match std::env::var("NETPLAY_OFFLINE") {
            Ok(d) if !d.is_empty() => Offline::new(d.into(), None),
            _ => Offline::new(DEFAULT_DIR.into(), Some(MOUNT.into())),
        }
    }

    pub fn new(dir: PathBuf, mount: Option<PathBuf>) -> Offline {
        Offline {
            dir,
            mount,
            inner: Mutex::new(Index::default()),
            version: AtomicU64::new(1),
            progress: Mutex::new(Progress::default()),
            cancel: Mutex::new(vec![]),
            fetching: AtomicBool::new(false),
            list: Mutex::new(None),
            waker: Mutex::new(None),
            failures: Mutex::new(vec![]),
        }
    }

    /// storage there (/contents mounted, not the bare mount point)
    pub fn mounted(&self) -> bool {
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

    fn audio_path(&self, v: &str) -> PathBuf {
        self.dir.join(format!("{}.nmc", hex(v)))
    }
    fn part_path(&self, v: &str) -> PathBuf {
        self.dir.join(format!("{}.part", hex(v)))
    }
    fn art_path(&self, v: &str) -> PathBuf {
        self.dir.join(format!("{}.jpg", hex(v)))
    }
    fn lyrics_path(&self, v: &str) -> PathBuf {
        self.dir.join(format!("{}.lyr", hex(v)))
    }
    fn art_url_of(&self, s: &Song) -> String {
        if s.art { format!("file://{}", self.art_path(&s.v).display()) } else { String::new() }
    }
    /// album artwork file: <hex of page id>.jpg (no video id is that long)
    fn album_art_url(&self, a: &Album) -> String {
        if a.art { format!("file://{}", self.art_path(&a.b).display()) } else { String::new() }
    }

    /// write offline.json to `p` now and on each change
    pub fn set_list_path(&self, p: PathBuf) {
        *self.list.lock().unwrap() = Some(p);
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        self.write_list(&g);
    }

    /// read index once storage is there (false while it's not)
    fn load(&self, g: &mut Index) -> bool {
        if g.loaded {
            return self.mounted();
        }
        if !self.mounted() {
            return false;
        }
        if let Some(ix) = self.read_index() {
            g.songs = ix.songs;
            g.waiting = ix.waiting;
            g.albums = ix.albums;
        }
        let mut again = vec![];
        g.songs.retain(|s| {
            let whole = crate::cache::valid_key(&s.v) && s.len > 0 && file_len(&self.audio_path(&s.v)) == Some(s.len);
            if !whole && crate::cache::valid_key(&s.v) {
                again.push(Song { len: 0, ..s.clone() });
            }
            whole
        });
        for s in again {
            let _ = std::fs::remove_file(self.audio_path(&s.v));
            if !g.waiting.iter().any(|w| w.v == s.v) {
                g.waiting.insert(0, s);
            }
        }
        g.waiting.retain(|s| crate::cache::valid_key(&s.v));
        g.albums.retain(|a| crate::cache::valid_key(&a.b));
        // If a song's album is gone, then show it as a single
        let albums = std::mem::take(&mut g.albums);
        for s in g.songs.iter_mut().chain(g.waiting.iter_mut()) {
            s.single = s.single || !albums.iter().any(|a| a.tracks.contains(&s.v));
        }
        g.albums = albums;
        g.loaded = true;
        // Storage came late or a song waits again, so rewrite the QML list
        self.version.fetch_add(1, Ordering::SeqCst);
        self.write_list(g);
        true
    }

    /// index.json, else the one before it
    fn read_index(&self) -> Option<Index> {
        for name in ["index.json", "index.bak"] {
            let path = self.dir.join(name);
            let Ok(b) = std::fs::read(&path) else { continue };
            match serde_json::from_slice::<Index>(&b) {
                Ok(ix) => return Some(ix),
                Err(e) => {
                    eprintln!("[netplayd] downloads: {name} is damaged ({e})");
                    // Put aside, or the next save takes it as the one before
                    let _ = std::fs::rename(&path, self.dir.join("index.bad"));
                }
            }
        }
        None
    }

    fn save(&self, g: &Index) {
        self.version.fetch_add(1, Ordering::SeqCst);
        if self.mounted() {
            let _ = std::fs::create_dir_all(&self.dir);
            if let Ok(text) = serde_json::to_string(g) {
                let (now, new) = (self.dir.join("index.json"), self.dir.join("index.new"));
                if std::fs::write(&new, text).is_ok() && sync_file(&new) {
                    let _ = std::fs::rename(&now, self.dir.join("index.bak"));
                    let _ = std::fs::rename(&new, &now);
                }
            }
        }
        self.write_list(g);
    }

    fn write_list(&self, g: &Index) {
        let Some(p) = self.list.lock().unwrap().clone() else { return };
        let done: Vec<&str> = g.songs.iter().map(|s| s.v.as_str()).collect();
        let wait: Vec<&str> = g.waiting.iter().map(|s| s.v.as_str()).collect();
        let albums: Vec<&str> = g.albums.iter().map(|a| a.b.as_str()).collect();
        let j = serde_json::json!({ "v": self.version.load(Ordering::SeqCst), "done": done, "wait": wait, "albums": albums });
        write_atomic(&p, j.to_string().as_bytes());
    }

    fn wake(&self) {
        if let Some(t) = self.waker.lock().unwrap().as_ref() {
            t.unpark();
        }
    }

    /// bumped on every list change (state.json offlineV)
    pub fn version(&self) -> u64 {
        self.version.load(Ordering::SeqCst)
    }

    /// downloaded song `v` to play from file (a broken file waits again)
    pub fn hit(&self, v: &str) -> Option<crate::cache::Hit> {
        if !crate::cache::valid_key(v) {
            return None;
        }
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return None;
        }
        let s = g.songs.iter().find(|s| s.v == v)?.clone();
        let path = self.audio_path(v);
        if file_len(&path) != Some(s.len) {
            drop(g);
            self.broken(v);
            return None;
        }
        Some(crate::cache::Hit {
            path,
            len: s.len,
            meta: crate::cache::Meta { mime: s.mime, title: s.t, author: s.a, seconds: s.d, th: s.th, loudness_db: s.loud },
        })
    }

    /// song that won't play from file, download it again
    pub fn broken(&self, v: &str) {
        let mut g = self.inner.lock().unwrap();
        let Some(i) = g.songs.iter().position(|s| s.v == v) else { return };
        let s = g.songs.remove(i);
        let _ = std::fs::remove_file(self.audio_path(v));
        if !g.waiting.iter().any(|w| w.v == v) {
            g.waiting.insert(0, Song { len: 0, ..s });
        }
        self.save(&g);
        drop(g);
        self.wake();
    }

    /// "done", "wait" (waiting or downloading) or ""
    pub fn state_of(&self, v: &str) -> &'static str {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return "";
        }
        if g.songs.iter().any(|s| s.v == v) {
            "done"
        } else if g.waiting.iter().any(|s| s.v == v) {
            "wait"
        } else {
            ""
        }
    }

    pub fn has(&self, v: &str) -> bool {
        self.state_of(v) == "done"
    }

    /// artwork kept with song `v` (file://)
    pub fn art_of(&self, v: &str) -> Option<String> {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return None;
        }
        g.songs.iter().find(|s| s.v == v && s.art).map(|s| self.art_url_of(s))
    }

    /// queue songs to download on their own, returns how many added
    pub fn want(&self, items: &[crate::player::QItem]) -> usize {
        self.add(items, true, None)
    }

    /// queue an album's or playlist's songs in order, returns how many added
    pub fn want_album(&self, album: Album, items: &[crate::player::QItem]) -> usize {
        if !crate::cache::valid_key(&album.b) {
            return 0;
        }
        self.add(items, false, Some(album))
    }

    fn add(&self, items: &[crate::player::QItem], single: bool, album: Option<Album>) -> usize {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return 0;
        }
        let mut n = 0;
        let mut changed = false;
        let now = now_secs();
        let songs: Vec<&crate::player::QItem> = items.iter().filter(|it| it.src == "yt" && crate::cache::valid_key(&it.v)).collect();
        let ix = &mut *g;
        for it in &songs {
            if let Some(s) = ix.songs.iter_mut().chain(ix.waiting.iter_mut()).find(|s| s.v == it.v) {
                if single && !s.single {
                    s.single = true;
                    changed = true;
                }
                continue;
            }
            ix.waiting.push(Song { v: it.v.clone(), t: it.t.clone(), a: it.a.clone(), al: it.al.clone(), th: it.art.clone(), d: it.d, added: now, single, ..Default::default() });
            n += 1;
        }
        if let Some(mut a) = album {
            a.tracks = songs.iter().map(|it| it.v.clone()).collect();
            match g.albums.iter_mut().find(|x| x.b == a.b) {
                Some(x) => { x.tracks = a.tracks; if x.th.is_empty() { x.th = a.th; } }
                None => { a.added = now; a.art = false; g.albums.push(a); }
            }
            changed = true;
        }
        self.failures.lock().unwrap().retain(|(k, _)| !items.iter().any(|i| i.v == *k));
        if n > 0 || changed {
            self.save(&g);
        }
        drop(g);
        if n > 0 || changed {
            self.wake();
        }
        n
    }

    /// remove song `v` (files go, or the running download stops)
    pub fn remove(&self, v: &str) -> bool {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return false;
        }
        let before = g.songs.len() + g.waiting.len();
        g.songs.retain(|s| s.v != v);
        g.waiting.retain(|s| s.v != v);
        if g.songs.len() + g.waiting.len() == before {
            return false;
        }
        // Out of its albums too, an album left empty goes
        let mut gone = vec![];
        g.albums.retain_mut(|a| {
            a.tracks.retain(|x| x != v);
            if a.tracks.is_empty() { gone.push(a.b.clone()); }
            !a.tracks.is_empty()
        });
        for b in gone {
            let _ = std::fs::remove_file(self.art_path(&b));
        }
        self.drop_files(v);
        self.save(&g);
        true
    }

    fn drop_files(&self, v: &str) {
        if self.progress.lock().unwrap().v == v {
            self.cancel.lock().unwrap().push(v.to_string());
        }
        for p in [self.audio_path(v), self.part_path(v), self.art_path(v), self.lyrics_path(v)] {
            let _ = std::fs::remove_file(p);
        }
    }

    /// kept lyrics: Some(Some) kept, Some(None) none, None unknown
    pub fn lyrics_of(&self, v: &str) -> Option<Option<crate::yt::Lyrics>> {
        let mut g = self.inner.lock().unwrap();
        if !crate::cache::valid_key(v) || !self.load(&mut g) {
            return None;
        }
        let ly = g.songs.iter().find(|s| s.v == v)?.ly.clone();
        drop(g);
        match ly.as_str() {
            "no" => Some(None),
            "yes" => {
                let j: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(self.lyrics_path(v)).ok()?).ok()?;
                let lines = j["lines"].as_array().map(|a| a.iter().filter_map(|l| {
                    Some((l.get(0)?.as_u64()? as u32, l.get(1)?.as_str()?.to_string()))
                }).collect()).unwrap_or_default();
                Some(Some(crate::yt::Lyrics { text: j["text"].as_str()?.to_string(), source: j["source"].as_str().unwrap_or("").to_string(), lines }))
            }
            _ => None,
        }
    }

    /// "yes", "no" or "" without reading the file (state.json lyricsNow)
    pub fn lyrics_known(&self, v: &str) -> &'static str {
        let mut g = self.inner.lock().unwrap();
        if v.is_empty() || !self.load(&mut g) {
            return "";
        }
        match g.songs.iter().find(|s| s.v == v).map(|s| s.ly.as_str()) {
            Some("yes") => "yes",
            Some("no") => "no",
            _ => "",
        }
    }

    /// store song lyrics (or that it has none)
    fn set_lyrics(&self, v: &str, got: Option<&crate::yt::Lyrics>) {
        let mut g = self.inner.lock().unwrap();
        let Some(i) = g.songs.iter().position(|s| s.v == v) else { return };
        let ly = match got {
            Some(l) => {
                let j = serde_json::json!({ "text": l.text, "source": l.source, "lines": l.lines });
                if !write_atomic(&self.lyrics_path(v), j.to_string().as_bytes()) {
                    return;
                }
                "yes"
            }
            None => "no",
        };
        g.songs[i].ly = ly.to_string();
        self.save(&g);
    }

    /// downloaded song with lyrics not looked up yet (not in `tried`)
    fn missing_lyrics(&self, tried: &[String]) -> Option<String> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        g.songs.iter().find(|s| s.ly.is_empty() && !tried.contains(&s.v)).map(|s| s.v.clone())
    }

    /// remove album or playlist `b` and its songs not kept otherwise
    pub fn remove_album(&self, b: &str) -> bool {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return false;
        }
        let Some(i) = g.albums.iter().position(|a| a.b == b) else { return false };
        let a = g.albums.remove(i);
        let _ = std::fs::remove_file(self.art_path(&a.b));
        let mut gone = vec![];
        for v in &a.tracks {
            if g.song(v).map_or(false, |s| !g.kept(s)) {
                gone.push(v.clone());
            }
        }
        g.songs.retain(|s| !gone.contains(&s.v));
        g.waiting.retain(|s| !gone.contains(&s.v));
        for v in &gone {
            self.drop_files(v);
        }
        self.save(&g);
        true
    }

    /// album or playlist `b` downloaded or downloading
    #[cfg(test)]
    pub fn has_album(&self, b: &str) -> bool {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g) && g.albums.iter().any(|a| a.b == b)
    }

    fn cancelled(&self, v: &str) -> bool {
        self.cancel.lock().unwrap().iter().any(|c| c == v)
    }

    /// (songs downloaded, MB used, songs waiting)
    pub fn stats(&self) -> (usize, u64, usize) {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return (0, 0, 0);
        }
        (g.songs.len(), g.songs.iter().map(|s| s.len).sum::<u64>() >> 20, g.waiting.len())
    }

    pub fn progress(&self) -> Progress {
        let mut p = self.progress.lock().unwrap().clone();
        p.n = self.stats().2;
        p
    }

    fn set_progress(&self, v: &str, got: u64, len: u64, wait: &str) {
        let mut p = self.progress.lock().unwrap();
        p.v = v.to_string();
        p.got = got;
        p.len = len;
        p.wait = wait.to_string();
    }

    /// download fetching now (cache.rs prefetch waits meanwhile)
    pub fn fetching(&self) -> bool {
        self.fetching.load(Ordering::SeqCst)
    }

    /// downloads page: waiting, albums, then single songs
    pub fn page(&self) -> crate::yt::Page {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        let mut sections = vec![];
        if !g.waiting.is_empty() {
            sections.push(crate::yt::Section { title: "Waiting to download".into(), items: g.waiting.iter().map(song_row).collect(), ..Default::default() });
        }
        let mut albums: Vec<&Album> = g.albums.iter().collect();
        albums.sort_by(|a, b| b.added.cmp(&a.added));
        let album_rows: Vec<crate::yt::Item> = albums.into_iter().map(|a| {
            let here = a.tracks.iter().filter(|v| g.songs.iter().any(|s| s.v == **v)).count();
            let s = if here < a.tracks.len() { format!("{}{}{here}/{}", a.a, if a.a.is_empty() { "" } else { " • " }, a.tracks.len()) } else { a.a.clone() };
            crate::yt::Item { k: if a.k.is_empty() { "album".into() } else { a.k.clone() }, t: a.t.clone(), s, th: a.th.clone(), b: format!("offline:{}", a.b), ..Default::default() }
        }).collect();
        if !album_rows.is_empty() {
            sections.push(crate::yt::Section { title: "Albums".into(), items: album_rows, ..Default::default() });
        }
        let mut singles: Vec<&Song> = g.songs.iter().filter(|s| s.single).collect();
        singles.sort_by(|a, b| b.added.cmp(&a.added));
        if !singles.is_empty() {
            sections.push(crate::yt::Section { title: "Songs".into(), items: singles.into_iter().map(song_row).collect(), ..Default::default() });
        }
        crate::yt::Page { title: "Downloads".into(), sections, ..Default::default() }
    }

    /// downloaded album page (browse offline:<id>), None when not kept
    pub fn album_page(&self, b: &str) -> Option<crate::yt::Page> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        let a = g.albums.iter().find(|a| a.b == b)?;
        let items = a.tracks.iter().filter_map(|v| g.song(v)).map(song_row).collect();
        Some(crate::yt::Page {
            title: a.t.clone(),
            subtitle: a.a.clone(),
            th: a.th.clone(),
            artist: a.a.clone(),
            sections: vec![crate::yt::Section { title: String::new(), items, ..Default::default() }],
        })
    }

    /// page artwork kept here: (artwork url, file://) for publish_page
    pub fn local_art(&self) -> HashMap<String, String> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        let mut m: HashMap<String, String> = g.songs.iter().filter(|s| s.art && !s.th.is_empty()).map(|s| (s.th.clone(), self.art_url_of(s))).collect();
        for a in g.albums.iter().filter(|a| a.art && !a.th.is_empty()) {
            m.insert(a.th.clone(), self.album_art_url(a));
        }
        m
    }

    /// queue for Downloads page songs `vs`, with local artwork
    pub fn queue_of(&self, vs: &[String]) -> Vec<crate::player::QItem> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        vs.iter().filter_map(|v| {
            let s = g.songs.iter().chain(g.waiting.iter()).find(|s| s.v == *v)?;
            let art = if s.art { self.art_url_of(s) } else { crate::yt::art_url(&s.th, 544) };
            Some(crate::player::QItem { src: "yt".into(), v: s.v.clone(), t: s.t.clone(), a: s.a.clone(), al: s.al.clone(), art, d: s.d, ..Default::default() })
        }).collect()
    }

    /// next song to download (first waiting under TRIES failures)
    fn next_wanted(&self) -> Option<Song> {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return None;
        }
        let f = self.failures.lock().unwrap();
        g.waiting.iter().find(|s| f.iter().all(|(k, n)| *k != s.v || *n < TRIES)).cloned()
    }

    fn failed(&self, v: &str) {
        let mut f = self.failures.lock().unwrap();
        match f.iter_mut().find(|(k, _)| k == v) {
            Some((_, n)) => *n += 1,
            None => f.push((v.to_string(), 1)),
        }
        drop(f);
        // Move to the end of the list, so the others go first
        let mut g = self.inner.lock().unwrap();
        if let Some(i) = g.waiting.iter().position(|s| s.v == v) {
            let s = g.waiting.remove(i);
            g.waiting.push(s);
            self.save(&g);
        }
    }

    /// song `s` done: part renamed, artwork saved, put in the list
    fn finish(&self, s: &Song, len: u64, meta: &crate::cache::Meta, art: Option<&[u8]>) -> bool {
        sync_file(&self.part_path(&s.v));   // before the lock, it takes a moment
        let mut g = self.inner.lock().unwrap();
        let Some(i) = g.waiting.iter().position(|w| w.v == s.v) else {
            // Removed meanwhile
            let _ = std::fs::remove_file(self.part_path(&s.v));
            return false;
        };
        if let Err(e) = std::fs::rename(self.part_path(&s.v), self.audio_path(&s.v)) {
            drop(g);
            eprintln!("[netplayd] downloads: a song could not be put in place ({e})");
            self.failed(&s.v);
            return false;
        }
        let mut done = g.waiting.remove(i);
        if done.t.is_empty() { done.t = meta.title.clone(); }
        if done.a.is_empty() { done.a = meta.author.clone(); }
        if done.th.is_empty() { done.th = meta.th.clone(); }
        if done.d == 0 { done.d = meta.seconds; }
        done.mime = meta.mime.clone();
        done.loud = meta.loudness_db;
        done.len = len;
        done.art = art.map_or(false, |b| write_atomic(&self.art_path(&s.v), b));
        g.songs.push(done);
        self.save(&g);
        true
    }

    /// downloaded items missing artwork: (id, artwork url)
    fn missing_art(&self, tried: &[String]) -> Option<(String, String)> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        g.albums.iter().find(|a| !a.art && !a.th.is_empty() && !tried.contains(&a.b)).map(|a| (a.b.clone(), a.th.clone()))
            .or_else(|| g.songs.iter().find(|s| !s.art && !s.th.is_empty() && !tried.contains(&s.v)).map(|s| (s.v.clone(), s.th.clone())))
    }

    /// save artwork of song, album or playlist `id`
    fn set_art(&self, id: &str, bytes: &[u8]) {
        let mut g = self.inner.lock().unwrap();
        if !write_atomic(&self.art_path(id), bytes) {
            return;
        }
        if let Some(s) = g.songs.iter_mut().find(|s| s.v == id) {
            s.art = true;
        } else if let Some(a) = g.albums.iter_mut().find(|a| a.b == id) {
            a.art = true;
        }
        self.save(&g);
    }

    fn free_bytes(&self) -> Option<u64> {
        let _ = std::fs::create_dir_all(&self.dir);
        let c = std::ffi::CString::new(self.dir.as_os_str().to_string_lossy().as_bytes()).ok()?;
        let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(c.as_ptr(), &mut s) } != 0 {
            return None;
        }
        Some(s.f_bavail as u64 * s.f_frsize as u64)
    }
}

//////////////
// Fetching //
//////////////

/// fetch the rest of a song into `part`, one range per `pace`
pub(crate) fn fetch_to(fetch: &dyn Fn(u64, u64) -> Result<Vec<u8>, String>, part: &Path, len: u64, pace: Duration,
                       still: &dyn Fn() -> bool, progress: &dyn Fn(u64)) -> Result<bool, String> {
    let mut got = file_len(part).unwrap_or(0);
    if got > len {
        let _ = std::fs::remove_file(part);
        got = 0;
    }
    let mut last = Instant::now() - pace;
    while got < len {
        if !still() {
            return Ok(false);
        }
        let wait = pace.saturating_sub(last.elapsed());
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
        last = Instant::now();
        let b = (got + crate::http::CHUNK).min(len) - 1;
        let mut data = fetch(got, b)?;
        if data.is_empty() {
            return Err("an empty range".into());
        }
        data.truncate((b + 1 - got) as usize);
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(part).map_err(|e| e.to_string())?;
        f.write_all(&data).map_err(|e| e.to_string())?;
        drop(f);
        got += data.len() as u64;
        progress(got);
    }
    Ok(true)
}

/// song row on the Downloads page or an album page
fn song_row(s: &Song) -> crate::yt::Item {
    crate::yt::Item {
        k: "song".into(),
        t: s.t.clone(),
        s: [s.a.as_str(), s.al.as_str()].iter().filter(|x| !x.is_empty()).cloned().collect::<Vec<_>>().join(" • "),
        th: s.th.clone(),
        v: s.v.clone(),
        d: s.d,
        ..Default::default()
    }
}

fn copy_from(hit: &crate::cache::Hit, part: &Path, still: &dyn Fn() -> bool) -> Result<bool, String> {
    let _ = std::fs::remove_file(part);
    let read = |a: u64, b: u64| -> Result<Vec<u8>, String> {
        use std::os::unix::fs::FileExt;
        let f = std::fs::File::open(&hit.path).map_err(|e| e.to_string())?;
        let mut v = vec![0u8; (b + 1 - a) as usize];
        f.read_exact_at(&mut v, a).map_err(|e| e.to_string())?;
        Ok(v)
    };
    fetch_to(&read, part, hit.len, Duration::ZERO, still, &|_| {})
}

/// lyrics looked up as Now Playing does (Ok(None) when none)
fn fetch_lyrics(yt: &crate::yt::Client, v: &str) -> Result<Option<crate::yt::Lyrics>, String> {
    let Some(page) = crate::net::retry("lyrics", || yt.lyrics_page(v))? else { return Ok(None) };
    if let Some(l) = crate::net::retry("lyrics", || yt.lyrics_timed(&page))? {
        return Ok(Some(l));
    }
    crate::net::retry("lyrics", || yt.lyrics(&page))
}

/// look up and keep lyrics (a failure is retried next start)
fn keep_lyrics(st: &Offline, yt: &crate::yt::Client, v: &str) {
    match fetch_lyrics(yt, v) {
        Ok(got) => st.set_lyrics(v, got.as_ref()),
        Err(e) => eprintln!("[netplayd] downloads: lyrics not had ({e})"),
    }
}

fn fetch_art(agent: &ureq::Agent, th: &str) -> Option<Vec<u8>> {
    use std::io::Read;
    if th.is_empty() || th.starts_with("file:") {
        return None;
    }
    let r = agent.get(&crate::yt::art_url(th, 544)).timeout(Duration::from_secs(15)).call().ok()?;
    let mut v = vec![];
    r.into_reader().take(ART_MAX).read_to_end(&mut v).ok()?;
    (!v.is_empty()).then_some(v)
}

/////////////////////
// Download Thread //
/////////////////////

/// start the downloads thread
pub fn spawn(yt: Arc<crate::yt::Client>, sh: Arc<crate::player::Shared>) {
    std::thread::Builder::new()
        .name("downloads".into())
        .stack_size(256 * 1024)
        .spawn(move || {
            *store().waker.lock().unwrap() = Some(std::thread::current());
            run(&yt, &sh)
        })
        .ok();
}

/// player loading, or a song being written to the session cache
fn player_busy(sh: &crate::player::Shared) -> bool {
    sh.state.lock().unwrap().st == "loading" || sh.cache.busy()
}

/// song address kept to continue it
struct Address {
    v: String,
    s: crate::yt::Stream,
    at: Instant,
}

fn run(yt: &crate::yt::Client, sh: &crate::player::Shared) {
    let st = store();
    let mut blocked_until: Option<Instant> = None;
    let mut last_ask: Option<Instant> = None;
    let mut address: Option<Address> = None;
    let mut art_tried: Vec<String> = vec![];
    let mut lyrics_tried: Vec<String> = vec![];
    loop {
        st.cancel.lock().unwrap().clear();
        let Some(song) = st.next_wanted() else {
            let left = st.stats().2;
            st.set_progress("", 0, 0, if left > 0 { "failed" } else { "" });
            // Idle part: fetch missing artwork once network is there
            if crate::net::up() {
                if let Some((id, th)) = st.missing_art(&art_tried) {
                    art_tried.push(id.clone());
                    if let Some(b) = fetch_art(yt.agent(), &th) {
                        st.set_art(&id, &b);
                    }
                    continue;
                }
                // Also missing lyrics
                if let Some(v) = st.missing_lyrics(&lyrics_tried) {
                    lyrics_tried.push(v.clone());
                    keep_lyrics(st, yt, &v);
                    continue;
                }
            }
            std::thread::park_timeout(Duration::from_secs(600));
            continue;
        };
        let v = song.v.clone();
        let wait = |why: &str| {
            st.set_progress(&v, 0, 0, why);
            std::thread::park_timeout(LOOK);
        };
        if !st.mounted() {
            wait("storage");
            continue;
        }
        if !crate::net::up() {
            wait("network");
            continue;
        }
        if player_busy(sh) {
            wait("busy");
            continue;
        }
        let part = st.part_path(&v);
        let still = || !st.cancelled(&v) && crate::net::up() && !player_busy(sh);
        // If whole in the session cache, then copy it
        if let Some(h) = sh.cache.hit(&v) {
            st.set_progress(&v, 0, h.len, "");
            st.fetching.store(true, Ordering::SeqCst);
            let r = copy_from(&h, &part, &|| !st.cancelled(&v));
            st.fetching.store(false, Ordering::SeqCst);
            match r {
                Ok(true) => {
                    let art = if crate::net::up() { fetch_art(yt.agent(), if song.th.is_empty() { &h.meta.th } else { &song.th }) } else { None };
                    if st.finish(&song, h.len, &h.meta, art.as_deref()) {
                        eprintln!("[netplayd] downloads: a song kept from the cache ({} KiB)", h.len / 1024);
                        if crate::net::up() {
                            lyrics_tried.push(v.clone());
                            keep_lyrics(st, yt, &v);
                        }
                    }
                }
                Ok(false) => {}
                Err(e) => {
                    eprintln!("[netplayd] downloads: a cached song could not be copied ({e})");
                    st.failed(&v);
                }
            }
            continue;
        }
        // Song address (the kept one, otherwise ask YouTube)
        if address.as_ref().map_or(true, |a| a.v != v || a.at.elapsed() >= ADDRESS_FOR) {
            address = None;
            if blocked_until.map_or(false, |t| Instant::now() < t) {
                wait("refused");
                continue;
            }
            let signed = yt.signed_in();
            if signed && yt.refused.load(Ordering::SeqCst) {
                wait("signin");
                continue;
            }
            if signed && !crate::jsc::prefetch_memory_ok() {
                wait("memory");
                continue;
            }
            if let Some(t) = last_ask {
                let left = GAP.saturating_sub(t.elapsed());
                if !left.is_zero() {
                    std::thread::sleep(left);
                    continue;
                }
            }
            last_ask = Some(Instant::now());
            st.set_progress(&v, 0, 0, "");
            let r = if signed { yt.stream_tv(&v) } else { yt.stream(&v) };
            match r {
                Ok(s) if s.length > 0 => address = Some(Address { v: v.clone(), s, at: Instant::now() }),
                Ok(_) => { st.failed(&v); continue; }
                Err(e) => {
                    let l = e.to_lowercase();
                    if l.contains("not a bot") || l.contains("sign in to confirm") || l.contains("http 403") || e == crate::yt::SIGN_IN_REFUSED {
                        eprintln!("[netplayd] downloads: youtube refused; none for 15 min");
                        blocked_until = Some(Instant::now() + Duration::from_secs(15 * 60));
                    } else if e == crate::jsc::SHORT_OF_MEMORY {
                        wait("memory");
                    } else if e == crate::yt::NEED_PREPARE {
                        wait("signin");
                    } else {
                        eprintln!("[netplayd] downloads: a song's address failed ({e})");
                        st.failed(&v);
                    }
                    continue;
                }
            }
        }
        let a = address.as_ref().unwrap();
        let len = a.s.length;
        let have = file_len(&part).unwrap_or(0).min(len);
        if st.free_bytes().map_or(false, |f| f < len - have + FREE_FLOOR) {
            wait("full");
            continue;
        }
        let headers = vec![("User-Agent".to_string(), a.s.ua.clone())];
        let url = a.s.url.clone();
        st.set_progress(&v, have, len, "");
        st.fetching.store(true, Ordering::SeqCst);
        let r = fetch_to(&|x, y| crate::http::fetch_range(yt.agent(), &url, &headers, x, y), &part, len, PACE, &still,
                         &|got| st.set_progress(&v, got, len, ""));
        st.fetching.store(false, Ordering::SeqCst);
        match r {
            Ok(true) => {
                let meta = crate::cache::Meta::of(&a.s);
                let art = fetch_art(yt.agent(), if song.th.is_empty() { &a.s.th } else { &song.th });
                if st.finish(&song, len, &meta, art.as_deref()) {
                    eprintln!("[netplayd] downloads: a song kept ({} KiB)", len / 1024);
                    lyrics_tried.push(v.clone());
                    keep_lyrics(st, yt, &v);
                }
                address = None;
            }
            // Stopped for playback, network or removal (continues from here later)
            Ok(false) => {
                if st.cancelled(&v) {
                    let _ = std::fs::remove_file(&part);
                    address = None;
                }
            }
            Err(e) => {
                // If the web client address is refused, then ask again
                if a.s.web && e.contains("HTTP 403") {
                    yt.web_refused();
                } else {
                    eprintln!("[netplayd] downloads: a song broke off ({})", e.split(" for ").next().unwrap_or(""));
                    st.failed(&v);
                }
                address = None;
            }
        }
    }
}

///////////
// Tests //
///////////

#[cfg(test)]
mod tests {
    use super::*;
    use crate::player::QItem;

    fn dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("netplay-offline-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    fn song(v: &str) -> QItem {
        QItem { src: "yt".into(), v: v.into(), t: format!("Title {v}"), a: "Fixture Artist".into(), al: "Fixture Album".into(),
                art: "https://i.ytimg.com/vi/fixture/hq.jpg".into(), d: 200, ..Default::default() }
    }

    fn meta() -> crate::cache::Meta {
        crate::cache::Meta { mime: "audio/mp4".into(), title: "T".into(), author: "A".into(), seconds: 200, th: String::new(), loudness_db: 3.5 }
    }

    /// fake song bytes b..=e
    fn bytes(len: u64) -> impl Fn(u64, u64) -> Result<Vec<u8>, String> {
        move |a, b| Ok((a..=b.min(len - 1)).map(|i| (i % 251) as u8).collect())
    }

    #[test]
    fn wanted_downloaded_kept_and_removed() {
        let d = dir("list");
        let o = Offline::new(d.clone(), None);
        o.set_list_path(d.join("offline.json"));
        // Waiting (a DLNA track or a song already there isn't added twice)
        let v0 = o.version();
        assert_eq!(o.want(&[song("vidA"), song("vidB"), QItem { src: "url".into(), url: "http://x/a.flac".into(), ..Default::default() }]), 2);
        assert_eq!(o.want(&[song("vidA")]), 0);
        assert!(o.version() > v0);
        assert_eq!((o.state_of("vidA"), o.state_of("vidB"), o.state_of("vidC")), ("wait", "wait", ""));
        let list: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(d.join("offline.json")).unwrap()).unwrap();
        assert_eq!(list["wait"], serde_json::json!(["vidA", "vidB"]));
        assert_eq!(list["v"], serde_json::json!(o.version()));
        // Downloaded (part fetched whole, renamed, artwork kept)
        let a = o.next_wanted().unwrap();
        assert_eq!(a.v, "vidA");
        let seen = Mutex::new(vec![]);
        assert_eq!(fetch_to(&bytes(600_000), &o.part_path("vidA"), 600_000, Duration::ZERO, &|| true, &|g| seen.lock().unwrap().push(g)), Ok(true));
        assert_eq!(*seen.lock().unwrap(), vec![262_144, 524_288, 600_000]);
        assert!(o.finish(&a, 600_000, &meta(), Some(b"\xff\xd8jpeg")));
        assert_eq!(o.state_of("vidA"), "done");
        let h = o.hit("vidA").unwrap();
        assert_eq!((h.len, h.meta.mime.as_str(), h.meta.title.as_str(), h.meta.loudness_db), (600_000, "audio/mp4", "Title vidA", 3.5));
        assert_eq!(std::fs::read(&h.path).unwrap(), bytes(600_000)(0, 599_999).unwrap());
        assert!(o.art_of("vidA").unwrap().starts_with("file://"));
        assert_eq!(o.stats(), (1, 0, 1));
        // Kept across a restart (index.json)
        let o2 = Offline::new(d.clone(), None);
        assert_eq!(o2.state_of("vidA"), "done");
        assert_eq!(o2.state_of("vidB"), "wait");
        assert!(o2.hit("vidA").is_some());
        // File no longer whole, so it waits again
        std::fs::write(o2.audio_path("vidA"), b"short").unwrap();
        assert!(o2.hit("vidA").is_none());
        assert_eq!(o2.state_of("vidA"), "wait");
        // Removed, files go
        assert!(o2.remove("vidA"));
        assert!(!o2.remove("vidA"));
        assert_eq!(o2.state_of("vidA"), "");
        assert!(!o2.audio_path("vidA").exists() && !o2.art_path("vidA").exists());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn the_downloads_page_and_its_queue() {
        let d = dir("page");
        let o = Offline::new(d.clone(), None);
        o.want(&[song("vidA"), song("vidB"), song("vidC")]);
        for v in ["vidA", "vidB"] {
            let s = o.next_wanted().unwrap();
            assert_eq!(s.v, v);
            fetch_to(&bytes(1000), &o.part_path(v), 1000, Duration::ZERO, &|| true, &|_| {}).unwrap();
            o.finish(&s, 1000, &meta(), if v == "vidA" { Some(b"jpeg") } else { None });
        }
        // vidB downloaded after vidA (newest first)
        o.inner.lock().unwrap().songs[1].added += 5;
        let p = o.page();
        assert_eq!(p.title, "Downloads");
        assert_eq!(p.sections.len(), 2);
        assert_eq!(p.sections[0].title, "Waiting to download");
        assert_eq!(p.sections[0].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidC"]);
        assert_eq!(p.sections[1].title, "Songs");
        assert_eq!(p.sections[1].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidB", "vidA"]);
        assert_eq!(p.sections[1].items[0].s, "Fixture Artist • Fixture Album");
        assert_eq!(p.sections[1].items[0].k, "song");
        // Artwork kept here for the page and the queue
        let art = o.local_art();
        assert_eq!(art.len(), 1);
        assert!(art.values().next().unwrap().ends_with(".jpg"));
        let q = o.queue_of(&["vidB".into(), "vidA".into()]);
        assert_eq!(q.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidB", "vidA"]);
        assert!(q[1].art.starts_with("file://") && q[0].art.starts_with("https://"));
        assert_eq!((q[0].t.as_str(), q[0].a.as_str(), q[0].al.as_str(), q[0].d), ("Title vidB", "Fixture Artist", "Fixture Album", 200));
        // All downloaded, one section without title
        let s = o.next_wanted().unwrap();
        fetch_to(&bytes(1000), &o.part_path("vidC"), 1000, Duration::ZERO, &|| true, &|_| {}).unwrap();
        o.finish(&s, 1000, &meta(), None);
        let p = o.page();
        assert_eq!(p.sections.len(), 1);
        assert_eq!(p.sections[0].title, "Songs");
        let _ = std::fs::remove_dir_all(&d);
    }

    fn album(b: &str) -> Album {
        Album { b: b.into(), k: "album".into(), t: format!("Album {b}"), a: "Fixture Artist".into(), th: format!("https://lh3.googleusercontent.com/{b}=w544"), ..Default::default() }
    }

    fn download(o: &Offline, v: &str) {
        let s = o.inner.lock().unwrap().waiting.iter().find(|s| s.v == v).cloned().unwrap();
        fetch_to(&bytes(1000), &o.part_path(v), 1000, Duration::ZERO, &|| true, &|_| {}).unwrap();
        assert!(o.finish(&s, 1000, &meta(), None));
    }

    /// lyrics kept, read back, "none" kept, removed with the song
    #[test]
    fn lyrics_kept_with_the_song() {
        let d = dir("lyrics");
        let o = Offline::new(d.clone(), None);
        o.want(&[song("vidA"), song("vidB")]);
        download(&o, "vidA");
        download(&o, "vidB");
        assert_eq!((o.lyrics_of("vidA"), o.lyrics_known("vidA")), (None, ""), "not looked up yet");
        assert_eq!(o.missing_lyrics(&[]), Some("vidA".to_string()));
        assert_eq!(o.missing_lyrics(&["vidA".to_string()]), Some("vidB".to_string()));
        let timed = crate::yt::Lyrics { text: "First line\nSecond line".into(), source: "Source: Fixture".into(), lines: vec![(1200, "First line".into()), (4800, "Second line".into())] };
        o.set_lyrics("vidA", Some(&timed));
        o.set_lyrics("vidB", None);
        assert_eq!(o.lyrics_of("vidA"), Some(Some(timed.clone())));
        assert_eq!(o.lyrics_of("vidB"), Some(None));
        assert_eq!((o.lyrics_known("vidA"), o.lyrics_known("vidB"), o.lyrics_known("vidC")), ("yes", "no", ""));
        assert_eq!(o.lyrics_of("vidC"), None);
        assert_eq!(o.missing_lyrics(&[]), None);
        // Kept across a restart
        let o2 = Offline::new(d.clone(), None);
        assert_eq!(o2.lyrics_of("vidA"), Some(Some(timed)));
        assert_eq!(o2.lyrics_of("vidB"), Some(None));
        // Gone with the song
        assert!(o2.remove("vidA"));
        assert!(!o2.lyrics_path("vidA").exists());
        assert_eq!(o2.lyrics_of("vidA"), None);
        let _ = std::fs::remove_dir_all(&d);
    }

    /// albums kept whole with their own page, singles on their own
    #[test]
    fn albums_downloaded_whole_have_their_own_page() {
        let d = dir("albums");
        let o = Offline::new(d.clone(), None);
        o.set_list_path(d.join("offline.json"));
        // Song on its own, then its album (not asked for twice)
        assert_eq!(o.want(&[song("vidB")]), 1);
        assert_eq!(o.want_album(album("MPREb_one"), &[song("vidA"), song("vidB"), song("vidC")]), 2);
        assert!(o.has_album("MPREb_one") && !o.has_album("MPREb_two"));
        let list: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(d.join("offline.json")).unwrap()).unwrap();
        assert_eq!(list["albums"], serde_json::json!(["MPREb_one"]));
        download(&o, "vidA");
        download(&o, "vidB");
        // Downloads page: album row ("2/3" while partial), single under Songs
        let p = o.page();
        let titles: Vec<&str> = p.sections.iter().map(|s| s.title.as_str()).collect();
        assert_eq!(titles, vec!["Waiting to download", "Albums", "Songs"]);
        let row = &p.sections[1].items[0];
        assert_eq!((row.k.as_str(), row.t.as_str(), row.s.as_str(), row.b.as_str(), row.v.as_str()), ("album", "Album MPREb_one", "Fixture Artist • 2/3", "offline:MPREb_one", ""));
        assert_eq!(p.sections[2].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidB"]);
        // Album page: header and songs in order (waiting one too)
        let ap = o.album_page("MPREb_one").unwrap();
        assert_eq!((ap.title.as_str(), ap.subtitle.as_str(), ap.artist.as_str()), ("Album MPREb_one", "Fixture Artist", "Fixture Artist"));
        assert_eq!(ap.th, "https://lh3.googleusercontent.com/MPREb_one=w544");
        assert_eq!(ap.sections[0].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidA", "vidB", "vidC"]);
        assert!(o.album_page("MPREb_two").is_none());
        download(&o, "vidC");
        assert_eq!(o.page().sections[0].items[0].s, "Fixture Artist", "all here: no count");
        // Album still there after a restart
        let again = Offline::new(d.clone(), None);
        again.set_list_path(d.join("offline.json"));
        assert!(again.has_album("MPREb_one"));
        assert_eq!(again.album_page("MPREb_one").unwrap().sections[0].items.len(), 3);
        // Album artwork, once fetched
        assert_eq!(o.missing_art(&[]).map(|m| m.0), Some("MPREb_one".to_string()));
        o.set_art("MPREb_one", b"jpeg");
        assert_eq!(o.local_art().get("https://lh3.googleusercontent.com/MPREb_one=w544").map(|u| u.ends_with(".jpg")), Some(true));
        // If album removed, then songs neither single nor in the playlist go
        o.want_album(Album { k: "playlist".into(), ..album("VLPLfixture") }, &[song("vidC")]);
        assert!(o.remove_album("MPREb_one"));
        assert_eq!((o.state_of("vidA"), o.state_of("vidB"), o.state_of("vidC")), ("", "done", "done"));
        assert!(!o.audio_path("vidA").exists() && o.audio_path("vidB").exists());
        assert!(!o.art_path("MPREb_one").exists());
        // Song removed from a playlist page, playlist left empty goes
        assert!(o.remove("vidC"));
        assert!(!o.has_album("VLPLfixture"));
        assert_eq!(o.page().sections.iter().map(|s| s.title.as_str()).collect::<Vec<_>>(), vec!["Songs"]);
        let _ = std::fs::remove_dir_all(&d);
    }

    /// damaged index: the one before it is used, songs without an album shown
    #[test]
    fn a_damaged_index_keeps_the_downloads() {
        let d = dir("index");
        let o = Offline::new(d.clone(), None);
        o.want_album(album("MPREb_one"), &[song("vidA"), song("vidB")]);
        download(&o, "vidA");
        download(&o, "vidB");
        // Cut short by a power loss
        std::fs::write(d.join("index.json"), b"{\"songs\":[{\"v\":\"vi").unwrap();
        let o2 = Offline::new(d.clone(), None);
        assert_eq!((o2.state_of("vidA"), o2.has_album("MPREb_one")), ("done", true));
        assert!(d.join("index.bad").exists());
        // Album list lost by an older version
        let mut j: serde_json::Value = serde_json::from_slice(&std::fs::read(d.join("index.bak")).unwrap()).unwrap();
        j["albums"] = serde_json::json!([]);
        std::fs::write(d.join("index.json"), j.to_string()).unwrap();
        let o3 = Offline::new(d.clone(), None);
        assert_eq!(o3.state_of("vidA"), "done");
        assert!(o3.page().sections.iter().any(|s| s.title == "Songs" && s.items.iter().any(|i| i.v == "vidA")));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn a_download_goes_on_from_where_it_stopped_and_fails_to_the_end() {
        let d = dir("resume");
        let o = Offline::new(d.clone(), None);
        o.want(&[song("vidA"), song("vidB")]);
        let _ = std::fs::create_dir_all(&d);
        let part = o.part_path("vidA");
        // Stopped after two ranges, then resumed: each byte fetched once
        let n = Mutex::new(0);
        let asked = Mutex::new(vec![]);
        let f = |a: u64, b: u64| { asked.lock().unwrap().push(a); bytes(1_000_000)(a, b) };
        assert_eq!(fetch_to(&f, &part, 1_000_000, Duration::ZERO, &|| { *n.lock().unwrap() += 1; *n.lock().unwrap() <= 2 }, &|_| {}), Ok(false));
        assert_eq!(file_len(&part), Some(524_288));
        assert_eq!(fetch_to(&f, &part, 1_000_000, Duration::ZERO, &|| true, &|_| {}), Ok(true));
        assert_eq!(*asked.lock().unwrap(), vec![0, 262_144, 524_288, 786_432]);
        assert_eq!(std::fs::read(&part).unwrap(), bytes(1_000_000)(0, 999_999).unwrap());
        // Failing song goes to the end, after three only the others
        o.failed("vidA");
        assert_eq!(o.next_wanted().unwrap().v, "vidB");
        o.failed("vidB");
        o.failed("vidA");
        o.failed("vidA");
        assert_eq!(o.next_wanted().unwrap().v, "vidB");
        o.failed("vidB");
        o.failed("vidB");
        assert!(o.next_wanted().is_none());
        // Asked for again, so tried again
        o.want(&[song("vidA")]);
        assert_eq!(o.next_wanted().unwrap().v, "vidA");
        // Removed while downloading, told to stop
        o.set_progress("vidA", 10, 100, "");
        o.remove("vidA");
        assert!(o.cancelled("vidA"));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn copied_from_the_session_cache() {
        let d = dir("copy");
        let _ = std::fs::create_dir_all(&d);
        let src = d.join("cached.nmc");
        std::fs::write(&src, bytes(700_000)(0, 699_999).unwrap()).unwrap();
        let hit = crate::cache::Hit { path: src, len: 700_000, meta: meta() };
        let part = d.join("x.part");
        assert_eq!(copy_from(&hit, &part, &|| true), Ok(true));
        assert_eq!(std::fs::read(&part).unwrap(), bytes(700_000)(0, 699_999).unwrap());
        let _ = std::fs::remove_dir_all(&d);
    }
}

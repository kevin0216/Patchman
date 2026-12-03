//! A seekable HTTP(S) byte source for the decoder: fetched in 256 KiB ranges by a background
//! thread that keeps ~4 MiB ahead of the read position (so a slow request never starves the DAC),
//! with a plain sequential stream as the fallback for servers that ignore Range.
//! r42: with a cache writer (cache.rs) the song is also written to the Walkman's storage as it
//! comes, in order; once the ~4 MiB ahead are there, the rest of the song is fetched for the file
//! alone (one range at most every FILL_PACE, not kept in memory), and ranges the file has are read
//! from it instead of the network (a seek back, repeat one, and everything once it is complete).

use std::collections::BTreeMap;
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

pub(crate) const CHUNK: u64 = 256 * 1024;
const AHEAD: u64 = 16; // chunks
const BEHIND: u64 = 2;
/// r42: the rest of a song for the cache, after the playback buffer is full: about 1 MB/s at most
/// (Wi-Fi shares the 2.4 GHz radio with Bluetooth)
const FILL_PACE: Duration = Duration::from_millis(250);
/// r43: one range request at most this long (net.rs: a request sent on a kept connection had no
/// time-out until its answer's headers; a range cut short goes on from where it broke)
pub(crate) const RANGE_DEADLINE: Duration = Duration::from_secs(30);
/// r43: what a stream says when the network changed under it and its address did not work on the
/// new one (player.rs asks for the song again where it was)
pub const NET_CHANGED: &str = "the network changed";
/// r43: what a stalled read says when a command waits (player.rs takes it, then goes on)
pub const INTERRUPTED: &str = "a command is waiting";
/// r43: how long a stream waits for a network that is gone before it gives up (the page shows
/// the song waiting meanwhile, and its commands go through)
const OFFLINE_WAIT: Duration = Duration::from_secs(60);

/// r43: the agent a song's stream is fetched with, new for each song: its first request goes out
/// on a new connection, which has its read and write time-outs from the start (ureq takes them off
/// a kept connection: net.rs); later ranges have RANGE_DEADLINE
pub fn stream_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .resolver(crate::net::v4_first)       // r45: IPv4 first (net.rs)
        .timeout_connect(Duration::from_secs(10))
        .timeout_read(Duration::from_secs(20))
        .timeout_write(Duration::from_secs(20))
        .build()
}

#[derive(Default)]
struct Cache {
    chunks: BTreeMap<u64, Arc<Vec<u8>>>,
    want: u64,
    total: Option<u64>,
    seekable: bool,
    eof_chunk: Option<u64>, // streaming mode: the index of the last chunk once the body ended
    error: Option<String>,
    ready: bool, // first response seen
}

struct Shared {
    cache: Mutex<Cache>,
    cv: Condvar,
    stop: AtomicBool,
}

pub struct HttpSource {
    sh: Arc<Shared>,
    pos: u64,
    content_type: String,
    /// r42: counted in STALLED
    stalled: bool,
    /// r43: commands waiting for the player (player.rs): a stalled read gives way to them
    interrupt: Option<Arc<AtomicUsize>>,
}

fn parse_total(content_range: Option<&str>) -> Option<u64> {
    content_range?.rsplit('/').next()?.trim().parse().ok()
}

impl HttpSource {
    /// Opens `url`; blocks until the first chunk (or an error) arrives.
    /// r42: `sink`, the song's cache writer, if it is to be kept (cache.rs)
    pub fn open(agent: ureq::Agent, url: &str, headers: Vec<(String, String)>, known_len: Option<u64>, sink: Option<crate::cache::Writer>) -> Result<Self, String> {
        Self::open_with(agent, url, headers, known_len, sink, None)
    }

    /// r43: `open`, giving way to commands (`interrupt`: how many wait) while it waits for the
    /// first answer and whenever a read stalls (INTERRUPTED)
    pub fn open_with(agent: ureq::Agent, url: &str, headers: Vec<(String, String)>, known_len: Option<u64>, sink: Option<crate::cache::Writer>,
                     interrupt: Option<Arc<AtomicUsize>>) -> Result<Self, String> {
        let sh = Arc::new(Shared { cache: Mutex::new(Cache::default()), cv: Condvar::new(), stop: AtomicBool::new(false) });
        let (tx_ct, rx_ct) = std::sync::mpsc::channel::<String>();
        {
            let sh = sh.clone();
            let url = url.to_string();
            thread::Builder::new()
                .name("fetch".into())
                .stack_size(256 * 1024)
                .spawn(move || fetcher(agent, url, headers, known_len, sh, tx_ct, sink))
                .map_err(|e| e.to_string())?;
        }
        // (r43: in steps, so that a command waiting ends the wait)
        let t0 = Instant::now();
        let content_type = loop {
            match rx_ct.recv_timeout(Duration::from_millis(100)) {
                Ok(ct) => break ct,
                Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break String::new(),
                Err(_) if t0.elapsed() >= Duration::from_secs(25) => break String::new(),
                Err(_) => {}
            }
            if interrupt.as_ref().map_or(false, |n| n.load(Ordering::SeqCst) > 0) {
                sh.stop.store(true, Ordering::SeqCst);
                sh.cv.notify_all();
                return Err(INTERRUPTED.into());
            }
        };
        let src = HttpSource { sh, pos: 0, content_type, stalled: false, interrupt };
        {
            let c = src.sh.cache.lock().unwrap();
            if let Some(e) = &c.error {
                if !c.ready {
                    return Err(e.clone());
                }
            }
        }
        Ok(src)
    }

    pub fn content_type(&self) -> &str {
        &self.content_type
    }

    pub fn len(&self) -> Option<u64> {
        self.sh.cache.lock().unwrap().total
    }

    pub fn seekable(&self) -> bool {
        self.sh.cache.lock().unwrap().seekable
    }

    /// Fraction of the file fetched ahead of the read position, for a progress bar's buffer mark.
    pub fn buffered_to(&self) -> u64 {
        let c = self.sh.cache.lock().unwrap();
        let mut i = self.pos / CHUNK;
        while c.chunks.contains_key(&i) {
            i += 1;
        }
        (i * CHUNK).min(c.total.unwrap_or(u64::MAX))
    }
}

impl Drop for HttpSource {
    fn drop(&mut self) {
        self.set_stalled(false);
        self.sh.stop.store(true, Ordering::SeqCst);
        self.sh.cv.notify_all();
    }
}

/// A GET, tried up to 4 times; r43: within `deadline` each (None: the agent's own time-outs, for a
/// song's first request, whose answer may be the whole song), and no further try once the network
/// changed or went away (the caller decides then)
pub(crate) fn get(agent: &ureq::Agent, url: &str, headers: &[(String, String)], range: Option<(u64, u64)>, deadline: Option<Duration>) -> Result<ureq::Response, String> {
    let mut last = String::new();
    let e0 = crate::net::epoch();
    for attempt in 0..4 {
        if attempt > 0 {
            if crate::net::epoch() != e0 || !crate::net::up() {
                break;
            }
            thread::sleep(Duration::from_millis(400 * attempt));
        }
        let mut req = agent.get(url);
        for (k, v) in headers {
            req = req.set(k, v);
        }
        if let Some((a, b)) = range {
            req = req.set("Range", &format!("bytes={a}-{b}"));
        }
        if let Some(d) = deadline {
            req = req.timeout(d);
        }
        match req.call() {
            Ok(r) => return Ok(r),
            Err(ureq::Error::Status(416, _)) => return Err("range not satisfiable".into()),
            Err(ureq::Error::Status(code, _)) if code == 403 || code == 404 || code == 410 => {
                return Err(format!("HTTP {code}"));
            }
            Err(e) => last = e.to_string(),
        }
    }
    Err(last)
}

/// One range of the stream, read whole. r42: a connection that drops in the middle of it is asked
/// again for the rest only (Range from where it broke), up to 4 times. r43: each request within
/// RANGE_DEADLINE (a try that brought bytes does not count as one of the 4), and none once the
/// network changed or went away (the caller decides).
pub(crate) fn fetch_range(agent: &ureq::Agent, url: &str, headers: &[(String, String)], a: u64, b: u64) -> Result<Vec<u8>, String> {
    fetch_range_within(agent, url, headers, a, b, RANGE_DEADLINE)
}

pub(crate) fn fetch_range_within(agent: &ureq::Agent, url: &str, headers: &[(String, String)], a: u64, b: u64, deadline: Duration) -> Result<Vec<u8>, String> {
    let want = (b - a + 1) as usize;
    let mut v = Vec::with_capacity(want);
    let mut last = String::new();
    let e0 = crate::net::epoch();
    let mut tries = 0u64;
    let t0 = Instant::now();
    while tries < 5 && t0.elapsed() < deadline * 4 {
        if tries > 0 || !v.is_empty() {
            if crate::net::epoch() != e0 || !crate::net::up() {
                break;
            }
            thread::sleep(Duration::from_millis(300 * tries.max(1)));
        }
        let from = a + v.len() as u64;
        let had = v.len();
        let r = get(agent, url, headers, Some((from, b)), Some(deadline))?;
        match r.into_reader().take(b - from + 1).read_to_end(&mut v) {
            Ok(_) if v.len() == want => return Ok(v),
            Ok(_) => last = format!("short range ({} of {want} bytes)", v.len()),
            Err(e) => last = e.to_string(),
        }
        if v.len() == had {
            tries += 1;
        }
    }
    Err(last)
}

/// r42: sources whose reader waits for the network (the buffer ran dry): state.json's "buffering"
static STALLED: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

pub fn stalled() -> bool {
    STALLED.load(Ordering::SeqCst) > 0
}

impl HttpSource {
    fn set_stalled(&mut self, on: bool) {
        if self.stalled != on {
            self.stalled = on;
            if on { STALLED.fetch_add(1, Ordering::SeqCst); } else { STALLED.fetch_sub(1, Ordering::SeqCst); }
        }
    }
}

/// r42: how long a range that cannot be had is tried again before playback gives up (a Wi-Fi
/// hiccup, a moment out of range): the song waits, its output fed silence (output.rs)
const GIVE_UP: Duration = Duration::from_secs(30);

/// r43: what a failed fetch does next (`Fetching::failed`)
#[derive(Debug, PartialEq)]
enum Next {
    /// try again at once (the network changed: the same address once more, on a new connection)
    Now,
    /// try again after a moment
    Wait(Duration),
    /// give up with this error
    End(String),
}

/// r43: the fetcher's failures, against the network: tried again for GIVE_UP while the network is
/// up; waited out (OFFLINE_WAIT) while it is gone; after a change of network the same address once
/// more, then NET_CHANGED (the player asks for the song anew where it is: YouTube's addresses are
/// tied to the address that asked for them) — at once if the server refuses it.
struct Fetching {
    epoch: u64,
    failing: Option<Instant>,
    offline: Option<Instant>,
    after_change: u32,
}

impl Fetching {
    fn new() -> Self {
        Fetching { epoch: crate::net::epoch(), failing: None, offline: None, after_change: 0 }
    }

    fn failed(&mut self, e: &str, epoch: u64, up: bool) -> Next {
        if epoch != self.epoch {
            let refused = ["HTTP 403", "HTTP 404", "HTTP 410", "range not satisfiable"].iter().any(|r| e.contains(r));
            if refused || self.after_change >= 1 {
                return Next::End(NET_CHANGED.into());
            }
            self.after_change += 1;
            self.failing = None;
            return Next::Now;
        }
        if !up {
            let since = *self.offline.get_or_insert_with(Instant::now);
            self.failing = None;
            if since.elapsed() >= OFFLINE_WAIT {
                return Next::End(e.to_string());
            }
            return Next::Wait(Duration::from_secs(1));
        }
        self.offline = None;
        // r45: an address refused on the same network is not tried again for GIVE_UP: YouTube does
        // not take it back (on the Walkman, 2026-12-03: 15 tries a song, 30 s each, on addresses
        // refused after the first megabyte; the many songs asked for meanwhile ran the player short
        // of memory). The player decides (player.rs: the TV client, or the next song).
        if ["HTTP 403", "HTTP 404", "HTTP 410"].iter().any(|r| e.contains(r)) {
            return Next::End(e.to_string());
        }
        let since = *self.failing.get_or_insert_with(Instant::now);
        if since.elapsed() < GIVE_UP {
            return Next::Wait(Duration::from_secs(2));
        }
        Next::End(e.to_string())
    }

    /// a range came: the network as it is now is this stream's (a change it lived through is over)
    fn ok(&mut self) {
        self.failing = None;
        self.offline = None;
        if self.after_change > 0 {
            self.after_change = 0;
            self.epoch = crate::net::epoch();
        }
    }
}

fn fetcher(agent: ureq::Agent, url: String, headers: Vec<(String, String)>, known_len: Option<u64>, sh: Arc<Shared>, tx_ct: std::sync::mpsc::Sender<String>,
           mut sink: Option<crate::cache::Writer>) {
    // First request: a range, to learn whether the server honours ranges and how long the file is.
    // (r43: on a new agent's new connection, with its time-outs: no deadline, as the answer may be
    // the whole song from a server that ignores Range)
    let mut fetching = Fetching::new();
    let first = get(&agent, &url, &headers, Some((0, CHUNK - 1)), None);
    let resp = match first {
        Ok(r) => r,
        Err(e) => {
            let mut c = sh.cache.lock().unwrap();
            c.error = Some(e);
            drop(c);
            let _ = tx_ct.send(String::new());
            sh.cv.notify_all();
            return;
        }
    };
    let ct = resp.header("Content-Type").unwrap_or("").to_string();
    let ranged = resp.status() == 206;
    let total = if ranged { parse_total(resp.header("Content-Range")).or(known_len) } else {
        resp.header("Content-Length").and_then(|s| s.parse().ok()).or(known_len)
    };
    {
        let mut c = sh.cache.lock().unwrap();
        c.total = total;
        c.seekable = ranged && total.is_some();
        c.ready = true;
    }
    let _ = tx_ct.send(ct);
    // (r42: kept only when the server's length is the one the writer was given)
    if !ranged || sink.as_ref().map_or(false, |w| Some(w.len()) != total) {
        if let Some(mut w) = sink.take() {
            if w.written() == 0 { w.abort(); }
        }
    }
    if !ranged {
        return stream_body(resp, sh);
    }
    let mut body = Vec::with_capacity(CHUNK as usize);
    let first_len = total.map_or(CHUNK, |t| t.min(CHUNK));
    let broke = resp.into_reader().take(CHUNK).read_to_end(&mut body).err();
    // r42: the first range cut short: the rest of it asked for (fetch_range)
    let short = if total.is_some() { (body.len() as u64) < first_len } else { broke.is_some() };
    if short {
        match fetch_range(&agent, &url, &headers, body.len() as u64, first_len - 1) {
            Ok(rest) => body.extend_from_slice(&rest),
            Err(e) => {
                sh.cache.lock().unwrap().error = Some(broke.map(|b| b.to_string()).unwrap_or(e));
                sh.cv.notify_all();
                return;
            }
        }
    }
    if let Some(w) = sink.as_mut() {
        w.append(0, &body);   // (a song resumed from its partial file has it already)
    }
    sh.cache.lock().unwrap().chunks.insert(0, Arc::new(body));
    sh.cv.notify_all();
    let total = total.unwrap_or(u64::MAX);
    let last_chunk = if total == u64::MAX { u64::MAX } else { (total.saturating_sub(1)) / CHUNK };
    let mut last_fill = std::time::Instant::now();
    loop {
        if sh.stop.load(Ordering::SeqCst) {
            return;
        }
        // the next missing chunk in [want, want + AHEAD]; r42: or, with all of them there, the
        // next one the cache file wants (`fill`)
        let (next, fill) = {
            let mut c = sh.cache.lock().unwrap();
            let want = c.want;
            let lo = want.saturating_sub(BEHIND);
            // r42: a song complete in its cache file needs little in memory (it is read from there)
            let ahead = if sink.as_ref().map_or(false, |w| w.done()) { 2 } else { AHEAD };
            c.chunks.retain(|&i, _| i >= lo && i <= want + ahead + 1);
            let mut n = None;
            for i in want..=(want + ahead).min(last_chunk) {
                if !c.chunks.contains_key(&i) {
                    n = Some(i);
                    break;
                }
            }
            match (n, sink.as_ref().filter(|w| w.open())) {
                (Some(i), _) => (i, false),
                (None, Some(w)) => {
                    let wait = FILL_PACE.saturating_sub(last_fill.elapsed());
                    if !wait.is_zero() {
                        let _ = sh.cv.wait_timeout(c, wait).unwrap();
                        continue;
                    }
                    (w.written() / CHUNK, true)
                }
                (None, None) => {
                    let _ = sh.cv.wait_timeout(c, Duration::from_millis(500)).unwrap();
                    continue;
                }
            }
        };
        let a = next * CHUNK;
        let b = (a + CHUNK - 1).min(total.saturating_sub(1));
        if fill {
            last_fill = std::time::Instant::now();
            let w = sink.as_mut().unwrap();
            match fetch_range(&agent, &url, &headers, a, b) {
                Ok(v) => { w.append(a, &v); }
                // (playback goes on; the song stays as far as it got)
                Err(e) => { eprintln!("[netplayd] cache: the rest of the song not fetched ({e})"); sink = None; }
            }
            continue;
        }
        // r42: from the song's cache file when it has the range
        let from_file = sink.as_ref().filter(|w| b < w.written()).and_then(|w| w.read(a, b - a + 1).ok());
        match from_file.map_or_else(|| fetch_range(&agent, &url, &headers, a, b), Ok) {
            Ok(v) => {
                if let Some(w) = sink.as_mut() {
                    w.append(a, &v);   // (taken only when it is the next the file wants)
                }
                sh.cache.lock().unwrap().chunks.insert(next, Arc::new(v));
                sh.cv.notify_all();
            }
            Err(e) => {
                // r42: tried again (from the playback position, wherever that is by then) until
                // GIVE_UP has passed since the first failure; r43: against the network (Fetching)
                if sh.stop.load(Ordering::SeqCst) {
                    return;
                }
                match fetching.failed(&e, crate::net::epoch(), crate::net::up()) {
                    Next::Now => {
                        eprintln!("[netplayd] stream: the network changed; trying again");
                        continue;
                    }
                    Next::Wait(d) => {
                        if fetching.offline.is_none() {
                            eprintln!("[netplayd] stream: {e}; trying again");
                        }
                        let c = sh.cache.lock().unwrap();
                        let _ = sh.cv.wait_timeout(c, d).unwrap();
                        continue;
                    }
                    Next::End(e) => {
                        if e == NET_CHANGED {
                            eprintln!("[netplayd] stream: the network changed; the song is asked for again");
                        }
                        sh.cache.lock().unwrap().error = Some(e);
                        sh.cv.notify_all();
                        return;
                    }
                }
            }
        }
        fetching.ok();
    }
}

fn stream_body(resp: ureq::Response, sh: Arc<Shared>) {
    let mut r = resp.into_reader();
    let mut idx = 0u64;
    loop {
        if sh.stop.load(Ordering::SeqCst) {
            return;
        }
        // do not run more than AHEAD chunks in front of the reader
        {
            let mut c = sh.cache.lock().unwrap();
            while idx > c.want + AHEAD && !sh.stop.load(Ordering::SeqCst) {
                c = sh.cv.wait_timeout(c, Duration::from_millis(500)).unwrap().0;
            }
            let lo = c.want.saturating_sub(BEHIND);
            c.chunks.retain(|&i, _| i >= lo);
        }
        let mut v = Vec::with_capacity(CHUNK as usize);
        match (&mut r).take(CHUNK).read_to_end(&mut v) {
            Ok(0) => {
                let mut c = sh.cache.lock().unwrap();
                c.eof_chunk = Some(idx);
                if c.total.is_none() {
                    c.total = Some(idx * CHUNK);
                }
                sh.cv.notify_all();
                return;
            }
            Ok(_) => {
                let short = (v.len() as u64) < CHUNK;
                sh.cache.lock().unwrap().chunks.insert(idx, Arc::new(v));
                idx += 1;
                sh.cv.notify_all();
                if short {
                    let mut c = sh.cache.lock().unwrap();
                    c.eof_chunk = Some(idx);
                    c.total = Some((idx - 1) * CHUNK + c.chunks.get(&(idx - 1)).map(|x| x.len() as u64).unwrap_or(0));
                    sh.cv.notify_all();
                    return;
                }
            }
            Err(e) => {
                sh.cache.lock().unwrap().error = Some(e.to_string());
                sh.cv.notify_all();
                return;
            }
        }
    }
}

impl Read for HttpSource {
    fn read(&mut self, out: &mut [u8]) -> io::Result<usize> {
        if out.is_empty() {
            return Ok(0);
        }
        let idx = self.pos / CHUNK;
        let off = (self.pos % CHUNK) as usize;
        let mut c = self.sh.cache.lock().unwrap();
        if let Some(t) = c.total {
            if self.pos >= t {
                return Ok(0);
            }
        }
        if c.want != idx {
            c.want = idx;
            self.sh.cv.notify_all();
        }
        let t0 = std::time::Instant::now();
        loop {
            if let Some(ch) = c.chunks.get(&idx).cloned() {
                drop(c);
                self.set_stalled(false);
                if off >= ch.len() {
                    return Ok(0);
                }
                let n = out.len().min(ch.len() - off);
                out[..n].copy_from_slice(&ch[off..off + n]);
                self.pos += n as u64;
                return Ok(n);
            }
            if c.eof_chunk.map_or(false, |e| idx >= e) {
                return Ok(0);
            }
            if let Some(e) = &c.error {
                let kind = if e == NET_CHANGED { io::ErrorKind::ConnectionAborted } else { io::ErrorKind::Other };
                return Err(io::Error::new(kind, e.clone()));
            }
            if self.sh.stop.load(Ordering::SeqCst) {
                return Err(io::Error::new(io::ErrorKind::Interrupted, "stopped"));
            }
            // r43: stalled with a command waiting (pause, next, stop, Sony's player taking the
            // output back): it is taken first (player.rs reads on from where it was afterwards);
            // only a seekable stream can be read on so
            if self.stalled && c.seekable && self.interrupt.as_ref().map_or(false, |n| n.load(Ordering::SeqCst) > 0) {
                return Err(io::Error::new(io::ErrorKind::Other, INTERRUPTED));
            }
            c = self.sh.cv.wait_timeout(c, Duration::from_millis(100)).unwrap().0;
            if t0.elapsed() >= Duration::from_millis(300) && !self.stalled {
                self.stalled = true;
                STALLED.fetch_add(1, Ordering::SeqCst);
            }
        }
    }
}

impl Seek for HttpSource {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let total = self.len();
        let new = match to {
            SeekFrom::Start(n) => n as i64,
            SeekFrom::Current(d) => self.pos as i64 + d,
            SeekFrom::End(d) => match total {
                Some(t) => t as i64 + d,
                None => return Err(io::Error::new(io::ErrorKind::Unsupported, "length unknown")),
            },
        };
        if new < 0 {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "before start"));
        }
        self.pos = new as u64;
        Ok(self.pos)
    }
}

impl symphonia::core::io::MediaSource for HttpSource {
    fn is_seekable(&self) -> bool {
        self.seekable()
    }
    fn byte_len(&self) -> Option<u64> {
        self.len()
    }
}

/// r42: a local stand-in for YouTube's stream server (googlevideo answers Range with 206): slow,
/// stalling before a range or dropping the connection in the middle of one, as asked; it notes each
/// range asked for
#[cfg(test)]
pub(crate) mod test_server {
    use std::io::Read;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Duration;

    #[derive(Clone, Default)]
    pub struct Opts {
        /// bytes a second (0: as fast as it goes)
        pub rate: u64,
        /// before the first answer starting at or after this offset: a wait
        pub stall: Option<(u64, Duration)>,
        /// the first answer that reaches this offset breaks off there
        pub drop_at: Option<u64>,
        /// before every answer
        pub delay: Duration,
        /// r43: the first request starting at or after this offset is never answered (as on a
        /// network that went away under it)
        pub hang_at: Option<u64>,
        /// r43: while set, the next request is refused (403: a stream address had on another
        /// network) and the flag cleared
        pub refuse_once: Option<Arc<AtomicBool>>,
    }

    pub struct Server {
        pub url: String,
        pub ranges: Arc<Mutex<Vec<(u64, u64)>>>,
        pub port: u16,
    }

    struct Body {
        data: Arc<Vec<u8>>,
        pos: u64,
        end: u64,
        rate: u64,
        drop_at: Option<u64>,
        dropped: Arc<AtomicBool>,
    }

    impl Read for Body {
        fn read(&mut self, out: &mut [u8]) -> std::io::Result<usize> {
            if self.pos >= self.end {
                return Ok(0);
            }
            let mut n = out.len().min(8192).min((self.end - self.pos) as usize);
            if let Some(d) = self.drop_at.filter(|d| *d >= self.pos && *d < self.end) {
                if !self.dropped.load(Ordering::SeqCst) {
                    if self.pos + n as u64 >= d {
                        n = (d - self.pos) as usize;
                        if n == 0 {
                            self.dropped.store(true, Ordering::SeqCst);
                            return Err(std::io::Error::new(std::io::ErrorKind::ConnectionReset, "dropped"));
                        }
                    }
                }
            }
            if self.rate > 0 {
                std::thread::sleep(Duration::from_micros(n as u64 * 1_000_000 / self.rate));
            }
            out[..n].copy_from_slice(&self.data[self.pos as usize..self.pos as usize + n]);
            self.pos += n as u64;
            Ok(n)
        }
    }

    pub fn serve(data: Vec<u8>, mime: &str, opts: Opts) -> Server {
        let server = tiny_http::Server::http("127.0.0.1:0").unwrap();
        let addr = server.server_addr().to_ip().unwrap();
        let url = format!("http://{addr}/song");
        let ranges = Arc::new(Mutex::new(vec![]));
        let (data, mime, log) = (Arc::new(data), mime.to_string(), ranges.clone());
        let stalled = Arc::new(AtomicBool::new(false));
        let dropped = Arc::new(AtomicBool::new(false));
        let hung = Arc::new(AtomicBool::new(false));
        std::thread::spawn(move || {
            for rq in server.incoming_requests() {
                let (data, mime, log, opts, stalled, dropped, hung) = (data.clone(), mime.clone(), log.clone(), opts.clone(), stalled.clone(), dropped.clone(), hung.clone());
                std::thread::spawn(move || {
                    let len = data.len() as u64;
                    let range = rq.headers().iter().find(|h| h.field.equiv("Range")).and_then(|h| {
                        let v = h.value.as_str().strip_prefix("bytes=")?.to_string();
                        let (a, b) = v.split_once('-')?;
                        Some((a.parse::<u64>().ok()?, b.parse::<u64>().ok().unwrap_or(len - 1).min(len - 1)))
                    });
                    let (a, b) = range.unwrap_or((0, len - 1));
                    log.lock().unwrap().push((a, b));
                    if opts.refuse_once.as_ref().map_or(false, |f| f.swap(false, Ordering::SeqCst)) {
                        let _ = rq.respond(tiny_http::Response::empty(403));
                        return;
                    }
                    if opts.hang_at.map_or(false, |h| a >= h) && !hung.swap(true, Ordering::SeqCst) {
                        std::thread::sleep(Duration::from_secs(120));   // (no answer)
                        return;
                    }
                    std::thread::sleep(opts.delay);
                    if let Some((at, wait)) = opts.stall {
                        if a >= at && !stalled.swap(true, Ordering::SeqCst) {
                            std::thread::sleep(wait);
                        }
                    }
                    let mut headers = vec![tiny_http::Header::from_bytes(&b"Content-Type"[..], mime.as_bytes()).unwrap()];
                    let code = if range.is_some() {
                        headers.push(tiny_http::Header::from_bytes(&b"Content-Range"[..], format!("bytes {a}-{b}/{len}").as_bytes()).unwrap());
                        206
                    } else {
                        200
                    };
                    let body = Body { data, pos: a, end: b + 1, rate: opts.rate, drop_at: opts.drop_at, dropped };
                    let resp = tiny_http::Response::new(tiny_http::StatusCode(code), headers, body, Some((b + 1 - a) as usize), None);
                    let _ = rq.respond(resp);
                });
            }
        });
        Server { url, ranges, port: addr.port() }
    }
}

/// r42: streaming: a song plays once its first range is in, a dropped connection goes on from where
/// it broke, a seek past what is fetched fetches from there, and the cache file is complete only at
/// the end. testdata/frag-sine-60s.m4a: 60 s of a 440 Hz sine, AAC 48 kbit/s, fragmented as
/// YouTube's audio is (ftyp, moov, sidx, then a moof + mdat pair every 2 s; made with ffmpeg
/// -movflags +frag_keyframe+empty_moov+default_base_moof+global_sidx+dash -frag_duration 2000000).
#[cfg(test)]
mod streaming_tests {
    use super::test_server::{serve, Opts};
    use super::*;
    use crate::decode::{hint_from, Track};
    use std::time::Instant;

    fn song() -> Vec<u8> {
        std::fs::read(format!("{}/testdata/frag-sine-60s.m4a", env!("CARGO_MANIFEST_DIR"))).unwrap()
    }

    fn agent() -> ureq::Agent {
        ureq::AgentBuilder::new().timeout_read(Duration::from_secs(20)).build()
    }

    /// the first sound: (seconds from the request, the ranges asked for by then)
    fn first_sound(url: &str, len: u64, streaming: bool, log: &Arc<std::sync::Mutex<Vec<(u64, u64)>>>) -> (f64, Vec<(u64, u64)>, Track) {
        let t = Instant::now();
        let src = HttpSource::open(agent(), url, vec![], Some(len), None).unwrap();
        let hint = hint_from("audio/mp4", url);
        let mut tr = if streaming { Track::open_streaming(Box::new(src), hint, "audio/mp4") } else { Track::open(Box::new(src), hint) }.unwrap();
        let mut b = vec![];
        assert!(tr.next(&mut b).unwrap().is_some());
        let secs = t.elapsed().as_secs_f64();
        (secs, log.lock().unwrap().clone(), tr)
    }

    fn play_out(tr: &mut Track) -> f64 {
        let mut b = vec![];
        let mut frames = 0u64;
        while let Some(()) = tr.next(&mut b).unwrap() {
            frames += (b.len() / tr.channels as usize) as u64;
        }
        frames as f64 / tr.rate as f64
    }

    #[test]
    fn plays_once_the_first_range_is_in() {
        let data = song();
        let len = data.len() as u64;
        // the second range (from 256 KiB on) comes only after 3 s
        let opts = Opts { stall: Some((CHUNK, Duration::from_secs(3))), ..Default::default() };
        let s = serve(data.clone(), "audio/mp4", opts.clone());
        let (new, ranges, mut tr) = first_sound(&s.url, len, true, &s.ranges);
        assert!(new < 2.0, "streamed: first sound after {new:.2}s");
        assert_eq!(ranges[0], (0, CHUNK - 1));
        // r41's probe walked the whole file first: it waited for the second range
        let s2 = serve(data.clone(), "audio/mp4", opts);
        let (old, _, _) = first_sound(&s2.url, len, false, &s2.ranges);
        assert!(old >= 3.0, "whole-file probe: {old:.2}s");
        // and the stream plays to its end, every second of it
        let secs = play_out(&mut tr) + 0.05;
        assert!((secs - 60.0).abs() < 0.2, "{secs}");
        // tap to sound on a throttled line (~2 Mbit/s): printed for the notes
        let slow = Opts { rate: 256 * 1024, delay: Duration::from_millis(150), ..Default::default() };
        let a = serve(data.clone(), "audio/mp4", slow.clone());
        let b = serve(data.clone(), "audio/mp4", slow);
        let (streamed, _, _) = first_sound(&a.url, len, true, &a.ranges);
        let (walked, _, _) = first_sound(&b.url, len, false, &b.ranges);
        eprintln!("tap to sound, 377 KB song at 256 KiB/s, 150 ms a request: whole-file probe {walked:.2}s, streamed {streamed:.2}s");
        assert!(streamed < walked);
    }

    #[test]
    fn a_dropped_connection_goes_on_from_where_it_broke() {
        let _one = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());   // (r43)
        let data = song();
        let len = data.len() as u64;
        let s = serve(data, "audio/mp4", Opts { drop_at: Some(300_000), ..Default::default() });
        let (_, _, mut tr) = first_sound(&s.url, len, true, &s.ranges);
        let secs = play_out(&mut tr) + 0.05;
        assert!((secs - 60.0).abs() < 0.2, "the whole song after the drop: {secs}");
        let ranges = s.ranges.lock().unwrap().clone();
        assert!(ranges.iter().any(|(a, _)| *a > CHUNK && *a <= 300_000), "asked again from where it broke: {ranges:?}");
        assert!(!ranges.iter().skip(2).any(|(a, _)| *a == 0), "not from the start: {ranges:?}");
    }

    #[test]
    fn a_seek_past_what_is_fetched_fetches_from_there() {
        let data = song();
        let len = data.len() as u64;
        let s = serve(data, "audio/mp4", Opts { rate: 512 * 1024, ..Default::default() });
        let (_, _, mut tr) = first_sound(&s.url, len, true, &s.ranges);
        let landed = tr.seek(55.0).unwrap();
        assert!((landed - 55.0).abs() < 2.5, "landed at {landed}");
        let rest = play_out(&mut tr);
        assert!((landed + rest - 60.0).abs() < 0.3, "played on from there: {landed} + {rest}");
        assert!(s.ranges.lock().unwrap().iter().any(|(a, _)| *a == CHUNK));
    }

    /// r45 (owner's BubbleUPnP song): an M4A whose sound this player cannot decode says what it is
    /// (the test song with its sample entry renamed: Dolby Digital Plus, then a DRM-protected one)
    #[test]
    fn an_m4a_it_cannot_decode_is_named() {
        for (entry, want) in [(b"ec-3", "Can't play Dolby Digital Plus (E-AC-3) audio"), (b"enca", "Can't play DRM-protected audio")] {
            let mut data = song();
            let i = data.windows(4).position(|w| w == b"mp4a").expect("the test song's sample entry");
            data[i..i + 4].copy_from_slice(entry);
            let len = data.len() as u64;
            let s = serve(data, "audio/mp4", Opts::default());
            let src = HttpSource::open(agent(), &s.url, vec![], Some(len), None).unwrap();
            match Track::open_streaming(Box::new(src), hint_from("audio/mp4", ""), "audio/mp4") {
                Err(e) => assert_eq!(e, want),
                Ok(_) => panic!("{want}: opened"),
            }
        }
    }

    #[test]
    fn the_cache_file_is_complete_only_at_the_end() {
        let data = song();
        let len = data.len() as u64;
        let dir = std::env::temp_dir().join(format!("netplay-stream-cache-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let cache = Arc::new(crate::cache::AudioCache::new(dir.clone(), None));
        cache.start();
        let meta = crate::cache::Meta { mime: "audio/mp4".into(), ..Default::default() };
        // slow: the second range takes a while
        let s = serve(data.clone(), "audio/mp4", Opts { stall: Some((CHUNK, Duration::from_millis(1500))), ..Default::default() });
        let w = cache.begin("vidSTREAM01", len, &meta).unwrap();
        let src = HttpSource::open(agent(), &s.url, vec![], Some(len), Some(w)).unwrap();
        let mut tr = Track::open_streaming(Box::new(src), hint_from("audio/mp4", ""), "audio/mp4").unwrap();
        let mut b = vec![];
        assert!(tr.next(&mut b).unwrap().is_some(), "playing from the first range");
        assert!(!cache.is_complete("vidSTREAM01") && cache.hit("vidSTREAM01").is_none(), "not complete while the rest comes");
        let t = Instant::now();
        while !cache.is_complete("vidSTREAM01") {
            assert!(t.elapsed() < Duration::from_secs(10), "completed");
            std::thread::sleep(Duration::from_millis(50));
        }
        let h = cache.hit("vidSTREAM01").unwrap();
        assert_eq!(std::fs::read(&h.path).unwrap(), data, "the file is the song, byte for byte");
        // once complete, what playback wants comes from the file: nothing more asked
        let asked = s.ranges.lock().unwrap().len();
        let secs = play_out(&mut tr);
        assert!(secs > 55.0);
        assert_eq!(s.ranges.lock().unwrap().len(), asked, "{:?}", s.ranges.lock().unwrap());
        // an interrupted song is not complete
        let s2 = serve(data.clone(), "audio/mp4", Opts { stall: Some((CHUNK, Duration::from_secs(5))), ..Default::default() });
        let w = cache.begin("vidSTREAM02", len, &meta).unwrap();
        let src = HttpSource::open(agent(), &s2.url, vec![], Some(len), Some(w)).unwrap();
        drop(src);   // a skip before its end
        std::thread::sleep(Duration::from_millis(300));
        assert!(!cache.is_complete("vidSTREAM02") && cache.hit("vidSTREAM02").is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }
}

/// r43: the network changing under a stream. Why it hung (net.rs): ureq sends a request on a kept
/// connection with no time-out for its answer's headers; after a change of network nothing answers
/// and nothing resets it. Now every range has a deadline, a change ends what waits on the old
/// network at once (net::sweep) and the stream goes on from where it was.
#[cfg(test)]
mod network_tests {
    use super::test_server::{serve, Opts};
    use super::*;
    use crate::decode::{hint_from, Track};
    use std::io::Write;
    use std::net::TcpListener;
    use std::time::Instant;

    /// a server that answers the first request on each connection and none after it, with the
    /// connection kept open: a kept connection whose network went away
    fn answers_once_per_connection() -> (String, u16) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = l.local_addr().unwrap().port();
        std::thread::spawn(move || {
            for c in l.incoming() {
                let Ok(mut c) = c else { return };
                std::thread::spawn(move || {
                    let mut buf = [0u8; 4096];
                    let mut answered = false;
                    loop {
                        match c.read(&mut buf) {
                            Ok(0) | Err(_) => return,
                            Ok(_) if !answered => {
                                answered = true;
                                let _ = c.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: keep-alive\r\n\r\nok");
                            }
                            Ok(_) => {}   // (heard, never answered)
                        }
                    }
                });
            }
        });
        (format!("http://127.0.0.1:{port}/x"), port)
    }

    #[test]
    fn a_kept_connection_had_no_time_out() {
        let _one = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let (url, port) = answers_once_per_connection();
        // as the agents were before r43: connect and read time-outs (1 s here), nothing else
        let agent = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(1)).timeout_read(Duration::from_secs(1)).build();
        assert_eq!(agent.get(&url).call().unwrap().into_string().unwrap(), "ok");
        // the next request goes out on the kept connection, and waits past the read time-out
        let ended: Arc<Mutex<Option<Result<(), String>>>> = Arc::new(Mutex::new(None));
        let (a2, u2, e2) = (agent.clone(), url.clone(), ended.clone());
        std::thread::spawn(move || {
            let r = a2.get(&u2).call().map(|_| ()).map_err(|e| e.to_string());
            *e2.lock().unwrap() = Some(r);
        });
        std::thread::sleep(Duration::from_millis(2500));
        assert!(ended.lock().unwrap().is_none(), "a request on a kept connection waited past its 1 s read time-out");
        // a change of network ends it at once
        let t = Instant::now();
        assert!(crate::net::sweep(&|a| a.port() == port) >= 1);
        while ended.lock().unwrap().is_none() {
            assert!(t.elapsed() < Duration::from_secs(2), "ended by the sweep");
            std::thread::sleep(Duration::from_millis(10));
        }
        // (ureq asks a GET that found its kept connection closed again on a new one, which this
        // server answers; a POST's error goes to its caller, which asks again: net::retry)
        assert!(ended.lock().unwrap().as_ref().unwrap().is_ok(), "{:?}", ended.lock().unwrap());
        // with a deadline (every range has one), the same request ends by itself; tried again on
        // a new connection, it is answered (a new agent: the retry's connection is kept in the
        // other's pool, and would hang the next request there, as above)
        let agent = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(1)).timeout_read(Duration::from_secs(1)).build();
        assert_eq!(agent.get(&url).call().unwrap().into_string().unwrap(), "ok");
        let t = Instant::now();
        let r = get(&agent, &url, &[], None, Some(Duration::from_secs(1)));
        assert!(r.is_ok(), "{:?}", r.err());
        assert!(t.elapsed() < Duration::from_secs(3), "{:?}", t.elapsed());
    }

    fn song() -> Vec<u8> {
        std::fs::read(format!("{}/testdata/frag-sine-60s.m4a", env!("CARGO_MANIFEST_DIR"))).unwrap()
    }

    #[test]
    fn a_range_waiting_on_the_old_network_is_asked_again_at_once() {
        let _one = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let data = song();
        let len = data.len() as u64;
        // the song's second range is never answered (the network went away under it)
        let s = serve(data, "audio/mp4", Opts { hang_at: Some(CHUNK), ..Default::default() });
        let src = HttpSource::open(stream_agent(), &s.url, vec![], Some(len), None).unwrap();
        let mut tr = Track::open_streaming(Box::new(src), hint_from("audio/mp4", ""), "audio/mp4").unwrap();
        let port = s.port;
        let changed = Arc::new(Mutex::new(None::<Instant>));
        let c2 = changed.clone();
        std::thread::spawn(move || {
            // once the reader waits for that range: the network changes
            let t = Instant::now();
            while !stalled() && t.elapsed() < Duration::from_secs(10) {
                std::thread::sleep(Duration::from_millis(20));
            }
            std::thread::sleep(Duration::from_millis(300));
            *c2.lock().unwrap() = Some(Instant::now());
            crate::net::change_for_test(&|a| a.port() == port);
        });
        let mut b = vec![];
        let mut frames = 0u64;
        while let Some(()) = tr.next(&mut b).unwrap() {
            frames += (b.len() / tr.channels as usize) as u64;
        }
        let secs = frames as f64 / tr.rate as f64 + 0.05;
        assert!((secs - 60.0).abs() < 0.2, "the whole song: {secs}");
        let since = changed.lock().unwrap().expect("the network changed").elapsed();
        // (RANGE_DEADLINE alone would have taken 30 s)
        assert!(since < Duration::from_secs(5), "on at once after the change: {since:?}");
        assert!(s.ranges.lock().unwrap().iter().filter(|(a, _)| *a == CHUNK).count() >= 2, "{:?}", s.ranges.lock().unwrap());
    }

    #[test]
    fn what_a_failure_does_next() {
        let mut f = Fetching { epoch: 7, failing: None, offline: None, after_change: 0 };
        // the network up and as it was: tried again for GIVE_UP, then given up
        assert_eq!(f.failed("timed out", 7, true), Next::Wait(Duration::from_secs(2)));
        f.failing = Some(Instant::now() - GIVE_UP - Duration::from_secs(1));
        assert_eq!(f.failed("timed out", 7, true), Next::End("timed out".into()));
        // the network gone: waited for (the time does not count), for OFFLINE_WAIT at most
        let mut f = Fetching { epoch: 7, failing: Some(Instant::now() - GIVE_UP), offline: None, after_change: 0 };
        assert_eq!(f.failed("network unreachable", 7, false), Next::Wait(Duration::from_secs(1)));
        assert!(f.failing.is_none());
        f.offline = Some(Instant::now() - OFFLINE_WAIT);
        assert!(matches!(f.failed("network unreachable", 7, false), Next::End(_)));
        // the network changed: the same address once more at once, then the song asked for anew
        let mut f = Fetching { epoch: 7, failing: None, offline: None, after_change: 0 };
        assert_eq!(f.failed("connection reset", 8, true), Next::Now);
        assert_eq!(f.failed("connection reset", 8, true), Next::End(NET_CHANGED.into()));
        // at once when the server refuses the address (YouTube's are tied to the address that asked)
        let mut f = Fetching { epoch: 7, failing: None, offline: None, after_change: 0 };
        assert_eq!(f.failed("HTTP 403", 8, true), Next::End(NET_CHANGED.into()));
        // r45: refused on the same network: given up at once (the player decides), not for GIVE_UP
        let mut f = Fetching { epoch: 7, failing: None, offline: None, after_change: 0 };
        assert_eq!(f.failed("HTTP 403", 7, true), Next::End("HTTP 403".into()));
        assert_eq!(f.failed("HTTP 410", 7, true), Next::End("HTTP 410".into()));
        assert_eq!(f.failed("timed out", 7, true), Next::Wait(Duration::from_secs(2)));
        // a range that came after the change: the new network is the stream's
        let _one = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let now = crate::net::epoch();
        let mut f = Fetching { epoch: now.wrapping_sub(1), failing: None, offline: None, after_change: 0 };
        assert_eq!(f.failed("connection reset", now, true), Next::Now);
        f.ok();
        assert_eq!(f.failed("timed out", now, true), Next::Wait(Duration::from_secs(2)));
    }
}

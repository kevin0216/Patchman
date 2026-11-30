//! A seekable HTTP(S) byte source for the decoder: fetched in 256 KiB ranges by a background
//! thread that keeps ~4 MiB ahead of the read position (so a slow request never starves the DAC),
//! with a plain sequential stream as the fallback for servers that ignore Range.

use std::collections::BTreeMap;
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

const CHUNK: u64 = 256 * 1024;
const AHEAD: u64 = 16; // chunks
const BEHIND: u64 = 2;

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
}

fn parse_total(content_range: Option<&str>) -> Option<u64> {
    content_range?.rsplit('/').next()?.trim().parse().ok()
}

impl HttpSource {
    /// Opens `url`; blocks until the first chunk (or an error) arrives.
    pub fn open(agent: ureq::Agent, url: &str, headers: Vec<(String, String)>, known_len: Option<u64>) -> Result<Self, String> {
        let sh = Arc::new(Shared { cache: Mutex::new(Cache::default()), cv: Condvar::new(), stop: AtomicBool::new(false) });
        let (tx_ct, rx_ct) = std::sync::mpsc::channel::<String>();
        {
            let sh = sh.clone();
            let url = url.to_string();
            thread::Builder::new()
                .name("fetch".into())
                .stack_size(256 * 1024)
                .spawn(move || fetcher(agent, url, headers, known_len, sh, tx_ct))
                .map_err(|e| e.to_string())?;
        }
        let content_type = rx_ct.recv_timeout(Duration::from_secs(25)).unwrap_or_default();
        let src = HttpSource { sh, pos: 0, content_type };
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
        self.sh.stop.store(true, Ordering::SeqCst);
        self.sh.cv.notify_all();
    }
}

fn get(agent: &ureq::Agent, url: &str, headers: &[(String, String)], range: Option<(u64, u64)>) -> Result<ureq::Response, String> {
    let mut last = String::new();
    for attempt in 0..4 {
        if attempt > 0 {
            thread::sleep(Duration::from_millis(400 * attempt));
        }
        let mut req = agent.get(url);
        for (k, v) in headers {
            req = req.set(k, v);
        }
        if let Some((a, b)) = range {
            req = req.set("Range", &format!("bytes={a}-{b}"));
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

fn fetcher(agent: ureq::Agent, url: String, headers: Vec<(String, String)>, known_len: Option<u64>, sh: Arc<Shared>, tx_ct: std::sync::mpsc::Sender<String>) {
    // First request: a range, to learn whether the server honours ranges and how long the file is.
    let first = get(&agent, &url, &headers, Some((0, CHUNK - 1)));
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
    if !ranged {
        return stream_body(resp, sh);
    }
    let mut body = Vec::with_capacity(CHUNK as usize);
    if let Err(e) = resp.into_reader().take(CHUNK).read_to_end(&mut body) {
        sh.cache.lock().unwrap().error = Some(e.to_string());
        sh.cv.notify_all();
        return;
    }
    sh.cache.lock().unwrap().chunks.insert(0, Arc::new(body));
    sh.cv.notify_all();
    let total = total.unwrap_or(u64::MAX);
    let last_chunk = if total == u64::MAX { u64::MAX } else { (total.saturating_sub(1)) / CHUNK };
    loop {
        if sh.stop.load(Ordering::SeqCst) {
            return;
        }
        // the next missing chunk in [want, want + AHEAD]
        let next = {
            let mut c = sh.cache.lock().unwrap();
            let want = c.want;
            let lo = want.saturating_sub(BEHIND);
            c.chunks.retain(|&i, _| i >= lo && i <= want + AHEAD + 1);
            let mut n = None;
            for i in want..=(want + AHEAD).min(last_chunk) {
                if !c.chunks.contains_key(&i) {
                    n = Some(i);
                    break;
                }
            }
            if n.is_none() {
                let _ = sh.cv.wait_timeout(c, Duration::from_millis(500)).unwrap();
                continue;
            }
            n.unwrap()
        };
        let a = next * CHUNK;
        let b = (a + CHUNK - 1).min(total.saturating_sub(1));
        match get(&agent, &url, &headers, Some((a, b))).and_then(|r| {
            let mut v = Vec::with_capacity((b - a + 1) as usize);
            r.into_reader().take(b - a + 1).read_to_end(&mut v).map_err(|e| e.to_string())?;
            Ok(v)
        }) {
            Ok(v) => {
                sh.cache.lock().unwrap().chunks.insert(next, Arc::new(v));
                sh.cv.notify_all();
            }
            Err(e) => {
                sh.cache.lock().unwrap().error = Some(e);
                sh.cv.notify_all();
                return;
            }
        }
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
        loop {
            if let Some(ch) = c.chunks.get(&idx).cloned() {
                drop(c);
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
                return Err(io::Error::new(io::ErrorKind::Other, e.clone()));
            }
            if self.sh.stop.load(Ordering::SeqCst) {
                return Err(io::Error::new(io::ErrorKind::Interrupted, "stopped"));
            }
            c = self.sh.cv.wait_timeout(c, Duration::from_millis(250)).unwrap().0;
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

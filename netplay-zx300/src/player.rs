//! The playback engine: one queue (YouTube Music tracks or plain URLs from a DLNA controller),
//! decoded on its own thread and written to the headphone output. Pause and Stop let the device
//! go at once (Sony's player may want it); consecutive tracks at the same output rate keep the
//! output open, so an album plays without a gap.

use crate::decode::{hint_from, Track};
use crate::http::HttpSource;
use crate::output::Output;
use crate::resample::{output_rate, Converter};
use crate::yt;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct QItem {
    /// "yt" (v = video id) or "url"
    pub src: String,
    pub v: String,
    pub url: String,
    pub mime: String,
    pub t: String,
    pub a: String,
    pub al: String,
    /// remote artwork URL
    pub art: String,
    pub d: u32,
    /// r41: YouTube Music's kind of track (yt::Item::vt: ATV, OMV, UGC or ""), for keeping each song
    /// once when Autoplay and radios add to the queue (without_repeats); not in queue.json
    #[serde(skip)]
    pub vt: String,
}

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct State {
    /// stopped, loading, playing, paused, error
    pub st: String,
    pub src: String,
    pub t: String,
    pub a: String,
    pub al: String,
    pub art: String,
    pub pos: f64,
    pub dur: f64,
    pub idx: usize,
    pub qlen: usize,
    pub msg: String,
    pub fmt: String,
    /// lossless above 48 kHz or 16 bit (Sony shows such a format in yellow)
    pub hires: bool,
    /// bumped whenever the player wants Sony's player paused (it is about to take the output)
    pub want: u64,
    pub vol: u32,
    pub mute: bool,
    pub uri: String,
    /// changes on every track change
    pub seq: u64,
    /// the output in use: "sony" (Sony's sound service, its effects apply) or an ALSA device
    pub out: String,
    /// r33: the songs after the current one are shuffled
    pub shuffle: bool,
    /// r33: 0 off, 1 the current song, 2 the whole queue (Sony's RepeatMode numbers)
    pub repeat: u8,
    /// r39: bumped when Up next changes without its length or position changing (a song moved,
    /// a favourite), so the page reads the queue again
    pub qv: u64,
    /// r41: the player that played last, "net" (this one: YouTube Music or DLNA) or "sony" (Sony's),
    /// for the status bar, the mini player and the go-to-player button, which took a paused network
    /// player for the current one while Sony's played. "net" when this player starts playing
    /// (State::playing: a play, a resume, a queue or a radio); "sony" when Sony's player takes over
    /// (serve.rs: the yield command, from Patchman's hook in Sony's app or from Home, and the sony
    /// command). A pause or a stop of either leaves it. "sony" at start-up. A change bumps seq, so it
    /// is published with the change that made it.
    pub owner: String,
}

impl State {
    /// At start-up: stopped, full volume; r41: Sony's player played last (State::owner)
    pub fn initial() -> State {
        State { st: "stopped".into(), vol: 100, owner: "sony".into(), ..Default::default() }
    }
    /// r41: the network player plays: it owns what plays (State::owner)
    pub fn playing(&mut self) {
        self.st = "playing".into();
        self.own("net");
    }
    /// r41: the player that played last (State::owner), published at once (seq) when it changes
    pub fn own(&mut self, owner: &str) {
        if self.owner != owner {
            self.owner = owner.into();
            self.seq += 1;
        }
    }
}

pub enum Cmd {
    Play { items: Vec<QItem>, start: usize, radio: bool },
    /// "Play next" (after the current track) or "Add to queue" (at the end); while stopped, they play
    Insert { items: Vec<QItem>, next: bool },
    Append(Vec<QItem>),
    /// r39: Up next's row options: a song to play next (moved after the current one) or out of the
    /// queue, or dragged to `to`; `key` (item_key) finds it if the queue changed since the page
    /// read it
    Edit { from: usize, key: String, remove: bool, to: Option<usize> },
    SetNext(QItem),
    Pause,
    Resume,
    Toggle,
    Next,
    Prev,
    Seek(f64),
    Stop,
    Volume(u32),
    Mute(bool),
    /// Sony's player has started: stop and free the output
    Yield,
}

pub struct Shared {
    pub state: Mutex<State>,
    pub queue: Mutex<Vec<QItem>>,
    /// set when the owner signs in again: YouTube may be asked for streams straight away
    pub unblock: std::sync::atomic::AtomicBool,
    /// Autoplay: when a queue ends (an album, a playlist, a radio), YouTube Music's suggestions
    /// after its last track follow (netplay.conf autoplay=off turns it off)
    pub autoplay: std::sync::atomic::AtomicBool,
    /// r33: repeat (0 off, 1 one, 2 all)
    pub repeat: std::sync::atomic::AtomicU8,
    /// r33: the queue's order before shuffle (video ids or URLs), to put it back
    pub unshuffled: Mutex<Option<Vec<String>>>,
}

/// r33: a pseudo-random number (xorshift, seeded from the clock): shuffling needs nothing better
pub fn random(bound: usize) -> usize {
    use std::sync::atomic::{AtomicU64, Ordering};
    static STATE: AtomicU64 = AtomicU64::new(0);
    let mut x = STATE.load(Ordering::Relaxed);
    if x == 0 {
        x = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos() as u64).unwrap_or(1) | 1;
    }
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    STATE.store(x, Ordering::Relaxed);
    if bound == 0 { 0 } else { (x % bound as u64) as usize }
}

/// r33: shuffle `q` after `idx` in place (Fisher–Yates)
pub fn shuffle_after(q: &mut [QItem], idx: usize) {
    let start = (idx + 1).min(q.len());
    let rest = &mut q[start..];
    for i in (1..rest.len()).rev() {
        rest.swap(i, random(i + 1));
    }
}

/// r33: a queue item's identity, for putting the order back after shuffle
pub fn item_key(q: &QItem) -> String {
    if q.v.is_empty() { q.url.clone() } else { q.v.clone() }
}

/// r39: Up next's "Play next" (the song at `from`, or wherever `key` is now, moved after the
/// current one at `idx`) or "Remove"; the current one stays. The current song's new index, or None
/// when nothing changed.
pub fn edit_queue(q: &mut Vec<QItem>, idx: usize, from: usize, key: &str, remove: bool) -> Option<usize> {
    let from = match q.get(from) {
        Some(it) if item_key(it) == key => from,
        _ => q.iter().position(|it| item_key(it) == key)?,
    };
    if from == idx {
        return None;
    }
    let it = q.remove(from);
    let idx = if from < idx { idx - 1 } else { idx };
    if !remove {
        let at = (idx + 1).min(q.len());
        if at == from && from > idx {
            q.insert(at, it);
            return None; // already next
        }
        q.insert(at, it);
    }
    Some(idx)
}

/// r39: Up next's drag and drop: the song at `from` (or wherever `key` is now) to index `to` of the
/// queue as it will be; the current one may move too. The current song's new index, or None when
/// nothing changed.
pub fn move_queued(q: &mut Vec<QItem>, idx: usize, from: usize, key: &str, to: usize) -> Option<usize> {
    let from = match q.get(from) {
        Some(it) if item_key(it) == key => from,
        _ => q.iter().position(|it| item_key(it) == key)?,
    };
    let to = to.min(q.len() - 1);
    if to == from {
        return None;
    }
    let it = q.remove(from);
    q.insert(to, it);
    Some(if from == idx {
        to
    } else {
        let cur = if from < idx { idx - 1 } else { idx };
        if to <= cur { cur + 1 } else { cur }
    })
}

#[cfg(test)]
mod edit_tests {
    use super::*;
    fn q(keys: &[&str]) -> Vec<QItem> {
        keys.iter().map(|k| QItem { src: "yt".into(), v: k.to_string(), ..Default::default() }).collect()
    }
    fn keys(q: &[QItem]) -> String {
        q.iter().map(|i| i.v.as_str()).collect::<Vec<_>>().join(" ")
    }
    #[test]
    fn play_next_and_remove() {
        let mut v = q(&["a", "b", "c", "d", "e"]);
        // e to play after c (the current one)
        assert_eq!(edit_queue(&mut v, 2, 4, "e", false), Some(2));
        assert_eq!(keys(&v), "a b c e d");
        // a (already played) to play next: the current one moves up one
        assert_eq!(edit_queue(&mut v, 2, 0, "a", false), Some(1));
        assert_eq!(keys(&v), "b c a e d");
        // already next: nothing
        assert_eq!(edit_queue(&mut v, 1, 2, "a", false), None);
        // remove one after and one before the current one
        assert_eq!(edit_queue(&mut v, 1, 4, "d", true), Some(1));
        assert_eq!(keys(&v), "b c a e");
        assert_eq!(edit_queue(&mut v, 1, 0, "b", true), Some(0));
        assert_eq!(keys(&v), "c a e");
        // never the current one; a stale index is found by its key; an unknown key does nothing
        assert_eq!(edit_queue(&mut v, 0, 0, "c", true), None);
        assert_eq!(edit_queue(&mut v, 0, 1, "e", true), Some(0));
        assert_eq!(keys(&v), "c a");
        assert_eq!(edit_queue(&mut v, 0, 1, "zz", true), None);
        assert_eq!(keys(&v), "c a");
    }
    #[test]
    fn drag_and_drop() {
        let mut v = q(&["a", "b", "c", "d", "e"]);
        // d (after c, the current one) up before b: c moves down one
        assert_eq!(move_queued(&mut v, 2, 3, "d", 1), Some(3));
        assert_eq!(keys(&v), "a d b c e");
        // a down to the end: c moves up one
        assert_eq!(move_queued(&mut v, 3, 0, "a", 4), Some(2));
        assert_eq!(keys(&v), "d b c e a");
        // the current one itself, to the top
        assert_eq!(move_queued(&mut v, 2, 2, "c", 0), Some(0));
        assert_eq!(keys(&v), "c d b e a");
        // past the end is the end; in place is nothing; a stale index is found by its key
        assert_eq!(move_queued(&mut v, 0, 1, "d", 99), Some(0));
        assert_eq!(keys(&v), "c b e a d");
        assert_eq!(move_queued(&mut v, 0, 1, "b", 1), None);
        assert_eq!(move_queued(&mut v, 0, 3, "e", 3), Some(0));
        assert_eq!(keys(&v), "c b a e d");
        // after the current one, behind it: no change to its index
        assert_eq!(move_queued(&mut v, 0, 4, "d", 2), Some(0));
        assert_eq!(keys(&v), "c b d a e");
    }
}

enum Flow {
    Next,
    Prev,
    Jump(usize),
    Stop,
    Ended,
}

pub fn spawn(yt: Arc<yt::Client>, rx: Receiver<Cmd>, tx: Sender<Cmd>) -> Arc<Shared> {
    let sh = Arc::new(Shared { state: Mutex::new(State::initial()), queue: Mutex::new(vec![]), unblock: Default::default(), autoplay: std::sync::atomic::AtomicBool::new(true), repeat: Default::default(), unshuffled: Mutex::new(None) });
    let s2 = sh.clone();
    std::thread::Builder::new()
        .name("player".into())
        .stack_size(1024 * 1024)
        .spawn(move || Engine { yt, sh: s2, rx, tx, out: None, vol: 100, mute: false, radio: false, idx: 0, fails: 0, yt_blocked_until: None }.run())
        .expect("player thread");
    sh
}

struct Engine {
    yt: Arc<yt::Client>,
    sh: Arc<Shared>,
    rx: Receiver<Cmd>,
    tx: Sender<Cmd>,
    out: Option<Output>,
    vol: u32,
    mute: bool,
    radio: bool,
    idx: usize,
    /// failures in a row (an unplayable track is skipped once; a second stops)
    fails: u32,
    /// YouTube asked this player to prove it is not a bot: no stream requests until then
    yt_blocked_until: Option<Instant>,
}

/// YouTube's bot check ("Sign in to confirm you're not a bot") or a refused stream: playback stops
/// and YouTube is left alone for a while; nothing tries to get around it.
const YT_BLOCKED: &str = "YouTube is asking this Walkman to sign in to prove it is not a bot. Playback stopped; sign in from YouTube Music \u{25b8} Sign in, or try again later.";
const YT_BLOCKED_SIGNED_IN: &str = "YouTube refused this Walkman's sign-in (it may have expired). Playback stopped; sign in again from YouTube Music \u{25b8} Sign in.";
const YT_COOLDOWN: Duration = Duration::from_secs(15 * 60);

fn is_bot_check(e: &str) -> bool {
    let l = e.to_lowercase();
    l.contains("not a bot") || l.contains("sign in to confirm") || l.contains("http 403")
}

impl Engine {
    fn blocked_msg(&self) -> &'static str {
        if self.yt.signed_in() { YT_BLOCKED_SIGNED_IN } else { YT_BLOCKED }
    }

    fn set<F: FnOnce(&mut State)>(&self, f: F) {
        let mut s = self.sh.state.lock().unwrap();
        f(&mut s);
    }

    fn qlen(&self) -> usize {
        self.sh.queue.lock().unwrap().len()
    }

    /// Rows added at the end: a radio's after its first song (start, restart), Autoplay's when the
    /// queue runs out; r41: without the tracks and songs already queued
    fn append(&self, items: Vec<QItem>) {
        let mut q = self.sh.queue.lock().unwrap();
        let fresh = without_repeats(&q, items);
        q.extend(fresh);
    }

    /// Put tracks after the current one ("Play next") or at the end ("Add to queue").
    fn insert(&mut self, items: Vec<QItem>, next: bool) {
        {
            let mut q = self.sh.queue.lock().unwrap();
            if next {
                let at = (self.idx + 1).min(q.len());
                for (k, it) in items.into_iter().enumerate() {
                    q.insert(at + k, it);
                }
            } else {
                q.extend(items);
            }
        }
        let n = self.qlen();
        self.set(|s| s.qlen = n);
    }

    /// r39: move a song to play next or where it was dragged, or remove it (never the current one)
    fn edit(&mut self, from: usize, key: &str, remove: bool, to: Option<usize>) {
        let done = match to {
            Some(t) => move_queued(&mut self.sh.queue.lock().unwrap(), self.idx, from, key, t),
            None => edit_queue(&mut self.sh.queue.lock().unwrap(), self.idx, from, key, remove),
        };
        if let Some(i) = done {
            self.idx = i;
            let n = self.qlen();
            self.set(|s| { s.qlen = n; s.idx = i; s.qv += 1; });
        }
    }

    fn run(mut self) {
        loop {
            // idle: wait for something to play
            match self.rx.recv() {
                Ok(Cmd::Play { items, start, radio }) => self.start(items, start, radio),
                Ok(Cmd::SetNext(it)) => {
                    // a DLNA SetAVTransportURI while stopped: just remember it
                    *self.sh.queue.lock().unwrap() = vec![it.clone()];
                    self.idx = 0;
                    self.set(|s| { s.uri = it.url.clone(); s.t = it.t.clone(); s.a = it.a.clone(); s.al = it.al.clone(); s.art = it.art.clone(); s.dur = it.d as f64; s.qlen = 1; s.idx = 0; s.seq += 1; s.st = "stopped".into(); s.pos = 0.0; });
                    continue;
                }
                Ok(Cmd::Resume) | Ok(Cmd::Toggle) => {
                    if self.qlen() > 0 {
                        let i = self.idx;
                        self.play_from(i);
                    }
                    continue;
                }
                Ok(Cmd::Volume(v)) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); continue; }
                Ok(Cmd::Mute(m)) => { self.mute = m; self.set(|s| s.mute = m); continue; }
                Ok(Cmd::Append(v)) => { self.append(v); let n = self.qlen(); self.set(|s| s.qlen = n); continue; }
                Ok(Cmd::Insert { items, next }) => {
                    // stopped: "Play next" plays them now; "Add to queue" too when nothing is queued
                    if next || self.qlen() == 0 { self.start(items, 0, false) } else { self.insert(items, false) }
                    continue;
                }
                Ok(Cmd::Edit { from, key, remove, to }) => { self.edit(from, &key, remove, to); continue; }
                Ok(_) => continue,
                Err(_) => return,
            }
        }
    }

    /// r33: a new queue is shuffled after its first song while shuffle is on
    fn shuffle_new(&self, start: usize) -> usize {
        if !self.sh.state.lock().unwrap().shuffle {
            return start;
        }
        let mut q = self.sh.queue.lock().unwrap();
        *self.sh.unshuffled.lock().unwrap() = Some(q.iter().map(item_key).collect());
        let start = start.min(q.len().saturating_sub(1));
        if start > 0 && start < q.len() {
            q.swap(0, start); // the chosen song first, the rest in random order
        }
        shuffle_after(&mut q, 0);
        0
    }

    fn start(&mut self, items: Vec<QItem>, start: usize, radio: bool) {
        let n = items.len();
        *self.sh.queue.lock().unwrap() = items;
        let start = self.shuffle_new(start);
        self.radio = radio;
        self.set(|s| s.qlen = n);
        if radio && n > 0 {
            // fetch YouTube Music's radio for the first track and append it behind
            let yt = self.yt.clone();
            let tx = self.tx.clone();
            let v = self.sh.queue.lock().unwrap()[start.min(n - 1)].v.clone();
            let sh = self.sh.clone();
            std::thread::spawn(move || {
                if let Ok(more) = yt.up_next(&v) {
                    fill_lengths(&sh, &more);
                    let items: Vec<QItem> = more.into_iter().filter(|i| i.v != v).map(|i| yt_item(&i)).collect();
                    let _ = tx.send(Cmd::Append(items));
                }
            });
        }
        self.play_from(start);
    }

    /// Play the queue from `i` until it ends or is stopped.
    fn play_from(&mut self, mut i: usize) {
        loop {
            let n = self.qlen();
            if i >= n {
                break;
            }
            self.idx = i;
            let flow = self.play_one(i);
            // r39: Up next may have moved the current song meanwhile (a song before it moved or removed)
            i = self.idx;
            // r33: a skip drops what the output still holds of the last song (a natural end plays
            // straight on into the next one)
            if matches!(flow, Flow::Next | Flow::Prev | Flow::Jump(_)) {
                if let Some(o) = self.out.as_mut() {
                    o.flush();
                }
            }
            let repeat_all = self.sh.repeat.load(std::sync::atomic::Ordering::SeqCst) == 2;
            match flow {
                Flow::Next | Flow::Ended => {
                    i += 1;
                    if i >= self.qlen() && repeat_all {
                        i = 0;
                    }
                }
                Flow::Prev => i = if i == 0 && repeat_all { self.qlen().saturating_sub(1) } else { i.saturating_sub(1) },
                Flow::Jump(j) => i = j,
                Flow::Stop => {
                    self.out = None;
                    self.set(|s| { if s.st != "error" { s.st = "stopped".into(); } s.pos = 0.0; });
                    return;
                }
            }
        }
        self.out = None;
        self.set(|s| { s.st = "stopped".into(); s.pos = 0.0; s.msg.clear(); });
    }

    fn resolve(&mut self, it: &QItem) -> Result<(String, Vec<(String, String)>, Option<u64>, QItem), String> {
        if it.src == "yt" {
            if self.sh.unblock.swap(false, std::sync::atomic::Ordering::SeqCst) {
                self.yt_blocked_until = None;
            }
            if let Some(t) = self.yt_blocked_until {
                if Instant::now() < t {
                    return Err(self.blocked_msg().into());
                }
            }
            // signed in: YouTube's TV client with the owner's session (yt.rs stream_tv); if that
            // fails for another reason than an out-of-date player, the signed-out client is tried
            let s = if self.yt.signed_in() {
                match self.yt.stream_tv(&it.v) {
                    Ok(s) => s,
                    Err(e) if e == yt::NEED_PREPARE || e == crate::jsc::SHORT_OF_MEMORY => return Err(e),
                    Err(e) => {
                        eprintln!("[netplayd] signed-in stream failed ({e}); trying signed out");
                        self.yt.stream(&it.v).map_err(|e2| if is_bot_check(&e2) { e } else { e2 })?
                    }
                }
            } else {
                self.yt.stream(&it.v)?
            };
            let mut meta = it.clone();
            if meta.t.is_empty() { meta.t = s.title.clone(); }
            if meta.a.is_empty() { meta.a = s.author.clone(); }
            if meta.art.is_empty() { meta.art = s.th.clone(); }
            if meta.d == 0 { meta.d = s.seconds; }
            Ok((s.url, vec![("User-Agent".into(), s.ua)], Some(s.length).filter(|l| *l > 0), meta))
        } else {
            Ok((it.url.clone(), vec![("User-Agent".into(), "Walkman NW-ZX300 Patchman/1".into())], None, it.clone()))
        }
    }

    fn play_one(&mut self, i: usize) -> Flow {
        let it = match self.sh.queue.lock().unwrap().get(i).cloned() {
            Some(x) => x,
            None => return Flow::Ended,
        };
        // awake while the track loads (the output holds its own wake lock once open)
        let loading = crate::output::WakeLock::take("netplayd-load");
        self.set(|s| {
            s.st = "loading".into(); s.src = it.src.clone(); s.t = it.t.clone(); s.a = it.a.clone(); s.al = it.al.clone();
            s.art = it.art.clone(); s.dur = it.d as f64; s.pos = 0.0; s.idx = i; s.msg.clear(); s.uri = it.url.clone(); s.seq += 1;
        });
        let opened = self.resolve(&it).and_then(|(url, headers, len, meta)| {
            let src = HttpSource::open(self.yt.agent().clone(), &url, headers, len)?;
            let bytes = src.len();
            let hint = hint_from(if meta.mime.is_empty() { src.content_type() } else { &meta.mime }, &url);
            let tr = Track::open(Box::new(src), hint)?;
            Ok((tr, meta, bytes))
        });
        let (mut tr, meta, bytes) = match opened {
            Ok(x) => {
                // r39: the stream knows the length: Up next shows it from now on
                if x.1.d > 0 {
                    if let Some(q) = self.sh.queue.lock().unwrap().get_mut(i) {
                        if q.d == 0 && q.v == x.1.v { q.d = x.1.d; }
                    }
                }
                x
            }
            Err(e) => {
                if it.src == "yt" && is_bot_check(&e) {
                    if self.yt_blocked_until.map_or(true, |t| Instant::now() >= t) {
                        eprintln!("[netplayd] youtube refused a stream ({e}); no stream requests for 15 min");
                        self.yt_blocked_until = Some(Instant::now() + YT_COOLDOWN);
                    }
                    self.fails = 0;
                    let m = self.blocked_msg();
                    self.set(|s| { s.st = "error".into(); s.msg = m.into(); });
                    return Flow::Stop;
                }
                if e == yt::NEED_PREPARE || e == crate::jsc::SHORT_OF_MEMORY {
                    self.fails = 0;
                    self.set(|s| { s.st = "error".into(); s.msg = e.clone(); });
                    return Flow::Stop;
                }
                self.fails += 1;
                self.set(|s| { s.st = "error".into(); s.msg = e.clone(); });
                if self.fails >= 2 {
                    self.fails = 0;
                    return Flow::Stop;
                }
                // one track that will not play: skip it after a moment, unless told otherwise
                return match self.rx.recv_timeout(Duration::from_secs(2)) {
                    Ok(Cmd::Stop) | Ok(Cmd::Yield) | Ok(Cmd::Pause) | Ok(Cmd::Toggle) => Flow::Stop,
                    Ok(Cmd::Prev) => Flow::Prev,
                    Ok(Cmd::Play { items, start, radio }) => Flow::Jump(self.restart(items, start, radio)),
                    Ok(Cmd::Volume(v)) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); Flow::Next }
                    Ok(Cmd::Mute(m)) => { self.mute = m; self.set(|s| s.mute = m); Flow::Next }
                    Ok(Cmd::Append(v)) => { self.append(v); Flow::Next }
                    Ok(Cmd::Insert { items, next }) => { self.insert(items, next); Flow::Next }
                    Ok(Cmd::Edit { from, key, remove, to }) => { self.edit(from, &key, remove, to); Flow::Next }
                    _ => Flow::Next,
                };
            }
        };
        self.fails = 0;
        let rate = output_rate(tr.rate);
        let mut conv = Converter::new(tr.rate, rate, tr.channels as usize, tr.bits);
        conv.volume = if self.mute { 0 } else { self.vol };
        let dur = if tr.seconds > 0.0 { tr.seconds } else { meta.d as f64 };
        let (fmt, hires) = sony_format(&tr.codec, tr.rate, tr.bits, bytes, dur);
        self.set(|s| {
            s.t = if meta.t.is_empty() { tr.title.clone() } else { meta.t.clone() };
            s.a = if meta.a.is_empty() { tr.artist.clone() } else { meta.a.clone() };
            // (a YouTube song queued before the count was told apart has its count as the album)
            s.al = if meta.al.is_empty() { tr.album.clone() } else if meta.src == "yt" && is_count(&meta.al) { String::new() } else { meta.al.clone() };
            s.art = meta.art.clone(); s.dur = dur; s.fmt = fmt.clone(); s.hires = hires;
        });
        // the output: reuse an open one at the same rate, otherwise ask Sony's player to let go
        if self.out.as_ref().map_or(true, |o| o.rate != rate) {
            self.out = None;
            self.set(|s| s.want += 1);
            match Output::open(rate, Duration::from_secs(6), &|| true) {
                Ok(o) => { let dev = o.device.clone(); self.out = Some(o); self.set(|s| s.out = dev); }
                Err(e) => {
                    self.set(|s| { s.st = "error".into(); s.msg = e; });
                    return Flow::Stop;
                }
            }
        }
        drop(loading);
        self.set(|s| s.playing());   // (r41: and the player that played last)
        let mut base = 0.0f64; // seconds at the last seek
        let mut frames = 0u64; // decoded since `base`
        let mut block = Vec::with_capacity(8192);
        let mut pcm = Vec::with_capacity(16384);
        let mut last_pub = Instant::now();
        loop {
            // commands first
            loop {
                match self.rx.try_recv() {
                    Ok(c) => match c {
                        Cmd::Pause | Cmd::Toggle => {
                            let pos = base + frames as f64 / tr.rate as f64;
                            match self.paused(pos, &mut tr) {
                                Some(f) => return f,
                                None => {
                                    // resumed (possibly after a seek while paused)
                                    let p = self.sh.state.lock().unwrap().pos;
                                    base = p; frames = 0;
                                    if self.out.is_none() {
                                        self.set(|s| s.want += 1);
                                        match Output::open(rate, Duration::from_secs(6), &|| true) {
                                            Ok(o) => { let dev = o.device.clone(); self.out = Some(o); self.set(|s| s.out = dev); }
                                            Err(e) => { self.set(|s| { s.st = "error".into(); s.msg = e; }); return Flow::Stop; }
                                        }
                                    }
                                    self.set(|s| s.playing());   // (r41: and the player that played last)
                                }
                            }
                        }
                        Cmd::Resume => {}
                        Cmd::Seek(t) => {
                            // the target at once (the seek itself waits for the stream from there)
                            self.set(|s| s.pos = t.max(0.0));
                            if let Ok(l) = tr.seek(t) { base = l; frames = 0; self.set(|s| s.pos = l); }
                            // r33: the old position's sound still queued is dropped
                            if let Some(o) = self.out.as_mut() { o.flush(); }
                        }
                        Cmd::Next => return Flow::Next,
                        Cmd::Prev => {
                            let pos = base + frames as f64 / tr.rate as f64;
                            if pos > 3.0 { if let Ok(l) = tr.seek(0.0) { base = l; frames = 0; } } else { return Flow::Prev; }
                        }
                        Cmd::Stop | Cmd::Yield => return Flow::Stop,
                        Cmd::Volume(v) => { self.vol = v.min(100); conv.volume = if self.mute { 0 } else { self.vol }; self.set(|s| s.vol = v.min(100)); }
                        Cmd::Mute(m) => { self.mute = m; conv.volume = if m { 0 } else { self.vol }; self.set(|s| s.mute = m); }
                        Cmd::Append(v) => { self.append(v); let n = self.qlen(); self.set(|s| s.qlen = n); }
                        Cmd::Insert { items, next } => self.insert(items, next),
                        Cmd::Edit { from, key, remove, to } => self.edit(from, &key, remove, to),
                        Cmd::SetNext(it) => {
                            let mut q = self.sh.queue.lock().unwrap();
                            q.truncate(i + 1);
                            q.push(it);
                            let n = q.len();
                            drop(q);
                            self.set(|s| s.qlen = n);
                        }
                        Cmd::Play { items, start, radio } => { let j = self.restart(items, start, radio); return Flow::Jump(j); }
                    },
                    Err(_) => break,
                }
            }
            match tr.next(&mut block) {
                Ok(Some(())) => {
                    frames += (block.len() / tr.channels.max(1) as usize) as u64;
                    pcm.clear();
                    conv.push(&block, &mut pcm);
                    let failed = match self.out.as_mut() { Some(o) => o.write(&pcm).err(), None => None };
                    if let Some(e) = failed {
                        // aplay went away (the Walkman suspended, or the device was taken): open
                        // the output again once and carry on
                        eprintln!("[netplayd] {e}; opening the output again");
                        self.out = None;
                        match Output::open(rate, Duration::from_secs(3), &|| true) {
                            Ok(mut o) => { let _ = o.write(&pcm); let dev = o.device.clone(); self.out = Some(o); self.set(|s| s.out = dev); }
                            Err(_) => {
                                self.set(|s| { s.st = "error".into(); s.msg = e; });
                                return Flow::Stop;
                            }
                        }
                    }
                }
                Ok(None) => {
                    let repeat = self.sh.repeat.load(std::sync::atomic::Ordering::SeqCst);
                    // r33: repeat one: the same song from its start, on the same stream
                    if repeat == 1 {
                        if let Ok(l) = tr.seek(0.0) {
                            base = l;
                            frames = 0;
                            self.set(|s| s.pos = l);
                            continue;
                        }
                    }
                    let n = self.qlen();
                    // with repeat all the queue starts over instead of growing
                    let autoplay = self.sh.autoplay.load(std::sync::atomic::Ordering::SeqCst) && repeat != 2;
                    let last = self.sh.queue.lock().unwrap().last().map(|q| q.v.clone()).unwrap_or_default();
                    if self.idx + 1 >= n && (self.radio || autoplay) && repeat != 2 && !last.is_empty() {   // (r39: idx, as Up next may move it)
                        // the queue ran out: YouTube Music's suggestions after the last track
                        if let Ok(more) = self.yt.up_next(&last) {
                            fill_lengths(&self.sh, &more);
                            // (r41: not the songs already queued; up_next keeps YouTube Music's song over its video)
                            self.append(more.iter().map(yt_item).collect());
                            let n = self.qlen();
                            self.set(|s| s.qlen = n);
                        }
                    }
                    return Flow::Ended;
                }
                Err(e) => {
                    self.set(|s| s.msg = e.clone());
                    return Flow::Next;
                }
            }
            if last_pub.elapsed() >= Duration::from_millis(250) {
                let pos = base + frames as f64 / tr.rate as f64;
                self.set(|s| s.pos = pos);
                last_pub = Instant::now();
            }
        }
    }

    fn restart(&mut self, items: Vec<QItem>, _start: usize, radio: bool) -> usize {
        let n = items.len();
        *self.sh.queue.lock().unwrap() = items;
        let _start = self.shuffle_new(_start);
        self.radio = radio;
        self.set(|s| s.qlen = n);
        if radio && n > 0 {
            let yt = self.yt.clone();
            let tx = self.tx.clone();
            let v = self.sh.queue.lock().unwrap()[_start.min(n - 1)].v.clone();
            let sh = self.sh.clone();
            std::thread::spawn(move || {
                if let Ok(more) = yt.up_next(&v) {
                    fill_lengths(&sh, &more);
                    let items: Vec<QItem> = more.into_iter().filter(|i| i.v != v).map(|i| yt_item(&i)).collect();
                    let _ = tx.send(Cmd::Append(items));
                }
            });
        }
        _start
    }

    /// Paused at `pos`: the output is released; wait for Resume (None), or a command that ends
    /// this track (Some).
    fn paused(&mut self, pos: f64, tr: &mut Track) -> Option<Flow> {
        // r33: the state first (the page shows the pause at once), then the device goes
        self.set(|s| { s.st = "paused".into(); s.pos = pos; });
        self.out = None;
        let since = Instant::now();
        loop {
            match self.rx.recv_timeout(Duration::from_secs(1)) {
                Ok(Cmd::Resume) | Ok(Cmd::Toggle) => return None,
                Ok(Cmd::Pause) => {}
                Ok(Cmd::Seek(t)) => { self.set(|s| s.pos = t.max(0.0)); if let Ok(l) = tr.seek(t) { self.set(|s| s.pos = l); } }
                Ok(Cmd::Next) => return Some(Flow::Next),
                Ok(Cmd::Prev) => return Some(Flow::Prev),
                Ok(Cmd::Stop) | Ok(Cmd::Yield) => return Some(Flow::Stop),
                Ok(Cmd::Volume(v)) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); }
                Ok(Cmd::Mute(m)) => { self.mute = m; self.set(|s| s.mute = m); }
                Ok(Cmd::Append(v)) => { self.append(v); let n = self.qlen(); self.set(|s| s.qlen = n); }
                Ok(Cmd::Insert { items, next }) => self.insert(items, next),
                Ok(Cmd::Edit { from, key, remove, to }) => self.edit(from, &key, remove, to),
                Ok(Cmd::SetNext(it)) => { let mut q = self.sh.queue.lock().unwrap(); q.truncate(self.idx + 1); q.push(it); }
                Ok(Cmd::Play { items, start, radio }) => { let j = self.restart(items, start, radio); return Some(Flow::Jump(j)); }
                Err(RecvTimeoutError::Timeout) => {
                    // a long pause: YouTube's stream URLs expire after some hours; stop after 2 h
                    if since.elapsed() > Duration::from_secs(7200) { return Some(Flow::Stop); }
                }
                Err(RecvTimeoutError::Disconnected) => return Some(Flow::Stop),
            }
        }
    }
}

/// The format as Sony's status bar writes it (seen on the ZX300: "FLAC 48 kHz / 24 bit"): lossless
/// "FLAC 96 kHz / 24 bit", lossy "AAC 128 kbps"
/// (the average bit rate, put on the usual step when it is within 6% of one), and whether it is
/// hi-res (lossless above 48 kHz or 16 bit).
pub fn sony_format(codec: &str, rate: u32, bits: u32, bytes: Option<u64>, secs: f64) -> (String, bool) {
    let c = codec.to_lowercase();
    let lossless = c.contains("flac") || c.contains("alac") || c.contains("pcm") || c.contains("wav");
    let name = if c.contains("flac") { "FLAC" } else if c.contains("alac") { "ALAC" } else if c.contains("pcm") || c.contains("wav") { "WAV" }
        else if c.contains("aac") { "AAC" } else if c.contains("mp3") || c.contains("mpa") { "MP3" } else if c.contains("vorbis") { "Ogg Vorbis" } else { "" };
    if lossless {
        let khz = if rate % 1000 == 0 { format!("{}", rate / 1000) } else { format!("{:.1}", rate as f64 / 1000.0) };
        return (format!("{name} {khz} kHz / {bits} bit"), rate > 48000 || bits > 16);
    }
    let kbps = match bytes {
        Some(b) if secs > 1.0 => {
            let k = b as f64 * 8.0 / secs / 1000.0;
            [64.0, 96.0, 128.0, 160.0, 192.0, 256.0, 320.0].iter().copied()
                .find(|s| (k - s).abs() / s < 0.06).unwrap_or(k.round())
        }
        _ => 0.0,
    };
    (if kbps > 0.0 { format!("{name} {} kbps", kbps as u32) } else { name.to_string() }, false)
}

/// r39: lengths from a YouTube list (a radio's entries say theirs) onto queued entries that have
/// none: rows from Home and search do not carry a length, so Up next showed some songs without one.
fn fill_lengths(sh: &Shared, items: &[yt::Item]) {
    let mut q = sh.queue.lock().unwrap();
    for e in q.iter_mut().filter(|e| e.d == 0 && !e.v.is_empty()) {
        if let Some(m) = items.iter().find(|m| m.v == e.v && m.d > 0) {
            e.d = m.d;
        }
    }
}

pub fn yt_item(i: &yt::Item) -> QItem {
    let (artist, album) = split_byline(&i.s);
    QItem { src: "yt".into(), v: i.v.clone(), t: i.t.clone(), a: artist, al: album, art: yt::art_url(&i.th, 544), d: i.d, vt: i.vt.clone(), ..Default::default() }
}

/// r41: what Autoplay or a radio adds to the queue, without the tracks and songs already in it or
/// earlier in `items` (yt::same_song: "Blinding Lights (Official Video)" after "Blinding Lights"):
/// Up next showed a song twice, as YouTube's music video and as YouTube Music's song
fn without_repeats(queue: &[QItem], items: Vec<QItem>) -> Vec<QItem> {
    let song = |q: &QItem| yt::song_of(&q.t, &q.a, q.d, &q.vt);
    let mut have: Vec<yt::Song> = queue.iter().filter(|q| q.src == "yt").map(song).collect();
    let mut out = Vec::with_capacity(items.len());
    for it in items {
        if it.src != "yt" {
            out.push(it);   // (a DLNA controller's queue is its own)
            continue;
        }
        let s = song(&it);
        if queue.iter().chain(out.iter()).any(|q: &QItem| q.src == "yt" && !it.v.is_empty() && q.v == it.v)
            || have.iter().any(|h| yt::same_song(h, &s)) {
            continue;
        }
        have.push(s);
        out.push(it);
    }
    out
}

/// "Song • Artist • 1.2M plays" / "Artist • Album" → (artist, album). YouTube writes the byline in
/// the language asked for (Sony's): the kind and the counts in Japanese, Chinese, Korean too
/// (r39: "FLAVOR FOLEY • 525万回視聴" showed the views as the album on Now Playing).
/// (r41: also yt::one_per_song's artist.) r41: the kind, written first, is any of yt::kind_word's
/// (Single, EP, Album, 單曲, 迷你專輯, 專輯, シングル, アルバム, …, not only Song, Video, Episode),
/// and a release year ("2026", "2026年") is never the artist: "單曲 • 2026年" names none; a bare year
/// after the artist is still an album ("Taylor Swift • 1989"), one written as a year ("2026年") is not.
pub(crate) fn split_byline(s: &str) -> (String, String) {
    let mut parts: Vec<&str> = s.split(" • ").map(str::trim).filter(|p| !p.is_empty()).collect();
    if parts.first().is_some_and(|p| yt::kind_word(p).is_some()) {
        parts.remove(0);
    }
    let skip = |p: &&str| {
        let l = p.to_lowercase();
        is_count(p) || (yt::is_year(p) && !p.chars().all(|c| c.is_ascii_digit()))
            // a duration ("2:29", "1:02:05"), which search rows end with
            || (l.contains(':') && l.chars().all(|c| c.is_ascii_digit() || c == ':'))
    };
    let rest: Vec<&str> = parts.into_iter().filter(|p| !skip(p)).collect();
    let Some(at) = rest.iter().position(|p| !yt::is_year(p)) else { return (String::new(), String::new()) };
    (rest[at].to_string(), rest.get(at + 1).map(|s| s.to_string()).unwrap_or_default())
}

/// a play, view or like count ("1.2M plays", "525万回視聴", "再生回数 55万 回", "52萬次觀看", "조회수 52만회")
/// r41: and a music video's like count in Sony's languages ("11M likes", "1161萬 人表示喜歡", "高評価
/// 1161万 件"): only the English one was known, so in Chinese and Japanese the likes were taken for
/// the album, and Now Playing and Up next showed them under the artist
pub fn is_count(p: &str) -> bool {
    let l = p.to_lowercase();
    if l.ends_with("plays") || l.ends_with("views") || l.ends_with("likes") {
        return true;
    }
    const WORDS: &[&str] = &[" play", " view", " like", "回", "次", "회", "視聴", "再生", "觀看", "观看", "播放", "조회", "재생",
        "aufrufe", "vues", "visualizaciones", "reproducciones", "visualizações", "visualizzazioni", "weergaven", "просмотр", "lượt",
        "喜歡", "喜欢", "高評価", "좋아요", "j’aime", "j'aime", "me gusta", "mi piace", "curtida"];
    l.chars().any(|c| c.is_ascii_digit()) && WORDS.iter().any(|w| l.contains(w))
}

#[cfg(test)]
mod byline_tests {
    use super::*;

    #[test]
    fn counts_and_kinds_in_other_languages() {
        assert_eq!(split_byline("FLAVOR FOLEY • 525万回視聴"), ("FLAVOR FOLEY".into(), String::new()));
        assert_eq!(split_byline("周杰倫 • 再生回数 55万 回 • 4:29"), ("周杰倫".into(), String::new()));
        assert_eq!(split_byline("曲 • YOASOBI • アイドル • 3:33"), ("YOASOBI".into(), "アイドル".into()));
        assert_eq!(split_byline("歌曲 • 周杰倫 • 52.5萬次觀看"), ("周杰倫".into(), String::new()));
        assert_eq!(split_byline("노래 • IU • 조회수 52만회"), ("IU".into(), String::new()));
        assert_eq!(split_byline("Song • Artist • 1.2M plays"), ("Artist".into(), String::new()));
        // (r41: "Artist" is the kind of an artist's row, written first; a real name here)
        assert_eq!(split_byline("Ado • Zanmu"), ("Ado".into(), "Zanmu".into()));
        // r41: a release's kind in Sony's languages and its year are not the artist
        for b in ["Single • 2026", "單曲 • 2026年", "シングル • 2026年", "EP • 2023年", "迷你專輯 • 2023年", "Album • 2024",
                  "專輯 • 2024年", "アルバム • 2024年", "2025年", "싱글 • 2026년"] {
            assert_eq!(split_byline(b), (String::new(), String::new()), "{b}");
        }
        assert_eq!(split_byline("單曲 • Ado • 2026年"), ("Ado".into(), String::new()));
        assert_eq!(split_byline("アルバム • Ado • 残夢 • 2024年"), ("Ado".into(), "残夢".into()));
        assert_eq!(split_byline("Song • Ado • Album"), ("Ado".into(), "Album".into()), "a kind word later on is a name");
        // an album with a number in it stays
        assert_eq!(split_byline("Taylor Swift • 1989"), ("Taylor Swift".into(), "1989".into()));
        assert!(!is_count("Maroon 5"));
        assert!(is_count("525万回視聴"));
    }
}

/// r41: the player that played last (State::owner), through the transitions the engine and serve.rs
/// make: a start, a pause and a resume here, Sony's player taking over (yield) or playing while this
/// one is paused (sony), a stop
#[cfg(test)]
mod owner_tests {
    use super::*;

    #[test]
    fn the_player_that_played_last() {
        let mut s = State::initial();
        assert_eq!((s.st.as_str(), s.owner.as_str()), ("stopped", "sony"));
        let v = serde_json::to_value(&s).unwrap();
        assert_eq!(v["owner"], "sony", "published in state.json");
        let seq = s.seq;
        s.st = "loading".into();
        assert_eq!(s.owner, "sony", "loading is not playing yet");
        s.playing();
        assert_eq!((s.owner.as_str(), s.seq), ("net", seq + 1), "a start: this player's, with the change");
        s.st = "paused".into();
        s.playing();
        assert_eq!((s.owner.as_str(), s.seq), ("net", seq + 1), "a resume: no change");
        s.st = "paused".into();
        s.own("sony");                                  // Sony's player plays meanwhile (the sony command)
        assert_eq!((s.st.as_str(), s.owner.as_str(), s.seq), ("paused", "sony", seq + 2), "the paused song stays paused");
        s.own("sony");
        assert_eq!(s.seq, seq + 2, "no change, no bump");
        s.playing();
        assert_eq!(s.owner, "net");
        s.own("sony");                                  // yield: Sony's player takes over, then the stop
        s.st = "stopped".into();
        assert_eq!((s.owner.as_str(), s.seq), ("sony", seq + 4));
        s.st = "error".into();
        assert_eq!(s.owner, "sony", "an error here changes nothing");
        assert_eq!(serde_json::to_value(&s).unwrap()["owner"], "sony");
    }
}

/// r41: YouTube Music's radio after "Blinding Lights" (signed out, testdata/, see yt::fixture_tests)
#[cfg(test)]
mod radio_tests {
    use super::*;

    fn radio(name: &str) -> Vec<QItem> {
        let path = format!("{}/testdata/{name}", env!("CARGO_MANIFEST_DIR"));
        let v: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
        yt::queue_rows(&v).iter().map(yt_item).collect()
    }

    #[test]
    fn like_counts_are_not_the_album() {
        // a music video's byline: "The Weeknd • 觀看次數：10億次 • 1161萬 人表示喜歡" (r40 showed the
        // likes as the album on Now Playing), "The Weeknd • 10億回視聴 • 高評価 1161万 件"
        for name in ["next-blinding-lights-omv.json", "next-blinding-lights-omv-ja.json", "next-blinding-lights-omv-zh-TW.json"] {
            let q = radio(name);
            assert!(!q.is_empty(), "{name}");
            for it in &q {
                assert_eq!(it.al, "", "{name}: {} by {}", it.t, it.a);
                assert!(!it.a.is_empty() && !is_count(&it.a), "{name}: {}", it.a);
            }
            assert_eq!(q[0].a, "The Weeknd", "{name}");
        }
        assert_eq!(split_byline("The Weeknd • 觀看次數：10億次 • 1161萬 人表示喜歡"), ("The Weeknd".into(), String::new()));
        assert_eq!(split_byline("The Weeknd • 10億回視聴 • 高評価 1161万 件"), ("The Weeknd".into(), String::new()));
        assert_eq!(split_byline("The Weeknd • 1B views • 11M likes"), ("The Weeknd".into(), String::new()));
        assert_eq!(split_byline("아이유 • 조회수 1억회 • 좋아요 52만개"), ("아이유".into(), String::new()));
        // a song's byline keeps its album
        let songs = radio("next-blinding-lights-atv.json");
        assert_eq!((songs[0].a.as_str(), songs[0].al.as_str()), ("The Weeknd", "Blinding Lights"));
        assert_eq!(songs[0].vt, "ATV");
    }

    #[test]
    fn autoplay_adds_each_song_once() {
        // songs queued (the radio from the song), then the radio from the video added after them
        let queue = radio("next-blinding-lights-atv.json");
        let added = without_repeats(&queue, radio("next-blinding-lights-omv.json"));
        let titles: Vec<&str> = added.iter().map(|q| q.t.as_str()).collect();
        assert_eq!(titles, [
            "Save Your Tears",                              // the queue has its remix only
            "Sunflower",                                    // the queue's is titled "Sunflower (Spider-Man: Into the Spider-Verse)"
            "Starboy ft. Daft Punk (Official Video)",       // not in the queue
            "I Ain’t Worried (From “Top Gun: Maverick”)",   // the queue's is "I Ain't Worried"
            "Bones",
            "Can't Feel My Face (Official Video)",
            "Lose My Mind [From F1® The Movie]",            // the queue's is "… (feat. Doja Cat)"
            "Dracula",
        ]);
        // gone: Blinding Lights (Official Video), STAY (Official Video), Espresso, As It Was (Official Video)
        // the same track is never added twice, nor a song twice within what is added
        let again = without_repeats(&queue, queue.clone());
        assert!(again.is_empty());
        let twice: Vec<QItem> = radio("next-blinding-lights-omv.json").into_iter().chain(radio("next-blinding-lights-atv.json")).collect();
        let once = without_repeats(&[], twice);
        assert_eq!(once.len(), 12 + 12 - 4);
        // DLNA items are left alone
        let url = QItem { src: "url".into(), t: "Blinding Lights".into(), a: "The Weeknd".into(), ..Default::default() };
        assert_eq!(without_repeats(&[url.clone()], vec![url.clone()]).len(), 1);
        assert_eq!(without_repeats(&queue, vec![url]).len(), 1);
    }
}

#[cfg(test)]
mod shuffle_tests {
    use super::*;

    fn item(v: &str) -> QItem {
        QItem { src: "yt".into(), v: v.into(), url: String::new(), mime: String::new(), t: v.into(), a: String::new(), al: String::new(), art: String::new(), d: 0, vt: String::new() }
    }

    #[test]
    fn shuffle_keeps_the_played_part() {
        let mut q: Vec<QItem> = (0..30).map(|i| item(&format!("v{i}"))).collect();
        shuffle_after(&mut q, 4);
        let keys: Vec<String> = q.iter().map(item_key).collect();
        assert_eq!(&keys[..5], &["v0", "v1", "v2", "v3", "v4"], "up to the current song stays");
        let mut rest: Vec<String> = keys[5..].to_vec();
        assert_ne!(rest, (5..30).map(|i| format!("v{i}")).collect::<Vec<_>>(), "the rest moved");
        rest.sort_by_key(|k| k[1..].parse::<usize>().unwrap());
        assert_eq!(rest, (5..30).map(|i| format!("v{i}")).collect::<Vec<_>>(), "and is the same songs");
        for _ in 0..1000 {
            assert!(random(7) < 7);
        }
    }
}

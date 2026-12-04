//! The playback engine: one queue (YouTube Music tracks or plain URLs from a DLNA controller),
//! decoded on its own thread and written to the headphone output. Pause and Stop let the device
//! go at once (Sony's player may want it); consecutive tracks at the same output rate keep the
//! output open, so an album plays without a gap.

use crate::decode::{hint_from, Track};
use crate::http::HttpSource;
use crate::output::Output;
use crate::resample::{output_rate, Converter};
use crate::yt;
use std::sync::atomic::AtomicUsize;
use std::sync::mpsc::{Receiver, RecvError, RecvTimeoutError, Sender, TryRecvError};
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
    /// r42: added by Autoplay (not the owner's own, nor a radio's): turning Autoplay off takes the
    /// ones after the current song out (Engine::autoplay); a song moved in Up next is the owner's
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub auto: bool,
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
    /// Also "sony" when Sony's app leaves music playback for a function that takes the output (the
    /// hook's away: this player pauses), "usbdac" while Sony's USB DAC mode has it (the hook's
    /// usbdac, also read from the hook at start-up; "sony" again at its usbdac-end, "net" if the owner
    /// plays something here meanwhile), and "btrx" the same way for Sony's Bluetooth receiver (btrx,
    /// btrx-end). The side buttons follow it (State::keys_net).
    pub owner: String,
    /// r41: dB (0 or less) the meter and the spectrum analyzer take off what they read: YouTube's
    /// loudness normalisation for the track (yt::Stream::meter_gain), so they show the sound as
    /// YouTube's players play it; 0 for DLNA. The sound itself is not changed.
    #[serde(rename = "meterGain")]
    pub meter_gain: f64,
    /// r45 (owner: "If unsupported format supplied, show dialog mentioning that on Walkman
    /// screen"): the format of the last song that could not be played because this player does not
    /// play its format ("Dolby Digital Plus (E-AC-3)", "WMA", …; empty when not known), and a count
    /// that goes up with each such song: the page opens Sony's message dialog once for each
    /// (NetHome.qml checkUnplayable)
    pub unplayable: String,
    #[serde(rename = "unplayableSeq")]
    pub unplayable_seq: u64,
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
            eprintln!("[netplayd] owner: {owner}");   // (r41: one line a change)
            self.owner = owner.into();
            self.seq += 1;
        }
    }
    /// r41: whether the side buttons are this player's (Patchman's hook: "keys net"): while it is the
    /// owner and something plays, loads or is paused here. With owner "sony", "usbdac" or "btrx" they are
    /// Sony's, a song paused here included (they resumed YouTube under Sony's player screen when only
    /// the state counted); stopped, too, as before.
    pub fn keys_net(&self) -> bool {
        self.owner == "net" && matches!(self.st.as_str(), "playing" | "paused" | "loading")
    }
    /// r41: Sony's USB DAC mode (owner "usbdac") or Bluetooth receiver ("btrx": the phone's sound goes
    /// through Sony's one music track, and the side buttons to the phone) has the output: nothing but
    /// the page starts playback
    /// here (a DLNA controller and the side buttons are refused), and a start from the page makes
    /// this player the owner again.
    pub fn held(&self) -> bool {
        matches!(self.owner.as_str(), "usbdac" | "btrx")
    }
    /// r41: Sony's USB DAC mode or Bluetooth receiver ended (the hook's usbdac-end, btrx-end; `owner`
    /// is its owner): Sony's player's turn, as the app goes back to it; nothing resumes here. A song
    /// the owner started here meanwhile keeps "net".
    pub fn function_ended(&mut self, owner: &str) {
        if self.owner == owner {
            self.own("sony");
        }
    }
}

/// r41: Sony's app left music playback (serve.rs: the hook's away, owner "sony", usbdac, owner
/// "usbdac", and btrx, owner "btrx"): the owner at once (the side buttons follow it in serve.rs's same round), then the engine
/// pauses (Cmd::Away; Shared::away for a track still loading)
pub fn away(sh: &Shared, tx: &Sender<Cmd>, owner: &'static str) {
    sh.state.lock().unwrap().own(owner);
    sh.away.store(true, std::sync::atomic::Ordering::SeqCst);
    let _ = tx.send(Cmd::Away(owner));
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
    /// r41: Sony's app left music playback (Patchman's hook saw its function change): pause where it
    /// is, as Sony's player does (the track, its position and the queue kept), with this owner,
    /// "sony", "usbdac" or "btrx" (serve.rs sets it first; again here, after a start that made it "net")
    Away(&'static str),
    /// r42: Autoplay turned on (its suggestions fetched into the queue at once) or off (the ones it
    /// added after the current song taken out at once); serve.rs keeps the setting
    Autoplay(bool),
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
    /// r41: an Away sent (serve.rs) and not yet handled: a track still loading pauses at its start
    /// instead of taking the output inside Sony's other function
    pub away: std::sync::atomic::AtomicBool,
    /// r42: the queue's songs kept on the Walkman's storage (cache.rs)
    pub cache: Arc<crate::cache::AudioCache>,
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
    let mut it = q.remove(from);
    it.auto = false;   // (r42: moved: the owner's own now)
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
    let mut it = q.remove(from);
    it.auto = false;   // (r42: moved: the owner's own now)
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
    /// r43: the same song again from this position (the network changed under its stream, or it
    /// waited for the network): asked for anew, the output kept
    Reopen(f64),
}

impl Cmd {
    /// r43: a command that changes what plays or whether it plays: a stalled stream, a song being
    /// asked for and a wait for the network give way to it (http.rs INTERRUPTED)
    fn urgent(&self) -> bool {
        matches!(self, Cmd::Pause | Cmd::Toggle | Cmd::Next | Cmd::Prev | Cmd::Stop | Cmd::Yield | Cmd::Away(_) | Cmd::Play { .. } | Cmd::Seek(_))
    }
}

/// r43: the player's commands, with a count of the urgent ones waiting (Cmd::urgent), which a
/// stalled read sees (http.rs). Every command passes a forwarding thread that counts it in before
/// the engine can take it; taking one counts it out.
struct Cmds {
    rx: Receiver<Cmd>,
    urgent: Arc<AtomicUsize>,
}

impl Cmds {
    fn new(from: Receiver<Cmd>) -> Cmds {
        let urgent = Arc::new(AtomicUsize::new(0));
        let (tx, rx) = std::sync::mpsc::channel();
        let n = urgent.clone();
        std::thread::Builder::new()
            .name("player-cmds".into())
            .stack_size(64 * 1024)
            .spawn(move || {
                for c in from {
                    if c.urgent() {
                        n.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                    }
                    if tx.send(c).is_err() {
                        return;
                    }
                }
            })
            .expect("player commands thread");
        Cmds { rx, urgent }
    }
    fn took(&self, c: Cmd) -> Cmd {
        if c.urgent() {
            self.urgent.fetch_sub(1, std::sync::atomic::Ordering::SeqCst);
        }
        c
    }
    fn recv(&self) -> Result<Cmd, RecvError> {
        self.rx.recv().map(|c| self.took(c))
    }
    fn try_recv(&self) -> Result<Cmd, TryRecvError> {
        self.rx.try_recv().map(|c| self.took(c))
    }
    fn recv_timeout(&self, d: Duration) -> Result<Cmd, RecvTimeoutError> {
        self.rx.recv_timeout(d).map(|c| self.took(c))
    }
    fn waiting(&self) -> bool {
        self.urgent.load(std::sync::atomic::Ordering::SeqCst) > 0
    }
}

/// r43: how long the player waits for the network for a song that lost it (then it stops, saying so)
const NET_WAIT: Duration = Duration::from_secs(45);
/// r43: said when the network did not come back for a song
pub const NETWORK_LOST: &str = "The network connection was lost. Playback stopped.";

/// (tests: the cache from NETPLAY_CACHE, else /contents)
#[cfg(test)]
pub fn spawn(yt: Arc<yt::Client>, rx: Receiver<Cmd>, tx: Sender<Cmd>) -> Arc<Shared> {
    spawn_with(yt, rx, tx, Arc::new(crate::cache::AudioCache::from_env()))
}

/// r42: with the cache to keep the queue's songs in (serve.rs: set up from netplay.conf first)
pub fn spawn_with(yt: Arc<yt::Client>, rx: Receiver<Cmd>, tx: Sender<Cmd>, cache: Arc<crate::cache::AudioCache>) -> Arc<Shared> {
    let sh = Arc::new(Shared { state: Mutex::new(State::initial()), queue: Mutex::new(vec![]), unblock: Default::default(), autoplay: std::sync::atomic::AtomicBool::new(true), repeat: Default::default(), unshuffled: Mutex::new(None), away: Default::default(), cache });
    let s2 = sh.clone();
    std::thread::Builder::new()
        .name("player".into())
        .stack_size(1024 * 1024)
        .spawn(move || Engine { yt, sh: s2, rx: Cmds::new(rx), tx, out: None, vol: 100, mute: false, radio: false, idx: 0, fails: 0, yt_blocked_until: None, web_stream: false, mem_waits: 0,
                                ended_after: String::new(), resume_at: None, net_waits: 0, lost_pos: false }.run())
        .expect("player thread");
    sh
}

struct Engine {
    yt: Arc<yt::Client>,
    sh: Arc<Shared>,
    rx: Cmds,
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
    /// r45: the song being opened came from YouTube Music's web client (yt.rs stream_web)
    web_stream: bool,
    /// r42: waits for memory for the song loading (wait_for_memory: two, then it stops as before)
    mem_waits: u32,
    /// r42: the last song suggestions were asked after as the queue's last song started (end_early)
    ended_after: String,
    /// r43: where the next play_one starts the song (Flow::Reopen)
    resume_at: Option<f64>,
    /// r43: waits for the network for the song loading (wait_for_network: three, then it stops)
    net_waits: u32,
    /// r43: a seek while paused did not land (a command came first, or the stream failed): the song
    /// is read on from the paused position only after a seek there
    lost_pos: bool,
}

/// YouTube's bot check ("Sign in to confirm you're not a bot") or a refused stream: playback stops
/// and YouTube is left alone for a while; nothing tries to get around it.
const YT_BLOCKED: &str = "YouTube is asking this Walkman to sign in to prove it is not a bot. Playback stopped; sign in from YouTube Music \u{25b8} Sign in, or try again later.";
const YT_BLOCKED_SIGNED_IN: &str = "YouTube refused this Walkman's sign-in (it may have expired). Playback stopped; sign in again from YouTube Music \u{25b8} Sign in.";
const YT_COOLDOWN: Duration = Duration::from_secs(15 * 60);

/// r45: whether `e` says the song's format is one this player does not play (not a network or
/// server failure), and the format's name for the Walkman's dialog: from decode.rs's message, else
/// from the song's MIME type or its address's extension (empty when neither says).
pub(crate) fn unplayable(e: &str, mime: &str, url: &str) -> Option<String> {
    if let Some(name) = e.strip_prefix("Can't play ").and_then(|r| r.strip_suffix(" audio")) {
        return Some(name.to_string());
    }
    let unsupported = e == crate::decode::NO_AUDIO
        || ((e.starts_with("format: ") || e.starts_with("codec: ")) && e.to_ascii_lowercase().contains("unsupported"));
    if !unsupported {
        return None;
    }
    let mime = mime.to_ascii_lowercase();
    let path = url.split(['?', '#']).next().unwrap_or("");
    let ext = path.rsplit('/').next().and_then(|f| f.rsplit_once('.')).map(|(_, x)| x.to_ascii_lowercase()).unwrap_or_default();
    let named = |k: &str| -> Option<&'static str> {
        Some(match k {
            "wma" | "x-ms-wma" | "asf" => "WMA",
            "ape" | "x-ape" | "x-monkeys-audio" => "APE",
            "dsf" | "dff" | "dsd" | "x-dsf" | "x-dff" | "x-dsd" => "DSD",
            "aif" | "aiff" | "aifc" | "x-aiff" => "AIFF",
            "opus" | "webm" | "weba" => "Opus",
            "mka" | "x-matroska" => "Matroska",
            "wv" | "x-wavpack" => "WavPack",
            "mpc" | "x-musepack" => "Musepack",
            "tak" => "TAK",
            "ac3" | "eac3" | "ec3" => "Dolby Digital",
            "dts" | "vnd.dts" => "DTS",
            "mqa" => "MQA",
            _ => return None,
        })
    };
    let sub = mime.split(';').next().unwrap_or("").rsplit('/').next().unwrap_or("").trim().to_string();
    Some(named(&ext).or_else(|| named(&sub)).map(str::to_string).unwrap_or_default())
}

/// `text` with any http(s) address replaced by "<address>" (for the log)
pub(crate) fn without_addresses(text: &str) -> String {
    text.split(' ')
        .map(|w| match w.find("http://").or_else(|| w.find("https://")) {
            Some(i) => format!("{}<address>", &w[..i]),
            None => w.to_string(),
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn is_bot_check(e: &str) -> bool {
    let l = e.to_lowercase();
    l.contains("not a bot") || l.contains("sign in to confirm") || l.contains("http 403") || yt::is_bot_reason(e)   // (r45: in Chinese and Japanese too)
        || e == yt::SIGN_IN_REFUSED
}

impl Engine {
    fn blocked_msg(&self) -> &'static str {
        if self.yt.signed_in() { YT_BLOCKED_SIGNED_IN } else { YT_BLOCKED }
    }

    fn set<F: FnOnce(&mut State)>(&self, f: F) {
        let mut s = self.sh.state.lock().unwrap();
        f(&mut s);
    }

    /// r41: an Away handled (Cmd::Away): its owner, and no longer pending (Shared::away)
    fn away(&self, owner: &str) {
        self.sh.away.store(false, std::sync::atomic::Ordering::SeqCst);
        self.set(|s| s.own(owner));
    }

    fn qlen(&self) -> usize {
        self.sh.queue.lock().unwrap().len()
    }

    /// Rows added at the end: a radio's after its first song (start, restart), Autoplay's when the
    /// queue runs out; r41: without the tracks and songs already queued
    fn append(&self, items: Vec<QItem>) {
        // r42: Autoplay's own, arriving after it was turned off: not added
        let on = self.sh.autoplay.load(std::sync::atomic::Ordering::SeqCst);
        let items: Vec<QItem> = items.into_iter().filter(|it| on || !it.auto).collect();
        let mut q = self.sh.queue.lock().unwrap();
        let fresh = without_repeats(&q, items);
        q.extend(fresh);
    }

    /// r42: the cache keeps the songs of the queue as it is now (a new queue, a song removed)
    fn keep_cache(&self) {
        let keys: Vec<String> = self.sh.queue.lock().unwrap().iter().filter(|q| q.src == "yt").map(|q| q.v.clone()).collect();
        self.sh.cache.retain(&keys);
    }

    /// r42: YouTube Music's suggestions after `last` for the end of the queue, fetched on a thread
    /// and added (Cmd::Append): Autoplay's marked as its own (QItem::auto), a radio's not
    fn suggest_after(&self, last: String) {
        let (yt, tx, sh, auto) = (self.yt.clone(), self.tx.clone(), self.sh.clone(), !self.radio);
        std::thread::spawn(move || {
            if let Ok(more) = yt.up_next(&last) {
                fill_lengths(&sh, &more);
                let items: Vec<QItem> = more.iter().filter(|i| i.v != last).map(|i| QItem { auto, ..yt_item(i) }).collect();
                let _ = tx.send(Cmd::Append(items));
            }
        });
    }

    /// r42: Autoplay turned on: its suggestions after the queue's last song, at once (a queue that
    /// a radio fills goes on by itself; repeat all plays the queue again instead); off: the songs
    /// it added after the current one go at once (the current one plays on; those played stay)
    fn autoplay(&mut self, on: bool) {
        if on {
            // (r47: without the network, once it is back: end_early)
            if !crate::net::up() {
                return;
            }
            if let Some(last) = self.autoplay_after() {
                self.suggest_after(last);
            }
            return;
        }
        let idx = self.idx;
        let n = {
            let mut q = self.sh.queue.lock().unwrap();
            let before = q.len();
            let mut i = 0;
            q.retain(|it| { let keep = i <= idx || !it.auto; i += 1; keep });
            if q.len() == before { return; }
            q.len()
        };
        self.ended_after.clear();
        self.set(|s| { s.qlen = n; s.qv += 1; });
        self.keep_cache();
    }

    /// r42: the song Autoplay's suggestions follow when it is turned on: the queue's last, a
    /// YouTube one (not for a radio's queue, nor with repeat all)
    fn autoplay_after(&self) -> Option<String> {
        let repeat_all = self.sh.repeat.load(std::sync::atomic::Ordering::SeqCst) == 2;
        let last = self.sh.queue.lock().unwrap().last().filter(|q| q.src == "yt" && !q.v.is_empty()).map(|q| q.v.clone())?;
        (!self.radio && !repeat_all).then_some(last)
    }

    /// r42: the queue's last song started: the songs to follow it (Autoplay's, or a radio's more)
    /// asked for now, on a thread, rather than when it ends (the song after it can then be fetched
    /// ahead, and Up next shows them meanwhile); at its end only if they did not come
    /// r47 (owner: "autoplay option should be disabled when network unavailable (function should also
    /// disable temporary under disconnect of network)"): nothing asked while the network is down; the
    /// playback loop calls this every 2 s, so it is asked once the network is back
    fn end_early(&mut self) {
        let repeat = self.sh.repeat.load(std::sync::atomic::Ordering::SeqCst);
        let autoplay = self.sh.autoplay.load(std::sync::atomic::Ordering::SeqCst);
        let (n, last) = { let q = self.sh.queue.lock().unwrap(); (q.len(), q.last().filter(|q| q.src == "yt").map(|q| q.v.clone()).unwrap_or_default()) };
        if self.idx + 1 >= n && (self.radio || autoplay) && repeat == 0 && !last.is_empty() && last != self.ended_after && crate::net::up() {
            self.ended_after = last.clone();
            self.suggest_after(last);
        }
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
            if remove {
                self.keep_cache();   // (r42: a song out of Up next leaves the cache too)
            }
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
                    self.keep_cache();   // (r42: a DLNA controller's queue: none of YouTube's kept)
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
                // r41: nothing plays: only the owner (serve.rs set it)
                Ok(Cmd::Away(o)) => { self.away(o); continue; }
                Ok(Cmd::Autoplay(on)) => { self.autoplay(on); continue; }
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
        self.keep_cache();   // (r42: a new queue keeps only its own songs; playing on from Up next, all)
        self.ended_after.clear();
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
                // (r43: asked again on the new network if it changed meanwhile)
                if let Ok(more) = crate::net::retry("radio", || yt.up_next(&v)) {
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
            // r47: Autoplay is off while the network is down: the queue ends before its songs that
            // cannot play without it (neither downloaded nor kept whole); they stay in Up next
            if self.offline_auto(i, crate::net::up()) {
                eprintln!("[netplayd] track {}: Autoplay's, without the network: the queue ends here", i + 1);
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
                // r43: the same song, from there (what the output holds plays on meanwhile)
                Flow::Reopen(t) => self.resume_at = Some(t),
                Flow::Stop => {
                    self.out = None;
                    self.set(|s| { if s.st != "error" { s.st = "stopped".into(); } s.pos = 0.0; });
                    return;
                }
            }
        }
        // r42: the queue's end: the last song's tail plays out (output.rs finish), then it closes
        if let Some(o) = self.out.take() {
            o.finish();
        }
        self.set(|s| { s.st = "stopped".into(); s.pos = 0.0; s.msg.clear(); });
    }

    /// r47: the song at `i` is Autoplay's and cannot play now: the network is down (`online` false)
    /// and it is neither downloaded (offline.rs) nor kept whole in the cache
    fn offline_auto(&self, i: usize, online: bool) -> bool {
        let it = match self.sh.queue.lock().unwrap().get(i) {
            Some(it) if it.auto && it.src == "yt" => it.v.clone(),
            _ => return false,
        };
        !online && !crate::offline::store().has(&it) && !self.sh.cache.is_complete(&it)
    }

    /// The stream's address, its headers, its length, the entry with what the stream says filled in,
    /// and r42: what the cache keeps with the song (YouTube's)
    fn resolve(&mut self, it: &QItem) -> Result<(String, Vec<(String, String)>, Option<u64>, QItem, Option<crate::cache::Meta>), String> {
        self.web_stream = false;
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
            // (r43: on a thread of its own, so that a command waiting is taken at once); r45 (owner:
            // "Stop netplayd from retrying if YouTube already refuse the credential"): not after
            // YouTube refused the sign-in (its bot check), nor while it is refused (no request)
            let (yt, v) = (self.yt.clone(), it.v.clone());
            let s = self.in_background(move || {
                if yt.signed_in() {
                    match yt.stream_tv(&v) {
                        Ok(s) => Ok(s),
                        Err(e) if e == yt::NEED_PREPARE || e == crate::jsc::SHORT_OF_MEMORY || is_bot_check(&e) => Err(e),
                        Err(e) => {
                            eprintln!("[netplayd] signed-in stream failed ({e}); trying signed out");
                            yt.stream(&v).map_err(|e2| if is_bot_check(&e2) { e } else { e2 })
                        }
                    }
                } else {
                    yt.stream(&v)
                }
            })?;
            self.web_stream = s.web;
            let mut meta = it.clone();
            if meta.t.is_empty() { meta.t = s.title.clone(); }
            if meta.a.is_empty() { meta.a = s.author.clone(); }
            if meta.art.is_empty() { meta.art = s.th.clone(); }
            if meta.d == 0 { meta.d = s.seconds; }
            let gain = s.meter_gain();
            self.set(|st| st.meter_gain = gain);
            let keep = crate::cache::Meta::of(&s);
            Ok((s.url, vec![("User-Agent".into(), s.ua)], Some(s.length).filter(|l| *l > 0), meta, Some(keep)))
        } else {
            Ok((it.url.clone(), vec![("User-Agent".into(), "Walkman NW-ZX300 Patchman/1".into())], None, it.clone(), None))
        }
    }

    fn play_one(&mut self, i: usize) -> Flow {
        let it = match self.sh.queue.lock().unwrap().get(i).cloned() {
            Some(x) => x,
            None => return Flow::Ended,
        };
        // awake while the track loads (the output holds its own wake lock once open)
        let mut loading = Some(crate::output::WakeLock::take("netplayd-load"));
        // r43: the same song again from where it was (Flow::Reopen): not a new track for the page
        let resume = self.resume_at.take();
        if let Some(p) = resume {
            self.set(|s| { s.st = "loading".into(); s.msg.clear(); s.pos = p; s.idx = i; });
        } else {
            self.set(|s| {
                s.st = "loading".into(); s.src = it.src.clone(); s.t = it.t.clone(); s.a = it.a.clone(); s.al = it.al.clone();
                s.art = it.art.clone(); s.dur = it.d as f64; s.pos = 0.0; s.idx = i; s.msg.clear(); s.uri = it.url.clone(); s.seq += 1;
                s.meter_gain = 0.0;
            });
        }
        // r43: the network as the song is asked for (a change meanwhile: wait_for_network)
        let epoch = crate::net::epoch();
        // r42: the song from this queue's cache (cache.rs): no YouTube request, no solve, no download;
        // r46 (owner: offline play): a downloaded song first (offline.rs), no network at all
        let downloaded = if it.src == "yt" { crate::offline::store().hit(&it.v) } else { None };
        let from_downloads = downloaded.is_some();
        let cached = downloaded.or_else(|| if it.src == "yt" { self.sh.cache.hit(&it.v) } else { None });
        let from_cache = cached.and_then(|h| {
            match Track::open_streaming(Box::new(crate::cache::FileSource::new(&h)), hint_from(&h.meta.mime, ""), &h.meta.mime) {
                Ok(tr) => {
                    let mut meta = it.clone();
                    if meta.t.is_empty() { meta.t = h.meta.title.clone(); }
                    if meta.a.is_empty() { meta.a = h.meta.author.clone(); }
                    if meta.art.is_empty() { meta.art = h.meta.th.clone(); }
                    if meta.d == 0 { meta.d = h.meta.seconds; }
                    let gain = h.meta.meter_gain();
                    self.set(|st| st.meter_gain = gain);
                    eprintln!("[netplayd] track {}: from the {}", i + 1, if from_downloads { "downloads" } else { "cache" });
                    Some((tr, meta, Some(h.len)))
                }
                Err(e) => {
                    eprintln!("[netplayd] {}: a kept song did not open ({e})", if from_downloads { "downloads" } else { "cache" });
                    if from_downloads { crate::offline::store().broken(&it.v); } else { self.sh.cache.forget(&it.v); }
                    None
                }
            }
        });
        if from_cache.is_none() {
            eprintln!("[netplayd] track {}: {}", i + 1, it.src);   // (r41: no title or address)
        }
        let streamed = from_cache.is_none();
        let opened = match from_cache {
            Some(x) => Ok(x),
            None => self.resolve(&it).and_then(|(url, headers, len, meta, keep)| {
                // r42: a YouTube song is written to the cache as it comes (http.rs)
                let sink = match (&keep, len) {
                    (Some(k), Some(l)) if it.src == "yt" => {
                        // (the prefetch fetching this very song lets go at its next range: the
                        // song goes on from where it got)
                        let mut w = self.sh.cache.begin(&it.v, l, k);
                        for _ in 0..10 {
                            if w.is_some() || !self.sh.cache.writing(&it.v) {
                                break;
                            }
                            std::thread::sleep(Duration::from_millis(100));
                            w = self.sh.cache.begin(&it.v, l, k);
                        }
                        w
                    }
                    _ => None,
                };
                // (r43: a new agent for each song, and its waits give way to commands)
                let src = HttpSource::open_with(crate::http::stream_agent(), &url, headers, len, sink, Some(self.rx.urgent.clone()))?;
                let bytes = src.len();
                let mime = if meta.mime.is_empty() { src.content_type().to_string() } else { meta.mime.clone() };
                let hint = hint_from(&mime, &url);
                // (r42: an MP4 plays once its first range is in, not after a walk through the file)
                let tr = Track::open_streaming(Box::new(src), hint, &mime)?;
                Ok((tr, meta, bytes))
            }),
        };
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
                let at = resume.unwrap_or(0.0);
                // r43: a command waited while the song was asked for or opened: taken now
                if e.contains(crate::http::INTERRUPTED) {
                    return self.loading_interrupted(i, at);
                }
                // r43: the network changed or went away meanwhile (a request on the old network was
                // ended, or YouTube refused an address had on it): the song again once the network
                // is there (before the bot check: a 403 then is the old address, not YouTube's
                // refusal)
                if crate::net::epoch() != epoch || !crate::net::up() || e.contains(crate::http::NET_CHANGED) {
                    eprintln!("[netplayd] track {}: the network changed or went away ({e})", i + 1);
                    return self.wait_for_network(i, at);
                }
                // r45: an address from YouTube Music's web client refused (HTTP 403): that client
                // is turned off for this sign-in and the song asked for again (the TV client); not
                // YouTube's bot check
                if it.src == "yt" && self.web_stream && e.contains("HTTP 403") {
                    self.web_stream = false;
                    self.yt.web_refused();
                    return Flow::Reopen(at);
                }
                if it.src == "yt" && is_bot_check(&e) {
                    let signed = self.yt.signed_in();
                    if signed {
                        // r45: the sign-in page is offered again (state.json signInValid), and
                        // nothing is asked with the sign-in until the next one (yt.rs set_refused)
                        self.yt.set_refused(true);
                    }
                    if e == yt::SIGN_IN_REFUSED {
                        // (no request was made: playback stops with the sign-in message)
                    } else if self.yt_blocked_until.map_or(true, |t| Instant::now() >= t) {
                        eprintln!("[netplayd] youtube refused a stream ({e}); no stream requests {}",
                            if signed { "until the next sign-in" } else { "for 15 min" });
                        self.yt_blocked_until = Some(Instant::now() + YT_COOLDOWN);
                    }
                    self.fails = 0;
                    let m = self.blocked_msg();
                    self.set(|s| { s.st = "error".into(); s.msg = m.into(); });
                    return Flow::Stop;
                }
                // r42: short of memory for the solve: wait for it and try the song again (twice), as
                // the owner would; then stop as before
                if e == crate::jsc::SHORT_OF_MEMORY {
                    self.fails = 0;
                    return self.wait_for_memory(i);
                }
                if e == yt::NEED_PREPARE {
                    self.fails = 0;
                    self.set(|s| { s.st = "error".into(); s.msg = e.clone(); });
                    return Flow::Stop;
                }
                self.fails += 1;
                // r45: why a song from a DLNA controller did not play (the owner's BubbleUPnP song
                // failed with nothing in the log); its address left out, as r41's track lines
                if it.src != "yt" {
                    eprintln!("[netplayd] track {}: did not play: {}", i + 1, without_addresses(&e));
                }
                let bad = unplayable(&e, &it.mime, &it.url);
                self.set(|s| {
                    s.st = "error".into();
                    s.msg = e.clone();
                    if let Some(what) = bad {
                        s.unplayable = what;
                        s.unplayable_seq += 1;
                    }
                });
                if self.fails >= 2 {
                    self.fails = 0;
                    return Flow::Stop;
                }
                // one track that will not play: skip it after a moment, unless told otherwise
                return match self.rx.recv_timeout(Duration::from_secs(2)) {
                    Ok(Cmd::Stop) | Ok(Cmd::Yield) | Ok(Cmd::Pause) | Ok(Cmd::Toggle) => Flow::Stop,
                    Ok(Cmd::Away(o)) => { self.away(o); Flow::Stop }   // (r41: as Pause here: nothing skips on)
                    Ok(Cmd::Prev) => Flow::Prev,
                    Ok(Cmd::Play { items, start, radio }) => Flow::Jump(self.restart(items, start, radio)),
                    Ok(Cmd::Volume(v)) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); Flow::Next }
                    Ok(Cmd::Mute(m)) => { self.mute = m; self.set(|s| s.mute = m); Flow::Next }
                    Ok(Cmd::Append(v)) => { self.append(v); Flow::Next }
                    Ok(Cmd::Insert { items, next }) => { self.insert(items, next); Flow::Next }
                    Ok(Cmd::Edit { from, key, remove, to }) => { self.edit(from, &key, remove, to); Flow::Next }
                    Ok(Cmd::Autoplay(on)) => { self.autoplay(on); Flow::Next }
                    _ => Flow::Next,
                };
            }
        };
        self.fails = 0;
        self.mem_waits = 0;
        self.net_waits = 0;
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
        // r41: Sony's app left music playback while this track loaded (an Away waits in the queue):
        // paused at its start without taking the output, so nothing opens Sony's sound service (and
        // suspends Sony's player) inside the other function; a resume goes on from where it is then
        // r43: (a song opened again: from where it was, by a seek once the loop runs: want_pos)
        let mut want_pos: Option<f64> = resume.filter(|t| *t > 0.5);
        let mut start_at = want_pos.unwrap_or(0.0);
        if self.sh.away.swap(false, std::sync::atomic::Ordering::SeqCst) {
            loading = None;
            match self.paused(start_at, Some(&mut tr)) {
                Some(f) => return f,
                None => {
                    start_at = self.sh.state.lock().unwrap().pos;
                    if std::mem::take(&mut self.lost_pos) || want_pos.is_some() { want_pos = Some(start_at); }
                }
            }
        }
        // the output: reuse an open one at the same rate, otherwise ask Sony's player to let go
        if self.out.as_ref().map_or(true, |o| o.rate != rate) {
            if let Some(o) = self.out.take() {
                o.finish();   // (r42: the last song's tail first, at its own rate)
            }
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
        self.end_early();            // (r42: the last song: what follows it, asked now)
        let mut base = start_at; // seconds at the last seek
        let mut frames = 0u64; // decoded since `base`
        let mut block = Vec::with_capacity(8192);
        let mut pcm = Vec::with_capacity(16384);
        let mut last_pub = Instant::now();
        let mut pubs = 0u32;
        loop {
            // commands first
            loop {
                match self.rx.try_recv() {
                    Ok(c) => match c {
                        // r41: Away pauses as Pause does, with its owner (after `playing` made it "net")
                        c @ (Cmd::Pause | Cmd::Toggle | Cmd::Away(_)) => {
                            if let Cmd::Away(o) = c { self.away(o); }
                            let pos = want_pos.unwrap_or(base + frames as f64 / tr.rate as f64);
                            match self.paused(pos, Some(&mut tr)) {
                                Some(f) => return f,
                                None => {
                                    // resumed (possibly after a seek while paused)
                                    let p = self.sh.state.lock().unwrap().pos;
                                    base = p; frames = 0;
                                    // (r43: read on from there only after a seek there)
                                    if std::mem::take(&mut self.lost_pos) || want_pos.is_some() { want_pos = Some(p); }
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
                            match tr.seek(t) {
                                Ok(l) => { base = l; frames = 0; want_pos = None; self.set(|s| s.pos = l); }
                                // (r43: a command came first, or the stream failed: tried again below)
                                Err(_) => { base = t.max(0.0); frames = 0; want_pos = Some(t.max(0.0)); }
                            }
                            // r33: the old position's sound still queued is dropped
                            if let Some(o) = self.out.as_mut() { o.flush(); }
                        }
                        Cmd::Next => return Flow::Next,
                        Cmd::Prev => {
                            let pos = want_pos.unwrap_or(base + frames as f64 / tr.rate as f64);
                            if pos > 3.0 {
                                match tr.seek(0.0) {
                                    Ok(l) => { base = l; frames = 0; want_pos = None; }
                                    Err(_) => { base = 0.0; frames = 0; want_pos = Some(0.0); }
                                }
                            } else { return Flow::Prev; }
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
                        Cmd::Autoplay(on) => self.autoplay(on),
                    },
                    Err(_) => break,
                }
            }
            // r43: on from a position, after a read that gave way to a command (it may have stopped
            // in the middle of a frame), a seek that did not land, or a song opened again
            if let Some(p) = want_pos {
                match tr.seek(p) {
                    Ok(l) => { base = l; frames = 0; want_pos = None; self.set(|s| s.pos = l); }
                    Err(e) if e.contains(crate::http::INTERRUPTED) => continue,   // (the command first)
                    Err(e) if streamed && (e.contains(crate::http::NET_CHANGED) || crate::net::epoch() != epoch || !crate::net::up()) => {
                        return Flow::Reopen(p);
                    }
                    // (not seekable: on as it is)
                    Err(_) => { want_pos = None; base = p; frames = 0; }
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
                        // (r43: on a thread of its own, giving way to a command; again on a new network)
                        let yt = self.yt.clone();
                        if let Ok(more) = self.in_background(move || crate::net::retry("suggestions", || yt.up_next(&last))) {
                            fill_lengths(&self.sh, &more);
                            // (r41: not the songs already queued; up_next keeps YouTube Music's song over its video)
                            // (r42: Autoplay's marked as its own)
                            let auto = !self.radio;
                            self.append(more.iter().map(|m| QItem { auto, ..yt_item(m) }).collect());
                            let n = self.qlen();
                            self.set(|s| s.qlen = n);
                        }
                    }
                    return Flow::Ended;
                }
                Err(e) => {
                    let pos = base + frames as f64 / tr.rate as f64;
                    // r43: the read gave way to a command: the commands, then on from here
                    if e.contains(crate::http::INTERRUPTED) {
                        want_pos = Some(pos);
                        continue;
                    }
                    // r43: the network changed under the stream (its address no longer works), or
                    // went away and the stream gave up: the same song again from here, once the
                    // network is there (YouTube's addresses are tied to the address that asked)
                    if streamed && (e.contains(crate::http::NET_CHANGED) || crate::net::epoch() != epoch || !crate::net::up()) {
                        eprintln!("[netplayd] track {}: the network changed under it; again from {:.0} s", i + 1, pos);
                        return Flow::Reopen(pos);
                    }
                    // r45: an address from YouTube Music's web client refused in the middle of the
                    // song (served a first part, then HTTP 403): that client off for this sign-in,
                    // and the same song from here through the TV client (as when refused at once)
                    if streamed && it.src == "yt" && self.web_stream && e.contains("HTTP 403") {
                        eprintln!("[netplayd] track {}: the web client's address refused at {:.0} s; the TV client from there", i + 1, pos);
                        self.web_stream = false;
                        self.yt.web_refused();
                        return Flow::Reopen(pos);
                    }
                    self.set(|s| s.msg = e.clone());
                    return Flow::Next;
                }
            }
            if last_pub.elapsed() >= Duration::from_millis(250) {
                let pos = base + frames as f64 / tr.rate as f64;
                self.set(|s| s.pos = pos);
                last_pub = Instant::now();
                // r47: the last song's followers, asked once the network is back (end_early)
                pubs = pubs.wrapping_add(1);
                if pubs % 8 == 0 {
                    self.end_early();
                }
            }
        }
    }

    fn restart(&mut self, items: Vec<QItem>, _start: usize, radio: bool) -> usize {
        let n = items.len();
        *self.sh.queue.lock().unwrap() = items;
        self.keep_cache();   // (r42: as start)
        self.ended_after.clear();
        let _start = self.shuffle_new(_start);
        self.radio = radio;
        self.set(|s| s.qlen = n);
        if radio && n > 0 {
            let yt = self.yt.clone();
            let tx = self.tx.clone();
            let v = self.sh.queue.lock().unwrap()[_start.min(n - 1)].v.clone();
            let sh = self.sh.clone();
            std::thread::spawn(move || {
                // (r43: asked again on the new network if it changed meanwhile)
                if let Ok(more) = crate::net::retry("radio", || yt.up_next(&v)) {
                    fill_lengths(&sh, &more);
                    let items: Vec<QItem> = more.into_iter().filter(|i| i.v != v).map(|i| yt_item(&i)).collect();
                    let _ = tx.send(Cmd::Append(items));
                }
            });
        }
        _start
    }

    /// r42: the song at `i` could not start for memory (its solve, jsc.rs): still loading, wait
    /// until a solve could start (a second at least: a solve the killer took gives its memory back
    /// then) and play it again; the commands are taken meanwhile. After 30 s, or a third time, it
    /// stops with the message as before.
    fn wait_for_memory(&mut self, i: usize) -> Flow {
        self.mem_waits += 1;
        if self.mem_waits > 2 {
            self.mem_waits = 0;
            self.set(|s| { s.st = "error".into(); s.msg = crate::jsc::SHORT_OF_MEMORY.into(); });
            return Flow::Stop;
        }
        eprintln!("[netplayd] waiting for memory ({}/2)", self.mem_waits);
        self.set(|s| { s.st = "loading".into(); s.msg.clear(); });
        let t0 = Instant::now();
        loop {
            if t0.elapsed() >= Duration::from_secs(1) && crate::jsc::solve_memory_ok() {
                return Flow::Jump(i);
            }
            if t0.elapsed() >= Duration::from_secs(30) {
                self.mem_waits = 0;
                self.set(|s| { s.st = "error".into(); s.msg = crate::jsc::SHORT_OF_MEMORY.into(); });
                return Flow::Stop;
            }
            match self.rx.recv_timeout(Duration::from_millis(250)) {
                Ok(Cmd::Stop) | Ok(Cmd::Yield) | Ok(Cmd::Pause) | Ok(Cmd::Toggle) | Err(RecvTimeoutError::Disconnected) => { self.mem_waits = 0; return Flow::Stop; }
                Ok(Cmd::Away(o)) => { self.away(o); self.mem_waits = 0; return Flow::Stop; }
                Ok(Cmd::Next) => { self.mem_waits = 0; return Flow::Next; }
                Ok(Cmd::Prev) => { self.mem_waits = 0; return Flow::Prev; }
                Ok(Cmd::Play { items, start, radio }) => { self.mem_waits = 0; return Flow::Jump(self.restart(items, start, radio)); }
                Ok(Cmd::Volume(v)) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); }
                Ok(Cmd::Mute(m)) => { self.mute = m; self.set(|s| s.mute = m); }
                Ok(Cmd::Append(v)) => { self.append(v); let n = self.qlen(); self.set(|s| s.qlen = n); }
                Ok(Cmd::Insert { items, next }) => self.insert(items, next),
                Ok(Cmd::Edit { from, key, remove, to }) => self.edit(from, &key, remove, to),
                Ok(Cmd::Autoplay(on)) => self.autoplay(on),
                Ok(Cmd::SetNext(it)) => { let mut q = self.sh.queue.lock().unwrap(); q.truncate(self.idx + 1); q.push(it); }
                Ok(Cmd::Resume) | Ok(Cmd::Seek(_)) => {}
                Err(RecvTimeoutError::Timeout) => {}
            }
        }
    }

    /// r43: `f` on a thread of its own while the commands are watched: an urgent command waiting ends
    /// the wait (http::INTERRUPTED; what `f` gives is dropped when it ends). One at a time: an
    /// abandoned one (a song's solve takes memory) finishes before the next starts.
    fn in_background<T: Send + 'static>(&self, f: impl FnOnce() -> Result<T, String> + Send + 'static) -> Result<T, String> {
        static ONE: Mutex<()> = Mutex::new(());
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::Builder::new()
            .name("resolve".into())
            .stack_size(1024 * 1024)
            .spawn(move || {
                let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
                let _ = tx.send(f());
            })
            .map_err(|e| e.to_string())?;
        loop {
            match rx.recv_timeout(Duration::from_millis(100)) {
                Ok(r) => return r,
                Err(RecvTimeoutError::Disconnected) => return Err("stopped".into()),
                Err(RecvTimeoutError::Timeout) => {
                    if self.rx.waiting() {
                        return Err(crate::http::INTERRUPTED.into());
                    }
                }
            }
        }
    }

    /// r43: a command that changes nothing of what plays, taken while waiting
    fn take(&mut self, c: Cmd) {
        match c {
            Cmd::Volume(v) => { self.vol = v.min(100); self.set(|s| s.vol = v.min(100)); }
            Cmd::Mute(m) => { self.mute = m; self.set(|s| s.mute = m); }
            Cmd::Append(v) => { self.append(v); let n = self.qlen(); self.set(|s| s.qlen = n); }
            Cmd::Insert { items, next } => self.insert(items, next),
            Cmd::Edit { from, key, remove, to } => self.edit(from, &key, remove, to),
            Cmd::Autoplay(on) => self.autoplay(on),
            Cmd::SetNext(it) => { let mut q = self.sh.queue.lock().unwrap(); q.truncate(self.idx + 1); q.push(it); }
            _ => {}
        }
    }

    /// r43: the song at `i` (from `pos`) gave way to a command while it was asked for or opened: the
    /// command now. Pause (or Sony's app leaving music) pauses it there, to be opened again on
    /// resume; a seek opens it again from there.
    fn loading_interrupted(&mut self, i: usize, pos: f64) -> Flow {
        loop {
            match self.rx.recv_timeout(Duration::from_millis(500)) {
                Ok(Cmd::Stop) | Ok(Cmd::Yield) | Err(RecvTimeoutError::Disconnected) => return Flow::Stop,
                Ok(Cmd::Pause) | Ok(Cmd::Toggle) => return self.paused_loading(i, pos),
                Ok(Cmd::Away(o)) => { self.away(o); return self.paused_loading(i, pos); }
                Ok(Cmd::Next) => return Flow::Next,
                Ok(Cmd::Prev) => return Flow::Prev,
                Ok(Cmd::Play { items, start, radio }) => return Flow::Jump(self.restart(items, start, radio)),
                Ok(Cmd::Seek(t)) => return Flow::Reopen(t.max(0.0)),
                Ok(Cmd::Resume) => {}
                Ok(c) => self.take(c),
                Err(RecvTimeoutError::Timeout) => return Flow::Reopen(pos),
            }
        }
    }

    /// r43: paused before the song opened: on resume it is opened from where it was paused
    fn paused_loading(&mut self, _i: usize, pos: f64) -> Flow {
        self.sh.away.store(false, std::sync::atomic::Ordering::SeqCst);
        match self.paused(pos, None) {
            Some(f) => f,
            None => Flow::Reopen(self.sh.state.lock().unwrap().pos),
        }
    }

    /// r43: the song at `i` could not be asked for or opened because the network changed or went
    /// away: loading, until the network is there (a second at least), then the song again from `pos`
    /// (Flow::Reopen); commands are taken meanwhile. After NET_WAIT, or a fourth time in a row, it
    /// stops saying the network was lost.
    fn wait_for_network(&mut self, i: usize, mut pos: f64) -> Flow {
        self.net_waits += 1;
        if self.net_waits > 3 {
            self.net_waits = 0;
            self.set(|s| { s.st = "error".into(); s.msg = NETWORK_LOST.into(); });
            return Flow::Stop;
        }
        self.set(|s| { s.st = "loading".into(); s.msg.clear(); s.pos = pos; });
        let t0 = Instant::now();
        let mut said = false;
        loop {
            if t0.elapsed() >= Duration::from_secs(1) && crate::net::up_for(Duration::from_secs(1)) {
                return Flow::Reopen(pos);
            }
            if !said && t0.elapsed() >= Duration::from_secs(2) {
                said = true;
                eprintln!("[netplayd] track {}: waiting for the network", i + 1);
            }
            if t0.elapsed() >= NET_WAIT {
                self.net_waits = 0;
                self.set(|s| { s.st = "error".into(); s.msg = NETWORK_LOST.into(); });
                return Flow::Stop;
            }
            match self.rx.recv_timeout(Duration::from_millis(250)) {
                Ok(Cmd::Stop) | Ok(Cmd::Yield) | Err(RecvTimeoutError::Disconnected) => { self.net_waits = 0; return Flow::Stop; }
                Ok(Cmd::Pause) | Ok(Cmd::Toggle) => { self.net_waits = 0; return self.paused_loading(i, pos); }
                Ok(Cmd::Away(o)) => { self.away(o); self.net_waits = 0; return self.paused_loading(i, pos); }
                Ok(Cmd::Next) => { self.net_waits = 0; return Flow::Next; }
                Ok(Cmd::Prev) => { self.net_waits = 0; return Flow::Prev; }
                Ok(Cmd::Play { items, start, radio }) => { self.net_waits = 0; return Flow::Jump(self.restart(items, start, radio)); }
                Ok(Cmd::Seek(t)) => { pos = t.max(0.0); self.set(|s| s.pos = pos); }
                Ok(Cmd::Resume) => {}
                Ok(c) => self.take(c),
                Err(RecvTimeoutError::Timeout) => {}
            }
        }
    }

    /// Paused at `pos`: the output is released; wait for Resume (None), or a command that ends
    /// this track (Some). r43: `tr` None: paused before the song opened (its stream is opened again
    /// from the position on resume); a seek that does not land sets lost_pos.
    fn paused(&mut self, pos: f64, mut tr: Option<&mut Track>) -> Option<Flow> {
        // r33: the state first (the page shows the pause at once), then the device goes
        self.set(|s| { s.st = "paused".into(); s.pos = pos; });
        self.out = None;
        let since = Instant::now();
        loop {
            match self.rx.recv_timeout(Duration::from_secs(1)) {
                Ok(Cmd::Resume) | Ok(Cmd::Toggle) => return None,
                Ok(Cmd::Pause) => {}
                Ok(Cmd::Away(o)) => self.away(o),   // (r41: paused already: the owner)
                Ok(Cmd::Seek(t)) => {
                    self.set(|s| s.pos = t.max(0.0));
                    match tr.as_deref_mut().map(|tr| tr.seek(t)) {
                        Some(Ok(l)) => { self.lost_pos = false; self.set(|s| s.pos = l); }
                        Some(Err(_)) => self.lost_pos = true,
                        None => {}
                    }
                }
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
                Ok(Cmd::Autoplay(on)) => self.autoplay(on),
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

    /// r45: a song this player does not play is told apart from a failed fetch, with its format
    #[test]
    fn unplayable_formats_named() {
        assert_eq!(unplayable("Can't play Dolby Digital Plus (E-AC-3) audio", "audio/mp4", "http://x/17.m4a").unwrap(), "Dolby Digital Plus (E-AC-3)");
        assert_eq!(unplayable("Can't play DRM-protected audio", "", "").unwrap(), "DRM-protected");
        let probe = "format: unsupported feature: core (probe): no suitable format reader found";
        assert_eq!(unplayable(probe, "audio/x-ms-wma", "http://x/a/b.wma?x=1").unwrap(), "WMA");
        assert_eq!(unplayable(probe, "", "http://x/media/9.dsf").unwrap(), "DSD");
        assert_eq!(unplayable(probe, "application/octet-stream", "http://x/media/9").unwrap(), "");
        assert_eq!(unplayable("codec: unsupported codec", "audio/x-ape", "http://x/1").unwrap(), "APE");
        assert_eq!(unplayable("no audio track", "audio/mp4", "http://x/1.m4a").unwrap(), "");
        assert_eq!(unplayable("HTTP 404", "audio/flac", "http://x/1.flac"), None);
        assert_eq!(unplayable("format: io error: end of stream", "audio/flac", "http://x/1.flac"), None);
        assert_eq!(unplayable("timed out", "", ""), None);
    }

    /// r45: a refused sign-in stops the player as YouTube's bot check does (no other client, no
    /// signed-out try), as YouTube says it and as netplayd's own answer while refused
    #[test]
    fn a_refused_sign_in_is_the_bot_check() {
        assert!(is_bot_check(yt::SIGN_IN_REFUSED));
        assert!(is_bot_check("Sign in to confirm you\u{2019}re not a bot"));
        assert!(!is_bot_check(yt::NEED_PREPARE));
        assert!(!is_bot_check("player: Network Error: timed out"));
    }

    /// r45: a failed DLNA song's reason is logged without its address
    #[test]
    fn addresses_left_out_of_the_log() {
        assert_eq!(without_addresses("http://10.1.0.9:57645/external/audio/media/17.m4a: Connection refused"), "<address> Connection refused");
        assert_eq!(without_addresses("connect (https://x.example/a b): timed out"), "connect (<address> b): timed out");
        assert_eq!(without_addresses("Can't play DTS audio"), "Can't play DTS audio");
    }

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

    /// r41: the side buttons follow the owner (keys_net): the network player's only while it is the
    /// owner and something plays, loads or is paused here. On the Walkman, `sony` (Sony's player
    /// started while a song was paused here) left them with the network player, and a press of
    /// play/pause under Sony's player screen resumed YouTube.
    #[test]
    fn side_buttons_follow_the_owner() {
        let mut s = State::initial();
        assert!(!s.keys_net(), "start-up: owner sony, Sony's buttons");
        s.st = "loading".into();
        assert!(!s.keys_net(), "a first song loading: still Sony's turn");
        s.playing();
        assert!(s.keys_net(), "playing here: owner net, the network player's buttons");
        s.st = "paused".into();
        assert!(s.keys_net(), "paused here, nothing else played: still the network player's");
        s.own("sony");                                  // the sony command: Sony's player plays meanwhile
        assert!(!s.keys_net(), "owner sony with a song paused here: Sony's buttons (the bug)");
        s.playing();                                    // resumed from the mini bar or Now Playing
        assert!(s.keys_net(), "resumed here: the network player's again");
        s.own("sony");                                  // yield: Sony's player takes over, then the stop
        assert!(!s.keys_net(), "yield: Sony's at once, before the stop");
        s.st = "stopped".into();
        assert!(!s.keys_net());
        s.owner = "net".into();
        assert!(!s.keys_net(), "stopped here: Sony's, as before");
        for st in ["playing", "paused", "loading", "stopped", "error"] {
            s.st = st.into();
            for (owner, keys) in [("net", st != "stopped" && st != "error"), ("sony", false), ("usbdac", false), ("btrx", false)] {
                s.owner = owner.into();
                assert_eq!(s.keys_net(), keys, "{st} / {owner}");
            }
        }
    }

    /// r41: Sony's USB DAC mode as an owner: "usbdac" (held: nothing but the page starts playback),
    /// "sony" when it ends, "net" when the owner plays something here meanwhile (and then the end
    /// leaves it)
    #[test]
    fn usbdac_owner() {
        let mut s = State::initial();
        s.playing();
        s.st = "paused".into();
        let seq = s.seq;
        s.own("usbdac");
        assert!(s.held() && !s.keys_net());
        assert_eq!(s.seq, seq + 1, "published at once");
        assert_eq!(serde_json::to_value(&s).unwrap()["owner"], "usbdac");
        s.function_ended("usbdac");
        assert_eq!((s.owner.as_str(), s.st.as_str()), ("sony", "paused"), "the end: Sony's turn, nothing resumed");
        assert!(!s.held() && !s.keys_net());
        s.function_ended("usbdac");
        assert_eq!(s.owner, "sony", "an end without the mode changes nothing");
        s.own("usbdac");
        s.playing();                                    // the owner starts YouTube from the page
        assert_eq!(s.owner, "net");
        assert!(!s.held() && s.keys_net());
        s.function_ended("usbdac");
        assert_eq!(s.owner, "net", "the end leaves a song started meanwhile");
    }

    /// r41: Sony's Bluetooth receiver as an owner, the same way: "btrx" (held, Sony's side buttons,
    /// which Sony passes on to the phone), "sony" at btrx-end, "net" when the owner plays here; each
    /// function's end leaves the other's owner alone
    #[test]
    fn btrx_owner() {
        let mut s = State::initial();
        s.playing();
        s.st = "paused".into();
        s.own("btrx");
        assert!(s.held() && !s.keys_net());
        assert_eq!(serde_json::to_value(&s).unwrap()["owner"], "btrx");
        s.function_ended("usbdac");
        assert_eq!(s.owner, "btrx", "USB DAC's end does not end the receiver");
        s.function_ended("btrx");
        assert_eq!((s.owner.as_str(), s.st.as_str()), ("sony", "paused"), "the end: Sony's turn, nothing resumed");
        assert!(!s.held());
        s.own("btrx");
        s.own("usbdac");                                // from the receiver straight to USB DAC
        s.function_ended("btrx");
        assert_eq!(s.owner, "usbdac", "the receiver's end does not end USB DAC mode");
        s.own("btrx");
        s.playing();                                    // the owner starts YouTube from the page
        assert_eq!(s.owner, "net");
        assert!(!s.held() && s.keys_net());
        s.function_ended("btrx");
        assert_eq!(s.owner, "net", "the end leaves a song started meanwhile");
    }
}

/// r41: Sony's app leaving music playback, through the engine (serve.rs's away, usbdac, usbdac-end,
/// btrx and btrx-end commands, from Patchman's hook): a song playing here pauses where it is (its position, the queue
/// kept) with the owner told; a resume from the page makes it "net"; an away while a track loads
/// pauses that track at its start without opening the output. A local server streams a WAV, a
/// script stands in for sstrack (Sony's sound service) and marks each start.
#[cfg(test)]
mod away_tests {
    use super::*;
    use std::sync::mpsc::channel;

    /// 44.1 kHz, 16 bit, stereo, silent
    fn wav(secs: u32) -> Vec<u8> {
        let data = 44100 * 4 * secs;
        let mut v = Vec::with_capacity(44 + data as usize);
        v.extend_from_slice(b"RIFF");
        v.extend_from_slice(&(36 + data).to_le_bytes());
        v.extend_from_slice(b"WAVEfmt ");
        for x in [16u32.to_le_bytes(), [1, 0, 2, 0], 44100u32.to_le_bytes(), (44100u32 * 4).to_le_bytes()] {
            v.extend_from_slice(&x);
        }
        v.extend_from_slice(&[4, 0, 16, 0]);
        v.extend_from_slice(b"data");
        v.extend_from_slice(&data.to_le_bytes());
        v.resize(44 + data as usize, 0);
        v
    }

    fn wait_for(sh: &Shared, what: &str, f: impl Fn(&State) -> bool) -> State {
        let t = Instant::now();
        loop {
            let s = sh.state.lock().unwrap().clone();
            if f(&s) {
                return s;
            }
            assert!(t.elapsed() < Duration::from_secs(10), "{what}: {s:?}");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    #[test]
    fn away_pauses_where_it_is() {
        let _env = crate::output::TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        // (and the spectrum's own test: the outputs here feed and clear its one queue)
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-away-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let starts = dir.join("starts");
        // sstrack: ready, then takes up to 64 KiB of sound every 0.1 s (about 3.7 times real time)
        // until SIGTERM
        let sstrack = dir.join("sstrack.sh");
        std::fs::write(&sstrack, format!("#!/bin/sh\necho start >> {s}\ntrap 'exit 0' TERM\necho ready\nwhile :; do dd bs=65536 count=1 of=/dev/null 2>/dev/null; sleep 0.1; done\n",
            s = starts.display())).unwrap();
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&sstrack, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        std::env::set_var("NETPLAY_SSTRACK", &sstrack);
        std::env::set_var("NETPLAY_APP", dir.join("no-hook"));   // (no hook: nothing to suspend)
        let server = tiny_http::Server::http("127.0.0.1:0").unwrap();
        let url = format!("http://{}/song.wav", server.server_addr().to_ip().unwrap());
        let body = wav(40);
        std::thread::spawn(move || {
            for rq in server.incoming_requests() {
                let h = tiny_http::Header::from_bytes(&b"Content-Type"[..], &b"audio/wav"[..]).unwrap();
                let _ = rq.respond(tiny_http::Response::from_data(body.clone()).with_header(h));
            }
        });
        let started = || std::fs::read_to_string(&starts).unwrap_or_default().lines().count();
        let item = |t: &str| QItem { src: "url".into(), url: url.clone(), mime: "audio/wav".into(), t: t.into(), ..Default::default() };
        let (tx, rx) = channel();
        let sh = spawn(Arc::new(yt::Client::new()), rx, tx.clone());

        // 1. playing here, Sony's USB DAC mode starts: paused where it is, owner usbdac
        tx.send(Cmd::Play { items: vec![item("One"), item("Two")], start: 0, radio: false }).unwrap();
        wait_for(&sh, "playing", |s| s.st == "playing" && s.owner == "net" && s.pos > 1.0);
        assert_eq!(started(), 1);
        away(&sh, &tx, "usbdac");
        assert_eq!(sh.state.lock().unwrap().owner, "usbdac", "the owner at once");
        let p = wait_for(&sh, "paused for USB DAC", |s| s.st == "paused");
        assert_eq!((p.owner.as_str(), p.t.as_str(), p.idx, p.qlen), ("usbdac", "One", 0, 2), "the track and the queue kept");
        assert!(p.pos > 1.0 && p.pos < 40.0, "its position kept: {}", p.pos);
        assert!(!p.keys_net() && p.held());
        assert!(!sh.away.load(std::sync::atomic::Ordering::SeqCst), "handled");
        std::thread::sleep(Duration::from_millis(400));
        let q = sh.state.lock().unwrap().clone();
        assert_eq!((q.st.as_str(), q.pos), ("paused", p.pos), "stays paused");
        assert_eq!(sh.queue.lock().unwrap().len(), 2);
        // 2. USB DAC mode ends: Sony's turn, still paused
        sh.state.lock().unwrap().function_ended("usbdac");
        std::thread::sleep(Duration::from_millis(300));
        let q = sh.state.lock().unwrap().clone();
        assert_eq!((q.st.as_str(), q.owner.as_str(), q.pos), ("paused", "sony", p.pos));
        // 3. resumed from the page: the network player's again, from where it was
        tx.send(Cmd::Toggle).unwrap();
        let r = wait_for(&sh, "resumed", |s| s.st == "playing");
        assert_eq!((r.owner.as_str(), r.t.as_str()), ("net", "One"));
        assert!(r.pos >= p.pos - 0.01, "from where it was: {} after {}", r.pos, p.pos);
        assert!(r.keys_net());
        // 4. another function (the Bluetooth receiver): paused, owner sony
        away(&sh, &tx, "sony");
        let b = wait_for(&sh, "paused for another function", |s| s.st == "paused");
        assert_eq!((b.owner.as_str(), b.t.as_str()), ("sony", "One"));
        // 5. an away again while paused: nothing changes
        away(&sh, &tx, "sony");
        std::thread::sleep(Duration::from_millis(300));
        let c = sh.state.lock().unwrap().clone();
        assert_eq!((c.st.as_str(), c.owner.as_str(), c.pos), ("paused", "sony", b.pos));
        // 5b. Sony's Bluetooth receiver while playing here: paused where it is, owner btrx; its end:
        // Sony's turn, still paused
        tx.send(Cmd::Toggle).unwrap();
        let r2 = wait_for(&sh, "resumed for the receiver", |s| s.st == "playing" && s.pos > c.pos + 0.3);
        assert_eq!(r2.owner, "net");
        away(&sh, &tx, "btrx");
        let bt = wait_for(&sh, "paused for the Bluetooth receiver", |s| s.st == "paused");
        assert_eq!((bt.owner.as_str(), bt.t.as_str(), bt.qlen), ("btrx", "One", 2));
        assert!(bt.pos >= r2.pos && bt.held() && !bt.keys_net(), "where it was: {} after {}", bt.pos, r2.pos);
        sh.state.lock().unwrap().function_ended("btrx");
        std::thread::sleep(Duration::from_millis(300));
        let e = sh.state.lock().unwrap().clone();
        assert_eq!((e.st.as_str(), e.owner.as_str(), e.pos), ("paused", "sony", bt.pos));
        // 6. Sony's USB DAC mode starts while a track loads (Play, then the hook's usbdac before
        // it opens): paused at its start, the output never opened
        let n = started();
        tx.send(Cmd::Play { items: vec![item("Three")], start: 0, radio: false }).unwrap();
        away(&sh, &tx, "usbdac");
        let l = wait_for(&sh, "paused while loading", |s| s.st == "paused" && s.t == "Three");
        assert_eq!((l.owner.as_str(), l.pos, l.qlen), ("usbdac", 0.0, 1));
        std::thread::sleep(Duration::from_millis(500));
        assert_eq!(sh.state.lock().unwrap().st, "paused");
        assert_eq!(started(), n, "no output opened inside USB DAC mode");
        // the owner plays it from the page: it opens and plays, the network player's turn
        tx.send(Cmd::Toggle).unwrap();
        let m = wait_for(&sh, "playing after the explicit play", |s| s.st == "playing" && s.pos > 0.2);
        assert_eq!((m.owner.as_str(), m.t.as_str()), ("net", "Three"));
        assert_eq!(started(), n + 1);
        // 7. stopped here: an away gives only the owner
        tx.send(Cmd::Stop).unwrap();
        wait_for(&sh, "stopped", |s| s.st == "stopped");
        away(&sh, &tx, "usbdac");
        std::thread::sleep(Duration::from_millis(300));
        assert!(!sh.away.load(std::sync::atomic::Ordering::SeqCst), "handled while idle");
        let i = sh.state.lock().unwrap().clone();
        assert_eq!((i.st.as_str(), i.owner.as_str()), ("stopped", "usbdac"));
        // and a later play does not stop at its start for it
        tx.send(Cmd::Play { items: vec![item("Four")], start: 0, radio: false }).unwrap();
        wait_for(&sh, "a later play plays", |s| s.st == "playing" && s.t == "Four" && s.owner == "net");
        tx.send(Cmd::Stop).unwrap();
        wait_for(&sh, "stopped at the end", |s| s.st == "stopped");
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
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
        QItem { src: "yt".into(), v: v.into(), url: String::new(), mime: String::new(), t: v.into(), a: String::new(), al: String::new(), art: String::new(), d: 0, vt: String::new(), auto: false }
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

/// r42: Autoplay's songs are its own: turning it off takes those after the current song out at
/// once (not the owner's, not those played), turning it on asks for suggestions after the queue's
/// last song at once (not for a radio's queue, nor with repeat all), suggestions that arrive after
/// it was turned off are not added, and a song the owner moves is the owner's
#[cfg(test)]
mod autoplay_tests {
    use super::*;
    use std::sync::mpsc::channel;

    fn engine(queue: Vec<QItem>, idx: usize) -> Engine {
        let (tx, rx) = channel();
        let dir = std::env::temp_dir().join("netplay-autoplay-test-nocache");
        let sh = Arc::new(Shared { state: Mutex::new(State::initial()), queue: Mutex::new(queue), unblock: Default::default(),
            autoplay: std::sync::atomic::AtomicBool::new(true), repeat: Default::default(), unshuffled: Mutex::new(None), away: Default::default(),
            cache: Arc::new(crate::cache::AudioCache::new(dir.join("c"), Some(dir.join("no-mount")))) });
        Engine { yt: Arc::new(yt::Client::new()), sh, rx: Cmds::new(rx), tx, out: None, vol: 100, mute: false, radio: false, idx, fails: 0, yt_blocked_until: None, web_stream: false, mem_waits: 0,
                 ended_after: String::new(), resume_at: None, net_waits: 0, lost_pos: false }
    }

    fn song(v: &str, auto: bool) -> QItem {
        QItem { src: "yt".into(), v: v.into(), t: v.into(), auto, ..Default::default() }
    }

    fn keys(e: &Engine) -> String {
        e.sh.queue.lock().unwrap().iter().map(|q| q.v.as_str()).collect::<Vec<_>>().join(" ")
    }

    /// r47 (owner: Autoplay "disable temporary under disconnect of network"): without the network the
    /// queue ends before Autoplay's songs (the owner's play on); with it, they play
    #[test]
    fn without_the_network_the_queue_ends_before_its_songs() {
        let e = engine(vec![song("a", false), song("b", false), song("c1", true), song("c2", true)], 0);
        assert!(!e.offline_auto(1, false), "the owner's song");
        assert!(e.offline_auto(2, false), "Autoplay's, nothing here");
        assert!(!e.offline_auto(2, true), "with the network");
        assert!(!e.offline_auto(9, false), "past the end");
    }

    #[test]
    fn off_takes_its_songs_out_at_once() {
        // a1 (Autoplay's, played), b (playing), c1 c2 (Autoplay's), d (the owner's, added after), c3
        let mut e = engine(vec![song("a1", true), song("b", false), song("c1", true), song("c2", true), song("d", false), song("c3", true)], 1);
        e.sh.autoplay.store(false, std::sync::atomic::Ordering::SeqCst);
        let qv = e.sh.state.lock().unwrap().qv;
        e.autoplay(false);
        assert_eq!(keys(&e), "a1 b d", "after the current song only Autoplay's go");
        let s = e.sh.state.lock().unwrap().clone();
        assert_eq!((s.qlen, s.qv), (3, qv + 1), "Up next reads the queue again");
        // the current song itself stays even when Autoplay added it
        let mut e = engine(vec![song("x", false), song("y", true), song("z", true)], 1);
        e.autoplay(false);
        assert_eq!(keys(&e), "x y");
        // nothing of Autoplay's: nothing changes, not even the version
        let mut e = engine(vec![song("x", false), song("y", false)], 0);
        e.autoplay(false);
        assert_eq!((keys(&e).as_str(), e.sh.state.lock().unwrap().qv), ("x y", 0));
    }

    #[test]
    fn late_suggestions_are_not_added_once_off() {
        let e = engine(vec![song("x", false)], 0);
        e.sh.autoplay.store(false, std::sync::atomic::Ordering::SeqCst);
        e.append(vec![song("s1", true), song("r1", false)]);
        assert_eq!(keys(&e), "x r1", "Autoplay's dropped, a radio's kept");
        e.sh.autoplay.store(true, std::sync::atomic::Ordering::SeqCst);
        e.append(vec![song("s2", true)]);
        assert_eq!(keys(&e), "x r1 s2");
        assert!(e.sh.queue.lock().unwrap()[2].auto);
    }

    #[test]
    fn on_asks_after_the_last_song() {
        let mut e = engine(vec![song("a", false), song("b", false)], 0);
        assert_eq!(e.autoplay_after(), Some("b".to_string()));
        e.radio = true;
        assert_eq!(e.autoplay_after(), None, "a radio goes on by itself");
        e.radio = false;
        e.sh.repeat.store(2, std::sync::atomic::Ordering::SeqCst);
        assert_eq!(e.autoplay_after(), None, "repeat all plays the queue again");
        e.sh.repeat.store(0, std::sync::atomic::Ordering::SeqCst);
        e.sh.queue.lock().unwrap().push(QItem { src: "url".into(), url: "http://x/y.flac".into(), ..Default::default() });
        assert_eq!(e.autoplay_after(), None, "a DLNA entry last: nothing of YouTube's after it");
        let e = engine(vec![], 0);
        assert_eq!(e.autoplay_after(), None);
    }

    #[test]
    fn a_moved_song_is_the_owners() {
        let mut q = vec![song("a", false), song("b", true), song("c", true)];
        edit_queue(&mut q, 0, 2, "c", false);
        assert_eq!(q.iter().map(|x| (x.v.as_str(), x.auto)).collect::<Vec<_>>(), [("a", false), ("c", false), ("b", true)]);
        move_queued(&mut q, 0, 2, "b", 1);
        assert!(!q[1].auto);
        // queue.json: "auto" only on Autoplay's
        assert_eq!(serde_json::to_value(song("s", true)).unwrap()["auto"], true);
        assert!(serde_json::to_value(song("s", false)).unwrap().get("auto").is_none());
    }
}

/// r42: the output between songs and under a stalled stream: a stand-in for sstrack records what it
/// is given (output.rs feeder_tests): a song, silence while the next one loads (never the end of
/// the last one again), the next song, and the last song's tail played out at the queue's end; a
/// stream that stalls in the middle of a song gives silence until its next range is in, and the
/// song goes on from there
#[cfg(test)]
mod stream_tests {
    use super::*;
    use crate::http::test_server::{serve, Opts};
    use crate::output::feeder_tests::{recorder, runs};
    use std::sync::mpsc::channel;

    /// 44.1 kHz, 16 bit, stereo, every sample `v`
    fn wav(secs: f64, v: i16) -> Vec<u8> {
        let frames = (44100.0 * secs) as u32;
        let data = frames * 4;
        let mut out = Vec::new();
        out.extend_from_slice(b"RIFF");
        out.extend_from_slice(&(36 + data).to_le_bytes());
        out.extend_from_slice(b"WAVEfmt ");
        for x in [16u32.to_le_bytes(), [1, 0, 2, 0], 44100u32.to_le_bytes(), (44100u32 * 4).to_le_bytes()] {
            out.extend_from_slice(&x);
        }
        out.extend_from_slice(&[4, 0, 16, 0]);
        out.extend_from_slice(b"data");
        out.extend_from_slice(&data.to_le_bytes());
        for _ in 0..frames * 2 {
            out.extend_from_slice(&v.to_le_bytes());
        }
        out
    }

    fn wait_for(sh: &Shared, what: &str, secs: u64, f: impl Fn(&State) -> bool) -> State {
        let t = Instant::now();
        loop {
            let s = sh.state.lock().unwrap().clone();
            if f(&s) {
                return s;
            }
            assert!(t.elapsed() < Duration::from_secs(secs), "{what}: {s:?}");
            std::thread::sleep(Duration::from_millis(10));
        }
    }

    fn item(url: &str, mime: &str) -> QItem {
        QItem { src: "url".into(), url: url.into(), mime: mime.into(), t: "song".into(), ..Default::default() }
    }

    #[test]
    fn songs_end_cleanly() {
        let _env = crate::output::TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-ends-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (rec, mark) = recorder(&dir);
        let one = serve(wav(1.0, 1000), "audio/wav", Opts::default());
        // the next song takes 0.8 s to come (a solve, a slow network)
        let two = serve(wav(1.0, 2000), "audio/wav", Opts { delay: Duration::from_millis(800), ..Default::default() });
        let (tx, rx) = channel();
        let sh = spawn(Arc::new(yt::Client::new()), rx, tx.clone());
        tx.send(Cmd::Play { items: vec![item(&one.url, "audio/wav"), item(&two.url, "audio/wav")], start: 0, radio: false }).unwrap();
        wait_for(&sh, "the second song", 10, |s| s.idx == 1 && s.st == "playing");
        wait_for(&sh, "the queue's end", 10, |s| s.st == "stopped");
        let t = Instant::now();
        while !mark.exists() {
            assert!(t.elapsed() < Duration::from_secs(5), "the output closed");
            std::thread::sleep(Duration::from_millis(20));
        }
        let r: Vec<(i16, usize)> = runs(&std::fs::read(&rec).unwrap()).into_iter().skip_while(|x| x.0 == 0).collect();
        let values: Vec<i16> = r.iter().map(|x| x.0).collect();
        assert_eq!(values, [1000, 0, 2000, 0], "{r:?}");
        assert_eq!((r[0].1, r[2].1), (44100, 44100), "each song whole, and once");
        assert!(r[1].1 >= 882, "silence while the next song loaded: {} frames", r[1].1);
        assert!(r[3].1 as f64 >= 0.6 * 44100.0, "the tail played out, then silence: {}", r[3].1);
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn a_stalled_stream_gives_silence_and_goes_on() {
        let _env = crate::output::TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-stall-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (rec, mark) = recorder(&dir);
        let data = std::fs::read(format!("{}/testdata/frag-sine-60s.m4a", env!("CARGO_MANIFEST_DIR"))).unwrap();
        // the song's second range comes 2 s late (the buffer runs dry about 43 s in)
        let s = serve(data, "audio/mp4", Opts { stall: Some((crate::http::CHUNK, Duration::from_secs(2))), ..Default::default() });
        let (tx, rx) = channel();
        let sh = spawn(Arc::new(yt::Client::new()), rx, tx.clone());
        tx.send(Cmd::Play { items: vec![item(&s.url, "audio/mp4")], start: 0, radio: false }).unwrap();
        let t = Instant::now();
        let mut seen_stall = false;
        loop {
            let st = sh.state.lock().unwrap().clone();
            seen_stall |= crate::http::stalled() && st.st == "playing";
            if st.st == "stopped" && t.elapsed() > Duration::from_millis(200) {
                assert!(st.msg.is_empty(), "no error: {}", st.msg);
                break;
            }
            assert!(t.elapsed() < Duration::from_secs(30), "{st:?}");
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(seen_stall, "the player said it waited for the network");
        while !mark.exists() {
            std::thread::sleep(Duration::from_millis(20));
        }
        // frames of sound and the silent stretches of 20 ms or more within the song
        let r = runs(&std::fs::read(&rec).unwrap());
        let sound: usize = r.iter().filter(|x| x.0 != 0 || x.1 < 882).map(|x| x.1).sum();
        let first = r.iter().position(|x| x.0 != 0).unwrap();
        let last = r.iter().rposition(|x| x.0 != 0).unwrap();
        let gaps: Vec<usize> = r[first..last].iter().filter(|x| x.0 == 0 && x.1 >= 882).map(|x| x.1).collect();
        assert_eq!(gaps.len(), 1, "one silence, under the stall: {gaps:?}");
        assert!((sound as f64 / 44100.0 - 60.0).abs() < 0.5, "the whole song, once: {} s", sound as f64 / 44100.0);
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// frames of sound in a recording (silent stretches of 20 ms or more left out)
    fn sound_secs(rec: &std::path::Path) -> f64 {
        let r = runs(&std::fs::read(rec).unwrap());
        r.iter().filter(|x| x.0 != 0 || x.1 < 882).map(|x| x.1).sum::<usize>() as f64 / 44100.0
    }

    /// r43: the network changes in the middle of a song: the range on its way is ended (net::sweep),
    /// the server then refuses the song's address once (as YouTube refuses an address had on another
    /// network), and the song is opened again from where it was: no new track, no error, the whole
    /// song once
    #[test]
    fn a_network_change_reopens_the_song_where_it_was() {
        let _env = crate::output::TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let _net = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-netchange-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (rec, mark) = recorder(&dir);
        let data = std::fs::read(format!("{}/testdata/frag-sine-60s.m4a", env!("CARGO_MANIFEST_DIR"))).unwrap();
        let refuse = Arc::new(std::sync::atomic::AtomicBool::new(false));
        // slow enough that the song is still coming when the network changes
        let s = serve(data, "audio/mp4", Opts { rate: 48 * 1024, refuse_once: Some(refuse.clone()), ..Default::default() });
        let (tx, rx) = channel();
        let sh = spawn(Arc::new(yt::Client::new()), rx, tx.clone());
        tx.send(Cmd::Play { items: vec![item(&s.url, "audio/mp4")], start: 0, radio: false }).unwrap();
        let before = wait_for(&sh, "playing", 10, |s| s.st == "playing" && s.pos > 3.0);
        let asked = s.ranges.lock().unwrap().len();
        refuse.store(true, std::sync::atomic::Ordering::SeqCst);
        let port = s.port;
        assert!(crate::net::change_for_test(&|a| a.port() == port) >= 1, "a range was on its way");
        let t = Instant::now();
        // opened again at once: a request from the start (its first range, which this slow server
        // takes 5 s to give), then on from where it was
        wait_for(&sh, "opened again", 10, |_| s.ranges.lock().unwrap()[asked..].iter().filter(|r| r.0 == 0).count() >= 1);
        assert!(t.elapsed() < Duration::from_secs(2), "{:?}", t.elapsed());
        let again = wait_for(&sh, "playing again", 15, |s| s.st == "playing");
        assert_eq!((again.seq, again.idx), (before.seq, before.idx), "the same track, not a new one");
        assert!(again.pos >= before.pos - 0.5, "from where it was: {} after {}", again.pos, before.pos);
        let end = wait_for(&sh, "the song's end", 30, |s| s.st == "stopped");
        assert!(end.msg.is_empty(), "no error: {}", end.msg);
        while !mark.exists() {
            std::thread::sleep(Duration::from_millis(20));
        }
        let secs = sound_secs(&rec);
        assert!((secs - 60.0).abs() < 0.5, "the whole song, once: {secs} s");
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// r43: a stream waiting for the network takes commands: pause while it waits (paused at once,
    /// the output let go), resume (it waits on), the network changes (on from where it was); stop
    /// while a song is being opened
    #[test]
    fn commands_go_through_a_stall() {
        let _env = crate::output::TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let _net = crate::net::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-stall-cmds-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (rec, mark) = recorder(&dir);
        let data = std::fs::read(format!("{}/testdata/frag-sine-60s.m4a", env!("CARGO_MANIFEST_DIR"))).unwrap();
        // the song's second range is never answered (as on a network gone under it)
        let s = serve(data, "audio/mp4", Opts { hang_at: Some(crate::http::CHUNK), ..Default::default() });
        let (tx, rx) = channel();
        let sh = spawn(Arc::new(yt::Client::new()), rx, tx.clone());
        tx.send(Cmd::Play { items: vec![item(&s.url, "audio/mp4")], start: 0, radio: false }).unwrap();
        // the first range played (about 40 s of the song; Symphonia reads a block ahead, so it waits
        // for the second from about 26 s on)
        wait_for(&sh, "the first range played", 30, |st| st.st == "playing" && st.pos > 20.0);
        let mut last = sh.state.lock().unwrap().pos;
        loop {
            std::thread::sleep(Duration::from_millis(400));
            let p = sh.state.lock().unwrap().pos;
            if p == last { break; }
            last = p;
        }
        let t = Instant::now();
        tx.send(Cmd::Pause).unwrap();
        let paused = wait_for(&sh, "paused", 5, |s| s.st == "paused");
        assert!(t.elapsed() < Duration::from_secs(1), "paused at once: {:?}", t.elapsed());
        assert!(paused.pos > 20.0, "{}", paused.pos);
        tx.send(Cmd::Resume).unwrap();
        wait_for(&sh, "playing again", 5, |s| s.st == "playing");
        // the network changes: the range waiting on the old one is ended and asked again
        let port = s.port;
        assert!(crate::net::change_for_test(&|a| a.port() == port) >= 1);
        let end = wait_for(&sh, "the song's end", 30, |s| s.st == "stopped");
        assert!(end.msg.is_empty(), "no error: {}", end.msg);
        while !mark.exists() {
            std::thread::sleep(Duration::from_millis(20));
        }
        // (the pause let the output go: the recording is what played after the resume)
        let secs = sound_secs(&rec);
        assert!((secs - (60.0 - paused.pos)).abs() < 0.5, "the rest of the song from the pause, once: {secs} s after {} s", paused.pos);
        // a song whose server takes 5 s to answer: stop while it is opened
        let slow = serve(wav(1.0, 1000), "audio/wav", Opts { delay: Duration::from_secs(5), ..Default::default() });
        tx.send(Cmd::Play { items: vec![item(&slow.url, "audio/wav")], start: 0, radio: false }).unwrap();
        wait_for(&sh, "loading", 3, |s| s.st == "loading");
        std::thread::sleep(Duration::from_millis(300));
        let t = Instant::now();
        tx.send(Cmd::Stop).unwrap();
        wait_for(&sh, "stopped", 3, |s| s.st == "stopped");
        assert!(t.elapsed() < Duration::from_secs(1), "stopped at once: {:?}", t.elapsed());
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
    }
}

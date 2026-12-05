//! The daemon: started with the player, as the player's own user. Talks to Patchman's QML through
//! files in /tmp/patchman-net (the pattern wifid uses):
//!   cmd.0 … cmd.7   one command each, written by the QML (lines, see `handle`), deleted when read
//!   app-0 … app-7   the same, from Patchman's hook in Sony's app (r28): the side buttons
//!                   (toggle, next, prev, seekby ±5) and "yield" when Sony's player wants its track
//!                   (r41: "yield", and "sony" from the QML, make Sony's player the one that played
//!                   last: state.json's "owner", "sony" or "net"; r41: Sony's app changing its
//!                   function: "away" (FM radio, the recorder, …: paused, owner "sony"), "usbdac"
//!                   (Sony's USB DAC mode: paused, owner "usbdac"), "btrx" (Sony's Bluetooth
//!                   receiver: paused, owner "btrx") and "usbdac-end", "btrx-end" (owner "sony"))
//!   state.json      the player: what plays, position, state; the DLNA receiver; rewritten on change
//!   page-N.json     a YouTube Music page the QML asked for, with its artwork already in art/
//!   lyrics.json     r45: the playing song's lyrics, when the QML asked for them ("lyrics ID"),
//!                   timed when YouTube has them so
//!   lrc.0 … lrc.7   r50: commands from Look up lyrics in Sony's player (ui/lyrics/LyricsLookup.qml):
//!                   "sonylyrics", answered in sonylyrics.json (sonylrc.rs)
//!   lrc.8, lrc.9    r50: from the lyrics mark of Sony's player screens (ui/lyrics/LyricsMark.qml):
//!                   "lyricsmark", answered in lyricsmark.json
//! Signing in to YouTube happens on a page the Walkman serves while its sign-in screen is open
//! (pair.rs); state.json says whether it is signed in and what that screen shows.
//! Artwork is fetched here because Sony's Qt cannot fetch HTTPS images itself.

use crate::player::{self, Cmd, QItem};
use crate::{auth, dlna, homecache, jsc, library, pair, yt};
use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::ffi::CString;
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering;
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const UI_DIR: &str = "/tmp/patchman-net";

/// The folder shared with the QML (NETPLAY_UI overrides it for a test run on a computer).
fn ui_dir() -> &'static str {
    static DIR: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    DIR.get_or_init(|| std::env::var("NETPLAY_UI").unwrap_or_else(|_| UI_DIR.to_string()))
}
const CONF_FILE: &str = "/data/sony-peq/runtime/netplay.conf";

/// The settings file (NETPLAY_CONF overrides it for a test run on a computer).
fn conf_path() -> String {
    std::env::var("NETPLAY_CONF").unwrap_or_else(|_| CONF_FILE.to_string())
}
const ART_CAP: u64 = 8 * 1024 * 1024;

fn log(m: &str) {
    // r41: the routine lines (each command) only in debug mode (logq.rs)
    if crate::logq::quiet(m) {
        return;
    }
    eprintln!("[netplayd {}] {m}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0));
}

#[cfg(test)]
pub(crate) fn log_for_test(m: &str) {
    log(m)
}

/// r42: a line only in debug mode (logq.rs): how long Home's versions took
fn debug_log(m: &str) {
    if crate::logq::debug() {
        log(m)
    }
}

fn write_atomic(path: &Path, data: &[u8]) {
    let tmp = path.with_extension("tmp");
    if std::fs::write(&tmp, data).is_ok() {
        let _ = std::fs::rename(&tmp, path);
    }
}

/// r41: Sony's FuncModes for USB DAC and the Bluetooth receiver (A2dpSink), as the hook reports the
/// app's function ("func N")
const USB_DAC_MODE: i32 = 1;
const BT_RECEIVER_MODE: i32 = 7;

/// r41: a command of the hook's (app-N) that would start playback here, while Sony's USB DAC mode or
/// Bluetooth receiver has the output (State::held): refused. The page's own (cmd.N) are the owner's choice and go through.
fn app_refused(text: &str, st: &player::State) -> bool {
    st.held() && matches!(text.lines().next().unwrap_or("").trim(), "toggle" | "next" | "prev" | "resume")
}

/// r41: whether to tell the hook who has the side buttons: it says otherwise, and that is a change
/// from what was told last (at once: an owner change is followed in the same round, so a button
/// pressed right after Sony's player took over is Sony's), or the same again 2 s later (the hook had
/// not taken it, or Sony's app restarted).
fn keys_due(want: bool, has: bool, told: Option<(bool, Instant)>) -> bool {
    has != want && told.map_or(true, |(w, at)| w != want || at.elapsed() >= Duration::from_secs(2))
}

fn hash(s: &str) -> String {
    // FNV-1a, 64-bit: a short stable file name for an artwork URL
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    format!("{h:016x}")
}

struct Art {
    agent: ureq::Agent,
}

impl Art {
    /// The local file for `url` at `px`, fetched if missing; None if it cannot be had.
    fn get(&self, url: &str, px: u32) -> Option<PathBuf> {
        if url.is_empty() {
            return None;
        }
        let u = yt::art_url(url, px);
        let path = Path::new(ui_dir()).join("art").join(format!("{}.jpg", hash(&u)));
        if path.exists() {
            return Some(path);
        }
        let resp = self.agent.get(&u).timeout(Duration::from_secs(10)).call().ok()?;
        let mut v = Vec::new();
        use std::io::Read;
        resp.into_reader().take(2 * 1024 * 1024).read_to_end(&mut v).ok()?;
        if v.len() < 64 {
            return None;
        }
        write_atomic(&path, &v);
        Some(path)
    }

    fn prune(&self) {
        let dir = Path::new(ui_dir()).join("art");
        let mut files: Vec<(std::time::SystemTime, u64, PathBuf)> = std::fs::read_dir(&dir)
            .into_iter()
            .flatten()
            .flatten()
            .filter_map(|e| {
                let m = e.metadata().ok()?;
                Some((m.modified().ok()?, m.len(), e.path()))
            })
            .collect();
        let total: u64 = files.iter().map(|f| f.1).sum();
        if total <= ART_CAP {
            return;
        }
        files.sort();
        let mut over = total - ART_CAP / 2;
        for (_, len, p) in files {
            if over == 0 {
                break;
            }
            let _ = std::fs::remove_file(p);
            over = over.saturating_sub(len);
        }
    }
}

/// Artwork for every row of a page, four at a time, within `budget`.
fn fetch_page_art(art: &Arc<Art>, page: &mut yt::Page, budget: Duration) -> HashMap<String, String> {
    fetch_art(art, page_art(page), budget)
}

/// Every artwork URL of a page, each once.
fn page_art(page: &yt::Page) -> Vec<String> {
    let mut urls: Vec<String> = page.sections.iter().flat_map(|s| s.items.iter().map(|i| i.th.clone())).filter(|u| !u.is_empty()).collect();
    if !page.th.is_empty() {
        urls.push(page.th.clone());
    }
    urls.sort();
    urls.dedup();
    urls
}

/// r42: the art files already here for `urls` (none fetched)
fn art_here(urls: &[String]) -> HashMap<String, String> {
    urls.iter().filter_map(|u| {
        let p = Path::new(ui_dir()).join("art").join(format!("{}.jpg", hash(&yt::art_url(u, 120))));
        p.exists().then(|| (u.clone(), format!("file://{}", p.display())))
    }).collect()
}

/// r42: a separate agent for artwork, which keeps up to 4 idle connections to each host for its 4
/// fetchers. YouTube's client agent keeps 1 (ureq's default), so the other fetchers' connections
/// were closed after each image and most artwork requests began a new TLS connection to
/// lh3.googleusercontent.com or i.ytimg.com (on a computer: 15 images 135 ms before, 90 after).
fn art_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .resolver(crate::net::v4_first)       // r45: IPv4 first (net.rs)
        .timeout_connect(Duration::from_secs(10))
        .timeout_read(Duration::from_secs(20))
        .timeout_write(Duration::from_secs(20))
        .max_idle_connections_per_host(4)
        .build()
}

/// The artwork for `urls`, four at a time in their order, within `budget`.
fn fetch_art(art: &Arc<Art>, urls: Vec<String>, budget: Duration) -> HashMap<String, String> {
    let work = Arc::new(Mutex::new(VecDeque::from(urls)));
    let done = Arc::new(Mutex::new(HashMap::new()));
    let t0 = Instant::now();
    let mut hs = vec![];
    for _ in 0..4 {
        let (w, d, a) = (work.clone(), done.clone(), art.clone());
        hs.push(std::thread::spawn(move || loop {
            if t0.elapsed() > budget {
                return;
            }
            let Some(u) = w.lock().unwrap().pop_front() else { return };
            // (r45: a video's thumbnail too at a row's size: yt.rs art_url)
            if let Some(p) = a.get(&u, 120) {
                d.lock().unwrap().insert(u, format!("file://{}", p.display()));
            }
        }));
    }
    for h in hs {
        let _ = h.join();
    }
    let m = done.lock().unwrap().clone();
    m
}

type Pages = Mutex<HashMap<String, (String, yt::Page)>>;

/// Each row of a page JSON: its local artwork beside its remote URL (`local`, when given) and
/// whether it is a favourite already (the row's options say so).
fn mark_rows(v: &mut Value, local: Option<&HashMap<String, String>>, lib: &library::Library) {
    for s in v.get_mut("sections").and_then(|s| s.as_array_mut()).into_iter().flatten() {
        for it in s.get_mut("items").and_then(|i| i.as_array_mut()).into_iter().flatten() {
            if let Some(local) = local {
                let th = it.get("th").and_then(|t| t.as_str()).unwrap_or("").to_string();
                it["art"] = json!(local.get(&th).cloned().unwrap_or_default());
            }
            let v = it.get("v").and_then(|t| t.as_str()).unwrap_or("");
            let b = it.get("b").and_then(|t| t.as_str()).unwrap_or("");
            let key = if !v.is_empty() { format!("v:{v}") } else { format!("b:{b}") };
            it["fav"] = json!((!v.is_empty() || !b.is_empty()) && lib.is_favorite(&key));
        }
    }
}

/// A page kept for its rows (play, queue-add, fav), under its id.
fn remember(pages: &Pages, id: &str, what: String, page: yt::Page) {
    let mut p = pages.lock().unwrap();
    if p.len() > 24 {
        let k = p.keys().next().cloned().unwrap_or_default();
        p.remove(&k);
    }
    p.insert(id.to_string(), (what, page));
}

/// A page as the QML reads it, written as page-ID.json and kept for its rows; r42: `follow`, the
/// page file its next version goes to (MusicPanel.arrived). Returns what was written.
#[allow(clippy::too_many_arguments)]
fn publish_page(page: yt::Page, local: &HashMap<String, String>, lib: &library::Library, pages: &Pages,
                id: &str, what: &str, arg: &str, follow: Option<&str>) -> Value {
    let mut v = serde_json::to_value(&page).unwrap_or(json!({}));
    mark_rows(&mut v, Some(local), lib);
    v["art"] = json!(local.get(&page.th).cloned().unwrap_or_default());
    v["id"] = json!(id);
    v["kind"] = json!(what);
    v["arg"] = json!(arg);
    if let Some(f) = follow {
        v["follow"] = json!(f);
    }
    write_atomic(&Path::new(ui_dir()).join(format!("page-{id}.json")), v.to_string().as_bytes());
    remember(pages, id, format!("{what}:{arg}"), page);
    v
}

/// r42: the signed-in account, for the kept Home (homecache.rs): a hash of the session's SAPISID,
/// "" signed out
fn who(yt: &yt::Client) -> String {
    yt.session.lock().unwrap().as_ref().and_then(|s| s.sapisid().0).map(|v| hash(&v)).unwrap_or_default()
}

/// r42: the kept Home (homecache.rs), with the favourites as they are now, as page-ID.json at once,
/// marked `cached` and followed by page-<ID>n.json, the fresh Home; that id, or None when no Home is
/// kept for `key`
fn kept_home(key: &str, id: &str, lib: &library::Library, pages: &Pages) -> Option<String> {
    let (mut v, page) = homecache::load(key)?;
    let next = format!("{id}n");
    mark_rows(&mut v, None, lib);
    v["id"] = json!(id);
    v["kind"] = json!("home");
    v["arg"] = json!("");
    v["follow"] = json!(next);
    v["cached"] = json!(true);
    write_atomic(&Path::new(ui_dir()).join(format!("page-{id}.json")), v.to_string().as_bytes());
    remember(pages, id, "home:".into(), page);
    Some(next)
}

/// r42: the fresh Home written as soon as the rows on its first screen (homecache::FIRST_ROWS) have
/// their artwork (within 3 s), with the artwork already here for the rest, followed by
/// page-<ID>n.json once the rest is fetched: that id, or None when every artwork is here already
/// (the page is written once, as any other)
fn home_first_screen(art: &Arc<Art>, page: &yt::Page, lib: &library::Library, pages: &Pages, id: &str) -> Option<String> {
    let mut local = fetch_art(art, homecache::first_art(page, homecache::FIRST_ROWS), Duration::from_secs(3));
    let rest: Vec<String> = page_art(page).into_iter().filter(|u| !local.contains_key(u)).collect();
    let here = art_here(&rest);
    if here.len() == rest.len() {
        return None;
    }
    local.extend(here);
    let next = format!("{id}n");
    publish_page(page.clone(), &local, lib, pages, id, "home", "", Some(&next));
    Some(next)
}

/// Signed in: YouTube's current player version (the screen says when the prepared player is out of
/// date before anything is played) and the account's name for the Sign in row (r24: after a restart
/// it was only known again after signing in anew)
fn learn_account(yt: &yt::Client) {
    // r45: one at a time (each Home asks)
    static ASKING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    if ASKING.swap(true, Ordering::SeqCst) {
        return;
    }
    let _ = yt.player_id();
    // r45: an answer that failed is asked again (twice, 20 s apart, once the network is up): after
    // a restart the first Home came before Wi-Fi had joined, the account stayed unknown, and the
    // sign-in page was offered though the sign-in worked (2026-12-03)
    for attempt in 0..3 {
        // (r45: not asked while YouTube refuses the sign-in: yt.rs set_refused)
        if !yt.signed_in() || !yt.account.lock().unwrap().is_empty() || yt.refused.load(Ordering::SeqCst) {
            break;
        }
        match yt.account() {
            Ok(Some(name)) => {
                *yt.account.lock().unwrap() = name;
                break;
            }
            // r45: YouTube's account menu says these cookies are signed out: the sign-in page again
            Ok(None) => {
                log("account: YouTube says signed out: the sign-in page is offered again");
                yt.set_refused(true);
                break;
            }
            Err(e) => {
                log(&format!("account: {e}"));
                if attempt < 2 {
                    crate::net::wait_up(Duration::from_secs(600));
                    std::thread::sleep(Duration::from_secs(20));
                }
            }
        }
    }
    ASKING.store(false, Ordering::SeqCst);
}

// ---- r45 (owner: "adding lyrics function for YouTube Music player UI (add Lyrics button between
// add to favorite and Up Next)"): the playing song's lyrics, only when Now Playing's Lyrics opens ----
//
// `lyrics ID` (ID: the page's ask) writes lyrics.json: {"id", "v" (the song), "st"} with st
// "loading" at once, then "ok" with "text" and "source", "none" (no lyrics, or no YouTube song
// playing) or "error". YouTube Music is asked twice (yt.rs: the song's `next` for its lyrics page,
// then the page), with the sign-in as for every page. r45 (owner: "Try to implement time-synced
// lyrics"): the page is asked of YouTube Music's Android app, always signed out (yt.rs
// lyrics_timed): "ok" then has "lines", [[start ms, "words"], …], when YouTube has them timed
// ("text" is the same lines, for the plain view); the web client's page is asked (a third
// request) only when that answer has no words or was refused. The last song's answer is kept, so opening
// them again asks YouTube nothing; an error is not kept.
// r45 (owner: "if lyrics is not available for this song, disable the lyrics button, if lyrics UI is
// active, then close it up"): each YouTube song's lyrics page is looked up once it plays (the `next`
// above, signed out; YouTube Music's web player asks a song's `next` as it starts too), and
// state.json's "lyricsNow" says "yes", "no" or "" (not known: being looked up, or YouTube could
// not be asked). Lyrics opening then asks only for the page (none for a song without). An ask for the song already on its way
// waits for that answer; an ask for another song (the song changed while they loaded) makes the
// older one stop before its second request, and only the newest ask's song is written or kept.

/// r45: the newest ask, the song being fetched, and the last song's lyrics
#[derive(Default)]
struct LyricsKept {
    /// the newest ask: (its id, the song's video id, YouTube's language)
    newest: (String, String, String),
    /// (song, language) of the fetch on its way
    fetching: Option<(String, String)>,
    /// (song, language, its lyrics: None when it has none)
    last: Option<(String, String, Option<yt::Lyrics>)>,
    /// r45: the playing song's lyrics page as looked up while it plays: (song, None while looking
    /// or when YouTube could not be asked, Some(the page, or None for no lyrics))
    page: Option<(String, Option<Option<String>>)>,
}

impl LyricsKept {
    fn wants(&self, v: &str, hl: &str) -> bool {
        self.newest.1 == v && self.newest.2 == hl
    }
    /// r45: song `v`'s lyrics page, when looked up
    fn page_of(&self, v: &str) -> Option<Option<String>> {
        self.page.as_ref().filter(|(pv, _)| pv == v).and_then(|(_, p)| p.clone())
    }
    /// r45: whether song `v` has lyrics, as far as known: "yes", "no" or "" (state.json's lyricsNow)
    fn now(&self, v: &str) -> &'static str {
        if v.is_empty() {
            return "";
        }
        if let Some((lv, _, got)) = &self.last {
            if lv == v {
                return if got.is_some() { "yes" } else { "no" };
            }
        }
        match self.page_of(v) {
            Some(Some(_)) => "yes",
            Some(None) => "no",
            None => "",
        }
    }
}

/// r50 (owner, 2026-12-06: the lyrics icon "when timed lyrics is available just like how original
/// Sony does"): whether Sony's song `entry` (its id in the library `db`, on `storages`: mtpdb.rs)
/// has timed lyrics beside its file (sonylrc.rs timed_beside). No song, no file: false.
fn lyrics_mark(entry: i64, db: &Path, storages: &[(&str, &str)]) -> bool {
    crate::mtpdb::song(db, entry, storages).map(|s| crate::sonylrc::timed_beside(&s.path)).unwrap_or(false)
}

/// r50: Look up lyrics for Sony's song `ask` (sonylrc.rs): its file (where the library `db` has it,
/// on `storages`: mtpdb.rs), the song on YouTube Music, its timed lyrics saved beside the file; the
/// answer sonylyrics.json gets. Nothing is asked of YouTube without the network or the file.
fn sony_lyrics(ask: &crate::sonylrc::Ask, yt: &yt::Client, db: &Path, storages: &[(&str, &str)], online: bool) -> serde_json::Value {
    use crate::sonylrc::{look_up, lrc, same_song, save, Found, Saved};
    let answer = |st: &str| json!({ "id": ask.id, "st": st });
    let file = match crate::mtpdb::song(db, ask.entry, storages) {
        Ok(s) if !same_song(&s.title, &ask.title) => {
            log(&format!("sony lyrics: the library's song {} has another title", ask.entry));
            return answer("nofile");
        }
        Ok(s) if !s.path.is_file() => {
            log(&format!("sony lyrics: the library's file for song {} is not there", ask.entry));
            return answer("nofile");
        }
        Ok(s) => s.path,
        Err(e) => {
            log(&format!("sony lyrics: song {} not found in the library: {e}", ask.entry));
            return answer("nofile");
        }
    };
    if !online {
        return answer("offline");
    }
    let found = look_up(ask, |q| crate::net::retry("search", || yt.search_songs(q)), |v| yt.song_lyrics(v));
    let found_as = |it: &yt::Item, st: &str| { let mut v = answer(st); v["title"] = json!(it.t); v["artist"] = json!(it.s); v };
    match found {
        Found::Timed(it, l) => match save(&file, &lrc(ask, &l)) {
            Saved::Written(p) => {
                log(&format!("sony lyrics: {} timed lines saved", l.lines.len()));
                let mut v = found_as(&it, "saved");
                v["lines"] = json!(l.lines.len());
                v["file"] = json!(p.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default());
                v
            }
            Saved::Exists => found_as(&it, "exists"),
            Saved::Failed(e) => {
                log(&format!("sony lyrics: not saved: {e}"));
                let mut v = answer("error");
                v["msg"] = json!("write");
                v
            }
        },
        Found::Untimed(it) => found_as(&it, "untimed"),
        Found::None(it) => found_as(&it, "none"),
        Found::NoMatch => answer("nomatch"),
        Found::Error(e) => {
            log(&format!("sony lyrics: {e}"));
            let mut v = answer("error");
            v["msg"] = json!("youtube");
            v
        }
    }
}

/// r45: the lyrics page of song `v` looked up on a thread (once for each song, as it plays) unless
/// it has been; `look` is the lookup (yt.rs lyrics_page)
fn look_up_lyrics<F>(kept: &Arc<Mutex<LyricsKept>>, v: &str, look: F) -> Option<std::thread::JoinHandle<()>>
where
    F: FnOnce() -> Result<Option<String>, String> + Send + 'static,
{
    {
        let mut k = kept.lock().unwrap();
        if v.is_empty() || k.page.as_ref().map_or(false, |(pv, _)| pv == v) {
            return None;
        }
        k.page = Some((v.to_string(), None));
    }
    let (kept, v) = (kept.clone(), v.to_string());
    Some(std::thread::spawn(move || {
        let r = look();
        let mut k = kept.lock().unwrap();
        match r {
            Ok(p) if k.page.as_ref().map_or(false, |(pv, _)| *pv == v) => k.page = Some((v, Some(p))),
            Ok(_) => {}
            Err(e) => log(&format!("lyrics: {e}")),
        }
    }))
}

/// r47: whether the song playing has lyrics (state.json's lyricsNow): as kept with its download
/// (`kept`), else as looked up (`looked`); without the network, a song whose lyrics are neither kept
/// nor already here has none to show ("no": Lyrics greyed out)
fn lyrics_now(kept: &'static str, looked: &'static str, song: &str, online: bool) -> &'static str {
    if !kept.is_empty() {
        kept
    } else if looked == "yes" || online || song.is_empty() {
        looked
    } else {
        "no"
    }
}

/// r45: lyrics.json's text: ask `id`, song `v`, state `st`, and the lyrics when "ok"
fn lyrics_json(id: &str, v: &str, st: &str, got: Option<&yt::Lyrics>) -> String {
    let mut j = json!({ "id": id, "v": v, "st": st });
    if let Some(l) = got {
        j["text"] = json!(l.text);
        j["source"] = json!(l.source);
        if !l.lines.is_empty() {
            j["lines"] = json!(l.lines);   // r45 (timed): [[ms, "words"], …]
        }
    }
    j.to_string()
}

/// r45: what a finished ask writes: its lyrics, or none
fn lyrics_answer(id: &str, v: &str, got: &Option<yt::Lyrics>) -> String {
    match got {
        Some(l) => lyrics_json(id, v, "ok", Some(l)),
        None => lyrics_json(id, v, "none", None),
    }
}

/// r45: answer ask `id` for song `v` (YouTube's language `hl`) in `dir`/lyrics.json: the kept answer
/// at once; else "loading", and `fetch` on a thread (its handle) unless that song is on its way
/// already. `fetch` is given a test of whether its song is still the newest ask's (for between its
/// requests); its answer is written, as the newest ask's, and kept (an error is not) only if so.
fn ask_lyrics<F>(dir: PathBuf, kept: Arc<Mutex<LyricsKept>>, id: String, v: String, hl: String, fetch: F) -> Option<std::thread::JoinHandle<()>>
where
    F: FnOnce(&dyn Fn() -> bool) -> Result<Option<yt::Lyrics>, String> + Send + 'static,
{
    let path = dir.join("lyrics.json");
    {
        let mut k = kept.lock().unwrap();
        k.newest = (id.clone(), v.clone(), hl.clone());
        if v.is_empty() {
            write_atomic(&path, lyrics_json(&id, &v, "none", None).as_bytes());
            return None;
        }
        if let Some((kv, khl, got)) = &k.last {
            if *kv == v && *khl == hl {
                write_atomic(&path, lyrics_answer(&id, &v, got).as_bytes());
                return None;
            }
        }
        write_atomic(&path, lyrics_json(&id, &v, "loading", None).as_bytes());
        if k.fetching.as_ref().map_or(false, |(fv, fhl)| *fv == v && *fhl == hl) {
            return None;
        }
        k.fetching = Some((v.clone(), hl.clone()));
    }
    Some(std::thread::spawn(move || {
        let wanted = || kept.lock().unwrap().wants(&v, &hl);
        let r = fetch(&wanted);
        let mut k = kept.lock().unwrap();
        if k.fetching.as_ref().map_or(false, |(fv, fhl)| *fv == v && *fhl == hl) {
            k.fetching = None;
        }
        if !k.wants(&v, &hl) {
            return;
        }
        let id = k.newest.0.clone();
        match r {
            Ok(got) => {
                write_atomic(&path, lyrics_answer(&id, &v, &got).as_bytes());
                k.last = Some((v, hl, got));
            }
            Err(e) => {
                log(&format!("lyrics: {e}"));
                write_atomic(&path, lyrics_json(&id, &v, "error", None).as_bytes());
            }
        }
    }))
}

/// Signed in, and YouTube's current player (last looked up) is not prepared yet
fn need_prepare(yt: &yt::Client) -> bool {
    yt.signed_in() && yt.cached_player().map_or(false, |id| !jsc::has_prepared(&id))
}

struct Daemon {
    tx: Sender<Cmd>,
    sh: Arc<player::Shared>,
    yt: Arc<yt::Client>,
    art: Arc<Art>,
    dlna: dlna::Dlna,
    pages: Arc<Mutex<HashMap<String, (String, yt::Page)>>>, // id -> (what was asked, page)
    now_art: Arc<Mutex<(String, String)>>,                   // remote -> local
    pair: Mutex<Option<Arc<pair::Pairing>>>,
    pair_err: Mutex<String>,
    lib: Arc<library::Library>,
    /// r28: where a held side button has seeked to (the player reports it a moment later)
    seek_to: Mutex<Option<(f64, Instant)>>,
    /// r45: the last song's lyrics and the newest ask (ask_lyrics)
    lyrics: Arc<Mutex<LyricsKept>>,
}

/// A queued track as a library row.
fn item_of(q: &QItem) -> yt::Item {
    let s = [q.a.as_str(), q.al.as_str()].iter().filter(|x| !x.is_empty()).cloned().collect::<Vec<_>>().join(" \u{2022} ");
    yt::Item { k: "song".into(), t: q.t.clone(), s, th: q.art.clone(), v: q.v.clone(), d: q.d, ..Default::default() }
}

/// Songs of a page (`page`'s rows `items`) as queue entries. Album rows carry no artwork, album or
/// artist of their own: the page's artwork (else `th`, the row it was opened from), its title for an
/// album (`album`), and r41: its artist from its header's link to the artist (yt::Page::artist).
/// r39-r40 took the first part of the page's subtitle that was not "Album", "Playlist", "Single",
/// "EP" or digits, which in Chinese and Japanese was the kind ("單曲 • 2026年"): Now Playing named the
/// artist "單曲". Without a linked artist the entry has none, and the stream's author fills it in
/// when it plays (player.rs).
fn page_songs<'a>(page: &yt::Page, items: impl Iterator<Item = &'a yt::Item>, album: bool, th: &str) -> Vec<QItem> {
    items.filter(|i| !i.v.is_empty()).map(|i| {
        let mut q = player::yt_item(i);
        if q.art.is_empty() { q.art = yt::art_url(if page.th.is_empty() { th } else { &page.th }, 544); }
        // r46: a downloaded song's artwork is kept with it
        if let Some(u) = crate::offline::store().art_of(&q.v) { q.art = u; }
        if q.al.is_empty() && album { q.al = page.title.clone(); }
        if q.a.is_empty() { q.a = page.artist.clone(); }
        q
    }).collect()
}

/// r46: album or playlist `b`'s songs (its page `p`) downloaded as that album; how many joined
fn want_album(b: &str, k: &str, p: &yt::Page, th: &str) -> usize {
    let album = b.starts_with("MPREb_");
    let songs = page_songs(p, p.sections.iter().flat_map(|s| s.items.iter()), album, th);
    let kind = if !k.is_empty() { k.to_string() } else if album { "album".into() } else { "playlist".into() };
    let a = crate::offline::Album { b: b.to_string(), k: kind, t: p.title.clone(), a: p.artist.clone(), th: if p.th.is_empty() { th.to_string() } else { p.th.clone() }, ..Default::default() };
    crate::offline::store().want_album(a, &songs)
}

/// The tracks a row stands for: the song itself, or an album's or playlist's songs (fetched).
fn row_tracks(yt: &yt::Client, row: &yt::Item, page: &yt::Page, what: &str) -> Vec<QItem> {
    if !row.v.is_empty() {
        return page_songs(page, std::iter::once(row), what.starts_with("browse:MPREb_"), "");
    }
    if row.b.is_empty() {
        return vec![];
    }
    // r46: an album or playlist downloaded (the Downloads page's rows): its songs as kept here
    if let Some(b) = row.b.strip_prefix("offline:") {
        let off = crate::offline::store();
        let vs: Vec<String> = off.album_page(b).map(|p| p.sections.iter().flat_map(|s| s.items.iter().map(|i| i.v.clone())).collect()).unwrap_or_default();
        return off.queue_of(&vs);
    }
    match crate::net::retry("songs", || yt.browse(&row.b)) {
        Ok(p) => page_songs(&p, p.sections.iter().flat_map(|s| s.items.iter()), row.b.starts_with("MPREb_"), &row.th),
        Err(_) => vec![],
    }
}

fn conf_read() -> HashMap<String, String> {
    std::fs::read_to_string(conf_path())
        .unwrap_or_default()
        .lines()
        .filter_map(|l| l.split_once('=').map(|(k, v)| (k.trim().to_string(), v.trim().to_string())))
        .collect()
}

fn conf_write(m: &HashMap<String, String>) {
    let mut s = String::new();
    let mut keys: Vec<_> = m.keys().collect();
    keys.sort();
    for k in keys {
        s.push_str(&format!("{k}={}\n", m[k]));
    }
    write_atomic(Path::new(&conf_path()), s.as_bytes());
}

impl Daemon {
    fn handle(&self, text: &str) {
        let lines: Vec<&str> = text.lines().collect();
        let a = |i: usize| lines.get(i).copied().unwrap_or("").trim();
        log(&format!("command {}", a(0)));
        match a(0) {
            "page" => {
                let id = a(1).chars().filter(|c| c.is_ascii_alphanumeric()).take(16).collect::<String>();
                if id.is_empty() {
                    return;
                }
                let (what, arg) = (a(2).to_string(), lines.get(3).map(|s| s.trim().to_string()).unwrap_or_default());
                let (yt, art, pages, lib) = (self.yt.clone(), self.art.clone(), self.pages.clone(), self.lib.clone());
                if what == "search" && !arg.is_empty() {
                    lib.searched(&arg);
                }
                std::thread::spawn(move || {
                    let t0 = Instant::now();
                    let mut id = id;
                    let key = homecache::key(&yt.hl(), &who(&yt));
                    if what == "home" {
                        // signed in: the player version and the account's name (r42: beside Home,
                        // not before it: two of YouTube's answers the page waited for)
                        if yt.signed_in() {
                            let yt = yt.clone();
                            std::thread::spawn(move || learn_account(&yt));
                        }
                        // r42: the kept Home at once; the fresh one follows
                        if let Some(next) = kept_home(&key, &id, &lib, &pages) {
                            id = next;
                            debug_log(&format!("home: kept Home in {} ms", t0.elapsed().as_millis()));
                        }
                    }
                    // (r43: asked again once if the network changed or went away meanwhile: the
                    // request on the old network was ended, net.rs)
                    let r = crate::net::retry("page", || match what.as_str() {
                        "home" => yt.home(),
                        "search" if !arg.is_empty() => yt.search(&arg),
                        "browse" if !arg.is_empty() => yt.browse(&arg),
                        // r41: an artist page shelf's whole list (its section's "more": Show all)
                        "more" if !arg.is_empty() => yt.more(&arg),
                        // r46: the songs downloaded (offline.rs), and an album or playlist downloaded
                        // whole ("offline:<id>"): from the Walkman's own storage, no network
                        "library" if arg == "downloads" => Ok(crate::offline::store().page()),
                        "browse" if arg.starts_with("offline:") => crate::offline::store().album_page(&arg["offline:".len()..]).ok_or_else(|| "not downloaded".to_string()),
                        // the owner's own lists (library.rs): recent, favorites, searches
                        "library" => lib.page(&arg).ok_or_else(|| "unknown list".to_string()),
                        _ => Err("unknown page".into()),
                    });
                    match r {
                        Ok(mut page) => {
                            let fetched = t0.elapsed().as_millis();
                            // r42: Home first with its first screen's artwork
                            if what == "home" {
                                if let Some(next) = home_first_screen(&art, &page, &lib, &pages, &id) {
                                    id = next;
                                    debug_log(&format!("home: fetched in {fetched} ms, first screen's artwork in {} ms", t0.elapsed().as_millis()));
                                }
                            }
                            // (r41: a whole discography has up to 500 covers: longer, still within the
                            // QML's 30 s with its continuations; covers not fetched by then show
                            // Sony's substitute jacket)
                            let budget = Duration::from_secs(if what == "more" { 10 } else { 6 });
                            // r46: the downloads' artwork is kept with them (no network asked)
                            let downloads = (what == "library" && arg == "downloads") || arg.starts_with("offline:");
                            let local = if downloads { crate::offline::store().local_art() } else { fetch_page_art(&art, &mut page, budget) };
                            let (rows, arts) = (page.sections.iter().map(|s| s.items.len()).sum::<usize>(), local.len());
                            let v = publish_page(page, &local, &lib, &pages, &id, &what, &arg, None);
                            if what == "home" {
                                homecache::save(&key, &v);
                                debug_log(&format!("home: fetched in {fetched} ms, {rows} rows, {arts} artwork in {} ms", t0.elapsed().as_millis()));
                            }
                            art.prune();
                        }
                        Err(e) => {
                            log(&format!("page {what}: {e}"));
                            let path = Path::new(ui_dir()).join(format!("page-{id}.json"));
                            write_atomic(&path, json!({ "id": id, "kind": what, "arg": arg, "error": e }).to_string().as_bytes());
                        }
                    }
                });
            }
            "play" => {
                // play PAGE SECTION ITEM: an album or playlist plays on from the row; a song from
                // home or search plays as YouTube Music's radio of that song
                let pages = self.pages.lock().unwrap();
                let Some((what, page)) = pages.get(a(1)) else { return };
                let (si, ii) = (a(2).parse::<usize>().unwrap_or(0), a(3).parse::<usize>().unwrap_or(0));
                let Some(sec) = page.sections.get(si) else { return };
                let Some(row) = sec.items.get(ii) else { return };
                if row.v.is_empty() {
                    return;
                }
                let list_page = what.starts_with("browse:MPREb_") || what.starts_with("browse:VL") || what.starts_with("browse:PL") || what.starts_with("browse:OLAK")
                    || what == "library:recent" || what == "library:favorites";
                // r46: the downloads' songs as they are kept (their artwork here): the section's
                let downloads = what == "library:downloads" || what.starts_with("browse:offline:");
                let cmd = if downloads {
                    // (without the network, only the songs here: an album's still waiting are left out)
                    let off = crate::offline::store();
                    let online = crate::net::up();
                    let vs: Vec<String> = sec.items.iter().filter(|i| !i.v.is_empty() && (online || i.v == row.v || off.has(&i.v))).map(|i| i.v.clone()).collect();
                    let start = vs.iter().position(|v| *v == row.v).unwrap_or(0);
                    Cmd::Play { items: crate::offline::store().queue_of(&vs), start, radio: false }
                } else if list_page {
                    let items: Vec<&yt::Item> = sec.items.iter().filter(|i| !i.v.is_empty()).collect();
                    let start = items.iter().position(|i| i.v == row.v).unwrap_or(0);
                    // album rows carry no artwork, album name or artist of their own: the page's
                    // (r41: its artist from the header's link, page_songs)
                    let q = page_songs(page, items.into_iter(), what.starts_with("browse:MPREb_"), "");
                    Cmd::Play { items: q, start, radio: false }
                } else {
                    Cmd::Play { items: vec![player::yt_item(row)], start: 0, radio: true }
                };
                let _ = self.tx.send(cmd);
            }
            // r46 (owner: "add an option to download music for offline listening", "Download can be
            // whole album download or single song download"): dl PAGE SECTION ITEM, a row's song on
            // its own, or an album's or playlist's songs as that album (its page fetched); dl-page
            // PAGE, the album or playlist page open; dl-now, the song playing; dl-rm ID, a song or
            // (offline:<id>, or its page's id) an album or playlist removed
            "dl" | "dl-page" => {
                let page_id = a(1).to_string();
                let found = self.pages.lock().unwrap().get(&page_id).cloned();
                let Some((what, page)) = found else { return };
                let (si, ii) = (a(2).parse::<usize>().unwrap_or(0), a(3).parse::<usize>().unwrap_or(0));
                let row = if a(0) == "dl" {
                    let Some(r) = page.sections.get(si).and_then(|s| s.items.get(ii)).cloned() else { return };
                    Some(r)
                } else {
                    None
                };
                let yt = self.yt.clone();
                std::thread::spawn(move || {
                    let n = match row {
                        Some(r) if !r.v.is_empty() => crate::offline::store().want(&page_songs(&page, std::iter::once(&r), what.starts_with("browse:MPREb_"), "")),
                        Some(r) if !r.b.is_empty() && !r.b.starts_with("offline:") => match crate::net::retry("songs", || yt.browse(&r.b)) {
                            Ok(p) => want_album(&r.b, &r.k, &p, &r.th),
                            Err(e) => { log(&format!("downloads: {e}")); 0 }
                        },
                        Some(_) => 0,
                        None => match what.strip_prefix("browse:") {
                            Some(b) if !b.starts_with("offline:") => want_album(b, "", &page, ""),
                            _ => 0,
                        },
                    };
                    log(&format!("downloads: {n} songs asked for"));
                });
            }
            "dl-now" => {
                let idx = self.sh.state.lock().unwrap().idx;
                let it = self.sh.queue.lock().unwrap().get(idx).cloned();
                if let Some(it) = it.filter(|it| it.src == "yt") {
                    if a(1) == "rm" {
                        crate::offline::store().remove(&it.v);
                    } else {
                        crate::offline::store().want(&[it]);
                    }
                }
            }
            "dl-rm" => {
                let id = a(1);
                let b = id.strip_prefix("offline:").unwrap_or(id);
                if !crate::offline::store().remove_album(b) {
                    crate::offline::store().remove(id);
                }
            }
            "playq" => {
                let i = a(1).parse::<usize>().unwrap_or(0);
                let q = self.sh.queue.lock().unwrap().clone();
                if i < q.len() {
                    let _ = self.tx.send(Cmd::Play { items: q, start: i, radio: false });
                }
            }
            "queue" => {
                let q = self.sh.queue.lock().unwrap().clone();
                let idx = self.sh.state.lock().unwrap().idx;
                // r39: each YouTube song says whether it is a favourite (Up next's row options)
                let items: Vec<serde_json::Value> = q.iter().map(|it| {
                    let mut v = serde_json::to_value(it).unwrap_or(json!({}));
                    v["fav"] = json!(it.src == "yt" && !it.v.is_empty() && self.lib.is_favorite(&format!("v:{}", it.v)));
                    v
                }).collect();
                write_atomic(&Path::new(ui_dir()).join("queue.json"), json!({ "idx": idx, "items": items }).to_string().as_bytes());
            }
            // r50 (owner: timed lyrics for Sony's songs): sonylyrics ID TITLE ARTIST ALBUM LENGTH_MS ENTRY, the
            // song Sony's player has looked up on YouTube Music and its timed lyrics saved beside it
            // (sonylrc.rs), the answer in sonylyrics.json
            "sonylyrics" => {
                let Some(ask) = crate::sonylrc::Ask::from_lines(&lines[1..]) else { return };
                let yt = self.yt.clone();
                std::thread::spawn(move || {
                    let dir = PathBuf::from(ui_dir());
                    let out = |v: serde_json::Value| write_atomic(&dir.join("sonylyrics.json"), v.to_string().as_bytes());
                    out(json!({ "id": ask.id, "st": "looking" }));
                    let v = sony_lyrics(&ask, &yt, Path::new(crate::mtpdb::DB), crate::mtpdb::STORAGES, crate::net::up());
                    out(v);
                });
            }
            // r50 (owner: the lyrics icon for timed lyrics): lyricsmark ID ENTRY, whether Sony's song ENTRY
            // (the player screen's entry_id) has timed lyrics beside its file, into lyricsmark.json
            "lyricsmark" => {
                let id = a(1).chars().filter(|c| c.is_ascii_alphanumeric()).take(16).collect::<String>();
                let entry = a(2).parse::<i64>().unwrap_or(0);
                if id.is_empty() {
                    return;
                }
                std::thread::spawn(move || {
                    let timed = lyrics_mark(entry, Path::new(crate::mtpdb::DB), crate::mtpdb::STORAGES);
                    write_atomic(&PathBuf::from(ui_dir()).join("lyricsmark.json"),
                                 json!({ "id": id, "entry": entry, "timed": timed }).to_string().as_bytes());
                });
            }
            // r45 (owner: Now Playing's Lyrics): lyrics ID, the playing song's lyrics into lyrics.json
            // (ask_lyrics); none for a song that is not YouTube's (DLNA)
            "lyrics" => {
                let id = a(1).chars().filter(|c| c.is_ascii_alphanumeric()).take(16).collect::<String>();
                if id.is_empty() {
                    return;
                }
                let idx = self.sh.state.lock().unwrap().idx;
                let v = self.sh.queue.lock().unwrap().get(idx).filter(|q| q.src == "yt").map(|q| q.v.clone()).unwrap_or_default();
                let yt = self.yt.clone();
                let song = v.clone();
                // r45: the page looked up while the song plays, if it has been
                let known = self.lyrics.lock().unwrap().page_of(&v);
                // r47 (owner: "download also save timed-lyrics if available"): a downloaded song's
                // lyrics kept with it (offline.rs): from the file, nothing asked
                if let Some(saved) = crate::offline::store().lyrics_of(&v) {
                    ask_lyrics(PathBuf::from(ui_dir()), self.lyrics.clone(), id, v, self.yt.hl(), move |_| Ok(saved));
                    return;
                }
                // (r43: each request asked again once if the network changed meanwhile, net.rs)
                ask_lyrics(PathBuf::from(ui_dir()), self.lyrics.clone(), id, v, self.yt.hl(), move |newest| {
                    let page = match known {
                        Some(p) => p,
                        None => crate::net::retry("lyrics", || yt.lyrics_page(&song))?,
                    };
                    let Some(page) = page else { return Ok(None) };
                    if !newest() {
                        return Err("another song asked for".into());
                    }
                    // r45 (owner: "Try to implement time-synced lyrics"): YouTube Music's Android
                    // app's answer, signed out (timed, or the words); the web client's page only
                    // when it has neither or was refused
                    if let Some(l) = crate::net::retry("lyrics", || yt.lyrics_timed(&page))? {
                        return Ok(Some(l));
                    }
                    if !newest() {
                        return Err("another song asked for".into());
                    }
                    crate::net::retry("lyrics", || yt.lyrics(&page))
                });
            }
            // r39: Up next's row options and drag and drop: queue-edit INDEX KEY next|remove|move [TO];
            // fav-q INDEX KEY
            "queue-edit" => {
                let from = a(1).parse::<usize>().unwrap_or(usize::MAX);
                let to = if a(3) == "move" { a(4).parse::<usize>().ok() } else { None };
                if a(3) == "move" && to.is_none() { return; }
                let _ = self.tx.send(Cmd::Edit { from, key: a(2).to_string(), remove: a(3) == "remove", to });
            }
            "fav-q" => {
                let i = a(1).parse::<usize>().unwrap_or(usize::MAX);
                let it = {
                    let q = self.sh.queue.lock().unwrap();
                    q.get(i).filter(|it| player::item_key(it) == a(2)).cloned()
                        .or_else(|| q.iter().find(|it| player::item_key(it) == a(2)).cloned())
                };
                if let Some(it) = it.filter(|it| it.src == "yt" && !it.v.is_empty()) {
                    self.lib.toggle_favorite(item_of(&it));
                    self.sh.state.lock().unwrap().qv += 1;
                }
            }
            "pause" => { let _ = self.tx.send(Cmd::Pause); }
            "resume" => { let _ = self.tx.send(Cmd::Resume); }
            "toggle" => { let _ = self.tx.send(Cmd::Toggle); }
            "next" => { let _ = self.tx.send(Cmd::Next); }
            "prev" => { let _ = self.tx.send(Cmd::Prev); }
            "stop" => { let _ = self.tx.send(Cmd::Stop); }
            "yield" => {
                // r41: Sony's player takes over (it played or opened something): it played last
                self.sh.state.lock().unwrap().own("sony");
                let _ = self.tx.send(Cmd::Yield);
            }
            // r41: Sony's player plays while this one does not (paused, stopped): it played last,
            // and nothing here stops (a paused song stays paused)
            "sony" => self.sh.state.lock().unwrap().own("sony"),
            // r41: Sony's app left music playback for a function that takes the output (Patchman's
            // hook saw the function change: FM radio, the recorder, …): paused where it is, as Sony's
            // player is (never stopped: the track, its position and the queue stay), and Sony's
            // turn. Nothing resumes when the app comes back to music.
            "away" => player::away(&self.sh, &self.tx, "sony"),
            // r41: Sony's USB DAC mode started: the same, with owner "usbdac" (State::held: nothing but
            // the page starts playback here meanwhile); when it ends, Sony's player's turn (the app
            // goes back to it), nothing resumed; a song the owner started here meanwhile keeps "net"
            "usbdac" => player::away(&self.sh, &self.tx, "usbdac"),
            "usbdac-end" => self.sh.state.lock().unwrap().function_ended("usbdac"),
            // r41: Sony's Bluetooth receiver, the same way with owner "btrx" (the phone plays through
            // Sony's one music track; the side buttons are Sony's, which passes them on to the phone)
            "btrx" => player::away(&self.sh, &self.tx, "btrx"),
            "btrx-end" => self.sh.state.lock().unwrap().function_ended("btrx"),
            "seek" => { if let Ok(t) = a(1).parse::<f64>() { let _ = self.tx.send(Cmd::Seek(t)); } }
            // r28: holding a side button (seconds from the current position)
            "seekby" => {
                if let Ok(d) = a(1).parse::<f64>() {
                    let (pos, dur) = { let st = self.sh.state.lock().unwrap(); (st.pos, st.dur) };
                    // repeats of one hold add up from the last target, not the reported position
                    let mut last = self.seek_to.lock().unwrap();
                    let base = match *last { Some((t, at)) if at.elapsed() < Duration::from_millis(1500) => t, _ => pos };
                    let t = (base + d).max(0.0);
                    *last = Some((if dur > 1.0 { t.min(dur - 1.0) } else { t }, Instant::now()));
                    let _ = self.tx.send(Cmd::Seek(if dur > 1.0 { t.min(dur - 1.0) } else { t }));
                }
            }
            // a row's options (MusicPanel): favourite, play next, add to queue
            "fav" => {
                let pages = self.pages.lock().unwrap();
                let Some((_, page)) = pages.get(a(1)) else { return };
                let (si, ii) = (a(2).parse::<usize>().unwrap_or(0), a(3).parse::<usize>().unwrap_or(0));
                let Some(row) = page.sections.get(si).and_then(|s| s.items.get(ii)) else { return };
                let mut row = row.clone();
                if row.th.is_empty() { row.th = page.th.clone(); }
                self.lib.toggle_favorite(row);
                self.sh.state.lock().unwrap().qv += 1;
            }
            "fav-now" => {
                let idx = self.sh.state.lock().unwrap().idx;
                let q = self.sh.queue.lock().unwrap().get(idx).cloned();
                if let Some(q) = q.filter(|q| q.src == "yt" && !q.v.is_empty()) {
                    self.lib.toggle_favorite(item_of(&q));
                    self.sh.state.lock().unwrap().qv += 1;
                }
            }
            "queue-add" => {
                let pages = self.pages.lock().unwrap();
                let Some((what, page)) = pages.get(a(1)).cloned() else { return };
                drop(pages);
                let (si, ii) = (a(2).parse::<usize>().unwrap_or(0), a(3).parse::<usize>().unwrap_or(0));
                let Some(row) = page.sections.get(si).and_then(|s| s.items.get(ii)).cloned() else { return };
                let next = a(4) == "next";
                let (yt, tx) = (self.yt.clone(), self.tx.clone());
                std::thread::spawn(move || {
                    let items = row_tracks(&yt, &row, &page, &what);
                    if !items.is_empty() {
                        let _ = tx.send(Cmd::Insert { items, next });
                    }
                });
            }
            "search-forget" => self.lib.forget_search(lines.get(1).map(|s| s.trim()).unwrap_or("")),
            "search-clear" => self.lib.clear_searches(),
            // r33: shuffle the songs after the current one (off: their order before), and repeat
            "shuffle" => {
                let on = a(1) == "on";
                self.set_shuffle(on);
                let mut c = conf_read();
                c.insert("shuffle".into(), if on { "on".into() } else { "off".into() });
                conf_write(&c);
            }
            "repeat" => {
                let mode: u8 = match a(1) { "one" => 1, "all" => 2, _ => 0 };
                self.sh.repeat.store(mode, Ordering::SeqCst);
                self.sh.state.lock().unwrap().repeat = mode;
                let mut c = conf_read();
                c.insert("repeat".into(), ["off", "one", "all"][mode as usize].into());
                conf_write(&c);
            }
            // r36: Sony's language for YouTube's own text (the QML sends it when it differs)
            "lang" => {
                let l = match a(1) { "ja" => "ja", "zh-TW" => "zh-TW", _ => "en" };
                *self.yt.hl.lock().unwrap() = l.to_string();
                let mut c = conf_read();
                c.insert("lang".into(), l.into());
                conf_write(&c);
            }
            // r39: the digital level meter on Now Playing (netplayd measures what it plays)
            "meter" => {
                let on = a(1) == "on";
                crate::output::METER.store(on, Ordering::SeqCst);
                crate::output::analyzer_update();
                // (r41: an older page's choice is the display's too)
                let d = if on { "meter" } else if crate::spectrum::display() == "meter" { "cover" } else { crate::spectrum::display() };
                crate::spectrum::set_display(d);
                let mut c = conf_read();
                c.insert("meter".into(), if on { "on" } else { "off" }.into());
                c.insert("display".into(), d.into());
                conf_write(&c);
            }
            // r41: what Now Playing shows in the artwork's place, as Sony's player's "Change Playback
            // Screen": "cover", "spectrum" (the spectrum analyzer) or "meter" (the digital level
            // meter, above a smaller artwork); kept in netplay.conf (display=, and meter= for an older
            // netplayd)
            "display" => {
                let d = crate::spectrum::set_display(a(1));
                crate::output::METER.store(d == "meter", Ordering::SeqCst);
                crate::output::analyzer_update();
                let mut c = conf_read();
                c.insert("display".into(), d.into());
                c.insert("meter".into(), if d == "meter" { "on" } else { "off" }.into());
                conf_write(&c);
            }
            // r41: the spectrum analyzer is shown and something plays (on, renewed every 20 s), or not
            "spectrum" => {
                crate::spectrum::ask(a(1) == "on");
                crate::output::analyzer_update();
            }
            "autoplay" => {
                let on = a(1) != "off";
                self.sh.autoplay.store(on, Ordering::SeqCst);
                // r42: at once: its suggestions into the queue, or its songs out of it (player.rs)
                let _ = self.tx.send(Cmd::Autoplay(on));
                let mut c = conf_read();
                c.insert("autoplay".into(), if on { "on".into() } else { "off".into() });
                conf_write(&c);
            }
            "signin" => {
                let mut cur = self.pair.lock().unwrap();
                if cur.as_ref().map_or(false, |p| p.active()) {
                    return;
                }
                // r45 (owner's request): no sign-in page while the sign-in works and YouTube's player
                // is prepared (the screen shows the account and Sign out only)
                if self.yt.sign_in_valid() && !need_prepare(&self.yt) {
                    *cur = None;
                    self.pair_err.lock().unwrap().clear();
                    log("sign-in page not opened: already signed in");
                    return;
                }
                let sh = self.sh.clone();
                let unblock: Arc<dyn Fn() + Send + Sync> = Arc::new(move || sh.unblock.store(true, Ordering::SeqCst));
                match pair::start(self.yt.clone(), unblock) {
                    Ok(p) => { *cur = Some(p); self.pair_err.lock().unwrap().clear(); }
                    Err(e) => { *cur = None; *self.pair_err.lock().unwrap() = e; }
                }
            }
            "signin-stop" => {
                if let Some(p) = self.pair.lock().unwrap().as_ref() {
                    p.stop();
                }
            }
            "signout" => {
                if let Some(p) = self.pair.lock().unwrap().take() {
                    p.stop();
                }
                auth::Session::clear();
                *self.yt.session.lock().unwrap() = None;
                self.yt.account.lock().unwrap().clear();
                self.yt.set_refused(false);
                self.yt.reset_ids();
                self.yt.reset_web();     // r45
                homecache::forget();     // r42: the account's Home is not kept
                log("signed out");
            }
            // r43: the page saw the network change (wifi.json: connected again, another network or
            // address): requests and streams on the old network are ended and tried again (net.rs;
            // nothing when netplayd has just handled the same change)
            "netchange" => {
                if !crate::net::force() {
                    log("network: refresh asked; already done");
                }
            }
            "dlna" => {
                let on = a(1) == "on";
                self.dlna.set(on);
                let mut c = conf_read();
                c.insert("dlna".into(), if on { "on".into() } else { "off".into() });
                conf_write(&c);
            }
            _ => {}
        }
    }

    fn set_shuffle(&self, on: bool) {
        let idx = self.sh.state.lock().unwrap().idx;
        {
            let mut q = self.sh.queue.lock().unwrap();
            let mut keep = self.sh.unshuffled.lock().unwrap();
            if on {
                *keep = Some(q.iter().map(player::item_key).collect());
                player::shuffle_after(&mut q, idx);
            } else if let Some(order) = keep.take() {
                let mut at: HashMap<String, usize> = HashMap::new();
                for (i, k) in order.into_iter().enumerate() {
                    at.entry(k).or_insert(i);
                }
                let start = (idx + 1).min(q.len());
                // stable: songs added since keep their order, after the others
                q[start..].sort_by_key(|it| at.get(&player::item_key(it)).copied().unwrap_or(usize::MAX));
            }
        }
        self.sh.state.lock().unwrap().shuffle = on;
    }

    fn state_json(&self) -> String {
        let st = self.sh.state.lock().unwrap().clone();
        // the now-playing artwork, fetched once per track
        let local = {
            let mut na = self.now_art.lock().unwrap();
            if na.0 != st.art {
                na.0 = st.art.clone();
                na.1.clear();
                // r46: a downloaded song's artwork is here already
                if st.art.starts_with("file://") {
                    na.1 = st.art.clone();
                } else if !st.art.is_empty() {
                    let (art, url, slot) = (self.art.clone(), st.art.clone(), self.now_art.clone());
                    std::thread::spawn(move || {
                        if let Some(p) = art.get(&url, 544) {
                            let mut s = slot.lock().unwrap();
                            if s.0 == url {
                                s.1 = format!("file://{}", p.display());
                            }
                        }
                        art.prune();   // (r42: each song's artwork counts too: /tmp is RAM)
                    });
                }
            }
            na.1.clone()
        };
        let mut v = serde_json::to_value(&st).unwrap_or(json!({}));
        v["artf"] = json!(local);
        v["dlna"] = json!(self.dlna.enabled.load(Ordering::SeqCst));
        v["autoplay"] = json!(self.sh.autoplay.load(Ordering::SeqCst));
        // r42: the queue's songs kept (cache.rs), and playback waiting for the network
        v["cacheMb"] = json!(self.sh.cache.cap_mb());
        let (songs, mb) = self.sh.cache.stats();
        v["cacheSongs"] = json!(songs);
        v["cacheUsedMb"] = json!(mb);
        v["caching"] = json!(self.sh.cache.busy());   // (the status bar's activity mark)
        v["buffering"] = json!(st.st == "playing" && crate::http::stalled());
        v["lang"] = json!(self.yt.hl());
        v["meter"] = json!(crate::output::METER.load(Ordering::SeqCst));
        v["display"] = json!(crate::spectrum::display());   // r41
        // r49: false while the meter or the spectrum is shown and the screen is off (neither is
        // measured then; the page stops reading them)
        v["lit"] = json!(crate::spectrum::screen_lit());
        // the current track is a favourite (Now Playing's heart)
        let cur = self.sh.queue.lock().unwrap().get(st.idx).map(|q| q.v.clone()).unwrap_or_default();
        v["favNow"] = json!(st.src == "yt" && !cur.is_empty() && self.lib.is_favorite(&format!("v:{cur}")));
        // r45 (owner: Lyrics disabled for a song without): its lyrics page looked up once it plays
        // (not while it loads: its stream comes first)
        let song = if st.src == "yt" { cur.as_str() } else { "" };
        // r47: a downloaded song's lyrics are known from its download (offline.rs): nothing looked up
        let kept = crate::offline::store().lyrics_known(song);
        if st.st == "playing" && crate::net::up() && kept.is_empty() {
            let (yt, vid) = (self.yt.clone(), song.to_string());
            look_up_lyrics(&self.lyrics, song, move || crate::net::retry("lyrics", || yt.lyrics_page(&vid)));
        }
        v["lyricsNow"] = json!(lyrics_now(kept, self.lyrics.lock().unwrap().now(song), song, crate::net::up()));
        // r46 (owner: downloads for offline listening, offline.rs): the downloads' list version
        // (offline.json), how many and how large, and what downloads now
        let off = crate::offline::store();
        let (n, mb, _) = off.stats();
        v["offlineV"] = json!(off.version());
        v["offlineN"] = json!(n);
        v["offlineMb"] = json!(mb);
        v["dl"] = json!(off.progress());
        // the song playing: downloaded ("done"), waiting ("wait"), neither (""), or not YouTube's ("-")
        v["dlNow"] = json!(if song.is_empty() { "-" } else { off.state_of(song) });
        v["dlnaName"] = json!(crate::NAME);
        v["net"] = json!(own_ip_up());
        // r43: bumped on each change of network netplayd handled (net.rs), and this run of netplayd
        // (a page made by an earlier run asks for its pages again: their ids are gone)
        v["netEpoch"] = json!(crate::net::epoch());
        v["run"] = json!(run_id());
        // YouTube sign-in: signed in, as whom (once confirmed), whether YouTube's current player
        // still needs preparing, and the sign-in screen's address, code and progress
        let signed = self.yt.signed_in();
        v["signedIn"] = json!(signed);
        v["account"] = json!(self.yt.account.lock().unwrap().clone());
        v["needPrepare"] = json!(need_prepare(&self.yt));
        v["signInValid"] = json!(self.yt.sign_in_valid());     // r45
        v["signInRefused"] = json!(self.yt.signed_in() && self.yt.refused.load(Ordering::SeqCst));
        v["pair"] = match self.pair.lock().unwrap().as_ref() {
            Some(p) => json!({ "active": p.active(), "url": p.url.lock().unwrap().clone(), "code": p.code, "step": p.step.lock().unwrap().clone(), "status": p.status.lock().unwrap().clone() }),
            None => json!({ "active": false, "url": "", "code": "", "step": if self.pair_err.lock().unwrap().is_empty() { "" } else { "error" }, "status": self.pair_err.lock().unwrap().clone() }),
        };
        v.to_string()
    }
}

/// r42: page-N.json files older than `age`: the QML reads a page within 30 s of asking for it (and
/// keeps what it read), so they are only taking RAM by then (/tmp/patchman-net is tmpfs)
fn prune_pages(dir: &Path, age: Duration) {
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let n = e.file_name();
        let n = n.to_string_lossy();
        if !(n.starts_with("page-") && n.ends_with(".json")) {
            continue;
        }
        let old = e.metadata().and_then(|m| m.modified()).ok().and_then(|t| t.elapsed().ok()).map_or(false, |a| a >= age);
        if old {
            let _ = std::fs::remove_file(e.path());
        }
    }
}

/// r43: this run of netplayd (its start and its process), for state.json's "run"
fn run_id() -> &'static str {
    static RUN: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    RUN.get_or_init(|| format!("{}-{}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0), std::process::id()))
}

fn own_ip_up() -> bool {
    std::net::UdpSocket::bind("0.0.0.0:0")
        .and_then(|s| { s.connect("8.8.8.8:53")?; s.local_addr() })
        .map(|a| !a.ip().is_loopback() && !a.ip().is_unspecified())
        .unwrap_or(false)
}

pub fn run() {
    let ui = Path::new(ui_dir());
    let _ = std::fs::create_dir_all(ui.join("art"));
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(ui, std::fs::Permissions::from_mode(0o775));
    }
    // one daemon per boot
    let lock = CString::new(format!("{}/netplayd.lock", ui_dir())).unwrap();
    let fd = unsafe { libc::open(lock.as_ptr(), libc::O_RDWR | libc::O_CREAT | libc::O_CLOEXEC, 0o600) };
    if fd < 0 || unsafe { libc::flock(fd, libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return;
    }
    // netplayd keeps the player's priority (0): on this kernel the low-memory killer's first level
    // (free and cached memory under 48 MB) takes every process at oom_score_adj 15 or more, as
    // it took netplayd at 300 along with its solver (2026-11-29). Only the solver asks to go first
    // (r41: a song's solve at oom_score_adj 8, see jsc::run_qjs, so that it is not taken at 48 MB).
    // Solver scripts a killed solver left behind:
    for e in std::fs::read_dir(std::env::temp_dir()).into_iter().flatten().flatten() {
        if e.file_name().to_string_lossy().starts_with("netplay-jsc-") {
            let _ = std::fs::remove_file(e.path());
        }
    }
    let yt = Arc::new(yt::Client::new());
    let (tx, rx) = std::sync::mpsc::channel();
    let conf = conf_read();
    // r42: the queue's songs kept on the Walkman's storage (cache.rs), always, as far as the storage
    // has room (owner: no switch; netplay.conf cache_mb=N sets the size, 512 MB by default), emptied
    // at each start; and the next songs fetched ahead. A cache=off saved by the first r42 builds' Up
    // next switch is dropped.
    let cache = Arc::new(crate::cache::AudioCache::from_env());
    if conf.contains_key("cache") {
        let mut c = conf.clone();
        c.remove("cache");
        conf_write(&c);
    }
    if let Some(mb) = conf.get("cache_mb").and_then(|m| m.parse::<u64>().ok()) {
        cache.set_cap_mb(mb);
    }
    cache.start();
    // r43: the network watched: a change ends what waits on the old network (net.rs)
    crate::net::spawn();
    let sh = player::spawn_with(yt.clone(), rx, tx.clone(), cache);
    crate::cache::spawn_prefetch(yt.clone(), sh.clone());
    // r46: the downloads (offline.rs), and their list for the QML
    crate::offline::store().set_list_path(Path::new(ui_dir()).join("offline.json"));
    crate::offline::spawn(yt.clone(), sh.clone());
    // r45: the sign-in renewed as a browser renews it (renew.rs)
    crate::renew::spawn(yt.clone());
    let dl = dlna::spawn(tx.clone(), sh.clone(), crate::NAME, conf.get("dlna").map(String::as_str) != Some("off"));
    let art = Arc::new(Art { agent: art_agent() });
    // Signed in with a prepared player not yet compiled (for instance after an update): compile it
    // in the background once the Walkman has settled and memory allows, so that the first song
    // does not have to (the compile peaks at ~42 MB; right after start-up it was stopped for memory)
    {
        let yt = yt.clone();
        std::thread::Builder::new().name("precompile".into()).spawn(move || {
            std::thread::sleep(Duration::from_secs(120));
            for _ in 0..30 {
                let Some(id) = jsc::latest_prepared() else { return };
                if jsc::compiled_path(&id).exists() {
                    return;
                }
                if yt.signed_in() && jsc::spare_kib().map_or(false, |k| k >= jsc::BACKGROUND_COMPILE_SPARE_KIB) {
                    match jsc::compile(&id) {
                        Ok(()) => { log(&format!("player {id} compiled")); return; }
                        Err(e) => log(&format!("background compile: {e}")),
                    }
                }
                std::thread::sleep(Duration::from_secs(120));
            }
        }).ok();
    }
    let d = Daemon { tx, sh, yt, art, dlna: dl, pages: Arc::new(Mutex::new(HashMap::new())), now_art: Arc::new(Mutex::new((String::new(), String::new()))), pair: Mutex::new(None), pair_err: Mutex::new(String::new()), lib: Arc::new(library::Library::load()), seek_to: Mutex::new(None), lyrics: Default::default() };
    if conf.get("autoplay").map(String::as_str) == Some("off") {
        d.sh.autoplay.store(false, Ordering::SeqCst);
    }
    // r39: the level meter as it was left; its levels go next to the state
    crate::output::set_level_file(format!("{}/level", ui_dir()));
    if conf.get("meter").map(String::as_str) == Some("on") {
        crate::output::METER.store(true, Ordering::SeqCst);
    }
    // r41: the display as it was left (before r41 only meter=)
    let shown = conf.get("display").cloned().unwrap_or_else(|| if conf.get("meter").map(String::as_str) == Some("on") { "meter".into() } else { "cover".into() });
    crate::output::METER.store(crate::spectrum::set_display(&shown) == "meter", Ordering::SeqCst);
    // r36: YouTube's language as the QML last set it
    if let Some(l) = conf.get("lang").filter(|l| matches!(l.as_str(), "ja" | "zh-TW" | "en")) {
        *d.yt.hl.lock().unwrap() = l.clone();
    }
    // r33: shuffle and repeat as they were left
    if conf.get("shuffle").map(String::as_str) == Some("on") {
        d.sh.state.lock().unwrap().shuffle = true;
    }
    let repeat: u8 = match conf.get("repeat").map(String::as_str) { Some("one") => 1, Some("all") => 2, _ => 0 };
    d.sh.repeat.store(repeat, Ordering::SeqCst);
    d.sh.state.lock().unwrap().repeat = repeat;
    // r26: Sony's sound service for the output (sstrack), unless netplay.conf says sound_service=off
    if conf.get("sound_service").map(String::as_str) == Some("off") {
        crate::output::SOUND_SERVICE.store(false, Ordering::SeqCst);
    }
    log("start");
    // r41: Sony's app already in USB DAC mode or the Bluetooth receiver (netplayd started after the
    // hook told it, or again): the function's owner from the start
    match crate::output::app_func() {
        Some(USB_DAC_MODE) => { d.sh.state.lock().unwrap().own("usbdac"); log("Sony's USB DAC mode is on"); }
        Some(BT_RECEIVER_MODE) => { d.sh.state.lock().unwrap().own("btrx"); log("Sony's Bluetooth receiver is on"); }
        _ => {}
    }
    // inotify on the UI directory: commands arrive as closed or renamed files
    let dir = CString::new(ui_dir()).unwrap();
    #[cfg(target_os = "linux")]
    let ino = unsafe {
        let fd = libc::inotify_init1(libc::IN_CLOEXEC | libc::IN_NONBLOCK);
        if fd >= 0 {
            libc::inotify_add_watch(fd, dir.as_ptr(), libc::IN_CLOSE_WRITE | libc::IN_MOVED_TO);
        }
        fd
    };
    #[cfg(not(target_os = "linux"))]
    let ino = { let _ = &dir; -1 }; // a computer test run: poll() just waits
    let mut last = d.state_json();
    write_atomic(&ui.join("state.json"), last.as_bytes());
    let mut last_write = Instant::now();
    let mut recorded_seq = 0u64;
    // r42: page files the QML has read go after a while (/tmp is RAM; every page opened left one)
    prune_pages(ui, Duration::from_secs(300));
    let mut pruned = Instant::now();
    // (r27's awake-while-a-computer-is-connected moved out of netplayd: it is a system function,
    // held now from inside Sony's USB daemon, native/usbawake.cpp.)
    // r28: the side buttons are the network player's while something plays or is paused here
    // (Patchman's hook in Sony's app holds them back from Sony's player); checked against what the
    // hook reports, so a restarted app gets told again. r41: and while this player is the owner
    // (State::keys_net); what was told last and when (keys_due)
    let mut keys_told: Option<(bool, Instant)> = None;
    let mut net_seen = crate::net::epoch();
    loop {
        let mut p = libc::pollfd { fd: ino, events: libc::POLLIN, revents: 0 };
        let playing = matches!(d.sh.state.lock().unwrap().st.as_str(), "playing" | "paused" | "loading");
        // r33: while something plays, is paused or loads, a state change shows within 0.2 s
        let wait = if playing { 200 } else { 3000 };
        unsafe { libc::poll(&mut p, 1, wait) };
        if p.revents & libc::POLLIN != 0 {
            let mut buf = [0u8; 4096];
            while unsafe { libc::read(ino, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) } > 0 {}
        }
        if pruned.elapsed() >= Duration::from_secs(60) {
            pruned = Instant::now();
            prune_pages(ui, Duration::from_secs(300));
        }
        // r43: the network changed: the sign-in page's address as it is now
        if crate::net::epoch() != net_seen {
            net_seen = crate::net::epoch();
            if let Some(p) = d.pair.lock().unwrap().as_ref().filter(|p| p.active()) {
                p.readdress();
            }
        }
        // commands, oldest first
        let mut cmds: Vec<(std::time::SystemTime, PathBuf)> = std::fs::read_dir(ui)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| {
                let n = e.file_name();
                let n = n.to_string_lossy();
                n.len() == 5 && (n.starts_with("cmd.") || n.starts_with("app-") || n.starts_with("lrc.")) && n.as_bytes()[4].is_ascii_digit()
            })
            .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
            .collect();
        cmds.sort();
        for (when, path) in cmds {
            let text = std::fs::read_to_string(&path).unwrap_or_default();
            // a command ends with a newline; one caught half-written is left for the next round
            // (for up to 2 s; after that it is dropped as broken)
            let young = when.elapsed().map(|d| d < Duration::from_secs(2)).unwrap_or(false);
            if !text.ends_with('\n') && young {
                continue;
            }
            let _ = std::fs::remove_file(&path);
            if text.len() < 4096 {
                // r41: while Sony's USB DAC mode or Bluetooth receiver has the output, the hook's side
                // buttons start nothing here
                let from_app = path.file_name().map_or(false, |n| n.to_string_lossy().starts_with("app-"));
                let (refused, owner) = { let st = d.sh.state.lock().unwrap(); (from_app && app_refused(&text, &st), st.owner.clone()) };
                if refused {
                    log(&format!("command {} refused: Sony's {} has the output", text.trim(),
                                 if owner == "btrx" { "Bluetooth receiver" } else { "USB DAC mode" }));
                } else {
                    d.handle(&text);
                }
            }
        }
        {
            let want = d.sh.state.lock().unwrap().keys_net();
            if let Some(has) = crate::output::app_keys() {
                if keys_due(want, has, keys_told) {
                    keys_told = Some((want, Instant::now()));
                    if crate::output::app_send(if want { "keys net" } else { "keys sony" }) {
                        log(if want { "side buttons: network player" } else { "side buttons: Sony's player" });
                    }
                }
            }
        }
        // a YouTube song started playing: Recently played (library.rs)
        {
            let (st, seq, src, idx) = { let s = d.sh.state.lock().unwrap(); (s.st.clone(), s.seq, s.src.clone(), s.idx) };
            if st == "playing" && src == "yt" && seq != recorded_seq {
                recorded_seq = seq;
                let q = d.sh.queue.lock().unwrap().get(idx).cloned();
                if let Some(q) = q.filter(|q| !q.v.is_empty()) {
                    d.lib.played(item_of(&q));
                }
            }
        }
        // the state, when it changed (at most once a second while only the position moves)
        let s = d.state_json();
        let pos_only = {
            // everything but the position's value (r33: fields after it — the queue index, the
            // output, shuffle, repeat — count as changes too)
            let strip = |x: &str| match x.find("\"pos\":") {
                Some(i) => {
                    let rest = &x[i + 6..];
                    let end = rest.find(|c: char| c == ',' || c == '}').unwrap_or(rest.len());
                    format!("{}{}", &x[..i], &rest[end..])
                }
                None => x.to_string(),
            };
            strip(&s) == strip(&last)
        };
        if s != last && (!pos_only || last_write.elapsed() >= Duration::from_millis(900)) {
            write_atomic(&ui.join("state.json"), s.as_bytes());
            last = s;
            last_write = Instant::now();
        }
    }
}

/// r41: who has the side buttons (State::keys_net) is told to the hook as soon as the owner changes,
/// and repeated at most every 2 s while the hook says otherwise; while Sony's USB DAC mode has the
/// output the hook's buttons start nothing here, the page's commands still do
#[cfg(test)]
mod side_button_tests {
    use super::*;

    #[test]
    fn told_at_once_on_a_change() {
        let now = Instant::now();
        let long_ago = now - Duration::from_secs(10);
        assert!(keys_due(false, true, None), "first time");
        assert!(!keys_due(true, true, None), "the hook says the same");
        // `keys net` told a moment ago, then Sony's player takes over (sony, yield, the hook's away)
        assert!(keys_due(false, true, Some((true, now))), "a change: at once (it waited 2 s before)");
        // the same again while the hook has not taken it: after 2 s
        assert!(!keys_due(false, true, Some((false, now))));
        assert!(keys_due(false, true, Some((false, long_ago))));
        // the owner's state through serve's round: sony with a song paused here gives `keys sony`
        let mut s = player::State::initial();
        s.playing();
        assert!(keys_due(s.keys_net(), false, Some((false, long_ago))), "keys net once it plays");
        s.st = "paused".into();
        s.own("sony");
        assert!(keys_due(s.keys_net(), true, Some((true, now))), "keys sony at once after `sony`");
        s.own("usbdac");
        assert!(!s.keys_net());
    }

    #[test]
    fn usb_dac_refuses_the_hooks_starts() {
        let mut s = player::State::initial();
        s.st = "paused".into();
        s.own("usbdac");
        for c in ["toggle\n", "next\n", "prev\n", "resume\n"] {
            assert!(app_refused(c, &s), "{c:?}");
        }
        for c in ["seekby 5\n", "yield\n", "usbdac-end\n", "away\n", "pause\n"] {
            assert!(!app_refused(c, &s), "{c:?}");
        }
        s.function_ended("usbdac");
        assert!(!app_refused("toggle\n", &s), "Sony's turn: the hook only sends them when the buttons are the network player's");
        s.own("net");
        assert!(!app_refused("toggle\n", &s));
        // the Bluetooth receiver, the same way
        s.st = "paused".into();
        s.own("btrx");
        for c in ["toggle\n", "next\n", "prev\n", "resume\n"] {
            assert!(app_refused(c, &s), "btrx {c:?}");
        }
        assert!(!app_refused("btrx-end\n", &s) && !app_refused("seekby -5\n", &s));
        assert!(keys_due(s.keys_net(), true, Some((true, Instant::now()))), "keys sony at once for the receiver");
        s.function_ended("btrx");
        assert!(!app_refused("toggle\n", &s));
    }
}

/// r41: songs started from an artist page's card (Albums, Singles & EPs) or its Show all list, on
/// the album, single or EP page it opens, name the artist (r40 named "單曲"), in each of Sony's
/// languages: YouTube Music's signed-out answers (2026-11-30, trimmed, testdata/) for Ado's artist
/// page, its singles discography and the album Zanmu and the single "Love me forever!", and
/// NewJeans' artist page and EP "Get Up".
#[cfg(test)]
mod album_artist_tests {
    use super::*;

    fn page(name: &str) -> yt::Page {
        let path = format!("{}/testdata/{name}", env!("CARGO_MANIFEST_DIR"));
        yt::page_from(&serde_json::from_str(&std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path}: {e}"))).unwrap())
    }

    fn card<'a>(p: &'a yt::Page, b: &str) -> &'a yt::Item {
        p.sections.iter().flat_map(|s| s.items.iter()).find(|i| i.b == b).unwrap_or_else(|| panic!("no card {b}"))
    }

    #[test]
    fn songs_from_cards_name_the_artist() {
        // (artist or discography page, its card, the kind, the page it opens, the artist, its title per language)
        let cases = [
            ("artist-ado", "MPREb_5QgVEXrDpOw", "album", "album-ado-zanmu", "Ado", ["Zanmu", "Zanmu", "残夢"]),
            ("discography-ado-singles", "MPREb_Z9Tjqe02xSq", "single", "album-ado-love-me-forever", "Ado",
             ["Love me forever!", "Love me forever!", "Love me forever!"]),
            ("artist-newjeans", "MPREb_HX4JPKKRWzI", "ep", "album-newjeans-get-up", "NewJeans",
             ["NewJeans 2nd EP 'Get Up'", "NewJeans 2nd EP 'Get Up'", "NewJeans 2nd EP 'Get Up'"]),
        ];
        for (n, lang) in ["en", "zh-TW", "ja"].iter().enumerate() {
            for (from, b, kind, album, artist, titles) in &cases {
                let shelf = page(&format!("{from}-{lang}.json"));
                let c = card(&shelf, b);
                // an album card says only its year; singles and EPs their kind and year
                if *kind != "album" {
                    assert_eq!(c.k, *kind, "{from} {lang}: {}", c.s);
                }
                assert_eq!(player::split_byline(&c.s), (String::new(), String::new()), "{from} {lang}: {}", c.s);
                let p = page(&format!("{album}-{lang}.json"));
                assert_eq!(p.artist, *artist, "{album} {lang}");
                assert_eq!(p.title, titles[n], "{album} {lang}");
                let tracks = p.sections.iter().find(|s| s.items.iter().any(|i| !i.v.is_empty())).expect("tracks");
                // what `play PAGE SECTION ITEM` queues, and Play next / Add to queue (row_tracks)
                let queued = page_songs(&p, tracks.items.iter(), true, "");
                let fetched = page_songs(&p, p.sections.iter().flat_map(|s| s.items.iter()), true, &c.th);
                assert!(!queued.is_empty());
                for q in queued.iter().chain(fetched.iter()) {
                    assert_eq!((q.a.as_str(), q.al.as_str()), (*artist, titles[n]), "{album} {lang}: {}", q.t);
                    assert!(yt::kind_word(&q.a).is_none() && !yt::is_year(&q.a));
                    assert!(!q.art.is_empty());
                }
            }
        }
    }

    #[test]
    fn kinds_and_years() {
        for (w, k) in [("Single", "single"), ("單曲", "single"), ("シングル", "single"), ("EP", "ep"), ("迷你專輯", "ep"),
                       ("Album", "album"), ("專輯", "album"), ("アルバム", "album"), ("专辑", "album"), ("单曲", "single"),
                       ("싱글", "single"), ("앨범", "album"), ("播放清單", "playlist"), ("プレイリスト", "playlist")] {
            assert_eq!(yt::kind_word(w), Some(k), "{w}");
        }
        assert_eq!(yt::kind_word("Ado"), None);
        for y in ["2026", "2026年", "1999", "2024년"] {
            assert!(yt::is_year(y), "{y}");
        }
        for n in ["1989s", "12", "3000", "Ado", "20260"] {
            assert!(!yt::is_year(n), "{n}");
        }
    }
}

/// r42: Home at once from the kept one, then the fresh Home once its first screen has its artwork,
/// then with all of it: each version names the file the next one goes to (`follow`), and each is
/// kept for playing its rows
#[cfg(test)]
mod home_tests {
    use super::*;

    /// this test run's own UI folder (NETPLAY_UI), with its art/ folder
    fn test_ui() -> &'static str {
        if std::env::var_os("NETPLAY_UI").is_none() {
            std::env::set_var("NETPLAY_UI", std::env::temp_dir().join(format!("netplay-ui-{}", std::process::id())));
        }
        let _ = std::fs::create_dir_all(Path::new(ui_dir()).join("art"));
        ui_dir()
    }

    fn read(id: &str) -> Value {
        serde_json::from_str(&std::fs::read_to_string(Path::new(ui_dir()).join(format!("page-{id}.json"))).unwrap()).unwrap()
    }

    fn home(rows: usize) -> yt::Page {
        let items = (0..rows).map(|i| yt::Item { k: "song".into(), t: format!("Song {i}"), s: "Artist".into(),
                                                  th: format!("https://lh3.example/art{i}=w60-h60"), v: format!("vid{i}"), ..Default::default() }).collect();
        yt::Page { title: "Home".into(), sections: vec![yt::Section { title: "Quick picks".into(), items, more: String::new() }], ..Default::default() }
    }

    /// the artwork file for row `i` of `home`, as if fetched before
    fn have_art(i: usize) {
        let u = yt::art_url(&format!("https://lh3.example/art{i}=w60-h60"), 120);
        std::fs::write(Path::new(ui_dir()).join("art").join(format!("{}.jpg", hash(&u))), [0u8; 64]).unwrap();
    }

    #[test]
    fn kept_home_at_once_then_the_first_screen_then_all() {
        let _one = homecache::test_file();
        test_ui();
        let (lib, pages) = (library::Library::load(), Mutex::new(HashMap::new()));
        let key = homecache::key("en", "");
        // nothing kept: nothing at once
        assert!(kept_home(&key, "p1x1", &lib, &pages).is_none());
        // the first screen's artwork here, a row's further down not yet: the page is written now,
        // following on to the next file
        let page = home(12);
        for i in 0..homecache::FIRST_ROWS {
            have_art(i);
        }
        let art = Arc::new(Art { agent: art_agent() });
        let next = home_first_screen(&art, &page, &lib, &pages, "p1x1").expect("written early");
        assert_eq!(next, "p1x1n");
        let v = read("p1x1");
        assert_eq!(v["follow"], "p1x1n");
        assert_eq!(v["kind"], "home");
        assert!(v["sections"][0]["items"][0]["art"].as_str().unwrap().starts_with("file://"));
        assert_eq!(v["sections"][0]["items"][11]["art"], "");
        assert!(pages.lock().unwrap().contains_key("p1x1"), "its rows play");
        // the last version (all the artwork): kept for the next first open
        for i in 0..12 {
            have_art(i);
        }
        assert!(home_first_screen(&art, &page, &lib, &pages, "p2x2").is_none(), "all here: written once");
        let local = fetch_page_art(&art, &mut page.clone(), Duration::from_secs(1));
        assert_eq!(local.len(), 12);
        let v = publish_page(page, &local, &lib, &pages, "p1x1n", "home", "", None);
        assert!(v.get("follow").is_none());
        homecache::save(&key, &v);
        // the next Home request: the kept Home at once, marked as such, its rows playable, the fresh
        // one to follow
        let next = kept_home(&key, "p3x3", &lib, &pages).expect("kept");
        assert_eq!(next, "p3x3n");
        let v = read("p3x3");
        assert_eq!((v["id"].as_str(), v["follow"].as_str(), v["cached"].as_bool()), (Some("p3x3"), Some("p3x3n"), Some(true)));
        assert!(v.get("key").is_none());
        assert_eq!(v["sections"][0]["items"].as_array().unwrap().len(), 12);
        assert_eq!(pages.lock().unwrap().get("p3x3").map(|p| p.1.sections[0].items[3].v.clone()), Some("vid3".into()));
        // another language: not that Home
        assert!(kept_home(&homecache::key("ja", ""), "p4x4", &lib, &pages).is_none());
        homecache::forget();
        let _ = std::fs::remove_dir_all(ui_dir());
    }

    /// What the first Home costs, from a computer, against YouTube Music itself (network; signed
    /// out; by hand, one process per run so that nothing is warm):
    ///   NETPLAY_ART=r41 cargo test --release --offline --locked -- --ignored --nocapture first_home_timing
    ///   NETPLAY_ART=r42 cargo test --release --offline --locked -- --ignored --nocapture first_home_timing
    /// r41: every row's artwork with the client's agent (one idle connection per host), then the page;
    /// r42: the first screen's artwork with art_agent(), the page, then the rest; pooled: r41's way
    /// with art_agent().
    #[test]
    #[ignore]
    fn first_home_timing() {
        let ui = test_ui();
        let _ = std::fs::remove_dir_all(Path::new(ui).join("art"));
        let _ = std::fs::create_dir_all(Path::new(ui).join("art"));
        let yt = yt::Client::new();
        let t = Instant::now();
        let page = yt.home().expect("YouTube Music's Home");
        let fetched = t.elapsed().as_millis();
        let rows: usize = page.sections.iter().map(|s| s.items.len()).sum();
        let urls = page_art(&page);
        let t = Instant::now();
        let _ = serde_json::to_string(&page).unwrap();
        let json_us = t.elapsed().as_micros();
        let mode = std::env::var("NETPLAY_ART").unwrap_or_default();
        println!("TIMING home: {} sections, {rows} rows, {} artwork; fetched and read in {fetched} ms; page JSON in {json_us} us",
                 page.sections.len(), urls.len());
        let t = Instant::now();
        if mode == "r41" || mode == "pooled" {
            // (pooled: r41's one batch with art_agent(): the agent's part alone)
            let art = Arc::new(Art { agent: if mode == "r41" { yt.agent().clone() } else { art_agent() } });
            let got = fetch_art(&art, urls.clone(), Duration::from_secs(6));
            println!("TIMING {mode} artwork: {} of {} in {} ms (the page waited for this)", got.len(), urls.len(), t.elapsed().as_millis());
        } else {
            let art = Arc::new(Art { agent: art_agent() });
            let first = homecache::first_art(&page, homecache::FIRST_ROWS);
            let got = fetch_art(&art, first.clone(), Duration::from_secs(3));
            println!("TIMING r42 first screen: {} of {} in {} ms (the page is written then)", got.len(), first.len(), t.elapsed().as_millis());
            let got = fetch_art(&art, urls.clone(), Duration::from_secs(6));
            println!("TIMING r42 all artwork: {} of {} in {} ms", got.len(), urls.len(), t.elapsed().as_millis());
        }
        let bytes: u64 = std::fs::read_dir(Path::new(ui).join("art")).into_iter().flatten().flatten()
            .filter_map(|e| e.metadata().ok()).map(|m| m.len()).sum();
        println!("TIMING artwork files: {} KiB", bytes / 1024);
    }
}

/// r45 (owner: lyrics on Now Playing): lyrics.json for each ask, with made-up lyrics in place of
/// YouTube's (the fetch is the test's): none at once with no YouTube song, "loading" and then the
/// answer, the kept answer at once when opened again, an error said and not kept, and a song
/// change while they load: the newest ask's song wins
#[cfg(test)]
mod lyrics_tests {
    use super::*;
    use std::sync::mpsc::channel;

    fn dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("netplay-lyrics-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn read(d: &Path) -> Value {
        serde_json::from_str(&std::fs::read_to_string(d.join("lyrics.json")).unwrap()).unwrap()
    }

    fn words(t: &str) -> yt::Lyrics {
        yt::Lyrics { text: t.into(), source: "Source: Fixture".into(), lines: vec![] }
    }

    fn ask<F>(d: &Path, k: &Arc<Mutex<LyricsKept>>, id: &str, v: &str, hl: &str, f: F) -> Option<std::thread::JoinHandle<()>>
    where
        F: FnOnce(&dyn Fn() -> bool) -> Result<Option<yt::Lyrics>, String> + Send + 'static,
    {
        ask_lyrics(d.to_path_buf(), k.clone(), id.into(), v.into(), hl.into(), f)
    }

    #[test]
    fn answered_kept_and_asked_again_only_when_needed() {
        let d = dir("kept");
        let k = Arc::new(Mutex::new(LyricsKept::default()));
        // no YouTube song playing (DLNA, nothing queued): none at once, YouTube not asked
        assert!(ask(&d, &k, "l1", "", "en", |_| panic!("asked YouTube")).is_none());
        assert_eq!(read(&d), json!({ "id": "l1", "v": "", "st": "none" }));
        // a song: "loading" at once, then its lyrics
        let (go, wait) = channel::<()>();
        let h = ask(&d, &k, "l2", "vidA", "en", move |_| { wait.recv().unwrap(); Ok(Some(words("Line one\n\nLine two"))) }).unwrap();
        assert_eq!(read(&d), json!({ "id": "l2", "v": "vidA", "st": "loading" }));
        // opened again while they load: the same fetch answers it (YouTube asked once)
        assert!(ask(&d, &k, "l3", "vidA", "en", |_| panic!("asked twice")).is_none());
        assert_eq!(read(&d)["st"], "loading");
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(read(&d), json!({ "id": "l3", "v": "vidA", "st": "ok", "text": "Line one\n\nLine two", "source": "Source: Fixture" }));
        // opened again: the kept answer at once
        assert!(ask(&d, &k, "l4", "vidA", "en", |_| panic!("asked again")).is_none());
        assert_eq!((read(&d)["id"].as_str(), read(&d)["text"].as_str()), (Some("l4"), Some("Line one\n\nLine two")));
        // in another language (the source line is YouTube's text): asked again; none kept too
        ask(&d, &k, "l5", "vidA", "ja", |_| Ok(None)).unwrap().join().unwrap();
        assert_eq!(read(&d), json!({ "id": "l5", "v": "vidA", "st": "none" }));
        assert!(ask(&d, &k, "l6", "vidA", "ja", |_| panic!("asked again")).is_none());
        assert_eq!(read(&d), json!({ "id": "l6", "v": "vidA", "st": "none" }));
        // a network error: said, not kept (the next ask tries again)
        ask(&d, &k, "l7", "vidB", "en", |_| Err("next: network".into())).unwrap().join().unwrap();
        assert_eq!(read(&d), json!({ "id": "l7", "v": "vidB", "st": "error" }));
        ask(&d, &k, "l8", "vidB", "en", |_| Ok(Some(words("B")))).expect("asked again").join().unwrap();
        assert_eq!(read(&d)["text"], "B");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn a_song_change_while_they_load() {
        let d = dir("change");
        let k = Arc::new(Mutex::new(LyricsKept::default()));
        // song A's lyrics are slow (its first request takes long); the song changes to B
        let (go, wait) = channel::<()>();
        let (seen_tx, seen) = channel::<bool>();
        let a = ask(&d, &k, "la", "vidA", "en", move |newest| {
            wait.recv().unwrap();
            let still = newest();
            seen_tx.send(still).unwrap();
            if !still { return Err("another song asked for".into()); }   // (as serve's: no second request)
            Ok(Some(words("A")))
        }).unwrap();
        let b = ask(&d, &k, "lb", "vidB", "en", |_| Ok(Some(words("B")))).unwrap();
        b.join().unwrap();
        assert_eq!(read(&d), json!({ "id": "lb", "v": "vidB", "st": "ok", "text": "B", "source": "Source: Fixture" }));
        go.send(()).unwrap();
        a.join().unwrap();
        assert!(!seen.recv().unwrap(), "A learnt that B was asked for");
        assert_eq!(read(&d)["text"], "B", "A's answer did not go over B's");
        // A was not kept: asked again when A plays again; an older answer that comes after a newer
        // ask is not written or kept either
        let (go, wait) = channel::<()>();
        let a = ask(&d, &k, "la2", "vidA", "en", move |_| { wait.recv().unwrap(); Ok(Some(words("A"))) }).expect("A asked again");
        assert!(ask(&d, &k, "lb2", "vidB", "en", |_| panic!("B is kept")).is_none());
        go.send(()).unwrap();
        a.join().unwrap();
        assert_eq!(read(&d)["id"], "lb2");
        assert_eq!(read(&d)["text"], "B");
        assert_eq!(k.lock().unwrap().last.as_ref().map(|l| l.0.clone()), Some("vidB".into()));
        assert!(k.lock().unwrap().fetching.is_none());
        let _ = std::fs::remove_dir_all(&d);
    }
    /// r45 (owner: "Try to implement time-synced lyrics"): timed lyrics as [[ms, "words"], …] next
    /// to the same words as text, kept with them; untimed ones have no "lines"
    #[test]
    fn timed_lines_in_lyrics_json() {
        let d = dir("timed");
        let k = Arc::new(Mutex::new(LyricsKept::default()));
        let timed = yt::Lyrics { text: "♪\nPaper lanterns\n".into(), source: "Source: Fixture".into(),
                                 lines: vec![(0, "♪".into()), (11200, "Paper lanterns".into()), (14650, "".into())] };
        ask(&d, &k, "t1", "vidT", "en", move |_| Ok(Some(timed))).unwrap().join().unwrap();
        assert_eq!(read(&d), json!({ "id": "t1", "v": "vidT", "st": "ok", "text": "♪\nPaper lanterns\n", "source": "Source: Fixture",
                                     "lines": [[0, "♪"], [11200, "Paper lanterns"], [14650, ""]] }));
        assert!(ask(&d, &k, "t2", "vidT", "en", |_| panic!("asked again")).is_none());
        assert_eq!(read(&d)["lines"][1], json!([11200, "Paper lanterns"]));
        ask(&d, &k, "t3", "vidU", "en", |_| Ok(Some(words("Untimed")))).unwrap().join().unwrap();
        assert!(read(&d).get("lines").is_none());
        let _ = std::fs::remove_dir_all(&d);
    }

    /// r47: Lyrics' availability: as kept with a download, else as looked up; without the network,
    /// only lyrics already here
    /// r50: Look up lyrics for Sony's song: without the song's file (not in the library, another
    /// song's title there, the file not there) or without the network, nothing is asked of YouTube
    /// the lyrics mark: timed lyrics beside the library's file of the song, by its id (with Sony's top
    /// bits too); none for a song not there, without a file, or with an LRC that is not timed
    #[test]
    fn lyrics_mark_for_a_library_song() {
        let dir = std::env::temp_dir().join(format!("netplay-lyricsmark-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let folder = dir.join("contents/MUSIC/Artist B");
        std::fs::create_dir_all(&folder).unwrap();
        // the made-up library of mtpdb.rs's tests: song 1002 is internal/MUSIC/Artist B/02 Song B.mp3
        let db = Path::new(env!("CARGO_MANIFEST_DIR")).join("testdata/mtpdb-test.db");
        let internal = dir.join("contents").display().to_string();
        let at = [("internal", internal.as_str())];
        assert!(!lyrics_mark(1002, &db, &at));                              // no file
        std::fs::write(folder.join("02 Song B.mp3"), b"ID3").unwrap();
        assert!(!lyrics_mark(1002, &db, &at));                              // no LRC
        std::fs::write(folder.join("02 Song B.lrc"), "[ti:Song B]\nwords\n").unwrap();
        assert!(!lyrics_mark(1002, &db, &at));                              // not timed
        std::fs::write(folder.join("02 Song B.lrc"), "[ti:Song B]\n[00:01.00]words\n").unwrap();
        assert!(lyrics_mark(1002, &db, &at));
        assert!(lyrics_mark(0x1000_0000 | 1002, &db, &at));                 // the screen's entry_id
        assert!(!lyrics_mark(4321, &db, &at) && !lyrics_mark(0, &db, &at));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn sony_lyrics_without_the_file_or_the_network() {
        let dir = std::env::temp_dir().join(format!("netplay-sonylyrics-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let folder = dir.join("contents/MUSIC/Artist B");
        std::fs::create_dir_all(&folder).unwrap();
        // the made-up library of mtpdb.rs's tests: song 1002 is internal/MUSIC/Artist B/02 Song B.mp3
        let db = Path::new(env!("CARGO_MANIFEST_DIR")).join("testdata/mtpdb-test.db");
        let internal = dir.join("contents").display().to_string();
        let at = [("internal", internal.as_str())];
        let ask = |title: &str, entry: &str| crate::sonylrc::Ask::from_lines(&["q1", title, "Artist", "Album", "228000", entry]).unwrap();
        let yt = yt::Client::new();
        let nofile = json!({ "id": "q1", "st": "nofile" });
        assert_eq!(sony_lyrics(&ask("Song B", "1002"), &yt, &db, &at, true), nofile);   // the file not there
        std::fs::write(folder.join("02 Song B.mp3"), b"ID3").unwrap();
        assert_eq!(sony_lyrics(&ask("Song B", ""), &yt, &db, &at, true), nofile);       // no id
        assert_eq!(sony_lyrics(&ask("Song B", "4321"), &yt, &db, &at, true), nofile);   // not in the library
        assert_eq!(sony_lyrics(&ask("Song A", "1002"), &yt, &db, &at, true), nofile);   // another song
        assert_eq!(sony_lyrics(&ask("Song B", "1002"), &yt, &db, &at, false), json!({ "id": "q1", "st": "offline" }));
        assert_eq!(sony_lyrics(&ask("Song B", "268436458"), &yt, &db, &at, false), json!({ "id": "q1", "st": "offline" }));   // 0x10000000 | 1002
        assert!(!folder.join("02 Song B.lrc").exists());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn lyrics_now_from_downloads_and_without_the_network() {
        // kept with a download: as kept, online or not
        assert_eq!(lyrics_now("yes", "", "vidA", false), "yes");
        assert_eq!(lyrics_now("no", "yes", "vidA", true), "no");
        // looked up while it plays
        assert_eq!(lyrics_now("", "yes", "vidA", true), "yes");
        assert_eq!(lyrics_now("", "", "vidA", true), "");
        // without the network: only lyrics already here
        assert_eq!(lyrics_now("", "yes", "vidA", false), "yes");
        assert_eq!(lyrics_now("", "", "vidA", false), "no");
        // nothing of YouTube's playing
        assert_eq!(lyrics_now("", "", "", false), "");
    }

    /// r45 (owner: "if lyrics is not available for this song, disable the lyrics button"): each
    /// song's lyrics page looked up once as it plays, and what state.json's lyricsNow says
    #[test]
    fn lyrics_looked_up_once_for_each_song() {
        let k = Arc::new(Mutex::new(LyricsKept::default()));
        assert_eq!(k.lock().unwrap().now(""), "", "no YouTube song");
        assert!(look_up_lyrics(&k, "", || panic!("looked up")).is_none());
        // being looked up: not known; once found, yes; looked up once
        let (go, wait) = channel::<()>();
        let h = look_up_lyrics(&k, "vidA", move || { wait.recv().unwrap(); Ok(Some("MPLYt_fixtureA".into())) }).unwrap();
        assert_eq!(k.lock().unwrap().now("vidA"), "");
        assert!(look_up_lyrics(&k, "vidA", || panic!("looked up twice")).is_none());
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidA"), "yes");
        assert_eq!(k.lock().unwrap().page_of("vidA"), Some(Some("MPLYt_fixtureA".into())));
        assert!(look_up_lyrics(&k, "vidA", || panic!("looked up again")).is_none());
        // the next song has none: no
        look_up_lyrics(&k, "vidB", || Ok(None)).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidB"), "no");
        assert_eq!(k.lock().unwrap().now("vidA"), "", "only the last song is kept");
        // YouTube not reached: not known (Lyrics stays usable), and not looked up again for it
        look_up_lyrics(&k, "vidC", || Err("next: network".into())).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidC"), "");
        assert!(look_up_lyrics(&k, "vidC", || panic!("looked up again")).is_none());
        // a lookup that ends after the song changed is not kept for the new song
        let (go, wait) = channel::<()>();
        let h = look_up_lyrics(&k, "vidD", move || { wait.recv().unwrap(); Ok(None) }).unwrap();
        look_up_lyrics(&k, "vidE", || Ok(Some("MPLYt_fixtureE".into()))).unwrap().join().unwrap();
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidE"), "yes");
        // Lyrics opened: its answer decides (a page with no words is none too)
        let d = dir("now");
        ask(&d, &k, "n1", "vidE", "en", |_| Ok(None)).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidE"), "no");
        ask(&d, &k, "n2", "vidF", "en", |_| Ok(Some(words("F")))).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidF"), "yes");
        let _ = std::fs::remove_dir_all(&d);
    }
}

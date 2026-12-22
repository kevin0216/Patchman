//! netplay daemon talking to Patchman's QML via /tmp/patchman-net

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

///////////////////////
// Paths and Logging //
///////////////////////

const UI_DIR: &str = "/tmp/patchman-net";

/// folder shared with the QML (NETPLAY_UI overrides it)
fn ui_dir() -> &'static str {
    static DIR: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    DIR.get_or_init(|| std::env::var("NETPLAY_UI").unwrap_or_else(|_| UI_DIR.to_string()))
}
const CONF_FILE: &str = "/data/sony-peq/runtime/netplay.conf";

/// settings file (NETPLAY_CONF overrides it for a computer test run)
fn conf_path() -> String {
    std::env::var("NETPLAY_CONF").unwrap_or_else(|_| CONF_FILE.to_string())
}
const ART_CAP: u64 = 8 * 1024 * 1024;

fn log(m: &str) {
    // Routine lines (each command) only in debug mode (logq.rs)
    if crate::logq::quiet(m) {
        return;
    }
    eprintln!("[netplayd {}] {m}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0));
}

#[cfg(test)]
pub(crate) fn log_for_test(m: &str) {
    log(m)
}

/// debug-mode only line (logq.rs), Home version timings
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

//////////////////
// Side Buttons //
//////////////////

/// Sony FuncModes reported by the hook: USB DAC and BT receiver
const USB_DAC_MODE: i32 = 1;
const BT_RECEIVER_MODE: i32 = 7;

/// refuse a hook command that would start playback (USB DAC, BT)
fn app_refused(text: &str, st: &player::State) -> bool {
    st.held() && matches!(text.lines().next().unwrap_or("").trim(), "toggle" | "next" | "prev" | "resume")
}

/// tell the hook who has the side buttons (again after 2 s)
fn keys_due(want: bool, has: bool, told: Option<(bool, Instant)>) -> bool {
    has != want && told.map_or(true, |(w, at)| w != want || at.elapsed() >= Duration::from_secs(2))
}

/////////////
// Artwork //
/////////////

fn hash(s: &str) -> String {
    // FNV-1a 64-bit, short stable file name for an artwork url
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
    /// local file for `url` at `px`, fetched if missing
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

/// artwork for every row of a page, four at a time, within `budget`
fn fetch_page_art(art: &Arc<Art>, page: &mut yt::Page, budget: Duration) -> HashMap<String, String> {
    fetch_art(art, page_art(page), budget)
}

/// every artwork url of a page, each once
fn page_art(page: &yt::Page) -> Vec<String> {
    let mut urls: Vec<String> = page.sections.iter().flat_map(|s| s.items.iter().map(|i| i.th.clone())).filter(|u| !u.is_empty()).collect();
    if !page.th.is_empty() {
        urls.push(page.th.clone());
    }
    urls.sort();
    urls.dedup();
    urls
}

/// art files already here for `urls` (none fetched)
fn art_here(urls: &[String]) -> HashMap<String, String> {
    urls.iter().filter_map(|u| {
        let p = Path::new(ui_dir()).join("art").join(format!("{}.jpg", hash(&yt::art_url(u, 120))));
        p.exists().then(|| (u.clone(), format!("file://{}", p.display())))
    }).collect()
}

/// separate artwork agent, idle connections kept to reuse TLS
fn art_agent() -> ureq::Agent {
    ureq::AgentBuilder::new()
        .resolver(crate::net::v4_first)       // IPv4 first (net.rs)
        .timeout_connect(Duration::from_secs(10))
        .timeout_read(Duration::from_secs(20))
        .timeout_write(Duration::from_secs(20))
        .max_idle_connections_per_host(4)
        .build()
}

/// artwork for `urls`, four at a time in order, within `budget`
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
            // Video thumbnails too, at row size (yt.rs art_url)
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

type Pages = Mutex<PageStore>;

///////////
// Pages //
///////////

/// mark page rows: local artwork and favourite state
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

/// keep a page for its rows (play, queue-add, fav) under its id
fn remember(pages: &Pages, id: &str, what: String, page: yt::Page) {
    pages.lock().unwrap().insert(id, what, page);
}

/// pages whose rows can still be tapped, last used at the end
#[derive(Default)]
struct PageStore {
    v: Vec<(String, (String, yt::Page))>,
}

const PAGES_MAX: usize = 25;
/// newest Home versions stay (Home is under every other page)
const HOMES_KEPT: usize = 3;

impl PageStore {
    fn insert(&mut self, id: &str, what: String, page: yt::Page) {
        self.v.retain(|(k, _)| k != id);
        self.v.push((id.to_string(), (what, page)));
        while self.v.len() > PAGES_MAX {
            let is_home = |e: &(String, (String, yt::Page))| e.1 .0.starts_with("home:");
            let mut spare = self.v.iter().filter(|e| is_home(e)).count().saturating_sub(HOMES_KEPT);
            let oldest = self.v.iter().position(|e| !is_home(e) || { let s = spare > 0; spare = spare.saturating_sub(1); s });
            self.v.remove(oldest.unwrap_or(0));
        }
    }

    fn get(&mut self, id: &str) -> Option<&(String, yt::Page)> {
        let Some(i) = self.v.iter().position(|(k, _)| k == id) else {
            log("a row of a page no longer kept");
            return None;
        };
        let e = self.v.remove(i);
        self.v.push(e);
        self.v.last().map(|e| &e.1)
    }
}

/// write page-ID.json as the QML reads it and keep it for its rows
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

/// signed-in account of the kept Home, "" signed out
fn who(yt: &yt::Client) -> String {
    yt.session.lock().unwrap().as_ref().and_then(|s| s.sapisid().0).map(|v| hash(&v)).unwrap_or_default()
}

/// write the kept Home at once marked `cached`, fresh one follows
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

/// write the fresh Home once its first screen artwork is here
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

/// signed in: learn player version and account name
fn learn_account(yt: &yt::Client) {
    // One at a time (each Home asks)
    static ASKING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    if ASKING.swap(true, Ordering::SeqCst) {
        return;
    }
    let _ = yt.player_id();
    // Failed answer asked again (twice, 20 s apart, once network is up)
    for attempt in 0..3 {
        // Not asked while YouTube refuses the sign-in (yt.rs set_refused)
        if !yt.signed_in() || !yt.account.lock().unwrap().is_empty() || yt.refused.load(Ordering::SeqCst) {
            break;
        }
        match yt.account() {
            Ok(Some(name)) => {
                *yt.account.lock().unwrap() = name;
                break;
            }
            // If account menu says signed out, then offer the sign-in page again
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

////////////
// Lyrics //
////////////
// lyrics.json: {"id", "v", "st"}

/// newest ask, song being fetched, last song's lyrics
#[derive(Default)]
struct LyricsKept {
    /// newest ask: (id, video id, YouTube language)
    newest: (String, String, String),
    /// (song, language) of the fetch on its way
    fetching: Option<(String, String)>,
    /// (song, language, lyrics (None when none))
    last: Option<(String, String, Option<yt::Lyrics>)>,
    /// playing song's lyrics page: (song, Some(page) once looked up)
    page: Option<(String, Option<Option<String>>)>,
}

impl LyricsKept {
    fn wants(&self, v: &str, hl: &str) -> bool {
        self.newest.1 == v && self.newest.2 == hl
    }
    /// lyrics page of song `v`, when looked up
    fn page_of(&self, v: &str) -> Option<Option<String>> {
        self.page.as_ref().filter(|(pv, _)| pv == v).and_then(|(_, p)| p.clone())
    }
    /// lyrics of song `v`: "yes", "no" or "" (state.json lyricsNow)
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

/// timed lyrics beside Sony's song `entry`
fn lyrics_mark(entry: i64, db: &Path, storages: &[(&str, &str)]) -> bool {
    crate::mtpdb::song(db, entry, storages).map(|s| crate::sonylrc::timed_beside(&s.path)).unwrap_or(false)
}

/// look up lyrics of Sony's song `ask`, save beside its file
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

/// look up lyrics page of `v` on a thread (once per song)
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

/// playing song lyrics state: download's, else `looked`
fn lyrics_now(kept: &'static str, looked: &'static str, song: &str, online: bool) -> &'static str {
    if !kept.is_empty() {
        kept
    } else if looked == "yes" || online || song.is_empty() {
        looked
    } else {
        "no"
    }
}

/// lyrics.json text: ask `id`, song `v`, state `st`, lyrics when "ok"
fn lyrics_json(id: &str, v: &str, st: &str, got: Option<&yt::Lyrics>) -> String {
    let mut j = json!({ "id": id, "v": v, "st": st });
    if let Some(l) = got {
        j["text"] = json!(l.text);
        j["source"] = json!(l.source);
        if !l.lines.is_empty() {
            j["lines"] = json!(l.lines);   // [[ms, "words"], …]
        }
    }
    j.to_string()
}

/// lyrics.json of a finished ask (lyrics, or none)
fn lyrics_answer(id: &str, v: &str, got: &Option<yt::Lyrics>) -> String {
    match got {
        Some(l) => lyrics_json(id, v, "ok", Some(l)),
        None => lyrics_json(id, v, "none", None),
    }
}

/// answer ask `id` for song `v`: kept answer at once, else "loading"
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

////////////
// Daemon //
////////////

/// signed in, and the current player (last looked up) isn't prepared yet
fn need_prepare(yt: &yt::Client) -> bool {
    yt.signed_in() && yt.cached_player().map_or(false, |id| !jsc::has_prepared(&id))
}

struct Daemon {
    tx: Sender<Cmd>,
    sh: Arc<player::Shared>,
    yt: Arc<yt::Client>,
    art: Arc<Art>,
    dlna: dlna::Dlna,
    pages: Arc<Pages>, // id -> (what was asked, page)
    now_art: Arc<Mutex<(String, String)>>,                   // remote -> local
    pair: Mutex<Option<Arc<pair::Pairing>>>,
    pair_err: Mutex<String>,
    lib: Arc<library::Library>,
    /// side button seek target (player reports it a moment later)
    seek_to: Mutex<Option<(f64, Instant)>>,
    /// last song's lyrics and newest ask (ask_lyrics)
    lyrics: Arc<Mutex<LyricsKept>>,
}

/// queued track as a library row
fn item_of(q: &QItem) -> yt::Item {
    let s = [q.a.as_str(), q.al.as_str()].iter().filter(|x| !x.is_empty()).cloned().collect::<Vec<_>>().join(" \u{2022} ");
    yt::Item { k: "song".into(), t: q.t.clone(), s, th: q.art.clone(), v: q.v.clone(), d: q.d, ..Default::default() }
}

/// page songs as queue entries, album rows take the page's details
fn page_songs<'a>(page: &yt::Page, items: impl Iterator<Item = &'a yt::Item>, album: bool, th: &str) -> Vec<QItem> {
    items.filter(|i| !i.v.is_empty()).map(|i| {
        let mut q = player::yt_item(i);
        if q.art.is_empty() { q.art = yt::art_url(if page.th.is_empty() { th } else { &page.th }, 544); }
        // Downloaded song artwork kept with it
        if let Some(u) = crate::offline::store().art_of(&q.v) { q.art = u; }
        if q.al.is_empty() && album { q.al = page.title.clone(); }
        if q.a.is_empty() { q.a = page.artist.clone(); }
        q
    }).collect()
}

/// download album or playlist `b` as that album
fn want_album(b: &str, k: &str, p: &yt::Page, th: &str) -> usize {
    let album = b.starts_with("MPREb_");
    let songs = page_songs(p, p.sections.iter().flat_map(|s| s.items.iter()), album, th);
    let kind = if !k.is_empty() { k.to_string() } else if album { "album".into() } else { "playlist".into() };
    let a = crate::offline::Album { b: b.to_string(), k: kind, t: p.title.clone(), a: p.artist.clone(), th: if p.th.is_empty() { th.to_string() } else { p.th.clone() }, ..Default::default() };
    crate::offline::store().want_album(a, &songs)
}

/// tracks a row stands for: the song, or an album's songs
fn row_tracks(yt: &yt::Client, row: &yt::Item, page: &yt::Page, what: &str) -> Vec<QItem> {
    if !row.v.is_empty() {
        return page_songs(page, std::iter::once(row), what.starts_with("browse:MPREb_"), "");
    }
    if row.b.is_empty() {
        return vec![];
    }
    // Downloaded album or playlist (Downloads page rows), songs as kept here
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
                        // If signed in, then player version and account name beside Home
                        if yt.signed_in() {
                            let yt = yt.clone();
                            std::thread::spawn(move || learn_account(&yt));
                        }
                        // Kept Home at once, fresh one follows
                        if let Some(next) = kept_home(&key, &id, &lib, &pages) {
                            id = next;
                            debug_log(&format!("home: kept Home in {} ms", t0.elapsed().as_millis()));
                        }
                    }
                    // Asked again once if the network changed meanwhile
                    let r = crate::net::retry("page", || match what.as_str() {
                        "home" => yt.home(),
                        "search" if !arg.is_empty() => yt.search(&arg),
                        "browse" if !arg.is_empty() => yt.browse(&arg),
                        // Artist shelf whole list (Show all)
                        "more" if !arg.is_empty() => yt.more(&arg),
                        // Downloads and downloaded albums ("offline:<id>"), no network
                        "library" if arg == "downloads" => Ok(crate::offline::store().page()),
                        "browse" if arg.starts_with("offline:") => crate::offline::store().album_page(&arg["offline:".len()..]).ok_or_else(|| "not downloaded".to_string()),
                        // User's own lists (library.rs): recent, favorites, searches
                        "library" => lib.page(&arg).ok_or_else(|| "unknown list".to_string()),
                        _ => Err("unknown page".into()),
                    });
                    match r {
                        Ok(mut page) => {
                            let fetched = t0.elapsed().as_millis();
                            // Home first with its first screen artwork
                            if what == "home" {
                                if let Some(next) = home_first_screen(&art, &page, &lib, &pages, &id) {
                                    id = next;
                                    debug_log(&format!("home: fetched in {fetched} ms, first screen's artwork in {} ms", t0.elapsed().as_millis()));
                                }
                            }
                            // If not fetched within the QML's 30 s, then Sony's jacket shows
                            let budget = Duration::from_secs(if what == "more" { 10 } else { 6 });
                            // Downloads artwork kept with them (no network)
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
                // play PAGE SECTION ITEM: album plays on, a song as its radio
                let mut pages = self.pages.lock().unwrap();
                let Some((what, page)) = pages.get(a(1)) else { return };
                let (si, ii) = (a(2).parse::<usize>().unwrap_or(0), a(3).parse::<usize>().unwrap_or(0));
                let Some(sec) = page.sections.get(si) else { return };
                let Some(row) = sec.items.get(ii) else { return };
                if row.v.is_empty() {
                    return;
                }
                let list_page = what.starts_with("browse:MPREb_") || what.starts_with("browse:VL") || what.starts_with("browse:PL") || what.starts_with("browse:OLAK")
                    || what == "library:recent" || what == "library:favorites";
                // Downloads songs as kept (artwork here)
                let downloads = what == "library:downloads" || what.starts_with("browse:offline:");
                let cmd = if downloads {
                    // Offline only songs here (album's waiting songs left out)
                    let off = crate::offline::store();
                    let online = crate::net::up();
                    let vs: Vec<String> = sec.items.iter().filter(|i| !i.v.is_empty() && (online || i.v == row.v || off.has(&i.v))).map(|i| i.v.clone()).collect();
                    let start = vs.iter().position(|v| *v == row.v).unwrap_or(0);
                    Cmd::Play { items: crate::offline::store().queue_of(&vs), start, radio: false }
                } else if list_page {
                    let items: Vec<&yt::Item> = sec.items.iter().filter(|i| !i.v.is_empty()).collect();
                    let start = items.iter().position(|i| i.v == row.v).unwrap_or(0);
                    // Album rows take the page's artwork, album name and artist
                    let q = page_songs(page, items.into_iter(), what.starts_with("browse:MPREb_"), "");
                    Cmd::Play { items: q, start, radio: false }
                } else {
                    Cmd::Play { items: vec![player::yt_item(row)], start: 0, radio: true }
                };
                let _ = self.tx.send(cmd);
            }
            // dl PAGE SECTION ITEM, dl-page PAGE, dl-now, dl-rm ID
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
                // Each YouTube song says if it's a favourite (Up next row options)
                let items: Vec<serde_json::Value> = q.iter().map(|it| {
                    let mut v = serde_json::to_value(it).unwrap_or(json!({}));
                    v["fav"] = json!(it.src == "yt" && !it.v.is_empty() && self.lib.is_favorite(&format!("v:{}", it.v)));
                    v
                }).collect();
                write_atomic(&Path::new(ui_dir()).join("queue.json"), json!({ "idx": idx, "items": items }).to_string().as_bytes());
            }
            // sonylyrics ID TITLE ARTIST ALBUM LENGTH_MS ENTRY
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
            // lyricsmark ID ENTRY: timed lyrics beside Sony's song ENTRY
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
            // lyrics ID: playing song lyrics into lyrics.json
            "lyrics" => {
                let id = a(1).chars().filter(|c| c.is_ascii_alphanumeric()).take(16).collect::<String>();
                if id.is_empty() {
                    return;
                }
                let idx = self.sh.state.lock().unwrap().idx;
                let v = self.sh.queue.lock().unwrap().get(idx).filter(|q| q.src == "yt").map(|q| q.v.clone()).unwrap_or_default();
                let yt = self.yt.clone();
                let song = v.clone();
                // Page looked up while the song plays, if done
                let known = self.lyrics.lock().unwrap().page_of(&v);
                // Downloaded song lyrics kept with it, nothing asked
                if let Some(saved) = crate::offline::store().lyrics_of(&v) {
                    ask_lyrics(PathBuf::from(ui_dir()), self.lyrics.clone(), id, v, self.yt.hl(), move |_| Ok(saved));
                    return;
                }
                // Each request asked again once if the network changed meanwhile (net.rs)
                ask_lyrics(PathBuf::from(ui_dir()), self.lyrics.clone(), id, v, self.yt.hl(), move |newest| {
                    let page = match known {
                        Some(p) => p,
                        None => crate::net::retry("lyrics", || yt.lyrics_page(&song))?,
                    };
                    let Some(page) = page else { return Ok(None) };
                    if !newest() {
                        return Err("another song asked for".into());
                    }
                    // Android app answer signed out, web page only as fallback
                    if let Some(l) = crate::net::retry("lyrics", || yt.lyrics_timed(&page))? {
                        return Ok(Some(l));
                    }
                    if !newest() {
                        return Err("another song asked for".into());
                    }
                    crate::net::retry("lyrics", || yt.lyrics(&page))
                });
            }
            // queue-edit INDEX KEY next|remove|move [TO]; fav-q INDEX KEY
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
                // Sony's player takes over (it played last)
                self.sh.state.lock().unwrap().own("sony");
                let _ = self.tx.send(Cmd::Yield);
            }
            // Sony's player plays while this one is paused or stopped
            "sony" => self.sh.state.lock().unwrap().own("sony"),
            // Sony's app left music: pause where it is (never stop)
            "away" => player::away(&self.sh, &self.tx, "sony"),
            // USB DAC mode started: same with owner "usbdac"
            "usbdac" => player::away(&self.sh, &self.tx, "usbdac"),
            "usbdac-end" => self.sh.state.lock().unwrap().function_ended("usbdac"),
            // Sony's Bluetooth receiver, same way with owner "btrx"
            "btrx" => player::away(&self.sh, &self.tx, "btrx"),
            "btrx-end" => self.sh.state.lock().unwrap().function_ended("btrx"),
            "seek" => { if let Some(t) = a(1).parse::<f64>().ok().filter(|t| t.is_finite()) { let _ = self.tx.send(Cmd::Seek(t)); } }
            // Holding a side button (seconds from the current position)
            "seekby" => {
                if let Some(d) = a(1).parse::<f64>().ok().filter(|t| t.is_finite()) {
                    let (pos, dur) = { let st = self.sh.state.lock().unwrap(); (st.pos, st.dur) };
                    // Repeats of one hold add up from the last target
                    let mut last = self.seek_to.lock().unwrap();
                    let base = match *last { Some((t, at)) if at.elapsed() < Duration::from_millis(1500) => t, _ => pos };
                    let t = (base + d).max(0.0);
                    *last = Some((if dur > 1.0 { t.min(dur - 1.0) } else { t }, Instant::now()));
                    let _ = self.tx.send(Cmd::Seek(if dur > 1.0 { t.min(dur - 1.0) } else { t }));
                }
            }
            // Row options (MusicPanel): favourite, play next, add to queue
            "fav" => {
                let mut pages = self.pages.lock().unwrap();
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
                let mut pages = self.pages.lock().unwrap();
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
            // Shuffle songs after the current one (off restores order) and repeat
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
            // Sony's language for YouTube's own text (QML sends it when it differs)
            "lang" => {
                let l = match a(1) { "ja" => "ja", "zh-TW" => "zh-TW", _ => "en" };
                *self.yt.hl.lock().unwrap() = l.to_string();
                let mut c = conf_read();
                c.insert("lang".into(), l.into());
                conf_write(&c);
            }
            // Digital level meter on Now Playing (netplayd measures what it plays)
            "meter" => {
                let on = a(1) == "on";
                crate::output::METER.store(on, Ordering::SeqCst);
                crate::output::analyzer_update();
                // Older page's choice is the display's too
                let d = if on { "meter" } else if crate::spectrum::display() == "meter" { "cover" } else { crate::spectrum::display() };
                crate::spectrum::set_display(d);
                let mut c = conf_read();
                c.insert("meter".into(), if on { "on" } else { "off" }.into());
                c.insert("display".into(), d.into());
                conf_write(&c);
            }
            // Now Playing artwork area: "cover", "spectrum" or "meter"
            "display" => {
                let d = crate::spectrum::set_display(a(1));
                crate::output::METER.store(d == "meter", Ordering::SeqCst);
                crate::output::analyzer_update();
                let mut c = conf_read();
                c.insert("display".into(), d.into());
                c.insert("meter".into(), if d == "meter" { "on" } else { "off" }.into());
                conf_write(&c);
            }
            // Spectrum shown and something plays (on, renewed every 20 s), or not
            "spectrum" => {
                crate::spectrum::ask(a(1) == "on");
                crate::output::analyzer_update();
            }
            "autoplay" => {
                let on = a(1) != "off";
                self.sh.autoplay.store(on, Ordering::SeqCst);
                // At once: suggestions into the queue, or out of it (player.rs)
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
                // No sign-in page while sign-in works and the player is prepared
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
                self.yt.reset_web();
                homecache::forget();     // Account's Home not kept
                log("signed out");
            }
            // Page saw the network change: old requests ended and retried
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
                // Stable: songs added since keep their order, after the others
                q[start..].sort_by_key(|it| at.get(&player::item_key(it)).copied().unwrap_or(usize::MAX));
            }
        }
        self.sh.state.lock().unwrap().shuffle = on;
    }

    fn state_json(&self) -> String {
        let st = self.sh.state.lock().unwrap().clone();
        // Now-playing artwork, fetched once per track
        let local = {
            let mut na = self.now_art.lock().unwrap();
            if na.0 != st.art {
                na.0 = st.art.clone();
                na.1.clear();
                // Downloaded song artwork already here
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
                        art.prune();   // song artwork counts too (/tmp is RAM)
                    });
                }
            }
            na.1.clone()
        };
        let mut v = serde_json::to_value(&st).unwrap_or(json!({}));
        v["artf"] = json!(local);
        v["dlna"] = json!(self.dlna.enabled.load(Ordering::SeqCst));
        v["autoplay"] = json!(self.sh.autoplay.load(Ordering::SeqCst));
        // Queue songs kept (cache.rs), and playback waiting for the network
        v["cacheMb"] = json!(self.sh.cache.cap_mb());
        let (songs, mb) = self.sh.cache.stats();
        v["cacheSongs"] = json!(songs);
        v["cacheUsedMb"] = json!(mb);
        v["caching"] = json!(self.sh.cache.busy());   // status bar activity mark
        v["buffering"] = json!(st.st == "playing" && crate::http::stalled());
        v["lang"] = json!(self.yt.hl());
        v["meter"] = json!(crate::output::METER.load(Ordering::SeqCst));
        v["display"] = json!(crate::spectrum::display());
        // false while meter or spectrum shows with the screen off
        v["lit"] = json!(crate::spectrum::screen_lit());
        // Current track a favourite (Now Playing heart)
        let cur = self.sh.queue.lock().unwrap().get(st.idx).map(|q| q.v.clone()).unwrap_or_default();
        v["favNow"] = json!(st.src == "yt" && !cur.is_empty() && self.lib.is_favorite(&format!("v:{cur}")));
        // Lyrics page, looked up once it plays (not while loading, stream first)
        let song = if st.src == "yt" { cur.as_str() } else { "" };
        // Downloaded song lyrics known from its download (offline.rs)
        let kept = crate::offline::store().lyrics_known(song);
        if st.st == "playing" && crate::net::up() && kept.is_empty() {
            let (yt, vid) = (self.yt.clone(), song.to_string());
            look_up_lyrics(&self.lyrics, song, move || crate::net::retry("lyrics", || yt.lyrics_page(&vid)));
        }
        v["lyricsNow"] = json!(lyrics_now(kept, self.lyrics.lock().unwrap().now(song), song, crate::net::up()));
        // Downloads: list version, count, size, current download
        let off = crate::offline::store();
        let (n, mb, _) = off.stats();
        v["offlineV"] = json!(off.version());
        v["offlineN"] = json!(n);
        v["offlineMb"] = json!(mb);
        v["dl"] = json!(off.progress());
        // Playing song: "done", "wait", "" (neither), or "-" (not YouTube's)
        v["dlNow"] = json!(if song.is_empty() { "-" } else { off.state_of(song) });
        v["dlnaName"] = json!(crate::NAME);
        v["net"] = json!(own_ip_up());
        // Bumped on each network change handled and per netplayd run
        v["netEpoch"] = json!(crate::net::epoch());
        v["run"] = json!(run_id());
        // YouTube sign-in state and the sign-in screen's progress
        let signed = self.yt.signed_in();
        v["signedIn"] = json!(signed);
        v["account"] = json!(self.yt.account.lock().unwrap().clone());
        v["needPrepare"] = json!(need_prepare(&self.yt));
        v["signInValid"] = json!(self.yt.sign_in_valid());
        v["signInRefused"] = json!(self.yt.signed_in() && self.yt.refused.load(Ordering::SeqCst));
        v["pair"] = match self.pair.lock().unwrap().as_ref() {
            Some(p) => json!({ "active": p.active(), "url": p.url.lock().unwrap().clone(), "code": p.code, "step": p.step.lock().unwrap().clone(), "status": p.status.lock().unwrap().clone() }),
            None => json!({ "active": false, "url": "", "code": "", "step": if self.pair_err.lock().unwrap().is_empty() { "" } else { "error" }, "status": self.pair_err.lock().unwrap().clone() }),
        };
        v.to_string()
    }
}

///////////////
// Main Loop //
///////////////

/// remove page-N.json older than `age`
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

/// this netplayd run (start and process), for state.json "run"
fn run_id() -> &'static str {
    static RUN: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    RUN.get_or_init(|| format!("{}-{}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0), std::process::id()))
}

/// asked of the kernel at most once a second
fn own_ip_up() -> bool {
    static LAST: Mutex<Option<(Instant, bool)>> = Mutex::new(None);
    let mut g = LAST.lock().unwrap();
    match *g {
        Some((at, up)) if at.elapsed() < Duration::from_secs(1) => up,
        _ => {
            let up = has_own_ip();
            *g = Some((Instant::now(), up));
            up
        }
    }
}

fn has_own_ip() -> bool {
    std::net::UdpSocket::bind("0.0.0.0:0")
        .and_then(|s| { s.connect("8.8.8.8:53")?; s.local_addr() })
        .map(|a| !a.ip().is_loopback() && !a.ip().is_unspecified())
        .unwrap_or(false)
}

/// command files: cmd.N, app-N, lrc.N
fn is_command(n: &[u8]) -> bool {
    n.len() == 5 && (n.starts_with(b"cmd.") || n.starts_with(b"app-") || n.starts_with(b"lrc.")) && n[4].is_ascii_digit()
}

/// longest wait before the state is looked at again
fn round_wait(st: &str, quick: bool, lit: bool) -> Duration {
    Duration::from_millis(match st {
        "loading" => 200,
        _ if quick => 200,
        "playing" if lit => 200,
        "playing" | "paused" => 1000,
        _ => 3000,
    })
}

#[cfg(any(target_os = "linux", test))]
const IN_Q_OVERFLOW: u32 = 0x4000;

/// whether inotify's events name a command (or some were lost)
#[cfg(any(target_os = "linux", test))]
fn names_command(buf: &[u8]) -> bool {
    // wd, mask, cookie, len, then the name padded with NULs
    let int = |i: usize| u32::from_ne_bytes([buf[i], buf[i + 1], buf[i + 2], buf[i + 3]]);
    let mut at = 0;
    while at + 16 <= buf.len() {
        let (mask, len) = (int(at + 4), int(at + 12) as usize);
        if mask & IN_Q_OVERFLOW != 0 {
            return true;
        }
        let name = &buf[at + 16..(at + 16 + len).min(buf.len())];
        if is_command(name.split(|b| *b == 0).next().unwrap_or(b"")) {
            return true;
        }
        at += 16 + len;
    }
    false
}

/// wait for a command file, the folder's other files don't count
fn wait_command(ino: i32, wait: Duration) {
    let t = Instant::now();
    loop {
        let left = wait.saturating_sub(t.elapsed());
        let mut p = libc::pollfd { fd: ino, events: libc::POLLIN, revents: 0 };
        unsafe { libc::poll(&mut p, 1, left.as_millis() as i32) };
        if p.revents & libc::POLLIN == 0 {
            if t.elapsed() >= wait || p.revents != 0 {
                return;
            }
            continue;   // a signal, or less than a millisecond left
        }
        #[cfg(target_os = "linux")]
        {
            let mut found = false;
            let mut buf = [0u8; 4096];
            loop {
                let n = unsafe { libc::read(ino, buf.as_mut_ptr() as *mut libc::c_void, buf.len()) };
                if n <= 0 {
                    break;
                }
                found |= names_command(&buf[..n as usize]);
            }
            if found {
                return;
            }
        }
    }
}

pub fn run() {
    let ui = Path::new(ui_dir());
    let _ = std::fs::create_dir_all(ui.join("art"));
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(ui, std::fs::Permissions::from_mode(0o775));
    }
    // One daemon per boot
    let lock = CString::new(format!("{}/netplayd.lock", ui_dir())).unwrap();
    let fd = unsafe { libc::open(lock.as_ptr(), libc::O_RDWR | libc::O_CREAT | libc::O_CLOEXEC, 0o600) };
    if fd < 0 || unsafe { libc::flock(fd, libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return;
    }
    // What an earlier daemon held when it crashed
    crate::output::after_crash();
    // Keep the player's priority (0), clear leftover solver scripts
    for e in std::fs::read_dir(std::env::temp_dir()).into_iter().flatten().flatten() {
        if e.file_name().to_string_lossy().starts_with("netplay-jsc-") {
            let _ = std::fs::remove_file(e.path());
        }
    }
    let yt = Arc::new(yt::Client::new());
    let (tx, rx) = std::sync::mpsc::channel();
    let conf = conf_read();
    // Queue songs kept on storage (cache.rs)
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
    // Network watch, a change ends what waits on the old network (net.rs)
    crate::net::spawn();
    let sh = player::spawn_with(yt.clone(), rx, tx.clone(), cache);
    crate::cache::spawn_prefetch(yt.clone(), sh.clone());
    // Downloads (offline.rs) and their list for the QML
    crate::offline::store().set_list_path(Path::new(ui_dir()).join("offline.json"));
    crate::offline::spawn(yt.clone(), sh.clone());
    // Sign-in renewed like a browser (renew.rs)
    crate::renew::spawn(yt.clone());
    let dl = dlna::spawn(tx.clone(), sh.clone(), crate::NAME, conf.get("dlna").map(String::as_str) != Some("off"));
    let art = Arc::new(Art { agent: art_agent() });
    // If a prepared player isn't compiled yet, then compile it later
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
    let d = Daemon { tx, sh, yt, art, dlna: dl, pages: Default::default(), now_art: Arc::new(Mutex::new((String::new(), String::new()))), pair: Mutex::new(None), pair_err: Mutex::new(String::new()), lib: Arc::new(library::Library::load()), seek_to: Mutex::new(None), lyrics: Default::default() };
    if conf.get("autoplay").map(String::as_str) == Some("off") {
        d.sh.autoplay.store(false, Ordering::SeqCst);
    }
    // Level meter as left, its levels go next to the state
    crate::output::set_level_file(format!("{}/level", ui_dir()));
    if conf.get("meter").map(String::as_str) == Some("on") {
        crate::output::METER.store(true, Ordering::SeqCst);
    }
    // Display as left (older settings have only meter=)
    let shown = conf.get("display").cloned().unwrap_or_else(|| if conf.get("meter").map(String::as_str) == Some("on") { "meter".into() } else { "cover".into() });
    crate::output::METER.store(crate::spectrum::set_display(&shown) == "meter", Ordering::SeqCst);
    // YouTube language as the QML last set it
    if let Some(l) = conf.get("lang").filter(|l| matches!(l.as_str(), "ja" | "zh-TW" | "en")) {
        *d.yt.hl.lock().unwrap() = l.clone();
    }
    // Shuffle and repeat as left
    if conf.get("shuffle").map(String::as_str) == Some("on") {
        d.sh.state.lock().unwrap().shuffle = true;
    }
    let repeat: u8 = match conf.get("repeat").map(String::as_str) { Some("one") => 1, Some("all") => 2, _ => 0 };
    d.sh.repeat.store(repeat, Ordering::SeqCst);
    d.sh.state.lock().unwrap().repeat = repeat;
    // Sony's sound service for the output, unless sound_service=off
    if conf.get("sound_service").map(String::as_str) == Some("off") {
        crate::output::SOUND_SERVICE.store(false, Ordering::SeqCst);
    }
    log("start");
    // If Sony's app is in USB DAC or BT receiver, then it owns first
    match crate::output::app_func() {
        Some(USB_DAC_MODE) => { d.sh.state.lock().unwrap().own("usbdac"); log("Sony's USB DAC mode is on"); }
        Some(BT_RECEIVER_MODE) => { d.sh.state.lock().unwrap().own("btrx"); log("Sony's Bluetooth receiver is on"); }
        _ => {}
    }
    // inotify on the UI folder, commands come as closed or renamed files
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
    let ino = { let _ = &dir; -1 }; // computer test run, poll() just waits
    let mut last = d.state_json();
    write_atomic(&ui.join("state.json"), last.as_bytes());
    let mut last_write = Instant::now();
    let mut recorded_seq = 0u64;
    // Page files the QML read go after a while (/tmp is RAM)
    prune_pages(ui, Duration::from_secs(300));
    let mut pruned = Instant::now();
    // Side buttons: network player's while owner (State::keys_net)
    let mut keys_told: Option<(bool, Instant)> = None;
    let mut net_seen = crate::net::epoch();
    let mut commanded: Option<Instant> = None;
    loop {
        let st = d.sh.state.lock().unwrap().st.clone();
        let quick = commanded.map_or(false, |t| t.elapsed() < Duration::from_secs(3));
        wait_command(ino, round_wait(&st, quick, crate::spectrum::screen_on()));
        if pruned.elapsed() >= Duration::from_secs(60) {
            pruned = Instant::now();
            prune_pages(ui, Duration::from_secs(300));
        }
        // Network changed, refresh the sign-in page address
        if crate::net::epoch() != net_seen {
            net_seen = crate::net::epoch();
            if let Some(p) = d.pair.lock().unwrap().as_ref().filter(|p| p.active()) {
                p.readdress();
            }
        }
        // Commands, oldest first
        let mut cmds: Vec<(std::time::SystemTime, PathBuf)> = std::fs::read_dir(ui)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| {
                let n = e.file_name();
                is_command(n.to_string_lossy().as_bytes())
            })
            .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
            .collect();
        cmds.sort();
        if !cmds.is_empty() {
            commanded = Some(Instant::now());
        }
        for (when, path) in cmds {
            let text = std::fs::read_to_string(&path).unwrap_or_default();
            // Command ends with a newline, a half-written one waits
            let young = when.elapsed().map(|d| d < Duration::from_secs(2)).unwrap_or(false);
            if !text.ends_with('\n') && young {
                continue;
            }
            let _ = std::fs::remove_file(&path);
            if text.len() < 4096 {
                // Hook's side buttons start nothing under USB DAC or BT receiver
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
        // YouTube song started playing, add to Recently played (library.rs)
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
        // State, when changed (max once a second while only the position moves)
        let s = d.state_json();
        let pos_only = {
            // Everything but the position's value (later fields count as changes too)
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

///////////
// Tests //
///////////

/// rounds of the serve loop, pages kept for their rows
#[cfg(test)]
mod loop_tests {
    use super::*;

    fn event(mask: u32, name: &[u8]) -> Vec<u8> {
        let len = if name.is_empty() { 0 } else { (name.len() / 16 + 1) * 16 };
        let mut b = vec![];
        for x in [1, mask, 0, len as u32] { b.extend_from_slice(&u32::to_ne_bytes(x)); }
        b.extend_from_slice(name);
        b.resize(16 + len, 0);
        b
    }

    #[test]
    fn only_commands_wake_it() {
        let own = [event(8, b"level"), event(0x80, b"state.json"), event(8, b"cmd.tmp")].concat();
        assert!(!names_command(&own) && !names_command(b""));
        assert!(names_command(&[own.clone(), event(0x80, b"cmd.3")].concat()));
        assert!(names_command(&event(0x80, b"app-0")) && names_command(&event(8, b"lrc.7")));
        assert!(names_command(&event(IN_Q_OVERFLOW, b"")), "events lost: look");
    }

    #[test]
    fn slower_in_the_dark_and_while_paused() {
        let ms = |st: &str, quick, lit| round_wait(st, quick, lit).as_millis();
        assert_eq!([ms("playing", false, true), ms("playing", false, false), ms("paused", false, true), ms("stopped", false, true)], [200, 1000, 1000, 3000]);
        assert_eq!([ms("loading", false, false), ms("stopped", true, true), ms("paused", true, false)], [200, 200, 200]);
    }

    #[test]
    fn home_and_the_last_used_pages_stay() {
        let mut p = PageStore::default();
        for i in 0..5 { p.insert(&format!("h{i}"), "home:".into(), yt::Page::default()); }
        for i in 0..60 {
            p.insert(&format!("b{i}"), "browse:x".into(), yt::Page::default());
            assert!(p.get("b0").is_some(), "used all the time");
        }
        assert_eq!(p.v.len(), PAGES_MAX);
        assert!(p.get("h4").is_some() && p.get("h2").is_some() && p.get("h1").is_none());
        assert!(p.get("b59").is_some() && p.get("b1").is_none());
    }
}

/// side buttons owner told to the hook on change, then every 2 s
#[cfg(test)]
mod side_button_tests {
    use super::*;

    #[test]
    fn told_at_once_on_a_change() {
        let now = Instant::now();
        let long_ago = now - Duration::from_secs(10);
        assert!(keys_due(false, true, None), "first time");
        assert!(!keys_due(true, true, None), "the hook says the same");
        // `keys net` told, then Sony's player takes over
        assert!(keys_due(false, true, Some((true, now))), "a change: at once (it waited 2 s before)");
        // Same again while the hook hasn't taken it, after 2 s
        assert!(!keys_due(false, true, Some((false, now))));
        assert!(keys_due(false, true, Some((false, long_ago))));
        // Owner state through serve's round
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
        // Bluetooth receiver, same way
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

/// songs from an artist card name the artist in each Sony language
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
        // (page, card, kind, page it opens, artist, title per language)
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
                // Album card says only its year, singles and EPs kind and year
                if *kind != "album" {
                    assert_eq!(c.k, *kind, "{from} {lang}: {}", c.s);
                }
                assert_eq!(player::split_byline(&c.s), (String::new(), String::new()), "{from} {lang}: {}", c.s);
                let p = page(&format!("{album}-{lang}.json"));
                assert_eq!(p.artist, *artist, "{album} {lang}");
                assert_eq!(p.title, titles[n], "{album} {lang}");
                let tracks = p.sections.iter().find(|s| s.items.iter().any(|i| !i.v.is_empty())).expect("tracks");
                // What `play PAGE SECTION ITEM` queues, and Play next / Add to queue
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

/// Home at once from the kept one, then fresh, then with all artwork
#[cfg(test)]
mod home_tests {
    use super::*;

    /// this test run's own UI folder (NETPLAY_UI) with art/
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

    /// artwork file for row `i` of `home`, as if fetched before
    fn have_art(i: usize) {
        let u = yt::art_url(&format!("https://lh3.example/art{i}=w60-h60"), 120);
        std::fs::write(Path::new(ui_dir()).join("art").join(format!("{}.jpg", hash(&u))), [0u8; 64]).unwrap();
    }

    #[test]
    fn kept_home_at_once_then_the_first_screen_then_all() {
        let _one = homecache::test_file();
        test_ui();
        let (lib, pages) = (library::Library::load(), Pages::default());
        let key = homecache::key("en", "");
        // Nothing kept, nothing at once
        assert!(kept_home(&key, "p1x1", &lib, &pages).is_none());
        // First screen artwork here: page written now, next file follows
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
        assert!(pages.lock().unwrap().get("p1x1").is_some(), "its rows play");
        // Last version (all artwork), kept for the next first open
        for i in 0..12 {
            have_art(i);
        }
        assert!(home_first_screen(&art, &page, &lib, &pages, "p2x2").is_none(), "all here: written once");
        let local = fetch_page_art(&art, &mut page.clone(), Duration::from_secs(1));
        assert_eq!(local.len(), 12);
        let v = publish_page(page, &local, &lib, &pages, "p1x1n", "home", "", None);
        assert!(v.get("follow").is_none());
        homecache::save(&key, &v);
        // Next Home request: kept Home at once, fresh one to follow
        let next = kept_home(&key, "p3x3", &lib, &pages).expect("kept");
        assert_eq!(next, "p3x3n");
        let v = read("p3x3");
        assert_eq!((v["id"].as_str(), v["follow"].as_str(), v["cached"].as_bool()), (Some("p3x3"), Some("p3x3n"), Some(true)));
        assert!(v.get("key").is_none());
        assert_eq!(v["sections"][0]["items"].as_array().unwrap().len(), 12);
        assert_eq!(pages.lock().unwrap().get("p3x3").map(|p| p.1.sections[0].items[3].v.clone()), Some("vid3".into()));
        // Another language, not that Home
        assert!(kept_home(&homecache::key("ja", ""), "p4x4", &lib, &pages).is_none());
        homecache::forget();
        let _ = std::fs::remove_dir_all(ui_dir());
    }

    /// first Home timing against YouTube Music (network, ignored)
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
            // pooled: one batch with art_agent() (the agent's part alone)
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

/// lyrics.json per ask with a fake fetch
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
        // No YouTube song playing: none at once, YouTube not asked
        assert!(ask(&d, &k, "l1", "", "en", |_| panic!("asked YouTube")).is_none());
        assert_eq!(read(&d), json!({ "id": "l1", "v": "", "st": "none" }));
        // Song: "loading" at once, then its lyrics
        let (go, wait) = channel::<()>();
        let h = ask(&d, &k, "l2", "vidA", "en", move |_| { wait.recv().unwrap(); Ok(Some(words("Line one\n\nLine two"))) }).unwrap();
        assert_eq!(read(&d), json!({ "id": "l2", "v": "vidA", "st": "loading" }));
        // Opened again while loading, the same fetch answers (YouTube asked once)
        assert!(ask(&d, &k, "l3", "vidA", "en", |_| panic!("asked twice")).is_none());
        assert_eq!(read(&d)["st"], "loading");
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(read(&d), json!({ "id": "l3", "v": "vidA", "st": "ok", "text": "Line one\n\nLine two", "source": "Source: Fixture" }));
        // Opened again, kept answer at once
        assert!(ask(&d, &k, "l4", "vidA", "en", |_| panic!("asked again")).is_none());
        assert_eq!((read(&d)["id"].as_str(), read(&d)["text"].as_str()), (Some("l4"), Some("Line one\n\nLine two")));
        // Other language: asked again, none kept too
        ask(&d, &k, "l5", "vidA", "ja", |_| Ok(None)).unwrap().join().unwrap();
        assert_eq!(read(&d), json!({ "id": "l5", "v": "vidA", "st": "none" }));
        assert!(ask(&d, &k, "l6", "vidA", "ja", |_| panic!("asked again")).is_none());
        assert_eq!(read(&d), json!({ "id": "l6", "v": "vidA", "st": "none" }));
        // Network error said, not kept (next ask tries again)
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
        // Song A slow (first request takes long), song changes to B
        let (go, wait) = channel::<()>();
        let (seen_tx, seen) = channel::<bool>();
        let a = ask(&d, &k, "la", "vidA", "en", move |newest| {
            wait.recv().unwrap();
            let still = newest();
            seen_tx.send(still).unwrap();
            if !still { return Err("another song asked for".into()); }   // as serve's, no second request
            Ok(Some(words("A")))
        }).unwrap();
        let b = ask(&d, &k, "lb", "vidB", "en", |_| Ok(Some(words("B")))).unwrap();
        b.join().unwrap();
        assert_eq!(read(&d), json!({ "id": "lb", "v": "vidB", "st": "ok", "text": "B", "source": "Source: Fixture" }));
        go.send(()).unwrap();
        a.join().unwrap();
        assert!(!seen.recv().unwrap(), "A learnt that B was asked for");
        assert_eq!(read(&d)["text"], "B", "A's answer did not go over B's");
        // A not kept (asked again), an older answer isn't written either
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
    /// timed lyrics as [[ms, "words"], …], untimed ones have no "lines"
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

    /// lyrics mark: timed lyrics beside the song's library file by id
    #[test]
    fn lyrics_mark_for_a_library_song() {
        let dir = std::env::temp_dir().join(format!("netplay-lyricsmark-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let folder = dir.join("contents/MUSIC/Artist B");
        std::fs::create_dir_all(&folder).unwrap();
        // Song 1002 is internal/MUSIC/Artist B/02 Song B.mp3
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
        assert!(lyrics_mark(0x1000_0000 | 1002, &db, &at));                 // screen's entry_id
        assert!(!lyrics_mark(4321, &db, &at) && !lyrics_mark(0, &db, &at));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn sony_lyrics_without_the_file_or_the_network() {
        let dir = std::env::temp_dir().join(format!("netplay-sonylyrics-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let folder = dir.join("contents/MUSIC/Artist B");
        std::fs::create_dir_all(&folder).unwrap();
        // Song 1002 is internal/MUSIC/Artist B/02 Song B.mp3
        let db = Path::new(env!("CARGO_MANIFEST_DIR")).join("testdata/mtpdb-test.db");
        let internal = dir.join("contents").display().to_string();
        let at = [("internal", internal.as_str())];
        let ask = |title: &str, entry: &str| crate::sonylrc::Ask::from_lines(&["q1", title, "Artist", "Album", "228000", entry]).unwrap();
        let yt = yt::Client::new();
        let nofile = json!({ "id": "q1", "st": "nofile" });
        assert_eq!(sony_lyrics(&ask("Song B", "1002"), &yt, &db, &at, true), nofile);   // file not there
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
        // Kept with a download, as kept, online or not
        assert_eq!(lyrics_now("yes", "", "vidA", false), "yes");
        assert_eq!(lyrics_now("no", "yes", "vidA", true), "no");
        // Looked up while it plays
        assert_eq!(lyrics_now("", "yes", "vidA", true), "yes");
        assert_eq!(lyrics_now("", "", "vidA", true), "");
        // Without network only lyrics already here
        assert_eq!(lyrics_now("", "yes", "vidA", false), "yes");
        assert_eq!(lyrics_now("", "", "vidA", false), "no");
        // Nothing of YouTube's playing
        assert_eq!(lyrics_now("", "", "", false), "");
    }

    /// lyrics page looked up once per song, and state.json lyricsNow
    #[test]
    fn lyrics_looked_up_once_for_each_song() {
        let k = Arc::new(Mutex::new(LyricsKept::default()));
        assert_eq!(k.lock().unwrap().now(""), "", "no YouTube song");
        assert!(look_up_lyrics(&k, "", || panic!("looked up")).is_none());
        // Being looked up: unknown, once found yes, looked up once
        let (go, wait) = channel::<()>();
        let h = look_up_lyrics(&k, "vidA", move || { wait.recv().unwrap(); Ok(Some("MPLYt_fixtureA".into())) }).unwrap();
        assert_eq!(k.lock().unwrap().now("vidA"), "");
        assert!(look_up_lyrics(&k, "vidA", || panic!("looked up twice")).is_none());
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidA"), "yes");
        assert_eq!(k.lock().unwrap().page_of("vidA"), Some(Some("MPLYt_fixtureA".into())));
        assert!(look_up_lyrics(&k, "vidA", || panic!("looked up again")).is_none());
        // Next song has none, no
        look_up_lyrics(&k, "vidB", || Ok(None)).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidB"), "no");
        assert_eq!(k.lock().unwrap().now("vidA"), "", "only the last song is kept");
        // YouTube not reached: unknown (Lyrics stays usable), not looked up again
        look_up_lyrics(&k, "vidC", || Err("next: network".into())).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidC"), "");
        assert!(look_up_lyrics(&k, "vidC", || panic!("looked up again")).is_none());
        // Lookup ending after the song changed isn't kept for the new song
        let (go, wait) = channel::<()>();
        let h = look_up_lyrics(&k, "vidD", move || { wait.recv().unwrap(); Ok(None) }).unwrap();
        look_up_lyrics(&k, "vidE", || Ok(Some("MPLYt_fixtureE".into()))).unwrap().join().unwrap();
        go.send(()).unwrap();
        h.join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidE"), "yes");
        // Lyrics opened, its answer decides (a page with no words is none too)
        let d = dir("now");
        ask(&d, &k, "n1", "vidE", "en", |_| Ok(None)).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidE"), "no");
        ask(&d, &k, "n2", "vidF", "en", |_| Ok(Some(words("F")))).unwrap().join().unwrap();
        assert_eq!(k.lock().unwrap().now("vidF"), "yes");
        let _ = std::fs::remove_dir_all(&d);
    }
}

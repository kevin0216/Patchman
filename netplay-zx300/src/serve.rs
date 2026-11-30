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
//! Signing in to YouTube happens on a page the Walkman serves while its sign-in screen is open
//! (pair.rs); state.json says whether it is signed in and what that screen shows.
//! Artwork is fetched here because Sony's Qt cannot fetch HTTPS images itself.

use crate::player::{self, Cmd, QItem};
use crate::{auth, dlna, jsc, library, pair, yt};
use serde_json::json;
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
    let mut urls: Vec<String> = page.sections.iter().flat_map(|s| s.items.iter().map(|i| i.th.clone())).filter(|u| !u.is_empty()).collect();
    if !page.th.is_empty() {
        urls.push(page.th.clone());
    }
    urls.sort();
    urls.dedup();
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
            let px = if u.contains("i.ytimg.com") { 0 } else { 120 };
            if let Some(p) = a.get(&u, px.max(120)) {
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
        if q.al.is_empty() && album { q.al = page.title.clone(); }
        if q.a.is_empty() { q.a = page.artist.clone(); }
        q
    }).collect()
}

/// The tracks a row stands for: the song itself, or an album's or playlist's songs (fetched).
fn row_tracks(yt: &yt::Client, row: &yt::Item, page: &yt::Page, what: &str) -> Vec<QItem> {
    if !row.v.is_empty() {
        return page_songs(page, std::iter::once(row), what.starts_with("browse:MPREb_"), "");
    }
    if row.b.is_empty() {
        return vec![];
    }
    match yt.browse(&row.b) {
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
                    // signed in: learn YouTube's current player version, so the screen can say
                    // when the prepared player is out of date before anything is played
                    if what == "home" && yt.signed_in() {
                        let _ = yt.player_id();
                        // the account's name for the Sign in row (r24: after a restart it was only
                        // known again after signing in anew)
                        if yt.account.lock().unwrap().is_empty() {
                            if let Ok(Some(name)) = yt.account() {
                                *yt.account.lock().unwrap() = name;
                            }
                        }
                    }
                    let r = match what.as_str() {
                        "home" => yt.home(),
                        "search" if !arg.is_empty() => yt.search(&arg),
                        "browse" if !arg.is_empty() => yt.browse(&arg),
                        // r41: an artist page shelf's whole list (its section's "more": Show all)
                        "more" if !arg.is_empty() => yt.more(&arg),
                        // the owner's own lists (library.rs): recent, favorites, searches
                        "library" => lib.page(&arg).ok_or_else(|| "unknown list".to_string()),
                        _ => Err("unknown page".into()),
                    };
                    let path = Path::new(ui_dir()).join(format!("page-{id}.json"));
                    match r {
                        Ok(mut page) => {
                            // (r41: a whole discography has up to 500 covers: longer, still within the
                            // QML's 30 s with its continuations; covers not fetched by then show
                            // Sony's substitute jacket)
                            let budget = Duration::from_secs(if what == "more" { 10 } else { 6 });
                            let local = fetch_page_art(&art, &mut page, budget);
                            let mut v = serde_json::to_value(&page).unwrap_or(json!({}));
                            // add the local artwork beside each row's remote URL
                            if let Some(secs) = v.get_mut("sections").and_then(|s| s.as_array_mut()) {
                                for s in secs {
                                    for it in s.get_mut("items").and_then(|i| i.as_array_mut()).into_iter().flatten() {
                                        let th = it.get("th").and_then(|t| t.as_str()).unwrap_or("").to_string();
                                        it["art"] = json!(local.get(&th).cloned().unwrap_or_default());
                                        // a favourite already (the row's options say so)
                                        let v = it.get("v").and_then(|t| t.as_str()).unwrap_or("");
                                        let b = it.get("b").and_then(|t| t.as_str()).unwrap_or("");
                                        let key = if !v.is_empty() { format!("v:{v}") } else { format!("b:{b}") };
                                        it["fav"] = json!((!v.is_empty() || !b.is_empty()) && lib.is_favorite(&key));
                                    }
                                }
                            }
                            v["art"] = json!(local.get(&page.th).cloned().unwrap_or_default());
                            v["id"] = json!(id);
                            v["kind"] = json!(what);
                            v["arg"] = json!(arg);
                            write_atomic(&path, v.to_string().as_bytes());
                            let mut p = pages.lock().unwrap();
                            if p.len() > 24 {
                                let k = p.keys().next().cloned().unwrap_or_default();
                                p.remove(&k);
                            }
                            p.insert(id, (format!("{what}:{arg}"), page));
                            art.prune();
                        }
                        Err(e) => {
                            log(&format!("page {what}: {e}"));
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
                let cmd = if list_page {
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
                let mut c = conf_read();
                c.insert("autoplay".into(), if on { "on".into() } else { "off".into() });
                conf_write(&c);
            }
            "signin" => {
                let mut cur = self.pair.lock().unwrap();
                if cur.as_ref().map_or(false, |p| p.active()) {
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
                self.yt.reset_ids();
                log("signed out");
            }
            "dlna" => {
                let on = a(1) == "on";
                self.dlna.enabled.store(on, Ordering::SeqCst);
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
                if !st.art.is_empty() {
                    let (art, url, slot) = (self.art.clone(), st.art.clone(), self.now_art.clone());
                    std::thread::spawn(move || {
                        let px = if url.contains("i.ytimg.com") { 0 } else { 544 };
                        if let Some(p) = art.get(&url, px.max(120)) {
                            let mut s = slot.lock().unwrap();
                            if s.0 == url {
                                s.1 = format!("file://{}", p.display());
                            }
                        }
                    });
                }
            }
            na.1.clone()
        };
        let mut v = serde_json::to_value(&st).unwrap_or(json!({}));
        v["artf"] = json!(local);
        v["dlna"] = json!(self.dlna.enabled.load(Ordering::SeqCst));
        v["autoplay"] = json!(self.sh.autoplay.load(Ordering::SeqCst));
        v["lang"] = json!(self.yt.hl());
        v["meter"] = json!(crate::output::METER.load(Ordering::SeqCst));
        v["display"] = json!(crate::spectrum::display());   // r41
        // the current track is a favourite (Now Playing's heart)
        let cur = self.sh.queue.lock().unwrap().get(st.idx).map(|q| q.v.clone()).unwrap_or_default();
        v["favNow"] = json!(st.src == "yt" && !cur.is_empty() && self.lib.is_favorite(&format!("v:{cur}")));
        v["dlnaName"] = json!(crate::NAME);
        v["net"] = json!(own_ip_up());
        // YouTube sign-in: signed in, as whom (once confirmed), whether YouTube's current player
        // still needs preparing, and the sign-in screen's address, code and progress
        let signed = self.yt.signed_in();
        v["signedIn"] = json!(signed);
        v["account"] = json!(self.yt.account.lock().unwrap().clone());
        v["needPrepare"] = json!(signed && self.yt.cached_player().map_or(false, |id| !jsc::has_prepared(&id)));
        v["pair"] = match self.pair.lock().unwrap().as_ref() {
            Some(p) => json!({ "active": p.active(), "url": p.url, "code": p.code, "step": p.step.lock().unwrap().clone(), "status": p.status.lock().unwrap().clone() }),
            None => json!({ "active": false, "url": "", "code": "", "step": if self.pair_err.lock().unwrap().is_empty() { "" } else { "error" }, "status": self.pair_err.lock().unwrap().clone() }),
        };
        v.to_string()
    }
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
    let sh = player::spawn(yt.clone(), rx, tx.clone());
    let conf = conf_read();
    let dl = dlna::spawn(tx.clone(), sh.clone(), crate::NAME, conf.get("dlna").map(String::as_str) != Some("off"));
    let art = Arc::new(Art { agent: yt.agent().clone() });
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
    let d = Daemon { tx, sh, yt, art, dlna: dl, pages: Arc::new(Mutex::new(HashMap::new())), now_art: Arc::new(Mutex::new((String::new(), String::new()))), pair: Mutex::new(None), pair_err: Mutex::new(String::new()), lib: Arc::new(library::Library::load()), seek_to: Mutex::new(None) };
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
    // r27: awake while a computer is connected. With the screen off and no wake lock, the
    // Walkman's autosleep suspends even on USB, and suspending turns the USB PHY off ("PHY off",
    // the gadget's adb and mass storage disabled, icx_usbconn DISCONNECT): the computer lost the
    // Walkman whenever the screen went off. A charger alone never reaches CONFIGURED, so the
    // Walkman still sleeps on a charger. netplay.conf usb_awake=off turns it off.
    // r28: the side buttons are the network player's while something plays or is paused here
    // (Patchman's hook in Sony's app holds them back from Sony's player); checked against what the
    // hook reports, so a restarted app gets told again. r41: and while this player is the owner
    // (State::keys_net); what was told last and when (keys_due)
    let mut keys_told: Option<(bool, Instant)> = None;
    let usb_awake = conf_read().get("usb_awake").map(String::as_str) != Some("off");
    let mut usb_lock: Option<crate::output::WakeLock> = None;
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
        // commands, oldest first
        let mut cmds: Vec<(std::time::SystemTime, PathBuf)> = std::fs::read_dir(ui)
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| {
                let n = e.file_name();
                let n = n.to_string_lossy();
                n.len() == 5 && (n.starts_with("cmd.") || n.starts_with("app-")) && n.as_bytes()[4].is_ascii_digit()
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
        if usb_awake {
            let host = std::fs::read_to_string("/sys/class/android_usb/android0/state").map(|s| s.trim() == "CONFIGURED").unwrap_or(false);
            if host && usb_lock.is_none() {
                usb_lock = Some(crate::output::WakeLock::take("patchman-usb"));
                log("computer connected: staying awake");
            } else if !host && usb_lock.is_some() {
                usb_lock = None;
                log("computer disconnected: sleep allowed");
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

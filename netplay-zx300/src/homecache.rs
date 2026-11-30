//! r42: YouTube Music's Home as the page last showed it, kept for the page's next first open
//! (/data/sony-peq/runtime/net-home.json; NETPLAY_HOME stands for it in a test run on a computer).
//!
//! Before, the first open after a restart showed "Loading…" until YouTube had answered and every
//! row's artwork had been fetched (serve.rs fetch_page_art: up to 6 s on top). Now netplayd answers
//! a Home request at once with the Home it last wrote for the same language and sign-in, with
//! `follow`: the page file the fresh Home goes to, which the page swaps in when it comes
//! (MusicPanel.arrived). The fresh Home is written once the rows on its first screen have their
//! artwork (`first_art`), with `follow` again when artwork is still coming, then once more with all of
//! it, which is what is kept here.
//!
//! The kept Home names the artwork files it had in /tmp/patchman-net/art; after a restart they are
//! gone and its rows show Sony's substitute jacket until the fresh Home comes. Signing out forgets
//! it; a different language, or another account's sign-in, does not match it.

use crate::yt;
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

const FILE: &str = "/data/sony-peq/runtime/net-home.json";

/// The rows (in the order shown) whose artwork the fresh Home waits for: about Home's first screen
/// (Search, the account, Recently played and Favorites take its top half) and a flick further.
pub const FIRST_ROWS: usize = 8;

/// Where the Home is kept.
pub fn path() -> PathBuf {
    std::env::var("NETPLAY_HOME").map(PathBuf::from).unwrap_or_else(|_| PathBuf::from(FILE))
}

/// What a kept Home must match to be shown: YouTube's language and the signed-in account (`who`: a
/// hash of the session's SAPISID, "" signed out).
pub fn key(hl: &str, who: &str) -> String {
    format!("{hl}/{}", if who.is_empty() { "-" } else { who })
}

/// The kept Home for `key`: its page JSON, artwork files that are gone left out (""), and the page
/// itself (its rows, for playing them, queueing and favourites). None when there is none, it is for
/// another language or account, or it cannot be read.
pub fn load(key: &str) -> Option<(Value, yt::Page)> {
    let mut v: Value = serde_json::from_str(&std::fs::read_to_string(path()).ok()?).ok()?;
    if v.get("key").and_then(Value::as_str) != Some(key) {
        return None;
    }
    let o = v.as_object_mut()?;
    o.remove("key");
    let gone = |a: &Value| a.as_str().map_or(true, |s| s.is_empty() || !Path::new(s.trim_start_matches("file://")).exists());
    if o.get("art").map_or(false, gone) {
        o.insert("art".into(), json!(""));
    }
    for s in o.get_mut("sections").and_then(Value::as_array_mut).into_iter().flatten() {
        for it in s.get_mut("items").and_then(Value::as_array_mut).into_iter().flatten() {
            if it.get("art").map_or(false, gone) {
                it["art"] = json!("");
            }
        }
    }
    let page = page_of(&v);
    if page.sections.iter().all(|s| s.items.is_empty()) {
        return None;
    }
    Some((v, page))
}

/// Keep `v` (a Home page JSON as written for the page) for `key`.
pub fn save(key: &str, v: &Value) {
    let mut c = v.clone();
    if let Some(o) = c.as_object_mut() {
        for k in ["id", "follow", "cached"] {
            o.remove(k);
        }
        o.insert("key".into(), json!(key));
    }
    let p = path();
    let tmp = p.with_extension("tmp");
    if std::fs::write(&tmp, c.to_string()).is_ok() {
        let _ = std::fs::rename(&tmp, &p);
    }
}

/// Signed out: the account's Home is not kept.
pub fn forget() {
    let _ = std::fs::remove_file(path());
}

/// The page a page JSON stands for (the fields netplayd keeps: sections and rows).
fn page_of(v: &Value) -> yt::Page {
    let s = |v: &Value, k: &str| v.get(k).and_then(Value::as_str).unwrap_or("").to_string();
    let sections = v.get("sections").and_then(Value::as_array).map(|secs| {
        secs.iter().map(|sec| yt::Section {
            title: s(sec, "title"),
            more: s(sec, "more"),
            items: sec.get("items").and_then(Value::as_array)
                .map(|its| its.iter().filter_map(|i| serde_json::from_value::<yt::Item>(i.clone()).ok()).collect())
                .unwrap_or_default(),
        }).collect()
    }).unwrap_or_default();
    yt::Page { title: s(v, "title"), subtitle: s(v, "subtitle"), th: s(v, "th"), sections, ..Default::default() }
}

/// Tests: the kept Home in a file of this test run's own (NETPLAY_HOME), one test at a time.
#[cfg(test)]
pub(crate) fn test_file() -> std::sync::MutexGuard<'static, ()> {
    static LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    std::env::set_var("NETPLAY_HOME", std::env::temp_dir().join(format!("netplay-home-{}.json", std::process::id())));
    forget();
    g
}

/// The artwork of the first `n` rows, in the order shown, each once.
pub fn first_art(page: &yt::Page, n: usize) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for i in page.sections.iter().flat_map(|s| s.items.iter()).take(n) {
        if !i.th.is_empty() && !out.contains(&i.th) {
            out.push(i.th.clone());
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn page_json(art: &str) -> Value {
        json!({ "id": "p1", "kind": "home", "arg": "", "title": "Home", "subtitle": "", "th": "", "art": "",
                "follow": "p1n", "cached": true,
                "sections": [
                    { "title": "Quick picks", "items": [
                        { "k": "song", "t": "Song A", "s": "Artist A", "th": "https://lh3.example/a=w60", "v": "vidA", "d": 200, "art": art, "fav": true },
                        { "k": "album", "t": "Album B", "s": "Album • Artist B", "th": "https://lh3.example/b=w60", "b": "MPREb_B", "art": "" } ] },
                    { "title": "Mixed for you", "items": [
                        { "k": "playlist", "t": "Mix", "s": "Playlist", "th": "https://lh3.example/a=w60", "b": "VLRDmix", "art": "" } ] } ] })
    }

    #[test]
    fn kept_for_its_language_and_account_only() {
        let _one = test_file();
        let file = path();
        let dir = std::env::temp_dir().join(format!("netplay-homecache-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let art = dir.join("a.jpg");
        std::fs::write(&art, b"jpeg").unwrap();
        let art_url = format!("file://{}", art.display());
        save(&key("ja", "f00d"), &page_json(&art_url));
        // what is kept: no request id, no follow-up, the key instead
        let kept: Value = serde_json::from_str(&std::fs::read_to_string(&file).unwrap()).unwrap();
        assert!(kept.get("id").is_none() && kept.get("follow").is_none() && kept.get("cached").is_none());
        assert_eq!(kept["key"], "ja/f00d");
        // another language, another account, signed out: not shown
        assert!(load(&key("en", "f00d")).is_none());
        assert!(load(&key("ja", "beef")).is_none());
        assert!(load(&key("ja", "")).is_none());
        // the same: the page, its rows for playing (each row's fields), its artwork while the file is there
        let (v, page) = load(&key("ja", "f00d")).unwrap();
        assert!(v.get("key").is_none());
        assert_eq!(v["sections"][0]["items"][0]["art"], json!(art_url));
        assert_eq!(page.sections.len(), 2);
        assert_eq!(page.sections[0].items[0].v, "vidA");
        assert_eq!(page.sections[0].items[0].d, 200);
        assert_eq!(page.sections[0].items[1].b, "MPREb_B");
        assert_eq!(page.sections[1].title, "Mixed for you");
        // after a restart (/tmp emptied) its artwork is left out
        std::fs::remove_file(&art).unwrap();
        let (v, _) = load(&key("ja", "f00d")).unwrap();
        assert_eq!(v["sections"][0]["items"][0]["art"], json!(""));
        // signed out: forgotten
        forget();
        assert!(load(&key("ja", "f00d")).is_none());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn first_screen_artwork_in_order_each_once() {
        let page = page_of(&page_json(""));
        assert_eq!(first_art(&page, 8), ["https://lh3.example/a=w60", "https://lh3.example/b=w60"]);
        assert_eq!(first_art(&page, 1), ["https://lh3.example/a=w60"]);
    }
}

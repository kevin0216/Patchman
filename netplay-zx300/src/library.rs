//! The owner's own YouTube Music lists, kept on the Walkman only: recently played songs,
//! favourites (songs, albums, playlists, artists) and search history, in one small JSON file
//! (/data/sony-peq/runtime/ytm-library.json; NETPLAY_LIBRARY moves it for a test on a computer).
//! Shown as pages like YouTube Music's own (serve.rs `page … library …`).

use crate::yt::{Item, Page, Section};
use serde::{Deserialize, Serialize};
use std::sync::Mutex;

const FILE: &str = "/data/sony-peq/runtime/ytm-library.json";
const RECENT_MAX: usize = 100;
const FAVORITES_MAX: usize = 500;
const SEARCHES_MAX: usize = 20;

fn path() -> String {
    std::env::var("NETPLAY_LIBRARY").unwrap_or_else(|_| FILE.to_string())
}

#[derive(Default, Serialize, Deserialize)]
struct Data {
    #[serde(default)]
    recent: Vec<Item>,
    #[serde(default)]
    favorites: Vec<Item>,
    #[serde(default)]
    searches: Vec<String>,
}

pub struct Library {
    d: Mutex<Data>,
}

/// What identifies a row: its track, else its page.
pub fn key(i: &Item) -> String {
    if !i.v.is_empty() { format!("v:{}", i.v) } else { format!("b:{}", i.b) }
}

impl Library {
    pub fn load() -> Library {
        let d = std::fs::read_to_string(path()).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        Library { d: Mutex::new(d) }
    }

    fn save(d: &Data) {
        let p = path();
        let tmp = format!("{p}.tmp");
        if let Ok(t) = serde_json::to_string(d) {
            if std::fs::write(&tmp, t).is_ok() {
                let _ = std::fs::rename(&tmp, &p);
            }
        }
    }

    /// A song started playing.
    pub fn played(&self, i: Item) {
        if i.v.is_empty() {
            return;
        }
        let mut d = self.d.lock().unwrap();
        let k = key(&i);
        d.recent.retain(|x| key(x) != k);
        d.recent.insert(0, i);
        d.recent.truncate(RECENT_MAX);
        Library::save(&d);
    }

    pub fn is_favorite(&self, k: &str) -> bool {
        self.d.lock().unwrap().favorites.iter().any(|x| key(x) == k)
    }

    /// Add or remove a favourite; whether it is one now.
    pub fn toggle_favorite(&self, i: Item) -> bool {
        if i.v.is_empty() && i.b.is_empty() {
            return false;
        }
        let mut d = self.d.lock().unwrap();
        let k = key(&i);
        let now = if d.favorites.iter().any(|x| key(x) == k) {
            d.favorites.retain(|x| key(x) != k);
            false
        } else {
            d.favorites.insert(0, i);
            d.favorites.truncate(FAVORITES_MAX);
            true
        };
        Library::save(&d);
        now
    }

    pub fn searched(&self, q: &str) {
        let q = q.trim();
        if q.is_empty() {
            return;
        }
        let mut d = self.d.lock().unwrap();
        d.searches.retain(|x| !x.eq_ignore_ascii_case(q));
        d.searches.insert(0, q.to_string());
        d.searches.truncate(SEARCHES_MAX);
        Library::save(&d);
    }

    pub fn forget_search(&self, q: &str) {
        let mut d = self.d.lock().unwrap();
        d.searches.retain(|x| x != q);
        Library::save(&d);
    }

    pub fn clear_searches(&self) {
        let mut d = self.d.lock().unwrap();
        d.searches.clear();
        Library::save(&d);
    }

    /// "recent", "favorites" or "searches" as a page.
    pub fn page(&self, which: &str) -> Option<Page> {
        let d = self.d.lock().unwrap();
        let one = |title: &str, items: Vec<Item>| Page { title: title.into(), subtitle: String::new(), th: String::new(), sections: vec![Section { title: String::new(), items, ..Default::default() }], ..Default::default() };
        Some(match which {
            "recent" => one("Recently played", d.recent.clone()),
            "favorites" => {
                let group = |title: &str, f: &dyn Fn(&Item) -> bool| Section { title: title.into(), items: d.favorites.iter().filter(|i| f(i)).cloned().collect(), ..Default::default() };
                let sections = vec![
                    group("Songs", &|i| !i.v.is_empty()),
                    group("Albums", &|i| i.v.is_empty() && matches!(i.k.as_str(), "album" | "single" | "ep")),
                    group("Playlists", &|i| i.v.is_empty() && i.k == "playlist"),
                    group("Artists", &|i| i.v.is_empty() && matches!(i.k.as_str(), "artist" | "profile")),
                    group("Other", &|i| i.v.is_empty() && !matches!(i.k.as_str(), "album" | "single" | "ep" | "playlist" | "artist" | "profile")),
                ];
                Page { title: "Favorites".into(), subtitle: String::new(), th: String::new(), sections: sections.into_iter().filter(|s| !s.items.is_empty()).collect(), ..Default::default() }
            }
            "searches" => one("Search", d.searches.iter().map(|q| Item { k: "search".into(), t: q.clone(), ..Default::default() }).collect()),
            _ => return None,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn song(v: &str) -> Item {
        Item { k: "song".into(), t: v.to_uppercase(), v: v.into(), ..Default::default() }
    }
    #[test]
    fn lists() {
        let dir = std::env::temp_dir().join(format!("netplay-lib-test-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        std::env::set_var("NETPLAY_LIBRARY", dir.join("lib.json"));
        let l = Library::load();
        l.played(song("a"));
        l.played(song("b"));
        l.played(song("a"));
        let r = l.page("recent").unwrap();
        assert_eq!(r.sections[0].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["a", "b"]);
        assert!(l.toggle_favorite(song("b")));
        assert!(l.is_favorite("v:b"));
        assert!(!l.toggle_favorite(song("b")));
        assert!(!l.is_favorite("v:b"));
        l.searched("x");
        l.searched("y");
        l.searched("X");
        assert_eq!(l.page("searches").unwrap().sections[0].items.iter().map(|i| i.t.as_str()).collect::<Vec<_>>(), vec!["X", "y"]);
        // kept across a reload
        let l2 = Library::load();
        assert_eq!(l2.page("recent").unwrap().sections[0].items.len(), 2);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

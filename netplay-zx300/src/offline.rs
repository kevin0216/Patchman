//! r46 (owner, 2026-12-04: "add a feature that can offline play, add an option to download music
//! for offline listening; when Internet is not available, add a entry that can access offline music
//! above no internet notice"): YouTube songs downloaded to the Walkman's storage, kept until the
//! owner removes them, and played from there: no YouTube request, no network (player.rs takes a
//! downloaded song before the session cache, cache.rs).
//!
//! Where: /contents/.nextman-offline (NETPLAY_OFFLINE overrides it), beside the session cache on the
//! internal storage's FAT partition and with its rules: only while /contents is mounted (a computer
//! may have it), each file opened for one read or one write and closed again, names the video id in
//! hex (FAT does not tell "aB" from "Ab") with ".nmc" (not a music file to Sony's media scanner),
//! ".part" while the song downloads; and each song's artwork, YouTube's at 544 px, as "<hex>.jpg"
//! (rows and Now Playing without the network). The list is index.json (written whole, then renamed
//! over the old one): the songs downloaded, with what the player needs (type, title, artist, album,
//! length, loudness), and the songs waiting. A song whose file is no longer whole waits again.
//!
//! (owner: "Download can be whole album download or single song download. If download as whole
//! album, then make it have album view"): a song is downloaded on its own (`single`), or as one of
//! an album's or playlist's (`Album`: its page's id, title, artist, artwork and its songs in
//! order). The Downloads page lists the albums and playlists as rows that open their own page (the
//! album's header and its songs, `album_page`, browse id "offline:<id>"), and the songs downloaded
//! on their own. A song stays while it is on its own or in an album kept; removing an album takes
//! its songs that are neither.
//!
//! r47 (owner, 2026-12-04: "download also save timed-lyrics if available"): each song's lyrics are
//! kept with it as "<hex>.lyr" (JSON: text, source, and the timed lines when YouTube has them
//! timed), asked as Now Playing's Lyrics asks (serve.rs: its lyrics page, then YouTube Music's
//! Android app's answer, signed out, else the web client's words) once the song is downloaded, or
//! later once the network is there; a song without lyrics is marked so (`ly`: "yes", "no", "" not
//! looked up yet). Lyrics then opens from the file, and Lyrics is greyed out from it, without the
//! network.
//!
//! Downloading (`spawn`): one song at a time, on a thread of its own, as the queue's next songs are
//! fetched ahead (cache.rs): a 256 KiB range at most every 250 ms (about 1 MB/s), the song's
//! address asked of YouTube as for playing it (signed in: the TV client with the sign-in; else the
//! signed-out client), at most one every 10 s. It waits while the network is down, while the player
//! loads a song, while a song is being written to the session cache (the one playing, or one
//! fetched ahead: never two downloads at once over the Walkman's 2.4 GHz radio, which Bluetooth
//! shares; the fetching ahead waits for a download in turn), while YouTube refuses the sign-in
//! (nothing is asked with it until the next sign-in, yt.rs), for 15 minutes after YouTube's bot
//! check, while memory is short for a solve (jsc.rs), and while the song would leave less than
//! 512 MB free. A song complete in the session cache is copied from there (no request). A song
//! interrupted goes on from where it stopped, with its address while that is under an hour old.
//! A song that fails three times waits at the end of the list until netplayd starts again.

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

pub const DEFAULT_DIR: &str = "/contents/.nextman-offline";
/// the storage the folder must be on (its mount), unless NETPLAY_OFFLINE names another folder
const MOUNT: &str = "/contents";
/// never fill the owner's storage: this much stays free (as the session cache's)
const FREE_FLOOR: u64 = 512 * 1024 * 1024;
const PACE: Duration = Duration::from_millis(250);
/// how often it looks again while it waits
const LOOK: Duration = Duration::from_secs(5);
/// at most one song's address asked of YouTube in this time
const GAP: Duration = Duration::from_secs(10);
/// a song's address is used to go on with it for this long (YouTube's last about six hours)
const ADDRESS_FOR: Duration = Duration::from_secs(3600);
const ART_MAX: u64 = 1024 * 1024;
const TRIES: u32 = 3;

/// A song downloaded (len > 0) or waiting (len 0)
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Song {
    pub v: String,
    #[serde(default)]
    pub t: String,
    #[serde(default)]
    pub a: String,
    #[serde(default)]
    pub al: String,
    /// its artwork's address (YouTube's)
    #[serde(default)]
    pub th: String,
    #[serde(default)]
    pub d: u32,
    #[serde(default)]
    pub mime: String,
    /// the audio file's length
    #[serde(default)]
    pub len: u64,
    /// YouTube's loudness (cache::Meta::loudness_db)
    #[serde(default)]
    pub loud: f64,
    /// its artwork kept beside it
    #[serde(default)]
    pub art: bool,
    /// when it was asked for (seconds since 1970): the newest first on the page
    #[serde(default)]
    pub added: u64,
    /// downloaded on its own (not only as one of an album's songs)
    #[serde(default)]
    pub single: bool,
    /// r47: its lyrics kept ("yes", in "<hex>.lyr"), none ("no"), or not looked up yet ("")
    #[serde(default)]
    pub ly: String,
}

/// An album or playlist downloaded whole
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Album {
    /// its YouTube Music page (MPREb_…, VL…)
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
    /// its songs in order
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
    /// a song still wanted: on its own, or in an album kept
    fn kept(&self, s: &Song) -> bool {
        s.single || self.albums.iter().any(|a| a.tracks.contains(&s.v))
    }
}

/// What the downloads do now, for state.json's "dl": the song downloading and how far, or why
/// nothing downloads ("network", "busy", "signin", "refused", "memory", "full", "storage",
/// "failed"); `n` songs waiting
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Progress {
    pub n: usize,
    pub v: String,
    pub got: u64,
    pub len: u64,
    pub wait: String,
}

pub struct Offline {
    dir: PathBuf,
    mount: Option<PathBuf>,
    inner: Mutex<Index>,
    version: AtomicU64,
    progress: Mutex<Progress>,
    /// a song removed while it downloads: the download stops at its next range
    cancel: Mutex<Vec<String>>,
    fetching: AtomicBool,
    /// offline.json, the QML's list of the songs downloaded and waiting
    list: Mutex<Option<PathBuf>>,
    waker: Mutex<Option<std::thread::Thread>>,
    /// failures this run: (song, count)
    failures: Mutex<Vec<(String, u32)>>,
}

/// The downloads (NETPLAY_OFFLINE, else DEFAULT_DIR on /contents)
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

    /// Whether the folder's storage is there (as cache.rs: /contents mounted, not the bare mount
    /// point left while a computer has it)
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
    /// an album's artwork: "<hex of its page id>.jpg" (no video id is as long)
    fn album_art_url(&self, a: &Album) -> String {
        if a.art { format!("file://{}", self.art_path(&a.b).display()) } else { String::new() }
    }

    /// offline.json goes to `p` (the QML's folder), now and on each change
    pub fn set_list_path(&self, p: PathBuf) {
        *self.list.lock().unwrap() = Some(p);
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        self.write_list(&g);
    }

    /// The index, read the first time the storage is there; a song whose file is not whole waits
    /// again. False while the storage is not there.
    fn load(&self, g: &mut Index) -> bool {
        if g.loaded {
            return self.mounted();
        }
        if !self.mounted() {
            return false;
        }
        if let Ok(t) = std::fs::read_to_string(self.dir.join("index.json")) {
            if let Ok(ix) = serde_json::from_str::<Index>(&t) {
                g.songs = ix.songs;
                g.waiting = ix.waiting;
            }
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
        g.loaded = true;
        // (the storage came after netplayd started, or a song waits again: the QML's list anew)
        self.version.fetch_add(1, Ordering::SeqCst);
        self.write_list(g);
        true
    }

    fn save(&self, g: &Index) {
        self.version.fetch_add(1, Ordering::SeqCst);
        if self.mounted() {
            let _ = std::fs::create_dir_all(&self.dir);
            if let Ok(text) = serde_json::to_string(g) {
                write_atomic(&self.dir.join("index.json"), text.as_bytes());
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

    /// Bumped on every change of the list (state.json's offlineV: the QML reads offline.json again)
    pub fn version(&self) -> u64 {
        self.version.load(Ordering::SeqCst)
    }

    /// The downloaded song `v` to play from its file (its length checked); a song whose file is no
    /// longer whole waits to be downloaded again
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

    /// A downloaded song that would not play from its file: downloaded again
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

    /// "done" (downloaded), "wait" (waiting or downloading) or ""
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

    /// The artwork kept with downloaded song `v` (file://), if any
    pub fn art_of(&self, v: &str) -> Option<String> {
        let mut g = self.inner.lock().unwrap();
        if !self.load(&mut g) {
            return None;
        }
        g.songs.iter().find(|s| s.v == v && s.art).map(|s| self.art_url_of(s))
    }

    /// The YouTube songs of `items`, downloaded on their own: those not downloaded or waiting
    /// already join the end of the list; how many did
    pub fn want(&self, items: &[crate::player::QItem]) -> usize {
        self.add(items, true, None)
    }

    /// An album's or playlist's songs downloaded as the album (`album`'s tracks are set from
    /// `items`, in their order); how many songs joined the list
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

    /// Song `v` removed: downloaded (its files go) or waiting (a download under way stops)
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
        // (out of the albums it was in; an album left with none goes)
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

    /// r47: downloaded song `v`'s lyrics: Some(Some) kept, Some(None) it has none, None not known
    /// (not downloaded, or not looked up yet)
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

    /// r47: whether downloaded song `v` has lyrics kept ("yes"), has none ("no"), or "" (not known),
    /// without reading them (state.json's lyricsNow)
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

    /// r47: song `v`'s lyrics kept (or that it has none)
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

    /// r47: a downloaded song whose lyrics were not looked up yet (not one of `tried`)
    fn missing_lyrics(&self, tried: &[String]) -> Option<String> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        g.songs.iter().find(|s| s.ly.is_empty() && !tried.contains(&s.v)).map(|s| s.v.clone())
    }

    /// Album or playlist `b` removed, with its songs that are neither downloaded on their own nor in
    /// another album kept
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

    /// Whether album or playlist `b` is downloaded (or downloading); the QML reads offline.json
    #[cfg(test)]
    pub fn has_album(&self, b: &str) -> bool {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g) && g.albums.iter().any(|a| a.b == b)
    }

    fn cancelled(&self, v: &str) -> bool {
        self.cancel.lock().unwrap().iter().any(|c| c == v)
    }

    /// (songs downloaded, MB they take, songs waiting)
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

    /// A download is fetching now (the fetching ahead waits meanwhile, cache.rs)
    pub fn fetching(&self) -> bool {
        self.fetching.load(Ordering::SeqCst)
    }

    /// The Downloads page (serve.rs, library "downloads"): the songs waiting (as they will come);
    /// the albums and playlists (a row each, opening its own page: "offline:<id>"; "3/12" after the
    /// artist while it is not all here), the newest first; the songs downloaded on their own, the
    /// newest first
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

    /// A downloaded album's or playlist's page (browse "offline:<id>"): its header (artwork, title,
    /// artist) and its songs in order, those here and those waiting; None when it is not kept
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

    /// The page's artwork kept here: (artwork address, file://), for publish_page
    pub fn local_art(&self) -> HashMap<String, String> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        let mut m: HashMap<String, String> = g.songs.iter().filter(|s| s.art && !s.th.is_empty()).map(|s| (s.th.clone(), self.art_url_of(s))).collect();
        for a in g.albums.iter().filter(|a| a.art && !a.th.is_empty()) {
            m.insert(a.th.clone(), self.album_art_url(a));
        }
        m
    }

    /// The queue for songs `vs` of the Downloads page, as they are kept (the artwork kept here)
    pub fn queue_of(&self, vs: &[String]) -> Vec<crate::player::QItem> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        vs.iter().filter_map(|v| {
            let s = g.songs.iter().chain(g.waiting.iter()).find(|s| s.v == *v)?;
            let art = if s.art { self.art_url_of(s) } else { crate::yt::art_url(&s.th, 544) };
            Some(crate::player::QItem { src: "yt".into(), v: s.v.clone(), t: s.t.clone(), a: s.a.clone(), al: s.al.clone(), art, d: s.d, ..Default::default() })
        }).collect()
    }

    /// The next song to download: the first waiting that has not failed TRIES times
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
        // (to the end of the list, so the others go first)
        let mut g = self.inner.lock().unwrap();
        if let Some(i) = g.waiting.iter().position(|s| s.v == v) {
            let s = g.waiting.remove(i);
            g.waiting.push(s);
            self.save(&g);
        }
    }

    /// Song `s` downloaded: its file whole (`part` renamed), its artwork (`art`), into the list
    fn finish(&self, s: &Song, len: u64, meta: &crate::cache::Meta, art: Option<&[u8]>) -> bool {
        let mut g = self.inner.lock().unwrap();
        let Some(i) = g.waiting.iter().position(|w| w.v == s.v) else {
            // (removed meanwhile)
            let _ = std::fs::remove_file(self.part_path(&s.v));
            return false;
        };
        if std::fs::rename(self.part_path(&s.v), self.audio_path(&s.v)).is_err() {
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

    /// A downloaded song, album or playlist whose artwork it does not have yet: (its id, the
    /// artwork's address)
    fn missing_art(&self, tried: &[String]) -> Option<(String, String)> {
        let mut g = self.inner.lock().unwrap();
        self.load(&mut g);
        g.albums.iter().find(|a| !a.art && !a.th.is_empty() && !tried.contains(&a.b)).map(|a| (a.b.clone(), a.th.clone()))
            .or_else(|| g.songs.iter().find(|s| !s.art && !s.th.is_empty() && !tried.contains(&s.v)).map(|s| (s.v.clone(), s.th.clone())))
    }

    /// The artwork of song, album or playlist `id`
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

/// The rest of a song into `part` (as far as it got already), one range at a time at most every
/// `pace`, while `still()` holds; Ok(true) when whole, Ok(false) when it stopped for `still` (to go
/// on later). `fetch(a, b)` is the bytes a..=b of the song.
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

/// A song complete in the session cache copied into `part`, 256 KiB at a time
/// A song's row on the Downloads page or an album's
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

/// r47: song `v`'s lyrics, asked as Now Playing's Lyrics asks them (serve.rs "lyrics"): its lyrics
/// page (signed out), then YouTube Music's Android app's answer (timed, or the words), else the web
/// client's words; Ok(None) when it has none
fn fetch_lyrics(yt: &crate::yt::Client, v: &str) -> Result<Option<crate::yt::Lyrics>, String> {
    let Some(page) = crate::net::retry("lyrics", || yt.lyrics_page(v))? else { return Ok(None) };
    if let Some(l) = crate::net::retry("lyrics", || yt.lyrics_timed(&page))? {
        return Ok(Some(l));
    }
    crate::net::retry("lyrics", || yt.lyrics(&page))
}

/// r47: downloaded song `v`'s lyrics looked up and kept (said in the log when it failed: tried again
/// once the next time netplayd starts)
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

/// The downloads' thread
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

/// The player loads a song, or a song is being written to the session cache
fn player_busy(sh: &crate::player::Shared) -> bool {
    sh.state.lock().unwrap().st == "loading" || sh.cache.busy()
}

/// A song's address kept to go on with it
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
            // idle: a downloaded song without its artwork gets it once the network is there
            if crate::net::up() {
                if let Some((id, th)) = st.missing_art(&art_tried) {
                    art_tried.push(id.clone());
                    if let Some(b) = fetch_art(yt.agent(), &th) {
                        st.set_art(&id, &b);
                    }
                    continue;
                }
                // r47: and its lyrics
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
        // complete in the session cache: copied from there, nothing asked of YouTube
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
        // its address: the one kept to go on with it, or asked of YouTube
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
            // (stopped for playback or the network, or removed: on from here later)
            Ok(false) => {
                if st.cancelled(&v) {
                    let _ = std::fs::remove_file(&part);
                    address = None;
                }
            }
            Err(e) => {
                // r45: YouTube Music's web client's address refused: that client is off for this
                // sign-in (yt.rs web_refused); the song's address asked again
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

    /// a made-up song's bytes, b..=e of them
    fn bytes(len: u64) -> impl Fn(u64, u64) -> Result<Vec<u8>, String> {
        move |a, b| Ok((a..=b.min(len - 1)).map(|i| (i % 251) as u8).collect())
    }

    #[test]
    fn wanted_downloaded_kept_and_removed() {
        let d = dir("list");
        let o = Offline::new(d.clone(), None);
        o.set_list_path(d.join("offline.json"));
        // waiting: a DLNA track and a song already there are not added twice
        let v0 = o.version();
        assert_eq!(o.want(&[song("vidA"), song("vidB"), QItem { src: "url".into(), url: "http://x/a.flac".into(), ..Default::default() }]), 2);
        assert_eq!(o.want(&[song("vidA")]), 0);
        assert!(o.version() > v0);
        assert_eq!((o.state_of("vidA"), o.state_of("vidB"), o.state_of("vidC")), ("wait", "wait", ""));
        let list: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(d.join("offline.json")).unwrap()).unwrap();
        assert_eq!(list["wait"], serde_json::json!(["vidA", "vidB"]));
        assert_eq!(list["v"], serde_json::json!(o.version()));
        // downloaded: the part fetched whole, renamed, its artwork kept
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
        // kept across a restart (index.json)
        let o2 = Offline::new(d.clone(), None);
        assert_eq!(o2.state_of("vidA"), "done");
        assert_eq!(o2.state_of("vidB"), "wait");
        assert!(o2.hit("vidA").is_some());
        // a file no longer whole: waits again
        std::fs::write(o2.audio_path("vidA"), b"short").unwrap();
        assert!(o2.hit("vidA").is_none());
        assert_eq!(o2.state_of("vidA"), "wait");
        // removed: its files go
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
        // (vidB downloaded after vidA: the newest first)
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
        // the artwork kept here for the page and the queue
        let art = o.local_art();
        assert_eq!(art.len(), 1);
        assert!(art.values().next().unwrap().ends_with(".jpg"));
        let q = o.queue_of(&["vidB".into(), "vidA".into()]);
        assert_eq!(q.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidB", "vidA"]);
        assert!(q[1].art.starts_with("file://") && q[0].art.starts_with("https://"));
        assert_eq!((q[0].t.as_str(), q[0].a.as_str(), q[0].al.as_str(), q[0].d), ("Title vidB", "Fixture Artist", "Fixture Album", 200));
        // all downloaded: one section, no title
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

    /// r47 (owner: "download also save timed-lyrics if available"): kept with the song, read back as
    /// they were (timed lines too), "none" kept as such, and gone with the song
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
        // kept across a restart
        let o2 = Offline::new(d.clone(), None);
        assert_eq!(o2.lyrics_of("vidA"), Some(Some(timed)));
        assert_eq!(o2.lyrics_of("vidB"), Some(None));
        // gone with the song
        assert!(o2.remove("vidA"));
        assert!(!o2.lyrics_path("vidA").exists());
        assert_eq!(o2.lyrics_of("vidA"), None);
        let _ = std::fs::remove_dir_all(&d);
    }

    /// (owner: "Download can be whole album download or single song download. If download as whole
    /// album, then make it have album view")
    #[test]
    fn albums_downloaded_whole_have_their_own_page() {
        let d = dir("albums");
        let o = Offline::new(d.clone(), None);
        o.set_list_path(d.join("offline.json"));
        // a song on its own, then its album: the song is not asked for twice
        assert_eq!(o.want(&[song("vidB")]), 1);
        assert_eq!(o.want_album(album("MPREb_one"), &[song("vidA"), song("vidB"), song("vidC")]), 2);
        assert!(o.has_album("MPREb_one") && !o.has_album("MPREb_two"));
        let list: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(d.join("offline.json")).unwrap()).unwrap();
        assert_eq!(list["albums"], serde_json::json!(["MPREb_one"]));
        download(&o, "vidA");
        download(&o, "vidB");
        // the Downloads page: the album as a row that opens its own page, "2/3" while not all here;
        // the song downloaded on its own under Songs
        let p = o.page();
        let titles: Vec<&str> = p.sections.iter().map(|s| s.title.as_str()).collect();
        assert_eq!(titles, vec!["Waiting to download", "Albums", "Songs"]);
        let row = &p.sections[1].items[0];
        assert_eq!((row.k.as_str(), row.t.as_str(), row.s.as_str(), row.b.as_str(), row.v.as_str()), ("album", "Album MPREb_one", "Fixture Artist • 2/3", "offline:MPREb_one", ""));
        assert_eq!(p.sections[2].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidB"]);
        // the album's own page: its header and its songs in order (the one waiting too)
        let ap = o.album_page("MPREb_one").unwrap();
        assert_eq!((ap.title.as_str(), ap.subtitle.as_str(), ap.artist.as_str()), ("Album MPREb_one", "Fixture Artist", "Fixture Artist"));
        assert_eq!(ap.th, "https://lh3.googleusercontent.com/MPREb_one=w544");
        assert_eq!(ap.sections[0].items.iter().map(|i| i.v.as_str()).collect::<Vec<_>>(), vec!["vidA", "vidB", "vidC"]);
        assert!(o.album_page("MPREb_two").is_none());
        download(&o, "vidC");
        assert_eq!(o.page().sections[0].items[0].s, "Fixture Artist", "all here: no count");
        // its artwork, once had
        assert_eq!(o.missing_art(&[]).map(|m| m.0), Some("MPREb_one".to_string()));
        o.set_art("MPREb_one", b"jpeg");
        assert_eq!(o.local_art().get("https://lh3.googleusercontent.com/MPREb_one=w544").map(|u| u.ends_with(".jpg")), Some(true));
        // a playlist with one of the album's songs; the album removed: its songs that are neither
        // on their own nor in the playlist go
        o.want_album(Album { k: "playlist".into(), ..album("VLPLfixture") }, &[song("vidC")]);
        assert!(o.remove_album("MPREb_one"));
        assert_eq!((o.state_of("vidA"), o.state_of("vidB"), o.state_of("vidC")), ("", "done", "done"));
        assert!(!o.audio_path("vidA").exists() && o.audio_path("vidB").exists());
        assert!(!o.art_path("MPREb_one").exists());
        // a song removed from a playlist's page: out of it; the playlist left with none goes
        assert!(o.remove("vidC"));
        assert!(!o.has_album("VLPLfixture"));
        assert_eq!(o.page().sections.iter().map(|s| s.title.as_str()).collect::<Vec<_>>(), vec!["Songs"]);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn a_download_goes_on_from_where_it_stopped_and_fails_to_the_end() {
        let d = dir("resume");
        let o = Offline::new(d.clone(), None);
        o.want(&[song("vidA"), song("vidB")]);
        let _ = std::fs::create_dir_all(&d);
        let part = o.part_path("vidA");
        // stopped after two ranges (playback began), then on from there: each byte fetched once
        let n = Mutex::new(0);
        let asked = Mutex::new(vec![]);
        let f = |a: u64, b: u64| { asked.lock().unwrap().push(a); bytes(1_000_000)(a, b) };
        assert_eq!(fetch_to(&f, &part, 1_000_000, Duration::ZERO, &|| { *n.lock().unwrap() += 1; *n.lock().unwrap() <= 2 }, &|_| {}), Ok(false));
        assert_eq!(file_len(&part), Some(524_288));
        assert_eq!(fetch_to(&f, &part, 1_000_000, Duration::ZERO, &|| true, &|_| {}), Ok(true));
        assert_eq!(*asked.lock().unwrap(), vec![0, 262_144, 524_288, 786_432]);
        assert_eq!(std::fs::read(&part).unwrap(), bytes(1_000_000)(0, 999_999).unwrap());
        // a song that fails goes to the end; after three, the others only
        o.failed("vidA");
        assert_eq!(o.next_wanted().unwrap().v, "vidB");
        o.failed("vidB");
        o.failed("vidA");
        o.failed("vidA");
        assert_eq!(o.next_wanted().unwrap().v, "vidB");
        o.failed("vidB");
        o.failed("vidB");
        assert!(o.next_wanted().is_none());
        // asked for again: tried again
        o.want(&[song("vidA")]);
        assert_eq!(o.next_wanted().unwrap().v, "vidA");
        // removed while it downloads: told to stop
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

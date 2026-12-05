//! r50 (owner, 2026-12-05: "port netplay's timed lyrics and animation to Sony's Player and add a
//! button in Settings popup to lookup timed-lyrics for Sony's song and download"): timed lyrics for
//! the song Sony's player has, from YouTube Music as the network player's are (yt.rs lyrics_page and
//! lyrics_timed, signed out), saved as an LRC file beside the song: the same folder and name with
//! .lrc, where Sony's player looks for a song's lyrics (its Display Lyrics).
//!
//! The QML (ui/lyrics/LyricsLookup.qml, from Look up lyrics in the options of Sony's player) writes
//! lrc.N: "sonylyrics", the ask's id, then the title, artist, album and length (ms) Sony's player
//! screen shows, and the song's id in Sony's music library (the screen's entry_id). The answer goes
//! into <ui>/sonylyrics.json, { id, st, … }:
//!   looking   on its way
//!   saved     timed lyrics saved: `lines` (how many), `file` (the LRC's name), `title` and
//!             `artist` (the song YouTube Music has)
//!   untimed   YouTube Music has the song's words, not timed: nothing saved
//!   none      the song found, without lyrics
//!   nomatch   no song on YouTube Music matches the title (and the artist or the length)
//!   exists    an LRC file Nextman did not write is there: kept as it is
//!   nofile    the song's file was not found: no such song in the library (mtpdb.rs), a song there
//!             with another title (so never beside another song), or its file not there
//!   offline   no network
//!   error     YouTube Music did not answer, or the file could not be written (`msg`)
//! The song's file is where Sony's music library has it (mtpdb.rs): the song needs only to be on
//! the player screen, playing or not. One search and, for at most two of its songs, the lyrics page
//! and its lyrics: all signed out, as the network player's lyrics.

use crate::yt::{Item, Lyrics};
use std::path::{Path, PathBuf};

/// what the QML asked
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Ask {
    pub id: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub length_ms: u32,
    /// the song's id in Sony's library (0: none)
    pub entry: i64,
}

impl Ask {
    /// the command's lines after "sonylyrics": id, title, artist, album, length in ms, library id
    pub fn from_lines(lines: &[&str]) -> Option<Ask> {
        let a = |i: usize| lines.get(i).map(|s| s.trim().to_string()).unwrap_or_default();
        let id: String = a(0).chars().filter(|c| c.is_ascii_alphanumeric()).take(16).collect();
        let ask = Ask { id, title: a(1), artist: a(2), album: a(3), length_ms: a(4).parse::<f64>().ok().filter(|v| v.is_finite() && *v > 0.0).map(|v| v.min(u32::MAX as f64) as u32).unwrap_or(0),
                       entry: a(5).parse::<i64>().ok().filter(|v| *v > 0).unwrap_or(0) };
        (!ask.id.is_empty() && !ask.title.is_empty()).then_some(ask)
    }

    /// the search: the title and the artist
    pub fn query(&self) -> String {
        if self.artist.is_empty() { self.title.clone() } else { format!("{} {}", self.title, self.artist) }
    }
}

// ---- the song's file -----------------------------------------------------------------------

/// Whether the library's song (its title there) is the one the screen shows: the same title, also
/// once compared as names with what is in brackets kept ("Song (Instrumental)" is another song).
/// The id comes from the same screen, so this only keeps a lyrics file from ever going beside
/// another song.
pub fn same_song(library_title: &str, title: &str) -> bool {
    let (a, b) = (library_title.trim(), title.trim());
    let all = |s: &str| norms(s).1;
    !b.is_empty() && (a == b || (!all(b).is_empty() && all(a) == all(b)))
}

/// A name for comparing: lower case, full-width letters and digits as ASCII, only letters and
/// digits (any script), without what is in brackets ("(feat. …)", "[Remastered]") unless that is
/// all there is.
pub fn norm(s: &str) -> String {
    norms(s).0
}

/// (norm, and the same with what is in brackets kept)
fn norms(s: &str) -> (String, String) {
    let wide = |c: char| if ('\u{FF01}'..='\u{FF5E}').contains(&c) { char::from_u32(c as u32 - 0xFEE0).unwrap_or(c) } else { c };
    let keep = |out: &mut String, c: char| if c.is_alphanumeric() { out.extend(c.to_lowercase()) };
    let (mut out, mut all, mut depth) = (String::new(), String::new(), 0i32);
    for c in s.chars().map(wide) {
        match c {
            '(' | '[' | '【' | '「' | '〔' => depth += 1,
            ')' | ']' | '】' | '」' | '〕' => depth = (depth - 1).max(0),
            _ if depth == 0 => keep(&mut out, c),
            _ => {}
        }
        keep(&mut all, c);
    }
    (if out.is_empty() { all.clone() } else { out }, all)
}

/// "3:48" or "1:02:03" in seconds; 0 when it is not a length
fn seconds(s: &str) -> u32 {
    let parts: Vec<&str> = s.trim().split(':').collect();
    if parts.len() < 2 || parts.len() > 3 || parts.iter().any(|p| p.is_empty() || !p.bytes().all(|b| b.is_ascii_digit())) {
        return 0;
    }
    parts.iter().fold(0u32, |t, p| t.saturating_mul(60).saturating_add(p.parse::<u32>().unwrap_or(0)))
}

/// a row's length: its own, else the last part of its subtitle that is one (a song search's rows:
/// "Ado • 初夏 • 3:48 • 12M plays")
fn length_of(it: &Item) -> u32 {
    if it.d > 0 { it.d } else { it.s.rsplit(" • ").map(seconds).find(|s| *s > 0).unwrap_or(0) }
}

/// How well a search row matches the ask; None when its title does not. The title: 4 the same, 3
/// the same but for what is in brackets ("Song (Live)"), 2 one in the other; the artist 3; the
/// length within 2 s 3, within 6 s 1, more than 15 s off -6.
pub fn score(it: &Item, ask: &Ask) -> Option<i32> {
    let ((a, a_all), (b, b_all)) = (norms(&ask.title), norms(&it.t));
    if a.is_empty() || b.is_empty() {
        return None;
    }
    let shorter = a.chars().count().min(b.chars().count());
    let mut sc = if a_all == b_all { 4 } else if a == b { 3 } else if shorter >= 2 && (a.contains(&b) || b.contains(&a)) { 2 } else { return None };
    let artist = norm(&ask.artist);
    if !artist.is_empty() {
        let sub = norm(&it.s);
        if sub.contains(&artist) || it.s.split(" • ").any(|p| { let p = norm(p); p.chars().count() >= 2 && artist.contains(&p) }) {
            sc += 3;
        }
    }
    let d = length_of(it);
    if ask.length_ms > 0 && d > 0 {
        let diff = (d as i64 - (ask.length_ms as i64 + 500) / 1000).abs();
        sc += match diff { 0..=2 => 3, 3..=6 => 1, 7..=15 => 0, _ => -6 };
    }
    Some(sc)
}

/// The songs worth asking for lyrics, best first (at most `n`): a score of 5 (the title, and the
/// artist or the length), or 4 (the title alone) when the ask has neither.
pub fn candidates<'a>(rows: &'a [Item], ask: &Ask, n: usize) -> Vec<&'a Item> {
    let need = if ask.artist.trim().is_empty() && ask.length_ms == 0 { 4 } else { 5 };
    let mut c: Vec<(i32, usize, &Item)> = rows.iter().enumerate()
        .filter(|(_, it)| it.k == "song" && !it.v.is_empty())
        .filter_map(|(i, it)| score(it, ask).filter(|s| *s >= need).map(|s| (s, i, it)))
        .collect();
    c.sort_by(|x, y| y.0.cmp(&x.0).then(x.1.cmp(&y.1)));
    let mut seen: Vec<&str> = vec![];
    c.into_iter().filter(|(_, _, it)| { let new = !seen.contains(&it.v.as_str()); seen.push(&it.v); new }).take(n).map(|(_, _, it)| it).collect()
}

/// What the lookup found
#[derive(Debug)]
pub enum Found {
    Timed(Item, Lyrics),
    Untimed(Item),
    None(Item),
    NoMatch,
    Error(String),
}

/// Search (`search`: the rows of a search) and ask the best songs' lyrics (`lyrics_of`: a song's
/// lyrics, None when it has none) until one has them timed (at most two songs asked).
pub fn look_up<S, L>(ask: &Ask, search: S, lyrics_of: L) -> Found
where
    S: Fn(&str) -> Result<Vec<Item>, String>,
    L: Fn(&str) -> Result<Option<Lyrics>, String>,
{
    let rows = match search(&ask.query()) {
        Ok(r) => r,
        Err(e) => return Found::Error(e),
    };
    let mut best: Option<Found> = None;
    for it in candidates(&rows, ask, 2) {
        match lyrics_of(&it.v) {
            Ok(Some(l)) if !l.lines.is_empty() => return Found::Timed(it.clone(), l),
            Ok(Some(_)) => { if !matches!(best, Some(Found::Untimed(_))) { best = Some(Found::Untimed(it.clone())) } }
            Ok(None) => { if best.is_none() { best = Some(Found::None(it.clone())) } }
            Err(e) => { if best.is_none() { best = Some(Found::Error(e)) } }
        }
    }
    best.unwrap_or(Found::NoMatch)
}

// ---- the LRC file ----------------------------------------------------------------------------

/// what marks an LRC file Nextman wrote (one it may write again)
pub const MARK: &str = "[re:Nextman]";

fn tag(v: &str) -> String {
    v.chars().map(|c| if c == '\n' || c == '\r' { ' ' } else if c == ']' { ')' } else if c == '[' { '(' } else { c }).collect::<String>().trim().to_string()
}

/// "[mm:ss.xx]"
fn stamp(ms: u32) -> String {
    format!("[{:02}:{:02}.{:02}]", ms / 60000, ms / 1000 % 60, ms % 1000 / 10)
}

/// The LRC text: UTF-8 with its byte order mark, the song's tags, Nextman's mark, a line for each
/// timed line.
pub fn lrc(ask: &Ask, l: &Lyrics) -> String {
    let mut s = String::from("\u{feff}");
    for (k, v) in [("ti", &ask.title), ("ar", &ask.artist), ("al", &ask.album)] {
        if !v.trim().is_empty() {
            s.push_str(&format!("[{k}:{}]\n", tag(v)));
        }
    }
    if ask.length_ms > 0 {
        let t = ask.length_ms / 1000;
        s.push_str(&format!("[length:{:02}:{:02}]\n", t / 60, t % 60));
    }
    s.push_str(MARK);
    s.push('\n');
    for (ms, w) in &l.lines {
        s.push_str(&stamp(*ms));
        s.push_str(&w.replace(['\r', '\n'], " "));
        s.push('\n');
    }
    s
}

/// the LRC beside `audio`
pub fn lrc_path(audio: &Path) -> PathBuf {
    audio.with_extension("lrc")
}

/// r50 (owner, 2026-12-06: "show the lyrics icon when timed lyrics is available just like how
/// original Sony does"): whether timed lyrics are beside `audio`: its LRC (.lrc, or .LRC where names
/// are told apart) with a line that starts with a time ([mm:ss] or [mm:ss.xx]), in UTF-8 or UTF-16
/// (with its byte order mark). Sony's own mark (lyrics_status, from its library's link to a lyrics
/// file, made when Sony's library takes in a song) never comes for a file written here.
pub fn timed_beside(audio: &Path) -> bool {
    use std::io::Read;
    for ext in ["lrc", "LRC"] {
        let Ok(f) = std::fs::File::open(audio.with_extension(ext)) else { continue };
        let mut b = Vec::new();
        if f.take(256 * 1024).read_to_end(&mut b).is_err() {
            continue;
        }
        return timed_text(&text_of(&b));
    }
    false
}

/// an LRC file's bytes as text (UTF-16 by its byte order mark, else UTF-8, lossily)
fn text_of(b: &[u8]) -> String {
    let utf16 = |be: bool| {
        let units: Vec<u16> = b[2..].chunks_exact(2).map(|c| if be { u16::from_be_bytes([c[0], c[1]]) } else { u16::from_le_bytes([c[0], c[1]]) }).collect();
        String::from_utf16_lossy(&units)
    };
    match b {
        [0xff, 0xfe, ..] => utf16(false),
        [0xfe, 0xff, ..] => utf16(true),
        _ => String::from_utf8_lossy(b).into_owned(),
    }
}

/// a line that starts with a time: [mm:ss] or [mm:ss.xx] (minutes and seconds in digits)
fn timed_text(t: &str) -> bool {
    t.lines().any(|l| {
        let l = l.trim_start_matches('\u{feff}').trim_start();
        let Some(rest) = l.strip_prefix('[') else { return false };
        let Some((stamp, _)) = rest.split_once(']') else { return false };
        let Some((m, sec)) = stamp.split_once(':') else { return false };
        let sec = sec.split_once('.').map_or(sec, |(a, _)| a);
        !m.is_empty() && m.bytes().all(|c| c.is_ascii_digit()) && !sec.is_empty() && sec.bytes().all(|c| c.is_ascii_digit())
    })
}

#[derive(Debug, PartialEq)]
pub enum Saved {
    Written(PathBuf),
    /// an LRC Nextman did not write is there: kept
    Exists,
    Failed(String),
}

/// Write `text` beside `audio` (through a .part file), unless an LRC Nextman did not write is there.
pub fn save(audio: &Path, text: &str) -> Saved {
    let path = lrc_path(audio);
    if let Ok(old) = std::fs::read(&path) {
        if !String::from_utf8_lossy(&old).contains(MARK) {
            return Saved::Exists;
        }
    }
    let part = audio.with_extension("lrc.part");
    match std::fs::write(&part, text.as_bytes()).and_then(|_| std::fs::rename(&part, &path)) {
        Ok(()) => Saved::Written(path),
        Err(e) => {
            let _ = std::fs::remove_file(&part);
            Saved::Failed(format!("{e}"))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn row(k: &str, t: &str, s: &str, v: &str) -> Item {
        Item { k: k.into(), t: t.into(), s: s.into(), v: v.into(), ..Default::default() }
    }
    fn ask(title: &str, artist: &str, ms: u32) -> Ask {
        Ask { id: "a1".into(), title: title.into(), artist: artist.into(), album: "Album".into(), length_ms: ms, entry: 0 }
    }
    fn timed(lines: &[(u32, &str)]) -> Lyrics {
        Lyrics { text: lines.iter().map(|l| l.1).collect::<Vec<_>>().join("\n"), source: "Source: X".into(), lines: lines.iter().map(|(t, w)| (*t, w.to_string())).collect() }
    }

    #[test]
    fn the_ask_from_the_command() {
        let a = Ask::from_lines(&["x1!", " Song A ", "Artist", "Album", "228000.0", "1252"]).unwrap();
        assert_eq!(a, Ask { id: "x1".into(), title: "Song A".into(), artist: "Artist".into(), album: "Album".into(), length_ms: 228000, entry: 1252 });
        assert_eq!(Ask::from_lines(&["x1", "T", "", "", "", "-3"]).unwrap().entry, 0);
        assert_eq!(Ask::from_lines(&["x1", "T", "", "", "", "12x"]).unwrap().entry, 0);
        assert_eq!(a.query(), "Song A Artist");
        assert_eq!(Ask::from_lines(&["x1", "T", "", "", "nan"]).unwrap().length_ms, 0);
        assert!(Ask::from_lines(&["", "T"]).is_none());
        assert!(Ask::from_lines(&["x1", " "]).is_none());
        assert_eq!(Ask::from_lines(&["x1", "T"]).unwrap().query(), "T");
    }

    #[test]
    fn timed_lyrics_beside_a_song() {
        let dir = std::env::temp_dir().join(format!("sonylrc-timed-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let song = dir.join("01 Song.flac");
        assert!(!timed_beside(&song));                                     // no LRC
        let lrc = dir.join("01 Song.lrc");
        std::fs::write(&lrc, "\u{feff}[ti:Song]\n[ar:Artist]\n[length:03:48]\nwords\n").unwrap();
        assert!(!timed_beside(&song));                                     // tags and words only
        std::fs::write(&lrc, "[ti:Song]\n[00:12.34]first line\n").unwrap();
        assert!(timed_beside(&song));
        std::fs::write(&lrc, "\u{feff}[01:02]a line\n").unwrap();
        assert!(timed_beside(&song));
        let mut le = vec![0xff, 0xfe];
        le.extend("[ti:x]\n[00:01.00]one\n".encode_utf16().flat_map(|u| u.to_le_bytes()));
        std::fs::write(&lrc, &le).unwrap();
        assert!(timed_beside(&song));
        let mut be = vec![0xfe, 0xff];
        be.extend("[00:01.00]one\n".encode_utf16().flat_map(|u| u.to_be_bytes()));
        std::fs::write(&lrc, &be).unwrap();
        assert!(timed_beside(&song));
        std::fs::write(&lrc, "[ab:cd]x\n[1:]y\n[:12]z\n[12:34\n").unwrap();
        assert!(!timed_beside(&song));                                     // not times
        assert!(!timed_beside(&dir.join("02 Other.flac")));                // another song's
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn names_compared() {
        assert_eq!(norm("Song A (feat. B)"), "songa");
        assert_eq!(norm("ＳＯＮＧ　Ａ！"), "songa");
        assert_eq!(norm("初夏"), "初夏");
        assert_eq!(norm("[Alexandros]"), "alexandros");
        assert_eq!(norm("夜に駆ける「Remastered」"), "夜に駆ける");
        assert_eq!(seconds("3:48"), 228);
        assert_eq!(seconds("1:02:03"), 3723);
        assert_eq!(seconds("Ado"), 0);
        assert_eq!(seconds("3:"), 0);
        // the library's song and the screen's
        assert!(same_song("初夏", "初夏"));
        assert!(same_song(" Song A ", "ＳＯＮＧ　Ａ"));
        assert!(!same_song("Song A (Instrumental)", "Song A"));
        assert!(!same_song("Song B", "Song A"));
        assert!(!same_song("", ""));
        assert!(!same_song("!!", "?"));
        assert!(same_song("!!", "!!"));
    }

    #[test]
    fn the_best_song_by_title_artist_and_length() {
        let rows = vec![
            row("video", "Song A", "Artist • 10M views", "vid0"),
            row("song", "Song A (Live)", "Song • Artist • Live Album • 5:10", "v1"),
            row("song", "Song A", "Song • Artist • Album • 3:48", "v2"),
            row("song", "Song A", "Song • Someone Else • Other • 2:01", "v3"),
            row("song", "Song B", "Song • Artist • Album • 3:48", "v4"),
        ];
        let a = ask("Song A", "Artist", 228_400);
        let c: Vec<&str> = candidates(&rows, &a, 2).iter().map(|i| i.v.as_str()).collect();
        assert_eq!(c, vec!["v2"]);   // (v1: 5:10 is not this one; v3: another artist, another length)
        // without the length, the live one too (the title contains it, the artist matches)
        let c: Vec<&str> = candidates(&rows, &ask("Song A", "Artist", 0), 2).iter().map(|i| i.v.as_str()).collect();
        assert_eq!(c, vec!["v2", "v1"]);
        // a title alone: only when the ask has nothing else
        let c: Vec<&str> = candidates(&rows, &ask("Song B", "", 0), 2).iter().map(|i| i.v.as_str()).collect();
        assert_eq!(c, vec!["v4"]);
        assert!(candidates(&rows, &ask("Unknown", "Artist", 228_000), 2).is_empty());
        // a song search's rows: the length before the plays
        let r = row("song", "Song A", "Artist • Album • 3:48 • 2.7B plays", "v5");
        assert_eq!(score(&r, &a), Some(4 + 3 + 3));
        assert_eq!(score(&row("song", "Song A", "Cover Band • Hits • 5:10 • 3K plays", "v6"), &a), Some(4 - 6));
        // the row's own length
        let mut r = row("song", "初夏", "Ado • 初夏", "v9");
        r.d = 229;
        assert_eq!(score(&r, &ask("初夏", "Ado", 228_000)), Some(4 + 3 + 3));
    }

    #[test]
    fn looked_up_until_timed() {
        let rows = vec![row("song", "Song A", "Song • Artist • 3:48", "v1"), row("song", "Song A", "Song • Artist • 3:47", "v2")];
        let a = ask("Song A", "Artist", 228_000);
        let asked = std::cell::RefCell::new(vec![]);
        let f = look_up(&a, |q| { assert_eq!(q, "Song A Artist"); Ok(rows.clone()) }, |v| {
            asked.borrow_mut().push(v.to_string());
            Ok(if v == "v1" { Some(Lyrics { text: "words".into(), source: String::new(), lines: vec![] }) } else { Some(timed(&[(1000, "one")])) })
        });
        assert!(matches!(f, Found::Timed(ref it, _) if it.v == "v2"));
        assert_eq!(*asked.borrow(), vec!["v1", "v2"]);
        // untimed only; none; no match; YouTube did not answer
        assert!(matches!(look_up(&a, |_| Ok(rows.clone()), |_| Ok(Some(Lyrics { text: "w".into(), source: String::new(), lines: vec![] }))), Found::Untimed(_)));
        assert!(matches!(look_up(&a, |_| Ok(rows.clone()), |_| Ok(None)), Found::None(_)));
        assert!(matches!(look_up(&a, |_| Ok(vec![]), |_| Ok(None)), Found::NoMatch));
        assert!(matches!(look_up(&a, |_| Err("search: down".into()), |_| Ok(None)), Found::Error(ref e) if e == "search: down"));
        assert!(matches!(look_up(&a, |_| Ok(rows.clone()), |_| Err("next: down".into())), Found::Error(ref e) if e == "next: down"));
    }

    #[test]
    fn the_lrc_text() {
        let l = timed(&[(0, "♪"), (12_340, "first line"), (75_005, "second\nline")]);
        let t = lrc(&ask("Song [A]", "Artist", 228_400), &l);
        assert_eq!(t, "\u{feff}[ti:Song (A)]\n[ar:Artist]\n[al:Album]\n[length:03:48]\n[re:Nextman]\n[00:00.00]♪\n[00:12.34]first line\n[01:15.00]second line\n");
        assert_eq!(stamp(3_600_000 + 61_990), "[61:01.99]");
    }

    #[test]
    fn the_file_beside_the_song_and_kept_when_not_ours() {
        let dir = std::env::temp_dir().join(format!("netplay-sonylrc-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let music = dir.join("contents/MUSIC/Artist");
        std::fs::create_dir_all(&music).unwrap();
        let song = music.join("01 Song A.flac");
        std::fs::write(&song, b"fLaC").unwrap();
        let other = music.join("02 Song B.mp3");
        std::fs::write(&other, b"ID3").unwrap();

        let text = lrc(&ask("Song A", "Artist", 1000), &timed(&[(500, "la")]));
        assert_eq!(save(&song, &text), Saved::Written(music.join("01 Song A.lrc")));
        assert_eq!(std::fs::read_to_string(music.join("01 Song A.lrc")).unwrap(), text);
        assert!(!music.join("01 Song A.lrc.part").exists());
        // ours again: written again
        let text2 = lrc(&ask("Song A", "Artist", 1000), &timed(&[(700, "la la")]));
        assert_eq!(save(&song, &text2), Saved::Written(music.join("01 Song A.lrc")));
        assert_eq!(std::fs::read_to_string(music.join("01 Song A.lrc")).unwrap(), text2);
        // someone else's: kept
        std::fs::write(music.join("02 Song B.lrc"), "[00:01.00]mine\n").unwrap();
        assert_eq!(save(&other, &text), Saved::Exists);
        assert_eq!(std::fs::read_to_string(music.join("02 Song B.lrc")).unwrap(), "[00:01.00]mine\n");
        let _ = std::fs::remove_dir_all(&dir);
    }
}

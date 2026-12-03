//! Signed-out YouTube Music: the page layout from music.youtube.com's own web client (WEB_REMIX),
//! flattened into sections of rows for the player's Sony-style lists, and the audio stream from
//! the visionOS client, which answers with plain stream URLs (no JavaScript, no PO token).
//!
//! No account, no cookies: what a signed-out browser sees.

use crate::{auth, jsc};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::SeqCst};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const MUSIC_API: &str = "https://music.youtube.com/youtubei/v1/";
const PLAYER_API: &str = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false";
const WEB_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36";
const WEB_REMIX_VERSION: &str = "1.20260707.12.00";
pub const VISION_UA: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15";

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub struct Item {
    /// song, video, album, single, ep, playlist, artist, profile, episode, podcast, other
    pub k: String,
    pub t: String,
    pub s: String,
    /// artwork URL (largest offered, capped later by `art_url`)
    pub th: String,
    /// a playable track
    #[serde(skip_serializing_if = "String::is_empty")]
    pub v: String,
    /// a page (album MPREb_, playlist VL.., artist UC..)
    #[serde(skip_serializing_if = "String::is_empty")]
    pub b: String,
    /// seconds, when the row says ("3:45")
    #[serde(skip_serializing_if = "is_zero")]
    pub d: u32,
    /// r41: YouTube Music's kind of track, its musicVideoType without "MUSIC_VIDEO_TYPE_": ATV (a
    /// song's audio track, with its album's art), OMV or UGC (a music video), "" when the row does
    /// not say; for telling a song's versions apart in Up next (one_per_song). Not sent to the QML
    /// and not kept in the library.
    #[serde(skip)]
    pub vt: String,
}

fn is_zero(v: &u32) -> bool {
    *v == 0
}

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct Section {
    pub title: String,
    pub items: Vec<Item>,
    /// r41: an artist page's shelf that shows only part of its list (Albums, Singles & EPs: the
    /// latest 10): its "More", the artist's discography page, as "browseId params" for
    /// `page ID more ARG` (Client::more); "" for every other section
    #[serde(skip_serializing_if = "String::is_empty")]
    pub more: String,
}

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct Page {
    pub title: String,
    pub subtitle: String,
    pub th: String,
    pub sections: Vec<Section>,
    /// r41: an album, single or EP page's artist, from its header's link to the artist
    /// (header_artist), for its tracks, whose rows name none; not sent to the QML
    #[serde(skip)]
    pub artist: String,
}

pub struct Client {
    agent: ureq::Agent,
    pub gl: String,
    /// r36: YouTube's language for its own text (section titles, error reasons): Sony's language,
    /// from the QML ("lang"): en, ja or zh-TW
    pub hl: Mutex<String>,
    /// the owner's signed-in session (pairing page), if any
    pub session: Mutex<Option<auth::Session>>,
    /// the signed-in account's name, once YouTube confirmed it (shown on the Walkman only)
    pub account: Mutex<String>,
    /// r45: YouTube refused the session since it last confirmed the account (its account menu said
    /// signed out, or a signed-in stream was refused): the sign-in page is offered again
    pub refused: std::sync::atomic::AtomicBool,
    /// the session's ids from YouTube's signed-in answers (auth.rs Ids)
    ids: Mutex<auth::Ids>,
    player: Mutex<(String, Option<Instant>)>,
    /// r45: YouTube Music's web client (stream_web) this sign-in: not asked (web_off), 256 kbps
    /// came from it (web_proven), songs in a row without 256 kbps (web_misses)
    web_off: AtomicBool,
    web_proven: AtomicBool,
    web_misses: AtomicU32,
}

/// r45: YouTube's bot check ("Sign in to confirm you're not a bot") in a playability reason. YouTube
/// writes the reason in the language asked for (hl: the Walkman's): on a Walkman in Chinese it is
/// "登入帳戶以確認你不是機器人", which the English test alone missed (no 15-minute pause, no
/// sign-in message). Not the age check ("Sign in to confirm your age").
pub fn is_bot_reason(reason: &str) -> bool {
    reason.to_lowercase().contains("not a bot") || reason.contains("機器人") || reason.contains("ボット")
}

/// r43: the most a YouTube (Music) request takes, answer included
pub const API_DEADLINE: Duration = Duration::from_secs(45);

/// Said when the prepared player is missing or out of date (YouTube changed its player code).
pub const NEED_PREPARE: &str = "YouTube updated its player. Open YouTube Music \u{25b8} Sign in on the Walkman, then the page it shows on your phone or computer, to refresh it.";
const TV_COBALT_UA: &str = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/25.lts.30.1034943-gold (unlike Gecko), Unknown_TV_Unknown_0/Unknown (Unknown, Unknown)";
/// yt-dlp's `tv_samsung` client (yt-dlp PR 17723, 2026-10): YouTube answers a TV client that does
/// not say which device it runs on with "The page needs to be reloaded."
const TV_SAMSUNG_UA: &str = "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1";

/// a=b&c=d decoding for signatureCipher
fn form_decode(s: &str) -> Vec<(String, String)> {
    s.split('&').filter_map(|kv| kv.split_once('=')).map(|(k, v)| (pct_decode(k), pct_decode(v))).collect()
}
pub fn pct_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'+' => { out.push(b' '); i += 1; }
            b'%' if i + 2 < b.len() => {
                match u8::from_str_radix(std::str::from_utf8(&b[i + 1..i + 3]).unwrap_or("zz"), 16) {
                    Ok(v) => { out.push(v); i += 3; }
                    Err(_) => { out.push(b'%'); i += 1; }
                }
            }
            c => { out.push(c); i += 1; }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}
pub fn pct_encode(s: &str) -> String {
    s.bytes().map(|c| match c {
        b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (c as char).to_string(),
        _ => format!("%{c:02X}"),
    }).collect()
}
/// The value of query parameter `key` in `url`, and the url with it replaced by `new`.
fn query_param(url: &str, key: &str) -> Option<String> {
    let q = url.split_once('?')?.1;
    q.split('&').find_map(|kv| kv.split_once('=').filter(|(k, _)| *k == key).map(|(_, v)| pct_decode(v)))
}
fn replace_param(url: &str, key: &str, new: &str) -> String {
    let Some((base, q)) = url.split_once('?') else { return url.to_string() };
    let parts: Vec<String> = q.split('&').map(|kv| match kv.split_once('=') {
        Some((k, _)) if k == key => format!("{k}={}", pct_encode(new)),
        _ => kv.to_string(),
    }).collect();
    format!("{base}?{}", parts.join("&"))
}

fn runs(v: &Value) -> String {
    if let Some(s) = v.get("simpleText").and_then(Value::as_str) {
        return s.to_string();
    }
    v.get("runs")
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(|r| r.get("text").and_then(Value::as_str)).collect::<String>())
        .unwrap_or_default()
}

fn biggest_thumb(v: &Value) -> String {
    // thumbnails: [{url,width,height}, ...], smallest first
    let list = v
        .pointer("/musicThumbnailRenderer/thumbnail/thumbnails")
        .or_else(|| v.pointer("/thumbnail/thumbnails"))
        .or_else(|| v.get("thumbnails"))
        .and_then(Value::as_array);
    list.and_then(|a| a.last())
        .and_then(|t| t.get("url"))
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string()
}

/// A Googleusercontent artwork URL resized to `px` square (YouTube Music's own `=wN-hN` suffix);
/// video thumbnails (i.ytimg.com) are left as they are.
pub fn art_url(url: &str, px: u32) -> String {
    if url.contains("googleusercontent.com") || url.contains("ggpht.com") {
        if let Some(i) = url.rfind('=') {
            return format!("{}=w{}-h{}-l90-rj", &url[..i], px, px);
        }
    }
    // r45: a video's thumbnail at YouTube's standard size for where it shows (a row: 320x180,
    // mqdefault; Now Playing: 480x360, hqdefault), not the largest offered (up to 1280x720): kept in
    // /tmp (the Walkman's memory) and decoded by Sony's app, which grew with them (owner's report)
    if let Some(i) = url.find("i.ytimg.com/vi") {
        let parts: Vec<&str> = url[i..].split('?').next().unwrap_or("").split('/').collect();
        if parts.len() >= 4 && (parts[1] == "vi" || parts[1] == "vi_webp") && !parts[2].is_empty() {
            return format!("https://i.ytimg.com/vi/{}/{}", parts[2], if px <= 200 { "mqdefault.jpg" } else { "hqdefault.jpg" });
        }
    }
    url.to_string()
}

fn parse_duration(s: &str) -> u32 {
    let mut total = 0u32;
    let mut seen = false;
    for part in s.trim().split(':') {
        match part.parse::<u32>() {
            Ok(n) => {
                total = total * 60 + n;
                seen = true
            }
            Err(_) => return 0,
        }
    }
    if seen {
        total
    } else {
        0
    }
}

/// The kind YouTube writes first in a row's subtitle ("Single • 2026"), and r41: in the languages it
/// answers Sony's in (Traditional Chinese, Japanese; read from its answers, 2026-11-30) and in
/// Simplified Chinese and Korean, as the counts already are (player.rs is_count). r40 knew English
/// only, and an album page's "單曲 • 2026年" gave the artist 單曲.
const KIND_WORDS: &[(&str, &str)] = &[
    ("song", "song"), ("曲", "song"), ("歌曲", "song"), ("노래", "song"),
    ("video", "video"), ("動画", "video"), ("影片", "video"), ("视频", "video"), ("視頻", "video"), ("동영상", "video"),
    ("album", "album"), ("專輯", "album"), ("专辑", "album"), ("アルバム", "album"), ("앨범", "album"),
    ("single", "single"), ("單曲", "single"), ("单曲", "single"), ("シングル", "single"), ("싱글", "single"),
    ("ep", "ep"), ("迷你專輯", "ep"), ("迷你专辑", "ep"), ("ミニアルバム", "ep"), ("미니 앨범", "ep"), ("미니앨범", "ep"),
    ("playlist", "playlist"), ("播放清單", "playlist"), ("播放列表", "playlist"), ("歌单", "playlist"), ("プレイリスト", "playlist"),
    ("플레이리스트", "playlist"), ("chart", "playlist"), ("排行榜", "playlist"), ("チャート", "playlist"), ("차트", "playlist"),
    ("artist", "artist"), ("藝人", "artist"), ("艺人", "artist"), ("演出者", "artist"), ("アーティスト", "artist"), ("아티스트", "artist"),
    ("profile", "profile"), ("個人資料", "profile"), ("个人资料", "profile"), ("プロフィール", "profile"), ("프로필", "profile"),
    ("episode", "episode"), ("單集", "episode"), ("单集", "episode"), ("エピソード", "episode"), ("에피소드", "episode"),
    ("podcast", "podcast"), ("ポッドキャスト", "podcast"), ("播客", "podcast"), ("팟캐스트", "podcast"),
];

/// r41: a subtitle part that is a row's kind ("Single", "單曲", "シングル", …): its kind
pub fn kind_word(part: &str) -> Option<&'static str> {
    let l = part.trim().to_lowercase();
    KIND_WORDS.iter().find(|(w, _)| *w == l).map(|(_, k)| *k)
}

/// r41: a subtitle part that is a release year ("2026", "2026年", "2026년")
pub fn is_year(part: &str) -> bool {
    let y = part.trim().trim_end_matches(['年', '년']).trim_end();
    y.len() == 4 && y.chars().all(|c| c.is_ascii_digit()) && (y.starts_with("19") || y.starts_with("20"))
}

fn kind_of(subtitle: &str, video: &str, browse: &str) -> String {
    let k = kind_word(subtitle.split(" • ").next().unwrap_or("")).unwrap_or("");
    if !k.is_empty() {
        return k.into();
    }
    if !video.is_empty() {
        return "song".into();
    }
    if browse.starts_with("MPREb_") {
        "album".into()
    } else if browse.starts_with("VL") || browse.starts_with("PL") || browse.starts_with("RDCLAK") {
        "playlist".into()
    } else if browse.starts_with("UC") {
        "artist".into()
    } else {
        "other".into()
    }
}

fn str_at(v: &Value, ptr: &str) -> String {
    v.pointer(ptr).and_then(Value::as_str).unwrap_or_default().to_string()
}

/// One row from any of the item renderers YouTube Music uses; None for a row with nothing to open.
fn item_from(key: &str, r: &Value) -> Option<Item> {
    let mut it = Item::default();
    match key {
        "musicResponsiveListItemRenderer" => {
            let cols: Vec<String> = r
                .get("flexColumns")
                .and_then(Value::as_array)
                .map(|a| a.iter().map(|c| runs(&c["musicResponsiveListItemFlexColumnRenderer"]["text"])).collect())
                .unwrap_or_default();
            it.t = cols.first().cloned().unwrap_or_default();
            it.s = cols.iter().skip(1).filter(|c| !c.is_empty()).cloned().collect::<Vec<_>>().join(" • ");
            if let Some(fixed) = r.get("fixedColumns").and_then(Value::as_array) {
                if let Some(c) = fixed.first() {
                    it.d = parse_duration(&runs(&c["musicResponsiveListItemFixedColumnRenderer"]["text"]));
                }
            }
            it.v = str_at(r, "/playlistItemData/videoId");
            if it.v.is_empty() {
                it.v = str_at(r, "/overlay/musicItemThumbnailOverlayRenderer/content/musicPlayButtonRenderer/playNavigationEndpoint/watchEndpoint/videoId");
            }
            it.b = str_at(r, "/navigationEndpoint/browseEndpoint/browseId");
            it.th = biggest_thumb(&r["thumbnail"]);
        }
        "musicTwoRowItemRenderer" => {
            it.t = runs(&r["title"]);
            it.s = runs(&r["subtitle"]);
            it.v = str_at(r, "/navigationEndpoint/watchEndpoint/videoId");
            it.b = str_at(r, "/navigationEndpoint/browseEndpoint/browseId");
            it.th = biggest_thumb(&r["thumbnailRenderer"]);
        }
        "musicCardShelfRenderer" => {
            it.t = runs(&r["title"]);
            it.s = runs(&r["subtitle"]);
            it.v = str_at(r, "/onTap/watchEndpoint/videoId");
            if it.v.is_empty() {
                it.v = str_at(r, "/title/runs/0/navigationEndpoint/watchEndpoint/videoId");
            }
            it.b = str_at(r, "/onTap/browseEndpoint/browseId");
            if it.b.is_empty() {
                it.b = str_at(r, "/title/runs/0/navigationEndpoint/browseEndpoint/browseId");
            }
            it.th = biggest_thumb(&r["thumbnail"]);
        }
        "playlistPanelVideoRenderer" => {
            it.t = runs(&r["title"]);
            it.s = runs(&r["longBylineText"]);
            if it.s.is_empty() {
                it.s = runs(&r["shortBylineText"]);
            }
            it.v = str_at(r, "/videoId");
            it.d = parse_duration(&runs(&r["lengthText"]));
            it.th = biggest_thumb(&r["thumbnail"]);
        }
        _ => return None,
    }
    if it.t.is_empty() || (it.v.is_empty() && it.b.is_empty()) {
        return None;
    }
    it.vt = video_type(r);
    it.k = kind_of(&it.s, &it.v, &it.b);
    if it.k == "song" || it.k == "video" || it.k == "episode" {
        it.b.clear(); // a track row opens nothing; it plays
    }
    Some(it)
}

const SECTION_KEYS: [&str; 6] = [
    "musicCarouselShelfRenderer",
    "musicShelfRenderer",
    "musicPlaylistShelfRenderer",
    "itemSectionRenderer",
    "gridRenderer",
    "playlistPanelRenderer",
];
const ITEM_KEYS: [&str; 4] = [
    "musicResponsiveListItemRenderer",
    "musicTwoRowItemRenderer",
    "musicCardShelfRenderer",
    "playlistPanelVideoRenderer",
];

fn section_title(key: &str, r: &Value) -> String {
    match key {
        "musicCarouselShelfRenderer" => runs(&r["header"]["musicCarouselShelfBasicHeaderRenderer"]["title"]),
        "gridRenderer" => runs(&r["header"]["gridHeaderRenderer"]["title"]),
        _ => runs(&r["title"]),
    }
}

/// r41: a row's musicVideoType (ATV, OMV, UGC, …), where the renderers keep it: a queue row's own
/// endpoint, a list row's play button or title, a card's tap
fn video_type(r: &Value) -> String {
    const CONFIG: &str = "/watchEndpoint/watchEndpointMusicSupportedConfigs/watchEndpointMusicConfig/musicVideoType";
    ["/navigationEndpoint", "/overlay/musicItemThumbnailOverlayRenderer/content/musicPlayButtonRenderer/playNavigationEndpoint",
     "/flexColumns/0/musicResponsiveListItemFlexColumnRenderer/text/runs/0/navigationEndpoint", "/onTap"]
        .iter()
        .map(|p| str_at(r, &format!("{p}{CONFIG}")))
        .find(|t| !t.is_empty())
        .map(|t| t.trim_start_matches("MUSIC_VIDEO_TYPE_").to_string())
        .unwrap_or_default()
}

/// r41: the "More" of an artist page's Albums or Singles & EPs shelf (its title links to the same
/// page): the artist's discography (browseId MPAD + the channel, MUSIC_PAGE_TYPE_ARTIST_DISCOGRAPHY),
/// as "browseId params". Other shelves' "More" (a playlist of the videos, the artist's other pages)
/// is not offered.
fn shelf_more(r: &Value) -> String {
    let h = &r["header"]["musicCarouselShelfBasicHeaderRenderer"];
    for p in ["/moreContentButton/buttonRenderer/navigationEndpoint/browseEndpoint", "/title/runs/0/navigationEndpoint/browseEndpoint"] {
        let Some(e) = h.pointer(p) else { continue };
        let id = str_at(e, "/browseId");
        let discography = str_at(e, "/browseEndpointContextSupportedConfigs/browseEndpointContextMusicConfig/pageType") == "MUSIC_PAGE_TYPE_ARTIST_DISCOGRAPHY";
        if id.starts_with("MPAD") || (discography && !id.is_empty()) {
            let params = str_at(e, "/params");
            return if params.is_empty() { id } else { format!("{id} {params}") };
        }
    }
    String::new()
}

/// r41: one queue row of a playlistPanelVideoWrapperRenderer, YouTube Music's entry for a song it
/// has both as a song and as a music video (its primaryRenderer and a counterpart, the other
/// version): the song (ATV) when either is, else the primary. Before r41 both were walked into, and
/// Up next showed the song twice.
fn wrapped_item(w: &Value) -> Option<Item> {
    let primary = w.pointer("/primaryRenderer/playlistPanelVideoRenderer").and_then(|r| item_from("playlistPanelVideoRenderer", r));
    let others = w.get("counterpart").and_then(Value::as_array).into_iter().flatten()
        .filter_map(|c| c.pointer("/counterpartRenderer/playlistPanelVideoRenderer"))
        .filter_map(|r| item_from("playlistPanelVideoRenderer", r));
    let all: Vec<Item> = primary.into_iter().chain(others).collect();
    all.iter().position(|i| i.vt == "ATV").or(if all.is_empty() { None } else { Some(0) }).map(|i| all[i].clone())
}

/// Walk the response: every section renderer opens a section, every item renderer adds a row to the
/// innermost open section. Untitled neighbours (search puts each result in its own) are merged.
fn walk(v: &Value, out: &mut Vec<Section>, cur: &mut Option<usize>) {
    match v {
        Value::Object(m) => {
            for (k, child) in m {
                if k == "playlistPanelVideoWrapperRenderer" {
                    if let Some(it) = wrapped_item(child) {
                        let idx = match *cur {
                            Some(i) => i,
                            None => {
                                out.push(Section::default());
                                out.len() - 1
                            }
                        };
                        out[idx].items.push(it);
                    }
                    continue;
                }
                if ITEM_KEYS.contains(&k.as_str()) {
                    if let Some(it) = item_from(k, child) {
                        let idx = match *cur {
                            Some(i) => i,
                            None => {
                                out.push(Section::default());
                                out.len() - 1
                            }
                        };
                        if k == "musicCardShelfRenderer" {
                            // the top search result, then its own "contents" rows
                            out[idx].items.push(it);
                            if let Some(c) = child.get("contents") {
                                walk(c, out, cur);
                            }
                            continue;
                        }
                        out[idx].items.push(it);
                    }
                    continue;
                }
                if SECTION_KEYS.contains(&k.as_str()) {
                    let title = section_title(k, child);
                    let reuse = match (out.last(), title.is_empty()) {
                        (Some(last), true) if last.title.is_empty() => Some(out.len() - 1),
                        _ => None,
                    };
                    let more = if k == "musicCarouselShelfRenderer" { shelf_more(child) } else { String::new() };
                    let idx = reuse.unwrap_or_else(|| {
                        out.push(Section { title, items: vec![], more });
                        out.len() - 1
                    });
                    let mut inner = Some(idx);
                    for (ck, cv) in child.as_object().into_iter().flatten() {
                        if ck == "header" || ck == "title" {
                            continue;
                        }
                        walk(cv, out, &mut inner);
                    }
                    continue;
                }
                walk(child, out, cur);
            }
        }
        Value::Array(a) => {
            for x in a {
                walk(x, out, cur);
            }
        }
        _ => {}
    }
}

/// r41: an album, single or EP page's artist: its header's runs that link to an artist's channel
/// (straplineTextOne on today's pages, "Ado"; the subtitle on older ones, "Single • Ado • 2026"),
/// from the first to the last ("A & B"); "" when none links to an artist (a playlist's owner is a
/// user channel). The subtitle's other parts are the kind and the year, never the artist.
fn header_artist(h: &Value) -> String {
    let is_artist = |r: &Value| {
        let e = &r["navigationEndpoint"]["browseEndpoint"];
        let page = str_at(e, "/browseEndpointContextSupportedConfigs/browseEndpointContextMusicConfig/pageType");
        page == "MUSIC_PAGE_TYPE_ARTIST" || (page.is_empty() && str_at(e, "/browseId").starts_with("UC"))
    };
    for key in ["straplineTextOne", "subtitle"] {
        let Some(runs) = h.pointer(&format!("/{key}/runs")).and_then(Value::as_array) else { continue };
        if let (Some(first), Some(last)) = (runs.iter().position(is_artist), runs.iter().rposition(is_artist)) {
            return runs[first..=last].iter().filter_map(|r| r["text"].as_str()).collect::<String>().trim().to_string();
        }
    }
    String::new()
}

pub(crate) fn page_from(resp: &Value) -> Page {
    let mut page = Page::default();
    let mut cur = None;
    walk(resp, &mut page.sections, &mut cur);
    page.sections.retain(|s| !s.items.is_empty());
    // album / playlist / artist header
    for p in [
        "/contents/twoColumnBrowseResultsRenderer/tabs/0/tabRenderer/content/sectionListRenderer/contents/0/musicResponsiveHeaderRenderer",
        "/header/musicImmersiveHeaderRenderer",
        "/header/musicVisualHeaderRenderer",
        "/header/musicDetailHeaderRenderer",
        "/header/musicEditablePlaylistDetailHeaderRenderer/header/musicResponsiveHeaderRenderer",
    ] {
        if let Some(h) = resp.pointer(p) {
            page.title = runs(&h["title"]);
            page.subtitle = [runs(&h["subtitle"]), runs(&h["straplineTextOne"]), runs(&h["secondSubtitle"])]
                .into_iter()
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join(" • ");
            page.th = biggest_thumb(&h["thumbnail"]);
            if page.th.is_empty() {
                page.th = biggest_thumb(&h["foregroundThumbnail"]);
            }
            page.artist = header_artist(h);
            break;
        }
    }
    page
}

// ---- r41: an artist's whole discography (an artist page's "More") ----------------------------

/// Answers asked for one list: the discography page, then up to 4 continuations
const MORE_PARTS: usize = 5;
/// Rows kept at most (a continuation brings about 100)
const MORE_ROWS: usize = 500;
/// No continuation is asked for after this (the QML waits 30 s for a page, artwork included)
const MORE_TIME: Duration = Duration::from_secs(10);

/// The token for the next part of a discography grid: the grid's nextContinuationData (in the
/// first answer, gridRenderer; in later ones, continuationContents.gridContinuation), or a
/// continuationItemRenderer's command at the end of its items (YouTube's newer form). The chips
/// over the grid carry reloadContinuationData (Albums / Singles & EPs), which is not followed.
fn grid_continuation(v: &Value) -> Option<String> {
    fn grid<'a>(v: &'a Value) -> Option<&'a Value> {
        match v {
            Value::Object(m) => m.get("gridRenderer").or_else(|| m.get("gridContinuation")).or_else(|| m.values().find_map(grid)),
            Value::Array(a) => a.iter().find_map(grid),
            _ => None,
        }
    }
    let g = grid(v)?;
    let next = str_at(g, "/continuations/0/nextContinuationData/continuation");
    if !next.is_empty() {
        return Some(next);
    }
    let last = g.get("items").and_then(Value::as_array).and_then(|a| a.last())?;
    let token = str_at(last, "/continuationItemRenderer/continuationEndpoint/continuationCommand/token");
    if token.is_empty() { None } else { Some(token) }
}

/// One answer's rows added to `rows` (a row already there, by its page or track, is not added
/// again); the token for the next part, if any
fn more_rows(rows: &mut Vec<Item>, v: &Value) -> Option<String> {
    let mut sections = vec![];
    walk(v, &mut sections, &mut None);
    for it in sections.into_iter().flat_map(|s| s.items) {
        if rows.len() < MORE_ROWS && !rows.iter().any(|r| r.b == it.b && r.v == it.v) {
            rows.push(it);
        }
    }
    grid_continuation(v)
}

/// The discography as one page: its rows in one untitled section (the QML titles it with the
/// shelf's title)
fn more_page(rows: Vec<Item>) -> Page {
    Page { sections: vec![Section { title: String::new(), items: rows, more: String::new() }], ..Default::default() }
}

// ---- r41: one row per song in Up next ---------------------------------------------------------
//
// YouTube Music's queues can hold a song twice: its audio track (ATV, "Blinding Lights", with the
// album's art) and its music video (OMV or UGC, "Blinding Lights (Official Video)"), side by side
// in a signed-in queue (playlistPanelVideoWrapperRenderer, see wrapped_item) or from two radios (a
// queue of songs that Autoplay continues from a video). Two rows are the same song when the
// artist and the title agree once case, width, punctuation and decorations ("(Official Video)",
// "[MV]", "(Lyrics)", "- Audio", "ft." for "feat.") are left out, and their lengths agree: within
// 5 s for two versions of the same kind (two songs, two videos: different lengths are different
// recordings) and within 45 s or 30% for a video beside its song (videos add an intro or an
// ending). Live, remix, acoustic or other versions keep their own titles and stay apart, and so do
// artists written differently (another language, a channel's name).

/// What tells two rows apart as songs (song_of)
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Song {
    title: String,
    artist: String,
    d: u32,
    /// Some(true) a music video, Some(false) a song's audio track, None not known
    video: Option<bool>,
}

/// The words that make a bracketed or " - " separated part of a title a decoration (removed,
/// longest first, the part is a decoration when nothing is left)
const DECORATIONS: &[&str] = &["ミュージック・ビデオ", "ミュージックビデオ", "music video", "lyric video", "videoclip", "visualizer",
    "visualiser", "official", "officiel", "oficial", "lyrics", "lyric", "audio", "video", "music", "with", "m/v", "mv", "pv",
    "hd", "hq", "4k", "公式", "官方", "完整版", "高畫質", "高画質", "高清", "動態歌詞", "动态歌词", "歌詞", "歌词", "ビデオ"];

fn is_decoration(part: &str) -> bool {
    let mut rest = part.to_lowercase();
    for w in DECORATIONS {
        rest = rest.replace(w, " ");
    }
    !rest.chars().any(char::is_alphanumeric)
}

/// Lower case, full-width forms as ASCII
fn fold(s: &str) -> String {
    s.chars()
        .map(|c| match c {
            '\u{ff01}'..='\u{ff5e}' => char::from_u32(c as u32 - 0xfee0).unwrap_or(c),
            '\u{3000}' => ' ',
            _ => c,
        })
        .collect::<String>()
        .to_lowercase()
}

/// Only the letters and digits, "ft"/"featuring" read as "feat"
fn letters(s: &str) -> String {
    s.split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(|w| if w == "ft" || w == "featuring" { "feat" } else { w })
        .collect()
}

/// A title without its decorations and the artist's name before it ("The Weeknd - …"); whether a
/// decoration was there (a music video's title)
fn song_title(title: &str, artist: &str) -> (String, bool) {
    let mut t = fold(title);
    let a = letters(&fold(artist));
    for sep in [" - ", " – ", " — "] {
        if let Some((head, tail)) = t.split_once(sep) {
            if !a.is_empty() && letters(head) == a {
                t = tail.to_string();
                break;
            }
        }
    }
    let mut decorated = false;
    // bracketed parts: (…) […] 【…】
    let mut out = String::new();
    let mut rest = t.as_str();
    while let Some(open) = rest.find(['(', '[', '【']) {
        let close = match rest[open..].chars().next() { Some('(') => ')', Some('[') => ']', _ => '】' };
        let Some(len) = rest[open..].find(close) else { break };
        let inner = &rest[open + rest[open..].chars().next().map_or(1, char::len_utf8)..open + len];
        out.push_str(&rest[..open]);
        if is_decoration(inner) {
            decorated = true;
            out.push(' ');
        } else {
            out.push_str(&rest[open..open + len + close.len_utf8()]);
        }
        rest = &rest[open + len + close.len_utf8()..];
    }
    out.push_str(rest);
    // trailing " - Official Video", " | MV"
    loop {
        let cut = [" - ", " – ", " | "].iter().filter_map(|s| out.rfind(s).map(|i| (i, s.len()))).max();
        match cut {
            Some((i, n)) if is_decoration(&out[i + n..]) && !letters(&out[..i]).is_empty() => {
                out.truncate(i);
                decorated = true;
            }
            _ => break,
        }
    }
    (letters(&out), decorated)
}

/// An artist line with its joiners written one way ("A & B", "A 和 B", "A、B", "A, B")
fn song_artist(artist: &str) -> String {
    let mut a = fold(artist.trim_end_matches(" - Topic"));
    for j in [" & ", " and ", " x ", " × ", " 和 ", " with ", "、", "，", ", ", "&"] {
        a = a.replace(j, ",");
    }
    a.split(',').map(letters).filter(|w| !w.is_empty()).collect::<Vec<_>>().join(",")
}

/// A row as a song: its title, its artist (the first name of its byline), its length and
/// musicVideoType
pub fn song_of(title: &str, artist: &str, d: u32, vt: &str) -> Song {
    let (t, decorated) = song_title(title, artist);
    let video = match vt {
        "ATV" => Some(false),
        "OMV" | "UGC" | "SHORTS" => Some(true),
        _ if decorated => Some(true),
        _ => None,
    };
    Song { title: t, artist: song_artist(artist), d, video }
}

pub fn same_song(a: &Song, b: &Song) -> bool {
    if a.title.is_empty() || a.artist.is_empty() || a.title != b.title || a.artist != b.artist {
        return false;
    }
    if a.d == 0 || b.d == 0 {
        return true;
    }
    let (lo, hi) = (a.d.min(b.d), a.d.max(b.d));
    match (a.video, b.video) {
        (Some(true), Some(false)) | (Some(false), Some(true)) => hi - lo <= 45.max(hi * 30 / 100),
        _ => hi - lo <= 5,
    }
}

fn song_of_item(i: &Item) -> Song {
    song_of(&i.t, &crate::player::split_byline(&i.s).0, i.d, &i.vt)
}

/// Queue rows with each song once, in the order they first came; when a song's audio track (ATV)
/// comes after its music video, it takes the video's place
pub fn one_per_song(items: Vec<Item>) -> Vec<Item> {
    let mut out: Vec<(Item, Song)> = Vec::with_capacity(items.len());
    for it in items {
        let s = song_of_item(&it);
        match out.iter().position(|(_, o)| same_song(o, &s)) {
            Some(p) if it.vt == "ATV" && out[p].0.vt != "ATV" => out[p] = (it, s),
            Some(_) => {}
            None => out.push((it, s)),
        }
    }
    out.into_iter().map(|(i, _)| i).collect()
}

/// The rows of a queue answer ("next"), each track once and each song once
pub(crate) fn queue_rows(resp: &Value) -> Vec<Item> {
    let mut secs = vec![];
    let mut cur = None;
    walk(resp, &mut secs, &mut cur);
    let mut seen = std::collections::HashSet::new();
    one_per_song(secs.into_iter().flat_map(|s| s.items).filter(|i| !i.v.is_empty() && seen.insert(i.v.clone())).collect())
}

#[derive(Clone, Debug, Default)]
pub struct Stream {
    pub url: String,
    pub length: u64,
    pub mime: String,
    pub title: String,
    pub author: String,
    pub seconds: u32,
    pub th: String,
    /// the User-Agent the stream wants (the client's that asked for it)
    pub ua: String,
    /// r41: YouTube's loudness of the track against its playback reference, in dB (its loudness
    /// normalisation: YouTube's players turn a track that is louder down by this; 0 when not given)
    pub loudness_db: f64,
    /// r45: from YouTube Music's web client (stream_web): a refused address turns that client off
    /// (web_refused) instead of counting as the bot check
    pub web: bool,
}

/// r41: YouTube's loudnessDb for the stream picked: the format's own, else the player's
/// (playerConfig.audioConfig).
pub(crate) fn loudness_db(resp: &Value, format: &Value) -> f64 {
    format["loudnessDb"].as_f64()
        .or_else(|| resp.pointer("/playerConfig/audioConfig/loudnessDb").and_then(Value::as_f64))
        .filter(|l| l.is_finite())
        .unwrap_or(0.0)
}

impl Stream {
    /// r41: how much YouTube turns this track down (dB, 0 or less), for the meter and the spectrum
    /// analyzer: they show the sound as YouTube's own players play it, not the louder master
    pub fn meter_gain(&self) -> f64 {
        if self.loudness_db > 0.0 { -((self.loudness_db * 10.0).round() / 10.0) } else { 0.0 }
    }
}

impl Client {
    /// YouTube's language (hl) for requests
    pub fn hl(&self) -> String {
        self.hl.lock().unwrap().clone()
    }

    pub fn new() -> Self {
        // r43: every request within API_DEADLINE (net.rs: on a kept connection ureq read an answer's
        // headers with no time-out, and after a change of network such a request waited for good);
        // the larger downloads have their own (tv_player_js, page_ids)
        let agent = ureq::AgentBuilder::new()
            .resolver(crate::net::v4_first)   // r45: IPv4 first (net.rs)
            .timeout_connect(std::time::Duration::from_secs(10))
            .timeout_read(std::time::Duration::from_secs(20))
            .timeout_write(std::time::Duration::from_secs(20))
            .timeout(API_DEADLINE)
            .build();
        Client { agent, gl: "US".into(), hl: Mutex::new("en".into()), session: Mutex::new(auth::Session::load()), account: Mutex::new(String::new()), refused: std::sync::atomic::AtomicBool::new(false), ids: Mutex::new(auth::Ids::default()), player: Mutex::new((String::new(), None)),
                 web_off: AtomicBool::new(false), web_proven: AtomicBool::new(false), web_misses: AtomicU32::new(0) }
    }

    pub fn agent(&self) -> &ureq::Agent {
        &self.agent
    }

    fn music(&self, endpoint: &str, extra: Value) -> Result<Value, String> {
        self.music_as(endpoint, extra, "")
    }

    /// r41: `music` with a visitor id (X-Goog-Visitor-Id) when the request has none of its own (a
    /// signed-in request sends the session's): YouTube answers a continuation only for the visitor
    /// whose answer carried its token (otherwise with an empty list)
    fn music_as(&self, endpoint: &str, extra: Value, visitor: &str) -> Result<Value, String> {
        let mut body = json!({
            "context": { "client": { "clientName": "WEB_REMIX", "clientVersion": WEB_REMIX_VERSION,
                                     "hl": self.hl(), "gl": self.gl } }
        });
        if let (Some(b), Some(e)) = (body.as_object_mut(), extra.as_object()) {
            for (k, v) in e {
                b.insert(k.clone(), v.clone());
            }
        }
        let url = format!("{MUSIC_API}{endpoint}?prettyPrint=false");
        let session = self.session.lock().unwrap().clone();
        let ids = self.ids.lock().unwrap().clone();
        let send = |signed: Option<&auth::Session>| {
            let mut req = self
                .agent
                .post(&url)
                .set("Content-Type", "application/json")
                .set("Origin", "https://music.youtube.com")
                .set("User-Agent", WEB_UA);
            let headers = signed.map(|s| s.headers("https://music.youtube.com", &ids)).unwrap_or_default();
            if !visitor.is_empty() && !headers.iter().any(|(k, _)| k == "X-Goog-Visitor-Id") {
                req = req.set("X-Goog-Visitor-Id", visitor);
            }
            for (k, v) in headers {
                req = req.set(&k, &v);
            }
            req.send_string(&body.to_string())
        };
        // signed in, pages are the owner's (their home, their library); if YouTube refuses the
        // sign-in, the page is asked for signed out instead
        let mut signed = session.is_some();
        let resp = match (send(session.as_ref()), &session) {
            (Err(ureq::Error::Status(401 | 403, _)), Some(_)) => { signed = false; send(None) }
            (r, _) => r,
        }
        .map_err(|e| format!("{endpoint}: {e}"))?;
        if let (true, Some(s)) = (signed, &session) {
            self.keep_cookies(s, &resp);
        }
        let v: Value = serde_json::from_reader(resp.into_reader()).map_err(|e| format!("{endpoint}: {e}"))?;
        if signed {
            self.learn_ids(&v);
        }
        Ok(v)
    }

    /// r45: YouTube's new cookies from a signed-in answer kept, as a browser keeps them (auth.rs
    /// Session::renew), and saved when any changed; only into the session the request was sent
    /// with (`used`: not one signed in since). The names changed.
    pub fn keep_cookies(&self, used: &auth::Session, resp: &ureq::Response) -> Vec<String> {
        let set = resp.all("set-cookie");
        if set.is_empty() {
            return vec![];
        }
        let mut guard = self.session.lock().unwrap();
        let Some(s) = guard.as_mut().filter(|s| s.same_account(used)) else { return vec![] };
        let names = s.renew(&set);
        if !names.is_empty() {
            if let Err(e) = s.save() {
                eprintln!("[netplayd] renew: the session could not be saved: {e}");
            }
        }
        names
    }

    /// r45: the sign-in renewed as YouTube's pages renew it (renew.rs): RotateCookiesPage, then
    /// RotateCookies with its number. Returns (seconds until the next renewal, cookies changed).
    pub fn renew_session(&self) -> Result<(u64, Vec<String>), String> {
        let session = self.session.lock().unwrap().clone().ok_or("not signed in")?;
        let status = |what: &str, e: ureq::Error| match e {
            ureq::Error::Status(401, _) => format!("{what}: HTTP 401 (YouTube no longer takes this sign-in, or the request changed)"),
            ureq::Error::Status(429, _) => format!("{what}: HTTP 429 (renewed too often)"),
            e => format!("{what}: {e}"),
        };
        let page = self.agent.get(crate::renew::PAGE)
            .set("User-Agent", WEB_UA)
            .set("Accept", "text/html,application/xhtml+xml")
            .set("Referer", "https://www.youtube.com/")
            .set("Cookie", &session.header())
            .timeout(Duration::from_secs(30))
            .call().map_err(|e| status("RotateCookiesPage", e))?;
        let mut changed = self.keep_cookies(&session, &page);
        let mut text = String::new();
        use std::io::Read;
        page.into_reader().take(512 * 1024).read_to_string(&mut text).map_err(|e| format!("RotateCookiesPage: {e}"))?;
        let body = crate::renew::body_from_page(&text).unwrap_or_else(|| {
            eprintln!("[netplayd] renew: RotateCookiesPage has no init number ({} bytes): the placeholder body", text.len());
            crate::renew::PLACEHOLDER.to_string()
        });
        let session = self.session.lock().unwrap().clone().ok_or("signed out meanwhile")?;
        let r = self.agent.post(crate::renew::ROTATE)
            .set("User-Agent", WEB_UA)
            .set("Accept", "*/*")
            .set("Content-Type", "application/json")
            .set("Origin", "https://accounts.youtube.com")
            .set("Referer", "https://accounts.youtube.com/RotateCookiesPage")
            .set("Cookie", &session.header())
            .timeout(Duration::from_secs(30))
            .send_string(&body).map_err(|e| status("RotateCookies", e))?;
        for n in self.keep_cookies(&session, &r) {
            if !changed.contains(&n) {
                changed.push(n);
            }
        }
        let mut answer = String::new();
        r.into_reader().take(64 * 1024).read_to_string(&mut answer).ok();
        Ok((crate::renew::next_from_answer(&answer), changed))
    }

    /// A signed-in web page's settings (`ytcfg`): DATASYNC_ID, VISITOR_DATA, SESSION_INDEX and
    /// LOGGED_IN, read as text (the page is only searched, nothing in it is run). Returns
    /// (ids, logged in, page bytes).
    pub fn page_ids(&self, url: &str, ua: &str) -> Result<(auth::Ids, bool, usize), String> {
        let session = self.session.lock().unwrap().clone().ok_or("not signed in")?;
        let r = self.agent.get(url).set("User-Agent", ua).set("Cookie", &session.header())
            .timeout(Duration::from_secs(90)).call().map_err(|e| format!("{url}: {e}"))?;
        self.keep_cookies(&session, &r);
        let mut page = String::new();
        use std::io::Read;
        r.into_reader().take(6 * 1024 * 1024).read_to_string(&mut page).map_err(|e| e.to_string())?;
        let field = |key: &str| -> String {
            let pat = format!("\"{key}\":\"");
            page.find(&pat).map(|i| {
                let rest = &page[i + pat.len()..];
                rest[..rest.find('"').unwrap_or(0)].replace("\\u003d", "=").replace("\\u0026", "&")
            }).unwrap_or_default()
        };
        let ids = auth::Ids { datasync: field("DATASYNC_ID"), visitor: field("VISITOR_DATA") };
        Ok((ids, page.contains("\"LOGGED_IN\":true"), page.len()))
    }

    /// The session's ids, learnt once per sign-in: the account's session id from YouTube's TV page
    /// (as yt-dlp reads its TV settings), the visitor id from YouTube Music's answers.
    pub fn ensure_ids(&self) {
        if self.ids.lock().unwrap().datasync.is_empty() {
            match self.page_ids("https://www.youtube.com/tv", "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version") {
                Ok((got, _, _)) => {
                    let mut cur = self.ids.lock().unwrap();
                    if !got.datasync.is_empty() { cur.datasync = got.datasync; }
                    if cur.visitor.is_empty() && !got.visitor.is_empty() { cur.visitor = got.visitor; }
                }
                Err(e) => eprintln!("[netplayd] tv page: {e}"),
            }
        }
        if self.ids.lock().unwrap().visitor.is_empty() {
            let _ = self.account();
        }
    }

    /// Forget the session's ids (signed out, or signed in again).
    pub fn reset_ids(&self) {
        *self.ids.lock().unwrap() = auth::Ids::default();
    }

    /// Keep the session's ids from a signed-in answer's responseContext.
    fn learn_ids(&self, v: &Value) {
        let d = str_at(v, "/responseContext/mainAppWebResponseContext/datasyncId");
        let vis = str_at(v, "/responseContext/visitorData");
        let mut ids = self.ids.lock().unwrap();
        if !d.is_empty() { ids.datasync = d; }
        if !vis.is_empty() { ids.visitor = vis; }
    }

    /// Whether YouTube takes the session: Some(account name) when it does.
    pub fn account(&self) -> Result<Option<String>, String> {
        let v = self.music("account/account_menu", json!({}))?;
        fn find<'a>(v: &'a Value, key: &str) -> Option<&'a Value> {
            match v {
                Value::Object(m) => m.get(key).or_else(|| m.values().find_map(|x| find(x, key))),
                Value::Array(a) => a.iter().find_map(|x| find(x, key)),
                _ => None,
            }
        }
        Ok(find(&v, "activeAccountHeaderRenderer").map(|h| runs(&h["accountName"])))
    }

    pub fn home(&self) -> Result<Page, String> {
        let mut p = page_from(&self.music("browse", json!({ "browseId": "FEmusic_home" }))?);
        p.title = "Home".into();
        Ok(p)
    }

    pub fn search(&self, q: &str) -> Result<Page, String> {
        let mut p = page_from(&self.music("search", json!({ "query": q }))?);
        p.title = q.to_string();
        Ok(p)
    }

    /// An album (MPREb_…), playlist (VL…) or artist (UC…) page.
    pub fn browse(&self, id: &str) -> Result<Page, String> {
        Ok(page_from(&self.music("browse", json!({ "browseId": id }))?))
    }

    /// r41: every row of an artist page's shelf (Albums, Singles & EPs), from the artist's
    /// discography page (`arg`: the shelf's Section::more, "browseId params") and the grid's
    /// continuations (about 100 rows each): at most MORE_PARTS answers, MORE_ROWS rows, and no
    /// continuation asked for after MORE_TIME. A continuation that fails ends the list there.
    pub fn more(&self, arg: &str) -> Result<Page, String> {
        let mut words = arg.split_whitespace();
        let id = words.next().unwrap_or_default();
        if !id.starts_with("MPAD") {
            return Err("unknown list".into());
        }
        let mut body = json!({ "browseId": id });
        if let Some(p) = words.next() {
            body["params"] = json!(p);
        }
        let t0 = Instant::now();
        let first = self.music("browse", body)?;
        let visitor = str_at(&first, "/responseContext/visitorData");
        let mut rows = vec![];
        let mut token = more_rows(&mut rows, &first);
        drop(first);   // (each answer is read into rows and let go: one can be 800 kB of JSON)
        let mut parts = 1;
        while let Some(t) = token.take() {
            if parts >= MORE_PARTS || rows.len() >= MORE_ROWS || t0.elapsed() >= MORE_TIME {
                break;
            }
            match self.music_as("browse", json!({ "continuation": t }), &visitor) {
                Ok(v) => token = more_rows(&mut rows, &v),
                Err(e) => eprintln!("[netplayd] more: {e}"),
            }
            parts += 1;
        }
        // (a discography YouTube cannot build answers "Something went wrong" and no rows: the page
        // says YouTube did not answer, with Try again, rather than that there is nothing)
        if rows.is_empty() {
            return Err("more: no rows".into());
        }
        Ok(more_page(rows))
    }

    /// What YouTube Music would play after `video` (its radio), the track itself first; r41: each
    /// song once (one_per_song).
    pub fn up_next(&self, video: &str) -> Result<Vec<Item>, String> {
        let resp = self.music("next", json!({ "videoId": video, "isAudioOnly": true,
                                              "playlistId": format!("RDAMVM{video}") }))?;
        Ok(queue_rows(&resp))
    }

    pub fn signed_in(&self) -> bool {
        self.session.lock().unwrap().is_some()
    }

    /// r45: the sign-in works: signed in, YouTube confirmed the account, and it has not refused the
    /// session since (state.json's signInValid; no sign-in page then, serve.rs and pair.rs)
    pub fn sign_in_valid(&self) -> bool {
        self.signed_in() && !self.account.lock().unwrap().is_empty() && !self.refused.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// The player version last looked up, if any (no network).
    pub fn cached_player(&self) -> Option<String> {
        let p = self.player.lock().unwrap();
        if p.0.is_empty() { None } else { Some(p.0.clone()) }
    }

    /// The current player version, from YouTube's iframe API (kept for 20 minutes).
    pub fn player_id(&self) -> Result<String, String> {
        {
            let p = self.player.lock().unwrap();
            if let Some(t) = p.1 {
                if t.elapsed() < Duration::from_secs(20 * 60) && !p.0.is_empty() {
                    return Ok(p.0.clone());
                }
            }
        }
        let page = self.agent.get("https://www.youtube.com/iframe_api").set("User-Agent", WEB_UA)
            .call().map_err(|e| format!("iframe_api: {e}"))?.into_string().map_err(|e| e.to_string())?;
        let page = page.replace("\\/", "/");
        let marker = page.find("/s/player/").map(|i| i + 10).ok_or("no player version")?;
        let id: String = page[marker..].chars().take(8).collect();
        if id.len() != 8 || !id.chars().all(|c| c.is_ascii_hexdigit()) {
            return Err("no player version".into());
        }
        *self.player.lock().unwrap() = (id.clone(), Some(Instant::now()));
        Ok(id)
    }

    /// YouTube's TV player code for `id` (for the pairing page, which prepares it in a browser).
    pub fn tv_player_js(&self, id: &str) -> Result<String, String> {
        let url = format!("https://www.youtube.com/s/player/{id}/tv-player-ias.vflset/tv-player-ias.js");
        let r = self.agent.get(&url).set("User-Agent", TV_COBALT_UA).timeout(Duration::from_secs(180)).call().map_err(|e| format!("player: {e}"))?;
        let mut s = String::new();
        use std::io::Read;
        r.into_reader().take(16 * 1024 * 1024).read_to_string(&mut s).map_err(|e| e.to_string())?;
        Ok(s)
    }

    /// A track's AAC stream, signed in: r45 YouTube Music's web client first for a Premium account's
    /// 256 kbps (stream_web), else YouTube's TV client, its stream address made usable with the
    /// prepared player (jsc.rs), as YouTube's TV app does.
    /// (r45: a signed-in answer of YouTube's bot check marks the session refused: the sign-in page
    /// is offered again, state.json signInValid; a signed-in stream clears it)
    pub fn stream_tv(&self, video: &str) -> Result<Stream, String> {
        let session = self.session.lock().unwrap().clone().ok_or("not signed in")?;
        self.ensure_ids();
        let ids = self.ids.lock().unwrap().clone();
        let current = self.player_id()?;
        // During YouTube's rollouts the player version changes from one request to the next; an
        // earlier prepared version keeps working meanwhile (state.json's needPrepare asks for the
        // new one)
        let id = if jsc::has_prepared(&current) {
            current
        } else if let Some(p) = jsc::latest_prepared() {
            eprintln!("[netplayd] player {current} not prepared; using {p}");
            p
        } else {
            return Err(NEED_PREPARE.into());
        };
        let sts = jsc::sts(&id).ok_or(NEED_PREPARE)?;
        // r45: Premium's 256 kbps (no other client after its bot check: Err)
        if !self.web_off.load(SeqCst) {
            if let Some(s) = self.stream_web(video, &id, sts, &session, &ids)? {
                return Ok(s);
            }
        }
        let mut why = String::new();
        for (version, ua, samsung) in [("5.20260707", TV_SAMSUNG_UA, true), ("7.20260707.07.00", TV_COBALT_UA, false)] {
            let mut client = json!({ "clientName": "TVHTML5", "clientVersion": version, "userAgent": ua, "hl": self.hl(), "gl": self.gl,
                                     "timeZone": "UTC", "utcOffsetMinutes": 0 });
            if samsung {
                client["deviceMake"] = json!("Samsung");
                client["deviceModel"] = json!("UKS9800");
                client["osName"] = json!("Tizen");
                client["osVersion"] = json!("2.4.0");
            }
            let mut req = self.agent.post(PLAYER_API)
                .set("Content-Type", "application/json")
                .set("User-Agent", ua)
                .set("Origin", "https://www.youtube.com")
                .set("X-YouTube-Client-Name", "7")
                .set("X-YouTube-Client-Version", version);
            for (k, v) in session.headers("https://www.youtube.com", &ids) {
                req = req.set(&k, &v);
            }
            let resp: Value = match req.send_string(&player_body(client, video, sts).to_string()) {
                Ok(r) => {
                    self.keep_cookies(&session, &r);
                    serde_json::from_reader(r.into_reader()).map_err(|e| format!("player: {e}"))?
                }
                Err(e) => { why = format!("player: {e}"); continue; }
            };
            let status = str_at(&resp, "/playabilityStatus/status");
            if status != "OK" {
                why = str_at(&resp, "/playabilityStatus/reason");
                eprintln!("[netplayd] tv {version}: {status}: {why} (session id {}, visitor id {})",
                    if ids.datasync.is_empty() { "unknown" } else { "sent" }, if ids.visitor.is_empty() { "unknown" } else { "sent" });
                if why.is_empty() { why = format!("not playable ({status})"); }
                continue;
            }
            let formats = resp.pointer("/streamingData/adaptiveFormats").and_then(Value::as_array).cloned().unwrap_or_default();
            let audio = playable_audio(&formats);
            // r45: which audio YouTube offered (256 kbps AAC, itag 141, is Premium's; the owner saw
            // 128 kbps only): itags and their bit rates, no addresses
            eprintln!("[netplayd] tv {version}: audio offered {}", offered(&formats));
            let pick = audio.iter().find(|f| f["itag"] == 141).or_else(|| audio.iter().find(|f| f["itag"] == 140))
                .or_else(|| audio.iter().max_by_key(|f| f["bitrate"].as_u64().unwrap_or(0)));
            let Some(f) = pick else { why = "no AAC stream offered (or only with DRM)".into(); continue };
            match self.solved_stream(&resp, f, &id, ua, false)? {
                Some(s) => return Ok(s),
                None => { why = "no stream address".into(); continue; }
            }
        }
        if is_bot_reason(&why) && !self.refused.swap(true, SeqCst) {
            eprintln!("[netplayd] youtube refused the signed-in session (bot check): the sign-in page is offered again");
        }
        Err(if why.is_empty() { "not playable".into() } else { why })
    }

    /// r45 (owner: a Premium account, "add the 256kbps client"): the track from YouTube Music's own
    /// web client (WEB_REMIX, music.youtube.com's /player, signed in), as yt-dlp's web_music: the
    /// client that offers a Premium account AAC 256 kbps (itag 141). The TV client never offers it
    /// (2026-12-03: 140 and Opus 249/250/251 only), and Opus 774, also 256 kbps, needs a decoder
    /// netplayd does not have. The web client's other formats need a PO token (which netplayd does not
    /// make) unless the account is Premium, so until 141 has come once this sign-in (web_proven) only
    /// 141 is taken and otherwise the TV client is asked as before; once proven its 140 is taken too
    /// (one request per song). An art track (a song, ATV) without 141 three times in a row means no
    /// Premium formats: the web client is not asked again until the next sign-in (web_off), nor after
    /// its stream address was refused (player.rs, cache.rs: web_refused). Ok(None): ask the TV
    /// client. Err: the bot check (no other client after a refusal), or the solve's own error.
    fn stream_web(&self, video: &str, id: &str, sts: u64, session: &auth::Session, ids: &auth::Ids) -> Result<Option<Stream>, String> {
        let client = json!({ "clientName": "WEB_REMIX", "clientVersion": WEB_REMIX_VERSION, "userAgent": WEB_UA, "hl": self.hl(),
                             "gl": self.gl, "timeZone": "UTC", "utcOffsetMinutes": 0 });
        let mut req = self.agent.post(&format!("{MUSIC_API}player?prettyPrint=false"))
            .set("Content-Type", "application/json")
            .set("User-Agent", WEB_UA)
            .set("Origin", "https://music.youtube.com")
            .set("X-YouTube-Client-Name", "67")
            .set("X-YouTube-Client-Version", WEB_REMIX_VERSION);
        for (k, v) in session.headers("https://music.youtube.com", ids) {
            req = req.set(&k, &v);
        }
        let resp: Value = match req.send_string(&player_body(client, video, sts).to_string())
            .map_err(|e| e.to_string())
            .and_then(|r| {
                self.keep_cookies(session, &r);
                serde_json::from_reader(r.into_reader()).map_err(|e| e.to_string())
            }) {
            Ok(v) => v,
            Err(e) => {
                eprintln!("[netplayd] web: player: {e}; the TV client instead");
                return Ok(None);
            }
        };
        let status = str_at(&resp, "/playabilityStatus/status");
        if status != "OK" {
            let why = str_at(&resp, "/playabilityStatus/reason");
            eprintln!("[netplayd] web: {status}: {why}");
            if is_bot_reason(&why) {
                if !self.refused.swap(true, SeqCst) {
                    eprintln!("[netplayd] youtube refused the signed-in session (bot check): the sign-in page is offered again");
                }
                return Err(why);
            }
            return Ok(None);
        }
        let formats = resp.pointer("/streamingData/adaptiveFormats").and_then(Value::as_array).cloned().unwrap_or_default();
        let kind = match str_at(&resp, "/videoDetails/musicVideoType").as_str() {
            "MUSIC_VIDEO_TYPE_ATV" => "song",
            "MUSIC_VIDEO_TYPE_OMV" => "music video",
            "" => "",
            _ => "other",
        };
        eprintln!("[netplayd] web: audio offered {} ({kind})", offered(&formats));
        let audio = playable_audio(&formats);
        let proven = self.web_proven.load(SeqCst);
        let Some(f) = web_choice(&audio, proven, kind == "song") else {
            if kind == "song" && self.web_misses.fetch_add(1, SeqCst) + 1 >= 3 && !self.web_off.swap(true, SeqCst) {
                eprintln!("[netplayd] web: no 256 kbps for 3 songs in a row (no Premium formats): the TV client only until the next sign-in");
            }
            return Ok(None);
        };
        if f["itag"] == 141 {
            self.web_misses.store(0, SeqCst);
            if !self.web_proven.swap(true, SeqCst) {
                eprintln!("[netplayd] web: 256 kbps AAC offered: YouTube Music's web client first from now on");
            }
        }
        self.solved_stream(&resp, f, id, WEB_UA, true)
    }

    /// r45: a stream address from YouTube Music's web client was refused (HTTP 403: a PO token
    /// asked for after all, or no Premium): that client is not asked again until the next sign-in,
    /// and the song is asked for again (the TV client). Not the bot check.
    pub fn web_refused(&self) {
        if !self.web_off.swap(true, SeqCst) {
            eprintln!("[netplayd] web: a stream address was refused (HTTP 403): the TV client only until the next sign-in");
        }
    }

    /// r45: a new sign-in, or none: YouTube Music's web client is tried afresh
    pub fn reset_web(&self) {
        self.web_off.store(false, SeqCst);
        self.web_proven.store(false, SeqCst);
        self.web_misses.store(0, SeqCst);
    }

    /// The stream of format `f` of a player answer: its address (or cipher) made usable with the
    /// prepared player `id` (n and sig solved); None without an address.
    fn solved_stream(&self, resp: &Value, f: &Value, id: &str, ua: &str, web: bool) -> Result<Option<Stream>, String> {
        let (mut url, s, sp) = if let Some(u) = f["url"].as_str() {
            (u.to_string(), None, "sig".to_string())
        } else {
            let c = form_decode(f["signatureCipher"].as_str().or(f["cipher"].as_str()).unwrap_or(""));
            let get = |k: &str| c.iter().find(|(a, _)| a == k).map(|(_, b)| b.clone());
            (get("url").unwrap_or_default(), get("s"), get("sp").unwrap_or_else(|| "signature".into()))
        };
        if url.is_empty() {
            return Ok(None);
        }
        let n = query_param(&url, "n");
        let (nm, sm) = jsc::solve(id, n.as_slice(), s.as_slice())?;
        if let Some(n) = &n {
            let solved = nm.get(n).ok_or("the player did not solve n")?;
            url = replace_param(&url, "n", solved);
        }
        if let Some(s) = &s {
            let solved = sm.get(s).ok_or("the player did not solve sig")?;
            url = format!("{url}&{sp}={}", pct_encode(solved));
        }
        let vd = &resp["videoDetails"];
        self.refused.store(false, SeqCst);
        Ok(Some(Stream {
            url,
            length: f["contentLength"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
            mime: f["mimeType"].as_str().unwrap_or_default().to_string(),
            title: vd["title"].as_str().unwrap_or_default().to_string(),
            author: vd["author"].as_str().unwrap_or_default().trim_end_matches(" - Topic").to_string(),
            seconds: vd["lengthSeconds"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
            th: biggest_thumb(&vd["thumbnail"]),
            ua: ua.to_string(),
            loudness_db: loudness_db(resp, f),
            web,
        }))
    }

    /// The AAC (itag 140) stream of a track, from the visionOS client.
    pub fn stream(&self, video: &str) -> Result<Stream, String> {
        let body = json!({
            "context": { "client": { "clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple",
                                     "deviceModel": "RealityDevice17,1", "osName": "visionOS",
                                     "osVersion": "26.5.23O471", "hl": self.hl(), "gl": self.gl } },
            "videoId": video, "contentCheckOk": true, "racyCheckOk": true
        });
        let resp: Value = self
            .agent
            .post(PLAYER_API)
            .set("Content-Type", "application/json")
            .set("User-Agent", VISION_UA)
            .set("X-YouTube-Client-Name", "101")
            .set("X-YouTube-Client-Version", "1.02")
            .send_string(&body.to_string())
            .map_err(|e| format!("player: {e}"))
            .and_then(|r| serde_json::from_reader(r.into_reader()).map_err(|e| format!("player: {e}")))?;
        stream_from_vision(&resp)
    }
}

/// A signed-in player request's body: the client, the track, and the prepared player's signature
/// timestamp (as yt-dlp's `_generate_player_context`)
fn player_body(client: Value, video: &str, sts: u64) -> Value {
    json!({
        "context": { "client": client },
        "videoId": video,
        "playbackContext": { "contentPlaybackContext": { "html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": sts } },
        "contentCheckOk": true, "racyCheckOk": true
    })
}

/// The AAC formats of a player answer that can be played here: with an address or a cipher, without
/// DRM, and (r45) not YouTube's dynamic-range-compressed copy of a format (isDrc: TV clients list
/// one beside 140, yt-dlp's "140-drc"), nor a dubbed audio track that is not the original.
pub(crate) fn playable_audio(formats: &[Value]) -> Vec<&Value> {
    formats.iter().filter(|f| {
        f["mimeType"].as_str().unwrap_or("").starts_with("audio/mp4") && f.get("drmFamilies").is_none()
            && f["isDrc"].as_bool() != Some(true)
            && f.pointer("/audioTrack/audioIsDefault").and_then(Value::as_bool) != Some(false)
            && (f.get("url").is_some() || f.get("signatureCipher").is_some() || f.get("cipher").is_some())
    }).collect()
}

/// r45: what YouTube Music's web client's answer gives (stream_web): AAC 256 kbps (141); its
/// 128 kbps (140) only once 141 came this sign-in (`proven`: the account is Premium, which needs no
/// PO token), and not for a song (an art track): YouTube gives a Premium account's songs 141, so a
/// song without it means YouTube no longer takes the session as Premium (on the Walkman,
/// 2026-12-03, 18 minutes after a sign-in: 141 gone, and its 140 served 1 MB, then HTTP 403, as
/// without a PO token). Else nothing (the TV client is asked).
pub(crate) fn web_choice<'a>(audio: &[&'a Value], proven: bool, song: bool) -> Option<&'a Value> {
    audio.iter().find(|f| f["itag"] == 141).or_else(|| if proven && !song { audio.iter().find(|f| f["itag"] == 140) } else { None }).copied()
}

/// r45: the audio formats offered, for the log: ITAG[drm][drc]:KBPSk, no addresses
pub(crate) fn offered(formats: &[Value]) -> String {
    formats.iter().filter(|f| f["mimeType"].as_str().unwrap_or("").starts_with("audio/"))
        .map(|f| format!("{}{}{}:{}k", f["itag"], if f.get("drmFamilies").is_some() { "drm" } else { "" },
                         if f["isDrc"].as_bool() == Some(true) { "drc" } else { "" }, f["bitrate"].as_u64().unwrap_or(0) / 1000))
        .collect::<Vec<_>>().join(" ")
}

/// The visionOS client's answer: its AAC stream (itag 140, else the best AAC with an address).
pub(crate) fn stream_from_vision(resp: &Value) -> Result<Stream, String> {
    let status = str_at(resp, "/playabilityStatus/status");
    if status != "OK" {
        let reason = str_at(resp, "/playabilityStatus/reason");
        return Err(if reason.is_empty() { format!("not playable ({status})") } else { reason });
    }
    let formats = resp.pointer("/streamingData/adaptiveFormats").and_then(Value::as_array).cloned().unwrap_or_default();
    let pick = formats
        .iter()
        .find(|f| f["itag"] == 140 && f.get("url").is_some())
        .or_else(|| {
            formats.iter().filter(|f| {
                f["mimeType"].as_str().unwrap_or("").starts_with("audio/mp4") && f.get("url").is_some()
            }).max_by_key(|f| f["bitrate"].as_u64().unwrap_or(0))
        })
        .ok_or("no AAC stream offered")?;
    let vd = &resp["videoDetails"];
    Ok(Stream {
        url: pick["url"].as_str().unwrap_or_default().to_string(),
        length: pick["contentLength"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
        mime: pick["mimeType"].as_str().unwrap_or_default().to_string(),
        title: vd["title"].as_str().unwrap_or_default().to_string(),
        author: vd["author"].as_str().unwrap_or_default().trim_end_matches(" - Topic").to_string(),
        seconds: vd["lengthSeconds"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
        th: biggest_thumb(&vd["thumbnail"]),
        ua: VISION_UA.into(),
        loudness_db: loudness_db(resp, pick),
        web: false,
    })
}

/// r41: parsing checked against YouTube Music's own signed-out answers (WEB_REMIX, 2026-11-30),
/// trimmed (tracking, menus, descriptions, extra rows and thumbnails left out; the visitor id
/// replaced) in testdata/: Taylor Swift's artist page and album discography, Snoop Dogg's
/// singles discography and its continuation, the radio after "Blinding Lights" from its song and
/// from its video (English, Japanese, Traditional Chinese). next-mixed-constructed.json is built
/// from rows of those two radio answers, arranged as a signed-in queue has them (a video beside
/// its song, one playlistPanelVideoWrapperRenderer with a counterpart), which a signed-out answer
/// never has. r41: player-loudness-constructed.json is a visionOS player answer built in the shape
/// of YouTube's (its loudnessDb per format and in playerConfig.audioConfig), with made-up ids,
/// addresses and numbers.
#[cfg(test)]
mod fixture_tests {
    use super::*;

    /// r45: the bot check's reason comes in the language the Walkman asks in (hl)
    #[test]
    fn bot_reason_in_each_language() {
        assert!(is_bot_reason("Sign in to confirm you’re not a bot"));
        assert!(is_bot_reason("登入帳戶以確認你不是機器人"));
        assert!(is_bot_reason("ボットではないことを確認するため、ログインしてください"));
        assert!(!is_bot_reason("Sign in to confirm your age"));
        assert!(!is_bot_reason("登入以確認你的年齡"));
        assert!(!is_bot_reason("This video is unavailable"));
    }

    /// r45: the AAC formats that can be played: no DRM, no dynamic-range-compressed copy, no dubbed
    /// track that is not the original, and an address or a cipher
    #[test]
    fn playable_audio_skips_drm_drc_dubs_and_addressless() {
        let f: Vec<Value> = serde_json::from_value(json!([
            { "itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 130000, "url": "u140", "isDrc": true },
            { "itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 130000, "url": "u140" },
            { "itag": 141, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 259000, "signatureCipher": "s=x&url=u141" },
            { "itag": 141, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 259000, "url": "dub",
              "audioTrack": { "audioIsDefault": false } },
            { "itag": 139, "mimeType": "audio/mp4; codecs=\"mp4a.40.5\"", "bitrate": 49000 },
            { "itag": 140, "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"", "bitrate": 130000, "url": "drm", "drmFamilies": ["WIDEVINE"] },
            { "itag": 251, "mimeType": "audio/webm; codecs=\"opus\"", "bitrate": 141000, "url": "u251" },
            { "itag": 137, "mimeType": "video/mp4", "bitrate": 4000000, "url": "v" }
        ])).unwrap();
        let a = playable_audio(&f);
        let got: Vec<String> = a.iter().map(|f| format!("{}:{}", f["itag"], f["url"].as_str().or(f["signatureCipher"].as_str()).unwrap())).collect();
        assert_eq!(got, ["140:u140", "141:s=x&url=u141"]);
        assert_eq!(offered(&f), "140drc:130k 140:130k 141:259k 141:259k 139:49k 140drm:130k 251:141k");
    }

    /// r45 (owner: Premium): YouTube Music's web client gives 256 kbps; its 128 kbps only once 256
    /// kbps came this sign-in (a Premium account needs no PO token); else the TV client is asked
    #[test]
    fn web_client_takes_256_kbps_and_128_only_once_proven() {
        let f: Vec<Value> = serde_json::from_value(json!([
            { "itag": 140, "mimeType": "audio/mp4", "bitrate": 130000, "url": "a" },
            { "itag": 141, "mimeType": "audio/mp4", "bitrate": 259000, "url": "b" }
        ])).unwrap();
        let both = playable_audio(&f);
        assert_eq!(web_choice(&both, false, true).unwrap()["itag"], 141);
        assert_eq!(web_choice(&both, true, false).unwrap()["itag"], 141);
        let only140 = playable_audio(&f[..1]);
        assert!(web_choice(&only140, false, false).is_none(), "not proven: the TV client");
        assert_eq!(web_choice(&only140, true, false).unwrap()["itag"], 140, "proven: a music video's 128 kbps");
        assert!(web_choice(&only140, true, true).is_none(), "a song without 256 kbps: no longer Premium, the TV client");
        assert!(web_choice(&[], true, false).is_none());
    }

    /// r45: a refused web address turns YouTube Music's web client off until the next sign-in
    #[test]
    fn web_client_off_until_the_next_sign_in() {
        let c = Client::new();
        assert!(!c.web_off.load(SeqCst));
        c.web_refused();
        c.web_refused();
        assert!(c.web_off.load(SeqCst));
        c.web_proven.store(true, SeqCst);
        c.web_misses.store(2, SeqCst);
        c.reset_web();
        assert!(!c.web_off.load(SeqCst) && !c.web_proven.load(SeqCst) && c.web_misses.load(SeqCst) == 0);
        let b = player_body(json!({ "clientName": "WEB_REMIX" }), "abc", 20419);
        assert_eq!(b["playbackContext"]["contentPlaybackContext"]["signatureTimestamp"], 20419);
        assert_eq!(b["videoId"], "abc");
        assert_eq!(b["context"]["client"]["clientName"], "WEB_REMIX");
    }

    /// r45: video thumbnails at YouTube's standard sizes (rows 320x180, Now Playing 480x360)
    #[test]
    fn video_thumbnails_at_standard_sizes() {
        let big = "https://i.ytimg.com/vi/abc123/maxresdefault.jpg?sqp=-oaymwEm&rs=AOn4CL";
        assert_eq!(art_url(big, 120), "https://i.ytimg.com/vi/abc123/mqdefault.jpg");
        assert_eq!(art_url(big, 544), "https://i.ytimg.com/vi/abc123/hqdefault.jpg");
        assert_eq!(art_url("https://i.ytimg.com/vi_webp/abc123/sddefault.webp", 544), "https://i.ytimg.com/vi/abc123/hqdefault.jpg");
        assert_eq!(art_url(&art_url(big, 544), 544), "https://i.ytimg.com/vi/abc123/hqdefault.jpg");
        assert_eq!(art_url("https://i.ytimg.com/an_webp/abc/x.webp", 120), "https://i.ytimg.com/an_webp/abc/x.webp");
        assert_eq!(art_url("https://lh3.googleusercontent.com/abc=w60-h60", 120), "https://lh3.googleusercontent.com/abc=w120-h120-l90-rj");
    }

    /// r45: the sign-in page is offered while the sign-in does not work: not signed in, the
    /// account not confirmed by YouTube, or YouTube refused the session since
    #[test]
    fn sign_in_valid_needs_a_confirmed_account() {
        let c = Client::new();
        *c.session.lock().unwrap() = None;
        assert!(!c.sign_in_valid());
        *c.session.lock().unwrap() = Some(auth::parse("SAPISID=abc; SID=def"));
        assert!(!c.sign_in_valid());
        *c.account.lock().unwrap() = "Someone".into();
        assert!(c.sign_in_valid());
        c.refused.store(true, std::sync::atomic::Ordering::SeqCst);
        assert!(!c.sign_in_valid());
    }

    /// r41: YouTube's loudness for the meters: the picked format's, else the player's; a track
    /// louder than YouTube's reference is turned down by it, a quieter one is not turned up
    #[test]
    fn loudness_for_the_meters() {
        let resp = fixture("player-loudness-constructed.json");
        let s = stream_from_vision(&resp).unwrap();
        assert!(s.url.contains("itag=140"));
        assert_eq!(s.author, "Fixture Artist");
        assert!((s.loudness_db - 7.2499995).abs() < 1e-9, "{}", s.loudness_db);
        assert_eq!(s.meter_gain(), -7.2);
        // without the format's own: the player's
        let mut r = resp.clone();
        r["streamingData"]["adaptiveFormats"][2].as_object_mut().unwrap().remove("loudnessDb");
        let s = stream_from_vision(&r).unwrap();
        assert_eq!(s.loudness_db, 7.25);
        assert_eq!(s.meter_gain(), -7.3);
        // quieter than the reference: as it is
        r["playerConfig"]["audioConfig"]["loudnessDb"] = json!(-3.5);
        assert_eq!(stream_from_vision(&r).unwrap().meter_gain(), 0.0);
        // not given at all
        r.as_object_mut().unwrap().remove("playerConfig");
        let s = stream_from_vision(&r).unwrap();
        assert_eq!((s.loudness_db, s.meter_gain()), (0.0, 0.0));
    }

    fn fixture(name: &str) -> Value {
        let path = format!("{}/testdata/{name}", env!("CARGO_MANIFEST_DIR"));
        serde_json::from_str(&std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{path}: {e}"))).unwrap()
    }

    #[test]
    fn artist_page_shelves_say_where_their_whole_list_is() {
        let p = page_from(&fixture("artist-taylor-swift.json"));
        let titles: Vec<&str> = p.sections.iter().map(|s| s.title.as_str()).collect();
        assert_eq!(titles, ["Top songs", "Albums", "Singles & EPs", "Videos", "Live performances", "Featured on",
                            "Playlists by Taylor Swift", "Fans might also like"]);
        let more = |t: &str| p.sections.iter().find(|s| s.title == t).unwrap().more.clone();
        assert_eq!(more("Albums"), "MPADUCPC0L1d253x-KuMNwa05TpA ggMIegYIARoCAQI%3D");
        assert_eq!(more("Singles & EPs"), "MPADUCPC0L1d253x-KuMNwa05TpA ggMIegYIAhoCAQI%3D");
        // a playlist (Videos), the artist's other pages, and shelves without a "More": none
        for t in ["Top songs", "Videos", "Live performances", "Featured on", "Playlists by Taylor Swift", "Fans might also like"] {
            assert_eq!(more(t), "", "{t}");
        }
        let albums = &p.sections[1].items;
        assert_eq!(albums.len(), 2);
        assert!(albums.iter().all(|i| i.b.starts_with("MPREb_") && i.v.is_empty() && i.k == "album"));
        // the page's JSON carries "more" only where there is one
        let v = serde_json::to_value(&p).unwrap();
        assert_eq!(v["sections"][1]["more"], "MPADUCPC0L1d253x-KuMNwa05TpA ggMIegYIARoCAQI%3D");
        assert!(v["sections"][0].get("more").is_none());
        assert!(v["sections"][0]["items"][0].get("vt").is_none(), "vt stays in netplayd");
    }

    #[test]
    fn discography_and_its_continuation() {
        let first = fixture("discography-snoop-dogg-singles.json");
        assert_eq!(str_at(&first, "/responseContext/visitorData"), "VISITOR_FIXTURE");
        let mut rows = vec![];
        let token = more_rows(&mut rows, &first).expect("a continuation");
        assert!(token.starts_with("4qmFsgL1"), "the grid's own, not a chip's reload: {token}");
        assert_eq!(rows.iter().map(|i| i.t.as_str()).collect::<Vec<_>>(), ["GRACIAS X TODO", "Westside", "H.O.U.S.E"]);
        assert!(rows.iter().all(|i| i.k == "single" && i.b.starts_with("MPREb_") && !i.th.is_empty()));
        let next = fixture("discography-snoop-dogg-singles-continuation.json");
        assert_eq!(more_rows(&mut rows, &next), None, "the last part");
        assert_eq!(rows.len(), 6);
        assert_eq!(rows[3].t, "BOW DOWN (Extended Mix) (feat. CRAZYBOY)");
        // an answer read twice adds nothing
        assert_eq!(more_rows(&mut rows, &next), None);
        assert_eq!(rows.len(), 6);
        let p = more_page(rows);
        assert_eq!(p.sections.len(), 1);
        assert_eq!(p.sections[0].title, "");
        assert_eq!(p.sections[0].items.len(), 6);
    }

    #[test]
    fn discography_in_one_answer() {
        let mut rows = vec![];
        assert_eq!(more_rows(&mut rows, &fixture("discography-taylor-swift-albums.json")), None);
        assert_eq!(rows.iter().map(|i| (i.t.as_str(), i.s.as_str(), i.k.as_str())).collect::<Vec<_>>(), [
            ("The Life of a Showgirl: The Encore", "Album • 2026", "album"),
            ("The Life of a Showgirl + Acoustic Collection", "Album • 2025", "album"),
            ("The Life of a Showgirl", "Album • 2025", "album"),
            ("The Life of a Showgirl (Track by Track Version)", "Album • 2025", "album")]);
    }

    #[test]
    fn continuation_item_form() {
        // YouTube's newer form: the token in a continuationItemRenderer after the last row
        let v = json!({ "continuationContents": { "gridContinuation": { "items": [
            { "musicTwoRowItemRenderer": { "title": { "runs": [{ "text": "A" }] },
                                           "navigationEndpoint": { "browseEndpoint": { "browseId": "MPREb_a" } } } },
            { "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": "NEXT" } } } } ] } } });
        let mut rows = vec![];
        assert_eq!(more_rows(&mut rows, &v), Some("NEXT".into()));
        assert_eq!(rows.len(), 1);
    }

    #[test]
    fn rows_say_their_kind_of_track() {
        let rows = queue_rows(&fixture("next-blinding-lights-atv.json"));
        assert_eq!(rows.len(), 12);
        assert!(rows.iter().all(|i| i.vt == "ATV"));
        let rows = queue_rows(&fixture("next-blinding-lights-omv.json"));
        assert!(rows.iter().all(|i| i.vt == "OMV"), "{:?}", rows.iter().map(|i| &i.vt).collect::<Vec<_>>());
        assert_eq!(rows[0].t, "Blinding Lights (Official Video)");
    }

    #[test]
    fn one_row_per_song_song_preferred() {
        let rows = queue_rows(&fixture("next-mixed-constructed.json"));
        let ids: Vec<&str> = rows.iter().map(|i| i.v.as_str()).collect();
        assert_eq!(ids, [
            "J7p4bzqLvCw",   // Blinding Lights; its Official Video after it: dropped
            "3_g2un5M350",   // Starboy (feat. Daft Punk), in the place of "Starboy ft. Daft Punk (Official Video)"
            "XXYlFuWEuKI",   // Save Your Tears (video)
            "lS9Kgp6PsWY",   // Save Your Tears ((Remix) Bonus Track): another version, kept
            "ApXoWvfEYVU",   // Sunflower (video)
            "r7Rn4ryE_w8",   // Sunflower (Spider-Man: Into the Spider-Verse): another title, kept
            "ricvj03PHSU",   // Can't Feel My Face, in its Official Video's place
            "E7u4iasuz1Q",   // Dancin (Krono Remix) (feat. Luvli), for "Dancin - Krono Remix (Official Video) (feat. Luvli)"
            "2yqYAsUpdSc",   // Out of Time: the song of a wrapper whose primary was the video
            "82-jTNka3uc",   // hate that i made you love me (live from rehearsal)
            "qPRNIHxLhmc",   // I Feel It Coming (feat. Daft Punk), for "I Feel It Coming ft. Daft Punk (Official Video)"
        ]);
    }

    #[test]
    fn songs_and_their_versions() {
        let s = |t: &str, a: &str, d: u32, vt: &str| song_of(t, a, d, vt);
        // decorations, case, width, the artist before the title, "ft."
        assert!(same_song(&s("Blinding Lights", "The Weeknd", 202, "ATV"), &s("Blinding Lights (Official Video)", "The Weeknd", 263, "OMV")));
        assert!(same_song(&s("Blinding Lights", "The Weeknd", 0, ""), &s("The Weeknd - Blinding Lights [MV]", "The Weeknd", 0, "")));
        assert!(same_song(&s("ＢＬＩＮＤＩＮＧ ＬＩＧＨＴＳ", "the weeknd", 200, ""), &s("Blinding Lights (Lyrics)", "The Weeknd", 201, "")));
        assert!(same_song(&s("Song", "A", 200, "ATV"), &s("Song - Official Audio", "A", 200, "UGC")));
        assert!(same_song(&s("Song", "A", 200, "ATV"), &s("Song | Official Music Video", "A", 230, "OMV")));
        assert!(same_song(&s("晴天", "周杰倫", 269, "ATV"), &s("晴天【官方完整版MV】", "周杰倫", 290, "OMV")));
        assert!(same_song(&s("STAY", "The Kid LAROI & Justin Bieber", 142, "ATV"), &s("STAY (Official Video)", "The Kid LAROI 和 Justin Bieber", 158, "OMV")));
        // different songs and versions stay apart
        assert!(!same_song(&s("Song", "A", 200, "ATV"), &s("Song (Live)", "A", 200, "OMV")));
        assert!(!same_song(&s("Song", "A", 200, "ATV"), &s("Song (Remix)", "A", 200, "ATV")));
        assert!(!same_song(&s("Song", "A", 200, "ATV"), &s("Song (Acoustic Version)", "A", 200, "ATV")));
        assert!(!same_song(&s("Song", "A", 200, "ATV"), &s("Song", "B", 200, "ATV")));
        assert!(!same_song(&s("Song", "A", 200, "ATV"), &s("Song", "A & B", 200, "ATV")));
        assert!(!same_song(&s("Despacito", "Luis Fonsi", 229, "ATV"), &s("Despacito (feat. Justin Bieber)", "Luis Fonsi", 229, "ATV")));
        assert!(!same_song(&s("Intro", "A", 80, "ATV"), &s("Intro", "A", 165, "ATV")), "two recordings: their lengths differ");
        assert!(!same_song(&s("Take My Breath", "The Weeknd", 339, "ATV"), &s("Take My Breath (Official Music Video)", "The Weeknd", 225, "OMV")),
                "the album's longer version and the single's video");
        assert!(!same_song(&s("", "A", 0, ""), &s("", "A", 0, "")));
        assert!(!same_song(&s("Song", "", 0, ""), &s("Song", "", 0, "")));
    }
}

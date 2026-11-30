//! Signed-out YouTube Music: the page layout from music.youtube.com's own web client (WEB_REMIX),
//! flattened into sections of rows for the player's Sony-style lists, and the audio stream from
//! the visionOS client, which answers with plain stream URLs (no JavaScript, no PO token).
//!
//! No account, no cookies: what a signed-out browser sees.

use crate::{auth, jsc};
use serde_json::{json, Value};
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
}

fn is_zero(v: &u32) -> bool {
    *v == 0
}

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct Section {
    pub title: String,
    pub items: Vec<Item>,
}

#[derive(Clone, Debug, Default, serde::Serialize)]
pub struct Page {
    pub title: String,
    pub subtitle: String,
    pub th: String,
    pub sections: Vec<Section>,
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
    /// the session's ids from YouTube's signed-in answers (auth.rs Ids)
    ids: Mutex<auth::Ids>,
    player: Mutex<(String, Option<Instant>)>,
}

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

fn kind_of(subtitle: &str, video: &str, browse: &str) -> String {
    let first = subtitle.split(" • ").next().unwrap_or("").trim().to_lowercase();
    let k = match first.as_str() {
        "song" => "song",
        "video" => "video",
        "album" => "album",
        "single" => "single",
        "ep" => "ep",
        "playlist" => "playlist",
        "artist" => "artist",
        "profile" => "profile",
        "episode" => "episode",
        "podcast" => "podcast",
        _ => "",
    };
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

/// Walk the response: every section renderer opens a section, every item renderer adds a row to the
/// innermost open section. Untitled neighbours (search puts each result in its own) are merged.
fn walk(v: &Value, out: &mut Vec<Section>, cur: &mut Option<usize>) {
    match v {
        Value::Object(m) => {
            for (k, child) in m {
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
                    let idx = reuse.unwrap_or_else(|| {
                        out.push(Section { title, items: vec![] });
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

fn page_from(resp: &Value) -> Page {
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
            break;
        }
    }
    page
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
}

impl Client {
    /// YouTube's language (hl) for requests
    pub fn hl(&self) -> String {
        self.hl.lock().unwrap().clone()
    }

    pub fn new() -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(std::time::Duration::from_secs(10))
            .timeout_read(std::time::Duration::from_secs(20))
            .build();
        Client { agent, gl: "US".into(), hl: Mutex::new("en".into()), session: Mutex::new(auth::Session::load()), account: Mutex::new(String::new()), ids: Mutex::new(auth::Ids::default()), player: Mutex::new((String::new(), None)) }
    }

    pub fn agent(&self) -> &ureq::Agent {
        &self.agent
    }

    fn music(&self, endpoint: &str, extra: Value) -> Result<Value, String> {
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
            for (k, v) in signed.map(|s| s.headers("https://music.youtube.com", &ids)).unwrap_or_default() {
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
        let v: Value = serde_json::from_reader(resp.into_reader()).map_err(|e| format!("{endpoint}: {e}"))?;
        if signed {
            self.learn_ids(&v);
        }
        Ok(v)
    }

    /// A signed-in web page's settings (`ytcfg`): DATASYNC_ID, VISITOR_DATA, SESSION_INDEX and
    /// LOGGED_IN, read as text (the page is only searched, nothing in it is run). Returns
    /// (ids, logged in, page bytes).
    pub fn page_ids(&self, url: &str, ua: &str) -> Result<(auth::Ids, bool, usize), String> {
        let session = self.session.lock().unwrap().clone().ok_or("not signed in")?;
        let r = self.agent.get(url).set("User-Agent", ua).set("Cookie", &session.header())
            .call().map_err(|e| format!("{url}: {e}"))?;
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

    /// What YouTube Music would play after `video` (its radio), the track itself first.
    pub fn up_next(&self, video: &str) -> Result<Vec<Item>, String> {
        let resp = self.music("next", json!({ "videoId": video, "isAudioOnly": true,
                                              "playlistId": format!("RDAMVM{video}") }))?;
        let mut secs = vec![];
        let mut cur = None;
        walk(&resp, &mut secs, &mut cur);
        let mut seen = std::collections::HashSet::new();
        Ok(secs
            .into_iter()
            .flat_map(|s| s.items)
            .filter(|i| !i.v.is_empty() && seen.insert(i.v.clone()))
            .collect())
    }

    pub fn signed_in(&self) -> bool {
        self.session.lock().unwrap().is_some()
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
        let r = self.agent.get(&url).set("User-Agent", TV_COBALT_UA).call().map_err(|e| format!("player: {e}"))?;
        let mut s = String::new();
        use std::io::Read;
        r.into_reader().take(16 * 1024 * 1024).read_to_string(&mut s).map_err(|e| e.to_string())?;
        Ok(s)
    }

    /// A track's AAC stream, signed in, from YouTube's TV client: its stream address made usable
    /// with the prepared player (jsc.rs), as YouTube's TV app does.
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
            let body = json!({
                "context": { "client": client },
                "videoId": video,
                "playbackContext": { "contentPlaybackContext": { "html5Preference": "HTML5_PREF_WANTS", "signatureTimestamp": sts } },
                "contentCheckOk": true, "racyCheckOk": true
            });
            let mut req = self.agent.post(PLAYER_API)
                .set("Content-Type", "application/json")
                .set("User-Agent", ua)
                .set("Origin", "https://www.youtube.com")
                .set("X-YouTube-Client-Name", "7")
                .set("X-YouTube-Client-Version", version);
            for (k, v) in session.headers("https://www.youtube.com", &ids) {
                req = req.set(&k, &v);
            }
            let resp: Value = match req.send_string(&body.to_string()) {
                Ok(r) => serde_json::from_reader(r.into_reader()).map_err(|e| format!("player: {e}"))?,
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
            let audio: Vec<&Value> = formats.iter().filter(|f| {
                f["mimeType"].as_str().unwrap_or("").starts_with("audio/mp4") && f.get("drmFamilies").is_none()
                    && (f.get("url").is_some() || f.get("signatureCipher").is_some() || f.get("cipher").is_some())
            }).collect();
            let pick = audio.iter().find(|f| f["itag"] == 141).or_else(|| audio.iter().find(|f| f["itag"] == 140))
                .or_else(|| audio.iter().max_by_key(|f| f["bitrate"].as_u64().unwrap_or(0)));
            let Some(f) = pick else { why = "no AAC stream offered (or only with DRM)".into(); continue };
            let (mut url, s, sp) = if let Some(u) = f["url"].as_str() {
                (u.to_string(), None, "sig".to_string())
            } else {
                let c = form_decode(f["signatureCipher"].as_str().or(f["cipher"].as_str()).unwrap_or(""));
                let get = |k: &str| c.iter().find(|(a, _)| a == k).map(|(_, b)| b.clone());
                (get("url").unwrap_or_default(), get("s"), get("sp").unwrap_or_else(|| "signature".into()))
            };
            if url.is_empty() { why = "no stream address".into(); continue; }
            let n = query_param(&url, "n");
            let (nm, sm) = jsc::solve(&id, n.as_slice(), s.as_slice())?;
            if let Some(n) = &n {
                let solved = nm.get(n).ok_or("the player did not solve n")?;
                url = replace_param(&url, "n", solved);
            }
            if let Some(s) = &s {
                let solved = sm.get(s).ok_or("the player did not solve sig")?;
                url = format!("{url}&{sp}={}", pct_encode(solved));
            }
            let vd = &resp["videoDetails"];
            return Ok(Stream {
                url,
                length: f["contentLength"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
                mime: f["mimeType"].as_str().unwrap_or_default().to_string(),
                title: vd["title"].as_str().unwrap_or_default().to_string(),
                author: vd["author"].as_str().unwrap_or_default().trim_end_matches(" - Topic").to_string(),
                seconds: vd["lengthSeconds"].as_str().and_then(|s| s.parse().ok()).unwrap_or(0),
                th: biggest_thumb(&vd["thumbnail"]),
                ua: ua.to_string(),
            });
        }
        Err(if why.is_empty() { "not playable".into() } else { why })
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
        let status = str_at(&resp, "/playabilityStatus/status");
        if status != "OK" {
            let reason = str_at(&resp, "/playabilityStatus/reason");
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
        })
    }
}

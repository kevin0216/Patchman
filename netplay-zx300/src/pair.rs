//! Signing in from the owner's phone or computer. While the Walkman's sign-in screen is open, a
//! small web server on the Walkman (port 49500) serves a page (pair.html) and takes a 6-digit code
//! shown on the Walkman's screen with every request that changes something. On that page the owner:
//!   1. pastes their YouTube cookies (cookies.txt or a Cookie header) -> POST /pair
//!      kept by auth.rs, checked with YouTube's account menu;
//!   2. their browser fetches YouTube's TV player code through the Walkman (GET /player.js) and
//!      prepares it with yt-dlp's solver scripts (GET /worker.js), the ~220 MB step the Walkman
//!      cannot do, then sends it back -> POST /prepared, which the Walkman checks by solving the
//!      same test value itself (56 MB, ~5 s) before keeping it (jsc.rs).
//! The server stops when the screen closes, after 15 minutes, or after 5 wrong codes.
//! Cookie values are never logged or shown; the account's name is shown on the Walkman only.

use crate::{auth, jsc, yt};
use serde_json::{json, Value};
use std::io::Read;
use std::net::{Ipv4Addr, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tiny_http::{Header, Method, Request, Response};

pub const PORT: u16 = 49500;
const OPEN_FOR: Duration = Duration::from_secs(15 * 60);
const TEST_N: &str = "ZzYyXxWwVvUuTt1234";
const PAGE: &str = include_str!("pair.html");

pub struct Pairing {
    pub code: String,
    /// (r43: the address it is reached at, again after a change of network: readdress)
    pub url: Mutex<String>,
    port: u16,
    /// what the Walkman's screen says
    pub status: Mutex<String>,
    /// "waiting", "working", "done" or "error"
    pub step: Mutex<String>,
    stop: AtomicBool,
    bad: AtomicU32,
    until: Instant,
    player: Mutex<Option<(String, Arc<String>)>>,
}

impl Pairing {
    pub fn active(&self) -> bool {
        !self.stop.load(Ordering::SeqCst) && Instant::now() < self.until
    }
    pub fn stop(&self) {
        self.stop.store(true, Ordering::SeqCst);
    }
    fn set(&self, step: &str, status: &str) {
        *self.step.lock().unwrap() = step.into();
        *self.status.lock().unwrap() = status.into();
    }
    /// r43: the network changed: the page's address as it is now (the server listens on every
    /// address; the screen showed the old one)
    pub fn readdress(&self) {
        if let Some(ip) = own_ip() {
            *self.url.lock().unwrap() = url_of(ip, self.port);
        }
    }
}

fn url_of(ip: Ipv4Addr, port: u16) -> String {
    if port == 80 { format!("http://{ip}/") } else { format!("http://{ip}:{port}/") }
}

fn own_ip() -> Option<Ipv4Addr> {
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("239.255.255.250:1900").ok()?;
    match s.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

fn random_code() -> String {
    let mut b = [0u8; 8];
    if let Ok(mut f) = std::fs::File::open("/dev/urandom") {
        let _ = f.read_exact(&mut b);
    }
    format!("{:06}", u64::from_le_bytes(b) % 1_000_000)
}

/// Open the pairing page; `signed_in` runs after the owner signed in (to let YouTube be asked again).
pub fn start(yt: Arc<yt::Client>, signed_in: Arc<dyn Fn() + Send + Sync>) -> Result<Arc<Pairing>, String> {
    let ip = own_ip().ok_or("Connect the Walkman to Wi-Fi first.")?;
    let (server, port) = (PORT..PORT + 10)
        .find_map(|p| tiny_http::Server::http((Ipv4Addr::UNSPECIFIED, p)).ok().map(|s| (s, p)))
        .ok_or("The sign-in page could not be opened.")?;
    let p = Arc::new(Pairing {
        code: random_code(),
        url: Mutex::new(url_of(ip, port)),
        port,
        status: Mutex::new("Waiting for your phone or computer…".into()),
        step: Mutex::new("waiting".into()),
        stop: AtomicBool::new(false),
        bad: AtomicU32::new(0),
        until: Instant::now() + OPEN_FOR,
        player: Mutex::new(None),
    });
    let p2 = p.clone();
    std::thread::Builder::new()
        .name("pair".into())
        .spawn(move || {
            eprintln!("[netplayd] sign-in page open on port {port}");
            while p2.active() {
                match server.recv_timeout(Duration::from_millis(500)) {
                    Ok(Some(req)) => {
                        let (p, yt, cb) = (p2.clone(), yt.clone(), signed_in.clone());
                        std::thread::spawn(move || handle(&p, &yt, &*cb, req));
                    }
                    Ok(None) => {}
                    Err(_) => break,
                }
            }
            if *p2.step.lock().unwrap() == "waiting" && Instant::now() >= p2.until {
                p2.set("error", "The sign-in page closed after 15 minutes.");
            }
            *p2.player.lock().unwrap() = None;
            eprintln!("[netplayd] sign-in page closed");
        })
        .map_err(|e| e.to_string())?;
    Ok(p)
}

/// r45: the page in the Walkman's language (yt.hl: en, ja or zh-TW; pair.html holds the
/// translations), in "refresh" mode while the sign-in works (only YouTube's player is prepared then:
/// the page is opened for nothing else, serve.rs)
pub fn page(lang: &str, refresh: bool) -> String {
    let lang = match lang { "ja" | "zh-TW" => lang, _ => "en" };
    PAGE.replacen("__LANG__", lang, 1).replacen("__MODE__", if refresh { "refresh" } else { "signin" }, 1)
}

fn ctype(v: &str) -> Header {
    Header::from_bytes("Content-Type", v).unwrap()
}

fn reply(req: Request, status: u16, body: Value) {
    let _ = req.respond(Response::from_string(body.to_string()).with_status_code(status).with_header(ctype("application/json")).with_header(Header::from_bytes("Cache-Control", "no-store").unwrap()));
}

fn query(url: &str, key: &str) -> String {
    url.split_once('?')
        .map(|(_, q)| q.split('&').find_map(|kv| kv.split_once('=').filter(|(k, _)| *k == key).map(|(_, v)| v.to_string())).unwrap_or_default())
        .unwrap_or_default()
}

fn read_body(req: &mut Request, max: usize) -> Result<String, String> {
    let mut s = String::new();
    req.as_reader().take(max as u64 + 1).read_to_string(&mut s).map_err(|_| "The page sent something unreadable.".to_string())?;
    if s.len() > max {
        return Err("That is too big.".into());
    }
    Ok(s)
}

/// The code check: false (and the request answered) when it is wrong; 5 wrong codes close the page.
fn code_ok(p: &Pairing, given: &str) -> bool {
    let given = given.trim();
    let same = given.len() == p.code.len() && given.bytes().zip(p.code.bytes()).fold(0u8, |a, (x, y)| a | (x ^ y)) == 0;
    if !same {
        let n = p.bad.fetch_add(1, Ordering::SeqCst) + 1;
        if n >= 5 {
            p.set("error", "Sign-in stopped after 5 wrong codes. Open it again to get a new code.");
            p.stop();
        }
    }
    same
}

fn handle(p: &Pairing, yt: &yt::Client, signed_in: &(dyn Fn() + Send + Sync), mut req: Request) {
    let url = req.url().to_string();
    let path = url.split('?').next().unwrap_or("").to_string();
    let method = req.method().clone();
    match (method, path.as_str()) {
        (Method::Get, "/") => {
            let html = page(&yt.hl(), yt.sign_in_valid());
            let _ = req.respond(Response::from_string(html).with_header(ctype("text/html; charset=utf-8")).with_header(Header::from_bytes("Cache-Control", "no-store").unwrap()));
        }
        (Method::Get, "/worker.js") => match jsc::solver_script() {
            Ok(s) => {
                let js = format!("{s}\nonmessage = function (e) {{ var r; try {{ r = jsc(e.data); }} catch (x) {{ r = {{ type: 'error', error: String(x) }}; }} postMessage(r); }};\n");
                let _ = req.respond(Response::from_string(js).with_header(ctype("application/javascript; charset=utf-8")));
            }
            Err(e) => reply(req, 500, json!({ "error": e })),
        },
        (Method::Get, "/player.js") => {
            if !code_ok(p, &query(&url, "code")) {
                return reply(req, 403, json!({ "error": "That code is not the one on the Walkman." }));
            }
            p.set("working", "Your browser is getting YouTube's player…");
            let cached = p.player.lock().unwrap().clone();
            let got = match cached {
                Some(c) => Ok(c),
                None => yt.player_id().and_then(|id| yt.tv_player_js(&id).map(|js| (id, Arc::new(js)))),
            };
            match got {
                Ok((id, js)) => {
                    *p.player.lock().unwrap() = Some((id.clone(), js.clone()));
                    p.set("working", "Your browser is preparing YouTube's player…");
                    let _ = req.respond(Response::from_string(js.as_str()).with_header(ctype("application/javascript; charset=utf-8")).with_header(Header::from_bytes("X-Player-Id", id.as_bytes()).unwrap()));
                }
                Err(e) => {
                    p.set("error", &format!("Could not get YouTube's player: {e}"));
                    reply(req, 502, json!({ "error": format!("The Walkman could not get YouTube's player: {e}") }));
                }
            }
        }
        (Method::Post, "/pair") => {
            let body = match read_body(&mut req, 256 * 1024) {
                Ok(b) => b,
                Err(e) => return reply(req, 400, json!({ "error": e })),
            };
            let v: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
            drop(body);
            if !code_ok(p, v["code"].as_str().unwrap_or("")) {
                return reply(req, 403, json!({ "error": "That code is not the one on the Walkman." }));
            }
            // r45: no other sign-in while this one works (Sign out on the Walkman first)
            if yt.sign_in_valid() {
                return reply(req, 409, json!({ "error": "The Walkman is already signed in." }));
            }
            let session = auth::parse(v["cookies"].as_str().unwrap_or(""));
            if session.sapisid().0.is_none() {
                return reply(req, 400, json!({ "error": "No SAPISID cookie in what you pasted. Paste all of youtube.com's cookies (the whole cookies.txt)." }));
            }
            p.set("working", "Checking your sign-in with YouTube…");
            let before = yt.session.lock().unwrap().replace(session.clone());
            yt.reset_ids();
            match yt.account() {
                Ok(Some(name)) => {
                    if let Err(e) = session.save() {
                        *yt.session.lock().unwrap() = before;
                        p.set("error", "The sign-in could not be saved.");
                        return reply(req, 500, json!({ "error": format!("The Walkman could not save the sign-in: {e}") }));
                    }
                    *yt.account.lock().unwrap() = name.clone();
                    yt.refused.store(false, Ordering::SeqCst);
                    yt.reset_web();      // r45: YouTube Music's web client afresh for this sign-in
                    yt.ensure_ids();
                    signed_in();
                    eprintln!("[netplayd] signed in");
                    p.set("working", &format!("Signed in as {name}. Your browser is preparing YouTube's player…"));
                    reply(req, 200, json!({ "ok": true, "account": name }));
                }
                Ok(None) => {
                    *yt.session.lock().unwrap() = before;
                    p.set("waiting", "YouTube did not accept those cookies. Waiting for your phone or computer…");
                    reply(req, 400, json!({ "error": "YouTube did not accept those cookies (signed out, or they expired). Export them again from a fresh private window." }))
                }
                Err(e) => {
                    *yt.session.lock().unwrap() = before;
                    p.set("waiting", "YouTube could not be reached. Waiting for your phone or computer…");
                    reply(req, 502, json!({ "error": format!("The Walkman could not reach YouTube to check the sign-in ({e}).") }))
                }
            }
        }
        (Method::Post, "/prepared") => {
            if !code_ok(p, &query(&url, "code")) {
                return reply(req, 403, json!({ "error": "That code is not the one on the Walkman." }));
            }
            let id: String = query(&url, "id").chars().filter(|c| c.is_ascii_hexdigit()).take(16).collect();
            let want = yt::pct_decode(&query(&url, "want"));
            if id.len() != 8 || want.is_empty() {
                return reply(req, 400, json!({ "error": "The page sent an incomplete player." }));
            }
            let code = match read_body(&mut req, 16 * 1024 * 1024) {
                Ok(b) => b,
                Err(e) => return reply(req, 400, json!({ "error": e })),
            };
            p.set("working", "Checking the prepared player on the Walkman…");
            if let Err(e) = jsc::store_prepared(&id, &code) {
                p.set("error", &e);
                return reply(req, 400, json!({ "error": e }));
            }
            drop(code);
            match jsc::solve(&id, &[TEST_N.to_string()], &[]) {
                Ok((n, _)) if n.get(TEST_N) == Some(&want) => {
                    *p.player.lock().unwrap() = None;
                    let signed = yt.signed_in();
                    signed_in();
                    eprintln!("[netplayd] player {id} prepared");
                    let name = yt.account.lock().unwrap().clone();
                    p.set("done", &if !signed {
                        "The player is ready, but the Walkman is not signed in yet.".to_string()
                    } else if name.is_empty() {
                        "Ready. YouTube Music plays signed in.".to_string()
                    } else {
                        format!("Ready. YouTube Music plays signed in as {name}.")
                    });
                    reply(req, 200, json!({ "ok": true, "signedIn": signed }));
                    // r45: done, and the sign-in works: the page closes (no page while it works)
                    if yt.sign_in_valid() {
                        p.stop();
                    }
                }
                Ok(_) => {
                    let _ = std::fs::remove_file(jsc::prepared_path(&id));
                    p.set("error", "The Walkman's check of the prepared player did not match.");
                    reply(req, 400, json!({ "error": "The Walkman got a different answer from the prepared player than your browser did." }))
                }
                Err(e) => {
                    let _ = std::fs::remove_file(jsc::prepared_path(&id));
                    p.set("error", &format!("The Walkman could not run the prepared player: {e}"));
                    reply(req, 500, json!({ "error": format!("The Walkman could not run the prepared player: {e}") }))
                }
            }
        }
        _ => {
            let _ = req.respond(Response::from_string("not found").with_status_code(404));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn page_in_the_walkmans_language() {
        let p = page("zh-TW", false);
        assert!(p.contains(r#"<html lang="zh-TW" data-mode="signin">"#));
        assert!(!p.contains("__LANG__") && !p.contains("__MODE__"));
        assert!(page("ja", true).contains(r#"<html lang="ja" data-mode="refresh">"#));
        assert!(page("fr", false).contains(r#"<html lang="en" data-mode="signin">"#));
        assert!(page("\"><script>", false).contains(r#"<html lang="en""#));
    }

    /// the keys of `PAGE[from..to]`'s translation table (lines `key: "text"`)
    fn table(from: usize, to: usize) -> Vec<String> {
        let mut v: Vec<String> = PAGE[from..to].lines().filter_map(|l| {
            let (k, _) = l.trim_start().split_once(": \"")?;
            k.chars().all(|c| c.is_ascii_alphanumeric()).then(|| k.to_string())
        }).collect();
        v.sort();
        v
    }

    /// the words after each `open` in the page, up to `close`
    fn after(open: &str, close: char) -> Vec<String> {
        PAGE.split(open).skip(1).filter_map(|s| {
            let k = &s[..s.find(close)?];
            (!k.is_empty() && k.chars().all(|c| c.is_ascii_alphanumeric())).then(|| k.to_string())
        }).collect()
    }

    /// every text the page translates has its Chinese and Japanese, and nothing else is there
    #[test]
    fn page_translations_complete() {
        let (zh_at, ja_at) = (PAGE.find("\"zh-TW\": {").unwrap(), PAGE.find("\"ja\": {").unwrap());
        let end = ja_at + PAGE[ja_at..].find("\n  }\n};").unwrap();
        let (zh, ja) = (table(zh_at, ja_at), table(ja_at, end));
        assert!(zh.len() > 40, "{}", zh.len());
        assert_eq!(zh, ja);
        let mut used = after("data-t=\"", '"');
        used.extend(after("t(\"", '"'));
        used.extend(after(", \"", '"').into_iter().filter(|k| zh.contains(k)));   // ANSWERS
        used.sort();
        used.dedup();
        assert_eq!(used, zh);
    }

    /// what the page says the Walkman answered matches what it answers
    #[test]
    fn page_knows_the_walkmans_answers() {
        let src = include_str!("pair.rs");
        let mut n = 0;
        for l in src.lines().filter(|l| l.contains("\"error\": ") && !l.trim_start().starts_with("//")) {
            let Some(i) = l.find("\"error\": ") else { continue };
            let rest = &l[i + "\"error\": ".len()..];
            let lit = if let Some(r) = rest.strip_prefix("format!(\"") { r } else if let Some(r) = rest.strip_prefix('"') { r } else { continue };
            let text = &lit[..lit.find('"').unwrap()];
            let head: String = text.chars().take_while(|&c| c != '{').take(24).collect();
            let head = head.replace('.', "\\.").replace('(', "\\(");
            assert!(PAGE.contains(&format!("/^{head}")), "pair.html does not translate: {text}");
            n += 1;
        }
        assert!(n >= 10);
    }
}

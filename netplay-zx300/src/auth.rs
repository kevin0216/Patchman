//! signed-in YouTube session (never print or log any of it)

use std::time::{SystemTime, UNIX_EPOCH};

const SESSION: &str = "/data/sony-peq/runtime/youtube-session";

/// where the session is kept
fn path() -> String {
    std::env::var("NETPLAY_SESSION").unwrap_or_else(|_| SESSION.to_string())
}

#[derive(Clone, Default)]
pub struct Session {
    pub cookies: Vec<(String, String)>,
}

/// data-sync id and visitor id from `responseContext`
#[derive(Clone, Default)]
pub struct Ids {
    pub datasync: String,
    pub visitor: String,
}

impl Ids {
    /// (delegated session id, user session id)
    pub fn sessions(&self) -> (Option<String>, Option<String>) {
        if self.datasync.is_empty() {
            return (None, None);
        }
        let (first, second) = self.datasync.split_once("||").unwrap_or((&self.datasync, ""));
        let nz = |s: &str| if s.is_empty() { None } else { Some(s.to_string()) };
        if second.is_empty() { (None, nz(first)) } else { (nz(first), nz(second)) }
    }
}

fn keep(domain: &str) -> bool {
    let d = domain.trim_start_matches('.').to_ascii_lowercase();
    d == "youtube.com" || d.ends_with(".youtube.com") || d == "google.com" || d.ends_with(".google.com")
}

fn youtube(domain: &str) -> bool {
    let d = domain.trim_start_matches('.').to_ascii_lowercase();
    d == "youtube.com" || d.ends_with(".youtube.com")
}

/// cookies from cookies.txt, a Cookie header or "name=value; …"
pub fn parse(text: &str) -> Session {
    let mut out: Vec<(String, String)> = vec![];
    let mut from_youtube: Vec<bool> = vec![];
    let mut push = |k: &str, v: &str, yt: bool| {
        let k = k.trim();
        if k.is_empty() || k.contains(|c: char| c.is_whitespace() || c == ';' || c == ',') {
            return;
        }
        let v = v.trim().to_string();
        if let Some(i) = out.iter().position(|(n, _)| n == k) {
            if from_youtube[i] && !yt {
                return;
            }
            out[i].1 = v;
            from_youtube[i] = yt;
        } else {
            out.push((k.to_string(), v));
            from_youtube.push(yt);
        }
    };
    let netscape = text.lines().any(|l| l.split('\t').count() >= 7);
    if netscape {
        for line in text.lines() {
            let l = line.trim_start_matches("#HttpOnly_");
            if l.starts_with('#') {
                continue;
            }
            let f: Vec<&str> = l.split('\t').collect();
            if f.len() >= 7 && keep(f[0]) {
                push(f[5], f[6], youtube(f[0]));
            }
        }
    } else {
        let t = text.trim();
        let t = t.strip_prefix("Cookie:").or_else(|| t.strip_prefix("cookie:")).unwrap_or(t);
        for part in t.split(';') {
            if let Some((k, v)) = part.split_once('=') {
                push(k, v, true);
            }
        }
    }
    Session { cookies: out }
}

/// mark a sign-in YouTube refused, so a restart won't retry it
fn refused_path() -> String {
    format!("{}-refused", path())
}

pub fn refused_mark() -> bool {
    std::path::Path::new(&refused_path()).exists()
}

pub fn set_refused_mark(on: bool) {
    if on {
        let _ = std::fs::write(refused_path(), b"1\n");
    } else {
        let _ = std::fs::remove_file(refused_path());
    }
}

/// when the saved session last changed, Unix seconds
pub fn saved_at() -> Option<u64> {
    std::fs::metadata(path()).ok()?.modified().ok()?.duration_since(UNIX_EPOCH).ok().map(|d| d.as_secs())
}

impl Session {
    pub fn load() -> Option<Session> {
        let t = std::fs::read_to_string(path()).ok()?;
        let s = parse(&t);
        if s.sapisid().0.is_some() { Some(s) } else { None }
    }

    pub fn save(&self) -> std::io::Result<()> {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        // Renewals save from more than one thread, so one write at a time
        static ONE: std::sync::Mutex<()> = std::sync::Mutex::new(());
        let _one = ONE.lock().unwrap_or_else(|e| e.into_inner());
        let tmp = format!("{}.tmp", path());
        let mut f = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&tmp)?;
        f.write_all(self.header().as_bytes())?;
        f.sync_all()?;
        std::fs::rename(&tmp, path())
    }

    pub fn clear() {
        let _ = std::fs::remove_file(path());
        set_refused_mark(false);
    }

    /// apply Set-Cookie headers, returns names changed or added
    pub fn renew(&mut self, set_cookies: &[&str]) -> Vec<String> {
        let mut changed: Vec<String> = vec![];
        for sc in set_cookies {
            let mut parts = sc.split(';');
            let Some((k, v)) = parts.next().and_then(|p| p.split_once('=')) else { continue };
            let (k, v) = (k.trim(), v.trim());
            let mut gone = v.is_empty() || v == "EXPIRED" || v == "deleted";
            let mut site_wide = false;
            for a in parts {
                let (an, av) = a.split_once('=').map(|(n, v)| (n.trim().to_ascii_lowercase(), v.trim())).unwrap_or_default();
                match an.as_str() {
                    "max-age" => gone |= av.parse::<i64>().map_or(false, |s| s <= 0),
                    "expires" => gone |= av.split(|c: char| !c.is_ascii_digit()).filter(|w| w.len() == 4)
                        .filter_map(|w| w.parse::<u32>().ok()).any(|y| y < 2000),
                    "domain" => {
                        gone |= !youtube(av);
                        site_wide = av.trim_start_matches('.').eq_ignore_ascii_case("youtube.com");
                    }
                    _ => {}
                }
            }
            if gone {
                continue;
            }
            if k.is_empty() || k.contains(|c: char| c.is_whitespace() || c == ',') {
                continue;
            }
            let fresh = match self.cookies.iter_mut().find(|(n, _)| n == k) {
                Some(e) if e.1 != v => {
                    e.1 = v.to_string();
                    true
                }
                Some(_) => false,
                None if site_wide => {
                    self.cookies.push((k.to_string(), v.to_string()));
                    true
                }
                None => false,
            };
            if fresh && !changed.iter().any(|c| c == k) {
                changed.push(k.to_string());
            }
        }
        changed
    }

    /// same account (SAPISID)
    pub fn same_account(&self, other: &Session) -> bool {
        let (a, b) = (self.sapisid().0, other.sapisid().0);
        a.is_some() && a == b
    }

    /// the Cookie header
    pub fn header(&self) -> String {
        self.cookies.iter().map(|(k, v)| format!("{k}={v}")).collect::<Vec<_>>().join("; ")
    }

    fn get(&self, name: &str) -> Option<String> {
        self.cookies.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone()).filter(|v| !v.is_empty())
    }

    /// (SAPISID, __Secure-1PAPISID, __Secure-3PAPISID)
    pub fn sapisid(&self) -> (Option<String>, Option<String>, Option<String>) {
        let p3 = self.get("__Secure-3PAPISID");
        (self.get("SAPISID").or_else(|| p3.clone()), self.get("__Secure-1PAPISID"), p3)
    }

    /// authorization value for `origin`
    pub fn authorization(&self, origin: &str, user: Option<&str>) -> Option<String> {
        let ts = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0).to_string();
        self.authorization_at(&ts, origin, user)
    }

    fn authorization_at(&self, ts: &str, origin: &str, user: Option<&str>) -> Option<String> {
        let (a, b, c) = self.sapisid();
        let mut parts = vec![];
        for (scheme, sid) in [("SAPISIDHASH", a), ("SAPISID1PHASH", b), ("SAPISID3PHASH", c)] {
            if let Some(sid) = sid {
                let (input, suffix) = match user {
                    Some(u) => (format!("{u} {ts} {sid} {origin}"), "_u"),
                    None => (format!("{ts} {sid} {origin}"), ""),
                };
                parts.push(format!("{scheme} {ts}_{}{suffix}", hex(&sha1(input.as_bytes()))));
            }
        }
        if parts.is_empty() { None } else { Some(parts.join(" ")) }
    }

    /// headers for a signed-in request to `origin`
    pub fn headers(&self, origin: &str, ids: &Ids) -> Vec<(String, String)> {
        let (delegated, user) = ids.sessions();
        let mut h = vec![("Cookie".to_string(), self.header()), ("X-Goog-AuthUser".into(), "0".into())];
        if let Some(d) = delegated {
            h.push(("X-Goog-PageId".into(), d));
        }
        if let Some(a) = self.authorization(origin, user.as_deref()) {
            h.push(("Authorization".into(), a));
            h.push(("X-Origin".into(), origin.into()));
        }
        if !ids.visitor.is_empty() {
            h.push(("X-Goog-Visitor-Id".into(), ids.visitor.clone()));
        }
        h
    }
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

/// SHA-1 (FIPS 180-4), for the SAPISIDHASH header only
pub fn sha1(data: &[u8]) -> [u8; 20] {
    let mut h: [u32; 5] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
    let mut msg = data.to_vec();
    let bits = (data.len() as u64).wrapping_mul(8);
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&bits.to_be_bytes());
    for chunk in msg.chunks(64) {
        let mut w = [0u32; 80];
        for i in 0..16 {
            w[i] = u32::from_be_bytes([chunk[4 * i], chunk[4 * i + 1], chunk[4 * i + 2], chunk[4 * i + 3]]);
        }
        for i in 16..80 {
            w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotate_left(1);
        }
        let (mut a, mut b, mut c, mut d, mut e) = (h[0], h[1], h[2], h[3], h[4]);
        for (i, wi) in w.iter().enumerate() {
            let (f, k) = match i {
                0..=19 => ((b & c) | (!b & d), 0x5A827999),
                20..=39 => (b ^ c ^ d, 0x6ED9EBA1),
                40..=59 => ((b & c) | (b & d) | (c & d), 0x8F1BBCDC),
                _ => (b ^ c ^ d, 0xCA62C1D6),
            };
            let t = a.rotate_left(5).wrapping_add(f).wrapping_add(e).wrapping_add(k).wrapping_add(*wi);
            e = d;
            d = c;
            c = b.rotate_left(30);
            b = a;
            a = t;
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
        h[4] = h[4].wrapping_add(e);
    }
    let mut out = [0u8; 20];
    for i in 0..5 {
        out[4 * i..4 * i + 4].copy_from_slice(&h[i].to_be_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sha1_known() {
        assert_eq!(hex(&sha1(b"abc")), "a9993e364706816aba3e25717850c26c9cd0d89d");
        assert_eq!(hex(&sha1(b"")), "da39a3ee5e6b4b0d3255bfef95601890afd80709");
    }
    /// renew keeps new values, ignores deletions and other domains
    #[test]
    fn renew_keeps_youtubes_new_values() {
        let mut s = parse("SAPISID=a; __Secure-1PSIDTS=old1; __Secure-3PSIDTS=old3; SIDCC=c; YSC=y; LOGIN_INFO=l");
        let changed = s.renew(&[
            "__Secure-1PSIDTS=new1; Domain=.youtube.com; Expires=Fri, 03-Dec-2027 05:00:00 GMT; Path=/; Secure; HttpOnly; Priority=HIGH",
            "__Secure-3PSIDTS=new3; Domain=.youtube.com; Path=/; Secure; HttpOnly; SameSite=none",
            "SIDCC=c; Domain=.youtube.com; Path=/",
            "YSC=; Domain=.youtube.com; Max-Age=0",
            "LOGIN_INFO=EXPIRED; Domain=.youtube.com",
            "SAPISID=evil; Domain=.google.com",
            "NEWONE=n; Domain=.youtube.com; Path=/",
            "HOSTONLY=h; Path=/",
            "__Secure-1PSIDTS=new1b; Domain=youtube.com; Expires=Thu, 01-Jan-1970 00:00:01 GMT",
        ]);
        assert_eq!(changed, ["__Secure-1PSIDTS", "__Secure-3PSIDTS", "NEWONE"]);
        assert_eq!(s.header(), "SAPISID=a; __Secure-1PSIDTS=new1; __Secure-3PSIDTS=new3; SIDCC=c; YSC=y; LOGIN_INFO=l; NEWONE=n");
        assert!(s.same_account(&parse("SAPISID=a; SID=other")));
        assert!(!s.same_account(&parse("SAPISID=b")));
        assert!(!parse("SID=x").same_account(&parse("SID=x")));
    }

    /// cookies.txt with both domains: youtube.com's cookie wins
    #[test]
    fn cookies_txt_prefers_youtubes_cookie() {
        let t = ".youtube.com\tTRUE\t/\tTRUE\t0\t__Secure-1PSIDTS\tyt\n.google.com\tTRUE\t/\tTRUE\t0\t__Secure-1PSIDTS\tgoog\n\
                 .google.com\tTRUE\t/\tTRUE\t0\tNID\tn\n.google.com\tTRUE\t/\tTRUE\t0\tSAPISID\tg\n.youtube.com\tTRUE\t/\tTRUE\t0\tSAPISID\ty\n";
        assert_eq!(parse(t).header(), "__Secure-1PSIDTS=yt; NID=n; SAPISID=y");
    }

    #[test]
    fn parses_header_and_netscape() {
        let s = parse("Cookie: SID=a; SAPISID=b; X=c");
        assert_eq!(s.sapisid().0.as_deref(), Some("b"));
        let n = parse("# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t0\tSAPISID\tzz\n.example.com\tTRUE\t/\tFALSE\t0\tOTHER\tq\n#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t0\tSID\tyy\n");
        assert_eq!(n.header(), "SAPISID=zz; SID=yy");
        assert!(n.authorization("https://www.youtube.com", None).unwrap().starts_with("SAPISIDHASH "));
    }
    #[test]
    fn user_session_hash() {
        // As yt-dlp: sha1("u ts sid origin"), then "_u"
        let s = parse("SAPISID=abc");
        let want = format!("SAPISIDHASH 1700000000_{}_u", hex(&sha1(b"42 1700000000 abc https://www.youtube.com")));
        assert_eq!(s.authorization_at("1700000000", "https://www.youtube.com", Some("42")).unwrap(), want);
        let ids = Ids { datasync: "42||".into(), visitor: String::new() };
        assert_eq!(ids.sessions(), (None, Some("42".to_string())));
        let ids = Ids { datasync: "7||42".into(), visitor: String::new() };
        assert_eq!(ids.sessions(), (Some("7".to_string()), Some("42".to_string())));
    }
}

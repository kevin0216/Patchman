//! r45 (owner: "Add it", after YouTube refused the sign-in about half an hour after each paste):
//! the signed-in YouTube session kept up to date as a browser keeps it. Google's short-lived
//! session cookies (__Secure-1PSIDTS, __Secure-3PSIDTS, SIDCC and the two __Secure-?PSIDCC) are
//! replaced by a signed-in browser about every ten minutes, and by YouTube's answers; netplayd kept
//! sending the values pasted at sign-in. Two parts:
//! - every signed-in answer's Set-Cookie is kept (yt.rs keep_cookies, auth.rs Session::renew);
//! - this thread renews the session as YouTube's pages do: the page
//!   accounts.youtube.com/RotateCookiesPage gives a number (its `init('…', m, o, l)`), which is
//!   posted to accounts.youtube.com/RotateCookies as `[m, "…", o, l]`; the answer sets the new
//!   cookies and says when to renew next (`)]}'` then `[["identity.hfcr", seconds], …]`). The
//!   same exchange as the browser's (catbus #59, 2026-11; music-assistant #7075). When the page has
//!   no such number, Gemini-API's placeholder body is posted instead.
//! Every ten minutes or as YouTube says (5 minutes to an hour), by the wall clock (the Walkman's
//! sleep stops the monotonic one); a failure waits 5 minutes, doubled each time, an hour at most.
//! Not while signed out, while YouTube refuses the sign-in (yt.rs refused), or without a network.
//! Only one side may renew a session: a browser window left open with the same sign-in renews it
//! too, and the copy that falls behind is signed out (the pairing page says to close the private
//! window). Nothing here logs a cookie's value; the first renewal of each start and sign-in is
//! logged by the cookies' names, later ones in debug mode only.

use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

pub const PAGE: &str = "https://accounts.youtube.com/RotateCookiesPage?origin=https://www.youtube.com&yt_pid=1";
pub const ROTATE: &str = "https://accounts.youtube.com/RotateCookies";
/// Gemini-API's body for Google's RotateCookies, which YouTube's takes too (music-assistant #7075)
pub const PLACEHOLDER: &str = "[000,\"-0000000000000000000\"]";
const EVERY: u64 = 600;
const LEAST: u64 = 300;
const MOST: u64 = 3600;
const FIRST_FAIL: u64 = 300;
/// How often the thread looks at the clock (owner, r44: few wake-ups)
const TICK: Duration = Duration::from_secs(60);

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// The renewal body from RotateCookiesPage: its `init('<number>', m, o, l)` as `[m, "<number>",
/// o, l]` (m, o and l as numbers, null when 0 or not numbers, as the browser's page sends them).
pub fn body_from_page(page: &str) -> Option<String> {
    let mut rest = page;
    while let Some(i) = rest.find("init('") {
        let after = &rest[i + 6..];
        rest = after;
        let Some(end) = after.find('\'') else { break };
        let token = &after[..end];
        let digits = token.strip_prefix('-').unwrap_or(token);
        if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
            continue;
        }
        let args = &after[end + 1..];
        let args = &args[..args.find(')').unwrap_or(args.len()).min(200)];
        let mut nums = args.split(',').skip(1).map(|a| {
            let a = a.trim().trim_matches(|c| c == '\'' || c == '"');
            a.parse::<i64>().ok().filter(|n| *n != 0).map_or(Value::Null, |n| json!(n))
        });
        let (m, o, l) = (nums.next().unwrap_or(Value::Null), nums.next().unwrap_or(Value::Null), nums.next().unwrap_or(Value::Null));
        return Some(json!([m, token, o, l]).to_string());
    }
    None
}

/// When to renew next, from RotateCookies' answer (`)]}'` then `[["identity.hfcr", seconds], …]`),
/// within 5 minutes and an hour; 10 minutes when it does not say.
pub fn next_from_answer(text: &str) -> u64 {
    let t = text.trim_start();
    let t = t.strip_prefix(")]}'").unwrap_or(t);
    serde_json::from_str::<Value>(t).ok()
        .and_then(|v| v.pointer("/0/1").and_then(|n| n.as_f64().or_else(|| n.as_str().and_then(|s| s.parse().ok()))))
        .filter(|n| *n > 0.0)
        .map_or(EVERY, |n| (n as u64).clamp(LEAST, MOST))
}

/// The first renewal of a start: the saved session's last change (a renewal or a sign-in) plus
/// ten minutes, at least half a minute from now (the network first), at most ten minutes from now.
pub fn first_due(now: u64, saved_at: Option<u64>) -> u64 {
    let due = saved_at.map_or(now, |s| s.saturating_add(EVERY));
    due.clamp(now + 30, now + EVERY)
}

/// Waiting after `fails` failures in a row: 5 minutes, doubled each time, an hour at most.
pub fn after_failures(fails: u32) -> u64 {
    FIRST_FAIL.saturating_mul(1u64 << fails.saturating_sub(1).min(8)).min(MOST)
}

pub fn spawn(yt: Arc<crate::yt::Client>) {
    std::thread::Builder::new()
        .name("renew".into())
        .stack_size(256 * 1024)
        .spawn(move || run(&yt))
        .ok();
}

fn run(yt: &crate::yt::Client) {
    let key = |yt: &crate::yt::Client| yt.session.lock().unwrap().as_ref().and_then(|s| s.sapisid().0);
    let mut account = key(yt);
    let mut due = first_due(now(), crate::auth::saved_at());
    let (mut fails, mut told) = (0u32, false);
    loop {
        std::thread::sleep(TICK);
        let k = key(yt);
        if k != account {
            // signed in again (its cookies are fresh), or signed out
            account = k;
            due = now() + EVERY;
            (fails, told) = (0, false);
        }
        if account.is_none() || yt.refused.load(std::sync::atomic::Ordering::SeqCst) {
            continue;
        }
        let t = now();
        if t < due {
            if due - t > MOST {
                due = t + EVERY; // the clock was set back
            }
            continue;
        }
        if !crate::net::up() {
            continue;
        }
        match yt.renew_session() {
            Ok((next, names)) => {
                fails = 0;
                due = t + next;
                if !told || crate::logq::debug() {
                    told = true;
                    let what = if names.is_empty() { "YouTube set no new cookies".to_string() } else { format!("new {}", names.join(", ")) };
                    eprintln!("[netplayd] renew: the sign-in renewed ({what}); next in {} min", next / 60);
                }
            }
            Err(e) => {
                fails += 1;
                let wait = after_failures(fails);
                due = t + wait;
                eprintln!("[netplayd] renew: {e}; again in {} min", wait / 60);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn body_from_the_pages_init() {
        let page = "<script>function init(a){}</script><script nonce=x>init('-3614468034866697709', 1, 0, '2');</script>";
        assert_eq!(body_from_page(page).unwrap(), r#"[1,"-3614468034866697709",null,2]"#);
        assert_eq!(body_from_page("x init('42')").unwrap(), r#"[null,"42",null,null]"#);
        assert!(body_from_page("init('abc', 1) init(x)").is_none());
        assert!(body_from_page("<html>401</html>").is_none());
    }

    #[test]
    fn next_renewal_as_youtube_says_within_bounds() {
        assert_eq!(next_from_answer(")]}'\n[[\"identity.hfcr\",600],[\"di\",\"x\"]]"), 600);
        assert_eq!(next_from_answer(")]}'\n[[\"identity.hfcr\",60]]"), 300);
        assert_eq!(next_from_answer(")]}'\n[[\"identity.hfcr\",86400]]"), 3600);
        assert_eq!(next_from_answer(")]}'\n[[\"identity.hfcr\",\"900\"]]"), 900);
        assert_eq!(next_from_answer("<html>"), 600);
        assert_eq!(next_from_answer(""), 600);
    }

    #[test]
    fn first_renewal_and_backing_off() {
        let now = 1_800_000_000;
        assert_eq!(first_due(now, None), now + 30);
        assert_eq!(first_due(now, Some(now - 3 * 3600)), now + 30, "renewed hours ago: at once");
        assert_eq!(first_due(now, Some(now - 120)), now + 480);
        assert_eq!(first_due(now, Some(now + 9999)), now + 600, "a clock set back");
        assert_eq!([1, 2, 3, 4, 5, 40].map(after_failures), [300, 600, 1200, 2400, 3600, 3600]);
    }
}

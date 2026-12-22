//! keep the signed-in YouTube session fresh, as a browser does

use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};

pub const PAGE: &str = "https://accounts.youtube.com/RotateCookiesPage?origin=https://www.youtube.com&yt_pid=1";
pub const ROTATE: &str = "https://accounts.youtube.com/RotateCookies";
/// fallback RotateCookies body when the page has no number
pub const PLACEHOLDER: &str = "[000,\"-0000000000000000000\"]";
const EVERY: u64 = 600;
const LEAST: u64 = 300;
const MOST: u64 = 3600;
const FIRST_FAIL: u64 = 300;
/// how often the thread looks at the clock (few wake-ups)
const TICK: Duration = Duration::from_secs(60);

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

/// renewal body from RotateCookiesPage's init(…)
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
        let args = args.get(..args.find(')').unwrap_or(args.len()).min(200)).unwrap_or("");
        let mut nums = args.split(',').skip(1).map(|a| {
            let a = a.trim().trim_matches(|c| c == '\'' || c == '"');
            a.parse::<i64>().ok().filter(|n| *n != 0).map_or(Value::Null, |n| json!(n))
        });
        let (m, o, l) = (nums.next().unwrap_or(Value::Null), nums.next().unwrap_or(Value::Null), nums.next().unwrap_or(Value::Null));
        return Some(json!([m, token, o, l]).to_string());
    }
    None
}

/// when to renew next, from RotateCookies' answer
pub fn next_from_answer(text: &str) -> u64 {
    let t = text.trim_start();
    let t = t.strip_prefix(")]}'").unwrap_or(t);
    serde_json::from_str::<Value>(t).ok()
        .and_then(|v| v.pointer("/0/1").and_then(|n| n.as_f64().or_else(|| n.as_str().and_then(|s| s.parse().ok()))))
        .filter(|n| *n > 0.0)
        .map_or(EVERY, |n| (n as u64).clamp(LEAST, MOST))
}

/// first renewal: last change + 10 min, within 30 s..10 min
pub fn first_due(now: u64, saved_at: Option<u64>) -> u64 {
    let due = saved_at.map_or(now, |s| s.saturating_add(EVERY));
    due.clamp(now + 30, now + EVERY)
}

/// wait after `fails` failures in a row (5 min doubling, 1 h max)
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
            // Signed in again (its cookies are fresh), or signed out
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

//! r43: the network the Walkman is on, and what is done when it changes. The owner: "if the network
//! changes while it's in the background … it might go into deadlock".
//!
//! Why it hung. ureq (2.12) keeps a finished request's connection for the next request to the same
//! host, and takes the socket's read and write time-outs off while the connection waits in its pool
//! (`Stream::reset`); a later request sent on it reads the answer's status line and headers with no
//! time-out at all (only a new connection gets its time-outs, at connect, and the body gets
//! `timeout_read` again). Every range of a song after its first, and every YouTube Music request
//! after the first to its host, went out on such a connection. Once the Wi-Fi had dropped, joined
//! another network or got another address, those connections were dead without either end saying
//! so: nothing comes back and no reset arrives. A request whose bytes the server had acknowledged
//! waits for good (no retransmission is pending, ureq sets no keep-alive); one whose bytes were not
//! acknowledged waits for the kernel's retransmissions (tcp_retries2 15: about 15 minutes). The
//! player thread waited in such a request (a song's address), or on the fetcher waiting in one (a
//! range), and took no command meanwhile: pause, next, stop and Sony's player taking the output back
//! ("yield") all waited, and the page saw "loading" or "buffering" for good.
//!
//! What is done now (with http.rs, player.rs, serve.rs, yt.rs):
//!   * every request has a bound: API requests a 45 s deadline (yt.rs), each range of a song 30 s
//!     (http.rs), the first request of a song goes out on a new connection with 20 s read and write
//!     time-outs (http::stream_agent), artwork 10 s;
//!   * this module watches the network (once a second: the address the kernel would send from,
//!     /proc/net/route's default gateway and wifid's wifi.json: connected or not, and to which
//!     network) and on a change (another network, address or gateway; or the network back after
//!     LONG_OUTAGE) bumps `epoch()` and shuts down every TCP connection netplayd holds to another
//!     host (`sweep`): requests waiting on the old network end at once and are tried again on the
//!     new one; the QML can ask for the same with the `netchange` command (`force`);
//!   * a song whose stream fails after a change is asked for again where it was (player.rs Reopen:
//!     YouTube's stream addresses are tied to the address that asked for them), waiting for the
//!     network if it is down; a stall takes commands (player.rs: urgent commands interrupt it).
//! A change of access point within the same network (roaming: the BSSID changes, the address and
//! gateway stay, wifi.json stays "connected") is not a change here.
//!
//! r44 (owner's request: fewer wake-ups): the watcher no longer reads once a second all day. Between
//! changes it sleeps on a netlink socket until the kernel says an address, a route or a link changed
//! (a Wi-Fi driver's wireless events, such as scan results, don't count), and reads at least every
//! IDLE_CHECK. After such an event, and while a reading settles, it reads once a second as before,
//! for HOT (wifid's wifi.json and DHCP follow the link by a few seconds). Threads that used to look
//! every second wait in `wait_change`, which every change and every up/down wakes.

use std::net::{Ipv4Addr, SocketAddr};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// The network back after this long away counts as a change even when it is the same network with
/// the same address (servers and the router's address translation may have let go of netplayd's
/// connections meanwhile); a shorter drop is left to TCP and the time-outs.
pub const LONG_OUTAGE: Duration = Duration::from_secs(20);
/// A new reading is taken once it has been read the same on two rounds this far apart (the
/// address, the route and wifi.json are not written at the same moment)
const SETTLE: Duration = Duration::from_millis(900);
/// `force` (the QML's netchange) does nothing this soon after a change (the QML saw the same change)
const FORCE_AGAIN: Duration = Duration::from_secs(10);
/// r44: between kernel events the watcher reads at least this often (a change no event shows:
/// wifi.json alone)
const IDLE_CHECK: Duration = Duration::from_secs(30);
/// r44: after a kernel event (or a reading waiting to settle) it reads every second for this long
const HOT: Duration = Duration::from_secs(15);

/// r44: bumped by `notify`: every change of network, the network going up or down, and the
/// renderer's switch (dlna.rs)
static CHANGES: Mutex<u64> = Mutex::new(0);
static CHANGED: Condvar = Condvar::new();

/// Wakes whoever waits in `wait_change`.
pub fn notify() {
    *CHANGES.lock().unwrap_or_else(|e| e.into_inner()) += 1;
    CHANGED.notify_all();
}

/// How many times `notify` has run (to wait for the next one).
pub fn changes() -> u64 {
    *CHANGES.lock().unwrap_or_else(|e| e.into_inner())
}

/// Waits until `notify` has run since `seen` (a value of `changes`), at most `max`; `changes` then.
pub fn wait_change(seen: u64, max: Duration) -> u64 {
    let n = CHANGES.lock().unwrap_or_else(|e| e.into_inner());
    let (n, _) = CHANGED.wait_timeout_while(n, max, |n| *n == seen).unwrap_or_else(|e| e.into_inner());
    *n
}

static EPOCH: AtomicU64 = AtomicU64::new(0);
/// (true until the watcher says otherwise: tests and a computer run have no watcher)
static UP: AtomicBool = AtomicBool::new(true);

/// Bumped on every network change (and every `force`): state.json's netEpoch.
pub fn epoch() -> u64 {
    EPOCH.load(Ordering::SeqCst)
}

/// Whether the Walkman has a network now (an address, and Wi-Fi connected if wifid runs).
pub fn up() -> bool {
    UP.load(Ordering::SeqCst)
}

/// What one reading of the network says (no values are logged).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reading {
    /// the address the kernel would send from to the internet (None: no route)
    pub ip: Option<Ipv4Addr>,
    /// the default route's gateway
    pub gw: Option<Ipv4Addr>,
    /// wifid's view: None without wifid (no wifi.json), Some("") not connected, Some(hex SSID)
    pub wifi: Option<String>,
}

impl Reading {
    /// The network's identity while it is up; None while it is down.
    pub fn identity(&self) -> Option<String> {
        let ip = self.ip?;
        if self.wifi.as_deref() == Some("") {
            return None;
        }
        Some(format!("{ip}|{}|{}", self.gw.map(|g| g.to_string()).unwrap_or_default(), self.wifi.as_deref().unwrap_or("")))
    }
}

/// r45: a host's IPv4 addresses before its IPv6 ones (each family in the resolver's order), for every
/// agent that goes out to the internet (YouTube's API, streams, artwork). On the owner's Wi-Fi the
/// Walkman gets an IPv6 address and default route from the router (SLAAC) and reaches the router
/// over IPv6, but nothing past it (ping6 and TCP to Google's hosts time out; a computer on the same
/// router reaches them), while the resolver gives Google's hosts' IPv6 addresses first (musl orders
/// them so once there is a global IPv6 address). ureq gives a host's addresses one connect deadline
/// (10 s), each half of what is left: after eight IPv6 addresses IPv4 had about 40 ms, and an
/// artwork request (10 s in all) was over by then ("0 artwork in 20 s"); a new connection to
/// YouTube's API reached IPv4 about 10 s late. IPv6 is still tried after IPv4, and alone when
/// there is no IPv4 address.
pub fn v4_first(netloc: &str) -> std::io::Result<Vec<SocketAddr>> {
    use std::net::ToSocketAddrs;
    let mut v: Vec<SocketAddr> = netloc.to_socket_addrs()?.collect();
    v.sort_by_key(|a| a.is_ipv6());
    Ok(v)
}

/// The address the kernel would send from to the internet (a UDP "connect" sends nothing).
pub fn own_ip() -> Option<Ipv4Addr> {
    let s = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("8.8.8.8:53").ok()?;
    match s.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

/// The default route's gateway in /proc/net/route's text (Linux prints the address as the host's
/// u32: little-endian on the Walkman).
pub fn gateway_in(route: &str) -> Option<Ipv4Addr> {
    for l in route.lines().skip(1) {
        let f: Vec<&str> = l.split_whitespace().collect();
        if f.len() < 4 || f[1] != "00000000" {
            continue;
        }
        let flags = u32::from_str_radix(f[3], 16).unwrap_or(0);
        if flags & 0x3 != 0x3 {
            continue;   // (RTF_UP | RTF_GATEWAY)
        }
        if let Ok(g) = u32::from_str_radix(f[2], 16) {
            return Some(Ipv4Addr::from(g.to_le_bytes()));
        }
    }
    None
}

/// wifid's state file (NETPLAY_WIFI stands for it in a test run on a computer).
fn wifi_path() -> String {
    std::env::var("NETPLAY_WIFI").unwrap_or_else(|_| "/tmp/patchman-wifi/ui/wifi.json".into())
}

/// wifid's view in wifi.json's text: None if it is not wifid's state, Some("") while not connected
/// (wifid keeps a link being moved to 5 GHz "connected", with "switching"), else the network's
/// SSID in hex.
pub fn wifi_in(text: &str) -> Option<String> {
    let v: serde_json::Value = serde_json::from_str(text).ok()?;
    if v["installed"] != serde_json::Value::Bool(true) {
        return None;
    }
    if v["state"].as_str() != Some("connected") {
        return Some(String::new());
    }
    let hex = v["hex"].as_str().unwrap_or("");
    let ssid = v["ssid"].as_str().unwrap_or("");
    Some(if hex.is_empty() { format!("s:{ssid}") } else { hex.to_string() })
}

pub fn read() -> Reading {
    Reading {
        ip: own_ip(),
        gw: std::fs::read_to_string("/proc/net/route").ok().and_then(|t| gateway_in(&t)),
        wifi: std::fs::read_to_string(wifi_path()).ok().and_then(|t| wifi_in(&t)),
    }
}

/// The watcher's state: the identity taken last, and since when the network has been down.
#[derive(Default)]
pub struct Watch {
    /// the identity of the network last up (None before the first)
    last: Option<String>,
    /// up as last taken
    is_up: bool,
    seen_up: bool,
    down_since: Option<Instant>,
    /// a new reading waiting to be read the same again (SETTLE)
    candidate: Option<(Option<String>, Instant)>,
    /// the last change (force's FORCE_AGAIN)
    pub changed_at: Option<Instant>,
}

impl Watch {
    /// One reading (`id`: Reading::identity) at `now`: Some(why) when it is a change of network.
    pub fn observe(&mut self, id: Option<String>, now: Instant) -> Option<&'static str> {
        let cur = if self.is_up { self.last.clone() } else { None };
        if id == cur && (self.seen_up || id.is_none()) {
            self.candidate = None;
            return None;
        }
        // (a new reading: taken once read the same again SETTLE later; the very first at once)
        if self.seen_up || self.candidate.is_some() || id.is_none() {
            match &self.candidate {
                Some((c, at)) if *c == id && now.duration_since(*at) >= SETTLE => {}
                Some((c, _)) if *c == id => return None,
                _ => {
                    self.candidate = Some((id, now));
                    return None;
                }
            }
        }
        self.candidate = None;
        match id {
            None => {
                if self.is_up {
                    self.is_up = false;
                    self.down_since = Some(now);
                }
                None
            }
            Some(x) => {
                let was_up = self.is_up;
                let first = !self.seen_up;
                let away = self.down_since.map(|d| now.duration_since(d)).unwrap_or_default();
                let why = if first {
                    None
                } else if self.last.as_deref() != Some(&x) {
                    let (a, b): (Vec<&str>, Vec<&str>) = (self.last.as_deref().unwrap_or("").split('|').collect(), x.split('|').collect());
                    Some(if a.get(2) != b.get(2) { "another network" } else if a.first() != b.first() { "another address" } else { "another gateway" })
                } else if !was_up && away >= LONG_OUTAGE {
                    Some("back after a long outage")
                } else {
                    None
                };
                self.last = Some(x);
                self.is_up = true;
                self.seen_up = true;
                self.down_since = None;
                if why.is_some() {
                    self.changed_at = Some(now);
                }
                why
            }
        }
    }

    pub fn up(&self) -> bool {
        self.is_up
    }

    /// r44: a new reading waits to be read the same again (the watcher keeps reading every second)
    pub fn settling(&self) -> bool {
        self.candidate.is_some()
    }
}

fn watch() -> &'static Mutex<Watch> {
    static W: OnceLock<Mutex<Watch>> = OnceLock::new();
    W.get_or_init(|| Mutex::new(Watch::default()))
}

/// What a change does: the epoch bumped, every connection to another host shut down (whoever waits
/// on one gets an error at once and tries again; ureq's pool drops a shut-down connection when it is
/// next taken), and the line in the log (which part changed, never the values).
fn changed(why: &str) {
    EPOCH.fetch_add(1, Ordering::SeqCst);
    notify();
    let n = sweep(&|a: &SocketAddr| !a.ip().is_loopback());
    eprintln!("[netplayd] network: {why}; {n} connection{} closed", if n == 1 { "" } else { "s" });
}

/// The QML saw the network change (`netchange`, from wifi.json: connected again, another network or
/// address): the same as a change seen here, unless one was just handled (the same change) or the
/// network is down (the change is handled when it comes back). Returns whether it acted.
pub fn force() -> bool {
    let id = read().identity();
    let mut w = watch().lock().unwrap();
    let now = Instant::now();
    if id.is_none() || w.changed_at.map_or(false, |t| now.duration_since(t) < FORCE_AGAIN) {
        return false;
    }
    // (the reading taken as it is now, so the watcher does not count it again)
    let _ = w.observe(id.clone(), now);
    let _ = w.observe(id, now + SETTLE);
    w.changed_at = Some(now);
    UP.store(true, Ordering::SeqCst);
    drop(w);
    changed("asked by the page");
    true
}

/// The watcher: a reading (cheap: a socket's local address, /proc/net/route and wifi.json) when the
/// kernel says the network changed, then every second for HOT; otherwise every IDLE_CHECK (r44; it
/// was every second all day). Without netlink (a computer run): every second.
pub fn spawn() {
    std::thread::Builder::new()
        .name("net".into())
        .stack_size(128 * 1024)
        .spawn(|| {
            let events = route_events();
            let mut hot_until = Instant::now() + HOT;   // (the first readings)
            loop {
                let id = read().identity();
                let (why, flipped, settling) = {
                    let mut w = watch().lock().unwrap();
                    let why = w.observe(id, Instant::now());
                    let up = w.up();
                    (why, UP.swap(up, Ordering::SeqCst) != up, w.settling())
                };
                if let Some(why) = why {
                    changed(why);
                } else if flipped {
                    notify();
                }
                if why.is_some() || settling {
                    hot_until = Instant::now() + HOT;
                }
                match events {
                    Some(fd) if Instant::now() >= hot_until => {
                        if take_events(fd, IDLE_CHECK) {
                            hot_until = Instant::now() + HOT;
                        }
                    }
                    _ => {
                        if events.map_or(false, |fd| take_events(fd, Duration::ZERO)) {
                            hot_until = Instant::now() + HOT;
                        }
                        std::thread::sleep(Duration::from_secs(1));
                    }
                }
            }
        })
        .ok();
}

// netlink's message types and the attribute a Wi-Fi driver's wireless event comes in
// (linux/rtnetlink.h, linux/if_link.h)
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_NEWLINK: u16 = 16;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_DELLINK: u16 = 17;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_NEWADDR: u16 = 20;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_DELADDR: u16 = 21;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_NEWROUTE: u16 = 24;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const RTM_DELROUTE: u16 = 25;
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
const IFLA_WIRELESS: u16 = 11;

/// Whether the netlink messages in `buf` say that an address, a route or a link changed. A link
/// message carrying a wireless event (IFLA_WIRELESS: a Wi-Fi driver's scan results and the like)
/// doesn't count; the link going up or down comes as a link message without one.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]   // (netlink is Linux's; tested everywhere)
pub fn relevant(buf: &[u8]) -> bool {
    let u16_at = |b: &[u8], i: usize| u16::from_ne_bytes([b[i], b[i + 1]]);
    let mut off = 0;
    while off + 16 <= buf.len() {
        let len = u32::from_ne_bytes([buf[off], buf[off + 1], buf[off + 2], buf[off + 3]]) as usize;
        if len < 16 || off + len > buf.len() {
            break;
        }
        let msg = &buf[off + 16..off + len];
        match u16_at(buf, off + 4) {
            RTM_NEWLINK => {
                // (struct ifinfomsg, 16 bytes, then the attributes)
                let mut a = 16;
                let mut wireless = false;
                while a + 4 <= msg.len() {
                    let alen = u16_at(msg, a) as usize;
                    if alen < 4 || a + alen > msg.len() {
                        break;
                    }
                    wireless |= u16_at(msg, a + 2) & 0x3fff == IFLA_WIRELESS;
                    a += (alen + 3) & !3;
                }
                if !wireless {
                    return true;
                }
            }
            RTM_DELLINK | RTM_NEWADDR | RTM_DELADDR | RTM_NEWROUTE | RTM_DELROUTE => return true,
            _ => {}
        }
        off += (len + 3) & !3;
    }
    false
}

/// A netlink socket that hears the kernel's link, IPv4 address and IPv4 route changes.
#[cfg(target_os = "linux")]
fn route_events() -> Option<i32> {
    unsafe {
        let fd = libc::socket(libc::AF_NETLINK, libc::SOCK_RAW | libc::SOCK_CLOEXEC, libc::NETLINK_ROUTE);
        if fd < 0 {
            return None;
        }
        let mut sa: libc::sockaddr_nl = std::mem::zeroed();
        sa.nl_family = libc::AF_NETLINK as libc::sa_family_t;
        sa.nl_groups = (libc::RTMGRP_LINK | libc::RTMGRP_IPV4_IFADDR | libc::RTMGRP_IPV4_ROUTE) as u32;
        if libc::bind(fd, &sa as *const libc::sockaddr_nl as *const libc::sockaddr, std::mem::size_of::<libc::sockaddr_nl>() as libc::socklen_t) != 0 {
            libc::close(fd);
            return None;
        }
        Some(fd)
    }
}

#[cfg(not(target_os = "linux"))]
fn route_events() -> Option<i32> {
    None
}

/// Waits up to `wait` (zero: not at all) for the kernel's messages, takes all that have come, and
/// says whether one of them counts (`relevant`; messages lost to a full buffer count).
#[cfg(target_os = "linux")]
fn take_events(fd: i32, wait: Duration) -> bool {
    if !wait.is_zero() {
        let mut p = libc::pollfd { fd, events: libc::POLLIN, revents: 0 };
        if unsafe { libc::poll(&mut p, 1, wait.as_millis().min(i32::MAX as u128) as i32) } <= 0 {
            return false;
        }
    }
    let mut buf = [0u8; 8192];
    let mut any = false;
    loop {
        let n = unsafe { libc::recv(fd, buf.as_mut_ptr() as *mut libc::c_void, buf.len(), libc::MSG_DONTWAIT) };
        if n > 0 {
            any |= relevant(&buf[..n as usize]);
        } else if n < 0 && std::io::Error::last_os_error().raw_os_error() == Some(libc::ENOBUFS) {
            any = true;
        } else {
            return any;
        }
    }
}

#[cfg(not(target_os = "linux"))]
fn take_events(_fd: i32, _wait: Duration) -> bool {
    false
}

/// Up, and has been for `stable` (a network that has just come back settles first).
pub fn up_for(stable: Duration) -> bool {
    if !up() {
        return false;
    }
    let w = watch().lock().unwrap();
    w.changed_at.map_or(true, |t| t.elapsed() >= stable)
}

/// Waits (at most `max`) until the network is up; whether it is.
pub fn wait_up(max: Duration) -> bool {
    let t0 = Instant::now();
    loop {
        if up_for(Duration::from_millis(500)) {
            return true;
        }
        if t0.elapsed() >= max {
            return false;
        }
        std::thread::sleep(Duration::from_millis(200));
    }
}

/// `f`, and once more if it failed because the network changed or went away meanwhile (after the
/// network is back, within 15 s): a page asked for on the old network is had on the new one.
pub fn retry<T>(what: &str, f: impl Fn() -> Result<T, String>) -> Result<T, String> {
    let e0 = epoch();
    let r = f();
    if r.is_ok() || (epoch() == e0 && up()) {
        return r;
    }
    if wait_up(Duration::from_secs(15)) {
        eprintln!("[netplayd] {what}: asked again on the network as it is now");
        return f();
    }
    r
}

/// Shuts down (never closes: the owner still closes its descriptor) every connected TCP socket of
/// this process whose peer `peer_ok` takes; how many. On Linux the descriptors are listed in
/// /proc/self/fd (on a computer, /dev/fd).
pub fn sweep(peer_ok: &dyn Fn(&SocketAddr) -> bool) -> usize {
    let dir = std::fs::read_dir("/proc/self/fd").or_else(|_| std::fs::read_dir("/dev/fd"));
    let fds: Vec<i32> = dir.into_iter().flatten().flatten().filter_map(|e| e.file_name().to_string_lossy().parse().ok()).collect();
    let mut n = 0;
    for fd in fds {
        if fd <= 2 {
            continue;
        }
        let mut ty: libc::c_int = 0;
        let mut len = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
        if unsafe { libc::getsockopt(fd, libc::SOL_SOCKET, libc::SO_TYPE, &mut ty as *mut _ as *mut libc::c_void, &mut len) } != 0 || ty != libc::SOCK_STREAM {
            continue;
        }
        let Some(peer) = peer_of(fd) else { continue };   // (listening sockets have none)
        if peer_ok(&peer) && unsafe { libc::shutdown(fd, libc::SHUT_RDWR) } == 0 {
            n += 1;
        }
    }
    n
}

fn peer_of(fd: i32) -> Option<SocketAddr> {
    let mut ss: libc::sockaddr_storage = unsafe { std::mem::zeroed() };
    let mut len = std::mem::size_of::<libc::sockaddr_storage>() as libc::socklen_t;
    if unsafe { libc::getpeername(fd, &mut ss as *mut _ as *mut libc::sockaddr, &mut len) } != 0 {
        return None;
    }
    match ss.ss_family as libc::c_int {
        libc::AF_INET => {
            let a: libc::sockaddr_in = unsafe { std::ptr::read(&ss as *const _ as *const libc::sockaddr_in) };
            Some(SocketAddr::from((Ipv4Addr::from(u32::from_be(a.sin_addr.s_addr)), u16::from_be(a.sin_port))))
        }
        libc::AF_INET6 => {
            let a: libc::sockaddr_in6 = unsafe { std::ptr::read(&ss as *const _ as *const libc::sockaddr_in6) };
            Some(SocketAddr::from((std::net::Ipv6Addr::from(a.sin6_addr.s6_addr), u16::from_be(a.sin6_port))))
        }
        _ => None,
    }
}

/// (tests that change the network: one at a time, as each sees the others' changes)
#[cfg(test)]
pub(crate) static TEST_LOCK: Mutex<()> = Mutex::new(());

/// (tests: a change as the watcher makes it, the sweep limited to `peer_ok`'s connections: other
/// tests' local servers run in the same process)
#[cfg(test)]
pub(crate) fn change_for_test(peer_ok: &dyn Fn(&SocketAddr) -> bool) -> usize {
    EPOCH.fetch_add(1, Ordering::SeqCst);
    sweep(peer_ok)
}

#[cfg(test)]
pub(crate) fn set_up_for_test(on: bool) {
    UP.store(on, Ordering::SeqCst);
}

#[cfg(test)]
mod tests {
    use super::*;

    /// r45: IPv4 addresses before IPv6 ones (the Walkman's IPv6 may not reach past the router)
    #[test]
    fn v4_first_orders_ipv4_first() {
        let v = v4_first("localhost:80").unwrap();
        assert!(!v.is_empty());
        assert!(v.windows(2).all(|w| !(w[0].is_ipv6() && w[1].is_ipv4())), "{v:?}");
        let v = v4_first("[::1]:80").unwrap();
        assert!(v[0].is_ipv6());
        assert!(v4_first("127.0.0.1:80").unwrap()[0].is_ipv4());
    }

    fn id(ip: &str, gw: &str, ssid: &str) -> Option<String> {
        Reading { ip: ip.parse().ok(), gw: gw.parse().ok(), wifi: Some(ssid.into()) }.identity()
    }

    /// readings a second apart, from `t`; the changes they make
    fn run(w: &mut Watch, t: &mut Instant, ids: &[Option<String>]) -> Vec<&'static str> {
        let mut out = vec![];
        for i in ids {
            *t += Duration::from_secs(1);
            if let Some(why) = w.observe(i.clone(), *t) {
                out.push(why);
            }
        }
        out
    }

    #[test]
    fn what_counts_as_a_change() {
        let home = id("192.168.0.58", "192.168.0.1", "486f6d65");
        let mut w = Watch::default();
        let mut t = Instant::now();
        // the first reading is where it starts, not a change
        assert_eq!(run(&mut w, &mut t, &[home.clone(), home.clone()]), Vec::<&str>::new());
        assert!(w.up());
        // roaming: another access point of the same network, the same address and gateway, wifi.json
        // "connected" all along: nothing
        assert!(run(&mut w, &mut t, &vec![home.clone(); 5]).is_empty());
        // a reading seen once only (the files caught in the middle of a change): nothing
        assert!(run(&mut w, &mut t, &[id("192.168.0.77", "192.168.0.1", "486f6d65"), home.clone(), home.clone()]).is_empty());
        // a short drop, back on the same network with the same address: nothing
        assert!(run(&mut w, &mut t, &[None, None, None, home.clone(), home.clone()]).is_empty());
        assert!(w.up());
        // a new address (DHCP): a change, once
        let moved = id("192.168.0.77", "192.168.0.1", "486f6d65");
        assert_eq!(run(&mut w, &mut t, &[moved.clone(), moved.clone(), moved.clone()]), vec!["another address"]);
        // another network with the same address and gateway (two routers alike): a change
        let other = id("192.168.0.77", "192.168.0.1", "4f74686572");
        assert_eq!(run(&mut w, &mut t, &[other.clone(), other.clone()]), vec!["another network"]);
        // another gateway
        let gw = id("192.168.0.77", "192.168.0.254", "4f74686572");
        assert_eq!(run(&mut w, &mut t, &[gw.clone(), gw.clone()]), vec!["another gateway"]);
        // down for longer than LONG_OUTAGE, back the same: a change
        let mut downs = vec![None; 25];
        downs.push(gw.clone());
        downs.push(gw.clone());
        assert_eq!(run(&mut w, &mut t, &downs), vec!["back after a long outage"]);
        // down, back on another network: a change
        let third = id("10.0.0.5", "10.0.0.1", "5468697264");
        assert_eq!(run(&mut w, &mut t, &[None, None, third.clone(), third.clone()]), vec!["another network"]);
    }

    #[test]
    fn asked_again_after_a_change() {
        let _one = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        use std::sync::atomic::AtomicU32;
        // the request was ended by a change of network: asked again, once
        let calls = AtomicU32::new(0);
        let r = retry("test", || if calls.fetch_add(1, Ordering::SeqCst) == 0 { EPOCH.fetch_add(1, Ordering::SeqCst); Err("cut".to_string()) } else { Ok(5) });
        assert_eq!((r, calls.load(Ordering::SeqCst)), (Ok(5), 2));
        // failed with the network as it was: not asked again
        let calls = AtomicU32::new(0);
        let r: Result<i32, String> = retry("test", || { calls.fetch_add(1, Ordering::SeqCst); Err("refused".into()) });
        assert_eq!((r, calls.load(Ordering::SeqCst)), (Err("refused".into()), 1));
        // a change every time: asked twice in all
        let calls = AtomicU32::new(0);
        let r: Result<i32, String> = retry("test", || { calls.fetch_add(1, Ordering::SeqCst); EPOCH.fetch_add(1, Ordering::SeqCst); Err("cut".into()) });
        assert_eq!((r.is_err(), calls.load(Ordering::SeqCst)), (true, 2));
    }

    /// a netlink message: its type and attributes (type, payload) after a 16-byte body
    fn nlmsg(ty: u16, attrs: &[(u16, &[u8])]) -> Vec<u8> {
        let mut body = vec![0u8; 16];
        for (t, v) in attrs {
            let len = 4 + v.len();
            body.extend_from_slice(&(len as u16).to_ne_bytes());
            body.extend_from_slice(&t.to_ne_bytes());
            body.extend_from_slice(v);
            while body.len() % 4 != 0 {
                body.push(0);
            }
        }
        let mut m = ((16 + body.len()) as u32).to_ne_bytes().to_vec();
        m.extend_from_slice(&ty.to_ne_bytes());
        m.extend_from_slice(&[0u8; 10]);
        m.extend_from_slice(&body);
        m
    }

    #[test]
    fn kernel_events_that_count() {
        const IFLA_IFNAME: u16 = 3;
        const IFLA_OPERSTATE: u16 = 16;
        // the link going down or up (operstate), an address, a route: a reading
        assert!(relevant(&nlmsg(RTM_NEWLINK, &[(IFLA_IFNAME, b"wlan0\0"), (IFLA_OPERSTATE, &[2])])));
        assert!(relevant(&nlmsg(RTM_NEWADDR, &[])));
        assert!(relevant(&nlmsg(RTM_DELADDR, &[])));
        assert!(relevant(&nlmsg(RTM_NEWROUTE, &[])));
        assert!(relevant(&nlmsg(RTM_DELROUTE, &[])));
        assert!(relevant(&nlmsg(RTM_DELLINK, &[])));
        // the Wi-Fi driver's wireless events (scan results...): nothing
        let scan = nlmsg(RTM_NEWLINK, &[(IFLA_IFNAME, b"wlan0\0"), (IFLA_WIRELESS, &[12, 0, 0x19, 0x8b, 0, 0, 0, 0, 0, 0, 0, 0])]);
        assert!(!relevant(&scan));
        // several in one read: one that counts is enough; a cut-off message ends it; nothing at all
        let mut two = scan.clone();
        two.extend(nlmsg(RTM_NEWADDR, &[]));
        assert!(relevant(&two));
        assert!(!relevant(&[scan.clone(), scan.clone()].concat()));
        assert!(!relevant(&two[..scan.len() + 8]));
        assert!(!relevant(&[]));
        assert!(!relevant(&nlmsg(3, &[])));   // (NLMSG_DONE)
    }

    #[test]
    fn waiting_for_a_change() {
        let _one = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        // nothing: back after `max`
        let seen = changes();
        let t = Instant::now();
        assert_eq!(wait_change(seen, Duration::from_millis(50)), seen);
        assert!(t.elapsed() >= Duration::from_millis(50));
        // a change meanwhile: at once
        let w = std::thread::spawn(move || wait_change(seen, Duration::from_secs(10)));
        std::thread::sleep(Duration::from_millis(50));
        let t = Instant::now();
        notify();
        assert!(w.join().unwrap() > seen);
        assert!(t.elapsed() < Duration::from_secs(5));
        // a change before the wait: not slept through
        let seen = changes();
        notify();
        let t = Instant::now();
        assert!(wait_change(seen, Duration::from_secs(10)) > seen);
        assert!(t.elapsed() < Duration::from_secs(5));
    }

    #[test]
    fn readings() {
        // /proc/net/route as the Walkman prints it (little-endian): the default route via 192.168.0.1
        let route = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n\
                     wlan0\t0000A8C0\t00000000\t0001\t0\t0\t0\t00FFFFFF\t0\t0\t0\n\
                     wlan0\t00000000\t0100A8C0\t0003\t0\t0\t0\t00000000\t0\t0\t0\n";
        assert_eq!(gateway_in(route), Some(Ipv4Addr::new(192, 168, 0, 1)));
        assert_eq!(gateway_in("Iface\tDestination\tGateway\n"), None);
        // wifi.json: connected (the hex SSID), not connected, switching to 5 GHz (still connected),
        // not wifid's
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connected","ssid":"Home","hex":"486f6d65","ip":"192.168.0.58"}"#), Some("486f6d65".into()));
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connecting","ssid":"Home","hex":"486f6d65"}"#), Some(String::new()));
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connected","switching":true,"ssid":"Home","hex":"486f6d65"}"#), Some("486f6d65".into()));
        assert_eq!(wifi_in(""), None);
        assert_eq!(wifi_in(r#"{"state":"connected"}"#), None);
        // the identity: none while Wi-Fi is not connected, even with the address still on wlan0
        let r = Reading { ip: Some(Ipv4Addr::new(192, 168, 0, 58)), gw: None, wifi: Some(String::new()) };
        assert_eq!(r.identity(), None);
        let r = Reading { ip: Some(Ipv4Addr::new(192, 168, 0, 58)), gw: Some(Ipv4Addr::new(192, 168, 0, 1)), wifi: None };
        assert_eq!(r.identity().as_deref(), Some("192.168.0.58|192.168.0.1|"));
        assert_eq!(Reading::default().identity(), None);
    }
}

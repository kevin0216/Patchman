//! network watcher and change handling

use std::net::{Ipv4Addr, SocketAddr};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// back after this long counts as a change
pub const LONG_OUTAGE: Duration = Duration::from_secs(20);
/// a new reading counts once read the same twice this far apart
const SETTLE: Duration = Duration::from_millis(900);
/// `force` does nothing this soon after a change
const FORCE_AGAIN: Duration = Duration::from_secs(10);
/// between kernel events the watcher reads at least this often
const IDLE_CHECK: Duration = Duration::from_secs(30);
/// after a kernel event it reads every second for this long
const HOT: Duration = Duration::from_secs(15);

////////////////////
// Change Notices //
////////////////////

/// bumped by `notify`: network changes, up/down, renderer switch
static CHANGES: Mutex<u64> = Mutex::new(0);
static CHANGED: Condvar = Condvar::new();

/// wake whoever waits in `wait_change`
pub fn notify() {
    *CHANGES.lock().unwrap_or_else(|e| e.into_inner()) += 1;
    CHANGED.notify_all();
}

/// how many times `notify` has run (to wait for the next one)
pub fn changes() -> u64 {
    *CHANGES.lock().unwrap_or_else(|e| e.into_inner())
}

/// wait until `notify` has run since `seen`, at most `max`
pub fn wait_change(seen: u64, max: Duration) -> u64 {
    let n = CHANGES.lock().unwrap_or_else(|e| e.into_inner());
    let (n, _) = CHANGED.wait_timeout_while(n, max, |n| *n == seen).unwrap_or_else(|e| e.into_inner());
    *n
}

static EPOCH: AtomicU64 = AtomicU64::new(0);
/// true until the watcher says otherwise
static UP: AtomicBool = AtomicBool::new(true);

/// bumped on every network change, state.json's netEpoch
pub fn epoch() -> u64 {
    EPOCH.load(Ordering::SeqCst)
}

/// whether the Walkman has a network now
pub fn up() -> bool {
    UP.load(Ordering::SeqCst)
}

/////////////////////
// Network Reading //
/////////////////////

/// what one reading of the network says (no values are logged)
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reading {
    /// address the kernel would send from to the internet (None: no route)
    pub ip: Option<Ipv4Addr>,
    /// default route's gateway
    pub gw: Option<Ipv4Addr>,
    /// wifid's view: None, Some("") not connected, Some(hex SSID)
    pub wifi: Option<String>,
}

impl Reading {
    /// network's identity while it is up, None while it is down
    pub fn identity(&self) -> Option<String> {
        let ip = self.ip?;
        if self.wifi.as_deref() == Some("") {
            return None;
        }
        Some(format!("{ip}|{}|{}", self.gw.map(|g| g.to_string()).unwrap_or_default(), self.wifi.as_deref().unwrap_or("")))
    }
}

/// resolver putting IPv4 before IPv6
pub fn v4_first(netloc: &str) -> std::io::Result<Vec<SocketAddr>> {
    use std::net::ToSocketAddrs;
    let mut v: Vec<SocketAddr> = netloc.to_socket_addrs()?.collect();
    v.sort_by_key(|a| a.is_ipv6());
    Ok(v)
}

/// address the kernel would send from to the internet
pub fn own_ip() -> Option<Ipv4Addr> {
    let s = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("8.8.8.8:53").ok()?;
    match s.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

/// default route's gateway in /proc/net/route's text
pub fn gateway_in(route: &str) -> Option<Ipv4Addr> {
    for l in route.lines().skip(1) {
        let f: Vec<&str> = l.split_whitespace().collect();
        if f.len() < 4 || f[1] != "00000000" {
            continue;
        }
        let flags = u32::from_str_radix(f[3], 16).unwrap_or(0);
        if flags & 0x3 != 0x3 {
            continue;   // RTF_UP | RTF_GATEWAY
        }
        if let Ok(g) = u32::from_str_radix(f[2], 16) {
            return Some(Ipv4Addr::from(g.to_le_bytes()));
        }
    }
    None
}

/// wifid's state file
fn wifi_path() -> String {
    std::env::var("NETPLAY_WIFI").unwrap_or_else(|_| "/tmp/patchman-wifi/ui/wifi.json".into())
}

/// wifid's view from wifi.json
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

/////////////
// Watcher //
/////////////

/// watcher state: last identity and when the network went down
#[derive(Default)]
pub struct Watch {
    /// identity of the network last up (None before the first)
    last: Option<String>,
    /// up as last taken
    is_up: bool,
    seen_up: bool,
    down_since: Option<Instant>,
    /// new reading waiting to be read the same again (SETTLE)
    candidate: Option<(Option<String>, Instant)>,
    /// last change (force's FORCE_AGAIN)
    pub changed_at: Option<Instant>,
}

impl Watch {
    /// one reading at `now`, Some(why) when the network changed
    pub fn observe(&mut self, id: Option<String>, now: Instant) -> Option<&'static str> {
        let cur = if self.is_up { self.last.clone() } else { None };
        if id == cur && (self.seen_up || id.is_none()) {
            self.candidate = None;
            return None;
        }
        // A new reading is taken once read the same again SETTLE later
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

    /// a new reading waits to be read the same again
    pub fn settling(&self) -> bool {
        self.candidate.is_some()
    }
}

fn watch() -> &'static Mutex<Watch> {
    static W: OnceLock<Mutex<Watch>> = OnceLock::new();
    W.get_or_init(|| Mutex::new(Watch::default()))
}

/// a change: bump the epoch, shut down every remote connection
fn changed(why: &str) {
    EPOCH.fetch_add(1, Ordering::SeqCst);
    notify();
    let n = sweep(&|a: &SocketAddr| !a.ip().is_loopback());
    eprintln!("[netplayd] network: {why}; {n} connection{} closed", if n == 1 { "" } else { "s" });
}

/// the QML's `netchange`, returns whether it acted
pub fn force() -> bool {
    let id = read().identity();
    let mut w = watch().lock().unwrap();
    let now = Instant::now();
    if id.is_none() || w.changed_at.map_or(false, |t| now.duration_since(t) < FORCE_AGAIN) {
        return false;
    }
    // Reading taken as it is now, so the watcher doesn't count it again
    let _ = w.observe(id.clone(), now);
    let _ = w.observe(id, now + SETTLE);
    w.changed_at = Some(now);
    UP.store(true, Ordering::SeqCst);
    drop(w);
    changed("asked by the page");
    true
}

/// the watcher: netlink events, then HOT, else IDLE_CHECK
pub fn spawn() {
    std::thread::Builder::new()
        .name("net".into())
        .stack_size(128 * 1024)
        .spawn(|| {
            let events = route_events();
            let mut hot_until = Instant::now() + HOT;   // the first readings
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

/////////////
// Netlink //
/////////////

// netlink message types and the wireless event attribute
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

/// whether netlink messages report an address, route or link change
#[cfg_attr(not(target_os = "linux"), allow(dead_code))] // netlink is Linux's, tested everywhere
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
                // struct ifinfomsg, 16 bytes, then the attributes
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

/// netlink socket for link, IPv4 address and route changes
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

/// wait up to `wait` for the kernel's messages, take all that came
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

/////////////////////
// Request Helpers //
/////////////////////

/// up, and has been for `stable`
pub fn up_for(stable: Duration) -> bool {
    if !up() {
        return false;
    }
    let w = watch().lock().unwrap();
    w.changed_at.map_or(true, |t| t.elapsed() >= stable)
}

/// wait (at most `max`) until the network is up, returns whether it is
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

/// `f`, retried once if the network changed or dropped meanwhile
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

/// shut down (never close) every matching TCP socket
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
        let Some(peer) = peer_of(fd) else { continue };   // listening sockets have none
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

///////////
// Tests //
///////////

/// tests that change the network: one at a time
#[cfg(test)]
pub(crate) static TEST_LOCK: Mutex<()> = Mutex::new(());

/// tests: a change, the sweep limited to `peer_ok`'s connections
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

    /// IPv4 addresses before IPv6 ones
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

    /// readings a second apart from `t`, and the changes they make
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
        // The first reading is where it starts, not a change
        assert_eq!(run(&mut w, &mut t, &[home.clone(), home.clone()]), Vec::<&str>::new());
        assert!(w.up());
        // Roaming within the same network: nothing
        assert!(run(&mut w, &mut t, &vec![home.clone(); 5]).is_empty());
        // A reading seen once only: nothing
        assert!(run(&mut w, &mut t, &[id("192.168.0.77", "192.168.0.1", "486f6d65"), home.clone(), home.clone()]).is_empty());
        // A short drop, back on the same network with the same address: nothing
        assert!(run(&mut w, &mut t, &[None, None, None, home.clone(), home.clone()]).is_empty());
        assert!(w.up());
        // A new address (DHCP): a change, once
        let moved = id("192.168.0.77", "192.168.0.1", "486f6d65");
        assert_eq!(run(&mut w, &mut t, &[moved.clone(), moved.clone(), moved.clone()]), vec!["another address"]);
        // Another network with the same address and gateway: a change
        let other = id("192.168.0.77", "192.168.0.1", "4f74686572");
        assert_eq!(run(&mut w, &mut t, &[other.clone(), other.clone()]), vec!["another network"]);
        // Another gateway
        let gw = id("192.168.0.77", "192.168.0.254", "4f74686572");
        assert_eq!(run(&mut w, &mut t, &[gw.clone(), gw.clone()]), vec!["another gateway"]);
        // Down for longer than LONG_OUTAGE, back the same: a change
        let mut downs = vec![None; 25];
        downs.push(gw.clone());
        downs.push(gw.clone());
        assert_eq!(run(&mut w, &mut t, &downs), vec!["back after a long outage"]);
        // Down, back on another network: a change
        let third = id("10.0.0.5", "10.0.0.1", "5468697264");
        assert_eq!(run(&mut w, &mut t, &[None, None, third.clone(), third.clone()]), vec!["another network"]);
    }

    #[test]
    fn asked_again_after_a_change() {
        let _one = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        use std::sync::atomic::AtomicU32;
        // The request was ended by a change of network: asked again, once
        let calls = AtomicU32::new(0);
        let r = retry("test", || if calls.fetch_add(1, Ordering::SeqCst) == 0 { EPOCH.fetch_add(1, Ordering::SeqCst); Err("cut".to_string()) } else { Ok(5) });
        assert_eq!((r, calls.load(Ordering::SeqCst)), (Ok(5), 2));
        // Failed with the network as it was: not asked again
        let calls = AtomicU32::new(0);
        let r: Result<i32, String> = retry("test", || { calls.fetch_add(1, Ordering::SeqCst); Err("refused".into()) });
        assert_eq!((r, calls.load(Ordering::SeqCst)), (Err("refused".into()), 1));
        // A change every time: asked twice in all
        let calls = AtomicU32::new(0);
        let r: Result<i32, String> = retry("test", || { calls.fetch_add(1, Ordering::SeqCst); EPOCH.fetch_add(1, Ordering::SeqCst); Err("cut".into()) });
        assert_eq!((r.is_err(), calls.load(Ordering::SeqCst)), (true, 2));
    }

    /// netlink message: its type and attributes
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
        // Link going down or up (operstate), an address, a route: a reading
        assert!(relevant(&nlmsg(RTM_NEWLINK, &[(IFLA_IFNAME, b"wlan0\0"), (IFLA_OPERSTATE, &[2])])));
        assert!(relevant(&nlmsg(RTM_NEWADDR, &[])));
        assert!(relevant(&nlmsg(RTM_DELADDR, &[])));
        assert!(relevant(&nlmsg(RTM_NEWROUTE, &[])));
        assert!(relevant(&nlmsg(RTM_DELROUTE, &[])));
        assert!(relevant(&nlmsg(RTM_DELLINK, &[])));
        // Wi-Fi driver's wireless events (scan results...): nothing
        let scan = nlmsg(RTM_NEWLINK, &[(IFLA_IFNAME, b"wlan0\0"), (IFLA_WIRELESS, &[12, 0, 0x19, 0x8b, 0, 0, 0, 0, 0, 0, 0, 0])]);
        assert!(!relevant(&scan));
        // Several in one read: one that counts is enough
        let mut two = scan.clone();
        two.extend(nlmsg(RTM_NEWADDR, &[]));
        assert!(relevant(&two));
        assert!(!relevant(&[scan.clone(), scan.clone()].concat()));
        assert!(!relevant(&two[..scan.len() + 8]));
        assert!(!relevant(&[]));
        assert!(!relevant(&nlmsg(3, &[])));   // NLMSG_DONE
    }

    #[test]
    fn waiting_for_a_change() {
        let _one = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        // Nothing: back after `max`
        let seen = changes();
        let t = Instant::now();
        assert_eq!(wait_change(seen, Duration::from_millis(50)), seen);
        assert!(t.elapsed() >= Duration::from_millis(50));
        // A change meanwhile: at once
        let w = std::thread::spawn(move || wait_change(seen, Duration::from_secs(10)));
        std::thread::sleep(Duration::from_millis(50));
        let t = Instant::now();
        notify();
        assert!(w.join().unwrap() > seen);
        assert!(t.elapsed() < Duration::from_secs(5));
        // A change before the wait: not slept through
        let seen = changes();
        notify();
        let t = Instant::now();
        assert!(wait_change(seen, Duration::from_secs(10)) > seen);
        assert!(t.elapsed() < Duration::from_secs(5));
    }

    #[test]
    fn readings() {
        // /proc/net/route as the Walkman prints it
        let route = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n\
                     wlan0\t0000A8C0\t00000000\t0001\t0\t0\t0\t00FFFFFF\t0\t0\t0\n\
                     wlan0\t00000000\t0100A8C0\t0003\t0\t0\t0\t00000000\t0\t0\t0\n";
        assert_eq!(gateway_in(route), Some(Ipv4Addr::new(192, 168, 0, 1)));
        assert_eq!(gateway_in("Iface\tDestination\tGateway\n"), None);
        // wifi.json: connected, not connected, switching, not wifid's
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connected","ssid":"Home","hex":"486f6d65","ip":"192.168.0.58"}"#), Some("486f6d65".into()));
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connecting","ssid":"Home","hex":"486f6d65"}"#), Some(String::new()));
        assert_eq!(wifi_in(r#"{"installed":true,"state":"connected","switching":true,"ssid":"Home","hex":"486f6d65"}"#), Some("486f6d65".into()));
        assert_eq!(wifi_in(""), None);
        assert_eq!(wifi_in(r#"{"state":"connected"}"#), None);
        // Identity: none while Wi-Fi is not connected
        let r = Reading { ip: Some(Ipv4Addr::new(192, 168, 0, 58)), gw: None, wifi: Some(String::new()) };
        assert_eq!(r.identity(), None);
        let r = Reading { ip: Some(Ipv4Addr::new(192, 168, 0, 58)), gw: Some(Ipv4Addr::new(192, 168, 0, 1)), wifi: None };
        assert_eq!(r.identity().as_deref(), Some("192.168.0.58|192.168.0.1|"));
        assert_eq!(Reading::default().identity(), None);
    }
}

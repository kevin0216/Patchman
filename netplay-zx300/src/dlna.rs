//! UPnP AV MediaRenderer, written from the UPnP AV specs

use crate::player::{Cmd, QItem, Shared};
use socket2::{Domain, Protocol, Socket, Type};
use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddrV4, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const SSDP: Ipv4Addr = Ipv4Addr::new(239, 255, 255, 250);
const MEDIA_RENDERER: &str = "urn:schemas-upnp-org:device:MediaRenderer:1";
const AVT: &str = "urn:schemas-upnp-org:service:AVTransport:1";
const RC: &str = "urn:schemas-upnp-org:service:RenderingControl:1";
const CM: &str = "urn:schemas-upnp-org:service:ConnectionManager:1";
const SERVER: &str = "Linux/3.10 UPnP/1.0 Patchman-netplayd/0.1";
/// longest sleep of the supervisor and SSDP threads
const IDLE_LOOK: Duration = Duration::from_secs(30);
const SINK: &str = "http-get:*:audio/mpeg:*,http-get:*:audio/mp3:*,http-get:*:audio/mp4:*,http-get:*:audio/x-m4a:*,\
http-get:*:audio/m4a:*,http-get:*:audio/aac:*,http-get:*:audio/x-aac:*,http-get:*:audio/flac:*,http-get:*:audio/x-flac:*,\
http-get:*:audio/wav:*,http-get:*:audio/x-wav:*,http-get:*:audio/wave:*,http-get:*:audio/ogg:*,http-get:*:application/ogg:*,\
http-get:*:audio/x-ogg:*,http-get:*:audio/vorbis:*,http-get:*:audio/x-alac:*";

#[derive(Default, Clone)]
struct Media {
    uri: String,
    meta: String,
    next_uri: String,
    next_meta: String,
}

struct Sub {
    sid: String,
    service: &'static str,
    callbacks: Vec<String>,
    expires: Instant,
    seq: u32,
}

pub struct Dlna {
    pub enabled: Arc<AtomicBool>,
}

impl Dlna {
    /// renderer on or off (the page's switch)
    pub fn set(&self, on: bool) {
        self.enabled.store(on, Ordering::SeqCst);
        crate::net::notify();
    }
}

struct Ctx {
    tx: Mutex<Sender<Cmd>>,
    sh: Arc<Shared>,
    name: String,
    uuid: String,
    media: Mutex<Media>,
    subs: Mutex<Vec<Sub>>,
    /// a new subscription (the event thread sleeps while there is none)
    subs_cv: Condvar,
}

/////////////////
// XML Helpers //
/////////////////

pub fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '&' => o.push_str("&amp;"),
            '<' => o.push_str("&lt;"),
            '>' => o.push_str("&gt;"),
            '"' => o.push_str("&quot;"),
            '\'' => o.push_str("&apos;"),
            _ => o.push(c),
        }
    }
    o
}

pub fn unesc(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        o.push_str(&rest[..i]);
        rest = &rest[i..];
        let end = match rest.find(';') {
            Some(e) if e <= 10 => e,
            _ => {
                o.push('&');
                rest = &rest[1..];
                continue;
            }
        };
        let ent = &rest[1..end];
        let ch = match ent {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            _ if ent.starts_with("#x") || ent.starts_with("#X") => u32::from_str_radix(&ent[2..], 16).ok().and_then(char::from_u32),
            _ if ent.starts_with('#') => ent[1..].parse::<u32>().ok().and_then(char::from_u32),
            _ => None,
        };
        match ch {
            Some(c) => {
                o.push(c);
                rest = &rest[end + 1..];
            }
            None => {
                o.push('&');
                rest = &rest[1..];
            }
        }
    }
    o.push_str(rest);
    o
}

/// text of the first <tag ...>…</tag>, unescaped once
fn tag(xml: &str, name: &str) -> Option<String> {
    let mut from = 0;
    while let Some(i) = xml[from..].find('<') {
        let s = from + i + 1;
        let close = xml[s..].find('>')? + s;
        let head = &xml[s..close];
        let tname = head.split(|c: char| c.is_whitespace() || c == '/').next().unwrap_or("");
        let local = tname.rsplit(':').next().unwrap_or(tname);
        if local == name && !tname.starts_with('/') {
            if head.ends_with('/') {
                return Some(String::new());
            }
            let end_tag = format!("</{tname}>");
            let e = xml[close + 1..].find(&end_tag)? + close + 1;
            return Some(unesc(&xml[close + 1..e]));
        }
        from = close + 1;
    }
    None
}

fn attr(xml: &str, tag_name: &str, attr_name: &str) -> Option<String> {
    let i = xml.find(&format!("<{tag_name}"))?;
    let end = xml[i..].find('>')? + i;
    let head = &xml[i..end];
    let k = head.find(&format!("{attr_name}=\""))? + attr_name.len() + 2;
    let e = head[k..].find('"')? + k;
    Some(unesc(&head[k..e]))
}

fn hms(secs: f64) -> String {
    let s = secs.max(0.0) as u64;
    format!("{}:{:02}:{:02}", s / 3600, (s / 60) % 60, s % 60)
}

fn parse_hms(t: &str) -> Option<f64> {
    let mut total = 0.0;
    for p in t.trim().split(':') {
        total = total * 60.0 + p.parse::<f64>().ok()?;
    }
    Some(total).filter(|t| t.is_finite())   // "inf" is a number too
}

/// queue item from a URI and its DIDL-Lite metadata
fn item_from(uri: &str, didl: &str) -> QItem {
    let mime = attr(didl, "res", "protocolInfo")
        .and_then(|p| p.split(':').nth(2).map(str::to_string))
        .unwrap_or_default();
    QItem {
        src: "url".into(),
        url: uri.to_string(),
        mime,
        t: tag(didl, "title").unwrap_or_default(),
        a: tag(didl, "artist").or_else(|| tag(didl, "creator")).unwrap_or_default(),
        al: tag(didl, "album").unwrap_or_default(),
        art: tag(didl, "albumArtURI").unwrap_or_default(),
        d: attr(didl, "res", "duration").and_then(|d| parse_hms(&d)).unwrap_or(0.0) as u32,
        ..Default::default()
    }
}

fn own_ip() -> Option<Ipv4Addr> {
    // Address the routing table would use for the SSDP group, i.e. wlan0's
    let s = UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("239.255.255.250:1900").ok()?;
    match s.local_addr().ok()?.ip() {
        std::net::IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

fn mac_uuid() -> String {
    let mac = std::fs::read_to_string("/sys/class/net/wlan0/address").unwrap_or_default().trim().replace(':', "");
    let mac = if mac.len() == 12 { mac } else { "000000000000".into() };
    format!("4e575a33-3030-4e50-8000-{mac}") // fixed per player (wlan0's MAC)
}

////////////////
// Supervisor //
////////////////

pub fn spawn(tx: Sender<Cmd>, sh: Arc<Shared>, name: &str, on: bool) -> Dlna {
    let enabled = Arc::new(AtomicBool::new(on));
    let ctx = Arc::new(Ctx { tx: Mutex::new(tx), sh, name: name.to_string(), uuid: mac_uuid(), media: Mutex::new(Media::default()), subs: Mutex::new(vec![]), subs_cv: Condvar::new() });
    let en = enabled.clone();
    thread::Builder::new()
        .name("dlna".into())
        .stack_size(256 * 1024)
        .spawn(move || supervisor(ctx, en))
        .expect("dlna thread");
    Dlna { enabled }
}

/// run the renderer while enabled and the Walkman has an address
fn supervisor(ctx: Arc<Ctx>, enabled: Arc<AtomicBool>) {
    let mut ev_started = false;
    loop {
        // Taken before looking, so a change while looking is not slept through
        let mut seen = crate::net::changes();
        let ip = if enabled.load(Ordering::SeqCst) { own_ip() } else { None };
        let Some(ip) = ip else {
            // If off or no address, then sleep until something changes
            crate::net::wait_change(seen, IDLE_LOOK);
            continue;
        };
        let mut server = None;
        let mut port = 0;
        for p in 49494..49504u16 {
            if let Ok(s) = tiny_http::Server::http(SocketAddrV4::new(ip, p)) {
                server = Some(s);
                port = p;
                break;
            }
        }
        let Some(server) = server else {
            thread::sleep(Duration::from_secs(30));
            continue;
        };
        let server = Arc::new(server);
        let stop = Arc::new(AtomicBool::new(false));
        let died = Arc::new(AtomicBool::new(false));
        let location = format!("http://{ip}:{port}/desc.xml");
        eprintln!("[netplayd] dlna: renderer at {location}");
        {
            let (c, s, st, gone) = (ctx.clone(), server.clone(), stop.clone(), died.clone());
            thread::Builder::new().name("dlna-http".into()).stack_size(256 * 1024).spawn(move || {
                http_loop(c, s, st.clone());
                // If it ended unasked, then the renderer starts again
                if !st.load(Ordering::SeqCst) {
                    eprintln!("[netplayd] dlna: the server ended; starting it again");
                    gone.store(true, Ordering::SeqCst);
                    crate::net::notify();
                }
            }).ok();
        }
        // Made here so the supervisor can wake the SSDP thread
        let sock = match ssdp_socket(ip) {
            Ok(s) => Some(s),
            Err(e) => {
                eprintln!("[netplayd] dlna: ssdp: {e}");
                None
            }
        };
        let waker = sock.as_ref().and_then(|s| s.try_clone().ok());
        let ssdp = sock.and_then(|s| {
            let (c, st, loc) = (ctx.clone(), stop.clone(), location.clone());
            thread::Builder::new().name("dlna-ssdp".into()).stack_size(128 * 1024).spawn(move || ssdp_loop(c, s, loc, st)).ok()
        });
        if !ev_started {
            ev_started = true;
            let c = ctx.clone();
            thread::Builder::new().name("dlna-events".into()).stack_size(128 * 1024).spawn(move || event_loop(c)).ok();
        }
        // Restart on any network change, so the group is rejoined
        let epoch = crate::net::epoch();
        loop {
            seen = crate::net::wait_change(seen, IDLE_LOOK);
            if !enabled.load(Ordering::SeqCst) || own_ip() != Some(ip) || crate::net::epoch() != epoch || died.load(Ordering::SeqCst) {
                break;
            }
        }
        stop.store(true, Ordering::SeqCst);
        // Wake the SSDP thread; its byebye goes before the next alive
        if let Some(w) = &waker {
            let _ = socket2::SockRef::from(w).shutdown(std::net::Shutdown::Read);
        }
        server.unblock();   // http_loop's recv returns
        if let Some(h) = ssdp {
            let _ = h.join();
        }
        drop(waker);
        thread::sleep(Duration::from_secs(if died.load(Ordering::SeqCst) { 5 } else { 1 }));
    }
}

//////////
// SSDP //
//////////

fn ssdp_socket(ip: Ipv4Addr) -> std::io::Result<UdpSocket> {
    let s = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))?;
    s.set_reuse_address(true)?;
    s.bind(&SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 1900).into())?;
    s.join_multicast_v4(&SSDP, &ip)?;
    s.set_multicast_if_v4(&ip)?;
    s.set_multicast_ttl_v4(2)?;
    Ok(s.into())
}

fn targets(uuid: &str) -> Vec<(String, String)> {
    let u = format!("uuid:{uuid}");
    vec![
        ("upnp:rootdevice".into(), format!("{u}::upnp:rootdevice")),
        (u.clone(), u.clone()),
        (MEDIA_RENDERER.into(), format!("{u}::{MEDIA_RENDERER}")),
        (AVT.into(), format!("{u}::{AVT}")),
        (RC.into(), format!("{u}::{RC}")),
        (CM.into(), format!("{u}::{CM}")),
    ]
}

/// one datagram and its sender, None at the timeout or once shut down
// std's recv_from can abort on a shut-down socket (no address comes with it)
fn receive(sock: &UdpSocket, buf: &mut [u8]) -> Option<(usize, SocketAddrV4)> {
    // SAFETY: recv_from only writes initialised bytes into the buffer
    let raw = unsafe { &mut *(buf as *mut [u8] as *mut [std::mem::MaybeUninit<u8>]) };
    let (n, from) = socket2::SockRef::from(sock).recv_from(raw).ok()?;
    Some((n, from.as_socket_ipv4()?))
}

fn ssdp_loop(ctx: Arc<Ctx>, sock: UdpSocket, location: String, stop: Arc<AtomicBool>) {
    let group = SocketAddrV4::new(SSDP, 1900);
    let notify = |nts: &str| {
        for (nt, usn) in targets(&ctx.uuid) {
            let msg = if nts == "ssdp:alive" {
                format!("NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nCACHE-CONTROL: max-age=1800\r\nLOCATION: {location}\r\nNT: {nt}\r\nNTS: ssdp:alive\r\nSERVER: {SERVER}\r\nUSN: {usn}\r\n\r\n")
            } else {
                format!("NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nNT: {nt}\r\nNTS: ssdp:byebye\r\nUSN: {usn}\r\n\r\n")
            };
            let _ = sock.send_to(msg.as_bytes(), group);
        }
    };
    notify("ssdp:alive");
    let mut next_alive = Instant::now() + Duration::from_secs(3);
    let mut announced = 1;
    let mut buf = [0u8; 2048];
    while !stop.load(Ordering::SeqCst) {
        if Instant::now() >= next_alive {
            notify("ssdp:alive");
            announced += 1;
            next_alive = Instant::now() + if announced < 3 { Duration::from_secs(3) } else { Duration::from_secs(600) };
        }
        // Wait for a datagram until the next announcement, at most IDLE_LOOK
        let wait = next_alive.saturating_duration_since(Instant::now()).clamp(Duration::from_millis(100), IDLE_LOOK);
        let _ = sock.set_read_timeout(Some(wait));
        let Some((n, from)) = receive(&sock, &mut buf) else { continue };
        let req = String::from_utf8_lossy(&buf[..n]);
        if !req.starts_with("M-SEARCH") {
            continue;
        }
        let st = req
            .lines()
            .find_map(|l| {
                let (k, v) = l.split_once(':')?;
                k.trim().eq_ignore_ascii_case("ST").then(|| v.trim().to_string())
            })
            .unwrap_or_default();
        for (nt, usn) in targets(&ctx.uuid) {
            if st == "ssdp:all" || st == nt {
                let msg = format!("HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nEXT:\r\nLOCATION: {location}\r\nSERVER: {SERVER}\r\nST: {nt}\r\nUSN: {usn}\r\n\r\n");
                let _ = sock.send_to(msg.as_bytes(), from);
            }
        }
    }
    notify("ssdp:byebye");
}

//////////////////////////
// Service Descriptions //
//////////////////////////

fn device_xml(ctx: &Ctx) -> String {
    format!(
        r#"<?xml version="1.0" encoding="utf-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0" xmlns:dlna="urn:schemas-dlna-org:device-1-0">
<specVersion><major>1</major><minor>0</minor></specVersion>
<device>
<deviceType>{MEDIA_RENDERER}</deviceType>
<friendlyName>{}</friendlyName>
<manufacturer>Patchman</manufacturer>
<modelName>NW-ZX300</modelName>
<modelDescription>Walkman network player</modelDescription>
<UDN>uuid:{}</UDN>
<dlna:X_DLNADOC>DMR-1.50</dlna:X_DLNADOC>
<serviceList>
<service><serviceType>{AVT}</serviceType><serviceId>urn:upnp-org:serviceId:AVTransport</serviceId><SCPDURL>/avt.xml</SCPDURL><controlURL>/ctl/avt</controlURL><eventSubURL>/evt/avt</eventSubURL></service>
<service><serviceType>{RC}</serviceType><serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId><SCPDURL>/rc.xml</SCPDURL><controlURL>/ctl/rc</controlURL><eventSubURL>/evt/rc</eventSubURL></service>
<service><serviceType>{CM}</serviceType><serviceId>urn:upnp-org:serviceId:ConnectionManager</serviceId><SCPDURL>/cm.xml</SCPDURL><controlURL>/ctl/cm</controlURL><eventSubURL>/evt/cm</eventSubURL></service>
</serviceList>
</device>
</root>"#,
        esc(&ctx.name),
        ctx.uuid
    )
}

/// SCPD from actions and state variables
fn scpd(actions: &[(&str, &[(&str, &str, &str)])], vars: &[(&str, &str, bool, &[&str])]) -> String {
    let mut x = String::from("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<scpd xmlns=\"urn:schemas-upnp-org:service-1-0\"><specVersion><major>1</major><minor>0</minor></specVersion><actionList>");
    for (name, args) in actions {
        x.push_str(&format!("<action><name>{name}</name><argumentList>"));
        for (a, dir, rel) in args.iter() {
            x.push_str(&format!("<argument><name>{a}</name><direction>{dir}</direction><relatedStateVariable>{rel}</relatedStateVariable></argument>"));
        }
        x.push_str("</argumentList></action>");
    }
    x.push_str("</actionList><serviceStateTable>");
    for (name, ty, ev, allowed) in vars {
        x.push_str(&format!("<stateVariable sendEvents=\"{}\"><name>{name}</name><dataType>{ty}</dataType>", if *ev { "yes" } else { "no" }));
        if !allowed.is_empty() {
            x.push_str("<allowedValueList>");
            for v in allowed.iter() {
                x.push_str(&format!("<allowedValue>{v}</allowedValue>"));
            }
            x.push_str("</allowedValueList>");
        }
        if *name == "Volume" {
            x.push_str("<allowedValueRange><minimum>0</minimum><maximum>100</maximum><step>1</step></allowedValueRange>");
        }
        x.push_str("</stateVariable>");
    }
    x.push_str("</serviceStateTable></scpd>");
    x
}

fn avt_scpd() -> String {
    let id = ("InstanceID", "in", "A_ARG_TYPE_InstanceID");
    scpd(
        &[
            ("SetAVTransportURI", &[id, ("CurrentURI", "in", "AVTransportURI"), ("CurrentURIMetaData", "in", "AVTransportURIMetaData")]),
            ("SetNextAVTransportURI", &[id, ("NextURI", "in", "NextAVTransportURI"), ("NextURIMetaData", "in", "NextAVTransportURIMetaData")]),
            ("GetMediaInfo", &[id, ("NrTracks", "out", "NumberOfTracks"), ("MediaDuration", "out", "CurrentMediaDuration"), ("CurrentURI", "out", "AVTransportURI"), ("CurrentURIMetaData", "out", "AVTransportURIMetaData"), ("NextURI", "out", "NextAVTransportURI"), ("NextURIMetaData", "out", "NextAVTransportURIMetaData"), ("PlayMedium", "out", "PlaybackStorageMedium"), ("RecordMedium", "out", "RecordStorageMedium"), ("WriteStatus", "out", "RecordMediumWriteStatus")]),
            ("GetTransportInfo", &[id, ("CurrentTransportState", "out", "TransportState"), ("CurrentTransportStatus", "out", "TransportStatus"), ("CurrentSpeed", "out", "TransportPlaySpeed")]),
            ("GetPositionInfo", &[id, ("Track", "out", "CurrentTrack"), ("TrackDuration", "out", "CurrentTrackDuration"), ("TrackMetaData", "out", "CurrentTrackMetaData"), ("TrackURI", "out", "CurrentTrackURI"), ("RelTime", "out", "RelativeTimePosition"), ("AbsTime", "out", "AbsoluteTimePosition"), ("RelCount", "out", "RelativeCounterPosition"), ("AbsCount", "out", "AbsoluteCounterPosition")]),
            ("GetDeviceCapabilities", &[id, ("PlayMedia", "out", "PossiblePlaybackStorageMedia"), ("RecMedia", "out", "PossibleRecordStorageMedia"), ("RecQualityModes", "out", "PossibleRecordQualityModes")]),
            ("GetTransportSettings", &[id, ("PlayMode", "out", "CurrentPlayMode"), ("RecQualityMode", "out", "CurrentRecordQualityMode")]),
            ("Stop", &[id]),
            ("Play", &[id, ("Speed", "in", "TransportPlaySpeed")]),
            ("Pause", &[id]),
            ("Seek", &[id, ("Unit", "in", "A_ARG_TYPE_SeekMode"), ("Target", "in", "A_ARG_TYPE_SeekTarget")]),
            ("Next", &[id]),
            ("Previous", &[id]),
            ("GetCurrentTransportActions", &[id, ("Actions", "out", "CurrentTransportActions")]),
        ],
        &[
            ("TransportState", "string", false, &["STOPPED", "PLAYING", "PAUSED_PLAYBACK", "TRANSITIONING", "NO_MEDIA_PRESENT"]),
            ("TransportStatus", "string", false, &["OK", "ERROR_OCCURRED"]),
            ("TransportPlaySpeed", "string", false, &["1"]),
            ("PlaybackStorageMedium", "string", false, &["NETWORK", "NONE"]),
            ("RecordStorageMedium", "string", false, &["NOT_IMPLEMENTED"]),
            ("RecordMediumWriteStatus", "string", false, &["NOT_IMPLEMENTED"]),
            ("PossiblePlaybackStorageMedia", "string", false, &[]),
            ("PossibleRecordStorageMedia", "string", false, &[]),
            ("PossibleRecordQualityModes", "string", false, &[]),
            ("CurrentPlayMode", "string", false, &["NORMAL"]),
            ("CurrentRecordQualityMode", "string", false, &["NOT_IMPLEMENTED"]),
            ("NumberOfTracks", "ui4", false, &[]),
            ("CurrentTrack", "ui4", false, &[]),
            ("CurrentTrackDuration", "string", false, &[]),
            ("CurrentMediaDuration", "string", false, &[]),
            ("CurrentTrackMetaData", "string", false, &[]),
            ("CurrentTrackURI", "string", false, &[]),
            ("AVTransportURI", "string", false, &[]),
            ("AVTransportURIMetaData", "string", false, &[]),
            ("NextAVTransportURI", "string", false, &[]),
            ("NextAVTransportURIMetaData", "string", false, &[]),
            ("RelativeTimePosition", "string", false, &[]),
            ("AbsoluteTimePosition", "string", false, &[]),
            ("RelativeCounterPosition", "i4", false, &[]),
            ("AbsoluteCounterPosition", "i4", false, &[]),
            ("CurrentTransportActions", "string", false, &[]),
            ("LastChange", "string", true, &[]),
            ("A_ARG_TYPE_SeekMode", "string", false, &["REL_TIME", "ABS_TIME", "TRACK_NR"]),
            ("A_ARG_TYPE_SeekTarget", "string", false, &[]),
            ("A_ARG_TYPE_InstanceID", "ui4", false, &[]),
        ],
    )
}

fn rc_scpd() -> String {
    let id = ("InstanceID", "in", "A_ARG_TYPE_InstanceID");
    let ch = ("Channel", "in", "A_ARG_TYPE_Channel");
    scpd(
        &[
            ("ListPresets", &[id, ("CurrentPresetNameList", "out", "PresetNameList")]),
            ("SelectPreset", &[id, ("PresetName", "in", "A_ARG_TYPE_PresetName")]),
            ("GetMute", &[id, ch, ("CurrentMute", "out", "Mute")]),
            ("SetMute", &[id, ch, ("DesiredMute", "in", "Mute")]),
            ("GetVolume", &[id, ch, ("CurrentVolume", "out", "Volume")]),
            ("SetVolume", &[id, ch, ("DesiredVolume", "in", "Volume")]),
        ],
        &[
            ("PresetNameList", "string", false, &[]),
            ("Mute", "boolean", false, &[]),
            ("Volume", "ui2", false, &[]),
            ("LastChange", "string", true, &[]),
            ("A_ARG_TYPE_Channel", "string", false, &["Master"]),
            ("A_ARG_TYPE_InstanceID", "ui4", false, &[]),
            ("A_ARG_TYPE_PresetName", "string", false, &["FactoryDefaults"]),
        ],
    )
}

fn cm_scpd() -> String {
    scpd(
        &[
            ("GetProtocolInfo", &[("Source", "out", "SourceProtocolInfo"), ("Sink", "out", "SinkProtocolInfo")]),
            ("GetCurrentConnectionIDs", &[("ConnectionIDs", "out", "CurrentConnectionIDs")]),
            ("GetCurrentConnectionInfo", &[("ConnectionID", "in", "A_ARG_TYPE_ConnectionID"), ("RcsID", "out", "A_ARG_TYPE_RcsID"), ("AVTransportID", "out", "A_ARG_TYPE_AVTransportID"), ("ProtocolInfo", "out", "A_ARG_TYPE_ProtocolInfo"), ("PeerConnectionManager", "out", "A_ARG_TYPE_ConnectionManager"), ("PeerConnectionID", "out", "A_ARG_TYPE_ConnectionID"), ("Direction", "out", "A_ARG_TYPE_Direction"), ("Status", "out", "A_ARG_TYPE_ConnectionStatus")]),
        ],
        &[
            ("SourceProtocolInfo", "string", true, &[]),
            ("SinkProtocolInfo", "string", true, &[]),
            ("CurrentConnectionIDs", "string", true, &[]),
            ("A_ARG_TYPE_ConnectionStatus", "string", false, &["OK", "ContentFormatMismatch", "InsufficientBandwidth", "UnreliableChannel", "Unknown"]),
            ("A_ARG_TYPE_ConnectionManager", "string", false, &[]),
            ("A_ARG_TYPE_Direction", "string", false, &["Input", "Output"]),
            ("A_ARG_TYPE_ProtocolInfo", "string", false, &[]),
            ("A_ARG_TYPE_ConnectionID", "i4", false, &[]),
            ("A_ARG_TYPE_AVTransportID", "i4", false, &[]),
            ("A_ARG_TYPE_RcsID", "i4", false, &[]),
        ],
    )
}

//////////////////
// SOAP Actions //
//////////////////

fn transport_state(st: &str, has_media: bool) -> &'static str {
    match st {
        "playing" => "PLAYING",
        "paused" => "PAUSED_PLAYBACK",
        "loading" => "TRANSITIONING",
        _ if has_media => "STOPPED",
        _ => "NO_MEDIA_PRESENT",
    }
}

fn soap_ok(service: &str, action: &str, args: &[(&str, String)]) -> String {
    let mut body = String::new();
    for (k, v) in args {
        body.push_str(&format!("<{k}>{}</{k}>", esc(v)));
    }
    format!("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:{action}Response xmlns:u=\"{service}\">{body}</u:{action}Response></s:Body></s:Envelope>")
}

fn soap_fault(code: u32, desc: &str) -> String {
    format!("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail><UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>{code}</errorCode><errorDescription>{desc}</errorDescription></UPnPError></detail></s:Fault></s:Body></s:Envelope>")
}

fn send(ctx: &Ctx, c: Cmd) {
    let _ = ctx.tx.lock().unwrap().send(c);
}

fn track_didl(ctx: &Ctx) -> String {
    let m = ctx.media.lock().unwrap().meta.clone();
    if !m.is_empty() {
        return m;
    }
    let s = ctx.sh.state.lock().unwrap().clone();
    if s.t.is_empty() {
        return String::new();
    }
    format!("<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\"><item id=\"0\" parentID=\"-1\" restricted=\"1\"><dc:title>{}</dc:title><upnp:artist>{}</upnp:artist><upnp:album>{}</upnp:album><upnp:class>object.item.audioItem.musicTrack</upnp:class></item></DIDL-Lite>", esc(&s.t), esc(&s.a), esc(&s.al))
}

fn handle_action(ctx: &Ctx, service: &str, action: &str, body: &str) -> Result<String, (u32, &'static str)> {
    let arg = |n: &str| tag(body, n).unwrap_or_default();
    let st = ctx.sh.state.lock().unwrap().clone();
    let media = ctx.media.lock().unwrap().clone();
    let has_media = !media.uri.is_empty() || !st.t.is_empty();
    // While USB DAC or Bluetooth receiver holds the output, start nothing
    let active = st.st == "playing" || st.st == "loading" || st.st == "paused";
    if st.held() && service == AVT && (matches!(action, "Play" | "Next" | "Previous") || (action == "SetAVTransportURI" && active)) {
        return Err((701, "Transition not available"));
    }
    Ok(match (service, action) {
        (AVT, "SetAVTransportURI") => {
            let uri = arg("CurrentURI");
            if !(uri.starts_with("http://") || uri.starts_with("https://")) {
                return Err((716, "Resource not found"));
            }
            let meta = arg("CurrentURIMetaData");
            let it = item_from(&uri, &meta);
            {
                let mut m = ctx.media.lock().unwrap();
                *m = Media { uri: uri.clone(), meta, ..Default::default() };
            }
            if active {
                send(ctx, Cmd::Play { items: vec![it], start: 0, radio: false });
            } else {
                send(ctx, Cmd::SetNext(it));
            }
            soap_ok(service, action, &[])
        }
        (AVT, "SetNextAVTransportURI") => {
            let uri = arg("NextURI");
            let meta = arg("NextURIMetaData");
            {
                let mut m = ctx.media.lock().unwrap();
                m.next_uri = uri.clone();
                m.next_meta = meta.clone();
            }
            if !uri.is_empty() {
                send(ctx, Cmd::SetNext(item_from(&uri, &meta)));
            }
            soap_ok(service, action, &[])
        }
        (AVT, "Play") => {
            send(ctx, if st.st == "paused" { Cmd::Resume } else if st.st == "playing" { Cmd::Resume } else { Cmd::Resume });
            soap_ok(service, action, &[])
        }
        (AVT, "Pause") => {
            send(ctx, Cmd::Pause);
            soap_ok(service, action, &[])
        }
        (AVT, "Stop") => {
            send(ctx, Cmd::Stop);
            soap_ok(service, action, &[])
        }
        (AVT, "Seek") => {
            let unit = arg("Unit");
            let target = arg("Target");
            match unit.as_str() {
                "REL_TIME" | "ABS_TIME" => match parse_hms(&target) {
                    Some(t) => send(ctx, Cmd::Seek(t)),
                    None => return Err((711, "Illegal seek target")),
                },
                _ => return Err((710, "Seek mode not supported")),
            }
            soap_ok(service, action, &[])
        }
        (AVT, "Next") => {
            send(ctx, Cmd::Next);
            soap_ok(service, action, &[])
        }
        (AVT, "Previous") => {
            send(ctx, Cmd::Prev);
            soap_ok(service, action, &[])
        }
        (AVT, "GetTransportInfo") => soap_ok(service, action, &[
            ("CurrentTransportState", transport_state(&st.st, has_media).into()),
            ("CurrentTransportStatus", if st.st == "error" { "ERROR_OCCURRED".into() } else { "OK".into() }),
            ("CurrentSpeed", "1".into()),
        ]),
        (AVT, "GetPositionInfo") => soap_ok(service, action, &[
            ("Track", if has_media { "1".into() } else { "0".into() }),
            ("TrackDuration", hms(st.dur)),
            ("TrackMetaData", track_didl(ctx)),
            ("TrackURI", if media.uri.is_empty() { st.uri.clone() } else { media.uri.clone() }),
            ("RelTime", hms(st.pos)),
            ("AbsTime", hms(st.pos)),
            ("RelCount", "2147483647".into()),
            ("AbsCount", "2147483647".into()),
        ]),
        (AVT, "GetMediaInfo") => soap_ok(service, action, &[
            ("NrTracks", if has_media { "1".into() } else { "0".into() }),
            ("MediaDuration", hms(st.dur)),
            ("CurrentURI", media.uri.clone()),
            ("CurrentURIMetaData", media.meta.clone()),
            ("NextURI", media.next_uri.clone()),
            ("NextURIMetaData", media.next_meta.clone()),
            ("PlayMedium", if has_media { "NETWORK".into() } else { "NONE".into() }),
            ("RecordMedium", "NOT_IMPLEMENTED".into()),
            ("WriteStatus", "NOT_IMPLEMENTED".into()),
        ]),
        (AVT, "GetDeviceCapabilities") => soap_ok(service, action, &[
            ("PlayMedia", "NETWORK".into()),
            ("RecMedia", "NOT_IMPLEMENTED".into()),
            ("RecQualityModes", "NOT_IMPLEMENTED".into()),
        ]),
        (AVT, "GetTransportSettings") => soap_ok(service, action, &[("PlayMode", "NORMAL".into()), ("RecQualityMode", "NOT_IMPLEMENTED".into())]),
        (AVT, "GetCurrentTransportActions") => soap_ok(service, action, &[("Actions", match st.st.as_str() {
            "playing" => "Pause,Stop,Seek,Next,Previous".into(),
            "paused" => "Play,Stop,Seek,Next,Previous".into(),
            _ => "Play,Stop".into(),
        })]),
        (RC, "GetVolume") => soap_ok(service, action, &[("CurrentVolume", st.vol.to_string())]),
        (RC, "SetVolume") => {
            let v: u32 = arg("DesiredVolume").trim().parse().map_err(|_| (402, "Invalid args"))?;
            send(ctx, Cmd::Volume(v.min(100)));
            soap_ok(service, action, &[])
        }
        (RC, "GetMute") => soap_ok(service, action, &[("CurrentMute", if st.mute { "1".into() } else { "0".into() })]),
        (RC, "SetMute") => {
            let m = arg("DesiredMute");
            send(ctx, Cmd::Mute(m == "1" || m.eq_ignore_ascii_case("true")));
            soap_ok(service, action, &[])
        }
        (RC, "ListPresets") => soap_ok(service, action, &[("CurrentPresetNameList", "FactoryDefaults".into())]),
        (RC, "SelectPreset") => soap_ok(service, action, &[]),
        (CM, "GetProtocolInfo") => soap_ok(service, action, &[("Source", String::new()), ("Sink", SINK.into())]),
        (CM, "GetCurrentConnectionIDs") => soap_ok(service, action, &[("ConnectionIDs", "0".into())]),
        (CM, "GetCurrentConnectionInfo") => soap_ok(service, action, &[
            ("RcsID", "0".into()), ("AVTransportID", "0".into()), ("ProtocolInfo", String::new()),
            ("PeerConnectionManager", String::new()), ("PeerConnectionID", "-1".into()),
            ("Direction", "Input".into()), ("Status", "OK".into()),
        ]),
        _ => return Err((401, "Invalid Action")),
    })
}

/////////////////
// HTTP Server //
/////////////////

fn http_loop(ctx: Arc<Ctx>, server: Arc<tiny_http::Server>, stop: Arc<AtomicBool>) {
    use tiny_http::{Header, Method, Response};
    let xml = |s: String| Response::from_string(s).with_header(Header::from_bytes("Content-Type", "text/xml; charset=\"utf-8\"").unwrap());
    while !stop.load(Ordering::SeqCst) {
        // No time-out, the supervisor's unblock() ends the wait
        let mut req = match server.recv() {
            Ok(r) => r,
            Err(_) => return,
        };
        let url = req.url().split('?').next().unwrap_or("").to_string();
        let method = req.method().clone();
        let hdrs: Vec<(String, String)> = req.headers().iter().map(|h| (h.field.as_str().as_str().to_ascii_lowercase(), h.value.as_str().to_string())).collect();
        let header = |name: &str| { let n = name.to_ascii_lowercase(); hdrs.iter().find(|(k, _)| *k == n).map(|(_, v)| v.clone()) };
        let resp = match (&method, url.as_str()) {
            (Method::Get, "/desc.xml") | (Method::Get, "/") => xml(device_xml(&ctx)),
            (Method::Get, "/avt.xml") => xml(avt_scpd()),
            (Method::Get, "/rc.xml") => xml(rc_scpd()),
            (Method::Get, "/cm.xml") => xml(cm_scpd()),
            (Method::Post, p) if p.starts_with("/ctl/") => {
                let service = match p { "/ctl/avt" => AVT, "/ctl/rc" => RC, _ => CM };
                let action = header("SOAPACTION").unwrap_or_default();
                let action = action.trim_matches('"').rsplit('#').next().unwrap_or("").to_string();
                let mut body = String::new();
                let _ = req.as_reader().take(256 * 1024).read_to_string(&mut body);
                match handle_action(&ctx, service, &action, &body) {
                    Ok(x) => xml(x),
                    Err((code, desc)) => xml(soap_fault(code, desc)).with_status_code(500),
                }
            }
            (Method::NonStandard(m), p) if m.as_str().eq_ignore_ascii_case("SUBSCRIBE") && p.starts_with("/evt/") => {
                let service: &'static str = match p { "/evt/avt" => AVT, "/evt/rc" => RC, _ => CM };
                let timeout = header("TIMEOUT").and_then(|t| t.trim().strip_prefix("Second-").and_then(|n| n.parse::<u64>().ok())).unwrap_or(1800).clamp(60, 1800);
                let sid = if let Some(sid) = header("SID") {
                    // Renewal
                    let mut subs = ctx.subs.lock().unwrap();
                    match subs.iter_mut().find(|s| s.sid == sid) {
                        Some(s) => {
                            s.expires = Instant::now() + Duration::from_secs(timeout);
                            Some(sid)
                        }
                        None => None,
                    }
                } else if let Some(cb) = header("CALLBACK") {
                    let callbacks: Vec<String> = cb.split('<').filter_map(|p| p.split('>').next()).map(str::trim).filter(|u| u.starts_with("http://")).map(str::to_string).collect();
                    if callbacks.is_empty() {
                        None
                    } else {
                        let sid = format!("uuid:{:08x}-{:04x}-4{:03x}-8{:03x}-{:012x}", rand_u64() as u32, rand_u64() as u16, rand_u64() as u16 & 0xfff, rand_u64() as u16 & 0xfff, rand_u64() & 0xffff_ffff_ffff);
                        let mut subs = ctx.subs.lock().unwrap();
                        subs.retain(|s| s.expires > Instant::now());
                        if subs.len() >= 16 {
                            subs.remove(0);
                        }
                        subs.push(Sub { sid: sid.clone(), service, callbacks, expires: Instant::now() + Duration::from_secs(timeout), seq: 0 });
                        ctx.subs_cv.notify_all();
                        Some(sid)
                    }
                } else {
                    None
                };
                match sid {
                    Some(sid) => {
                        let r = Response::from_string("")
                            .with_header(Header::from_bytes("SID", sid.as_bytes()).unwrap())
                            .with_header(Header::from_bytes("TIMEOUT", format!("Second-{timeout}").as_bytes()).unwrap())
                            .with_header(Header::from_bytes("SERVER", SERVER).unwrap());
                        let _ = req.respond(r);
                        // Initial event, after the reply
                        let c = ctx.clone();
                        thread::spawn(move || {
                            thread::sleep(Duration::from_millis(200));
                            initial_event(&c, &sid);
                        });
                        continue;
                    }
                    None => Response::from_string("").with_status_code(412),
                }
            }
            (Method::NonStandard(m), _) if m.as_str().eq_ignore_ascii_case("UNSUBSCRIBE") => {
                if let Some(sid) = header("SID") {
                    ctx.subs.lock().unwrap().retain(|s| s.sid != sid);
                }
                Response::from_string("")
            }
            _ => Response::from_string("not found").with_status_code(404),
        };
        let _ = req.respond(resp);
    }
}

/////////////////////
// Eventing (GENA) //
/////////////////////

fn rand_u64() -> u64 {
    let mut b = [0u8; 8];
    if let Ok(mut f) = std::fs::File::open("/dev/urandom") {
        let _ = f.read_exact(&mut b);
    }
    u64::from_le_bytes(b)
}

fn last_change(ctx: &Ctx, service: &str) -> String {
    let st = ctx.sh.state.lock().unwrap().clone();
    let media = ctx.media.lock().unwrap().clone();
    let has_media = !media.uri.is_empty() || !st.t.is_empty();
    let inner = if service == AVT {
        let actions = match st.st.as_str() {
            "playing" => "Pause,Stop,Seek,Next,Previous",
            "paused" => "Play,Stop,Seek,Next,Previous",
            _ => "Play,Stop",
        };
        format!(
            "<Event xmlns=\"urn:schemas-upnp-org:metadata-1-0/AVT/\"><InstanceID val=\"0\"><TransportState val=\"{}\"/><TransportStatus val=\"{}\"/><CurrentTransportActions val=\"{actions}\"/><AVTransportURI val=\"{}\"/><CurrentTrackURI val=\"{}\"/><CurrentTrackDuration val=\"{}\"/><CurrentMediaDuration val=\"{}\"/><AVTransportURIMetaData val=\"{}\"/><CurrentTrackMetaData val=\"{}\"/><NextAVTransportURI val=\"{}\"/><NumberOfTracks val=\"{}\"/><CurrentTrack val=\"{}\"/><TransportPlaySpeed val=\"1\"/><PlaybackStorageMedium val=\"{}\"/></InstanceID></Event>",
            transport_state(&st.st, has_media),
            if st.st == "error" { "ERROR_OCCURRED" } else { "OK" },
            esc(&media.uri), esc(if media.uri.is_empty() { &st.uri } else { &media.uri }),
            hms(st.dur), hms(st.dur), esc(&media.meta), esc(&track_didl(ctx)), esc(&media.next_uri),
            if has_media { 1 } else { 0 }, if has_media { 1 } else { 0 }, if has_media { "NETWORK" } else { "NONE" }
        )
    } else {
        format!("<Event xmlns=\"urn:schemas-upnp-org:metadata-1-0/RCS/\"><InstanceID val=\"0\"><Volume channel=\"Master\" val=\"{}\"/><Mute channel=\"Master\" val=\"{}\"/><PresetNameList val=\"FactoryDefaults\"/></InstanceID></Event>", st.vol, if st.mute { 1 } else { 0 })
    };
    format!("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\"><e:property><LastChange>{}</LastChange></e:property></e:propertyset>", esc(&inner))
}

fn cm_event() -> String {
    format!("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<e:propertyset xmlns:e=\"urn:schemas-upnp-org:event-1-0\"><e:property><SourceProtocolInfo></SourceProtocolInfo></e:property><e:property><SinkProtocolInfo>{}</SinkProtocolInfo></e:property><e:property><CurrentConnectionIDs>0</CurrentConnectionIDs></e:property></e:propertyset>", esc(SINK))
}

fn notify_one(url: &str, sid: &str, seq: u32, body: &str) {
    let Some(rest) = url.strip_prefix("http://") else { return };
    let (host, path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, "/"),
    };
    let addr = if host.contains(':') { host.to_string() } else { format!("{host}:80") };
    let Ok(sa) = addr.parse::<std::net::SocketAddr>() else { return };
    if let Ok(mut s) = TcpStream::connect_timeout(&sa, Duration::from_secs(3)) {
        let _ = s.set_write_timeout(Some(Duration::from_secs(3)));
        let _ = s.set_read_timeout(Some(Duration::from_secs(3)));
        let msg = format!("NOTIFY {path} HTTP/1.1\r\nHOST: {host}\r\nCONTENT-TYPE: text/xml; charset=\"utf-8\"\r\nNT: upnp:event\r\nNTS: upnp:propchange\r\nSID: {sid}\r\nSEQ: {seq}\r\nCONTENT-LENGTH: {}\r\nCONNECTION: close\r\n\r\n{body}", body.len());
        let _ = s.write_all(msg.as_bytes());
        let mut sink = [0u8; 256];
        let _ = s.read(&mut sink);
    }
}

fn initial_event(ctx: &Ctx, sid: &str) {
    let (callbacks, service, seq) = {
        let mut subs = ctx.subs.lock().unwrap();
        let Some(s) = subs.iter_mut().find(|s| s.sid == sid) else { return };
        let seq = s.seq;
        s.seq = s.seq.wrapping_add(1).max(1);
        (s.callbacks.clone(), s.service, seq)
    };
    let body = if service == CM { cm_event() } else { last_change(ctx, service) };
    if let Some(u) = callbacks.first() {
        notify_one(u, sid, seq, &body);
    }
}

/// watch the player and tell subscribers what changed
fn event_loop(ctx: Arc<Ctx>) {
    let mut last_avt = String::new();
    let mut last_rc = String::new();
    loop {
        {
            let mut subs = ctx.subs.lock().unwrap();
            subs.retain(|s| s.expires > Instant::now());
            if subs.is_empty() {
                let _ = ctx.subs_cv.wait_timeout(subs, Duration::from_secs(600));
                continue;
            }
        }
        thread::sleep(Duration::from_millis(300));
        let (key_avt, key_rc) = {
            let st = ctx.sh.state.lock().unwrap();
            let m = ctx.media.lock().unwrap();
            (format!("{}|{}|{}|{}|{}|{}", st.st, st.seq, st.dur as u64, m.uri, m.next_uri, st.t), format!("{}|{}", st.vol, st.mute))
        };
        for (service, key, last) in [(AVT, key_avt, &mut last_avt), (RC, key_rc, &mut last_rc)] {
            if key == *last {
                continue;
            }
            *last = key;
            let body = last_change(&ctx, service);
            let targets: Vec<(String, String, u32)> = {
                let mut subs = ctx.subs.lock().unwrap();
                subs.retain(|s| s.expires > Instant::now());
                subs.iter_mut()
                    .filter(|s| s.service == service)
                    .map(|s| {
                        let seq = s.seq;
                        s.seq = s.seq.wrapping_add(1).max(1);
                        (s.sid.clone(), s.callbacks.first().cloned().unwrap_or_default(), seq)
                    })
                    .collect()
            };
            for (sid, url, seq) in targets {
                let b = body.clone();
                thread::spawn(move || notify_one(&url, &sid, seq, &b));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_socket_shut_down_while_read_has_no_sender() {
        let sock = UdpSocket::bind("127.0.0.1:0").unwrap();
        let peer = UdpSocket::bind("127.0.0.1:0").unwrap();
        sock.set_read_timeout(Some(Duration::from_secs(2))).unwrap();
        let mut buf = [0u8; 64];
        peer.send_to(b"NOTIFY", sock.local_addr().unwrap()).unwrap();
        let (n, from) = receive(&sock, &mut buf).unwrap();
        assert_eq!((&buf[..n], from.port()), (&b"NOTIFY"[..], peer.local_addr().unwrap().port()));

        let waker = sock.try_clone().unwrap();
        let t = thread::spawn(move || {
            thread::sleep(Duration::from_millis(100));
            let _ = socket2::SockRef::from(&waker).shutdown(std::net::Shutdown::Read);
        });
        assert!(receive(&sock, &mut buf).is_none());
        t.join().unwrap();
    }
}

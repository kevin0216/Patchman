//! The headphone output: Sony's own /bin/aplay, S16_LE stereo, fed through a pipe, on hw:0,0
//! (the codec's hi-res output, the normal path). r16–r24 used hw:0,4 first, the MT8590's
//! low-power path, which a Cortex-M4 coprocessor drives: with the screen off it stops answering
//! ("CM4 not respond?" in the kernel log, aplay -EIO) unless Sony's sound service manages it, so
//! playback stalled until the screen came on again (r24). hw:0,0 kept playing with the screen
//! off (measured 2026-11-29); hw:0,4 stays as the fallback. Opening fails with "busy" while Sony's player holds the device, so `open`
//! retries until it is free or a deadline passes. Rates the device refuses are resampled to
//! 44.1 or 48 kHz before they get here (see resample.rs).
//!
//! r26: first, Sony's own sound service through Patchman's `sstrack` helper (source/targets/
//! nw-zx300/native/sstrack.cpp): a music track of its own, so Sony's effect chain applies (DSEE
//! HX, the EQs, DC Phase, Vinyl processor, Patchman's PEQ) and the service routes the sound. The
//! service has one music track: while Sony's player holds it (it keeps it while paused), sstrack is
//! refused at once and aplay is used as before. sstrack is stopped with SIGTERM, never SIGKILL
//! first: a track whose process dies without deleting it stays allocated until a restart, and
//! Sony's player would be silent meanwhile.
//!
//! Sony's player takes the track when its start-up database check ends and keeps it while paused,
//! so sstrack is normally refused. r31: Patchman's hook in Sony's app (source/targets/nw-zx300/
//! native/apphook.cpp) is asked to "release": it pauses and suspends Sony's music player the way
//! the app does during its database update (the player closes and frees the track, keeping its
//! place). r32 asks before every sstrack start rather than after a refusal: right after Sony's
//! player reopened, a track request was left unanswered for over 3 s instead of refused. 1.5 s
//! after the last sony output closed, unless another opened meanwhile (the next song, a resume),
//! the hook is asked to "restore" (Sony's player reopens paused where it was). (r28–r29 switched
//! the app to "no function" instead; the app treats that like USB mass storage, with a database
//! update on every switch, and it looped.)

use std::io::{Read, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::time::{Duration, Instant};

/// A kernel wake lock (Android's /sys/power/wake_lock, writable by any user on the Walkman), held
/// while the network player plays: without it the Walkman suspended with the screen off and aplay
/// died ("output: Broken pipe", r23). Sony's own player holds its own while it plays.
pub struct WakeLock(&'static str);

impl WakeLock {
    pub fn take(name: &'static str) -> WakeLock {
        let _ = std::fs::write("/sys/power/wake_lock", name);
        WakeLock(name)
    }
}

impl Drop for WakeLock {
    fn drop(&mut self) {
        let _ = std::fs::write("/sys/power/wake_unlock", self.0);
    }
}

pub struct Output {
    _awake: WakeLock,
    child: Child,
    pipe: Option<ChildStdin>,
    pub rate: u32,
    /// "sony" (Sony's sound service, sstrack) or the ALSA device aplay plays to
    pub device: String,
    frames: u64,
    /// a sony output that played: closing it gives Sony's player its track back (later)
    restore_on_drop: bool,
    /// sstrack's further lines ("flushed …")
    lines: Option<std::sync::mpsc::Receiver<String>>,
    /// r39: the digital level meter's peaks
    meter: Meter,
    /// r41: the spectrum analyzer's bands (spectrum.rs)
    spectrum: crate::spectrum::Analyzer,
    /// r39: counted in SONY_OUTS (a started output through Sony's sound service)
    counted: bool,
}

fn sstrack_path() -> String {
    std::env::var("NETPLAY_SSTRACK").unwrap_or_else(|_| "/system/vendor/patchman/sstrack".to_string())
}

/// Sony's sound service may be used (netplay.conf sound_service=off turns it off).
pub static SOUND_SERVICE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(true);

// ---- Sony's app (Patchman's hook in it) ---------------------------------------------------------

/// The hook's folder (NETPLAY_APP overrides it for a test run on a computer).
fn app_dir() -> String {
    std::env::var("NETPLAY_APP").unwrap_or_else(|_| "/tmp/patchman-app".to_string())
}

/// One command to the hook (a FIFO it reads); false when the hook is not there.
pub fn app_send(line: &str) -> bool {
    use std::os::unix::fs::OpenOptionsExt;
    let path = format!("{}/cmd", app_dir());
    // O_NONBLOCK: opening a FIFO nobody reads fails at once (ENXIO) instead of waiting; a hook
    // that is starting gets a moment
    for attempt in 0..4 {
        match std::fs::OpenOptions::new().write(true).custom_flags(libc::O_NONBLOCK).open(&path) {
            Ok(mut f) => return f.write_all(format!("{line}\n").as_bytes()).is_ok(),
            Err(e) if e.raw_os_error() == Some(libc::ENXIO) && attempt < 3 => std::thread::sleep(Duration::from_millis(100)),
            Err(_) => return false,
        }
    }
    false
}

/// Whether the hook gives the side buttons to the network player; None: no hook.
pub fn app_keys() -> Option<bool> {
    let s = std::fs::read_to_string(format!("{}/state", app_dir())).ok()?;
    let mut w = s.split_whitespace();
    while let Some(k) = w.next() {
        if k == "keys" {
            return Some(w.next()? == "net");
        }
    }
    None
}

/// Whether the hook has Sony's player suspended for the network player; None: no hook.
pub fn app_suspended() -> Option<bool> {
    let s = std::fs::read_to_string(format!("{}/state", app_dir())).ok()?;
    let mut w = s.split_whitespace();
    while let Some(k) = w.next() {
        if k == "suspended" {
            return Some(w.next()? == "1");
        }
    }
    None
}

/// r41: the function mode Sony's app last entered, as the hook reports it ("func N": Sony's
/// FuncMode, 1 USB DAC; -1 not seen yet); None: no hook, or an older one.
pub fn app_func() -> Option<i32> {
    let s = std::fs::read_to_string(format!("{}/state", app_dir())).ok()?;
    let mut w = s.split_whitespace();
    while let Some(k) = w.next() {
        if k == "func" {
            return w.next()?.parse().ok();
        }
    }
    None
}

/// r41: tests that set NETPLAY_SSTRACK and NETPLAY_APP (one environment for the whole process) take turns
#[cfg(test)]
pub static TEST_ENV: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// Opened or closed sony outputs, so a late "restore" does not undo a newer opening.
static SONY_GEN: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// Ask the hook to suspend Sony's player; true once it has (false: no hook, or it did not).
fn sony_release() -> bool {
    match app_suspended() {
        None => return false,
        Some(true) => return true,
        Some(false) => {}
    }
    if !app_send("release") {
        return false;
    }
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(1) {
        if app_suspended() == Some(true) {
            return true;
        }
        std::thread::sleep(Duration::from_millis(30));
    }
    false
}

/// Give Sony's player its track back after `delay`, unless a sony output opened meanwhile.
fn sony_restore_later(delay: Duration) {
    let generation = SONY_GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst) + 1;
    std::thread::spawn(move || {
        std::thread::sleep(delay);
        if SONY_GEN.load(std::sync::atomic::Ordering::SeqCst) == generation && app_suspended() == Some(true) {
            app_send("restore");
        }
    });
}

pub enum OpenError {
    Busy,
    Refused(String),
}

fn aplay_path() -> &'static str {
    if std::path::Path::new("/bin/aplay").exists() { "/bin/aplay" } else { "aplay" }
}

impl Output {
    fn spawn(device: &str, rate: u32) -> Result<Output, OpenError> {
        let mut child = Command::new(aplay_path())
            .args(["-q", "-D", device, "-f", "S16_LE", "-c", "2", "-r", &rate.to_string(), "-t", "raw"])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| OpenError::Refused(format!("aplay: {e}")))?;
        let pipe = child.stdin.take().ok_or(OpenError::Refused("aplay: no stdin".into()))?;
        let mut out = Output { _awake: WakeLock::take("netplayd-output"), child, pipe: Some(pipe), rate, device: device.to_string(), frames: 0, restore_on_drop: false, lines: None, meter: Meter::default(), spectrum: crate::spectrum::Analyzer::new(rate), counted: false };
        // aplay opens the device before it reads; a refusal shows as an early exit.
        let silence = vec![0u8; (rate as usize / 50) * 4]; // 20 ms
        if let Some(p) = out.pipe.as_mut() { let _ = p.write_all(&silence); }
        let t = Instant::now();
        while t.elapsed() < Duration::from_millis(250) {
            if let Ok(Some(_)) = out.child.try_wait() {
                let mut msg = String::new();
                if let Some(mut e) = out.child.stderr.take() {
                    use std::io::Read;
                    let _ = e.read_to_string(&mut msg);
                }
                return Err(if msg.contains("busy") { OpenError::Busy } else { OpenError::Refused(msg.trim().to_string()) });
            }
            std::thread::sleep(Duration::from_millis(25));
        }
        Ok(out)
    }

    /// A music track of Sony's sound service through sstrack: Some once it answers "ready".
    /// Refused (Sony's player holds the music track): the hook suspends Sony's player and sstrack
    /// is tried again. None when it still is, or sstrack is missing or silent for 3 s.
    fn spawn_sony(rate: u32) -> Option<Output> {
        let path = sstrack_path();
        if !SOUND_SERVICE.load(std::sync::atomic::Ordering::SeqCst) || !std::path::Path::new(&path).exists() {
            return None;
        }
        SONY_GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        // Sony's player is suspended first (r32): a track request while Sony's player holds the
        // track is refused, or, right after Sony's player reopened, left unanswered for seconds.
        let released = sony_release();
        let mut out = match Output::try_sstrack(&path, rate) {
            Ok(o) => Some(o),
            Err(m) if released && (m.contains("refused") || m == "no answer") => {
                // the suspension reaches Sony's player thread a moment later
                let mut got = None;
                for wait in [100u64, 200, 300, 400, 600] {
                    std::thread::sleep(Duration::from_millis(wait));
                    if let Ok(o) = Output::try_sstrack(&path, rate) {
                        got = Some(o);
                        break;
                    }
                }
                got
            }
            Err(m) => {
                eprintln!("[netplayd] Sony's sound service not used: {m}");
                None
            }
        };
        if released {
            if out.is_some() {
                eprintln!("[netplayd] Sony's player suspended for the network player");
            } else {
                eprintln!("[netplayd] Sony's sound service not used even with Sony's player suspended");
                app_send("restore");
            }
        }
        if let Some(o) = out.as_mut() {
            o.restore_on_drop = true;
            SONY_GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            eprintln!("[netplayd] output: Sony's sound service, {rate} Hz");
        }
        out
    }

    fn try_sstrack(path: &str, rate: u32) -> Result<Output, String> {
        let mut child = Command::new(path)
            .args([rate.to_string(), "16".into(), "2".into()])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("sstrack: {e}"))?;
        let pipe = child.stdin.take().ok_or("sstrack: no stdin")?;
        let mut so = child.stdout.take().ok_or("sstrack: no stdout")?;
        let (tx, rx) = std::sync::mpsc::channel();
        // every line sstrack prints: "ready", then "flushed …" after each flush
        std::thread::spawn(move || {
            let mut line = Vec::new();
            let mut b = [0u8; 1];
            while so.read(&mut b).map(|n| n == 1).unwrap_or(false) {
                if b[0] != b'\n' {
                    line.push(b[0]);
                    continue;
                }
                if tx.send(String::from_utf8_lossy(&line).into_owned()).is_err() {
                    break;
                }
                line.clear();
            }
        });
        let ready = rx.recv_timeout(Duration::from_secs(3)).map(|l| l.trim() == "ready").unwrap_or(false);
        let mut out = Output { _awake: WakeLock::take("netplayd-output"), child, pipe: Some(pipe), rate, device: "sony".into(), frames: 0, restore_on_drop: false, lines: Some(rx), meter: Meter::default(), spectrum: crate::spectrum::Analyzer::new(rate), counted: false };
        if !ready {
            let mut msg = String::new();
            if let Ok(Some(_)) = out.child.try_wait() {
                if let Some(mut e) = out.child.stderr.take() { let _ = e.read_to_string(&mut msg); }
            }
            return Err(if msg.trim().is_empty() { "no answer".into() } else { msg.trim().to_string() }); // dropped: stopped politely (see Drop)
        }
        out.counted = true;
        SONY_OUTS.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        analyzer_update();
        Ok(out)
    }

    /// Open at `rate`: Sony's sound service first (sstrack), then aplay on hw:0,0 (then hw:0,4),
    /// retrying while the device is busy until `wait` has passed. `keep_going` is polled between
    /// attempts (a Stop while waiting).
    pub fn open(rate: u32, wait: Duration, keep_going: &dyn Fn() -> bool) -> Result<Output, String> {
        if let Some(o) = Output::spawn_sony(rate) {
            return Ok(o);
        }
        let t = Instant::now();
        loop {
            let mut busy = false;
            let mut why = String::new();
            for dev in ["hw:0,0", "hw:0,4"] {
                match Output::spawn(dev, rate) {
                    Ok(o) => return Ok(o),
                    Err(OpenError::Busy) => busy = true,
                    Err(OpenError::Refused(m)) => why = m,
                }
            }
            if !busy {
                return Err(if why.is_empty() { format!("the output refused {rate} Hz") } else { why });
            }
            if t.elapsed() >= wait || !keep_going() {
                return Err("The headphone output is busy.".into());
            }
            std::thread::sleep(Duration::from_millis(300));
        }
    }

    /// Write interleaved stereo S16 frames; blocks at the device's pace.
    pub fn write(&mut self, frames: &[i16]) -> Result<(), String> {
        let bytes: &[u8] = unsafe { std::slice::from_raw_parts(frames.as_ptr() as *const u8, frames.len() * 2) };
        let pipe = self.pipe.as_mut().ok_or("output: closed")?;
        pipe.write_all(bytes).map_err(|e| format!("output: {e}"))?;
        self.frames += (frames.len() / 2) as u64;
        self.meter.feed(frames, self.rate);
        self.spectrum.feed(frames, self.rate);
        Ok(())
    }

    /// r33: drop what is queued (a skip or a seek): sstrack reads away its pipe and drops its
    /// track's queue (SIGUSR1, answered "flushed"); aplay is restarted on its device. Without it
    /// up to 0.6 s of the last song (the pipe, the sound service's queue) played after the change.
    pub fn flush(&mut self) {
        crate::spectrum::clear();   // r41: nor its spectrum
        if self.device == "sony" {
            unsafe { libc::kill(self.child.id() as i32, libc::SIGUSR1) };
            let answered = self.lines.as_ref().map(|rx| {
                let t = Instant::now();
                while t.elapsed() < Duration::from_millis(600) {
                    match rx.recv_timeout(Duration::from_millis(600)) {
                        Ok(l) if l.starts_with("flushed") => return true,
                        Ok(_) => continue,
                        Err(_) => return false,
                    }
                }
                false
            });
            if answered != Some(true) {
                eprintln!("[netplayd] sstrack did not answer the flush");
            }
            return;
        }
        // aplay cannot drop its buffer: start it again on the same device
        if let Ok(o) = Output::spawn(&self.device.clone(), self.rate) {
            *self = o;
        }
    }

    pub fn frames_written(&self) -> u64 {
        self.frames
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        // the meter falls silent with the output
        if METER.load(std::sync::atomic::Ordering::Relaxed) { write_level(0, 0); }
        crate::spectrum::clear();   // r41: and the spectrum's frames not yet heard are not
        if self.counted {
            self.counted = false;
            SONY_OUTS.fetch_sub(1, std::sync::atomic::Ordering::SeqCst);
            analyzer_update();
        }
        if self.device == "sony" {
            // sstrack: end of input and SIGTERM, then time to drop, stop and delete its track;
            // SIGKILL only if it does not end (a killed sstrack would leave the track allocated)
            self.pipe = None;
            unsafe { libc::kill(self.child.id() as i32, libc::SIGTERM) };
            // one that never answered may still be inside its track request: given more time, it
            // ends by itself (and deletes a track it got); killed there, the track could stay taken
            let limit = Duration::from_secs(if self.restore_on_drop { 3 } else { 8 });
            let t = Instant::now();
            while t.elapsed() < limit {
                if let Ok(Some(_)) = self.child.try_wait() {
                    if self.restore_on_drop {
                        sony_restore_later(Duration::from_millis(1500));
                    }
                    return;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            eprintln!("[netplayd] sstrack did not end; killing it");
            if self.restore_on_drop {
                sony_restore_later(Duration::from_millis(1500));
            }
        }
        // aplay: stop at once (a Stop or Pause should not play out ALSA's buffer)
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sony_first_then_fallback() {
        let _env = TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        // (and the spectrum's own test: each output dropped here clears its one queue)
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-out-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mark = dir.join("ended");
        let ready = dir.join("ready.sh");
        // stands in for sstrack: answers ready, plays until its input closes or SIGTERM
        std::fs::write(&ready, format!("#!/bin/sh\ntrap 'echo term > {m}; exit 0' TERM\necho ready\nwhile read -r x; do :; done\necho eof > {m}\n", m = mark.display())).unwrap();
        let refuse = dir.join("refuse.sh");
        std::fs::write(&refuse, "#!/bin/sh\necho 'sstrack: refused: CreateTrack err 1, track none' >&2\nexit 2\n").unwrap();
        for p in [&ready, &refuse] {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        std::env::set_var("NETPLAY_SSTRACK", &ready);
        let mut o = Output::spawn_sony(44100).expect("a ready sstrack is used");
        assert_eq!(o.device, "sony");
        o.write(&[0i16; 64]).unwrap();
        let t = Instant::now();
        drop(o);
        assert!(t.elapsed() < Duration::from_secs(3), "stopped without waiting for SIGKILL");
        let ended = std::fs::read_to_string(&mark).unwrap_or_default();
        assert!(ended.starts_with("term") || ended.starts_with("eof"), "ended by itself: {ended:?}");
        std::env::set_var("NETPLAY_SSTRACK", &refuse);
        assert!(Output::spawn_sony(44100).is_none(), "a refusal falls back");
        std::env::set_var("NETPLAY_SSTRACK", dir.join("missing"));
        assert!(Output::spawn_sony(44100).is_none(), "no sstrack falls back");

        // r31: refused while Sony's player holds the track; the hook suspends it ("release"),
        // sstrack is tried again, and "restore" follows 1.5 s after the last sony output closed
        let app = dir.join("app");
        std::fs::create_dir_all(&app).unwrap();
        let fifo = std::ffi::CString::new(app.join("cmd").to_str().unwrap()).unwrap();
        assert_eq!(unsafe { libc::mkfifo(fifo.as_ptr(), 0o600) }, 0);
        std::fs::write(app.join("state"), "keys sony suspended 0 sony 0\n").unwrap();
        let held = dir.join("held.sh"); // refuses unless the hook says Sony's player is suspended
        std::fs::write(&held, format!("#!/bin/sh\ngrep -q 'suspended 1' {st} || {{ echo 'sstrack: refused: CreateTrack err 1, track none' >&2; exit 2; }}\nexec {r} \"$@\"\n",
            st = app.join("state").display(), r = ready.display())).unwrap();
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&held, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        let heard = std::sync::Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let (opened_tx, opened) = std::sync::mpsc::channel();
        {
            let (app, heard) = (app.clone(), heard.clone());
            std::thread::spawn(move || {
                use std::io::BufRead;
                let f = std::fs::OpenOptions::new().read(true).write(true).open(app.join("cmd")).unwrap();
                let _ = opened_tx.send(());
                for line in std::io::BufReader::new(f).lines().map_while(Result::ok) {
                    let suspended = if line == "release" { 1 } else { 0 };
                    heard.lock().unwrap().push(line);
                    std::fs::write(app.join("state"), format!("keys net suspended {suspended} sony 0\n")).unwrap();
                }
            });
        }
        opened.recv_timeout(Duration::from_secs(2)).unwrap();
        std::env::set_var("NETPLAY_APP", &app);
        std::env::set_var("NETPLAY_SSTRACK", &held);
        let o = Output::spawn_sony(44100).expect("sstrack once Sony's player is suspended");
        assert_eq!(app_suspended(), Some(true));
        assert_eq!(*heard.lock().unwrap(), vec!["release".to_string()]);
        drop(o);
        let o = Output::spawn_sony(44100).expect("the next song keeps the track"); // within 1.5 s
        drop(o);
        std::thread::sleep(Duration::from_millis(1900));
        assert_eq!(*heard.lock().unwrap(), vec!["release".to_string(), "restore".to_string()], "one restore, after the last output");
        assert_eq!(app_suspended(), Some(false));
        std::env::remove_var("NETPLAY_APP");

        let _ = std::fs::remove_dir_all(&dir);
    }
}

// ---- r39: the digital level meter (Now Playing) ---------------------------------------------
// Each channel's peak of what is written, published about 20 times a second as "L R" in dBFS
// (one decimal; -100.0 for silence) to <ui>/level, which Now Playing reads while it shows the meter.
// What is written plays about half a second later (the pipe and Sony's sound service's queue, or
// aplay's buffer, are ahead of the sound), so the peaks are published 0.55 s after they were
// written, in step with what is heard. Off (nothing measured) unless the QML asked ("meter on").

pub static METER: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static LEVEL_FILE: std::sync::OnceLock<String> = std::sync::OnceLock::new();
const METER_DELAY: Duration = Duration::from_millis(550);
const METER_EVERY: Duration = Duration::from_millis(50);

pub fn set_level_file(path: String) {
    // r41: the spectrum's file goes beside it
    if let Some(dir) = std::path::Path::new(&path).parent() {
        crate::spectrum::set_dir(dir.to_path_buf());
    }
    let _ = LEVEL_FILE.set(path);
}

#[derive(Default)]
struct Meter {
    /// the chunk being measured: peak left, peak right, frames
    chunk: (i32, i32, u32),
    /// measured chunks waiting to be heard: when written, peak left, peak right
    pending: std::collections::VecDeque<(Instant, i32, i32)>,
    last: Option<Instant>,
}

impl Meter {
    fn feed(&mut self, frames: &[i16], rate: u32) {
        if !METER.load(std::sync::atomic::Ordering::Relaxed) {
            self.pending.clear();
            self.chunk = (0, 0, 0);
            return;
        }
        let (mut l, mut r, mut n) = self.chunk;
        for f in frames.chunks_exact(2) {
            l = l.max((f[0] as i32).abs());
            r = r.max((f[1] as i32).abs());
        }
        n += (frames.len() / 2) as u32;
        // a chunk per 25 ms of sound (at least)
        if n as u64 * 40 >= rate.max(1) as u64 {
            self.pending.push_back((Instant::now(), l, r));
            self.chunk = (0, 0, 0);
            while self.pending.len() > 200 {
                self.pending.pop_front();
            }
        } else {
            self.chunk = (l, r, n);
        }
        self.publish();
    }

    fn publish(&mut self) {
        let now = Instant::now();
        if self.last.map_or(false, |t| now.duration_since(t) < METER_EVERY) {
            return;
        }
        let (mut l, mut r, mut any) = (0, 0, false);
        while let Some(&(t, a, b)) = self.pending.front() {
            if now.duration_since(t) < METER_DELAY {
                break;
            }
            l = l.max(a);
            r = r.max(b);
            any = true;
            self.pending.pop_front();
        }
        if any {
            self.last = Some(now);
            write_level(l, r);
        }
    }
}

// ---- r39: the levels after Sony's sound processing -----------------------------------------
// netplayd's meter measures its PCM before Sony's sound service. What the DAC gets, after DSEE HX,
// Sony's EQ and effects and Patchman's PEQ, Sony's AudioAnalyzerService measures (Sony's own level
// meters use it); Patchman's pmlevel (source/targets/nw-zx300/native/pmlevel.cpp) listens to it and
// writes <ui dir>/level-dsp, which the page's meter reads before netplayd's level. pmlevel is
// started once and stays (its end would leave Sony's own meters without updates); it is told "on"
// through the FIFO <ui dir>/level-cmd while the meter is shown and the sound goes through Sony's
// sound service (with aplay nothing reaches the analyzer), "off" otherwise.
// r41: "spectrum" instead while Now Playing shows the spectrum analyzer (spectrum.rs) and the screen
// is lit: pmlevel puts the analyzer in Sony's spectrum mode and writes <ui dir>/spectrum-dsp.
pub static SONY_OUTS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
/// what pmlevel was told last: 0 off, 1 the levels ("on"), 2 the spectrum ("spectrum")
static ANALYZER_TOLD: std::sync::Mutex<Option<u8>> = std::sync::Mutex::new(None);

fn pmlevel_path() -> String {
    std::env::var("NETPLAY_PMLEVEL").unwrap_or_else(|_| "/system/vendor/patchman/pmlevel".to_string())
}

/// Tell pmlevel what to measure (the meter or the spectrum shown, the sound through Sony's sound
/// service).
pub fn analyzer_update() {
    use std::sync::atomic::Ordering;
    let sony = SONY_OUTS.load(Ordering::SeqCst) > 0;
    let want: u8 = if !sony {
        0
    } else if crate::spectrum::asked() && crate::spectrum::screen_lit() {
        2
    } else if METER.load(Ordering::SeqCst) {
        1
    } else {
        0
    };
    let mut told = ANALYZER_TOLD.lock().unwrap_or_else(|e| e.into_inner());
    if *told == Some(want) {
        return;
    }
    let Some(dir) = LEVEL_FILE.get().and_then(|p| std::path::Path::new(p).parent().map(|d| d.to_path_buf())) else { return };
    let fifo = dir.join("level-cmd");
    *told = Some(want);
    if tell_pmlevel(&fifo, want) || want == 0 {
        return;
    }
    // not running (nothing reads the FIFO): start it, then tell it
    let path = pmlevel_path();
    if !std::path::Path::new(&path).exists() {
        return;
    }
    match Command::new(&path).arg(&dir).stdin(Stdio::null()).stdout(Stdio::null()).spawn() {
        Ok(_) => {
            std::thread::spawn(move || {
                for _ in 0..20 {
                    std::thread::sleep(Duration::from_millis(150));
                    let now = *ANALYZER_TOLD.lock().unwrap_or_else(|e| e.into_inner());
                    match now {
                        Some(m) if m != 0 => if tell_pmlevel(&fifo, m) { return },
                        _ => return,
                    }
                }
                eprintln!("[netplayd] pmlevel did not answer");
            });
        }
        Err(e) => eprintln!("[netplayd] pmlevel: {e}"),
    }
}

fn tell_pmlevel(fifo: &std::path::Path, what: u8) -> bool {
    use std::os::unix::fs::OpenOptionsExt;
    let line: &[u8] = match what { 2 => b"spectrum\n", 1 => b"on\n", _ => b"off\n" };
    // without a reader the open fails (ENXIO) instead of waiting
    std::fs::OpenOptions::new().write(true).custom_flags(libc::O_NONBLOCK).open(fifo)
        .and_then(|mut f| f.write_all(line))
        .is_ok()
}

fn dbfs(peak: i32) -> f32 {
    if peak <= 0 { -100.0 } else { (20.0 * (peak as f32 / 32768.0).log10()).max(-100.0) }
}

fn write_level(l: i32, r: i32) {
    if let Some(path) = LEVEL_FILE.get() {
        let tmp = format!("{path}.tmp");
        if std::fs::write(&tmp, format!("{:.1} {:.1}\n", dbfs(l), dbfs(r))).is_ok() {
            let _ = std::fs::rename(&tmp, path);
        }
    }
}

#[cfg(test)]
mod meter_tests {
    use super::*;

    #[test]
    fn peaks_in_dbfs() {
        assert_eq!(dbfs(0), -100.0);
        assert!((dbfs(32767) - 0.0).abs() < 0.01);
        assert!((dbfs(16384) + 6.02).abs() < 0.05);
    }

    #[test]
    fn measures_only_when_on_and_after_the_delay() {
        let mut m = Meter::default();
        METER.store(false, std::sync::atomic::Ordering::Relaxed);
        m.feed(&[1000, -2000, 3000, -4000], 44100);
        assert!(m.pending.is_empty());
        METER.store(true, std::sync::atomic::Ordering::Relaxed);
        let block: Vec<i16> = (0..4410).flat_map(|i| [if i == 7 { -12000 } else { 100 }, 200]).collect();
        m.feed(&block, 44100);   // 100 ms: one chunk, peaks 12000 and 200, not yet heard
        assert_eq!(m.pending.len(), 1);
        assert_eq!((m.pending[0].1, m.pending[0].2), (12000, 200));
        assert!(m.last.is_none());
        METER.store(false, std::sync::atomic::Ordering::Relaxed);
    }
}

//! headphone output: Sony's sound service via sstrack, else aplay

use std::io::{Read, Write};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::time::{Duration, Instant};

///////////////
// Wake Lock //
///////////////

/// wake lock held while playing, or the Walkman suspends
pub struct WakeLock(&'static str);

/// holders of each name (the kernel's lock is a name, not a count)
static HELD: std::sync::Mutex<Vec<&'static str>> = std::sync::Mutex::new(Vec::new());

impl WakeLock {
    pub fn take(name: &'static str) -> WakeLock {
        let mut g = HELD.lock().unwrap();
        if !g.contains(&name) {
            let _ = std::fs::write("/sys/power/wake_lock", name);
        }
        g.push(name);
        WakeLock(name)
    }
}

impl Drop for WakeLock {
    fn drop(&mut self) {
        let mut g = HELD.lock().unwrap();
        if let Some(i) = g.iter().position(|n| *n == self.0) {
            g.swap_remove(i);
        }
        if !g.contains(&self.0) {
            let _ = std::fs::write("/sys/power/wake_unlock", self.0);
        }
    }
}

/// let go of what a crashed daemon held (wake locks, Sony's player)
pub fn after_crash() {
    for name in ["netplayd-output", "netplayd-load"] {
        let _ = std::fs::write("/sys/power/wake_unlock", name);
    }
    if app_suspended() == Some(true) {
        // Its sstrack ends first
        sony_restore_later(Duration::from_millis(1500));
    }
}

////////////////////
// Silence Feeder //
////////////////////

/// feed silence while the player writes nothing
struct Feeder {
    pipe: std::sync::Arc<std::sync::Mutex<Option<ChildStdin>>>,
    /// ms since `base` of the player's last write
    last_write: std::sync::Arc<std::sync::atomic::AtomicU64>,
    /// frames of silence written (tests, the log)
    fed: std::sync::Arc<std::sync::atomic::AtomicU64>,
    closed: std::sync::Arc<std::sync::atomic::AtomicBool>,
    base: Instant,
}

const FEED_IDLE: Duration = Duration::from_millis(40);
const FEED_LOW: Duration = Duration::from_millis(60);
const FEED_STEP: Duration = Duration::from_millis(20);
/// time to play out the queued tail at the end of the queue
const TAIL: Duration = Duration::from_millis(650);

/// bytes waiting in a pipe, None where it doesn't work
fn pipe_bytes(fd: i32) -> Option<usize> {
    let mut n: libc::c_int = 0;
    if unsafe { libc::ioctl(fd, libc::FIONREAD as _, &mut n) } == 0 { Some(n.max(0) as usize) } else { None }
}

impl Feeder {
    fn start(pipe: ChildStdin, rate: u32) -> Feeder {
        let f = Feeder {
            pipe: std::sync::Arc::new(std::sync::Mutex::new(Some(pipe))),
            last_write: Default::default(),
            fed: Default::default(),
            closed: Default::default(),
            base: Instant::now(),
        };
        let (pipe, last, fed, closed, base) = (f.pipe.clone(), f.last_write.clone(), f.fed.clone(), f.closed.clone(), f.base);
        let bytes_per_ms = rate as usize * 4 / 1000;
        let step = vec![0u8; bytes_per_ms * FEED_STEP.as_millis() as usize];
        let low = bytes_per_ms * FEED_LOW.as_millis() as usize;
        std::thread::Builder::new().name("feeder".into()).stack_size(64 * 1024).spawn(move || {
            use std::os::unix::io::AsRawFd;
            while !closed.load(std::sync::atomic::Ordering::SeqCst) {
                std::thread::sleep(Duration::from_millis(10));
                let idle = base.elapsed().as_millis() as u64 - last.load(std::sync::atomic::Ordering::SeqCst).min(base.elapsed().as_millis() as u64);
                if idle < FEED_IDLE.as_millis() as u64 {
                    continue;
                }
                let Ok(mut g) = pipe.try_lock() else { continue };
                let Some(p) = g.as_mut() else { return };
                if pipe_bytes(p.as_raw_fd()).map_or(false, |n| n >= low) {
                    continue;
                }
                if p.write_all(&step).is_err() {
                    return;
                }
                fed.fetch_add((step.len() / 4) as u64, std::sync::atomic::Ordering::SeqCst);
            }
        }).ok();
        f
    }

    fn mark(&self) {
        self.last_write.store(self.base.elapsed().as_millis() as u64, std::sync::atomic::Ordering::SeqCst);
    }

    fn since_write(&self) -> Duration {
        Duration::from_millis((self.base.elapsed().as_millis() as u64).saturating_sub(self.last_write.load(std::sync::atomic::Ordering::SeqCst)))
    }
}

////////////
// Output //
////////////

pub struct Output {
    _awake: WakeLock,
    child: Child,
    /// the pipe, shared with the silence feeder
    feeder: Feeder,
    pub rate: u32,
    /// "sony" (sstrack) or the ALSA device aplay plays to
    pub device: String,
    frames: u64,
    /// a sony output that played: closing gives Sony its track back
    restore_on_drop: bool,
    /// sstrack's further lines ("flushed …")
    lines: Option<std::sync::mpsc::Receiver<String>>,
    /// digital level meter's peaks
    meter: Meter,
    /// spectrum analyzer's bands
    spectrum: crate::spectrum::Analyzer,
    /// counted in SONY_OUTS (an output through Sony's sound service)
    counted: bool,
}

fn sstrack_path() -> String {
    std::env::var("NETPLAY_SSTRACK").unwrap_or_else(|_| "/system/vendor/patchman/sstrack".to_string())
}

/// Sony's sound service may be used
pub static SOUND_SERVICE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(true);

/////////////////////
// Sony's App Hook //
/////////////////////

/// hook's folder (NETPLAY_APP overrides it for tests on a computer)
fn app_dir() -> String {
    std::env::var("NETPLAY_APP").unwrap_or_else(|_| "/tmp/patchman-app".to_string())
}

/// one command to the hook, false when the hook is not there
pub fn app_send(line: &str) -> bool {
    use std::os::unix::fs::OpenOptionsExt;
    let path = format!("{}/cmd", app_dir());
    // O_NONBLOCK, so a FIFO nobody reads fails at once
    for attempt in 0..4 {
        match std::fs::OpenOptions::new().write(true).custom_flags(libc::O_NONBLOCK).open(&path) {
            Ok(mut f) => return f.write_all(format!("{line}\n").as_bytes()).is_ok(),
            Err(e) if e.raw_os_error() == Some(libc::ENXIO) && attempt < 3 => std::thread::sleep(Duration::from_millis(100)),
            Err(_) => return false,
        }
    }
    false
}

/// whether the hook gives the side buttons to the network player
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

/// whether the hook has Sony's player suspended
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

/// Sony's app's last FuncMode from the hook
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

/// tests that set NETPLAY_SSTRACK and NETPLAY_APP take turns
#[cfg(test)]
pub static TEST_ENV: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// opened or closed sony outputs (stops a late "restore")
static SONY_GEN: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// ask the hook to suspend Sony's player, true once it has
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

/// give Sony's player its track back after `delay`
fn sony_restore_later(delay: Duration) {
    let generation = SONY_GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst) + 1;
    std::thread::spawn(move || {
        std::thread::sleep(delay);
        if SONY_GEN.load(std::sync::atomic::Ordering::SeqCst) == generation && app_suspended() == Some(true) {
            app_send("restore");
        }
    });
}

/////////////////
// Output Core //
/////////////////

pub enum OpenError {
    Busy,
    Refused(String),
}

fn aplay_path() -> &'static str {
    if std::path::Path::new("/bin/aplay").exists() { "/bin/aplay" } else { "aplay" }
}

/// longest try for Sony's sound service before aplay
const SONY_WAIT: Duration = Duration::from_secs(10);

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
        let mut out = Output { _awake: WakeLock::take("netplayd-output"), child, feeder: Feeder::start(pipe, rate), rate, device: device.to_string(), frames: 0, restore_on_drop: false, lines: None, meter: Meter::default(), spectrum: crate::spectrum::Analyzer::new(rate), counted: false };
        // aplay opens the device first, so a refusal is an early exit
        let silence = vec![0u8; (rate as usize / 50) * 4]; // 20 ms
        if let Some(p) = out.feeder.pipe.lock().unwrap().as_mut() { let _ = p.write_all(&silence); }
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

    /// music track of Sony's sound service through sstrack
    fn spawn_sony(rate: u32, keep_going: &dyn Fn() -> bool) -> Option<Output> {
        let path = sstrack_path();
        if !SOUND_SERVICE.load(std::sync::atomic::Ordering::SeqCst) || !std::path::Path::new(&path).exists() {
            return None;
        }
        SONY_GEN.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        // Suspend Sony's player first, or the request hangs
        let released = sony_release();
        let t = Instant::now();
        let mut out = match Output::try_sstrack(&path, rate) {
            Ok(o) => Some(o),
            Err(m) if released && (m.contains("refused") || m == "no answer") => {
                // The suspension reaches Sony's player thread a moment later
                let mut got = None;
                for wait in [100u64, 200, 300, 400, 600] {
                    // One that never answers takes 11 s to end
                    if !keep_going() || t.elapsed() >= SONY_WAIT {
                        break;
                    }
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
        // Every line sstrack prints: "ready", then "flushed …" after each flush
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
        let mut out = Output { _awake: WakeLock::take("netplayd-output"), child, feeder: Feeder::start(pipe, rate), rate, device: "sony".into(), frames: 0, restore_on_drop: false, lines: Some(rx), meter: Meter::default(), spectrum: crate::spectrum::Analyzer::new(rate), counted: false };
        if !ready {
            let mut msg = String::new();
            if let Ok(Some(_)) = out.child.try_wait() {
                if let Some(mut e) = out.child.stderr.take() { let _ = e.read_to_string(&mut msg); }
            }
            return Err(if msg.trim().is_empty() { "no answer".into() } else { msg.trim().to_string() }); // dropped: stopped politely
        }
        out.counted = true;
        SONY_OUTS.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        analyzer_update();
        Ok(out)
    }

    /// open at `rate`: sstrack first, then aplay (http::INTERRUPTED when a command came first)
    pub fn open(rate: u32, wait: Duration, keep_going: &dyn Fn() -> bool) -> Result<Output, String> {
        if let Some(o) = Output::spawn_sony(rate, keep_going) {
            return Ok(o);
        }
        let t = Instant::now();
        loop {
            if !keep_going() {
                return Err(crate::http::INTERRUPTED.into());
            }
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
            if t.elapsed() >= wait {
                return Err("The headphone output is busy.".into());
            }
            std::thread::sleep(Duration::from_millis(300));
        }
    }

    /// write interleaved stereo S16 frames, blocks at the device's pace
    pub fn write(&mut self, frames: &[i16]) -> Result<(), String> {
        let bytes: &[u8] = unsafe { std::slice::from_raw_parts(frames.as_ptr() as *const u8, frames.len() * 2) };
        {
            let mut g = self.feeder.pipe.lock().unwrap();
            let pipe = g.as_mut().ok_or("output: closed")?;
            pipe.write_all(bytes).map_err(|e| format!("output: {e}"))?;
            self.feeder.mark();
        }
        self.frames += (frames.len() / 2) as u64;
        self.meter.feed(frames, self.rate);
        self.spectrum.feed(frames, self.rate);
        Ok(())
    }

    /// drop what is queued (skip or seek)
    pub fn flush(&mut self) {
        crate::spectrum::clear();   // and its spectrum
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
        // aplay can't drop its buffer, so end it and start another on the same device
        let _ = self.child.kill();
        let _ = self.child.wait();
        if let Ok(o) = Output::spawn(&self.device.clone(), self.rate) {
            *self = o;
        }
    }

    pub fn frames_written(&self) -> u64 {
        self.frames
    }

    /// frames of silence the feeder wrote (tests)
    #[cfg(test)]
    pub fn silence_fed(&self) -> u64 {
        self.feeder.fed.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// end of queue: play out the queued tail, then close
    pub fn finish(self) {
        let left = TAIL.saturating_sub(self.feeder.since_write());
        if !left.is_zero() {
            let frames = self.rate as usize * left.as_millis() as usize / 1000;
            let zeros = vec![0u8; frames * 4];
            if let Some(p) = self.feeder.pipe.lock().unwrap().as_mut() {
                let _ = p.write_all(&zeros);
            }
            // Written: only silence after the tail
            std::thread::sleep(Duration::from_millis(100));
        }
        drop(self);
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        // Meter falls silent with the output
        if METER.load(std::sync::atomic::Ordering::Relaxed) { write_level(0, 0); }
        crate::spectrum::clear();   // and the spectrum's unheard frames
        if self.counted {
            self.counted = false;
            SONY_OUTS.fetch_sub(1, std::sync::atomic::Ordering::SeqCst);
            analyzer_update();
        }
        // Stop the feeder and close the pipe
        self.feeder.closed.store(true, std::sync::atomic::Ordering::SeqCst);
        if self.device == "sony" {
            // Never SIGKILL sstrack first (a leaked track mutes Sony)
            match self.feeder.pipe.try_lock() {
                Ok(mut g) => { *g = None; }
                Err(_) => {
                    unsafe { libc::kill(self.child.id() as i32, libc::SIGTERM) };
                    *self.feeder.pipe.lock().unwrap_or_else(|e| e.into_inner()) = None;
                }
            }
            unsafe { libc::kill(self.child.id() as i32, libc::SIGTERM) };
            // One that never answered gets more time to end by itself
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
        // aplay: stop at once
        let _ = self.child.kill();
        let _ = self.child.wait();
        *self.feeder.pipe.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }
}

///////////
// Tests //
///////////

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sony_first_then_fallback() {
        let _env = TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        // Each output dropped here clears its one queue
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-out-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mark = dir.join("ended");
        let ready = dir.join("ready.sh");
        // Stands in for sstrack
        std::fs::write(&ready, format!("#!/bin/sh\ntrap 'echo term > {m}; exit 0' TERM\necho ready\nwhile read -r x; do :; done\necho eof > {m}\n", m = mark.display())).unwrap();
        let refuse = dir.join("refuse.sh");
        std::fs::write(&refuse, "#!/bin/sh\necho 'sstrack: refused: CreateTrack err 1, track none' >&2\nexit 2\n").unwrap();
        for p in [&ready, &refuse] {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o755)).unwrap();
        }
        std::env::set_var("NETPLAY_SSTRACK", &ready);
        let mut o = Output::spawn_sony(44100, &|| true).expect("a ready sstrack is used");
        assert_eq!(o.device, "sony");
        o.write(&[0i16; 64]).unwrap();
        let t = Instant::now();
        drop(o);
        assert!(t.elapsed() < Duration::from_secs(3), "stopped without waiting for SIGKILL");
        let ended = std::fs::read_to_string(&mark).unwrap_or_default();
        assert!(ended.starts_with("term") || ended.starts_with("eof"), "ended by itself: {ended:?}");
        std::env::set_var("NETPLAY_SSTRACK", &refuse);
        assert!(Output::spawn_sony(44100, &|| true).is_none(), "a refusal falls back");
        std::env::set_var("NETPLAY_SSTRACK", dir.join("missing"));
        assert!(Output::spawn_sony(44100, &|| true).is_none(), "no sstrack falls back");

        // Refused while Sony's player holds the track
        let app = dir.join("app");
        std::fs::create_dir_all(&app).unwrap();
        let fifo = std::ffi::CString::new(app.join("cmd").to_str().unwrap()).unwrap();
        assert_eq!(unsafe { libc::mkfifo(fifo.as_ptr(), 0o600) }, 0);
        std::fs::write(app.join("state"), "keys sony suspended 0 sony 0\n").unwrap();
        let held = dir.join("held.sh"); // refuses unless Sony's player is suspended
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
        let o = Output::spawn_sony(44100, &|| true).expect("sstrack once Sony's player is suspended");
        assert_eq!(app_suspended(), Some(true));
        assert_eq!(*heard.lock().unwrap(), vec!["release".to_string()]);
        drop(o);
        let o = Output::spawn_sony(44100, &|| true).expect("the next song keeps the track"); // within 1.5 s
        drop(o);
        std::thread::sleep(Duration::from_millis(1900));
        assert_eq!(*heard.lock().unwrap(), vec!["release".to_string(), "restore".to_string()], "one restore, after the last output");
        assert_eq!(app_suspended(), Some(false));
        std::env::remove_var("NETPLAY_APP");

        let _ = std::fs::remove_dir_all(&dir);
    }

    /// a second holder of a name keeps the lock when the first goes
    #[test]
    fn wake_lock_counts_its_holders() {
        let held = || HELD.lock().unwrap().iter().filter(|n| **n == "netplayd-test").count();
        let a = WakeLock::take("netplayd-test");
        let b = WakeLock::take("netplayd-test");
        drop(a);
        assert_eq!(held(), 1);
        drop(b);
        assert_eq!(held(), 0);
    }
}

///////////////////////////////
// Level Meter (Now Playing) //
///////////////////////////////

// Peaks as "L R" dBFS to <ui>/level, 0.55 s late

pub static METER: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static LEVEL_FILE: std::sync::OnceLock<String> = std::sync::OnceLock::new();
const METER_DELAY: Duration = Duration::from_millis(550);
const METER_EVERY: Duration = Duration::from_millis(50);

pub fn set_level_file(path: String) {
    // Spectrum's file goes beside it
    if let Some(dir) = std::path::Path::new(&path).parent() {
        crate::spectrum::set_dir(dir.to_path_buf());
    }
    let _ = LEVEL_FILE.set(path);
}

#[derive(Default)]
struct Meter {
    /// chunk being measured: peak left, peak right, frames
    chunk: (i32, i32, u32),
    /// measured chunks waiting to be heard: when written, peak left, peak right
    pending: std::collections::VecDeque<(Instant, i32, i32)>,
    last: Option<Instant>,
}

impl Meter {
    fn feed(&mut self, frames: &[i16], rate: u32) {
        // Nothing measured with the screen off
        if !METER.load(std::sync::atomic::Ordering::Relaxed) || !crate::spectrum::screen_lit() {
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
        // A chunk per 25 ms of sound (at least)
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

//////////////////////////////////////////
// Levels After Sony's Sound Processing //
//////////////////////////////////////////

// Never stop pmlevel (Sony's own meters depend on it)
pub static SONY_OUTS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
/// what pmlevel was told last: 0 off, 1 levels, 2 spectrum
static ANALYZER_TOLD: std::sync::Mutex<Option<u8>> = std::sync::Mutex::new(None);

fn pmlevel_path() -> String {
    std::env::var("NETPLAY_PMLEVEL").unwrap_or_else(|_| "/system/vendor/patchman/pmlevel".to_string())
}

/// tell pmlevel what to measure
pub fn analyzer_update() {
    use std::sync::atomic::Ordering;
    let sony = SONY_OUTS.load(Ordering::SeqCst) > 0;
    let want: u8 = if !sony {
        0
    } else if crate::spectrum::asked() && crate::spectrum::screen_lit() {
        2
    } else if METER.load(Ordering::SeqCst) && crate::spectrum::screen_lit() {
        // Not with the screen off (wasted CPU)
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
    // If not running (nothing reads the FIFO), then start it and tell it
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
    // Without a reader the open fails (ENXIO) instead of waiting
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

/////////////////
// Meter Tests //
/////////////////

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
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        crate::spectrum::set_screen_lit(true);
        let mut m = Meter::default();
        METER.store(false, std::sync::atomic::Ordering::Relaxed);
        m.feed(&[1000, -2000, 3000, -4000], 44100);
        assert!(m.pending.is_empty());
        METER.store(true, std::sync::atomic::Ordering::Relaxed);
        let block: Vec<i16> = (0..4410).flat_map(|i| [if i == 7 { -12000 } else { 100 }, 200]).collect();
        m.feed(&block, 44100); // 100 ms: one chunk, not yet heard
        assert_eq!(m.pending.len(), 1);
        assert_eq!((m.pending[0].1, m.pending[0].2), (12000, 200));
        assert!(m.last.is_none());
        // Screen off: nothing measured, what waited is dropped
        crate::spectrum::set_screen_lit(false);
        m.feed(&block, 44100);
        assert!(m.pending.is_empty());
        crate::spectrum::set_screen_lit(true);
        m.feed(&block, 44100);
        assert_eq!(m.pending.len(), 1);
        METER.store(false, std::sync::atomic::Ordering::Relaxed);
    }
}

//////////////////
// Feeder Tests //
//////////////////

/// silence feeding and tail play-out
#[cfg(test)]
pub(crate) mod feeder_tests {
    use super::*;

    /// the recording as runs: (sample value, frames)
    pub(crate) fn runs(rec: &[u8]) -> Vec<(i16, usize)> {
        let mut out: Vec<(i16, usize)> = vec![];
        for f in rec.chunks_exact(4) {
            let v = i16::from_le_bytes([f[0], f[1]]);
            match out.last_mut() {
                Some((x, n)) if *x == v => *n += 1,
                _ => out.push((v, 1)),
            }
        }
        out
    }

    /// stand-in sstrack that records its input
    pub(crate) fn recorder(dir: &std::path::Path) -> (std::path::PathBuf, std::path::PathBuf) {
        let (rec, mark) = (dir.join("rec.raw"), dir.join("ended"));
        let script = dir.join("sstrack.sh");
        std::fs::write(&script, format!("#!/bin/sh\ntrap '' TERM\necho ready\ncat > {r}\necho eof > {m}\n", r = rec.display(), m = mark.display())).unwrap();
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).unwrap();
        std::env::set_var("NETPLAY_SSTRACK", &script);
        std::env::set_var("NETPLAY_APP", dir.join("no-hook"));
        (rec, mark)
    }

    #[test]
    fn silence_in_the_gaps_and_the_tail_at_the_end() {
        let _env = TEST_ENV.lock().unwrap_or_else(|e| e.into_inner());
        let _spectrum = crate::spectrum::TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-feeder-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let (rec, mark) = recorder(&dir);
        let mut o = Output::spawn_sony(44100, &|| true).expect("the stand-in");
        o.write(&[1000i16; 4410 * 2]).unwrap();          // 0.1 s of a song
        std::thread::sleep(Duration::from_millis(400));   // the next one loads
        let fed = o.silence_fed();
        assert!(fed >= 441, "silence fed while nothing was written: {fed} frames");
        o.write(&[2000i16; 4410 * 2]).unwrap();          // the next song
        o.finish();                                       // the queue's end
        let t = Instant::now();
        while !mark.exists() {
            assert!(t.elapsed() < Duration::from_secs(5), "the stand-in ended");
            std::thread::sleep(Duration::from_millis(20));
        }
        let r = runs(&std::fs::read(&rec).unwrap());
        let values: Vec<i16> = r.iter().map(|x| x.0).collect();
        assert_eq!(values, [1000, 0, 2000, 0], "the song, silence, the next one, silence: {r:?}");
        assert_eq!((r[0].1, r[2].1), (4410, 4410), "each song's sound once, never again");
        assert!(r[1].1 >= 882, "the gap is silence: {} frames", r[1].1);
        assert!(r[3].1 as f64 >= 0.6 * 44100.0, "the tail played out, then silence: {} frames", r[3].1);
        std::env::remove_var("NETPLAY_SSTRACK");
        std::env::remove_var("NETPLAY_APP");
        let _ = std::fs::remove_dir_all(&dir);
    }
}

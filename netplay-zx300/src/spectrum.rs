//! r41: the spectrum analyzer of the network player's Now Playing, drawn as Sony's player draws its
//! own: Now Playing loads Sony's qrc:/components/SpectrumAnalyzer.qml (ui/net/SpectrumView.qml).
//!
//! Sony's player gets its spectrum from Sony's AudioAnalyzerService in spectrum mode, set up from
//! the player's built-in AudioAnalyzerSettings ("Spectrum" ▸ "Model": 2048 samples, 30 updates a
//! second, the 12 passbands below): what the DAC gets, after DSEE HX and the EQs. While the sound
//! goes through Sony's sound service Patchman's pmlevel reads that into <ui>/spectrum-dsp
//! (source/targets/nw-zx300/native/pmlevel.cpp). This is netplayd's own, from the PCM it writes,
//! for the rest (aplay; pmlevel not giving any): <ui>/spectrum. Both files are "SEQ L1 … L12": a
//! frame number and each band's level as Sony's player takes it from its analyzer (dB of the band's
//! peak, rounded up; -81 for nothing). The page turns the levels into bars, peaks and their fall as
//! Sony's player does (ui/net/Spectrum.js).
//!
//! Each band is a band-pass biquad on the mono mix, designed as Sony's analyzer designs its
//! passbands (the bilinear transform of s/Q / (s² + s/Q + 1) at the band's centre, 0 dB there, with
//! Sony's Q; a band above half the sample rate stays empty, as in Sony's); each band's peak over
//! 1/30 s makes a frame. With Sony's narrow bands (Q 400) music reads as Sony's analyzer reads it:
//! measured on the player, a band of broad sound about 20 dB under what a Q of 4 gives (a band's
//! share of broad sound goes with its width: 10 log10(400 / 4)), while a tone at a band's centre
//! reads its own level. (In f64: at Q 400 the 50 Hz band's poles are 1 - 8e-6 from the unit circle,
//! where f32's rounding would light the band by itself.) The narrow bands answer as Sony's do: a
//! tone fills the 50 Hz band over a few seconds, the 1 kHz band in about half a second.
//!
//! Frames are published 0.55 s after their sound was written, as the level meter's are (what is
//! written plays about half a second later), by a thread of their own, so that they come at an
//! even 30 a second whatever the size of what is written.
//!
//! Measured only while the page asked ("spectrum on": the view is shown and something plays,
//! renewed every 20 s and lapsing a minute after the last), the screen is on, and pmlevel is not
//! giving Sony's own (its file older than a second).

use std::collections::VecDeque;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use std::sync::{Condvar, Mutex, OnceLock};
use std::time::{Duration, Instant};

pub const BANDS: usize = 12;
/// Sony's passbands (its player's built-in "Spectrum" settings: fc and qf, 400 and 300 for the
/// last), the labels of Sony's ic_audio_player_spectrum_analyzer_band_values.png: 50 100 160 250
/// 500 750 1K 2K 4K 8K 16K HIGH. Sony's analyzer takes qf as the filter's Q as is, and so does this.
pub const PASSBANDS: [(u32, f64); BANDS] = [
    (50, 400.0), (100, 400.0), (160, 400.0), (250, 400.0), (500, 400.0), (750, 400.0),
    (1000, 400.0), (2000, 400.0), (4000, 400.0), (8000, 400.0), (16000, 400.0), (28000, 300.0),
];
/// frames a second (Sony's audio_analyzer_update_rate)
pub const PER_SECOND: u32 = 30;
/// Sony's floor: a band at or below it shows nothing
pub const FLOOR: i32 = -81;
/// as the level meter's (output.rs): what is written plays about this much later
pub const DELAY: Duration = Duration::from_millis(550);
/// "spectrum on" holds this long unless the page says it again (it does every 20 s)
const LEASE: Duration = Duration::from_secs(60);
/// how often the measuring checks whether it is wanted (asked, screen, pmlevel)
const CHECK_EVERY: Duration = Duration::from_millis(500);

// ---- what the page asked ---------------------------------------------------------------------

/// the last "spectrum on" (None: "spectrum off")
static ASKED: Mutex<Option<Instant>> = Mutex::new(None);
/// the screen was lit at the last check (Sony's backlight)
static SCREEN: AtomicBool = AtomicBool::new(true);

/// "spectrum on" / "spectrum off" from the page
pub fn ask(on: bool) {
    *ASKED.lock().unwrap_or_else(|e| e.into_inner()) = if on { Some(Instant::now()) } else { None };
}

/// The page shows the spectrum (asked within the last minute).
pub fn asked() -> bool {
    ASKED.lock().unwrap_or_else(|e| e.into_inner()).map_or(false, |t| t.elapsed() < LEASE)
}

/// The screen was lit at the last check (true when nothing measured needs to know: neither the
/// spectrum nor, r49, the level meter is shown).
pub fn screen_lit() -> bool {
    SCREEN.load(Ordering::SeqCst)
}

/// (tests: the screen as a check would have found it)
#[cfg(test)]
pub fn set_screen_lit(lit: bool) {
    SCREEN.store(lit, Ordering::SeqCst);
}

fn backlight_path() -> String {
    std::env::var("NETPLAY_BACKLIGHT").unwrap_or_else(|_| "/sys/class/leds/lcd-backlight/brightness".to_string())
}

/// Sony's backlight is on (no such file: on).
fn screen_on() -> bool {
    match std::fs::read_to_string(backlight_path()) {
        Ok(s) => s.trim().parse::<u32>().map_or(true, |b| b > 0),
        Err(_) => true,
    }
}

// ---- what Now Playing shows in the artwork's place ---------------------------------------------

/// 0 the artwork ("cover"), 1 the spectrum analyzer ("spectrum"), 2 the digital level meter
/// ("meter", above a smaller artwork); netplay.conf display=…, state.json "display"
static DISPLAY: AtomicU8 = AtomicU8::new(0);
const DISPLAYS: [&str; 3] = ["cover", "spectrum", "meter"];

pub fn display() -> &'static str {
    DISPLAYS[DISPLAY.load(Ordering::SeqCst) as usize % 3]
}

/// Anything else than "spectrum" or "meter" is the artwork.
pub fn set_display(d: &str) -> &'static str {
    let i = DISPLAYS.iter().position(|x| *x == d).unwrap_or(0);
    DISPLAY.store(i as u8, Ordering::SeqCst);
    DISPLAYS[i]
}

// ---- files -----------------------------------------------------------------------------------

/// The folder shared with the page (output.rs sets it with the level file's).
pub fn set_dir(dir: PathBuf) {
    let _ = PUBLISHER.dir.set(dir);
}

/// pmlevel gives Sony's own spectrum: its file in `dir` was written within the last second.
fn sony_fresh(dir: Option<&PathBuf>) -> bool {
    let Some(dir) = dir else { return false };
    std::fs::metadata(dir.join("spectrum-dsp"))
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.elapsed().ok())
        .map_or(false, |age| age < Duration::from_secs(1))
}

fn write_frame(dir: &PathBuf, seq: u64, levels: &[i8; BANDS]) {
    let mut text = seq.to_string();
    for l in levels {
        text.push(' ');
        text.push_str(&l.to_string());
    }
    text.push('\n');
    let (path, tmp) = (dir.join("spectrum"), dir.join("spectrum.tmp"));
    if std::fs::write(&tmp, text).is_ok() {
        let _ = std::fs::rename(&tmp, path);
    }
}

// ---- measuring -------------------------------------------------------------------------------

/// The filter bank on one output's PCM (output.rs feeds it what it writes).
pub struct Analyzer {
    rate: u32,
    b0: [f64; BANDS],
    a1: [f64; BANDS],
    a2: [f64; BANDS],
    s1: [f64; BANDS],
    s2: [f64; BANDS],
    peak: [f64; BANDS],
    /// samples in the frame being measured, and in a frame
    n: u32,
    len: u32,
    on: bool,
    checked: Option<Instant>,
    /// where its frames go (PUBLISHER; a test's own)
    out: &'static Publisher,
}

/// One band's coefficients at `rate` (b1 is 0 and b2 is -b0): (b0, a1, a2), all 0 above half the
/// sample rate.
pub fn coefficients(fc: u32, q: f64, rate: u32) -> (f64, f64, f64) {
    if rate == 0 || fc > rate / 2 {
        return (0.0, 0.0, 0.0);
    }
    let k = (std::f64::consts::PI * fc as f64 / rate as f64).tan();
    let kq = k / q;
    let norm = 1.0 / (1.0 + kq + k * k);
    (kq * norm, 2.0 * (k * k - 1.0) * norm, (1.0 - kq + k * k) * norm)
}

/// A band's peak (16-bit full scale 32767) as Sony's player takes its analyzer's: whole dB, rounded
/// up, -81 and below for nothing.
pub fn level(peak: f64) -> i8 {
    let p = peak.floor();
    if p < 1.0 {
        return FLOOR as i8;
    }
    ((20.0 * (p / 32767.0).log10()).ceil() as i32).clamp(FLOOR, 0) as i8
}

impl Analyzer {
    pub fn new(rate: u32) -> Analyzer {
        Analyzer::to(rate, &PUBLISHER)
    }

    fn to(rate: u32, out: &'static Publisher) -> Analyzer {
        let mut a = Analyzer { rate: 0, b0: [0.0; BANDS], a1: [0.0; BANDS], a2: [0.0; BANDS], s1: [0.0; BANDS], s2: [0.0; BANDS],
                               peak: [0.0; BANDS], n: 0, len: 1, on: false, checked: None, out };
        a.design(rate);
        a
    }

    fn design(&mut self, rate: u32) {
        self.rate = rate;
        for (b, &(fc, q)) in PASSBANDS.iter().enumerate() {
            (self.b0[b], self.a1[b], self.a2[b]) = coefficients(fc, q, rate);
        }
        self.len = (rate / PER_SECOND).max(1);
        self.reset();
    }

    fn reset(&mut self) {
        self.s1 = [0.0; BANDS];
        self.s2 = [0.0; BANDS];
        self.peak = [0.0; BANDS];
        self.n = 0;
    }

    /// Whether to measure, checked twice a second: asked, the screen lit, no levels from pmlevel.
    /// A change of the page's wish or of the screen goes on to pmlevel (output.rs analyzer_update).
    fn check(&mut self, now: Instant) {
        if self.checked.map_or(false, |t| now.duration_since(t) < CHECK_EVERY) {
            return;
        }
        self.checked = Some(now);
        let asked = asked();
        // (the backlight is read only while the spectrum is asked, or r49 the level meter is shown:
        // with the screen off neither is measured, and the page stops reading them, state.json "lit")
        let lit = !(asked || crate::output::METER.load(Ordering::SeqCst)) || screen_on();
        let lit_changed = SCREEN.swap(lit, Ordering::SeqCst) != lit;
        if LAST_ASKED.swap(asked, Ordering::SeqCst) != asked || lit_changed {
            crate::output::analyzer_update();
        }
        let on = asked && lit && !sony_fresh(self.out.dir.get());
        if on != self.on {
            self.on = on;
            self.reset();
        }
    }

    /// One sample of the mono mix; the frame's levels when it completes one.
    #[inline]
    fn sample(&mut self, x: f64) -> Option<[i8; BANDS]> {
        for b in 0..BANDS {
            // transposed direct form II, b1 = 0 and b2 = -b0
            let y = self.b0[b] * x + self.s1[b];
            self.s1[b] = self.s2[b] - self.a1[b] * y;
            self.s2[b] = -self.b0[b] * x - self.a2[b] * y;
            self.peak[b] = self.peak[b].max(y.abs());
        }
        self.n += 1;
        if self.n < self.len {
            return None;
        }
        let mut levels = [0i8; BANDS];
        for b in 0..BANDS {
            levels[b] = level(self.peak[b]);
            // (no denormals in the filters' fade-out)
            if self.s1[b].abs() < 1e-30 { self.s1[b] = 0.0; }
            if self.s2[b].abs() < 1e-30 { self.s2[b] = 0.0; }
        }
        self.peak = [0.0; BANDS];
        self.n = 0;
        Some(levels)
    }

    /// Measure written interleaved stereo S16 frames (when wanted).
    pub fn feed(&mut self, frames: &[i16], rate: u32) {
        let now = Instant::now();
        self.check(now);
        if !self.on {
            return;
        }
        if rate != self.rate {
            self.design(rate);
        }
        for (i, f) in frames.chunks_exact(2).enumerate() {
            if let Some(levels) = self.sample((f[0] as f64 + f[1] as f64) * 0.5) {
                // heard DELAY after it was written, as far into what this call wrote
                let at = now + DELAY + Duration::from_micros((i as u64 + 1) * 1_000_000 / self.rate.max(1) as u64);
                self.out.publish(at, levels);
            }
        }
    }
}

/// what the last check found the page asked (so a change goes on to pmlevel once)
static LAST_ASKED: AtomicBool = AtomicBool::new(false);

// ---- publishing ------------------------------------------------------------------------------

struct Queue {
    frames: VecDeque<(Instant, [i8; BANDS])>,
    running: bool,
    seq: u64,
}

/// Frames waiting to be heard, and the thread that publishes them into `dir`.
pub struct Publisher {
    queue: Mutex<Queue>,
    wake: Condvar,
    dir: OnceLock<PathBuf>,
}

/// netplayd's (<ui>/spectrum)
static PUBLISHER: Publisher = Publisher::new();

/// Drop what is waiting to be published (a pause, a stop, a skip or a seek: that sound is not heard).
pub fn clear() {
    PUBLISHER.clear();
}

impl Publisher {
    const fn new() -> Publisher {
        Publisher { queue: Mutex::new(Queue { frames: VecDeque::new(), running: false, seq: 0 }), wake: Condvar::new(), dir: OnceLock::new() }
    }

    fn publish(&'static self, at: Instant, levels: [i8; BANDS]) {
        let mut q = self.queue.lock().unwrap_or_else(|e| e.into_inner());
        q.frames.push_back((at, levels));
        while q.frames.len() > 64 {
            q.frames.pop_front();
        }
        if q.running {
            self.wake.notify_one();
            return;
        }
        q.running = true;
        if q.seq == 0 {
            // (a frame number unlike the last run's, so a restarted netplayd's first frame counts)
            q.seq = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64 % 1_000_000_000).unwrap_or(1).max(1);
        }
        if std::thread::Builder::new().name("spectrum".into()).spawn(move || self.run()).is_err() {
            q.running = false;
        }
    }

    fn clear(&self) {
        self.queue.lock().unwrap_or_else(|e| e.into_inner()).frames.clear();
    }

    /// Publishes each frame when its sound is heard; ends after 2 s without any.
    fn run(&self) {
        let mut q = self.queue.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            let now = Instant::now();
            let next = q.frames.front().map(|f| f.0);
            match next {
                None => {
                    let (g, t) = self.wake.wait_timeout(q, Duration::from_secs(2)).unwrap_or_else(|e| e.into_inner());
                    q = g;
                    if t.timed_out() && q.frames.is_empty() {
                        q.running = false;
                        return;
                    }
                }
                Some(at) if at > now => {
                    q = self.wake.wait_timeout(q, at - now).unwrap_or_else(|e| e.into_inner()).0;
                }
                Some(_) => {
                    // every frame due (more than one only after a stall): each band's loudest
                    let mut levels = [FLOOR as i8; BANDS];
                    while let Some(&(at, l)) = q.frames.front() {
                        if at > now {
                            break;
                        }
                        for b in 0..BANDS {
                            levels[b] = levels[b].max(l[b]);
                        }
                        q.frames.pop_front();
                    }
                    q.seq += 1;
                    let seq = q.seq;
                    drop(q);
                    if let Some(dir) = self.dir.get() {
                        write_frame(dir, seq, &levels);
                    }
                    q = self.queue.lock().unwrap_or_else(|e| e.into_inner());
                }
            }
        }
    }
}

#[cfg(test)]
pub static TEST_LOCK: Mutex<()> = Mutex::new(());

#[cfg(test)]
mod tests {
    use super::*;

    fn sine(freq: f64, amp: f64, rate: u32, secs: f64) -> Vec<i16> {
        let n = (rate as f64 * secs) as usize;
        (0..n).flat_map(|i| {
            let v = (amp * (2.0 * std::f64::consts::PI * freq * i as f64 / rate as f64).sin()) as i16;
            [v, v]
        }).collect()
    }

    /// Uniform white noise (a fixed generator), both channels the same.
    fn noise(amp: f64, rate: u32, secs: f64) -> Vec<i16> {
        let mut x: u32 = 12345;
        (0..(rate as f64 * secs) as usize).flat_map(|_| {
            x = x.wrapping_mul(1664525).wrapping_add(1013904223);
            let v = ((x >> 8) as f64 / (1u32 << 24) as f64 * 2.0 - 1.0) * amp;
            [v as i16, v as i16]
        }).collect()
    }

    /// Run frames through a bank that measures, without the page or files: each frame's levels
    /// (with Sony's Q, or another for every band).
    fn measure_q(pcm: &[i16], rate: u32, q: Option<f64>) -> Vec<[i8; BANDS]> {
        let mut a = Analyzer::new(rate);
        if let Some(q) = q {
            for (b, &(fc, _)) in PASSBANDS.iter().enumerate() {
                (a.b0[b], a.a1[b], a.a2[b]) = coefficients(fc, q, rate);
            }
        }
        pcm.chunks_exact(2).filter_map(|f| a.sample((f[0] as f64 + f[1] as f64) * 0.5)).collect()
    }

    fn measure(pcm: &[i16], rate: u32) -> Vec<[i8; BANDS]> {
        measure_q(pcm, rate, None)
    }

    /// seconds for a band to settle on a steady tone (six times its envelope's time constant Q / π fc)
    fn settle(fc: u32, q: f64) -> f64 {
        (6.0 * q / (std::f64::consts::PI * fc as f64)).max(1.0)
    }

    #[test]
    fn levels_as_sony_takes_them() {
        assert_eq!(level(0.0), -81);
        assert_eq!(level(0.9), -81);
        assert_eq!(level(32767.0), 0);
        assert_eq!(level(40000.0), 0);
        assert_eq!(level(16384.0), -6);        // -6.02, rounded up
        assert_eq!(level(3.0), -80);           // -80.77
        assert_eq!(level(2.0), -81);           // -84.3: the floor
    }

    #[test]
    fn coefficients_peak_at_the_centre() {
        // 0 dB at fc: |H(e^jw0)| = 1
        for &(fc, q) in &PASSBANDS[..11] {
            for rate in [44100u32, 48000] {
                let (b0, a1, a2) = coefficients(fc, q, rate);
                let w = 2.0 * std::f64::consts::PI * fc as f64 / rate as f64;
                let z1 = num(w, 1.0);
                let z2 = num(w, 2.0);
                let nr = b0 as f64 * (1.0 - z2.0);
                let ni = b0 as f64 * (0.0 - z2.1);
                let dr = 1.0 + a1 as f64 * z1.0 + a2 as f64 * z2.0;
                let di = a1 as f64 * z1.1 + a2 as f64 * z2.1;
                let g = ((nr * nr + ni * ni) / (dr * dr + di * di)).sqrt();
                assert!((g - 1.0).abs() < 0.01, "{fc} Hz at {rate}: {g}");
            }
        }
        // the HIGH band (28 kHz) is above half of 44.1 and 48 kHz: empty, as in Sony's analyzer
        assert_eq!(coefficients(28000, 3.0, 48000), (0.0, 0.0, 0.0));
        assert_ne!(coefficients(28000, 3.0, 96000), (0.0, 0.0, 0.0));
    }

    // e^-jnw as (re, im)
    fn num(w: f64, n: f64) -> (f64, f64) {
        ((n * w).cos(), -(n * w).sin())
    }

    #[test]
    fn a_sine_lights_its_band_most() {
        for rate in [44100u32, 48000] {
            for (b, &(fc, q)) in PASSBANDS.iter().enumerate().take(11) {
                let secs = settle(fc, q);
                let frames = measure(&sine(fc as f64, 16000.0, rate, secs), rate);
                assert_eq!(frames.len(), (secs * PER_SECOND as f64) as usize);
                // settled (the 50 Hz band takes a few frames)
                let l = frames[frames.len() - 1];
                let top = (0..BANDS).max_by_key(|&i| l[i]).unwrap();
                assert_eq!(top, b, "{fc} Hz at {rate}: {l:?}");
                assert!(l[b] >= -7 && l[b] <= -6, "{fc} Hz at {rate}: its band at {} dB", l[b]);
                // the neighbours well below
                if b > 0 { assert!(l[b - 1] < l[b] - 3, "{fc} Hz: band {} at {}", b - 1, l[b - 1]); }
                if b + 1 < 11 { assert!(l[b + 1] < l[b] - 3, "{fc} Hz: band {} at {}", b + 1, l[b + 1]); }
                assert_eq!(l[11], FLOOR as i8, "HIGH stays empty at {rate}");
            }
        }
    }

    /// Sony's narrow bands read broad sound about 20 dB under bands of Q 4 (what netplayd's own
    /// read 20 dB hotter than Sony's analyzer on the player), and a tone at a centre the same.
    #[test]
    fn broad_sound_reads_as_sonys() {
        let pcm = noise(16000.0, 44100, 6.0);
        let narrow = measure(&pcm, 44100);
        let wide = measure_q(&pcm, 44100, Some(4.0));
        // the last 2 s, each band's average, 500 Hz to 16 kHz (the low bands take longer to fill)
        let avg = |f: &Vec<[i8; BANDS]>, b: usize| f[f.len() - 60..].iter().map(|l| l[b] as f64).sum::<f64>() / 60.0;
        // (20 dB of width, and some more of peak: a narrow band's sound swells and fades slowly,
        // so a frame catches fewer of its peaks; on the player music read 16 to 40 dB lower, ~25)
        let d: Vec<f64> = (4..11).map(|b| avg(&wide, b) - avg(&narrow, b)).collect();
        for (i, d) in d.iter().enumerate() {
            assert!((18.0..=32.0).contains(d), "band {}: {:.1} (Q 4) against {:.1} (Sony's): {d:.1} dB", i + 4, avg(&wide, i + 4), avg(&narrow, i + 4));
        }
        println!("Q 4 minus Sony's, 500 Hz to 16 kHz: {d:.1?}");
        let tone = measure(&sine(2000.0, 32000.0, 44100, 1.0), 44100);
        assert!(tone.last().unwrap()[7] >= -1, "a full-scale tone at 2 kHz: {:?}", tone.last());
    }

    #[test]
    fn silence_is_all_empty() {
        let frames = measure(&vec![0i16; 44100 * 2], 44100);
        assert_eq!(frames.len(), 30);
        assert!(frames.iter().all(|f| f.iter().all(|&l| l == FLOOR as i8)));
        // and after sound, it empties again
        let mut pcm = sine(1000.0, 20000.0, 44100, 1.0);
        pcm.extend(vec![0i16; 44100 * 2 * 2]);
        let frames = measure(&pcm, 44100);
        assert!(frames[25][6] > -10);
        assert!(frames.last().unwrap().iter().all(|&l| l == FLOOR as i8));
    }

    #[test]
    fn published_in_step_with_the_sound() {
        let _g = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("netplay-spectrum-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        // (a publisher of its own: other tests' outputs feed and clear netplayd's)
        let out: &'static Publisher = Box::leak(Box::new(Publisher::new()));
        out.dir.set(dir.clone()).unwrap();
        let file = dir.join("spectrum");
        let _ = std::fs::remove_file(&file);
        std::env::set_var("NETPLAY_BACKLIGHT", dir.join("brightness"));
        std::fs::write(dir.join("brightness"), "200\n").unwrap();

        // not asked: nothing measured, nothing written
        ask(false);
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.2), 44100);
        assert!(!a.on);
        std::thread::sleep(Duration::from_millis(700));
        assert!(!file.exists());

        // asked: 0.2 s of sound is 6 frames, published from 0.55 s on, about 33 ms apart
        ask(true);
        assert!(asked());
        let mut a = Analyzer::to(44100, out);
        let t0 = Instant::now();
        a.feed(&sine(8000.0, 16000.0, 44100, 0.2), 44100);
        assert!(a.on);
        let mut seen: Vec<(Duration, String)> = vec![];
        while t0.elapsed() < Duration::from_millis(1100) {
            if let Ok(s) = std::fs::read_to_string(&file) {
                if seen.last().map_or(true, |l| l.1 != s) { seen.push((t0.elapsed(), s)); }
            }
            std::thread::sleep(Duration::from_millis(3));
        }
        assert!(seen.len() >= 5 && seen.len() <= 6, "frames seen: {seen:?}");
        assert!(seen[0].0 >= Duration::from_millis(560) && seen[0].0 < Duration::from_millis(750), "first at {:?}", seen[0].0);
        let span = seen[seen.len() - 1].0 - seen[0].0;
        assert!(span >= Duration::from_millis(100) && span < Duration::from_millis(220), "6 frames over {span:?}");
        let f: Vec<i32> = seen[2].1.split_whitespace().map(|x| x.parse().unwrap()).collect();
        assert_eq!(f.len(), 1 + BANDS);
        assert!(f[1 + 9] >= -7, "8 kHz lit: {f:?}");
        assert_eq!(f[1 + 11], FLOOR);
        let seqs: Vec<i64> = seen.iter().map(|s| s.1.split_whitespace().next().unwrap().parse().unwrap()).collect();
        assert!(seqs.windows(2).all(|w| w[1] > w[0]), "frame numbers rise: {seqs:?}");

        // a seek or a stop: what waits is not published
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.2), 44100);
        out.clear();
        let before = std::fs::read_to_string(&file).unwrap();
        std::thread::sleep(Duration::from_millis(800));
        assert_eq!(std::fs::read_to_string(&file).unwrap(), before);

        // the screen off: nothing measured
        std::fs::write(dir.join("brightness"), "0\n").unwrap();
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(!a.on);
        assert!(!screen_lit());
        std::fs::write(dir.join("brightness"), "120\n").unwrap();

        // pmlevel giving Sony's own: netplayd measures nothing
        std::fs::write(dir.join("spectrum-dsp"), "1 -20 -20 -20 -20 -20 -20 -20 -20 -20 -20 -20 -81\n").unwrap();
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(!a.on);
        let _ = std::fs::remove_file(dir.join("spectrum-dsp"));

        // "spectrum off": not measured
        ask(false);
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(!a.on);

        // r49: the level meter shown (no spectrum): the backlight is read too, and the screen off
        // is known (output.rs measures nothing for the meter then, pmlevel is told "off")
        crate::output::METER.store(true, Ordering::SeqCst);
        std::fs::write(dir.join("brightness"), "0\n").unwrap();
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(!a.on);
        assert!(!screen_lit());
        std::fs::write(dir.join("brightness"), "90\n").unwrap();
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(screen_lit());
        // neither shown: the backlight is not read, and counts as lit
        crate::output::METER.store(false, Ordering::SeqCst);
        std::fs::write(dir.join("brightness"), "0\n").unwrap();
        let mut a = Analyzer::to(44100, out);
        a.feed(&sine(1000.0, 16000.0, 44100, 0.1), 44100);
        assert!(screen_lit());
        std::env::remove_var("NETPLAY_BACKLIGHT");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// The filter bank's cost: `cargo test --release spectrum::tests::cost -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn cost() {
        let pcm = sine(1000.0, 16000.0, 44100, 60.0);
        let mut a = Analyzer::new(44100);
        let t = Instant::now();
        let mut frames = 0;
        for f in pcm.chunks_exact(2) {
            if a.sample((f[0] as f64 + f[1] as f64) * 0.5).is_some() { frames += 1; }
        }
        let e = t.elapsed();
        assert_eq!(frames, 1800);
        println!("60 s of 44.1 kHz in {e:?}: {:.2} ns a sample, {:.3}% of a core", e.as_nanos() as f64 / (44100.0 * 60.0), e.as_secs_f64() / 60.0 * 100.0);
    }

    #[test]
    fn the_display_choice() {
        assert_eq!(set_display("spectrum"), "spectrum");
        assert_eq!(display(), "spectrum");
        assert_eq!(set_display("meter"), "meter");
        assert_eq!(set_display("bogus"), "cover");
        assert_eq!(display(), "cover");
    }
}

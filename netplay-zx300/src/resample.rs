//! From the decoder's samples (any rate, any channel count, i32 full scale) to the output's
//! S16 stereo at 44.1 or 48 kHz: channels mixed to two (mono duplicated, extra channels folded
//! into L/R), the rate converted with a polyphase windowed-sinc filter when the device will not
//! take the source rate, software volume when below 100%, and TPDF dither when anything other
//! than a straight 16-bit copy happened. 16-bit 44.1/48 kHz at full volume passes bit-exact.

const TAPS: usize = 32; // per side
const PHASES: usize = 512;

pub fn output_rate(src: u32) -> u32 {
    match src {
        44100 | 48000 => src,
        r if r % 11025 == 0 => 44100, // 22.05, 88.2, 176.4, 352.8 kHz
        r if r % 8000 == 0 => 48000,  // 32, 96, 192, 384 kHz
        _ => 44100,
    }
}

pub struct Converter {
    in_rate: u32,
    out_rate: u32,
    in_ch: usize,
    bits16: bool,
    // resampler state (stereo f32, input-rate history)
    table: Vec<f32>, // PHASES+1 rows of 2*TAPS coefficients
    hist: Vec<[f32; 2]>,
    pos: f64, // position of the next output sample, in input samples, relative to hist[TAPS-1]
    step: f64,
    rng: u32,
    pub volume: u32, // 0..=100
}

fn bessel_i0(x: f64) -> f64 {
    let mut sum = 1.0;
    let mut term = 1.0;
    let y = x * x / 4.0;
    for k in 1..50 {
        term *= y / (k as f64 * k as f64);
        sum += term;
        if term < 1e-12 * sum {
            break;
        }
    }
    sum
}

impl Converter {
    pub fn new(in_rate: u32, out_rate: u32, in_ch: usize, src_bits: u32) -> Self {
        let mut c = Converter {
            in_rate,
            out_rate,
            in_ch: in_ch.max(1),
            bits16: src_bits <= 16,
            table: vec![],
            hist: vec![[0.0; 2]; 2 * TAPS],
            pos: 0.0,
            step: in_rate as f64 / out_rate as f64,
            rng: 0x1234_5678,
            volume: 100,
        };
        if in_rate != out_rate {
            // Kaiser-windowed sinc, cutoff just under the lower Nyquist
            let cutoff = 0.95 * (out_rate.min(in_rate) as f64) / (in_rate as f64); // of the input Nyquist... in cycles/sample * 2
            let beta = 9.0;
            let i0b = bessel_i0(beta);
            let mut t = vec![0f32; (PHASES + 1) * 2 * TAPS];
            for p in 0..=PHASES {
                let frac = p as f64 / PHASES as f64;
                let mut sum = 0.0;
                let row = &mut t[p * 2 * TAPS..(p + 1) * 2 * TAPS];
                for k in 0..2 * TAPS {
                    let x = k as f64 - (TAPS as f64 - 1.0) - frac; // distance in input samples
                    let s = if x.abs() < 1e-9 { cutoff } else { (std::f64::consts::PI * cutoff * x).sin() / (std::f64::consts::PI * x) };
                    let w = x / TAPS as f64;
                    let win = if w.abs() >= 1.0 { 0.0 } else { bessel_i0(beta * (1.0 - w * w).sqrt()) / i0b };
                    row[k] = (s * win) as f32;
                    sum += s * win;
                }
                for v in row.iter_mut() {
                    *v = (*v as f64 / sum) as f32;
                }
            }
            c.table = t;
        }
        c
    }

    pub fn out_rate(&self) -> u32 {
        self.out_rate
    }

    fn dither(&mut self) -> f32 {
        // TPDF, ±1 LSB of 16-bit, from two xorshift draws
        let mut draw = || {
            self.rng ^= self.rng << 13;
            self.rng ^= self.rng >> 17;
            self.rng ^= self.rng << 5;
            (self.rng as f32 / u32::MAX as f32) - 0.5
        };
        draw() + draw()
    }

    fn to_stereo(&self, s: &[i32], f: usize) -> [f32; 2] {
        let ch = self.in_ch;
        let g = |v: i32| v as f32 / 2147483648.0;
        match ch {
            1 => {
                let m = g(s[f]);
                [m, m]
            }
            2 => [g(s[2 * f]), g(s[2 * f + 1])],
            _ => {
                // L, R, then fold the rest in at -3 dB (centre/surrounds), LFE dropped
                let b = f * ch;
                let (mut l, mut r) = (g(s[b]), g(s[b + 1]));
                for c in 2..ch {
                    if ch >= 6 && c == 3 {
                        continue;
                    }
                    let v = g(s[b + c]) * 0.7071;
                    if c == 2 || c % 2 == 0 { l += v; r += if c == 2 { v } else { 0.0 }; } else { r += v; }
                }
                [l * 0.5, r * 0.5]
            }
        }
    }

    /// Convert one decoder block; appends S16 stereo frames to `out`.
    pub fn push(&mut self, s: &[i32], out: &mut Vec<i16>) {
        let frames = s.len() / self.in_ch;
        let exact = self.in_rate == self.out_rate && self.bits16 && self.volume >= 100 && self.in_ch == 2;
        if exact {
            out.extend(s.iter().map(|v| (*v >> 16) as i16));
            return;
        }
        let gain = if self.volume >= 100 { 1.0 } else { let db = -50.0 * (1.0 - self.volume as f32 / 100.0); if self.volume == 0 { 0.0 } else { 10f32.powf(db / 20.0) } };
        if self.in_rate == self.out_rate {
            for f in 0..frames {
                let st = self.to_stereo(s, f);
                for c in 0..2 {
                    let d = self.dither();
                    out.push(((st[c] * gain * 32768.0) + d).round().clamp(-32768.0, 32767.0) as i16);
                }
            }
            return;
        }
        for f in 0..frames {
            let st = self.to_stereo(s, f);
            self.hist.push(st);
            // produce every output sample whose filter window now has its newest input
            while self.pos + (2 * TAPS) as f64 <= self.hist.len() as f64 {
                let base = self.pos.floor();
                let frac = self.pos - base;
                let p = frac * PHASES as f64;
                let pi = p.floor() as usize;
                let pf = (p - pi as f64) as f32;
                let i0 = base as usize; // hist[i0 .. i0+2*TAPS]
                if i0 + 2 * TAPS > self.hist.len() {
                    break;
                }
                let r0 = &self.table[pi * 2 * TAPS..(pi + 1) * 2 * TAPS];
                let r1 = &self.table[(pi + 1) * 2 * TAPS..(pi + 2) * 2 * TAPS];
                let (mut l, mut r) = (0f32, 0f32);
                for k in 0..2 * TAPS {
                    let w = r0[k] + (r1[k] - r0[k]) * pf;
                    let h = self.hist[i0 + k];
                    l += h[0] * w;
                    r += h[1] * w;
                }
                for v in [l, r] {
                    let d = self.dither();
                    out.push(((v * gain * 32768.0) + d).round().clamp(-32768.0, 32767.0) as i16);
                }
                self.pos += self.step;
            }
            // drop history the filter no longer needs
            let keep_from = self.pos.floor() as usize;
            if keep_from > 4096 {
                self.hist.drain(..keep_from);
                self.pos -= keep_from as f64;
            }
        }
    }
}

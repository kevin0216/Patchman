//! Decoding: any container/codec Symphonia knows (MP4/AAC, FLAC, MP3, WAV, Ogg/Vorbis, ALAC),
//! from a byte source, into interleaved signed 32-bit samples (24 significant bits kept from
//! 24-bit sources, 16-bit sources left-justified) with the stream's own rate and channels.

use symphonia::core::audio::{AudioBufferRef, Signal};
use symphonia::core::codecs::{Decoder, DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymErr;
use symphonia::core::formats::{FormatOptions, FormatReader, SeekMode, SeekTo};
use symphonia::core::io::{MediaSource, MediaSourceStream, MediaSourceStreamOptions};
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;
use symphonia::core::units::Time;

pub struct Track {
    reader: Box<dyn FormatReader>,
    decoder: Box<dyn Decoder>,
    id: u32,
    pub rate: u32,
    pub channels: u16,
    /// the source's own bit depth when the container says (16, 24, 32); 16 for lossy codecs
    pub bits: u32,
    pub seconds: f64,
    pub codec: String,
    pub title: String,
    pub artist: String,
    pub album: String,
}

pub fn hint_from(mime: &str, url: &str) -> Hint {
    let mut h = Hint::new();
    let m = mime.split(';').next().unwrap_or("").trim().to_ascii_lowercase();
    if !m.is_empty() {
        h.mime_type(&m);
    }
    let path = url.split(['?', '#']).next().unwrap_or("");
    if let Some(ext) = path.rsplit('.').next() {
        if ext.len() <= 4 && !ext.contains('/') {
            h.with_extension(&ext.to_ascii_lowercase());
        }
    }
    match m.as_str() {
        "audio/mp4" | "audio/m4a" | "audio/x-m4a" | "audio/aac" | "audio/mp4a-latm" => { h.with_extension("m4a"); }
        "audio/flac" | "audio/x-flac" => { h.with_extension("flac"); }
        "audio/mpeg" | "audio/mp3" => { h.with_extension("mp3"); }
        "audio/wav" | "audio/x-wav" | "audio/wave" => { h.with_extension("wav"); }
        "audio/ogg" | "application/ogg" => { h.with_extension("ogg"); }
        _ => {}
    }
    h
}

/// r42: a byte source that says it cannot seek while `probing` is set (it can: the flag is only
/// what Symphonia's probe sees). Symphonia's MP4 reader walks every top-level atom of a seekable
/// file before it plays: YouTube's audio is fragmented MP4 (a moof + mdat pair every few seconds),
/// so opening a song fetched a 256 KiB range for each fragment's header, nearly the whole song,
/// before the first sound (and again from the start to play it). Probed as a stream it stops at
/// the first fragment and plays from there; seeking still works afterwards (fragments are read on
/// as a seek needs them). Shared, so a file that needs the seekable probe (an MP4 with its index
/// at the end, from a DLNA server) can be probed again.
struct Gate {
    inner: std::sync::Arc<std::sync::Mutex<Box<dyn MediaSource>>>,
    probing: std::sync::Arc<std::sync::atomic::AtomicBool>,
}

impl std::io::Read for Gate {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        self.inner.lock().unwrap().read(buf)
    }
}

impl std::io::Seek for Gate {
    fn seek(&mut self, to: std::io::SeekFrom) -> std::io::Result<u64> {
        self.inner.lock().unwrap().seek(to)
    }
}

impl MediaSource for Gate {
    fn is_seekable(&self) -> bool {
        !self.probing.load(std::sync::atomic::Ordering::SeqCst) && self.inner.lock().unwrap().is_seekable()
    }
    fn byte_len(&self) -> Option<u64> {
        self.inner.lock().unwrap().byte_len()
    }
}

/// Symphonia's answer for a file whose sound is in a codec it does not decode
pub const NO_AUDIO: &str = "no audio track";

/// r45 (owner: "DLNA from BubbleUPnP is failing": an M4A of Dolby Digital Plus, which Symphonia
/// reports as "no audio track"): the message for an MP4 whose sound this player cannot decode,
/// named from its sample entry (`stsd`) among the file's first bytes; None when it is none of these
/// (the file's index after its sound, or a codec not named here: Symphonia's message stays).
pub fn mp4_cannot_play(head: &[u8]) -> Option<String> {
    let mut from = 0;
    while let Some(i) = head[from..].windows(4).position(|w| w == b"stsd").map(|i| i + from) {
        from = i + 4;
        // [size]["stsd"][version, flags][entries][entry size][entry type]
        let (Some(size), Some(n), Some(esize), Some(etype)) = (head.get(i.wrapping_sub(4)..i), head.get(i + 8..i + 12), head.get(i + 12..i + 16), head.get(i + 16..i + 20)) else { continue };
        let be = |b: &[u8]| u32::from_be_bytes([b[0], b[1], b[2], b[3]]);
        if i < 4 || be(size) < 24 || be(n) == 0 || be(esize) < 8 {
            continue;
        }
        let name = match etype {
            b"ec-3" => "Dolby Digital Plus (E-AC-3)",
            b"ac-3" => "Dolby Digital (AC-3)",
            b"ac-4" => "Dolby AC-4",
            b"dtsc" | b"dtsh" | b"dtsl" | b"dtse" | b"dtsx" => "DTS",
            b"mha1" | b"mha2" | b"mhm1" | b"mhm2" => "MPEG-H 3D Audio",
            b"samr" => "AMR-NB",
            b"sawb" => "AMR-WB",
            b"enca" => return Some("Can't play DRM-protected audio".into()),
            _ => continue,
        };
        return Some(format!("Can't play {name} audio"));
    }
    None
}

/// Symphonia's "no audio track" for an MP4 named by its codec (mp4_cannot_play), the file's first
/// megabyte read again from its start; any other error as it was.
fn named(inner: &std::sync::Arc<std::sync::Mutex<Box<dyn MediaSource>>>, e: String) -> String {
    if e != NO_AUDIO {
        return e;
    }
    use std::io::{Read, Seek};
    let mut src = inner.lock().unwrap();
    if !src.is_seekable() || src.seek(std::io::SeekFrom::Start(0)).is_err() {
        return e;
    }
    let mut head = Vec::new();
    let _ = (&mut *src).take(1 << 20).read_to_end(&mut head);
    mp4_cannot_play(&head).unwrap_or(e)
}

#[cfg(test)]
mod cannot_play_tests {
    use super::*;

    fn stsd(entry: &[u8; 4]) -> Vec<u8> {
        let mut v = b"\0\0\0\x30trakstuff".to_vec();
        v.extend_from_slice(&[0, 0, 0, 67]);
        v.extend_from_slice(b"stsd");
        v.extend_from_slice(&[0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 51]);
        v.extend_from_slice(entry);
        v.extend_from_slice(&[0; 43]);
        v
    }

    /// r45: the codecs named (AAC, ALAC and the rest decode: no message); an index not among the
    /// first bytes, or a stray "stsd" in the sound, says nothing
    #[test]
    fn mp4_codecs_it_cannot_decode_are_named() {
        assert_eq!(mp4_cannot_play(&stsd(b"ec-3")).unwrap(), "Can't play Dolby Digital Plus (E-AC-3) audio");
        assert_eq!(mp4_cannot_play(&stsd(b"ac-3")).unwrap(), "Can't play Dolby Digital (AC-3) audio");
        assert_eq!(mp4_cannot_play(&stsd(b"dtsx")).unwrap(), "Can't play DTS audio");
        assert_eq!(mp4_cannot_play(&stsd(b"enca")).unwrap(), "Can't play DRM-protected audio");
        assert_eq!(mp4_cannot_play(&stsd(b"mp4a")), None);
        assert_eq!(mp4_cannot_play(&stsd(b"alac")), None);
        assert_eq!(mp4_cannot_play(b"..random stsd ec-3 bytes.."), None);
        assert_eq!(mp4_cannot_play(b"stsd"), None);
        assert_eq!(mp4_cannot_play(&stsd(b"ec-3")[..30]), None);
    }
}

/// whether `hint` names MP4 audio (the format whose probe walks the whole file)
fn is_mp4(hint_mime: &str) -> bool {
    let m = hint_mime.to_ascii_lowercase();
    m.contains("mp4") || m.contains("m4a") || m.contains("aac")
}

impl Track {
    /// r42: MP4 audio (YouTube's) probed as a stream, so it plays once its first range is in (Gate);
    /// anything else, or an MP4 that cannot be probed so, as before
    pub fn open_streaming(src: Box<dyn MediaSource>, hint: Hint, mime: &str) -> Result<Track, String> {
        if !is_mp4(mime) {
            return Track::open(src, hint);
        }
        let inner = std::sync::Arc::new(std::sync::Mutex::new(src));
        let probing = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true));
        let gate = Gate { inner: inner.clone(), probing: probing.clone() };
        let first = Track::open(Box::new(gate), hint.clone());
        probing.store(false, std::sync::atomic::Ordering::SeqCst);
        match first {
            Ok(t) => Ok(t),
            Err(e) => {
                // (an MP4 with its index after the sound: the whole-file probe, from the start)
                let seekable = inner.lock().unwrap().is_seekable();
                if !seekable || inner.lock().unwrap().seek(std::io::SeekFrom::Start(0)).is_err() {
                    return Err(named(&inner, e));
                }
                Track::open(Box::new(Gate { inner: inner.clone(), probing }), hint).map_err(|e| named(&inner, e))
            }
        }
    }

    pub fn open(src: Box<dyn MediaSource>, hint: Hint) -> Result<Track, String> {
        let mss = MediaSourceStream::new(src, MediaSourceStreamOptions { buffer_len: 64 * 1024 });
        let probed = symphonia::default::get_probe()
            .format(&hint, mss, &FormatOptions { enable_gapless: true, ..Default::default() }, &MetadataOptions::default())
            .map_err(|e| format!("format: {e}"))?;
        let mut reader = probed.format;
        let track = reader
            .tracks()
            .iter()
            .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)
            .ok_or(NO_AUDIO)?
            .clone();
        let p = &track.codec_params;
        let rate = p.sample_rate.ok_or("no sample rate")?;
        let channels = p.channels.map(|c| c.count() as u16).unwrap_or(2);
        let bits = p.bits_per_sample.or(p.bits_per_coded_sample).unwrap_or(16);
        let seconds = match (p.n_frames, p.time_base) {
            (Some(n), Some(tb)) => {
                let t = tb.calc_time(n);
                t.seconds as f64 + t.frac
            }
            (Some(n), None) => n as f64 / rate as f64,
            _ => 0.0,
        };
        let decoder = symphonia::default::get_codecs()
            .make(p, &DecoderOptions::default())
            .map_err(|e| format!("codec: {e}"))?;
        let codec = symphonia::default::get_codecs()
            .get_codec(p.codec)
            .map(|d| d.short_name.to_string())
            .unwrap_or_default();
        let (mut title, mut artist, mut album) = (String::new(), String::new(), String::new());
        if let Some(rev) = reader.metadata().current() {
            for tag in rev.tags() {
                use symphonia::core::meta::StandardTagKey as K;
                match tag.std_key {
                    Some(K::TrackTitle) => title = tag.value.to_string(),
                    Some(K::Artist) => artist = tag.value.to_string(),
                    Some(K::Album) => album = tag.value.to_string(),
                    _ => {}
                }
            }
        }
        Ok(Track { reader, decoder, id: track.id, rate, channels, bits, seconds, codec, title, artist, album })
    }

    /// The next block of interleaved samples (i32, full scale = i32::MAX), None at the end.
    pub fn next(&mut self, out: &mut Vec<i32>) -> Result<Option<()>, String> {
        loop {
            let packet = match self.reader.next_packet() {
                Ok(p) => p,
                Err(SymErr::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
                Err(SymErr::ResetRequired) => {
                    self.decoder.reset();
                    continue;
                }
                Err(e) => return Err(format!("read: {e}")),
            };
            if packet.track_id() != self.id {
                continue;
            }
            match self.decoder.decode(&packet) {
                Ok(buf) => {
                    out.clear();
                    interleave(&buf, out);
                    return Ok(Some(()));
                }
                Err(SymErr::DecodeError(_)) => continue, // a damaged frame: skip it
                Err(SymErr::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
                Err(e) => return Err(format!("decode: {e}")),
            }
        }
    }

    /// Seek to `secs`; returns where it landed.
    pub fn seek(&mut self, secs: f64) -> Result<f64, String> {
        let to = SeekTo::Time { time: Time::from(secs.max(0.0)), track_id: Some(self.id) };
        let r = self.reader.seek(SeekMode::Coarse, to).map_err(|e| format!("seek: {e}"))?;
        self.decoder.reset();
        let tb = self.reader.tracks().iter().find(|t| t.id == self.id).and_then(|t| t.codec_params.time_base);
        Ok(match tb {
            Some(tb) => {
                let t = tb.calc_time(r.actual_ts);
                t.seconds as f64 + t.frac
            }
            None => secs,
        })
    }
}

fn interleave(buf: &AudioBufferRef, out: &mut Vec<i32>) {
    macro_rules! go {
        ($b:expr, $conv:expr) => {{
            let b = $b;
            let ch = b.spec().channels.count();
            let n = b.frames();
            out.reserve(n * ch);
            for f in 0..n {
                for c in 0..ch {
                    out.push($conv(b.chan(c)[f]));
                }
            }
        }};
    }
    match buf {
        AudioBufferRef::S16(b) => go!(b, |s: i16| (s as i32) << 16),
        AudioBufferRef::S24(b) => go!(b, |s: symphonia::core::sample::i24| s.inner() << 8),
        AudioBufferRef::S32(b) => go!(b, |s: i32| s),
        AudioBufferRef::U8(b) => go!(b, |s: u8| ((s as i32) - 128) << 24),
        AudioBufferRef::S8(b) => go!(b, |s: i8| (s as i32) << 24),
        AudioBufferRef::U16(b) => go!(b, |s: u16| ((s as i32) - 32768) << 16),
        AudioBufferRef::U24(b) => go!(b, |s: symphonia::core::sample::u24| ((s.inner() as i32) - (1 << 23)) << 8),
        AudioBufferRef::U32(b) => go!(b, |s: u32| (s as i64 - (1i64 << 31)) as i32),
        AudioBufferRef::F32(b) => go!(b, |s: f32| (s.clamp(-1.0, 1.0) * 2147483647.0) as i32),
        AudioBufferRef::F64(b) => go!(b, |s: f64| (s.clamp(-1.0, 1.0) * 2147483647.0) as i32),
    }
}

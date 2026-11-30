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

impl Track {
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
            .ok_or("no audio track")?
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

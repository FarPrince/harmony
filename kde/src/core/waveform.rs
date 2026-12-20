//! A track's loudness over time, for the Seamless theme's seek bar: decoded once on the worker pool, reduced to a
//! fixed number of bars and kept as a string the interface can read without a round trip.

use std::fs::File;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::DecoderOptions;
use symphonia::core::errors::Error;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// How many bars a waveform has. Enough for a wide window; the interface thins them out on a narrow one.
pub const BARS: usize = 240;

/// How loud each slice of the track is, [BARS] of them, as two hex digits each (00 among the quietest passages, ff
/// among the loudest). Loudness is the RMS, stretched between the track's own quiet and loud parts, so a heavily
/// compressed master still shows its verses and choruses. None when the file cannot be decoded.
pub fn waveform(path: &str) -> Option<String> {
    let levels = levels(path)?;
    Some(encode(&stretch(&reduce(&levels, BARS))))
}

/// The RMS of every 25 ms of the track, over all channels.
fn levels(path: &str) -> Option<Vec<f32>> {
    let file = File::open(path).ok()?;
    let stream = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = std::path::Path::new(path).extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(&hint, stream, &FormatOptions::default(), &MetadataOptions::default())
        .ok()?;
    let mut format = probed.format;
    let track = format.default_track()?;
    let id = track.id;
    let rate = track.codec_params.sample_rate? as usize;
    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .ok()?;
    let slice = (rate / 40).max(1); // frames per slice
    let mut out = Vec::new();
    let (mut sum, mut frames) = (0f64, 0usize);
    let mut buf: Option<SampleBuffer<f32>> = None;
    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(Error::IoError(_)) | Err(Error::ResetRequired) => break,
            Err(_) => return None,
        };
        if packet.track_id() != id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(d) => d,
            Err(Error::DecodeError(_)) => continue, // one bad packet is a blip, not the end of the song
            Err(_) => break,
        };
        let spec = *decoded.spec();
        let channels = spec.channels.count().max(1);
        let b = buf.get_or_insert_with(|| SampleBuffer::new(decoded.capacity() as u64, spec));
        if b.capacity() < decoded.capacity() * channels {
            *b = SampleBuffer::new(decoded.capacity() as u64, spec);
        }
        b.copy_interleaved_ref(decoded);
        for frame in b.samples().chunks(channels) {
            let loudest = frame.iter().fold(0f32, |m, s| m.max(s.abs()));
            sum += (loudest as f64) * (loudest as f64);
            frames += 1;
            if frames == slice {
                out.push((sum / frames as f64).sqrt() as f32);
                sum = 0.0;
                frames = 0;
            }
        }
    }
    if frames > 0 {
        out.push((sum / frames as f64).sqrt() as f32);
    }
    (!out.is_empty()).then_some(out)
}

/// The levels cut into `bars` equal parts, each the average of its slices.
fn reduce(levels: &[f32], bars: usize) -> Vec<f32> {
    let n = levels.len();
    (0..bars)
        .map(|i| {
            let a = (i * n / bars).min(n - 1);
            let b = ((i + 1) * n / bars).max(a + 1).min(n);
            levels[a..b].iter().sum::<f32>() / (b - a) as f32
        })
        .collect()
}

/// Scales the bars so the quietest passages sit near 0 and the loudest near 1: a loud master keeps its bars within a
/// few dB of each other, which unstretched would be one flat row. The 5th and 98th percentiles, not the extremes, so
/// one click or one silent gap does not decide the scale.
fn stretch(bars: &[f32]) -> Vec<f32> {
    let mut sorted = bars.to_vec();
    sorted.sort_by(|a, b| a.total_cmp(b));
    let at = |p: f32| sorted[((sorted.len() - 1) as f32 * p).round() as usize];
    let (lo, hi) = (at(0.05), at(0.98));
    if hi - lo < 1e-6 {
        return vec![0.5; bars.len()];
    }
    bars.iter().map(|v| ((v - lo) / (hi - lo)).clamp(0.0, 1.0)).collect()
}

fn encode(bars: &[f32]) -> String {
    bars.iter().map(|v| format!("{:02x}", (v * 255.0).round() as u8)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reduces_to_the_average_of_each_part() {
        let r = reduce(&[0.1, 0.3, 0.4, 0.2, 0.0, 0.2], 3);
        assert_eq!(r.len(), 3);
        assert!((r[0] - 0.2).abs() < 1e-6 && (r[1] - 0.3).abs() < 1e-6 && (r[2] - 0.1).abs() < 1e-6);
    }

    #[test]
    fn fewer_levels_than_bars_still_fills_every_bar() {
        let r = reduce(&[0.5, 1.0], 6);
        assert_eq!(r.len(), 6);
        assert!(r.iter().all(|v| *v > 0.0));
    }

    #[test]
    fn stretch_spreads_a_narrow_range_over_the_whole_scale() {
        let bars: Vec<f32> = (0..100).map(|i| 0.80 + i as f32 * 0.001).collect(); // a loud, squashed master
        let s = stretch(&bars);
        assert!(s[0] < 0.01 && s[99] > 0.99);
        assert!((s[50] - 0.5).abs() < 0.1);
    }

    #[test]
    fn a_flat_track_stays_in_the_middle() {
        assert_eq!(stretch(&[0.3; 10]), vec![0.5; 10]);
    }

    #[test]
    fn encodes_two_hex_digits_a_bar() {
        assert_eq!(encode(&[0.0, 1.0, 0.5]), "00ff80");
    }

    #[test]
    fn decodes_a_wav_file() {
        // one second of 8 kHz mono, silent for the first half and a full-scale square wave for the second
        let mut data = Vec::new();
        for i in 0..8000i16 {
            let s: i16 = if i < 4000 { 0 } else if i % 2 == 0 { 32000 } else { -32000 };
            data.extend_from_slice(&s.to_le_bytes());
        }
        let mut wav = Vec::new();
        wav.extend_from_slice(b"RIFF");
        wav.extend_from_slice(&(36 + data.len() as u32).to_le_bytes());
        wav.extend_from_slice(b"WAVEfmt ");
        wav.extend_from_slice(&16u32.to_le_bytes());
        wav.extend_from_slice(&1u16.to_le_bytes()); // PCM
        wav.extend_from_slice(&1u16.to_le_bytes()); // mono
        wav.extend_from_slice(&8000u32.to_le_bytes());
        wav.extend_from_slice(&16000u32.to_le_bytes());
        wav.extend_from_slice(&2u16.to_le_bytes());
        wav.extend_from_slice(&16u16.to_le_bytes());
        wav.extend_from_slice(b"data");
        wav.extend_from_slice(&(data.len() as u32).to_le_bytes());
        wav.extend_from_slice(&data);
        let path = std::env::temp_dir().join("harmony-waveform-test.wav");
        std::fs::write(&path, wav).unwrap();
        let w = waveform(path.to_str().unwrap()).unwrap();
        assert_eq!(w.len(), BARS * 2);
        assert_eq!(&w[..2], "00");
        assert_eq!(&w[w.len() - 2..], "ff");
    }
}

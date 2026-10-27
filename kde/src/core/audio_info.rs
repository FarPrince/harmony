//! The Audio info window's signal path: library → track → decoder → resampling → DSP → volume → output → device,
//! from the player's settings, mpv's live properties and the system's default output device (PipeWire/PulseAudio).

use crate::core::player::ReplayGain;
use regex::Regex;
use serde_json::{json, Value};
use std::collections::HashMap;

/// The system's default output device, from `pactl`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct OutputDevice {
    pub name: String,
    pub description: String,
    /// e.g. "s32le 2ch 48000Hz"
    pub sample_spec: Option<String>,
    pub port: Option<String>,
    pub bus: Option<String>,
    pub latency_ms: Option<f64>,
    pub codec: Option<String>,
    pub profile: Option<String>,
}

fn cap(re: &str, s: &str) -> Option<String> {
    Regex::new(re).ok()?.captures(s)?.get(1).map(|m| m.as_str().trim().to_string())
}

impl OutputDevice {
    pub fn bluetooth(&self) -> bool {
        self.name.starts_with("bluez") || self.bus.as_deref().is_some_and(|b| b.eq_ignore_ascii_case("bluetooth"))
    }
    pub fn rate(&self) -> Option<i64> {
        cap(r"(\d+)Hz", self.sample_spec.as_deref()?)?.parse().ok()
    }
    pub fn bits(&self) -> Option<String> {
        let f = cap(r"^([a-z]+\d*)", self.sample_spec.as_deref()?)?;
        bit_depth(&f.replace("le", "").replace("be", ""))
    }
    pub fn channels(&self) -> Option<String> {
        let c: i64 = cap(r"(\d+)ch", self.sample_spec.as_deref()?)?.parse().ok()?;
        Some(match c {
            1 => "Mono".into(),
            2 => "Stereo".into(),
            _ => format!("{c} channels"),
        })
    }
}

/// Typical bit rate of a Bluetooth codec (what the codec runs at, not measured).
pub fn bluetooth_codec_info(codec: Option<&str>) -> Option<String> {
    let c = codec.filter(|c| !c.is_empty())?.to_lowercase();
    let nominal = match c.as_str() {
        "sbc" => Some("328 kb/s"),
        "sbc_xq" => Some("551 kb/s"),
        "aac" => Some("256 kb/s"),
        "ldac" => Some("up to 990 kb/s"),
        "aptx" | "aptx_ll" => Some("352 kb/s"),
        "aptx_hd" => Some("576 kb/s"),
        "lc3" => Some("up to 345 kb/s"),
        "lc3plus_hr" => Some("up to 1 Mb/s"),
        "faststream" => Some("212 kb/s"),
        "opus_05" | "opus_g" => Some("up to 512 kb/s"),
        _ => None,
    };
    let plain = c.replace('_', " ");
    let name = plain
        .replacen("aptx hd", "aptX HD", 1)
        .replacen("aptx", "aptX", 1)
        .replacen("sbc xq", "SBC-XQ", 1);
    let shown = if name == plain { plain.to_uppercase() } else { name };
    Some(match nominal {
        Some(n) => format!("{shown} • {n}"),
        None => shown,
    })
}

/// The default sink's block from `pactl list sinks`, plus `pactl list cards` for a Bluetooth codec the sink doesn't carry.
pub fn parse_output_device(sinks: &str, default_name: &str, cards: &str) -> Option<OutputDevice> {
    let named = Regex::new(&format!(r"(?m)Name: {}\s*$", regex::escape(default_name))).ok()?;
    let b = sinks.split("\nSink #").find(|b| named.is_match(b))?;
    let f = |re: &str| cap(&format!("(?m){re}"), b);
    let prop = |k: &str| f(&format!(r#"{} = "(.*)""#, regex::escape(k)));
    let mut codec = prop("api.bluez5.codec").or_else(|| prop("bluez5.codec"));
    let mut profile = prop("api.bluez5.profile");
    if codec.is_none() && default_name.starts_with("bluez") && !cards.is_empty() {
        if let Some(mac) = cap(r"((?:[0-9A-Fa-f]{2}[_:]){5}[0-9A-Fa-f]{2})", default_name) {
            let mac = mac.replace(':', "_");
            for c in cards.split("\nCard #").filter(|c| c.replace(':', "_").contains(&mac)) {
                codec = cap(r#"api\.bluez5\.codec = "(.*)""#, c);
                profile = profile.or_else(|| cap(r"Active Profile: (.+)", c));
            }
        }
    }
    Some(OutputDevice {
        name: default_name.to_string(),
        description: f(r"Description: (.+)").unwrap_or_else(|| default_name.to_string()),
        sample_spec: f(r"Sample Specification: (.+)"),
        port: f(r"Active Port: (.+)"),
        bus: prop("device.bus"),
        latency_ms: f(r"Latency: [\d.]+ usec, configured ([\d.]+) usec").map(|l| l.parse::<f64>().unwrap_or(0.0) / 1000.0),
        codec,
        profile,
    })
}

/// Asks PipeWire/PulseAudio for the default output device (blocking: call it off the UI thread).
pub fn default_output_device() -> Option<OutputDevice> {
    let run = |args: &[&str]| -> String {
        std::process::Command::new("timeout")
            .arg("2")
            .arg("pactl")
            .args(args)
            .output()
            .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
            .unwrap_or_default()
    };
    let name = cap(r"Default Sink: (.+)", &run(&["info"]))?;
    let sinks = run(&["list", "sinks"]);
    let cards = if name.starts_with("bluez") { run(&["list", "cards"]) } else { String::new() };
    parse_output_device(&sinks, &name, &cards)
}

/// "s16" → "16 bit", "floatp" → "32 bit float".
pub fn bit_depth(fmt: &str) -> Option<String> {
    let f = fmt.to_lowercase();
    if f.starts_with("float") {
        return Some("32 bit float".into());
    }
    if f.starts_with("double") {
        return Some("64 bit float".into());
    }
    cap(r"^[su](\d+)", &f).map(|b| format!("{b} bit"))
}

fn khz(hz: i64) -> String {
    if hz % 1000 == 0 {
        format!("{} kHz", hz / 1000)
    } else {
        format!("{:.1} kHz", hz as f64 / 1000.0)
    }
}

/// What the window shows about the player and the playing track.
pub struct Facts {
    pub tracks: usize,
    /// The playing track's format ("FLAC"), bit rate (bits/s) and tagged sample rate; None without a track.
    pub track: Option<(String, Option<i64>, Option<i64>)>,
    pub speed: f64,
    pub pitch: f64,
    pub replay_gain: ReplayGain,
    pub preamp: f64,
    /// Crossfade seconds when on.
    pub crossfade: Option<i64>,
    pub volume: f64,
    pub muted: bool,
    pub boost: i64,
    pub exclusive: bool,
}

/// `{stages: [{icon, title, lines: [[caption or null, text]]}], quality, dsp}`; icons are names in Icons.qml.
pub fn audio_info(f: &Facts, d: &HashMap<String, String>, device: Option<&OutputDevice>) -> Value {
    let v = |k: &str| d.get(k).map(String::as_str).unwrap_or("");
    let in_rate: Option<i64> = v("audio-params/samplerate").parse().ok();
    let out_rate: Option<i64> = v("audio-out-params/samplerate").parse().ok();
    let (in_bits, out_bits) = (bit_depth(v("audio-params/format")), bit_depth(v("audio-out-params/format")));
    let line = |c: Option<&str>, t: String| json!([c, t]);
    let stage = |icon: &str, title: &str, lines: Vec<Value>| json!({ "icon": icon, "title": title, "lines": lines });
    let n = f.tracks;
    let mut stages = vec![stage(
        "libraryMusic",
        "Library",
        vec![line(None, format!("All songs — {n} {}", if n == 1 { "track" } else { "tracks" }))],
    )];
    if let Some((format, bitrate, tagged_rate)) = &f.track {
        let mut parts = vec![];
        if !format.is_empty() {
            parts.push(format.clone());
        }
        if !v("audio-params/hr-channels").is_empty() {
            parts.push(v("audio-params/hr-channels").to_string());
        }
        if let Some(b) = bitrate {
            parts.push(format!("{} kb/s", (*b as f64 / 1000.0).round()));
        }
        let mut lines = vec![line(None, parts.join(" • "))];
        if let Some(r) = in_rate.or(*tagged_rate) {
            lines.push(line(None, khz(r)));
        }
        if let Some(b) = &in_bits {
            lines.push(line(None, b.clone()));
        }
        stages.push(stage("audioFile", "Track", lines));

        let codec = match (v("audio-codec"), v("audio-codec-name")) {
            ("", "") => "—".to_string(),
            ("", name) => name.to_uppercase(),
            (c, _) => c.to_string(),
        };
        let mut lines = vec![line(None, codec)];
        if !v("current-demuxer").is_empty() {
            lines.push(line(Some("Container"), v("current-demuxer").to_string()));
        }
        stages.push(stage("memory", "Decoder", lines));

        let mut lines = vec![];
        if let (Some(i), Some(o)) = (in_rate, out_rate) {
            if i != o {
                lines.push(line(None, format!("{}  →  {}", khz(i), khz(o))));
            }
            if in_bits != out_bits {
                let show = |b: &Option<String>, raw: &str| b.clone().unwrap_or_else(|| raw.to_string());
                lines.push(line(
                    None,
                    format!(
                        "{}  →  {}",
                        show(&in_bits, v("audio-params/format")),
                        show(&out_bits, v("audio-out-params/format"))
                    ),
                ));
            }
        }
        if lines.is_empty() {
            lines.push(line(None, "None — bit-perfect path".into()));
        }
        stages.push(stage("swapVert", "Resampling", lines));
    }

    let mut dsp = vec![];
    if f.speed != 1.0 {
        dsp.push(line(Some("Speed"), format!("{:.2}×", f.speed)));
    }
    if f.pitch != 1.0 {
        dsp.push(line(Some("Pitch"), format!("{:.2}×", f.pitch)));
    }
    let rg = match f.replay_gain {
        ReplayGain::Off => None,
        ReplayGain::Track => Some("Track"),
        ReplayGain::Album => Some("Album"),
    };
    if let Some(mode) = rg {
        dsp.push(line(Some("ReplayGain"), format!("{mode}, Pre-amp gain {:.1} dB", f.preamp)));
    }
    dsp.push(line(Some("Crossfade"), f.crossfade.map_or("Off".into(), |s| format!("{s} s"))));
    stages.push(stage("equalizer", "DSP", dsp));

    let mut lines = vec![line(
        None,
        if f.muted { "Muted".into() } else { format!("{}%", (f.volume * 100.0).round()) },
    )];
    if f.boost != 100 {
        lines.push(line(Some("Volume boost"), format!("{}%", f.boost)));
    }
    stages.push(stage("volumeUp", "Volume", lines));

    let mut lines = vec![line(None, if v("current-ao").is_empty() { "—".into() } else { v("current-ao").into() })];
    if let Some(o) = out_rate {
        lines.push(line(None, khz(o)));
    }
    if let Some(b) = &out_bits {
        lines.push(line(None, b.clone()));
    }
    lines.push(line(Some("Exclusive audio"), if f.exclusive { "On" } else { "Off" }.into()));
    stages.push(stage("output", "Output", lines));

    let mut lines = vec![line(None, device.map_or("System default".into(), |d| d.description.clone()))];
    if let Some(dev) = device {
        if dev.bluetooth() {
            let mut bt = vec!["Bluetooth".to_string()];
            bt.extend(bluetooth_codec_info(dev.codec.as_deref()));
            lines.push(line(Some("Bluetooth"), bt.join(" • ")));
            if let Some(p) = &dev.profile {
                lines.push(line(Some("Profile"), p.clone()));
            }
        }
        let spec: Vec<String> = [dev.rate().map(khz), dev.bits(), dev.channels()].into_iter().flatten().collect();
        if !spec.is_empty() {
            lines.push(line(None, spec.join(" • ")));
        }
        if let Some(p) = &dev.port {
            lines.push(line(Some("Port"), p.clone()));
        }
        if let Some(l) = dev.latency_ms {
            lines.push(line(Some("Latency"), format!("{} ms", l.round())));
        }
    }
    stages.push(stage(
        if device.is_some_and(OutputDevice::bluetooth) { "bluetoothAudio" } else { "speaker" },
        "Output device",
        lines,
    ));

    // Lossless / lossy and Hi-Res from the file and the decoded sample rate
    const LOSSLESS: &[&str] = &["FLAC", "ALAC", "WAV", "AIFF", "APE", "WV", "AIF"];
    let quality = match &f.track {
        None => "—",
        Some((format, _, tagged_rate)) => {
            let lossless = LOSSLESS.contains(&format.as_str());
            let rate = in_rate.or(*tagged_rate).unwrap_or(0);
            let deep = in_bits.as_deref().is_some_and(|b| b.starts_with("24"));
            if lossless && (rate > 48000 || deep) {
                "Hi-Res"
            } else if lossless {
                "Lossless"
            } else {
                "Lossy"
            }
        }
    };
    let active = [f.speed != 1.0, f.pitch != 1.0, f.boost != 100, rg.is_some(), f.crossfade.is_some()]
        .iter()
        .filter(|on| **on)
        .count();
    json!({ "stages": stages, "quality": quality, "dsp": active.to_string() })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SINKS: &str = "Sink #65
\tState: RUNNING
\tName: alsa_output.pci-0000_c1_00.6.analog-stereo
\tDescription: Ryzen HD Audio Controller Analog Stereo
\tSample Specification: s32le 2ch 48000Hz
\tLatency: 12345 usec, configured 40000 usec
\tProperties:
\t\tdevice.bus = \"pci\"
\t\tdevice.form_factor = \"internal\"
\tActive Port: analog-output-speaker

Sink #70
\tState: RUNNING
\tName: bluez_output.80_75_BF_B2_FE_88.1
\tDescription: WH-1000XM4
\tSample Specification: s16le 2ch 44100Hz
\tLatency: 0 usec, configured 120000 usec
\tProperties:
\t\tdevice.bus = \"bluetooth\"
\t\tapi.bluez5.codec = \"ldac\"
\t\tapi.bluez5.profile = \"a2dp-sink\"
";

    #[test]
    fn parses_the_default_sink() {
        let d = parse_output_device(SINKS, "alsa_output.pci-0000_c1_00.6.analog-stereo", "").unwrap();
        assert_eq!(d.description, "Ryzen HD Audio Controller Analog Stereo");
        assert_eq!((d.rate(), d.bits(), d.channels()), (Some(48000), Some("32 bit".into()), Some("Stereo".into())));
        assert_eq!(d.port.as_deref(), Some("analog-output-speaker"));
        assert_eq!(d.latency_ms, Some(40.0));
        assert!(!d.bluetooth());
    }

    #[test]
    fn bluetooth_sink_reports_the_codec() {
        let d = parse_output_device(SINKS, "bluez_output.80_75_BF_B2_FE_88.1", "").unwrap();
        assert!(d.bluetooth());
        assert_eq!(d.codec.as_deref(), Some("ldac"));
        assert_eq!(d.profile.as_deref(), Some("a2dp-sink"));
        assert_eq!(d.port, None);
        assert_eq!(d.rate(), Some(44100));
        assert_eq!(bluetooth_codec_info(d.codec.as_deref()).unwrap(), "LDAC • up to 990 kb/s");
        assert_eq!(bluetooth_codec_info(Some("aac")).unwrap(), "AAC • 256 kb/s");
        assert!(bluetooth_codec_info(Some("sbc_xq")).unwrap().contains("551"));
    }

    #[test]
    fn codec_from_the_card() {
        let sink = "Sink #70\n\tName: bluez_output.80_75_BF_B2_FE_88.1\n\tDescription: Buds\n\tSample Specification: s16le 2ch 48000Hz\n";
        let cards = "Card #12\n\tName: bluez_card.80_75_BF_B2_FE_88\n\tActive Profile: a2dp-sink\n\tProperties:\n\t\tapi.bluez5.codec = \"aptx_hd\"\n";
        let d = parse_output_device(sink, "bluez_output.80_75_BF_B2_FE_88.1", cards).unwrap();
        assert_eq!(d.codec.as_deref(), Some("aptx_hd"));
        assert_eq!(bluetooth_codec_info(d.codec.as_deref()).unwrap(), "aptX HD • 576 kb/s");
    }

    #[test]
    fn unknown_sink() {
        assert_eq!(parse_output_device(SINKS, "nope", ""), None);
    }

    #[test]
    fn depths_and_rates() {
        assert_eq!(bit_depth("s16").as_deref(), Some("16 bit"));
        assert_eq!(bit_depth("floatp").as_deref(), Some("32 bit float"));
        assert_eq!(bit_depth(""), None);
        assert_eq!((khz(48000), khz(44100)), ("48 kHz".to_string(), "44.1 kHz".to_string()));
    }

    fn facts(format: &str) -> Facts {
        Facts {
            tracks: 3,
            track: Some((format.into(), Some(900_000), Some(44100))),
            speed: 1.0,
            pitch: 1.0,
            replay_gain: ReplayGain::Off,
            preamp: 0.0,
            crossfade: None,
            volume: 0.5,
            muted: false,
            boost: 100,
            exclusive: false,
        }
    }

    fn mpv(pairs: &[(&str, &str)]) -> HashMap<String, String> {
        pairs.iter().map(|(k, v)| (k.to_string(), v.to_string())).collect()
    }

    #[test]
    fn signal_path() {
        let d = mpv(&[
            ("audio-params/samplerate", "96000"),
            ("audio-params/format", "s32"),
            ("audio-out-params/samplerate", "48000"),
            ("audio-out-params/format", "s32"),
            ("audio-codec", "FLAC (Free Lossless Audio Codec)"),
            ("current-demuxer", "flac"),
            ("current-ao", "pipewire"),
        ]);
        let v = audio_info(&facts("FLAC"), &d, None);
        let titles: Vec<&str> = v["stages"].as_array().unwrap().iter().map(|s| s["title"].as_str().unwrap()).collect();
        assert_eq!(titles, ["Library", "Track", "Decoder", "Resampling", "DSP", "Volume", "Output", "Output device"]);
        assert_eq!(v["stages"][0]["lines"][0][1], "All songs — 3 tracks");
        assert_eq!(v["stages"][1]["lines"][0][1], "FLAC • 900 kb/s");
        assert_eq!(v["stages"][3]["lines"][0][1], "96 kHz  →  48 kHz");
        assert_eq!(v["stages"][2]["lines"][1], json!(["Container", "flac"]));
        assert_eq!(v["stages"][7]["lines"][0][1], "System default");
        assert_eq!((v["quality"].as_str(), v["dsp"].as_str()), (Some("Hi-Res"), Some("0")));
    }

    #[test]
    fn bit_perfect_lossy_and_dsp() {
        let d = mpv(&[
            ("audio-params/samplerate", "44100"),
            ("audio-params/format", "floatp"),
            ("audio-out-params/samplerate", "44100"),
            ("audio-out-params/format", "floatp"),
        ]);
        let mut f = facts("MP3");
        f.speed = 1.25;
        f.crossfade = Some(6);
        f.replay_gain = ReplayGain::Album;
        f.preamp = -3.0;
        let v = audio_info(&f, &d, None);
        assert_eq!(v["stages"][3]["lines"][0][1], "None — bit-perfect path");
        let dsp = &v["stages"][4]["lines"];
        assert_eq!(dsp[0], json!(["Speed", "1.25×"]));
        assert_eq!(dsp[1], json!(["ReplayGain", "Album, Pre-amp gain -3.0 dB"]));
        assert_eq!(dsp[2], json!(["Crossfade", "6 s"]));
        assert_eq!((v["quality"].as_str(), v["dsp"].as_str()), (Some("Lossy"), Some("3")));
    }

    #[test]
    fn no_track_and_bluetooth_device() {
        let mut f = facts("");
        f.track = None;
        f.muted = true;
        let dev = parse_output_device(SINKS, "bluez_output.80_75_BF_B2_FE_88.1", "").unwrap();
        let v = audio_info(&f, &HashMap::new(), Some(&dev));
        let st = v["stages"].as_array().unwrap();
        assert_eq!(st.len(), 5);
        assert_eq!(st[2]["lines"][0][1], "Muted");
        let device = &st[4];
        assert_eq!(device["icon"], "bluetoothAudio");
        assert_eq!(device["lines"][1], json!(["Bluetooth", "Bluetooth • LDAC • up to 990 kb/s"]));
        assert_eq!(device["lines"][2], json!(["Profile", "a2dp-sink"]));
        assert_eq!(device["lines"][3][1], "44.1 kHz • 16 bit • Stereo");
        assert_eq!(device["lines"][4], json!(["Latency", "120 ms"]));
        assert_eq!(v["quality"], "—");
    }
}

// .lrc and Lyricsfile parsing: synced lines, plain text, and the "[ti:…]" header lyrics downloaders write. A
// Lyricsfile is the YAML format of LRCGET and LRCLIB (https://github.com/tranxuanthang/lrcget, LYRICSFILE_CONCEPT.md).
use regex::Regex;
use serde::Deserialize;
use std::io::Read;
use std::sync::LazyLock;

#[derive(Clone, Debug, Default)]
pub struct LrcTags {
    pub title: Option<String>,
    pub artist: Option<String>,
    /// Seconds.
    pub length: Option<f64>,
}

static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\[([a-zA-Z]+):(.*)\]$").unwrap());
static TIME: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)$").unwrap());

impl LrcTags {
    pub fn parse(text: &str) -> Option<LrcTags> {
        let mut tags = std::collections::HashMap::new();
        for raw in text.lines() {
            let line = raw.trim_start_matches('\u{feff}').trim();
            if line.is_empty() {
                continue;
            }
            let Some(m) = TAG.captures(line) else { break };
            let v = m[2].trim();
            if !v.is_empty() {
                tags.insert(m[1].to_lowercase(), v.to_string());
            }
        }
        let length = tags.get("length").and_then(|l| TIME.captures(l)).map(|t| {
            t.get(1)
                .map_or(0.0, |h| h.as_str().parse::<f64>().unwrap_or(0.0))
                * 3600.0
                + t[2].parse::<f64>().unwrap_or(0.0) * 60.0
                + t[3].parse::<f64>().unwrap_or(0.0)
        });
        if !tags.contains_key("ti") && !tags.contains_key("ar") && length.is_none() {
            return None;
        }
        Some(LrcTags {
            title: tags.remove("ti"),
            artist: tags.remove("ar"),
            length,
        })
    }

    /// The metadata of a Lyricsfile, if [text] is one.
    pub fn parse_lyricsfile(text: &str) -> Option<LrcTags> {
        let f = Lyricsfile::from_text(text)?;
        let m = f.metadata;
        let title = Some(m.title).filter(|t| !t.trim().is_empty());
        let artist = Some(m.artist).filter(|t| !t.trim().is_empty());
        let length = m.duration_ms.map(|d| d as f64 / 1000.0);
        if title.is_none() && artist.is_none() && length.is_none() {
            return None;
        }
        Some(LrcTags {
            title,
            artist,
            length,
        })
    }

    /// Reads only the start of an .lrc file: the header is a few short lines. A Lyricsfile has its metadata
    /// anywhere before the lines, and is small, so it is read whole.
    pub fn read(path: &str) -> Option<LrcTags> {
        if path.to_lowercase().ends_with(".lyricsfile") {
            return Self::parse_lyricsfile(&std::fs::read_to_string(path).ok()?);
        }
        let mut buf = vec![0u8; 2048];
        let n = std::fs::File::open(path).ok()?.read(&mut buf).ok()?;
        Self::parse(&String::from_utf8_lossy(&buf[..n]))
    }
}

#[derive(Clone, Debug)]
pub struct LyricLine {
    pub time: f64,
    pub text: String,
}

#[derive(Clone, Debug)]
pub struct Lyrics {
    pub lines: Vec<LyricLine>,
    pub synced: bool,
}

static STAMP: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\[(\d+):(\d+(?:[.:]\d+)?)\]").unwrap());
static META: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\[[a-zA-Z]{2,}:").unwrap());
static OFFSET: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)^\[offset:\s*(-?\d+)\]").unwrap());

#[derive(Deserialize, Default)]
#[serde(default)]
struct LyricsfileMeta {
    title: String,
    artist: String,
    duration_ms: Option<u64>,
    offset_ms: i64,
    instrumental: bool,
}

#[derive(Deserialize)]
struct LyricsfileLine {
    text: String,
    start_ms: i64,
}

#[derive(Deserialize)]
struct Lyricsfile {
    #[serde(default)]
    metadata: LyricsfileMeta,
    #[serde(default)]
    lines: Vec<LyricsfileLine>,
    #[serde(default)]
    plain: Option<String>,
}

impl Lyricsfile {
    /// None unless [text] is YAML with the Lyricsfile's required `version` and `metadata` keys, so that an .lrc
    /// or plain text is never mistaken for one.
    fn from_text(text: &str) -> Option<Lyricsfile> {
        let t = text.trim_start_matches('\u{feff}').trim_start();
        let head = t.lines().find(|l| !l.trim().is_empty() && !l.starts_with('#'))?;
        if !head.starts_with("version:") {
            return None;
        }
        let v: serde_yaml_ng::Value = serde_yaml_ng::from_str(t).ok()?;
        let m = v.as_mapping()?;
        if !m.contains_key("version") || !m.contains_key("metadata") {
            return None;
        }
        serde_yaml_ng::from_value(v).ok()
    }
}

impl Lyrics {
    /// Lyricsfile or .lrc, whichever [text] is.
    pub fn parse(text: &str) -> Lyrics {
        match Lyricsfile::from_text(text) {
            Some(f) => Self::from_lyricsfile(f),
            None => Self::parse_lrc(text),
        }
    }

    /// Line-level timing only: the word timings of a Lyricsfile are not used by the lyrics view. Its offset is read
    /// like .lrc's `[offset:]`, so a positive value shows lines earlier.
    fn from_lyricsfile(f: Lyricsfile) -> Lyrics {
        if f.metadata.instrumental {
            return Lyrics {
                lines: Vec::new(),
                synced: false,
            };
        }
        let offset = f.metadata.offset_ms as f64 / 1000.0;
        let mut lines: Vec<LyricLine> = f
            .lines
            .into_iter()
            .map(|l| LyricLine {
                time: l.start_ms as f64 / 1000.0 - offset,
                text: l.text.trim().to_string(),
            })
            .collect();
        if !lines.is_empty() {
            lines.sort_by(|a, b| a.time.total_cmp(&b.time));
            return Lyrics {
                lines,
                synced: true,
            };
        }
        Lyrics {
            lines: f
                .plain
                .unwrap_or_default()
                .lines()
                .map(|t| LyricLine {
                    time: 0.0,
                    text: t.trim().to_string(),
                })
                .collect(),
            synced: false,
        }
    }

    fn parse_lrc(text: &str) -> Lyrics {
        let mut timed = Vec::new();
        let mut plain = Vec::new();
        let mut offset = 0.0;
        for raw in text.lines() {
            if let Some(o) = OFFSET.captures(raw) {
                offset = o[1].parse::<f64>().unwrap_or(0.0) / 1000.0;
                continue;
            }
            if META.is_match(raw) {
                continue;
            }
            let body = STAMP.replace_all(raw, "").trim().to_string();
            let mut any = false;
            for s in STAMP.captures_iter(raw) {
                any = true;
                let secs: f64 = s[2].replacen(':', ".", 1).parse().unwrap_or(0.0);
                let min: f64 = s[1].parse().unwrap_or(0.0);
                timed.push(LyricLine {
                    time: min * 60.0 + secs - offset,
                    text: body.clone(),
                });
            }
            if !any {
                plain.push(raw.trim().to_string());
            }
        }
        if !timed.is_empty() {
            timed.sort_by(|a, b| a.time.total_cmp(&b.time));
            return Lyrics {
                lines: timed,
                synced: true,
            };
        }
        Lyrics {
            lines: plain
                .into_iter()
                .map(|text| LyricLine { time: 0.0, text })
                .collect(),
            synced: false,
        }
    }

    /// Index of the line active at [t] seconds, or -1 before the first line.
    pub fn active_at(&self, t: f64) -> i32 {
        if !self.synced {
            return -1;
        }
        self.lines.partition_point(|l| l.time <= t + 0.15) as i32 - 1
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_synced() {
        let l = Lyrics::parse("[ti:Song]\n[00:01.00]One\n[00:03.50]Two\n[00:02.00][00:05.00]Both");
        assert!(l.synced);
        assert_eq!(l.lines.len(), 4);
        assert_eq!(l.lines[1].text, "Both");
        assert_eq!(l.active_at(0.5), -1);
        assert_eq!(l.active_at(3.6), 2);
        let t = LrcTags::parse("[ti:Song]\n[ar:Me]\n[length: 03:20]\n[00:01.00]x").unwrap();
        assert_eq!(t.title.as_deref(), Some("Song"));
        assert_eq!(t.length, Some(200.0));
    }

    #[test]
    fn parses_lyricsfile() {
        let y = "version: '1.0'\nmetadata:\n  title: 'Song'\n  artist: 'Me'\n  duration_ms: 200000\nlines:\n  - text: 'Two'\n    start_ms: 3500\n  - text: 'One'\n    start_ms: 1000\n    words:\n      - text: 'One'\n        start_ms: 1000\nplain: |\n  One\n  Two\n";
        let l = Lyrics::parse(y);
        assert!(l.synced);
        assert_eq!(l.lines[0].text, "One");
        assert_eq!(l.active_at(3.6), 1);
        let t = LrcTags::parse_lyricsfile(y).unwrap();
        assert_eq!(t.title.as_deref(), Some("Song"));
        assert_eq!(t.length, Some(200.0));
        let p = Lyrics::parse("version: '1.0'\nmetadata:\n  title: A\n  artist: B\nlines: []\nplain: |\n  Hi\n  there\n");
        assert!(!p.synced);
        assert_eq!(p.lines.len(), 2);
        assert!(!Lyrics::parse("version: 2 of the song\nplain words").synced);
    }
}

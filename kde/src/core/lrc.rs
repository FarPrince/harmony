// .lrc parsing: synced lines, plain text, and the "[ti:…]" header lyrics downloaders write.
use regex::Regex;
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

    /// Reads only the start of the file: the header is a few short lines.
    pub fn read(path: &str) -> Option<LrcTags> {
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

impl Lyrics {
    pub fn parse(text: &str) -> Lyrics {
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
}

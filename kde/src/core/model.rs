// Tracks, albums and groups, as the Flutter app stores them in library.json.
use regex::Regex;
use serde::{Deserialize, Serialize};
use std::sync::LazyLock;

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Track {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: String,
    pub genre: String,
    pub year: Option<i64>,
    pub track_no: Option<i64>,
    pub disc_no: Option<i64>,
    #[serde(default)]
    pub duration: f64,
    pub bitrate: Option<i64>,
    pub sample_rate: Option<i64>,
    #[serde(default)]
    pub plays: i64,
    pub last_played: Option<i64>,
    #[serde(default)]
    pub mtime: i64,
    #[serde(default)]
    pub size: i64,
    #[serde(default)]
    pub added: i64,
    pub lyrics: Option<String>,
}

impl Track {
    pub fn album_key(&self) -> String {
        format!("{}\t{}", self.album_artist, self.album)
    }

    pub fn format(&self) -> String {
        match self.path.rsplit_once('.') {
            Some((_, ext)) => ext.to_uppercase(),
            None => String::new(),
        }
    }

    pub fn artists(&self) -> Vec<String> {
        split_artists(&self.artist)
    }

    /// Bitrate in bits/s; estimated from size and duration when the tags have none (e.g. FLAC).
    pub fn effective_bitrate(&self) -> Option<i64> {
        match self.bitrate {
            Some(b) if b > 0 => Some(b),
            _ if self.duration > 0.0 && self.size > 0 => {
                Some((self.size as f64 * 8.0 / self.duration).round() as i64)
            }
            _ => None,
        }
    }
}

/// Names that contain a separator but are a single artist. Matched case-insensitively.
const PROTECTED: &[&str] = &[
    "Tyler, The Creator",
    "Earth, Wind & Fire",
    "Crosby, Stills, Nash & Young",
    "Crosby, Stills & Nash",
    "Emerson, Lake & Palmer",
    "Peter, Paul and Mary",
    "Brooks & Dunn",
    "Hall & Oates",
    "Simon & Garfunkel",
    "AC/DC",
    "Sly & the Family Stone",
    "Florence + the Machine",
    "Mumford & Sons",
    "Of Monsters and Men",
];

static SEPARATOR: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\s*(?:,|;|\s/\s|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s|\sw/\s)\s*").unwrap()
});
static MAYBE_SEPARATOR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)[,;/]|\sf").unwrap());
static PLACEHOLDER: LazyLock<Regex> = LazyLock::new(|| Regex::new("\u{1}(\\d+)\u{1}").unwrap());

/// Splits an artist tag into individual artists on commas, semicolons, "feat." / "ft." / "featuring" and " / ".
/// Known single artists that contain separators are kept intact.
pub fn split_artists(tag: &str) -> Vec<String> {
    if !MAYBE_SEPARATOR.is_match(tag) {
        let one = tag.trim();
        return vec![if one.is_empty() { tag } else { one }.to_string()];
    }
    let mut rest = tag.to_string();
    let mut kept: Vec<String> = Vec::new();
    for name in PROTECTED {
        let lower = rest.to_lowercase();
        if let Some(i) = lower.find(&name.to_lowercase()) {
            // lower-casing these names never changes their byte length
            let end = i + name.len();
            if rest.is_char_boundary(i) && rest.is_char_boundary(end) {
                kept.push(rest[i..end].to_string());
                rest.replace_range(i..end, &format!("\u{1}{}\u{1}", kept.len() - 1));
            }
        }
    }
    let mut out: Vec<String> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for part in SEPARATOR.split(&rest) {
        let part = PLACEHOLDER
            .replace_all(part.trim(), |c: &regex::Captures| {
                kept[c[1].parse::<usize>().unwrap()].clone()
            })
            .to_string();
        if !part.is_empty() && seen.insert(part.to_lowercase()) {
            out.push(part);
        }
    }
    if out.is_empty() {
        vec![tag.to_string()]
    } else {
        out
    }
}

/// Lower case, with the accents of the Latin-1 letters taken off, for comparing names.
pub fn norm(s: &str) -> String {
    let l = s.to_lowercase();
    if !l.chars().any(|c| c as u32 >= 0xE0) {
        return l;
    }
    l.chars()
        .map(|c| match c {
            'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' => 'a',
            'è' | 'é' | 'ê' | 'ë' => 'e',
            'ì' | 'í' | 'î' | 'ï' => 'i',
            'ò' | 'ó' | 'ô' | 'õ' | 'ö' => 'o',
            'ù' | 'ú' | 'û' | 'ü' => 'u',
            'ñ' => 'n',
            'ç' => 'c',
            c => c,
        })
        .collect()
}

pub struct Album {
    pub key: String,
    pub name: String,
    pub artist: String,
    pub year: Option<i64>,
    /// Indexes into the library's tracks, in disc and track order.
    pub tracks: Vec<usize>,
}

pub struct Group {
    pub name: String,
    pub tracks: Vec<usize>,
    pub album_keys: Vec<String>,
}

pub fn fmt_time(sec: f64) -> String {
    let s = if sec.is_finite() && sec > 0.0 {
        sec.floor() as i64
    } else {
        0
    };
    let (h, m, r) = (s / 3600, (s % 3600) / 60, s % 60);
    if h > 0 {
        format!("{h}:{m:02}:{r:02}")
    } else {
        format!("{m}:{r:02}")
    }
}

pub fn fmt_long(sec: f64) -> String {
    let h = (sec / 3600.0).floor() as i64;
    let m = ((sec % 3600.0) / 60.0).round() as i64;
    if h > 0 {
        format!("{h} h {m} min")
    } else {
        format!("{m} min")
    }
}

pub fn count(kind: &str, n: usize) -> String {
    let word = match (kind, n == 1) {
        ("track", true) => "track",
        ("track", false) => "tracks",
        ("album", true) => "album",
        ("album", false) => "albums",
        ("artist", true) => "artist",
        ("artist", false) => "artists",
        ("genre", true) => "genre",
        ("genre", false) => "genres",
        ("play", true) => "play",
        ("play", false) => "plays",
        (k, _) => k,
    };
    format!("{} {word}", fmt_int(n as i64))
}

pub fn fmt_int(n: i64) -> String {
    let s = n.abs().to_string();
    let mut out = String::new();
    for (i, c) in s.chars().enumerate() {
        if i > 0 && (s.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(c);
    }
    if n < 0 {
        format!("-{out}")
    } else {
        out
    }
}

const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

/// "Now", "3 min ago", "2 h ago", "Yesterday", "3 days ago", then a date.
pub fn fmt_when(epoch_ms: i64, now_ms: i64) -> String {
    let d = (now_ms - epoch_ms) / 1000;
    if d < 60 {
        return "Now".into();
    }
    if d < 3600 {
        return format!("{} min ago", d / 60);
    }
    if d < 86400 {
        return format!("{} h ago", d / 3600);
    }
    let (y, mo, day) = local_date(epoch_ms);
    let (ny, nmo, nday) = local_date(now_ms);
    let days = days_from_civil(ny, nmo, nday) - days_from_civil(y, mo, day);
    if days == 1 {
        return "Yesterday".into();
    }
    if days < 7 {
        return format!("{days} days ago");
    }
    let date = format!("{} {}", MONTHS[(mo - 1) as usize], day);
    if y == ny {
        date
    } else {
        format!("{date}, {y}")
    }
}

pub(crate) fn local_date(epoch_ms: i64) -> (i64, i64, i64) {
    let t = (epoch_ms / 1000) as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&t, &mut tm) };
    (
        tm.tm_year as i64 + 1900,
        tm.tm_mon as i64 + 1,
        tm.tm_mday as i64,
    )
}

pub(crate) fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn splits_artists() {
        assert_eq!(split_artists("RAYE, Al Green"), vec!["RAYE", "Al Green"]);
        assert_eq!(
            split_artists("Tyler, The Creator feat. Kali Uchis"),
            vec!["Tyler, The Creator", "Kali Uchis"]
        );
        assert_eq!(split_artists("AC/DC"), vec!["AC/DC"]);
        assert_eq!(split_artists("Solo"), vec!["Solo"]);
    }

    #[test]
    fn formats() {
        assert_eq!(fmt_time(65.4), "1:05");
        assert_eq!(fmt_time(3725.0), "1:02:05");
        assert_eq!(fmt_long(300.0), "5 min");
        assert_eq!(count("track", 1), "1 track");
        assert_eq!(count("track", 1234), "1,234 tracks");
        assert_eq!(norm("Beyoncé"), "beyonce");
    }
}

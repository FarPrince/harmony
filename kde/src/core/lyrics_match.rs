// Matches lyrics files to tracks by file name and .lrc header (a port of lib/core/lyrics_match.dart).
use super::lrc::LrcTags;
use super::model::{norm, Track};
use regex::Regex;
use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::sync::LazyLock;

static NON_ALNUM: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[^a-z0-9]+").unwrap());
static BRACKETS: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\([^)]*\)|\[[^\]]*\]|\{[^}]*\}").unwrap());
static DASH_TAIL: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s+-\s+.*$").unwrap());
static FEAT_TAIL: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)\s(?:feat\.?|ft\.?|featuring)\s.*$").unwrap());
static SEP: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\s+-\s+").unwrap());
static ARTIST_SEP: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\s*(?:,|&|;|/|\+|\sx\s|\sand\s|\sfeat\.?\s|\sft\.?\s|\swith\s)\s*").unwrap()
});
static TRACK_NO: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^\d{1,3}[\s.\-_]+").unwrap());

/// Lower case letters and digits only, so punctuation and spacing never decide a match.
pub fn lyric_key(s: &str) -> String {
    NON_ALNUM.replace_all(&norm(s), "").into_owned()
}

/// The title without anything bracketed, "feat. …" or a " - …" tail.
pub fn core_key(s: &str) -> String {
    let a = BRACKETS.replace_all(s, " ");
    let b = DASH_TAIL.replacen(&a, 1, "");
    lyric_key(&FEAT_TAIL.replacen(&b, 1, ""))
}

fn stem(path: &str) -> String {
    Path::new(path)
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Every way to read [name] as title + artists.
fn readings(name: &str) -> Vec<(String, String)> {
    let parts: Vec<&str> = SEP.split(name).collect();
    let mut out = vec![(name.to_string(), String::new())];
    for i in 1..parts.len() {
        let a = parts[..i].join(" - ");
        let b = parts[i..].join(" - ");
        out.push((a.clone(), b.clone()));
        out.push((b, a));
    }
    out
}

/// Each artist in a credit as its key and as its words sorted, so "Short Sam" is "Sam Short".
fn names(credit: &str) -> HashSet<String> {
    let mut out = HashSet::new();
    for a in ARTIST_SEP.split(credit) {
        out.insert(lyric_key(a));
        let n = norm(a);
        let mut words: Vec<&str> = NON_ALNUM.split(&n).collect();
        words.sort();
        out.insert(words.concat());
    }
    out.remove("");
    out
}

struct Reading {
    key: String,
    core: String,
    credit_key: String,
    credited: bool,
    names: HashSet<String>,
}

impl Reading {
    fn new(title: &str, credit: &str) -> Reading {
        Reading {
            key: lyric_key(title),
            core: core_key(title),
            credited: !credit.is_empty(),
            credit_key: lyric_key(credit),
            names: if credit.is_empty() {
                HashSet::new()
            } else {
                names(credit)
            },
        }
    }
}

pub struct LyricsCandidate {
    pub path: String,
    pub name_key: String,
    pub tags: Option<LrcTags>,
    reads: Vec<Reading>,
}

impl LyricsCandidate {
    pub fn new(path: &str, tags: Option<LrcTags>) -> LyricsCandidate {
        let base = stem(path);
        let mut reads = Vec::new();
        if let Some(ti) = tags.as_ref().and_then(|t| t.title.clone()) {
            reads.push(Reading::new(
                &ti,
                tags.as_ref()
                    .and_then(|t| t.artist.as_deref())
                    .unwrap_or(""),
            ));
        }
        for (title, credit) in readings(&base) {
            reads.push(Reading::new(&title, &credit));
        }
        LyricsCandidate {
            path: path.to_string(),
            name_key: lyric_key(&base),
            tags,
            reads,
        }
    }

    pub fn synced(&self) -> bool {
        let p = self.path.to_lowercase();
        p.ends_with(".lrc") || p.ends_with(".lyricsfile")
    }

    pub fn keys(&self) -> HashSet<String> {
        let mut k = HashSet::new();
        k.insert(self.name_key.clone());
        for r in &self.reads {
            k.insert(r.key.clone());
            k.insert(r.core.clone());
        }
        k.remove("");
        k
    }
}

pub struct LyricsQuery {
    base_key: String,
    pub exact: HashSet<String>,
    core: HashSet<String>,
    artists: HashSet<String>,
    duration: f64,
}

const LENGTH_SLACK: f64 = 8.0;
const LENGTH_MATCH: f64 = 3.0;

impl LyricsQuery {
    pub fn new(t: &Track) -> LyricsQuery {
        let base = stem(&t.path);
        let folder = Path::new(&t.path)
            .parent()
            .and_then(|p| p.file_name())
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_default();
        let mut artists = HashSet::new();
        for a in [&t.artist, &t.album_artist, &folder] {
            artists.extend(names(a));
        }
        let mut titles: Vec<String> = vec![t.title.clone()];
        titles.extend(file_titles(&base, &artists));
        if !titles.iter().any(|x| !core_key(x).is_empty()) {
            titles.push(base.clone());
        }
        let mut exact: HashSet<String> = titles.iter().map(|x| lyric_key(x)).collect();
        exact.remove("");
        let mut core: HashSet<String> = titles.iter().map(|x| core_key(x)).collect();
        core.remove("");
        LyricsQuery {
            base_key: lyric_key(&base),
            exact,
            core,
            artists,
            duration: t.duration,
        }
    }

    pub fn keys(&self) -> HashSet<String> {
        let mut k: HashSet<String> = self.exact.union(&self.core).cloned().collect();
        k.insert(self.base_key.clone());
        k.remove("");
        k
    }

    fn by_artist(&self, r: &Reading) -> bool {
        r.names.iter().any(|n| self.artists.contains(n))
            || self
                .artists
                .iter()
                .any(|a| a.len() >= 4 && r.credit_key.contains(a.as_str()))
    }

    /// How well [c] fits, 0 for not at all (see the Dart original for the rules).
    pub fn score(
        &self,
        c: &LyricsCandidate,
        same_folder: bool,
        is_sibling: Option<&dyn Fn(&str) -> bool>,
    ) -> i32 {
        let gap = match (c.tags.as_ref().and_then(|t| t.length), self.duration > 0.0) {
            (Some(len), true) => Some((len - self.duration).abs()),
            _ => None,
        };
        let bonus = if gap.is_some_and(|g| g <= LENGTH_MATCH) {
            1
        } else {
            0
        };
        if c.name_key == self.base_key {
            return 12 + bonus;
        }
        if gap.is_some_and(|g| g > LENGTH_SLACK) {
            return 0;
        }
        let mut best = 0;
        for r in &c.reads {
            let exactly = self.exact.contains(&r.key);
            if !exactly {
                let sibling = is_sibling.is_some_and(|f| f(&r.key) || f(&r.core));
                if !self.core.contains(&r.core) || sibling {
                    continue;
                }
            }
            let s = if !r.credited {
                if same_folder {
                    if exactly {
                        4
                    } else {
                        2
                    }
                } else {
                    0
                }
            } else if self.by_artist(r) {
                if exactly {
                    5
                } else {
                    3
                }
            } else if same_folder && exactly {
                1
            } else {
                0
            };
            best = best.max(s);
        }
        if best == 0 {
            0
        } else {
            best * 2 + bonus
        }
    }
}

fn file_titles(base: &str, artists: &HashSet<String>) -> Vec<String> {
    let mut out = Vec::new();
    let stripped = TRACK_NO.replacen(base, 1, "").into_owned();
    let mut variants = vec![base.to_string()];
    if stripped != base {
        variants.push(stripped);
    }
    for name in variants {
        let parts: Vec<&str> = SEP.split(&name).collect();
        if parts.len() == 1 {
            out.push(name.clone());
            continue;
        }
        let mut named = false;
        for (title, rest) in readings(&name).into_iter().skip(1) {
            if names(&rest).iter().any(|n| artists.contains(n)) {
                named = true;
                out.push(title);
            }
        }
        if !named {
            out.push(parts[1..].join(" - "));
        }
    }
    out
}

/// Exact title keys of an audio file going only by its name, for telling a track's siblings apart.
pub fn exact_titles(audio_path: &str) -> HashSet<String> {
    let base = stem(audio_path);
    let stripped = TRACK_NO.replacen(&base, 1, "");
    let parts: Vec<&str> = SEP.split(&stripped).collect();
    let skip = if parts.len() > 1 { 1 } else { 0 };
    let mut out: HashSet<String> = [lyric_key(&base), lyric_key(&parts[skip..].join(" - "))].into();
    out.remove("");
    out
}

/// One folder's lyrics files and audio titles, kept until the folder changes.
#[derive(Default)]
pub struct LyricsFolder {
    pub modified: i64,
    candidates: Vec<LyricsCandidate>,
    by_key: HashMap<String, Vec<usize>>,
    titles_of: HashMap<String, HashSet<String>>,
    title_count: HashMap<String, usize>,
}

impl LyricsFolder {
    pub fn new(modified: i64) -> LyricsFolder {
        LyricsFolder {
            modified,
            ..Default::default()
        }
    }

    pub fn add_lyrics(&mut self, c: LyricsCandidate) {
        let i = self.candidates.len();
        for k in c.keys() {
            self.by_key.entry(k).or_default().push(i);
        }
        self.candidates.push(c);
    }

    pub fn add_audio(&mut self, path: &str) {
        let keys = exact_titles(path);
        for k in &keys {
            *self.title_count.entry(k.clone()).or_default() += 1;
        }
        self.titles_of.insert(path.to_string(), keys);
    }

    pub fn candidates(&self, q: &LyricsQuery) -> Vec<&LyricsCandidate> {
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        for k in q.keys() {
            for &i in self.by_key.get(&k).map(|v| v.as_slice()).unwrap_or(&[]) {
                if seen.insert(i) {
                    out.push(&self.candidates[i]);
                }
            }
        }
        out
    }

    pub fn is_sibling(&self, key: &str, me: &str, q: &LyricsQuery) -> bool {
        if q.exact.contains(key) {
            return false;
        }
        let n = self.title_count.get(key).copied().unwrap_or(0);
        let own = self.titles_of.get(me).is_some_and(|s| s.contains(key));
        n > usize::from(own)
    }
}

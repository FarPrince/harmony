// The report of a period, as the Flutter version's (in the manner of Last.fm's year in music): the figures it is made of,
// kept on disk per period in the file the Flutter version reads (lastfm_report.json), and the sums made from them.
use super::charts::{chart_key, day_number, ChartRow, Graph, Tag};
use super::lastfm::FmEntry;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

/// When the scrobbles of a period were made, counted from every one of them, in the local time zone.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Scan {
    pub total: i64,
    /// Per weekday, Monday first.
    pub weekdays: Vec<i64>,
    /// Per hour of the day.
    pub hours: Vec<i64>,
    /// [day number, scrobbles] of the days that had any, in order.
    pub days: Vec<(i64, i64)>,
    pub first: Option<i64>,
    pub last: Option<i64>,
    /// When it was read (ms).
    pub at: i64,
}

fn peak(v: &[i64]) -> Option<usize> {
    let (mut best, mut at) = (0, None);
    for (i, &n) in v.iter().enumerate() {
        if n > best {
            best = n;
            at = Some(i);
        }
    }
    at
}

impl Scan {
    pub fn active_days(&self) -> i64 {
        self.days.len() as i64
    }
    pub fn busiest_weekday(&self) -> Option<usize> {
        peak(&self.weekdays)
    }
    pub fn busiest_hour(&self) -> Option<usize> {
        peak(&self.hours)
    }
    /// The day with the most scrobbles (the first of them) and how many.
    pub fn busiest_day(&self) -> Option<(i64, i64)> {
        self.days.iter().fold(None, |b: Option<(i64, i64)>, &(d, n)| match b {
            Some((_, m)) if m >= n => b,
            _ => Some((d, n)),
        })
    }
    /// The most days in a row with a scrobble.
    pub fn longest_streak(&self) -> i64 {
        let (mut best, mut run, mut prev) = (0, 0, None);
        for &(d, _) in &self.days {
            run = if prev == Some(d - 1) { run + 1 } else { 1 };
            best = best.max(run);
            prev = Some(d);
        }
        best
    }
}

/// Collects scrobble times (Unix seconds) into a [Scan].
pub struct ScanBuilder {
    s: Scan,
    days: BTreeMap<i64, i64>,
}

impl Default for ScanBuilder {
    fn default() -> Self {
        ScanBuilder { s: Scan { weekdays: vec![0; 7], hours: vec![0; 24], ..Default::default() }, days: BTreeMap::new() }
    }
}

impl ScanBuilder {
    pub fn add(&mut self, ts: i64) {
        let t = ts as libc::time_t;
        let mut tm: libc::tm = unsafe { std::mem::zeroed() };
        unsafe { libc::localtime_r(&t, &mut tm) };
        self.s.weekdays[((tm.tm_wday + 6) % 7) as usize] += 1;
        self.s.hours[tm.tm_hour as usize] += 1;
        *self.days.entry(day_number(ts)).or_insert(0) += 1;
        self.s.total += 1;
        self.s.first = Some(self.s.first.map_or(ts, |f| f.min(ts)));
        self.s.last = Some(self.s.last.map_or(ts, |l| l.max(ts)));
    }
    pub fn build(mut self, at_ms: i64) -> Scan {
        self.s.days = self.days.into_iter().collect();
        self.s.at = at_ms;
        self.s
    }
}

/// What the report knows of the artists, albums or tracks of a period.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct KindFacts {
    /// How many different ones were played, and in the period before.
    pub unique: Option<i64>,
    pub previous_unique: Option<i64>,
    /// How many had never been played before the period, and the most played of those.
    pub fresh: Option<i64>,
    pub top_new: Option<ChartRow>,
    /// The ten most played, and the plays of the 24 most played (the little bars).
    pub rows: Vec<ChartRow>,
    pub spark: Vec<i64>,
}

/// How the tags of the music weighed in each slice of a period.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct TagSeries {
    /// The heaviest tags over the period, and the weight each had in every slice.
    pub names: Vec<String>,
    pub values: Vec<Vec<f64>>,
    /// The weight over the period of the heaviest tags (up to 40).
    pub totals: Vec<Tag>,
}

impl TagSeries {
    pub fn slices(&self) -> usize {
        self.values.first().map_or(0, Vec::len)
    }
    /// The share of the weight that is not on the heaviest tag; None without tags.
    pub fn variety(&self) -> Option<f64> {
        let sum: i64 = self.totals.iter().map(|t| t.count).sum();
        if sum == 0 {
            None
        } else {
            Some(1.0 - self.totals[0].count as f64 / sum as f64)
        }
    }
}

/// The figures of one period; they come one after the other, and what is still None has not been read.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ReportData {
    /// When it was built (ms), and whether every part of it was.
    pub at: i64,
    pub complete: bool,
    pub scrobbles: Option<i64>,
    pub previous_scrobbles: Option<i64>,
    pub graph: Option<Graph>,
    pub kinds: HashMap<String, KindFacts>,
    /// The plays-weighted length of a track (seconds).
    pub avg_seconds: Option<f64>,
    pub loved: Option<i64>,
    pub previous_loved: Option<i64>,
    pub first: Option<FmEntry>,
    pub word: Option<String>,
    pub word_count: i64,
    pub tags: Option<TagSeries>,
    pub scan: Option<Scan>,
    pub previous_scan: Option<Scan>,
}

impl ReportData {
    pub fn kind(&self, k: &str) -> KindFacts {
        self.kinds.get(k).cloned().unwrap_or_default()
    }
    /// The five shares of the listening fingerprint (0 to 1; None: not known yet): consistency (days with scrobbles of
    /// the [days] of the period), discovery (artists that are new), variance (how spread the tags are), concentration
    /// (the share of scrobbles that went to the ten most played artists) and replay (scrobbles of a track played before
    /// in the period).
    pub fn fingerprint(&self, days: i64) -> [Option<f64>; 5] {
        let (artists, tracks) = (self.kind("artists"), self.kind("tracks"));
        let n = self.scrobbles.unwrap_or(0);
        let c = |v: f64| v.clamp(0.0, 1.0);
        [
            self.scan.as_ref().filter(|_| days > 0).map(|s| c(s.active_days() as f64 / days as f64)),
            match (artists.fresh, artists.unique) {
                (Some(f), Some(u)) if u > 0 => Some(f as f64 / u as f64),
                _ => None,
            },
            self.tags.as_ref().and_then(TagSeries::variety),
            if artists.rows.is_empty() || n == 0 {
                None
            } else {
                Some(c(artists.rows.iter().take(10).map(|r| r.playcount).sum::<i64>() as f64 / n as f64))
            },
            tracks.unique.filter(|_| n > 0).map(|u| c(1.0 - u as f64 / n as f64)),
        ]
    }
}

/// What of [current] (the whole chart of a period) was never played before it. [overall] holds the plays of all time
/// ([chart_key] → plays) and [after] those since the period ended (for one that did not run up to now): what is left of
/// the plays of all time without those is what an entry had up to the end of the period, and if that is just the
/// period's own, none came before. An entry [overall] does not know is left out.
pub fn fresh_rows(kind: &str, current: &[ChartRow], overall: &HashMap<String, i64>, after: &HashMap<String, i64>) -> Vec<ChartRow> {
    current
        .iter()
        .filter(|r| {
            let k = chart_key(kind, r);
            overall.get(&k).is_some_and(|all| all - after.get(&k).copied().unwrap_or(0) <= r.playcount)
        })
        .cloned()
        .collect()
}

/// The word most track titles have in them, with how many; None when no word is in at least three. Short and everyday
/// words and the marks of versions do not count.
pub fn common_title_word(tracks: &[ChartRow]) -> Option<(String, i64)> {
    const SKIP: [&str; 70] = [
        "about", "after", "again", "been", "being", "from", "have", "into", "just", "like", "more", "only", "over", "some",
        "than", "that", "their", "them", "then", "there", "they", "this", "what", "when", "will", "with", "your", "dont",
        "feat", "remix", "version", "edit", "live", "remastered", "remaster", "original", "radio", "intro", "outro", "mix",
        "acoustic", "instrumental", "extended", "deluxe", "demo", "part", "theme", "interlude", "skit", "untitled",
        "series", "season", "episode", "soundtrack", "animated", "motion", "picture", "official", "video", "audio",
        "music", "single", "album", "bonus", "track", "session", "sessions", "studio", "mixed", "cover",
    ];
    let mut seen: HashMap<String, i64> = HashMap::new();
    for t in tracks {
        let lower = t.name.to_lowercase();
        let mut words: Vec<String> = Vec::new();
        let mut cur = String::new();
        for ch in lower.chars().chain(std::iter::once(' ')) {
            if ch.is_alphabetic() {
                cur.push(ch);
            } else {
                if cur.chars().count() >= 4 && !words.contains(&cur) {
                    words.push(cur.clone());
                }
                cur.clear();
            }
        }
        for w in words {
            if !SKIP.contains(&w.as_str()) {
                *seen.entry(w).or_insert(0) += 1;
            }
        }
    }
    seen.into_iter().filter(|(_, n)| *n >= 3).max_by(|a, b| a.1.cmp(&b.1).then_with(|| b.0.cmp(&a.0)))
}

/// The tag streams of a period from the tags of each of its slices: the [streams] heaviest over the whole period, and
/// the weight of the [keep] heaviest. Tags are the same whatever their capitals.
pub fn tag_series(per_slice: &[Vec<Tag>], streams: usize, keep: usize) -> TagSeries {
    let mut total: HashMap<String, f64> = HashMap::new();
    let mut shown: HashMap<String, String> = HashMap::new();
    for slice in per_slice {
        for t in slice {
            let k = t.name.to_lowercase();
            shown.entry(k.clone()).or_insert_with(|| t.name.clone());
            *total.entry(k).or_insert(0.0) += t.count as f64;
        }
    }
    let mut order: Vec<String> = total.keys().cloned().collect();
    order.sort_by(|a, b| total[b].partial_cmp(&total[a]).unwrap_or(std::cmp::Ordering::Equal).then_with(|| a.cmp(b)));
    let top: Vec<&String> = order.iter().take(streams).collect();
    TagSeries {
        names: top.iter().map(|k| shown[*k].clone()).collect(),
        values: top
            .iter()
            .map(|k| {
                per_slice
                    .iter()
                    .map(|s| s.iter().filter(|t| t.name.to_lowercase() == **k).map(|t| t.count as f64).sum())
                    .collect()
            })
            .collect(),
        totals: order.iter().take(keep).map(|k| Tag { name: shown[k].clone(), count: total[k].round() as i64 }).collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::charts::mk;

    fn row(name: &str, artist: &str, plays: i64) -> ChartRow {
        ChartRow { name: name.into(), artist: artist.into(), playcount: plays, ..Default::default() }
    }

    #[test]
    fn scans_count_weekdays_hours_days_and_streaks() {
        let mut b = ScanBuilder::default();
        let mon = mk(2026, 10, 12); // a Monday
        for (day, hour) in [(0, 9), (0, 9), (1, 22), (2, 9), (5, 13)] {
            b.add(mon + day * 86400 + hour * 3600 + 60);
        }
        let s = b.build(1);
        assert_eq!(s.total, 5);
        assert_eq!(s.weekdays, vec![2, 1, 1, 0, 0, 1, 0]);
        assert_eq!(s.busiest_weekday(), Some(0));
        assert_eq!(s.busiest_hour(), Some(9));
        assert_eq!(s.active_days(), 4);
        assert_eq!(s.longest_streak(), 3);
        assert_eq!(s.busiest_day(), Some((day_number(mon), 2)));
        let round: Scan = serde_json::from_value(serde_json::to_value(&s).unwrap()).unwrap();
        assert_eq!(round, s);
    }

    #[test]
    fn new_entries_are_those_with_no_plays_before() {
        let cur = vec![row("A", "x", 5), row("B", "x", 3), row("C", "x", 2)];
        let all: HashMap<String, i64> = [("x\ta", 5), ("x\tb", 9), ("x\tc", 4)].into_iter().map(|(k, v)| (k.to_string(), v)).collect();
        let after: HashMap<String, i64> = [("x\tc".to_string(), 2)].into_iter().collect();
        let f = fresh_rows("tracks", &cur, &all, &HashMap::new());
        assert_eq!(f.iter().map(|r| r.name.as_str()).collect::<Vec<_>>(), vec!["A"]);
        let f = fresh_rows("tracks", &cur, &all, &after);
        assert_eq!(f.iter().map(|r| r.name.as_str()).collect::<Vec<_>>(), vec!["A", "C"]);
    }

    #[test]
    fn titles_share_a_word_and_tags_make_streams() {
        let t = |n: &str| row(n, "", 1);
        let tracks = vec![t("Night Drive"), t("The Night"), t("Night (Remix)"), t("Remix Remix Remix"), t("Day")];
        assert_eq!(common_title_word(&tracks), Some(("night".into(), 3)));
        assert_eq!(common_title_word(&tracks[..2]), None);

        let g = |n: &str, c: i64| Tag { name: n.into(), count: c };
        let s = tag_series(&[vec![g("Rock", 10), g("pop", 4)], vec![g("rock", 2), g("Jazz", 7)]], 2, 40);
        assert_eq!(s.names, vec!["Rock", "Jazz"]);
        assert_eq!(s.values, vec![vec![10.0, 2.0], vec![0.0, 7.0]]);
        assert_eq!(s.totals.len(), 3);
        assert!((s.variety().unwrap() - (1.0 - 12.0 / 23.0)).abs() < 1e-9);
    }
}

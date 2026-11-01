// The Charts page's data, as the Flutter version's: the user's top artists, albums and tracks of a period or of a range
// of days, how far each moved since the period before, the scrobbles per slice of the period, and the tags of the
// artists played most. Times are Unix seconds, and days are the local calendar's.
use super::lastfm::{self, image, int, maps, text, FmEntry, FmError, Keys};
use super::model::{days_from_civil, local_date};
use super::report::{Scan, ScanBuilder};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex};

pub const KINDS: [&str; 3] = ["artists", "albums", "tracks"];

/// The most entries Last.fm sends for a range of days (user.getWeekly*Chart); a reply this long may be cut short.
pub const WEEKLY_CAP: usize = 1000;

// ───────────── days ─────────────

/// Local midnight of [y]-[m]-[d]; days and months out of range roll over, as Dart's DateTime does.
pub fn mk(y: i64, m: i64, d: i64) -> i64 {
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    tm.tm_year = (y - 1900) as i32;
    tm.tm_mon = (m - 1) as i32;
    tm.tm_mday = d as i32;
    tm.tm_isdst = -1;
    unsafe { libc::mktime(&mut tm) as i64 }
}

/// The local date of [secs].
pub fn ymd(secs: i64) -> (i64, i64, i64) {
    local_date(secs * 1000)
}

/// Days since 1970-01-01 of the local calendar day [secs] is on.
pub fn day_number(secs: i64) -> i64 {
    let (y, m, d) = ymd(secs);
    days_from_civil(y, m, d)
}

/// "2026-10-16" → (2026, 10, 16).
pub fn parse_ymd(s: &str) -> Option<(i64, i64, i64)> {
    let p: Vec<&str> = s.split('-').collect();
    if p.len() != 3 || p[0].len() != 4 || p[1].len() != 2 || p[2].len() != 2 {
        return None;
    }
    Some((p[0].parse().ok()?, p[1].parse().ok()?, p[2].parse().ok()?))
}

fn fmt_ymd((y, m, d): (i64, i64, i64)) -> String {
    format!("{y:04}-{m:02}-{d:02}")
}

// ───────────── the period ─────────────

/// The time the page shows: a period of Last.fm's (week, month, quarter, half, year, overall), or a custom range of
/// whole days ([from] to [to], both included).
#[derive(Clone, Debug, PartialEq)]
pub struct Span {
    pub period: String,
    pub from: Option<(i64, i64, i64)>,
    pub to: Option<(i64, i64, i64)>,
}

pub const PERIODS: [&str; 7] = ["week", "month", "quarter", "half", "year", "overall", "custom"];

impl Span {
    /// The period as chosen; an unknown one, or a custom one without its two days, is a month.
    pub fn new(period: &str, from: &str, to: &str) -> Span {
        let (f, t) = (parse_ymd(from), parse_ymd(to));
        let p = if !PERIODS.contains(&period) || (period == "custom" && (f.is_none() || t.is_none())) { "month" } else { period };
        if p == "custom" {
            Span { period: p.into(), from: f, to: t }
        } else {
            Span { period: p.into(), from: None, to: None }
        }
    }
    pub fn is_custom(&self) -> bool {
        self.period == "custom" && self.from.is_some() && self.to.is_some()
    }
    /// Names the span in caches: the period's name, or the two days.
    pub fn key(&self) -> String {
        match (self.is_custom(), self.from, self.to) {
            (true, Some(f), Some(t)) => format!("custom:{}:{}", fmt_ymd(f), fmt_ymd(t)),
            _ => self.period.clone(),
        }
    }
    /// Last.fm's own name for the period (user.getTop*).
    pub fn api_name(&self) -> &'static str {
        match self.period.as_str() {
            "week" => "7day",
            "month" => "1month",
            "quarter" => "3month",
            "half" => "6month",
            "year" => "12month",
            _ => "overall",
        }
    }
    fn days(&self) -> Option<i64> {
        match self.period.as_str() {
            "week" => Some(7),
            "month" => Some(30),
            "quarter" => Some(90),
            "half" => Some(180),
            "year" => Some(365),
            _ => None,
        }
    }
    fn first_end(&self) -> Option<(i64, i64)> {
        let ((fy, fm, fd), (ty, tm, td)) = (self.from?, self.to?);
        Some((mk(fy, fm, fd), mk(ty, tm, td + 1)))
    }

    /// [start, end) of the span. A period ends now; all time starts at [since] (the day the account was made).
    pub fn range(&self, now: i64, since: Option<i64>) -> (i64, i64) {
        if self.is_custom() {
            return self.first_end().unwrap_or((now, now));
        }
        match self.days() {
            None => (since.unwrap_or(0), now),
            Some(d) => (now - d * 86400, now),
        }
    }

    /// The time of the same length just before, [start, end). None for all time.
    pub fn previous(&self, now: i64) -> Option<(i64, i64)> {
        if self.period == "overall" {
            return None;
        }
        let (s, e) = self.range(now, None);
        Some((s - (e - s), s))
    }

    /// The slices the scrobble graph counts, oldest first. 1 week is 7 bars, 1 month 10 bars of 3 days, 3 months 13
    /// weeks, 6 months 13 fortnights, 1 year a bar a calendar month (the first and last cut to the year), all time a bar
    /// a year (at most the last 15, from [since] on); a custom range as [custom_slices].
    pub fn slices(&self, now: i64, since: Option<i64>) -> Vec<(i64, i64)> {
        let (ny, nm, nd) = ymd(now);
        let day = |off: i64| mk(ny, nm, nd + off);
        let every = |count: i64, days: i64| -> Vec<(i64, i64)> {
            let start = 1 - count * days; // 1: tomorrow's midnight is the end
            (0..count).map(|i| (day(start + i * days), day(start + (i + 1) * days))).collect()
        };
        match self.period.as_str() {
            "week" => every(7, 1),
            "month" => every(10, 3),
            "quarter" => every(13, 7),
            "half" => every(13, 14),
            "year" => custom_slices(day(1 - 365), day(1)),
            "overall" => {
                let first = since.map(|s| ymd(s).0).unwrap_or(ny).clamp(ny - 14, ny);
                (first..=ny).map(|y| (mk(y, 1, 1), mk(y + 1, 1, 1))).collect()
            }
            _ => match self.first_end() {
                Some((a, b)) => custom_slices(a, b),
                None => every(10, 3),
            },
        }
    }

    /// The slices of the period before, one for each of [slices]: 1 year goes back a year month by month; the others
    /// go back by as many days as the slices cover. None for all time.
    pub fn previous_slices(&self, now: i64, since: Option<i64>) -> Option<Vec<(i64, i64)>> {
        if self.period == "overall" {
            return None;
        }
        let here = self.slices(now, since);
        if here.is_empty() {
            return Some(vec![]);
        }
        if self.period == "year" {
            let back = |t: i64| {
                let (y, m, d) = ymd(t);
                mk(y - 1, m, d)
            };
            return Some(here.iter().map(|&(a, b)| (back(a), back(b))).collect());
        }
        let shift = day_number(here[here.len() - 1].1) - day_number(here[0].0);
        let back = |t: i64| {
            let (y, m, d) = ymd(t);
            mk(y, m, d - shift)
        };
        Some(here.iter().map(|&(a, b)| (back(a), back(b))).collect())
    }
}

/// The slices of a range of days: up to 15 days a bar a day; up to 100 days about 12 bars; up to 15 months a bar a
/// calendar month; up to about 5 years a bar a quarter; longer a bar a year (the last 15). The first and last slice
/// are cut to the range.
pub fn custom_slices(from: i64, end: i64) -> Vec<(i64, i64)> {
    let n = day_number(end) - day_number(from);
    let (fy, fm, fd) = ymd(from);
    let day = |off: i64| mk(fy, fm, fd + off);
    let cut = |s: Vec<(i64, i64)>| -> Vec<(i64, i64)> {
        s.into_iter().filter(|&(a, b)| b > from && a < end).map(|(a, b)| (a.max(from), b.min(end))).collect()
    };
    if n <= 15 {
        return (0..n).map(|i| (day(i), day(i + 1))).collect();
    }
    if n <= 100 {
        let step = (n + 11) / 12;
        return (0..n).step_by(step as usize).map(|i| (day(i), day((i + step).min(n)))).collect();
    }
    let months = |first_month: i64, step: i64| {
        let mut out = Vec::new();
        let mut m = first_month;
        while mk(fy, m, 1) < end {
            out.push((mk(fy, m, 1), mk(fy, m + step, 1)));
            m += step;
        }
        out
    };
    if n <= 460 {
        return cut(months(fm, 1));
    }
    if n <= 1900 {
        return cut(months((fm - 1) / 3 * 3 + 1, 3));
    }
    let mut years = Vec::new();
    let mut y = fy;
    while mk(y, 1, 1) < end {
        years.push((mk(y, 1, 1), mk(y + 1, 1, 1)));
        y += 1;
    }
    let skip = years.len().saturating_sub(15);
    cut(years.split_off(skip))
}

// ───────────── charts ─────────────

/// One place in a chart.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ChartRow {
    /// 1 = the most played.
    pub rank: i64,
    pub name: String,
    /// Who made an album or track (empty for artists).
    pub artist: String,
    pub playcount: i64,
    pub image: Option<String>,
    /// Places gained since the period before (negative: lost). None: not compared, or new.
    pub change: Option<i64>,
    pub is_new: bool,
}

/// A chart as the page shows it, as the Flutter version keeps it on disk.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ChartData {
    pub rows: Vec<ChartRow>,
    /// When it was fetched (ms).
    pub at: i64,
    /// The rows say how far they moved.
    pub compared: bool,
    /// How many different ones were played in the period.
    pub unique: Option<i64>,
    pub previous_unique: Option<i64>,
}

fn item(kind: &str) -> &'static str {
    match kind {
        "artists" => "artist",
        "albums" => "album",
        _ => "track",
    }
}

fn method(kind: &str, weekly: bool) -> &'static str {
    match (kind, weekly) {
        ("artists", false) => "user.getTopArtists",
        ("albums", false) => "user.getTopAlbums",
        (_, false) => "user.getTopTracks",
        ("artists", true) => "user.getWeeklyArtistChart",
        ("albums", true) => "user.getWeeklyAlbumChart",
        (_, true) => "user.getWeeklyTrackChart",
    }
}

/// The rows of user.getTop* ("topartists" …) or user.getWeekly*Chart ("weeklyartistchart" …).
pub fn parse_chart(kind: &str, reply: &Value) -> Vec<ChartRow> {
    let it = item(kind);
    let b = reply.get(format!("top{it}s")).or_else(|| reply.get(format!("weekly{it}chart")));
    let mut out: Vec<ChartRow> = Vec::new();
    for t in maps(b.and_then(|b| b.get(it))) {
        let name = text(t.get("name"));
        if name.is_empty() {
            continue;
        }
        out.push(ChartRow {
            rank: int(t.get("@attr").and_then(|a| a.get("rank"))).unwrap_or(out.len() as i64 + 1),
            name,
            artist: if kind == "artists" { String::new() } else { text(t.get("artist")) },
            playcount: int(t.get("playcount")).unwrap_or(0),
            image: image(t.get("image")),
            ..Default::default()
        });
    }
    out
}

/// How many entries user.getTop* says there are in all.
pub fn parse_total(kind: &str, reply: &Value) -> Option<i64> {
    int(reply.get(format!("top{}s", item(kind))).and_then(|b| b.get("@attr")).and_then(|a| a.get("total")))
}

/// Tells a row apart across two charts of the same kind.
pub fn chart_key(kind: &str, r: &ChartRow) -> String {
    if kind == "artists" {
        r.name.to_lowercase()
    } else {
        format!("{}\t{}", r.artist, r.name).to_lowercase()
    }
}

/// [current] with how far each row moved since [previous] (the whole chart of the period before). A row that was not
/// in it is new, unless that chart was [truncated] at the cap: then it gets no arrow.
pub fn compare(kind: &str, current: Vec<ChartRow>, previous: &[ChartRow], truncated: bool) -> Vec<ChartRow> {
    let mut before = std::collections::HashMap::new();
    for r in previous {
        before.entry(chart_key(kind, r)).or_insert(r.rank);
    }
    current
        .into_iter()
        .map(|mut r| {
            match before.get(&chart_key(kind, &r)) {
                Some(&p) => r.change = Some(p - r.rank),
                None if truncated => {}
                None => r.is_new = true,
            }
            r
        })
        .collect()
}

/// Charts of parts of a range added up: every entry once with its plays summed, most played first and ranked.
pub fn merge(kind: &str, pieces: Vec<Vec<ChartRow>>) -> Vec<ChartRow> {
    let mut order: Vec<String> = Vec::new();
    let mut sum: std::collections::HashMap<String, ChartRow> = std::collections::HashMap::new();
    for r in pieces.into_iter().flatten() {
        let k = chart_key(kind, &r);
        match sum.get_mut(&k) {
            Some(h) => {
                h.playcount += r.playcount;
                if h.image.is_none() {
                    h.image = r.image;
                }
            }
            None => {
                order.push(k.clone());
                sum.insert(k, ChartRow { change: None, is_new: false, ..r });
            }
        }
    }
    let mut out: Vec<ChartRow> = order.into_iter().filter_map(|k| sum.remove(&k)).collect();
    out.sort_by(|a, b| b.playcount.cmp(&a.playcount).then_with(|| a.name.cmp(&b.name)));
    for (i, r) in out.iter_mut().enumerate() {
        r.rank = i as i64 + 1;
    }
    out
}

// ───────────── the scrobble graph ─────────────

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Graph {
    /// [from, to, scrobbles] of each slice.
    pub bars: Vec<(i64, i64, i64)>,
    /// When it was counted (ms).
    pub at: i64,
    /// The scrobbles of the period before (None: all time, or not counted).
    #[serde(rename = "previousTotal")]
    pub previous_total: Option<i64>,
    /// The scrobbles of the slice of the period before that matches each bar, when they were counted.
    #[serde(rename = "prev")]
    pub previous: Option<Vec<i64>>,
}

impl Graph {
    pub fn total(&self) -> i64 {
        self.bars.iter().map(|b| b.2).sum()
    }
}

// ───────────── tags ─────────────

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Tag {
    pub name: String,
    pub count: i64,
}

/// artist.getTopTags: the tags with how strongly each is tied to it, 0 to 100.
pub fn parse_top_tags(reply: &Value) -> Vec<Tag> {
    maps(reply.get("toptags").and_then(|t| t.get("tag")))
        .into_iter()
        .map(|t| Tag { name: text(t.get("name")), count: int(t.get("count")).unwrap_or(0) })
        .filter(|t| !t.name.is_empty())
        .collect()
}

/// Tags that say something about the listener rather than the music.
const IGNORED_TAGS: [&str; 15] = [
    "seen live",
    "favorites",
    "favourites",
    "favorite",
    "favourite",
    "favorite artists",
    "favourite artists",
    "albums i own",
    "awesome",
    "love",
    "loved",
    "spotify",
    "check out",
    "under 2000 listeners",
    "my music",
];

/// The tag cloud of a period: every artist gives its plays to its top five tags (those tied to it at 20 or more) in
/// proportion to how strongly each is tied to it. Most weight first, at most [limit].
pub fn weigh_tags(artists: &[(i64, Vec<Tag>)], limit: usize) -> Vec<Tag> {
    let mut order: Vec<String> = Vec::new();
    let mut score: std::collections::HashMap<String, (f64, String)> = std::collections::HashMap::new();
    for (plays, tags) in artists {
        let mut used = 0;
        for t in tags {
            let k = t.name.to_lowercase();
            if used == 5 {
                break;
            }
            if IGNORED_TAGS.contains(&k.as_str()) || t.count < 20 {
                continue;
            }
            used += 1;
            let e = score.entry(k.clone()).or_insert_with(|| {
                order.push(k.clone());
                (0.0, t.name.clone())
            });
            e.0 += *plays as f64 * t.count as f64 / 100.0;
        }
    }
    let mut out: Vec<Tag> = order
        .iter()
        .filter_map(|k| score.get(k))
        .filter(|(s, _)| *s >= 1.0)
        .map(|(s, n)| Tag { name: n.clone(), count: s.round() as i64 })
        .collect();
    out.sort_by(|a, b| b.count.cmp(&a.count));
    out.truncate(limit);
    out
}

// ───────────── asking Last.fm ─────────────

/// Runs [f] again (after [wait_ms], then twice as long …) while Last.fm fails for a moment, up to [tries] times in
/// all; [stop] gives up at once.
pub fn retry<T>(mut f: impl FnMut() -> Result<T, FmError>, wait_ms: u64, tries: u32, stop: &dyn Fn() -> bool) -> Result<T, FmError> {
    let mut attempt = 1;
    loop {
        match f() {
            Err(e) if e.momentary() && attempt < tries && !stop() => {
                std::thread::sleep(std::time::Duration::from_millis(wait_ms * attempt as u64));
                attempt += 1;
            }
            r => return r,
        }
    }
}

/// Runs [f] for 0..[n], [workers] at a time, the results in order; the first failure stops the rest and is returned.
pub fn par<T: Send>(n: usize, workers: usize, f: impl Fn(usize) -> Result<T, FmError> + Sync) -> Result<Vec<T>, FmError> {
    let next = AtomicUsize::new(0);
    let failed = AtomicBool::new(false);
    let out: Mutex<Vec<Option<T>>> = Mutex::new((0..n).map(|_| None).collect());
    let err: Mutex<Option<FmError>> = Mutex::new(None);
    std::thread::scope(|s| {
        for _ in 0..workers.min(n.max(1)) {
            s.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::SeqCst);
                if i >= n || failed.load(Ordering::SeqCst) {
                    break;
                }
                match f(i) {
                    Ok(v) => out.lock().unwrap()[i] = Some(v),
                    Err(e) => {
                        failed.store(true, Ordering::SeqCst);
                        err.lock().unwrap().get_or_insert(e);
                    }
                }
            });
        }
    });
    if let Some(e) = err.into_inner().unwrap() {
        return Err(e);
    }
    Ok(out.into_inner().unwrap().into_iter().flatten().collect())
}

/// At most [n] holders at a time.
struct Gate {
    free: Mutex<usize>,
    cv: Condvar,
}

impl Gate {
    fn new(n: usize) -> Gate {
        Gate { free: Mutex::new(n), cv: Condvar::new() }
    }
    fn run<T>(&self, f: impl FnOnce() -> T) -> T {
        let mut g = self.free.lock().unwrap();
        while *g == 0 {
            g = self.cv.wait(g).unwrap();
        }
        *g -= 1;
        drop(g);
        let r = f();
        *self.free.lock().unwrap() += 1;
        self.cv.notify_one();
        r
    }
}

/// The user's charts and counts, asked for on the calling thread.
pub struct Client {
    pub base: String,
    pub keys: Keys,
    pub user: String,
}

impl Client {
    fn get(&self, method: &str, mut p: Vec<(String, String)>, secs: u32) -> Result<Value, FmError> {
        p.insert(0, ("user".into(), self.user.clone()));
        lastfm::call_for(&self.base, &self.keys, method, p, false, false, secs)
    }

    /// The [limit] most played of a named period, and how many there are in all.
    pub fn top_chart(&self, kind: &str, span: &Span, limit: usize) -> Result<(Vec<ChartRow>, i64), FmError> {
        let p = vec![("period".into(), span.api_name().into()), ("limit".into(), limit.to_string())];
        let j = self.get(method(kind, false), p, 30)?;
        let rows = parse_chart(kind, &j);
        let total = parse_total(kind, &j).unwrap_or(rows.len() as i64);
        Ok((rows, total))
    }

    /// Everything played between [from] and [to], most played first (Last.fm cuts it at [WEEKLY_CAP]).
    pub fn range_chart(&self, kind: &str, from: i64, to: i64) -> Result<Vec<ChartRow>, FmError> {
        let p = vec![("from".into(), from.to_string()), ("to".into(), to.to_string())];
        Ok(parse_chart(kind, &self.get(method(kind, true), p, 45)?))
    }

    /// Everything played between [from] and [to], however much: a range with more than the cap is asked for in
    /// halves (and those in halves …), three requests at a time, and the parts added up; one that would take more
    /// than 400 requests fails.
    pub fn full_chart(&self, kind: &str, from: i64, to: i64) -> Result<Vec<ChartRow>, FmError> {
        let gate = Gate::new(3);
        let asked = AtomicUsize::new(0);
        let pieces = Mutex::new(Vec::new());
        self.part(kind, from, to, &gate, &asked, &pieces)?;
        Ok(merge(kind, pieces.into_inner().unwrap()))
    }

    fn part(&self, kind: &str, a: i64, b: i64, gate: &Gate, asked: &AtomicUsize, pieces: &Mutex<Vec<Vec<ChartRow>>>) -> Result<(), FmError> {
        if asked.fetch_add(1, Ordering::SeqCst) >= 400 {
            return Err(FmError::new(-4, "Too many requests for this range"));
        }
        let rows = gate.run(|| {
            let p = vec![("from".into(), a.to_string()), ("to".into(), b.to_string())];
            self.get(method(kind, true), p, 60).map(|j| parse_chart(kind, &j))
        })?;
        if rows.len() < WEEKLY_CAP || b - a <= 86400 {
            pieces.lock().unwrap().push(rows);
            return Ok(());
        }
        let mid = a + (b - a) / 2;
        std::thread::scope(|s| {
            let h = s.spawn(|| self.part(kind, a, mid, gate, asked, pieces));
            let r = self.part(kind, mid, b, gate, asked, pieces);
            h.join().unwrap_or_else(|_| Err(FmError::new(-1, "Failed"))).and(r)
        })
    }

    /// How many scrobbles fall between [from] and [to] (a page of one, and its total).
    pub fn scrobbles_in(&self, from: i64, to: i64) -> Result<i64, FmError> {
        let p = vec![("from".into(), from.to_string()), ("to".into(), to.to_string()), ("limit".into(), "1".into())];
        let j = self.get("user.getRecentTracks", p, 30)?;
        Ok(int(j["recenttracks"]["@attr"].get("total")).unwrap_or(0))
    }

    /// When the account was made (for all time).
    pub fn registered(&self) -> Option<i64> {
        let j = self.get("user.getInfo", vec![], 15).ok()?;
        lastfm::user_stats(&j["user"], 0)["registered"].as_i64()
    }

    /// The top chart of the span: a named period from Last.fm's own list, a custom range from everything in it.
    /// Compared with the period before when there is one (a failed comparison only means no arrows).
    pub fn chart(&self, kind: &str, span: &Span, now: i64) -> Result<ChartData, FmError> {
        let (mut rows, unique) = if span.is_custom() {
            let (s, e) = span.range(now, None);
            let mut all = self.full_chart(kind, s, e)?;
            let n = all.len() as i64;
            all.truncate(100);
            (all, n)
        } else {
            self.top_chart(kind, span, 100)?
        };
        let mut compared = false;
        if let (Some((a, b)), false) = (span.previous(now), rows.is_empty()) {
            match self.range_chart(kind, a, b) {
                Ok(prev) if !prev.is_empty() => {
                    rows = compare(kind, rows, &prev, prev.len() >= WEEKLY_CAP);
                    compared = true;
                }
                Ok(_) => {}
                Err(e) => eprintln!("Last.fm: no comparison for {kind}: {e}"),
            }
        }
        Ok(ChartData { rows, at: now * 1000, compared, unique: Some(unique), previous_unique: None })
    }

    /// Scrobbles per slice of [span], three slices at a time; with [both] the matching slices of the period before
    /// too, else just its total.
    pub fn graph(&self, span: &Span, now: i64, since: Option<i64>, both: bool) -> Result<Graph, FmError> {
        let since = if span.period == "overall" && since.is_none() { self.registered() } else { since };
        let slices = span.slices(now, since);
        let back = if both { span.previous_slices(now, since) } else { None };
        let all: Vec<(i64, i64)> = slices.iter().chain(back.iter().flatten()).copied().collect();
        let counts = par(all.len(), 3, |i| self.scrobbles_in(all[i].0, all[i].1))?;
        let (here, before) = counts.split_at(slices.len());
        let previous_total = match back {
            Some(_) => Some(before.iter().sum()),
            None => span.previous(now).and_then(|(a, b)| {
                self.scrobbles_in(a, b).map_err(|e| eprintln!("Last.fm: no count for the period before: {e}")).ok()
            }),
        };
        Ok(Graph {
            bars: slices.iter().zip(here).map(|(&(a, b), &n)| (a, b, n)).collect(),
            at: now * 1000,
            previous_total,
            previous: back.map(|_| before.to_vec()),
        })
    }

    /// The whole chart of a named period, not just the top: a thousand to a page, up to 40 pages, the pages after the
    /// first three at a time.
    pub fn top_chart_all(&self, kind: &str, span: &Span) -> Result<Vec<ChartRow>, FmError> {
        let page = |n: usize| {
            let p = vec![("period".into(), span.api_name().into()), ("limit".into(), WEEKLY_CAP.to_string()), ("page".into(), n.to_string())];
            self.get(method(kind, false), p, 60)
        };
        let first = page(1)?;
        let pages = int(first.get(format!("top{}s", item(kind))).and_then(|b| b.get("@attr")).and_then(|a| a.get("totalPages")))
            .unwrap_or(1)
            .clamp(1, 40) as usize;
        let rest = par(pages - 1, 3, |i| page(i + 2).map(|j| parse_chart(kind, &j)))?;
        let mut rows = parse_chart(kind, &first);
        rows.extend(rest.into_iter().flatten());
        Ok(rows)
    }

    /// The scrobble made first between [from] and [to] (the last page of a page-size-one listing, which is newest
    /// first); [total] is how many there are, when known.
    pub fn first_scrobble(&self, from: i64, to: i64, total: Option<i64>) -> Result<Option<FmEntry>, FmError> {
        let total = match total {
            Some(t) => t,
            None => self.scrobbles_in(from, to)?,
        };
        if total == 0 {
            return Ok(None);
        }
        let p = vec![
            ("from".into(), from.to_string()),
            ("to".into(), to.to_string()),
            ("limit".into(), "1".into()),
            ("page".into(), total.to_string()),
        ];
        let j = self.get("user.getRecentTracks", p, 30)?;
        Ok(maps(j["recenttracks"].get("track")).into_iter().map(lastfm::recent_entry).find(|e| !e.now_playing))
    }

    /// How many tracks were loved between [from] and [to]: the loved tracks come newest first, so pages are read until
    /// past [from]; for all time the total Last.fm states.
    pub fn loved_between(&self, from: i64, to: i64, all: bool) -> Result<i64, FmError> {
        let mut n = 0;
        for page in 1..=25 {
            let j = self.get("user.getLovedTracks", vec![("limit".into(), "200".into()), ("page".into(), page.to_string())], 30)?;
            let b = &j["lovedtracks"];
            let tracks = maps(b.get("track"));
            if all {
                return Ok(int(b["@attr"].get("total")).unwrap_or(tracks.len() as i64));
            }
            let mut past = false;
            for t in &tracks {
                let at = int(t.get("date").and_then(|d| d.get("uts"))).unwrap_or(0);
                if at < from {
                    past = true;
                    break;
                }
                if at < to {
                    n += 1;
                }
            }
            if past || page >= int(b["@attr"].get("totalPages")).unwrap_or(1) {
                break;
            }
        }
        Ok(n)
    }

    /// How long a track is on average: the plays-weighted mean of the lengths Last.fm knows of the top 200 of all time.
    pub fn average_track_seconds(&self) -> Result<Option<f64>, FmError> {
        let p = vec![("period".into(), "overall".into()), ("limit".into(), "200".into())];
        let j = self.get("user.getTopTracks", p, 30)?;
        let (mut plays, mut secs) = (0i64, 0.0);
        for t in maps(j["toptracks"].get("track")) {
            let (d, n) = (int(t.get("duration")).unwrap_or(0), int(t.get("playcount")).unwrap_or(0));
            if d > 0 && n > 0 {
                plays += n;
                secs += (d * n) as f64;
            }
        }
        Ok(if plays == 0 { None } else { Some(secs / plays as f64) })
    }

    /// Reads every scrobble between [start] and [end], 200 to a page and three pages at a time, and counts when they were
    /// made. [progress] hears the pages done of how many; [cancelled] stops it (it then fails with -3).
    pub fn scan(&self, start: i64, end: i64, progress: &(dyn Fn(usize, usize) + Sync), cancelled: &(dyn Fn() -> bool + Sync)) -> Result<Scan, FmError> {
        let b = Mutex::new(ScanBuilder::default());
        let read = |n: usize| -> Result<i64, FmError> {
            let p = vec![
                ("from".into(), start.to_string()),
                ("to".into(), end.to_string()),
                ("limit".into(), "200".into()),
                ("page".into(), n.to_string()),
            ];
            let j = retry(|| self.get("user.getRecentTracks", p.clone(), 30), 2000, 5, cancelled)?;
            let mut g = b.lock().unwrap();
            for t in maps(j["recenttracks"].get("track")) {
                if t.get("@attr").and_then(|a| a.get("nowplaying")).and_then(Value::as_str) == Some("true") {
                    continue;
                }
                if let Some(ts) = int(t.get("date").and_then(|d| d.get("uts"))) {
                    g.add(ts);
                }
            }
            Ok(int(j["recenttracks"]["@attr"].get("totalPages")).unwrap_or(1).max(1))
        };
        let pages = read(1)? as usize;
        let done = AtomicUsize::new(1);
        progress(1, pages);
        par(pages - 1, 3, |i| {
            if cancelled() {
                return Err(FmError::new(-3, "Cancelled"));
            }
            read(i + 2)?;
            progress(done.fetch_add(1, Ordering::SeqCst) + 1, pages);
            Ok(())
        })?;
        if cancelled() {
            return Err(FmError::new(-3, "Cancelled"));
        }
        Ok(b.into_inner().unwrap().build(super::model::now_ms()))
    }

    /// The tags of an artist, each with how strongly it is tied to it.
    pub fn artist_tags(&self, artist: &str) -> Result<Vec<Tag>, FmError> {
        let p = vec![("artist".into(), artist.into()), ("autocorrect".into(), "1".into())];
        let j = lastfm::call_for(&self.base, &self.keys, "artist.getTopTags", p, false, false, 20)?;
        Ok(parse_top_tags(&j))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn row(rank: i64, name: &str, artist: &str, plays: i64) -> ChartRow {
        ChartRow { rank, name: name.into(), artist: artist.into(), playcount: plays, ..Default::default() }
    }

    #[test]
    fn periods_have_their_slices() {
        let now = mk(2026, 10, 16) + 15 * 3600;
        let n = |p: &str| Span::new(p, "", "").slices(now, None);
        assert_eq!(n("week").len(), 7);
        assert_eq!(n("month").len(), 10);
        assert_eq!(n("quarter").len(), 13);
        assert_eq!(n("half").len(), 13);
        // the last slice runs to the end of today, the slices follow one another
        let w = n("week");
        assert_eq!(w[6].1, mk(2026, 10, 17));
        assert!(w.windows(2).all(|p| p[0].1 == p[1].0));
        // a year: 13 calendar months, the first and last cut to it
        let y = n("year");
        assert_eq!(y.len(), 13);
        assert_eq!(y[0].0, mk(2025, 10, 17));
        assert_eq!(y[12], (mk(2026, 10, 1), mk(2026, 10, 17)));
        // all time from the account's year, at most 15
        let o = Span::new("overall", "", "").slices(now, Some(mk(2019, 5, 2)));
        assert_eq!(o.len(), 8);
        assert_eq!(o[0].0, mk(2019, 1, 1));
        assert_eq!(Span::new("overall", "", "").slices(now, Some(mk(1990, 1, 1))).len(), 15);
    }

    #[test]
    fn custom_ranges_pick_their_slices() {
        let c = |f: &str, t: &str| Span::new("custom", f, t);
        assert_eq!(c("2026-10-01", "2026-10-14").slices(0, None).len(), 14);
        let s = c("2026-07-01", "2026-09-30").slices(0, None); // 92 days, 8 a bar
        assert_eq!(s.len(), 12);
        assert_eq!(s[11].1, mk(2026, 10, 1));
        let m = c("2026-01-15", "2026-10-14").slices(0, None);
        assert_eq!(m.len(), 10);
        assert_eq!(m[0], (mk(2026, 1, 15), mk(2026, 2, 1)));
        assert_eq!(c("2023-02-01", "2026-01-31").slices(0, None).len(), 13);
        assert_eq!(c("2001-01-01", "2026-12-31").slices(0, None).len(), 15);
        let k = c("2026-10-01", "2026-10-14");
        assert_eq!(k.key(), "custom:2026-10-01:2026-10-14");
        assert_eq!(k.range(0, None), (mk(2026, 10, 1), mk(2026, 10, 15)));
        assert_eq!(k.previous(0), Some((mk(2026, 9, 17), mk(2026, 10, 1))));
        assert_eq!(Span::new("custom", "2026-10-01", ""), Span::new("month", "", ""));
    }

    #[test]
    fn the_period_before_has_matching_slices() {
        let now = mk(2026, 10, 16) + 3600;
        let w = Span::new("week", "", "");
        let b = w.previous_slices(now, None).unwrap();
        assert_eq!(b[0].0, mk(2026, 10, 3));
        assert_eq!(b[6].1, mk(2026, 10, 10));
        let y = Span::new("year", "", "").previous_slices(now, None).unwrap();
        assert_eq!(y[12], (mk(2025, 10, 1), mk(2025, 10, 17)));
        assert!(Span::new("overall", "", "").previous_slices(now, None).is_none());
    }

    #[test]
    fn charts_read_compare_and_merge() {
        let j = json!({"toptracks": {"track": [
            {"name": "A", "artist": {"name": "X"}, "playcount": "9", "@attr": {"rank": "1"}},
            {"name": "B", "artist": {"#text": "Y"}, "playcount": "4", "@attr": {"rank": "2"}}
        ], "@attr": {"total": "120"}}});
        let rows = parse_chart("tracks", &j);
        assert_eq!(rows[1], row(2, "B", "Y", 4));
        assert_eq!(parse_total("tracks", &j), Some(120));
        let one = json!({"weeklyartistchart": {"artist": {"name": "Solo", "playcount": "3"}}});
        assert_eq!(parse_chart("artists", &one), vec![row(1, "Solo", "", 3)]);

        let prev = vec![row(1, "B", "Y", 9), row(2, "C", "Z", 1)];
        let c = compare("tracks", rows.clone(), &prev, false);
        assert!(c[0].is_new && c[0].change.is_none());
        assert_eq!(c[1].change, Some(-1));
        let t = compare("tracks", rows, &prev, true);
        assert!(!t[0].is_new && t[0].change.is_none());

        let m = merge("artists", vec![vec![row(1, "x", "", 2), row(2, "Y", "", 1)], vec![row(1, "y", "", 5)]]);
        assert_eq!(m, vec![row(1, "Y", "", 6), row(2, "x", "", 2)]);
    }

    #[test]
    fn tags_are_weighed_by_plays() {
        let t = |n: &str, c: i64| Tag { name: n.into(), count: c };
        let w = weigh_tags(
            &[
                (100, vec![t("seen live", 100), t("Rock", 100), t("indie", 50), t("weak", 10)]),
                (10, vec![t("rock", 100), t("Pop", 100)]),
            ],
            40,
        );
        assert_eq!(w, vec![t("Rock", 110), t("indie", 50), t("Pop", 10)]);
        let j = json!({"toptags": {"tag": [{"name": "rock", "count": 100}, {"name": "", "count": 3}]}});
        assert_eq!(parse_top_tags(&j), vec![t("rock", 100)]);
    }

    #[test]
    fn work_runs_in_parallel_and_stops_on_failure() {
        assert_eq!(par(5, 3, |i| Ok(i * 2)).unwrap(), vec![0, 2, 4, 6, 8]);
        assert_eq!(par(5, 3, |i| if i == 2 { Err(FmError::new(6, "no")) } else { Ok(i) }).unwrap_err().code, 6);
        let mut n = 0;
        let r: Result<(), FmError> = retry(|| { n += 1; Err(FmError::new(11, "busy")) }, 1, 3, &|| false);
        assert!(r.is_err());
        assert_eq!(n, 3);
    }
}

// The Charts page's data: the user's top artists, albums and tracks of a period, how far each moved since the period
// before, the listens per slice of the period, and the genres of the music played. All of it comes from the statistics
// ListenBrainz calculates (stats/user/{user}/…), which only know its own periods: the current week, month and year, the
// last ones, and all time. Times are Unix seconds.
use super::listenbrainz::{cover_url, int, Conn, LbError};
use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const KINDS: [&str; 3] = ["artists", "albums", "tracks"];

/// How many rows of a chart are read (ListenBrainz sends at most a thousand to a call).
pub const TOP: usize = 100;

// ───────────── the period ─────────────

/// The time the page shows: one of ListenBrainz's periods.
#[derive(Clone, Debug, PartialEq)]
pub struct Span {
    pub period: String,
}

/// (name, label, ListenBrainz's range, the range of the period before). The current week, month and year are compared
/// with the whole one before; ListenBrainz keeps no second-last ones, so those and all time have nothing to compare with.
pub const PERIODS: [(&str, &str, &str, Option<&str>); 7] = [
    ("week", "This week", "this_week", Some("week")),
    ("month", "This month", "this_month", Some("month")),
    ("year", "This year", "this_year", Some("year")),
    ("last_week", "Last week", "week", None),
    ("last_month", "Last month", "month", None),
    ("last_year", "Last year", "year", None),
    ("overall", "All time", "all_time", None),
];

impl Span {
    /// The period as chosen; one that is not (any more) offered is this month.
    pub fn new(period: &str) -> Span {
        let p = if PERIODS.iter().any(|p| p.0 == period) { period } else { "month" };
        Span { period: p.into() }
    }
    fn row(&self) -> &'static (&'static str, &'static str, &'static str, Option<&'static str>) {
        PERIODS.iter().find(|p| p.0 == self.period).unwrap_or(&PERIODS[1])
    }
    /// Names the span in caches.
    pub fn key(&self) -> String {
        self.period.clone()
    }
    /// ListenBrainz's name for the period (the `range` of the stats calls).
    pub fn range(&self) -> &'static str {
        self.row().2
    }
    /// ListenBrainz's name for the period before; None when it has no such.
    pub fn previous(&self) -> Option<&'static str> {
        self.row().3
    }
    pub fn label(&self) -> &'static str {
        self.row().1
    }
}

/// The local midnight of the calendar day [secs] falls on in UTC, which is how ListenBrainz cuts its slices: a bar for
/// January 2026 is shown as January 2026 wherever the user is.
pub fn calendar_midnight(secs: i64) -> i64 {
    let t = secs as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::gmtime_r(&t, &mut tm) };
    tm.tm_hour = 0;
    tm.tm_min = 0;
    tm.tm_sec = 0;
    tm.tm_isdst = -1;
    unsafe { libc::mktime(&mut tm) as i64 }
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
    /// An artist's MusicBrainz id, which its details are looked up by.
    pub mbid: Option<String>,
    /// Places gained since the period before (negative: lost). None: not compared, or new.
    pub change: Option<i64>,
    pub is_new: bool,
}

/// A chart as the page shows it.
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

/// The endpoint, the list in its reply, the name field and the count field of a kind of chart.
fn shape(kind: &str) -> (&'static str, &'static str, &'static str, &'static str) {
    match kind {
        "artists" => ("artists", "artists", "artist_name", "total_artist_count"),
        "albums" => ("release-groups", "release_groups", "release_group_name", "total_release_group_count"),
        _ => ("recordings", "recordings", "track_name", "total_recording_count"),
    }
}

/// The rows of a stats reply and how many there are in all; [offset] is where its list starts.
pub fn parse_chart(kind: &str, reply: &Value) -> (Vec<ChartRow>, Option<i64>) {
    let (_, list, name, total) = shape(kind);
    let p = &reply["payload"];
    let offset = int(p.get("offset")).unwrap_or(0);
    let mut out: Vec<ChartRow> = Vec::new();
    for t in p[list].as_array().into_iter().flatten() {
        let n = t.get(name).and_then(Value::as_str).unwrap_or_default();
        if n.is_empty() {
            continue;
        }
        out.push(ChartRow {
            rank: offset + out.len() as i64 + 1,
            name: n.into(),
            artist: if kind == "artists" { String::new() } else { t.get("artist_name").and_then(Value::as_str).unwrap_or_default().into() },
            playcount: int(t.get("listen_count")).unwrap_or(0),
            image: if kind == "artists" { None } else { cover_url(t.get("caa_release_mbid").and_then(Value::as_str), int(t.get("caa_id"))) },
            mbid: if kind == "artists" { t.get("artist_mbid").and_then(Value::as_str).map(String::from) } else { None },
            ..Default::default()
        });
    }
    (out, int(p.get(total)))
}

/// Tells a row apart across two charts of the same kind.
pub fn chart_key(kind: &str, r: &ChartRow) -> String {
    if kind == "artists" {
        r.name.to_lowercase()
    } else {
        format!("{}\t{}", r.artist, r.name).to_lowercase()
    }
}

/// [current] with how far each row moved since [previous] (the chart of the period before). A row that was not in it is
/// new, unless that chart was [truncated] at what is read: then it gets no arrow.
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

// ───────────── the listening graph ─────────────

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Graph {
    /// [from, to, listens] of each slice, oldest first; `to` is the start of the next slice.
    pub bars: Vec<(i64, i64, i64)>,
    /// When it was counted (ms).
    pub at: i64,
    /// The listens of the period before (None: it has none to compare with).
    #[serde(rename = "previousTotal")]
    pub previous_total: Option<i64>,
    /// The listens of the slice of the period before that matches each bar, when both have as many slices.
    #[serde(rename = "prev")]
    pub previous: Option<Vec<i64>>,
}

impl Graph {
    pub fn total(&self) -> i64 {
        self.bars.iter().map(|b| b.2).sum()
    }
}

/// The slices of stats/user/{u}/listening-activity.
pub fn parse_activity(reply: &Value) -> Vec<(i64, i64, i64)> {
    reply["payload"]["listening_activity"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            let (from, to) = (int(b.get("from_ts"))?, int(b.get("to_ts"))?);
            Some((calendar_midnight(from), calendar_midnight(to + 1), int(b.get("listen_count")).unwrap_or(0)))
        })
        .collect()
}

// ───────────── genres ─────────────

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Tag {
    pub name: String,
    pub count: i64,
}

/// The genres of a period with the listens each had, most first, at most [limit]: the sum over the hours of
/// stats/user/{u}/genre-activity.
pub fn parse_genres(reply: &Value, limit: usize) -> Vec<Tag> {
    let mut sum: std::collections::HashMap<String, i64> = std::collections::HashMap::new();
    for g in reply["payload"]["genre_activity"].as_array().into_iter().flatten() {
        if let Some(n) = g.get("genre").and_then(Value::as_str).filter(|n| !n.is_empty()) {
            *sum.entry(n.to_string()).or_insert(0) += int(g.get("listen_count")).unwrap_or(0);
        }
    }
    let mut out: Vec<Tag> = sum.into_iter().filter(|(_, c)| *c > 0).map(|(name, count)| Tag { name, count }).collect();
    out.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.cmp(&b.name)));
    out.truncate(limit);
    out
}

// ───────────── asking ListenBrainz ─────────────

/// Runs [f] again (after [wait_ms], then twice as long …) while ListenBrainz fails for a moment, up to [tries] times in
/// all; [stop] gives up at once.
pub fn retry<T>(mut f: impl FnMut() -> Result<T, LbError>, wait_ms: u64, tries: u32, stop: &dyn Fn() -> bool) -> Result<T, LbError> {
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

/// The user's statistics, asked for on the calling thread.
pub struct Client {
    pub conn: Conn,
    pub user: String,
}

impl Client {
    pub(crate) fn stats(&self, what: &str, range: &str, extra: &[(&str, String)]) -> Result<Value, LbError> {
        let mut q = vec![("range", range.to_string())];
        q.extend(extra.iter().cloned());
        self.conn.get_for(&format!("stats/user/{}/{what}", super::listenbrainz::segment(&self.user)), &q, 30)
    }

    /// The [limit] most played of a range, and how many there are in all.
    pub fn top_chart(&self, kind: &str, range: &str, limit: usize) -> Result<(Vec<ChartRow>, i64), LbError> {
        let j = self.stats(shape(kind).0, range, &[("count", limit.min(1000).to_string())])?;
        let (rows, total) = parse_chart(kind, &j);
        let total = total.unwrap_or(rows.len() as i64);
        Ok((rows, total))
    }

    /// The chart of the span, compared with the period before when ListenBrainz has one (a failed comparison only means
    /// no arrows).
    pub fn chart(&self, kind: &str, span: &Span, now: i64) -> Result<ChartData, LbError> {
        let (mut rows, unique) = self.top_chart(kind, span.range(), TOP)?;
        let (mut compared, mut previous_unique) = (false, None);
        if let (Some(before), false) = (span.previous(), rows.is_empty()) {
            match self.top_chart(kind, before, TOP) {
                Ok((prev, total)) if !prev.is_empty() => {
                    rows = compare(kind, rows, &prev, total as usize > prev.len());
                    compared = true;
                    previous_unique = Some(total);
                }
                Ok(_) => {}
                Err(e) => eprintln!("ListenBrainz: no comparison for {kind}: {e}"),
            }
        }
        Ok(ChartData { rows, at: now * 1000, compared, unique: Some(unique), previous_unique })
    }

    /// The listening activity of a range: its slices.
    pub fn activity(&self, range: &str) -> Result<Vec<(i64, i64, i64)>, LbError> {
        Ok(parse_activity(&self.stats("listening-activity", range, &[])?))
    }

    /// The listens per slice of [span], with the total of the period before (and its slices, when they match).
    pub fn graph(&self, span: &Span, now: i64) -> Result<Graph, LbError> {
        let bars = self.activity(span.range())?;
        let (mut previous_total, mut previous) = (None, None);
        if let Some(before) = span.previous() {
            match self.activity(before) {
                Ok(p) => {
                    previous_total = Some(p.iter().map(|b| b.2).sum());
                    previous = Some(p.iter().map(|b| b.2).collect::<Vec<_>>()).filter(|p| p.len() == bars.len());
                }
                Err(e) => eprintln!("ListenBrainz: no count for the period before: {e}"),
            }
        }
        Ok(Graph { bars, at: now * 1000, previous_total, previous })
    }

    /// The genres of the music played in the span, with the listens of each.
    pub fn genres(&self, span: &Span) -> Result<Vec<Tag>, LbError> {
        Ok(parse_genres(&self.stats("genre-activity", span.range(), &[])?, 40))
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
    fn periods_map_to_listenbrainz_ranges() {
        assert_eq!(Span::new("week").range(), "this_week");
        assert_eq!(Span::new("week").previous(), Some("week"));
        assert_eq!(Span::new("last_year").range(), "year");
        assert_eq!(Span::new("last_year").previous(), None);
        assert_eq!(Span::new("overall").range(), "all_time");
        // what the Last.fm version offered and this one does not
        for gone in ["quarter", "half", "custom", ""] {
            assert_eq!(Span::new(gone).period, "month");
        }
    }

    #[test]
    fn charts_read_compare_and_count() {
        let reply = json!({"payload": {"offset": 0, "total_recording_count": 250, "recordings": [
            {"track_name": "One", "artist_name": "A", "listen_count": 9, "caa_id": 5, "caa_release_mbid": "m"},
            {"track_name": "", "artist_name": "A", "listen_count": 1},
            {"track_name": "Two", "artist_name": "B", "listen_count": 4}]}});
        let (rows, total) = parse_chart("tracks", &reply);
        assert_eq!((rows.len(), total), (2, Some(250)));
        assert_eq!((rows[1].rank, rows[1].artist.as_str(), rows[0].image.is_some(), rows[1].image.is_none()), (2, "B", true, true));
        let (artists, _) = parse_chart("artists", &json!({"payload": {"offset": 100, "artists": [{"artist_name": "X", "listen_count": 3}]}}));
        assert_eq!((artists[0].rank, artists[0].artist.as_str()), (101, ""));

        let before = vec![row(1, "Two", "B", 8), row(2, "Gone", "C", 5)];
        let now = compare("tracks", rows.clone(), &before, false);
        assert_eq!((now[0].is_new, now[0].change), (true, None));
        assert_eq!((now[1].is_new, now[1].change), (false, Some(-1)));
        let cut = compare("tracks", rows, &before, true);
        assert_eq!((cut[0].is_new, cut[0].change), (false, None));
    }

    #[test]
    fn activity_slices_are_calendar_days_and_end_where_the_next_starts() {
        let r = json!({"payload": {"listening_activity": [
            {"from_ts": 1704067200, "to_ts": 1706745599, "listen_count": 7, "time_range": "January 2024"},
            {"from_ts": 1706745600, "to_ts": 1709251199, "listen_count": 3, "time_range": "February 2024"}]}});
        let bars = parse_activity(&r);
        assert_eq!(bars.iter().map(|b| b.2).collect::<Vec<_>>(), vec![7, 3]);
        assert_eq!(bars[0].1, bars[1].0);
        let total: i64 = bars.iter().map(|b| b.2).sum();
        assert_eq!(Graph { bars, ..Default::default() }.total(), total);
    }

    #[test]
    fn genres_are_summed_over_the_hours() {
        let r = json!({"payload": {"genre_activity": [
            {"genre": "rock", "hour": 1, "listen_count": 5}, {"genre": "rock", "hour": 2, "listen_count": 6},
            {"genre": "ambient", "hour": 3, "listen_count": 20}, {"genre": "pop", "hour": 3, "listen_count": 0}]}});
        let t = parse_genres(&r, 10);
        assert_eq!(t, vec![Tag { name: "ambient".into(), count: 20 }, Tag { name: "rock".into(), count: 11 }]);
        assert_eq!(parse_genres(&r, 1).len(), 1);
    }

    #[test]
    fn momentary_failures_are_retried_and_the_others_are_not() {
        let mut n = 0;
        let r = retry(|| { n += 1; if n < 3 { Err(LbError::new(429, "slow down")) } else { Ok(n) } }, 1, 5, &|| false);
        assert_eq!(r.unwrap(), 3);
        assert_eq!(retry(|| Err::<(), _>(LbError::new(401, "no")), 1, 5, &|| false).unwrap_err().code, 401);
    }
}

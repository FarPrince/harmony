// The report of the Charts page's period, as the Flutter version's ReportController: built from what the Last.fm API can
// tell, one part after the other (each shows as soon as it is there), then the rest at once; reading every scrobble (for
// the weekday chart, the listening clock, streaks and the daily grid) starts by itself unless it would take more than
// 250 requests. Kept on disk per period (lastfm_report.json, as the Flutter version) for three hours, or for a month for a
// range that ended before today.
use super::charts::tags_of;
use super::{App, Post};
use crate::core::charts::{self, chart_key, ChartRow, Client, Graph, Span, KINDS};
use crate::core::lastfm::{FmEntry, FmError};
use crate::core::model::{fmt_when, now_ms};
use crate::core::report::{self, ReportData};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

const CACHE_VERSION: i64 = 2;
const MAX_AGE_MS: i64 = 3 * 3600 * 1000;
const AUTO_SCAN_PAGES: i64 = 250;

#[derive(Default)]
pub struct ReportState {
    user: String,
    read: bool,
    reports: HashMap<String, ReportData>,
    errors: HashMap<String, Vec<String>>,
    /// The periods being built, and the parts on their way (the first is named on the page).
    loading: HashSet<String>,
    running: Vec<String>,
    /// How often everything was played in all, per kind (chart key → plays), read once in twelve hours.
    overall: Arc<Mutex<HashMap<String, (i64, HashMap<String, i64>)>>>,
    avg_seconds: Arc<Mutex<Option<f64>>>,
    /// Reading every scrobble: requests done of how many, why it stopped, and the periods it was stopped for.
    scanning: bool,
    scan_done: usize,
    scan_pages: usize,
    scan_error: Option<String>,
    cancel: Arc<AtomicBool>,
    declined: HashSet<String>,
    /// The rows with what the library has for them, per kind and rows.
    local: HashMap<String, (u64, Value)>,
}

/// Hands the parts of one period's report to the UI thread, for the account it is made for.
#[derive(Clone)]
struct Sink {
    post: Post,
    user: String,
    key: String,
    failed: Arc<AtomicBool>,
}

impl Sink {
    fn run(&self, f: impl FnOnce(&mut App) + Send + 'static) {
        let user = self.user.clone();
        (self.post)(Box::new(move |a: &mut App| {
            if a.report.user == user {
                f(a);
                a.charts_rev += 1;
            }
        }));
    }
    fn set(&self, f: impl FnOnce(&mut ReportData) + Send + 'static) {
        let key = self.key.clone();
        self.run(move |a| {
            if let Some(rd) = a.report.reports.get_mut(&key) {
                f(rd);
            }
        });
    }
    /// Runs one part (asked again when Last.fm fails for a moment); a failure is noted and the rest goes on.
    fn step<T>(&self, what: &str, f: impl FnMut() -> Result<T, FmError>) -> Option<T> {
        let w = what.to_string();
        self.run(move |a| a.report.running.push(w));
        let r = charts::retry(f, 2000, 3, &|| false);
        let (w, key) = (what.to_string(), self.key.clone());
        let err = r.as_ref().err().map(|e| format!("{what}: {}", e.message));
        if let Some(e) = &err {
            eprintln!("Last.fm: report, {e}");
            self.failed.store(true, Ordering::SeqCst);
        }
        self.run(move |a| {
            if let Some(i) = a.report.running.iter().position(|x| *x == w) {
                a.report.running.remove(i);
            }
            if let Some(e) = err {
                a.report.errors.entry(key).or_default().push(e);
            }
        });
        r.ok()
    }
}

impl App {
    fn report_check_user(&mut self) {
        let u = self.fm_user();
        if self.report.read && self.report.user == u {
            return;
        }
        self.report = ReportState { user: u.clone(), read: true, ..Default::default() };
        let Some(j) = self.lib.store.read("lastfm_report") else { return };
        if u.is_empty() || j["v"].as_i64() != Some(CACHE_VERSION) || j["user"].as_str() != Some(u.as_str()) {
            return;
        }
        for (k, v) in j["spans"].as_object().into_iter().flatten() {
            if let Ok(rd) = serde_json::from_value(v.clone()) {
                self.report.reports.insert(k.clone(), rd);
            }
        }
    }

    /// Saves the reports, keeping the last 12 custom ranges.
    fn report_save(&mut self) {
        let mut custom: Vec<(i64, String)> =
            self.report.reports.iter().filter(|(k, _)| k.starts_with("custom:")).map(|(k, r)| (r.at, k.clone())).collect();
        custom.sort();
        for (_, k) in custom.iter().take(custom.len().saturating_sub(12)) {
            self.report.reports.remove(k);
        }
        let doc = json!({ "v": CACHE_VERSION, "user": self.report.user, "spans": self.report.reports });
        self.lib.store.write("lastfm_report", &doc);
    }

    /// The first and last moment of [span], the end cut to now.
    fn report_range(&self, span: &Span, now: i64) -> (i64, i64) {
        let (s, e) = span.range(now, self.fm_stats.as_ref().and_then(|s| s["registered"].as_i64()));
        (s, e.min(now))
    }
    /// How long the period is in days (what "a day" figures are counted over), and how many calendar days it touches
    /// (what the days with scrobbles are counted against).
    fn report_days(&self, span: &Span) -> (i64, i64) {
        let (s, e) = self.report_range(span, now_ms() / 1000);
        let days = ((e - s) as f64 / 86400.0).ceil().max(1.0) as i64;
        let cal = (charts::day_number(if e > s { e - 1 } else { s }) - charts::day_number(s) + 1).max(1);
        (days, cal)
    }
    /// How many requests reading every scrobble of the period and of the one before takes (200 to a request).
    fn report_scan_pages(&self, span: &Span) -> Option<i64> {
        let rd = self.report.reports.get(&span.key())?;
        let n = rd.scrobbles?;
        let pages = |c: i64| ((c + 199) / 200).max(1);
        let before = if span.period == "overall" { 0 } else { rd.previous_scrobbles.unwrap_or(n) };
        Some(pages(n) + if before == 0 { 0 } else { pages(before) })
    }
    /// Whether a report built at [at] is still good.
    fn report_good(&self, span: &Span, at: i64) -> bool {
        let today = {
            let (y, m, d) = charts::ymd(now_ms() / 1000);
            charts::mk(y, m, d)
        };
        let ended = span.is_custom() && span.range(0, None).1 < today;
        now_ms() - at < if ended { 30 * 24 * 3600 * 1000 } else { MAX_AGE_MS }
    }

    /// Builds the report of the period shown, unless it is good; [force] builds it again.
    pub fn report_load(&mut self, force: bool) {
        if !self.fm_connected() || self.fm_user().is_empty() {
            return;
        }
        self.report_check_user();
        let span = self.charts_span();
        let key = span.key();
        if force {
            self.report.declined.remove(&key);
        }
        if let Some(rd) = self.report.reports.get(&key) {
            if !force && rd.complete && rd.scrobbles.is_some() && self.report_good(&span, rd.at) {
                // the figures are good; the scrobbles may still be left to read
                if rd.scan.is_none() {
                    self.report_maybe_scan(&span);
                }
                return;
            }
        }
        if !self.report.loading.insert(key.clone()) {
            return;
        }
        let mut rd = self.report.reports.remove(&key).unwrap_or_default();
        // what was read of the scrobbles is as old as the report: when it is built again, so is that
        if force || rd.scan.as_ref().is_some_and(|s| !self.report_good(&span, s.at)) {
            rd.scan = None;
            rd.previous_scan = None;
        }
        self.report.reports.insert(key.clone(), rd);
        self.report.errors.insert(key.clone(), vec![]);
        self.charts_rev += 1;
        let sink = Sink { post: self.post.clone(), user: self.report.user.clone(), key, failed: Default::default() };
        let c = self.fm_client();
        let now = now_ms() / 1000;
        let range = self.report_range(&span, now);
        let since = self.fm_stats.as_ref().and_then(|s| s["registered"].as_i64());
        let (overall, avg, tags) = (self.report.overall.clone(), self.report.avg_seconds.clone(), self.charts.artist_tags.clone());
        std::thread::spawn(move || build(sink, c, span, now, range, since, overall, avg, tags));
    }

    /// Starts reading every scrobble of the period when that is not too long and was not stopped.
    fn report_maybe_scan(&mut self, span: &Span) {
        if self.report.scanning || self.report.declined.contains(&span.key()) {
            return;
        }
        if self.report_scan_pages(span).is_some_and(|p| p <= AUTO_SCAN_PAGES) {
            self.report_scan();
        }
    }

    /// Reads every scrobble of the period and of the one before, to count them by weekday, hour and day.
    pub fn report_scan(&mut self) {
        if self.report.scanning || !self.fm_connected() {
            return;
        }
        self.report_check_user();
        let span = self.charts_span();
        let key = span.key();
        let now = now_ms() / 1000;
        let (start, end) = self.report_range(&span, now);
        let prev = span.previous(now);
        let rd = self.report.reports.entry(key.clone()).or_default();
        let before = if prev.is_some() { (rd.previous_scrobbles.or(rd.scrobbles).unwrap_or(0) + 199) / 200 } else { 0 } as usize;
        self.report.scanning = true;
        self.report.scan_done = 0;
        self.report.scan_pages = self.report_scan_pages(&span).unwrap_or(0) as usize;
        self.report.scan_error = None;
        self.report.cancel = Default::default();
        self.charts_rev += 1;
        let sink = Sink { post: self.post.clone(), user: self.report.user.clone(), key: key.clone(), failed: Default::default() };
        let (c, cancel) = (self.fm_client(), self.report.cancel.clone());
        std::thread::spawn(move || {
            // the page hears of the pages read a few times a second at most, and always of the last
            let told = Mutex::new(0i64);
            let tell = |done: usize, pages: usize| {
                let mut t = told.lock().unwrap();
                if done < pages && now_ms() - *t < 200 {
                    return;
                }
                *t = now_ms();
                sink.run(move |a| {
                    a.report.scan_done = done;
                    a.report.scan_pages = pages;
                });
            };
            let stop = || cancel.load(Ordering::SeqCst);
            let first_done = Mutex::new(0usize);
            let r = c.scan(start, end, &|d, p| {
                *first_done.lock().unwrap() = d;
                tell(d, p + before)
            }, &stop)
            .and_then(|s| {
                sink.set(move |rd| rd.scan = Some(s));
                match prev {
                    // the second reading goes on from where the first stopped
                    Some((a, b)) => {
                        let base = *first_done.lock().unwrap();
                        c.scan(a, b, &|d, p| tell(base + d, base + p), &stop).map(Some)
                    }
                    None => Ok(None),
                }
            });
            let key2 = key.clone();
            sink.run(move |a| {
                a.report.scanning = false;
                match r {
                    Ok(before) => {
                        if let Some(rd) = a.report.reports.get_mut(&key2) {
                            rd.previous_scan = before;
                        }
                        a.report_save();
                    }
                    Err(e) => {
                        if e.code != -3 {
                            a.report.scan_error = Some(e.message);
                        }
                        a.report.declined.insert(key2);
                    }
                }
            });
        });
    }

    pub fn report_cancel_scan(&mut self) {
        self.report.cancel.store(true, Ordering::SeqCst);
    }

    /// A row of the report with what the library has for it (see charts_rows).
    fn report_local(&mut self, kind: &str, rows: &[ChartRow]) -> Vec<Value> {
        let id = format!("{kind}\u{1}{}", rows.iter().map(|r| format!("{}\t{}", r.artist, r.name)).collect::<Vec<_>>().join("\u{1}"));
        if let Some((rev, v)) = self.report.local.get(&id) {
            if *rev == self.lib.rev {
                if let Value::Array(a) = v {
                    return a.clone();
                }
            }
        }
        let lib = &self.lib;
        let mut out: Vec<Value> = rows.iter().map(|r| json!(r)).collect();
        match kind {
            "tracks" => {
                let entries: Vec<FmEntry> =
                    rows.iter().map(|r| FmEntry { artist: r.artist.clone(), title: r.name.clone(), ..Default::default() }).collect();
                // the same song twice is listed once by history_items: match each on its own
                for (i, e) in entries.iter().enumerate() {
                    if let Some((_, Some(t))) = lib.history_items(std::slice::from_ref(e)).first() {
                        out[i]["track"] = json!(t);
                    }
                }
            }
            "albums" => {
                for (v, r) in out.iter_mut().zip(rows) {
                    if let Some(al) = lib.album_exactly(&r.artist, &r.name) {
                        v["album"] = json!(al.key);
                        v["track"] = json!(al.tracks.first());
                    }
                }
            }
            _ => {
                for (v, r) in out.iter_mut().zip(rows) {
                    if let Some(n) = lib.artist_named(&r.name) {
                        v["libArtist"] = json!(n);
                    }
                }
            }
        }
        self.report.local.insert(id, (self.lib.rev, Value::Array(out.clone())));
        out
    }

    /// What the report shows of the period chosen (JSON).
    pub fn report_json(&mut self) -> Value {
        self.report_check_user();
        let span = self.charts_span();
        let key = span.key();
        let (days, cal) = self.report_days(&span);
        let pages = self.report_scan_pages(&span);
        let rd = self.report.reports.get(&key).cloned().unwrap_or_default();
        let pct = |n: Option<i64>, b: Option<i64>| match (n, b) {
            (Some(n), Some(b)) if b != 0 => Some(((n - b) as f64 * 100.0 / b as f64).round() as i64),
            _ => None,
        };
        let mut kinds = serde_json::Map::new();
        for k in KINDS {
            let f = rd.kind(k);
            let rows = self.report_local(k, &f.rows);
            let top_new = f.top_new.as_ref().map(|r| self.report_local(k, std::slice::from_ref(r)).remove(0));
            kinds.insert(
                k.into(),
                json!({
                    "unique": f.unique,
                    "previousUnique": f.previous_unique,
                    "change": pct(f.unique, f.previous_unique),
                    "spark": f.spark,
                    "rows": rows,
                    "fresh": f.fresh,
                    "topNew": top_new,
                }),
            );
        }
        let scan = rd.scan.as_ref();
        let before = rd.previous_scan.as_ref();
        let listening = rd.scrobbles.zip(rd.avg_seconds).map(|(n, a)| n as f64 * a);
        let prev_listening = rd.previous_scrobbles.zip(rd.avg_seconds).map(|(n, a)| n as f64 * a);
        let per_day = rd.scrobbles.map(|n| n as f64 / days as f64);
        let prev_per_day = rd.previous_scrobbles.filter(|_| rd.graph.is_some()).map(|n| n as f64 / days as f64);
        let heat = scan.filter(|_| days <= 400).map(|s| {
            let now = now_ms() / 1000;
            let (a0, e0) = self.report_range(&span, now);
            let (a, b) = (charts::day_number(a0), charts::day_number(e0));
            let lead = (a + 3).rem_euclid(7); // 1970-01-01 was a Thursday: days since it, Monday first
            let m: HashMap<i64, i64> = s.days.iter().copied().collect();
            json!({ "a": a, "b": b, "lead": lead, "counts": (a..=b).map(|d| m.get(&d).copied().unwrap_or(0)).collect::<Vec<_>>() })
        });
        let g: Option<&Graph> = rd.graph.as_ref();
        let ch = &self.report;
        json!({
            "loading": ch.loading.contains(&key),
            "stage": ch.running.first(),
            "errors": ch.errors.get(&key).cloned().unwrap_or_default(),
            "days": days,
            "calendarDays": cal,
            "scrobbles": rd.scrobbles,
            "change": pct(rd.scrobbles, rd.previous_scrobbles),
            "graph": g.map(|g| json!({
                "bars": g.bars.iter().map(|b| json!({ "from": b.0, "to": b.1, "count": b.2 })).collect::<Vec<_>>(),
                "previous": g.previous,
            })),
            "kinds": kinds,
            "first": rd.first.as_ref().map(|e| json!({ "title": e.title, "artist": e.artist })),
            "word": rd.word,
            "wordCount": rd.word_count,
            "scanning": ch.scanning,
            "scanDone": ch.scan_done,
            "scanPages": ch.scan_pages,
            "scanError": ch.scan_error,
            "pages": pages,
            "scanAt": scan.map(|s| fmt_when(s.at, now_ms())),
            "scan": scan.map(|s| json!({
                "weekdays": s.weekdays,
                "prevWeekdays": before.map(|b| b.weekdays.clone()),
                "busiestWeekday": s.busiest_weekday(),
                "hours": s.hours,
                "busiestHour": s.busiest_hour(),
            })),
            "tags": rd.tags.as_ref().filter(|t| g.is_some_and(|g| t.slices() == g.bars.len())).map(|t| json!({ "names": t.names, "values": t.values })),
            "ratio": KINDS.iter().map(|k| (k.to_string(), json!({ "unique": rd.kind(k).unique, "previousUnique": rd.kind(k).previous_unique }))).collect::<serde_json::Map<_, _>>(),
            "fingerprint": rd.fingerprint(cal),
            "facts": {
                "listening": listening,
                "prevListening": prev_listening,
                "perDay": per_day.map(f64::round),
                "prevPerDay": prev_per_day.map(f64::round),
                "streak": scan.map(|s| s.longest_streak()),
                "prevStreak": before.map(|s| s.longest_streak()),
                "bestDay": scan.and_then(|s| s.busiest_day()),
                "prevBestDay": before.and_then(|s| s.busiest_day()).map(|b| b.1),
                "loved": rd.loved,
                "prevLoved": rd.previous_loved,
                "active": scan.map(|s| s.active_days()),
                "prevActive": before.map(|s| s.active_days()),
            },
            "heat": heat,
        })
    }
}

/// Builds one period's report on a thread of its own: what the top of the page shows first, one part after the other,
/// then the rest at once.
#[allow(clippy::too_many_arguments)]
fn build(
    sink: Sink,
    c: Client,
    span: Span,
    now: i64,
    (start, end): (i64, i64),
    since: Option<i64>,
    overall: Arc<Mutex<HashMap<String, (i64, HashMap<String, i64>)>>>,
    avg: Arc<Mutex<Option<f64>>>,
    artist_tags: super::charts::ArtistTags,
) {
    let prev = span.previous(now);
    let all_time = span.period == "overall";
    // "never played before" means nothing for all time; for a period that ended earlier the plays since count too
    let ends_earlier = span.is_custom() && end < now - 60;
    let counted = sink.step("scrobbles", || Ok((c.scrobbles_in(start, end)?, prev.map(|(a, b)| c.scrobbles_in(a, b)).transpose()?)));
    if let Some((n, p)) = counted {
        sink.set(move |rd| {
            rd.scrobbles = Some(n);
            rd.previous_scrobbles = p;
        });
    }
    let graph = sink.step("graph", || c.graph(&span, now, since, true));
    if let Some(g) = graph.clone() {
        sink.set(move |rd| rd.graph = Some(g));
    }
    let mut lists: HashMap<&str, Vec<ChartRow>> = HashMap::new();
    for kind in KINDS {
        let whole = sink.step(kind, || if span.is_custom() { c.full_chart(kind, start, end) } else { c.top_chart_all(kind, &span) });
        if let Some(rows) = whole {
            let (n, top, spark) = (rows.len() as i64, rows.iter().take(10).cloned().collect(), rows.iter().take(24).map(|r| r.playcount).collect());
            sink.set(move |rd| {
                let f = rd.kinds.entry(kind.to_string()).or_default();
                f.unique = Some(n);
                f.rows = top;
                f.spark = spark;
            });
            lists.insert(kind, rows);
        }
    }
    if let Some(t) = lists.get("tracks") {
        let w = report::common_title_word(t);
        sink.set(move |rd| {
            rd.word_count = w.as_ref().map_or(0, |w| w.1);
            rd.word = w.map(|w| w.0);
        });
    }
    // the scrobble count is in: reading every scrobble may start, alongside the rest
    sink.run(move |a| {
        let span = a.charts_span();
        a.report_maybe_scan(&span);
    });
    std::thread::scope(|s| {
        s.spawn(|| {
            let cached = *avg.lock().unwrap();
            let v = match cached {
                Some(v) => Some(Some(v)),
                None => sink.step("track length", || c.average_track_seconds()),
            };
            if let Some(v) = v {
                *avg.lock().unwrap() = v;
                sink.set(move |rd| rd.avg_seconds = v);
            }
        });
        s.spawn(|| {
            let r = sink.step("loved tracks", || {
                Ok((c.loved_between(start, end, all_time)?, prev.map(|(a, b)| c.loved_between(a, b, false)).transpose()?))
            });
            if let Some((n, p)) = r {
                sink.set(move |rd| {
                    rd.loved = Some(n);
                    rd.previous_loved = p;
                });
            }
        });
        s.spawn(|| {
            if let Some(e) = sink.step("first scrobble", || c.first_scrobble(start, end, counted.map(|x| x.0))) {
                sink.set(move |rd| rd.first = e);
            }
        });
        for kind in KINDS {
            // how many were played in the period before: the longest of the parts
            if let Some((a, b)) = prev {
                let sink = &sink;
                let c = &c;
                s.spawn(move || {
                    if let Some(n) = sink.step(&format!("{kind} in the period before"), || c.full_chart(kind, a, b).map(|r| r.len() as i64)) {
                        sink.set(move |rd| rd.kinds.entry(kind.to_string()).or_default().previous_unique = Some(n));
                    }
                });
            }
            if let (false, Some(cur)) = (all_time, lists.get(kind)) {
                let (sink, c, overall) = (&sink, &c, &overall);
                s.spawn(move || {
                    let r = sink.step(&format!("new {kind}"), || {
                        let all = plays_of_all_time(c, overall, kind)?;
                        let mut after = HashMap::new();
                        if ends_earlier {
                            for r in c.full_chart(kind, end, now)? {
                                after.insert(chart_key(kind, &r), r.playcount);
                            }
                        }
                        Ok(report::fresh_rows(kind, cur, &all, &after))
                    });
                    if let Some(fresh) = r {
                        sink.set(move |rd| {
                            let f = rd.kinds.entry(kind.to_string()).or_default();
                            f.fresh = Some(fresh.len() as i64);
                            f.top_new = fresh.into_iter().next();
                        });
                    }
                });
            }
        }
        s.spawn(|| {
            if let Some(t) = sink.step("tags", || tag_streams(&c, &artist_tags, graph.as_ref())) {
                sink.set(move |rd| rd.tags = t);
            }
        });
    });
    let failed = sink.failed.load(Ordering::SeqCst);
    let key = sink.key.clone();
    sink.run(move |a| {
        a.report.loading.remove(&key);
        if let Some(rd) = a.report.reports.get_mut(&key) {
            rd.at = now_ms();
            rd.complete = !failed;
        }
        a.report_save();
        a.charts_save(); // the artists' tags read for the tag streams
    });
}

/// How often everything was played in all ([chart_key] → plays), read once in twelve hours.
fn plays_of_all_time(c: &Client, cache: &Mutex<HashMap<String, (i64, HashMap<String, i64>)>>, kind: &str) -> Result<HashMap<String, i64>, FmError> {
    if let Some((at, m)) = cache.lock().unwrap().get(kind) {
        if now_ms() - at < 12 * 3600 * 1000 {
            return Ok(m.clone());
        }
    }
    let mut plays = HashMap::new();
    for r in c.top_chart_all(kind, &Span::new("overall", "", ""))? {
        plays.entry(chart_key(kind, &r)).or_insert(r.playcount);
    }
    cache.lock().unwrap().insert(kind.to_string(), (now_ms(), plays.clone()));
    Ok(plays)
}

/// The tags of the music in every slice of the graph: for each, the tags of its twenty most played artists, weighed by
/// the plays; three slices at a time.
fn tag_streams(c: &Client, artist_tags: &super::charts::ArtistTags, graph: Option<&Graph>) -> Result<Option<report::TagSeries>, FmError> {
    let Some(g) = graph.filter(|g| !g.bars.is_empty()) else { return Ok(None) };
    let per_slice = charts::par(g.bars.len(), 3, |i| {
        let (from, to, n) = g.bars[i];
        if n == 0 {
            return Ok(vec![]);
        }
        let artists = c.range_chart("artists", from, to)?;
        let weighed: Vec<(i64, Vec<charts::Tag>)> = artists
            .iter()
            .take(20)
            .filter_map(|a| tags_of(c, artist_tags, &a.name).map_err(|e| eprintln!("Last.fm: no tags for {}: {e}", a.name)).ok().map(|t| (a.playcount, t)))
            .collect();
        Ok(charts::weigh_tags(&weighed, 200))
    })?;
    let series = report::tag_series(&per_slice, 5, 40);
    Ok(if series.names.is_empty() { None } else { Some(series) })
}

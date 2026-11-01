// The Charts page, as the Flutter version's ChartsController: which view and period (or custom range) are shown, and
// what Last.fm said for each. The charts, the scrobble graph and the tag cloud are fetched apart, so a slow or failed one
// never holds up the others; every answer is kept (also on disk, in the files the Flutter version reads) and fetched again
// once it is older than ten minutes.
use super::App;
use crate::core::charts::{self, ChartData, Client, Graph, Span, Tag};
use crate::core::lastfm::FmEntry;
use crate::core::model::now_ms;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

const MAX_AGE_MS: i64 = 10 * 60 * 1000;
const TAGS_AGE_MS: i64 = 30 * 24 * 3600 * 1000;

/// An artist's tags (lower-cased name → when they were read, the top eight); the same for every account.
pub type ArtistTags = Arc<Mutex<HashMap<String, (i64, Vec<Tag>)>>>;

#[derive(Default)]
pub struct ChartsState {
    /// The account the cache belongs to.
    user: String,
    read: bool,
    charts: HashMap<String, ChartData>,
    graphs: HashMap<String, Graph>,
    tags: HashMap<String, (i64, Vec<Tag>)>,
    pub artist_tags: ArtistTags,
    /// What is being fetched ("chart:artists:month", "graph:month", "tags:month") and what failed, by the same keys.
    busy: HashSet<String>,
    errors: HashMap<String, String>,
    /// The artists' tags read of how many, while the cloud is made.
    tags_done: usize,
    tags_of: usize,
    /// The rows of a chart with what the library has for them, made once per chart and state of the library.
    local: HashMap<String, (u64, i64, Value)>,
}

fn fresh(at: Option<i64>) -> bool {
    at.is_some_and(|at| now_ms() - at < MAX_AGE_MS)
}

/// An artist's tags, from what was read in the last month or else from Last.fm (tried twice).
pub fn tags_of(c: &Client, cache: &ArtistTags, artist: &str) -> Result<Vec<Tag>, crate::core::lastfm::FmError> {
    let key = artist.to_lowercase();
    if let Some((at, t)) = cache.lock().unwrap().get(&key) {
        if now_ms() - at < TAGS_AGE_MS {
            return Ok(t.clone());
        }
    }
    let mut t = charts::retry(|| c.artist_tags(artist), 1000, 2, &|| false)?;
    t.truncate(8);
    cache.lock().unwrap().insert(key, (now_ms(), t.clone()));
    Ok(t)
}

/// Who a fetch hands its answer to: the UI thread, for the account it was made for.
struct Back {
    post: super::Post,
    user: String,
}

impl Back {
    /// Hands [r] to [keep] on the UI thread, unless the account changed meanwhile; a failure is shown under [busy].
    fn end<T: Send + 'static>(
        &self,
        busy: String,
        r: Result<T, crate::core::lastfm::FmError>,
        keep: impl FnOnce(&mut App, T) + Send + 'static,
    ) {
        let user = self.user.clone();
        (self.post)(Box::new(move |a: &mut App| {
            a.charts.busy.remove(&busy);
            if a.charts.user != user {
                return;
            }
            match r {
                Ok(v) => {
                    keep(a, v);
                    a.charts_save();
                }
                Err(e) => {
                    a.charts.errors.insert(busy, e.message);
                }
            }
            a.charts_rev += 1;
        }));
    }
}

impl App {
    fn back(&self) -> Back {
        Back { post: self.post.clone(), user: self.charts.user.clone() }
    }
    pub fn charts_mode(&self) -> String {
        let m = self.lib.cfg_str("charts.mode", "all");
        if ["all", "artists", "albums", "tracks", "report"].contains(&m.as_str()) { m } else { "all".into() }
    }
    pub fn charts_span(&self) -> Span {
        Span::new(&self.lib.cfg_str("charts.period", "month"), &self.lib.cfg_str("charts.from", ""), &self.lib.cfg_str("charts.to", ""))
    }
    /// The charts the page needs: the three, or the one on the whole page; the artists also for the tag cloud.
    fn charts_kinds(&self) -> Vec<&'static str> {
        match self.charts_mode().as_str() {
            "report" => vec![],
            "all" => vec!["tracks", "albums", "artists"],
            m => charts::KINDS.into_iter().filter(|k| *k == m || *k == "artists").collect(),
        }
    }
    pub fn fm_client(&self) -> Client {
        Client { base: App::fm_base().0, keys: self.fm_keys(), user: self.fm_user() }
    }
    fn fm_registered(&self) -> Option<i64> {
        self.fm_stats.as_ref().and_then(|s| s["registered"].as_i64())
    }

    /// Another account (or none) than the one the cache is for: forget it, and read what the disk has for this one.
    fn charts_check_user(&mut self) {
        let u = self.fm_user();
        if self.charts.read && self.charts.user == u {
            return;
        }
        let tags = self.charts.artist_tags.clone();
        let first = !self.charts.read;
        self.charts = ChartsState { user: u.clone(), read: true, artist_tags: tags, ..Default::default() };
        if first {
            if let Some(Value::Object(m)) = self.lib.store.read("lastfm_artist_tags") {
                let mut t = self.charts.artist_tags.lock().unwrap();
                for (k, v) in m {
                    let list: Vec<Tag> = serde_json::from_value(v["tags"].clone()).unwrap_or_default();
                    t.entry(k).or_insert((v["at"].as_i64().unwrap_or(0), list));
                }
            }
        }
        let Some(j) = self.lib.store.read("lastfm_charts") else { return };
        if u.is_empty() || j["user"].as_str() != Some(u.as_str()) {
            return;
        }
        let ch = &mut self.charts;
        for (k, v) in j["charts"].as_object().into_iter().flatten() {
            if let Ok(d) = serde_json::from_value(v.clone()) {
                ch.charts.insert(k.clone(), d);
            }
        }
        for (k, v) in j["graphs"].as_object().into_iter().flatten() {
            if let Ok(g) = serde_json::from_value(v.clone()) {
                ch.graphs.insert(k.clone(), g);
            }
        }
        for (k, v) in j["tags"].as_object().into_iter().flatten() {
            let list: Vec<Tag> = serde_json::from_value(v["list"].clone()).unwrap_or_default();
            ch.tags.insert(k.clone(), (v["at"].as_i64().unwrap_or(0), list));
        }
    }

    /// Saves the charts, graphs and clouds (keeping the last 12 custom ranges of each) and the artists' tags.
    pub(super) fn charts_save(&mut self) {
        fn trim<T>(m: &mut HashMap<String, T>, at: impl Fn(&T) -> i64) {
            let mut custom: Vec<(i64, String)> = m.iter().filter(|(k, _)| k.contains("custom:")).map(|(k, v)| (at(v), k.clone())).collect();
            custom.sort();
            for (_, k) in custom.iter().take(custom.len().saturating_sub(12)) {
                m.remove(k);
            }
        }
        let ch = &mut self.charts;
        trim(&mut ch.charts, |d| d.at);
        trim(&mut ch.graphs, |g| g.at);
        trim(&mut ch.tags, |t| t.0);
        let doc = json!({
            "user": ch.user,
            "charts": ch.charts,
            "graphs": ch.graphs,
            "tags": ch.tags.iter().map(|(k, (at, list))| (k.clone(), json!({ "at": at, "list": list }))).collect::<serde_json::Map<_, _>>(),
        });
        self.lib.store.write("lastfm_charts", &doc);
        let tags: serde_json::Map<String, Value> = ch
            .artist_tags
            .lock()
            .unwrap()
            .iter()
            .map(|(k, (at, t))| (k.clone(), json!({ "at": at, "tags": t })))
            .collect();
        self.lib.store.write("lastfm_artist_tags", &Value::Object(tags));
    }

    /// Changes the view ([mode]) or the period (empty: as it is) and loads what that needs.
    pub fn charts_select(&mut self, mode: &str, period: &str) {
        if !mode.is_empty() {
            self.cfg_set("charts.mode", json!(mode));
        }
        if !period.is_empty() {
            self.cfg_set("charts.period", json!(period));
        }
        self.charts.errors.clear();
        self.charts_rev += 1;
        self.charts_load(false);
    }

    /// Shows the days [from] to [to] ("2026-10-01"; either order).
    pub fn charts_custom(&mut self, from: &str, to: &str) {
        let (a, b) = if from <= to { (from, to) } else { (to, from) };
        if charts::parse_ymd(a).is_none() || charts::parse_ymd(b).is_none() {
            return;
        }
        self.cfg_set("charts.from", json!(a));
        self.cfg_set("charts.to", json!(b));
        self.charts_select("", "custom");
    }

    /// Loads what the page shows that is missing or stale; [force] fetches it all again.
    pub fn charts_load(&mut self, force: bool) {
        if !self.fm_connected() || self.fm_user().is_empty() {
            return;
        }
        self.charts_check_user();
        let span = self.charts_span();
        for k in self.charts_kinds() {
            self.charts_fetch_chart(k, &span, force);
        }
        if self.charts_mode() != "report" {
            self.charts_fetch_graph(&span, force);
            self.charts_fetch_tags(&span, force);
        } else {
            self.report_load(force);
        }
    }

    fn charts_begin(&mut self, busy: &str) -> bool {
        if !self.charts.busy.insert(busy.to_string()) {
            return false;
        }
        self.charts.errors.remove(busy);
        self.charts_rev += 1;
        true
    }

    fn charts_fetch_chart(&mut self, kind: &'static str, span: &Span, force: bool) {
        let key = format!("{kind}:{}", span.key());
        if !force && fresh(self.charts.charts.get(&key).map(|d| d.at)) {
            return;
        }
        let busy = format!("chart:{key}");
        if !self.charts_begin(&busy) {
            return;
        }
        let (c, span, app) = (self.fm_client(), span.clone(), self.back());
        std::thread::spawn(move || {
            let now = now_ms() / 1000;
            let r = charts::retry(|| c.chart(kind, &span, now), 1000, 3, &|| false);
            app.end(busy, r, move |a, d| {
                a.charts.charts.insert(key, d);
                // the artists played most carry the tag cloud
                if kind == "artists" && a.charts_mode() != "report" && a.charts_span() == span {
                    a.charts_fetch_tags(&span, false);
                }
            });
        });
    }

    fn charts_fetch_graph(&mut self, span: &Span, force: bool) {
        let key = span.key();
        if !force && fresh(self.charts.graphs.get(&key).map(|g| g.at)) {
            return;
        }
        let busy = format!("graph:{key}");
        if !self.charts_begin(&busy) {
            return;
        }
        let (c, span, since, app) = (self.fm_client(), span.clone(), self.fm_registered(), self.back());
        std::thread::spawn(move || {
            let r = charts::retry(|| c.graph(&span, now_ms() / 1000, since, false), 1000, 3, &|| false);
            app.end(busy, r, move |a, g| {
                a.charts.graphs.insert(key, g);
            });
        });
    }

    /// The cloud: the tags of the 30 artists played most in the period, each weighted by its plays. An artist's tags
    /// are read once a month, three artists at a time. It waits for the artists' chart.
    fn charts_fetch_tags(&mut self, span: &Span, force: bool) {
        let key = span.key();
        if !force && fresh(self.charts.tags.get(&key).map(|t| t.0)) {
            return;
        }
        let Some(rows) = self.charts.charts.get(&format!("artists:{key}")).map(|d| d.rows.clone()) else { return };
        if rows.is_empty() || self.charts.busy.contains(&format!("chart:artists:{key}")) {
            return;
        }
        let busy = format!("tags:{key}");
        if !self.charts_begin(&busy) {
            return;
        }
        let top: Vec<(i64, String)> = rows.into_iter().take(30).map(|r| (r.playcount, r.name)).collect();
        self.charts.tags_done = 0;
        self.charts.tags_of = top.len();
        let (c, cache, app, post) = (self.fm_client(), self.charts.artist_tags.clone(), self.back(), self.post.clone());
        std::thread::spawn(move || {
            let done = AtomicUsize::new(0);
            let r = charts::par(top.len(), 3, |i| {
                let t = tags_of(&c, &cache, &top[i].1).map_err(|e| eprintln!("Last.fm: no tags for {}: {e}", top[i].1)).ok();
                let n = done.fetch_add(1, Ordering::SeqCst) + 1;
                post(Box::new(move |a: &mut App| {
                    a.charts.tags_done = a.charts.tags_done.max(n);
                    a.charts_rev += 1;
                }));
                Ok(t.map(|t| (top[i].0, t)))
            });
            let r = r.map(|w| charts::weigh_tags(&w.into_iter().flatten().collect::<Vec<_>>(), 40));
            app.end(busy, r, move |a, list| {
                a.charts.tags.insert(key, (now_ms(), list));
            });
        });
    }

    /// The rows of a chart with what the library has for each: a track's file, an album's key and cover, an artist's
    /// page.
    fn charts_rows(&mut self, key: &str, kind: &str) -> Value {
        let Some(d) = self.charts.charts.get(key) else { return json!([]) };
        if let Some((rev, at, v)) = self.charts.local.get(key) {
            if *rev == self.lib.rev && *at == d.at {
                return v.clone();
            }
        }
        let lib = &self.lib;
        let mut rows: Vec<Value> = d.rows.iter().map(|r| json!(r)).collect();
        match kind {
            "tracks" => {
                let entries: Vec<FmEntry> =
                    d.rows.iter().map(|r| FmEntry { artist: r.artist.clone(), title: r.name.clone(), ..Default::default() }).collect();
                for (n, t) in lib.history_items(&entries) {
                    if let Some(t) = t {
                        rows[n]["track"] = json!(t);
                    }
                }
            }
            "albums" => {
                for (v, r) in rows.iter_mut().zip(&d.rows) {
                    if let Some(al) = lib.album_exactly(&r.artist, &r.name) {
                        v["album"] = json!(al.key);
                        v["track"] = json!(al.tracks.first());
                    }
                }
            }
            _ => {
                for (v, r) in rows.iter_mut().zip(&d.rows) {
                    if let Some(name) = lib.artist_named(&r.name) {
                        v["libArtist"] = json!(name);
                    }
                }
            }
        }
        let v = Value::Array(rows);
        self.charts.local.insert(key.to_string(), (self.lib.rev, d.at, v.clone()));
        v
    }

    /// What the Charts page shows (JSON), for the view and period chosen.
    pub fn charts_json(&mut self) -> Value {
        if !self.fm_connected() {
            return json!({ "connected": false });
        }
        self.charts_check_user();
        let span = self.charts_span();
        let sk = span.key();
        let mode = self.charts_mode();
        let mut kinds = serde_json::Map::new();
        if mode != "report" {
            for k in ["tracks", "albums", "artists"] {
                if mode != "all" && mode != k {
                    continue;
                }
                let key = format!("{k}:{sk}");
                let rows = self.charts_rows(&key, k);
                let d = self.charts.charts.get(&key);
                kinds.insert(
                    k.into(),
                    json!({
                        "rows": rows,
                        "compared": d.is_some_and(|d| d.compared),
                        "unique": d.and_then(|d| d.unique),
                        "loading": self.charts.busy.contains(&format!("chart:{key}")),
                        "error": self.charts.errors.get(&format!("chart:{key}")),
                    }),
                );
            }
        }
        let report = if mode == "report" { self.report_json() } else { Value::Null };
        let busy = !self.charts.busy.is_empty() || report["loading"] == json!(true) || report["scanning"] == json!(true);
        let g = self.charts.graphs.get(&sk);
        let tags: Vec<Value> = self
            .charts
            .tags
            .get(&sk)
            .map(|t| t.1.iter().take(30).map(|t| json!({ "name": t.name, "count": t.count, "genre": self.lib.genre_named(&t.name) })).collect())
            .unwrap_or_default();
        let ch = &self.charts;
        json!({
            "connected": true,
            "report": report,
            "user": self.fm_user(),
            "mode": mode,
            "period": span.period,
            "from": span.from.map(|_| self.lib.cfg_str("charts.from", "")),
            "to": span.to.map(|_| self.lib.cfg_str("charts.to", "")),
            "registered": self.fm_registered(),
            "busy": busy,
            "kinds": kinds,
            "graph": {
                "bars": g.map(|g| g.bars.iter().map(|b| json!({ "from": b.0, "to": b.1, "count": b.2 })).collect::<Vec<_>>()),
                "total": g.map(|g| g.total()),
                "previousTotal": g.and_then(|g| g.previous_total),
                "loading": ch.busy.contains(&format!("graph:{sk}")),
                "error": ch.errors.get(&format!("graph:{sk}")),
            },
            "tags": {
                "list": tags,
                "loading": ch.busy.contains(&format!("tags:{sk}")),
                "done": ch.tags_done,
                "of": ch.tags_of,
            },
        })
    }
}

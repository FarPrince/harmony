// The Charts page: which view and period are shown, and what ListenBrainz said for each. The charts, the listening graph,
// the genre cloud and each part of the Insights view are fetched apart, so a slow or failed one never holds up the
// others; every answer is kept (also on disk) and fetched again once it is older than ten minutes.
use super::App;
use crate::core::charts::{self, ChartData, Client, Graph, Span, Tag};
use crate::core::insights::{self, Country, Evolution, GenreHours, Week, YearInMusic};
use crate::core::listenbrainz::{LbEntry, LbError};
use crate::core::model::{local_date, now_ms};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

const MAX_AGE_MS: i64 = 10 * 60 * 1000;
/// What the Insights view is made of, in the order it is fetched.
const PARTS: [&str; 6] = ["week", "genres", "evolution", "era", "map", "year"];

/// Something fetched and when (ms).
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Part<T> {
    pub at: i64,
    pub v: T,
}

/// The parts of the Insights view of one period; what is None has not been read.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Insights {
    pub week: Option<Part<Week>>,
    pub genres: Option<Part<Vec<GenreHours>>>,
    pub evolution: Option<Part<Evolution>>,
    pub era: Option<Part<Vec<(i64, i64)>>>,
    pub map: Option<Part<Vec<Country>>>,
    /// None for a period that is not a year; Some(None) when ListenBrainz has made no Year in Music of it.
    pub year: Option<Part<Option<YearInMusic>>>,
}

impl Insights {
    fn at(&self, part: &str) -> Option<i64> {
        match part {
            "week" => self.week.as_ref().map(|p| p.at),
            "genres" => self.genres.as_ref().map(|p| p.at),
            "evolution" => self.evolution.as_ref().map(|p| p.at),
            "era" => self.era.as_ref().map(|p| p.at),
            "map" => self.map.as_ref().map(|p| p.at),
            _ => self.year.as_ref().map(|p| p.at),
        }
    }
}

/// What a part came back as.
enum Fetched {
    Week(Week),
    Genres(Vec<GenreHours>),
    Evolution(Evolution),
    Era(Vec<(i64, i64)>),
    Map(Vec<Country>),
    Year(Option<YearInMusic>),
}

#[derive(Default)]
pub struct ChartsState {
    /// The account the cache belongs to.
    user: String,
    read: bool,
    charts: HashMap<String, ChartData>,
    graphs: HashMap<String, Graph>,
    genres: HashMap<String, (i64, Vec<Tag>)>,
    insights: HashMap<String, Insights>,
    /// What is being fetched ("chart:artists:month", "graph:month", "genres:month", "insights:week:month") and what
    /// failed, by the same keys.
    busy: HashSet<String>,
    errors: HashMap<String, String>,
    /// The rows of a chart with what the library has for them, made once per chart and state of the library.
    local: HashMap<String, (u64, i64, Value)>,
}

fn fresh(at: Option<i64>) -> bool {
    at.is_some_and(|at| now_ms() - at < MAX_AGE_MS)
}

/// Who a fetch hands its answer to: the UI thread, for the account it was made for.
struct Back {
    post: super::Post,
    user: String,
}

impl Back {
    /// Hands [r] to [keep] on the UI thread, unless the account changed meanwhile; a failure is shown under [busy].
    fn end<T: Send + 'static>(&self, busy: String, r: Result<T, LbError>, keep: impl FnOnce(&mut App, T) + Send + 'static) {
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
    /// The view: all three charts, one of them, or the insights (stored as "report" by the Last.fm version).
    pub fn charts_mode(&self) -> String {
        match self.lib.cfg_str("charts.mode", "all").as_str() {
            "report" | "insights" => "insights".into(),
            m @ ("all" | "artists" | "albums" | "tracks") => m.into(),
            _ => "all".into(),
        }
    }
    pub fn charts_span(&self) -> Span {
        Span::new(&self.lib.cfg_str("charts.period", "month"))
    }
    /// The charts the page needs: the three, or the one on the whole page.
    fn charts_kinds(&self) -> Vec<&'static str> {
        match self.charts_mode().as_str() {
            "insights" => vec![],
            "all" => vec!["tracks", "albums", "artists"],
            m => charts::KINDS.into_iter().filter(|k| *k == m).collect(),
        }
    }
    /// The MusicBrainz id of an artist among the charts read so far.
    pub(super) fn charts_artist_mbid(&self, artist: &str) -> Option<String> {
        let want = artist.to_lowercase();
        self.charts
            .charts
            .iter()
            .filter(|(k, _)| k.starts_with("artists:"))
            .flat_map(|(_, d)| &d.rows)
            .find(|r| r.name.to_lowercase() == want)
            .and_then(|r| r.mbid.clone())
    }
    pub fn lb_client(&self) -> Client {
        Client { conn: self.lb_conn(), user: self.lb_user() }
    }

    /// Another account (or none) than the one the cache is for: forget it, and read what the disk has for this one.
    fn charts_check_user(&mut self) {
        let u = self.lb_user();
        if self.charts.read && self.charts.user == u {
            return;
        }
        self.charts = ChartsState { user: u.clone(), read: true, ..Default::default() };
        let Some(j) = self.lib.store.read("listenbrainz_charts") else { return };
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
        for (k, v) in j["genres"].as_object().into_iter().flatten() {
            let list: Vec<Tag> = serde_json::from_value(v["list"].clone()).unwrap_or_default();
            ch.genres.insert(k.clone(), (v["at"].as_i64().unwrap_or(0), list));
        }
        for (k, v) in j["insights"].as_object().into_iter().flatten() {
            if let Ok(i) = serde_json::from_value(v.clone()) {
                ch.insights.insert(k.clone(), i);
            }
        }
    }

    /// Saves everything the page shows.
    pub(super) fn charts_save(&mut self) {
        let ch = &self.charts;
        let doc = json!({
            "user": ch.user,
            "charts": ch.charts,
            "graphs": ch.graphs,
            "genres": ch.genres.iter().map(|(k, (at, list))| (k.clone(), json!({ "at": at, "list": list }))).collect::<serde_json::Map<_, _>>(),
            "insights": ch.insights,
        });
        self.lib.store.write("listenbrainz_charts", &doc);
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

    /// Loads what the page shows that is missing or stale; [force] fetches it all again.
    pub fn charts_load(&mut self, force: bool) {
        if !self.lb_connected() {
            return;
        }
        self.charts_check_user();
        let span = self.charts_span();
        for k in self.charts_kinds() {
            self.charts_fetch_chart(k, &span, force);
        }
        self.charts_fetch_graph(&span, force);
        if self.charts_mode() == "insights" {
            for p in PARTS {
                self.charts_fetch_part(p, &span, force);
            }
        } else {
            self.charts_fetch_genres(&span, force);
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
        let (c, span, app) = (self.lb_client(), span.clone(), self.back());
        std::thread::spawn(move || {
            let now = now_ms() / 1000;
            let r = charts::retry(|| c.chart(kind, &span, now), 1000, 3, &|| false);
            app.end(busy, r, move |a, d| {
                a.charts.charts.insert(key, d);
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
        let (c, span, app) = (self.lb_client(), span.clone(), self.back());
        std::thread::spawn(move || {
            let r = charts::retry(|| c.graph(&span, now_ms() / 1000), 1000, 3, &|| false);
            app.end(busy, r, move |a, g| {
                a.charts.graphs.insert(key, g);
            });
        });
    }

    /// The cloud: the genres of the music played in the period, each with its listens.
    fn charts_fetch_genres(&mut self, span: &Span, force: bool) {
        let key = span.key();
        if !force && fresh(self.charts.genres.get(&key).map(|t| t.0)) {
            return;
        }
        let busy = format!("genres:{key}");
        if !self.charts_begin(&busy) {
            return;
        }
        let (c, span, app) = (self.lb_client(), span.clone(), self.back());
        std::thread::spawn(move || {
            let r = charts::retry(|| c.genres(&span), 1000, 3, &|| false);
            app.end(busy, r, move |a, list| {
                a.charts.genres.insert(key, (now_ms(), list));
            });
        });
    }

    /// The calendar year ListenBrainz's Year in Music is asked for: this one or the last, for those periods; no other
    /// period has one.
    fn charts_year(span: &Span) -> Option<i64> {
        let (y, ..) = local_date(now_ms());
        match span.period.as_str() {
            "year" => Some(y),
            "last_year" => Some(y - 1),
            _ => None,
        }
    }

    fn charts_fetch_part(&mut self, part: &'static str, span: &Span, force: bool) {
        let key = span.key();
        let year = App::charts_year(span);
        if part == "year" && year.is_none() {
            return;
        }
        if !force && fresh(self.charts.insights.get(&key).and_then(|i| i.at(part))) {
            return;
        }
        let busy = format!("insights:{part}:{key}");
        if !self.charts_begin(&busy) {
            return;
        }
        let (c, span, app) = (self.lb_client(), span.clone(), self.back());
        std::thread::spawn(move || {
            let r = charts::retry(
                || match part {
                    "week" => c.week(&span).map(Fetched::Week),
                    "genres" => c.genre_hours(&span).map(Fetched::Genres),
                    "evolution" => c.evolution(&span).map(Fetched::Evolution),
                    "era" => c.era(&span).map(Fetched::Era),
                    "map" => c.artist_map(&span).map(Fetched::Map),
                    // a year ListenBrainz has not made one of is an answer, not a failure
                    _ => match c.year_in_music(year.unwrap_or(0)) {
                        Err(e) if e.code == 204 || e.code == 404 => Ok(Fetched::Year(None)),
                        r => r.map(|y| Fetched::Year(Some(y))),
                    },
                },
                1000,
                3,
                &|| false,
            );
            app.end(busy, r, move |a, f| {
                let at = now_ms();
                let i = a.charts.insights.entry(key).or_default();
                match f {
                    Fetched::Week(v) => i.week = Some(Part { at, v }),
                    Fetched::Genres(v) => i.genres = Some(Part { at, v }),
                    Fetched::Evolution(v) => i.evolution = Some(Part { at, v }),
                    Fetched::Era(v) => i.era = Some(Part { at, v }),
                    Fetched::Map(v) => i.map = Some(Part { at, v }),
                    Fetched::Year(v) => i.year = Some(Part { at, v }),
                }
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
                let entries: Vec<LbEntry> =
                    d.rows.iter().map(|r| LbEntry { artist: r.artist.clone(), title: r.name.clone(), ..Default::default() }).collect();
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

    /// The Insights view: the parts read so far, each with whether it is loading and why it failed.
    fn insights_json(&self, span: &Span) -> Value {
        let sk = span.key();
        let ch = &self.charts;
        let i = ch.insights.get(&sk);
        let state = |part: &str| (ch.busy.contains(&format!("insights:{part}:{sk}")), ch.errors.get(&format!("insights:{part}:{sk}")));
        let (wl, we) = state("week");
        let (gl, ge) = state("genres");
        let (el, ee) = state("evolution");
        let (rl, re) = state("era");
        let (ml, me) = state("map");
        let (yl, ye) = state("year");
        let week = i.and_then(|i| i.week.as_ref()).map(|p| &p.v);
        json!({
            "label": span.label(),
            "week": {
                "cells": week.map(|w| &w.cells),
                "weekdays": week.map(Week::weekdays),
                "hours": week.map(Week::hours),
                "total": week.map(Week::total),
                "busiestWeekday": week.and_then(|w| insights::peak(&w.weekdays())),
                "busiestHour": week.and_then(|w| insights::peak(&w.hours())),
                "loading": wl, "error": we,
            },
            "genres": {
                "list": i.and_then(|i| i.genres.as_ref()).map(|p| &p.v),
                "loading": gl, "error": ge,
            },
            "evolution": {
                "units": i.and_then(|i| i.evolution.as_ref()).map(|p| &p.v.units),
                "series": i.and_then(|i| i.evolution.as_ref()).map(|p| p.v.series.iter().map(|(n, v)| json!({ "name": n, "values": v })).collect::<Vec<_>>()),
                "loading": el, "error": ee,
            },
            "era": {
                "years": i.and_then(|i| i.era.as_ref()).map(|p| &p.v),
                "loading": rl, "error": re,
            },
            "map": {
                "countries": i.and_then(|i| i.map.as_ref()).map(|p| &p.v),
                "loading": ml, "error": me,
            },
            "year": {
                "wanted": App::charts_year(span),
                "data": i.and_then(|i| i.year.as_ref()).and_then(|p| p.v.as_ref()),
                "known": i.is_some_and(|i| i.year.is_some()),
                "loading": yl, "error": ye,
            },
        })
    }

    /// What the Charts page shows (JSON), for the view and period chosen.
    pub fn charts_json(&mut self) -> Value {
        if !self.lb_connected() {
            return json!({ "connected": false });
        }
        self.charts_check_user();
        let span = self.charts_span();
        let sk = span.key();
        let mode = self.charts_mode();
        let mut kinds = serde_json::Map::new();
        for k in charts::KINDS {
            if mode == "insights" || (mode != "all" && mode != k) {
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
        let insights = if mode == "insights" { self.insights_json(&span) } else { Value::Null };
        let ch = &self.charts;
        let busy = !ch.busy.is_empty();
        let g = ch.graphs.get(&sk);
        let genres: Vec<Value> = ch
            .genres
            .get(&sk)
            .map(|t| t.1.iter().take(30).map(|t| json!({ "name": t.name, "count": t.count, "genre": self.lib.genre_named(&t.name) })).collect())
            .unwrap_or_default();
        json!({
            "connected": true,
            "insights": insights,
            "user": self.lb_user(),
            "mode": mode,
            "period": span.period,
            "label": span.label(),
            "before": span.previous().is_some(),
            "busy": busy,
            "kinds": kinds,
            "graph": {
                "bars": g.map(|g| g.bars.iter().map(|b| json!({ "from": b.0, "to": b.1, "count": b.2 })).collect::<Vec<_>>()),
                "total": g.map(|g| g.total()),
                "previousTotal": g.and_then(|g| g.previous_total),
                "previous": g.and_then(|g| g.previous.as_ref()),
                "loading": ch.busy.contains(&format!("graph:{sk}")),
                "error": ch.errors.get(&format!("graph:{sk}")),
            },
            "tags": {
                "list": genres,
                "loading": ch.busy.contains(&format!("genres:{sk}")),
                "error": ch.errors.get(&format!("genres:{sk}")),
            },
        })
    }
}

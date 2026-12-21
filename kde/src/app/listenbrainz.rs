// ListenBrainz: the token sign-in, "playing now" and listens (queued while offline), the history that Recently played and
// Most played show, the profile totals Settings shows, and the lookups of the details popup. The Charts page is in
// charts.rs.
use super::App;
use crate::core::listenbrainz::{self, Conn, LbEntry, LbError, Pending};
use crate::core::model::{norm, now_ms};
use crate::core::scrobble_log;
use serde_json::{json, Value};
use std::collections::HashMap;

impl App {
    // HARMONY_LISTENBRAINZ points every call at another server (a fake one in tests; its address ends in a slash).
    fn lb_base() -> String {
        match std::env::var("HARMONY_LISTENBRAINZ") {
            Ok(b) if !b.is_empty() => b,
            _ => listenbrainz::API.into(),
        }
    }
    pub(super) fn lb_conn(&self) -> Conn {
        Conn { base: App::lb_base(), token: self.lib.cfg_str("listenbrainz.token", "") }
    }
    pub fn lb_connected(&self) -> bool {
        !self.lib.cfg_str("listenbrainz.token", "").is_empty() && !self.lb_user().is_empty()
    }
    pub(super) fn lb_user(&self) -> String {
        self.lib.cfg_str("listenbrainz.user", "")
    }
    /// The switch for reading history carries over from the Last.fm version: someone who turned it off keeps it off.
    pub(super) fn lb_migrate(&mut self) {
        if let (Some(v), None) = (self.lib.cfg.get("lastfm.history").and_then(Value::as_bool), self.lib.cfg.get("listenbrainz.history")) {
            self.cfg_set("listenbrainz.history", json!(v));
        }
    }
    pub(super) fn lb_changed(&mut self) {
        self.lb_rev += 1;
    }

    /// Runs a call on a thread of its own and hands the reply to [then] on the UI thread.
    fn lb_call(&self, call: impl FnOnce(&Conn) -> Result<Value, LbError> + Send + 'static, then: impl FnOnce(&mut App, Result<Value, LbError>) + Send + 'static) {
        let conn = self.lb_conn();
        let p = self.post.clone();
        std::thread::spawn(move || {
            let r = call(&conn);
            p(Box::new(move |a: &mut App| then(a, r)));
        });
    }

    /// What the details popup shows for [kind] of [artist] / [name] (track, artist, album; topTracks and topAlbums of an
    /// artist): {data} once ListenBrainz answered, {error, code} if it could not, else {loading}; with the library's own
    /// covers and lengths added. For an artist [name] may be a track of theirs, which finds the artist. [retry] asks
    /// again after an error.
    pub fn lb_info(&mut self, kind: &str, artist: &str, name: &str, retry: bool) -> Value {
        // the user is part of it: the answers need the token, and another account is another session
        let user = self.lb_user();
        let key = format!("{kind}\t{user}\t{}\t{}", artist.to_lowercase(), name.to_lowercase());
        if retry && matches!(self.lb_info.get(&key), Some((_, Err(_)))) {
            self.lb_info.remove(&key);
        }
        let stale = match self.lb_info.get(&key) {
            None => true,
            Some((at, Ok(_))) => now_ms() - at > 10 * 60 * 1000,
            Some(_) => false,
        };
        if stale && !self.lb_info_busy.contains(&key) {
            self.lb_info_start(key.clone(), kind, artist, name);
        }
        match self.lb_info.get(&key) {
            None => json!({ "loading": true }),
            Some((_, Err(e))) => json!({ "error": e.message.clone(), "code": e.code }),
            Some((_, Ok(v))) => json!({ "data": self.lb_with_library(kind, artist, v) }),
        }
    }

    /// The MusicBrainz id of an artist, from what was read of them before.
    fn lb_mbid(&self, artist: &str) -> Option<String> {
        self.lb_mbids.get(&artist.to_lowercase()).cloned().or_else(|| self.charts_artist_mbid(artist))
    }

    fn lb_info_start(&mut self, key: String, kind: &str, artist: &str, name: &str) {
        if !self.lb_connected() {
            self.lb_info.insert(key, (now_ms(), Err(LbError::new(401, "Connect ListenBrainz in Settings to see its details."))));
            return;
        }
        self.lb_info_busy.insert(key.clone());
        let (kind, artist, name) = (kind.to_string(), artist.to_string(), name.to_string());
        let known = self.lb_mbid(&artist);
        let conn = self.lb_conn();
        let p = self.post.clone();
        std::thread::spawn(move || {
            let not_found = || LbError::new(404, "ListenBrainz has no page for this.");
            let mbid_of = |c: &Conn| -> Option<String> {
                known.clone().or_else(|| {
                    // an artist is found through one of their tracks, or else by their name
                    let by_track = (!name.is_empty()).then(|| c.lookup_track(&artist, &name).ok()).flatten().and_then(|t| t["artistMbid"].as_str().map(String::from));
                    by_track.or_else(|| Conn::find_artist_mbid(&artist))
                })
            };
            let r: Result<Value, LbError> = match kind.as_str() {
                "track" => conn.lookup_track(&artist, &name),
                "artist" => match mbid_of(&conn) {
                    Some(m) => conn.artist(&artist, &m),
                    None => Err(not_found()),
                },
                "album" => Ok(crate::core::details::album_details(&artist, &name)),
                "topTracks" | "topAlbums" => match mbid_of(&conn) {
                    Some(m) => conn.artist_top(&m, kind == "topAlbums").map(|l| json!(l)),
                    None => Err(not_found()),
                },
                _ => Err(not_found()),
            };
            p(Box::new(move |a: &mut App| {
                a.lb_info_busy.remove(&key);
                // what a track or artist says of its artist's id serves the lists that follow
                if let Ok(v) = &r {
                    let who = if kind == "artist" { Some(artist.to_lowercase()) } else { None };
                    if let (Some(w), Some(m)) = (who, v["mbid"].as_str()) {
                        a.lb_mbids.insert(w, m.to_string());
                    } else if let (Some(n), Some(m)) = (v["artist"].as_str(), v["artistMbid"].as_str()) {
                        a.lb_mbids.insert(n.to_lowercase(), m.to_string());
                        a.lb_mbids.insert(artist.to_lowercase(), m.to_string());
                    }
                }
                a.lb_info.insert(key, (now_ms(), r));
                a.lb_info_rev += 1;
            }));
        });
    }

    /// An answer with what the library has of it: the library track whose cover an album (or each top album) shows,
    /// the lengths an album's tracks lack, and the library file of each top track.
    fn lb_with_library(&self, kind: &str, artist: &str, v: &Value) -> Value {
        let mut v = v.clone();
        let lib = &self.lib;
        let who = |x: &Value| x["artist"].as_str().filter(|s| !s.is_empty()).unwrap_or(artist).to_string();
        let name = |x: &Value| x["name"].as_str().unwrap_or_default().to_string();
        match kind {
            "album" => {
                if let Some(al) = lib.album_of(&who(&v), &name(&v)) {
                    v["track"] = json!(al.tracks.first());
                    let lens: HashMap<String, i64> = al
                        .tracks
                        .iter()
                        .map(|&i| &lib.tracks[i])
                        .filter(|t| t.duration > 0.0)
                        .map(|t| (norm(&t.title), t.duration.round() as i64))
                        .collect();
                    for t in v["tracks"].as_array_mut().into_iter().flatten() {
                        if t["seconds"].is_null() {
                            if let Some(s) = lens.get(&norm(t["name"].as_str().unwrap_or_default())) {
                                t["seconds"] = json!(s);
                            }
                        }
                    }
                }
            }
            "topAlbums" => {
                for it in v.as_array_mut().into_iter().flatten() {
                    if let Some(al) = lib.album_of(&who(it), &name(it)) {
                        it["track"] = json!(al.tracks.first());
                    }
                }
            }
            "topTracks" => {
                let entries: Vec<LbEntry> =
                    v.as_array().into_iter().flatten().map(|it| LbEntry { artist: who(it), title: name(it), ..Default::default() }).collect();
                let found: HashMap<usize, usize> = lib.history_items(&entries).into_iter().filter_map(|(n, t)| Some((n, t?))).collect();
                for (n, it) in v.as_array_mut().into_iter().flatten().enumerate() {
                    if let Some(t) = found.get(&n) {
                        it["track"] = json!(t);
                    }
                }
            }
            _ => {}
        }
        v
    }

    /// What Settings shows (JSON).
    pub fn lb_json(&self) -> String {
        json!({
            "connected": self.lb_connected(),
            "user": self.lb_user(),
            "pending": self.queue("listenbrainz.queue").len(),
            "busy": self.lb_busy,
            "message": self.lb_message,
            "error": self.lb_error,
            "stats": self.lb_stats,
            "statsLoading": self.lb_stats_loading,
            "statsError": self.lb_stats_error,
            "historyActive": self.lb_history_active(),
            "historyAt": self.lb_history_at,
            "historyLoading": self.lb_history_loading,
        })
        .to_string()
    }

    /// Signs in: the token (from listenbrainz.org/settings) is checked, and tells who it belongs to.
    pub fn lb_connect(&mut self, token: &str) {
        let token = token.trim().to_string();
        if self.lb_busy || token.is_empty() {
            return;
        }
        self.lb_busy = true;
        self.lb_message = None;
        self.lb_changed();
        let conn = Conn { base: App::lb_base(), token: token.clone() };
        let p = self.post.clone();
        std::thread::spawn(move || {
            let r = conn.validate_token();
            p(Box::new(move |a: &mut App| {
                a.lb_busy = false;
                match r {
                    Ok(user) => {
                        a.cfg_set("listenbrainz.token", json!(token));
                        a.cfg_set("listenbrainz.user", json!(user));
                        a.lb_error = None;
                        a.lb_info.clear(); // answers cached while signed out or under another token
                        a.lb_flush();
                        a.lb_refresh_stats();
                        a.lb_refresh_history(false);
                    }
                    Err(e) => a.lb_message = Some(if e.code == 401 { "That token is not valid.".into() } else { e.message }),
                }
                a.lb_changed();
            }));
        });
    }

    pub fn lb_disconnect(&mut self) {
        self.lb_recent.clear();
        self.lb_top.clear();
        self.lb_history_at = None;
        self.lb_top_at = None;
        self.cfg_set("listenbrainz.token", json!(""));
        self.cfg_set("listenbrainz.user", json!(""));
        self.lb_stats = None;
        self.lb_stats_error = None;
        self.lb_error = None;
        self.lb_info.clear();
        self.lb_changed();
    }

    fn lb_note_error(&mut self, e: &LbError) {
        eprintln!("ListenBrainz: {e}");
        self.lb_error = Some(e.to_string());
        if e.unauthorized() {
            self.cfg_set("listenbrainz.token", json!("")); // the token was revoked
            self.lb_message = Some("ListenBrainz refused the token. Paste a valid one to connect again.".into());
            self.lb_info.clear();
        }
        self.lb_changed();
    }

    pub(super) fn lb_now_playing(&mut self, t: usize) {
        if !self.lib.cfg_bool("listenbrainz.enabled", true) || !self.lb_connected() {
            return;
        }
        let Some(tr) = self.lib.tracks.get(t) else { return };
        let body = listenbrainz::now_playing_body(&tr.artist, &tr.title, &tr.album, tr.duration);
        // best effort, never queued
        self.lb_call(move |c| c.post("submit-listens", &body), |a, r| {
            if let Err(e) = r {
                a.lb_note_error(&e);
            }
        });
    }

    /// The play is queued for ListenBrainz, then sent.
    pub(super) fn lb_scrobble(&mut self, play: Pending) {
        if !self.lib.cfg_bool("listenbrainz.enabled", true) || !self.lb_connected() {
            return;
        }
        let mut q = self.queue("listenbrainz.queue");
        q.push(play);
        self.save_scrobble_queue("listenbrainz.queue", &q);
        self.lb_changed();
        self.lb_flush();
    }

    /// Sends the queue, 50 plays at a time. Being offline or ListenBrainz's trouble keeps them for later; a revoked
    /// token keeps them until the user connects again; any other refusal drops that batch so it can't wedge the queue.
    pub fn lb_flush(&mut self) {
        if self.lb_flushing {
            self.lb_again = true;
            return;
        }
        if !self.lb_connected() {
            return;
        }
        let mut sent = self.queue("listenbrainz.queue");
        sent.truncate(50);
        if sent.is_empty() {
            return;
        }
        let body = listenbrainz::submit_body(&sent);
        self.lb_flushing = true;
        self.lb_call(move |c| c.post("submit-listens", &body), move |a, r| {
            a.lb_flushing = false;
            let go_on = match r {
                Ok(_) => {
                    a.lb_error = None;
                    true
                }
                Err(e) => {
                    a.lb_note_error(&e);
                    !(e.unauthorized() || e.code < 0 || e.momentary())
                }
            };
            if go_on {
                // out of the queue as it is now: plays may have been added (or old ones pushed out) meanwhile
                let mut q = a.queue("listenbrainz.queue");
                q.retain(|p| !sent.contains(p));
                a.save_scrobble_queue("listenbrainz.queue", &q);
            }
            a.lb_changed();
            if go_on || std::mem::take(&mut a.lb_again) {
                a.lb_again = false;
                a.lb_flush();
            }
        });
    }

    /// Recently played and Most played come from ListenBrainz: switched on in Settings, connected, and the user known.
    fn lb_history_remote(&self) -> bool {
        self.lib.cfg_bool("listenbrainz.history", true) && self.lb_connected()
    }

    /// Recently played and Most played come from the scrobble log files when they have plays, else from ListenBrainz.
    pub fn lb_history_active(&self) -> bool {
        self.log_history_active() || self.lb_history_remote()
    }

    pub fn lb_set_use_history(&mut self, on: bool) {
        self.cfg_set("listenbrainz.history", json!(on));
        self.lb_changed();
        if on {
            self.lb_refresh_history(false);
        }
    }

    pub(super) fn lb_load_cached_history(&mut self) {
        // the log files, when they are used, are read at start instead
        if self.log_history_active() {
            return;
        }
        let Some(j) = self.lib.store.read("listenbrainz_history") else { return };
        if j["user"].as_str() != Some(self.lb_user().as_str()) {
            return;
        }
        let read = |v: &Value| -> Vec<LbEntry> { serde_json::from_value(v.clone()).unwrap_or_default() };
        self.lb_recent = read(&j["recent"]);
        self.lb_top = read(&j["top"]);
        self.lb_history_at = j["at"].as_i64();
        self.lb_top_at = j["topAt"].as_i64().or(self.lb_history_at);
        self.lb_changed();
    }

    /// Reloads the history when it is older than [max_age] seconds; [recent_only] checks and reloads just the recent
    /// list (Recently played asks with 30 s as it opens, so "3 min ago" stays true; Most played with 5 minutes).
    pub fn lb_refresh_history_if_stale(&mut self, max_age: i64, recent_only: bool) {
        // the log files are looked at first, because they decide the source; the lists refresh once that is known
        self.log_probe(Some((max_age, recent_only)));
    }

    /// The staleness check behind [lb_refresh_history_if_stale], once the log probe has settled the source.
    pub(super) fn lb_reload_history_if_stale(&mut self, max_age: i64, recent_only: bool) {
        let at = if recent_only { self.lb_history_at } else { self.lb_top_at };
        // a switch of source in Settings counts as stale
        let at = at.filter(|_| self.lb_history_local == self.log_history_active());
        if at.is_some_and(|at| now_ms() - at < max_age * 1000) {
            return;
        }
        self.lb_refresh_history(recent_only);
    }

    pub fn lb_refresh_history(&mut self, recent_only: bool) {
        if !self.lb_history_active() || self.lb_history_loading {
            return;
        }
        self.lb_history_loading = true;
        self.lb_changed();
        let (conn, user) = (self.lb_conn(), self.lb_user());
        let p = self.post.clone();
        let paths = if self.log_history_active() { self.log_read_paths() } else { Vec::new() };
        let (reader, remote) = (self.log_reader.clone(), self.lb_history_remote());
        std::thread::spawn(move || {
            // the log files first: they are on this disk, they hold what ListenBrainz may not, and they cost no request
            if !paths.is_empty() {
                let plays = reader.lock().map(|mut r| r.read(&paths)).unwrap_or_default();
                if !plays.is_empty() || !remote {
                    let (recent, top) = (scrobble_log::recent(&plays, 1000), scrobble_log::top(&plays, usize::MAX));
                    p(Box::new(move |a: &mut App| {
                        a.lb_history_loading = false;
                        let at = now_ms();
                        (a.lb_recent, a.lb_top, a.lb_history_local) = (recent, top, true);
                        (a.lb_history_at, a.lb_top_at) = (Some(at), Some(at));
                        a.lb_changed();
                    }));
                    return;
                }
            }
            if !remote {
                p(Box::new(|a: &mut App| {
                    a.lb_history_loading = false;
                    a.lb_changed();
                }));
                return;
            }
            let r = conn.recent(&user, 1000);
            let t = match (&r, recent_only) {
                (Ok(_), false) => Some(conn.top_recordings(&user, 1000)),
                _ => None,
            };
            p(Box::new(move |a: &mut App| {
                a.lb_history_loading = false;
                // a top list that is not calculated yet (a new account) must not cost the recent list that did load
                let got = r.and_then(|r| match t {
                    Some(Ok(t)) => Ok((r, Some(t))),
                    Some(Err(e)) if e.code != 204 => Err(e),
                    _ => Ok((r, None)),
                });
                match got {
                    Ok((r, t)) if a.lb_user() == user => {
                        a.lb_history_local = false;
                        let at = now_ms();
                        // what plays now has no time: it is dated now
                        a.lb_recent = r
                            .into_iter()
                            .map(|e| if e.now_playing && e.played_at.is_none() { LbEntry { played_at: Some(at / 1000), ..e } } else { e })
                            .collect();
                        a.lb_history_at = Some(at);
                        if let Some(t) = t {
                            a.lb_top = t;
                            a.lb_top_at = Some(at);
                        }
                        a.lb_error = None;
                        let data = json!({ "user": user, "at": a.lb_history_at, "topAt": a.lb_top_at, "recent": a.lb_recent, "top": a.lb_top });
                        a.lib.store.write("listenbrainz_history", &data);
                    }
                    Ok(_) => {} // disconnected or another account meanwhile
                    Err(e) => a.lb_note_error(&e),
                }
                a.lb_changed();
            }));
        });
    }

    pub(super) fn lb_load_cached_stats(&mut self) {
        let user = self.lb_user();
        if let Some(j) = self.lib.store.read("listenbrainz_stats") {
            if !user.is_empty() && j["user"].as_str() == Some(user.as_str()) && j["stats"].is_object() {
                self.lb_stats = Some(j["stats"].clone());
            }
        }
    }

    /// The profile totals again when they are over 10 minutes old (Settings asks as it opens).
    pub fn lb_refresh_stats_if_stale(&mut self) {
        let at = self.lb_stats.as_ref().and_then(|s| s["at"].as_i64()).unwrap_or(0);
        if now_ms() - at >= 10 * 60 * 1000 {
            self.lb_refresh_stats();
        }
    }

    pub fn lb_refresh_stats(&mut self) {
        if !self.lb_connected() || self.lb_stats_loading {
            return;
        }
        let user = self.lb_user();
        self.lb_stats_loading = true;
        self.lb_stats_error = None;
        self.lb_changed();
        let u = user.clone();
        self.lb_call(move |c| c.user_stats(&user, now_ms()), move |a, r| {
            a.lb_stats_loading = false;
            if a.lb_user() == u {
                match r {
                    Ok(st) => {
                        a.lib.store.write("listenbrainz_stats", &json!({ "user": u, "stats": st }));
                        a.lb_stats = Some(st);
                    }
                    Err(e) => {
                        eprintln!("ListenBrainz: {e}");
                        a.lb_stats_error = Some(e.message);
                    }
                }
            }
            a.lb_changed();
        });
    }
}

// Where a play goes once it passes its listen point: Last.fm, ListenBrainz (listenbrainz.rs) and the local log. Each is
// switched on its own, queues on its own and fails on its own. This file has the Last.fm sign-in and sending, and the
// log's part.
use super::App;
use crate::core::lastfm::{self, FmError, Keys};
use crate::core::listenbrainz::Pending;
use crate::core::scrobble_log;
use serde_json::{json, Value};
use std::path::PathBuf;

/// How often what could not be sent or written is tried again, beside each new play and each start.
const RETRY_MS: u64 = 5 * 60 * 1000;
/// The most plays a queue keeps; the oldest go first.
const KEPT: usize = 500;

impl App {
    /// The track passed its listen point (half its length or 4 minutes); it started at [started_ms].
    pub(super) fn scrobble(&mut self, t: usize, started_ms: i64) {
        let Some(tr) = self.lib.tracks.get(t).filter(|tr| tr.duration > 30.0) else { return };
        let play = Pending {
            artist: tr.artist.clone(),
            track: tr.title.clone(),
            album: tr.album.clone(),
            timestamp: started_ms / 1000,
            duration: tr.duration.round() as i64,
        };
        if self.lib.cfg_bool("scrobblelog.enabled", true) {
            let line = scrobble_log::line(started_ms, &tr.artist, &tr.title, &tr.album, &tr.album_artist, tr.duration);
            self.log.add(self.log_path(), line);
            // the first play makes the log worth reading
            self.log_has_plays = true;
        }
        self.fm_scrobble(play.clone());
        self.lb_scrobble(play);
    }

    /// Tries everything that waits, now and every few minutes from now on.
    pub(super) fn retry_scrobbles(&mut self) {
        self.lb_flush();
        self.fm_flush();
        self.log.retry(self.log_path());
        self.post_later(RETRY_MS, Box::new(|a| a.retry_scrobbles()));
    }

    pub(super) fn queue(&self, key: &str) -> Vec<Pending> {
        self.lib.cfg.get(key).and_then(|v| serde_json::from_value(v.clone()).ok()).unwrap_or_default()
    }
    pub(super) fn save_scrobble_queue(&mut self, key: &str, q: &[Pending]) {
        let v = serde_json::to_value(&q[q.len().saturating_sub(KEPT)..]).unwrap_or(Value::Array(vec![]));
        self.cfg_set(key, v);
    }

    // ── the local log ──
    fn default_log_path(&self) -> PathBuf {
        self.lib.store.dir.join("scrobbles.jsonl")
    }
    /// A path as typed in Settings (~ is the home folder).
    fn expand(p: &str) -> PathBuf {
        match p.strip_prefix("~/") {
            Some(rest) => PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(rest),
            None => PathBuf::from(p),
        }
    }
    /// Settings' "scrobblelog.path" (~ is the home folder), or scrobbles.jsonl in the data folder. Plays are written here.
    pub(super) fn log_path(&self) -> PathBuf {
        let set = self.lib.cfg_str("scrobblelog.path", "");
        match set.trim() {
            "" => self.default_log_path(),
            p => Self::expand(p),
        }
    }
    /// The files Recently played and Most played read: the log above and the "scrobblelog.readPaths" besides it (other
    /// devices' logs, say).
    pub(super) fn log_read_paths(&self) -> Vec<PathBuf> {
        let mut v = vec![self.log_path()];
        for p in self.lib.cfg_strings("scrobblelog.readPaths") {
            let p = Self::expand(p.trim());
            if !p.as_os_str().is_empty() && !v.contains(&p) {
                v.push(p);
            }
        }
        v
    }
    /// Recently played and Most played come from the log files: switched on in Settings, and one of them has content
    /// (as of the last [log_probe]; a stat on a stalled mount must not run on the UI thread).
    pub fn log_history_active(&self) -> bool {
        self.lib.cfg_bool("scrobblelog.history", true) && self.log_has_plays
    }
    /// Looks on a thread of its own whether any of the log files has plays, and then, with [refresh] (the age in
    /// seconds a list may have, and whether only the recent list is wanted), reloads the history lists from whichever
    /// source that leaves.
    pub(super) fn log_probe(&mut self, refresh: Option<(i64, bool)>) {
        if self.log_probing {
            return;
        }
        self.log_probing = true;
        let paths = self.log_read_paths();
        let p = self.post.clone();
        let reader = self.log_reader.clone();
        std::thread::spawn(move || {
            // the parse is kept by the reader, so the load that follows does not read the files again
            let has = reader.lock().is_ok_and(|mut r| r.has_plays(&paths));
            p(Box::new(move |a: &mut App| {
                a.log_probing = false;
                if a.log_has_plays != has {
                    a.log_has_plays = has;
                    a.lb_changed();
                }
                if let Some((max_age, recent_only)) = refresh {
                    a.lb_reload_history_if_stale(max_age, recent_only);
                }
            }));
        });
    }
    /// Settings' list of extra files to read, as one line.
    pub fn set_log_read_paths(&mut self, text: &str) {
        let v: Vec<String> = text.split(';').map(|p| p.trim().to_string()).filter(|p| !p.is_empty()).collect();
        self.cfg_set("scrobblelog.readPaths", json!(v));
        self.lb_changed();
        self.log_probe(Some((0, false)));
    }

    /// Merges a Last.fm export (the CSV; [path] is a plain path) into the log. It runs on the log's writer thread,
    /// so a play that ends meanwhile is not lost.
    pub fn import_lastfm(&mut self, path: &str) {
        if self.log_importing {
            return;
        }
        let csv = Self::expand(path);
        let log = self.log_path();
        self.log_importing = true;
        self.log_import = None;
        self.lb_changed();
        let p = self.post.clone();
        self.log.job(move || {
            let r = crate::core::lastfm_import::import(&csv, &log);
            p(Box::new(move |a: &mut App| {
                a.log_importing = false;
                a.log_import = Some(match r {
                    Ok(i) => format!("Added {} plays ({} were in the log already).", i.added, i.skipped),
                    Err(e) => e,
                });
                a.lb_changed();
                a.log_probe(Some((0, false)));
            }));
        });
    }

    // ── Last.fm ──
    // HARMONY_LASTFM points every call at another server (a fake one in tests).
    fn fm_base() -> String {
        match std::env::var("HARMONY_LASTFM") {
            Ok(b) if !b.is_empty() => b,
            _ => lastfm::API.into(),
        }
    }
    fn fm_keys(&self) -> Keys {
        Keys {
            api_key: self.lib.cfg_str("lastfm.apiKey", ""),
            secret: self.lib.cfg_str("lastfm.secret", ""),
            session: self.lib.cfg_str("lastfm.session", ""),
        }
    }
    fn fm_connected(&self) -> bool {
        let k = self.fm_keys();
        !k.api_key.is_empty() && !k.secret.is_empty() && !k.session.is_empty()
    }

    /// What Settings shows of Last.fm and the log; lb_rev changes with it.
    pub fn scrobbling_json(&self) -> String {
        json!({
            "connected": self.fm_connected(),
            "user": self.lib.cfg_str("lastfm.user", ""),
            "apiKey": self.lib.cfg_str("lastfm.apiKey", ""),
            "hasSecret": !self.lib.cfg_str("lastfm.secret", "").is_empty(),
            "pending": self.queue("lastfm.queue").len(),
            "busy": self.fm_busy,
            "approving": self.fm_token.is_some(),
            "message": self.fm_message,
            "error": self.fm_error,
            "logPath": self.lib.cfg_str("scrobblelog.path", ""),
            "logDefault": self.default_log_path().to_string_lossy(),
            "logReadPaths": self.lib.cfg_strings("scrobblelog.readPaths").join("; "),
            "logImporting": self.log_importing,
            "logImport": self.log_import,
            "logPending": self.log_status.pending,
            "logError": self.log_status.error,
        })
        .to_string()
    }

    /// Runs a call on a thread of its own and hands the reply to [then] on the UI thread.
    fn fm_call(&self, method: &'static str, params: Vec<(String, String)>, then: impl FnOnce(&mut App, Result<Value, FmError>) + Send + 'static) {
        let keys = self.fm_keys();
        let p = self.post.clone();
        std::thread::spawn(move || {
            let r = lastfm::call(&App::fm_base(), &keys, method, params);
            p(Box::new(move |a: &mut App| then(a, r)));
        });
    }

    /// The first half of signing in: a token, which the user approves on last.fm. An empty [secret] keeps the stored one.
    pub fn fm_connect(&mut self, api_key: &str, secret: &str) {
        if self.fm_busy || api_key.trim().is_empty() {
            return;
        }
        self.cfg_set("lastfm.apiKey", json!(api_key.trim()));
        if !secret.trim().is_empty() {
            self.cfg_set("lastfm.secret", json!(secret.trim()));
        }
        self.fm_busy = true;
        self.fm_message = None;
        self.lb_changed();
        self.fm_call("auth.getToken", vec![], |a, r| {
            a.fm_busy = false;
            match r.map(|j| j["token"].as_str().unwrap_or_default().to_string()) {
                Ok(token) if !token.is_empty() => {
                    let url = lastfm::auth_url(lastfm::AUTH, &a.fm_keys().api_key, &token);
                    let _ = std::process::Command::new("xdg-open").arg(&url).spawn();
                    a.fm_message = Some(format!("Approve access in your browser, then press Finish. If it did not open, visit {url}"));
                    a.fm_token = Some(token);
                }
                Ok(_) => a.fm_message = Some("Last.fm sent no token.".into()),
                Err(e) => a.fm_message = Some(e.to_string()),
            }
            a.lb_changed();
        });
    }

    /// The second half: the approved token becomes a session.
    pub fn fm_finish(&mut self) {
        let Some(token) = self.fm_token.clone().filter(|_| !self.fm_busy) else { return };
        self.fm_busy = true;
        self.lb_changed();
        self.fm_call("auth.getSession", vec![("token".into(), token)], |a, r| {
            a.fm_busy = false;
            match r {
                Ok(j) if j["session"]["key"].is_string() => {
                    a.cfg_set("lastfm.session", j["session"]["key"].clone());
                    a.cfg_set("lastfm.user", j["session"]["name"].clone());
                    a.fm_token = None;
                    a.fm_message = None;
                    a.fm_error = None;
                    a.fm_flush();
                }
                Ok(_) => a.fm_message = Some("Last.fm sent no session.".into()),
                Err(e) => a.fm_message = Some(e.to_string()),
            }
            a.lb_changed();
        });
    }

    pub fn fm_disconnect(&mut self) {
        self.cfg_set("lastfm.session", json!(""));
        self.cfg_set("lastfm.user", json!(""));
        self.fm_token = None;
        self.fm_message = None;
        self.fm_error = None;
        self.lb_changed();
    }

    fn fm_note_error(&mut self, e: &FmError) {
        eprintln!("Last.fm: {e}");
        self.fm_error = Some(e.to_string());
        if e.unauthorized() {
            self.cfg_set("lastfm.session", json!("")); // revoked: what waits is kept until the next sign-in
            self.fm_message = Some("Last.fm ended the session. Connect again.".into());
        }
        self.lb_changed();
    }

    pub(super) fn fm_now_playing(&mut self, t: usize) {
        if !self.lib.cfg_bool("lastfm.enabled", true) || !self.fm_connected() {
            return;
        }
        let Some(tr) = self.lib.tracks.get(t) else { return };
        let p = lastfm::now_playing_params(&tr.artist, &tr.title, &tr.album, tr.duration, &self.fm_keys().session);
        // best effort, never queued
        self.fm_call("track.updateNowPlaying", p, |a, r| {
            if let Err(e) = r {
                a.fm_note_error(&e);
            }
        });
    }

    fn fm_scrobble(&mut self, play: Pending) {
        if !self.lib.cfg_bool("lastfm.enabled", true) || !self.fm_connected() {
            return;
        }
        let mut q = self.queue("lastfm.queue");
        q.push(play);
        self.save_scrobble_queue("lastfm.queue", &q);
        self.lb_changed();
        self.fm_flush();
    }

    /// Sends the queue, 50 plays at a time; a batch leaves it once Last.fm took it or refused the plays themselves.
    pub fn fm_flush(&mut self) {
        if self.fm_flushing {
            self.fm_again = true;
            return;
        }
        if !self.fm_connected() {
            return;
        }
        let mut sent = self.queue("lastfm.queue");
        sent.truncate(50);
        if sent.is_empty() {
            return;
        }
        let params = lastfm::scrobble_params(&sent, &self.fm_keys().session);
        self.fm_flushing = true;
        self.fm_call("track.scrobble", params, move |a, r| {
            a.fm_flushing = false;
            let done = match r {
                Ok(_) => {
                    a.fm_error = None;
                    true
                }
                Err(e) => {
                    a.fm_note_error(&e);
                    e.refuses_plays()
                }
            };
            if done {
                // out of the queue as it is now: plays may have been added (or old ones pushed out) meanwhile
                let mut q = a.queue("lastfm.queue");
                q.retain(|p| !sent.contains(p));
                a.save_scrobble_queue("lastfm.queue", &q);
            }
            a.lb_changed();
            if std::mem::take(&mut a.fm_again) || done {
                a.fm_flush();
            }
        });
    }
}

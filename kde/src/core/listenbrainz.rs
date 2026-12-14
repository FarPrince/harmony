// ListenBrainz with the user's own token: "playing now", and listens that wait in a queue until ListenBrainz takes them,
// the user's listening history, and the plumbing the stats and metadata calls use. Last.fm put everything but scrobbling
// behind a paid API key (December 2026), and ListenBrainz gives away what Harmony needs.
// Calls run curl with the whole request (the token included) on its standard input as a config, so the token never shows
// on a command line.
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::Write;
use std::process::{Command, Stdio};

pub const API: &str = "https://api.listenbrainz.org/1/";

/// ListenBrainz's own error (the HTTP status it answered with and its message), -1 for a reply that is not an answer,
/// -3 for no answer at all, 204 for statistics it has not calculated (yet).
#[derive(Debug, Clone, PartialEq)]
pub struct LbError {
    pub code: i64,
    pub message: String,
}

impl std::fmt::Display for LbError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        if self.code < 0 || self.code == 204 {
            write!(f, "{}", self.message)
        } else {
            write!(f, "ListenBrainz error {}: {}", self.code, self.message)
        }
    }
}

impl LbError {
    pub fn new(code: i64, message: impl Into<String>) -> LbError {
        LbError { code, message: message.into() }
    }
    /// Service trouble or the rate limit: worth trying again later.
    pub fn momentary(&self) -> bool {
        matches!(self.code, -1 | 429 | 500..=599)
    }
    /// The token was refused: the user has to sign in again.
    pub fn unauthorized(&self) -> bool {
        self.code == 401
    }
}

/// The server and the token a call is made with.
#[derive(Clone, Default)]
pub struct Conn {
    pub base: String,
    pub token: String,
}

/// application/x-www-form-urlencoded, as Dart's Uri.encodeQueryComponent.
pub fn encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'*' => out.push(b as char),
            b' ' => out.push('+'),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// One segment of a URL's path (a user name): everything but letters, digits and `-_.~` is percent-encoded.
pub fn segment(s: &str) -> String {
    s.bytes().map(|b| if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) { (b as char).to_string() } else { format!("%{b:02X}") }).collect()
}

/// A string as curl's config file reads it between double quotes.
fn quoted(s: &str) -> String {
    format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n").replace('\r', "\\r").replace('\t', "\\t"))
}

impl Conn {
    pub fn get(&self, path: &str, query: &[(&str, String)]) -> Result<Value, LbError> {
        self.get_for(path, query, 20)
    }

    /// [get] that waits up to [max_secs] for the reply (a thousand listens are a long one).
    pub fn get_for(&self, path: &str, query: &[(&str, String)], max_secs: u32) -> Result<Value, LbError> {
        self.call("GET", path, query, None, max_secs)
    }

    pub fn post(&self, path: &str, body: &Value) -> Result<Value, LbError> {
        self.call("POST", path, &[], Some(body), 20)
    }

    /// Calls [path] (blocking), a GET with [query], or a POST of [body] as JSON. The token is sent whenever there is one:
    /// the metadata and popularity calls ask for it too.
    fn call(&self, verb: &str, path: &str, query: &[(&str, String)], body: Option<&Value>, max_secs: u32) -> Result<Value, LbError> {
        let mut url = format!("{}{path}", self.base);
        if !query.is_empty() {
            url.push('?');
            url.push_str(&query.iter().map(|(k, v)| format!("{}={}", encode(k), encode(v))).collect::<Vec<_>>().join("&"));
        }
        let mut cfg = format!("url = {}\nheader = \"Accept: application/json\"\n", quoted(&url));
        if !self.token.is_empty() {
            cfg.push_str(&format!("header = {}\n", quoted(&format!("Authorization: Token {}", self.token))));
        }
        if let Some(b) = body {
            cfg.push_str(&format!("request = {}\nheader = \"Content-Type: application/json\"\ndata = {}\n", quoted(verb), quoted(&b.to_string())));
        }
        let send = || -> Result<(Vec<u8>, i64), i32> {
            let mut c = Command::new("curl");
            c.args(["-s", "--connect-timeout", "8", "--max-time", &max_secs.to_string(), "-A", concat!("harmony/", env!("CARGO_PKG_VERSION")), "-w", "\n%{http_code}", "-K", "-"]);
            c.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
            let mut child = c.spawn().map_err(|_| -1)?;
            if let Some(mut i) = child.stdin.take() {
                let _ = i.write_all(cfg.as_bytes());
            }
            let out = child.wait_with_output().map_err(|_| -1)?;
            if !out.status.success() {
                return Err(out.status.code().unwrap_or(-1));
            }
            let mut bytes = out.stdout;
            let cut = bytes.iter().rposition(|&b| b == b'\n').unwrap_or(0);
            let status = String::from_utf8_lossy(&bytes[cut..]).trim().parse().unwrap_or(0);
            bytes.truncate(cut);
            Ok((bytes, status))
        };
        // once more after a failure on the way, unless nothing listens (7) or the name is unknown (6): offline
        let (bytes, status) = match send() {
            Err(e) if e != 6 && e != 7 => send(),
            r => r,
        }
        .map_err(|e| LbError::new(-3, format!("Can't reach ListenBrainz (curl exit {e})")))?;
        let json: Option<Value> = serde_json::from_slice(&bytes).ok().filter(|v: &Value| v.is_object() || v.is_array());
        if status == 204 || (bytes.is_empty() && status / 100 == 2) {
            return Err(LbError::new(204, "ListenBrainz has not calculated these statistics yet."));
        }
        match json {
            Some(j) if status >= 400 || (j.is_object() && j.get("error").is_some() && j.get("payload").is_none()) => {
                let code = if status >= 400 { status } else { j.get("code").and_then(Value::as_i64).unwrap_or(-1) };
                let msg = j.get("error").or_else(|| j.get("message")).and_then(Value::as_str).unwrap_or_default();
                Err(LbError::new(code, msg))
            }
            Some(j) => Ok(j),
            None if status >= 400 => Err(LbError::new(status, format!("HTTP {status}"))),
            None => Err(LbError::new(-1, format!("Bad response (HTTP {status})"))),
        }
    }

    /// Who the token belongs to; an error when it is not one.
    pub fn validate_token(&self) -> Result<String, LbError> {
        let j = self.get("validate-token", &[])?;
        match (j["valid"].as_bool(), j["user_name"].as_str()) {
            (Some(true), Some(u)) if !u.is_empty() => Ok(u.to_string()),
            _ => Err(LbError::new(401, "That token is not valid.")),
        }
    }
}

/// A play waiting to be sent (config "listenbrainz.queue"; the Last.fm version's "lastfm.queue" has the same fields).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Pending {
    pub artist: String,
    pub track: String,
    #[serde(default)]
    pub album: String,
    pub timestamp: i64,
    #[serde(default)]
    pub duration: i64,
}

/// One listen of a submission; "playing now" ones carry no time.
fn listen_json(artist: &str, track: &str, album: &str, duration: i64, at: Option<i64>) -> Value {
    let mut info = json!({
        "media_player": "Harmony",
        "submission_client": "Harmony",
        "submission_client_version": env!("CARGO_PKG_VERSION"),
    });
    if duration > 0 {
        info["duration_ms"] = json!(duration * 1000);
    }
    let mut meta = json!({ "artist_name": artist, "track_name": track, "additional_info": info });
    if !album.is_empty() {
        meta["release_name"] = json!(album);
    }
    let mut l = json!({ "track_metadata": meta });
    if let Some(at) = at {
        l["listened_at"] = json!(at);
    }
    l
}

/// The body of submit-listens for "playing_now".
pub fn now_playing_body(artist: &str, track: &str, album: &str, duration: f64) -> Value {
    json!({ "listen_type": "playing_now", "payload": [listen_json(artist, track, album, duration.round() as i64, None)] })
}

/// The body of submit-listens for plays that were made some time ago ("import"; a single play is "single").
pub fn submit_body(batch: &[Pending]) -> Value {
    let payload: Vec<Value> = batch.iter().map(|p| listen_json(&p.artist, &p.track, &p.album, p.duration, Some(p.timestamp))).collect();
    json!({ "listen_type": if batch.len() == 1 { "single" } else { "import" }, "payload": payload })
}

/// A number ListenBrainz sends (or not at all).
pub(crate) fn int(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_i64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

fn str_of(v: Option<&Value>) -> String {
    v.and_then(Value::as_str).unwrap_or_default().to_string()
}

/// The picture of a release on the Cover Art Archive (250 px), from the ids ListenBrainz sends; None without them.
pub fn cover_url(release_mbid: Option<&str>, caa_id: Option<i64>) -> Option<String> {
    let (m, id) = (release_mbid.filter(|m| !m.is_empty())?, caa_id.filter(|&i| i > 0)?);
    Some(format!("https://coverartarchive.org/release/{m}/{id}-250.jpg"))
}

/// One entry of the user's ListenBrainz history: a listen (with when it was played) or a top recording (with its play
/// count). Kept on disk next to the other caches (listenbrainz_history.json).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LbEntry {
    pub artist: String,
    pub title: String,
    #[serde(default)]
    pub album: String,
    #[serde(default)]
    pub playcount: Option<i64>,
    /// Unix seconds of the listen.
    #[serde(default)]
    pub played_at: Option<i64>,
    /// The cover picture on the Cover Art Archive (None: ListenBrainz does not know the release).
    #[serde(default)]
    pub image: Option<String>,
    #[serde(default)]
    pub duration: Option<i64>,
    /// ListenBrainz said it is playing right now (on any device); not kept on disk.
    #[serde(skip)]
    pub now_playing: bool,
}

fn positive(v: Option<&Value>) -> Option<i64> {
    int(v).filter(|&n| n > 0)
}

/// An item of GET user/{u}/listens or playing-now.
pub fn listen_entry(l: &Value) -> LbEntry {
    let m = &l["track_metadata"];
    let (info, map) = (&m["additional_info"], &m["mbid_mapping"]);
    let release = map.get("caa_release_mbid").or_else(|| map.get("release_mbid")).and_then(Value::as_str);
    LbEntry {
        artist: str_of(m.get("artist_name")),
        title: str_of(m.get("track_name")),
        album: str_of(m.get("release_name")),
        played_at: positive(l.get("listened_at")),
        image: cover_url(release, int(map.get("caa_id"))),
        duration: positive(info.get("duration_ms")).map(|ms| (ms as f64 / 1000.0).round() as i64).or_else(|| positive(info.get("duration"))),
        now_playing: l.get("playing_now").and_then(Value::as_bool) == Some(true),
        ..Default::default()
    }
}

/// An item of the recordings of GET stats/user/{u}/recordings.
pub fn recording_entry(r: &Value) -> LbEntry {
    LbEntry {
        artist: str_of(r.get("artist_name")),
        title: str_of(r.get("track_name")),
        album: str_of(r.get("release_name")),
        playcount: int(r.get("listen_count")),
        image: cover_url(r.get("caa_release_mbid").and_then(Value::as_str), int(r.get("caa_id"))),
        ..Default::default()
    }
}

impl Conn {
    /// The user's last [count] listens (at most 1000), newest first; what is playing now comes first, undated.
    pub fn recent(&self, user: &str, count: usize) -> Result<Vec<LbEntry>, LbError> {
        let j = self.get_for(&format!("user/{}/listens", segment(user)), &[("count", count.min(1000).to_string())], 40)?;
        let mut out: Vec<LbEntry> = Vec::new();
        // what plays now is a call of its own; failing to ask is no reason to lose the history
        if let Ok(p) = self.get(&format!("user/{}/playing-now", segment(user)), &[]) {
            out.extend(p["payload"]["listens"].as_array().into_iter().flatten().map(listen_entry).map(|e| LbEntry { now_playing: true, ..e }));
        }
        out.extend(j["payload"]["listens"].as_array().into_iter().flatten().map(listen_entry));
        out.retain(|e| !e.title.is_empty());
        Ok(out)
    }

    /// The user's [count] most played recordings of all time (at most 1000).
    pub fn top_recordings(&self, user: &str, count: usize) -> Result<Vec<LbEntry>, LbError> {
        let q = [("range", "all_time".to_string()), ("count", count.min(1000).to_string())];
        let j = self.get_for(&format!("stats/user/{}/recordings", segment(user)), &q, 40)?;
        Ok(j["payload"]["recordings"].as_array().into_iter().flatten().map(recording_entry).filter(|e| !e.title.is_empty()).collect())
    }

    /// The profile totals Settings shows: how many listens, artists, albums and tracks, as of [at] (ms).
    pub fn user_stats(&self, user: &str, at: i64) -> Result<Value, LbError> {
        let u = segment(user);
        let listens = int(self.get(&format!("user/{u}/listen-count"), &[])?["payload"].get("count")).unwrap_or(0);
        let total = |kind: &str, field: &str| -> Option<i64> {
            let q = [("range", "all_time".to_string()), ("count", "1".to_string())];
            int(self.get(&format!("stats/user/{u}/{kind}"), &q).ok()?["payload"].get(field))
        };
        Ok(json!({
            "scrobbles": listens,
            "artists": total("artists", "total_artist_count"),
            "albums": total("releases", "total_release_count"),
            "tracks": total("recordings", "total_recording_count"),
            "at": at,
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Read};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};

    /// Answers each request with the next reply, and keeps what it got (the request line, the Authorization header
    /// and the body).
    pub(crate) fn server(replies: Vec<(u16, &'static str)>) -> (String, Arc<Mutex<Vec<String>>>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}/1/", l.local_addr().unwrap());
        let got = Arc::new(Mutex::new(Vec::new()));
        let g = got.clone();
        std::thread::spawn(move || {
            for ((status, reply), conn) in replies.into_iter().zip(l.incoming()) {
                let mut c = conn.unwrap();
                let mut r = BufReader::new(c.try_clone().unwrap());
                let mut first = String::new();
                r.read_line(&mut first).unwrap();
                let (mut len, mut auth) = (0, String::new());
                loop {
                    let mut h = String::new();
                    r.read_line(&mut h).unwrap();
                    if h.trim().is_empty() {
                        break;
                    }
                    let low = h.to_ascii_lowercase();
                    if let Some(v) = low.strip_prefix("content-length:") {
                        len = v.trim().parse().unwrap();
                    }
                    if low.starts_with("authorization:") {
                        auth = h.trim().to_string();
                    }
                }
                let mut body = vec![0; len];
                r.read_exact(&mut body).unwrap();
                let line = first.trim().trim_end_matches(" HTTP/1.1");
                g.lock().unwrap().push(format!("{line} [{auth}] {}", String::from_utf8_lossy(&body)));
                write!(c, "HTTP/1.1 {status} X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{reply}", reply.len()).unwrap();
            }
        });
        (base, got)
    }

    fn conn(base: &str) -> Conn {
        Conn { base: base.into(), token: "tok\"en".into() }
    }

    #[test]
    fn sends_the_token_and_json_and_reads_errors_and_bad_replies() {
        let (base, got) = server(vec![
            (200, r#"{"status":"ok"}"#),
            (401, r#"{"code":401,"error":"Invalid authorization token."}"#),
            (502, "<html>502</html>"),
            (200, "<html>challenge</html>"),
            (204, ""),
        ]);
        let c = conn(&base);
        let body = submit_body(&[Pending { artist: "A \"B\"".into(), track: "T\nU".into(), album: String::new(), timestamp: 5, duration: 200 }]);
        assert!(c.post("submit-listens", &body).is_ok());
        let e = c.get("validate-token", &[]).unwrap_err();
        assert_eq!((e.code, e.to_string()), (401, "ListenBrainz error 401: Invalid authorization token.".to_string()));
        assert!(e.unauthorized() && !e.momentary());
        let e = c.get(&format!("user/{}/listens", segment("a b")), &[("count", "2".into())]).unwrap_err();
        assert_eq!(e.code, 502);
        assert!(e.momentary());
        assert_eq!(c.get("x", &[]).unwrap_err().code, -1);
        assert_eq!(c.get("stats", &[]).unwrap_err().code, 204);
        let got = got.lock().unwrap();
        assert!(got[0].starts_with("POST /1/submit-listens [Authorization: Token tok\"en] {"), "{}", got[0]);
        let sent: Value = serde_json::from_str(got[0].split_once("] ").unwrap().1).unwrap();
        assert_eq!(sent["listen_type"], "single");
        assert_eq!(sent["payload"][0]["listened_at"], 5);
        assert_eq!(sent["payload"][0]["track_metadata"]["artist_name"], "A \"B\"");
        assert_eq!(sent["payload"][0]["track_metadata"]["track_name"], "T\nU");
        assert_eq!(sent["payload"][0]["track_metadata"]["additional_info"]["duration_ms"], 200_000);
        assert!(sent["payload"][0]["track_metadata"].get("release_name").is_none());
        assert!(got[2].starts_with("GET /1/user/a%20b/listens?count=2 [Authorization"), "{}", got[2]);
    }

    #[test]
    fn nothing_listening_is_offline() {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}/1/", l.local_addr().unwrap());
        drop(l);
        let e = conn(&base).validate_token().unwrap_err();
        assert_eq!(e.code, -3);
    }

    #[test]
    fn validates_a_token() {
        let (base, _) = server(vec![
            (200, r#"{"code":200,"message":"Token valid.","valid":true,"user_name":"rob"}"#),
            (200, r#"{"code":200,"message":"Token invalid.","valid":false}"#),
        ]);
        assert_eq!(conn(&base).validate_token().unwrap(), "rob");
        assert_eq!(conn(&base).validate_token().unwrap_err().code, 401);
    }

    #[test]
    fn submissions_number_their_plays_and_playing_now_has_no_time() {
        let p = |t: &str, a: &str, ts: i64| Pending { artist: "Band".into(), track: t.into(), album: a.into(), timestamp: ts, duration: 0 };
        let b = submit_body(&[p("One", "Record", 10), p("Two", "", 20)]);
        assert_eq!(b["listen_type"], "import");
        assert_eq!(b["payload"][0]["track_metadata"]["release_name"], "Record");
        assert_eq!(b["payload"][1]["listened_at"], 20);
        assert!(b["payload"][1]["track_metadata"]["additional_info"].get("duration_ms").is_none());
        let n = now_playing_body("Band", "One", "Record", 215.6);
        assert_eq!(n["listen_type"], "playing_now");
        assert!(n["payload"][0].get("listened_at").is_none());
        assert_eq!(n["payload"][0]["track_metadata"]["additional_info"]["duration_ms"], 216_000);
    }

    #[test]
    fn reads_listens_and_recordings_and_skips_what_has_no_cover() {
        let l = json!({"listened_at": 1700000000, "track_metadata": {"artist_name": "Band", "track_name": "Song", "release_name": "Record",
            "additional_info": {"duration_ms": 215500},
            "mbid_mapping": {"caa_id": 77, "caa_release_mbid": "abc"}}});
        let e = listen_entry(&l);
        assert_eq!((e.artist.as_str(), e.title.as_str(), e.album.as_str()), ("Band", "Song", "Record"));
        assert_eq!((e.played_at, e.duration, e.now_playing), (Some(1700000000), Some(216), false));
        assert_eq!(e.image.as_deref(), Some("https://coverartarchive.org/release/abc/77-250.jpg"));
        let bare = listen_entry(&json!({"playing_now": true, "track_metadata": {"artist_name": "B", "track_name": "S"}}));
        assert_eq!((bare.played_at, bare.image, bare.now_playing), (None, None, true));
        let r = recording_entry(&json!({"track_name": "Song", "artist_name": "Band", "listen_count": 243, "caa_id": null}));
        assert_eq!((r.playcount, r.image), (Some(243), None));
        let c: LbEntry = serde_json::from_value(json!({"artist": "a", "title": "t", "playedAt": 5, "image": null, "duration": 200})).unwrap();
        assert_eq!((c.played_at, c.duration), (Some(5), Some(200)));
    }

    #[test]
    fn history_comes_with_what_plays_now_and_the_totals_from_four_calls() {
        let (base, got) = server(vec![
            (200, r#"{"payload":{"listens":[{"listened_at":9,"track_metadata":{"artist_name":"A","track_name":"Old"}}]}}"#),
            (200, r#"{"payload":{"listens":[{"playing_now":true,"track_metadata":{"artist_name":"A","track_name":"Now"}}]}}"#),
            (200, r#"{"payload":{"count":1234}}"#),
            (200, r#"{"payload":{"total_artist_count":5}}"#),
            (200, r#"{"payload":{"total_release_count":6}}"#),
            (204, ""),
        ]);
        let c = conn(&base);
        let h = c.recent("rob", 1000).unwrap();
        assert_eq!(h.iter().map(|e| (e.title.as_str(), e.now_playing)).collect::<Vec<_>>(), vec![("Now", true), ("Old", false)]);
        let s = c.user_stats("rob", 7).unwrap();
        assert_eq!((s["scrobbles"].as_i64(), s["artists"].as_i64(), s["albums"].as_i64(), s["tracks"].is_null()), (Some(1234), Some(5), Some(6), true));
        assert!(got.lock().unwrap()[3].contains("/1/stats/user/rob/artists?range=all_time&count=1"));
    }
}

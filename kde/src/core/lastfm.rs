// Last.fm with the user's own API key and shared secret, as the Flutter version: the desktop sign-in (a token the user
// approves in the browser, then a session), "now playing", and scrobbles that wait in a queue until Last.fm takes them.
// Calls run curl with the request on its standard input, so the session key and signature never show on a command line.
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::Write;
use std::process::{Command, Stdio};

pub const API: &str = "https://ws.audioscrobbler.com/2.0/";
pub const AUTH: &str = "https://www.last.fm/api/auth/";

/// Last.fm's own error (its code and message), -1 for a reply that is not an answer, -3 for no answer at all.
#[derive(Debug, Clone, PartialEq)]
pub struct FmError {
    pub code: i64,
    pub message: String,
}

impl std::fmt::Display for FmError {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        if self.code == -3 {
            write!(f, "{}", self.message)
        } else {
            write!(f, "Last.fm error {}: {}", self.code, self.message)
        }
    }
}

impl FmError {
    fn new(code: i64, message: impl Into<String>) -> FmError {
        FmError { code, message: message.into() }
    }
    /// Service trouble or the rate limit: worth trying again later.
    pub fn momentary(&self) -> bool {
        matches!(self.code, -1 | 8 | 11 | 16 | 29)
    }
}

/// The credentials a call is made with.
#[derive(Clone, Default)]
pub struct Keys {
    pub api_key: String,
    pub secret: String,
    pub session: String,
}

/// A play waiting to be sent (config "lastfm.queue").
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

/// api_sig: the md5 of every parameter but `format` and `callback`, sorted by name, as name and value, then the secret.
pub fn sign(params: &[(String, String)], secret: &str) -> String {
    let mut p: Vec<&(String, String)> = params.iter().filter(|(k, _)| k != "format" && k != "callback").collect();
    p.sort_by(|a, b| a.0.cmp(&b.0));
    let mut s = String::new();
    for (k, v) in p {
        s.push_str(k);
        s.push_str(v);
    }
    s.push_str(secret);
    format!("{:x}", md5::compute(s.as_bytes()))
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

/// Calls [method] (blocking). A signed call carries api_sig; a post sends the parameters as a form.
pub fn call(base: &str, keys: &Keys, method: &str, extra: Vec<(String, String)>, post: bool, signed: bool) -> Result<Value, FmError> {
    let mut params = vec![("method".to_string(), method.to_string()), ("api_key".to_string(), keys.api_key.clone())];
    params.extend(extra);
    if signed {
        let sig = sign(&params, &keys.secret);
        params.push(("api_sig".into(), sig));
    }
    params.push(("format".into(), "json".into()));
    let body = params.iter().map(|(k, v)| format!("{}={}", encode(k), encode(v))).collect::<Vec<_>>().join("&");
    let send = || -> Result<(Vec<u8>, String), i32> {
        let mut c = Command::new("curl");
        c.args(["-s", "--connect-timeout", "8", "--max-time", "15", "-A", "harmony/0.1", "-w", "\n%{http_code}"]);
        if post {
            c.args(["-H", "Content-Type: application/x-www-form-urlencoded; charset=utf-8"]);
        } else {
            c.arg("-G");
        }
        c.args(["--data-binary", "@-", base]).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
        let mut child = c.spawn().map_err(|_| -1)?;
        if let Some(mut i) = child.stdin.take() {
            let _ = i.write_all(body.as_bytes());
        }
        let out = child.wait_with_output().map_err(|_| -1)?;
        if !out.status.success() {
            return Err(out.status.code().unwrap_or(-1));
        }
        let mut bytes = out.stdout;
        let cut = bytes.iter().rposition(|&b| b == b'\n').unwrap_or(0);
        let status = String::from_utf8_lossy(&bytes[cut..]).trim().to_string();
        bytes.truncate(cut);
        Ok((bytes, status))
    };
    // once more after a failure on the way, unless nothing listens (7) or the name is unknown (6): offline
    let (bytes, status) = match send() {
        Err(e) if e != 6 && e != 7 => send(),
        r => r,
    }
    .map_err(|e| FmError::new(-3, format!("Can't reach Last.fm (curl exit {e})")))?;
    let json: Value = serde_json::from_slice(&bytes)
        .ok()
        .filter(Value::is_object)
        .ok_or_else(|| FmError::new(-1, format!("Bad response (HTTP {status})")))?;
    if let Some(code) = json.get("error").and_then(Value::as_i64) {
        let msg = json.get("message").and_then(Value::as_str).unwrap_or_default();
        return Err(FmError::new(code, msg));
    }
    Ok(json)
}

pub fn auth_url(auth_base: &str, api_key: &str, token: &str) -> String {
    format!("{auth_base}?api_key={}&token={}", encode(api_key), encode(token))
}

pub fn now_playing_params(artist: &str, track: &str, album: &str, duration: f64, sk: &str) -> Vec<(String, String)> {
    let mut p = vec![("artist".to_string(), artist.to_string()), ("track".to_string(), track.to_string())];
    if !album.is_empty() {
        p.push(("album".into(), album.into()));
    }
    if duration > 0.0 {
        p.push(("duration".into(), format!("{}", duration.round() as i64)));
    }
    p.push(("sk".into(), sk.into()));
    p
}

/// track.scrobble's parameters for up to 50 plays.
pub fn scrobble_params(batch: &[Pending], sk: &str) -> Vec<(String, String)> {
    let mut p = vec![("sk".to_string(), sk.to_string())];
    for (i, s) in batch.iter().enumerate() {
        p.push((format!("artist[{i}]"), s.artist.clone()));
        p.push((format!("track[{i}]"), s.track.clone()));
        p.push((format!("timestamp[{i}]"), s.timestamp.to_string()));
        if !s.album.is_empty() {
            p.push((format!("album[{i}]"), s.album.clone()));
        }
        if s.duration > 0 {
            p.push((format!("duration[{i}]"), s.duration.to_string()));
        }
    }
    p
}

/// A number Last.fm sends as a string (or not at all).
fn int(v: Option<&Value>) -> Option<i64> {
    match v? {
        Value::Number(n) => n.as_i64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

/// The profile totals of user.getInfo's `user`, as Settings shows them; `at` is when they were fetched (ms).
pub fn user_stats(user: &Value, at: i64) -> Value {
    let reg = user.get("registered");
    json!({
        "scrobbles": int(user.get("playcount")).unwrap_or(0),
        "artists": int(user.get("artist_count")).unwrap_or(0),
        "albums": int(user.get("album_count")).unwrap_or(0),
        "tracks": int(user.get("track_count")).unwrap_or(0),
        "registered": reg.and_then(|r| int(r.get("unixtime")).or_else(|| int(r.get("#text")))),
        "at": at,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{BufRead, BufReader, Read};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};

    fn s(k: &str, v: &str) -> (String, String) {
        (k.into(), v.into())
    }

    #[test]
    fn signs_sorted_parameters_without_format_and_encodes_as_a_form() {
        let p = vec![s("method", "auth.getSession"), s("api_key", "k"), s("token", "t"), s("format", "json")];
        assert_eq!(sign(&p, "sec"), format!("{:x}", md5::compute("api_keykmethodauth.getSessiontokentsec")));
        assert_eq!(encode("Sigur Rós & co/1"), "Sigur+R%C3%B3s+%26+co%2F1");
    }

    #[test]
    fn scrobble_batches_number_their_plays_and_skip_empty_fields() {
        let b = [
            Pending { artist: "A".into(), track: "T".into(), album: "".into(), timestamp: 5, duration: 0 },
            Pending { artist: "B".into(), track: "U".into(), album: "L".into(), timestamp: 6, duration: 200 },
        ];
        assert_eq!(
            scrobble_params(&b, "sk"),
            vec![s("sk", "sk"), s("artist[0]", "A"), s("track[0]", "T"), s("timestamp[0]", "5"), s("artist[1]", "B"),
                 s("track[1]", "U"), s("timestamp[1]", "6"), s("album[1]", "L"), s("duration[1]", "200")]
        );
    }

    #[test]
    fn reads_the_profile_totals_from_strings() {
        let u = json!({"playcount": "1234", "artist_count": "5", "album_count": 6, "track_count": "7",
                       "registered": {"unixtime": "1500000000", "#text": 1500000000}});
        let st = user_stats(&u, 9);
        assert_eq!(st["scrobbles"], 1234);
        assert_eq!(st["albums"], 6);
        assert_eq!(st["registered"], 1500000000);
    }

    /// Answers each request with the next reply, and keeps the bodies it got.
    fn server(replies: Vec<&'static str>) -> (String, Arc<Mutex<Vec<String>>>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}/2.0/", l.local_addr().unwrap());
        let got = Arc::new(Mutex::new(Vec::new()));
        let g = got.clone();
        std::thread::spawn(move || {
            for (reply, conn) in replies.into_iter().zip(l.incoming()) {
                let mut c = conn.unwrap();
                let mut r = BufReader::new(c.try_clone().unwrap());
                let mut first = String::new();
                r.read_line(&mut first).unwrap();
                let mut len = 0;
                loop {
                    let mut h = String::new();
                    r.read_line(&mut h).unwrap();
                    if h.trim().is_empty() {
                        break;
                    }
                    if let Some(v) = h.to_ascii_lowercase().strip_prefix("content-length:") {
                        len = v.trim().parse().unwrap();
                    }
                }
                let mut body = vec![0; len];
                r.read_exact(&mut body).unwrap();
                let line = first.trim().trim_end_matches(" HTTP/1.1");
                g.lock().unwrap().push(format!("{line} {}", String::from_utf8_lossy(&body)));
                let status = if reply.contains("\"error\"") { "403 Forbidden" } else { "200 OK" };
                write!(c, "HTTP/1.1 {status}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{reply}", reply.len()).unwrap();
            }
        });
        (base, got)
    }

    #[test]
    fn posts_signed_forms_and_reads_errors_and_bad_replies() {
        let (base, got) = server(vec![r#"{"scrobbles":{}}"#, r#"{"error":9,"message":"Invalid session key"}"#, "<html>502</html>"]);
        let k = Keys { api_key: "key".into(), secret: "sec".into(), session: "sk".into() };
        assert!(call(&base, &k, "track.scrobble", vec![s("sk", "sk")], true, true).is_ok());
        let e = call(&base, &k, "track.scrobble", vec![], true, true).unwrap_err();
        assert_eq!((e.code, e.to_string()), (9, "Last.fm error 9: Invalid session key".to_string()));
        let e = call(&base, &k, "user.getInfo", vec![s("user", "a b")], false, false).unwrap_err();
        assert_eq!(e.code, -1);
        let got = got.lock().unwrap();
        assert!(got[0].starts_with("POST /2.0/ method=track.scrobble&api_key=key&sk=sk&api_sig="), "{}", got[0]);
        assert!(got[2].starts_with("GET /2.0/?method=user.getInfo&api_key=key&user=a+b&format=json"), "{}", got[2]);
    }

    #[test]
    fn nothing_listening_is_offline() {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}/2.0/", l.local_addr().unwrap());
        drop(l);
        let e = call(&base, &Keys::default(), "auth.getToken", vec![], false, true).unwrap_err();
        assert_eq!(e.code, -3);
    }
}

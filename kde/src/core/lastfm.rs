// Last.fm scrobbling with the user's own API key and shared secret: the desktop sign-in (a token the user approves in
// the browser, then a session), "now playing" and scrobbles. Only these methods are free; reading the history back is
// not, which is why the charts and lists come from ListenBrainz. Calls run curl with the request on its standard input,
// so the session key and signature never show on a command line.
use super::listenbrainz::{encode, Pending};
use serde_json::Value;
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
        if self.code < 0 {
            write!(f, "{}", self.message)
        } else {
            write!(f, "Last.fm error {}: {}", self.code, self.message)
        }
    }
}

impl FmError {
    /// The session was refused: the user has to sign in again.
    pub fn unauthorized(&self) -> bool {
        self.code == 9
    }
    /// The plays themselves are wrong (invalid parameters or resource), so sending them again cannot help. Everything
    /// else (offline, Last.fm's trouble, the rate limit, a bad key or session) keeps them for later.
    pub fn refuses_plays(&self) -> bool {
        matches!(self.code, 6 | 7)
    }
}

/// The credentials a call is made with.
#[derive(Clone, Default)]
pub struct Keys {
    pub api_key: String,
    pub secret: String,
    pub session: String,
}

/// api_sig: the md5 of every parameter but `format` and `callback`, sorted by name, as name and value, then the secret.
pub fn sign(params: &[(String, String)], secret: &str) -> String {
    let mut p: Vec<&(String, String)> = params.iter().filter(|(k, _)| k != "format" && k != "callback").collect();
    p.sort_by(|a, b| a.0.cmp(&b.0));
    let mut s: String = p.iter().map(|(k, v)| format!("{k}{v}")).collect();
    s.push_str(secret);
    format!("{:x}", md5::compute(s.as_bytes()))
}

/// Calls [method] (blocking) as a signed POST of a form.
pub fn call(base: &str, keys: &Keys, method: &str, extra: Vec<(String, String)>) -> Result<Value, FmError> {
    let mut params = vec![("method".to_string(), method.to_string()), ("api_key".to_string(), keys.api_key.clone())];
    params.extend(extra);
    let sig = sign(&params, &keys.secret);
    params.push(("api_sig".into(), sig));
    params.push(("format".into(), "json".into()));
    let body = params.iter().map(|(k, v)| format!("{}={}", encode(k), encode(v))).collect::<Vec<_>>().join("&");
    let send = || -> Result<(Vec<u8>, String), i32> {
        let mut c = Command::new("curl");
        c.args(["-s", "--connect-timeout", "8", "--max-time", "20", "-A", concat!("harmony/", env!("CARGO_PKG_VERSION")), "-w", "\n%{http_code}"]);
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
    .map_err(|e| FmError { code: -3, message: format!("Can't reach Last.fm (curl exit {e})") })?;
    let json: Value = serde_json::from_slice(&bytes)
        .ok()
        .filter(Value::is_object)
        .ok_or_else(|| FmError { code: -1, message: format!("Bad response from Last.fm (HTTP {status})") })?;
    if let Some(code) = json.get("error").and_then(Value::as_i64) {
        let message = json.get("message").and_then(Value::as_str).unwrap_or_default().to_string();
        return Err(FmError { code, message });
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signs_sorted_parameters_without_format() {
        let p: Vec<(String, String)> = [("method", "m"), ("api_key", "k"), ("format", "json")].iter().map(|(a, b)| (a.to_string(), b.to_string())).collect();
        assert_eq!(sign(&p, "s"), format!("{:x}", md5::compute("api_keykmethodms")));
    }

    #[test]
    fn keeps_plays_unless_they_are_the_problem() {
        for (code, refused) in [(-3, false), (9, false), (10, false), (11, false), (29, false), (6, true)] {
            assert_eq!(FmError { code, message: String::new() }.refuses_plays(), refused, "{code}");
        }
    }
}

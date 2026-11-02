// Last.fm with the user's own API key and shared secret, as the Flutter version: the desktop sign-in (a token the user
// approves in the browser, then a session), "now playing", and scrobbles that wait in a queue until Last.fm takes them.
// Calls run curl with the request on its standard input, so the session key and signature never show on a command line.
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::io::Write;
use std::process::{Command, Stdio};
use std::sync::OnceLock;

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
    pub fn new(code: i64, message: impl Into<String>) -> FmError {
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
    call_for(base, keys, method, extra, post, signed, 15)
}

/// [call] that waits up to [max_secs] for the reply (a chart of a whole year is long).
pub fn call_for(
    base: &str,
    keys: &Keys,
    method: &str,
    extra: Vec<(String, String)>,
    post: bool,
    signed: bool,
    max_secs: u32,
) -> Result<Value, FmError> {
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
        c.args(["-s", "--connect-timeout", "8", "--max-time", &max_secs.to_string(), "-A", concat!("harmony/", env!("CARGO_PKG_VERSION")), "-w", "\n%{http_code}"]);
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
pub(crate) fn int(v: Option<&Value>) -> Option<i64> {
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

/// One entry of the user's Last.fm history: a scrobble (with when it was played) or a top track (with its play count),
/// with what else Last.fm sends for it. Kept on disk as the Flutter version keeps it (lastfm_history.json).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FmEntry {
    pub artist: String,
    pub title: String,
    #[serde(default)]
    pub album: String,
    #[serde(default)]
    pub playcount: Option<i64>,
    /// Unix seconds of the scrobble.
    #[serde(default)]
    pub played_at: Option<i64>,
    /// The cover picture on Last.fm's servers (None: only its grey placeholder).
    #[serde(default)]
    pub image: Option<String>,
    #[serde(default)]
    pub duration: Option<i64>,
    /// Last.fm said it is playing right now (on any device); not kept on disk.
    #[serde(skip)]
    pub now_playing: bool,
}

/// Artist and album come as a plain string, or as {"#text": …} / {"name": …}.
pub(crate) fn text(v: Option<&Value>) -> String {
    match v {
        Some(Value::Object(m)) => m.get("#text").or_else(|| m.get("name")).map(|x| text(Some(x))).unwrap_or_default(),
        Some(Value::String(s)) => s.clone(),
        Some(Value::Number(n)) => n.to_string(),
        _ => String::new(),
    }
}

/// A positive whole number, or None.
fn secs(v: Option<&Value>) -> Option<i64> {
    int(v).filter(|&n| n > 0)
}

/// The "large" (174 px) picture of Last.fm's list of {"#text": url, "size": …}, else the biggest; never its placeholder.
pub(crate) fn image(v: Option<&Value>) -> Option<String> {
    let (mut any, mut large) = (None, None);
    for i in v?.as_array()? {
        let u = i.get("#text").and_then(Value::as_str).unwrap_or_default();
        if u.is_empty() || u.contains("2a96cbd8b46e442fc41c2b86b821562f") {
            continue;
        }
        any = Some(u.to_string());
        if i.get("size").and_then(Value::as_str) == Some("large") {
            large = Some(u.to_string());
        }
    }
    large.or(any)
}

/// A track of user.getRecentTracks.
pub fn recent_entry(t: &Value) -> FmEntry {
    FmEntry {
        artist: text(t.get("artist")),
        title: text(t.get("name")),
        album: text(t.get("album")),
        played_at: secs(t.get("date").and_then(|d| d.get("uts"))),
        image: image(t.get("image")),
        now_playing: t.get("@attr").and_then(|a| a.get("nowplaying")).and_then(Value::as_str) == Some("true"),
        ..Default::default()
    }
}

/// A track of user.getTopTracks.
pub fn top_entry(t: &Value) -> FmEntry {
    FmEntry {
        artist: text(t.get("artist")),
        title: text(t.get("name")),
        playcount: int(t.get("playcount")),
        duration: secs(t.get("duration")),
        image: image(t.get("image")),
        ..Default::default()
    }
}

/// Up to [max_pages] pages of 200 of a user's list ([key]: "recenttracks", "toptracks"), in order.
pub fn pages(
    base: &str,
    keys: &Keys,
    method: &str,
    user: &str,
    extra: &[(&str, &str)],
    key: &str,
    max_pages: u32,
    entry: fn(&Value) -> FmEntry,
) -> Result<Vec<FmEntry>, FmError> {
    let mut out = Vec::new();
    for page in 1..=max_pages {
        let mut p = vec![("user".to_string(), user.to_string()), ("limit".into(), "200".into()), ("page".into(), page.to_string())];
        p.extend(extra.iter().map(|(k, v)| (k.to_string(), v.to_string())));
        let j = call(base, keys, method, p, false, false)?;
        let list = &j[key]["track"];
        // a single track comes back as an object
        let tracks: Vec<&Value> = match list {
            Value::Array(a) => a.iter().collect(),
            Value::Object(_) => vec![list],
            _ => vec![],
        };
        if tracks.is_empty() {
            break;
        }
        out.extend(tracks.into_iter().map(entry).filter(|e| !e.title.is_empty()));
        if page as i64 >= int(j[key]["@attr"].get("totalPages")).unwrap_or(page as i64) {
            break;
        }
    }
    Ok(out)
}

/// An object or a list of them (Last.fm sends a single entry as the object itself), as a list.
pub(crate) fn maps(v: Option<&Value>) -> Vec<&Value> {
    match v {
        Some(Value::Array(a)) => a.iter().filter(|x| x.is_object()).collect(),
        Some(o @ Value::Object(_)) => vec![o],
        _ => vec![],
    }
}

fn tags(v: Option<&Value>) -> Vec<String> {
    maps(v.and_then(|b| b.get("tag"))).into_iter().map(|t| text(t.get("name"))).filter(|t| !t.is_empty()).collect()
}

/// Last.fm's wiki text is HTML ending in a "Read more on Last.fm" link and a license line. This is the text alone.
pub fn clean_wiki(html: &str) -> String {
    static RE: OnceLock<[Regex; 5]> = OnceLock::new();
    let [more, br, tag, ent, license] = RE.get_or_init(|| {
        [
            Regex::new(r"(?i)<a [^>]*>\s*Read more on Last\.fm\s*</a>\.?").unwrap(),
            Regex::new(r"(?i)<br\s*/?>").unwrap(),
            Regex::new(r"<[^>]*>").unwrap(),
            Regex::new(r"&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);").unwrap(),
            Regex::new(r"[ \t]*User-contributed text is available[^\n]*").unwrap(),
        ]
    });
    let s = more.replace_all(html, "");
    let s = br.replace_all(&s, "\n");
    let s = tag.replace_all(&s, "");
    let s = ent.replace_all(&s, |c: &regex::Captures| {
        let e = &c[1];
        let ch = if let Some(h) = e.strip_prefix("#x") {
            u32::from_str_radix(h, 16).ok().and_then(char::from_u32)
        } else if let Some(d) = e.strip_prefix('#') {
            d.parse().ok().and_then(char::from_u32)
        } else {
            match e {
                "amp" => Some('&'),
                "quot" => Some('"'),
                "apos" => Some('\''),
                "lt" => Some('<'),
                "gt" => Some('>'),
                "nbsp" => Some(' '),
                "ndash" => Some('–'),
                "mdash" => Some('—'),
                "hellip" => Some('…'),
                "rsquo" => Some('’'),
                "lsquo" => Some('‘'),
                "rdquo" => Some('”'),
                "ldquo" => Some('“'),
                _ => None,
            }
        };
        ch.map_or(c[0].to_string(), |c| c.to_string())
    });
    let s = license.replace_all(&s, "");
    let mut out = s.split('\n').map(str::trim).collect::<Vec<_>>().join("\n");
    while out.contains("\n\n\n") {
        out = out.replace("\n\n\n", "\n\n");
    }
    out.trim().to_string()
}

fn wiki(v: Option<&Value>) -> String {
    let Some(b) = v.filter(|b| b.is_object()) else { return String::new() };
    let full = clean_wiki(&text(b.get("content")));
    if full.is_empty() {
        clean_wiki(&text(b.get("summary")))
    } else {
        full
    }
}

/// What Last.fm knows about a track, an artist or an album ([kind]), from the `track`, `artist` or `album` of
/// track.getInfo, artist.getInfo or album.getInfo, as the details popup shows it.
pub fn details(kind: &str, v: &Value) -> Value {
    let stats = if kind == "artist" { v.get("stats").unwrap_or(&Value::Null) } else { v };
    let album = v.get("album").filter(|a| a.is_object());
    let image = match kind {
        "track" => album.and_then(|a| image(a.get("image"))),
        _ => image(v.get("image")),
    };
    let tracks: Vec<Value> = maps(v.get("tracks").and_then(|t| t.get("track")))
        .into_iter()
        .enumerate()
        .filter(|(_, t)| !text(t.get("name")).is_empty())
        .map(|(i, t)| {
            json!({
                "rank": int(t.get("@attr").and_then(|a| a.get("rank"))).unwrap_or(i as i64 + 1),
                "name": text(t.get("name")),
                "artist": text(t.get("artist")),
                "seconds": secs(t.get("duration")),
            })
        })
        .collect();
    json!({
        "kind": kind,
        "name": text(v.get("name")),
        "artist": if kind == "artist" { String::new() } else { text(v.get("artist")) },
        "album": album.map(|a| text(a.get("title"))).unwrap_or_default(),
        "url": text(v.get("url")),
        "listeners": int(stats.get("listeners")),
        "playcount": int(stats.get("playcount")),
        "userPlaycount": int(stats.get("userplaycount")),
        "loved": text(v.get("userloved")) == "1",
        "tags": tags(v.get(if kind == "track" { "toptags" } else { "tags" })),
        "text": wiki(v.get(if kind == "artist" { "bio" } else { "wiki" })),
        // a track's length comes in milliseconds
        "duration": if kind == "track" { secs(v.get("duration")).map(|ms| (ms as f64 / 1000.0).round() as i64) } else { None },
        "image": image,
        "tracks": tracks,
    })
}

/// The entries of a list Last.fm sends for an artist, [reply] → [list] → [item] (artist.getTopTracks "toptracks" /
/// "track", artist.getTopAlbums "topalbums" / "album", artist.getSimilar "similarartists" / "artist").
pub fn items(reply: &Value, list: &str, item: &str) -> Vec<Value> {
    maps(reply.get(list).and_then(|l| l.get(item)))
        .into_iter()
        .enumerate()
        .filter(|(_, t)| !text(t.get("name")).is_empty())
        .map(|(i, t)| {
            json!({
                "rank": int(t.get("@attr").and_then(|a| a.get("rank"))).unwrap_or(i as i64 + 1),
                "name": text(t.get("name")),
                "artist": if item == "artist" { String::new() } else { text(t.get("artist")) },
                "playcount": int(t.get("playcount")),
                "listeners": int(t.get("listeners")),
                "match": t.get("match").and_then(|m| text(Some(m)).parse::<f64>().ok()),
                "image": image(t.get("image")),
            })
        })
        .collect()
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

    #[test]
    fn reads_history_entries_and_skips_the_placeholder_picture() {
        let t = json!({"artist": {"#text": "PVRIS"}, "name": "EVERGREEN", "album": {"#text": "EVERGREEN"},
                       "date": {"uts": "1792935846"}, "@attr": {"nowplaying": "true"},
                       "image": [{"#text": "https://x/34s/a.jpg", "size": "small"}, {"#text": "https://x/174s/a.jpg", "size": "large"}]});
        let e = recent_entry(&t);
        assert_eq!((e.artist.as_str(), e.album.as_str(), e.played_at, e.now_playing), ("PVRIS", "EVERGREEN", Some(1792935846), true));
        assert_eq!(e.image.as_deref(), Some("https://x/174s/a.jpg"));
        let t = json!({"artist": {"name": "Kendrick Lamar"}, "name": "euphoria", "playcount": "107", "duration": "0",
                       "image": [{"#text": "https://x/2a96cbd8b46e442fc41c2b86b821562f.png", "size": "large"}]});
        let e = top_entry(&t);
        assert_eq!((e.artist.as_str(), e.playcount, e.duration, e.image), ("Kendrick Lamar", Some(107), None, None));
        // the Flutter version's cache file reads as it is
        let c: FmEntry = serde_json::from_value(json!({"artist": "A", "title": "T", "album": "", "playcount": null,
            "playedAt": 5, "image": null, "duration": 200})).unwrap();
        assert_eq!((c.played_at, c.duration), (Some(5), Some(200)));
        assert_eq!(serde_json::to_value(&c).unwrap()["playedAt"], 5);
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

    #[test]
    fn details_read_a_track_an_artist_and_an_album() {
        let t = json!({"name": "Song", "artist": {"name": "Band"}, "url": "u", "duration": "215500", "listeners": "12",
            "playcount": "34", "userplaycount": "5", "userloved": "1", "album": {"title": "Record", "image": [{"#text": "x.png", "size": "large"}]},
            "toptags": {"tag": {"name": "rock"}}, "wiki": {"summary": "Hi &amp; bye <a href=\"l\">Read more on Last.fm</a>."}});
        let d = details("track", &t);
        assert_eq!((d["name"].as_str(), d["artist"].as_str(), d["album"].as_str()), (Some("Song"), Some("Band"), Some("Record")));
        assert_eq!((d["duration"].as_i64(), d["userPlaycount"].as_i64(), d["loved"].as_bool()), (Some(216), Some(5), Some(true)));
        assert_eq!((d["image"].as_str(), d["text"].as_str(), d["tags"][0].as_str()), (Some("x.png"), Some("Hi & bye"), Some("rock")));
        let a = details("artist", &json!({"name": "Band", "stats": {"listeners": "7", "playcount": "8"},
            "tags": {"tag": [{"name": "a"}, {"name": "b"}]}, "bio": {"content": "Line one<br/>Line two\n\n\n\nUser-contributed text is available under the CC"}}));
        assert_eq!((a["listeners"].as_i64(), a["playcount"].as_i64(), a["artist"].as_str()), (Some(7), Some(8), Some("")));
        assert_eq!(a["text"], "Line one\nLine two");
        assert_eq!(a["tags"], json!(["a", "b"]));
        let al = details("album", &json!({"name": "Record", "artist": "Band",
            "tracks": {"track": [{"name": "One", "duration": 200, "@attr": {"rank": 1}, "artist": {"name": "Band"}}, {"name": "Two", "duration": null}]}}));
        assert_eq!(al["tracks"], json!([{"rank": 1, "name": "One", "artist": "Band", "seconds": 200}, {"rank": 2, "name": "Two", "artist": "", "seconds": null}]));
    }

    #[test]
    fn lists_read_one_entry_or_many() {
        let r = json!({"similarartists": {"artist": [{"name": "X", "match": "0.5"}, {"name": ""}]}});
        assert_eq!(items(&r, "similarartists", "artist"), vec![json!({"rank": 1, "name": "X", "artist": "", "playcount": null,
            "listeners": null, "match": 0.5, "image": null})]);
        let r = json!({"toptracks": {"track": {"name": "T", "artist": {"name": "A"}, "playcount": "9", "@attr": {"rank": "3"}}}});
        let v = items(&r, "toptracks", "track");
        assert_eq!((v[0]["rank"].as_i64(), v[0]["artist"].as_str(), v[0]["playcount"].as_i64()), (Some(3), Some("A"), Some(9)));
    }
}

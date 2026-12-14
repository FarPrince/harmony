// What ListenBrainz knows about a track, an artist or an album, for the details popup: MusicBrainz's data about it
// (metadata/lookup and metadata/artist), how often everyone listened to it (popularity), and an artist's most listened
// tracks and albums. It has no wiki text, no similar artists and no per-user counts for single items, which Last.fm had.
// ListenBrainz asks for the user's token on these calls.
use super::listenbrainz::{cover_url, int, Conn, LbError};
use serde_json::{json, Value};

fn text(v: Option<&Value>) -> String {
    v.and_then(Value::as_str).unwrap_or_default().to_string()
}

/// [s], or [fallback] when it is empty.
fn or(s: String, fallback: &str) -> String {
    if s.is_empty() {
        fallback.to_string()
    } else {
        s
    }
}

/// The names of the tags of an item, the most voted first, at most [n] (a tag with no votes is not one).
fn tag_names(lists: &[&Value], n: usize) -> Vec<String> {
    let mut t: Vec<(i64, String)> = lists
        .iter()
        .filter_map(|l| l.as_array())
        .flatten()
        .filter_map(|t| Some((int(t.get("count")).unwrap_or(0), t.get("tag")?.as_str()?.to_string())))
        .filter(|(c, _)| *c > 0)
        .collect();
    t.sort_by(|a, b| b.0.cmp(&a.0));
    let mut out: Vec<String> = Vec::new();
    for (_, name) in t {
        if !out.iter().any(|o| o.eq_ignore_ascii_case(&name)) {
            out.push(name);
        }
        if out.len() == n {
            break;
        }
    }
    out
}

/// "Group from United Kingdom, active since 1991": what MusicBrainz says of an artist in a line.
fn artist_line(a: &Value) -> String {
    let kind = text(a.get("type"));
    let area = text(a.get("area"));
    let (begin, end) = (int(a.get("begin_year")), int(a.get("end_year")));
    let mut s = if kind.is_empty() { "Artist".to_string() } else { kind };
    if !area.is_empty() {
        s.push_str(&format!(" from {area}"));
    }
    match (begin, end) {
        (Some(b), Some(e)) => s.push_str(&format!(", active {b}–{e}")),
        (Some(b), None) => s.push_str(&format!(", active since {b}")),
        _ => {}
    }
    s
}

/// A track as the popup shows it, from metadata/lookup's reply. Also what an artist is looked up by: its MusicBrainz id.
pub fn track_details(artist: &str, track: &str, j: &Value) -> Value {
    let m = &j["metadata"];
    let release = &m["release"];
    let mbid = text(j.get("recording_mbid"));
    let length = int(m["recording"].get("length")).filter(|&l| l > 0);
    json!({
        "kind": "track",
        "name": or(text(j.get("recording_name")), track),
        "artist": or(text(j.get("artist_credit_name")), artist),
        "album": text(j.get("release_name")),
        "artistMbid": j["artist_mbids"].get(0).and_then(Value::as_str),
        "url": if mbid.is_empty() { Value::Null } else { json!(format!("https://musicbrainz.org/recording/{mbid}")) },
        "listeners": null,
        "playcount": null,
        "userPlaycount": null,
        "loved": false,
        "tags": tag_names(&[&m["tag"]["recording"], &m["tag"]["artist"]], 8),
        "text": "",
        "duration": length.map(|ms| (ms as f64 / 1000.0).round() as i64),
        "image": cover_url(release.get("caa_release_mbid").and_then(Value::as_str).or(j.get("release_mbid").and_then(Value::as_str)), int(release.get("caa_id"))),
        "tracks": [],
    })
}

/// An artist as the popup shows it, from metadata/artist's reply (a list of one) and the popularity figures.
pub fn artist_details(name: &str, meta: &Value, popularity: Option<&Value>) -> Value {
    let a = meta.get(0).unwrap_or(&Value::Null);
    let mbid = text(a.get("artist_mbid"));
    json!({
        "kind": "artist",
        "name": or(text(a.get("name")), name),
        "artist": "",
        "album": "",
        "url": if mbid.is_empty() { Value::Null } else { json!(format!("https://listenbrainz.org/artist/{mbid}/")) },
        "mbid": mbid,
        "listeners": popularity.and_then(|p| int(p.get("total_user_count"))),
        "playcount": popularity.and_then(|p| int(p.get("total_listen_count"))),
        "userPlaycount": null,
        "loved": false,
        "tags": tag_names(&[&a["tag"]["artist"]], 8),
        "text": artist_line(a),
        "duration": null,
        "image": null,
        "tracks": [],
    })
}

/// An album as the popup shows it. ListenBrainz cannot look an album up by its name, so this is what is known of it
/// already.
pub fn album_details(artist: &str, album: &str) -> Value {
    let q = format!("{artist} {album}");
    json!({
        "kind": "album",
        "name": album,
        "artist": artist,
        "album": "",
        "url": format!("https://musicbrainz.org/search?type=release_group&query={}", super::listenbrainz::encode(&q)),
        "listeners": null,
        "playcount": null,
        "userPlaycount": null,
        "loved": false,
        "tags": [],
        "text": "",
        "duration": null,
        "image": null,
        "tracks": [],
    })
}

/// The entries of the lists popularity sends for an artist, the first 50: its top recordings (named by
/// "recording_name") or top release groups (named by "release_group", an object, and made by "artist", another).
pub fn popular_items(reply: &Value, name_key: &str) -> Vec<Value> {
    let name_of = |t: &Value| match t.get(name_key) {
        Some(Value::String(s)) => s.clone(),
        Some(o) => text(o.get("name")),
        None => String::new(),
    };
    reply
        .as_array()
        .into_iter()
        .flatten()
        .filter(|t| !name_of(t).is_empty())
        .take(50)
        .enumerate()
        .map(|(i, t)| {
            let cover = t.get(name_key).filter(|o| o.is_object()).unwrap_or(t);
            let artist = t.get("artist_name").and_then(Value::as_str).map(String::from).unwrap_or_else(|| text(t["artist"].get("name")));
            json!({
                "rank": i as i64 + 1,
                "name": name_of(t),
                "artist": artist,
                "playcount": int(t.get("total_listen_count")),
                "listeners": int(t.get("total_user_count")),
                "match": null,
                "image": cover_url(cover.get("caa_release_mbid").and_then(Value::as_str), int(cover.get("caa_id"))),
            })
        })
        .collect()
}

impl Conn {
    /// MusicBrainz's data about a recording found by its names.
    pub fn lookup_track(&self, artist: &str, track: &str) -> Result<Value, LbError> {
        let q = [
            ("artist_name", artist.to_string()),
            ("recording_name", track.to_string()),
            ("metadata", "true".into()),
            ("inc", "artist tag release".into()),
        ];
        let j = self.get("metadata/lookup/", &q)?;
        if j.get("recording_mbid").is_none() && j.get("recording_name").is_none() {
            return Err(LbError::new(404, "ListenBrainz has no page for this."));
        }
        Ok(track_details(artist, track, &j))
    }

    /// The MusicBrainz id of the artist with this name, for when no track of theirs is at hand to find it through. This
    /// asks MusicBrainz itself (without the token) and takes only a near-certain match.
    pub fn find_artist_mbid(name: &str) -> Option<String> {
        let mb = Conn { base: "https://musicbrainz.org/ws/2/".into(), token: String::new() };
        let j = mb.get("artist", &[("query", format!("artist:\"{}\"", name.replace('"', ""))), ("fmt", "json".into()), ("limit", "3".into())]).ok()?;
        pick_artist(&j, name)
    }

    /// An artist by its MusicBrainz id, with how often it was listened to.
    pub fn artist(&self, name: &str, mbid: &str) -> Result<Value, LbError> {
        let meta = self.get("metadata/artist/", &[("artist_mbids", mbid.to_string()), ("inc", "artist tag".into())])?;
        if meta.get(0).is_none() {
            return Err(LbError::new(404, "ListenBrainz has no page for this."));
        }
        // the figures are a bonus: the page is shown without them
        let pop = self.post("popularity/artist", &json!({ "artist_mbids": [mbid] })).ok().and_then(|p| p.get(0).cloned().or(Some(p)));
        Ok(artist_details(name, &meta, pop.as_ref().filter(|p| p.get("total_listen_count").is_some())))
    }

    /// An artist's most listened recordings or release groups ([albums]).
    pub fn artist_top(&self, mbid: &str, albums: bool) -> Result<Vec<Value>, LbError> {
        let (path, key) = if albums { ("top-release-groups-for-artist", "release_group") } else { ("top-recordings-for-artist", "recording_name") };
        Ok(popular_items(&self.get_for(&format!("popularity/{path}/{mbid}"), &[], 30)?, key))
    }
}

/// The id of the best search hit that is the artist asked for.
fn pick_artist(j: &Value, name: &str) -> Option<String> {
    j["artists"].as_array()?.iter().find_map(|a| {
        let same = a["name"].as_str()?.to_lowercase() == name.to_lowercase();
        (same && a["score"].as_i64().unwrap_or(0) >= 90).then(|| a["id"].as_str().map(String::from)).flatten()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_artist_search_takes_only_the_exact_name() {
        let j = json!({"artists": [{"id": "x", "name": "Bonobos", "score": 100}, {"id": "b1", "name": "bonobo", "score": 98}]});
        assert_eq!(pick_artist(&j, "Bonobo").as_deref(), Some("b1"));
        assert_eq!(pick_artist(&j, "Nobody"), None);
    }

    #[test]
    fn a_track_comes_with_its_album_tags_and_length() {
        let j = json!({"artist_credit_name": "Bonobo", "artist_mbids": ["9a70"], "recording_mbid": "r1", "recording_name": "Kerala", "release_name": "Migration",
            "metadata": {"recording": {"length": 213400}, "release": {"caa_id": 5, "caa_release_mbid": "rel"},
                "tag": {"recording": [{"tag": "downtempo", "count": 3}, {"tag": "dud", "count": 0}], "artist": [{"tag": "electronic", "count": 8}, {"tag": "Downtempo", "count": 1}]}}});
        let d = track_details("bonobo", "kerala", &j);
        assert_eq!((d["name"].as_str(), d["artist"].as_str(), d["album"].as_str()), (Some("Kerala"), Some("Bonobo"), Some("Migration")));
        assert_eq!((d["duration"].as_i64(), d["artistMbid"].as_str()), (Some(213), Some("9a70")));
        assert_eq!(d["tags"], json!(["electronic", "downtempo"]));
        assert_eq!(d["image"], "https://coverartarchive.org/release/rel/5-250.jpg");
        assert_eq!(d["url"], "https://musicbrainz.org/recording/r1");
        let bare = track_details("A", "T", &json!({"recording_mbid": "x"}));
        assert_eq!((bare["name"].as_str(), bare["artist"].as_str(), bare["image"].is_null()), (Some("T"), Some("A"), true));
    }

    #[test]
    fn an_artist_has_a_line_of_facts_and_figures() {
        let m = json!([{"name": "Bonobo", "artist_mbid": "9a70", "area": "United Kingdom", "type": "Person", "begin_year": 1976,
            "tag": {"artist": [{"tag": "trip hop", "count": 9}, {"tag": "acid jazz", "count": 1}]}}]);
        let d = artist_details("bonobo", &m, Some(&json!({"total_listen_count": 1000, "total_user_count": 40})));
        assert_eq!(d["text"], "Person from United Kingdom, active since 1976");
        assert_eq!((d["listeners"].as_i64(), d["playcount"].as_i64(), d["tags"][0].as_str()), (Some(40), Some(1000), Some("trip hop")));
        assert_eq!(d["url"], "https://listenbrainz.org/artist/9a70/");
        assert_eq!(artist_line(&json!({"type": "Group", "begin_year": 1990, "end_year": 2001})), "Group, active 1990–2001");
    }

    #[test]
    fn popular_lists_skip_what_has_no_name() {
        let r = json!([{"recording_name": "One", "artist_name": "A", "total_listen_count": 9, "total_user_count": 3, "caa_id": 1, "caa_release_mbid": "m"},
            {"recording_name": ""}, {"recording_name": "Two"}]);
        let g = json!([{"release_group": {"name": "Album", "caa_id": 3, "caa_release_mbid": "x"}, "artist": {"name": "Band"}, "total_listen_count": 7}]);
        let gl = popular_items(&g, "release_group");
        assert_eq!((gl[0]["name"].as_str(), gl[0]["artist"].as_str(), gl[0]["playcount"].as_i64()), (Some("Album"), Some("Band"), Some(7)));
        assert!(gl[0]["image"].as_str().is_some());
        let l = popular_items(&r, "recording_name");
        assert_eq!((l.len(), l[1]["rank"].as_i64(), l[0]["playcount"].as_i64()), (2, Some(2), Some(9)));
        assert!(l[0]["image"].as_str().is_some());
        assert_eq!(album_details("A", "B C")["url"], "https://musicbrainz.org/search?type=release_group&query=A+B+C");
    }
}

//! Artist pictures: local files first (artist.jpg / folder.jpg in the artist's folder), then Deezer's public artist
//! search (no API key). Results, "not found" included, are cached in <data>/artists, as the Flutter app keeps them.

use crate::core::model::norm;
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

pub const DEEZER_SEARCH: &str = "https://api.deezer.com/search/artist";
const MISS_TTL: Duration = Duration::from_secs(14 * 24 * 3600);
const LOCAL_NAMES: [&str; 4] = ["artist", "folder", "band", "photo"];
const EXTS: [&str; 4] = [".jpg", ".jpeg", ".png", ".webp"];

/// The cache file name for an artist (the md5 of the normalised name, like Flutter's).
pub fn key(artist: &str) -> String {
    format!("{:x}", md5::compute(norm(artist).as_bytes()))
}

/// What the disk knows about an artist's picture.
#[derive(Debug, PartialEq)]
pub enum Lookup {
    Found(String),
    /// looked up online recently, nothing there
    Miss,
    /// never looked up online (or the miss is old)
    Unknown,
}

/// The local picture, else the cached download, else a recent miss (blocking: call it off the UI thread).
pub fn lookup(artist: &str, track_paths: &[String], dir: &Path) -> Lookup {
    if let Some(p) = find_local_image(artist, track_paths) {
        return Lookup::Found(p);
    }
    let k = key(artist);
    let cached = dir.join(format!("{k}.img"));
    if cached.exists() {
        return Lookup::Found(cached.to_string_lossy().into_owned());
    }
    let recent = std::fs::metadata(dir.join(format!("{k}.miss")))
        .and_then(|m| m.modified())
        .is_ok_and(|t| t.elapsed().is_ok_and(|e| e < MISS_TTL));
    if recent {
        Lookup::Miss
    } else {
        Lookup::Unknown
    }
}

/// An artist picture next to the artist's tracks (artist.jpg, folder.jpg …), or None.
pub fn find_local_image(artist: &str, track_paths: &[String]) -> Option<String> {
    let mut dirs: Vec<&Path> = Vec::new();
    for tp in track_paths {
        let Some(album) = Path::new(tp).parent() else { continue };
        for d in [Some(album), album.parent()].into_iter().flatten() {
            if !dirs.contains(&d) {
                dirs.push(d); // Artist/Album/track.mp3 → Artist/Album and Artist/
            }
        }
    }
    let lower = norm(artist);
    for d in dirs {
        // only trust a generic name in a folder named after the artist (not a library root's folder.jpg)
        let named = d.file_name().is_some_and(|n| norm(&n.to_string_lossy()) == lower);
        for n in LOCAL_NAMES.iter().copied().chain([lower.as_str(), artist]) {
            for e in EXTS {
                let f = d.join(format!("{n}{e}"));
                if !f.exists() {
                    continue;
                }
                let generic = LOCAL_NAMES.contains(&n) && n != "artist";
                if n == "artist" || named || !generic {
                    return Some(f.to_string_lossy().into_owned());
                }
            }
        }
    }
    None
}

/// The picture URL of the search result named exactly [artist] (a wrong face is worse than a placeholder), or None,
/// also for Deezer's "no picture" placeholder.
pub fn pick_picture(search: &Value, artist: &str) -> Option<String> {
    let want = norm(artist);
    let a = search.get("data")?.as_array()?.iter().find(|a| {
        a.get("name").and_then(Value::as_str).is_some_and(|n| norm(n) == want)
    })?;
    let url = ["picture_xl", "picture_big", "picture_medium"]
        .iter()
        .find_map(|k| a.get(*k).and_then(Value::as_str))?;
    // only http(s): the URL comes from a remote reply and goes to curl, which also speaks file:// and ftp://
    ((url.starts_with("https://") || url.starts_with("http://")) && !url.contains("/images/artist//")).then(|| url.to_string())
}

fn get(url: &str, query: &[(&str, &str)]) -> Result<Vec<u8>, String> {
    let mut c = Command::new("curl");
    c.args(["-sfL", "--connect-timeout", "8", "--max-time", "15", "--max-filesize", "8388608"])
        .args(["--proto", "=http,https", "--proto-redir", "=http,https"])
        .args(["-A", concat!("harmony/", env!("CARGO_PKG_VERSION"))]);
    if !query.is_empty() {
        c.arg("-G");
        for (k, v) in query {
            c.arg("--data-urlencode").arg(format!("{k}={v}"));
        }
    }
    let out = c.arg("--url").arg(url).output().map_err(|e| e.to_string())?;
    if !out.status.success() {
        return Err(format!("curl {} for {url}", out.status));
    }
    Ok(out.stdout)
}

/// Looks [artist] up online and saves the picture in [dir] (blocking). Ok(None) is a miss, remembered in a .miss
/// file; Err is network trouble, not remembered, so the next launch tries again.
pub fn fetch(artist: &str, search_base: &str, dir: &Path) -> Result<Option<PathBuf>, String> {
    let _ = std::fs::create_dir_all(dir);
    let k = key(artist);
    let body = get(search_base, &[("q", artist), ("limit", "5")])?;
    let search: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
    let Some(url) = pick_picture(&search, artist) else {
        let _ = std::fs::write(dir.join(format!("{k}.miss")), "");
        return Ok(None);
    };
    let bytes = get(&url, &[])?;
    let out = dir.join(format!("{k}.img"));
    let tmp = dir.join(format!("{k}.img.tmp"));
    std::fs::write(&tmp, bytes).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &out).map_err(|e| e.to_string())?;
    Ok(Some(out))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::io::{BufRead, BufReader, Write};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("harmony-art-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn local_artist_jpg_wins_and_folder_jpg_only_counts_in_an_artist_named_folder() {
        let t = tmp("local");
        let album = t.join("music/Some Band/Album");
        std::fs::create_dir_all(&album).unwrap();
        std::fs::write(t.join("music/Some Band/artist.png"), "x").unwrap();
        let track = album.join("1.mp3").to_string_lossy().into_owned();
        assert!(find_local_image("Some Band", &[track]).unwrap().ends_with("Some Band/artist.png"));

        // an album cover named folder.jpg in an unrelated folder is not the artist's photo
        let d2 = t.join("music/Mixed/Album");
        std::fs::create_dir_all(&d2).unwrap();
        std::fs::write(d2.join("folder.jpg"), "x").unwrap();
        assert_eq!(find_local_image("Other", &[d2.join("1.mp3").to_string_lossy().into_owned()]), None);
        let d3 = t.join("music/Other");
        std::fs::create_dir_all(&d3).unwrap();
        std::fs::write(d3.join("folder.jpg"), "x").unwrap();
        assert!(find_local_image("Other", &[d3.join("Alb/1.mp3").to_string_lossy().into_owned()]).is_some());
        let _ = std::fs::remove_dir_all(&t);
    }

    #[test]
    fn picks_the_exact_name_and_skips_lookalikes_and_the_placeholder() {
        let r = json!({"data": [
            {"name": "Radiohead Tribute Band", "picture_xl": "http://x/wrong.png"},
            {"name": "Radiohead", "picture_xl": "http://x/right.png"}]});
        assert_eq!(pick_picture(&r, "radiohead").as_deref(), Some("http://x/right.png"));
        assert_eq!(pick_picture(&json!({"data": []}), "Nobody"), None);
        assert_eq!(pick_picture(&json!({"data": [{"name": "Some Other Artist", "picture_xl": "u"}]}), "Lookalike"), None);
        let faceless = json!({"data": [{"name": "Faceless", "picture_xl": "http://x/images/artist//1000x1000.jpg"}]});
        assert_eq!(pick_picture(&faceless, "Faceless"), None);
        assert_eq!(key("Björk"), key("bjork"));
    }

    /// A tiny HTTP server: /search/artist answers like Deezer, /img/ sends bytes; returns its base URL and the hits.
    fn server(n: usize) -> (String, Arc<Mutex<Vec<String>>>) {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://127.0.0.1:{}", l.local_addr().unwrap().port());
        let hits = Arc::new(Mutex::new(Vec::new()));
        let (b, h) = (base.clone(), hits.clone());
        std::thread::spawn(move || {
            for s in l.incoming().take(n) {
                let mut s = s.unwrap();
                let mut line = String::new();
                BufReader::new(&s).read_line(&mut line).unwrap();
                let path = line.split(' ').nth(1).unwrap_or("").to_string();
                h.lock().unwrap().push(path.clone());
                let body = if path.starts_with("/search/artist") {
                    let q = path.split("q=").nth(1).unwrap_or("").split('&').next().unwrap_or("").to_lowercase();
                    match q.as_str() {
                        "radiohead" => json!({"data": [
                            {"name": "Radiohead Tribute Band", "picture_xl": format!("{b}/img/wrong")},
                            {"name": "Radiohead", "picture_xl": format!("{b}/img/right")}]}),
                        _ => json!({"data": []}),
                    }
                    .to_string()
                } else if path == "/img/right" {
                    "right".into()
                } else {
                    "wrong".into()
                };
                let _ = write!(s, "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len());
            }
        });
        (base, hits)
    }

    #[test]
    fn downloads_the_exact_match_once_and_remembers_misses() {
        let t = tmp("fetch");
        let (base, hits) = server(3);
        let search = format!("{base}/search/artist");
        assert_eq!(lookup("Radiohead", &[], &t), Lookup::Unknown);
        let f = fetch("Radiohead", &search, &t).unwrap().unwrap();
        assert_eq!(std::fs::read_to_string(&f).unwrap(), "right", "the exact name, not the tribute band");
        assert_eq!(lookup("Radiohead", &[], &t), Lookup::Found(f.to_string_lossy().into_owned()));
        assert_eq!(fetch("Nobody", &search, &t).unwrap(), None);
        assert_eq!(lookup("Nobody", &[], &t), Lookup::Miss, "a miss is cached so the API is not asked again");
        assert_eq!(hits.lock().unwrap().len(), 3);
        let _ = std::fs::remove_dir_all(&t);
    }

    #[test]
    fn network_trouble_is_not_remembered_as_a_miss() {
        let t = tmp("down");
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://127.0.0.1:{}/search/artist", l.local_addr().unwrap().port());
        drop(l); // nothing listens there now
        assert!(fetch("Radiohead", &base, &t).is_err());
        assert_eq!(lookup("Radiohead", &[], &t), Lookup::Unknown);
        let _ = std::fs::remove_dir_all(&t);
    }
}

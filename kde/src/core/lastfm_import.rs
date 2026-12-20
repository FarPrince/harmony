// Importing a Last.fm export (the CSV that a tool like lastfm-to-csv or Last.fm's data request gives: uts, utc_time,
// artist, artist_mbid, album, album_mbid, track, track_mbid) into the local scrobble log. The log is kept oldest first,
// so the import is merged into the file rather than appended to it.
use super::scrobble_log::{self, Play};
use serde_json::Value;
use std::collections::HashSet;
use std::path::Path;

/// The rows of [text] as fields; quotes may hold commas, doubled quotes and line breaks.
fn rows(text: &str) -> Vec<Vec<String>> {
    let (mut out, mut row, mut cell) = (Vec::new(), Vec::new(), String::new());
    let (mut quoted, mut chars) = (false, text.trim_start_matches('\u{feff}').chars().peekable());
    while let Some(c) = chars.next() {
        match (c, quoted) {
            ('"', true) if chars.peek() == Some(&'"') => {
                cell.push('"');
                chars.next();
            }
            ('"', _) => quoted = !quoted,
            (',', false) => row.push(std::mem::take(&mut cell)),
            ('\r', false) => {}
            ('\n', false) => {
                row.push(std::mem::take(&mut cell));
                out.push(std::mem::take(&mut row));
            }
            _ => cell.push(c),
        }
    }
    if !cell.is_empty() || !row.is_empty() {
        row.push(cell);
        out.push(row);
    }
    out
}

/// The plays of an export, in the order of the file. A row without a time (Last.fm's "now playing") or without an
/// artist or track is skipped.
pub fn parse_csv(text: &str) -> Vec<Play> {
    let rows = rows(text);
    let Some(head) = rows.first() else { return Vec::new() };
    let col = |name: &str| head.iter().position(|h| h.trim() == name);
    let (Some(uts), Some(artist), Some(track)) = (col("uts"), col("artist"), col("track")) else { return Vec::new() };
    let album = col("album");
    rows[1..]
        .iter()
        .filter_map(|r| {
            let get = |i: usize| r.get(i).map(|s| s.trim()).unwrap_or_default();
            let time: i64 = get(uts).parse().ok()?;
            let (artist, track) = (get(artist), get(track));
            if artist.is_empty() || track.is_empty() {
                return None;
            }
            Some(Play { artist: artist.into(), track: track.into(), album: album.map(get).unwrap_or_default().into(), time_ms: time * 1000, duration_ms: 0 })
        })
        .collect()
}

#[derive(Debug, PartialEq)]
pub struct Imported {
    pub added: usize,
    /// rows that were in the log already
    pub skipped: usize,
}

fn key(time_ms: i64, artist: &str, track: &str) -> (i64, String, String) {
    (time_ms.div_euclid(1000), artist.to_lowercase(), track.to_lowercase())
}

/// Merges the export at [csv] into the log at [log], oldest first; a play that the log has (same second, artist and
/// song) is not added again, so an import can be repeated. The old file is first copied to "<name>.bak" (the
/// first import only; a later one keeps that copy), and the new one replaces it in one rename.
pub fn import(csv: &Path, log: &Path) -> Result<Imported, String> {
    let text = std::fs::read(csv).map_err(|e| format!("Can't read {}: {e}", csv.display()))?;
    let plays = parse_csv(&String::from_utf8_lossy(&text));
    if plays.is_empty() {
        return Err("No plays found; is this a Last.fm export (uts, artist, track columns)?".into());
    }
    let old = match std::fs::read(log) {
        Ok(b) => String::from_utf8_lossy(&b).into_owned(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(e) => return Err(format!("Can't read {}: {e}", log.display())),
    };
    // existing lines stay exactly as they are; a line without a time (or that is not JSON) sorts first
    let mut lines: Vec<(i64, String)> = old
        .lines()
        .filter(|l| !l.trim().is_empty())
        .map(|l| (serde_json::from_str::<Value>(l).ok().and_then(|v| v["timeMs"].as_i64()).unwrap_or(i64::MIN), l.to_string()))
        .collect();
    let mut have: HashSet<_> = scrobble_log::parse(&old).iter().map(|p| key(p.time_ms, &p.artist, &p.track)).collect();
    let mut added = 0;
    for p in &plays {
        if !have.insert(key(p.time_ms, &p.artist, &p.track)) {
            continue;
        }
        let line = serde_json::to_string(&scrobble_log::Entry {
            time_human: scrobble_log::human_utc(p.time_ms),
            time_ms: p.time_ms,
            event: "scrobble",
            artist: &p.artist,
            track: &p.track,
            album: &p.album,
            album_artist: &p.artist,
            duration_ms: 0,
            media_player_package: "fm.last.import",
            media_player_name: "Last.fm import",
        })
        .unwrap_or_default();
        lines.push((p.time_ms, line));
        added += 1;
    }
    if added == 0 {
        return Ok(Imported { added, skipped: plays.len() });
    }
    // stable, so lines of the same second keep their order
    lines.sort_by_key(|l| l.0);
    let mut out = String::new();
    for (_, l) in &lines {
        out.push_str(l);
        out.push('\n');
    }
    if log.exists() {
        let mut bak = log.as_os_str().to_owned();
        bak.push(".bak");
        if !Path::new(&bak).exists() {
            std::fs::copy(log, &bak).map_err(|e| format!("Can't back up the log: {e}"))?;
        }
    }
    let mut tmp = log.as_os_str().to_owned();
    tmp.push(".import");
    std::fs::write(&tmp, out).and_then(|_| std::fs::rename(&tmp, log)).map_err(|e| format!("Can't write {}: {e}", log.display()))?;
    Ok(Imported { added, skipped: plays.len() - added })
}

#[cfg(test)]
mod tests {
    use super::*;

    const CSV: &str = "uts,utc_time,artist,artist_mbid,album,album_mbid,track,track_mbid\r\n\
\"3000\",\"x\",\"A, B\",\"\",\"Al \"\"1\"\"\",\"\",\"Song\nTwo\",\"\"\n\
\"1000\",\"x\",\"C\",\"\",\"\",\"\",\"Old\",\"\"\n\
\"\",\"x\",\"N\",\"\",\"\",\"\",\"Playing\",\"\"\n";

    #[test]
    fn reads_quotes_commas_and_line_breaks() {
        let p = parse_csv(CSV);
        assert_eq!(p.len(), 2);
        assert_eq!((p[0].artist.as_str(), p[0].album.as_str(), p[0].track.as_str(), p[0].time_ms), ("A, B", "Al \"1\"", "Song\nTwo", 3_000_000));
    }

    #[test]
    fn merges_oldest_first_and_can_be_repeated() {
        let d = std::env::temp_dir().join(format!("harmony-import-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        let (csv, log) = (d.join("l.csv"), d.join("log.jsonl"));
        std::fs::write(&csv, CSV).unwrap();
        let mine = r#"{"timeHuman":"h","timeMs":2000500,"event":"scrobble","artist":"Me","track":"Mine","album":"","albumArtist":"","durationMs":5,"mediaPlayerPackage":"p","mediaPlayerName":"Harmony"}"#;
        std::fs::write(&log, format!("{mine}\n")).unwrap();
        assert_eq!(import(&csv, &log), Ok(Imported { added: 2, skipped: 0 }));
        let t: Vec<i64> = scrobble_log::parse(&std::fs::read_to_string(&log).unwrap()).iter().map(|p| p.time_ms).collect();
        assert_eq!(t, [1_000_000, 2_000_500, 3_000_000]);
        assert!(std::fs::read_to_string(&log).unwrap().contains(mine));
        assert_eq!(std::fs::read_to_string(d.join("log.jsonl.bak")).unwrap(), format!("{mine}\n"));
        assert_eq!(import(&csv, &log), Ok(Imported { added: 0, skipped: 2 }));
        assert!(import(&d.join("none.csv"), &log).is_err());
    }
}

// The local scrobble log: one JSON line a play, in the format of Pano Scrobbler's JSONL export, so the file can be
// shared or continued with it. A thread of its own does the writing (a slow or missing drive never holds up anything
// else); lines that could not be written wait in scrobblelog_queue.json until the file can be written again.
use super::listenbrainz::LbEntry;
use super::store::Store;
use serde::Serialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc;

const KEPT: usize = 500;
const MONTHS: [&str; 12] =
    ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Entry<'a> {
    pub time_human: String,
    pub time_ms: i64,
    pub event: &'a str,
    pub artist: &'a str,
    pub track: &'a str,
    pub album: &'a str,
    pub album_artist: &'a str,
    pub duration_ms: i64,
    pub media_player_package: &'a str,
    pub media_player_name: &'a str,
}

/// A date and time as the export writes it: "December 15, 2026, 1:42:00 AM +01:00", with a narrow no-break space
/// before AM or PM. [month] counts from 0, [offset] is in seconds east of UTC.
fn human(year: i64, month: usize, day: i64, hour: i64, minute: i64, second: i64, offset: i64) -> String {
    let half = if hour < 12 { "AM" } else { "PM" };
    let h = match hour % 12 {
        0 => 12,
        h => h,
    };
    let sign = if offset < 0 { '-' } else { '+' };
    let off = offset.abs() / 60;
    format!("{} {day}, {year}, {h}:{minute:02}:{second:02}\u{202f}{half} {sign}{:02}:{:02}", MONTHS[month % 12], off / 60, off % 60)
}

/// The same in UTC, for plays written without a local time zone (an import).
pub fn human_utc(epoch_ms: i64) -> String {
    let t = epoch_ms.div_euclid(1000) as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::gmtime_r(&t, &mut tm) };
    human(tm.tm_year as i64 + 1900, tm.tm_mon as usize, tm.tm_mday.into(), tm.tm_hour.into(), tm.tm_min.into(), tm.tm_sec.into(), 0)
}

fn local_human(epoch_ms: i64) -> String {
    let t = epoch_ms.div_euclid(1000) as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&t, &mut tm) };
    human(tm.tm_year as i64 + 1900, tm.tm_mon as usize, tm.tm_mday.into(), tm.tm_hour.into(), tm.tm_min.into(), tm.tm_sec.into(), tm.tm_gmtoff as i64)
}

/// The log's line (without its newline) for a play that started at [started_ms].
pub fn line(started_ms: i64, artist: &str, track: &str, album: &str, album_artist: &str, duration: f64) -> String {
    let e = Entry {
        time_human: local_human(started_ms),
        time_ms: started_ms,
        event: "scrobble",
        artist,
        track,
        album,
        album_artist,
        duration_ms: (duration * 1000.0).round() as i64,
        media_player_package: "org.mpris.MediaPlayer2.harmony",
        media_player_name: "Harmony",
    };
    serde_json::to_string(&e).unwrap_or_default()
}

/// Appends [lines] in one write, on a line of their own even when the file does not end with a newline. The file's
/// folder is not created: a drive that is not mounted must not get a stand-in.
fn append(path: &Path, lines: &[String]) -> std::io::Result<()> {
    let mut f = std::fs::OpenOptions::new().read(true).append(true).create(true).open(path)?;
    let mut text = String::new();
    if f.seek(SeekFrom::End(0))? > 0 {
        f.seek(SeekFrom::End(-1))?;
        let mut last = [0];
        f.read_exact(&mut last)?;
        if last[0] != b'\n' {
            text.push('\n');
        }
    }
    for l in lines {
        text.push_str(l);
        text.push('\n');
    }
    f.write_all(text.as_bytes())
}

// ── reading the log back ──
// Recently played and Most played can come from log files instead of ListenBrainz: this device's own log and any
// others (the phone's, synced by Syncthing). Only timeMs, artist, track, album and durationMs are read, so exports
// of other players with another timeHuman format work too.

/// One play of a log file.
#[derive(Clone, Debug, PartialEq)]
pub struct Play {
    pub artist: String,
    pub track: String,
    pub album: String,
    pub time_ms: i64,
    pub duration_ms: i64,
}

/// The plays of [text], one JSON line each; a line that is cut off (a file in the middle of syncing) or is not a
/// scrobble is skipped.
pub fn parse(text: &str) -> Vec<Play> {
    text.lines()
        .filter_map(|l| {
            let v: Value = serde_json::from_str(l.trim()).ok()?;
            if v["event"].as_str().is_some_and(|e| e != "scrobble") {
                return None;
            }
            let (artist, track) = (v["artist"].as_str()?.trim(), v["track"].as_str()?.trim());
            if artist.is_empty() || track.is_empty() {
                return None;
            }
            Some(Play {
                artist: artist.into(),
                track: track.into(),
                album: v["album"].as_str().unwrap_or_default().trim().into(),
                time_ms: v["timeMs"].as_i64()?,
                duration_ms: v["durationMs"].as_i64().unwrap_or(0),
            })
        })
        .collect()
}

type Stamp = (i64, u64);

/// The parsed files of the last read, so that a file is only read again when its size or time changed.
#[derive(Default)]
pub struct Reader(HashMap<PathBuf, (Stamp, Vec<Play>)>);

impl Reader {
    /// Every play of [paths], newest first, with the same play found in two files (a log that was copied, an import
    /// that overlaps) counted once. A file that is missing or unreadable adds nothing.
    pub fn read(&mut self, paths: &[PathBuf]) -> Vec<Play> {
        self.load(paths);
        let mut all: Vec<Play> = paths.iter().filter_map(|p| self.0.get(p)).flat_map(|(_, plays)| plays.iter().cloned()).collect();
        all.sort_by_key(|p| std::cmp::Reverse(p.time_ms));
        let mut seen = std::collections::HashSet::new();
        all.retain(|p| seen.insert((p.time_ms.div_euclid(1000), p.artist.to_lowercase(), p.track.to_lowercase())));
        all
    }

    /// Whether any of [paths] holds a play that parses (a file of cut-off lines does not count).
    pub fn has_plays(&mut self, paths: &[PathBuf]) -> bool {
        self.load(paths);
        paths.iter().any(|p| self.0.get(p).is_some_and(|(_, plays)| !plays.is_empty()))
    }

    /// Parses the files that are new or changed since the last call.
    fn load(&mut self, paths: &[PathBuf]) {
        self.0.retain(|p, _| paths.contains(p));
        for p in paths {
            let Ok(meta) = std::fs::metadata(p) else {
                self.0.remove(p);
                continue;
            };
            let stamp = (super::library::mtime_ms(&meta), meta.len());
            if self.0.get(p).is_none_or(|(s, _)| *s != stamp) {
                let Ok(bytes) = std::fs::read(p) else { continue };
                self.0.insert(p.clone(), (stamp, parse(&String::from_utf8_lossy(&bytes))));
            }
        }
    }
}

fn entry(p: &Play) -> LbEntry {
    LbEntry {
        artist: p.artist.clone(),
        title: p.track.clone(),
        album: p.album.clone(),
        played_at: Some(p.time_ms.div_euclid(1000)),
        duration: Some((p.duration_ms as f64 / 1000.0).round() as i64).filter(|d| *d > 0),
        ..Default::default()
    }
}

/// The newest [n] plays of [plays] (newest first), as the history lists have them.
pub fn recent(plays: &[Play], n: usize) -> Vec<LbEntry> {
    plays.iter().take(n).map(entry).collect()
}

/// The [n] most played songs of [plays] (newest first), most played first; equal counts keep the one played last first.
pub fn top(plays: &[Play], n: usize) -> Vec<LbEntry> {
    let mut by: HashMap<(String, String), (i64, &Play)> = HashMap::new();
    // newest first: the first play of a song is the one whose album and length it shows
    for p in plays {
        by.entry((p.artist.to_lowercase(), p.track.to_lowercase())).and_modify(|e| e.0 += 1).or_insert((1, p));
    }
    let mut v: Vec<(i64, &Play)> = by.into_values().collect();
    v.sort_by(|a, b| b.0.cmp(&a.0).then(b.1.time_ms.cmp(&a.1.time_ms)));
    v.into_iter().take(n).map(|(c, p)| LbEntry { playcount: Some(c), played_at: None, ..entry(p) }).collect()
}

/// How many lines wait, and why the last write failed.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Status {
    pub pending: usize,
    pub error: Option<String>,
}

enum Msg {
    Add(PathBuf, String),
    Retry(PathBuf),
    Drain(mpsc::Sender<()>),
    Job(Box<dyn FnOnce() + Send>),
}

pub struct ScrobbleLog(mpsc::Sender<Msg>);

impl ScrobbleLog {
    /// Starts the writer, with what still waits in [dir]; [report] hears of every change of the status.
    pub fn start(dir: PathBuf, report: impl Fn(Status) + Send + 'static) -> ScrobbleLog {
        let (tx, rx) = mpsc::channel();
        std::thread::spawn(move || {
            let store = Store { covers: dir.join("covers"), dir };
            let mut waiting: Vec<String> = store
                .read("scrobblelog_queue")
                .and_then(|v| serde_json::from_value(v["lines"].clone()).ok())
                .unwrap_or_default();
            let mut told = Status::default();
            for msg in rx {
                let path = match msg {
                    Msg::Add(path, line) => {
                        waiting.push(line);
                        path
                    }
                    Msg::Retry(path) => path,
                    Msg::Drain(done) => {
                        let _ = done.send(());
                        continue;
                    }
                    Msg::Job(f) => {
                        f();
                        continue;
                    }
                };
                let had = told.pending > 0;
                let mut now = Status::default();
                if !waiting.is_empty() {
                    match append(&path, &waiting) {
                        Ok(()) => waiting.clear(),
                        Err(e) => {
                            waiting.drain(..waiting.len().saturating_sub(KEPT));
                            now = Status { pending: waiting.len(), error: Some(format!("Can't write {}: {e}", path.display())) };
                        }
                    }
                }
                // the file on disk only has to change while something waits, or did before
                if !waiting.is_empty() || had || store.dir.join("scrobblelog_queue.json").exists() {
                    let kept: Value = json!({ "lines": waiting });
                    store.write("scrobblelog_queue", &kept);
                }
                if now != told {
                    told = now.clone();
                    report(now);
                }
            }
        });
        ScrobbleLog(tx)
    }

    pub fn add(&self, path: PathBuf, line: String) {
        let _ = self.0.send(Msg::Add(path, line));
    }

    pub fn retry(&self, path: PathBuf) {
        let _ = self.0.send(Msg::Retry(path));
    }

    /// Runs [f] on the writer's thread, between two writes, so that it can replace the file without losing a line.
    pub fn job(&self, f: impl FnOnce() + Send + 'static) {
        let _ = self.0.send(Msg::Job(Box::new(f)));
    }

    /// Waits until everything handed over is written or saved.
    pub fn drain(&self) {
        let (done, wait) = mpsc::channel();
        if self.0.send(Msg::Drain(done)).is_ok() {
            let _ = wait.recv();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("harmony-log-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn writes_times_like_the_export() {
        assert_eq!(human(2026, 11, 15, 1, 42, 0, 3600), "December 15, 2026, 1:42:00\u{202f}AM +01:00");
        assert_eq!(human(2022, 9, 2, 0, 5, 9, 7200), "October 2, 2022, 12:05:09\u{202f}AM +02:00");
        assert_eq!(human(2026, 0, 1, 12, 0, 0, -(3 * 3600 + 1800)), "January 1, 2026, 12:00:00\u{202f}PM -03:30");
    }

    #[test]
    fn line_has_the_export_fields_in_order() {
        let l = line(1797295320765, "A/B", "T \"x\"", "Al", "AA", 160.573);
        let tail = r#""timeMs":1797295320765,"event":"scrobble","artist":"A/B","track":"T \"x\"","album":"Al","albumArtist":"AA","durationMs":160573,"mediaPlayerPackage":"org.mpris.MediaPlayer2.harmony","mediaPlayerName":"Harmony"}"#;
        assert!(l.starts_with(r#"{"timeHuman":""#) && l.ends_with(tail), "{l}");
    }

    #[test]
    fn appends_on_a_new_line() {
        let d = scratch("append");
        let p = d.join("log.jsonl");
        std::fs::write(&p, "old").unwrap();
        append(&p, &["a".into()]).unwrap();
        append(&p, &["b".into()]).unwrap();
        assert_eq!(std::fs::read_to_string(&p).unwrap(), "old\na\nb\n");
    }

    #[test]
    fn keeps_lines_until_the_file_can_be_written() {
        let d = scratch("queue");
        let p = d.join("missing").join("log.jsonl");
        let (tx, rx) = mpsc::channel();
        let log = ScrobbleLog::start(d.clone(), move |s| tx.send(s).unwrap());
        log.add(p.clone(), "a".into());
        log.drain();
        assert_eq!(rx.try_recv().unwrap().pending, 1);
        assert!(!p.parent().unwrap().exists());
        drop(log);
        // another run of the app picks the line up
        std::fs::create_dir_all(p.parent().unwrap()).unwrap();
        let log = ScrobbleLog::start(d.clone(), |_| {});
        log.add(p.clone(), "b".into());
        log.drain();
        assert_eq!(std::fs::read_to_string(&p).unwrap(), "a\nb\n");
        assert!(std::fs::read_to_string(d.join("scrobblelog_queue.json")).unwrap().contains("[]"));
    }

    #[test]
    fn reads_both_export_flavors_and_skips_bad_lines() {
        let text = concat!(
            r#"{"timeHuman":"December 15, 2026 at 19:34 GMT+01:00","timeMs":2000,"event":"scrobble","artist":"A","track":"T","album":"Al","durationMs":66000}"#, "\n",
            "{\"timeMs\": 3000, \"artist\"\n",
            r#"{"timeMs":1000,"event":"love","artist":"A","track":"T"}"#, "\n",
            r#"{"timeHuman":"x","timeMs":3000,"event":"scrobble","artist":"B","track":"U","album":"","durationMs":0}"#, "\n",
        );
        let p = parse(text);
        assert_eq!(p.len(), 2);
        assert_eq!((p[0].time_ms, p[0].duration_ms, p[0].album.as_str()), (2000, 66000, "Al"));
    }

    #[test]
    fn merges_files_counts_and_caches() {
        let d = scratch("read");
        let (a, b) = (d.join("a.jsonl"), d.join("b.jsonl"));
        let l = |t: i64, ar: &str, tr: &str| format!("{{\"timeMs\":{t},\"event\":\"scrobble\",\"artist\":\"{ar}\",\"track\":\"{tr}\",\"album\":\"\",\"durationMs\":1000}}\n");
        std::fs::write(&a, l(1000, "A", "x") + &l(3000, "A", "y") + &l(5000, "a", "X")).unwrap();
        std::fs::write(&b, l(3000, "A", "Y") + &l(4000, "B", "z")).unwrap();
        let mut r = Reader::default();
        let all = r.read(&[a.clone(), b.clone(), d.join("missing.jsonl")]);
        assert_eq!(all.iter().map(|p| p.time_ms).collect::<Vec<_>>(), [5000, 4000, 3000, 1000]);
        let rec = recent(&all, 2);
        assert_eq!((rec[0].played_at, rec[1].title.as_str()), (Some(5), "z"));
        let t = top(&all, 10);
        assert_eq!((t[0].title.as_str(), t[0].playcount), ("X", Some(2)));
        assert_eq!(t.len(), 3);
        // a changed file is read again
        std::fs::write(&b, l(9000, "C", "w")).unwrap();
        assert_eq!(r.read(&[a, b])[0].time_ms, 9000);
    }
}

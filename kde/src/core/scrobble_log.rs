// The local scrobble log: one JSON line a play, in the format of Pano Scrobbler's JSONL export, so the file can be
// shared or continued with it. A thread of its own does the writing (a slow or missing drive never holds up anything
// else); lines that could not be written wait in scrobblelog_queue.json until the file can be written again.
use super::store::Store;
use serde::Serialize;
use serde_json::{json, Value};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::mpsc;

const KEPT: usize = 500;
const MONTHS: [&str; 12] =
    ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Entry<'a> {
    time_human: String,
    time_ms: i64,
    event: &'a str,
    artist: &'a str,
    track: &'a str,
    album: &'a str,
    album_artist: &'a str,
    duration_ms: i64,
    media_player_package: &'a str,
    media_player_name: &'a str,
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
}

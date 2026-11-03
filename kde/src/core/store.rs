// JSON files in the data folder (~/.local/share/harmony, or $HARMONY_DATA): the same files the Flutter app reads.
use serde_json::Value;
use std::path::PathBuf;

pub struct Store {
    pub dir: PathBuf,
    pub covers: PathBuf,
}

impl Store {
    pub fn open() -> Store {
        let dir = match std::env::var("HARMONY_DATA").or_else(|_| std::env::var("HARMONOID_DATA")) {
            Ok(custom) => PathBuf::from(custom),
            Err(_) => {
                let share = std::env::var("XDG_DATA_HOME")
                    .map(PathBuf::from)
                    .unwrap_or_else(|_| {
                        PathBuf::from(std::env::var("HOME").unwrap_or_default())
                            .join(".local/share")
                    });
                share.join("harmony")
            }
        };
        let covers = dir.join("covers");
        let _ = std::fs::create_dir_all(&covers);
        Store { dir, covers }
    }

    pub fn read(&self, name: &str) -> Option<Value> {
        let bytes = std::fs::read(self.dir.join(format!("{name}.json"))).ok()?;
        serde_json::from_slice(&bytes).ok() // a corrupt file starts fresh rather than crash
    }

    /// Written to a .tmp file and renamed over the old one, so a crash never leaves half a file.
    pub fn write(&self, name: &str, data: &Value) {
        Store::write_in(&self.dir, name, data)
    }

    /// [write] into [dir], for a thread that holds only the folder.
    pub fn write_in(dir: &std::path::Path, name: &str, data: &Value) {
        let tmp = dir.join(format!("{name}.json.tmp"));
        let text = match serde_json::to_vec(data) {
            Ok(t) => t,
            Err(_) => return,
        };
        if std::fs::write(&tmp, text).is_ok() {
            if let Err(e) = std::fs::rename(&tmp, dir.join(format!("{name}.json"))) {
                eprintln!("save {name} failed: {e}");
            }
        }
    }
}

// The persisted library: tracks, folders and settings, the album / artist / genre indexes, scanning, covers and
// local lyrics. Lives on the UI thread; the disk work (scans, cover extraction, the lyrics index) runs on worker
// threads that only take and return plain data.
use super::lrc::LrcTags;
use super::lyrics_match::{LyricsCandidate, LyricsFolder, LyricsQuery};
use super::model::{norm, now_ms, split_artists, Album, Group, Track};
use super::store::Store;
use base64::Engine;
use lofty::file::{AudioFile, TaggedFileExt};
use lofty::tag::{Accessor, ItemKey};
use serde_json::{json, Map, Value};
use std::collections::{HashMap, HashSet};
use std::path::Path;

pub const AUDIO_EXTS: &[&str] = &[
    "mp3", "flac", "ogg", "oga", "opus", "m4a", "mp4", "aac", "wav", "wv", "ape", "aiff", "aif",
    "alac",
];
const COVER_NAMES: &[&str] = &["cover", "folder", "front", "album", "albumart"];
const COVER_EXTS: &[&str] = &["jpg", "jpeg", "png", "webp"];
const LYRIC_EXTS: &[&str] = &["lrc", "lyricsfile", "txt"];

fn ext_of(path: &Path) -> String {
    path.extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .unwrap_or_default()
}

pub fn is_audio(path: &Path) -> bool {
    AUDIO_EXTS.contains(&ext_of(path).as_str())
}

pub struct Library {
    pub store: Store,
    pub tracks: Vec<Track>,
    pub folders: Vec<String>,
    pub cfg: Map<String, Value>,

    pub by_path: HashMap<String, usize>,
    pub albums: HashMap<String, Album>,
    pub artists: HashMap<String, Group>,
    pub genres: HashMap<String, Group>,

    /// Bumped whenever the tracks change; sorted lists are cached by it.
    pub rev: u64,
    memo: HashMap<String, Vec<usize>>,
    memo_rev: u64,
    /// What search matches, per track (title, artist, album and genre, normalized), as of [hay_rev].
    hay: Vec<String>,
    hay_rev: u64,

    /// Cover file per cover key, once looked up (None: the album has none).
    pub covers: HashMap<String, Option<String>>,
    lyrics_index: HashMap<String, Vec<(String, Option<LrcTags>)>>,
    lyrics_folders: HashMap<String, LyricsFolder>,
}

/// A file read by a scan.
pub struct Scanned {
    pub tracks: Vec<Track>,
    pub seen: HashSet<String>,
}

impl Library {
    pub fn load(store: Store) -> Library {
        let mut lib = Library {
            store,
            tracks: Vec::new(),
            folders: Vec::new(),
            cfg: Map::new(),
            by_path: HashMap::new(),
            albums: HashMap::new(),
            artists: HashMap::new(),
            genres: HashMap::new(),
            rev: 0,
            memo: HashMap::new(),
            memo_rev: u64::MAX,
            hay: Vec::new(),
            hay_rev: u64::MAX,
            covers: HashMap::new(),
            lyrics_index: HashMap::new(),
            lyrics_folders: HashMap::new(),
        };
        if let Some(Value::Object(l)) = lib.store.read("library") {
            if let Some(Value::Array(ts)) = l.get("tracks") {
                lib.tracks = ts
                    .iter()
                    .filter_map(|t| serde_json::from_value(t.clone()).ok())
                    .collect();
            }
            if let Some(Value::Array(fs)) = l.get("folders") {
                lib.folders = fs
                    .iter()
                    .filter_map(|f| f.as_str().map(String::from))
                    .collect();
            }
        }
        if let Some(Value::Object(c)) = lib.store.read("config") {
            lib.cfg = c;
        }
        lib.rebuild();
        lib
    }

    pub fn rebuild(&mut self) {
        self.rev += 1;
        self.by_path = self
            .tracks
            .iter()
            .enumerate()
            .map(|(i, t)| (t.path.clone(), i))
            .collect();
        self.albums.clear();
        self.artists.clear();
        self.genres.clear();
        for (i, t) in self.tracks.iter().enumerate() {
            let key = t.album_key();
            self.albums
                .entry(key.clone())
                .or_insert_with(|| Album {
                    key: key.clone(),
                    name: t.album.clone(),
                    artist: t.album_artist.clone(),
                    year: t.year,
                    tracks: Vec::new(),
                })
                .tracks
                .push(i);
            for name in t.artists() {
                let g = self.artists.entry(name.clone()).or_insert_with(|| Group {
                    name,
                    tracks: Vec::new(),
                    album_keys: Vec::new(),
                });
                g.tracks.push(i);
                if !g.album_keys.contains(&key) {
                    g.album_keys.push(key.clone());
                }
            }
            self.genres
                .entry(t.genre.clone())
                .or_insert_with(|| Group {
                    name: t.genre.clone(),
                    tracks: Vec::new(),
                    album_keys: Vec::new(),
                })
                .tracks
                .push(i);
        }
        let tracks = &self.tracks;
        for a in self.albums.values_mut() {
            a.tracks.sort_by_key(|&i| {
                (
                    tracks[i].disc_no.unwrap_or(1),
                    tracks[i].track_no.unwrap_or(0),
                )
            });
        }
    }

    /// A derived list of track indexes (a sorted list…), kept until the tracks change.
    pub fn memo(&mut self, key: &str, build: impl FnOnce(&Library) -> Vec<usize>) -> Vec<usize> {
        if self.memo_rev != self.rev {
            self.memo.clear();
            self.memo_rev = self.rev;
        }
        if let Some(v) = self.memo.get(key) {
            return v.clone();
        }
        let v = build(self);
        self.memo.insert(key.to_string(), v.clone());
        v
    }

    pub fn library_json(&self) -> Value {
        json!({ "tracks": self.tracks, "folders": self.folders })
    }

    pub fn save_library(&self) {
        self.store.write("library", &self.library_json());
    }

    pub fn save_config(&self) {
        self.store.write("config", &Value::Object(self.cfg.clone()));
    }

    // ── settings ──
    pub fn cfg_bool(&self, k: &str, def: bool) -> bool {
        self.cfg.get(k).and_then(Value::as_bool).unwrap_or(def)
    }
    pub fn cfg_str(&self, k: &str, def: &str) -> String {
        self.cfg
            .get(k)
            .and_then(Value::as_str)
            .unwrap_or(def)
            .to_string()
    }
    pub fn cfg_strings(&self, k: &str) -> Vec<String> {
        match self.cfg.get(k) {
            Some(Value::Array(a)) => a
                .iter()
                .filter_map(|v| v.as_str().map(String::from))
                .collect(),
            _ => Vec::new(),
        }
    }

    // ── scanning ──
    /// What a scan needs to know: the folders and, for every known file, its modification time and size.
    pub fn scan_input(&self) -> (Vec<String>, HashMap<String, (i64, i64)>) {
        (
            self.folders.clone(),
            self.tracks
                .iter()
                .map(|t| (t.path.clone(), (t.mtime, t.size)))
                .collect(),
        )
    }

    /// Runs on a worker thread: lists the folders and reads the new and changed files. [progress] gets (done, total).
    pub fn scan_files(
        folders: &[String],
        known: &HashMap<String, (i64, i64)>,
        force: bool,
        progress: &dyn Fn(usize, usize),
    ) -> Scanned {
        let mut seen = HashSet::new();
        let mut todo = Vec::new();
        for root in folders {
            walk(Path::new(root), &mut |p| {
                if !is_audio(p)
                    || p.file_name()
                        .is_some_and(|n| n.to_string_lossy().starts_with('.'))
                {
                    return;
                }
                let path = p.to_string_lossy().into_owned();
                let Ok(md) = std::fs::metadata(p) else { return };
                let mtime = mtime_ms(&md);
                let size = md.len() as i64;
                if force || known.get(&path) != Some(&(mtime, size)) {
                    todo.push((path.clone(), mtime, size));
                }
                seen.insert(path);
            });
        }
        let total = todo.len();
        progress(0, total);
        let mut tracks = Vec::new();
        for (n, (path, mtime, size)) in todo.into_iter().enumerate() {
            if let Some(t) = read_track(&path, mtime, size) {
                tracks.push(t);
            }
            if n % 8 == 7 {
                progress(n + 1, total);
            }
        }
        Scanned { tracks, seen }
    }

    /// Merges a scan into the library (play counts and added times are kept). Returns the old→new index map.
    pub fn apply_scan(&mut self, s: Scanned) -> HashMap<usize, usize> {
        let old_paths: Vec<String> = self.tracks.iter().map(|t| t.path.clone()).collect();
        for mut t in s.tracks {
            if let Some(&i) = self.by_path.get(&t.path) {
                let old = &self.tracks[i];
                t.plays = old.plays;
                t.last_played = old.last_played;
                t.added = old.added;
                self.tracks[i] = t;
            } else {
                self.by_path.insert(t.path.clone(), self.tracks.len());
                self.tracks.push(t);
            }
        }
        self.tracks.retain(|t| s.seen.contains(&t.path));
        self.covers.clear();
        self.rebuild();
        old_paths
            .iter()
            .enumerate()
            .filter_map(|(i, p)| self.by_path.get(p).map(|&n| (i, n)))
            .collect()
    }

    // ── covers ──
    pub fn cover_key(&self, i: usize) -> String {
        let t = &self.tracks[i];
        let dir = Path::new(&t.path)
            .parent()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default();
        let key = base64::engine::general_purpose::URL_SAFE_NO_PAD
            .encode(format!("{}\t{dir}", t.album_key()));
        key.chars().take(80).collect()
    }

    // ── lyrics (local only: nothing here ever touches the network) ──
    pub fn lyrics_roots(&self) -> Vec<String> {
        let mut roots = self.folders.clone();
        for d in self.cfg_strings("lyricsFolders") {
            if !roots.contains(&d) {
                roots.push(d);
            }
        }
        roots
    }

    /// Runs on a worker thread: every .lrc/.lyricsfile/.txt under [roots], by the keys a query can find it by.
    pub fn build_lyrics_index(roots: &[String]) -> HashMap<String, Vec<(String, Option<LrcTags>)>> {
        let mut idx: HashMap<String, Vec<(String, Option<LrcTags>)>> = HashMap::new();
        let mut seen = HashSet::new();
        for root in roots {
            walk(Path::new(root), &mut |p| {
                let ext = ext_of(p);
                if !LYRIC_EXTS.contains(&ext.as_str()) {
                    return;
                }
                let path = p.to_string_lossy().into_owned();
                if !seen.insert(path.clone()) {
                    return;
                }
                let tags = if ext == "lrc" || ext == "lyricsfile" {
                    LrcTags::read(&path)
                } else {
                    None
                };
                let c = LyricsCandidate::new(&path, tags.clone());
                for k in c.keys() {
                    idx.entry(k).or_default().push((path.clone(), tags.clone()));
                }
            });
        }
        idx
    }

    pub fn set_lyrics_index(&mut self, idx: HashMap<String, Vec<(String, Option<LrcTags>)>>) {
        self.lyrics_index = idx;
        self.lyrics_folders.clear();
    }

    /// [dir] as it is now: the snapshot while the folder is unchanged, else listed again.
    fn lyrics_folder(&mut self, dir: &str) -> Option<&LyricsFolder> {
        let m = std::fs::metadata(dir).ok().map(|md| mtime_ms(&md))?;
        if self.lyrics_folders.get(dir).is_none_or(|f| f.modified != m) {
            let mut folder = LyricsFolder::new(m);
            if let Ok(rd) = std::fs::read_dir(dir) {
                for e in rd.flatten() {
                    let p = e.path();
                    if !p.is_file() {
                        continue;
                    }
                    let ext = ext_of(&p);
                    let path = p.to_string_lossy().into_owned();
                    if LYRIC_EXTS.contains(&ext.as_str()) {
                        let tags = if ext == "lrc" || ext == "lyricsfile" {
                            LrcTags::read(&path)
                        } else {
                            None
                        };
                        folder.add_lyrics(LyricsCandidate::new(&path, tags));
                    } else if AUDIO_EXTS.contains(&ext.as_str()) {
                        folder.add_audio(&path);
                    }
                }
            }
            self.lyrics_folders.insert(dir.to_string(), folder);
        }
        self.lyrics_folders.get(dir)
    }

    /// Where lyrics for track [i] would come from: "tag", a file, or None. The track's own folder wins over the
    /// index; ties go to a synced .lrc.
    pub fn lyrics_source(&mut self, i: usize) -> Option<String> {
        let t = self.tracks[i].clone();
        if t.lyrics.as_deref().is_some_and(|l| !l.trim().is_empty()) {
            return Some("tag".into());
        }
        if !self.cfg_bool("lyricsFiles", true) {
            return None;
        }
        let q = LyricsQuery::new(&t);
        let mut best: Option<(String, bool)> = None;
        let mut best_score = 0;
        fn consider(
            best: &mut Option<(String, bool)>,
            best_score: &mut i32,
            path: &str,
            synced: bool,
            s: i32,
        ) {
            if s > *best_score
                || (s == *best_score && s > 0 && synced && !best.as_ref().is_some_and(|b| b.1))
            {
                *best = Some((path.to_string(), synced));
                *best_score = s;
            }
        }
        let dir = Path::new(&t.path)
            .parent()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default();
        if let Some(folder) = self.lyrics_folder(&dir) {
            let sib = |k: &str| folder.is_sibling(k, &t.path, &q);
            for c in folder.candidates(&q) {
                consider(
                    &mut best,
                    &mut best_score,
                    &c.path,
                    c.synced(),
                    q.score(c, true, Some(&sib)),
                );
            }
        }
        if let Some((p, _)) = best {
            return Some(p);
        }
        let mut seen = HashSet::new();
        for k in q.keys() {
            for (path, tags) in self
                .lyrics_index
                .get(&k)
                .map(|v| v.as_slice())
                .unwrap_or(&[])
            {
                let parent = Path::new(path)
                    .parent()
                    .map(|p| p.to_string_lossy().into_owned())
                    .unwrap_or_default();
                if parent == dir || !seen.insert(path.clone()) {
                    continue;
                }
                let c = LyricsCandidate::new(path, tags.clone());
                consider(
                    &mut best,
                    &mut best_score,
                    path,
                    c.synced(),
                    q.score(&c, false, None),
                );
            }
        }
        best.map(|(p, _)| p).filter(|p| Path::new(p).exists())
    }

    /// The track's own lyrics, else a local file. Never goes online.
    pub fn lyrics_for(&mut self, i: usize) -> Option<String> {
        match self.lyrics_source(i)?.as_str() {
            "tag" => self.tracks[i].lyrics.clone(),
            path => std::fs::read(path)
                .ok()
                .map(|b| String::from_utf8_lossy(&b).into_owned()),
        }
    }

    pub fn set_lyrics(&mut self, i: usize, text: &str) {
        self.tracks[i].lyrics = if text.trim().is_empty() {
            None
        } else {
            Some(text.to_string())
        };
        self.rev += 1;
    }

    pub fn count_play(&mut self, i: usize) {
        let t = &mut self.tracks[i];
        t.plays += 1;
        t.last_played = Some(now_ms());
        self.rev += 1;
    }

    // ── queries ──
    pub fn search(&mut self, q: &str) -> Vec<usize> {
        // the normalized text is built once per library change, not per track on every keystroke
        if self.hay_rev != self.rev {
            self.hay = self
                .tracks
                .iter()
                .map(|t| norm(&format!("{} {} {} {}", t.title, t.artist, t.album, t.genre)))
                .collect();
            self.hay_rev = self.rev;
        }
        let toks: Vec<String> = norm(q).split_whitespace().map(String::from).collect();
        (0..self.hay.len())
            .filter(|&i| toks.iter().all(|k| self.hay[i].contains(k.as_str())))
            .collect()
    }

    pub fn sorted_tracks(&self, list: &[usize], key: &str, asc: bool) -> Vec<usize> {
        let t = &self.tracks;
        let mut keyed: Vec<(SortKey, SortKey, usize)> = list
            .iter()
            .map(|&i| {
                let x = &t[i];
                let first = match key {
                    "artist" => SortKey::S(x.artist.to_lowercase()),
                    "album" => SortKey::S(x.album.to_lowercase()),
                    "year" => SortKey::N(x.year.unwrap_or(0) as f64),
                    "time" => SortKey::N(x.duration),
                    "added" => SortKey::N(x.mtime as f64),
                    "plays" => SortKey::N(x.plays as f64),
                    _ => SortKey::S(x.title.to_lowercase()),
                };
                let second = match key {
                    "artist" => SortKey::S(x.album.to_lowercase()),
                    "album" => SortKey::N(x.track_no.unwrap_or(0) as f64),
                    _ => SortKey::N(0.0),
                };
                (first, second, i)
            })
            .collect();
        keyed.sort_by(|a, b| {
            let c = a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1));
            if asc {
                c
            } else {
                c.reverse()
            }
        });
        keyed.into_iter().map(|k| k.2).collect()
    }

    pub fn recently_added(&self) -> Vec<usize> {
        let mut v: Vec<usize> = (0..self.tracks.len()).collect();
        v.sort_by_key(|&i| std::cmp::Reverse(self.tracks[i].mtime));
        v
    }

    pub fn recent(&self) -> Vec<usize> {
        let mut v: Vec<usize> = (0..self.tracks.len())
            .filter(|&i| self.tracks[i].last_played.is_some())
            .collect();
        v.sort_by_key(|&i| std::cmp::Reverse(self.tracks[i].last_played));
        v
    }

    /// Every ListenBrainz history entry in order with the library file it matches (None: there is none); the same song is
    /// listed once. A match is the title (or the title without "(From …)" / "[…]" / "- Remastered" notes) plus any of
    /// the track's artists, so tags like "A; B" and small naming differences still find the file. As the Flutter version.
    pub fn history_items(&self, entries: &[super::listenbrainz::LbEntry]) -> Vec<(usize, Option<usize>)> {
        let mut exact: HashMap<String, Vec<(usize, String)>> = HashMap::new();
        let mut loose: HashMap<String, Vec<(usize, String)>> = HashMap::new();
        for (i, t) in self.tracks.iter().enumerate() {
            let who = norm(&t.artist);
            exact.entry(norm(&t.title)).or_default().push((i, who.clone()));
            let b = base_title(&t.title);
            if !b.is_empty() {
                loose.entry(b).or_default().push((i, who));
            }
        }
        let find = |m: &HashMap<String, Vec<(usize, String)>>, key: &str, artist: &str| {
            m.get(key)?
                .iter()
                .find(|(_, ta)| artist.is_empty() || ta.contains(artist) || artist.contains(ta.as_str()))
                .map(|x| x.0)
        };
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        for (n, e) in entries.iter().enumerate() {
            let a = norm(&e.artist);
            if !seen.insert(format!("{a}\t{}", norm(&e.title))) {
                continue;
            }
            let mut t = find(&exact, &norm(&e.title), &a);
            if t.is_none() {
                let b = base_title(&e.title);
                if !b.is_empty() {
                    t = find(&loose, &b, &a);
                }
            }
            out.push((n, t));
        }
        out
    }

    /// The album called [album] by [artist] (case and accents ignored, and either artist name may hold the other), as
    /// the Flutter version's albumOf.
    pub fn album_of(&self, artist: &str, album: &str) -> Option<&Album> {
        let (a, n) = (norm(artist), norm(album));
        let mut found: Vec<&Album> = self.albums.values().filter(|x| norm(&x.name) == n).collect();
        found.sort_by(|x, y| x.key.cmp(&y.key)); // the same one every time
        found.into_iter().find(|x| {
            let xa = norm(&x.artist);
            a.is_empty() || xa.contains(&a) || a.contains(xa.as_str())
        })
    }

    /// The album called [album] by exactly [artist] (case and accents ignored), as the Flutter version's albumExactly.
    pub fn album_exactly(&self, artist: &str, album: &str) -> Option<&Album> {
        let (a, n) = (norm(artist), norm(album));
        let mut found: Vec<&Album> = self.albums.values().filter(|x| norm(&x.name) == n && norm(&x.artist) == a).collect();
        found.sort_by(|x, y| x.key.cmp(&y.key));
        found.into_iter().next()
    }

    /// The library's own spelling of the artist (or genre) [name], case and accents ignored.
    pub fn artist_named(&self, name: &str) -> Option<String> {
        let n = norm(name);
        self.artists.keys().filter(|k| norm(k) == n).min().cloned()
    }
    pub fn genre_named(&self, name: &str) -> Option<String> {
        let n = norm(name);
        self.genres.keys().filter(|k| norm(k) == n).min().cloned()
    }

    pub fn most_played(&self) -> Vec<usize> {
        let mut v: Vec<usize> = (0..self.tracks.len())
            .filter(|&i| self.tracks[i].plays > 0)
            .collect();
        v.sort_by_key(|&i| std::cmp::Reverse(self.tracks[i].plays));
        v
    }

    /// An artist's tracks, as the artist's page lists them: by album, then track number.
    pub fn artist_tracks(&self, name: &str) -> Vec<usize> {
        let Some(g) = self.artists.get(name) else {
            return Vec::new();
        };
        let t = &self.tracks;
        let mut v = g.tracks.clone();
        v.sort_by(|&a, &b| {
            t[a].album
                .cmp(&t[b].album)
                .then(t[a].track_no.unwrap_or(0).cmp(&t[b].track_no.unwrap_or(0)))
        });
        v
    }

    /// A genre's tracks, as the genre's page lists them: by artist.
    pub fn genre_tracks(&self, name: &str) -> Vec<usize> {
        let Some(g) = self.genres.get(name) else {
            return Vec::new();
        };
        let t = &self.tracks;
        let mut v = g.tracks.clone();
        v.sort_by(|&a, &b| t[a].artist.cmp(&t[b].artist));
        v
    }

    pub fn total_duration(&self) -> f64 {
        self.tracks.iter().map(|t| t.duration).sum()
    }

    /// Writes tags into the file, then updates the library. Fields left None are not touched.
    pub fn edit_tags(&mut self, i: usize, e: &TagEdit) -> Result<(), String> {
        write_tags(&self.tracks[i].path, e)?;
        let t = &mut self.tracks[i];
        if let Some(v) = &e.title {
            t.title = v.clone();
        }
        if let Some(v) = &e.artist {
            t.artist = v.clone();
        }
        if let Some(v) = &e.album {
            t.album = v.clone();
        }
        if let Some(v) = &e.album_artist {
            t.album_artist = v.clone();
        }
        if let Some(v) = &e.genre {
            t.genre = v.clone();
        }
        if e.year.is_some() {
            t.year = e.year;
        }
        if e.track_no.is_some() {
            t.track_no = e.track_no;
        }
        if e.disc_no.is_some() {
            t.disc_no = e.disc_no;
        }
        if let Ok(md) = std::fs::metadata(&t.path) {
            t.mtime = mtime_ms(&md);
            t.size = md.len() as i64;
        }
        Ok(())
    }

    /// After tag edits: indexes and covers again.
    pub fn after_tag_edit(&mut self) {
        self.covers.clear();
        // the embedded covers are extracted again
        for i in 0..self.tracks.len() {
            let _ =
                std::fs::remove_file(self.store.covers.join(format!("{}.img", self.cover_key(i))));
        }
        self.rebuild();
    }

    /// The artists of an album's album-artist tag that are in the library.
    pub fn album_artist_links(&self, album_artist: &str) -> Vec<String> {
        split_artists(album_artist)
            .into_iter()
            .filter(|a| self.artists.contains_key(a))
            .collect()
    }
}

#[derive(Default, Clone)]
pub struct TagEdit {
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub genre: Option<String>,
    pub year: Option<i64>,
    pub track_no: Option<i64>,
    pub disc_no: Option<i64>,
    /// Some(bytes) replaces the cover; Some(empty) removes it.
    pub cover: Option<Vec<u8>>,
}

fn write_tags(path: &str, e: &TagEdit) -> Result<(), String> {
    use lofty::config::WriteOptions;
    use lofty::picture::{Picture, PictureType};
    use lofty::tag::{Tag, TagExt};
    let mut file = lofty::read_from_path(path).map_err(|e| e.to_string())?;
    if file.primary_tag().is_none() {
        let tt = file.primary_tag_type();
        file.insert_tag(Tag::new(tt));
    }
    let tag = file.primary_tag_mut().ok_or("no tag")?;
    if let Some(v) = &e.title {
        tag.set_title(v.clone());
    }
    if let Some(v) = &e.artist {
        tag.set_artist(v.clone());
    }
    if let Some(v) = &e.album {
        tag.set_album(v.clone());
    }
    if let Some(v) = &e.album_artist {
        tag.insert_text(ItemKey::AlbumArtist, v.clone());
    }
    if let Some(v) = &e.genre {
        tag.set_genre(v.clone());
    }
    if let Some(y) = e.year {
        tag.insert_text(ItemKey::Year, y.to_string());
        tag.insert_text(ItemKey::RecordingDate, y.to_string());
    }
    if let Some(n) = e.track_no {
        tag.set_track(n as u32);
    }
    if let Some(n) = e.disc_no {
        tag.set_disk(n as u32);
    }
    if let Some(bytes) = &e.cover {
        tag.remove_picture_type(PictureType::CoverFront);
        if !bytes.is_empty() {
            let mut pic = Picture::from_reader(&mut bytes.as_slice()).map_err(|e| e.to_string())?;
            pic.set_pic_type(PictureType::CoverFront);
            tag.push_picture(pic);
        }
    }
    tag.save_to_path(path, WriteOptions::default())
        .map_err(|e| e.to_string())
}

#[derive(PartialEq)]
enum SortKey {
    S(String),
    N(f64),
}
impl Eq for SortKey {}
impl PartialOrd for SortKey {
    fn partial_cmp(&self, o: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(o))
    }
}
impl Ord for SortKey {
    fn cmp(&self, o: &Self) -> std::cmp::Ordering {
        match (self, o) {
            (SortKey::S(a), SortKey::S(b)) => a.cmp(b),
            (SortKey::N(a), SortKey::N(b)) => a.total_cmp(b),
            (SortKey::S(_), SortKey::N(_)) => std::cmp::Ordering::Greater,
            (SortKey::N(_), SortKey::S(_)) => std::cmp::Ordering::Less,
        }
    }
}

pub fn mtime_ms(md: &std::fs::Metadata) -> i64 {
    md.modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Everything under [dir]; a folder that cannot be read is skipped instead of ending the walk. Links are not followed.
pub fn walk(dir: &Path, f: &mut dyn FnMut(&Path)) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    for e in rd.flatten() {
        let Ok(ft) = e.file_type() else { continue };
        let p = e.path();
        if ft.is_dir() {
            walk(&p, f);
        } else if ft.is_file() {
            f(&p);
        }
    }
}

/// Reads one file's tags; None for a file that cannot be read.
pub fn read_track(path: &str, mtime: i64, size: i64) -> Option<Track> {
    let file = lofty::read_from_path(path).ok()?;
    let props = file.properties();
    let tag = file.primary_tag().or_else(|| file.first_tag());
    let base = Path::new(path)
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let nz = |s: Option<String>| s.map(|s| s.trim().to_string()).filter(|s| !s.is_empty());
    let title = nz(tag.and_then(|t| t.title().map(|s| s.into_owned())));
    let artist = nz(tag.and_then(|t| t.artist().map(|s| s.into_owned())));
    let album_artist = nz(tag.and_then(|t| t.get_string(ItemKey::AlbumArtist).map(String::from)));
    let album = nz(tag.and_then(|t| t.album().map(|s| s.into_owned())));
    let genre = nz(tag.and_then(|t| t.genre().map(|s| s.into_owned())));
    let year = tag
        .and_then(|t| t.date().map(|d| d.year as i64))
        .or_else(|| {
            tag.and_then(|t| t.get_string(ItemKey::Year))
                .and_then(|y| y.get(..4))
                .and_then(|y| y.parse().ok())
        });
    let lyrics = nz(tag.and_then(|t| {
        t.get_string(ItemKey::Lyrics)
            .or_else(|| t.get_string(ItemKey::UnsyncLyrics))
            .map(String::from)
    }));
    let artist_v = artist
        .clone()
        .or(album_artist.clone())
        .unwrap_or_else(|| "Unknown Artist".into());
    Some(Track {
        path: path.to_string(),
        title: title.unwrap_or(base),
        album_artist: album_artist
            .or(artist)
            .unwrap_or_else(|| "Unknown Artist".into()),
        artist: artist_v,
        album: album.unwrap_or_else(|| "Unknown Album".into()),
        genre: genre.unwrap_or_else(|| "Unknown Genre".into()),
        year,
        track_no: tag.and_then(|t| t.track()).map(|n| n as i64),
        disc_no: tag.and_then(|t| t.disk()).map(|n| n as i64),
        duration: props.duration().as_millis() as f64 / 1000.0,
        bitrate: props.audio_bitrate().map(|b| b as i64 * 1000),
        sample_rate: props.sample_rate().map(|s| s as i64),
        plays: 0,
        last_played: None,
        mtime,
        size,
        added: now_ms(),
        lyrics,
    })
}

/// Runs on a worker thread: the cached extraction, else the embedded picture (extracted into the cache), else a
/// folder image next to the track.
pub fn resolve_cover(track_path: &str, key: &str, covers_dir: &Path) -> Option<String> {
    let cached = covers_dir.join(format!("{key}.img"));
    if cached.exists() {
        return Some(cached.to_string_lossy().into_owned());
    }
    if let Ok(file) = lofty::read_from_path(track_path) {
        let pic = file
            .tags()
            .iter()
            .flat_map(|t| t.pictures())
            .next()
            .map(|p| p.data().to_vec());
        if let Some(data) = pic {
            if std::fs::write(&cached, data).is_ok() {
                return Some(cached.to_string_lossy().into_owned());
            }
        }
    }
    let dir = Path::new(track_path).parent()?;
    for n in COVER_NAMES {
        for e in COVER_EXTS {
            let f = dir.join(format!("{n}.{e}"));
            if f.exists() {
                return Some(f.to_string_lossy().into_owned());
            }
        }
    }
    None
}

/// A title without its notes: "(…)", "[…]" and " - …" taken off, and anything but letters and digits made a space.
fn base_title(s: &str) -> String {
    use std::sync::OnceLock;
    static RE: OnceLock<[regex::Regex; 3]> = OnceLock::new();
    let [notes, dash, other] = RE.get_or_init(|| {
        [
            regex::Regex::new(r"\s*[\(\[][^\)\]]*[\)\]]").unwrap(),
            regex::Regex::new(r"\s+-\s+.*$").unwrap(),
            regex::Regex::new(r"[^\p{L}\p{N}]+").unwrap(),
        ]
    });
    let s = norm(s);
    let s = notes.replace_all(&s, "");
    let s = dash.replace_all(&s, "");
    other.replace_all(&s, " ").trim().to_string()
}


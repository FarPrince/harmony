// The app's state and behavior apart from Qt: the library, the player, the session-bus services, covers and colors,
// the lyrics of the playing song and the settings. Lives on the UI thread; worker threads hand results back through
// [Post], which runs a closure on the UI thread and then lets the UI pick up what changed.
use crate::core::artist_images::{self, Lookup};
use crate::core::audio_info::{self, OutputDevice};
use crate::core::dbus::{Bus, Command, MprisState};
use crate::core::listenbrainz::{LbEntry, LbError};
use crate::core::library::{self, Library, TagEdit};
use crate::core::lrc::Lyrics;
use crate::core::model::{fmt_time, Track};
use crate::core::mpv::Event;
use crate::core::palette;
use crate::core::scrobble_log::{self, ScrobbleLog};
use crate::core::waveform;
use crate::core::player::{Effect, Player, ReplayGain};
use crate::core::queue::Repeat;
use crate::core::store::Store;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::mpsc;
use std::sync::{Arc, Mutex};

mod charts;
mod listenbrainz;
mod scrobble;

pub type Job = Box<dyn FnOnce(&mut App) + Send>;
pub type Post = Arc<dyn Fn(Job) + Send + Sync>;

/// The accent swatches of Settings → Accent.
pub const ACCENTS: [u32; 8] = [
    0xFFE8A838, 0xFFEF6F6C, 0xFFE05FA0, 0xFF9B7BE8, 0xFF5B8DEF, 0xFF34B3C9, 0xFF3FB27F, 0xFFA6C43A,
];

/// A job for the saver thread: a JSON file to write, or a reply once everything asked before is written.
enum Save {
    Write(&'static str, Value),
    Drain(mpsc::Sender<()>),
}

pub struct App {
    pub lib: Library,
    pub player: Option<Player>,
    bus: Option<Bus>,
    post: Post,
    pool: mpsc::Sender<Box<dyn FnOnce() + Send>>,
    /// The one thread that writes library.json and config.json, in the order asked (see [Save]).
    saver: mpsc::Sender<Save>,
    /// The track paths and lengths the player looks up by index (shared with its closures).
    paths: Arc<Mutex<Vec<(String, f64)>>>,

    /// The window is on screen (shown and not minimized): the position, lyrics and animations follow live.
    pub window_active: bool,
    /// The window has the keyboard focus: only then does playing music also hold off the screen lock.
    pub window_focused: bool,
    pub system_dark: bool,
    pub desktop_accent: Option<u32>,
    /// The seed of the playing track's cover (None: the accent is used).
    pub dyn_seed: Option<u32>,
    dyn_for: Option<String>,
    seeds: HashMap<String, Option<u32>>,

    pub lyrics: Option<Lyrics>,
    lyrics_for: Option<usize>,
    pub lyric_line: i32,
    /// The position the seek row shows: whole seconds while the window is in use, standing still while it is not
    /// (a seek still shows).
    pub shown_position: f64,

    pending_covers: HashSet<String>,
    blurred: HashMap<String, Option<String>>,
    pending_blur: HashSet<String>,
    /// Waveforms by track path (None: the file could not be decoded) and the ones being made.
    waves: HashMap<String, Option<String>>,
    pending_waves: HashSet<String>,
    /// Artist pictures by artist name (None: there is none), the names being looked up, and those waiting to be
    /// looked up online (two at a time).
    artist_images: HashMap<String, Option<String>>,
    pending_artists: HashSet<String>,
    artist_queue: VecDeque<String>,
    artist_fetches: usize,
    /// The default output device for Audio info, and when it was last asked for.
    out_device: Option<OutputDevice>,
    device_asked: Option<std::time::Instant>,
    pub covers_rev: i32,
    pub queue_rev: i32,
    pub cfg_rev: i32,

    pub scanning: bool,
    pub scan_done: i32,
    pub scan_total: i32,
    pub scan_error: String,

    save_gen: u64,
    cfg_gen: u64,
    queue_saved_at: f64,
    restoring: bool,
    pub raise_requested: bool,
    pub quit_requested: bool,
    pub toast: String,
    pub toast_rev: i32,

    /// ListenBrainz: what Settings shows changed (lb_rev), the queue being sent (and whether to go again after), the
    /// sign-in under way (and what to tell the user), the last submitting error and the profile totals.
    pub lb_rev: i32,
    fm_flushing: bool,
    fm_again: bool,
    fm_busy: bool,
    /// The sign-in token waiting for the user's approval on last.fm.
    fm_token: Option<String>,
    fm_message: Option<String>,
    fm_error: Option<String>,
    log: ScrobbleLog,
    log_status: scrobble_log::Status,
    /// The parsed log files behind Recently played and Most played, shared with the threads that read them.
    log_reader: Arc<Mutex<scrobble_log::Reader>>,
    /// What the last import of a Last.fm export said, and whether one is under way.
    log_import: Option<String>,
    log_importing: bool,
    /// Whether the history lists now come from the log files (else from ListenBrainz).
    pub lb_history_local: bool,
    /// Whether one of the log files had content at the last look, and whether a look is under way.
    log_has_plays: bool,
    log_probing: bool,
    lb_flushing: bool,
    lb_again: bool,
    lb_busy: bool,
    lb_message: Option<String>,
    pub lb_error: Option<String>,
    lb_stats: Option<Value>,
    lb_stats_loading: bool,
    lb_stats_error: Option<String>,
    /// Recently played (newest first, one per listen) and Most played from ListenBrainz, when they were fetched (ms; the
    /// top list is skipped by quick refreshes of the recent one), and whether a refresh is under way.
    pub lb_recent: Vec<LbEntry>,
    pub lb_top: Vec<LbEntry>,
    pub lb_history_at: Option<i64>,
    lb_top_at: Option<i64>,
    pub lb_history_loading: bool,
    /// ListenBrainz lookups of the details popup by kind, artist and name: when each answer came and what it was (kept for
    /// the session, asked again behind the old answer after ten minutes), the ones under way, and the MusicBrainz ids of
    /// the artists seen so far (lower-cased name → id).
    lb_info: HashMap<String, (i64, Result<Value, LbError>)>,
    lb_info_busy: HashSet<String>,
    pub lb_info_rev: i32,
    lb_mbids: HashMap<String, String>,
    /// The Charts page (see app/charts.rs); charts_rev changes with anything it shows.
    charts: charts::ChartsState,
    pub charts_rev: i32,
}

impl App {
    pub fn new(post: Post) -> App {
        let lib = Library::load(Store::open());
        // three worker threads for covers and blurs, newest request first is not needed at this size
        let (tx, rx) = mpsc::channel::<Box<dyn FnOnce() + Send>>();
        let rx = Arc::new(Mutex::new(rx));
        for n in 0..3 {
            let rx = rx.clone();
            let _ = std::thread::Builder::new()
                .name(format!("io-{n}"))
                .spawn(move || loop {
                    let job = rx.lock().unwrap().recv();
                    match job {
                        Ok(j) => j(),
                        Err(_) => return,
                    }
                });
        }
        // library.json and config.json are serialized and written off the UI thread (the config holds the whole saved
        // queue, which can be megabytes), by one thread so that an older copy never lands after a newer one
        let (saver, saves) = mpsc::channel::<Save>();
        let dir = lib.store.dir.clone();
        let _ = std::thread::Builder::new().name("save".into()).spawn(move || {
            for job in saves {
                match job {
                    Save::Write(name, data) => Store::write_in(&dir, name, &data),
                    Save::Drain(done) => {
                        let _ = done.send(());
                    }
                }
            }
        });
        let p = post.clone();
        let log = ScrobbleLog::start(lib.store.dir.clone(), move |status| {
            p(Box::new(move |a: &mut App| {
                a.log_status = status;
                a.lb_changed();
            }))
        });
        let mut app = App {
            lib,
            player: None,
            bus: None,
            post: post.clone(),
            pool: tx,
            saver,
            paths: Arc::default(),
            window_active: true,
            window_focused: true,
            system_dark: false,
            desktop_accent: None,
            dyn_seed: None,
            dyn_for: None,
            seeds: HashMap::new(),
            lyrics: None,
            lyrics_for: None,
            lyric_line: -2,
            shown_position: 0.0,
            pending_covers: HashSet::new(),
            blurred: HashMap::new(),
            pending_blur: HashSet::new(),
            waves: HashMap::new(),
            pending_waves: HashSet::new(),
            artist_images: HashMap::new(),
            pending_artists: HashSet::new(),
            artist_queue: VecDeque::new(),
            artist_fetches: 0,
            out_device: None,
            device_asked: None,
            covers_rev: 0,
            queue_rev: 0,
            cfg_rev: 0,
            scanning: false,
            scan_done: 0,
            scan_total: 0,
            scan_error: String::new(),
            save_gen: 0,
            cfg_gen: 0,
            queue_saved_at: 0.0,
            restoring: true,
            raise_requested: false,
            quit_requested: false,
            toast: String::new(),
            toast_rev: 0,
            lb_rev: 0,
            fm_flushing: false,
            fm_again: false,
            fm_busy: false,
            fm_token: None,
            fm_message: None,
            fm_error: None,
            log,
            log_status: Default::default(),
            log_reader: Default::default(),
            log_import: None,
            log_importing: false,
            lb_history_local: false,
            log_has_plays: false,
            log_probing: false,
            lb_flushing: false,
            lb_again: false,
            lb_busy: false,
            lb_message: None,
            lb_error: None,
            lb_stats: None,
            lb_stats_loading: false,
            lb_stats_error: None,
            lb_recent: Vec::new(),
            lb_top: Vec::new(),
            lb_history_at: None,
            lb_top_at: None,
            lb_history_loading: false,
            lb_info: HashMap::new(),
            lb_info_busy: HashSet::new(),
            lb_info_rev: 0,
            lb_mbids: HashMap::new(),
            charts: Default::default(),
            charts_rev: 0,
        };
        app.desktop_accent = palette::kdeglobals_accent();

        let p = post.clone();
        let sink: Arc<dyn Fn(usize, Event) + Send + Sync> =
            Arc::new(move |n, e| p(Box::new(move |a: &mut App| a.on_mpv(n, e))));
        *app.paths.lock().unwrap() = app
            .lib
            .tracks
            .iter()
            .map(|t| (t.path.clone(), t.duration))
            .collect();
        let (pa, pb) = (app.paths.clone(), app.paths.clone());
        app.player = Player::new(
            sink,
            Box::new(move |i| {
                pa.lock()
                    .unwrap()
                    .get(i)
                    .map(|x| x.0.clone())
                    .unwrap_or_default()
            }),
            Box::new(move |i| pb.lock().unwrap().get(i).map(|x| x.1).unwrap_or(0.0)),
        );
        if app.player.is_none() {
            eprintln!("libmpv could not be started: no playback");
        }

        let p = post.clone();
        app.bus = Bus::start(Arc::new(move |c| {
            p(Box::new(move |a: &mut App| a.on_command(c)))
        }));

        if let Some(saved) = app.lib.cfg.get("queue").cloned() {
            let lib = &app.lib;
            let index_of = |p: &str| lib.by_path.get(p).copied();
            if let Some(pl) = app.player.as_mut() {
                let fx = pl.restore(&saved, &index_of);
                app.shown_position = pl.position;
                app.effects(fx);
            }
        }
        app.restoring = false;
        app.lb_migrate();
        app.lb_load_cached_stats();
        app.retry_scrobbles(); // anything queued while offline
        app.lb_load_cached_history();
        app.log_probe(Some((5 * 60, false))); // then the lists refresh, from the log or ListenBrainz
        app.index_lyrics();
        if !app.lib.folders.is_empty() && app.lib.cfg_bool("refreshOnStart", true) {
            app.scan(false);
        }
        app.update_mpris();
        app
    }

    fn post_later(&self, ms: u64, job: Job) {
        let p = self.post.clone();
        std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(ms));
            p(job);
        });
    }

    // ── saving ──
    pub fn save_soon(&mut self) {
        self.save_gen += 1;
        let gen = self.save_gen;
        self.post_later(
            500,
            Box::new(move |a| {
                if a.save_gen == gen {
                    a.write_library();
                }
            }),
        );
    }

    fn write_library(&mut self) {
        self.save_gen += 1;
        let _ = self.saver.send(Save::Write("library", self.lib.library_json()));
    }

    fn write_config(&self) {
        let _ = self.saver.send(Save::Write("config", Value::Object(self.lib.cfg.clone())));
    }

    pub fn cfg_set(&mut self, k: &str, v: Value) {
        self.lib.cfg.insert(k.to_string(), v);
        self.cfg_rev += 1;
        self.cfg_gen += 1;
        let gen = self.cfg_gen;
        self.post_later(
            600,
            Box::new(move |a| {
                if a.cfg_gen == gen {
                    a.write_config();
                }
            }),
        );
        // another log file, or the log switched on or off, can change where the history lists come from
        if matches!(k, "scrobblelog.path" | "scrobblelog.history") {
            self.log_probe(Some((0, false)));
        }
    }

    pub fn save_queue(&mut self) {
        if self.restoring {
            return;
        }
        let Some(pl) = self.player.as_ref() else {
            return;
        };
        let tracks = &self.lib.tracks;
        let snap = pl.snapshot(&|i| tracks.get(i).map(|t| t.path.clone()).unwrap_or_default());
        self.queue_saved_at = pl.position;
        self.lib.cfg.insert("queue".into(), snap);
        self.cfg_gen += 1;
        let gen = self.cfg_gen;
        self.post_later(
            600,
            Box::new(move |a| {
                if a.cfg_gen == gen {
                    a.write_config();
                }
            }),
        );
    }

    /// Before quitting: the saves that are still waiting for their timer, after the ones already on the saver thread
    /// (so none of those can land over these).
    pub fn flush(&mut self) {
        self.save_queue();
        let (done, wait) = mpsc::channel();
        if self.saver.send(Save::Drain(done)).is_ok() {
            let _ = wait.recv();
        }
        self.log.drain();
        self.lib.save_config();
        self.lib.save_library();
    }

    // ── player ──
    pub fn with_player(&mut self, f: impl FnOnce(&mut Player) -> Vec<Effect>) {
        let Some(pl) = self.player.as_mut() else {
            return;
        };
        let before = (pl.q.items.clone(), pl.q.pos);
        let fx = f(pl);
        let pl = self.player.as_ref().unwrap();
        if (pl.q.items.clone(), pl.q.pos) != before {
            self.queue_rev += 1;
        }
        if !pl.playing() || (pl.position - self.shown_position).abs() > 1.5 {
            self.shown_position = pl.position;
        }
        self.effects(fx);
        self.save_queue();
        self.update_mpris();
        self.inhibit();
    }

    fn effects(&mut self, fx: Vec<Effect>) {
        for e in fx {
            match e {
                Effect::TrackStarted(t) => {
                    self.queue_rev += 1;
                    self.load_lyrics(t);
                    self.update_dynamic_seed();
                    self.shown_position = self.player.as_ref().map_or(0.0, |p| p.position);
                    // a queue restored paused is not playing
                    if self.player.as_ref().is_some_and(|p| p.playing()) {
                        self.lb_now_playing(t);
                        self.fm_now_playing(t);
                    }
                }
                Effect::CountPlay(t) => {
                    if t < self.lib.tracks.len() {
                        self.lib.count_play(t);
                        self.save_soon();
                    }
                }
                Effect::Scrobble(t, started_ms) => self.scrobble(t, started_ms),
            }
        }
    }

    fn on_mpv(&mut self, n: usize, e: Event) {
        let Some(pl) = self.player.as_mut() else {
            return;
        };
        let jumped = matches!(e, Event::Position { jumped: true, .. });
        let fx = pl.on_event(n, e);
        let (pos, playing) = (pl.position, pl.playing());
        if self.window_active || jumped || !playing {
            self.shown_position = pos;
        }
        if let Some(l) = &self.lyrics {
            self.lyric_line = l.active_at(pos);
        }
        if let Some(bus) = &self.bus {
            if jumped {
                bus.seeked((pos * 1e6) as i64);
            } else {
                bus.set_position((pos * 1e6) as i64);
            }
        }
        let had = !fx.is_empty();
        self.effects(fx);
        if had || (pos - self.queue_saved_at).abs() >= 10.0 {
            self.save_queue();
        }
        self.update_mpris();
        self.inhibit();
    }

    pub fn set_window_active(&mut self, on: bool) {
        self.window_active = on;
        if on {
            if let Some(pl) = &self.player {
                self.shown_position = pl.position;
            }
        }
    }

    pub fn set_window_focused(&mut self, on: bool) {
        self.window_focused = on;
        self.inhibit();
    }

    fn inhibit(&mut self) {
        let playing = self.player.as_ref().is_some_and(|p| p.playing());
        let focused = self.window_focused;
        if let Some(bus) = self.bus.as_mut() {
            bus.inhibit(playing, focused);
        }
    }

    pub fn current(&self) -> Option<usize> {
        self.player
            .as_ref()
            .and_then(|p| p.current())
            .filter(|&i| i < self.lib.tracks.len())
    }

    pub fn current_track(&self) -> Option<&Track> {
        self.current().map(|i| &self.lib.tracks[i])
    }

    fn update_mpris(&mut self) {
        let Some(bus) = self.bus.as_mut() else { return };
        let Some(pl) = self.player.as_ref() else {
            return;
        };
        let cur = pl.current().filter(|&i| i < self.lib.tracks.len());
        let mut st = MprisState {
            has_track: cur.is_some(),
            playing: pl.playing(),
            loop_status: match pl.q.repeat {
                Repeat::Off => "None",
                Repeat::All => "Playlist",
                Repeat::One => "Track",
            }
            .into(),
            shuffle: pl.q.shuffle,
            rate: pl.speed,
            volume: if pl.muted { 0.0 } else { pl.volume },
            position_us: (pl.position * 1e6) as i64,
            ..Default::default()
        };
        if let Some(i) = cur {
            let t = &self.lib.tracks[i];
            let mut h = std::collections::hash_map::DefaultHasher::new();
            std::hash::Hash::hash(&t.path, &mut h);
            st.track_id = format!("/org/harmony/track/{}", std::hash::Hasher::finish(&h));
            st.title = t.title.clone();
            st.artists = t.artists();
            st.album = t.album.clone();
            st.album_artist = t.album_artist.clone();
            st.genre = t.genre.clone();
            st.length_us = (pl.duration.max(t.duration) * 1e6) as i64;
            st.url = format!("file://{}", t.path);
            st.track_no = t.track_no.unwrap_or(0);
            let key = self.lib.cover_key(i);
            if let Some(Some(f)) = self.lib.covers.get(&key) {
                st.art_url = format!("file://{f}");
            }
        }
        bus.update(st);
    }

    fn on_command(&mut self, c: Command) {
        match c {
            Command::Raise => self.raise_requested = true,
            Command::Quit => self.quit_requested = true,
            Command::Next => self.with_player(|p| p.next()),
            Command::Previous => self.with_player(|p| p.prev()),
            Command::Pause => self.with_player(|p| {
                p.set_paused(true);
                vec![]
            }),
            Command::Play => self.with_player(|p| {
                p.set_paused(false);
                vec![]
            }),
            Command::PlayPause => self.with_player(|p| {
                p.toggle();
                vec![]
            }),
            Command::Stop => self.with_player(|p| {
                p.set_paused(true);
                p.seek(0.0);
                vec![]
            }),
            Command::Seek(us) => self.with_player(|p| {
                let to = p.position + us as f64 / 1e6;
                p.seek(to);
                vec![]
            }),
            Command::SetPosition(us) => self.with_player(|p| {
                p.seek(us as f64 / 1e6);
                vec![]
            }),
            Command::SetLoop(v) => self.with_player(|p| {
                p.q.repeat = match v.as_str() {
                    "Track" => Repeat::One,
                    "Playlist" => Repeat::All,
                    _ => Repeat::Off,
                };
                vec![]
            }),
            Command::SetShuffle(on) => self.with_player(|p| {
                p.q.set_shuffle(on);
                vec![]
            }),
            Command::SetVolume(v) => self.with_player(|p| {
                p.set_volume(v);
                vec![]
            }),
            Command::SetRate(r) => self.with_player(|p| {
                p.set_speed(r);
                vec![]
            }),
            Command::Accent(c) => {
                self.desktop_accent = c.or_else(palette::kdeglobals_accent);
                self.cfg_rev += 1;
            }
        }
    }

    // ── lyrics ──
    fn load_lyrics(&mut self, t: usize) {
        self.lyrics_for = Some(t);
        self.lyrics = self.lib.lyrics_for(t).map(|text| Lyrics::parse(&text));
        let pos = self.player.as_ref().map_or(0.0, |p| p.position);
        self.lyric_line =
            self.lyrics
                .as_ref()
                .map_or(-2, |l| if l.synced { l.active_at(pos) } else { -2 });
        let times = self
            .lyrics
            .as_ref()
            .filter(|l| l.synced)
            .map(|l| l.lines.iter().map(|x| x.time).collect())
            .unwrap_or_default();
        if let Some(pl) = &self.player {
            pl.set_watch(times);
        }
    }

    /// The lyrics again (their settings, files or index changed).
    pub fn reload_lyrics(&mut self) {
        if let Some(t) = self.current() {
            self.load_lyrics(t);
        }
    }

    pub fn index_lyrics(&mut self) {
        let roots = self.lib.lyrics_roots();
        let post = self.post.clone();
        std::thread::spawn(move || {
            let idx = Library::build_lyrics_index(&roots);
            post(Box::new(move |a| {
                a.lib.set_lyrics_index(idx);
                if a.lyrics.is_none() {
                    a.reload_lyrics();
                }
            }));
        });
    }

    // ── scanning ──
    pub fn scan(&mut self, force: bool) {
        if self.scanning {
            return;
        }
        self.scanning = true;
        self.scan_done = 0;
        self.scan_total = 0;
        self.scan_error.clear();
        let (folders, known) = self.lib.scan_input();
        let post = self.post.clone();
        std::thread::spawn(move || {
            let p2 = post.clone();
            let progress = move |done: usize, total: usize| {
                p2(Box::new(move |a: &mut App| {
                    a.scan_done = done as i32;
                    a.scan_total = total as i32;
                }))
            };
            let s = Library::scan_files(&folders, &known, force, &progress);
            post(Box::new(move |a| a.apply_scan(s, force)));
        });
    }

    fn apply_scan(&mut self, s: library::Scanned, force: bool) {
        if force {
            // Reindex reads every cover again
            for i in 0..self.lib.tracks.len() {
                let _ = std::fs::remove_file(
                    self.lib
                        .store
                        .covers
                        .join(format!("{}.img", self.lib.cover_key(i))),
                );
            }
        }
        let map = self.lib.apply_scan(s);
        self.after_tracks_changed(&map);
        self.scanning = false;
        self.save_soon();
        self.index_lyrics();
    }

    /// The tracks were replaced: the queue keeps its songs at their new indexes.
    fn after_tracks_changed(&mut self, map: &HashMap<usize, usize>) {
        *self.paths.lock().unwrap() = self
            .lib
            .tracks
            .iter()
            .map(|t| (t.path.clone(), t.duration))
            .collect();
        if let Some(pl) = self.player.as_mut() {
            pl.q.remap(&|i| map.get(&i).copied());
        }
        self.pending_covers.clear();
        self.covers_rev += 1;
        self.queue_rev += 1;
        self.lyrics_for = None;
        self.reload_lyrics();
    }

    pub fn add_folder(&mut self, dir: &str) {
        if !std::path::Path::new(dir).is_dir() {
            return;
        }
        if !self.lib.folders.iter().any(|f| f == dir) {
            self.lib.folders.push(dir.to_string());
        }
        self.lib.rev += 1;
        self.save_soon();
        self.scan(false);
    }

    pub fn remove_folder(&mut self, dir: &str) {
        self.lib.folders.retain(|f| f != dir);
        self.lib.rev += 1;
        self.save_soon();
        self.scan(false);
    }

    pub fn add_lyrics_folder(&mut self, dir: &str) {
        let mut l = self.lib.cfg_strings("lyricsFolders");
        if !std::path::Path::new(dir).is_dir() || l.iter().any(|d| d == dir) {
            return;
        }
        l.push(dir.to_string());
        self.cfg_set("lyricsFolders", json!(l));
        self.index_lyrics();
    }

    pub fn remove_lyrics_folder(&mut self, dir: &str) {
        let l: Vec<String> = self
            .lib
            .cfg_strings("lyricsFolders")
            .into_iter()
            .filter(|d| d != dir)
            .collect();
        self.cfg_set("lyricsFolders", json!(l));
        self.index_lyrics();
    }

    // ── covers ──
    /// The cover of track [i] as a file path; "" while it is being looked up or when there is none.
    pub fn cover(&mut self, i: usize) -> String {
        if i >= self.lib.tracks.len() {
            return String::new();
        }
        let key = self.lib.cover_key(i);
        if let Some(c) = self.lib.covers.get(&key) {
            return c.clone().unwrap_or_default();
        }
        if self.pending_covers.insert(key.clone()) {
            let path = self.lib.tracks[i].path.clone();
            let dir = self.lib.store.covers.clone();
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let found = library::resolve_cover(&path, &key, &dir);
                post(Box::new(move |a| {
                    a.pending_covers.remove(&key);
                    a.lib.covers.insert(key, found);
                    a.covers_rev += 1;
                }));
            }));
        }
        String::new()
    }

    /// The cover blurred for the frosty background (made once, kept in the covers folder).
    pub fn blurred(&mut self, i: usize) -> String {
        let src = self.cover(i);
        if src.is_empty() {
            return String::new();
        }
        let name = format!("blur-{}.png", self.lib.cover_key(i));
        self.blur_once(src, name, 480, 9.0)
    }

    /// The track's waveform (see core::waveform), or "" while it is being decoded on the worker pool (covers_rev
    /// changes when it is) or when the file cannot be decoded.
    pub fn waveform(&mut self, i: usize) -> String {
        // only the Seamless style draws it, so the other styles never pay for the decode
        if self.lib.cfg_str("theme.style", "material") != "seamless" {
            return String::new();
        }
        let path = self.lib.tracks[i].path.clone();
        if let Some(w) = self.waves.get(&path) {
            return w.clone().unwrap_or_default();
        }
        if self.pending_waves.insert(path.clone()) {
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let made = waveform::waveform(&path);
                post(Box::new(move |a| {
                    a.pending_waves.remove(&path);
                    a.waves.insert(path, made);
                    a.covers_rev += 1;
                }));
            }));
        }
        String::new()
    }

    /// The artist's picture as a file path: a local artist.jpg (or folder.jpg in a folder named after the artist),
    /// else the one fetched from Deezer; "" while it is being looked up or when there is none (covers_rev changes when
    /// a lookup ends).
    pub fn artist_image(&mut self, name: &str) -> String {
        if let Some(p) = self.artist_images.get(name) {
            return p.clone().unwrap_or_default();
        }
        if name.is_empty() || name.starts_with("Unknown") {
            return String::new();
        }
        if self.pending_artists.insert(name.to_string()) {
            // the "is there a file" checks (dozens per artist) run off the UI thread
            let paths: Vec<String> = self.lib.artists.get(name).map_or(Vec::new(), |g| {
                g.tracks.iter().map(|&i| self.lib.tracks[i].path.clone()).collect()
            });
            let (name, dir) = (name.to_string(), self.artists_dir());
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let found = artist_images::lookup(&name, &paths, &dir);
                post(Box::new(move |a| match found {
                    Lookup::Found(p) => a.artist_found(name, Some(p)),
                    Lookup::Miss => a.artist_found(name, None),
                    Lookup::Unknown => {
                        a.artist_queue.push_back(name);
                        a.fetch_artists();
                    }
                }));
            }));
        }
        String::new()
    }

    fn artists_dir(&self) -> std::path::PathBuf {
        self.lib.store.dir.join("artists")
    }

    fn artist_found(&mut self, name: String, path: Option<String>) {
        self.pending_artists.remove(&name);
        self.artist_images.insert(name, path);
        self.covers_rev += 1;
    }

    /// Starts the online lookups waiting, two at a time so a page of artists does not flood Deezer.
    fn fetch_artists(&mut self) {
        while self.artist_fetches < 2 {
            let Some(name) = self.artist_queue.pop_front() else { return };
            self.artist_fetches += 1;
            let dir = self.artists_dir();
            let base = std::env::var("HARMONY_ARTIST_SEARCH").unwrap_or_else(|_| artist_images::DEEZER_SEARCH.into());
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let got = artist_images::fetch(&name, &base, &dir);
                post(Box::new(move |a| {
                    a.artist_fetches -= 1;
                    // network trouble is not cached on disk: the next launch tries again
                    let path = got.unwrap_or_else(|e| {
                        eprintln!("artist image for \"{name}\" failed: {e}");
                        None
                    });
                    a.artist_found(name, path.map(|p| p.to_string_lossy().into_owned()));
                    a.fetch_artists();
                }));
            }));
        }
    }

    /// A Now playing background image blurred (made once per file version, kept in the covers folder).
    pub fn blurred_image(&mut self, path: &str) -> String {
        use std::hash::{Hash, Hasher};
        let Ok(meta) = std::fs::metadata(path) else {
            return String::new();
        };
        let mut h = std::collections::hash_map::DefaultHasher::new();
        (path, meta.modified().ok()).hash(&mut h);
        self.blur_once(path.to_string(), format!("bgimg-{:016x}.png", h.finish()), 640, 6.0)
    }

    /// The blurred copy of src, or "" while it is being made on the worker pool (covers_rev changes when it is).
    fn blur_once(&mut self, src: String, name: String, width: u32, sigma: f32) -> String {
        if let Some(b) = self.blurred.get(&src) {
            return b.clone().unwrap_or_default();
        }
        if self.pending_blur.insert(src.clone()) {
            let out = self.lib.store.covers.join(name);
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let made = blur(&src, &out, width, sigma).then(|| out.to_string_lossy().into_owned());
                post(Box::new(move |a| {
                    a.pending_blur.remove(&src);
                    a.blurred.insert(src, made);
                    a.covers_rev += 1;
                }));
            }));
        }
        String::new()
    }

    /// The Audio info window's signal path (see audio_info), asking for the output device again after 3 s.
    pub fn audio_info(&mut self) -> String {
        if self.device_asked.is_none_or(|t| t.elapsed().as_secs_f64() > 3.0) {
            self.device_asked = Some(std::time::Instant::now());
            let post = self.post.clone();
            let _ = self.pool.send(Box::new(move || {
                let dev = audio_info::default_output_device();
                post(Box::new(move |a| a.out_device = dev));
            }));
        }
        let track = self.current_track().map(|t| (t.format(), t.effective_bitrate(), t.sample_rate));
        let Some(p) = self.player.as_ref() else {
            return String::new();
        };
        let facts = audio_info::Facts {
            tracks: self.lib.tracks.len(),
            track,
            speed: p.speed,
            pitch: p.pitch,
            replay_gain: p.replay_gain,
            preamp: p.preamp,
            crossfade: p.crossfade_enabled.then_some(p.crossfade_seconds),
            volume: p.volume,
            muted: p.muted,
            boost: p.boost,
            exclusive: p.exclusive,
        };
        let details = p.audio_details().into_iter().collect();
        audio_info::audio_info(&facts, &details, self.out_device.as_ref()).to_string()
    }

    /// The playing track's cover seed, computed off the UI thread and remembered per album.
    fn update_dynamic_seed(&mut self) {
        let Some(i) = self.current() else {
            self.dyn_seed = None;
            self.dyn_for = None;
            return;
        };
        let key = self.lib.cover_key(i);
        if self.dyn_for.as_deref() == Some(key.as_str()) {
            return;
        }
        self.dyn_for = Some(key.clone());
        if let Some(&s) = self.seeds.get(&key) {
            self.dyn_seed = s; // the scheme follows by itself: the bridge's scheme key holds the seed
            return;
        }
        let path = self.lib.tracks[i].path.clone();
        let dir = self.lib.store.covers.clone();
        let post = self.post.clone();
        let _ = self.pool.send(Box::new(move || {
            let cover = library::resolve_cover(&path, &key, &dir);
            let seed = cover.as_deref().and_then(palette::cover_seed);
            post(Box::new(move |a| {
                a.lib.covers.insert(key.clone(), cover);
                a.seeds.insert(key.clone(), seed);
                if a.dyn_for.as_deref() == Some(key.as_str()) {
                    a.dyn_seed = seed;
                    a.covers_rev += 1;
                    a.update_mpris();
                }
            }));
        }));
    }

    // ── colors ──
    pub fn accent(&self) -> u32 {
        let custom = self
            .lib
            .cfg
            .get("accent")
            .and_then(Value::as_i64)
            .map(|v| v as u32)
            .unwrap_or(ACCENTS[0]);
        if self.lib.cfg_str("accentMode", "desktop") == "desktop" {
            self.desktop_accent.unwrap_or(custom)
        } else {
            custom
        }
    }

    pub fn dark(&self) -> bool {
        match self.lib.cfg_str("theme", "system").as_str() {
            "dark" => true,
            "light" => false,
            _ => self.system_dark,
        }
    }

    fn seed(&self) -> u32 {
        if self.lib.cfg_bool("dynamicColor", true) {
            self.dyn_seed.unwrap_or_else(|| self.accent())
        } else {
            self.accent()
        }
    }

    pub fn scheme_json(&self) -> String {
        scheme_json(&palette::expressive_scheme(self.seed(), self.dark()))
    }

    /// Now playing's colors: frosty and image backgrounds are dark, so its scheme is the dark one of the same hue.
    pub fn np_scheme_json(&self) -> String {
        if self.lib.cfg_str("np.background", "frosty") == "gradient" {
            return self.scheme_json();
        }
        scheme_json(&palette::expressive_scheme(self.seed(), true))
    }

    // ── info for the pages ──
    pub fn audio_format_line(&self) -> String {
        let Some(t) = self.current_track() else {
            return String::new();
        };
        let pl = self.player.as_ref();
        let mut parts = vec![t.format()];
        if let Some(b) = t.effective_bitrate() {
            parts.push(format!("{} kb/s", (b as f64 / 1000.0).round() as i64));
        }
        let rate = pl.and_then(|p| p.sample_rate).or(t.sample_rate);
        if let Some(r) = rate {
            let k = r as f64 / 1000.0;
            parts.push(if (k - k.round()).abs() < 1e-9 {
                format!("{} kHz", k.round())
            } else {
                format!("{k:.1} kHz")
            });
        }
        if let Some(c) = pl.and_then(|p| p.channels.clone()) {
            if !c.is_empty() {
                parts.push(c);
            }
        }
        parts.retain(|p| !p.is_empty());
        parts.join(" • ")
    }

    pub fn track_json(&mut self, i: usize) -> Value {
        let Some(t) = self.lib.tracks.get(i).cloned() else {
            return Value::Null;
        };
        let source = self.lib.lyrics_source(i);
        json!({
            "index": i,
            "path": t.path,
            "title": t.title,
            "artist": t.artist,
            "artists": t.artists(),
            "album": t.album,
            "albumArtist": t.album_artist,
            "albumKey": t.album_key(),
            "genre": t.genre,
            "year": t.year,
            "trackNo": t.track_no,
            "discNo": t.disc_no,
            "duration": t.duration,
            "time": fmt_time(t.duration),
            "format": t.format(),
            "bitrate": t.effective_bitrate(),
            "sampleRate": t.sample_rate,
            "plays": t.plays,
            "lastPlayed": t.last_played,
            "size": t.size,
            "lyricsSource": source,
        })
    }

    pub fn edit_tags(&mut self, indexes: &[usize], e: &TagEdit) -> String {
        let mut err = String::new();
        for &i in indexes {
            if let Err(x) = self.lib.edit_tags(i, e) {
                err = x;
            }
        }
        self.lib.after_tag_edit();
        self.blurred.clear();
        self.seeds.clear();
        self.dyn_for = None;
        let ident: HashMap<usize, usize> = (0..self.lib.tracks.len()).map(|i| (i, i)).collect();
        self.after_tracks_changed(&ident);
        self.update_dynamic_seed();
        self.save_soon();
        err
    }

    pub fn set_lyrics(&mut self, i: usize, text: &str) {
        self.lib.set_lyrics(i, text);
        self.save_soon();
        if self.current() == Some(i) {
            self.load_lyrics(i);
        }
    }

    pub fn show_toast(&mut self, msg: &str) {
        self.toast = msg.to_string();
        self.toast_rev += 1;
    }

    pub fn replay_gain_index(&self) -> i32 {
        match self.player.as_ref().map(|p| p.replay_gain) {
            Some(ReplayGain::Track) => 1,
            Some(ReplayGain::Album) => 2,
            _ => 0,
        }
    }
}

fn scheme_json(s: &palette::Scheme) -> String {
    let m: serde_json::Map<String, Value> = s
        .iter()
        .map(|(k, v)| (k.to_string(), Value::String(format!("#{v:08x}"))))
        .collect();
    Value::Object(m).to_string()
}

/// A softly blurred copy of a cover, 480 px wide, for the frosty background.
fn blur(src: &str, out: &std::path::Path, width: u32, sigma: f32) -> bool {
    let Ok(img) = image::ImageReader::open(src).and_then(|r| r.with_guessed_format()) else {
        return false;
    };
    let Ok(img) = img.decode() else { return false };
    let small = img
        .resize(width, width, image::imageops::FilterType::Triangle)
        .to_rgb8();
    let blurred = image::imageops::blur(&small, sigma);
    blurred.save(out).is_ok()
}

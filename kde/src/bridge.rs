// The QML side's view of the app: one Backend singleton (properties and calls), and list models for track lists,
// tile grids and the queue. All of it runs on the UI thread; the app itself lives in a thread-local [App], borrowed
// only for as long as one call takes and never while a property is set (setting one runs QML bindings, which may
// call back in).
use crate::app::{App, Job, Post};
use crate::core::library::TagEdit;
use crate::core::model::{count, fmt_long, fmt_time, fmt_when, now_ms};
use crate::core::player::ReplayGain;
use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::{
    QByteArray, QHash, QHashPair_i32_QByteArray, QModelIndex, QString, QStringList, QVariant,
};
use serde_json::{json, Value};
use std::cell::{Cell, RefCell};
use std::sync::OnceLock;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
        include!("cxx-qt-lib/qstringlist.h");
        type QStringList = cxx_qt_lib::QStringList;
        include!("cxx-qt-lib/qvariant.h");
        type QVariant = cxx_qt_lib::QVariant;
        include!("cxx-qt-lib/qmodelindex.h");
        type QModelIndex = cxx_qt_lib::QModelIndex;
        include!("cxx-qt-lib/qhash.h");
        type QHash_i32_QByteArray = cxx_qt_lib::QHash<cxx_qt_lib::QHashPair_i32_QByteArray>;
        include!(<QtCore/QAbstractListModel>);
        type QAbstractListModel;
    }

    #[auto_cxx_name]
    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(i32, rev)]
        #[qproperty(i32, covers_rev)]
        #[qproperty(i32, cfg_rev)]
        #[qproperty(i32, queue_rev)]
        #[qproperty(i32, track_count)]
        #[qproperty(bool, scanning)]
        #[qproperty(i32, scan_done)]
        #[qproperty(i32, scan_total)]
        #[qproperty(bool, has_track)]
        #[qproperty(bool, playing)]
        #[qproperty(i32, cur_index)]
        #[qproperty(QString, cur_title)]
        #[qproperty(QStringList, cur_artists)]
        #[qproperty(QString, cur_album)]
        #[qproperty(QString, cur_album_key)]
        #[qproperty(QString, cur_genre)]
        #[qproperty(i32, cur_year)]
        #[qproperty(QString, cur_path)]
        #[qproperty(QString, cur_blurred)]
        #[qproperty(QString, cur_wave)]
        #[qproperty(QString, format_line)]
        #[qproperty(f64, position)]
        #[qproperty(f64, duration)]
        #[qproperty(bool, shuffle)]
        #[qproperty(i32, repeat)]
        #[qproperty(f64, volume)]
        #[qproperty(bool, muted)]
        #[qproperty(f64, speed)]
        #[qproperty(f64, pitch)]
        #[qproperty(i32, boost)]
        #[qproperty(bool, crossfade_enabled)]
        #[qproperty(i32, crossfade_seconds)]
        #[qproperty(i32, replay_gain)]
        #[qproperty(f64, preamp)]
        #[qproperty(bool, exclusive)]
        #[qproperty(i32, queue_pos)]
        #[qproperty(i32, queue_len)]
        #[qproperty(QStringList, lyrics_lines)]
        #[qproperty(QString, lyrics_times)]
        #[qproperty(bool, lyrics_synced)]
        #[qproperty(bool, has_lyrics)]
        #[qproperty(i32, lyric_line)]
        #[qproperty(QString, scheme)]
        #[qproperty(QString, np_scheme)]
        #[qproperty(bool, dark)]
        #[qproperty(QString, cfg)]
        #[qproperty(bool, window_active)]
        #[qproperty(i32, toast_rev)]
        #[qproperty(QString, toast_text)]
        #[qproperty(QString, listenbrainz)]
        #[qproperty(QString, scrobbling)]
        #[qproperty(i32, lb_info_rev)]
        #[qproperty(i32, charts_rev)]
        #[qproperty(i32, raise_rev)]
        #[qproperty(bool, quitting)]
        type Backend = super::BackendRust;
    }

    extern "RustQt" {
        #[qinvokable]
        fn init(self: Pin<&mut Backend>);
        #[qinvokable]
        #[cxx_name = "setWindowInUse"]
        fn set_window_in_use(self: Pin<&mut Backend>, on: bool);
        #[qinvokable]
        #[cxx_name = "setWindowFocused"]
        fn set_window_focused(self: Pin<&mut Backend>, on: bool);
        #[qinvokable]
        #[cxx_name = "setSystemDark"]
        fn set_system_dark(self: Pin<&mut Backend>, on: bool);
        #[qinvokable]
        fn flush(self: Pin<&mut Backend>);

        // transport
        #[qinvokable]
        fn toggle(self: Pin<&mut Backend>);
        #[qinvokable]
        fn next(self: Pin<&mut Backend>);
        #[qinvokable]
        fn prev(self: Pin<&mut Backend>);
        #[qinvokable]
        fn seek(self: Pin<&mut Backend>, secs: f64);
        #[qinvokable]
        #[cxx_name = "seekBy"]
        fn seek_by(self: Pin<&mut Backend>, secs: f64);
        #[qinvokable]
        #[cxx_name = "setVolumeTo"]
        fn set_volume_to(self: Pin<&mut Backend>, v: f64);
        #[qinvokable]
        #[cxx_name = "toggleMute"]
        fn toggle_mute(self: Pin<&mut Backend>);
        #[qinvokable]
        #[cxx_name = "setShuffleOn"]
        fn set_shuffle_on(self: Pin<&mut Backend>, on: bool);
        #[qinvokable]
        #[cxx_name = "cycleRepeat"]
        fn cycle_repeat(self: Pin<&mut Backend>);
        #[qinvokable]
        #[cxx_name = "setAudio"]
        fn set_audio(self: Pin<&mut Backend>, key: &QString, value: f64);
        #[qinvokable]
        #[cxx_name = "audioInfo"]
        fn audio_info(self: &Backend) -> QString;

        // queue
        #[qinvokable]
        #[cxx_name = "playQueueIndex"]
        fn play_queue_index(self: Pin<&mut Backend>, i: i32);
        #[qinvokable]
        #[cxx_name = "removeFromQueue"]
        fn remove_from_queue(self: Pin<&mut Backend>, i: i32);
        #[qinvokable]
        #[cxx_name = "moveInQueue"]
        fn move_in_queue(self: Pin<&mut Backend>, from: i32, to: i32);
        #[qinvokable]
        #[cxx_name = "clearQueue"]
        fn clear_queue(self: Pin<&mut Backend>);
        /// [action]: play, shuffle, next, queue; [indexes]: library track indexes as JSON.
        #[qinvokable]
        #[cxx_name = "act"]
        fn act(self: Pin<&mut Backend>, action: &QString, indexes: &QString, start: i32);
        /// The tracks of picked items ([{kind, key}] as JSON), in the pages' order.
        #[qinvokable]
        #[cxx_name = "tracksOf"]
        fn tracks_of(self: &Backend, items: &QString) -> QString;

        // library
        #[qinvokable]
        fn cover(self: &Backend, track: i32) -> QString;
        #[qinvokable]
        fn blurred(self: &Backend, track: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "artistImage"]
        fn artist_image(self: &Backend, name: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "blurredImage"]
        fn blurred_image(self: &Backend, path: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "pageInfo"]
        fn page_info(self: &Backend, kind: &QString, arg: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "trackInfo"]
        fn track_info(self: &Backend, track: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "editTags"]
        fn edit_tags(self: Pin<&mut Backend>, tracks: &QString, edit: &QString) -> QString;
        #[qinvokable]
        #[cxx_name = "lyricsText"]
        fn lyrics_text(self: &Backend, track: i32) -> QString;
        #[qinvokable]
        #[cxx_name = "setLyrics"]
        fn set_lyrics(self: Pin<&mut Backend>, track: i32, text: &QString);
        #[qinvokable]
        #[cxx_name = "addFolder"]
        fn add_folder(self: Pin<&mut Backend>, dir: &QString);
        #[qinvokable]
        #[cxx_name = "removeFolder"]
        fn remove_folder(self: Pin<&mut Backend>, dir: &QString);
        #[qinvokable]
        #[cxx_name = "addLyricsFolder"]
        fn add_lyrics_folder(self: Pin<&mut Backend>, dir: &QString);
        #[qinvokable]
        #[cxx_name = "removeLyricsFolder"]
        fn remove_lyrics_folder(self: Pin<&mut Backend>, dir: &QString);
        #[qinvokable]
        fn refresh(self: Pin<&mut Backend>);
        #[qinvokable]
        fn reindex(self: Pin<&mut Backend>);
        #[qinvokable]
        fn folders(self: &Backend) -> QString;
        #[qinvokable]
        fn stats(self: &Backend) -> QString;

        // settings: the whole config is the `cfg` property (JSON); a change goes through here
        #[qinvokable]
        #[cxx_name = "writeCfg"]
        fn write_cfg(self: Pin<&mut Backend>, key: &QString, json_value: &QString);
        #[qinvokable]
        fn accents(self: &Backend) -> QString;
        #[qinvokable]
        #[cxx_name = "desktopAccent"]
        fn desktop_accent(self: &Backend) -> QString;
        #[qinvokable]
        fn toast(self: Pin<&mut Backend>, msg: &QString);

        // ListenBrainz (Settings): the state is the `listenbrainz` property (JSON)
        /// Last.fm's sign-in: asks for a token and opens the approval page (an empty secret keeps the stored one);
        /// fmFinish turns the approved token into a session.
        #[qinvokable]
        #[cxx_name = "fmConnect"]
        fn fm_connect(self: Pin<&mut Backend>, api_key: &QString, secret: &QString);
        #[qinvokable]
        #[cxx_name = "fmFinish"]
        fn fm_finish(self: Pin<&mut Backend>);
        /// logReadPaths sets the files besides the log that Recently played and Most played read (separated by semicolons).
        #[qinvokable]
        #[cxx_name = "setLogReadPaths"]
        fn set_log_read_paths(self: Pin<&mut Backend>, paths: &QString);
        /// importLastfm merges a Last.fm export (CSV) into the local scrobble log.
        #[qinvokable]
        #[cxx_name = "importLastfm"]
        fn import_lastfm(self: Pin<&mut Backend>, path: &QString);
        #[qinvokable]
        #[cxx_name = "fmDisconnect"]
        fn fm_disconnect(self: Pin<&mut Backend>);
        /// Signs in with the token from listenbrainz.org/settings.
        #[qinvokable]
        #[cxx_name = "lbConnect"]
        fn lb_connect(self: Pin<&mut Backend>, token: &QString);
        #[qinvokable]
        #[cxx_name = "lbDisconnect"]
        fn lb_disconnect(self: Pin<&mut Backend>);
        #[qinvokable]
        #[cxx_name = "lbRefreshStats"]
        fn lb_refresh_stats(self: Pin<&mut Backend>, only_if_stale: bool);
        #[qinvokable]
        #[cxx_name = "lbSetUseHistory"]
        fn lb_set_use_history(self: Pin<&mut Backend>, on: bool);
        /// Recently played or Most played opened (kind), or its Refresh pressed (force).
        #[qinvokable]
        #[cxx_name = "lbRefreshHistory"]
        fn lb_refresh_history(self: Pin<&mut Backend>, kind: &QString, force: bool);
        /// The details popup's lookups (JSON; see App::lb_info); lbInfoRev changes when one comes in.
        #[qinvokable]
        #[cxx_name = "lbInfo"]
        fn lb_info(self: &Backend, kind: &QString, artist: &QString, name: &QString, retry: bool) -> QString;
        /// The Charts page (JSON; see App::charts_json); chartsRev changes with anything it shows.
        #[qinvokable]
        #[cxx_name = "chartsJson"]
        fn charts_json(self: &Backend) -> QString;
        /// The page opened (or Refresh pressed: force).
        #[qinvokable]
        #[cxx_name = "chartsLoad"]
        fn charts_load(self: Pin<&mut Backend>, force: bool);
        /// Another view (all, artists, albums, tracks, insights) or period; an empty one stays as it is.
        #[qinvokable]
        #[cxx_name = "chartsSelect"]
        fn charts_select(self: Pin<&mut Backend>, mode: &QString, period: &QString);
    }

    impl cxx_qt::Threading for Backend {}

    #[auto_cxx_name]
    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[base = QAbstractListModel]
        #[qproperty(i32, count)]
        #[qproperty(QString, ids)]
        type TrackList = super::TrackListRust;

        #[qobject]
        #[qml_element]
        #[base = QAbstractListModel]
        #[qproperty(i32, count)]
        type TileList = super::TileListRust;

        #[qobject]
        #[qml_element]
        #[base = QAbstractListModel]
        #[qproperty(i32, count)]
        type QueueList = super::QueueListRust;
    }

    unsafe extern "RustQt" {
        #[inherit]
        #[cxx_name = "beginResetModel"]
        fn begin_reset_model(self: Pin<&mut TrackList>);
        #[inherit]
        #[cxx_name = "endResetModel"]
        fn end_reset_model(self: Pin<&mut TrackList>);
        #[qinvokable]
        #[cxx_override]
        fn data(self: &TrackList, index: &QModelIndex, role: i32) -> QVariant;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "roleNames"]
        fn role_names(self: &TrackList) -> QHash_i32_QByteArray;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "rowCount"]
        fn row_count(self: &TrackList, parent: &QModelIndex) -> i32;
        /// kind: tracks, added, recent, most, album, artist, genre, search.
        #[qinvokable]
        fn load(
            self: Pin<&mut TrackList>,
            kind: &QString,
            arg: &QString,
            sort: &QString,
            asc: bool,
        );
        #[qinvokable]
        #[cxx_name = "trackAt"]
        fn track_at(self: &TrackList, row: i32) -> i32;

        #[inherit]
        #[cxx_name = "beginResetModel"]
        fn begin_reset_model(self: Pin<&mut TileList>);
        #[inherit]
        #[cxx_name = "endResetModel"]
        fn end_reset_model(self: Pin<&mut TileList>);
        #[qinvokable]
        #[cxx_override]
        fn data(self: &TileList, index: &QModelIndex, role: i32) -> QVariant;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "roleNames"]
        fn role_names(self: &TileList) -> QHash_i32_QByteArray;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "rowCount"]
        fn row_count(self: &TileList, parent: &QModelIndex) -> i32;
        /// kind: albums, artists, genres, artistAlbums, searchAlbums, searchArtists.
        #[qinvokable]
        fn load(self: Pin<&mut TileList>, kind: &QString, arg: &QString, sort: &QString, asc: bool);
        #[qinvokable]
        #[cxx_name = "keyAt"]
        fn key_at(self: &TileList, row: i32) -> QString;

        #[inherit]
        #[cxx_name = "beginResetModel"]
        fn begin_reset_model(self: Pin<&mut QueueList>);
        #[inherit]
        #[cxx_name = "endResetModel"]
        fn end_reset_model(self: Pin<&mut QueueList>);
        #[qinvokable]
        #[cxx_override]
        fn data(self: &QueueList, index: &QModelIndex, role: i32) -> QVariant;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "roleNames"]
        fn role_names(self: &QueueList) -> QHash_i32_QByteArray;
        #[qinvokable]
        #[cxx_override]
        #[cxx_name = "rowCount"]
        fn row_count(self: &QueueList, parent: &QModelIndex) -> i32;
        #[qinvokable]
        fn reload(self: Pin<&mut QueueList>);
    }
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
    static SYNC_QUEUED: Cell<bool> = const { Cell::new(false) };
}

static UI: OnceLock<cxx_qt::CxxQtThread<qobject::Backend>> = OnceLock::new();

/// Runs [f] with the app (on the UI thread). Never set a Qt property inside: see the top of this file.
fn with<R: Default>(f: impl FnOnce(&mut App) -> R) -> R {
    APP.with(|a| match a.try_borrow_mut() {
        Ok(mut g) => g.as_mut().map(f).unwrap_or_default(),
        Err(_) => {
            eprintln!("harmony: re-entrant call into the app (ignored)");
            R::default()
        }
    })
}

/// The UI picks up what changed on the next turn of the event loop (several changes in a row share one).
fn request_sync() {
    if SYNC_QUEUED.with(|q| q.replace(true)) {
        return;
    }
    let queued = UI.get().is_some_and(|ui| {
        ui.queue(|b| {
            SYNC_QUEUED.with(|q| q.set(false));
            b.sync();
        })
        .is_ok()
    });
    if !queued {
        SYNC_QUEUED.with(|q| q.set(false));
    }
}

fn qs(s: &str) -> QString {
    QString::from(s)
}

fn qsl(v: &[String]) -> QStringList {
    let mut l = QStringList::default();
    for s in v {
        l.append(QString::from(s.as_str()));
    }
    l
}

fn parse_indexes(s: &QString) -> Vec<usize> {
    serde_json::from_str::<Vec<i64>>(&s.to_string())
        .unwrap_or_default()
        .into_iter()
        .filter(|&i| i >= 0)
        .map(|i| i as usize)
        .collect()
}

#[derive(Default)]
pub struct BackendRust {
    rev: i32,
    covers_rev: i32,
    cfg_rev: i32,
    queue_rev: i32,
    track_count: i32,
    scanning: bool,
    scan_done: i32,
    scan_total: i32,
    has_track: bool,
    playing: bool,
    cur_index: i32,
    cur_title: QString,
    cur_artists: QStringList,
    cur_album: QString,
    cur_album_key: QString,
    cur_genre: QString,
    cur_year: i32,
    cur_path: QString,
    cur_blurred: QString,
    cur_wave: QString,
    format_line: QString,
    position: f64,
    duration: f64,
    shuffle: bool,
    repeat: i32,
    volume: f64,
    muted: bool,
    speed: f64,
    pitch: f64,
    boost: i32,
    crossfade_enabled: bool,
    crossfade_seconds: i32,
    replay_gain: i32,
    preamp: f64,
    exclusive: bool,
    queue_pos: i32,
    queue_len: i32,
    lyrics_lines: QStringList,
    lyrics_times: QString,
    lyrics_synced: bool,
    has_lyrics: bool,
    lyric_line: i32,
    scheme: QString,
    np_scheme: QString,
    dark: bool,
    cfg: QString,
    window_active: bool,
    toast_rev: i32,
    toast_text: QString,
    listenbrainz: QString,
    scrobbling: QString,
    lb_info_rev: i32,
    charts_rev: i32,
    raise_rev: i32,
    quitting: bool,
    // what the last sync saw, so the big values are only rebuilt when they change
    seen_lyrics: Option<(usize, usize)>,
    seen_scheme: Option<(u64, i32)>,
    seen_lb: Option<i32>,
}

/// What the UI shows, read from the app in one go.
#[derive(Default)]
struct Snapshot {
    rev: i32,
    covers_rev: i32,
    cfg_rev: i32,
    queue_rev: i32,
    track_count: i32,
    scanning: bool,
    scan_done: i32,
    scan_total: i32,
    has_track: bool,
    playing: bool,
    cur: i32,
    title: String,
    artists: Vec<String>,
    album: String,
    album_key: String,
    genre: String,
    year: i32,
    path: String,
    blurred: String,
    wave: String,
    format_line: String,
    position: f64,
    duration: f64,
    shuffle: bool,
    repeat: i32,
    volume: f64,
    muted: bool,
    speed: f64,
    pitch: f64,
    boost: i32,
    crossfade_enabled: bool,
    crossfade_seconds: i32,
    replay_gain: i32,
    preamp: f64,
    exclusive: bool,
    queue_pos: i32,
    queue_len: i32,
    lyrics: Option<(Vec<String>, Vec<f64>, bool)>,
    lyrics_key: Option<(usize, usize)>,
    lyric_line: i32,
    scheme: Option<(String, String, bool)>,
    scheme_key: (u64, i32),
    cfg: Option<String>,
    window_active: bool,
    toast: Option<(i32, String)>,
    raise: bool,
    quit: bool,
    lb: Option<(i32, String, String)>,
    lb_info_rev: i32,
    charts_rev: i32,
}

impl qobject::Backend {
    fn sync(mut self: Pin<&mut Self>) {
        let seen_lyrics = self.rust().seen_lyrics;
        let seen_scheme = self.rust().seen_scheme;
        let seen_cfg = self.rust().cfg_rev;
        let seen_toast = self.rust().toast_rev;
        let seen_lb = self.rust().seen_lb;
        let s = with(|a| {
            let mut s = Snapshot {
                rev: a.lib.rev as i32,
                covers_rev: a.covers_rev,
                lb_info_rev: a.lb_info_rev,
                charts_rev: a.charts_rev,
                cfg_rev: a.cfg_rev,
                queue_rev: a.queue_rev,
                track_count: a.lib.tracks.len() as i32,
                scanning: a.scanning,
                scan_done: a.scan_done,
                scan_total: a.scan_total,
                position: a.shown_position,
                lyric_line: a.lyric_line,
                window_active: a.window_active,
                cur: -1,
                ..Default::default()
            };
            if let Some(pl) = a.player.as_ref() {
                s.playing = pl.playing();
                s.duration = pl.duration;
                s.shuffle = pl.q.shuffle;
                s.repeat = pl.q.repeat.index() as i32;
                s.volume = pl.volume;
                s.muted = pl.muted;
                s.speed = pl.speed;
                s.pitch = pl.pitch;
                s.boost = pl.boost as i32;
                s.crossfade_enabled = pl.crossfade_enabled;
                s.crossfade_seconds = pl.crossfade_seconds as i32;
                s.preamp = pl.preamp;
                s.exclusive = pl.exclusive;
                s.queue_pos = pl.q.pos as i32;
                s.queue_len = pl.q.items.len() as i32;
            }
            s.replay_gain = a.replay_gain_index();
            if let Some(i) = a.current() {
                s.has_track = true;
                s.cur = i as i32;
                let t = a.lib.tracks[i].clone();
                s.artists = t.artists();
                s.title = t.title;
                s.album_key = format!("{}\t{}", t.album_artist, t.album);
                s.album = t.album;
                s.genre = t.genre;
                s.year = t.year.unwrap_or(0) as i32;
                s.path = t.path;
                let url = |p: String| {
                    if p.is_empty() {
                        p
                    } else {
                        format!("file://{p}")
                    }
                };
                s.blurred = url(a.blurred(i));
                s.wave = a.waveform(i);
                s.format_line = a.audio_format_line();
                if s.duration <= 0.0 {
                    s.duration = a.lib.tracks[i].duration;
                }
            }
            let key = a.lyrics.as_ref().map(|l| {
                use std::hash::{Hash, Hasher};
                let mut h = std::collections::hash_map::DefaultHasher::new();
                for x in &l.lines {
                    x.text.hash(&mut h);
                    x.time.to_bits().hash(&mut h);
                }
                l.synced.hash(&mut h);
                (s.cur.max(0) as usize, h.finish() as usize)
            });
            s.lyrics_key = key;
            if key != seen_lyrics {
                s.lyrics = Some(match &a.lyrics {
                    Some(l) => (
                        l.lines.iter().map(|x| x.text.clone()).collect(),
                        l.lines.iter().map(|x| x.time).collect(),
                        l.synced,
                    ),
                    None => (Vec::new(), Vec::new(), false),
                });
            }
            let seed_key = (a.accent() as u64) << 32
                | a.dyn_seed.unwrap_or(0) as u64 ^ (a.dark() as u64) << 63;
            s.scheme_key = (seed_key, a.cfg_rev);
            if Some(s.scheme_key) != seen_scheme {
                s.scheme = Some((a.scheme_json(), a.np_scheme_json(), a.dark()));
            }
            if a.cfg_rev != seen_cfg || seen_scheme.is_none() {
                // without what only the core reads: the saved queue (every path in it) and the scrobbles waiting to be
                // sent, which would make every settings change re-send and re-parse megabytes
                let shown: serde_json::Map<String, Value> = a
                    .lib
                    .cfg
                    .iter()
                    .filter(|(k, _)| !matches!(k.as_str(), "queue" | "lastfm.queue" | "lastfm.secret" | "lastfm.session" | "listenbrainz.queue" | "listenbrainz.token"))
                    .map(|(k, v)| (k.clone(), v.clone()))
                    .collect();
                s.cfg = Some(Value::Object(shown).to_string());
            }
            if Some(a.lb_rev) != seen_lb || a.cfg_rev != seen_cfg {
                s.lb = Some((a.lb_rev, a.lb_json(), a.scrobbling_json()));
            }
            if a.toast_rev != seen_toast {
                s.toast = Some((a.toast_rev, a.toast.clone()));
            }
            s.raise = std::mem::take(&mut a.raise_requested);
            s.quit = a.quit_requested;
            s
        });
        let mut b = self.as_mut();
        if let Some((sch, np, dark)) = s.scheme {
            b.as_mut().set_dark(dark);
            b.as_mut().set_np_scheme(qs(&np));
            b.as_mut().set_scheme(qs(&sch));
            b.as_mut().rust_mut().seen_scheme = Some(s.scheme_key);
        }
        if let Some(c) = s.cfg {
            b.as_mut().set_cfg(qs(&c));
        }
        b.as_mut().set_cfg_rev(s.cfg_rev);
        b.as_mut().set_track_count(s.track_count);
        b.as_mut().set_rev(s.rev);
        b.as_mut().set_covers_rev(s.covers_rev);
        b.as_mut().set_scanning(s.scanning);
        b.as_mut().set_scan_done(s.scan_done);
        b.as_mut().set_scan_total(s.scan_total);
        b.as_mut().set_cur_title(qs(&s.title));
        if b.rust()
            .cur_artists
            .iter()
            .map(|x| x.to_string())
            .collect::<Vec<_>>()
            != s.artists
        {
            b.as_mut().set_cur_artists(qsl(&s.artists));
        }
        b.as_mut().set_cur_album(qs(&s.album));
        b.as_mut().set_cur_album_key(qs(&s.album_key));
        b.as_mut().set_cur_genre(qs(&s.genre));
        b.as_mut().set_cur_year(s.year);
        b.as_mut().set_cur_path(qs(&s.path));
        b.as_mut().set_cur_blurred(qs(&s.blurred));
        b.as_mut().set_cur_wave(qs(&s.wave));
        b.as_mut().set_format_line(qs(&s.format_line));
        b.as_mut().set_cur_index(s.cur);
        b.as_mut().set_has_track(s.has_track);
        b.as_mut().set_duration(s.duration);
        b.as_mut().set_position(s.position);
        b.as_mut().set_playing(s.playing);
        b.as_mut().set_shuffle(s.shuffle);
        b.as_mut().set_repeat(s.repeat);
        b.as_mut().set_volume(s.volume);
        b.as_mut().set_muted(s.muted);
        b.as_mut().set_speed(s.speed);
        b.as_mut().set_pitch(s.pitch);
        b.as_mut().set_boost(s.boost);
        b.as_mut().set_crossfade_enabled(s.crossfade_enabled);
        b.as_mut().set_crossfade_seconds(s.crossfade_seconds);
        b.as_mut().set_replay_gain(s.replay_gain);
        b.as_mut().set_preamp(s.preamp);
        b.as_mut().set_exclusive(s.exclusive);
        b.as_mut().set_queue_len(s.queue_len);
        b.as_mut().set_queue_pos(s.queue_pos);
        b.as_mut().set_queue_rev(s.queue_rev);
        if let Some((lines, times, synced)) = s.lyrics {
            b.as_mut().rust_mut().seen_lyrics = s.lyrics_key;
            b.as_mut().set_lyric_line(-2);
            b.as_mut().set_has_lyrics(s.lyrics_key.is_some());
            b.as_mut().set_lyrics_synced(synced);
            b.as_mut().set_lyrics_times(qs(&json!(times).to_string()));
            b.as_mut().set_lyrics_lines(qsl(&lines));
        }
        b.as_mut().set_lyric_line(s.lyric_line);
        b.as_mut().set_window_active(s.window_active);
        if let Some((rev, fm, sc)) = s.lb {
            b.as_mut().rust_mut().seen_lb = Some(rev);
            b.as_mut().set_listenbrainz(qs(&fm));
            b.as_mut().set_scrobbling(qs(&sc));
        }
        b.as_mut().set_lb_info_rev(s.lb_info_rev);
        b.as_mut().set_charts_rev(s.charts_rev);
        if let Some((rev, text)) = s.toast {
            b.as_mut().set_toast_text(qs(&text));
            b.as_mut().set_toast_rev(rev);
        }
        if s.quit {
            b.as_mut().set_quitting(true);
        }
        if s.raise {
            let r = b.rust().raise_rev + 1;
            b.as_mut().set_raise_rev(r);
        }
    }

    fn init(self: Pin<&mut Self>) {
        if APP.with(|a| a.borrow().is_some()) {
            return;
        }
        let _ = UI.set(self.qt_thread());
        let post: Post = std::sync::Arc::new(|job: Job| {
            if let Some(ui) = UI.get() {
                let _ = ui.queue(move |b| {
                    with(|a| job(a));
                    // straight away: a sync waiting in the queue behind this job would do, but not one that already ran
                    SYNC_QUEUED.with(|q| q.set(false));
                    b.sync();
                });
            }
        });
        let app = App::new(post);
        APP.with(|a| *a.borrow_mut() = Some(app));
        self.sync();
    }

    fn set_window_in_use(self: Pin<&mut Self>, on: bool) {
        with(|a| a.set_window_active(on));
        self.sync();
    }

    fn set_window_focused(self: Pin<&mut Self>, on: bool) {
        with(|a| a.set_window_focused(on));
    }

    fn set_system_dark(self: Pin<&mut Self>, on: bool) {
        with(|a| {
            a.system_dark = on;
            a.cfg_rev += 1;
        });
        self.sync();
    }

    fn flush(self: Pin<&mut Self>) {
        with(|a| a.flush());
    }


    fn toggle(self: Pin<&mut Self>) {
        with(|a| {
            a.with_player(|p| {
                p.toggle();
                vec![]
            })
        });
        self.sync();
    }

    fn next(self: Pin<&mut Self>) {
        with(|a| a.with_player(|p| p.next()));
        self.sync();
    }

    fn prev(self: Pin<&mut Self>) {
        with(|a| a.with_player(|p| p.prev()));
        self.sync();
    }

    fn seek(self: Pin<&mut Self>, secs: f64) {
        with(|a| {
            a.with_player(|p| {
                p.seek(secs);
                vec![]
            })
        });
        self.sync();
    }

    fn seek_by(self: Pin<&mut Self>, secs: f64) {
        with(|a| {
            a.with_player(|p| {
                let to = p.position + secs;
                p.seek(to);
                vec![]
            })
        });
        self.sync();
    }

    fn set_volume_to(self: Pin<&mut Self>, v: f64) {
        with(|a| {
            a.with_player(|p| {
                p.set_volume(v);
                vec![]
            })
        });
        self.sync();
    }

    fn toggle_mute(self: Pin<&mut Self>) {
        with(|a| {
            a.with_player(|p| {
                p.toggle_mute();
                vec![]
            })
        });
        self.sync();
    }

    fn set_shuffle_on(self: Pin<&mut Self>, on: bool) {
        with(|a| {
            a.with_player(|p| {
                p.q.set_shuffle(on);
                vec![]
            })
        });
        self.sync();
    }

    fn cycle_repeat(self: Pin<&mut Self>) {
        with(|a| {
            a.with_player(|p| {
                p.q.cycle_repeat();
                vec![]
            })
        });
        self.sync();
    }

    /// The audio control panel: speed, pitch, boost, crossfade, crossfadeOn, replayGain, preamp, exclusive.
    fn set_audio(self: Pin<&mut Self>, key: &QString, v: f64) {
        let key = key.to_string();
        with(|a| {
            a.with_player(|p| {
                match key.as_str() {
                    "speed" => p.set_speed(v),
                    "pitch" => p.set_pitch(v),
                    "boost" => p.set_boost(v.round() as i64),
                    "crossfade" => p.crossfade_seconds = (v.round() as i64).clamp(2, 30),
                    "crossfadeOn" => p.crossfade_enabled = v != 0.0,
                    "replayGain" => p.set_replay_gain(match v as i64 {
                        1 => ReplayGain::Track,
                        2 => ReplayGain::Album,
                        _ => ReplayGain::Off,
                    }),
                    "preamp" => p.set_preamp(v),
                    "exclusive" => p.set_exclusive(v != 0.0),
                    _ => {}
                }
                vec![]
            })
        });
        self.sync();
    }

    fn audio_info(&self) -> QString {
        qs(&with(|a| a.audio_info()))
    }

    fn play_queue_index(self: Pin<&mut Self>, i: i32) {
        with(|a| a.with_player(|p| p.play_index(i.max(0) as usize)));
        self.sync();
    }

    fn remove_from_queue(self: Pin<&mut Self>, i: i32) {
        with(|a| a.with_player(|p| p.remove_at(i.max(0) as usize)));
        self.sync();
    }

    fn move_in_queue(self: Pin<&mut Self>, from: i32, to: i32) {
        with(|a| {
            a.with_player(|p| {
                p.q.move_item(from.max(0) as usize, to.max(0) as usize);
                vec![]
            })
        });
        self.sync();
    }

    fn clear_queue(self: Pin<&mut Self>) {
        with(|a| {
            a.with_player(|p| {
                p.q.clear_keep_current();
                vec![]
            })
        });
        self.sync();
    }

    fn act(self: Pin<&mut Self>, action: &QString, indexes: &QString, start: i32) {
        let list = parse_indexes(indexes);
        let action = action.to_string();
        with(|a| {
            let n = a.lib.tracks.len();
            let list: Vec<usize> = list.into_iter().filter(|&i| i < n).collect();
            if list.is_empty() {
                return;
            }
            let opens_np = matches!(action.as_str(), "play" | "shuffle" | "playFrom");
            a.with_player(|p| match action.as_str() {
                "play" => p.play_all(&list),
                "shuffle" => p.play_shuffled(&list),
                "playFrom" => p.play_list(&list, start.max(0) as usize),
                "next" => p.play_next(&list),
                "queue" => p.enqueue(&list),
                _ => vec![],
            });
            if !opens_np {
                let what = if list.len() == 1 {
                    "1 track".to_string()
                } else {
                    count("track", list.len())
                };
                a.show_toast(&if action == "next" {
                    format!("{what} will play next")
                } else {
                    format!("{what} added to the queue")
                });
            }
        });
        self.sync();
    }

    fn tracks_of(&self, items: &QString) -> QString {
        let items: Vec<Value> = serde_json::from_str(&items.to_string()).unwrap_or_default();
        let out = with(|a| {
            let mut out: Vec<usize> = Vec::new();
            for it in items {
                let kind = it.get("kind").and_then(Value::as_str).unwrap_or("");
                let key = it.get("key").and_then(Value::as_str).unwrap_or("");
                match kind {
                    "track" => {
                        if let Ok(i) = key.parse::<usize>() {
                            out.push(i)
                        }
                    }
                    "album" => out.extend(
                        a.lib
                            .albums
                            .get(key)
                            .map(|x| x.tracks.clone())
                            .unwrap_or_default(),
                    ),
                    "artist" => out.extend(a.lib.artist_tracks(key)),
                    "genre" => out.extend(a.lib.genre_tracks(key)),
                    _ => {}
                }
            }
            json!(out).to_string()
        });
        qs(&out)
    }

    fn cover(&self, track: i32) -> QString {
        if track < 0 {
            return QString::default();
        }
        let p = with(|a| a.cover(track as usize));
        request_sync(); // a lookup that finished meanwhile shows on the next turn
        if p.is_empty() {
            QString::default()
        } else {
            qs(&format!("file://{p}"))
        }
    }

    fn blurred(&self, track: i32) -> QString {
        if track < 0 {
            return QString::default();
        }
        let p = with(|a| a.blurred(track as usize));
        if p.is_empty() {
            QString::default()
        } else {
            qs(&format!("file://{p}"))
        }
    }

    fn artist_image(&self, name: &QString) -> QString {
        let p = with(|a| a.artist_image(&name.to_string()));
        request_sync(); // a lookup that finished meanwhile shows on the next turn
        if p.is_empty() {
            QString::default()
        } else {
            qs(&format!("file://{p}"))
        }
    }

    fn blurred_image(&self, path: &QString) -> QString {
        let p = with(|a| a.blurred_image(&path.to_string()));
        if p.is_empty() {
            QString::default()
        } else {
            qs(&format!("file://{p}"))
        }
    }

    fn page_info(&self, kind: &QString, arg: &QString) -> QString {
        let (kind, arg) = (kind.to_string(), arg.to_string());
        let v = with(|a| page_info(a, &kind, &arg));
        qs(&v.to_string())
    }

    fn track_info(&self, track: i32) -> QString {
        let v = with(|a| a.track_json(track.max(0) as usize));
        qs(&v.to_string())
    }

    fn edit_tags(self: Pin<&mut Self>, tracks: &QString, edit: &QString) -> QString {
        let list = parse_indexes(tracks);
        let e: Value = serde_json::from_str(&edit.to_string()).unwrap_or(Value::Null);
        let s = |k: &str| e.get(k).and_then(Value::as_str).map(String::from);
        let n = |k: &str| e.get(k).and_then(Value::as_i64);
        let cover = match e.get("cover").and_then(Value::as_str) {
            Some("") => Some(Vec::new()),
            Some(path) => std::fs::read(path).ok(),
            None => None,
        };
        let edit = TagEdit {
            title: s("title"),
            artist: s("artist"),
            album: s("album"),
            album_artist: s("albumArtist"),
            genre: s("genre"),
            year: n("year"),
            track_no: n("trackNo"),
            disc_no: n("discNo"),
            cover,
        };
        let err = with(|a| a.edit_tags(&list, &edit));
        self.sync();
        qs(&err)
    }

    fn lyrics_text(&self, track: i32) -> QString {
        qs(&with(|a| {
            if track >= 0 {
                a.lib.lyrics_for(track as usize).unwrap_or_default()
            } else {
                String::new()
            }
        }))
    }

    fn set_lyrics(self: Pin<&mut Self>, track: i32, text: &QString) {
        let text = text.to_string();
        with(|a| {
            if track >= 0 && (track as usize) < a.lib.tracks.len() {
                a.set_lyrics(track as usize, &text)
            }
        });
        self.sync();
    }

    fn add_folder(self: Pin<&mut Self>, dir: &QString) {
        let d = local_path(dir);
        with(|a| a.add_folder(&d));
        self.sync();
    }

    fn remove_folder(self: Pin<&mut Self>, dir: &QString) {
        let d = dir.to_string();
        with(|a| a.remove_folder(&d));
        self.sync();
    }

    fn add_lyrics_folder(self: Pin<&mut Self>, dir: &QString) {
        let d = local_path(dir);
        with(|a| a.add_lyrics_folder(&d));
        self.sync();
    }

    fn remove_lyrics_folder(self: Pin<&mut Self>, dir: &QString) {
        let d = dir.to_string();
        with(|a| a.remove_lyrics_folder(&d));
        self.sync();
    }

    fn refresh(self: Pin<&mut Self>) {
        with(|a| a.scan(false));
        self.sync();
    }

    fn reindex(self: Pin<&mut Self>) {
        with(|a| a.scan(true));
        self.sync();
    }

    fn folders(&self) -> QString {
        qs(&with(|a| {
            json!({ "library": a.lib.folders, "lyrics": a.lib.cfg_strings("lyricsFolders") })
                .to_string()
        }))
    }

    fn stats(&self) -> QString {
        qs(&with(|a| {
            let plays: i64 = a.lib.tracks.iter().map(|t| t.plays).sum();
            json!({
                "tracks": count("track", a.lib.tracks.len()),
                "albums": count("album", a.lib.albums.len()),
                "artists": count("artist", a.lib.artists.len()),
                "genres": count("genre", a.lib.genres.len()),
                "duration": fmt_long(a.lib.total_duration()),
                "plays": count("play", plays as usize),
                "error": a.scan_error,
            })
            .to_string()
        }))
    }

    fn write_cfg(self: Pin<&mut Self>, key: &QString, json_value: &QString) {
        let key = key.to_string();
        let v: Value = serde_json::from_str(&json_value.to_string()).unwrap_or(Value::Null);
        with(|a| {
            a.cfg_set(&key, v);
            if key.starts_with("lyrics") || key == "np.background" {
                a.reload_lyrics();
            }
        });
        self.sync();
    }

    fn accents(&self) -> QString {
        qs(&json!(crate::app::ACCENTS
            .iter()
            .map(|c| format!("#{c:08x}"))
            .collect::<Vec<_>>())
        .to_string())
    }

    fn desktop_accent(&self) -> QString {
        qs(&with(|a| {
            a.desktop_accent
                .map(|c| format!("#{c:08x}"))
                .unwrap_or_default()
        }))
    }

    fn toast(self: Pin<&mut Self>, msg: &QString) {
        let m = msg.to_string();
        with(|a| a.show_toast(&m));
        self.sync();
    }

    fn lb_info(&self, kind: &QString, artist: &QString, name: &QString, retry: bool) -> QString {
        let (k, a, n) = (kind.to_string(), artist.to_string(), name.to_string());
        let v = with(|app| app.lb_info(&k, &a, &n, retry));
        qs(&v.to_string())
    }

    fn charts_json(&self) -> QString {
        qs(&with(|a| a.charts_json()).to_string())
    }

    fn charts_load(self: Pin<&mut Self>, force: bool) {
        with(|a| a.charts_load(force));
        self.sync();
    }

    fn charts_select(self: Pin<&mut Self>, mode: &QString, period: &QString) {
        let (m, p) = (mode.to_string(), period.to_string());
        with(|a| a.charts_select(&m, &p));
        self.sync();
    }

    fn fm_connect(self: Pin<&mut Self>, api_key: &QString, secret: &QString) {
        let (k, s) = (api_key.to_string(), secret.to_string());
        with(|a| a.fm_connect(&k, &s));
        self.sync();
    }

    fn fm_finish(self: Pin<&mut Self>) {
        with(|a| a.fm_finish());
        self.sync();
    }

    fn set_log_read_paths(self: Pin<&mut Self>, paths: &QString) {
        let p = paths.to_string();
        with(|a| a.set_log_read_paths(&p));
        self.sync();
    }

    fn import_lastfm(self: Pin<&mut Self>, path: &QString) {
        // a file dialog's URL is percent-encoded
        let raw = path.to_string();
        let p = raw.strip_prefix("file://").map(percent_decode).unwrap_or_else(|| raw.clone());
        with(|a| a.import_lastfm(&p));
        self.sync();
    }

    fn fm_disconnect(self: Pin<&mut Self>) {
        with(|a| a.fm_disconnect());
        self.sync();
    }

    fn lb_connect(self: Pin<&mut Self>, token: &QString) {
        let t = token.to_string();
        with(|a| a.lb_connect(&t));
        self.sync();
    }

    fn lb_disconnect(self: Pin<&mut Self>) {
        with(|a| a.lb_disconnect());
        self.sync();
    }

    fn lb_set_use_history(self: Pin<&mut Self>, on: bool) {
        with(|a| a.lb_set_use_history(on));
        self.sync();
    }

    fn lb_refresh_history(self: Pin<&mut Self>, kind: &QString, force: bool) {
        let recent = kind.to_string() == "recent";
        with(|a| match (force, recent) {
            (true, _) => a.lb_refresh_history(false),
            (false, true) => a.lb_refresh_history_if_stale(30, true),
            (false, false) => a.lb_refresh_history_if_stale(5 * 60, false),
        });
        self.sync();
    }

    fn lb_refresh_stats(self: Pin<&mut Self>, only_if_stale: bool) {
        with(|a| if only_if_stale { a.lb_refresh_stats_if_stale() } else { a.lb_refresh_stats() });
        self.sync();
    }
}

/// A folder from a file dialog (file:///…) or typed in.
fn local_path(s: &QString) -> String {
    let s = s.to_string();
    let p = s.strip_prefix("file://").unwrap_or(&s);
    percent_decode(p)
}

fn percent_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Title, subtitle and links of a page's header.
fn page_info(a: &mut App, kind: &str, arg: &str) -> Value {
    let lib = &a.lib;
    match kind {
        "tracks" => json!({
            "title": "Tracks",
            "subtitle": format!("{} · {}", count("track", lib.tracks.len()), fmt_long(lib.total_duration())),
        }),
        "albums" => json!({ "title": "Albums", "subtitle": count("album", lib.albums.len()) }),
        "artists" => json!({ "title": "Artists", "subtitle": count("artist", lib.artists.len()) }),
        "genres" => json!({ "title": "Genres", "subtitle": count("genre", lib.genres.len()) }),
        "added" => {
            json!({ "title": "Recently added", "subtitle": count("track", lib.tracks.len()) })
        }
        "recent" | "most" if a.lb_history_active() => {
            let entries = if kind == "recent" { &a.lb_recent } else { &a.lb_top };
            let items = lib.history_items(entries);
            let tracks = count("track", items.len());
            let mut local: Vec<usize> = items.iter().filter_map(|x| x.1).collect();
            local.sort_unstable();
            local.dedup();
            let from = if a.lb_history_local { "your scrobble log" } else { "ListenBrainz" };
            let subtitle = if a.lb_history_loading {
                format!("{tracks} · Loading from {from}…")
            } else if a.lb_history_at.is_none() {
                format!("{tracks} · {}", a.lb_error.clone().unwrap_or_else(|| "Not loaded yet".into()))
            } else {
                format!("{tracks} from {from} · {} in your library", local.len())
            };
            json!({
                "title": if kind == "recent" { "Recently played" } else { "Most played" },
                "subtitle": subtitle,
                "listenbrainz": true,
                "loading": a.lb_history_loading,
                "emptyText": if a.lb_history_local { "Nothing in your scrobble log yet." } else { "Nothing in your ListenBrainz history yet." },
            })
        }
        "recent" => {
            json!({ "title": "Recently played", "subtitle": count("track", lib.recent().len()) })
        }
        "most" => {
            json!({ "title": "Most played", "subtitle": count("track", lib.most_played().len()) })
        }
        "album" => match lib.albums.get(arg) {
            None => json!({ "missing": true }),
            Some(al) => {
                let dur: f64 = al.tracks.iter().map(|&i| lib.tracks[i].duration).sum();
                let year = al.year.map(|y| format!("{y} · ")).unwrap_or_default();
                json!({
                    "title": al.name,
                    "badge": "Albums",
                    "coverTrack": al.tracks.first(),
                    "artist": al.artist,
                    "links": lib.album_artist_links(&al.artist),
                    "subtitle": format!("{year}{} · {}", count("track", al.tracks.len()), fmt_long(dur)),
                    "year": al.year,
                    "genre": al.tracks.first().map(|&i| lib.tracks[i].genre.clone()),
                })
            }
        },
        "artist" => match lib.artists.get(arg) {
            None => json!({ "missing": true }),
            Some(g) => json!({
                "title": g.name,
                "badge": "Artists",
                "coverTrack": g.tracks.first(),
                "round": true,
                "subtitle": format!("{} · {}", count("album", g.album_keys.len()), count("track", g.tracks.len())),
            }),
        },
        "genre" => match lib.genres.get(arg) {
            None => json!({ "missing": true }),
            Some(g) => json!({
                "title": g.name,
                "badge": "Genres",
                "coverTrack": g.tracks.first(),
                "subtitle": count("track", g.tracks.len()),
            }),
        },
        "search" => json!({ "title": format!("“{arg}”") }),
        _ => json!({}),
    }
}

// ───────────── list models ─────────────

const R_INDEX: i32 = 0x0101;
const R_TITLE: i32 = 0x0102;
const R_ARTIST: i32 = 0x0103;
const R_ALBUM: i32 = 0x0104;
const R_ALBUM_KEY: i32 = 0x0105;
const R_TIME: i32 = 0x0106;
const R_EXTRA: i32 = 0x0107;
const R_PATH: i32 = 0x0108;
const R_ARTISTS: i32 = 0x0109;
const R_SUB: i32 = 0x010A;
const R_KEY: i32 = 0x010B;
const R_ROUND: i32 = 0x010C;
const R_ROW: i32 = 0x010D;
const R_SLOT: i32 = 0x010E;
const R_LOCAL: i32 = 0x010F;
const R_IMAGE: i32 = 0x0110;
const R_NOW: i32 = 0x0111;

fn roles(names: &[(i32, &str)]) -> QHash<QHashPair_i32_QByteArray> {
    let mut h = QHash::<QHashPair_i32_QByteArray>::default();
    for (r, n) in names {
        h.insert(*r, QByteArray::from(*n));
    }
    h
}

#[derive(Default)]
pub struct TrackListRust {
    count: i32,
    ids: QString,
    /// The tracks, in order: what plays, and what a row's slot points into.
    rows: Vec<usize>,
    /// What the extra column shows: "", "when" or "plays".
    extra: String,
    /// Recently played / Most played from ListenBrainz: every entry is a row, and only those in the library are in [rows].
    hist: Option<Vec<HistRow>>,
}

/// A row of a ListenBrainz history list: the library track it matches (with its place among the list's tracks), or what
/// ListenBrainz says about a song that is not in the library.
#[derive(PartialEq)]
struct HistRow {
    track: Option<usize>,
    slot: i32,
    title: String,
    artist: String,
    album: String,
    image: String,
    time: String,
    extra: String,
    now: bool,
}

/// The rows of Recently played (recent) or Most played from ListenBrainz, and the library tracks among them, in order.
fn history_rows(a: &App, recent: bool) -> (Vec<HistRow>, Vec<usize>) {
    let entries = if recent { &a.lb_recent } else { &a.lb_top };
    let now = now_ms();
    let fresh = a.lb_history_at.is_some_and(|at| now - at < 4 * 60 * 1000);
    let mut slots: std::collections::HashMap<usize, i32> = std::collections::HashMap::new();
    let mut playable = Vec::new();
    let mut rows = Vec::new();
    for (n, t) in a.lib.history_items(entries) {
        let e = &entries[n];
        let local = t.and_then(|i| a.lib.tracks.get(i));
        let slot = t.map_or(-1, |i| {
            *slots.entry(i).or_insert_with(|| {
                playable.push(i);
                playable.len() as i32 - 1
            })
        });
        // "Now" for what ListenBrainz called playing at the last refresh, else the later of its time and the local one
        let extra = if recent {
            if e.now_playing && fresh {
                "Now".to_string()
            } else {
                let ms = e.played_at.map(|s| s * 1000).max(local.and_then(|t| t.last_played));
                ms.map(|ms| fmt_when(ms, now)).unwrap_or_default()
            }
        } else {
            e.playcount.map(|n| count("play", n.max(0) as usize)).unwrap_or_default()
        };
        rows.push(match local {
            Some(lt) => HistRow {
                track: t,
                slot,
                title: lt.title.clone(),
                artist: lt.artist.clone(),
                album: lt.album.clone(),
                image: String::new(),
                time: fmt_time(lt.duration),
                extra,
                now: false,
            },
            None => HistRow {
                track: None,
                slot,
                title: e.title.clone(),
                artist: e.artist.clone(),
                album: e.album.clone(),
                image: e.image.clone().unwrap_or_default(),
                time: e.duration.map(|d| fmt_time(d as f64)).unwrap_or_default(),
                extra,
                now: recent && e.now_playing,
            },
        });
    }
    (rows, playable)
}

impl qobject::TrackList {
    fn data(&self, index: &QModelIndex, role: i32) -> QVariant {
        if let Some(hist) = &self.rust().hist {
            let Some(h) = hist.get(index.row() as usize) else {
                return QVariant::default();
            };
            return match role {
                R_INDEX => QVariant::from(&h.track.map_or(-1, |i| i as i32)),
                R_ROW => QVariant::from(&index.row()),
                R_SLOT => QVariant::from(&h.slot),
                R_LOCAL => QVariant::from(&h.track.is_some()),
                R_IMAGE => QVariant::from(&qs(&h.image)),
                R_NOW => QVariant::from(&h.now),
                R_TITLE => QVariant::from(&qs(&h.title)),
                R_ARTIST => QVariant::from(&qs(&h.artist)),
                R_ALBUM => QVariant::from(&qs(&h.album)),
                R_TIME => QVariant::from(&qs(&h.time)),
                R_EXTRA => QVariant::from(&qs(&h.extra)),
                R_ARTISTS | R_ALBUM_KEY | R_PATH => with(|a| {
                    let Some(t) = h.track.and_then(|i| a.lib.tracks.get(i)) else {
                        return match role {
                            R_ARTISTS => QVariant::from(&qsl(&[h.artist.clone()])),
                            _ => QVariant::from(&qs("")),
                        };
                    };
                    match role {
                        R_ARTISTS => QVariant::from(&qsl(&t.artists())),
                        R_ALBUM_KEY => QVariant::from(&qs(&t.album_key())),
                        _ => QVariant::from(&qs(&t.path)),
                    }
                }),
                _ => QVariant::default(),
            };
        }
        let Some(&i) = self.rust().rows.get(index.row() as usize) else {
            return QVariant::default();
        };
        let extra = self.rust().extra.clone();
        let row = index.row();
        with(|a| {
            let Some(t) = a.lib.tracks.get(i) else {
                return QVariant::default();
            };
            match role {
                R_INDEX => QVariant::from(&(i as i32)),
                R_ROW | R_SLOT => QVariant::from(&row),
                R_LOCAL => QVariant::from(&true),
                R_IMAGE => QVariant::from(&qs("")),
                R_NOW => QVariant::from(&false),
                R_TITLE => QVariant::from(&qs(&t.title)),
                R_ARTIST => QVariant::from(&qs(&t.artist)),
                R_ARTISTS => QVariant::from(&qsl(&t.artists())),
                R_ALBUM => QVariant::from(&qs(&t.album)),
                R_ALBUM_KEY => QVariant::from(&qs(&t.album_key())),
                R_TIME => QVariant::from(&qs(&fmt_time(t.duration))),
                R_PATH => QVariant::from(&qs(&t.path)),
                R_EXTRA => QVariant::from(&qs(&match extra.as_str() {
                    "when" => t
                        .last_played
                        .map(|ms| fmt_when(ms, now_ms()))
                        .unwrap_or_default(),
                    "plays" => count("play", t.plays.max(0) as usize),
                    _ => String::new(),
                })),
                _ => QVariant::default(),
            }
        })
    }

    fn role_names(&self) -> QHash<QHashPair_i32_QByteArray> {
        roles(&[
            (R_INDEX, "track"),
            (R_ROW, "row"),
            (R_TITLE, "title"),
            (R_ARTIST, "artist"),
            (R_ARTISTS, "artists"),
            (R_ALBUM, "album"),
            (R_ALBUM_KEY, "albumKey"),
            (R_TIME, "time"),
            (R_PATH, "path"),
            (R_EXTRA, "extra"),
            (R_SLOT, "slot"),
            (R_LOCAL, "local"),
            (R_IMAGE, "image"),
            (R_NOW, "now"),
        ])
    }

    fn row_count(&self, _parent: &QModelIndex) -> i32 {
        match &self.rust().hist {
            Some(h) => h.len() as i32,
            None => self.rust().rows.len() as i32,
        }
    }

    fn load(mut self: Pin<&mut Self>, kind: &QString, arg: &QString, sort: &QString, asc: bool) {
        let (kind, arg, sort) = (kind.to_string(), arg.to_string(), sort.to_string());
        let hist = with(|a| {
            ((kind == "recent" || kind == "most") && a.lb_history_active()).then(|| history_rows(a, kind == "recent"))
        });
        if let Some((hist, rows)) = hist {
            if self.rust().hist.as_ref() == Some(&hist) && rows == self.rust().rows {
                return;
            }
            let n = hist.len() as i32;
            self.as_mut().begin_reset_model();
            self.as_mut().rust_mut().rows = rows;
            self.as_mut().rust_mut().hist = Some(hist);
            self.as_mut().end_reset_model();
            let ids = json!(self.rust().rows).to_string();
            self.as_mut().set_ids(qs(&ids));
            self.set_count(n);
            return;
        }
        let rows = with(|a| {
            let lib = &mut a.lib;
            match kind.as_str() {
                "tracks" => {
                    let key = format!("tracks|{sort}|{asc}");
                    lib.memo(&key, |l| {
                        l.sorted_tracks(&(0..l.tracks.len()).collect::<Vec<_>>(), &sort, asc)
                    })
                }
                "added" => lib.recently_added(),
                "recent" => lib.recent(),
                "most" => lib.most_played(),
                "album" => lib
                    .albums
                    .get(&arg)
                    .map(|x| x.tracks.clone())
                    .unwrap_or_default(),
                "artist" => lib.artist_tracks(&arg),
                "genre" => lib.genre_tracks(&arg),
                "search" => lib.search(&arg),
                _ => Vec::new(),
            }
        });
        let extra = match kind.as_str() {
            "recent" => "when",
            "most" => "plays",
            _ => "",
        };
        if rows == self.rust().rows && extra == self.rust().extra && self.rust().hist.is_none() {
            return; // nothing changed: the view keeps its rows (and its scroll position)
        }
        self.as_mut().begin_reset_model();
        self.as_mut().rust_mut().hist = None;
        self.as_mut().rust_mut().rows = rows;
        self.as_mut().rust_mut().extra = extra.to_string();
        self.as_mut().end_reset_model();
        let n = self.rust().rows.len() as i32;
        let ids = json!(self.rust().rows).to_string();
        self.as_mut().set_ids(qs(&ids));
        self.set_count(n);
    }

    fn track_at(&self, row: i32) -> i32 {
        self.rust()
            .rows
            .get(row.max(0) as usize)
            .map_or(-1, |&i| i as i32)
    }
}

struct Tile {
    title: String,
    sub: String,
    cover: usize,
    key: String,
    round: bool,
}

#[derive(Default)]
pub struct TileListRust {
    count: i32,
    rows: Vec<Tile>,
    sig: String,
}

impl qobject::TileList {
    fn data(&self, index: &QModelIndex, role: i32) -> QVariant {
        let Some(t) = self.rust().rows.get(index.row() as usize) else {
            return QVariant::default();
        };
        match role {
            R_TITLE => QVariant::from(&qs(&t.title)),
            R_SUB => QVariant::from(&qs(&t.sub)),
            R_INDEX => QVariant::from(&(t.cover as i32)),
            R_KEY => QVariant::from(&qs(&t.key)),
            R_ROUND => QVariant::from(&t.round),
            R_ROW => QVariant::from(&index.row()),
            _ => QVariant::default(),
        }
    }

    fn role_names(&self) -> QHash<QHashPair_i32_QByteArray> {
        roles(&[
            (R_TITLE, "title"),
            (R_SUB, "sub"),
            (R_INDEX, "coverTrack"),
            (R_KEY, "key"),
            (R_ROUND, "round"),
            (R_ROW, "row"),
        ])
    }

    fn row_count(&self, _parent: &QModelIndex) -> i32 {
        self.rust().rows.len() as i32
    }

    fn load(mut self: Pin<&mut Self>, kind: &QString, arg: &QString, sort: &QString, asc: bool) {
        let (kind, arg, sort) = (kind.to_string(), arg.to_string(), sort.to_string());
        let (rows, sig) = with(|a| {
            let lib = &a.lib;
            let sig = format!("{kind}|{arg}|{sort}|{asc}|{}", lib.rev);
            let toks: Vec<String> = crate::core::model::norm(&arg)
                .split_whitespace()
                .map(String::from)
                .collect();
            let has = |hay: &str| {
                let h = crate::core::model::norm(hay);
                toks.iter().all(|t| h.contains(t.as_str()))
            };
            let total = |ts: &[usize]| ts.iter().map(|&i| lib.tracks[i].duration).sum::<f64>();
            let newest =
                |ts: &[usize]| ts.iter().map(|&i| lib.tracks[i].mtime).max().unwrap_or(0) as f64;
            let mut rows: Vec<(Tile, (String, f64, String))> = Vec::new();
            match kind.as_str() {
                "albums" | "searchAlbums" | "artistAlbums" => {
                    let keys: Vec<&String> = match kind.as_str() {
                        "artistAlbums" => lib
                            .artists
                            .get(&arg)
                            .map(|g| g.album_keys.iter().collect())
                            .unwrap_or_default(),
                        _ => lib.albums.keys().collect(),
                    };
                    for k in keys {
                        let Some(al) = lib.albums.get(k) else {
                            continue;
                        };
                        if kind == "searchAlbums" && !has(&format!("{} {}", al.name, al.artist)) {
                            continue;
                        }
                        let sub = match kind.as_str() {
                            "artistAlbums" => al.year.map(|y| y.to_string()).unwrap_or_default(),
                            "searchAlbums" => al.artist.clone(),
                            _ => format!(
                                "{}{}",
                                al.artist,
                                al.year.map(|y| format!(" · {y}")).unwrap_or_default()
                            ),
                        };
                        let sk = match sort.as_str() {
                            "artist" => (al.artist.to_lowercase(), 0.0, al.name.to_lowercase()),
                            "year" => (String::new(), al.year.unwrap_or(0) as f64, String::new()),
                            "tracks" => (String::new(), al.tracks.len() as f64, String::new()),
                            "duration" => (String::new(), total(&al.tracks), String::new()),
                            "added" => (String::new(), newest(&al.tracks), String::new()),
                            _ if kind == "artistAlbums" => {
                                (String::new(), -(al.year.unwrap_or(0) as f64), String::new())
                            }
                            _ => (al.name.to_lowercase(), 0.0, String::new()),
                        };
                        let tile = Tile {
                            title: al.name.clone(),
                            sub,
                            cover: al.tracks[0],
                            key: al.key.clone(),
                            round: false,
                        };
                        rows.push((tile, sk));
                    }
                }
                "artists" | "searchArtists" => {
                    for g in lib.artists.values() {
                        if kind == "searchArtists" && !has(&g.name) {
                            continue;
                        }
                        let sk = match sort.as_str() {
                            "tracks" => (String::new(), g.tracks.len() as f64, String::new()),
                            "albums" => (String::new(), g.album_keys.len() as f64, String::new()),
                            "duration" => (String::new(), total(&g.tracks), String::new()),
                            _ => (g.name.to_lowercase(), 0.0, String::new()),
                        };
                        let tile = Tile {
                            title: g.name.clone(),
                            sub: count("track", g.tracks.len()),
                            cover: g.tracks[0],
                            key: g.name.clone(),
                            round: true,
                        };
                        rows.push((tile, sk));
                    }
                }
                "genres" => {
                    for g in lib.genres.values() {
                        let sk = match sort.as_str() {
                            "tracks" => (String::new(), g.tracks.len() as f64, String::new()),
                            "duration" => (String::new(), total(&g.tracks), String::new()),
                            _ => (g.name.to_lowercase(), 0.0, String::new()),
                        };
                        let tile = Tile {
                            title: g.name.clone(),
                            sub: count("track", g.tracks.len()),
                            cover: g.tracks[0],
                            key: g.name.clone(),
                            round: false,
                        };
                        rows.push((tile, sk));
                    }
                }
                _ => {}
            }
            rows.sort_by(|x, y| {
                let c =
                    x.1 .0
                        .cmp(&y.1 .0)
                        .then(x.1 .1.total_cmp(&y.1 .1))
                        .then(x.1 .2.cmp(&y.1 .2));
                if asc || kind == "artistAlbums" {
                    c
                } else {
                    c.reverse()
                }
            });
            (rows.into_iter().map(|r| r.0).collect::<Vec<_>>(), sig)
        });
        if sig == self.rust().sig {
            return;
        }
        self.as_mut().begin_reset_model();
        self.as_mut().rust_mut().rows = rows;
        self.as_mut().rust_mut().sig = sig;
        self.as_mut().end_reset_model();
        let n = self.rust().rows.len() as i32;
        self.set_count(n);
    }
}

impl qobject::TileList {
    fn key_at(&self, row: i32) -> QString {
        self.rust()
            .rows
            .get(row.max(0) as usize)
            .map(|t| qs(&t.key))
            .unwrap_or_default()
    }
}

#[derive(Default)]
pub struct QueueListRust {
    count: i32,
    rows: Vec<usize>,
}

impl qobject::QueueList {
    fn data(&self, index: &QModelIndex, role: i32) -> QVariant {
        let Some(&i) = self.rust().rows.get(index.row() as usize) else {
            return QVariant::default();
        };
        let row = index.row();
        with(|a| {
            let Some(t) = a.lib.tracks.get(i) else {
                return QVariant::default();
            };
            match role {
                R_INDEX => QVariant::from(&(i as i32)),
                R_ROW => QVariant::from(&row),
                R_TITLE => QVariant::from(&qs(&t.title)),
                R_ARTIST => QVariant::from(&qs(&t.artist)),
                R_TIME => QVariant::from(&qs(&fmt_time(t.duration))),
                _ => QVariant::default(),
            }
        })
    }

    fn role_names(&self) -> QHash<QHashPair_i32_QByteArray> {
        roles(&[
            (R_INDEX, "track"),
            (R_ROW, "row"),
            (R_TITLE, "title"),
            (R_ARTIST, "artist"),
            (R_TIME, "time"),
        ])
    }

    fn row_count(&self, _parent: &QModelIndex) -> i32 {
        self.rust().rows.len() as i32
    }

    fn reload(mut self: Pin<&mut Self>) {
        let rows = with(|a| {
            a.player
                .as_ref()
                .map(|p| p.q.items.clone())
                .unwrap_or_default()
        });
        if rows == self.rust().rows {
            return;
        }
        self.as_mut().begin_reset_model();
        self.as_mut().rust_mut().rows = rows;
        self.as_mut().end_reset_model();
        let n = self.rust().rows.len() as i32;
        self.set_count(n);
    }
}

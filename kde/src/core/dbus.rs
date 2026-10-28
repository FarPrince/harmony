// Session-bus services: MPRIS 2 (media keys, the Plasma media widget, playerctl), the desktop accent from the
// settings portal, and the Inhibit portal (no sleep while music plays). All of it is skipped quietly without a bus.
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use zbus::blocking::Connection;
use zbus::interface;
use zbus::object_server::SignalEmitter;
use zbus::zvariant::{ObjectPath, OwnedObjectPath, OwnedValue, Value};

/// What MPRIS clients see; the app keeps it up to date.
#[derive(Clone, Default, PartialEq)]
pub struct MprisState {
    pub has_track: bool,
    pub playing: bool,
    pub loop_status: String,
    pub shuffle: bool,
    pub rate: f64,
    pub volume: f64,
    pub position_us: i64,
    pub track_id: String,
    pub title: String,
    pub artists: Vec<String>,
    pub album: String,
    pub album_artist: String,
    pub genre: String,
    pub length_us: i64,
    pub art_url: String,
    pub url: String,
    pub track_no: i64,
}

#[derive(Debug, Clone)]
pub enum Command {
    Raise,
    Quit,
    Next,
    Previous,
    Pause,
    PlayPause,
    Stop,
    Play,
    /// Relative, in microseconds.
    Seek(i64),
    SetPosition(i64),
    SetLoop(String),
    SetShuffle(bool),
    SetVolume(f64),
    SetRate(f64),
    /// The accent color from the portal changed (ARGB), or the portal has none (None).
    Accent(Option<u32>),
}

pub type Commands = Arc<dyn Fn(Command) + Send + Sync>;

struct Root {
    cmd: Commands,
}

#[interface(name = "org.mpris.MediaPlayer2")]
impl Root {
    fn raise(&self) {
        (self.cmd)(Command::Raise)
    }
    fn quit(&self) {
        (self.cmd)(Command::Quit)
    }
    #[zbus(property)]
    fn can_quit(&self) -> bool {
        true
    }
    #[zbus(property)]
    fn can_raise(&self) -> bool {
        true
    }
    #[zbus(property)]
    fn has_track_list(&self) -> bool {
        false
    }
    #[zbus(property)]
    fn identity(&self) -> String {
        "Harmony".into()
    }
    #[zbus(property)]
    fn desktop_entry(&self) -> String {
        "harmony.rust".into() // packaging/harmony.rust.desktop
    }
    #[zbus(property)]
    fn supported_uri_schemes(&self) -> Vec<String> {
        vec!["file".into()]
    }
    #[zbus(property)]
    fn supported_mime_types(&self) -> Vec<String> {
        [
            "audio/mpeg",
            "audio/flac",
            "audio/ogg",
            "audio/opus",
            "audio/mp4",
            "audio/x-wav",
            "audio/aac",
        ]
        .iter()
        .map(|s| s.to_string())
        .collect()
    }
}

struct PlayerIface {
    cmd: Commands,
    state: Arc<Mutex<MprisState>>,
}

fn s(state: &Arc<Mutex<MprisState>>) -> MprisState {
    state.lock().unwrap().clone()
}

#[interface(name = "org.mpris.MediaPlayer2.Player")]
impl PlayerIface {
    fn next(&self) {
        (self.cmd)(Command::Next)
    }
    fn previous(&self) {
        (self.cmd)(Command::Previous)
    }
    fn pause(&self) {
        (self.cmd)(Command::Pause)
    }
    fn play_pause(&self) {
        (self.cmd)(Command::PlayPause)
    }
    fn stop(&self) {
        (self.cmd)(Command::Stop)
    }
    fn play(&self) {
        (self.cmd)(Command::Play)
    }
    fn seek(&self, offset: i64) {
        (self.cmd)(Command::Seek(offset))
    }
    fn set_position(&self, _track_id: ObjectPath<'_>, position: i64) {
        (self.cmd)(Command::SetPosition(position))
    }
    fn open_uri(&self, _uri: String) {}

    #[zbus(signal)]
    async fn seeked(emitter: &SignalEmitter<'_>, position: i64) -> zbus::Result<()>;

    #[zbus(property)]
    fn playback_status(&self) -> String {
        let st = s(&self.state);
        if !st.has_track {
            "Stopped"
        } else if st.playing {
            "Playing"
        } else {
            "Paused"
        }
        .into()
    }
    #[zbus(property)]
    fn loop_status(&self) -> String {
        s(&self.state).loop_status
    }
    #[zbus(property)]
    fn set_loop_status(&mut self, v: String) {
        (self.cmd)(Command::SetLoop(v))
    }
    #[zbus(property)]
    fn rate(&self) -> f64 {
        s(&self.state).rate
    }
    #[zbus(property)]
    fn set_rate(&mut self, v: f64) {
        (self.cmd)(Command::SetRate(v))
    }
    #[zbus(property)]
    fn shuffle(&self) -> bool {
        s(&self.state).shuffle
    }
    #[zbus(property)]
    fn set_shuffle(&mut self, v: bool) {
        (self.cmd)(Command::SetShuffle(v))
    }
    #[zbus(property)]
    fn metadata(&self) -> HashMap<String, OwnedValue> {
        metadata(&s(&self.state))
    }
    #[zbus(property)]
    fn volume(&self) -> f64 {
        s(&self.state).volume
    }
    #[zbus(property)]
    fn set_volume(&mut self, v: f64) {
        (self.cmd)(Command::SetVolume(v))
    }
    #[zbus(property(emits_changed_signal = "false"))]
    fn position(&self) -> i64 {
        s(&self.state).position_us
    }
    #[zbus(property)]
    fn minimum_rate(&self) -> f64 {
        0.5
    }
    #[zbus(property)]
    fn maximum_rate(&self) -> f64 {
        2.0
    }
    #[zbus(property)]
    fn can_go_next(&self) -> bool {
        s(&self.state).has_track
    }
    #[zbus(property)]
    fn can_go_previous(&self) -> bool {
        s(&self.state).has_track
    }
    #[zbus(property)]
    fn can_play(&self) -> bool {
        s(&self.state).has_track
    }
    #[zbus(property)]
    fn can_pause(&self) -> bool {
        s(&self.state).has_track
    }
    #[zbus(property)]
    fn can_seek(&self) -> bool {
        s(&self.state).has_track
    }
    #[zbus(property)]
    fn can_control(&self) -> bool {
        true
    }
}

fn ov(v: Value<'_>) -> OwnedValue {
    v.try_to_owned().unwrap()
}

fn metadata(st: &MprisState) -> HashMap<String, OwnedValue> {
    let mut m = HashMap::new();
    let id = if st.has_track {
        st.track_id.as_str()
    } else {
        "/org/mpris/MediaPlayer2/TrackList/NoTrack"
    };
    let path = OwnedObjectPath::try_from(id.to_string()).unwrap_or_else(|_| {
        OwnedObjectPath::try_from("/org/mpris/MediaPlayer2/TrackList/NoTrack").unwrap()
    });
    m.insert("mpris:trackid".into(), ov(Value::from(path)));
    if !st.has_track {
        return m;
    }
    m.insert("mpris:length".into(), ov(Value::from(st.length_us)));
    m.insert("xesam:title".into(), ov(Value::from(st.title.clone())));
    m.insert("xesam:artist".into(), ov(Value::from(st.artists.clone())));
    m.insert("xesam:album".into(), ov(Value::from(st.album.clone())));
    m.insert(
        "xesam:albumArtist".into(),
        ov(Value::from(vec![st.album_artist.clone()])),
    );
    m.insert(
        "xesam:genre".into(),
        ov(Value::from(vec![st.genre.clone()])),
    );
    m.insert("xesam:url".into(), ov(Value::from(st.url.clone())));
    if st.track_no > 0 {
        m.insert(
            "xesam:trackNumber".into(),
            ov(Value::from(st.track_no as i32)),
        );
    }
    if !st.art_url.is_empty() {
        m.insert("mpris:artUrl".into(), ov(Value::from(st.art_url.clone())));
    }
    m
}

const PATH: &str = "/org/mpris/MediaPlayer2";

pub struct Bus {
    conn: Connection,
    state: Arc<Mutex<MprisState>>,
    last: MprisState,
    inhibit: Option<OwnedObjectPath>,
    inhibit_flags: u32,
    inhibit_dead: bool,
}

impl Bus {
    /// Connects to the session bus, takes the MPRIS name and starts following the desktop accent.
    pub fn start(cmd: Commands) -> Option<Bus> {
        let conn = Connection::session().ok()?;
        let state: Arc<Mutex<MprisState>> = Arc::default();
        {
            let server = conn.object_server();
            server.at(PATH, Root { cmd: cmd.clone() }).ok()?;
            server
                .at(
                    PATH,
                    PlayerIface {
                        cmd: cmd.clone(),
                        state: state.clone(),
                    },
                )
                .ok()?;
        }
        let name = format!(
            "org.mpris.MediaPlayer2.harmony.instance{}",
            std::process::id()
        );
        if let Err(e) = conn.request_name(name.as_str()) {
            eprintln!("mpris: {e}");
        }
        watch_accent(conn.clone(), cmd);
        Some(Bus {
            conn,
            state,
            last: MprisState::default(),
            inhibit: None,
            inhibit_flags: 0,
            inhibit_dead: false,
        })
    }

    /// New state for MPRIS clients: PropertiesChanged for what changed (the position only through [seeked]).
    pub fn update(&mut self, st: MprisState) {
        *self.state.lock().unwrap() = st.clone();
        let old = std::mem::replace(&mut self.last, st.clone());
        let mut st_cmp = st.clone();
        st_cmp.position_us = old.position_us;
        if st_cmp == old {
            return;
        }
        let Ok(iface) = self.conn.object_server().interface::<_, PlayerIface>(PATH) else {
            return;
        };
        let ctx = iface.signal_emitter();
        let p = iface.get();
        zbus::block_on(async {
            let _ = p.playback_status_changed(ctx).await;
            let _ = p.metadata_changed(ctx).await;
            let _ = p.loop_status_changed(ctx).await;
            let _ = p.shuffle_changed(ctx).await;
            let _ = p.volume_changed(ctx).await;
            let _ = p.rate_changed(ctx).await;
            let _ = p.can_play_changed(ctx).await;
            let _ = p.can_seek_changed(ctx).await;
            let _ = p.can_go_next_changed(ctx).await;
            // Plasma keeps what it was told last: without these, Previous and Pause stay off from the empty start
            let _ = p.can_go_previous_changed(ctx).await;
            let _ = p.can_pause_changed(ctx).await;
        });
    }

    pub fn seeked(&self, position_us: i64) {
        self.state.lock().unwrap().position_us = position_us;
        if let Ok(iface) = self.conn.object_server().interface::<_, PlayerIface>(PATH) {
            let _ = zbus::block_on(PlayerIface::seeked(iface.signal_emitter(), position_us));
        }
    }

    pub fn set_position(&self, position_us: i64) {
        self.state.lock().unwrap().position_us = position_us;
    }

    /// While music plays: no suspend, and with the window focused no screen lock or blanking either.
    pub fn inhibit(&mut self, playing: bool, focused: bool) {
        let want: u32 = if playing {
            4 | if focused { 8 } else { 0 }
        } else {
            0
        };
        if self.inhibit_dead || want == self.inhibit_flags {
            return;
        }
        let old = self.inhibit.take();
        self.inhibit_flags = 0;
        if want != 0 {
            let mut opts: HashMap<&str, Value> = HashMap::new();
            opts.insert("reason", Value::from("Playing music"));
            let r = self.conn.call_method(
                Some("org.freedesktop.portal.Desktop"),
                "/org/freedesktop/portal/desktop",
                Some("org.freedesktop.portal.Inhibit"),
                "Inhibit",
                &("", want, opts),
            );
            match r.and_then(|m| m.body().deserialize::<OwnedObjectPath>()) {
                Ok(h) => {
                    self.inhibit = Some(h);
                    self.inhibit_flags = want;
                }
                Err(e) => {
                    eprintln!("inhibit: portal unavailable ({e})");
                    self.inhibit_dead = true;
                }
            }
        }
        if let Some(h) = old {
            let _ = self.conn.call_method(
                Some("org.freedesktop.portal.Desktop"),
                h.as_str(),
                Some("org.freedesktop.portal.Request"),
                "Close",
                &(),
            );
        }
    }
}

/// Portal value: variant(s) around a struct of three doubles in 0..1; out of range means no accent is set.
fn parse_accent(v: &Value<'_>) -> Option<u32> {
    let mut x = v;
    while let Value::Value(inner) = x {
        x = inner;
    }
    let Value::Structure(st) = x else { return None };
    let f: Vec<f64> = st
        .fields()
        .iter()
        .filter_map(|f| f64::try_from(f).ok())
        .collect();
    if f.len() != 3 || f.iter().any(|d| !(0.0..=1.0).contains(d)) {
        return None;
    }
    let b = |d: f64| ((d * 255.0).round() as u32).min(255);
    Some(0xFF00_0000 | b(f[0]) << 16 | b(f[1]) << 8 | b(f[2]))
}

/// Reads the accent once, then follows the portal's SettingChanged signal, on a thread of its own.
fn watch_accent(conn: Connection, cmd: Commands) {
    std::thread::spawn(move || {
        let read = conn.call_method(
            Some("org.freedesktop.portal.Desktop"),
            "/org/freedesktop/portal/desktop",
            Some("org.freedesktop.portal.Settings"),
            "Read",
            &("org.freedesktop.appearance", "accent-color"),
        );
        let first = read.ok().and_then(|m| {
            m.body()
                .deserialize::<OwnedValue>()
                .ok()
                .and_then(|v| parse_accent(&v))
        });
        cmd(Command::Accent(
            first.or_else(super::palette::kdeglobals_accent),
        ));
        let Ok(proxy) = zbus::blocking::Proxy::new(
            &conn,
            "org.freedesktop.portal.Desktop",
            "/org/freedesktop/portal/desktop",
            "org.freedesktop.portal.Settings",
        ) else {
            return;
        };
        let Ok(signals) = proxy.receive_signal("SettingChanged") else {
            return;
        };
        for m in signals {
            if let Ok((ns, key, v)) = m.body().deserialize::<(String, String, OwnedValue)>() {
                if ns == "org.freedesktop.appearance" && key == "accent-color" {
                    cmd(Command::Accent(parse_accent(&v)));
                }
            }
        }
    });
}

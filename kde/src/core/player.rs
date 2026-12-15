// The audio engine over libmpv (a port of lib/core/player.dart): two players for crossfade, the queue, ReplayGain,
// boost, speed and an independent pitch. Lives on the UI thread; mpv's events come in through [Player::on_event].
use super::mpv::{Event, Mpv, Sink};
use super::queue::{Queue, Repeat};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ReplayGain {
    Off,
    Track,
    Album,
}

/// What the player wants the app to do after an event.
#[derive(Debug, PartialEq)]
pub enum Effect {
    /// A track was loaded (its library index): Last.fm "now playing", the cover colors, the lyrics.
    TrackStarted(usize),
    /// The local play count rises (75% of the track heard).
    CountPlay(usize),
    /// Half the track (at most 4 min) has played: the Last.fm scrobble point; with when it started (epoch ms).
    Scrobble(usize, i64),
}

/// The second of a track of [dur] seconds at which it counts as a listen: half of it, at most 4 minutes.
fn listen_point(dur: f64) -> f64 {
    if dur >= 1.0 {
        (dur / 2.0).floor().clamp(0.0, 240.0)
    } else {
        240.0
    }
}

pub struct Player {
    players: [Arc<Mpv>; 2],
    cur: usize,
    pub q: Queue,
    pub position: f64,
    pub duration: f64,
    paused: bool,
    loaded: bool,
    pub error: Option<String>,
    pub volume: f64,
    pub muted: bool,
    pub speed: f64,
    pub pitch: f64,
    pub crossfade_enabled: bool,
    pub crossfade_seconds: i64,
    pub boost: i64,
    pub replay_gain: ReplayGain,
    pub preamp: f64,
    pub exclusive: bool,
    pub sample_rate: Option<i64>,
    pub channels: Option<String>,
    /// The fade on its way: its cancel flag and when it ends.
    fading: Option<(Arc<AtomicBool>, std::time::Instant)>,
    counted_for: Option<usize>,
    /// Seconds of the current track actually played (seeks and loads not counted), for the play count.
    listened: f64,
    scrobbled_for: Option<usize>,
    started_at: i64,
    /// Track lengths by library index, for the play-count and crossfade points before mpv knows the length.
    length_of: Box<dyn Fn(usize) -> f64>,
    path_of: Box<dyn Fn(usize) -> String>,
}

impl Player {
    /// [sink] gets (player number, event) from mpv's threads.
    pub fn new(
        sink: Arc<dyn Fn(usize, Event) + Send + Sync>,
        path_of: Box<dyn Fn(usize) -> String>,
        length_of: Box<dyn Fn(usize) -> f64>,
    ) -> Option<Player> {
        let mk = |n: usize| -> Option<Arc<Mpv>> {
            let s = sink.clone();
            let one: Sink = Arc::new(move |e| s(n, e));
            Mpv::new(one).map(Arc::new)
        };
        Some(Player {
            players: [mk(0)?, mk(1)?],
            cur: 0,
            q: Queue::default(),
            position: 0.0,
            duration: 0.0,
            paused: true,
            loaded: false,
            error: None,
            volume: 0.8,
            muted: false,
            speed: 1.0,
            pitch: 1.0,
            crossfade_enabled: false,
            crossfade_seconds: 6,
            boost: 100,
            replay_gain: ReplayGain::Off,
            preamp: 0.0,
            exclusive: false,
            sample_rate: None,
            channels: None,
            fading: None,
            counted_for: None,
            listened: 0.0,
            scrobbled_for: None,
            started_at: 0,
            length_of,
            path_of,
        })
    }

    fn active(&self) -> &Arc<Mpv> {
        &self.players[self.cur]
    }

    pub fn playing(&self) -> bool {
        self.loaded && !self.paused
    }

    pub fn current(&self) -> Option<usize> {
        self.q.current()
    }

    pub fn crossfade(&self) -> i64 {
        if self.crossfade_enabled {
            self.crossfade_seconds
        } else {
            0
        }
    }

    /// Seconds at which the active player always reports the position (the lyric lines).
    pub fn set_watch(&self, times: Vec<f64>) {
        for p in &self.players {
            *p.watch.lock().unwrap() = times.clone();
        }
    }

    // ── queue / transport ──
    pub fn play_list(&mut self, list: &[usize], start: usize) -> Vec<Effect> {
        if list.is_empty() {
            return vec![];
        }
        self.q.set_queue(list, start.min(list.len() - 1));
        self.load(true, 0.0)
    }

    /// "Play": shuffle off, the list in the order shown, from the top.
    pub fn play_all(&mut self, list: &[usize]) -> Vec<Effect> {
        self.q.set_shuffle(false);
        self.play_list(list, 0)
    }

    /// "Shuffle": shuffle on, starting on a random track.
    pub fn play_shuffled(&mut self, list: &[usize]) -> Vec<Effect> {
        if list.is_empty() {
            return vec![];
        }
        self.q.set_shuffle(true);
        let start = rand::random_range(0..list.len());
        self.play_list(list, start)
    }

    pub fn play_index(&mut self, i: usize) -> Vec<Effect> {
        if i >= self.q.items.len() {
            return vec![];
        }
        self.q.pos = i as i64;
        self.load(true, 0.0)
    }

    pub fn enqueue(&mut self, l: &[usize]) -> Vec<Effect> {
        let was = self.q.current();
        self.q.enqueue(l);
        if was.is_none() {
            self.load(false, 0.0)
        } else {
            vec![]
        }
    }

    pub fn play_next(&mut self, l: &[usize]) -> Vec<Effect> {
        let was = self.q.current();
        self.q.play_next(l);
        if was.is_none() {
            self.load(false, 0.0)
        } else {
            vec![]
        }
    }

    pub fn remove_at(&mut self, i: usize) -> Vec<Effect> {
        if self.q.remove_at(i) {
            if self.q.current().is_none() {
                self.stop();
            } else {
                let play = self.playing();
                return self.load(play, 0.0);
            }
        }
        vec![]
    }

    pub fn stop(&mut self) {
        self.cancel_fade();
        for p in &self.players {
            p.stop();
        }
        self.q.items.clear();
        self.q.pos = -1;
        self.q.clear_keep_current();
        self.loaded = false;
        self.position = 0.0;
        self.duration = 0.0;
    }

    pub fn toggle(&mut self) {
        if self.q.current().is_none() {
            return;
        }
        let pause = !self.paused;
        self.active().set_flag("pause", pause);
        self.paused = pause;
    }

    pub fn set_paused(&mut self, pause: bool) {
        if self.q.current().is_some() {
            self.active().set_flag("pause", pause);
            self.paused = pause;
        }
    }

    /// Clamped to the track: a position before the start would be read as "from the end" by mpv.
    pub fn seek(&mut self, secs: f64) {
        let total = self.duration;
        let d = if total > 0.0 {
            secs.clamp(0.0, total)
        } else {
            secs.max(0.0)
        };
        self.active().seek(d);
        self.position = d;
    }

    pub fn next(&mut self) -> Vec<Effect> {
        match self.q.next_index(false) {
            None => {
                self.seek(self.duration);
                vec![]
            }
            Some(i) => {
                self.q.pos = i;
                self.load(true, 0.0)
            }
        }
    }

    pub fn prev(&mut self) -> Vec<Effect> {
        if self.position > 3.0 || (self.q.pos <= 0 && self.q.repeat != Repeat::All) {
            self.seek(0.0);
            return vec![];
        }
        self.q.pos = self.q.prev_index();
        self.load(true, 0.0)
    }

    // ── settings ──
    pub fn set_volume(&mut self, v: f64) {
        self.volume = v.clamp(0.0, 1.0);
        if self.volume > 0.0 {
            self.muted = false;
        }
        self.apply_volume();
    }

    pub fn toggle_mute(&mut self) {
        self.muted = !self.muted;
        self.apply_volume();
    }

    pub fn set_speed(&mut self, v: f64) {
        self.speed = v.clamp(0.5, 2.0);
        for p in self.players.clone() {
            self.rate_pitch(&p);
        }
    }

    pub fn set_pitch(&mut self, v: f64) {
        self.pitch = v.clamp(0.5, 2.0);
        for p in self.players.clone() {
            self.rate_pitch(&p);
        }
    }

    pub fn set_boost(&mut self, b: i64) {
        self.boost = b.clamp(100, 300);
        self.apply_volume();
    }

    pub fn set_replay_gain(&mut self, m: ReplayGain) {
        self.replay_gain = m;
        self.apply_audio_props();
    }

    pub fn set_preamp(&mut self, db: f64) {
        self.preamp = db.clamp(-15.0, 15.0);
        self.apply_audio_props();
    }

    pub fn set_exclusive(&mut self, on: bool) {
        self.exclusive = on;
        self.apply_audio_props();
    }

    /// Pitch apart from speed, as media_kit does it: mpv's speed carries the pitch, and scaletempo puts the tempo back.
    fn rate_pitch(&self, p: &Mpv) {
        let _ = p.set("audio-pitch-correction", "no");
        p.set_f64("speed", self.pitch);
        let _ = p.set(
            "af",
            &format!("scaletempo:scale={:.8}", self.speed / self.pitch),
        );
    }

    fn apply_audio_props(&self) {
        for p in &self.players {
            self.audio_props(p);
        }
    }

    fn audio_props(&self, p: &Mpv) {
        let rg = match self.replay_gain {
            ReplayGain::Off => "no",
            ReplayGain::Track => "track",
            ReplayGain::Album => "album",
        };
        for (k, v) in [
            ("replaygain", rg.to_string()),
            ("replaygain-preamp", format!("{:.2}", self.preamp)),
            (
                "audio-exclusive",
                if self.exclusive { "yes" } else { "no" }.to_string(),
            ),
        ] {
            if let Err(e) = p.set(k, &v) {
                eprintln!("mpv {e} (not applied)");
            }
        }
    }

    /// Effective mpv volume: a perceptual (squared) curve, then the boost.
    fn perceptual(&self) -> f64 {
        if self.muted {
            0.0
        } else {
            self.volume * self.volume * self.boost as f64
        }
    }

    fn apply_volume(&self) {
        if self.fading.is_none() {
            self.active().set_volume(self.perceptual());
        }
    }

    /// Live decoder / output facts for the Audio info window.
    pub fn audio_details(&self) -> Vec<(String, String)> {
        [
            "audio-codec-name",
            "audio-codec",
            "current-demuxer",
            "audio-params/samplerate",
            "audio-params/format",
            "audio-params/hr-channels",
            "audio-out-params/samplerate",
            "audio-out-params/format",
            "audio-out-params/hr-channels",
            "current-ao",
            "audio-device",
        ]
        .iter()
        .map(|k| (k.to_string(), self.active().get(k)))
        .collect()
    }

    // ── internals ──
    fn load(&mut self, autoplay: bool, start: f64) -> Vec<Effect> {
        let Some(t) = self.q.current() else {
            return vec![];
        };
        self.cancel_fade();
        self.players[1 - self.cur].stop();
        self.error = None;
        self.counted_for = None;
        self.listened = 0.0;
        self.position = start;
        self.duration = (self.length_of)(t);
        self.sample_rate = None;
        self.channels = None;
        let p = self.active().clone();
        p.set_volume(self.perceptual());
        self.rate_pitch(&p);
        self.audio_props(&p);
        if let Err(e) = p.open(&(self.path_of)(t), autoplay, start) {
            self.error = Some(e);
        }
        self.paused = !autoplay;
        self.loaded = true;
        let fx = self.mark_start(t);
        // restored past the listen point: that play was submitted before the app closed, not again now
        if start > 0.0 && start >= listen_point((self.length_of)(t)) {
            self.scrobbled_for = Some(t);
        }
        fx
    }

    fn mark_start(&mut self, t: usize) -> Vec<Effect> {
        self.started_at = super::model::now_ms();
        self.scrobbled_for = None;
        vec![Effect::TrackStarted(t)]
    }

    fn advance(&mut self) -> Vec<Effect> {
        let Some(i) = self.q.next_index(true) else {
            self.active().seek(0.0);
            self.active().set_flag("pause", true);
            self.paused = true;
            self.position = 0.0;
            return vec![];
        };
        if i == 0
            && self.q.shuffle
            && self.q.repeat == Repeat::All
            && self.q.pos == self.q.items.len() as i64 - 1
        {
            self.q.set_shuffle(false);
            self.q.set_shuffle(true); // a new order for the next lap
            self.q.pos = 0;
        } else {
            self.q.pos = i;
        }
        self.load(true, 0.0)
    }

    /// An event from player [n]. Events of the player that is not the active one are mostly ignored.
    pub fn on_event(&mut self, n: usize, e: Event) -> Vec<Effect> {
        if n != self.cur {
            return vec![];
        }
        match e {
            Event::Position { secs, jumped } => self.on_position(secs, jumped),
            Event::Duration(d) => {
                if d > 0.0 {
                    self.duration = d;
                }
                vec![]
            }
            Event::Paused(p) => {
                self.paused = p;
                vec![]
            }
            Event::Ended => {
                if self.fading.is_some() {
                    vec![]
                } else {
                    self.advance()
                }
            }
            Event::Error(m) => {
                self.error = Some(m);
                vec![]
            }
            Event::SampleRate(r) => {
                self.sample_rate = Some(r);
                vec![]
            }
            Event::Channels(c) => {
                self.channels = Some(c);
                vec![]
            }
        }
    }

    fn on_position(&mut self, secs: f64, jumped: bool) -> Vec<Effect> {
        if !jumped && !self.paused && secs > self.position {
            self.listened += secs - self.position;
        }
        self.position = secs;
        if self
            .fading
            .as_ref()
            .is_some_and(|(_, end)| std::time::Instant::now() >= *end)
        {
            self.fading = None; // the fade has had its time: the volume is the player's own again
            self.apply_volume();
        }
        let mut out = vec![];
        let Some(t) = self.q.current() else {
            return out;
        };
        let dur = self.duration;
        let need = listen_point(dur);
        if self.scrobbled_for != Some(t) && (self.length_of)(t) > 30.0 && secs.floor() >= need {
            self.scrobbled_for = Some(t);
            out.push(Effect::Scrobble(t, self.started_at));
        }
        // a play counts once three quarters of the track have been heard
        if self.counted_for != Some(t) && dur >= 1.0 && self.listened >= dur * 0.75 {
            self.counted_for = Some(t);
            out.push(Effect::CountPlay(t));
        }
        let cf = self.crossfade() as f64;
        if cf > 0.0
            && self.fading.is_none()
            && self.playing()
            && dur > cf * 2.0 + 1.0
            && dur - secs <= cf
            && self.q.repeat != Repeat::One
        {
            if let Some(i) = self.q.next_index(true) {
                if i != self.q.pos {
                    out.extend(self.crossfade_to(i as usize));
                }
            }
        }
        out
    }

    fn crossfade_to(&mut self, i: usize) -> Vec<Effect> {
        let from = self.active().clone();
        self.cur = 1 - self.cur;
        let to = self.active().clone();
        self.q.pos = i as i64;
        let t = self.q.items[i];
        self.counted_for = None;
        self.listened = 0.0;
        to.set_volume(0.0);
        self.rate_pitch(&to);
        self.audio_props(&to);
        let _ = to.open(&(self.path_of)(t), true, 0.0);
        self.duration = (self.length_of)(t);
        self.position = 0.0;
        self.paused = false;
        let target = self.perceptual();
        let steps = (self.crossfade() * 20).max(1); // 50 ms steps
        let cancel = Arc::new(AtomicBool::new(false));
        self.fading = Some((
            cancel.clone(),
            std::time::Instant::now() + std::time::Duration::from_millis(steps as u64 * 50 + 100),
        ));
        std::thread::spawn(move || {
            for n in 1..=steps {
                std::thread::sleep(std::time::Duration::from_millis(50));
                if cancel.load(Ordering::Relaxed) {
                    return;
                }
                let f = n as f64 / steps as f64;
                to.set_volume(target * f);
                from.set_volume(target * (1.0 - f));
            }
            from.stop();
        });
        self.mark_start(t)
    }

    fn cancel_fade(&mut self) {
        if let Some((c, _)) = self.fading.take() {
            c.store(true, Ordering::Relaxed);
            self.players[1 - self.cur].stop();
        }
    }

    // ── persistence ──
    pub fn snapshot(&self, path_of: &dyn Fn(usize) -> String) -> Value {
        json!({
            "paths": self.q.items.iter().map(|&i| path_of(i)).collect::<Vec<_>>(),
            "pos": self.q.pos,
            "position": (self.position * 1000.0).round() as i64,
            "shuffle": self.q.shuffle,
            "repeat": self.q.repeat.index(),
            "volume": self.volume,
            "speed": self.speed,
            "pitch": self.pitch,
            "crossfade": self.crossfade(),
            "crossfadeEnabled": self.crossfade_enabled,
            "crossfadeSeconds": self.crossfade_seconds,
            "boost": self.boost,
            "replayGain": self.replay_gain as i64,
            "preamp": self.preamp,
            "exclusive": self.exclusive,
        })
    }

    /// The queue as it was left; [index_of] finds a saved path in the library.
    pub fn restore(&mut self, s: &Value, index_of: &dyn Fn(&str) -> Option<usize>) -> Vec<Effect> {
        let f = |k: &str| s.get(k).and_then(Value::as_f64);
        self.volume = f("volume").unwrap_or(self.volume);
        self.speed = f("speed").unwrap_or(1.0);
        self.pitch = f("pitch").unwrap_or(1.0);
        let old_cf = f("crossfade").unwrap_or(0.0) as i64; // older saves stored only seconds (0 = off)
        self.crossfade_enabled = s
            .get("crossfadeEnabled")
            .and_then(Value::as_bool)
            .unwrap_or(old_cf > 0);
        self.crossfade_seconds = (f("crossfadeSeconds")
            .map(|x| x as i64)
            .unwrap_or(if old_cf > 0 { old_cf } else { 6 }))
        .clamp(2, 30);
        self.boost = (f("boost").unwrap_or(100.0) as i64).clamp(100, 300);
        self.replay_gain = match f("replayGain").unwrap_or(0.0) as i64 {
            1 => ReplayGain::Track,
            2 => ReplayGain::Album,
            _ => ReplayGain::Off,
        };
        self.preamp = f("preamp").unwrap_or(0.0).clamp(-15.0, 15.0);
        self.exclusive = s.get("exclusive").and_then(Value::as_bool).unwrap_or(false);
        self.q.repeat = Repeat::from_index(f("repeat").unwrap_or(0.0) as i64);
        let tracks: Vec<usize> = s
            .get("paths")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|p| p.as_str().and_then(index_of))
                    .collect()
            })
            .unwrap_or_default();
        if tracks.is_empty() {
            return vec![];
        }
        self.q.items = tracks;
        self.q.pos = (f("pos").unwrap_or(0.0) as i64).clamp(0, self.q.items.len() as i64 - 1);
        self.q.shuffle = s.get("shuffle").and_then(Value::as_bool).unwrap_or(false);
        // Where the track was left; in its last 5 seconds, the next track (or this one from the start) instead.
        let mut at = f("position").unwrap_or(0.0).max(0.0) / 1000.0;
        let length = (self.length_of)(self.q.current().unwrap());
        if length > 0.0 && at >= length - 5.0 {
            if let Some(n) = self.q.next_index(false) {
                self.q.pos = n;
            }
            at = 0.0;
        }
        self.load(false, at)
    }
}

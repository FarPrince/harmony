import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'backend.dart';

import 'library.dart';
import 'models.dart';
import 'queue.dart';

enum ReplayGainMode { off, track, album }

/// Audio engine over libmpv (via media_kit). Two players give crossfade; pitch is independent of speed.
class PlayerController extends ChangeNotifier {
  PlayerController(this.lib, {AudioBackend Function()? factory, Random? random})
    : _rng = random ?? Random(),
      _players = [
        (factory ?? MpvBackend.new)(),
        (factory ?? MpvBackend.new)(),
      ] {
    for (final pl in _players) {
      pl.position.listen((d) => _onPosition(pl, d));
      pl.duration.listen((d) {
        if (pl == _active) {
          duration.value = d;
        }
      });
      pl.playing.listen((v) {
        if (pl == _active) {
          playing = v;
          notifyListeners();
        }
      });
      pl.completed.listen((done) {
        if (done && pl == _active && !_fading) _advance(auto: true);
      });
      pl.audioInfo.listen((i) {
        if (pl == _active) audioInfo.value = i;
      });
      pl.error.listen((e) {
        if (pl == _active) {
          error = e;
          notifyListeners();
        }
      });
    }
  }

  final Library lib;
  final Random _rng;
  final List<AudioBackend> _players;
  int _cur = 0;
  AudioBackend get _active => _players[_cur];

  final q = QueueModel();
  final position = ValueNotifier<Duration>(Duration.zero);
  final duration = ValueNotifier<Duration>(Duration.zero);

  bool playing = false;
  String? error;
  double volume = 0.8; // 0..1
  bool muted = false;
  double speed = 1.0;
  double pitch = 1.0;
  bool crossfadeEnabled = false;
  int crossfadeSeconds = 6; // 2..30
  int get crossfade => crossfadeEnabled ? crossfadeSeconds : 0;
  int boost = 100; // volume boost in percent (100 = none), up to 300
  ReplayGainMode replayGain = ReplayGainMode.off;
  double preamp = 0; // dB, applied with ReplayGain
  bool exclusive = false; // exclusive audio device access
  final audioInfo = ValueNotifier<AudioInfo?>(null);
  bool _fading = false;
  bool get fading => _fading;

  /// Last.fm hooks: a track started / reached its scrobble point (half length or 4 min).
  void Function(Track)? onTrackStart;
  void Function(Track, int startedAtEpoch)? onScrobblePoint;
  int _startedAt = 0;
  String? _scrobbledFor;

  /// Emits when the user explicitly starts playback (list click, Play button) — not on auto-advance.
  final _userStarted = StreamController<void>.broadcast();
  Stream<void> get userStarted => _userStarted.stream;

  /// Emits when a seek is requested (MPRIS `Seeked` signal).
  final _seeked = StreamController<Duration>.broadcast();
  Stream<Duration> get seeked => _seeked.stream;
  Timer? _fadeTimer;
  String? _countedFor;

  /// Time of the current track actually played (seeks and loads not counted), for the play count.
  Duration _listened = Duration.zero;

  Track? get current => q.current;

  /// Live decoder/output facts from the audio engine for the Audio info window.
  Future<Map<String, String>> audioDetails() => _active.getProperties(const [
    'audio-codec-name',
    'audio-codec',
    'current-demuxer',
    'audio-params/samplerate',
    'audio-params/format',
    'audio-params/hr-channels',
    'audio-out-params/samplerate',
    'audio-out-params/format',
    'audio-out-params/hr-channels',
    'current-ao',
    'audio-device',
  ]);

  // ── queue / transport ──
  Future<void> playList(List<Track> list, int start) async {
    if (list.isEmpty) return;
    q.setQueue(list, start);
    _userStarted.add(null);
    await _load(autoplay: true);
  }

  /// "Play": turns shuffle off and plays the list in the order it is shown, from the top.
  Future<void> playAll(List<Track> list) async {
    if (list.isEmpty) return;
    q.setShuffle(false);
    await playList(list, 0);
  }

  /// "Shuffle": turns shuffle on and starts on a random track.
  Future<void> playShuffled(List<Track> list) async {
    if (list.isEmpty) return;
    q.setShuffle(true);
    await playList(list, _rng.nextInt(list.length));
  }

  Future<void> playIndex(int i) async {
    if (i < 0 || i >= q.items.length) return;
    q.pos = i;
    _userStarted.add(null);
    await _load(autoplay: true);
  }

  void enqueue(List<Track> l) {
    final was = q.current;
    q.enqueue(l);
    if (was == null) _load(autoplay: false);
    notifyListeners();
  }

  void playNext(List<Track> l) {
    final was = q.current;
    q.playNext(l);
    if (was == null) _load(autoplay: false);
    notifyListeners();
  }

  void removeAt(int i) {
    final wasCurrent = q.removeAt(i);
    if (wasCurrent) {
      q.current == null ? stop() : _load(autoplay: playing);
    }
    notifyListeners();
  }

  void move(int from, int to) {
    q.move(from, to);
    notifyListeners();
  }

  void clearQueue() {
    q.clearKeepCurrent();
    notifyListeners();
  }

  Future<void> stop() async {
    _cancelFade();
    for (final p in _players) {
      await p.stop();
    }
    q.items = [];
    q.pos = -1;
    playing = false;
    position.value = duration.value = Duration.zero;
    notifyListeners();
  }

  Future<void> toggle() async {
    if (q.current == null) return;
    await _active.playOrPause();
  }

  Future<void> play() => _active.play();
  Future<void> pause() async {
    await _active.pause();
  }

  Future<void> seek(Duration d) async {
    // A position before the start would be read as "from the end" by mpv (Left near the start jumped to the end of the track).
    final total = duration.value;
    if (d < Duration.zero) {
      d = Duration.zero;
    } else if (total > Duration.zero && d > total) {
      d = total;
    }
    await _active.seek(d);
    _seeked.add(d);
  }

  Future<void> next() async {
    final i = q.nextIndex(auto: false);
    if (i == null) {
      await seek(duration.value);
      return;
    }
    q.pos = i;
    await _load(autoplay: true);
  }

  Future<void> prev() async {
    if (position.value.inSeconds > 3 ||
        (q.pos <= 0 && q.repeat != RepeatSetting.all)) {
      await seek(Duration.zero);
      return;
    }
    q.pos = q.prevIndex();
    await _load(autoplay: true);
  }

  void setShuffle(bool on) {
    q.setShuffle(on);
    notifyListeners();
  }

  void cycleRepeat() {
    q.cycleRepeat();
    notifyListeners();
  }

  // ── settings ──
  void setVolume(double v) {
    volume = v.clamp(0, 1);
    if (volume > 0) muted = false;
    _applyVolume();
    notifyListeners();
  }

  void toggleMute() {
    muted = !muted;
    _applyVolume();
    notifyListeners();
  }

  void setSpeed(double v) {
    speed = v.clamp(0.5, 2);
    for (final p in _players) {
      p.setRate(speed).catchError((Object e) => debugPrint('setRate: $e'));
    }
    notifyListeners();
  }

  void setPitch(double v) {
    pitch = v.clamp(0.5, 2);
    for (final p in _players) {
      p.setPitch(pitch).catchError((Object e) => debugPrint('setPitch: $e'));
    }
    notifyListeners();
  }

  /// 0 turns crossfade off; otherwise 2..30 seconds.
  void setCrossfade(int s) {
    crossfadeEnabled = s > 0;
    if (s > 0) crossfadeSeconds = s.clamp(2, 30);
    notifyListeners();
  }

  void setCrossfadeEnabled(bool on) {
    crossfadeEnabled = on;
    notifyListeners();
  }

  void setCrossfadeSeconds(int s) {
    crossfadeSeconds = s.clamp(2, 30);
    notifyListeners();
  }

  void setBoost(int percent) {
    boost = percent.clamp(100, 300);
    _applyVolume();
    notifyListeners();
  }

  void setReplayGain(ReplayGainMode m) {
    replayGain = m;
    _applyAudioProps();
    notifyListeners();
  }

  void setPreamp(double db) {
    preamp = db.clamp(-15, 15);
    _applyAudioProps();
    notifyListeners();
  }

  void setExclusive(bool on) {
    exclusive = on;
    _applyAudioProps();
    notifyListeners();
  }

  void _applyAudioProps() {
    for (final p in _players) {
      _setAudioProps(p);
    }
  }

  /// mpv options: ReplayGain mode + pre-amp, exclusive audio. Failures are logged, never fatal.
  Future<void> _setAudioProps(AudioBackend b) async {
    final props = {
      'replaygain': switch (replayGain) {
        ReplayGainMode.off => 'no',
        ReplayGainMode.track => 'track',
        ReplayGainMode.album => 'album',
      },
      'replaygain-preamp': preamp.toStringAsFixed(2),
      'audio-exclusive': exclusive ? 'yes' : 'no',
    };
    for (final e in props.entries) {
      try {
        await b.setProperty(e.key, e.value);
      } catch (err) {
        debugPrint('mpv ${e.key} not applied: $err');
      }
    }
  }

  /// Effective mpv volume: perceptual (squared) curve, then the boost percentage.
  double _perceptual() => muted ? 0 : volume * volume * 100 * boost / 100;
  void _applyVolume() {
    if (!_fading) _active.setVolume(_perceptual());
  }

  // ── internals ──
  Future<void> _load({
    required bool autoplay,
    Duration start = Duration.zero,
  }) async {
    final t = q.current;
    if (t == null) return;
    _cancelFade();
    await _players[1 - _cur].stop();
    error = null;
    _countedFor = null;
    _listened = Duration.zero;
    _markStart(t);
    position.value = start;
    duration.value = Duration(milliseconds: (t.duration * 1000).round());
    final p = _active;
    await p.setVolume(_perceptual());
    await _configure(p);
    await p.open(t.path, play: autoplay, start: start);
    notifyListeners();
  }

  Future<void> _advance({required bool auto}) async {
    final i = q.nextIndex(auto: auto);
    if (i == null) {
      await _active.seek(Duration.zero);
      await _active.pause();
      return;
    }
    if (i == 0 &&
        q.shuffle &&
        q.repeat == RepeatSetting.all &&
        q.pos == q.items.length - 1) {
      q.setShuffle(false);
      q.setShuffle(true); // reshuffle for the next lap
      q.pos = 0;
    } else {
      q.pos = i;
    }
    await _load(autoplay: true);
  }

  /// Speed/pitch are nice-to-have: if the backend rejects them, playback must still start.
  Future<void> _configure(AudioBackend b) async {
    try {
      await b.setRate(speed);
      await b.setPitch(pitch);
    } catch (e) {
      debugPrint('rate/pitch not applied: $e');
    }
    await _setAudioProps(b);
  }

  void _markStart(Track t) {
    _startedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _scrobbledFor = null;
    onTrackStart?.call(t);
  }

  void _onPosition(AudioBackend pl, Duration d) {
    if (pl != _active) return;
    final step = d - position.value;
    // a step of more than 1.5 s is a seek, not listening
    if (playing &&
        step > Duration.zero &&
        step <= const Duration(milliseconds: 1500)) {
      _listened += step;
    }
    position.value = d;
    final t = q.current;
    if (t == null) return;
    final dur = duration.value;
    final need = dur.inSeconds > 0 ? (dur.inSeconds / 2).clamp(0, 240) : 240;
    if (_scrobbledFor != t.path && t.duration > 30 && d.inSeconds >= need) {
      _scrobbledFor = t.path;
      onScrobblePoint?.call(t, _startedAt);
    }
    // a play counts once three quarters of the track have been heard
    if (_countedFor != t.path &&
        dur.inSeconds > 0 &&
        _listened.inMilliseconds >= dur.inMilliseconds * 0.75) {
      _countedFor = t.path;
      lib.countPlay(t);
    }
    if (crossfade > 0 &&
        !_fading &&
        playing &&
        dur.inSeconds > crossfade * 2 + 1 &&
        (dur - d).inMilliseconds <= crossfade * 1000 &&
        q.repeat != RepeatSetting.one) {
      final i = q.nextIndex(auto: true);
      if (i != null && i != q.pos) _crossfadeTo(i);
    }
  }

  Future<void> _crossfadeTo(int i) async {
    _fading = true;
    final from = _active;
    final to = _players[1 - _cur];
    final t = q.items[i];
    _cur = 1 - _cur;
    q.pos = i;
    _countedFor = null;
    _listened = Duration.zero;
    _markStart(t);
    await to.setVolume(0);
    await _configure(to);
    await to.open(t.path, play: true);
    duration.value = Duration(milliseconds: (t.duration * 1000).round());
    position.value = Duration.zero;
    notifyListeners();
    final target = _perceptual();
    final steps = crossfade * 20; // 50 ms steps
    var n = 0;
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 50), (tm) {
      n++;
      final f = (n / steps).clamp(0.0, 1.0);
      to.setVolume(target * f);
      from.setVolume(target * (1 - f));
      if (f >= 1) {
        tm.cancel();
        from.stop();
        _fading = false;
      }
    });
  }

  void _cancelFade() {
    _fadeTimer?.cancel();
    if (_fading) {
      _players[1 - _cur].stop();
      _fading = false;
    }
  }

  // ── persistence ──
  Map<String, dynamic> snapshot() => {
    'paths': [for (final t in q.items) t.path],
    'pos': q.pos,
    'position': position.value.inMilliseconds,
    'shuffle': q.shuffle,
    'repeat': q.repeat.index,
    'volume': volume,
    'speed': speed,
    'pitch': pitch,
    'crossfade': crossfade,
    'crossfadeEnabled': crossfadeEnabled,
    'crossfadeSeconds': crossfadeSeconds,
    'boost': boost,
    'replayGain': replayGain.index,
    'preamp': preamp,
    'exclusive': exclusive,
  };

  Future<void> restore(Map<String, dynamic>? s) async {
    if (s == null) return;
    volume = (s['volume'] as num?)?.toDouble() ?? volume;
    speed = (s['speed'] as num?)?.toDouble() ?? 1;
    pitch = (s['pitch'] as num?)?.toDouble() ?? 1;
    final oldCf =
        (s['crossfade'] as num?)?.toInt() ??
        0; // older saves stored only seconds (0 = off)
    crossfadeEnabled = s['crossfadeEnabled'] as bool? ?? oldCf > 0;
    crossfadeSeconds =
        ((s['crossfadeSeconds'] as num?)?.toInt() ?? (oldCf > 0 ? oldCf : 6))
            .clamp(2, 30);
    boost = ((s['boost'] as num?)?.toInt() ?? 100).clamp(100, 300);
    replayGain = ReplayGainMode
        .values[((s['replayGain'] as num?)?.toInt() ?? 0).clamp(0, 2)];
    preamp = ((s['preamp'] as num?)?.toDouble() ?? 0).clamp(-15, 15).toDouble();
    exclusive = s['exclusive'] == true;
    q.repeat =
        RepeatSetting.values[(s['repeat'] as num?)?.toInt().clamp(0, 2) ?? 0];
    final tracks = [
      for (final p in (s['paths'] as List? ?? const []))
        if (lib.byPath[p] != null) lib.byPath[p]!,
    ];
    if (tracks.isNotEmpty) {
      q.items = tracks;
      q.pos = ((s['pos'] as num?)?.toInt() ?? 0).clamp(0, tracks.length - 1);
      q.shuffle = s['shuffle'] == true; // order is already the saved play order
      // Start where the track was left. If that was its last 5 seconds, start the next track in the queue instead, or
      // this one from the beginning when nothing follows it.
      var at = Duration(milliseconds: (s['position'] as num?)?.toInt() ?? 0);
      final length = q.current!.duration;
      if (at.isNegative) {
        at = Duration.zero;
      } else if (length > 0 && at.inMilliseconds >= (length - 5) * 1000) {
        final next = q.nextIndex(auto: false);
        if (next != null) q.pos = next;
        at = Duration.zero;
      }
      // shown before mpv has the file (the first frame does not wait for it)
      position.value = at;
      duration.value = Duration(
        milliseconds: (q.current!.duration * 1000).round(),
      );
      await _load(autoplay: false, start: at);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    for (final p in _players) {
      p.dispose();
    }
    super.dispose();
  }
}

import 'package:media_kit/media_kit.dart' as mk;

/// Live properties of the decoded stream.
class AudioInfo {
  const AudioInfo({this.sampleRate, this.channels});
  final int? sampleRate;

  /// e.g. "stereo", "mono", "5.1"
  final String? channels;
}

/// Thin audio interface so the player logic (queue, crossfade, ...) is testable without libmpv.
abstract class AudioBackend {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;
  Stream<bool> get completed;
  Stream<String> get error;
  Stream<AudioInfo> get audioInfo;

  /// [start]: where in the track to begin (the position saved when the app was closed).
  Future<void> open(
    String path, {
    bool play = true,
    Duration start = Duration.zero,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> playOrPause();
  Future<void> stop();
  Future<void> seek(Duration d);

  /// 0..(volume-max): values above 100 boost.
  Future<void> setVolume(double v);
  Future<void> setRate(double r);
  Future<void> setPitch(double p);

  /// Raw mpv option/property (ReplayGain, exclusive audio, ...). Backends without it ignore the call.
  Future<void> setProperty(String name, String value);

  /// Raw mpv properties (e.g. 'audio-params/samplerate'); unknown or unavailable ones come back as ''.
  Future<Map<String, String>> getProperties(List<String> names);
  Future<void> dispose();
}

class MpvBackend implements AudioBackend {
  MpvBackend() {
    // allow volume boost beyond 100 %
    _native.setProperty('volume-max', '300').catchError((Object _) {});
  }

  // pitch: true is required, otherwise Player.setPitch throws and playback never starts
  final mk.Player _p = mk.Player(
    configuration: const mk.PlayerConfiguration(pitch: true),
  );
  mk.NativePlayer get _native => _p.platform as mk.NativePlayer;

  @override
  Stream<Duration> get position => _p.stream.position;
  @override
  Stream<Duration> get duration => _p.stream.duration;
  @override
  Stream<bool> get playing => _p.stream.playing;
  @override
  Stream<bool> get completed => _p.stream.completed;
  @override
  Stream<String> get error => _p.stream.error;
  @override
  Stream<AudioInfo> get audioInfo => _p.stream.audioParams.map(
    (a) => AudioInfo(
      sampleRate: a.sampleRate,
      channels: a.hrChannels ?? a.channels,
    ),
  );
  @override
  Future<void> open(
    String path, {
    bool play = true,
    Duration start = Duration.zero,
  }) => _p.open(
    mk.Media(path, start: start > Duration.zero ? start : null),
    play: play,
  );
  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> playOrPause() => _p.playOrPause();
  @override
  Future<void> stop() => _p.stop();
  @override
  Future<void> seek(Duration d) => _p.seek(d);
  @override
  Future<void> setVolume(double v) => _p.setVolume(v);
  @override
  Future<void> setRate(double r) => _p.setRate(r);
  @override
  Future<void> setPitch(double p) => _p.setPitch(p);
  @override
  Future<void> setProperty(String name, String value) =>
      _native.setProperty(name, value);
  @override
  Future<Map<String, String>> getProperties(List<String> names) async {
    final out = <String, String>{};
    for (final n in names) {
      try {
        out[n] = await _native.getProperty(n);
      } catch (_) {
        out[n] = '';
      }
    }
    return out;
  }

  @override
  Future<void> dispose() => _p.dispose();
}

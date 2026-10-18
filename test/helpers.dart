import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/artist_images.dart';
import 'package:harmony/core/backend.dart';
import 'package:harmony/core/file_chooser.dart';
import 'package:harmony/core/io_pool.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/library.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/core/player.dart';
import 'package:harmony/core/storage.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/expressive.dart' show debugStaticWave;

class FakeBackend implements AudioBackend {
  final _pos = StreamController<Duration>.broadcast(sync: true);
  final _dur = StreamController<Duration>.broadcast(sync: true);
  final _playing = StreamController<bool>.broadcast(sync: true);
  final _completed = StreamController<bool>.broadcast(sync: true);
  final _error = StreamController<String>.broadcast(sync: true);
  final _info = StreamController<AudioInfo>.broadcast(sync: true);
  final props = <String, String>{};
  String? path;
  bool isPlaying = false;
  double volume = 100, rate = 1, pitch = 1;
  Duration at = Duration.zero;
  final volumes = <double>[];
  int opens = 0;
  bool failPitch = false; // simulate a backend that rejects setPitch (media_kit does without PlayerConfiguration(pitch: true))

  @override
  Stream<Duration> get position => _pos.stream;
  @override
  Stream<Duration> get duration => _dur.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get completed => _completed.stream;
  @override
  Stream<String> get error => _error.stream;
  @override
  Stream<AudioInfo> get audioInfo => _info.stream;

  void emitInfo(AudioInfo i) => _info.add(i);

  @override
  Future<void> setProperty(String name, String value) async =>
      props[name] = value;

  /// What getProperties() reports (set by tests).
  final details = <String, String>{};
  @override
  Future<Map<String, String>> getProperties(List<String> names) async => {
    for (final n in names) n: details[n] ?? '',
  };

  /// Test helpers
  void emitPosition(Duration d) {
    at = d;
    _pos.add(d);
  }

  void finish() => _completed.add(true);

  @override
  Future<void> open(
    String p, {
    bool play = true,
    Duration start = Duration.zero,
  }) async {
    path = p;
    opens++;
    at = start;
    isPlaying = play;
    _playing.add(play);
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> playOrPause() => isPlaying ? pause() : play();
  @override
  Future<void> stop() async {
    path = null;
    isPlaying = false;
    _playing.add(false);
  }

  @override
  Future<void> seek(Duration d) async => emitPosition(d);
  @override
  Future<void> setVolume(double v) async {
    volume = v;
    volumes.add(v);
  }

  @override
  Future<void> setRate(double r) async => rate = r;
  @override
  Future<void> setPitch(double p) async {
    if (failPitch) throw ArgumentError('[PlayerConfiguration.pitch] is false');
    pitch = p;
  }

  @override
  Future<void> dispose() async {}
}

/// The sample library some tests copy: sine-tone MP3s with tags and covers plus an .lrc, made by scripts/gen-test-music.sh
/// (needs ffmpeg). It is generated into ./test-music the first time it is needed. Test files run in parallel, so each
/// generates into its own folder and renames it into place; whoever loses the race discards its copy.
Directory testMusicDir() {
  final dir = Directory('${Directory.current.path}/test-music');
  if (dir.existsSync()) return dir;
  final mine = Directory(
    '${dir.path}.tmp-$pid-${DateTime.now().microsecondsSinceEpoch}',
  );
  final r = Process.runSync('bash', [
    '${Directory.current.path}/scripts/gen-test-music.sh',
    mine.path,
  ]);
  if (r.exitCode != 0) {
    throw StateError(
      'Could not generate the sample music (ffmpeg is required): ${r.stderr}',
    );
  }
  try {
    mine.renameSync(dir.path);
  } on FileSystemException {
    mine.deleteSync(recursive: true); // another test file got there first
  }
  return dir;
}

Track fakeTrack(
  String n, {
  double dur = 10,
  String artist = 'Artist',
  String album = 'Album',
  int no = 1,
}) => Track(
  path: '/music/$n.mp3',
  title: n,
  artist: artist,
  album: album,
  albumArtist: artist,
  genre: 'Genre',
  duration: dur,
  trackNo: no,
  year: 2020,
);

/// A [Store] that keeps everything in memory: its futures finish by themselves, so a widget test needs no real I/O.
class MemStore extends Store {
  final saved = <String, Object?>{};
  @override
  Future<dynamic> read(String name) async => saved[name];
  @override
  Future<void> write(String name, Object data) async =>
      saved[name] = jsonDecode(jsonEncode(data));
}

/// Never opens a real system dialog: always reports "no native chooser" so the in-app browser is used.
class NoNativeChooser extends FileChooser {
  NoNativeChooser() : super(useTools: false);
  @override
  Future<ChooserResult> chooseFolder({
    String title = '',
    String? startDir,
  }) async => const ChooserResult(ChooserStatus.unavailable);
  @override
  Future<ChooserResult> chooseFile({
    String title = '',
    List<String> extensions = const [],
    String? startDir,
  }) async => const ChooserResult(ChooserStatus.unavailable);
}

class Harness {
  late Directory dir;
  late Library lib;
  late PlayerController player;
  final backends = <FakeBackend>[];

  /// [store]: where settings and caches go (default: a folder of its own). Widget tests that need pages to load from
  /// Last.fm pass a [MemStore], because real file I/O never finishes while a widget test runs on fake time.
  Future<void> init({List<Track> tracks = const [], Store? store}) async {
    debugStaticWave =
        true; // a travelling seek wave would keep pumpAndSettle from finishing
    IoPool.inline = true; // isolate results do not arrive while a widget test pumps fake time
    dir = Directory.systemTemp.createTempSync('harm-ui-');
    store ??= Store();
    await store.initAt(dir.path);
    lib = Library(store);
    lib.tracks = [...tracks];
    lib.rebuildForTest();
    player = PlayerController(
      lib,
      factory: () {
        final b = FakeBackend();
        backends.add(b);
        return b;
      },
    );
    lib.cfg['artistImagesOnline'] = false; // tests must never touch the network
    app = AppState(store, lib, player)
      ..artistImages = ArtistImages(lib)
      ..lastfm = LastFm(lib)
      ..chooser = NoNativeChooser();
  }

  void dispose() => dir.deleteSync(recursive: true);
}

/// True only under `dbus-run-session`. Tests that register fake portals must never run on the user's real session bus
/// (the real file chooser would pop up on their screen).
bool get hasPrivateBus {
  final a = Platform.environment['DBUS_SESSION_BUS_ADDRESS'];
  return a != null && !a.contains('/run/user/');
}

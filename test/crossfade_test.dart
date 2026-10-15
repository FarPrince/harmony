import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/queue.dart';

import 'helpers.dart';

void main() {
  robustnessTests();
  final tracks = [
    for (var i = 1; i <= 3; i++) fakeTrack('T$i', dur: 20, no: i),
  ];

  late Harness h;
  // Created inside each test so its streams/timers live in the test's fake-async zone.
  Future<void> arrange() async {
    h = Harness();
    await h.init(tracks: tracks);
    addTearDown(h.dispose);
  }

  testWidgets('crossfade overlaps the next track and swaps decks', (
    tester,
  ) async {
    await arrange();
    h.player.setCrossfade(4);
    await h.player.playList(tracks, 0);
    final a = h.backends[0], b = h.backends[1];
    expect(a.path, tracks[0].path);
    expect(h.player.current!.title, 'T1');

    a.emitPosition(
      const Duration(seconds: 10),
    ); // far from the end: nothing yet
    expect(h.player.fading, isFalse);

    a.emitPosition(const Duration(milliseconds: 16200)); // 3.8 s left (<= 4 s)
    await tester.pump();
    expect(h.player.fading, isTrue);
    expect(
      b.path,
      tracks[1].path,
      reason: 'next track started on the idle deck',
    );
    expect(b.isPlaying, isTrue);
    expect(
      h.player.current!.title,
      'T2',
      reason: 'UI switches to the incoming track immediately',
    );
    expect(b.volumes.first, 0, reason: 'incoming starts silent');

    await tester.pump(const Duration(seconds: 2)); // half way
    expect(b.volume, inInclusiveRange(25, 75));
    expect(a.volume, inInclusiveRange(25, 75));
    expect(
      a.volume + b.volume,
      closeTo(h.player.volume * h.player.volume * 100, 8),
      reason: 'linear crossfade keeps total gain constant',
    );

    await tester.pump(const Duration(seconds: 3));
    expect(h.player.fading, isFalse);
    expect(b.volume, closeTo(h.player.volume * h.player.volume * 100, 0.01));
    expect(a.isPlaying, isFalse, reason: 'outgoing deck stopped');
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'no crossfade when disabled, repeat-one, or at the end of the queue',
    (tester) async {
      await arrange();
      await h.player.playList(tracks, 0);
      h.backends[0].emitPosition(const Duration(milliseconds: 19000));
      expect(h.player.fading, isFalse, reason: 'crossfade = 0');

      h.player.setCrossfade(4);
      h.player.cycleRepeat();
      h.player.cycleRepeat(); // one
      h.backends[0].emitPosition(const Duration(milliseconds: 17000));
      expect(h.player.fading, isFalse, reason: 'repeat one never fades');
      h.player.cycleRepeat(); // off

      await h.player.playIndex(2); // last track
      h.backends[0].emitPosition(const Duration(milliseconds: 17000));
      expect(h.player.fading, isFalse, reason: 'no next track');
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('skipping during a crossfade cancels it cleanly', (tester) async {
    await arrange();
    h.player.setCrossfade(6);
    await h.player.playList(tracks, 0);
    h.backends[0].emitPosition(const Duration(seconds: 15));
    await tester.pump();
    expect(h.player.fading, isTrue);
    await h.player.next();
    await tester.pump();
    expect(h.player.fading, isFalse);
    expect(h.player.current!.title, 'T3');
    final active = h.backends.firstWhere((b) => b.path == tracks[2].path);
    expect(active.isPlaying, isTrue);
    expect(
      active.volume,
      closeTo(h.player.volume * h.player.volume * 100, 0.01),
      reason: 'full volume after cancel',
    );
    await tester.pump(
      const Duration(seconds: 7),
    ); // stale fade timers must not touch volume
    expect(
      active.volume,
      closeTo(h.player.volume * h.player.volume * 100, 0.01),
    );
  });

  testWidgets(
    'natural end without crossfade advances; repeat modes respected',
    (tester) async {
      await arrange();
      await h.player.playList(tracks, 0);
      h.backends[0].finish();
      await tester.pump();
      expect(h.player.current!.title, 'T2');
      expect(h.player.q.repeat, RepeatSetting.off);
      await h.player.playIndex(2);
      h.backends[0].finish();
      await tester.pump();
      expect(h.player.current!.title, 'T3', reason: 'stops at the end');
      expect(h.player.playing, isFalse);
    },
  );
}

void robustnessTests() {
  testWidgets(
    'a backend that rejects pitch/rate must not stop playback (real-app regression)',
    (tester) async {
      final h = Harness();
      final ts = [fakeTrack('A'), fakeTrack('B')];
      await h.init(tracks: ts);
      addTearDown(h.dispose);
      for (final b in h.backends) {
        b.failPitch = true;
      }
      await h.player.playList(ts, 0);
      expect(
        h.backends[0].path,
        ts[0].path,
        reason: 'file was opened despite setPitch throwing',
      );
      expect(h.backends[0].isPlaying, isTrue);
      h.player.setPitch(1.2); // must not throw an unhandled async error
      await tester.pump();
      h.player.setCrossfade(2);
      h.backends[0].emitPosition(const Duration(milliseconds: 8500));
      await tester.pump();
      expect(
        h.backends[1].path,
        ts[1].path,
        reason: 'crossfade start also tolerates it',
      );
      await tester.pump(const Duration(seconds: 3));
    },
  );
}

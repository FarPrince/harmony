import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

/// The playing track's position is saved with the queue and comes back when the app starts again.
void main() {
  testWidgets('the position is saved and the track reopens there, paused', (
    tester,
  ) async {
    final h = Harness();
    final a = fakeTrack('A', dur: 200), b = fakeTrack('B', dur: 300);
    await h.init(tracks: [a, b]);
    addTearDown(h.dispose);

    await h.player.playList([a, b], 1);
    h.backends[0].emitPosition(const Duration(seconds: 95, milliseconds: 400));
    final saved = h.player.snapshot();
    expect(saved['position'], 95400);

    final again = Harness();
    await again.init(tracks: [a, b]);
    addTearDown(again.dispose);
    await again.player.restore(saved);
    final be = again.backends[0];
    expect(again.player.current?.title, 'B');
    expect(be.at, const Duration(seconds: 95, milliseconds: 400));
    expect(be.isPlaying, isFalse);
    expect(
      again.player.position.value,
      const Duration(seconds: 95, milliseconds: 400),
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('in the last 5 seconds: the next track, or this one from 0', (
    tester,
  ) async {
    final h = Harness();
    final a = fakeTrack('A', dur: 200), b = fakeTrack('B', dur: 300);
    await h.init(tracks: [a, b]);
    addTearDown(h.dispose);
    final be = h.backends[0];

    // A is followed by B: B starts from the beginning
    await h.player.restore({
      'paths': [a.path, b.path],
      'pos': 0,
      'position': 195000,
    });
    expect(h.player.current?.title, 'B');
    expect(be.path, b.path);
    expect(be.at, Duration.zero);

    // B is the last track: B again, from the beginning
    await h.player.restore({
      'paths': [a.path, b.path],
      'pos': 1,
      'position': 296000,
    });
    expect(h.player.current?.title, 'B');
    expect(be.at, Duration.zero);

    // just before the last 5 seconds: stays where it was
    await h.player.restore({
      'paths': [a.path, b.path],
      'pos': 0,
      'position': 194000,
    });
    expect(h.player.current?.title, 'A');
    expect(be.at, const Duration(seconds: 194));

    // saved by an older version (no position): the start of the track
    await h.player.restore({
      'paths': [a.path, b.path],
      'pos': 0,
    });
    expect(be.at, Duration.zero);
  });
}

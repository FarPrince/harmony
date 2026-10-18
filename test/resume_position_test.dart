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

  testWidgets('a position in the last seconds, or none saved, starts at 0', (
    tester,
  ) async {
    final h = Harness();
    final a = fakeTrack('A', dur: 200);
    await h.init(tracks: [a]);
    addTearDown(h.dispose);
    final base = {
      'paths': [a.path],
      'pos': 0,
    };

    await h.player.restore({...base, 'position': 199000});
    expect(h.backends[0].at, Duration.zero);
    await h.player.restore(base); // saved by an older version
    expect(h.backends[0].at, Duration.zero);
    await h.player.restore({...base, 'position': 60000});
    expect(h.backends[0].at, const Duration(seconds: 60));
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  testWidgets(
    'scrobble hooks: start fires once, scrobble point at half length (max 4 min), never for <=30 s',
    (tester) async {
      final h = Harness();
      final long = fakeTrack('Long', dur: 600),
          mid = fakeTrack('Mid', dur: 100),
          tiny = fakeTrack('Tiny', dur: 20);
      await h.init(tracks: [long, mid, tiny]);
      addTearDown(h.dispose);
      final started = <String>[];
      final scrobbled = <(String, int)>[];
      h.player.onTrackStart = (t) => started.add(t.title);
      h.player.onScrobblePoint = (t, at) => scrobbled.add((t.title, at));

      await h.player.playList([mid, long, tiny], 0);
      expect(started, ['Mid']);
      final b = h.backends[0];
      b.emitPosition(const Duration(seconds: 49));
      expect(scrobbled, isEmpty);
      b.emitPosition(const Duration(seconds: 50)); // half of 100 s
      b.emitPosition(const Duration(seconds: 60));
      expect(scrobbled.map((e) => e.$1), [
        'Mid',
      ], reason: 'exactly once per play');
      expect(
        scrobbled.single.$2,
        greaterThan(1600000000),
        reason: 'start time is a unix timestamp',
      );

      await h.player.next();
      expect(started, ['Mid', 'Long']);
      b.emitPosition(const Duration(seconds: 239));
      expect(scrobbled.length, 1);
      b.emitPosition(
        const Duration(seconds: 240),
      ); // 4 minutes beats half of 10 min
      expect(scrobbled.map((e) => e.$1), ['Mid', 'Long']);

      await h.player.next();
      b.emitPosition(const Duration(seconds: 15));
      expect(scrobbled.length, 2, reason: 'a 20 s track is never scrobbled');
      await h.player.playIndex(0); // replaying counts as a new play
      b.emitPosition(const Duration(seconds: 50));
      expect(scrobbled.map((e) => e.$1), ['Mid', 'Long', 'Mid']);
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

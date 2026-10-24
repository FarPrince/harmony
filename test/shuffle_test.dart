import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/player.dart';

import 'helpers.dart';

void main() {
  final tracks = [for (var i = 0; i < 30; i++) fakeTrack('T$i', no: i)];

  Future<PlayerController> make(Harness h, int seed) async {
    await h.init(tracks: tracks);
    return PlayerController(
      h.lib,
      factory: () => FakeBackend(),
      random: Random(seed),
    );
  }

  test('Shuffle starts on a random track (not always the first), turns shuffle on, keeps every track', () async {
    final starts = <String>{};
    for (var seed = 0; seed < 40; seed++) {
      final h = Harness();
      final p = await make(h, seed);
      await p.playShuffled(tracks);
      starts.add(p.current!.title);
      expect(p.q.shuffle, isTrue);
      expect(p.q.items.toSet(), tracks.toSet());
      expect(
        p.q.items.first,
        p.current,
        reason: 'the chosen track plays first',
      );
      h.dispose();
    }
    expect(
      starts.length,
      greaterThan(15),
      reason: 'start track varies between runs: $starts',
    );
    expect(starts.contains('T0') && starts.length == 1, isFalse);
  });

  test('Play turns shuffle off and plays in the order shown, from the top', () async {
    final h = Harness();
    final p = await make(h, 7);
    await p.playAll(tracks);
    expect(p.current!.title, 'T0');
    expect(p.q.items, tracks, reason: 'in order');
    p.setShuffle(true);
    await p.playAll(tracks);
    expect(p.q.shuffle, isFalse);
    expect(p.current!.title, 'T0');
    expect(p.q.items, tracks, reason: 'in order even after shuffle was on');
    h.dispose();
  });

  test('empty list is a no-op', () async {
    final h = Harness();
    final p = await make(h, 1);
    await p.playShuffled(const []);
    expect(p.current, isNull);
    h.dispose();
  });
}

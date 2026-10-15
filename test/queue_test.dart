import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/core/queue.dart';

Track t(String n) => Track(
  path: '/m/$n.mp3',
  title: n,
  artist: 'a',
  album: 'b',
  albumArtist: 'a',
  genre: 'g',
);

void main() {
  final all = [for (final n in 'abcdef'.split('')) t(n)];

  test('setQueue / next / prev indices', () {
    final q = QueueModel()..setQueue(all, 2);
    expect(q.current!.title, 'c');
    expect(q.nextIndex(auto: false), 3);
    q.pos = 5;
    expect(q.nextIndex(auto: false), isNull);
    q.cycleRepeat(); // all
    expect(q.nextIndex(auto: true), 0);
    q.cycleRepeat(); // one
    expect(
      q.nextIndex(auto: true),
      5,
      reason: 'repeat-one replays on natural end',
    );
    expect(
      q.nextIndex(auto: false),
      isNull,
      reason: 'manual next still stops at the end',
    );
  });

  test('shuffle keeps current first and restores original order', () {
    final q = QueueModel(Random(1))..setQueue(all, 3);
    q.setShuffle(true);
    expect(q.current!.title, 'd');
    expect(q.pos, 0);
    expect(q.items.toSet(), all.toSet());
    q.setShuffle(false);
    expect(q.items, all);
    expect(q.current!.title, 'd');
    expect(q.pos, 3);
  });

  test('setQueue while shuffled starts on the chosen track', () {
    final q = QueueModel(Random(2))..setShuffle(true);
    q.setQueue(all, 4);
    expect(q.current!.title, 'e');
    expect(q.items.length, 6);
  });

  test('enqueue, playNext, remove, move keep the playing track tracked', () {
    final q = QueueModel()..setQueue(all.sublist(0, 3), 1);
    q.enqueue([all[5]]);
    expect(q.items.last.title, 'f');
    q.playNext([all[4]]);
    expect(q.items[q.pos + 1].title, 'e');
    expect(q.removeAt(0), isFalse);
    expect(q.current!.title, 'b');
    q.move(0, 3);
    expect(q.current!.title, 'b');
    expect(q.removeAt(q.pos), isTrue);
    q.clearKeepCurrent();
    expect(q.items.length, 1);
  });

  test('removing before the playing track shifts position', () {
    final q = QueueModel()..setQueue(all, 4);
    q.removeAt(1);
    expect(q.current!.title, 'e');
    expect(q.pos, 3);
  });
}

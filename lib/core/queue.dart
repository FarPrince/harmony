import 'dart:math';

import 'models.dart';

enum RepeatSetting { off, all, one }

/// Pure queue logic (no audio): ordering, shuffle, repeat, edits. Unit-tested.
class QueueModel {
  QueueModel([Random? rng]) : _rng = rng ?? Random();
  final Random _rng;

  List<Track> items = [];
  List<Track>? _original; // un-shuffled order, kept while shuffle is on
  int pos = -1;
  bool shuffle = false;
  RepeatSetting repeat = RepeatSetting.off;

  Track? get current => pos >= 0 && pos < items.length ? items[pos] : null;

  List<Track> _shuffled(List<Track> l) {
    final a = [...l];
    for (var i = a.length - 1; i > 0; i--) {
      final j = _rng.nextInt(i + 1);
      final t = a[i];
      a[i] = a[j];
      a[j] = t;
    }
    return a;
  }

  void setQueue(List<Track> list, int start) {
    if (list.isEmpty) return;
    if (shuffle) {
      _original = [...list];
      final first = list[start];
      final rest = [...list]..removeAt(start);
      items = [first, ..._shuffled(rest)];
      pos = 0;
    } else {
      items = [...list];
      _original = null;
      pos = start;
    }
  }

  void setShuffle(bool on) {
    if (on == shuffle) return;
    shuffle = on;
    final cur = current;
    if (on) {
      _original = [...items];
      final rest = [...items];
      if (pos >= 0) rest.removeAt(pos);
      items = [?cur, ..._shuffled(rest)];
      pos = cur != null ? 0 : -1;
    } else if (_original != null) {
      items = _original!;
      _original = null;
      pos = cur != null ? items.indexOf(cur) : -1;
    }
  }

  void cycleRepeat() => repeat = RepeatSetting.values[(repeat.index + 1) % 3];

  /// Index that follows the current track, or null at the end of the queue.
  int? nextIndex({required bool auto}) {
    if (items.isEmpty) return null;
    if (auto && repeat == RepeatSetting.one) return pos;
    if (pos + 1 < items.length) return pos + 1;
    if (repeat == RepeatSetting.all) return 0;
    return null;
  }

  int prevIndex() => pos <= 0 ? items.length - 1 : pos - 1;

  void enqueue(List<Track> l) {
    items.addAll(l);
    _original?.addAll(l);
    if (pos < 0 && items.isNotEmpty) pos = 0;
  }

  void playNext(List<Track> l) {
    items.insertAll(pos + 1, l);
    if (_original != null) {
      final k = _original!.indexOf(current ?? l.first);
      _original!.insertAll(k + 1, l);
    }
    if (pos < 0 && items.isNotEmpty) pos = 0;
  }

  /// Returns true when the removed entry was the playing one.
  bool removeAt(int i) {
    if (i < 0 || i >= items.length) return false;
    final t = items.removeAt(i);
    _original?.remove(t);
    if (i < pos) {
      pos--;
    } else if (i == pos) {
      if (pos >= items.length) pos = items.length - 1;
      return true;
    }
    return false;
  }

  void move(int from, int to) {
    if (from == to || from < 0 || from >= items.length) return;
    final cur = current;
    final t = items.removeAt(from);
    items.insert(to.clamp(0, items.length), t);
    pos = cur != null ? items.indexOf(cur) : -1;
    _original = null; // manual order supersedes the un-shuffle order
  }

  void clearKeepCurrent() {
    final cur = current;
    items = cur != null ? [cur] : [];
    _original = null;
    pos = cur != null ? 0 : -1;
  }
}

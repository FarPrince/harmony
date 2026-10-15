class LyricLine {
  const LyricLine(this.time, this.text);
  final double time;
  final String text;
}

class Lyrics {
  const Lyrics(this.lines, this.synced);
  final List<LyricLine> lines;
  final bool synced;

  /// Index of the line active at [t] seconds, or -1 before the first line.
  int activeAt(double t) {
    if (!synced) return -1;
    var lo = 0, hi = lines.length - 1, idx = -1;
    while (lo <= hi) {
      final m = (lo + hi) >> 1;
      if (lines[m].time <= t + 0.15) {
        idx = m;
        lo = m + 1;
      } else {
        hi = m - 1;
      }
    }
    return idx;
  }

  static final _stamp = RegExp(r'\[(\d+):(\d+(?:[.:]\d+)?)\]');
  static final _meta = RegExp(r'^\[[a-zA-Z]{2,}:');
  static final _offset = RegExp(
    r'^\[offset:\s*(-?\d+)\]',
    caseSensitive: false,
  );

  static Lyrics parse(String text) {
    final timed = <LyricLine>[];
    final plain = <String>[];
    var offset = 0.0;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final off = _offset.firstMatch(raw);
      if (off != null) {
        offset = int.parse(off.group(1)!) / 1000;
        continue;
      }
      if (_meta.hasMatch(raw)) continue;
      final stamps = _stamp.allMatches(raw).toList();
      final body = raw.replaceAll(_stamp, '').trim();
      if (stamps.isEmpty) {
        plain.add(raw.trim());
        continue;
      }
      for (final s in stamps) {
        final secs = double.parse(s.group(2)!.replaceFirst(':', '.'));
        timed.add(LyricLine(int.parse(s.group(1)!) * 60 + secs - offset, body));
      }
    }
    if (timed.isNotEmpty) {
      timed.sort((a, b) => a.time.compareTo(b.time));
      return Lyrics(timed, true);
    }
    return Lyrics([for (final p in plain) LyricLine(0, p)], false);
  }
}

import 'dart:convert';
import 'dart:io';

/// The "[ti:…]", "[ar:…]", "[al:…]" and "[length:…]" header lyrics downloaders write at the top of a .lrc file.
class LrcTags {
  const LrcTags({this.title, this.artist, this.album, this.length});
  final String? title, artist, album;

  /// Seconds.
  final double? length;

  static final _tag = RegExp(r'^\[([a-zA-Z]+):(.*)\]$');
  static final _time = RegExp(r'^(?:(\d+):)?(\d+):(\d+(?:\.\d+)?)$');

  /// The header of [text], or null when there is none. Stops at the first lyric line.
  static LrcTags? parse(String text) {
    final tags = <String, String>{};
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.replaceFirst('﻿', '').trim();
      if (line.isEmpty) continue;
      final m = _tag.firstMatch(line);
      if (m == null) break;
      final v = m.group(2)!.trim();
      if (v.isNotEmpty) tags[m.group(1)!.toLowerCase()] = v;
    }
    final t = _time.firstMatch(tags['length'] ?? '');
    final length = t == null
        ? null
        : int.parse(t.group(1) ?? '0') * 3600 + int.parse(t.group(2)!) * 60 + double.parse(t.group(3)!);
    if (tags['ti'] == null && tags['ar'] == null && length == null) return null;
    return LrcTags(title: tags['ti'], artist: tags['ar'], album: tags['al'], length: length);
  }

  /// Reads only the start of the file: the header is a few short lines.
  static LrcTags? readSync(String path) {
    RandomAccessFile? f;
    try {
      f = File(path).openSync();
      return parse(utf8.decode(f.readSync(2048), allowMalformed: true));
    } catch (_) {
      return null;
    } finally {
      f?.closeSync();
    }
  }

  static Future<LrcTags?> read(String path) async {
    RandomAccessFile? f;
    try {
      f = await File(path).open();
      return parse(utf8.decode(await f.read(2048), allowMalformed: true));
    } catch (_) {
      return null;
    } finally {
      await f?.close();
    }
  }
}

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

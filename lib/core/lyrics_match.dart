import 'package:path/path.dart' as p;

import 'library.dart' show norm;
import 'lrc.dart';
import 'models.dart';

/// Matches lyrics files to tracks by file name and .lrc header. Lyrics downloaders name files in ways the audio files don't follow:
/// "Artist - Title", "Title - Artist", "Title - Artist1,Artist2,…", "(feat. …)", "(with …)", "- Demo" or "(from …)"
/// on one side only, "_" where the file system dropped a ":" or '"', and the artist's names swapped around.
/// A "[ti:…]"/"[ar:…]" header names the song without any of that guesswork, and its "[length:…]" tells versions apart.

/// Lower case letters and digits only, so punctuation and spacing never decide a match.
String lyricKey(String s) => norm(s).replaceAll(RegExp(r'[^a-z0-9]+'), '');

final _brackets = RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}');
final _dashTail = RegExp(r'\s+-\s+.*$');
final _featTail = RegExp(r'\s(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false);
final _sep = RegExp(r'\s+-\s+');
final _artistSep = RegExp(
  r'\s*(?:,|&|;|/|\+|\sx\s|\sand\s|\sfeat\.?\s|\sft\.?\s|\swith\s)\s*',
  caseSensitive: false,
);
final _trackNo = RegExp(r'^\d{1,3}[\s.\-_]+');

/// The title without anything bracketed, "feat. …" or a " - …" tail: "Enemy (with JID) - from …" → "enemy".
String coreKey(String s) => lyricKey(
  s.replaceAll(_brackets, ' ').replaceFirst(_dashTail, '').replaceFirst(_featTail, ''),
);

/// Every way to read [name] as title + artists: "A - B - C" → (A, B - C), (B - C, A), (A - B, C), (C, A - B), and the
/// whole name as a title with no artist.
List<(String, String)> _readings(String name) {
  final parts = name.split(_sep);
  final out = [(name, '')];
  for (var i = 1; i < parts.length; i++) {
    final a = parts.sublist(0, i).join(' - '), b = parts.sublist(i).join(' - ');
    out
      ..add((a, b))
      ..add((b, a));
  }
  return out;
}

/// Each artist in a credit as its key and as its words sorted, so "Short Sam" is "Sam Short".
Set<String> _names(String credit) => {
  for (final a in credit.split(_artistSep)) ...[
    lyricKey(a),
    (norm(a).split(RegExp(r'[^a-z0-9]+'))..sort()).join(),
  ],
}..remove('');

/// One way to read a lyrics file's name or header as a title and the artists credited.
class _Reading {
  _Reading(String title, String credit)
    : key = lyricKey(title),
      core = coreKey(title),
      credited = credit.isNotEmpty,
      creditKey = lyricKey(credit),
      names = credit.isEmpty ? const {} : _names(credit);
  final String key, core, creditKey;
  final bool credited;
  final Set<String> names;
}

/// A lyrics file with its name and header parsed once, so scoring it again costs a few set lookups.
class LyricsCandidate {
  LyricsCandidate(this.path, [this.tags])
    : nameKey = lyricKey(p.basenameWithoutExtension(path)),
      _reads = [
        if (tags?.title case final String ti) _Reading(ti, tags?.artist ?? ''),
        for (final (title, credit) in _readings(p.basenameWithoutExtension(path))) _Reading(title, credit),
      ];

  final String path, nameKey;
  final LrcTags? tags;
  final List<_Reading> _reads;

  bool get synced => path.toLowerCase().endsWith('.lrc');

  /// Every key a [LyricsQuery] can find this file by: its whole name, and each reading's title as is and loosely.
  Set<String> get keys => {
    nameKey,
    for (final r in _reads) ...[r.key, r.core],
  }..remove('');
}

/// What a track can be looked up by.
class LyricsQuery {
  LyricsQuery._(this.baseKey, this.exact, this.core, this.artists, this.duration);

  factory LyricsQuery(Track t) {
    final base = p.basenameWithoutExtension(t.path);
    final artists = <String>{
      for (final a in [t.artist, t.albumArtist, p.basename(p.dirname(t.path))]) ..._names(a),
    };
    final titles = {t.title, ..._fileTitles(base, artists)};
    if (!titles.any((x) => coreKey(x).isNotEmpty)) titles.add(base);
    return LyricsQuery._(
      lyricKey(base),
      {for (final x in titles) lyricKey(x)}..remove(''),
      {for (final x in titles) coreKey(x)}..remove(''),
      artists,
      t.duration,
    );
  }

  final String baseKey;
  final Set<String> exact, core, artists;

  /// Seconds, 0 when unknown.
  final double duration;

  /// The keys to look candidates up by: a file that matches at all is filed under one of them.
  Set<String> get keys => {baseKey, ...exact, ...core}..remove('');

  /// The title an audio file's name gives, "01 Artist - Title" → "Title", else the name after its first " - ".
  static Iterable<String> _fileTitles(String base, Set<String> artists) sync* {
    for (final name in {base, base.replaceFirst(_trackNo, '')}) {
      final parts = name.split(_sep);
      if (parts.length == 1) {
        yield name;
        continue;
      }
      var named = false;
      for (final (title, rest) in _readings(name).skip(1)) {
        if (_names(rest).any(artists.contains)) {
          named = true;
          yield title;
        }
      }
      if (!named) yield parts.skip(1).join(' - ');
    }
  }

  bool _byArtist(_Reading r) {
    if (r.names.any(artists.contains)) return true;
    // "Title - Demo - Artist": the credit holds more than artists
    return artists.any((a) => a.length >= 4 && r.creditKey.contains(a));
  }

  /// How well [c] fits, 0 for not at all. Beside the track ([sameFolder]) a matching title is enough; anywhere else the
  /// artist has to match too. [isSibling] tells the exact titles of the other tracks in the folder: a loose match never
  /// takes a file that is exactly another track's. A header length more than [_lengthSlack] off the track's means
  /// another version (a remix, a live take), so only a file named exactly like the track still counts; one that agrees
  /// within [_lengthMatch] scores a little higher.
  int score(
    LyricsCandidate c, {
    required bool sameFolder,
    bool Function(String key)? isSibling,
  }) {
    final len = c.tags?.length;
    final gap = len == null || duration <= 0 ? null : (len - duration).abs();
    final bonus = gap != null && gap <= _lengthMatch ? 1 : 0;
    if (c.nameKey == baseKey) return 12 + bonus;
    if (gap != null && gap > _lengthSlack) return 0;
    var best = 0;
    for (final r in c._reads) {
      final exactly = exact.contains(r.key);
      if (!exactly &&
          (!core.contains(r.core) ||
              (isSibling != null && (isSibling(r.key) || isSibling(r.core))))) {
        continue;
      }
      final int s;
      if (!r.credited) {
        s = sameFolder ? (exactly ? 4 : 2) : 0;
      } else if (_byArtist(r)) {
        s = exactly ? 5 : 3;
      } else {
        s = sameFolder && exactly ? 1 : 0;
      }
      if (s > best) best = s;
    }
    return best == 0 ? 0 : best * 2 + bonus;
  }

  static const _lengthSlack = 8.0, _lengthMatch = 3.0;
}

/// Exact title keys of an audio file going only by its name, for telling a track's siblings apart.
Set<String> exactTitles(String audioPath) {
  final base = p.basenameWithoutExtension(audioPath);
  final parts = base.replaceFirst(_trackNo, '').split(_sep);
  return {lyricKey(base), lyricKey(parts.skip(parts.length > 1 ? 1 : 0).join(' - '))}..remove('');
}

/// One folder's lyrics files and audio titles, parsed once and kept until the folder changes (a file added, removed or
/// renamed changes the folder's modification time).
class LyricsFolder {
  LyricsFolder(this.modified);

  final int modified;
  final _byKey = <String, List<LyricsCandidate>>{};
  final _titlesOf = <String, Set<String>>{};
  final _titleCount = <String, int>{};

  void addLyrics(LyricsCandidate c) {
    for (final k in c.keys) {
      (_byKey[k] ??= []).add(c);
    }
  }

  void addAudio(String path) {
    final keys = _titlesOf[path] = exactTitles(path);
    for (final k in keys) {
      _titleCount[k] = (_titleCount[k] ?? 0) + 1;
    }
  }

  /// The files here that could fit [q] (see [LyricsQuery.keys]).
  Iterable<LyricsCandidate> candidates(LyricsQuery q) => {
    for (final k in q.keys) ...?_byKey[k],
  };

  /// Whether [key] is exactly the title of a track here other than [self] (and not one of [self]'s own titles).
  bool isSibling(String key, String self, LyricsQuery q) {
    if (q.exact.contains(key)) return false;
    final n = _titleCount[key] ?? 0;
    return n - ((_titlesOf[self]?.contains(key) ?? false) ? 1 : 0) > 0;
  }
}

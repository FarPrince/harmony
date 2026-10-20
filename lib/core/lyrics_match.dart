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

  bool _byArtist(String credit) {
    final key = lyricKey(credit);
    for (final n in _names(credit)) {
      if (artists.contains(n)) return true;
    }
    // "Title - Demo - Artist": the credit holds more than artists
    return artists.any((a) => a.length >= 4 && key.contains(a));
  }

  /// How well a lyrics file named [name] (no extension) with header [tags] fits, 0 for not at all. Beside the track
  /// ([sameFolder]) a matching title is enough; anywhere else the artist has to match too. [siblings] are the
  /// [exactTitles] of the other tracks in the folder: a loose match never takes a file that is exactly another track's.
  /// A header length more than [_lengthSlack] off the track's means another version (a remix, a live take), so only a
  /// file named exactly like the track still counts; one that agrees within [_lengthMatch] scores a little higher.
  int score(
    String name, {
    required bool sameFolder,
    Set<String> siblings = const {},
    LrcTags? tags,
  }) {
    final len = tags?.length, ti = tags?.title;
    final gap = len == null || duration <= 0 ? null : (len - duration).abs();
    final bonus = gap != null && gap <= _lengthMatch ? 1 : 0;
    if (lyricKey(name) == baseKey) return 12 + bonus;
    if (gap != null && gap > _lengthSlack) return 0;
    var best = 0;
    for (final (title, credit) in [
      if (ti != null) (ti, tags?.artist ?? ''),
      ..._readings(name),
    ]) {
      final k = lyricKey(title), c = coreKey(title);
      final exactly = exact.contains(k);
      if (!exactly && (!core.contains(c) || siblings.contains(k) || siblings.contains(c))) continue;
      final int s;
      if (credit.isEmpty) {
        s = sameFolder ? (exactly ? 4 : 2) : 0;
      } else if (_byArtist(credit)) {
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

/// Exact title keys of an audio file going only by its name, for [LyricsQuery.score]'s `siblings`.
Set<String> exactTitles(String audioPath) {
  final base = p.basenameWithoutExtension(audioPath);
  final parts = base.replaceFirst(_trackNo, '').split(_sep);
  return {lyricKey(base), lyricKey(parts.skip(parts.length > 1 ? 1 : 0).join(' - '))}..remove('');
}

/// Keys a lyrics file is filed under in the index, so a track's [LyricsQuery.core] titles find it.
Set<String> indexKeys(String name, [LrcTags? tags]) => {
  lyricKey(name),
  for (final (title, _) in _readings(name)) coreKey(title),
  if (tags?.title case final String ti) coreKey(ti),
}..remove('');

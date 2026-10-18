class Track {
  Track({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.genre,
    this.year,
    this.trackNo,
    this.discNo,
    this.duration = 0,
    this.bitrate,
    this.sampleRate,
    this.plays = 0,
    this.lastPlayed,
    this.mtime = 0,
    this.size = 0,
    this.added = 0,
    this.lyrics,
  });

  final String path;
  String title, artist, album, albumArtist, genre;
  int? year, trackNo, discNo, bitrate, sampleRate, lastPlayed;
  double duration;
  int plays, mtime, size, added;
  String? lyrics;

  String get albumKey => '$albumArtist\t$album';
  String get format =>
      path.contains('.') ? path.split('.').last.toUpperCase() : '';

  /// Individual artists in the (possibly multi-valued) artist tag: "RAYE, Al Green" → [RAYE, Al Green].
  /// Remembered per tag value: list rows ask for it on every build, and the split is a regular-expression pass.
  List<String> get artists {
    if (_artistsOf != artist) {
      _artistsOf = artist;
      _artists = splitArtists(artist);
    }
    return _artists;
  }

  String? _artistsOf;
  List<String> _artists = const [];

  /// Bitrate in bits/s; estimated from size and duration when the tag reader has none (e.g. FLAC).
  int? get effectiveBitrate => bitrate != null && bitrate! > 0
      ? bitrate
      : (duration > 0 && size > 0 ? (size * 8 / duration).round() : null);

  Map<String, dynamic> toJson() => {
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'albumArtist': albumArtist,
    'genre': genre,
    'year': year,
    'trackNo': trackNo,
    'discNo': discNo,
    'duration': duration,
    'bitrate': bitrate,
    'sampleRate': sampleRate,
    'plays': plays,
    'lastPlayed': lastPlayed,
    'mtime': mtime,
    'size': size,
    'added': added,
    'lyrics': lyrics,
  };

  factory Track.fromJson(Map<String, dynamic> j) => Track(
    path: j['path'],
    title: j['title'],
    artist: j['artist'],
    album: j['album'],
    albumArtist: j['albumArtist'],
    genre: j['genre'],
    year: j['year'],
    trackNo: j['trackNo'],
    discNo: j['discNo'],
    duration: (j['duration'] as num?)?.toDouble() ?? 0,
    bitrate: j['bitrate'],
    sampleRate: j['sampleRate'],
    plays: j['plays'] ?? 0,
    lastPlayed: j['lastPlayed'],
    mtime: j['mtime'] ?? 0,
    size: j['size'] ?? 0,
    added: j['added'] ?? 0,
    lyrics: j['lyrics'],
  );
}

/// Names that contain a separator but are a single artist. Matched case-insensitively.
const protectedArtistNames = [
  'Tyler, The Creator',
  'Earth, Wind & Fire',
  'Crosby, Stills, Nash & Young',
  'Crosby, Stills & Nash',
  'Emerson, Lake & Palmer',
  'Peter, Paul and Mary',
  'Brooks & Dunn',
  'Hall & Oates',
  'Simon & Garfunkel',
  'AC/DC',
  'Sly & the Family Stone',
  'Florence + the Machine',
  'Mumford & Sons',
  'Of Monsters and Men',
];

final _artistSeparator = RegExp(
  r'\s*(?:,|;|\s/\s|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s|\sw/\s)\s*',
  caseSensitive: false,
);

/// Every separator has a comma, a semicolon, a slash or an "f" after a space in it.
final _maybeSeparator = RegExp(r'[,;/]|\sf', caseSensitive: false);
final _protectedLower = [
  for (final name in protectedArtistNames) name.toLowerCase(),
];
final _placeholder = RegExp('\u0001(\\d+)\u0001');

/// Splits an artist tag into individual artists on commas, semicolons, "feat." / "ft." / "featuring" and " / ".
/// Known single artists that contain separators (see [protectedArtistNames]) are kept intact.
List<String> splitArtists(String tag) {
  // most tags name one artist: grouping a large library at startup calls this once per track
  if (!_maybeSeparator.hasMatch(tag)) {
    final one = tag.trim();
    return [one.isEmpty ? tag : one];
  }
  var rest = tag;
  final kept = <String>[];
  for (final (n, name) in protectedArtistNames.indexed) {
    final i = rest.toLowerCase().indexOf(_protectedLower[n]);
    if (i >= 0) {
      kept.add(rest.substring(i, i + name.length));
      rest = rest.replaceRange(
        i,
        i + name.length,
        '\u0001${kept.length - 1}\u0001',
      );
    }
  }
  final out = <String>[];
  final seen = <String>{};
  for (var part in rest.split(_artistSeparator)) {
    part = part.trim().replaceAllMapped(
      _placeholder,
      (m) => kept[int.parse(m[1]!)],
    );
    if (part.isNotEmpty && seen.add(part.toLowerCase())) out.add(part);
  }
  return out.isEmpty ? [tag] : out;
}

class Album {
  Album(this.key, this.name, this.artist, this.year);
  final String key, name, artist;
  int? year;
  final List<Track> tracks = [];
  double get duration => tracks.fold(0, (s, t) => s + t.duration);
}

class Group {
  Group(this.name);
  final String name;
  final List<Track> tracks = [];
  final Set<String> albumKeys = {};
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'io_pool.dart';
import 'lastfm.dart' show FmEntry;
import 'lrc.dart' show LrcTags;
import 'lyrics_match.dart';
import 'models.dart';
import 'storage.dart';

const _coverNames = ['cover', 'folder', 'front', 'album', 'albumart'];
const _coverExts = ['jpg', 'jpeg', 'png', 'webp'];

/// Lower case, with the accents of the Latin-1 letters taken off, for comparing names. Most names have no such letter (they
/// are all at U+00E0 or above once lower case), and for those the case change is all there is to do.
String norm(String s) {
  final l = s.toLowerCase();
  for (var i = 0; i < l.length; i++) {
    if (l.codeUnitAt(i) >= 0xE0) return _unaccent(l);
  }
  return l;
}

String _unaccent(String l) => l
    .replaceAll(_accentsA, 'a')
    .replaceAll(_accentsE, 'e')
    .replaceAll(_accentsI, 'i')
    .replaceAll(_accentsO, 'o')
    .replaceAll(_accentsU, 'u')
    .replaceAll('ñ', 'n')
    .replaceAll('ç', 'c');

final _accentsA = RegExp('[àáâãäå]'),
    _accentsE = RegExp('[èéêë]'),
    _accentsI = RegExp('[ìíîï]'),
    _accentsO = RegExp('[òóôõö]'),
    _accentsU = RegExp('[ùúûü]');

/// Owns the persisted library and settings. UI listens to it.
/// One row of a Last.fm history list: what Last.fm says, and the library file it matches (if any).
class HistoryItem {
  const HistoryItem(this.entry, this.track);
  final FmEntry entry;
  final Track? track;
}

class Library extends ChangeNotifier {
  Library(this.store);
  final Store store;

  List<Track> tracks = [];
  List<String> folders = [];
  Map<String, dynamic> cfg = {};

  Map<String, Track> byPath = {};
  Map<String, Album> albums = {};
  Map<String, Group> artists = {};
  Map<String, Group> genres = {};

  bool scanning = false;
  int scanDone = 0, scanTotal = 0;
  String? scanError;

  Timer? _saveTimer, _cfgTimer;

  /// Bumped whenever the tracks change (every mutation persists through [saveSoon]). Sorted lists in the UI are cached by it.
  int dataRev = 0;
  final _memo = <String, Object?>{};
  int _memoRev = -1;

  /// Result of an expensive derived view of the tracks (a sorted list…), kept until the tracks change again.
  T memo<T>(String key, T Function() build) {
    if (_memoRev != dataRev) {
      _memo.clear();
      _memoRev = dataRev;
    }
    return (_memo[key] ??= build()) as T;
  }

  // ── lifecycle ──
  Future<void> load() async {
    final lib = await store.read('library');
    if (lib is Map) {
      tracks = [
        for (final j in (lib['tracks'] as List? ?? []))
          Track.fromJson(j as Map<String, dynamic>), // as decoded: no copy
      ];
      folders = List<String>.from(lib['folders'] ?? const []);
    }
    final c = await store.read('config');
    if (c is Map) cfg = Map<String, dynamic>.from(c);
    _rebuild();
    indexLyrics();
  }

  @visibleForTesting
  void rebuildForTest() => _rebuild();

  @visibleForTesting
  void refreshForTest() {
    dataRev++;
    notifyListeners();
  }

  void _rebuild() {
    dataRev++;
    byPath = {for (final t in tracks) t.path: t};
    albums = {};
    artists = {};
    genres = {};
    for (final t in tracks) {
      final a = albums.putIfAbsent(
        t.albumKey,
        () => Album(t.albumKey, t.album, t.albumArtist, t.year),
      );
      a.tracks.add(t);
      for (final name in t.artists) {
        final r = artists.putIfAbsent(name, () => Group(name));
        r.tracks.add(t);
        r.albumKeys.add(t.albumKey);
      }
      genres.putIfAbsent(t.genre, () => Group(t.genre)).tracks.add(t);
    }
    for (final a in albums.values) {
      a.tracks.sort(
        (x, y) => (x.discNo ?? 1).compareTo(y.discNo ?? 1) != 0
            ? (x.discNo ?? 1).compareTo(y.discNo ?? 1)
            : (x.trackNo ?? 0).compareTo(y.trackNo ?? 0),
      );
    }
  }

  /// Background saves must never take the app down (e.g. data dir removed or disk full).
  Future<void> _safeWrite(String name, Object data) async {
    try {
      await store.write(name, data);
    } catch (e) {
      debugPrint('save $name failed: $e');
    }
  }

  Future<void> _writeLibrary() => _safeWrite('library', {
    'tracks': [for (final t in tracks) t.toJson()],
    'folders': folders,
  });

  void saveSoon() {
    dataRev++;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _writeLibrary);
  }

  T cfgGet<T>(String k, T def) => cfg[k] is T ? cfg[k] as T : def;
  void cfgSet(String k, Object? v, {bool notify = true}) {
    cfg[k] = v;
    _cfgTimer?.cancel();
    _cfgTimer = Timer(
      const Duration(milliseconds: 600),
      () => _safeWrite('config', cfg),
    );
    if (notify) notifyListeners();
  }

  /// Writes the saves that are still waiting for their timer. Called before the app quits: a setting changed just
  /// before closing the window was lost otherwise.
  Future<void> flush() async {
    final cfgDue = _cfgTimer?.isActive ?? false;
    final libDue = _saveTimer?.isActive ?? false;
    _cfgTimer?.cancel();
    _saveTimer?.cancel();
    await Future.wait([
      if (cfgDue) _safeWrite('config', cfg),
      if (libDue) _writeLibrary(),
    ]);
  }

  // ── scanning ──
  Future<void> addFolder(String dir) async {
    if (!Directory(dir).existsSync()) return;
    if (!folders.contains(dir)) folders.add(dir);
    saveSoon();
    await scan();
  }

  /// Refresh: look for new, changed and deleted files only.
  Future<void> refresh() => scan();

  /// Reindex: clear the library database and read every file again (play counts are kept).
  Future<void> reindex() async {
    if (scanning) return;
    _coverFutures.clear();
    _coverDone.clear();
    _coverKeys.clear();
    await scan(force: true);
  }

  Future<void> removeFolder(String dir) async {
    folders.remove(dir);
    saveSoon();
    await scan();
  }

  /// [force] re-reads every file even if unchanged (used by Reindex).
  Future<void> scan({bool force = false}) async {
    if (scanning) return;
    scanning = true;
    scanDone = scanTotal = 0;
    scanError = null;
    notifyListeners();
    try {
      final seen = <String>{};
      final todo = <(File, FileStat)>[];
      for (final root in folders) {
        await for (final e in Directory(
          root,
        ).list(recursive: true, followLinks: false).handleError((_) {})) {
          if (e is! File || p.basename(e.path).startsWith('.')) continue;
          final ext = p.extension(e.path).toLowerCase();
          if (!supportedFileExtensions.contains(ext)) continue;
          seen.add(e.path);
          final st = e.statSync();
          final known = byPath[e.path];
          if (force ||
              known == null ||
              known.mtime != st.modified.millisecondsSinceEpoch ||
              known.size != st.size)
            todo.add((e, st));
        }
      }
      scanTotal = todo.length;
      notifyListeners();
      var n = 0;
      for (final (file, st) in todo) {
        final t = _read(file, st);
        if (t != null) {
          final old = byPath[file.path];
          if (old != null) {
            t
              ..plays = old.plays
              ..lastPlayed = old.lastPlayed
              ..added = old.added;
            tracks[tracks.indexOf(old)] = t;
          } else {
            tracks.add(t);
          }
          byPath[file.path] = t;
        }
        scanDone++;
        if (++n % 8 == 0) {
          notifyListeners();
          await Future<void>.delayed(Duration.zero); // keep the UI responsive
        }
      }
      tracks.removeWhere((t) => !seen.contains(t.path));
      _rebuild();
      saveSoon();
      await indexLyrics();
    } catch (e) {
      scanError = '$e';
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  Track? _read(File f, FileStat st) {
    try {
      final m = readMetadata(f);
      final base = p.basenameWithoutExtension(f.path);
      String nz(String? s, String d) =>
          (s == null || s.trim().isEmpty) ? d : s.trim();
      // For MP3 the high-level reader reports TPE2 (album artist) *as* the track artist and never exposes
      // album artist separately, so read the raw ID3 frames to tell them apart.
      var artist = m.artist, albumArtist = m.albumArtist;
      var disc = m.discNumber;
      if (p.extension(f.path).toLowerCase() == '.mp3') {
        final raw = readAllMetadata(f);
        if (raw is Mp3Metadata) {
          artist =
              raw.leadPerformer ?? raw.originalArtist ?? raw.bandOrOrchestra;
          albumArtist = raw.bandOrOrchestra;
          disc ??= int.tryParse((raw.partOfSet ?? '').split('/').first.trim());
        }
      }
      return Track(
        path: f.path,
        title: nz(m.title, base),
        artist: nz(artist, nz(albumArtist, 'Unknown Artist')),
        album: nz(m.album, 'Unknown Album'),
        albumArtist: nz(albumArtist, nz(artist, 'Unknown Artist')),
        genre: nz(m.genres.isEmpty ? null : m.genres.first, 'Unknown Genre'),
        year: m.year?.year,
        trackNo: m.trackNumber,
        discNo: disc,
        duration: (m.duration?.inMilliseconds ?? 0) / 1000,
        bitrate: m.bitrate,
        sampleRate: m.sampleRate,
        mtime: st.modified.millisecondsSinceEpoch,
        size: st.size,
        added: DateTime.now().millisecondsSinceEpoch,
        lyrics: m.lyrics,
      );
    } catch (_) {
      return null; // unreadable / unsupported file: skip, don't abort the scan
    }
  }

  // ── covers ──
  final _coverFutures = <String, Future<File?>>{};

  final _coverDone = <String, File?>{};
  final _coverKeys = <Track, String>{};

  String _coverKey(Track t) => _coverKeys[t] ??= () {
    final key = base64Url
        .encode(utf8.encode('${t.albumKey}\t${p.dirname(t.path)}'))
        .replaceAll('=', '');
    return key.length > 80 ? key.substring(0, 80) : key;
  }();

  /// The cover if it has been looked up before, so a list row can draw it in its first frame instead of flashing a
  /// placeholder. `known` is false until [coverFor] has finished once for this album.
  ({bool known, File? file}) coverNow(Track t) {
    final k = _coverKey(t);
    return (known: _coverDone.containsKey(k), file: _coverDone[k]);
  }

  Future<File?> coverFor(Track t) {
    final safe = _coverKey(t);
    return _coverFutures.putIfAbsent(safe, () async {
      // the disk work (tag read, up to 20 file checks) runs off the UI thread
      final path = await _resolveCover(t.path, safe, store.covers.path);
      return _coverDone[safe] = path == null ? null : File(path);
    });
  }

  // ── lyrics (local only: nothing here ever touches the network) ──
  /// Lyrics files under the library and lyrics folders, by [LyricsCandidate.keys].
  Map<String, List<LyricsCandidate>> _lyricsIndex = {};

  /// Each folder's lyrics files and audio titles, so a lookup never lists a folder that has not changed.
  Map<String, LyricsFolder> _lyricsFolders = {};

  /// The .lrc headers read so far, by path.
  final _lrcTags = <String, LrcTags?>{};

  static const _lyricExts = ['.lrc', '.txt'];

  List<String> get lyricsFolders =>
      List<String>.from(cfgGet<List>('lyricsFolders', const []));

  void addLyricsFolder(String dir) {
    if (!Directory(dir).existsSync() || lyricsFolders.contains(dir)) return;
    cfgSet('lyricsFolders', [...lyricsFolders, dir]);
    indexLyrics();
  }

  void removeLyricsFolder(String dir) {
    cfgSet('lyricsFolders', lyricsFolders.where((d) => d != dir).toList());
    indexLyrics();
  }

  static int? _modified(String dir) {
    try {
      return Directory(dir).statSync().modified.microsecondsSinceEpoch;
    } catch (_) {
      return null;
    }
  }

  /// Indexes every .lrc/.txt under the library folders and extra lyrics folders by the titles their names and
  /// headers could hold, and takes note of each folder's audio files on the way.
  ///
  /// On a background isolate, with blocking reads: awaiting each .lrc header from here took 4–5 s for ~800 files (three
  /// round trips to the I/O thread per file, between frames).
  Future<void> indexLyrics() async {
    final run = ++_lyricsRun;
    final roots = [
      ...{...folders, ...lyricsFolders},
    ];
    final (idx, dirs, tags) = IoPool.inline
        ? _buildLyricsIndex(roots)
        : await Isolate.run(() => _buildLyricsIndex(roots));
    if (run != _lyricsRun) return; // a newer index was started meanwhile
    _lrcTags
      ..clear()
      ..addAll(tags);
    _lyricsIndex = idx;
    _lyricsFolders = dirs;
    notifyListeners();
  }

  int _lyricsRun = 0;

  static (
    Map<String, List<LyricsCandidate>>,
    Map<String, LyricsFolder>,
    Map<String, LrcTags?>,
  )
  _buildLyricsIndex(List<String> roots) {
    final idx = <String, List<LyricsCandidate>>{};
    final dirs = <String, LyricsFolder>{};
    final tags = <String, LrcTags?>{};
    final seen = <String>{};
    for (final root in roots) {
      for (final e in _listTolerant(Directory(root))) {
        if (e is! File || !seen.add(e.path)) continue;
        final ext = p.extension(e.path).toLowerCase();
        final lyric = _lyricExts.contains(ext);
        if (!lyric && !supportedFileExtensions.contains(ext)) continue;
        final dir = p.dirname(e.path);
        final folder = dirs[dir] ??= LyricsFolder(_modified(dir) ?? 0);
        if (!lyric) {
          folder.addAudio(e.path);
          continue;
        }
        final c = LyricsCandidate(
          e.path,
          ext == '.lrc' ? tags[e.path] = LrcTags.readSync(e.path) : null,
        );
        folder.addLyrics(c);
        for (final k in c.keys) {
          (idx[k] ??= []).add(c);
        }
      }
    }
    return (idx, dirs, tags);
  }

  /// Everything under [d]; a folder that cannot be read is skipped instead of ending the listing.
  static Iterable<FileSystemEntity> _listTolerant(Directory d) sync* {
    List<FileSystemEntity> here;
    try {
      here = d.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in here) {
      yield e;
      if (e is Directory) yield* _listTolerant(e);
    }
  }

  /// [dir] as it is now: the indexed snapshot while the folder is unchanged, else listed again.
  LyricsFolder? _lyricsFolder(String dir) {
    final m = _modified(dir);
    if (m == null) return null;
    final have = _lyricsFolders[dir];
    if (have != null && have.modified == m) return have;
    final folder = LyricsFolder(m);
    try {
      for (final e in Directory(dir).listSync(followLinks: false)) {
        if (e is! File) continue;
        final ext = p.extension(e.path).toLowerCase();
        if (_lyricExts.contains(ext)) {
          folder.addLyrics(LyricsCandidate(e.path, _tagsOf(e.path)));
        } else if (supportedFileExtensions.contains(ext)) {
          folder.addAudio(e.path);
        }
      }
    } catch (_) {}
    return _lyricsFolders[dir] = folder;
  }

  LrcTags? _tagsOf(String path) => path.toLowerCase().endsWith('.lrc')
      ? _lrcTags.putIfAbsent(path, () => LrcTags.readSync(path))
      : null;

  String? _readText(String path) {
    try {
      return utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// Where lyrics for [t] would come from (without reading them), or null. The track's own folder wins over the index;
  /// ties go to a synced .lrc.
  String? lyricsSource(Track t) {
    if (t.lyrics != null && t.lyrics!.trim().isNotEmpty) return 'tag';
    if (!cfgGet('lyricsFiles', true)) return null;
    final q = LyricsQuery(t);
    LyricsCandidate? best;
    var bestScore = 0;
    void consider(LyricsCandidate c, int s) {
      if (s > bestScore ||
          (s == bestScore && s > 0 && c.synced && !best!.synced)) {
        best = c;
        bestScore = s;
      }
    }

    final dir = p.dirname(t.path);
    final folder = _lyricsFolder(dir);
    if (folder != null) {
      for (final c in folder.candidates(q)) {
        consider(
          c,
          q.score(
            c,
            sameFolder: true,
            isSibling: (k) => folder.isSibling(k, t.path, q),
          ),
        );
      }
      if (best != null) return best!.path;
    }

    final seen = <String>{};
    for (final k in q.keys) {
      for (final c in _lyricsIndex[k] ?? const <LyricsCandidate>[]) {
        if (p.dirname(c.path) == dir || !seen.add(c.path)) continue;
        consider(c, q.score(c, sameFolder: false));
      }
    }
    final found = best?.path;
    return found != null && File(found).existsSync() ? found : null;
  }

  /// Manual/embedded lyrics first, then local files. Never goes online.
  String? lyricsFor(Track t) {
    final src = lyricsSource(t);
    if (src == null) return null;
    return src == 'tag' ? t.lyrics : _readText(src);
  }

  void setLyrics(Track t, String? text) {
    t.lyrics = (text == null || text.trim().isEmpty) ? null : text;
    saveSoon();
    notifyListeners();
  }

  // ── track state ──
  void countPlay(Track t) {
    t.plays++;
    t.lastPlayed = DateTime.now().millisecondsSinceEpoch;
    saveSoon();
    notifyListeners();
  }

  /// Writes tags into the file, then updates the index. Throws on failure.
  /// Writes tags (and optionally cover art) into the file, then updates the index. Throws on failure.
  /// Album artist is written for MP3/Vorbis, disc number for MP3/MP4; formats without the field ignore it.
  Future<void> editTags(
    Track t, {
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? genre,
    int? year,
    int? trackNo,
    int? discNo,
    List<int>? coverBytes,
    String coverMime = 'image/jpeg',
    bool removeCover = false,
    bool refresh = true,
  }) async {
    updateMetadata(File(t.path), (md) {
      if (title != null) md.setTitle(title);
      if (artist != null) md.setArtist(artist);
      if (album != null) md.setAlbum(album);
      if (genre != null) md.setGenres([genre]);
      if (year != null) md.setYear(DateTime(year));
      if (trackNo != null) md.setTrackNumber(trackNo);
      if (albumArtist != null) {
        if (md is Mp3Metadata) md.bandOrOrchestra = albumArtist;
        if (md is VorbisMetadata) md.albumArtist = [albumArtist];
      }
      if (discNo != null) {
        if (md is Mp3Metadata) md.partOfSet = '$discNo';
        if (md is Mp4Metadata) md.discNumber = discNo;
      }
      if (coverBytes != null) {
        md.setPictures([
          Picture(
            Uint8List.fromList(coverBytes),
            coverMime,
            PictureType.coverFront,
          ),
        ]);
      } else if (removeCover) {
        md.setPictures([]);
      }
    });
    final st = File(t.path).statSync();
    t
      ..title = title ?? t.title
      ..artist = artist ?? t.artist
      ..album = album ?? t.album
      ..albumArtist = albumArtist ?? t.albumArtist
      ..genre = genre ?? t.genre
      ..year = year ?? t.year
      ..trackNo = trackNo ?? t.trackNo
      ..discNo = discNo ?? t.discNo
      ..mtime = st.modified.millisecondsSinceEpoch
      ..size = st.size;
    if (refresh) _afterTagEdit();
  }

  void _afterTagEdit() {
    _coverFutures.clear();
    _coverDone.clear();
    _coverKeys.clear();
    _rebuild();
    saveSoon();
    notifyListeners();
  }

  /// Applies shared album fields (and optionally a cover) to every track of an album.
  Future<void> editAlbum(
    List<Track> tracks, {
    String? album,
    String? albumArtist,
    String? genre,
    int? year,
    List<int>? coverBytes,
    String coverMime = 'image/jpeg',
    bool removeCover = false,
  }) async {
    for (final t in tracks) {
      await editTags(
        t,
        album: album,
        albumArtist: albumArtist,
        genre: genre,
        year: year,
        coverBytes: coverBytes,
        coverMime: coverMime,
        removeCover: removeCover,
        refresh: false,
      );
    }
    _afterTagEdit();
  }

  // ── queries ──
  List<Track> search(String q) {
    final toks = norm(q).split(RegExp(r'\s+')).where((s) => s.isNotEmpty);
    return tracks.where((t) {
      final hay = norm('${t.title} ${t.artist} ${t.album} ${t.genre}');
      return toks.every(hay.contains);
    }).toList();
  }

  /// Newest files first (file modification time approximates when music was added).
  List<Track> get recentlyAdded =>
      tracks.toList()..sort((a, b) => b.mtime.compareTo(a.mtime));
  List<Track> get recent =>
      (tracks.where((t) => t.lastPlayed != null).toList()
        ..sort((a, b) => b.lastPlayed!.compareTo(a.lastPlayed!)));
  List<Track> get mostPlayed =>
      (tracks.where((t) => t.plays > 0).toList()
        ..sort((a, b) => b.plays.compareTo(a.plays)));

  /// Every Last.fm entry in order, each with the library file it matches (null when there is none). The same song is
  /// listed once. A match is the title (or the title without "(From …)" / "[…]" / "- Remastered" notes) plus any of the
  /// track's artists, so tags like "A; B" and small naming differences still find the file.
  List<HistoryItem> historyItems(List<FmEntry> entries) {
    // the tracks by title (as is, and without the notes), built once for each state of the library
    final (exact, loose) = memo('historyIndex', () {
      final exact = <String, List<(Track, String)>>{};
      final loose = <String, List<(Track, String)>>{};
      for (final t in tracks) {
        final who = norm(t.artist);
        (exact[norm(t.title)] ??= []).add((t, who));
        final b = _baseTitle(t.title);
        if (b.isNotEmpty) (loose[b] ??= []).add((t, who));
      }
      return (exact, loose);
    });
    Track? find(
      Map<String, List<(Track, String)>> m,
      String key,
      String artist,
    ) {
      for (final (t, ta) in m[key] ?? const <(Track, String)>[]) {
        if (artist.isEmpty || ta.contains(artist) || artist.contains(ta)) {
          return t;
        }
      }
      return null;
    }

    final seen = <String>{};
    final out = <HistoryItem>[];
    for (final e in entries) {
      final a = norm(e.artist);
      if (!seen.add('$a\t${norm(e.title)}')) continue;
      var t = find(exact, norm(e.title), a);
      if (t == null) {
        final b = _baseTitle(e.title);
        if (b.isNotEmpty) t = find(loose, b, a);
      }
      out.add(HistoryItem(e, t));
    }
    return out;
  }

  static String _baseTitle(String s) =>
      norm(s)
          .replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), '')
          .replaceAll(RegExp(r'\s+-\s+.*$'), '')
          .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
          .trim();

  /// The artist called [name] (case and accents ignored), if the library has one.
  Group? artistNamed(String name) =>
      memo<Map<String, Group>>('artistByName', () {
        final m = <String, Group>{};
        for (final g in artists.values) {
          m.putIfAbsent(norm(g.name), () => g);
        }
        return m;
      })[norm(name)];

  /// The albums of the library by their name (case and accents ignored).
  Map<String, List<Album>> get _albumsByName =>
      memo<Map<String, List<Album>>>('albumsByName', () {
        final m = <String, List<Album>>{};
        for (final a in albums.values) {
          (m[norm(a.name)] ??= []).add(a);
        }
        return m;
      });

  /// The album called [album] by [artist] (case and accents ignored; the artist may be one of several, or empty), if the
  /// library has one.
  Album? albumOf(String artist, String album) {
    final a = norm(artist);
    for (final x in _albumsByName[norm(album)] ?? const <Album>[]) {
      final xa = norm(x.artist);
      if (a.isEmpty || xa.contains(a) || a.contains(xa)) return x;
    }
    return null;
  }

  /// The album called exactly [album] (apart from case and accents) by exactly [artist], if the library has one.
  Album? albumExactly(String artist, String album) {
    final a = norm(artist);
    for (final x in _albumsByName[norm(album)] ?? const <Album>[]) {
      if (norm(x.artist) == a) return x;
    }
    return null;
  }

  /// The genre called [name] (case and accents ignored), as the library spells it.
  String? genreNamed(String name) => memo<Map<String, String>>(
    'genreByName',
    () => {for (final g in genres.keys) norm(g): g},
  )[norm(name)];

  double get totalDuration => tracks.fold(0, (s, t) => s + t.duration);
}

/// Cover lookup for one album: the cached extraction, else the embedded picture (extracted into the cache), else a
/// folder image next to the track. Runs on a background isolate, so it captures nothing but strings.
Future<String?> _resolveCover(String trackPath, String key, String coversDir) =>
    ioPool
        .run(() => resolveCoverSync(trackPath, key, coversDir))
        .catchError((Object _) => null);

String? resolveCoverSync(String trackPath, String key, String coversDir) {
  final cached = File('$coversDir/$key.img');
  if (cached.existsSync()) return cached.path;
  try {
    final pics = readMetadata(File(trackPath), getImage: true).pictures;
    if (pics.isNotEmpty) {
      cached.writeAsBytesSync(pics.first.bytes);
      return cached.path;
    }
  } catch (_) {}
  final dir = p.dirname(trackPath);
  for (final n in _coverNames) {
    for (final e in _coverExts) {
      final f = File(p.join(dir, '$n.$e'));
      if (f.existsSync()) return f.path;
    }
  }
  return null;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'io_pool.dart';
import 'library.dart';
import 'models.dart';

/// Resolves an artist picture: local files first (artist.jpg / folder.jpg in the artist's folder),
/// then Deezer's public artist search (no API key). Results — including "not found" — are cached on disk.
class ArtistImages {
  ArtistImages(
    this.lib, {
    this.searchBase = 'https://api.deezer.com/search/artist',
  });
  final Library lib;
  final String searchBase;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);
  final Map<String, Future<File?>> _inflight = {};
  int _active = 0;
  final _waiters = <Completer<void>>[];
  static const _missTtl = Duration(days: 14);

  bool get onlineEnabled => lib.cfgGet<bool>('artistImagesOnline', true);
  Directory get _dir =>
      Directory('${lib.store.dir.path}/artists')..createSync(recursive: true);

  String _key(String name) => md5.convert(utf8.encode(norm(name))).toString();

  /// Picture for [artist], or null. [tracks] are that artist's tracks (used to find local folders).
  Future<File?> imageFor(String artist, List<Track> tracks) =>
      _inflight.putIfAbsent(
        artist,
        () => _resolve(artist, tracks).whenComplete(() {
          // keep successful results in memory; allow retry later for failures
        }),
      );

  File? localImage(String artist, List<Track> tracks) {
    final path = findLocalImage(artist, {for (final t in tracks) t.path});
    return path == null ? null : File(path);
  }

  Future<File?> _resolve(String artist, List<Track> tracks) async {
    if (artist.isEmpty || artist.startsWith('Unknown')) return null;
    // all the "is there a file" checks (dozens per artist) run off the UI thread
    final found = await _lookup(
      artist,
      [for (final t in tracks) t.path],
      _dir.path,
      _key(artist),
      _missTtl.inSeconds,
    );
    switch (found) {
      case 'miss':
        return null;
      case null:
        break;
      default:
        return File(found);
    }
    final cached = File('${_dir.path}/${_key(artist)}.img');
    final miss = File('${_dir.path}/${_key(artist)}.miss');
    if (!onlineEnabled) return null;
    await _acquire();
    try {
      final bytes = await _fetch(artist);
      if (bytes == null) {
        miss.writeAsStringSync('');
        return null;
      }
      final tmp = File('${cached.path}.tmp')..writeAsBytesSync(bytes);
      tmp.renameSync(cached.path);
      return cached;
    } catch (e) {
      debugPrint(
        'artist image for "$artist" failed: $e',
      ); // network trouble: not cached as a miss, retried next launch
      _inflight.remove(artist);
      return null;
    } finally {
      _release();
    }
  }

  Future<List<int>?> _fetch(String artist) async {
    final res = await _get(
      Uri.parse(searchBase)
          .replace(queryParameters: {'q': artist, 'limit': '5'}),
    );
    final data = (jsonDecode(utf8.decode(res)) as Map)['data'];
    if (data is! List) return null;
    for (final a in data) {
      if (a is! Map) continue;
      // exact (normalised) name match only: a wrong face is worse than a placeholder
      if (norm('${a['name']}') != norm(artist)) continue;
      final url =
          (a['picture_xl'] ?? a['picture_big'] ?? a['picture_medium'])
              as String?;
      if (url == null || url.isEmpty || url.contains('/images/artist//'))
        return null; // Deezer's "no picture" placeholder
      return _get(Uri.parse(url));
    }
    return null;
  }

  Future<List<int>> _get(Uri uri) async {
    final req = await _http.getUrl(uri);
    req.headers.set('user-agent', 'harmony/0.1');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200)
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    final b = BytesBuilder();
    await for (final c in res) {
      b.add(c);
      if (b.length > 8 * 1024 * 1024)
        throw const HttpException('image too large');
    }
    return b.takeBytes();
  }

  Future<void> _acquire() async {
    if (_active >= 2) {
      final c = Completer<void>();
      _waiters.add(c);
      await c.future;
    }
    _active++;
  }

  void _release() {
    _active--;
    if (_waiters.isNotEmpty) _waiters.removeAt(0).complete();
  }

  /// Forget cached "not found" markers and in-memory results (e.g. after toggling the setting).
  void reset() => _inflight.clear();

  void dispose() => _http.close(force: true);
}

/// Picture lookup result: a path (found), 'miss' (recently looked up online, nothing there) or null (nothing known).
Future<String?> _lookup(
  String artist,
  List<String> trackPaths,
  String dir,
  String key,
  int missTtlSeconds,
) => ioPool.run(
  () => lookupArtistImage(artist, trackPaths, dir, key, missTtlSeconds),
);

String? lookupArtistImage(
  String artist,
  List<String> trackPaths,
  String dir,
  String key,
  int missTtlSeconds,
) {
  final local = findLocalImage(artist, trackPaths);
  if (local != null) return local;
  final cached = File('$dir/$key.img');
  if (cached.existsSync()) return cached.path;
  final miss = File('$dir/$key.miss');
  if (miss.existsSync() &&
      DateTime.now().difference(miss.lastModifiedSync()).inSeconds <
          missTtlSeconds) {
    return 'miss';
  }
  return null;
}

const _localNames = ['artist', 'folder', 'band', 'photo'];
const _exts = ['.jpg', '.jpeg', '.png', '.webp'];

/// An artist picture next to the artist's tracks (artist.jpg, folder.jpg …), or null.
String? findLocalImage(String artist, Iterable<String> trackPaths) {
  final dirs = <String>{};
  for (final tp in trackPaths) {
    final album = p.dirname(tp);
    dirs.add(album);
    dirs.add(p.dirname(album)); // Artist/Album/track.mp3 → Artist/
  }
  for (final d in dirs) {
    final folderName = p.basename(d);
    // only trust the parent folder if it is named after the artist (avoid grabbing a library root image)
    final named = norm(folderName) == norm(artist);
    for (final n in [..._localNames, norm(artist), artist]) {
      for (final e in _exts) {
        final f = File(p.join(d, '$n$e'));
        if (!f.existsSync()) continue;
        final isGeneric = _localNames.contains(n) && n != 'artist';
        // "artist.jpg" is unambiguous; "folder.jpg" etc. only count in a folder named after the artist
        if (n == 'artist' || named || !isGeneric) return f.path;
      }
    }
  }
  return null;
}

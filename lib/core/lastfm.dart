import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'library.dart';
import 'models.dart';

class LastFmException implements Exception {
  LastFmException(this.code, this.message);
  final int code;
  final String message;
  @override
  String toString() => 'Last.fm error $code: $message';
}

/// One entry of the user's Last.fm history: a scrobble (with when it was played), or a top track (with its play count).
/// Everything Last.fm sends for it is kept: album, cover picture, length.
class FmEntry {
  const FmEntry(
    this.artist,
    this.title, {
    this.album = '',
    this.playcount,
    this.playedAt,
    this.image,
    this.duration,
    this.nowPlaying = false,
  });
  final String artist, title, album;
  final int? playcount;

  /// Unix seconds of the scrobble.
  final int? playedAt;

  /// Cover picture URL on Last.fm's servers (null when it only has its grey placeholder).
  final String? image;

  /// Length in seconds, when Last.fm knows it.
  final int? duration;

  /// Last.fm said this is playing right now (on any device). Not stored: after a restart it is just a time.
  final bool nowPlaying;

  /// The same entry, dated [at] (Last.fm gives a now-playing track no timestamp).
  FmEntry stamped(DateTime at) => FmEntry(
    artist,
    title,
    album: album,
    playcount: playcount,
    playedAt: at.millisecondsSinceEpoch ~/ 1000,
    image: image,
    duration: duration,
    nowPlaying: nowPlaying,
  );

  Map<String, dynamic> toJson() => {
    'artist': artist,
    'title': title,
    'album': album,
    'playcount': playcount,
    'playedAt': playedAt,
    'image': image,
    'duration': duration,
  };
  factory FmEntry.fromJson(Map<String, dynamic> j) => FmEntry(
    j['artist'] as String? ?? '',
    j['title'] as String? ?? '',
    album: j['album'] as String? ?? '',
    playcount: j['playcount'] as int?,
    playedAt: j['playedAt'] as int?,
    image: j['image'] as String?,
    duration: j['duration'] as int?,
  );
}

class PendingScrobble {
  PendingScrobble(
    this.artist,
    this.track,
    this.album,
    this.timestamp,
    this.duration,
  );
  final String artist, track, album;
  final int timestamp, duration;
  Map<String, dynamic> toJson() => {
    'artist': artist,
    'track': track,
    'album': album,
    'timestamp': timestamp,
    'duration': duration,
  };
  factory PendingScrobble.fromJson(Map<String, dynamic> j) => PendingScrobble(
    j['artist'],
    j['track'],
    j['album'] ?? '',
    j['timestamp'],
    j['duration'] ?? 0,
  );
}

/// Last.fm client: desktop auth flow, now-playing, scrobbling with an offline retry queue.
/// The user supplies their own API key + shared secret (https://www.last.fm/api/account/create).
class LastFm extends ChangeNotifier {
  LastFm(
    this.lib, {
    this.baseUrl = 'https://ws.audioscrobbler.com/2.0/',
    this.authBase = 'https://www.last.fm/api/auth/',
  });
  final Library lib;
  final String baseUrl, authBase;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  String get apiKey => lib.cfgGet<String>('lastfm.apiKey', '');
  String get secret => lib.cfgGet<String>('lastfm.secret', '');
  String get sessionKey => lib.cfgGet<String>('lastfm.session', '');
  String get username => lib.cfgGet<String>('lastfm.user', '');
  bool get hasKeys => apiKey.isNotEmpty && secret.isNotEmpty;
  bool get connected => hasKeys && sessionKey.isNotEmpty;
  bool get enabled => lib.cfgGet<bool>('lastfm.enabled', true);
  String? lastError;
  bool _flushing = false;

  // ── history (Recently played / Most played come from Last.fm when enabled) ──
  /// Newest first, one entry per scrobble (duplicates included).
  List<FmEntry> recent = const [];

  /// Most played first.
  List<FmEntry> top = const [];

  /// When [recent] / [top] were fetched ([top] is skipped by quick refreshes of the recent list).
  DateTime? historyAt, topAt;
  bool loadingHistory = false;
  bool get useHistory => lib.cfgGet<bool>('lastfm.history', true);
  void setUseHistory(bool v) {
    lib.cfgSet('lastfm.history', v, notify: false);
    notifyListeners();
    if (v) unawaited(refreshHistory());
  }

  bool get historyActive => useHistory && connected && username.isNotEmpty;

  Future<void> loadCachedHistory() async {
    final j = await lib.store.read('lastfm_history');
    if (j is! Map) return;
    List<FmEntry> read(Object? l) => [
      for (final e in (l as List? ?? const []))
        FmEntry.fromJson(Map<String, dynamic>.from(e as Map)),
    ];
    recent = read(j['recent']);
    top = read(j['top']);
    final at = j['at'], tAt = j['topAt'];
    if (at is int) historyAt = DateTime.fromMillisecondsSinceEpoch(at);
    topAt = tAt is int
        ? DateTime.fromMillisecondsSinceEpoch(tAt)
        : historyAt; // older cache files have one time for both
    notifyListeners();
  }

  /// Reloads the history if it is older than [maxAge] (default 5 minutes). [recentOnly] checks, and reloads, just the
  /// recently played list (the Recently played page uses it with a short [maxAge] so "3 min ago" stays true).
  Future<void> refreshHistoryIfStale({
    Duration maxAge = const Duration(minutes: 5),
    bool recentOnly = false,
  }) {
    final at = recentOnly ? historyAt : topAt;
    if (at != null && DateTime.now().difference(at) < maxAge) {
      return Future.value();
    }
    return refreshHistory(recentOnly: recentOnly);
  }

  Future<void> refreshHistory({bool recentOnly = false}) async {
    if (!historyActive || loadingHistory) return;
    loadingHistory = true;
    notifyListeners();
    try {
      final r = await _pages(
        'user.getRecentTracks',
        {'extended': '0'},
        (j) => (j['recenttracks'] as Map?)?['track'],
        (t) => FmEntry(
          _text(t['artist']),
          '${t['name'] ?? ''}',
          album: _text(t['album']),
          playedAt: _secs((t['date'] as Map?)?['uts']),
          image: _image(t['image']),
          nowPlaying: (t['@attr'] as Map?)?['nowplaying'] == 'true',
        ),
        maxPages: 5,
      );
      final t = recentOnly
          ? null
          : await _pages(
              'user.getTopTracks',
              {'period': 'overall'},
              (j) => (j['toptracks'] as Map?)?['track'],
              (t) => FmEntry(
                _text(t['artist']),
                '${t['name'] ?? ''}',
                playcount: int.tryParse('${t['playcount'] ?? ''}'),
                duration: _secs(t['duration']),
                image: _image(t['image']),
              ),
              maxPages: 5,
            );
      final at = DateTime.now();
      recent = [for (final e in r) e.nowPlaying ? e.stamped(at) : e];
      historyAt = at;
      if (t != null) {
        top = t;
        topAt = at;
      }
      lastError = null;
      await lib.store.write('lastfm_history', {
        'at': historyAt!.millisecondsSinceEpoch,
        if (topAt != null) 'topAt': topAt!.millisecondsSinceEpoch,
        'recent': [for (final e in recent) e.toJson()],
        'top': [for (final e in top) e.toJson()],
      });
    } on Object catch (e) {
      _noteError(e);
    } finally {
      loadingHistory = false;
      notifyListeners();
    }
  }

  /// Last.fm's grey star, sent when it has no picture.
  static const _placeholderImage = '2a96cbd8b46e442fc41c2b86b821562f';

  /// Picks a cover from Last.fm's list of {"#text": url, "size": …}: "large" (174 px) when there, else the biggest.
  static String? _image(Object? v) {
    if (v is! List) return null;
    String? any, large;
    for (final i in v) {
      if (i is! Map) continue;
      final u = '${i['#text'] ?? ''}';
      if (u.isEmpty || u.contains(_placeholderImage)) continue;
      any = u;
      if (i['size'] == 'large') large = u;
    }
    return large ?? any;
  }

  static int? _secs(Object? v) {
    final n = int.tryParse('${v ?? ''}');
    return n != null && n > 0 ? n : null;
  }

  /// Artist/album come as a plain string, or as {"#text": …} / {"name": …}.
  static String _text(Object? v) => v is Map
      ? '${v['#text'] ?? v['name'] ?? ''}'
      : v == null
      ? ''
      : '$v';

  Future<List<FmEntry>> _pages(
    String method,
    Map<String, String> extra,
    Object? Function(Map<String, dynamic>) tracks,
    FmEntry? Function(Map<String, dynamic>) entry, {
    int maxPages = 5,
  }) async {
    final out = <FmEntry>[];
    for (var page = 1; page <= maxPages; page++) {
      final j = await _call(method, {
        'user': username,
        'limit': '200',
        'page': '$page',
        ...extra,
      }, signed: false);
      var list = tracks(j);
      if (list is Map) list = [list]; // a single track comes back as an object
      if (list is! List || list.isEmpty) break;
      for (final t in list) {
        final e = entry(Map<String, dynamic>.from(t as Map));
        if (e != null && e.title.isNotEmpty) out.add(e);
      }
      final attr = (j.values.first as Map?)?['@attr'] as Map?;
      final total = int.tryParse('${attr?['totalPages'] ?? ''}') ?? page;
      if (page >= total) break;
    }
    return out;
  }

  List<PendingScrobble> get queue => [
    for (final j in lib.cfgGet<List>('lastfm.queue', const []))
      PendingScrobble.fromJson(Map<String, dynamic>.from(j)),
  ];

  /// Removes the first [n] queued items. Re-reads the queue because new scrobbles may have been appended mid-flush.
  void _dropSent(int n) {
    final cur = queue;
    _saveQueue(cur.sublist(n.clamp(0, cur.length)));
  }

  void _saveQueue(List<PendingScrobble> q) => lib.cfgSet('lastfm.queue', [
    for (final s in q.take(500)) s.toJson(),
  ], notify: false);

  void setKeys(String key, String sec) {
    lib.cfgSet('lastfm.apiKey', key.trim(), notify: false);
    lib.cfgSet('lastfm.secret', sec.trim(), notify: false);
    notifyListeners();
  }

  void setEnabled(bool v) {
    lib.cfgSet('lastfm.enabled', v, notify: false);
    notifyListeners();
  }

  /// api_sig: md5 of all params (except `format`/`callback`) sorted by name as name+value, plus the secret.
  static String sign(Map<String, String> params, String secret) {
    final keys =
        params.keys.where((k) => k != 'format' && k != 'callback').toList()
          ..sort();
    final sb = StringBuffer();
    for (final k in keys) {
      sb
        ..write(k)
        ..write(params[k]);
    }
    sb.write(secret);
    return md5.convert(utf8.encode(sb.toString())).toString();
  }

  Future<Map<String, dynamic>> _call(
    String method,
    Map<String, String> extra, {
    bool post = false,
    bool signed = true,
  }) async {
    final params = {'method': method, 'api_key': apiKey, ...extra};
    if (signed) params['api_sig'] = sign(params, secret);
    params['format'] = 'json';
    var status = 0;
    final body = params.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
    Future<String> send() async {
      final HttpClientRequest req = post
          ? await _http.postUrl(Uri.parse(baseUrl))
          : await _http.getUrl(Uri.parse('$baseUrl?$body'));
      req.headers.set(
        'user-agent',
        'harmony/0.1',
      ); // headers must be set before the body is written
      if (post) {
        req.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        req.add(utf8.encode(body));
      }
      final res = await req.close().timeout(const Duration(seconds: 15));
      status = res.statusCode;
      return res.transform(utf8.decoder).join();
    }

    String text;
    try {
      text = await send();
    } on HttpException {
      text = await send(); // a pooled keep-alive connection can be stale after the server restarted
    } on SocketException catch (e) {
      if (e.osError?.errorCode == 111) rethrow; // refused: genuinely offline
      text = await send();
    }
    Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      throw LastFmException(-1, 'Bad response (HTTP $status)');
    }
    if (json['error'] != null)
      throw LastFmException(json['error'] as int, '${json['message']}');
    return json;
  }

  // ── auth (desktop flow: token → user authorises in browser → session) ──
  Future<String> getToken() async =>
      (await _call('auth.getToken', {}))['token'] as String;
  String authUrl(String token) =>
      '$authBase?api_key=${Uri.encodeQueryComponent(apiKey)}&token=${Uri.encodeQueryComponent(token)}';

  Future<void> completeAuth(String token) async {
    final json = await _call('auth.getSession', {'token': token});
    final s = json['session'] as Map<String, dynamic>;
    lib.cfgSet('lastfm.session', s['key'] as String, notify: false);
    lib.cfgSet('lastfm.user', s['name'] as String, notify: false);
    lastError = null;
    notifyListeners();
    unawaited(flush());
  }

  void disconnect() {
    recent = top = const [];
    historyAt = topAt = null;
    lib.cfgSet('lastfm.session', '', notify: false);
    lib.cfgSet('lastfm.user', '', notify: false);
    lastError = null;
    notifyListeners();
  }

  // ── scrobbling ──
  bool _eligible(Track t) => enabled && connected && t.duration > 30;

  Future<void> nowPlaying(Track t) async {
    if (!enabled || !connected) return;
    try {
      await _call('track.updateNowPlaying', {
        'artist': t.artist,
        'track': t.title,
        if (t.album.isNotEmpty) 'album': t.album,
        if (t.duration > 0) 'duration': '${t.duration.round()}',
        'sk': sessionKey,
      }, post: true);
    } on Object catch (e) {
      _noteError(e); // now-playing is best effort; never queued
    }
  }

  /// Call when a track passed the scrobble point (half its length or 4 minutes, whichever first).
  Future<void> scrobble(Track t, int startedAtEpoch) async {
    if (!_eligible(t)) return;
    final q = queue
      ..add(
        PendingScrobble(
          t.artist,
          t.title,
          t.album,
          startedAtEpoch,
          t.duration.round(),
        ),
      );
    _saveQueue(q);
    await flush();
  }

  /// Sends queued scrobbles in batches of up to 50. Network errors keep them for later; permanent errors drop the bad batch.
  Future<void> flush() {
    // Chain flushes so each call completes only after everything queued before it was attempted.
    final f = (_inflight ?? Future<void>.value()).then((_) => _flushOnce());
    _inflight = f;
    return f;
  }

  Future<void>? _inflight;

  Future<void> _flushOnce() async {
    if (_flushing || !connected) return;
    _flushing = true;
    try {
      while (true) {
        final q = queue;
        if (q.isEmpty) break;
        final batch = q.take(50).toList();
        final p = <String, String>{'sk': sessionKey};
        for (var i = 0; i < batch.length; i++) {
          p['artist[$i]'] = batch[i].artist;
          p['track[$i]'] = batch[i].track;
          p['timestamp[$i]'] = '${batch[i].timestamp}';
          if (batch[i].album.isNotEmpty) p['album[$i]'] = batch[i].album;
          if (batch[i].duration > 0) p['duration[$i]'] = '${batch[i].duration}';
        }
        try {
          await _call('track.scrobble', p, post: true);
          _dropSent(batch.length);
          lastError = null;
        } on LastFmException catch (e) {
          _noteError(e);
          if (e.code == 9)
            break; // session invalid: keep queue, user must reconnect
          if (e.code == 11 || e.code == 16 || e.code == 29 || e.code == -1)
            break; // service trouble / rate limit: retry later
          _dropSent(
            batch.length,
          ); // invalid params etc.: drop this batch so it can't wedge the queue
        } on Object catch (e) {
          _noteError(e);
          break; // offline
        }
      }
    } finally {
      _flushing = false;
      notifyListeners();
    }
  }

  void _noteError(Object e) {
    lastError = '$e';
    debugPrint('Last.fm: $e');
    if (e is LastFmException && e.code == 9) {
      lib.cfgSet('lastfm.session', '', notify: false); // session revoked
    }
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed)
      super.notifyListeners(); // background requests can finish after dispose
  }

  @override
  void dispose() {
    _disposed = true;
    _http.close(force: true);
    super.dispose();
  }
}

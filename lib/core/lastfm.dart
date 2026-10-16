import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'io_pool.dart';
import 'lastfm_data.dart';
import 'library.dart';
import 'models.dart';

class LastFmException implements Exception {
  LastFmException(this.code, this.message);
  final int code;
  final String message;
  @override
  String toString() => 'Last.fm error $code: $message';
}

/// Failures that pass: Last.fm's own operation failed (8), service offline (11), temporarily unavailable (16) and rate
/// limit (29), a reply that is not an answer at all (-1: its servers now and then send an HTTP 502 or 503) and a request
/// that took too long.
bool isMomentary(Object e) =>
    e is TimeoutException ||
    (e is LastFmException && const {-1, 8, 11, 16, 29}.contains(e.code));

/// Runs [f], and runs it again (after [wait], then twice as long) when Last.fm failed for a moment, up to [tries] times in
/// all. Anything else, or the last failure, is thrown. [stop] says to give up at once.
Future<T> retryMomentary<T>(
  Future<T> Function() f, {
  Duration wait = const Duration(seconds: 1),
  int tries = 3,
  bool Function()? stop,
}) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await f();
    } on Object catch (e) {
      if (!isMomentary(e) || attempt >= tries || (stop?.call() ?? false)) {
        rethrow;
      }
      await Future<void>.delayed(wait * attempt);
    }
  }
}

/// Last.fm's reply as JSON.
Object? _readJson(Uint8List bytes) => jsonDecode(utf8.decode(bytes));

/// The same on a background isolate (see [LastFm._bigReply]). A function of its own, so that the job takes nothing with it
/// but the bytes: a closure made inside a method would take the client (and its sockets) along, which cannot be sent.
Future<Object?> _readJsonAway(Uint8List bytes) =>
    ioPool.run(() => _readJson(bytes));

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
          fmText(t['artist']),
          '${t['name'] ?? ''}',
          album: fmText(t['album']),
          playedAt: fmSecs((t['date'] as Map?)?['uts']),
          image: fmImage(t['image']),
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
                fmText(t['artist']),
                '${t['name'] ?? ''}',
                playcount: int.tryParse('${t['playcount'] ?? ''}'),
                duration: fmSecs(t['duration']),
                image: fmImage(t['image']),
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

  // ── profile statistics, charts, tags and details (read-only) ──
  /// Totals of the connected user's profile. Cached on disk, so Settings has them before the network answers.
  FmUserStats? stats;
  bool loadingStats = false;

  /// Why the last [refreshStats] failed (null: it did not). Kept apart from [lastError]: a missing figure is not a problem
  /// with scrobbling.
  String? statsError;

  Future<void> loadCachedStats() async {
    final j = await lib.store.read('lastfm_stats');
    if (j is! Map || j['stats'] is! Map || username.isEmpty) return;
    if (j['user'] != username) return;
    stats = FmUserStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map));
    notifyListeners();
  }

  Future<void> refreshStatsIfStale({
    Duration maxAge = const Duration(minutes: 10),
  }) {
    final at = stats?.at;
    if (at != null && DateTime.now().difference(at) < maxAge) {
      return Future.value();
    }
    return refreshStats();
  }

  Future<void> refreshStats() async {
    if (!connected || loadingStats) return;
    final user = username;
    loadingStats = true;
    statsError = null;
    notifyListeners();
    try {
      final s = await fetchUserStats();
      if (user != username) return; // disconnected or another account meanwhile
      stats = s;
      await lib.store.write('lastfm_stats', {
        'user': user,
        'stats': s.toJson(),
      });
    } on Object catch (e) {
      statsError = e is LastFmException ? e.message : '$e';
      debugPrint('Last.fm: $e');
    } finally {
      loadingStats = false;
      notifyListeners();
    }
  }

  String _user() {
    if (username.isEmpty) throw LastFmException(-2, 'Not connected to Last.fm');
    return username;
  }

  Future<FmUserStats> fetchUserStats() async {
    final j = await _call('user.getInfo', {'user': _user()}, signed: false);
    final u = j['user'];
    if (u is! Map) throw LastFmException(6, 'User not found');
    return FmUserStats.parse(Map<String, dynamic>.from(u));
  }

  static String _chartMethod(ChartKind kind, {required bool weekly}) {
    final k = switch (kind) {
      ChartKind.artists => 'Artist',
      ChartKind.albums => 'Album',
      ChartKind.tracks => 'Track',
    };
    return weekly ? 'user.getWeekly${k}Chart' : 'user.getTop${k}s';
  }

  /// The [limit] most played artists, albums or tracks of [period], most played first, and how many there are in all.
  Future<ChartList> topChart(
    ChartKind kind,
    ChartPeriod period, {
    int limit = 100,
  }) async {
    final j = await _call(_chartMethod(kind, weekly: false), {
      'user': _user(),
      'period': period.apiName,
      'limit': '$limit',
    }, signed: false);
    final rows = parseChart(kind, j);
    return ChartList(rows, parseChartTotal(kind, j) ?? rows.length);
  }

  /// Everything played between [from] and [to] (Unix seconds), most played first. Not paged: Last.fm sends the lot, which
  /// for a year can be thousands of entries, so it gets longer than other calls.
  Future<List<ChartRow>> rangeChart(ChartKind kind, int from, int to) async =>
      parseChart(
        kind,
        await _call(
          _chartMethod(kind, weekly: true),
          {'user': _user(), 'from': '$from', 'to': '$to'},
          signed: false,
          bulk: true,
          timeout: const Duration(seconds: 45),
        ),
      );

  /// The whole chart of a named [period], not just the top: user.getTop* a thousand entries to a page, up to [maxPages]
  /// pages. The first page says how many there are; the others are asked for three at a time. [onProgress] hears the pages
  /// done of the pages there are.
  Future<ChartList> topChartAll(
    ChartKind kind,
    ChartPeriod period, {
    int maxPages = 40,
    void Function(int done, int pages)? onProgress,
  }) async {
    final user = _user();
    Future<Map<String, dynamic>> page(int n) => _call(
      _chartMethod(kind, weekly: false),
      {
        'user': user,
        'period': period.apiName,
        'limit': '$weeklyChartCap',
        'page': '$n',
      },
      signed: false,
      bulk: true,
      timeout: const Duration(seconds: 60),
    );
    final first = await page(1);
    final box = first['top${_item(kind)}s'];
    final attr = box is Map ? box['@attr'] as Map? : null;
    final total = fmInt(attr?['total']) ?? 0;
    final pages = (fmInt(attr?['totalPages']) ?? 1).clamp(1, maxPages);
    final parts = List<List<ChartRow>>.filled(pages, const []);
    parts[0] = parseChart(kind, first);
    var done = 1, next = 2, failed = false;
    onProgress?.call(done, pages);
    Future<void> worker() async {
      while (!failed && next <= pages) {
        final n = next++;
        try {
          parts[n - 1] = parseChart(kind, await page(n));
          onProgress?.call(++done, pages);
        } on Object {
          failed = true;
          rethrow;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    final rows = [for (final p in parts) ...p];
    return ChartList(rows, total == 0 ? rows.length : total);
  }

  static String _item(ChartKind kind) => switch (kind) {
    ChartKind.artists => 'artist',
    ChartKind.albums => 'album',
    ChartKind.tracks => 'track',
  };

  /// Everything played between [from] and [to] (Unix seconds), however much it is. Last.fm cuts a reply to the top
  /// [weeklyChartCap], so a range with more entries than that is asked for in halves (and those in halves, if need be)
  /// and the parts are added up. At most three requests run at a time, and a range that would take more than [maxRequests]
  /// fails (error -4) instead of going on for ever.
  Future<List<ChartRow>> fullChart(
    ChartKind kind,
    int from,
    int to, {
    bool Function()? cancelled,
    int maxRequests = 400,
  }) async {
    final user = _user();
    final pieces = <List<ChartRow>>[];
    var running = 0, asked = 0;
    final waiting = <Completer<void>>[];
    Future<void> enter() async {
      if (running < 3) {
        running++;
        return;
      }
      final c = Completer<void>();
      waiting.add(c);
      await c.future;
    }

    void leave() {
      if (waiting.isEmpty) {
        running--;
      } else {
        waiting.removeAt(0).complete();
      }
    }

    Future<void> part(int a, int b) async {
      if (cancelled?.call() ?? false) throw LastFmException(-3, 'Cancelled');
      if (++asked > maxRequests) {
        throw LastFmException(-4, 'Too many requests for this range');
      }
      await enter();
      List<ChartRow> rows;
      try {
        rows = parseChart(
          kind,
          await _call(
            _chartMethod(kind, weekly: true),
            {'user': user, 'from': '$a', 'to': '$b'},
            signed: false,
            bulk: true,
            timeout: const Duration(seconds: 60),
          ),
        );
      } finally {
        leave();
      }
      if (rows.length < weeklyChartCap || b - a <= 86400) {
        pieces.add(rows);
        return;
      }
      final mid = a + (b - a) ~/ 2;
      await Future.wait([part(a, mid), part(mid, b)]);
    }

    await part(from, to);
    return mergeCharts(kind, pieces);
  }

  /// How many scrobbles fall between [from] and [to] (Unix seconds; one cheap request: a page of one, and its total).
  Future<int> scrobblesIn(int from, int to) async {
    final j = await _call(
      'user.getRecentTracks',
      {'user': _user(), 'from': '$from', 'to': '$to', 'limit': '1'},
      signed: false,
      bulk: true,
    );
    final attr = (j['recenttracks'] as Map?)?['@attr'] as Map?;
    return fmInt(attr?['total']) ?? 0;
  }

  Future<int> scrobblesBetween(DateTime from, DateTime to) => scrobblesIn(
    from.millisecondsSinceEpoch ~/ 1000,
    to.millisecondsSinceEpoch ~/ 1000,
  );

  /// Scrobbles per time slice of [span] (see [ChartSpan.slices]); the slices are counted three at a time, which Last.fm's
  /// rate limit allows. The period before is counted too, with one more request, unless that fails or there is none. With
  /// [compare] the slices of the period before are counted as well, one for each, which is what a bar chart that sets the
  /// two periods side by side needs.
  Future<ScrobbleGraph> scrobbleGraph(
    ChartSpan span, {
    DateTime? now,
    bool compare = false,
  }) async {
    final at = now ?? DateTime.now();
    DateTime? since;
    if (span.period == ChartPeriod.overall) {
      final reg = (stats ?? await fetchUserStats()).registered;
      if (reg != null) since = DateTime.fromMillisecondsSinceEpoch(reg * 1000);
    }
    final slices = span.slices(at, since: since);
    final back = compare ? span.previousSlices(at, since: since) : null;
    final counts = List<int>.filled(slices.length, 0);
    final backCounts = List<int>.filled(back?.length ?? 0, 0);
    var next = 0, failed = false;
    final jobs = slices.length + backCounts.length;
    Future<void> worker() async {
      while (!failed && next < jobs) {
        final i = next++;
        try {
          if (i < slices.length) {
            counts[i] = await scrobblesBetween(slices[i].$1, slices[i].$2);
          } else {
            final b = back![i - slices.length];
            backCounts[i - slices.length] = await scrobblesBetween(b.$1, b.$2);
          }
        } on Object {
          failed = true;
          rethrow;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    int? before;
    if (back != null) {
      before = backCounts.fold<int>(0, (s, n) => s + n);
    } else {
      final prev = span.previous(at);
      if (prev != null) {
        try {
          before = await scrobblesIn(prev.$1, prev.$2);
        } on Object catch (e) {
          debugPrint('Last.fm: no count for the period before: $e');
        }
      }
    }
    return ScrobbleGraph(
      [
        for (var i = 0; i < slices.length; i++)
          GraphBar(slices[i].$1, slices[i].$2, counts[i]),
      ],
      DateTime.now(),
      previousTotal: before,
      previous: back == null ? null : backCounts,
    );
  }

  /// The tags of an artist, each with how strongly it is tied to it (0 to 100).
  Future<List<FmTag>> artistTags(String artist) async => parseTopTags(
    await _call(
      'artist.getTopTags',
      {'artist': artist, 'autocorrect': '1'},
      signed: false,
      bulk: true,
    ),
  );

  /// The scrobble made first between [from] and [to] (Unix seconds), or null when there is none: the last page of a
  /// page-size-one listing, which Last.fm sorts newest first. With the number of scrobbles in the range ([total]) at hand,
  /// that is not asked for again.
  Future<FmEntry?> firstScrobble(int from, int to, {int? total}) async {
    total ??= await scrobblesIn(from, to);
    if (total == 0) return null;
    final j = await _call(
      'user.getRecentTracks',
      {
        'user': _user(),
        'from': '$from',
        'to': '$to',
        'limit': '1',
        'page': '$total',
      },
      signed: false,
      bulk: true,
    );
    for (final t in fmMaps((j['recenttracks'] as Map?)?['track'])) {
      if ((t['@attr'] as Map?)?['nowplaying'] == 'true') continue;
      return FmEntry(
        fmText(t['artist']),
        '${t['name'] ?? ''}',
        album: fmText(t['album']),
        playedAt: fmSecs((t['date'] as Map?)?['uts']),
        image: fmImage(t['image']),
      );
    }
    return null;
  }

  /// How many tracks the user loved between [from] and [to] (Unix seconds). Loved tracks come newest first, so it reads
  /// pages until it is past [from]; all time is the total Last.fm states.
  Future<int> lovedBetween(int from, int to, {bool all = false}) async {
    var n = 0;
    for (var page = 1; page <= 25; page++) {
      final j = await _call(
        'user.getLovedTracks',
        {'user': _user(), 'limit': '200', 'page': '$page'},
        signed: false,
        bulk: true,
      );
      final box = j['lovedtracks'] as Map?;
      final tracks = fmMaps(box?['track']);
      if (all) return fmInt((box?['@attr'] as Map?)?['total']) ?? tracks.length;
      var pastFrom = false;
      for (final t in tracks) {
        final at = fmInt((t['date'] as Map?)?['uts']) ?? 0;
        if (at < from) {
          pastFrom = true;
          break;
        }
        if (at < to) n++;
      }
      final pages = fmInt((box?['@attr'] as Map?)?['totalPages']) ?? 1;
      if (pastFrom || page >= pages) break;
    }
    return n;
  }

  /// How long a track is on average (seconds): the plays-weighted mean of the lengths Last.fm knows in the user's top 200
  /// tracks of all time. Null when it knows none. Remembered, as it hardly changes.
  Future<double?> averageTrackSeconds() async {
    if (_avgSeconds != null) return _avgSeconds;
    final j = await _call(
      'user.getTopTracks',
      {'user': _user(), 'period': 'overall', 'limit': '200'},
      signed: false,
      bulk: true,
    );
    var plays = 0, secs = 0.0;
    for (final t in fmMaps((j['toptracks'] as Map?)?['track'])) {
      final d = fmSecs(t['duration']), n = fmInt(t['playcount']) ?? 0;
      if (d == null || n <= 0) continue;
      plays += n;
      secs += d * n;
    }
    return _avgSeconds = plays == 0 ? null : secs / plays;
  }

  double? _avgSeconds;

  /// Reads every scrobble between [start] and [end] (Unix seconds), 200 to a page and three pages at a time, and counts
  /// when they were made. [onProgress] hears how many pages are done of how many; [cancelled] stops it early (it then
  /// throws). A page Last.fm fails on for a moment (see [isMomentary]) is tried again a few times.
  Future<ScanResult> scanScrobbles(
    int start,
    int end, {
    void Function(int done, int pages)? onProgress,
    bool Function()? cancelled,
    Duration retryAfter = const Duration(seconds: 2),
  }) async {
    final user = _user();
    final b = ScanBuilder();
    Future<int> read(int n) async {
      // a page Last.fm fails on for a moment (too busy, an HTTP 503, "operation failed") is tried again a few times
      final j = await retryMomentary(
        () => _call(
          'user.getRecentTracks',
          {
            'user': user,
            'from': '$start',
            'to': '$end',
            'limit': '200',
            'page': '$n',
          },
          signed: false,
          bulk: true,
          timeout: const Duration(seconds: 30),
        ),
        wait: retryAfter,
        tries: 5,
        stop: cancelled,
      );
      final box = j['recenttracks'] as Map?;
      for (final t in fmMaps(box?['track'])) {
        if ((t['@attr'] as Map?)?['nowplaying'] == 'true') continue;
        final ts = fmInt((t['date'] as Map?)?['uts']);
        if (ts != null) b.add(ts);
      }
      return fmInt((box?['@attr'] as Map?)?['totalPages']) ?? 1;
    }

    final pages = await read(1);
    var done = 1, next = 2, failed = false;
    onProgress?.call(done, pages);
    Future<void> worker() async {
      while (!failed && next <= pages && !(cancelled?.call() ?? false)) {
        final n = next++;
        try {
          await read(n);
          onProgress?.call(++done, pages);
        } on Object {
          failed = true;
          rethrow;
        }
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    if (cancelled?.call() ?? false) throw LastFmException(-3, 'Cancelled');
    return b.build();
  }

  Map<String, dynamic> _info(Map<String, dynamic> reply, String key) {
    final v = reply[key];
    if (v is! Map) throw LastFmException(6, 'Not found on Last.fm');
    return Map<String, dynamic>.from(v);
  }

  /// Details of a track. With a connected user they include how often that user played it and whether they love it.
  Future<FmDetails> trackDetails(String artist, String track) =>
      _trackInfo(artist, track);

  Future<FmDetails> _trackInfo(
    String artist,
    String track, {
    bool bulk = false,
  }) async => FmDetails.parseTrack(
    _info(
      await _call(
        'track.getInfo',
        {
          'artist': artist,
          'track': track,
          'autocorrect': '1',
          if (username.isNotEmpty) 'username': username,
        },
        signed: false,
        bulk: bulk,
      ),
      'track',
    ),
  );

  final Map<String, Future<String?>> _trackCovers = {};
  int _coversBusy = 0;
  final _coversWaiting = <Completer<void>>[];

  /// The picture of the album a track is on, as Last.fm names it in track.getInfo (the top-track lists carry no pictures).
  /// Asked three at a time, kept for the session; null when Last.fm has none or could not say. [cancelled] says the asker
  /// has gone, so a request still waiting its turn is dropped.
  Future<String?> trackCover(
    String artist,
    String track, {
    bool Function()? cancelled,
  }) {
    final key = '${artist.toLowerCase()}\t${track.toLowerCase()}';
    return _trackCovers.putIfAbsent(key, () async {
      while (_coversBusy >= 3) {
        final turn = Completer<void>();
        _coversWaiting.add(turn);
        await turn.future;
      }
      if (cancelled?.call() ?? false) {
        _trackCovers.remove(key);
        _nextCover();
        return null;
      }
      _coversBusy++;
      try {
        return (await _trackInfo(artist, track, bulk: true)).image;
      } on Object {
        _trackCovers.remove(key); // not remembered: it is asked again next time
        return null;
      } finally {
        _coversBusy--;
        _nextCover();
      }
    });
  }

  void _nextCover() {
    if (_coversWaiting.isNotEmpty) _coversWaiting.removeAt(0).complete();
  }

  Future<FmDetails> artistDetails(String artist) async => FmDetails.parseArtist(
    _info(
      await _call('artist.getInfo', {
        'artist': artist,
        'autocorrect': '1',
        if (username.isNotEmpty) 'username': username,
      }, signed: false),
      'artist',
    ),
  );

  Future<FmDetails> albumDetails(String artist, String album) async =>
      FmDetails.parseAlbum(
        _info(
          await _call('album.getInfo', {
            'artist': artist,
            'album': album,
            'autocorrect': '1',
            if (username.isNotEmpty) 'username': username,
          }, signed: false),
          'album',
        ),
      );

  /// The most played tracks of an artist on Last.fm, most played first.
  Future<List<FmItem>> artistTopTracks(String artist, {int limit = 50}) async =>
      parseFmItems(
        await _call('artist.getTopTracks', {
          'artist': artist,
          'limit': '$limit',
          'autocorrect': '1',
        }, signed: false),
        'toptracks',
        'track',
      );

  /// The most played albums of an artist on Last.fm, most played first.
  Future<List<FmItem>> artistTopAlbums(String artist, {int limit = 50}) async =>
      parseFmItems(
        await _call('artist.getTopAlbums', {
          'artist': artist,
          'limit': '$limit',
          'autocorrect': '1',
        }, signed: false),
        'topalbums',
        'album',
      );

  /// Artists like [artist], the most alike first.
  Future<List<FmItem>> similarArtists(String artist, {int limit = 50}) async =>
      parseFmItems(
        await _call('artist.getSimilar', {
          'artist': artist,
          'limit': '$limit',
          'autocorrect': '1',
        }, signed: false),
        'similarartists',
        'artist',
      );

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

  /// Requests of the bulk kind (see [_call]) that are on their way at once, over everything the app asks of Last.fm: the
  /// report, a scan and the charts each ask three at a time on their own, and together that would be a burst the service
  /// answers with its rate limit.
  static const _maxBulk = 5;
  int _bulkBusy = 0;
  final _bulkWaiting = <Completer<void>>[];

  Future<void> _bulkEnter() async {
    if (_bulkBusy < _maxBulk) {
      _bulkBusy++;
      return;
    }
    final turn = Completer<void>();
    _bulkWaiting.add(turn);
    await turn.future; // the place is handed over, still counted
  }

  void _bulkLeave() {
    if (_bulkWaiting.isEmpty) {
      _bulkBusy--;
    } else {
      _bulkWaiting.removeAt(0).complete();
    }
  }

  /// A reply longer than this is read into JSON on a background isolate: a page of a thousand chart entries is some 800 KB,
  /// which takes the UI thread over a frame to read.
  static const _bigReply = 64 * 1024;

  /// Calls [method]. A [bulk] call is one of many that a long job makes (pages of a chart, slices of a graph, a scan): it
  /// waits for a place among [_maxBulk], so that those jobs together do not flood Last.fm, and what the user is waiting for
  /// (details, scrobbling, signing in) is never held up behind them.
  Future<Map<String, dynamic>> _call(
    String method,
    Map<String, String> extra, {
    bool post = false,
    bool signed = true,
    bool bulk = false,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!bulk) return _send(method, extra, post, signed, timeout);
    await _bulkEnter();
    try {
      return await _send(method, extra, post, signed, timeout);
    } finally {
      _bulkLeave();
    }
  }

  Future<Map<String, dynamic>> _send(
    String method,
    Map<String, String> extra,
    bool post,
    bool signed,
    Duration timeout,
  ) async {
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
    Future<Uint8List> send() async {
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
      final res = await req.close().timeout(timeout);
      status = res.statusCode;
      final bytes = BytesBuilder();
      await for (final chunk in res) {
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }

    Uint8List bytes;
    try {
      bytes = await send();
    } on HttpException {
      bytes = await send(); // a pooled keep-alive connection can be stale after the server restarted
    } on SocketException catch (e) {
      if (e.osError?.errorCode == 111) rethrow; // refused: genuinely offline
      bytes = await send();
    }
    Map<String, dynamic> json;
    try {
      json =
          (bytes.length > _bigReply
                  ? await _readJsonAway(bytes)
                  : _readJson(bytes))
              as Map<String, dynamic>;
    } catch (_) {
      throw LastFmException(-1, 'Bad response (HTTP $status)');
    }
    if (json['error'] != null) {
      throw LastFmException(json['error'] as int, '${json['message']}');
    }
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
    stats = null;
    statsError = null;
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

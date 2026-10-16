import 'dart:async';

import 'package:flutter/foundation.dart';

import 'lastfm.dart';
import 'lastfm_data.dart';
import 'library.dart';

/// What the report knows about the artists, albums or tracks of a period.
class KindFacts {
  /// How many different ones were played in the period and in the one before; how many of those had never been played
  /// before the period ([fresh]); the most played of them ([topNew]).
  int? unique, previousUnique, fresh;
  ChartRow? topNew;

  /// The ten most played, most played first, and the plays of the 24 most played (the little bars of the card).
  List<ChartRow> rows = const [];
  List<int> spark = const [];

  ChartRow? get top => rows.isEmpty ? null : rows.first;

  Map<String, dynamic> toJson() => {
    'unique': unique,
    'previousUnique': previousUnique,
    'fresh': fresh,
    'topNew': topNew?.toJson(),
    'rows': [for (final r in rows) r.toJson()],
    'spark': spark,
  };
  static KindFacts fromJson(Map<String, dynamic> j) => KindFacts()
    ..unique = fmInt(j['unique'])
    ..previousUnique = fmInt(j['previousUnique'])
    ..fresh = fmInt(j['fresh'])
    ..topNew = j['topNew'] is Map
        ? ChartRow.fromJson(Map<String, dynamic>.from(j['topNew'] as Map))
        : null
    ..rows = [for (final r in fmMaps(j['rows'])) ChartRow.fromJson(r)]
    ..spark = [
      for (final n in (j['spark'] as List? ?? const [])) fmInt(n) ?? 0,
    ];
}

/// The figures of one period, in the manner of Last.fm's year-in-music report. They arrive one after the other; what is
/// still null has not been read (or Last.fm did not say).
class ReportData {
  ReportData({DateTime? at}) : at = at ?? DateTime.now();

  /// When it was last built; [complete] says whether every part of it was.
  DateTime at;
  bool complete = false;

  /// Scrobbles in the period and in the one before.
  int? scrobbles, previousScrobbles;

  /// The scrobbles per slice of the period, with those of the matching slices of the period before.
  ScrobbleGraph? graph;
  final kinds = {for (final k in ChartKind.values) k: KindFacts()};

  /// The plays-weighted average length of a track, in seconds.
  double? avgSeconds;

  /// How many tracks were loved in the period and in the one before.
  int? loved, previousLoved;

  /// The first scrobble of the period.
  FmEntry? first;

  /// The word in most track titles, and in how many.
  String? word;
  int wordCount = 0;

  /// The weight of the heaviest tags in each slice of the period.
  TagSeries? tags;

  /// When the scrobbles were made, from reading every one of them: in the period and in the one before (null until read).
  ScanResult? scan, previousScan;

  /// An estimate of the time spent listening: the scrobbles times the average length of a track.
  double? get listeningSeconds =>
      scrobbles == null || avgSeconds == null ? null : scrobbles! * avgSeconds!;
  double? get previousListeningSeconds =>
      previousScrobbles == null || avgSeconds == null
      ? null
      : previousScrobbles! * avgSeconds!;

  /// The five shares of the listening fingerprint, 0 to 1 (null: not known yet) in this order: consistency (days with
  /// scrobbles of the [days] of the period), discovery (artists that are new), variance (how spread the tags are),
  /// concentration (the share of the scrobbles that went to the ten most played artists) and replay (the share of the
  /// scrobbles that were a track played before in the period).
  List<double?> fingerprint(int days) {
    final artists = kinds[ChartKind.artists]!,
        tracks = kinds[ChartKind.tracks]!;
    final n = scrobbles ?? 0;
    return [
      scan == null || days <= 0
          ? null
          : (scan!.activeDays / days).clamp(0.0, 1.0),
      artists.fresh == null || (artists.unique ?? 0) == 0
          ? null
          : artists.fresh! / artists.unique!,
      tags?.variety,
      artists.rows.isEmpty || n == 0
          ? null
          : (artists.rows.take(10).fold<int>(0, (s, r) => s + r.playcount) / n)
                .clamp(0.0, 1.0),
      tracks.unique == null || n == 0
          ? null
          : (1 - tracks.unique! / n).clamp(0.0, 1.0),
    ];
  }

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'complete': complete,
    'scrobbles': scrobbles,
    'previousScrobbles': previousScrobbles,
    'graph': graph?.toJson(),
    'avgSeconds': avgSeconds,
    'loved': loved,
    'previousLoved': previousLoved,
    'first': first?.toJson(),
    'word': word,
    'wordCount': wordCount,
    'tags': tags?.toJson(),
    'scan': scan?.toJson(),
    'previousScan': previousScan?.toJson(),
    'kinds': {for (final e in kinds.entries) e.key.name: e.value.toJson()},
  };
  factory ReportData.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic>? map(Object? v) =>
        v is Map ? Map<String, dynamic>.from(v) : null;
    final r = ReportData(
      at: DateTime.fromMillisecondsSinceEpoch(fmInt(j['at']) ?? 0),
    );
    r.complete = j['complete'] == true;
    r.scrobbles = fmInt(j['scrobbles']);
    r.previousScrobbles = fmInt(j['previousScrobbles']);
    r.graph = map(j['graph']) == null
        ? null
        : ScrobbleGraph.fromJson(map(j['graph'])!);
    r.avgSeconds = (j['avgSeconds'] as num?)?.toDouble();
    r.loved = fmInt(j['loved']);
    r.previousLoved = fmInt(j['previousLoved']);
    r.first = map(j['first']) == null
        ? null
        : FmEntry.fromJson(map(j['first'])!);
    r.word = j['word'] as String?;
    r.wordCount = fmInt(j['wordCount']) ?? 0;
    r.tags = map(j['tags']) == null
        ? null
        : TagSeries.fromJson(map(j['tags'])!);
    r.scan = map(j['scan']) == null
        ? null
        : ScanResult.fromJson(map(j['scan'])!);
    r.previousScan = map(j['previousScan']) == null
        ? null
        : ScanResult.fromJson(map(j['previousScan'])!);
    final k = j['kinds'];
    if (k is Map) {
      for (final kind in ChartKind.values) {
        final f = map(k[kind.name]);
        if (f != null) r.kinds[kind] = KindFacts.fromJson(f);
      }
    }
    return r;
  }
}

/// Builds the report of a period from what the Last.fm API can tell. The figures come by themselves when a period is
/// opened, one part after the other (each shows as soon as it is there); reading every scrobble (for the weekday chart, the
/// listening clock, streaks) is the longest part, so for a very long period it starts only when asked. Results are kept on
/// disk per period.
class ReportController extends ChangeNotifier {
  ReportController(
    this.fm,
    this.lib, {
    this.maxAge = const Duration(hours: 3),
    this.autoScanPages = 250,
    this.retryAfter = const Duration(seconds: 2),
    Future<List<FmTag>> Function(String artist)? artistTags,
    this.saveArtistTags,
  }) : _artistTags = artistTags ?? fm.artistTags {
    fm.addListener(_onFm);
    _user = fm.username;
  }
  final LastFm fm;
  final Library lib;

  /// How long a report stays good (one of a range that ended before today is good for ever).
  final Duration maxAge;

  /// Reading every scrobble starts by itself up to this many requests (200 scrobbles each); beyond it, with a button.
  final int autoScanPages;

  /// How long to wait before trying a part again that Last.fm failed on for a moment ("Operation failed", too busy,
  /// temporarily unavailable); it is tried up to three times, waiting a little longer each time.
  final Duration retryAfter;
  final Future<List<FmTag>> Function(String artist) _artistTags;

  /// Called when artists' tags were read, to keep them (the Charts page shares them).
  final Future<void> Function()? saveArtistTags;

  /// Version of what the disk cache holds: older caches are not read.
  static const _cacheVersion = 2;

  final Map<String, ReportData> _reports = {};
  final Map<String, List<String>> _errors = {};
  final Map<ChartKind, ({DateTime at, Future<Map<String, int>> plays})>
  _overall = {};
  String _user = '';
  Future<void>? _cacheRead;
  final Map<String, Future<void>> _inflight = {};

  /// Whether the figures of any period are being read, and which part is on.
  bool get loading => _inflight.isNotEmpty;
  String? stage;

  /// What went wrong with some part of the report of [span] (the rest is still shown).
  List<String> errorsOf(ChartSpan span) => _errors[span.key] ?? const [];

  /// Progress of the long job: requests done of requests in all, and whether it is running.
  bool scanning = false;
  int scanDone = 0, scanPages = 0;
  String? scanError;
  bool _cancel = false;
  final Set<String> _declined = {};

  ReportData? of(ChartSpan span) => _reports[span.key];

  void _onFm() {
    if (fm.username == _user) return;
    _user = fm.username;
    _reports.clear();
    _errors.clear();
    _overall.clear();
    scanError = null;
    notifyListeners();
  }

  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  /// The first and last moment of [span] (Unix seconds), the end cut to now.
  (int, int) _range(ChartSpan span, DateTime now) {
    final reg = fm.stats?.registered;
    final (start, end) = span.range(
      now,
      since: reg == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(reg * 1000),
    );
    final nowS = now.millisecondsSinceEpoch ~/ 1000;
    return (start, end > nowS ? nowS : end);
  }

  /// How long [span] is in days (at least one): what a figure "a day" is counted over.
  int daysOf(ChartSpan span, {DateTime? now}) {
    final (s, e) = _range(span, now ?? DateTime.now());
    return ((e - s) / 86400).ceil().clamp(1, 1 << 30);
  }

  /// How many calendar days [span] touches (at least one): a period that is a week long from this minute is on 8 of them.
  /// What the days with scrobbles are counted against.
  int calendarDaysOf(ChartSpan span, {DateTime? now}) {
    final (s, e) = _range(span, now ?? DateTime.now());
    final first = DateTime.fromMillisecondsSinceEpoch(s * 1000);
    final last = DateTime.fromMillisecondsSinceEpoch(
      (e > s ? e - 1 : s) * 1000,
    );
    return (dayNumber(last) - dayNumber(first) + 1).clamp(1, 1 << 30);
  }

  /// How many requests reading every scrobble of [span] and of the period before takes (200 to a request), from the counts
  /// already known; null while the count of the period is unknown.
  int? scanPagesFor(ChartSpan span) {
    final rd = of(span);
    final n = rd?.scrobbles;
    if (n == null) return null;
    int pages(int c) => (c / 200).ceil().clamp(1, 1 << 30);
    final before = span.period == ChartPeriod.overall
        ? 0
        : (rd!.previousScrobbles ?? n);
    return pages(n) + (before == 0 ? 0 : pages(before));
  }

  /// Whether a report built at [at] is still good for [span].
  bool _good(ChartSpan span, DateTime at, DateTime now) {
    final endsBeforeToday =
        span.isCustom &&
        DateTime(
          span.to!.year,
          span.to!.month,
          span.to!.day + 1,
        ).isBefore(DateTime(now.year, now.month, now.day));
    return now.difference(at) <
        (endsBeforeToday ? const Duration(days: 30) : maxAge);
  }

  Future<void> load(ChartSpan span, {bool force = false}) async {
    if (!fm.connected || fm.username.isEmpty) return;
    await (_cacheRead ??= _readCache());
    final key = span.key;
    final have = _reports[key];
    if (force) _declined.remove(key);
    final now = DateTime.now();
    if (!force &&
        have != null &&
        have.complete &&
        have.scrobbles != null &&
        _good(span, have.at, now)) {
      // the figures are good; the scrobbles may still be left to read
      if (have.scan == null && !_declined.contains(key) && !scanning) {
        final pages = scanPagesFor(span);
        if (pages != null && pages <= autoScanPages) {
          return _guard('scan:$key', () => scan(span));
        }
      }
      return;
    }
    return _guard(key, () => _load(span, have ?? ReportData(), force: force));
  }

  Future<void> _guard(String key, Future<void> Function() f) {
    final running = _inflight[key];
    if (running != null) return running;
    return _inflight[key] = f().whenComplete(() {
      _inflight.remove(
        key,
      ); // a block: returning the removed future would make it wait for itself
      notifyListeners();
    });
  }

  /// The whole chart of the period: the named periods ask Last.fm's own lists (a thousand to a request), others add up
  /// the charts of parts of the range.
  Future<List<ChartRow>> _wholeChart(
    ChartKind kind,
    ChartSpan span,
    int start,
    int end,
  ) async => span.isCustom
      ? fm.fullChart(kind, start, end)
      : (await fm.topChartAll(kind, span.period)).rows;

  /// How often everything was played in all (the keys are [chartKey]s), asked for once in a while: it is what tells the
  /// entries of a period that were played before from the new ones. Whoever asks while it is being read gets that reading; a
  /// reading that failed is not remembered.
  Future<Map<String, int>> _playsOfAllTime(ChartKind kind) {
    final hit = _overall[kind];
    if (hit != null &&
        DateTime.now().difference(hit.at) < const Duration(hours: 12)) {
      return hit.plays;
    }
    final plays = _readPlaysOfAllTime(kind);
    _overall[kind] = (at: DateTime.now(), plays: plays);
    plays.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_overall[kind]?.plays, plays)) _overall.remove(kind);
      },
    );
    return plays;
  }

  Future<Map<String, int>> _readPlaysOfAllTime(ChartKind kind) async {
    final all = await fm.topChartAll(kind, ChartPeriod.overall);
    final plays = <String, int>{};
    for (final r in all.rows) {
      plays.putIfAbsent(chartKey(kind, r), () => r.playcount);
    }
    return plays;
  }

  Future<void> _load(
    ChartSpan span,
    ReportData rd, {
    bool force = false,
  }) async {
    final user = _user;
    final now = DateTime.now();
    final (start, end) = _range(span, now);
    final prev = span.previous(now);
    final overall = span.period == ChartPeriod.overall;
    // "never played before" means nothing for all time; for a period that ended earlier the plays since are taken into account
    final nowS = now.millisecondsSinceEpoch ~/ 1000;
    final endsEarlier = span.isCustom && end < nowS - 60;
    // what was read of the scrobbles is as old as the report: when it is built again, so is that (and for a short period
    // it would no longer match the count)
    final scanned = rd.scan?.at;
    if (force || (scanned != null && !_good(span, scanned, now))) {
      rd.scan = null;
      rd.previousScan = null;
    }
    _reports[span.key] = rd;
    _errors[span.key] = [];
    var failed = false;
    notifyListeners();

    // the parts that are being read, oldest first: the one named on the page
    final running = <String>[];
    Future<void> step(String what, Future<void> Function() f) async {
      if (user != _user) return;
      running.add(what);
      stage = running.first;
      notifyListeners();
      try {
        // Last.fm now and then fails for a moment: a part is asked for again before it is given up on
        await retryMomentary(f, wait: retryAfter, stop: () => user != _user);
      } on Object catch (e) {
        failed = true;
        if (user != _user) return;
        (_errors[span.key] ??= []).add(
          '$what: ${e is LastFmException ? e.message : e}',
        );
        debugPrint('Last.fm: report, $what: $e');
      } finally {
        running.remove(what);
        stage = running.firstOrNull;
      }
      if (user == _user) notifyListeners();
    }

    // What the top of the page shows comes first, one part after the other, so it fills in from the top ...
    int? counted;
    await step('scrobbles', () async {
      counted = rd.scrobbles = await fm.scrobblesIn(start, end);
      rd.previousScrobbles = prev == null
          ? null
          : await fm.scrobblesIn(prev.$1, prev.$2);
    });
    await step('graph', () async {
      rd.graph = await fm.scrobbleGraph(span, compare: true);
    });
    final lists = <ChartKind, List<ChartRow>>{};
    for (final kind in ChartKind.values) {
      await step(kind.name, () async {
        final f = rd.kinds[kind]!;
        final cur = lists[kind] = await _wholeChart(kind, span, start, end);
        f.unique = cur.length;
        f.rows = cur.take(10).toList();
        f.spark = [for (final r in cur.take(24)) r.playcount];
      });
    }
    final tracks = lists[ChartKind.tracks];
    if (tracks != null) {
      final w = commonTitleWord(tracks);
      rd.word = w?.$1;
      rd.wordCount = w?.$2 ?? 0;
    }

    // ... and the rest, which takes long and does not wait for anything else, is read all at once (the client keeps the
    // number of requests on their way down), the reading of every scrobble with it
    Future<void> reading = Future.value();
    if (rd.scan == null && !_declined.contains(span.key)) {
      final pages = scanPagesFor(span);
      if (pages != null && pages <= autoScanPages) reading = scan(span);
    }
    await Future.wait([
      step('track length', () async {
        rd.avgSeconds = await fm.averageTrackSeconds();
      }),
      step('loved tracks', () async {
        rd.loved = await fm.lovedBetween(start, end, all: overall);
        rd.previousLoved = prev == null
            ? null
            : await fm.lovedBetween(prev.$1, prev.$2);
      }),
      step('first scrobble', () async {
        rd.first = await fm.firstScrobble(start, end, total: counted);
      }),
      for (final kind in ChartKind.values) ...[
        // how many were played in the period before: the longest of the parts
        if (prev != null)
          step('${kind.name} in the period before', () async {
            rd.kinds[kind]!.previousUnique = (await fm.fullChart(
              kind,
              prev.$1,
              prev.$2,
            )).length;
          }),
        if (!overall && lists[kind] != null)
          step('new ${kind.name}', () async {
            final cur = lists[kind]!;
            final all = await _playsOfAllTime(kind);
            final since = <String, int>{};
            if (endsEarlier) {
              for (final r in await fm.fullChart(kind, end, nowS)) {
                since[chartKey(kind, r)] = r.playcount;
              }
            }
            final fresh = freshRows(kind, cur, all, after: since);
            final f = rd.kinds[kind]!;
            f.fresh = fresh.length;
            f.topNew = fresh.isEmpty ? null : fresh.first;
          }),
      ],
      step('tags', () async {
        rd.tags = await _tagStreams(rd.graph, user);
        await saveArtistTags?.call();
      }),
    ]);
    if (user != _user) return;
    rd.at = DateTime.now();
    rd.complete = !failed;
    stage = null;
    notifyListeners();
    await _writeCache();
    await reading;
  }

  /// The tags of the music in every slice of the graph: for each, the tags of its twenty most played artists, weighed by
  /// the plays.
  Future<TagSeries?> _tagStreams(ScrobbleGraph? graph, String user) async {
    if (graph == null || graph.bars.isEmpty) return null;
    final perSlice = List<List<FmTag>>.filled(graph.bars.length, const []);
    var next = 0;
    Future<void> worker() async {
      while (next < graph.bars.length && user == _user) {
        final i = next++;
        final b = graph.bars[i];
        if (b.count == 0) continue;
        final artists = (await fm.rangeChart(
          ChartKind.artists,
          b.from.millisecondsSinceEpoch ~/ 1000,
          b.to.millisecondsSinceEpoch ~/ 1000,
        )).take(20).toList();
        final weighed = <(int, List<FmTag>)>[];
        for (final a in artists) {
          try {
            weighed.add((a.playcount, await _artistTags(a.name)));
          } on Object catch (e) {
            debugPrint('Last.fm: no tags for ${a.name}: $e'); // left out
          }
        }
        perSlice[i] = weighTags(weighed, limit: 200);
      }
    }

    await Future.wait([for (var i = 0; i < 3; i++) worker()]);
    final series = tagSeries(perSlice);
    return series.names.isEmpty ? null : series;
  }

  /// Reads every scrobble of [span] and of the period before it, to count them by weekday, hour and day. Long for a long
  /// period: see [scanPagesFor].
  Future<void> scan(ChartSpan span) async {
    if (scanning || !fm.connected) return;
    final user = _user;
    final now = DateTime.now();
    final (start, end) = _range(span, now);
    final prev = span.previous(now);
    final rd = _reports.putIfAbsent(span.key, ReportData.new);
    scanning = true;
    scanDone = 0;
    scanPages = scanPagesFor(span) ?? 0;
    scanError = null;
    _cancel = false;
    notifyListeners();
    try {
      var base = 0;
      final estimateBefore = prev == null
          ? 0
          : (((rd.previousScrobbles ?? rd.scrobbles ?? 0) / 200).ceil());
      final now1 = await fm.scanScrobbles(
        start,
        end,
        onProgress: (done, pages) {
          scanDone = done;
          scanPages = pages + estimateBefore;
          _notifyProgress(done >= pages);
        },
        cancelled: () => _cancel || user != _user,
      );
      if (user != _user) return;
      rd.scan = now1;
      notifyListeners();
      base = scanDone;
      if (prev != null) {
        rd.previousScan = await fm.scanScrobbles(
          prev.$1,
          prev.$2,
          onProgress: (done, pages) {
            scanDone = base + done;
            scanPages = base + pages;
            _notifyProgress(done >= pages);
          },
          cancelled: () => _cancel || user != _user,
        );
      }
      if (user != _user) return;
      await _writeCache();
    } on Object catch (e) {
      if (e is LastFmException && e.code == -3) {
        _declined.add(span.key);
      } else {
        scanError = e is LastFmException ? e.message : '$e';
        _declined.add(span.key);
      }
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  void cancelScan() => _cancel = true;

  DateTime _progressAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Tells the page about a page of scrobbles read, but not more than a few times a second (the page is built again every
  /// time, and pages come in as fast as Last.fm answers); the end of a reading is always told.
  void _notifyProgress(bool last) {
    final now = DateTime.now();
    if (!last &&
        now.difference(_progressAt) < const Duration(milliseconds: 200)) {
      return;
    }
    _progressAt = now;
    notifyListeners();
  }

  // ── disk cache ──
  Future<void> _readCache() async {
    try {
      final j = await lib.store.read('lastfm_report');
      if (j is! Map ||
          j['v'] != _cacheVersion ||
          j['user'] != _user ||
          _user.isEmpty) {
        return;
      }
      for (final e in ((j['spans'] as Map?) ?? const {}).entries) {
        _reports.putIfAbsent(
          '${e.key}',
          () => ReportData.fromJson(Map<String, dynamic>.from(e.value as Map)),
        );
      }
      notifyListeners();
    } on Object catch (e) {
      debugPrint('Last.fm: could not read the report cache: $e');
    }
  }

  Future<void> _writing = Future.value();

  Future<void> _writeCache() => _writing = _writing.then((_) async {
    try {
      // the custom ranges pile up: keep the 12 used last
      final keys = _reports.keys.where((k) => k.startsWith('custom:')).toList();
      for (var i = 0; i < keys.length - 12; i++) {
        _reports.remove(keys[i]);
      }
      await lib.store.write('lastfm_report', {
        'v': _cacheVersion,
        'user': _user,
        'spans': {for (final e in _reports.entries) e.key: e.value.toJson()},
      });
    } on Object catch (e) {
      debugPrint('Last.fm: could not save the report cache: $e');
    }
  });

  @override
  void dispose() {
    _disposed = true;
    fm.removeListener(_onFm);
    super.dispose();
  }
}

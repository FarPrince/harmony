import 'dart:async';

import 'package:flutter/foundation.dart';

import 'lastfm.dart';
import 'lastfm_data.dart';
import 'library.dart';
import 'report.dart';

/// What the Charts page shows: the three charts side by side, one of them on the whole page, or the report.
enum ChartsMode { all, artists, albums, tracks, report }

/// State of the Charts page: which view and period (or custom range) are shown, and what Last.fm said for each.
/// Charts, the scrobble graph and the tag cloud are fetched separately, so a slow or failed one never blocks the others;
/// every result is remembered (also on disk) and fetched again only when it is older than [maxAge].
class ChartsController extends ChangeNotifier {
  ChartsController(
    this.fm,
    this.lib, {
    this.maxAge = const Duration(minutes: 10),
    this.retryAfter = const Duration(seconds: 1),
  }) {
    fm.addListener(_onFm);
    _user = fm.username;
    report = ReportController(
      fm,
      lib,
      retryAfter: retryAfter,
      artistTags: tagsOfArtist,
      saveArtistTags: _writeArtistTags,
    );
    report.addListener(notifyListeners);
  }
  final LastFm fm;
  final Library lib;
  final Duration maxAge;

  /// How long to wait before asking again for something Last.fm failed on for a moment (see [retryMomentary]).
  final Duration retryAfter;

  /// The report of the period (see [ReportController]).
  late final ReportController report;

  ChartsMode get mode => ChartsMode.values.firstWhere(
    (m) => m.name == lib.cfgGet<String>('charts.mode', 'all'),
    orElse: () => ChartsMode.all,
  );

  /// The kind shown on the whole page; null when the page shows the three side by side, or the report.
  ChartKind? get fullKind => switch (mode) {
    ChartsMode.artists => ChartKind.artists,
    ChartsMode.albums => ChartKind.albums,
    ChartsMode.tracks => ChartKind.tracks,
    _ => null,
  };

  /// The charts the page needs now.
  List<ChartKind> get kinds => switch (mode) {
    ChartsMode.all => ChartKind.values,
    ChartsMode.report => const [],
    _ => [fullKind!],
  };

  /// The period, as chosen. A custom one without its two days is a month.
  ChartPeriod get period {
    final p = ChartPeriod.values.firstWhere(
      (p) => p.name == lib.cfgGet<String>('charts.period', 'month'),
      orElse: () => ChartPeriod.month,
    );
    return p == ChartPeriod.custom && (customFrom == null || customTo == null)
        ? ChartPeriod.month
        : p;
  }

  /// First and last day of the custom range (local dates).
  DateTime? get customFrom => parseYmd(lib.cfg['charts.from'] as String?);
  DateTime? get customTo => parseYmd(lib.cfg['charts.to'] as String?);

  ChartSpan get span => period == ChartPeriod.custom
      ? ChartSpan(period, from: customFrom, to: customTo)
      : ChartSpan(period);

  final Map<String, ChartData> _charts = {};
  final Map<String, ScrobbleGraph> _graphs = {};
  final Map<String, ({DateTime at, List<FmTag> list})> _tags = {};

  /// What an artist's tags are (the top ones, with how strongly each is tied to it), kept for a month.
  final Map<String, ({DateTime at, List<FmTag> tags})> _artistTags = {};
  DateTime? _artistTagsReadAt;

  ChartData? chartOf(ChartKind kind) => _charts['${kind.name}:${span.key}'];

  /// The chart on the whole page (null: not loaded yet, or the page shows something else).
  ChartData? get chart => fullKind == null ? null : chartOf(fullKind!);
  ScrobbleGraph? get graph => _graphs[span.key];

  /// The tag cloud of the period: the tags of the artists played most, weighted by how often they were played.
  List<FmTag>? get tags => _tags[span.key]?.list;

  final Set<ChartKind> _loadingCharts = {};
  final Map<ChartKind, String> _chartErrors = {};
  bool graphLoading = false, tagsLoading = false;

  /// How many of the artists' tags are read of how many (while the cloud is being made).
  int tagsDone = 0, tagsTotal = 0;

  bool chartLoadingOf(ChartKind kind) => _loadingCharts.contains(kind);
  bool get chartLoading => _loadingCharts.isNotEmpty;

  /// A failed part says why here (cleared when it loads); the others keep working.
  String? chartErrorOf(ChartKind kind) => _chartErrors[kind];
  String? get chartError => _chartErrors.values.firstOrNull;
  String? graphError;

  String _user = '';
  Future<void>? _cacheRead;
  final Map<String, Future<void>> _inflight = {};

  bool _fresh(DateTime? at) =>
      at != null && DateTime.now().difference(at) < maxAge;

  /// Another account (or none) than the one the cache belongs to: forget everything.
  void _onFm() {
    if (fm.username == _user) return;
    _user = fm.username;
    _charts.clear();
    _graphs.clear();
    _tags.clear();
    _chartErrors.clear();
    graphError = null;
    notifyListeners();
  }

  /// Whether the last change of view came from a chart opening or closing (its panel already grew or shrank on screen),
  /// so the page need not fade the old content out first.
  bool quickSwitch = false;

  /// The chart a panel just came back from (set when a chart on its own is closed, for the panel to shrink back from full
  /// width); null once taken.
  ChartKind? _returning;
  ChartKind? takeReturning() {
    final k = _returning;
    _returning = null;
    return k;
  }

  /// Changes the view or the period and loads what that needs. [quick]: see [quickSwitch].
  void select({ChartsMode? mode, ChartPeriod? period, bool quick = false}) {
    quickSwitch = quick;
    if (mode == ChartsMode.all && fullKind != null) _returning = fullKind;
    if (mode != null) lib.cfgSet('charts.mode', mode.name, notify: false);
    if (period != null) lib.cfgSet('charts.period', period.name, notify: false);
    _chartErrors.clear();
    graphError = null;
    notifyListeners();
    unawaited(load());
  }

  /// Shows the custom range [from] to [to] (both days included).
  void setCustom(DateTime from, DateTime to) {
    final a = DateTime(from.year, from.month, from.day);
    final b = DateTime(to.year, to.month, to.day);
    final first = b.isBefore(a) ? b : a, last = b.isBefore(a) ? a : b;
    lib.cfgSet(
      'charts.from',
      first.toIso8601String().substring(0, 10),
      notify: false,
    );
    lib.cfgSet(
      'charts.to',
      last.toIso8601String().substring(0, 10),
      notify: false,
    );
    select(period: ChartPeriod.custom);
  }

  /// Loads what the page shows and is missing or stale. [force] fetches it all again.
  Future<void> load({bool force = false}) async {
    if (!fm.connected || fm.username.isEmpty) return;
    await (_cacheRead ??= _readCache());
    await Future.wait([
      for (final k in kinds) _loadChart(k, force),
      if (mode != ChartsMode.report) ...[_loadGraph(force), _loadTags(force)],
      if (mode == ChartsMode.report) report.load(span, force: force),
    ]);
  }

  Future<void> _guard(String key, Future<void> Function() f) {
    final running = _inflight[key];
    if (running != null) return running;
    return _inflight[key] = f().whenComplete(() {
      _inflight.remove(
        key,
      ); // a block: returning the removed future would make it wait for itself
    });
  }

  /// What Last.fm says for one chart of [sp]: the top 100, how many there are in all, and whether the rows carry how far
  /// they moved (a failed comparison only means no arrows).
  Future<(List<ChartRow>, int?, bool)> _fetchChart(
    ChartKind kind,
    ChartSpan sp,
    String key,
  ) async {
    final now = DateTime.now();
    var rows = <ChartRow>[];
    int? unique;
    if (sp.isCustom) {
      // a custom range has no name at Last.fm: ask for everything in it (Last.fm cuts one reply at a thousand entries, so
      // a long range is asked for in parts) and keep the top
      final (start, end) = sp.range(now);
      final all = await fm.fullChart(kind, start, end);
      unique = all.length;
      rows = all.length > 100 ? all.sublist(0, 100) : all;
    } else {
      final top = await fm.topChart(kind, sp.period);
      rows = top.rows;
      unique = top.total;
    }
    var compared = false;
    final before = sp.previous(now);
    if (before != null && rows.isNotEmpty) {
      try {
        final prev = await fm.rangeChart(kind, before.$1, before.$2);
        if (prev.isNotEmpty) {
          rows = compareCharts(
            kind,
            rows,
            prev,
            truncated: prev.length >= weeklyChartCap,
          );
          compared = true;
        }
      } on Object catch (e) {
        // the list is still worth showing without the arrows
        debugPrint('Last.fm: no comparison for $key: $e');
      }
    }
    return (rows, unique, compared);
  }

  Future<void> _loadChart(ChartKind kind, bool force) {
    final sp = span, key = '${kind.name}:${sp.key}';
    if (!force && _fresh(_charts[key]?.at)) return Future.value();
    return _guard('chart:$key', () async {
      final user = _user;
      _loadingCharts.add(kind);
      _chartErrors.remove(kind);
      notifyListeners();
      var loaded = false;
      try {
        final (rows, unique, compared) = await retryMomentary(
          () => _fetchChart(kind, sp, key),
          wait: retryAfter,
          stop: () => user != _user,
        );
        if (user != _user) return;
        _charts[key] = ChartData(
          rows,
          DateTime.now(),
          compared: compared,
          unique: unique,
        );
        loaded = true;
      } on Object catch (e) {
        if (user == _user) _chartErrors[kind] = _message(e);
      } finally {
        _loadingCharts.remove(kind);
        notifyListeners();
      }
      if (loaded) await _writeCache(); // after the page has it
    });
  }

  Future<void> _loadGraph(bool force) {
    final sp = span;
    if (!force && _fresh(_graphs[sp.key]?.at)) return Future.value();
    return _guard('graph:${sp.key}', () async {
      final user = _user;
      graphLoading = true;
      graphError = null;
      notifyListeners();
      var loaded = false;
      try {
        final g = await retryMomentary(
          () => fm.scrobbleGraph(sp),
          wait: retryAfter,
          stop: () => user != _user,
        );
        if (user != _user) return;
        _graphs[sp.key] = g;
        loaded = true;
      } on Object catch (e) {
        if (user == _user) graphError = _message(e);
      } finally {
        graphLoading = false;
        notifyListeners();
      }
      if (loaded) await _writeCache();
    });
  }

  /// The tags of an artist (the top eight, with how strongly each is tied to it), from what was read in the last month or
  /// else from Last.fm. The report uses it too, for the tags of every slice of a period.
  Future<List<FmTag>> tagsOfArtist(String artist) async {
    await (_cacheRead ??= _readCache());
    final key = artist.toLowerCase();
    final hit = _artistTags[key];
    if (hit != null &&
        DateTime.now().difference(hit.at) < const Duration(days: 30)) {
      return hit.tags;
    }
    // the same artist is in the top of several slices of a period: the slices read at the same time ask once
    return _tagsAsked[key] ??= _readTagsOf(artist, key).whenComplete(() {
      _tagsAsked.remove(key);
    });
  }

  final Map<String, Future<List<FmTag>>> _tagsAsked = {};

  Future<List<FmTag>> _readTagsOf(String artist, String key) async {
    final kept = (await retryMomentary(
      () => fm.artistTags(artist),
      wait: retryAfter,
      tries: 2,
    )).take(8).toList();
    _artistTags[key] = (at: DateTime.now(), tags: kept);
    _artistTagsReadAt ??= DateTime.now();
    _tagsDirty = true;
    return kept;
  }

  /// The cloud: the tags of the 30 artists played most in the period, each weighted by the plays. The tags of an artist
  /// are asked for once a month, three artists at a time.
  Future<void> _loadTags(bool force) {
    final sp = span;
    if (!force && _fresh(_tags[sp.key]?.at)) return Future.value();
    return _guard('tags:${sp.key}', () async {
      final user = _user;
      tagsLoading = true;
      tagsDone = tagsTotal = 0;
      notifyListeners();
      var loaded = false;
      try {
        await _loadChart(
          ChartKind.artists,
          false,
        ); // it is the artists played most that carry the tags
        final rows = _charts['${ChartKind.artists.name}:${sp.key}']?.rows;
        if (rows == null || rows.isEmpty) return;
        final top = rows.take(30).toList();
        tagsTotal = top.length;
        final slots = List<List<FmTag>?>.filled(top.length, null);
        var next = 0;
        Future<void> worker() async {
          while (next < top.length && user == _user) {
            final i = next++;
            try {
              slots[i] = await tagsOfArtist(top[i].name);
            } on Object catch (e) {
              debugPrint('Last.fm: no tags for ${top[i].name}: $e');
            }
            tagsDone++;
            notifyListeners();
          }
        }

        await Future.wait([for (var i = 0; i < 3; i++) worker()]);
        if (user != _user) return;
        _tags[sp.key] = (
          at: DateTime.now(),
          list: weighTags([
            for (var i = 0; i < top.length; i++)
              if (slots[i] != null) (top[i].playcount, slots[i]!),
          ]),
        );
        loaded = true;
      } on Object catch (e) {
        debugPrint(
          'Last.fm: no tag cloud: $e',
        ); // the cloud just stays as it was
      } finally {
        tagsLoading = false;
        notifyListeners();
      }
      if (loaded) await _writeCache();
    });
  }

  static String _message(Object e) => e is LastFmException ? e.message : '$e';

  // ── disk cache: charts are shown at once on the next start, and offline ──
  Future<void> _readCache() async {
    try {
      final j = await lib.store.read('lastfm_charts');
      if (j is Map && j['user'] == _user && _user.isNotEmpty) {
        for (final e in ((j['charts'] as Map?) ?? const {}).entries) {
          _charts.putIfAbsent(
            '${e.key}',
            () => ChartData.fromJson(Map<String, dynamic>.from(e.value as Map)),
          );
        }
        for (final e in ((j['graphs'] as Map?) ?? const {}).entries) {
          _graphs.putIfAbsent(
            '${e.key}',
            () => ScrobbleGraph.fromJson(
              Map<String, dynamic>.from(e.value as Map),
            ),
          );
        }
        for (final e in ((j['tags'] as Map?) ?? const {}).entries) {
          final v = e.value;
          if (v is! Map) continue;
          _tags.putIfAbsent(
            '${e.key}',
            () => (
              at: DateTime.fromMillisecondsSinceEpoch(fmInt(v['at']) ?? 0),
              list: [for (final x in fmMaps(v['list'])) FmTag.fromJson(x)],
            ),
          );
        }
      }
      final a = await lib.store.read('lastfm_artist_tags');
      if (a is Map) {
        for (final e in a.entries) {
          final v = e.value;
          if (v is! Map) continue;
          _artistTags.putIfAbsent(
            '${e.key}',
            () => (
              at: DateTime.fromMillisecondsSinceEpoch(fmInt(v['at']) ?? 0),
              tags: [for (final x in fmMaps(v['tags'])) FmTag.fromJson(x)],
            ),
          );
        }
      }
      _artistTagsReadAt = DateTime.now();
      notifyListeners();
    } on Object catch (e) {
      debugPrint('Last.fm: could not read the chart cache: $e');
    }
  }

  bool _chartsDirty = false, _tagsDirty = false;
  Future<void>? _writing;

  /// Saves the charts, graphs and clouds. One write at a time (a write goes through one temporary file): what finishes while
  /// one is on its way is saved by the next, which is one write for them all. Resolves when what was changed before the call
  /// is saved. A failed write only means the next start has nothing cached: it is not an error of the part just loaded.
  Future<void> _writeCache() {
    _chartsDirty = true;
    return _writing ??= _flush();
  }

  /// Saves the artists' tags alone (the report reads them for the slices of a period; the rest has not changed).
  Future<void> _writeArtistTags() => _writing ??= _flush();

  Future<void> _flush() async {
    // not at once: whoever finishes in this very moment is saved with this write, and [_writing] is set by the time this
    // is over
    await Future<void>.value();
    try {
      while (_chartsDirty || _tagsDirty) {
        final charts = _chartsDirty,
            tags = _tagsDirty && _artistTagsReadAt != null;
        _chartsDirty = _tagsDirty = false;
        try {
          if (charts) {
            // the custom ranges pile up: keep the 12 used last of each
            void trim(Map<String, Object?> m) {
              final keys = m.keys.where((k) => k.contains('custom:')).toList();
              for (var i = 0; i < keys.length - 12; i++) {
                m.remove(keys[i]);
              }
            }

            trim(_charts);
            trim(_graphs);
            trim(_tags);
            await lib.store.write('lastfm_charts', {
              'user': _user,
              'charts': {
                for (final e in _charts.entries) e.key: e.value.toJson(),
              },
              'graphs': {
                for (final e in _graphs.entries) e.key: e.value.toJson(),
              },
              'tags': {
                for (final e in _tags.entries)
                  e.key: {
                    'at': e.value.at.millisecondsSinceEpoch,
                    'list': [for (final t in e.value.list) t.toJson()],
                  },
              },
            });
          }
          if (tags) {
            // not tied to the account: an artist has the same tags for everyone
            await lib.store.write('lastfm_artist_tags', {
              for (final e in _artistTags.entries)
                e.key: {
                  'at': e.value.at.millisecondsSinceEpoch,
                  'tags': [for (final t in e.value.tags) t.toJson()],
                },
            });
          }
        } on Object catch (e) {
          debugPrint('Last.fm: could not save the chart cache: $e');
        }
      }
    } finally {
      _writing = null;
    }
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    // a request can finish after dispose
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    fm.removeListener(_onFm);
    report.removeListener(notifyListeners);
    report.dispose();
    super.dispose();
  }
}

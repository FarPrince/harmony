/// Plain data for the Last.fm features beyond scrobbling: profile statistics, charts, the scrobble graph, tags and the
/// details of a track, artist or album. Each class is built from Last.fm's JSON, which has habits worth knowing: numbers
/// arrive as strings, a list with one item arrives as a bare object, and "nothing" is sometimes "" instead of an object.
library;

/// Last.fm's grey star, sent when it has no picture.
const _placeholderImage = '2a96cbd8b46e442fc41c2b86b821562f';

/// Picks a cover from Last.fm's list of {"#text": url, "size": …}: "large" (174 px) when there, else the biggest.
String? fmImage(Object? v) {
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

/// A positive whole number, or null.
int? fmSecs(Object? v) {
  final n = int.tryParse('${v ?? ''}');
  return n != null && n > 0 ? n : null;
}

/// Any whole number Last.fm sends as a number or as a string.
int? fmInt(Object? v) => int.tryParse('${v ?? ''}');

/// Artist/album come as a plain string, or as {"#text": …} / {"name": …}.
String fmText(Object? v) => v is Map
    ? '${v['#text'] ?? v['name'] ?? ''}'
    : v == null
    ? ''
    : '$v';

/// The objects of a list that Last.fm may send as a list, as a single object, or as an empty string.
List<Map<String, dynamic>> fmMaps(Object? v) {
  // what JSON decoding made is read as it is; only a map of another type (one that was kept on disk, say) is copied
  Map<String, dynamic> typed(Map m) =>
      m is Map<String, dynamic> ? m : Map<String, dynamic>.from(m);
  if (v is Map) return [typed(v)];
  if (v is List) {
    return [
      for (final e in v)
        if (e is Map) typed(e),
    ];
  }
  return const [];
}

// ───────────── profile statistics ─────────────

/// The totals on a Last.fm profile (user.getInfo).
class FmUserStats {
  const FmUserStats({
    required this.scrobbles,
    required this.artists,
    required this.albums,
    required this.tracks,
    required this.at,
    this.registered,
  });
  final int scrobbles, artists, albums, tracks;

  /// Unix seconds of the first day on Last.fm.
  final int? registered;

  /// When this was fetched.
  final DateTime at;

  factory FmUserStats.parse(Map<String, dynamic> user, {DateTime? at}) =>
      FmUserStats(
        scrobbles: fmInt(user['playcount']) ?? 0,
        artists: fmInt(user['artist_count']) ?? 0,
        albums: fmInt(user['album_count']) ?? 0,
        tracks: fmInt(user['track_count']) ?? 0,
        registered: fmSecs(
          (user['registered'] as Map?)?['unixtime'] ??
              (user['registered'] as Map?)?['#text'],
        ),
        at: at ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
    'scrobbles': scrobbles,
    'artists': artists,
    'albums': albums,
    'tracks': tracks,
    'registered': registered,
    'at': at.millisecondsSinceEpoch,
  };
  factory FmUserStats.fromJson(Map<String, dynamic> j) => FmUserStats(
    scrobbles: fmInt(j['scrobbles']) ?? 0,
    artists: fmInt(j['artists']) ?? 0,
    albums: fmInt(j['albums']) ?? 0,
    tracks: fmInt(j['tracks']) ?? 0,
    registered: fmInt(j['registered']),
    at: DateTime.fromMillisecondsSinceEpoch(fmInt(j['at']) ?? 0),
  );
}

// ───────────── charts ─────────────

enum ChartKind { artists, albums, tracks }

/// The time ranges of the Charts page. [apiName] is Last.fm's own name for it (user.getTop*); [days] is its length, used
/// to find the period of the same length just before it (null: all time, which has nothing before it).
enum ChartPeriod {
  week('7day', 7),
  month('1month', 30),
  quarter('3month', 90),
  half('6month', 180),
  year('12month', 365),
  overall('overall', null),

  /// A range picked by the user (see [ChartSpan]); it has no name of its own at Last.fm.
  custom('', null);

  const ChartPeriod(this.apiName, this.days);
  final String apiName;
  final int? days;

  /// The period just before this one, as Unix seconds [from, to]. Null for all time.
  (int, int)? previous(DateTime now) {
    final d = days;
    if (d == null) return null;
    final to = now.millisecondsSinceEpoch ~/ 1000 - d * 86400;
    return (to - d * 86400, to);
  }
}

/// One place in a chart.
class ChartRow {
  const ChartRow({
    required this.rank,
    required this.name,
    required this.playcount,
    this.artist = '',
    this.image,
    this.change,
    this.isNew = false,
  });

  /// 1 = the most played.
  final int rank;

  /// The artist, album or track title; [artist] is who made an album or track (empty for artists).
  final String name, artist;
  final int playcount;

  /// Cover picture URL on Last.fm's servers (null when it only has its grey placeholder).
  final String? image;

  /// Places gained against the previous period (negative: lost, 0: same place). Null: not compared, or [isNew].
  final int? change;

  /// Not in the previous period at all.
  final bool isNew;

  ChartRow withRank(int rank) => ChartRow(
    rank: rank,
    name: name,
    artist: artist,
    playcount: playcount,
    image: image,
  );

  ChartRow compared(int? previousRank) => ChartRow(
    rank: rank,
    name: name,
    playcount: playcount,
    artist: artist,
    image: image,
    change: previousRank == null ? null : previousRank - rank,
    isNew: previousRank == null,
  );

  Map<String, dynamic> toJson() => {
    'rank': rank,
    'name': name,
    'artist': artist,
    'playcount': playcount,
    'image': image,
    'change': change,
    'isNew': isNew,
  };
  factory ChartRow.fromJson(Map<String, dynamic> j) => ChartRow(
    rank: fmInt(j['rank']) ?? 0,
    name: j['name'] as String? ?? '',
    artist: j['artist'] as String? ?? '',
    playcount: fmInt(j['playcount']) ?? 0,
    image: j['image'] as String?,
    change: fmInt(j['change']),
    isNew: j['isNew'] == true,
  );
}

/// A chart as the page shows it.
class ChartData {
  const ChartData(
    this.rows,
    this.at, {
    this.compared = false,
    this.unique,
    this.previousUnique,
  });

  /// The top of the chart (at most 100).
  final List<ChartRow> rows;
  final DateTime at;

  /// The rows say how far they moved since the previous period.
  final bool compared;

  /// How many different artists, albums or tracks were played in the period (not just the [rows]), and in the period
  /// before it. Null: not known.
  final int? unique, previousUnique;

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'compared': compared,
    'unique': unique,
    'previousUnique': previousUnique,
    'rows': [for (final r in rows) r.toJson()],
  };
  factory ChartData.fromJson(Map<String, dynamic> j) => ChartData(
    [for (final r in fmMaps(j['rows'])) ChartRow.fromJson(r)],
    DateTime.fromMillisecondsSinceEpoch(fmInt(j['at']) ?? 0),
    compared: j['compared'] == true,
    unique: fmInt(j['unique']),
    previousUnique: fmInt(j['previousUnique']),
  );
}

/// What a chart request returned: the rows and how many entries Last.fm has in all (user.getTop* says in its paging data;
/// user.getWeekly*Chart sends them all).
class ChartList {
  const ChartList(this.rows, this.total);
  final List<ChartRow> rows;
  final int total;
}

/// The chart rows in Last.fm's reply for [kind]: user.getTop* (keys "topartists" …) or user.getWeekly*Chart ("weeklyartistchart" …).
List<ChartRow> parseChart(ChartKind kind, Map<String, dynamic> reply) {
  final item = switch (kind) {
    ChartKind.artists => 'artist',
    ChartKind.albums => 'album',
    ChartKind.tracks => 'track',
  };
  final box = reply['top${item}s'] ?? reply['weekly${item}chart'];
  final out = <ChartRow>[];
  if (box is! Map) return out;
  for (final t in fmMaps(box[item])) {
    final name = '${t['name'] ?? ''}';
    if (name.isEmpty) continue;
    out.add(
      ChartRow(
        rank: fmInt((t['@attr'] as Map?)?['rank']) ?? out.length + 1,
        name: name,
        artist: kind == ChartKind.artists ? '' : fmText(t['artist']),
        playcount: fmInt(t['playcount']) ?? 0,
        image: fmImage(t['image']),
      ),
    );
  }
  return out;
}

/// The number of entries user.getTop* says there are in all (its paging data), or null.
int? parseChartTotal(ChartKind kind, Map<String, dynamic> reply) {
  final item = switch (kind) {
    ChartKind.artists => 'artist',
    ChartKind.albums => 'album',
    ChartKind.tracks => 'track',
  };
  final box = reply['top${item}s'];
  return box is Map ? fmInt((box['@attr'] as Map?)?['total']) : null;
}

/// Identifies a row across two charts of the same kind.
String chartKey(ChartKind kind, ChartRow r) => kind == ChartKind.artists
    ? r.name.toLowerCase()
    : '${r.artist}\t${r.name}'.toLowerCase();

/// [current] with how far each row moved since [previous] (a chart of the period before, whole, so every current row that
/// was charted then is found). Rows that were not charted before are new, unless [truncated]: a previous chart that was cut
/// at [weeklyChartCap] does not hold everything that was played, so a row it lacks is left without an arrow instead.
List<ChartRow> compareCharts(
  ChartKind kind,
  List<ChartRow> current,
  List<ChartRow> previous, {
  bool truncated = false,
}) {
  final before = <String, int>{};
  for (final r in previous) {
    before.putIfAbsent(chartKey(kind, r), () => r.rank);
  }
  return [
    for (final r in current)
      if (truncated && !before.containsKey(chartKey(kind, r)))
        r
      else
        r.compared(before[chartKey(kind, r)]),
  ];
}

/// The most entries Last.fm sends for a range of days (user.getWeekly*Chart); a reply this long may be cut short.
const weeklyChartCap = 1000;

/// Charts of parts of a range added up into one: every entry once, with its plays summed, most played first and ranked.
List<ChartRow> mergeCharts(ChartKind kind, Iterable<List<ChartRow>> pieces) {
  final sum = <String, ChartRow>{};
  for (final rows in pieces) {
    for (final r in rows) {
      final k = chartKey(kind, r);
      final have = sum[k];
      sum[k] = have == null
          ? r
          : ChartRow(
              rank: 0,
              name: have.name,
              artist: have.artist,
              playcount: have.playcount + r.playcount,
              image: have.image ?? r.image,
            );
    }
  }
  final out = sum.values.toList()
    ..sort((a, b) {
      final c = b.playcount.compareTo(a.playcount);
      return c != 0 ? c : a.name.compareTo(b.name);
    });
  return [for (var i = 0; i < out.length; i++) out[i].withRank(i + 1)];
}

/// What of [current] (the whole chart of a period) was never played before it. [overall] holds the plays of all time of each
/// entry ([chartKey] → plays) and [after] the plays since the period ended, for a period that did not run up to now: what
/// is left of an entry's plays of all time once those are taken off is what it had up to the end of the period, and if that
/// is just the plays of the period itself, none came before. Most played first, as [current]; an entry [overall] does not
/// know is left out.
List<ChartRow> freshRows(
  ChartKind kind,
  List<ChartRow> current,
  Map<String, int> overall, {
  Map<String, int> after = const {},
}) => [
  for (final r in current)
    if (overall[chartKey(kind, r)] case final all?
        when all - (after[chartKey(kind, r)] ?? 0) <= r.playcount)
      r,
];

final _titleWord = RegExp(r'[\p{L}]{4,}', unicode: true);

/// The word most track titles have in them ("night" in 19 of them), with how many titles that is; null when no word is in
/// at least three. Short and everyday words and the marks of versions ("remix", "feat") do not count.
(String word, int count)? commonTitleWord(List<ChartRow> tracks) {
  const skip = {
    'about',
    'after',
    'again',
    'been',
    'being',
    'from',
    'have',
    'into',
    'just',
    'like',
    'more',
    'only',
    'over',
    'some',
    'than',
    'that',
    'their',
    'them',
    'then',
    'there',
    'they',
    'this',
    'what',
    'when',
    'will',
    'with',
    'your',
    'dont',
    'feat',
    'remix',
    'version',
    'edit',
    'live',
    'remastered',
    'remaster',
    'original',
    'radio',
    'intro',
    'outro',
    'mix',
    'acoustic',
    'instrumental',
    'extended',
    'deluxe',
    'demo',
    'part',
    'theme',
    'interlude',
    'skit',
    'untitled',
    'series',
    'season',
    'episode',
    'soundtrack',
    'animated',
    'motion',
    'picture',
    'official',
    'video',
    'audio',
    'music',
    'single',
    'album',
    'bonus',
    'track',
    'session',
    'sessions',
    'studio',
    'mixed',
    'cover',
  };
  final seen = <String, int>{};
  final spelled = <String, String>{};
  for (final t in tracks) {
    final words = _titleWord
        .allMatches(t.name.toLowerCase())
        .map((m) => m[0]!)
        .toSet();
    for (final w in words) {
      if (skip.contains(w)) continue;
      seen.update(w, (n) => n + 1, ifAbsent: () => 1);
      spelled.putIfAbsent(w, () => w);
    }
  }
  String? best;
  for (final e in seen.entries) {
    final b = best;
    if (e.value < 3) continue;
    if (b == null ||
        e.value > seen[b]! ||
        (e.value == seen[b] && e.key.compareTo(b) < 0)) {
      best = e.key;
    }
  }
  return best == null ? null : (spelled[best]!, seen[best]!);
}

// ───────────── scrobble graph ─────────────

/// One bar of the graph: the scrobbles from [from] up to [to].
class GraphBar {
  const GraphBar(this.from, this.to, this.count);
  final DateTime from, to;
  final int count;
}

class ScrobbleGraph {
  const ScrobbleGraph(this.bars, this.at, {this.previousTotal, this.previous});
  final List<GraphBar> bars;
  final DateTime at;

  /// The scrobbles of the period of the same length just before (null: all time, or not counted).
  final int? previousTotal;

  /// The scrobbles in the slice of the period before that matches each of the [bars] (same order), when they were counted.
  final List<int>? previous;
  int get total => bars.fold(0, (s, b) => s + b.count);
  int get peak => bars.fold(0, (m, b) => b.count > m ? b.count : m);

  /// The most scrobbles in a slice of the period or of the one before it (what the bars of a comparison are scaled to).
  int get peakWithPrevious =>
      previous == null ? peak : previous!.fold(peak, (m, n) => n > m ? n : m);

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'previousTotal': previousTotal,
    'prev': previous,
    'bars': [
      for (final b in bars)
        [
          b.from.millisecondsSinceEpoch ~/ 1000,
          b.to.millisecondsSinceEpoch ~/ 1000,
          b.count,
        ],
    ],
  };
  factory ScrobbleGraph.fromJson(Map<String, dynamic> j) => ScrobbleGraph(
    [
      for (final b in (j['bars'] as List? ?? const []))
        if (b is List && b.length == 3)
          GraphBar(
            DateTime.fromMillisecondsSinceEpoch((fmInt(b[0]) ?? 0) * 1000),
            DateTime.fromMillisecondsSinceEpoch((fmInt(b[1]) ?? 0) * 1000),
            fmInt(b[2]) ?? 0,
          ),
    ],
    DateTime.fromMillisecondsSinceEpoch(fmInt(j['at']) ?? 0),
    previousTotal: fmInt(j['previousTotal']),
    previous: j['prev'] is List
        ? [for (final n in j['prev'] as List) fmInt(n) ?? 0]
        : null,
  );
}

/// Days since 1970-01-01 of the local calendar day [d] is on (whole days, whatever the clock changes in between).
int dayNumber(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// "2026-10-16" → that day, or null.
DateTime? parseYmd(String? s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s ?? '');
  return m == null
      ? null
      : DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

/// The time the Charts page shows: one of the [ChartPeriod]s, or a custom range of whole days ([from] to [to], both
/// included, as local dates).
class ChartSpan {
  const ChartSpan(this.period, {this.from, this.to});
  final ChartPeriod period;
  final DateTime? from, to;

  bool get isCustom =>
      period == ChartPeriod.custom && from != null && to != null;

  /// Names the span in caches: the period's name, or the two days.
  String get key =>
      isCustom ? 'custom:${_ymd(from!)}:${_ymd(to!)}' : period.name;

  /// Unix seconds [start, end) of the span. A relative period ends now; all time starts at [since] (the day the account was
  /// made) or, without it, at the very beginning.
  (int, int) range(DateTime now, {DateTime? since}) {
    final nowS = now.millisecondsSinceEpoch ~/ 1000;
    if (isCustom) {
      return (
        DateTime(from!.year, from!.month, from!.day).millisecondsSinceEpoch ~/
            1000,
        DateTime(to!.year, to!.month, to!.day + 1).millisecondsSinceEpoch ~/
            1000,
      );
    }
    final d = period.days;
    if (d == null) {
      return ((since?.millisecondsSinceEpoch ?? 0) ~/ 1000, nowS);
    }
    return (nowS - d * 86400, nowS);
  }

  /// The period of the same length just before, as Unix seconds [start, end). Null for all time.
  (int, int)? previous(DateTime now) {
    if (period == ChartPeriod.overall) return null;
    final (start, end) = range(now);
    return (start - (end - start), start);
  }

  /// The time slices the scrobble graph counts, oldest first. Days start at local midnight and the last slice runs to the
  /// end of today. 1 week is 7 bars, 1 month 10 bars of 3 days, 3 months 13 weeks, 6 months 13 fortnights, 1 year a bar for
  /// each calendar month of the last 365 days (the first and the last cut to what the year covers of them, so the bars add up
  /// to the year), and all time one bar per calendar year (at most the last 15, from [since] on). A custom range of up
  /// to 15 days has a bar a day; up to 100 days about 12 bars; up to 15 months a bar a month; up to about 5 years a bar a
  /// quarter; longer ones a bar a year. The first and last slice are cut to the range.
  List<(DateTime, DateTime)> slices(DateTime now, {DateTime? since}) {
    DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);
    List<(DateTime, DateTime)> every(int count, int days) {
      final start = 1 - count * days; // 1 = tomorrow's midnight is the end
      return [
        for (var i = 0; i < count; i++)
          (day(start + i * days), day(start + (i + 1) * days)),
      ];
    }

    switch (period) {
      case ChartPeriod.week:
        return every(7, 1);
      case ChartPeriod.month:
        return every(10, 3);
      case ChartPeriod.quarter:
        return every(13, 7);
      case ChartPeriod.half:
        return every(13, 14);
      case ChartPeriod.year:
        return _customSlices(day(1 - 365), day(1));
      case ChartPeriod.overall:
        final first = (since?.year ?? now.year).clamp(now.year - 14, now.year);
        return [
          for (var y = first; y <= now.year; y++)
            (DateTime(y), DateTime(y + 1)),
        ];
      case ChartPeriod.custom:
        if (!isCustom) return every(10, 3);
        return _customSlices(
          DateTime(from!.year, from!.month, from!.day),
          DateTime(to!.year, to!.month, to!.day + 1),
        );
    }
  }

  /// The slices of the period just before, one for each of [slices] and in the same order: 1 year goes back a year, month by
  /// month; the others go back by as many days as the slices cover in all. Null for all time.
  List<(DateTime, DateTime)>? previousSlices(DateTime now, {DateTime? since}) {
    if (period == ChartPeriod.overall) return null;
    final here = slices(now, since: since);
    if (here.isEmpty) return const [];
    if (period == ChartPeriod.year) {
      return [
        for (final (a, b) in here)
          (
            DateTime(a.year - 1, a.month, a.day),
            DateTime(b.year - 1, b.month, b.day),
          ),
      ];
    }
    final shift = dayNumber(here.last.$2) - dayNumber(here.first.$1);
    DateTime back(DateTime d) => DateTime(d.year, d.month, d.day - shift);
    return [for (final (a, b) in here) (back(a), back(b))];
  }
}

List<(DateTime, DateTime)> _customSlices(DateTime from, DateTime end) {
  final n = dayNumber(end) - dayNumber(from);
  DateTime day(int offset) =>
      DateTime(from.year, from.month, from.day + offset);
  List<(DateTime, DateTime)> cut(List<(DateTime, DateTime)> s) => [
    for (final (a, b) in s)
      if (b.isAfter(from) && a.isBefore(end))
        (a.isBefore(from) ? from : a, b.isAfter(end) ? end : b),
  ];
  if (n <= 15) {
    return [for (var i = 0; i < n; i++) (day(i), day(i + 1))];
  }
  if (n <= 100) {
    final step = (n / 12).ceil();
    return [
      for (var i = 0; i < n; i += step)
        (day(i), day(i + step > n ? n : i + step)),
    ];
  }
  if (n <= 460) {
    return cut([
      for (
        var m = DateTime(from.year, from.month);
        m.isBefore(end);
        m = DateTime(m.year, m.month + 1)
      )
        (m, DateTime(m.year, m.month + 1)),
    ]);
  }
  if (n <= 1900) {
    return cut([
      for (
        var m = DateTime(from.year, ((from.month - 1) ~/ 3) * 3 + 1);
        m.isBefore(end);
        m = DateTime(m.year, m.month + 3)
      )
        (m, DateTime(m.year, m.month + 3)),
    ]);
  }
  final years = [
    for (var y = from.year; DateTime(y).isBefore(end); y++)
      (DateTime(y), DateTime(y + 1)),
  ];
  return cut(years.length > 15 ? years.sublist(years.length - 15) : years);
}

/// The time slices the graph counts for a period, oldest first (see [ChartSpan.slices]).
List<(DateTime, DateTime)> graphSlices(
  ChartPeriod period,
  DateTime now, {
  DateTime? since,
}) => ChartSpan(period).slices(now, since: since);

// ───────────── listening patterns ─────────────

/// When the scrobbles of a period were made, counted from every one of them: by weekday, by hour of the day and by day, all
/// in the local time zone. This is what Last.fm's year-in-music report calls the weekly chart, the listening clock, the
/// busiest day and the streak.
class ScanResult {
  const ScanResult({
    required this.total,
    required this.weekdays,
    required this.hours,
    required this.days,
    required this.at,
    this.first,
    this.last,
  });
  final int total;

  /// Scrobbles per weekday, Monday first.
  final List<int> weekdays;

  /// Scrobbles per hour of the day, 0 to 23.
  final List<int> hours;

  /// Scrobbles per day ([dayNumber]) on the days there were any.
  final Map<int, int> days;

  /// Unix seconds of the first and last scrobble.
  final int? first, last;

  /// When the scan was made.
  final DateTime at;

  int get activeDays => days.length;

  /// The weekday (0 = Monday) and the hour with the most scrobbles; null when there are none.
  int? get busiestWeekday => _peak(weekdays);
  int? get busiestHour => _peak(hours);

  static int? _peak(List<int> v) {
    var best = -1, at = 0;
    for (var i = 0; i < v.length; i++) {
      if (v[i] > best) {
        best = v[i];
        at = i;
      }
    }
    return best <= 0 ? null : at;
  }

  /// The day with the most scrobbles and how many it had.
  (int day, int count)? get busiestDay {
    (int, int)? best;
    for (final e in days.entries) {
      if (best == null || e.value > best.$2) best = (e.key, e.value);
    }
    return best;
  }

  /// The most days in a row with at least one scrobble.
  int get longestStreak {
    final d = days.keys.toList()..sort();
    var best = 0, run = 0;
    for (var i = 0; i < d.length; i++) {
      run = i > 0 && d[i] == d[i - 1] + 1 ? run + 1 : 1;
      if (run > best) best = run;
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
    'at': at.millisecondsSinceEpoch,
    'total': total,
    'weekdays': weekdays,
    'hours': hours,
    'first': first,
    'last': last,
    'days': [
      for (final e
          in (days.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
        [e.key, e.value],
    ],
  };
  factory ScanResult.fromJson(Map<String, dynamic> j) {
    List<int> ints(Object? v, int n) => [
      for (var i = 0; i < n; i++)
        v is List && i < v.length ? (fmInt(v[i]) ?? 0) : 0,
    ];
    return ScanResult(
      total: fmInt(j['total']) ?? 0,
      weekdays: ints(j['weekdays'], 7),
      hours: ints(j['hours'], 24),
      days: {
        for (final d in (j['days'] as List? ?? const []))
          if (d is List && d.length == 2) fmInt(d[0]) ?? 0: fmInt(d[1]) ?? 0,
      },
      first: fmInt(j['first']),
      last: fmInt(j['last']),
      at: DateTime.fromMillisecondsSinceEpoch(fmInt(j['at']) ?? 0),
    );
  }
}

/// Collects scrobble times into a [ScanResult], one at a time (Unix seconds).
class ScanBuilder {
  final _weekdays = List<int>.filled(7, 0), _hours = List<int>.filled(24, 0);
  final _days = <int, int>{};
  int _total = 0;
  int? _first, _last;

  void add(int unixSeconds) {
    final t = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
    _weekdays[t.weekday - 1]++;
    _hours[t.hour]++;
    _days.update(dayNumber(t), (n) => n + 1, ifAbsent: () => 1);
    _total++;
    if (_first == null || unixSeconds < _first!) _first = unixSeconds;
    if (_last == null || unixSeconds > _last!) _last = unixSeconds;
  }

  ScanResult build() => ScanResult(
    total: _total,
    weekdays: _weekdays,
    hours: _hours,
    days: _days,
    first: _first,
    last: _last,
    at: DateTime.now(),
  );
}

// ───────────── tags ─────────────

class FmTag {
  const FmTag(this.name, this.count);
  final String name;
  final int count;
  Map<String, dynamic> toJson() => {'name': name, 'count': count};
  factory FmTag.fromJson(Map<String, dynamic> j) =>
      FmTag(j['name'] as String? ?? '', fmInt(j['count']) ?? 0);
}

/// artist.getTopTags (and user.getTopTags): the tags with how strongly each is tied to it, 0 to 100.
List<FmTag> parseTopTags(Map<String, dynamic> reply) => [
  for (final t in fmMaps((reply['toptags'] as Map?)?['tag']))
    if ('${t['name'] ?? ''}'.isNotEmpty)
      FmTag('${t['name']}', fmInt(t['count']) ?? 0),
];

/// Tags that say something about the listener rather than the music.
const ignoredTags = {
  'seen live',
  'favorites',
  'favourites',
  'favorite',
  'favourite',
  'favorite artists',
  'favourite artists',
  'albums i own',
  'awesome',
  'love',
  'loved',
  'spotify',
  'check out',
  'under 2000 listeners',
  'my music',
};

/// The tag cloud of a listening period: every artist gives its plays to its top five tags (those tied to it at 20 or
/// more), in proportion to how strongly each is tied to it. Most weight first, at most [limit] tags.
List<FmTag> weighTags(
  List<(int plays, List<FmTag> tags)> artists, {
  int limit = 40,
}) {
  final score = <String, double>{};
  final shown = <String, String>{}; // lower case → how it is spelled most
  for (final (plays, tags) in artists) {
    var used = 0;
    for (final t in tags) {
      final k = t.name.toLowerCase();
      if (used == 5) break;
      if (ignoredTags.contains(k)) continue;
      if (t.count < 20) continue;
      used++;
      shown.putIfAbsent(k, () => t.name);
      score[k] = (score[k] ?? 0) + plays * t.count / 100;
    }
  }
  final out = [
    for (final e in score.entries)
      if (e.value >= 1) FmTag(shown[e.key]!, e.value.round()),
  ]..sort((a, b) => b.count.compareTo(a.count));
  return out.length > limit ? out.sublist(0, limit) : out;
}

/// How the tags of the music weighed in each slice of a period: the streams of the report's tag graph.
class TagSeries {
  const TagSeries(this.names, this.values, this.totals);

  /// The tags with most weight over the whole period, heaviest first, and for each the weight it had in every slice.
  final List<String> names;
  final List<List<double>> values;

  /// The weight over the whole period of the heaviest tags (up to 40), heaviest first.
  final List<FmTag> totals;

  /// The number of slices.
  int get slices => values.isEmpty ? 0 : values.first.length;

  /// How varied the music is, 0 to 1: the share of all the weight that is not on the heaviest tag. Null without tags.
  double? get variety {
    final sum = totals.fold<int>(0, (s, t) => s + t.count);
    return sum == 0 ? null : 1 - totals.first.count / sum;
  }

  Map<String, dynamic> toJson() => {
    'names': names,
    'values': values,
    'totals': [for (final t in totals) t.toJson()],
  };
  factory TagSeries.fromJson(Map<String, dynamic> j) => TagSeries(
    [for (final n in (j['names'] as List? ?? const [])) '$n'],
    [
      for (final v in (j['values'] as List? ?? const []))
        [
          for (final x in (v as List? ?? const []))
            (x as num?)?.toDouble() ?? 0,
        ],
    ],
    [for (final t in fmMaps(j['totals'])) FmTag.fromJson(t)],
  );
}

/// The tag streams of a period from the tags of each of its slices (each as [weighTags] makes them): the [streams] with most
/// weight over all of it, and the weight of the [keep] heaviest in all. Tags are the same whatever their capitals.
TagSeries tagSeries(
  List<List<FmTag>> perSlice, {
  int streams = 5,
  int keep = 40,
}) {
  final total = <String, double>{};
  final shown = <String, String>{}; // lower case → how it is spelled first
  for (final slice in perSlice) {
    for (final t in slice) {
      final k = t.name.toLowerCase();
      shown.putIfAbsent(k, () => t.name);
      total[k] = (total[k] ?? 0) + t.count;
    }
  }
  final order = total.keys.toList()
    ..sort((a, b) {
      final c = total[b]!.compareTo(total[a]!);
      return c != 0 ? c : a.compareTo(b);
    });
  final top = order.take(streams).toList();
  return TagSeries(
    [for (final k in top) shown[k]!],
    [
      for (final k in top)
        [
          for (final slice in perSlice)
            slice
                .where((t) => t.name.toLowerCase() == k)
                .fold<double>(0, (s, t) => s + t.count),
        ],
    ],
    [for (final k in order.take(keep)) FmTag(shown[k]!, total[k]!.round())],
  );
}

// ───────────── details of a track, artist or album ─────────────

enum FmKind { track, artist, album }

/// What Last.fm knows about a track, an artist or an album (track.getInfo, artist.getInfo, album.getInfo).
class FmDetails {
  const FmDetails({
    required this.kind,
    required this.name,
    this.artist = '',
    this.album = '',
    this.url = '',
    this.listeners,
    this.playcount,
    this.userPlaycount,
    this.loved = false,
    this.tags = const [],
    this.text = '',
    this.duration,
    this.image,
    this.tracks = const [],
  });
  final FmKind kind;

  /// The name Last.fm uses (it fixes small spelling differences).
  final String name;

  /// The artist of a track or album; the album a track is on.
  final String artist, album;
  final String url;
  final int? listeners, playcount;

  /// How often the connected user played it (null: not connected).
  final int? userPlaycount;
  final bool loved;
  final List<String> tags;

  /// The wiki text as plain text (the whole article when Last.fm sent it, else the summary).
  final String text;

  /// Length of a track in seconds.
  final int? duration;
  final String? image;

  /// The tracks of an album, in order, with their lengths (album.getInfo; empty for the rest).
  final List<FmItem> tracks;

  static List<String> _tags(Object? box) => [
    for (final t in fmMaps((box as Map?)?['tag']))
      if ('${t['name'] ?? ''}'.isNotEmpty) '${t['name']}',
  ];

  static String _wiki(Object? box) {
    if (box is! Map) return '';
    final full = cleanWiki('${box['content'] ?? ''}');
    return full.isNotEmpty ? full : cleanWiki('${box['summary'] ?? ''}');
  }

  factory FmDetails.parseTrack(Map<String, dynamic> t) {
    final album = t['album'];
    final ms = fmInt(t['duration']);
    return FmDetails(
      kind: FmKind.track,
      name: '${t['name'] ?? ''}',
      artist: fmText(t['artist']),
      album: album is Map ? '${album['title'] ?? ''}' : '',
      url: '${t['url'] ?? ''}',
      listeners: fmInt(t['listeners']),
      playcount: fmInt(t['playcount']),
      userPlaycount: fmInt(t['userplaycount']),
      loved: '${t['userloved'] ?? ''}' == '1',
      tags: _tags(t['toptags']),
      text: _wiki(t['wiki']),
      duration: ms == null || ms <= 0 ? null : (ms / 1000).round(),
      image: album is Map ? fmImage(album['image']) : null,
    );
  }

  factory FmDetails.parseArtist(Map<String, dynamic> a) {
    final stats = a['stats'] as Map?;
    return FmDetails(
      kind: FmKind.artist,
      name: '${a['name'] ?? ''}',
      url: '${a['url'] ?? ''}',
      listeners: fmInt(stats?['listeners']),
      playcount: fmInt(stats?['playcount']),
      userPlaycount: fmInt(stats?['userplaycount']),
      tags: _tags(a['tags']),
      text: _wiki(a['bio']),
      image: fmImage(a['image']),
    );
  }

  factory FmDetails.parseAlbum(Map<String, dynamic> a) => FmDetails(
    kind: FmKind.album,
    name: '${a['name'] ?? ''}',
    artist: fmText(a['artist']),
    url: '${a['url'] ?? ''}',
    listeners: fmInt(a['listeners']),
    playcount: fmInt(a['playcount']),
    userPlaycount: fmInt(a['userplaycount']),
    tags: _tags(a['tags']),
    text: _wiki(a['wiki']),
    image: fmImage(a['image']),
    tracks: [
      for (final (i, t) in fmMaps((a['tracks'] as Map?)?['track']).indexed)
        if ('${t['name'] ?? ''}'.isNotEmpty)
          FmItem(
            rank: fmInt((t['@attr'] as Map?)?['rank']) ?? i + 1,
            name: '${t['name']}',
            artist: fmText(t['artist']),
            seconds: _seconds(t['duration']),
          ),
    ],
  );
}

int? _seconds(Object? v) {
  final n = fmInt(v);
  return n == null || n <= 0 ? null : n;
}

/// One entry of a list Last.fm sends for an artist or album: a top track or album of an artist, a similar artist, a track of
/// an album.
class FmItem {
  const FmItem({
    required this.rank,
    required this.name,
    this.artist = '',
    this.playcount,
    this.listeners,
    this.match,
    this.seconds,
    this.image,
  });

  /// 1 for the first of the list.
  final int rank;

  /// A track, album or artist; [artist] is who made a track or album (empty for an artist).
  final String name, artist;

  /// Scrobbles and listeners on Last.fm, for the top lists.
  final int? playcount, listeners;

  /// How alike a similar artist is, 0 to 1.
  final double? match;

  /// Length in seconds, for the tracks of an album.
  final int? seconds;
  final String? image;

  FmItem withSeconds(int s) => FmItem(
    rank: rank,
    name: name,
    artist: artist,
    playcount: playcount,
    listeners: listeners,
    match: match,
    seconds: s,
    image: image,
  );
}

/// The entries of [reply] under [box] → [item] (artist.getTopTracks "toptracks"/"track", artist.getTopAlbums
/// "topalbums"/"album", artist.getSimilar "similarartists"/"artist").
List<FmItem> parseFmItems(Map<String, dynamic> reply, String box, String item) {
  return [
    for (final (i, t) in fmMaps((reply[box] as Map?)?[item]).indexed)
      if ('${t['name'] ?? ''}'.isNotEmpty)
        FmItem(
          rank: fmInt((t['@attr'] as Map?)?['rank']) ?? i + 1,
          name: '${t['name']}',
          artist: item == 'artist' ? '' : fmText(t['artist']),
          playcount: fmInt(t['playcount']),
          listeners: fmInt(t['listeners']),
          match: t['match'] == null ? null : double.tryParse('${t['match']}'),
          image: fmImage(t['image']),
        ),
  ];
}

const _entities = {
  'amp': '&',
  'quot': '"',
  'apos': "'",
  'lt': '<',
  'gt': '>',
  'nbsp': ' ',
  'ndash': '–',
  'mdash': '—',
  'hellip': '…',
  'rsquo': '’',
  'lsquo': '‘',
  'rdquo': '”',
  'ldquo': '“',
};

/// Last.fm's wiki text is HTML ending in a "Read more on Last.fm" link and a license line. This is the text alone.
String cleanWiki(String html) {
  var s = html
      .replaceAll(
        RegExp(
          r'<a [^>]*>\s*Read more on Last\.fm\s*</a>\.?',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
        final e = m[1]!;
        if (e.startsWith('#x')) {
          final c = int.tryParse(e.substring(2), radix: 16);
          return c == null ? m[0]! : String.fromCharCode(c);
        }
        if (e.startsWith('#')) {
          final c = int.tryParse(e.substring(1));
          return c == null ? m[0]! : String.fromCharCode(c);
        }
        return _entities[e] ?? m[0]!;
      });
  s = s
      // Last.fm ends its articles with this sentence, after the link or on a line of its own
      .replaceAll(RegExp(r'[ \t]*User-contributed text is available[^\n]*'), '')
      .split('\n')
      .map((l) => l.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return s;
}

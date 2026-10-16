import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/charts.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/lastfm_data.dart';
import 'package:harmony/core/library.dart';
import 'package:harmony/core/report.dart';
import 'package:harmony/core/storage.dart';
import 'package:harmony/ui/report_view.dart' show StreamShapes;

import 'fake_lastfm.dart';

/// What Last.fm sends for a top-tracks list.
Map<String, dynamic> topTracks(List<(String, String, int)> rows) => {
  'toptracks': {
    'track': [
      for (var i = 0; i < rows.length; i++)
        {
          'name': rows[i].$1,
          'artist': {'name': rows[i].$2},
          'playcount': '${rows[i].$3}',
          '@attr': {'rank': '${i + 1}'},
        },
    ],
  },
};

Map<String, dynamic> weeklyTracks(List<(String, String, int)> rows) => {
  'weeklytrackchart': {
    'track': [
      for (var i = 0; i < rows.length; i++)
        {
          'name': rows[i].$1,
          'artist': {'#text': rows[i].$2, 'mbid': ''},
          'playcount': '${rows[i].$3}',
          '@attr': {'rank': '${i + 1}'},
        },
    ],
  },
};

/// A disk that takes its time, and keeps count of what is written to it.
class SlowStore extends Store {
  final writes = <String>[];
  @override
  Future<void> write(String name, Object data) async {
    writes.add(name);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await super.write(name, data);
  }
}

void main() {
  group('reading what Last.fm sends', () {
    test('chart rows: top and weekly shapes, a lone item, a missing rank, the grey placeholder picture', () {
      final rows = parseChart(ChartKind.tracks, {
        'toptracks': {
          'track': [
            {
              'name': 'Afterglow',
              'playcount': '50',
              'artist': {'name': 'Velvet Circuit'},
              'image': [
                {'#text': 'https://img.test/a.png', 'size': 'large'},
              ],
              '@attr': {'rank': '1'},
            },
            {
              'name': 'Low Tide',
              'playcount': 7,
              'artist': {'#text': 'Aurora Fields'},
              'image': [
                {
                  'size': 'large',
                  '#text':
                      'https://img.test/2a96cbd8b46e442fc41c2b86b821562f.png',
                },
              ],
            },
          ],
        },
      });
      expect(rows.map((r) => [r.rank, r.name, r.artist, r.playcount]), [
        [1, 'Afterglow', 'Velvet Circuit', 50],
        [2, 'Low Tide', 'Aurora Fields', 7],
      ], reason: 'the second has no rank: its place in the list');
      expect(rows[0].image, 'https://img.test/a.png');
      expect(rows[1].image, isNull);

      final one = parseChart(ChartKind.artists, {
        'topartists': {
          'artist': {'name': 'Solo', 'playcount': '3'},
        },
      });
      expect(one.single.name, 'Solo', reason: 'one item comes as an object');
      expect(one.single.artist, isEmpty);

      final weekly = parseChart(ChartKind.albums, {
        'weeklyalbumchart': {
          'album': [
            {
              'artist': {'#text': 'X', 'mbid': ''},
              'name': 'Y',
              'playcount': '2',
              '@attr': {'rank': '4'},
            },
          ],
        },
      });
      expect(
        [weekly.single.rank, weekly.single.artist, weekly.single.name],
        [4, 'X', 'Y'],
      );
      expect(
        parseChart(ChartKind.artists, {
          'topartists': {'artist': <Object>[]},
        }),
        isEmpty,
      );
      expect(parseChart(ChartKind.artists, {}), isEmpty);
    });

    test('comparing with the period before: places gained, lost, kept, and new entries', () {
      ChartRow row(int rank, String name) =>
          ChartRow(rank: rank, name: name, artist: 'A', playcount: 10 - rank);
      final now = [row(1, 'a'), row(2, 'b'), row(3, 'c'), row(4, 'd')];
      final before = [row(1, 'B'), row(2, 'A'), row(4, 'd')]; // case is ignored
      final out = compareCharts(ChartKind.tracks, now, before);
      expect(out.map((r) => r.change), [1, -1, null, 0]);
      expect(out.map((r) => r.isNew), [false, false, true, false]);
      expect(out.map((r) => r.name), ['a', 'b', 'c', 'd']);
      // a previous chart cut at Last.fm's cap cannot say that a row it lacks is new
      final cut = compareCharts(ChartKind.tracks, now, before, truncated: true);
      expect(cut.map((r) => r.change), [1, -1, null, 0]);
      expect(cut.map((r) => r.isNew), [false, false, false, false]);
    });

    test(
      'the charts of parts of a range add up: plays summed, ranked again',
      () {
        ChartRow row(String name, int n, {String? image}) => ChartRow(
          rank: 1,
          name: name,
          artist: 'A',
          playcount: n,
          image: image,
        );
        final merged = mergeCharts(ChartKind.tracks, [
          [row('x', 5), row('y', 4)],
          [row('Y', 4, image: 'img'), row('z', 1)],
          [row('x', 1)],
        ]);
        expect(merged.map((r) => [r.rank, r.name, r.playcount]), [
          [1, 'y', 8],
          [2, 'x', 6],
          [3, 'z', 1],
        ]);
        expect(
          merged[0].image,
          'img',
          reason: 'a picture is kept from any part',
        );
      },
    );

    test(
      'new entries: those whose plays of all time are the plays of the period',
      () {
        ChartRow row(String name, int n) =>
            ChartRow(rank: 1, name: name, playcount: n);
        final period = [
          row('Kept', 50),
          row('Fresh', 30),
          row('Ghost', 9),
          row('Back', 7),
        ];
        final overall = {'kept': 400, 'fresh': 30, 'back': 12};
        expect(
          freshRows(ChartKind.artists, period, overall).map((r) => r.name),
          ['Fresh'],
          reason: 'Ghost is unknown to the all-time list, so it is not claimed',
        );
        // the period ended earlier: plays made since do not count against an entry
        expect(
          freshRows(
            ChartKind.artists,
            period,
            overall,
            after: {'kept': 350, 'back': 5, 'fresh': 0},
          ).map((r) => r.name),
          ['Kept', 'Fresh', 'Back'],
        );
      },
    );

    test('the word most titles share', () {
      ChartRow t(String name) => ChartRow(rank: 1, name: name, playcount: 1);
      final w = commonTitleWord([
        t('Midnight Rain'),
        t('Rain Check (Remix)'),
        t('Singing in the Rain'),
        t('Night Moves'),
        t('Another Night'),
        t('Remix Remix Version'),
        t('Мечта сердца'),
      ]);
      expect(w, ('rain', 3));
      expect(commonTitleWord([t('One'), t('Two')]), isNull);
      expect(
        commonTitleWord([
          t('Arcane (from the Animated Series)'),
          t('Jinx (Series Soundtrack)'),
          t('Vi (the series)'),
        ]),
        isNull,
        reason: 'soundtrack wording is not a word of the music',
      );
      expect(
        commonTitleWord([
          t('Remix A'),
          t('Remix B'),
          t('Remix C'),
          t('Remix D'),
        ]),
        isNull,
        reason: 'the marks of a version are not words',
      );
    });

    test(
      'tag streams: the heaviest tags, slice by slice, whatever the capitals',
      () {
        final series = tagSeries([
          [const FmTag('Pop', 10), const FmTag('rock', 4)],
          [
            const FmTag('pop', 6),
            const FmTag('indie', 5),
            const FmTag('rock', 1),
          ],
          const [],
        ], streams: 2);
        expect(series.names, ['Pop', 'indie'], reason: 'a tie goes by name');
        expect(series.values, [
          [10.0, 6.0, 0.0],
          [0.0, 5.0, 0.0],
        ]);
        expect(series.totals.map((t) => (t.name, t.count)), [
          ('Pop', 16),
          ('indie', 5),
          ('rock', 5),
        ]);
        expect(series.slices, 3);
        expect(series.variety, closeTo(1 - 16 / 26, 1e-9));
        final back = TagSeries.fromJson(series.toJson());
        expect(back.names, series.names);
        expect(back.values, series.values);
        expect(tagSeries(const []).variety, isNull);
      },
    );

    test('the tag streams: one outline for each tag, edge to edge, stacked round the middle', () {
      const series = TagSeries(
        ['pop', 'rock'],
        [
          [10, 0, 10, 4],
          [5, 5, 0, 4],
        ],
        [FmTag('pop', 24), FmTag('rock', 14)],
      );
      final g = StreamShapes(series, const Size(300, 220));
      expect([g.xs.first, g.xs.last], [0, 300]);
      expect(g.bands.length, 2);
      for (final b in g.bands) {
        expect(
          b.computeMetrics().length,
          1,
          reason: 'a band is one outline: drawn in two pieces, the first is closed by a straight line across the graph',
        );
      }
      for (var i = 0; i < 4; i++) {
        expect(
          g.bottom(0, i),
          closeTo(g.top(1, i), 1e-9),
          reason: 'the second tag starts where the first ends',
        );
        expect(
          (g.top(0, i) + g.bottom(1, i)) / 2,
          closeTo(g.mid, 1e-9),
          reason: 'stacked round the middle',
        );
      }
      expect(g.bottom(0, 0) - g.top(0, 0), closeTo(10 * g.scale, 1e-9));
      // where a tag weighs something it is filled; where it weighs nothing, or outside the stack, it is not
      final x2 = g.xs[2];
      expect(
        g.bands[0].contains(Offset(x2, g.top(0, 2) + 5 * g.scale)),
        isTrue,
      );
      expect(g.bands[1].contains(Offset(x2, g.bottom(0, 2) + 3)), isFalse);
      expect(g.bands[0].contains(Offset(x2, 215)), isFalse);
      expect(g.bands[1].contains(Offset(g.xs[0] + 1, g.mid - 60)), isFalse);
      // one slice alone is a flat band across the middle
      final one = StreamShapes(
        const TagSeries(
          ['a'],
          [
            [3],
          ],
          [FmTag('a', 3)],
        ),
        const Size(100, 80),
      );
      expect(one.xs, [15, 85]);
      expect(one.bands.single.computeMetrics().length, 1);
      expect(
        StreamShapes(const TagSeries([], [], []), const Size(100, 80)).bands,
        isEmpty,
      );
    });

    test('the slices of the period before: a year back for 1 year, else as many days as the period covers', () {
      final now = DateTime(2026, 10, 16, 14, 30);
      final year = const ChartSpan(ChartPeriod.year);
      final here = year.slices(now), back = year.previousSlices(now)!;
      expect(back.length, here.length);
      expect(back.first.$1, DateTime(2024, 10, 17));
      expect(back[1].$1, DateTime(2024, 11), reason: 'month for month');
      final week = const ChartSpan(ChartPeriod.week);
      expect(week.previousSlices(now)!.first, (
        DateTime(2026, 10, 3),
        DateTime(2026, 10, 4),
      ));
      final custom = ChartSpan(
        ChartPeriod.custom,
        from: DateTime(2026, 3, 1),
        to: DateTime(2026, 3, 10),
      );
      expect(custom.previousSlices(now)!.first, (
        DateTime(2026, 2, 19),
        DateTime(2026, 2, 20),
      ));
      expect(const ChartSpan(ChartPeriod.overall).previousSlices(now), isNull);
    });

    test('a graph keeps the counts of the period before', () {
      final g = ScrobbleGraph(
        [GraphBar(DateTime(2026, 1), DateTime(2026, 2), 5)],
        DateTime(2026, 3),
        previousTotal: 9,
        previous: const [7],
      );
      expect(g.peakWithPrevious, 7);
      final back = ScrobbleGraph.fromJson(g.toJson());
      expect(back.previous, [7]);
      expect(back.previousTotal, 9);
      expect(
        ScrobbleGraph.fromJson({'bars': <Object>[], 'at': 0}).previous,
        isNull,
      );
    });

    test(
      'the period before has the same length and ends where this one starts',
      () {
        final now = DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000);
        expect(ChartPeriod.week.previous(now), (
          1700000000 - 14 * 86400,
          1700000000 - 7 * 86400,
        ));
        expect(
          ChartPeriod.year.previous(now)!.$2 -
              ChartPeriod.year.previous(now)!.$1,
          365 * 86400,
        );
        expect(ChartPeriod.overall.previous(now), isNull);
      },
    );

    test('wiki text: no tags, no "Read more" link, entities decoded, no license line', () {
      expect(
        cleanWiki(
          'Olivia &quot;Liv&quot; &amp; friends&#39; <b>debut</b>.<br />Next line. '
          '<a href="https://www.last.fm/music/x">Read more on Last.fm</a>. '
          'User-contributed text is available under the Creative Commons By-SA License; additional terms may apply.',
        ),
        'Olivia "Liv" & friends\' debut.\nNext line.',
      );
      expect(cleanWiki(''), '');
      expect(cleanWiki('a\n\n\n\nb'), 'a\n\nb');
    });

    test('profile totals', () {
      final s = FmUserStats.parse({
        'name': 'bob',
        'playcount': '123456',
        'artist_count': '2345',
        'album_count': '4567',
        'track_count': '9876',
        'registered': {'unixtime': '1200000000', '#text': 1200000000},
      });
      expect(
        [s.scrobbles, s.artists, s.albums, s.tracks],
        [123456, 2345, 4567, 9876],
      );
      expect(s.registered, 1200000000);
      final back = FmUserStats.fromJson(s.toJson());
      expect(back.scrobbles, 123456);
      expect(back.registered, 1200000000);
      expect(
        FmUserStats.parse({}).scrobbles,
        0,
        reason: 'a bare reply is zeros',
      );
    });

    test('details of a track, an artist and an album', () {
      final t = FmDetails.parseTrack({
        'name': 'love is embarrassing',
        'url':
            'https://www.last.fm/music/Olivia+Rodrigo/_/love+is+embarrassing',
        'duration': '154000',
        'listeners': '874107',
        'playcount': '20138316',
        'userplaycount': '41',
        'userloved': '1',
        'artist': {'name': 'Olivia Rodrigo', 'url': 'x'},
        'album': {
          'title': 'GUTS',
          'image': [
            {'#text': 'https://img.test/guts.png', 'size': 'large'},
          ],
        },
        'toptags': {
          'tag': [
            {'name': 'pop rock', 'url': 'x'},
            {'name': '2023', 'url': 'y'},
          ],
        },
        'wiki': {
          'summary': 'Short. <a href="x">Read more on Last.fm</a>',
          'content':
              'Long text &amp; more. <a href="x">Read more on Last.fm</a>',
        },
      });
      expect(t.kind, FmKind.track);
      expect(
        [t.name, t.artist, t.album],
        ['love is embarrassing', 'Olivia Rodrigo', 'GUTS'],
      );
      expect(
        [t.listeners, t.playcount, t.userPlaycount, t.duration],
        [874107, 20138316, 41, 154],
      );
      expect(t.loved, isTrue);
      expect(t.tags, ['pop rock', '2023']);
      expect(
        t.text,
        'Long text & more.',
        reason: 'the whole article when there is one',
      );
      expect(t.image, 'https://img.test/guts.png');

      final noWiki = FmDetails.parseTrack({
        'name': 'x',
        'artist': {'name': 'y'},
        'userloved': '0',
        'toptags': {
          'tag': {'name': 'lone'},
        },
        'wiki': {'summary': 'Only the summary.'},
      });
      expect(noWiki.text, 'Only the summary.');
      expect(noWiki.loved, isFalse);
      expect(noWiki.tags, ['lone'], reason: 'one tag comes as an object');
      expect(noWiki.userPlaycount, isNull);
      expect(noWiki.duration, isNull);

      final a = FmDetails.parseArtist({
        'name': 'Olivia Rodrigo',
        'stats': {
          'listeners': '3389100',
          'playcount': '709862122',
          'userplaycount': '1276',
        },
        'tags': {'tag': <Object>[]},
        'bio': {'summary': 'Born in 2003.', 'content': ''},
      });
      expect(
        [a.listeners, a.playcount, a.userPlaycount],
        [3389100, 709862122, 1276],
      );
      expect(
        a.text,
        'Born in 2003.',
        reason: 'an empty article falls back to the summary',
      );
      expect(a.tags, isEmpty);

      final al = FmDetails.parseAlbum({
        'name': 'GUTS',
        'artist': 'Olivia Rodrigo',
        'listeners': '1969660',
        'playcount': '192362845',
        'userplaycount': 401,
        'tags': {
          'tag': [
            {'name': 'pop'},
          ],
        },
      });
      expect(
        [al.name, al.artist, al.userPlaycount, al.listeners],
        ['GUTS', 'Olivia Rodrigo', 401, 1969660],
      );
      expect(al.text, isEmpty);
    });

    test('graph slices: contiguous, end with today, and the right number per period', () {
      final now = DateTime(2026, 10, 16, 14, 30);
      for (final p in ChartPeriod.values) {
        final s = graphSlices(p, now, since: DateTime(2019, 5, 3));
        for (var i = 0; i + 1 < s.length; i++) {
          expect(s[i].$2, s[i + 1].$1, reason: '${p.name}: no gaps');
        }
        expect(
          s.last.$2.isAfter(now),
          isTrue,
          reason: '${p.name}: runs past now',
        );
      }
      final week = graphSlices(ChartPeriod.week, now);
      expect(week.length, 7);
      expect(week.first.$1, DateTime(2026, 10, 10));
      expect(
        week.last.$2,
        DateTime(2026, 10, 17),
        reason: 'to the end of today',
      );
      expect(graphSlices(ChartPeriod.month, now).length, 10);
      expect(
        graphSlices(ChartPeriod.month, now).first.$1,
        DateTime(2026, 9, 17),
      );
      expect(graphSlices(ChartPeriod.quarter, now).length, 13);
      expect(graphSlices(ChartPeriod.half, now).length, 13);
      final year = graphSlices(ChartPeriod.year, now);
      expect(year.length, 13, reason: '11 whole months and the two ends');
      expect(
        year.first.$1,
        DateTime(2025, 10, 17),
        reason: 'the year starts 365 days before the end of today',
      );
      expect(year.first.$2, DateTime(2025, 11), reason: 'a part of October');
      expect(year[1].$1, DateTime(2025, 11));
      expect(year.last.$1, DateTime(2026, 10));
      expect(year.last.$2, DateTime(2026, 10, 17));
      expect(
        dayNumber(year.last.$2) - dayNumber(year.first.$1),
        365,
        reason: 'the bars add up to the year, not to a few days more or less',
      );
      final all = graphSlices(
        ChartPeriod.overall,
        now,
        since: DateTime(2019, 5, 3),
      );
      expect(
        [all.first.$1.year, all.last.$1.year, all.length],
        [2019, 2026, 8],
      );
      expect(
        graphSlices(ChartPeriod.overall, now, since: DateTime(2001)).length,
        15,
        reason: 'at most 15 years',
      );
      expect(graphSlices(ChartPeriod.overall, now).length, 1);
    });

    test('top tags', () {
      final tags = parseTopTags({
        'toptags': {
          'tag': [
            {'name': 'rock', 'count': 100},
            {'name': 'indie', 'count': '40'},
            {'name': '', 'count': 1},
          ],
        },
      });
      expect(tags.map((t) => [t.name, t.count]), [
        ['rock', 100],
        ['indie', 40],
      ]);
    });
  });

  group('against a Last.fm double', () {
    late FakeLastFm api;
    late Library lib;
    late LastFm fm;
    late Directory tmp;

    setUp(() async {
      api = FakeLastFm();
      await api.start();
      tmp = Directory.systemTemp.createTempSync('lfm-charts-');
      final store = Store();
      await store.initAt(tmp.path);
      lib = Library(store);
      fm = LastFm(
        lib,
        baseUrl: api.base,
        authBase: 'https://example.test/auth/',
      );
      fm.setKeys('KEY', 'shhh');
    });
    tearDown(() async {
      fm.dispose();
      await api.stop();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      tmp.deleteSync(recursive: true);
    });

    Future<void> connect() async {
      await fm.completeAuth(await fm.getToken());
      await fm.flush();
    }

    Map<String, dynamic> info() => {
      'user': {
        'name': 'bob',
        'playcount': '123456',
        'artist_count': '2345',
        'album_count': '4567',
        'track_count': '9876',
        'registered': {'unixtime': '1200000000', '#text': 1200000000},
      },
    };

    test('profile totals: fetched, kept on disk, forgotten on disconnect; a failure is not a scrobbling error', () async {
      await connect();
      api.overrides['user.getInfo'] = (_) => info();
      await fm.refreshStats();
      expect(api.of('user.getInfo').single['user'], 'bob');
      expect(fm.stats!.scrobbles, 123456);
      expect(
        [fm.stats!.artists, fm.stats!.albums, fm.stats!.tracks],
        [2345, 4567, 9876],
      );
      expect(fm.statsError, isNull);

      var calls = 0;
      fm.addListener(() => calls++);
      await fm.refreshStatsIfStale();
      expect(api.of('user.getInfo').length, 1, reason: 'fresh: no new request');
      expect(calls, 0);

      final again = LastFm(lib, baseUrl: api.base);
      await again.loadCachedStats();
      expect(again.stats!.scrobbles, 123456, reason: 'survives a restart');
      expect(again.stats!.registered, 1200000000);
      again.dispose();

      api.overrides['user.getInfo'] = (_) => {
        'error': 29,
        'message': 'Rate limit exceeded',
      };
      await fm.refreshStats();
      expect(fm.statsError, 'Rate limit exceeded');
      expect(fm.stats!.scrobbles, 123456, reason: 'the old figures stay');
      expect(fm.lastError, isNull, reason: 'scrobbling is fine');

      fm.disconnect();
      expect(fm.stats, isNull);
      final other = LastFm(lib, baseUrl: api.base);
      await other.loadCachedStats();
      expect(other.stats, isNull, reason: 'not connected: nothing shown');
      other.dispose();
    });

    test('totals of another account are not loaded from the cache', () async {
      await connect();
      api.overrides['user.getInfo'] = (_) => info();
      await fm.refreshStats();
      lib.cfgSet('lastfm.user', 'alice');
      final other = LastFm(lib, baseUrl: api.base);
      await other.loadCachedStats();
      expect(other.stats, isNull);
      other.dispose();
    });

    test('charts: the period and the size are sent; ranges are sent as Unix seconds', () async {
      await connect();
      api.overrides['user.getTopArtists'] = (_) => {
        'topartists': {
          '@attr': {'user': 'bob', 'total': '1063', 'page': '1'},
          'artist': [
            {
              'name': 'Velvet Circuit',
              'playcount': '120',
              '@attr': {'rank': '1'},
            },
            {
              'name': 'Aurora Fields',
              'playcount': '80',
              '@attr': {'rank': '2'},
            },
          ],
        },
      };
      api.overrides['user.getWeeklyAlbumChart'] = (_) => {
        'weeklyalbumchart': {
          'album': [
            {
              'artist': {'#text': 'Velvet Circuit'},
              'name': 'Night Drive',
              'playcount': '9',
              '@attr': {'rank': '1'},
            },
          ],
        },
      };
      final top = await fm.topChart(ChartKind.artists, ChartPeriod.quarter);
      expect(top.total, 1063, reason: 'how many artists there are in all');
      expect(top.rows.map((r) => [r.rank, r.name, r.playcount]), [
        [1, 'Velvet Circuit', 120],
        [2, 'Aurora Fields', 80],
      ]);
      final c = api.of('user.getTopArtists').single;
      expect([c['user'], c['period'], c['limit']], ['bob', '3month', '100']);

      final range = await fm.rangeChart(ChartKind.albums, 1000, 2000);
      expect(range.single.artist, 'Velvet Circuit');
      final r = api.of('user.getWeeklyAlbumChart').single;
      expect([r['from'], r['to'], r['user']], ['1000', '2000', 'bob']);
    });

    test('the scrobble graph counts each slice with a page of one', () async {
      await connect();
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          'track': <Object>[],
          '@attr': {'total': '${int.parse(p['from']!) % 1000}'},
        },
      };
      final now = DateTime(2026, 10, 16, 14, 30);
      const week = ChartSpan(ChartPeriod.week);
      final g = await fm.scrobbleGraph(week, now: now);
      final slices = graphSlices(ChartPeriod.week, now);
      expect(g.bars.length, 7);
      for (var i = 0; i < 7; i++) {
        final from = slices[i].$1.millisecondsSinceEpoch ~/ 1000;
        expect(
          g.bars[i].count,
          from % 1000,
          reason: 'bar $i counts its own slice',
        );
        expect(g.bars[i].from, slices[i].$1);
      }
      expect(g.total, g.bars.fold<int>(0, (s, b) => s + b.count));
      expect(
        g.previousTotal,
        week.previous(now)!.$1 % 1000,
        reason: 'one more count: the week before',
      );
      final calls = api.of('user.getRecentTracks');
      expect(calls.length, 8, reason: '7 bars and the week before');
      expect(
        calls.every((c) => c['limit'] == '1' && c['user'] == 'bob'),
        isTrue,
      );

      // saved and read back
      final back = ScrobbleGraph.fromJson(g.toJson());
      expect(back.total, g.total);
      expect(back.previousTotal, g.previousTotal);
      expect(back.bars.first.from, g.bars.first.from);
    });

    test('all time starts at the year the account was made, and stops at the first failing slice', () async {
      await connect();
      api.overrides['user.getInfo'] = (_) => {
        'user': {
          'name': 'bob',
          'playcount': '5',
          'registered': {
            'unixtime':
                '${DateTime(2024, 3, 1).millisecondsSinceEpoch ~/ 1000}',
          },
        },
      };
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          'track': <Object>[],
          '@attr': {'total': '3'},
        },
      };
      final now = DateTime(2026, 10, 16);
      final g = await fm.scrobbleGraph(
        const ChartSpan(ChartPeriod.overall),
        now: now,
      );
      expect(g.bars.map((b) => b.from.year), [2024, 2025, 2026]);
      expect(g.previousTotal, isNull, reason: 'nothing before all time');
      expect(api.of('user.getInfo').length, 1);

      api.overrides['user.getRecentTracks'] = (p) => {
        'error': 29,
        'message': 'Rate limit exceeded',
      };
      expect(
        () => fm.scrobbleGraph(const ChartSpan(ChartPeriod.week), now: now),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', 29)),
      );
    });

    test('an artist\'s tags, with how strongly each is tied to it', () async {
      api.overrides['artist.getTopTags'] = (_) => {
        'toptags': {
          'tag': [
            {'name': 'rock', 'count': 100, 'url': 'x'},
            {'name': 'indie', 'count': '61', 'url': 'y'},
          ],
          '@attr': {'artist': 'Band'},
        },
      };
      final t = await fm.artistTags('Band');
      expect(t.map((x) => [x.name, x.count]), [
        ['rock', 100],
        ['indie', 61],
      ]);
      final c = api.of('artist.getTopTags').single;
      expect([c['artist'], c['autocorrect']], ['Band', '1']);
      expect(c.containsKey('username'), isFalse, reason: 'a key is enough');
    });

    test(
      'the first scrobble of a period is the last page of a page-size-one list',
      () async {
        await connect();
        api.overrides['user.getRecentTracks'] = (p) => p['page'] == null
            ? {
                'recenttracks': {
                  'track': <Object>[],
                  '@attr': {'total': '4821'},
                },
              }
            : {
                'recenttracks': {
                  'track': [
                    {
                      'name': 'Hellfire',
                      'artist': {'#text': 'FEVER 333'},
                      'album': {'#text': 'Arcane'},
                      'date': {'uts': '1735761000'},
                    },
                  ],
                  '@attr': {'total': '4821'},
                },
              };
        final e = await fm.firstScrobble(1735689600, 1767225600);
        expect(
          [e!.title, e.artist, e.album, e.playedAt],
          ['Hellfire', 'FEVER 333', 'Arcane', 1735761000],
        );
        final last = api.of('user.getRecentTracks').last;
        expect(
          [last['page'], last['limit'], last['from'], last['to']],
          ['4821', '1', '1735689600', '1767225600'],
        );

        api.overrides['user.getRecentTracks'] = (_) => {
          'recenttracks': {
            'track': <Object>[],
            '@attr': {'total': '0'},
          },
        };
        expect(await fm.firstScrobble(1, 2), isNull, reason: 'nothing then');
      },
    );

    test('loved tracks in a period: pages of newest first, stopping before the start', () async {
      await connect();
      api.overrides['user.getLovedTracks'] = (p) => {
        'lovedtracks': {
          'track': [
            for (final at in p['page'] == '1' ? [500, 400, 300] : [200, 100])
              {
                'name': 'T$at',
                'date': {'uts': '$at'},
              },
          ],
          '@attr': {'total': '5', 'totalPages': '2'},
        },
      };
      expect(await fm.lovedBetween(250, 450), 2, reason: '400 and 300');
      expect(
        api.of('user.getLovedTracks').length,
        2,
        reason: 'page 2 holds the first one before the start, so there is no page 3',
      );
      expect(await fm.lovedBetween(0, 1000), 5);
      expect(
        await fm.lovedBetween(0, 0, all: true),
        5,
        reason: 'all time: the total',
      );
    });

    test('average track length is weighted by plays and asked once', () async {
      await connect();
      api.overrides['user.getTopTracks'] = (_) => {
        'toptracks': {
          'track': [
            {'name': 'a', 'playcount': '30', 'duration': '200'},
            {'name': 'b', 'playcount': '10', 'duration': '280'},
            {'name': 'c', 'playcount': '99', 'duration': '0'},
          ],
        },
      };
      expect(await fm.averageTrackSeconds(), closeTo(220, 1e-9));
      expect(await fm.averageTrackSeconds(), closeTo(220, 1e-9));
      expect(api.of('user.getTopTracks').length, 1);
    });

    test('scanning every scrobble: pages of 200, counted by weekday, hour and day; busy pages are retried', () async {
      await connect();
      // 2026-10-12 is a Monday. Page 1 has a now-playing entry that has no time.
      int ts(int day, int hour) =>
          DateTime(2026, 10, day, hour, 30).millisecondsSinceEpoch ~/ 1000;
      final pages = {
        '1': [
          {
            'name': 'now',
            '@attr': {'nowplaying': 'true'},
          },
          {
            'name': 'a',
            'date': {'uts': '${ts(12, 9)}'},
          },
          {
            'name': 'b',
            'date': {'uts': '${ts(12, 21)}'},
          },
        ],
        '2': [
          {
            'name': 'c',
            'date': {'uts': '${ts(13, 9)}'},
          },
          {
            'name': 'd',
            'date': {'uts': '${ts(14, 23)}'},
          },
        ],
        '3': [
          {
            'name': 'e',
            'date': {'uts': '${ts(20, 9)}'},
          },
        ],
      };
      var busy = 1; // page 2 is refused once
      api.overrides['user.getRecentTracks'] = (p) {
        if (p['page'] == '2' && busy-- > 0) {
          return {'error': 29, 'message': 'Rate limit exceeded'};
        }
        return {
          'recenttracks': {
            'track': pages[p['page']],
            '@attr': {'total': '5', 'totalPages': '3', 'page': p['page']},
          },
        };
      };
      final seen = <String>[];
      final r = await fm.scanScrobbles(
        1,
        2,
        onProgress: (d, n) => seen.add('$d/$n'),
        retryAfter: Duration.zero,
      );
      expect(
        r.total,
        5,
        reason: 'the now-playing entry has no time and is not counted',
      );
      // Oct 12 2026 is a Monday: a and b on Mon, c and e on Tue (13th, 20th), d on Wed
      expect(r.weekdays, [2, 2, 1, 0, 0, 0, 0]);
      expect([r.hours[9], r.hours[21], r.hours[23]], [3, 1, 1]);
      expect(r.hours.fold<int>(0, (a, b) => a + b), 5);
      expect(r.activeDays, 4, reason: 'the 12th, 13th, 14th and 20th');
      expect(r.longestStreak, 3, reason: 'the 12th to the 14th');
      expect(r.busiestWeekday, 0, reason: 'Monday and Tuesday tie: the first');
      expect(r.busiestHour, 9);
      final best = r.busiestDay!;
      expect(best.$2, 2);
      expect(r.first, ts(12, 9));
      expect(r.last, ts(20, 9));
      final back = ScanResult.fromJson(r.toJson());
      expect(
        [back.total, back.activeDays, back.longestStreak, back.first],
        [5, 4, 3, ts(12, 9)],
      );
      expect(back.weekdays, r.weekdays);
      expect(back.hours, r.hours);
      expect(seen.last, '3/3');
      expect(seen.first, '1/3');
      final calls = api.of('user.getRecentTracks');
      expect(
        calls.every(
          (c) => c['limit'] == '200' && c['from'] == '1' && c['to'] == '2',
        ),
        isTrue,
      );
      expect(calls.length, 4, reason: '3 pages and the retry of page 2');
    });

    test('a scan can be cancelled, and a hard error stops it', () async {
      await connect();
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          'track': [
            {
              'name': 'x',
              'date': {'uts': '1700000000'},
            },
          ],
          '@attr': {'total': '600', 'totalPages': '3', 'page': p['page']},
        },
      };
      expect(
        () => fm.scanScrobbles(1, 2, cancelled: () => true),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', -3)),
      );
      api.overrides['user.getRecentTracks'] = (p) => p['page'] == '1'
          ? {
              'recenttracks': {
                'track': <Object>[],
                '@attr': {'total': '600', 'totalPages': '3'},
              },
            }
          : {'error': 8, 'message': 'Operation failed'};
      expect(
        () => fm.scanScrobbles(1, 2, retryAfter: Duration.zero),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', 8)),
      );
    });

    test('details: the user is sent only when connected, names are corrected, a missing page is error 6', () async {
      api.overrides['track.getInfo'] = (p) => {
        'track': {
          'name': 'Afterglow',
          'artist': {'name': 'Velvet Circuit'},
          'listeners': '10',
          'playcount': '20',
          if (p.containsKey('username')) 'userplaycount': '3',
        },
      };
      api.overrides['artist.getInfo'] = (_) => {
        'artist': {
          'name': 'Velvet Circuit',
          'stats': {'listeners': '1', 'playcount': '2'},
        },
      };
      api.overrides['album.getInfo'] = (_) => {
        'error': 6,
        'message': 'Album not found',
      };

      var d = await fm.trackDetails('velvet circuit', 'afterglow');
      var c = api.of('track.getInfo').last;
      expect(
        [c['artist'], c['track'], c['autocorrect']],
        ['velvet circuit', 'afterglow', '1'],
      );
      expect(
        c.containsKey('username'),
        isFalse,
        reason: 'not connected: a key is enough',
      );
      expect(d.userPlaycount, isNull);
      expect(d.name, 'Afterglow');

      await connect();
      d = await fm.trackDetails('Velvet Circuit', 'Afterglow');
      c = api.of('track.getInfo').last;
      expect(c['username'], 'bob');
      expect(d.userPlaycount, 3);
      expect((await fm.artistDetails('Velvet Circuit')).playcount, 2);
      expect(api.of('artist.getInfo').single['username'], 'bob');
      expect(
        () => fm.albumDetails('Velvet Circuit', 'Nope'),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', 6)),
      );
      api.overrides['track.getInfo'] = (_) => <String, dynamic>{};
      expect(
        () => fm.trackDetails('a', 'b'),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', 6)),
        reason: 'a reply without the track is "not found" too',
      );
    });

    test('a track\'s cover is the picture of its album, asked once, not remembered when it failed, and dropped when nobody waits for it', () async {
      var healthy = true;
      api.overrides['track.getInfo'] = (p) => healthy
          ? {
              'track': {
                'name': p['track'],
                'artist': {'name': p['artist']},
                'album': {
                  'title': 'Night Drive',
                  'image': [
                    {
                      'size': 'large',
                      '#text': 'https://img.test/${p['track']}.png',
                    },
                    {
                      'size': 'extralarge',
                      '#text': 'https://img.test/${p['track']}-big.png',
                    },
                  ],
                },
              },
            }
          : {'error': 6, 'message': 'Track not found'};
      int asked() => api.of('track.getInfo').length;

      expect(
        await fm.trackCover('Velvet Circuit', 'Afterglow'),
        'https://img.test/Afterglow.png',
      );
      expect(
        await fm.trackCover('velvet circuit', 'AFTERGLOW'),
        'https://img.test/Afterglow.png',
      );
      expect(asked(), 1, reason: 'kept for the session, whatever the case');

      healthy = false;
      expect(await fm.trackCover('Velvet Circuit', 'Low Tide'), isNull);
      healthy = true;
      expect(
        await fm.trackCover('Velvet Circuit', 'Low Tide'),
        'https://img.test/Low Tide.png',
        reason: 'a failure is asked again',
      );
      expect(asked(), 3);

      // ten ask at once: three are sent, and the seven that wait are dropped when their rows are gone
      final before = asked();
      final covers = await Future.wait([
        for (var i = 0; i < 10; i++)
          fm.trackCover('Velvet Circuit', 'Song $i', cancelled: () => i >= 3),
      ]);
      expect(asked() - before, 3);
      expect(covers.take(3), everyElement(isNotNull));
      expect(covers.skip(3), everyElement(isNull));
      expect(
        await fm.trackCover('Velvet Circuit', 'Song 5'),
        'https://img.test/Song 5.png',
        reason: 'a dropped one is asked for when it is wanted again',
      );
    });

    test('an artist\'s top tracks, top albums and similar artists, and an album\'s track list', () async {
      api.overrides['artist.getTopTracks'] = (p) => {
        'toptracks': {
          'track': [
            {
              'name': 'HUMBLE.',
              'playcount': '32377506',
              'listeners': '2348889',
              'artist': {'name': 'Kendrick Lamar'},
              'image': [
                {
                  'size': 'large',
                  '#text': 'https://img.test/174s/2a96cbd8b46e442fc41c2b86b821562f.png',
                },
              ],
            },
            {
              'name': 'DNA.',
              'playcount': 30000000,
              'listeners': 2000000,
              'artist': {'name': 'Kendrick Lamar'},
              '@attr': {'rank': '2'},
            },
          ],
        },
      };
      final tracks = await fm.artistTopTracks('Kendrick Lamar', limit: 20);
      expect(api.of('artist.getTopTracks').single['limit'], '20');
      expect(api.of('artist.getTopTracks').single['artist'], 'Kendrick Lamar');
      expect(
        tracks.map((t) => [t.rank, t.name, t.artist, t.playcount, t.listeners]),
        [
          [1, 'HUMBLE.', 'Kendrick Lamar', 32377506, 2348889],
          [2, 'DNA.', 'Kendrick Lamar', 30000000, 2000000],
        ],
      );
      expect(
        tracks.first.image,
        isNull,
        reason: 'the grey placeholder is no picture',
      );

      api.overrides['artist.getTopAlbums'] = (_) => {
        'topalbums': {
          'album': [
            {
              'name': 'DAMN.',
              'playcount': 211078239,
              'artist': {'name': 'Kendrick Lamar'},
              'image': [
                {'size': 'large', '#text': 'https://img.test/damn.png'},
              ],
            },
          ],
        },
      };
      final albums = await fm.artistTopAlbums('Kendrick Lamar');
      expect(albums.single.name, 'DAMN.');
      expect(albums.single.playcount, 211078239);
      expect(albums.single.image, 'https://img.test/damn.png');

      api.overrides['artist.getSimilar'] = (_) => {
        'similarartists': {
          'artist': [
            {'name': 'Baby Keem', 'match': '1'},
            {'name': 'Isaiah Rashad', 'match': '0.6489'},
          ],
        },
      };
      final similar = await fm.similarArtists('Kendrick Lamar');
      expect(similar.map((a) => [a.name, a.match]), [
        ['Baby Keem', 1.0],
        ['Isaiah Rashad', 0.6489],
      ]);
      expect(similar.first.artist, isEmpty, reason: 'an artist has no artist');

      api.overrides['album.getInfo'] = (_) => {
        'album': {
          'name': 'GNX',
          'artist': 'Kendrick Lamar',
          'tracks': {
            'track': [
              {
                'name': 'wacced out murals',
                'duration': 317,
                '@attr': {'rank': 1},
                'artist': {'name': 'Kendrick Lamar'},
              },
              {
                'name': 'squabble up',
                'duration': null,
                '@attr': {'rank': 2},
                'artist': {'name': 'Kendrick Lamar'},
              },
            ],
          },
        },
      };
      final album = await fm.albumDetails('Kendrick Lamar', 'GNX');
      expect(album.tracks.map((t) => [t.rank, t.name, t.seconds]), [
        [1, 'wacced out murals', 317],
        [2, 'squabble up', null],
      ]);
      // one track comes as an object, not a list; none as no tracks
      api.overrides['album.getInfo'] = (_) => {
        'album': {
          'name': 'Single',
          'tracks': {
            'track': {'name': 'Only', 'duration': '200'},
          },
        },
      };
      final one = await fm.albumDetails('A', 'Single');
      expect(one.tracks.single.name, 'Only');
      expect(one.tracks.single.seconds, 200);
      api.overrides['album.getInfo'] = (_) => {
        'album': {'name': 'Bare'},
      };
      expect((await fm.albumDetails('A', 'Bare')).tracks, isEmpty);
    });
  });

  group('time spans', () {
    test(
      'a span has a range, the period before it, and slices for the graph',
      () {
        final now = DateTime(2026, 10, 16, 14, 30);
        final nowS = now.millisecondsSinceEpoch ~/ 1000;
        const week = ChartSpan(ChartPeriod.week);
        expect(week.range(now), (nowS - 7 * 86400, nowS));
        expect(week.previous(now), (nowS - 14 * 86400, nowS - 7 * 86400));
        expect(week.key, 'week');
        expect(const ChartSpan(ChartPeriod.overall).previous(now), isNull);
        expect(
          const ChartSpan(ChartPeriod.overall)
              .range(now, since: DateTime(2019, 5, 3))
              .$1,
          DateTime(2019, 5, 3).millisecondsSinceEpoch ~/ 1000,
        );

        final custom = ChartSpan(
          ChartPeriod.custom,
          from: DateTime(2026, 10, 1),
          to: DateTime(2026, 10, 14),
        );
        expect(custom.isCustom, isTrue);
        expect(custom.key, 'custom:2026-10-01:2026-10-14');
        // both days are in the range: from midnight of the 1st to midnight of the 15th
        expect(custom.range(now), (
          DateTime(2026, 10, 1).millisecondsSinceEpoch ~/ 1000,
          DateTime(2026, 10, 15).millisecondsSinceEpoch ~/ 1000,
        ));
        final before = custom.previous(now)!;
        expect(
          before.$2,
          custom.range(now).$1,
          reason: 'ends where the range starts',
        );
        expect(
          before.$2 - before.$1,
          custom.range(now).$2 - custom.range(now).$1,
          reason: 'as long',
        );
        expect(
          const ChartSpan(ChartPeriod.custom).isCustom,
          isFalse,
          reason: 'no days given',
        );
        expect(parseYmd('2026-10-01'), DateTime(2026, 10, 1));
        expect(parseYmd('nonsense'), isNull);
        expect(parseYmd(null), isNull);
      },
    );

    test('custom slices follow the length: days, a few days, months, quarters, years; the ends are cut to the range', () {
      final now = DateTime(2026, 10, 16);
      List<(DateTime, DateTime)> of(DateTime a, DateTime b) =>
          ChartSpan(ChartPeriod.custom, from: a, to: b).slices(now);
      void contiguous(List<(DateTime, DateTime)> s, DateTime a, DateTime b) {
        expect(s.first.$1, a);
        expect(
          s.last.$2,
          DateTime(b.year, b.month, b.day + 1),
          reason: 'to the end of the last day',
        );
        for (var i = 0; i + 1 < s.length; i++) {
          expect(s[i].$2, s[i + 1].$1);
        }
      }

      var a = DateTime(2026, 10, 1), b = DateTime(2026, 10, 14);
      var s = of(a, b);
      expect(s.length, 14, reason: 'up to 15 days: a bar a day');
      contiguous(s, a, b);

      a = DateTime(2026, 8, 1);
      b = DateTime(2026, 9, 29); // 60 days
      s = of(a, b);
      expect(s.length, inInclusiveRange(10, 13), reason: 'about 12 bars');
      contiguous(s, a, b);

      a = DateTime(2025, 11, 20);
      b = DateTime(2026, 10, 16); // about 11 months
      s = of(a, b);
      expect(s.length, 12, reason: 'a bar a month, the first and last cut');
      expect(s.first, (DateTime(2025, 11, 20), DateTime(2025, 12, 1)));
      expect(s[1].$1, DateTime(2025, 12, 1));
      contiguous(s, a, b);

      a = DateTime(2023, 2, 10);
      b = DateTime(2026, 10, 16); // about 3.7 years
      s = of(a, b);
      expect(s.first, (
        DateTime(2023, 2, 10),
        DateTime(2023, 4, 1),
      ), reason: 'quarters');
      contiguous(s, a, b);

      a = DateTime(2012, 6, 1);
      b = DateTime(2026, 10, 16);
      s = of(a, b);
      expect(s.length, 15, reason: 'years, at most the last 15');
      expect(
        s.first.$1,
        DateTime(2012, 6, 1).isAfter(DateTime(2012))
            ? s.first.$1
            : DateTime(2012),
      );
      expect(s.last.$2, DateTime(2026, 10, 17));
    });

    test('the tag cloud: each artist gives its plays to its top five tags, by how strongly they are tied to it', () {
      List<FmTag> t(List<(String, int)> l) => [
        for (final (n, c) in l) FmTag(n, c),
      ];
      final cloud = weighTags([
        (50, t([('rock', 100), ('Pop', 60), ('seen live', 90), ('weak', 10)])),
        (
          30,
          t([
            ('pop', 100),
            ('jazz', 20),
            ('a', 90),
            ('b', 80),
            ('c', 70),
            ('d', 60),
            ('e', 50),
          ]),
        ),
      ]);
      // 'seen live' is about the listener and 'weak' is under 20; the second artist's 6th tag ('d') is past its top five
      expect(cloud.map((x) => [x.name, x.count]), [
        ['Pop', 60], // 50 × .6 + 30 × 1.0, spelled as first seen
        ['rock', 50],
        ['a', 27],
        ['b', 24],
        ['c', 21],
        ['jazz', 6],
      ]);
      expect(weighTags([]), isEmpty);
      expect(
        weighTags([
          (1000, t([('x', 100)])),
          (1, t([('y', 100)])),
        ], limit: 1).single.name,
        'x',
      );
    });
  });

  group('the Charts controller', () {
    late FakeLastFm api;
    late Library lib;
    late LastFm fm;
    late Directory tmp;
    late ChartsController ch;

    setUp(() async {
      api = FakeLastFm();
      await api.start();
      tmp = Directory.systemTemp.createTempSync('lfm-ctl-');
      final store = Store();
      await store.initAt(tmp.path);
      lib = Library(store);
      fm = LastFm(
        lib,
        baseUrl: api.base,
        authBase: 'https://example.test/auth/',
      );
      fm.setKeys('KEY', 'shhh');
      await fm.completeAuth(await fm.getToken());
      await fm.flush();
      lib.cfgSet('charts.mode', 'tracks', notify: false);
      lib.cfgSet('charts.period', 'week', notify: false);
      api.overrides['user.getTopTracks'] = (_) => {
        'toptracks': {
          '@attr': {'total': '321'},
          ...topTracks([
            ('Alpha', 'Ann', 50),
            ('Beta', 'Bob', 30),
            ('Gamma', 'Cy', 20),
            ('Delta', 'Di', 10),
          ])['toptracks']!,
        },
      };
      api.overrides['user.getWeeklyTrackChart'] = (_) => weeklyTracks([
        ('Beta', 'Bob', 40),
        ('Alpha', 'Ann', 35),
        ('Zed', 'Zo', 25),
        ('Delta', 'Di', 15),
      ]);
      api.overrides['user.getTopArtists'] = (_) => {
        'topartists': {
          '@attr': {'total': '77'},
          'artist': [
            {
              'name': 'Ann',
              'playcount': '50',
              '@attr': {'rank': '1'},
            },
            {
              'name': 'Bob',
              'playcount': '30',
              '@attr': {'rank': '2'},
            },
          ],
        },
      };
      api.overrides['user.getTopAlbums'] = (_) => {
        'topalbums': {
          'album': [
            {
              'name': 'One',
              'artist': {'name': 'Ann'},
              'playcount': '9',
              '@attr': {'rank': '1'},
            },
          ],
        },
      };
      api.overrides['user.getWeeklyArtistChart'] = (_) => {
        'weeklyartistchart': {
          'artist': [
            {
              'name': 'Bob',
              'playcount': '9',
              '@attr': {'rank': '1'},
            },
          ],
        },
      };
      api.overrides['user.getWeeklyAlbumChart'] = (_) => {
        'weeklyalbumchart': {'album': <Object>[]},
      };
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          'track': <Object>[],
          '@attr': {'total': '4'},
        },
      };
      api.overrides['artist.getTopTags'] = (p) => {
        'toptags': {
          'tag': p['artist'] == 'Ann'
              ? [
                  {'name': 'rock', 'count': 100},
                  {'name': 'pop', 'count': 60},
                  {'name': 'seen live', 'count': 90},
                ]
              : [
                  {'name': 'pop', 'count': 100},
                  {'name': 'jazz', 'count': 10},
                ],
        },
      };
      ch = ChartsController(fm, lib, retryAfter: Duration.zero);
    });
    tearDown(() async {
      ch.dispose();
      fm.dispose();
      await api.stop();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      tmp.deleteSync(recursive: true);
    });

    test('loads the chart with its movement, the scrobble graph and the tags of the artists played most', () async {
      expect(ch.mode, ChartsMode.tracks);
      expect(ch.fullKind, ChartKind.tracks);
      expect(ch.period, ChartPeriod.week);
      expect(ch.chart, isNull);
      await ch.load();
      final c = ch.chart!;
      expect(c.compared, isTrue);
      expect(c.rows.map((r) => r.name), ['Alpha', 'Beta', 'Gamma', 'Delta']);
      expect(c.rows.map((r) => r.change), [1, -1, null, 0]);
      expect(c.rows.map((r) => r.isNew), [false, false, true, false]);
      expect(c.unique, 321, reason: 'how many tracks there were in all');
      expect(ch.graph!.bars.length, 7);
      expect(ch.graph!.total, 28);
      expect(ch.graph!.previousTotal, 4);
      // pop: 50 × .6 + 30 × 1; rock: 50 × 1; "seen live" is not about the music, jazz is under 20
      expect(ch.tags!.map((t) => [t.name, t.count]), [
        ['pop', 60],
        ['rock', 50],
      ]);
      expect(
        [ch.chartLoading, ch.graphLoading, ch.tagsLoading],
        [false, false, false],
      );
      expect([ch.chartError, ch.graphError], [null, null]);

      final top = api.of('user.getTopTracks').single;
      expect([top['period'], top['limit']], ['7day', '100']);
      final before = api.of('user.getWeeklyTrackChart').single;
      final from = int.parse(before['from']!), to = int.parse(before['to']!);
      expect(to - from, 7 * 86400, reason: 'the 7 days before');
      final nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      expect(
        (nowS - 7 * 86400 - to).abs(),
        lessThan(30),
        reason: 'ending where this period starts',
      );
      expect(api.of('artist.getTopTags').map((c) => c['artist']).toSet(), {
        'Ann',
        'Bob',
      });
    });

    test(
      '"all" loads the three charts; the report mode loads none of them',
      () async {
        lib.cfgSet('charts.mode', 'all', notify: false);
        expect(ch.kinds, ChartKind.values);
        expect(ch.fullKind, isNull);
        await ch.load();
        expect(ch.chartOf(ChartKind.artists)!.rows.map((r) => r.name), [
          'Ann',
          'Bob',
        ]);
        expect(ch.chartOf(ChartKind.albums)!.rows.single.name, 'One');
        expect(ch.chartOf(ChartKind.tracks)!.rows.length, 4);
        expect(ch.chartOf(ChartKind.artists)!.unique, 77);
        expect(
          ch.chartOf(ChartKind.albums)!.compared,
          isFalse,
          reason: 'nothing in the week before',
        );
        expect(ch.chart, isNull, reason: 'no single chart on a page of three');
        expect(
          api.of('user.getTopArtists').length,
          1,
          reason: 'the cloud reuses the artists chart',
        );

        ch.select(mode: ChartsMode.report);
        expect(ch.kinds, isEmpty);
        expect(ch.mode, ChartsMode.report);
      },
    );

    test('what is fresh is not fetched again; refresh fetches it all; a switch fetches only what is missing', () async {
      await ch.load();
      final n = api.calls.length;
      await ch.load();
      expect(api.calls.length, n, reason: 'fresh');

      await ch.load(force: true);
      expect(api.of('user.getTopTracks').length, 2);
      expect(
        api.of('artist.getTopTags').length,
        2,
        reason: 'an artist\'s tags are kept for a month',
      );

      ch.select(period: ChartPeriod.month);
      await ch.load();
      expect(ch.period, ChartPeriod.month);
      expect(api.of('user.getTopTracks').length, 3);
      expect(api.of('user.getTopTracks').last['period'], '1month');
      expect(
        api.of('artist.getTopTags').length,
        2,
        reason: 'the same two artists: nothing new to ask',
      );
      expect(
        lib.cfg['charts.period'],
        'month',
        reason: 'the choice is remembered',
      );

      ch.select(period: ChartPeriod.week);
      await ch.load();
      expect(
        api.of('user.getTopTracks').length,
        3,
        reason: 'week is still fresh',
      );
      expect(ch.chart!.rows.length, 4);
    });

    test('a custom range asks for everything in it and keeps the top 100, with the count of all', () async {
      api.overrides['user.getWeeklyTrackChart'] = (p) => weeklyTracks([
        for (var i = 0; i < 120; i++) ('Song $i', 'Artist', 500 - i),
      ]);
      ch.setCustom(
        DateTime(2026, 9, 14),
        DateTime(2026, 9, 1),
      ); // given the wrong way round
      expect(ch.period, ChartPeriod.custom);
      expect(ch.customFrom, DateTime(2026, 9, 1));
      expect(ch.customTo, DateTime(2026, 9, 14));
      expect(lib.cfg['charts.from'], '2026-09-01');
      await ch.load();
      final c = ch.chart!;
      expect(c.rows.length, 100);
      expect(c.unique, 120);
      expect(c.rows.first.name, 'Song 0');
      expect(
        api.of('user.getTopTracks'),
        isEmpty,
        reason: 'a custom range is not a Last.fm period',
      );
      final calls = api.of('user.getWeeklyTrackChart');
      expect(calls.length, 2, reason: 'the range, and the one before it');
      expect(
        calls.first['from'],
        '${DateTime(2026, 9, 1).millisecondsSinceEpoch ~/ 1000}',
      );
      expect(
        calls.first['to'],
        '${DateTime(2026, 9, 15).millisecondsSinceEpoch ~/ 1000}',
      );
      expect(int.parse(calls.last['to']!), int.parse(calls.first['from']!));
      expect(ch.graph!.bars.length, 14, reason: 'a bar a day');
      expect(ch.span.key, 'custom:2026-09-01:2026-09-14');

      ch.select(period: ChartPeriod.week);
      expect(ch.period, ChartPeriod.week);
      lib.cfgSet('charts.from', null, notify: false);
      lib.cfgSet('charts.period', 'custom', notify: false);
      expect(
        ch.period,
        ChartPeriod.month,
        reason: 'a custom range without its days is a month',
      );
    });

    test('all time has no period before it, so no arrows', () async {
      ch.select(period: ChartPeriod.overall);
      await ch.load();
      expect(ch.chart!.compared, isFalse);
      expect(ch.chart!.rows.every((r) => r.change == null && !r.isNew), isTrue);
      expect(api.of('user.getWeeklyTrackChart'), isEmpty);
    });

    test('without the comparison the list is still shown', () async {
      api.overrides['user.getWeeklyTrackChart'] = (_) => {
        'error': 8,
        'message': 'Operation failed',
      };
      await ch.load();
      expect(ch.chart!.rows.length, 4);
      expect(ch.chart!.compared, isFalse);
      expect(ch.chartError, isNull);
    });

    test('a failing part says why and does not stop the others', () async {
      api.overrides['user.getTopTracks'] = (_) => {
        'error': 29,
        'message': 'Rate limit exceeded',
      };
      await ch.load();
      expect(ch.chart, isNull);
      expect(ch.chartError, 'Rate limit exceeded');
      expect(ch.chartErrorOf(ChartKind.tracks), 'Rate limit exceeded');
      expect(ch.graph, isNotNull);
      expect(ch.tags, isNotNull);

      api.overrides['user.getRecentTracks'] = (_) => {
        'error': 8,
        'message': 'Operation failed',
      };
      ch.select(period: ChartPeriod.month);
      await ch.load();
      expect(ch.graphError, 'Operation failed');
      expect(ch.chartError, 'Rate limit exceeded');
    });

    test('a part Last.fm fails on for a moment is asked for again, so it still shows', () async {
      var failures = 2;
      final recent = api.overrides['user.getRecentTracks'];
      api.overrides['user.getRecentTracks'] = (p) {
        if (failures-- > 0) {
          return {'error': 8, 'message': 'Operation failed'};
        }
        return recent != null
            ? recent(p)
            : {
                'recenttracks': {
                  'track': <Object>[],
                  '@attr': {'total': '4'},
                },
              };
      };
      await ch.load();
      expect(ch.graphError, isNull, reason: 'the third try went through');
      expect(ch.graph, isNotNull);
      expect(ch.chart, isNotNull);
    });

    test('a tag that cannot be read leaves the others in the cloud', () async {
      api.overrides['artist.getTopTags'] = (p) => p['artist'] == 'Ann'
          ? {'error': 8, 'message': 'Operation failed'}
          : {
              'toptags': {
                'tag': [
                  {'name': 'pop', 'count': 100},
                ],
              },
            };
      await ch.load();
      expect(ch.tags!.map((t) => [t.name, t.count]), [
        ['pop', 30],
      ]);
    });

    test('is remembered on disk, and shown again after a restart without asking Last.fm', () async {
      await ch.load();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final n = api.calls.length;
      final again = ChartsController(fm, lib, retryAfter: Duration.zero);
      await again.load();
      expect(api.calls.length, n, reason: 'still fresh');
      expect(again.chart!.rows.map((r) => r.change), [1, -1, null, 0]);
      expect(again.chart!.compared, isTrue);
      expect(again.chart!.unique, 321);
      expect(again.graph!.total, 28);
      expect(again.graph!.previousTotal, 4);
      expect(again.tags!.length, 2);
      again.dispose();

      final stale = ChartsController(
        fm,
        lib,
        maxAge: Duration.zero,
        retryAfter: Duration.zero,
      );
      await stale.load();
      expect(
        api.of('user.getTopTracks').length,
        2,
        reason: 'too old: fetched again',
      );
      stale.dispose();
    });

    test('what finishes while a save is on its way is saved with the next one, and the page is told first', () async {
      final slow = SlowStore();
      final dir = Directory.systemTemp.createTempSync('lfm-slow-');
      addTearDown(() async {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        dir.deleteSync(recursive: true);
      });
      await slow.initAt(dir.path);
      final lib2 = Library(slow);
      final fm2 = LastFm(lib2, baseUrl: api.base)..setKeys('KEY', 'shhh');
      addTearDown(fm2.dispose);
      lib2.cfgSet('lastfm.session', 'SK123');
      lib2.cfgSet('lastfm.user', 'bob');
      lib2.cfgSet('charts.mode', 'all', notify: false);
      lib2.cfgSet('charts.period', 'week', notify: false);
      final c2 = ChartsController(fm2, lib2, retryAfter: Duration.zero);
      var shownBeforeSaving = false;
      c2.addListener(() {
        if (ChartKind.values.any((k) => c2.chartOf(k) != null) &&
            slow.writes.where((n) => n == 'lastfm_charts').isEmpty) {
          shownBeforeSaving = true;
        }
      });
      await c2.load();
      expect(
        shownBeforeSaving,
        isTrue,
        reason: 'a chart is on the page before the first save has started',
      );
      expect(
        slow.writes.where((n) => n == 'lastfm_charts').length,
        lessThanOrEqualTo(3),
        reason: 'two charts, the graph and the cloud, but not a save for each',
      );
      expect(
        slow.writes.where((n) => n == 'lastfm_artist_tags').length,
        lessThanOrEqualTo(2),
      );
      // all of it is on disk
      final again = ChartsController(fm2, lib2, retryAfter: Duration.zero);
      final calls = api.calls.length;
      await again.load();
      expect(api.calls.length, calls, reason: 'nothing left to ask');
      expect(again.chartOf(ChartKind.tracks)!.rows, isNotEmpty);
      expect(again.chartOf(ChartKind.artists)!.rows, isNotEmpty);
      expect(again.graph, isNotNull);
      expect(again.tags, isNotNull);
      again.dispose();
      c2.dispose();
    });

    test(
      'an artist asked for twice at the same moment is asked of Last.fm once',
      () async {
        api.delay = const Duration(milliseconds: 40);
        api.overrides['artist.getTopTags'] = (_) => {
          'toptags': {
            'tag': [
              {'name': 'rock', 'count': '100'},
            ],
          },
        };
        final both = await Future.wait([
          ch.tagsOfArtist('Ann'),
          ch.tagsOfArtist('ann'),
        ]);
        expect(api.of('artist.getTopTags').length, 1);
        expect(both[0].single.name, 'rock');
        expect(both[1].single.name, 'rock');
      },
    );

    test('forgets everything when the account goes away, and does not load without one', () async {
      await ch.load();
      expect(ch.chart, isNotNull);
      fm.disconnect();
      expect(ch.chart, isNull);
      expect(ch.graph, isNull);
      expect(ch.tags, isNull);
      final n = api.calls.length;
      await ch.load();
      expect(api.calls.length, n, reason: 'not connected: nothing to ask');
    });
  });

  group('long ranges and whole lists', () {
    late FakeLastFm api;
    late Library lib;
    late LastFm fm;
    late Directory tmp;

    setUp(() async {
      api = FakeLastFm();
      await api.start();
      tmp = Directory.systemTemp.createTempSync('lfm-whole-');
      final store = Store();
      await store.initAt(tmp.path);
      lib = Library(store);
      fm = LastFm(
        lib,
        baseUrl: api.base,
        authBase: 'https://example.test/auth/',
      );
      fm.setKeys('KEY', 'shhh');
      lib.cfgSet('lastfm.session', 'SK123');
      lib.cfgSet('lastfm.user', 'bob');
    });
    tearDown(() async {
      fm.dispose();
      await api.stop();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      tmp.deleteSync(recursive: true);
    });

    test(
      'a named period is read a thousand entries at a time, to the last page',
      () async {
        api.overrides['user.getTopTracks'] = (p) {
          final page = int.parse(p['page']!);
          final inPage = [1000, 1000, 500][page - 1];
          return {
            'toptracks': {
              '@attr': {'total': '2500', 'totalPages': '3', 'page': '$page'},
              'track': [
                for (var i = 0; i < inPage; i++)
                  {
                    'name': 't${(page - 1) * 1000 + i}',
                    'artist': {'name': 'A'},
                    'playcount': '${3000 - ((page - 1) * 1000 + i)}',
                  },
              ],
            },
          };
        };
        final seen = <int>[];
        final all = await fm.topChartAll(
          ChartKind.tracks,
          ChartPeriod.year,
          onProgress: (done, pages) => seen.add(done * 10 + pages),
        );
        expect(all.rows.length, 2500);
        expect(all.total, 2500);
        expect(
          api
              .of('user.getTopTracks')
              .map((c) => [c['page'], c['limit'], c['period']]),
          [
            ['1', '1000', '12month'],
            ['2', '1000', '12month'],
            ['3', '1000', '12month'],
          ],
        );
        expect(seen, [13, 23, 33]);
        expect(
          (await fm.topChartAll(
            ChartKind.tracks,
            ChartPeriod.year,
            maxPages: 2,
          )).rows.length,
          2000,
          reason: 'a page limit',
        );
      },
    );

    test('the pages after the first are asked for together, three at a time, and come out in order', () async {
      api.delay = const Duration(milliseconds: 60);
      api.overrides['user.getTopTracks'] = (p) {
        final page = int.parse(p['page']!);
        return {
          'toptracks': {
            '@attr': {'total': '6000', 'totalPages': '6', 'page': '$page'},
            'track': [
              for (var i = 0; i < 1000; i++)
                {
                  'name': 't${(page - 1) * 1000 + i}',
                  'artist': {'name': 'A'},
                  'playcount': '${9000 - ((page - 1) * 1000 + i)}',
                },
            ],
          },
        };
      };
      final all = await fm.topChartAll(ChartKind.tracks, ChartPeriod.overall);
      expect(
        [for (final r in all.rows) r.name],
        [for (var i = 0; i < 6000; i++) 't$i'],
        reason: 'in the order of the pages, whichever answered first',
      );
      expect(all.total, 6000);
      expect(
        api.calls.first['page'],
        '1',
        reason: 'the first page says how many there are',
      );
      expect(api.peak, 3);
    });

    test('what a long job asks for waits for a place among five; what the user waits for does not', () async {
      api.delay = const Duration(milliseconds: 120);
      api.overrides['artist.getInfo'] = (_) => {
        'artist': {'name': 'X'},
      };
      final job = [
        for (var i = 0; i < 12; i++) fm.scrobblesIn(i * 100, i * 100 + 50),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final details = fm.artistDetails('X');
      await Future.wait([...job, details]);
      expect(api.peak, 6, reason: 'five of the job, and the details');
      expect(
        api.calls.indexWhere((c) => c['method'] == 'artist.getInfo'),
        5,
        reason: 'the details did not wait behind the other seven',
      );
    });

    test('a big reply is read on another isolate all the same', () async {
      final big = [
        for (var i = 0; i < 1500; i++)
          {
            'name': 'a track with a rather long name to make it big $i',
            'artist': {'name': 'An artist with a long name too'},
            'playcount': '${5000 - i}',
          },
      ];
      api.overrides['user.getTopTracks'] = (_) => {
        'toptracks': {
          '@attr': {'total': '1500', 'totalPages': '1'},
          'track': big,
        },
      };
      final list = await fm.topChart(
        ChartKind.tracks,
        ChartPeriod.overall,
        limit: 1500,
      );
      expect(list.rows.length, 1500);
      expect(list.rows.last.name, endsWith('1499'));
      expect(list.total, 1500);
    });

    test('the first scrobble of a range costs one request less when the count is at hand', () async {
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          '@attr': {'total': '7', 'totalPages': '7'},
          'track': [
            {
              'name': 'First',
              'artist': {'#text': 'A'},
              'date': {'uts': '1700000000'},
            },
          ],
        },
      };
      final known = await fm.firstScrobble(0, 100, total: 7);
      expect(known!.title, 'First');
      expect(api.of('user.getRecentTracks').map((c) => c['page']), ['7']);
      api.calls.clear();
      await fm.firstScrobble(0, 100);
      expect(api.of('user.getRecentTracks').map((c) => c['page']), [
        null,
        '7',
      ], reason: 'the count first, then the page of the first one');
    });

    test('a range with more than Last.fm sends in one reply is asked for in halves and added up', () async {
      // ten days with 150 tracks each, one track played on two of them
      List<Map<String, dynamic>> played(int from, int to) {
        final out = <Map<String, dynamic>>[];
        for (var d = from ~/ 86400; d < (to / 86400).ceil() && d < 10; d++) {
          for (var k = 0; k < 150; k++) {
            out.add({
              'name': k == 0 ? 'Always' : 't${d}_$k',
              'artist': {'#text': 'A'},
              'playcount': k == 0 ? '1' : '2',
            });
          }
        }
        out.sort(
          (a, b) =>
              int.parse(b['playcount'] as String)
                  .compareTo(int.parse(a['playcount'] as String)),
        );
        return out.length > 1000 ? out.sublist(0, 1000) : out;
      }

      api.overrides['user.getWeeklyTrackChart'] = (p) => {
        'weeklytrackchart': {
          'track': played(int.parse(p['from']!), int.parse(p['to']!)),
        },
      };
      final rows = await fm.fullChart(ChartKind.tracks, 0, 10 * 86400);
      // 1,500 entries in all; "Always" is on every day, once each
      expect(rows.length, 10 * 149 + 1);
      expect(rows.first.name, 'Always');
      expect(
        rows.first.playcount,
        10,
        reason: 'the plays of every part, summed',
      );
      expect(rows.first.rank, 1);
      expect(rows.last.rank, rows.length);
      expect(
        api.of('user.getWeeklyTrackChart').length,
        3,
        reason: 'the whole range was cut, so it is asked for in two halves, which fit',
      );
      // a range that would take more requests than allowed fails rather than going on
      await expectLater(
        fm.fullChart(ChartKind.tracks, 0, 10 * 86400, maxRequests: 2),
        throwsA(isA<LastFmException>().having((e) => e.code, 'code', -4)),
      );
      // a small range is one request
      api.calls.clear();
      expect(
        (await fm.fullChart(ChartKind.tracks, 0, 2 * 86400)).length,
        2 * 149 + 1,
      );
      expect(api.of('user.getWeeklyTrackChart').length, 1);
    });

    test('the graph can count the period before slice by slice', () async {
      api.overrides['user.getRecentTracks'] = (p) {
        final days = (int.parse(p['to']!) - int.parse(p['from']!)) ~/ 86400;
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final before = int.parse(p['to']!) < now - 6 * 86400;
        return {
          'recenttracks': {
            'track': <Object>[],
            '@attr': {'total': '${(before ? 10 : 1) * days}'},
          },
        };
      };
      final g = await fm.scrobbleGraph(
        const ChartSpan(ChartPeriod.week),
        compare: true,
      );
      expect(g.bars.length, 7);
      expect(g.previous!.length, 7);
      expect(g.bars.map((b) => b.count), everyElement(1));
      expect(g.previous, everyElement(10));
      expect(g.previousTotal, 70, reason: 'what the matching slices add up to');
      expect(
        api.of('user.getRecentTracks').length,
        14,
        reason: '7 + 7, no extra request',
      );
      api.calls.clear();
      final plain = await fm.scrobbleGraph(const ChartSpan(ChartPeriod.week));
      expect(plain.previous, isNull);
      expect(plain.previousTotal, isNotNull);
      expect(api.of('user.getRecentTracks').length, 8);
    });

    test('a page of scrobbles that fails for a moment is read again, and nothing is counted twice', () async {
      var fail = 2;
      api.overrides['user.getRecentTracks'] = (p) {
        if (p['page'] == '2' && fail-- > 0) {
          return {'error': 8, 'message': 'Operation failed'};
        }
        return {
          'recenttracks': {
            'track': [
              {
                'name': 'x',
                'date': {'uts': '${100 + int.parse(p['page']!)}'},
              },
            ],
            '@attr': {'total': '2', 'totalPages': '2', 'page': p['page']},
          },
        };
      };
      final r = await fm.scanScrobbles(0, 1000, retryAfter: Duration.zero);
      expect(r.total, 2);
      expect(
        api.of('user.getRecentTracks').where((c) => c['page'] == '2').length,
        3,
        reason: 'two failures and then the page',
      );
    });
  });

  group('the report', () {
    late FakeLastFm api;
    late Library lib;
    late LastFm fm;
    late Directory tmp;
    late ReportController rc;
    const month = ChartSpan(ChartPeriod.month);
    int now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

    List<Map<String, dynamic>> items(
      ChartKind kind,
      List<(String, String, int)> rows,
    ) => [
      for (var i = 0; i < rows.length; i++)
        {
          'name': rows[i].$1,
          if (kind != ChartKind.artists)
            'artist': {'#text': rows[i].$2, 'name': rows[i].$2},
          'playcount': '${rows[i].$3}',
          'duration': '180',
          '@attr': {'rank': '${i + 1}'},
        },
    ];

    // This month: Ann 50, Bob 30, Cy 20. Played before, in the month before: Bob, Dee. In all: Ann and Bob a lot before.
    final period = {
      ChartKind.artists: [('Ann', '', 50), ('Bob', '', 30), ('Cy', '', 20)],
      ChartKind.albums: [('One', 'Ann', 9), ('Two', 'Bob', 5)],
      ChartKind.tracks: [
        ('Alpha', 'Ann', 9),
        ('Beta', 'Bob', 7),
        ('Night one', 'Cy', 3),
        ('Night two', 'Cy', 3),
        ('Night three', 'Cy', 3),
      ],
    };
    final before = {
      ChartKind.artists: [('Bob', '', 40), ('Dee', '', 10)],
      ChartKind.albums: [('Old', 'Dee', 4)],
      ChartKind.tracks: [('Gone', 'Dee', 2)],
    };
    final allTime = {
      ChartKind.artists: [
        ('Ann', '', 120),
        ('Bob', '', 120),
        ('Dee', '', 80),
        ('Cy', '', 20),
      ],
      ChartKind.albums: [
        ('Old', 'Dee', 40),
        ('One', 'Ann', 30),
        ('Two', 'Bob', 5),
      ],
      ChartKind.tracks: [
        ('Alpha', 'Ann', 20),
        ('Gone', 'Dee', 9),
        ('Beta', 'Bob', 7),
        ('Night one', 'Cy', 3),
        ('Night two', 'Cy', 3),
        ('Night three', 'Cy', 3),
      ],
    };
    const keys = {
      ChartKind.artists: (
        'user.getTopArtists',
        'topartists',
        'user.getWeeklyArtistChart',
        'weeklyartistchart',
        'artist',
      ),
      ChartKind.albums: (
        'user.getTopAlbums',
        'topalbums',
        'user.getWeeklyAlbumChart',
        'weeklyalbumchart',
        'album',
      ),
      ChartKind.tracks: (
        'user.getTopTracks',
        'toptracks',
        'user.getWeeklyTrackChart',
        'weeklytrackchart',
        'track',
      ),
    };

    setUp(() async {
      api = FakeLastFm();
      await api.start();
      tmp = Directory.systemTemp.createTempSync('lfm-rep-');
      final store = Store();
      await store.initAt(tmp.path);
      lib = Library(store);
      fm = LastFm(
        lib,
        baseUrl: api.base,
        authBase: 'https://example.test/auth/',
      );
      fm.setKeys('KEY', 'shhh');
      lib.cfgSet('lastfm.session', 'SK123');
      lib.cfgSet('lastfm.user', 'bob');
      // 1,000 scrobbles in the period, 800 in the one before; every page of scrobbles is the same two plays
      api.overrides['user.getRecentTracks'] = (p) {
        final from = int.parse(p['from']!), to = int.parse(p['to']!);
        final current = to >= now() - 60;
        final total = current ? 1000 : 800;
        if (p['limit'] == '1' && p['page'] == null) {
          return {
            'recenttracks': {
              'track': <Object>[],
              '@attr': {'total': '$total'},
            },
          };
        }
        return {
          'recenttracks': {
            'track': [
              {
                'name': 'Hellfire',
                'artist': {'#text': 'FEVER 333'},
                'date': {'uts': '${from + 100}'},
              },
              if (p['limit'] != '1')
                {
                  'name': 'Again',
                  'artist': {'#text': 'Ann'},
                  'date': {'uts': '${from + 90000}'},
                },
            ],
            '@attr': {
              'total': '$total',
              'totalPages': '${(total / 200).ceil()}',
              'page': p['page'],
            },
          },
        };
      };
      for (final k in ChartKind.values) {
        final (topMethod, topKey, weeklyMethod, weeklyKey, item) = keys[k]!;
        api.overrides[topMethod] = (p) {
          final rows = p['period'] == 'overall' ? allTime[k]! : period[k]!;
          return {
            topKey: {
              '@attr': {
                'total': '${rows.length}',
                'totalPages': '1',
                'page': '1',
              },
              item: items(k, rows),
            },
          };
        };
        api.overrides[weeklyMethod] = (p) {
          final from = int.parse(p['from']!), to = int.parse(p['to']!);
          // the month before is as long as the month: 30 days ending at the start of this one
          final isBefore = to - from >= 29 * 86400 && to < now() - 29 * 86400;
          return {
            weeklyKey: {
              item: items(
                k,
                isBefore
                    ? before[k]!
                    : (k == ChartKind.artists
                          ? [('Ann', '', 5), ('Bob', '', 3), ('Cy', '', 2)]
                          : period[k]!),
              ),
            },
          };
        };
      }
      api.overrides['user.getLovedTracks'] = (_) => {
        'lovedtracks': {
          '@attr': {'total': '7', 'totalPages': '1'},
          'track': [
            {
              'name': 'x',
              'date': {'uts': '${now() - 5 * 86400}'},
            },
            {
              'name': 'y',
              'date': {'uts': '${now() - 400 * 86400}'},
            },
          ],
        },
      };
      api.overrides['artist.getTopTags'] = (p) => {
        'toptags': {
          'tag': p['artist'] == 'Ann'
              ? [
                  {'name': 'pop', 'count': 100},
                  {'name': 'rock', 'count': 50},
                ]
              : [
                  {'name': 'Pop', 'count': 60},
                  {'name': 'indie', 'count': 80},
                ],
        },
      };
      rc = ReportController(fm, lib, retryAfter: Duration.zero);
    });
    tearDown(() async {
      rc.dispose();
      fm.dispose();
      await api.stop();
      await Future<void>.delayed(const Duration(milliseconds: 700));
      tmp.deleteSync(recursive: true);
    });

    test('the figures of a period: exact counts, what is new, what changed, the facts', () async {
      await rc.load(month);
      final rd = rc.of(month)!;
      expect(rc.errorsOf(month), isEmpty);
      expect(rc.loading, isFalse);
      expect(rd.complete, isTrue);
      expect([rd.scrobbles, rd.previousScrobbles], [1000, 800]);
      final a = rd.kinds[ChartKind.artists]!;
      expect([a.unique, a.previousUnique], [3, 2]);
      expect(a.rows.map((r) => r.name), ['Ann', 'Bob', 'Cy']);
      expect(a.spark, [50, 30, 20]);
      expect(
        a.fresh,
        1,
        reason: 'Cy: Ann and Bob were played before the period',
      );
      expect(a.topNew!.name, 'Cy');
      final t = rd.kinds[ChartKind.tracks]!;
      expect(
        t.fresh,
        4,
        reason: 'Beta and the three "Night" tracks have all their plays in the period',
      );
      expect(t.topNew!.name, 'Beta');
      expect(rd.kinds[ChartKind.albums]!.fresh, 1);
      expect([rd.word, rd.wordCount], ['night', 3]);
      expect(rd.avgSeconds, 180);
      expect(rd.listeningSeconds, 1000 * 180);
      expect(rd.previousListeningSeconds, 800 * 180);
      expect([rd.loved, rd.previousLoved], [1, 0]);
      expect(rd.first!.title, 'Hellfire');
      expect(rd.graph!.bars.length, 10);
      expect(
        rd.graph!.previous!.length,
        10,
        reason: 'both periods, slice by slice',
      );
      expect(
        rd.tags!.names.first,
        'pop',
        reason:
            'Ann gives pop 100%, the others 60%: merged whatever the capitals',
      );
      expect(rd.tags!.slices, 10);
      expect(rd.scan, isNotNull, reason: 'few enough requests: read by itself');
      expect(rd.previousScan, isNotNull);
      expect(rc.scanPagesFor(month), 9, reason: '5 + 4 requests of 200');
      // the fingerprint: consistency (active days of 30), discovery (1 of 3 artists new), variance, concentration, replay
      final fp = rd.fingerprint(30);
      expect(fp[0], closeTo(rd.scan!.activeDays / 30, 1e-9));
      expect(fp[1], closeTo(1 / 3, 1e-9));
      expect(fp[2], isNotNull);
      expect(
        fp[3],
        closeTo(100 / 1000, 1e-9),
        reason: 'the ten top artists: 50 + 30 + 20 of 1,000',
      );
      expect(
        fp[4],
        closeTo(1 - 5 / 1000, 1e-9),
        reason: '5 different tracks in 1,000 scrobbles',
      );
    });

    test(
      'a part that cannot be read does not stop the others, and is named',
      () async {
        api.overrides['user.getLovedTracks'] = (_) => {
          'error': 8,
          'message': 'Operation failed',
        };
        await rc.load(month);
        final rd = rc.of(month)!;
        expect(rd.loved, isNull);
        expect(rd.scrobbles, 1000);
        expect(rd.kinds[ChartKind.artists]!.fresh, 1);
        expect(rc.errorsOf(month).single, contains('Operation failed'));
        expect(rd.complete, isFalse, reason: 'it is built again the next time');
      },
    );

    test('a range that ended earlier: what came after it is taken off before deciding what is new', () async {
      final span = ChartSpan(
        ChartPeriod.custom,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 1, 31),
      );
      final start = DateTime(2026, 1, 1).millisecondsSinceEpoch ~/ 1000;
      final end = DateTime(2026, 2, 1).millisecondsSinceEpoch ~/ 1000;
      api.overrides['user.getWeeklyArtistChart'] = (p) {
        final from = int.parse(p['from']!);
        final rows = from == start
            ? [('Ann', '', 50), ('Bob', '', 30), ('Cy', '', 20)] // the range
            : from == end
            ? [('Ann', '', 5), ('Bob', '', 30)] // since the range
            : [('Bob', '', 40)]; // the period before it
        return {
          'weeklyartistchart': {'artist': items(ChartKind.artists, rows)},
        };
      };
      api.overrides['user.getRecentTracks'] = (p) => {
        'recenttracks': {
          'track': <Object>[],
          '@attr': {'total': '5', 'totalPages': '1'},
        },
      };
      await rc.load(span);
      final a = rc.of(span)!.kinds[ChartKind.artists]!;
      expect(a.unique, 3);
      // overall: Ann 120 (5 since: 115 before the end, more than the 50 of the range: she was played before),
      // Bob 120 (90 before: played before), Cy 20 (nothing since: all in the range)
      expect(a.fresh, 1);
      expect(a.topNew!.name, 'Cy');
      expect(
        api.of('user.getWeeklyArtistChart').any((c) => c['from'] == '$end'),
        isTrue,
        reason: 'it asked what was played since the range ended',
      );
    });

    test('a long range is read in parts for its counts, a named period from the lists', () async {
      await rc.load(month);
      expect(
        api.of('user.getTopArtists').map((c) => c['period']).toSet(),
        {'1month', 'overall'},
        reason: 'the lists of the period, and of all time to tell what is new',
      );
      expect(
        api.of('user.getTopArtists').every((c) => c['limit'] == '1000'),
        isTrue,
      );
    });

    test('both periods are read for the weekday and clock charts, one after the other, with one progress', () async {
      final seen = <(int, int)>[];
      rc.addListener(() {
        if (rc.scanning) seen.add((rc.scanDone, rc.scanPages));
      });
      await rc.load(month);
      final rd = rc.of(month)!;
      expect(rd.scan!.total, greaterThan(0));
      expect(rd.previousScan!.total, greaterThan(0));
      expect(rc.scanning, isFalse);
      expect(seen, isNotEmpty);
      expect(
        seen.map((e) => e.$1),
        orderedEquals(List<int>.from(seen.map((e) => e.$1))..sort()),
        reason: 'the progress never goes back',
      );
      expect(seen.last.$1, seen.last.$2, reason: 'ends complete');
    });

    test('the slow parts are read at the same time, with never more than five requests on their way', () async {
      api.delay = const Duration(milliseconds: 25);
      await rc.load(month);
      final rd = rc.of(month)!;
      expect(rc.errorsOf(month), isEmpty);
      expect(rd.complete, isTrue);
      expect(rd.kinds[ChartKind.artists]!.previousUnique, 2);
      expect(rd.kinds[ChartKind.artists]!.topNew!.name, 'Cy');
      expect(rd.tags, isNotNull);
      expect(rd.scan, isNotNull);
      expect(
        api.peak,
        5,
        reason: 'the parts overlap, and the client holds them to five',
      );
    });

    test('a long period is not read by itself, only when asked', () async {
      final slow = ReportController(fm, lib, autoScanPages: 3);
      await slow.load(month);
      expect(slow.of(month)!.scan, isNull);
      expect(slow.scanPagesFor(month), 9);
      await slow.scan(month);
      expect(slow.of(month)!.scan, isNotNull);
      slow.dispose();
    });

    test(
      'the scrobbles are read even when some other part could not be',
      () async {
        api.overrides['user.getLovedTracks'] = (_) => {
          'error': 6,
          'message': 'User not found',
        };
        await rc.load(month);
        expect(rc.errorsOf(month), isNotEmpty);
        expect(rc.of(month)!.scan, isNotNull);
      },
    );

    test('cancelling the reading keeps the figures and does not start it again by itself', () async {
      final slow = ReportController(fm, lib, autoScanPages: 3);
      await slow.load(month);
      final base = api.overrides['user.getRecentTracks']!;
      api.overrides['user.getRecentTracks'] = (p) {
        slow.cancelScan();
        return base(p);
      };
      await slow.scan(month);
      expect(slow.of(month)!.scan, isNull);
      expect(slow.scanning, isFalse);
      expect(slow.scanError, isNull, reason: 'cancelling is not an error');
      slow.dispose();
    });

    test('a failed scan says why', () async {
      final slow = ReportController(fm, lib, autoScanPages: 3);
      await slow.load(month);
      api.overrides['user.getRecentTracks'] = (_) => {
        'error': 8,
        'message': 'Operation failed',
      };
      await slow.scan(month);
      expect(slow.scanError, 'Operation failed');
      expect(slow.scanning, isFalse);
      expect(slow.of(month)!.scan, isNull);
      slow.dispose();
    });

    test(
      'kept on disk: a later start shows it at once and asks for nothing',
      () async {
        await rc.load(month);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        final n = api.calls.length;
        final again = ReportController(fm, lib);
        await again.load(month);
        expect(
          api.calls.length,
          n,
          reason: 'a report built a moment ago is still good',
        );
        final rd = again.of(month)!;
        expect(rd.scrobbles, 1000);
        expect(rd.kinds[ChartKind.artists]!.topNew!.name, 'Cy');
        expect(rd.tags!.names, isNotEmpty);
        expect(rd.scan!.total, greaterThan(0));
        expect(rd.graph!.previous, isNotNull);
        expect(rd.word, 'night');
        again.dispose();
        // the same after a round trip through JSON
        final back = ReportData.fromJson(rd.toJson());
        expect(back.toJson(), rd.toJson());
      },
    );

    test('a part Last.fm fails on for a moment is asked for again; one that keeps failing is named', () async {
      var failures = 2;
      final loved = api.overrides['user.getLovedTracks']!;
      api.overrides['user.getLovedTracks'] = (p) {
        if (failures-- > 0) return {'error': 8, 'message': 'Operation failed'};
        return loved(p);
      };
      final quick = ReportController(fm, lib, retryAfter: Duration.zero);
      await quick.load(month);
      expect(
        quick.errorsOf(month),
        isEmpty,
        reason: 'it came through on the third try',
      );
      expect(quick.of(month)!.complete, isTrue);
      expect(quick.of(month)!.loved, 1);
      quick.dispose();

      failures = 99;
      final other = ReportController(fm, lib, retryAfter: Duration.zero);
      await other.load(const ChartSpan(ChartPeriod.week));
      expect(
        other.errorsOf(const ChartSpan(ChartPeriod.week)).single,
        contains('Operation failed'),
      );
      expect(
        api.of('user.getLovedTracks').length,
        greaterThanOrEqualTo(2 + 1 + 3),
        reason: 'three tries, no more',
      );
      other.dispose();

      // an error that is not momentary is not tried again
      api.calls.clear();
      api.overrides['user.getLovedTracks'] = (_) => {
        'error': 6,
        'message': 'User not found',
      };
      final once = ReportController(fm, lib, retryAfter: Duration.zero);
      await once.load(const ChartSpan(ChartPeriod.quarter));
      expect(
        api.of('user.getLovedTracks').length,
        1,
        reason: 'asked once, and not again',
      );
      once.dispose();
    });

    test(
      'a stale report is built again, an old format on disk is ignored',
      () async {
        lib.store.write('lastfm_report', {
          'user': 'bob',
          'spans': {
            'month': {
              'at': DateTime.now().millisecondsSinceEpoch,
              'scrobbles': 5,
              'complete': true,
            },
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await rc.load(month);
        expect(
          rc.of(month)!.scrobbles,
          1000,
          reason: 'the old file has no version: not read',
        );
        final stale = ReportController(fm, lib, maxAge: Duration.zero);
        final n = api.calls.length;
        await stale.load(month);
        expect(
          api.calls.length,
          greaterThan(n),
          reason: 'older than it may be: asked again',
        );
        stale.dispose();
      },
    );

    test(
      'all time: counts only, nothing is new, nothing is compared',
      () async {
        api.overrides['user.getInfo'] = (_) => {
          'user': {
            'name': 'bob',
            'playcount': '1000',
            'registered': {'unixtime': '1600000000'},
          },
        };
        const all = ChartSpan(ChartPeriod.overall);
        await rc.load(all);
        final rd = rc.of(all)!;
        expect(rd.kinds[ChartKind.artists]!.unique, 4);
        expect(rd.kinds[ChartKind.artists]!.fresh, isNull);
        expect(rd.kinds[ChartKind.artists]!.previousUnique, isNull);
        expect(rd.previousScrobbles, isNull);
        expect(rd.graph!.previous, isNull);
        expect(rd.loved, 7, reason: 'all time: the total');
        expect(rd.previousScan, isNull);
        expect(rc.scanPagesFor(all), 5, reason: 'no period before to read');
      },
    );

    test('through the Charts controller: report mode builds the report and not the page graph', () async {
      lib.cfgSet('charts.mode', 'report', notify: false);
      lib.cfgSet('charts.period', 'month', notify: false);
      final ch = ChartsController(fm, lib, retryAfter: Duration.zero);
      await ch.load();
      expect(ch.report.of(ch.span)!.scrobbles, 1000);
      expect(ch.graph, isNull);
      expect(api.of('artist.getTopTags'), isNotEmpty);
      ch.dispose();
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/charts.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/lastfm_data.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/charts_view.dart' show graphBarLabel;
import 'package:harmony/ui/expressive.dart';
import 'package:harmony/ui/settings.dart';
import 'package:harmony/ui/widgets.dart';

import 'helpers.dart';

/// A LastFm that answers from memory: the pages under test never touch a socket. Every question is noted in [calls].
class StubFm extends LastFm {
  StubFm(super.lib);
  final calls = <String>[];
  Object? trackError;
  bool failStats = false;

  /// What the lists of an artist say (top tracks, top albums, similar artists); [listError] makes them fail.
  Object? listError;
  List<FmItem> topTracksOf = const [
    FmItem(
      rank: 1,
      name: 'Big Hit',
      artist: 'Olivia Rodrigo',
      playcount: 5000000,
      listeners: 120000,
    ),
    FmItem(
      rank: 2,
      name: 'Deep Cut',
      artist: 'Olivia Rodrigo',
      playcount: 40000,
      listeners: 900,
    ),
  ];
  final topAlbumsOf = const [
    FmItem(rank: 1, name: 'GUTS', artist: 'Olivia Rodrigo', playcount: 9000000),
    FmItem(rank: 2, name: 'SOUR', artist: 'Olivia Rodrigo', playcount: 7000000),
  ];
  final similarOf = const [
    FmItem(rank: 1, name: 'Gracie Abrams', match: 1),
    FmItem(rank: 2, name: 'Conan Gray', match: .62),
  ];

  @override
  Future<List<FmItem>> artistTopTracks(String artist, {int limit = 50}) async {
    calls.add('toptracks:$artist');
    if (listError != null) throw listError!;
    return topTracksOf;
  }

  /// The album picture Last.fm has for a track, by its name.
  final covers = <String, String>{};

  @override
  Future<String?> trackCover(
    String artist,
    String track, {
    bool Function()? cancelled,
  }) async {
    calls.add('cover:$artist|$track');
    return covers[track];
  }

  @override
  Future<List<FmItem>> artistTopAlbums(String artist, {int limit = 50}) async {
    calls.add('topalbums:$artist');
    if (listError != null) throw listError!;
    return topAlbumsOf;
  }

  @override
  Future<List<FmItem>> similarArtists(String artist, {int limit = 50}) async {
    calls.add('similar:$artist');
    if (listError != null) throw listError!;
    return similarOf;
  }

  FmUserStats statsNow = FmUserStats(
    scrobbles: 123456,
    artists: 2345,
    albums: 4567,
    tracks: 9876,
    registered: 1200000000,
    at: DateTime.now(),
  );

  static ChartRow row(int rank, String name, String artist, int n) =>
      _r(rank, name, artist, n);

  static ChartRow _r(int rank, String name, String artist, int n) =>
      ChartRow(rank: rank, name: name, artist: artist, playcount: n);

  /// How many there are in all (what Last.fm says in its paging data).
  final totals = {
    ChartKind.artists: 1063,
    ChartKind.albums: 2059,
    ChartKind.tracks: 3248,
  };
  final tops = {
    ChartKind.artists: [
      _r(1, 'Ann', '', 900),
      _r(2, 'Bob', '', 600),
      _r(3, 'Zed', '', 300),
    ],
    ChartKind.albums: [
      _r(1, 'One', 'Ann', 90),
      _r(2, 'Elsewhere', 'Nobody', 45),
    ],
    ChartKind.tracks: [
      _r(1, 'Alpha', 'Ann', 50),
      _r(2, 'Beta', 'Bob', 30),
      _r(3, 'Gamma', 'Cy', 20),
      _r(4, 'Delta', 'Di', 10),
    ],
  };
  final before = {
    ChartKind.artists: [_r(1, 'Bob', '', 5), _r(2, 'Ann', '', 4)],
    ChartKind.albums: [_r(1, 'One', 'Ann', 5)],
    ChartKind.tracks: [
      _r(1, 'Beta', 'Bob', 40),
      _r(2, 'Alpha', 'Ann', 35),
      _r(4, 'Delta', 'Di', 15),
    ],
  };

  /// How often each was played in all (what the period's entries are compared with to tell the new ones).
  final allTime = {
    ChartKind.artists: [
      _r(1, 'Ann', '', 1500),
      _r(2, 'Bob', '', 1000),
      _r(3, 'Zed', '', 300),
    ],
    ChartKind.albums: [
      _r(1, 'One', 'Ann', 500),
      _r(2, 'Elsewhere', 'Nobody', 45),
    ],
    ChartKind.tracks: [
      _r(1, 'Alpha', 'Ann', 90),
      _r(2, 'Beta', 'Bob', 80),
      _r(3, 'Delta', 'Di', 30),
      _r(4, 'Gamma', 'Cy', 20),
    ],
  };

  /// Scrobbles in the period (the one before has 800); a test makes it large to get a period that is too long to read at once.
  int current = 1000;

  /// While set, reading the scrobbles waits for it.
  Completer<void>? scanGate;

  /// The tags of the artists (what artist.getTopTags says).
  final artistTagsOf = {
    'Ann': const [FmTag('rock', 100), FmTag('indie pop', 60)],
    'Bob': const [FmTag('rock', 50), FmTag('jazz', 40)],
    'Zed': const [FmTag('jazz', 90)],
  };

  /// What reading every scrobble finds: Monday to Sunday, the 24 hours, and the last ten days (a streak of 3 days, a gap, a
  /// streak of 4).
  ScanResult scanNow() {
    int dn(int ago) => dayNumber(DateTime.now()) - ago;
    return ScanResult(
      total: 1000,
      weekdays: const [100, 300, 200, 100, 100, 100, 100],
      hours: [for (var h = 0; h < 24; h++) h == 17 ? 160 : 40],
      days: {
        dn(0): 40,
        dn(1): 120,
        dn(2): 60,
        dn(5): 30,
        dn(6): 30,
        dn(7): 30,
        dn(8): 30,
      },
      first: 1,
      last: 2,
      at: DateTime.now(),
    );
  }

  /// The same for the period before: a little less on Tuesday, a streak of two days.
  ScanResult scanBefore() => ScanResult(
    total: 800,
    weekdays: const [90, 200, 150, 100, 100, 80, 80],
    hours: [for (var h = 0; h < 24; h++) h == 20 ? 100 : 30],
    days: {
      dayNumber(DateTime.now()) - 40: 90,
      dayNumber(DateTime.now()) - 41: 50,
      dayNumber(DateTime.now()) - 50: 70,
    },
    first: 1,
    last: 2,
    at: DateTime.now(),
  );

  bool _current(int to) =>
      to >= DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;

  @override
  Future<ChartList> topChart(
    ChartKind kind,
    ChartPeriod period, {
    int limit = 100,
  }) async {
    calls.add('top:${kind.name}:${period.apiName}');
    return ChartList(tops[kind]!, totals[kind]!);
  }

  /// The period (it ends now) gets the tops, anything before it the earlier chart.
  @override
  Future<List<ChartRow>> rangeChart(ChartKind kind, int from, int to) async {
    calls.add('range:${kind.name}');
    return _current(to) ? tops[kind]! : before[kind]!;
  }

  /// A named period's whole list; all time has its own (what is new is told against it).
  @override
  Future<ChartList> topChartAll(
    ChartKind kind,
    ChartPeriod period, {
    int maxPages = 40,
    void Function(int done, int pages)? onProgress,
  }) async {
    calls.add('all:${kind.name}:${period.apiName}');
    final rows = period == ChartPeriod.overall ? allTime[kind]! : tops[kind]!;
    return ChartList(rows, rows.length);
  }

  /// A range of days, whole: the range itself (it ends now) or the one before it.
  @override
  Future<List<ChartRow>> fullChart(
    ChartKind kind,
    int from,
    int to, {
    bool Function()? cancelled,
    int maxRequests = 400,
  }) async {
    calls.add('full:${kind.name}');
    return _current(to) ? tops[kind]! : before[kind]!;
  }

  @override
  Future<int> scrobblesIn(int from, int to) async {
    calls.add('count');
    return _current(to) ? current : 800;
  }

  @override
  Future<ScrobbleGraph> scrobbleGraph(
    ChartSpan span, {
    DateTime? now,
    bool compare = false,
  }) async {
    calls.add('graph:${span.period.name}${compare ? ':compare' : ''}');
    final slices = span.slices(now ?? DateTime.now());
    const counts = [120, 80, 0, 300, 45, 10, 1000, 7, 7, 7, 7, 7, 7, 7, 7];
    return ScrobbleGraph(
      [
        for (var i = 0; i < slices.length; i++)
          GraphBar(slices[i].$1, slices[i].$2, counts[i]),
      ],
      DateTime.now(),
      previousTotal: span.period == ChartPeriod.overall ? null : 1200,
      previous: compare && span.period != ChartPeriod.overall
          ? [for (var i = 0; i < slices.length; i++) counts[i] ~/ 2 + 5]
          : null,
    );
  }

  @override
  Future<List<FmTag>> artistTags(String artist) async {
    calls.add('tags:$artist');
    return artistTagsOf[artist] ?? const [];
  }

  @override
  Future<double?> averageTrackSeconds() async => 190;

  @override
  Future<int> lovedBetween(int from, int to, {bool all = false}) async => 2;

  @override
  Future<FmEntry?> firstScrobble(int from, int to, {int? total}) async =>
      FmEntry(
        'FEVER 333',
        'Hellfire',
        playedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 - 10 * 86400,
      );

  @override
  Future<ScanResult> scanScrobbles(
    int start,
    int end, {
    void Function(int done, int pages)? onProgress,
    bool Function()? cancelled,
    Duration retryAfter = const Duration(seconds: 2),
  }) async {
    calls.add('scan');
    for (var i = 1; i <= 3; i++) {
      onProgress?.call(i, 3);
      if (i == 2 && scanGate != null) await scanGate!.future;
    }
    return _current(end) ? scanNow() : scanBefore();
  }

  @override
  Future<FmUserStats> fetchUserStats() async {
    calls.add('stats');
    if (failStats) throw LastFmException(29, 'Rate limit exceeded');
    return statsNow;
  }

  @override
  Future<FmDetails> trackDetails(String artist, String track) async {
    calls.add('track:$artist|$track');
    if (trackError != null) throw trackError!;
    return FmDetails(
      kind: FmKind.track,
      name: track,
      artist: artist,
      album: 'GUTS',
      url: 'https://www.last.fm/music/x/_/y',
      listeners: 874107,
      playcount: 20138316,
      userPlaycount: connected ? 41 : null,
      loved: false,
      tags: const ['pop rock', 'indie'],
      text:
          'A long article about the song that goes on and on, with enough words '
              'to be cut after three lines when the card is closed. ' *
          3,
      duration: 154,
    );
  }

  @override
  Future<FmDetails> artistDetails(String artist) async {
    calls.add('artist:$artist');
    return FmDetails(
      kind: FmKind.artist,
      name: artist,
      url: 'https://www.last.fm/music/x',
      listeners: 3389100,
      playcount: 709862122,
      userPlaycount: connected ? 1276 : null,
      tags: const ['pop rock', 'female vocalists'],
      text: 'Short bio.',
    );
  }

  @override
  Future<FmDetails> albumDetails(String artist, String album) async {
    calls.add('album:$artist|$album');
    return FmDetails(
      kind: FmKind.album,
      name: album,
      artist: artist,
      listeners: 1969660,
      playcount: 192362845,
      userPlaycount: connected ? 401 : null,
      tags: const ['2023'],
      tracks: const [
        FmItem(rank: 1, name: 'all-american bitch', seconds: 165),
        FmItem(rank: 2, name: 'bad idea right?', seconds: 184),
        FmItem(rank: 3, name: 'vampire'),
      ],
    );
  }
}

Future<(Harness, StubFm)> boot(
  WidgetTester tester, {
  bool connected = true,
  bool keys = true,
  List<Track>? tracks,
  double height = 900,
  double width = 1400,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = Harness();
  await h.init(
    store: MemStore(),
    tracks:
        tracks ??
        [
          fakeTrack('Alpha', artist: 'Ann', album: 'One', no: 1),
          fakeTrack('Beta', artist: 'Bob', album: 'Two', no: 1),
        ],
  );
  addTearDown(h.dispose);
  if (keys) {
    h.lib.cfgSet('lastfm.apiKey', 'K', notify: false);
    h.lib.cfgSet('lastfm.secret', 'S', notify: false);
  }
  if (connected) {
    h.lib.cfgSet('lastfm.session', 'SK', notify: false);
    h.lib.cfgSet('lastfm.user', 'bob', notify: false);
  }
  final fm = StubFm(h.lib);
  app.lastfm =
      fm; // before the first frame: the page listens to it from the start
  await tester.pumpWidget(const HarmonyApp());
  await tester.pump();
  return (h, fm);
}

/// Lets the futures that are waiting finish, and the frames that follow (a page switch animates for a few hundred ms).
Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.more_vert).first);
  await flush(tester); // the menu scales in over a few frames
}

Future<void> settle(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2)); // debounced saves, animations
}

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  late List<String> opened;
  late Future<void> Function(String) realOpen;
  setUp(() {
    opened = [];
    realOpen = openUrl;
    openUrl = (u) async => opened.add(u);
  });
  tearDown(() => openUrl = realOpen);

  Future<void> openCharts(WidgetTester tester) async {
    await tester.tap(key('nav-charts'));
    await flush(tester);
  }

  group('Charts page', () {
    testWidgets(
      'three panels side by side under the graph and the tag cloud; one opens on the whole page and back',
      (tester) async {
        final (h, fm) = await boot(tester, height: 1500);
        expect(key('nav-charts'), findsOneWidget);
        await openCharts(tester);
        expect(app.dest.kind, Kind.charts);
        expect(app.charts.mode, ChartsMode.all);

        // the three charts, each in a card of its own with how many there are in all
        for (final k in ['artists', 'albums', 'tracks']) {
          expect(key('panel-$k'), findsOneWidget);
          expect(key('panel-list-$k'), findsOneWidget);
        }
        expect(find.text('1,063 artists'), findsOneWidget);
        expect(find.text('2,059 albums'), findsOneWidget);
        expect(find.text('3,248 tracks'), findsOneWidget);
        expect(key('panel-row-artists-2'), findsOneWidget);
        expect(key('panel-row-albums-1'), findsOneWidget);
        expect(key('panel-row-tracks-3'), findsOneWidget);
        expect(
          fm.calls,
          containsAll([
            'top:artists:1month',
            'top:albums:1month',
            'top:tracks:1month',
            'graph:month',
          ]),
        );
        // side by side: the three cards share a row, tracks first, then albums, then artists
        final ys = [
          for (final k in ['artists', 'albums', 'tracks'])
            tester.getTopLeft(key('panel-$k')).dy,
        ];
        expect(ys.toSet().length, 1);
        expect(
          tester.getTopLeft(key('panel-albums')).dx,
          greaterThan(tester.getTopLeft(key('panel-tracks')).dx),
        );
        expect(
          tester.getTopLeft(key('panel-artists')).dx,
          greaterThan(tester.getTopLeft(key('panel-albums')).dx),
        );

        // the graph: total with separators, how it compares with the period before, the count on top of each bar and the
        // time it covers under it
        expect(tester.widget<Text>(key('charts-total')).data, '1,576');
        expect(
          tester.widget<Text>(key('charts-vs')).data,
          '+31% vs. before',
          reason: '1,576 against 1,200',
        );
        expect(key('graph-bar-9'), findsOneWidget);
        expect(key('graph-bar-10'), findsNothing, reason: 'a month is 10 bars');
        expect(tester.widget<Text>(key('graph-count-6')).data, '1,000');
        expect(
          tester.getBottomLeft(key('graph-count-6')).dy,
          lessThanOrEqualTo(tester.getTopLeft(key('graph-bar-6')).dy + 0.5),
          reason: 'the number is above its bar',
        );
        expect(
          tester.getTopLeft(key('graph-label-6')).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(key('graph-bar-6')).dy),
          reason: 'the time is below it',
        );
        final slices = ChartSpan(ChartPeriod.month).slices(DateTime.now());
        expect(
          tester.widget<Text>(key('graph-label-0')).data,
          graphBarLabel(GraphBar(slices[0].$1, slices[0].$2, 0), bars: 10),
        );
        expect(tester.widget<Text>(key('graph-label-0')).data, contains('–'));
        expect(
          tester.getSize(key('graph-bar-6')).height,
          greaterThan(tester.getSize(key('graph-bar-3')).height),
        );
        expect(
          tester.getSize(key('graph-bar-3')).height,
          greaterThan(tester.getSize(key('graph-bar-0')).height),
        );

        // the tag cloud is made of the tags of the artists played most, weighted by their plays
        expect(fm.calls, containsAll(['tags:Ann', 'tags:Bob', 'tags:Zed']));
        expect(key('charts-tag-rock'), findsOneWidget);
        expect(key('charts-tag-indie pop'), findsOneWidget);
        expect(key('charts-tag-jazz'), findsOneWidget);
        expect(
          tester.getSize(key('charts-tag-rock')).height,
          greaterThan(tester.getSize(key('charts-tag-jazz')).height),
          reason: 'rock 1,200 plays, jazz 510',
        );
        expect(key('charts-tags-none'), findsNothing);

        // arrows in the panels
        expect(
          tester.widget<Text>(key('panel-tracks-change-3')).data,
          'NEW',
          reason: 'Gamma was not charted before',
        );

        // no Play and Shuffle here, and no All / Artists / Albums / Tracks buttons: a panel is opened by clicking it
        expect(find.widgetWithText(FilledButton, 'Play'), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Shuffle'), findsNothing);
        expect(find.text('All'), findsNothing);
        expect(find.byType(ConnectedButtonGroup<ChartsMode>), findsNothing);
        expect(
          key('charts-back'),
          findsNothing,
          reason: 'nothing to go back from',
        );

        // clicking a panel opens it on the whole page, and there is a way back to the three
        await tester.tap(key('panel-open-tracks'));
        await flush(tester);
        expect(app.charts.mode, ChartsMode.tracks);
        expect(h.lib.cfg['charts.mode'], 'tracks', reason: 'remembered');
        expect(key('panel-tracks'), findsNothing);
        expect(key('chart-row-0'), findsOneWidget);
        expect(
          tester.widget<Text>(key('charts-summary')).data,
          '3,248 tracks · Arrows show how far an entry moved since the 1 month before.',
        );
        expect(find.text('All'), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Play'), findsNothing);
        await tester.tap(key('charts-back'));
        await flush(tester);
        expect(app.charts.mode, ChartsMode.all);
        expect(key('panel-tracks'), findsOneWidget);
        expect(key('charts-back'), findsNothing);

        // the same from the albums panel: its header, anywhere on it
        await tester.tap(
          find.descendant(
            of: key('panel-albums'),
            matching: find.text('Albums'),
          ),
        );
        await flush(tester);
        expect(app.charts.mode, ChartsMode.albums);
        await tester.tap(key('charts-back'));
        await flush(tester);
        await settle(tester);
      },
    );

    // how far each fading part of the page is faded in: the graph and tags, then what is under them
    List<double> fades(WidgetTester tester) => [
      for (final f in tester.widgetList<SliverFadeTransition>(
        find.byType(SliverFadeTransition),
      ))
        f.opacity.value,
    ];

    double slot(WidgetTester tester, String panel) => tester
        .getSize(
          find.ancestor(of: key(panel), matching: find.byType(ClipRect)).first,
        )
        .width;

    testWidgets(
      'opening a chart: its card grows to the full width as the others shrink and fade; closing it shrinks the card back',
      (tester) async {
        final (_, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        await flush(tester);
        final normal = slot(tester, 'panel-albums');
        expect(slot(tester, 'panel-tracks'), closeTo(normal, 1));
        final total =
            slot(tester, 'panel-tracks') +
            slot(tester, 'panel-albums') +
            slot(tester, 'panel-artists') +
            24;

        await tester.tap(key('panel-open-albums'));
        await tester.pump(); // the animation starts on this frame
        await tester.pump(const Duration(milliseconds: 190));
        expect(
          app.charts.mode,
          ChartsMode.all,
          reason: 'still the three, on the way',
        );
        final mid = slot(tester, 'panel-albums');
        expect(mid, greaterThan(normal + 20), reason: 'growing');
        expect(mid, lessThan(total - 20), reason: 'not there yet');
        expect(
          slot(tester, 'panel-tracks'),
          lessThan(normal - 20),
          reason: 'shrinking',
        );
        expect(slot(tester, 'panel-artists'), lessThan(normal - 20));
        expect(
          tester
              .widget<Opacity>(
                find
                    .ancestor(
                      of: key('panel-tracks'),
                      matching: find.byType(Opacity),
                    )
                    .first,
              )
              .opacity,
          lessThan(1),
          reason: 'fading',
        );
        expect(
          fades(tester).first,
          1,
          reason: 'the graph and the tags stay as they are',
        );
        await flush(tester);
        expect(app.charts.mode, ChartsMode.albums);
        expect(
          key('panel-albums'),
          findsNothing,
          reason: 'the chart is on the page now',
        );
        expect(key('chart-row-0'), findsOneWidget);
        expect(fades(tester), everyElement(1.0));

        // and back: the card starts at the full width and shrinks to its place
        await tester.tap(key('charts-back'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(app.charts.mode, ChartsMode.all);
        expect(
          slot(tester, 'panel-albums'),
          greaterThan(normal + 20),
          reason: 'still wide',
        );
        expect(slot(tester, 'panel-tracks'), lessThan(normal - 20));
        await flush(tester);
        await flush(tester);
        expect(slot(tester, 'panel-albums'), closeTo(normal, 1));
        expect(slot(tester, 'panel-tracks'), closeTo(normal, 1));
        expect(slot(tester, 'panel-artists'), closeTo(normal, 1));
        expect(fades(tester), everyElement(1.0));
        await settle(tester);
      },
    );

    // where the header, its texts and the first row of a card are, to tell whether a hand-over moved anything
    List<Rect> parts(
      WidgetTester tester,
      String header,
      String row,
      String n,
    ) => [
      tester.getRect(key(header)),
      tester.getRect(
        find.descendant(of: key(header), matching: find.byType(Icon)).first,
      ),
      tester.getRect(find.descendant(of: key(header), matching: find.text(n))),
      tester.getRect(key(row)),
      tester.getRect(
        find.descendant(
          of: key(row),
          matching: find.byType(LinearProgressIndicator),
        ),
      ),
    ];

    void same(List<Rect> a, List<Rect> b, String what) {
      for (var i = 0; i < a.length; i++) {
        expect(
          b[i].left,
          closeTo(a[i].left, .5),
          reason: '$what: part $i left',
        );
        expect(b[i].top, closeTo(a[i].top, .5), reason: '$what: part $i top');
        expect(
          b[i].width,
          closeTo(a[i].width, .5),
          reason: '$what: part $i width',
        );
        expect(
          b[i].height,
          closeTo(a[i].height, .5),
          reason: '$what: part $i height',
        );
      }
    }

    testWidgets(
      'the page takes over from the grown card, and the card from the page, without a jump: the same card, header and rows',
      (tester) async {
        final (_, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        await flush(tester);

        await tester.tap(key('panel-open-albums'));
        await tester.pump();
        // the page takes over in the frame the animation ends in: the one before shows the card all but grown
        await tester.pump(const Duration(milliseconds: 379));
        expect(
          key('panel-albums'),
          findsOneWidget,
          reason: 'grown, not handed over',
        );
        final grown = parts(
          tester,
          'panel-open-albums',
          'panel-row-albums-0',
          'Albums',
        );
        final cardH = tester.getSize(key('panel-albums')).height;
        expect(
          find.descendant(
            of: key('panel-open-albums'),
            matching: find.byIcon(Icons.close_fullscreen),
          ),
          findsOneWidget,
          reason: 'the icon is the one for shrinking by now',
        );

        await tester.pump(const Duration(milliseconds: 5));
        expect(key('panel-albums'), findsNothing, reason: 'the page has it');
        expect(app.charts.mode, ChartsMode.albums);
        same(
          grown,
          parts(tester, 'charts-back', 'chart-row-0', 'Albums'),
          'opening',
        );
        expect(
          tester
              .renderObject<RenderSliver>(key('chart-card-albums'))
              .geometry!
              .paintExtent,
          closeTo(cardH, .5),
          reason: 'two rows only: the card is as tall as the panel was',
        );
        expect(
          find.descendant(
            of: key('charts-back'),
            matching: find.byIcon(Icons.close_fullscreen),
          ),
          findsOneWidget,
        );
        await flush(tester);
        final page = parts(tester, 'charts-back', 'chart-row-0', 'Albums');

        // closing: the panel starts where the page was
        await tester.tap(key('charts-back'));
        await tester.pump();
        expect(key('panel-albums'), findsOneWidget);
        same(
          page,
          parts(tester, 'panel-open-albums', 'panel-row-albums-0', 'Albums'),
          'closing',
        );
        await flush(tester);
        await flush(tester);
        await settle(tester);
      },
    );

    testWidgets(
      'a card whose list was scrolled brings it back to the top as it grows, so the page starts where the card is',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1500);
        fm.tops[ChartKind.tracks] = [
          for (var i = 0; i < 40; i++)
            StubFm._r(i + 1, 'Song $i', 'Artist $i', 400 - i),
        ];
        await openCharts(tester);
        double offset() => tester
            .state<ScrollableState>(
              find.descendant(
                of: key('panel-list-tracks'),
                matching: find.byType(Scrollable),
              ),
            )
            .position
            .pixels;
        await tester.drag(key('panel-list-tracks'), const Offset(0, -600));
        await tester.pump(const Duration(milliseconds: 300));
        final start = offset();
        expect(start, greaterThan(400));

        await tester.tap(key('panel-open-tracks'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 190));
        expect(
          offset(),
          allOf(greaterThan(0), lessThan(start)),
          reason: 'on its way up',
        );
        await tester.pump(const Duration(milliseconds: 189));
        expect(
          offset(),
          closeTo(0, .5),
          reason: 'at the top when the card is full width',
        );
        final grown = parts(
          tester,
          'panel-open-tracks',
          'panel-row-tracks-0',
          'Tracks',
        );
        await tester.pump(const Duration(milliseconds: 5));
        same(
          grown,
          parts(tester, 'charts-back', 'chart-row-0', 'Tracks'),
          'scrolled card',
        );
        await flush(tester);
        await settle(tester);
      },
    );

    testWidgets(
      'changing the period fades the old graph and charts out and the new ones in; the page around them stays',
      (tester) async {
        final (_, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        await flush(tester);
        expect(
          key('graph-bar-9'),
          findsOneWidget,
          reason: 'a month is 10 bars',
        );
        await tester.tap(find.text('1 week'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          key('graph-bar-9'),
          findsOneWidget,
          reason: 'the old one is still there, fading',
        );
        expect(fades(tester), everyElement(lessThan(1.0)));
        expect(
          find.text('Charts'),
          findsWidgets,
          reason: 'the page itself does not fade',
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 60));
        expect(key('graph-bar-9'), findsNothing, reason: 'the week has 7 bars');
        expect(key('graph-bar-6'), findsOneWidget);
        expect(fades(tester), everyElement(lessThan(1.0)), reason: 'fading in');
        await flush(tester);
        expect(fades(tester), everyElement(1.0));
        expect(key('panel-row-tracks-0'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'between the charts and the report the content fades; the buttons do not',
      (tester) async {
        final (_, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        await flush(tester);
        await tester.tap(key('charts-report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          key('panel-tracks'),
          findsOneWidget,
          reason: 'the charts are still there, fading out',
        );
        expect(fades(tester), everyElement(lessThan(1.0)));
        expect(key('charts-report'), findsOneWidget);
        await flush(tester);
        expect(key('panel-tracks'), findsNothing);
        expect(key('report-overview'), findsOneWidget);
        expect(fades(tester), everyElement(1.0));
        await tester.tap(key('charts-report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          key('report-overview'),
          findsOneWidget,
          reason: 'the report fades out',
        );
        await flush(tester);
        expect(key('panel-tracks'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'with animations switched off in the system the content is swapped at once',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final (_, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        await flush(tester);
        await tester.tap(find.text('1 week'));
        await flush(tester);
        expect(fades(tester), everyElement(1.0));
        expect(key('graph-bar-9'), findsNothing);
        await tester.tap(key('panel-open-albums'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(app.charts.mode, ChartsMode.albums, reason: 'no growing first');
        await settle(tester);
      },
    );

    testWidgets(
      'Report is one button with its icon; it shows the report and brings the charts back',
      (tester) async {
        final (h, _) = await boot(tester, height: 1500);
        await openCharts(tester);
        expect(
          find.descendant(
            of: key('charts-report'),
            matching: find.text('Report'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('charts-report'),
            matching: find.byIcon(Icons.insights),
          ),
          findsOneWidget,
          reason: 'the icon is there, not just room for it',
        );
        await tester.tap(key('charts-report'));
        await flush(tester);
        expect(app.charts.mode, ChartsMode.report);
        expect(key('report-overview'), findsOneWidget);
        expect(key('panel-tracks'), findsNothing);
        await tester.tap(key('charts-report'));
        await flush(tester);
        expect(app.charts.mode, ChartsMode.all);
        expect(h.lib.cfg['charts.mode'], 'all');
        expect(key('panel-tracks'), findsOneWidget);
        expect(key('report-overview'), findsNothing);
        await settle(tester);
      },
    );

    testWidgets(
      'periods: 1 week and 1 year (not 7 days and 12 months), a custom one, and what each asks Last.fm',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1500);
        await openCharts(tester);
        for (final t in [
          '1 week',
          '1 month',
          '3 months',
          '6 months',
          '1 year',
          'Overall',
          'Custom',
        ]) {
          expect(find.text(t), findsOneWidget, reason: t);
        }
        expect(find.text('7 days'), findsNothing);
        expect(find.text('12 months'), findsNothing);

        await tester.tap(find.text('1 week'));
        await flush(tester);
        expect(app.charts.period, ChartPeriod.week);
        expect(fm.calls, contains('top:tracks:7day'));
        expect(fm.calls, contains('graph:week'));
        final now = DateTime.now();
        expect(
          tester.widget<Text>(key('graph-label-6')).data,
          '${['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][now.weekday - 1]} ${now.day}',
          reason: 'a bar a day, named by weekday and date, today last',
        );
        expect(key('graph-bar-7'), findsNothing);
        expect(
          find.textContaining('moved since the 1 week before'),
          findsNothing,
          reason: 'that note is on the whole-page list',
        );

        await tester.tap(find.text('1 year'));
        await flush(tester);
        expect(fm.calls, contains('top:artists:12month'));
        expect(fm.calls, contains('graph:year'));
        final year = ChartSpan(ChartPeriod.year).slices(DateTime.now());
        expect(
          key('graph-bar-${year.length - 1}'),
          findsOneWidget,
          reason: 'a bar a month, the first and last cut to the year',
        );
        expect(key('graph-bar-${year.length}'), findsNothing);
        expect(
          tester.widget<Text>(key('graph-label-0')).data,
          graphBarLabel(
            GraphBar(year[0].$1, year[0].$2, 0),
            bars: year.length,
            withYear: true,
          ),
        );
        expect(
          tester.widget<Text>(key('graph-label-1')).data,
          "${monthAbbr[year[1].$1.month - 1]} '${year[1].$1.year % 100}",
          reason: 'the year is added when the graph spans two',
        );

        await tester.tap(find.text('Overall'));
        await flush(tester);
        expect(fm.calls, contains('top:tracks:overall'));
        expect(
          key('panel-tracks-change-1'),
          findsNothing,
          reason: 'nothing before all time',
        );
        expect(key('charts-vs'), findsNothing);

        // Refresh fetches it all again
        final n = fm.calls.where((c) => c.startsWith('top:')).length;
        await tester.tap(key('charts-refresh'));
        await flush(tester);
        expect(fm.calls.where((c) => c.startsWith('top:')).length, n + 3);
        await settle(tester);
      },
    );

    testWidgets(
      'a custom range: opens ready for typing the dates (01/01/2010), with a calendar one tap away, shown in the button, a bar a day',
      (tester) async {
        final (h, fm) = await boot(tester, height: 1500);
        await openCharts(tester);
        fm.calls.clear(); // what the month asked for is not what the custom range asks for
        await tester.tap(find.text('Custom'));
        await flush(tester);
        expect(find.byType(DateRangePickerDialog), findsOneWidget);
        expect(find.text('Date range'), findsOneWidget);

        // no scrolling to the date: the two fields are there at once, the first with the cursor in it
        Finder field(String label) => find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == label,
        );
        expect(field('Start Date'), findsOneWidget);
        expect(field('End Date'), findsOneWidget);
        expect(
          tester.widget<TextField>(field('Start Date')).autofocus,
          isTrue,
          reason: 'ready to type',
        );
        expect(
          find.byIcon(Icons.calendar_today),
          findsOneWidget,
          reason: 'the calendar is a tap away',
        );
        await tester.enterText(field('Start Date'), '10/01/2026');
        await tester.enterText(field('End Date'), '10/14/2026');
        await tester.pump();
        await tester.tap(
          find.text('OK'),
        ); // typing the dates ends with OK; the calendar's button says Show
        await flush(tester);

        expect(find.byType(DateRangePickerDialog), findsNothing);
        expect(app.charts.period, ChartPeriod.custom);
        expect(app.charts.customFrom, DateTime(2026, 10, 1));
        expect(app.charts.customTo, DateTime(2026, 10, 14));
        expect(h.lib.cfg['charts.from'], '2026-10-01');
        expect(
          find.text('Oct 1 – Oct 14, 2026'),
          findsOneWidget,
          reason: 'the range is on the button',
        );
        expect(fm.calls, contains('graph:custom'));
        expect(key('graph-bar-13'), findsOneWidget);
        expect(
          key('graph-bar-14'),
          findsNothing,
          reason: '14 days: a bar a day',
        );
        expect(tester.widget<Text>(key('graph-label-0')).data, 'Oct 1');
        expect(
          fm.calls.where((c) => c.startsWith('full:')).length,
          greaterThanOrEqualTo(3),
          reason: 'the whole range for each chart (Last.fm cuts one reply at a thousand)',
        );
        expect(
          fm.calls.where((c) => c.startsWith('range:')).length,
          greaterThanOrEqualTo(3),
          reason: 'and the period before it, for the arrows',
        );
        expect(
          fm.calls.where((c) => c.startsWith('top:')),
          isEmpty,
          reason: 'a custom range is not a Last.fm period',
        );

        // a date from long ago typed in whole: 01/01/2010
        await tester.tap(find.text('Oct 1 – Oct 14, 2026'));
        await flush(tester);
        await tester.enterText(field('Start Date'), '01/01/2010');
        await tester.enterText(field('End Date'), '01/31/2010');
        await tester.pump();
        await tester.tap(find.text('OK'));
        await flush(tester);
        expect(app.charts.customFrom, DateTime(2010, 1, 1));
        expect(app.charts.customTo, DateTime(2010, 1, 31));
        expect(find.text('Jan 1 – Jan 31, 2010'), findsOneWidget);

        // another preset, and back to the custom range by tapping its button again
        await tester.tap(find.text('1 month'));
        await flush(tester);
        expect(app.charts.period, ChartPeriod.month);
        await tester.tap(find.text('Custom'));
        await flush(tester);
        expect(
          find.byType(DateRangePickerDialog),
          findsOneWidget,
          reason: 'asks again',
        );
        await tester.tap(find.text('Cancel'));
        await flush(tester);
        expect(
          app.charts.period,
          ChartPeriod.month,
          reason: 'cancelled: nothing changes',
        );
        await settle(tester);
      },
    );

    testWidgets('each panel scrolls on its own', (tester) async {
      final (_, fm) = await boot(tester, height: 1500);
      fm.tops[ChartKind.tracks] = [
        for (var i = 0; i < 40; i++)
          StubFm._r(i + 1, 'Song $i', 'Artist $i', 400 - i),
      ];
      fm.tops[ChartKind.artists] = [
        for (var i = 0; i < 40; i++) StubFm._r(i + 1, 'Band $i', '', 900 - i),
      ];
      await openCharts(tester);
      expect(key('panel-row-tracks-0'), findsOneWidget);
      expect(
        key('panel-row-tracks-39'),
        findsNothing,
        reason: 'built when scrolled to',
      );
      final artistsY = tester.getTopLeft(key('panel-row-artists-0')).dy;
      final tracksY = tester.getTopLeft(key('panel-row-tracks-0')).dy;

      await tester.drag(key('panel-list-tracks'), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 300));
      expect(key('panel-row-tracks-0'), findsNothing, reason: 'scrolled away');
      expect(
        tester.getTopLeft(key('panel-row-artists-0')).dy,
        artistsY,
        reason: 'the artists panel stayed where it was',
      );
      expect(tracksY, artistsY);

      await tester.drag(key('panel-list-artists'), const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(key('panel-row-artists-0'), findsNothing, reason: 'scrolled away');
      expect(key('panel-row-artists-6'), findsOneWidget);
      expect(
        key('panel-row-tracks-12'),
        findsOneWidget,
        reason: 'the tracks panel is where it was',
      );
      await settle(tester);
    });

    testWidgets(
      'a row opens what the library has (a file plays, an artist page opens), else the Last.fm details; the i button always shows those',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1800);
        app.charts.select(mode: ChartsMode.tracks);
        app.go(Kind.charts);
        await flush(tester);

        await tester.tap(key('chart-row-0')); // Alpha is in the library
        await flush(tester);
        expect(app.player.current?.title, 'Alpha');
        expect(key('fminfo-dialog'), findsNothing);

        await tester.tap(key('chart-row-2')); // Gamma is not
        await flush(tester);
        expect(key('fminfo-dialog'), findsOneWidget);
        expect(fm.calls, contains('track:Cy|Gamma'));
        await tester.tap(key('fminfo-close'));
        await flush(tester);
        expect(key('fminfo-dialog'), findsNothing);

        await tester.tap(
          key('chart-info-2'),
        ); // the info button of Beta, the 2nd place
        await flush(tester);
        expect(fm.calls, contains('track:Bob|Beta'));
        await tester.tap(key('fminfo-close'));
        await flush(tester);

        app.charts.select(mode: ChartsMode.artists);
        await flush(tester);
        await tester.tap(key('chart-row-1')); // Bob
        await flush(tester);
        expect(app.dest, const Dest(Kind.artist, 'Bob'));

        app.go(Kind.charts);
        await flush(tester);
        await tester.tap(key('chart-row-2')); // Zed is not in the library
        await flush(tester);
        expect(fm.calls, contains('artist:Zed'));
        expect(
          key('fminfo-track'),
          findsNothing,
          reason: 'an artist has no track section',
        );
        await tester.tap(key('fminfo-close'));
        await flush(tester);

        app.charts.select(mode: ChartsMode.albums);
        await flush(tester);
        await tester.tap(key('chart-row-1')); // Elsewhere by Nobody
        await flush(tester);
        expect(fm.calls, contains('album:Nobody|Elsewhere'));
        await tester.tap(key('fminfo-close'));

        // and from a panel (it shrinks back from the full width first)
        app.charts.select(mode: ChartsMode.all);
        await flush(tester);
        await flush(tester);
        await tester.tap(
          key('panel-artists-info-3'),
        ); // the info button of Zed, 3rd in the artists panel
        await flush(tester);
        expect(key('fminfo-dialog'), findsOneWidget);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'a tag that is a genre in the library opens the genre; the others open Last.fm',
      (tester) async {
        final (h, _) = await boot(tester, height: 1500);
        h.lib.tracks.add(fakeTrack('Gig', artist: 'Ann', album: 'One'));
        h.lib.tracks.last.genre = 'Indie Pop';
        h.lib.rebuildForTest();
        app.go(Kind.charts);
        await flush(tester);
        await tester.tap(key('charts-tag-indie pop'));
        await flush(tester);
        expect(app.dest, const Dest(Kind.genre, 'Indie Pop'));
        app.go(Kind.charts);
        await flush(tester);
        await tester.tap(key('charts-tag-rock'));
        await tester.pump();
        expect(opened, ['https://www.last.fm/tag/rock']);
        await settle(tester);
      },
    );

    testWidgets(
      'while the cloud is made it says how far it is; with no tags it says so',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1500);
        fm.artistTagsOf.clear();
        app.go(Kind.charts);
        await flush(tester);
        expect(key('charts-tags-none'), findsOneWidget);
        expect(find.text('No tags yet.'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'without a Last.fm login it asks to connect, and Settings is one tap away',
      (tester) async {
        final (_, fm) = await boot(tester, connected: false);
        await tester.tap(key('nav-charts'));
        await flush(tester);
        expect(key('charts-connect'), findsOneWidget);
        expect(find.text('Connect Last.fm to see your charts'), findsOneWidget);
        expect(
          fm.calls,
          isEmpty,
          reason: 'nothing is asked without an account',
        );
        await tester.tap(find.text('Open Settings'));
        await flush(tester);
        expect(app.dest.kind, Kind.settings);
        await settle(tester);
      },
    );

    testWidgets(
      'an empty period says so in its panel, and the graph is still shown',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1500);
        fm.tops[ChartKind.artists] = const [];
        app.go(Kind.charts);
        await flush(tester);
        expect(find.text('Nothing in this period yet.'), findsOneWidget);
        expect(key('panel-note-artists'), findsOneWidget);
        expect(key('panel-row-tracks-0'), findsOneWidget);
        expect(key('charts-total'), findsOneWidget);
        await settle(tester);
      },
    );
  });

  group('Report', () {
    Future<void> openReport(WidgetTester tester) async {
      await openCharts(tester);
      await tester.tap(key('charts-report'));
      await flush(tester);
    }

    String text(WidgetTester tester, String k) =>
        tester.widget<Text>(key(k)).data!;

    /// A text inside the card or row that has [k].
    Finder inside(String k, String t) =>
        find.descendant(of: key(k), matching: find.text(t));

    testWidgets(
      'overview: the scrobbles against the period before, bars of both periods with the count above and the time under each',
      (tester) async {
        final (h, fm) = await boot(tester, height: 2600);
        await openReport(tester);
        expect(app.charts.mode, ChartsMode.report);
        expect(h.lib.cfg['charts.mode'], 'report');
        expect(
          key('panel-tracks'),
          findsNothing,
          reason: 'the report replaces the charts',
        );
        expect(key('charts-graph'), findsNothing);
        expect(fm.calls, contains('graph:month:compare'));

        expect(text(tester, 'report-scrobbles-n'), '1,000 scrobbles');
        expect(
          inside('report-scrobbles-vs', '+25% vs. the period before'),
          findsOneWidget,
          reason: 'against 800',
        );
        expect(
          find.text('33 a day on average'),
          findsOneWidget,
          reason: '1,000 over 30 days',
        );
        // a bar for each slice of the period and, next to it, the one of the period before
        expect(key('report-bar-9'), findsOneWidget);
        expect(
          key('report-bar-10'),
          findsNothing,
          reason: 'a month is 10 bars',
        );
        expect(key('report-bar-before-9'), findsOneWidget);
        expect(text(tester, 'report-bar-count-6'), '1,000');
        expect(
          tester.getBottomLeft(key('report-bar-count-6')).dy,
          lessThanOrEqualTo(tester.getTopLeft(key('report-bar-6')).dy + 0.5),
          reason: 'the number is above its bar',
        );
        expect(
          tester.getSize(key('report-bar-6')).height,
          greaterThan(tester.getSize(key('report-bar-before-6')).height),
          reason: '1,000 against 505',
        );
        expect(find.text('This period'), findsOneWidget);
        expect(find.text('Period before'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'artists, albums and tracks: how many (and against before), the top one, the next four, what is new',
      (tester) async {
        final (_, fm) = await boot(tester, height: 2600);
        await openReport(tester);
        expect(text(tester, 'report-artists-n'), '3');
        expect(
          inside('report-artists-vs', '50%'),
          findsOneWidget,
          reason: '3 against 2: up 50%',
        );
        expect(text(tester, 'report-artists-top'), '#1 Ann');
        expect(
          find.descendant(
            of: key('report-artists'),
            matching: find.text('Top artist'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('report-albums'),
            matching: find.text('Top album'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('report-tracks'),
            matching: find.text('Top track'),
          ),
          findsOneWidget,
        );
        expect(inside('report-artists-row-2', 'Bob'), findsOneWidget);
        expect(inside('report-artists-row-2', '600'), findsOneWidget);
        expect(inside('report-artists-row-3', 'Zed'), findsOneWidget);
        expect(
          key('report-artists-row-4'),
          findsNothing,
          reason: 'three artists in all',
        );
        expect(inside('report-tracks-row-4', 'Delta'), findsOneWidget);
        expect(key('report-spark'), findsWidgets);

        // new: played in the period and never before it (all-time plays equal the period's)
        expect(text(tester, 'report-artists-new'), '33%');
        expect(inside('report-artists-newcard', '1 of 3'), findsOneWidget);
        expect(inside('report-artists-topnew', 'Top new: Zed'), findsOneWidget);
        expect(text(tester, 'report-tracks-new'), '25%');
        expect(
          inside('report-tracks-topnew', 'Top new: Gamma'),
          findsOneWidget,
        );
        expect(text(tester, 'report-albums-new'), '50%');
        expect(find.text('New artists'), findsOneWidget);
        expect(find.text('New albums'), findsOneWidget);
        expect(find.text('New tracks'), findsOneWidget);
        expect(
          fm.calls
              .where((c) => c.startsWith('all:') && c.endsWith(':overall'))
              .length,
          3,
          reason: 'the lists of all time, asked for once',
        );
        await settle(tester);
      },
    );

    testWidgets(
      'when you listen: the weekday chart against before, the clock, tags over time, ratio, fingerprint, quick facts, days',
      (tester) async {
        final (_, fm) = await boot(tester, height: 3600);
        await openReport(tester);
        // few enough requests: the scrobbles of both periods are read by themselves
        expect(
          fm.calls.where((c) => c == 'scan').length,
          2,
          reason: 'the period and the one before',
        );

        // weekly scrobbles: this period and the one before for each weekday, the busiest day
        expect(text(tester, 'report-weekday-count-1'), '300');
        expect(key('report-weekday-1'), findsOneWidget);
        expect(key('report-weekday-before-1'), findsOneWidget);
        expect(
          tester.getSize(key('report-weekday-1')).height,
          greaterThan(tester.getSize(key('report-weekday-0')).height),
          reason: 'Tuesday is the busiest',
        );
        expect(text(tester, 'report-busiest-day'), 'Tuesday');
        expect(text(tester, 'report-busiest-day-n'), '300');
        // the clock
        expect(key('report-clock-chart'), findsOneWidget);
        expect(text(tester, 'report-busiest-hour'), '5:00pm');
        expect(text(tester, 'report-busiest-hour-n'), '160');
        // tags over time: the tags of the artists played, as streams over the slices of the period
        expect(key('report-tags-chart'), findsOneWidget);
        expect(
          find.descendant(of: key('report-tags'), matching: find.text('rock')),
          findsOneWidget,
        );
        // music ratio
        expect(text(tester, 'report-ratio-tracks'), '4');
        expect(text(tester, 'report-ratio-artists'), '3');
        expect(inside('report-ratio', 'vs. 3 before'), findsOneWidget);
        // listening fingerprint: five shares
        expect(key('report-fp-chart'), findsOneWidget);
        final calendarDays = app.charts.report.calendarDaysOf(app.charts.span);
        expect(
          calendarDays,
          anyOf(30, 31),
          reason: '30 days from this minute touch 31 calendar days',
        );
        expect(
          text(tester, 'report-fp-consistency'),
          '${(7 * 100 / calendarDays).round()}%',
          reason: '7 of $calendarDays days',
        );
        expect(text(tester, 'report-fp-discovery'), '33%');
        expect(text(tester, 'report-fp-variance'), isNot('–'));
        expect(text(tester, 'report-fp-concentration'), '100%');
        expect(
          text(tester, 'report-fp-replay'),
          '100%',
          reason: '4 different tracks in 1,000 scrobbles',
        );
        // quick facts, each against the period before
        expect(
          text(tester, 'report-fact-listening-value'),
          '2 days, 4 hours',
          reason: '1,000 × 190 s',
        );
        expect(
          inside('report-fact-listening', 'vs. 2 days, 4 hours'),
          findsNothing,
        );
        expect(text(tester, 'report-fact-avg-value'), '33');
        expect(text(tester, 'report-fact-streak-value'), '4');
        expect(
          inside('report-fact-streak', 'vs. 2'),
          findsOneWidget,
          reason: 'a streak of 2 before',
        );
        expect(key('report-fact-streak-change'), findsOneWidget);
        expect(text(tester, 'report-fact-bestday-value'), '120');
        expect(text(tester, 'report-fact-loved-value'), '2');
        expect(text(tester, 'report-fact-active-value'), '7');
        expect(
          inside('report-fact-active', 'of $calendarDays days'),
          findsOneWidget,
        );
        // the first scrobble, day by day
        expect(
          find.textContaining(
            'The first track you scrobbled in this period was Hellfire by FEVER 333.',
            findRichText: true,
          ),
          findsOneWidget,
        );
        expect(
          key('report-word'),
          findsNothing,
          reason: 'no word is in three titles',
        );
        expect(key('report-heatmap'), findsOneWidget);
        expect(
          key('report-day-120'),
          findsOneWidget,
          reason: 'a day with 120 scrobbles',
        );
        expect(find.textContaining('Not in the Last.fm API'), findsOneWidget);
        expect(text(tester, 'report-scan-note'), startsWith('Last read: '));
        expect(find.text('Read again'), findsOneWidget);
        await settle(tester);
      },
    );

    testWidgets(
      'a period too long to read at once waits for the button, shows the progress, and can be cancelled',
      (tester) async {
        final (_, fm) = await boot(tester, height: 3000);
        fm.current =
            60000; // 300 requests for the period and 4 for the one before
        await openReport(tester);
        expect(fm.calls.where((c) => c == 'scan'), isEmpty);
        expect(
          text(tester, 'report-scan-note'),
          contains('304 requests'),
          reason: '60,000 and 800 scrobbles at 200 a request',
        );
        expect(find.text('Read the scrobbles'), findsOneWidget);
        expect(key('report-weekday-1'), findsNothing);
        expect(
          find.text('Weekly scrobbles'),
          findsOneWidget,
          reason: 'the card is there, waiting',
        );

        fm.scanGate = Completer<void>();
        await tester.ensureVisible(key('report-scan-start'));
        await tester.tap(key('report-scan-start'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(key('report-scan-progress'), findsOneWidget);
        expect(
          text(tester, 'report-scan-progress'),
          startsWith('Reading scrobbles… 2/'),
        );
        expect(key('report-scan-cancel'), findsOneWidget);
        fm.scanGate!.complete();
        await flush(tester);
        expect(key('report-scan-progress'), findsNothing);
        expect(key('report-weekday-1'), findsOneWidget);
        expect(fm.calls.where((c) => c == 'scan').length, 2);
        await settle(tester);
      },
    );

    testWidgets(
      'a custom range gets a report too, and it all fits a narrow window',
      (tester) async {
        final (_, fm) = await boot(tester, width: 560, height: 6200);
        // the last 30 days, ending today, so that Last.fm's count for it is the current period's
        final today = DateTime.now();
        app.charts.setCustom(today.subtract(const Duration(days: 29)), today);
        app.charts.select(mode: ChartsMode.report);
        app.go(Kind.charts);
        await flush(tester);
        expect(text(tester, 'report-scrobbles-n'), '1,000 scrobbles');
        expect(
          find.text('33 a day on average'),
          findsOneWidget,
          reason: '30 days',
        );
        expect(key('report-clock-chart'), findsOneWidget);
        expect(key('report-tags-chart'), findsOneWidget);
        expect(key('report-fp-chart'), findsOneWidget);
        expect(fm.calls, contains('scan'));
        expect(
          fm.calls.where((c) => c.startsWith('full:')).length,
          greaterThanOrEqualTo(3),
          reason: 'a custom range is read from the charts of parts of it',
        );
        await settle(tester);
      },
    );
  });

  group('a narrow window', () {
    testWidgets('Charts, the details and the Settings card fit (no overflow)', (
      tester,
    ) async {
      final (_, fm) = await boot(tester, width: 560, height: 2400);
      for (final p in [ChartPeriod.week, ChartPeriod.overall]) {
        app.charts.select(mode: ChartsMode.all, period: p);
        app.go(Kind.charts);
        await flush(tester);
        expect(
          key('panel-row-tracks-0'),
          findsOneWidget,
          reason: 'stacked panels',
        );
        expect(key('graph-bar-0'), findsOneWidget);
        expect(key('charts-tags'), findsOneWidget);
      }
      for (final m in [ChartsMode.tracks, ChartsMode.artists]) {
        app.charts.select(mode: m, period: ChartPeriod.week);
        await flush(tester);
        expect(key('chart-row-0'), findsOneWidget);
      }
      app.charts.select(mode: ChartsMode.tracks);
      await flush(tester);
      await tester.tap(key('chart-info-3'));
      await flush(tester);
      expect(key('fminfo-dialog'), findsOneWidget);
      expect(fm.calls, contains('track:Cy|Gamma'));
      await tester.tap(key('fminfo-close'));
      await flush(tester);
      app.go(Kind.settings);
      await flush(tester);
      final s = find
          .descendant(
            of: find.byType(SettingsView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(key('lastfm-stats'), 300, scrollable: s);
      expect(key('lastfm-stat-tracks'), findsOneWidget);
      await settle(tester);
    });
  });

  group('Last.fm details', () {
    Future<void> openFromMenu(WidgetTester tester) async {
      await openMenu(tester);
      await tester.tap(find.text('Last.fm details'));
      await flush(tester);
    }

    final tracks = [
      fakeTrack(
        'love is embarrassing',
        artist: 'Olivia Rodrigo',
        album: 'GUTS',
      ),
      // Last.fm does not know how long this one is, the library does
      fakeTrack(
        'vampire',
        dur: 219,
        artist: 'Olivia Rodrigo',
        album: 'GUTS',
        no: 2,
      ),
    ];

    testWidgets(
      'the track menu opens a track, artist and album section with tags, your scrobbles, listeners and the article',
      (tester) async {
        final (_, fm) = await boot(tester, tracks: tracks, height: 1500);
        await openFromMenu(tester);
        expect(key('fminfo-dialog'), findsOneWidget);
        expect(fm.calls, [
          'track:Olivia Rodrigo|love is embarrassing',
          'artist:Olivia Rodrigo',
          'album:Olivia Rodrigo|GUTS',
        ]);
        expect(key('fminfo-track'), findsOneWidget);
        expect(key('fminfo-artist'), findsOneWidget);
        expect(key('fminfo-album'), findsOneWidget);

        // a circle with your scrobbles and your initial, then listeners and scrobbles with separators
        expect(
          find.descendant(
            of: key('fminfo-mine-track'),
            matching: find.text('41'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('fminfo-mine-track'),
            matching: find.text('B'),
          ),
          findsOneWidget,
          reason: 'bob → B',
        );
        expect(
          find.descendant(
            of: key('fminfo-mine-artist'),
            matching: find.text('1,276'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('fminfo-listeners-track'),
            matching: find.text('874,107'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('fminfo-scrobbles-track'),
            matching: find.text('20,138,316'),
          ),
          findsOneWidget,
        );
        expect(
          find.text('2:34'),
          findsOneWidget,
          reason: 'the length of the track',
        );
        expect(key('fminfo-tag-track-pop rock'), findsOneWidget);
        expect(key('fminfo-tag-artist-pop rock'), findsOneWidget);

        // the article is cut to three lines until it is tapped, and tapped again to fold it
        int? lines() => tester
            .widget<Text>(
              find.descendant(
                of: key('fminfo-text-track'),
                matching: find.byType(Text),
              ),
            )
            .maxLines;
        expect(lines(), 3);
        await tester.ensureVisible(key('fminfo-text-track'));
        await tester.tap(key('fminfo-text-track'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(lines(), isNull, reason: 'all of it');
        await tester.tap(key('fminfo-text-track'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(lines(), 3, reason: 'cut again once it has folded');
        expect(
          find.descendant(
            of: key('fminfo-text-artist'),
            matching: find.byIcon(Icons.expand_more),
          ),
          findsNothing,
          reason: 'a short text has nothing to unfold',
        );

        // a section folds away by tapping its title
        expect(key('fminfo-open-artist'), findsOneWidget);
        await tester.tap(key('fminfo-head-artist'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(key('fminfo-open-artist'), findsNothing);
        expect(key('fminfo-open-track'), findsOneWidget);
        await tester.tap(key('fminfo-head-artist'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(key('fminfo-open-artist'), findsOneWidget);

        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'open, tags and search go where they say; copy puts the name on the clipboard',
      (tester) async {
        final copied = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await boot(tester, tracks: tracks);
        await openFromMenu(tester);

        await tester.tap(key('fminfo-open-track'));
        await tester.tap(key('fminfo-tag-track-pop rock'));
        expect(opened, [
          'https://www.last.fm/music/x/_/y',
          'https://www.last.fm/tag/pop+rock',
        ]);

        await tester.ensureVisible(key('fminfo-copy-artist'));
        await tester.tap(key('fminfo-copy-artist'));
        await tester.pump();
        expect(copied, ['Olivia Rodrigo']);

        await tester.ensureVisible(key('fminfo-search-artist'));
        await tester.tap(key('fminfo-search-artist'));
        await flush(tester);
        expect(key('fminfo-dialog'), findsNothing, reason: 'closed on the way');
        expect(app.dest, const Dest(Kind.search, 'Olivia Rodrigo'));
        await settle(tester);
      },
    );

    testWidgets(
      'there is no love button; the artist has one button for its top tracks, top albums and similar artists, which opens a popup with a tab for each',
      (tester) async {
        final (_, fm) = await boot(tester, tracks: tracks, height: 1400);
        await openFromMenu(tester);
        expect(key('fminfo-love'), findsNothing);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
        expect(find.byIcon(Icons.favorite), findsNothing);
        expect(key('fminfo-explore'), findsOneWidget);
        for (final k in ['toptracks', 'topalbums', 'similar']) {
          expect(
            key('fminfo-$k'),
            findsNothing,
            reason: 'not a button each: $k',
          );
        }
        expect(
          key('fminfo-tracklist'),
          findsOneWidget,
          reason: 'the album has its track list',
        );
        expect(key('fminfo-lists-dialog'), findsNothing);

        int calls(String call) => fm.calls.where((c) => c == call).length;
        Finder tab(String label) => find.descendant(
          of: key('fminfo-lists-tabs'),
          matching: find.text(label),
        );
        Finder row(int i, String text) => find.descendant(
          of: key('fminfo-sub-row-$i'),
          matching: find.text(text),
        );

        // the button opens another popup over the details, on the top tracks
        await tester.ensureVisible(key('fminfo-explore'));
        await tester.tap(key('fminfo-explore'));
        await flush(tester);
        expect(key('fminfo-lists-dialog'), findsOneWidget);
        expect(
          key('fminfo-dialog'),
          findsOneWidget,
          reason: 'the details are still there underneath',
        );
        expect(
          tester.widget<Text>(key('fminfo-lists-title')).data,
          'Olivia Rodrigo',
        );
        expect(tab('Top tracks'), findsOneWidget);
        expect(tab('Top albums'), findsOneWidget);
        expect(tab('Similar artists'), findsOneWidget);
        expect(calls('toptracks:Olivia Rodrigo'), 1);
        expect(
          calls('topalbums:Olivia Rodrigo'),
          0,
          reason: 'a tab is fetched when it is first shown',
        );
        expect(row(0, 'Big Hit'), findsOneWidget);
        expect(row(0, '5,000,000 scrobbles'), findsOneWidget);
        expect(row(0, '120,000 listeners'), findsOneWidget);

        // a row opens the details of the track, on top of the popup
        await tester.tap(key('fminfo-sub-row-1'));
        await flush(tester);
        expect(fm.calls, contains('track:Olivia Rodrigo|Deep Cut'));
        expect(find.byKey(const ValueKey('fminfo-dialog')), findsNWidgets(2));
        await tester.tap(key('fminfo-close').last);
        await flush(tester);
        expect(
          key('fminfo-sub-row-0'),
          findsOneWidget,
          reason: 'back on the list',
        );
        expect(key('fminfo-lists-dialog'), findsOneWidget);

        // top albums
        await tester.tap(tab('Top albums'));
        await flush(tester);
        expect(calls('topalbums:Olivia Rodrigo'), 1);
        expect(row(1, 'SOUR'), findsOneWidget);
        await tester.tap(key('fminfo-sub-row-1'));
        await flush(tester);
        expect(fm.calls, contains('album:Olivia Rodrigo|SOUR'));
        await tester.tap(key('fminfo-close').last);
        await flush(tester);

        // similar artists: with how alike they are
        await tester.tap(tab('Similar artists'));
        await flush(tester);
        expect(calls('similar:Olivia Rodrigo'), 1);
        expect(row(0, '100% match'), findsOneWidget);
        expect(row(1, '62% match'), findsOneWidget);
        await tester.tap(key('fminfo-sub-row-1'));
        await flush(tester);
        expect(fm.calls, contains('artist:Conan Gray'));
        await tester.tap(key('fminfo-close').last);
        await flush(tester);

        // going back to a tab shows what was fetched, without asking again
        await tester.tap(tab('Top tracks'));
        await flush(tester);
        expect(row(0, 'Big Hit'), findsOneWidget);
        expect(calls('toptracks:Olivia Rodrigo'), 1);

        // the cross closes the popup, not the details
        await tester.tap(key('fminfo-lists-close'));
        await flush(tester);
        expect(key('fminfo-lists-dialog'), findsNothing);
        expect(key('fminfo-dialog'), findsOneWidget);

        // a list that fails says why, and tries again
        fm.listError = LastFmException(8, 'Operation failed');
        await tester.ensureVisible(key('fminfo-explore'));
        await tester.tap(key('fminfo-explore'));
        await flush(tester);
        expect(
          tester.widget<Text>(key('fminfo-sub-error')).data,
          'Operation failed',
        );
        fm.listError = null;
        await tester.tap(key('fminfo-sub-retry'));
        await flush(tester);
        expect(key('fminfo-sub-error'), findsNothing);
        expect(key('fminfo-sub-row-0'), findsOneWidget);
        await tester.tap(key('fminfo-lists-close'));
        await flush(tester);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'the top tracks have cover art: the library\'s own cover for a track it has, else the picture Last.fm has for the album, else a note',
      (tester) async {
        final (_, fm) = await boot(tester, tracks: tracks, height: 1400);
        fm.topTracksOf = const [
          FmItem(rank: 1, name: 'vampire', artist: 'Olivia Rodrigo'),
          FmItem(rank: 2, name: 'Big Hit', artist: 'Olivia Rodrigo'),
          FmItem(rank: 3, name: 'Unknown Gem', artist: 'Olivia Rodrigo'),
          FmItem(
            rank: 4,
            name: 'Sent One',
            artist: 'Olivia Rodrigo',
            image: 'https://img.test/sent.png',
          ),
        ];
        fm.covers['Big Hit'] = 'https://img.test/guts.png';
        await openFromMenu(tester);
        await tester.ensureVisible(key('fminfo-explore'));
        await tester.tap(key('fminfo-explore'));
        await flush(tester);

        Finder inRow(int i, Type t) => find.descendant(
          of: key('fminfo-sub-row-$i'),
          matching: find.byType(t),
        );
        String? url(int i) => tester.widget<FmCover>(inRow(i, FmCover)).url;

        expect(
          inRow(0, CoverArt),
          findsOneWidget,
          reason: 'it is in the library',
        );
        expect(inRow(0, FmCover), findsNothing);
        expect(
          fm.calls,
          isNot(contains('cover:Olivia Rodrigo|vampire')),
          reason: 'the library has it: nothing to ask',
        );
        expect(url(1), 'https://img.test/guts.png');
        expect(url(2), isNull, reason: 'Last.fm has no picture: the note');
        expect(inRow(2, FmCover), findsOneWidget);
        expect(url(3), 'https://img.test/sent.png');
        expect(fm.calls, contains('cover:Olivia Rodrigo|Big Hit'));
        expect(fm.calls, contains('cover:Olivia Rodrigo|Unknown Gem'));
        expect(
          fm.calls,
          isNot(contains('cover:Olivia Rodrigo|Sent One')),
          reason: 'Last.fm sent one with the track',
        );
        expect(
          find.descendant(
            of: key('fminfo-sub-row-1'),
            matching: find.text('2'),
          ),
          findsNothing,
          reason: 'the picture takes the place of the rank',
        );
        await tester.tap(key('fminfo-lists-close'));
        await flush(tester);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets('the popup keeps its size while the tab changes', (
      tester,
    ) async {
      await boot(tester, tracks: tracks, height: 1400);
      await openFromMenu(tester);
      await tester.ensureVisible(key('fminfo-explore'));
      await tester.tap(key('fminfo-explore'));
      await flush(tester);
      final tracksSize = tester.getSize(key('fminfo-lists-dialog'));
      await tester.tap(
        find.descendant(
          of: key('fminfo-lists-tabs'),
          matching: find.text('Similar artists'),
        ),
      );
      await flush(tester);
      expect(tester.getSize(key('fminfo-lists-dialog')), tracksSize);
      await tester.tap(key('fminfo-lists-close'));
      await flush(tester);
      await tester.tap(key('fminfo-close'));
      await settle(tester);
    });

    testWidgets(
      'the album has one button for its track list, in a popup without tabs, with the length of each track and the total',
      (tester) async {
        final (_, fm) = await boot(tester, tracks: tracks, height: 1400);
        await openFromMenu(tester);
        await tester.ensureVisible(key('fminfo-tracklist'));
        await tester.tap(key('fminfo-tracklist'));
        await flush(tester);
        expect(key('fminfo-lists-dialog'), findsOneWidget);
        expect(key('fminfo-lists-tabs'), findsNothing);
        expect(tester.widget<Text>(key('fminfo-lists-title')).data, 'GUTS');
        Finder row(int i, String text) => find.descendant(
          of: key('fminfo-sub-row-$i'),
          matching: find.text(text),
        );
        expect(row(0, 'all-american bitch'), findsOneWidget);
        expect(row(0, '2:45'), findsOneWidget);
        expect(row(1, '3:04'), findsOneWidget);
        expect(
          row(2, '3:39'),
          findsOneWidget,
          reason: 'Last.fm does not know how long it is, the library does',
        );
        expect(
          tester.widget<Text>(key('fminfo-sub-total')).data,
          '3 tracks · ${fmtLong(165 + 184 + 219)}',
        );
        // a track opens its details
        await tester.tap(key('fminfo-sub-row-1'));
        await flush(tester);
        expect(fm.calls, contains('track:Olivia Rodrigo|bad idea right?'));
        await tester.tap(key('fminfo-close').last);
        await flush(tester);
        await tester.tap(key('fminfo-lists-close'));
        await flush(tester);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'a section folds up with its content still in it, and unfolds again',
      (tester) async {
        await boot(tester, tracks: tracks, height: 1400);
        await openFromMenu(tester);
        final before = tester.getSize(key('fminfo-artist')).height;
        await tester.tap(key('fminfo-head-artist'));
        await tester.pump(); // the animation starts on this frame
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          key('fminfo-open-artist'),
          findsOneWidget,
          reason: 'still there while it folds, not gone at once',
        );
        final mid = tester.getSize(key('fminfo-artist')).height;
        expect(mid, lessThan(before));
        expect(mid, greaterThan(60), reason: 'more than just the title');
        await tester.pump(const Duration(milliseconds: 400));
        expect(key('fminfo-open-artist'), findsNothing);
        expect(tester.getSize(key('fminfo-artist')).height, lessThan(mid));
        await tester.tap(key('fminfo-head-artist'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(key('fminfo-open-artist'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getSize(key('fminfo-artist')).height, closeTo(before, 1));
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'a track Last.fm has no page for says so and can be tried again; the artist is still shown',
      (tester) async {
        final (_, fm) = await boot(tester, height: 1800);
        fm.trackError = LastFmException(6, 'Track not found');
        app.charts.select(mode: ChartsMode.tracks);
        app.go(Kind.charts);
        await flush(tester);
        await tester.tap(key('chart-row-2')); // Gamma by Cy: no album is known
        await flush(tester);
        expect(
          tester.widget<Text>(key('fminfo-error-track')).data,
          'Last.fm has no page for this.',
        );
        expect(key('fminfo-artist'), findsOneWidget);
        expect(
          key('fminfo-album'),
          findsNothing,
          reason: 'the track did not say which album',
        );

        fm.trackError = null;
        await tester.tap(key('fminfo-retry-track'));
        await flush(tester);
        expect(key('fminfo-error-track'), findsNothing);
        expect(key('fminfo-open-track'), findsOneWidget);
        expect(fm.calls, contains('album:Cy|GUTS'));
        expect(
          key('fminfo-album'),
          findsOneWidget,
          reason: 'now it said: GUTS',
        );
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets(
      'with a key but no login: details without your scrobbles, and a note on how to get them',
      (tester) async {
        await boot(tester, connected: false, tracks: tracks);
        await openFromMenu(tester);
        expect(key('fminfo-mine-track'), findsNothing);
        expect(key('fminfo-listeners-track'), findsOneWidget);
        final note = find.text(
          'Connect Last.fm in Settings to see your own scrobbles here.',
        );
        await tester.scrollUntilVisible(
          note,
          200,
          scrollable: find
              .descendant(
                of: key('fminfo-dialog'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(note, findsOneWidget);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );

    testWidgets('the menu entry is only there with an API key', (tester) async {
      await boot(tester, keys: false, connected: false, tracks: tracks);
      await openMenu(tester);
      expect(
        find.text('Track info'),
        findsOneWidget,
        reason: 'the menu is open',
      );
      expect(find.text('Last.fm details'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
    });

    testWidgets('unknown artists get no entry', (tester) async {
      await boot(tester, tracks: [fakeTrack('Song', artist: 'Unknown Artist')]);
      await openMenu(tester);
      expect(find.text('Track info'), findsOneWidget);
      expect(find.text('Last.fm details'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
    });

    testWidgets(
      'a Last.fm history entry that is not in the library opens its details too',
      (tester) async {
        final (_, fm) = await boot(tester);
        final now = DateTime.now();
        fm.recent = [
          FmEntry(
            'Nobody',
            'Unknown Song',
            album: 'Elsewhere',
            playedAt: now.millisecondsSinceEpoch ~/ 1000 - 60,
          ),
        ];
        fm.historyAt = now;
        fm.topAt = now;
        app.go(Kind.recent);
        await flush(tester);
        expect(find.byIcon(Icons.cloud_outlined), findsOneWidget);
        await tester.tap(key('fm-row'));
        await flush(tester);
        expect(fm.calls, contains('track:Nobody|Unknown Song'));
        expect(fm.calls, contains('album:Nobody|Elsewhere'));
        expect(key('fminfo-dialog'), findsOneWidget);
        await tester.tap(key('fminfo-close'));
        await settle(tester);
      },
    );
  });

  group('Settings → Last.fm statistics', () {
    Future<void> toSettings(WidgetTester tester) async {
      app.go(Kind.settings);
      await flush(tester);
      final s = find
          .descendant(
            of: find.byType(SettingsView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(key('lastfm-stats'), 300, scrollable: s);
      await tester.pump();
    }

    String text(WidgetTester tester, String k) => find
        .descendant(of: key(k), matching: find.byType(Text))
        .evaluate()
        .map((e) => (e.widget as Text).data)
        .first!;

    testWidgets(
      'scrobbles, artists, albums and tracks, since when, and a refresh button',
      (tester) async {
        final (_, fm) = await boot(tester);
        await toSettings(tester);
        expect(text(tester, 'lastfm-stat-scrobbles'), '123,456');
        expect(text(tester, 'lastfm-stat-artists'), '2,345');
        expect(text(tester, 'lastfm-stat-albums'), '4,567');
        expect(text(tester, 'lastfm-stat-tracks'), '9,876');
        expect(
          tester.widget<Text>(key('lastfm-stats-since')).data,
          contains('2008'),
        );
        expect(
          fm.calls.where((c) => c == 'stats').length,
          1,
          reason: 'opening Settings asks once',
        );

        fm.statsNow = FmUserStats(
          scrobbles: 123999,
          artists: 2346,
          albums: 4568,
          tracks: 9877,
          registered: 1200000000,
          at: DateTime.now(),
        );
        await tester.tap(key('lastfm-stats-refresh'));
        await flush(tester);
        expect(text(tester, 'lastfm-stat-scrobbles'), '123,999');
        expect(fm.calls.where((c) => c == 'stats').length, 2);

        fm.failStats = true;
        await tester.tap(key('lastfm-stats-refresh'));
        await flush(tester);
        expect(
          tester.widget<Text>(key('lastfm-stats-error')).data,
          'Rate limit exceeded',
        );
        expect(
          text(tester, 'lastfm-stat-scrobbles'),
          '123,999',
          reason: 'the last figures stay',
        );
        await settle(tester);
      },
    );

    testWidgets('not shown without a login', (tester) async {
      await boot(tester, connected: false);
      app.go(Kind.settings);
      await flush(tester);
      expect(key('lastfm-stats'), findsNothing);
      await settle(tester);
    });
  });

  group('the Charts tab setting', () {
    testWidgets(
      'a choice saved before the tab existed does not hide it; hiding it sticks',
      (tester) async {
        final (h, _) = await boot(tester);
        h.lib.cfg['tabs'] = ['tracks', 'albums']; // saved by an older version
        expect(app.visibleTabs, [Kind.tracks, Kind.albums, Kind.charts]);
        app.setTabVisible(Kind.charts, false);
        expect(app.visibleTabs, [Kind.tracks, Kind.albums]);
        expect(h.lib.cfg['tabs.known'], contains('charts'));
        app.setTabVisible(Kind.charts, true);
        expect(app.visibleTabs, [Kind.tracks, Kind.albums, Kind.charts]);
        await settle(tester);
      },
    );
  });
}

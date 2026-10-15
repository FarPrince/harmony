import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/expressive.dart';
import 'package:harmony/ui/views.dart' show sortedTracks;
import 'package:harmony/ui/widgets.dart' show coverPx;

import 'helpers.dart';

Widget host(Widget child, {ThemeData? theme}) => MaterialApp(
  theme:
      theme ?? expressiveTheme(expressiveScheme(Colors.teal, Brightness.light)),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  group('motion', () {
    test(
      'every spring starts at 0, settles at 1 and takes a sensible time',
      () {
        for (final s in [
          Motion.fastSpatial,
          Motion.spatial,
          Motion.slowSpatial,
          Motion.fastEffects,
          Motion.effects,
          Motion.slowEffects,
        ]) {
          expect(s.transform(0), 0);
          expect(s.transform(1), 1);
          expect(s.transform(.999), closeTo(1, .01));
          expect(s.duration.inMilliseconds, inInclusiveRange(100, 800));
        }
      },
    );

    test('spatial springs overshoot a little, effect springs never do', () {
      double peak(SpringCurve c) =>
          [for (var i = 0; i <= 200; i++) c.transform(i / 200)]
              .reduce((a, b) => a > b ? a : b);
      expect(peak(Motion.spatial), inExclusiveRange(1.001, 1.05));
      expect(peak(Motion.fastSpatial), greaterThan(1.05));
      for (final e in [
        Motion.fastEffects,
        Motion.effects,
        Motion.slowEffects,
      ]) {
        expect(peak(e), lessThanOrEqualTo(1.0 + 1e-9));
      }
    });

    test('stiffer springs settle sooner', () {
      expect(Motion.fastEffects.duration, lessThan(Motion.effects.duration));
      expect(Motion.effects.duration, lessThan(Motion.slowEffects.duration));
      expect(Motion.spatial.duration, lessThan(Motion.slowSpatial.duration));
    });
  });

  group('theme', () {
    test('buttons are pills that become rounded squares when pressed', () {
      final t = expressiveTheme(
        expressiveScheme(Colors.indigo, Brightness.dark),
      );
      final shape = t.filledButtonTheme.style!.shape!;
      expect(shape.resolve({}), isA<StadiumBorder>());
      expect(
        shape.resolve({WidgetState.pressed}),
        isA<RoundedRectangleBorder>(),
      );
    });

    test('headings are emphasized', () {
      final t = expressiveTheme(
        expressiveScheme(Colors.indigo, Brightness.light),
      );
      expect(t.textTheme.headlineLarge!.fontWeight, FontWeight.w700);
      expect(t.textTheme.labelLarge!.fontWeight, FontWeight.w600);
    });

    test('the expressive scheme is more colorful than the default one', () {
      final base = ColorScheme.fromSeed(seedColor: Colors.indigo);
      final expr = expressiveScheme(Colors.indigo, Brightness.light);
      expect(expr.secondary, isNot(base.secondary));
    });

    test('switches show a check mark in their thumb when on', () {
      final thumb = expressiveTheme(
        expressiveScheme(Colors.teal, Brightness.light),
      ).switchTheme.thumbIcon!;
      expect(thumb.resolve({WidgetState.selected})!.icon, Icons.check);
      expect(thumb.resolve({}), isNull);
    });

    test('the primary roles keep the seed hue while the secondary roles turn away from it', () {
      double hue(Color c) => HSLColor.fromColor(c).hue;
      double gap(double a, double b) {
        final d = (a - b).abs() % 360;
        return d > 180 ? 360 - d : d;
      }

      for (final seed in [
        Colors.orange,
        Colors.teal,
        const Color(0xFF5B8DEF),
      ]) {
        final cs = expressiveScheme(seed, Brightness.light);
        expect(
          gap(hue(cs.primary), hue(seed)),
          lessThan(35),
          reason: 'primary stays near the seed',
        );
        expect(
          gap(hue(cs.secondary), hue(cs.primary)),
          greaterThan(15),
          reason: 'secondary is a contrasting hue',
        );
      }
    });
  });

  group('connected button group', () {
    testWidgets(
      'selects a segment on tap and only the selected one is a full pill',
      (tester) async {
        var value = 'a';
        await tester.pumpWidget(
          host(
            StatefulBuilder(
              builder: (c, set) => ConnectedButtonGroup<String>(
                height: 40,
                segments: const [
                  GroupSegment('a', 'Alpha'),
                  GroupSegment('b', 'Beta'),
                  GroupSegment('c', 'Gamma'),
                ],
                selected: value,
                onChanged: (v) => set(() => value = v),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        BorderRadius radius(String label) {
          final m = tester.widget<Material>(
            find
                .ancestor(of: find.text(label), matching: find.byType(Material))
                .first,
          );
          return (m.shape! as RoundedRectangleBorder).borderRadius
              as BorderRadius;
        }

        // outer ends are round, inner corners small, the selected segment is a full pill
        expect(radius('Alpha').topLeft.x, 20);
        expect(radius('Alpha').topRight.x, 20, reason: 'selected = full pill');
        expect(radius('Beta').topLeft.x, 8);
        expect(radius('Beta').topRight.x, 8);
        expect(radius('Gamma').topRight.x, 20);
        expect(radius('Gamma').topLeft.x, 8);

        await tester.tap(find.text('Beta'));
        await tester.pumpAndSettle();
        expect(value, 'b');
        expect(radius('Beta').topLeft.x, 20);
        expect(radius('Beta').topRight.x, 20);
        expect(
          radius('Alpha').topRight.x,
          8,
          reason: 'the old selection relaxes back',
        );
      },
    );

    testWidgets('segments sit 2 dp apart', (tester) async {
      await tester.pumpWidget(
        host(
          ConnectedButtonGroup<int>(
            segments: const [GroupSegment(1, 'One'), GroupSegment(2, 'Two')],
            selected: 1,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final one = tester.getTopRight(
        find
            .ancestor(of: find.text('One'), matching: find.byType(Material))
            .first,
      );
      final two = tester.getTopLeft(
        find
            .ancestor(of: find.text('Two'), matching: find.byType(Material))
            .first,
      );
      expect(two.dx - one.dx, 2);
    });
  });

  group('play button', () {
    testWidgets('is a circle while paused and a rounded square while playing', (
      tester,
    ) async {
      var playing = false;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (c, set) => Column(
              children: [
                PlayPauseButton(
                  playing: playing,
                  onPressed: () => set(() => playing = !playing),
                  size: 60,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      double radius() {
        final m = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(PlayPauseButton),
                matching: find.byType(Material),
              )
              .first,
        );
        return ((m.shape! as RoundedRectangleBorder).borderRadius
                as BorderRadius)
            .topLeft
            .x;
      }

      expect(radius(), closeTo(30, .1), reason: 'paused = circle');
      await tester.tap(find.byType(PlayPauseButton));
      await tester.pumpAndSettle();
      expect(playing, true);
      expect(radius(), closeTo(18, .1), reason: 'playing = rounded square');
      expect(find.byType(AnimatedIcon), findsOneWidget);
    });

    testWidgets('is disabled without a handler', (tester) async {
      await tester.pumpWidget(
        host(const PlayPauseButton(playing: false, onPressed: null)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PlayPauseButton), warnIfMissed: false);
      // nothing to assert beyond "does not throw"
    });
  });

  group('wavy slider', () {
    testWidgets('a tap seeks to that fraction of the track', (tester) async {
      debugStaticWave = true;
      double? seeked;
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 400,
            child: WavySlider(
              value: 0,
              max: 200,
              playing: true,
              onChanged: (_) {},
              onChangeEnd: (v) => seeked = v,
            ),
          ),
        ),
      );
      final box = tester.getRect(find.byType(WavySlider));
      await tester.tapAt(Offset(box.left + box.width * .25, box.center.dy));
      expect(seeked, closeTo(50, 1));
      await tester.pumpAndSettle(); // static wave: the ticker finishes
    });

    testWidgets('dragging reports every position, then the final one', (
      tester,
    ) async {
      debugStaticWave = true;
      final moves = <double>[];
      double? end;
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 400,
            child: WavySlider(
              value: 0,
              max: 100,
              playing: false,
              onChanged: moves.add,
              onChangeEnd: (v) => end = v,
            ),
          ),
        ),
      );
      final c = tester.getCenter(find.byType(WavySlider));
      final g = await tester.startGesture(Offset(c.dx - 150, c.dy));
      await g.moveBy(const Offset(100, 0));
      await g.moveBy(const Offset(100, 0));
      await g.up();
      await tester.pumpAndSettle();
      expect(moves.length, greaterThanOrEqualTo(2));
      expect(moves.last, greaterThan(moves.first));
      expect(end, closeTo(moves.last, .001));
    });

    testWidgets('does nothing without a handler (no track)', (tester) async {
      await tester.pumpWidget(
        host(
          const SizedBox(
            width: 300,
            child: WavySlider(value: 0, max: 1, playing: false),
          ),
        ),
      );
      await tester.tap(find.byType(WavySlider));
      await tester.pumpAndSettle();
    });

    testWidgets(
      'the wave travels while playing and the ticker stops when paused',
      (tester) async {
        debugStaticWave = false;
        Future<void> build(bool playing) => tester.pumpWidget(
          host(
            SizedBox(
              width: 300,
              child: WavySlider(
                value: 50,
                max: 100,
                playing: playing,
                onChanged: (_) {},
              ),
            ),
          ),
        );
        await build(true);
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.hasRunningAnimations,
          isTrue,
          reason: 'the wave is moving',
        );
        await build(false);
        await tester.pumpAndSettle(
          const Duration(milliseconds: 50),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 5),
        );
        expect(
          tester.hasRunningAnimations,
          isFalse,
          reason: 'paused: flat line, no frames needed',
        );
        debugStaticWave = true;
      },
    );
  });

  group('segmented list', () {
    testWidgets('large outer corners, small inner corners, 2 dp apart', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 300,
            child: SegmentedList(
              children: const [Text('one'), Text('two'), Text('three')],
            ),
          ),
        ),
      );
      BorderRadius r(String t) {
        final m = tester.widget<Material>(
          find
              .ancestor(of: find.text(t), matching: find.byType(Material))
              .first,
        );
        return (m.shape! as RoundedRectangleBorder).borderRadius
            as BorderRadius;
      }

      expect(r('one').topLeft.x, 28);
      expect(r('one').bottomLeft.x, lessThan(8));
      expect(r('two').topLeft.x, lessThan(8));
      expect(r('two').bottomLeft.x, lessThan(8));
      expect(r('three').bottomLeft.x, 28);
      final a = tester.getBottomLeft(
        find
            .ancestor(of: find.text('one'), matching: find.byType(Material))
            .first,
      );
      final b = tester.getTopLeft(
        find
            .ancestor(of: find.text('two'), matching: find.byType(Material))
            .first,
      );
      expect(b.dy - a.dy, 2);
    });
  });

  group('loading shape', () {
    testWidgets('paints and animates, then disposes cleanly', (tester) async {
      await tester.pumpWidget(host(const LoadingShape()));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(LoadingShape), findsOneWidget);
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(host(const SizedBox()));
    });
  });

  group('lists', () {
    test('sortedTracks sorts without case, by the chosen key, with a stable tie-break, and does not touch the source', () {
      final a = fakeTrack('b song', artist: 'zed', album: 'X', no: 2);
      final b = fakeTrack('A song', artist: 'Alpha', album: 'Y', no: 1);
      final c = fakeTrack('c song', artist: 'alpha', album: 'X', no: 1);
      final src = [a, b, c];
      expect(sortedTracks(src, 'title', true), [b, a, c]);
      expect(sortedTracks(src, 'title', false), [c, a, b]);
      expect(sortedTracks(src, 'artist', true), [
        c,
        b,
        a,
      ], reason: 'artist, then album');
      expect(sortedTracks(src, 'album', true), [
        c,
        a,
        b,
      ], reason: 'album, then track number');
      expect(src, [a, b, c]);
    });

    test('sortedTracks by numbers', () {
      final a = fakeTrack('a', dur: 30)..plays = 5;
      final b = fakeTrack('b', dur: 10)..plays = 9;
      final c = fakeTrack('c', dur: 20)..plays = 1;
      expect(sortedTracks([a, b, c], 'time', true), [b, c, a]);
      expect(sortedTracks([a, b, c], 'plays', false), [b, a, c]);
    });

    testWidgets(
      'a decode size is one of a few buckets so resizing a grid does not decode again',
      (tester) async {
        tester.view.devicePixelRatio = 1.5;
        addTearDown(tester.view.resetDevicePixelRatio);
        final sizes = <int>{};
        await tester.pumpWidget(
          Builder(
            builder: (c) {
              for (var w = 60; w <= 300; w += 3) {
                sizes.add(coverPx(c, w.toDouble()));
              }
              return const SizedBox();
            },
          ),
        );
        expect(
          sizes.length,
          lessThanOrEqualTo(5),
          reason: 'about 80 widths, a handful of decode sizes',
        );
        expect(
          sizes.every(
            (s) => const [96, 160, 256, 384, 512, 768, 1024].contains(s),
          ),
          isTrue,
        );
        expect(
          sizes.reduce((a, b) => a > b ? a : b),
          greaterThanOrEqualTo(300 * 1.5),
        );
      },
    );
  });

  group('library caches', () {
    test('memo is reused until the tracks change', () async {
      final h = Harness();
      await h.init(tracks: [fakeTrack('a'), fakeTrack('b')]);
      var builds = 0;
      int build() => ++builds;
      expect(h.lib.memo('k', build), 1);
      expect(h.lib.memo('k', build), 1);
      expect(builds, 1);
      h.lib.refreshForTest(); // data changed
      expect(h.lib.memo('k', build), 2);
      h.lib.saveSoon();
      expect(h.lib.memo('k', build), 3);
      h.dispose();
    });

    test('a cover is known synchronously after the first lookup', () async {
      final h = Harness();
      final t = fakeTrack('a');
      await h.init(tracks: [t]);
      expect(h.lib.coverNow(t).known, isFalse);
      final f = await h.lib.coverFor(
        t,
      ); // no file on disk: resolves to "no cover"
      expect(f, isNull);
      expect(h.lib.coverNow(t).known, isTrue);
      expect(h.lib.coverNow(t).file, isNull);
      h.dispose();
    });

    test('currentPath only fires when the playing track changes', () async {
      final h = Harness();
      await h.init(tracks: [fakeTrack('a'), fakeTrack('b')]);
      final seen = <String?>[];
      app.currentPath.addListener(() => seen.add(app.currentPath.value));
      await h.player.playList(h.lib.tracks, 0);
      h.player.setVolume(.4); // not a track change
      h.player.setShuffle(true);
      expect(seen, ['/music/a.mp3']);
      await h.player.next();
      expect(seen.last, isNot('/music/a.mp3'));
      h.dispose();
    });
  });
}

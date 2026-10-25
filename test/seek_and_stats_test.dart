import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/settings.dart' show SettingsView;

import 'helpers.dart';

void main() {
  testWidgets(
    'seeking never leaves the track: before the start is 0, past the end is the end',
    (tester) async {
      final h = Harness();
      final ts = [fakeTrack('Alpha', dur: 30), fakeTrack('Beta')];
      await h.init(tracks: ts);
      addTearDown(h.dispose);
      await h.player.playList(ts, 0);
      final b = h.backends.firstWhere((b) => b.path == ts[0].path);

      await h.player.seek(const Duration(seconds: -3));
      expect(
        b.at,
        Duration.zero,
        reason: 'a negative position makes mpv count from the end',
      );
      await h.player.seek(const Duration(seconds: 500));
      expect(b.at, const Duration(seconds: 30));
      await tester.pump(
        const Duration(seconds: 2),
      ); // the debounced library save
    },
  );

  testWidgets(
    'while the window is out of use the seek row stands still, except for a seek; it catches up on return',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      final h = Harness();
      final ts = [fakeTrack('Alpha', dur: 120)];
      await h.init(tracks: ts);
      addTearDown(h.dispose);
      await h.player.playList(ts, 0);
      await tester.pumpWidget(const HarmonyApp());
      await tester.pump();
      final b = h.backends.firstWhere((b) => b.path == ts[0].path);

      b.emitPosition(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('0:05'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      b.emitPosition(const Duration(seconds: 6));
      b.emitPosition(const Duration(milliseconds: 6900));
      b.emitPosition(const Duration(milliseconds: 7700));
      await tester.pump();
      expect(find.text('0:05'), findsOneWidget);

      b.emitPosition(const Duration(seconds: 40)); // a seek (media keys, MPRIS)
      await tester.pump();
      expect(find.text('0:40'), findsOneWidget);
      b.emitPosition(const Duration(seconds: 41));
      await tester.pump();
      expect(find.text('0:40'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('0:41'), findsOneWidget);
      await tester.pump(
        const Duration(seconds: 2),
      ); // the debounced library save
    },
  );

  testWidgets(
    'Left near the start stays at the start; Right near the end stays at the end',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      final ts = [fakeTrack('Alpha', dur: 30), fakeTrack('Beta')];
      await h.init(tracks: ts);
      addTearDown(h.dispose);
      await h.player.playList(ts, 0);
      await tester.pumpWidget(const HarmonyApp());
      await tester.pump();
      final b = h.backends.firstWhere((b) => b.path == ts[0].path);

      b.emitPosition(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(b.at, Duration.zero);

      b.emitPosition(const Duration(seconds: 28));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(b.at, const Duration(seconds: 30));
      expect(
        h.player.current?.title,
        'Alpha',
        reason: 'seeking never changes the track by itself',
      );
      await tester.pump(
        const Duration(seconds: 2),
      ); // the debounced library save
    },
  );

  for (final size in [
    const Size(1280, 800),
    const Size(860, 820),
    const Size(420, 860),
  ]) {
    testWidgets(
      'the statistics tiles share one size and shape and alternate their tones at ${size.width.toInt()} px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final h = Harness();
        // 51 h 20 min: the longest value used to wrap to two lines and make its tile taller
        await h.init(
          tracks: [
            for (var i = 0; i < 12; i++)
              fakeTrack(
                'Song $i',
                dur: 15400,
                album: 'Album $i',
                artist: 'Artist $i',
              ),
          ],
        );
        addTearDown(h.dispose);
        await tester.pumpWidget(const HarmonyApp());
        await tester.pump();
        app.go(Kind.settings);
        await tester.pump(const Duration(milliseconds: 400));
        final stats = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey &&
              (w.key! as ValueKey).value.toString().startsWith('stat-'),
        );
        await tester.scrollUntilVisible(
          find.text('Statistics'),
          300,
          scrollable: find
              .descendant(
                of: find.byType(SettingsView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pump();
        expect(stats, findsNWidgets(5));
        final sizes = {
          for (final e in stats.evaluate())
            tester.getSize(find.byWidget(e.widget)),
        };
        expect(
          sizes,
          hasLength(1),
          reason: 'every tile has the same size: $sizes',
        );
        final colors = [
          for (final e in stats.evaluate())
            ((e.widget as Container).decoration! as ShapeDecoration).color,
        ];
        expect(
          colors.toSet(),
          hasLength(2),
          reason: 'the tones alternate between two colors',
        );
        for (var i = 2; i < colors.length; i++) {
          expect(
            colors[i],
            colors[i - 2],
            reason: 'tile $i repeats tile ${i - 2}',
          );
        }
        expect(colors[0], isNot(colors[1]));
        expect(
          {
            for (final e in stats.evaluate())
              ((e.widget as Container).decoration! as ShapeDecoration).shape,
          },
          hasLength(1),
          reason: 'the same shape',
        );
        // the value that used to wrap onto two lines is on screen, on one line
        expect(find.text('51 h 20 min'), findsOneWidget);
      },
    );
  }
}

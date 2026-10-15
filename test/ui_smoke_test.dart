import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';

import 'helpers.dart';

void main() {
  final sizes = {
    'desktop': const Size(1280, 800),
    'narrow': const Size(860, 820),
    'small': const Size(820, 600),
    'phone': const Size(420, 860),
  };

  for (final e in sizes.entries) {
    testWidgets('every page renders without errors at ${e.key} size', (
      tester,
    ) async {
      tester.view.physicalSize = e.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      await tester.runAsync(
        () => h.init(
          tracks: [
            for (var i = 1; i <= 8; i++)
              fakeTrack('Song $i', album: i < 5 ? 'First' : 'Second', no: i),
          ],
        ),
      );
      addTearDown(h.dispose);
      final problems = <String>[];
      var where = 'initial';
      final prev = FlutterError.onError;
      FlutterError.onError = (d) {
        final st = (d.stack?.toString().split('\n') ?? const <String>[])
            .where((l) => l.contains('harmonoid'))
            .take(4)
            .join(' <- ');
        problems.add(
          '$where: ${d.exceptionAsString().split('\n').take(3).join(' / ')} @ $st',
        );
      };
      void check(String w) => where = w;

      await tester.pumpWidget(const HarmonyApp());
      await tester.pump();
      check('initial');

      for (final d in [
        const Dest(Kind.tracks),
        const Dest(Kind.albums),
        const Dest(Kind.artists),
        const Dest(Kind.genres),
        const Dest(Kind.added),
        const Dest(Kind.recent),
        const Dest(Kind.most),
        Dest(Kind.album, h.lib.tracks[0].albumKey),
        const Dest(Kind.artist, 'Artist'),
        const Dest(Kind.genre, 'Genre'),
        const Dest(Kind.search, 'song'),
        const Dest(Kind.settings),
      ]) {
        check('page ${d.kind}');
        app.go(d.kind, d.arg);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        check('page ${d.kind}');
      }

      // with a track playing: player bar + now playing overlay
      check('playing');
      await tester.runAsync(() => h.player.playList(h.lib.tracks, 0));
      await tester.pump();
      check('player bar with track');
      // the panel buttons and volume are reachable at every width, not only in the wide dock
      for (final k in [
        'audio-info-button',
        'audio-panel-button',
        'lyrics-settings-button',
      ]) {
        expect(
          find.byKey(ValueKey(k)),
          findsOneWidget,
          reason: '$k in the dock',
        );
      }
      check('now playing lyrics');
      app.openNowPlaying('lyrics');
      await tester.pump();
      check('now playing lyrics');
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const ValueKey('audio-panel-button')),
        findsOneWidget,
        reason: 'dock tools while Now playing is open',
      );
      check('now playing queue');
      app.openNowPlaying('queue');
      await tester.pump();
      check('now playing queue');
      FlutterError.onError = prev;
      for (final pr in problems.take(2)) {
        debugPrint('FIRST>> $pr');
      }
      expect(problems.toSet().toList(), isEmpty);
    });
  }
}

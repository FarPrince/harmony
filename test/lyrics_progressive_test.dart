import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';

import 'helpers.dart';

String lrc(int n) => [
  for (var i = 0; i < n; i++)
    '[${(i * 3 ~/ 60).toString().padLeft(2, '0')}:${(i * 3 % 60).toString().padLeft(2, '0')}.00]line $i',
].join('\n');

void main() {
  testWidgets(
    'a long song opens on the current line; the rest is built in the next frames',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      final t = fakeTrack('Long', dur: 900)..lyrics = lrc(200);
      await h.init(tracks: [t]);
      addTearDown(h.dispose);
      await tester.pumpWidget(const HarmonyApp());
      await h.player.playList([t], 0);
      h.backends[0].emitPosition(const Duration(seconds: 151)); // line 50 plays
      await tester.pump();

      app.openNowPlaying('lyrics');
      await tester.pump();
      expect(
        find.text('line 50'),
        findsNothing,
        reason: 'the first frame only measures: no 200-line build',
      );

      await tester.pump(const Duration(milliseconds: 30));
      expect(
        find.text('line 50'),
        findsOneWidget,
        reason: 'the current line is built first',
      );
      expect(
        find.text('line 150'),
        findsNothing,
        reason: 'far lines are still empty boxes',
      );

      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('line 150'),
        findsOneWidget,
        reason: 'everything is built a few frames later',
      );
      expect(find.text('line 0'), findsOneWidget);

      // the pane opened where the song is, not at the top
      final y = tester.getCenter(find.text('line 50')).dy;
      expect(y, inInclusiveRange(250, 700));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 10),
      );
    },
  );

  testWidgets(
    'opening the same song again is instant (heights are remembered)',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      final t = fakeTrack('Again', dur: 900)..lyrics = lrc(60);
      await h.init(tracks: [t]);
      addTearDown(h.dispose);
      await tester.pumpWidget(const HarmonyApp());
      await h.player.playList([t], 0);
      await tester.pump();
      app.openNowPlaying('lyrics');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('line 5'), findsOneWidget);
      app.closeNowPlaying();
      await tester.pump(const Duration(milliseconds: 600));
      app.openNowPlaying('lyrics');
      await tester
          .pump(); // first frame of the second opening: nothing to measure
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('line 5'), findsOneWidget);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 10),
      );
    },
  );

  testWidgets('a library notification does not rebuild the lyrics', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = Harness();
    final t = fakeTrack('Quiet', dur: 900)..lyrics = lrc(30);
    await h.init(tracks: [t]);
    addTearDown(h.dispose);
    await tester.pumpWidget(const HarmonyApp());
    await h.player.playList([t], 0);
    await tester.pump();
    app.openNowPlaying('lyrics');
    await tester.pump(); // the pane starts measuring in this frame ...
    await tester.pump(
      const Duration(milliseconds: 800),
    ); // ... and is complete after this one
    final before = tester.element(find.text('line 3')).widget;
    h.lib.refreshForTest(); // any settings change or play count notifies the library
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester.element(find.text('line 3')).widget,
      same(before),
      reason: 'same Text instance: the pane was not rebuilt',
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 10),
    );
  });
}

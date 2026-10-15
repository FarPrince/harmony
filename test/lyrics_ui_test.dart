import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';

import 'helpers.dart';

void main() {
  for (final size in [
    const Size(1280, 720),
    const Size(820, 600),
    const Size(420, 860),
  ]) {
    testWidgets(
      'now playing with synced lyrics renders and follows playback at ${size.width.toInt()}px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final h = Harness();
        final t = fakeTrack('Song', dur: 60)
          ..lyrics =
              '[ti:x]\n[00:01.00]first line\n[00:05.00]second line\n[00:09.00]third line\n[00:13.00]fourth line\n[00:17.00]fifth line\n[00:21.00]sixth line';
        await h.init(tracks: [t]);
        addTearDown(h.dispose);
        await tester.pumpWidget(const HarmonyApp());
        await tester.pump();
        await h.player.playList([t], 0);
        await tester.pump();
        app.openNowPlaying('lyrics');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.takeException(),
          isNull,
          reason: 'building the lyrics view',
        );
        expect(find.text('first line'), findsOneWidget);

        h.backends[0].emitPosition(const Duration(seconds: 6));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          tester.takeException(),
          isNull,
          reason: 'syncing to the active line',
        );
        final active = tester.widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text('second line'),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        );
        final other = tester.widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: find.text('fifth line'),
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        );
        expect(
          active.style.color,
          isNot(other.style.color),
          reason: 'active line is highlighted',
        );

        // tapping a line seeks to it
        await tester.ensureVisible(find.text('fourth line'));
        await tester.pumpAndSettle(); // let the follow animation finish
        await tester.ensureVisible(find.text('fourth line'));
        await tester.pump();
        await tester.tap(find.text('fourth line'));
        await tester.pump();
        expect(h.backends[0].at, const Duration(seconds: 13));
        await tester.pump(const Duration(seconds: 2));
      },
    );
  }
}

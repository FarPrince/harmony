import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';

import 'helpers.dart';

void main() {
  testWidgets(
    'typing in the search field never triggers shortcuts; outside it they work',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      final ts = [fakeTrack('Alpha'), fakeTrack('Beta')];
      await h.init(tracks: ts);
      addTearDown(h.dispose);
      await h.player.playList(ts, 0);
      await tester.pumpWidget(const HarmonyApp());
      await tester.pump();
      expect(h.player.playing, isTrue);

      // focus the search field and type text that contains every shortcut letter
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pump();
      expect(
        h.player.playing,
        isTrue,
        reason: 'space in the search box must not pause',
      );
      expect(
        h.player.q.shuffle,
        isFalse,
        reason: 'S must not toggle shuffle while typing',
      );
      expect(h.player.muted, isFalse);
      expect(h.player.q.repeat.index, 0);

      // Escape leaves the field; then shortcuts work again
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        h.player.playing,
        isFalse,
        reason: 'space toggles playback when not typing',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      expect(h.player.q.shuffle, isTrue);
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

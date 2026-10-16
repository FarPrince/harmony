import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/models.dart';

import 'helpers.dart';
import 'lastfm_ui_test.dart' show boot, flush;

/// Where the popup menu is: the box that scrolls its entries (as tall as they are unless the window is too small).
Rect menuRect(WidgetTester tester) => tester.getRect(
  find
      .ancestor(
        of: find.byType(PopupMenuItem<String>).first,
        matching: find.byType(SingleChildScrollView),
      )
      .first,
);

void main() {
  List<Track> many() => [
    for (var i = 0; i < 24; i++)
      fakeTrack(
        'Song ${i.toString().padLeft(2, '0')}',
        artist: 'Ann',
        album: 'One',
        no: i + 1,
      ),
  ];

  Finder buttons() => find.byIcon(Icons.more_vert);

  testWidgets(
    'the 3-dot button opens its menu right under it, growing leftwards from the button',
    (tester) async {
      await boot(tester, tracks: many(), height: 1000);
      await flush(tester);
      final b = tester.getRect(buttons().first);
      await tester.tap(buttons().first);
      await flush(tester);
      final m = menuRect(tester);
      expect(
        m.top,
        closeTo(b.bottom + 10, 4),
        reason: 'directly under the 40 px button, not covering it',
      );
      expect(
        m.right,
        closeTo(b.right + 10, 4),
        reason: 'its right edge is level with the button, as the button is on the right',
      );
      expect(
        m.left,
        lessThan(b.left - 100),
        reason: 'so it grows to the left, not off the window',
      );
      expect(m.overlaps(b.deflate(2)), isFalse);
    },
  );

  testWidgets(
    'a button low in the window gets its menu above it, its bottom edge on the button',
    (tester) async {
      await boot(tester, tracks: many(), height: 1000);
      await flush(tester);
      // a row in the lower part: there is room above for the whole menu but not below it
      final low = [
        for (var i = 0; i < tester.widgetList(buttons()).length; i++)
          if (tester.getRect(buttons().at(i)).top > 640 &&
              tester.getRect(buttons().at(i)).bottom < 900)
            i,
      ];
      expect(low, isNotEmpty);
      final b = tester.getRect(buttons().at(low.first));
      await tester.tap(buttons().at(low.first));
      await flush(tester);
      final m = menuRect(tester);
      expect(
        m.bottom,
        closeTo(b.top - 10, 4),
        reason: 'the menu ends where the button starts',
      );
      expect(m.top, greaterThan(0));
      expect(m.overlaps(b.deflate(2)), isFalse);
    },
  );

  testWidgets(
    'with room in neither direction the menu takes the larger side and scrolls inside the window',
    (tester) async {
      await boot(tester, tracks: many(), height: 560);
      await flush(tester);
      final b = tester.getRect(buttons().first);
      await tester.tap(buttons().first);
      await flush(tester);
      final m = menuRect(tester);
      expect(
        m.top,
        closeTo(b.bottom + 10, 4),
        reason: 'still right under the button',
      );
      expect(
        m.bottom,
        lessThanOrEqualTo(560 - 8 + 1),
        reason: 'inside the window',
      );
      expect(find.byType(Scrollable), findsWidgets);
    },
  );

  testWidgets(
    'a right click opens the menu at the pointer, to its right on the left half and to its left on the right half',
    (tester) async {
      await boot(tester, tracks: many(), height: 1000);
      await flush(tester);
      Future<Rect> click(Offset at) async {
        final g = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await g.down(at);
        await g.up();
        await flush(tester);
        final m = menuRect(tester);
        await tester.tapAt(const Offset(5, 5)); // closes it
        await flush(tester);
        return m;
      }

      final left = await click(const Offset(500, 300));
      expect(left.left, closeTo(500, 3));
      expect(
        left.top,
        closeTo(300, 3),
        reason: 'its top left corner is at the pointer',
      );
      final right = await click(const Offset(1100, 300));
      expect(right.right, closeTo(1100, 3));
      expect(right.top, closeTo(300, 3));
    },
  );

  testWidgets('the sort menu opens under its button, not over it', (
    tester,
  ) async {
    await boot(tester, tracks: many(), height: 1000);
    await flush(tester);
    final b = tester.getRect(find.byKey(const ValueKey('sort-tracks')));
    await tester.tap(find.byKey(const ValueKey('sort-tracks')));
    await flush(tester);
    final first = tester.getRect(
      find.byType(CheckedPopupMenuItem<String>).first,
    );
    expect(
      first.top,
      greaterThanOrEqualTo(b.bottom - 1),
      reason: 'the first entry starts below the button',
    );
    expect(first.left, closeTo(b.left, 20));
  });
}

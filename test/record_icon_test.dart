import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/record_icon.dart';

void main() {
  Future<ui.Image> render(WidgetTester tester, Color c, double size) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: RecordIcon(size: size, color: c),
          ),
        ),
      ),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    return (await tester.runAsync(() => boundary.toImage()))!;
  }

  Future<Color> pixel(WidgetTester tester, ui.Image img, int x, int y) async {
    final data = (await tester.runAsync(() => img.toByteData()))!;
    final i = (y * img.width + x) * 4;
    return Color.fromARGB(
      data.getUint8(i + 3),
      data.getUint8(i),
      data.getUint8(i + 1),
      data.getUint8(i + 2),
    );
  }

  testWidgets(
    'icon: dark tile, accent-coloured round record, dark label with an accent play triangle, transparent corners',
    (tester) async {
      const accent = Color(0xFF7F65B2);
      final img = await render(tester, accent, 200);
      expect(img.width, 200);
      // unit = 200/256 px; the centre is at 100
      Future<Color> at(double ux, double uy) => pixel(
        tester,
        img,
        (ux * 200 / 256).round(),
        (uy * 200 / 256).round(),
      );
      final triangle = await at(127, 128); // inside the play triangle
      expect(triangle.toARGB32() & 0xFFFFFF, accent.toARGB32() & 0xFFFFFF);
      final label = await at(
        170,
        128,
      ); // right of the triangle, inside the label (r 50)
      expect(
        label.computeLuminance(),
        lessThan(0.02),
        reason: 'the label is near black',
      );
      final record = await at(
        218,
        128,
      ); // between the grooves and the record's edge
      expect(record.toARGB32() & 0xFFFFFF, accent.toARGB32() & 0xFFFFFF);
      final tile = await at(240, 128); // outside the record, inside the tile
      expect(
        tile.computeLuminance(),
        lessThan(0.05),
        reason: 'the tile is dark',
      );
      expect(tile.toARGB32() & 0xFFFFFF, isNot(accent.toARGB32() & 0xFFFFFF));
      final corner = await pixel(tester, img, 2, 2);
      expect(corner.a, 0, reason: 'outside the rounded tile is transparent');
    },
  );

  testWidgets('the accent follows the colour passed in', (tester) async {
    for (final c in [const Color(0xFFE8A838), const Color(0xFF3FB27F)]) {
      final img = await render(tester, c, 120);
      final p = await pixel(
        tester,
        img,
        (127 * 120 / 256).round(),
        60,
      ); // inside the play triangle
      expect(p.toARGB32() & 0xFFFFFF, c.toARGB32() & 0xFFFFFF);
    }
  });

  testWidgets('renders at tiny sizes without errors', (tester) async {
    for (final s in [16.0, 24.0, 30.0]) {
      await render(tester, Colors.orange, s);
      expect(tester.takeException(), isNull);
    }
  });
}

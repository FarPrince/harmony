import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The app icon drawn in code: a rounded-square tile, a round record in [color], a dark label and a rounded play
/// triangle. Same artwork (and numbers) as assets/icon/harmony.svg, which scripts/make_icon.py generates.
class RecordIcon extends StatelessWidget {
  const RecordIcon({super.key, this.size = 28, required this.color});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Harmony',
    child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _RecordPainter(color)),
    ),
  );
}

class _RecordPainter extends CustomPainter {
  _RecordPainter(this.accent);
  final Color accent;

  static const _tileHalf = 120.0, _tileN = 5.0;
  static const _recordR = 100.0;
  static const _labelR = 50.0;
  static const _play = [Offset(113, 103), Offset(113, 153), Offset(154, 128)];
  static const _playStroke = 12.0;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.shortestSide / 256; // design units of the 256-px SVG
    final centre = size.center(Offset.zero);
    Offset at(double x, double y) =>
        centre + Offset((x - 128) * u, (y - 128) * u);

    Path closed(Iterable<Offset> points) {
      final p = Path()..moveTo(points.first.dx, points.first.dy);
      for (final o in points.skip(1)) {
        p.lineTo(o.dx, o.dy);
      }
      return p..close();
    }

    // tile: a superellipse, so the corners are squircles
    final tile = closed([
      for (var i = 0; i < 160; i++)
        () {
          final t = 2 * math.pi * i / 160;
          final c = math.cos(t), s = math.sin(t);
          return at(
            128 + _tileHalf * c.sign * math.pow(c.abs(), 2 / _tileN),
            128 + _tileHalf * s.sign * math.pow(s.abs(), 2 / _tileN),
          );
        }(),
    ]);
    canvas.drawPath(
      tile,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF28231A), Color(0xFF191510)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );

    // the record
    canvas.drawCircle(centre, _recordR * u, Paint()..color = accent);

    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..color = Colors.black.withValues(alpha: .13);
    groove.strokeWidth = (3 * u).clamp(.4, 3);
    canvas.drawCircle(centre, 80 * u, groove);
    groove.strokeWidth = (2.5 * u).clamp(.4, 3);
    canvas.drawCircle(centre, 68 * u, groove);

    canvas.drawCircle(
      centre,
      _labelR * u,
      Paint()..color = const Color(0xFF17130E),
    );

    // the play triangle: fill + a round-joined stroke of the same color gives rounded corners
    final triangle = closed([for (final o in _play) at(o.dx, o.dy)]);
    canvas.drawPath(triangle, Paint()..color = accent);
    canvas.drawPath(
      triangle,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = _playStroke * u,
    );
  }

  @override
  bool shouldRepaint(_RecordPainter old) => old.accent != accent;
}

import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/warmup.dart';

void main() {
  testWidgets(
    'the font warm-up waits out an endless animation without spinning',
    (tester) async {
      // An idle scheduler task re-posted itself on every event-loop turn while this ran: the fake clock never advanced.
      final c = AnimationController(
        vsync: const TestVSync(),
        duration: const Duration(seconds: 1),
      )..repeat();
      scheduleFontWarmUp();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      c.dispose();
      // Quiet now: the fonts are resolved and the timer stops (a pending timer would fail the test).
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

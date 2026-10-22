import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/expressive.dart';

void main() {
  testWidgets(
    'the slow clock steps only while listened to and while the window is in use',
    (tester) async {
      var steps = 0;
      void count() => steps++;
      await tester.pump(const Duration(seconds: 1));
      expect(steps, 0);

      slowClock.addListener(count);
      await tester.pump(const Duration(seconds: 1));
      expect(steps, inInclusiveRange(20, 25), reason: 'about 24 a second');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(slowClock.inUse, isFalse);
      final before = steps;
      await tester.pump(const Duration(seconds: 1));
      expect(steps, before, reason: 'not focused: no steps (and no frames)');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 1));
      expect(steps, greaterThan(before + 20));

      slowClock.removeListener(count);
      final after = steps;
      await tester.pump(const Duration(seconds: 1));
      expect(steps, after, reason: 'nobody listens: the timer is stopped');
    },
  );
}

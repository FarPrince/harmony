import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/widgets.dart';

void main() {
  test('fmtWhen: how long ago something was played', () {
    final now = DateTime(2026, 10, 16, 15, 30);
    String f(DateTime t) => fmtWhen(t.millisecondsSinceEpoch, now: now);
    expect(f(now), 'Just now');
    expect(f(now.subtract(const Duration(seconds: 59))), 'Just now');
    expect(
      f(now.add(const Duration(seconds: 30))),
      'Just now',
      reason: 'clock skew',
    );
    expect(f(now.subtract(const Duration(minutes: 1))), '1 min ago');
    expect(
      f(now.subtract(const Duration(minutes: 3, seconds: 20))),
      '3 min ago',
    );
    expect(f(now.subtract(const Duration(minutes: 59))), '59 min ago');
    expect(f(now.subtract(const Duration(hours: 1))), '1 h ago');
    expect(f(now.subtract(const Duration(hours: 5, minutes: 40))), '5 h ago');
    expect(
      f(DateTime(2026, 10, 15, 14)),
      'Yesterday',
      reason: 'more than 24 h, previous calendar day',
    );
    expect(f(DateTime(2026, 10, 14, 23)), '2 days ago');
    expect(f(DateTime(2026, 10, 10, 9)), '6 days ago');
    expect(f(DateTime(2026, 10, 9, 9)), 'Oct 9');
    expect(f(DateTime(2026, 3, 1)), 'Mar 1');
    expect(f(DateTime(2025, 12, 31)), 'Dec 31, 2025');
  });
}

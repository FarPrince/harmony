import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/panels.dart';

void main() {
  testWidgets(
    'NumField: typed value sticks after Enter and blur; out-of-range shows the clamped value; outside changes sync',
    (tester) async {
      var value = 1.0;
      final calls = <double>[];
      late StateSetter set;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (c, s) {
                set = s;
                return Column(
                  children: [
                    NumField(
                      value: value,
                      onSubmit: (v) {
                        calls.add(v);
                        s(() => value = v.clamp(0.5, 2.0));
                      },
                    ),
                    const TextField(key: ValueKey('other')),
                  ],
                );
              },
            ),
          ),
        ),
      );
      final field = find.byType(TextField).first;
      await tester.enterText(field, '1.25');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump();
      expect(value, 1.25);
      expect(calls, [1.25], reason: 'committed exactly once');
      await tester.tap(
        find.byKey(const ValueKey('other')),
      ); // blur must not re-apply anything
      await tester.pump();
      await tester.pump();
      expect(value, 1.25);
      expect(calls, [1.25]);

      await tester.enterText(field, '9');
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pump();
      await tester.pump();
      expect(value, 2.0, reason: 'clamped by the owner');
      expect(
        tester.widget<TextField>(field).controller!.text,
        '2.00',
        reason: 'field shows the clamped value',
      );

      await tester.enterText(
        field,
        'abc',
      ); // garbage is ignored and the field is restored
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pump();
      await tester.pump();
      expect(value, 2.0);
      expect(tester.widget<TextField>(field).controller!.text, '2.00');

      set(() => value = 0.75); // changed elsewhere (slider) while not focused
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, '0.75');
    },
  );
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/ui/browser.dart';

void main() {
  testWidgets('folder browser navigates and returns the chosen directory', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final root = Directory.systemTemp.createTempSync('br-');
    addTearDown(() => root.deleteSync(recursive: true));
    Directory('${root.path}/Rock/Live').createSync(recursive: true);
    Directory('${root.path}/Jazz').createSync();
    File('${root.path}/note.txt').writeAsStringSync('x');

    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async =>
                result = await browsePath(c, start: root.path),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entry-Rock')), findsOneWidget);
    expect(find.byKey(const ValueKey('entry-Jazz')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('entry-note.txt')),
      findsNothing,
      reason: 'files hidden in folder mode',
    );

    await tester.tap(find.byKey(const ValueKey('entry-Rock')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entry-Live')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('browse-choose')));
    await tester.pumpAndSettle();
    expect(result, '${root.path}/Rock');
  });

  testWidgets('file mode shows only matching files and requires a selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final root = Directory.systemTemp.createTempSync('br-');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/a.jpg').writeAsStringSync('x');
    File('${root.path}/b.txt').writeAsStringSync('x');
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => result = await browsePath(
              c,
              start: root.path,
              pickFileExts: ['.jpg', '.png'],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('entry-b.txt')), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('browse-choose')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('entry-a.jpg')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('browse-choose')));
    await tester.pumpAndSettle();
    expect(result, '${root.path}/a.jpg');
  });
}

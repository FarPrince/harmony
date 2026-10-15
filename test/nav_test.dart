import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';

import 'helpers.dart';

void main() {
  addFolderFlow();
  libraryRefreshTests();
  for (final empty in [true, false]) {
    testWidgets(
      'tapping Settings in the sidebar opens it (${empty ? 'empty' : 'filled'} library)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final h = Harness();
        await tester.runAsync(
          () => h.init(tracks: empty ? [] : [fakeTrack('A'), fakeTrack('B')]),
        );
        addTearDown(h.dispose);
        await tester.pumpWidget(const HarmonyApp());
        await tester.pump();
        tester.takeException();

        await tester.tap(find.byKey(const ValueKey('nav-settings')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(app.dest.kind, Kind.settings);
        expect(find.text('Library'), findsWidgets);
        expect(find.byKey(const ValueKey('add-folder')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('nav-albums')));
        await tester.pump();
        expect(app.dest.kind, Kind.albums);
      },
    );
  }
}

void addFolderFlow() {
  testWidgets(
    'Add folder button opens the browser and indexes the chosen folder',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      await tester.runAsync(() => h.init());
      addTearDown(h.dispose);
      final music = testMusicDir();
      await tester.pumpWidget(const HarmonyApp());
      app.go(Kind.settings);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('add-folder')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('browse-path')),
        music.resolveSymbolicLinksSync(),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('browse-choose')));
      await tester.pump();
      for (
        var i = 0;
        i < 200 && (h.lib.scanning || h.lib.tracks.isEmpty);
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(h.lib.folders, hasLength(1));
      expect(h.lib.tracks, hasLength(11));
      await tester.pump(const Duration(seconds: 2)); // flush debounced saves
    },
  );
}

void libraryRefreshTests() {
  testWidgets('pages update when the library changes (scan finishing)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = Harness();
    await tester.runAsync(() => h.init());
    addTearDown(h.dispose);
    await tester.pumpWidget(const HarmonyApp());
    await tester.pump();
    expect(find.text('Your library is empty'), findsOneWidget);

    h.lib.tracks.add(fakeTrack('Fresh Song'));
    h.lib.rebuildForTest();
    h.lib.refreshForTest(); // what scan() does when it finishes
    await tester.pump();
    expect(find.text('Your library is empty'), findsNothing);
    expect(find.text('Fresh Song'), findsOneWidget);

    app.go(Kind.albums);
    await tester.pump();
    expect(find.text('Album'), findsWidgets);
    h.lib.tracks.add(
      fakeTrack('Other', album: 'Brand New Album', artist: 'Someone'),
    );
    h.lib.rebuildForTest();
    h.lib.refreshForTest();
    await tester.pump();
    expect(
      find.text('Brand New Album'),
      findsOneWidget,
      reason: 'albums grid refreshes too',
    );
    await tester.pump(const Duration(seconds: 2));
  });
}

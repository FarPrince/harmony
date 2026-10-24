import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/selection.dart';

import 'helpers.dart';

final _tracks = [
  fakeTrack('A1', artist: 'Ann', album: 'One', no: 1),
  fakeTrack('A2', artist: 'Ann', album: 'One', no: 2),
  fakeTrack('B1', artist: 'Bob', album: 'Two', no: 1),
  fakeTrack('C1', artist: 'Cat', album: 'Three', no: 1),
];

Future<Harness> _boot(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final h = Harness();
  await h.init(tracks: _tracks);
  addTearDown(h.dispose);
  await tester.pumpWidget(const HarmonyApp());
  await tester.pump();
  return h;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 3)); // toast and bar animations
}

List<String> _titles(List<Track> l) => [for (final t in l) t.title];

void main() {
  test('albums, artists and genres resolve to their tracks in page order, each track once', () async {
    final h = Harness();
    await h.init(tracks: _tracks);
    addTearDown(h.dispose);
    final s = Selection()
      ..toggle((SelKind.track, _tracks[3].path))
      ..toggle((
        SelKind.album,
        h.lib.albums.values.firstWhere((a) => a.name == 'One').key,
      ))
      ..toggle((SelKind.artist, 'Ann')) // same tracks as the album: not twice
      ..toggle((SelKind.artist, 'Bob'))
      ..toggle((SelKind.artist, 'Nobody')); // not in the library
    expect(_titles(s.tracks(h.lib)), ['C1', 'A1', 'A2', 'B1']);
    s.toggle((SelKind.track, _tracks[3].path));
    expect(_titles(s.tracks(h.lib)), [
      'A1',
      'A2',
      'B1',
    ], reason: 'a second toggle drops it');
    s.clear();
    expect(s.active, isFalse);
    s.toggle((SelKind.genre, 'Genre'));
    expect(s.tracks(h.lib).length, 4);
  });

  testWidgets(
    'Ctrl+click and Shift+click select tracks; the bar queues them all and clears',
    (tester) async {
      await _boot(tester);
      app.go(Kind.tracks);
      await tester.pump();

      // a plain click plays as before
      await tester.tap(find.text('A1'));
      await tester.pump();
      expect(app.player.current!.title, 'A1');
      expect(app.selection.active, isFalse);
      expect(find.byKey(const ValueKey('sel-bar')), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('B1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(app.selection.length, 1);
      expect(
        app.player.current!.title,
        'A1',
        reason: 'a selection click does not play',
      );
      expect(find.byKey(const ValueKey('sel-bar')), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);

      // a plain click while something is selected picks too
      await tester.tap(find.text('C1'));
      await tester.pump();
      expect(app.selection.length, 2);
      await tester.pump(const Duration(milliseconds: 500)); // the bar slides in

      await tester.tap(find.byKey(const ValueKey('sel-queue')));
      await _settle(tester);
      expect(_titles(app.player.q.items), ['A1', 'A2', 'B1', 'C1', 'B1', 'C1']);
      expect(app.selection.active, isFalse);
      expect(find.byKey(const ValueKey('sel-bar')), findsNothing);

      // Shift+click picks a range (sorted by title: A1 A2 B1 C1)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('A2').first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('C1').first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(app.selection.length, 3);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const ValueKey('sel-next')));
      await _settle(tester);
      expect(_titles(app.player.q.items).sublist(0, 4), [
        'A1',
        'A2',
        'B1',
        'C1',
      ], reason: 'played next, in order');
    },
  );

  testWidgets(
    'album tiles are picked with their check box; Play plays them in the order picked',
    (tester) async {
      final h = await _boot(tester);
      app.go(Kind.albums);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500)); // the page switch
      final two = h.lib.albums.values.firstWhere((a) => a.name == 'Two').key;
      final one = h.lib.albums.values.firstWhere((a) => a.name == 'One').key;

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(find.text('Two')));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('select-album-$two')));
      await tester.pump();
      expect(app.selection.contains((SelKind.album, two)), isTrue);
      // with something picked every tile shows its box, and a plain click on a tile picks it instead of opening it
      await tester.tap(find.text('One'));
      await tester.pump();
      expect(app.dest.kind, Kind.albums);
      expect(app.selection.contains((SelKind.album, one)), isTrue);
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byKey(const ValueKey('sel-play')));
      await _settle(tester);
      expect(_titles(app.player.q.items), ['B1', 'A1', 'A2']);
      expect(app.player.current!.title, 'B1');
    },
  );

  testWidgets(
    'Escape clears the selection before going back; a new page clears it too',
    (tester) async {
      await _boot(tester);
      app.go(Kind.artists);
      await tester.pump();
      app.go(Kind.artist, 'Ann');
      await tester.pump();
      app.selection.toggle((SelKind.track, _tracks[0].path));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(app.selection.active, isFalse);
      expect(
        app.dest.kind,
        Kind.artist,
        reason: 'the first Escape only drops the selection',
      );
      app.selection.toggle((SelKind.track, _tracks[0].path));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(app.selection.active, isFalse);
      expect(app.dest.kind, Kind.artist);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(app.dest.kind, Kind.artists);

      app.selection.toggle((SelKind.artist, 'Ann'));
      app.go(Kind.tracks);
      await tester.pump();
      expect(
        app.selection.active,
        isFalse,
        reason: 'a selection belongs to its page',
      );
      await _settle(tester);
    },
  );
}

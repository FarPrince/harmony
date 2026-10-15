import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/main.dart';
import 'package:harmony/ui/app_state.dart';
import 'package:harmony/ui/views.dart';
import 'package:harmony/ui/widgets.dart';

import 'helpers.dart';

void main() {
  group('splitArtists', () {
    test('the requested example: "RAYE, Al Green" is two artists', () {
      expect(splitArtists('RAYE, Al Green'), ['RAYE', 'Al Green']);
    });

    test('commas, semicolons, feat./ft./featuring and slashes with spaces', () {
      expect(splitArtists('A; B'), ['A', 'B']);
      expect(splitArtists('A feat. B'), ['A', 'B']);
      expect(splitArtists('A ft B & C'), [
        'A',
        'B & C',
      ], reason: '& is not a separator (Simon & Garfunkel…)');
      expect(splitArtists('A featuring B, C'), ['A', 'B', 'C']);
      expect(splitArtists('A / B'), ['A', 'B']);
      expect(splitArtists('  A ,  B  '), ['A', 'B']);
    });

    test('single artists, duplicates and empties are handled', () {
      expect(splitArtists('Taylor Swift'), ['Taylor Swift']);
      expect(splitArtists('Same, same'), ['Same']);
      expect(splitArtists(''), ['']);
      expect(splitArtists('AC/DC'), [
        'AC/DC',
      ], reason: 'slash without spaces is part of a name');
    });

    test('known names that contain separators stay whole, even next to other artists', () {
      expect(splitArtists('Tyler, The Creator'), ['Tyler, The Creator']);
      expect(splitArtists('Tyler, The Creator, RAYE'), [
        'Tyler, The Creator',
        'RAYE',
      ]);
      expect(splitArtists('Earth, Wind & Fire feat. Al Green'), [
        'Earth, Wind & Fire',
        'Al Green',
      ]);
    });

    test('Track.artists and library grouping: the track belongs to every listed artist', () {
      final t = fakeTrack('Duet', artist: 'RAYE, Al Green');
      expect(t.artists, ['RAYE', 'Al Green']);
    });
  });

  testWidgets(
    'each artist of a multi-artist track is its own link; the artist pages both list the track',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final h = Harness();
      final duet = fakeTrack('Duet', artist: 'RAYE, Al Green', album: 'Collab');
      final solo = fakeTrack('Solo', artist: 'RAYE', album: 'Alone');
      await h.init(tracks: [duet, solo]);
      addTearDown(h.dispose);

      expect(h.lib.artists.keys.toSet(), {'RAYE', 'Al Green'});
      expect(h.lib.artists['RAYE']!.tracks.toSet(), {duet, solo});
      expect(h.lib.artists['Al Green']!.tracks, [duet]);
      expect(h.lib.artists['Al Green']!.albumKeys, {duet.albumKey});

      await tester.pumpWidget(const HarmonyApp());
      await tester.pump();
      // in the track list the artist cell has two separate links
      expect(
        find
            .descendant(
              of: find.byType(TrackRow).first,
              matching: find.byType(LinkText),
            )
            .evaluate()
            .length,
        greaterThanOrEqualTo(2),
      );
      final alGreen = find.widgetWithText(LinkText, 'Al Green').first;
      await tester.tap(alGreen);
      await tester.pump();
      expect(app.dest.kind, Kind.artist);
      expect(app.dest.arg, 'Al Green');
      await tester.pump(const Duration(milliseconds: 400)); // page transition
      expect(find.text('Duet'), findsWidgets);
      expect(
        find.text('Solo'),
        findsNothing,
        reason: 'only tracks featuring Al Green',
      );

      app.go(Kind.artists);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('RAYE'), findsOneWidget);
      expect(find.text('Al Green'), findsOneWidget);
      expect(
        find.text('RAYE, Al Green'),
        findsNothing,
        reason: 'no combined entry in the artists list',
      );
      await tester.pump(const Duration(seconds: 2));
    },
  );
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/lastfm_data.dart' show fmMaps;
import 'package:harmony/core/library.dart';
import 'package:harmony/core/storage.dart';
import 'package:harmony/ui/widgets.dart' show fmtInt;

import 'helpers.dart' show fakeTrack;

void main() {
  test('names are compared in lower case without the accents of the Latin-1 letters', () {
    expect(norm('Beyoncé'), 'beyonce');
    expect(
      norm('ÀÉÎÕÜ'),
      'aeiou',
      reason: 'upper case first, then the accents',
    );
    expect(norm('Año Façade Übermensch'), 'ano facade ubermensch');
    expect(norm('RAYE'), 'raye');
    expect(norm(''), '');
    expect(
      norm('東京 Tōkyō'),
      '東京 tōkyō',
      reason: 'what is not Latin-1 is left alone',
    );
    expect(norm('Mötley Crüe'), 'motley crue');
    expect(norm('Sigur Rós'), 'sigur ros');
    expect(norm('ß'), 'ß');
  });

  group('looking things up in the library', () {
    late Directory tmp;
    late Library lib;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('lib-lookup-');
      final store = Store();
      await store.initAt(tmp.path);
      lib = Library(store);
      lib.tracks.addAll([
        fakeTrack('Halo', artist: 'Beyoncé', album: 'I Am… Sasha Fierce'),
        fakeTrack('Daddy Lessons', artist: 'Beyoncé', album: 'Lemonade'),
        fakeTrack(
          'Feeling Good',
          artist: 'Muse, Nina Simone',
          album: 'Lemonade',
        ),
        fakeTrack('Hello', artist: 'Adele', album: '25')..genre = 'Pop Soul',
      ]);
      lib.rebuildForTest();
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('an artist by name, whatever the case and the accents', () {
      expect(lib.artistNamed('BEYONCE')?.name, 'Beyoncé');
      expect(lib.artistNamed('beyoncé')?.name, 'Beyoncé');
      expect(lib.artistNamed('Nina Simone')?.name, 'Nina Simone');
      expect(lib.artistNamed('Nobody'), isNull);
    });

    test('an album by its name and artist: the artist may be one of several, or none', () {
      expect(lib.albumOf('beyonce', 'LEMONADE')?.name, 'Lemonade');
      expect(
        lib.albumOf('', 'Lemonade'),
        isNotNull,
        reason: 'no artist: any album of that name',
      );
      expect(
        lib.albumOf('Nobody', 'Lemonade'),
        isNull,
        reason: 'another artist',
      );
      expect(lib.albumOf('Adele', '30'), isNull);
    });

    test('an album exactly: the artist has to be the one of the album', () {
      final a = lib.albumExactly('Beyoncé', 'Lemonade');
      expect(a, isNotNull);
      expect(a!.tracks.map((t) => t.title), ['Daddy Lessons']);
      expect(lib.albumExactly('', 'Lemonade'), isNull);
      expect(lib.albumExactly('Beyonc', 'Lemonade'), isNull);
    });

    test('a genre by name', () {
      expect(lib.genreNamed('pop soul'), 'Pop Soul');
      expect(lib.genreNamed('Rock'), isNull);
    });

    test('what is found follows the library when it changes', () {
      expect(lib.artistNamed('Newcomer'), isNull);
      expect(lib.albumOf('Newcomer', 'Debut'), isNull);
      expect(
        lib.historyItems([FmEntry('Newcomer', 'Opener')]).single.track,
        isNull,
      );
      lib.tracks.add(fakeTrack('Opener', artist: 'Newcomer', album: 'Debut'));
      lib.rebuildForTest();
      expect(lib.artistNamed('Newcomer')?.name, 'Newcomer');
      expect(lib.albumOf('newcomer', 'debut')?.name, 'Debut');
      expect(
        lib.historyItems([FmEntry('Newcomer', 'Opener')]).single.track?.title,
        'Opener',
      );
    });

    test('Last.fm entries find their files by the title with or without its notes, and by any of the artists', () {
      lib.tracks.add(
        fakeTrack('Halo (Live)', artist: 'Someone Else', album: 'Elsewhere'),
      );
      lib.rebuildForTest();
      final items = lib.historyItems([
        FmEntry('BEYONCE', 'halo'),
        FmEntry('Nina Simone', 'Feeling Good - Remastered'),
        FmEntry('Muse', 'Feeling Good'),
        FmEntry('Beyoncé', 'Halo'),
        FmEntry('Nobody', 'Halo'),
      ]);
      expect(items.length, 4, reason: 'the same song once');
      expect(items.map((i) => i.track?.artist), [
        'Beyoncé',
        'Muse, Nina Simone',
        'Muse, Nina Simone',
        null,
      ]);
    });
  });

  test('numbers get their thousands separators', () {
    expect(fmtInt(0), '0');
    expect(fmtInt(7), '7');
    expect(fmtInt(999), '999');
    expect(fmtInt(1000), '1,000');
    expect(fmtInt(12345), '12,345');
    expect(fmtInt(100000), '100,000');
    expect(fmtInt(1234567), '1,234,567');
    expect(fmtInt(20138316), '20,138,316');
    expect(fmtInt(-5), '-5');
    expect(fmtInt(-1234), '-1,234');
    expect(fmtInt(-123456), '-123,456');
  });

  test('what JSON decoding made is read as it is, any other map is copied', () {
    final decoded = <String, dynamic>{'a': 1};
    final loose = <Object?, Object?>{'a': 1};
    expect(identical(fmMaps(decoded).single, decoded), isTrue);
    expect(fmMaps([decoded, 'x', loose]).length, 2);
    expect(fmMaps(loose).single, {'a': 1});
    expect(fmMaps('').isEmpty, isTrue);
    expect(fmMaps(null).isEmpty, isTrue);
  });
}

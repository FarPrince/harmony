import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/artist_images.dart';
import 'package:harmony/core/library.dart';
import 'package:harmony/core/models.dart';
import 'package:harmony/core/storage.dart';

// 1x1 PNG
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  late HttpServer server;
  late Directory tmp;
  late Library lib;
  late ArtistImages images;
  final hits = <String>[];

  setUp(() async {
    hits.clear();
    tmp = Directory.systemTemp.createTempSync('art-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      hits.add(req.uri.path + (req.uri.hasQuery ? '?${req.uri.query}' : ''));
      if (req.uri.path == '/search/artist') {
        final q = req.uri.queryParameters['q']!;
        final base = 'http://127.0.0.1:${server.port}';
        final data = switch (q.toLowerCase()) {
          'radiohead' => [
            {
              'name': 'Radiohead Tribute Band',
              'picture_xl': '$base/img/wrong.png',
            },
            {'name': 'Radiohead', 'picture_xl': '$base/img/right.png'},
          ],
          'nobody' => <Map<String, String>>[],
          'lookalike' => [
            {'name': 'Some Other Artist', 'picture_xl': '$base/img/wrong.png'},
          ],
          'faceless' => [
            {
              'name': 'Faceless',
              'picture_xl': '$base/images/artist//1000x1000.jpg',
            },
          ],
          _ => [
            {'name': q, 'picture_xl': '$base/img/$q.png'},
          ],
        };
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'data': data}));
      } else if (req.uri.path.startsWith('/img/')) {
        req.response.headers.contentType = ContentType('image', 'png');
        req.response.add(req.uri.path.contains('wrong') ? [1, 2, 3] : png);
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    final store = Store();
    await store.initAt('${tmp.path}/data');
    lib = Library(store);
    images = ArtistImages(
      lib,
      searchBase: 'http://127.0.0.1:${server.port}/search/artist',
    );
  });
  tearDown(() async {
    images.dispose();
    await server.close(force: true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    tmp.deleteSync(recursive: true);
  });

  Track at(String artist, String path) => Track(
    path: path,
    title: 't',
    artist: artist,
    album: 'A',
    albumArtist: artist,
    genre: 'g',
  );

  test('downloads once for the exact-name match, caches on disk, never re-requests', () async {
    final f = await images.imageFor('Radiohead', [
      at('Radiohead', '${tmp.path}/m/x.mp3'),
    ]);
    expect(f, isNotNull);
    expect(
      f!.readAsBytesSync(),
      png,
      reason: 'picked the exact-name artist, not the tribute band',
    );
    final n = hits.length;
    expect(
      (await images.imageFor('Radiohead', const [])).toString(),
      f.toString(),
    );
    // a fresh service instance (next launch) must also hit the disk cache
    final again = ArtistImages(lib, searchBase: images.searchBase);
    expect(await again.imageFor('Radiohead', const []), isNotNull);
    expect(hits.length, n, reason: 'no new network requests');
    again.dispose();
  });

  test('no exact match, empty results and Deezer placeholder all give null and are remembered', () async {
    for (final name in ['Lookalike', 'Nobody', 'Faceless']) {
      expect(await images.imageFor(name, const []), isNull, reason: name);
    }
    final n = hits.length;
    final again = ArtistImages(lib, searchBase: images.searchBase);
    for (final name in ['Lookalike', 'Nobody', 'Faceless']) {
      expect(await again.imageFor(name, const []), isNull);
    }
    expect(
      hits.length,
      n,
      reason: 'misses are cached so we do not hammer the API',
    );
    again.dispose();
  });

  test('local artist.jpg wins and needs no network; folder.jpg only counts in an artist-named folder', () async {
    final dir = Directory('${tmp.path}/music/Some Band/Album')
      ..createSync(recursive: true);
    File('${tmp.path}/music/Some Band/artist.png').writeAsBytesSync(png);
    final f = await images.imageFor('Some Band', [
      at('Some Band', '${dir.path}/1.mp3'),
    ]);
    expect(f!.path, endsWith('Some Band/artist.png'));
    expect(hits, isEmpty);

    // album cover named folder.jpg inside the album dir of an unrelated folder must not become the artist photo
    final d2 = Directory('${tmp.path}/music/Mixed/Album')
      ..createSync(recursive: true);
    File('${d2.path}/folder.jpg').writeAsBytesSync(png);
    expect(
      images.localImage('Other', [at('Other', '${d2.path}/1.mp3')]),
      isNull,
    );
    final d3 = Directory('${tmp.path}/music/Other')
      ..createSync(recursive: true);
    File('${d3.path}/folder.jpg').writeAsBytesSync(png);
    expect(
      images.localImage('Other', [at('Other', '${d3.path}/Alb/1.mp3')]),
      isNotNull,
    );
  });

  test('online lookup can be disabled: no requests at all', () async {
    lib.cfgSet('artistImagesOnline', false);
    expect(await images.imageFor('Radiohead', const []), isNull);
    expect(hits, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 700));
  });

  test(
    'unknown artists are skipped; server errors are not cached as misses',
    () async {
      expect(await images.imageFor('Unknown Artist', const []), isNull);
      expect(hits, isEmpty);
      await server.close(force: true);
      expect(await images.imageFor('Radiohead', const []), isNull);
      final miss = Directory('${lib.store.dir.path}/artists')
          .listSync()
          .where((e) => e.path.endsWith('.miss'));
      expect(
        miss,
        isEmpty,
        reason: 'network failure must be retried later, not remembered',
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    },
  );
}

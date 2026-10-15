import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/lastfm.dart';
import 'package:harmony/core/library.dart';
import 'package:harmony/core/storage.dart';

import 'helpers.dart';

/// Minimal Last.fm API double. Validates api_sig exactly like the real service.
class FakeLastFm {
  late HttpServer server;
  final secret = 'shhh';
  final calls = <Map<String, String>>[];
  int? failWith; // next call returns this error code
  int get port => server.port;
  String get base => 'http://127.0.0.1:$port/2.0/';

  Future<void> start([int? port]) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port ?? 0);
    server.listen((req) async {
      final body = req.method == 'POST'
          ? await utf8.decoder.bind(req).join()
          : req.uri.query;
      final p = Uri(query: body).queryParameters;
      calls.add(p);
      Map<String, dynamic> out;
      final keys =
          p.keys
              .where((k) => k != 'format' && k != 'api_sig' && k != 'callback')
              .toList()
            ..sort();
      final expected = md5
          .convert(utf8.encode(keys.map((k) => '$k${p[k]}').join() + secret))
          .toString();
      if (failWith != null) {
        out = {'error': failWith, 'message': 'forced'};
        failWith = null;
      } else if (p['api_key'] != 'KEY') {
        out = {'error': 10, 'message': 'Invalid API key'};
      } else if (!(p['method'] ?? '').startsWith('user.') &&
          p['api_sig'] != expected) {
        out = {'error': 13, 'message': 'Invalid method signature supplied'};
      } else {
        switch (p['method']) {
          case 'auth.getToken':
            out = {'token': 'TOK'};
          case 'auth.getSession':
            out = p['token'] == 'TOK'
                ? {
                    'session': {'name': 'bob', 'key': 'SK123', 'subscriber': 0},
                  }
                : {'error': 14, 'message': 'Unauthorized Token'};
          case 'track.updateNowPlaying':
            out = {'nowplaying': {}};
          case 'track.scrobble':
            out = p['sk'] == 'SK123'
                ? {
                    'scrobbles': {
                      '@attr': {'accepted': 1},
                    },
                  }
                : {'error': 9, 'message': 'Invalid session key'};
          case 'user.getRecentTracks':
            final page = int.parse(p['page'] ?? '1');
            out = {
              'recenttracks': {
                '@attr': {'totalPages': '2'},
                'track': page == 1
                    ? [
                        {
                          'name': 'Playing now',
                          'artist': {'#text': 'Velvet Circuit'},
                          '@attr': {'nowplaying': 'true'},
                        },
                        {
                          'name': 'Afterglow',
                          'artist': {'#text': 'Velvet Circuit'},
                          'album': {'#text': 'Night Drive'},
                          'date': {'uts': '1700000300'},
                          'image': [
                            {
                              '#text': 'https://img.test/34s/a.png',
                              'size': 'small',
                            },
                            {
                              '#text': 'https://img.test/174s/a.png',
                              'size': 'large',
                            },
                            {
                              '#text': 'https://img.test/300x300/a.png',
                              'size': 'extralarge',
                            },
                          ],
                        },
                        {
                          'name': 'Low Tide',
                          'artist': {'#text': 'Velvet Circuit'},
                          'album': {'#text': 'Morning Light'},
                          'date': {'uts': '1700000200'},
                          'image': [
                            {
                              'size': 'large',
                              '#text': 'https://img.test/174s/2a96cbd8b46e442fc41c2b86b821562f.png',
                            },
                          ],
                        },
                      ]
                    : [
                        {
                          'name':
                              'Afterglow', // repeat: appears once in the list
                          'artist': {'#text': 'Velvet Circuit'},
                          'album': {'#text': 'Night Drive'},
                        },
                        {
                          'name': 'Not In Library',
                          'artist': {'#text': 'Nobody'},
                          'album': {'#text': 'X'},
                          'date': {'uts': '1700000100'},
                        },
                      ],
              },
            };
          case 'user.getTopTracks':
            out = {
              'toptracks': {
                '@attr': {'totalPages': '1'},
                'track': [
                  {
                    'name': 'Low Tide',
                    'playcount': '120',
                    'duration': '245',
                    'artist': {'name': 'Aurora Fields'},
                  },
                  {
                    'name': 'Afterglow',
                    'playcount': '80',
                    'artist': {'name': 'Velvet Circuit'},
                  },
                ],
              },
            };
          default:
            out = {'error': 3, 'message': 'Invalid Method'};
        }
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(out));
      await req.response.close();
    });
  }

  Future<void> stop() => server.close(force: true);
  List<Map<String, String>> of(String method) =>
      calls.where((c) => c['method'] == method).toList();
}

void main() {
  late FakeLastFm api;
  late Library lib;
  late LastFm fm;
  late Directory tmp;

  setUp(() async {
    api = FakeLastFm();
    await api.start();
    tmp = Directory.systemTemp.createTempSync('lfm-');
    final store = Store();
    await store.initAt(tmp.path);
    lib = Library(store);
    fm = LastFm(lib, baseUrl: api.base, authBase: 'https://example.test/auth/');
    fm.setKeys('KEY', 'shhh');
  });
  tearDown(() async {
    fm.dispose();
    await api.stop();
    await Future<void>.delayed(
      const Duration(milliseconds: 700),
    ); // let debounced saves finish before deleting
    tmp.deleteSync(recursive: true);
  });

  Future<void> connect() async {
    await fm.completeAuth(await fm.getToken());
    await fm
        .flush(); // wait for the flush completeAuth starts in the background
  }

  test(
    'api_sig: sorted name+value pairs + secret, format/callback excluded',
    () {
      final expected = md5.convert(utf8.encode('a1b2s3')).toString();
      expect(
        LastFm.sign({
          'b': '2',
          'a': '1',
          'format': 'json',
          'callback': 'x',
        }, 's3'),
        expected,
      );
      expect(
        LastFm.sign({'artist[1]': 'B', 'artist[0]': 'A'}, 'k'),
        md5.convert(utf8.encode('artist[0]Aartist[1]Bk')).toString(),
      );
    },
  );

  test('desktop auth flow: token → browser URL → session stored', () async {
    expect(fm.connected, isFalse);
    final token = await fm.getToken();
    expect(token, 'TOK');
    expect(
      fm.authUrl(token),
      'https://example.test/auth/?api_key=KEY&token=TOK',
    );
    await fm.completeAuth(token);
    expect(fm.connected, isTrue);
    expect(fm.username, 'bob');
    expect(fm.sessionKey, 'SK123');
    fm.disconnect();
    expect(fm.connected, isFalse);
  });

  test('wrong secret is rejected with the service error', () async {
    fm.setKeys('KEY', 'wrong');
    expect(
      () => fm.getToken(),
      throwsA(isA<LastFmException>().having((e) => e.code, 'code', 13)),
    );
    fm.setKeys('BAD', 'shhh');
    expect(
      () => fm.getToken(),
      throwsA(isA<LastFmException>().having((e) => e.code, 'code', 10)),
    );
  });

  test('now playing and scrobble send the right fields', () async {
    await connect();
    final t = fakeTrack('Song', dur: 200, artist: 'Band', album: 'LP');
    await fm.nowPlaying(t);
    final np = api.of('track.updateNowPlaying').single;
    expect(
      [np['artist'], np['track'], np['album'], np['duration'], np['sk']],
      ['Band', 'Song', 'LP', '200', 'SK123'],
    );
    await fm.scrobble(t, 1700000000);
    final sc = api.of('track.scrobble').single;
    expect(
      [
        sc['artist[0]'],
        sc['track[0]'],
        sc['album[0]'],
        sc['timestamp[0]'],
        sc['duration[0]'],
      ],
      ['Band', 'Song', 'LP', '1700000000', '200'],
    );
    expect(fm.queue, isEmpty);
    expect(fm.lastError, isNull);
  });

  test(
    'ineligible plays are never sent: <=30 s, disabled, not connected',
    () async {
      final short = fakeTrack('Jingle', dur: 25);
      await fm.scrobble(short, 1); // not connected
      await connect();
      await fm.scrobble(short, 1);
      fm.setEnabled(false);
      await fm.scrobble(fakeTrack('Long', dur: 300), 2);
      await fm.nowPlaying(fakeTrack('Long', dur: 300));
      expect(api.of('track.scrobble'), isEmpty);
      expect(api.of('track.updateNowPlaying'), isEmpty);
      expect(fm.queue, isEmpty);
    },
  );

  test(
    'offline: scrobbles queue up and flush in order once the service is back',
    () async {
      await connect();
      final port = api.port;
      await api.stop();
      await fm.scrobble(fakeTrack('One', dur: 100), 1001);
      await fm.scrobble(fakeTrack('Two', dur: 100), 1002);
      expect(fm.queue.map((s) => s.track), ['One', 'Two']);
      expect(fm.lastError, isNotNull);

      api = FakeLastFm();
      await api.start(port);
      await fm.flush();
      expect(fm.queue, isEmpty);
      final batch = api.of('track.scrobble').single;
      expect(
        [
          batch['track[0]'],
          batch['track[1]'],
          batch['timestamp[0]'],
          batch['timestamp[1]'],
        ],
        ['One', 'Two', '1001', '1002'],
      );
    },
  );

  test('large backlog is sent in batches of 50', () async {
    await connect();
    final port = api.port;
    await api.stop();
    for (var i = 0; i < 120; i++) {
      await fm.scrobble(fakeTrack('T$i', dur: 100), 2000 + i);
    }
    api = FakeLastFm();
    await api.start(port);
    await fm.flush();
    final sent = api.of('track.scrobble');
    expect(sent.length, 3);
    expect(
      sent.map((b) => b.keys.where((k) => k.startsWith('track[')).length),
      [50, 50, 20],
    );
    expect(fm.queue, isEmpty);
  });

  test('invalid session (9) keeps the queue and disconnects; bad params (6) drops the batch', () async {
    await connect();
    api.failWith = 9;
    await fm.scrobble(fakeTrack('Keep', dur: 100), 3000);
    expect(
      fm.connected,
      isFalse,
      reason: 'session cleared so the UI asks to reconnect',
    );
    expect(fm.queue.map((s) => s.track), ['Keep']);

    await connect();
    api.failWith = 6;
    await fm.scrobble(fakeTrack('Bad', dur: 100), 3001);
    expect(
      fm.queue,
      isEmpty,
      reason: 'a permanently bad batch must not wedge the queue',
    );
  });

  test('history: recent + top tracks are paged, cached, and every entry is kept (matched to the library where possible)', () async {
    await connect();
    await fm.refreshHistory();
    expect(fm.recent.map((e) => e.title), [
      'Playing now',
      'Afterglow',
      'Low Tide',
      'Afterglow',
      'Not In Library',
    ], reason: 'now-playing entry included, both pages read');
    expect(fm.top.map((e) => [e.title, e.playcount]), [
      ['Low Tide', 120],
      ['Afterglow', 80],
    ]);
    expect(api.of('user.getRecentTracks').map((c) => c['page']), ['1', '2']);
    expect(api.of('user.getRecentTracks').first['user'], 'bob');

    // what Last.fm says about each entry is kept
    final now = fm.recent.first;
    expect(now.nowPlaying, isTrue);
    expect(
      now.playedAt,
      fm.historyAt!.millisecondsSinceEpoch ~/ 1000,
      reason: 'no timestamp from Last.fm: dated with the refresh',
    );
    final glow = fm.recent[1];
    expect(glow.playedAt, 1700000300);
    expect(glow.album, 'Night Drive');
    expect(
      glow.image,
      'https://img.test/174s/a.png',
      reason: 'the "large" picture',
    );
    expect(
      fm.recent[2].image,
      isNull,
      reason: "Last.fm's grey placeholder is not a picture",
    );
    expect(fm.top.first.duration, 245);

    lib.tracks.addAll([
      fakeTrack('Afterglow', artist: 'Velvet Circuit', album: 'Night Drive'),
      fakeTrack(
        'Low Tide',
        artist: 'Aurora Fields, Velvet Circuit',
        album: 'Morning Light',
      ),
      fakeTrack('Other', artist: 'Someone'),
    ]);
    final recent = lib.historyItems(fm.recent);
    expect(recent.map((i) => i.entry.title), [
      'Playing now',
      'Afterglow',
      'Low Tide',
      'Not In Library',
    ], reason: 'every entry, the same song once, order kept');
    expect(recent.map((i) => i.track?.title), [
      null,
      'Afterglow',
      'Low Tide',
      null,
    ], reason: 'the library file where there is one');
    expect(lib.historyItems(fm.top).map((i) => i.track?.title), [
      'Low Tide',
      'Afterglow',
    ]);

    // survives a restart, with the details
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final again = LastFm(lib, baseUrl: api.base);
    await again.loadCachedHistory();
    expect(again.top.length, 2);
    expect(again.recent.length, 5);
    expect(again.recent[1].playedAt, 1700000300);
    expect(again.recent[1].image, 'https://img.test/174s/a.png');
    expect(again.top.first.duration, 245);
    expect(
      again.recent.first.nowPlaying,
      isFalse,
      reason: 'only a time after a restart',
    );
    expect(again.recent.first.playedAt, isNotNull);
    expect(again.topAt, isNotNull);
    again.dispose();
  });

  test('history: songs match without the "(From …)" / "[…]" / "- Remastered" notes, and across artist tags', () {
    lib.tracks.addAll([
      fakeTrack('Radhimaa', artist: 'Sooraj; Think Indie'),
      fakeTrack('Pattampoochi', artist: 'Vishwanath'),
      fakeTrack('Blue Hour - Remastered 2011', artist: 'Aurora Fields'),
      fakeTrack('Same Title', artist: 'Right Artist'),
    ]);
    String? hit(String artist, String title) =>
        lib.historyItems([FmEntry(artist, title)]).single.track?.title;
    expect(hit('Sooraj', 'Radhimaa (From "Think Indie")'), 'Radhimaa');
    expect(hit('Think Indie', 'Radhimaa'), 'Radhimaa');
    expect(
      hit('Vishwanath', 'Pattampoochi (From "Vishwanath & Sons")(Tamil)'),
      'Pattampoochi',
    );
    expect(
      hit('Aurora Fields', 'Blue Hour [Live]'),
      'Blue Hour - Remastered 2011',
    );
    expect(
      hit('Wrong Artist', 'Same Title'),
      isNull,
      reason: 'the artist has to fit too',
    );
    expect(hit('Nobody', 'Nothing'), isNull);
    // two Last.fm entries for the one file are two rows
    expect(
      lib
          .historyItems([
            const FmEntry('Sooraj', 'Radhimaa'),
            const FmEntry('Sooraj', 'Radhimaa (From "Think Indie")'),
          ])
          .map((i) => i.track?.title),
      ['Radhimaa', 'Radhimaa'],
    );
  });

  test('history: the Recently played page can refresh just the recent list, only when it is older than asked', () async {
    await connect();
    await fm.refreshHistory();
    api.calls.clear();
    await fm.refreshHistoryIfStale(
      maxAge: const Duration(seconds: 30),
      recentOnly: true,
    );
    expect(api.calls, isEmpty, reason: 'fresh');
    fm.historyAt = DateTime.now().subtract(const Duration(minutes: 2));
    await fm.refreshHistoryIfStale(
      maxAge: const Duration(seconds: 30),
      recentOnly: true,
    );
    expect(api.of('user.getRecentTracks'), isNotEmpty);
    expect(
      api.of('user.getTopTracks'),
      isEmpty,
      reason: 'the top list is left alone',
    );
    expect(fm.top.length, 2);
    // the top list has its own age
    api.calls.clear();
    await fm.refreshHistoryIfStale();
    expect(api.calls, isEmpty, reason: 'top list is only minutes old');
    fm.topAt = DateTime.now().subtract(const Duration(minutes: 10));
    await fm.refreshHistoryIfStale();
    expect(api.of('user.getTopTracks'), isNotEmpty);
  });

  test('history is only fetched when connected and enabled', () async {
    await fm.refreshHistory();
    expect(api.of('user.getRecentTracks'), isEmpty, reason: 'not connected');
    await connect();
    fm.setUseHistory(false);
    await fm.refreshHistory();
    expect(
      api.of('user.getRecentTracks'),
      isEmpty,
      reason: 'disabled in settings',
    );
    expect(fm.historyActive, isFalse);
  });
}

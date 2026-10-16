// A stand-in for Last.fm's read API for the frame-time benchmark: it runs on an isolate of its own, so building its replies
// never lands on the benchmark's UI thread. The numbers are those of a big account (about 100 000 scrobbles, 7 600 tracks);
// the names come from the library being benchmarked, so rows match files the way they do for a real account, and the
// pictures are Last.fm's grey placeholder (the app shows none), so nothing is fetched from the internet.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

/// Starts the server and returns its address (`http://127.0.0.1:port/2.0/`) and a way to stop it.
Future<(String base, void Function() stop)> startFakeLastFm({
  required List<String> artists,
  required List<(String, String)> albums,
  required List<(String, String)> tracks,
  int latencyMs = 15,
}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_serve, [
    port.sendPort,
    artists,
    [for (final (a, b) in albums) '$a\u0000$b'],
    [for (final (a, b) in tracks) '$a\u0000$b'],
    latencyMs,
  ]);
  final p = await port.first as int;
  return (
    'http://127.0.0.1:$p/2.0/',
    () => isolate.kill(priority: Isolate.immediate),
  );
}

const _placeholder =
    'https://lastfm.freetls.fastly.net/i/u/174s/2a96cbd8b46e442fc41c2b86b821562f.png';
final _pictures = [
  for (final s in const ['small', 'medium', 'large', 'extralarge'])
    {'#text': _placeholder, 'size': s},
];

const _totals = {'artist': 2400, 'album': 5000, 'track': 7600};
const _shares = {
  'overall': 1.0,
  '12month': .4,
  '6month': .25,
  '3month': .15,
  '1month': .07,
  '7day': .02,
};
const _tagPool = [
  'rock',
  'indie',
  'electronic',
  'pop',
  'alternative',
  'hip-hop',
  'jazz',
  'ambient',
  'folk',
  'metal',
  'punk',
  'soul',
  'classical',
  'r&b',
  'dance',
  'house',
  'techno',
  'blues',
  'country',
  'reggae',
  'synthpop',
  'shoegaze',
  'post-rock',
  'lo-fi',
  'soundtrack',
  'experimental',
  'funk',
  'disco',
  'trip-hop',
  'dream pop',
  'new wave',
  'idm',
  'singer-songwriter',
  'psychedelic',
  'hard rock',
  'trap',
  'emo',
  'grunge',
  'j-pop',
  'k-pop',
];

Future<void> _serve(List<Object> args) async {
  final reply = args[0] as SendPort;
  final artists = (args[1] as List).cast<String>();
  final albums = [
    for (final s in (args[2] as List).cast<String>()) s.split('\u0000'),
  ];
  final tracks = [
    for (final s in (args[3] as List).cast<String>()) s.split('\u0000'),
  ];
  final latency = Duration(milliseconds: args[4] as int);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  reply.send(server.port);

  // names: the library's first, then made-up ones, so a chart is as long as the account says
  String artistAt(int i) =>
      i < artists.length ? artists[i] : 'Far Artist ${i + 1}';
  (String, String) albumAt(int i) => i < albums.length
      ? (albums[i][0], albums[i][1])
      : (artistAt(i * 7 % 900), 'Far Album ${i + 1}');
  (String, String) trackAt(int i) => i < tracks.length
      ? (tracks[i][0], tracks[i][1])
      : (artistAt(i * 13 % 900), 'Far Track ${i + 1}');
  int plays(int rank) => math.max(1, (4200 * math.pow(rank, -.78)).round());
  // charts of other ranges show other entries first: a chart is the universe seen from a shifted place
  int shifted(int i, int seed, int total) => (i + seed * 37 % 60) % total;

  Map<String, dynamic> row(String kind, int i, int rank, int count) {
    final base = <String, dynamic>{
      'name': '',
      'playcount': '$count',
      '@attr': {'rank': '$rank'},
      'image': _pictures,
    };
    switch (kind) {
      case 'artist':
        base['name'] = artistAt(i);
      case 'album':
        final (a, n) = albumAt(i);
        base['name'] = n;
        base['artist'] = {'name': a};
      default:
        final (a, n) = trackAt(i);
        base['name'] = n;
        base['artist'] = {'name': a};
    }
    return base;
  }

  int scrobblesIn(int from, int to) => ((to - from) / 86400 * 50).round();

  Map<String, dynamic> answer(Map<String, String> p) {
    final method = p['method'] ?? '';
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    String kindOf(String m) => m.contains('Artist')
        ? 'artist'
        : m.contains('Album')
        ? 'album'
        : 'track';
    if (method == 'user.getInfo') {
      return {
        'user': {
          'name': 'bob',
          'playcount': '107000',
          'artist_count': '2400',
          'album_count': '5000',
          'track_count': '7600',
          'registered': {'unixtime': '${now - 12 * 365 * 86400}'},
        },
      };
    }
    if (method.startsWith('user.getTop') &&
        (method.endsWith('Artists') ||
            method.endsWith('Albums') ||
            method.endsWith('Tracks'))) {
      final kind = kindOf(method);
      final total = (_totals[kind]! * (_shares[p['period']] ?? 1)).round();
      final limit = int.tryParse(p['limit'] ?? '') ?? 50;
      final page = int.tryParse(p['page'] ?? '') ?? 1;
      final first = (page - 1) * limit;
      final last = math.min(total, first + limit);
      return {
        'top${kind}s': {
          kind: [
            for (var i = first; i < last; i++)
              row(kind, i, i + 1, plays(i + 1)),
          ],
          '@attr': {
            'user': 'bob',
            'total': '$total',
            'totalPages': '${(total / limit).ceil()}',
            'page': '$page',
            'perPage': '$limit',
          },
        },
      };
    }
    if (method.startsWith('user.getWeekly')) {
      final kind = kindOf(method);
      final from = int.parse(p['from']!), to = int.parse(p['to']!);
      final days = math.max(1, (to - from) / 86400);
      final n = math.min(1000, math.max(5, (days * 12).round()));
      final total = _totals[kind]!;
      final seed = from ~/ 86400;
      return {
        'weekly${kind}chart': {
          kind: [
            for (var i = 0; i < n; i++)
              {
                ...row(
                  kind,
                  shifted(i, seed, total),
                  i + 1,
                  math.max(1, (plays(i + 1) * days / 365).round()),
                ),
              },
          ],
        },
      };
    }
    if (method == 'user.getRecentTracks') {
      final from = int.parse(p['from'] ?? '${now - 365 * 86400}');
      final to = int.parse(p['to'] ?? '$now');
      final limit = int.tryParse(p['limit'] ?? '') ?? 50;
      final page = int.tryParse(p['page'] ?? '') ?? 1;
      final total = scrobblesIn(from, to);
      final first = (page - 1) * limit;
      final last = math.min(total, first + limit);
      return {
        'recenttracks': {
          'track': [
            for (var i = first; i < last; i++)
              {
                'name': trackAt(i * 31 % 900).$2,
                'artist': {'#text': trackAt(i * 31 % 900).$1},
                'album': {'#text': 'Album'},
                'date': {
                  'uts': '${to - (i * (to - from) ~/ math.max(1, total))}',
                },
                'image': _pictures,
              },
          ],
          '@attr': {
            'user': 'bob',
            'page': '$page',
            'perPage': '$limit',
            'totalPages': '${math.max(1, (total / limit).ceil())}',
            'total': '$total',
          },
        },
      };
    }
    if (method == 'user.getLovedTracks') {
      final limit = int.tryParse(p['limit'] ?? '') ?? 50;
      final page = int.tryParse(p['page'] ?? '') ?? 1;
      const total = 600;
      final first = (page - 1) * limit;
      return {
        'lovedtracks': {
          'track': [
            for (var i = first; i < math.min(total, first + limit); i++)
              {
                'name': trackAt(i).$2,
                'artist': {'name': trackAt(i).$1},
                'date': {'uts': '${now - i * 4 * 86400}'},
              },
          ],
          '@attr': {
            'total': '$total',
            'totalPages': '${(total / limit).ceil()}',
          },
        },
      };
    }
    if (method == 'artist.getTopTags') {
      final h = (p['artist'] ?? '').hashCode.abs();
      return {
        'toptags': {
          'tag': [
            for (var i = 0; i < 8; i++)
              {
                'name': _tagPool[(h + i * 7) % _tagPool.length],
                'count': '${100 - i * 11}',
              },
          ],
        },
      };
    }
    if (method == 'track.getInfo') {
      return {
        'track': {
          'name': p['track'],
          'artist': {'name': p['artist']},
          'album': {'title': 'Album', 'image': _pictures},
          'duration': '215000',
          'listeners': '12000',
          'playcount': '480000',
          'userplaycount': '12',
          'toptags': {'tag': <Object>[]},
        },
      };
    }
    if (method == 'artist.getInfo' || method == 'album.getInfo') {
      final artist = method == 'artist.getInfo';
      return {
        artist ? 'artist' : 'album': {
          'name': p[artist ? 'artist' : 'album'],
          if (!artist) 'artist': p['artist'],
          'image': _pictures,
          'stats': {
            'listeners': '90000',
            'playcount': '3100000',
            'userplaycount': '55',
          },
          'tags': {'tag': <Object>[]},
          'bio': {'summary': 'About this ${artist ? 'artist' : 'album'}.'},
          'tracks': {
            'track': [
              for (var i = 0; i < 12; i++)
                {
                  'name': 'Track ${i + 1}',
                  'duration': '${180 + i}',
                  '@attr': {'rank': '${i + 1}'},
                },
            ],
          },
        },
      };
    }
    if (method == 'artist.getTopTracks' ||
        method == 'artist.getTopAlbums' ||
        method == 'artist.getSimilar') {
      final (box, item) = switch (method) {
        'artist.getTopTracks' => ('toptracks', 'track'),
        'artist.getTopAlbums' => ('topalbums', 'album'),
        _ => ('similarartists', 'artist'),
      };
      final artist = p['artist'] ?? '';
      return {
        box: {
          item: [
            for (var i = 0; i < 50; i++)
              {
                'name': item == 'artist'
                    ? artistAt(i + 3)
                    : '$artist $item ${i + 1}',
                if (item != 'artist') 'artist': {'name': artist},
                'playcount': '${plays(i + 1) * 100}',
                'listeners': '${plays(i + 1) * 20}',
                'match': '${1 - i / 60}',
                'image': _pictures,
                '@attr': {'rank': '${i + 1}'},
              },
          ],
        },
      };
    }
    return {'error': 3, 'message': 'Invalid Method'};
  }

  await for (final req in server) {
    () async {
      final body = req.method == 'POST'
          ? await utf8.decoder.bind(req).join()
          : req.uri.query;
      final p = Uri(query: body).queryParameters;
      await Future<void>.delayed(latency);
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(answer(p)));
      await req.response.close();
    }();
  }
}

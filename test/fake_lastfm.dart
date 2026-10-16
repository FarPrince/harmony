import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Minimal Last.fm API double. Validates api_sig exactly like the real service.
class FakeLastFm {
  late HttpServer server;
  final secret = 'shhh';
  final calls = <Map<String, String>>[];
  int? failWith; // next call returns this error code

  /// How long the double takes to answer, and how many requests were on their way at once at most.
  Duration delay = Duration.zero;
  int inFlight = 0, peak = 0;

  /// Answers for a method, checked before the built-in ones (a test says what Last.fm sends for the call it is about).
  /// Return a map with an "error" key to fail the call.
  final overrides =
      <String, Map<String, dynamic> Function(Map<String, String>)>{};

  /// Reads the app does not sign (the real service accepts them with just the API key).
  static bool _unsigned(String m) =>
      m.startsWith('user.') ||
      m.endsWith('.getInfo') ||
      const {
        'artist.getTopTags',
        'artist.getTopTracks',
        'artist.getTopAlbums',
        'artist.getSimilar',
      }.contains(m);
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
      inFlight++;
      if (inFlight > peak) peak = inFlight;
      if (delay > Duration.zero) await Future<void>.delayed(delay);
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
      } else if (!_unsigned(p['method'] ?? '') && p['api_sig'] != expected) {
        out = {'error': 13, 'message': 'Invalid method signature supplied'};
      } else {
        final custom = overrides[p['method']];
        if (custom != null) {
          out = custom(p);
        } else {
          switch (p['method']) {
            case 'track.love':
            case 'track.unlove':
              out = p['sk'] == 'SK123'
                  ? {}
                  : {'error': 9, 'message': 'Invalid session key'};
            case 'auth.getToken':
              out = {'token': 'TOK'};
            case 'auth.getSession':
              out = p['token'] == 'TOK'
                  ? {
                      'session': {
                        'name': 'bob',
                        'key': 'SK123',
                        'subscriber': 0,
                      },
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
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(out));
      await req.response.close();
      inFlight--;
    });
  }

  Future<void> stop() => server.close(force: true);
  List<Map<String, String>> of(String method) =>
      calls.where((c) => c['method'] == method).toList();
}

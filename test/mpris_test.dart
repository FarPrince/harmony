@Tags(['dbus'])
library;

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:harmony/core/mpris.dart';
import 'package:harmony/core/queue.dart';

import 'helpers.dart';

/// Needs a session bus: `dbus-run-session -- flutter test test/mpris_test.dart`
void main() {
  final hasBus = hasPrivateBus;
  const name = 'org.mpris.MediaPlayer2.harmony';
  const player = 'org.mpris.MediaPlayer2.Player';

  group('MPRIS over a real D-Bus session', skip: hasBus ? false : 'no DBUS_SESSION_BUS_ADDRESS', () {
    late Harness h;
    late MprisService svc;
    late DBusClient client;
    late DBusRemoteObject remote;
    final tracks = [
      for (var i = 1; i <= 3; i++)
        fakeTrack('Song $i', dur: 100, artist: 'Band', album: 'LP', no: i),
    ];

    setUp(() async {
      h = Harness();
      await h.init(tracks: tracks);
      svc = MprisService(h.player, h.lib, client: DBusClient.session());
      expect(await svc.start(), isTrue);
      client = DBusClient.session();
      remote = DBusRemoteObject(
        client,
        name: name,
        path: DBusObjectPath(mprisPath),
      );
    });
    tearDown(() async {
      await svc.stop();
      await client.close();
      h.dispose();
    });

    Future<DBusValue> get(String prop) => remote.getProperty(player, prop);
    Future<void> call(String m, [List<DBusValue> args = const []]) =>
        remote.callMethod(player, m, args);

    test('root interface identifies the player', () async {
      expect(
        (await remote.getProperty(
          'org.mpris.MediaPlayer2',
          'Identity',
        ) as DBusString).value,
        'Harmony',
      );
      expect(
        (await remote.getProperty(
          'org.mpris.MediaPlayer2',
          'CanQuit',
        ) as DBusBoolean).value,
        isTrue,
      );
      expect(
        (await remote.getProperty(
          'org.mpris.MediaPlayer2',
          'HasTrackList',
        ) as DBusBoolean).value,
        isFalse,
      );
    });

    test('idle: Stopped, nothing to play', () async {
      expect((await get('PlaybackStatus') as DBusString).value, 'Stopped');
      expect((await get('CanPlay') as DBusBoolean).value, isFalse);
      expect((await get('CanControl') as DBusBoolean).value, isTrue);
    });

    test(
      'media keys: PlayPause / Next / Previous / Pause / Play drive the player',
      () async {
        await h.player.playList(tracks, 0);
        expect((await get('PlaybackStatus') as DBusString).value, 'Playing');
        await call('PlayPause');
        expect(h.player.playing, isFalse);
        expect((await get('PlaybackStatus') as DBusString).value, 'Paused');
        await call('Play');
        expect(h.player.playing, isTrue);
        await call('Next');
        expect(h.player.current!.title, 'Song 2');
        await call('Previous');
        expect(h.player.current!.title, 'Song 1');
        await call('Pause');
        expect(h.player.playing, isFalse);
        await call('Stop');
        expect(h.player.playing, isFalse);
      },
    );

    test(
      'Metadata carries title, artist, album, length and a valid track id',
      () async {
        await h.player.playList(tracks, 1);
        final md = (await get('Metadata') as DBusDict).children.map(
          (k, v) => MapEntry((k as DBusString).value, (v as DBusVariant).value),
        );
        expect((md['xesam:title'] as DBusString).value, 'Song 2');
        expect(
          (md['xesam:artist'] as DBusArray).children.map(
            (e) => (e as DBusString).value,
          ),
          ['Band'],
        );
        expect((md['xesam:album'] as DBusString).value, 'LP');
        expect((md['mpris:length'] as DBusInt64).value, 100 * 1000000);
        expect(md['mpris:trackid'], isA<DBusObjectPath>());
        expect((md['xesam:url'] as DBusString).value, startsWith('file:///'));
      },
    );

    test(
      'Seek and SetPosition move the playhead; Position is in microseconds',
      () async {
        await h.player.playList(tracks, 0);
        h.backends[0].emitPosition(const Duration(seconds: 10));
        expect((await get('Position') as DBusInt64).value, 10 * 1000000);
        await call('Seek', [DBusInt64(5 * 1000000)]);
        expect(h.backends[0].at, const Duration(seconds: 15));
        await call('Seek', [DBusInt64(-100 * 1000000)]);
        expect(h.backends[0].at, Duration.zero, reason: 'clamped at start');
        final md = (await get('Metadata') as DBusDict).children.map(
          (k, v) => MapEntry((k as DBusString).value, (v as DBusVariant).value),
        );
        await call('SetPosition', [
          md['mpris:trackid']!,
          DBusInt64(42 * 1000000),
        ]);
        expect(h.backends[0].at, const Duration(seconds: 42));
        await call('SetPosition', [
          DBusObjectPath('/wrong/track'),
          DBusInt64(7 * 1000000),
        ]);
        expect(
          h.backends[0].at,
          const Duration(seconds: 42),
          reason: 'stale track id ignored',
        );
      },
    );

    test('writable properties: Volume, Shuffle, LoopStatus, Rate', () async {
      await h.player.playList(tracks, 0);
      await remote.setProperty(player, 'Volume', DBusDouble(0.4));
      expect(h.player.volume, closeTo(0.4, 1e-9));
      expect((await get('Volume') as DBusDouble).value, closeTo(0.4, 1e-9));
      await remote.setProperty(player, 'Shuffle', DBusBoolean(true));
      expect(h.player.q.shuffle, isTrue);
      await remote.setProperty(player, 'LoopStatus', DBusString('Track'));
      expect(h.player.q.repeat, RepeatSetting.one);
      expect((await get('LoopStatus') as DBusString).value, 'Track');
      await remote.setProperty(player, 'LoopStatus', DBusString('None'));
      expect(h.player.q.repeat, RepeatSetting.off);
      await remote.setProperty(player, 'Rate', DBusDouble(1.5));
      expect(h.player.speed, 1.5);
      expect(
        () =>
            remote.setProperty(player, 'PlaybackStatus', DBusString('Playing')),
        throwsA(isA<DBusPropertyReadOnlyException>()),
      );
    });

    test(
      'emits PropertiesChanged on track/state change and Seeked on seek',
      () async {
        final changes = <Map<String, DBusValue>>[];
        final sub =
            DBusRemoteObjectSignalStream(
              object: remote,
              interface: 'org.freedesktop.DBus.Properties',
              name: 'PropertiesChanged',
              signature: DBusSignature('sa{sv}as'),
            ).listen((s) {
              changes.add(
                (s.values[1] as DBusDict).children.map(
                  (k, v) => MapEntry(
                    (k as DBusString).value,
                    (v as DBusVariant).value,
                  ),
                ),
              );
            });
        final seeks = <int>[];
        final sub2 = DBusRemoteObjectSignalStream(
          object: remote,
          interface: player,
          name: 'Seeked',
          signature: DBusSignature('x'),
        ).listen((s) => seeks.add((s.values[0] as DBusInt64).value));
        await Future<void>.delayed(
          const Duration(milliseconds: 150),
        ); // let match rules register
        await h.player.playList(tracks, 0);
        await h.player.pause();
        await h.player.seek(const Duration(seconds: 33));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(
          changes.any((c) => c.containsKey('Metadata')),
          isTrue,
          reason: 'metadata change announced',
        );
        expect(
          changes.any(
            (c) => (c['PlaybackStatus'] as DBusString?)?.value == 'Paused',
          ),
          isTrue,
        );
        expect(seeks, contains(33 * 1000000));
        await sub.cancel();
        await sub2.cancel();
      },
    );

    test(
      'introspection lists the Player interface (what playerctl / KDE read)',
      () async {
        final xml = (await remote.introspect()).interfaces;
        expect(
          xml.map((i) => i.name),
          containsAll(['org.mpris.MediaPlayer2', player]),
        );
        final pl = xml.firstWhere((i) => i.name == player);
        expect(
          pl.methods.map((m) => m.name),
          containsAll(['Next', 'Previous', 'PlayPause', 'Seek', 'SetPosition']),
        );
      },
    );
  });
}

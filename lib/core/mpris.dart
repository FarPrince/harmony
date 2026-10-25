import 'dart:async';
import 'dart:io' show pid;

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import 'library.dart';
import 'models.dart';
import 'player.dart';
import 'queue.dart';

const mprisPath = '/org/mpris/MediaPlayer2';
const _ifRoot = 'org.mpris.MediaPlayer2';
const _ifPlayer = 'org.mpris.MediaPlayer2.Player';

/// MPRIS 2 service: desktop media keys, KDE Plasma media widget, lock-screen controls, playerctl.
/// Implements both interfaces on one object, emits PropertiesChanged + Seeked.
class MprisObject extends DBusObject {
  MprisObject(this.player, this.lib, {this.onRaise, this.onQuit})
    : super(DBusObjectPath(mprisPath)) {
    player.addListener(_onPlayerChanged);
    _seekSub = player.seeked.listen(
      (d) => emitSignal(_ifPlayer, 'Seeked', [DBusInt64(d.inMicroseconds)]),
    );
    lib.addListener(_onPlayerChanged);
    _last = _playerProps();
  }

  final PlayerController player;
  final Library lib;
  final VoidCallback? onRaise, onQuit;
  late StreamSubscription<Duration> _seekSub;
  Map<String, DBusValue> _last = {};
  String? _artUrl;
  String? _artFor;

  void dispose() {
    player.removeListener(_onPlayerChanged);
    lib.removeListener(_onPlayerChanged);
    _seekSub.cancel();
  }

  // ── state mapping ──
  String get _status => player.current == null
      ? 'Stopped'
      : (player.playing ? 'Playing' : 'Paused');
  String get _loop => switch (player.q.repeat) {
    RepeatSetting.off => 'None',
    RepeatSetting.all => 'Playlist',
    RepeatSetting.one => 'Track',
  };

  DBusObjectPath _trackId(Track t) =>
      DBusObjectPath('/org/harmony/track/${t.path.hashCode.abs()}');

  Map<String, DBusValue> metadata() {
    final t = player.current;
    if (t == null)
      return {
        'mpris:trackid': DBusObjectPath(
          '/org/mpris/MediaPlayer2/TrackList/NoTrack',
        ),
      };
    return {
      'mpris:trackid': _trackId(t),
      'mpris:length': DBusInt64((t.duration * 1e6).round()),
      'xesam:title': DBusString(t.title),
      'xesam:artist': DBusArray.string([t.artist]),
      'xesam:album': DBusString(t.album),
      'xesam:albumArtist': DBusArray.string([t.albumArtist]),
      'xesam:genre': DBusArray.string([t.genre]),
      if (t.trackNo != null) 'xesam:trackNumber': DBusInt32(t.trackNo!),
      'xesam:url': DBusString(Uri.file(t.path).toString()),
      if (_artFor == t.path && _artUrl != null)
        'mpris:artUrl': DBusString(_artUrl!),
    };
  }

  Map<String, DBusValue> _playerProps() {
    final has = player.current != null;
    return {
      'PlaybackStatus': DBusString(_status),
      'LoopStatus': DBusString(_loop),
      'Rate': DBusDouble(player.speed),
      'Shuffle': DBusBoolean(player.q.shuffle),
      'Metadata': DBusDict.stringVariant(metadata()),
      'Volume': DBusDouble(player.muted ? 0 : player.volume),
      'Position': DBusInt64(player.position.value.inMicroseconds),
      'MinimumRate': DBusDouble(0.5),
      'MaximumRate': DBusDouble(2.0),
      'CanGoNext': DBusBoolean(has),
      'CanGoPrevious': DBusBoolean(has),
      'CanPlay': DBusBoolean(has),
      'CanPause': DBusBoolean(has),
      'CanSeek': DBusBoolean(has),
      'CanControl': DBusBoolean(true),
    };
  }

  static const _rootProps = <String, DBusValue>{};
  Map<String, DBusValue> _rootProperties() => {
    'CanQuit': DBusBoolean(true),
    'CanRaise': DBusBoolean(true),
    'HasTrackList': DBusBoolean(false),
    'Identity': DBusString('Harmony'),
    'DesktopEntry': DBusString('harmony'),
    'SupportedUriSchemes': DBusArray.string(['file']),
    'SupportedMimeTypes': DBusArray.string([
      'audio/mpeg',
      'audio/flac',
      'audio/ogg',
      'audio/mp4',
      'audio/x-wav',
    ]),
    ..._rootProps,
  };

  void _onPlayerChanged() {
    _resolveArt();
    final now = _playerProps();
    final changed = <String, DBusValue>{};
    for (final e in now.entries) {
      if (e.key == 'Position') continue; // per spec: no change notifications, clients poll / use Seeked
      if (_last[e.key] != e.value) changed[e.key] = e.value;
    }
    _last = now;
    if (changed.isNotEmpty && client != null) {
      emitPropertiesChanged(_ifPlayer, changedProperties: changed);
    }
  }

  Future<void> _resolveArt() async {
    final t = player.current;
    if (t == null || _artFor == t.path) return;
    _artFor = t.path;
    _artUrl = null;
    final f = await lib.coverFor(t);
    if (f != null && player.current?.path == t.path) {
      _artUrl = Uri.file(f.path).toString();
      _onPlayerChanged();
    }
  }

  // ── D-Bus surface ──
  @override
  List<DBusIntrospectInterface> introspect() => [
    DBusIntrospectInterface(
      _ifRoot,
      methods: [DBusIntrospectMethod('Raise'), DBusIntrospectMethod('Quit')],
      properties: [
        DBusIntrospectProperty(
          'CanQuit',
          DBusSignature('b'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'CanRaise',
          DBusSignature('b'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'HasTrackList',
          DBusSignature('b'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'Identity',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'DesktopEntry',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'SupportedUriSchemes',
          DBusSignature('as'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty(
          'SupportedMimeTypes',
          DBusSignature('as'),
          access: DBusPropertyAccess.read,
        ),
      ],
    ),
    DBusIntrospectInterface(
      _ifPlayer,
      methods: [
        for (final m in [
          'Next',
          'Previous',
          'Pause',
          'PlayPause',
          'Stop',
          'Play',
        ])
          DBusIntrospectMethod(m),
        DBusIntrospectMethod(
          'Seek',
          args: [
            DBusIntrospectArgument(
              DBusSignature('x'),
              DBusArgumentDirection.in_,
              name: 'Offset',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'SetPosition',
          args: [
            DBusIntrospectArgument(
              DBusSignature('o'),
              DBusArgumentDirection.in_,
              name: 'TrackId',
            ),
            DBusIntrospectArgument(
              DBusSignature('x'),
              DBusArgumentDirection.in_,
              name: 'Position',
            ),
          ],
        ),
        DBusIntrospectMethod(
          'OpenUri',
          args: [
            DBusIntrospectArgument(
              DBusSignature('s'),
              DBusArgumentDirection.in_,
              name: 'Uri',
            ),
          ],
        ),
      ],
      signals: [
        DBusIntrospectSignal(
          'Seeked',
          args: [
            DBusIntrospectArgument(
              DBusSignature('x'),
              DBusArgumentDirection.out,
              name: 'Position',
            ),
          ],
        ),
      ],
      properties: [
        DBusIntrospectProperty(
          'PlaybackStatus',
          DBusSignature('s'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty('LoopStatus', DBusSignature('s')),
        DBusIntrospectProperty('Rate', DBusSignature('d')),
        DBusIntrospectProperty('Shuffle', DBusSignature('b')),
        DBusIntrospectProperty(
          'Metadata',
          DBusSignature('a{sv}'),
          access: DBusPropertyAccess.read,
        ),
        DBusIntrospectProperty('Volume', DBusSignature('d')),
        DBusIntrospectProperty(
          'Position',
          DBusSignature('x'),
          access: DBusPropertyAccess.read,
        ),
        for (final n in ['MinimumRate', 'MaximumRate'])
          DBusIntrospectProperty(
            n,
            DBusSignature('d'),
            access: DBusPropertyAccess.read,
          ),
        for (final n in [
          'CanGoNext',
          'CanGoPrevious',
          'CanPlay',
          'CanPause',
          'CanSeek',
          'CanControl',
        ])
          DBusIntrospectProperty(
            n,
            DBusSignature('b'),
            access: DBusPropertyAccess.read,
          ),
      ],
    ),
  ];

  /// Transport calls reply immediately (the spec expects prompt replies); failures are logged, not thrown to the caller.
  void _run(Future<void> Function() f) =>
      f().catchError((Object e) => debugPrint('MPRIS action failed: $e'));

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface == _ifRoot) {
      switch (call.name) {
        case 'Raise':
          onRaise?.call();
          return DBusMethodSuccessResponse();
        case 'Quit':
          onQuit?.call();
          return DBusMethodSuccessResponse();
      }
    } else if (call.interface == _ifPlayer) {
      final p = player;
      switch (call.name) {
        case 'Next':
          _run(p.next);
        case 'Previous':
          _run(p.prev);
        case 'Pause':
          _run(p.pause);
        case 'PlayPause':
          _run(p.toggle);
        case 'Stop':
          _run(() async {
            await p.pause();
            await p.seek(Duration.zero);
          });
        case 'Play':
          if (p.current != null) _run(p.play);
        case 'Seek':
          final off = (call.values.first as DBusInt64).value;
          final target = p.position.value + Duration(microseconds: off);
          await p.seek(target < Duration.zero ? Duration.zero : target);
        case 'SetPosition':
          final id = (call.values[0] as DBusObjectPath);
          final pos = (call.values[1] as DBusInt64).value;
          final t = p.current;
          if (t != null && id == _trackId(t) && pos >= 0)
            await p.seek(Duration(microseconds: pos));
        case 'OpenUri':
          break;
        default:
          return DBusMethodErrorResponse.unknownMethod();
      }
      return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final map = interface == _ifRoot
        ? _rootProperties()
        : interface == _ifPlayer
        ? _playerProps()
        : null;
    if (map == null) return DBusMethodErrorResponse.unknownInterface();
    final v = map[name];
    return v == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(v);
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface == _ifRoot)
      return DBusGetAllPropertiesResponse(_rootProperties());
    if (interface == _ifPlayer)
      return DBusGetAllPropertiesResponse(_playerProps());
    return DBusMethodErrorResponse.unknownInterface();
  }

  @override
  Future<DBusMethodResponse> setProperty(
    String interface,
    String name,
    DBusValue value,
  ) async {
    if (interface != _ifPlayer)
      return DBusMethodErrorResponse.propertyReadOnly();
    final v = value is DBusVariant ? value.value : value;
    switch (name) {
      case 'LoopStatus':
        final want = switch ((v as DBusString).value) {
          'Track' => RepeatSetting.one,
          'Playlist' => RepeatSetting.all,
          _ => RepeatSetting.off,
        };
        while (player.q.repeat != want) {
          player.cycleRepeat();
        }
      case 'Shuffle':
        player.setShuffle((v as DBusBoolean).value);
      case 'Rate':
        player.setSpeed((v as DBusDouble).value);
      case 'Volume':
        player.setVolume((v as DBusDouble).value);
      default:
        return DBusMethodErrorResponse.propertyReadOnly();
    }
    return DBusMethodSuccessResponse();
  }
}

class MprisService {
  MprisService(
    this.player,
    this.lib, {
    this.onRaise,
    this.onQuit,
    DBusClient? client,
  }) : _client = client ?? DBusClient.session();
  final PlayerController player;
  final Library lib;
  final VoidCallback? onRaise, onQuit;
  final DBusClient _client;
  MprisObject? _obj;

  /// Registers `org.mpris.MediaPlayer2.harmony`, or `….harmony.instance<pid>` when another Harmony holds that name
  /// (as MPRIS allows), so a second window has media controls too. Returns false if no session bus is available.
  Future<bool> start() async {
    try {
      _obj = MprisObject(player, lib, onRaise: onRaise, onQuit: onQuit);
      await _client.registerObject(_obj!);
      const name = 'org.mpris.MediaPlayer2.harmony';
      final reply = await _client.requestName(
        name,
        flags: {DBusRequestNameFlag.doNotQueue},
      );
      if (reply == DBusRequestNameReply.exists) {
        await _client.requestName(
          '$name.instance$pid',
          flags: {DBusRequestNameFlag.doNotQueue},
        );
      }
      return true;
    } catch (e) {
      debugPrint('MPRIS unavailable: $e');
      return false;
    }
  }

  Future<void> stop() async {
    _obj?.dispose();
    await _client.close();
  }
}

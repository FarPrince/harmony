import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Keeps the computer awake through the freedesktop Inhibit portal (`org.freedesktop.portal.Inhibit`: KDE Plasma,
/// GNOME and the others with xdg-desktop-portal). While music plays the system does not suspend; while the window is
/// focused the screen does not lock, dim or turn off either. A playing song in the background still lets the screen
/// lock. The portal drops an inhibition by itself when the app's bus connection closes, so a crash leaves nothing
/// behind. Without a portal nothing happens.
class PowerInhibitor {
  PowerInhibitor({DBusClient? client}) : _client = client;

  static const suspend = 4, idle = 8; // portal flags
  static const _iface = 'org.freedesktop.portal.Inhibit';

  final DBusClient? _client;
  DBusClient? _own;
  bool _playing = false, _focused = true, _dead = false;
  int _held = 0; // flags the current inhibition holds
  DBusObjectPath? _handle;
  Future<void> _busy = Future.value();

  bool get playing => _playing;

  /// The flags wanted for the current state.
  int get wanted => (_playing ? suspend : 0) | (_focused ? idle : 0);

  /// The flags the portal currently holds for us.
  int get held => _held;

  /// Calls are made one at a time, in order; the returned future completes once this change is applied.
  Future<void> update({bool? playing, bool? focused}) {
    _playing = playing ?? _playing;
    _focused = focused ?? _focused;
    return _busy = _busy.then((_) => _apply());
  }

  Future<void> _apply() async {
    final want = wanted;
    if (_dead || want == _held) return;
    final old = _handle;
    _handle = null;
    _held = 0;
    // the new one first, then the old one goes: no gap in between
    if (want != 0) {
      try {
        _own ??= _client ?? DBusClient.session();
        final r =
            await DBusRemoteObject(
              _own!,
              name: 'org.freedesktop.portal.Desktop',
              path: DBusObjectPath('/org/freedesktop/portal/desktop'),
            ).callMethod(_iface, 'Inhibit', [
              DBusString(''), // no window handle: the inhibition is the app's
              DBusUint32(want),
              DBusDict.stringVariant({
                'reason': DBusString(
                  want & suspend != 0 ? 'Playing music' : 'Harmony is in use',
                ),
              }),
            ], replySignature: DBusSignature('o'));
        _handle = r.values.first as DBusObjectPath;
        _held = want;
      } catch (e) {
        debugPrint('inhibit: portal unavailable ($e)');
        _dead = true; // asking again on every pause and focus change would only repeat the error
      }
    }
    if (old != null) await _close(old);
  }

  Future<void> _close(DBusObjectPath handle) async {
    try {
      await DBusRemoteObject(
        _own!,
        name: 'org.freedesktop.portal.Desktop',
        path: handle,
      ).callMethod('org.freedesktop.portal.Request', 'Close', []);
    } catch (e) {
      debugPrint('inhibit: release failed ($e)');
    }
  }

  /// Releases the inhibition and closes the bus connection if it is our own.
  Future<void> stop() async {
    _dead = true;
    await _busy;
    final h = _handle;
    _handle = null;
    _held = 0;
    if (h != null) await _close(h);
    if (_client == null) await _own?.close();
    _own = null;
  }
}

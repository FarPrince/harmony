import 'dart:async';
import 'dart:io';
import 'dart:ui' show Color;

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

/// Follows the desktop's accent colour. Primary source is the freedesktop settings portal
/// (`org.freedesktop.appearance` / `accent-color`: KDE Plasma 6, GNOME 47+) with live updates;
/// falls back to `AccentColor=r,g,b` in `~/.config/kdeglobals` (Plasma 6).
class DesktopAccent extends ChangeNotifier {
  DesktopAccent({DBusClient? client, String? kdeglobals})
    : _client = client,
      _kdeglobals =
          kdeglobals ?? '${Platform.environment['HOME']}/.config/kdeglobals';

  final DBusClient? _client;
  final String _kdeglobals;
  Color? color;
  bool portalWorks = false;
  DBusClient? _own;
  StreamSubscription<dynamic>? _sub;
  StreamSubscription<FileSystemEvent>? _fileSub;

  static const _ns = 'org.freedesktop.appearance';
  static const _key = 'accent-color';
  static const _iface = 'org.freedesktop.portal.Settings';

  /// Reads the colour once and starts listening for changes. Never throws; [color] stays null if nothing is available.
  Future<void> start() async {
    try {
      _own = _client ?? DBusClient.session();
      final remote = DBusRemoteObject(
        _own!,
        name: 'org.freedesktop.portal.Desktop',
        path: DBusObjectPath('/org/freedesktop/portal/desktop'),
      );
      final fromPortal = await _readPortal(remote)
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
      portalWorks = fromPortal != null;
      _set(fromPortal ?? _readFile());
      _sub =
          DBusRemoteObjectSignalStream(
            object: remote,
            interface: _iface,
            name: 'SettingChanged',
            signature: DBusSignature('ssv'),
          ).listen((s) {
            if ((s.values[0] as DBusString).value == _ns &&
                (s.values[1] as DBusString).value == _key) {
              _set(parsePortalValue(s.values[2]) ?? _readFile());
            }
          });
    } catch (e) {
      debugPrint('desktop accent: portal unavailable ($e)');
      _set(_readFile());
    }
    if (!portalWorks)
      _watchFile(); // no portal: follow edits to kdeglobals instead
  }

  Future<Color?> _readPortal(DBusRemoteObject remote) async {
    try {
      final r = await remote.callMethod(_iface, 'ReadOne', [
        DBusString(_ns),
        DBusString(_key),
      ], replySignature: DBusSignature('v'));
      return parsePortalValue(r.values.first);
    } catch (_) {
      try {
        final r = await remote.callMethod(_iface, 'Read', [
          DBusString(_ns),
          DBusString(_key),
        ], replySignature: DBusSignature('v'));
        return parsePortalValue(r.values.first);
      } catch (_) {
        return null;
      }
    }
  }

  Color? _readFile() {
    try {
      return parseKdeGlobals(File(_kdeglobals).readAsStringSync());
    } catch (_) {
      return null;
    }
  }

  void _watchFile() {
    try {
      final f = File(_kdeglobals);
      if (!f.parent.existsSync()) return;
      _fileSub = f.parent
          .watch()
          .where((e) => e.path == _kdeglobals)
          .listen((_) => _set(_readFile()));
    } catch (_) {
      /* optional */
    }
  }

  void _set(Color? c) {
    if (c == color) return;
    color = c;
    notifyListeners();
  }

  /// Portal value: variant(s) wrapping a struct of three doubles in 0..1. Out-of-range means "no accent set".
  static Color? parsePortalValue(DBusValue v) {
    var x = v;
    while (x is DBusVariant) {
      x = x.value;
    }
    if (x is! DBusStruct || x.children.length != 3) return null;
    final c = x.children
        .map((e) => e is DBusDouble ? e.value : double.nan)
        .toList();
    if (c.any((d) => d.isNaN || d < 0 || d > 1)) return null;
    int b(double d) => (d * 255).round().clamp(0, 255);
    return Color.fromARGB(255, b(c[0]), b(c[1]), b(c[2]));
  }

  /// `[General]` → `AccentColor=127,101,178`
  static Color? parseKdeGlobals(String text) {
    var inGeneral = false;
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('[')) {
        inGeneral = line == '[General]';
      } else if (inGeneral && line.startsWith('AccentColor=')) {
        final p = line
            .substring('AccentColor='.length)
            .split(',')
            .map((e) => int.tryParse(e.trim()))
            .toList();
        if (p.length == 3 && p.every((e) => e != null && e >= 0 && e <= 255))
          return Color.fromARGB(255, p[0]!, p[1]!, p[2]!);
      }
    }
    return null;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _fileSub?.cancel();
    if (_client == null) _own?.close();
    super.dispose();
  }
}

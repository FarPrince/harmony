import 'dart:convert';
import 'dart:io';

/// Tiny JSON-file persistence in the XDG data dir (stands in for the original's Drift databases).
class Store {
  late Directory dir;
  late Directory covers;

  Future<void> init() async {
    final env = Platform.environment;
    final share = env['XDG_DATA_HOME'] ?? '${env['HOME']}/.local/share';
    final custom = env['HARMONY_DATA'] ?? env['HARMONOID_DATA'];
    if (custom != null) return initAt(custom);
    // renamed from "harmonoid_clone": carry existing library/config over once
    final old = Directory('$share/harmonoid_clone'),
        now = Directory('$share/harmony');
    if (old.existsSync() && !now.existsSync()) {
      try {
        old.renameSync(now.path);
      } catch (_) {
        /* fall through: start fresh rather than fail */
      }
    }
    return initAt(now.path);
  }

  Future<void> initAt(String base) async {
    dir = Directory(base)..createSync(recursive: true);
    covers = Directory('$base/covers')..createSync(recursive: true);
  }

  Future<dynamic> read(String name) async {
    final f = File('${dir.path}/$name.json');
    if (!f.existsSync()) return null;
    try {
      // straight from the bytes: quicker than decoding the text first (a large library is read at every start)
      return const Utf8Decoder()
          .fuse(const JsonDecoder())
          .convert(await f.readAsBytes());
    } catch (_) {
      return null; // corrupt file → start fresh rather than crash
    }
  }

  final _writing = <String, Future<void>>{};

  /// Writes of one file happen one after the other, in the order they were asked for: two at once shared the .tmp file,
  /// so the later one could fail and the older data stay.
  Future<void> write(String name, Object data) {
    final text = jsonEncode(data);
    final prev = _writing[name] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      final tmp = File('${dir.path}/$name.json.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename('${dir.path}/$name.json');
    });
    _writing[name] = next;
    return next.whenComplete(() {
      if (identical(_writing[name], next)) _writing.remove(name);
    });
  }
}

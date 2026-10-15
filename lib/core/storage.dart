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
      return jsonDecode(await f.readAsString());
    } catch (_) {
      return null; // corrupt file → start fresh rather than crash
    }
  }

  Future<void> write(String name, Object data) async {
    final tmp = File('${dir.path}/$name.json.tmp');
    await tmp.writeAsString(jsonEncode(data));
    await tmp.rename('${dir.path}/$name.json');
  }
}

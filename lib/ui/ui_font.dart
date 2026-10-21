import 'dart:io';

import '../core/library.dart';

/// Material's Linux text asks for Roboto, then a list of fallbacks, and the engine looks up every one of them for every
/// weight. Each lookup makes fontconfig sort every font on the system, installed family or not: with ~800 fonts that was
/// ~250 ms of the first frame. So the family the engine settles on (the first of them installed) is found once, after
/// startup, and from the next start on it is asked for alone. A character it lacks still gets the system's fallback.
///
/// Null until known (and in tests): the theme then asks for Roboto and its fallbacks as before.
String? uiFontFamily;

/// With [uiFontFamily] known: no fallback list to look up.
List<String>? get uiFontFallback => uiFontFamily == null ? null : const [];

/// Flutter's own order (Typography's Linux text theme): Roboto, then its fallbacks.
const _materialLinuxFamilies = [
  'Roboto',
  'Ubuntu',
  'Adwaita Sans',
  'Cantarell',
  'DejaVu Sans',
  'Liberation Sans',
  'Arial',
];

const _cfgKey = 'uiFontFamily';

/// Before the first frame: the family found last time.
void loadUiFontFamily(Library lib) {
  final f = lib.cfgGet<String?>(_cfgKey, null);
  uiFontFamily = (f == null || f.isEmpty) ? null : f;
}

/// After the first frame: asks fontconfig (another process) which family is installed, for the next start.
Future<void> refreshUiFontFamily(Library lib) async {
  if (!Platform.isLinux) return;
  try {
    final r = await Process.run('fc-list', [':', 'family']);
    if (r.exitCode != 0) return;
    // one line per font; a font with several names lists them comma-separated
    final installed = {
      for (final line in (r.stdout as String).split('\n'))
        for (final name in line.split(',')) name.trim().toLowerCase(),
    };
    final found = _materialLinuxFamilies
        .where((f) => installed.contains(f.toLowerCase()))
        .firstOrNull;
    if (found != lib.cfgGet<String?>(_cfgKey, null)) {
      lib.cfgSet(_cfgKey, found, notify: false);
    }
  } catch (_) {
    // no fontconfig tools: keep asking for Roboto and its fallbacks
  }
}

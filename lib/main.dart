import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import 'core/artist_images.dart';
import 'core/desktop_accent.dart';
import 'core/lastfm.dart';
import 'core/library.dart';
import 'core/mpris.dart';
import 'core/player.dart';
import 'core/storage.dart';
import 'ui/app_state.dart';
import 'ui/expressive.dart';
import 'ui/shell.dart';
import 'ui/warmup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  warmUpFonts(); // before the first frame: a font weight's first use would otherwise stall an animation
  MediaKit.ensureInitialized();
  final store = Store();
  await store.init();
  final lib = Library(store);
  await lib.load();
  final player = PlayerController(lib);
  app = AppState(store, lib, player);

  await player.restore(
    lib.cfg['queue'] is Map
        ? Map<String, dynamic>.from(lib.cfg['queue'])
        : null,
  );

  // keep dynamic colour in sync with the playing track, and persist queue/playback prefs
  String? lastPath;
  var queueSaved = DateTime.now();
  void saveQueue() {
    queueSaved = DateTime.now();
    lib.cfgSet('queue', player.snapshot(), notify: false);
  }

  player.addListener(() {
    final cur = player.current?.path;
    if (cur != lastPath) {
      lastPath = cur;
      app.updateDynamicScheme();
    }
    saveQueue();
  });
  // The position changes without notifying the player: save it every 10 s while it moves, and when the app closes.
  player.position.addListener(() {
    if (DateTime.now().difference(queueSaved) >= const Duration(seconds: 10)) {
      saveQueue();
    }
  });
  app.updateDynamicScheme();

  app.artistImages = ArtistImages(lib);
  final lastfm = LastFm(lib);
  app.lastfm = lastfm;
  player.onTrackStart = lastfm.nowPlaying;
  player.onScrobblePoint = lastfm.scrobble;
  lastfm.flush(); // retry anything queued while offline
  lastfm.loadCachedHistory().then((_) => lastfm.refreshHistoryIfStale());
  MprisService(player, lib).start(); // media keys / KDE media controls; silently skipped without a session bus

  app.desktopAccent = DesktopAccent();
  await app.desktopAccent.start().timeout(
    const Duration(seconds: 3),
    onTimeout: () {},
  ); // avoid a flash of the wrong accent

  app.attachPlaybackListeners();
  // Closing the window asks first: finish the waiting saves (settings, sort order, queue, library), then quit.
  AppLifecycleListener(
    onExitRequested: () async {
      saveQueue();
      await lib.flush();
      return AppExitResponse.exit;
    },
  );
  runApp(const HarmonyApp());
  // "Refresh on app launch" (Settings → Library): pick up new and deleted files
  if (lib.folders.isNotEmpty && lib.cfgGet<bool>('refreshOnStart', true))
    lib.refresh();
}

class HarmonyApp extends StatelessWidget {
  const HarmonyApp({super.key});

  // Building a theme runs the color algorithm; the app rebuilds on every navigation, so reuse the last result.
  static final _themes = <Brightness, (Color, ColorScheme?, ThemeData)>{};

  ThemeData _theme(Brightness b) {
    final dyn = b == Brightness.dark ? app.dynamicDark : app.dynamicLight;
    final seed = app.accent;
    final hit = _themes[b];
    if (hit != null && hit.$1 == seed && identical(hit.$2, dyn)) return hit.$3;
    final theme = expressiveTheme(dyn ?? expressiveScheme(seed, b));
    _themes[b] = (seed, dyn, theme);
    return theme;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.lib, app.desktopAccent]),
      builder: (context, _) => MaterialApp(
        title: 'Harmony',
        debugShowCheckedModeBanner: false,
        scaffoldMessengerKey: app.messenger,
        themeMode: app.themeMode,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        // Ctrl+←/→ is page history (handled in the shell): keep the default scroll shortcuts from also reacting to it.
        shortcuts: {
          ...WidgetsApp.defaultShortcuts,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
              const DoNothingAndStopPropagationIntent(),
          const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
              const DoNothingAndStopPropagationIntent(),
        },
        home: const Shell(),
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/artist_images.dart';
import '../core/charts.dart';
import '../core/cover_scheme.dart';
import '../core/desktop_accent.dart';
import '../core/file_chooser.dart';
import '../core/lastfm.dart';
import '../core/library.dart';
import '../core/models.dart';
import '../core/player.dart';
import '../core/storage.dart';
import 'selection.dart';
import 'warmup.dart';
import 'widgets.dart' show playerBarExtent;

enum Kind {
  tracks,
  albums,
  artists,
  genres,
  added,
  recent,
  most,
  charts,
  album,
  artist,
  genre,
  search,
  settings,
}

/// Library tabs that can be shown or hidden in the sidebar (Settings → Configure visible tabs).
const tabKinds = [
  Kind.tracks,
  Kind.albums,
  Kind.artists,
  Kind.genres,
  Kind.added,
  Kind.recent,
  Kind.most,
  Kind.charts,
];

/// The tabs there were before the saved choice also recorded which tabs it knew about (cfg 'tabs.known').
const _tabsBeforeKnownList = {
  'tracks',
  'albums',
  'artists',
  'genres',
  'added',
  'recent',
  'most',
};

enum LyricsAlign { start, center, end }

enum NpBackground { frosty, gradient, images }

class Dest {
  const Dest(this.kind, [this.arg]);
  final Kind kind;
  final String? arg;
  bool get isDetail =>
      const {Kind.album, Kind.artist, Kind.genre, Kind.search}.contains(kind);
  @override
  bool operator ==(Object other) =>
      other is Dest && other.kind == kind && other.arg == arg;
  @override
  int get hashCode => Object.hash(kind, arg);
}

const accents = [
  Color(0xFFE8A838),
  Color(0xFFEF6F6C),
  Color(0xFFE05FA0),
  Color(0xFF9B7BE8),
  Color(0xFF5B8DEF),
  Color(0xFF34B3C9),
  Color(0xFF3FB27F),
  Color(0xFFA6C43A),
];

/// App-wide services + navigation + theme state (a small service locator keeps widgets simple).
class AppState extends ChangeNotifier {
  AppState(this.store, this.lib, this.player) {
    player.addListener(() {
      final path = player.current?.path;
      if (path != currentPath.value) currentPath.value = path;
    });
  }

  /// Path of the playing track. Unlike [player] it only fires when the track changes (not for volume, shuffle, …), so
  /// the rows of a long list can mark the current track without rebuilding on every player event.
  late final currentPath = ValueNotifier<String?>(player.current?.path);
  final Store store;
  final Library lib;
  final PlayerController player;
  late LastFm lastfm;

  /// What is picked on the current page for playing or queueing all at once; a new page clears it.
  final selection = Selection();

  /// The Charts page's state; made on first use, so it follows whichever [lastfm] is set by then.
  late final ChartsController charts = ChartsController(lastfm, lib);
  late ArtistImages artistImages;
  DesktopAccent desktopAccent = DesktopAccent();
  FileChooser chooser =
      FileChooser(); // native file/folder dialogs (tests swap in a stub)

  final List<Dest> stack = [const Dest(Kind.tracks)];
  Dest get dest => stack.last;
  bool nowPlayingOpen = false;
  String npTab = 'lyrics';
  ColorScheme? dynamicLight, dynamicDark;

  /// The color the cover-derived schemes grow from (null: the accent is used).
  Color? dynamicSeed;
  String? _schemeFor;
  final messenger = GlobalKey<ScaffoldMessengerState>();

  // theme prefs live in Library.cfg so they persist
  ThemeMode get themeMode => switch (lib.cfgGet<String>('theme', 'system')) {
    'dark' => ThemeMode.dark,
    'light' => ThemeMode.light,
    _ => ThemeMode.system,
  };

  /// 'desktop' (default) follows the desktop accent color; 'custom' uses the swatch chosen in Settings.
  bool get followDesktopAccent =>
      lib.cfgGet<String>('accentMode', 'desktop') == 'desktop';
  Color get customAccent =>
      Color(lib.cfgGet<int>('accent', accents.first.toARGB32()));
  Color get accent => followDesktopAccent
      ? (desktopAccent.color ?? customAccent)
      : customAccent;
  bool get dynamicColor => lib.cfgGet<bool>('dynamicColor', true);

  // ── sidebar ──
  bool get sidebarCollapsed => lib.cfgGet<bool>('sidebarCollapsed', false);
  void toggleSidebar() => lib.cfgSet('sidebarCollapsed', !sidebarCollapsed);

  // ── visible tabs ──
  List<Kind> get visibleTabs {
    final saved = lib.cfg['tabs'];
    if (saved is! List) return tabKinds;
    final on = {for (final n in saved) n.toString()};
    // A tab that did not exist when the choice was saved is shown: the choice never said no to it.
    final known = lib.cfg['tabs.known'];
    final knew = known is List
        ? {for (final n in known) n.toString()}
        : _tabsBeforeKnownList;
    for (final k in tabKinds) {
      if (!knew.contains(k.name)) on.add(k.name);
    }
    final v = [
      for (final k in tabKinds)
        if (on.contains(k.name)) k,
    ];
    return v.isEmpty ? tabKinds : v;
  }

  bool tabVisible(Kind k) => visibleTabs.contains(k);

  /// At least one tab always stays visible. If the current page's tab is hidden, go to the first visible one.
  void setTabVisible(Kind k, bool on) {
    final now = visibleTabs.toSet();
    if (on) {
      now.add(k);
    } else if (now.length > 1) {
      now.remove(k);
    }
    lib.cfgSet('tabs.known', [for (final t in tabKinds) t.name], notify: false);
    lib.cfgSet('tabs', [
      for (final t in tabKinds)
        if (now.contains(t)) t.name,
    ]);
    if (!now.contains(dest.kind) && tabKinds.contains(dest.kind))
      go(visibleTabs.first);
  }

  // ── sorting for albums / artists / genres pages ──  stored as "key:asc" / "key:desc"
  (String, bool) sortFor(String page, String defaultKey) {
    final raw = lib.cfgGet<String>('sort.$page', '$defaultKey:asc').split(':');
    return (raw.first, raw.length < 2 || raw[1] != 'desc');
  }

  void setSort(String page, String key, bool asc) =>
      lib.cfgSet('sort.$page', '$key:${asc ? 'asc' : 'desc'}');

  // ── Now playing / lyrics settings ──
  double get lyricsSmall => lib.cfgGet<num>('np.lyricsSmall', 28).toDouble();
  double get lyricsBig => lib.cfgGet<num>('np.lyricsBig', 64).toDouble();
  void setLyricsSize(double small, double big) {
    lib.cfgSet('np.lyricsSmall', small.round(), notify: false);
    lib.cfgSet('np.lyricsBig', big.round());
  }

  LyricsAlign get lyricsAlign => LyricsAlign.values.firstWhere(
    (a) => a.name == lib.cfgGet<String>('np.align', 'start'),
    orElse: () => LyricsAlign.start,
  );
  void setLyricsAlign(LyricsAlign a) => lib.cfgSet('np.align', a.name);
  String? get lyricsFont => lib.cfg['np.font'] as String?;
  void setLyricsFont(String? f) => lib.cfgSet('np.font', f);
  bool get npPalette => lib.cfgGet<bool>('np.palette', true);
  bool get npAutoOpen => lib.cfgGet<bool>('np.autoOpen', false);
  bool get npAudioFormat => lib.cfgGet<bool>('np.audioFormat', true);
  NpBackground get npBackground => NpBackground.values.firstWhere(
    (b) => b.name == lib.cfgGet<String>('np.background', 'frosty'),
    orElse: () => NpBackground.frosty,
  );
  List<String> get npImages =>
      List<String>.from(lib.cfgGet<List>('np.images', const []));
  void setNpImages(List<String> l) => lib.cfgSet('np.images', l);

  StreamSubscription<void>? _userStartedSub;

  /// Called once at startup: opens Now playing when playback is started by the user (if enabled in the lyrics settings).
  void attachPlaybackListeners() {
    _userStartedSub?.cancel();
    _userStartedSub = player.userStarted.listen((_) {
      if (npAutoOpen) {
        // wait a frame so the new track is current
        Future<void>.delayed(
          const Duration(milliseconds: 50),
          () => openNowPlaying(),
        );
      }
    });
  }

  // ── page history (Ctrl+←/→) ──
  final List<List<Dest>> _hist = [
    [const Dest(Kind.tracks)],
  ];
  int _hi = 0;
  bool get canGoBack => _hi > 0;
  bool get canGoForward => _hi < _hist.length - 1;

  void _record({bool replace = false}) {
    final snap = List<Dest>.of(stack);
    if (replace) {
      _hist[_hi] = snap;
    } else {
      _hist.removeRange(_hi + 1, _hist.length);
      _hist.add(snap);
      _hi = _hist.length - 1;
    }
  }

  void _restore() {
    stack
      ..clear()
      ..addAll(_hist[_hi]);
    nowPlayingOpen = false;
    notifyListeners();
  }

  void historyBack() {
    if (!canGoBack) return;
    _hi--;
    _restore();
  }

  void historyForward() {
    if (!canGoForward) return;
    _hi++;
    _restore();
  }

  void go(Kind k, [String? arg]) {
    final d = Dest(k, arg);
    if (d.isDetail) {
      if (stack.last != d) stack.add(d);
    } else {
      stack
        ..clear()
        ..add(d);
    }
    if (!(_hist[_hi].length == stack.length && _hist[_hi].last == stack.last)) {
      _record();
    }
    nowPlayingOpen = false;
    if (k == Kind.charts && lastfm.connected) unawaited(charts.load());
    if ((k == Kind.recent || k == Kind.most) && lastfm.historyActive) {
      unawaited(
        k == Kind.recent
            ? lastfm.refreshHistoryIfStale(
                maxAge: const Duration(seconds: 30),
                recentOnly: true,
              )
            : lastfm.refreshHistoryIfStale(),
      ); // keep the Last.fm lists fresh when you open them
    }
    notifyListeners();
  }

  /// Live search: replaces the top search page while typing instead of stacking one per keystroke.
  void search(String q) {
    final t = q.trim();
    var replace = false;
    if (t.isEmpty) {
      if (dest.kind == Kind.search) stack.removeLast();
    } else if (dest.kind == Kind.search) {
      stack[stack.length - 1] = Dest(Kind.search, t);
      replace = _hist[_hi].last.kind == Kind.search;
    } else {
      stack.add(Dest(Kind.search, t));
    }
    _record(replace: replace);
    nowPlayingOpen = false;
    notifyListeners();
  }

  void back() {
    if (nowPlayingOpen) {
      nowPlayingOpen = false;
    } else if (stack.length > 1) {
      stack.removeLast();
      _record();
    }
    notifyListeners();
  }

  void openNowPlaying([String? tab]) {
    if (player.current == null) return;
    warmUpFonts(); // any weight not resolved yet, before the opening animation rather than in it
    if (tab != null) npTab = tab;
    nowPlayingOpen = true;
    notifyListeners();
  }

  void setNpTab(String tab) {
    npTab = tab;
    notifyListeners();
  }

  void closeNowPlaying() {
    nowPlayingOpen = false;
    notifyListeners();
  }

  void toast(String msg) {
    final ctx = messenger.currentContext;
    final w = ctx == null ? 1280.0 : MediaQuery.sizeOf(ctx).width;
    messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          // bottom left, above the floating player bar instead of on top of it
          margin: EdgeInsets.only(
            left: 24,
            right: (w - 24 - 360).clamp(24.0, double.infinity),
            bottom: playerBarExtent(w) + 8,
          ),
        ),
      );
  }

  /// Derive a color scheme from the playing track's cover art.
  Future<void> updateDynamicScheme() async {
    final t = player.current;
    if (t == null || !dynamicColor) {
      dynamicLight = dynamicDark = dynamicSeed = null;
      _schemeFor = null;
      notifyListeners();
      return;
    }
    if (_schemeFor == t.albumKey) return;
    _schemeFor = t.albumKey;
    final File? f = await lib.coverFor(t);
    if (f == null) {
      dynamicLight = dynamicDark = dynamicSeed = null;
      notifyListeners();
      return;
    }
    try {
      final pal = await coverPalette(f);
      if (pal == null) {
        dynamicLight = dynamicDark = dynamicSeed = null;
        notifyListeners();
        return;
      }
      if (player.current?.albumKey == t.albumKey) {
        dynamicSeed = pal.seed;
        dynamicLight = pal.light;
        dynamicDark = pal.dark;
        notifyListeners();
      }
    } catch (_) {
      dynamicLight = dynamicDark = dynamicSeed = null;
    }
  }

  List<Track> get currentList => const [];
}

late AppState app;

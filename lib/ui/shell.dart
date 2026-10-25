import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/cupertino.dart' show CupertinoTheme, CupertinoThemeData;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/queue.dart';
import 'app_state.dart';
import 'audio_info.dart';
import 'charts_view.dart';
import 'expressive.dart';
import 'flight.dart';
import 'now_playing.dart';
import 'panels.dart';
import 'selection_bar.dart';
import 'settings.dart';
import 'views.dart';
import 'widgets.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with TickerProviderStateMixin {
  final _space = GlobalKey();
  late final flight = AnimationController(
    vsync: this,
    duration: Motion.spatial.duration,
  );

  /// 0 = library, 1 = Now playing. Everything that cross-fades between the two hangs off this one controller, so a frame
  /// of the transition only repaints; it never rebuilds the page.
  late final AnimationController _np = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final CurvedAnimation _npE = CurvedAnimation(
    parent: _np,
    curve: Curves.easeInOutCubicEmphasized,
  );

  /// The sidebar slides away during the first part of the transition.
  late final CurvedAnimation _sideE = CurvedAnimation(
    parent: _np,
    curve: const Interval(0, .7, curve: Curves.easeInOutCubic),
  );
  FlightRects? _from, _to;
  bool _opening = false, _wasNp = false;
  Track? _lastTrack; // keeps Now playing's background while it fades out
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    // Global handler: works regardless of which widget holds focus (a Focus widget loses events once a text field unfocuses).
    HardwareKeyboard.instance.addHandler(_onKey);
    app.addListener(_appChanged);
    app.player.addListener(_appChanged);
  }

  void _appChanged() {
    final np = app.nowPlayingOpen && app.player.current != null;
    if (np == _wasNp) return;
    _wasNp = np;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _np.value = np ? 1 : 0;
    } else {
      np ? _np.forward() : _np.reverse();
    }
    _startFlight(np);
  }

  /// Cover, title and artist glide between the play bar and Now playing.
  void _startFlight(bool opening) {
    final box = _space.currentContext?.findRenderObject();
    if (box is! RenderBox ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false))
      return;
    final from = opening
        ? measureFlight(box, 'barCover', 'barTitle', 'barSub')
        : measureFlight(box, 'npCover', 'npTitle', 'npMeta');
    if (from == null) return;
    // The real pieces hide in the frame the flying ones first show, not a frame before (that frame had neither).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final b = _space.currentContext?.findRenderObject();
      final to = !mounted || b is! RenderBox
          ? null
          : (opening
                ? measureFlight(b, 'npCover', 'npTitle', 'npMeta')
                : measureFlight(b, 'barCover', 'barTitle', 'barSub'));
      if (to == null) return;
      flightActive.value = true;
      setState(() {
        _from = from;
        _to = to;
        _opening = opening;
      });
      flight.forward(from: 0).whenComplete(() {
        flightActive.value = false;
        if (mounted) setState(() => _from = null);
      });
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    app.removeListener(_appChanged);
    app.player.removeListener(_appChanged);
    flight.dispose();
    _npE.dispose();
    _sideE.dispose();
    _np.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    if (e is KeyUpEvent) return false;
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true))
      return false; // a dialog is open
    // Typing must never trigger shortcuts: ignore everything while a text field has focus
    // (except Escape, which leaves the field / goes back).
    final focused = FocusManager.instance.primaryFocus?.context;
    final typing =
        focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null);
    final ctrlF =
        e.logicalKey == LogicalKeyboardKey.keyF &&
        HardwareKeyboard.instance.isControlPressed;
    if (typing && e.logicalKey != LogicalKeyboardKey.escape && !ctrlF) {
      return false;
    }
    final p = app.player;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      p.toggle();
    } else if (HardwareKeyboard.instance.isControlPressed &&
        (k == LogicalKeyboardKey.arrowRight ||
            k == LogicalKeyboardKey.arrowLeft)) {
      k == LogicalKeyboardKey.arrowRight
          ? app.historyForward()
          : app.historyBack();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      HardwareKeyboard.instance.isShiftPressed
          ? p.next()
          : p.seek(p.position.value + const Duration(seconds: 5));
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      HardwareKeyboard.instance.isShiftPressed
          ? p.prev()
          : p.seek(p.position.value - const Duration(seconds: 5));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      p.setVolume(p.volume + .05);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      p.setVolume(p.volume - .05);
    } else if (k == LogicalKeyboardKey.keyM) {
      p.toggleMute();
    } else if (k == LogicalKeyboardKey.keyS) {
      p.setShuffle(!p.q.shuffle);
    } else if (k == LogicalKeyboardKey.keyR) {
      p.cycleRepeat();
    } else if (k == LogicalKeyboardKey.keyL) {
      // opens Now playing on the lyrics (or switches to them); pressing it again does nothing
      app.openNowPlaying('lyrics');
    } else if (k == LogicalKeyboardKey.keyQ) {
      app.openNowPlaying('queue');
    } else if (k == LogicalKeyboardKey.keyB) {
      app.toggleSidebar();
    } else if (k == LogicalKeyboardKey.slash ||
        (k == LogicalKeyboardKey.keyF &&
            HardwareKeyboard.instance.isControlPressed)) {
      app.closeNowPlaying();
      _searchFocus.requestFocus();
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    } else if (k == LogicalKeyboardKey.escape) {
      // the first Escape drops a selection, the next goes back
      app.selection.active && !app.nowPlayingOpen
          ? app.selection.clear()
          : app.back();
    } else {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.lib, app.player, langNotifier]),
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width > 900;
        final track = app.player.current;
        if (track != null) _lastTrack = track;
        final bgTrack = track ?? _lastTrack;
        final np = app.nowPlayingOpen && track != null;
        final base = Theme.of(context);
        final npT = npTheme(base);

        // The pieces below are built once per rebuild of the shell; the animations only move, fade or tint them.
        // While Now playing covers it, the library page keeps the theme it had: a track change re-themes the whole app, and
        // rebuilding a page nobody can see for every frame of that animation was most of its cost.
        final page = _FrozenTheme(
          frozen: np,
          child: Column(
            children: [
              _topBar(context),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: _Content(paused: np)),
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Center(child: SelectionBar()),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        final sidebar = Sidebar(extended: wide && !app.sidebarCollapsed);
        // Now playing spans the whole area above the play bar (also where the sidebar was), so its layout does not move
        // while the sidebar slides away — the cover/title/artist flight lands exactly where they end up.
        final nowPlaying = Theme(data: npT, child: const NowPlaying());

        final body = Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    children: [
                      AnimatedBuilder(
                        animation: _sideE,
                        builder: (c, child) => _sideE.value >= 1
                            ? const SizedBox.shrink()
                            : ClipRect(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: 1 - _sideE.value,
                                  child: child,
                                ),
                              ),
                        child: sidebar,
                      ),
                      Expanded(
                        // kept (not rebuilt away) so the page keeps its scroll position under Now playing
                        child: AnimatedBuilder(
                          animation: _npE,
                          builder: (c, child) => Offstage(
                            offstage: _npE.value >= 1,
                            child: FadeTransition(
                              opacity: ReverseAnimation(_npE),
                              child: IgnorePointer(ignoring: np, child: child),
                            ),
                          ),
                          child: page,
                        ),
                      ),
                    ],
                  ),
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _npE,
                      builder: (c, child) =>
                          track == null || (!np && _np.isDismissed)
                          ? const SizedBox.shrink()
                          : FadeTransition(
                              opacity: _npE,
                              child: IgnorePointer(ignoring: !np, child: child),
                            ),
                      child: nowPlaying,
                    ),
                  ),
                ],
              ),
            ),
            // the bar belongs to both worlds: its colors blend from the library theme to the Now playing one
            AnimatedBuilder(
              animation: _npE,
              builder: (c, _) {
                final v = _npE.value;
                final theme = v <= 0
                    ? base
                    : v >= 1
                    ? npT
                    : expressiveTheme(
                        ColorScheme.lerp(base.colorScheme, npT.colorScheme, v),
                      );
                return Theme(
                  data: theme,
                  child: PlayerBar(integrated: np, blend: v),
                );
              },
            ),
          ],
        );

        return Scaffold(
          body: Stack(
            key: _space,
            children: [
              Positioned.fill(
                child: ColoredBox(color: base.colorScheme.surface),
              ),
              if (bgTrack != null)
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _npE,
                    builder: (c, child) => !np && _np.isDismissed
                        ? const SizedBox.shrink()
                        : FadeTransition(opacity: _npE, child: child),
                    child: Theme(
                      data: npT,
                      child: NowPlayingBackground(track: bgTrack),
                    ),
                  ),
                ),
              Positioned.fill(child: body),
              if (_from != null && _to != null && track != null)
                Positioned.fill(
                  child: FlightOverlay(
                    animation: flight,
                    from: _from!,
                    to: _to!,
                    track: track,
                    fromScheme: _opening ? base.colorScheme : npT.colorScheme,
                    toScheme: _opening ? npT.colorScheme : base.colorScheme,
                    fromTitleSize: _opening ? 14 : 22,
                    toTitleSize: _opening ? 22 : 14,
                    fromSubSize: _opening ? 12 : 14,
                    toSubSize: _opening ? 14 : 12,
                    fromRadius: _opening ? Shapes.lg : Shapes.xl,
                    toRadius: _opening ? Shapes.xl : Shapes.lg,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _topBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lib = app.lib;
    OutlineInputBorder border([Color? c]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(Shapes.full),
      borderSide: c == null ? BorderSide.none : BorderSide(color: c, width: 2),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          if (app.stack.length > 1)
            IconButton.filledTonal(
              tooltip: 'Back',
              onPressed: app.back,
              icon: const Icon(Icons.arrow_back),
            ),
          if (app.canGoForward)
            IconButton.filledTonal(
              key: const ValueKey('history-forward'),
              tooltip: 'Forward (Ctrl+→)',
              onPressed: app.historyForward,
              icon: const Icon(Icons.arrow_forward),
            ),
          if (app.stack.length > 1 || app.canGoForward)
            const SizedBox(width: 8),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: app.search,
                decoration: InputDecoration(
                  hintText: tr('search.hint'),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _search.clear();
                            app.search('');
                            setState(() {});
                          },
                        ),
                  filled: true,
                  fillColor: cs.surfaceContainerHigh,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  border: border(),
                  enabledBorder: border(),
                  focusedBorder: border(cs.primary),
                ),
              ),
            ),
          ),
          if (lib.scanning) ...[
            const SizedBox(width: 16),
            const LoadingShape(size: 30),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                lib.scanTotal == 0
                    ? tr('settings.scanning', {'done': 0, 'total': 0})
                    : '${lib.scanDone} / ${lib.scanTotal}',
                style: TextStyle(color: cs.onSurfaceVariant),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Passes the current theme down, or - while [frozen] - the one it had when it froze, so the subtree does not rebuild
/// for theme changes it cannot show.
class _FrozenTheme extends StatefulWidget {
  const _FrozenTheme({required this.frozen, required this.child});
  final bool frozen;
  final Widget child;
  @override
  State<_FrozenTheme> createState() => _FrozenThemeState();
}

class _FrozenThemeState extends State<_FrozenTheme> {
  ThemeData? _held;
  CupertinoThemeData? _heldCupertino;

  @override
  Widget build(BuildContext context) {
    final live = Theme.of(context);
    if ((!widget.frozen || _held == null) && !identical(live, _held)) {
      _held = live;
      _heldCupertino = MaterialBasedCupertinoThemeData(materialTheme: live);
    }
    // A Theme hands on the Cupertino theme from above it, and Theme.of depends on that too: hold it as well, or every
    // re-theme behind Now playing (each track change) still rebuilds the whole page.
    return CupertinoTheme(
      data: _heldCupertino!,
      child: Theme(data: _held!, child: widget.child),
    );
  }
}

class _Content extends StatefulWidget {
  const _Content({required this.paused});

  /// Now playing covers the page: library changes (every track start counts a play) cannot be seen, so the page keeps what
  /// it shows and catches up when Now playing closes.
  final bool paused;
  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  late Dest _dest = app.dest;
  late final Listenable _data = Listenable.merge([app.lib, app.lastfm]);

  // `app` also fires for things that do not change the page (opening Now playing, a new tab order …): only a new
  // destination rebuilds it. Rebuilding every visible row of a long list for nothing is a frame's worth of work.
  void _onApp() {
    if (app.dest == _dest) return;
    app.selection.clear(); // a selection belongs to the page it was made on
    setState(() => _dest = app.dest);
  }

  @override
  void initState() {
    super.initState();
    app.addListener(_onApp);
  }

  @override
  void dispose() {
    app.removeListener(_onApp);
    super.dispose();
  }

  Widget? _held;
  Dest? _heldDest;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _data,
      builder: (c, _) {
        if (widget.paused && _held != null && _heldDest == _dest) {
          return _held!;
        }
        _heldDest = _dest;
        return _held = _page();
      },
    );
  }

  Widget _page() => AnimatedSwitcher(
    duration: const Duration(milliseconds: 260),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, anim) => FadeTransition(
      opacity: anim,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .025),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Motion.spatial)),
        child: child,
      ),
    ),
    layoutBuilder: (current, previous) =>
        Stack(fit: StackFit.expand, children: [...previous, ?current]),
    child: KeyedSubtree(
      key: ValueKey(_dest),
      child: switch (_dest.kind) {
        Kind.tracks => TracksView(), // views are not const: they must rebuild when lib changes
        Kind.albums => AlbumsView(),
        Kind.artists => ArtistsView(),
        Kind.genres => GenresView(),
        Kind.added => SimpleListView(
          tr('nav.added'),
          app.lib.recentlyAdded,
          Icons.new_releases_outlined,
          tr('empty.recent'),
        ),
        Kind.recent => historyPage(recent: true),
        Kind.most => historyPage(recent: false),
        Kind.charts => ChartsView(),
        Kind.album => AlbumView(_dest.arg!),
        Kind.artist => ArtistView(_dest.arg!),
        Kind.genre => GenreView(_dest.arg!),
        Kind.search => SearchView(_dest.arg!),
        Kind.settings => SettingsView(),
      },
    ),
  );
}

class Sidebar extends StatelessWidget {
  const Sidebar({super.key, required this.extended});

  /// Open (labels) or collapsed (icons only); the width animates between the two.
  final bool extended;
  static const openWidth = 236.0, closedWidth = 76.0;
  static const _pad = 12.0, _itemPad = 14.0, _icon = 24.0, _gap = 14.0;

  /// Width the label has when the rail is open (it is laid out at this width and only clipped, never reflowed).
  static const _labelWidth = openWidth - 2 * _pad - 2 * _itemPad - _icon - _gap;

  static const _meta = <Kind, (IconData, IconData, String)>{
    Kind.tracks: (Icons.music_note_outlined, Icons.music_note, 'nav.tracks'),
    Kind.albums: (Icons.album_outlined, Icons.album, 'nav.albums'),
    Kind.artists: (Icons.person_outline, Icons.person, 'nav.artists'),
    Kind.genres: (Icons.sell_outlined, Icons.sell, 'nav.genres'),
    Kind.added: (Icons.new_releases_outlined, Icons.new_releases, 'nav.added'),
    Kind.recent: (Icons.history, Icons.history, 'nav.recent'),
    Kind.most: (
      Icons.queue_music_outlined,
      Icons.queue_music,
      'nav.mostPlayed',
    ),
    Kind.charts: (Icons.bar_chart_outlined, Icons.bar_chart, 'nav.charts'),
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([app.lib, app.desktopAccent]),
      builder: (context, _) {
        Widget item(
          double w,
          IconData ic,
          IconData icOn,
          String label,
          Kind k, {
          int? badge,
          String? key,
        }) {
          final sel = app.dest.kind == k;
          final labelOpacity = ((w - closedWidth) / (openWidth - closedWidth))
              .clamp(0.0, 1.0);
          final fg = sel ? cs.onSecondaryContainer : cs.onSurfaceVariant;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: sel ? 1.0 : 0.0),
              duration: Motion.fastEffects.duration,
              curve: Motion.fastEffects,
              builder: (context, t, child) => Material(
                color: Color.lerp(Colors.transparent, cs.secondaryContainer, t),
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                animationDuration: Duration.zero,
                child: child,
              ),
              child: InkWell(
                key: key == null ? null : ValueKey(key),
                customBorder: const StadiumBorder(),
                onTap: () => app.go(k),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _itemPad,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Tooltip(
                        message: label,
                        child: Icon(sel ? icOn : ic, size: _icon, color: fg),
                      ),
                      // the label area is clipped to the width that is left, and fades with it
                      Expanded(
                        child: ClipRect(
                          child: OverflowBox(
                            fit: OverflowBoxFit.deferToChild,
                            alignment: Alignment.centerLeft,
                            minWidth: 0,
                            maxWidth: _labelWidth,
                            child: Opacity(
                              opacity: labelOpacity,
                              child: Padding(
                                padding: const EdgeInsets.only(left: _gap),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: fg,
                                          fontWeight: sel
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (badge != null && badge > 0)
                                      Text(
                                        '$badge',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        Widget column(double w) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // collapse toggle: built like a nav item (same padding and icon size) so it lines up exactly
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  message: tr(
                    app.sidebarCollapsed
                        ? 'settings.sidebar.expand'
                        : 'settings.sidebar.collapse',
                  ),
                  child: InkWell(
                    key: const ValueKey('sidebar-toggle'),
                    customBorder: const StadiumBorder(),
                    onTap: app.toggleSidebar,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _itemPad,
                        vertical: 14,
                      ),
                      child: Icon(
                        app.sidebarCollapsed ? Icons.menu : Icons.menu_open,
                        size: _icon,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final k in app.visibleTabs)
                    item(
                      w,
                      _meta[k]!.$1,
                      _meta[k]!.$2,
                      tr(_meta[k]!.$3),
                      k,
                      badge: k == Kind.tracks ? app.lib.tracks.length : null,
                      key: 'nav-${k.name}',
                    ),
                ],
              ),
            ),
            item(
              w,
              Icons.settings_outlined,
              Icons.settings,
              tr('nav.settings'),
              Kind.settings,
              key: 'nav-settings',
            ),
          ],
        );

        return TweenAnimationBuilder<double>(
          tween: Tween(end: extended ? openWidth : closedWidth),
          duration: Motion.spatial.duration,
          curve: Motion.spatial,
          builder: (c, raw, _) {
            // the spring may overshoot when opening; it never goes narrower than the icon column
            final w = raw.clamp(closedWidth, openWidth + 6);
            return SizedBox(
              width: w,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(_pad, 12, _pad, 12),
                child: column(w),
              ),
            );
          },
        );
      },
    );
  }
}

// ───────────── player bar ─────────────

/// Natural width of the panel buttons + volume group in the dock (narrow layout scales it down when space runs out).
const double _toolsWidth = 310;

/// The floating, rounded player dock. [blend] 0 = the dock, 1 = fully merged into the Now playing page (animated while
/// opening/closing); [integrated] = Now playing is open, so the bar drops the cover/title (shown above).
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key, this.integrated = false, this.blend = 0});
  final double blend;
  final bool integrated;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 900;
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app.lib, app]),
      builder: (context, _) {
        final p = app.player;
        final t = p.current;
        final repeatIcon = p.q.repeat == RepeatSetting.one
            ? Icons.repeat_one
            : Icons.repeat;
        Widget ib(
          IconData i,
          VoidCallback? f, {
          bool? toggled,
          String? tip,
          Key? key,
        }) => IconButton(
          key: key,
          tooltip: tip,
          onPressed: f,
          isSelected: toggled,
          icon: Icon(i),
          style: toggled == true
              ? IconButton.styleFrom(
                  backgroundColor: cs.secondaryContainer,
                  foregroundColor: cs.onSecondaryContainer,
                )
              : null,
          visualDensity: VisualDensity.compact,
        );
        final info = InkWell(
          customBorder: Shapes.rect(Shapes.lg),
          onTap: () => app.openNowPlaying(),
          child: Row(
            children: [
              FlightHide(
                child: Probe(
                  'barCover',
                  child: CoverArt(t, size: 64, radius: Shapes.lg),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Bubble(
                      slot: 'barTitle',
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Text(
                        t?.title ?? tr('player.nothing'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (t != null) ...[
                      const SizedBox(height: 4),
                      Bubble(
                        slot: 'barSub',
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 2,
                        ),
                        child: Text(
                          '${t.artists.join(', ')} • ${t.album}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ib(
                  Icons.shuffle,
                  () => p.setShuffle(!p.q.shuffle),
                  toggled: p.q.shuffle,
                  tip: tr('common.shuffle'),
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  tooltip: tr('player.prev'),
                  onPressed: t == null ? null : p.prev,
                  icon: const Icon(Icons.skip_previous, size: 28),
                  style: IconButton.styleFrom(fixedSize: const Size(52, 48)),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: p.playing ? tr('player.pause') : tr('player.play'),
                  child: PlayPauseButton(
                    key: const ValueKey('play-pause'),
                    playing: p.playing,
                    onPressed: t == null ? null : p.toggle,
                    size: 56,
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: tr('player.next'),
                  onPressed: t == null ? null : p.next,
                  icon: const Icon(Icons.skip_next, size: 28),
                  style: IconButton.styleFrom(fixedSize: const Size(52, 48)),
                ),
                const SizedBox(width: 4),
                ib(
                  repeatIcon,
                  p.cycleRepeat,
                  toggled: p.q.repeat != RepeatSetting.off,
                  tip: tr('player.repeat'),
                ),
              ],
            ),
            SeekBar(playing: p.playing),
          ],
        );
        final right = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Builder(
              builder: (c) => ib(
                Icons.graphic_eq,
                () => showAudioInfo(c),
                tip: tr('info.title'),
                key: const ValueKey('audio-info-button'),
              ),
            ),
            Builder(
              builder: (c) => ib(
                Icons.tune,
                () => showAudioPanel(c),
                tip: tr('audio.title'),
                key: const ValueKey('audio-panel-button'),
              ),
            ),
            Builder(
              builder: (c) => ib(
                Icons.text_fields,
                () => showLyricsSettingsPanel(c),
                tip: tr('lyrics.settings'),
                key: const ValueKey('lyrics-settings-button'),
              ),
            ),
            ib(
              p.muted || p.volume == 0 ? Icons.volume_off : Icons.volume_up,
              p.toggleMute,
              tip: p.muted ? tr('player.unmute') : tr('player.mute'),
            ),
            SizedBox(
              width: 124,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 12,
                  thumbSize: const WidgetStatePropertyAll(Size(4, 28)),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12,
                  ),
                ),
                child: Slider(
                  value: p.muted ? 0 : p.volume,
                  onChanged: p.setVolume,
                ),
              ),
            ),
          ],
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, playerBarMargin),
          child: Container(
            height: playerBarDock(narrow, integrated),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: ShapeDecoration(
              color: Color.lerp(
                cs.surfaceContainerHigh,
                Colors.transparent,
                blend,
              ),
              shape: Shapes.rect(Shapes.xl),
            ),
            child: narrow
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // The panel buttons and the volume slider stay reachable in a narrow window: they sit at the end of
                      // the title row (or on a row of their own while Now playing already shows the title).
                      SizedBox(
                        height: integrated ? 48 : 64,
                        child: LayoutBuilder(
                          builder: (context, box) => Row(
                            children: [
                              if (integrated)
                                const Spacer()
                              else
                                Expanded(child: info),
                              SizedBox(
                                width: math.min(_toolsWidth, box.maxWidth * .5),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Bubble(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    alpha: .07,
                                    child: right,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      controls,
                    ],
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      // Equal-width sides keep the transport controls exactly centered in the window.
                      final centerW = (box.maxWidth * .44).clamp(320.0, 560.0);
                      return Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: integrated
                                  ? const SizedBox.shrink()
                                  : ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 360,
                                      ),
                                      child: info,
                                    ),
                            ),
                          ),
                          // The extra room goes above the buttons: the seek row below already has air around its bubbles.
                          SizedBox(
                            width: centerW,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: controls,
                            ),
                          ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Bubble(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  alpha: .07,
                                  child: right,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        );
      },
    );
  }
}

class SeekBar extends StatefulWidget {
  const SeekBar({super.key, required this.playing});
  final bool playing;
  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;

  /// The position as last shown. mpv reports it many times a second, and each report redrew the whole window: the row
  /// is rebuilt when the shown second changes, the position jumps (a seek) or playback stops; the bar keeps moving in
  /// between on the wave's own steps (WavySlider.advance). While the window is out of use it stands still, as the wave
  /// does, so a playing song draws no frames; it catches up when the window comes back.
  Duration _shown = Duration.zero;

  @override
  void initState() {
    super.initState();
    app.player.position.addListener(_onPosition);
    app.player.duration.addListener(_rebuild);
    windowInUse.addListener(_onInUse);
    _shown = _reported = app.player.position.value;
  }

  @override
  void dispose() {
    app.player.position.removeListener(_onPosition);
    app.player.duration.removeListener(_rebuild);
    windowInUse.removeListener(_onInUse);
    super.dispose();
  }

  void _rebuild() => setState(() => _shown = app.player.position.value);

  void _onInUse() {
    if (windowInUse.value) _rebuild();
  }

  /// The position mpv reported last, shown or not: a seek is a jump from this one.
  Duration _reported = Duration.zero;

  void _onPosition() {
    final pos = app.player.position.value;
    final jumped = (pos - _reported).abs() > const Duration(milliseconds: 1500);
    _reported = pos;
    if (!widget.playing || jumped) {
      _rebuild();
    } else if (windowInUse.value && pos.inSeconds != _shown.inSeconds) {
      _rebuild();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = app.player;
    final style = TextStyle(
      fontSize: 12,
      color: cs.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final pos = _shown, dur = p.duration.value;
    final total = dur.inMilliseconds.toDouble();
    final cur =
        _drag ??
        (total > 0 ? pos.inMilliseconds.clamp(0, total).toDouble() : 0.0);
    return Row(
      children: [
        Bubble(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Text(fmtTime(cur / 1000), style: style),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: WavySlider(
            key: const ValueKey('seek'),
            value: total > 0 ? cur.clamp(0, total) : 0,
            max: total > 0 ? total : 1,
            playing: widget.playing,
            advance: p.speed * 1000,
            onChanged: total > 0 ? (v) => setState(() => _drag = v) : null,
            onChangeEnd: (v) {
              p.seek(Duration(milliseconds: v.round()));
              setState(() => _drag = null);
            },
          ),
        ),
        const SizedBox(width: 6),
        Bubble(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          child: Text(fmtTime(total / 1000), style: style),
        ),
      ],
    );
  }
}

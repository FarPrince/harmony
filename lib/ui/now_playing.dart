import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/scheduler.dart' show SchedulerBinding, Ticker;

import '../core/backend.dart';
import '../core/i18n.dart';
import '../core/lrc.dart';
import '../core/models.dart';
import '../core/player.dart' show PlayerController;
import 'app_state.dart';
import 'audio_info.dart';
import 'expressive.dart';
import 'flight.dart';
import 'widgets.dart';

/// Frosty / image backgrounds are dark: use a dark scheme (same hue) so text stays readable in light mode too.
/// Building a scheme runs the color algorithm, and the shell asks on every rebuild: remember the last few.
final _npThemes = <ColorScheme, ThemeData>{};
ThemeData npTheme(ThemeData base) {
  if (app.npBackground == NpBackground.gradient) return base;
  // The dark scheme of the library theme (cover-derived, or from the accent): the play bar blends between the two themes
  // without changing hue.
  final scheme =
      (app.dynamicColor ? app.dynamicDark : null) ?? _accentDark(app.accent);
  if (_npThemes.length > 6) _npThemes.remove(_npThemes.keys.first);
  return _npThemes[scheme] ??= expressiveTheme(scheme);
}

final _accentSchemes = <Color, ColorScheme>{};
ColorScheme _accentDark(Color accent) =>
    _accentSchemes[accent] ??= expressiveScheme(accent, Brightness.dark);

/// Now playing page. The background and the dark theme are supplied by the shell, so the play bar below shares them.
class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([app.player, app, app.lib]),
      builder: (context, _) {
        final p = app.player;
        final t = p.current;
        if (t == null) return const SizedBox.shrink();
        return Builder(
          builder: (context) {
            final narrow = MediaQuery.sizeOf(context).width < 900;
            final left = _Left(track: t);
            final right = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Tab switcher centered above the lyrics / queue
                Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConnectedButtonGroup<String>(
                      segments: [
                        GroupSegment(
                          'lyrics',
                          tr('player.lyrics'),
                          icon: Icons.lyrics,
                        ),
                        GroupSegment(
                          'queue',
                          '${tr('player.queue')} · ${p.q.items.length}',
                          icon: Icons.queue_music,
                        ),
                      ],
                      selected: app.npTab,
                      onChanged: app.setNpTab,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Both tabs get the same box, so their edge fades and the current line / playing row line up.
                Expanded(
                  child: AnimatedSwitcher(
                    key: const ValueKey('np-pane'),
                    duration: const Duration(milliseconds: 350),
                    switchInCurve: Curves.easeOut,
                    child: app.npTab == 'lyrics'
                        ? LyricsPane(
                            key: ValueKey('lyrics-${t.path}'),
                            track: t,
                          )
                        : const QueuePane(key: ValueKey('queue')),
                  ),
                ),
              ],
            );
            return Material(
              color: Colors.transparent,
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(40, 56, 40, 24),
                    child: narrow
                        ? Column(
                            children: [
                              Expanded(flex: 2, child: left),
                              const SizedBox(height: 12),
                              Expanded(flex: 3, child: right),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(flex: 5, child: left),
                              const SizedBox(width: 40),
                              Expanded(flex: 6, child: right),
                            ],
                          ),
                  ),
                  Positioned(
                    left: 12,
                    top: 12,
                    child: IconButton.filledTonal(
                      key: const ValueKey('np-close'),
                      tooltip: tr('np.exit'),
                      icon: const Icon(Icons.keyboard_arrow_down, size: 32),
                      onPressed: app.closeNowPlaying,
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Cover + title + clickable details. Everything inside cross-fades and slides when the track changes.
class _Left extends StatelessWidget {
  const _Left({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (c, box) {
        final art = (box.maxHeight - 130)
            .clamp(96.0, 400.0)
            .clamp(0.0, box.maxWidth)
            .toDouble();
        return Center(
          child: SingleChildScrollView(
            child: AnimatedSwitcher(
              duration: Motion.spatial.duration,
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, .05), end: Offset.zero)
                      .animate(
                        CurvedAnimation(parent: anim, curve: Motion.spatial),
                      ),
                  child: child,
                ),
              ),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.center,
                children: [...previous, ?current],
              ),
              child: Column(
                key: ValueKey('left-${track.path}'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  FlightHide(
                    child: Probe(
                      'npCover',
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Shapes.xl),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 30,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: CoverArt(track, size: art, radius: Shapes.xl),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Bubble(
                    slot: 'npTitle',
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 8,
                    ),
                    child: Text(
                      track.title,
                      style: tt.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _Meta(track: track),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Artists • album in one bubble (it is what flies in from the play bar), year • genre in a second one, then the
/// audio format chip. Each artist, the album and the genre are links.
class _Meta extends StatelessWidget {
  const _Meta({required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dim = TextStyle(color: cs.onSurfaceVariant);
    Widget dot() => Text(' • ', style: dim);
    const pad = EdgeInsets.symmetric(horizontal: 18, vertical: 8);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Bubble(
          slot: 'npMeta',
          padding: pad,
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < track.artists.length; i++) ...[
                if (i > 0) Text(', ', style: dim),
                LinkText(
                  track.artists[i],
                  style: dim,
                  onTap: () => app.go(Kind.artist, track.artists[i]),
                ),
              ],
              dot(),
              LinkText(
                track.album,
                style: dim,
                onTap: () => app.go(Kind.album, track.albumKey),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Bubble(
          padding: pad,
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (track.year != null) ...[
                Text('${track.year}', style: dim),
                dot(),
              ],
              LinkText(
                track.genre,
                style: dim,
                onTap: () => app.go(Kind.genre, track.genre),
              ),
            ],
          ),
        ),
        if (app.npAudioFormat)
          ValueListenableBuilder<AudioInfo?>(
            valueListenable: app.player.audioInfo,
            builder: (c, info, _) {
              final line = audioFormatLine(track, info);
              return line == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Bubble(
                        onTap: () => showAudioInfo(context),
                        alpha: .07,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        child: Text(
                          line.toUpperCase(),
                          key: const ValueKey('np-format-line'),
                          style: dim.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: .6,
                          ),
                        ),
                      ),
                    );
            },
          ),
      ],
    );
  }
}

// ───────────── backgrounds ─────────────

class NowPlayingBackground extends StatelessWidget {
  const NowPlayingBackground({super.key, required this.track});
  final Track track;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    switch (app.npBackground) {
      case NpBackground.gradient:
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-.8, -.8),
              radius: 1.2,
              colors: [cs.primary.withValues(alpha: .28), Colors.transparent],
            ),
          ),
        );
      case NpBackground.images:
        final images = app.npImages.where((p) => File(p).existsSync()).toList();
        if (images.isNotEmpty) return _ImageCycle(images: images);
        return _FrostyFromCover(track: track);
      case NpBackground.frosty:
        return _FrostyFromCover(track: track);
    }
  }
}

class _FrostyFromCover extends StatelessWidget {
  const _FrostyFromCover({required this.track});
  final Track track;
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: app.lib.coverFor(track),
      builder: (c, snap) {
        final f = snap.data;
        return AnimatedSwitcher(
          duration: const Duration(
            milliseconds: 900,
          ), // cross-dissolve between tracks
          child: f == null
              ? const _FrostyFallback(key: ValueKey('frosty-none'))
              : FrostyBackground(
                  key: ValueKey('frosty-${f.path}'),
                  cover: f,
                  palette: app.npPalette,
                ),
        );
      },
    );
  }
}

class _FrostyFallback extends StatelessWidget {
  const _FrostyFallback({super.key});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary.withValues(alpha: .35), const Color(0xFF111114)],
        ),
      ),
    );
  }
}

/// Slowly drifting, heavily blurred cover art: the "frosty" Now playing look.
/// The cover is decoded at a tiny size and scaled up with smooth filtering (a cheap blur), then two copies drift,
/// rotate and breathe at different speeds under a dark veil.
class FrostyBackground extends StatefulWidget {
  const FrostyBackground({super.key, required this.cover, this.palette = true});
  final File cover;

  /// false = desaturated, neutral look.
  final bool palette;
  @override
  State<FrostyBackground> createState() => _FrostyBackgroundState();
}

class _FrostyBackgroundState extends State<FrostyBackground> {
  /// The whole scene is drawn into a small image (a quarter of the window's size each way) whenever it moves, and that
  /// image is what each frame shows, scaled up. There is no detail to lose under the blur, and a frame costs one
  /// full-window texture instead of two rotated full-window images and a gradient.
  ui.Image? _scene;
  ui.Image? _cover;
  Size _size = Size.zero;
  double _dpr = 1;
  bool _running = false, _reduce = false;
  final _sinceCover = Stopwatch();
  static const _res = .25, _cycle = 50.0, _fadeIn = 500;

  @override
  void initState() {
    super.initState();
    loadBlurred(widget.cover, width: 480, sigma: 9).then((img) {
      if (!mounted || img == null) return;
      _cover = img;
      _sinceCover.start();
      _render();
    });
  }

  /// Every other step of [slowClock] (12 fps), in the same frames as the seek wave: the layers move about a pixel a step
  /// under the blur, so it looks the same.
  void _step() {
    final fading = _sinceCover.elapsedMilliseconds < _fadeIn;
    if (slowClock.tick.isEven || fading) _render();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // still while covered or when the system asks for less motion
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final run = TickerMode.valuesOf(context).enabled && !_reduce;
    if (run && !_running) {
      _running = true;
      slowClock.addListener(_step);
    } else if (!run && _running) {
      _running = false;
      slowClock.removeListener(_step);
    }
  }

  @override
  void dispose() {
    if (_running) slowClock.removeListener(_step);
    _scene?.dispose();
    super.dispose();
  }

  static const _grey = ColorFilter.matrix(<double>[
    .33, .33, .33, 0, 0, //
    .33, .33, .33, 0, 0,
    .33, .33, .33, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  void _render() {
    if (!mounted || _size.isEmpty) return;
    final w = math.max(1, (_size.width * _dpr * _res).round());
    final h = math.max(1, (_size.height * _dpr * _res).round());
    final rect = Offset.zero & Size(w.toDouble(), h.toDouble());
    final t = _reduce
        ? 0.0
        : slowClock.elapsed.inMicroseconds / 1e6 / _cycle * 2 * math.pi;
    final fade = (_sinceCover.elapsedMilliseconds / _fadeIn).clamp(0.0, 1.0);
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, rect);
    if (!widget.palette) {
      c.saveLayer(rect, Paint()..colorFilter = _grey);
    }
    c.drawRect(rect, Paint()..color = const Color(0xFF0E0E11));
    final cover = _cover;
    if (cover != null) {
      // as a Transform around the centre: move, turn, grow
      void layer(double scale, double dx, double dy, double rot, double a) {
        c.save();
        c.translate(w / 2 + dx * w, h / 2 + dy * h);
        c.rotate(rot);
        c.scale(scale);
        c.translate(-w / 2, -h / 2);
        paintImage(
          canvas: c,
          rect: rect,
          image: cover,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          opacity: a * fade,
        );
        c.restore();
      }

      layer(
        1.8 + .12 * math.sin(t),
        .06 * math.cos(t),
        .05 * math.sin(t * .8),
        .12 * math.sin(t * .5),
        1,
      );
      layer(
        2.3 + .16 * math.cos(t * .7),
        -.09 * math.sin(t * .9),
        .07 * math.cos(t),
        -.22 * math.cos(t * .6),
        .55,
      );
    }
    c.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: .28),
            Colors.black.withValues(alpha: .58),
          ],
        ).createShader(rect),
    );
    if (!widget.palette) c.restore();
    final old = _scene;
    setState(() => _scene = rec.endRecording().toImageSync(w, h));
    old?.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = box.biggest, dpr = MediaQuery.devicePixelRatioOf(context);
      if (size != _size || dpr != _dpr) {
        _size = size;
        _dpr = dpr;
        WidgetsBinding.instance.addPostFrameCallback((_) => _render());
      }
      final scene = _scene;
      return RepaintBoundary(
        child: scene == null
            ? const ColoredBox(color: Color(0xFF0E0E11))
            : RawImage(
                image: scene,
                width: size.width,
                height: size.height,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.low,
              ),
      );
    },
  );
}

/// User-chosen images, blurred, cross-fading every 20 seconds.
class _ImageCycle extends StatefulWidget {
  const _ImageCycle({required this.images});
  final List<String> images;
  @override
  State<_ImageCycle> createState() => _ImageCycleState();
}

class _ImageCycleState extends State<_ImageCycle> {
  int i = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    i = math.Random().nextInt(widget.images.length);
    timer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && widget.images.length > 1)
        setState(() => i = (i + 1) % widget.images.length);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.images[i % widget.images.length];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 1400),
      child: Stack(
        key: ValueKey(path),
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFF0E0E11)),
          BlurredFile(File(path), width: 640, sigma: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .5),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────── pre-blurred images ─────────────
// The blur is applied once, at a decent resolution, and the result is what animates. A 40 px thumbnail scaled up looked
// like coarse blobs; this keeps soft shapes (faces, lettering) recognizable like Harmonoid's frosty background.
final _blurred = <String, Future<ui.Image?>>{};

Future<ui.Image?> loadBlurred(File f, {int width = 640, double sigma = 12}) {
  try {
    final key =
        '${f.path}|${f.lastModifiedSync().millisecondsSinceEpoch}|$width|$sigma';
    if (_blurred.length > 12) _blurred.remove(_blurred.keys.first);
    return _blurred[key] ??= _blur(f, width, sigma);
  } catch (_) {
    return Future.value(null);
  }
}

Future<ui.Image?> _blur(File f, int width, double sigma) async {
  try {
    final codec = await ui.instantiateImageCodec(
      await f.readAsBytes(),
      targetWidth: width,
    );
    final src = (await codec.getNextFrame()).image;
    final rec = ui.PictureRecorder();
    Canvas(rec).drawImage(
      src,
      Offset.zero,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: TileMode.mirror,
        ),
    );
    final out = await rec.endRecording().toImage(src.width, src.height);
    src.dispose();
    return out;
  } catch (_) {
    return null;
  }
}

/// Shows [file] blurred; fades in once ready. Draws nothing while loading or if the file can't be read.
class BlurredFile extends StatefulWidget {
  const BlurredFile(this.file, {super.key, this.width = 640, this.sigma = 12});
  final File file;
  final int width;
  final double sigma;
  @override
  State<BlurredFile> createState() => _BlurredFileState();
}

class _BlurredFileState extends State<BlurredFile> {
  late final Future<ui.Image?> future = loadBlurred(
    widget.file,
    width: widget.width,
    sigma: widget.sigma,
  );
  @override
  Widget build(BuildContext context) => FutureBuilder<ui.Image?>(
    future: future,
    builder: (c, snap) {
      final img = snap.data;
      return AnimatedOpacity(
        opacity: img == null ? 0 : 1,
        duration: const Duration(milliseconds: 500),
        child: img == null
            ? const SizedBox.expand()
            : RawImage(
                image: img,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
              ),
      );
    },
  );
}

// ───────────── lyrics + queue ─────────────

Future<void> editLyrics(BuildContext context, Track t) async {
  final ctl = TextEditingController(text: app.lib.lyricsFor(t) ?? '');
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('lyrics.title')),
      content: SizedBox(
        width: 520,
        child: TextField(
          controller: ctl,
          maxLines: 14,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: InputDecoration(
            labelText: tr('lyrics.hint'),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr('common.cancel')),
        ),
        FilledButton(
          onPressed: () {
            app.lib.setLyrics(t, ctl.text);
            Navigator.pop(c);
          },
          child: Text(tr('common.save')),
        ),
      ],
    ),
  );
}

class LyricsPane extends StatefulWidget {
  const LyricsPane({super.key, required this.track});
  final Track track;
  @override
  State<LyricsPane> createState() => _LyricsPaneState();
}

/// Synced lyrics. Every line is laid out once, at the large size, and the unfocused ones are *scaled down* (not
/// re-flowed), so a line never changes its wrapping while it grows or shrinks. The scroll position is tweened with the
/// same duration and curve as the scaling, so lines glide to their place without overshooting or snapping back.
class _LyricsPaneState extends State<LyricsPane>
    with SingleTickerProviderStateMixin {
  static const _dur = Duration(milliseconds: 320);
  static const _curve = Curves.easeOutCubic;
  static const _vPad = 16.0; // per line: 8 above + 8 below
  static const _userPause = Duration(seconds: 3);

  final scroll = ScrollController();
  late final Ticker _ticker = createTicker(_follow);
  Lyrics? lyrics;
  int active = -2;

  List<double> _h = const []; // natural height of every line at the large size

  // A long song has 90+ lines: measuring and building them all in one frame was a 25 ms hitch when Now playing opened.
  // The heights are measured in 3 ms slices, the lines around the current one are built first and the rest follow over the
  // next few frames, while the pane is still transparent (it fades in once measured).
  static final _heightCache = <String, List<double>>{};
  bool _ready = false;
  int _lo = 0, _hi = 0; // lines [_lo, _hi) are built; the others are empty boxes of exactly their height
  Timer? _expandTimer;
  String? _text;
  Widget? _memo; // the last built pane: the pane is asked to rebuild on every player event, but only a few change it
  int? _memoKey;
  String _hKey = '';

  // scroll tween
  double _from = 0, _to = 0;
  Duration? _t0;
  Duration _len = _dur;
  Duration _userUntil = Duration.zero; // frame-clock time (simulated in tests)
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    app.lib.addListener(_load);
    app.player.position.addListener(_tick);
    _load();
  }

  @override
  void dispose() {
    app.lib.removeListener(_load);
    app.player.position.removeListener(_tick);
    _expandTimer?.cancel();
    _ticker.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _load() {
    final text = app.lib.lyricsFor(widget.track);
    // the library notifies for all kinds of reasons: only a different text starts over
    if (lyrics != null && text == _text) return;
    _text = text;
    final l = text == null ? null : Lyrics.parse(text);
    if (mounted) {
      setState(() {
        lyrics = l;
        // opened mid-song: start at the line that is playing, not at the top
        active = l != null && l.synced
            ? l.activeAt(app.player.position.value.inMilliseconds / 1000)
            : -2;
        _hKey = '';
        _h = const [];
        _ready = false;
        _memoKey = null;
      });
    }
  }

  double get _scale => (app.lyricsSmall / app.lyricsBig).clamp(0.05, 1.0);

  /// Padding above the lines: line 0's text starts at the anchor (its text sits below half of its _vPad), so every
  /// line can be brought there, the first included.
  static double padTop(double viewportH) =>
      viewportH * nowPlayingAnchor - _vPad / 2;

  /// Padding below the lines: enough for the last line to reach the anchor too.
  static double padBottom(double viewportH) =>
      viewportH * (1 - nowPlayingAnchor);

  /// Scroll offset that puts the top of the active line's text at [nowPlayingAnchor] (as the playing row in the
  /// queue) once the size animation has finished. The padding lets every line get there.
  double _targetOffset() {
    if (!_ready || _h.isEmpty || active < 0 || active >= _h.length) return 0;
    final s = _scale;
    var above = 0.0;
    for (var j = 0; j < active; j++) {
      above += _h[j] * s + _vPad;
    }
    return above;
  }

  void _retarget({Duration? len}) {
    if (!scroll.hasClients) return;
    _from = scroll.offset;
    _to = _targetOffset();
    _t0 = null;
    _len = len ?? _dur;
    if (!slowClock.inUse) {
      // nobody is looking: jump, instead of a glide at the display's rate
      _ticker.stop();
      final pos = scroll.position;
      scroll.jumpTo(_to.clamp(pos.minScrollExtent, pos.maxScrollExtent));
      return;
    }
    if (!_ticker.isActive) _ticker.start();
  }

  Duration _frameNow() => SchedulerBinding.instance.currentSystemFrameTimeStamp;

  void _follow(Duration now) {
    if (!scroll.hasClients) {
      _ticker.stop();
      return;
    }
    if (_frameNow() < _userUntil) {
      _waiting = true; // the user is scrolling: leave the view alone
      return;
    }
    if (_waiting) {
      _waiting = false;
      _retarget(len: const Duration(milliseconds: 650)); // glide back
    }
    _t0 ??= now;
    final t = ((now - _t0!).inMicroseconds / _len.inMicroseconds).clamp(
      0.0,
      1.0,
    );
    final pos = scroll.position;
    scroll.jumpTo(
      (_from + (_to - _from) * _curve.transform(t)).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      ),
    );
    if (t >= 1) _ticker.stop();
  }

  /// The mouse/touchpad is acting on the lyrics: stop following for a few seconds, then glide back.
  void _userTouch() {
    _userUntil = _frameNow() + _userPause;
    _waiting = true;
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick() {
    final l = lyrics;
    if (l == null || !l.synced) return;
    final i = l.activeAt(app.player.position.value.inMilliseconds / 1000);
    if (i == active) return;
    setState(() {
      active = i;
      if (_ready && i >= 0 && (i < _lo || i >= _hi)) {
        _lo = math.max(0, math.min(_lo, i - 10));
        _hi = math.min(_h.length, math.max(_hi, i + 14));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _retarget();
    });
  }

  /// Heights of all lines at the large size (the unfocused lines are scaled copies of these).
  List<double> _measureAll(
    double width,
    Lyrics l, [
    Stopwatch? budget,
    int from = 0,
    List<double>? into,
  ]) {
    final style = _style(app.lyricsBig);
    final align = _textAlign();
    final out = into ?? <double>[];
    for (var i = from; i < l.lines.length; i++) {
      final text = l.lines[i].text;
      out.add(
        (TextPainter(
          text: TextSpan(text: text.isEmpty ? ' ' : text, style: style),
          textAlign: align,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: width)).height,
      );
      if (budget != null && budget.elapsedMicroseconds > 3000) break;
    }
    return out;
  }

  void _ensureMeasured(double width, Lyrics l) {
    final key =
        '${widget.track.path}|$width|${app.lyricsBig}|${app.lyricsFont}|${app.lyricsAlign}|${l.lines.length}';
    if (key == _hKey) return;
    final first = !_ready;
    _hKey = key;
    final cached = _heightCache[key];
    if (cached != null) {
      _applyHeights(cached);
    } else if (!first) {
      _applyHeights(
        _measureAll(width, l),
      ); // a resize or a setting changed: as before, in one go
    } else {
      _h = const [];
      _measureInSlices(key, width, l);
    }
  }

  Future<void> _measureInSlices(String key, double width, Lyrics l) async {
    await Future<void>.delayed(
      Duration.zero,
    ); // never inside the build that asked for it
    if (!mounted || _hKey != key) return;
    final out = <double>[];
    while (out.length < l.lines.length) {
      _measureAll(width, l, Stopwatch()..start(), out.length, out);
      if (out.length < l.lines.length)
        await Future<void>.delayed(Duration.zero); // let frames through
      if (!mounted || _hKey != key) return; // superseded
    }
    if (_heightCache.length > 8) _heightCache.remove(_heightCache.keys.first);
    _heightCache[key] = out;
    setState(() => _applyHeights(out));
  }

  void _applyHeights(List<double> h) {
    _h = h;
    if (_ready) return;
    _ready = true;
    final n = h.length, a = math.max(0, active);
    _lo = math.max(0, a - 10);
    _hi = math.min(n, a + 14);
    // put the current line in place at once (the pane is still transparent), then build the rest
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final pos = scroll.position;
      scroll.jumpTo(
        _targetOffset().clamp(pos.minScrollExtent, pos.maxScrollExtent),
      );
    });
    _expand();
  }

  void _expand() {
    _expandTimer?.cancel();
    _expandTimer = Timer(const Duration(milliseconds: 16), () {
      final n = _h.length;
      if (!mounted || (_lo <= 0 && _hi >= n)) return;
      setState(() {
        _lo = math.max(0, _lo - 5);
        _hi = math.min(n, _hi + 5);
      });
      _expand();
    });
  }

  TextStyle _style(double size, [Color? color]) => TextStyle(
    fontFamily: app.lyricsFont,
    fontSize: size,
    fontWeight: lyrics?.synced == true ? FontWeight.w700 : FontWeight.w500,
    height: 1.25,
    color: color,
  );

  TextAlign _textAlign() => switch (app.lyricsAlign) {
    LyricsAlign.start => TextAlign.start,
    LyricsAlign.center => TextAlign.center,
    LyricsAlign.end => TextAlign.end,
  };

  Alignment get _topAlign => switch (app.lyricsAlign) {
    LyricsAlign.start => Alignment.topLeft,
    LyricsAlign.center => Alignment.topCenter,
    LyricsAlign.end => Alignment.topRight,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = lyrics;
    if (l == null) return EmptyState(Icons.lyrics, tr('np.noLyrics'));
    return ListenableBuilder(
      listenable: app.lib, // settings changes apply live
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          if (l.synced) {
            _ensureMeasured(box.maxWidth, l);
            if (!_ready) return const SizedBox.expand();
          }
          final memo = Object.hash(
            identityHashCode(l),
            active,
            app.lyricsSmall,
            app.lyricsBig,
            app.lyricsAlign,
            app.lyricsFont,
            box.maxWidth,
            box.maxHeight,
            cs.onSurface,
            cs.onSurfaceVariant,
            _lo,
            _hi,
            _ready,
          );
          if (memo == _memoKey && _memo != null) return _memo!;
          final cross = switch (app.lyricsAlign) {
            LyricsAlign.start => CrossAxisAlignment.start,
            LyricsAlign.center => CrossAxisAlignment.center,
            LyricsAlign.end => CrossAxisAlignment.end,
          };
          Widget body;
          if (!l.synced) {
            body = Column(
              crossAxisAlignment: cross,
              children: [
                for (final line in l.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        line.text.isEmpty ? ' ' : line.text,
                        textAlign: _textAlign(),
                        style: _style(app.lyricsSmall, cs.onSurfaceVariant),
                      ),
                    ),
                  ),
              ],
            );
          } else {
            final s = _scale;
            // unfocused: lines change size at once (nobody watches the 60 fps animation)
            final lineDur = slowClock.inUse ? _dur : Duration.zero;
            body = Column(
              children: [
                for (var i = 0; i < l.lines.length; i++)
                  if (i < _lo || i >= _hi)
                    SizedBox(
                      key: ValueKey('lyric-$i'),
                      height: _h[i] * s + _vPad,
                    )
                  else
                    // each line is its own layer: scrolling moves layers, a line growing or shrinking repaints only itself
                    RepaintBoundary(
                      key: ValueKey('lyric-$i'),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: i == active ? 1.0 : s),
                        duration: lineDur,
                        curve: _curve,
                        builder: (context, sc, _) => InkWell(
                          borderRadius: BorderRadius.circular(Shapes.lgPlus),
                          onTap: () => app.player.seek(
                            Duration(
                              milliseconds: (l.lines[i].time * 1000).round(),
                            ),
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            height: _h[i] * sc + _vPad,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: OverflowBox(
                                alignment: _topAlign,
                                minHeight: 0,
                                maxHeight: double.infinity,
                                minWidth: box.maxWidth,
                                maxWidth: box.maxWidth,
                                child: Transform.scale(
                                  scale: sc,
                                  alignment: _topAlign,
                                  child: AnimatedDefaultTextStyle(
                                    duration: lineDur,
                                    curve: _curve,
                                    textAlign: _textAlign(),
                                    style: _style(
                                      app.lyricsBig,
                                      i == active
                                          ? cs.onSurface
                                          : i < active
                                          ? cs.onSurfaceVariant
                                          : cs.onSurfaceVariant.withValues(
                                              alpha: .5,
                                            ),
                                    ),
                                    child: Text(
                                      l.lines[i].text.isEmpty
                                          ? ' '
                                          : l.lines[i].text,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            );
          }
          // Lines fade out toward the top and bottom edges of the panel. For a screen reader the whole text is one block:
          // a node per line (each with its own button) made every rebuild of a long song cost milliseconds in semantics.
          _memoKey = memo;
          return _memo = TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
            builder: (context, v, child) => Opacity(opacity: v, child: child),
            child: Semantics(
              label: l.lines.map((e) => e.text).join('\n'),
              container: true,
              child: ExcludeSemantics(
                child: EdgeFade(
                  child: Listener(
                    onPointerSignal: (e) {
                      if (e is PointerScrollEvent) _userTouch();
                    },
                    onPointerDown: (_) => _userTouch(),
                    onPointerMove: (_) => _userTouch(),
                    child: QuietScrollbar(
                      controller: scroll,
                      child: SingleChildScrollView(
                        controller: scroll,
                        padding: EdgeInsets.only(
                          top: padTop(box.maxHeight),
                          bottom: padBottom(box.maxHeight),
                        ),
                        child: body,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Scrollbar that only appears while the user scrolls (mouse wheel or dragging), never for programmatic scrolling.
class QuietScrollbar extends StatefulWidget {
  const QuietScrollbar({
    super.key,
    required this.controller,
    required this.child,
  });
  final ScrollController controller;
  final Widget child;
  @override
  State<QuietScrollbar> createState() => _QuietScrollbarState();
}

class _QuietScrollbarState extends State<QuietScrollbar> {
  bool show = false;
  Timer? hide;

  void _user() {
    hide?.cancel();
    if (!show) setState(() => show = true);
    hide = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => show = false);
    });
  }

  @override
  void dispose() {
    hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (e) {
      if (e is PointerScrollEvent) _user();
    },
    onPointerDown: (_) => _user(),
    child: RawScrollbar(
      controller: widget.controller,
      thumbVisibility: show,
      fadeDuration: const Duration(milliseconds: 250),
      thickness: 6,
      radius: const Radius.circular(8),
      // while the app is scrolling by itself, swallow the notifications so the thumb stays hidden
      child: NotificationListener<ScrollNotification>(
        onNotification: (_) => !show,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: widget.child,
        ),
      ),
    ),
  );
}

/// Fades [child] out toward its top and bottom edges: over [fraction] of its height, or over [extent] pixels when given.
class EdgeFade extends StatelessWidget {
  const EdgeFade({
    super.key,
    required this.child,
    this.fraction = .22,
    this.extent,
  });
  final Widget child;
  final double fraction;
  final double? extent;

  static final _ease = [for (var i = 0; i <= 8; i++) _smoothstep(i / 8)];
  static double _smoothstep(double t) => t * t * (3 - 2 * t);

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) {
      final f = extent == null || r.height <= 0
          ? fraction
          : (extent! / r.height).clamp(0.0, .5);
      // eased (smoothstep), so the lines thin out gradually instead of at a steady rate that stops with an edge
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          for (final a in _ease) Color.fromRGBO(255, 255, 255, a),
          for (final a in _ease.reversed) Color.fromRGBO(255, 255, 255, a),
        ],
        stops: [
          for (var i = 0; i < _ease.length; i++) f * i / (_ease.length - 1),
          for (var i = _ease.length - 1; i >= 0; i--)
            1 - f * i / (_ease.length - 1),
        ],
      ).createShader(r);
    },
    child: child,
  );
}

/// Where Now playing keeps the current lyric's first line and the playing row's top: this far down the pane.
const nowPlayingAnchor = 1 / 3;

/// The queue keeps the playing row's top where the lyrics keep the current line's text (see
/// [_LyricsPaneState._targetOffset]): it scrolls whenever the position in the queue changes.
class QueuePane extends StatefulWidget {
  const QueuePane({super.key});
  @override
  State<QueuePane> createState() => _QueuePaneState();
}

class _QueuePaneState extends State<QueuePane> {
  static const rowExtent = 72.0;

  /// Made at the first layout, so it starts at the playing row: the first frame lays out the rows on screen and not the
  /// top of the queue as well.
  ScrollController? _scroll;
  ScrollController get scroll => _scroll!;
  double _viewportH = 0;
  int _lastPos = -1;

  /// Space between rows: the highlight starts this far into a row.
  static const rowGap = 2.0;

  /// Padding above the rows: row 0's highlight starts at the anchor, so every row can be brought there, as every lyric.
  double get _padTop => _viewportH * nowPlayingAnchor - rowGap;

  /// The offset that puts row [i]'s highlight top at the anchor, like the current lyric's text.
  double _offsetFor(int i) => i * rowExtent;

  @override
  void initState() {
    super.initState();
    app.player.addListener(_onPlayer);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToCurrent(jump: true),
    );
  }

  @override
  void dispose() {
    app.player.removeListener(_onPlayer);
    _scroll?.dispose();
    super.dispose();
  }

  /// The queue as last built. The pane is a const widget, so it is not rebuilt with Now playing: it rebuilds itself when
  /// a song is removed, moved or added, or another one plays (a removed row stayed until something else redrew it).
  List<Track> _built = const [];
  int _builtPos = -1;

  void _onPlayer() {
    final q = app.player.q;
    if (q.pos != _builtPos || !listEquals(q.items, _built)) setState(() {});
    if (q.pos != _lastPos) _scrollToCurrent();
  }

  void _scrollToCurrent({bool jump = false}) {
    _lastPos = app.player.q.pos;
    if (!mounted || _scroll == null || !scroll.hasClients || _lastPos < 0) {
      return;
    }
    final target = _offsetFor(_lastPos)
        .clamp(0.0, scroll.position.maxScrollExtent);
    if (jump) {
      scroll.jumpTo(target);
    } else {
      scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = app.player;
    final cs = Theme.of(context).colorScheme;
    _built = List.of(p.q.items);
    _builtPos = p.q.pos;
    if (p.q.items.isEmpty) {
      return EmptyState(Icons.queue_music, tr('empty.queue'));
    }
    // Room for the widest number in this font, so the covers line up from row 9 to row 10 (and from 99 to 100).
    final numStyle = TextStyle(
      fontSize: 12,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final measure = TextPainter(
      text: TextSpan(
        text: '${p.q.items.length}',
        style: DefaultTextStyle.of(context).style.merge(numStyle),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final numWidth = measure.width.ceilToDouble() + 1;
    measure.dispose();
    return LayoutBuilder(
      builder: (context, box) {
        final h = box.maxHeight;
        if (h != _viewportH) {
          final resized = _scroll != null;
          _viewportH = h;
          _scroll ??= ScrollController(
            initialScrollOffset: _offsetFor(math.max(0, p.q.pos)),
          );
          if (resized) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _scrollToCurrent(jump: true),
            );
          }
        }
        return Stack(
          children: [
            Positioned.fill(
              child: _FadeUnder(
                width: _ClearQueue.widthIn(context),
                child: EdgeFade(
                  child: _list(context, p, cs, numStyle, numWidth),
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: _ClearQueue.right,
              child: _ClearQueue(onPressed: p.clearQueue),
            ),
          ],
        );
      },
    );
  }

  Widget _list(
    BuildContext context,
    PlayerController p,
    ColorScheme cs,
    TextStyle numStyle,
    double numWidth,
  ) => ReorderableListView.builder(
    scrollController: scroll,
    padding: EdgeInsets.only(
      top: _padTop,
      bottom: _LyricsPaneState.padBottom(_viewportH),
    ),
    itemExtent: rowExtent,
    buildDefaultDragHandles: false,
    itemCount: p.q.items.length,
    onReorderItem: p.move,
    itemBuilder: (c, i) {
      final t = p.q.items[i];
      final cur = i == p.q.pos;
      final fg = cur ? cs.onSecondaryContainer : cs.onSurface;
      final dim = cur
          ? cs.onSecondaryContainer.withValues(alpha: .75)
          : cs.onSurfaceVariant;
      // A lean row (no ListTile / IconButton): a queue of hundreds is built in one go when the tab opens.
      return Padding(
        key: ValueKey('${t.path}#$i'),
        padding: const EdgeInsets.symmetric(vertical: rowGap),
        child: Material(
          color: cur ? cs.secondaryContainer : Colors.transparent,
          shape: Shapes.rect(Shapes.lgPlus),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => p.playIndex(i),
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: Icon(Icons.drag_indicator, size: 18, color: dim),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: numWidth,
                    child: Text(
                      '${i + 1}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      style: numStyle.copyWith(
                        color: dim,
                        fontWeight: cur ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  CoverArt(t, size: 44, radius: Shapes.md),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: fg,
                          ),
                        ),
                        Text(
                          t.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: dim),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    fmtTime(t.duration),
                    style: TextStyle(fontSize: 12, color: dim),
                  ),
                  Tooltip(
                    message: tr('common.delete'),
                    child: InkResponse(
                      radius: 18,
                      onTap: () => p.removeAt(i),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Icon(Icons.close, size: 18, color: dim),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// "Clear queue" over the top-right corner of the queue: no background of its own; the rows fade out under it.
class _ClearQueue extends StatelessWidget {
  const _ClearQueue({required this.onPressed});
  final VoidCallback onPressed;

  static const right = 8.0, height = 40.0;

  /// The button's width: a TextButton's label plus its 12 px each side.
  static double widthIn(BuildContext context) {
    final tp = TextPainter(
      text: TextSpan(
        text: tr('np.clearQueue'),
        style: Theme.of(context).textTheme.labelLarge,
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final w = tp.width + 24;
    tp.dispose();
    return w;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: TextButton(onPressed: onPressed, child: Text(tr('np.clearQueue'))),
  );
}

/// Fades [child] out in a soft oval centered under the [_ClearQueue] button (as gradually as the edges), so the button
/// stays readable over the rows without a background.
class _FadeUnder extends StatelessWidget {
  const _FadeUnder({required this.width, required this.child});
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) {
      final c = Offset(
        r.width - _ClearQueue.right - width / 2,
        _ClearQueue.height / 2,
      );
      // an oval: the button's half-height plus room to fade, stretched to its width
      final ry = _ClearQueue.height / 2 + 36, rx = width / 2 + 48;
      final m = Matrix4.identity()
        ..translateByDouble(c.dx, c.dy, 0, 1)
        ..scaleByDouble(rx / ry, 1, 1, 1)
        ..translateByDouble(-c.dx, -c.dy, 0, 1);
      final ease = EdgeFade._ease;
      return ui.Gradient.radial(
        c,
        ry,
        [for (final a in ease) Color.fromRGBO(255, 255, 255, a)],
        [
          for (var i = 0; i < ease.length; i++)
            .35 + .65 * i / (ease.length - 1),
        ],
        TileMode.clamp,
        m.storage,
      );
    },
    child: child,
  );
}

// Material 3 Expressive for Harmony: spring motion, the shape scale, emphasized type, the component themes and the
// signature components (connected button group, morphing play button, wavy seek bar, segmented lists, loading shape).
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'ui_font.dart';

export '../core/palette.dart' show expressiveScheme;

// ───────────── shapes ─────────────

/// The expressive corner scale (dp).
abstract final class Shapes {
  static const double xs = 4,
      sm = 8,
      md = 12,
      lg = 16,
      lgPlus = 20,
      xl = 28,
      xlPlus = 32,
      xxl = 48,
      full = 999;
  static BorderRadius r(double v) => BorderRadius.circular(v);
  static RoundedRectangleBorder rect(double v) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(v));
}

// ───────────── motion ─────────────

/// The step response of a damped spring (mass 1), as an animation curve. [damping] is the damping ratio: spatial springs
/// (< 1) overshoot a little, effect springs (1) never do. The curve is stretched so it has settled when t reaches 1.
class SpringCurve extends Curve {
  SpringCurve({required this.stiffness, required this.damping}) {
    var last = 0.0;
    for (var s = 0.0; s < 3; s += 1 / 240) {
      if ((1 - _at(s)).abs() > .004) last = s;
    }
    _settle = last + 1 / 240;
  }
  final double stiffness, damping;
  late final double _settle;

  /// How long the spring takes to come to rest.
  Duration get duration => Duration(microseconds: (_settle * 1e6).round());

  double _at(double s) {
    final w0 = math.sqrt(stiffness);
    if (damping >= 1) return 1 - math.exp(-w0 * s) * (1 + w0 * s);
    final wd = w0 * math.sqrt(1 - damping * damping);
    return 1 -
        math.exp(-damping * w0 * s) *
            (math.cos(wd * s) + damping * w0 / wd * math.sin(wd * s));
  }

  @override
  double transformInternal(double t) => _at(t * _settle);
}

/// Material 3 Expressive motion tokens. Spatial springs move things (size, position, shape); effect springs fade and
/// recolor and never overshoot.
abstract final class Motion {
  static final fastSpatial = SpringCurve(stiffness: 800, damping: .6);
  static final spatial = SpringCurve(stiffness: 380, damping: .8);
  static final slowSpatial = SpringCurve(stiffness: 200, damping: .8);
  static final fastEffects = SpringCurve(stiffness: 3800, damping: 1);
  static final effects = SpringCurve(stiffness: 1600, damping: 1);
  static final slowEffects = SpringCurve(stiffness: 800, damping: 1);
}

/// Animation controller that runs with a spring (use with [AnimatedBuilder] / transitions).
CurvedAnimation springAnimation(AnimationController c, SpringCurve s) =>
    CurvedAnimation(parent: c, curve: s, reverseCurve: s.flipped);

// ───────────── type ─────────────

/// Expressive type: the same scale with emphasized (heavier) weights.
TextTheme emphasizedText(TextTheme t) {
  TextStyle? w(TextStyle? s, FontWeight fw, [double? ls]) =>
      s?.copyWith(fontWeight: fw, letterSpacing: ls ?? s.letterSpacing);
  return t.copyWith(
    displayLarge: w(t.displayLarge, FontWeight.w700, -1),
    displayMedium: w(t.displayMedium, FontWeight.w700, -.5),
    displaySmall: w(t.displaySmall, FontWeight.w700, -.25),
    headlineLarge: w(t.headlineLarge, FontWeight.w700, -.25),
    headlineMedium: w(t.headlineMedium, FontWeight.w700),
    headlineSmall: w(t.headlineSmall, FontWeight.w600),
    titleLarge: w(t.titleLarge, FontWeight.w600),
    titleMedium: w(t.titleMedium, FontWeight.w600),
    titleSmall: w(t.titleSmall, FontWeight.w600),
    labelLarge: w(t.labelLarge, FontWeight.w600),
    labelMedium: w(t.labelMedium, FontWeight.w600),
    labelSmall: w(t.labelSmall, FontWeight.w600),
  );
}

// ───────────── theme ─────────────

ThemeData expressiveTheme(ColorScheme cs) {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    fontFamily: uiFontFamily,
    fontFamilyFallback: uiFontFallback,
    visualDensity: VisualDensity.standard,
  );
  final text = emphasizedText(base.textTheme);
  final press = WidgetState.pressed;

  // Buttons are pills that squash into rounded squares while pressed.
  OutlinedBorder pill(Set<WidgetState> s) =>
      s.contains(press) ? Shapes.rect(14) : const StadiumBorder();
  final shape = WidgetStateProperty.resolveWith<OutlinedBorder>(pill);
  final label = WidgetStatePropertyAll(
    text.labelLarge?.copyWith(fontSize: 14.5),
  );
  ButtonStyle button() => ButtonStyle(
    shape: shape,
    textStyle: label,
    minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
    animationDuration: const Duration(milliseconds: 200),
  );

  // Icon buttons are circles that become rounded squares when pressed or toggled on.
  final iconShape = WidgetStateProperty.resolveWith<OutlinedBorder>(
    (s) => s.contains(WidgetState.selected)
        ? Shapes.rect(14)
        : s.contains(press)
        ? Shapes.rect(12)
        : const StadiumBorder(),
  );

  return base.copyWith(
    textTheme: text,
    filledButtonTheme: FilledButtonThemeData(style: button()),
    elevatedButtonTheme: ElevatedButtonThemeData(style: button()),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button()),
    textButtonTheme: TextButtonThemeData(style: button()),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: iconShape,
        animationDuration: const Duration(milliseconds: 200),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? const Icon(Icons.check) : null,
      ),
    ),
    // The 2024 slider / progress look; Flutter deprecated the flag while it is still opt-in.
    // ignore: deprecated_member_use
    sliderTheme: const SliderThemeData(year2023: false),
    // ignore: deprecated_member_use
    progressIndicatorTheme: const ProgressIndicatorThemeData(year2023: false),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cs.surfaceContainer,
      shape: Shapes.rect(Shapes.xl),
    ),
    dialogTheme: DialogThemeData(
      shape: Shapes.rect(Shapes.xl),
      backgroundColor: cs.surfaceContainerHigh,
      titleTextStyle: text.headlineSmall?.copyWith(color: cs.onSurface),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: Shapes.rect(Shapes.lgPlus),
      color: cs.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      menuPadding: const EdgeInsets.symmetric(vertical: 8),
      labelTextStyle: WidgetStatePropertyAll(
        text.labelLarge?.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: Shapes.rect(Shapes.lg),
      backgroundColor: cs.inverseSurface,
      contentTextStyle: TextStyle(color: cs.onInverseSurface),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 600),
      decoration: BoxDecoration(
        color: cs.inverseSurface,
        borderRadius: Shapes.r(Shapes.sm),
      ),
      textStyle: text.labelMedium?.copyWith(color: cs.onInverseSurface),
    ),
    listTileTheme: ListTileThemeData(
      shape: Shapes.rect(Shapes.lg),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: cs.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: Shapes.r(Shapes.lg),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: Shapes.r(Shapes.lg),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: Shapes.r(Shapes.lg),
        borderSide: BorderSide(color: cs.primary, width: 2),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: const Radius.circular(Shapes.full),
      thickness: const WidgetStatePropertyAll(8),
      thumbColor: WidgetStatePropertyAll(
        cs.onSurfaceVariant.withValues(alpha: .45),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: cs.outlineVariant.withValues(alpha: .5),
    ),
  );
}

// ───────────── connected button group ─────────────

class GroupSegment<T> {
  const GroupSegment(this.value, this.label, {this.icon});
  final T value;
  final String label;
  final IconData? icon;
}

/// Material 3 Expressive connected button group: segments sit 2 dp apart, the outer ends are round and the inner corners
/// small; the selected segment becomes a full pill (the shape morphs with a spring).
class ConnectedButtonGroup<T> extends StatelessWidget {
  const ConnectedButtonGroup({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.height = 44,
  });
  final List<GroupSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final outer = height / 2;
    // Scales down (never up) when the space is narrower than the segments, instead of overflowing.
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            _Seg(
              on: segments[i].value == selected,
              first: i == 0,
              last: i == segments.length - 1,
              outer: outer,
              height: height,
              onColor: cs.primary,
              offColor: cs.secondaryContainer,
              onText: cs.onPrimary,
              offText: cs.onSecondaryContainer,
              style: tt.labelLarge!,
              segment: segments[i],
              onTap: () => onChanged(segments[i].value),
            ),
          ],
        ],
      ),
    );
  }
}

class _Seg<T> extends StatelessWidget {
  const _Seg({
    required this.on,
    required this.first,
    required this.last,
    required this.outer,
    required this.height,
    required this.onColor,
    required this.offColor,
    required this.onText,
    required this.offText,
    required this.style,
    required this.segment,
    required this.onTap,
  });
  final bool on, first, last;
  final double outer, height;
  final Color onColor, offColor, onText, offText;
  final TextStyle style;
  final GroupSegment<T> segment;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: on ? 1.0 : 0.0),
    duration: Motion.fastSpatial.duration,
    curve: Motion.fastSpatial,
    builder: (context, t, _) {
      final inner = lerpDouble(Shapes.sm, outer, t)!.clamp(0.0, outer);
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          left: Radius.circular(first ? outer : inner),
          right: Radius.circular(last ? outer : inner),
        ),
      );
      final c = t.clamp(0.0, 1.0);
      final fg = Color.lerp(offText, onText, c)!;
      return Material(
        color: Color.lerp(offColor, onColor, c),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        animationDuration: Duration.zero,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (segment.icon != null) ...[
                    Icon(segment.icon, size: 18, color: fg),
                    const SizedBox(width: 8),
                  ],
                  Text(segment.label, style: style.copyWith(color: fg)),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

// ───────────── play / pause ─────────────

/// The signature expressive media button: a circle while paused that morphs into a rounded square while playing, and
/// squashes when pressed.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 60,
  });
  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = widget.size;
    final enabled = widget.onPressed != null;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: widget.playing ? 1.0 : 0.0),
      duration: Motion.fastSpatial.duration,
      curve: Motion.fastSpatial,
      builder: (context, t, _) => TweenAnimationBuilder<double>(
        tween: Tween(end: _down ? 1.0 : 0.0),
        duration: Motion.fastEffects.duration,
        curve: Motion.fastEffects,
        builder: (context, press, _) {
          final radius = (lerpDouble(s / 2, s * .3, t)! * (1 - .35 * press))
              .clamp(4.0, s / 2);
          final shape = RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          );
          return Transform.scale(
            scale: 1 - .05 * press,
            child: Material(
              color: enabled ? cs.primary : cs.onSurface.withValues(alpha: .12),
              shape: shape,
              clipBehavior: Clip.antiAlias,
              animationDuration: Duration.zero,
              child: InkWell(
                customBorder: shape,
                onTap: widget.onPressed,
                onHighlightChanged: (v) => setState(() => _down = v),
                child: SizedBox(
                  width: s,
                  height: s,
                  child: Center(
                    child: AnimatedIcon(
                      icon: AnimatedIcons.play_pause,
                      progress: AlwaysStoppedAnimation(t.clamp(0.0, 1.0)),
                      size: s * .5,
                      color: enabled
                          ? cs.onPrimary
                          : cs.onSurface.withValues(alpha: .38),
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

// ───────────── slow clock ─────────────

/// Whether the window is in use (focused and not minimized). Starts watching the app's lifecycle when first listened
/// to; whatever moves only to be watched (the slow clock, the seek row's time) stands still while it is false.
class WindowInUse extends ChangeNotifier {
  AppLifecycleListener? _lifecycle;
  bool _value = true;

  bool get value => _value;

  void _watch() {
    if (_lifecycle != null) return;
    final s = WidgetsBinding.instance.lifecycleState;
    _value = s == null || s == AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (s) {
        final v = s == AppLifecycleState.resumed;
        if (v == _value) return;
        _value = v;
        notifyListeners();
      },
    );
  }

  @override
  void addListener(VoidCallback listener) {
    _watch();
    super.addListener(listener);
  }
}

final windowInUse = WindowInUse();

/// One 24 fps timer for the slow, endless animations (the travelling seek wave, the drifting Now playing background).
/// They move about a pixel a step, so this looks nearly the same as every frame; but each step redraws the whole
/// window (Impeller keeps no cached pictures between frames), and at the display's rate they kept the GPU busy for as
/// long as a song played or Now playing was open. Sharing one timer puts their steps into the same frames. Runs only
/// while something listens, and stops while the window is out of use ([windowInUse]): [elapsed] stands still
/// meanwhile, so nothing jumps when it comes back.
class SlowClock extends ChangeNotifier {
  static const step = Duration(milliseconds: 42);
  Timer? _timer;
  final _clock = Stopwatch();
  bool _watching = false;

  /// Steps taken so far.
  int tick = 0;

  /// The window is focused (as far as this clock knows: it starts watching when first listened to).
  bool get inUse => windowInUse.value;

  /// Time the clock has run.
  Duration get elapsed => _clock.elapsed;

  void _sync() {
    final run = hasListeners && inUse;
    if (run && _timer == null) {
      _clock.start();
      _timer = Timer.periodic(step, (_) {
        tick++;
        notifyListeners();
      });
    } else if (!run && _timer != null) {
      _timer!.cancel();
      _timer = null;
      _clock.stop();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (!_watching) {
      _watching = true;
      windowInUse.addListener(_sync);
    }
    _sync();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    _sync();
  }
}

final slowClock = SlowClock();

// ───────────── wavy seek bar ─────────────

/// Tests set this so the seek wave does not travel (a running ticker keeps `pumpAndSettle` from ever finishing).
bool debugStaticWave = false;

/// Expressive progress slider: the played part is a travelling wave while the track plays and flattens when it pauses;
/// the handle is a rounded bar with a gap on both sides. Only the painter repaints per frame.
class WavySlider extends StatefulWidget {
  const WavySlider({
    super.key,
    required this.value,
    required this.max,
    required this.playing,
    this.advance = 0,
    this.onChanged,
    this.onChangeEnd,
  });
  final double value, max;
  final bool playing;

  /// How far [value] moves per second while playing (the position is reported about once a second): the bar keeps
  /// moving in between on the wave's own steps, without a frame of its own.
  final double advance;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  @override
  State<WavySlider> createState() => _WavySliderState();
}

class _WavySliderState extends State<WavySlider>
    with SingleTickerProviderStateMixin {
  static const _speed = 26.0; // px/s the wave travels
  late final Ticker _ticker = createTicker(_frame);
  final _repaint = _Repaint();
  Duration _last = Duration.zero;
  double phase = 0, amp = 0, press = 0;
  bool _dragging = false;
  double? _dragValue;

  bool _reduce = false; // the system asks for less motion
  bool _shown = true; // TickerMode: false while covered (behind Now playing)
  bool get _still => debugStaticWave || _reduce;

  /// The travelling wave moves with [slowClock], not every frame; the ticker only runs the short ease in/out and press
  /// animations.
  bool _travelling = false;
  Duration _travelLast = Duration.zero;

  Duration _valueAt = Duration.zero;

  /// [WavySlider.value], moved on by the time since it was reported while the wave travels (at most 2 s worth).
  double get fraction {
    final w = widget;
    if (w.max <= 0) return 0;
    var v = w.value;
    if (_travelling && !_dragging && w.advance > 0) {
      final s = (slowClock.elapsed - _valueAt).inMicroseconds / 1e6;
      v += w.advance * s.clamp(0.0, 2.0);
    }
    return (v / w.max).clamp(0.0, 1.0);
  }

  void _travelStep() {
    final now = slowClock.elapsed;
    phase += (now - _travelLast).inMicroseconds / 1e6 * _speed;
    _travelLast = now;
    _repaint.poke();
  }

  /// The wave is shown while the track plays; it travels unless motion is reduced.
  bool get _waving => widget.playing && !_dragging && widget.onChanged != null;
  bool get _travel => _waving && !_still;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _shown = TickerMode.valuesOf(context).enabled;
    _kick();
  }

  @override
  void initState() {
    super.initState();
    _valueAt = slowClock.elapsed;
    _kick();
  }

  @override
  void didUpdateWidget(WavySlider old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _valueAt = slowClock.elapsed;
    _kick();
    _repaint.poke(); // the value moved
  }

  void _kick() {
    final settled =
        amp == (_waving ? 1.0 : 0.0) && press == (_dragging ? 1.0 : 0.0);
    if (!_ticker.isActive && !settled) {
      _last = Duration.zero;
      _ticker.start();
    }
    final travel = _travel && _shown;
    if (travel && !_travelling) {
      _travelling = true;
      _travelLast = _valueAt = slowClock.elapsed;
      slowClock.addListener(_travelStep);
    } else if (!travel && _travelling) {
      _travelling = false;
      slowClock.removeListener(_travelStep);
    }
  }

  void _frame(Duration now) {
    final dt = _last == Duration.zero
        ? 0.016
        : (now - _last).inMicroseconds / 1e6;
    _last = now;
    final ampTarget = _waving ? 1.0 : 0.0, pressTarget = _dragging ? 1.0 : 0.0;
    final k = 1 - math.exp(-dt / .09);
    amp += (ampTarget - amp) * k;
    press += (pressTarget - press) * k;
    if ((amp - ampTarget).abs() < .003) amp = ampTarget;
    if ((press - pressTarget).abs() < .003) press = pressTarget;
    _repaint.poke();
    if (amp == ampTarget && press == pressTarget) _ticker.stop();
  }

  @override
  void dispose() {
    if (_travelling) slowClock.removeListener(_travelStep);
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  double _toValue(double dx, double w) => (dx / w).clamp(0.0, 1.0) * widget.max;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = widget.onChanged != null && widget.max > 0;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return Semantics(
          slider: true,
          enabled: enabled,
          value:
              '${(widget.value / (widget.max <= 0 ? 1 : widget.max) * 100).round()}%',
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: !enabled
                  ? null
                  : (d) {
                      final v = _toValue(d.localPosition.dx, w);
                      widget.onChanged!(v);
                      widget.onChangeEnd?.call(v);
                    },
              onHorizontalDragStart: !enabled
                  ? null
                  : (d) {
                      _dragging = true;
                      _kick();
                      _dragValue = _toValue(d.localPosition.dx, w);
                      widget.onChanged!(_dragValue!);
                    },
              onHorizontalDragUpdate: !enabled
                  ? null
                  : (d) {
                      _dragValue = _toValue(d.localPosition.dx, w);
                      widget.onChanged!(_dragValue!);
                    },
              onHorizontalDragEnd: !enabled
                  ? null
                  : (_) {
                      _dragging = false;
                      _kick();
                      widget.onChangeEnd?.call(_dragValue ?? widget.value);
                      _dragValue = null;
                    },
              child: SizedBox(
                height: 32,
                width: double.infinity,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _WavyPainter(
                      state: this,
                      repaint: _repaint,
                      fraction: fraction,
                      active: enabled
                          ? cs.primary
                          : cs.onSurface.withValues(alpha: .38),
                      inactive: cs.onSurface.withValues(alpha: .24),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Repaint extends ChangeNotifier {
  void poke() => notifyListeners();
}

class _WavyPainter extends CustomPainter {
  _WavyPainter({
    required this.state,
    required Listenable repaint,
    required this.fraction,
    required this.active,
    required this.inactive,
  }) : super(repaint: repaint);
  final _WavySliderState state;
  final double fraction;
  final Color active, inactive;

  static const _stroke = 4.0, _wave = 34.0, _amp = 3.0, _gap = 6.0;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final hw = lerpDouble(
      4,
      2.5,
      state.press,
    )!; // handle width narrows while dragging
    final hx = state.fraction * (size.width - hw) + hw / 2;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _stroke;

    // played part: a wave of amplitude A that travels to the right
    final end = hx - hw / 2 - _gap;
    if (end > _stroke) {
      final a = _amp * state.amp;
      final path = Path()..moveTo(_stroke / 2, cy);
      if (a < .05) {
        path.lineTo(end, cy);
      } else {
        final k = 2 * math.pi / _wave;
        for (var x = _stroke / 2; x < end; x += 2) {
          path.lineTo(x, cy + a * math.sin(k * (x - state.phase)));
        }
        path.lineTo(end, cy + a * math.sin(k * (end - state.phase)));
      }
      canvas.drawPath(path, line..color = active);
    }
    // the rest: a straight, quiet line
    final start = hx + hw / 2 + _gap;
    if (start < size.width - _stroke) {
      canvas.drawLine(
        Offset(start, cy),
        Offset(size.width - _stroke / 2, cy),
        line..color = inactive,
      );
    }
    // handle
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(hx, cy), width: hw, height: 20),
        Radius.circular(hw / 2),
      ),
      Paint()..color = active,
    );
  }

  @override
  bool shouldRepaint(_WavyPainter o) =>
      o.fraction != fraction || o.active != active || o.inactive != inactive;
}

// ───────────── segmented list ─────────────

/// Items stacked 2 dp apart; the first and last get large outer corners, the ones in between small ones (Material 3
/// Expressive "segmented list"). Children paint their own content on the tinted surface (ListTile, SwitchListTile…).
class SegmentedList extends StatelessWidget {
  const SegmentedList({super.key, required this.children, this.color});
  final List<Widget> children;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fill = color ?? Theme.of(context).colorScheme.surfaceContainer;
    final n = children.length;
    return Column(
      children: [
        for (var i = 0; i < n; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 2),
            child: Material(
              color: fill,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(i == 0 ? Shapes.xl : Shapes.xs + 1),
                  bottom: Radius.circular(
                    i == n - 1 ? Shapes.xl : Shapes.xs + 1,
                  ),
                ),
              ),
              child: SizedBox(width: double.infinity, child: children[i]),
            ),
          ),
      ],
    );
  }
}

// ───────────── loading shape ─────────────

/// Expressive loading indicator: a solid shape that rotates and morphs through a few polygons and flowers.
class LoadingShape extends StatefulWidget {
  const LoadingShape({super.key, this.size = 40, this.color});
  final double size;
  final Color? color;
  @override
  State<LoadingShape> createState() => _LoadingShapeState();
}

class _LoadingShapeState extends State<LoadingShape>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4200),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return Semantics(
      label: 'Loading',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _LoadingPainter(_c, color),
        ),
      ),
    );
  }
}

class _LoadingPainter extends CustomPainter {
  _LoadingPainter(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  // (lobes, depth) – 0 lobes is a circle
  static const _shapes = [
    (0, 0.0),
    (5, .16),
    (4, .2),
    (7, .1),
    (3, .22),
    (6, .13),
  ];

  static double _r(int i, double th) {
    final (n, d) = _shapes[i % _shapes.length];
    return n == 0 ? 1.0 : 1 - d + d * math.cos(n * th);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final x = t.value * _shapes.length;
    final i = x.floor();
    // hold each shape for a moment, then morph with a spring-like ease
    final u = ((x - i - .35) / .65).clamp(0.0, 1.0);
    final e = Motion.spatial.transform(u);
    final c = size.center(Offset.zero);
    final R = size.shortestSide / 2 * .92;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(t.value * 2 * math.pi * 1.5);
    final path = Path();
    const steps = 72;
    for (var k = 0; k <= steps; k++) {
      final th = k / steps * 2 * math.pi;
      final r = R * lerpDouble(_r(i, th), _r(i + 1, th), e)!;
      final p = Offset(r * math.cos(th), r * math.sin(th));
      k == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path..close(), Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LoadingPainter o) => o.color != color;
}

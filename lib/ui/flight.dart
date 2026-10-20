import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../core/models.dart';
import 'expressive.dart';
import 'widgets.dart';

/// True while the cover/title/artist "fly" between the play bar and Now playing: the real widgets hide themselves.
final flightActive = ValueNotifier<bool>(false);

final _probes = <String, BuildContext>{};

/// Registers its child's position under [slot] so the shell can measure where it is.
/// (A registry instead of GlobalKeys: during a track change two copies of the same slot briefly exist.)
class Probe extends StatefulWidget {
  const Probe(this.slot, {super.key, required this.child});
  final String slot;
  final Widget child;
  @override
  State<Probe> createState() => _ProbeState();
}

class _ProbeState extends State<Probe> {
  @override
  Widget build(BuildContext context) {
    _probes[widget.slot] = context;
    return widget.child;
  }

  @override
  void dispose() {
    if (identical(_probes[widget.slot], context)) _probes.remove(widget.slot);
    super.dispose();
  }
}

class FlightHide extends StatelessWidget {
  const FlightHide({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: flightActive,
    builder: (c, active, child) =>
        Opacity(opacity: active ? 0 : 1, child: child),
    child: child,
  );
}

class FlightRects {
  const FlightRects(this.cover, this.title, this.sub);
  final Rect cover, title, sub;
}

/// Where the three flying pieces are, in coordinates of [space] (the shell's stack). Null if any is unavailable.
FlightRects? measureFlight(
  RenderBox space,
  String cover,
  String title,
  String sub,
) {
  Rect? r(String slot) {
    final c = _probes[slot];
    if (c == null || !c.mounted) return null;
    final ro = c.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    final tl = space.globalToLocal(ro.localToGlobal(Offset.zero));
    return tl & ro.size;
  }

  final a = r(cover), b = r(title), c = r(sub);
  return a == null || b == null || c == null ? null : FlightRects(a, b, c);
}

/// Draws cover, title bubble and artist bubble interpolating from [from] to [to].
class FlightOverlay extends StatelessWidget {
  const FlightOverlay({
    super.key,
    required this.animation,
    required this.from,
    required this.to,
    required this.track,
    required this.fromScheme,
    required this.toScheme,
    required this.fromTitleSize,
    required this.toTitleSize,
    required this.fromSubSize,
    required this.toSubSize,
    required this.fromRadius,
    required this.toRadius,
  });
  final Animation<double> animation;
  final FlightRects from, to;
  final Track track;
  final ColorScheme fromScheme, toScheme;
  final double fromTitleSize, toTitleSize, fromSubSize, toSubSize;
  final double fromRadius, toRadius;

  @override
  Widget build(BuildContext context) {
    // The pieces are laid out once and only scaled on the way: a cover drawn at every in-between size decoded the image
    // again at each size bucket it crossed (a pop mid-flight), and text laid out at every in-between font size re-shaped
    // and re-snapped its glyphs each frame (a wobble). The cover is decoded at the bigger end, which Now playing already
    // has cached; the text at the size it lands at, so it ends crisp.
    final coverSize = from.cover.width > to.cover.width
        ? from.cover.width
        : to.cover.width;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final e = Motion.spatial.transform(animation.value);
          final cover = Rect.lerp(from.cover, to.cover, e)!;
          final title = Rect.lerp(from.title, to.title, e)!;
          final sub = Rect.lerp(from.sub, to.sub, e)!;
          Color mix(Color a, Color b) => Color.lerp(a, b, e)!;
          Widget pill(
            Rect r,
            String text,
            double size,
            double layoutSize,
            FontWeight w,
            Color fg,
            Color bg,
          ) {
            final k = size / layoutSize;
            return Positioned.fromRect(
              rect: r,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(Shapes.full),
                ),
                child: ClipRect(
                  child: Center(
                    child: Transform.scale(
                      scale: k,
                      child: OverflowBox(
                        minWidth: 0,
                        maxWidth: k > 0 ? r.width / k : r.width,
                        minHeight: 0,
                        maxHeight: double.infinity,
                        child: Text(
                          text,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                          style: TextStyle(
                            fontSize: layoutSize,
                            fontWeight: w,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          final bg = mix(
            fromScheme.onSurface.withValues(alpha: .10),
            toScheme.onSurface.withValues(alpha: .10),
          );
          final radius = lerpDouble(fromRadius, toRadius, e)!;
          return Stack(
            children: [
              Positioned.fromRect(
                rect: cover,
                child: FittedBox(
                  fit: BoxFit.fill,
                  child: CoverArt(
                    track,
                    size: coverSize,
                    radius: cover.width > 0
                        ? radius * coverSize / cover.width
                        : radius,
                  ),
                ),
              ),
              pill(
                title,
                track.title,
                lerpDouble(fromTitleSize, toTitleSize, e)!,
                toTitleSize,
                FontWeight.w800,
                mix(fromScheme.onSurface, toScheme.onSurface),
                bg,
              ),
              pill(
                sub,
                '${track.artists.join(', ')} • ${track.album}',
                lerpDouble(fromSubSize, toSubSize, e)!,
                toSubSize,
                FontWeight.w400,
                mix(fromScheme.onSurfaceVariant, toScheme.onSurfaceVariant),
                bg,
              ),
            ],
          );
        },
      ),
    );
  }
}

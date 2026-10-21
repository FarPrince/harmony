import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart' show Typography;
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'ui_font.dart';

/// The first time the engine lays out text in a font weight (or family) it asks fontconfig, which sorts every installed
/// font, once for Material's family and once for each of its fallbacks: about 50 ms per weight on a desktop with ~800
/// fonts, on the UI thread. Doing that while Now playing opens put a visible hitch into the animation, so every weight the
/// app uses is resolved ahead of time: the ones the first screen shows while the library loads, the rest after the first
/// frame.
///
/// It has to be the app's own styles: Material text asks for "Roboto" (plus a fallback list), which is a different font
/// request than the engine's default family.
TextStyle _weight(FontWeight w) =>
    Typography.material2021(platform: defaultTargetPlatform).black.bodyMedium!
        .copyWith(
          fontWeight: w,
          fontFamily: uiFontFamily,
          fontFamilyFallback: uiFontFallback,
        );

/// What the first screen lays out anyway: resolving it early only moves the cost to where the UI thread would wait.
void warmUpFirstScreenFonts() {
  for (final w in const [
    FontWeight.w400,
    FontWeight.w500,
    FontWeight.w600,
    FontWeight.w700,
  ]) {
    _layout(_weight(w));
  }
}

final _later = [
  _weight(FontWeight.w800), // Now playing
  const TextStyle(fontFamily: 'monospace'), // lyrics editor, shortcut list
];

/// After the first frame: one font per quiet moment (no animation running), so this never lands in one.
///
/// Not `scheduleTask(…, Priority.idle)`: while a task waits for animations to end, the scheduler re-posts itself with
/// `Timer.run` on every event-loop turn, so an animation that never stops (Now playing) pinned the UI thread at 100%.
void scheduleFontWarmUp() {
  Timer.periodic(const Duration(milliseconds: 250), (t) {
    if (_later.isEmpty) {
      t.cancel();
    } else if (SchedulerBinding.instance.transientCallbackCount == 0) {
      _layout(_later.removeAt(0));
    }
  });
}

/// Resolves whatever is still left, right now (before an animation that must not stall).
void warmUpFonts() {
  while (_later.isNotEmpty) {
    _layout(_later.removeAt(0));
  }
}

void _layout(TextStyle style) {
  TextPainter(
      text: TextSpan(text: 'Aa • · ▲ → …', style: style),
      textDirection: TextDirection.ltr,
    )
    ..layout()
    ..dispose();
}

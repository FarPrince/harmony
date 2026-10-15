import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart' show Typography;
import 'package:flutter/painting.dart';

/// The first time the engine lays out text in a font weight (or family) it asks fontconfig, which sorts every installed
/// font: about 9 ms each on the UI thread. Doing that while Now playing opens put a visible hitch into the animation, so
/// all the weights the app uses are resolved once, up front, before the first frame.
///
/// It has to be the app's own styles: Material text asks for "Roboto" (plus a fallback list), which is a different font
/// request than the engine's default family.
void warmUpFonts() {
  final base = Typography.material2021(platform: defaultTargetPlatform)
      .black
      .bodyMedium!;
  for (final w in FontWeight.values) {
    _layout(base.copyWith(fontWeight: w));
  }
  _layout(
    const TextStyle(fontFamily: 'monospace'),
  ); // lyrics editor, shortcut list
}

void _layout(TextStyle style) {
  TextPainter(
      text: TextSpan(text: 'Aa • · ▲ → …', style: style),
      textDirection: TextDirection.ltr,
    )
    ..layout()
    ..dispose();
}

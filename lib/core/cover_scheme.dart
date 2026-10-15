import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart' show Brightness, Color, ColorScheme;
import 'package:material_color_utilities/material_color_utilities.dart'
    show QuantizerCelebi, Score;

import 'palette.dart';

/// The dominant color of a cover and the light and dark expressive schemes grown from it.
typedef CoverPalette = ({Color seed, ColorScheme light, ColorScheme dark});

/// Everything is computed on a background isolate.
///
/// `ColorScheme.fromImageProvider` quantizes the image on the UI isolate, twice (light and dark): 10–40 ms in which
/// no frame can be drawn, on every track change; building the schemes costs a few more. Here only the decode of a 64 px
/// thumbnail touches the UI isolate (and that runs on the engine's decoder threads).
Future<CoverPalette?> coverPalette(File cover) async {
  try {
    final codec = await ui.instantiateImageCodec(
      await cover.readAsBytes(),
      targetWidth: 64,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData();
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    return await compute(
      _palette,
      data.buffer.asUint32List().toList(growable: false),
    );
  } catch (_) {
    return null;
  }
}

/// Pixels arrive as 0xAABBGGRR (raw RGBA bytes read as little-endian ints).
Future<CoverPalette?> _palette(List<int> abgr) async {
  final result = await QuantizerCelebi().quantize(abgr, 128);
  final colors = result.colorToCount.map((k, v) => MapEntry(_argb(k), v));
  if (colors.isEmpty) return null;
  final seed = Color(Score.score(colors, desired: 1).first);
  return (
    seed: seed,
    light: expressiveScheme(seed, Brightness.light),
    dark: expressiveScheme(seed, Brightness.dark),
  );
}

int _argb(int abgr) =>
    (abgr & 0xFF00FF00) | ((abgr & 0xFF) << 16) | ((abgr >> 16) & 0xFF);

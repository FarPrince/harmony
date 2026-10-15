import 'package:flutter/material.dart'
    show Brightness, Color, ColorScheme, DynamicSchemeVariant;

/// Material 3 Expressive palette around [seed]. The expressive variant turns the primary hue by 240°, which would make
/// the accent you picked (or the color of the cover) come out as a different color. So: the primary roles are the
/// seed's own vivid tones, the neutrals the calm tonal-spot ones, and only secondary and tertiary use the expressive
/// variant's bold contrasting hues.
ColorScheme expressiveScheme(Color seed, Brightness b) {
  ColorScheme of(DynamicSchemeVariant v) => ColorScheme.fromSeed(
    seedColor: seed,
    brightness: b,
    dynamicSchemeVariant: v,
  );
  final calm = of(DynamicSchemeVariant.tonalSpot);
  final vivid = of(DynamicSchemeVariant.vibrant);
  final bold = of(DynamicSchemeVariant.expressive);
  return calm.copyWith(
    primary: vivid.primary,
    onPrimary: vivid.onPrimary,
    primaryContainer: vivid.primaryContainer,
    onPrimaryContainer: vivid.onPrimaryContainer,
    primaryFixed: vivid.primaryFixed,
    primaryFixedDim: vivid.primaryFixedDim,
    onPrimaryFixed: vivid.onPrimaryFixed,
    onPrimaryFixedVariant: vivid.onPrimaryFixedVariant,
    inversePrimary: vivid.inversePrimary,
    surfaceTint: vivid.primary,
    secondary: bold.secondary,
    onSecondary: bold.onSecondary,
    secondaryContainer: bold.secondaryContainer,
    onSecondaryContainer: bold.onSecondaryContainer,
    secondaryFixed: bold.secondaryFixed,
    secondaryFixedDim: bold.secondaryFixedDim,
    onSecondaryFixed: bold.onSecondaryFixed,
    onSecondaryFixedVariant: bold.onSecondaryFixedVariant,
    tertiary: bold.tertiary,
    onTertiary: bold.onTertiary,
    tertiaryContainer: bold.tertiaryContainer,
    onTertiaryContainer: bold.onTertiaryContainer,
    tertiaryFixed: bold.tertiaryFixed,
    tertiaryFixedDim: bold.tertiaryFixedDim,
    onTertiaryFixed: bold.onTertiaryFixed,
    onTertiaryFixedVariant: bold.onTertiaryFixedVariant,
  );
}

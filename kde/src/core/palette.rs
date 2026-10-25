// Material 3 Expressive colors around a seed (lib/core/palette.dart): the primary roles are the seed's own vivid
// tones, the neutrals the calm tonal-spot ones, and secondary and tertiary the expressive variant's contrasting hues.
use material_colors::color::Rgb;
use material_colors::dynamic_color::{DynamicScheme, Variant};
use material_colors::quantize::{Quantizer, QuantizerCelebi};
use material_colors::score::Score;

pub type Scheme = Vec<(&'static str, u32)>;

fn argb(c: Rgb) -> u32 {
    0xFF00_0000 | (c.red as u32) << 16 | (c.green as u32) << 8 | c.blue as u32
}

pub fn expressive_scheme(seed: u32, dark: bool) -> Scheme {
    let rgb = Rgb::from_u32(seed & 0xFF_FFFF);
    let calm = DynamicScheme::by_variant(rgb, &Variant::TonalSpot, dark, None);
    let vivid = DynamicScheme::by_variant(rgb, &Variant::Vibrant, dark, None);
    let bold = DynamicScheme::by_variant(rgb, &Variant::Expressive, dark, None);
    vec![
        ("primary", argb(vivid.primary())),
        ("onPrimary", argb(vivid.on_primary())),
        ("primaryContainer", argb(vivid.primary_container())),
        ("onPrimaryContainer", argb(vivid.on_primary_container())),
        ("inversePrimary", argb(vivid.inverse_primary())),
        ("secondary", argb(bold.secondary())),
        ("onSecondary", argb(bold.on_secondary())),
        ("secondaryContainer", argb(bold.secondary_container())),
        ("onSecondaryContainer", argb(bold.on_secondary_container())),
        ("tertiary", argb(bold.tertiary())),
        ("onTertiary", argb(bold.on_tertiary())),
        ("tertiaryContainer", argb(bold.tertiary_container())),
        ("onTertiaryContainer", argb(bold.on_tertiary_container())),
        ("error", argb(calm.error())),
        ("onError", argb(calm.on_error())),
        ("errorContainer", argb(calm.error_container())),
        ("onErrorContainer", argb(calm.on_error_container())),
        ("surface", argb(calm.surface())),
        ("onSurface", argb(calm.on_surface())),
        ("onSurfaceVariant", argb(calm.on_surface_variant())),
        (
            "surfaceContainerLowest",
            argb(calm.surface_container_lowest()),
        ),
        ("surfaceContainerLow", argb(calm.surface_container_low())),
        ("surfaceContainer", argb(calm.surface_container())),
        ("surfaceContainerHigh", argb(calm.surface_container_high())),
        (
            "surfaceContainerHighest",
            argb(calm.surface_container_highest()),
        ),
        ("inverseSurface", argb(calm.inverse_surface())),
        ("onInverseSurface", argb(calm.inverse_on_surface())),
        ("outline", argb(calm.outline())),
        ("outlineVariant", argb(calm.outline_variant())),
        ("shadow", argb(calm.shadow())),
        ("scrim", argb(calm.scrim())),
    ]
}

/// The dominant color of a cover: decoded at 64 px wide, quantized and scored like material_color_utilities does.
pub fn cover_seed(path: &str) -> Option<u32> {
    let img = image::ImageReader::open(path)
        .ok()?
        .with_guessed_format()
        .ok()?
        .decode()
        .ok()?;
    let small = img.thumbnail(64, 64).to_rgba8();
    let pixels: Vec<Rgb> = small
        .pixels()
        .filter(|p| p.0[3] == 255)
        .map(|p| Rgb::new(p.0[0], p.0[1], p.0[2]))
        .collect();
    if pixels.is_empty() {
        return None;
    }
    let result = QuantizerCelebi::quantize(&pixels, 128);
    if result.color_to_count.is_empty() {
        return None;
    }
    Score::score(&result.color_to_count, Some(1), None, None)
        .first()
        .map(|&c| argb(c))
}

/// AccentColor=r,g,b in ~/.config/kdeglobals (Plasma 6), for when the portal cannot be asked.
pub fn kdeglobals_accent() -> Option<u32> {
    let home = std::env::var("HOME").ok()?;
    let text = std::fs::read_to_string(format!("{home}/.config/kdeglobals")).ok()?;
    let mut in_general = false;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            in_general = line == "[General]";
            continue;
        }
        if let Some(v) = line.strip_prefix("AccentColor=") {
            if !in_general {
                continue;
            }
            let parts: Vec<u32> = v.split(',').filter_map(|x| x.trim().parse().ok()).collect();
            if parts.len() >= 3 {
                return Some(
                    0xFF00_0000
                        | parts[0].min(255) << 16
                        | parts[1].min(255) << 8
                        | parts[2].min(255),
                );
            }
        }
    }
    None
}

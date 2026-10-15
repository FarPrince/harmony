#!/usr/bin/env python3
"""Generates the Material 3 Expressive app icon: assets/icon/harmony.svg and the PNG sizes.
A rounded-square (superellipse) tile, a round record in the accent colour, a dark label and a rounded play triangle. The accent is Breeze's `ColorScheme-Highlight`, so Plasma recolours it with the desktop accent; elsewhere the
fallback below applies. lib/ui/record_icon.dart draws the same artwork (keep the numbers in sync).
Usage: scripts/make_icon.py        (needs ImageMagick with the RSVG delegate for the PNGs)"""
import math, os, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'assets', 'icon')
ACCENT = '#e8a838'
C = 128.0

# Shared with lib/ui/record_icon.dart
TILE_HALF, TILE_N = 120.0, 5.0          # superellipse |x/a|^n + |y/a|^n = 1
RECORD_R = 100.0
LABEL_R = 50.0
PLAY = [(113.0, 103.0), (113.0, 153.0), (154.0, 128.0)]
PLAY_STROKE = 12.0


def pts_path(points):
    return 'M' + ' L'.join(f'{x:.1f} {y:.1f}' for x, y in points) + ' Z'


def superellipse(a, n, steps=160):
    out = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        out.append((C + a * math.copysign(abs(c) ** (2 / n), c), C + a * math.copysign(abs(s) ** (2 / n), s)))
    return out


def svg(accent=None):
    fill = accent or 'currentColor'
    cls = '' if accent else ' class="ColorScheme-Highlight" style="fill:currentColor;stroke:currentColor"'
    style = '' if accent else f'''  <!-- KDE/Breeze-style recolouring: Plasma replaces this stylesheet with the live colour scheme,
       so the record follows the desktop accent colour. Other environments use the fallback below. -->
  <style type="text/css" id="current-color-scheme">
    .ColorScheme-Highlight {{ color: {ACCENT}; }}
  </style>
'''
    tri = ' L'.join(f'{x:g} {y:g}' for x, y in PLAY)
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="256" height="256">
{style}  <defs>
    <linearGradient id="tile" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#28231a"/>
      <stop offset="1" stop-color="#191510"/>
    </linearGradient>
  </defs>
  <path d="{pts_path(superellipse(TILE_HALF, TILE_N))}" fill="url(#tile)"/>
  <circle{cls} cx="128" cy="128" r="{RECORD_R:g}" fill="{fill}"/>
  <g fill="none" stroke="#000" stroke-opacity="0.13">
    <circle cx="128" cy="128" r="80" stroke-width="3"/>
    <circle cx="128" cy="128" r="68" stroke-width="2.5"/>
  </g>
  <circle cx="128" cy="128" r="{LABEL_R:g}" fill="#17130e"/>
  <path{cls} d="M{tri} Z" fill="{fill}" stroke="{fill}" stroke-width="{PLAY_STROKE:g}" stroke-linejoin="round"/>
</svg>
'''


def main():
    with open(os.path.join(OUT, 'harmony.svg'), 'w') as f:
        f.write(svg())
    # rasterize a copy with the literal accent: not every renderer applies the Breeze stylesheet
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, 'icon.svg')
        with open(src, 'w') as f:
            f.write(svg(ACCENT))
        for sz in (32, 48, 64, 128, 256, 512):
            subprocess.run(['magick', '-background', 'none', '-density', str(int(96 * sz / 256 * 4)), src,
                            '-resize', f'{sz}x{sz}', f'PNG32:{os.path.join(OUT, f"harmony-{sz}.png")}'], check=True)
    print('wrote', OUT)


if __name__ == '__main__':
    main()

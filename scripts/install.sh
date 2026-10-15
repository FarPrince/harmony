#!/usr/bin/env bash
# Installs the release build for the current user (no root): app menu entry + ~/.local/bin launcher.
# Wayland/KDE matches a window to its icon by the desktop file named after the app id (com.example.harmony).
# Usage: flutter build linux --release && ./scripts/install.sh      (uninstall: ./scripts/install.sh --remove)
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/harmony-app"
APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICONS="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"
if [ "${1:-}" = "--remove" ]; then
  rm -rf "$DEST" "$APPS/harmony.desktop" "$APPS/com.example.harmony.desktop" "$HOME/.local/bin/harmony" "$ICONS/scalable/apps/harmony.svg"
  for sz in 32 48 64 128 256 512; do rm -f "$ICONS/${sz}x${sz}/apps/harmony.png"; done
  echo "Removed. (Your library data in ~/.local/share/harmony was kept.)"; exit 0
fi
BUNDLE="$HERE/build/linux/x64/release/bundle"
[ -x "$BUNDLE/harmony" ] || { echo "Build first: flutter build linux --release" >&2; exit 1; }
mkdir -p "$DEST" "$APPS" "$HOME/.local/bin"
rm -rf "$DEST"; cp -r "$BUNDLE" "$DEST"
sed "s#@INSTALL_DIR@#$DEST#" "$HERE/scripts/com.example.harmony.desktop" > "$APPS/com.example.harmony.desktop"
ln -sf "$DEST/harmony" "$HOME/.local/bin/harmony"
# Icon: SVG only. The SVG carries a Breeze-style colour-scheme stylesheet, so Plasma paints the record in the system accent
# (its Highlight colour, like Breeze's own folder icons). KDE would pick a sized PNG over the SVG and show the fixed orange
# instead, so any PNGs from earlier installs are removed and none are installed.
mkdir -p "$ICONS/scalable/apps"
cp "$HERE/assets/icon/harmony.svg" "$ICONS/scalable/apps/harmony.svg"
for sz in 32 48 64 128 256 512; do rm -f "$ICONS/${sz}x${sz}/apps/harmony.png"; done
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -f -t "$ICONS" >/dev/null 2>&1 || true
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS" || true
# Ask a running Plasma to reload its icons (the same signal System Settings sends when you change the icon theme).
command -v dbus-send >/dev/null && dbus-send --session --type=signal /KIconLoader org.kde.KIconLoader.iconChanged int32:0 2>/dev/null || true
echo "Installed to $DEST — find 'Harmony' in the KDE application launcher."

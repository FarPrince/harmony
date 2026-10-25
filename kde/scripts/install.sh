#!/usr/bin/env bash
# Installs the Qt port's release build for the current user (no root): app menu entry + ~/.local/bin/harmony-kde.
# Wayland/KDE matches a window to its name and icon by the desktop file named after the app id (harmony.rust),
# and the portals name the app after it too (the sleep inhibitor in Plasma's battery applet, for one).
# Usage: cargo build --release && kde/scripts/install.sh      (uninstall: kde/scripts/install.sh --remove)
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/harmony-kde"
APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICONS="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"
if [ "${1:-}" = "--remove" ]; then
  rm -rf "$DEST" "$APPS/harmony.rust.desktop" "$HOME/.local/bin/harmony-kde"
  echo "Removed. (Your library data in ~/.local/share/harmony was kept; so was the icon, which the Flutter app shares.)"
  exit 0
fi
BIN="$HERE/target/release/harmony-kde"
[ -x "$BIN" ] || { echo "Build first: cargo build --release" >&2; exit 1; }
mkdir -p "$DEST" "$APPS" "$HOME/.local/bin" "$ICONS/scalable/apps"
install -m 755 "$BIN" "$DEST/harmony-kde"
sed "s#@INSTALL_DIR@#$DEST#" "$HERE/packaging/harmony.rust.desktop" > "$APPS/harmony.rust.desktop"
ln -sf "$DEST/harmony-kde" "$HOME/.local/bin/harmony-kde"
# the same SVG icon as the Flutter app (see scripts/install.sh for why there are no PNGs)
cp "$HERE/../assets/icon/harmony.svg" "$ICONS/scalable/apps/harmony.svg"
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS" || true
echo "Installed to $DEST — find 'Harmony (Qt)' in the KDE application launcher."

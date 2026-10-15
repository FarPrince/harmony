#!/usr/bin/env bash
# Frame-time benchmark in profile mode. Runs OFF-SCREEN: a private D-Bus session and a virtual KWin display, so no window
# appears on your desktop and your real session services are untouched. Uses a COPY of your library (covers, artist
# pictures, settings) and a fake audio backend, so nothing is played.
# (scripts/with-private-bus.sh stops the helper processes the private session starts, so none are left running.)
# Usage: scripts/perf.sh [label]     → results in build/perf-<label>.txt
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
cd "$HERE"
LABEL="${1:-latest}"
DATA="$HERE/build/perf-data"
SRC="${XDG_DATA_HOME:-$HOME/.local/share}/harmony"
rm -rf "$DATA"; mkdir -p "$DATA"
for f in library.json config.json covers artists; do [ -e "$SRC/$f" ] && cp -r "$SRC/$f" "$DATA/"; done
export PERF_SHOTS="$HERE/build/shots-$LABEL" HARMONY_WINDOW_SIZE="${PERF_SIZE:-2256x1504}" HARMONY_DATA="$DATA" PERF_OUT="$HERE/build/perf-$LABEL.txt" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
rm -f "$PERF_OUT"
exec "$HERE/scripts/with-private-bus.sh" bash -c '
  kwin_wayland --virtual --socket harmony-virtual --width 2256 --height 1504 --scale 1.5 --no-lockscreen --no-global-shortcuts \
    >build/kwin.log 2>&1 &
  KW=$!
  trap "kill $KW 2>/dev/null" EXIT
  for i in $(seq 1 60); do [ -S "$XDG_RUNTIME_DIR/harmony-virtual" ] && break; sleep 0.25; done
  unset DISPLAY
  export WAYLAND_DISPLAY=harmony-virtual GDK_BACKEND=wayland
  flutter drive --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart -d linux --profile
  echo; if [ -s "$PERF_OUT" ]; then cat "$PERF_OUT"; else echo "RUN INCOMPLETE: the test stopped before writing $PERF_OUT (see the log above)"; fi
'

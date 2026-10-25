#!/usr/bin/env bash
# A hidden desktop for testing while you keep using yours: a virtual KWin (on the real GPU, nothing on screen) with
# Xwayland, inside a private D-Bus session and with its own config folder, so it can neither take over your global
# shortcuts nor write to your kwinrc. Writes the session's environment to $ENV_FILE for other shells to source:
#   kde/scripts/hidden-session.sh /tmp/hq.env &      then   . /tmp/hq.env; harmony-kde --size 1920x1080 &
# Stop it with: kill $(sed -n "s/.*HIDDEN_KWIN_PID=//p" ENV_FILE)   (the private bus and its helpers then stop too, and
# so does any shell that sourced ENV_FILE, since it carries the bus address: stop it from a shell that did not)
set -euo pipefail
ENV_FILE="${1:?usage: $0 ENV_FILE}"
HERE="$(cd "$(dirname "$0")/../.." && pwd)"
CFG="$(mktemp -d)"
export ENV_FILE CFG
exec "$HERE/scripts/with-private-bus.sh" bash -c '
  before=$(ls /tmp/.X11-unix 2>/dev/null)
  XDG_CONFIG_HOME="$CFG" kwin_wayland --virtual --xwayland --no-lockscreen --no-global-shortcuts \
    --socket wayland-hidden --width 1920 --height 1200 >"$CFG/kwin.log" 2>&1 &
  KW=$!
  trap "kill $KW 2>/dev/null; rm -rf \"$CFG\" \"$ENV_FILE\"" EXIT
  for i in $(seq 1 40); do [ -S "$XDG_RUNTIME_DIR/wayland-hidden" ] && break; sleep 0.25; done
  # KWin opens the Xwayland sockets itself (Xwayland starts on the first X client): the display is the new socket
  X=""
  for i in $(seq 1 40); do
    n=$(ls /tmp/.X11-unix 2>/dev/null | grep -vxF "$before" | head -1)
    [ -n "$n" ] && { X=":${n#X}"; break; }
    sleep 0.25
  done
  {
    echo "export DBUS_SESSION_BUS_ADDRESS=\"$DBUS_SESSION_BUS_ADDRESS\""
    echo "export WAYLAND_DISPLAY=wayland-hidden"
    echo "export DISPLAY=${X:-}"
    echo "export HIDDEN_KWIN_PID=$KW"
  } >"$ENV_FILE"
  echo "hidden session up: WAYLAND_DISPLAY=wayland-hidden DISPLAY=${X:-?} (env in $ENV_FILE)"
  wait $KW
'

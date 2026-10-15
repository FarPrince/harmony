#!/usr/bin/env bash
# Runs a command inside a private D-Bus session, like `dbus-run-session -- COMMAND`, and when it ends also stops the helper
# processes that session started (ksecretd, xdg-desktop-portal, ...). dbus-run-session only stops the bus itself, so each
# plain run leaves a couple of helpers behind (about 25 MB each) and they pile up over a day of test runs.
# Only processes that carry this session's bus address are stopped; your own desktop session is never touched.
# Usage: scripts/with-private-bus.sh COMMAND [ARGS...]      e.g. scripts/with-private-bus.sh flutter test
set -uo pipefail
[ "$#" -gt 0 ] || { echo "usage: $0 COMMAND [ARGS...]" >&2; exit 2; }
command -v dbus-run-session >/dev/null || { echo "dbus-run-session not found (package dbus-daemon / dbus-tools)" >&2; exit 127; }
exec dbus-run-session -- bash -c '
  stop_helpers() {
    for d in /proc/[0-9]*; do
      pid=${d#/proc/}
      [ "$pid" = "$$" ] && continue
      [ -r "$d/environ" ] || continue   # other users'"'"' processes (and kernel threads) cannot be read: not ours
      if tr "\0" "\n" 2>/dev/null < "$d/environ" | grep -qxF "DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS"; then
        kill "$pid" 2>/dev/null
      fi
    done
  }
  trap stop_helpers EXIT
  "$@"
' with-private-bus "$@"

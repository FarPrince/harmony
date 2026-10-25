#!/usr/bin/env bash
# GPU and CPU use of one app on the real desktop (amdgpu), sampled every 0.5 s, averaged at the end.
#   GPU busy   whole-GPU busy % from sysfs (everything: the app, KWin, other apps)
#   app GPU    the app's own time on the gfx engine (drm-engine-gfx in /proc/<pid>/fdinfo), in % of the engine
#   KWin GPU   the compositor's gfx time, which every frame the app draws also costs
#   app CPU    the app's CPU time (all threads), in % of one core
#   clock      the share of samples at each GPU clock step: the GPU picks its clock itself (800 to 2700 MHz on a 780M),
#              and the same frame takes up to ~3x more engine time at the lowest, so compare runs at similar clocks
# Usage: kde/scripts/gpu-sample.sh [-d seconds] [-p pid | -n process-name] [label]
#   with neither -p nor -n only the whole-GPU and KWin columns are measured (the idle baseline)
set -euo pipefail
DUR=30 PID="" NAME="" LABEL=""
while getopts "d:p:n:" o; do
  case $o in d) DUR=$OPTARG ;; p) PID=$OPTARG ;; n) NAME=$OPTARG ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1)); LABEL="${1:-}"
[ -n "$NAME" ] && PID=$(pgrep -x "$NAME" | head -1)
[ -n "$NAME" ] && [ -z "$PID" ] && { echo "no process named $NAME" >&2; exit 1; }
KWIN=$(pgrep -x kwin_wayland | head -1 || true)

BUSY=""
for c in /sys/class/drm/card*/device; do
  [ "$(cat "$c/vendor" 2>/dev/null)" = 0x1002 ] && [ -r "$c/gpu_busy_percent" ] && { BUSY="$c/gpu_busy_percent"; break; }
done
[ -z "$BUSY" ] && { echo "no amdgpu card with gpu_busy_percent" >&2; exit 1; }
TCK=$(getconf CLK_TCK)

# gfx-engine ns of a process: the sum over its DRM clients (several fds can share one client, so count each once).
# Empty when unreadable: KWin holds CAP_SYS_NICE, so its fdinfo needs root.
gfx_ns() {
  [ -z "$1" ] || [ ! -r /proc/"$1"/fdinfo ] && { echo; return; }
  awk '/^drm-client-id:/ { id = $2 } /^drm-engine-gfx:/ { if (!(id in seen)) { seen[id]; s += $2 } }
       ENDFILE { id = "" } END { printf "%d\n", s }' /proc/"$1"/fdinfo/* 2>/dev/null || echo 0
}
cpu_ticks() { [ -z "$1" ] && { echo 0; return; }; awk '{ print $14 + $15 }' /proc/"$1"/stat 2>/dev/null || echo 0; }
now_ns() { date +%s%N; }

SCLK="$(dirname "$BUSY")/pp_dpm_sclk"
n=0 busy_sum=0 busy_max=0 clocks=""
t0=$(now_ns) g0=$(gfx_ns "$PID") k0=$(gfx_ns "$KWIN") c0=$(cpu_ticks "$PID") kc0=$(cpu_ticks "$KWIN")
end=$((t0 + DUR * 1000000000))
while [ "$(now_ns)" -lt "$end" ]; do
  sleep 0.5
  [ -n "$PID" ] && ! kill -0 "$PID" 2>/dev/null && { echo "process $PID exited" >&2; exit 1; }
  b=$(cat "$BUSY")
  busy_sum=$((busy_sum + b)) n=$((n + 1))
  [ "$b" -gt "$busy_max" ] && busy_max=$b
  [ -r "$SCLK" ] && clocks="$clocks $(awk '/\*/ { print $2 }' "$SCLK")"
done
t1=$(now_ns) g1=$(gfx_ns "$PID") k1=$(gfx_ns "$KWIN") c1=$(cpu_ticks "$PID") kc1=$(cpu_ticks "$KWIN")

awk -v label="$LABEL" -v n="$n" -v bs="$busy_sum" -v bm="$busy_max" -v dt=$((t1 - t0)) \
    -v clocks="$clocks" -v g=$((${g1:-0} - ${g0:-0})) -v k="${k1:+$((k1 - k0))}" -v c=$((c1 - c0)) -v kc=$((kc1 - kc0)) -v tck="$TCK" -v pid="$PID" 'BEGIN {
  s = dt / 1e9
  printf "%s%s %.1f s, %d samples\n", label, (label == "" ? "" : ":"), s, n
  printf "  GPU busy  %5.1f %%  (max %d %%)\n", bs / n, bm
  if (pid != "") printf "  app GPU   %5.2f %%  of the gfx engine\n", g / dt * 100
  kg = (k == "" ? "n/a (needs root)" : sprintf("%5.2f %%", k / dt * 100))
  printf "  KWin GPU  %s\n", kg
  if (pid != "") printf "  app CPU   %5.1f %%  of one core\n", c / tck / s * 100
  printf "  KWin CPU  %5.1f %%\n", kc / tck / s * 100
  m = split(clocks, cl, " "); cs = ""
  for (i = 1; i <= m; i++) cc[cl[i]]++
  for (c in cc) cs = cs (cs == "" ? "" : ", ") sprintf("%s %d%%", c, cc[c] * 100 / m)
  if (cs != "") printf "  clock     %s\n", cs
  printf "TSV\t%s\t%.1f\t%d\t%s\t%s\t%s\t%.1f\t%s\n", label, bs / n, bm, (pid == "" ? "-" : sprintf("%.2f", g / dt * 100)),
         (k == "" ? "-" : sprintf("%.2f", k / dt * 100)), (pid == "" ? "-" : sprintf("%.1f", c / tck / s * 100)), kc / tck / s * 100, cs
}'

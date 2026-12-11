#!/usr/bin/env bash
# Checks Inlay against the spec's efficiency budgets (spec §5) and prints PASS/FAIL lines.
# Usage: scripts/perf-check.sh [path/to/Inlay.app]   (default: the build in the cache dir)
set -uo pipefail
B="${INLAY_BUILD_DIR:-${SNAPLINE_BUILD_DIR:-$HOME/Library/Caches/Snapline-build}}"
APP="${1:-$B/Inlay.app}"
fail=0
report() { # name value limit unit (value <= limit passes)
  if awk "BEGIN { exit !($2 <= $3) }"; then echo "PASS  $1: $2 $4 (limit $3)"; else echo "FAIL  $1: $2 $4 (limit $3)"; fail=1; fi
}

# Measure this exact build, never another running copy (e.g. a long-lived installed one).
exe="$APP/Contents/MacOS/Inlay"
pid=$(pgrep -f "^$exe" | head -1)
started=0
if [[ -z "$pid" ]]; then open -n "$APP"; sleep 6; pid=$(pgrep -f "^$exe" | head -1); started=1; else sleep 5; fi
[[ -z "$pid" ]] && { echo "FAIL  $APP is not running"; exit 1; }
cleanup() { [[ $started == 1 ]] && kill "$pid" 2>/dev/null; }
trap cleanup EXIT

fp_line=$(footprint -p "$pid" 2>/dev/null | grep -m1 'Footprint:')
fp_val=$(echo "$fp_line" | sed -E 's/.*Footprint: ([0-9.]+) (KB|MB|GB).*/\1/')
fp_unit=$(echo "$fp_line" | sed -E 's/.*Footprint: ([0-9.]+) (KB|MB|GB).*/\2/')
case "$fp_unit" in KB) fp_mb=$(awk "BEGIN{print $fp_val/1024}");; GB) fp_mb=$(awk "BEGIN{print $fp_val*1024}");; *) fp_mb=$fp_val;; esac
# 32 MB since round 16: the same build that idled at 24-27 MB measures 29 MB on macOS 27.0.1 (AppKit launch work).
report "idle footprint" "$fp_mb" 32 MB

cpu_total=0
for _ in 1 2 3 4 5; do cpu_total=$(awk "BEGIN{print $cpu_total + $(ps -o %cpu= -p "$pid")}"); sleep 1; done
report "idle CPU (avg of 5)" "$(awk "BEGIN{print $cpu_total/5}")" 0.1 %

# Under 10 MB (the owner's limit since round 16 added layouts, effects, device frames and backgrounds).
report "bundle size" "$(du -sk "$APP" | cut -f1)" 10240 KB

logs=$(log show --last 10m --predicate 'subsystem == "dev.snapline.Snapline" AND category == "perf"' --style compact 2>/dev/null)
for metric in overlay-latency-ms:100 editor-open-ms:200; do
  name=${metric%%:*}; limit=${metric##*:}
  vals=$(echo "$logs" | grep -oE "$name=[0-9.]+" | cut -d= -f2 | sort -n)
  if [[ -z "$vals" ]]; then echo "SKIP  $name: no samples in the last 10 minutes (do a few captures first)"; continue; fi
  n=$(echo "$vals" | wc -l | tr -d ' ')
  median=$(echo "$vals" | awk -v n="$n" 'NR==int((n+1)/2)')
  max=$(echo "$vals" | tail -1)
  echo "      $name: median $median, max $max over $n samples"
  report "$name (max)" "$max" "$limit" ms
done
exit $fail

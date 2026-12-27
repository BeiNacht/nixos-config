#!/usr/bin/env bash
# Find a stable CPU core/cache undervolt on Intel (Skylake..Comet Lake) by
# stepping the offset down and stress-testing each step.
#
# Offsets are written straight to MSR 0x150 and are NOT persistent: a reboot
# (or a crash) always returns the CPU to 0 mV. Once a value has proven stable,
# put it in the host's throttled config ([UNDERVOLT.AC] / [UNDERVOLT.BATTERY]).
#
# Core and cache share one voltage rail on these CPUs (the smaller offset
# wins), so both are always set to the same value.
#
# Usage (as root):
#   undervolt-test.sh status                 show current offsets per plane
#   undervolt-test.sh probe                  check offset writes actually stick
#   undervolt-test.sh set <mV>               set core+cache, e.g. set -80
#   undervolt-test.sh reset                  back to 0 mV
#   undervolt-test.sh run [start] [step] [limit] [minutes]
#        step from <start> (default -50) by <step> (default -10) down to
#        <limit> (default -200) mV, <minutes> (default 5) of all-core load per
#        step plus a single-thread and a light/bursty phase. Stops at the
#        first failure. Use start=0 for a baseline measurement.
#   undervolt-test.sh log                    show the log
#
# Every step is logged (and fsync'ed) as TESTING before it starts, so after a
# freeze/reboot the log shows which offset killed the machine.
#
# Ctrl-C aborts the run: the interrupted step is logged as ABORT (never PASS)
# and the offset is reset to 0 mV. The same happens if the offset changes
# under the test (throttled re-applies its config on AC/battery switches,
# resume and restarts): keep the laptop on AC and don't rebuild meanwhile. Only a run that finishes on its own leaves
# the CPU at the last passing offset.
set -euo pipefail

LOG_USER=${SUDO_USER:-root}
LOG_HOME=$(getent passwd "$LOG_USER" | cut -d: -f6)
LOG=${UNDERVOLT_LOG:-$LOG_HOME/undervolt-test.log}

declare -A PLANES=([CORE]=0 [GPU]=1 [CACHE]=2 [UNCORE]=3 [ANALOGIO]=4)

die() { echo "error: $*" >&2; exit 1; }

need_root() {
  [[ $EUID -eq 0 ]] || die "run as root (sudo $0 ...)"
  for c in rdmsr wrmsr stress-ng; do
    command -v "$c" >/dev/null || die "$c not found (msr-tools / stress-ng)"
  done
  modprobe msr
}

logline() {
  local line
  line="$(date '+%F %T') $*"
  echo "$line"
  echo "$line" >>"$LOG"
  chown "$LOG_USER" "$LOG" 2>/dev/null || true
  sync "$LOG"
}

mv_to_ticks() { awk -v m="$1" 'BEGIN { t = m * 1.024; printf "%d", (t < 0 ? t - 0.5 : t + 0.5) }'; }

write_offset() { # plane mV
  local ticks val
  ticks=$(mv_to_ticks "$2")
  ((ticks <= 0 && ticks >= -1024)) || die "offset $2 mV out of range"
  val=$((0x8000001100000000 | (PLANES[$1] << 40) | ((ticks & 0x7FF) << 21)))
  wrmsr -a 0x150 "$(printf '0x%x' "$val")"
}

read_offset() { # plane -> mV
  local v o
  wrmsr -p 0 0x150 "$(printf '0x%x' $((0x8000001000000000 | (PLANES[$1] << 40))))"
  v=$((0x$(rdmsr -p 0 0x150) & 0xFFFFFFFF))
  o=$(((v & 0xFFE00000) >> 21))
  ((o >= 0x400)) && o=$((o - 0x800))
  awk -v o="$o" 'BEGIN { m = o / 1.024; printf "%d", (m < 0 ? m - 0.5 : m + 0.5) }'
}

set_cpu() { # mV, verified
  write_offset CORE "$1"
  write_offset CACHE "$1"
  local c k
  c=$(read_offset CORE)
  k=$(read_offset CACHE)
  if [[ $c != "$1" || $k != "$1" ]]; then
    echo "readback mismatch: wanted $1 mV, core=$c cache=$k" >&2
    return 1
  fi
}

status() {
  for p in CORE CACHE GPU UNCORE ANALOGIO; do
    printf '%-9s %5s mV\n' "$p" "$(read_offset "$p")"
  done
  if grep -qs '^\[UNDERVOLT' /etc/throttled.conf; then
    echo "note: /etc/throttled.conf has UNDERVOLT sections; throttled will re-apply those (e.g. on resume)"
  fi
}

probe() {
  local before
  before=$(read_offset CORE)
  echo "current core offset: $before mV; trying -10 mV ..."
  if set_cpu -10; then
    echo "OK: offset writes stick, undervolting is available."
  else
    echo "FAILED: the firmware ignores offset writes (Plundervolt mitigation /"
    echo "OC lock in the BIOS). Undervolting is not possible on this BIOS."
  fi
  set_cpu "$before" || true
}

# --- telemetry ---------------------------------------------------------------
pkg_temp_file() {
  local h
  for h in /sys/class/hwmon/hwmon*; do
    [[ $(cat "$h/name") == coretemp ]] && { echo "$h/temp1_input"; return; }
  done
}

sampler() { # outfile; samples "watts temp_C avg_MHz" every 2 s until killed
  local e0 e1 t f n s
  local tf rapl=/sys/class/powercap/intel-rapl:0/energy_uj
  tf=$(pkg_temp_file)
  e0=$(cat "$rapl")
  while sleep 2; do
    e1=$(cat "$rapl")
    t=$(($(cat "$tf") / 1000))
    s=0 n=0
    for f in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq; do
      s=$((s + $(cat "$f"))) n=$((n + 1))
    done
    awk -v d=$((e1 >= e0 ? e1 - e0 : 0)) -v t="$t" -v f=$((s / n / 1000)) \
      'BEGIN { printf "%.1f %d %d\n", d / 2e6, t, f }' >>"$1"
    e0=$e1
  done
}

summary() { # samplefile
  awk '{ w += $1; if ($2 > tm) tm = $2; f += $3; n++ }
       END { if (n) printf "avg %.1f W, max %d C, avg %d MHz", w / n, tm, f / n }' "$1"
}

# --- one stress phase --------------------------------------------------------
# phase name, then stress-ng args. Prints the summary; returns stress-ng's rc,
# or 130 if the run was interrupted (stress-ng treats SIGINT as a normal stop
# and exits 0, so its rc alone would report an interrupted phase as passed).
phase() {
  local name=$1; shift
  local samples=$TMP/$name.samples yaml=$TMP/$name.yaml rc=0 spid bogo
  : >"$samples"
  sampler "$samples" &
  spid=$!
  stress-ng "$@" --verify --yaml "$yaml" --quiet || rc=$?
  kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null || true
  bogo=$(awk '/bogo-ops-per-second-real-time:/ { s += $2 } END { printf "%.0f", s }' "$yaml" 2>/dev/null || echo "?")
  RESULT="$name: $(summary "$samples"), $bogo bogo ops/s"
  ((INTERRUPTED)) && return 130
  return "$rc"
}

kernel_errors_since() { # timestamp
  journalctl -k --since "$1" --no-pager -q 2>/dev/null |
    grep -Ei 'mce|machine check|hardware error|general protection|segfault|BUG:|Oops' || true
}

test_step() { # mV minutes -> 0 ok
  local mv=$1 min=$2 since errs
  since=$(date '+%F %T')
  logline "TESTING $mv mV"
  set_cpu "$mv" || { logline "ABORT $mv mV: offset did not apply (locked?)"; return 2; }

  # all-core: max current/heat; single: highest boost clock = highest voltage;
  # bursty: light load with frequent idle<->boost transitions.
  local ok=1 p prc
  for p in "allcore --cpu 0 -t ${min}m" "single --cpu 1 -t 2m" "bursty --cpu 0 --cpu-load 20 -t 1m"; do
    prc=0
    # shellcheck disable=SC2086 # intentional word splitting of the phase spec
    phase $p --cpu-method all || prc=$?
    if ((prc == 130)); then
      echo "  $RESULT  <-- INTERRUPTED"
      logline "ABORT $mv mV: interrupted"
      return 3
    elif ((prc == 0)); then
      echo "  $RESULT"
    else
      echo "  $RESULT  <-- FAILED"
      ok=0
      break
    fi
    # throttled re-applies its own [UNDERVOLT] offsets on AC/battery switches,
    # resume and restarts; a phase run at a different offset proves nothing.
    local c k
    c=$(read_offset CORE) k=$(read_offset CACHE)
    if [[ $c != "$mv" || $k != "$mv" ]]; then
      logline "ABORT $mv mV: offset changed to core=$c cache=$k mV during the test"
      return 3
    fi
  done

  errs=$(kernel_errors_since "$since")
  if ((ok)) && [[ -z $errs ]]; then
    logline "PASS $mv mV ($(summary "$TMP/allcore.samples"))"
    return 0
  fi
  [[ -n $errs ]] && echo "$errs" | sed 's/^/  kernel: /'
  logline "FAIL $mv mV"
  return 1
}

run() {
  local start=${1:--50} step=${2:--10} limit=${3:--200} min=${4:-5}
  ((step < 0 && start <= 0 && limit < 0)) || die "start<=0, step<0, limit<0 (mV)"

  # A TESTING line without PASS/FAIL after it means the last run froze there.
  local last
  last=$(grep -E ' (TESTING|PASS|FAIL|ABORT) ' "$LOG" 2>/dev/null | tail -1 || true)
  if [[ $last == *TESTING* ]]; then
    local crashed=${last##*TESTING }
    logline "CRASH ${crashed} (previous run never finished this step)"
    echo "previous run crashed at ${crashed}; last stable: $(grep ' PASS ' "$LOG" | tail -1)"
    echo "not continuing automatically - choose a new start above the crash point."
    exit 1
  fi

  TMP=$(mktemp -d)
  # RESTORE is only set to the last passing offset when the sweep ends on its
  # own; any other exit (Ctrl-C, error) puts the CPU back to 0 mV.
  RESTORE=0 INTERRUPTED=0
  trap 'set_cpu "$RESTORE" >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT
  trap 'INTERRUPTED=1' INT TERM
  logline "RUN start=$start step=$step limit=$limit minutes=$min"

  LAST_PASS=""
  local mv=$start rc
  while ((mv >= limit)); do
    rc=0
    test_step "$mv" "$min" || rc=$?
    if ((rc == 3)); then
      echo
      echo "aborted at $mv mV (see the ABORT line above); offset reset to 0 mV."
      exit 130
    fi
    ((rc == 0)) || break
    LAST_PASS=$mv
    mv=$((mv + step))
  done

  RESTORE=${LAST_PASS:-0}
  echo
  if [[ -n $LAST_PASS ]]; then
    echo "last stable step: $LAST_PASS mV (offset left at that value until reboot)."
    echo "For daily use back off ~15-20 mV, e.g. $((LAST_PASS + 20)) mV, then soak-test that."
  else
    echo "no step passed."
  fi
}

cmd=${1:-}
shift || true
case $cmd in
  status) need_root; status ;;
  probe)  need_root; probe ;;
  set)    need_root; [[ ${1:-} =~ ^-?[0-9]+$ ]] || die "set <mV>"; set_cpu "$1" && status ;;
  reset)  need_root; set_cpu 0 && status ;;
  run)    need_root; run "$@" ;;
  log)    cat "$LOG" ;;
  *)      sed -n '2,/^set -e/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 1 ;;
esac

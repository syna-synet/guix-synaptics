#!/run/current-system/profile/bin/bash
# hostboot-guix.sh — host-boot an APBL kit into the SR257 RDK (Rev C) over
# the UART transport, then verify the CM85 app console came up.
#
# Run via the setuid wrapper (root, no dialout needed):
#   sr200-guix-dev exec tools/hostboot-guix.sh [KITDIR] [PORT] [BAUD]
#
#   KITDIR  hosttool kit dir containing syna_mcu_host_tool.py, bootloader.bin,
#           ulpcore.subimg.bin, hpcore.subimg.bin (default: the sb_C kit,
#           i.e. the west agent's image — first-flash validation of the flow)
#   PORT    ttyUSB channel number (default 3 = the working APBL/console port)
#   BAUD    APBL session baud (default 230400)
#
# Env:
#   TRANSPORT=uart|spi   boot transport (default uart).  SPI requires the
#                        FTDI to be unbound from ftdi_sio first:
#                        sr200-guix-dev exec tools/ftdi-modes.sh spi
#                        (hostboot rebinds it for the console phase after boot)
#   RUN_PROFILE=1   after boot, drive one profiling run on the console and
#                   look for the PROFILER_JSON line
#
# Protocol notes (learned empirically by the west agent; see
# ws/apps/npu_profiler/README.md):
#  * the host tool exits 0 even on failed ops — every step is marker-checked
#  * APBL init after upload takes ~12 s — ping until it answers
#  * only ONE reader may hold the tty at a time — no console capture while
#    the host tool owns the port
#  * the console (CM85 app shell) runs at 115200 per the board doc;
#    probe 921600 as fallback
set -u

WT="$(cd "$(dirname "$0")/.." && pwd)"   # the guix-synaptics 'zephyr' worktree
LOGDIR=$WT/logs
mkdir -p "$LOGDIR"

KITDIR="${1:-/home/zacchae/.synaptics/zephyr/ws/build/npu_profiler_sb_C/out/apbl/hosttool}"
PORT="${2:-3}"
BAUD="${3:-230400}"
TRANSPORT="${TRANSPORT:-uart}"
ROUNDS=3
# WAIT=1 (default): poll ping until the ROM/APBL answers, so you can
# power-cycle the board at any time while this runs.  WAIT_TRIES is the
# number of ~1.5 s pings to try (400 ~= 10 min).  Set WAIT=0 if the board
# is already up and you want to go straight to the boot rounds.
WAIT="${WAIT:-1}"
WAIT_TRIES="${WAIT_TRIES:-400}"
# Which ttyUSB ports to probe while waiting (ROM might not be on 3).  First
# is preferred; the loop round-robins all of them each round.
PROBE_PORTS="${PROBE_PORTS:-3 2 1 0}"
# Stop early (pollers run as root and can't be killed from a user shell):
STOPFILE=/tmp/hostboot-guix-stop
rm -f "$STOPFILE"
# Never leave an in-flight pyftdi session orphaned holding the FTDI:
trap 'pkill -9 -P $$ 2>/dev/null; kill -9 $(pgrep -P $$) 2>/dev/null' EXIT INT TERM

HT=/home/zacchae/astra-hosttool/bin/syna-host-tool
TOOLS=$WT/tools
WRAPPER=$TOOLS/sr200-guix-dev
TTY="/dev/ttyUSB$PORT"
TS=$(date +%Y%m%d-%H%M%S)

echo "===== kit: $KITDIR"
echo "===== port: $TTY @ $BAUD (APBL session)"
for f in syna_mcu_host_tool.py bootloader.bin ulpcore.subimg.bin hpcore.subimg.bin; do
  [ -f "$KITDIR/$f" ] || { echo "FATAL: kit missing $f"; exit 1; }
done
cd "$KITDIR" || exit 1

if [ "$TRANSPORT" = "spi" ]; then
  # APBL post-boot SPI sessions must run at 1 MHz (west agent's quirk note)
  grep -q "^ftdi_spi_clock_hz = " .cfg 2>/dev/null || echo "[ftdi]" >> .cfg 2>/dev/null
  sed -i "s/^ftdi_spi_clock_hz = .*/ftdi_spi_clock_hz = 1000000/" .cfg 2>/dev/null
fi

echo "===== 0) lsusb snapshot ====="
lsusb > "$LOGDIR/lsusb-$TS.txt" 2>&1
cat "$LOGDIR/lsusb-$TS.txt"
grep -q "0403:6011" "$LOGDIR/lsusb-$TS.txt" || {
  echo "FATAL: FT4232H (0403:6011) not present — plug in the board"; exit 1; }

for i in $(seq 1 30); do
  [ "$TRANSPORT" = "spi" ] && break
  [ -e "$TTY" ] && break
  echo "waiting for $TTY ... ($i/30)"
  sleep 1
done
{ [ -e "$TTY" ] || [ "$TRANSPORT" = "spi" ]; } || { echo "FATAL: $TTY never appeared"; exit 1; }

ask_reset () {  # $1 = reason
  {
    echo
    echo "!! $1"
    echo "!! Press the board's RESET button (or power-cycle) now,"
    echo "!!   ensure UART boot mode (SW3: 2-3 OFF, 1-4 ON), then ENTER here."
  } > /dev/tty 2>&1 || true
  read -r _ < /dev/tty 2>/dev/null || sleep 10
}

try_ping () {  # sets PING_STATE: ROM | APBL | ""   (logs every attempt)
  local out t0 t1 dt
  PING_STATE=""
  t0=$(date +%s.%N)
  if [ "$TRANSPORT" = "spi" ]; then
    # SPI ping loops until FLASH_OP_TIMEOUT (180s!) on no-response; a root
    # timeout budget works (root can kill root children).  Ensure ftdi_sio
    # is unbound (the kernel auto-rebinds it after any re-plug).  DO NOT
    # reset the chip every cycle -- killing pyftdi sessions degrades the
    # libusb state; only reset when we detect degradation (USBError / a
    # killed attempt).
    "$WRAPPER" exec "$TOOLS/ftdi-modes.sh" spi >/dev/null 2>&1 || true
    local prc
    out=$(PYTHONUNBUFFERED=1 timeout 25 "$HT" --transport spi --op ping 2>&1)
    prc=$?
    if echo "$out" | grep -q "USBError\|Traceback"; then
      echo "  [ftdi degraded -> reset]"
      "$WRAPPER" exec "$TOOLS/ftdi-reset.py" >/dev/null 2>&1 || true
      sleep 5
    elif [ "$prc" = "124" ] && ! echo "$out" | grep -q "Transport:"; then
      # killed before the SPI session even initialized -> chip hang
      echo "  [ping killed before transport init -> reset FTDI]"
      "$WRAPPER" exec "$TOOLS/ftdi-reset.py" >/dev/null 2>&1 || true
      sleep 3
    fi
    # (killed after 'Transport:' = healthy chip, board just silent -- no reset)
  else
    out=$(timeout 25 "$HT" --transport uart --port "$TTY" --baud "$BAUD" --op ping 2>&1)
  fi
  t1=$(date +%s.%N)
  dt=$(echo "$t1 $t0" | awk '{printf "%.1f", $1-$2}')
  if echo "$out" | grep -q "Host connected to ROM over"; then
    PING_STATE="ROM"
    echo "[$(date +%T)] PING $TRANSPORT ${dt}s -> ROM"
  elif echo "$out" | grep -q "Host connected to APBL over"; then
    PING_STATE="APBL"
    echo "[$(date +%T)] PING $TRANSPORT ${dt}s -> APBL"
  else
    local why=$(echo "$out" | grep -E "^E:|Error" | head -1 | sed 's/^ *//')
    local tr=$(echo "$out" | grep -c "Transport:")
    echo "[$(date +%T)] PING $TRANSPORT ${dt}s transport_lines=$tr -> ${why:-<silent read loop>}"
  fi
  [ -n "$PING_STATE" ]
}

run_ht () {  # $1=op $2=timeout $3=marker $4..=args
  local op="$1" tmo="$2" marker="$3"; shift 3
  local out
  echo "----- --op $op $* -----"
  if [ "$TRANSPORT" = "spi" ]; then
    out=$(timeout "$tmo" "$HT" --transport spi --op "$op" "$@" 2>&1)
  else
    out=$(timeout "$tmo" "$HT" --transport uart --port "$TTY" --baud "$BAUD" \
          --op "$op" "$@" 2>&1)
  fi
  echo "$out" | grep -E "Uploading|UPLOADED|loadaddr|Transfer completed|RUN_IMG|^E: |W: |Error" \
    | sed 's/^/    /'
  echo "$out" | grep -q "$marker"
}

apbl_ready () {
  # wait until ping says APBL is up (covers the ~12 s post-upload settle)
  local i
  for i in $(seq 1 30); do
    try_ping && { echo "APBL ready after ~$((i * 3))s"; return 0; }
    sleep 3
  done
  return 1
}

if [ "$WAIT" = "1" ]; then
  echo "===== waiting for ROM/APBL on ports [$PROBE_PORTS] @ $BAUD (up to $WAIT_TRIES rounds) ====="
  echo "  (press the board's RESET button now -- a few times if needed)"
  echo "  (to stop early: touch $STOPFILE)"
  for i in $(seq 1 "$WAIT_TRIES"); do
    [ -e "$STOPFILE" ] && { echo "stop file seen -- exiting"; exit 3; }
    if [ "$TRANSPORT" = "spi" ]; then
      if try_ping; then
        echo "board up after ~$i tries via SPI (state=$PING_STATE)"
        break
      fi
    else
      for p in $PROBE_PORTS; do
        PORT=$p; TTY="/dev/ttyUSB$p"
        if [ ! -e "$TTY" ]; then
          echo "[$(date +%T)] PORT ttyUSB$p MISSING (skip)"
          continue
        fi
        if try_ping; then
          echo "board up after ~$i rounds on ttyUSB$p (state=$PING_STATE)"
          break 2
        fi
      done
    fi
    [ $((i % 10)) -eq 0 ] && echo "  ...still waiting (round $i/$WAIT_TRIES)"
  done
  [ -n "${PING_STATE:-}" ] || echo "WARNING: no ROM/APBL yet; proceeding to rounds"
fi

boot_seq_ok=0
for round in $(seq 1 $ROUNDS); do
  echo
  echo "=================== ROUND $round/$ROUNDS ==================="
  try_ping
  echo "ping state: ${PING_STATE:-none}"

  case "$PING_STATE" in
    ROM)
      if ! run_ht apbl 120 "UPLOADED"; then
        echo "round $round: APBL upload failed"
        ask_reset "APBL upload failed — board may be in a bad state"
        continue
      fi
      sleep 3
      if ! apbl_ready; then
        echo "round $round: APBL never answered ping (wedged or slow init)"
        ask_reset "APBL not ready"
        continue
      fi
      ;;
    APBL)
      echo "APBL already loaded — skipping upload"
      ;;
    *)
      echo "round $round: nothing responds on $TTY (board off? wrong boot mode?)"
      ask_reset "no ROM/APBL response"
      continue
      ;;
  esac

  m52_ok=0
  for attempt in 1 2; do
    if run_ht bootm52 120 "RUN_IMG acknowledged" ulpcore.subimg.bin; then
      m52_ok=1; break
    fi
    echo "bootm52 attempt $attempt failed"
    sleep 3
  done
  [ "$m52_ok" -eq 1 ] || { ask_reset "bootm52 failed — APBL likely wedged"; continue; }

  m85_ok=0
  for attempt in 1 2; do
    if run_ht bootm85 300 "RUN_IMG sent (no ACK wait)" hpcore.subimg.bin; then
      m85_ok=1; break
    fi
    echo "bootm85 attempt $attempt failed"
    sleep 3
  done
  [ "$m85_ok" -eq 1 ] || { ask_reset "bootm85 failed — APBL likely wedged"; continue; }

  echo "----- app booted — waiting 40s for banner/model load -----"
  sleep 40
  boot_seq_ok=1
  break
done

if [ "$boot_seq_ok" -ne 1 ]; then
  echo "FATAL: boot sequence never completed in $ROUNDS rounds"
  exit 1
fi

if [ "$TRANSPORT" = "spi" ]; then
  echo "===== re-binding ftdi_sio for the UART console phase ====="
  "$WRAPPER" exec "$TOOLS/ftdi-modes.sh" uart
  PORT=3; TTY="/dev/ttyUSB3"
  for i in $(seq 1 20); do
    [ -e "$TTY" ] && break
    sleep 1
  done
  [ -e "$TTY" ] || { echo "FATAL: $TTY did not come back after rebind"; exit 1; }
fi

# ---- find the CM85 console baud (has the 'prof> ' prompt) ----------------
echo "===== locating CM85 console baud (probe 115200, fallback 921600) on $TTY ====="
CONSOLE_BAUD=""
for B in 115200 921600; do
  stty -F "$TTY" "$B" raw -echo 2>/dev/null
  printf '\r' > "$TTY" 2>/dev/null
  timeout 3 cat "$TTY" > "/tmp/probe_${B}_$TS" 2>/dev/null
  if grep -q "prof>" "/tmp/probe_${B}_$TS" 2>/dev/null; then
    CONSOLE_BAUD=$B
    break
  fi
done
if [ -z "$CONSOLE_BAUD" ]; then
  echo "WARNING: no 'prof>' prompt found — app may still be loading a model,"
  echo "         or the image on this kit is not the profiler. Manual check:"
  echo "         sr200-guix-dev tty $TTY 115200"
  exit 1
fi
stty -F "$TTY" "$CONSOLE_BAUD" raw -echo 2>/dev/null
echo "CM85 console: $TTY @ $CONSOLE_BAUD"

if [ "${RUN_PROFILE:-0}" = "1" ]; then
  echo "===== auto-run first profile (100 runs) ====="
  PROF_LOG="$LOGDIR/prof-$TS.log"
  ( timeout 240 cat "$TTY" > "$PROF_LOG" 2>/dev/null ) &
  CAP=$!
  sleep 2
  for c in "prof runs 100" "prof warmup 3" "prof go" "prof status"; do
    printf '%s\r\n' "$c" > "$TTY"
    sleep 5
  done
  sleep 90
  kill "$CAP" 2>/dev/null
  wait "$CAP" 2>/dev/null
  echo "profile capture: $PROF_LOG ($(wc -c < "$PROF_LOG" 2>/dev/null || echo 0) bytes)"
  if grep -q "PROFILER_JSON" "$PROF_LOG" 2>/dev/null; then
    grep "PROFILER_JSON" "$PROF_LOG" | tail -1
    echo "PROFILE REPORT CAPTURED"
  else
    echo "WARNING: no PROFILER_JSON in capture — inspect $PROF_LOG"
  fi
fi

echo "done. Console is $TTY @ $CONSOLE_BAUD; interactive:"
echo "  sr200-guix-dev tty $TTY $CONSOLE_BAUD"

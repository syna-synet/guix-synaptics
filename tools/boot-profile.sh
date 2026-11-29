#!/run/current-system/profile/bin/bash
# boot-profile.sh — single-reader full run: fresh capture across replug->boot->profile.
#
# After the user replugs and the FTDI has settled:
#   1. start ONE ttyUSB3 capture session (self-terminating sentinel)
#   2. catch the ROM (SPI hammer)
#   3. apbl upload -> bare settle (no wedge) -> ping -> bootm52 -> bootm85
#   4. wait for the app's prof> prompt, report BOARD READY, release the
#      console (profiler_host.py run/serve owns it from here)
#
#   sr200-guix-dev exec tools/boot-profile.sh [KITDIR]
set -u
TOOLS=/home/zacchae/.synaptics/zephyr/guix-zephyr/tools
W=$TOOLS/sr200-guix-dev
HT=/home/zacchae/astra-hosttool/bin/syna-host-tool
KIT="${1:-/home/zacchae/.synaptics/zephyr/guix-zephyr/out/kit-guix/hosttool}"
CAP=/tmp/full-run.log
CMDS=/tmp/prof-cmds.fifo
CAP_SECS="${CAP_SECS:-360}"

cd "$KIT" || exit 1
rm -f "$CAP"; mkfifo "$CMDS" 2>/dev/null || true

# 1) catch the ROM (hammer; the ROM window opens for minutes after a replug,
#    and a replug's FTDI re-enum storm is ridden out by repeated attempts)
caught=0
for i in $(seq 1 240); do
  out=$(timeout 20 "$W" exec "$HT" --transport spi --op ping 2>&1)
  if echo "$out" | grep -q "Host connected to ROM"; then
    echo "ROM caught on try $i $(date +%T)"; caught=1; break
  fi
  if echo "$out" | grep -q "Host connected to APBL"; then
    echo "APBL already up on try $i $(date +%T)"; caught=1; break
  fi
  [ $((i % 30)) -eq 0 ] && echo "...rom wait $i (replug the board any time)"
  sleep 0.5
done
[ "$caught" = 1 ] || { echo "FATAL: ROM never caught in 240 tries"; exit 1; }

# 2) capture relay: pure capture; a sentinel char at CAP_SECS triggers the
#    relay's built-in 2 s silence-exit (self-terminating -- never leaves a
#    stale reader holding the port)
rm -f "$CAP"
( sleep $CAP_SECS; printf 'q' ) | timeout $((CAP_SECS + 30)) "$W" tty /dev/ttyUSB3 115200 > "$CAP" 2>&1 &
CAP_PID=$!
echo "capture started $(date +%T) (pid $CAP_PID, self-terminates ~${CAP_SECS}s)"
# belt-and-braces: the relay must never outlive this script (a stale reader
# steals the console of everything else that opens the port)
trap 'kill "$CAP_PID" 2>/dev/null' EXIT

# 3) apbl -> settle -> ping -> bootm52 -> bootm85
if ! echo "$out" | grep -q "APBL"; then
  echo "=== apbl upload ==="
  up=$(timeout 60 "$W" exec "$HT" --transport spi --op apbl 2>&1 | grep -c "UPLOADED")
  [ "$up" = "3" ] || { echo "FATAL: apbl upload incomplete ($up/3)"; exit 1; }
  echo "=== settle (bare session, 20s) ==="
  timeout 60 "$W" exec "$TOOLS/apbl-settle.py" . 20
fi
echo "=== ping for APBL ==="
ok=0
for i in 1 2 3; do
  p=$(timeout 20 "$W" exec "$HT" --transport spi --op ping 2>&1)
  echo "$p" | grep -q "Host connected to APBL" && { ok=1; break; }
  sleep 3
done
[ "$ok" = 1 ] || { echo "FATAL: APBL never answered ping"; exit 1; }
echo "=== bootm52 ==="
timeout 60 "$W" exec "$HT" --transport spi --op bootm52 ulpcore.subimg.bin 2>&1 | grep -E "RUN_IMG|E:" | head -2
echo "=== bootm85 ==="
timeout 90 "$W" exec "$HT" --transport spi --op bootm85 hpcore.subimg.bin 2>&1 | grep -E "loadaddr|RUN_IMG|E:" | head -3

# 4) v5: no injection here -- profiler_host.py owns the console for jobs.
#    Wait for the app's INITIAL prof> prompt in the capture (the Zephyr
#    shell prints it at startup, no input needed), report BOARD READY,
#    then exit: the EXIT trap releases the capture relay = the port.
#    NOTE: start the first job IMMEDIATELY (within seconds) -- the app's
#    console appears to die some seconds-to-minutes after the last reader
#    closes the port (suspected DTR/hangup); a console-keeper or rapid
#    job succession is the working pattern.
sleep 30   # get well past the app boot
ready=0
for i in $(seq 1 24); do
  if grep -aq "prof>" "$CAP" 2>/dev/null; then
    ready=1; echo "BOARD READY (initial prompt in capture, check $i)"; break
  fi
  sleep 5
done
[ "$ready" = 1 ] || { echo "WARN: no prof> prompt in capture yet (see $CAP)"; exit 1; }
# start the console keeper (write-only fd holder: keeps the line + DTR up
# so the app's console survives after our capture relay closes), then
# release the port NOW (don't wait out the CAP_SECS sentinel)
nohup "$W" exec "$TOOLS/console-keeper.py" /dev/ttyUSB3 >> /tmp/console-keeper.log 2>&1 &
echo "keeper started (pid $!); log /tmp/console-keeper.log"
kill "$CAP_PID" 2>/dev/null
wait "$CAP_PID" 2>/dev/null
echo "=== capture: $CAP ($(wc -c < "$CAP" 2>/dev/null || echo 0) bytes) ==="
grep -aE "prof>|Booting|Jump|APBL version" "$CAP" | head -8
echo "=== port released; keeper holding the line; run profiler_host.py jobs now ==="

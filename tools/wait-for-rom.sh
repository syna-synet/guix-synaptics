#!/run/current-system/profile/bin/bash
# wait-for-rom.sh — poll the UART until the ROM (or an already-running APBL)
# answers, then launch the full hostboot.  Run while the user power-cycles
# the board; the ROM's UART-boot wait window is short, so we catch it live.
#
#   sr200-guix-dev exec tools/wait-for-rom.sh [KITDIR] [PORT] [BAUD] [TRIES]
set -u
W=/home/zacchae/.synaptics/zephyr/guix-zephyr/tools/sr200-guix-dev
HOSTBOOT=/home/zacchae/.synaptics/zephyr/guix-zephyr/tools/hostboot-guix.sh
HT=/home/zacchae/astra-hosttool/bin/syna-host-tool
KIT="${1:-/home/zacchae/.synaptics/zephyr/guix-zephyr/out/kit-guix/hosttool}"
PORT="${2:-3}"
BAUD="${3:-230400}"
TRIES="${4:-300}"
TTY="/dev/ttyUSB$PORT"

cd "$KIT" || { echo "FATAL: no kit $KIT"; exit 1; }

echo "polling $TTY @ $BAUD for ROM/APBL (up to $TRIES tries)..."
for i in $(seq 1 "$TRIES"); do
  R=$(timeout 15 "$W" exec "$HT" --transport uart --port "$TTY" \
        --baud "$BAUD" --op ping 2>&1)
  if echo "$R" | grep -q "Host connected to ROM"; then
    echo ">> ROM caught on try $i — launching hostboot"
    RUN_PROFILE=1 "$W" exec "$HOSTBOOT" "$KIT" "$PORT" "$BAUD"
    exit $?
  fi
  if echo "$R" | grep -q "Host connected to APBL"; then
    echo ">> APBL already up on try $i — launching hostboot (skip apbl upload)"
    RUN_PROFILE=1 "$W" exec "$HOSTBOOT" "$KIT" "$PORT" "$BAUD"
    exit $?
  fi
  # keep a terse trail every 20 tries
  if [ $((i % 20)) -eq 0 ]; then echo "  ...try $i/$TRIES, still silent"; fi
  sleep 0.6
done
echo "FATAL: ROM/APBL never answered in $TRIES tries"
exit 1

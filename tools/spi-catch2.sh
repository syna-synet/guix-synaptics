#!/run/current-system/profile/bin/bash
# spi-catch2.sh — run the ping+apbl ROM catcher; on success, chain into
# hostboot (WAIT=0) which boots APBL (or skips upload if APBL already up),
# bootm52/bootm85, rebinds UART, probes the console, runs the profile.
set -u
TOOLS=/home/zacchae/.synaptics/zephyr/guix-zephyr/tools
W=$TOOLS/sr200-guix-dev
KIT="${1:-/home/zacchae/.synaptics/zephyr/guix-zephyr/out/kit-guix/hosttool}"
WAIT_S="${2:-300}"
TOTAL_S="${3:-900}"
echo "===== spi-catch2: ${TOTAL_S}s of ping-hammer + apbl attempts (kit: $KIT) ====="
"$W" exec "$TOOLS/spi-catch2.py" "$KIT" "$WAIT_S" "$TOTAL_S"
rc=$?
if [ $rc -ne 0 ]; then
  echo "FATAL: ROM never caught (rc=$rc)"
  exit 1
fi
echo ">> ROM/APBL caught -- chaining into hostboot (WAIT=0, SPI)"
WAIT=0 TRANSPORT=spi RUN_PROFILE=1 "$W" exec "$TOOLS/hostboot-guix.sh" "$KIT" 3 230400

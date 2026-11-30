#!/run/current-system/profile/bin/bash
# spi-catch.sh — catch the ROM's post-power-on SPI wait window.
#
# Sequence: wait (up to WAIT_PLUG_S) for the user to plug the board in ->
# unbind ftdi_sio -> open ONE persistent SPI session -> hammer ROM
# version-reads (0.5 s read windows) for CATCH_S -> on first answer,
# hand straight into hostboot (WAIT=0).
#
#   sr200-guix-dev exec tools/spi-catch.sh [KITDIR] [wait_plug_s] [catch_s]
set -u
WT="$(cd "$(dirname "$0")/.." && pwd)"   # the guix-synaptics 'zephyr' worktree
TOOLS=$WT/tools
W=$TOOLS/sr200-guix-dev
KIT="${1:-$WT/out/kit-guix/hosttool}"
WAIT_PLUG_S="${2:-300}"
CATCH_S="${3:-90}"

ATTEMPTS="${ATTEMPTS:-5}"
for attempt in $(seq 1 "$ATTEMPTS"); do
echo "===== spi-catch attempt $attempt/$ATTEMPTS: waiting up to $WAIT_PLUG_S s for the board (un)plug ====="
plugged=0
for i in $(seq 1 $((WAIT_PLUG_S * 2))); do
  if lsusb 2>/dev/null | grep -q "0403:6011"; then
    # Fast path: unbind immediately (kernel bind may still be in flight),
    # then unbind again to catch late-bound interfaces.  Minimizes the
    # plug-to-first-transaction gap (the ROM window is short).
    "$W" exec "$TOOLS/ftdi-modes.sh" spi-fast >/dev/null 2>&1 || true
    sleep 0.3
    "$W" exec "$TOOLS/ftdi-modes.sh" spi-fast >/dev/null 2>&1 || true
    plugged=1
    echo ">>> FTDI detected at $(date +%T), unbind pass done"
    break
  fi
  sleep 0.2
done
[ "$plugged" = 1 ] || { echo "FATAL: FTDI never appeared / would not unbind"; exit 1; }

echo "===== hammering ROM version-reads for $CATCH_S s ====="
"$W" exec "$TOOLS/spi-catch.py" "$KIT" 5 "$CATCH_S"
rc=$?
if [ $rc -ne 0 ]; then
  echo ">> no answer in ${CATCH_S}s (rc=$rc); re-arming for the next plug-in"
  sleep 1
  continue
fi

echo ">> ROM/APBL CAUGHT -- launching hostboot (WAIT=0, SPI) at $(date +%T)"
WAIT=0 TRANSPORT=spi RUN_PROFILE=1 "$W" exec "$TOOLS/hostboot-guix.sh" "$KIT" 3 230400
exit $?
done
echo "FATAL: ROM never answered in $ATTEMPTS plug-in cycles"
exit 1

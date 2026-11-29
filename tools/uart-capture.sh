#!/run/current-system/profile/bin/bash
# uart-capture.sh — bounded raw capture of one or more ttyUSB ports.
#
#   uart-capture.sh <secs> <baud> <port> [port ...]
#
# Captures each port in parallel for <secs> seconds, writing
# /tmp/uartcap_<port>_<baud>.log per port.  Run as root (via the wrapper)
# so the dialout-only ports open.  Used to see raw board boot output.
set -u
secs="${1:?usage: uart-capture.sh <secs> <baud> <port> [port...]}"
baud="${2:?usage: uart-capture.sh <secs> <baud> <port> [port...]}"
shift 2
[ $# -ge 1 ] || { echo "need at least one port"; exit 2; }

pids=""
for p in "$@"; do
  tty="/dev/ttyUSB$p"
  out="/tmp/uartcap_${p}_${baud}.log"
  [ -e "$tty" ] || { echo "no such port $tty (skip)"; continue; }
  rm -f "$out"
  stty -F "$tty" "$baud" raw -echo 2>/dev/null
  ( timeout "$secs" cat "$tty" > "$out" 2>/dev/null ) &
  pids="$pids $!"
done
wait $pids 2>/dev/null
echo "=== captures (${secs}s @ ${baud}) ==="
for p in "$@"; do
  out="/tmp/uartcap_${p}_${baud}.log"
  if [ -f "$out" ]; then
    echo "port $p: $(wc -c < "$out") bytes -> $out"
  else
    echo "port $p: (no file)"
  fi
done

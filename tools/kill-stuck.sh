#!/run/current-system/profile/bin/bash
# kill-stuck — kill stale root processes holding the FTDI ttys (old capture
# relays, orphaned boot-profile scripts).  One reader per tty: a stale relay
# silently steals the console output of anything else that opens the port.
#
#   kill-stuck [pattern]     (default pattern: sr200-guix-dev tty)
set -u
PATTERN="${1:-sr200-guix-dev tty}"

stale () {
  ps -eo pid=,user=,args= | awk -v pat="$PATTERN" \
    '$2=="root" && index($0, pat) {print $1}'
}

for pid in $(stale); do
  [ "$pid" = "$$" ] && continue
  kill "$pid" 2>/dev/null && echo "killed $pid"
done
sleep 1
for pid in $(stale); do
  [ "$pid" = "$$" ] && continue
  kill -9 "$pid" 2>/dev/null && echo "KILLED -9 $pid"
done
# orphaned boot-profile orchestrators (stuck in wait on the dead relay);
# capture pids first so the pattern can't match its own pipeline
for pid in $(ps -eo pid=,user=,args= | awk '$2=="root" && index($0, "boot-profile.sh") {print $1}'); do
  [ "$pid" = "$$" ] && continue
  kill -9 "$pid" 2>/dev/null && echo "KILLED boot-profile $pid"
done
echo "done"

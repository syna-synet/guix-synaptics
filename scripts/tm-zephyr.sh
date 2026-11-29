#!/bin/sh
# tm-zephyr.sh — guix time-machine wrapper for the SR257 firmware
# channel set (channels-zephyr.scm: guix-zephyr + this worktree).
#
# file:// channel checkout caches (~/.cache/guix/checkouts/<hash>) go
# STALE: update-cached-checkout skips the fetch when origin/HEAD
# exists, so builds silently use an old commit.  This wrapper clears
# the caches of BOTH file:// channels before every run, so each
# channel tracks its committed HEAD.  Commit before running.
#
# Usage:
#   ./scripts/tm-zephyr.sh refresh
#   ./scripts/tm-zephyr.sh build zephyr-npu-profiler-sr257-rdk-cm85
set -e
cd "$(dirname "$0")/.."

SELF="$(pwd)"
GZ="$HOME/.synaptics/guix/guix-zephyr"

for d in ~/.cache/guix/checkouts/*/; do
  [ -d "$d" ] || continue
  url=$(git -C "$d" remote get-url origin 2>/dev/null || true)
  case "$url" in
    file://$SELF*|file://$SELF) rm -rf "$d" ;;
    file://$GZ*|file://$GZ) rm -rf "$d" ;;
  esac
done

exec guix time-machine -C channels-zephyr.scm -- "$@"

#!/bin/sh
# tm.sh — guix time-machine wrapper for the guix-synaptics channel.
#
# The file:// channel's checkout cache (~/.cache/guix/checkouts/<hash>)
# goes STALE: update-cached-checkout skips the fetch when origin/HEAD
# exists, so builds silently use an old commit.  This wrapper clears
# the guix-synaptics checkout cache before every run, so the channel
# always tracks the committed HEAD.  Commit before running.
#
# Usage:
#   ./scripts/tm.sh describe            # channel status
#   ./scripts/tm.sh build -n torq-compiler
#   ./scripts/tm.sh build torq-compiler
#   ./scripts/tm.sh shell torq-compiler -- torq-compile ...
set -e
cd "$(dirname "$0")/.."

# Find the checkout-cache dir whose origin is this repository.
for d in ~/.cache/guix/checkouts/*/; do
  [ -d "$d" ] || continue
  url=$(git -C "$d" remote get-url origin 2>/dev/null || true)
  case "$url" in
    file://$(pwd)*|file://$(pwd)) rm -rf "$d" ;;
  esac
done

exec guix time-machine -C .guix-channels -- "$@"

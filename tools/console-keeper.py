#!/usr/bin/env python3
"""console-keeper.py — hold the CM85 console line open between profiler jobs.

The app's console appears to die some seconds-to-minutes after the LAST
reader closes the port (suspected DTR/hangup deassert on line close).  The
keeper opens the tty O_WRONLY (never reads — so it cannot steal data from
the job's pyserial session, which stays the sole reader) and keeps the line
+ modem bits alive indefinitely.

Run (root, via the wrapper):
  tools/sr200-guix-dev exec tools/console-keeper.py [tty]
Stop:
  tools/sr200-guix-dev exec tools/kill-stuck.sh console-keeper
"""
import os
import sys
import termios
import time


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyUSB3"
    fd = os.open(path, os.O_WRONLY | os.O_NOCTTY)
    try:
        t = termios.tcgetattr(fd)
        termios.cfmakeraw(t)
        t[0] |= termios.CLOCAL
        t[0] = (t[0] & ~termios.CBAUD) | termios.B115200
        t[1] = (t[1] & ~termios.CBAUD) | termios.B115200
        termios.tcsetattr(fd, termios.TCSANOW, t)
    except Exception as e:  # line may already be configured; keep holding
        print(f"keeper: termios setup note: {e}", file=sys.stderr)
    print(f"keeper: holding {path} open (pid {os.getpid()}); "
          f"stop with: kill-stuck.sh console-keeper", flush=True)
    try:
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        pass
    os.close(fd)
    print("keeper: released", flush=True)


if __name__ == "__main__":
    main()

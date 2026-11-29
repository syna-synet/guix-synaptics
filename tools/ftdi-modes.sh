#!/run/current-system/profile/bin/bash
# ftdi-modes.sh — manage the FT4232H (0403:6011) between kernel ftdi_sio
# (4-UART, ttyUSB*) and free-for-pyftdi (MPSSE/SPI) states; plus cleanup
# of stuck root host-tool processes.  Run as root (via the wrapper).
#
#   ftdi-modes.sh status | spi | uart | kill-stuck
#
#  spi        : unbind ftdi_sio (ttyUSB* disappear; pyftdi can drive SPI)
#  uart       : rebind ftdi_sio (ttyUSB0-3 come back)
#  kill-stuck : kill hung syna host-tool / runner processes (root only)
set -u
VIDPID="0403:6011"
drv="/sys/bus/usb/drivers/ftdi_sio"

# ftdi_sio binds per-interface: <bus-port>:<bus>.<n>  (e.g. 1-9.2:1.1)
# idVendor lives on the parent device dir (1-9.2), not the binding entry.
ftdi_parent () {
  for d in /sys/bus/usb/devices/[0-9]*; do
    [ "$(cat "$d/idVendor" 2>/dev/null):$(cat "$d/idProduct" 2>/dev/null)" = "$VIDPID" ] && { echo "$d"; return 0; }
  done
  return 1
}
bound_ifs () {  # list ftdi_sio binding entries belonging to our FTDI
  local parent
  parent=$(ftdi_parent) || return 0
  local base="${parent##*/}"   # e.g. 1-9.2
  for e in "$drv"/"$base":*; do
    [ -e "$e" ] && echo "$e"
  done
}

case "${1:-status}" in
  status)
    n=0
    for e in $(bound_ifs); do echo "ftdi_sio bound: $(basename "$e")"; n=1; done
    [ "$n" = 0 ] && echo "ftdi_sio NOT bound (free for pyftdi)"
    ls /dev/ttyUSB* 2>/dev/null | sed 's/^/  /'
    ;;
  spi)
    killed=0
    for e in $(bound_ifs); do
      echo "$(basename "$e")" > "$drv/unbind"
      echo "unbound $(basename "$e")"
    done
    sleep 1
    echo "ttyUSB nodes now: $(ls /dev/ttyUSB* 2>/dev/null | wc -l)"
    ;;
  spi-fast)
    for e in $(bound_ifs); do
      echo "$(basename "$e")" > "$drv/unbind"
    done
    ;;
  spi-fast-a)
    # unbind ONLY interface 0 (channel A = SPI boot), leave B/C/D as UART
    parent=$(ftdi_parent) || return 1
    base="${parent##*/}"
    if [ -e "$drv/$base:1.0" ]; then
      echo "$base:1.0" > "$drv/unbind"
      echo "unbound $base:1.0 (SPI channel A)"
    else
      echo "$base:1.0 not bound"
    fi
    ;;
  uart)
    parent=$(ftdi_parent) || { echo "FTDI not present"; exit 1; }
    base="${parent##*/}"
    # bind per-interface: a bulk "VID:PID" bind can leave interfaces
    # unprobed (observed after pyftdi claim churn).
    for n in 1.0 1.1 1.2 1.3; do
      [ -e "$drv/$base:$n" ] || echo "$base:$n" > "$drv/bind" 2>/dev/null
    done
    sleep 1
    n_ok=0
    for n in 1.0 1.1 1.2 1.3; do [ -e "$drv/$base:$n" ] && n_ok=$((n_ok+1)); done
    if [ "$n_ok" -lt 4 ]; then
      echo "only $n_ok/4 bound -- USB reset and retry"
      echo "$base" > /sys/bus/usb/devices/"$base"/authorized 2>/dev/null || true
      sleep 2
      for n in 1.0 1.1 1.2 1.3; do
        [ -e "$drv/$base:$n" ] || echo "$base:$n" > "$drv/bind" 2>/dev/null
      done
      sleep 1
    fi
    echo "ttyUSB nodes now: $(ls /dev/ttyUSB* 2>/dev/null | wc -l)"
    ;;
  kill-stuck)
    pkill -9 -f "syna-host-tool-runner.py" 2>/dev/null && echo "killed runner(s)"
    pkill -9 -f "syna_mcu_host_tool.py" 2>/dev/null && echo "killed host tool(s)"
    pkill -9 -f "sr200-guix-dev tty" 2>/dev/null && echo "killed tty relay(s)"
    pkill -9 -f "spi-catch" 2>/dev/null && echo "killed catcher(s)"
    pkill -9 -f "boot-profile.sh" 2>/dev/null && echo "killed boot-profile"
    sleep 1
    ps -eo pid,user,cmd | grep -E "syna|hosttool" | grep -v grep | head -3
    echo "kill-stuck done"
    ;;
  *) echo "usage: ftdi-modes.sh status|spi|uart|kill-stuck"; exit 2 ;;
esac

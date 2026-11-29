#!/usr/bin/env python3
"""spi-catch2.py — ROM catcher that ALTERNATES ping hammering with real
`apbl` upload attempts.  The documented SPI flow is power-cycle -> `--op
apbl` directly; a ROM that answers uploads but not version reads is caught
by the apbl attempts.  On success (apbl UPLOADED, or ping answered), exit 0;
the shell wrapper then runs hostboot WAIT=0 which sees APBL/ROM and proceeds.

Usage (root, via wrapper): spi-catch2.py <kitdir> [wait_s] [total_s]
"""
import ctypes.util, glob, os, subprocess, sys, time

_cands = sorted(glob.glob("/gnu/store/*-libusb-1.0*/lib/libusb-1.0.so.0*"))
if _cands:
    _orig = ctypes.util.find_library
    def _find(name):
        return _cands[0] if name in ("libusb-1.0", "usb-1.0") else _orig(name)
    ctypes.util.find_library = _find

import struct
import usb.core

KIT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "out", "kit-guix", "hosttool")
WAIT_S = int(sys.argv[2]) if len(sys.argv) > 2 else 60
TOTAL_S = int(sys.argv[3]) if len(sys.argv) > 3 else 900
HT = "/home/zacchae/astra-hosttool/bin/syna-host-tool"

sys.path.insert(0, KIT)
import importlib.util
spec = importlib.util.spec_from_file_location("ht", os.path.join(KIT, "syna_mcu_host_tool.py"))
ht = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ht)

def ftdi_present():
    try:
        if usb.core.find(idVendor=0x0403, idProduct=0x6011) is not None:
            return True
    except Exception:
        pass
    try:
        out = subprocess.run(["lsusb"], capture_output=True, timeout=3).stdout
        if b"0403:6011" in out:
            return True
    except Exception:
        pass
    return False

def wait_ftdi_stable(window_s, stable=3):
    end = time.time() + window_s
    seen = 0
    while time.time() < end:
        if ftdi_present():
            seen += 1
            if seen >= stable:
                return True
        else:
            seen = 0
        time.sleep(0.3)
    return False

def open_session():
    transport = ht.PyFtdiTransport(device_url=ht._resolve_pyftdi_url(0), mode="spi", clock_hz=1000000)
    transport.open()
    return transport

def hammer(transport, seconds):
    """Send version reads for ~seconds; return 'ROM'/'APBL' on answer."""
    HDR = struct.pack("<BBBB I I I I I I I",
                      ht.HOST_SYNC1, ht.HOST_SYNC2, ht.SERVICE_ID_BOOT,
                      ht.OPCODE_ROM_VERSION, 0, 0, 0, 0, 0, 0, 0)
    end = time.time() + seconds
    n = 0
    while time.time() < end:
        n += 1
        transport.reset_input_buffer()
        transport.reset_output_buffer()
        transport.write(HDR)
        transport.flush()
        buf = bytearray()
        rd_end = time.time() + 0.5
        while time.time() < rd_end:
            chunk = transport.read(64)
            if chunk:
                buf.extend(chunk)
            else:
                time.sleep(0.02)
        i = 0
        while i + 8 <= len(buf):
            if buf[i] == ht.HOST_SYNC1 and buf[i + 1] == ht.HOST_SYNC2:
                val = struct.unpack("<I", buf[i + 4:i + 8])[0]
                sval = val if val < 0x80000000 else val - 0x100000000
                if sval == -3:
                    print(f"[catch2] APBL answered ping (try {n})", flush=True)
                    return "APBL"
                print(f"[catch2] ROM answered ping: 0x{val:08X} (try {n})", flush=True)
                return "ROM"
            i += 1
        time.sleep(0.05)
    return None

def try_apbl():
    """Run the documented `--op apbl` with a bounded budget."""
    try:
        out = subprocess.run([HT, "--transport", "spi", "--op", "apbl"],
                             cwd=KIT, capture_output=True, text=True, timeout=25)
        text = out.stdout + out.stderr
    except subprocess.TimeoutExpired:
        print("[catch2] apbl attempt timed out (25s)", flush=True)
        return False
    for line in text.splitlines():
        if any(k in line for k in ("UPLOADED", "Uploading", "Transfer", "E:", "W:", "Error")):
            print(f"[catch2] apbl: {line.strip()[:110]}", flush=True)
    if "UPLOADED" in text:
        print("[catch2] APBL UPLOAD SUCCEEDED", flush=True)
        return True
    return False

print(f"[catch2] waiting up to {WAIT_S}s for FTDI...", flush=True)
if not wait_ftdi_stable(WAIT_S, stable=1):
    print("[catch2] FTDI never appeared", flush=True)
    sys.exit(1)
time.sleep(2.0)
transport = None
t_end = time.time() + TOTAL_S
apbl_count = 0
while time.time() < t_end:
    if transport is None:
        try:
            transport = open_session()
            print("[catch2] session open", flush=True)
        except Exception as e:
            print(f"[catch2] open failed ({e}); retry in 4s", flush=True)
            time.sleep(4)
            if not wait_ftdi_stable(60, stable=3):
                print("[catch2] FTDI lost; waiting for replug...", flush=True)
                if not wait_ftdi_stable(min(300, max(30, t_end - time.time())), stable=3):
                    break
            continue
    res = hammer(transport, 8)
    if res:
        try: transport.close()
        except Exception: pass
        sys.exit(0)
    # apbl attempt: needs the session closed (one pyftdi session per chip)
    try: transport.close()
    except Exception: pass
    transport = None
    apbl_count += 1
    if try_apbl():
        sys.exit(0)
    time.sleep(1)

print(f"[catch2] no answer after {apbl_count} apbl attempts; giving up", flush=True)
sys.exit(1)

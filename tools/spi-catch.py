#!/usr/bin/env python3
"""spi-catch.py — persistent ROM catcher with in-process replug recovery.

Opens one SPI session and hammers ROM version-reads (0.5 s read windows)
for CATCH_S seconds.  On device loss (user unplugging) it waits for the
re-plug, unbinds ftdi_sio (sysfs, as root), re-opens the session within
~1-2 s, and resumes hammering.  Exits 0 on first ROM (version) or APBL
(rc=-3) answer, 1 on timeout.

Usage (root, via wrapper): spi-catch.py <kitdir> [wait_s] [catch_s]
"""
import ctypes.util, glob, os, struct, sys, time

_cands = sorted(glob.glob("/gnu/store/*-libusb-1.0*/lib/libusb-1.0.so.0*"))
if _cands:
    _orig = ctypes.util.find_library
    def _find(name):
        return _cands[0] if name in ("libusb-1.0", "usb-1.0") else _orig(name)
    ctypes.util.find_library = _find

import usb.core

KIT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "out", "kit-guix", "hosttool")
KIT = sys.argv[1] if len(sys.argv) > 1 else KIT
WAIT_S = int(sys.argv[2]) if len(sys.argv) > 2 else 60
CATCH_S = int(sys.argv[3]) if len(sys.argv) > 3 else 600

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
    # cross-check with a fresh libusb context (immune to stale contexts)
    try:
        import subprocess
        out = subprocess.run(["lsusb"], capture_output=True, timeout=3).stdout
        if b"0403:6011" in out:
            return True
    except Exception:
        pass
    return False

def wait_ftdi_stable(window_s, stable=3):
    """Poll until FTDI detected 'stable' consecutive times, or window expires."""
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

def unbind_ftdi_sio():
    """Unbind ftdi_sio from all interfaces of our FTDI (root, sysfs)."""
    drv = "/sys/bus/usb/drivers/ftdi_sio"
    try:
        parent = None
        for d in glob.glob("/sys/bus/usb/devices/[0-9]*"):
            try:
                v = open(os.path.join(d, "idVendor")).read().strip()
                p = open(os.path.join(d, "idProduct")).read().strip()
            except OSError:
                continue
            if v == "0403" and p == "6011":
                parent = d
                break
        if not parent:
            return
        base = os.path.basename(parent.rstrip("/"))
        for e in glob.glob(os.path.join(drv, base + ":*")):
            try:
                with open(os.path.join(drv, "unbind"), "w") as f:
                    f.write(os.path.basename(e) + "\n")
            except OSError:
                pass
    except Exception as ex:
        print(f"[catch] unbind error: {ex}", flush=True)

def open_session(url):
    transport = ht.PyFtdiTransport(device_url=url, mode="spi", clock_hz=1000000)
    transport.open()
    return transport

print(f"[catch] waiting up to {WAIT_S}s for FTDI...", flush=True)
if not wait_ftdi_stable(WAIT_S, stable=1):
    print("[catch] FTDI never appeared; giving up", flush=True)
    sys.exit(1)
time.sleep(2.0)   # let the kernel finish enumeration; pyftdi detaches its own interface
url = ht._resolve_pyftdi_url(0)
print(f"[catch] SPI url: {url}", flush=True)
transport = open_session(url)
print("[catch] SPI session open -- hammering version reads", flush=True)

HDR = struct.pack("<BBBB I I I I I I I",
                  ht.HOST_SYNC1, ht.HOST_SYNC2, ht.SERVICE_ID_BOOT,
                  ht.OPCODE_ROM_VERSION, 0, 0, 0, 0, 0, 0, 0)
t_end = time.time() + CATCH_S
n = 0
while time.time() < t_end:
    n += 1
    try:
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
    except Exception as e:
        print(f"[catch] device lost ({type(e).__name__}); waiting for re-plug...", flush=True)
        try:
            transport.close()
        except Exception:
            pass
        window = min(180, max(30, t_end - time.time()))
        if not wait_ftdi_stable(window, stable=3):
            if time.time() >= t_end:
                break
            print("[catch] device never came back stably; giving up", flush=True)
            break
        print("[catch] FTDI back -- settling 2s (no unbind; pyftdi detaches itself)", flush=True)
        time.sleep(2.0)
        # After a re-plug the FTDI re-enumerates several times over
        # ~20-40 s (USB retraining storm); opens fail with ENODEV during
        # it.  Retry patiently through the storm.
        reopened = False
        for attempt in range(15):
            t0 = time.time()
            try:
                transport = open_session(ht._resolve_pyftdi_url(0))
                print(f"[catch] session re-opened in {time.time()-t0:.1f}s -- resuming", flush=True)
                reopened = True
                break
            except Exception as e2:
                print(f"[catch] reopen attempt {attempt+1}/15 failed ({e2}); retry in 5s", flush=True)
                time.sleep(5)
        if not reopened:
            print("[catch] reopen failed 15x; giving up", flush=True)
            break
        continue
    i = 0
    while i + 8 <= len(buf):
        if buf[i] == ht.HOST_SYNC1 and buf[i + 1] == ht.HOST_SYNC2:
            val = struct.unpack("<I", buf[i + 4:i + 8])[0]
            sval = val if val < 0x80000000 else val - 0x100000000
            if sval == -3:
                print(f"[catch] APBL ANSWERED after {n} tries", flush=True)
                transport.close()
                sys.exit(0)
            print(f"[catch] ROM ANSWERED after {n} tries: version=0x{val:08X}", flush=True)
            transport.close()
            sys.exit(0)
        i += 1
    if n % 20 == 0:
        print(f"[catch] ...{n} tries, still silent", flush=True)
    time.sleep(0.05)

print(f"[catch] no answer in {n} tries / {CATCH_S}s", flush=True)
try:
    transport.close()
except Exception:
    pass
sys.exit(1)

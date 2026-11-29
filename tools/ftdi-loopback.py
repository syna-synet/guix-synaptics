#!/usr/bin/env python3
"""FTDI MPSSE internal loopback test (DO->DI inside the chip): proves the
pyftdi/SPI path drives and reads without the board. Run as root via wrapper."""
import ctypes.util, glob, sys
_cands = sorted(glob.glob("/gnu/store/*-libusb-1.0*/lib/libusb-1.0.so.0*"))
if _cands:
    _orig = ctypes.util.find_library
    def _find(name):
        return _cands[0] if name in ("libusb-1.0", "usb-1.0") else _orig(name)
    ctypes.util.find_library = _find

import time
from pyftdi.spi import SpiController
url = sys.argv[1] if len(sys.argv) > 1 else "ftdi://0x0403:0x6011/1"
ctrl = SpiController()
t0 = time.time()
ctrl.configure(url)
print(f"configure ok ({time.time()-t0:.1f}s)", flush=True)
port = ctrl.get_port(cs=0, freq=1000000, mode=0)
print("get_port ok", flush=True)
ctrl.ftdi.enable_loopback_mode(True)
time.sleep(0.05)
port.write(b"\x12\x34\x56\x78", start=True, stop=True)
data = port.read(4, start=True, stop=True)
ctrl.ftdi.enable_loopback_mode(False)
ctrl.terminate()
print(f"loopback data: {bytes(data).hex()}")
print("LOOPBACK-OK" if bytes(data).hex() == "12345678" else "LOOPBACK-MISMATCH")

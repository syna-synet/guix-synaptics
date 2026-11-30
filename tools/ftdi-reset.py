#!/usr/bin/env python3
"""USB-reset the FT4232H (clears half-configured MPSSE state left by a
killed pyftdi session).  Run as root via the wrapper."""
import ctypes.util, glob, sys
_cands = sorted(glob.glob("/gnu/store/*-libusb-1.0*/lib/libusb-1.0.so.0*"))
if _cands:
    _orig = ctypes.util.find_library
    def _find(name):
        return _cands[0] if name in ("libusb-1.0", "usb-1.0") else _orig(name)
    ctypes.util.find_library = _find

import usb.core
dev = usb.core.find(idVendor=0x0403, idProduct=0x6011)
if dev is None:
    print("FTDI 0403:6011 not found")
    sys.exit(1)
try:
    dev.detach_kernel_driver(0)
except (NotImplementedError, usb.core.USBError):
    pass
dev.reset()
print("FTDI reset done")

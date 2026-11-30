#!/usr/bin/env python3
"""apbl-settle.py — open a bare SPI session, hold it for SETTLE_S, close.

Triggers the ROM->APBL handoff (which happens when the next SPI session
opens) and lets APBL's flash-probe init finish BEFORE any command is
sent: a setup packet arriving too early wedges APBL's SPI slave
(west-agent quirk note).

Usage (root, via wrapper): apbl-settle.py <kitdir> [settle_s]
"""
import ctypes.util, glob, os, sys, time

_cands = sorted(glob.glob("/gnu/store/*-libusb-1.0*/lib/libusb-1.0.so.0*"))
if _cands:
    _orig = ctypes.util.find_library
    def _find(name):
        return _cands[0] if name in ("libusb-1.0", "usb-1.0") else _orig(name)
    ctypes.util.find_library = _find

_WT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KIT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(_WT, "out", "kit-guix", "hosttool")
SETTLE_S = int(sys.argv[2]) if len(sys.argv) > 2 else 20

sys.path.insert(0, KIT)
import importlib.util
spec = importlib.util.spec_from_file_location("ht", os.path.join(KIT, "syna_mcu_host_tool.py"))
ht = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ht)

url = ht._resolve_pyftdi_url(0)
transport = ht.PyFtdiTransport(device_url=url, mode="spi", clock_hz=1000000)
transport.open()
print(f"[settle] bare SPI session open ({url}); holding {SETTLE_S}s for APBL init", flush=True)
time.sleep(SETTLE_S)
transport.close()
print("[settle] session closed", flush=True)

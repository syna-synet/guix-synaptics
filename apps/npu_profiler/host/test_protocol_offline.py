#!/usr/bin/env python3
"""Offline protocol test for profiler_host.py: a reactive fake board.

Run:  python3 test_protocol_offline.py
Exercises the full job: prompt probe, model stream (prof recv), input
stream (prof recvinput), runs/warmup/go (PROFILER_JSON + OUTPUTS_JSON),
and the output dump (OUT:BEGIN/raw/OUT:END with crc32 verification).
"""
import json
import sys
import threading
import time
import types
import zlib


def install_fake_serial():
    registry = {}

    class FakeSerial:
        def __new__(cls, port, baud, timeout=0.25):
            if port in registry:
                return registry[port]
            inst = super().__new__(cls)
            inst.read_queue = []
            inst.tx = b""
            registry[port] = inst
            return inst

        def __init__(self, *a, **kw):
            pass

        def write(self, b):
            self.tx += b

        def flush(self):
            pass

        def reset_input_buffer(self):
            self.read_queue = []

        def read(self, n):
            if self.read_queue:
                return self.read_queue.pop(0)[:n]
            time.sleep(0.005)
            return b""

        def close(self):
            pass

    mod = types.ModuleType("serial")
    mod.Serial = FakeSerial
    sys.modules["serial"] = mod
    return registry, mod


def main():
    registry, fakeser = install_fake_serial()
    import profiler_host as ph

    model = b"PK\x03\x04" + bytes(range(256)) * 20
    inp = bytes(102400)
    out0 = b"\x00" * 795 + b"face-out-marker"
    out1 = bytes(3180)
    crc = lambda b: ("0x%08x" % (zlib.crc32(b) & 0xFFFFFFFF)).encode()

    s = fakeser.Serial("fake", 115200)
    stage = [0]

    def react():
        tx = s.tx

        def need(b):
            return b in tx
        if stage[0] == 0 and need(b"\r"):
            s.read_queue.append(b"prof> ")
            stage[0] = 1
        if stage[0] == 1 and need(b"prof recv %d t" % len(model)):
            s.read_queue += [b"RX:READY %d\r\n" % len(model)]
            stage[0] = 2
        if stage[0] == 2 and model in tx:
            time.sleep(0.05)
            s.read_queue += [
                b"RX:OK %d crc=%s\r\n" % (len(model), crc(model)),
                b"RX:OK model %d load_ms=1\r\n" % len(model),
                b"input ready (synthetic, %d bytes)\r\nprof> " % len(inp)]
            stage[0] = 3
        if stage[0] == 3 and need(b"prof recvinput %d" % len(inp)):
            s.read_queue += [b"RX:READY %d\r\n" % len(inp)]
            stage[0] = 4
        if stage[0] == 4 and inp in tx:
            time.sleep(0.05)
            s.read_queue += [
                b"RX:OK %d crc=%s\r\n" % (len(inp), crc(inp)),
                b"RX:OK input %d bytes (source: file)\r\nprof> " % len(inp)]
            stage[0] = 5
        if stage[0] == 5 and need(b"prof runs 5"):
            s.read_queue += [b"timed runs = 5\r\nprof> "]
            stage[0] = 6
        if stage[0] == 6 and need(b"prof warmup 1"):
            s.read_queue += [b"warmup runs = 1\r\nprof> "]
            stage[0] = 7
        if stage[0] == 7 and need(b"prof go"):
            rep = {"evt": "profiler", "model": "t", "ok": 5, "fail": 0,
                   "mean_us": 4449.5}
            s.read_queue += [
                b"  1/5\r\n",
                b"PROFILER_JSON %s\r\n" % json.dumps(rep).encode(),
                b"OUTPUTS_JSON %s\r\n" % json.dumps([
                    {"name": "output_0", "bytes": len(out0)},
                    {"name": "output_1", "bytes": len(out1)}]).encode(),
                b"prof> "]
            stage[0] = 8
        if stage[0] == 8 and need(b"prof dump all"):
            s.read_queue += [
                b"OUT:BEGIN 0 output_0 %d %s\r\n" % (len(out0), crc(out0)),
                out0, b"OUT:END 0\r\n",
                b"OUT:BEGIN 1 output_1 %d %s\r\n" % (len(out1), crc(out1)),
                out1, b"OUT:END 1\r\nprof> "]
            stage[0] = 9

    stop = [False]

    def board():
        while not stop[0]:
            react()
            time.sleep(0.002)

    threading.Thread(target=board, daemon=True).start()

    job = ph.Job("t", model, inp, 5, 1, True)
    res = ph.run_job(job, "fake", 115200, output_dir="/tmp/prof-test-out",
                     log=lambda m: None)
    stop[0] = True

    assert res["report"]["ok"] == 5, res["report"]
    assert res["outputs"]["output_0"] == out0
    assert res["outputs"]["output_1"] == out1
    assert model in s.tx and inp in s.tx
    # host sends crc as bare %08x (no 0x prefix); board strtoul base 16
    raw_crc = lambda b: ("%08x" % (zlib.crc32(b) & 0xFFFFFFFF)).encode()
    assert (b"prof recv %d t " % len(model)) + raw_crc(model) + b"\r" in s.tx
    assert (b"prof recvinput %d " % len(inp)) + raw_crc(inp) + b"\r" in s.tx
    print("OFFLINE PROTOCOL TEST: PASS  (timings %s)" % res["timings"])


if __name__ == "__main__":
    main()

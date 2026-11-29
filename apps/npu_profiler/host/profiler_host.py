#!/usr/bin/env python3
"""profiler_host.py — real-silicon NPU profiling service (SR257 RDK, CM85).

Three programs in one, one job type:

  run     Drive the board directly.  The machine WITH the SR200 runs this
          (as root, or via tools/sr200-guix-dev exec):
            profiler_host.py run --model m.vmfb [--input in.raw] \
                [--output-dir d] [--runs 100] [--warmup 3]
          Streams the model (and optionally a sample input tensor) over the
          CM85 console UART, profiles on the SyNPU, and returns the JSON
          metrics report plus — when --output-dir is given — the REAL output
          tensor bytes from the chip (one file per output).

  serve   TCP job server for the rest of the secure network (machines
          WITHOUT an SR200).  Same job, submitted over TCP:
            profiler_host.py serve --listen 0.0.0.0:8790
          Request:  {"name","model_b64","input_b64"?,"runs"?,"warmup"?,"want_outputs"?}
          Reply:    {"ok":true,"report":{...},"outputs":{"out_0":b64,...},
                     "timings":{...}}   or   {"ok":false,"error":...}
          The board console is probed while idle (keepalive + liveness); a
          dead board is reported, and the fix is: replug USB-C, run
          tools/boot-profile.sh, and the next job picks it up.

  remote  Client for `serve` — takes the SAME inputs as `run`:
            profiler_host.py remote --host sr200-host --model m.vmfb \
                [--input in.raw] [--output-dir d] [--runs 100] [--warmup 3]

Board protocol (see main.cpp; all markers via shell_print — this image has
NO log backend, LOG lines are dropped):
  prof recv <len> <name> <crc32hex>   -> RX:READY <len> -> <raw> -> RX:OK
  prof recvinput <len> <crc32hex>     -> RX:READY <len> -> <raw> -> RX:OK
  prof runs <n> / prof warmup <n> / prof go
                                       -> PROFILER_JSON {single line}
                                       -> OUTPUTS_JSON [{"name":..,"bytes":..},..]
  prof dump all                        -> per output:
       OUT:BEGIN <idx> <name> <len> <crc32hex>  <len raw bytes>  OUT:END <idx>

The 'prof> ' prompt marks command completion; the console driver always
drains to the prompt after each command (the shell serializes everything).
"""

import argparse
import base64
import csv
import json
import os
import select
import socket
import sys
import time
import zlib

DEFAULT_SERIAL_PORT = "/dev/ttyUSB3"   # FT4232H channel D = LP UART0 = CM85
DEFAULT_BAUD = 115200                  # matches the app's console DT
SERVE_HOST = "0.0.0.0"
SERVE_PORT = 8790
KEEPALIVE_S = 60                       # idle console probe interval in serve
CHUNK = 8192                           # UART stream chunk

CSV_FIELDS = ["time", "model", "src", "input", "model_bytes", "load_ms",
              "runs", "ok", "fail", "min_us", "mean_us", "max_us", "std_us",
              "p50_us", "p90_us", "p99_us", "throughput_fps",
              "cpu_mhz", "tick_hz"]


def append_csv(path, rec):
    if not path:
        return
    new = not os.path.exists(path) or os.path.getsize(path) == 0
    with open(path, "a", newline="") as f:
        w = csv.DictWriter(f, CSV_FIELDS, extrasaction="ignore")
        if new:
            w.writeheader()
        w.writerow({"time": time.time(), **rec})


class BoardDown(Exception):
    pass


class ProtocolError(Exception):
    pass


# --------------------------------------------------------------------------
# job
# --------------------------------------------------------------------------

class Job:
    def __init__(self, name, model_bytes, input_bytes=None, runs=100,
                 warmup=3, want_outputs=False):
        self.name = name
        self.model_bytes = model_bytes
        self.input_bytes = input_bytes
        self.runs = runs
        self.warmup = warmup
        self.want_outputs = want_outputs


def job_from_files(name, model_path, input_path, runs, warmup, want_outputs):
    model = open(model_path, "rb").read()
    if model[:4] != b"PK\x03\x04":
        print(f"# warning: {model_path} does not start with the IREE "
              f"flatbuffer magic — sure it's a .vmfb?", file=sys.stderr)
    data = open(input_path, "rb").read() if input_path else None
    return Job(name, model, data, runs, warmup, want_outputs)


# --------------------------------------------------------------------------
# console driver
# --------------------------------------------------------------------------

class SerialConsole:
    def __init__(self, port, baud=DEFAULT_BAUD):
        try:
            import serial
        except ImportError:
            sys.exit("pyserial required (host venv /home/zacchae/astra-hosttool)")
        self.ser = serial.Serial(port, baud, timeout=0.25)
        self.baud = baud
        self.buf = b""

    def close(self):
        self.ser.close()

    # -- primitives --------------------------------------------------------

    def _read_until(self, markers, timeout, drain_first=False):
        """Read until any marker (bytes) is seen.  Returns (marker, seen)."""
        if drain_first:
            self.buf = b""
            self.ser.reset_input_buffer()
        deadline = time.monotonic() + timeout
        seen = b""
        while time.monotonic() < deadline:
            for m in markers:
                if m in self.buf:
                    return m.decode(), seen.decode("utf-8", "replace")
            chunk = self.ser.read(4096)
            if chunk:
                self.buf += chunk
                seen += chunk
        for m in markers:
            if m in self.buf:
                return m.decode(), seen.decode("utf-8", "replace")
        return None, seen.decode("utf-8", "replace")

    def read_exact(self, n, timeout):
        """Read exactly n raw bytes, continuing from the current buffer
        position (the caller has already sliced past the framing line)."""
        deadline = time.monotonic() + timeout
        while len(self.buf) < n:
            if time.monotonic() > deadline:
                raise ProtocolError(f"raw stream: got {len(self.buf)} of {n}")
            chunk = self.ser.read(4096)
            if chunk:
                self.buf += chunk
        data, self.buf = self.buf[:n], self.buf[n:]
        return data

    def _next_line(self, timeout):
        """Next complete line from the buffer (or keep reading)."""
        deadline = time.monotonic() + timeout
        while True:
            i = self.buf.find(b"\n")
            if i >= 0:
                line, self.buf = self.buf[:i], self.buf[i + 1:]
                return line.decode("utf-8", "replace").strip()
            if time.monotonic() > deadline:
                raise ProtocolError(f"no line in {timeout:.0f}s "
                                    f"(tail: {self.buf[-120:]!r})")
            chunk = self.ser.read(4096)
            if chunk:
                self.buf += chunk

    def prompt(self, timeout=8):
        """Liveness probe: tap the shell, expect its prompt back."""
        self.buf = b""
        self.ser.reset_input_buffer()
        self.ser.write(b"\r")
        self.ser.flush()
        return self._read_until([b"prof> "], timeout)

    def cmd(self, text, timeout=10):
        """Send a shell command, drain to the prompt, return output seen."""
        self.buf = b""
        self.ser.reset_input_buffer()
        self.ser.write(text.encode() + b"\r")
        self.ser.flush()
        mk, seen = self._read_until([b"prof> "], timeout)
        if mk is None:
            raise ProtocolError(f"no prompt after '{text}': {seen[-400:]!r}")
        return seen

    # -- board protocol ----------------------------------------------------

    def stream(self, command, data, what, log=print):
        """prof recv/recvinput: command -> RX:READY -> raw bytes -> RX:OK."""
        crc = zlib.crc32(data) & 0xFFFFFFFF
        self.buf = b""
        self.ser.reset_input_buffer()
        self.ser.write((command + f" {crc:08x}\r").encode())
        self.ser.flush()
        mk, seen = self._read_until([b"RX:READY", b"RX:FAIL"], 15)
        if mk != "RX:READY":
            raise ProtocolError(f"{what}: not accepted: {seen[-300:]!r}")

        t0 = time.monotonic()
        for off in range(0, len(data), CHUNK):
            self.ser.write(data[off:off + CHUNK])
            self.ser.flush()
        xfer_s = time.monotonic() - t0
        log(f"# {what}: streamed {len(data)} bytes in {xfer_s:.1f}s "
            f"({len(data) / max(xfer_s, 1e-6) / 1024:.0f} KB/s)")

        # RX:OK for the byte stream, then keep reading (NO drain — the
        # board still sends the rest of the command's output, ending in
        # the prompt) until the command is fully done
        wire_s = len(data) / (self.baud / 10.0)
        mk, seen = self._read_until([b"RX:OK", b"RX:FAIL"],
                                    max(30, int(wire_s * 2) + 90))
        if mk == "RX:FAIL":
            raise ProtocolError(f"{what}: board RX:FAIL: {seen[-300:]!r}")
        if mk is None:
            raise ProtocolError(f"{what}: no RX:OK (last: {seen[-300:]!r})")
        mk, seen = self._read_until([b"prof> "], 120)
        if mk is None:
            raise ProtocolError(f"{what}: no prompt after load: "
                                f"{seen[-300:]!r}")
        return xfer_s

    def profile(self, job, log=print):
        """runs/warmup/go -> (report, outputs_meta)."""
        self.cmd(f"prof runs {job.runs}", timeout=10)
        self.cmd(f"prof warmup {job.warmup}", timeout=10)
        self.buf = b""
        self.ser.reset_input_buffer()
        self.ser.write(b"prof go\r")
        self.ser.flush()
        # 'prof go' emits progress lines, PROFILER_JSON, OUTPUTS_JSON, then
        # the bare prompt 'prof> ' (NO trailing newline) — read until the
        # prompt, then scan the captured stream for the machine lines
        deadline = max(120, job.runs * 2 + 60)
        mk, seen = self._read_until([b"prof> "], deadline)
        if mk is None:
            raise ProtocolError(f"no prompt after 'prof go' "
                                f"(last: {seen[-400:]!r})")
        report = None
        outputs_meta = None
        for line in seen.split("\n"):
            line = line.strip()
            if line.startswith("PROFILER_JSON "):
                report = json.loads(line[len("PROFILER_JSON "):])
            elif line.startswith("OUTPUTS_JSON "):
                outputs_meta = json.loads(line[len("OUTPUTS_JSON "):])
        if report is None:
            raise ProtocolError(f"no PROFILER_JSON (last: {seen[-400:]!r})")
        return report, outputs_meta

    def dump_outputs(self, job, log=print):
        """prof dump all -> {name: bytes}, crc-verified.

        Wire format per output:
          OUT:BEGIN <idx> <name> <len> <crc> \r\n  <len raw bytes>  OUT:END <idx> \r\n
        The command ends with the bare 'prof> ' prompt (no newline), which
        is the terminator here.
        """
        self.buf = b""
        self.ser.reset_input_buffer()
        self.ser.write(b"prof dump all\r")
        self.ser.flush()
        meta = job.outputs_meta or []
        total = sum(o.get("bytes", 0) for o in meta)
        outputs = {}
        t_end = time.monotonic() + max(60,
                                       int(total / (self.baud / 10.0) * 2) + 60)
        while time.monotonic() < t_end:
            mk, seen = self._read_until([b"OUT:BEGIN ", b"prof> "],
                                        t_end - time.monotonic())
            if mk is None:
                raise ProtocolError(f"dump timeout (last: {seen[-200:]!r})")
            if mk == "prof> ":
                break
            # the line containing the marker (buf may hold older lines);
            # slice buf past it so read_exact starts on raw data
            pos = self.buf.find(b"OUT:BEGIN ")
            nl = self.buf.find(b"\n", pos)
            line = self.buf[pos:nl if nl >= 0 else None].decode(
                "utf-8", "replace").strip()
            self.buf = self.buf[nl + 1:] if nl >= 0 else b""
            parts = line.split()
            # OUT:BEGIN <idx> <name> <len> <crc>
            name = parts[2]
            blen = int(parts[3])
            bcrc = int(parts[4], 16)
            data = self.read_exact(blen, blen / (self.baud / 10.0) * 2 + 30)
            got = zlib.crc32(data) & 0xFFFFFFFF
            if got != bcrc:
                raise ProtocolError(f"output {name}: crc 0x{got:08x} != "
                                    f"0x{bcrc:08x}")
            outputs[name] = data
            mk2, seen2 = self._read_until([b"OUT:END "], 15)
            if mk2 is None:
                raise ProtocolError(f"no OUT:END (last: {seen2[-200:]!r})")
            log(f"# output {name} ({len(data)} B, crc ok)")
        if not outputs and meta:
            raise ProtocolError("dump produced no outputs")
        return outputs


def probe_board(console, log=print):
    mk, seen = console.prompt(timeout=8)
    if mk is None:
        raise BoardDown(
            "console unresponsive (no 'prof> ' prompt). Fix: replug the "
            "board USB-C and run tools/boot-profile.sh to re-host-boot.")
    return True


# --------------------------------------------------------------------------
# job engine (shared by run / serve)
# --------------------------------------------------------------------------

def run_job(job, port, baud, output_dir=None, csv_path=None, log=print):
    console = SerialConsole(port, baud)
    timings = {}
    try:
        t0 = time.monotonic()
        probe_board(console, log)
        timings["probe_s"] = round(time.monotonic() - t0, 2)

        t0 = time.monotonic()
        timings["model_xfer_s"] = console.stream(
            f"prof recv {len(job.model_bytes)} {job.name}",
            job.model_bytes, "model", log)

        if job.input_bytes is not None:
            t0 = time.monotonic()
            timings["input_xfer_s"] = console.stream(
                "prof recvinput " + str(len(job.input_bytes)),
                job.input_bytes, "input", log)
        else:
            log("# no sample input — board uses synthetic input")

        t0 = time.monotonic()
        report, outputs_meta = console.profile(job, log)
        timings["profile_s"] = round(time.monotonic() - t0, 2)
        job.outputs_meta = outputs_meta or []

        outputs = {}
        if output_dir:
            os.makedirs(output_dir, exist_ok=True)
            t0 = time.monotonic()
            outputs = console.dump_outputs(job, log)
            timings["output_s"] = round(time.monotonic() - t0, 2)
            for name, data in outputs.items():
                p = os.path.join(output_dir, name + ".bin")
                with open(p, "wb") as f:
                    f.write(data)
                log(f"# wrote {p} ({len(data)} bytes)")

        append_csv(csv_path, report)
        return {"report": report, "outputs": outputs, "timings": timings}
    finally:
        console.close()


# --------------------------------------------------------------------------
# run (local board driver)
# --------------------------------------------------------------------------

def do_run(a):
    want = bool(a.output_dir)
    name = a.name or os.path.basename(a.model).rsplit(".", 1)[0]
    job = job_from_files(name, a.model, a.input, a.runs, a.warmup, want)
    result = run_job(job, a.port, a.baud, output_dir=a.output_dir,
                     csv_path=a.csv)
    print(json.dumps(result["report"], indent=2))
    if a.output_dir:
        print(f"# outputs in {a.output_dir}/")
    print(f"# timings: {json.dumps(result['timings'])}")


# --------------------------------------------------------------------------
# serve (TCP job server)
# --------------------------------------------------------------------------

def serve(serial_port, listen_addr, csv_path, baud=DEFAULT_BAUD):
    host, port = listen_addr.rsplit(":", 1)
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, int(port)))
    s.listen(4)
    print(f"# serve: listening on {listen_addr}, serial={serial_port} @ {baud}",
          flush=True)

    def log(msg):
        print(msg, flush=True)

    last_active = time.monotonic()
    while True:
        # poll for a connection so we can keep the console alive between jobs
        r, _, _ = select.select([s], [], [], 5)
        if time.monotonic() - last_active >= KEEPALIVE_S:
            last_active = time.monotonic()
            c = None
            try:
                c = SerialConsole(serial_port, baud)
                probe_board(c, log)
                log(f"# keepalive: board alive @ {time.strftime('%H:%M:%S')}")
            except (BoardDown, ProtocolError, OSError) as e:
                log(f"# keepalive: BOARD DOWN — {e}")
            finally:
                if c:
                    c.close()
        if not r:
            continue
        conn, addr = s.accept()
        log(f"# job from {addr}")
        last_active = time.monotonic()
        try:
            data = b""
            while not data.endswith(b"\n"):
                chunk = conn.recv(65536)
                if not chunk:
                    break
                data += chunk
            req = json.loads(data)
            job = Job(
                req.get("name") or "remote",
                base64.b64decode(req["model_b64"]),
                base64.b64decode(req["input_b64"]) if req.get("input_b64")
                else None,
                int(req.get("runs", 100)),
                int(req.get("warmup", 3)),
                bool(req.get("want_outputs", False)),
            )
            tmpdir = None
            output_dir = None
            if job.want_outputs:
                import tempfile
                tmpdir = tempfile.mkdtemp(prefix="prof-out-")
                output_dir = tmpdir
            try:
                result = run_job(job, serial_port, baud,
                                 output_dir=output_dir, csv_path=csv_path,
                                 log=log)
                resp = {"ok": True, "report": result["report"],
                        "timings": result["timings"]}
                if job.want_outputs:
                    resp["outputs"] = {
                        name: base64.b64encode(blob).decode()
                        for name, blob in result["outputs"].items()}
            except BoardDown as e:
                resp = {"ok": False, "error": str(e), "board_down": True}
            finally:
                if tmpdir:
                    import shutil
                    shutil.rmtree(tmpdir, ignore_errors=True)
        except Exception as e:
            resp = {"ok": False, "error": repr(e)}
        conn.sendall((json.dumps(resp) + "\n").encode())
        conn.close()
        log(f"# job done: ok={resp.get('ok')}")


# --------------------------------------------------------------------------
# remote (client for serve)
# --------------------------------------------------------------------------

def do_remote(a):
    name = a.name or os.path.basename(a.model).rsplit(".", 1)[0]
    job = job_from_files(name, a.model, a.input, a.runs, a.warmup,
                         bool(a.output_dir))
    req = {"name": name, "runs": job.runs, "warmup": job.warmup,
           "model_b64": base64.b64encode(job.model_bytes).decode()}
    if job.input_bytes is not None:
        req["input_b64"] = base64.b64encode(job.input_bytes).decode()
    if job.want_outputs:
        req["want_outputs"] = True

    size = len(job.model_bytes) + (len(job.input_bytes) or 0)
    print(f"# sending {size} bytes to {a.host}:{a.tcp_port} ...", flush=True)
    t0 = time.monotonic()
    with socket.create_connection((a.host, a.tcp_port), timeout=30) as sock:
        sock.sendall((json.dumps(req) + "\n").encode())
        sock.settimeout(3600)
        data = b""
        while not data.endswith(b"\n"):
            chunk = sock.recv(65536)
            if not chunk:
                break
            data += chunk
    resp = json.loads(data)
    if not resp.get("ok"):
        sys.exit(f"job failed: {resp.get('error')} "
                 f"({'BOARD DOWN — see the serve log' if resp.get('board_down') else ''})")
    print(json.dumps(resp["report"], indent=2))
    if resp.get("timings"):
        print(f"# timings: {json.dumps(resp['timings'])}")
    for name, b64 in (resp.get("outputs") or {}).items():
        blob = base64.b64decode(b64)
        if a.output_dir:
            os.makedirs(a.output_dir, exist_ok=True)
            p = os.path.join(a.output_dir, name + ".bin")
            with open(p, "wb") as f:
                f.write(blob)
            print(f"# output {name}: {p} ({len(blob)} bytes)")
        else:
            print(f"# output {name}: {len(blob)} bytes "
                  f"(first 16: {blob[:16].hex()}) — use --output-dir to save")
    print(f"# total wall time: {time.monotonic() - t0:.1f}s")


# --------------------------------------------------------------------------
# listen (passive console logger — debugging)
# --------------------------------------------------------------------------

def do_listen(a):
    c = SerialConsole(a.port, a.baud)
    print(f"# listening on {a.port} @ {a.baud} — Ctrl-C to stop")
    rows = 0
    last = time.monotonic()
    try:
        while True:
            chunk = c.ser.read(4096)
            if not chunk:
                if a.idle_timeout and time.monotonic() - last > a.idle_timeout:
                    print(f"# no data for {a.idle_timeout:.0f}s, exiting")
                    break
                continue
            last = time.monotonic()
            c.buf += chunk
            while b"\n" in c.buf:
                line, c.buf = c.buf.split(b"\n", 1)
                text = line.decode("utf-8", "replace").strip()
                if not text:
                    continue
                idx = text.find("PROFILER_JSON ")
                if idx >= 0:
                    try:
                        rec = json.loads(text[idx + len("PROFILER_JSON "):])
                    except json.JSONDecodeError as e:
                        print(f"! bad report JSON: {e}")
                        continue
                    rows += 1
                    print(json.dumps(rec, indent=2), flush=True)
                    append_csv(a.csv, rec)
                else:
                    print(f"  | {text}", flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        c.close()
        print(f"\n# {rows} report(s) captured")


# --------------------------------------------------------------------------

def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    def job_args(sp):
        sp.add_argument("--model", required=True, help=".vmfb file")
        sp.add_argument("--input", default=None,
                        help="raw input tensor bytes (optional)")
        sp.add_argument("--name", default=None,
                        help="label (default: model basename)")
        sp.add_argument("--runs", type=int, default=100)
        sp.add_argument("--warmup", type=int, default=3)
        sp.add_argument("--output-dir", default=None,
                        help="fetch the chip's output tensors here "
                             "(one <name>.bin per output)")

    pr = sub.add_parser("run", help="drive the board locally (same inputs "
                        "as remote)")
    job_args(pr)
    pr.add_argument("--port", default=DEFAULT_SERIAL_PORT)
    pr.add_argument("--baud", type=int, default=DEFAULT_BAUD)
    pr.add_argument("--csv", metavar="FILE", help="append reports to CSV")

    pv = sub.add_parser("serve", help="TCP job server for remote machines")
    pv.add_argument("--port", default=DEFAULT_SERIAL_PORT,
                    help="serial port of the board")
    pv.add_argument("--baud", type=int, default=DEFAULT_BAUD)
    pv.add_argument("--listen", default=f"{SERVE_HOST}:{SERVE_PORT}")
    pv.add_argument("--csv", metavar="FILE")

    pt = sub.add_parser("remote", help="submit a job to a serve host")
    job_args(pt)
    pt.add_argument("--host", required=True)
    pt.add_argument("--tcp-port", type=int, default=SERVE_PORT)

    pl = sub.add_parser("listen", help="passively log console reports")
    pl.add_argument("--port", default=DEFAULT_SERIAL_PORT)
    pl.add_argument("--baud", type=int, default=DEFAULT_BAUD)
    pl.add_argument("--csv", metavar="FILE")
    pl.add_argument("--idle-timeout", type=float, default=0)

    a = p.parse_args()
    if a.cmd == "run":
        do_run(a)
    elif a.cmd == "serve":
        serve(a.port, a.listen, a.csv, a.baud)
    elif a.cmd == "remote":
        do_remote(a)
    else:
        do_listen(a)


if __name__ == "__main__":
    main()

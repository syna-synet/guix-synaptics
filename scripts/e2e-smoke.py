#!/usr/bin/env python3
"""E2E smoke test for a torq-compiler output (out/ or release/ layout).

Usage: e2e-smoke.py <site-packages-root> [<extra-root> ...]
  <site-packages-root> = <out>/lib/python3.11/site-packages  (out layout)
                       = <release>                            (release layout)
  <extra-root> ...     = store site-packages roots (numpy,
                         ml_dtypes). Inserted at the FRONT of sys.path
                         so they beat any profile-baked-in numpy.
                         NOTE: use explicit store paths, no globs
                         (bash does not glob in variable assignments).

Proves: python imports (iree+torq, compiler+runtime), compile_str ->
vmfb, load_vm_flatbuffer (local-task) -> main() -> correct 2x3xf32.
"""
import os
import sys

for root in reversed(sys.argv[1:]):
    sys.path.insert(0, os.path.abspath(root))

import numpy as np

# 1) imports (the execstack fix matters here: dlopen of _mlir python exts)
import iree.compiler
import iree.runtime
import torq.compiler
import torq.runtime
print("imports OK: iree.compiler, iree.runtime, torq.compiler, torq.runtime")

# 2) compile
mlir = (
    "module attributes {iree.abi.stub} {\n"
    "  func.func @main() -> tensor<2x3xf32> {\n"
    "    %c = arith.constant\n"
    "        dense<[[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]]> : tensor<2x3xf32>\n"
    "    return %c : tensor<2x3xf32>\n"
    "  }\n"
    "}\n"
)
vmfb = iree.compiler.compile_str(
    mlir,
    target_backends=["llvm-cpu"],
)
print(f"compile_str OK: vmfb {len(vmfb)} bytes")
assert len(vmfb) > 10000, "vmfb suspiciously small"

# 3) run
mod = iree.runtime.load_vm_flatbuffer(vmfb, driver="local-task")
res = mod["main"]()
res = np.asarray(res)
print(f"run OK: main() -> {res.shape} {res.dtype}")
assert res.shape == (2, 3), res.shape
assert res.dtype == np.float32, res.dtype
expected = np.array([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]], dtype=np.float32)
assert np.array_equal(res, expected), f"tensor mismatch: {res}"
print("E2E SMOKE PASS: compile -> vmfb -> local-task run -> correct tensor")

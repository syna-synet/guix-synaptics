# Integration note: using guix-synaptics' source-built TORQ in guix-zephyr

_Status: torq-compiler built + verified E2E from source (see
CURRENT_STATE.md).  The package was then modularized (2026-11-28):
the 10 sub-repos are now standalone source-tree packages and the
channel layout was flattened (repo root is the channel source; the
time-machine set file is `.guix-channels`, not channels.scm)._

## What guix-synaptics provides

One package, `torq-compiler` (module `(synaptics packages torq)`),
built **from source** (no prebuilt binaries; cmodel/simulator path
excluded):

| output | layout |
|---|---|
| `out` | FHS: `bin/` (16 host tools), `lib/libIREECompiler.so`, `lib/python3.11/site-packages/{iree,torq,requirements.txt}` |
| `release` | wheel-contents layout: `iree/`, `torq/`, `requirements.txt`, incl. the 5 firmware symlinks (`iree/_runtime_libs/{iree-compile,iree-opt,iree-link,iree-lld,torq-compile}` → `../compiler/_mlir_libs/…`) |

`release` mirrors the public v2.3.1 wheel contents (verified by file
list and RUNPATH comparison against the official wheels — kept
outside git as verification references; see the task-7 notes in
CURRENT_STATE.md), minus:
- `libcoralnpu_simulator_mpact.so` (cmodel — excluded by design)
- `*.dist-info/` (never present in the merged tree anyway)
- `_package_test.py` (not in the python trees)
plus: cp311 extension modules instead of cp312 (pinned guix python
= 3.11.14; the firmware side does not run python).

Differences from the prebuilt wheels that matter:
1. **PT_INTERP** = the guix store glibc loader (wheels say
   `/lib64/ld-linux-x86-64.so.2`). Your bundle's existing
   re-link fold (→ `/tmp/.zl/ld.so`, chmod 755) will patch my
   executables exactly like the wheel's — keep it; it makes the
   bundle robust to store-path drift. (Non-executable `.so` files are
   skipped by your fold, same as with the wheels — they use RUNPATH,
   not the interpreter.)
2. **RUNPATH** entries: `$ORIGIN`-relative (matching the wheels, per
   directory) + store paths for glibc/libstdc++ (pinned-guix store,
   identical on both channels — same pin `6d5255de9`).
3. **PT_GNU_STACK = RW** everywhere (wheels RW too). Note: a raw
   source build linked with GNU ld comes out RWE (see the execstack
   entry in CURRENT_STATE.md); the install phase clears it.

## Changes in guix-zephyr's `zephyr/zephyr/packages/torq.scm`

1. **channels**: add the guix-synaptics channel to the time-machine
   set (it is a file:// channel; both channels pin guix at
   `6d5255de9`, so they are mutually compatible):
   ```scheme
   (channel (name 'guix-synaptics)
            (url "file:///home/zacchae/.synaptics/guix/guix-synaptics"))
   ```
2. **import with a prefix** (both channels export a package named
   `torq-compiler` — yours is the *source-tree* package the firmware
   build's `add_subdirectory` consumes; keep yours, prefix mine.  My
   channel ALSO exports source packages named `torq-iree` and
   `torq-flatcc` since the 2026-11-28 modularization — the prefix
   namespaces those too):
   ```scheme
   #:use-module ((synaptics packages torq) #:prefix synaptics-torq:)
   ```
3. **`synaptics-sr2xx-ws` inputs**: replace
   `torq-runtime-release torq-compiler-release` with the release
   output of the source-built package (the 3-tuple input idiom —
   see `(add-input-label)` in guix/packages.scm):
   ```scheme
   (inputs (list synaptics-sr2xx
                 torq-compiler torq-iree torq-flatcc   ; your source trees
                 (list synaptics-torq:torq-compiler "release")))
   ```
   In the builder it arrives as
   `(assoc-ref %build-inputs "torq-compiler:release")` (label is
   `name:output` for non-out outputs — same convention as
   `libc:static`).
4. **merge step**: your builder currently does
   `merge-tree rt/iree→release`, `rt/torq→release`, `cc/iree→…`,
   `cc/torq→…`. Replace those four with one:
   ```scheme
   (define rel (assoc-ref %build-inputs "torq-compiler:release"))
   (merge-tree (string-append rel "/iree") (string-append release "/iree"))
   (merge-tree (string-append rel "/torq") (string-append release "/torq"))
   ```
5. **the 5-symlink step will now EEXIST**: my `release` tree already
   contains the firmware symlinks. Guard it:
   ```scheme
   (for-each
    (lambda (tool)
      (let ((link (string-append torq "/releases/release/iree/_runtime_libs/" tool)))
        (when (not (file-exists? link))
          (symlink (string-append "../compiler/_mlir_libs/" tool) link))))
    '("iree-compile" "iree-opt" "iree-link" "iree-lld" "torq-compile"))
   ```
6. **delete** your `torq-release-wheel` helper + the two wheel
   packages (or keep them, unused, if you want a fallback).
7. Everything else (PT_INTERP fold, `prepare_torq_release.cmake`
   literal patches, `sdk_build.cmake` redirect) stays as-is and works
   on the new tree.

## Cost / one-time

The first build of `torq-compiler` on a machine takes ~3h (12 cores;
it builds clang/lld from the LLVM 22 monorepo, two freestanding
runtimes, then IREE+TORQ+torch-mlir+stablehlo). After that it is a
store path — instant for `synaptics-sr2xx-ws` and the firmware
package. The ~5 GB of git checkouts (llvm-project ~2.3 GB) land in
the store as `-checkout` paths, shared by any other consumer of the
same origins.

## Direct host use (profiler side)

With both channels in the set:
```
guix time-machine -C .guix-channels -- shell torq-compiler -- \
    torq-compile --help
```
(or `guix shell` on the consumer machine once the drv is cached).
`out` also works standalone: `<out>/bin/torq-compile`,
`PYTHONPATH=<out>/lib/python3.11/site-packages:<numpy> python3 -c
"import iree.compiler, iree.runtime, torq.compiler, torq.runtime"`.

## If the other agent prefers not to take the channel dependency

`<release>` output is self-contained (the tools find their own libs
via $ORIGIN RUNPATH + store glibc/libstdc++ that exist on any
pinned-guix machine). The bundle could instead `url-fetch`-ish import
it via a trivial package whose builder copies
`/gnu/store/<release-hash>` — but the channel dependency is cleaner
and keeps the hashes honest.

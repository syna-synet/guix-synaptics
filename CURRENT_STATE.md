# CURRENT_STATE — guix-synaptics: TORQ compiler/runtime from source

_Last updated: 2026-11-25 ~04:45. **Stage 4 (full IREE/torq build) running
in scratch** (`/tmp/torq-build`, nohup, log: build.log + nohup-resume.log).
Read top to bottom before continuing._

## Who/what

I am the **guix-synaptics agent** (working dir `~/.synaptics/zephyr/guix-synaptics`,
a git repo = a new Guix channel). Per the task file
(`~/.synaptics/zephyr/guix-synptics/AGENTS.md`, newest AGENTS.md):

- There are two agents: the west build agent (`ws/`, `hostboot.sh`, etc.)
  and the "guixy" agent hacking in `../guix-zephyr` (that channel builds the
  firmware byte-identical to west; see its CURRENT_STATE.md).
- **My job: package the TORQ compiler/runtime cleanly FROM SOURCE** in Guix,
  to support the guix-zephyr agent (their `torq.scm` uses prebuilt release
  wheels; mine replaces those with source builds).
- Main build goal: `https://github.com/synaptics-torq/torq-compiler.git`
  Core dependency: `https://github.com/synaptics-torq/iree.git`
- Guix rules given: git-fetch is the only git source; it is either fully
  recursive or not at all → **use non-recursive clones** and place nested
  repo sources in a build phase (copy the sub-repo's origin/gexp output into
  the build). llvm-project is packaged multiple times in guix main; IREE
  needs a *specific* commit (iree-org fork), so it's packaged as its own
  source-tree package.

### User constraint added mid-session (IMPORTANT)
> "Don't hack any binaries to 'just work'. In fact, delete any you find.
> A notable case: I believe there are cmodel binaries for the
> compiler/runtime in torq that are used for tests to simulate the
> silicon. Those should be avoided entirely, so tests that require it
> should be disabled so the build can finish."

Interpretation applied: no prebuilt/patched binaries anywhere in the build;
cmodel (libtorq_cm.a), coralnpu-mpact simulator, and the LFS-tracked
`runtimes-prebuilt` archives are excluded; `TORQ_ENABLE_SIMULATOR=OFF`
(no cmodel code paths compiled/linked, `torq_rt_cm` not built); the
freestanding compiler-rt/llvm-libc archives the compiler *embeds as data*
are rebuilt from source (see recipe).

## Session 2 (2026-11-25) outcomes

- **The sandbox build phase NOW COMPLETES END-TO-END** (4631/4631
  tasks in the attempt of 2026-11-26 ~01:xx): unpack, prepare,
  configure, build (stages 1-4 incl. both runtimes + tablegen pre-pass),
  check (skipped) all pass. It failed only in the INSTALL phase
  (missing string-suffix? module) — fixed: (ice-9 strcut) in the
  builder guile (NOT (ice-9 strings); the host guile is different from
  the builder guile!). A final rebuild was launched after that fix;
  expect success unless install reveals more path surprises.
  Sandbox facts: host compiler clang-13 (so NO -Wno-c2y-extensions —
  clang-13 rejects it under IREE's -Werror; scratch's clang-22 keeps
  it), python 3.11, numpy 1.26.4, cmake 4.1.3, lld required as an
  input (runtimes toolchains -fuse-ld=lld; without it the
  x86_64-unknown-elf try-compile falls to the gcc driver and cannot
  find ld). Log: /tmp/torq-guix-build.log; drv logs under
  /var/log/guix/drvs/.
- **Source-tree packages are GONE** (per user suggestion): the 11
  sub-repo origins are referenced directly from the phases as gexp
  inputs (`#$torq-iree-src` etc. — bare-symbol escapes; `#$(sym)` is
  an *application* and crashes).  'prepare copies each checkout into
  the tree, assembles workdir/nanobind (+ext/robin_map) and a writable
  workdir/libbacktrace (its CMakeLists configures in-source).
- **Dry-run (`build -n`) of torq-compiler passed** → lowering works,
  the origin patch resolves.
- Big bug fixed late in the session: `(gnu packages)` exports its own
  `search-patch` with the *identical* error message; import order in
  torq.scm let gnu's shadow ours → "patch not found" with no trace of
  our channel search. Fixed by importing (synaptics packages) LAST.
- dev-tool link-order bug (torq-mlir-{query,lsp-server}) fixed by
  source patch (synaptics/patches/torq-tools-link-order.patch) applied
  at fetch time (this guix applies origin patches in origin->derivation
  via patch-and-repack; there is NO 'patch/'prepare build phase!).
  Root-cause details: GNU ld single-pass archive ordering + ninja
  "deps are missing" loop (failed link never produces the depfile the
  edge declares, so the edge re-runs the broken link forever).
- Workflow wrapper: `scripts/tm.sh <time-machine args>` — clears the
  stale file:// checkout cache first (update-cached-checkout skips the
  fetch when origin/HEAD exists → builds used old commits twice today).
  **Use scripts/tm.sh for all time-machine invocations from now on.**

## STATUS (2026-11-25)

- **`guix time-machine -C channels.scm -- describe` WORKS** (channel builds:
  guix-synaptics @ HEAD + guix @ 6d5255de9). All pinned-guix compatibility
  issues fixed (see "Pinned-guix gotchas" below).
- **torq.scm is complete and parseable** (24 top-level forms; check with
  `/tmp/countforms.scm` — F=<file> guile /tmp/countforms.scm → expect 24;
  /tmp/pcheck.scm is a prefix paren-bisection tool: N=<lines>
  FILE=<file> guile /tmp/pcheck.scm → k=depth).
- **SCRATCH RECIPE FULLY VALIDATED** (2026-11-25 ~11:00): configure →
  staged build (4 stages) → install → sanity all pass:
  - `release/iree/compiler/_mlir_libs/torq-compile --help` runs.
  - `PYTHONPATH=release python3 -c "import iree.compiler, iree.runtime,
    torq.compiler, torq.runtime"` → OK (needs numpy + ml_dtypes at run
    time; those are requirements.txt deps, not build deps).
  - release/ file list == wheel contents, minus the intentionally
    excluded libcoralnpu_simulator_mpact.so (cmodel) and
    iree/runtime/_package_test.py, plus the 5 firmware symlinks,
    requirements.txt and one extra build artifact
    (iree/compiler/_mlir_libs/torq_compile_python_tool).
  - out/bin has all 16 tools (15 iree-* + torq-compile; torq-run-module
    from build/runtime/tools/).
  The gexp 'install phase mirrors the validated install.sh (sync them
  when changing either!).
- **Next**: `guix time-machine -C channels.scm -- build torq-compiler`
  (the real sandbox build: 11 git-fetches [~5GB incl. llvm-project
  2.3GB], patch-and-repack of the torq-compiler source, full build in
  the sandbox, install). Then integration with the guix-zephyr agent
  (their synaptics-sr2xx-ws swaps my `release` output for the two wheel
  packages torq-{runtime,compiler}-release in
  ../guix-zephyr/zephyr/zephyr/packages/torq.scm).

## Repo state (guix-synaptics) — COMMITTED (master; check `git log`)

```
.guix-channel            file:// metadata; (directory "synaptics") ← KEY
channels.scm             time-machine set: guix @ 6d5255de9 + this repo
                         (file:// channel = committed HEAD; the file://
                         checkout cache in ~/.cache/guix/checkouts/ can
                         go STALE — if a build uses an old commit, rm the
                         cache dir and re-run)
synaptics/               = the channel source (directory metadata!)
  synaptics/packages.scm         module + search-patch helpers
  synaptics/build-system/source-tree.scm
                                 copy-build-system wrapper: out =
                                 /<name> = full source tree
  synaptics/packages/torq.scm    THE package file (complete, see below)
scripts/rebuild-scratch.sh  reconstructs /tmp/torq-build from pins
                             (copies scripts/scratch/*.sh into it)
scripts/scratch/{configure.sh,build.sh,install.sh,store-rpath.txt,
                  torq_compiler.whl,torq_runtime.whl}
                             validated scratch recipe + reference wheels
```

**Why the synaptics/ nesting**: the channel build compiles every .scm
under the channel source; the repo-root `channels.scm` is a *data* file
using guix's `channel` record constructor (unbound at compile time) → it
must not be compiled. Same layout trick as ../guix-zephyr (`(directory
"zephyr")`).

## torq.scm — what's in it (all committed)

- 11 source-tree packages with **required origin `hash` fields**:
  `guix hash -S nar <checkout>` (method VALIDATED: reproduces the
  guix-zephyr channel's torq-compiler/iree/flatcc hashes exactly).
  Values in the file; llvm-p archive is 2.14GB (sane).
- Pinned-guix compat: `(guix licenses)` (NO `(gnu licenses)` in pinned
  guix), `license:expat` for MIT (no `license:mit`), `(home-page ...)`
  REQUIRED on every package record, `gcc` from `(gnu packages gcc)`
  (NOT commencement!), `linux-libre-headers` from `(gnu packages linux)`,
  `(guix utils)` for strip-keyword-arguments (source-tree.scm),
  `(ice-9 vlist)` for search-path (packages.scm), builder phases import
  `(ice-9 rdelim)` (read-line) and `(ice-9 strings)` (string-suffix) —
  verified against the pinned builder env (the two default builder
  modules are (guix build gnu-build-system) + (guix build utils);
  everything else must be imported in the phase).
- **Python strategy**: default `python` (3.11 in pinned guix; the
  profile/scratch python is 3.12) + `python-pyyaml` (llvm-libc hdrgen in
  the runtimes sub-builds needs PyYAML; no pyyaml-for-3.12 exists in the
  pinned guix, so the sandbox build produces cp311 wheels — firmware side
  doesn't use python at all, host profiler can use guix python 3.11).
  `-DPython3_EXECUTABLE=<python>/bin/python3` explicit; site-packages dir
  computed at install time via `sys.version_info[:2]`.
- **'build phase** unsets `C_INCLUDE_PATH CPLUS_INCLUDE_PATH
  OBJC_INCLUDE_PATH OBJCPLUS_INCLUDE_PATH` (the gcc input exports them at
  the host glibc headers → they leak into the freestanding riscv32 /
  x86_64-none-elf try-compiles and break them) but KEEPS `CPATH` (kernel
  headers, needed by the host stage-4 build). In scratch, CPATH is set in
  the OUTER environment before `guix shell` (the guix shell does not
  export linux-libre-headers' CPATH; guix shell passes outer CPATH
  through).
- cmake configure of the runtimes sub-builds must NOT receive -j (only
  `cmake --build` takes -j).
- **benchmark/clang-22**: google/benchmark unconditionally adds
  -pedantic/-pedantic-errors and uses __COUNTER__ (a C2y extension) →
  configure with `-DCMAKE_CXX_FLAGS=-Wno-c2y-extensions`. Adding it to an
  existing build dir later dirties ALL objects (full rebuild) — set it at
  first configure.
- **TORQ tablegen race**: TorqHL sources include TorqHW's generated .inc
  files but carry no target dependency on them; under -j12 the .inc is
  missing → build all 14 `iree_target_torq_*Gen_target` tablegen targets
  explicitly before the full build (build.sh stage 4a; gexp 'build phase
  step 5).

## Pinned revisions (authoritative set)

| repo | url | commit |
|---|---|---|
| torq-compiler | github.com/synaptics-torq/torq-compiler | `b090bbd207da9182fc7a3edf751e08bd909c02f6` (west pin, v2.3.1) |
| torq-iree | github.com/synaptics-torq/iree | `585aeccf0b7873983b38e5db8b28825c88699e65` (west pin) |
| llvm-project | github.com/iree-org/llvm-project | `579b215ed2913f6d5cdbd0304a6245e67508c88a` (iree gitlink; LLVM 22.0.0git) |
| torch-mlir | github.com/iree-org/torch-mlir | `2ba1619a4780dc555e34ba8c12a4c61f9e5db440` (iree gitlink; externals/ submodules NOT needed) |
| stablehlo | github.com/iree-org/stablehlo | `6fabd27b15885179a3b6a601ea1e4171f2ed2c91` (iree gitlink) |
| flatcc | github.com/dvidelabs/flatcc | `9362cd00f0007d8cbee7bff86e90fb4b6b227ff3` (iree gitlink) |
| benchmark | github.com/google/benchmark | `99bdb2127d1fa1cff444bbefb814e105c7d20c45` (iree gitlink; needed: IREE_ENABLE_THREADING default ON) |
| googletest | github.com/google/googletest | `52204f78f94d7512df1f0f3bea1d47437a2c3a58` (iree gitlink; fallback, tests OFF) |
| nanobind | github.com/wjakob/nanobind | `cc860b2b771a0003ce70415fc56ea18f61b0a153` (v2.9.0 — IREE's FetchContent pin) |
| robin-map | github.com/Tessil/robin-map | `4ec1bf19c6a96125ea22062f38c2cf5b958e448e` (nanobind's only submodule) |
| libbacktrace | github.com/ianlancetaylor/libbacktrace | `b9e40069c0b47a722286b94eb5231f7f05c08713` (IREE's FetchContent pin) |

Not needed (excluded): tracy, vulkan_headers/spirv_cross/webgpu/musl/hsa/
nccl/rccl, coralnpu-mpact (cmodel!), iree-turbine/torq-examples/torq-
tools/torq-model-configs (other release artifacts).

## What the release is (target layout)

Reference wheels saved in `scripts/scratch/` (public v2.3.1 assets):
- **torq_compiler.whl**: `iree/compiler/` (python + `_mlir_libs/`:
  libIREECompiler.so ~284MB, iree-compile, iree-opt, iree-link, iree-lld,
  torq-compile, MLIR python ext .so's), `iree/build/`, `iree/tools/tf/`,
  `torq/_compiler_libs/torq-compile`, `torq/compiler/`, `torq/gen_config/`,
  `torq/lab/`
- **torq_runtime.whl**: `iree/_runtime/`, `iree/_runtime_libs/`
  (_runtime.cpython-3xx-*.so, iree-run-module, iree-flatcc-cli,
  iree-c-embed-data, iree-benchmark-{executable,module}, iree-convert-
  parameters, iree-cpuinfo, iree-create-parameters, iree-dump-{module,
  parameters}, **libcoralnpu_simulator_mpact.so ← EXCLUDED by us**),
  `iree/runtime/`, `torq/_runtime_libs/torq-run-module`, `torq/runtime/`

The firmware side (guix-zephyr's `synaptics-sr2xx-ws` + synaptics SDK's
`samples/drivers/npu/cmake/prepare_torq_release.cmake`) only *requires*:
`iree/_runtime_libs/{iree-flatcc-cli,iree-c-embed-data}` and
`iree/compiler/_mlir_libs/{libIREECompiler.so,iree-compile,iree-opt,
iree-link,iree-lld,torq-compile}` (+ 5 relative symlinks from
_runtime_libs→_mlir_libs). The planned `release` output = merged wheel
contents (iree/, torq/, requirements.txt) → drop-in for their bundle.
The planned `out` output = FHS (bin/, lib/libIREECompiler.so,
lib/pythonX.Y/site-packages/{iree,torq}).

## The build recipe (scratch-validated through stage 3)

Host build = torq-compiler's `scripts/configure_build.sh` flag set, minus
simulator, with guix adaptations:

1. **Source tree**: non-recursive checkouts assembled
   (scripts/rebuild-scratch.sh). Delete LFS pointer files:
   `third_party/runtimes-prebuilt/*.a` and
   `third_party/torq-hw/cm/x86_64-*/libtorq_cm.a` (cmodel).
2. **Configure** (guix shell: cmake ninja clang lld binutils coreutils
   findutils diffutils gawk python python-nanobind patchelf file
   python-numpy linux-libre-headers; NO gcc — the gcc package's
   *_INCLUDE_PATH exports break the freestanding try-compiles; the top
   level configure was validated without gcc):
   ```
   cmake -S src -B build -G Ninja \
     -DCMAKE_BUILD_TYPE=RelWithDebInfo \
     -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
     -DCMAKE_{EXE,MODULE,SHARED}_LINKER_FLAGS="-Wl,-rpath=$RP" \
     -DIREE_ENABLE_SPLIT_DWARF=ON -DIREE_ENABLE_THIN_ARCHIVES=ON \
     -DIREE_HAL_DRIVER_LOCAL_SYNC=ON -DIREE_HAL_DRIVER_LOCAL_TASK=ON \
     -DIREE_BUILD_PYTHON_BINDINGS=ON -DIREE_BUILD_TESTS=OFF \
     -DIREE_BUILD_SAMPLES=OFF \
     -DTORQ_ENABLE_SIMULATOR=OFF -DTORQ_ENABLE_AWS_FPGA=OFF \
     -DPython3_EXECUTABLE=<python3> \
     -DFETCHCONTENT_SOURCE_DIR_NANOBIND=<nanobind-src> \
     -DFETCHCONTENT_SOURCE_DIR_LIBBACKTRACE_SRC=<libbacktrace-src>
   ```
   - `$RP` = store rpath probe: link `int main(){}` with guix **g++**,
     `readelf -d | sed -n 's/.*\(RUNPATH\|RPATH\).*\[\(.*\)\].*/\2/p'`.
     Without this, try_run probes and built tools fail to exec (127,
     missing libstdc++). The gexp re-probes at configure time (dynamic).
   - Do NOT pass `IREE_ENABLE_LLD=ON` (store lld drops rpath; the
     wrapped `ld` via the clang driver is what works). Bundled lld still
     builds (llvm-cpu backend enables clang+lld LLVM projects).
   - cmake-build-system standard 'configure (pinned guix, verified):
     chdir ../build, srcdir = ../<basename(srcdir)>, runs
     `cmake <srcdir> -C <tmp> -G <generator> <flags>`; the -C file sets
     CMAKE_INSTALL_PREFIX=out, CMAKE_INSTALL_RPATH=out/lib, BUILD_TESTING
     etc. → the gexp 'unpack copies source to workdir/src and chdirs
     there, giving exactly the scratch src/+build/ layout.
3. **Staged build** (scripts/scratch/build.sh; in the sandbox: gexp
   'build phase; shell has gcc + python-pyyaml, outer CPATH=<linux-
   libre-headers include>, *_INCLUDE_PATH unset):
   - stage 1: `cmake --build build --target clang lld` + `ln -s lld
     ld.lld` in build/third_party/iree/llvm-project/bin (runtimes
     toolchain files reference ld.lld)
   - stage 2a/2b: runtimes sub-builds from
     `src/third_party/iree/third_party/llvm-project/runtimes` (standalone;
     needs monorepo siblings llvm/, compiler-rt/, libc/ — all in the
     llvm-project fetch). Flags per torq-compiler
     `scripts/build_runtimes.sh` (verified: that script passes NO -j to
     configure, NO rpath flags — we add the 3 rpath flags; TEST_COMPILE
     only):
     - riscv32: `-DLLVM_ENABLE_RUNTIMES=libc;compiler-rt (quote in sh!)
       -DCOMPILER_RT_BAREMETAL_BUILD=ON -DTEST_COMPILE_ONLY=ON
       -DLLVM_DEFAULT_TARGET_TRIPLE=riscv32-none-elf
       -DLLVM_INCLUDE_TESTS=OFF -DCMAKE_BUILD_TYPE=Release
       -DLLVM_LIBC_FULL_BUILD=ON
       -DLIBC_CONF_THREAD_MODE=LIBC_THREAD_MODE_SINGLE
       -DLIBC_TARGET_TRIPLE=riscv32-none-elf` + toolchain.riscv.cmake
     - x86_64: `-DLLVM_ENABLE_RUNTIMES=compiler-rt
       -DCOMPILER_RT_BUILD_BUILTINS=ON
       -DCOMPILER_RT_BUILD_{SANITIZERS,XRAY,LIBFUZZER,PROFILE,MEMPROF,ORC}=OFF`
       + toolchain.x86.cmake
     - both: `-G Ninja -DIREE_BUILD_DIR=<TOP-BUILD-DIR>` + the 3 rpath
       flags. **x86_64-unknown-elf try-compile needs a `gcc` on PATH**
       (clang drives the linker "via gcc" for host-arch baremetal
       targets; without it: posix_spawn ENOENT).
   - stage 3: copy archives to `src/third_party/runtimes-prebuilt/`:
     rt-riscv/compiler-rt/lib/generic/libclang_rt.builtins-riscv32.a,
     rt-riscv/libc/lib/{libc.a,libm.a},
     rt-x86/compiler-rt/lib/generic/libclang_rt.builtins-x86_64.a
     (embedded as DATA by css_bootstrap BINARY_DESC +
     AttachX86CpuObjectsPass `.incbin`)
   - stage 4a: `cmake --build build --target <14 torq tablegen targets>`
     (cross-dialect .inc race fix, see gotchas)
   - stage 4b: `cmake --build build -j12` (everything else).
4. **Install** (scripts/scratch/install.sh — draft; gexp 'install phase
   mirrors it; **VERIFY paths against the finished build tree first**):
   python trees (cp -rL; torq python files are cmake symlinks into the
   source tree):
   - `build/third_party/iree/compiler/bindings/python/{iree,torq}`
   - `build/third_party/iree/runtime/bindings/python/{iree,torq}` (merge)
   - `src/python/torq/{lab,gen_config}` (pure python from source)
   - `build/third_party/iree/integrations/tensorflow/python_projects/iree_tf/iree/tools/tf` (if present)
   tools: `build/third_party/iree/tools/*`,
   `build/compiler/tools/torq-compile`, `build/runtime/tools/torq-run-
   module`, `build/third_party/iree/lib/libIREECompiler.so`; release/ =
   merged python trees + 5 firmware symlinks (iree-{compile,opt,link,lld}
   + torq-compile in _runtime_libs → ../compiler/_mlir_libs/...);
   out/bin tools get `patchelf --set-rpath '$ORIGIN/../lib:<store-rpath>'`
   (build-tree binaries carry $ORIGIN rpath, correct for release/ but not
   out/bin).

## Pinned-guix gotchas (2026-11-25, all verified against 6d5255de9)

- The pinned guix source is at
  `/gnu/store/76jx2plzrkyy2nkfkb1z13b5nllj2vrf-guix-6d5255d` (checkout),
  installed at `/gnu/store/5cvsz6vsdgybkz354qzk42fr4hsqq1vh-guix-6d5255de9`,
  modules (scm+go) at
  `/gnu/store/4n71fl5d44kq2ifjs5nqgljxzic61fmw-guix-6d5255de9-modules`.
  The pinned guix's own `bin/guix` runs with load path
  `/gnu/store/y3nyrx78vvfkbfamlcsr8k09n9mkr3d0-guix-module-union`
  (module union: full guix + partial gnu — gnu/licenses etc. are in
  (guix ...) or absent; test with:
  `GUILE_LOAD_PATH=<union>/share/guile/site/3.0 GUILE_LOAD_COMPILED_PATH=<union>/lib/guile/3.0/site-ccache guile --no-auto-compile <script>`).
- **No `(gnu licenses)`** — licenses live in `(guix licenses)`.
- **No `license:mit`** — MIT = `license:expat`. (bsd-3, asl2.0, gpl3+ OK.)
- **`home-page` is a REQUIRED field** on `<package>` (no default).
- **`hash` is a REQUIRED field** on `<origin>` — `(sha256 (base32 "..."))`
  works via origin-compatibility-helper. Compute with
  `guix hash -S nar <checkout-without-.git>` (validated 3× against the
  guix-zephyr channel's known hashes).
- `python` = python-3.11 (python-next = 3.12, named "python-next").
  `python-pyyaml` (6.0.2) targets 3.11; NO pyyaml for 3.12. The profile
  (eikcaz 2.520785e) has the same structure; its `python` also resolves
  to 3.11 as a package but the user PROFILE has python-next (3.12.12)
  which pollutes `which python3` inside guix shell.
- `gcc` = gcc-14 in `(gnu packages gcc)` (commencement only has
  gcc-toolchain + a deprecated "gcc" alias package `gcc-toolchain-aka-
  gcc`, NOT a `gcc` variable).
- `linux-libre-headers` in `(gnu packages linux)`.
- Builder env (guix build): default in-scope modules =
  (guix build gnu-build-system) + (guix build utils). NOT in scope:
  read-line (import (ice-9 rdelim)), string-suffix (import
  (ice-9 strings)); in scope: mkdir-p, delete-file-recursively,
  find-files (2-arg pred form), parallel-job-count, invoke, file-exists?,
  dirname, basename, symlink, chdir, getcwd, with-input-from-file,
  string-append/contains/take, number->string, assoc-ref, open-
  output-string (guile base).
- `guile -e` takes ONE expression only (multiple forms → syntax error).
  Host guile is "strict" for ad-hoc scripts: import (rnrs io ports)
  (srfi srfi-13) (ice-9 rdelim) etc. explicitly; NO flush-output-port,
  NO (ice-9 strings), NO command-line-arguments (use getenv);
  `with-exception-handler` = (handler thunk) and read errors are
  &non-continuable → need `#:unwind? #t` to catch;
  `with-input-from-string` NOT available (use open-input-string + read).
- `guix time-machine`: file:// channel checkout cache
  (`~/.cache/guix/checkouts/<hash>/`) can go STALE (reference-available?
  skips the fetch when origin/HEAD exists) → if a build uses an old
  commit, `rm -rf` that cache dir. The cache also breaks if created
  before the repo has any commits (empty clone).
- The channel build compiles every .scm under the channel source
  (`(directory ...)` in .guix-channel selects the subdir; default "/").
  Data files using guix's `channel` record constructor (channels.scm)
  must live outside it.

## Scratch state at last update

- /tmp SURVIVES reboots on this box (LV, not tmpfs)! /tmp/torq-build:
  src (full tree), build (stage 1 done, stage 4 in progress), rt-riscv,
  rt-x86 (done), store-rpath.txt, nohup-resume.log (chain log),
  build.log (stage log), build.log.failed-* (history).
- /tmp/torq-explore: blobless clones (tc iree llvm-p torch-mlir
  stablehlo flatcc benchmark googletest nanobind-src robin-map-src
  libbacktrace-src) — blobs cached; rebuild-scratch.sh is fast when they
  exist.
- To resume the build if it died: `cd /tmp/torq-build && nohup sh -c
  './build.sh; echo BUILD-ALL-DONE' >> nohup-resume.log 2>&1 &` (stages
  are resumable: ninja no-ops the done parts; 2a/2b reconfigure is
  cached).
- /tmp helpers: countforms.scm (F=<file> → # top-level forms readable),
  pcheck.scm (N=<lines> FILE=<file> → paren depth of prefix),
  narhash.scm (obsolete), compute-hashes.sh (recomputes the 11 origin
  hashes; output format: <name> <commit> <base32>).

## Next steps (in order)

1. **Watch stage 4** (`tail -f /tmp/torq-build/build.log`; done when
   build.log shows BUILD-DONE). Already cleared: -Wc2y-extensions
   (benchmark), TORQ tablegen race, kernel headers (CPATH), x86_64
   baremetal linker (gcc in shell), freestanding try-compiles (env
   clean). Remaining risks: torch-mlir build inside IREE (large),
   python bindings stubgen, css_bootstrap riscv kernel compile with
   the bundled clang, late -Werror surprises.
2. **Validate + fix the install step** against the finished build tree:
   run `/tmp/torq-build/install.sh`, then sanity:
   `release/iree/compiler/_mlir_libs/torq-compile --help`,
   `python3 -c "import torq.compiler, iree.runtime"` (with release/ on
   PYTHONPATH), diff release/ file list against the wheels in
   scripts/scratch/ (expect: no mpact .so, no dist-info, cp312 in
   scratch). Then port any path fixes into the gexp 'install phase in
   torq.scm (and keep them in sync with scripts/scratch/install.sh).
3. **Run the real build**: commit → `guix time-machine -C channels.scm --
   build torq-compiler` (fetches ~11 git repos into the store — llvm-
   project ~2.3GB; builds in the sandbox; the store rpath is probed
   dynamically). If the sandbox hits something the scratch didn't, the
   delta candidates are: env (CPATH via input search-paths — the sandbox
   gets linux-libre-headers' CPATH automatically, scratch sets it by
   hand), python 3.11 vs 3.12 (bindings ABI only), cmake version
   (pinned guix cmake vs 4.1.3 — check which the sandbox gets).
4. **Integration** (with the other agent): replace the two
   `torq-*-release` wheel packages in `../guix-zephyr/zephyr/zephyr/
   packages/torq.scm` `synaptics-sr2xx-ws` with my `torq-compiler`
   `release` output (same layout; keep the 5 symlinks step — already in
   the release output). Their firmware package then builds against the
   from-source tools.
5. Longer term (not started): aarch64/SOC runtime wheels (release also
   ships cp312-aarch64 wheels for the astra machina host build — out of
   scope until asked), turbine wheel (needs torch — skip).

## Environment facts

- Host: Guix (eikcaz fork profile 2.520785e), 12 cores, 62G RAM,
  ~270G free on /gnu/store; /tmp on the same LV (survives reboots).
- Pinned guix for the channel: 6d5255de9 (time-machine set).
- SR200 board state per `~/.synaptics/zephyr/STATUS.md` (west agent).
- `~/.synaptics/zephyr/ws/` = west workspace (do not disturb).

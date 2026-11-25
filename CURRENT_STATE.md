# CURRENT_STATE — guix-synaptics: TORQ compiler/runtime from source

_Last updated: 2026-11-24 21:55, powering off mid-work. Read this top to
bottom before continuing._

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

## Repo state (guix-synaptics) — all uncommitted until the final commit

```
.guix-channel            file:// channel metadata
etc/news.txt
channels.scm             time-machine set: guix @ 6d5255de9 (same pin as
                         ../guix-zephyr/channels.scm) + this repo as
                         file:///home/zacchae/.synaptics/zephyr/guix-synaptics
                         (commit before building! file:// channel tracks
                         committed state)
synaptics/packages.scm   module (synaptics packages) + search-patch helpers
synaptics/build-system/source-tree.scm
                         copy-build-system wrapper: out = /<name> = full
                         source tree (strip/shebang/validate/tests off)
synaptics/packages/torq.scm
                         THE package file (draft, see "Known issues")
scripts/rebuild-scratch.sh  reconstructs /tmp/torq-build from pins
scripts/scratch/{configure.sh,build.sh,install.sh,store-rpath.txt,
                  torq_compiler.whl,torq_runtime.whl}
                         the validated scratch recipe + reference wheels
```

## Pinned revisions (authoritative set)

| repo | url | commit |
|---|---|---|
| torq-compiler | github.com/synaptics-torq/torq-compiler | `b090bbd207da9182fc7a3edf751e08bd909c02f6` (west pin, v2.3.1) |
| torq-iree | github.com/synaptics-torq/iree | `585aeccf0b7873983b38e5db8b28825c88699e65` (west pin) |
| llvm-project | github.com/iree-org/llvm-project | `579b215ed2913f6d5cdbd0304a6245e67508c88a` (iree gitlink; LLVM 22.0.0git) |
| torch-mlir | github.com/iree-org/torch-mlir | `2ba1619a4780dc555e34ba8c12a4c61f9e5db440` (iree gitlink; externals/ submodules NOT needed — IREE builds it against its own LLVM) |
| stablehlo | github.com/iree-org/stablehlo | `6fabd27b15885179a3b6a601ea1e4171f2ed2c91` (iree gitlink) |
| flatcc | github.com/dvidelabs/flatcc | `9362cd00f0007d8cbee7bff86e90fb4b6b227ff3` (iree gitlink) |
| benchmark | github.com/google/benchmark | `99bdb2127d1fa1cff444bbefb814e105c7d20c45` (iree gitlink; needed: IREE_ENABLE_THREADING default ON) |
| googletest | github.com/google/googletest | `52204f78f94d7512df1f0f3bea1d47437a2c3a58` (iree gitlink; maybe not needed — tests OFF; keep as fallback) |
| nanobind | github.com/wjakob/nanobind | `cc860b2b771a0003ce70415fc56ea18f61b0a153` (v2.9.0 — IREE's FetchContent pin, CMakeLists.txt ~line 866) |
| robin-map | github.com/Tessil/robin-map | `4ec1bf19c6a96125ea22062f38c2cf5b958e448e` (nanobind's only submodule) |
| libbacktrace | github.com/ianlancetaylor/libbacktrace | `b9e40069c0b47a722286b94eb5231f7f05c08713` (IREE's FetchContent pin, build_tools/third_party/libbacktrace) |

Not needed (and excluded): tracy (tracing OFF), vulkan_headers/spirv_cross/
webgpu/musl/hsa/nccl/rccl (backends off), coralnpu-mpact (cmodel!),
iree-turbine/torq-examples/torq-tools/torq-model-configs (other release
artifacts, not the host build).

## What the release is (target layout)

Reference wheels saved in `scripts/scratch/` (public v2.3.1 assets):
- **torq_compiler.whl**: `iree/compiler/` (python + `_mlir_libs/`:
  libIREECompiler.so ~284MB, iree-compile, iree-opt, iree-link, iree-lld,
  torq-compile, MLIR python ext .so's), `iree/build/`, `iree/tools/tf/`,
  `torq/_compiler_libs/torq-compile`, `torq/compiler/`, `torq/gen_config/`,
  `torq/lab/`
- **torq_runtime.whl**: `iree/_runtime/`, `iree/_runtime_libs/`
  (_runtime.cpython-312-*.so, iree-run-module, iree-flatcc-cli,
  iree-c-embed-data, iree-benchmark-{executable,module}, iree-convert-
  parameters, iree-cpuinfo, iree-create-parameters, iree-dump-{module,
  parameters}, **libcoralnpu_simulator_mpact.so ← EXCLUDED by us**),
  `iree/runtime/`, `torq/_runtime_libs/torq-run-module`, `torq/runtime/`

The firmware side (guix-zephyr's `synaptics-sr2xx-ws` + synaptics SDK's
`samples/drivers/npu/cmake/prepare_torq_release.cmake`) only *requires*:
`iree/_runtime_libs/{iree-flatcc-cli,iree-c-embed-data}` and
`iree/compiler/_mlir_libs/{libIREECompiler.so,iree-compile,iree-opt,
iree-link,iree-lld,torq-compile}` (+ 5 relative symlinks from
_runtime_libs→_mlir_libs). My planned `release` output = merged wheel
contents (iree/, torq/, requirements.txt) → drop-in for their bundle.
The planned `out` output = FHS (bin/, lib/libIREECompiler.so,
lib/python3.12/site-packages/{iree,torq}).

## The build recipe (validated through configure; scratch in /tmp)

Host build = torq-compiler's `scripts/configure_build.sh` flag set, minus
simulator, with guix adaptations:

1. **Source tree**: non-recursive checkouts assembled (see
   `scripts/rebuild-scratch.sh`). Delete LFS pointer files:
   `third_party/runtimes-prebuilt/*.a` (4 files; they are 131-byte LFS
   pointers, real sizes libc.a 1.47MB etc.) and
   `third_party/torq-hw/cm/x86_64-*/libtorq_cm.a` (cmodel).
2. **Configure** (guix shell: cmake ninja clang lld binutils coreutils
   findutils diffutils gawk python python-nanobind patchelf file
   python-numpy linux-libre-headers):
   ```
   cmake -S src -B build -G Ninja \
     -DCMAKE_BUILD_TYPE=RelWithDebInfo \
     -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
     -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath=$RP" \
     -DCMAKE_MODULE_LINKER_FLAGS="-Wl,-rpath=$RP" \
     -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-rpath=$RP" \
     -DIREE_ENABLE_SPLIT_DWARF=ON -DIREE_ENABLE_THIN_ARCHIVES=ON \
     -DIREE_HAL_DRIVER_LOCAL_SYNC=ON -DIREE_HAL_DRIVER_LOCAL_TASK=ON \
     -DIREE_BUILD_PYTHON_BINDINGS=ON -DIREE_BUILD_TESTS=OFF \
     -DIREE_BUILD_SAMPLES=OFF \
     -DTORQ_ENABLE_SIMULATOR=OFF -DTORQ_ENABLE_AWS_FPGA=OFF \
     -DPython3_EXECUTABLE=<python3.12> \
     -DFETCHCONTENT_SOURCE_DIR_NANOBIND=<nanobind-src> \
     -DFETCHCONTENT_SOURCE_DIR_LIBBACKTRACE_SRC=<libbacktrace-src>
   ```
   **configure COMPLETED SUCCESSFULLY** (2026-11-24, ~25s+14s generate;
   full take ~5 min incl. probes).
   - `$RP` = store rpath probe: link `int main(){}` with guix **g++**
     (the wrapped gcc driver injects store rpaths; the clang driver does
     NOT), `readelf -d | sed -n 's/.*\(RUNPATH\|RPATH\).*\[\(.*\)\].*/\2/p'`
     → on this box:
     `/gnu/store/m31vlvwm79m89fk3xk0z4h7snk61y510-glibc-2.41/lib:/gnu/store/nb93wddhgyl6l0dfij5gd71gf4cmkiz1-gcc-14.3.0-lib/lib`
     (saved: scripts/scratch/store-rpath.txt). Without this, every try_run
     probe and every built tool fails to exec (127, "cannot open
     shared object libstdc++").
   - Do NOT pass `IREE_ENABLE_LLD=ON`: IREE then appends `-fuse-ld=lld`
     to global linker flags; store lld writes the *system* dynamic linker
     path (fixable with --dynamic-linker) but the deeper problem (missing
     rpath) is cleaner solved by letting the clang driver use guix's
     wrapped `ld`. The bundled lld still BUILDS (the llvm-cpu backend
     enables `clang`+`lld` LLVM projects unconditionally; the
     `iree-lld` tool comes from it).
   - `IREE_ERROR_ON_MISSING_SUBMODULES` is set OFF by torq's CMakeLists;
     `IREE_INPUT_TORCH` defaults ON (torch-mlir needed);
     `IREE_INPUT_STABLEHLO` ON (stablehlo needed); benchmark needed
     (IREE_ENABLE_THREADING default ON); googletest only if
     IREE_BUILD_TESTS (OFF) — but top-level `add_subdirectory(tests)` is
     unconditional, so googletest was placed anyway as fallback.
3. **Staged build** (scripts/scratch/build.sh, -j12):
   - stage 1: `cmake --build build --target clang lld` (bundled
     clang/lld; ninja targets `clang++`/`ld.lld` do NOT exist — only
     `clang`, `lld`; ensure `build/third_party/iree/llvm-project/bin/ld.lld`
     via `ln -s lld ld.lld` — the runtimes toolchain files reference it)
   - stage 2a/2b: runtimes sub-builds from
     `src/third_party/iree/third_party/llvm-project/runtimes`
     (standalone mode; needs the monorepo siblings llvm/, compiler-rt/,
     libc/ — all inside the llvm-project fetch). Flags per
     torq-compiler `scripts/build_runtimes.sh`:
     - riscv32: `-DLLVM_ENABLE_RUNTIMES=libc;compiler-rt
       -DCOMPILER_RT_BAREMETAL_BUILD=ON -DTEST_COMPILE_ONLY=ON
       -DLLVM_DEFAULT_TARGET_TRIPLE=riscv32-none-elf -DLLVM_INCLUDE_TESTS=OFF
       -DCMAKE_BUILD_TYPE=Release -DLLVM_LIBC_FULL_BUILD=ON
       -DLIBC_CONF_THREAD_MODE=LIBC_THREAD_MODE_SINGLE
       -DLIBC_TARGET_TRIPLE=riscv32-none-elf` + toolchain.riscv.cmake
     - x86_64: `-DLLVM_ENABLE_RUNTIMES=compiler-rt -DCOMPILER_RT_BUILD_BUILTINS=ON
       -DCOMPILER_RT_BUILD_{SANITIZERS,XRAY,LIBFUZZER,PROFILE,MEMPROF,ORC}=OFF`
       + toolchain.x86.cmake
     - both: `-G Ninja -DIREE_BUILD_DIR=<TOP-BUILD-DIR>` where TOP-BUILD-DIR
       is the *top-level torq build dir* (toolchain points at
       `$IREE_BUILD_DIR/third_party/iree/llvm-project/bin/{clang,clang++,ld.lld}`)
     - both: same 3 `-DCMAKE_*_LINKER_FLAGS=-Wl,-rpath=$RP`
   - stage 3: copy archives to `src/third_party/runtimes-prebuilt/`:
     rt-riscv/compiler-rt/lib/generic/libclang_rt.builtins-riscv32.a,
     rt-riscv/libc/lib/{libc.a,libm.a},
     rt-x86/compiler-rt/lib/generic/libclang_rt.builtins-x86_64.a
     (these are embedded as DATA into the compiler: css_bootstrap
     BINARY_DESC riscv archives + `.incbin` x86_64 builtins — required
     for torq-compile to function; building them is NOT a binary hack)
   - stage 4: `cmake --build build -j12` (everything else: LLVM libs,
     MLIR, stablehlo, torch-mlir, IREE, torq, css_bootstrap, tools,
     python bindings). css_bootstrap compiles riscv kernel objects with
     the bundled clang (target dep — ninja orders it after stage 1).
4. **Install** (scripts/scratch/install.sh, draft — verify paths after
   stage 4): python build trees (dereference symlinks! torq python files
   are cmake-created symlinks into the source tree):
   - `build/third_party/iree/compiler/bindings/python/{iree,torq}`
   - `build/third_party/iree/runtime/bindings/python/{iree,torq}` (merge
     `iree/` from runtime into `iree/` from compiler)
   - `src/python/torq/{lab,gen_config}` (pure python, from source)
   - `src/third_party/iree/integrations/tensorflow/python_projects/iree_tf/iree/tools/tf` (if present)
   - tools: `build/third_party/iree/tools/*`,
     `build/compiler/tools/torq-compile`,
     `build/runtime/tools/torq-run-module`,
     `build/third_party/iree/lib/libIREECompiler.so`
   - release/ = merged python trees + firmware symlinks
     (`iree/_runtime_libs/iree-{compile,opt,link,lld}` +
     `torq-compile` → `../compiler/_mlir_libs/...`)
   - out/bin tools that need libIREECompiler.so must get
     `patchelf --set-rpath '$ORIGIN/../lib'` (build-tree binaries carry
     $ORIGIN rpath, which is correct for release/ but not for out/bin)

## Guix-side gotchas (learned this session)

- Pinned guix = 6d5255de9 (source was at
  `/gnu/store/5cvsz6vsdgybkz354qzk42fr4hsqq1vh-guix-6d5255de9` — may be GC'd;
  a clone existed at `/tmp/tmc`, gone after power-off; re-fetch via
  `git clone --depth 1 https://git.guix.gnu.org/guix.git && git fetch
  --depth 1 origin 6d5255de9...`).
- `git-reference` has only url/commit/recursive? — NO depth. git-fetch
  strips `.git` (checkout is a plain tree). `git-fetch/lfs` exists — do
  NOT use it (LFS = the prebuilt binaries we're avoiding).
- Profile guix is an eikcaz fork (22d65f6); `guix search` = `guix package -s`
  with REGEX args (no --name flag). Default `python` = 3.12.12 (= cp312 ✓),
  `python-nanobind` exists (2.10.2 in profile; pinned guix has 2.4.0 —
  irrelevant, we seed source instead), clang/lld 22.1.8, cmake 4.1.3,
  ninja, patchelf, ccache present.
- `guix time-machine -C channels.scm -- describe` FAILED this session with
  "Git error: cannot locate remote-tracking branch 'origin/master'"
  (retried twice; manual `git clone --depth 1` of git.guix.gnu.org works
  and redirects to codeberg). Uninvestigated — try again next session;
  fallback: `guix time-machine` from a different guix, or make the
  channel usable via `guix pull`/local channel add, or build with
  `guix build -L synaptics` under the profile guix (semantics slightly
  differ: pinned guix has python-nanobind 2.4.0 vs 2.10.2 — fine).
- cmake-build-system (pinned guix): default generator "Unix Makefiles"
  (pass `#:generator "Ninja"`; ninja is auto-added as input
  `ninja/pinned`); default cmake = cmake-minimal; phases from
  `guix build cmake-build-system` `%standard-phases` = gnu standard minus
  bootstrap, with 'build 'check 'configure 'install replaced. Builder
  convention: 'unpack chdirs into $out; cmake 'configure does
  `mkdir ../build; chdir ../build` and computes srcdir as
  `../<basename(srcdir)>` — so source in a sibling `src/` dir works with
  the stock configure. Phases are invoked via `(apply proc args)` with
  the full build-args keyword list → my replacement lambdas must take
  `#:key ... #:allow-other-keys`.
- **Package-file bug to fix**: I wrote phases as host-side
  ``(modify-phases %cmake-standard-phases ...)`` — `%cmake-standard-phases`
  is not exported by `(guix build-system cmake)` (builder-side name is
  `%standard-phases`). Use a gexp: `#~(modify-phases %standard-phases ...)`.
  (With host-side `sexp->gexp`, symbols are inlined as literals — only
  gexp form resolves at build time.)
- Also to fix: missing exports (torq-nanobind, torq-robin-map,
  torq-libbacktrace); the `#~(...)`` phase gexp inside backquoted
  arguments; `source-tree-package` helper's `(arguments '(#:subdir #f))`
  (redundant but ok); 'install phase is a placeholder.
- copy-build-system defaults strip/shebang/validate/tests ON — my
  source-tree lower disables them.
- gnu 'set-paths: PATH = native+target input bins; `sh` available via bash
  (guix bash output has bin/sh); `sed` via standard packages.
- Sandbox: /gnu/store is mounted read-only; builds have NO network →
  all fetches must be origins (FetchContent preseeded ✓).
- `cmake --install --list-components` removed in cmake 4 → assemble
  outputs by explicit copies (deterministic anyway).

## Scratch state at power-off

- `/tmp/torq-build/build` configured OK; **stage 1 (bundled clang/lld)
  was ~45% done** (ninja killed at ~1550/3600 tasks) when I was told to
  power off. All ninja/clang processes killed.
- `/tmp` contents are LOST on reboot: re-run `scripts/rebuild-scratch.sh`
  then `scripts/scratch/{configure.sh,build.sh}` (configure.sh re-probes
  the rpath automatically).
- `/tmp/torq-explore` had the clones (also lost; rebuild-scratch recreates).
- Reference wheels: saved in `scripts/scratch/`.
- The guix-zephyr agent's firmware side is unaffected by all this; their
  `ws/apps/npu_profiler` + host boot flow works per their STATUS.md
  (100-run face profile done 2026-11-24).

## Next steps (in order)

1. **Fix `synaptics/packages/torq.scm`**: gexp phases
   (`#~(modify-phases %standard-phases ...)`), complete exports, finish
   'install phase per the recipe above (verify exact build-tree paths
   first via scratch stage 4), drop the `lld` native-input if unused
   (keep binutils, gcc, coreutils, findutils, linux-libre-headers,
   python, python-numpy, patchelf; cmake+ninja are auto-added).
2. **Validate the recipe end-to-end in scratch** (fast feedback loop):
   `scripts/rebuild-scratch.sh` → `configure.sh` → `build.sh` (stage 1
   ~40-60 min, stage 2 ~10 min, stage 4 ~1-2 h on 12 cores) →
   `install.sh` → sanity: `release/iree/compiler/_mlir_libs/torq-compile
   --help`, `python3 -c "import torq.compiler, iree.runtime"`,
   diff release/ against wheel file lists (expect: no mpact .so, no
   dist-info, maybe extra/missing tools).
   Known risks to watch in stage 4: css_bootstrap riscv compile with
   bundled clang (needs rpath'd clang binary ✓ stage 1),
   `-Werror` with clang 22 on LLVM 22 sources (IREE CI uses clang —
   should be ok), python bindings nanobind stubgen (needs `python3`
   PATH at build time ✓), torch-mlir build inside IREE (large),
   `iree-benchmark-*` tools (benchmark lib).
3. **Run the guix build**: commit repo → `guix time-machine -C
   channels.scm -- build torq-compiler` (first resolve the time-machine
   git issue; fallback noted above). Watch the llvm-project git-fetch
   (full fetch ~2-4 GB).
4. **Integration** (with the other agent): replace the two
   `torq-*-release` wheel packages in `../guix-zephyr/zephyr/zephyr/
   packages/torq.scm` `synaptics-sr2xx-ws` with my `torq-compiler`
   `release` output (same layout; keep the 5 symlinks step). Their
   firmware package then builds against the from-source tools.
5. Longer term (not started): aarch64/SOC runtime wheels (release also
   ships cp312-aarch64 wheels for the astra machina host build —
   out of scope until asked), turbine wheel (needs torch — skip).

## Environment facts

- Host: Guix (eikcaz fork profile), 12 cores, 62G RAM, ~289G free on
  /gnu/store (2026-11-24).
- SR200 board state per `~/.synaptics/zephyr/STATUS.md` (west agent):
  SPI-slave boot switches etc. — no action needed from me.
- `~/.synaptics/zephyr/ws/` = west workspace (do not disturb; the other
  agent's trees).
- guile on this box is "strict" (per guix-zephyr notes): import
  (rnrs io ports), (srfi srfi-26) etc. explicitly in builders if needed.

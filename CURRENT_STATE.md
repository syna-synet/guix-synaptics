# CURRENT_STATE — guix-synaptics: TORQ compiler/runtime from source

_Last updated: 2026-11-28 ~01:40. **AGENTS.md tasks 1–5 implemented;
verification rebuild of torq-compiler in progress** (relaunched after the
modularization refactor; prior outputs x9i7536q…/7b5ibpb0… remain valid
references until the new build lands). Read top to bottom before
continuing._

## Session 4 (2026-11-28) — tasks 1–5: layout flatten + modularization

### Repo layout (task 1 + 2) — DONE

```
.guix-channel            no 'directory' field → channel source = repo root
.guix-channels           channel set (RENAMED from channels.scm — see below)
synaptics/
  packages.scm           (synaptics packages) + search-patch + copy-sources
  packages/torq.scm      (synaptics packages torq) — 11 packages
  patches/torq-tools-link-order.patch
synaptics/synaptics/     GONE (nesting removed; source-tree.scm deleted, task 1)
```

- `gnu/packages.scm` ↔ `(gnu packages)` pattern: `synaptics/packages.scm` ↔
  `(synaptics packages)`.  Mechanism (pinned guix, verified in source):
  non-self-build channels use `standard-module-derivation` — the module
  union is a SYMLINK to `checkout/<directory>` and every .scm beneath it
  is compiled/loaded; `(synaptics packages)` resolves under that dir.
- **channels.scm → .guix-channels (non-.scm), for two independent
  reasons found empirically:**
  1. The module union compiles+loads EVERY .scm in the channel source;
     a bare channel-list file fails there (its `channel`/`make-channel-
     introduction` constructors are unbound in a fresh module), and a
     module-form file fails in the opposite direction (see 2).
  2. Modern guix (the host CLI here, 22d65f6) reads -C files with
     `(load* FILE %safe-channel-bindings #:isolated? #t)` — an isolated
     module holding ONLY the channel-related identifiers: not even
     `define-module`.  A module-form channels.scm dies with "define-module:
     unbound variable" there.  (A module-form file was fully tested and
     works under the PINNED guix's loader — but the host CLI is what
     users/agents actually run, so the file is plain-list + non-.scm.
     Naming follows shepherd's top-level `.guix-channels`, per the user's
     stated preference.)
- `search-patch`: %channel-root is now the fileset ROOT, so %patch-path =
  `<root>/synaptics/patches` (was `<root>/patches` under the nested
  layout).  Verified via tm repl before the fix ("patch not found").

### Task 3 (validate-runpath?) — DONE: the #f is GONE

The suspicion was right.  `validate-needed-in-runpath` ((guix build
gremlin)) expands $ORIGIN against the file's dir and keeps the entries
that pass `store-file-name?` — and with the outputs IN THE STORE, the
expanded FHS paths (e.g. `<out>/bin/../lib`) do.  Ran it over every ELF
the phase would check (out/{bin,lib}, incl. the python trees): 50/50
PASS, 0 bogus entries.  The #f was a session-3 precaution the phase never
ran behind (that build died in 'install first).  Removed the override;
builder now carries `validate-runpath? #t`.  Phase order: install →
patch-shebangs → strip → validate-runpath, so it sees the final tree.

### Task 4 (unpack writability) — DONE: kept, comment corrected

The old comment ("the gnu 'unpack phase would unpack straight into the
output") was wrong: standard gnu 'unpack copies into $NIX_BUILD_TOP/source
and makes files writable ("for convenience", guix/build/
gnu-build-system.scm).  Our replacement kept for two deliberate reasons,
now documented in the phase: (a) the src/-beside-build/ layout the
'build/'install phases reference by absolute path; (b) DIRECTORY
writability (find-files #:directories? #t) — the standard phase makes
only files writable, but this build deletes/repopulates third_party/… in
the source tree and stages archives into src/third_party/runtimes-prebuilt.

### Task 5 (modularization) — DONE, verification build pending

- 10 sub-packages, all `define-public`, built with a minimal local
  `source-tree` build system (out = store copy of the checkout):
  torq-iree, torq-llvm-project, torq-torch-mlir, torq-stablehlo,
  torq-flatcc, torq-benchmark, torq-googletest, torq-nanobind,
  torq-robin-map, torq-libbacktrace.  `guix build torq-nanobind` etc.
  work (verified: 4 built, outputs = checkout trees, 0444/0555).
- Origins are byte-identical to the pre-refactor ones (file-name
  included: "robin-map-2.3.1-0.4ec1bf1-checkout" etc.) → the 10 git
  checkouts in the store are REUSED, no re-fetch.  Verified: the new
  torq-compiler builder inlines the same checkout store paths as the
  old one (zv2i9qnh… torq-iree, rm7iak70… llvm-project, …).
- torq-compiler 'prepare = `#$(copy-sources %torq-sub-sources)` —
  `copy-sources` in (synaptics packages) takes (PATH . PACKAGE) pairs
  and returns a gexp that lowers to a phase: for each pair, rm -rf the
  dst, cp -a the package's ORIGIN (via 'package-source) into it, make it
  writable (files+dirs).  LFS-pointer cleanup moved to a separate
  'remove-prebuilt phase.  FetchContent trees use "../nanobind" etc.
  (relative to src/ = cwd after 'unpack).
- **gexp gotchas hit & settled (pinned guix!):**
  - `,#(...)` is NOT an embedded-gexp splice in this guix — `#(` is a
    guile-3.0 native opaque object; the outer gexp quoted it unexpanded
    into the builder.  `#$(expr)` is the splice; the expression is
    evaluated in the gexp context and a <gexp> result is merged.
  - The `gexp` MACRO requires a STATIC form; runtime data flows in via a
    local referenced by a literal `(ungexp pairs)` node — the
    `with-build-variables` pattern.  A runtime-built `(gexp (list …
    (list 'ungexp val)))` fails ("no 'ungexp substitution").
  - Thunk/closure PATHS cannot be carried into the builder (procedures
    don't serialize); relative "../…" strings used instead.
  - bag-build must return a DERIVATION (gexp->derivation), not a gexp
    ("Wrong type to apply: #<gexp>").
  - **lambda* in guile 3.0.9: `#:rest` also captures the NAMED
    keywords.**  That's how cmake's bag arguments carry #:source to
    cmake-build.  A lower that names the keys without #:rest loses them
    → source #f → `copy-recursively #f` at build time.
  - `package-origin` doesn't exist in pinned guix — it's
    `package-source`.
  - The `build-system` record has only name/description/lower (no
    actions/build fields) in pinned guix.
- Naming: sub-packages are torq-* to namespace them; guix-zephyr has its
  own torq-iree/torq-flatcc source-tree packages — consumers import
  (synaptics packages torq) with #:prefix (already the documented
  idiom), so no clash in practice.

### Verification status

- `tm.sh describe` ✓ (channel instances build at the flattened layout).
- `tm.sh build -n torq-compiler` ✓ (single drv; 10 checkouts as inputs;
  builder prepare phase inspected: pair list with store paths, correct
  order, `validate-runpath? #t`).
- `tm.sh build torq-{nanobind,robin-map,libbacktrace,flatcc}` ✓.
- **Full `tm.sh build torq-compiler` relaunched** — after it lands:
  diff out/ + release/ file lists and key hashes against
  x9i7536q…/7b5ibpb0… (should be content-identical: same sources,
  same recipe; the prepare phase copies the same checkouts).

### Gotcha: stale same-name outputs from the fork era

`guix build torq-robin-map` once silently "succeeded" by hitting an OLD
store output (9h8g8v…-torq-nanobind-2.9.0, p7b9h1l0…-torq-robin-map…)
left by a Nov-25 fork experiment with copy-build-system packages of the
same names.  Check drv identity, not just success, when building
sub-packages.

## ✅ torq-foss STATUS: DONE (2026-11-26)

`./scripts/tm.sh build torq-compiler` succeeded (~7h wall incl. channel
fetch; build phase ~5.5h). Verified against the outputs:

- out/: 16 tools in bin/ (all run), lib/libIREECompiler.so,
  lib/python3.11/site-packages/{iree,torq,requirements.txt}.
- release/: 298 files + 5 firmware symlinks; file-list diff vs the
  official wheels (cp-normalized) is EXACTLY the documented expectation:
  + torq_compile_python_tool, + requirements.txt; −
  libcoralnpu_simulator_mpact.so (cmodel), − _package_test.py.
- RUNPATHs byte-match the wheel design (+ probed store rpath:
  glibc-2.41 yj053cys…, gcc-14.3.0-lib lyk51h6j…).
- All ELFs PT_GNU_STACK RW (execstack clear worked on the real build).
- python: `import iree.compiler, iree.runtime, torq.compiler,
  torq.runtime` OK in BOTH layouts (needs numpy + ml_dtypes on
  PYTHONPATH — ml_dtypes is the canonical pinned-guix
  python-ml-dtypes 0.5.3, substituted from bordeaux; my port attempt was
  redundant and deleted).
- **E2E PROOF**: `iree.compiler.compile_str(mlir,
  target_backends=["llvm-cpu"])` → 12.7KB vmfb →
  `iree.runtime.load_vm_flatbuffer(vmfb, driver="local-task")` →
  `mod["main"]()` → correct 2x3xf32 tensor. Compiler+runtime fully
  functional from source.

### Python API of this 2.3.1 fork (for the profiler work)

- compile: `iree.compiler.compile_str` / `compile_file` (NOT
  `iree.compiler.compile` — that name doesn't exist here).
- run: `iree.runtime.load_vm_flatbuffer(vmfb, driver="local-task")`
  → `BoundModule`; call via `mod["func_name"](...)`; returns numpy
  arrays directly (no .as_numpy()). `driver`/`backend` is REQUIRED.
  SystemContext: `Config(driver_name=...)`,
  `SystemContext(vm_modules=[raw VmModule], config=...)`,
  `add_vm_modules` on a DYNAMIC context (vm_modules=None).
- **torq.runtime profiler API**: `InferenceRunner`,
  `VMFBInferenceRunner`, `run_vmfb`, `profile_vmfb_inference_time`,
  `profile_vmfb_resources` ← the user's long-term goal hooks.

### Next steps (in order)

1. **Integration** with the guix-zephyr agent — full handoff doc in
   `docs/integration-guix-zephyr.md` (channel import, release-output
   input idiom `(list synaptics-torq:torq-compiler "release")` →
   %build-inputs key `"torq-compiler:release"`, EEXIST symlink guard,
   keep their PT_INTERP fold, drop the two wheel packages).
   Their profiler (zephyr-npu-profiler-sr257-rdk-cm85) is already
   working on the wheel-based bundle — swapping to the release output
   is the drop-in.
2. **torq-proprietary variant** (design scouted, see section below):
   `~/tmp/torq-hw-11-03-2026.tgz` overlay + `-DCMODEL_SRC_DIR` +
   `TORQ_ENABLE_SIMULATOR=ON` → cmodel from source → test suites.
3. torq-hack variant (deferred; static binaries — only if asked).

## Who/what

I am the **guix-synaptics agent** (working dir `~/.synaptics/zephyr/guix-synaptics`,
a git repo = a new Guix channel). Per the task file
(`~/.synaptics/zephyr/guix-synaptics/AGENTS.md`, newest AGENTS.md):

- Two agents: the west build agent (`ws/`, `hostboot.sh`) and the
  "guixy" agent in `../guix-zephyr` (firmware byte-identical to west).
- **My job: package the TORQ compiler/runtime cleanly FROM SOURCE** in
  Guix (replaces their prebuilt release-wheel packages).
- Main build goal: `https://github.com/synaptics-torq/torq-compiler.git`
  Core dependency: `https://github.com/synaptics-torq/iree.git`
- Guix git-fetch is all-or-nothing recursive → **non-recursive clones**;
  sub-repo origins are gexp inputs copied in by 'prepare.
- User constraint: **no binary hacks**. Delete prebuilt binaries found;
  cmodel (libtorq_cm.a), coralnpu-mpact simulator, and
  `third_party/runtimes-prebuilt` LFS archives excluded;
  `TORQ_ENABLE_SIMULATOR=OFF`. (Clearing the spurious execstack flag in
  the install phase is NOT such a hack: it reproduces the official
  wheel's RW flag; see "execstack" below.)

## Session 3 (2026-11-26) — install phase validated, sandbox build relaunched

The previous sandbox build completed unpack→build (4631/4631)→check and
failed in 'install at `use-modules` — this session fixed install for
good by **dress-rehearsing the actual phase lambda in the exact builder
guile** against the finished scratch build tree (method below), finding
and fixing five real bugs:

1. **`(ice-9 strcut)` does not exist in the builder guile.**
   Builder guile = 3.0.9 (store `aqpggy9i…`, via the `ccxagad0…`
   wrapper) with a **stripped module set**: `share/guile/3.0/ice-9/`
   has rdelim/ftw/popen/string-fun/vlist/ports/… but NO strcut.scm and
   NO strings.scm. However `string-suffix?`, `string-prefix?`,
   `string-contains` are **VM primitives** (work with no import at
   all) — verified in the builder guile. The install phase now imports
   only `(guix build utils) (ice-9 ftw) (ice-9 rdelim) (ice-9 popen)`.
   (The earlier "strcut fix" commit was wrong in both directions; this
   is the settled answer.)
2. **python-version probe was silently returning ""** — `invoke`
   (= `system*`) writes the child's stdout to the build log fd, NOT to
   the current output port, so the `with-output-to-port` capture got
   nothing → would have produced `out/lib/python/site-packages`.
   Fixed with `open-pipe*` from `(ice-9 popen)` — note the builder
   guile's `open-pipe` is the bash-string compat wrapper
   `(open-pipe command mode)`; `open-pipe*` is `(mode command . args)`.
   Verified: captures `<3.11>` exactly.
3. **`cp` trailing-slash bug (4 sites)**: `(invoke cp SRC pydir "/")`
   passes `"/"` as a third operand. Folded into the destination string.
4. **rpaths rewrote the wheel's $ORIGIN-relative parts to a flat
   `$ORIGIN`** (would have broken `torq/_compiler_libs/torq-compile`,
   and `$ORIGIN:../lib` has a CWD-relative `../lib` entry — broken).
   Now mirrors the **official 2.3.1 wheels** per directory (verified
   against both wheels with readelf), plus the probed store rpath for
   libstdc++/glibc:
   | dir (per root ∈ {pydir, release}) | $ORIGIN part |
   |---|---|
   | out/bin | `$ORIGIN/../lib` |
   | out/lib | (store only) |
   | iree/compiler/_mlir_libs | `$ORIGIN` |
   | torq/_compiler_libs | `$ORIGIN/../../iree/compiler/_mlir_libs` |
   | iree/_runtime_libs | `$ORIGIN` |
   | torq/_runtime_libs | `$ORIGIN/../../iree/_runtime_libs` |
   The firmware's 5 symlinks (release/iree/_runtime_libs/iree-{compile,
   opt,link,lld} → ../compiler/_mlir_libs/…) work because **$ORIGIN for
   a symlinked main executable is the REALPATH's directory** (verified
   empirically: glibc 2.41 resolves via the target file's dir).
   All .so's in the python trees live in exactly two dirs (_mlir_libs:
   14, _runtime_libs: 1) — both covered. Runtime tools' NEEDED lists
   are self-contained (our build has no cmodel .so dep — the official
   wheel's runtime tools NEED libcoralnpu_simulator_mpact.so; ours
   don't, since TORQ_ENABLE_SIMULATOR=OFF).
5. **`:validate-runpath? #f` added to arguments.** The standard phase
   searches DT_NEEDED only in /gnu/store runpath entries; out/bin tools
   need out/lib/libIREECompiler.so (non-store, by FHS design) → would
   error. ($ORIGIN entries are just "bogus" warnings there.)
6. **execstack bug (the big one, root-caused via minimal repro):**
   `css_kernel_riscv.S` (TORQ css_bootstrap plugin, hand-written asm,
   in the IREE fork source) is assembled **without a
   .note.GNU-stack section**; GNU ld (binutils 2.44 — what the clang
   driver actually invokes; there is NO `-fuse-ld` anywhere in
   build.ninja, and lld's bin dir has no plain `ld`) applies its
   deprecated "missing .note.GNU-stack implies executable stack"
   heuristic → libIREECompiler.so gets PT_GNU_STACK **RWE** → modern
   kernels refuse to dlopen execstack .so's → `import iree.compiler`
   would fail. The official wheels are RW because they were linked with
   **Ubuntu LLD 18** (no such heuristic — verified lld-14/lld-22 both
   RW on the minimal repro; bfd RWE). Fix: `patchelf --clear-execstack`
   in the same invocation as `--set-rpath` (no-op when already clear;
   verified). The kernel never actually gets an executable stack —
   nothing in the code needs one.
   (Source-level alternative: add
   `.section .note.GNU-stack,"",@progbits` to css_kernel_riscv.S via an
   origin patch — deferred; the install-phase clear is self-contained
   and covers any future note-less objects.)

### Dress-rehearsal method (reusable!)

The drv's build script (extractable: the drv is a shell script;
`cat /gnu/store/<hash>.drv` shows Derive(…) with the builder script
path, builder guile path, and env) runs
`guile --no-auto-compile -L <module-import> -C <module-import-compiled>
<builder-script>`. To test a single phase WITHOUT a 3h build:

1. Load the package: GUILE_LOAD_PATH=<module-union>/share/guile/site/3.0
   :<channel-repo>/synaptics, GUILE_LOAD_COMPILED_PATH=<union>/lib/
   guile/3.0/site-ccache, with the **builder guile wrapper**
   (/gnu/store/ccxagad0…-guile-wrapper/bin/guile) + `--no-auto-compile`.
   The module union for the pinned channel set:
   /gnu/store/y3nyrx78vvfkbfamlcsr8k09n9mkr3d0-guix-module-union.
2. `(package-arguments torq-compiler)` is a FLAT keyword list
   (`#:tests? #f #:generator … #:phases <gexp>` — not an alist).
   Extract the phases gexp, then `(gexp->approximate-sexp gexp)` (the
   only useful exported gexp accessor; gexp-proc/gexp-expression are
   NOT exported in this guix) → pure sexp tree with nested lambdas
   inlined and sub-repo gexp-inputs as `(*approximate*)` (the install
   lambda has no inputs → exact).
3. Find the `(replace (quote install) LAMBDA)` node (cadr is a QUOTE
   list), `eval` the lambda sexp, define `%outputs`/`%build-inputs`
   (the real build script defines them itself; in the harness define
   them at top level with real store paths: coreutils-9.1
   00jndwhy…, patchelf-0.18.0 dfmq2p4b…/pz5qzbjd…, python-3.11.14
   fg57qxli…/pv50hmdx…), `setenv NIX_BUILD_TOP <work>`, and call it.
4. Mock workdir: symlink src→/tmp/torq-build/src, build→/tmp/torq-
   build/build, copy store-rpath.txt. Out/release: real empty dirs.
   Harness: /tmp/it.scm (recreate from git history if lost — it's a
   scratch tool, not committed).
   Caveats: host guile is "strict" (import mkdir-p etc. explicitly);
   /bin/bash doesn't exist (use /run/current-system/profile/bin/bash in
   shebangs); readelf/patchelf need `guix shell binutils patchelf`;
   the scratch tree's .so's are cpython-312 (scratch python 3.12) while
   the harness python is 3.11 → python IMPORT tests mismatch by
   design; use `ctypes.CDLL` on the .so's to test dlopen/RUNPATH
   mechanics instead.

### Rehearsal results (all PASS)

- phase completes; out/ + release/ layouts exact (16 tools in out/bin,
  libIREECompiler.so in out/lib, python3.11 site-packages, 5 firmware
  symlinks in release).
- RUNPATHs byte-match the wheel design in all six dirs; all ELFs RW.
- torq-compile/iree-compile/iree-run-module/torq-run-module run from
  every location, **including through the firmware symlink**.
- ctypes dlopen of _ireeDialects/_mlir/_runtime .so's resolves via
  $ORIGIN.

## STATUS (2026-11-26 ~16:00) — SUPERSEDED (build succeeded; see top)

- **Full sandbox build relaunched**: `./scripts/tm.sh build
  torq-compiler` (nohup, /tmp/torq-guix-build.log). New drv
  0rzsfr415mwn5z84q2c6v2088169s3i8 (phase changes → new hash). Inputs
  (checkouts) are store-cached → only the big build re-runs (~3h).
  Remaining risks: low — every phase except install was proven by the
  previous run; install was proven by the rehearsal (modulo python
  3.11 vs 3.12 .so names, which the sandbox gets natively consistent).
- When it finishes, verify:
  1. `ls /gnu/store/*-torq-compiler-2.3.1{,-release}`;
  2. run out/bin/torq-compile --help, release/…/torq-compile --help
     (both copies), through the firmware symlink;
  3. `PYTHONPATH=<release> python3 -c "import iree.compiler,
     iree.runtime, torq.compiler, torq.runtime"` with the STORE python
     3.11 + python-numpy (cp311 .so's now match);
  4. diff release file list vs the wheels in scripts/scratch/
     (expect: no mpact .so, cp311 not cp312, +share/doc? NO —
     install-license-files can't locate the source dir in our workdir
     layout → no doc; verify), no __pycache__.
- **Next**: integration with guix-zephyr agent — swap the two
  `torq-*-release` wheel packages in
  ../guix-zephyr/zephyr/zephyr/packages/torq.scm `synaptics-sr2xx-ws`
  for my `release` output (same layout; the 5 firmware symlinks are
  already in it).

## Builder-guile module set (settled facts)

Builder guile 3.0.9 `aqpggy9i…` (wrapper `ccxagad0…`):
- share/guile/3.0/ice-9/ has: and-let-star, arrays, atomic,
  binary-ports, boot-9, buffered-input, calling, command-line,
  common-list, control, copy-tree, curried-definitions, deprecated,
  documentation, eval, eval-string, exceptions, expect, fdes-finalizers,
  format, ftw, futures, gap-buffer, getopt-long, hash-table, hcons,
  history, i18n, iconv, lineio, list, local-eval, ls, match, networking,
  null, occam-channel, optargs, peg(.s), poe, poll, popen, ports, posix,
  pretty-print, psyntax, q, quasisyntax, r5rs, r6rs-libraries,
  r7rs-libraries, rdelim, read, receive, regex, runq, rw, safe(r5rs),
  sandbox, save-stack, scm-style-repl, serialize, session, slib,
  stack-catch, streams, **string-fun**, suspendable-ports,
  textual-ports, threads, time, top-repl, unicode, vlist, weak-vector.
- MISSING (vs stock guile): **strcut, strings**, match.upstream,
  psyntax.go (ccache has psyntax-pp.go only), etc.
- Primitives available with NO import: string-suffix?, string-prefix?,
  string-contains, string=? etc.
- `(ice-9 popen)`: `open-pipe*` (mode command . args) is the usable
  helper; `open-pipe` (command-string mode) is a bash compat wrapper.
- `(guix build utils)` (from the module union) provides: invoke
  (=system* — child stdout goes to the BUILD LOG, not captured!),
  open-pipe-with-stderr (fork-based, DOES capture — alternative to
  open-pipe*), mkdir-p, find-files (dir #:optional pred(file stat)
  #:key (stat lstat) directories? fail-on-error?), delete-file-
  recursively, symlink (target file), false-if-exception, assoc-ref…

## Dress-rehearsal environment paths (this host)

- Builder guile wrapper: /gnu/store/ccxagad0fnzyh0z5xflh3wjlxn4la79n-
  guile-wrapper/bin/guile (→ aqpggy9i24nnx39d8ysxsms6zv4icnm5-guile-3.0.9)
- Module union (pinned channels): /gnu/store/y3nyrx78vvfkbfamlcsr8k09n9
  mkr3d0-guix-module-union
- store clang-22 driver (scratch's): /gnu/store/vwi434kpjk66va5pkvddw2lc63q
  q8s3g-profile/bin/clang++ (profile also has ld=bfd-2.44, ld.lld=lld-22)
- store clang-13 (sandbox's): 1wf151r5mlwnph753ixgzqq22msn7cg6-clang-13.0.1
- store lld-14: 9dxm0y3fy5vazykpxvpdl3nndxbbjgfx-lld-14.0.6
- binutils-2.44 (bfd ld, readelf): jkw2flqvva3vz0045k9c9xbjrjmmmyld
- patchelf-0.18.0: pz5qzbjdy11ndv3i3lq07d9r1agxxga4 (sandbox) /
  dfmq2p4b22bzdfyjn3c4irri4rixhhcg
- python-3.11.14: fg57qxli2l7ppc8198vfckln7jimsjl7 (harness) /
  pv50hmdxs15c32laa1vn03wkfl023wwk (sandbox)
- python-numpy-1.26.4 (cp311): y4c77aarfd1lkxvsbqw89caf2iv4aphw
- reference wheels: scripts/scratch/torq_{compiler,runtime}.whl
  (unpacked copies in /tmp/wheelx)

## What changed in torq.scm this session (committed)

- fb97599 install: drop (ice-9 strcut) import (primitives suffice)
- 44752c7 install: open-pipe* python probe; cp trailing-slash ×4;
  per-dir wheel-matching rpaths; #:validate-runpath? #f
- 3f383e6 install: --clear-execstack on all patched ELFs

## torq-proprietary variant — design (scouted 2026-11-26, not started)

Source delivery: `~/tmp/torq-hw-11-03-2026.tgz` (5 MB, REV 2584,
"torq_sw_2024_1212"; contains .git — skip it; also has AppleDouble
`._*` junk — exclude).

**The public repo already has the source-cmodel hook**:
`third_party/torq-hw/cm/CMakeLists.txt` — with empty
`CMODEL_SRC_DIR` it consumes the per-host prebuilt `libtorq_cm.a`
(the LFS binaries we exclude); with `-DCMODEL_SRC_DIR=<dir>` it
compiles the cmodel from `<dir>/{css,nss,top}/src/*.c` against
`../reg` (flags `-w -g -O0 -UNDEBUG`). Top-level CMakeLists always
`add_subdirectory` ct/, cm/, rt/; `TORQ_ENABLE_SIMULATOR` (default
ON) makes rt/ build the `torq_rt_cm` executable linking `torq_cm`.

Tarball layout matches the hook: cm/top/inc/torq_cm.h ✓,
cm/{css,nss,top}/src/*.c ✓, plus ct/ (desc_gen, newer than public),
rt/ (sim+fpga runtime), css_sw/, common/reg/{240801,241005,250321},
doc/, rename.py, REV. (Its own cm/CMakeLists.txt is a STANDALONE
project — do NOT use it; keep the public glue CMakeLists.)

Planned packaging (after torq-foss succeeds):
- variant package `torq-proprietary` (inherit torq-foss, rename),
- proprietary torq-hw delivered via `#(local-file
  "/home/zacchae/tmp/torq-hw-11-03-2026.tgz")` gexp input (proprietary
  delivery — no fetchable URL; local-file is honest here),
- 'prepare overlay: extract tgz into workdir staging; copy
  {css_sw,ct,rt,common,doc,REV,README*,rename.py} +
  cm/{css,nss,top} over third_party/torq-hw, KEEPING public
  cm/CMakeLists.txt + cm/torq_cm.h + reg/; delete the empty
  cm/x86_64-{Linux,Darwin} dirs and any LFS pointers,
- configure: TORQ_ENABLE_SIMULATOR=ON (drop the =OFF flag) +
  `-DCMODEL_SRC_DIR=<src>/third_party/torq-hw/cm`,
- goal per AGENTS.md: run the test suites (cmodel simulates
  silicon) — IREE_BUILD_TESTS back to ON? decide then (tests may
  need more inputs; the cmodel path also builds coralnpu-mpact?
  verify — TORQ_ENABLE_CORALNPU_SIMULATOR is a separate option,
  default OFF).

## Next steps — SUPERSEDED by the top section (build succeeded 2026-11-26 ~23:00).

## Scratch state (unchanged except additions)

- /tmp/torq-build: COMPLETE tree (src, build [all stages], rt-riscv,
  rt-x86, out, release from install.sh — the ORIGINAL draft install,
  no rpath patching). store-rpath.txt is scratch's (glibc-2.41 +
  gcc-14.3.0-lib).
- /tmp/torq-install-test: dress-rehearsal outputs (out/, release/)
  from the CURRENT gexp install phase (rpaths patched, execstack
  clear) — reusable for post-build comparison.
- /tmp/bisect{,*.sh}, /tmp/estest: execstack root-cause artifacts
  (link.sh = full-input relinker; bisect.sh = the (buggy-then-fixed)
  bisection; minimal repro in /tmp/estest/min: gcc -c main.c;
  ld -shared main.o css_kernel_riscv.S.o → bfd=RWE lld14/RW
  lld22/RW).
- css_kernel_riscv.S.o lives at build/third_party/iree/compiler/
  plugins/target/TORQ/torq/Codegen/css_bootstrap/CMakeFiles/
  iree_target_torq_Codegen_css_bootstrap_torq_kernel_riscv.objects.dir/
  (note: X86-64 machine — it's host-side bootstrap code despite the
  name).

## (previous sections preserved below)

## Session 2 (2026-11-25) outcomes (superseded where noted above)

- Sandbox build phase completes end-to-end (4631/4631); the install
  phase failures of 2026-11-26 are resolved by session 3.
- Source-tree packages are GONE: sub-repo origins referenced directly
  from the phases as gexp inputs.
- Dry-run of torq-compiler passed; (gnu packages) search-patch shadow
  bug fixed by importing (synaptics packages) LAST; dev-tool link-order
  bug fixed by origin patch (synaptics/patches/torq-tools-link-order.
  patch); scripts/tm.sh clears the stale file:// checkout cache —
  **use it for all time-machine invocations; commit before running**.

## Repo state (guix-synaptics)

```
.guix-channel            file:// metadata; NO 'directory' → source = repo root
.guix-channels           time-machine set: guix @ 6d5255de9 + this repo
                         (plain channel list; non-.scm so the module union
                          doesn't compile it — see Session 4)
synaptics/               (synaptics …) module dir, like gnu/ in main guix
  packages.scm           module + search-patch + copy-sources helpers
  packages/torq.scm      THE package file (source-tree build system +
                         10 sub-repo packages + torq-compiler)
  patches/torq-tools-link-order.patch
scripts/tm.sh            time-machine wrapper (clears checkout cache;
                         runs -C .guix-channels)
scripts/rebuild-scratch.sh, scripts/scratch/{configure,build,install}.sh
                         + store-rpath.txt + reference wheels
```

## torq.scm — what's in it

- A local `source-tree` build system (out = store copy of a git
  checkout) + 10 sub-repo source packages (torq-iree, torq-llvm-project,
  torq-torch-mlir, torq-stablehlo, torq-flatcc, torq-benchmark,
  torq-googletest, torq-nanobind, torq-robin-map, torq-libbacktrace)
  with nar hashes.  `copy-sources %torq-sub-sources` places them.
- Pinned-guix compat: (guix licenses) [NO (gnu licenses)],
  license:expat for MIT, home-page REQUIRED, hash REQUIRED,
  gcc from (gnu packages gcc), builder-phase imports must be explicit.
- Python: pinned guix `python` = 3.11.14; wheels come out cp311.
- 'build unsets C_INCLUDE_PATH et al (keeps CPATH); cmake configure of
  runtimes sub-builds takes NO -j; benchmark needs
  -Wno-c2y-extensions ONLY with clang-22 (scratch) — the sandbox's
  clang-13 rejects the flag (omitted in the gexp); TORQ tablegen race
  fixed by building the 14 tablegen targets first.
- 'install phase: see session 3 (rehearsed, all five fixes in).
- native-inputs: clang lld gcc binutils coreutils findutils
  linux-libre-headers python python-pyyaml python-numpy patchelf.

## Pinned revisions (authoritative set)

| repo | url | commit |
|---|---|---|
| torq-compiler | github.com/synaptics-torq/torq-compiler | `b090bbd207da9182fc7a3edf751e08bd909c02f6` (west pin, v2.3.1) |
| torq-iree | github.com/synaptics-torq/iree | `585aeccf0b7873983b38e5db8b28825c88699e65` (west pin) |
| llvm-project | github.com/iree-org/llvm-project | `579b215ed2913f6d5cdbd0304a6245e67508c88a` (iree gitlink; LLVM 22.0.0git) |
| torch-mlir | github.com/iree-org/torch-mlir | `2ba1619a4780dc555e34ba8c12a4c61f9e5db440` |
| stablehlo | github.com/iree-org/stablehlo | `6fabd27b15885179a3b6a601ea1e4171f2ed2c91` |
| flatcc | github.com/dvidelabs/flatcc | `9362cd00f0007d8cbee7bff86e90fb4b6b227ff3` |
| benchmark | github.com/google/benchmark | `99bdb2127d1fa1cff444bbefb814e105c7d20c45` |
| googletest | github.com/google/googletest | `52204f78f94d7512df1f0f3bea1d47437a2c3a58` |
| nanobind | github.com/wjakob/nanobind | `cc860b2b771a0003ce70415fc56ea18f61b0a153` (v2.9.0) |
| robin-map | github.com/Tessil/robin-map | `4ec1bf19c6a96125ea22062f38c2cf5b958e448e` |
| libbacktrace | github.com/ianlancetaylor/libbacktrace | `b9e40069c0b47a722286b94eb5231f7f05c08713` |

Not needed (excluded): tracy, vulkan/spirv/webgpu/musl-hsarc/nccl/rccl,
coralnpu-mpact (cmodel), iree-turbine/torq-examples/torq-tools/
torq-model-configs.

## What the release is (target layout) — wheel-verified this session

- release/iree/compiler/_mlir_libs/: 14 .so's (incl.
  libIREECompiler.so, all the _mlir* python exts) + iree-{compile,opt,
  link,lld} + torq-compile + torq_compile_python_tool + _mlir/ package
- release/iree/_runtime_libs/: 9 runtime tools +
  _runtime.cpython-311-*.so + the 5 firmware SYMLINKS →
  ../compiler/_mlir_libs/{iree-compile,iree-opt,iree-link,iree-lld,
  torq-compile} (NO __init__.py — namespace package, like the wheels)
- release/torq/_compiler_libs/{__init__.py,torq-compile};
  release/torq/_runtime_libs/{__init__.py,torq-run-module};
  release/torq/{compiler,runtime,lab,gen_config} python;
  release/requirements.txt
- out/: bin/ (16 tools), lib/libIREECompiler.so,
  lib/python3.11/site-packages/{iree,torq,requirements.txt}
- The firmware's prepare_torq_release.cmake only needs
  iree/_runtime_libs/{iree-flatcc-cli,iree-c-embed-data} +
  iree/compiler/_mlir_libs/{libIREECompiler.so,iree-compile,iree-opt,
  iree-link,iree-lld,torq-compile} + the 5 symlinks → all present.

## Pinned-guix gotchas (2026-11-25, verified)

- Pinned guix source: /gnu/store/76jx2plzrkyy2nkfkb1z13b5nllj2vrf-
  guix-6d5255d; installed: /gnu/store/5cvsz6vsdgybkz354qzk42fr4hsqq1vh-
  guix-6d5255de9.
- No (gnu licenses); MIT = license:expat; home-page REQUIRED; hash
  REQUIRED (`guix hash -S nar <checkout>` — validated 3×).
- python=3.11 (3.12 is python-next; no pyyaml for 3.12 in pinned guix).
- gcc = gcc-14 in (gnu packages gcc).
- Builder env: default in-scope modules = (guix build gnu-build-system)
  + (guix build utils); import everything else in the phase.
- `guix -e` takes ONE expression; host guile is strict for ad-hoc
  scripts (explicit imports; no flush-output-port; getenv not
  command-line-arguments).
- time-machine file:// channel checkout cache goes STALE → tm.sh.
- The channel build compiles every .scm under the channel source;
  data files (e.g. .guix-channels) must not be .scm, or the union
  compiles them.

## Environment facts

- Host: Guix (eikcaz fork profile), 12 cores, 62G RAM, ~270G free on
  /gnu/store; /tmp survives reboots (LV).
- Pinned guix for the channel: 6d5255de9.
- SR200 board state per ~/.synaptics/zephyr/STATUS.md (west agent).
- ~/.synaptics/zephyr/ws/ = west workspace (do not disturb).

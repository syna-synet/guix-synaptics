# CURRENT_STATE — guix-synaptics master (TORQ from source + zephyr integration)
_Read top to bottom on resume. As of Session 8, master is a PURE GUIX
CHANNEL: markdown/scheme/patches/text only, no blobs anywhere in its
history. The profiler firmware package now sources the profiler repo's
WORKING TREE (tarball reference dropped — see breadcrumb below)._

## Breadcrumb 2026-12-03 (profiler agent — Tasks 4/5 cross-repo update)

The profiler repo (syna-synet/profiler, still private) finished its
task 4 cleanup: its package (profiler/guix.scm) now builds from the git
checkout, the committed source tarball is GONE from its history and
disk.  Accordingly I pushed two commits to THIS master:

- 91ba6ba — torq-sr2xx.scm: the transitional duplicate firmware
  package's source switched from the (now nonexistent) tarball
  local-file to a local-file of the profiler repo's apps/npu_profiler/
  (recursive, git-predicate select on the repo root).
- 4bf6678 — fix: the git-predicate is wrapped in delay/force.  Channel
  instance builds compile the modules SANDBOXED, where the local
  profiler path doesn't exist; an eager (git-predicate ROOT) at module
  load blew up guix-synaptics.drv (canonicalize-path ENOENT).  
  local-file's own select?/absolute-file-name are already deferred
  (run at derivation-lowering time in the user process), so only the
  predicate needed the thunk.

Verified from the pushed master: the channel instance builds; the
package builds; firmware npu-profiler.bin md5 40847339dc29126c2e469a0f
eb61df71 (829,916 B) = byte-identical to the board-proven image (same
as the profiler repo's own package, which now also builds from the
checkout — its out: /gnu/store/fy5mgprb…-npu-profiler-0.1).

Still transitional (their call, when the profiler repo goes public):
swap that local-file for a public origin fetch.  Note the .guix-channel
here still declares a file:// canonical url + a file:// guix-zephyr
dependency — public-URL-izing is task-10 follow-up territory.

## Session 8 (2026-12-03) — task 10 done: pure-channel repo + history de-blobbed + pushed

### What the repo is now (master, pushed — see push state below)
Only: `AGENTS.md`, `CURRENT_STATE.md`, `docs/integration-guix-zephyr.md`,
`etc/news.txt`, `.gitignore`, `.guix-channel`, `.guix-channels`,
`synaptics/packages.scm`, `synaptics/packages/{torq,zephyr,sr257,torq-sr2xx}.scm`,
`synaptics/patches/**.patch`. No apps/, no tools/, no scripts/, no
results/, no testdata/, no channels-zephyr. `.gitignore` slimmed to
`__pycache__/ *.new logs/`.

### Packaging: the profiler firmware is packaged HERE from a local origin
- `(synaptics packages torq-sr2xx)` `zephyr-npu-profiler-sr257-rdk-cm85`
  source = `(local-file
  "/home/zacchae/.synaptics/zephyr/profiler/apps/npu-profiler-0.1.tar.xz")`
  — the profiler repo's committed tarball (regenerated from its
  apps/npu_profiler/ by apps/make-tarball.sh). User's instruction:
  LOCAL PATH FOR NOW, swap to the global (public) origin when the
  profiler goes live. (The old %sources-dir copy,
  guix-sources/npu-profiler-0.1.tar.xz, is now orphaned — it is an
  older variant carrying host/ + the west-era README; compiled content
  is identical, proven by byte-identity below.)
- VERIFIED: `guix time-machine -C .guix-channels -- build
  zephyr-npu-profiler-sr257-rdk-cm85` from this repo (master 6b60951-era
  tree) → out `m9bh9wi1…-zephyr-npu-profiler-sr257-rdk-cm85-0.1`,
  **npu-profiler.bin md5 40847339dc29126c2e469a0feb61df71 =
  BYTE-IDENTICAL to the board-proven image** (829,916 B; the one
  profiled live on the SR200: face 100/100 @4356us). The store import
  of the tarball (9wsfp9d8…) md5-matches the profiler's committed
  tarball (e6abae0a…). All heavy inputs were store hits (ws bundle
  yd81zscs… = a75llvqx content, zephyr base 9qr4kcnk…, SDKs).
- The profiler repo's dev scheme (channels.scm/packages.scm/guix.scm)
  is dev-convenience only (user). I updated channels.scm + scripts/
  tm.sh + packages.scm comment there to point at THIS canonical master
  (the zephyr worktree branch is merged; no branch pin needed) and left
  those changes UNCOMMITTED for the profiler agent (breadcrumb in their
  CURRENT_STATE.md). Per user: the profiler agent owns that chain now.

### Task 10 file moves (all verified content-identical or intentionally newer)
- → profiler repo `~/.synaptics/zephyr/profiler` (UNCOMMITTED there, for
  their agent):
  - `results/` (byte-identity refs live-{face,remote}-out + console
    captures) → working tree `results/` (untracked by their gitignore);
  - `tools/spi-catch{,2}.{py,sh}` → `server/boot/`;
  - `apps/npu_profiler/host/{profiler_host.py,test_protocol_offline.py}`
    (legacy predecessors of `server/profiler-server.py`) → `server/legacy/`;
  - untracked `channels-{example,local}.scm` variants → repo root;
  - channels.scm/tm.sh/packages.scm pointer updates (see above).
- → archive `~/.synaptics/guix/guix-synaptics-archive/` (INDEX.md =
  per-file rationale + usage):
  - `tm.sh` (the .guix-channels checkout-cache-clearing wrapper; manual
    equivalent in INDEX.md), `verify-torq-build.sh` + `e2e-smoke.py`
    (torq-foss verification suite), `rebuild-scratch.sh` + `scratch/`
    (original dress-rehearsal recipe; pinned revs match the package
    origins), `build-sr257` (shell PoC guile builder),
    `scheme-paren-check.py` (superseded by `../scheme-paren-check.scm`),
    `out-job0/` (15M of tv.* board memory-dump artifacts, untracked
    here, referenced by nothing).
- → deleted outright (already in profiler or superseded):
  `apps/npu_profiler/` (profiler's copy is the maintained one; diff was
  only host/ + README), `testdata/face_input_synth.bin` (md5-identical
  to the profiler's tracked copy), `tools/*` (profiler server/boot has
  the newer version of every file — apbl-settle/boot-*/hostboot/make-
  kit/sr200-guix-dev.c etc.), `scripts/tm-zephyr.sh` (superseded by
  profiler scripts/tm.sh), `channels-zephyr` (superseded by profiler
  channels.scm; its working tree had a corrupt duplicated list appended
  — dropped).

### History de-blob (user: "no blobs in git history at all", master only)
- master's history carried 5 unique binary blobs (99MB total):
  `scripts/scratch/torq_{compiler,runtime}.whl` (87.4M + 11.6M — the
  task-7 verification-reference wheels), `testdata/face_input_synth.bin`
  (100K), `results/live-{face,remote}-out/output_{0,1}.bin` (795 B +
  3180 B; face/remote pairs are content-identical → 2 unique blobs).
- Stripped with `git filter-branch --index-filter 'git rm --cached …'` 
  over `master` (110 commits rewritten; tip TREE byte-identical —
  verified `^{tree}` equal; all 5 blob SHAs unreachable from master —
  verified via rev-list --objects). refs/original deleted.
- sl26xx + zephyr branches left UNTOUCHED per user (the sl worktree may
  have its own copies; check with that agent before ever rewriting
  sl26xx). Consequence: LOCAL .git stays ~99M (those branches still
  reference the pre-prune commits); the REMOTE master is now small.
  GitHub keeps the old objects until its own gc runs after the
  force-push (the 99MB wheel blobs disappear server-side on their own
  within days).

### Push state
- syna-synet/guix-synaptics master: FORCE-PUSHED, pruned tip
  (see commit hashes in `git log` — post-rewrite lineage ends
  "task 10: reduce the repo to a pure guix channel" + the
  CURRENT_STATE session-8 commit). Remote zephyr/sl26xx branches do
  not exist (they were local-only); only master is on the remote.
- Profiler repo: my changes UNCOMMITTED (theirs to commit; breadcrumb
  written). syna-synet/profiler remote last push was theirs (9e57d91+
  wrap-up).

### Open / for the user
- Task 10 label in AGENTS.md still says Pending (user flips labels).
- The zephyr worktree `~/.synaptics/zephyr/guix-synaptics-zephyr`
  (branch `zephyr`, fully merged into master) is now redundant —
  nothing references it once the profiler agent commits the channel
  pointer update. Deletable (`git worktree remove` + `git branch -d
  zephyr`) whenever the user wants; not done here to avoid touching
  another agent's checkout.
- Future: when the profiler goes public, swap the firmware package's
  local-file origin for the public one (one-line change in
  synaptics/packages/torq-sr2xx.scm; the comment marks the spot).
- If torq-compiler is ever re-verified: the suite is
  `../guix-synaptics-archive/{verify-torq-build.sh,e2e-smoke.py,tm.sh}`
  (INDEX.md has usage; reference outputs x9i7536q…/7b5ibpb0… are still
  in the store).

## Session 7 (2026-11-29 ~21:30-23:00) — torq-foss VERIFIED; tasks 7/8/9 done; both repos pushed

### torq-foss full build: SUCCESS + verified (Session 6 checklist complete)
- Build (drv r85c54aj…, started 15:55) LANDED ~20:47: out
  frllw00dvanab1f4ihnb9qqay3iivcww, release
  gq6kip2q1xg44ma45gwg84zpscj4hvlr. ALL phases succeeded, incl.
  `phase 'validate-runpath' succeeded after 0.5 seconds` (task 3 —
  first real run of the enabled phase).
- scripts/verify-torq-build.sh (committed this session; self-tested
  16/16 on the old-good outputs): **15 PASS / 2 FAIL** on the new
  outputs. The 2 FAILs are binary SIZE deltas only (file lists,
  symlinks, and all 260 text-file hashes identical in both layouts):
  libIREECompiler.so ×2 (+8192 B) + ~7 release tools (±32 B) — root
  cause verified by binary string grep: embedded __FILE__/DWARF paths
  say drv-0/source/… (this build) vs drv-0/src/… (the old x9i7536q
  build, pre task-4 rename). No content difference.
- E2E smoke PASS both layouts (scripts/e2e-smoke.py, committed):
  imports + compile_str → 12745 B vmfb → local-task run → correct
  2x3xf32. 50/50 + 33/33 ELFs RW (execstack clear holds), 0 cmodel
  artifacts, tools run from out/bin + release + firmware symlink.
- E2E recipe gotchas (settled this session): this fork's
  compile_str takes NO 'input' kwarg; multi-dim dense needs nested
  lists (dense<[[...],[...]]>); the harness python (fg57qxli…) has
  the profile's site-packages baked into its default path (numpy
  2.3.1) → e2e-smoke.py takes explicit extra roots (numpy y4c77aar
  cp311 1.26.4, ml_dtypes 33vbg25b) and inserts them at sys.path[0];
  bash does NOT glob in variable assignments (use explicit store
  paths); 'file' is not in the sandbox PATH (verify script pins
  store readelf).

### Task 8 (zephyr branch merge): DONE + pushed
- Merged zephyr (074dc0c batch) at 20:11 (fb5eb6e + 4dc0799
  .guix-channel fix), then again after the zephyr agent's ws-bundle
  fixes (e4ac204/3e05e24/2cb530a + 51ae71b/718e079; 3285d0e).
  .guix-channel conflict resolved for master: canonical URL
  (file:///home/zacchae/.synaptics/guix/guix-synaptics) + the
  guix-zephyr channel DEPENDENCY kept (the merged
  synaptics/packages/{zephyr,sr257,torq-sr2xx}.scm import
  (zephyr packages zephyr); the zephyr worktree keeps its own
  worktree-pointing .guix-channel on the zephyr branch).
- Non-libre audit of the incoming 79 files: SDK sources are
  Apache-2.0/BSD-3/MIT (srsdk-iot-sr22x 1957+1829+287 SPDX hits;
  zephyr_srsdk_sr2xx Apache/MIT), torq sources Apache-2.0, the
  0030/0031 RTOS patches are Synaptics staff patches to their own
  Apache-2.0 trees (packages declare asl2.0), app/tools are the
  user's own. Nothing moved to nonguix.
- Post-merge verification: tm.sh describe OK (channel set now pulls
  guix-zephyr 9a4e9bd as a dependency); build -n torq-compiler →
  SAME drv (r85c54aj) → resolves to the built outputs; build -n
  synaptics-sr2xx-ws → a75llvqx… (the zephyr agent's requirement
  met).
- PUSHED: syna-synet/guix-synaptics master 4d5c172 (first push of the
  previously-empty remote took ~1h: 97MB loose-object pack; GitHub
  warned on the 83MB wheel — see task 7 removal).

### Task 7 (keep guix-synaptics libre): DONE
- MOVED to nonguix-synaptics (= synaptics-guix; pushed 155bee6..
  43469b7): synaptics/packages/torq-proprietary.scm →
  nonguix-synaptics/packages/torq-proprietary.scm (module
  (nonguix-synaptics packages torq-proprietary); torq-proprietary
  inherits THAT channel's LFS torq-compiler — its origin fetches real
  LFS objects and already runs SIMULATOR=ON; my overlay +
  CMODEL_SRC_DIR replace the prebuilt libtorq_cm.a with the
  source-compiled one) + the aws-guard patch (→
  nonguix-synaptics/patches/).
- DELETED from guix-synaptics master (63e1621): the module + patch,
  AND scripts/scratch/torq_{compiler,runtime}.whl (99MB official
  release binaries kept only as verification references; verification
  is done — store outputs x9i7536q/7b5ibpb0 + frllw00d/gq6kip2q are
  the diff targets; files survive in git history).
- Built + tested in nonguix-synaptics: torq-hw ✓ (h0q83b5g…, clean
  tree, REV 2584, 0 AppleDouble, no .git); torq-hw-tests ✓
  (ca3pkklx…: 94 test exes in bin/ incl. conv2d/matrixmul/torq_rt_cm
  — conv2d+matrixmul exit 0, torq_rt_cm boots the cmodel harness;
  libtorq_cm.a + libdesc_gen.a built from source).  trivial-build
  gotcha settled: NO input PATH plumbing (tar+gzip must be
  setenv'd; (gnu packages compression) needed for gzip).
- torq-proprietary itself NOT yet built (inherits the nonguix LFS
  torq-compiler — the git-fetch/lfs origin has never been exercised
  in this environment; first build will also pull the LFS objects).
  That is the next heavy job when the user wants it.

### Task 9 (profiler agent merge): no-op, verified
- The profiler's only guix-synaptics edits were 632a764/f81a181 —
  ports of MY master commits (dea0690/d4dfed3/b316d71 copy-sources
  fixes) to the pre-rewrite zephyr lineage. The zephyr agent rewrote
  the branch on top of master and confirmed them byte-identical/
  redundant (profiler breadcrumb 21:52). zephyr:synaptics/packages.scm
  == master's (0-line diff) with both fixes present. Nothing to
  merge; master tested + pushed (above).

### Repo state now (master, pushed)
- New from the zephyr merge: apps/npu_profiler/ (firmware app + host
  tool), synaptics/packages/{zephyr,sr257,torq-sr2xx}.scm,
  synaptics/patches/{synaptics,zephyr-3.1-linker,zephyr-4.4-python}/
  (33 patches), channels-zephyr (their channel set; pins
  guix-synaptics branch zephyr), scripts/tm-zephyr.sh, testdata/,
  results/, tools/ (host boot/flash tooling + sr200-guix-dev.c),
  .gitignore additions.  Channel set .guix-channels unchanged (2
  channels; guix-zephyr now comes via the .guix-channel dependency).
- scheme-paren-check is now the .scm at ~/.synaptics/guix/scheme-
  paren-check.scm (user's note; the .py is the old one).
- Open for the user: task 6 label (the pruning itself shipped in
  42dbc58, session 6).  Board: the proven kit is live (profiler
  agent's, keeper pid 10892 / ttyUSB3) — do not touch.

### Push/state of the sibling repos
- syna-synet/guix-synaptics master: 4d5c172 (pushed). zephyr +
  sl26xx branches local-only (sl26xx is the SL agent's).
- syna-synet/nonguix-synaptics master: 43469b7 (pushed).
- guix-zephyr reduced master: pushed by the zephyr agent.

## Session 2026-11-29 20:40–21:30 — ✅ ALL CHECKS DONE. Firmware BUILT,
npu-profiler.bin BYTE-IDENTICAL to the board-proven image

### Results (the whole point of the fork reduction, verified end-to-end)
- **torq-compiler (r85c54aj…) LANDED ~20:47**: out frllw00d…,
  release gq6kip2q…-release. Master's scripts/verify-torq-build.sh:
  **15 PASS / 2 FAIL, both FAILs fully explained**: binary SIZES differ
  by +8192 B (libIREECompiler.so ×2 copies) because embedded __FILE__/
  assert strings now say `…/drv-0/source/…` instead of `…/drv-0/src/…`
  (the Task-4 layout rename, +2 bytes × ~4M embedded paths; .rodata
  0x3947710 → 0x39499d0). File lists identical (316/298), text hashes
  identical, execstack cleared, no cmodel, --version runs, validate-
  runpath passed, **E2E smoke passed both layouts**.
- **Firmware BUILT from this branch (HEAD 2cb530a)**:
  - ws bundle a75llvqx…: release/ = EXACT mirror of gq6kip2q… (298
    files + 5 firmware symlinks; verified by find-list diff).
  - firmware out **c4xwc3n1…** + debug **88kgfi1m…**: out/ structure
    identical to proven 539874ik…; **npu-profiler.bin md5
    40847339dc29126c2e469a0feb61df71 = BYTE-IDENTICAL to the proven
    11-26 image** (829,916 B; the one running on the board all
    afternoon: face 100/100 @4356us, serve+client byte-identical
    outputs, mbv2 100/100 @5571us). npu-profiler.elf 9,331,684 B.
    debug/ structure identical (config 59,358 B + npu-profiler.map
    2,552,171 B; map contents differ only by store-path hashes, same
    lengths).
  - ⇒ the new chain (source-built torq release + tarball zephyr base +
    reworked channels) reproduces the proven firmware bit-for-bit.
    Board re-validation of MY package is therefore proven by
    equivalence; the profiler agent's kit-new flow still covers THEIR
    image package (different tarball, no host/).

### Three real bugs found & fixed by the FIRST real bundle build
(the 17:24 lowering had never exercised the builder — all three were
latent in the moved fork-era code until this session):
1. **e4ac204** — %build-inputs label: pinned guix's add-input-label
   labels a (package output) input by PACKAGE NAME ONLY
   (guix/packages.scm:672, "XXX: ugly?") → key is "torq-compiler",
   not "torq-compiler:release" (that's drv-level/newer-guix). Builder
   died `(string-append #f "/iree")`.
2. **3e05e24** — merge-tree used `file-is-symlink?` (not in pinned
   guile 3.0.9) AND passed `stat` as the file-system-fold stat proc
   (follows links — defeats symlink recreation). Now `(eq? (stat:type
   st) 'symlink)` + default lstat, same idiom as pinned
   copy-recursively.
3. **2cb530a** — the two-subtree release merge (iree/ + torq/ only,
   a fork-era .dist-info-skip remnant) silently dropped the
   source-built release's top-level requirements.txt (297 vs 298).
   Now merges the whole rel/ tree.
   Also: **efe3fa2** — the "firmware EXECUTES the prebuilt host tools"
   comment was stale/wrong: prepare_torq_release.cmake only
   existence-checks + CHMOD (patched non-fatal) + symlink-creates
   (patched EEXIST-guarded). The source-built tools' store-path
   interps are never resolved; "re-linked 0 host tool(s)" is CORRECT
   (it re-linked the wheel's /lib64 interps in the fork era). The
   /tmp/.zl/ld.so mechanism (zephyr-build-system) needs a 'libc
   firmware input — not declared; fine while nothing executes the
   tools.

### Tarball hygiene (718e079, 51ae71b — zephyr base proven clean)
- The 14:24 baked zephyr tarball leaked nine *.orig patch backups + a
  .git worktree pointer (gitdir → host path absent in the sandbox).
  Repacked twice; final tree n2fvvpg7…: 59,524 files, FILE LIST + md5
  IDENTICAL to the fork-era package tree (3xfi887y…) modulo the
  share/doc dir name. Old tarballs: /tmp/zephyr-4.4-684c9e8.tar.xz.
  bak{,2}. (ws-tarball store-mode fix was the 16:49–50 re-make, per
  the profiler breadcrumb.)

### MERGE + PUSH status
- guix-synaptics agent MERGED this branch into master at 20:11
  (fb5eb6e, at my 074dc0c) + 4dc0799 (.guix-channel → canonical URL).
- **master is missing 718e079..2cb530a (7 commits, 20:26–21:15) —
  three of them (e4ac204, 3e05e24, 2cb530a) are REQUIRED or the ws
  bundle doesn't build from master.** The agent should sync
  074dc0c..zephyr (or re-merge) before pushing; the tarball repacks
  are outside git (shared %sources-dir) and already effective.
- syna-synet/guix-synaptics: still EMPTY at 21:15 (push = the agent).
  Per user instruction I did NOT push the zephyr branch.
- guix-zephyr reduced master: pushed previous turn (syna-synet has
  full=463a838 + master=9a4e9bd).

### Board (unchanged from the 19:30 section — do NOT touch)
- Proven kit live under the profiler agent (server :8790, keeper
  ttyUSB3); all live jobs PASS this afternoon; new-kit boot needs a
  user replug (CM52 dead). SUID wrapper = server/boot copy only.

## Session 2026-11-29 19:30–21:00 — board LIVE (profiler agent owns it);
zephyr base proven content-identical; MERGE DONE by guix-synaptics agent

### 1. The board is in use — do NOT touch it
- `~/.synaptics/zephyr/profiler/` (profiler agent, own AGENTS/CURRENT_STATE):
  user re-plugged the board 18:58; v6 boot OK; the PROVEN kit (byte-
  identical to 539874ik) is RUNNING on ttyUSB3 (CM85) with console-keeper
  (pid 10892) + profiler-server.py on 127.0.0.1:8790 (pid 11707).
- ALL 3 LIVE JOBS PASS (their doc ~19:30): face 100/100 @4356us/229.6fps;
  serve+client outputs BYTE-IDENTICAL to our results/live-{face,remote}-
  out refs (795 B/3180 B ×2); mbv2 100/100 @5571us/179.5fps.
- CM52 console is DEAD this plug; booting the NEW kit needs another user
  replug — the profiler agent owns that flow (their build6 pid 5654 →
  make-kit-guix.sh → kit-new → boot → face job). My board smoke test is
  DEFERRED to their new-kit validation (no need to duplicate).
- Root access to the board = the SUID wrapper at
  ~/.synaptics/zephyr/profiler/server/boot/sr200-guix-dev (root:root 4755,
  has `power` subcommand). The worktree's tools/sr200-guix-dev LOST its
  SUID bit in the 03:03 tree move (rwxr-xr-x) — don't rely on it.
  sudo needs a password; /dev/ttyUSB* are root:dialout 660.
- FTDI: 1-9.2 0403:6011 quad; MPSSE alive (loopback ran; pattern mismatch
  = stuck state, harmless while ftdi_sio holds the UART channels).
- Their ~19:45 breadcrumb below confirms: the -ws tarballs' first bake
  carried store modes (root 0555/0444) → 'patch-source-shebangs' mkstemp
  EACCES; the 16:49–50 re-made tarballs (0755/0644) fixed it (that was
  this branch's own 16:12-session work).

### 2. Profiler agent's orphaned zephyr commits — verified redundant
- Their line (40e8315 → 31d450b broken copy-sources → 1f20a53 their tarball
  commit → 632a764/f81a181 ports of master's fix, authored 15:36/15:58)
  DIVERGED from mine and was never on this worktree's branch (my 16:12
  rebase predates their breadcrumb and postdates their commits; branch
  tip then = b8814b1). Verified this session: f81a181:
  synaptics/packages.scm == my zephyr HEAD's (byte-identical); 1f20a53→
  aa75e31 diffs = only the known broken→fixed copy-sources/exports
  variants. Nothing lost; orphans can die (hashes in their CURRENT_STATE).
- Their NEXT ACTIONS item 6 (tell the guix-synaptics agent) is moot:
  master carries the identical fix via my rebase, and the 20:11 merge
  took my line.

### 3. ZEPHYR BASE PROVEN CONTENT-IDENTICAL (the big check this session)
- The 14:24 baked zephyr tarball had leaked patch-baking artifacts: nine
  *.orig backups + a .git worktree pointer (gitdir → ~/.synaptics/guix/
  zephyr-mirror.git/worktrees/zephyr-tree — nonexistent in the sandbox;
  git-dependent cmake scripts would misbehave; 'patch-cmake-scripts
  hard-codes BUILD_VERSION for the .git-less case the fork-era checkout
  produced).
- Repacked twice (tarballs live outside git; backups /tmp/zephyr-4.4-
  684c9e8.tar.xz.bak{,2}); commits 718e079 + 51ae71b document the
  no-backups/no-.git regeneration rule in zephyr.scm. Build relaunched
  20:31 (pid 29389; pidfile /tmp/zephyr-firmware-build.pid; watchdog
  29488 → /tmp/zephyr-firmware-BUILD-DONE). The earlier launches' queued
  drv's (with .git/.orig trees) are harmless daemon leftovers.
- Final tree n2fvvpg7…-zephyr-synaptics-4.4.0-0.684c9e8 (from drv
  9qr4kcnk…): 59,524 files, FILE LIST + md5 IDENTICAL to the fork-era
  package tree (3xfi887y…) modulo the share/doc dir name. ⇒ the firmware
  delta vs the proven image is now ONLY the ws bundle (torq release:
  wheel → source-built) + the module union.
- NOTE: 718e079/51ae71b postdate the merge (below) — master lacks the two
  comment-only commits; the tarball change itself (shared %sources-dir)
  is already effective for this branch's builds.

### 4. THE MERGE HAPPENED (user's plan, executed by the guix-synaptics agent)
- master: fb5eb6e "Merge branch 'zephyr'" (20:11, took my 074dc0c) +
  4dc0799 "merge follow-up: .guix-channel points at the canonical
  checkout" (20:18) — the .guix-channel URL flip I flagged as the one
  post-merge fix is DONE. master @ 4dc0799 = full zephyr functionality +
  torq-proprietary packages (56a172f/8319a79/c48004f) + verify scripts
  (172e128: scripts/verify-torq-build.sh + e2e-smoke.py). My dry-run
  `git merge-tree --write-tree master zephyr` had predicted CLEAN (exit 0).
- syna-synet/guix-synaptics ls-remote: STILL EMPTY at 20:50 — the push
  (their job per the user) had not happened; re-check next turn. Per user
  instruction I do NOT push the zephyr branch myself.
- guix-zephyr (my repo) reduced master WAS pushed previous turn (syna-synet
  now: full=463a838 pre-reduction + master=9a4e9bd reduced).

### 5. Builds at 21:00
- torq-compiler (shared drv r85c54aj…; consumers: my firmware, profiler
  build6, master's verify): [4532/4631] build steps at 20:45 — build end
  imminent, then install/release/validate-runpath (~15 min).
  Log /tmp/torq-guix-build.log.
- MY firmware (pid 29389): clean zephyr-synaptics drv BUILT; new ws-bundle
  + firmware drv's queued behind the torq lock.

### 6. NEXT (in order)
1. When torq lands: run master's scripts/verify-torq-build.sh NEW_OUT
   NEW_RELEASE /tmp/torq-guix-build.log (file lists vs x9i7536q/7b5ibpb0,
   text hashes, ELF sanity, --version runs, validate-runpath log check,
   e2e-smoke.py).
2. When the firmware lands: verify out/firmware/npu-profiler.{elf,bin} +
   debug/share/zephyr vs the PROVEN outputs (out 539874ik…, debug
   c6mr407b…): identical structure; zephyr.bin ≈ 829916 B ±path-length;
   byte-identity NOT expected (release/ delta: +torq_compile_python_tool
   +requirements.txt −mpact.so −_package_test.py + store RUNPATHs).
3. Record results here + in ~/.synaptics/guix/guix-zephyr/CURRENT_STATE.md
   + the root breadcrumb. Board validation of the new-kit image = the
   profiler agent's flow (needs user replug).
4. Push: the guix-synaptics agent pushes merged master to syna-synet/
   guix-synaptics (per user). I push nothing further.

## Breadcrumb 2026-11-29 ~19:45 (profiler agent, from ~/.synaptics/zephyr/profiler)
Two commits landed on THIS branch (zephyr) that port your master copy-sources
fixes, so the profiler repo's channel set (which tracks this branch) could
build:
- 632a764 = port of dea0690 + d4dfed3 (quoted render via input-tuples->gexp)
- f81a181 = port of b316d71 ((cdr pair), not cadr)
The copy-sources region is byte-identical to your master state. If you
sync master -> zephyr, these should merge/resolve trivially (or be
dropped as already-applied). Verified: with f81a181 the profiler image
build passes the torq-compiler 'prepare' phase that 31d450b broke
("Wrong type to apply: \"third_party/iree\""). Also note: the -ws source
tarballs in ~/.synaptics/zephyr/guix-sources/ had store modes (root
0555/0444) baked in -> 'patch-source-shebangs' mkstemp EACCES; the
re-made 16:49-16:50 tarballs (0755/0644) fix that.

## Session 2026-11-29 ~17:24 — verified lowering; firmware build LAUNCHED

### State
- Branch `zephyr` is current vs master (rebase done in the ~16:12 session;
  only master's docs commit fd74ee0 is missing — irrelevant).
- The ~16:12 session (pre-truncation) completed the old next-turn list:
  rebase, stale-path fixes (9be96da), channel rework — guix-synaptics
  pinned to branch `zephyr` (e888666), guix served from local bare mirror
  (827abf5), guix-zephyr dependency declared in .guix-channel (3783e30),
  non-module .scm renamed out of channel source (652050c), and the four
  network origins replaced by machine-local tarballs in
  ~/.synaptics/zephyr/guix-sources (aa75e31; tarballs created 14:24/16:49–50):
  zephyr-4.4-684c9e8.tar.xz (98M, patches BAKED), torq-compiler-ws-b090bbd,
  torq-iree-ws-585aecc, torq-flatcc-ws-9362cd0. All 7 tarballs verified
  present this session.
- copy-sources blocker: FIXED on master (Session 6 commits a8ee720, dea0690,
  d4dfed3, b316d71) and inherited by this branch via rebase. The rendered
  'prepare is a bare lambda with a quoted dotted-pair list (input-tuples-
  >gexp idiom) — proven by the live build (see below).

### Verified this session (17:20–17:26)
- `./scripts/tm-zephyr.sh build -n torq-compiler` → drv
  **r85c54ajwik2d2yjqjgc30gzx02fgsms** — byte-identical to the drv the
  master-branch build is running (launched 15:55, ~5.5h, ETA ~21:25;
  PID 2385; log /tmp/torq-guix-build.log + /var/log/guix/drvs/r8/5c54aj…;
  at 17:23 it was at build step [2245/3600], clang-13 on LLVM Vectorize/IPO —
  i.e. 'prepare PASSES). This branch's firmware build reuses that output.
- `./scripts/tm-zephyr.sh build -n zephyr-npu-profiler-sr257-rdk-cm85` →
  6 drv's, all new (never built from this branch):
  - gyllqdnp…-torq-compiler-ws-2.3.1-0.b090bbd (trivial unpack)
  - i962fh88…-torq-flatcc-ws-0.0-2.3.1.9362cd0 (trivial)
  - kxjb54ld…-torq-iree-ws-2.3.1-0.585aecc (trivial; BUILT 17:26)
  - r85c54aj…-torq-compiler-2.3.1 (IN FLIGHT)
  - 9597bjzl…-synaptics-sr2xx-ws-5411b3d4e+torq2.3.1 (out l09rac7l…) —
    drv input confirmed: (r85c54aj…-torq-compiler-2.3.1.drv ["release"]) ✓
    plus the 3 -ws drv's + synaptics-sr2xx (yd9rlx4d…, reused from store)
  - bhgwph1q…-zephyr-npu-profiler-sr257-rdk-cm85-0.1
- LAUNCHED: `nohup ./scripts/tm-zephyr.sh build
  zephyr-npu-profiler-sr257-rdk-cm85 > /tmp/zephyr-firmware-build.log 2>&1 &`
  (PID 14635 at 17:24). Builds the independent drv's now, blocks on the
  torq-compiler output lock until ~21:25, then ws bundle + firmware.

### Next actions (IN ORDER)
1. Poll /tmp/zephyr-firmware-build.log + the torq drv log (live gzip; zcat
   when the build process is gone) until ~21:30.
2. When the firmware lands, verify: out/ contains the zephyr app artifacts
   (zephyr.elf/.bin, MCUboot images per etc/ flash map); compare file list
   vs the fork-era results/ (proven live results from the wheel-based
   bundle) — expect the same app layout, new build-id/hashes (source-built
   torq release in the ws bundle instead of wheels). If a board is
   available, tools/boot-and-test.sh (worktree-relative now) is the smoke
   test.
3. Update both CURRENT_STATE.md's (this one +
   ~/.synaptics/guix/guix-zephyr/CURRENT_STATE.md) with the outcome.
4. PUSH (only after verified): `git push origin zephyr` here (origin =
   syna-synet/guix-synaptics, currently empty remote); and in
   ~/.synaptics/guix/guix-zephyr: `git push origin master` (reduced fork,
   6 upstream-worthy commits, 9a4e9bd). Master/sl26xx branches belong to
   other agents — do not push them.

### Environment facts (unchanged from the 01:45 notes below)
- ~/.synaptics/zephyr/guix-sources = %sources-dir of this branch's
  sr257.scm/torq-sr2xx.scm/zephyr.scm (588M now, incl. the 4 new tarballs).
- tm-zephyr.sh clears the checkout caches of BOTH file:// channel repos
  (worktree + guix-zephyr) each run — commit before building. It does NOT
  touch the guix mirror cache (~/.synaptics/guix/guix-mirror.git) or the
  master branch's caches (different URL) — safe to run alongside the
  master-branch torq-compiler build.
- Channel warnings 'lacks an introduction' / 'not trusted' are expected
  and fine (user's standing order: untrusted channels OK until the
  synaptics key + introductions exist).
- Host machine: 12 cores; the two builds share them (LLVM build at -j12;
  firmware-side drv's are small — zephyr SDK / srsdk are store-reused).

## Session 2026-11-29 ~01:45 (power-off) — SUPERSEDED by the section above
This worktree (branch `zephyr`)
holds everything Synaptics-specific moved out of the guix-zephyr fork
(commit b91eb7b). FULL notes: ~/.synaptics/guix/guix-zephyr/CURRENT_STATE.md
(read that first!). Below the line, the pre-move guix-synaptics-agent notes
(11-26) are preserved for the torq-compiler background.

**State at power-off (2026-11-29 ~01:45):**
- Branch has the SR257 firmware functionality (zephyr.scm, sr257.scm,
  torq-sr2xx.scm, 31 patches, apps/npu_profiler, tools/, testdata/, results/,
  channels-zephyr.scm, scripts/tm-zephyr.sh) — moved, NOT yet built from
  this branch.
- **BLOCKER (root-caused, fix pending):** `copy-sources` in
  synaptics/packages.scm builds `(gexp '(lambda _ ...))` — the extra quote
  makes the spliced 'prepare phase a DATA list at build time ("Wrong type
  to apply"); master's torq-compiler verification rebuild failed on it
  11-29 00:58 (/tmp/torq-guix-build.log; failing builder in store
  9rk8mjkc...-torq-compiler-2.3.1-builder shows `(quote (lambda _ ...))` in
  the phases). Fix: drop the quote -> `(gexp (lambda _ ...))` (matches the
  with-build-variables idiom in pinned gexp.scm). Applies on master, then
  rebase this branch.
- Branch is STALE vs master: merge-base 8acb1ad; missing 82e383f, 819eb36
  (source-tree fixes), 6916eb0 (docs), 2c168cd (paths).
- STALE PATHS after the 01:05 tree move: channels-zephyr.scm guix-zephyr
  URL -> must be file:///home/zacchae/.synaptics/guix/guix-zephyr;
  tm-zephyr.sh `GZ=$(cd ../guix-zephyr && pwd)` dies under set -e -> point
  at the canonical path; ~14 tools/*.sh refs to old
  ~/.synaptics/zephyr/guix-zephyr/{tools,out,logs} -> make worktree-
  relative (move out/kit-guix from old guix-zephyr untracked into this
  worktree's out/ first, or the board flash defaults break).
- Next-turn order: gexp proof (/tmp/gexp-test.scm via `guix repl <`), fix
  copy-sources on master + commit, rebase zephyr, fix paths, build -n,
  nohup real build (~5.5h torq-compiler), push both repos when verified.

================ PRE-MOVE NOTES (guix-synaptics agent, 11-26) ================

# (old) header was: # CURRENT_STATE — guix-synaptics: TORQ compiler/runtime from source

_Last updated: 2026-11-29 ~16:05. **Tasks 4–6 DONE and committed**
(42dbc58, plus follow-ups eb102ad/604d781/a8ee720/dea0690/b316d71 —
see Session 6). **FULL torq-compiler BUILD RUNNING** (started 15:55,
drv r85c54ajwik2d2yjqjgc30gzx02fgsms, ~5.5h; log
/var/log/guix/drvs/r8/5c54ajwik2d2yjqjgc30gzx02fgsms-torq-compiler-
2.3.1.drv.gz + /tmp/torq-guix-build.log)._  The channel-fetch problem
that had blocked `tm.sh` for a day is SOLVED (local full-history guix
mirror, see below).  The 'prepare phase had TWO more gexp-lowering
bugs beyond the session-5 double-quote one; both found via builder
inspection + one real build attempt, both fixed (Session 6 §3).

## Session 6 (2026-11-29, day 2) — tasks 4–6 shipped; channel fixed; build launched

### Pending first actions (IN ORDER)

1. **Wait for the running build** (drv r85c54aj…; poll the drv log —
   it's a live gzip, zcat gives 'unexpected end of file' until done;
   python3 gzip read or `zcat` when the build process is gone).
2. On completion, verify (session-5 checklist, unchanged):
   - build log shows `phase 'validate-runpath' succeeded` (task 3,
     first real run of the enabled phase);
   - diff out/ + release/ file lists + key file hashes vs
     x9i7536qfqipyp8ijsai3gilg06r6vjk-torq-compiler-2.3.1 / 7b5ibpb0…
     (expect content-identical: same sources, same recipe);
   - E2E smoke (python import + compile_str→vmfb→local-task run;
     recipe in the 2026-11-26 section).
3. If the build FAILS: the 'prepare phase has now been exercised for
   real (it copied all 10 trees and succeeded in the 15:55 run — first
   failure in the log was… check 'configure onward); keep the
   dress-rehearsal method (session 3) for phase debugging.
4. Update CURRENT_STATE.md with results.

### 1. Channel-fetch saga — SOLVED (this unblocked everything)

Symptoms: `tm.sh describe` died updating the guix channel:
- git.guix.gnu.org now **302-redirects** to codeberg.org/guix/guix.git;
  time-machine's git (libgit2) does NOT follow it → "Git error: SSL
  error: syscall failure" (host git CLI DOES follow — ls-remote works).
- Direct codeberg clones die mid-transfer: "early EOF / invalid index-
  pack output" (tested ×2, 16M and 25M of ~1.4G).  The network on this
  host cannot sustain the big pack.
- libgit2 file:// clones COPY the whole object store (no hardlinks)
  and are slow under load (~17MB/min); killing one mid-clone leaves a
  ZOMBIE cache (1.2–1.7G objects, zero refs) and the next run re-fetches
  into it (slow loop).  Delete zombie caches by hand; verify a cache
  with `git -C <cache> log --oneline -1` before trusting it.
- **The fix (adopted)**: local full-history mirror
  **~/.synaptics/guix/guix-6d5255de9-src** (1.1G; `git clone
  --single-branch --no-checkout ~/tmp/fritz/guix` + checkout of the pin;
  ~/tmp/fritz/guix is a full upstream-guix clone — NOTE: the ~/tmp/guix
  from AGENTS.md does not exist; fritz/guix is the real one).  The
  mirror carries master (full 178k-commit history) + the `keyring` ref
  (fetched: `git fetch origin +keyring:keyring`).  .guix-channels pins
  the REAL 6d5255de9 → introduction authenticates against keyring.
- **keyring requirement (found empirically)**: authenticate-repository
  needs `origin/keyring` in the CHECKOUT CACHE → error "cannot locate
  remote-tracking branch 'origin/keyring'" without it.  (The mirror
  must have the keyring ref; the cache picks it up on fetch.)
- **Cache pre-seeding (fast path)**: the checkout cache for the mirror
  URL is ~/.cache/guix/checkouts/yceslkicgc3effccwty5weqg74ztqssk7rqrkz
  3ryg2chpiawynq — populated via git CLI: `git clone --no-checkout
  <mirror> <that-dir>` (hardlinks, seconds) + `git -C <cache> fetch
  origin` (keyring).  time-machine then skips its slow libgit2 clone
  (ref already available) and only switch-to-ref's the working tree.
- Other agents' parallel artifacts (do not disturb, may borrow the
  pattern): ~/.synaptics/guix/guix-mirror.git (bare, same content,
  HAS keyring) with a fully populated cache zxrfuyl5… at 6d5255de9;
  codeberg cache 7x37p6… completed via `git fetch --filter=tree:0
  --filter=blob:none --depth=1000` (partial clone — the git-CLI path
  works where libgit2's clone doesn't).
- User's standing order (2026-11-29 message): until the custom channels
  have 'synaptics'-key-signed commits + real introductions, untrusted
  channels are FINE — pass --allow-untrusted-channels / --allow-
  downgrades / --disable-authentication as necessary.  (time-machine
  here only WARNS 'channel guix is not trusted' and proceeds, even
  with the real pin+keyring — the host eikcaz-fork's trust verdict
  seems independent; no action needed.)

### 2. tm-repl facts learned the hard way (this session)

- `tm.sh repl`/`describe`/`build` load the guix-synaptics channel from
  the COMMITTED HEAD (file:// checkout) — **commit before testing**.
  (-C .guix-channels itself is read from the working tree.)
- The piped REPL **breaks quasiquote**: `'(a ,b)` read from stdin yields
  the DATA `(a unquote b)` (unquote unevaluated) — never use `',` in a
  piped script; build lists with (cons …)/(list …) and plain symbols.
- `(package-arguments pkg)` is a FLAT keyword list: `(assoc-ref args
  #:phases)` returns the TAIL after the key (or #f if absent) — extract
  with `(and=> (member #:phases args) cadr)`.
- Not in the repl environment: class-of, (ice-9 bt), gexp-proc, gexp-
  references, gexp->sexp (unexported in pinned guix).  gexp->
  approximate-sexp + lower-gexp ARE usable.
- `lower-gexp` returns a %store-monad value (state monad: a procedure
  taking state) — force with `(run-with-store (open-connection) …)`;
  then `lowered-gexp-sexp`/`-inputs` accessors.
- Exported from pinned (guix gexp): gexp, sexp->gexp, gexp-input,
  input-tuples->gexp, outputs->gexp, with-build-variables, gexp->
  approximate-sexp, lower-gexp, lowered-gexp-*, gexp-modules.  NOT:
  make-gexp, %gexp-input, current-source-location, gexp-proc, gexp-
  references, gexp->sexp.

### 3. The 'prepare gexp-lowering bugs (three total; ALL fixed)

The rendered 'prepare must be: a BARE lambda (code) whose for-each arg
is a QUOTED list of dotted (PATH . STORE-PATH) pairs:

    (lambda _ (use-modules (guix build utils))
      (for-each (lambda (pair) (let* ((dst (car pair)) (src (cdr pair)))
                …cp -a + writable…)
                '("third_party/iree" . "/gnu/store/zv2i9qnh…-checkout")
                 …))
      #t)

Bug 0 (session 5, fixed pre-today): programmatic `(gexp BODY)` with a
QUOTED body → double quote → phase arrived as `(quote (lambda …))` →
"Wrong type to apply".  Fix: unquoted body.

Bug A (found by builder inspection): a list-valued gexp reference
whose elements are DOTTED pairs renders raw `#<origin …>` records into
the script: 'reference->sexp recurses element-wise into PROPER lists
(the srfi-26/ice-9 match case `(($ <gexp-input> (refs ...) output n?)`)
but a dotted pair hits `(? self-quoting? x)` — **pair? is in
self-quoting?** — and is returned un-lowered.  Fix (a8ee720): proper
2-element lists internally.

Bug B (found by the first real build, 12:55 run): the spliced list is
rendered as BARE CODE — no quote — so guile EVAL'd `(("p1" "s1")
("p2" "s2") …)` as a call form → "Wrong type to apply:
\"third_party/iree\"".  Gexp splices must be self-quoting data, EXPLICIT
CODE (lambdas), or explicitly quoted data.  Fix (dea0690): the pairs
ride an 'input-tuples->gexp inner gexp — the exported helper
'with-build-variables uses for %build-inputs — whose proc builds
`(cons 'quote (map cons labels args))` at render time.  copy-sources
now = outer macro gexp (phase lambda, `(ungexp pairs-gexp)` escape) +
inner input-tuples gexp (refs = one 'gexp-input per origin).

Follow-ups (604d781, b316d71): input-tuples->gexp wants PROPER 2-elem
(label input) tuples (its match-lambda `(label input)` rejects dotted
pairs); its rendered list is DOTTED pairs → phase uses (cdr pair),
not cadr.

SETTLED gexp-lowering rules (pinned 6d5255de9, guix/gexp.scm):
- `reference->sexp` per reference: <gexp-output> → getenv form;
  gexp-like thing → recursive gexp->sexp (merge); PROPER LIST thing →
  element-wise (self-quoting atoms pass; structs lower; nested proper
  lists recurse); STRUCT thing → lower+expand (store path); self-
  QUOTING atom (incl. dotted PAIRS!) → as-is; else error.
- The gexp MACRO quotes its whole body (substitute-references → cons
  chains, atoms re-quoted); escapes become proc formals spliced with
  their RENDERED VALUES at apply time.  So a spliced value lands in
  the tree exactly as rendered: a list value lands UNQUOTED (→ Bug B);
  a (cons 'quote X) value lands quoted (→ the fix).
- `gexp-inputs` (drv inputs) scans: gexp → recurse; proper list →
  fold/tree (finds file-like at any depth, incl. inside dotted pairs
  — which is why drv inputs were always right even when the script
  rendering was wrong); struct w/ compiler → input.

### 4. Other fixes this session

- eb102ad: torq.scm missing `#:use-module (guix build-system trivial)`
  — channel module build failed 'Unbound variable: trivial-build-system'
  (not exported by (gnu packages) in pinned guix).
- 604d781: stale #:export list (source-tree-build-system, torq-
  nanobind/robin-map/libbacktrace no longer exist) — guile 3.0.9
  SILENTLY tolerates missing exports, but importing them would fail.
- .guix-channels: guix channel → local mirror, real pin (commits
  4d2209f → e8da280 → b316d71-era file; final state = mirror URL +
  6d5255de9 + upstream introduction).

### 5. Verification status (today)

- `tm.sh describe`: ✓ (both channels; 'not trusted' warning only).
- `tm.sh build -n torq-compiler`: ✓ — drv r85c54aj…; builder
  ay2f15wl8w3j13y52zip1fcaik1425rg inspected: 0 raw origins; prepare =
  bare lambda + `(quote ((PATH . STORE) …))` with all 10 checkouts;
  src=workdir/"/source" ×2, top=workdir/"/build" ×2; validate-runpath?
  #t.
- `tm.sh build torq-iree torq-flatcc` (new trivial-build-system
  sub-packages): ✓ — a361grmw…-torq-iree-2.3.1-0.585aecc, y55ddx1r…-
  torq-flatcc-2.3.1-0.9362cd0; file lists + content verified identical
  to the checkouts (0444/0555 store perms).  Remaining 4 sub-packages
  not yet built (llvm-project, torch-mlir, stablehlo, benchmark,
  googletest) — same builder; build after the main build if curious.
- Full build: IN FLIGHT (15:55, ~5.5h ETA; 'prepare now PASSES — it
  copied all 10 trees; the earlier 15:05 attempt (drv dam39ggs,
  pre-cdr-fix) died in 'prepare at cadr, since fixed; the 12:55
  attempt died at the unquoted-list eval, since fixed).

### 6. Reference store paths (unchanged; checkouts identical)

- Old GOOD outputs (diff targets): out
  x9i7536qfqipyp8ijsai3gilg06r6vjk-torq-compiler-2.3.1; release
  7b5ibpb0smfk3nhwdza8gcmrklh1mm92-torq-compiler-2.3.1-release.
- Checkouts (inputs of the running build): torq-compiler 0y5wi8xz…;
  iree zv2i9qnh…; llvm-project rm7iak70…; torch-mlir 1fchvj2r…;
  stablehlo m4qvawcs…; flatcc yp03mnfg…; benchmark 5w2m413r…;
  googletest 7ryv4id9…; nanobind dbg1m5qq…; robin-map d5lbaidg…;
  libbacktrace qq7d1npym….

## Session 5 (2026-11-29) — POWER-OFF HANDOFF (SUPERSEDED — see Session 6)

### Pending first actions (IN ORDER) — ALL DONE (see Session 6)

1. **torq.scm 'prepare — the only remaining code change.**  It currently
   holds a stale variant (an inline lambda containing
   `#$(copy-sources %torq-sub-sources)` where copy-sources returned a
   PAIRS list).  packages.scm's copy-sources was just rewritten to return
   a **gexp** (unquoted lambda body + (ungexp pairs) escape).  Replace the
   whole prepare entry with:
       (add-after 'unpack 'prepare
         ;; <short comment: %torq-sub-sources placement, cp -a + writable>
         #$(copy-sources %torq-sub-sources))
2. Syntax-check (parens, gexp-aware) + commit (message: tasks 4–6).
3. `./scripts/tm.sh describe` (should pass; profile builds fine from the
   new path — proven by this session's repl runs).
4. `./scripts/tm.sh build -n torq-compiler`, then INSPECT the new builder
   script (find it via the drv; ~64k chars):
   - prepare must be a BARE `(lambda _ ...)` (code) whose for-each arg is
     `(("third_party/iree" "/gnu/store/zv2i9qnh…-checkout") … "../nanobind" …
     "/gnu/store/dbg1m5qq…-checkout") …)` pairs — NOT `(quote (lambda …))`;
   - `src` refs = workdir"/source"; `top` = workdir"/build";
   - `validate-runpath? #t`; 10 checkout inputs (see Reference paths).
5. `./scripts/tm.sh build torq-iree torq-flatcc` — prove the NEW
   trivial-build-system sub-packages actually build (not yet tested!).
   Check the drv identity (fork-era stale same-name outputs exist — see
   gotcha below).
6. `nohup ./scripts/tm.sh build torq-compiler > /tmp/torq-guix-build.log
   2>&1 &`  (~5.5 h).
7. On completion: the build log must show `phase 'validate-runpath'
   succeeded` (task 3, first real run of the enabled phase); diff out/ +
   release/ file lists + key file hashes vs x9i7536q…/7b5ibpb0… (expect
   content-identical: same sources/recipe); E2E smoke (python import +
   compile_str→vmfb→local-task run, recipe in the 2026-11-26 section).
8. Update CURRENT_STATE.md; the user manages the AGENTS.md Done labels.

### Working-tree changes this session (UNCOMMITTED except AGENTS.md)

- **synaptics/packages.scm**: `copy-sources` is now a FUNCTION returning
  a gexp: unquoted lambda body, single `(ungexp pairs)` escape; pairs =
  (PATH . ORIGIN) from (PATH . PACKAGE-or-origin) via 'package-source.
- **synaptics/packages/torq.scm**:
  - Task 5: custom source-tree build system DELETED; 7 sub-packages now
    use `trivial-build-system` + shared `source-tree-arguments` (builder
    = `copy-recursively (assoc-ref %build-inputs "source") (assoc-ref
    %outputs "out")`).  Not cmake — the packages build nothing; they
    publish the checkout as out/.
  - Task 6: torq-nanobind / torq-robin-map / torq-libbacktrace packages
    DROPPED (they are IREE FetchContent pins, not git submodules —
    scripts/checkout_submodules.sh does not pull them); restored as bare
    origins `nanobind-src` / `robin-map-src` / `libbacktrace-src`
    (identical origins: file-names "nanobind-2.9.0-cc860b2b-checkout",
    "robin-map-2.3.1-0.4ec1bf1-checkout",
    "libbacktrace-2.3.1-0.b9e4006-checkout" → store checkouts reused).
    Packaged set = exactly the script's submodules minus what the build
    doesn't use (tracy, iree-turbine, tests/torq-model-configs).
  - Task 4: custom 'unpack REMOVED — standard gnu 'unpack used (tree
    fully writable: copy-recursively creates fresh 0755 dirs
    (keep-permissions? #f) + built-in files-writable loop; the read-only
    problem was self-inflicted by the old unpack's `cp -a`).  cmake's
    out-of-source configure makes `../build` SIBLING of source, so
    'build/'install now use workdir"/source" (was "/src") + workdir
    "/build" (unchanged) — both sed-edits applied (the two
    `(src (string-append workdir "/source"))` lines).
  - %torq-sub-sources: 7 (path . package) + 3 (path . origin) pairs
    (paths: "third_party/iree"…, "../nanobind",
    "../nanobind/ext/robin_map", "../libbacktrace").
- **AGENTS.md**: user's own edits (1–3 Done; 4, 5 revised; 6 added) —
  don't revert.

### Last failed build — root cause (SETTLED, verified empirically)

`i1c09rdj…-torq-compiler-2.3.1` (previous design) died in 'prepare with
"Wrong type to apply": the phase lambda arrived in the builder as
`(quote (lambda _ …))` → evaluates to a LIST, not a procedure.  Cause:
the programmatic gexp body was QUOTED — `(gexp '(lambda …))` — and the
gexp macro adds its OWN quote (it does `#'exp` on the body) → double
quote.  Settled gexp facts (pinned guix 6d5255de9 / guile 3.0.9):

- `#~` body is DATA (the macro quotes it); `#$e` holes evaluate at LOWER
  time (host); their VALUES are inlined into the final tree; file-like
  values (origins/packages/store paths) lower to store paths.
- Literal lambdas in the body survive as list data → written into the
  builder script as CODE → evaluated in the builder → procedures.  That
  is how every guix phase works; a phase VALUE returned by a helper is
  the anti-pattern (writes as #<procedure> or, if quoted-tree, as
  (quote …)).
- Programmatic `(gexp BODY)`: BODY must be UNQUOTED; a runtime escape is
  a literal `(ungexp expr)` node — expr evaluated in the runtime frame
  where the gexp is constructed (let-bound locals work; see
  with-build-variables).
- A gexp VALUE as a `#$` input of an outer gexp merges (inner
  gexp->sexp); `,#(...)` is NOT a splice (`#(` is a guile-3.0 opaque
  object that quoted through unexpanded).
- Proof: /tmp/gexpchain.scm — outer approx rendered
  `(list (car (lambda _ (for-each … ((a . 1) (b . 2))) #t)))` — bare
  lambda + embedded values.

### gexp/lowering gotchas (settled earlier this session, still true)

- guile 3.0.9 `lambda*` `#:rest` ALSO captures the NAMED keywords — that
  is how cmake's bag arguments carry #:source to bag-build.
- bag-build must return a DERIVATION (gexp->derivation), not a gexp
  ("Wrong type to apply: #<gexp …>").
- Pinned guix: `package-source` (NOT package-origin); the build-system
  record has only name/description/lower fields (no actions/build).
- Modern host guix (eikcaz fork 22d65f6) reads -C files via
  `(load* FILE %safe-channel-bindings #:isolated? #t)` — no
  define-module in scope there → the channel set file must be a plain
  list AND non-.scm (the module union compiles every .scm in the channel
  source) → `.guix-channels` (shepherd's convention).
- search-patch: %patch-path = <fileset-root>/synaptics/patches (flatten).
- gexp-inputs' fold/tree recurses into pair lists: (path . origin) pairs
  in a rendered list lower the origins correctly (verified in builder).

### Verification status

- tm repl / profile builds from the NEW path: ✓ (many this session).
- `tm.sh describe`: ✓ pre-move; re-run after the final edit (step 3).
- `tm.sh build -n torq-compiler`: ✓ (previous design) — re-verify (step 4).
- Sub-packages built ✓ ONLY under the OLD custom build system
  (torq-nanobind ls0lsyr3…, torq-robin-map 218b39lc…, torq-libbacktrace
  c2a97bz2…, torq-flatcc jqzflafig…).  NOT yet built under
  trivial-build-system.
- Full torq-compiler: FAILED in 'prepare (root cause above); rebuild
  pending (step 6).
- Task 3 evidence: 50/50 ELFs of x9i7536q… pass
  validate-needed-in-runpath, 0 bogus RUNPATH entries ($ORIGIN-expanded
  paths are store paths once the output is in the store).

### Reference store paths

- Old GOOD outputs (diff targets): out
  x9i7536qfqipyp8ijsai3gilg06r6vjk-torq-compiler-2.3.1; release
  7b5ibpb0smfk3nhwdza8gcmrklh1mm92-torq-compiler-2.3.1-release.
- Checkouts (reused by the new design — identical file-names):
  torq-compiler 0y5wi8xz…; iree zv2i9qnh…; llvm-project rm7iak70…;
  torch-mlir 1fchvj2r…; stablehlo m4qvawcs…; flatcc yp03mnfg…;
  benchmark 5w2m413r…; googletest 7ryv4id9…; nanobind dbg1m5qq…;
  robin-map d5lbaidg…; libbacktrace qq7d1npym….
- Fork-era STALE same-name outputs (cause of one "silent success": a
  sub-package build resolved to an old drv): 9h8g8v…-torq-nanobind-2.9.0,
  p7b9h1l0…-torq-robin-map-2.3.1-0.4ec1bf1 (share/-layout,
  copy-build-system, Nov-25 experiment).  Verify drv→output identity,
  not just exit status.

### Housekeeping

- ~/.synaptics/zephyr/guix-synaptics: only my .stub file (un-sticks the
  bash tool's pinned cwd) — delete when the harness restarts.
- /tmp/old-layout: orphaned worktree at b11c5b8 — `git worktree prune`
  in the new repo, then rm -rf.
- ~/.cache/guix/checkouts: uieowdxrm… (old-path origin, HEAD 82e383f) and
  sb4iybyq… (file:///tmp/old-layout) are stale — harmless; tm.sh clears
  only the new-origin cache.
- Scratch (disposable): /tmp/chtest*, /tmp/repro*.scm, /tmp/gexpchain.scm,
  /tmp/render-test.scm, /tmp/quote-test.scm, /tmp/torq-section2.scm,
  /tmp/torq-newsection.scm.
- tm-repl idiom: `echo '(use-modules …) <exprs> (exit)' |
  ./scripts/tm.sh repl` — gotchas: `false-if-exception (lambda …)`
  RETURNS the lambda (classic mistake, made twice); %standard-phases
  needs (guix build gnu-build-system); forcing lower-gexp results in the
  REPL is fiddly — prefer gexp->approximate-sexp.

### Task 4/5/6 answers (for the record)

- T4: no custom unpack needed; no extra chmod phase either — the standard
  unpack's tree is already fully writable.  Only the cp -a'd store trees
  (sub-repos + FetchContent pins) need the per-copy writable pass, and
  that lives in 'copy-sources (synaptics/packages.scm) as requested.
- T5: no new build system — trivial-build-system + a 5-line copy builder.
  (They aren't cmake packages: nothing to build, just a checkout as out.)
- T6: packaged set = {iree, llvm-project, torch-mlir, stablehlo, flatcc,
  benchmark, googletest} = script's submodules ∩ build's needs; tracy
  fetched-but-unused → excluded; nanobind/robin-map/libbacktrace → bare
  origins (FetchContent, not submodules).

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

I am the **guix-synaptics agent** (working dir `~/.synaptics/guix/guix-synaptics`,
a git repo = a new Guix channel). Per the task file
(`~/.synaptics/guix/guix-synaptics/AGENTS.md`, newest AGENTS.md):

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

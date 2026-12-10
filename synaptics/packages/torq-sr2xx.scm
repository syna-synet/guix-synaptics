;;; Guix Synaptics --- Synaptics TORQ (NPU) workspace + firmware
;;;
;;; Source-distribution packages for the Synaptics TORQ AI stack
;;; (torq-compiler, the custom IREE fork, flatcc) in the
;;; zephyr-workspace layout the Synaptics CMake expects, a
;;; workspace-bundle package that assembles them with the
;;; source-built TORQ host tools (the 'release' output of the
;;; torq-compiler package of (synaptics packages torq)), and the NPU
;;; Profiler firmware package.
;;;
;;; The IREE runtime and torq::engine are cross-compiled *inside* the
;;; Zephyr application build (the app's CMakeLists does
;;; add_subdirectory(torq-compiler)); the ws packages only provide
;;; the source trees.  The host tools (iree-compile, iree-flatcc-cli,
;;; ...) come prebuilt from the source-built torq-compiler release;
;;; the firmware build executes at least iree-flatcc-cli for the
;;; flatcc schema codegen.
;;;
;;; This file is NOT part of GNU Guix.
;;;
;;; GNU Guix is free software; you can redistribute it and/or modify it
;;; under the terms of the GNU General Public License as published by
;;; the Free Software Foundation; either version 3 of the License, or
;;; (at your option) any later version.
;;;
;;; GNU Guix is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
;;; General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with GNU Guix.  If not, see <http://www.gnu.org/licenses/>.

(define-module (synaptics packages torq-sr2xx)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix download)
  #:use-module (guix git-download)
  #:use-module (guix build-system copy)
  #:use-module (guix build-system trivial)
  #:use-module (srfi srfi-13)
  #:use-module (gnu packages)
  #:use-module (gnu packages base)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages python-build)
  #:use-module (gnu packages bootloaders)
  #:use-module (synaptics packages)
  #:use-module ((synaptics packages torq) #:prefix synaptics-torq:)
  #:use-module (synaptics packages zephyr)
  #:use-module (synaptics packages sr257)
  #:use-module (zephyr packages zephyr)
  #:use-module (zephyr build-system zephyr)
  #:use-module (zephyr build-system zephyr-module)
  #:export (torq-compiler-ws
            torq-iree-ws
            torq-flatcc-ws
            synaptics-sr2xx-ws
            zephyr-npu-profiler-sr257-rdk-cm85))

(define %sources-dir
  "/home/zacchae/.synaptics/zephyr/guix-sources")

;; --- TORQ sources (public repos, pinned like the west manifest) -------

(define-public torq-compiler-ws
  (let ((commit "b090bbd207da9182fc7a3edf751e08bd909c02f6"))
    (package
      (name "torq-compiler-ws")
      (version (git-version "2.3.1" "0" commit))
      (home-page "https://github.com/synaptics-torq/torq-compiler")
      ;; Local tarball of the pin WITH synaptics/0030-torq-runtime-
      ;; rtos.patch applied (made from store checkout
      ;; hz0gczz6...-torq-compiler-2.3.1-0.b090bbd-checkout).  The
      ;; old git-fetch origin declared the PRE-patch nar as its sha256,
      ;; which the single-stage fetch+patch+verify checkout would
      ;; reject; a file:// git mirror is unreachable from the sandboxed
      ;; fetch, and full github clones are impractically slow on this
      ;; host (~100 KB/s).  sha256 of the staged tarball (recorded
      ;; 2026-12-09; content-addressed local-file interning):
      ;; b6d35b3e61283467a5e5034dc1152e83c1d1702ecb2deb2fca17975d12f97561
      (source (local-file
               (string-append %sources-dir "/torq-compiler-ws-b090bbd.tar.xz")))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/torq/torq-compiler"))
      (synopsis "Synaptics TORQ AI compiler/runtime sources")
      (description "Synaptics TORQ (Tensor Optimizer & Runtime for
Queensgate) compiler and IREE-based runtime sources for the SR2xx
SyNPU, including the firmware engine (runtime/fw/torq_engine) built by
Zephyr applications.")
      (license license:asl2.0))))

(define-public torq-iree-ws
  (let ((commit "585aeccf0b7873983b38e5db8b28825c88699e65"))
    (package
      (name "torq-iree-ws")
      (version (git-version "2.3.1" "0" commit))
      (home-page "https://github.com/synaptics-torq/iree")
      ;; Local tarball of the pin WITH synaptics/0031-torq-iree-rtos-
      ;; porting.patch applied (made from store checkout
      ;; 4ws4zy99...-torq-iree-2.3.1-0.585aecc-checkout; the git-fetch
      ;; origin declared the unpatched tree's nar — same pre-patch sha
      ;; bug as torq-compiler-ws above).  sha256 of the staged tarball
      ;; (recorded 2026-12-09; content-addressed local-file interning):
      ;; f5f535f1ebfdf1683f5d892475b0e5cfd915accd26ce71383c2d96b63d5d0003
      (source (local-file
               (string-append %sources-dir "/torq-iree-ws-585aecc.tar.xz")))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/torq/torq-iree"))
      (synopsis "Synaptics IREE fork for the TORQ runtime")
      (description "Synaptics' fork of the IREE (Intermediate
Representation Execution Environment) compiler/runtime, modified for
the SR2xx SyNPU RTOS build.")
      (license license:asl2.0))))

(define-public torq-flatcc-ws
  (let ((commit "9362cd00f0007d8cbee7bff86e90fb4b6b227ff3"))
    (package
      (name "torq-flatcc-ws")
      (version (git-version "0.0" "2.3.1" commit))
      (home-page "https://github.com/dvidelabs/flatcc")
      ;; Local tarball of the pin (unpatched; made from store checkout
      ;; yp03mnfg...-torq-flatcc-2.3.1-0.9362cd0-checkout) — see the
      ;; torq-compiler-ws source comment for why local tarballs.  sha256
      ;; of the staged tarball (recorded 2026-12-09; content-addressed
      ;; local-file interning):
      ;; e398155b431de36335a961cc1303b8821310b3826a6df015559fed21e7dc8196
      (source (local-file
               (string-append %sources-dir "/torq-flatcc-ws-9362cd0.tar.xz")))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/torq/torq-flatcc"))
      (synopsis "flatcc (FlatBuffers C compiler) for the TORQ runtime")
      (description "The flatcc library used by the IREE runtime to
parse FlatBuffer module files on device.")
      (license license:asl2.0))))

;; --- Workspace bundle ---------------------------------------------------
;;
;; Assemble the west-workspace layout the Synaptics CMake expects,
;; under a single store path:
;;
;;   zephyr-workspace/synaptics                    (module; board/dts/soc)
;;   zephyr-workspace/synaptics/modules/ai/torq-compiler
;;   zephyr-workspace/synaptics/modules/ai/torq-compiler/third_party/iree
;;   zephyr-workspace/synaptics/modules/ai/torq-compiler/third_party/iree/third_party/flatcc
;;   zephyr-workspace/synaptics/modules/ai/torq-compiler/releases/release
;;
;; The synaptics module's CMake (samples/drivers/npu/cmake/*.cmake)
;; derives these paths relative to its own location, and checks for
;; `.git' markers in the three nested checkouts (created here as empty
;; files).  The CREATE_LINK step of prepare_torq_release.cmake is
;; guarded so the (read-only) store tree is not modified during the
;; firmware build; the links themselves are created here.

(define-public synaptics-sr2xx-ws
  (package
    (name "synaptics-sr2xx-ws")
    (version "5411b3d4e+torq2.3.1")
    (home-page "https://www.synaptics.com")
    (source #f)
    (inputs (list synaptics-sr2xx
                  torq-compiler-ws torq-iree-ws torq-flatcc-ws
                  ;; The source-built host tools: the 'release' output
                  ;; of the torq-compiler package of
                  ;; (synaptics packages torq) (wheel-contents layout,
                  ;; incl. the five firmware symlinks).
                  (list synaptics-torq:torq-compiler "release")))
    (native-inputs (list coreutils))
    (build-system trivial-build-system)
(arguments
 `(#:modules ((guix build utils) (ice-9 ftw) (rnrs bytevectors) (rnrs unicode) (rnrs io ports) (srfi srfi-13) (srfi srfi-26))
   #:builder
   (begin
     (use-modules (guix build utils) (ice-9 ftw) (rnrs bytevectors) (rnrs unicode) (rnrs io ports) (srfi srfi-13) (srfi srfi-26))
     (define (merge-tree src dst)
       "Merge the contents of directory SRC into DST, creating DST if
needed; files are copied as-is, symlinks recreated as symlinks (the
release tree carries the five firmware tool symlinks, and their
$ORIGIN resolution depends on the realpath: a symlinked main
executable resolves $ORIGIN in the target's directory).  The fold
uses lstat (file-system-fold's default — do NOT pass 'stat, which
follows links) and classifies via (stat:type st) — pinned guile has
no file-is-symlink?."
       (define base (string-length src))
       (file-system-fold
        (const #t)
        (lambda (name st _)
          (if (eq? (stat:type st) 'symlink)
              (symlink (readlink name)
                       (string-append dst (string-drop name base)))
              (copy-file name (string-append dst (string-drop name base))))
          #f)
        (lambda (name st result)
          (mkdir-p (string-append dst (string-drop name base)))
          result)
        (const #f)
        (const #f)
        (const #f)
        #f
        src))
     (define (bytes->bv str)
       (u8-list->bytevector (map char->integer (string->list str))))
     (define (find-bv hay needle)
       (let* ((hl (bytevector-length hay))
              (nl (bytevector-length needle)))
         (let loop ((i 0))
           (if (> i (- hl nl))
               -1
               (let loop2 ((j 0))
                 (cond ((= j nl) i)
                       ((not (= (bytevector-u8-ref hay (+ i j))
                                (bytevector-u8-ref needle j)))
                        (loop (+ i 1)))
                       (else (loop2 (+ j 1)))))))))
     (define (bv-splice bv at new old-len)
       "Return BV with NEW spliced in at position AT, replacing
OLD-LEN bytes of the original."
       (let* ((bl (bytevector-length bv))
              (nl (bytevector-length new))
              (out (make-bytevector (+ at nl (- bl at old-len)))))
         (let loop1 ((i 0))
           (if (< i at)
               (begin
                 (bytevector-u8-set! out i (bytevector-u8-ref bv i))
                 (loop1 (+ i 1)))))
         (let loop2 ((i 0))
           (if (< i nl)
               (begin
                 (bytevector-u8-set! out (+ at i) (bytevector-u8-ref new i))
                 (loop2 (+ i 1)))))
         (let loop3 ((i (+ at old-len)) (o (+ at nl)))
           (if (< i bl)
               (begin
                 (bytevector-u8-set! out o (bytevector-u8-ref bv i))
                 (loop3 (+ i 1) (+ o 1)))))
         out))
     (define (replace-literal! file old new)
       "Replace the first literal byte occurrence of OLD in FILE with NEW."
       (let* ((in (open-input-file file))
              (code (let ((bv (get-bytevector-all in)))
                      (close-input-port in)
                      bv))
              (old-bv (bytes->bv old))
              (i (find-bv code old-bv)))
         (if (negative? i)
             (throw 'literal-not-found (list file old))
             (let ((new-code (bv-splice code i (bytes->bv new)
                                        (bytevector-length old-bv))))
               (let ((op (open-output-file file)))
                 (put-bytevector op new-code)
                 (close-output-port op))
               #t))))
     ;; --- PT_INTERP re-linking of prebuilt host tools -------------
     ;; (same approach as the zephyr-sdk-arm-zephyr-eabi builder): WHEEL
     ;; binaries reference /lib64/ld-linux-x86-64.so.2, which does not
     ;; exist on Guix systems; patch to the short static path
     ;; /tmp/.zl/ld.so, which the firmware build's configure symlinks to
     ;; its glibc loader (needs a 'libc input on the firmware package).
     ;; The SOURCE-BUILT release tools instead carry store-path
     ;; interps/RUNPATHs — never resolved in the firmware sandbox, which
     ;; is fine because the firmware build EXECUTES NOTHING from
     ;; release/: prepare_torq_release.cmake only existence-checks, CHMODs
     ;; (made non-fatal below) and symlinks the five firmware tools.  So
     ;; the re-link count is 0 for the source-built release (it matched
     ;; the wheel tools' count in the fork era).  Kept for the wheel case.
     (define (bv-u16le bv off)
       (+ (bytevector-u8-ref bv off)
          (* 256 (bytevector-u8-ref bv (+ off 1)))))
     (define (bv-u64le bv off)
       (let loop ((i 0) (acc 0))
         (if (= i 8)
             acc
             (loop (+ i 1)
                   (+ acc (* (bytevector-u8-ref bv (+ off i))
                             (expt 256 i)))))))
     (define (read-binary file)
       (let ((port (with-fluids ((%default-port-encoding #f))
                     (open-file file "rb"))))
         (dynamic-wind (lambda () #t)
                       (lambda () (get-bytevector-all port))
                       (lambda () (close-port port)))))
     (define (write-binary file bv)
       (let ((port (with-fluids ((%default-port-encoding #f))
                     (open-file file "wb"))))
         (dynamic-wind (lambda () #t)
                       (lambda () (put-bytevector port bv))
                       (lambda () (close-port port)))))
     (define target-loader (string->utf8 "/tmp/.zl/ld.so"))
     (define (elf-file? file)
       "#t if FILE starts with the ELF magic (0x7F 45 4C 46)."
       (let ((port (open-input-file file)))
         (dynamic-wind (lambda () #t)
           (lambda ()
             (let ((hv (get-bytevector-n port 4)))
               (and (bytevector? hv) (= 4 (bytevector-length hv))
                    (= (bytevector-u8-ref hv 0) 127)
                    (= (bytevector-u8-ref hv 1) 69)
                    (= (bytevector-u8-ref hv 2) 76)
                    (= (bytevector-u8-ref hv 3) 70))))
           (lambda () (close-port port)))))
     (define (patch-elf-interp file)
       (let* ((full (read-binary file))
              (len (bytevector-length full)))
         (and (>= len 64)
              (= (bytevector-u8-ref full 0) 127)
              (= (bytevector-u8-ref full 1) 69)
              (= (bytevector-u8-ref full 2) 76)
              (= (bytevector-u8-ref full 3) 70)
              (= (bytevector-u8-ref full 4) 2)
              (let* ((phoff (bv-u64le full 32))
                     (phent (bv-u16le full 54))
                     (phnum (bv-u16le full 56))
                     (interp
                      (let loop ((i 0) (r #f))
                        (if (or r (= i phnum))
                            r
                            (let ((off (+ phoff (* i phent))))
                              (if (= (bv-u16le full off) 3)   ; PT_INTERP
                                  (loop (+ i 1) off)
                                  (loop (+ i 1) r)))))))
                (and interp
                     (let* ((i-off (bv-u64le full (+ interp 8)))
                            (i-len (bv-u64le full (+ interp 32))))
                       (and (<= (+ i-off 27) len)
                            (= (bytevector-u8-ref full i-off) 47)
                            (= (bytevector-u8-ref full (+ i-off 1)) 108)
                            (= (bytevector-u8-ref full (+ i-off 2)) 105)
                            (= (bytevector-u8-ref full (+ i-off 3)) 98)
                            (let ((tl (bytevector-length target-loader)))
                              (and (>= i-len (+ tl 1))
                                   (do ((i 0 (+ i 1))) ((= i (+ tl 1)))
                                     (bytevector-u8-set! full (+ i-off i)
                                         (if (< i tl)
                                             (bytevector-u8-ref target-loader i)
                                             0)))
                                   (write-binary file full)
                                   (format #t ";; re-linked ~a -> /tmp/.zl/ld.so~%"
                                           (basename file))
                                   #t)))))))))
     (let* ((out (assoc-ref %outputs "out"))
            (syn (assoc-ref %build-inputs "synaptics-sr2xx"))
            (tc  (assoc-ref %build-inputs "torq-compiler-ws"))
            (iree (assoc-ref %build-inputs "torq-iree-ws"))
            (flatcc (assoc-ref %build-inputs "torq-flatcc-ws"))
            ;; 3-tuple input: in the pinned guix, add-input-label labels a
            ;; (package output) input by PACKAGE NAME ONLY (packages.scm:
            ;; "XXX: ugly?") — the %build-inputs key is "torq-compiler",
            ;; NOT "torq-compiler:release" (that's the newer-guix /
            ;; drv-level convention).  Caveat: adding a second torq-
            ;; compiler output (e.g. "out") would collide on this label.
            (rel (assoc-ref %build-inputs "torq-compiler"))
            (cu  (string-append (assoc-ref %build-inputs "coreutils")
                                "/bin/chmod"))
            (ws  (string-append out "/zephyr-workspace"))
            (syna (string-append ws "/synaptics"))
            (torq (string-append syna "/modules/ai/torq-compiler"))
            (release (string-append (getcwd) "/release")))
       (copy-recursively (string-append syn "/zephyr-workspace/synaptics") syna)
       (mkdir-p (string-append syna "/modules/ai"))
       (copy-recursively (string-append tc "/zephyr-workspace/torq/torq-compiler")
                         torq)
       (copy-recursively (string-append iree "/zephyr-workspace/torq/torq-iree")
                         (string-append torq "/third_party/iree"))
       (copy-recursively (string-append flatcc "/zephyr-workspace/torq/torq-flatcc")
                         (string-append torq "/third_party/iree/third_party/flatcc"))
       (for-each
        (lambda (d)
          (call-with-output-file (string-append d "/.git")
            (lambda (_port) #t)))
        (list torq
              (string-append torq "/third_party/iree")
              (string-append torq "/third_party/iree/third_party/flatcc")))
       (mkdir-p release)
       ;; Mirror the WHOLE release tree (top level: iree/, torq/,
       ;; requirements.txt).  The fork-era wheel extract merged only
       ;; iree/ + torq/ to skip its .dist-info metadata; the source-
       ;; built release has a clean top level, so take all of it.
       (merge-tree rel release)
       (copy-recursively release (string-append torq "/releases/release"))
       (delete-file-recursively release)
       ;; The release tree usually already carries these symlinks;
       ;; guard so a symlink-less input still yields the full set.
       (for-each
        (lambda (tool)
          (let ((link (string-append torq
                                     "/releases/release/iree/_runtime_libs/"
                                     tool)))
            (when (not (file-exists? link))
              (symlink (string-append "../compiler/_mlir_libs/" tool)
                       link))))
        '("iree-compile" "iree-opt" "iree-link" "iree-lld" "torq-compile"))
       ;; Give every 0700-mode ELF in release/ a stable 0755 (the
       ;; firmware build's uid may differ from this build's, so do not
       ;; rely on its chmod), and re-link PT_INTERP to /tmp/.zl/ld.so
       ;; where it is still the wheel's /lib64 loader (0 for the source-
       ;; built release — see the note above the patcher).
       (let ((patched 0))
         (file-system-fold
          (const #t)
          (lambda (path st _)
            (and st
                 (= 1 (quotient (stat:mode st) #o100000))
                 (elf-file? path)
                 (catch #t
                   (lambda ()
                     (invoke cu "u+w" path)
                     (let ((r (patch-elf-interp path)))
                       (invoke cu "755" path)
                       (if r (set! patched (+ patched 1)) #f)
                       #f))
                   (lambda _ #f))
                 #f))
          (const #f) (const #f) (const #f)
          (lambda (path st errno _)
            (format #t "tool-patch fold-error ~a: ~a~%" path errno)
            #f)
          #f
          (string-append torq "/releases/release")
          stat)
         (format #t ";; re-linked ~a host tool(s) -> /tmp/.zl/ld.so~%" patched))
       (invoke cu "u+w"
               (string-append syna
                              "/samples/drivers/npu/cmake/prepare_torq_release.cmake"))
       (replace-literal!
        (string-append syna
                       "/samples/drivers/npu/cmake/prepare_torq_release.cmake")
        "    file(CREATE_LINK \"${_COMPILER_BIN_DIR}/${_tool}\" \"${_RUNTIME_BIN_DIR}/${_tool}\" SYMBOLIC)"
        "    if(NOT EXISTS \"${_RUNTIME_BIN_DIR}/${_tool}\")\n    file(CREATE_LINK \"${_COMPILER_BIN_DIR}/${_tool}\" \"${_RUNTIME_BIN_DIR}/${_tool}\" SYMBOLIC)\n    endif()")
       ;; The firmware build runs this cmake in place on the (read-only)
       ;; store bundle.  Redirect the concurrency lock to the build tree,
       ;; and make the host-tool chmod non-fatal (the tools are only
       ;; existence-checked, never executed, by the firmware build).
       (replace-literal!
        (string-append syna
                       "/samples/drivers/npu/cmake/prepare_torq_release.cmake")
        "file(LOCK \"${TORQ_RUNTIME_CACHE_DIR}/.prepare.lock\" GUARD PROCESS TIMEOUT 120)"
        "file(LOCK \"${CMAKE_CURRENT_BINARY_DIR}/torq_prepare.lock\" GUARD PROCESS TIMEOUT 120)")
       (replace-literal!
        (string-append syna
                       "/samples/drivers/npu/cmake/prepare_torq_release.cmake")
        "        file(CHMOD \"${_tool}\" PERMISSIONS\n            OWNER_READ OWNER_WRITE OWNER_EXECUTE GROUP_READ GROUP_EXECUTE WORLD_READ WORLD_EXECUTE)"
        "        execute_process(COMMAND chmod 0755 \"${_tool}\" ERROR_QUIET RESULT_VARIABLE _torq_chmod_rc)")
       ;; The HAL glue (syna_sdk_add_module in sdk_build.cmake) builds a
       ;; driver from source when no prebuilt lib/<name>.a exists and
       ;; copies the result back INTO the source tree (a cache for the
       ;; next configure in a west checkout).  In the store that write
       ;; fails; redirect the copy to the build tree -- the target's
       ;; own output is what gets linked, the copy is only a cache.
       (invoke cu "u+w"
               (string-append syna
                              "/modules/hal/synaptics/astra_sr/sr22x/cmake/sdk_build.cmake"))
       (replace-literal!
        (string-append syna
                       "/modules/hal/synaptics/astra_sr/sr22x/cmake/sdk_build.cmake")
        "        COMMAND ${CMAKE_COMMAND} -E make_directory \"${source_dir}/lib\"\n        COMMAND ${CMAKE_COMMAND} -E copy\n          \"$<TARGET_FILE:${binary_name}>\"\n          \"${source_dir}/lib/lib${binary_name}.a\""
        "        COMMAND ${CMAKE_COMMAND} -E copy\n          \"$<TARGET_FILE:${binary_name}>\"\n          \"${CMAKE_CURRENT_BINARY_DIR}/lib${binary_name}.a\"")
       (invoke cu "u+w" (string-append torq "/releases"))
       #t))))
    (synopsis "Synaptics SR2xx Zephyr SDK workspace bundle (with TORQ)")
    (description "The Synaptics Zephyr SDK (boards, SoC, DTS) with the
TORQ AI stack (torq-compiler, IREE fork, flatcc sources; source-built
host tools) nested in the west-workspace layout that the SDK's CMake
expects.")
    (license license:asl2.0)))

;; --- NPU Profiler firmware ---------------------------------------------

(define-public zephyr-npu-profiler-sr257-rdk-cm85
  (package
    (name "zephyr-npu-profiler-sr257-rdk-cm85")
    (version "0.1")
    (home-page "https://github.com/syna-synet/profiler")
    ;; The app source is the profiler repo's git working tree
    ;; (apps/npu_profiler/, tracked files only — git-predicate on the
    ;; repo root; the repo no longer commits a source tarball).
    ;; NOTE: the select predicate is built with `delay' — channel
    ;; instance builds compile the module in a sandboxed environment
    ;; where the local path does not exist; local-file resolves (and
    ;; calls select?) later, in the user process, where it does.
    ;; LOCAL PATH FOR NOW: the profiler repo (github syna-synet/profiler)
    ;; is not public yet; once it goes live, swap this for the public
    ;; origin (git-fetch of the app subtree or a published tarball URL)
    ;; and drop the local-file.
    (source
     (let* ((root "/home/zacchae/.synaptics/zephyr/profiler")
            (pred (delay (git-predicate root))))
       (local-file (string-append root "/apps/npu_profiler")
                   "npu-profiler-app"
                   #:recursive? #t
                   #:select? (lambda (file stat)
                               ((force pred) file stat)))))
    (build-system zephyr-build-system)
    (arguments
     `(#:configure-flags '("-DBOARD=sr257_rdk@C/sr257/cm85")
       #:bin-name "npu-profiler"
       #:zephyr ,zephyr-4.4-synaptics
       #:sdk ,zephyr-sdk-1.0.0))
    ;; python-3.11 + build-time modules (see the shell package); Zephyr's
    ;; minimum Python requirement is lowered to 3.11 by a channel patch.
    (native-inputs (list python-3
                         python-pyyaml
                         python-jsonschema-3
                         python-pyelftools
                         python-packaging
                         python-pykwalify
                         dtc))
    (inputs (list synaptics-sr2xx-ws
                  hal-synaptics
                  zephyr-cmsis-6
                  zephyr-dhara
                  zephyr-fatfs-44
                  zephyr-littlefs-44
                  zephyr-mbedtls-44
                  zephyr-mcuboot-44
                  zephyr-zcbor-44))
    (synopsis "NPU Profiler firmware for the Synaptics SR257 RDK (CM85)")
    (description "Builds the NPU Profiler application for the
@code{sr257_rdk@C/sr257/cm85} board target.  The application loads TORQ
VMFB models onto the SyNPU and reports JSON profiling metrics on the
CM85 console.")
    (license license:unlicense)))

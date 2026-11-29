;;; Guix Synaptics --- Synaptics TORQ (NPU) host toolchain packages
;;;
;;; Source builds of the Synaptics TORQ AI stack:
;;;
;;;   torq-compiler  Synaptics TORQ compiler/runtime (host x86_64 build:
;;;                   torq-compile, iree-compile, runtime tools, python
;;;                   bindings), built from source with its IREE fork.
;;;
;;; The sub-repositories of torq-compiler / iree are individually
;;; packageable source trees (guix's git-fetch does not recurse into
;;; submodules): each is its own package below (torq-iree, ...), built
;;; with the local source-tree build system ('guix build torq-iree
;;; yields a store copy of the checkout).  torq-compiler's 'prepare
;;; phase places them into the build via 'copy-sources, which takes an
;;; alist of (path . package) pairs and copies each package's origin
;;; (via 'package-source) into path.
;;;
;;; The prebuilt cmodel/simulator binaries (the Git-LFS-tracked
;;; third_party/torq-hw/cm/x86_64-*/libtorq_cm.a cmodel archives, the
;;; third_party/runtimes-prebuilt/* LFS archives, and the
;;; coralnpu-mpact simulator) are NOT used: the LFS pointer files are
;;; deleted in 'prepare, the runtimes-prebuilt archives are rebuilt
;;; from the llvm-project monorepo (compiler-rt + llvm-libc) against
;;; the IREE-bundled clang (scripts/build_runtimes.sh), and the
;;; build is configured with -DTORQ_ENABLE_SIMULATOR=OFF so no
;;; cmodel/mpact code paths are compiled or linked.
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

(define-module (synaptics packages torq)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix git-download)
  #:use-module (guix build-system)
  #:use-module (guix build-system cmake)
  #:use-module (gnu packages)
  #:use-module (gnu packages base)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages autotools)
  #:use-module (gnu packages build-tools)
  #:use-module (gnu packages cmake)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages llvm)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages ninja)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  ;; LAST: its un-prefixed search-patch would otherwise be shadowed by
  ;; (gnu packages)' own search-patch (same error message!).
  #:use-module (synaptics packages)
  #:export (source-tree-build-system
            torq-iree
            torq-llvm-project
            torq-torch-mlir
            torq-stablehlo
            torq-flatcc
            torq-benchmark
            torq-googletest
            torq-nanobind
            torq-robin-map
            torq-libbacktrace
            torq-compiler
            torq-compiler-source))

;; Pinned revisions, matching the synaptics west manifest (torq group):
;; ws/synaptics/west.yml pins torq-compiler b090bbd2, which pins
;; third_party/iree 585aeccf, which pins the third_party/ gitlinks below.

(define %torq-compiler-revision "b090bbd207da9182fc7a3edf751e08bd909c02f6")
(define %torq-iree-revision "585aeccf0b7873983b38e5db8b28825c88699e65")
(define %llvm-project-revision "579b215ed2913f6d5cdbd0304a6245e67508c88a")
(define %torch-mlir-revision "2ba1619a4780dc555e34ba8c12a4c61f9e5db440")
(define %stablehlo-revision "6fabd27b15885179a3b6a601ea1e4171f2ed2c91")
(define %flatcc-revision "9362cd00f0007d8cbee7bff86e90fb4b6b227ff3")
(define %benchmark-revision "99bdb2127d1fa1cff444bbefb814e105c7d20c45")
(define %googletest-revision "52204f78f94d7512df1f0f3bea1d47437a2c3a58")

;; Configure-time FetchContent pins of the IREE fork, pre-seeded from
;; source (no network in the build sandbox):
(define %nanobind-revision "cc860b2b771a0003ce70415fc56ea18f61b0a153")
(define %robin-map-revision "4ec1bf19c6a96125ea22062f38c2cf5b958e448e")
(define %libbacktrace-revision "b9e40069c0b47a722286b94eb5231f7f05c08713")

;; --- Source-tree build system ------------------------------------------
;; Packages built with it provide the fetched source tree as their 'out
;; output (a store copy of the origin checkout).  This is what makes the
;; sub-repos individually buildable (`guix build torq-iree`) while letting
;; consumers pull the raw origin via 'package-source.

(define* (source-tree-build name inputs
                            #:key source (outputs '("out")) system
                            #:allow-other-keys)
  "Return the derivation copying the SOURCE checkout to the 'out
output; INPUTS are the bag's input derivations (including source)."
  (define builder
    (with-imported-modules '((guix build utils))
      #~(begin
          (use-modules (guix build utils))
          #$(with-build-variables '() outputs
              #~(copy-recursively #+source
                                  (assoc-ref %outputs "out"))))))
  (gexp->derivation name builder #:system system #:graft? #f))

(define source-tree-build-system
  (build-system
    (name 'source-tree)
    (description "Copy a fetched source tree into the 'out' output")
    (lower
     ;; As in cmake's lower: with this guile's lambda*, #:rest also
     ;; captures the named keywords, so 'arguments' (minus the private
     ;; ones) carries #:source/:system down to the bag build.
     (lambda* (name
               #:key source system target
               #:allow-other-keys
               #:rest arguments)
       (bag
        (name name)
        (system system)
        (target target)
        (host-inputs (if source (list (list "source" source)) '()))
        (build source-tree-build)
        (arguments (strip-keyword-arguments
                    '(#:inputs #:native-inputs #:outputs)
                    arguments)))))))

;; --- Sub-repo source packages -------------------------------------------
;; Pinned to the same revisions as torq-compiler's west manifest.  Each
;; origin is identical to the one it replaced (file-name included), so
;; the git checkouts already in the store are reused, not re-fetched.

(define-public torq-iree
  (package
    (name "torq-iree")
    (version (git-version "2.3.1" "0" %torq-iree-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/synaptics-torq/iree")
            (commit %torq-iree-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "1h180xfndgxwbz17hb0l5lhgmxh7mrjg6iwgwvw5dl5xhv5nq9yn"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/synaptics-torq/iree")
    (synopsis "Synaptics IREE fork source tree (TORQ compiler backend)")
    (description "Source tree of the Synaptics IREE fork, as pinned by
torq-compiler 2.3.1.  The fork adds the TORQ target dialects and the
host compiler/runtime integration; torq-compiler builds it together
with its llvm-project, torch-mlir and stablehlo sub-repos.")
    (license license:asl2.0)))

(define-public torq-llvm-project
  (package
    (name "torq-llvm-project")
    (version (git-version "2.3.1" "0" %llvm-project-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/iree-org/llvm-project")
            (commit %llvm-project-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "10fj6da0fwcfs1x3fvpnvasj3v0q5is3w3iq52ccmdmrqaff4k62"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/iree-org/llvm-project")
    (synopsis "LLVM monorepo pin of the Synaptics IREE fork")
    (description "LLVM 22.0.0git monorepo checkout pinned by the Synaptics
IREE fork (gitlink in its third_party/).  Provides the bundled
clang/lld and the freestanding compiler-rt/llvm-libc runtimes that
torq-compiler embeds.")
    (license license:asl2.0)))

(define-public torq-torch-mlir
  (package
    (name "torq-torch-mlir")
    (version (git-version "2.3.1" "0" %torch-mlir-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/iree-org/torch-mlir")
            (commit %torch-mlir-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "15sc47ikqgfnwk7djci7mr9847dpabwng8vmllh5m0alnbryi73z"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/iree-org/torch-mlir")
    (synopsis "torch-mlir pin of the Synaptics IREE fork")
    (description "torch-mlir checkout pinned by the Synaptics IREE fork:
the Torch (aten) dialect lowering used by iree-import-torch.")
    (license license:asl2.0)))

(define-public torq-stablehlo
  (package
    (name "torq-stablehlo")
    (version (git-version "2.3.1" "0" %stablehlo-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/iree-org/stablehlo")
            (commit %stablehlo-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "0lnhiilcr1kkcq9k0dazngn2q6w3yj201ll5gld3331gkq1kv5za"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/iree-org/stablehlo")
    (synopsis "stablehlo pin of the Synaptics IREE fork")
    (description "stablehlo (StableHLO MLIR dialect) checkout pinned by the
Synaptics IREE fork; used for TensorFlow/JAX model imports.")
    (license license:asl2.0)))

(define-public torq-flatcc
  (package
    (name "torq-flatcc")
    (version (git-version "2.3.1" "0" %flatcc-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/dvidelabs/flatcc")
            (commit %flatcc-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "05lh6d0mz456j6bvphqg95xsy0c4mr0l2w33zr2rn3aqyd77srms"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/dvidelabs/flatcc")
    (synopsis "FlatBuffers compiler pin of the Synaptics IREE fork")
    (description "flatcc checkout pinned by the Synaptics IREE fork; builds
iree-flatcc-cli, used to compile .fbs schemas into the runtime.")
    (license license:bsd-0)))

(define-public torq-benchmark
  (package
    (name "torq-benchmark")
    (version (git-version "2.3.1" "0" %benchmark-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/google/benchmark")
            (commit %benchmark-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "1f1hm7cyb5zs8r8395c64yla18ic0wgcmamis7vc2ln0547w3zkp"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/google/benchmark")
    (synopsis "Google benchmark pin of the Synaptics IREE fork")
    (description "google/benchmark checkout pinned by the Synaptics IREE
fork; used by iree-benchmark-module.")
    (license license:asl2.0)))

(define-public torq-googletest
  (package
    (name "torq-googletest")
    (version (git-version "2.3.1" "0" %googletest-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/google/googletest")
            (commit %googletest-revision)))
      (file-name (git-file-name name version))
      (sha256 (base32 "0qc2ap9d8mnw052fm2nmg1m21fh7jjjkjlgyjbigm0ws9vh8aizj"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/google/googletest")
    (synopsis "googletest pin of the Synaptics IREE fork")
    (description "google/googletest checkout pinned by the Synaptics IREE
fork; needed by its test suite (IREE_BUILD_TESTS=OFF in
torq-compiler, but kept for the torq-proprietary variant).")
    (license license:bsd-3)))

;; Configure-time FetchContent pins of the IREE fork: pre-seeded from
;; these origins because there is no network in the build sandbox.

(define-public torq-nanobind
  (package
    (name "torq-nanobind")
    (version (string-append "2.9.0-" (string-take %nanobind-revision 8)))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/wjakob/nanobind")
            (commit %nanobind-revision)))
      (file-name (git-file-name "nanobind" version))
      (sha256 (base32 "0cwzq12jmvki1a2fiqj4gw3xxnx40g9vgak99gn9qbkr7z2h78cq"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/wjakob/nanobind")
    (synopsis "nanobind 2.9.0, pinned by the Synaptics IREE fork's FetchContent")
    (description "nanobind checkout at the commit IREE's CMake FetchContent
would download (no network in the build sandbox).  Its robin_map
submodule is torq-robin-map; 'copy-sources nests it under ext/ before
torq-compiler's 'configure runs.")
    (license license:bsd-3)))

(define-public torq-robin-map
  (package
    (name "torq-robin-map")
    (version (git-version "2.3.1" "0" %robin-map-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/Tessil/robin-map")
            (commit %robin-map-revision)))
      (file-name (git-file-name "robin-map" version))
      (sha256 (base32 "1h56b58d9jiqk1i47qw4cj9cnz9sij9j7nxg62m3pld2mn532j0y"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/Tessil/robin-map")
    (synopsis "robin-map, nanobind's sole submodule at the IREE pin")
    (description "Tessil/robin-map checkout at the commit recorded in
nanobind's .gitmodules at %nanobind-revision; placed under nanobind's
ext/robin_map by 'copy-sources.")
    (license license:expat)))

(define-public torq-libbacktrace
  (package
    (name "torq-libbacktrace")
    (version (git-version "2.3.1" "0" %libbacktrace-revision))
    (source
     (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://github.com/ianlancetaylor/libbacktrace")
            (commit %libbacktrace-revision)))
      (file-name (git-file-name "libbacktrace" version))
      (sha256 (base32 "1vnir7n6jqaiq10rihf16n6qw9ph0dwkrdyyb1p3wb9n303gfbdy"))))
    (build-system source-tree-build-system)
    (home-page "https://github.com/ianlancetaylor/libbacktrace")
    (synopsis "libbacktrace, pinned by the Synaptics IREE fork's FetchContent")
    (description "libbacktrace checkout at the commit IREE's CMake
FetchContent would download (no network in the build sandbox).  IREE's
CMakeLists runs configure_file in the source directory, so
torq-compiler builds against a writable copy.")
    (license license:bsd-3)))

;; Where each sub-repo tree lands in the build, as (PATH . PACKAGE)
;; pairs for 'copy-sources (processed in order; later entries may nest
;; inside earlier destinations).  Paths are relative to the source
;; root, the cwd after 'unpack (the FetchContent pre-seed trees sit
;; in the work directory, i.e. one level up: "../nanobind" etc.).
(define %torq-sub-sources
  (let ((tp "third_party/iree/third_party"))
    `(("third_party/iree" . ,torq-iree)
      (,(string-append tp "/llvm-project") . ,torq-llvm-project)
      (,(string-append tp "/torch-mlir") . ,torq-torch-mlir)
      (,(string-append tp "/stablehlo") . ,torq-stablehlo)
      (,(string-append tp "/flatcc") . ,torq-flatcc)
      (,(string-append tp "/benchmark") . ,torq-benchmark)
      (,(string-append tp "/googletest") . ,torq-googletest)
      ("../nanobind" . ,torq-nanobind)
      ("../nanobind/ext/robin_map" . ,torq-robin-map)
      ("../libbacktrace" . ,torq-libbacktrace))))

;; --- The TORQ compiler/runtime host build ------------------------------


(define torq-compiler-source
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/synaptics-torq/torq-compiler")
          (commit %torq-compiler-revision)))
    (file-name "torq-compiler-2.3.1")
    (sha256 (base32 "1xc4fkxrlf5fkarxg30q0l6kxrs2v0rdjizxikl7w4ki8hbwk5jb"))
    (patches (search-patches "torq-tools-link-order.patch"))))

(define-public torq-compiler
  (package
    (name "torq-compiler")
    (version "2.3.1")
    (source torq-compiler-source)
    (build-system cmake-build-system)
    (outputs '("out" "release"))
    (arguments
     (list
      #:tests? #f
      ;; (No #:validate-runpath? override: the standard 'validate-runpath
      ;; phase passes on the built outputs.  It searches DT_NEEDED
      ;; against RUNPATH entries that survive $ORIGIN expansion as
      ;; /gnu/store paths, and — with the outputs in the store — the
      ;; $ORIGIN-relative FHS parts expand to exactly such paths
      ;; (e.g. <out>/bin/../lib), so all 50 ELFs validate.
      ;; 'validate-needed-in-runpath, (guix build gremlin).)
      #:generator "Ninja"
      #:configure-flags
      #~(list
       ;; Host build type of the 2.3.1 release (scripts/configure_build.sh).
       "-DCMAKE_BUILD_TYPE=RelWithDebInfo"
       "-DCMAKE_C_COMPILER=clang"
       "-DCMAKE_CXX_COMPILER=clang++"
       "-DIREE_ENABLE_SPLIT_DWARF=ON"
       "-DIREE_ENABLE_THIN_ARCHIVES=ON"
       ;; The llvm-cpu backend builds the bundled clang/lld regardless;
       ;; do NOT pass IREE_ENABLE_LLD: linking host targets with the
       ;; store lld loses guix's rpath handling (try_run probes and the
       ;; built tools could not load libstdc++).
       ;; CPU HAL drivers so iree-run-module can execute on the host.
       "-DIREE_HAL_DRIVER_LOCAL_SYNC=ON"
       "-DIREE_HAL_DRIVER_LOCAL_TASK=ON"
       ;; Python bindings for the guix default python (3.11 in the
       ;; pinned guix).
       "-DIREE_BUILD_PYTHON_BINDINGS=ON"
       "-DIREE_BUILD_TESTS=OFF"
       "-DIREE_BUILD_SAMPLES=OFF"
       ;; NB: the scratch (host-clang-22) recipe also passes
       ;; -DCMAKE_CXX_FLAGS=-Wno-c2y-extensions (benchmark's __COUNTER__
       ;; warns there); the sandbox's clang-13 predates that warning and
       ;; rejects the flag under IREE's -Werror, so it is omitted here.
       ;; No cmodel/simulator: do not build the torq_rt_cm cmodel tool or
       ;; link the (prebuilt) coralnpu-mpact simulator.
       "-DTORQ_ENABLE_SIMULATOR=OFF"
       ;; No AWS FPGA support.
       "-DTORQ_ENABLE_AWS_FPGA=OFF")
      #:phases
      #~(modify-phases %standard-phases
         (replace 'unpack
           (lambda _
             ;; Copy the source to $NIX_BUILD_TOP/src and make the tree
             ;; writable — the same two things gnu-build-system's
             ;; standard 'unpack does (it copies into
             ;; $NIX_BUILD_TOP/source; "Make the source checkout files
             ;; writable, for convenience", guix/build/
             ;; gnu-build-system.scm).  Two deliberate differences:
             ;;
             ;; - Layout: 'src' sits next to 'build' under the work
             ;;   directory ($NIX_BUILD_TOP) rather than beneath it;
             ;;   the 'build and 'install phases reference
             ;;   $NIX_BUILD_TOP/src by absolute path.
             ;;
             ;; - Writability: the standard phase makes only FILES
             ;;   writable (find-files "."), but this build deletes
             ;;   and repopulates directories inside the source tree
             ;;   ('prepare replaces third_party/..., 'build stages the
             ;;   freestanding runtime archives into
             ;;   src/third_party/runtimes-prebuilt), so directories
             ;;   must be writable as well (find-files
             ;;   #:directories? #t returns both).
             (let* ((workdir (getenv "NIX_BUILD_TOP")))
               (chdir workdir)
               (when (file-exists? "src")
                 (delete-file-recursively "src"))
               (invoke (string-append (assoc-ref %build-inputs "coreutils")
                                      "/bin/cp")
                       "-a" (assoc-ref %build-inputs "source") "src")
               (chdir "src")
               (for-each (lambda (f)
                           (false-if-exception (make-file-writable f)))
                         (find-files "." #:directories? #t))
               #t)))
         (add-after 'unpack 'prepare
           ;; Place the sub-repo source packages (see %torq-sub-sources)
           ;; into the build tree: the IREE fork under third_party/iree,
           ;; its own non-recursive sub-repos beneath it, and the
           ;; FetchContent pins in the work directory.  'copy-sources
           ;; copies each package's origin — guix git-fetch does not
           ;; recurse into submodules, so each checkout is an
           ;; individual source-tree package — and makes it writable
           ;; (files and directories) for the build to write into.
           #$(copy-sources %torq-sub-sources))
         (add-after 'prepare 'remove-prebuilt
           (lambda _
             (use-modules (guix build utils))
             ;; Delete the Git-LFS pointer files standing in for the
             ;; prebuilt cmodel and runtimes archives; the runtimes
             ;; archives are rebuilt from source in 'build and the
             ;; cmodel is not used at all (TORQ_ENABLE_SIMULATOR=OFF).
             (when (file-exists? "third_party/runtimes-prebuilt")
               (delete-file-recursively "third_party/runtimes-prebuilt"))
             (mkdir-p "third_party/runtimes-prebuilt")
             (for-each delete-file
               (find-files "third_party/torq-hw/cm" "libtorq_cm\\.a$"))
             #t))
         (replace 'configure
           (lambda* (#:key outputs (configure-flags '()) generator build-type
                           tests? #:allow-other-keys)
             (use-modules (guix build utils)
                          (guix build cmake-build-system)
                          (ice-9 rdelim))
             (let* ((workdir (getenv "NIX_BUILD_TOP"))
                    (rpath-file (string-append workdir "/store-rpath.txt"))
                    (g++ (string-append (assoc-ref %build-inputs "gcc")
                                        "/bin/g++"))
                    (readelf (string-append (assoc-ref %build-inputs
                                                       "binutils")
                                            "/bin/readelf"))
                    ;; The default phase, from the phase list (the build
                    ;; system does not export it by name).
                    (default-configure (assoc-ref %standard-phases
                                                  'configure)))
               ;; The clang driver (unlike guix's wrapped g++ driver) does
               ;; not inject store rpaths; probe one with g++ and pass it
               ;; to every link so try_run probes and built tools can
               ;; load libstdc++ in the sandbox.
               (invoke "sh" "-c"
                       (string-append
                        "cd " workdir " &&"
                        " echo 'int main(){return 0;}' > rp.cpp &&"
                        " " g++ " rp.cpp -o rpbin &&"
                        " " readelf " -d rpbin | sed -n"
                        " 's/.*\\(RUNPATH\\|RPATH\\).*\\[\\(.*\\)\\].*/\\2/p'"
                        " > " rpath-file))
               (let ((rpath (with-input-from-file rpath-file read-line)))
                 (apply default-configure
                        (list
                         #:outputs outputs
                         #:configure-flags
                        (append configure-flags
                                (list
                                 (string-append
                                  "-DCMAKE_EXE_LINKER_FLAGS=\"-Wl,-rpath="
                                  rpath "\"")
                                 (string-append
                                  "-DCMAKE_MODULE_LINKER_FLAGS=\"-Wl,-rpath="
                                  rpath "\"")
                                 (string-append
                                  "-DCMAKE_SHARED_LINKER_FLAGS=\"-Wl,-rpath="
                                  rpath "\"")
                                 ;; The guix `python' package (3.11 in the
                                 ;; pinned guix) is the bindings target; its
                                 ;; site-packages path is computed in the
                                 ;; 'install phase.
                                 (string-append
                                  "-DPython3_EXECUTABLE="
                                  (string-append
                                   (assoc-ref %build-inputs "python")
                                   "/bin/python3"))
                                 ;; Pre-seed IREE's configure-time
                                 ;; FetchContent downloads from the
                                 ;; (non-recursive) origins instead of
                                 ;; cloning GitHub: nanobind is the tree
                                 ;; assembled in 'prepare (with robin-map
                                 ;; under ext/), libbacktrace is fetched
                                 ;; as a gexp input here.
                                 (string-append
                                  "-DFETCHCONTENT_SOURCE_DIR_NANOBIND="
                                  (string-append workdir "/nanobind"))
                                 (string-append
                                  "-DFETCHCONTENT_SOURCE_DIR_LIBBACKTRACE_SRC="
                                  (string-append workdir "/libbacktrace"))))
                        #:generator generator
                        #:build-type build-type
                        #:tests? tests?))))))
         (replace 'build
           (lambda _
             (use-modules (guix build utils) (ice-9 rdelim))
             ;; set-paths does not export input include dirs (in this guix);
             ;; the host build needs the kernel headers (glibc's sched.h
             ;; includes <linux/types.h>).
             (setenv "CPATH"
                     (string-append (assoc-ref %build-inputs
                                               "linux-libre-headers")
                                    "/include"))
             ;; The gcc input exports *_INCLUDE_PATH pointing at the host
             ;; glibc headers; that leaks into the freestanding runtimes
             ;; try-compiles (riscv32/x86_64-none-elf) and breaks them.
             ;; Unset for the whole build (mirrors the validated scratch
             ;; environment).  CPATH (kernel headers) must stay for the
             ;; host build.
             (for-each (lambda (v) (setenv v ""))
                       '("C_INCLUDE_PATH" "CPLUS_INCLUDE_PATH"
                         "OBJC_INCLUDE_PATH" "OBJCPLUS_INCLUDE_PATH"))
             (let* ((workdir (getenv "NIX_BUILD_TOP"))
                    (top (string-append workdir "/build"))
                    (src (string-append workdir "/src"))
                    (rt-src
                     (string-append src
                                    "/third_party/iree/third_party/llvm-project/runtimes"))
                    (rpath (with-input-from-file
                             (string-append workdir "/store-rpath.txt")
                             read-line))
                    (rpath-flags
                     (list
                      (string-append "-DCMAKE_EXE_LINKER_FLAGS=\"-Wl,-rpath="
                                      rpath "\"")
                      (string-append "-DCMAKE_MODULE_LINKER_FLAGS=\"-Wl,-rpath="
                                      rpath "\"")
                      (string-append "-DCMAKE_SHARED_LINKER_FLAGS=\"-Wl,-rpath="
                                      rpath "\"")))
                    (j (string-append "-j"
                                      (number->string (parallel-job-count))))
                    (llvm-bin
                     (string-append top "/third_party/iree/llvm-project/bin")))
               ;; 1) Bundled clang/lld first: the runtimes toolchains
               ;;    point at the IREE build tree.  Ensure the ld.lld
               ;;    alias the toolchain files expect (the LLVM build
               ;;    only creates it as an install symlink).
               (invoke "cmake" "--build" top "--target" "clang" "lld" j)
               (unless (file-exists? (string-append llvm-bin "/ld.lld"))
                 (symlink "lld" (string-append llvm-bin "/ld.lld")))
               ;; 2) riscv32 freestanding: compiler-rt builtins +
               ;;    llvm-libc (libc.a, libm.a) for the CSS kernel stage
               ;;    (scripts/build_runtimes.sh recipe).
               (apply invoke "cmake"
                      (string-append "-S" rt-src)
                      (string-append "-B" workdir "/rt-riscv")
                      "-G" "Ninja"
                      (string-append "-DIREE_BUILD_DIR=" top)
                      (string-append "-DCMAKE_TOOLCHAIN_FILE="
                                     src "/scripts/toolchain.riscv.cmake")
                      "-DLLVM_ENABLE_RUNTIMES=libc;compiler-rt"
                      "-DLLVM_INCLUDE_DOCS=OFF"
                      "-DCOMPILER_RT_BAREMETAL_BUILD=ON"
                      "-DTEST_COMPILE_ONLY=ON"
                      "-DLLVM_DEFAULT_TARGET_TRIPLE=riscv32-none-elf"
                      "-DLLVM_INCLUDE_TESTS=OFF"
                      "-DCMAKE_BUILD_TYPE=Release"
                      "-DLLVM_LIBC_FULL_BUILD=ON"
                      "-DLIBC_CONF_THREAD_MODE=LIBC_THREAD_MODE_SINGLE"
                      "-DLIBC_TARGET_TRIPLE=riscv32-none-elf"
                      rpath-flags)
               (invoke "cmake" "--build"
                       (string-append workdir "/rt-riscv") j)
               ;; 3) x86_64 freestanding builtins for host dispatches.
               (apply invoke "cmake"
                      (string-append "-S" rt-src)
                      (string-append "-B" workdir "/rt-x86")
                      "-G" "Ninja"
                      (string-append "-DIREE_BUILD_DIR=" top)
                      (string-append "-DCMAKE_TOOLCHAIN_FILE="
                                     src "/scripts/toolchain.x86.cmake")
                      "-DLLVM_ENABLE_RUNTIMES=compiler-rt"
                      "-DLLVM_INCLUDE_DOCS=OFF"
                      "-DCOMPILER_RT_BAREMETAL_BUILD=ON"
                      "-DTEST_COMPILE_ONLY=ON"
                      "-DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-unknown-elf"
                      "-DLLVM_INCLUDE_TESTS=OFF"
                      "-DCMAKE_BUILD_TYPE=Release"
                      "-DCOMPILER_RT_BUILD_BUILTINS=ON"
                      "-DCOMPILER_RT_BUILD_SANITIZERS=OFF"
                      "-DCOMPILER_RT_BUILD_XRAY=OFF"
                      "-DCOMPILER_RT_BUILD_LIBFUZZER=OFF"
                      "-DCOMPILER_RT_BUILD_PROFILE=OFF"
                      "-DCOMPILER_RT_BUILD_MEMPROF=OFF"
                      "-DCOMPILER_RT_BUILD_ORC=OFF"
                      rpath-flags)
               (invoke "cmake" "--build" (string-append workdir "/rt-x86") j)
               ;; 4) Stage the archives where the build expects them
               ;;    (embedded as data by css_bootstrap /
               ;;    AttachX86CpuObjectsPass).
               (for-each
                (lambda (a)
                  (invoke "cp" a
                          (string-append src "/third_party/runtimes-prebuilt/")))
                (list
                 (string-append workdir
                                "/rt-riscv/compiler-rt/lib/generic/libclang_rt.builtins-riscv32.a")
                 (string-append workdir "/rt-riscv/libc/lib/libc.a")
                 (string-append workdir "/rt-riscv/libc/lib/libm.a")
                 (string-append workdir
                                "/rt-x86/compiler-rt/lib/generic/libclang_rt.builtins-x86_64.a")))
               ;; 5) The TORQ dialect tablegen targets have no target-level
               ;;    dependency where one dialect's sources include
               ;;    another's generated .inc files (e.g. TorqHL includes
               ;;    TorqHWEnums.h.inc); under parallel builds that races.
               ;;    Generate them all explicitly first.
               (invoke "cmake" "--build" top "--target"
                       "iree_target_torq_Codegen_PassesIncGen_target"
                       "iree_target_torq_Conversions_LinalgToTorqHL_PassesIncGen_target"
                       "iree_target_torq_Conversions_TorqHLToLinalg_PassesIncGen_target"
                       "iree_target_torq_Conversions_TorqHLToTorqHW_PassesIncGen_target"
                       "iree_target_torq_Conversions_TosaToLinalg_PassesIncGen_target"
                       "iree_target_torq_Conversions_TosaToTorqHL_PassesIncGen_target"
                       "iree_target_torq_Dialect_TorqHL_TorqHLAttrDefGen_target"
                       "iree_target_torq_Dialect_TorqHL_TorqHLDialectGen_target"
                       "iree_target_torq_Dialect_TorqHL_TorqHLOpsGen_target"
                       "iree_target_torq_Dialect_TorqHW_TorqHWAttrDefGen_target"
                       "iree_target_torq_Dialect_TorqHW_TorqHWDialectGen_target"
                       "iree_target_torq_Dialect_TorqHW_TorqHWOpsGen_target"
                       "iree_target_torq_Transforms_Linalg_PassesIncGen_target"
                       "iree_target_torq_Transforms_TorqHL_PassesIncGen_target"
                       j)
               ;; 6) Everything else.  (The torq-tools-link-order.patch
               ;;    source patch fixes the torq-mlir-{query,lsp-server}
               ;;    static-link archive ordering, so a plain build works.)
               (invoke "cmake" "--build" top j)
               #t)))
         (replace 'install
           (lambda _
             ;; Assemble the outputs from the build tree (mirrors the
             ;; 2.3.1 release wheel layouts, without the
             ;; cmodel/simulator artifacts).
             ;; Note: no string-module import: string-suffix?/
             ;; string-contains are primitives in the builder guile, and
             ;; (ice-9 strcut)/(ice-9 strings) are NOT in its module set.
             (use-modules (guix build utils) (ice-9 ftw) (ice-9 rdelim)
                          (ice-9 popen))
             (let* ((out (assoc-ref %outputs "out"))
                    (release (assoc-ref %outputs "release"))
                    (workdir (getenv "NIX_BUILD_TOP"))
                    (top (string-append workdir "/build"))
                    (src (string-append workdir "/src"))
                    (iree (string-append top "/third_party/iree"))
                    (cp (string-append (assoc-ref %build-inputs "coreutils")
                                       "/bin/cp"))
                    (patchelf (string-append (assoc-ref %build-inputs
                                                        "patchelf")
                                             "/bin/patchelf"))
                    (store-rpath (with-input-from-file
                                   (string-append workdir "/store-rpath.txt")
                                   read-line))
                    (python3 (string-append (assoc-ref %build-inputs "python")
                                            "/bin/python3"))
                    ;; open-pipe* captures the child's stdout; invoke/
                    ;; system* does not (it writes to the build log), so
                    ;; the with-output-to-port form silently returned "".
                    (python-version
                     (let ((port (open-pipe* OPEN_READ python3 "-c"
                                             "import sys; print('.'.join(map(str, sys.version_info[:2])))")))
                       (let ((s (read-line port)))
                         (close-pipe port)
                         s)))
                    (pydir (string-append out "/lib/python"
                                          python-version "/site-packages")))
               (define (python-tree build-dir)
                 (string-append build-dir "/bindings/python"))
               (define (copy-tree src dst)
                 (mkdir-p dst)
                 ;; -rL: torq python files are symlinks into the source
                 ;; tree (they would dangle after the build dir is gone).
                 (invoke cp "-rL" (string-append src "/.") dst))
               (define (elf-patch-rpath file origin-part)
                 ;; --clear-execstack: our link (lld pulling objects out
                 ;; of the archives below) can mark libIREECompiler.so
                 ;; with an executable stack; the official wheels carry
                 ;; RW, nothing in the library actually needs an
                 ;; executable stack, and modern kernels refuse to
                 ;; dlopen execstack shared objects — which would break
                 ;; 'import iree.compiler'.  No-op when already clear.
                 (invoke patchelf "--set-rpath"
                         (if origin-part
                             (string-append origin-part ":" store-rpath)
                             store-rpath)
                         "--clear-execstack"
                         file))
               (define (fix-rpaths dir origin-part)
                 ;; Rewrite a build-tree rpath: the $ORIGIN-relative part
                 ;; (mirroring the official 2.3.1 wheel's RUNPATH for this
                 ;; directory's layout) finds libIREECompiler.so / the
                 ;; runtime libs in the output tree; the probed store
                 ;; rpath finds libstdc++/glibc.  In these directories
                 ;; every extension-less file is an executable and every
                 ;; "*.so" file a shared library.
                 (when (directory-exists? dir)
                   (for-each (lambda (f) (elf-patch-rpath f origin-part))
                             (find-files dir
                                         (lambda (file stat)
                                           (let ((b (basename file)))
                                             (or (string-suffix? ".so" b)
                                                 (not (string-contains b ".")))))))))
               (mkdir-p (string-append out "/bin"))
               (mkdir-p (string-append out "/lib"))
               (mkdir-p pydir)
               (mkdir-p release)
               ;; --- python trees (merged compiler+runtime) ---
               (copy-tree (python-tree (string-append iree "/compiler"))
                          (string-append pydir "/.merge"))
               (mkdir-p (string-append pydir "/iree"))
               (mkdir-p (string-append pydir "/torq"))
               (copy-tree (string-append pydir "/.merge/iree")
                          (string-append pydir "/iree"))
               (copy-tree (string-append pydir "/.merge/torq")
                          (string-append pydir "/torq"))
               (delete-file-recursively (string-append pydir "/.merge"))
               (copy-tree (python-tree (string-append iree "/runtime"))
                          (string-append pydir "/.merge"))
               (copy-tree (string-append pydir "/.merge/iree")
                          (string-append pydir "/iree"))
               (copy-tree (string-append pydir "/.merge/torq")
                          (string-append pydir "/torq"))
               (delete-file-recursively (string-append pydir "/.merge"))
               ;; Pure-python packages that live in the source tree.
               (for-each
                (lambda (pkg)
                  (invoke cp "-rL" (string-append src "/python/torq/" pkg)
                          (string-append pydir "/torq/")))
                '("lab" "gen_config"))
               ;; The tensorflow integration python (the 2.3.1 wheels ship
               ;; iree/tools/tf; it lives in the IREE source tree).
               (let ((tf
                      (string-append src "/third_party/iree/integrations/tensorflow/python_projects/iree_tf/iree/tools/tf")))
                 (when (file-exists? tf)
                   (mkdir-p (string-append pydir "/iree/tools"))
                   (invoke cp "-rL" tf (string-append pydir "/iree/tools/"))))
               (invoke cp (string-append src "/requirements.txt")
                       (string-append pydir "/"))
               ;; --- tools ---
               ;; The compiler tools (iree-compile, ..., torq-compile) all
               ;; land in $IREE/tools/ in the build tree; torq-run-module
               ;; in $TOP/runtime/tools/.
               (for-each
                (lambda (t)
                  (when (file-exists? (string-append iree "/tools/" t))
                    (invoke cp (string-append iree "/tools/" t)
                            (string-append out "/bin/"))))
                '("iree-compile" "iree-opt" "iree-link" "iree-lld"
                  "iree-run-module" "iree-c-embed-data" "iree-flatcc-cli"
                  "iree-benchmark-executable" "iree-benchmark-module"
                  "iree-convert-parameters" "iree-cpuinfo"
                  "iree-create-parameters" "iree-dump-module"
                  "iree-dump-parameters" "torq-compile"))
               (when (file-exists? (string-append top "/runtime/tools/torq-run-module"))
                 (invoke cp (string-append top "/runtime/tools/torq-run-module")
                         (string-append out "/bin/")))
               (invoke cp (string-append iree "/lib/libIREECompiler.so")
                       (string-append out "/lib/"))
               ;; --- torq native-lib packaging (mirrors runtime/setup.py
               ;;     wheel step: the build tree's python dirs lack the
               ;;     tool binaries the wheel adds) ---
               (mkdir-p (string-append pydir "/torq/_compiler_libs"))
               (when (file-exists? (string-append iree "/tools/torq-compile"))
                 (invoke cp (string-append iree "/tools/torq-compile")
                         (string-append pydir "/torq/_compiler_libs/")))
               (mkdir-p (string-append pydir "/torq/_runtime_libs"))
               (invoke cp (string-append src "/runtime/bindings/python/torq/_runtime_libs/__init__.py")
                         (string-append pydir "/torq/_runtime_libs/"))
               (when (file-exists? (string-append top "/runtime/tools/torq-run-module"))
                 (invoke cp (string-append top "/runtime/tools/torq-run-module")
                         (string-append pydir "/torq/_runtime_libs/")))
               ;; Drop build-tree __pycache__ byproducts (wheels don't ship
               ;; them).
               (for-each delete-file-recursively
                 (find-files pydir
                             (lambda (f s)
                               (string=? (basename f) "__pycache__"))
                             #:directories? #t))
               ;; --- release output (wheel contents layout) ---
               (invoke cp "-rL" (string-append pydir "/iree")
                       (string-append release "/"))
               (invoke cp "-rL" (string-append pydir "/torq")
                       (string-append release "/"))
               (invoke cp (string-append pydir "/requirements.txt")
                       (string-append release "/"))
               ;; The firmware-side prepare_torq_release.cmake would
               ;; create these; do it here (relative links).
               (for-each
                (lambda (t)
                  (symlink (string-append "../compiler/_mlir_libs/" t)
                           (string-append release "/iree/_runtime_libs/" t)))
                '("iree-compile" "iree-opt" "iree-link" "iree-lld"
                  "torq-compile"))
               ;; --- rpaths: build-tree binaries carry absolute build
               ;; rpaths; rewrite them for the output layouts.  The
               ;; $ORIGIN parts mirror the official wheels (verified
               ;; against the 2.3.1 release assets); the cmodel simulator
               ;; paths the wheels carry are absent from our build
               ;; (TORQ_ENABLE_SIMULATOR=OFF), so our tools' NEEDED lists
               ;; resolve with just these parts + the store rpath.
               ;; FHS out: tools find libIREECompiler.so in sibling lib/.
               (fix-rpaths (string-append out "/bin") "$ORIGIN/../lib")
               (fix-rpaths (string-append out "/lib") #f)
               ;; Wheel-layout outputs (pydir and its release/ copy).
               (for-each
                (lambda (root)
                  (fix-rpaths (string-append root "/iree/compiler/_mlir_libs")
                              "$ORIGIN")
                  (fix-rpaths (string-append root "/torq/_compiler_libs")
                              "$ORIGIN/../../iree/compiler/_mlir_libs")
                  (fix-rpaths (string-append root "/iree/_runtime_libs")
                              "$ORIGIN")
                  (fix-rpaths (string-append root "/torq/_runtime_libs")
                              "$ORIGIN/../../iree/_runtime_libs"))
                (list pydir release))
               #t))))))
    (native-inputs
     (list clang            ; host compiler (release configure_build.sh)
           lld              ; -fuse-ld=lld in the runtimes toolchain files
           gcc              ; g++ for the store-rpath probe
           binutils
           coreutils findutils
           linux-libre-headers  ; kernel headers for try_run probes
           python python-pyyaml python-numpy  ; python bindings + PyYAML
                                                  ; for the llvm-libc hdrgen
                                                  ; codegen in the runtimes
                                                  ; sub-builds
           patchelf))
    (home-page "https://github.com/synaptics-torq/torq-compiler")
    (synopsis "Synaptics TORQ NPU compiler and runtime host tools")
    (description "Source build of the Synaptics TORQ 2.3.1 compiler and
runtime for the host: @command{torq-compile}, @command{iree-compile},
@command{iree-opt}, @command{iree-link}, @command{iree-lld},
@command{iree-run-module}, @command{torq-run-module},
@command{iree-c-embed-data}, @command{iree-flatcc-cli}, the
@file{libIREECompiler.so} library and the @command{iree} and @command{torq}
Python packages.  Built on top of the Synaptics IREE fork (with its
llvm-project, torch-mlir and stablehlo pins).  The cmodel/coralnpu-mpact
simulator path is excluded (no prebuilt binaries); the freestanding
compiler-rt/llvm-libc archives the compiler embeds are built from
source.")
    (license license:asl2.0)))

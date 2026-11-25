;;; Guix Synaptics --- Synaptics TORQ (NPU) host toolchain packages
;;;
;;; Source builds of the Synaptics TORQ AI stack:
;;;
;;;   torq-compiler  Synaptics TORQ compiler/runtime (host x86_64 build:
;;;                   torq-compile, iree-compile, runtime tools, python
;;;                   bindings), built from source with its IREE fork.
;;;
;;; The sub-repositories of torq-compiler / iree are fetched as
;;; *non-recursive* git checkouts (guix's git-fetch does not recurse
;;; into submodules) and placed into the build by a 'prepare phase;
;;; see the source-tree packages below.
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
  #:use-module (guix build-system cmake)
  #:use-module (synaptics build-system source-tree)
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
  #:export (torq-llvm-project
            torq-torch-mlir
            torq-stablehlo
            torq-flatcc
            torq-benchmark
            torq-googletest
            torq-iree
            torq-robin-map
            torq-nanobind
            torq-libbacktrace
            torq-compiler))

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

;; --- Non-recursive source trees (sub-repo providers) ------------------

(define (source-tree-package name url revision synopsis hash-str)
  (package
    (name name)
    (version (git-version "2.3.1" "0" revision))
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url url)
             (commit revision)))
       (file-name (git-file-name name (git-version "2.3.1" "0" revision)))
       (sha256 (base32 hash-str))))
    (build-system source-tree-build-system)
    ;; Place the tree at the stable path /<name> (the build system
    ;; otherwise names it after the store file name).
    (arguments (list #:subdir name))
    (home-page url)
    (synopsis synopsis)
    (description synopsis)
    (license license:asl2.0)))

(define-public torq-llvm-project
  (let ((revision %llvm-project-revision))
    (package
      (name "torq-llvm-project")
      (version (git-version "2.3.1" "0" revision))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/iree-org/llvm-project")
               (commit revision)))
         (file-name (git-file-name "torq-llvm-project"
                                   (git-version "2.3.1" "0" revision)))
         (sha256 (base32 "10fj6da0fwcfs1x3fvpnvasj3v0q5is3w3iq52ccmdmrqaff4k62"))))
      (build-system source-tree-build-system)
      (arguments (list #:subdir "torq-llvm-project"))
      (home-page "https://github.com/iree-org/llvm-project")
      (synopsis "LLVM/MLIR fork used by the Synaptics IREE fork")
      (description "The iree-org/llvm-project checkout pinned by the
Synaptics IREE fork.  Built inside the IREE tree; its runtimes/
infrastructure is also used to build the freestanding compiler-rt and
llvm-libc archives the TORQ compiler embeds.")
      (license license:asl2.0))))

(define-public torq-iree
  (let ((revision %torq-iree-revision))
    (package
      (name "torq-iree")
      (version (git-version "2.3.1" "0" revision))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/synaptics-torq/iree")
               (commit revision)))
         (file-name (git-file-name "torq-iree"
                                   (git-version "2.3.1" "0" revision)))
         (sha256 (base32 "1h180xfndgxwbz17hb0l5lhgmxh7mrjg6iwgwvw5dl5xhv5nq9yn"))))
      (build-system source-tree-build-system)
      (arguments (list #:subdir "torq-iree"))
      (home-page "https://github.com/synaptics-torq/iree")
      (synopsis "Synaptics IREE fork (TORQ compiler/runtime core)")
      (description "Synaptics' fork of the IREE compiler/runtime, as
pinned by torq-compiler 2.3.1.")
      (license license:asl2.0))))

;; torch-mlir / stablehlo are iree-org forks pinned by torq-iree.
(define-public torq-torch-mlir
  (source-tree-package "torq-torch-mlir"
    "https://github.com/iree-org/torch-mlir" %torch-mlir-revision
    "torch-mlir (iree-org fork) for the IREE Torch input dialect"
    "15sc47ikqgfnwk7djci7mr9847dpabwng8vmllh5m0alnbryi73z"))

(define-public torq-stablehlo
  (source-tree-package "torq-stablehlo"
    "https://github.com/iree-org/stablehlo" %stablehlo-revision
    "StableHLO (iree-org fork) for the IREE StableHLO input dialect"
    "0lnhiilcr1kkcq9k0dazngn2q6w3yj201ll5gld3331gkq1kv5za"))

(define-public torq-flatcc
  (source-tree-package "torq-flatcc"
    "https://github.com/dvidelabs/flatcc" %flatcc-revision
    "flatcc FlatBuffers C compiler/runtime for IREE module parsing"
    "05lh6d0mz456j6bvphqg95xsy0c4mr0l2w33zr2rn3aqyd77srms"))

(define-public torq-benchmark
  (source-tree-package "torq-benchmark"
    "https://github.com/google/benchmark" %benchmark-revision
    "google/benchmark for IREE runtime benchmarks"
    "1f1hm7cyb5zs8r8395c64yla18ic0wgcmamis7vc2ln0547w3zkp"))

(define-public torq-googletest
  (let ((pkg (source-tree-package "torq-googletest"
                "https://github.com/google/googletest" %googletest-revision
                "google/googletest (referenced by the IREE build tree)"
                "0qc2ap9d8mnw052fm2nmg1m21fh7jjjkjlgyjbigm0ws9vh8aizj")))
    (package (inherit pkg) (license license:bsd-3))))

;; --- Configure-time FetchContent pins, pre-seeded from source ----------
;; IREE FetchContent-clones nanobind (python bindings) and libbacktrace
;; from GitHub at configure time; we point FETCHCONTENT_SOURCE_DIR_* at
;; these sources instead (sandboxed builds have no network).

(define-public torq-robin-map
  (let ((pkg (source-tree-package "torq-robin-map"
                "https://github.com/Tessil/robin-map" %robin-map-revision
                "robin-map (nanobind's only submodule, header-only)"
                "1h56b58d9jiqk1i47qw4cj9cnz9sij9j7nxg62m3pld2mn532j0y")))
    (package (inherit pkg) (license license:expat))))

(define-public torq-nanobind
  (let ((revision %nanobind-revision))
    (package
      (name "torq-nanobind")
      (version "2.9.0")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/wjakob/nanobind")
               (commit revision)))
         (file-name (git-file-name "torq-nanobind"
                                   (string-append version "-" (string-take revision 8))))
         (sha256 (base32 "0cwzq12jmvki1a2fiqj4gw3xxnx40g9vgak99gn9qbkr7z2h78cq"))))
      (build-system source-tree-build-system)
      (inputs (list torq-robin-map))
      (arguments (list #:subdir "torq-nanobind"))
      (home-page "https://github.com/wjakob/nanobind")
      (arguments
       (list
        #:phases
        #~(modify-phases %standard-phases
            (add-after 'install 'place-robin-map
              (lambda _
                ;; nanobind's one submodule, header-only.
                (use-modules (guix build utils))
                (let* ((out (assoc-ref %outputs "out"))
                       (nb (string-append out "/torq-nanobind"))
                       (rm (string-append (assoc-ref %build-inputs "torq-robin-map")
                                          "/torq-robin-map")))
                  ;; ext/ may not exist: the nanobind checkout's only
                  ;; subdirectory (ext/robin_map, a submodule) is empty in a
                  ;; non-recursive fetch and empty dirs don't survive the
                  ;; copy to the store.
                  (when (file-exists? (string-append nb "/ext"))
                    (delete-file-recursively (string-append nb "/ext")))
                  (mkdir-p (string-append nb "/ext"))
                  (invoke (string-append (assoc-ref %build-inputs "coreutils")
                                         "/bin/cp")
                          "-a" rm (string-append nb "/ext/robin_map"))
                  #t))))))
      (synopsis "nanobind v2.9.0, the IREE python-bindings pin")
      (description "nanobind v2.9.0, the commit the Synaptics IREE fork
FetchContent-pins for the compiler/runtime python bindings.  Its single
submodule (robin-map) is provided by torq-robin-map and merged into the
output so the tree is complete.")
      (license license:expat))))

(define-public torq-libbacktrace
  (let ((pkg (source-tree-package "torq-libbacktrace"
                "https://github.com/ianlancetaylor/libbacktrace" %libbacktrace-revision
                "libbacktrace (IREE's FetchContent pin for stack traces)"
                "1vnir7n6jqaiq10rihf16n6qw9ph0dwkrdyyb1p3wb9n303gfbdy")))
    (package (inherit pkg) (license license:bsd-3))))

;; --- The TORQ compiler/runtime host build ------------------------------


(define-public torq-compiler
  (package
    (name "torq-compiler")
    (version "2.3.1")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/synaptics-torq/torq-compiler")
             (commit %torq-compiler-revision)))
       (file-name (git-file-name name version))
       (sha256 (base32 "1xc4fkxrlf5fkarxg30q0l6kxrs2v0rdjizxikl7w4ki8hbwk5jb"))
       (patches (search-patches "torq-tools-link-order.patch"))))
    (build-system cmake-build-system)
    (arguments
     (list
      #:tests? #f
      #:generator "Ninja"
      #:outputs '("out" "release")
      #:configure-flags
      (list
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
       ;; Python bindings for the cp312 wheels.
       "-DIREE_BUILD_PYTHON_BINDINGS=ON"
       "-DIREE_BUILD_TESTS=OFF"
       "-DIREE_BUILD_SAMPLES=OFF"
       ;; google/benchmark unconditionally adds -pedantic-errors and uses
       ;; __COUNTER__ (a C2y extension clang 22 warns about); silence just
       ;; that warning.
       "-DCMAKE_CXX_FLAGS=-Wno-c2y-extensions"
       ;; No cmodel/simulator: do not build the torq_rt_cm cmodel tool or
       ;; link the (prebuilt) coralnpu-mpact simulator.
       "-DTORQ_ENABLE_SIMULATOR=OFF"
       ;; No AWS FPGA support.
       "-DTORQ_ENABLE_AWS_FPGA=OFF")
      #:phases
      #~(modify-phases %standard-phases
         (replace 'unpack
           (lambda _
             ;; Unpack the source into a writable sibling of the output
             ;; directory (the gnu 'unpack phase would unpack straight
             ;; into the output, bloating it with the 2+ GiB source
             ;; tree).
             (let* ((out (assoc-ref %outputs "out"))
                    (workdir (dirname out)))
               (chdir workdir)
               (delete-file-recursively "src")
               (invoke (string-append (assoc-ref %build-inputs "coreutils")
                                      "/bin/cp")
                       "-a" (assoc-ref %build-inputs "source") "src")
               (chdir "src")
               #t)))
         (replace 'prepare
           (lambda _
             (use-modules (guix build utils))
             (let* ((tp "third_party/iree/third_party")
                    (cp (string-append (assoc-ref %build-inputs "coreutils")
                                       "/bin/cp")))
               ;; Place the non-recursive sub-repo checkouts.
               (for-each
                (lambda (input dir)
                  (delete-file-recursively (string-append tp "/" dir))
                  (mkdir-p (dirname (string-append tp "/" dir)))
                  (invoke cp "-a" (string-append (assoc-ref %build-inputs input)
                                                 "/" input)
                          (string-append tp "/" dir)))
                '("torq-llvm-project" "torq-torch-mlir"
                  "torq-stablehlo" "torq-flatcc" "torq-benchmark"
                  "torq-googletest")
                '("llvm-project" "torch-mlir" "stablehlo"
                  "flatcc" "benchmark" "googletest"))
               ;; Delete the Git-LFS pointer files standing in for the
               ;; prebuilt cmodel and runtimes archives; the runtimes
               ;; archives are rebuilt from source in 'build and the
               ;; cmodel is not used at all (TORQ_ENABLE_SIMULATOR=OFF).
               (delete-file-recursively "third_party/runtimes-prebuilt")
               (mkdir-p "third_party/runtimes-prebuilt")
               (for-each delete-file
                 (find-files "third_party/torq-hw/cm" "libtorq_cm\\.a$"))
               #t)))
         (replace 'configure
           (lambda #:key outputs (configure-flags '()) generator build-type
                           tests? #:allow-other-keys
             (use-modules (guix build utils) (ice-9 rdelim))
             (let* ((workdir (dirname (assoc-ref outputs "out")))
                    (rpath-file (string-append workdir "/store-rpath.txt"))
                    (g++ (string-append (assoc-ref %build-inputs "gcc")
                                        "/bin/g++"))
                    (readelf (string-append (assoc-ref %build-inputs
                                                       "binutils")
                                            "/bin/readelf")))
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
                 (apply configure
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
                                 ;; (non-recursive) source packages
                                 ;; instead of cloning GitHub.
                                 (string-append
                                  "-DFETCHCONTENT_SOURCE_DIR_NANOBIND="
                                  (string-append (assoc-ref %build-inputs
                                                            "torq-nanobind")
                                                 "/torq-nanobind"))
                                 (string-append
                                  "-DFETCHCONTENT_SOURCE_DIR_LIBBACKTRACE_SRC="
                                  (string-append (assoc-ref %build-inputs
                                                            "torq-libbacktrace")
                                                 "/torq-libbacktrace"))))
                        #:generator generator
                        #:build-type build-type
                        #:tests? tests?)))))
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
             (let* ((workdir (dirname (assoc-ref %outputs "out")))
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
             (use-modules (guix build utils) (ice-9 ftw)
                          (ice-9 rdelim) (ice-9 strings))
             (let* ((out (assoc-ref %outputs "out"))
                    (release (assoc-ref %outputs "release"))
                    (workdir (dirname out))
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
                    (python-version
                     (let ((port (open-output-string)))
                       (with-output-to-port port
                         (lambda ()
                           (invoke python3 "-c"
                                   "import sys; print('.'.join(map(str, sys.version_info[:2])))")))
                       (get-output-string port)))
                    (pydir (string-append out "/lib/python"
                                          python-version "/site-packages")))
               (define (python-tree build-dir)
                 (string-append build-dir "/bindings/python"))
               (define (copy-tree src dst)
                 (mkdir-p dst)
                 ;; -rL: torq python files are symlinks into the source
                 ;; tree (they would dangle after the build dir is gone).
                 (invoke cp "-rL" (string-append src "/.") dst))
               (define (elf-patch-rpath file extra)
                 (invoke patchelf "--set-rpath"
                         (string-append "$ORIGIN"
                                        (if extra (string-append ":" extra) "")
                                        ":" store-rpath)
                         file))
               (define (fix-rpaths dirs extra)
                 ;; Rewrite build-tree rpaths on the shared libraries and
                 ;; tools we keep.  $ORIGIN (+ optional sibling lib dir)
                 ;; covers libIREECompiler.so; the probed store rpath
                 ;; covers libstdc++/glibc.  In these directories every
                 ;; extension-less file is an executable and every
                 ;; "*.so" file a shared library (find-files matches the
                 ;; regex against the basename).
                 (for-each
                  (lambda (dir)
                    (when (directory-exists? dir)
                      (for-each (lambda (f) (elf-patch-rpath f extra))
                                (find-files dir
                                            (lambda (file stat)
                                              (let ((b (basename file)))
                                                (or (string-suffix? ".so" b)
                                                    (not (string-contains b ".")))))))))
                  dirs))
               (define (tool-dirs root)
                 (list (string-append root "/iree/compiler/_mlir_libs")
                       (string-append root "/iree/_runtime_libs")
                       (string-append root "/torq/_runtime_libs")
                       (string-append root "/torq/_compiler_libs")))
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
               (invoke cp (string-append src "/requirements.txt") pydir "/")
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
               (invoke cp "-rL" (string-append pydir "/iree") release "/")
               (invoke cp "-rL" (string-append pydir "/torq") release "/")
               (invoke cp (string-append pydir "/requirements.txt") release "/")
               ;; The firmware-side prepare_torq_release.cmake would
               ;; create these; do it here (relative links).
               (for-each
                (lambda (t)
                  (symlink (string-append "../compiler/_mlir_libs/" t)
                           (string-append release "/iree/_runtime_libs/" t)))
                '("iree-compile" "iree-opt" "iree-link" "iree-lld"
                  "torq-compile"))
               ;; --- rpaths: build-tree binaries carry absolute build
               ;; rpaths; rewrite them for the output layouts.
               (fix-rpaths (list (string-append out "/bin")
                                 (string-append out "/lib"))
                           "../lib")
               (fix-rpaths (tool-dirs pydir) #f)
               (fix-rpaths (tool-dirs release) #f)
               #t))))))
    (native-inputs
     (list clang            ; host compiler (release configure_build.sh)
           gcc              ; g++ for the store-rpath probe
           binutils
           coreutils findutils
           linux-libre-headers  ; kernel headers for try_run probes
           python python-pyyaml python-numpy  ; python bindings + PyYAML
                                                  ; for the llvm-libc hdrgen
                                                  ; codegen in the runtimes
                                                  ; sub-builds
           patchelf))
    (inputs (list torq-iree
                  torq-llvm-project
                  torq-torch-mlir
                  torq-stablehlo
                  torq-flatcc
                  torq-benchmark
                  torq-googletest
                  torq-nanobind
                  torq-libbacktrace))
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

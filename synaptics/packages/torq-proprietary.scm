;;; Guix Synaptics --- Synaptics TORQ proprietary (cmodel) packages
;;;
;;; The torq-compiler foss build (see (synaptics packages torq)) excludes
;;; the cmodel/simulator path: the public repo's third_party/torq-hw only
;;; carries Git-LFS pointers for the per-host prebuilt cmodel archives,
;;; and the build runs with -DTORQ_ENABLE_SIMULATOR=OFF.
;;;
;;; The proprietary variant restores that path from source, using the
;;; Synaptics software drop (REV 2584, 2026-11-03) delivered as a local
;;; tarball:
;;;
;;;   torq-hw          the cleaned drop: cmodel sources (cm/{css,nss,top}),
;;;                    the newer ct/ (desc_gen) and rt/ (nested app/sys
;;;                    layout), css_sw/ example, common/reg/{240801,
;;;                    241005,250321}, plus the standalone test-suite
;;;                    project (root CMakeLists.txt).
;;;
;;;   torq-hw-tests    builds that standalone project: the ~110 ct
;;;                    descriptor test executables (linking desc_gen),
;;;                    libtorq_cm.a / libdesc_gen.a from source, and
;;;                    torq_rt_cm (the cmodel runtime simulator).  This is
;;;                    the test suite the cmodel is meant to run.
;;;
;;;   torq-proprietary torq-compiler with the cmodel enabled: the drop's
;;;                    sources are overlaid onto the public
;;;                    third_party/torq-hw tree (keeping the public glue
;;;                    CMakeLists.txt files), and the build is configured
;;;                    with -DTORQ_ENABLE_SIMULATOR=ON and
;;;                    -DCMODEL_SRC_DIR, so the public cm/CMakeLists.txt
;;;                    hook compiles the cmodel from source and the
;;;                    torq_rt_cm tool links it.
;;;
;;; The drop is proprietary (no fetchable URL): its origin uses a file://
;;; URI, which guix interns into the store as-is.  The one binary the
;;; drop carries, rt/sys/aws/x86_64-Linux/libfpga_mgmt*.so (AWS's FPGA
;;; management library), is NOT built against: the only target that links
;;; it (torq_rt_aws) is guarded off by a patch in torq-hw-tests.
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

(define-module (synaptics packages torq-proprietary)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (guix gexp)
  #:use-module (guix download)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix build-system cmake)
  #:use-module (guix build-system trivial)
  #:use-module (gnu packages)
  #:use-module (gnu packages base)
  #:use-module (gnu packages gcc)
  ;; LAST: its un-prefixed search-patch would otherwise be shadowed by
  ;; (gnu packages)' own search-patch (same error message!).
  #:use-module (synaptics packages)
  #:use-module (synaptics packages torq)
  #:export (torq-hw
            torq-hw-origin
            torq-hw-tests
            torq-proprietary))

;; --- The proprietary drop -------------------------------------------------

(define %torq-hw-tarball
  ;; REV 2584, "torq_sw_2024_1212" drop dated 2026-11-03 (5 MB).
  "/home/zacchae/tmp/torq-hw-11-03-2026.tgz")

(define torq-hw-origin
  (origin
    (method url-fetch)
    ;; Proprietary delivery: the drop is not publicly fetchable, so the
    ;; file:// URI interns the local tarball into the store as-is (the
    ;; sha256 records the drop's identity but url-fetch does not verify
    ;; it on the file:// path).
    (uri (string-append "file://" %torq-hw-tarball))
    (file-name "torq-hw-2.3.1.tar.gz")
    (sha256 (base32 "3770x54qxbdbxm88fcg71bxnqqcg7dahvirpbp4ldb24j2x7bdd0"))))

(define-public torq-hw
  (package
    (name "torq-hw")
    (version "2.3.1")
    (source torq-hw-origin)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((src (assoc-ref %build-inputs "source")))
            ;; Extract the drop; the builder work directory ends up as
            ;; <workdir>/torq-hw.
            (invoke "tar" "xzf" src)
            ;; Strip the vendor .git directory and the macOS AppleDouble
            ;; (._*) metadata files.
            (delete-file-recursively "torq-hw/.git")
            (for-each delete-file (find-files "." "^\\._"))
            (copy-recursively "torq-hw" (assoc-ref %outputs "out"))
            #t))))
    (native-inputs (list tar))
    (home-page "https://www.synaptics.com")
    (synopsis "Synaptics TORQ hardware source drop (REV 2584)")
    (description "Cleaned copy of the Synaptics TORQ hardware software
drop REV 2584 (2026-11-03): the NPU cmodel sources (cm/{css,nss,top}),
the ct/ descriptor-generation project and its test examples, the rt/
runtime, css_sw/, and the register specs under common/reg/.  This is
proprietary material delivered as a local tarball; it feeds
torq-hw-tests and the torq-proprietary compiler build.")
    (license (license:non-copyleft "https://www.synaptics.com"))))

;; --- The standalone test-suite build --------------------------------------

(define (elf-file? file)
  "Return true if FILE has the ELF magic."
  (catch 'system-error
    (lambda ()
      (let ((bv (call-with-input-port (open-input-binary file)
                           (lambda (p) (get-bytevector-n p 4)))))
        (and (bytevector? bv)
             (= (bytevector-length bv) 4)
             (=? (bytevector-ref bv 0) 127)
             (=? (bytevector-ref bv 1) 69)    ;"E"
             (=? (bytevector-ref bv 2) 76)    ;"L"
             (=? (bytevector-ref bv 3) 70)))) ;"F"
    (lambda _ #f)))

(define-public torq-hw-tests
  (package
    (name "torq-hw-tests")
    (version "2.3.1")
    (source #f)  ;built from the torq-hw drop (a package input)
    (build-system cmake-build-system)
    (arguments
     (list
      #:tests? #f
      #:generator "Ninja"
      #:phases
      #~(modify-phases %standard-phases
          (replace 'unpack
            (lambda _
              (use-modules (guix build utils))
              (let ((hw (assoc-ref %build-inputs "torq-hw")))
                (mkdir "torq-hw")
                (copy-recursively hw "torq-hw")
                ;; Guard off the torq_rt_aws target, whose only purpose is
                ;; linking the prebuilt AWS fpga_mgmt library (the cmodel
                ;; test path does not need it).
                (invoke "patch" "--force" "--no-backup-if-mismatch"
                        "-p1" "--input"
                        #$(local-file
                           (search-patch "torq-hw-disable-aws-fpga.patch")))
                ;; The cmake 'configure phase takes the current directory
                ;; as the source root.
                (chdir "torq-hw")
                #t)))
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (use-modules (guix build utils))
              (let* ((out (assoc-ref outputs "out"))
                     (build (string-append (getenv "NIX_BUILD_TOP")
                                           "/build")))
                (chdir build)
                (invoke "cmake" "--install" ".")
                (mkdir-p (string-append out "/bin"))
                ;; The vendor's add_torq_exe macro leaves
                ;; install(TARGETS) commented out, so the test
                ;; executables only exist in the build tree (top level);
                ;; collect them.
                (for-each
                 (lambda (exe)
                   (when (elf-file? exe)
                     (invoke "cp" exe (string-append out "/bin/"))))
                 (find-files "."
                             (lambda (file stat)
                               (and (eq? (stat:type stat) 'regular)
                                    ;; top level only
                                    (not (string-contains
                                          (string-drop file 2)
                                          "/"))))))
                #t))))))
    (native-inputs (list torq-hw patch))
    (home-page "https://www.synaptics.com")
    (synopsis "TORQ cmodel test suite (descriptor examples, torq_rt_cm)")
    (description "Builds the standalone test project of the Synaptics
TORQ hardware drop: the ~110 ct/ descriptor test executables (conv2d,
dw, pw, matrixmul, …, each linking the desc_gen library built from
source), the cmodel static library libtorq_cm.a, and torq_rt_cm, the
cmodel-based runtime simulator.  Run an executable from
@file{bin/} to exercise the corresponding NPU operation against the
cmodel.  The AWS-FPGA target (torq_rt_aws) is disabled: it only links
the prebuilt libfpga_mgmt.")
    (license (license:non-copyleft "https://www.synaptics.com"))))

;; --- The proprietary compiler build ----------------------------------------

(define (arguments-delete args keys)
  "Return ARGS, a flat keyword list, with each of KEYS (and its single
value) removed."
  (let loop ((in args)
             (out '())
             (skip? #f))
    (cond
     ((null? in) (reverse out))
     (skip? (loop (cdr in) out #f))
     ((member (car in) keys) (loop (cdr in) out #t))
     (else (loop (cdr in) (cons (car in) out) #f)))))

(define-public torq-proprietary
  (package
    (inherit torq-compiler)
    (name "torq-proprietary")
    (native-inputs
     (append (package-native-inputs torq-compiler)
             ;; (package-native-inputs ...) is already label-labeled, so
             ;; 'sanitize-inputs' leaves the list alone; label ours too.
             `(("torq-hw" ,torq-hw))))
    (arguments
     (let* ((base (package-arguments torq-compiler))
            (base-flags (assoc-ref base #:configure-flags))
            (base-phases (assoc-ref base #:phases)))
       (append
        (arguments-delete base '(#:configure-flags #:phases))
        (list
         #:configure-flags
         #~(let* ((flags (delete "-DTORQ_ENABLE_SIMULATOR=OFF"
                                 #$base-flags))
                  (src (string-append (getenv "NIX_BUILD_TOP")
                                      "/source")))
             (append flags
                     '("-DTORQ_ENABLE_SIMULATOR=ON"
                       ;; The public third_party/torq-hw/cm/CMakeLists.txt
                       ;; hook compiles the cmodel from these sources
                       ;; (placed there by 'prepare-proprietary).
                       (string-append "-DCMODEL_SRC_DIR=" src
                                      "/third_party/torq-hw/cm"))))
         #:phases
         #~(modify-phases #$base-phases
             (add-after 'prepare 'prepare-proprietary
               (lambda _
                 (use-modules (guix build utils))
                 ;; Overlay the proprietary drop (the 'torq-hw' input)
                 ;; onto the public third_party/torq-hw tree.  The
                 ;; public glue CMakeLists.txt files stay: ct/ builds
                 ;; the flat torq_api.c/torq_desc_dump.c, rt/ GLOBs the
                 ;; flat *.c, and cm/ consumes CMODEL_SRC_DIR.
                 (let* ((hw (assoc-ref %build-inputs "torq-hw"))
                        (tp "third_party/torq-hw"))
                   ;; cmodel sources: cm/{css,nss,top} (the hook globs
                   ;; <dir>/{css,nss,top}/src/*.c and includes
                   ;; <dir>/top/inc).
                   (for-each
                    (lambda (d)
                      (invoke "cp" "-a" (string-append hw "/cm/" d)
                              (string-append tp "/cm/")))
                    '("css" "nss" "top"))
                   ;; css_sw: the drop adds CMakeLists.txt and example/
                   ;; (its common/ is byte-identical to the public).
                   (invoke "cp" "-a"
                           (string-append hw "/css_sw/CMakeLists.txt")
                           (string-append tp "/css_sw/"))
                   (invoke "cp" "-a" (string-append hw "/css_sw/example")
                           (string-append tp "/css_sw/"))
                   ;; ct: the newer nested project, plus the flat glue
                   ;; sources refreshed from it (the public headers are
                   ;; identical).
                   (invoke "cp" "-a" (string-append hw "/ct/desc_gen")
                           (string-append tp "/ct/"))
                   (invoke "cp" "-a" (string-append hw "/ct/app")
                           (string-append tp "/ct/"))
                   (invoke "cp" "-f"
                           (string-append hw "/ct/desc_gen/src/torq_api.c")
                           (string-append tp "/ct/"))
                   (invoke "cp" "-f"
                           (string-append hw "/ct/app/common/torq_desc_dump.c")
                           (string-append tp "/ct/"))
                   ;; rt: flat glue sources refreshed from the drop's
                   ;; nested layout (torq_main.c is already present and
                   ;; identical).
                   (for-each
                    (lambda (f)
                      (invoke "cp" "-f"
                              (string-append hw "/rt/app/common/" f)
                              (string-append tp "/rt/")))
                    '("torq_entry.c" "torq_hw.c" "torq_hw.h"
                      "torq_mem_list.c" "torq_mem_list.h" "torq_os.h"))
                   (for-each
                    (lambda (f)
                      (invoke "cp" "-f"
                              (string-append hw "/rt/sys/src/" f)
                              (string-append tp "/rt/")))
                    '("torq_file_io.c" "torq_lram_access.c"
                      "torq_reg_access.c" "torq_sys.c" "torq_xram_access.c"))
                   (for-each
                    (lambda (f)
                      (invoke "cp" "-f"
                              (string-append hw "/rt/sys/inc/" f)
                              (string-append tp "/rt/")))
                    '("torq_file_io.h" "torq_log.h" "torq_lram_access.h"
                      "torq_reg_access.h" "torq_sys.h"
                      "torq_xram_access.h"))
                   ;; Reference material.
                   (invoke "cp" "-a" (string-append hw "/common")
                           (string-append tp "/"))
                   (invoke "cp" "-a" (string-append hw "/doc")
                           (string-append tp "/"))
                   (for-each
                    (lambda (f)
                      (invoke "cp" "-f" (string-append hw "/" f)
                              (string-append tp "/")))
                    '("REV" "README" "README.md" "rename.py"))
                   ;; The Git-LFS pointer cmodel archives are replaced by
                   ;; the source build.
                   (delete-file-recursively
                    (string-append tp "/cm/x86_64-Linux"))
                   (delete-file-recursively
                    (string-append tp "/cm/x86_64-Darwin"))
                   #t))))))))
    (license (list license:asl2.0 (license:non-copyleft "https://www.synaptics.com")))
    (description
     (string-append
      (package-description torq-compiler)
      "  This variant enables the cmodel/simulator path from source: the
Synaptics proprietary hardware drop (torq-hw) is overlaid onto the
public third_party/torq-hw tree and the build is configured with
-TORQ_ENABLE_SIMULATOR=ON and -DCMODEL_SRC_DIR, so the cmodel is
compiled from the drop's cm/ sources and the torq_rt_cm simulator tool
links it."))))

;;; torq-proprietary.scm ends here

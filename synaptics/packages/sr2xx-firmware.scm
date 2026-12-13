;;; Guix Synaptics --- SR2XX APBL bootloader + CM52 (ULP) companion images
;;;
;;; The two firmware images the profiler host-boot flow loads into the
;;; SR257 RDK (Rev C) over SPI.  Neither source is publicly fetchable
;;; yet, so both source definitions point at machine-local file
;;; locations with their identities pinned here (TODO APBL).
;;;
;;; sr2xx-apbl --- the Astra "Proprietary" Boot Loader: the bootloader
;;;   the host tool's download flow loads into the board's ROM before
;;;   handing off to the application.  Source: the srsdk's
;;;   samples/bootflow/apbl/ subtree (a Zephyr application; SPI-slave
;;;   host transport; SPDX Apache-2.0 per its source headers), staged
;;;   as a tarball of the tracked files at commit 4dbaefabb
;;;   (git archive; 2026-12-09).  The unpack phase VERIFIES the
;;;   tarball's sha256 before extracting, so the pin is enforced at
;;;   build time.
;;;
;;; sr2xx-m52 --- the CM52/ULP companion image (the kit's
;;;   ulpcore.subimg.bin).  Built from the Zephyr `shell_module` sample
;;;   (the sr257_rdk sysbuild's APP_M52_SOURCE_DIR default) for board
;;;   sr257_rdk@C/sr257/cm52.  The sample lives in the pinned Synaptics
;;;   Zephyr tarball (4.4.0 @ 684c9e8 + the SR2xx patches); the unpack
;;;   phase VERIFIES the tarball's sha256 before extracting the sample
;;;   member, so the pin is enforced at build time (stronger than a
;;;   file:// origin, which records but does not verify).  The tarball
;;;   is interned via local-file (not a file:// origin) so offloaded
;;;   builds do not depend on the host path existing on the build
;;;   machine.
;;;
;;; PLACEMENT NOTE: these live here (not in the synaptics-guix
;;; channel) because that channel's module union compiles against
;;; guix core only -- cross-channel imports of the (synaptics
;;; packages ...) / (zephyr ...) stack below cannot compile there.
;;; guix-synaptics already hosts the SR2xx firmware stack built from
;;; machine-local sources (zephyr.scm's patched tarball, sr257.scm's
;;; hal/modules, torq-sr2xx.scm's workspace bundle + transitional
;;; CM85 profiler firmware package).
;;;
;;; Build (on a machine with the staged sources; offload-friendly):
;;;   guix time-machine -C <channels with guix-synaptics pointing at
;;;   this worktree, + guix-zephyr + guix pins> -- \
;;;     build sr2xx-apbl sr2xx-m52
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

(define-module (synaptics packages sr2xx-firmware)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)           ; git-predicate
  #:use-module (guix utils)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages base)           ; tar (m52 unpack PATH)
  #:use-module (gnu packages compression)    ; xz (tar -J in the sandbox)
  #:use-module (gnu packages python)         ; python-3 (3.11)
  #:use-module (gnu packages python-xyz)     ; pyyaml jsonschema pyelftools
  #:use-module (gnu packages python-build)   ; python-packaging (moved out of python-xyz in newer guix)
  #:use-module (gnu packages bootloaders)    ; dtc
  #:use-module (synaptics packages zephyr)   ; zephyr-4.4-synaptics
  #:use-module (synaptics packages sr257)    ; hal-synaptics + Zephyr modules
  #:use-module ((synaptics packages torq-sr2xx) #:prefix syna-sr2xx:)
  ;; syna-sr2xx:synaptics-sr2xx-ws provides the SR2xx board/SoC/DTS the
  ;; images build against (same workspace bundle the profiler uses).
  #:use-module (zephyr packages zephyr)      ; zephyr-sdk-1.0.0
  #:use-module (zephyr build-system zephyr)  ; zephyr-build-system
  #:export (sr2xx-apbl
            sr2xx-m52))

;; --- sources (machine-local; identities pinned) ----------------------

(define %apbl-tarball
  ;; HOST-SPECIFIC PATH (the same guix-sources dir zephyr.scm /
  ;; sr257.scm / torq-sr2xx.scm use): the srsdk's APBL application
  ;; subtree at commit 4dbaefabb, tracked files only, staged
  ;; 2026-12-09.  Regenerate with:
  ;;   git -C <srsdk-checkout> archive --format=tar 4dbaefabb \
  ;;       samples/bootflow/apbl | xz > <this file>
  ;; The srsdk is not publicly fetchable yet; once it is, swap this
  ;; for a git-fetch origin of the app subtree.
  "/home/zacchae/.synaptics/zephyr/guix-sources/zephyr-srsdk-sr2xx-apbl-4dbaefabb.tar.xz")

(define %apbl-source
  (local-file %apbl-tarball
              "zephyr-srsdk-sr2xx-apbl-4dbaefabb.tar.xz"))

(define %zephyr-tarball
  ;; HOST-SPECIFIC PATH (the same guix-sources dir guix-synaptics'
  ;; zephyr.scm / sr257.scm / torq-sr2xx.scm use): Zephyr 4.4.0 @
  ;; 684c9e8 with the Synaptics SR2xx patches applied, 98290352 bytes.
  "/home/zacchae/.synaptics/zephyr/guix-sources/zephyr-4.4-684c9e8.tar.xz")

;; --- the packages ----------------------------------------------------

;; The Zephyr-side modules the firmware links against (the superset the
;; profiler uses; all already built for it -- harmless surplus).
(define %firmware-inputs
  (list syna-sr2xx:synaptics-sr2xx-ws
        hal-synaptics
        zephyr-cmsis-6
        zephyr-dhara
        zephyr-fatfs-44
        zephyr-littlefs-44
        zephyr-mbedtls-44
        zephyr-mcuboot-44
        zephyr-zcbor-44))

;; The build-time Python modules Zephyr's scripts import (the profiler
;; package's set; these apps need no torq codegen).
(define %firmware-native-inputs
  (list python-3
        python-pyyaml
        python-jsonschema-3
        python-pyelftools
        python-packaging
        python-pykwalify
        dtc))

(define-public sr2xx-apbl
  (package
    (name "sr2xx-apbl")
    (version "0.1")
    (home-page "https://github.com/syna-synet/profiler")
    (source %apbl-source)
    (build-system zephyr-build-system)
    (arguments
     `(#:configure-flags '("-DBOARD=sr257_rdk@C/sr257/cm85")
       #:bin-name "apbl"
       #:zephyr ,zephyr-4.4-synaptics
       #:sdk ,zephyr-sdk-1.0.0
       ;; #:phases: a PLAIN (unquoted) list in this backquote with a
       ;; self-contained phase proc (the builder cannot see module-level
       ;; definitions -- see the sr2xx-m52 note).  The unpack phase
       ;; verifies the pinned tarball (sha256sum -c; the builder's guile
       ;; has no (ice-9 popen)), then extracts the apbl subtree as the
       ;; app root (the zephyr configure phase takes the cwd as the
       ;; source dir).
       #:phases
       (modify-phases %standard-phases
         (replace 'unpack
           (lambda args
             (let ((get
                    (lambda (k)
                      (let loop ((a args))
                        (cond ((null? a) (error "unpack: missing ~S" k))
                              ((eq? (car a) k) (cadr a))
                              (else (loop (cddr a))))))))
               (let* ((source (get #:source))
                      (expected "726fa0a551a1e64bd3619aacfd16085db5a4600433142af6b3eccec91aa462fa"))
                 (let ((chk (open-output-file "apbl-tarball.sha256")))
                   (display (string-append expected "  " source "\n") chk)
                   (close-port chk))
                 (invoke "sha256sum" "-c" "apbl-tarball.sha256")
                 (invoke "tar" "xJf" source "-C" "." "samples/bootflow/apbl")
                 (chdir "samples/bootflow/apbl"))))))))
    (native-inputs (append %firmware-native-inputs (list tar xz coreutils)))
    (inputs %firmware-inputs)
    (synopsis "SR2XX APBL bootloader (hosttool download flow)")
    (description
     "The Synaptics Astra Boot Loader (APBL) for the SR2xx, built from
the srsdk @file{samples/bootflow/apbl} Zephyr application.  The host
tool's download flow loads it into the board's ROM before handing off
to the profiler application.")
    (license license:asl2.0)))

(define-public sr2xx-m52
  (package
    (name "sr2xx-m52")
    (version "0.1")
    (home-page "https://github.com/syna-synet/profiler")
    (source (local-file %zephyr-tarball "zephyr-4.4-684c9e8.tar.xz"))
    (build-system zephyr-build-system)
    (arguments
     `(#:configure-flags '("-DBOARD=sr257_rdk@C/sr257/cm52")
       #:bin-name "m52"
       #:zephyr ,zephyr-4.4-synaptics
       #:sdk ,zephyr-sdk-1.0.0
       ;; #:phases must be a PLAIN (unquoted) list in this backquote
       ;; (see profiler/guix.scm): the lower writes it into the builder
       ;; verbatim, where it evaluates as builder code.  Phase procs are
       ;; called via (apply proc <flat keyword list>), so extract by
       ;; keyword with a plain lambda (lambda* needs (ice-9 match),
       ;; which the builder does not import); every constant must be an
       ;; inlined literal (module-level defines are not builder-visible).
       #:phases
       (modify-phases %standard-phases
         (replace 'unpack
           (lambda args
             (let ((get
                    (lambda (k)
                      (let loop ((a args))
                        (cond ((null? a) (error "unpack: missing ~S" k))
                              ((eq? (car a) k) (cadr a))
                              (else (loop (cddr a))))))))
               ;; Enforce the pinned tarball identity: local-file
               ;; interning records no hash, so verify it here via
               ;; sha256sum -c (no pipes: the builder's guile does not
               ;; have (ice-9 popen) available).
               (let ((source (get #:source))
                     (expected "6b53238ce202559d30fb3a7d16886adb18c285ae5ef034df3e7bcdfc858c65fb"))
                 (let ((chk (open-output-file "zephyr-tarball.sha256")))
                   (display (string-append expected "  " source "\n") chk)
                   (close-port chk))
                 (invoke "sha256sum" "-c" "zephyr-tarball.sha256")
                 ;; Extract only the shell_module sample member, then
                 ;; build from it as the app root (the zephyr configure
                 ;; phase takes the cwd as the source dir).
                 (invoke "tar" "xJf" source "-C" "."
                         "zephyr/samples/subsys/shell/shell_module")
                 (chdir "zephyr/samples/subsys/shell/shell_module"))))))))
    (native-inputs (append %firmware-native-inputs (list tar xz coreutils)))
    (inputs %firmware-inputs)
    (synopsis "SR2XX CM52 (ULP) companion image")
    (description
     "The CM52/ULP companion image for the SR2xx, built from the Zephyr
shell_module sample (the sr257_rdk sysbuild's APP_M52_SOURCE_DIR
default) for the sr257_rdk@C/sr257/cm52 board.  Packed into the
hosttool kit as ulpcore.subimg.bin.")
    (license license:asl2.0)))

;;; sr2xx-firmware.scm ends here

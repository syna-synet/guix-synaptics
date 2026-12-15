;;; Guix Synaptics --- SL26xx "Astra" (KLAMATH) one-time-boot signal.
;;;
;;; The KLAMATH boards boot via a custom u-boot (SU-Boot, syna_boot).  This
;;; module provides the guix-side TOOLS for the ONE-TIME BOOT signal -- the
;;; grub-reboot / grub2-reboot / grub-editenv equivalent -- so you can
;;; reboot once into a candidate guix system generation and fall back to
;;; the default on the next boot (AGENTS.md [#A.1], A/B-via-shared-store).
;;;
;;; MECHANISM (verified on hardware 2026-12-10):
;;;
;;;   The companion u-boot change (syna_boot.c do_syna_boot) checks the
;;;   =guix_once= env var before booting.  If set, it PREPENDS
;;;   =gnu.load=<guix_once>= to the =bootargs= env (=bootm= turns bootargs
;;;   into the kernel cmdline), then CLEARS =guix_once= +=saveenv= -- a
;;;   one-shot consume with NO automatic boot-success check.  The guix
;;;   initrd reads =gnu.load= via =find-long-option= (FIRST match wins), so
;;;   the override beats the boot container's own default =gnu.load=.  The
;;;   next boot falls back to the default.
;;;
;;;   This mirrors the grub flow:
;;;
;;;     guix system reconfigure new-os.scm --no-bootloader   ; build new-os
;;;     guix system reconfigure old-os.scm                    ; default back
;;;     herd start boot-once /gnu/store/<new-os>-system       ; ONE-TIME boot
;;;     ; one-time boot into new-os; subsequent boots = old-os until a
;;;     ; reconfigure WITHOUT --no-bootloader makes new-os permanent.
;;;
;;;   The =herd start boot-once= action itself lives in the shepherd
;;;   service of (synaptics services boot-once); this module provides the
;;;   aarch64 u-boot env tools it drives.
;;;
;;;   Keeping the candidate is a SEPARATE deliberate =guix system
;;;   reconfigure= without =--no-bootloader= (no boot-success detection --
;;;   the override is purely one-shot).
;;;
;;; This module provides:
;;;
;;;   * =sl26xx-fw-env-tools=
;;;        aarch64 =fw_setenv=/=fw_printenv=, built from the u-boot
;;;        =tools/env= source (guix's =u-boot-tools= is x86_64/i686 only).
;;;        They read/write the KLAMATH u-boot env from the running system
;;;        via =/etc/fw_env.config= (the MMC env at 0x3ff0000 primary /
;;;        0x4ff0000 redundant, size 0x10000 -- the tail of bl_a/bl_b).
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

(define-module (synaptics packages boot-once)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix git-download)
  #:use-module (guix build-system gnu)
  #:use-module (gnu packages bison)
  #:use-module (gnu packages flex)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages commencement)
  #:use-module ((guix build utils) #:select (search-input-directory))
  #:export (sl26xx-fw-env-tools))

;;; Tags/branches in the Synaptics astra (scarthgap) release series --
;;; the same pin as (synaptics packages astra)'s %sl26xx-uboot-source.
(define %sl26xx-release "scarthgap_6.12_v2.4.0")

(define %sl26xx-uboot-source
  (origin
    (method git-fetch)
    (uri (git-reference
           (url "https://github.com/synaptics-astra/boot-u-boot.git")
           (commit %sl26xx-release)))
    (sha256 (base32 "179p7a3xlcgl6agwdvi2r1szq6pqxqjm7yy4wbji14dc1si1lxh2"))))

;;; ----------------------------------------------------------------
;;; fw_setenv / fw_printenv (aarch64), built from u-boot tools/env.
;;; ----------------------------------------------------------------
;;; guix's u-boot-tools (2026.07) is x86_64/i686 only.  The u-boot
;;; tools/env Makefile cross-compiles fw_printenv for the target
;;; (HOSTCC = CC).  We build it with the klamath_suboot defconfig + the
;;; board's aarch64 toolchain.  fw_setenv is the SAME binary (it decides
;;; by argv[0]).
;; Native-vs-cross helper for the env tools: on a native aarch64 board
;; HOSTCC=gcc is the native cc and no CROSS_COMPILE prefix is needed; for
;; cross builds (x86_64 host -> aarch64 target) prepend the aarch64 prefix.
(define %fw-env-native?
  (or (not (%current-target-system))
      (string=? (%current-system) (%current-target-system))))
(define %fw-env-cross-flag
  (if %fw-env-native? '() (list "CROSS_COMPILE=aarch64-linux-gnu-")))

(define-public sl26xx-fw-env-tools
  (package
    (name "sl26xx-fw-env-tools")
    (version "2025.01")
    (source %sl26xx-uboot-source)
    (build-system gnu-build-system)
    (native-inputs
     ;; bison/flex for the kconfig helpers; gcc-toolchain for the host cc.
     ;; (guix's own make-u-boot-package builds these kconfig host tools
     ;; with NO kernel-headers HOSTCFLAGS -- adding -isystem <kernel
     ;; headers>/include makes u-boot's own include/linux/string.h shadow
     ;; the system one and fail on <asm/string.h>, so do NOT add
     ;; linux-libre-headers here.)  The env tools are userspace aarch64
     ;; binaries built with the aarch64 toolchain (HOSTCC=gcc, the board's
     ;; native aarch64 cc when building for the board).
     (list bison flex gcc-toolchain))
    (arguments
     (list
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (delete 'check)
          (replace 'build
            (lambda _
              ;; klamath_suboot defconfig -> .config, then build envtools.
              ;; The env tools are userspace aarch64 binaries.  HOSTCC=gcc
              ;; is the aarch64 cc when building natively for the board;
              ;; CROSS_COMPILE is only needed for cross builds (see
              ;; %fw-env-cross-flag).  Do NOT add kernel-headers HOSTCFLAGS
              ;; -- it shadows u-boot's include/linux/string.h and fails on
              ;; <asm/string.h> (see the native-inputs note above).
              (setenv "ARCH" "arm")
              (setenv "HOSTCC" "gcc")
              (invoke "make" "klamath_suboot_defconfig"
                      #$@%fw-env-cross-flag)
              (invoke "make" "envtools"
                      #$@%fw-env-cross-flag)))
          (replace 'install
            (lambda _
              (let ((bin (string-append #$output "/bin")))
                (mkdir-p bin)
                ;; fw_printenv and fw_setenv are the same binary.
                (copy-file "tools/env/fw_printenv"
                           (string-append bin "/fw_printenv"))
                (copy-file "tools/env/fw_printenv"
                           (string-append bin "/fw_setenv"))
                (chmod (string-append bin "/fw_printenv") #o755)
                (chmod (string-append bin "/fw_setenv") #o755)))))))
    (home-page "https://github.com/synaptics-astra/boot-u-boot")
    (synopsis "aarch64 fw_setenv/fw_printenv for the SL26xx u-boot env")
    (description
     "Read/write the Synaptics KLAMATH boards' u-boot environment from the
running system, for the one-time-boot (@code{guix_once}) signal.  Built
from the u-boot @code{tools/env} source for aarch64 (guix's
@code{u-boot-tools} is x86_64-only).  Uses @file{/etc/fw_env.config}
pointing at the MMC env.")
    (license license:gpl2+)))

;;; boot-once.scm ends here
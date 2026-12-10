;;; Guix Synaptics --- SL26xx "Astra" (KLAMATH) one-time-boot signal.
;;;
;;; The KLAMATH boards boot via a custom u-boot (SU-Boot, syna_boot).  This
;;; module provides the guix-side half of a ONE-TIME BOOT signal -- the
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
;;;     guix-system-boot-once /gnu/store/<new-os>-system     ; ONE-TIME boot
;;;     ; one-time boot into new-os; subsequent boots = old-os until a
;;;     ; reconfigure WITHOUT --no-bootloader makes new-os permanent.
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
;;;   * =sl26xx-boot-once=
;;;        the =guix-system-boot-once= command: =fw_setenv guix_once=
;;;        =<system>/boot= + reboot (the one-time-boot signal).
;;;
;;;   * =boot-once-service-type=
;;;        installs the command + the env tools + =/etc/fw_env.config=.
;;;
;;; GNU Guix is free software; you can redistribute it and/or modify it
;;; under the terms of the GNU General Public License as published by
;;; the Free Software Foundation; either version 3 of the License, or
;;; (at your option) any later version.

(define-module (synaptics packages boot-once)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix git-download)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system trivial)
  #:use-module (guix build-system copy)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages bison)
  #:use-module (gnu packages flex)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages commencement)
  #:use-module (gnu packages tls)
  #:use-module (gnu services)
  #:use-module ((guix build utils) #:select (search-input-directory))
  #:export (sl26xx-fw-env-tools
            sl26xx-boot-once
            boot-once-service-type))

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

;; The guix-system-boot-once script body (the shebang is prepended in the
;; builder).  Carried as a local-file to avoid the gexp multi-line-string
;; pitfall (an inline (display "\...") in a gexp yields an empty script).
(define %boot-once-body
  (local-file "../boot-once/boot-once-body.sh" "boot-once-body.sh"
              #:recursive? #t))

;;; ----------------------------------------------------------------
;;; fw_setenv / fw_printenv (aarch64), built from u-boot tools/env.
;;; ----------------------------------------------------------------
;;; guix's u-boot-tools (2026.07) is x86_64/i686 only.  The u-boot
;;; tools/env Makefile cross-compiles fw_printenv for the target
;;; (HOSTCC = CC).  We build it with the klamath_suboot defconfig + the
;;; board's aarch64 toolchain.  fw_setenv is the SAME binary (it decides
;;; by argv[0]).
(define-public sl26xx-fw-env-tools
  (package
    (name "sl26xx-fw-env-tools")
    (version "2025.01")
    (source %sl26xx-uboot-source)
    (build-system gnu-build-system)
    (native-inputs
     ;; bison/flex for the kconfig helpers; gcc-toolchain for the host cc;
     ;; linux-libre-headers for the kernel headers the kconfig host helpers
     ;; include (linux/limits.h).  The env tools are userspace aarch64
     ;; binaries built with the aarch64 toolchain (HOSTCC=gcc, the board's
     ;; native aarch64 cc when building for the board).
     (list bison flex gcc-toolchain linux-libre-headers))
    (arguments
     (list
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (delete 'check)
          (replace 'build
            (lambda* (#:key inputs #:allow-other-keys)
              ;; klamath_suboot defconfig -> .config, then build envtools.
              ;; The kconfig host helpers need the kernel headers; the env
              ;; tools are userspace aarch64 binaries (HOSTCC=gcc is the
              ;; aarch64 cc when building for the board).
              (setenv "ARCH" "arm")
              (setenv "CROSS_COMPILE" "aarch64-linux-gnu-")
              (setenv "HOSTCC" "gcc")
              (setenv "HOSTCFLAGS"
                      (string-append "-isystem "
                         (search-input-directory inputs "include")))
              (invoke "make" "klamath_suboot_defconfig")
              (invoke "make" "envtools")))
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

;;; ----------------------------------------------------------------
;;; guix-system-boot-once command.
;;; ----------------------------------------------------------------
(define-public sl26xx-boot-once
  (package
    (name "sl26xx-boot-once")
    (version "0.1")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (mkdir-p (string-append #$output "/bin"))
               (let ((script (string-append
                              #$output "/bin/guix-system-boot-once")))
                 (call-with-output-file script
                   (lambda (port)
                     (format port "#!~a~%"
                             #$(file-append bash-minimal "/bin/sh"))
                     (display (call-with-input-file #$%boot-once-body
                                (lambda (p) (get-string-all p)))))
                 (chmod script #o755))))))
    (native-inputs (list bash-minimal))
    (home-page #f)
    (synopsis "One-time boot into a guix system generation (SL26xx)")
    (description
     "Set the u-boot @code{guix_once} env var to boot a candidate guix
system generation exactly once, then fall back to the default on the next
boot (the @code{grub-reboot} equivalent for the SL26xx u-boot).")
    (license license:gpl3+)))

;;; ----------------------------------------------------------------
;;; Service: install the command + env tools + /etc/fw_env.config.
;;; ----------------------------------------------------------------
(define %fw-env-config
  ;; Point fw_setenv/fw_printenv at the KLAMATH u-boot env (MMC:
  ;; /dev/mmcblk0 at 0x3ff0000 primary / 0x4ff0000 redundant, size 0x10000
  ;; -- the tail of bl_a/bl_b).
  (plain-file "fw_env.config"
              (string-append
               "/dev/mmcblk0\t\t0x3ff0000\t\t0x10000\n"
               "/dev/mmcblk0\t\t0x4ff0000\t\t0x10000\n")))

(define (boot-once-profile-packages _)
  (list sl26xx-boot-once sl26xx-fw-env-tools))

(define (boot-once-etc-service _)
  `(("fw_env.config" ,%fw-env-config)))

(define boot-once-service-type
  (service-type
   (name 'sl26xx-boot-once)
   (description
    "Install the SL26xx one-time-boot command (@code{guix-system-boot-once})
and the aarch64 @code{fw_setenv}/@code{fw_printenv} u-boot env tools +
@file{/etc/fw_env.config}, enabling the @code{grub-reboot}-equivalent
one-time-boot signal (AGENTS.md [#A.1]).")
   (default-value #f)
   (extensions
    (list (service-extension profile-service-type boot-once-profile-packages)
          (service-extension etc-service-type boot-once-etc-service)))))
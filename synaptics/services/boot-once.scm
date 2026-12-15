;;; Guix Synaptics --- SL26xx "Astra" (KLAMATH) one-time-boot service.
;;;
;;; The shepherd-service home of the ONE-TIME BOOT signal: the
;;; grub-reboot / grub2-reboot / grub-editenv equivalent for the KLAMATH
;;; boards, invoked like
;;;
;;;   herd start boot-once /gnu/store/<new-os>-system
;;;
;;; MECHANISM (verified on hardware 2026-12-10; see also
;;; (synaptics packages boot-once) and AGENTS.md [#A.1]):
;;;
;;;   The custom u-boot (syna_boot.c do_syna_boot) checks the =guix_once=
;;;   env var before booting.  If set, it PREPENDS =gnu.load=<guix_once>=
;;;   to the =bootargs= env (=bootm= turns bootargs into the kernel
;;;   cmdline), then CLEARS =guix_once= +=saveenv= -- a one-shot consume
;;;   with NO automatic boot-success check.  The guix initrd reads
;;;   =gnu.load= via =find-long-option= (FIRST match wins), so the
;;;   override beats the boot container's own default =gnu.load=.  The
;;;   next boot falls back to the default.
;;;
;;;   The flow mirrors the grub one:
;;;
;;;     guix system reconfigure new-os.scm --no-bootloader   ; build new-os
;;;     guix system reconfigure old-os.scm                    ; default back
;;;     herd start boot-once /gnu/store/<new-os>-system       ; ONE-TIME boot
;;;     ; one-time boot into new-os; subsequent boots = old-os until a
;;;     ; reconfigure WITHOUT --no-bootloader makes new-os permanent.
;;;
;;;   Keeping the candidate is a SEPARATE deliberate =guix system
;;;   reconfigure= without =--no-bootloader= (no boot-success detection --
;;;   the override is purely one-shot).
;;;
;;; This module provides:
;;;
;;;   * =boot-once-service-type=
;;;        a shepherd service named =boot-once= (explicitly started, like
;;;        cow-store) that sets the u-boot =guix_once= env to
;;;        =<system>/boot= via =fw_setenv= (from
;;;        (synaptics packages boot-once)'s =sl26xx-fw-env-tools=),
;;;        syncs, and reboots; plus =/etc/fw_env.config= (etc-service)
;;;        and the env tools in the profile (profile-service).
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

(define-module (synaptics services boot-once)
  #:use-module (guix gexp)
  #:use-module (gnu services)
  #:use-module (gnu services shepherd)
  #:use-module (synaptics packages boot-once)
  #:export (boot-once-service-type))

(define %fw-env-config
  ;; Point fw_setenv/fw_printenv at the KLAMATH u-boot env (MMC:
  ;; /dev/mmcblk0 at 0x3ff0000 primary / 0x4ff0000 redundant, size 0x10000
  ;; -- the tail of bl_a/bl_b).
  (plain-file "fw_env.config"
              (string-append
               "/dev/mmcblk0\t\t0x3ff0000\t\t0x10000\n"
               "/dev/mmcblk0\t\t0x4ff0000\t\t0x10000\n")))

(define (boot-once-shepherd-service _config)
  "Return a list of shepherd services providing the =boot-once= action."
  (let ((fw-setenv
         (file-append sl26xx-fw-env-tools "/bin/fw_setenv")))
    (list
     (shepherd-service
      (provision '(boot-once))
      (documentation
       "One-time boot into a candidate guix system generation (SL26xx).

Start with:  herd start boot-once <system-store-path>

Sets the u-boot guix_once env var to <system>/boot, so the custom
u-boot (syna_boot) prepends gnu.load=<system>/boot to the kernel
cmdline for THIS boot only, then this action syncs and reboots; the
next boot falls back to the default generation.  To KEEP the candidate,
run a separate 'guix system reconfigure' WITHOUT --no-bootloader.")
      ;; Meant to be explicitly started by the user (the cow-store
      ;; pattern): an action service, not a daemon.
      (auto-start? #f)
      (one-shot? #t)
      (requirement '(user-processes))
      (start
       #~(lambda args
           (if (null? args)
               (begin
                 (format (current-error-port)
                         "usage: herd start boot-once <system-store-path>~%")
                 #f)
               (let* ((system (car args))
                      (boot (string-append system "/boot")))
                 (format #t "setting u-boot guix_once=~a (one-time boot)~%"
                         boot)
                 (and (zero? (system* #$fw-setenv "guix_once" boot))
                      ;; Flush the env write to the MMC before resetting.
                      (sync)
                      ;; guix's guile provides a global 'reboot'
                      ;; (RB_AUTOBOOT); same procedure gnu/build/linux-boot
                      ;; uses when the boot program terminates.
                      (reboot))))))))))

(define boot-once-service-type
  (service-type
   (name 'sl26xx-boot-once)
   (description
    "Provide the SL26xx one-time-boot action: @code{herd start boot-once
<system-store-path>} sets the u-boot @code{guix_once} env var to boot a
candidate guix system generation exactly once, then falls back to the
default on the next boot (the @code{grub-reboot} equivalent).  Also
installs the aarch64 @code{fw_setenv}/@code{fw_printenv} u-boot env
tools and @file{/etc/fw_env.config} (AGENTS.md [#A.1]).")
   (default-value #f)
   (extensions
    (list (service-extension shepherd-root-service-type
                             boot-once-shepherd-service)
          (service-extension profile-service-type
                             (const (list sl26xx-fw-env-tools)))
          (service-extension etc-service-type
                             (const `(("fw_env.config" ,%fw-env-config))))))))

;;; boot-once.scm (services) ends here
;;; Guix Synaptics --- Synaptics NCM USB gadget (usb0 networking) for
;;; the SL26xx "Astra" (KLAMATH) boards.
;;;
;;; The Synaptics Yocto build (meta-synaptics) brings up the board's
;;; USB device-mode networking with the `ncm-gadget-conf-configfs`
;;; recipe: a set of configfs shell scripts (MIT) that create an NCM
;;; (Network Control Model) USB gadget -- interface `usb0`, statically
;;; 192.168.137.2/24 against the host's 192.168.137.1 -- and bind it to
;;; the board's USB Device Controller (DWC2 @ f7b00000.usb).
;;;
;;; The scripts are fetched from the meta-synaptics origin (NOT vendored)
;;; and installed from
;;; meta-synaptics/dynamic-layers/openembedded-layer/recipes-devtools/
;;; ncm-gadget/ncm-gadget-conf-configfs/ @ %meta-synaptics-release:
;;;
;;;   ncm-gadget-setup     create the g1 gadget + ncm.usb0 function,
;;;                        link it into configs/c.1, bind the UDC
;;;   gadget-common.sh     shared helpers (detect_serial,
;;;                        find_or_create_gadget, enable_gadget_udc*)
;;;   ncm-gadget-start     bind the UDC with retries (udev trigger)
;;;   ncm-gadget-cleanup   tear the gadget down (service stop)
;;;
;;; The recipe also carries ncm-gadget-dhcp, systemd units and a udev
;;; rule; Guix leaves IP configuration to the usual static-networking/
;;; NetworkManager services and the unit orchestration to the shepherd
;;; service of (synaptics services ncm-gadget), so those are not
;;; packaged.
;;;
;;; The Yocto recipe assumes an FHS layout (/usr/bin) plus a
;;; systemd-mounted configfs.  This module adapts the scripts for Guix
;;; in the build phases: repoint COMMON_SCRIPT at the store, fix the
;;; #!/bin/sh shebang, wrap them with the runtime tools they invoke
;;; (mount, coreutils, awk, grep).  One local fix rides on top of the
;;; origin as a channel patch (ncm-gadget-udc-retry-timeout.patch):
;;; enable_gadget_udc_with_retry re-detects the UDC each iteration and
;;; FAILS on timeout (upstream returns success even when the retries
;;; ran out); the upstream adbd/systemd coordination logic is dropped
;;; (dead on Guix: no adbd, no systemd).
;;;
;;; The shepherd service that runs the scripts (mounts configfs, runs
;;; ncm-gadget-setup at boot, ncm-gadget-cleanup on stop) lives in
;;; (synaptics services ncm-gadget).
;;;
;;; The kernel side is already satisfied by the SL26xx kernel: the
;;; sl261x defconfig builds in CONFIG_USB_DWC2, CONFIG_USB_LIBCOMPOSITE,
;;; CONFIG_USB_CONFIGFS and CONFIG_USB_CONFIGFS_NCM, so no out-of-tree
;;; module is needed.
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

(define-module (synaptics packages ncm-gadget)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix git-download)
  #:use-module (guix build-system copy)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages base)
  #:use-module (gnu packages gawk)
  #:use-module (gnu packages shellutils)
  #:use-module (gnu packages linux)
  #:use-module (synaptics packages)
  #:export (ncm-gadget))

;;; The meta-synaptics release branch the scripts come from -- the same
;;; release series as (synaptics packages astra)'s u-boot/kernel pins.
(define %meta-synaptics-release "scarthgap_6.12_v2.4.0")
(define %meta-synaptics-commit
  "554163e823c71112d851ffaca7a68e55b7c71cca")

;;; ----------------------------------------------------------------
;;; The gadget scripts package.
;;; ----------------------------------------------------------------
(define-public ncm-gadget
  (package
    (name "ncm-gadget")
    (version (git-version "2.4.0" "0" %meta-synaptics-commit))
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/synaptics-astra/meta-synaptics.git")
             (commit %meta-synaptics-commit)))
       (file-name (git-file-name name version))
       (sha256
        (base32 "0i1a5s5vaj5fa63k01r87z0lavd3w0q3zfznkflyi4skb04q3krd"))
       ;; enable_gadget_udc_with_retry timeout fix (see the module
       ;; comment); paths are relative to the checkout root.
       (patches (search-patches "ncm-gadget-udc-retry-timeout.patch"))))
    (build-system copy-build-system)
    (native-inputs (list bash-minimal))
    (inputs (list bash-minimal coreutils findutils gawk grep
                  util-linux kmod))
    (arguments
     (list
      #:install-plan
      ;; The scripts live in the recipe directory, deep in the tree;
      ;; gadget-common.sh keeps its upstream name (the COMMON_SCRIPT
      ;; reference in the scripts is repointed at it below).
      #~(let ((recipe
               "dynamic-layers/openembedded-layer/recipes-devtools/ncm-gadget/ncm-gadget-conf-configfs"))
          (list (list (string-append recipe "/ncm-gadget-setup") "bin/")
                (list (string-append recipe "/gadget-common.sh") "bin/")
                (list (string-append recipe "/ncm-gadget-start") "bin/")
                (list (string-append recipe "/ncm-gadget-cleanup") "bin/")))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'install 'guixify-scripts
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out   (assoc-ref outputs "out"))
                     (bindir (string-append out "/bin"))
                     (bash  (string-append (assoc-ref inputs "bash")
                                           "/bin/sh"))
                     (common (string-append bindir "/gadget-common.sh"))
                     (scripts (list (string-append bindir "/ncm-gadget-setup")
                                    (string-append bindir "/ncm-gadget-start")
                                    (string-append bindir "/ncm-gadget-cleanup"))))
                ;; Point the helper-script reference at the store copy and
                ;; give the scripts a real interpreter (no /bin/sh in Guix).
                (for-each
                 (lambda (s)
                   (substitute* s
                     (("/usr/bin/ncm-gadget-common\\.sh") common)
                     (("^#!/bin/sh") (string-append "#!" bash))))
                 scripts)
                (for-each make-file-writable
                          (cons common scripts))
                (chmod common #o755)
                (for-each (lambda (s) (chmod s #o755)) scripts)))))))
    (home-page "https://github.com/synaptics-astra/meta-synaptics")
    (synopsis "Synaptics NCM USB gadget configuration scripts")
    (description
     "configfs scripts that bring up the Synaptics KLAMATH boards' USB
device-mode networking: an NCM (Network Control Model) gadget exposing
the @code{usb0} interface, bound to the board's DWC2 USB Device
Controller.  Fetched from the meta-synaptics @code{ncm-gadget-conf-
configfs} recipe (MIT) and repointed for the Guix store.")
    (license license:expat)))

;;; ncm-gadget.scm (packages) ends here
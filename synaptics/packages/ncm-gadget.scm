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
;;; Those scripts are vendored here, VERBATIM, from
;;; meta-synaptics/dynamic-layers/openembedded-layer/recipes-devtools/
;;; ncm-gadget/ncm-gadget-conf-configfs/ (scarthgap_6.12_v2.4.0):
;;;
;;;   ncm-gadget-setup     create the g1 gadget + ncm.usb0 function,
;;;                        link it into configs/c.1, bind the UDC
;;;   ncm-gadget-common.sh shared helpers (detect_serial,
;;;                        find_or_create_gadget, enable_gadget_udc*)
;;;                        [vendored from gadget-common.sh]
;;;   ncm-gadget-start     bind the UDC with retries (udev trigger)
;;;   ncm-gadget-cleanup   tear the gadget down (service stop)
;;;
;;; The Yocto recipe is driven by systemd + a udev rule and assumes an
;;; FHS layout (/usr/bin, /etc) plus a systemd-mounted configfs.  This
;;; module adapts the scripts for Guix:
;;;
;;;   * `ncm-gadget'      package: installs the scripts, repoints their
;;;                        COMMON_SCRIPT at the store, fixes the #!/bin/sh
;;;                        shebang, and wraps them with the runtime tools
;;;                        they invoke (mount, coreutils, awk, grep).
;;;
;;; The shepherd service that runs them (mounts configfs, runs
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

(define-module (synaptics packages ncm-gadget)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix build-system copy)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages base)
  #:use-module (gnu packages gawk)
  #:use-module (gnu packages shellutils)
  #:use-module (gnu packages linux)
  #:export (ncm-gadget))

;;; ----------------------------------------------------------------
;;; The gadget scripts package.
;;; ----------------------------------------------------------------
(define-public ncm-gadget
  (package
    (name "ncm-gadget")
    (version "1.0")
    (source
     (local-file "../ncm-gadget" "ncm-gadget"
                 #:recursive? #t
                 #:select? (lambda (file stat) #t)))
    (build-system copy-build-system)
    (native-inputs (list bash-minimal))
    (inputs (list bash-minimal coreutils findutils gawk grep
                  util-linux kmod))
    (arguments
     (list
      #:install-plan
      #~'(("ncm-gadget-setup" "bin/")
          ("ncm-gadget-common.sh" "bin/")
          ("ncm-gadget-start" "bin/")
          ("ncm-gadget-cleanup" "bin/"))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'install 'guixify-scripts
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out   (assoc-ref outputs "out"))
                     (bindir (string-append out "/bin"))
                     (bash  (string-append (assoc-ref inputs "bash")
                                           "/bin/sh"))
                     (common (string-append bindir "/ncm-gadget-common.sh"))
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
Controller.  Vendored verbatim (MIT) from the meta-synaptics
@code{ncm-gadget-conf-configfs} recipe and repointed for the Guix store.")
    (license license:expat)))

;;; ncm-gadget.scm (packages) ends here

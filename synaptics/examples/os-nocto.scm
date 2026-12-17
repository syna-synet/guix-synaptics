;; os-nocto.scm -- guix system definition for nocto (SL2619 RDK #2).
;; SINGLE-FILE (guix system's load* does not share a (load)-ed
;; sub-file's definitions reliably -- learned 2026-12-16).
;;
;; Boot flow (same as xocto, november's proven design):
;;   vendor SU-Boot (bl_b) -> our signed kernel container (boot_b,
;;   sl26xx-boot-image: kernel w/ EMBEDDED guix initrd, genx_v3 signed)
;;   -> initrd mounts / (mmcblk0p13 rootfs_b; /gnu/store lives ON it --
;;   single-rootfs layout, p18 untouched: it is 91% full with user data)
;;   -> hands off to shepherd via gnu.system/gnu.load.
;;
;; The container's baked-in gnu.system is stale (boot-image.scm
;; %system-path); u-boot bootargs are prepended and the initrd takes the
;; FIRST gnu.* match, so set bootargs at the u-boot prompt during the
;; slot-B switch:
;;   setenv bootargs "gnu.system=<SYS> gnu.load=<SYS>/boot"; saveenv
;;
;; Build: this OS is consumed by nocto-emmcimg.scm (same directory),
;; which derives the rootfs tarball via (system-image (os->image os
;; tarball-image-type)) and assembles the eMMCimg as a computed-file.
;; Run from synaptics/examples/:
;;   guix build -L ../.. --target=aarch64-linux-gnu -f nocto-emmcimg.scm
;; It also remains a standalone OS definition:
;;   guix system image -L <guix-synaptics-root> --target=aarch64-linux-gnu \
;;       -t tarball os-nocto.scm
;;
;; Provenance: november's os.scm (board-proven on xocto), adapted.

(use-modules (gnu)
             (guix)
             ((synaptics packages astra)
              #:select (sl26xx-linux-board))
             ((synaptics packages boot-image)
              #:select (sl26xx-boot-image sl26xx-uboot-bootloader))
             ((synaptics services boot-once)
              #:select (boot-once-service-type))
             ((synaptics services ncm-gadget)
              #:select (ncm-gadget-service-type))
             (gnu packages linux)
             (gnu packages bootloaders)
             (gnu packages ssh)
             (gnu packages compression)
             (gnu packages security-token)
             (guix packages)
             (guix utils)
             (guix gexp))
(use-service-modules base networking ssh)

;; Minimal OpenSSH: guix 1.5.0's libcbor builds with tests ON by default;
;; under --target cross the CMocka test-only native-input is unavailable,
;; so rebuild libcbor with tests off and splice it in transitively
;; (november's fix, kept verbatim).
(define openssh-minimal
  (package
    (inherit openssh)
    (name "openssh-minimal")
    (inputs
     (modify-inputs (package-inputs openssh)
       (replace "libfido2"
                (package
                  (inherit libfido2)
                  (inputs
                   (modify-inputs (package-inputs libfido2)
                     (replace "libcbor"
                              (package
                                (inherit libcbor)
                                (arguments
                                 (substitute-keyword-arguments
                                     (package-arguments libcbor)
                                   ((#:configure-flags flags ''())
                                    #~(list "-DBUILD_SHARED_LIBS=ON"))
                                   ((#:tests? tests #t)
                                    #f)))))))))))))

(define %nocto-template
  ;; The full OS record EXCEPT the final bootloader (which needs the boot
  ;; image, which needs this initrd -- the record split breaks the
  ;; evaluation cycle; os-nocto.scm overrides the bootloader field with
  ;; sl26xx-uboot-bootloader).  The placeholder below is never used.
  (operating-system
    (bootloader (bootloader-configuration
                 (bootloader grub-bootloader) ; placeholder, overridden
                 (targets '())))
    (host-name "sl2619-nocto")
    (timezone "UTC")
    (locale "C.UTF-8")

    (kernel sl26xx-linux-board)

    ;; Minimal embedded package set (november's, kept).
    (packages (map specification->package
                   '("bash" "coreutils" "findutils" "grep" "sed"
                     "diffutils" "gawk" "tar" "gzip" "bzip2" "xz"
                     "zstd" "which" "procps" "psmisc" "iproute2"
                     "wget" "less" "nano" "e2fsprogs"
                     "util-linux-with-udev" "shadow" "pciutils"
                     "usbutils" "nss-certs")))

    ;; Vendor defconfig builds mmc/sdhci/ext4/usb/serial in; keep the
    ;; initrd module list empty (november's rationale, kept).
    (initrd-modules '())

    ;; SINGLE rootfs on p13 (rootfs_b): / and /gnu/store together
    ;; (standard guix layout; store = directory on /).  nocto's p18
    ;; (/home) is 91% full with someone's data (kshanmug/) -- NOT
    ;; touched.  Clean consolidated layout is a documented stage-2 task.
    (file-systems
     (cons* (file-system
             (mount-point "/")
             (device "/dev/mmcblk0p16")   ; stage-2 single rootfs (was p13)
             (type "ext4"))
            ;; Drop %immutable-store: in the initrd's STAGED context the
            ;; bind source/target computation shadows the real store
            ;; with the initramfs store (november's fix, kept).
            (delete %immutable-store %base-file-systems)))

    (users
     (list (user-account
            (name "root")
            (comment "superuser")
            (group "root")
            (uid 0)
            (home-directory "/root")
            (shell "/run/current-system/profile/bin/bash")
            ;; password: root   (dev board only!)
            (password "$6$YD4kydZNsyCWsGxT$pAu7mfH9ag.jMUHPFXyEEGVSf3nBuRMkFduZ46WhybSJoO551UByEh0O.VtDj1KIFLK5d8nTvEC/NPQCUZg8L1"))))

    (services
     (modify-services
      (cons* (service agetty-service-type
                     (agetty-configuration
                      (tty "/dev/ttyS0")
                      (baud-rate "115200")
                      (auto-login "root")))
             ;; NCM USB gadget: usb0 up at boot (november's service).
             (service ncm-gadget-service-type)
             ;; SL26XX one-time-boot signal (fw_setenv-based).
             (service boot-once-service-type)
             ;; nocto's dedicated NCM subnet (xocto uses 192.168.137.0/24
             ;; at .137.2; nocto must not collide): host side is
             ;; 192.168.7.1 (profiler enp0s20u1, keepalive daemon).
             (service static-networking-service-type
                      (list (static-networking
                             (addresses (list (network-address
                                               (device "usb0")
                                               (value "192.168.7.2/24")))))))
             ;; SSH (openssh-minimal; root login by password/pubkey).
             (service openssh-service-type
                      (openssh-configuration
                       (openssh openssh-minimal)
                       (permit-root-login #t)
                       (password-authentication? #t)))
             %base-services)
      ;; Authorize the profiler host's NAR signing key (offload/import).
      (guix-service-type config =>
        (guix-configuration
         (inherit config)
         (authorized-keys
          (append
           (list (plain-file
                  "profiler-host-key"
                  "(public-key \n (ecc \n  (curve Ed25519)\n  (q #D41DAE9B58C5AD8D7AAC4964A64C3E138827D3FC2AB471E9245B6149D693DDDC#)\n  )\n )\n"))
           (guix-configuration-authorized-keys config)))))
      ;; Keep udev, drop alsa-utils rules (november's fix: automake test
      ;; suite fails ungrafted in the cross context).
      (udev-service-type config =>
        (udev-configuration
         (inherit config)
         (rules (delete alsa-utils (udev-configuration-rules config)))))))))

;; The guix initrd as a file-like gexp (initrd.cpio.gz).  Depends only on
;; the template's services + file-systems (NOT on the kernel field).
(define %nocto-initrd
  ((operating-system-initrd %nocto-template)
   (operating-system-file-systems %nocto-template)))

;; The signed boot container: kernel (sl26xx-linux-board) with %nocto-initrd
;; EMBEDDED (CONFIG_INITRAMFS_SOURCE -- the u-boot ramdisk path hangs this
;; u-boot), packed + genx_v3-signed (FOSS genx-img-v3, klamath A0 REE dev
;; key).  NOTE: the container's baked-in default cmdline carries a stale
;; gnu.system= (boot-image.scm %system-path, xocto's); the FIRST gnu.*
;; match wins and u-boot bootargs are prepended, so set bootargs at the
;; u-boot prompt (or via the installer's fw_setenv) for the live system.
(define %nocto-boot-image
  (sl26xx-boot-image #:initrd %nocto-initrd))
(operating-system
  (inherit %nocto-template)
  (bootloader (bootloader-configuration
               (bootloader (sl26xx-uboot-bootloader
                            #:container %nocto-boot-image))
               (targets '("/dev/mmcblk0")))))

;;; Guix Synaptics --- Synaptics SL26xx "Astra" Smart Linux packages
;;;
;;; Kernel + bootloader for the SL26XX series (SL2610 "Astra
;;; Machina" / Coralboard developer kit = KLAMATH SoC, A/B eMMC
;;; boot), ported/adapted from the scratch files in
;;; ~/.synaptics/guix/ (which targeted a different board generation,
;;; see below):
;;;
;;;   sl26xx-linux        Custom kernel: Synaptics linux_6_12-main @
;;;                       scarthgap_6.12_v2.4.0 with sl261x_defconfig
;;;                       (the sl2610_emmc_linux_coralboard product's
;;;                       CONFIG_LINUX_DEFCONFIG) and the Synaptics
;;;                       driver repo (linux_6_12-drivers-synaptics @
;;;                       same tag) overlaid into drivers/synaptics
;;;                       (as meta-synaptics does in Yocto).
;;;   sl26xx-linux-base   Same kernel WITHOUT the driver overlay
;;;                       (control build).
;;;   u-boot-klamath_suboot      eMMC SU-Boot (bootcmd=bootmmc; THE OS
;;;                       bootloader, goes to bl_a/bl_b).
;;;   u-boot-klamath_usb_suboot  USB SU-Boot (burn mode via
;;;                       astra-update / usb-boot-tool).
;;;   u-boot-klamath_spi_suboot  SPI SU-Boot (recovery; SD_BOOT jumper).
;;;   drivers-synaptics   The driver tree as an out-of-tree
;;;                       linux-module package against sl26xx-linux.
;;;                       EXPERIMENTAL: the kernel packages above
;;;                       already build these drivers in-tree; this
;;;                       exists for reference / module-only updates.
;;;
;;; All pins match the scarthgap_6.12_v2.4.0 astra release (kernel,
;;; drivers, and u-boot all at v2.4.0 — the u-boot doc notes
;;; "check the release notes to confirm a compatible version of
;;; U-Boot" when updating eMMC images).
;;;
;;; Board note: the scratch files in ~/.synaptics/guix/ targeted
;;; "dolphin" u-boot boards + sl261x_core_defconfig — that SoC/board
;;; combination is a different product (sl2611 uses
;;; sl261x_core_defconfig; the SL2610/SL2619 Coralboard products use
;;; KLAMATH + sl261x_defconfig, per syna-configs/product/
;;; sl2610_emmc_linux_coralboard).  The dolphin builds were
;;; unverified experiments; these klamath packages are what the
;;; SL2610 needs.
;;;
;;; Pinned-guix (6d5255de9) adaptations vs the scratch files:
;;;   * The overlay phase uses `cp -a` on the spliced origin input
;;;     instead of copy-recursively: this guix's (guix build utils)
;;;     does not export copy-recursively (it lives in
;;;     (gnu build linux-modules), which is not among the kernel
;;;     phase's default modules).
;;;   * #:version is pinned to the Synaptics tree's own version:
;;;     the base linux-libre-6.12 here is 6.12.62 while the
;;;     Synaptics tree is newer, so inheriting the base version
;;;     would misname the output.
;;;   * sl26xx-linux is aarch64-only: sl261x_defconfig lives in
;;;     arch/arm64/configs/ of the Synaptics tree.
;;;   * The Synaptics overlay tree uses TRACE_INCLUDE_PATH . trace
;;;     headers (dmabuf heaps, Mali g31, ...).  kbuild only puts the
;;;     per-directory -I$(src)/-I$(obj) on the compile line when
;;;     building OUT of the source tree (scripts/Makefile.lib,
;;;     'ifdef building_out_of_srctree) — the vendor Yocto build is
;;;     out-of-tree (KBUILD_OUTPUT), this guix build is in-tree, so
;;;     the macro-expanded "./<name>.h" include cannot find the header.
;;;     The 'fix-trace-include-dirs phase appends the missing -I to
;;;     the owning Makefiles (the vendor's own -I$(srctree)/... style).
;;;   * U-Boot runs in AArch64 mode: mach-synaptics/Kconfig has
;;;     'select ARM64' for KLAMATH ("quad-core Cortex-A55") — the
;;;     CONFIG_ARM=y line in the defconfigs is overridden by Kconfig
;;;     (u-boot keeps arm64 support under arch/arm/).  So the
;;;     aarch64-linux-gnu triplet is correct.  (Verified the hard way:
;;;     an arm-linux-gnueabihf build dies in global_data.h on
;;;     'register ... asm ("x18"): invalid register name'.)
;;;
;;; Build (from the repo root; commit first — the file:// channel
;;; tracks the committed state of branch sl26xx):
;;;   ./scripts/tm-sl.sh build --target=aarch64-linux-gnu sl26xx-linux
;;;   ./scripts/tm-sl.sh build u-boot-klamath_suboot
;;;
;;; For context, the eMMC image assembly these feed (meta-synaptics
;;; classes/image_synaimg.bbclass + recipes-kernel/linux/
;;; linux-syna.inc):
;;;   bl_a/bl_b   <- u-boot (klamath_suboot) [+ preload_ta if present]
;;;   boot_a/boot_b <- [img_info 0xE11D][genx header (LNXB lz4 kernel
;;;                     + LDTB dtb)][android bootimg v0] signed via
;;;                     sign_image_v4 with the public dev keys
;;;                     (syna-security/keys/chip/klamath/…)
;;;   rootfs_a/rootfs_b <- ext4 (the Guix store)

(define-module (synaptics packages astra)
  #:use-module (gnu)
  #:use-module (gnu packages bootloaders)
  #:use-module (gnu packages linux)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system linux-module)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (ice-9 format)  ; define*
  #:use-module (synaptics packages torq)

  #:export (sl26xx-linux
            sl26xx-linux-board
            sl26xx-linux-board-initrd
            sl26xx-linux-base
            u-boot-klamath_suboot
            u-boot-klamath_usb_suboot
            u-boot-klamath_spi_suboot
            drivers-synaptics
            syna-npu))

;; Tags/branches in the Synaptics astra (scarthgap) release series.
(define %sl26xx-release "scarthgap_6.12_v2.4.0")

;; The current vendor release pins (meta-synaptics conf/syna-versions.conf,
;; which match the torq-compiler scripts/kernel.gitlink + driver.gitlink
;; pins -- the kernel the syna_npu driver is built against, and whose
;; sl2613.dtsi carries the NPU clock-names (core/clk_high/clk_low) and
;; the npu_opp_table OPP table the torq devfreq driver needs).
(define %sl26xx-linux-revision "8745be9bc8b8efe8979dfe04c3a792e7f4c96657")
(define %sl26xx-drivers-revision "09447a3b7a84489e7d3b92aee5017d7b9edecd67")

(define %sl26xx-linux-source
  (origin
    (method git-fetch)
    (uri (git-reference
           (url "https://github.com/synaptics-astra/linux_6_12-main.git")
           (commit %sl26xx-linux-revision)))
    (sha256 (base32 "1q7nsm9bs2bp247fb83z0c6xs0zcnxnh6ag6gmvci8sg4vflcfnq"))))

(define %sl26xx-drivers-source
  (origin
    (method git-fetch)
    (uri (git-reference
           (url "https://github.com/synaptics-astra/linux_6_12-drivers-synaptics.git")
           (commit %sl26xx-drivers-revision)))
    (sha256 (base32 "08n06jl0yhzy0rrzw8d6lrg49hjd0nz0yhrkdhznljmw320pypq5"))))

(define %sl26xx-uboot-source
  (origin
    (method git-fetch)
    (uri (git-reference
           (url "https://github.com/synaptics-astra/boot-u-boot.git")
           (commit %sl26xx-release)))
    ;; NAR hash of the checkout of the tag commit (verified 2026-11-29
    ;; via 'build -S'; computed from a depth-1 checkout minus .git).
    (sha256 (base32 "179p7a3xlcgl6agwdvi2r1szq6pqxqjm7yy4wbji14dc1si1lxh2"))))

(define %sl26xx-kernel-version "6.12.113")  ; Makefile of the Synaptics tree @ 8745be9b (v2.5-era release; the torq-pinned kernel)

(define* (make-sl26xx-linux #:key (name "sl26xx-linux")
                            (defconfig "sl261x_defconfig")
                            (configs '()))
  (let ((base (customize-linux #:name name
                               #:linux linux-libre-6.12
                               #:source %sl26xx-linux-source
                               #:defconfig defconfig
                               #:configs configs)))
    (package
      (inherit base)
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-before 'configure 'dedupe-defconfig
                ;; The vendor defconfig lists CONFIG_SYNAPTICS_INPUT twice
                ;; (once '# ... is not set', once '=y'); guix's
                ;; defconfig->alist rejects any duplicated option name.
                ;; Keep the enabled line and drop the stale commented
                ;; duplicate (kconfig "last wins" semantics, same result).
                (lambda _
                  (define read-line
                    (module-ref (resolve-interface '(ice-9 rdelim))
                                'read-line))
                  (define (name-of line)
                    (let ((s (if (string-contains line "#")
                                 (substring line 2) line)))
                      (if (string-contains s " is not set")
                          (substring s 0 (string-index s #\space))
                          (let ((e (string-index s #\=)))
                            (and e (substring s 0 e))))))
                  (for-each
                   (lambda (file)
                     (let* ((lines (with-input-from-file file
                                     (lambda ()
                                       (let loop ((l (read-line))
                                                  (r '()))
                                         (if (eof-object? l)
                                             (reverse r)
                                             (loop (read-line)
                                                  (cons l r)))))))
                            (enabled (filter-map
                                      (lambda (l)
                                        (and (not (string-contains l "#"))
                                             (name-of l)))
                                      lines))
                            (kept (filter
                                   (lambda (l)
                                     (or (not (string-contains l
                                                               " is not set"))
                                         (not (member (name-of l)
                                                      enabled))))
                                   lines)))
                       (unless (equal? lines kept)
                         (call-with-output-file file
                           (lambda (port)
                             (for-each (lambda (l)
                                         (display l port)
                                         (newline port))
                                       kept)
                           #:exists 'replace)))))
                   (find-files "arch" "_defconfig$")))))))))))

(define-public sl26xx-linux
  (let ((base (make-sl26xx-linux)))
    (package
      (inherit base)
      (version %sl26xx-kernel-version)
      (supported-systems '("aarch64-linux"))
      (synopsis "Synaptics SL26xx (KLAMATH) custom Linux kernel")
      (description
       (string-append
        "Linux kernel for the Synaptics SL26XX Smart Linux devices\n"
        "(SL2610 \"Astra Machina\" developer kit, KLAMATH SoC), from the\n"
        "Synaptics astra scarthgap release ("
        %sl26xx-release
        "):\nlinux_6_12-main, built with sl261x_defconfig (the\n"
        "sl2610_emmc_linux_coralboard product's kernel configuration) and the\n"
        "Synaptics driver tree (linux_6_12-drivers-synaptics) overlaid into\n"
        "drivers/synaptics, as done by meta-synaptics in the Yocto build."))
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'add-synaptics-drivers
                (lambda _
                  (invoke "cp" "-a" #$%sl26xx-drivers-source
                          "drivers/synaptics")
                  ;; cp -a preserves the store's read-only modes;
                  ;; later phases (patch-/bin/pwd, kbuild) write into
                  ;; this tree, so make everything writable.
                  (for-each (lambda (f)
                              (false-if-exception
                               (make-file-writable f)))
                            (find-files "drivers/synaptics"
                                        #:directories? #t))))
              (add-after 'add-synaptics-drivers 'fix-trace-include-dirs
                (lambda _
                  ;; See the header note: in-tree kbuild omits
                  ;; -I$(src)/-I$(obj); the TRACE_INCLUDE_PATH .
                  ;; macro include of "./<name>.h" searches only -I
                  ;; paths.  Append the header's directory to the
                  ;; nearest Makefile up the tree (the one owning the
                  ;; .c files that include it).  The overlay Makefiles
                  ;; are read-only (cp -a from the store), so chmod
                  ;; first.  Idempotent per directory.
                  (let ((cwd (getcwd)))
                    (define (patch-one hdr patched)
                      ;; Patch HDR's owning Makefile; return the updated
                      ;; PATCHED alist.
                      (if (not (= 0 (system* "grep" "-qF"
                                             "#define TRACE_INCLUDE_PATH ."
                                             hdr)))
                          patched
                          ;; find-files returns names relative to the
                          ;; source root (its dir argument is relative;
                          ;; phases run in the source root), so use
                          ;; them directly for the -I line.
                          (let* ((rel (if (string-prefix? "/" hdr)
                                           (string-drop hdr
                                                         (+ 1
                                                          (string-length cwd)))
                                           hdr))
                                 (hdr-dir (dirname rel))
                                 (mk-dir
                                  (let up ((d hdr-dir))
                                    (if (file-exists?
                                         (string-append d "/Makefile"))
                                        d
                                        (let ((p (dirname d)))
                                          (if (string=? p d)
                                              #f
                                              (up p)))))))
                            (if (or (not mk-dir)
                                    (assoc hdr-dir patched))
                                patched
                                (let ((mk (string-append mk-dir "/Makefile")))
                                  (make-file-writable mk)
                                  (let ((port (open-file mk "a")))
                                    (dynamic-wind
                                     (const #t)
                                     (lambda _
                                       (display
                                        (string-append
                                         "\n# guix (in-tree build): kbuild omits -I$(src)/-I$(obj);\n"
                                         "# needed by the TRACE_INCLUDE_PATH . macro include.\n"
                                         "ccflags-y += -I$(srctree)/" hdr-dir "\n")
                                        port))
                                     (lambda _ (close-port port))))
                                  (cons (cons hdr-dir #t) patched))))))
                    (let loop ((files (find-files "drivers/synaptics"
                                                  ".*_trace.*\\.h$"))
                               (patched '()))
                      (if (pair? files)
                          (loop (cdr files)
                                (patch-one (car files) patched))
                          #t))))))))))))

;; Board-enablement kernel config fragments for the SL2619 guix board:
;; Magic SysRq (soft-reset / serial-break recovery, AGENTS.md "obviate
;; hard resets") plus the namespace/cgroup options guix-daemon needs to
;; build derivations in fresh namespaces -- without CONFIG_NAMESPACES the
;; sandbox clone(CLONE_NEWNS|...) fails with "Invalid argument", so the
;; board cannot act as an aarch64 guix build machine.
(define %sl26xx-board-configs
  '("CONFIG_MAGIC_SYSRQ=y"
    "CONFIG_NAMESPACES=y"
    "CONFIG_USER_NS=y"
    "CONFIG_PID_NS=y"
    "CONFIG_NET_NS=y"
    "CONFIG_IPC_NS=y"
    "CONFIG_UTS_NS=y"
    "CONFIG_CGROUPS=y"
    ;; FTDI USB-serial adapter support, built IN (not a module) so the
    ;; adapter is available from first boot.  CONFIG_USB_SERIAL is the
    ;; core FTDI_SIO depends on; set both so the driver is guaranteed
    ;; present regardless of the defconfig's USB_SERIAL state.
    "CONFIG_USB_SERIAL=y"
    "CONFIG_USB_SERIAL_FTDI_SIO=y"
    ;; IOMMU (SMMU-v3) support: the syna_npu driver requires an IOMMU
    ;; domain for DMA mapping (iommu_get_domain_for_dev).  The DT has
    ;; an arm,smmu-v3 node at f7800000 (status okay) and the synpu node
    ;; references it via the iommus property.  Without the driver the
    ;; NPU probe fails after devfreq init with "No default IOMMU domain".
    "CONFIG_IOMMU_SUPPORT=y"
    "CONFIG_ARM_SMMU_V3=y"
    "CONFIG_IOMMU_IO_PGTABLE=y"
    ;; DMA heap support: the Torq NPU runtime allocates model buffers
    ;; from /dev/dma_heap/system (cached) and /dev/dma_heap/system-cust-uncached
    ;; (uncached).  CONFIG_DMABUF_HEAPS_SYSTEM provides the former; the
    ;; Synaptics berlin-heaps driver (DT node syna,berlin-heaps at d00000)
    ;; provides the custom uncached heap.
    "CONFIG_DMABUF_HEAPS=y"
    "CONFIG_DMABUF_HEAPS_SYSTEM=y"
    "CONFIG_DMABUF_HEAPS_CMA=y"
    "CONFIG_SYNAPTICS_DMABUF=y"
    ;; zram: compressed swap for this 2GB / no-swap board, so a memory
    ;; squeeze during builds degrades gracefully instead of OOM-hanging.
    ;; Built in (=y) so the device exists before any service runs; zram
    ;; uses zsmalloc for its backing allocations.
    "CONFIG_ZRAM=y"
    "CONFIG_ZSMALLOC=y"))

;; The kernel the SL2619 guix board actually runs (the board wrapper
;; astra.scm's %astra-linux).  NOTE: this uses sl261x_core_defconfig,
;; whereas the product sl26xx-linux above uses sl261x_defconfig -- the
;; file header notes claim sl261x_defconfig is the SL2610/SL2619
;; Coralboard product config and sl261x_core_defconfig was for the
;; "dolphin"/sl2611 boards.  The board has run sl261x_core_defconfig +
;; these enablement configs successfully; TODO: reconcile which defconfig
;; the SL2619 should use (verify with an on-board build).  Also, unlike
;; sl26xx-linux this omits fix-trace-include-dirs (the board builds fine
;; without it) and uses the cp -a overlay style.
(define-public sl26xx-linux-board
  (let ((base (make-sl26xx-linux #:name "sl26xx-linux-board"
                                 #:defconfig "sl261x_core_defconfig"
                                 #:configs %sl26xx-board-configs)))
    (package
      (inherit base)
      (version %sl26xx-kernel-version)
      (supported-systems '("aarch64-linux"))
      (synopsis "Synaptics SL26xx (KLAMATH) Linux kernel for the guix board")
      (description
       "sl26xx-linux with the SL2619 guix-board enablement config (Magic
SysRq plus the namespaces/cgroups guix-daemon needs for its build
sandbox) and the sl2619 device-tree blobs installed to
/lib/dtbs/synaptics.")
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'add-synaptics-drivers
                (lambda _
                  (invoke "cp" "-a" #$%sl26xx-drivers-source
                          "drivers/synaptics")
                  ;; cp -a preserves the store's read-only modes; later
                  ;; phases write into this tree, so make it writable.
                  (for-each (lambda (f)
                              (false-if-exception
                               (make-file-writable f)))
                            (find-files "drivers/synaptics"
                                        #:directories? #t))))
              (add-after 'install 'install-synaptics-dtbs
                ;; The vendor synaptics/Makefile only lists legacy berlin4ct
                ;; dtbs; kbuild's generic %.dtb: %.dts rule lets us build
                ;; the sl2619 ones explicitly, like yocto does via
                ;; KERNEL_DEVICETREE.
                (lambda* (#:key outputs #:allow-other-keys)
                  (invoke "make" "synaptics/sl2619-rdk.dtb"
                          "synaptics/sl261x-haier-panel-overlay.dtbo"
                          "synaptics/sl261x-ws-1080p-panel-overlay.dtbo"
                          "synaptics/sl261x-ws-panel-overlay.dtbo"
                          "synaptics/sl261x-lt9611-bridge-overlay.dtbo"
                          "synaptics/sl261x-nand-overlay.dtbo")
                  (let ((out (assoc-ref outputs "out"))
                        (dtsdir "arch/arm64/boot/dts/synaptics"))
                    (mkdir-p (string-append out "/lib/dtbs/synaptics"))
                    (for-each
                     (lambda (f)
                       (copy-file (string-append dtsdir "/" f)
                                  (string-append out "/lib/dtbs/synaptics/" f)))
                     (list "sl2619-rdk.dtb"
                           "sl261x-haier-panel-overlay.dtbo"
                           "sl261x-ws-1080p-panel-overlay.dtbo"
                           "sl261x-ws-panel-overlay.dtbo"
                           "sl261x-lt9611-bridge-overlay.dtbo"
                           "sl261x-nand-overlay.dtbo"))))))))))))

;; Kernel variant with the guix initrd EMBEDDED (CONFIG_INITRAMFS_SOURCE).
;; Rationale: this u-boot's android-ramdisk path hangs during the ramdisk
;; copy (boot_ramdisk_high memmove, observed 2026-12-08); the vendor flow
;; embeds an initramfs in the kernel instead, so we do the same.  INITRD
;; is a file-like initrd.cpio.gz -- pass the os's OWN initrd
;; (operating-system-initrd-file), so the embedded initrd tracks os.scm
;; with no hard-coded store path.  Clean DAG: base kernel (sl26xx-linux-
;; board) -> initrd -> this variant; this variant is a distinct derivation
;; from the base kernel, so embedding an initrd that itself needs the base
;; kernel's modules introduces no cycle.
(define* (sl26xx-linux-board-initrd #:key initrd)
  (package
   (inherit sl26xx-linux-board)
   (arguments
    (substitute-keyword-arguments
        (package-arguments sl26xx-linux-board)
      ((#:phases phases)
       #~(modify-phases #$phases
           (add-after 'configure 'embed-guix-initrd
             (lambda* (#:key inputs #:allow-other-keys)
               (invoke "scripts/config" "--set-str"
                       "CONFIG_INITRAMFS_SOURCE" #$initrd)
               (invoke "make" "olddefconfig")))))))))

(define-public sl26xx-linux-base
  (let ((base (make-sl26xx-linux #:name "sl26xx-linux-base")))
    (package
      (inherit base)
      (version %sl26xx-kernel-version)
      (supported-systems '("aarch64-linux"))
      (synopsis "Synaptics SL26xx Linux kernel without the Synaptics drivers")
      (description
       "sl26xx-linux without the drivers/synaptics overlay; useful as
a control build to separate kernel-tree issues from driver issues."))))

(define (sl26xx-u-boot board suffix)
  (let* ((board-name (string-append "klamath_" board))
         (base (make-u-boot-package board-name "aarch64-linux-gnu")))
    (package-with-extra-patches
     (package
      (inherit base)
      (version %sl26xx-release)
      (source %sl26xx-uboot-source)
      (synopsis (string-append
                 "Synaptics U-Boot for the SL26xx (" board " variant)"))
      (description
       (string-append
        "U-Boot for the Synaptics SL26XX Smart Linux devices (KLAMATH
SoC) from the boot-u-boot astra scarthgap release ("
        %sl26xx-release "), " suffix "."))
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'select-coralboard-dtb
                ;; The defconfigs embed klamath-rdk (or myna2-rdk for
                ;; the usb/spi variants) as DEFAULT_DEVICE_TREE; the
                ;; sl2610_emmc_linux_coralboard product builds with
                ;; EXT_DTB=klamath-coralboard instead.  Edit the
                ;; defconfig BEFORE 'configure runs make <board>_defconfig
                ;; (verify-config compares .config against this same
                ;; edited file, so it stays consistent).
                (lambda _
                  (substitute* (string-append "configs/" #$board-name "_defconfig")
                    (("CONFIG_DEFAULT_DEVICE_TREE=\"[^\"]*\"")
                     "CONFIG_DEFAULT_DEVICE_TREE=\"klamath-coralboard\""))))
              (add-after 'unpack 'relax-gcc14
                ;; 2019.10-era code; the vendor SDK builds it with GCC 8.
                ;; GCC 14 promotes several warnings to errors by default
                ;; (implicit function declarations in C11 mode, etc.).
                ;; Append to KBUILD_CFLAGS rather than passing CFLAGS on
                ;; the make command line (which would clobber the base
                ;; flags).
                (lambda _
                  (let ((port (open-file "Makefile" "a")))
                    (dynamic-wind
                      (const #t)
                      (lambda ()
                        (display "\nKBUILD_CFLAGS += -Wno-error=implicit-function-declaration -Wno-error=incompatible-pointer-types -Wno-error=int-conversion\n" port)
                        (display "KBUILD_HOSTCFLAGS += -Wno-error=implicit-function-declaration\n" port))
                      (lambda () (close-port port))))
                  #t)))))))
     ;; guix one-time-boot signal (AGENTS.md [#A.1], the grub-reboot
     ;; equivalent): syna_boot's do_syna_boot honors a `guix_once' u-boot
     ;; env var -- prepend gnu.load=<guix_once> to bootargs for THIS boot
     ;; only, then consume+saveenv (true one-shot).  Also the missing
     ;; <string.h> include in klamath_otp.c.  See CURRENT_STATE.md [#A.1].
     (list (local-file "../patches/syna-boot-guix-once.patch")))))

(define-public u-boot-klamath_suboot
  (sl26xx-u-boot "suboot"
                 "The eMMC SU-Boot variant (bootcmd=bootmmc, A/B boot
via the misc partition): the operating-system bootloader installed in
the bl_a/bl_b eMMC partitions."))

(define-public u-boot-klamath_usb_suboot
  (sl26xx-u-boot "usb_suboot"
                 "The USB SU-Boot variant, used to burn eMMC images
from a USB host (astra-update / usb-boot-tool flow)."))

(define-public u-boot-klamath_spi_suboot
  (sl26xx-u-boot "spi_suboot"
                 "The SPI SU-Boot variant, used for recovery boot from
the internal SPI flash (SD_BOOT jumper attached)."))

(define-public drivers-synaptics
  (package
    (name "drivers-synaptics")
    (version %sl26xx-release)
    (source %sl26xx-drivers-source)
    (build-system linux-module-build-system)
    (arguments (list #:tests? #f
                     #:linux sl26xx-linux))
    (synopsis "Synaptics SL26xx device drivers (out-of-tree modules)")
    (description
     "The linux_6_12-drivers-synaptics tree (NPU, display, and other
SL26xx device drivers) built out-of-tree as loadable modules against
sl26xx-linux.  EXPERIMENTAL: sl26xx-linux already builds these
drivers in-tree, so this package is provided for reference and for
module-only rebuilds.")
    (home-page "https://github.com/synaptics-astra/linux_6_12-drivers-synaptics")
    (license license:gpl2)))  ; GPL-2.0 kernel driver tree (verified: SPDX in the tree Makefile + MODULE_LICENSE("GPL v2") in the sources)

;; --------------------------------------------------------------------------
;; syna-npu: the Synaptics NPU kernel driver (syna_npu.ko)
;;
;; Source: torq-compiler/runtime/torq_hw/hal/SL2610/ (GPL-2.0).
;; We reuse the torq-compiler origin (no second download) and extract
;; just the SL2610 HAL subdirectory via computed-file.
;;
;; The driver creates /dev/torq and matches the DT compatible
;; "syna,npu" (the synpu node in sl2613.dtsi).  The torq runtime
;; (torq-run-module, libdriver_torq_full.a) talks to it through
;; ioctls defined in inc/torq_kernel_uapi.h.
;;
;; Built as a linux-module against sl26xx-linux: the vermagic matches
;; by construction (same kernel package, same defconfig).
;; --------------------------------------------------------------------------

(define-public syna-npu
  (package
    (name "syna-npu")
    (version "2.3.1")  ; matches torq-compiler version
    (source (package-source torq-compiler))
    (build-system linux-module-build-system)
    (arguments
     (list #:tests? #f
           ;; Build against the BOARD kernel (sl261x_core_defconfig
           ;; + board configs + DT blobs) — that's what's running
           ;; on the SL2619 RDK.  vermagic must match.
           #:linux sl26xx-linux-board
           #:phases
           #~(modify-phases %standard-phases
               (add-after 'unpack 'enter-hal-dir
                 (lambda _
                   (chdir "runtime/torq_hw/hal/SL2610")))
               (add-after 'enter-hal-dir 'iommu-domain-fallback
                 (lambda _
                   (invoke "patch" "-p1" "-i"
                           #$(local-file
                              "../patches/syna-npu-iommu-fallback.patch")))))))
    (synopsis "Synaptics NPU kernel driver (syna_npu.ko)")
    (description
     "The Synaptics NPU (Neural Signal Processing Unit) kernel driver
for the SL26xx (KLAMATH) SoC.  Builds @file{syna_npu.ko} from the
Torq compiler's SL2610 HAL source (@file{runtime/torq_hw/hal/SL2610}).

The driver registers a platform device matching the device-tree
compatible @code{syna,npu} (the @file{synpu@f7600000} node), creates
the character device @file{/dev/torq}, and exposes ioctls for network
create/run/stop, LRAM read/write, DMA-buffer binding, and hardware
info.  It manages NPU clock scaling via devfreq and resets.

The Torq userspace runtime (@code{torq-run-module},
@code{libdriver_torq_full.a}) communicates with the NPU through this
driver.  Without it, models fall back to the CPU reference backend.")
    (home-page "https://github.com/synaptics-torq/torq-compiler")
    (license license:gpl2)))  ; GPL-2.0-only (SPDX in Makefile + source headers)

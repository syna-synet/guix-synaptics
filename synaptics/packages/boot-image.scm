;; boot-image.scm — (boot-image) module: reproducible SIGNED vendor
;; images for the SL26XX (KLAMATH) boards, as guix derivations.
;;
;;   sl26xx-boot-image        boot_a/b subimg (kernel container):
;;     lz4 Image -> genimg(LNXB+LDTB) -> mkbootimg(cmdline, base
;;     0x05000000) -> in_extras.py LINUX_KERNEL -> gen_x_secure_image
;;     (genx_v3, klamath/A0/ree public dev keys) -> prepend_image_info.sh
;;   %sl26xx-bootloader-image bl_a/b subimg (SU-Boot u-boot):
;;     u-boot.bin -> in_extras.py BOOT_LOADER_GENX_V3 (dest 0x600000)
;;     -> gen_x_secure_image BOOT_LOADER -> gzip  (NO prepend_image_info
;;     for bl — see sl-handoff/bootstrap/make-emmcimg.sh).
;;
;; The kernel is sl26xx-linux-board-initrd (vendor 6.12 source + synaptics
;; drivers + sl261x_core_defconfig + Magic SysRq + namespaces + DTBs,
;; guix initrd EMBEDDED via CONFIG_INITRAMFS_SOURCE — no u-boot ramdisk:
;; that path hangs this u-boot).
;;
;; Build (from the worktree root; -L tmp/mods so the worktree guix.scm
;; package file does not shadow the (guix) module; -L guix-synaptics for
;; the (synaptics packages astra) u-boot package):
;;   guix build --target=aarch64-linux-gnu -L tmp/mods -L guix-synaptics \
;;       -f tmp/mods/build-boot-image.scm     (boot_a/b kernel container)
;;   guix build --target=aarch64-linux-gnu -L tmp/mods -L guix-synaptics \
;;       -f tmp/mods/build-bootloader.scm     (bl_a/b SU-Boot)
;;
;; NOTE: ECDSA signatures embed a random nonce, so output bytes differ
;; per build; verification is by key, not by digest.
(define-module (synaptics packages boot-image)
  #:use-module (gnu)
  #:use-module (guix packages)
  #:use-module (guix build-system trivial)
  #:use-module (guix build-system gnu)
  #:use-module (guix git-download)
  #:use-module (guix gexp)
  #:use-module (guix utils)
  #:use-module (guix store)
  #:use-module (guix monads)
  #:use-module (gnu system)
  #:use-module ((synaptics packages astra)
                #:select (u-boot-klamath_suboot
                         sl26xx-linux-board-initrd))
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages python)
  #:use-module (gnu packages vim)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages commencement)
  #:use-module (gnu packages tls)
  #:use-module (gnu bootloader)
  #:use-module (gnu bootloader extlinux)
  #:use-module (synaptics packages boot-once)
  #:use-module (synaptics packages genx-img-v3)
  #:use-module (guix records)
  #:export (%syna-build
            %syna-security
            %syna-tools
            %syna-keys
            sl26xx-boot-image
            %sl26xx-bootloader-image
            sl26xx-bootloader
            sl26xx-uboot-bootloader))

;; ------------------------------------------------------- pinned repos
;; syna-build @ the pinned tree verified during board bring-up (the
;; branch tip moves; pinned to the exact commit that built).
(define %syna-build
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/synaptics-astra/build.git")
          (commit "0d16b98bf6b1b0337b37897cf7d45e0d847ae1d4")))
    (file-name (git-file-name "syna-build" "2.4.0"))
    (sha256 (base32
             "02bnivaimxiv13z5cpjir5mgpyjkpndgx3rym75cmca71ns39cgx"))))

;; syna-security: the public klamath dev signing keys.
(define %syna-security
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/synaptics-astra/security.git")
          (commit "4168f1f1f96e2f585ffe9774f62b7fa39dc74372")))
    (file-name (git-file-name "syna-security" "2.4.0"))
    (sha256 (base32
             "12a65kkyryas1fq4vbnd21a73ssi3nhykk6s7hnak9s9rahrhprk"))))

;; ------------------------------------------------------- syna-tools
;; Compiles genimg/mkbootimg from the pinned syna-build sources and
;; stages the runtime pieces (in_extras.py, gen_x_secure_image,
;; prepend_image_info.sh, crc_calc.py, genx_img_v3) under libexec/syna/,
;; mirroring the yocto synasdk-tools-native staging.
(define %syna-tools
  (package
   (name "syna-tools")
   (version "0.1")
   (source %syna-build)
   ;; NOTE: trivial-build-system IGNORES the source; use
   ;; gnu-build-system (unpacked source) with no-op configure/check and
   ;; everything done in the build phase.
   (build-system gnu-build-system)
   (native-inputs (list gcc-toolchain openssl))
   (arguments
    (list #:phases
          #~(modify-phases %standard-phases
              (delete 'configure)
              (delete 'check)
              (delete 'install)
              (replace 'build
                ;; NOTE: gnu-build passes the MERGED %build-inputs as
                ;; `inputs'; the `native-inputs' keyword is never
                ;; populated in this build system.
                (lambda* (#:key inputs outputs #:allow-other-keys)
                  (let ((gcc (string-append
                              (assoc-ref inputs "gcc-toolchain")
                              "/bin/gcc"))
                        (openssl (assoc-ref inputs "openssl"))
                        (out (assoc-ref outputs "out")))
                    (mkdir-p (string-append out "/bin"))
                    (mkdir-p (string-append out "/libexec/syna"))
                    ;; genimg: plain C, no deps
                    (invoke gcc "-O2" "-o"
                            (string-append out "/bin/genimg")
                            "tools/src/executables/genimg/genimg.c")
                    ;; mkbootimg: needs openssl (sha)
                    (invoke gcc "-O2"
                            (string-append "-I" openssl "/include")
                            "-o" (string-append out "/bin/mkbootimg")
                            "tools/src/executables/mkbootimg/mkbootimg.c"
                            (string-append "-L" openssl "/lib")
                            "-lcrypto")
                    ;; runtime pieces (scripts + closed signer ELF)
                    (for-each
                     (lambda (f)
                       (copy-file (string-append "tools/bin/" f)
                                  (string-append out "/libexec/syna/"
                                                 f)))
                     '("in_extras.py" "gen_x_secure_image"
                       "prepend_image_info.sh" "crc_calc.py"))
                    (copy-file
                     "tools/lib/sec_tools/bin/genx_img_v3"
                     (string-append out "/libexec/syna/genx_img_v3"))
                    (chmod (string-append out "/libexec/syna/genx_img_v3")
                           #o755)))))))
   (home-page #f)
   (synopsis "Synaptics Astra image tools (genimg/mkbootimg + signers)")
   (description
    "Built from the pinned syna-build sources; stages the vendor signing
scripts and closed genx_img_v3 ELF.")
   (license #f)))

;; ------------------------------------------------------- syna-keys
;; The public klamath A0 dev keys (security repo), installed under
;; keys/chip/klamath/A0/....
(define %syna-keys
  (package
   (name "syna-keys")
   (version "0.1")
   (source %syna-security)
   ;; NOTE: trivial-build-system IGNORES the source; we need the repo
   ;; unpacked, so use gnu-build-system with no-op configure/build and
   ;; a copy-recursively install.
   (build-system gnu-build-system)
   (arguments
    (list #:phases
          #~(modify-phases %standard-phases
              (delete 'configure)
              (delete 'check)
              (replace 'build (lambda _ #t))
              (replace 'install
                (lambda* (#:key outputs #:allow-other-keys)
                  (let ((out (assoc-ref outputs "out")))
                    (mkdir-p out)
                    (copy-recursively "keys" (string-append out "/keys"))
                    #t))))))
   (home-page #f)
   (synopsis "Synaptics klamath public dev signing keys")
   (description "Public klamath A0 development keys from the syna-security repo (genx_v3 signing).")
   (license #f)))

;; ------------------------------------------------------- cmdline
;; The kernel cmdline.  fsck.mode=skip avoids the initrd e2fsck path
;; (which OOM'd under the static guile); gnu.system/gnu.load point at
;; the guix system derivation the initrd hands off to.
;; TODO: %system-path is a stale, hard-coded system store path baked into
;; the boot container's default cmdline.  The bootloader installer
;; fw_setenv's the *current* gnu.system/gnu.load into the u-boot bootargs
;; env (prepended, first-match-wins by the initrd), so this default is
;; overridden at boot -- but it should be made dynamic (or dropped) so the
;; channel package carries no board-specific store path.
(define %system-path
  "/gnu/store/scpvkl3f0jjd9wcl4in628cxxjw8iwd8-system")

(define %cmdline
  (string-append "net.ifnames=0 console=ttyS0,115200 rootwait "
                 "rootfstype=ext4 sysrq_always_enabled fsck.mode=skip"
                 " gnu.system=" %system-path
                 " gnu.load=" %system-path "/boot"))

;; ------------------------------------------------------- boot image
(define* (sl26xx-boot-image #:key initrd)
  (package
   (name "sl26xx-boot-image")
   (version "0.1")
   (source #f)
   (build-system trivial-build-system)
   (arguments
    (list #:modules '((guix build utils)
                      (srfi srfi-1)
                      (srfi srfi-26))
          #:builder
          #~(begin
              (use-modules (guix build utils)
                           (srfi srfi-1)
                           (srfi srfi-26))

              (define out #$output)
              (define kernel (assoc-ref %build-inputs "sl26xx-linux-board"))
              (define tools (assoc-ref %build-inputs "syna-tools"))
              (define keys
                (string-append (assoc-ref %build-inputs "syna-keys")
                               "/keys/chip/klamath/A0"))
              (define genx (assoc-ref %build-inputs "genx-img-v3"))
              (define lz4 (assoc-ref %build-inputs "lz4"))
              (define py (assoc-ref %build-inputs "python-wrapper"))
              (define bash-bin (assoc-ref %build-inputs "bash"))
              (define coreutils (assoc-ref %build-inputs "coreutils"))
              (define xxd (assoc-ref %build-inputs "xxd"))

              (setenv "PATH"
                      (string-append lz4 "/bin:" py "/bin:"
                                     bash-bin "/bin:" coreutils "/bin:"
                                     xxd "/bin:" (getenv "PATH")))

              (mkdir-p out)
              (chdir out)

              ;; 1. lz4-compress the kernel Image
              (invoke (string-append lz4 "/bin/lz4") "-9" "-f"
                      (string-append kernel "/Image") "image.lz4")

              ;; 2. GENX container: LNXB + LDTB.
              ;; NOTE: genimg writes its "<input>.filler" files NEXT TO
              ;; THE INPUT FILES; the kernel store output is read-only,
              ;; so copy the dtb (and the lz4 blob) into the build dir
              ;; first -- otherwise the blob comes out truncated.
              (copy-file (string-append kernel
                           "/lib/dtbs/synaptics/sl2619-rdk.dtb")
                         "sl2619-rdk.dtb")
              (invoke (string-append tools "/bin/genimg")
                      "-n" "boot" "-V" "0" "-v" "0"
                      "-i" "LNXB" "-d" "image.lz4"
                      "-i" "LDTB" "-d" "sl2619-rdk.dtb"
                      "-o" "genx-blob.bin")

              ;; 3. android boot image (initrd EMBEDDED in kernel; no
              ;; ramdisk slot -- that path hangs this u-boot)
              (invoke (string-append tools "/bin/mkbootimg")
                      "--kernel" "genx-blob.bin"
                      "--cmdline" #$%cmdline
                      "--base" "0x05000000"
                      "-o" "raw.bin")

              ;; 4. extras blob for the TEE verifier
              (invoke (string-append py "/bin/python")
                      (string-append tools "/libexec/syna/in_extras.py")
                      "LINUX_KERNEL" "in_linux_kernel.bin"
                      "0x00000001")

              ;; 5. sign with the FOSS GENX v3 signer (genx-img-v3, ECDSA
              ;; P-521).  This replaces the closed x86-64 genx_img_v3 ELF
              ;; and the gen_x_secure_image orchestrator with tango's
              ;; pure-Python reimplementation, which runs natively on
              ;; aarch64 -- so the whole container build is FOSS and
              ;; board-native (no host-x86_64 loader shim, no host glibc).
              ;; The signature is accepted by the board's TEE (verified
              ;; 2026-12-11).  key_type=ree -> the klamath A0 REE dev key.
              (invoke (string-append genx "/bin/genx_img_v3")
                      "--noenc" "-t" "LINUX"
                      "-n" (string-append keys
                           "/generic/ree/K1_C.EC521.priv.pem")
                      "-s" "0x0" "-r" "0x0"
                      "-x" "in_linux_kernel.bin"
                      "-l" "0x0"
                      "-i" "raw.bin"
                      "-o" "signed.bin")

              ;; 6. prepend the 0xE11D img_info header -> boot.subimg
              (invoke (string-append bash-bin "/bin/bash")
                      (string-append tools
                         "/libexec/syna/prepend_image_info.sh")
                      "signed.bin"
                      (string-append out "/boot.subimg")))))
   ;; Cross-build note: everything the BUILDER INVOKES must be a host
   ;; (x86_64) binary => native-inputs under --target=aarch64-linux-gnu.
   ;; Only data (the aarch64 kernel Image/DTBs, the keys) goes in
   ;; regular inputs.
   (inputs
    (list (sl26xx-linux-board-initrd #:initrd initrd)  ; kernel w/ embedded initrd
          %syna-keys))            ; signing keys (data)
   (native-inputs
    (list %syna-tools             ; genimg/mkbootimg/in_extras/prepend
          lz4
          python-wrapper
          genx-img-v3             ; FOSS GENX v3 signer (aarch64-native)
          bash
          coreutils
          xxd))
   (home-page #f)
   (synopsis "Signed guix boot image for SL26XX (KLAMATH)")
   (description
    "Reproducible boot_a/b subimg: vendor-signed GENX container around
the guix-built kernel with embedded guix initrd.")
   (license #f)))

;; ------------------------------------------------------- bootloader image
;; The bl_a/b SU-Boot partition carries the GENX-signed u-boot
;; (BOOT_LOADER image type, load dest 0x600000 per the TEE mr_config).
;; Built from the guix u-boot-klamath_suboot output (libexec/u-boot.bin).
;; NO prepend_image_info for bl (unlike boot) -- see make-emmcimg.sh.
(define-public %sl26xx-bootloader-image
  (package
   (name "sl26xx-bootloader-image")
   (version "0.1")
   (source #f)
   (build-system trivial-build-system)
   (arguments
    (list #:modules '((guix build utils)
                      (srfi srfi-1)
                      (srfi srfi-26))
          #:builder
          #~(begin
              (use-modules (guix build utils)
                           (srfi srfi-1)
                           (srfi srfi-26))

              (define out #$output)
              (define uboot (assoc-ref %build-inputs "u-boot-klamath-suboot"))
              (define tools (assoc-ref %build-inputs "syna-tools"))
              (define keys
                (string-append (assoc-ref %build-inputs "syna-keys")
                               "/keys/chip/klamath/A0"))
              (define glibc (assoc-ref %build-inputs "glibc"))
              (define py (assoc-ref %build-inputs "python-wrapper"))
              (define bash-bin (assoc-ref %build-inputs "bash"))
              (define coreutils (assoc-ref %build-inputs "coreutils"))
              (define gzip-bin (assoc-ref %build-inputs "gzip"))

              (setenv "PATH"
                      (string-append py "/bin:" bash-bin "/bin:"
                                     coreutils "/bin:"
                                     gzip-bin "/bin:" (getenv "PATH")))

              (mkdir-p out)
              (chdir out)

              ;; 1. the raw u-boot binary (SU-Boot, eMMC variant)
              (copy-file (string-append uboot "/libexec/u-boot.bin")
                         "uboot_raw.bin")

              ;; 2. extras blob for the TEE verifier (BOOT_LOADER type,
              ;;    load dest 0x600000 from the klamath mr_config)
              (invoke (string-append py "/bin/python")
                      (string-append tools "/libexec/syna/in_extras.py")
                      "BOOT_LOADER_GENX_V3" "in_bl_extras.bin"
                      "0x00000000" "0x00000000"
                      "0x00600000" "0x00600000")

              ;; 3. genx_img_v3 is a closed x86-64 ELF needing /lib64;
              ;;    run it through the store glibc loader via a shim.
              (mkdir-p "wrap")
              (call-with-output-file "wrap/genx_img_v3"
                (lambda (port)
                  (display (string-append "#!" bash-bin "/bin/bash\n")
                           port)
                  (display "exec " port)
                  (display (string-append
                            glibc "/lib/ld-linux-x86-64.so.2") port)
                  (display " --library-path " port)
                  (display (string-append glibc "/lib") port)
                  (display " " port)
                  (display (string-append
                            tools "/libexec/syna/genx_img_v3") port)
                  (display " \"$@\"\n" port)))
              (chmod "wrap/genx_img_v3" #o755)
              (setenv "PATH"
                      (string-append (getcwd) "/wrap:" (getenv "PATH")))

              ;; 4. sign with the public klamath dev keys (genx_v3,
              ;;    BOOT_LOADER image type)
              (invoke (string-append py "/bin/python")
                      (string-append tools
                         "/libexec/syna/gen_x_secure_image")
                      "--chip-name=klamath" "--chip-rev=A0"
                      "--img_type=BOOT_LOADER" "--key_type=ree"
                      "--length=0x0" "--extras=in_bl_extras.bin"
                      (string-append "--workdir-security-tools="
                                     (getcwd) "/wrap")
                      (string-append "--workdir-security-keys=" keys)
                      "--tool-version=genx_v3"
                      "--in_payload=uboot_raw.bin"
                      "--out_store=bl_en.bin")

              ;; 5. keep the uncompressed bl.subimg (for dd-to-partition)
              ;; and the gzipped bl.subimg.gz (the flashable image).
              (call-with-output-file (string-append out "/bl.subimg")
                (lambda (out-port)
                  (call-with-input-file "bl_en.bin"
                    (lambda (in-port)
                      (dump-port in-port out-port)))))
              (invoke (string-append gzip-bin "/bin/gzip") "-9"
                      "bl_en.bin")
              (rename-file "bl_en.bin.gz"
                           (string-append out "/bl.subimg.gz")))))
   ;; The u-boot binary + keys + signer scripts are DATA (aarch64 u-boot,
   ;; keys); the signer ELFs/python/glibc are HOST tools => native-inputs.
   (inputs
    (list u-boot-klamath_suboot   ; the SU-Boot u-boot (data)
          %syna-keys))            ; signing keys (data)
   (native-inputs
    (list %syna-tools             ; in_extras/gen_x_secure_image (host)
          python-wrapper
          glibc                   ; host x86_64 glibc for the loader shim
          bash
          coreutils
          gzip))
   (home-page #f)
   (synopsis "Signed guix SU-Boot bootloader image for SL26XX (KLAMATH)")
   (description
    "Reproducible bl_a/b subimg: vendor-signed GENX BOOT_LOADER container
around the guix-built u-boot-klamath_suboot.")
   (license #f)))


;; ------------------------------------------------------- guix bootloader
;; sl26xx-bootloader: a package carrying the signed bl.subimg so a
;; <bootloader> can reference it.  sl26xx-uboot-bootloader: the guix
;; bootloader object whose INSTALLER writes bl.subimg to the bl_a/bl_b
;; eMMC partitions on `guix system reconfigure' (the self-hosting goal:
;; the bootloader becomes reconfigure-updatable).
;;
;; WARNING: the installer writes the LIVE bootloader partitions
;; (bl_a=/dev/mmcblk0p7, bl_b=/dev/mmcblk0p9 on KLAMATH).  A bad write
;; bricks the board (the ROM/SM loads bl after secure-boot verify).
;; It writes BOTH slots so the A/B bootctrl failsafe still has a good
;; image; still, treat reconfigure-on-board as a deliberate act.
;; INTERIM (see CURRENT_STATE.md / AGENTS.md [#C]): the closed genx_img_v3
;; signer is x86-64-only, so bl.subimg was built on the x86_64 host (from
;; the guix u-boot-klamath_suboot package + syna-boot-guix-once.patch; its
;; u-boot binary is verified to boot on bl_b) and imported into the board
;; store.  local-file re-stores it as a declared dependency of the
;; bootloader package (a plain store-path string would be invisible to the
;; build sandbox).
(define %imported-bl-subimg
  (local-file "/gnu/november/bl-current.subimg"
              "bl.subimg"))

(define* (sl26xx-bootloader #:key container)
  (package
   (name "sl26xx-bootloader")
   (version "0.1")
   (source #f)
   (build-system trivial-build-system)
   (arguments
    (list #:modules '((guix build utils))
          #:builder
          #~(begin
              (use-modules (guix build utils))
              (mkdir-p #$output)
              (copy-file #$%imported-bl-subimg
                         (string-append #$output "/bl.subimg"))
              ;; The os kernel-container (boot.subimg); the installer
              ;; flashes it to the INACTIVE boot slot (A/B failover).
              (copy-file #$(file-append container "/boot.subimg")
                         (string-append #$output "/boot.subimg")))))
   (inputs (list container))
   (home-page #f)
   (synopsis "Signed SL26XX SU-Boot bootloader image (bl.subimg)")
   (description
    "Carries the vendor-signed GENX bl.subimg so the guix bootloader
object can install it to bl_a/bl_b on reconfigure.")
   (license #f)))

(define sl26xx-install-bootloader
  ;; A G-EXPRESSION of the installer procedure: guix splices the
  ;; installer into the install-bootloader program via #$, so it must be
  ;; a gexp (see (gnu bootloader grub)'s make-grub-efi-installer, which
  ;; returns #~(lambda ...)).  A plain procedure raises "invalid
  ;; G-expression input".
  #~(lambda (bootloader device target)
      ;; Write the signed bl.subimg carried by BOOTLOADER to the bl_a/bl_b
      ;; eMMC partitions of DEVICE (e.g. /dev/mmcblk0).  KLAMATH layout:
      ;; bl_a = <device>p7, bl_b = <device>p9.  Both slots are written so
      ;; the A/B bootctrl keeps a good failsafe image.
      (let ((bl (string-append bootloader "/bl.subimg")))
        (format #t "installing SL26XX bootloader (~a) to bl_a/bl_b of ~a~%"
                bl device)
        (copy-file bl (string-append device "p7"))
        (copy-file bl (string-append device "p9"))
        ;; make sure the kernel re-reads the partition table / revalidates
        (catch #t
          (lambda () (system* "blockdev" "--rereadpt" device))
          (lambda args #t))
        ;; Flash the os kernel-container (boot.subimg, carried in the
        ;; bootloader package) to the INACTIVE boot slot -- A/B: leave the
        ;; running system's container untouched.  The active slot is the
        ;; one whose rootfs is mounted at / (rootfs_a=p12 -> slot a,
        ;; rootfs_b=p13 -> slot b; u-boot+kernel share the bootctrl flag);
        ;; write the OTHER boot slot (boot_a=p10, boot_b=p11).
        (let ((boot-img (string-append bootloader "/boot.subimg")))
          (let ((inactive
                 (catch #t
                   (lambda ()
                     (with-input-from-file "/proc/mounts"
                       (lambda ()
                         (let lp ((line (read-line)))
                           (cond
                             ((eof-object? line) #f)
                             ((and (string-contains line
                                                    (string-append device "p13"))
                                   (string-contains line " / "))
                              "p10")  ; active b -> inactive boot_a
                             ((and (string-contains line
                                                    (string-append device "p12"))
                                   (string-contains line " / "))
                              "p11")  ; active a -> inactive boot_b
                             (else (lp (read-line))))))))
                   (lambda args #f))))
            (if (and inactive (file-exists? boot-img))
                (begin
                  (format #t "installing SL26XX kernel container to ~a of ~a~%"
                          inactive device)
                  (copy-file boot-img (string-append device inactive)))
                (format (current-error-port)
                        "warning: cannot determine inactive A/B boot slot; "
                        "skipping kernel-container flash~%"))))
        ;; Make THIS system the default boot: the bootcfg file (installed
        ;; by install-boot-config just before this runs) holds the boot
        ;; menu-entry's kernel arguments, one per line; feed the gnu.*
        ;; lines to fw_setenv as the new u-boot bootargs default.  The
        ;; bootargs env is prepended before the boot container's own
        ;; cmdline and the guix initrd's find-long-option takes the FIRST
        ;; match, so these override the container's stale gnu.* defaults.
        ;; AGENTS.md [B]: reconfigure must not need a manual fw_setenv.
        (let ((cfg (string-append target "/boot/sl26xx-bootcfg")))
          (when (file-exists? cfg)
            (let ((gnu '()))
              (with-input-from-file cfg
                (lambda ()
                  ;; read-line/get-line are unbound in the generated
                  ;; install-bootloader program; assemble each line from
                  ;; read-char (core guile, always available) instead.
                  (let ((port (current-input-port)))
                    (let loop ((line '()))
                      (let ((c (read-char port)))
                        (cond
                          ((eof-object? c)
                           (when (pair? line)
                             (let ((l (list->string (reverse line))))
                               (when (and (> (string-length l) 4)
                                          (string=? "gnu."
                                                    (substring l 0 4)))
                                 (set! gnu (cons l gnu))))))
                          ((char=? c #\newline)
                           (let ((l (list->string (reverse line))))
                             (when (and (> (string-length l) 4)
                                        (string=? "gnu."
                                                  (substring l 0 4)))
                               (set! gnu (cons l gnu))))
                           (loop '()))
                          (else
                           (loop (cons c line)))))))))
              (set! gnu (reverse gnu))
              (when (pair? gnu)
                (format #t "updating u-boot bootargs default: ~a~%" gnu)
                (system* #$(file-append sl26xx-fw-env-tools "/bin/fw_setenv")
                         "bootargs"
                         (apply string-append
                                (map (lambda (l) (string-append l " "))
                                     gnu)))))))
        #t)))

(define* (sl26xx-uboot-bootloader #:key container)
  (bootloader
   (name 'sl26xx-uboot)
   (package (sl26xx-bootloader #:container container))
   (installer sl26xx-install-bootloader)
   ;; SU-Boot reads its boot config from the android boot container /
   ;; u-boot env, not an extlinux.conf -- BUT guix 1.5.0's
   ;; install-bootloader-program unconditionally calls install-boot-config,
   ;; which string-appends mount-point + bootcfg-file; a #f
   ;; configuration-file crashes it.  So give it a real (harmless) path:
   ;; the bootcfg placeholder below gets installed there on reconfigure.
   (configuration-file "/boot/sl26xx-bootcfg")
   ;; `guix system reconfigure' (and init) ALWAYS lower the bootcfg as a
   ;; GC root (bugs.gnu.org/21068), even with --no-bootloader.  A
   ;; generator returning #f crashes lower-object (struct-vtable on #f),
   ;; and a #~(plain-file ...) gexp is an invalid gexp input, so follow
   ;; the extlinux idiom: return a computed-file placeholder.  The
   ;; installer ignores it (it writes bl.subimg to bl_a/bl_b).
   (configuration-file-generator
    (lambda* args
      ;; Write the boot menu-entry's kernel arguments (one per line) into
      ;; the bootcfg file.  The gnu.system=/gnu.load= entries are gexps
      ;; that lower to the NEW system's store paths; the installer reads
      ;; them back from the installed file and updates the u-boot
      ;; bootargs env accordingly, so `guix system reconfigure' (without
      ;; --no-bootloader) makes the new generation the default boot --
      ;; no manual fw_setenv step (AGENTS.md [B]).
      (let* ((entries (cadr args))
             (entry (and (pair? entries) (car entries)))
             (boot-args (and entry (menu-entry-linux-arguments entry))))
        (computed-file "sl26xx-bootcfg"
          #~(begin
              (call-with-output-file #$output
                (lambda (port)
                  (for-each (lambda (arg) (display arg port) (newline port))
                            (list #$@boot-args)))))
          #:options '(#:local-build? #t
                      #:substitutable? #f)))))))

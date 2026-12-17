;; nocto-emmcimg.scm -- build nocto's eMMCimg (the vendor U-Boot
;; usb2emmc/tftp2emmc flash directory) as a computed-file.
;;
;; This is an EXAMPLE (synaptics/examples/, "for now"): it is NOT a
;; package (no bin/ lib/), it is a (computed-file ...) that constructs a
;; directory from a gexp.
;;
;; FOSS-ONLY (guix-synaptics): no vendored blobs and no (local-file) of
;; blobs here.  The builder is parameterized on BLOBS (an alist of
;; OUT-NAME . <gexp>); this FOSS instantiation passes none.  The
;; non-derivable blobs (vendor key/sysmgr/tzk; board fastlogo/devinfo/
;; misc backups) live in synaptics-guix, packaged from "source git"
;; (origins) -- never (local-file) -- and managed later.
;;
;; Everything renderable from source is DERIVED (no local-file):
;;   rootfs         (system-image (os->image os tarball-image-type))
;;                  -- guix's own tarball-image machinery (a computed-file)
;;   boot container %nocto-boot-image (the sl26xx-boot-image package,
;;                  FOSS genx-img-v3-signed; from os-nocto.scm)
;;   emmc_part_list / emmc_image_list
;;                  generated from the layout below (plain scheme data)
;;
;; Layout: stage-2 clean single-rootfs.  The ROM/SPK-verified boot chain
;; (key/tzk/sysmgr/bl), boot containers, fastlogo, devinfo, misc and mfg
;; data keep their vendor offsets; rootfs_a+rootfs_b+home collapse into
;; one maximized "rootfs_a" (30171 MiB; u-boot looks rootfs_a/b up BY
;; NAME, and a missing rootfs_b only omits the harmless root= cmdline,
;; which the guix initrd ignores).  rootfs_a stops 1 MiB short of the
;; eMMC end to leave the backup GPT.
;;
;; Run (from synaptics/examples/):
;;   native (on aarch64):
;;     guix build -L ../.. -f nocto-emmcimg.scm
;;   cross (from x86_64):
;;     GUIX_TARGET_SYSTEM=aarch64-linux-gnu \
;;       guix build -L ../.. --target=aarch64-linux-gnu -f nocto-emmcimg.scm
;;   GUIX_TARGET_SYSTEM feeds the file-load-time system-image call;
;;   --target sets the lowering target for the boot-container ref.

(use-modules (gnu)
             (guix gexp)
             (guix modules)         ; source-module-closure
             (guix utils)           ; %current-target-system
             (gnu image)            ; os->image
             (gnu system image)     ; tarball-image-type, system-image
             (gnu packages base)    ; tar, coreutils
             (gnu packages compression) ; gzip
             (gnu packages linux))  ; e2fsprogs (mkfs.ext4)

;; The nocto OS.  (load) returns os-nocto.scm's last form (the
;; <operating-system>) and also brings its top-level definitions into
;; scope -- notably %nocto-boot-image (the signed boot container) and
;; %nocto-initrd.
(define %os (load "os-nocto.scm"))

;; --------------------------------------------------------------- layout
;; (name start-MiB size-MiB); the first entry's start is honoured, the
;; rest are contiguous.  Sizes in MiB.
(define %nocto-layout
  '(("factory_setting" 16 16)
    ("key_a"      0  1)
    ("tzk_a"      0  7)
    ("key_b"      0  1)
    ("tzk_b"      0  7)
    ("sysmgr_a"   0  2)
    ("bl_a"       0  14)
    ("sysmgr_b"   0  2)
    ("bl_b"       0  14)
    ("boot_a"     0  32)
    ("boot_b"     0  32)
    ("fastlogo_a" 0  16)
    ("fastlogo_b" 0  16)
    ("devinfo"    0  2)
    ("misc"       0  2)
    ("rootfs_a"   0  30171)))

;; ----------------------------------------------------------- generators
;; emmc_part_list text.  Vendor byte-format (matches u-boot's
;; parse_part_and_gen_gpt): "#GPT" header, then name padded to 20
;; columns + ",start<TAB>,size<TAB>,<16 spaces>" per partition.
(define (emmc-part-list-text layout)
  (define (pad s n)
    (let loop ((s s))
      (if (>= (string-length s) n) s (loop (string-append s " ")))))
  (string-append
   "#GPT\n"
   (string-concatenate
    (map (lambda (e)
           (string-append (pad (car e) 20) ","
                          (number->string (cadr e)) "\t,"
                          (number->string (caddr e)) "\t,                \n"))
         layout))))

;; emmc_image_list text: "file,partition\n" per entry (partition = sdN,
;; N = 1-based partition index; plus "erase,sdN"/"format,sdN" ops).
(define (emmc-image-list-text entries)
  ;; the vendor's file has no trailing newline; keep that byte-faithful.
  (let ((lines (map (lambda (e) (string-append (car e) "," (cdr e)))
                    entries)))
    (let loop ((ls lines) (acc ""))
      (cond ((null? ls) acc)
            ((null? (cdr ls)) (string-append acc (car ls)))
            (else (loop (cdr ls) (string-append acc (car ls) "\n")))))))

;; FOSS-only image_list: the two boot containers (boot_a=sd10,
;; boot_b=sd11) + the single rootfs (rootfs_a=sd16).  The blob partitions
;; keep their on-device contents; synaptics-guix adds their entries via
;; nocto-emmcimg's #:blobs when it supplies them.
(define %nocto-foss-image-entries
  '(("boot.subimg.gz"   . "sd10")
    ("boot.subimg.gz"   . "sd11")
    ("rootfs.subimg.gz" . "sd16")))

;; Content size (MiB) of the rootfs ext4 image.  The partition is 30171
;; MiB; a one-shot post-boot `resize2fs /dev/mmcblk0p16` fills it.  This
;; keeps the build's peak disk small (a full 30G image would need a 30G
;; transient file).
(define %nocto-rootfs-mib 3072)

;; -------------------------------------------------------------- rootfs
;; Derived from the OS via guix's tarball-image machinery (a
;; computed-file tarball of the root filesystem + store closure).
;;
;; system-image reads the cross target from the %current-target-system
;; fluid AT CALL TIME.  Under `guix build --target=X -f', the scheme
;; FILE is evaluated in the host context where that fluid is #f, so we
;; feed it the target ourselves via GUIX_TARGET_SYSTEM (set for the
;; cross build; unset natively, where #f means "host" -- already correct
;; on an aarch64 host).
(define %nocto-target (getenv "GUIX_TARGET_SYSTEM"))
;; <image>'s volatile-root? defaults to #t; a volatile root is an
;; overlayfs (ro lower + rw upper), which drags in the overlay kernel
;; module the sl26xx kernel does not build (-> "kernel module not
;; found overlay" in linux-modules).  nocto wants a PERSISTENT root on
;; eMMC anyway, so disable it.
(define %nocto-rootfs
  (parameterize ((%current-target-system %nocto-target))
    (system-image (image (inherit (os->image %os
                                     #:type tarball-image-type))
                  (volatile-root? #f)))))

;; -------------------------------------------------------------- builder
;; Assemble the eMMCimg directory.  BLOBS: alist of
;; (out-name . (<gexp> . "sdN")) -- each is copied verbatim into the
;; output AND appended to emmc_image_list so usb2emmc writes it to sdN;
;; '() for the FOSS-only build.
(define* (nocto-emmcimg #:key (blobs '()))
  (define part-text (emmc-part-list-text %nocto-layout))
  (define img-text
    (emmc-image-list-text
     (append %nocto-foss-image-entries
             (map (lambda (b) (cons (car b) (cddr b))) blobs))))
  (define blob-copies
    (map (lambda (b)
           (let ((name (car b)) (src (cadr b)))
             #~(copy-file #$src #$name)))
         blobs))
  (computed-file
   "eMMCimg"
   (with-imported-modules (source-module-closure '((guix build utils)))
     #~(begin
         (use-modules (guix build utils))
       (define out #$output)
       (mkdir-p out)
       (chdir out)

       ;; Build tools EXECUTE on the build host, so reference their
       ;; NATIVE builds (#+ / ungexp-native) -- not the target (#$).
       ;; Under a cross build (--target=aarch64) these must be host
       ;; (x86_64) binaries; natively they are the host arch anyway.
       (define gzip-bin  #+(file-append gzip "/bin/gzip"))
       (define tar-bin   #+(file-append tar "/bin/tar"))
       (define coreutils #+(file-append coreutils "/bin"))
       (define e2fsprogs #+(file-append e2fsprogs "/sbin/mkfs.ext4"))

       ;; tar -z shells out to gzip via PATH; expose the host bin dirs
       ;; so those children (and truncate/chmod by name) resolve.
       (setenv "PATH"
               (string-append #+(file-append gzip "/bin") ":"
                              #+(file-append tar "/bin") ":"
                              coreutils ":"
                              (or (getenv "PATH") "")))

       ;; the two list files
       (call-with-output-file "emmc_part_list"
         (lambda (p) (display #$part-text p)))
       (call-with-output-file "emmc_image_list"
         (lambda (p) (display #$img-text p)))

       ;; boot container -> boot.subimg.gz (gzip renames in place)
       (copy-file #$(file-append %nocto-boot-image "/boot.subimg")
                  "boot.subimg")
       (invoke gzip-bin "-9" "boot.subimg")

       ;; rootfs: extract -> content-sized ext4 -> gzip
       (mkdir-p "stage")
       (invoke tar-bin "xzf"
               #$%nocto-rootfs "-C" "stage")
       (invoke (string-append coreutils "/truncate") "-s"
               (number->string (* #$%nocto-rootfs-mib 1024 1024))
               "rootfs.img")
       (invoke e2fsprogs "-q" "-F" "-L" "guixroot" "-d" "stage"
               "rootfs.img")
       (invoke gzip-bin "-9" "rootfs.img")
       (rename-file "rootfs.img.gz" "rootfs.subimg.gz")
       ;; stage was only mkfs -d's source tree; tar made it read-only
       (invoke (string-append coreutils "/chmod") "-R" "u+w" "stage")
       (delete-file-recursively "stage")

       ;; blobs (none for the FOSS-only build)
       #$@blob-copies))))

;; ------------------------------------------------------- instantiation
;; FOSS-only: no blobs.  synaptics-guix will pass the vendor/board blobs.
(nocto-emmcimg #:blobs '())
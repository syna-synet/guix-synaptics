;;; Guix Synaptics --- Synaptics SR2xx (Astra) packages
;;;
;;; Packages for building Zephyr firmware for the Synaptics SR257 RDK
;;; (SR200 "Astra" family) using the Synaptics Zephyr SDK
;;; (zephyr_srsdk_sr2xx) and the Synaptics HAL SDK (srsdk-iot-sr22x).
;;;
;;; The Synaptics repositories are private; they are therefore fetched
;;; from local tarballs (see SOURCES below) produced from working-tree
;;; snapshots of the west workspace checkouts.  The public Zephyr
;;; modules are pinned to the revisions used by the Zephyr v4.4.0
;;; manifest.  The Zephyr base is the Synaptics-patched 4.4 of
;;; (synaptics packages zephyr); the generic build machinery comes
;;; from the guix-zephyr channel.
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

(define-module (synaptics packages sr257)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (srfi srfi-13)
  #:use-module (guix utils)
  #:use-module (guix download)
  #:use-module (guix git-download)
  #:use-module (guix build-system copy)
  #:use-module (gnu packages)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages python-build)
  #:use-module (gnu packages bootloaders)
  #:use-module (synaptics packages)
  #:use-module (synaptics packages zephyr)
  #:use-module (zephyr packages zephyr)
  #:use-module (zephyr build-system zephyr)
  #:use-module (zephyr build-system zephyr-module)
  #:export (synaptics-sr2xx
            hal-synaptics
            zephyr-cmsis-6
            zephyr-dhara
            zephyr-fatfs-44
            zephyr-littlefs-44
            zephyr-mbedtls-44
            zephyr-mcuboot-44
            zephyr-zcbor-44
            zephyr-shell-module-sr257-rdk-cm85))

;; The Synaptics sources are private, so they are fetched from local
;; tarballs of the west workspace checkouts.  Reproduce them with:
;;
;;   tar -C zephyr_srsdk_sr2xx --exclude=.git --sort=name \
;;       --owner=0 --group=0 --numeric-owner -cf - . | xz > \
;;       zephyr-srsdk-sr2xx-<short-sha>.tar.xz
;;   tar -C srsdk-iot-sr22x --exclude=.git --sort=name \
;;       --owner=0 --group=0 --numeric-owner -cf - . | xz > \
;;       srsdk-iot-sr22x-<short-sha>.tar.xz
;;
;; (The srsdk-iot-sr22x working tree must have its git-lfs files
;; materialized, `git lfs pull`.)
(define %sources-dir
  "/home/zacchae/.synaptics/zephyr/guix-sources")

(define %sr2xx-commit  "5411b3d4e") ; zephyr_srsdk_sr2xx (main)
(define %sr22x-commit  "bd34ea5c")  ; srsdk-iot-sr22x (main)

;; The Synaptics Zephyr SDK manifest repository.  This is a Zephyr module
;; (zephyr/module.yml with board_root/soc_root/dts_root) providing the
;; 'sr257_rdk' board target, the SoC definitions, the DTS files, and the
;; MODULE_EXT_ROOT glue (modules/modules.cmake) that wires up the other
;; Synaptics modules.
(define-public synaptics-sr2xx
  (package
    (name "synaptics-sr2xx")
    (version %sr2xx-commit)
    (home-page "https://www.synaptics.com")
    ;; Local files are imported to the store verbatim (no origin wrapper:
    ;; in this Guix, `url-fetch' is an alias for `url-fetch*', which does
    ;; not handle <local-file> records).  sha256 of the staged tarball
    ;; (recorded 2026-12-09; local-file interning is content-addressed,
    ;; so a changed tarball yields a new store path and a rebuild):
    ;; d5a113f53be6799354ab218e24c7be6076474ed9bcf705b3e17c3ac49832afb8
    (source (local-file
             (string-append %sources-dir "/zephyr-srsdk-sr2xx-5411b3d4e.tar.xz")))
    (build-system zephyr-module-build-system)
    (arguments
     '(#:workspace-path "/synaptics"))
    (synopsis "Synaptics SR2xx Zephyr SDK (boards, SoC, DTS)")
    (description "The Synaptics Zephyr SDK for the SR200 (Astra) family.
Provides the @code{sr257_rdk} board target, the @code{sr257} SoC,
device tree sources, and the module glue that integrates the Synaptics
HAL SDK into the Zephyr build.")
    (license license:asl2.0)))

;; The Synaptics HAL SDK (srsdk-iot-sr22x).  A Zephyr module that
;; delegates its CMake/Kconfig integration to the glue in the
;; 'synaptics' manifest repository (see synaptics/modules/modules.cmake).
(define-public hal-synaptics
  (package
    (name "hal-synaptics")
    (version %sr22x-commit)
    (home-page "https://www.synaptics.com")
    ;; sha256 of the staged tarball (recorded 2026-12-09; content-addressed
    ;; local-file interning -- see the synaptics-sr2xx source comment):
    ;; 988b9c1763cefeb1bf66c8de455daeee9ff3fb1e7d3b87480be05fefef98a9b8
    (source (local-file
             (string-append %sources-dir "/srsdk-iot-sr22x-bd34ea5c.tar.xz")))
    (build-system zephyr-module-build-system)
    (arguments
     '(#:workspace-path "/astra_sr/sr22x"))
    (synopsis "Synaptics HAL SDK for the SR2xx family")
    (description "Synaptics hardware abstraction layer (drivers, SoC
support) for the SR2xx Astra family, used by the Zephyr board targets in
the @code{synaptics-sr2xx} SDK.")
    (license license:asl2.0)))

;; --- Public Zephyr modules, pinned to the Zephyr v4.4.0 revisions -----

(define-public zephyr-cmsis-6
  (let ((commit "30a859f44ef8ab4dc8f84b03ed586fd16ccf9d74"))
    (package
      (name "zephyr-cmsis-6")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://arm-software.github.io/CMSIS_6")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/ARM-software/CMSIS_6")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "16nz1kqjknwv397hda20vjccaw23h5ka8k76kihfz9kl4chs2dwx"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/hal/cmsis_6"))
      (synopsis "Zephyr module for the ARM CMSIS 6 HAL")
      (description "Common Microcontroller Software Interface Standard
(CMSIS) 6, the ARM HAL used by Zephyr 4.x Cortex-M targets.")
      (license license:asl2.0))))

(define-public zephyr-dhara
  (let ((commit "6f163ca05e174b168b4d148160b50eeaeeb561fc"))
    (package
      (name "zephyr-dhara")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/dhara")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/dhara")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "0qjrqa6ivj90cfylmrp5nx7fv707wx3xd8qwgadrx8kxnn2plri5"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/lib/dhara"))
      (synopsis "Wear-levelling library for Zephyr")
      (description "DHARA is a wear-levelling library for NOR/NAND flash
used by the Zephyr filesystem drivers.")
      (license license:expat))))

(define-public zephyr-fatfs-44
  (let ((commit "f4ead3bf4a6dab3a07d7b5f5315795c073db568d"))
    (package
      (name "zephyr-fatfs")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/fatfs")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/fatfs")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "1jw96c354j6wh13zlxnah4k8za974jqq1ci6xm7bd0sccsnhpd8k"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/fs/fatfs"))
      (synopsis "FAT filesystem for Zephyr (4.4 pin)")
      (description "The FatFs FAT filesystem driver for Zephyr, pinned
to the revision used by the Zephyr v4.4.0 manifest.")
      (license (license:non-copyleft
                "http://elm-chan.org/fsw/ff/doc/appnote.html#license")))))

(define-public zephyr-littlefs-44
  (let ((commit "8f5ca347843363882619d8f96c00d8dbd88a8e79"))
    (package
      (name "zephyr-littlefs")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/littlefs")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/littlefs")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "0221fqirzfbhq3rn31jjk32zn7q2vbfsgqyp78ckvpq4c6kdzr9j"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/fs/littlefs"))
      (synopsis "littlefs filesystem for Zephyr (4.4 pin)")
      (description "The littlefs filesystem driver for Zephyr, pinned to
the revision used by the Zephyr v4.4.0 manifest.")
      (license license:bsd-3))))

(define-public zephyr-mbedtls-44
  (let ((commit "a3e190fe44c78d1ba67f55979e1257328cc7d0d8"))
    (package
      (name "zephyr-mbedtls")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/mbedtls")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/mbedtls")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "0xn1ynf6d579vqddqhr43yxvsa1k0i2vjizlgigc0hd11ff6w12g"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/crypto/mbedtls"))
      (synopsis "Mbed TLS for Zephyr (4.4 pin)")
      (description "Mbed TLS cryptography library for Zephyr, pinned to
the revision used by the Zephyr v4.4.0 manifest.")
      (license license:asl2.0))))

(define-public zephyr-mcuboot-44
  (let ((commit "ee39e2d694bd827ffd1bebbce2f571a9154e6ec2"))
    (package
      (name "zephyr-mcuboot")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/mcuboot")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/mcuboot")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "1rhx2lh2haapd48fjl2hp0xivc314v3842xf9xqkpvmn8xp7nmj2"))
         (patches
          (search-patches "synaptics/mcuboot-flash_map_syna.patch"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/bootloader/mcuboot"))
      (synopsis "MCUboot bootloader for Zephyr (4.4 pin)")
      (description "MCUboot, the secure bootloader for Zephyr, pinned to
the revision used by the Zephyr v4.4.0 manifest.")
      (license license:asl2.0))))

(define-public zephyr-zcbor-44
  (let ((commit "9164bd18dcd88ff9d9ef98279501fc1093571017"))
    (package
      (name "zephyr-zcbor")
      (version (git-version "0.0" "4.4" commit))
      (home-page "https://github.com/zephyrproject-rtos/zcbor")
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/zephyrproject-rtos/zcbor")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "1nqzmq38kzxddasv35x2jfagksxvxadyz9zicrn71jzilph14n6s"))))
      (build-system zephyr-module-build-system)
      (arguments
       '(#:workspace-path "/modules/lib/zcbor"))
      (synopsis "CBOR encoding/decoding for Zephyr (4.4 pin)")
      (description "zcbor, a CBOR encoder/decoder for Zephyr, pinned to
the revision used by the Zephyr v4.4.0 manifest.")
      (license license:bsd-2))))

;; --- Firmware ----------------------------------------------------------

;; The stock Zephyr shell sample, built for the CM85 core of the
;; SR257 RDK.  This is the first proof-of-concept image produced by the
;; Guix (non-west) build flow.
(define-public zephyr-shell-module-sr257-rdk-cm85
  (package
    (name "zephyr-shell-module-sr257-rdk-cm85")
    (version (package-version zephyr-4.4-synaptics))
    (home-page "https://zephyrproject.org")
    (source (file-append (package-source zephyr-4.4-synaptics)
                         "/samples/subsys/shell/shell_module"))
    (build-system zephyr-build-system)
    (arguments
     `(#:configure-flags '("-DBOARD=sr257_rdk/sr257/cm85")
       #:bin-name "shell-module"
       #:zephyr ,zephyr-4.4-synaptics
       #:sdk ,zephyr-sdk-1.0.0))
    ;; Zephyr's build scripts import python modules at configure time;
    ;; the firmware builder sets PYTHONPATH from these inputs (the
    ;; bare interpreter has none).
    (native-inputs (list python-3
                         python-pyyaml
                         ;; jsonschema 3.2: the last release before the
                         ;; rpds-py C-extension dependency, so it runs on
                         ;; the default Python without ABI mismatches
                         python-jsonschema-3
                         python-pyelftools
                         python-packaging
                         python-pykwalify
                         dtc))
    (inputs (list synaptics-sr2xx
                  hal-synaptics
                  zephyr-cmsis-6
                  zephyr-dhara
                  zephyr-fatfs-44
                  zephyr-littlefs-44
                  zephyr-mbedtls-44
                  zephyr-mcuboot-44
                  zephyr-zcbor-44))
    (synopsis "Zephyr shell module for the Synaptics SR257 RDK (CM85)")
    (description "Builds the Zephyr @code{shell_module} sample for the
@code{sr257_rdk/sr257/cm85} board target using the Synaptics SR2xx SDK
and the Zephyr SDK 1.0.0 arm-zephyr-eabi toolchain.")
    (license license:apsl2)))

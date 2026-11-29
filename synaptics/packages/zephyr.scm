;;; Guix Synaptics --- Synaptics SR2xx Zephyr base packages
;;;
;;; The Synaptics-patched Zephyr 4.4 base used by the SR257 RDK
;;; board targets (see (synaptics packages sr257) and
;;; (synaptics packages torq-sr2xx)).
;;;
;;; The patches live in this channel's synaptics/patches tree:
;;; 29 'syna-patch' west-manifest equivalents plus two generic
;;; channel patches (linker absolute paths; Python minimum 3.11).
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

(define-module (synaptics packages zephyr)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix build-system copy)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (gnu packages)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages python-web)
  #:use-module (synaptics packages)
  #:export (zephyr-4.4-synaptics))

;; Zephyr 4.4 base with the Synaptics SR2xx patches: the 29
;; 'syna-patch' west-manifest equivalents (arch, usb, uart, spi,
;; flash map, video, bt, pm, i3c, sensors, nand, ...) that the
;; Synaptics SR2xx SDK requires, plus the generic channel patches
;; (linker absolute paths; Python minimum 3.11 for the pinned Guix).
(define-public zephyr-4.4-synaptics
  (let ((version "4.4.0")
        (commit "684c9e8f32e4373a21098559f748f06915f950c9"))
    (package
      (name "zephyr-synaptics")
      (version (git-version version "0" commit))
      (home-page "https://zephyrproject.org")
      (source (origin (method git-fetch)
                      (uri (git-reference
                            (url "https://github.com/zephyrproject-rtos/zephyr")
                            (commit commit)))
                      (file-name (git-file-name name version))
                      (sha256
                       (base32 "0clv72ikx54cnblnwmvrbl2cadj532n45rlfirzj9qmg8z3x2hkd"))
                      (patches
                       (search-patches "zephyr-3.1-linker-gen-abs-path.patch"
                                               "synaptics/0001-arch-xtensa-hifi-atomic.patch"
                                               "synaptics/0002-usb_sr2xx_v4.4.0.patch"
                                               "synaptics/0003-uart_pm.patch"
                                               "synaptics/0004-syna_mmc_partition_ext_csd.patch"
                                               "synaptics/0005-spi-dma.patch"
                                               "synaptics/0006-flash_map_syna.patch"
                                               "synaptics/0007-ethernet-dwmac.patch"
                                               "synaptics/0008-video_rgb24p.patch"
                                               "synaptics/0009-video_burst_reg_write.patch"
                                               "synaptics/0010-video_metadata.patch"
                                               "synaptics/0011-bt-ots-otc.patch"
                                               "synaptics/0012-bt-a2dp.patch"
                                               "synaptics/0013-bt-sdp-pool.patch"
                                               "synaptics/0014-bt-h4-rx.patch"
                                               "synaptics/0015-bt-hfp-ag.patch"
                                               "synaptics/0016-bt-sdp-ssar.patch"
                                               "synaptics/0017-bt-avdtp.patch"
                                               "synaptics/0018-arch-xtensa-cross-stack.patch"
                                               "synaptics/0019-pm_soc_sleep.patch"
                                               "synaptics/0020-pm_heap_reinit.patch"
                                               "synaptics/0021-img_mgmt_dfu.patch"
                                               "synaptics/0022-i3c.patch"
                                               "synaptics/0023-akm09920c-sensor-data.patch"
                                               "synaptics/0024-input-ft5336.patch"
                                               "synaptics/0025-tests-dma-suites.patch"
                                               "synaptics/0026-display-co5300.patch"
                                               "synaptics/0027-mspi-raw-nand.patch"
                                               "synaptics/0028-icm45686-i3c.patch"
                                               "synaptics/0029-video_yuv_10bit.patch"
                                               "zephyr-4.4-python-minimum-3.11.patch"))))
      (build-system copy-build-system)
      (arguments
       `(#:install-plan
         '(("." "zephyr-workspace/zephyr"))
         #:phases
         (modify-phases %standard-phases
           (add-after 'unpack 'patch-cmake-scripts
             (lambda* _
               ;; Some cmake scripts assume the presence of a
               ;; git repository in the source directory.
               ;; We will just hard-code that information now
               (substitute* "CMakeLists.txt"
                 (("if\\(DEFINED BUILD_VERSION\\)" all)
                  (format #f "set(BUILD_VERSION \"~a-~a\")~&~a"
                          ,version ,commit all))))))))
      (propagated-inputs
       (list python-3
             python-pyelftools
             python-pykwalify
             python-pyyaml
             python-packaging))
      (native-search-paths
       (list (search-path-specification
              (variable "ZEPHYR_BASE")
              (files '("zephyr-workspace/zephyr")))
             (search-path-specification
              (variable "CMAKE_PREFIX_PATH")
              (files '("zephyr-workspace/zephyr/share/zephyr-package/cmake")))))
      (synopsis "Source code for Zephyr RTOS 4.4 with the Synaptics SR2xx patches")
      (description "Zephyr RTOS 4.4.0 with the Synaptics SR2xx (Astra)
board and driver patches applied.  This is the Zephyr base the
Synaptics SR257 RDK board targets build against; see the
zephyr-4.4 package of the guix-zephyr channel for the unpatched
base.")
      (license license:apsl2))))

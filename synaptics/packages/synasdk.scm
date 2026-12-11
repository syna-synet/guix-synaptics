;;; Guix Synaptics --- Synaptics Astra SDK (SL26xx) application packages
;;;
;;; The libre application-layer pieces of the Synaptics Astra SDK for
;;; the SL26xx family (SL2619 "Klamath" RDK), packaged from the public
;;; github.com/synaptics-astra release repositories at the SRCREVs
;;; pinned by meta-synaptics conf/syna-versions.conf (ASTRA_VERSION
;;; scarthgap_6.12_v2.7.0; branch tips matched the pins on 2026-12-09).
;;;
;;; License triage (the "confirm it is 100% libre first" rule): the
;;; Apache-2.0 pieces (syna-compositor, superres, syna-ai-player,
;;; syna-player-framework, ...) live HERE; the CLOSED/EULA pieces
;;; (application-gstreamer-plugins-syna, the v4l2isp stack, the Mali
;;; GPU sysroot) belong in the synaptics-guix channel, which imports
;;; these packages where it needs them.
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

(define-module (synaptics packages synasdk)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix build-system meson)
  #:use-module (guix build-system cmake)
  #:use-module (guix utils)
  #:use-module (gnu packages build-tools)   ; meson
  #:use-module (gnu packages gl)            ; mesa: egl/glesv2/gbm
  #:use-module (gnu packages xdisorg)       ; libdrm
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages image-processing) ; opencv (for the cross-friendly variant)
  #:use-module (synaptics packages torq)    ; torq-compiler (its aarch64 build is the TORQ target runtime)
  #:export (synasdk-syna-compositor
            synasdk-synap-runtime
            opencv/cross))

;;; -----------------------------------------------------------------
;;; opencv/cross -- OpenCV WITHOUT the Python bindings, so it can be
;;; cross-compiled.
;;;
;;; GNU Guix's `opencv' builds the OpenCV-Python bindings into its main
;;; output, which drags python-numpy (a `pyproject' build system) into
;;; the TARGET tree.  `pyproject' does not support cross-builds, so any
;;; package depending on `opencv' cannot be cross-compiled -- e.g. the
;;; proprietary Synaptics GStreamer plugins (SL26xx), whose synap /
;;; synaoverlay / synacompositor / synavideoconvertscale plugins only
;;; need the C++ library, headers, and opencv4.pc, not the Python
;;; bindings.
;;;
;;; This variant disables the bindings (BUILD_opencv_python3=OFF, the
;;; LAST -D wins over the inherited =ON) and drops python/python-numpy
;;; from the inputs.  It keeps the package name `opencv', so it is a
;;; drop-in replacement that still installs opencv4.pc.
(define-public opencv/cross
  (package
    (inherit opencv)
    (inputs (modify-inputs (package-inputs opencv)
              (delete "python" "python-numpy")))
    (arguments
     (substitute-keyword-arguments (package-arguments opencv)
       ((#:configure-flags flags ''())
        ;; cmake takes the LAST -D<var>, so append =OFF AFTER the
        ;; inherited list (which sets BUILD_opencv_python3=ON).
        #~(append #$flags (list "-DBUILD_opencv_python3=OFF")))))
    (synopsis "Computer vision library (no Python bindings; cross-friendly)")
    (description "A variant of OpenCV with the OpenCV-Python bindings
disabled, so it does not pull @code{python-numpy} into the target tree
and can therefore be cross-compiled.  It is a drop-in replacement for
code{opencv} that provides the C++ library, the headers, and
file{opencv4.pc}; use it for cross-builds, or whenever the Python
bindings are not needed.")
    (license license:bsd-3)))

;; meta-synaptics conf/syna-versions.conf pin: SYNA_SRCREV_APPLICATION
;; (branch scarthgap_6.12_v2.7.0 tip == this commit on 2026-12-09).
(define %syna-application-rev
  "c7ade50d8291f3bc07081e5237c859f97e0b8f0c")

(define-public synasdk-syna-compositor
  (package
    (name "synasdk-syna-compositor")
    (version "1.0")
    (home-page "https://github.com/synaptics-astra/application")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/synaptics-astra/application")
             (commit %syna-application-rev)))
       (file-name (git-file-name "syna-application" %syna-application-rev))
       (sha256 (base32
                "0fs95ky3wsryx5a83a5kh44r6sqsgjxdhsw44slxxbfcyis0ldvp"))))
    (build-system meson-build-system)
    (arguments
     (list
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'enter-app-dir
            (lambda _ (chdir "syna-compositor")))
          ;; cwd == the app source dir here: copy the headers the
          ;; meson.build does not install (the yocto recipe copies
          ;; include/* by hand).  A post-install phase would have cwd
          ;; in meson's build dir -- and copy-recursively only LOGS a
          ;; missing source ("i/o error: ..."), it does not raise.
          (add-after 'enter-app-dir 'install-headers
            (lambda* (#:key outputs #:allow-other-keys)
              (let ((inc (string-append (assoc-ref outputs "out")
                                        "/include")))
                (mkdir-p inc)
                (copy-recursively "include" inc))))
          (add-after 'install 'install-pc-and-soname
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (lib (string-append out "/lib"))
                     (pcd (string-append lib "/pkgconfig")))
                ;; pkg-config file (from meta-synaptics'
                ;; syna-compositor.pc.in, version filled in).
                (mkdir-p pcd)
                (call-with-output-file
                    (string-append pcd "/syna-compositor.pc")
                  (lambda (port)
                    (format port
                            "Name: syna-compositor~%\
Description: SYNA Compositor Libraries~%\
Version: 1.0~%\
Libs: -l:libsynacompositor.so -lm~%")))
                ;; The .so.1 symlink the yocto recipe creates.
                (symlink "libsynacompositor.so"
                         (string-append lib "/libsynacompositor.so.1"))))))))
    (native-inputs (list meson pkg-config))
    (inputs (list mesa libdrm))
    (synopsis "DMA-BUF video mixing library (EGL/GLES2) for the Astra SDK")
    (description "A library to mix DMA-BUF contents and render to
another DMA-BUF using EGL and GLES2, from the Synaptics Astra SDK
(@code{application/syna-compositor}).  The SL26xx board build swaps
the EGL/GLES2 provider to the Mali GPU stack (see the synaptics-guix
channel); this libre build uses @code{mesa}.")
    (license license:asl2.0)))

;; --- synasdk-synap-runtime -------------------------------------------
;;
;; The SyNAP runtime (libsynap*.a + synapnb + synap-runtime.pc), from
;; the SEPARATE public repo synaptics-synap/runtime (not the
;; synaptics-astra org) at the SRCREV pinned by meta-synaptics
;; synasdk-synap-runtime_git.bb (SYNAP_VERSION 3.0).  Apache-2.0.
;;
;; klamath (SL2619) configuration per the yocto recipe:
;;   -DENABLE_TORQRUNTIME=ON -DENABLE_EBGRUNTIME=OFF + the IREE API
;;   compat defines.  The torq runtime comes from torq-compiler
;;   (guix-synaptics) per the task notes.
;;
;; NOTE: kernel/ is NOT built (the top level adds only lib/ + app/), so
;; the heavyweight VSSDK build-tree dependency (FindVSSDK, kernel-only)
;; does not apply.  app/ is largely option-gated/stubbed upstream.
;; The TORQ runtime comes from the torq-compiler package (guix-synaptics
;; torq.scm) built for aarch64: that build installs
;; lib/libiree_runtime_unified.a +
;; lib/libdriver_torq_full.a + the include/iree headers, exactly what the
;; source's cmake/modules/Findtorq-runtime.cmake consumes via
;; SYNAP_SYSROOT_INCLUDEDIR / SYNAP_SYSROOT_LIBDIR (passed in the
;; configure-flags below).  ENABLE_TFLITERUNTIME stays OFF for now
;; (aarch64/board builds may want it ON + tensorflow).

(define %synap-runtime-rev
  "5f7961cfb27a1e09ae77922753793840155264bb")

(define-public synasdk-synap-runtime
  (package
    (name "synasdk-synap-runtime")
    (version "3.0")
    (home-page "https://github.com/synaptics-synap/runtime")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/synaptics-synap/runtime")
             (commit %synap-runtime-rev)))
       (file-name (git-file-name "synap-runtime" %synap-runtime-rev))
       (sha256 (base32
                "012bmp6cl62wcib9ndxkx9idj7ff8y8bp0phhajkmrcfisvcv13i"))))
    (build-system cmake-build-system)
    (arguments
     (list
      #:configure-flags
      ;; A gexp so the SYNAP_SYSROOT_* flags can reference the torq-compiler
      ;; input's output via this-package-input.
      #~(list "-DCMAKE_BUILD_TYPE=Release"
              ;; The source never includes GNUInstallDirs, so
              ;; CMAKE_INSTALL_INCLUDEDIR is unset; lib/CMakeLists.txt then
              ;; computes ${CMAKE_INSTALL_INCLUDEDIR}/synap == "/synap" and
              ;; the PUBLIC_HEADER install tries to create /synap at the
              ;; root.  Provide the standard value (yocto's cmake class does
              ;; this for us).
              "-DCMAKE_INSTALL_INCLUDEDIR=include"
              "-DENABLE_TORQRUNTIME=ON"
              "-DENABLE_EBGRUNTIME=OFF"
              ;; IREE API compatibility (klamath CXXFLAGS append in the
              ;; yocto recipe: IREE renamed IREE_WHOLE_BUFFER ->
              ;; IREE_HAL_WHOLE_BUFFER and moved iree_allocator_system()
              ;; behind IREE_ALLOCATOR_SYSTEM_CTL).
              "-DCMAKE_CXX_FLAGS=-DIREE_ALLOCATOR_SYSTEM_CTL=iree_allocator_libc_ctl -DIREE_WHOLE_BUFFER=IREE_HAL_WHOLE_BUFFER"
              ;; Locate the TORQ target runtime through the source's
              ;; cmake/modules/Findtorq-runtime.cmake: it builds an
              ;; INTERFACE library from SYNAP_SYSROOT_INCLUDEDIR and links
              ;; ${SYNAP_SYSROOT_LIBDIR}/{libiree_runtime_unified,libdriver_torq_full}.a.
              (string-append "-DSYNAP_SYSROOT_INCLUDEDIR="
                             #$(this-package-input "torq-compiler") "/include")
              (string-append "-DSYNAP_SYSROOT_LIBDIR="
                             #$(this-package-input "torq-compiler") "/lib"))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'install 'install-pc
            (lambda* (#:key outputs #:allow-other-keys)
              (let ((pcd (string-append (assoc-ref outputs "out")
                                        "/lib/pkgconfig")))
                (mkdir-p pcd)
                ;; From meta-synaptics synap-runtime.pc.in, version
                ;; filled in (SYNAP_VERSION 3.0).
                (call-with-output-file
                    (string-append pcd "/synap-runtime.pc")
                  (lambda (port)
                    (format port
                            "Name: synap-runtime~%\
Description: SyNAP Runtime libraries~%\
Version: 3.0~%\
Libs: -l:libsynap_postprocess.a -l:libsynap_preprocess.a -l:libsynap_app.a -l:libsynap_base.a -l:libsynap_img.a -lsynapnb -lm~%")))))))))
    (inputs (list torq-compiler))
    (native-inputs (list pkg-config))
    (synopsis "SyNAP runtime libraries for the Synaptics NPU (Astra SDK)")
    (description "The SyNAP runtime (libsynap_app/base/img, the pre/post
process libraries and synapnb) from the Synaptics Astra SDK, with the
TORQ NPU backend enabled.  Consumers locate it via the
@file{synap-runtime.pc} pkg-config file (e.g., the
application-gstreamer-plugins-syna synap plugin).")
    (license license:asl2.0)))

;;; synasdk.scm ends here
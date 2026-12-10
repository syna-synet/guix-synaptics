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
  #:use-module (guix utils)
  #:use-module (gnu packages build-tools)   ; meson
  #:use-module (gnu packages gl)            ; mesa: egl/glesv2/gbm
  #:use-module (gnu packages xdisorg)       ; libdrm
  #:use-module (gnu packages pkg-config)
  #:export (synasdk-syna-compositor))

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

;;; synasdk.scm ends here
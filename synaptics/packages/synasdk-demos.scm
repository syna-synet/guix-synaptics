;;; Guix Synaptics --- Synaptics Astra SDK "videosdk"/demos packages (SL26xx)
;;;
;;; The libre, Apache-2.0 Qt/GStreamer demo + framework components from
;;; the public application-videosdk repo (meta-synaptics
;;; SYNA_SRCREV_DEMOS).  These are the SL26xx "demos" userspace: a
;;; settings framework, a player framework, and the superres /
;;; syna-ai-player Qt5 applications built on them.
;;;
;;; The repo root IS the yocto "application/demos" tree (fetched with
;;; destsuffix=git/application/demos).  It carries a Qt5-specific variant
;;; under qt5/ (the qt5-layer yocto recipes build from there) and a
;;; Qt6 variant at the top level (qt6-layer); the QML sources use
;;; Qt5-era versioned imports (QtQuick 2.15, QtQuick.Controls 2.5), so
;;; the Qt5 variant is the one built here against guix's qt5
;;; (qtbase-5 / qtdeclarative-5 / ...).
;;;
;;; Each component lives in its own subdirectory with its own build
;;; file, so every package shares ONE videosdk origin and chdir's into
;;; its component before building (the same pattern as
;;; synasdk-syna-compositor in (synaptics packages synasdk)).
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

(define-module (synaptics packages synasdk-demos)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix build-system meson)
  #:use-module (guix build-system gnu)
  #:use-module (gnu packages build-tools)   ; meson
  #:use-module (gnu packages freedesktop)   ; wayland
  #:use-module (gnu packages gstreamer)     ; gstreamer, gst-plugins-*
  #:use-module (gnu packages linux)         ; util-linux (libudev), alsa-lib
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages qt)            ; qtbase-5, qtdeclarative-5
  #:export (synasdk-syna-settings-framework
            synasdk-syna-player-framework
            synasdk-superres))

;; meta-synaptics conf/syna-versions.conf pin: SYNA_SRCREV_DEMOS
;; (branch scarthgap_6.12_v2.7.0 tip == this commit on 2026-12-09).
(define %videosdk-rev
  "7dc3cc797af22afea3f3b846cb35200914680b34")

(define %videosdk-origin
  (origin
    (method git-fetch)
    (uri (git-reference
          (url "https://github.com/synaptics-astra/application-videosdk.git")
          (commit %videosdk-rev)))
    (file-name (git-file-name "application-videosdk" %videosdk-rev))
    (sha256 (base32
             "13dqyszphqsvzyx52375ydv6wk83nkb4ph40s7pj8w6qzvv5yx73"))))

(define-public synasdk-syna-settings-framework
  (package
    (name "synasdk-syna-settings-framework")
    (version "1.0")
    (home-page "https://github.com/synaptics-astra/application-videosdk")
    (source %videosdk-origin)
    (build-system meson-build-system)
    (arguments
     (list
      ;; The meson.build also builds a unit-test executable; do not run
      ;; it (it is not needed and may require a display).
      #:tests? #f
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'enter-component
            (lambda _ (chdir "framework/syna-settings-framework")))
          ;; The meson.build installs only the shared library; the yocto
          ;; recipe also installs the public header and a pkg-config file
          ;; (generated from the .pc.in by substituting the @@PV@@
          ;; version).  player-framework's qmake consumes
          ;; syna-settings-framework through pkg-config, so the .pc is
          ;; required.  Done here (cwd == the component source dir, right
          ;; after the chdir, so there is no build-dir path juggling).
          (add-after 'enter-component 'install-header-and-pc
            (lambda* (#:key outputs #:allow-other-keys)
              (let ((out (assoc-ref outputs "out")))
                (mkdir-p (string-append out "/include"))
                (mkdir-p (string-append out "/lib/pkgconfig"))
                (copy-file "syna-settings-framework.h"
                           (string-append out
                                          "/include/syna-settings-framework.h"))
                (copy-file "syna-settings-framework.pc.in"
                           (string-append out
                                          "/lib/pkgconfig/syna-settings-framework.pc"))
                (substitute* (string-append out
                                            "/lib/pkgconfig/syna-settings-framework.pc")
                  (("@@PV@@") "1.0"))))))))
    (native-inputs (list meson pkg-config))
    (synopsis "Settings framework library for the Astra SDK demos")
    (description "A small C++ settings-framework shared library
(@code{libsyna-settings-framework}) from the Synaptics Astra SDK
videosdk (@code{application/demos/framework/syna-settings-framework}).
It is a dependency of the syna-player-framework and the superres /
syna-ai-player demos.")
    (license license:asl2.0)))

;; --- synasdk-syna-player-framework ------------------------------------
;;
;; The GStreamer/Qt video playback framework shared library from the
;; videosdk qt5 variant.  qmake (TEMPLATE = lib) builds
;; libsyna-player-framework; the yocto recipe installs the library, the
;; public headers and a generated pkg-config file (from the .pc.in).
;; superres and syna-ai-player consume it through pkg-config.
(define-public synasdk-syna-player-framework
  (package
    (name "synasdk-syna-player-framework")
    (version "1.0")
    (home-page "https://github.com/synaptics-astra/application-videosdk")
    (source %videosdk-origin)
    (build-system gnu-build-system)
    (arguments
     (list
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'enter-component
            (lambda _ (chdir "qt5/framework/syna-player-framework")))
          ;; The .pro asks for the yocto-style gstreamer-wayland-1.0; guix
          ;; ships no such .pc.  The wayland header (gst/wayland/wayland.h)
          ;; and libgstwayland live in gst-plugins-bad, and wayland-client.h
          ;; in the wayland package, so point pkg-config at both.
          (add-after 'enter-component 'fix-gst-wayland-pc
            (lambda _
              (substitute* "syna-player-framework.pro"
                (("gstreamer-wayland-1.0")
                 "gstreamer-plugins-bad-1.0 wayland-client"))))
          (replace 'configure
            (lambda _
              (invoke "qmake" "syna-player-framework.pro"
                      "CONFIG+=wayland")))
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let* ((out (assoc-ref outputs "out"))
                     (lib (string-append out "/lib"))
                     (inc (string-append out "/include"))
                     (pcd (string-append lib "/pkgconfig")))
                (mkdir-p lib)
                (mkdir-p inc)
                (mkdir-p pcd)
                (for-each
                 (lambda (so)
                   (copy-file so (string-append lib "/" (basename so))))
                 (find-files "." "^libsyna-player-framework\\.so"))
                (for-each
                 (lambda (h)
                   (copy-file h (string-append inc "/" (basename h))))
                 (find-files "." "\\.h$"))
                (copy-file "syna-player-framework.pc.in"
                           (string-append pcd "/syna-player-framework.pc"))
                (substitute* (string-append pcd "/syna-player-framework.pc")
                  (("@@PV@@") "1.0"))))))))
    (native-inputs (list pkg-config))
    (inputs (list qtbase-5 qtdeclarative-5
                  gstreamer gst-plugins-base gst-plugins-bad
                  util-linux alsa-lib wayland
                  synasdk-syna-settings-framework))
    (synopsis "Video playback framework for the Astra SDK demos")
    (description "A GStreamer/Qt video playback framework shared library
(@code{libsyna-player-framework}) from the Synaptics Astra SDK videosdk
(@code{application/demos/qt5/framework/syna-player-framework}).  It backs
the superres and syna-ai-player demos.")
    (license license:asl2.0)))

;; --- synasdk-superres -------------------------------------------------
;;
;; The superres Qt5 demo application (videosdk qt5 variant): a QWidget
;; app over the player-framework that drives the super-resolution
;; GStreamer pipeline.  qmake builds a single binary; the yocto recipe
;; installs just that binary (the .qrc images are compiled in).
(define-public synasdk-superres
  (package
    (name "synasdk-superres")
    (version "1.0")
    (home-page "https://github.com/synaptics-astra/application-videosdk")
    (source %videosdk-origin)
    (build-system gnu-build-system)
    (arguments
     (list
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'unpack 'enter-component
            (lambda _ (chdir "qt5/superres")))
          (replace 'configure
            (lambda* (#:key inputs #:allow-other-keys)
              ;; guix ships no gstreamer-wayland-1.0 .pc, but the code
              ;; PKGCONFIGs it and links libgstwayland (the
              ;; gst_wl_display_* helpers, in gst-plugins-bad's
              ;; libgstwayland).  Synthesize a manifest pointing at
              ;; gst-plugins-bad's header + libgstwayland, pulling in the
              ;; video and wayland-client deps the sources also include.
              (let* ((bad (assoc-ref inputs "gst-plugins-bad"))
                     (pcdir (string-append (getcwd) "/.gst-wayland-pc")))
                (mkdir-p pcdir)
                (call-with-output-file
                    (string-append pcdir "/gstreamer-wayland-1.0.pc")
                  (lambda (port)
                    (display (string-append
                              "prefix=" bad "\n"
                              "libdir=${prefix}/lib\n"
                              "includedir=${prefix}/include\n"
                              "\n"
                              "Name: gstreamer-wayland-1.0\n"
                              "Description: GStreamer wayland plugin\n"
                              "Version: 1.0\n"
                              "Requires: gstreamer-video-1.0 wayland-client\n"
                              "Cflags: -I${includedir}/gstreamer-1.0\n"
                              "Libs: -lgstwayland-1.0\n")
                             port)))
                (setenv "PKG_CONFIG_PATH"
                        (string-append pcdir ":"
                                       (or (getenv "PKG_CONFIG_PATH") "")))
                (invoke "qmake" "superres.pro"))))
          (replace 'install
            (lambda* (#:key outputs #:allow-other-keys)
              (let ((bin (string-append (assoc-ref outputs "out") "/bin")))
                (mkdir-p bin)
                (copy-file (car (find-files "." "^superres$"))
                           (string-append bin "/superres"))))))))
    (native-inputs (list pkg-config))
    (inputs (list qtbase-5 gstreamer gst-plugins-base gst-plugins-bad
                  util-linux wayland synasdk-syna-player-framework))
    (synopsis "Super-resolution demo for the Astra SDK")
    (description "The super-resolution (superres) Qt5 demo application
from the Synaptics Astra SDK videosdk
(@code{application/demos/qt5/superres}).  A QWidget front-end over the
syna-player-framework that runs the super-resolution GStreamer
pipeline.")
    (license license:asl2.0)))

;;; synasdk-demos.scm ends here
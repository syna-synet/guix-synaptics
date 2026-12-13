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
  #:use-module (guix gexp)
  #:use-module (guix build-system copy)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) :prefix license:)
  #:use-module (gnu packages)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages python-build)   ; python-packaging (moved out of python-xyz in newer guix)
  #:use-module (gnu packages python-web)
  #:use-module (synaptics packages)
  #:export (zephyr-4.4-synaptics))

;; Zephyr 4.4 base with the Synaptics SR2xx patches: the 29
;; 'syna-patch' west-manifest equivalents (arch, usb, uart, spi,
;; flash map, video, bt, pm, i3c, sensors, nand, ...) that the
;; Synaptics SR2xx SDK requires, plus the generic channel patches
;; (linker absolute paths; Python minimum 3.11 for the pinned Guix).

;; Machine-local source tarballs (see the source comments below); the
;; same directory as sr257.scm / torq-sr2xx.scm use.
(define %sources-dir
  "/home/zacchae/.synaptics/zephyr/guix-sources")

(define-public zephyr-4.4-synaptics
  (let ((version "4.4.0")
        (commit "684c9e8f32e4373a21098559f748f06915f950c9"))
    (package
      (name "zephyr-synaptics")
      (version (git-version version "0" commit))
      (home-page "https://zephyrproject.org")
      ;; Local tarball of the pinned tree WITH the patches applied
      ;; (29 'syna-patch' west-manifest equivalents + zephyr-3.1-
      ;; linker-gen-abs-path + zephyr-4.4-python-minimum-3.11, in the
      ;; order the git-fetch origin applied them).  Baked because the
      ;; sandboxed git-fetch cannot reach a file:// mirror, and full
      ;; github clones are impractically slow on this host's network
      ;; (~100 KB/s).  Tarball: %sources-dir/zephyr-4.4-684c9e8.tar.xz
      ;; (98 MB); regenerate from a git checkout of COMMIT + the
      ;; patch list in this file's history.  Apply the patches WITHOUT
      ;; backups and tar WITHOUT git artifacts (no *.orig files, no
      ;; .git worktree-pointer file — the pointer's gitdir path does
      ;; not exist in the sandbox and git-dependent cmake scripts would
      ;; misbehave; the 'patch-cmake-scripts phase hard-codes
      ;; BUILD_VERSION precisely for the .git-less case).  Repacked
      ;; 2026-11-29 twice (dropped nine *.orig, then the .git pointer);
      ;; backups of both superseded tarballs in /tmp.  The resulting
      ;; store tree is content-identical to the fork-era checkout-based
      ;; package modulo the share/doc dir name.
      ;; sha256 of the staged tarball (recorded 2026-12-09;
      ;; content-addressed local-file interning -- a changed tarball
      ;; yields a new store path and a rebuild):
      ;; 6b53238ce202559d30fb3a7d16886adb18c285ae5ef034df3e7bcdfc858c65fb
      (source (local-file
               (string-append %sources-dir "/zephyr-4.4-684c9e8.tar.xz")))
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

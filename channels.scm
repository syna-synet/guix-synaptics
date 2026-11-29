;;; Channel set for building the Synaptics TORQ host toolchain packages.
;;;
;;; Usage (from the repository root):
;;;   guix time-machine -C channels.scm -- build torq-compiler
;;;   guix time-machine -C channels.scm -- shell torq-compiler -- ...
;;;
;;; The guix-synaptics channel is the local working tree (file:// URL, no
;;; introduction: signature verification only makes sense for the
;;; public remote, and local commits are unsigned).  Commit before
;;; building: a file:// channel tracks the committed state.
;;;
;;; This file is part of the channel source, so the channel module
;;; union compiles and loads it in a bare Guix build environment.  It
;;; must therefore load in *any* environment: the channel set is built
;;; inside this module (where (guix channels) is in scope) and
;;; re-exported as the file's tail value.  That tail value is exactly
;;; what `guix time-machine -C' gets: it does (load* FILE) in a module
;;; importing (guix channels), which takes the value of the last
;;; top-level expression — here, the list of <channel> records.

(define-module (channels)
  #:use-module (guix channels)
  #:export (channel-set))

(define channel-set
  (list
   (channel
    (name 'guix-synaptics)
    (url "file:///home/zacchae/.synaptics/zephyr/guix-synaptics"))

   (channel
    (name 'guix)
    (url "https://git.guix.gnu.org/guix.git")
    (branch "master")
    ;; Last upstream commit the guix-zephyr channel was tested against
    ;; (same pin as ../guix-zephyr/channels.scm).
    (commit "6d5255de95c941d59b27d8d7477eba729ae850c2")
    (introduction
     (make-channel-introduction
      "9edb3f66fd807b096b48283debdcddccfea34bad"
      (openpgp-fingerprint
       "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"))))))

channel-set

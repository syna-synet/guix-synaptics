;;; Guix Synaptics --- Synaptics SR2xx / TORQ packages
;;;
;;; This file is the top-level module of the channel: with the channel
;;; source rooted at the repository (no 'directory' in .guix-channel),
;;; it is imported as (synaptics packages), mirroring the main guix
;;; repo's gnu/packages.scm <-> (gnu packages) layout.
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

(define-module (synaptics packages)
  #:use-module ((gnu packages) :prefix gnu:)
  #:use-module (guix diagnostics)
  #:use-module (guix gexp)
  #:use-module (guix i18n)
  #:use-module (guix packages)
  #:use-module (ice-9 vlist)
  #:use-module (srfi srfi-1)

  #:export (search-patch
            search-patches
            %patch-path
            copy-sources))

(define %channel-root
  (find (lambda (path)
          (file-exists? (string-append path "/synaptics/packages.scm")))
        %load-path))

(define %patch-path
  (make-parameter
   (cons (string-append (or %channel-root "/nonexistent-synaptics-channel")
                        "/synaptics/patches")
         (gnu:%patch-path))))

(define (search-patch file-name)
  (or (search-path (%patch-path) file-name)
      (begin
        (display (string-append
                  "synaptics search-patch: " file-name
                  " not found; channel-root="
                  (object->string %channel-root) "\n"))
        (for-each (lambda (p)
                    (display (string-append "  load-path: " p "\n")))
                  %load-path)
        (error (formatted-message (G_ "~a: patch not found")
                                  file-name)))))

(define-syntax-rule (search-patches file-name ...)
  (list (search-patch file-name) ...))

(define (copy-sources alist)
  "Return a gexp that, when spliced into a #:phases gexp as
(add-after 'unpack 'prepare ,#(copy-sources ...)), evaluates to a
phase copying the sources of the packages in ALIST.  ALIST is a list
of (PATH . PACKAGE) pairs, processed in order: for each pair the
phase replaces PATH with a writable copy of PACKAGE's source tree
(its origin, via 'package-origin), so a later entry may nest inside
an earlier one's destination.  PATH is a string relative to the
current working directory (the source root, for phases running after
'unpack) or an absolute string, or a thunk returning either.  Each
copy is made writable (files and directories) because the store trees
are read-only and the build writes into them."
  #~(lambda _
      (use-modules (guix build utils))
      (for-each
       (lambda (pair)
         (let* ((spec (car pair))
                (src (cdr pair))
                (dst (if (procedure? spec) (spec) spec)))
           (when (file-exists? dst)
             (delete-file-recursively dst))
           (mkdir-p (dirname dst))
           (invoke "cp" "-a" src dst)
           (for-each (lambda (f)
                       (false-if-exception (make-file-writable f)))
                     (find-files dst #:directories? #t))))
       (list
        ,@(map (lambda (entry)
                 (list (car entry)
                       #$(package-origin (cdr entry))))
               alist)))
      #t))

;;; packages.scm ends here

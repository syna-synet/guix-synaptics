;;; Guix Synaptics --- source-tree build system
;;;
;;; Builds that only (re-)locate a fetched source tree in the output,
;;; for use as a build input that another package copies into a
;;; subdirectory of its own build.  Guix's git-fetch does not recurse
;;; into submodules, so sources of nested repositories are provided
;;; this way (see (synaptics packages torq)).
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

(define-module (synaptics build-system source-tree)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix build-system)
  #:use-module ((guix build-system copy) #:prefix copy:)
  #:use-module (srfi srfi-1)
  #:export (source-tree-build-system))

(define* (lower name
                #:key (subdir #f)
                #:allow-other-keys
                #:rest arguments)
  "Return a bag for NAME, copying the source tree to
/<SUBDIR or NAME> in the output."
  (define dst
    (string-append "/" (or subdir name)))
  (let ((args (strip-keyword-arguments '(#:subdir) arguments)))
    (apply (@@ (guix build-system copy) lower)
           name
           (append (list #:install-plan (list (list "." dst))
                         #:strip-binaries? #f
                         #:patch-shebangs? #f
                         #:validate-runpath? #f
                         #:tests? #f)
                   ;; The copy lower splices #:inputs, which defaults to #f
                   ;; (and breaks the splice) when a package defines no
                   ;; inputs; default it to an empty list.
                   (if (memq #:inputs args)
                       args
                       (cons* #:inputs '() args))))))

(define source-tree-build-system
  (build-system
    (name 'source-tree)
    (description "Copy a fetched source tree into the output")
    (lower lower)))

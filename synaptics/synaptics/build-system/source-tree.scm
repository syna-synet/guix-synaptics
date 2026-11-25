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
  #:export (source-tree-build-system))

(define* (source-tree-build name inputs
                            #:key (outputs '("out")) (dst "/")
                            #:allow-other-keys)
  "Copy the SOURCE build input to DST beneath the 'out' output."
  (let* ((src (assoc-ref inputs "source"))
         (out (assoc-ref outputs "out")))
    (mkdir-p (string-append out dst))
    (copy-recursively src (string-append out dst))))

(define* (lower name
                #:key (subdir #f)
                #:allow-other-keys
                #:rest arguments)
  "Return a bag for NAME, copying the source tree to
/<SUBDIR or NAME> in the output.  A plain name is used (not the store
file name) so that consumers can refer to a stable path."
  (define dst (string-append "/" (or subdir name)))
  (let* ((args (strip-keyword-arguments '(#:subdir) arguments))
         (source (assoc-ref args #:source))
         (inputs (or (assoc-ref args #:inputs) '()))
         (outputs (or (assoc-ref args #:outputs) '("out")))
         (system (assoc-ref args #:system)))
    (bag
     (name name)
     (system system)
     (host-inputs (append (if source (list (cons "source" source)) '())
                          inputs))
     (outputs outputs)
     (modules '((guix build utils)))
     (build source-tree-build)
     (arguments (cons* #:dst dst args)))))

(define source-tree-build-system
  (build-system
    (name 'source-tree)
    (description "Copy a fetched source tree into the output")
    (lower lower)))

;;; source-tree.scm ends here

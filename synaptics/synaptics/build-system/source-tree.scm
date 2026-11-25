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
  #:use-module (guix gexp)
  #:use-module (guix build-system)
  #:export (source-tree-build-system))

(define* (source-tree-build name inputs
                            #:key (outputs '("out")) (dst "/")
                            #:allow-other-keys)
  "Return a gexp that copies the SOURCE build input to DST beneath the
'out' output."
  (with-imported-modules '((guix build utils))
    #~(begin
        (use-modules (guix build utils))
        #$(with-build-variables inputs outputs
            #~(let* ((src (assoc-ref %build-inputs "source"))
                     (out (assoc-ref %outputs "out")))
                (mkdir-p (string-append out #$dst))
                (copy-recursively src (string-append out #$dst))))))))

(define* (lower name
                #:key (subdir #f)
                #:allow-other-keys
                #:rest arguments)
  "Return a bag for NAME, copying the source tree to
/<SUBDIR or NAME> in the output.  The plain package name (SUBDIR) is
used so that consumers can refer to a stable path; the build system
otherwise names bags after the store file name."
  (let ((args (strip-keyword-arguments '(#:subdir) arguments)))
    (bag
     (name name)
     (system (assoc-ref args #:system))
     (host-inputs (append (let ((source (assoc-ref args #:source)))
                            (if source (list (cons "source" source)) '()))
                          (or (assoc-ref args #:inputs) '())))
     (outputs (or (assoc-ref args #:outputs) '("out")))
     (build source-tree-build)
     (arguments (list #:dst (string-append "/" (or subdir name)))))))

(define source-tree-build-system
  (build-system
    (name 'source-tree)
    (description "Copy a fetched source tree into the output")
    (lower lower)))

;;; source-tree.scm ends here

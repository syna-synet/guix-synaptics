;; Build the SR257 shell-module firmware via the guix-zephyr channel
;; (non-west) build system.  Usage: guile -s build-sr257.scm [pkg-sym]
(use-modules (guix)
             (guix store)
             (guix derivations)
             (guix packages)
             (synaptics packages zephyr)
             (synaptics packages sr257))

(define (pkg->drv pkg)
  (package->derivation (current-store-connection)
                       (current-system) pkg))

(define pkgs
  (list zephyr-shell-module-sr257-rdk-cm85))

(for-each
 (lambda (pkg)
   (display "building: ") (display (package-name pkg)) (newline)
   (let ((drv (pkg->drv pkg)))
     (build-derivations (current-store-connection) (list drv))
     (for-each (lambda (out)
                 (display "  output: ") (display out) (newline))
               (derivation-outputs drv))))
 pkgs)

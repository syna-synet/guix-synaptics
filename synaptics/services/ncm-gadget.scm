;;; Guix Synaptics --- Synaptics NCM USB gadget service (SL26xx usb0).
;;;
;;; The shepherd-service home of the NCM USB gadget configuration: it
;;; mounts configfs, runs the ncm-gadget package's =ncm-gadget-setup= at
;;; boot (bringing up the =usb0= interface of the board's USB
;;; device-mode port), and runs =ncm-gadget-cleanup= on stop.  IP
;;; configuration is left to the usual Guix static-networking/
;;; NetworkManager services.
;;;
;;; The scripts themselves (vendored verbatim, MIT, from the
;;; meta-synaptics =ncm-gadget-conf-configfs= recipe) and their package
;;; live in (synaptics packages ncm-gadget); see there for the
;;; provenance and the Yocto->Guix adaptations.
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

(define-module (synaptics services ncm-gadget)
  #:use-module (guix gexp)
  #:use-module (gnu services)
  #:use-module (gnu services shepherd)
  #:use-module (guix records)
  #:use-module (synaptics packages ncm-gadget)
  #:export (ncm-gadget-service-type
            ncm-gadget-configuration
            ncm-gadget-configuration?
            ncm-gadget-configuration-udc
            ncm-gadget-configuration-ifname))

;;; ----------------------------------------------------------------
;;; The service.
;;; ----------------------------------------------------------------
(define-record-type* <ncm-gadget-configuration>
  ncm-gadget-configuration make-ncm-gadget-configuration
  ncm-gadget-configuration?
  (udc   ncm-gadget-configuration-udc
         (default 'auto))          ; 'auto -> first /sys/class/udc/*
  (ifname ncm-gadget-configuration-ifname
          (default "usb0")))

(define (ncm-gadget-shepherd-service config)
  "Return a list of shepherd services configuring the NCM gadget."
  (let ((ncm ncm-gadget))
    (list
     (shepherd-service
      (provision '(ncm-gadget))
      (documentation "Bring up the Synaptics NCM USB gadget (usb0).")
      (requirement '(user-processes udev))
      (start
       ;; configfs must be mounted before the gadget scripts run (Yocto
       ;; gets this from systemd's sys-kernel-config.mount).  The setup
       ;; script then creates the g1 gadget + ncm.usb0 function and
       ;; binds the first available UDC (f7b00000.usb on KLAMATH).
       #~(lambda ()
           (false-if-exception (mkdir-p "/sys/kernel/config"))
           (false-if-exception
            (system* "mount" "-t" "configfs" "none"
                     "/sys/kernel/config"))
           (zero? (system* #$(file-append ncm "/bin/ncm-gadget-setup")))))
      (stop
       #~(lambda ()
           (zero? (system* #$(file-append ncm "/bin/ncm-gadget-cleanup")))))
      (one-shot? #t)))))

(define ncm-gadget-service-type
  (service-type
   (name 'ncm-gadget)
   (description
    "Configure the Synaptics KLAMATH board's NCM USB gadget, exposing
the @code{usb0} network interface over the board's USB device-mode
port.  Combine with a static-networking (or NetworkManager/DHCP)
configuration for @code{usb0} to get an IP address.")
   (default-value (ncm-gadget-configuration))
   (extensions
    (list (service-extension shepherd-root-service-type
                             ncm-gadget-shepherd-service)))))

;;; ncm-gadget.scm (services) ends here
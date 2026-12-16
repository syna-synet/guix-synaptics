;;; Guix Synaptics --- FOSS GENX v3 secure-image signer
;;;
;;; genx-img-v3 is a FOSS (pure-Python) reimplementation of the
;;; closed-source genx_img_v3 binary that signs SL26XX/KLAMATH bootloader
;;; and kernel-container images with ECDSA P-521 (GENX v3).  The vendor
;;; binary is x86-64-only, so it cannot run on the aarch64 board; this
;;; package runs natively on aarch64, letting the board sign its own
;;; secure-boot images (100%% FOSS guix builds).  Its signatures are
;;; accepted by the board's TEE (empirically verified 2026-12-11: the
;;; board booted from a FOSS-signed kernel container).
;;;
;;; The signer source (genx_img_v3.py) is vendored under
;;; synaptics/genx-img-v3/ ; only the --noenc (sign-only) path used by the
;;; SL26XX pipeline is exercised here.

(define-module (synaptics packages genx-img-v3)
  #:use-module (guix packages)
  #:use-module (guix build-system copy)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-crypto)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages libffi)
  #:export (genx-img-v3))

(define %genx-img-v3-source
  (local-file "../genx-img-v3" "genx-img-v3-checkout"
              #:recursive? #t))

(define-public genx-img-v3
  (package
    (name "genx-img-v3")
    (version "0.1.0")
    (source %genx-img-v3-source)
    (build-system copy-build-system)
    (arguments
     (list
      #:install-plan
      #~'(("genx_img_v3.py" "bin/genx_img_v3"))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'install 'make-executable
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let ((out (assoc-ref outputs "out"))
                    (openssl (assoc-ref inputs "openssl")))
                (chmod (string-append out "/bin/genx_img_v3") #o755)
                ;; Patch the script to use the absolute openssl path
                ;; instead of relying on PATH (which may not be set
                ;; when the script is invoked from a build sandbox).
                (substitute* (string-append out "/bin/genx_img_v3")
                  (((string-append "'openssl',"))
                   (string-append "'" openssl "/bin/openssl',"))))))
          (add-after 'make-executable 'wrap-script
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let* ((out      (assoc-ref outputs "out"))
                     (openssl  (assoc-ref inputs  "openssl"))
                     (crypto   (assoc-ref inputs  "python-cryptography"))
                     (cffi     (assoc-ref inputs  "python-cffi"))
                     (script   (string-append out "/bin/genx_img_v3"))
                     (crypto-sp
                      (string-append crypto "/lib/python3.12/site-packages"))
                     (cffi-sp
                      (string-append cffi "/lib/python3.12/site-packages")))
                (wrap-program script
                  `("PATH" ":" prefix (,openssl "/bin"))
                  `("PYTHONPATH" ":" prefix (,crypto-sp ,cffi-sp)))))))))
    (inputs
     (list openssl python-cryptography python-cffi))
    (native-inputs
     (list python-wrapper))
    (synopsis
     "FOSS reimplementation of the Synaptics GENX v3 secure-image signer")
    (description
     "genx-img-v3 reproduces the functionality of the closed-source
genx_img_v3 binary used to sign SL26XX/KLAMATH bootloader and kernel
container images with ECDSA P-521.  It produces structurally identical
output, enabling 100%% FOSS guix builds of the board's secure-boot images
on aarch64 (the vendor signer is x86-64-only).")
    (home-page "https://github.com/synaptics-astra/build")
    (license license:asl2.0)))

;;; genx-img-v3.scm ends here
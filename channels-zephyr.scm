;;; Channel set for building the Synaptics SR257 Zephyr packages
;;; (the NPU profiler firmware).
;;;
;;; Usage (from this worktree's root):
;;;   guix time-machine -C channels-zephyr.scm -- build zephyr-npu-profiler-sr257-rdk-cm85
;;;   ./scripts/tm-zephyr.sh build zephyr-npu-profiler-sr257-rdk-cm85
;;;
;;; Both file:// channels track the COMMITTED state of their HEADs, so
;;; commit before building.  guix-zephyr provides the generic Zephyr
;;; build machinery (and the clean zephyr-4.4 / SDK 1.0.0 packages);
;;; guix-synaptics (this repo, 'zephyr' branch) provides the
;;; Synaptics-patched zephyr-4.4-synaptics, the SR2xx SDK/HAL modules,
;;; the TORQ workspace bundle and the NPU Profiler firmware.
(list
 (channel
  (name 'guix-zephyr)
  (url "file:///home/zacchae/.synaptics/zephyr/guix-zephyr"))

 (channel
  (name 'guix-synaptics)
  (url "file:///home/zacchae/.synaptics/zephyr/guix-synaptics-zephyr"))

 (channel
  (name 'guix')
  (url "https://git.guix.gnu.org/guix.git")
  (branch "master")
  ;; Last upstream commit the guix-zephyr channel was tested against
  ;; (see its Readme.org).
  (commit "6d5255de95c941d59b27d8d7477eba729ae850c2")
  (introduction
   (make-channel-introduction
    "9edb3f66fd807b096b48283debdcddccfea34bad"
    (openpgp-fingerprint
     "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA")))))

#!/run/current-system/profile/bin/bash
# boot-and-test.sh — unattended: catch the next ROM window, boot the v2 kit,
# then run the live profiler test sequence.  Each boot-profile pass hammers
# the ROM for ~80 min; the loop retries up to 6 passes (~8 h) so the user
# can replug the board whenever convenient.
set -u
cd "$(dirname "$0")/.."   # the guix-synaptics 'zephyr' worktree
W=$PWD/tools/sr200-guix-dev
KIT=$PWD/out/kit-guix-v2/hosttool
HOST=$PWD/apps/npu_profiler/host/profiler_host.py
MODELS=/home/zacchae/.synaptics/zephyr/zephyr_srsdk_sr2xx/samples/drivers/npu/files/models

for n in 1 2 3 4 5 6; do
  L=logs/boot-test-$n-$(date +%Y%m%d-%H%M).log
  echo "=== boot pass $n (log $L) $(date) ===" | tee "$L"
  "$W" exec "$PWD"/tools/boot-profile.sh "$KIT" >> "$L" 2>&1
  if ! grep -q "BOARD READY" "$L"; then
    echo "=== pass $n: no board yet, retrying ===" | tee -a "$L"
    continue
  fi
  echo "=== BOARD READY $(date); running test jobs ===" | tee -a "$L"

  echo "--- job1: face, 100 runs (metrics only) ---" | tee -a "$L"
  "$W" exec "$HOST" run --model "$MODELS/face_1x320x320x1_i8/face.vmfb" \
    --runs 100 >> "$L" 2>&1 && tee -a "$L" <<< "job1 OK" || tee -a "$L" <<< "job1 FAILED"

  echo "--- job2: 60s idle (keeper holding the line), then probe ---" | tee -a "$L"
  sleep 60
  "$W" exec "$HOST" run --model "$MODELS/face_1x320x320x1_i8/face.vmfb" \
    --runs 10 --warmup 1 >> "$L" 2>&1 && tee -a "$L" <<< "job2 OK" || tee -a "$L" <<< "job2 FAILED (board may be down; next pass reboots)"

  echo "--- job3: face + sample input + OUTPUT DUMP ---" | tee -a "$L"
  "$W" exec "$HOST" run --model "$MODELS/face_1x320x320x1_i8/face.vmfb" \
    --input $PWD/testdata/face_input_synth.bin \
    --output-dir $PWD/results/live-face-out \
    --runs 100 >> "$L" 2>&1 && tee -a "$L" <<< "job3 OK" || tee -a "$L" <<< "job3 FAILED"

  echo "--- job4: MobileNetV2 3.73 MB (~6 min xfer), 100 runs ---" | tee -a "$L"
  "$W" exec "$HOST" run --model "$MODELS/mbv2_1x224x224x3_i8/MobileNetV2_int8.vmfb" \
    --runs 100 >> "$L" 2>&1 && tee -a "$L" <<< "job4 OK" || tee -a "$L" <<< "job4 FAILED"

  echo "=== boot-and-test DONE $(date) ===" | tee -a "$L"
  exit 0
done
echo "=== boot-and-test: no ROM window caught in 6 passes ==="
exit 1

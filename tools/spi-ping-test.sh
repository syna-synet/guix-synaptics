#!/run/current-system/profile/bin/bash
# Instrumented SPI ping: python -u, per-second output sampling.
cd /home/zacchae/.synaptics/zephyr/guix-zephyr/out/kit-guix/hosttool
rm -f /tmp/spi-test.out
echo "start $(date +%T)"
/home/zacchae/astra-hosttool/bin/python -u /home/zacchae/astra-hosttool/bin/syna-host-tool-runner.py --transport spi --op ping > /tmp/spi-test.out 2>&1 &
pid=$!
for i in $(seq 1 40); do
  sleep 1
  if ! kill -0 $pid 2>/dev/null; then echo "exited after ${i}s"; break; fi
  sz=$(wc -c < /tmp/spi-test.out 2>/dev/null || echo 0)
  echo "t=${i}s out_bytes=$sz"
done
kill -9 $pid 2>/dev/null
echo "=== output:"
cat /tmp/spi-test.out

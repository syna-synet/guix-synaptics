#!/run/current-system/profile/bin/bash
# make-kit-guix.sh — build an APBL hosttool kit around a Guix-built CM85
# image, reusing the board-level pieces (APBL, CM52 companion, spk/keys,
# host tool + signing tools) from the west agent's sb_C workspace.
#
#   make-kit-guix.sh <my-zephyr.bin> [out-kit-dir]
#
# Result: <out-kit-dir>/hosttool/ is a KITDIR for hostboot-guix.sh.
#
# Mechanism: the sr257_rdk sysbuild packs kits via
#   astra_sr/sr22x/tools/image_gen/syna_img_tool.py --imagegen
#     --config_file zephyr_image_apbl.json --genx_tool .../genx_img
#     --target sr2xx --boot_source hosttool
#   (see synaptics/boards/syna/astra_sr/sr257_rdk/sysbuild.cmake).
# We replicate that invocation with a config that points the hpcore entry
# at our unsigned zephyr.bin (sign: none -> the tool genx-signs it, the
# standard non-mcuboot path).
set -eu

WS=/home/zacchae/.synaptics/zephyr/ws
SRSDK=$WS/astra_sr/sr22x
SB_C=$WS/build/npu_profiler_sb_C
HT_SRC=$WS/synaptics/scripts/host_tools

MY_BIN="${1:?usage: make-kit-guix.sh <my-zephyr.bin> [out-kit-dir]}"
OUT="${2:-/home/zacchae/.synaptics/zephyr/guix-zephyr/out/kit-$(date +%Y%m%d-%H%M%S)}"
case "$OUT" in
  /*) ;;
  *) OUT="$(pwd)/$OUT" ;;
esac
MY_BIN="$(cd "$(dirname "$MY_BIN")" && pwd)/$(basename "$MY_BIN")"

[ -f "$MY_BIN" ] || { echo "FATAL: no such image: $MY_BIN"; exit 1; }
for f in \
  "$SRSDK/tools/image_gen/syna_img_tool.py" \
  "$SRSDK/tools/image_gen/bin/genx_img" \
  "$SRSDK/tools/signingKeys/sr2xx/ROMK/spk.bin" \
  "$SB_C/apbl/zephyr/zephyr.bin" \
  "$SB_C/m52_app/zephyr/zephyr.bin" \
  "$HT_SRC/syna_mcu_host_tool.py" \
  "$HT_SRC/flash.json" \
  "$HT_SRC/nand_flash_4k.json" \
  "$HT_SRC/run.json"; do
  [ -f "$f" ] || { echo "FATAL: missing kit input: $f"; exit 1; }
done

rm -rf "$OUT"
mkdir -p "$OUT"
# The packer wipes IMAGE_OUT_DIR ($OUT) before it runs, so keep the config
# (and the renamed nand_flash artifact) in a scratch dir.
CFGDIR=$(mktemp -d /tmp/make-kit-guix.XXXXXX)
trap 'rm -rf "$CFGDIR"' EXIT
CFG="$CFGDIR/zephyr_image_apbl.json"
cp "$HT_SRC/nand_flash_4k.json" "$CFGDIR/nand_flash.json"

# The hpcore entry is the only image-specific part; everything else is
# board-level (keys, spk, apbl, m52 companion).
cat > "$CFG" <<EOF
{
    "comment": "Image generation for APBL + Guix-built npu_profiler (cm85) on SR2xx",

    "memory_map": [
        {"start": "0x12000000", "end": "0x127FFFFF", "region": "MCU_RAM_SC",     "type": 1},
        {"start": "0x13000000", "end": "0x131FFFFF", "region": "MCU_ULP_RAM_SC", "type": 2}
    ],

    "boot_stage1_images": [
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K0_SYNA_store_4k.bin",
          "image_type": "K0_SYNA", "image_id": "0x00000001", "sign": "none",
          "offset": "0x00000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K0_OEM_store_4k.bin",
          "image_type": "K0_OEM",  "image_id": "0x00000002", "sign": "none",
          "offset": "0x01000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K0_3RD_store_4k.bin",
          "image_type": "K0_3RD",  "image_id": "0x00000003", "sign": "none",
          "offset": "0x02000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K1_A_store_4k.bin",
          "image_type": "K1_A",    "image_id": "0x00000004", "sign": "none",
          "offset": "0x03000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K1_B_store_4k.bin",
          "image_type": "K1_B",    "image_id": "0x00000005", "sign": "none",
          "offset": "0x04000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K1_C_store_4k.bin",
          "image_type": "K1_C",    "image_id": "0x00000006", "sign": "none",
          "offset": "0x05000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/key_stores/K1_D_store_4k.bin",
          "image_type": "K1_D",    "image_id": "0x00000007", "sign": "none",
          "offset": "0x06000", "size": "0x01000" },
        { "filepath": "tools/signingKeys/sr2xx/ROMK/spk.bin",
          "image_type": "SPK",     "image_id": "0x00000010", "sign": "presigned",
          "offset": "0x07000", "size": "0x20000" },
        {
            "comment": "APBL bootloader",
            "filepath": "$SB_C/apbl/zephyr/zephyr.bin",
            "load_address": "0x12580000",
            "image_type": "BL",
            "image_id":   "0x00000011",
            "image_name": "apbl",
            "offset":     "0x27000"
        }
    ],

    "boot_stage2_images": [
        {
            "comment": "Guix-built Zephyr hpcore application (cm85)",
            "filepath": "$MY_BIN",
            "sign"      : "required",
            "load_address": "0x12001000",
            "image_id"  : "0x00000013",
            "image_type": "SM",
            "image_name": "hpcore"
        },
        {
            "comment": "Zephyr ulpcore application (cm52, reused from sb_C)",
            "filepath": "$SB_C/m52_app/zephyr/zephyr.bin",
            "sign"      : "required",
            "load_address": "0x13000000",
            "image_id": "0x00000014",
            "image_type": "SM",
            "image_name": "ulpcore"
        }
    ],

    "packing": {
        "hosttool": [
            { "name": "keys.bin",
              "image_id": [
                  "0x00000001", "0x00000002", "0x00000003", "0x00000004",
                  "0x00000005", "0x00000006", "0x00000007"]},
            { "name": "spk.bin", "image_id": "0x00000010" },
            { "name": "bootloader.bin", "image_id": "0x00000011" },
            { "name": "hpcore.subimg.bin", "image_id": "0x00000013" },
            { "name": "ulpcore.subimg.bin", "image_id": "0x00000014" }
        ]
    }
}
EOF

echo "===== packing kit: $OUT/hosttool"
echo "===== hpcore: $MY_BIN ($(wc -c < "$MY_BIN") bytes)"
(
  cd "$SRSDK"
  env SRSDK_DIR="$SRSDK" \
      TOOLS_DIR="$SRSDK/tools" \
      APP_DIR="$OUT/" \
      IMAGE_OUT_DIR="$OUT" \
  python3 "$SRSDK/tools/image_gen/syna_img_tool.py" \
    --imagegen \
    --config_file "$CFG" \
    --genx_tool   "$SRSDK/tools/image_gen/bin/genx_img" \
    --target sr2xx \
    --output_artifact_files "$HT_SRC/syna_mcu_host_tool.py" \
    --output_artifact_files "$HT_SRC/flash.json" \
    --output_artifact_files "$CFGDIR/nand_flash.json" \
    --output_artifact_files "$HT_SRC/run.json" \
    --boot_source hosttool \
    ${DEBUG:+--debug}
)

# The .bin packing sets entry_point == load_address; the m52 (ulpcore)
# image's vector table is at offset 0x800 (first 0x800 bytes zero), so
# patch the IMAGER header entry field (offset 112, LE u32) to 0x13000800
# -- the same entry the mcuboot flow computes (load + 0x800).
python3 - "$OUT/hosttool/ulpcore.subimg.bin" <<'PYEOF'
import struct, sys
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
load, entry = struct.unpack_from('<II', d, 108)
assert load == 0x13000000, f"unexpected load_addr {load:#x}"
assert entry == 0x13000000, f"unexpected entry {entry:#x} (already patched?)"
struct.pack_into('<I', d, 112, 0x13000800)
open(p, 'wb').write(bytes(d))
print(f"ulpcore entry patched: {entry:#x} -> 0x13000800")
PYEOF

echo "===== kit contents ====="
ls -l "$OUT/hosttool"
for f in syna_mcu_host_tool.py bootloader.bin ulpcore.subimg.bin hpcore.subimg.bin; do
  [ -f "$OUT/hosttool/$f" ] || { echo "FATAL: kit missing $f"; exit 1; }
done
echo "OK: $OUT/hosttool"
echo "flash it with:"
echo "  sr200-guix-dev exec tools/hostboot-guix.sh $OUT/hosttool"

# NPU Profiler — Synaptics SR200 (SR257 RDK)

Custom Zephyr application that loads a TORQ VMFB model onto the SyNPU and
reports profiling metrics as a single-line JSON document on the CM85
console (LP UART0, FT4232H channel D).

Workspace: `/home/zacchae/.synaptics/zephyr/ws` (west workspace)
App source: `ws/apps/npu_profiler/`
Build dir:  `ws/build/npu_profiler_sb` (sysbuild: CM52 + CM85 + APBL hosttool)

## Built-in models

| sel    | model                | size    | notes                          |
|--------|----------------------|---------|--------------------------------|
| `face` | FACE_S2D i8 1x320x320x1 | 392 KB | default, built in              |
| `add`  | ADD i8 1x56x56x24    | 12 KB   | sanity check, built in         |
| `mbv2` | MobileNetV2 i8 1x224x224x3 | 3.6 MB | `-DCONFIG_NPU_PROFILER_EMBED_MBV2=y` only; exceeds the 4 MB flash slot |
| `sd`   | from microSD         | any     | see card layout below          |

Input tensor is filled with a deterministic synthetic int8 pattern
(`prof input synth`, default) or read from the card (`prof input card`).

## Building

```sh
cd /home/zacchae/.synaptics/zephyr/ws
../zbuild west build -b sr257_rdk/sr257/cm85 -d build/npu_profiler_sb \
    -p always apps/npu_profiler --sysbuild
# Rev C boards: -b sr257_rdk@C/sr257/cm85
```

`zbuild` = guix shell wrapper with west/cmake/ninja/python + all the
python deps (see `/home/zacchae/.synaptics/zephyr/zbuild`).

Outputs (sysbuild):
- `build/npu_profiler_sb/out/apbl/hosttool/` — APBL host-tool kit
  (`syna_mcu_host_tool.py`, `hpcore.subimg.bin`, `ulpcore.subimg.bin`, keys)
- `build/npu_profiler_sb/out/mcuboot/eMMC/`  — flashed-boot eMMC subimages
- `build/npu_profiler_sb/out/mcuboot/XSPI/spi.bin` — packed OSPI NOR image

## Running (host boot, RAM only — no flashing, no SD card)

Board setup (SR257 RDK, Rev A shown):
1. SW8.1 OFF, SW8.2 OFF (JTAG+UART routed to on-board FT4232H)
2. Bootstrap to **UART boot (010)**: SW3 2-3 OFF, SW3 1-4 ON, JP1 open
   (Rev C: JP1 fitted) — or SPI slave (101) / USB (000) if those transports
   work on your host
3. Reset / power-cycle the board

Host (run from `build/npu_profiler_sb/out/apbl/hosttool/`):

```sh
HT=/home/zacchae/astra-hosttool/bin/syna-host-tool
# find the FTDI channel D (LP UART0 / CM85 console) ttyUSB port first
$HT --transport uart --port /dev/ttyUSB3 --baud 230400 --op ping
$HT --transport uart --port /dev/ttyUSB3 --baud 230400 --op apbl
$HT --transport uart --port /dev/ttyUSB3 --baud 230400 --op bootm52 ulpcore.subimg.bin
$HT --transport uart --port /dev/ttyUSB3 --baud 230400 --op bootm85 hpcore.subimg.bin
```

(`syna-host-tool` wrapper adds the guix libusb to the path for pyftdi;
the uart transport only needs pyserial + dialout group.)

Watch the console (channel D = LP UART0, CM85; channel C = ULP UART0, CM52):

```sh
stty -F /dev/ttyUSB3 115200 raw -echo &
cat /dev/ttyUSB3
# or:
python3 apps/npu_profiler/host/profiler_host.py listen --port /dev/ttyUSB3
```

Then in the shell:

```
prof status
prof model face      # or: add | mbv2 | sd
prof input synth     # or: card
prof runs 100
prof warmup 5
prof go              # -> PROFILER_JSON {...} line + summary
```

## JSON report fields

`evt, board, core, model, src (embedded|sd), model_bytes, load_ms,
input_ns, input (synthetic|card), warmup, runs, ok, fail,
min_us, max_us, mean_us, std_us, p50_us, p90_us, p99_us,
throughput_fps, cpu_mhz (from DT: 800 on SR257 RDK), tick_hz
(Zephyr system tick frequency, not the core clock)`

## First measured results (2026-11-24)

FACE_S2D int8 1x320x320x1, embedded, synthetic input, 800 MHz CM85:

| runs | mean   | std    | min    | max    | p99    | fps     |
|------|--------|--------|--------|--------|--------|---------|
|  20  | 4447.7 us | 4.1 us | 4440.7 | 4459.0 | 4459.0 | 224.83 |
| 100  | 4448.0 us | 4.7 us | 4436.9 | 4458.3 | 4458.3 | 224.82 |

Extremely tight distribution (±0.1%) — deterministic NPU timing.
100/100 runs OK, zero failures.

## Host-boot quirks (learned the hard way)

- **APBL SPI sessions must run at 1 MHz.** The host tool's 2 MHz
  default intermittently fails the first `bootm52` setup and then
  *wedges APBL* (no further ROM/APBL responses until power-cycle).
  `hostboot.sh` forces `ftdi_spi_clock_hz = 1000000` in the tool's
  `.cfg` before the sequence.
- The host tool exits 0 even on failed operations — verify output
  markers (`RUN_IMG acknowledged`, `RUN_IMG sent (no ACK wait)`,
  `bootloader.bin UPLOADED`).
- A board USB power brownout re-enumerates the FTDI + hub and resets
  the board to ROM SPI-slave mode automatically; `hostboot.sh`
  self-heals via full-sequence rounds.
- One console port, one reader: two `cat`s on the same tty split the
  byte stream between them and output is lost.
- **APBL takes ~12 s after the ROM handoff before its SPI slave
  answers** (flash probing). Send the first image only after a ping
  reports `Host connected to APBL` — a setup packet earlier wedges
  APBL's SPI slave until the next board reset. `hostboot.sh` polls
  for this and prompts for a button reset as fallback.

## microSD card layout (Phase 2)

Raw layout, written by the host tool (no filesystem needed):

```
LBA 0, offset 0: 64-byte header
  u32 magic  = 0x504E5953 ("SNYP", little-endian)
  u32 model_len
  u32 input_len   (0 = board uses synthetic input)
  u32 model_lba   (512-byte sectors)
  u32 input_lba
  u8  name[44]
model bytes at model_lba (VMFB), input bytes at input_lba (raw tensor)
```

```sh
python3 apps/npu_profiler/host/profiler_host.py make-card \
  --out /tmp/mbv2.img \
  --model synaptics/samples/drivers/npu/files/models/mbv2_1x224x224x3_i8/MobileNetV2_int8.vmfb \
  --name mbv2
sudo dd if=/tmp/mbv2.img of=/dev/mmcblk0 bs=512 conv=notrunc
# board:  prof model sd && prof input card && prof go
```

## Known host-environment issues (Guix)

- `dialout` group required for /dev/ttyUSB* (FT4232H console channels).
- This kernel (6.18.22-gnu) denies O_RDWR opens on /dev/bus/usb (usbfs)
  for unprivileged users -> pyftdi (SPI/USB transports) is blocked;
  the UART transport is unaffected. If the SPI/USB transports are ever
  needed, run the host tool as root or investigate the kernel fork.
- Prebuilt x86_64 host binaries (Zephyr SDK toolchain, genx_img, TORQ
  wheel tools) were patchelf'd to the system glibc 2.41 store path.

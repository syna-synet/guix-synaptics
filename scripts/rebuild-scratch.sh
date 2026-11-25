#!/bin/sh
# rebuild-scratch.sh — reconstruct the /tmp/torq-build scratch tree used to
# validate the TORQ host-build recipe (see CURRENT_STATE.md).
#
# Needs: network, ~20G in /tmp, `guix shell` working.
# Stages:
#   1) pinned non-recursive checkouts in /tmp/torq-explore
#   2) source tree assembled in /tmp/torq-build/src
#   3) configure  -> ./configure.sh
#   4) staged build -> ./build.sh
#   5) install    -> ./install.sh
set -e
E=/tmp/torq-explore
B=/tmp/torq-build
mkdir -p "$E" "$B"
cd "$E"

tc() { # <name> <url> <sha>
  [ -d "$1" ] || git clone -q --filter=blob:none "$2" "$1"
  (cd "$1" && git reset -q --hard 2>/dev/null || true
   git fetch -q --depth 1 origin "$3" && git checkout -q -f "$3")
  echo "$1 @ $3"
}

# --- pinned revisions (west manifest + in-tree FetchContent/gitlinks) ---
tc tc             https://github.com/synaptics-torq/torq-compiler.git b090bbd207da9182fc7a3edf751e08bd909c02f6
tc iree           https://github.com/synaptics-torq/iree.git         585aeccf0b7873983b38e5db8b28825c88699e65
tc llvm-p         https://github.com/iree-org/llvm-project.git       579b215ed2913f6d5cdbd0304a6245e67508c88a
tc torch-mlir     https://github.com/iree-org/torch-mlir.git         2ba1619a4780dc555e34ba8c12a4c61f9e5db440
tc stablehlo      https://github.com/iree-org/stablehlo.git          6fabd27b15885179a3b6a601ea1e4171f2ed2c91
tc flatcc         https://github.com/dvidelabs/flatcc.git            9362cd00f0007d8cbee7bff86e90fb4b6b227ff3
tc benchmark      https://github.com/google/benchmark.git            99bdb2127d1fa1cff444bbefb814e105c7d20c45
tc googletest     https://github.com/google/googletest.git           52204f78f94d7512df1f0f3bea1d47437a2c3a58
tc nanobind-src   https://github.com/wjakob/nanobind.git             cc860b2b771a0003ce70415fc56ea18f61b0a153
tc robin-map-src  https://github.com/Tessil/robin-map.git            4ec1bf19c6a96125ea22062f38c2cf5b958e448e
tc libbacktrace-src https://github.com/ianlancetaylor/libbacktrace.git b9e40069c0b47a722286b94eb5231f7f05c08713

# --- assemble the source tree ---
rm -rf "$B/src"
cp -a "$E/tc" "$B/src"

place() { # <repo> <sha> <dest>
  rm -rf "$3" && mkdir -p "$3"
  git -C "$1" archive "$2" | tar -x -C "$3"
  echo "placed $3"
}
I=$B/src/third_party/iree
place iree      585aeccf0b7873983b38e5db8b28825c88699e65 "$I"
# the big one (~2.3G; git archive fetches blobs on demand):
place llvm-p    579b215ed2913f6d5cdbd0304a6245e67508c88a "$I/third_party/llvm-project"
place torch-mlir 2ba1619a4780dc555e34ba8c12a4c61f9e5db440 "$I/third_party/torch-mlir"
place stablehlo 6fabd27b15885179a3b6a601ea1e4171f2ed2c91  "$I/third_party/stablehlo"
place flatcc    9362cd00f0007d8cbee7bff86e90fb4b6b227ff3  "$I/third_party/flatcc"
place benchmark 99bdb2127d1fa1cff444bbefb814e105c7d20c45  "$I/third_party/benchmark"
place googletest 52204f78f94d7512df1f0f3bea1d47437a2c3a58 "$I/third_party/googletest"

# Delete the Git-LFS pointer files standing in for the prebuilt cmodel /
# runtimes archives (per user instruction: no prebuilt binaries; the
# runtimes archives are rebuilt from llvm-project/runtimes in build.sh).
rm -f "$B/src/third_party/runtimes-prebuilt/"*.a
rm -f "$B/src/third_party/torq-hw/cm/x86_64-Linux/libtorq_cm.a" \
      "$B/src/third_party/torq-hw/cm/x86_64-Darwin/libtorq_cm.a"

# nanobind's one submodule (header-only robin-map)
rm -rf "$E/nanobind-src/ext"
mkdir -p "$E/nanobind-src/ext"
cp -a "$E/robin-map-src" "$E/nanobind-src/ext/robin_map"
rm -rf "$E/nanobind-src/ext/robin_map/.git"

# Apply the channel's source patches (same as the guix build's 'patch phase)
SCRIPT_DIR=$(dirname "$0")
patch -d "$B/src" -p1 < "$SCRIPT_DIR/synaptics/patches/torq-tools-link-order.patch"

# scratch recipe scripts (configure/build/install)
cp "$SCRIPT_DIR/scratch/configure.sh" "$SCRIPT_DIR/scratch/build.sh" \
   "$SCRIPT_DIR/scratch/install.sh" "$B/"
chmod +x "$B"/configure.sh "$B"/build.sh "$B"/install.sh

echo "scratch tree ready."
echo "next: $B/configure.sh  (already copied from scripts/scratch/) "
echo "      $B/build.sh      then $B/install.sh"

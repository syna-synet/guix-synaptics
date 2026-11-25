#!/bin/sh
set -e
cd /tmp/torq-build
rm -rf build
# Probe the store rpath using the guix-wrapped g++ driver (the clang
# driver does not inject store rpaths).
guix shell gcc binutils -- sh -c '
cd /tmp && echo "int main(){return 0;}" > rp.cpp
g++ rp.cpp -o rpbin
readelf -d rpbin | sed -n "s/.*\(RUNPATH\|RPATH\).*\[\(.*\)\].*/\2/p" > /tmp/torq-build/store-rpath.txt
'
RP=$(cat /tmp/torq-build/store-rpath.txt)
echo "store rpath: $RP"
guix shell cmake ninja clang lld binutils coreutils findutils diffutils gawk python python-nanobind patchelf file python-numpy linux-libre-headers \
-- sh -c '
set -e
cd /tmp/torq-build
cmake -S src -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath='"$RP"'" \
  -DCMAKE_MODULE_LINKER_FLAGS="-Wl,-rpath='"$RP"'" \
  -DCMAKE_SHARED_LINKER_FLAGS="-Wl,-rpath='"$RP"'" \
  -DIREE_ENABLE_SPLIT_DWARF=ON \
  -DIREE_ENABLE_THIN_ARCHIVES=ON \
  -DIREE_HAL_DRIVER_LOCAL_SYNC=ON \
  -DIREE_HAL_DRIVER_LOCAL_TASK=ON \
  -DIREE_BUILD_PYTHON_BINDINGS=ON \
  -DIREE_BUILD_TESTS=OFF \
  -DIREE_BUILD_SAMPLES=OFF \
  -DCMAKE_CXX_FLAGS=-Wno-c2y-extensions \
  -DTORQ_ENABLE_SIMULATOR=OFF \
  -DTORQ_ENABLE_AWS_FPGA=OFF \
  -DPython3_EXECUTABLE="$(which python3)" \
  -DFETCHCONTENT_SOURCE_DIR_NANOBIND=/tmp/torq-build/nanobind-src \
  -DFETCHCONTENT_SOURCE_DIR_LIBBACKTRACE_SRC=/tmp/torq-build/libbacktrace-src
'

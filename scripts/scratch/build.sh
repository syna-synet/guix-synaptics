#!/bin/sh
# Staged scratch build of the TORQ host toolchain:
#   1) bundled clang/clang++/ld.lld
#   2) runtimes (riscv32 + x86_64) against the bundled clang
#   3) stage the freestanding archives
#   4) the full build
set -e
cd /tmp/torq-build
J=-j12
RP=$(cat store-rpath.txt)
# The sandbox build gets kernel headers via the linux-libre-headers input's
# search paths; the guix shell does not export them, so set CPATH in the
# outer environment (guix shell passes it through).
KHDR=$(ls -d /gnu/store/*linux-libre-headers*/include | head -1)
export CPATH="$KHDR"

guix shell cmake ninja clang lld binutils coreutils findutils diffutils gawk gcc python python-pyyaml python-nanobind patchelf file python-numpy linux-libre-headers \
-- sh -c "
set -e
cd /tmp/torq-build
# The gcc package exports *_INCLUDE_PATH at the host glibc headers; that
# leaks into the freestanding runtimes try-compiles (riscv32 /
# x86_64-none-elf) and breaks them.  Unset for the whole run.  CPATH
# (kernel headers, from linux-libre-headers) must stay for the host build.
unset C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH OBJCPLUS_INCLUDE_PATH
echo "CPATH=[\$CPATH]"
echo '===== stage 1: bundled clang/lld'
cmake --build build --target clang lld $J
[ -e build/third_party/iree/llvm-project/bin/ld.lld ] || ln -s lld build/third_party/iree/llvm-project/bin/ld.lld
ls -la build/third_party/iree/llvm-project/bin/clang* build/third_party/iree/llvm-project/bin/ld.lld

echo '===== stage 2a: runtimes riscv32'
cmake -S src/third_party/iree/third_party/llvm-project/runtimes \
      -B rt-riscv -G Ninja \
      -DIREE_BUILD_DIR=/tmp/torq-build/build \
      -DCMAKE_TOOLCHAIN_FILE=/tmp/torq-build/src/scripts/toolchain.riscv.cmake \
      -DLLVM_ENABLE_RUNTIMES=libc\;compiler-rt \
      -DLLVM_INCLUDE_DOCS=OFF \
      -DCOMPILER_RT_BAREMETAL_BUILD=ON \
      -DTEST_COMPILE_ONLY=ON \
      -DLLVM_DEFAULT_TARGET_TRIPLE=riscv32-none-elf \
      -DLLVM_INCLUDE_TESTS=OFF \
      -DCMAKE_BUILD_TYPE=Release \
      -DLLVM_LIBC_FULL_BUILD=ON \
      -DLIBC_CONF_THREAD_MODE=LIBC_THREAD_MODE_SINGLE \
      -DLIBC_TARGET_TRIPLE=riscv32-none-elf \
      -DCMAKE_EXE_LINKER_FLAGS=\"-Wl,-rpath=$RP\" \
      -DCMAKE_MODULE_LINKER_FLAGS=\"-Wl,-rpath=$RP\" \
      -DCMAKE_SHARED_LINKER_FLAGS=\"-Wl,-rpath=$RP\"
cmake --build rt-riscv $J

echo '===== stage 2b: runtimes x86_64'
cmake -S src/third_party/iree/third_party/llvm-project/runtimes \
      -B rt-x86 -G Ninja \
      -DIREE_BUILD_DIR=/tmp/torq-build/build \
      -DCMAKE_TOOLCHAIN_FILE=/tmp/torq-build/src/scripts/toolchain.x86.cmake \
      -DLLVM_ENABLE_RUNTIMES=compiler-rt \
      -DLLVM_INCLUDE_DOCS=OFF \
      -DCOMPILER_RT_BAREMETAL_BUILD=ON \
      -DTEST_COMPILE_ONLY=ON \
      -DLLVM_DEFAULT_TARGET_TRIPLE=x86_64-unknown-elf \
      -DLLVM_INCLUDE_TESTS=OFF \
      -DCMAKE_BUILD_TYPE=Release \
      -DCOMPILER_RT_BUILD_BUILTINS=ON \
      -DCOMPILER_RT_BUILD_SANITIZERS=OFF \
      -DCOMPILER_RT_BUILD_XRAY=OFF \
      -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
      -DCOMPILER_RT_BUILD_PROFILE=OFF \
      -DCOMPILER_RT_BUILD_MEMPROF=OFF \
      -DCOMPILER_RT_BUILD_ORC=OFF \
      -DCMAKE_EXE_LINKER_FLAGS=\"-Wl,-rpath=$RP\" \
      -DCMAKE_MODULE_LINKER_FLAGS=\"-Wl,-rpath=$RP\" \
      -DCMAKE_SHARED_LINKER_FLAGS=\"-Wl,-rpath=$RP\"
cmake --build rt-x86 $J

echo '===== stage 3: place archives'
cp rt-riscv/compiler-rt/lib/generic/libclang_rt.builtins-riscv32.a src/third_party/runtimes-prebuilt/
cp rt-riscv/libc/lib/libc.a src/third_party/runtimes-prebuilt/
cp rt-riscv/libc/lib/libm.a src/third_party/runtimes-prebuilt/
cp rt-x86/compiler-rt/lib/generic/libclang_rt.builtins-x86_64.a src/third_party/runtimes-prebuilt/
ls -la src/third_party/runtimes-prebuilt/

echo '===== stage 4a: torq tablegen pre-pass (race fix)'
cmake --build build --target \
  iree_target_torq_Codegen_PassesIncGen_target \
  iree_target_torq_Conversions_LinalgToTorqHL_PassesIncGen_target \
  iree_target_torq_Conversions_TorqHLToLinalg_PassesIncGen_target \
  iree_target_torq_Conversions_TorqHLToTorqHW_PassesIncGen_target \
  iree_target_torq_Conversions_TosaToLinalg_PassesIncGen_target \
  iree_target_torq_Conversions_TosaToTorqHL_PassesIncGen_target \
  iree_target_torq_Dialect_TorqHL_TorqHLAttrDefGen_target \
  iree_target_torq_Dialect_TorqHL_TorqHLDialectGen_target \
  iree_target_torq_Dialect_TorqHL_TorqHLOpsGen_target \
  iree_target_torq_Dialect_TorqHW_TorqHWAttrDefGen_target \
  iree_target_torq_Dialect_TorqHW_TorqHWDialectGen_target \
  iree_target_torq_Dialect_TorqHW_TorqHWOpsGen_target \
  iree_target_torq_Transforms_Linalg_PassesIncGen_target \
  iree_target_torq_Transforms_TorqHL_PassesIncGen_target $J

echo '===== stage 4b: full build'
cmake --build build $J
echo BUILD-DONE
" > build.log 2>&1

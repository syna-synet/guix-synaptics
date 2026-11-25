#!/bin/sh
# Assemble out/ (FHS) and release/ (wheel-contents layout) from the build tree.
set -e
cd /tmp/torq-build
TOP=build
IREE=build/third_party/iree
SRC=src
OUT=out
REL=release
PY=lib/python3.12/site-packages
rm -rf $OUT $REL

mkdir -p $OUT/bin $OUT/lib $OUT/$PY $REL

# --- python trees (dereference the torq symlinks) ------------------------
# compiler build tree: iree/{build,compiler} + torq/{compiler,_compiler_libs}
cp -rL $IREE/compiler/bindings/python/iree $OUT/$PY/
cp -rL $IREE/compiler/bindings/python/torq $OUT/$PY/
# runtime build tree: iree/{_runtime,_runtime_libs,runtime} + torq/{runtime,_runtime_libs}
# merge runtime iree/ into compiler iree/ (adds _runtime, _runtime_libs, runtime)
cp -rL $IREE/runtime/bindings/python/iree/. $OUT/$PY/iree/
cp -rL $IREE/runtime/bindings/python/torq/. $OUT/$PY/torq/

# source-tree python additions
mkdir -p $OUT/$PY/torq
[ -d $SRC/python/torq/lab ] && cp -rL $SRC/python/torq/lab $OUT/$PY/torq/
[ -d $SRC/python/torq/gen_config ] && cp -rL $SRC/python/torq/gen_config $OUT/$PY/torq/
# The tf integration python ships in the wheel from the SOURCE tree
# (the build tree only carries it when the tf integration was built).
TF_SRC=$SRC/third_party/iree/integrations/tensorflow/python_projects/iree_tf
if [ -d $TF_SRC/iree/tools/tf ]; then
  mkdir -p $OUT/$PY/iree/tools
  cp -rL $TF_SRC/iree/tools/tf $OUT/$PY/iree/tools/
fi
cp $SRC/requirements.txt $OUT/$PY/ 2>/dev/null || true

# --- tools ----------------------------------------------------------------
# Note: the compiler tools (iree-compile, ..., torq-compile) all land in
# $IREE/tools/ in the build tree; torq-run-module in $TOP/runtime/tools/.
for t in iree-compile iree-opt iree-link iree-lld iree-run-module \
         iree-c-embed-data iree-flatcc-cli iree-benchmark-executable \
         iree-benchmark-module iree-convert-parameters iree-cpuinfo \
         iree-create-parameters iree-dump-module iree-dump-parameters \
         torq-compile; do
  if [ -f $IREE/tools/$t ]; then cp $IREE/tools/$t $OUT/bin/; fi
  if [ -f $IREE/compiler/bindings/python/iree/compiler/_mlir_libs/$t ]; then
    cp $IREE/compiler/bindings/python/iree/compiler/_mlir_libs/$t $OUT/bin/ 2>/dev/null || true
  fi
done
[ -f $TOP/runtime/tools/torq-run-module ] && cp $TOP/runtime/tools/torq-run-module $OUT/bin/

# --- torq native-lib packaging (mirrors runtime/setup.py wheel step) ----
# torq/_compiler_libs/torq-compile
mkdir -p $OUT/$PY/torq/_compiler_libs
cp $IREE/tools/torq-compile $OUT/$PY/torq/_compiler_libs/
# torq/_runtime_libs/{__init__.py (from source), torq-run-module}
mkdir -p $OUT/$PY/torq/_runtime_libs
cp $SRC/runtime/bindings/python/torq/_runtime_libs/__init__.py $OUT/$PY/torq/_runtime_libs/
cp $TOP/runtime/tools/torq-run-module $OUT/$PY/torq/_runtime_libs/

# --- lib ------------------------------------------------------------------
cp $IREE/lib/libIREECompiler.so $OUT/lib/

# --- release output (wheel contents layout) -------------------------------
cp -r $OUT/$PY/iree $REL/
cp -r $OUT/$PY/torq $REL/
[ -f $OUT/$PY/requirements.txt ] && cp $OUT/$PY/requirements.txt $REL/
# firmware-required symlinks (prepare_torq_release.cmake CREATE_LINK step)
for t in iree-compile iree-opt iree-link iree-lld torq-compile; do
  ln -sf ../compiler/_mlir_libs/$t $REL/iree/_runtime_libs/$t 2>/dev/null || true
done

find $OUT $REL -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true

echo "=== out/bin:"; ls $OUT/bin
echo "=== out/lib:"; ls -la $OUT/lib | head
echo "=== release top:"; ls $REL
echo "=== release/iree/_runtime_libs:"; ls $REL/iree/_runtime_libs
echo "=== release/iree/compiler/_mlir_libs:"; ls $REL/iree/compiler/_mlir_libs | head -20

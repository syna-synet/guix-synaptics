#!/run/current-system/profile/bin/bash
# verify-torq-build.sh NEW_OUT NEW_RELEASE [BUILD_LOG]
#
# Post-build verification for torq-compiler (session-6 checklist):
#   1. file lists (regular files + symlinks+targets) vs the old GOOD
#      outputs, exactly (same sources, same recipe);
#   2. text-file hashes exact; binary sizes (binary hashes may differ:
#      split-dwarf debug info embeds the per-drv build dir);
#   3. ELF sanity: PT_GNU_STACK RW (execstack cleared) on every ELF,
#      no cmodel artifacts anywhere (libcoralnpu*, libtorq_cm.a,
#      runtimes-prebuilt);
#   4. tools run: out/bin/torq-compile + release firmware-symlinked
#      copies --version;
#   5. validate-runpath phase succeeded (if BUILD_LOG given);
#   6. E2E smoke (both layouts) via scripts/e2e-smoke.py.
#
# Exit 0 = all PASS.

set -u
cd "$(dirname "$0")/.."
ROOT=$PWD

NEW_OUT=$1
NEW_REL=$2
LOG=${3:-}

OLD_OUT=/gnu/store/x9i7536qfqipyp8ijsai3gilg06r6vjk-torq-compiler-2.3.1
OLD_REL=/gnu/store/7b5ibpb0smfk3nhwdza8gcmrklh1mm92-torq-compiler-2.3.1-release

PY=/gnu/store/fg57qxli2l7ppc8198vfckln7jimsjl7-python-3.11.14/bin/python3
NUMPY=/gnu/store/y4c77aarfd1lkxvsbqw89caf2iv4aphw-python-numpy-1.26.4/lib/python3.11/site-packages
MLDT=/gnu/store/33vbg25b3b2xgjgnyzhg780bg9z7wkay-python-ml-dtypes-0.5.3/lib/python3.11/site-packages
export READELF=$(command -v readelf || echo /gnu/store/jkw2flqvva3vz0045k9c9xbjrjmmmyld-binutils-2.44/bin/readelf)

PASS=0; FAIL=0
ok()   { echo "PASS: $*"; PASS=$((PASS+1)); }
bad()  { echo "FAIL: $*"; FAIL=$((FAIL+1)); }
check(){ # check <desc> <cmd...>
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}

for d in "$NEW_OUT" "$NEW_REL" "$OLD_OUT" "$OLD_REL"; do
  [ -d "$d" ] || { echo "FATAL: missing dir $d"; exit 2; }
done

# --- 1. file lists -----------------------------------------------------
list_files() { (cd "$1" && find . -type f | LC_ALL=C sort); }
list_links() { (cd "$1" && find . -type l -printf '%p -> %l\n' | LC_ALL=C sort); }

diff <(list_files "$OLD_OUT") <(list_files "$NEW_OUT") > /tmp/vfy-out-files.diff
if [ -s /tmp/vfy-out-files.diff ]; then
  bad "out/ file list differs from old good output"; head -20 /tmp/vfy-out-files.diff
else
  ok "out/ file list identical ($(list_files "$NEW_OUT" | wc -l) files)"
fi

diff <(list_files "$OLD_REL") <(list_files "$NEW_REL") > /tmp/vfy-rel-files.diff
if [ -s /tmp/vfy-rel-files.diff ]; then
  bad "release/ file list differs from old good output"; head -20 /tmp/vfy-rel-files.diff
else
  ok "release/ file list identical ($(list_files "$NEW_REL" | wc -l) files)"
fi

diff <(list_links "$OLD_REL") <(list_links "$NEW_REL") > /tmp/vfy-rel-links.diff
if [ -s /tmp/vfy-rel-links.diff ]; then
  bad "release/ symlinks (firmware) differ"; head /tmp/vfy-rel-links.diff
else
  ok "release/ symlinks identical ($(list_links "$NEW_REL" | wc -l) links)"
fi

# --- 2. content --------------------------------------------------------
# text files: exact hash match
hash_texts() { # $1=dir  ; prints "hash  relpath" for regular text files
  (cd "$1" && find . -type f \( -name '*.py' -o -name '*.txt' -o -name '*.md' \) -print0 \
   | xargs -0 sha256sum | LC_ALL=C sort -k2)
}
if diff <(hash_texts "$OLD_OUT") <(hash_texts "$NEW_OUT") > /tmp/vfy-out-texts.diff; then
  ok "out/ text files hash-identical ($(hash_texts "$NEW_OUT" | wc -l) files)"
else
  bad "out/ text files differ"; head -10 /tmp/vfy-out-texts.diff
fi
if diff <(hash_texts "$OLD_REL") <(hash_texts "$NEW_REL") > /tmp/vfy-rel-texts.diff; then
  ok "release/ text files hash-identical ($(hash_texts "$NEW_REL" | wc -l) files)"
else
  bad "release/ text files differ"; head -10 /tmp/vfy-rel-texts.diff
fi

# binaries: sizes (hashes may differ via debug path embedding)
size_list() { (cd "$1" && find . -type f -print0 | xargs -0 stat -c '%s %n' | LC_ALL=C sort -k2); }
if diff <(size_list "$OLD_OUT") <(size_list "$NEW_OUT") > /tmp/vfy-out-sizes.diff; then
  ok "out/ file sizes identical"
else
  bad "out/ file sizes differ"; head -10 /tmp/vfy-out-sizes.diff
fi
if diff <(size_list "$OLD_REL") <(size_list "$NEW_REL") > /tmp/vfy-rel-sizes.diff; then
  ok "release/ file sizes identical"
else
  bad "release/ file sizes differ"; head -10 /tmp/vfy-rel-sizes.diff
fi

# --- 3. ELF sanity ------------------------------------------------------
elf_count() { # count ELFs in dir (readelf -h probe)
  (cd "$1" && find . -type f -print0 |
   xargs -0 -n1 sh -c '$READELF -h "$1" >/dev/null 2>&1 && echo e' _ ) | grep -c .
}
stack_bad() { # count ELFs with executable stack
  (cd "$1" && find . -type f -print0 |
   xargs -0 -n1 sh -c '$READELF -W -h "$1" >/dev/null 2>&1 && \
     $READELF -W -l "$1" 2>/dev/null | grep -q "GNU_STACK.*RWE" && echo e' _ ) | grep -c .
}
no_cmodel() { # no cmodel artifacts
  [ -z "$(cd "$1" && find . \( -name 'libcoralnpu*' -o -name 'libtorq_cm.a' -o -name '*runtimes-prebuilt*' \) -print -quit)" ]
}
n=$(elf_count "$NEW_OUT"); sb=$(stack_bad "$NEW_OUT")
[ "$n" -gt 0 ] || bad "out/: ELF count is 0 (probe broken?)"
[ "$sb" -eq 0 ] && ok "out/: no executable-stack ELFs ($n ELFs checked)" || bad "out/: $sb ELFs still have execstack"
n=$(elf_count "$NEW_REL"); sb=$(stack_bad "$NEW_REL")
[ "$n" -gt 0 ] || bad "release/: ELF count is 0 (probe broken?)"
[ "$sb" -eq 0 ] && ok "release/: no executable-stack ELFs ($n ELFs checked)" || bad "release/: $sb ELFs still have execstack"
check "out/: no cmodel artifacts" no_cmodel "$NEW_OUT"
check "release/: no cmodel artifacts" no_cmodel "$NEW_REL"

# --- 4. tools run -------------------------------------------------------
check "out/bin/torq-compile --version" "$NEW_OUT/bin/torq-compile" --version
check "release torq-compile (via _compiler_libs)" "$NEW_REL/torq/_compiler_libs/torq-compile" --version
check "release iree-compile (firmware symlink)" "$NEW_REL/iree/_runtime_libs/iree-compile" --version

# --- 5. validate-runphase in log ----------------------------------------
if [ -n "$LOG" ]; then
  if grep -q "^phase .validate-runpath. succeeded" "$LOG"; then
    ok "build log: phase validate-runpath succeeded"
  else
    bad "build log: no 'phase validate-runpath succeeded'"
  fi
fi

# --- 6. E2E smoke --------------------------------------------------------
"$PY" scripts/e2e-smoke.py "$NEW_OUT/lib/python3.11/site-packages" "$NUMPY" "$MLDT" \
  > /tmp/vfy-e2e-out.log 2>&1 \
  && ok "E2E smoke (out layout)" || { bad "E2E smoke (out layout)"; tail -5 /tmp/vfy-e2e-out.log; }
"$PY" scripts/e2e-smoke.py "$NEW_REL" "$NUMPY" "$MLDT" \
  > /tmp/vfy-e2e-rel.log 2>&1 \
  && ok "E2E smoke (release layout)" || { bad "E2E smoke (release layout)"; tail -5 /tmp/vfy-e2e-rel.log; }

echo
echo "== verify: $PASS passed, $FAIL failed =="
exit $((FAIL > 0))

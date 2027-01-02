#!/usr/bin/env bash
# Builds the translator library that install_translator.sh puts into x86Sim, from our copies
# of the sources at the commits of tool/versions.env, and lays out what is published of it.
#
# In order: whuppi/x86sim at X86SIM_SOURCE_COMMIT, with whuppi/dynarmic at
# X86SIM_TRANSLATOR_COMMIT in its external/dynarmic; x86Sim's own list of build packages;
# the translator's tests on that source, which must pass; libarm64jit.so as x86Sim's build
# makes it, without its debug information; then the output folder: the library, the x86Sim
# version it is for, SOURCES.txt and the licences. The library is x86Sim's code, which is
# GPL-3.0-or-later, linked with dynarmic and its libraries, so it is published with their
# licences and the exact sources.
#
# Runs on ubuntu-24.04, on a throwaway runner: x86Sim's package script runs as root.
#
# Overrides for the offline test (build_translator_test.sh):
#   X86SIM_PINS      the file of pins (default tool/versions.env)
#   X86SIM_AS_ROOT   the command that runs the package script as root (default sudo)
#
# Usage: build_translator.sh <work folder> <output folder>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
# The file of pins is the repository's own, or a test's.
# shellcheck source=/dev/null
source "${X86SIM_PINS:-$CI_ROOT/tool/versions.env}"
export BOUNDED_SUBJECT=x86sim

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

[ $# -eq 2 ] || { echo "usage: $0 <work folder> <output folder>" >&2; exit 2; }
for pin in X86SIM_VERSION X86SIM_SOURCE_COMMIT X86SIM_TRANSLATOR_COMMIT; do
  [ -n "${!pin:-}" ] || die "tool/versions.env pins no $pin"
done
work="$1" out="$2"
rm -rf "${work:?}" "${out:?}"
mkdir -p "$work" "$out/licenses"
work="$(cd "$work" && pwd)"
source="$work/x86sim"
translator="$source/external/dynarmic"

# at_commit <folder> <repository> <commit>: the folder holds that commit of our copy.
at_commit() {
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "https://github.com/whuppi/$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
  [ "$(git -C "$1" rev-parse HEAD)" = "$3" ] || die "$2 did not give the commit $3"
}
at_commit "$source" x86sim "$X86SIM_SOURCE_COMMIT"
rm -rf "${translator:?}"
at_commit "$translator" dynarmic "$X86SIM_TRANSLATOR_COMMIT"
git -C "$translator" submodule update -q --init --recursive

$(as_root X86SIM) bash "$source/build/release/deps-ubuntu.sh"
bash "$CI_ROOT/tool/ci/apt_install.sh" libboost-dev ninja-build

cmake -S "$translator" -B "$work/tests" -G Ninja -DCMAKE_BUILD_TYPE=Release -DDYNARMIC_FRONTENDS=A64 \
  -DDYNARMIC_TESTS=ON -DDYNARMIC_TESTS_USE_UNICORN=0 -DDYNARMIC_WARNINGS_AS_ERRORS=OFF
cmake --build "$work/tests" --target dynarmic_tests
tests="$(find "$work/tests" -name dynarmic_tests -type f -perm -u+x | sed -n 1p)"
[ -n "$tests" ] || die "the translator's tests were not built"
bounded "$X86SIM_TESTS_LIMIT" "$tests" || die "the translator's tests failed"

cmake -S "$source/linux/arm64jit" -B "$work/jit" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
ninja -C "$work/jit" arm64jit
cp "$work/jit/libarm64jit.so" "$out/libarm64jit.so"
strip --strip-debug "$out/libarm64jit.so"

printf '%s\n' "$X86SIM_VERSION" > "$out/x86sim-version"
cat > "$out/SOURCES.txt" <<EOF
libarm64jit.so for x86Sim $X86SIM_VERSION, built from:
  https://github.com/whuppi/x86sim at $X86SIM_SOURCE_COMMIT
  https://github.com/whuppi/dynarmic at $X86SIM_TRANSLATOR_COMMIT, with the submodules it names
by actions/capabilities/x86sim/build_translator.sh of whuppi/ci.
x86Sim is GPL-3.0-or-later; dynarmic is 0BSD; the others are in licenses/.
EOF

# license <name> <file>: one licence text, which must be there.
license() {
  [ -f "$2" ] || die "no licence text at $2"
  cp "$2" "$out/licenses/$1"
}
license x86sim-LICENSE "$source/LICENSE"
license x86sim-NOTICE "$source/NOTICE"
license dynarmic-LICENSE "$translator/LICENSE.txt"
# Every library linked into it carries its own text, under a name that differs by project.
for folder in "$translator"/externals/{fmt,mcl,robin-map,xbyak,zycore,zydis} "$source"/linux/arm64jit/third_party/*/; do
  folder="${folder%/}"
  found=""
  for file in "$folder"/LICENSE* "$folder"/COPYRIGHT* "$folder"/COPYING* "$folder"/README.x86sim; do
    [ -f "$file" ] || continue  # passes: a name pattern that matched nothing; a folder with no text dies below
    found=yes
    cp "$file" "$out/licenses/${folder##*/}-${file##*/}"
  done
  [ -n "$found" ] || die "no licence text in $folder"
done
echo "x86sim: the translator for x86Sim $X86SIM_VERSION is in $out"

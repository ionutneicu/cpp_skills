#!/usr/bin/env bash
# Compile (and where possible run) the C++ examples inside the skills.
#
#   scripts/check-examples.sh [SKILL...]          all skills when none given
#
# Per skill:
#   * Every fenced block opened with ```cpp check in SKILL.md is concatenated,
#     in order, into build/<skill>/example.hpp (with #line markers, so compiler
#     errors point at SKILL.md lines).
#   * example.hpp is compiled as one translation unit. With a system GoogleTest
#     it is linked against gmock_main and its TESTs run; with the bundled
#     stand-in (tools/gtest-shim) it is compiled only, because the stand-in
#     does not implement mock actions or expectations.
#   * Each skills/<skill>/tests/*.cpp is built and run. These include
#     "example.hpp" and supply their own main().
#   * Optional skills/<skill>/tests/cxxflags adds compiler flags (one line).
#
# Environment:
#   CXX=g++            compiler (default: c++)
#   CXXSTD=c++20       language standard
#   GTEST=auto         auto | system | shim
#   SANITIZE=          e.g. thread, or address,undefined
#   TEST_TIMEOUT=300   seconds per test binary
#   BUILD_DIR=build
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

CXX="${CXX:-c++}"
CXXSTD="${CXXSTD:-c++20}"
GTEST="${GTEST:-auto}"
SANITIZE="${SANITIZE:-}"
TEST_TIMEOUT="${TEST_TIMEOUT:-300}"
BUILD_DIR="${BUILD_DIR:-build}"
GTEST_LIBS="${GTEST_LIBS:--lgmock -lgtest}"

base_flags=(-std="$CXXSTD" -Wall -Wextra -Wno-unused-parameter -pthread -g)
[ -n "$SANITIZE" ] && base_flags+=(-O1 -fno-omit-frame-pointer -fsanitize="$SANITIZE") || base_flags+=(-O1)

if [ "$GTEST" = auto ]; then
  probe="$(mktemp -d)"
  printf '#include <gmock/gmock.h>\nint main(){}\n' > "$probe/p.cpp"
  if "$CXX" -std="$CXXSTD" "$probe/p.cpp" -o "$probe/p" $GTEST_LIBS -pthread >/dev/null 2>&1; then GTEST=system; else GTEST=shim; fi
  rm -rf "$probe"
fi
case "$GTEST" in
  system) gtest_inc=(); echo "GoogleTest: system ($GTEST_LIBS)" ;;
  shim)   gtest_inc=(-I"$repo/tools/gtest-shim"); echo "GoogleTest: not found, using compile-only stand-in (tools/gtest-shim)" ;;
  *) echo "GTEST must be auto, system or shim" >&2; exit 2 ;;
esac
[ -n "$SANITIZE" ] && echo "Sanitizer: $SANITIZE"

if [ $# -gt 0 ]; then skills=("$@"); else
  skills=(); for f in skills/*/SKILL.md; do skills+=("$(basename "$(dirname "$f")")"); done
fi

run() {  # run BINARY: with timeout when available
  if command -v timeout >/dev/null 2>&1; then timeout "$TEST_TIMEOUT" "$1"; else "$1"; fi
}

failed=0; checked=0
for skill in "${skills[@]}"; do
  src="skills/$skill/SKILL.md"
  [ -f "$src" ] || { echo "no such skill: $skill" >&2; failed=1; continue; }
  out="$BUILD_DIR/$skill"; mkdir -p "$out"

  python3 - "$src" "$out/example.hpp" <<'EOF'
import sys
src, dst = sys.argv[1], sys.argv[2]
lines = open(src).read().split("\n")
parts, i = [], 0
while i < len(lines):
    if lines[i].strip() == "```cpp check":
        start = i + 2  # 1-based line number of the first code line
        i += 1
        body = []
        while i < len(lines) and lines[i].strip() != "```":
            body.append(lines[i]); i += 1
        parts.append(f'#line {start} "{src}"\n' + "\n".join(body))
    i += 1
open(dst, "w").write(("#pragma once\n" + "\n".join(parts) + "\n") if parts else "")
EOF

  extra=()
  [ -f "skills/$skill/tests/cxxflags" ] && read -r -a extra < "skills/$skill/tests/cxxflags"
  # ${a[@]+"${a[@]}"} keeps empty arrays safe under set -u on bash < 4.4 (macOS)
  flags=("${base_flags[@]}" ${extra[@]+"${extra[@]}"} ${gtest_inc[@]+"${gtest_inc[@]}"} -I"$out")
  tests=(); for t in "skills/$skill/tests/"*.cpp; do [ -e "$t" ] && tests+=("$t"); done

  if [ ! -s "$out/example.hpp" ] && [ ${#tests[@]} -eq 0 ]; then
    echo "-- $skill: no \`\`\`cpp check blocks or tests, skipped"; continue
  fi
  checked=$((checked + 1))

  if [ -s "$out/example.hpp" ]; then
    printf '#include "example.hpp"\n' > "$out/example.cpp"
    if [ "$GTEST" = system ]; then
      if "$CXX" "${flags[@]}" "$out/example.cpp" -o "$out/example" -lgmock_main $GTEST_LIBS \
         && run "$out/example"; then echo "ok $skill: examples compiled and TESTs passed"
      else echo "FAIL $skill: examples"; failed=1; fi
    else
      if "$CXX" "${flags[@]}" -fsyntax-only "$out/example.cpp"; then echo "ok $skill: examples compile"
      else echo "FAIL $skill: examples do not compile"; failed=1; fi
    fi
  fi

  for t in "${tests[@]}"; do
    bin="$out/$(basename "$t" .cpp)"
    libs=(); [ "$GTEST" = system ] && read -r -a libs <<< "$GTEST_LIBS"
    if "$CXX" "${flags[@]}" "$t" -o "$bin" ${libs[@]+"${libs[@]}"} && run "$bin"; then echo "ok $skill: $(basename "$t")"
    else echo "FAIL $skill: $(basename "$t")"; failed=1; fi
  done
done

echo "$checked skill(s) checked"
exit "$failed"

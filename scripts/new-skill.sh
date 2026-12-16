#!/usr/bin/env bash
# Scaffold a new skill from templates/SKILL.md.
#
#   scripts/new-skill.sh NAME "DESCRIPTION: what it does and when to use it"
#
# NAME: lowercase letters, digits and hyphens, at most 64 characters (e.g. cpp-error-handling).
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
die() { echo "new-skill.sh: $*" >&2; exit 1; }

[ $# -ge 1 ] || { sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 1; }
name="$1"
description="${2:-TODO: what this skill does, then \"Use when ...\" with the situations that should trigger it.}"

[[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || die "name must be lowercase letters, digits and single hyphens"
[ "${#name}" -le 64 ] || die "name is longer than 64 characters"
dir="$repo/skills/$name"
[ ! -e "$dir" ] || die "skills/$name already exists"

# Title: cpp-error-handling -> Cpp Error Handling (edit freely afterwards)
title="$(echo "$name" | sed -E 's/(^|-)([a-z])/\1\u\2/g; s/-/ /g')"

mkdir -p "$dir"
NAME="$name" TITLE="$title" DESCRIPTION="$description" python3 - "$repo/templates/SKILL.md" "$dir/SKILL.md" <<'EOF'
import os, sys
s = open(sys.argv[1]).read()
for key in ("NAME", "TITLE", "DESCRIPTION"):
    s = s.replace("{{" + key.lower() + "}}", os.environ[key])
open(sys.argv[2], "w").write(s)
EOF

cat <<EOF
Created skills/$name/SKILL.md

Next:
  1. Write the skill (see CONTRIBUTING.md). Mark compilable examples with \`\`\`cpp check.
  2. Optional runtime tests: skills/$name/tests/*.cpp (#include "example.hpp"),
     extra compiler flags in skills/$name/tests/cxxflags.
  3. Add a row for \`$name\` to the Skills table in README.md.
  4. make check
EOF

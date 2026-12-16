#!/usr/bin/env bash
# Install the skills in this repo for Claude Code, without the plugin system.
#
#   scripts/install.sh user    [--copy] [--only a,b]   -> ~/.claude/skills/        (all your projects)
#   scripts/install.sh project DIR [--copy] [--only a,b] -> DIR/.claude/skills/    (one project, commit it)
#   scripts/install.sh uninstall user | uninstall project DIR
#   scripts/install.sh list
#
# Default is a symlink per skill, so `git pull` here updates every install.
# Links into a project are relative when this repo sits inside it (git submodule),
# so they survive clones. --copy writes plain files instead (vendoring).
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
marker=".installed-from-cpp-skills"

die()  { echo "install.sh: $*" >&2; exit 1; }
usage() { sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

relpath() {  # relpath TARGET FROM_DIR
  if realpath --relative-to=/ / >/dev/null 2>&1; then
    realpath --relative-to="$2" "$1"
  else
    python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$1" "$2"
  fi
}

all_skills() {
  for f in "$repo"/skills/*/SKILL.md; do [ -e "$f" ] && basename "$(dirname "$f")"; done
}

# Remove links into this repo whose skill no longer exists (renamed or deleted).
prune_stale() {
  local dest="$1" entry target
  for entry in "$dest"/*; do
    [ -L "$entry" ] || continue
    target="$(readlink -f "$entry" || true)"
    case "$target" in
      "$repo"/*) [ -e "$target/SKILL.md" ] || { rm "$entry"; echo "removed stale $(basename "$entry")"; } ;;
    esac
  done
}

do_install() {
  local dest="$1" mode="$2" only="$3" project_root="$4" name src entry link
  mkdir -p "$dest"
  local names
  if [ -n "$only" ]; then names="${only//,/ }"; else names="$(all_skills)"; fi
  for name in $names; do
    src="$repo/skills/$name"
    [ -f "$src/SKILL.md" ] || die "no skill named '$name' (see: scripts/install.sh list)"
    entry="$dest/$name"
    if [ -e "$entry" ] || [ -L "$entry" ]; then
      if [ -L "$entry" ]; then rm "$entry"
      elif [ -f "$entry/$marker" ]; then rm -rf "$entry"
      else echo "skip $name: $entry exists and was not installed by this script" >&2; continue
      fi
    fi
    if [ "$mode" = copy ]; then
      cp -R "$src" "$entry"
      rm -rf "$entry/tests"
      { echo "repo: $(git -C "$repo" remote get-url origin 2>/dev/null || echo "$repo")"
        echo "commit: $(git -C "$repo" rev-parse --short HEAD 2>/dev/null || echo unknown)"
      } > "$entry/$marker"
      echo "copied $name"
    else
      link="$src"
      if [ -n "$project_root" ]; then
        case "$src" in "$project_root"/*) link="$(relpath "$src" "$dest")" ;; esac
      fi
      ln -s "$link" "$entry"
      echo "linked $name -> $link"
    fi
  done
  prune_stale "$dest"
}

do_uninstall() {
  local dest="$1" entry target
  [ -d "$dest" ] || { echo "nothing installed in $dest"; return; }
  for entry in "$dest"/*; do
    if [ -L "$entry" ]; then
      target="$(readlink -f "$entry" || true)"
      case "$target" in "$repo"/*) rm "$entry"; echo "removed $(basename "$entry")" ;; esac
    elif [ -f "$entry/$marker" ]; then
      rm -rf "$entry"; echo "removed $(basename "$entry")"
    fi
  done
}

[ $# -ge 1 ] || usage 1
cmd="$1"; shift
mode=link; only=""; dir=""
parse_opts() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --copy) mode=copy ;;
      --only) [ $# -ge 2 ] || die "--only needs a comma-separated list"; only="$2"; shift ;;
      -h|--help) usage 0 ;;
      -*) die "unknown option $1" ;;
      *) [ -z "$dir" ] || die "unexpected argument $1"; dir="$1" ;;
    esac
    shift
  done
}

case "$cmd" in
  user)
    parse_opts "$@"; [ -z "$dir" ] || die "'user' takes no directory"
    do_install "$HOME/.claude/skills" "$mode" "$only" "" ;;
  project)
    parse_opts "$@"; [ -n "$dir" ] || die "'project' needs the project directory"
    root="$(cd "$dir" && pwd)"
    do_install "$root/.claude/skills" "$mode" "$only" "$root"
    echo "Commit $root/.claude/skills so everyone on the project gets the skills." ;;
  uninstall)
    [ $# -ge 1 ] || die "uninstall user | uninstall project DIR"
    case "$1" in
      user) do_uninstall "$HOME/.claude/skills" ;;
      project) [ $# -ge 2 ] || die "uninstall project needs DIR"; do_uninstall "$(cd "$2" && pwd)/.claude/skills" ;;
      *) die "uninstall user | uninstall project DIR" ;;
    esac ;;
  list) all_skills ;;
  -h|--help|help) usage 0 ;;
  *) usage 1 ;;
esac

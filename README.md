# cpp_skills

[Claude Code](https://claude.com/claude-code) skills for modern C++ (C++20/23), shared across projects.
A skill is a `SKILL.md` file Claude loads when a task matches its description, so you
don't have to repeat these conventions in every project's prompt or `CLAUDE.md`.

## Skills

| Skill | Use it for |
| --- | --- |
| `cpp-zero-cost-composition` | Composing components by value with concepts, family traits and CTAD; GMock-friendly without virtuals or heap allocation |
| `cpp-testing-architecture` | Unit / component / integration test layout, Fakes vs `StrictMock`, deterministic virtual clock, sanitizer builds |

Every compilable example in these skills is built by `make check` (and in CI against
real GoogleTest under ASan/UBSan and TSan), so the code Claude copies from them compiles.

## Using the skills in a project

Pick **one** way per machine or project. Installing the same skill twice (say, as a
plugin and as a symlink) makes Claude see it twice.

| Way | Best for | Updates |
| --- | --- | --- |
| [A. Plugin](#a-plugin-recommended) | Teams; any project, no files in your repo | `/plugin update cpp-skills` |
| [B. User-wide symlinks](#b-user-wide-symlinks) | Just you, every project on this machine | `git pull` here |
| [C. Project submodule](#c-project-submodule) | Pinning a version per project, reviewing updates as commits | `git submodule update --remote` |
| [D. Vendored copy](#d-vendored-copy) | Projects that can't use submodules | re-run the copy |

### A. Plugin (recommended)

This repo is a Claude Code plugin and its own marketplace. In Claude Code:

```text
/plugin install cpp-skills --marketplace ionutneicu/cpp_skills
```

On Claude Code older than 2.1.275, add the marketplace first:

```text
/plugin marketplace add ionutneicu/cpp_skills
/plugin install cpp-skills@cpp-skills
```

As a plugin the skills are namespaced, e.g. `cpp-skills:cpp-testing-architecture`.

To have everyone on a project get it automatically, commit this to the project's
`.claude/settings.json`; Claude Code offers to install it when the project is opened:

```json
{
  "extraKnownMarketplaces": {
    "cpp-skills": { "source": { "source": "github", "repo": "ionutneicu/cpp_skills" } }
  },
  "enabledPlugins": { "cpp-skills@cpp-skills": true }
}
```

### B. User-wide symlinks

```bash
git clone https://github.com/ionutneicu/cpp_skills.git ~/work/cpp_skills
```

```bash
~/work/cpp_skills/scripts/install.sh user
```

Links each `skills/<name>` into `~/.claude/skills/`. Re-run after adding or renaming a
skill; links to skills that no longer exist are removed. Undo with
`scripts/install.sh uninstall user`.

### C. Project submodule

From the project root:

```bash
git submodule add https://github.com/ionutneicu/cpp_skills.git third_party/cpp_skills
```

```bash
third_party/cpp_skills/scripts/install.sh project .
```

This creates **relative** symlinks in `.claude/skills/`, so they work in every clone.
Commit `.gitmodules`, `third_party/cpp_skills` and `.claude/skills/`. Collaborators
clone with `--recurse-submodules` (or run `git submodule update --init`).

### D. Vendored copy

```bash
~/work/cpp_skills/scripts/install.sh project /path/to/project --copy
```

Copies the skill folders (without their `tests/`) into `.claude/skills/` and records
the source commit in each folder's `.installed-from-cpp-skills`. Re-run to update.

Both `user` and `project` take `--only a,b` to install a subset.

## Repository layout

```text
.claude-plugin/
  plugin.json          plugin manifest (name, version)
  marketplace.json     lets this repo act as its own marketplace
skills/<name>/
  SKILL.md             the skill: frontmatter (name, description) + instructions
  tests/*.cpp          optional runtime tests; #include "example.hpp"
  tests/cxxflags       optional extra compiler flags for this skill
scripts/
  install.sh           user / project / --copy installs, uninstall, list
  new-skill.sh         scaffold a new skill from templates/SKILL.md
  validate.sh          frontmatter, README and manifest checks; claude plugin validate
  check-examples.sh    compile ```cpp check blocks, run tests (GTEST, SANITIZE, CXX)
templates/SKILL.md     starting point for new skills
tools/gtest-shim/      compile-only GoogleTest stand-in for machines without it
Makefile               shortcuts: make check | tsan | asan | new | install-user
```

## Checking the skills

```bash
make check
```

- `make validate`: every `SKILL.md` has a valid name and description, is listed in this
  README, and the plugin manifests agree.
- `make examples`: concatenates each skill's `` ```cpp check `` blocks into one
  translation unit and builds it, then builds and runs `skills/<name>/tests/*.cpp`.
  With GoogleTest installed (`libgtest-dev libgmock-dev`) the examples' `TEST`s also
  run; without it they are only compiled against `tools/gtest-shim`.
- `make tsan`, `make asan`: the same under ThreadSanitizer or AddressSanitizer+UBSan.

## Adding a skill

```bash
make new NAME=cpp-error-handling DESC="Error handling with std::expected ... Use when ..."
```

Then follow [CONTRIBUTING.md](CONTRIBUTING.md): write the skill, mark compilable code
with `` ```cpp check ``, add it to the table above, run `make check`, bump the version.

## License

No license has been chosen yet. Add a `LICENSE` file before sharing outside your
own projects (the public plugin directory requires one).

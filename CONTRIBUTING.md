# Contributing a skill

## 1. Scaffold

```bash
make new NAME=cpp-something DESC="What it does. Use when ..."
```

Names: lowercase letters, digits and single hyphens, at most 64 characters, no
`claude`/`anthropic`. Prefix C++ skills with `cpp-` so they group together.

## 2. Write the description first

Claude decides whether to load a skill from its `description` alone, so it carries
the most weight:

- Say **what** the skill gives and **when** to use it: the kinds of code, tasks and
  review requests that should trigger it. Name the concrete terms people will use
  (`GMock`, `std::variant`, `CTAD`, `ThreadSanitizer`).
- Say when **not** to use it if a neighbouring skill could be confused with it.
- At most 1024 characters, no XML/HTML tags.

## 3. Write the body

- Lead with rules as instructions ("Never pass X into Y"), each with a one-line reason.
- Then one complete reference blueprint, then a review checklist.
- Keep `SKILL.md` focused; `validate.sh` warns past 800 lines. Put long reference
  material in extra files next to it (`skills/<name>/reference.md`) and link to them
  from `SKILL.md`. Claude reads them only when needed.
- Cross-reference other skills by name (`cpp-zero-cost-composition`) rather than
  copying their content.

## 4. Make the examples checkable

- Open every code block that should compile with `` ```cpp check ``. All such blocks in
  one `SKILL.md` are concatenated in order into a single translation unit, so later
  blocks can use earlier ones. Errors point back at `SKILL.md` line numbers.
- Use plain `` ```cpp `` for fragments that can't compile on their own.
- Extra compiler flags for the skill go on one line in `skills/<name>/tests/cxxflags`
  (e.g. `-DUNIT_TEST_BUILD=1`).
- For behaviour that compiling can't prove (races, timeouts), add
  `skills/<name>/tests/*.cpp`. Each file does `#include "example.hpp"`, has its own
  `main()`, and returns non-zero on failure. See
  `skills/cpp-testing-architecture/tests/virtual_clock_stress.cpp`.

## 5. Register and check

1. Add a row for the skill to the **Skills** table in `README.md` (`validate.sh` fails
   otherwise).
2. Run `make check`, plus `make tsan` / `make asan` if the skill involves threads or
   lifetimes.
3. Bump `version` in **both** `.claude-plugin/plugin.json` and the plugin entry in
   `.claude-plugin/marketplace.json` (`validate.sh` checks they match). Use semver:
   patch for fixes, minor for a new skill or rule, major when you rename or remove a
   skill (that breaks people who invoke it by name).
4. Users of the user-wide or project symlinks re-run `scripts/install.sh` to pick up a
   new skill folder. Plugin users get it with `/plugin update cpp-skills`.

# Convenience targets; each one is a thin wrapper around scripts/.
.PHONY: help check validate examples asan tsan install-user uninstall-user install-project new list clean

help:
	@echo "make check                  validate + compile/run examples"
	@echo "make validate               SKILL.md frontmatter, README, plugin manifests"
	@echo "make examples               compile/run \`\`\`cpp check blocks and skills/*/tests"
	@echo "make asan | make tsan       examples under AddressSanitizer+UBSan / ThreadSanitizer"
	@echo "make install-user           symlink skills into ~/.claude/skills"
	@echo "make install-project DIR=.. symlink skills into DIR/.claude/skills"
	@echo "make new NAME=.. DESC=\"..\" scaffold skills/NAME/SKILL.md"
	@echo "make list                   list skills"

check: validate examples

validate:
	scripts/validate.sh

examples:
	scripts/check-examples.sh

asan:
	BUILD_DIR=build/asan SANITIZE=address,undefined scripts/check-examples.sh

tsan:
	BUILD_DIR=build/tsan SANITIZE=thread scripts/check-examples.sh

install-user:
	scripts/install.sh user

uninstall-user:
	scripts/install.sh uninstall user

install-project:
	@test -n "$(DIR)" || { echo "usage: make install-project DIR=/path/to/project"; exit 1; }
	scripts/install.sh project "$(DIR)"

new:
	@test -n "$(NAME)" || { echo "usage: make new NAME=cpp-something DESC=\"... Use when ...\""; exit 1; }
	scripts/new-skill.sh "$(NAME)" "$(DESC)"

list:
	@scripts/install.sh list

clean:
	rm -rf build

#!/usr/bin/env bash
# Static checks for every skill and the plugin manifests. Exit 1 on any error.
#
#   scripts/validate.sh
#
# Checks: SKILL.md frontmatter (name matches folder, naming rules, description
# present and within limits), README lists each skill, plugin.json and
# marketplace.json agree on name and version, and `claude plugin validate`
# when the claude CLI is installed.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

python3 - <<'EOF'
import json, pathlib, re, sys

errors = []
def err(msg): errors.append(msg)

readme = pathlib.Path("README.md").read_text()
skills = sorted(p.parent for p in pathlib.Path("skills").glob("*/SKILL.md"))
if not skills:
    err("no skills found under skills/*/SKILL.md")

for d in skills:
    f = d / "SKILL.md"
    text = f.read_text()
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not m:
        err(f"{f}: missing YAML frontmatter (--- name/description ---)")
        continue
    meta = {}
    for line in m.group(1).splitlines():
        if ":" in line and not line.startswith((" ", "\t")):
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip().strip('"').strip("'")
    name, desc = meta.get("name", ""), meta.get("description", "")
    if name != d.name:
        err(f"{f}: name '{name}' must match folder '{d.name}'")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > 64:
        err(f"{f}: name must be lowercase letters, digits and single hyphens, at most 64 chars")
    if re.search(r"anthropic|claude", name):
        err(f"{f}: name must not contain 'anthropic' or 'claude'")
    if not desc or desc.startswith("TODO"):
        err(f"{f}: description is empty or still TODO")
    if len(desc) > 1024:
        err(f"{f}: description is {len(desc)} chars (max 1024)")
    if re.search(r"<[^>]+>", desc):
        err(f"{f}: description must not contain XML/HTML tags")
    if "{{" in text:
        err(f"{f}: template placeholders left ({{{{...}}}})")
    lines = text.count("\n")
    if lines > 800:
        print(f"warning: {f} has {lines} lines; consider moving detail into referenced files", file=sys.stderr)
    if f"`{d.name}`" not in readme:
        err(f"README.md: add `{d.name}` to the Skills table")

plugin = json.loads(pathlib.Path(".claude-plugin/plugin.json").read_text())
market = json.loads(pathlib.Path(".claude-plugin/marketplace.json").read_text())
entry = next((p for p in market.get("plugins", []) if p.get("name") == plugin.get("name")), None)
if entry is None:
    err("marketplace.json: no plugin entry named " + repr(plugin.get("name")))
elif entry.get("version") != plugin.get("version"):
    err(f"version mismatch: plugin.json {plugin.get('version')} vs marketplace.json {entry.get('version')}")

for e in errors:
    print("error: " + e, file=sys.stderr)
print(f"{len(skills)} skill(s) checked, {len(errors)} error(s)")
sys.exit(1 if errors else 0)
EOF

if command -v claude >/dev/null 2>&1; then
  claude plugin validate . >/dev/null 2>&1 \
    && echo "claude plugin validate: ok" \
    || { claude plugin validate .; exit 1; }
else
  echo "claude CLI not found: skipped 'claude plugin validate'"
fi

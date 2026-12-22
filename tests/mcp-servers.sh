#!/usr/bin/env bash
# Tests for skills/inventory/mcp-servers.py: it reads the files Claude Code
# really uses, applies scope precedence, and never prints a credential.
#
# Runs in a throwaway HOME and project; touches nothing real.
# Usage: bash tests/mcp-servers.sh
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo/skills/inventory/mcp-servers.py"

sandbox="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$sandbox"' EXIT
export HOME="$sandbox/home"
mkdir -p "$HOME" "$sandbox/project/.claude" "$sandbox/empty"
cd "$sandbox/project"

pass=0
fail=0
check() { # name, expected, actual
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   - $1"
    else fail=$((fail + 1)); echo "FAIL - $1: expected [$2], got [$3]"; fi
}
rows() { # prints name:scope:type:target:overriddenBy, one server per line
    python3 -c 'import json,sys
for s in json.load(sys.stdin): print(":".join(str(s[k]) for k in ("name","scope","type","target","overriddenBy")))'
}

# Every credential below contains SECRET, so one search finds any leak.
cat > "$HOME/.claude.json" <<EOF
{
  "oauthAccount": {"token": "SECRET-oauth"},
  "mcpServers": {
    "shared": {"command": "npx", "args": ["-y", "@scope/user-pkg@1.2.3", "--key", "SECRET-arg"], "env": {"K": "SECRET-env"}},
    "remote": {"type": "http", "url": "https://bob:SECRET-pw@mcp.example.com/s/SECRET-path?key=SECRET-q", "headers": {"Authorization": "Bearer SECRET-h"}},
    "docker": {"command": "/usr/bin/docker", "args": ["run", "-e", "K=SECRET-docker", "image"]},
    "git": {"command": "uvx", "args": ["--from", "git+https://SECRET-tok@github.com/x/y", "tool"]},
    "flagged": {"command": "npx", "args": ["--registry-token", "SECRET-flag", "pkg"]}
  },
  "projects": {
    "$sandbox/project": {"mcpServers": {"shared": {"command": "node", "args": ["SECRET-local.js"]}}},
    "$sandbox/other": {"mcpServers": {"not-mine": {"command": "node"}}}
  }
}
EOF
echo '{"mcpServers": {"shared": {"command": "uvx", "args": ["proj-pkg"]}, "team": {"command": "npx", "args": ["team-pkg"]}}}' > .mcp.json
echo '{"mcpServers": {"ignored": {"command": "npx", "args": ["x"]}}}' > .claude/settings.json

out="$(python3 "$script")"
check "project mode: sources, precedence and targets" \
"shared:local:stdio:node:None
shared:project:stdio:proj-pkg:local
team:project:stdio:team-pkg:None
shared:user:stdio:@scope/user-pkg@1.2.3:local
remote:user:http:mcp.example.com:None
docker:user:stdio:docker:None
git:user:stdio:uvx:None
flagged:user:stdio:npx:None" "$(rows <<<"$out")"

global="$(python3 "$script" --global)"
check "global mode: user scope only" "shared remote docker git flagged" \
    "$(rows <<<"$global" | cut -d: -f1 | paste -sd' ')"

echo '{"mcpServers": {"x": "SECRET-broken"' > .mcp.json
broken="$(python3 "$script" 2>&1)"
check "unreadable config: warns and keeps going" "1" "$(grep -c 'Could not read MCP config: .mcp.json' <<<"$broken")"
check "no credential is ever printed" "0" "$(grep -c SECRET <<<"$out$global$broken" || true)"

echo '{"mcpServers": {"here": {"command": "bash"}, "gone": {"command": "no-such-cmd"}, "var": {"command": "${X}/run"}, "web": {"type": "http", "url": "https://a.io"}}}' > .mcp.json
check "commandFound: true, false, or null when not checked" "True False None None" \
    "$(python3 "$script" | python3 -c 'import json,sys
print(*[s["commandFound"] for s in json.load(sys.stdin) if s["scope"] == "project"])')"

cd "$sandbox/empty"
rm "$HOME/.claude.json"
check "no config at all: empty list" "[]" "$(python3 "$script")"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]

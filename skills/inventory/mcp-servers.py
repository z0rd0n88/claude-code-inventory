#!/usr/bin/env python3
"""List the MCP servers Claude Code is configured with, as JSON, without secrets.

Claude Code keeps servers in two files (https://code.claude.com/docs/en/mcp):
  ~/.claude.json  top-level `mcpServers` (user scope) and
                  projects[<project path>].mcpServers (local scope)
  .mcp.json       in the project root (project scope)

Prints only name, scope, type, target, commandFound and overriddenBy. `target`
is a package name, a command's base name, or a URL's host. Env values, headers, arguments
and URL paths can hold credentials, so they are never printed.

Usage: mcp-servers.py [--global]   run from the project root;
                                   --global lists user scope only
"""
from __future__ import annotations

import json
import os
import re
import shutil
import sys
from typing import Any
from urllib.parse import urlsplit

RUNNERS = {"npx", "bunx", "uvx"}
YES_FLAGS = {"-y", "--yes"}
PACKAGE = re.compile(r"@?\w[\w.-]*(/[\w.-]+)?(@[\w.^~-]+)?")


def load(path: str) -> dict[str, Any]:
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError):
        print(f"[!] Could not read MCP config: {path}", file=sys.stderr)
        return {}
    return data if isinstance(data, dict) else {}


def servers(config: dict[str, Any]) -> dict[str, Any]:
    found = config.get("mcpServers")
    return found if isinstance(found, dict) else {}


def target(entry: dict[str, Any]) -> str:
    if entry.get("url"):
        try:
            return urlsplit(str(entry["url"])).hostname or "unknown"
        except ValueError:
            return "unknown"
    command = re.split(r"[\\/]", str(entry.get("command") or "unknown"))[-1]
    args = entry.get("args")
    if command in RUNNERS and isinstance(args, list):
        # Any other flag may take a secret as its value, so stop at the first one.
        first = next((str(a) for a in args if a not in YES_FLAGS), "")
        if PACKAGE.fullmatch(first):
            return first
    return command


def command_found(entry: dict[str, Any]) -> bool | None:
    """Whether the command exists; None when there is none or it needs expanding."""
    command = str(entry.get("command") or "")
    if entry.get("url") or not command or "$" in command:
        return None
    return shutil.which(command) is not None


def main() -> None:
    user_config = load(os.path.expanduser("~/.claude.json"))
    scopes = [("user", servers(user_config))]
    if "--global" not in sys.argv[1:]:
        projects = user_config.get("projects")
        here = os.getcwd().replace("\\", "/")
        entry = projects.get(here) if isinstance(projects, dict) else None
        local = servers(entry) if isinstance(entry, dict) else {}
        # Highest precedence first: the whole entry from the first scope wins.
        scopes = [("local", local), ("project", servers(load(".mcp.json")))] + scopes

    winner: dict[str, str] = {}
    out: list[dict[str, Any]] = []
    for scope, found in scopes:
        for name, entry in found.items():
            if not isinstance(entry, dict):
                continue
            out.append({
                "name": name,
                "scope": scope,
                "type": entry.get("type") or "stdio",
                "target": target(entry),
                "commandFound": command_found(entry),
                "overriddenBy": winner.get(name),
            })
            winner.setdefault(name, scope)
    print(json.dumps(out, indent=2))


if __name__ == "__main__":
    main()

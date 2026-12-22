"""Turns what a tool prints into the findings Fearlezz reads, one JSON object per line.

    findings.py ast-grep < scan.jsonl > findings.jsonl
    findings.py swift-build <root> < build.log > findings.jsonl
"""

import json
import os
import re
import sys

LEVELS = {"error": "gate", "warning": "flag"}
# Colors, and the links to its docs the compiler puts behind a message.
ANSI = re.compile(r"\x1b\[[0-9;]*m| \[#\x1b\].*")
DIAGNOSTIC = re.compile(r"^(.+?):(\d+):\d+: (warning|error): (.+)$")


def ast_grep(lines):
    """Matches of `ast-grep scan --json=stream`."""
    for line in filter(str.strip, lines):
        match = json.loads(line)
        yield {
            "file": match["file"],
            "line": match["range"]["start"]["line"] + 1,
            "level": LEVELS.get(match["severity"], "hint"),
            "rule": match["ruleId"],
            "message": match["message"],
            "fix": match["note"],
        }


def swift_build(lines, root):
    """Compiler warnings and errors in this package's own sources and tests, each once."""
    root = os.path.realpath(root)
    seen = set()
    for raw in lines:
        found = DIAGNOSTIC.match(ANSI.sub("", raw).rstrip("\n"))
        if not found:
            continue
        path, line, kind, message = found.groups()
        path = os.path.relpath(os.path.realpath(os.path.join(root, path)), root)
        key = (path, line, kind, message)
        if not path.startswith(("Sources/", "Tests/")) or key in seen:
            continue
        seen.add(key)
        yield {
            "file": path,
            "line": int(line),
            "level": "gate",
            "rule": f"swift-{kind}",
            "message": message,
            "fix": f"Resolve the Swift compiler {kind} so the build stays warning-free.",
        }


def main():
    tool, *rest = sys.argv[1:]
    readers = {"ast-grep": ast_grep, "swift-build": swift_build}
    for finding in readers[tool](sys.stdin, *rest):
        print(json.dumps(finding))


if __name__ == "__main__":
    main()

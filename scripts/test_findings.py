"""Run with `test-scripts`."""

import json
import unittest

from findings import ast_grep, swift_build


class SwiftBuild(unittest.TestCase):
    def test_reads_colored_warnings_of_our_own_files_once(self):
        log = [
            "Building for debugging...\n",
            "\x1b[1m/repo/Sources/HubbarCore/A.swift:12:7: \x1b[0mwarning: never used [#\x1b]8;;https://docs.swift.org\x1b\\NoUsage\x1b]8;;\x1b\\]\n",
            "/repo/Sources/HubbarCore/A.swift:12:7: warning: never used\n",
            "Tests/HubbarCoreTests/B.swift:3:1: error: no such thing\n",
        ]
        found = list(swift_build(log, "/repo"))
        self.assertEqual(
            [(f["file"], f["line"], f["rule"], f["level"], f["message"]) for f in found],
            [
                ("Sources/HubbarCore/A.swift", 12, "swift-warning", "gate", "never used"),
                ("Tests/HubbarCoreTests/B.swift", 3, "swift-error", "gate", "no such thing"),
            ],
        )

    def test_leaves_out_dependencies(self):
        log = ["/repo/.build/checkouts/GRDB.swift/Sources/X.swift:1:1: warning: old\n", "/elsewhere/Sources/Y.swift:1:1: warning: old\n"]
        self.assertEqual(list(swift_build(log, "/repo")), [])


class AstGrep(unittest.TestCase):
    def test_counts_lines_from_one_and_maps_severity(self):
        match = {"file": "Sources/A.swift", "range": {"start": {"line": 4}}, "severity": "warning", "ruleId": "no-debug-print", "message": "m", "note": "n"}
        self.assertEqual(
            list(ast_grep([json.dumps(match) + "\n", "\n"])),
            [{"file": "Sources/A.swift", "line": 5, "level": "flag", "rule": "no-debug-print", "message": "m", "fix": "n"}],
        )


if __name__ == "__main__":
    unittest.main()

"""Run with `test-scripts`."""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).parent.parent / ".github/actions/devenv/devenv-package.sh"
REV = "674a2028661e550a97400c1cc992b9cca9a668a1"


def lock(**changes):
    """A lock whose root takes `nixpkgs` from the node `nixpkgs_2`, beside another input's."""
    pinned = {"type": "github", "owner": "NixOS", "repo": "nixpkgs", "rev": REV}
    return json.dumps({
        "nodes": {
            "nixpkgs": {"locked": {**pinned, "rev": "c" * 40}},
            "nixpkgs_2": {"locked": {**pinned, **changes}},
            "root": {"inputs": {"nixpkgs": "nixpkgs_2"}},
        },
        "root": "root",
    })


def package(text):
    with tempfile.TemporaryDirectory() as checkout:
        if text is not None:
            Path(checkout, "devenv.lock").write_text(text)
        return subprocess.run([SCRIPT], cwd=checkout, capture_output=True, text=True)


class DevenvPackage(unittest.TestCase):
    def test_comes_from_the_nixpkgs_the_shell_is_locked_to(self):
        self.assertEqual(package(lock()).stdout, f"github:NixOS/nixpkgs/{REV}#devenv\n")

    def test_is_none_without_a_locked_commit(self):
        for text in [None, "<<<<<<< HEAD", lock(rev="nixpkgs-unstable"), lock(owner=None)]:
            with self.subTest(text):
                run = package(text)
                self.assertNotEqual(run.returncode, 0)
                self.assertEqual(run.stdout, "")
                self.assertIn("pins no nixpkgs commit", run.stderr)

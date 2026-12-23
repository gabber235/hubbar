"""Run with `test-scripts`."""

import io
import os
import sys
import time
import unittest

from deadline import OVERDUE, Unfinished, run


def python(code):
    return [sys.executable, "-c", code]


class Deadline(unittest.TestCase):
    def test_passes_on_what_a_command_says_and_its_exit_code(self):
        out = io.StringIO()
        self.assertEqual(run(30, python("print('hello'); raise SystemExit(3)"), out), 3)
        self.assertEqual(out.getvalue(), "hello\n")

    def test_a_command_that_dies_of_a_signal_fails(self):
        self.assertEqual(run(30, python("import os; os.kill(os.getpid(), 9)"), io.StringIO()), 137)

    def test_names_the_test_that_hangs_and_stops_all_it_started(self):
        inner = "import os, time; print('◇ Test hangs() started.', flush=True); print('pid', os.getpid(), flush=True); time.sleep(60)"
        out, start = io.StringIO(), time.monotonic()
        code = run(2, python(f"import subprocess, sys; subprocess.run([sys.executable, '-c', {inner!r}])"), out)
        said = out.getvalue()
        self.assertEqual(code, OVERDUE)
        self.assertLess(time.monotonic() - start, 50)
        self.assertRegex(said, r"never ended: 1 tests .*\n  hangs\(\)\n")
        pid = int(said.split("pid ")[1].split()[0])
        self.assertIn(f"({pid}) was doing:", said)
        for _ in range(100):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return
            time.sleep(0.05)
        self.fail("the process it started still runs")

    def test_knows_which_tests_ended(self):
        tests = Unfinished()
        for line in [
            "◇ Test run started.\n",
            "\x1b[90m◇\x1b[0m Test ends() started.\n",
            "◇ Test fails() started.\n",
            "◇ Test takes(_:) started.\n",
            "◇ Test case passing 1 argument _ → 2 to takes(_:) started.\n",
            '◇ Test "a name of its own" started.\n',
            "✔ Test ends() passed after 0.001 seconds.\n",
            "✘ Test fails() failed after 0.2 seconds with 1 issue.\n",
            "✔ Test takes(_:) with 2 test cases passed after 0.1 seconds.\n",
            "✔ Suite Some passed after 0.1 seconds.\n",
        ]:
            tests.read(line)
        self.assertEqual(tests.names, ['"a name of its own"'])


if __name__ == "__main__":
    unittest.main()

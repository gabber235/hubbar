"""Runs a command that must end in time: `deadline.py <seconds> <command> [argument ...]`.

Its output passes through as it comes, and its exit code is kept. When the time is up, this prints
the Swift tests that started and never ended and a sample of each process still running (what every
thread was doing), stops them and exits 124.

A test process that ends in the middle of its tests can still exit 0, as when something stops its
main run loop. A test run that started and never told how it ended fails here too.
"""

import os
import re
import signal
import subprocess
import sys
import threading

OVERDUE = 124
COLOR = re.compile(r"\x1b\[[0-9;]*m")
# "◇ Test name() started." and "✔ Test name() passed after 0.1 seconds.", or "failed after", also
# with "with 2 test cases" before the verdict. A test case or a whole run is no test of its own.
STEP = re.compile(r"^\S+\s+Test (?!run\b|case\b)(.+?)(?: with \d+ test cases?)? (started\.|(?:passed|failed) after |skipped)")


RUN = re.compile(r"^\S+\s+Test run (started\.|with \d+ tests?\b)")


class Unfinished:
    """The tests that started and did not end yet, in the order they started, and how many whole
    runs did not."""

    def __init__(self):
        self.names = []
        self.runs = 0

    def read(self, line):
        line = COLOR.sub("", line)
        if whole := RUN.match(line):
            self.runs += 1 if whole[1] == "started." else -1
        step = STEP.match(line)
        if not step:
            return
        name, what = step.groups()
        if what == "started.":
            self.names.append(name)
        elif name in self.names:
            self.names.remove(name)


def below(pid):
    """Every process started by `pid`, and by those, with its command: parents first."""
    listed = subprocess.run(["ps", "-axo", "pid=,ppid=,comm="], capture_output=True, text=True, check=True).stdout
    children = {}
    for line in listed.splitlines():
        child, parent, command = line.split(None, 2)
        children.setdefault(int(parent), []).append((int(child), command))
    found, parents = [], [pid]
    while parents:
        started = children.get(parents.pop(0), [])
        found += started
        parents += [child for child, _ in started]
    return found


def sample(pid):
    """What each thread of a process does for a second, or why that can't be told."""
    try:
        told = subprocess.run(["sample", str(pid), "1", "-mayDie"], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as error:
        return f"no sample: {error}"
    return told.stdout or f"no sample: {told.stderr.strip()}"


def stop(pids):
    for pid in pids:
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


def run(seconds, command, out=sys.stdout):
    unfinished = Unfinished()
    # Into a pipe, `swift test` keeps its lines until many are waiting, so a hang would show none.
    env = {**os.environ, "NSUnbufferedIO": "YES"}
    child = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env=env)

    def pass_on():
        with child.stdout:
            for line in child.stdout:
                unfinished.read(line)
                out.write(line)
                out.flush()

    reader = threading.Thread(target=pass_on, daemon=True)
    reader.start()
    try:
        code = child.wait(timeout=seconds)
        reader.join(timeout=10)
        if code == 0 and unfinished.runs > 0:
            names = "".join(f"  {name}\n" for name in unfinished.names)
            out.write(f"\nThe tests stopped before their end, with exit code 0. Started and never ended:\n{names}")
            out.flush()
            return 1
        return code if code >= 0 else 128 - code
    except subprocess.TimeoutExpired:
        running = below(child.pid)
        names = list(unfinished.names)
        out.write(f"\n{' '.join(command)} did not end in {seconds:g} seconds.\n")
        out.write(f"Started and never ended: {len(names)} tests (some may only wait for the one that hangs)\n" + "".join(f"  {name}\n" for name in names))
        for pid, name in running or [(child.pid, command[0])]:
            out.write(f"\nWhat {name} ({pid}) was doing:\n{sample(pid)}\n")
        out.flush()
        # Listed before any is stopped: a process whose parent is gone can't be found any more.
        stop([pid for pid, _ in running] + [child.pid])
        child.wait()
        return OVERDUE


if __name__ == "__main__":
    sys.exit(run(float(sys.argv[1]), sys.argv[2:]))

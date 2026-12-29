"""Every part's tests (mac/tests and .github/actions/mac-runner/tests), each test in a process of its
own, several at once: the same tests `python3 -m unittest discover -s <folder>` runs, in a fraction
of the time, as each one mostly waits on the script it runs and that script's stand-ins. The
standard library only: nothing to install.

    python3 tests.py [-j N] [FOLDER ...]

-j: how many at once (the machine's CPUs when not given). FOLDER: the folders to discover tests
in (both parts' when none). $TEST_SH is passed on, so `TEST_SH=dash python3 tests.py` runs them all
by dash as sh. Each test's result is printed as it ends, then each failure's output in full and the
slowest; the exit status is 1 when any test failed, ran no test, or ran past its limit, or when
there were no tests to run."""

import argparse
import os
import subprocess
import sys
import time
import unittest
from concurrent.futures import ThreadPoolExecutor, as_completed

TOP = os.path.dirname(os.path.abspath(__file__))
FOLDERS = [os.path.join(TOP, "mac", "tests"), os.path.join(TOP, ".github", "actions", "mac-runner", "tests")]
# far past the slowest test's time (under a minute): a test past it is wedged, and fails, named
LIMIT = 600


def ids(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from ids(t)
        else:
            yield t.id()


def found(folder):
    """The ids of the tests in FOLDER, as discover finds them. A module that can't be imported is
    one test, discover's _FailedTest: it's run as the module, whose run fails with the reason."""
    failed = "unittest.loader._FailedTest."
    return [n[len(failed):] if n.startswith(failed) else n
            for n in ids(unittest.TestLoader().discover(folder, top_level_dir=folder))]


def run(folder, name):
    """Test NAME, alone in a process, from FOLDER as discover runs it: (seconds, outcome, output)."""
    t = time.monotonic()
    try:
        r = subprocess.run([sys.executable, "-m", "unittest", "-v", name], cwd=folder, capture_output=True,
                           text=True, stdin=subprocess.DEVNULL, timeout=LIMIT)
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode(errors="replace") + (e.stderr or b"").decode(errors="replace")
        return time.monotonic() - t, f"FAIL (not done within {LIMIT} seconds)", out
    took = time.monotonic() - t
    out = r.stdout + r.stderr
    if r.returncode != 0:
        return took, "FAIL", out
    if "Ran 1 test" not in out:
        return took, "FAIL (it ran no test)", out
    return took, "skipped" if "skipped=" in out else "ok", out


def main():
    p = argparse.ArgumentParser(description="Every part's tests, each in a process of its own, several at once.")
    p.add_argument("-j", type=int, default=os.cpu_count() or 1, help="how many at once (default: the CPUs)")
    p.add_argument("folders", nargs="*", default=FOLDERS, help="the folders to discover tests in")
    a = p.parse_args()
    tests = [(os.path.abspath(f), name) for f in a.folders for name in found(f)]
    if not tests:
        print("no tests found in " + ", ".join(a.folders))
        return 1
    print(f"{len(tests)} tests, {a.j} at once, by {os.environ.get('TEST_SH') or 'the system sh'}", flush=True)
    t0 = time.monotonic()
    done = []
    with ThreadPoolExecutor(max(1, a.j)) as pool:
        running = {pool.submit(run, f, name): name for f, name in tests}
        for fut in as_completed(running):
            took, outcome, out = fut.result()
            done.append((took, running[fut], outcome, out))
            print(f"{took:6.1f} s  {outcome:7}  {running[fut]}", flush=True)
    failed = [d for d in done if d[2].startswith("FAIL")]
    for took, name, outcome, out in failed:
        print(f"\n=== {name}: {outcome}\n{out}")
    print("\nthe slowest:")
    for took, name, _, _ in sorted(done, reverse=True)[:5]:
        print(f"{took:6.1f} s  {name}")
    skipped = sum(1 for d in done if d[2] == "skipped")
    print(f"\n{len(done)} tests in {time.monotonic() - t0:.1f} s: {len(failed)} failed, {skipped} skipped")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

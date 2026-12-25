#!/usr/bin/env python3
"""Run every XCTest class in its own process, all at once.

`swift test --parallel` starts one process per test and pays the bundle load each time.
One process per class keeps classes isolated and loads the bundle once per class.
The run fails if any declared test did not execute, so a crash cannot look like a pass.

    scripts/test.py [--skip-build] [--slowest N] [ClassName ...]
    scripts/test.py --windows  # opens real windows over an empty temporary store
    scripts/test.py --bench    # optimized build, prints BENCH lines
"""

import argparse
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
RESULT = re.compile(r"^Test Case '-\[(\S+) (\w+)\]' (passed|failed|skipped) \(([\d.]+) seconds\)", re.M)
TIMEOUT = 180


def declared():
    """Map `Module.Class` to the names of the test methods declared in the sources."""
    found = {}
    for path in sorted((ROOT / "Tests").glob("*/*.swift")):
        source = path.read_text()
        parts = re.split(r"^(?:@\w+ )?(?:final )?class (\w+): XCTestCase", source, flags=re.M)
        if len(parts) // 2 != source.count(": XCTestCase"):
            sys.exit(f"{path}: unrecognized XCTestCase declaration, its tests would be skipped")
        for name, body in zip(parts[1::2], parts[2::2]):
            found[f"{path.parent.name}.{name}"] = re.findall(r"\bfunc (test\w*)\(\)", body)
    return found


def run(target, products=ROOT / ".build/debug", **environment):
    bundle = products / f"{target.split('.')[0]}.xctest"
    # SwiftPM 6.3 links a package-wide bundle. SwiftPM 6.4 builds one per test target.
    if not bundle.is_dir():
        combined = products / "MeetingMePackageTests.xctest"
        if not combined.is_dir():
            return target, 1, f"Missing {bundle.name} or {combined.name} in {products}. Run swift build --build-tests.", 0.0
        bundle = combined
    started = time.monotonic()
    try:
        done = subprocess.run(
            ["xcrun", "xctest", "-XCTest", target, str(bundle)],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, timeout=TIMEOUT,
            env={**os.environ, **environment})
        code, output = done.returncode, done.stdout.decode(errors="replace")
    except subprocess.TimeoutExpired as error:
        code, output = "timeout", (error.stdout or b"").decode(errors="replace")
    return target, code, output, time.monotonic() - started


def run_window_test(target):
    """Window tests change app-wide state, so each gets a process and an empty store of its own."""
    with tempfile.TemporaryDirectory() as store:
        return run(target, MEETING_ME_PREVIEW=store)


def bench(skip_build):
    scratch = ROOT / ".build/bench"
    if not skip_build:
        # DEBUG keeps the helpers the tests call. The optimizer still runs.
        subprocess.run(["swift", "build", "--build-tests", "-c", "release", "-Xswiftc", "-enable-testing",
                        "-Xswiftc", "-DDEBUG", "--scratch-path", str(scratch)], check=True, stdout=sys.stderr)
    _, code, output, _ = run("MeetingMeTests.BenchmarkTests", scratch / "release", MEETING_ME_BENCH="1")
    print("\n".join(re.findall(r"^BENCH .*$", output, re.M)) if code == 0 else output[-6000:])
    sys.exit(0 if code == 0 else 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--bench", action="store_true")
    parser.add_argument("--windows", action="store_true")
    parser.add_argument("--slowest", type=int, default=0)
    parser.add_argument("classes", nargs="*")
    options = parser.parse_args()
    os.chdir(ROOT)
    if options.bench:
        bench(options.skip_build)
    if not options.skip_build:
        # SwiftPM may reuse a cached Package.swift that predates Vendor/AEC3 and leave the echo canceller out.
        subprocess.run(["swift", "build", "--build-tests", "-q", "--manifest-cache", "none"], check=True)

    names = declared()
    if options.windows:
        window_class = "MeetingMeTests.PanelWindowTests"
        expected, runner, workers = {f"{window_class}/{test}": 1 for test in names[window_class]}, run_window_test, 1
    else:
        expected, runner, workers = {key: len(tests) for key, tests in names.items()}, run, os.cpu_count()
    if options.classes:
        expected = {key: count for key, count in expected.items() if key.split(".")[1] in options.classes}
    if not expected:
        sys.exit("No test classes matched")

    started, totals, times, broken = time.monotonic(), {"passed": 0, "failed": 0, "skipped": 0}, [], False
    with ThreadPoolExecutor(max_workers=workers) as pool:
        for target, code, output, wall in pool.map(runner, expected):
            results = RESULT.findall(output)
            for name, test, outcome, seconds in results:
                totals[outcome] += 1
                times.append((float(seconds), f"{name}.{test}"))
            complete = code == 0 and len(results) == expected[target]
            print(f"{'ok  ' if complete else 'FAIL'} {target} {len(results)}/{expected[target]} in {wall:.2f}s"
                  + ("" if complete else f", process ended with {code}"))
            if not complete:
                broken = True
                print(output[-6000:])
    for seconds, name in sorted(times, reverse=True)[: options.slowest]:
        print(f"  {seconds:.3f}s {name}")
    print(f"{totals['passed']} passed, {totals['skipped']} skipped, {totals['failed']} failed "
          f"in {time.monotonic() - started:.2f}s")
    sys.exit(1 if broken else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Check every TLA+ model at once, and check that the properties can fail.

A model with a `Fault` constant names mistakes it can make on purpose (`Fault = "keepGeneration"`).
Each of those runs must end in a violation, otherwise the model's properties prove nothing about that mistake.
"""

import pathlib
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

SPECS = pathlib.Path(__file__).resolve().parent.parent / "specs/tla"
VIOLATIONS = {12: "invariant violated", 13: "property violated"}


def check(job):
    spec, fault = job
    config = spec.with_suffix(".cfg").read_text()
    if fault:
        config = config.replace('Fault = "none"', f'Fault = "{fault}"')
    with tempfile.NamedTemporaryFile("w", suffix=".cfg") as file:
        file.write(config)
        file.flush()
        done = subprocess.run(["everystate", "-workers", "2", "-config", file.name, str(spec)],
                              capture_output=True, text=True, timeout=300)
    states = re.findall(r"(\d+) distinct states found", done.stdout)
    if fault:
        ok, result = done.returncode in VIOLATIONS, VIOLATIONS.get(done.returncode, "NOT CAUGHT")
    else:
        ok, result = done.returncode == 0, f"{states[-1] if states else '?'} states"
    name = spec.stem + (f" with {fault}" if fault else "")
    return ok, f"{'ok  ' if ok else 'FAIL'} {name}: {result}" + ("" if ok else "\n" + done.stdout[-4000:] + done.stderr)


def main():
    specs = sorted(SPECS.glob("*.tla"))
    jobs = [(spec, fault) for spec in specs
            for fault in [None, *sorted(set(re.findall(r'Fault [=#] "(\w+)"', spec.read_text())))]]
    if not specs:
        sys.exit("No models found")
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(check, jobs))
    print("\n".join(line for _, line in results))
    sys.exit(0 if all(ok for ok, _ in results) else 1)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Mutation-sweep a large UI file region by region, each against only the
test functions that reach it.

Usage:  scripts/sliced-sweep.py COVERAGE.json TARGET PREFIX
        WORKERS=8 (slices at once; default twice the CPUs, as test runs
        spend much of their time waiting on timers)  CHUNK=6 (changes a slice)
        Any other scripts/mutation-sweep.py setting (TIMEOUT_S, MEMORY_MB,
        WORK, QMLTESTRUNNER) is passed through.

COVERAGE.json is scripts/qml-block-coverage.py's output for TARGET. Each
region with changes is cut at line boundaries into slices of about CHUNK
changes, and each slice runs through scripts/mutation-sweep.py with LINES
set to it, the region's test functions as the tests, JOBS=1, FAILFAST=1 and
BASELINE=0 (the coverage run has just seen these tests pass). Files that
hold the most of the region's tests for the time those take run first (by
the coverage run's timings, a second for each runner start): a caught
change stops at its first failure, so the file likeliest to fail soonest
leads, and only an unnoticed change runs every file. The costliest slices
(changes times tests) start first, so the run does not end on one long slice.

Writes PREFIX.progress (one verdict a change, so a stopped run started
again carries on), PREFIX.log (a line a slice, then its unnoticed changes)
and PREFIX.unreached (regions with changes that no test reaches: dead code
or a missing test). Lines the coverage run left unmarked (declarations,
and the rare binding it cannot wrap) are not swept here; their numbers are
in its .unmapped file.
"""
import importlib.util
import json
import os
import re
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SWEEP = os.path.join(REPO, "scripts/mutation-sweep.py")
CHUNK = int(os.environ.get("CHUNK", "6"))
WORKERS = int(os.environ.get("WORKERS", str(2 * (os.cpu_count() or 2))))
TEST_FUNCTION = re.compile(r"^\s*function (test_\w+)\s*\(", re.M)
RUNNER_START_SECONDS = 1.0


def load_sweep():
    spec = importlib.util.spec_from_file_location("sweep", SWEEP)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_count(path):
    """Test functions in a test file (data rows not counted)."""
    try:
        text = open(os.path.join(REPO, path)).read()
    except OSError:
        return 0
    return len([name for name in TEST_FUNCTION.findall(text) if not name.endswith("_data")])


def file_order(per_file, seconds, counts):
    """The region's test files, likeliest to fail soonest first: the most of
    its tests for the time they take, if each test of a file takes as long."""
    def rate(path):
        total = counts.setdefault(path, test_count(path))
        each = seconds.get(path, float("inf")) / max(total, 1)
        functions = per_file[path]
        selected = total if "*" in functions else len(functions)
        return selected / (RUNNER_START_SECONDS + selected * each)
    return sorted(per_file, key=lambda path: (-rate(path), path))


def slices(regions, changes, unreached):
    """(region name, region, first line, last line, changes) for each slice."""
    work = []
    for name, region in sorted(regions.items(), key=lambda item: item[1]["range"][0]):
        first, last = region["range"]
        per_line = {}
        for line in changes:
            if first <= line <= last:
                per_line[line] = per_line.get(line, 0) + 1
        if not per_line:
            continue
        if not region["tests"]:
            unreached.write(f"{name} {first}-{last} {sum(per_line.values())} changes\n")
            continue
        start, count = None, 0
        for line in sorted(per_line):
            if start is None:
                start = line
            count += per_line[line]
            if count >= CHUNK:
                work.append((name, region, start, line, count))
                start, count = None, 0
        if start is not None:
            work.append((name, region, start, max(per_line), count))
    return work


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    coverage_path, target, prefix = sys.argv[1:]
    coverage = json.load(open(coverage_path))
    seconds, regions = coverage["file_seconds"], coverage["regions"]
    lines = open(os.path.join(REPO, target)).read().split("\n")
    changes = [change[0] for change in load_sweep().mutants(lines)]
    with open(prefix + ".unreached", "w") as unreached:
        work = slices(regions, changes, unreached)
    log = open(prefix + ".log", "a")
    lock = threading.Lock()
    counts = {}

    def run(name, region, first, last):
        per_file = {}
        for test in region["tests"]:
            path, _, function = test.partition("@")
            per_file.setdefault(path, set()).add(function)
        specs = []
        for path in file_order(per_file, seconds, counts):
            functions = per_file[path]
            specs.append(path if "*" in functions else path + "@" + " ".join(sorted(functions)))
        env = dict(os.environ, LINES=f"{first}-{last}", PROGRESS=prefix + ".progress", JOBS="1",
                   FAILFAST="1", BASELINE="0")
        result = subprocess.run([sys.executable, SWEEP, target] + specs, cwd=REPO, env=env,
                                capture_output=True, text=True)
        output = result.stdout.splitlines()
        summary = (output[1:2] or [result.stderr.strip()[-300:]])[0]
        with lock:
            log.write(f"{name} {first}-{last} tests={len(region['tests'])}: {summary}\n")
            for extra in output[2:]:
                log.write("    " + extra + "\n")
            log.flush()

    work.sort(key=lambda w: -w[4] * len(w[1]["tests"]))
    with ThreadPoolExecutor(WORKERS) as pool:
        list(pool.map(lambda w: run(w[0], w[1], w[2], w[3]), work))


if __name__ == "__main__":
    main()

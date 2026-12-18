#!/usr/bin/env python3
"""Mutation sweep: how much of a UI file its tests pin down.

Makes one small change at a time to a frontend file (a comparison flipped or
loosened, && and || swapped, true and false swapped, a number moved by one,
a ! dropped), runs the chosen QML test files on each changed copy, and lists
the changes no test noticed. A survivor is either a change that alters
nothing (an unreachable branch, a check another one repeats, a speed-only
shortcut) or a gap in the tests: read each one before adding a test.

Usage:  scripts/mutation-sweep.py TARGET TEST [TEST ...]
        TEST may be path@Case::test_a Case::test_b to run only those functions.
        JOBS=4 (parallel copies)  WORK=dir (default under ${TMPDIR:-/tmp})
        MEMORY_MB=3072 (address space per test run)
        TIMEOUT_S=180 (per test file; tst_app_message_routing.qml needs 600)

Example:
  scripts/mutation-sweep.py frontend/ui/HistoryFormat.qml \\
      frontend/tests/tst_history_format.qml frontend/tests/tst_game_history_screen.qml

Text inside string literals and comments is left alone. Each changed copy
gets TIMEOUT_S per test file and MEMORY_MB of address space (a change that makes
a loop allocate without end stops there instead of starving the machine); one
that hangs, crashes, fails or prints what scripts/qml-tests.sh fails on (a
script error, a binding loop) counts as caught.
Exits non-zero if the unchanged file already fails its tests, or runs out
of time, naming the test file.
"""
import os
import re
import resource
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from queue import Queue

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
QMLTESTRUNNER = os.environ.get("QMLTESTRUNNER", "/usr/lib/qt6/bin/qmltestrunner")
JOBS = int(os.environ.get("JOBS", "4"))
MEMORY_BYTES = int(os.environ.get("MEMORY_MB", "3072")) * 1024 * 1024
TIMEOUT_SECONDS = int(os.environ.get("TIMEOUT_S", "180"))
# The same messages scripts/qml-tests.sh fails a run on.
SCRIPT_PROBLEM = re.compile(r"ReferenceError|TypeError|SyntaxError|RangeError|[Bb]inding loop|"
                            r"Unable to assign|Cannot assign|is not a function|Cannot read propert")

OPERATORS = [
    (r"===", "!=="), (r"!==", "==="), (r"(?<![=!<>])==(?!=)", "!="),
    (r"<=", "<"), (r"(?<![<=])<(?![=<])", "<="), (r">=", ">"), (r"(?<![-=>])>(?![=>])", ">="),
    (r"&&", "||"), (r"\|\|", "&&"),
    (r"\btrue\b", "false"), (r"\bfalse\b", "true"),
    (r"\+ 1\b", "- 1"), (r"- 1\b", "+ 1"),
    (r"!(?=[A-Za-z_(])", ""),
    (r"(?<![\w.])(\d+)(?![\w.])", None),
]


def masked(line):
    """The line with string literals and a trailing // comment blanked."""
    out = list(line)
    i, n = 0, len(line)
    while i < n:
        c = line[i]
        if c == "/" and i + 1 < n and line[i + 1] == "/":
            for j in range(i, n):
                out[j] = " "
            break
        if c in "\"'`":
            j = i + 1
            while j < n and line[j] != c:
                j += 2 if line[j] == "\\" else 1
            for k in range(i, min(j + 1, n)):
                out[k] = " "
            i = j + 1
            continue
        i += 1
    return "".join(out)


def mutants(lines):
    found = []
    in_comment = False
    for number, line in enumerate(lines, 1):
        stripped = line.strip()
        if "/*" in stripped:
            in_comment = True
        if in_comment:
            if "*/" in stripped:
                in_comment = False
            continue
        if stripped.startswith(("//", "import ", ".pragma")):
            continue
        visible = masked(line)
        for pattern, replacement in OPERATORS:
            for match in re.finditer(pattern, visible):
                start, end = match.span()
                if replacement is None:
                    value = int(match.group(1))
                    replacement_text = "0" if value == 1 else str(value + 1)
                else:
                    replacement_text = replacement
                changed = line[:start] + replacement_text + line[end:]
                if changed != line:
                    found.append((number, line.strip(), changed.strip(), changed))
    return found


def limit_memory():
    resource.setrlimit(resource.RLIMIT_AS, (MEMORY_BYTES, MEMORY_BYTES))


def run_tests(copy, tests, env, problems=None):
    for spec in tests:
        path, _, functions = spec.partition("@")
        try:
            result = subprocess.run([QMLTESTRUNNER, "-input", path, "-import", "frontend/ui",
                                     "-import", "frontend/tests/imports"] + functions.split(),
                                    cwd=copy, env=env, capture_output=True, text=True,
                                    errors="replace", timeout=TIMEOUT_SECONDS, preexec_fn=limit_memory)
        except subprocess.TimeoutExpired:
            if problems is not None:
                problems.append(f"{path} ran past {TIMEOUT_SECONDS} s (raise TIMEOUT_S)")
            return False
        if result.returncode != 0 or "Totals: 0 passed" in result.stdout:
            if problems is not None:
                problems.append(f"{path} fails")
            return False
        # What scripts/qml-tests.sh also fails on: a change that only makes a
        # handler throw would otherwise read as unnoticed.
        if SCRIPT_PROBLEM.search(result.stdout + result.stderr):
            if problems is not None:
                problems.append(f"{path} prints a script error or binding loop")
            return False
    return True


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    target, tests = sys.argv[1], sys.argv[2:]
    source = open(os.path.join(REPO, target)).read()
    lines = source.split("\n")
    env = dict(os.environ, QT_QPA_PLATFORM=os.environ.get("QT_QPA_PLATFORM", "offscreen"),
               LANG=os.environ.get("LANG", "C.UTF-8"))
    base = os.environ.get("WORK", os.path.join(os.environ.get("TMPDIR", "/tmp"), "remarkable-lichess-mutation"))
    os.makedirs(base, exist_ok=True)
    work = tempfile.mkdtemp(prefix="sweep-", dir=base)
    try:
        copies = []
        for index in range(JOBS):
            copy = os.path.join(work, str(index))
            for part in ("ui", "assets", "tests"):
                shutil.copytree(os.path.join(REPO, "frontend", part), os.path.join(copy, "frontend", part))
            copies.append(copy)
        problems = []
        if not run_tests(copies[0], tests, env, problems):
            sys.exit("the unchanged file fails its tests: " + "; ".join(problems))
        candidates = mutants(lines)
        names = " ".join(os.path.basename(t.split("@")[0]) + (" (some)" if "@" in t else "") for t in tests)
        print(f"{target}: {len(candidates)} changes against {names}", flush=True)
        free = Queue()
        for copy in copies:
            free.put(copy)

        def judge(candidate):
            number, before, after, changed = candidate
            copy = free.get()
            try:
                path = os.path.join(copy, target)
                edited = list(lines)
                edited[number - 1] = changed
                with open(path, "w") as handle:
                    handle.write("\n".join(edited))
                caught = not run_tests(copy, tests, env)
                with open(path, "w") as handle:
                    handle.write(source)
                return number, before, after, caught
            finally:
                free.put(copy)

        with ThreadPoolExecutor(JOBS) as pool:
            results = list(pool.map(judge, candidates))
        survivors = [result for result in results if not result[3]]
        print(f"caught {len(results) - len(survivors)}/{len(results)}; unnoticed {len(survivors)}")
        for number, before, after, _ in survivors:
            print(f"  line {number}: {before}\n          -> {after}")
    finally:
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()

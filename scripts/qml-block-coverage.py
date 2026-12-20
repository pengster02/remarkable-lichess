#!/usr/bin/env python3
"""Which test functions reach each line of a UI file, block by block.

Usage:  scripts/qml-block-coverage.py OUT TARGET[,TARGET...] TEST [TEST ...]
        WORKERS=4 (test files run at once)  KEEP=1 (keep the scratch copy)
        QMLTESTRUNNER=path (default /usr/lib/qt6/bin/qmltestrunner)

Copies frontend/ to a scratch directory and, in each TARGET, marks every
JavaScript block that opens at the end of a line (function bodies,
if/else/for/while/do/try/catch/finally, arrow and anonymous function
bodies, `onSignal: {` handlers) with a call that logs the block the first
time each test function enters it. One-line property bindings and one-line
signal handlers outside those blocks are marked too, where a
scripts/mutation-sweep.py change falls on them: a binding logs when it is
evaluated, a handler when it runs. Every TEST file then runs once there.
Each line of a TARGET is credited to the innermost marked block around it
(a marked binding or handler to itself); an opener's own line goes to the
block around it, since its condition runs there. Consecutive lines reached
by the same test functions form a region.

Writes OUT-<target name>.json:
  {"file_seconds": {"frontend/tests/tst_x.qml": 12.5, ...},
   "regions": {"L<first>": {"range": [first, last],
                            "tests": ["frontend/tests/tst_x.qml@Case::test_y", ...]}}}
A test path followed by "@*" means the file's initTestCase or
cleanupTestCase reached the block, so the whole file counts.
Regions with no tests are code no test reaches. Lines left unmarked
(declarations, bindings over several lines) are listed in
OUT-<target name>.unmapped.

scripts/sliced-sweep.py takes the JSON and runs scripts/mutation-sweep.py
on each region against only the tests that reach it.
Exits non-zero, after writing everything, if any test failed, a file
printed no totals or the marked copy printed a script error or binding
loop: it must pass as the real one does before a sweep may skip its
unchanged-file run.
"""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RUNNER = os.environ.get("QMLTESTRUNNER", "/usr/lib/qt6/bin/qmltestrunner")

OPENER = re.compile(
    r"(^\s*(\}\s*)?(if|else\s+if|for|while)\s*\(.*\)\s*\{$)"
    r"|(^\s*(\}\s*)?(else|try|finally|do)\s*\{$)"
    r"|(^\s*(\}\s*)?catch\s*\([^)]*\)\s*\{$)"
    r"|(\bfunction\s*\w*\s*\([^)]*\)\s*\{$)"
    r"|(=>\s*\{$)"
    r"|(^\s*on[A-Z]\w*\s*:\s*\{$)")
# A binding whose value is a block of statements, outside any JavaScript.
BLOCK_BINDING = re.compile(r"^\s*((readonly|required|default)\s+)*(property\s+[\w<>.]+\s+)?"
                           r"[A-Za-z][\w.]*\s*:\s*\{$")
ONE_LINE_FUNCTION = re.compile(r"^\s*function\s+\w+\s*\([^)]*\)\s*\{.*\}$")
# A one-line binding or handler outside any JavaScript block: `name: rest`.
BINDING = re.compile(r"^(\s*)((?:(?:readonly|required|default)\s+)*property\s+[\w<>.]+\s+\w+"
                     r"|[A-Za-z][\w.]*)\s*:\s*(\S.*)$")
HANDLER = re.compile(r"(^|\.)on[A-Z]\w*$")
# A line ending like this goes on to the next one.
CONTINUES = re.compile(r"(&&|\|\||[-+*/%?:,(\[=!<>{])\s*$")
# A data row's tag may itself hold brackets ("9… Nb8? (Black's mistake)").
MARKER = re.compile(r"^QDEBUG : qmltestrunner::(\w+)::(\w+)\((.*)\) qml: COV:L(\d+)")


def code_only(line):
    """The line without string contents and // comments."""
    out, quote, i = [], None, 0
    while i < len(line):
        c = line[i]
        if quote:
            if c == "\\":
                i += 2
                continue
            if c == quote:
                quote = None
                out.append(c)
        elif c in "\"'`":
            quote = c
            out.append(c)
        elif line.startswith("//", i):
            break
        else:
            out.append(c)
        i += 1
    return "".join(out)


def block_map(lines):
    """The openers to mark, and for each line the innermost marked block's opener."""
    openers, owner, stack = set(), {}, []
    for i, raw in enumerate(lines, start=1):
        code = code_only(raw).rstrip()
        marked = bool(OPENER.search(code) or (BLOCK_BINDING.match(code) and not any(stack)))
        marked = marked and code.endswith("{")
        if marked:
            openers.add(i)
        snapshot = None
        pushes = code.count("{")
        for c in code:
            if c == "}":
                if stack:
                    stack.pop()
            elif c == "{":
                if snapshot is None:
                    snapshot = [s for s in stack if s]
                pushes -= 1
                # Only the line's last brace opens the marked block.
                stack.append(i if (marked and pushes == 0) else 0)
        if snapshot is None:
            snapshot = [s for s in stack if s]
        owner[i] = snapshot[-1] if snapshot else None
    return openers, owner


def comment_start(line):
    """Where a trailing // comment starts in `line`, outside strings."""
    quote, i = None, 0
    while i < len(line):
        c = line[i]
        if quote:
            if c == "\\":
                i += 2
                continue
            if c == quote:
                quote = None
        elif c in "\"'`":
            quote = c
        elif line.startswith("//", i):
            return i
        i += 1
    return len(line)


def balanced(code):
    depth = 0
    for c in code:
        depth += c in "([{"
        depth -= c in ")]}"
        if depth < 0:
            return False
    return depth == 0


def indent_of(line):
    return len(line) - len(line.lstrip())


def binding_marks(lines, owner, wanted):
    """For each binding or signal handler outside every marked block that
    holds a line in `wanted` and is safe to wrap: its first line, mapped
    to (its last line, {line: rewritten line})."""
    marks, i = {}, 1
    while i <= len(lines):
        first = i
        i += 1
        raw = lines[first - 1]
        m = BINDING.match(code_only(raw).rstrip()) if owner[first] is None else None
        if not m:
            continue
        indent, name, rest = m.groups()
        if (name == "id" or " alias " in f" {name} " or rest.startswith(("{", "function"))
                or re.match(r"^[A-Z]\w*(\.\w+)*\s*\{", rest)):
            continue
        # The binding runs on while brackets stay open, a line ends in an
        # operator, or the next line is indented deeper.
        last, depth = first, 0
        while True:
            code = code_only(lines[last - 1]).rstrip()
            depth += sum(c in "([{" for c in code) - sum(c in ")]}" for c in code)
            following = next((j for j in range(last + 1, len(lines) + 1) if lines[j - 1].strip()), None)
            if following is None or not (depth > 0 or CONTINUES.search(code) or
                                         indent_of(lines[following - 1]) > len(indent)):
                break
            last = following
            if last - first > 15:
                break
        span = range(first, last + 1)
        text = " ".join(code_only(lines[j - 1]) for j in span)
        if (last - first > 15 or depth != 0 or "=>" in text or any(owner[j] is not None for j in span)
                or not any(j in wanted for j in span)):
            continue
        i = last + 1
        head = raw.index(":", len(indent) + len(name)) + 1
        tail_line = lines[last - 1]
        cut = comment_start(tail_line)
        tail, comment = tail_line[:cut].rstrip(), tail_line[cut:]
        if tail.endswith(";"):
            tail = tail[:-1].rstrip()
        handler = HANDLER.search(name)
        rewritten = {j: lines[j - 1] for j in span}
        if handler:
            rewritten[first] = raw[:head] + " { Cov.hit(@);" + raw[head:]
            close = " }"
        else:
            rewritten[first] = raw[:head] + " (Cov.hit(@), (" + raw[head:].lstrip()
            close = "))"
        if last == first:
            cut = comment_start(rewritten[first])
            tail, comment = rewritten[first][:cut].rstrip(), rewritten[first][cut:]
            if tail.endswith(";"):
                tail = tail[:-1].rstrip()
        rewritten[last] = tail + close + (" " + comment if comment else "")
        marks[first] = (last, rewritten)
    return marks


def load_sweep():
    spec = importlib.util.spec_from_file_location("sweep", os.path.join(REPO, "scripts/mutation-sweep.py"))
    sweep = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(sweep)
    return sweep


def sweep_changes(lines):
    """The lines scripts/mutation-sweep.py would change."""
    return {change[0] for change in load_sweep().mutants(lines)}


def reset_each_test(path):
    """Starts every test function of each TestCase in `path` with a fresh record."""
    lines = open(path).read().split("\n")
    out, i = [], 0
    while i < len(lines):
        out.append(lines[i])
        m = re.match(r"^(\s*)TestCase\s*\{\s*$", lines[i])
        if m:
            indent = m.group(1)
            end = next((j for j in range(i + 1, len(lines)) if lines[j].startswith(indent + "}")
                        and not lines[j].startswith(indent + " ")), len(lines))
            body = next((lines[j][:len(lines[j]) - len(lines[j].lstrip())] for j in range(i + 1, end)
                         if lines[j].strip()), indent + "    ")
            init = next((j for j in range(i + 1, end)
                         if re.match(r"^" + re.escape(body) + r"function init\(\)\s*\{\s*$", lines[j])), None)
            if init is None:
                out.append(body + "function init() { Cov.reset() }")
            else:
                lines[init] = lines[init] + " Cov.reset();"
        i += 1
    open(path, "w").write('import "../ui/Cov.js" as Cov\n' + "\n".join(out))


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    out_prefix, targets, tests = sys.argv[1], sys.argv[2].split(","), sys.argv[3:]
    missing = [path for path in targets + tests if not os.path.exists(os.path.join(REPO, path))]
    if missing:
        sys.exit("no such file: " + ", ".join(missing))
    work = tempfile.mkdtemp(prefix="blockcov-", dir=os.environ.get("TMPDIR", "/tmp"))
    problems = []
    try:
        for part in ("ui", "assets", "tests"):
            shutil.copytree(os.path.join(REPO, "frontend", part), os.path.join(work, "frontend", part))
        with open(os.path.join(work, "frontend/ui/Cov.js"), "w") as f:
            f.write('.pragma library\nvar seen = ({})\n'
                    'function reset() { seen = ({}) }\n'
                    'function hit(n) { if (seen[n]) return; seen[n] = true; console.log("COV:L" + n) }\n')
        maps = []
        for index, target in enumerate(targets):
            path = os.path.join(work, target)
            lines = open(path).read().split("\n")
            openers, owner = block_map(lines)
            marked = list(lines)
            for i in openers:
                marked[i - 1] = lines[i - 1] + f" Cov.hit({index * 100000 + i});"
            for first, (last, rewritten) in binding_marks(lines, owner, sweep_changes(lines)).items():
                for j, line in rewritten.items():
                    marked[j - 1] = line.replace("Cov.hit(@)", f"Cov.hit({index * 100000 + first})")
                    owner[j] = first
            for i, line in enumerate(lines, start=1):
                code = code_only(line).rstrip()
                if ONE_LINE_FUNCTION.match(code) and balanced(code):
                    brace = line.index("{", line.index("function")) + 1
                    marked[i - 1] = line[:brace] + f" Cov.hit({index * 100000 + i});" + line[brace:]
                    owner[i] = i
            rel = os.path.relpath(os.path.join(work, "frontend/ui/Cov.js"), os.path.dirname(path))
            open(path, "w").write(f'import "{rel}" as Cov\n' + "\n".join(marked))
            maps.append((target, lines, owner))
        for name in os.listdir(os.path.join(work, "frontend/tests")):
            if name.endswith(".qml"):
                reset_each_test(os.path.join(work, "frontend/tests", name))

        env = dict(os.environ, QT_QPA_PLATFORM="offscreen", LANG="C.UTF-8")
        # What scripts/qml-tests.sh fails a run on: the marks must add none.
        SCRIPT_PROBLEM = load_sweep().SCRIPT_PROBLEM

        def run(test):
            started = time.monotonic()
            proc = subprocess.Popen([RUNNER, "-maxwarnings", "0", "-input", test, "-import", "frontend/ui",
                                     "-import", "frontend/tests/imports"], cwd=work, env=env,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                    errors="replace")
            found, totals, script_problem = {}, None, None
            for line in proc.stdout:
                if script_problem is None and SCRIPT_PROBLEM.search(line):
                    script_problem = line.strip()
                m = MARKER.match(line)
                if m:
                    case, function = m.group(1), m.group(2)
                    key = (f"{test}@*" if function in ("initTestCase", "cleanupTestCase")
                           else f"{test}@{case}::{function}")
                    found.setdefault(int(m.group(4)), set()).add(key)
                elif line.startswith("Totals"):
                    totals = line.strip()
            proc.wait()
            print(test, totals or "no totals", file=sys.stderr, flush=True)
            if not totals or not re.search(r"\b0 failed", totals):
                problems.append(f"{test}: {totals or 'no totals'}")
            if script_problem:
                problems.append(f"{test}: {script_problem}")
            return found, round(time.monotonic() - started, 1)

        hits, seconds = {}, {}
        with ThreadPoolExecutor(int(os.environ.get("WORKERS", "4"))) as pool:
            for test, (found, took) in zip(tests, pool.map(run, tests)):
                seconds[test] = took
                for n, keys in found.items():
                    hits.setdefault(n, set()).update(keys)
        for index, (target, lines, owner) in enumerate(maps):
            regions, unmapped, current = {}, [], None
            for i in range(1, len(lines) + 1):
                block = owner[i]
                if block is None:
                    unmapped.append(i)
                    current = None
                    continue
                reached = sorted(hits.get(index * 100000 + block, ()))
                if current and current["tests"] == reached and current["range"][1] == i - 1:
                    current["range"][1] = i
                else:
                    current = {"range": [i, i], "tests": reached}
                    regions[f"L{i}"] = current
            name = os.path.splitext(os.path.basename(target))[0]
            with open(f"{out_prefix}-{name}.json", "w") as f:
                json.dump({"file_seconds": seconds, "regions": regions}, f, indent=1)
            with open(f"{out_prefix}-{name}.unmapped", "w") as f:
                f.write(" ".join(map(str, unmapped)) + "\n")
            unreached = sum(1 for region in regions.values() if not region["tests"])
            print(f"{target}: {len(regions)} regions, {unreached} reached by no test, "
                  f"{len(unmapped)} lines outside any block", file=sys.stderr)
    finally:
        if os.environ.get("KEEP"):
            print("kept", work, file=sys.stderr)
        else:
            shutil.rmtree(work, ignore_errors=True)
    if problems:
        sys.exit("tests did not all pass on the marked copy:\n  " + "\n  ".join(problems))


if __name__ == "__main__":
    main()

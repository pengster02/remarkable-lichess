#!/usr/bin/env python3
"""Self-test for the portable guard hook (agent-guardrails L3). Stdlib only; writes nothing.

Run:  python3 test_guard.py          (or let pytest / unittest discover it)
Keep it, guard.py, judge-files.json and guard-cases.jsonl together (.claude/hooks/ in a repo).
Each line of guard-cases.jsonl is a PreToolUse event and the text the hook's warning must contain
("" = no warning). The test pipes each event to the hook exactly as Claude Code does. "ROOT" in a
path is a throwaway project root; "HOOKROOT" is two folders above the hook (its fallback root).
A case with "needs" is skipped when that glob is not in this repo's judge-files.json.

DECISION: data-driven cases, the hook run where it is installed, nothing written.
  Alt 1 (chosen): JSONL cases piped to the real file - a repo adds a case by adding a line, and the
         test runs even where a repo's own guard refuses scripts that write gate-named files.
  Alt 2: copy the hook into a temp repo and write real files there (symlinks, a missing config) -
         tests more, but sim-shorts' guard refused it (2026-11-29), and so would other strict guards.
  Not covered here: symlinked paths (realpath is used; shared with job-automation's audited hook).
"""

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
HOOK = os.path.join(HERE, "guard.py")
CASES = os.path.join(HERE, "guard-cases.jsonl")


def _guard():
    spec = importlib.util.spec_from_file_location("guard_under_test", HOOK)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _fill(value, root, hookroot):
    if isinstance(value, str):
        return value.replace("HOOKROOT", hookroot).replace("ROOT", root)
    if isinstance(value, dict):
        return {k: _fill(v, root, hookroot) for k, v in value.items()}
    return value


class GuardCases(unittest.TestCase):
    def test_cases(self):
        patterns = _guard().judge_patterns()
        root = os.path.realpath(tempfile.gettempdir())
        root = os.path.join(root, "guard-test-project")      # never created: paths are only compared
        hookroot = os.path.dirname(os.path.dirname(HERE))
        with open(CASES, encoding="utf-8") as fh:
            cases = [json.loads(line) for line in fh if line.strip()]
        self.assertGreater(len(cases), 10)
        for case in cases:
            with self.subTest(case["name"]):
                if case.get("needs") and case["needs"] not in patterns:
                    continue
                env = dict(os.environ)
                env.pop("CLAUDE_PROJECT_DIR", None)
                if case.get("env_root", True):
                    env["CLAUDE_PROJECT_DIR"] = root
                raw = case["raw"] if "raw" in case else json.dumps(_fill(case.get("event", {}), root, hookroot))
                p = subprocess.run([sys.executable, HOOK], input=raw, capture_output=True, text=True,
                                   env=env, timeout=20)
                self.assertEqual(p.returncode, 0, p.stderr)
                got = json.loads(p.stdout)["hookSpecificOutput"]["additionalContext"] if p.stdout.strip() else ""
                if case["expect"]:
                    self.assertIn(case["expect"], got)
                else:
                    self.assertEqual(got, "")

    def test_missing_config_keeps_defaults(self):
        pats = _guard().judge_patterns(hook_dir=os.path.join(HERE, "no-such-folder"))
        self.assertIn(".claude/settings.json", pats)
        self.assertIn(".claude/hooks/guard.py", pats)
        self.assertEqual(len(pats), 3)

    def test_credentials_list(self):
        g = _guard()
        root = os.path.join(os.path.realpath(tempfile.gettempdir()), "guard-test-project")
        creds = ["deploy-key", "keys/*.pem"]
        read = lambda path: g.warnings_for({"tool_name": "Read", "tool_input": {"file_path": path}},
                                           root, [], creds)
        self.assertTrue(read(os.path.join(root, "deploy-key")))
        self.assertTrue(read("keys/site.pem"))
        self.assertEqual(read("docs/deploy-key"), [])          # same name elsewhere stays quiet
        self.assertEqual(read(os.path.join(root, "README.md")), [])
        bash = g.warnings_for({"tool_name": "Bash", "tool_input": {"command": "scp deploy-key host:"}},
                              root, [], creds)
        self.assertTrue(bash)
        self.assertEqual(g.credential_patterns(hook_dir=os.path.join(HERE, "no-such-folder")), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)

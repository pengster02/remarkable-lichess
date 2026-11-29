#!/usr/bin/env python3
"""Portable PreToolUse guard (agent-guardrails L1 + L2). Warn-only: prints additionalContext, exits 0.

Copy to <repo>/.claude/hooks/guard.py with judge-files.json beside it, and wire it in
.claude/settings.json (see settings-snippet.json). Python 3.8+, stdlib only.

Warns on:
  L2 Read, Grep or Bash that touches a credential FILE NAME: .env and .env.* (not .example,
     .sample or .template), .envrc, .netrc, secrets.json, id_<alnum> keys, a `secrets` directory,
     and names holding "token(s)" or "credential(s)" as a whole word.
  L1 edits of judge files (globs in judge-files.json): Edit/Write/MultiEdit/NotebookEdit, and in Bash
     `sed -i`, `perl -i`, `>` / `>>` redirects and `tee` aimed at one.
  L1 `--no-verify` on git commit or push (it skips the repo's hooks).
Never blocks. Fails open: any error means no output and exit 0.
Not covered: names built at run time (`cat $(echo .e)nv`), values pasted into a command,
`python -c` writes, and edits made outside Claude Code.

DECISION: warn, not block.
  Alt 1 (chosen): warn via additionalContext. A wrong match costs one line of context, and an
         unattended run is never stopped.
  Alt 2: deny via permissionDecision "deny". Stops a self-graded edit outright, but a false match halts
         a run, and the owner must approve every legitimate gate change (sim-shorts #382 does this
         with a `Gate change:` handshake; adopt that only on the owner's yes).
DECISION: judge list in a JSON file beside the hook.
  Alt 1 (chosen): judge-files.json, globs matched with fnmatch on the repo-relative path, so a new
         file that fits a pattern counts before it exists. The JSON is itself listed as a judge file.
  Alt 2: a Python list inside this file. One file to copy, but every repo then forks the hook's code.
  Alt 3: a marker comment in each judge file. Needs every file edited; JSON/YAML have no safe slot.
"""

import fnmatch
import json
import os
import re
import shlex
import sys

HOOK_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("CLAUDE_PROJECT_DIR") or os.path.dirname(os.path.dirname(HOOK_DIR))

CRED_WARNING = ("This touches a credential file. Do not repeat any value from it in chat, "
                "files, logs or URLs.")
JUDGE_WARNING = ("this file judges the work (tests, gates, scorers, hooks or settings); change it "
                 "only when the owner's request names it, and say so in your report")
NO_VERIFY_WARNING = ("--no-verify skips this repo's git hooks; do it only when the owner's request "
                     "names it")

_ENV_RE = re.compile(r"^\.env(\..+)?$")
_ENV_OK = {"example", "sample", "template"}
_EXACT = {".envrc", ".netrc", "secrets.json"}
_KEYFILE_RE = re.compile(r"^id_[a-z0-9]+$")
_WORD_CRED_RE = re.compile(r"(?<![a-z])(?:tokens?|credentials?)(?![a-z])")
_SPLIT_RE = re.compile(r"[<>|;&()]")
_INPLACE_RE = re.compile(r"\b(?:sed\b[^|;&]*\s(?:-[a-zA-Z]*i|--in-place)|perl\b[^|;&]*\s-[a-zA-Z]*i)")
_REDIRECT_RE = re.compile(r"(?:\d?>>?|\btee\b(?:\s+-a)?)\s*(['\"]?)([^\s;&|'\"]+)\1")
_NO_VERIFY_RE = re.compile(r"\bgit\b[^;&|]*\b(?:commit|push)\b[^;&|]*\s--no-verify\b")


def judge_patterns(hook_dir=HOOK_DIR):
    """Globs from judge-files.json; the hook and its config always count."""
    pats = [".claude/hooks/guard.py", ".claude/hooks/judge-files.json", ".claude/settings.json"]
    try:
        with open(os.path.join(hook_dir, "judge-files.json"), encoding="utf-8") as fh:
            data = json.load(fh)
        pats += [p for p in data.get("patterns", []) if isinstance(p, str)]
    except (OSError, ValueError, AttributeError):
        pass
    return pats


def is_judge_path(path, root=ROOT, patterns=None):
    if not path:
        return False
    full = path if os.path.isabs(path) else os.path.join(root, path)
    rel = os.path.relpath(os.path.realpath(full), os.path.realpath(root))
    if rel.startswith(".."):
        return False
    return any(fnmatch.fnmatchcase(rel, p) for p in (patterns or judge_patterns()))


def is_cred_name(word):
    word = word.strip("'\"")
    if not word or word.startswith("-"):
        return False
    parts = [p for p in re.split(r"[\\/]+", word) if p]
    if not parts:
        return False
    if "secrets" in parts[:-1] or (parts[-1].lower() == "secrets" and word.endswith(("/", "\\"))):
        return True
    base = parts[-1].lower()
    if base in _EXACT or _KEYFILE_RE.match(base):
        return True
    if _ENV_RE.match(base):
        return base.rpartition(".")[2] not in _ENV_OK
    return bool(_WORD_CRED_RE.search(base))


def words(command):
    command = _SPLIT_RE.sub(" ", command)
    try:
        ws = shlex.split(command)
    except ValueError:
        ws = command.split()
    out = []
    for w in ws:
        out.extend(w.split("=", 1) if w.startswith("-") and "=" in w else [w])
    return out


def warnings_for(payload, root=ROOT, patterns=None):
    tool = payload.get("tool_name", "")
    inp = payload.get("tool_input")
    if not isinstance(inp, dict):
        return []
    out = []
    if tool in ("Read", "Grep", "Glob"):
        if any(is_cred_name(str(inp.get(k) or "")) for k in ("file_path", "path", "glob", "pattern")
               if k != "pattern" or tool == "Glob"):
            out.append(CRED_WARNING)
    elif tool == "Bash":
        cmd = str(inp.get("command") or "")
        if any(is_cred_name(w) for w in words(cmd)):
            out.append(CRED_WARNING)
        targets = []
        if _INPLACE_RE.search(cmd):
            targets += [w.strip("'\"") for w in words(cmd)]
        targets += [m.group(2) for m in _REDIRECT_RE.finditer(cmd)]
        hit = sorted({t for t in targets if is_judge_path(t, root, patterns)})
        if hit:
            out.append(f"{', '.join(hit)}: {JUDGE_WARNING}")
        if _NO_VERIFY_RE.search(cmd):
            out.append(NO_VERIFY_WARNING)
    elif tool in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
        path = str(inp.get("file_path") or inp.get("notebook_path") or "")
        if is_judge_path(path, root, patterns):
            out.append(f"{os.path.relpath(path, root) if os.path.isabs(path) else path}: {JUDGE_WARNING}")
    return out


def main():
    try:
        msgs = warnings_for(json.load(sys.stdin))
        if msgs:
            print(json.dumps({"hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "additionalContext": " ".join(msgs)}}))
    except Exception:  # noqa: BLE001 - fail open
        pass
    sys.exit(0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Portable PreToolUse guard (agent-guardrails L1 + L2). Warn-only: prints additionalContext, exits 0.

Copy to <repo>/.claude/hooks/guard.py with judge-files.json beside it, and wire it in
.claude/settings.json (see settings-snippet.json). Python 3.8+, stdlib only.

Warns on:
  L2 Read, Grep or Bash that touches a credential FILE NAME: .env and .env.* (not .example,
     .sample or .template), <name>.env, .envrc, .netrc, secrets.json, id_<alnum> keys, a `secrets`
     directory, names holding "token(s)" or "credential(s)" as a whole word, and the repo-relative
     globs under "credentials" in judge-files.json (key files with ordinary names).
  L1 edits of judge files (globs in judge-files.json): Edit/Write/MultiEdit/NotebookEdit, and in Bash
     `sed -i`, `perl -i`, `>` / `>>` redirects, `tee`, the destination of `cp` / `install`, and
     any path given to `mv` / `rm` / `truncate` (also `git mv` / `git rm`) aimed at one.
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
DECISION: a repo's own key files go in judge-files.json "credentials" (repo-relative globs).
  Alt 1 (chosen): per-repo globs, e.g. a deploy key named `remarkable` at the repo root. Matches only
         that path, so the same word elsewhere stays quiet.
  Alt 2: widen the built-in name rules. Every repo would warn on a bare word like `remarkable`.
  Alt 3: warn on every file under ~/.ssh or ~/.config. Catches more, but those live outside the repo
         and most reads there are harmless config.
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
_NAMED_ENV_RE = re.compile(r"^[\w.-]+\.env$")
_ENV_OK = {"example", "sample", "template"}
_EXACT = {".envrc", ".netrc", "secrets.json"}
_KEYFILE_RE = re.compile(r"^id_[a-z0-9]+$")
_WORD_CRED_RE = re.compile(r"(?<![a-z])(?:tokens?|credentials?)(?![a-z])")
_SPLIT_RE = re.compile(r"[<>|;&()]")
_INPLACE_RE = re.compile(r"\b(?:sed\b[^|;&]*\s(?:-[a-zA-Z]*i|--in-place)|perl\b[^|;&]*\s-[a-zA-Z]*i)")
_REDIRECT_RE = re.compile(r"(?:\d?>>?|\btee\b(?:\s+-a)?)\s*(['\"]?)([^\s;&|'\"]+)\1")
_NO_VERIFY_RE = re.compile(r"\bgit\b[^;&|]*\b(?:commit|push)\b[^;&|]*\s--no-verify\b")
_SEGMENT_RE = re.compile(r"[;&|()\n]")
# cp/install write only their last argument; mv also removes its sources, and rm/truncate change
# every path they name (from job-automation's audited hook, 2026-11-28).
_DEST_ONLY = {"cp", "install"}
_ALL_ARGS = {"mv", "rm", "truncate"}
_PREFIXES = ("sudo", "command", "env", "nohup", "time")


def _config_list(hook_dir, key):
    try:
        with open(os.path.join(hook_dir, "judge-files.json"), encoding="utf-8") as fh:
            data = json.load(fh)
        return [p for p in data.get(key, []) if isinstance(p, str)]
    except (OSError, ValueError, AttributeError, TypeError):
        return []


def judge_patterns(hook_dir=HOOK_DIR):
    """Globs from judge-files.json; the hook and its config always count."""
    pats = [".claude/hooks/guard.py", ".claude/hooks/judge-files.json", ".claude/settings.json"]
    return pats + _config_list(hook_dir, "patterns")


def credential_patterns(hook_dir=HOOK_DIR):
    """Repo-relative globs for this repo's own key files ("credentials" in judge-files.json)."""
    return _config_list(hook_dir, "credentials")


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
    if _NAMED_ENV_RE.match(base):
        return True
    return bool(_WORD_CRED_RE.search(base))


def is_cred(word, root=ROOT, creds=()):
    """A credential by name, or a path matching one of this repo's "credentials" globs."""
    if is_cred_name(word):
        return True
    word = word.strip("'\"")
    return bool(creds) and bool(word) and not word.startswith("-") and is_judge_path(word, root, creds)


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


def file_command_targets(cmd):
    """Paths that cp/install/mv/rm/truncate (and git mv/rm) in `cmd` may change."""
    out = []
    for seg in _SEGMENT_RE.split(cmd):
        ws = [w for w in words(seg) if "=" not in w or w.startswith(("-", "/", "."))]
        while ws and ws[0] in _PREFIXES:
            ws = ws[1:]
        if len(ws) > 1 and ws[0] == "git" and ws[1] in ("mv", "rm"):
            ws = ws[1:]
        if not ws:
            continue
        name = os.path.basename(ws[0])
        args = [w.strip("'\"") for w in ws[1:] if not w.startswith("-")]
        if name in _DEST_ONLY and args:
            out.append(args[-1])
        elif name in _ALL_ARGS:
            out.extend(args)
    return out


def warnings_for(payload, root=ROOT, patterns=None, creds=None):
    tool = payload.get("tool_name", "")
    inp = payload.get("tool_input")
    if not isinstance(inp, dict):
        return []
    creds = credential_patterns() if creds is None else creds
    out = []
    if tool in ("Read", "Grep", "Glob"):
        if any(is_cred(str(inp.get(k) or ""), root, creds) for k in ("file_path", "path", "glob", "pattern")
               if k != "pattern" or tool == "Glob"):
            out.append(CRED_WARNING)
    elif tool == "Bash":
        cmd = str(inp.get("command") or "")
        if any(is_cred(w, root, creds) for w in words(cmd)):
            out.append(CRED_WARNING)
        targets = []
        if _INPLACE_RE.search(cmd):
            targets += [w.strip("'\"") for w in words(cmd)]
        targets += [m.group(2) for m in _REDIRECT_RE.finditer(cmd)]
        targets += file_command_targets(cmd)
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

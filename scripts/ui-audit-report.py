#!/usr/bin/env python3
"""Post-process a tst_audit.qml run (called by scripts/ui-audit.sh).

Writes <out>/audit.json, draws numbered finding boxes onto every audited
capture in <out>/audit/annotated/ (needs Pillow) and, given a baseline
audit.json, prints which findings are new or resolved. Anything printed here
is appended to audit.txt.

usage: ui-audit-report.py RUN_LOG OUT_DIR [BASELINE_JSON]
"""
import glob
import json
import os
import re
import subprocess
import sys

COLORS = {
    "off-canvas": (220, 0, 0), "text-collision": (220, 0, 0),
    "covered-target": (200, 0, 160), "overlap": (200, 0, 160), "eink-rule": (200, 0, 160),
    "small-target": (240, 120, 0), "clipped-target": (240, 120, 0),
    "contrast": (0, 90, 230), "small-font": (130, 50, 200),
    "clipped-text": (0, 150, 140), "overflow": (0, 150, 140), "truncated": (0, 150, 140),
}


def parse(log_path):
    findings, states = [], []
    with open(log_path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            match = re.search(r" qml: AUDIT(JSON|STATE)\|(.*)$", line.rstrip("\n"))
            if not match:
                continue
            payload = json.loads(match.group(2))
            (findings if match.group(1) == "JSON" else states).append(payload)
    return findings, states


def key(finding):
    return (finding["screen"], finding["check"], finding["what"], finding["where"])


def annotate(out_dir, findings):
    try:
        from PIL import Image, ImageDraw
    except ImportError:
        return 0
    by_state = {}
    for finding in findings:
        for occ in finding["occurrences"]:
            by_state.setdefault(occ["state"], []).append((finding, occ["rect"]))
    target = os.path.join(out_dir, "audit", "annotated")
    os.makedirs(target, exist_ok=True)
    written = 0
    for path in sorted(glob.glob(os.path.join(out_dir, "audit", "*.png"))):
        state = os.path.basename(path)[:-4]
        image = Image.open(path).convert("RGB")
        draw = ImageDraw.Draw(image)
        for finding, rect in by_state.get(state, []):
            color = COLORS.get(finding["check"], (0, 0, 0))
            x, y = max(0, rect["x"]), max(0, rect["y"])
            x2 = min(image.width - 1, rect["x"] + max(rect["w"], 2))
            y2 = min(image.height - 1, rect["y"] + max(rect["h"], 2))
            draw.rectangle([x, y, x2, y2], outline=color, width=3)
            label = finding["id"]
            ly = y - 16 if y >= 16 else y2 + 2
            draw.rectangle([x, ly, x + 7 * len(label) + 4, ly + 14], fill=color)
            draw.text((x + 2, ly + 1), label, fill=(255, 255, 255))
        image.save(os.path.join(target, state + ".png"))
        written += 1
    sheet = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ui-contact-sheet.py")
    if written and os.path.exists(sheet):
        subprocess.run([sys.executable, sheet, target], stdout=subprocess.DEVNULL, check=False)
    return written


def main():
    log_path, out_dir = sys.argv[1], sys.argv[2]
    baseline_path = sys.argv[3] if len(sys.argv) > 3 else None
    findings, states = parse(log_path)
    with open(os.path.join(out_dir, "audit.json"), "w", encoding="utf-8") as handle:
        json.dump({"findings": findings, "states": states}, handle, indent=1)
    written = annotate(out_dir, findings)
    print("=== Files")
    print("  %s/audit.json (%d findings, %d states)" % (out_dir, len(findings), len(states)))
    if written:
        print("  %s/audit/annotated/*.png (%d captures with numbered boxes) + sheet-*.png" % (out_dir, written))
    else:
        print("  annotated captures skipped (install Pillow)")

    if baseline_path:
        with open(baseline_path, encoding="utf-8") as handle:
            old = json.load(handle).get("findings", [])
        old_keys = {key(f): f for f in old}
        new_keys = {key(f): f for f in findings}
        added = [f for k, f in new_keys.items() if k not in old_keys]
        resolved = [f for k, f in old_keys.items() if k not in new_keys]
        print()
        print("=== Compared with baseline %s" % os.environ.get("BASELINE", baseline_path))
        print("  %d new, %d resolved, %d unchanged (matched on screen+check+item+location)"
              % (len(added), len(resolved), len(new_keys) - len(added)))
        for title, items in (("NEW", added), ("RESOLVED", resolved)):
            for f in sorted(items, key=lambda f: (f["screen"], f["check"])):
                print("  %-8s %-10s %-15s %s — %s" % (title, f["screen"][:10], f["check"], f["what"], f["detail"]))
    print()


if __name__ == "__main__":
    main()

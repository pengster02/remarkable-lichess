#!/bin/sh
# Automated UI audit. Boots the real main.qml offscreen at the Paper Pro
# Move's 954x1696 canvas, drives every main screen/state in light and dark
# mode (paging through paged content), and reports small touch targets,
# truncated/overflowing/clipped text, small text, WCAG contrast, items outside
# the canvas and overlapping targets. Findings never fail the run.
#
# Usage:   scripts/ui-audit.sh [screen ...]
#          screens: startup signin home newgame live history review settings
# Output:  ui-screenshots/audit.txt          readable report (also printed)
#          ui-screenshots/audit.json         findings + per-state metrics
#          ui-screenshots/audit/*.png        raw capture of every audited state
#          ui-screenshots/audit/annotated/   captures with numbered finding boxes
#                                            (+ contact sheets), needs Pillow
# Compare: BASELINE=old/audit.json scripts/ui-audit.sh   -> new / resolved list
#          (copy ui-screenshots/audit.json somewhere first; reruns replace it)
#
# Needs Qt 6 QML tooling (qmltestrunner); Python 3 for audit.json/annotations.
# See docs/ui-audit.md for what each check means and how to read the report.
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
OUT=ui-screenshots
AUDIT_DIR="$OUT/audit"
TEST=frontend/screenshots/tst_audit.qml

FUNCS=""
for screen in "$@"; do
    fn=$(grep -o "function test_[0-9]*_${screen}(" "$TEST" | sed 's/^function //; s/($//' || true)
    if [ -z "$fn" ]; then
        echo "unknown screen '$screen'; choose from:" \
            "$(grep -o 'function test_[0-9]*_[a-z]*(' "$TEST" | sed 's/^function test_[0-9]*_//; s/($//' |
               grep -v -e '^report$' -e '^selftest$' | tr '\n' ' ')" >&2
        exit 2
    fi
    FUNCS="$FUNCS UiAudit::$fn"
done
[ -z "$FUNCS" ] || FUNCS="UiAudit::test_00_selftest$FUNCS UiAudit::test_99_report"

if [ -n "${BASELINE:-}" ] && [ -f "$BASELINE" ]; then
    BASELINE_COPY="$(mktemp)"
    cp "$BASELINE" "$BASELINE_COPY"
else
    BASELINE_COPY=""
fi

rm -rf "$AUDIT_DIR"
mkdir -p "$AUDIT_DIR"
LOG="$AUDIT_DIR/run.log"
# -maxwarnings 0: the report is printed through console.log, one line each.
# shellcheck disable=SC2086
QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" "$QMLTESTRUNNER" -maxwarnings 0 \
    -input "$TEST" -import frontend/ui -import frontend/tests/imports $FUNCS > "$LOG" 2>&1 || true

sed -n 's/^QDEBUG : [^ ]* qml: AUDIT|//p' "$LOG" > "$OUT/audit.txt"
if [ ! -s "$OUT/audit.txt" ]; then
    echo "ui-audit: no report produced; last lines of $LOG:" >&2
    tail -n 30 "$LOG" >&2
    exit 1
fi
grep -E '^(FAIL!|QWARN).*' "$LOG" | grep -v 'AUDIT skipped' | head -n 20 > "$AUDIT_DIR/warnings.txt" || true

if command -v python3 >/dev/null 2>&1; then
    python3 scripts/ui-audit-report.py "$LOG" "$OUT" ${BASELINE_COPY:+"$BASELINE_COPY"} >> "$OUT/audit.txt"
fi
[ -z "$BASELINE_COPY" ] || rm -f "$BASELINE_COPY"

cat "$OUT/audit.txt"
if [ -s "$AUDIT_DIR/warnings.txt" ]; then
    echo
    echo "QML warnings/failures during the audit (first 20, see $LOG):"
    cat "$AUDIT_DIR/warnings.txt"
fi

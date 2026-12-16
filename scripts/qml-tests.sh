#!/bin/sh
# Runs the QML tests and also fails on what qmltestrunner only prints: a
# script error (ReferenceError, TypeError, ...), a binding loop or a failed
# assignment. Any of these can leave every test passing while a screen
# misbehaves, as a handler reading a variable that was removed would.
#
#   scripts/qml-tests.sh                                  # the whole suite
#   scripts/qml-tests.sh -input frontend/tests/tst_live_layout.qml
#
# Arguments go to qmltestrunner (default: -input frontend/tests); the import
# paths are added. QMLTESTRUNNER picks another runner, such as one built by
# scripts/newer-qt-tests.sh. The run's output is kept in a file named at the
# end when anything fails.
set -u
cd "$(dirname "$0")/.."
runner="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
log=$(mktemp "${TMPDIR:-/tmp}/qml-tests.XXXXXX")
[ "$#" -gt 0 ] || set -- -input frontend/tests
QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" LANG="${LANG:-C.UTF-8}" \
    "$runner" "$@" -import frontend/ui -import frontend/tests/imports > "$log" 2>&1
status=$?
grep -E '^(Config:|FAIL!|Totals:)' "$log"
problems=$(grep -E 'ReferenceError|TypeError|SyntaxError|RangeError|[Bb]inding loop|Unable to assign|Cannot assign|is not a function|Cannot read propert' "$log")
if [ -n "$problems" ]; then
    echo "Script errors or binding loops:"
    # Grouped by message: the test name that ran into it comes first.
    printf '%s\n' "$problems" | sed -E 's,^.*(file://|qml: ),\1,' | sort | uniq -c | sort -rn | head -20
    [ "$status" -ne 0 ] || status=1
fi
if ! grep -q '^Totals:' "$log"; then
    echo "The runner printed no totals:"
    tail -20 "$log"
    [ "$status" -ne 0 ] || status=1
fi
if [ "$status" -eq 0 ]; then
    rm -f "$log"
else
    echo "Full output: $log"
fi
exit "$status"

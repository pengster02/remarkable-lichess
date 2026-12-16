#!/bin/sh
# Memory soak of the frontend (frontend/stress/tst_screen_soak.qml): a long
# tablet session of live boards, Home, New game, Settings and Review, with
# the process's resident memory read every 50 cycles.
#
# Usage:   scripts/screen-soak.sh             default 800 cycles
#          CYCLES=2000 (cycles)  GROWTH=16 (megabytes allowed past cycle 50)
#          PAUSE=50 (milliseconds the event loop runs between cycles)
#          WORK=dir (scratch directory, default under ${TMPDIR:-/tmp})
#
# Prints the readings. Exits non-zero if memory grows more than allowed.
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
WORK="${WORK:-${TMPDIR:-/tmp}/remarkable-lichess-screen-soak}"
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" LANG="${LANG:-C.UTF-8}"
export QML_XHR_ALLOW_FILE_READ=1

mkdir -p "$WORK"
rm -rf "$WORK/frontend"
mkdir -p "$WORK/frontend/tests"
cp -R frontend/ui frontend/assets frontend/stress "$WORK/frontend/"
cp -R frontend/tests/imports "$WORK/frontend/tests/"
printf '.pragma library\nvar cycles = %s\nvar allowedGrowthMegabytes = %s\nvar pauseMilliseconds = %s\n' \
    "${CYCLES:-800}" "${GROWTH:-16}" "${PAUSE:-50}" > "$WORK/frontend/stress/ScreenSoakSettings.js"

log="$WORK/screen-soak.log"
status=0
(cd "$WORK" && "$QMLTESTRUNNER" -input frontend/stress/tst_screen_soak.qml \
    -import frontend/ui -import frontend/tests/imports > "$log" 2>&1) || status=$?

grep 'qml: readings ' "$log" | sed 's/.*qml: //' || true
grep -E '^(FAIL|QWARN|QCRITICAL|QFATAL)|TypeError|ReferenceError' "$log" | sort | uniq -c | head -10 || true
grep '^Totals:' "$log" || echo "Totals: none (the run did not finish)"
exit "$status"

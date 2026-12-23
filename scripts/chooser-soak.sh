#!/bin/sh
# Memory and stability soak of Review's saved-lines chooser
# (frontend/stress/tst_chooser_soak.qml): rounds of random saved lines,
# their rows made anew and their titles fitted again, with the process's
# resident memory read every 50 rounds.
#
# Usage:   scripts/chooser-soak.sh             default 800 rounds
#          CYCLES=2000 (rounds)  GROWTH=16 (megabytes allowed past round 50)
#          PAUSE=20 (milliseconds the event loop runs between rounds)
#          SEED=237 (the random lines' seed)
#          WORK=dir (scratch directory, default under ${TMPDIR:-/tmp})
#
# Prints the readings. Exits non-zero if memory grows more than allowed or
# the run does not finish.
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
WORK="${WORK:-${TMPDIR:-/tmp}/remarkable-lichess-chooser-soak}"
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" LANG="${LANG:-C.UTF-8}"
export QML_XHR_ALLOW_FILE_READ=1

mkdir -p "$WORK"
rm -rf "$WORK/frontend"
mkdir -p "$WORK/frontend/tests"
cp -R frontend/ui frontend/assets frontend/stress "$WORK/frontend/"
cp -R frontend/tests/imports "$WORK/frontend/tests/"
printf '.pragma library\nvar cycles = %s\nvar allowedGrowthMegabytes = %s\nvar pauseMilliseconds = %s\nvar seed = %s\n' \
    "${CYCLES:-800}" "${GROWTH:-16}" "${PAUSE:-20}" "${SEED:-237}" > "$WORK/frontend/stress/ChooserSoakSettings.js"

log="$WORK/chooser-soak.log"
status=0
(cd "$WORK" && "$QMLTESTRUNNER" -input frontend/stress/tst_chooser_soak.qml \
    -import frontend/ui -import frontend/tests/imports > "$log" 2>&1) || status=$?

grep 'qml: readings ' "$log" | sed 's/.*qml: //' || true
grep -E '^(FAIL|QWARN|QCRITICAL|QFATAL)|TypeError|ReferenceError|binding loop' "$log" | sort | uniq -c | head -10 || true
grep '^Totals:' "$log" || echo "Totals: none (the run did not finish)"
exit "$status"

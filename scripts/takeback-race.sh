#!/bin/sh
# Takeback race test (frontend/stress/tst_takeback_race.qml): the real app
# against a model of Lichess and of the backend's hold rules, with random
# interleavings of moves, premoves, takeback offers and answers, lost
# answers, the opponent's moves and offers, stream drops and time.
#
# Usage:   scripts/takeback-race.sh [first [last]]   default seeds 1 to 60
#          OFFER=0.3 (how often the opponent offers)  BOOST=0 (more answers)
#          STEPS=220 (random steps per seed)
#          WORK=dir (scratch directory, default under ${TMPDIR:-/tmp})
#
# Prints each seed's counts (moves sent, offers, accepts, races) and the
# trace of any failure. Exits non-zero if a seed fails. A failing seed
# replays exactly with the same seed and settings; turn what it finds into a
# test in frontend/tests.
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
FIRST="${1:-1}"
LAST="${2:-$([ $# -gt 0 ] && echo "$FIRST" || echo 60)}"
WORK="${WORK:-${TMPDIR:-/tmp}/remarkable-lichess-takeback-race}"
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" LANG="${LANG:-C.UTF-8}"

mkdir -p "$WORK"
rm -rf "$WORK/frontend"
mkdir -p "$WORK/frontend/tests"
cp -R frontend/ui frontend/assets frontend/stress "$WORK/frontend/"
cp -R frontend/tests/imports "$WORK/frontend/tests/"
printf '.pragma library\nvar firstSeed = %s\nvar lastSeed = %s\nvar offerRate = %s\nvar answerBoost = %s\nvar steps = %s\n' \
    "$FIRST" "$LAST" "${OFFER:-0.3}" "${BOOST:-0}" "${STEPS:-220}" > "$WORK/frontend/stress/TakebackRaceSeed.js"

log="$WORK/takeback-race.log"
(cd "$WORK" && "$QMLTESTRUNNER" -maxwarnings 0 -input frontend/stress/tst_takeback_race.qml \
    -import frontend/ui -import frontend/tests/imports > "$log" 2>&1) || true

grep 'qml: seed ' "$log" | sed 's/.*qml: //' || true
sed -n '/qml: FAILURES/,/^\(PASS\|FAIL\)/p' "$log" | sed 's/.*qml: //'
grep -E '^(QWARN|QCRITICAL|QFATAL)|TypeError|ReferenceError' "$log" | sort | uniq -c | head -10 || true
totals=$(grep '^Totals:' "$log" || echo "Totals: none (the run did not finish)")
echo "$totals"
echo "Log: $log"
case "$totals" in *" 0 failed"*) exit 0 ;; *) exit 1 ;; esac

#!/bin/sh
# Random-play stress test of the whole app (frontend/stress/tst_monkey.qml).
#
# Usage:   scripts/monkey.sh [seed ...]        default seeds: 1 2 3 4
#          STEPS=3000 (steps per seed)  JOBS=4 (seeds run at once)
#          WORK=dir (scratch directory, default under ${TMPDIR:-/tmp})
#          FRESH=1 (harvest the replies again even if WORK has them)
#
# 1. Copies frontend/ into WORK and runs the QML suite there once, with the
#    test backend logging every message it sends the app; those messages,
#    by type, become the monkey's replies (MonkeyLib.js). Later runs with the
#    same WORK reuse them; FRESH=1 harvests again after protocol changes.
# 2. Runs each seed, writing WORK/monkey-<seed>.log, and prints per seed the
#    steps taken, the result and any warning that is not the app's own log of
#    a backend error the run injected.
# Exits non-zero if a seed fails or warns. A failing seed replays exactly:
# run the same seed with the same STEPS and the same harvest.
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
STEPS="${STEPS:-3000}"
JOBS="${JOBS:-4}"
WORK="${WORK:-${TMPDIR:-/tmp}/remarkable-lichess-monkey}"
[ $# -gt 0 ] || set -- 1 2 3 4
export QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" LANG="${LANG:-C.UTF-8}"

mkdir -p "$WORK"
rm -rf "$WORK/frontend"
cp -R frontend "$WORK/frontend"

if [ "${FRESH:-0}" = 1 ] || [ ! -s "$WORK/MonkeyLib.js" ]; then
    echo "Harvesting replies from the QML suite (a few minutes)..."
    endpoint="$WORK/frontend/tests/imports/net/asivery/AppLoad/AppLoad.qml"
    grep -q 'messageReceived(1, JSON.stringify(message))' "$endpoint" || {
        echo "monkey.sh: the test backend no longer sends replies as expected; update the harvest" >&2
        exit 2
    }
    sed -i.orig 's|messageReceived(1, JSON.stringify(message))|console.log("HARVEST " + JSON.stringify(message)); messageReceived(1, JSON.stringify(message))|' "$endpoint"
    (cd "$WORK" && "$QMLTESTRUNNER" -maxwarnings 0 -input frontend/tests \
        -import frontend/ui -import frontend/tests/imports > harvest.log 2>&1) || true
    mv "$endpoint.orig" "$endpoint"
    python3 -I - "$WORK/harvest.log" "$WORK/MonkeyLib.js" <<'EOF'
import collections, json, random, sys
by, seen = collections.defaultdict(list), set()
for line in open(sys.argv[1], errors="replace"):
    i = line.find("qml: HARVEST ")
    if i < 0:
        continue
    raw = line[i + len("qml: HARVEST "):].strip()
    if raw in seen:
        continue
    seen.add(raw)
    try:
        message = json.loads(raw)
    except ValueError:
        continue
    if not isinstance(message, dict) or not message.get("type"):
        continue
    # A board always carries these (protocol.rs BoardState); a test's
    # trimmed board is not one the backend can send.
    if message["type"] == "BoardState" and not all(
            k in message for k in ("fen", "turn", "white_time_ms", "black_time_ms", "legal_moves")):
        continue
    by[message["type"]].append(message)
# One message of each shape first (the fields it fills, and the event that
# paired a game), so rare variants such as a Swiss deadline or a finish are
# not sampled away; then random others, up to 40 a type or one per shape.
def shape(message):
    filled = sorted(k for k, v in message.items() if v not in (None, "", [], {}))
    return (tuple(filled), str(message.get("paired_event")))
random.seed(1)
lib = {}
for kind, messages in sorted(by.items()):
    shapes = collections.defaultdict(list)
    for message in messages:
        shapes[shape(message)].append(message)
    picked = [random.choice(group) for _, group in sorted(shapes.items())]
    rest = [m for m in messages if not any(m is p for p in picked)]
    room = max(0, 40 - len(picked))
    lib[kind] = picked + random.sample(rest, min(room, len(rest)))
if not lib:
    sys.exit("monkey.sh: the harvest found no messages; see harvest.log")
with open(sys.argv[2], "w") as out:
    out.write(".pragma library\nvar byType = " + json.dumps(lib) + "\n")
print(len(lib), "message types,", sum(len(v) for v in lib.values()), "messages")
EOF
fi

run_seed() {
    seed=$1
    dir="$WORK/seed-$seed"
    rm -rf "$dir"
    mkdir -p "$dir/frontend"
    cp -R "$WORK/frontend/ui" "$WORK/frontend/assets" "$WORK/frontend/stress" "$dir/frontend/"
    mkdir -p "$dir/frontend/tests"
    cp -R "$WORK/frontend/tests/imports" "$dir/frontend/tests/"
    cp "$WORK/MonkeyLib.js" "$dir/frontend/stress/"
    printf '.pragma library\nvar seed = %s\nvar steps = %s\n' "$seed" "$STEPS" > "$dir/frontend/stress/MonkeySeed.js"
    (cd "$dir" && "$QMLTESTRUNNER" -maxwarnings 0 -input frontend/stress/tst_monkey.qml \
        -import frontend/ui -import frontend/tests/imports > "$WORK/monkey-$seed.log" 2>&1) || true
}

pending=""
running=0
for seed in "$@"; do
    run_seed "$seed" &
    pending="$pending $!"
    running=$((running + 1))
    if [ "$running" -ge "$JOBS" ]; then
        wait $pending
        pending=""
        running=0
    fi
done
[ -z "$pending" ] || wait $pending

status=0
for seed in "$@"; do
    log="$WORK/monkey-$seed.log"
    steps=$(grep -c 'qml: MONKEY [0-9]' "$log" || true)
    totals=$(grep '^Totals:' "$log" || echo "Totals: none (the run did not finish)")
    # The app logs a backend ErrorMsg as a warning; the run injects those.
    warnings=$(grep -E '^(QWARN|QCRITICAL|QFATAL)|TypeError|ReferenceError' "$log" |
        grep -v 'qml: Backend error: ' || true)
    echo "seed $seed: $steps steps; $totals"
    if [ -n "$warnings" ]; then
        echo "$warnings" | sort | uniq -c | sort -rn | head -10
        status=1
    fi
    case "$totals" in *" 0 failed"*) ;; *) status=1 ;; esac
done
echo "Logs: $WORK/monkey-<seed>.log"
exit $status

.pragma library

// Time for clocks on screen, in milliseconds like Date.now(), that never runs
// back. QML has no monotonic clock, and Date.now() goes back when the tablet
// corrects its time: a clock aged from receipt times would stand still until
// the wall clock caught up. Each reading is at least the last one and at
// least any time a timer proves has gone by (see ClockTickTimer); past that
// it moves with the wall clock. Receipts and readings must all come from
// here, as one shared frame, so nothing recorded earlier needs moving.

var wallClock = function() { return Date.now() }
var offset = 0
var latest = 0

function now(atLeast) {
    var time = wallClock() + offset
    var floor = Math.max(latest, atLeast || 0)
    if (time < floor) {
        offset += floor - time
        time = floor
    }
    latest = time
    return time
}

// For tests: start over, optionally reading a stand-in wall clock.
function reset(clock) {
    wallClock = clock || function() { return Date.now() }
    offset = 0
    latest = 0
}

import QtQuick 2.5
import "SteadyClock.js" as SteadyClock

// Ticks a running clock display. Qt counts the interval on a monotonic clock,
// so each tick proves at least that long has gone by since the count began:
// it hands that to SteadyClock, which then catches up on a wall clock set
// back meanwhile. `ticked` follows, for the screen to read the time anew.
Timer {
    id: ticker
    property double armedAt: 0
    signal ticked()
    repeat: true
    // Starting the timer and changing its interval both restart the count.
    onRunningChanged: if (ticker.running) ticker.armedAt = SteadyClock.now()
    onIntervalChanged: ticker.armedAt = SteadyClock.now()
    onTriggered: {
        var now = SteadyClock.now(ticker.armedAt + ticker.interval)
        // Qt would keep the first count's phase, so after a late handler the
        // next tick could come before a full interval from armedAt.
        ticker.restart()
        ticker.armedAt = now
        ticker.ticked()
    }

    function rearm() {
        ticker.restart()
        ticker.armedAt = SteadyClock.now()
    }
}

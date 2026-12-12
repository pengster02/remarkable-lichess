import QtQuick 2.5

// Ticks a running clock display. Qt counts the interval on a monotonic
// clock, but clocks on screen age from wall-clock receipt times, which stand
// still after the wall clock is set back (the tablet syncing its time) until
// it catches up. A tick that finds less wall time gone by than its interval
// reports the difference, so the screen can move its receipt times back.
Timer {
    id: ticker
    property double armedAt: 0
    signal ticked(double setBackMs)
    repeat: true
    // Starting the timer and changing its interval both restart the count.
    onRunningChanged: ticker.armedAt = Date.now()
    onIntervalChanged: ticker.armedAt = Date.now()
    onTriggered: {
        var now = Date.now()
        var setBack = ticker.armedAt + ticker.interval - now
        ticker.armedAt = now
        // The margin covers a timer that fires a little early.
        ticker.ticked(setBack > 1000 ? setBack : 0)
    }

    function rearm() {
        ticker.restart()
        ticker.armedAt = Date.now()
    }
}

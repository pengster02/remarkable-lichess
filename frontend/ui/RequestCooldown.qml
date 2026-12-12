import QtQuick 2.5

Timer {
    id: cooldown
    property double retryAt: 0
    property double sampledAt: 0
    signal expired()
    // Deadlines are wall-clock times, all read from here so that a test can
    // stand in a clock that is set back.
    property var wallClock: function() { return Date.now() }
    running: cooldown.retryAt > 0
    repeat: true
    // Qt's interval is a signed int. Clamping the deadline would unlock
    // early, while ticking every second would wake the app unnecessarily.
    interval: Math.max(0, Math.min(2147483647, cooldown.retryAt - cooldown.sampledAt))
    // The count restarts with every new deadline and every tick, so that
    // sampledAt is when it began even when the interval comes out the same:
    // Qt would otherwise keep counting from an earlier start.
    onRetryAtChanged: {
        cooldown.sampledAt = cooldown.wallClock()
        if (cooldown.retryAt > 0) cooldown.restart()
    }
    onTriggered: {
        var now = cooldown.wallClock()
        // The timer counts its interval on a monotonic clock, so a wall clock
        // set back since it was armed shows less time gone by. Without moving
        // the deadline, the wait would last longer by however far it went
        // back. Timers fire late, never early; the margin is for rounding.
        var setBack = cooldown.sampledAt + cooldown.interval - now
        cooldown.sampledAt = now
        if (cooldown.retryAt > 0) cooldown.restart()
        if (setBack > 1000 && cooldown.retryAt > 0) cooldown.retryAt = Math.max(1, cooldown.retryAt - setBack)
        if (cooldown.retryAt > 0 && cooldown.sampledAt >= cooldown.retryAt) {
            cooldown.retryAt = 0
            cooldown.expired()
        }
    }

    function extend(delay) {
        if (!(delay > 0)) return false
        var now = cooldown.wallClock()
        // A wall clock now behind the start of the count was set back since;
        // the deadline moves back at least that far before the two compare.
        if (cooldown.retryAt > 0 && now < cooldown.sampledAt)
            cooldown.retryAt = Math.max(1, cooldown.retryAt - (cooldown.sampledAt - now))
        var deadline = Math.min(Number.MAX_SAFE_INTEGER, now + delay)
        if (deadline <= cooldown.retryAt) return false
        cooldown.retryAt = deadline
        return true
    }
}

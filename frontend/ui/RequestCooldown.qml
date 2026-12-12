import QtQuick 2.5

// A wait Lichess asked for, with a wall-clock deadline (retryAt). The count
// itself runs on a Qt timer, which measures real time: the deadline follows
// the wall clock only when that clock is set back. `running` changes only when
// a wait starts or ends, never as the count restarts, since screens clear
// prompts and errors when it changes.
QtObject {
    id: cooldown
    property double retryAt: 0
    // When the count began, by the wall clock.
    property double sampledAt: 0
    // The latest deadline extend() turned down since retryAt was last set. It
    // may have lost only to a deadline that a set-back left too late, so a
    // set-back found later moves the deadline back no further than this.
    property double floorAt: 0
    readonly property bool running: cooldown.retryAt > 0
    // Deadlines are wall-clock times, all read from here so that a test can
    // stand in a clock that is set back.
    property var wallClock: function() { return Date.now() }
    property alias interval: counter.interval
    signal expired()
    // Each time the count runs out. Tests fire it by hand.
    signal triggered()

    property Timer counter: Timer {
        id: counter
        running: cooldown.retryAt > 0
        repeat: true
        // Qt's interval is a signed int. Clamping the deadline would unlock
        // early, while ticking every second would wake the app unnecessarily.
        interval: Math.max(0, Math.min(2147483647, cooldown.retryAt - cooldown.sampledAt))
        onTriggered: cooldown.triggered()
    }

    // The count restarts with every new deadline, so that sampledAt is when
    // it began even when the interval comes out the same: Qt would otherwise
    // keep counting from an earlier start.
    onRetryAtChanged: {
        cooldown.sampledAt = cooldown.wallClock()
        cooldown.floorAt = 0
        if (cooldown.retryAt > 0) counter.restart()
    }

    onTriggered: {
        if (!(cooldown.retryAt > 0)) return
        var now = cooldown.wallClock()
        // At least the interval has gone by since the count began, so a wall
        // clock showing less was set back by the difference, and the deadline
        // with it. Timers fire late rather than early; the margin covers the
        // rest.
        var deadline = cooldown.retryAt
        var setBack = cooldown.sampledAt + counter.interval - now
        if (setBack > 1000) deadline = Math.max(cooldown.floorAt, deadline - setBack, 1)
        if (now >= deadline) {
            cooldown.retryAt = 0
            cooldown.expired()
        } else if (deadline !== cooldown.retryAt) {
            cooldown.retryAt = deadline
        } else {
            cooldown.sampledAt = now
            counter.restart()
        }
    }

    function extend(delay) {
        if (!(delay > 0)) return false
        var now = cooldown.wallClock()
        var deadline = Math.min(Number.MAX_SAFE_INTEGER, now + delay)
        // A wall clock behind the count's start was set back since, by at
        // least the difference, so the current deadline is at most this. The
        // bound is only compared: the next tick corrects in full.
        var current = cooldown.retryAt
        if (current > 0 && now < cooldown.sampledAt) current -= cooldown.sampledAt - now
        if (deadline <= current) {
            cooldown.floorAt = Math.max(cooldown.floorAt, deadline)
            return false
        }
        cooldown.retryAt = deadline
        return true
    }
}

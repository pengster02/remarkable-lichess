import QtQuick 2.5

// A wait Lichess asked for, with a wall-clock deadline (retryAt). Its counts
// run on Qt timers, which measure time awake, like the backend's own waits: a
// deadline follows the wall clock only when that clock is set back. A clock
// set forward reads the same as time asleep, so the wait may then end early,
// never late. `running` changes only when a wait starts or ends, never as a
// count restarts, since screens clear prompts and errors when it changes.
QtObject {
    id: cooldown
    property double retryAt: 0
    // When the count began, by the wall clock.
    property double sampledAt: 0
    readonly property bool running: cooldown.retryAt > 0
    // Deadlines are wall-clock times, all read from here so that a test can
    // stand in a clock that is set back.
    property var wallClock: function() { return Date.now() }
    property alias interval: counter.interval
    signal expired()
    // Each time the count runs out. Tests fire it by hand.
    signal triggered()

    // A wait extend() turned down. It lost to the current deadline as read on
    // the wall clock, but a set-back the count has not found yet leaves that
    // deadline reading late, so the turned-down wait may end later. It is
    // timed on a count of its own from when it came, which no clock change
    // moves, and holds the wait (standbyHolds) if the current one ends first.
    property double standbyAt: 0
    property double standbySampledAt: 0
    property double standbyLeft: 0
    property bool standbyHolds: false
    // Set while the counts themselves move retryAt, which keeps the standby.
    property bool adjusting: false

    property Timer counter: Timer {
        id: counter
        running: cooldown.retryAt > 0 && !cooldown.standbyHolds
        repeat: true
        // Qt's interval is a signed int. Clamping the deadline would unlock
        // early, while ticking every second would wake the app unnecessarily.
        // A deadline already past still needs a tick: Qt never fires at 0.
        interval: Math.max(1, Math.min(2147483647, cooldown.retryAt - cooldown.sampledAt))
        onTriggered: cooldown.triggered()
    }

    property Timer standbyCounter: Timer {
        id: standbyCounter
        running: cooldown.standbyLeft > 0
        repeat: true
        interval: Math.max(1, Math.min(2147483647, cooldown.standbyLeft))
        onTriggered: {
            cooldown.standbyLeft = Math.max(0, cooldown.standbyLeft - standbyCounter.interval)
            if (cooldown.standbyLeft > 0 || !cooldown.standbyHolds) return
            cooldown.retryAt = 0
            cooldown.expired()
        }
    }

    // The count restarts with every new deadline, so that sampledAt is when
    // it began even when the interval comes out the same: Qt would otherwise
    // keep counting from an earlier start.
    onRetryAtChanged: {
        cooldown.sampledAt = cooldown.wallClock()
        // A deadline set from outside, or a later wait, ends any standby.
        if (!cooldown.adjusting) cooldown.dropStandby()
        if (cooldown.retryAt > 0 && !cooldown.standbyHolds) counter.restart()
    }

    onTriggered: {
        if (!(cooldown.retryAt > 0) || cooldown.standbyHolds) return
        var now = cooldown.wallClock()
        // At least the interval has gone by since the count began, so a wall
        // clock showing less was set back by the difference, and the deadline
        // with it. Timers fire late rather than early; the margin covers the
        // rest.
        var deadline = cooldown.retryAt
        var setBack = cooldown.sampledAt + counter.interval - now
        if (setBack > 1000) {
            deadline = Math.max(deadline - setBack, 1)
            // The standby's deadline reads on the same clock. Only what it
            // shows moves: its count goes on.
            if (cooldown.standbyLeft > 0) {
                cooldown.standbyAt = Math.max(cooldown.standbyAt - setBack, 1)
                cooldown.standbySampledAt = now
            }
        }
        if (now < deadline) {
            if (deadline !== cooldown.retryAt) {
                cooldown.adjust(deadline)
            } else {
                cooldown.sampledAt = now
                counter.restart()
            }
        } else if (cooldown.standbyLeft > 0) {
            cooldown.standbyHolds = true
            cooldown.adjust(Math.max(cooldown.standbyAt, now + 1))
        } else {
            cooldown.retryAt = 0
            cooldown.expired()
        }
    }

    function extend(delay) {
        if (!(delay > 0)) return false
        var now = cooldown.wallClock()
        var deadline = Math.min(Number.MAX_SAFE_INTEGER, now + delay)
        var current = cooldown.standbyHolds
            ? cooldown.latest(cooldown.standbyAt, cooldown.standbySampledAt, now)
            : cooldown.latest(cooldown.retryAt, cooldown.sampledAt, now)
        if (deadline > current) {
            cooldown.begin(deadline)
            return true
        }
        if (!cooldown.standbyHolds && (!(cooldown.standbyLeft > 0) ||
                deadline > cooldown.latest(cooldown.standbyAt, cooldown.standbySampledAt, now))) {
            cooldown.standbyAt = deadline
            cooldown.standbySampledAt = now
            cooldown.standbyLeft = deadline - now
            standbyCounter.restart()
        }
        return false
    }

    // The latest a deadline read at `sampledAt` can fall now: a wall clock
    // behind that time was set back since by at least the difference.
    function latest(deadline, sampledAt, now) {
        return deadline > 0 && now < sampledAt ? deadline - (sampledAt - now) : deadline
    }

    // A new wait that ends after the current one, and after any standby.
    function begin(deadline) {
        if (deadline !== cooldown.retryAt) {
            cooldown.retryAt = deadline
            return
        }
        // The same deadline sends no change, but its count starts now.
        cooldown.dropStandby()
        cooldown.sampledAt = cooldown.wallClock()
        counter.restart()
    }

    function adjust(deadline) {
        cooldown.adjusting = true
        cooldown.retryAt = deadline
        cooldown.adjusting = false
    }

    function dropStandby() {
        cooldown.standbyHolds = false
        cooldown.standbyLeft = 0
        cooldown.standbyAt = 0
        cooldown.standbySampledAt = 0
    }
}

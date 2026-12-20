import QtQuick 2.5

// A wait Lichess asked for. Each wait reported is a count of its own (a Qt
// timer), which runs its duration from when it came. Time asleep counts
// toward it, as it does for the backend's waits (see the watch below); a
// clock set back does not stretch it, unless it comes in the same look of
// the watch as a sleep (see setBack). The wait lasts until the last count
// runs out. retryAt is when that is, read on the wall clock; it is
// written from outside too, which starts over with one count to that time.
// `running` changes only when a wait starts or ends, never as a count
// restarts, since screens clear prompts and errors when it changes. A handler
// of `running`, or of a binding to it, must not change the wait at once (QML
// drops a write to a binding's source from its own change); writing retryAt
// the value it shows changes nothing, as QML sends no change for it.
QtObject {
    id: cooldown
    property double retryAt: 0
    readonly property bool running: cooldown.retryAt > 0
    // Deadlines are wall-clock times, all read from here so that a test can
    // stand in a clock that is set back.
    property var wallClock: function() { return Date.now() }
    signal expired()
    // Ticks the latest count by hand: tests move sampledAt back an interval
    // first, as when a count capped at Qt's limit runs out. Real ticks do not
    // send it.
    signal triggered()

    // The count that ends last as the wall clock shows. retryAt is its
    // deadline, sampledAt when that was last read, interval its own.
    property Timer primary: null
    property double sampledAt: 0
    readonly property int interval: cooldown.primary ? cooldown.primary.interval : 0
    // Each count lasts no longer than its own wait, and the same wait
    // reported again replaces its count, so few are ever kept.
    property var counts: []
    // retryAt as the counts last showed it; any other value came from outside.
    property double shownAt: 0
    // Counts one show() from the next, so that a handler of a change it makes
    // that shows the counts again leaves the rest of the earlier one undone.
    property int showing: 0

    // The backend's waits run on the boot clock, which counts suspend, but
    // Qt's timers stand still in it: a count alone would hold its wait for
    // the rest of its time awake after waking, long after the backend's had
    // ended. While a wait runs, a watch compares the wall clock with the
    // time its own ticks took; the clock running ahead reads as sleep, and
    // each count then ends at its deadline on the wall clock. A clock set
    // forward reads the same and ends a wait early by as much: the backend
    // still holds its own and answers a request sent meanwhile with the time
    // it has left. The clock running behind reads as a set-back, which moves
    // the deadlines back with it (setBack below).
    property double watchedAt: 0
    property Timer wakeWatch: Timer {
        repeat: true
        running: cooldown.running
        onRunningChanged: if (running) cooldown.rewatch(cooldown.wallClock())
        onTriggered: cooldown.watch()
    }

    property Component countComponent: Component {
        Timer {
            id: count
            // Time awake left as of `anchor`, the wall time it was last read.
            // A count already due still ticks once: Qt never fires at 0.
            property double left: 0
            property double anchor: 0
            // Whether the watch has looked since `anchor` was read on the
            // clock it reads now: if so, that is the clock the watch last read.
            property bool seen: false
            property bool live: true
            running: count.live
            repeat: true
            // Qt's interval is a signed int. Clamping the wait would unlock
            // early, while ticking every second would wake the app unnecessarily.
            interval: Math.max(1, Math.min(2147483647, count.left))
            onTriggered: cooldown.tick(count)
        }
    }

    onRetryAtChanged: {
        if (cooldown.retryAt === cooldown.shownAt) return
        cooldown.dropAll()
        if (cooldown.retryAt > 0) {
            var now = cooldown.wallClock()
            cooldown.add(cooldown.retryAt - now, now)
        }
        cooldown.show()
    }

    // Moving sampledAt moves when the latest count began, its deadline kept.
    onSampledAtChanged: {
        var count = cooldown.primary
        if (!count || cooldown.sampledAt === count.anchor) return
        count.left += count.anchor - cooldown.sampledAt
        count.anchor = cooldown.sampledAt
    }

    onTriggered: if (cooldown.primary) cooldown.tick(cooldown.primary)

    function extend(delay) {
        if (!(delay > 0)) return false
        var now = cooldown.wallClock()
        var deadline = Math.min(Number.MAX_SAFE_INTEGER, now + delay)
        // A count no later than the new wait can be is no longer needed. The
        // others stay: a set-back not found yet leaves their deadlines reading
        // late, so the new wait may end before them, or after.
        var kept = cooldown.counts.filter(function(count) { return cooldown.latestEnd(count, now) > deadline })
        cooldown.counts.filter(function(count) { return kept.indexOf(count) === -1 }).forEach(cooldown.drop)
        cooldown.add(deadline - now, now)
        cooldown.show()
        return kept.length === 0
    }

    // The latest a count can end, on the wall clock as it reads now: a clock
    // behind the time the count was read went back since by at least the
    // difference. Only a clock set forward, which reads like sleep, can make
    // the count end later.
    function latestEnd(count, now) {
        return count.anchor + count.left - Math.max(0, count.anchor - now)
    }

    // The most time the wait can have left: each count had `left` when it
    // was read, and only time gone by since shortens it. A wait shown
    // elsewhere for this long from now ends no earlier than this one, whatever
    // the clock did meanwhile; a deadline on the wall clock can read early
    // after a clock set forward and late after a set-back.
    function longestLeft() {
        return cooldown.counts.reduce(function(longest, count) {
            return Math.max(longest, count.left)
        }, 0)
    }

    // The time the wait still has as far as the wall clock can tell: each
    // count's `left` less the time since it was read. A clock behind the
    // time a count was read went back by an amount nothing here knows until
    // the watch looks (see setBack), so then none is known: 0. Sleep reads
    // as time gone by, as it is for the wait; a clock set forward reads the
    // same, so this can fall short of the wait. It exceeds it only as a
    // deadline can read late (see setBack).
    // `at`: the caller's own reading of the clock, so what it saves beside
    // the time left is the same instant (by default the clock now).
    function knownLeft(at) {
        var now = at === undefined ? cooldown.wallClock() : at
        var known = 0
        for (var i = 0; i < cooldown.counts.length; ++i) {
            var count = cooldown.counts[i]
            if (now < count.anchor) return 0
            known = Math.max(known, count.left - (now - count.anchor))
        }
        return known
    }

    // Each look starts the watch over, so it always ends one interval after
    // the time read: a look made late by a busy screen does not leave the
    // next one early. A watch tick a little late is still time gone by,
    // which the deadlines already count, so a small margin is enough.
    function watch() {
        var now = cooldown.wallClock()
        var ahead = now - cooldown.watchedAt - cooldown.wakeWatch.interval
        if (ahead > 1000) cooldown.slept(now)
        else if (ahead < -1000) cooldown.setBack(ahead)
        cooldown.rewatch(now)
        // Starting over sends `running` false and true again, which reads
        // the clock once more through onRunningChanged: no harm.
        if (cooldown.wakeWatch.running) cooldown.wakeWatch.restart()
    }

    // The watch looks again after a thirtieth of the time the wait has left,
    // every 2 s at most and 15 s at least: soon after waking for the wait it
    // guards, without waking the app needlessly through a long one
    // (Lichess's Retry-After can name an hour).
    function rewatch(now) {
        var left = cooldown.counts.reduce(function(most, count) {
            return Math.max(most, count.left - Math.max(0, now - count.anchor))
        }, 0)
        cooldown.watchedAt = now
        cooldown.counts.forEach(function(count) { count.seen = true })
        cooldown.wakeWatch.interval = Math.max(2000, Math.min(15000, Math.round(left / 30)))
    }

    // The clock went back by `by` since the watch last looked. A count it
    // saw then was read on the clock before the set-back: it moves back with
    // the clock, so that its deadline reads true again and a sleep later
    // ends the wait on time, not late. A count read since, at a time the
    // clock still shows as after that look, may have been read on either
    // side of the set-back: it moves back too, so that it can only end
    // early (the cheap way, as the backend still holds its own wait), and
    // by no more than the time between looks, as a set-back larger than
    // that leaves it reading on one side of the look or the other. One read
    // at a time before the look was read after the set-back, and stays.
    // A set-back and a sleep in the same look show only as their
    // difference (an NTP step on waking, say): the wait then ends late by
    // the smaller of the two, which nothing here can tell apart.
    function setBack(by) {
        cooldown.counts.forEach(function(count) {
            if (count.seen || count.anchor >= cooldown.watchedAt) count.anchor += by
        })
        cooldown.show()
    }

    // Time asleep has gone by: each count ends at its deadline on the wall
    // clock. A count read on a clock ahead of this one keeps its own time
    // awake, as a clock set back since leaves nothing to go by.
    function slept(now) {
        var had = cooldown.counts.length > 0
        cooldown.counts.slice().forEach(function(count) {
            if (now <= count.anchor) return
            var left = count.anchor + count.left - now
            if (left > 0) {
                count.left = left
                count.anchor = now
                count.seen = false
                count.restart()
            } else {
                cooldown.drop(count)
            }
        })
        var ended = had && cooldown.counts.length === 0
        cooldown.show()
        if (ended) cooldown.expired()
    }

    function tick(count) {
        if (cooldown.counts.indexOf(count) === -1) return
        var now = cooldown.wallClock()
        // The interval just counted is time awake gone by. Where the wall
        // clock agrees, the deadline stays as it was read; where it does not,
        // it is read again on the clock as it is now. Timers fire late rather
        // than early; the margin covers the rest.
        var counted = count.interval
        var expected = count.anchor + counted
        count.left -= counted
        if (Math.abs(now - expected) <= 1000) {
            count.anchor = expected
        } else {
            count.anchor = now
            count.seen = false
        }
        if (count.left > 0) {
            count.restart()
            cooldown.show()
            return
        }
        cooldown.drop(count)
        // Only a wait this count ended: a handler of the change may clear or
        // extend it, which is not the wait running out.
        var ended = cooldown.counts.length === 0
        cooldown.show()
        if (ended) cooldown.expired()
    }

    function add(left, anchor) {
        var count = cooldown.countComponent.createObject(cooldown, {left: left, anchor: anchor})
        cooldown.counts = cooldown.counts.concat([count])
    }

    function drop(count) {
        cooldown.counts = cooldown.counts.filter(function(other) { return other !== count })
        count.live = false
        count.destroy()
    }

    function dropAll() {
        cooldown.counts.slice().forEach(cooldown.drop)
    }

    // Shows the count that ends last. The state is complete before retryAt
    // changes, since handlers of that change may extend or clear the wait.
    function show() {
        var showing = ++cooldown.showing
        var latest = null
        cooldown.counts.forEach(function(count) {
            if (!latest || count.anchor + count.left > latest.anchor + latest.left) latest = count
        })
        cooldown.primary = latest
        if (showing !== cooldown.showing) return
        if (latest) cooldown.sampledAt = latest.anchor
        if (showing !== cooldown.showing) return
        var shown = latest ? Math.max(1, latest.anchor + latest.left) : 0
        cooldown.shownAt = shown
        cooldown.retryAt = shown
    }
}

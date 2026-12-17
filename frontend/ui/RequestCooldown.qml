import QtQuick 2.5

// A wait Lichess asked for. Each wait reported is a count of its own (a Qt
// timer), which runs its duration of time awake from when it came, as the
// backend's waits do, and no clock change moves it. The wait lasts until the
// last count runs out. retryAt is when that is, read on the wall clock; it is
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

    property Component countComponent: Component {
        Timer {
            id: count
            // Time awake left as of `anchor`, the wall time it was last read.
            // A count already due still ticks once: Qt never fires at 0.
            property double left: 0
            property double anchor: 0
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

    // The most time awake the wait can have left: each count had `left` when
    // it was read, and only time awake since shortens it. A wait shown
    // elsewhere for this long from now ends no earlier than this one, whatever
    // the clock did meanwhile, sleep included; a deadline on the wall clock
    // can read early after sleep and late after a set-back.
    function longestLeft() {
        return cooldown.counts.reduce(function(longest, count) {
            return Math.max(longest, count.left)
        }, 0)
    }

    // The time awake the wait still has as far as the wall clock can tell:
    // each count's `left` less the time since it was read. A clock behind the
    // time a count was read went back by an amount nothing here knows, so
    // then none is known: 0. Sleep reads as time gone by, so this can fall
    // short of the wait, never exceed it.
    function knownLeft() {
        var now = cooldown.wallClock()
        var known = 0
        for (var i = 0; i < cooldown.counts.length; ++i) {
            var count = cooldown.counts[i]
            if (now < count.anchor) return 0
            known = Math.max(known, count.left - (now - count.anchor))
        }
        return known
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
        count.anchor = Math.abs(now - expected) <= 1000 ? expected : now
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

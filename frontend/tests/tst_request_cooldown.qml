import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "RequestCooldown"
    when: windowShown

    property double clockOffset: 0
    property int expiredCount: 0
    property var runningChanges: []

    Component {
        id: cooldownComponent
        RequestCooldown {}
    }

    function shiftedCooldown() {
        clockOffset = 0
        expiredCount = 0
        var cooldown = createTemporaryObject(cooldownComponent, this)
        cooldown.wallClock = function() { return Date.now() + clockOffset }
        cooldown.expired.connect(function() { expiredCount += 1 })
        runningChanges = []
        cooldown.runningChanged.connect(function() { runningChanges.push(cooldown.running) })
        return cooldown
    }

    // A wall clock that moves only when a test moves it, for looks and
    // ticks made by hand to the millisecond. The waits it is used with run
    // longer than the test, so no timer of their own fires meanwhile.
    property double stoppedAt: 0
    function stoppedClockCooldown() {
        var cooldown = shiftedCooldown()
        stoppedAt = Date.now()
        cooldown.wallClock = function() { return stoppedAt }
        return cooldown
    }

    // A clock corrected backwards mid-wait (the tablet syncing its time)
    // would otherwise hold moves, game creation and the rest back by however
    // far it went: the wait ends on its own timer.
    function test_aClockSetBackDoesNotStretchTheWait() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(1500))
        wait(200)
        clockOffset = -600000
        tryCompare(cooldown, "running", false, 4000)
        compare(expiredCount, 1)
        compare(cooldown.retryAt, 0)
    }

    // Time asleep counts toward a wait, as it does for the backend's, whose
    // waits run on the boot clock. The tablet's timers stand still in
    // suspend; the wall clock running ahead of them reads as sleep, and the
    // wait ends at its deadline on the wall clock within a tick of the watch.
    // (A clock set forward reads the same; the backend still holds its own
    // wait.)
    function test_timeAsleepCountsTowardTheWait() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(60000))
        wait(200)
        clockOffset = 600000
        tryCompare(cooldown, "running", false, 4000)
        compare(expiredCount, 1)
        compare(cooldown.retryAt, 0)
    }

    // The watch looks every 2 s in a short wait and less often in a long
    // one, up to every 15 s in an hour's.
    function test_theWatchLooksAsOftenAsTheWaitNeeds() {
        var cooldown = shiftedCooldown()
        verify(!cooldown.wakeWatch.running)
        verify(cooldown.extend(5000))
        verify(cooldown.wakeWatch.running)
        compare(cooldown.wakeWatch.interval, 2000)
        cooldown.retryAt = 0
        verify(!cooldown.wakeWatch.running)
        verify(cooldown.extend(180000))
        compare(cooldown.wakeWatch.interval, 6000)
        cooldown.retryAt = 0
        verify(cooldown.extend(3600000))
        compare(cooldown.wakeWatch.interval, 15000)
    }

    // The watch looks more often as the wait runs down, so that a sleep
    // through its end is seen soon after waking.
    function test_theWatchLooksMoreOftenAsTheWaitRunsDown() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(180000))
        compare(cooldown.wakeWatch.interval, 6000)
        cooldown.rewatch(cooldown.wallClock() + 60000)
        compare(cooldown.wakeWatch.interval, 4000)
        cooldown.rewatch(cooldown.wallClock() + 150000)
        compare(cooldown.wakeWatch.interval, 2000)
    }

    // A clock set back mid-wait, then a sleep: the wait still ends when the
    // backend's does, not later by as much as the clock went back.
    function test_aSetBackBeforeASleepDoesNotStretchTheWait() {
        var cooldown = shiftedCooldown()
        var started = Date.now()
        verify(cooldown.extend(12000))
        wait(200)
        clockOffset = -4000
        // The watch sees the set-back and moves the deadline back with it.
        tryVerify(function() { return Math.abs(cooldown.retryAt - (started + 8000)) < 500 }, 4000,
                  String(cooldown.retryAt - started))
        // 6 s asleep: 12 s less the time awake and asleep is left, so the
        // wait ends 6 s after it began.
        clockOffset = -4000 + 6000
        tryCompare(cooldown, "running", false, 8000)
        var took = Date.now() - started
        verify(took > 5000 && took < 7500, String(took))
        compare(expiredCount, 1)
    }

    // The looks below are made by hand on a clock stood in for the time
    // gone by, so that they run at once: nothing here lasts long enough for
    // a count or the watch to tick on its own.

    // A wait reported again between two looks, then the clock set back 10 s
    // within the same look, then a look 1.5 s late (a sleep that short, or a
    // busy screen): the second report still ends when the backend's does.
    function test_aWaitReportedWithinTheLookOfASetBackEndsOnTime() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(600000))
        compare(cooldown.wakeWatch.interval, 15000)
        clockOffset = 1000
        cooldown.extend(605000)
        clockOffset = 1500 - 10000
        clockOffset = 15000 - 10000
        cooldown.watch()
        // 31.5 s after the first report, the next look 1.5 s late.
        clockOffset = 31500 - 10000
        cooldown.watch()
        var left = cooldown.retryAt - cooldown.wallClock()
        // Reported 1 s in for 605 s: 574.5 s left, not 10 s more.
        verify(Math.abs(left - 574500) < 300, String(left))
    }

    // A wait reported after a set-back, before the watch looked, keeps its
    // deadline: the clock it was read on is the one the watch then reads.
    function test_aWaitReportedAfterASetBackIsNotMovedBack() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(600000))
        clockOffset = 1000 - 10000
        cooldown.extend(700000)
        var deadline = cooldown.retryAt
        clockOffset = 15000 - 10000
        cooldown.watch()
        verify(Math.abs(cooldown.retryAt - deadline) < 100, String(cooldown.retryAt - deadline))
    }

    // Moving sampledAt (as the tests of capped counts do) keeps the count on
    // the clock it was read on, so a set-back still moves it back.
    function test_aCountWhoseStartMovedStillFollowsASetBack() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(60000))
        var deadline = cooldown.retryAt
        cooldown.sampledAt -= 10000
        compare(cooldown.retryAt, deadline)
        clockOffset = 2000 - 5000
        cooldown.watch()
        verify(Math.abs(cooldown.retryAt - (deadline - 5000)) < 100, String(cooldown.retryAt - deadline))
    }

    // A count longer than a Qt timer can run, read again at that limit on
    // a clock set back since the watch looked, takes its deadline from that
    // clock: the next look does not move it back a second time.
    function test_aCountReadAgainAfterASetBackIsNotMovedBackTwice() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(30 * 86400000))
        var deadline = cooldown.retryAt
        compare(cooldown.interval, 2147483647)
        cooldown.sampledAt -= cooldown.interval
        clockOffset = -10000
        cooldown.triggered()
        verify(Math.abs(cooldown.retryAt - (deadline - 10000)) < 100, String(cooldown.retryAt - deadline))
        clockOffset = 15000 - 10000
        cooldown.watch()
        verify(Math.abs(cooldown.retryAt - (deadline - 10000)) < 100, String(cooldown.retryAt - deadline))
    }

    // A screen too busy to look when the watch was due does not make the
    // next look come early, which would read as the clock going back.
    function test_aLateLookIsNotReadAsASetBack() {
        var cooldown = shiftedCooldown()
        var started = Date.now()
        verify(cooldown.extend(60000))
        wait(1000)
        var busyUntil = Date.now() + 2800
        while (Date.now() < busyUntil) {}
        wait(2700)
        verify(Math.abs(cooldown.retryAt - (started + 60000)) < 1000, String(cooldown.retryAt - started))
        verify(cooldown.running)
    }

    // A sleep shorter than the wait leaves the rest of it to run.
    function test_aShortSleepLeavesTheRestOfTheWait() {
        var cooldown = shiftedCooldown()
        var started = Date.now()
        verify(cooldown.extend(6500))
        wait(200)
        clockOffset = 3000
        tryCompare(cooldown, "running", false, 6000)
        var took = Date.now() - started
        // 6.5 s less the 3 s asleep, give or take the watch's tick.
        verify(took > 2500 && took < 5500, String(took))
        compare(expiredCount, 1)
    }

    // The same wait reported again later (two refused requests a while
    // apart) runs in full from the second report.
    function test_theSameWaitAgainRunsFromItsNewStart() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(2500))
        wait(1300)
        verify(cooldown.extend(2500))
        wait(1700)
        verify(cooldown.running, "the wait ended at the first report's deadline")
        tryCompare(cooldown, "running", false, 3000)
        compare(expiredCount, 1)
    }

    // A longer wait that arrives after the clock was set back, before the
    // first one ends, is kept rather than compared across the change.
    function test_aLongerWaitAfterTheClockWentBackIsKept() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(1500))
        wait(200)
        clockOffset = -600000
        verify(cooldown.extend(2500))
        wait(1800)
        verify(cooldown.running, "the wait ended at the first one's deadline")
        tryCompare(cooldown, "running", false, 3000)
        compare(expiredCount, 1)
    }

    // Screens clear move prompts, premoves and errors when a wait starts or
    // ends, so a later deadline or the count restarting must not read as one.
    function test_runningChangesOnlyWhenAWaitStartsOrEnds() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(1500))
        wait(300)
        verify(cooldown.extend(2000))
        tryCompare(cooldown, "running", false, 4000)
        compare(runningChanges, [true, false])
        compare(expiredCount, 1)
    }

    // A small set-back, less than the time already counted, can make a
    // second wait look shorter than the first, so it is turned down. Moving
    // the first wait's deadline back must not then end the second early.
    function test_aWaitTurnedDownBeforeASetBackStillHolds() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(4000))
        wait(2000)
        clockOffset = -1500
        verify(!cooldown.extend(3000))
        wait(2500)
        verify(cooldown.running, "the wait ended at the first wait's deadline")
        tryCompare(cooldown, "running", false, 3000)
        compare(expiredCount, 1)
        compare(runningChanges, [true, false])
    }

    // A short wait reported after a large set-back loses to the current one,
    // and must leave the current one ending when it would have.
    function test_aShorterWaitAfterASetBackDoesNotStretchTheWait() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(3000))
        wait(2000)
        clockOffset = -10000
        verify(!cooldown.extend(500))
        wait(2000)
        verify(!cooldown.running, "the wait ran on past its deadline")
        compare(expiredCount, 1)
    }

    // The same wait reported again, a little earlier (the backend sends the
    // time left), is turned down. A set-back afterwards still moves the wait
    // back in full: the turned-down report never holds it at the old clock.
    function test_aRepeatedWaitThenASetBackEndsOnTime() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(3000))
        wait(100)
        verify(!cooldown.extend(2850))
        wait(400)
        clockOffset = -600000
        wait(3500)
        verify(!cooldown.running, "the set-back stretched the wait")
        compare(expiredCount, 1)
        compare(runningChanges, [true, false])
    }

    // A wait turned down after a small set-back, and so held to its own end,
    // ends on time though the clock goes back again before it does.
    function test_aWaitTurnedDownEndsOnTimeAfterAnotherSetBack() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(4000))
        wait(2000)
        clockOffset = -1500
        verify(!cooldown.extend(3000))
        wait(500)
        clockOffset = -601500
        wait(2000)
        verify(cooldown.running, "the wait ended at the first wait's deadline")
        tryCompare(cooldown, "running", false, 2500)
        compare(expiredCount, 1)
        compare(runningChanges, [true, false])
    }

    // A deadline already reached when it is set (a saved wait restored a
    // moment too late, a 1 ms retry time) ends at once rather than never:
    // Qt does not fire a timer at an interval of 0.
    function test_aDeadlineAlreadyReachedEnds() {
        var cooldown = shiftedCooldown()
        var base = Date.now()
        cooldown.wallClock = function() { return base + 5 }
        cooldown.retryAt = base + 5
        cooldown.wallClock = function() { return Date.now() + clockOffset }
        tryCompare(cooldown, "running", false, 1000)
        compare(expiredCount, 1)
        cooldown.retryAt = base - 1000
        tryCompare(cooldown, "running", false, 1000)
        compare(expiredCount, 2)
    }

    // A wait of no time, or with none given, starts nothing and leaves one
    // already running as it was; extend says it was not taken.
    function test_aWaitOfNoTimeStartsNothing() {
        var cooldown = shiftedCooldown()
        verify(!cooldown.extend(0))
        verify(!cooldown.extend(-1000))
        verify(!cooldown.extend(undefined))
        verify(!cooldown.running)
        compare(runningChanges.length, 0)
        verify(cooldown.extend(60000))
        var deadline = cooldown.retryAt
        verify(!cooldown.extend(0))
        compare(cooldown.retryAt, deadline)
        compare(cooldown.counts.length, 1)
    }

    // A wait turned down after a set-back, and so still running once the
    // first ends, is not replaced by a shorter one reported meanwhile.
    function test_aShorterWaitDoesNotReplaceOneTurnedDown() {
        var cooldown = shiftedCooldown()
        var start = Date.now()
        verify(cooldown.extend(6000))
        wait(3500)
        clockOffset = -3000
        verify(!cooldown.extend(5000))
        wait(3000)
        verify(cooldown.running, "the wait ended at the first wait's deadline")
        verify(!cooldown.extend(100), "a shorter wait replaced the one turned down")
        tryCompare(cooldown, "running", false, 3000)
        verify(Date.now() - start >= 8300, "the wait ended early")
        compare(expiredCount, 1)
        compare(runningChanges, [true, false])
    }

    // Each wait turned down is kept: one reported after a set-back can end
    // after an earlier one turned down too (the same wait reported twice).
    function test_everyWaitTurnedDownIsHonoured() {
        var cooldown = shiftedCooldown()
        var start = Date.now()
        verify(cooldown.extend(6000))
        wait(100)
        verify(!cooldown.extend(5850))
        wait(2900)
        clockOffset = -2500
        wait(100)
        verify(!cooldown.extend(5300))
        wait(4500)
        verify(cooldown.running, "the last wait turned down was dropped")
        tryCompare(cooldown, "running", false, 2500)
        verify(Date.now() - start >= 8300, "the wait ended early")
        compare(expiredCount, 1)
    }

    // A screen reacting to a new deadline may extend or clear the wait from
    // its handler: the extension runs in full, and a cleared wait does not
    // report that it ran out.
    function test_aChangeHandlerCanExtendOrClearTheWait() {
        var action = ""
        var actedAt = 0
        function reacting() {
            var cooldown = shiftedCooldown()
            cooldown.retryAtChanged.connect(function() {
                if (action === "" || !(cooldown.retryAt > 0)) return
                actedAt = Date.now()
                if (action === "extend") verify(cooldown.extend(3000))
                else cooldown.retryAt = 0
                action = ""
            })
            // Two waits, the second turned down after a set-back: when the
            // first ends, the deadline moves to the second's.
            verify(cooldown.extend(3000))
            wait(1500)
            clockOffset = -1000
            verify(!cooldown.extend(2000))
            actedAt = 0
            return cooldown
        }

        var extended = reacting()
        action = "extend"
        tryVerify(function() { return actedAt > 0 }, 3000)
        tryCompare(extended, "running", false, 5000)
        verify(Date.now() >= actedAt + 2900, "the extension ended early")
        compare(expiredCount, 1)

        var cleared = reacting()
        action = "clear"
        tryVerify(function() { return actedAt > 0 }, 3000)
        verify(!cleared.running)
        wait(1500)
        compare(expiredCount, 0)
        compare(runningChanges, [true, false])
    }

    // However many waits are reported, one that ends later than the rest is
    // never dropped to make room: here the one turned down after a set-back.
    function test_manyWaitsKeepTheOneThatEndsLast() {
        var cooldown = shiftedCooldown()
        var start = Date.now()
        verify(cooldown.extend(6000))
        verify(!cooldown.extend(5990))
        verify(!cooldown.extend(5980))
        wait(2500)
        clockOffset = -2000
        verify(!cooldown.extend(5000))
        verify(!cooldown.extend(100))
        verify(!cooldown.extend(50))
        wait(4500)
        verify(cooldown.running, "the wait that ends last was dropped")
        tryCompare(cooldown, "running", false, 2500)
        verify(Date.now() - start >= 7400, "the wait ended early")
        compare(expiredCount, 1)
    }

    // A handler of the latest count changing may extend the wait: retryAt
    // then shows the extension, not the count it replaced.
    function test_aHandlerOfTheLatestCountCanExtendTheWait() {
        var cooldown = shiftedCooldown()
        var armed = true
        cooldown.primaryChanged.connect(function() {
            if (!armed || !cooldown.primary) return
            armed = false
            verify(cooldown.extend(5000))
        })
        var start = Date.now()
        verify(cooldown.extend(1000))
        verify(Math.abs(cooldown.retryAt - (start + 5000)) < 100, "retryAt shows " + (cooldown.retryAt - start))
        wait(2000)
        verify(cooldown.running, "the extension ended with the count it replaced")
        tryCompare(cooldown, "running", false, 4500)
        compare(expiredCount, 1)
    }

    // A wait shown elsewhere lasts as long as this one can have left, which
    // no clock change moves: one set back reads like more left on the wall
    // clock, one set forward (or sleep) like less.
    function test_theLongestLeftIsNotMovedByTheClock() {
        var cooldown = shiftedCooldown()
        compare(cooldown.longestLeft(), 0)
        verify(cooldown.extend(5000))
        compare(cooldown.longestLeft(), 5000)
        verify(!cooldown.extend(3000))
        compare(cooldown.longestLeft(), 5000)
        clockOffset = -10000
        compare(cooldown.longestLeft(), 5000)
        clockOffset = 10000
        compare(cooldown.longestLeft(), 5000)
        cooldown.retryAt = 0
        compare(cooldown.longestLeft(), 0)
    }

    // The time left as far as the wall clock can tell: less the time since,
    // none once the clock reads behind when a count was read, and never more
    // than the longest the wait can have left.
    function test_theKnownLeftIsNoMoreThanTheWaitHas() {
        var cooldown = shiftedCooldown()
        compare(cooldown.knownLeft(), 0)
        verify(cooldown.extend(5000))
        verify(cooldown.knownLeft() <= 5000 && cooldown.knownLeft() > 4500, String(cooldown.knownLeft()))
        clockOffset = 2000
        verify(cooldown.knownLeft() <= 3000 && cooldown.knownLeft() > 2500, String(cooldown.knownLeft()))
        clockOffset = 10000
        compare(cooldown.knownLeft(), 0)
        clockOffset = -10000
        compare(cooldown.knownLeft(), 0)
        verify(cooldown.running)
        compare(cooldown.longestLeft(), 5000)
        cooldown.retryAt = 0
        clockOffset = 0
        compare(cooldown.knownLeft(), 0)
    }

    // Read at a time the caller gives, the time left is as of that time:
    // what it saves beside it is the same instant.
    function test_theKnownLeftIsAsOfTheTimeGiven() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(5000))
        var at = cooldown.wallClock()
        compare(cooldown.knownLeft(at) - cooldown.knownLeft(at + 1000), 1000)
        compare(cooldown.knownLeft(at - 60000), 0, "a time before the wait was read")
    }

    // The tests below pin the boundaries, to the millisecond, of the
    // changes a mutation sweep found the tests above let through and that
    // a run beside the original showed to matter.

    // A wait of 1 ms is a wait: it starts and runs out, so whatever waits
    // on its end goes ahead. Home restores a wait with no time left as one
    // (extend(Math.max(1, …))), and queues its read for when it ends.
    function test_aOneMillisecondWaitStartsAndEnds() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(1))
        verify(cooldown.running)
        tryCompare(cooldown, "running", false, 1000)
        compare(expiredCount, 1)
    }

    // A wait 1 ms shorter than the one running is turned down; one 1 ms
    // longer replaces it.
    function test_aWaitOneMillisecondShorterIsTurnedDown() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(60000))
        verify(!cooldown.extend(59999))
        compare(cooldown.retryAt, start + 60000)
        compare(cooldown.counts.length, 2)
        verify(cooldown.extend(60001))
        compare(cooldown.retryAt, start + 60001)
        compare(cooldown.counts.length, 1)
    }

    // A look up to 1 s late is a busy screen, not sleep: the count keeps
    // its own time awake, so the most the wait can have left stays whole.
    // Later than that reads as sleep: the count is read again on the wall
    // clock. A look up to 1 s early is not a set-back; earlier than that
    // moves the deadline back with the clock.
    function test_theWatchAllowsOneSecondEitherWay() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(60000))
        compare(cooldown.wakeWatch.interval, 2000)
        stoppedAt = start + 2000 + 1000
        cooldown.watch()
        compare(cooldown.longestLeft(), 60000)
        compare(cooldown.retryAt, start + 60000)
        compare(cooldown.wakeWatch.interval, 2000)
        stoppedAt += 2000 + 1001
        cooldown.watch()
        compare(cooldown.longestLeft(), 60000 - 6001)
        compare(cooldown.retryAt, start + 60000)
        stoppedAt += 2000 - 1000
        cooldown.watch()
        compare(cooldown.retryAt, start + 60000)
        stoppedAt += 2000 - 1001
        cooldown.watch()
        compare(cooldown.retryAt, start + 60000 - 1001)
        compare(expiredCount, 0)
    }

    // A wait reported in the same millisecond as the watch's look, then a
    // set-back found at the next look: it may have been read on either
    // side of the set-back, so it moves back with the clock (ending early,
    // the cheap way, rather than late).
    function test_aWaitReportedAtTheLookItselfMovesBackWithASetBack() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(60000))
        verify(cooldown.extend(70000))
        stoppedAt = start + 2000 - 5000
        cooldown.watch()
        compare(cooldown.retryAt, start + 70000 - 5000)
    }

    // A sleep found at the very time a count was read takes nothing from
    // it: its timer runs on rather than starting over. (The look is made by
    // hand, on a clock that has not moved since the wait was reported.)
    function test_aSleepAtTheTimeACountWasReadLeavesItsTimerRunning() {
        var cooldown = stoppedClockCooldown()
        var started = Date.now()
        verify(cooldown.extend(1500))
        wait(1000)
        cooldown.slept(stoppedAt)
        verify(cooldown.running)
        tryCompare(cooldown, "running", false, 3000)
        var took = Date.now() - started
        // Started over, it would run until 2.5 s at the earliest.
        verify(took < 2300, String(took))
        compare(expiredCount, 1)
    }

    // A sleep through the wait's very deadline ends it at the look that
    // finds it; one that leaves 1 ms leaves the wait running for that.
    function test_aSleepToTheDeadlineEndsTheWaitAndOneShortOfItDoesNot() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(60000))
        stoppedAt = start + 59999
        cooldown.watch()
        verify(cooldown.running)
        compare(cooldown.retryAt, start + 60000)
        compare(expiredCount, 0)
        tryCompare(cooldown, "running", false, 1000)
        compare(expiredCount, 1)
        verify(cooldown.extend(60000))
        stoppedAt += 60000
        cooldown.watch()
        verify(!cooldown.running)
        compare(expiredCount, 2)
    }

    // A count's last tick ends the wait there and then, not a tick later.
    // A count capped at Qt's limit with 1 ms left after its tick runs on
    // for that.
    function test_aCountEndsAtItsLastTick() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(60000))
        stoppedAt = start + 60000
        cooldown.triggered()
        verify(!cooldown.running)
        compare(expiredCount, 1)
        verify(cooldown.extend(2147483648))
        compare(cooldown.interval, 2147483647)
        stoppedAt += 2147483647
        cooldown.triggered()
        verify(cooldown.running)
        compare(cooldown.longestLeft(), 1)
        tryCompare(cooldown, "running", false, 1000)
        compare(expiredCount, 2)
    }

    // A capped count's tick up to 1 s off the wall clock keeps the deadline
    // it was read with; further off, the deadline is read again on the
    // clock as it is.
    function test_aCappedCountsTickAllowsOneSecond() {
        var cooldown = stoppedClockCooldown()
        var start = stoppedAt
        verify(cooldown.extend(30 * 86400000))
        var deadline = cooldown.retryAt
        cooldown.sampledAt -= cooldown.interval
        stoppedAt = start + 1000
        cooldown.triggered()
        compare(cooldown.retryAt, deadline)
        cooldown.sampledAt -= cooldown.interval
        stoppedAt = start + 1001
        cooldown.triggered()
        compare(cooldown.retryAt, deadline + 1001)
    }

    // The watch looks after a thirtieth of the time left, to the nearest
    // millisecond.
    function test_theWatchIntervalIsAThirtiethOfTheTimeLeft() {
        var cooldown = stoppedClockCooldown()
        verify(cooldown.extend(60015))
        compare(cooldown.wakeWatch.interval, 2001)
    }
}

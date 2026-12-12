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

    // A clock set forward never ends a wait early.
    function test_aClockSetForwardDoesNotCutTheWaitShort() {
        var cooldown = shiftedCooldown()
        verify(cooldown.extend(1500))
        wait(200)
        clockOffset = 600000
        wait(700)
        verify(cooldown.running)
        tryCompare(cooldown, "running", false, 4000)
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
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "RequestCooldown"
    when: windowShown

    property double clockOffset: 0
    property int expiredCount: 0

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
}

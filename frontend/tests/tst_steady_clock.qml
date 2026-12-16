import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SteadyClock.js" as SteadyClock

TestCase {
    id: testCase
    name: "SteadyClock"
    when: windowShown

    property double wallOffset: 0
    property int blockUntilMs: 0

    Component {
        id: tickerComponent
        ClockTickTimer { interval: 400 }
    }

    // Holds the GUI thread, as a heavy repaint would.
    Timer {
        id: blocker
        interval: 300
        onTriggered: {
            var until = Date.now() + testCase.blockUntilMs
            while (Date.now() < until) {}
        }
    }

    function init() {
        wallOffset = 0
        SteadyClock.reset(function() { return Date.now() + wallOffset })
    }

    function cleanup() {
        SteadyClock.reset()
    }

    // Readings are the wall clock's own until it runs back, then move on with
    // it from the last reading; a reset starts over from the wall clock.
    function test_readingsFollowTheWallClockExactly() {
        var wall = 1000000
        SteadyClock.reset(function() { return wall })
        compare(SteadyClock.now(), 1000000)
        wall = 1000250
        compare(SteadyClock.now(), 1000250)
        wall = 900000
        compare(SteadyClock.now(), 1000250)
        wall = 900100
        compare(SteadyClock.now(), 1000350)
        SteadyClock.reset(function() { return wall })
        compare(SteadyClock.now(), 900100)
    }

    function test_readingsNeverRunBack() {
        var first = SteadyClock.now()
        wallOffset = -600000
        var second = SteadyClock.now()
        verify(second >= first)
        verify(second - first < 100)
    }

    function test_aProvenIntervalMovesTheClockOn() {
        var first = SteadyClock.now()
        compare(SteadyClock.now(first + 5000), first + 5000)
        var later = SteadyClock.now()
        verify(later >= first + 5000)
        // It then moves with the wall clock from there.
        verify(Math.abs(later - Date.now() - 5000) < 100)
    }

    // A wall clock set back between two ticks, with nothing reading the
    // clock in between: the second tick proves the full interval went by, so
    // the clock loses none of it.
    function test_aTickRecoversTimeAcrossAClockSetBack() {
        var ticker = createTemporaryObject(tickerComponent, testCase, {interval: 1500})
        var ticks = 0
        var gaps = []
        ticker.ticked.connect(function() {
            ticks += 1
            gaps.push(SteadyClock.now() - Date.now())
            if (ticks === 1) wallOffset = -600000
        })
        ticker.start()
        tryVerify(function() { return ticks >= 2 }, 4000)
        verify(Math.abs(gaps[1]) < 300, JSON.stringify(gaps))
    }

    // A tick handled late must not count its interval from where Qt's own
    // count would put the next one: the clock would run ahead.
    function test_aLateTickDoesNotRunTheClockAhead() {
        var ticker = createTemporaryObject(tickerComponent, testCase)
        var ticks = 0
        ticker.ticked.connect(function() { ticks += 1 })
        blockUntilMs = 800
        ticker.start()
        blocker.start()
        tryVerify(function() { return ticks >= 4 }, 4000)
        verify(SteadyClock.now() - Date.now() < 100, SteadyClock.now() - Date.now())
    }
}

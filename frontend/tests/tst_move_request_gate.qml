import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "MoveRequestGate"
    when: windowShown
    width: 600
    height: 500

    MoveRequestGate {
        id: gate
        gameId: "g1"
    }

    SignalSpy {
        id: submitSpy
        target: gate
        signalName: "submitRequested"
    }

    function init() {
        gate.clear()
        gate.gameId = "g1"
        submitSpy.clear()
    }

    function test_submitBlocksDuplicates() {
        verify(gate.submit("e2", "e4", null, 1, 4294967294))
        compare(submitSpy.count, 1)
        compare(submitSpy.signalArguments[0][0].expected_game_id, "g1")
        compare(submitSpy.signalArguments[0][0].expected_position_id, 4294967294)
        compare(submitSpy.signalArguments[0][0].request_id, 1)
        compare(gate.pending.from, "e2")
        verify(!gate.submit("d2", "d4", null, 2))
        compare(submitSpy.count, 1)
    }

    function test_labelNamesThePendingMoveWithoutReachingLichess() {
        verify(gate.submit("g1", "f3", null, 4, 7, "Nf3"))
        compare(gate.pending.label, "Nf3")
        var message = submitSpy.signalArguments[0][0]
        compare(message.from + message.to, "g1f3")
        verify(!message.hasOwnProperty("label"))
        gate.clear()
        verify(gate.submit("e7", "e8", "q", 5, 8))
        compare(gate.pending.label, "")
    }

    function test_onlyMatchingBoardResolutionReleasesGate() {
        gate.submit("e2", "e4", null, 2)
        verify(!gate.matches("g2", 2))
        verify(!gate.resolve("g1", 1))
        verify(!gate.resolve("g1", undefined))
        verify(gate.pending !== null)
        verify(gate.resolve("g1", 2))
        compare(gate.pending, null)
    }

    function test_noGameOrNothingPendingDoesNothing() {
        // Without a game a move goes nowhere, and holds nothing.
        gate.gameId = ""
        verify(!gate.submit("e2", "e4", null, 6, 1))
        compare(submitSpy.count, 0)
        compare(gate.pending, null)
        // A one-letter id is still a game.
        gate.gameId = "g"
        verify(gate.submit("e2", "e4", null, 7, 1))
        compare(submitSpy.count, 1)
        gate.clear()
        // A board frame with nothing pending releases nothing: the board
        // leaves its premove and preview alone.
        verify(!gate.resolve("g", 7))
        verify(!gate.resolve("g2", null))
        verify(!gate.matches("g", 7))
    }

    function test_gameChangeClearsStaleMove() {
        gate.submit("e2", "e4", null, 3)
        verify(gate.resolve("g2", null))
        compare(gate.pending, null)
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "MoveListRow"
    when: windowShown
    width: 840
    height: 400

    MoveListRow {
        id: moveRow
        width: parent.width
        moveNumber: 12
        whiteMove: ({san: "Nxf7?!", fenIndex: 23, clockLabel: "8:42", judgment: "Inaccuracy"})
        blackMove: ({san: "Kxf7", fenIndex: 24, clockLabel: "8:31", judgment: null})
        currentIndex: 23
    }

    SignalSpy {
        id: moveSelectedSpy
        target: moveRow
        signalName: "moveSelected"
    }

    function init() {
        moveSelectedSpy.clear()
        moveRow.whiteMove = {
            san: "Nxf7?!", fenIndex: 23, clockLabel: "8:42", judgment: "Inaccuracy"
        }
        moveRow.blackMove = {
            san: "Kxf7", fenIndex: 24, clockLabel: "8:31", judgment: null
        }
        moveRow.currentIndex = 23
        wait(0)
    }

    function test_scoreSheetUsesEqualMoveColumns() {
        var number = findChild(moveRow, "moveNumberLabel")
        var white = findChild(moveRow, "whiteMoveCell")
        var black = findChild(moveRow, "blackMoveCell")
        verify(number !== null)
        verify(white !== null)
        verify(black !== null)
        compare(number.text, "12.")
        compare(white.width, black.width)
        verify(number.mapToItem(moveRow, 0, 0).x < white.mapToItem(moveRow, 0, 0).x)
        verify(white.mapToItem(moveRow, 0, 0).x < black.mapToItem(moveRow, 0, 0).x)
    }

    function test_currentMoveAndSelectionNavigation() {
        var white = findChild(moveRow, "whiteMoveCell")
        var black = findChild(moveRow, "blackMoveCell")
        compare(white.isCurrent, true)
        compare(black.isCurrent, false)
        black.selected(24)
        compare(moveSelectedSpy.count, 1)
        compare(moveSelectedSpy.signalArguments[0][0], 24)
    }

    function test_rowsStayOneTouchTargetTallWithClocks() {
        verify(moveRow.hasClock)
        compare(moveRow.height, 96)
        var clock = findChild(findChild(moveRow, "whiteMoveCell"), "moveClockText")
        verify(findChild(moveRow, "whiteMoveCell").hasClock)
        compare(clock.text, "8:42")
        verify(clock.y + clock.height <= moveRow.height)
    }

    function test_judgmentGlyphIsDrawnApartFromTheMove() {
        moveRow.whiteMove = {san: "Nxf7?!", baseSan: "Nxf7", glyph: "?!", fenIndex: 23,
                             clockLabel: "", judgment: "Inaccuracy"}
        wait(0)
        var san = findChild(findChild(moveRow, "whiteMoveCell"), "moveSanText")
        verify(san.text.indexOf("Nxf7<b><font color=") === 0)
        verify(san.text.indexOf(">?!</font></b>") > 0)
        // Older move data without the split keeps its combined text.
        moveRow.blackMove = {san: "Kxf7", fenIndex: 24, clockLabel: "", judgment: null}
        wait(0)
        compare(findChild(findChild(moveRow, "blackMoveCell"), "moveSanText").text, "Kxf7")
    }

    function test_blackFirstRowShowsAPlaceholder() {
        moveRow.whiteMove = null
        wait(0)
        var white = findChild(moveRow, "whiteMoveCell")
        compare(white.hasMove, false)
        compare(findChild(white, "moveSanText").text, "…")
        verify(!findChild(white, "whiteMoveMouseArea").enabled)
    }

    function test_missingBlackMoveLeavesAnEmptyCell() {
        moveRow.blackMove = null
        wait(0)
        var black = findChild(moveRow, "blackMoveCell")
        compare(black.hasMove, false)
        compare(findChild(black, "moveSanText").text, "")
    }

    // lichess fills the empty White slot of a Black-first sheet with "…".
    function test_blackFirstRowMarksTheMissingWhiteMove() {
        moveRow.whiteMove = null
        moveRow.blackMove = {san: "e5", fenIndex: 1, clockLabel: "", judgment: null}
        moveRow.currentIndex = 1
        wait(0)
        var white = findChild(moveRow, "whiteMoveCell")
        compare(white.hasMove, false)
        compare(white.isCurrent, false)
        compare(findChild(white, "moveSanText").text, "…")
        compare(findChild(white, "whiteMoveMouseArea").enabled, false)
        compare(findChild(findChild(moveRow, "blackMoveCell"), "moveSanText").text, "e5")
    }
}

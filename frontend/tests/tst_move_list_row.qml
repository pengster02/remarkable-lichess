import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "MoveListRow"
    when: windowShown
    // Shown, so a cell's clock reads as visible and presses arrive.
    visible: true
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

    Component {
        id: freshRowComponent
        MoveListRow { width: 840 }
    }

    Component {
        id: cellComponent
        MoveListCell { width: 400; height: 96 }
    }

    Theme { id: theme }

    function cell(properties) {
        var made = createTemporaryObject(cellComponent, testCase, properties)
        verify(made)
        return made
    }

    // A row nobody configured: move 1, the start position current, moves
    // selectable and nothing muted.
    function test_aNewRowStartsPlain() {
        var row = createTemporaryObject(freshRowComponent, testCase)
        compare(findChild(row, "moveNumberLabel").text, "1.")
        row.whiteMove = {san: "e4", fenIndex: 1, clockLabel: ""}
        row.blackMove = {san: "e5", fenIndex: 2, clockLabel: ""}
        var white = findChild(row, "whiteMoveCell")
        var black = findChild(row, "blackMoveCell")
        verify(!white.isCurrent && !black.isCurrent)
        verify(findChild(white, "whiteMoveMouseArea").enabled)
        verify(!black.ahead)
        compare(findChild(black, "moveSanText").color, theme.text)
        verify(!row.hasClock)
    }

    function test_aRowHasAClockIfEitherMoveHasOne() {
        var row = createTemporaryObject(freshRowComponent, testCase)
        row.whiteMove = {san: "e4", fenIndex: 1, clockLabel: "4:59"}
        row.blackMove = {san: "e5", fenIndex: 2, clockLabel: ""}
        verify(row.hasClock)
        row.whiteMove = {san: "e4", fenIndex: 1, clockLabel: ""}
        verify(!row.hasClock)
        row.blackMove = null
        verify(!row.hasClock)
        row.whiteMove = null
        row.blackMove = {san: "e5", fenIndex: 2, clockLabel: "4:58"}
        verify(row.hasClock)
        // Neither move: no placeholder either.
        row.blackMove = null
        compare(findChild(findChild(row, "whiteMoveCell"), "moveSanText").text, "")
    }

    function test_rowColumnsAndRule_data() {
        return [
            {tag: "narrow", width: 400, spacing: 0, margin: theme.spacingXs / 2},
            {tag: "six targets", width: theme.touchTarget * 6, spacing: theme.spacingXs, margin: theme.spacingXs},
            {tag: "wider", width: theme.touchTarget * 6.5, spacing: theme.spacingXs, margin: theme.spacingXs},
        ]
    }

    function test_rowColumnsAndRule(data) {
        var row = createTemporaryObject(freshRowComponent, testCase, {width: data.width})
        row.whiteMove = {san: "e4", fenIndex: 1, clockLabel: ""}
        row.blackMove = {san: "e5", fenIndex: 2, clockLabel: ""}
        compare(row.columnSpacing, data.spacing)
        var number = findChild(row, "moveNumberLabel")
        var white = findChild(row, "whiteMoveCell")
        var black = findChild(row, "blackMoveCell")
        verify(number.font.bold)
        compare(number.rightPadding, theme.spacingXs / 2)
        compare(white.mapToItem(row, 0, 0).x, row.numberColumnWidth + data.spacing)
        fuzzyCompare(black.mapToItem(row, 0, 0).x + black.width, row.width - data.margin, 0.5)
        var rule = findChild(row, "moveRowRule")
        compare(rule.height, 1)
        compare(rule.y, row.height - 1)
        compare(rule.color, theme.divider)
    }

    function test_cellOutlineFollowsTheCurrentMove() {
        var current = cell({moveData: {san: "e4", fenIndex: 0, clockLabel: ""}})
        verify(current.isCurrent)
        compare(current.border.width, theme.currentMoveBorder)
        compare(current.border.color, theme.text)
        verify(findChild(current, "moveSanText").font.bold)
        // Below the first, so it does not take the press meant for it.
        var other = cell({y: 200, moveData: {san: "e5", fenIndex: 2, clockLabel: ""}})
        compare(other.border.width, 0)
        verify(!findChild(other, "moveSanText").font.bold)
        // Pressed: the fill inverts and the outline goes.
        mousePress(current, current.width / 2, current.height / 2)
        compare(current.border.width, 0)
        compare(current.color, theme.text)
        mouseRelease(current, current.width / 2, current.height / 2)
        compare(current.border.width, theme.currentMoveBorder)
    }

    function test_onlyMovesAfterTheCurrentOneAreMuted() {
        // Unless asked, a cell mutes nothing.
        var plain = cell({currentIndex: 4, moveData: {san: "Nf3", fenIndex: 5, clockLabel: ""}})
        verify(!plain.ahead)
        var made = []
        for (var index of [3, 4, 5])
            made.push(cell({muteAhead: true, currentIndex: 4,
                            moveData: {san: "Nf3", fenIndex: index, clockLabel: ""}}))
        verify(!made[0].ahead && !made[1].ahead && made[2].ahead)
        compare(findChild(made[2], "moveSanText").color, theme.textMuted)
        compare(findChild(made[1], "moveSanText").color, theme.text)
    }

    function test_eachJudgmentHasItsInk() {
        var plain = cell({moveData: {san: "e4", fenIndex: 1, clockLabel: ""}})
        compare(plain.judgmentColor("Blunder"), theme.judgmentBlunder)
        compare(plain.judgmentColor("Mistake"), theme.judgmentMistake)
        compare(plain.judgmentColor("Inaccuracy"), theme.judgmentInaccuracy)
        compare(plain.judgmentColor(null), theme.text)
        compare(plain.judgmentColor("Good"), theme.text)
        compare(plain.escaped("a<b>&c"), "a&lt;b&gt;&amp;c")
        // A one-character glyph (a mistake's "?") is drawn too.
        var mistake = cell({moveData: {san: "Qh5?", baseSan: "Qh5", glyph: "?", fenIndex: 1,
                                       clockLabel: "", judgment: "Mistake"}})
        var text = findChild(mistake, "moveSanText").text
        verify(text.indexOf("Qh5<b><font color=") === 0, text)
        verify(text.indexOf(">?</font></b>") > 0, text)
    }

    function test_clockSitsBesideOrUnderTheMove_data() {
        return [
            {tag: "wide, no clock", width: 400, clock: "", inline: true},
            {tag: "three targets, clock", width: theme.touchTarget * 3, clock: "4:59", inline: true},
            {tag: "narrow, clock", width: 200, clock: "4:59", inline: false},
            {tag: "narrow, no clock", width: 200, clock: "", inline: false},
        ]
    }

    function test_clockSitsBesideOrUnderTheMove(data) {
        var made = cell({width: data.width, moveData: {san: "Nxe5", fenIndex: 1, clockLabel: data.clock}})
        compare(made.inlineClock, data.inline)
        var san = findChild(made, "moveSanText")
        var clock = findChild(made, "moveClockText")
        compare(san.x, made.sideMargin)
        compare(made.sideMargin, data.inline ? theme.spacingXs : theme.currentMoveBorder * 2)
        if (data.clock === "" || data.inline) {
            // The move centred in the cell; a wide cell's clock ends it.
            fuzzyCompare(san.y + san.height / 2, made.height / 2, 0.5)
            if (data.clock !== "") {
                compare(san.x + san.width + made.sideMargin, clock.x)
                compare(clock.x + clock.width, made.width - made.sideMargin)
            } else {
                compare(san.x + san.width, made.width - made.sideMargin)
            }
        } else {
            // Move and clock centred together, the move full width.
            compare(san.x + san.width, made.width - made.sideMargin)
            compare(clock.x, made.sideMargin)
            compare(clock.y, san.y + san.height)
            fuzzyCompare(san.y + (san.height + clock.height) / 2, made.height / 2, 0.5)
        }
    }
}

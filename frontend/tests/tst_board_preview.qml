import QtQuick 2.5
import QtTest 1.2
import "../ui"

// The settings preview renders the live board's own squares, in-square
// coordinates and marks, statically.
TestCase {
    name: "BoardPreview"
    when: windowShown
    visible: true
    width: 600
    height: 600

    BoardPreview {
        id: preview
        width: 500
        height: 500
    }

    BoardStyle {
        id: greenDark
        boardTheme: "green"
        darkMode: true
    }

    function init() {
        preview.showCoordinates = true
        preview.highlightLastMove = true
        preview.minimalHighlights = false
        preview.darkMode = false
        preview.boardTheme = "brown"
    }

    function squares() {
        var grid = findChild(preview, "previewSquares")
        var found = []
        for (var i = 0; i < grid.children.length; i++) {
            if (grid.children[i].squareName !== undefined) found.push(grid.children[i])
        }
        return found
    }

    function named(name) {
        var all = squares()
        for (var i = 0; i < all.length; i++) if (all[i].squareName === name) return all[i]
        return null
    }

    function namesWhere(test) {
        return squares().filter(test).map(function(square) { return square.squareName }).sort()
    }

    function test_wholePixelSquaresFillTheBoard() {
        compare(squares().length, 64)
        var a8 = named("a8")
        compare(a8.width, Math.round(a8.width))
        compare(a8.width * 8, findChild(preview, "previewSquares").width)
    }

    function test_coordinatesSitInsideTheEdgeSquares() {
        compare(named("a8").rankLabel, "8")
        compare(named("a1").rankLabel, "1")
        compare(named("a1").fileLabel, "a")
        compare(named("h1").fileLabel, "h")
        compare(named("h8").rankLabel + named("h8").fileLabel, "")
        compare(namesWhere(function(s) { return s.rankLabel + s.fileLabel !== "" }).length, 15)
        preview.showCoordinates = false
        compare(namesWhere(function(s) { return s.rankLabel + s.fileLabel !== "" }).length, 0)
    }

    function test_showsTheLiveBoardMarks() {
        compare(namesWhere(function(s) { return s.isLastMove }), ["b8", "c6"])
        compare(namesWhere(function(s) { return s.isSelected }), ["f3"])
        compare(named("f3").pieceCode, "wN")
        compare(namesWhere(function(s) { return s.isLegalDestination }), ["d4", "e5", "g1", "g5", "h4"])
        verify(named("e5").showsCaptureMark && named("g5").showsMoveDot)
        preview.highlightLastMove = false
        compare(namesWhere(function(s) { return s.isLastMove }).length, 0)
    }

    function test_minimalHighlightsKeepOnlyTheSelection() {
        preview.minimalHighlights = true
        compare(namesWhere(function(s) { return s.isLegalDestination }).length, 0)
        compare(namesWhere(function(s) { return s.isSelected }), ["f3"])
    }

    function test_staysOnTheContentWaveform() {
        verify(squares().every(function(square) { return !square.fastRefresh }))
    }

    function test_followsThePalette() {
        preview.boardTheme = "green"
        preview.darkMode = true
        verify(Qt.colorEqual(named("a8").color, greenDark.lightSquare))
        verify(Qt.colorEqual(named("b8").color, greenDark.darkSquare))
        verify(Qt.colorEqual(named("b8").lastMoveSquareColor, greenDark.lastMoveSquare))
    }
}

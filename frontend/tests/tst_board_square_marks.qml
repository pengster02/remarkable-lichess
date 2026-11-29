import QtQuick 2.5
import QtTest 1.2
import "../ui"

// How BoardSquare draws each state: settled states as fills, interaction
// states as small ink marks, plus in-square coordinates and piece sizing.
TestCase {
    name: "BoardSquareMarks"
    when: windowShown
    visible: true
    width: 400
    height: 400

    BoardStyle {
        id: style
    }

    BoardSquare {
        id: square
        width: 100
        height: 100
        lightSquareColor: style.lightSquare
        darkSquareColor: style.darkSquare
        checkSquareColor: style.checkSquare
        highlightSquareColor: style.highlightSquare
        lastMoveSquareColor: style.lastMoveSquare
        premoveSquareColor: style.premoveSquare
        inkColor: style.ink
    }

    function init() {
        style.darkMode = false
        style.boardTheme = "brown"
        square.width = 100
        square.height = 100
        square.darkMode = false
        square.isLight = true
        square.pieceCode = ""
        square.isHighlighted = false
        square.isSelected = false
        square.isLegalDestination = false
        square.isLastMove = false
        square.isCheckSquare = false
        square.isPremoveSource = false
        square.isPremoveDestination = false
        square.flashRefresh = false
        square.rankLabel = ""
        square.fileLabel = ""
    }

    function mark(name) {
        var item = findChild(square, name)
        verify(item !== null, name)
        return item
    }

    function shown(name) {
        var item = mark(name)
        if (item.hasOwnProperty("active")) return item.active && item.item !== null
        return item.visible
    }

    function childIndex(item) {
        for (var i = 0; i < square.children.length; i++) {
            if (square.children[i] === item) return i
        }
        return -1
    }

    function verifyNoMarks() {
        var names = ["selectionMark", "moveDot", "captureMark", "checkMark", "premoveMark"]
        for (var i = 0; i < names.length; i++) verify(!shown(names[i]), names[i])
    }

    function channel(value) {
        return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
    }

    function contrast(a, b) {
        var la = 0.2126 * channel(a.r) + 0.7152 * channel(a.g) + 0.0722 * channel(a.b)
        var lb = 0.2126 * channel(b.r) + 0.7152 * channel(b.g) + 0.0722 * channel(b.b)
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    }

    function test_restingSquareShowsOnlyItsShade() {
        verifyNoMarks()
        verify(Qt.colorEqual(square.color, style.lightSquare))
        square.isLight = false
        verify(Qt.colorEqual(square.color, style.darkSquare))
        verify(!mark("rankLabel").visible && !mark("fileLabel").visible)
    }

    function test_selectionIsAnInkFrameNotAFill() {
        square.pieceCode = "wB"
        square.isSelected = true
        square.isHighlighted = true
        verify(shown("selectionMark"))
        verify(Qt.colorEqual(square.color, style.lightSquare))
        var frame = mark("selectionMark").item
        verify(Qt.colorEqual(frame.border.color, square.inkColor))
        verify(frame.border.width >= 6)
        verify(mark("pieceImage").visible)
        verify(!shown("moveDot") && !shown("captureMark"))
    }

    function test_highlightAloneDrawsTheSelectionFrame() {
        square.isHighlighted = true
        verify(shown("selectionMark"))
    }

    function test_emptyLegalTargetIsASmallDot() {
        square.isHighlighted = true
        square.isLegalDestination = true
        verify(shown("moveDot"))
        verify(!shown("captureMark") && !shown("selectionMark"))
        var dot = mark("moveDot")
        // A third of the square, not a fill: far less e-ink damage per target.
        verify(dot.width <= square.width * 0.4)
        verify(Qt.colorEqual(dot.color, square.inkColor))
        verify(Qt.colorEqual(dot.border.color, square.haloColor))
        verify(Qt.colorEqual(square.color, style.lightSquare))
    }

    function test_captureTargetMarksCornersAndKeepsThePieceClear() {
        square.pieceCode = "bN"
        square.isHighlighted = true
        square.isLegalDestination = true
        verify(shown("captureMark"))
        verify(!mark("moveDot").visible && !shown("selectionMark"))
        var corners = mark("captureMark").item
        verify(corners.clip)
        var wedges = 0
        for (var i = 0; i < corners.children.length; i++) {
            var wedge = corners.children[i]
            if (!(wedge instanceof Rectangle)) continue
            wedges++
            var cx = wedge.x + wedge.width / 2
            var cy = wedge.y + wedge.height / 2
            verify(cx === 0 || cx === square.width, "wedge centered on a corner")
            verify(cy === 0 || cy === square.height, "wedge centered on a corner")
            // The visible triangle leg stays well clear of the piece.
            verify(wedge.width / Math.SQRT2 <= square.width * 0.3)
        }
        compare(wedges, 4)
    }

    function test_minimalHighlightsDrawNoTargets() {
        // Minimal highlights clear isLegalDestination on target squares.
        square.pieceCode = "bN"
        square.isLegalDestination = false
        verifyNoMarks()
        square.pieceCode = ""
        verifyNoMarks()
    }

    function test_lastMoveTintsTheShadeUnderASelection() {
        square.pieceCode = "wN"
        square.isLastMove = true
        verify(!Qt.colorEqual(square.color, style.lightSquare))
        verify(!shown("selectionMark"))
        square.isSelected = true
        square.isHighlighted = true
        verify(shown("selectionMark"))
        verify(!Qt.colorEqual(square.color, style.lightSquare))
    }

    function test_checkDiscOutranksTheLastMoveTint() {
        square.pieceCode = "bK"
        square.isLastMove = true
        square.isCheckSquare = true
        var disc = mark("checkMark")
        verify(disc.visible)
        verify(Qt.colorEqual(disc.color, style.checkSquare))
        verify(disc.width >= square.width * 0.85)
        // The red can match a dark-mode dark shade in lightness; the paper
        // ring keeps the disc's edge visible there.
        style.darkMode = true
        square.isLight = false
        verify(disc.border.width >= 2)
        verify(contrast(disc.border.color, square.color) >= 3)
        style.darkMode = false
        square.isLight = true
        // Selecting the checked king keeps the frame on top of the disc.
        square.isSelected = true
        square.isHighlighted = true
        verify(shown("selectionMark") && disc.visible)
        verify(childIndex(disc) < childIndex(mark("selectionMark")))
        verify(childIndex(disc) < childIndex(mark("pieceImage")))
    }

    function test_premoveMarksBothItsSquares() {
        square.isPremoveSource = true
        verify(shown("premoveMark"))
        verify(Qt.colorEqual(square.color, style.lightSquare))
        square.isPremoveSource = false
        verify(!shown("premoveMark"))
        square.pieceCode = "bP"
        square.isPremoveDestination = true
        verify(shown("premoveMark"))
        verify(!shown("selectionMark"))
    }

    function test_marksKeepContrastInDarkMode() {
        style.darkMode = true
        square.darkMode = true
        square.isLegalDestination = true
        for (var light = 0; light < 2; light++) {
            square.isLight = light === 1
            verify(contrast(mark("moveDot").color, square.color) >= 3, "dot on square")
            verify(contrast(mark("moveDot").border.color, mark("moveDot").color) >= 7, "dot halo")
        }
    }

    function test_flashCoversEveryMark() {
        var flash = childIndex(mark("refreshFlash"))
        var names = ["selectionMark", "moveDot", "captureMark", "checkMark", "premoveMark", "pieceImage",
                     "rankLabel", "fileLabel"]
        for (var i = 0; i < names.length; i++)
            verify(childIndex(mark(names[i])) < flash, names[i] + " below the clearing pulse")
    }

    function test_coordinatesSitInsideOppositeCorners() {
        square.rankLabel = "8"
        square.fileLabel = "a"
        var rank = mark("rankLabel")
        var file = mark("fileLabel")
        verify(rank.visible && file.visible)
        compare(rank.text, "8")
        compare(file.text, "a")
        verify(rank.x >= 0 && rank.y >= 0)
        verify(rank.x + rank.width <= square.width / 2 && rank.y + rank.height <= square.height / 2)
        verify(file.x >= square.width / 2 && file.y >= square.height / 2)
        verify(file.x + file.width <= square.width && file.y + file.height <= square.height)
        verify(rank.font.pixelSize >= 22 && rank.font.bold)
        compare(file.font.pixelSize, rank.font.pixelSize)
    }

    function test_coordinatesStayLegibleOnSmallSquares() {
        square.width = 60
        square.height = 60
        square.rankLabel = "1"
        verify(mark("rankLabel").font.pixelSize >= 22)
    }

    function test_coordinateColorContrastsWithEveryShade() {
        square.rankLabel = "4"
        for (var t = 0; t < style.boardOptions.length; t++) {
            for (var dark = 0; dark < 2; dark++) {
                style.boardTheme = style.boardOptions[t].id
                style.darkMode = dark === 1
                for (var light = 0; light < 2; light++) {
                    square.isLight = light === 1
                    var ratio = contrast(mark("rankLabel").color, square.color)
                    verify(ratio >= 2.2, style.boardTheme + (dark ? " dark" : "") +
                           (light ? " light" : " dark") + " square: " + ratio)
                }
            }
        }
    }

    function test_pieceIsDecodedAtItsWholePixelSize() {
        square.width = 98.25
        square.height = 98.25
        square.pieceCode = "wQ"
        var image = mark("pieceImage")
        tryCompare(image, "status", Image.Ready)
        compare(image.width, Math.round(image.width))
        compare(image.sourceSize.width, image.width)
        compare(image.sourceSize.height, image.height)
        compare(image.x, Math.round(image.x))
        verify(image.width >= square.width * 0.85)
    }
}

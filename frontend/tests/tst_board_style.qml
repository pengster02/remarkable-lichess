import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "BoardStyle"
    when: windowShown
    width: 600
    height: 600

    BoardStyle {
        id: style
    }

    BoardSquare {
        id: square
        width: 200
        height: 200
        pieceCode: "wK"
        pieceSet: style.pieceSet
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
        style.pieceSet = "cburnett"
        square.isLight = true
        square.isLastMove = false
    }

    // WCAG relative luminance and CIE L*, enough to pin the palette intent
    // (piece contrast and shade separation) instead of exact hex values.
    function channel(value) {
        return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
    }

    function luminance(color) {
        return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
    }

    function lightness(color) {
        var y = luminance(color)
        return y > 216 / 24389 ? 116 * Math.pow(y, 1 / 3) - 16 : 24389 / 27 * y
    }

    function contrast(a, b) {
        var la = luminance(a)
        var lb = luminance(b)
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    }

    // Reading a color property yields a live reference; copy it to compare
    // the same square across states.
    function snapshot(color) {
        return Qt.rgba(color.r, color.g, color.b, color.a)
    }

    function forEachPalette(check) {
        for (var i = 0; i < style.boardOptions.length; i++) {
            for (var dark = 0; dark < 2; dark++) {
                style.boardTheme = style.boardOptions[i].id
                style.darkMode = dark === 1
                check(style.boardOptions[i].id + (dark ? " dark" : " paper"))
            }
        }
    }

    function test_commonOptionsAreCentralized() {
        compare(style.boardOptions.length, 4)
        compare(style.boardOptions[0].id, "brown")
        compare(style.pieceOptions.length, 3)
        compare(style.pieceOptions[1].id, "merida")
        compare(style.pieceOptions[2].id, "chessnut")
    }

    function test_paletteFlowsIntoBoardSquare() {
        style.boardTheme = "blue"
        compare(style.lightSquare, "#d9e1e4")
        tryCompare(square, "color", style.lightSquare)
        square.isLight = false
        tryCompare(square, "color", style.darkSquare)
    }

    function test_darkPaletteKeepsBlackPiecesOffNearBlackSquares() {
        // Black piece art is filled near #000; every dark shade stays a mid-tone.
        forEachPalette(function(label) {
            verify(contrast(style.darkSquare, Qt.rgba(0, 0, 0, 1)) >= 4.5,
                   label + " dark square vs black piece " + contrast(style.darkSquare, Qt.rgba(0, 0, 0, 1)))
        })
    }

    function test_everyPaletteSeparatesItsTwoShades() {
        forEachPalette(function(label) {
            var gap = lightness(style.lightSquare) - lightness(style.darkSquare)
            verify(gap >= 20, label + " shade gap " + gap)
            // ...and the light shade stands apart from the paper canvas
            // (#f4f1e8, L* 95), so the board edge stays defined.
            verify(lightness(style.lightSquare) <= 91, label + " light shade vs canvas")
        })
    }

    function test_darkModeDimsTheBoard() {
        for (var i = 0; i < style.boardOptions.length; i++) {
            style.boardTheme = style.boardOptions[i].id
            style.darkMode = false
            var paperLight = lightness(style.lightSquare)
            var paperDark = lightness(style.darkSquare)
            style.darkMode = true
            verify(lightness(style.lightSquare) < paperLight, style.boardTheme)
            verify(lightness(style.darkSquare) < paperDark, style.boardTheme)
        }
    }

    function test_monoPaletteIsNeutral() {
        style.boardTheme = "mono"
        for (var dark = 0; dark < 2; dark++) {
            style.darkMode = dark === 1
            var shades = [style.lightSquare, style.darkSquare]
            for (var i = 0; i < shades.length; i++) {
                var c = shades[i]
                verify(Math.max(c.r, c.g, c.b) - Math.min(c.r, c.g, c.b) < 0.04,
                       "mono shade " + c + " is not gray")
            }
        }
    }

    function test_lastMoveTintKeepsTheSquareShade() {
        forEachPalette(function(label) {
            square.isLastMove = false
            square.isLight = true
            var light = snapshot(square.color)
            square.isLight = false
            var dark = snapshot(square.color)
            square.isLastMove = true
            var tintedDark = snapshot(square.color)
            square.isLight = true
            var tintedLight = snapshot(square.color)
            verify(!Qt.colorEqual(tintedLight, light) && !Qt.colorEqual(tintedDark, dark),
                   label + " tint is visible")
            verify(lightness(tintedLight) > lightness(tintedDark), label + " light stays lighter")
            verify(contrast(tintedDark, Qt.rgba(0, 0, 0, 1)) >= 4,
                   label + " black piece on a tinted dark square")
        })
    }

    function test_marksUseDarkInkInBothModes() {
        // Every board stays light, so ink marks keep their contrast in dark mode.
        style.darkMode = true
        verify(lightness(style.ink) < 20)
        verify(lightness(square.haloColor) > 90)
    }

    function test_pieceSetChangesSharedAssetPath() {
        var pieceImage = findChild(square, "pieceImage")
        verify(pieceImage.source.toString().indexOf("/cburnett/wK.png") !== -1)
        style.pieceSet = "merida"
        wait(0)
        verify(pieceImage.source.toString().indexOf("/merida/wK.png") !== -1)
    }
}

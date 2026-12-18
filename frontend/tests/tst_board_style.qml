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
        lastMoveSquareColor: style.lastMoveSquare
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
        compare(style.lightSquare, "#dde5e8")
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

    function test_shadesStayThreeToOneApart() {
        // WCAG non-text contrast between the two shades, in both modes.
        forEachPalette(function(label) {
            var ratio = contrast(style.lightSquare, style.darkSquare)
            verify(ratio >= 3, label + " shades " + ratio)
        })
    }

    function test_piecesStayLegibleOnBothShades() {
        // White piece bodies on the dark shade; black art on the light one.
        forEachPalette(function(label) {
            verify(contrast(style.darkSquare, Qt.rgba(1, 1, 1, 1)) >= 3.5, label + " white piece on dark")
            verify(contrast(style.lightSquare, Qt.rgba(0, 0, 0, 1)) >= 12, label + " black piece on light")
        })
    }

    function test_lastMoveOutlineKeepsTheSquareShade() {
        forEachPalette(function(label) {
            square.isLastMove = false
            square.isLight = true
            var light = snapshot(square.color)
            square.isLight = false
            var dark = snapshot(square.color)
            square.isLastMove = true
            verify(Qt.colorEqual(square.color, dark), label + " dark shade kept")
            square.isLight = true
            verify(Qt.colorEqual(square.color, light), label + " light shade kept")
            // The outline core is opaque and reads on the light shade alone;
            // BoardSquare's paper keyline carries it on the dark shade.
            compare(style.lastMoveSquare.a, 1, label)
            verify(contrast(style.lastMoveSquare, style.lightSquare) >= 4.5, label + " core vs light")
            verify(contrast(square.haloColor, style.darkSquare) >= 3.5, label + " keyline vs dark")
            verify(contrast(style.lastMoveSquare, style.ink) >= 2.2, label + " core vs ink")
        })
    }

    // The outline's hue stands apart from the board's: slate on brown and
    // mono, bronze on blue and green.
    function test_lastMoveOutlineHueContrastsWithThePalette() {
        forEachPalette(function(label) {
            var outline = style.lastMoveSquare
            if (style.boardTheme === "brown" || style.boardTheme === "mono")
                verify(outline.b > outline.r, label + " slate")
            else
                verify(outline.r > outline.b, label + " bronze")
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

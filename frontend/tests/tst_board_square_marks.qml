import QtQuick 2.5
import QtTest 1.2
import "../ui"

// How BoardSquare draws each state: the square keeps its shade, the last move
// is a solid outline, check a disc, interaction states small ink marks, plus
// in-square coordinates and piece sizing.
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
        lastMoveSquareColor: style.lastMoveSquare
        inkColor: style.ink
    }

    Component {
        id: freshSquareComponent
        BoardSquare { width: 60; height: 60 }
    }

    function init() {
        style.darkMode = false
        style.boardTheme = "brown"
        square.width = 100
        square.height = 100
        square.darkMode = false
        square.fastMarks = true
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
        var names = ["selectionMark", "moveDot", "captureMark", "checkMark", "premoveMark", "lastMoveMark"]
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

    function forEachPaletteAndShade(check) {
        for (var t = 0; t < style.boardOptions.length; t++) {
            for (var dark = 0; dark < 2; dark++) {
                style.boardTheme = style.boardOptions[t].id
                style.darkMode = dark === 1
                square.darkMode = dark === 1
                for (var light = 0; light < 2; light++) {
                    square.isLight = light === 1
                    check(style.boardTheme + (dark ? " dark mode" : " paper") + (light ? " light" : " dark") +
                          " square")
                }
            }
        }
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
        compare(dot.height, dot.width)
        compare(dot.radius, dot.width / 2)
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
        var cornersMarked = {}
        for (var i = 0; i < corners.children.length; i++) {
            var wedge = corners.children[i]
            if (!(wedge instanceof Rectangle)) continue
            wedges++
            var cx = wedge.x + wedge.width / 2
            var cy = wedge.y + wedge.height / 2
            verify(cx === 0 || cx === square.width, "wedge centered on a corner")
            verify(cy === 0 || cy === square.height, "wedge centered on a corner")
            cornersMarked[cx + "," + cy] = true
            // The visible triangle leg stays well clear of the piece.
            verify(wedge.width / Math.SQRT2 <= square.width * 0.3)
        }
        compare(wedges, 4)
        // One in each corner, none doubled up.
        compare(Object.keys(cornersMarked).sort(), ["0,0", "0,100", "100,0", "100,100"])
    }

    function test_minimalHighlightsDrawNoTargets() {
        // Minimal highlights clear isLegalDestination on target squares.
        square.pieceCode = "bN"
        square.isLegalDestination = false
        verifyNoMarks()
        square.pieceCode = ""
        verifyNoMarks()
    }

    function test_lastMoveIsAnOutlineThatKeepsTheShade() {
        forEachPaletteAndShade(function(label) {
            square.isLastMove = false
            var base = square.color
            square.isLastMove = true
            verify(shown("lastMoveMark"), label)
            // Tint, not replace: the square and its piece keep their contrast.
            verify(Qt.colorEqual(square.color, base), label)
            var keyline = mark("lastMoveMark").item
            var core = keyline.children[0]
            // Solid strokes: alpha blends dither into mud on e-ink.
            compare(core.border.color.a, 1, label)
            verify(Qt.colorEqual(keyline.border.color, square.haloColor), label)
            compare(keyline.border.width, square.haloWidth, label)
            compare(core.x, square.haloWidth, label)
            compare(core.border.width, square.lastMoveWidth, label)
            verify(core.border.width >= 5, label + " core is " + core.border.width + " px")
            // The core carries the mark on a light square, the paper keyline on
            // a dark one, and the two always part from each other.
            var edge = Math.max(contrast(core.border.color, square.color),
                                contrast(keyline.border.color, square.color))
            verify(edge >= 3, label + " outline vs square " + edge)
            verify(contrast(core.border.color, keyline.border.color) >= 4.5, label + " core vs keyline")
        })
    }

    function test_lastMoveStaysUnderTargetsAndSelection() {
        square.isLastMove = true
        // Last-move from-square as a quiet target.
        square.isHighlighted = true
        square.isLegalDestination = true
        verify(shown("lastMoveMark") && shown("moveDot"))
        verify(childIndex(mark("lastMoveMark")) < childIndex(mark("moveDot")))
        // Last-move to-square as a capture target.
        square.pieceCode = "bN"
        verify(shown("lastMoveMark") && shown("captureMark"))
        verify(childIndex(mark("lastMoveMark")) < childIndex(mark("captureMark")))
        verify(childIndex(mark("lastMoveMark")) < childIndex(mark("pieceImage")))
        // Selecting a piece that just moved (a premove): the frame covers the
        // whole outline band.
        square.isLegalDestination = false
        square.isSelected = true
        verify(shown("lastMoveMark") && shown("selectionMark"))
        verify(childIndex(mark("lastMoveMark")) < childIndex(mark("selectionMark")))
        verify(square.selectionWidth >= square.lastMoveBand)
        verify(Qt.colorEqual(square.color, style.lightSquare))
    }

    function test_checkDiscOutranksTheLastMoveOutline() {
        square.pieceCode = "bK"
        square.isLastMove = true
        square.isCheckSquare = true
        var disc = mark("checkMark")
        verify(disc.visible)
        verify(Qt.colorEqual(disc.color, style.checkSquare))
        verify(disc.width >= square.width * 0.85)
        compare(disc.height, disc.width)
        compare(disc.radius, disc.width / 2)
        verify(childIndex(mark("lastMoveMark")) < childIndex(disc))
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

    // The premove frame: three ink dashes along each edge, inset from it, the
    // run on each edge starting and ending one inset from the corners; each
    // ink dash sits on a paper dash one halo wider all round, all the paper
    // drawn first.
    function test_premoveFrameIsThreeDashesAlongEachEdge() {
        square.isPremoveSource = true
        var frame = mark("premoveMark").item
        var inset = Math.round(square.unit * 0.07)
        var halos = []
        var inks = []
        for (var i = 0; i < frame.children.length; i++) {
            var dash = frame.children[i]
            if (!(dash instanceof Rectangle)) continue
            if (Qt.colorEqual(dash.color, square.inkColor)) {
                verify(halos.length === 12, "paper dashes come first")
                inks.push(dash)
            } else {
                verify(Qt.colorEqual(dash.color, square.haloColor))
                halos.push(dash)
            }
        }
        compare(halos.length, 12)
        compare(inks.length, 12)
        var edges = {top: [], bottom: [], left: [], right: []}
        var w = square.premoveWidth
        for (i = 0; i < inks.length; i++) {
            var ink = inks[i]
            var side = ink.height === w && ink.width > w
                ? (ink.y === inset ? "top" : ink.y === square.unit - inset - w ? "bottom" : "")
                : ink.width === w && ink.height > w
                ? (ink.x === inset ? "left" : ink.x === square.unit - inset - w ? "right" : "")
                : ""
            verify(side !== "", "dash " + i + " lies along an edge")
            edges[side].push(ink)
            var halo = halos[i]
            compare(halo.x, ink.x - square.haloWidth)
            compare(halo.y, ink.y - square.haloWidth)
            compare(halo.width, ink.width + square.haloWidth * 2)
            compare(halo.height, ink.height + square.haloWidth * 2)
        }
        for (var name in edges) {
            var run = edges[name]
            compare(run.length, 3, name)
            var horizontal = name === "top" || name === "bottom"
            var starts = run.map(function(d) { return horizontal ? d.x : d.y }).sort(function(a, b) { return a - b })
            var length = horizontal ? run[0].width : run[0].height
            fuzzyCompare(starts[0], inset, 0.01)
            fuzzyCompare(starts[2] + length, square.unit - inset, 0.01)
            // Evenly spaced, with gaps between them.
            fuzzyCompare(starts[1] - starts[0], starts[2] - starts[1], 0.01)
            verify(starts[1] - starts[0] > length)
        }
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

    function test_inkMarksContrastWithEveryShade() {
        forEachPaletteAndShade(function(label) {
            verify(contrast(square.inkColor, square.color) >= 4, label + " ink")
            verify(contrast(square.haloColor, square.inkColor) >= 7, label + " halo")
        })
    }

    // Rendered pixels, sampled where the marks differ: the square edge, the
    // last-move band (where the check disc has its paper ring), the premove
    // line, a corner and the centre. Two states count as distinct when at
    // least one sample differs by 2:1 or more in luminance, hue aside.
    function profile() {
        var image = grabImage(square)
        var u = square.unit
        var mid = Math.round(u / 2)
        var bandMid = square.haloWidth + Math.floor(square.lastMoveWidth / 2)
        var premoveMid = Math.round(u * 0.07) + Math.floor(square.premoveWidth / 2)
        var points = [[1, mid], [bandMid, mid], [Math.round(u * 0.15), premoveMid], [3, 3], [mid, mid]]
        var samples = []
        for (var i = 0; i < points.length; i++) samples.push(image.pixel(points[i][0], points[i][1]))
        return samples
    }

    function setState(state) {
        square.isLastMove = state === "last move"
        square.isSelected = state === "selection"
        square.isHighlighted = state === "selection" || state === "dot" || state === "capture"
        square.isLegalDestination = state === "dot" || state === "capture"
        square.isPremoveSource = state === "premove"
        square.isCheckSquare = state === "check"
        // Only a capture needs a piece; the others are sampled bare so the
        // centre shows the mark, not the art.
        square.pieceCode = state === "capture" ? "bN" : ""
    }

    function test_marksAreDistinctOnEveryShade() {
        var states = ["none", "last move", "selection", "premove", "dot", "capture", "check"]
        square.width = 107
        square.height = 107
        forEachPaletteAndShade(function(label) {
            var profiles = {}
            for (var s = 0; s < states.length; s++) {
                setState(states[s])
                verify(waitForRendering(square))
                profiles[states[s]] = profile()
            }
            for (var a = 0; a < states.length; a++) {
                for (var b = a + 1; b < states.length; b++) {
                    var best = 0
                    for (var p = 0; p < profiles[states[a]].length; p++)
                        best = Math.max(best, contrast(profiles[states[a]][p], profiles[states[b]][p]))
                    verify(best >= 2, label + ": " + states[a] + " vs " + states[b] + " differ by " + best)
                }
            }
        })
    }

    function test_lastMoveNeverReadsAsASelection() {
        forEachPaletteAndShade(function(label) {
            // Tone: the core is far from the ink. Edge: paper, where the
            // selection frame puts ink. Weight: thinner than the frame.
            verify(contrast(style.lastMoveSquare, square.inkColor) >= 2.2, label)
            verify(square.lastMoveWidth < square.selectionWidth)
        })
        // ...and solid, where the queued premove frame is dashed.
        square.isLastMove = true
        square.isPremoveSource = true
        var strokes = 0
        var dashes = mark("premoveMark").item
        for (var i = 0; i < dashes.children.length; i++) if (dashes.children[i] instanceof Rectangle) strokes++
        verify(strokes >= 12)
        compare(mark("lastMoveMark").item.children.length, 1)
    }

    function test_flashCoversEveryMark() {
        var flash = childIndex(mark("refreshFlash"))
        var names = ["selectionMark", "moveDot", "captureMark", "checkMark", "premoveMark", "pieceImage",
                     "rankLabel", "fileLabel", "lastMoveMark"]
        for (var i = 0; i < names.length; i++)
            verify(childIndex(mark(names[i])) < flash, names[i] + " below the clearing pulse")
    }

    function test_staticMarksKeepTheContentWaveform() {
        square.isSelected = true
        square.isHighlighted = true
        verify(square.fastRefresh)
        square.fastMarks = false
        verify(!square.fastRefresh)
        verify(shown("selectionMark"))
        // The clearing pulse still needs Fast.
        square.flashRefresh = true
        verify(square.fastRefresh)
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
        verify(file.font.bold)
        // At rest they hug the corners, as far from the piece art as possible.
        verify(rank.x <= square.haloWidth + 3)
        verify(file.x + file.width >= square.width - square.haloWidth - 3)
    }

    function test_coordinatesStepInsideTheLastMoveOutline() {
        square.rankLabel = "1"
        square.fileLabel = "a"
        square.isLastMove = true
        var rank = mark("rankLabel")
        var file = mark("fileLabel")
        // The outline would otherwise run through them.
        verify(rank.x >= square.lastMoveBand)
        verify(file.x + file.width <= square.width - square.lastMoveBand)
        verify(rank.x + rank.width <= square.width / 2 && file.x >= square.width / 2)
        verify(childIndex(mark("lastMoveMark")) < childIndex(rank))
    }

    // A square made with nothing set, as Settings' samples and the board
    // previews leave most states: a light square with no mark, a 22 px floor
    // under its coordinates, and the paper palette's flash.
    function test_aNewSquareStartsAtRest() {
        var fresh = createTemporaryObject(freshSquareComponent, square.parent)
        verify(fresh.isLight)
        verify(Qt.colorEqual(fresh.color, fresh.lightSquareColor))
        var names = ["selectionMark", "moveDot", "captureMark", "checkMark", "premoveMark", "lastMoveMark",
                     "refreshFlash"]
        for (var i = 0; i < names.length; i++) {
            var item = findChild(fresh, names[i])
            verify(item, names[i])
            verify(item.hasOwnProperty("active") ? !item.active : !item.visible, names[i])
        }
        verify(!fresh.fastRefresh)
        verify(Qt.colorEqual(fresh.refreshFlashColor, "#111111"))
        fresh.rankLabel = "1"
        compare(findChild(fresh, "rankLabel").font.pixelSize, 22)
    }

    function test_coordinatesStayLegibleOnSmallSquares() {
        square.width = 60
        square.height = 60
        square.rankLabel = "1"
        compare(mark("rankLabel").font.pixelSize, 22)
    }

    function test_liveSquareCoordinatesMeetTheSmallTextFloor() {
        // Theme.fontSmall on the ~107 px squares of the live and review boards.
        square.width = 107
        square.height = 107
        square.rankLabel = "1"
        verify(mark("rankLabel").font.pixelSize >= 30)
    }

    // A board can raise the floor: the live and Review boards keep
    // Theme.fontSmall on the smaller squares of a landscape side layout.
    function test_aBoardCanRaiseTheCoordinateFloor() {
        square.width = 90
        square.height = 90
        square.rankLabel = "1"
        compare(mark("rankLabel").font.pixelSize, 25)
        square.coordinateMinimumSize = 30
        compare(mark("rankLabel").font.pixelSize, 30)
        square.width = 120
        square.height = 120
        compare(mark("rankLabel").font.pixelSize, 34)
        square.coordinateMinimumSize = 22
    }

    function test_coordinateColorContrastsWithEveryShade() {
        square.rankLabel = "4"
        forEachPaletteAndShade(function(label) {
            var ratio = contrast(mark("rankLabel").color, square.color)
            verify(ratio >= 4.5, label + ": " + ratio)
        })
    }

    // The selection frame, premove dashes and capture wedges are drawn over
    // the corners where the coordinates sit, so they hide the coordinates
    // rather than leave scraps of them; the move dot, the check disc and the
    // last-move outline leave them shown.
    function test_marksOverTheCornersHideTheCoordinates() {
        square.rankLabel = "1"
        square.fileLabel = "a"
        var rank = mark("rankLabel")
        var file = mark("fileLabel")
        // At rest the selection frame would run through both labels.
        verify(square.selectionWidth > rank.x, "frame " + square.selectionWidth + " past the label at " + rank.x)
        verify(square.width - square.selectionWidth < file.x + file.width)
        var states = [
            ["selection", function(on) { square.pieceCode = on ? "wR" : ""; square.isSelected = on; square.isHighlighted = on }],
            ["capture", function(on) { square.pieceCode = on ? "bN" : ""; square.isLegalDestination = on }],
            ["premove source", function(on) { square.isPremoveSource = on }],
            ["premove destination", function(on) { square.isPremoveDestination = on }]
        ]
        for (var i = 0; i < states.length; i++) {
            states[i][1](true)
            verify(!rank.visible && !file.visible, states[i][0] + " leaves the coordinates under it")
            states[i][1](false)
            verify(rank.visible && file.visible, states[i][0] + " keeps the coordinates hidden after it")
        }
        square.isLegalDestination = true
        verify(shown("moveDot"))
        verify(rank.visible && file.visible, "move dot")
        square.isLegalDestination = false
        square.isCheckSquare = true
        verify(rank.visible && file.visible, "check disc")
        square.isCheckSquare = false
        square.isLastMove = true
        verify(rank.visible && file.visible, "last-move outline")
    }

    // A king in check on an edge square puts the coordinate's inner strokes
    // on the red disc, so the label keeps 4.5:1 against the disc as well as
    // the square and the disc's paper ring.
    function test_coordinatesOnACheckSquareContrastWithTheDisc() {
        square.rankLabel = "1"
        square.fileLabel = "g"
        square.isCheckSquare = true
        forEachPaletteAndShade(function(label) {
            var rank = mark("rankLabel")
            verify(contrast(rank.color, square.checkSquareColor) >= 4.5,
                   label + " on the disc: " + contrast(rank.color, square.checkSquareColor))
            verify(contrast(rank.color, square.color) >= 4.5, label + " on the square: " + contrast(rank.color, square.color))
            verify(contrast(rank.color, square.haloColor) >= 4.5, label + " on the ring: " + contrast(rank.color, square.haloColor))
            verify(Qt.colorEqual(mark("fileLabel").color, rank.color), label)
        })
        // The labels do reach the disc: each one's box comes nearer the
        // centre than the disc's edge, here and on a small square.
        for (var size of [100, 60]) {
            square.width = size
            square.height = size
            var disc = mark("checkMark")
            verify(disc.visible)
            for (var name of ["rankLabel", "fileLabel"]) {
                var text = mark(name)
                var nearX = Math.max(text.x, Math.min(size / 2, text.x + text.contentWidth))
                var nearY = Math.max(text.y, Math.min(size / 2, text.y + text.contentHeight))
                verify(Math.sqrt(Math.pow(nearX - size / 2, 2) + Math.pow(nearY - size / 2, 2)) < disc.width / 2,
                       name + " clear of the disc on a " + size + " px square")
            }
        }
        // Out of check, the light square keeps the palette's deep tone.
        square.isCheckSquare = false
        square.isLight = true
        verify(!Qt.colorEqual(mark("rankLabel").color, "#000000"))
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
        // Centred to the pixel, and drawn 1:1 without resampling.
        verify(Math.abs(image.x + image.width / 2 - square.width / 2) <= 0.5)
        verify(Math.abs(image.y + image.height / 2 - square.height / 2) <= 0.5)
        verify(!image.smooth)
    }
}

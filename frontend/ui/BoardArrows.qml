import QtQuick 2.9

// Arrows and rings drawn over a board, shared by the live board's "Draw on
// board" and Review's best-move and cloud arrows. Fill the 8x8 square grid
// with it; it takes no input, so taps reach the board beneath.
//
// Each mark is two solid strokes: a wide `outerInk` halo under a narrower
// `innerInk` core, so it reads on light and dark squares alike. No alpha:
// translucent brushes dither on the colour panel.
//
//   arrows        [{from: "e2", to: "e4"}, ...]; a mark whose from equals its
//                 to is a ring around that square. An entry may carry its own
//                 `outerInk`/`innerInk` to stand apart from the others, and a
//                 `promotion` ("q", "r", "b", "n"): the piece's letter in a
//                 disc on the destination, as lila draws the piece there.
//   displayOrder  {files: [...], ranks: [...]} in screen order, left to right
//                 and top to bottom (the board's own orientation)
//
// The canvas repaints only when one of these changes, so a board that keeps
// its arrows between steps never redraws them.
Canvas {
    id: boardArrows
    property var arrows: []
    property var displayOrder: ({files: ["a", "b", "c", "d", "e", "f", "g", "h"],
                                 ranks: ["8", "7", "6", "5", "4", "3", "2", "1"]})
    property color outerInk: "#f4f1e8"
    property color innerInk: "#1f1d19"

    onArrowsChanged: requestPaint()
    onDisplayOrderChanged: requestPaint()
    onOuterInkChanged: requestPaint()
    onInnerInkChanged: requestPaint()

    function squareCenter(squareName) {
        var fileIndex = displayOrder.files.indexOf(squareName.charAt(0))
        var rankIndex = displayOrder.ranks.indexOf(squareName.charAt(1))
        if (fileIndex < 0 || rankIndex < 0) return null
        return {
            x: (fileIndex + 0.5) * width / 8,
            y: (rankIndex + 0.5) * height / 8
        }
    }

    function strokeLine(context, start, end, color, lineWidth) {
        context.beginPath()
        context.moveTo(start.x, start.y)
        context.lineTo(end.x, end.y)
        context.strokeStyle = color
        context.lineWidth = lineWidth
        context.lineCap = "round"
        context.lineJoin = "round"
        context.stroke()
    }

    function drawArrow(context, start, end, color, lineWidth) {
        var angle = Math.atan2(end.y - start.y, end.x - start.x)
        var squareSize = width / 8
        var tip = {
            x: end.x - Math.cos(angle) * squareSize * 0.18,
            y: end.y - Math.sin(angle) * squareSize * 0.18
        }
        var lineEnd = {
            x: tip.x - Math.cos(angle) * squareSize * 0.14,
            y: tip.y - Math.sin(angle) * squareSize * 0.14
        }
        strokeLine(context, start, lineEnd, color, lineWidth)
        context.beginPath()
        context.moveTo(tip.x, tip.y)
        context.lineTo(
            tip.x - Math.cos(angle - Math.PI / 5) * squareSize * 0.32,
            tip.y - Math.sin(angle - Math.PI / 5) * squareSize * 0.32
        )
        context.lineTo(
            tip.x - Math.cos(angle + Math.PI / 5) * squareSize * 0.32,
            tip.y - Math.sin(angle + Math.PI / 5) * squareSize * 0.32
        )
        context.closePath()
        context.fillStyle = color
        context.fill()
    }

    // A paper disc ringed in the arrow's core ink, the piece's letter in it.
    function drawPromotion(context, center, piece, outer, inner) {
        var radius = width / 8 * 0.22
        context.beginPath()
        context.arc(center.x, center.y, radius, 0, Math.PI * 2)
        context.fillStyle = outer
        context.fill()
        context.strokeStyle = inner
        context.lineWidth = Math.max(3, width * 0.004)
        context.stroke()
        context.fillStyle = inner
        context.font = "bold " + Math.round(radius * 1.25) + "px sans-serif"
        context.textAlign = "center"
        context.textBaseline = "middle"
        context.fillText(piece.toUpperCase(), center.x, center.y)
    }

    function drawRing(context, center, color, lineWidth) {
        context.beginPath()
        context.arc(center.x, center.y, width / 8 * 0.34, 0, Math.PI * 2)
        context.strokeStyle = color
        context.lineWidth = lineWidth
        context.stroke()
    }

    onPaint: {
        var context = getContext("2d")
        context.clearRect(0, 0, width, height)
        for (var i = 0; i < arrows.length; i++) {
            var annotation = arrows[i]
            var start = squareCenter(annotation.from)
            var end = squareCenter(annotation.to)
            if (start === null || end === null) continue
            var outer = annotation.outerInk || outerInk
            var inner = annotation.innerInk || innerInk
            if (annotation.from === annotation.to) {
                drawRing(context, start, outer, Math.max(14, width * 0.018))
                drawRing(context, start, inner, Math.max(7, width * 0.009))
            } else {
                drawArrow(context, start, end, outer, Math.max(18, width * 0.022))
                drawArrow(context, start, end, inner, Math.max(9, width * 0.011))
            }
        }
        // Over every arrow, so no shaft crosses a letter.
        for (var j = 0; j < arrows.length; j++) {
            var promoted = arrows[j]
            if (!/^[qrbn]$/.test(promoted.promotion || "") || promoted.from === promoted.to) continue
            var square = squareCenter(promoted.to)
            if (square === null || squareCenter(promoted.from) === null) continue
            drawPromotion(context, square, promoted.promotion, promoted.outerInk || outerInk,
                          promoted.innerInk || innerInk)
        }
    }
}

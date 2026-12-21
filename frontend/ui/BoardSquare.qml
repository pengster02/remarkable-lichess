import QtQuick 2.5

// One board square: base color, the piece, and the marks for every board
// state. Live play, review/explore and the settings preview all render this
// same component.
//
// E-ink visual grammar (adapted from chessground's move-dest dots, occupied-
// destination corners, last-move tint and radial check):
// - The square always keeps its own shade, so a piece keeps its contrast and
//   light/dark identity under every mark. Only check fills (a disc).
// - Settled states refresh with Content and may use color: the last move is a
//   solid outline in a deep palette hue, inset behind a paper keyline (the
//   core carries it on light squares, the keyline on dark ones), and check puts
//   a red disc behind the king.
// - Interaction states (selection, legal targets, premoves) refresh with Fast,
//   which cannot be trusted to render color, so they are ink-only marks with a
//   paper halo: a heavy frame for the selection, a dot on an empty target,
//   four corner wedges on a capture, and a dashed frame on both squares of a
//   queued premove. The marks cover a fraction of the square, so selecting a
//   piece repaints far fewer pixels than a full-square fill did.
// - The marks differ in shape and tone, not just hue: the selection frame is
//   ink at the very edge and heavier than the last-move outline, whose edge is
//   paper; the premove frame is dashed and inset; dots sit in the centre and
//   capture wedges in the corners.
// - Every palette keeps the board light in both canvas modes, so the marks
//   stay dark ink with a paper halo in dark mode too.
// - Precedence when states overlap: selection/legal-destination/premove >
//   check > last-move > base. Each mark leaves the others visible where it
//   can; the selection frame covers the last-move outline on its own square.
Rectangle {
    id: square
    property string squareName: ""
    // "wK"/"bQ"/etc, or "" for an empty square -- see BoardScreen.qml's
    // pieceCodeFor(). Matches the frontend/assets/pieces/<set>/<code>.png filenames.
    property string pieceCode: ""
    property bool isLight: true
    // Generic interactive emphasis. Boards set it together with isSelected or
    // isLegalDestination; on its own it draws the selection frame.
    property bool isHighlighted: false
    property bool isSelected: false
    property bool isLegalDestination: false
    property bool isLastMove: false
    property bool isCheckSquare: false
    property bool isPremoveSource: false
    property bool isPremoveDestination: false
    property bool flashRefresh: false
    property bool darkMode: false
    property string pieceSet: "cburnett"
    // In-square coordinates, drawn Lichess-style in the edge squares' corners
    // instead of in a gutter outside the board: the rank in the top-left corner
    // of the left file, the file in the bottom-right corner of the bottom rank.
    // Empty means no label. See coordinateColor for the shade.
    property string rankLabel: ""
    property string fileLabel: ""
    // Interaction marks normally switch the square to the Fast waveform. A
    // static preview turns this off so its marks keep the Content waveform's
    // color and detail.
    property bool fastMarks: true
    property color lightSquareColor: "#f3e2c4"
    property color darkSquareColor: "#9c7754"
    property color checkSquareColor: "#cc4a3e"
    // Opaque core of the last-move outline. The square keeps its own shade.
    property color lastMoveSquareColor: "#265f7d"
    property color inkColor: "#191817"
    property color haloColor: "#fffdf7"
    // On a board a drag is a move: page and refresh swipes never start on
    // a square (SwipeGesture.js).
    readonly property bool blocksSwipes: true

    readonly property color baseColor: isLight ? lightSquareColor : darkSquareColor
    // At least 4.5:1 against either shade of every palette (BoardStyle keeps
    // dark squares light enough for black): a deep tone of the palette's dark
    // shade on light squares and black on dark ones. A light label on a dark
    // square, as chessground draws it, cannot reach 4.5:1 while black pieces
    // keep 4.5:1 on the same square. On a square in check the label's inner
    // strokes lie on the red disc too (a tenth of the glyph on a live square,
    // up to two fifths on a 60 px one), where the deep tone falls to about
    // 2.5:1, so it is black there: 4.6:1 on the disc, more on the rest.
    readonly property color coordinateColor: isLight && !isCheckSquare ? Qt.darker(darkSquareColor, 2.2) : "#000000"
    readonly property color refreshFlashColor: darkMode ? "#fffdf7" : "#111111"
    readonly property bool fastRefresh: flashRefresh || (fastMarks && (isHighlighted || isSelected ||
        isLegalDestination || isPremoveSource || isPremoveDestination))
    readonly property bool showsSelectionMark: isSelected ||
        (isHighlighted && !isLegalDestination)
    readonly property bool showsMoveDot: isLegalDestination && pieceCode === ""
    readonly property bool showsCaptureMark: isLegalDestination && pieceCode !== ""

    // Mark geometry, rounded to whole device pixels so strokes stay sharp.
    readonly property real unit: Math.min(width, height)
    readonly property int haloWidth: Math.max(2, Math.round(unit * 0.03))
    readonly property int selectionWidth: Math.max(6, Math.round(unit * 0.085))
    readonly property int premoveWidth: Math.max(3, Math.round(unit * 0.045))
    readonly property int lastMoveWidth: Math.max(4, Math.round(unit * 0.056))
    // The last-move outline's keyline plus core.
    readonly property int lastMoveBand: haloWidth + lastMoveWidth
    // Coordinates hug the corner, as far from the piece art as they can get,
    // and step inside the last-move outline only while it is drawn, so the
    // outline never runs through a label.
    readonly property int coordinatePadding: (isLastMove ? lastMoveBand : haloWidth) +
        Math.max(1, Math.round(unit * 0.02))
    // The selection frame, the premove dashes and the capture wedges are
    // drawn over the corners, deeper than a label can step without going
    // under the piece art, and would leave only scraps of it ("ı", "ɐ"), so
    // the square shows no coordinates while one of them is drawn. They come
    // back with the square's rest.
    readonly property bool marksCoverCoordinates: showsSelectionMark || showsCaptureMark ||
        isPremoveSource || isPremoveDestination
    // 30 px (Theme.fontSmall) on a ~107 px live square; never below
    // `coordinateMinimumSize`. The live and Review boards set that to
    // Theme.fontSmall beside a landscape panel, so the smaller squares there
    // keep readable coordinates; elsewhere it stays 22 px, which a short
    // portrait window's small squares can still hold.
    property int coordinateMinimumSize: 22
    readonly property int coordinateFontSize: Math.max(coordinateMinimumSize, Math.round(unit * 0.28))
    // The source art already carries ~8% transparent padding.
    readonly property int pieceSize: Math.max(1, Math.round(unit * 0.9))

    color: baseColor

    // Last move: chessground's tint adapted to e-ink. A solid outline keeps the
    // square's own shade (no alpha blend, which dithers into mud): a paper
    // keyline on the edge, then the colored core, so the mark contrasts with
    // light squares through the core and with dark squares through the keyline.
    Loader {
        objectName: "lastMoveMark"
        anchors.fill: parent
        active: square.isLastMove
        sourceComponent: Rectangle {
            color: "transparent"
            border.width: square.haloWidth
            border.color: square.haloColor
            Rectangle {
                anchors.fill: parent
                anchors.margins: square.haloWidth
                color: "transparent"
                border.width: square.lastMoveWidth
                border.color: square.lastMoveSquareColor
            }
        }
    }

    // Check: a red disc behind the king (chessground's radial glow without the
    // gradient, which dithers on e-ink). The paper ring keeps it apart from a
    // dark square of similar lightness when the panel mutes the red.
    Rectangle {
        objectName: "checkMark"
        anchors.centerIn: parent
        width: Math.round(square.unit * 0.92)
        height: width
        radius: width / 2
        color: square.checkSquareColor
        border.width: square.haloWidth
        border.color: square.haloColor
        visible: square.isCheckSquare
    }

    // Each label is pulled toward its corner by about the line box's empty
    // space there (internal leading above, descent below), so the glyph
    // itself starts near one padding in, clear of the last-move outline.
    Text {
        objectName: "rankLabel"
        x: square.coordinatePadding
        y: Math.max(0, square.coordinatePadding - Math.round(square.coordinateFontSize * 0.22))
        text: square.rankLabel
        visible: text.length > 0 && !square.marksCoverCoordinates
        color: square.coordinateColor
        font.pixelSize: square.coordinateFontSize
        font.bold: true
    }

    Text {
        objectName: "fileLabel"
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: square.coordinatePadding
        anchors.bottomMargin: Math.max(0, square.coordinatePadding - Math.round(square.coordinateFontSize * 0.12))
        text: square.fileLabel
        visible: text.length > 0 && !square.marksCoverCoordinates
        color: square.coordinateColor
        font.pixelSize: square.coordinateFontSize
        font.bold: true
    }

    // Rasterized PNGs, not Unicode chess glyphs. The path is relative because
    // AppLoad namespaces each app's resources (confirmed on device per
    // scripts/build-rm.sh): a hardcoded "qrc:/assets/..." path would silently
    // fail to resolve, a relative one resolves against this file's own
    // (namespaced) URL.
    Image {
        objectName: "pieceImage"
        x: Math.round((square.width - width) / 2)
        y: Math.round((square.height - height) / 2)
        // Whole-pixel size equal to the decoded size: the 256 px source art is
        // downscaled once, smoothly, at decode time and then drawn 1:1, so
        // nearest sampling neither blurs nor drops rows on e-ink.
        width: square.pieceSize
        height: square.pieceSize
        fillMode: Image.PreserveAspectFit
        visible: square.pieceCode !== ""
        source: square.pieceCode !== ""
            ? "../assets/pieces/" + square.pieceSet + "/" + square.pieceCode + ".png"
            : ""
        smooth: false
        sourceSize.width: square.pieceSize
        sourceSize.height: square.pieceSize
    }

    // Legal target on an empty square: an ink dot ringed with the halo color so
    // it reads on both square shades.
    Rectangle {
        objectName: "moveDot"
        anchors.centerIn: parent
        width: Math.round(square.unit * 0.32)
        height: width
        radius: width / 2
        color: square.inkColor
        border.width: square.haloWidth
        border.color: square.haloColor
        visible: square.showsMoveDot
    }

    // Legal capture: wedges in the four corners keep the target piece clear.
    Loader {
        objectName: "captureMark"
        anchors.fill: parent
        active: square.showsCaptureMark
        sourceComponent: Item {
            clip: true
            Repeater {
                model: 4
                Rectangle {
                    required property int index
                    // A square rotated 45 degrees around the corner point shows
                    // a right triangle inside the clipped square.
                    readonly property int leg: Math.max(12, Math.round(square.unit * 0.27))
                    width: Math.round(leg * 1.4142)
                    height: width
                    x: (index % 2 === 0 ? 0 : square.width) - width / 2
                    y: (index < 2 ? 0 : square.height) - height / 2
                    rotation: 45
                    antialiasing: true
                    color: square.inkColor
                    border.width: square.haloWidth
                    border.color: square.haloColor
                }
            }
        }
    }

    // Selected piece: a heavy ink frame on the square edge with a halo line
    // inside it, the strongest mark on the board.
    Loader {
        objectName: "selectionMark"
        anchors.fill: parent
        active: square.showsSelectionMark
        sourceComponent: Rectangle {
            color: "transparent"
            border.width: square.selectionWidth
            border.color: square.inkColor
            Rectangle {
                anchors.fill: parent
                anchors.margins: square.selectionWidth
                color: "transparent"
                border.width: square.haloWidth
                border.color: square.haloColor
            }
        }
    }

    // Queued premove: a dashed frame on both its squares, read as "pending"
    // and kept lighter than the solid selection frame. Halo dashes are drawn
    // first so the ink corners stay solid where two dashes meet.
    Loader {
        objectName: "premoveMark"
        anchors.fill: parent
        active: square.isPremoveSource || square.isPremoveDestination
        sourceComponent: Item {
            readonly property int inset: Math.round(square.unit * 0.07)
            readonly property real side: square.unit - inset * 2
            readonly property real dash: side / 4.2
            readonly property real step: dash * 1.6
            Repeater {
                model: 24
                Rectangle {
                    required property int index
                    readonly property bool halo: index < 12
                    readonly property int edge: Math.floor((index % 12) / 3)
                    readonly property int slot: index % 3
                    readonly property int grow: halo ? square.haloWidth : 0
                    readonly property bool horizontal: edge < 2
                    readonly property real along: parent.inset + slot * parent.step
                    readonly property real across: edge % 2 === 0
                        ? parent.inset : square.unit - parent.inset - square.premoveWidth
                    x: (horizontal ? along : across) - grow
                    y: (horizontal ? across : along) - grow
                    width: (horizontal ? parent.dash : square.premoveWidth) + grow * 2
                    height: (horizontal ? square.premoveWidth : parent.dash) + grow * 2
                    color: halo ? square.haloColor : square.inkColor
                }
            }
        }
    }

    Rectangle {
        objectName: "refreshFlash"
        anchors.fill: parent
        color: square.refreshFlashColor
        visible: square.flashRefresh
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: square.fastRefresh
            ? EinkRefreshArea.Fast
            : EinkRefreshArea.Content
    }
}

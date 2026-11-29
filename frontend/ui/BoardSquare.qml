import QtQuick 2.5

// One board square: base color, settled-state fills, the piece, and the ink
// marks for interaction states. Live play, review/explore and the settings
// preview all render this same component.
//
// E-ink visual grammar (adapted from chessground's move-dest dots, occupied-
// destination corners, last-move tint and radial check):
// - Settled states refresh with Content and may use color: the last move tints
//   the square shade, and check puts a red disc behind the king.
// - Interaction states (selection, legal targets, premoves) refresh with Fast,
//   which cannot be trusted to render color, so they are ink-only marks with a
//   paper halo: a heavy frame for the selection, a dot on an empty target,
//   four corner wedges on a capture, and a dashed frame on both squares of a
//   queued premove. The marks cover a fraction of the square, so selecting a
//   piece repaints far fewer pixels than a full-square fill did, and the piece
//   keeps the contrast of its own square.
// - Every palette keeps the board light in both canvas modes, so the marks
//   stay dark ink with a paper halo in dark mode too.
// - Precedence when states overlap: check > selection/legal-destination >
//   last-move > base. The check disc paints over the last-move tint, and the
//   ink marks paint over both, so a selection or target is never hidden.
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
    // Empty means no label. The text takes the opposite square shade, pushed
    // further from the square's own shade so it stays legible on e-ink.
    property string rankLabel: ""
    property string fileLabel: ""
    property color lightSquareColor: "#ecdbbd"
    property color darkSquareColor: "#ad8763"
    property color checkSquareColor: "#cc4a3e"
    // Alpha sets the strength of the tint blended over the square shade, so a
    // last-move square keeps its light/dark identity and piece contrast. An
    // opaque color replaces the shade outright.
    property color lastMoveSquareColor: "#8c4f86ad"
    property color inkColor: "#191817"
    property color haloColor: "#fffdf7"
    // Legacy full-square fill colors. Selection and premoves are now drawn as
    // ink marks, so these are accepted for compatibility but no longer painted.
    property color highlightSquareColor: "#4f9d55"
    property color premoveSquareColor: "#c9a227"

    readonly property color baseColor: isLight ? lightSquareColor : darkSquareColor
    readonly property color coordinateColor: isLight
        ? Qt.darker(darkSquareColor, 1.3) : Qt.lighter(lightSquareColor, 1.12)
    readonly property color refreshFlashColor: darkMode ? "#fffdf7" : "#111111"
    readonly property bool fastRefresh: isHighlighted || isSelected ||
        isLegalDestination || isPremoveSource || isPremoveDestination ||
        flashRefresh
    readonly property bool showsSelectionMark: isSelected ||
        (isHighlighted && !isLegalDestination)
    readonly property bool showsMoveDot: isLegalDestination && pieceCode === ""
    readonly property bool showsCaptureMark: isLegalDestination && pieceCode !== ""

    // Mark geometry, rounded to whole device pixels so strokes stay sharp.
    readonly property real unit: Math.min(width, height)
    readonly property int haloWidth: Math.max(2, Math.round(unit * 0.03))
    readonly property int selectionWidth: Math.max(6, Math.round(unit * 0.085))
    readonly property int premoveWidth: Math.max(3, Math.round(unit * 0.045))
    readonly property int coordinatePadding: Math.max(3, Math.round(unit * 0.05))
    readonly property int coordinateFontSize: Math.max(22, Math.round(unit * 0.25))
    // The source art already carries ~8% transparent padding.
    readonly property int pieceSize: Math.max(1, Math.round(unit * 0.9))

    color: isLastMove ? Qt.tint(baseColor, lastMoveSquareColor) : baseColor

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

    Text {
        objectName: "rankLabel"
        x: square.coordinatePadding
        y: Math.max(0, square.coordinatePadding - Math.round(square.coordinateFontSize * 0.12))
        text: square.rankLabel
        visible: text.length > 0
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
        visible: text.length > 0
        color: square.coordinateColor
        font.pixelSize: square.coordinateFontSize
        font.bold: true
    }

    // Rasterized PNGs, not the earlier Unicode-glyph/ChessGlyphs.ttf approach.
    // Relative path for the same AppLoad
    // per-app-namespace reason as the old FontLoader source was (confirmed on
    // device per scripts/build-rm.sh): a hardcoded "qrc:/assets/..." path would
    // silently fail to resolve, a relative one resolves against this file's own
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
    // it reads on both square shades and in either canvas polarity.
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

import QtQuick 2.5

// Settings preview drawn with the gameplay board's own BoardSquare renderer.
// It shows a real opening rather than the start position, with the live
// board's in-square coordinates and marks, so a palette and piece set are
// judged on what a game actually looks like: the last move outlined (when
// that setting is on) and a selected knight with its targets (only the
// selection frame when minimal highlights are on).
// The preview is static, so its marks keep the Content waveform (fastMarks
// off) instead of the Fast one a live selection uses.
Item {
    id: preview
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property bool showCoordinates: false
    property bool highlightLastMove: false
    // The app default (backend/src/settings.rs): legal targets show.
    property bool minimalHighlights: false
    readonly property real boardSize: Math.floor(Math.max(0, Math.min(preview.width, preview.height)) / 8) * 8

    // 1.e4 e5 2.Nf3 Nc6, white to move. The last move b8-c6 spans a dark and a
    // light square, so its outline is judged against both square colors.
    readonly property var position: [
        "bR", "",   "bB", "bQ", "bK", "bB", "bN", "bR",
        "bP", "bP", "bP", "bP", "",   "bP", "bP", "bP",
        "",   "",   "bN", "",   "",   "",   "",   "",
        "",   "",   "",   "",   "bP", "",   "",   "",
        "",   "",   "",   "",   "wP", "",   "",   "",
        "",   "",   "",   "",   "",   "wN", "",   "",
        "wP", "wP", "wP", "wP", "",   "wP", "wP", "wP",
        "wR", "wN", "wB", "wQ", "wK", "wB", "",   "wR"
    ]
    readonly property var lastMoveIndexes: [1, 18]
    // Nf3 selected: quiet targets g5, d4, h4, g1 and the capture on e5.
    readonly property int selectedIndex: 45
    readonly property var destinationIndexes: [30, 28, 35, 39, 62]
    readonly property var files: ["a", "b", "c", "d", "e", "f", "g", "h"]

    BoardStyle {
        id: boardStyle
        darkMode: preview.darkMode
        boardTheme: preview.boardTheme
        pieceSet: preview.pieceSet
    }

    function pieceCodeAt(index) {
        return preview.position[index] || ""
    }

    function isLastMoveAt(index) {
        return preview.highlightLastMove && preview.lastMoveIndexes.indexOf(index) !== -1
    }

    function isDestinationAt(index) {
        return !preview.minimalHighlights && preview.destinationIndexes.indexOf(index) !== -1
    }

    Grid {
        objectName: "previewSquares"
        x: Math.round((preview.width - preview.boardSize) / 2)
        y: Math.round((preview.height - preview.boardSize) / 2)
        width: preview.boardSize
        height: preview.boardSize
        columns: 8
        rows: 8

        Repeater {
            model: 64

            BoardSquare {
                required property int index
                readonly property int fileIdx: index % 8
                readonly property int rankIdx: Math.floor(index / 8)
                width: preview.boardSize / 8
                height: preview.boardSize / 8
                squareName: preview.files[fileIdx] + (8 - rankIdx)
                isLight: (fileIdx + rankIdx) % 2 === 0
                darkMode: preview.darkMode
                fastMarks: false
                lightSquareColor: boardStyle.lightSquare
                darkSquareColor: boardStyle.darkSquare
                checkSquareColor: boardStyle.checkSquare
                lastMoveSquareColor: boardStyle.lastMoveSquare
                inkColor: boardStyle.ink
                pieceSet: preview.pieceSet
                pieceCode: preview.pieceCodeAt(index)
                rankLabel: preview.showCoordinates && fileIdx === 0 ? String(8 - rankIdx) : ""
                fileLabel: preview.showCoordinates && rankIdx === 7 ? preview.files[fileIdx] : ""
                isLastMove: preview.isLastMoveAt(index)
                isSelected: index === preview.selectedIndex
                isLegalDestination: preview.isDestinationAt(index)
                isHighlighted: isSelected || isLegalDestination
            }
        }
    }
}

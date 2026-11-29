import QtQuick 2.5

// Settings preview drawn with the gameplay board's own BoardSquare renderer.
// It shows a real opening rather than the start position, with the live
// board's coordinate placement and last-move marks when those settings are on,
// so a palette and piece set are judged on what a game actually looks like.
// Selection and legal-move marks are left out: BoardSquare gives them the Fast
// waveform, which would redraw this static colored preview in low fidelity.
Item {
    id: preview
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property bool showCoordinates: false
    property bool highlightLastMove: false
    // Rank column on the left and file row below, as on BoardScreen. The block
    // keeps one footprint so toggling coordinates never moves the layout.
    readonly property real coordinateSize: preview.showCoordinates ? theme.fontSmall + theme.spacingXs : 0
    readonly property real boardSize: Math.max(0, Math.min(preview.width, preview.height) - preview.coordinateSize)
    readonly property real blockSize: preview.boardSize + preview.coordinateSize

    // 1.e4 e5 2.Nf3 Nc6, white to move. The last move b8-c6 spans a dark and a
    // light square, so its marking is judged against both square colors.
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

    Theme { id: theme; darkMode: preview.darkMode }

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

    Item {
        id: block
        x: (preview.width - preview.blockSize) / 2
        y: (preview.height - preview.blockSize) / 2
        width: preview.blockSize
        height: preview.blockSize

        Column {
            objectName: "previewRankLabels"
            x: 0
            y: 0
            width: theme.fontSmall
            visible: preview.showCoordinates

            Repeater {
                model: 8
                Text {
                    required property int index
                    width: parent.width
                    height: preview.boardSize / 8
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: 8 - index
                    font.pixelSize: theme.fontSmall
                    color: theme.text
                }
            }
        }

        Grid {
            objectName: "previewSquares"
            x: preview.coordinateSize
            y: 0
            width: preview.boardSize
            height: preview.boardSize
            columns: 8
            rows: 8

            Repeater {
                model: 64

                BoardSquare {
                    required property int index
                    width: preview.boardSize / 8
                    height: preview.boardSize / 8
                    isLight: (index % 8 + Math.floor(index / 8)) % 2 === 0
                    darkMode: preview.darkMode
                    lightSquareColor: boardStyle.lightSquare
                    darkSquareColor: boardStyle.darkSquare
                    checkSquareColor: boardStyle.checkSquare
                    highlightSquareColor: boardStyle.highlightSquare
                    lastMoveSquareColor: boardStyle.lastMoveSquare
                    premoveSquareColor: boardStyle.premoveSquare
                    inkColor: boardStyle.ink
                    pieceSet: preview.pieceSet
                    pieceCode: preview.pieceCodeAt(index)
                    isLastMove: preview.isLastMoveAt(index)
                }
            }
        }

        Row {
            objectName: "previewFileLabels"
            x: preview.coordinateSize
            y: preview.boardSize
            width: preview.boardSize
            height: preview.coordinateSize
            visible: preview.showCoordinates

            Repeater {
                model: ["a", "b", "c", "d", "e", "f", "g", "h"]
                Text {
                    required property string modelData
                    width: preview.boardSize / 8
                    height: parent.height
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: modelData
                    font.pixelSize: theme.fontSmall
                    color: theme.text
                }
            }
        }
    }
}

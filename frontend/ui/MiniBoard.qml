import QtQuick 2.5

// A static board thumbnail for Home's ongoing-game rows, after lichess
// mobile's game previews: the account's side at the bottom, the last move
// outlined, no coordinates and no interaction.
//
// It is a picture, not a board: one paper-colored field, the 32 dark squares
// and a piece image per occupied square. A full BoardSquare per square would
// build its ~10 mark and label items 64 times in every row, and none of them
// can apply to a position that cannot be touched. Colors and pieces still come
// from BoardStyle and the shared piece PNGs, so the thumbnail follows Settings.
Item {
    id: miniBoard
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    // A FEN or just its placement field (what Lichess sends for nowPlaying).
    property string fen: ""
    // Lichess's lastMove keys, e.g. "e2e4"; only the two squares are used.
    property string lastMove: ""
    // "black" draws Black at the bottom; anything else is White's view.
    property string orientation: "white"
    property bool highlightLastMove: true
    // False leaves the squares and pieces unbuilt (Home's rows on pages not
    // shown yet, see HomeScreen.boardsByPage). The thumbnail keeps its size
    // and its validity, so its row lays out as it will once they are built.
    property bool drawn: true

    // 64 piece codes from a8 to h1 ("wK", "bP": the PNG names; "" for
    // empty), or null when the placement cannot be drawn.
    readonly property var squares: miniBoard.parsePlacement(miniBoard.fen)
    readonly property bool valid: miniBoard.squares !== null
    readonly property bool flipped: miniBoard.orientation === "black"
    // Whole-pixel squares keep every edge on the device grid.
    readonly property int squareSize: Math.max(1, Math.floor(Math.min(width, height) / 8))
    readonly property int boardSize: miniBoard.squareSize * 8
    readonly property var pieces: {
        var placed = []
        if (!miniBoard.valid || !miniBoard.drawn) return placed
        for (var index = 0; index < 64; ++index) {
            if (miniBoard.squares[index]) placed.push({index: index, code: miniBoard.squares[index]})
        }
        return placed
    }
    readonly property var lastMoveIndexes: miniBoard.highlightLastMove && miniBoard.valid && miniBoard.drawn
        ? miniBoard.moveSquares(miniBoard.lastMove) : []
    // Source art carries ~8% transparent padding, as on the live board.
    readonly property int pieceSize: Math.max(1, Math.round(miniBoard.squareSize * 0.94))
    readonly property int outlineWidth: Math.max(2, Math.round(miniBoard.squareSize * 0.12))

    implicitWidth: theme.homeMiniBoardSize
    implicitHeight: theme.homeMiniBoardSize

    Theme { id: theme; darkMode: miniBoard.darkMode }
    BoardStyle {
        id: boardStyle
        darkMode: miniBoard.darkMode
        boardTheme: miniBoard.boardTheme
        pieceSet: miniBoard.pieceSet
    }

    function parsePlacement(value) {
        if (typeof value !== "string" || value.length === 0) return null
        var field = value.trim().split(/\s+/)[0].split("[")[0].replace(/~/g, "")
        var ranks = field.split("/")
        if (ranks.length < 8) return null
        var codes = []
        for (var rank = 0; rank < 8; ++rank) {
            var files = 0
            for (var i = 0; i < ranks[rank].length; ++i) {
                var symbol = ranks[rank][i]
                if (symbol >= "1" && symbol <= "8") {
                    for (var gap = Number(symbol); gap > 0; --gap) codes.push("")
                    files += Number(symbol)
                } else if ("pnbrqkPNBRQK".indexOf(symbol) !== -1) {
                    codes.push((symbol === symbol.toUpperCase() ? "w" : "b") + symbol.toUpperCase())
                    files += 1
                } else {
                    return null
                }
            }
            if (files !== 8) return null
        }
        return codes
    }

    // Board indexes (a8 = 0, h1 = 63) of a move's origin and destination.
    function moveSquares(keys) {
        if (typeof keys !== "string" || !/^[a-h][1-8][a-h][1-8]/.test(keys)) return []
        return [0, 2].map(function(offset) {
            var file = keys.charCodeAt(offset) - 97
            var rank = Number(keys[offset + 1])
            return (8 - rank) * 8 + file
        })
    }

    // Display cell of a board index; a 180-degree turn keeps square colors.
    function cellOf(index) {
        return miniBoard.flipped ? 63 - index : index
    }

    Item {
        id: board
        objectName: "miniBoardSquares"
        visible: miniBoard.valid && miniBoard.drawn
        x: Math.round((miniBoard.width - miniBoard.boardSize) / 2)
        y: Math.round((miniBoard.height - miniBoard.boardSize) / 2)
        width: miniBoard.boardSize
        height: miniBoard.boardSize

        Rectangle {
            anchors.fill: parent
            color: boardStyle.lightSquare
        }

        Repeater {
            model: miniBoard.drawn ? 32 : 0
            Rectangle {
                required property int index
                readonly property int row: Math.floor(index / 4)
                objectName: "miniBoardDarkSquare"
                x: ((index % 4) * 2 + (row % 2 === 0 ? 1 : 0)) * miniBoard.squareSize
                y: row * miniBoard.squareSize
                width: miniBoard.squareSize
                height: miniBoard.squareSize
                color: boardStyle.darkSquare
            }
        }

        // Under the pieces: the outline frames the square and the piece stays whole.
        Repeater {
            model: miniBoard.lastMoveIndexes
            Rectangle {
                required property int modelData
                objectName: "miniBoardLastMove"
                readonly property int cell: miniBoard.cellOf(modelData)
                x: (cell % 8) * miniBoard.squareSize
                y: Math.floor(cell / 8) * miniBoard.squareSize
                width: miniBoard.squareSize
                height: miniBoard.squareSize
                color: "transparent"
                border.width: miniBoard.outlineWidth
                border.color: boardStyle.ink
            }
        }

        Repeater {
            model: miniBoard.pieces
            Image {
                required property var modelData
                objectName: "miniBoardPiece"
                readonly property int cell: miniBoard.cellOf(modelData.index)
                readonly property string code: modelData.code
                x: (cell % 8) * miniBoard.squareSize + Math.round((miniBoard.squareSize - width) / 2)
                y: Math.floor(cell / 8) * miniBoard.squareSize + Math.round((miniBoard.squareSize - height) / 2)
                width: miniBoard.pieceSize
                height: miniBoard.pieceSize
                // Decoded once at the drawn size, then drawn 1:1 (see BoardSquare).
                source: "../assets/pieces/" + miniBoard.pieceSet + "/" + code + ".png"
                fillMode: Image.PreserveAspectFit
                smooth: false
                sourceSize.width: miniBoard.pieceSize
                sourceSize.height: miniBoard.pieceSize
            }
        }

        // One rule around the edge separates the light squares from a light card.
        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: theme.hairlineWidth
            border.color: boardStyle.ink
        }
    }

    // Settled colored content, like the live board's squares at rest.
    EinkRefreshArea {
        anchors.fill: board
        displayMethod: EinkRefreshArea.Content
    }
}

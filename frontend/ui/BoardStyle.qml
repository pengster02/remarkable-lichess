import QtQuick 2.5

// Board palettes and piece sets, shared by every board (see BoardSquare.qml
// for how each color is used). IDs are validated again in
// backend/src/settings.rs.
//
// Tuned for E Ink Gallery 3, which mutes saturation and compresses contrast
// with a warm cast, so lightness carries the board and hue only flavors it:
// - The two shades stay at least 3:1 apart (WCAG non-text contrast) in both
//   canvas modes: light squares near L* 90 and dark squares near L* 52.
// - Dark squares stay light enough for black pieces (and the black coordinates
//   drawn on them) to keep at least 4.5:1, and white pieces keep about 4:1 on
//   them. Light squares stay below the paper canvas (L* 95) so the board edge
//   stays defined.
// - Those two floors leave little room, so dark mode dims the board only
//   slightly (about 3 L* on the light shade, 2 on the dark one): the board
//   stays light, and the ink marks stay dark, in both modes.
// - Saturation stays modest (C* under ~30) because the panel cannot show more
//   and strong fills ghost when they change.
// - The last move is an outline, not a fill, in a deep hue that contrasts with
//   each palette (slate on brown and mono, bronze on blue and green).
QtObject {
    id: boardStyle
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"

    readonly property var boardOptions: [
        {id: "brown", label: "Brown"},
        {id: "blue", label: "Blue"},
        {id: "green", label: "Green"},
        {id: "mono", label: "Mono"}
    ]
    readonly property var pieceOptions: [
        {id: "cburnett", label: "Cburnett"},
        {id: "merida", label: "Merida"},
        {id: "chessnut", label: "Chessnut"}
    ]

    function optionLabel(options, id) {
        for (var i = 0; i < options.length; i++) {
            if (options[i].id === id) return options[i].label
        }
        return options[0].label
    }

    function boardLabel() {
        return boardStyle.optionLabel(boardStyle.boardOptions, boardStyle.boardTheme)
    }

    function pieceLabel() {
        return boardStyle.optionLabel(boardStyle.pieceOptions, boardStyle.pieceSet)
    }

    // Paper mode: L* 90.5 / 53, 3.2:1 apart. Dark mode: L* 87.5 / 51, 3.1:1.
    readonly property color lightSquare: {
        if (boardStyle.boardTheme === "blue")
            return boardStyle.darkMode ? "#d5dde0" : "#dde5e8"
        if (boardStyle.boardTheme === "green")
            return boardStyle.darkMode ? "#d9dec7" : "#e1e6cf"
        if (boardStyle.boardTheme === "mono")
            return boardStyle.darkMode ? "#dcdbd6" : "#e5e4df"
        return boardStyle.darkMode ? "#ead9bb" : "#f3e2c4"
    }

    readonly property color darkSquare: {
        if (boardStyle.boardTheme === "blue")
            return boardStyle.darkMode ? "#647d8c" : "#698291"
        if (boardStyle.boardTheme === "green")
            return boardStyle.darkMode ? "#698151" : "#6e8656"
        if (boardStyle.boardTheme === "mono")
            return boardStyle.darkMode ? "#7b7975" : "#807e7a"
        return boardStyle.darkMode ? "#97724f" : "#9c7754"
    }

    readonly property color checkSquare: boardStyle.darkMode ? "#c4574a" : "#cc4a3e"

    // Core of the last-move outline (opaque; BoardSquare frames it with a
    // paper keyline). L* ~38-40: over 4.5:1 on the light shade, and far enough
    // from the ink (2.5:1) that it never reads as a selection frame.
    readonly property color lastMoveSquare: {
        if (boardStyle.boardTheme === "blue" || boardStyle.boardTheme === "green")
            return "#7c5729"
        return "#265f7d"
    }

    // Marks sit on the board, not the canvas, and every board stays light in
    // dark mode, so the ink is dark in both modes.
    readonly property color ink: "#191817"
}

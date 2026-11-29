import QtQuick 2.5

// Board palettes and piece sets, shared by every board (see BoardSquare.qml
// for how each color is used). IDs are validated again in
// backend/src/settings.rs.
//
// Tuned for E Ink Gallery 3, which mutes saturation and compresses contrast
// with a warm cast:
// - Dark squares are mid-tones (CIE L* ~58-64 in paper mode), not deep browns,
//   so black pieces keep ~6:1 contrast against them while white pieces still
//   separate by their black outlines. Light squares sit near L* 88-90, keeping
//   about 26-30 L* between the shades and a visible edge against the paper
//   canvas (L* 95).
// - Dark mode dims both shades (light L* ~72, dark L* ~50) and keeps black
//   pieces at better than 4.5:1 against the dark shade.
// - Saturation stays modest (C* under ~30) because the panel cannot show more
//   and strong fills ghost when they change.
// - The last-move tint uses a hue that contrasts with each palette (slate on
//   brown and mono, ochre on blue and green) and is blended over the shade.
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

    readonly property color lightSquare: {
        if (boardStyle.boardTheme === "blue")
            return boardStyle.darkMode ? "#adbac0" : "#d9e1e4"
        if (boardStyle.boardTheme === "green")
            return boardStyle.darkMode ? "#b5bda1" : "#dfe4cd"
        if (boardStyle.boardTheme === "mono")
            return boardStyle.darkMode ? "#bbb9b3" : "#e3e2dd"
        return boardStyle.darkMode ? "#c2b192" : "#ecdbbd"
    }

    readonly property color darkSquare: {
        if (boardStyle.boardTheme === "blue")
            return boardStyle.darkMode ? "#688091" : "#829cab"
        if (boardStyle.boardTheme === "green")
            return boardStyle.darkMode ? "#718559" : "#88a06e"
        if (boardStyle.boardTheme === "mono")
            return boardStyle.darkMode ? "#7d7b76" : "#9c9a95"
        return boardStyle.darkMode ? "#8a755d" : "#ad8763"
    }

    readonly property color checkSquare: boardStyle.darkMode ? "#c4574a" : "#cc4a3e"

    // #AARRGGBB: the alpha is the blend strength over the square shade.
    readonly property color lastMoveSquare: {
        if (boardStyle.boardTheme === "blue" || boardStyle.boardTheme === "green")
            return boardStyle.darkMode ? "#80c9a227" : "#80d0a02c"
        return boardStyle.darkMode ? "#a65f8fb3" : "#994f86ad"
    }

    // Selection, legal targets and premoves are ink marks (BoardSquare.qml);
    // these former fill colors stay only so existing bindings keep working.
    readonly property color highlightSquare: boardStyle.darkMode ? "#66946a" : "#4f9d55"
    readonly property color premoveSquare: boardStyle.darkMode ? "#a48d43" : "#c9a227"
    // Marks sit on the board, not the canvas, and every board stays light in
    // dark mode, so the ink is dark in both modes.
    readonly property color ink: "#191817"
}

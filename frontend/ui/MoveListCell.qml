import QtQuick 2.5

// One ply of score-sheet notation. The SAN stays in body ink and the Lichess
// annotation glyph (?!, ?, ??) carries the judgment in its own weight and hue,
// as in Lichess's move list: tinting the whole move made inaccuracies gray and
// harder to read. The displayed move gets a heavy outline and bold type rather
// than a fill, so stepping through a game does not drag a flat block across
// the panel (fills ghost and repaint the whole cell on every step).
Rectangle {
    id: moveCell
    property bool darkMode: false
    property var moveData: null
    property int currentIndex: 0
    property bool selectionEnabled: true
    // Moves after the current one show in muted ink: the steps Next would
    // walk through again (Review's Explore line after Previous).
    property bool muteAhead: false
    property string mouseObjectName: ""
    // Shown in an empty cell, e.g. "…" before Black's first move when a line
    // starts with Black to move (Lichess and printed notation do the same).
    property string placeholder: ""
    signal selected(int fenIndex)

    Theme { id: theme; darkMode: moveCell.darkMode }

    readonly property bool hasMove: moveData !== null && moveData !== undefined
    readonly property bool isCurrent: hasMove && moveData.fenIndex === currentIndex
    readonly property bool ahead: muteAhead && hasMove && moveData.fenIndex > currentIndex
    readonly property bool hasClock: hasMove && !!moveData.clockLabel && moveData.clockLabel.length > 0
    // Wide cells (single-column sheets) keep the clock on the move's line like
    // a paper time column; narrow cells stack it under the move.
    readonly property bool inlineClock: width >= theme.touchTarget * 3
    readonly property int sanPixelSize: width < theme.touchTarget * 2.5 ? theme.fontLabel : theme.fontBody
    // Narrow score-sheet cells keep their room for long moves like exd8=Q+?!.
    readonly property int sideMargin: inlineClock ? theme.spacingXs : theme.currentMoveBorder * 2
    readonly property string baseSan: !hasMove ? ""
        : (moveData.baseSan !== undefined ? moveData.baseSan : moveData.san)
    readonly property string glyph: hasMove && moveData.baseSan !== undefined ? (moveData.glyph || "") : ""

    radius: theme.compactControlRadius
    color: moveCellMouse.pressed ? theme.text : "transparent"
    border.width: isCurrent && !moveCellMouse.pressed ? theme.currentMoveBorder : 0
    border.color: theme.text

    function judgmentColor(judgment) {
        if (judgment === "Blunder") return theme.judgmentBlunder
        if (judgment === "Mistake") return theme.judgmentMistake
        if (judgment === "Inaccuracy") return theme.judgmentInaccuracy
        return theme.text
    }

    function escaped(text) {
        return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    }

    readonly property color inkColor: moveCellMouse.pressed ? theme.background
        : ahead ? theme.textMuted : theme.text
    readonly property color glyphColor: moveCellMouse.pressed
        ? theme.background
        : judgmentColor(hasMove ? moveData.judgment : null)

    Text {
        id: sanText
        objectName: "moveSanText"
        anchors.left: parent.left
        anchors.leftMargin: moveCell.sideMargin
        anchors.right: moveCell.inlineClock && clockText.visible ? clockText.left : parent.right
        anchors.rightMargin: moveCell.sideMargin
        y: moveCell.inlineClock || !clockText.visible
            ? (parent.height - height) / 2
            : (parent.height - height - clockText.height) / 2
        height: Math.ceil(moveCell.sanPixelSize * 1.25)
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.StyledText
        text: !moveCell.hasMove ? moveCell.escaped(moveCell.placeholder) : moveCell.escaped(moveCell.baseSan) +
            (moveCell.glyph.length > 0
                ? "<b><font color=\"" + moveCell.glyphColor + "\">" + moveCell.escaped(moveCell.glyph) + "</font></b>"
                : "")
        font.family: theme.fontFamily
        font.pixelSize: moveCell.sanPixelSize
        font.bold: moveCell.isCurrent
        // Rare long moves (Nbxd7+??) shrink instead of eliding the glyph away.
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: theme.fontSmall
        elide: Text.ElideRight
        color: moveCell.hasMove ? moveCell.inkColor : theme.textMuted
    }

    Text {
        id: clockText
        objectName: "moveClockText"
        visible: moveCell.hasClock
        anchors.right: moveCell.inlineClock ? parent.right : undefined
        anchors.rightMargin: moveCell.sideMargin
        anchors.left: moveCell.inlineClock ? undefined : parent.left
        anchors.leftMargin: moveCell.sideMargin
        y: moveCell.inlineClock
            ? sanText.y + sanText.baselineOffset - baselineOffset
            : sanText.y + sanText.height
        text: moveCell.hasClock ? moveCell.moveData.clockLabel : ""
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: moveCellMouse.pressed
            ? theme.background
            : (moveCell.isCurrent ? theme.text : theme.textMuted)
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: moveCellMouse.pressed
            ? EinkRefreshArea.Fast
            : EinkRefreshArea.UI
    }

    MouseArea {
        id: moveCellMouse
        objectName: moveCell.mouseObjectName
        anchors.fill: parent
        enabled: moveCell.selectionEnabled && moveCell.hasMove
        onClicked: moveCell.selected(moveCell.moveData.fenIndex)
    }
}

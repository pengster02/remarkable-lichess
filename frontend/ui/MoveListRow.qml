import QtQuick 2.9

// A score-sheet line: move number, White's move, Black's move (the column
// layout of Lichess's move list and of a paper score sheet). Rows stay one
// touch target tall with or without clocks -- a clock sits beside or under the
// move inside the cell -- so timed games page as densely as untimed ones.
Item {
    id: moveRow
    property bool darkMode: false
    property int moveNumber: 1
    property var whiteMove: null
    property var blackMove: null
    property int currentIndex: 0
    property bool selectionEnabled: true
    property bool muteAhead: false
    signal moveSelected(int fenIndex)

    Theme { id: theme; darkMode: moveRow.darkMode }

    readonly property bool hasClock:
        (whiteMove && whiteMove.clockLabel && whiteMove.clockLabel.length > 0) ||
        (blackMove && blackMove.clockLabel && blackMove.clockLabel.length > 0)
    // Full-width rows keep the touch-target number column; half-width sheet
    // columns narrow it so both moves keep room for their glyphs.
    readonly property int numberColumnWidth: Math.min(theme.touchTarget, Math.round(width * 0.165))
    // Narrow rows rely on the cells' own margins for separation.
    readonly property int columnSpacing: width < theme.touchTarget * 6 ? 0 : theme.spacingXs

    height: theme.touchTarget

    Row {
        id: columns
        anchors.fill: parent
        // Keeps the displayed move's outline off a card frame or column rule.
        anchors.rightMargin: moveRow.columnSpacing > 0 ? theme.spacingXs : theme.spacingXs / 2
        spacing: moveRow.columnSpacing

        Text {
            id: moveNumberLabel
            objectName: "moveNumberLabel"
            width: moveRow.numberColumnWidth
            height: parent.height
            text: moveRow.moveNumber + "."
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            font.bold: true
            horizontalAlignment: Text.AlignRight
            rightPadding: theme.spacingXs / 2
            verticalAlignment: Text.AlignVCenter
            color: theme.textMuted
        }

        MoveListCell {
            objectName: "whiteMoveCell"
            mouseObjectName: "whiteMoveMouseArea"
            width: (columns.width - moveRow.numberColumnWidth - columns.spacing * 2) / 2
            height: columns.height
            darkMode: moveRow.darkMode
            moveData: moveRow.whiteMove
            // A Black-first sheet starts "17. … e5", as on lichess.
            placeholder: !moveRow.whiteMove && moveRow.blackMove ? "…" : ""
            currentIndex: moveRow.currentIndex
            selectionEnabled: moveRow.selectionEnabled
            muteAhead: moveRow.muteAhead
            onSelected: (fenIndex) => moveRow.moveSelected(fenIndex)
        }

        MoveListCell {
            objectName: "blackMoveCell"
            mouseObjectName: "blackMoveMouseArea"
            width: (columns.width - moveRow.numberColumnWidth - columns.spacing * 2) / 2
            height: columns.height
            darkMode: moveRow.darkMode
            moveData: moveRow.blackMove
            currentIndex: moveRow.currentIndex
            selectionEnabled: moveRow.selectionEnabled
            muteAhead: moveRow.muteAhead
            onSelected: (fenIndex) => moveRow.moveSelected(fenIndex)
        }
    }

    Rectangle {
        objectName: "moveRowRule"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: theme.divider
    }
}

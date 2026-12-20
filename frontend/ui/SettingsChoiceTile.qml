import QtQuick 2.5

// One option of a pick-one appearance setting. It shows a real sample (board
// squares or pieces drawn by BoardSquare) next to its name, the way
// lichess-org/mobile's board and piece pickers show thumbnails rather than
// words. The selected option gets a heavy ink outline, a filled radio dot, and
// a bold label. A full accent fill would cost a large colored refresh on every
// change and ghost on e-ink. An outline and weight read in grayscale.
Rectangle {
    id: tile
    property bool darkMode: false
    property string label: ""
    property bool selected: false
    // Sample above the label (narrow tiles in a row) or beside it (list rows).
    property bool vertical: false
    property real sampleWidth: 0
    property real sampleHeight: 0
    default property alias sample: sampleHost.data
    readonly property bool pressed: tileMouse.pressed
    readonly property real padding: theme.settingsChoicePadding
    // The narrowest vertical tile that shows its sample and its whole label
    // with the radio. Measured bold, as a selected tile draws it, so choosing
    // an option never changes how many tiles share a row.
    readonly property real verticalMinWidth: tile.padding * 2 + Math.max(tile.sampleWidth,
        radio.width + labelRow.spacing + Math.ceil(boldLabelMetrics.advanceWidth))
    signal clicked

    Theme { id: theme; darkMode: tile.darkMode }

    TextMetrics {
        id: boldLabelMetrics
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        font.bold: true
        text: tile.label
    }

    height: tile.vertical
        ? tile.padding * 2 + tile.sampleHeight + theme.spacingXs + labelRow.height
        : Math.max(theme.touchTarget, tile.sampleHeight + tile.padding * 2)
    radius: theme.compactControlRadius
    color: tile.pressed ? theme.text : theme.buttonBackground
    border.width: tile.selected ? theme.settingsSelectedBorder : 1
    border.color: tile.selected || tile.pressed ? theme.text : theme.buttonBorder

    Item {
        id: sampleHost
        objectName: "settingsChoiceSample"
        x: tile.vertical ? (tile.width - width) / 2 : tile.padding
        y: tile.vertical ? tile.padding : (tile.height - height) / 2
        width: tile.sampleWidth
        height: tile.sampleHeight
    }

    Row {
        id: labelRow
        readonly property real labelSpace: tile.vertical
            ? tile.width - tile.padding * 2
            : tile.width - sampleHost.x - sampleHost.width - theme.spacingSmall - tile.padding
        x: tile.vertical
            ? (tile.width - width) / 2
            : sampleHost.x + sampleHost.width + theme.spacingSmall
        y: tile.vertical
            ? sampleHost.y + sampleHost.height + theme.spacingXs
            : (tile.height - height) / 2
        height: Math.max(radio.height, labelText.implicitHeight)
        spacing: theme.spacingXs
        layoutDirection: tile.vertical ? Qt.LeftToRight : Qt.RightToLeft
        width: tile.vertical
            ? Math.min(labelSpace, radio.width + spacing + labelText.implicitWidth)
            : labelSpace

        // Drawn, not a glyph: the tablet's system font may lack check marks.
        Rectangle {
            id: radio
            objectName: "settingsChoiceRadio"
            anchors.verticalCenter: parent.verticalCenter
            width: theme.settingsRadioSize
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 3
            border.color: tile.pressed ? theme.background : theme.text

            Rectangle {
                objectName: "settingsChoiceRadioDot"
                anchors.centerIn: parent
                width: parent.width - 16
                height: width
                radius: width / 2
                visible: tile.selected
                color: tile.pressed ? theme.background : theme.text
            }
        }

        Text {
            id: labelText
            objectName: "settingsChoiceLabel"
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, labelRow.width - radio.width - labelRow.spacing)
            text: tile.label
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: tile.selected
            elide: Text.ElideRight
            horizontalAlignment: tile.vertical ? Text.AlignHCenter : Text.AlignLeft
            color: tile.pressed ? theme.background : theme.text
        }
    }

    MouseArea {
        id: tileMouse
        anchors.fill: parent
        // What a tap here shows, so a double tap chooses once (DoubleTapGuard).
        readonly property bool shownState: tile.selected
        onClicked: tile.clicked()
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: tile.pressed
            ? EinkRefreshArea.Fast
            : EinkRefreshArea.UI
    }
}

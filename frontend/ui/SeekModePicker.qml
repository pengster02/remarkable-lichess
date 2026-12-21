import QtQuick 2.5

// The four ways to start a game, as one segmented block wrapped onto two
// rows. Lichess web opens each as its own dialog and the mobile app as its own
// screen; on one e-ink page, tabs keep every way one tap away while each
// form fits without paging. A single row could not fit full labels, and
// abbreviations ("Quick", "Link") read as different features.
Rectangle {
    id: picker
    property bool darkMode: false
    // [{id, label}]
    property var options: []
    property string value: ""
    property int columns: 2
    signal selected(string value)

    Theme { id: theme; darkMode: picker.darkMode }

    readonly property int rows: Math.ceil(options.length / Math.max(1, columns))
    width: parent ? parent.width : implicitWidth
    height: rows * theme.touchTarget
    radius: theme.compactControlRadius
    color: theme.buttonBackground
    border.width: 1
    border.color: theme.buttonBorder

    // Hairlines between cells keep the block reading as one control rather
    // than four separate buttons.
    Repeater {
        model: picker.columns - 1
        Rectangle {
            required property int index
            x: (index + 1) * picker.width / picker.columns
            y: theme.spacingXs
            width: 1
            height: picker.height - theme.spacingXs * 2
            color: theme.divider
        }
    }

    Repeater {
        model: picker.rows - 1
        Rectangle {
            required property int index
            x: theme.spacingXs
            y: (index + 1) * theme.touchTarget
            width: picker.width - theme.spacingXs * 2
            height: 1
            color: theme.divider
        }
    }

    Grid {
        anchors.fill: parent
        columns: picker.columns

        Repeater {
            model: picker.options

            Item {
                id: cell
                required property var modelData
                readonly property bool current: picker.value === modelData.id
                objectName: "seekMode_" + modelData.id
                width: picker.width / picker.columns
                height: theme.touchTarget

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: theme.compactControlRadius - 4
                    color: cell.current ? theme.accentBackground : "transparent"
                    // The fill alone is 2.2:1 on a dark card: the edge marks
                    // the choice there (on paper it is the fill's own colour).
                    border.width: cell.current ? 2 : 0
                    border.color: theme.accentEdge
                }

                Text {
                    anchors.fill: parent
                    anchors.leftMargin: theme.spacingXs
                    anchors.rightMargin: theme.spacingXs
                    text: cell.modelData.label
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    font.bold: cell.current
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    color: cell.current ? theme.accentText : theme.text
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: picker.selected(cell.modelData.id)
                }
            }
        }
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: EinkRefreshArea.UI
    }
}

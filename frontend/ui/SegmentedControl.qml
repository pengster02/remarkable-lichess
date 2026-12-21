import QtQuick 2.5

// One choice out of a few. The selected segment is a solid accent tab; the
// others are plain labels separated by hairline dividers, so unselected
// options still read as separate tap targets (without dividers, "White Black"
// read as one line of text). A divider is hidden beside the selected tab.
Rectangle {
    id: segmentedControl
    property bool darkMode: false
    property var options: []
    property string value: ""
    signal selected(string value)
    // Any segment held down: refresh fast so the inversion keeps up.
    property bool pressing: false

    readonly property int selectedIndex: {
        for (var i = 0; i < options.length; ++i) {
            if (options[i].id === value) return i
        }
        return -1
    }

    Theme { id: theme; darkMode: segmentedControl.darkMode }

    width: parent ? parent.width : implicitWidth
    height: theme.touchTarget
    radius: theme.compactControlRadius
    color: theme.buttonBackground
    border.width: theme.controlBorderWidth
    border.color: theme.buttonBorder

    Row {
        anchors.fill: parent

        Repeater {
            model: segmentedControl.options

            Item {
                id: segment
                required property var modelData
                required property int index
                readonly property bool isSelected: segmentedControl.value === segment.modelData.id
                width: segmentedControl.width / segmentedControl.options.length
                height: segmentedControl.height

                Rectangle {
                    objectName: "segmentDivider"
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: theme.hairlineWidth * 2
                    height: parent.height - theme.spacingSmall
                    color: theme.divider
                    visible: segment.index > 0 && !segment.isSelected &&
                        segmentedControl.selectedIndex !== segment.index - 1
                }

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 4
                    radius: theme.compactControlRadius - 4
                    color: mouseArea.pressed
                        ? theme.text
                        : segment.isSelected ? theme.accentBackground : "transparent"
                    // The fill alone is 2.2:1 on a dark card: the edge marks
                    // the choice there (on paper it is the fill's own colour).
                    border.width: segment.isSelected && !mouseArea.pressed ? 2 : 0
                    border.color: theme.accentEdge
                }

                Text {
                    anchors.fill: parent
                    anchors.leftMargin: theme.spacingXs
                    anchors.rightMargin: theme.spacingXs
                    text: segment.modelData.label
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    font.bold: segment.isSelected
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    color: mouseArea.pressed
                        ? theme.background
                        : segment.isSelected ? theme.accentText : theme.text
                }

                MouseArea {
                    id: mouseArea
                    anchors.fill: parent
                    onPressedChanged: segmentedControl.pressing = pressed
                    onClicked: segmentedControl.selected(segment.modelData.id)
                }
            }
        }
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: segmentedControl.pressing ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }
}

import QtQuick 2.5

// One on/off preference: a label, a one-line explanation, and a switch. The
// whole row toggles, as in Android/iOS settings lists and KOReader's touch
// menu; a switch-only target left the long label as a dead zone. Only the
// switch changes on press and on toggle, so the Fast region stays small.
Item {
    id: toggleRow
    property bool darkMode: false
    property string label: ""
    property string description: ""
    property bool value: false
    // A hairline above the row separates neighbours inside one card.
    property bool divider: false
    readonly property bool pressed: rowMouse.pressed
    signal toggled

    width: parent ? parent.width : implicitWidth
    height: Math.max(theme.touchTarget, copyColumn.height + theme.spacingXs * 2)

    Theme { id: theme; darkMode: toggleRow.darkMode }

    Rectangle {
        objectName: "settingsToggleDivider"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 1
        color: theme.divider
        visible: toggleRow.divider
    }

    Column {
        id: copyColumn
        anchors.left: parent.left
        anchors.right: toggleButton.left
        anchors.rightMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Text {
            objectName: "settingsToggleLabel"
            width: parent.width
            text: toggleRow.label
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            color: theme.text
            // Narrow canvases wrap the name rather than cut it mid-word.
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }

        Text {
            objectName: "settingsToggleDescription"
            width: parent.width
            visible: text.length > 0
            text: toggleRow.description
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            elide: Text.ElideRight
        }
    }

    Accessible.role: Accessible.CheckBox
    Accessible.name: toggleRow.label
    Accessible.description: toggleRow.description
    Accessible.checked: toggleRow.value

    // On: accent track with a solid knob at the right. Off: paper track with
    // an ink outline and a hollow knob at the left. Position and fill each
    // carry the state, so it still reads on a grayscale refresh; an On/Off
    // word inside the pill only repeated the knob (UI audit, Settings).
    Rectangle {
        id: toggleButton
        objectName: "settingsToggleButton"
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: theme.settingsSwitchWidth
        height: theme.settingsSwitchHeight
        radius: height / 2
        color: toggleRow.pressed
            ? theme.text
            : (toggleRow.value ? theme.accentBackground : theme.buttonBackground)
        border.width: 2
        border.color: toggleRow.pressed || !toggleRow.value ? theme.text : theme.accentBackground

        Rectangle {
            id: switchKnob
            objectName: "settingsToggleKnob"
            readonly property int inset: (parent.height - height) / 2
            width: parent.height - 16
            height: width
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            x: toggleRow.value ? parent.width - width - inset : inset
            color: toggleRow.pressed
                ? theme.background
                : (toggleRow.value ? theme.accentText : theme.buttonBackground)
            border.width: toggleRow.value ? 0 : 3
            border.color: toggleRow.pressed ? theme.background : theme.text
        }

        EinkRefreshArea {
            anchors.fill: parent
            displayMethod: toggleRow.pressed
                ? EinkRefreshArea.Fast
                : EinkRefreshArea.UI
        }
    }

    MouseArea {
        id: rowMouse
        objectName: "settingsToggleTapArea"
        anchors.fill: parent
        // What a tap here shows, so a double tap flips it once (DoubleTapGuard).
        readonly property bool shownState: toggleRow.value
        onClicked: toggleRow.toggled()
    }
}

import QtQuick 2.9

// One-tap chat presets: a button per text, sent through `chat` (GameChat).
// Each goes once per game, so a preset on its way or sent stays in place,
// disabled -- a sent one with a check -- instead of the grid reflowing.
Grid {
    id: presetGrid
    property bool darkMode: false
    property var chat: null
    property var presets: []
    columns: 2
    spacing: theme.spacingXs
    readonly property real cellWidth: (presetGrid.width - (presetGrid.columns - 1) * presetGrid.spacing) /
        presetGrid.columns

    Theme { id: theme; darkMode: presetGrid.darkMode }

    Repeater {
        model: presetGrid.presets

        AppButton {
            required property string modelData
            readonly property string sendState: presetGrid.chat ? presetGrid.chat.stateOf(modelData) : ""
            objectName: "chatPreset:" + modelData
            width: presetGrid.cellWidth
            // Compact cells share the board's band: its tool buttons' type
            // size, and room for the check beside the longest preset.
            font.pixelSize: compact ? theme.fontSmall : theme.fontButton
            leftPadding: compact ? theme.spacingXs : theme.buttonPaddingH
            rightPadding: leftPadding
            text: modelData
            icon.name: sendState === "sent" ? "check" : ""
            enabled: presetGrid.chat !== null && presetGrid.chat.canSend(modelData)
            onClicked: presetGrid.chat.send(modelData)
        }
    }
}

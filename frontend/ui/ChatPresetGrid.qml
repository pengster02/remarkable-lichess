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
            // size, and a second line when the check a sent preset takes
            // leaves the label too little room on one (the result's band
            // beside the board on landscape cut "Well played" short). A
            // compact button keeps its height, so the thinner padding above
            // and below only makes room for that line; one stays centred.
            font.pixelSize: compact ? theme.fontSmall : theme.fontButton
            leftPadding: compact ? theme.spacingXs : theme.buttonPaddingH
            rightPadding: leftPadding
            topPadding: compact ? theme.spacingXs / 2 : theme.buttonPaddingV
            bottomPadding: topPadding
            maximumLabelLines: compact ? 2 : 1
            text: modelData
            icon.name: sendState === "sent" ? "check" : ""
            enabled: presetGrid.chat !== null && presetGrid.chat.canSend(modelData)
            onClicked: presetGrid.chat.send(modelData)
        }
    }
}

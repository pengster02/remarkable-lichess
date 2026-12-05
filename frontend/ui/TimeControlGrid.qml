import QtQuick 2.5
import QtQuick.Templates 2.5 as T

// Lichess-style time-control tiles (lila's lobby pools and the mobile app's
// quick-game matrix): the clock reads large, its speed underneath, and a final
// Custom tile opens the typed path. Presets keep the on-screen keyboard away
// for the common choices; typed-only entry made every game start with it.
// Selection is a heavy outline rather than a fill, so a change redraws two
// borders instead of ghosting two solid blocks on e-ink.
Item {
    id: grid
    property bool darkMode: false
    // [{minutes, increment}], already limited to clocks the chosen action accepts.
    property var presets: []
    property int columns: 3
    // Current clock, NaN when the typed value is not a whole number.
    property var minutes: NaN
    property var increment: NaN
    // Custom stays selected while its values are edited, even if they
    // happen to match a preset, so the fields don't vanish mid-entry.
    property bool customSelected: false
    // Label for a clock's speed category, e.g. "Rapid".
    property var speedLabel: function(minutes, increment) { return "" }
    signal presetChosen(int minutes, int increment)
    signal customChosen()

    readonly property int selectedIndex: {
        if (customSelected) return -1
        for (var i = 0; i < presets.length; ++i) {
            if (presets[i].minutes === minutes && presets[i].increment === increment) return i
        }
        return -1
    }
    readonly property bool customActive: selectedIndex < 0
    readonly property int rows: Math.ceil((presets.length + 1) / Math.max(1, columns))
    // Whole pixels: fractional tiles blur their borders and can clip the last column.
    readonly property int tileWidth: Math.floor((width - (columns - 1) * tiles.spacing) / Math.max(1, columns))
    readonly property int tileHeight: theme.touchTarget + theme.spacingXs
    // Narrow tiles step the clock down a size; fitting below that keeps a
    // wider device font from clipping "Custom" or "30+20".
    readonly property int clockFontSize: tileWidth >= theme.touchTarget * 2.2 ? theme.fontLarge : theme.fontBody
    readonly property int textWidth: tileWidth - theme.spacingXs * 2

    function clockText(preset) {
        return preset.minutes + "+" + preset.increment
    }

    width: parent ? parent.width : implicitWidth
    height: rows * tileHeight + Math.max(0, rows - 1) * tiles.spacing

    Theme { id: theme; darkMode: grid.darkMode }

    Grid {
        id: tiles
        width: parent.width
        columns: grid.columns
        spacing: theme.spacingXs

        Repeater {
            model: grid.presets.length + 1

            T.AbstractButton {
                id: tile
                required property int index
                readonly property bool custom: index === grid.presets.length
                readonly property var preset: custom ? null : grid.presets[index]
                readonly property bool selected: custom ? grid.customActive : grid.selectedIndex === index
                readonly property string clock: custom ? "Custom" : grid.clockText(preset)
                readonly property string caption: custom
                    ? (selected ? grid.speedLabel(grid.minutes, grid.increment) || "min + sec" : "min + sec")
                    : grid.speedLabel(preset.minutes, preset.increment)

                objectName: custom ? "timeControlCustom" : "timeControl_" + clock
                width: grid.tileWidth
                height: grid.tileHeight
                focusPolicy: Qt.NoFocus
                checkable: false
                checked: selected
                Accessible.name: custom ? "Custom time control" : clock + " " + caption
                onClicked: {
                    if (custom) grid.customChosen()
                    else grid.presetChosen(preset.minutes, preset.increment)
                }

                background: Rectangle {
                    radius: theme.compactControlRadius
                    // Pressed inverts like AppButton; at rest only the border
                    // weight and text weight carry the selection.
                    color: tile.pressed ? theme.text
                        : tile.selected ? theme.background : theme.buttonBackground
                    border.width: tile.selected ? 5 : 1
                    border.color: tile.selected ? theme.text : theme.buttonBorder
                }

                padding: 0
                contentItem: Item {
                    Column {
                        anchors.centerIn: parent
                        spacing: 0

                        Text {
                            width: grid.textWidth
                            text: tile.clock
                            textFormat: Text.PlainText
                            horizontalAlignment: Text.AlignHCenter
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: theme.fontLabel
                            elide: Text.ElideRight
                            font.family: theme.fontFamily
                            font.pixelSize: grid.clockFontSize
                            font.bold: true
                            color: tile.pressed ? theme.background : theme.text
                        }

                        Text {
                            width: grid.textWidth
                            text: tile.caption
                            textFormat: Text.PlainText
                            horizontalAlignment: Text.AlignHCenter
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: theme.fontEyebrow
                            elide: Text.ElideRight
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontSmall
                            font.bold: tile.selected
                            color: tile.pressed ? theme.background
                                : tile.selected ? theme.text : theme.textMuted
                        }
                    }
                }

                EinkRefreshArea {
                    anchors.fill: parent
                    displayMethod: tile.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
                }
            }
        }
    }
}

import QtQuick 2.5
import QtQuick.Templates 2.5 as T

// Lichess-style time-control tiles (lila's lobby pools and the mobile app's
// quick-game matrix): the clock reads large, its speed underneath, and a final
// Custom tile opens the typed path. Presets keep the on-screen keyboard away
// for the common choices; typed-only entry made every game start with it.
// Where the action takes correspondence, a Days tile follows on a row of its
// own: its "Correspondence" caption does not fit a clock tile's width.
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
    // Days per move instead of a clock, for actions that accept it.
    property bool correspondenceAvailable: false
    property bool correspondenceSelected: false
    // Days in the rest of the last row of tiles rather than a row of its
    // own, where a narrow grid of four keeps the height of five across.
    property bool daysInline: false
    signal presetChosen(int minutes, int increment)
    signal customChosen()
    signal correspondenceChosen()

    readonly property bool correspondenceActive: correspondenceAvailable && correspondenceSelected
    readonly property int selectedIndex: {
        if (customSelected || correspondenceActive) return -1
        for (var i = 0; i < presets.length; ++i) {
            if (presets[i].minutes === minutes && presets[i].increment === increment) return i
        }
        return -1
    }
    readonly property bool customActive: !correspondenceActive && selectedIndex < 0
    readonly property int lastRowTiles: (presets.length + 1) % Math.max(1, columns)
    readonly property bool daysTile: correspondenceAvailable && daysInline && lastRowTiles > 0
    readonly property int rows: Math.ceil((presets.length + 1) / Math.max(1, columns)) +
        (correspondenceAvailable && !daysTile ? 1 : 0)
    // Whole pixels: fractional tiles blur their borders and can clip the last column.
    readonly property int tileWidth: Math.floor((width - (columns - 1) * tiles.spacing) / Math.max(1, columns))
    readonly property int tileHeight: theme.touchTarget + theme.spacingXs
    // The Days tile spans a whole row, edge to edge with the clock tiles.
    readonly property int rowWidth: columns * tileWidth + (columns - 1) * tiles.spacing
    readonly property int daysWidth: daysTile ? rowWidth - lastRowTiles * (tileWidth + tiles.spacing) : rowWidth
    // Narrow tiles step the clock down a size; fitting below that keeps a
    // wider device font from clipping "Custom" or "30+20".
    readonly property int clockFontSize: tileWidth >= theme.touchTarget * 2.2 ? theme.fontLarge : theme.fontBody

    function clockText(preset) {
        return preset.minutes + "+" + preset.increment
    }

    width: parent ? parent.width : implicitWidth
    height: rows * tileHeight + Math.max(0, rows - 1) * tiles.spacing

    Theme { id: theme; darkMode: grid.darkMode }

    // A Flow, not a Grid: a Grid column takes its widest tile's width, so
    // the full-row Days tile would widen the first column of every row.
    // Whole-pixel tiles fill exactly `columns` to a row.
    Flow {
        id: tiles
        width: parent.width
        spacing: theme.spacingXs

        Repeater {
            model: grid.presets.length + 1
            delegate: tileDelegate
        }

        // The clock tiles are rebuilt whenever the presets change. The Days
        // tile is one lasting tile that only hides where days do not apply.
        Repeater {
            model: ["days"]
            delegate: tileDelegate
        }
    }

    Component {
        id: tileDelegate

        T.AbstractButton {
            id: tile
            required property int index
            required property var modelData
            readonly property bool days: modelData === "days"
            readonly property int selectedBorder: 5
            readonly property bool custom: !days && index === grid.presets.length
            readonly property var preset: custom || days ? null : grid.presets[index]
            readonly property bool selected: days ? grid.correspondenceActive
                : custom ? grid.customActive : grid.selectedIndex === index
            readonly property string clock: days ? "Days" : custom ? "Custom" : grid.clockText(preset)
            readonly property string caption: days ? "Correspondence"
                : custom ? (selected ? grid.speedLabel(grid.minutes, grid.increment) || "min + sec" : "min + sec")
                : grid.speedLabel(preset.minutes, preset.increment)

            objectName: days ? "timeControlDays" : custom ? "timeControlCustom" : "timeControl_" + clock
            visible: !days || grid.correspondenceAvailable
            width: days ? grid.daysWidth : grid.tileWidth
            height: grid.tileHeight
            focusPolicy: Qt.NoFocus
            checkable: false
            checked: selected
            Accessible.name: days ? "Correspondence, days per move"
                : custom ? "Custom time control" : clock + " " + caption
            onClicked: {
                if (days) grid.correspondenceChosen()
                else if (custom) grid.customChosen()
                else grid.presetChosen(preset.minutes, preset.increment)
            }

            background: Rectangle {
                radius: theme.compactControlRadius
                // Pressed inverts like AppButton; at rest only the border
                // weight and text weight carry the selection.
                color: tile.pressed ? theme.text
                    : tile.selected ? theme.background : theme.buttonBackground
                border.width: tile.selected ? tile.selectedBorder : 1
                border.color: tile.selected ? theme.text : theme.buttonBorder
            }

            padding: 0
            contentItem: Item {
                Column {
                    anchors.centerIn: parent
                    spacing: 0

                    // Each line is centred: the caption below is wider than
                    // the clock, and a Column lays its children from x = 0.
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: tile.width - theme.spacingXs * 2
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
                        // The widest speed a tile names is "UltraBullet" (a
                        // custom clock under 30 s): 154 px in bold at the
                        // caption size, where a five-column grid on the 954 px
                        // portrait canvas and the 169 px tiles on 1696x954
                        // left 142-145 px inside these margins (round 226).
                        // The caption takes the room inside the selected
                        // border, centred as before, and gives up its weight
                        // only where it still would not fit, measured as
                        // Text lays it out (round 232): the border still
                        // marks the selection.
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: tile.width - 2 * (tile.selectedBorder + 1)
                        text: tile.caption
                        textFormat: Text.PlainText
                        horizontalAlignment: Text.AlignHCenter
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: theme.fontEyebrow
                        elide: Text.ElideRight
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontSmall
                        font.bold: tile.selected && boldCaption.implicitWidth <= width
                        readonly property Text boldCaption: Text {
                            visible: false
                            textFormat: Text.PlainText
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontSmall
                            font.bold: true
                            text: tile.caption
                        }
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

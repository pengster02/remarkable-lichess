import QtQuick 2.9

// One opening-explorer continuation, laid out like Lichess's explorer table:
// move, game count, then a White / Draw / Black bar. The bar's paper, gray and
// ink segments are native e-ink tones, so the split reads at a glance where
// three percentages in a sentence had to be parsed.
Rectangle {
    id: row
    property bool darkMode: false
    property string title: ""
    // Full spoken-style summary ("8 games\n50% White · …"), kept for callers.
    property string subtitle: ""
    property string gamesLabel: ""
    // Whole percentages for White, Draw and Black that sum to 100.
    property var shares: [0, 0, 0]
    property string marker: ""
    property real sanColumnWidth: theme.touchTarget * 1.6
    property real gamesColumnWidth: theme.touchTarget * 1.9
    signal clicked

    Theme { id: theme; darkMode: row.darkMode }

    width: parent ? parent.width : implicitWidth
    height: theme.touchTarget
    radius: theme.compactControlRadius
    border.width: 1
    border.color: row.enabled ? theme.buttonBorder : theme.cardBorder
    color: mouseArea.pressed ? theme.text : (row.enabled ? theme.buttonBackground : theme.cardBackground)

    readonly property color ink: mouseArea.pressed ? theme.background : theme.text
    // The bar shows the colors of the sides, not the theme, in both modes.
    readonly property color whiteShare: "#fbf8f0"
    readonly property color drawShare: "#a39a89"
    readonly property color blackShare: "#24221e"

    Text {
        id: sanText
        objectName: "openingMoveSan"
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        width: row.sanColumnWidth - theme.spacingSmall
        text: row.title
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
        font.bold: true
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: theme.fontSmall
        elide: Text.ElideRight
        color: row.ink
    }

    Text {
        id: gamesText
        objectName: "openingMoveGames"
        anchors.left: sanText.right
        anchors.verticalCenter: parent.verticalCenter
        width: row.gamesColumnWidth
        rightPadding: theme.spacingSmall
        horizontalAlignment: Text.AlignRight
        text: row.gamesLabel
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: 22
        color: row.ink
    }

    Item {
        id: bar
        objectName: "openingMoveResults"
        anchors.left: gamesText.right
        anchors.right: markerText.visible ? markerText.left : parent.right
        anchors.rightMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        height: Math.round(theme.touchTarget * 0.46)

        Row {
            anchors.fill: parent
            Repeater {
                model: 3
                Rectangle {
                    required property int index
                    readonly property int share: row.shares[index] || 0
                    width: bar.width * share / 100
                    height: bar.height
                    color: index === 0 ? row.whiteShare : index === 1 ? row.drawShare : row.blackShare
                    Text {
                        anchors.centerIn: parent
                        // Labels only where they fit; the segment widths still carry the split.
                        visible: parent.width >= implicitWidth + theme.spacingXs
                        text: parent.share + "%"
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontSmall
                        font.bold: true
                        color: index === 2 ? row.whiteShare : row.blackShare
                    }
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: "transparent"
            border.width: 2
            border.color: mouseArea.pressed ? theme.background : theme.text
        }
    }

    Text {
        id: markerText
        visible: row.marker.length > 0
        anchors.right: parent.right
        anchors.rightMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        text: row.marker
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        font.bold: true
        font.capitalization: Font.AllUppercase
        font.letterSpacing: 1
        color: mouseArea.pressed ? theme.background : theme.textMuted
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        enabled: row.enabled
        onClicked: row.clicked()
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: mouseArea.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }
}

import QtQuick 2.5

// A step heading inside a screen (sign-in). The screen's own name lives in
// the top bar (TopBar.qml); a header that only repeated it cost ~190 px. The
// eyebrow above the title went too: it restated the title at 26 px, under the
// 30 px floor.
Item {
    id: pageHeader
    property bool darkMode: false
    property string title: ""
    property string detail: ""
    property string pieceSource: ""
    // A title that does not fit one line at fontHeading steps down to
    // fontTitle before it wraps (beside the piece plate only ~23 characters
    // fit at 64 px). Assign a size to override. Text lays a line out a
    // pixel wider than its advance where the last glyph reaches past it, so
    // a hidden copy of the title gives the width it needs (round 232).
    property int titlePixelSize: titleLaid.implicitWidth <= copyColumn.width
        ? theme.fontHeading : theme.fontTitle
    width: parent ? parent.width : implicitWidth
    height: headerColumn.height

    Theme { id: theme; darkMode: pageHeader.darkMode }

    Text {
        id: titleLaid
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontHeading
        font.bold: true
        text: pageHeader.title
    }

    Column {
        id: headerColumn
        width: parent.width
        spacing: theme.spacingSmall

        // A short annotation rule echoes a marked score sheet; a checker strip
        // was too busy, while a full-width color bar read as an alert.
        Row {
            width: parent.width
            height: Math.max(copyColumn.height, piecePlate.height)
            spacing: theme.spacingSmall

            Rectangle {
                id: piecePlate
                visible: pageHeader.pieceSource.length > 0
                width: visible ? 118 : 0
                height: visible ? 118 : 0
                radius: theme.cardRadius
                color: theme.sectionRail

                Image {
                    anchors.centerIn: parent
                    source: pageHeader.pieceSource
                    width: parent.width * 0.82
                    height: width
                    fillMode: Image.PreserveAspectFit
                    smooth: false
                    sourceSize.width: width
                    sourceSize.height: height
                }
            }

            Column {
                id: copyColumn
                width: parent.width - piecePlate.width -
                    (piecePlate.visible ? parent.spacing : 0)
                anchors.verticalCenter: parent.verticalCenter
                spacing: theme.spacingXs / 2

                Text {
                    objectName: "pageHeaderTitle"
                    width: parent.width
                    text: pageHeader.title
                    font.family: theme.fontFamily
                    font.pixelSize: pageHeader.titlePixelSize
                    font.bold: true
                    wrapMode: Text.WordWrap
                    color: theme.text
                }

                Text {
                    visible: pageHeader.detail.length > 0
                    width: parent.width
                    text: pageHeader.detail
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    elide: Text.ElideRight
                    color: theme.textMuted
                }
            }
        }

        Row {
            width: parent.width
            height: 6

            Rectangle {
                width: parent.width * 0.18
                height: parent.height
                color: theme.accentBackground
            }

            Rectangle {
                width: parent.width * 0.82
                height: 2
                anchors.verticalCenter: parent.verticalCenter
                color: theme.divider
            }
        }
    }
}

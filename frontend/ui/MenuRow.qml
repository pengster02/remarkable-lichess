import QtQuick 2.5

Rectangle {
    id: menuRow
    property bool darkMode: false
    property string title: ""
    property string subtitle: ""
    property bool wrapSubtitle: false
    property real minimumHeight: theme.buttonMinHeight
    property string marker: ""
    property bool highlighted: false
    signal clicked

    Theme { id: theme; darkMode: menuRow.darkMode }

    width: parent ? parent.width : implicitWidth
    height: Math.max(minimumHeight, copyColumn.height + theme.spacingSmall * 2)
    radius: theme.cardRadius
    // Same outline weight as AppButton: rows are tappable controls.
    border.width: menuRow.highlighted ? 0 : theme.controlBorderWidth
    border.color: mouseArea.pressed ? theme.text : theme.buttonBorder
    color: mouseArea.pressed
        ? theme.text
        : (menuRow.highlighted ? theme.accentBackground : theme.buttonBackground)

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs / 2
        anchors.top: parent.top
        anchors.topMargin: theme.spacingXs
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.spacingXs
        width: theme.sectionRailWidth
        radius: width / 2
        color: menuRow.highlighted ? theme.accentText : theme.sectionRail
    }

    Column {
        id: copyColumn
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs / 2 + theme.sectionRailWidth + theme.sectionRailGap
        anchors.right: markerText.visible ? markerText.left : parent.right
        anchors.rightMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spacingXs / 2

        Text {
            width: parent.width
            text: menuRow.title
            font.pixelSize: theme.fontButton
            font.bold: menuRow.highlighted
            elide: Text.ElideRight
            color: mouseArea.pressed
                ? theme.background
                : (menuRow.highlighted ? theme.accentText : theme.text)
        }

        Text {
            objectName: "menuRowSubtitle"
            visible: menuRow.subtitle.length > 0
            width: parent.width
            text: menuRow.subtitle
            textFormat: Text.PlainText
            font.pixelSize: theme.fontSmall
            wrapMode: menuRow.wrapSubtitle ? Text.WordWrap : Text.NoWrap
            elide: menuRow.wrapSubtitle ? Text.ElideNone : Text.ElideRight
            color: mouseArea.pressed
                ? theme.background
                : (menuRow.highlighted ? theme.accentText : theme.textMuted)
        }
    }

    Text {
        id: markerText
        visible: menuRow.marker.length > 0
        anchors.right: parent.right
        anchors.rightMargin: theme.spacingSmall
        anchors.verticalCenter: parent.verticalCenter
        text: menuRow.marker
        // An action hint the user must read: no smaller than fontSmall.
        font.pixelSize: theme.fontSmall
        font.bold: true
        font.capitalization: Font.AllUppercase
        font.letterSpacing: 1.5
        color: mouseArea.pressed
            ? theme.background
            : (menuRow.highlighted ? theme.accentText : theme.textMuted)
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        enabled: menuRow.enabled
        onClicked: menuRow.clicked()
    }

    EinkRefreshArea {
        anchors.fill: parent
        displayMethod: mouseArea.pressed ? EinkRefreshArea.Fast : EinkRefreshArea.UI
    }
}

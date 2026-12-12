import QtQuick 2.5

// A quiet in-list status box on Home (loading, empty, failed refresh). It sits
// where game rows go so the list does not jump when rows arrive, and it uses the
// page color plus an outline, never a fill, so it reads as information rather
// than as a button. Errors add a colored rail and a heavier outline instead of
// red body text, which is hard to read on the color e-ink panel.
Rectangle {
    id: notice
    property bool darkMode: false
    property bool error: false
    property string title: ""
    property alias text: bodyText.text
    property alias bodyColor: bodyText.color
    // One optional action beside the copy, such as Dismiss for a notice that
    // lasts until read. Without it the notice is information only.
    property string actionText: ""
    signal actionClicked()
    readonly property real padding: theme.spacingSmall

    Theme { id: theme; darkMode: notice.darkMode }

    width: parent ? parent.width : implicitWidth
    height: Math.max(theme.listRowHeight, copy.height + notice.padding * 2,
                     action.visible ? action.height + notice.padding * 2 : 0)
    radius: theme.cardRadius
    color: theme.background
    border.width: notice.error ? 2 : 1
    border.color: notice.error ? theme.errorText : theme.cardBorder

    Rectangle {
        visible: notice.error
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs / 2
        anchors.top: parent.top
        anchors.topMargin: theme.spacingXs
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.spacingXs
        width: theme.sectionRailWidth
        radius: width / 2
        color: theme.errorText
    }

    Column {
        id: copy
        anchors.left: parent.left
        anchors.leftMargin: notice.padding + theme.sectionRailWidth
        anchors.right: action.visible ? action.left : parent.right
        anchors.rightMargin: action.visible ? theme.spacingSmall : notice.padding
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spacingXs / 2

        Text {
            visible: notice.title.length > 0
            width: parent.width
            text: notice.title
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontBody
            font.bold: true
            color: notice.error ? theme.errorText : theme.text
        }

        Text {
            id: bodyText
            visible: text.length > 0
            width: parent.width
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: notice.title.length > 0 ? theme.fontLabel : theme.fontBody
            color: theme.text
        }
    }

    AppButton {
        id: action
        objectName: notice.objectName ? notice.objectName + "Action" : ""
        anchors.right: parent.right
        anchors.rightMargin: notice.padding
        anchors.verticalCenter: parent.verticalCenter
        darkMode: notice.darkMode
        compact: true
        visible: notice.actionText.length > 0
        text: notice.actionText
        onClicked: notice.actionClicked()
    }
}

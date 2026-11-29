import QtQuick 2.5
import "LoginText.js" as LoginText

// A sign-in problem the person has to read before acting. An outline and a
// thick leading rule carry the alert instead of a tinted fill, which e-ink
// renders as a flat block that ghosts when the message clears.
// Hidden while empty, so callers bind only `text`.
Rectangle {
    id: notice
    property bool darkMode: false
    // The message as given; the label only adds unbreakable hyphens.
    property string text: ""
    readonly property int padding: theme.spacingSmall

    width: parent ? parent.width : implicitWidth
    height: label.height + notice.padding * 2
    visible: text.length > 0
    radius: theme.controlRadius
    color: "transparent"
    border.width: 2
    border.color: theme.errorText

    Theme { id: theme; darkMode: notice.darkMode }

    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: theme.spacingXs
        anchors.top: parent.top
        anchors.topMargin: theme.spacingXs
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.spacingXs
        width: theme.sectionRailWidth
        radius: width / 2
        color: theme.errorText
    }

    Text {
        id: label
        objectName: "loginNoticeLabel"
        text: LoginText.keepHyphenated(notice.text)
        x: theme.spacingXs + theme.sectionRailWidth + theme.spacingSmall
        y: notice.padding
        width: notice.width - x - notice.padding
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        font.pixelSize: theme.fontLabel
        color: theme.errorText
    }
}

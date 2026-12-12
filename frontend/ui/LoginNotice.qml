import QtQuick 2.5
import "LoginText.js" as LoginText

// A sign-in problem the person has to read before acting. An outline and a
// thick leading rule carry the alert instead of a tinted fill, which e-ink
// renders as a flat block that ghosts when the message clears.
// Hidden while empty, so callers bind only `text`.
//
// Two tones: "error" (red) for something to fix -- a rejected token, a
// network failure -- and "wait" (ink) for a pause Lichess asked for, which
// nobody did wrong and which a red frame would misstate.
Rectangle {
    id: notice
    property bool darkMode: false
    // The message as given; the label only adds unbreakable hyphens.
    property string text: ""
    property string tone: "error"
    // An optional quieter line under the message, e.g. when a wait ends.
    property string detail: ""
    readonly property bool waiting: tone === "wait"
    readonly property color accent: waiting ? theme.text : theme.errorText
    readonly property int padding: theme.spacingSmall

    width: parent ? parent.width : implicitWidth
    height: copy.height + notice.padding * 2
    visible: text.length > 0
    radius: theme.controlRadius
    color: "transparent"
    border.width: 2
    border.color: waiting ? theme.cardBorder : notice.accent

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
        color: notice.waiting ? theme.sectionRail : notice.accent
    }

    Column {
        id: copy
        x: theme.spacingXs + theme.sectionRailWidth + theme.spacingSmall
        y: notice.padding
        width: notice.width - x - notice.padding
        spacing: theme.spacingXs / 2

        Text {
            id: label
            objectName: "loginNoticeLabel"
            width: parent.width
            text: LoginText.keepHyphenated(notice.text)
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            color: notice.accent
        }

        Text {
            objectName: "loginNoticeDetail"
            visible: text.length > 0
            width: parent.width
            text: LoginText.keepHyphenated(notice.detail)
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
    }
}

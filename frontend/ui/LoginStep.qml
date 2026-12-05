import QtQuick 2.5
import "LoginText.js" as LoginText

// One numbered instruction on the sign-in screens. An outlined numeral reads
// as a sequence on e-ink without the flat fill a solid badge would add, and
// the instruction itself carries the weight: one plain sentence, with an
// optional quieter line underneath for the detail people only need sometimes.
// Extra children (e.g. the token scopes) stack below the copy.
Item {
    id: step
    property bool darkMode: false
    property int number: 1
    property string title: ""
    property string detail: ""
    // A detail that must be typed elsewhere (a URL) reads at full contrast.
    property bool detailIsLiteral: false
    default property alias extra: extraColumn.data
    readonly property int badgeSize: 60

    width: parent ? parent.width : implicitWidth
    height: Math.max(badge.height, copy.y + copy.height)

    Theme { id: theme; darkMode: step.darkMode }

    Rectangle {
        id: badge
        width: step.badgeSize
        height: step.badgeSize
        radius: width / 2
        color: "transparent"
        border.width: 3
        border.color: theme.text

        Text {
            anchors.centerIn: parent
            text: step.number
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: true
            color: theme.text
        }
    }

    Column {
        id: copy
        anchors.left: badge.right
        anchors.leftMargin: theme.spacingSmall
        anchors.right: parent.right
        // Centre the first line on the badge rather than top-aligning it.
        y: Math.max(0, Math.round((step.badgeSize - titleText.implicitHeight / Math.max(1, titleText.lineCount)) / 2))
        spacing: theme.spacingXs / 2

        Text {
            id: titleText
            objectName: "loginStepTitle"
            width: parent.width
            text: LoginText.keepHyphenated(step.title)
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontBody
            color: theme.text
        }

        Text {
            objectName: "loginStepDetail"
            visible: text.length > 0
            width: parent.width
            text: step.detailIsLiteral ? step.detail : LoginText.keepHyphenated(step.detail)
            // A literal breaks between its words where it can and inside a
            // word only where it must (a long URL).
            wrapMode: step.detailIsLiteral ? Text.WrapAtWordBoundaryOrAnywhere : Text.WordWrap
            textFormat: Text.PlainText
            font.family: theme.fontFamily
            font.pixelSize: step.detailIsLiteral ? theme.fontLabel : theme.fontSmall
            font.bold: step.detailIsLiteral
            color: step.detailIsLiteral ? theme.text : theme.textMuted
        }

        Item {
            width: 1
            height: theme.spacingXs / 2
            visible: extraColumn.children.length > 0
        }

        Column {
            id: extraColumn
            width: parent.width
            spacing: theme.spacingXs
        }
    }
}

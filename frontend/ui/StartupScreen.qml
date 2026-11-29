import QtQuick 2.5
import "LoginText.js" as LoginText

Rectangle {
    id: startupScreen
    anchors.fill: parent
    color: theme.background
    property bool darkMode: false
    property var backendSender
    property var showSignIn
    property string checkError: ""
    property bool signInCoolingDown: false

    readonly property bool checkFailed: checkError.length > 0
    readonly property string titleMessage: !checkFailed ? "Opening your board"
        : signInCoolingDown ? "Lichess asked to wait" : "Sign-in check failed"
    readonly property string statusMessage: checkError || "Checking your saved Lichess sign-in…"

    Theme { id: theme; darkMode: startupScreen.darkMode }

    // A fixed top edge rather than centring: when the check fails, the mark
    // and the heading stay where they were and only the copy and the actions
    // below them redraw, instead of the whole column jumping on the panel.
    Column {
        id: startupColumn
        objectName: "startupColumn"
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(theme.spacingLarge, Math.round(startupScreen.height * 0.28))
        width: Math.min(startupScreen.width - theme.pageSideMargin * 2, 720)
        spacing: theme.spacingSmall

        Image {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 160
            height: 160
            source: "../assets/pieces/cburnett/wK.png"
            fillMode: Image.PreserveAspectFit
            // A 256 px source drawn at 160 px: nearest sampling left the
            // outline visibly stair-stepped, while filtering keeps it a line.
            smooth: true
            sourceSize.width: width
            sourceSize.height: height
        }

        Text {
            objectName: "startupTitle"
            width: parent.width
            text: LoginText.keepHyphenated(startupScreen.titleMessage)
            font.pixelSize: theme.fontHeading
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: theme.text
        }

        // The routine message is quiet; a failure is the thing to read, so it
        // takes full contrast instead of the muted tone.
        Text {
            objectName: "startupStatus"
            width: parent.width
            text: LoginText.keepHyphenated(startupScreen.statusMessage)
            textFormat: Text.PlainText
            font.pixelSize: theme.fontBody
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: startupScreen.checkFailed ? theme.text : theme.textMuted
        }

        Text {
            objectName: "startupWaitHint"
            visible: startupScreen.checkFailed && startupScreen.signInCoolingDown
            width: parent.width
            text: "Try again unlocks when the wait is over."
            font.pixelSize: theme.fontSmall
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            color: theme.textMuted
        }

        Item {
            width: 1
            height: theme.spacingSmall
            visible: startupScreen.checkFailed
        }

        AppButton {
            objectName: "retryAuthenticationButton"
            width: parent.width
            visible: startupScreen.checkFailed
            enabled: !startupScreen.signInCoolingDown
            text: "Try again"
            highlighted: true
            onClicked: {
                if (startupScreen.signInCoolingDown) return
                startupScreen.checkError = ""
                startupScreen.backendSender({type: "RetryAuthentication"})
            }
        }

        // Leads to the sign-in screen; the saved sign-in stays until a new one
        // replaces it, so "again" rather than "different account".
        AppButton {
            objectName: "differentSignInButton"
            width: parent.width
            visible: startupScreen.checkFailed
            text: "Sign in again"
            onClicked: startupScreen.showSignIn()
        }
    }

    function handleMessage(msg) {
        if (msg.type === "AuthenticationCheckFailed") startupScreen.checkError = msg.message
    }
}

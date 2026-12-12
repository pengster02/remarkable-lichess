import QtQuick 2.5
import "LoginText.js" as LoginText

// Shown while the saved sign-in is checked: the mark, the app's name and one
// status line. A failed check replaces the status line with the reason and
// adds the two ways on beneath it; nothing above the status line moves.
//
// Always drawn on paper. This screen appears before the saved appearance
// arrives, so a dark splash meant a light frame, then a full-screen
// inversion to near-black ink, then another redraw at handover (ui-audit.md,
// Startup). On paper the only change of palette is the handover itself,
// which redraws the whole panel anyway.
Rectangle {
    id: startupScreen
    anchors.fill: parent
    color: theme.background
    // Set by main.qml like on every screen; deliberately not drawn from.
    property bool darkMode: false
    property var backendSender
    property var showSignIn
    property string checkError: ""
    property bool signInCoolingDown: false
    // Whether the failure shown only asked for a wait. It is spent once the
    // wait is over; left up, it would read as a new problem (as on the
    // sign-in screen).
    property bool checkWaited: false
    onSignInCoolingDownChanged: {
        if (!startupScreen.signInCoolingDown && startupScreen.checkWaited && startupScreen.checkFailed)
            startupScreen.checkError = "The wait is over. Try again to check your saved sign-in."
    }

    readonly property bool checkFailed: checkError.length > 0
    readonly property string statusMessage: checkError || "Checking your saved sign-in…"

    // main.qml holds its top bar back until the check has a result, so this
    // screen has the whole canvas. Placing the column against the canvas,
    // not the Loader, still keeps the mark and name where they are if a bar
    // ever shows above it.
    readonly property real canvasTop: parent ? parent.y : 0
    readonly property real canvasHeight: height + canvasTop

    Theme { id: theme; darkMode: false }

    Column {
        id: startupColumn
        objectName: "startupColumn"
        // AppButton takes its palette from the nearest darkMode: keep the
        // actions on paper with the rest of the screen.
        property bool darkMode: false
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(startupScreen.canvasHeight * theme.loginStartupTop) - startupScreen.canvasTop
        // The sign-in screen's page width, so a two-line reason does not
        // leave a one-word third line.
        width: startupScreen.width - theme.pageSideMargin * 2
        spacing: theme.spacingSmall

        Image {
            objectName: "startupMark"
            anchors.horizontalCenter: parent.horizontalCenter
            width: theme.loginStartupMarkSize
            height: theme.loginStartupMarkSize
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
            text: "Lichess"
            font.family: theme.fontFamily
            font.pixelSize: theme.fontHeading
            font.bold: true
            horizontalAlignment: Text.AlignHCenter
            color: theme.text
        }

        // The routine message is quiet; a failure is the thing to read, so it
        // takes full contrast instead of the muted tone.
        Text {
            objectName: "startupStatus"
            width: parent.width
            text: LoginText.keepHyphenated(startupScreen.statusMessage)
            textFormat: Text.PlainText
            font.family: theme.fontFamily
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
            font.family: theme.fontFamily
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
                startupScreen.checkWaited = false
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
        if (msg.type === "AuthenticationCheckFailed") {
            startupScreen.checkError = msg.message
            startupScreen.checkWaited = msg.retry_after_ms > 0
        }
    }
}

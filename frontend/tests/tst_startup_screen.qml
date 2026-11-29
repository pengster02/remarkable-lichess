import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    name: "StartupScreen"
    when: windowShown
    // Shown, so the visibility assertions below are real rather than the
    // offscreen runner's blanket false.
    visible: true
    width: 960
    height: 1696

    property var sent: []
    property int signInRequests: 0

    StartupScreen {
        id: startup
        width: 960
        height: 1696
        backendSender: function(msg) { sent.push(msg) }
        showSignIn: function() { signInRequests += 1 }
    }

    function init() {
        startup.checkError = ""
        startup.signInCoolingDown = false
        sent = []
        signInRequests = 0
    }

    function test_explainsSavedSignInCheckWithoutRequestingAToken() {
        var title = findChild(startup, "startupTitle")
        var status = findChild(startup, "startupStatus")
        verify(title !== null)
        verify(status !== null)
        verify(title.text.indexOf("board") !== -1)
        verify(startup.statusMessage.indexOf("saved Lichess sign-in") !== -1)
        verify(startup.statusMessage.toLowerCase().indexOf("token") === -1)
        // What is drawn is the same message, only with the hyphen made
        // unbreakable so it can't wrap as "sign-" / "in…".
        compare(status.text.replace(/⁠/g, ""), startup.statusMessage)
        verify(status.text.indexOf("sign-⁠in") !== -1)
        verify(!findChild(startup, "retryAuthenticationButton").visible)
        verify(!findChild(startup, "differentSignInButton").visible)
    }

    function test_failedCheckOffersRetryAndAnotherSignIn() {
        var title = findChild(startup, "startupTitle")
        var status = findChild(startup, "startupStatus")
        var column = findChild(startup, "startupColumn")
        var restingTop = column.y
        var restingTitle = title.y
        startup.handleMessage({type: "AuthenticationCheckFailed",
                               message: "Could not verify your saved Lichess sign-in. Check your connection and try again."})
        verify(startup.checkFailed)
        compare(startup.statusMessage, startup.checkError)
        verify(title.text.indexOf("failed") !== -1)
        // The failure reads at full contrast, not in the quiet progress tone.
        verify(Qt.colorEqual(status.color, findChild(startup, "startupTitle").color))
        // Mark and heading keep their place; only what's below them changes.
        compare(column.y, restingTop)
        compare(title.y, restingTitle)

        var retry = findChild(startup, "retryAuthenticationButton")
        var other = findChild(startup, "differentSignInButton")
        verify(retry.visible && retry.enabled && other.visible)
        verify(retry.height >= theme.touchTarget && other.height >= theme.touchTarget)
        compare(retry.width, other.width)

        other.clicked()
        compare(signInRequests, 1)
        compare(sent.length, 0)

        retry.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "RetryAuthentication")
        verify(!startup.checkFailed)
        verify(title.text.indexOf("board") !== -1)
    }

    function test_waitKeepsRetryLockedAndSaysWhy() {
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests."})
        var retry = findChild(startup, "retryAuthenticationButton")
        verify(retry.visible && !retry.enabled)
        verify(findChild(startup, "startupWaitHint").visible)
        verify(findChild(startup, "startupTitle").text.indexOf("wait") !== -1)
        retry.clicked()
        compare(sent.length, 0)
        verify(startup.checkFailed)
        // Another sign-in method stays available while Lichess asks to wait.
        verify(findChild(startup, "differentSignInButton").enabled)
    }

    Theme {
        id: theme
    }
}

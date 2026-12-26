import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "StartupScreen"
    when: windowShown
    // Shown, so the visibility assertions below are real rather than the
    // offscreen runner's blanket false.
    visible: true
    width: 960
    height: 1696

    property var sent: []
    property int signInRequests: 0

    // Stands in for main.qml's Loader, which sits under the top bar once the
    // bar shows.
    Item {
        id: host
        width: 960
        height: 1696

        StartupScreen {
            id: startup
            backendSender: function(msg) { sent.push(msg) }
            showSignIn: function() { signInRequests += 1 }
        }
    }

    function init() {
        host.y = 0
        host.height = 1696
        startup.darkMode = false
        startup.checkError = ""
        startup.signInCoolingDown = false
        sent = []
        signInRequests = 0
    }

    function canvasTop(name) {
        var item = findChild(startup, name)
        return item.mapToItem(testCase, 0, 0).y
    }

    function test_explainsSavedSignInCheckWithoutRequestingAToken() {
        var title = findChild(startup, "startupTitle")
        var status = findChild(startup, "startupStatus")
        verify(title !== null)
        verify(status !== null)
        // The identity, then one status line.
        compare(title.text, "Lichess")
        verify(startup.statusMessage.indexOf("saved sign-in") !== -1)
        verify(startup.statusMessage.toLowerCase().indexOf("token") === -1)
        // What is drawn is the same message, only with the hyphen made
        // unbreakable so it can't wrap as "sign-" / "in…".
        compare(status.text.replace(/⁠/g, ""), startup.statusMessage)
        verify(status.text.indexOf("sign-⁠in") !== -1)
        compare(status.lineCount, 1)
        // Quiet while nothing is wrong.
        verify(!Qt.colorEqual(status.color, title.color))
        verify(!findChild(startup, "retryAuthenticationButton").visible)
        verify(!findChild(startup, "differentSignInButton").visible)
    }

    function test_identityIsCenteredOnTheCanvas() {
        var mark = findChild(startup, "startupMark")
        var status = findChild(startup, "startupStatus")
        var top = canvasTop("startupMark")
        var bottom = canvasTop("startupStatus") + status.height
        // Mark, name and status line sit around the middle, a little high.
        verify(top > 1696 * 0.25 && bottom < 1696 * 0.6, top + " to " + bottom)
        verify(Math.abs((top + bottom) / 2 - 1696 / 2) < 1696 * 0.1)
        compare(mark.mapToItem(testCase, 0, 0).x + mark.width / 2, startup.width / 2)
    }

    function test_identityHoldsStillWhenTheTopBarAppears() {
        var mark = canvasTop("startupMark")
        var title = canvasTop("startupTitle")
        var status = canvasTop("startupStatus")
        // main.qml holds its top bar back while the check runs
        // (tst_top_bar.qml); should a bar show above the screen anyway, the
        // identity stays where it is.
        host.y = theme.topBarHeight
        host.height = 1696 - theme.topBarHeight
        compare(canvasTop("startupMark"), mark)
        compare(canvasTop("startupTitle"), title)
        compare(canvasTop("startupStatus"), status)
    }

    function test_drawsOnPaperInBothThemes() {
        startup.darkMode = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess is unavailable"})
        verify(Qt.colorEqual(startup.color, theme.background))
        verify(Qt.colorEqual(findChild(startup, "startupTitle").color, theme.text))
        var retry = findChild(startup, "retryAuthenticationButton")
        verify(!retry.darkMode)
        verify(!findChild(startup, "differentSignInButton").darkMode)
    }

    function test_failedCheckOffersRetryAndAnotherSignIn() {
        var title = findChild(startup, "startupTitle")
        var status = findChild(startup, "startupStatus")
        var column = findChild(startup, "startupColumn")
        var restingTop = column.y
        var restingTitle = title.y
        var restingStatus = status.y
        startup.handleMessage({type: "AuthenticationCheckFailed",
                               message: "Could not verify your saved Lichess sign-in. Check your connection and try again."})
        // The column places the buttons it just showed when it is polished.
        waitForItemPolished(column)
        verify(startup.checkFailed)
        compare(startup.statusMessage, startup.checkError)
        compare(status.text.replace(/⁠/g, ""), startup.checkError)
        // The failure reads at full contrast, not in the quiet progress tone.
        verify(Qt.colorEqual(status.color, title.color))
        // Mark, name and status line keep their place; only what's below
        // them changes.
        compare(column.y, restingTop)
        compare(title.y, restingTitle)
        compare(status.y, restingStatus)
        compare(title.text, "Lichess")

        var retry = findChild(startup, "retryAuthenticationButton")
        var other = findChild(startup, "differentSignInButton")
        verify(retry.visible && retry.enabled && other.visible)
        verify(retry.height >= theme.touchTarget && other.height >= theme.touchTarget)
        compare(retry.width, other.width)
        verify(retry.mapToItem(testCase, 0, 0).y > status.mapToItem(testCase, 0, 0).y + status.height)
        verify(other.mapToItem(testCase, 0, other.height).y <= 1696 - theme.pageBottomMargin)

        other.clicked()
        compare(signInRequests, 1)
        compare(sent.length, 0)

        retry.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "RetryAuthentication")
        verify(!startup.checkFailed)
        verify(startup.statusMessage.indexOf("saved sign-in") !== -1)
        verify(!retry.visible)
    }

    function test_waitKeepsRetryLockedAndSaysWhy() {
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests."})
        var retry = findChild(startup, "retryAuthenticationButton")
        verify(retry.visible && !retry.enabled)
        verify(findChild(startup, "startupWaitHint").visible)
        compare(startup.statusMessage, "Lichess is limiting sign-in requests.")
        retry.clicked()
        compare(sent.length, 0)
        verify(startup.checkFailed)
        // Another sign-in method stays available while Lichess asks to wait.
        verify(findChild(startup, "differentSignInButton").enabled)
    }

    // A reason that only asked for a wait is spent when the wait is over;
    // another reason stays.
    function test_aSpentWaitNoLongerReadsAsTheProblem() {
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess limited sign-in requests.",
                               retry_after_ms: 60000})
        compare(startup.statusMessage, "Lichess limited sign-in requests.")
        startup.signInCoolingDown = false
        compare(startup.statusMessage, "The wait is over. Try again to check your saved sign-in.")
        var retry = findChild(startup, "retryAuthenticationButton")
        verify(retry.visible && retry.enabled)
        verify(!findChild(startup, "startupWaitHint").visible)

        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        startup.signInCoolingDown = true
        startup.signInCoolingDown = false
        compare(startup.statusMessage, "Lichess could not be reached.")
    }

    Component {
        id: freshHostComponent
        Item {
            width: 960
            height: 1696
            property alias screen: freshScreen
            StartupScreen {
                id: freshScreen
                backendSender: function(msg) { sent.push(msg) }
                showSignIn: function() {}
            }
        }
    }

    // A screen nobody has told of a wait lets Try again work at once.
    function test_aNewScreenStartsWithoutAWait() {
        var fresh = createTemporaryObject(freshHostComponent, testCase).screen
        fresh.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        var retry = findChild(fresh, "retryAuthenticationButton")
        verify(retry.visible && retry.enabled)
        verify(!findChild(fresh, "startupWaitHint").visible)
        retry.clicked()
        compare(sent.length, 1)
    }

    function test_identityAndActionsLook() {
        var column = findChild(startup, "startupColumn")
        compare(column.width, startup.width - theme.pageSideMargin * 2)
        verify(findChild(startup, "startupMark").smooth)
        verify(findChild(startup, "startupTitle").font.bold)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        waitForItemPolished(column)
        var status = findChild(startup, "startupStatus")
        var retry = findChild(startup, "retryAuthenticationButton")
        verify(retry.highlighted && !findChild(startup, "differentSignInButton").highlighted)
        // A spacer's worth more than the column's own gap above the buttons.
        compare(retry.y, status.y + status.height + theme.spacingSmall * 3)
    }

    // Only a failure that named a wait is spent when the wait ends.
    function test_onlyANamedWaitIsSpent_data() {
        return [
            {tag: "no wait named", retry: 0, spent: false},
            {tag: "a millisecond", retry: 1, spent: true},
        ]
    }

    function test_onlyANamedWaitIsSpent(data) {
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess limited sign-in requests.",
                               retry_after_ms: data.retry})
        startup.signInCoolingDown = false
        compare(startup.statusMessage, data.spent
                ? "The wait is over. Try again to check your saved sign-in."
                : "Lichess limited sign-in requests.")
    }

    // A failure that named no wait is tried again by itself, quietly: the
    // reason and both buttons stay put, and a check that fails again for the
    // same reason changes nothing on screen (round 318).
    function test_aFailureWithoutAWaitIsTriedAgainQuietly() {
        var column = findChild(startup, "startupColumn")
        var retry = findChild(startup, "retryAuthenticationButton")
        var other = findChild(startup, "differentSignInButton")
        var quiet = findChild(startup, "startupQuietRetry")
        var reason = "Could not verify your saved Lichess sign-in. Check your connection and try again."
        verify(!quiet.running)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: reason})
        waitForItemPolished(column)
        var retryTop = retry.y
        verify(quiet.running)
        compare(quiet.interval, 5000)
        compare(sent.length, 0)

        var gaps = [10000, 20000, 40000, 60000, 60000]
        for (var i = 0; i < gaps.length; ++i) {
            quiet.triggered()
            compare(sent.length, i + 1)
            compare(sent[i].type, "RetryAuthentication")
            compare(quiet.interval, gaps[i])
            verify(quiet.running)
            compare(startup.checkError, reason)
            verify(retry.visible && retry.enabled && other.visible)
            compare(retry.y, retryTop)
            verify(!findChild(startup, "startupWaitHint").visible)
        }
        // The same reason again keeps the gap it had reached.
        startup.handleMessage({type: "AuthenticationCheckFailed", message: reason})
        verify(quiet.running)
        compare(quiet.interval, 60000)

        // Try again checks at once and starts the gaps over.
        retry.clicked()
        compare(sent.length, gaps.length + 1)
        verify(!quiet.running)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: reason})
        verify(quiet.running)
        compare(quiet.interval, 5000)
    }

    // The timer itself sends the check once its first gap is over.
    function test_theQuietRetryRunsOnItsOwn() {
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        wait(4500)
        compare(sent.length, 0)
        tryVerify(function() { return sent.length === 1 }, 5000)
        compare(sent[0].type, "RetryAuthentication")
        compare(startup.checkError, "Lichess could not be reached.")
    }

    // A failure that named a wait is not tried quietly, during the wait or
    // after it: Try again is the way on once the wait is over.
    function test_aNamedWaitIsLeftToTryAgain() {
        var quiet = findChild(startup, "startupQuietRetry")
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess limited sign-in requests.",
                               retry_after_ms: 60000})
        verify(!quiet.running)
        startup.signInCoolingDown = false
        compare(startup.statusMessage, "The wait is over. Try again to check your saved sign-in.")
        verify(!quiet.running)
        compare(sent.length, 0)
    }

    // A wait still running from before holds the quiet retry, as it holds
    // Try again; once it is over the check is tried from the first gap.
    function test_aRunningWaitHoldsTheQuietRetry() {
        var quiet = findChild(startup, "startupQuietRetry")
        startup.signInCoolingDown = true
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        verify(!quiet.running)
        startup.signInCoolingDown = false
        verify(quiet.running)
        compare(quiet.interval, 5000)
        compare(sent.length, 0)
    }

    // The quiet retry goes on by itself after a check it sent fails again:
    // a tablet whose Wi-Fi is back only after the first gap still gets to
    // Home with no tap (round 320).
    function test_theQuietRetryGoesOnAfterItsFirstTry() {
        var quiet = findChild(startup, "startupQuietRetry")
        var reason = "Lichess could not be reached."
        startup.handleMessage({type: "AuthenticationCheckFailed", message: reason})
        tryVerify(function() { return sent.length === 1 }, 7000)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: reason})
        verify(quiet.running)
        compare(quiet.interval, 10000)
    }

    // A check that fails again for another reason keeps the gap it had
    // reached: only a new check (Try again) starts them over, so a Lichess
    // failing two ways by turns is not asked every 5 s (round 320).
    function test_anotherReasonKeepsTheGapReached() {
        var quiet = findChild(startup, "startupQuietRetry")
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        quiet.triggered()
        quiet.triggered()
        compare(quiet.interval, 20000)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess answered with an error."})
        compare(startup.checkError, "Lichess answered with an error.")
        verify(quiet.running)
        compare(quiet.interval, 20000)
        startup.handleMessage({type: "AuthenticationCheckFailed", message: "Lichess could not be reached."})
        compare(quiet.interval, 20000)
    }

    Theme {
        id: theme
    }
}

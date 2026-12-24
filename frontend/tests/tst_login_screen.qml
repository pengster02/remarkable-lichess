import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/QrEncode.js" as QrEncode

TestCase {
    name: "LoginScreen"
    when: windowShown
    width: 960
    height: 1696

    property var sent: []
    property int sequence: 0

    Theme {
        id: theme
    }

    // Declared here rather than built with createTemporaryQmlObject: an inline
    // QML string is compiled against the QtTest module's own directory, where
    // the relative "../ui" import doesn't resolve.
    Component {
        id: freshLogin
        LoginScreen {
            width: 400
            height: 800
        }
    }

    LoginScreen {
        id: login
        width: 960
        height: 1696
        backendSender: function(msg) { sent.push(msg) }
        nextRequestId: function() { return ++sequence }
    }

    function challenge(size) {
        var rows = []
        for (var y = 0; y < size; ++y) {
            var row = ""
            for (var x = 0; x < size; ++x) {
                row += ((x + y) % 2 === 0) ? "1" : "0"
            }
            rows.push(row)
        }
        return {
            type: "LoginChallenge",
            authorize_url: "https://lichess.org/oauth?response_type=code&client_id=remarkable-lichess",
            qr_size: size,
            qr_rows: rows,
            expires_in_secs: 300,
            request_id: login.signInRequestId
        }
    }

    function init() {
        login.darkMode = false
        login.signInCoolingDown = false
        login.phase = "idle"
        login.startLogin()
        sent = []
    }

    function test_asksForAChallengeWithoutAnyTapping() {
        // The entry screen has to start the flow itself -- nothing else in the
        // app is around to send StartLogin on its behalf.
        var fresh = []
        var screen = createTemporaryObject(freshLogin, login)
        verify(screen !== null)
        screen.nextRequestId = function() { return ++sequence }
        screen.backendSender = function(msg) { fresh.push(msg) }
        compare(fresh.length, 1)
        compare(fresh[0].type, "StartLogin")
        verify(fresh[0].request_id > 0)
    }

    function test_challengeRendersAScannableQr() {
        login.handleMessage(challenge(33))
        compare(login.phase, "ready")
        verify(login.showingQr)
        var qr = findChild(login, "loginQrCode")
        verify(qr !== null)
        compare(qr.moduleCount, 33)
        // Quiet zone on both sides, or scanners can't find the symbol's edges.
        compare(qr.totalModules, 33 + qr.quietZone * 2)
        // Whole-pixel modules: any fractional size anti-aliases every edge into
        // greys this panel renders as mush.
        compare(qr.moduleSize, Math.floor(qr.moduleSize))
        verify(qr.moduleSize >= 1)
        compare(qr.width, qr.moduleSize * qr.totalModules)
        compare(qr.width, qr.height)
    }

    function test_tokenOnlySignInNeedsNoChallenge() {
        var screen = createTemporaryObject(freshLogin, login, {qrSignInAvailable: false})
        verify(screen !== null)
        screen.backendSender = function(msg) { sent.push(msg) }
        screen.nextRequestId = function() { return ++sequence }
        screen.startLogin()
        compare(sent.length, 0)
        verify(screen.showingTokenEntry)
        verify(!screen.showingQr && !screen.showingScanAlternative)

        findChild(screen, "tokenField").text = "synthetic-fixture-token"
        screen.saveToken()
        compare(sent.length, 1)
        compare(sent[0].type, "SaveToken")
        verify(sent[0].request_id > 0)
        verify(screen.manualPending)
    }

    // The matrix is only as good as where it lands on screen: this pins the
    // quiet-zone offset and the per-module scale against the painted pixels.
    // The synthetic matrix is a checkerboard starting dark at (0,0).
    function test_modulesLandOnWholePixelsInsideTheQuietZone() {
        login.handleMessage(challenge(21))
        var qr = findChild(login, "loginQrCode")
        var m = qr.moduleSize
        var quiet = qr.quietZone * m
        var spans = qr.darkSpans()
        verify(spans.length > 0)

        // The synthetic matrix is a checkerboard starting dark at (0,0), so
        // every dark run is a single module and the first one sits exactly at
        // the quiet-zone corner.
        compare(spans[0].x, quiet)
        compare(spans[0].y, quiet)
        compare(spans[0].width, m)
        compare(spans[0].height, m)

        for (var i = 0; i < spans.length; ++i) {
            var span = spans[i]
            // Nothing may spill into the quiet zone or past the far edge.
            verify(span.x >= quiet)
            verify(span.y >= quiet)
            verify(span.x + span.width <= quiet + 21 * m)
            verify(span.y + span.height <= quiet + 21 * m)
            // Whole modules only -- a half-module offset is what makes the
            // canvas anti-alias edges into unscannable grey.
            compare((span.x - quiet) % m, 0)
            compare((span.y - quiet) % m, 0)
            compare(span.width % m, 0)
        }
    }

    function test_adjacentDarkModulesMergeIntoOneFill() {
        var solid = {
            type: "LoginChallenge", authorize_url: "https://lichess.org/oauth",
            qr_size: 4, qr_rows: ["1111", "0000", "1100", "1011"], expires_in_secs: 300,
            request_id: login.signInRequestId
        }
        login.handleMessage(solid)
        var qr = findChild(login, "loginQrCode")
        var m = qr.moduleSize
        var quiet = qr.quietZone * m
        var spans = qr.darkSpans()
        // Row 0 is one run of 4, row 1 none, row 2 one run of 2, row 3 two runs.
        compare(spans.length, 4)
        compare(spans[0].width, 4 * m)
        compare(spans[0].y, quiet)
        compare(spans[1].width, 2 * m)
        compare(spans[1].y, quiet + 2 * m)
        compare(spans[2].width, 1 * m)
        compare(spans[3].width, 2 * m)
    }

    function test_qrStaysDarkOnLightInDarkMode() {
        login.darkMode = true
        login.handleMessage(challenge(21))
        var plate = findChild(login, "qrPlate")
        verify(plate !== null)
        compare(plate.color, Qt.rgba(1, 1, 1, 1))
        var qr = findChild(login, "loginQrCode")
        compare(qr.darkColor, Qt.rgba(0, 0, 0, 1))
        compare(qr.lightColor, Qt.rgba(1, 1, 1, 1))
    }

    function test_urlIsOfferedForDevicesWithoutACamera() {
        login.handleMessage(challenge(21))
        verify(login.showingUrl)
        var urlText = findChild(login, "authorizeUrlText")
        verify(urlText !== null)
        verify(urlText.text.indexOf("lichess.org/oauth") !== -1)
    }

    function test_failureExplainsItselfAndOffersARetry() {
        login.handleMessage({type: "LoginFailed", reason: "this reMarkable isn't on a Wi-Fi network yet",
                             request_id: login.signInRequestId})
        compare(login.phase, "failed")
        verify(!login.showingQr)
        verify(login.showingRetry)
        verify(login.statusText().indexOf("Wi-Fi") !== -1)
        var retry = findChild(login, "retryLoginButton")
        verify(retry !== null)
        compare(retry.text, "Try again")
        retry.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "StartLogin")
        compare(login.phase, "starting")
    }

    function test_switchingToTokenEntryReleasesTheCallbackPort() {
        login.handleMessage(challenge(21))
        var manual = findChild(login, "manualEntryButton")
        verify(manual !== null)
        var request = login.signInRequestId
        manual.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "CancelLogin")
        compare(sent[0].request_id, request)
        verify(login.showingTokenEntry)
        verify(!login.showingQr)
    }

    function test_doneTypingDismissesManualTokenKeyboard() {
        login.showManualEntry()
        sent = []
        var token = findChild(login, "tokenField")
        var done = findChild(login, "tokenKeyboardDoneButton")
        verify(token !== null)
        verify(done !== null)

        token.forceActiveFocus()
        verify(login.keyboardActive)
        verify(done.editing)
        done.clicked()
        verify(!login.keyboardActive)
    }

    function test_rejectedTokenSurfacesTheReason() {
        login.showManualEntry()
        findChild(login, "tokenField").text = "fixture"
        login.saveToken()
        login.handleMessage({type: "LoginFailed", reason: "Unauthorized", request_id: login.signInRequestId})
        compare(login.phase, "failed")
        verify(login.errorMessage.indexOf("Unauthorized") !== -1)
    }

    function test_completedSignInShowsProgressRatherThanTheQr() {
        login.handleMessage(challenge(21))
        login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        compare(login.phase, "verifying")
        verify(!login.showingQr)
        verify(login.statusText().indexOf("Signing you in") !== -1)
    }

    function test_manualVerificationBlocksDuplicatesAndKeepsMethodSwitchAvailable() {
        login.showManualEntry()
        findChild(login, "tokenField").text = " fixture "
        var save = findChild(login, "saveTokenButton")
        var scan = findChild(login, "backToScanButton")
        save.clicked()
        var request = login.signInRequestId
        compare(sent[sent.length - 1], {type: "SaveToken", token: "fixture", request_id: request})
        verify(!save.enabled && scan.enabled)
        var count = sent.length
        login.saveToken()
        compare(sent.length, count)

        login.handleMessage({type: "SignInReady", request_id: request})
        compare(sent[sent.length - 1], {type: "CompleteSignIn", request_id: request})
        verify(!scan.enabled)
        login.handleMessage({type: "LoginFailed", reason: "Could not save", request_id: request})
        verify(save.enabled && scan.enabled)
        compare(login.errorMessage, "Could not save")
    }

    function test_startingOverClearsTheExpiredCode() {
        login.handleMessage(challenge(21))
        login.startLogin()
        compare(login.phase, "starting")
        compare(login.qrModules, 0)
        compare(login.authorizeUrl, "")
        verify(!login.showingQr)
    }

    function test_newCodeButtonRequestsAFreshChallenge() {
        login.handleMessage(challenge(21))
        var previous = login.signInRequestId
        var button = findChild(login, "newCodeButton")
        verify(button !== null)
        verify(button.enabled)
        button.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "StartLogin")
        verify(login.signInRequestId > previous)
        compare(login.phase, "starting")
        verify(!login.showingQr)
    }

    // Step 2 never contradicts the slot beside it (round 201): once sign-in
    // failed, or Lichess asked to wait before a code came, it points to Try
    // again instead of "The code appears below in a moment." or "The code
    // works for 5 minutes.", and a fresh code brings the lifetime back.
    function test_theCodeStepFollowsAFailureOrAWait() {
        function stepDetail() {
            var details = []
            function walk(item) {
                if (!item) return
                if (item.objectName === "loginStepDetail") details.push(item.text)
                for (var i = 0; i < item.children.length; i++) walk(item.children[i])
            }
            walk(login)
            return details.filter(function(text) {
                return text.indexOf("code") !== -1
            })
        }
        compare(stepDetail(), ["The code appears below in a moment."])
        login.handleMessage(challenge(21))
        compare(stepDetail(), ["The code works for 5 minutes."])
        login.handleMessage({type: "LoginFailed", reason: "The sign-in code expired",
                             request_id: login.signInRequestId})
        compare(login.phase, "failed")
        compare(stepDetail(), ["Try again shows a new code."])
        findChild(login, "retryLoginButton").clicked()
        compare(login.phase, "starting")
        compare(stepDetail(), ["The code appears below in a moment."])
        login.signInCoolingDown = true
        compare(stepDetail(), ["Try again shows a new code."])
        login.signInCoolingDown = false
        login.handleMessage(challenge(21))
        compare(stepDetail(), ["The code works for 5 minutes."])
    }

    function test_newCodeWaitsOutASignInCooldown() {
        login.handleMessage(challenge(21))
        login.signInCoolingDown = true
        var button = findChild(login, "newCodeButton")
        verify(!button.enabled)
        login.signInCoolingDown = false
        verify(button.enabled)
    }

    // The ~300-character link no longer competes with the code on the page;
    // it is one tap away and closes itself once that code is spent.
    function test_linkOpensOnRequestAndClosesWithTheCode() {
        login.handleMessage(challenge(21))
        verify(login.showingUrl)
        verify(!login.showingLink)
        var url = findChild(login, "authorizeUrlText")
        compare(url.text, login.authorizeUrl)

        findChild(login, "showSignInLinkButton").clicked()
        verify(login.showingLink)
        var dialog = findChild(login, "signInLinkDialog")
        dialog.dismissed()
        verify(!login.showingLink)

        findChild(login, "showSignInLinkButton").clicked()
        verify(login.showingLink)
        login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        verify(!login.showingLink)
        compare(login.linkRequested, false)
        // A later code starts with the link closed again.
        login.startLogin()
        login.handleMessage(challenge(21))
        verify(login.showingUrl && !login.showingLink)
    }

    function test_codeLifetimeComesFromTheChallenge() {
        compare(login.codeLifetimeText(), "The code appears below in a moment.")
        login.handleMessage(challenge(21))
        compare(login.codeLifetimeSecs, 300)
        compare(login.codeLifetimeText(), "The code works for 5 minutes.")
        // Whole minutes, rounded; under a minute and a half reads as one.
        var lifetimes = [[60, "The code works for about a minute."], [89, "The code works for about a minute."],
                         [90, "The code works for 2 minutes."], [120, "The code works for 2 minutes."],
                         [600, "The code works for 10 minutes."]]
        for (var i = 0; i < lifetimes.length; ++i) {
            login.codeLifetimeSecs = lifetimes[i][0]
            compare(login.codeLifetimeText(), lifetimes[i][1], lifetimes[i][0] + " s")
        }
        login.startLogin()
        compare(login.codeLifetimeSecs, 0)
    }

    function stepsIn(name) {
        var container = findChild(login, name)
        var found = []
        for (var i = 0; i < container.children.length; ++i) {
            if (container.children[i].badgeSize !== undefined) found.push(container.children[i])
        }
        return found
    }

    // Each page's steps read 1, 2, 3, each under its own title.
    function test_stepsReadInOrder() {
        var scan = stepsIn("qrSteps")
        compare(scan.map(function(step) { return step.number }), [1, 2, 3])
        compare(scan.map(function(step) { return step.title }),
                ["Put your phone on the same Wi-Fi", "Scan this code with your phone", "Approve on lichess.org"])
        login.showManualEntry()
        var token = stepsIn("tokenSteps")
        compare(token.map(function(step) { return step.number }), [1, 2, 3])
        compare(token.map(function(step) { return step.title }),
                ["Scan with your phone", "Create the token", "Type it below"])
    }

    // The code's slot says where sign-in stands. Try again is offered only
    // once a code sign-in failed; token entry has its own Sign in.
    function test_theCodeSlotSaysWhereSignInStands() {
        compare(login.phase, "starting")
        compare(login.slotHeading(), "")
        compare(login.slotBody(), "Preparing a sign-in code…")
        verify(!login.showingRetry)

        login.handleMessage(challenge(21))
        var request = login.signInRequestId
        login.handleMessage({type: "LoginVerifying", request_id: request})
        compare(login.slotHeading(), "Signing you in…")
        compare(login.slotBody(), "Lichess approved this tablet. This takes a moment.")
        verify(!login.showingRetry)
        login.handleMessage({type: "SignInReady", request_id: request})
        compare(login.phase, "committing")
        compare(login.slotHeading(), "Signing you in…")
        verify(!login.showingRetry)

        login.handleMessage({type: "LoginFailed", reason: "Could not save", request_id: request})
        compare(login.slotHeading(), "Sign-in didn't finish")
        verify(login.slotBody().indexOf("Could not save") === 0)
        verify(login.showingRetry)
        login.signInCoolingDown = true
        compare(login.slotHeading(), "Lichess asked to wait")
        login.signInCoolingDown = false

        login.showManualEntry()
        verify(!login.showingRetry)
        findChild(login, "tokenField").text = "fixture"
        login.saveToken()
        verify(!login.showingRetry)
        login.handleMessage({type: "LoginFailed", reason: "Unauthorized", request_id: login.signInRequestId})
        compare(login.phase, "failed")
        verify(!login.showingRetry)
    }

    // Sign-in steps only go forward, in the order the backend sends them:
    // a notice that the code was scanned before any code shows, or
    // Lichess's approval before that notice, starts nothing; a code sent
    // again once scanned does not put the code back up; and a code for a
    // typed token's sign-in is no code to show.
    function test_signInStepsOnlyGoForward() {
        login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        compare(login.phase, "starting")
        login.handleMessage(challenge(21))
        var request = login.signInRequestId
        login.handleMessage({type: "SignInReady", request_id: request})
        compare(login.phase, "ready")
        compare(sent.filter(function(message) { return message.type === "CompleteSignIn" }).length, 0)
        login.handleMessage({type: "LoginVerifying", request_id: request})
        compare(login.phase, "verifying")
        login.handleMessage(challenge(25))
        compare(login.phase, "verifying")
        compare(login.qrModules, 21)

        login.showManualEntry()
        findChild(login, "tokenField").text = "fixture"
        login.saveToken()
        compare(login.phase, "verifying")
        login.handleMessage(challenge(25))
        compare(login.phase, "verifying")
        verify(!login.showingQr)
        compare(login.qrModules, 21)
    }

    // A new code asked for while Lichess asks to wait leaves a shown code up;
    // one still being prepared turns into the wait.
    function test_aNewCodeDuringAWaitKeepsWhatIsShown() {
        login.handleMessage(challenge(21))
        login.signInCoolingDown = true
        login.startLogin()
        compare(sent, [])
        compare(login.phase, "ready")
        verify(login.showingQr)

        login.signInCoolingDown = false
        login.startLogin()
        compare(login.phase, "starting")
        sent = []
        login.signInCoolingDown = true
        login.startLogin()
        compare(sent, [])
        compare(login.phase, "failed")
        compare(login.slotHeading(), "Lichess asked to wait")
    }

    // A reason that came with the failure outlasts the wait starting; the
    // wait's end clears it. A typing mistake on the token page is no wait's.
    function test_aFailureKeepsItsReasonWhenTheWaitBegins() {
        login.handleMessage({type: "LoginFailed", reason: "Lichess asked to wait a minute",
                             request_id: login.signInRequestId})
        login.signInCoolingDown = true
        compare(login.errorMessage, "Lichess asked to wait a minute")
        compare(login.statusText(), "Lichess asked to wait a minute")
        login.signInCoolingDown = false
        compare(login.errorMessage, "")

        login.showManualEntry()
        findChild(login, "tokenField").text = ""
        login.saveToken()
        compare(login.errorMessage, "Enter a personal access token.")
        login.signInCoolingDown = true
        login.signInCoolingDown = false
        compare(login.errorMessage, "Enter a personal access token.")
    }

    // Lichess named no wait: the screen says it is limiting sign-in.
    function test_aWaitWithoutWordsSaysLichessIsLimiting() {
        login.signInCooldownMessage = ""
        compare(login.waitMessage, "Lichess is limiting sign-in requests.")
        login.signInCooldownMessage = "Lichess asked to wait 2 minutes."
        compare(login.waitMessage, "Lichess asked to wait 2 minutes.")
        login.signInCooldownMessage = ""
    }

    // While Lichess finishes a sign-in, neither a new code nor token entry
    // starts over it.
    function test_aCommittingSignInIsNotStartedOver() {
        login.handleMessage(challenge(21))
        var request = login.signInRequestId
        login.handleMessage({type: "LoginVerifying", request_id: request})
        login.handleMessage({type: "SignInReady", request_id: request})
        compare(login.phase, "committing")
        sent = []
        login.startLogin()
        login.showManualEntry()
        compare(sent, [])
        compare(login.phase, "committing")
        compare(login.signInRequestId, request)
        verify(!login.manualEntry)
    }

    // The app's first request is number 1, and a sign-in begun with it is
    // the one main.qml takes the account from once Lichess has answered.
    function test_theAppsFirstCodeSignsIn() {
        var fresh = []
        var count = 0
        var screen = createTemporaryObject(freshLogin, login)
        screen.backendSender = function(msg) { fresh.push(msg) }
        screen.nextRequestId = function() { return ++count }
        compare(fresh, [{type: "StartLogin", request_id: 1}])
        verify(!screen.acceptsCommittedSignIn({type: "TokenVerified", request_id: 1}))
        var first = challenge(21)
        first.request_id = 1
        screen.handleMessage(first)
        screen.handleMessage({type: "LoginVerifying", request_id: 1})
        verify(!screen.acceptsCommittedSignIn({type: "TokenVerified", request_id: 1}))
        screen.handleMessage({type: "SignInReady", request_id: 1})
        compare(fresh[fresh.length - 1], {type: "CompleteSignIn", request_id: 1})
        verify(screen.acceptsCommittedSignIn({type: "TokenVerified", request_id: 1}))
        verify(!screen.acceptsCommittedSignIn({type: "TokenVerified", request_id: 2}))
        verify(!screen.acceptsCommittedSignIn({type: "TokenVerified"}))
    }

    // main.qml hands over the sender, then the request numbers. The screen
    // asks for one code; switching to a token cancels it, the app's very
    // first request included.
    function test_switchingToATokenCancelsOnlyALiveCode() {
        var fresh = []
        var count = 0
        var screen = createTemporaryObject(freshLogin, login)
        screen.backendSender = function(msg) { fresh.push(msg) }
        compare(fresh, [])
        screen.nextRequestId = function() { return ++count }
        compare(fresh, [{type: "StartLogin", request_id: 1}])
        // Handing either over again does not start over.
        screen.backendSender = function(msg) { fresh.push(msg) }
        screen.nextRequestId = function() { return ++count }
        compare(fresh.length, 1)
        var first = challenge(21)
        first.request_id = 1
        screen.handleMessage(first)
        compare(screen.phase, "ready")
        screen.showManualEntry()
        compare(fresh, [{type: "StartLogin", request_id: 1}, {type: "CancelLogin", request_id: 1}])
        // A late reply to the cancelled code leaves the token page alone.
        screen.handleMessage({type: "LoginFailed", reason: "Sign-in was cancelled", request_id: 1})
        compare(screen.phase, "idle")
        compare(screen.errorMessage, "")

        // A failed sign-in has nothing left to cancel.
        login.handleMessage({type: "LoginFailed", reason: "Timed out", request_id: login.signInRequestId})
        login.showManualEntry()
        compare(sent, [])
        verify(login.manualEntry)
    }

    // An empty token asks for one and sends nothing.
    function test_anEmptyTokenAsksForOne() {
        login.showManualEntry()
        sent = []
        findChild(login, "tokenField").text = "   "
        login.saveToken()
        compare(sent, [])
        compare(login.errorMessage, "Enter a personal access token.")
        compare(login.phase, "idle")
    }

    // The first code arrives with its link closed, as every later one does.
    function test_theFirstCodeArrivesWithItsLinkClosed() {
        var fresh = []
        var screen = createTemporaryObject(freshLogin, login)
        screen.backendSender = function(msg) { fresh.push(msg) }
        screen.nextRequestId = function() { return ++sequence }
        var code = challenge(21)
        code.request_id = screen.signInRequestId
        screen.handleMessage(code)
        verify(screen.showingUrl)
        verify(!screen.showingLink)
    }

    // A challenge that lacks a part offers none of it.
    function test_aChallengeWithoutItsPartsOffersNoneOfThem() {
        login.handleMessage({type: "LoginChallenge", request_id: login.signInRequestId})
        compare(login.phase, "ready")
        verify(!login.showingQr)
        verify(!login.showingUrl)
        compare(login.codeLifetimeText(), "The code appears below in a moment.")

        login.startLogin()
        var noLink = challenge(21)
        delete noLink.authorize_url
        login.handleMessage(noLink)
        verify(login.showingQr)
        verify(!login.showingUrl)
    }

    // A reply to a code the screen has moved on from is left alone.
    function test_aReplyToAnEarlierCodeIsIgnored() {
        var earlier = login.signInRequestId
        login.startLogin()
        verify(login.signInRequestId !== earlier)
        var stale = challenge(21)
        stale.request_id = earlier
        login.handleMessage(stale)
        compare(login.phase, "starting")
        login.handleMessage({type: "LoginFailed", reason: "Timed out", request_id: earlier})
        compare(login.phase, "starting")
    }

    function test_failureReadsAsASentenceThatKeepsWordsWhole() {
        login.handleMessage({type: "LoginFailed", reason: "this reMarkable isn't on a Wi-Fi network yet",
                             request_id: login.signInRequestId})
        // statusText() keeps the backend's reason as sent; only what is drawn
        // gains a capital and an unbreakable hyphen ("Wi-" / "Fi" otherwise).
        compare(login.statusText(), "this reMarkable isn't on a Wi-Fi network yet")
        compare(findChild(login, "qrStatusText").text, "This reMarkable isn't on a Wi-⁠Fi network yet")
        verify(findChild(login, "qrStatusHeading").text.length > 0)
        var retry = findChild(login, "retryLoginButton")
        verify(retry.highlighted)
        verify(retry.enabled)
    }

    function test_aSpentWaitOnTheCodePageIsNotLeftInRed() {
        var panel = findChild(login, "qrStatusPanel")
        var text = findChild(login, "qrStatusText")
        var retry = findChild(login, "retryLoginButton")
        // main.qml starts the shared sign-in wait from the reply's retry hint.
        login.signInCoolingDown = true
        login.handleMessage({type: "LoginFailed", reason: "Lichess limited sign-in requests.",
                             request_id: login.signInRequestId})
        compare(text.text, "Lichess limited sign-⁠in requests.")
        verify(!Qt.colorEqual(text.color, theme.errorText))
        verify(!retry.enabled)

        login.signInCoolingDown = false
        // The wait was the whole failure: once it is over nothing is wrong,
        // so the code page invites a retry in plain ink rather than in red.
        compare(login.errorMessage, "")
        compare(text.text, "Try signing in again.")
        verify(!Qt.colorEqual(text.color, theme.errorText))
        verify(!Qt.colorEqual(panel.border.color, theme.errorText))
        verify(retry.enabled)
        sent = []
        retry.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "StartLogin")
    }

    function test_aRealFailureOnTheCodePageStaysRed() {
        login.handleMessage({type: "LoginFailed", reason: "Lichess declined the sign-in.",
                             request_id: login.signInRequestId})
        verify(Qt.colorEqual(findChild(login, "qrStatusText").color, theme.errorText))
        verify(Qt.colorEqual(findChild(login, "qrStatusPanel").border.color, theme.errorText))
    }

    function test_savedSignInNoticeKeepsTheReasonVerbatim() {
        var reason = "Lichess rejected the current sign-in. Sign in again."
        login.handleMessage({type: "TokenInvalid", reason: reason})
        var notice = findChild(login, "savedSignInErrorText")
        compare(notice.text, reason)
        compare(findChild(notice, "loginNoticeLabel").text, "Lichess rejected the current sign-⁠in. Sign in again.")
    }

    function test_qrCanvasIsSampledWithoutSmoothing() {
        login.handleMessage(challenge(21))
        var canvas = findChild(login, "qrCanvas")
        verify(canvas !== null)
        // A linearly filtered texture blurs every module edge whenever the
        // code lands on a half pixel.
        verify(!canvas.smooth)
        var plate = findChild(login, "qrPlate")
        compare(plate.x, Math.floor(plate.x))
        compare(plate.y, Math.floor(plate.y))
    }

    // The same four the QR sign-in asks for (backend oauth::SCOPES): in the
    // link the code opens, and in the typed fallback for a device without a
    // camera.
    function test_tokenModeListsTheExactScopes() {
        login.showManualEntry()
        var wanted = ["board:play", "challenge:read", "challenge:write", "preference:read"]
        compare(login.tokenScopes, wanted)
        var link = findChild(login, "tokenLinkText")
        verify(link !== null)
        verify(link.text.indexOf("lichess.org/") !== -1)
        verify(link.text.replace(/⁠/g, "").indexOf("lichess.org/account/oauth/token/create") !== -1)
        for (var i = 0; i < wanted.length; ++i) {
            verify(link.text.indexOf(wanted[i]) !== -1, wanted[i])
            verify(login.tokenCreateUrl.indexOf("scopes%5B%5D=" + wanted[i]) !== -1, wanted[i])
        }
    }

    function test_tokenCodeOpensThePrefilledTokenPage() {
        verify(login.tokenQr === null)
        login.showManualEntry()
        compare(login.tokenCreateUrl,
                "https://lichess.org/account/oauth/token/create?scopes%5B%5D=board:play" +
                "&scopes%5B%5D=challenge:read&scopes%5B%5D=challenge:write" +
                "&scopes%5B%5D=preference:read&description=reMarkable")
        // Exactly that link, encoded at the backend crate's level M.
        var expected = QrEncode.encode(login.tokenCreateUrl)
        verify(login.tokenQr !== null)
        compare(login.tokenQr.size, expected.size)
        compare(login.tokenQr.rows, expected.rows)
        var qr = findChild(login, "tokenQrCode")
        compare(qr.moduleCount, expected.size)
        compare(qr.rows, expected.rows)
        compare(qr.quietZone, 4)
        compare(qr.totalModules, expected.size + 8)
        verify(qr.moduleSize >= theme.loginQrModuleMin && qr.moduleSize <= theme.loginQrModuleMax)
        compare(qr.width, qr.moduleSize * qr.totalModules)
        // Leaving token entry doesn't repaint the code the next time.
        login.startLogin()
        verify(login.tokenQr === null)
        login.showManualEntry()
        compare(login.tokenQr.rows, expected.rows)
    }

    function test_tokenCodeStaysDarkOnLightInDarkMode() {
        login.darkMode = true
        login.showManualEntry()
        var plate = findChild(login, "tokenQrPlate")
        compare(plate.color, Qt.rgba(1, 1, 1, 1))
        var qr = findChild(login, "tokenQrCode")
        compare(qr.darkColor, Qt.rgba(0, 0, 0, 1))
        compare(qr.lightColor, Qt.rgba(1, 1, 1, 1))
        var canvas = findChild(qr, "qrCanvas")
        verify(!canvas.smooth)
    }

    function test_tokenErrorsSayWhatToDoNext_data() {
        return [
            {tag: "missing permission", reason: "Create a Lichess token with Board play (board:play) permission.",
             tone: "error", hint: "The code above makes a new token with it ticked."},
            {tag: "rejected", reason: "Lichess rejected this sign-in. Check the token and its permissions.",
             tone: "error", hint: "Check each character, or scan the code for a new token."},
            {tag: "network", reason: "Could not verify your sign-in. Check your connection and try again.",
             tone: "error", hint: ""},
            {tag: "rate limited", reason: "Lichess limited sign-in requests.", wait: true,
             tone: "wait", hint: "Sign in unlocks when the wait is over."},
            {tag: "maintenance", reason: "Lichess sign-in is temporarily unavailable.", wait: true,
             tone: "wait", hint: "Sign in unlocks when the wait is over."}
        ]
    }

    function test_tokenErrorsSayWhatToDoNext(data) {
        login.showManualEntry()
        findChild(login, "tokenField").text = "fixture"
        login.saveToken()
        // main.qml starts the shared sign-in wait from the reply's retry hint.
        if (data.wait) login.signInCoolingDown = true
        login.handleMessage({type: "LoginFailed", reason: data.reason, request_id: login.signInRequestId})
        var notice = findChild(login, "tokenErrorText")
        compare(notice.text, data.reason)
        compare(notice.tone, data.tone)
        compare(notice.detail, data.hint)
        // The notice takes the typed-link slot instead of adding a row.
        // (Effective visibility is always false in this hidden window, so
        // the slot is checked through the screen's own state and heights.)
        var slot = findChild(login, "tokenHelp")
        verify(login.showingTokenNotice)
        compare(slot.height, notice.height)
        verify(findChild(login, "saveTokenButton").enabled === !data.wait)

        login.signInCoolingDown = false
        if (data.wait) {
            // A wait that is over is no longer a problem to show.
            compare(login.errorMessage, "")
            verify(!login.showingTokenNotice)
            compare(slot.height, findChild(login, "tokenLinkText").height)
        } else {
            compare(login.errorMessage, data.reason)
            verify(login.showingTokenNotice)
        }
    }

    function test_signedOutReplyIsNotARejection() {
        login.handleMessage({type: "TokenInvalid", reason: "no token saved"})
        compare(login.savedSignInError, "")
        var reason = "Lichess rejected the current sign-in. Sign in again."
        login.handleMessage({type: "TokenInvalid", reason: reason})
        compare(login.savedSignInError, reason)
        // A stray reply after it doesn't erase the real reason.
        login.handleMessage({type: "TokenInvalid", reason: "no token saved"})
        compare(login.savedSignInError, reason)
        login.savedSignInError = ""
    }

    function test_tokenModeOffersTheOtherSignIn() {
        login.showManualEntry()
        var other = findChild(login, "backToScanButton")
        compare(other.text, "Sign in without a token")
        sent = []
        other.clicked()
        compare(sent.length, 1)
        compare(sent[0].type, "StartLogin")
        verify(!login.showingTokenEntry)
    }
}

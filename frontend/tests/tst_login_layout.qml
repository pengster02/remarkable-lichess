import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Sign-in layout on the Paper Pro Move canvas: 954 px wide, 1696 px tall less
// the persistent 96 px top bar. Shown, so geometry and visibility are real.
TestCase {
    id: testCase
    name: "LoginLayout"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var sent: []
    property int sequence: 0

    Theme {
        id: theme
    }

    // Stands in for main.qml's Loader under the top bar. LoginScreen fills its
    // parent, so a size set on the screen itself would be ignored.
    Item {
        y: theme.topBarHeight
        width: 954
        height: 1696 - theme.topBarHeight

        LoginScreen {
            id: login
            backendSender: function(msg) { sent.push(msg) }
            nextRequestId: function() { return ++sequence }
        }
    }

    // A real sign-in URL encodes to 73 modules (version 14, level M).
    function challenge(size) {
        var rows = []
        for (var y = 0; y < size; ++y) {
            var row = ""
            for (var x = 0; x < size; ++x) row += ((x * 7 + y * 3) % 5 < 2) ? "1" : "0"
            rows.push(row)
        }
        return {type: "LoginChallenge", authorize_url: "https://lichess.org/oauth?response_type=code",
                qr_size: size, qr_rows: rows, expires_in_secs: 300, request_id: login.signInRequestId}
    }

    // A test that turns the surface puts it back even when it fails, so the
    // tests after it see the Move's portrait canvas.
    function cleanup() {
        login.errorMessage = ""
        testCase.width = 954
        testCase.height = 1696
        login.parent.width = 954
        login.parent.height = 1696 - theme.topBarHeight
    }

    function init() {
        login.signInCoolingDown = false
        login.savedSignInError = ""
        login.phase = "idle"
        login.startLogin()
        sent = []
    }

    function pager() {
        return findChild(login, "loginPager")
    }

    function topOf(name) {
        var item = findChild(login, name)
        return item.mapToItem(login, 0, 0).y
    }

    function visibleButtons(item, found) {
        found = found || []
        if (!item || !item.visible) return found
        if (item.hasOwnProperty("naturalWidth") && item.hasOwnProperty("critical")) found.push(item)
        var children = item.children || []
        for (var i = 0; i < children.length; ++i) visibleButtons(children[i], found)
        return found
    }

    function verifyOnePageWithTouchTargets(state) {
        // The state may already be drawn, and an unchanged scene draws no new
        // frame: wait briefly for one without requiring it, then for the layout.
        waitForRendering(login, 500)
        tryVerify(function() { return !pager().pagingNeeded }, 5000, state + " should fit one page")
        var buttons = visibleButtons(login)
        verify(buttons.length > 0)
        for (var i = 0; i < buttons.length; ++i) {
            verify(buttons[i].height >= theme.touchTarget, state + ": " + buttons[i].text)
            verify(buttons[i].width >= theme.touchTarget, state + ": " + buttons[i].text)
            verify(buttons[i].contentItem.implicitWidth <= buttons[i].width - buttons[i].leftPadding -
                   buttons[i].rightPadding + 1, state + ": label fits " + buttons[i].text)
        }
    }

    function test_theCodeIsTheLargestThingOnThePage() {
        login.handleMessage(challenge(73))
        verify(login.showingQr)
        var qr = findChild(login, "loginQrCode")
        var plate = findChild(login, "qrPlate")
        verify(plate.visible)
        // 8 px modules on a 229 PPI panel: ~0.9 mm, a ~70 mm code.
        compare(qr.moduleSize, 8)
        compare(qr.width, (73 + 2 * qr.quietZone) * 8)
        verify(plate.width >= login.width * 0.65)
        var left = plate.mapToItem(login, 0, 0).x
        verify(left >= theme.pageSideMargin && left + plate.width <= login.width - theme.pageSideMargin)
        // Centred to the pixel.
        verify(Math.abs(left + plate.width / 2 - login.width / 2) <= 1)
        verifyOnePageWithTouchTargets("code shown")
    }

    // The slot shows the code or the status panel, never both, each centred
    // in it; an empty heading takes no line.
    function verifySlotShows(code, state) {
        var slot = findChild(login, "qrSlot")
        var plate = findChild(login, "qrPlate")
        var panel = findChild(login, "qrStatusPanel")
        compare(plate.visible, code, state + ": code")
        compare(panel.visible, !code, state + ": status panel")
        var shown = code ? plate : panel
        verify(Math.abs(shown.x - (slot.width - shown.width) / 2) <= 1, state + ": centred across")
        verify(Math.abs(shown.y - (slot.height - shown.height) / 2) <= 1, state + ": centred down")
        var heading = findChild(login, "qrStatusHeading")
        compare(heading.visible, !code && login.slotHeading().length > 0, state + ": heading")
    }

    function test_theCodeSlotHoldsItsPlaceAcrossStates() {
        var slotTop = topOf("qrSlot")
        var slotSize = login.qrSlotSize
        var alternativeTop = topOf("manualEntryButton")
        verifyOnePageWithTouchTargets("preparing")
        verifySlotShows(false, "preparing")

        login.handleMessage(challenge(73))
        compare(topOf("qrSlot"), slotTop)
        compare(login.qrSlotSize, slotSize)
        compare(topOf("manualEntryButton"), alternativeTop)
        verifySlotShows(true, "code shown")
        // The link opens over the page in place of the code.
        findChild(login, "showSignInLinkButton").clicked()
        verify(login.showingLink)
        verify(!findChild(login, "qrPlate").visible)
        findChild(login, "signInLinkDialog").dismissed()
        verifySlotShows(true, "link closed")

        login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        verify(findChild(login, "qrStatusPanel").visible)
        compare(topOf("qrSlot"), slotTop)
        compare(topOf("manualEntryButton"), alternativeTop)
        verifyOnePageWithTouchTargets("verifying")
        verifySlotShows(false, "verifying")

        login.handleMessage({type: "LoginFailed", request_id: login.signInRequestId,
                             reason: "Could not verify your sign-in. Check your connection and try again."})
        compare(topOf("qrSlot"), slotTop)
        compare(topOf("manualEntryButton"), alternativeTop)
        verify(findChild(login, "retryLoginButton").visible)
        verifyOnePageWithTouchTargets("failed")
        verifySlotShows(false, "failed")
    }

    function test_aRejectedSavedSignInStillFitsAScannableCode() {
        login.savedSignInError = "Lichess rejected the current sign-in. Sign in again."
        login.handleMessage(challenge(73))
        verify(findChild(login, "savedSignInErrorText").visible)
        verify(findChild(login, "loginQrCode").moduleSize >= 5)
        verifyOnePageWithTouchTargets("saved sign-in rejected")
        // In portrait the notice sits under the title, which keeps the width.
        var header = rectOf("loginPageHeader")
        verify(rectOf("savedSignInErrorText").y >= header.bottom - 0.5)
        compare(header.width, pager().width)
    }

    function test_cooldownExplainsTheWaitInPlace() {
        login.signInCoolingDown = true
        login.signInCooldownMessage = "Lichess is limiting sign-in requests."
        login.phase = "failed"
        verify(findChild(login, "qrStatusPanel").visible)
        compare(findChild(login, "qrStatusText").text, "Lichess is limiting sign-⁠in requests.")
        verify(!findChild(login, "retryLoginButton").enabled)
        verify(findChild(login, "qrWaitHint").visible)
        verifyOnePageWithTouchTargets("cooldown")
        // Once the wait is over, Try again works and the hint goes.
        login.signInCoolingDown = false
        verify(findChild(login, "retryLoginButton").enabled)
        verify(!findChild(login, "qrWaitHint").visible)
    }

    // The on-screen keyboard rises from the bottom edge. Keep the field, its
    // Done button and Sign in in the upper two thirds of the full canvas.
    function test_tokenEntryKeepsItsActionsAboveTheKeyboard() {
        login.showManualEntry()
        var field = findChild(login, "tokenField")
        field.forceActiveFocus()
        verify(findChild(login, "tokenKeyboardDoneButton").visible)
        var save = findChild(login, "saveTokenButton")
        var bottom = save.mapToItem(login, 0, save.height).y + theme.topBarHeight
        verify(bottom <= 1696 * 2 / 3, "Sign in ends at " + bottom)
        verifyOnePageWithTouchTargets("token entry")
        login.dismissKeyboard()

        login.errorMessage = "Create a Lichess token with Board play (board:play) permission."
        verify(findChild(login, "tokenErrorText").visible)
        verifyOnePageWithTouchTargets("token error")
    }

    function rectOf(name) {
        var item = findChild(login, name)
        var origin = item.mapToItem(login, 0, 0)
        return {x: origin.x, y: origin.y, width: item.width, height: item.height,
                right: origin.x + item.width, bottom: origin.y + item.height}
    }

    // The token code shares the top of the page with the steps it belongs
    // to: beside them, inside the margins, and at a size phones read.
    function test_tokenCodeSitsBesideItsSteps() {
        login.showManualEntry()
        verify(waitForRendering(login))
        var qr = findChild(login, "tokenQrCode")
        var plate = rectOf("tokenQrPlate")
        var steps = rectOf("tokenSteps")
        var link = rectOf("tokenLinkText")
        // 6 px modules with the page header above: a ~40 mm code.
        verify(qr.moduleSize >= 6, "module " + qr.moduleSize)
        compare(plate.width, qr.totalModules * qr.moduleSize)
        compare(plate.x, Math.floor(plate.x))
        compare(plate.y, Math.floor(plate.y))
        compare(plate.right, login.width - theme.pageSideMargin)
        verify(steps.x >= theme.pageSideMargin && steps.right < plate.x)
        // The steps never make the row taller than the code.
        verify(steps.height <= plate.height, steps.height + " > " + plate.height)
        compare(steps.y, plate.y)
        // The typed link and the field follow below the code.
        verify(link.y >= plate.bottom && link.bottom <= rectOf("tokenField").y)
        verify(findChild(login, "tokenLinkText").visible)
        verifyOnePageWithTouchTargets("token code")
    }

    // Turning moves the actions between the page's bottom and the steps (a
    // `parent` binding): turning back puts every item where it was, in its
    // order, without a binding loop.
    function test_turningPutsTheSignInPagesBack_data() {
        return [{tag: "scan", token: false}, {tag: "token", token: true},
                {tag: "scan with a saved sign-in rejected", token: false,
                 saved: "Lichess no longer accepts the saved sign-in. Sign in again."}]
    }

    function test_turningPutsTheSignInPagesBack(data) {
        failOnWarning(/Binding loop/)
        if (data.saved) login.savedSignInError = data.saved
        login.handleMessage(challenge(73))
        if (data.token) login.showManualEntry()
        verify(waitForRendering(login))
        var names = data.token
            ? ["tokenQrPlate", "tokenSteps", "tokenField", "saveTokenButton", "backToScanButton"]
            : ["qrSlot", "qrSteps", "showSignInLinkButton", "newCodeButton", "manualEntryButton",
               "savedSignInErrorText"]
        var before = names.map(function(name) { return rectOf(name) })
        var sizes = [[1696, 954], [954, 1696], [2160, 1620], [954, 1696]]
        for (var i = 0; i < sizes.length; ++i) {
            testCase.width = sizes[i][0]
            testCase.height = sizes[i][1]
            login.parent.width = sizes[i][0]
            login.parent.height = sizes[i][1] - theme.topBarHeight
            verify(waitForRendering(login))
            verifyOnePageWithTouchTargets(data.tag + " at " + sizes[i][0] + "x" + sizes[i][1])
        }
        for (var j = 0; j < names.length; ++j) {
            var after = rectOf(names[j])
            compare(after.x, before[j].x, names[j] + " x")
            compare(after.y, before[j].y, names[j] + " y")
            compare(after.width, before[j].width, names[j] + " width")
            compare(after.height, before[j].height, names[j] + " height")
        }
    }

    // A landscape surface (a keyboard folio) stacked the steps, the code and
    // the actions on two pages: the code was on the second. The code sits
    // beside the steps, with the other ways to sign in under them, and keeps
    // the page's height, in every state the code's slot shows.
    function test_landscapeScanCodeSitsBesideItsSteps_data() {
        return [{tag: "the Move", width: 1696, height: 954},
                {tag: "Paper Pro", width: 2160, height: 1620},
                {tag: "reMarkable 2", width: 1872, height: 1404},
                {tag: "the Move after a saved sign-in was rejected", width: 1696, height: 954,
                 saved: "Lichess no longer accepts the saved sign-in. Sign in again."},
                {tag: "the Move while signing in", width: 1696, height: 954, verifying: true},
                {tag: "the Move after a failure", width: 1696, height: 954,
                 failure: "Could not verify your sign-in. Check your connection and try again."},
                {tag: "the Move after a bot account's refusal", width: 1696, height: 954, failure: botRefusal}]
    }

    function test_landscapeScanCodeSitsBesideItsSteps(data) {
        testCase.width = data.width
        testCase.height = data.height
        login.parent.width = data.width
        login.parent.height = data.height - theme.topBarHeight
        if (data.saved) login.savedSignInError = data.saved
        login.handleMessage(challenge(73))
        if (data.verifying)
            login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        if (data.failure)
            login.handleMessage({type: "LoginFailed", request_id: login.signInRequestId, reason: data.failure})
        verify(waitForRendering(login))
        verifyOnePageWithTouchTargets(data.tag)
        var slot = rectOf("qrSlot")
        var steps = rectOf("qrSteps")
        compare(slot.y, steps.y, "the code starts beside the steps")
        verify(slot.x >= steps.right, "code at " + slot.x + ", steps end at " + steps.right)
        verify(slot.right <= login.width - theme.pageSideMargin + 0.5)
        var manual = rectOf("manualEntryButton")
        verify(manual.y >= steps.bottom && manual.right <= slot.x, "other sign-in under the steps")
        if (!data.verifying && !data.failure) {
            var link = rectOf("showSignInLinkButton")
            verify(link.y >= steps.bottom && link.bottom <= manual.y, "code actions under the steps")
        }
        compare(manual.bottom, slot.bottom, "the actions level with the bottom of the code")
        // A notice sits beside the title; with none, the title keeps the width.
        var header = rectOf("loginPageHeader")
        if (data.saved) {
            var notice = rectOf("savedSignInErrorText")
            compare(notice.y, header.y)
            verify(notice.x >= header.right, "notice at " + notice.x + ", title ends at " + header.right)
        } else {
            compare(header.width, pager().width)
        }
        if (!data.verifying && !data.failure)
            verify(findChild(login, "loginQrCode").moduleSize >= 6,
                   "modules " + findChild(login, "loginQrCode").moduleSize)
    }

    // A landscape surface (a keyboard folio) is too short for the steps,
    // the code, the field and Sign in under the title: the first page showed
    // the title alone. The field and Sign in sit beside the steps and code,
    // so the whole page, the other sign-in included, shows at once, with
    // the steps on one line each and the code at a size phones read.
    function test_landscapeTokenEntryShowsAtOnce_data() {
        return [{tag: "the Move", width: 1696, height: 954},
                {tag: "Paper Pro", width: 2160, height: 1620},
                {tag: "reMarkable 2", width: 1872, height: 1404},
                {tag: "the Move with an error", width: 1696, height: 954,
                 error: "Lichess rejected this sign-in. Check the token and its permissions."}]
    }

    function test_landscapeTokenEntryShowsAtOnce(data) {
        var host = login.parent
        testCase.width = data.width
        testCase.height = data.height
        host.width = data.width
        host.height = data.height - theme.topBarHeight
        login.showManualEntry()
        if (data.error) login.errorMessage = data.error
        verify(waitForRendering(login))
        verifyOnePageWithTouchTargets(data.tag)
        verify(findChild(login, "backToScanButton").visible)
        var plate = rectOf("tokenQrPlate")
        var steps = rectOf("tokenSteps")
        verify(steps.right < plate.x)
        compare(rectOf("tokenForm").y, plate.y, "the form starts beside the code")
        for (var name of ["tokenField", "saveTokenButton"]) {
            var item = rectOf(name)
            verify(item.x >= plate.right, name + " at " + item.x + ", code ends at " + plate.right)
            verify(item.right <= login.width - theme.pageSideMargin + 0.5, name)
        }
        // The other sign-in sits under the steps, left of the code.
        var back = rectOf("backToScanButton")
        verify(back.y >= steps.bottom && back.right <= plate.x, "other sign-in under the steps")
        compare(back.bottom, plate.bottom, "other sign-in level with the bottom of the code")
        // One line each: three badges and the gaps between them.
        verify(steps.height <= 3 * 60 + 2 * theme.spacingSmall, "steps " + steps.height)
        verify(findChild(login, "tokenQrCode").moduleSize >= 7)
        if (data.error) verify(findChild(login, "tokenErrorText").visible)
        else verify(findChild(login, "tokenLinkText").visible)
    }

    // Turned, switching between the code and a token moves the other way to
    // sign in beside the steps. From Qt 6.9 a column stops drawing a hidden
    // row and passes touches by it, and a row moved into another column
    // while it became shown stayed that way: blank and dead. Every switch
    // here is a real tap, so a control that cannot take one fails.
    function test_turnedSignInSwitchesTakeEveryTap_data() {
        return [{tag: "the Move", width: 1696, height: 954},
                {tag: "Paper Pro", width: 2160, height: 1620},
                {tag: "reMarkable 2", width: 1872, height: 1404}]
    }

    function test_turnedSignInSwitchesTakeEveryTap(data) {
        var host = login.parent
        testCase.width = data.width
        testCase.height = data.height
        host.width = data.width
        host.height = data.height - theme.topBarHeight
        verify(waitForRendering(login))
        function tap(name) {
            var button = findChild(login, name)
            verify(button && button.visible && button.enabled, name + " shown")
            var fired = false
            var mark = function() { fired = true }
            button.clicked.connect(mark)
            mouseClick(button)
            button.clicked.disconnect(mark)
            verify(fired, name + " takes the tap")
            verify(waitForRendering(login))
        }
        tap("manualEntryButton")
        verify(login.manualEntry)
        tap("backToScanButton")
        verify(!login.manualEntry)
        compare(sent[sent.length - 1].type, "StartLogin")
        tap("manualEntryButton")
        verify(login.manualEntry)
    }

    // Opening the keyboard must not move anything: the field, Done typing
    // (beside the field) and Sign in stay put and above the keyboard in
    // every state the form can be in, and the code gives way, never below
    // 4 px modules.
    // A saved sign-in's notice and an attempt's error never show together:
    // every attempt clears the saved one first.
    function test_tokenStatesKeepSignInAboveTheKeyboard_data() {
        return [
            {tag: "empty"},
            {tag: "missing permission", error: "Create a Lichess token with Board play (board:play) permission."},
            {tag: "rejected", error: "Lichess rejected this sign-in. Check the token and its permissions."},
            {tag: "network", error: "Could not verify your sign-in. Check your connection and try again."},
            // The backend refuses a BOT account: lila keeps the Board API from it.
            {tag: "a bot account", error: botRefusal},
            {tag: "rate limited", wait: true},
            {tag: "saved sign-in rejected", saved: "Lichess rejected the current sign-in. Sign in again."},
            {tag: "saved sign-in of a bot account", saved: botRefusal},
            // A sign-out Lichess could not confirm leaves a three-line note,
            // which an attempt keeps: it sits under the form.
            {tag: "unrevoked sign-out", note: unrevokedNote},
            {tag: "unrevoked sign-out and a wait", note: unrevokedNote, wait: true},
            {tag: "unrevoked sign-out and an error", note: unrevokedNote,
             error: "Could not verify your sign-in. Check your connection and try again."}
        ]
    }

    readonly property string botRefusal: "This is a Lichess BOT account, which cannot play on a board. " +
        "Sign in with a regular account."
    readonly property string unrevokedNote: "Signed out. Lichess did not confirm the token was revoked " +
        "— revoke it at lichess.org/account/oauth/token."

    function test_tokenStatesKeepSignInAboveTheKeyboard(data) {
        login.showManualEntry()
        if (data.saved) login.savedSignInError = data.saved
        if (data.note) login.signOutNote = data.note
        if (data.wait) {
            login.signInCoolingDown = true
            login.signInCooldownMessage = "Lichess limited sign-in requests."
        }
        if (data.error) login.errorMessage = data.error
        verify(waitForRendering(login))
        var fieldTop = rectOf("tokenField").y
        var saveTop = rectOf("saveTokenButton").y

        var field = findChild(login, "tokenField")
        field.forceActiveFocus()
        verifyOnePageWithTouchTargets(data.tag)
        var done = rectOf("tokenKeyboardDoneButton")
        var save = rectOf("saveTokenButton")
        verify(findChild(login, "tokenKeyboardDoneButton").visible)
        compare(rectOf("tokenField").y, fieldTop)
        compare(save.y, saveTop)
        compare(done.y, fieldTop)
        compare(done.right, login.width - theme.pageSideMargin)
        verify(rectOf("tokenField").right < done.x)
        var keyboardTop = 1696 - theme.loginKeyboardHeight - theme.topBarHeight
        verify(save.bottom <= keyboardTop, "Sign in ends at " + save.bottom + ", keyboard at " + keyboardTop)
        verify(save.bottom + theme.topBarHeight <= 1696 * 2 / 3)
        var qr = findChild(login, "tokenQrCode")
        verify(qr.moduleSize >= theme.loginQrModuleMin)
        // The steps beside the code never make that row taller than it.
        verify(rectOf("tokenSteps").height <= qr.height, data.tag + ": steps taller than the code")
        if (data.note) {
            verify(findChild(login, "signOutNoteText").visible)
            verify(!findChild(login, "savedSignInErrorText").visible)
            verify(rectOf("signOutNoteText").y >= save.bottom)
        }
        login.dismissKeyboard()
        login.signInCoolingDown = false
        login.signInCooldownMessage = ""
        login.errorMessage = ""
        login.savedSignInError = ""
        login.signOutNote = ""
    }
}

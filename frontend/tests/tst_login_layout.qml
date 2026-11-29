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

    LoginScreen {
        id: login
        width: 954
        height: 1696 - theme.topBarHeight
        backendSender: function(msg) { sent.push(msg) }
        nextRequestId: function() { return ++sequence }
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
        verify(waitForRendering(login))
        verify(!pager().pagingNeeded, state + " should fit one page")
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

    function test_theCodeSlotHoldsItsPlaceAcrossStates() {
        var slotTop = topOf("qrSlot")
        var slotSize = login.qrSlotSize
        var alternativeTop = topOf("manualEntryButton")
        verifyOnePageWithTouchTargets("preparing")

        login.handleMessage(challenge(73))
        compare(topOf("qrSlot"), slotTop)
        compare(login.qrSlotSize, slotSize)
        compare(topOf("manualEntryButton"), alternativeTop)

        login.handleMessage({type: "LoginVerifying", request_id: login.signInRequestId})
        verify(findChild(login, "qrStatusPanel").visible)
        compare(topOf("qrSlot"), slotTop)
        compare(topOf("manualEntryButton"), alternativeTop)
        verifyOnePageWithTouchTargets("verifying")

        login.handleMessage({type: "LoginFailed", request_id: login.signInRequestId,
                             reason: "Could not verify your sign-in. Check your connection and try again."})
        compare(topOf("qrSlot"), slotTop)
        compare(topOf("manualEntryButton"), alternativeTop)
        verify(findChild(login, "retryLoginButton").visible)
        verifyOnePageWithTouchTargets("failed")
    }

    function test_aRejectedSavedSignInStillFitsAScannableCode() {
        login.savedSignInError = "Lichess rejected the current sign-in. Sign in again."
        login.handleMessage(challenge(73))
        verify(findChild(login, "savedSignInErrorText").visible)
        verify(findChild(login, "loginQrCode").moduleSize >= 5)
        verifyOnePageWithTouchTargets("saved sign-in rejected")
    }

    function test_cooldownExplainsTheWaitInPlace() {
        login.signInCoolingDown = true
        login.signInCooldownMessage = "Lichess is limiting sign-in requests."
        login.phase = "failed"
        verify(findChild(login, "qrStatusPanel").visible)
        compare(findChild(login, "qrStatusText").text, "Lichess is limiting sign-⁠in requests.")
        verify(!findChild(login, "retryLoginButton").enabled)
        verifyOnePageWithTouchTargets("cooldown")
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
}

import QtQuick 2.5
import QtTest 1.2
import "LoginSample.js" as Sample

// Sign-in and startup states for the offscreen screenshot harness. Same boot
// and shot helpers as tst_capture.qml, driving the real main.qml through the
// stub AppLoad endpoint. Run with scripts/ui-screenshots.sh, or only these
// with: scripts/ui-screenshots.sh CaptureLogin
TestCase {
    id: testCase
    name: "CaptureLogin"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"

    function boot(dark) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
    }

    function settle() {
        wait(60)
    }

    function shot(name) {
        settle()
        var image = grabImage(app)
        image.save(outDir + "/" + name + ".png")
    }

    function login() {
        return screen.item
    }

    function requireSignIn() {
        endpoint.reply({type: "AuthenticationRequired"})
        return login()
    }

    function showChallenge() {
        var screenItem = requireSignIn()
        endpoint.reply({type: "LoginChallenge", request_id: screenItem.signInRequestId,
                        authorize_url: Sample.authorizeUrl, qr_size: Sample.qrSize,
                        qr_rows: Sample.qrRows, expires_in_secs: 300})
        return screenItem
    }

    function openTokenForm(qr) {
        if (!qr) endpoint.reply({type: "SignInOptions", qr_available: false})
        var screenItem = requireSignIn()
        if (qr) screenItem.showManualEntry()
        return screenItem
    }

    function test_00_startup_checking() {
        boot(false)
        shot("login-00-startup-checking")
    }

    function test_01_startup_checking_dark() {
        boot(true)
        shot("login-01-startup-checking-dark")
    }

    function test_02_startup_failed() {
        boot(false)
        endpoint.reply({type: "AuthenticationCheckFailed",
                        message: "Could not verify your saved Lichess sign-in. Check your connection and try again."})
        shot("login-02-startup-failed")
    }

    function test_03_startup_failed_dark() {
        boot(true)
        endpoint.reply({type: "AuthenticationCheckFailed",
                        message: "Could not verify your saved Lichess sign-in. Check your connection and try again."})
        shot("login-03-startup-failed-dark")
    }

    function test_04_startup_cooldown() {
        boot(false)
        endpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests.",
                        retry_after_ms: 600000})
        shot("login-04-startup-cooldown")
    }

    function test_05_preparing() {
        boot(false)
        requireSignIn()
        shot("login-05-qr-preparing")
    }

    function test_06_qr() {
        boot(false)
        showChallenge()
        shot("login-06-qr")
    }

    function test_07_qr_dark() {
        boot(true)
        showChallenge()
        shot("login-07-qr-dark")
    }

    function test_08_link_dialog() {
        boot(false)
        var screenItem = showChallenge()
        findChild(screenItem, "showSignInLinkButton").clicked()
        shot("login-08-link-dialog")
    }

    function test_09_verifying() {
        boot(false)
        var screenItem = showChallenge()
        endpoint.reply({type: "LoginVerifying", request_id: screenItem.signInRequestId})
        shot("login-09-verifying")
    }

    function test_10_failed() {
        boot(false)
        var screenItem = requireSignIn()
        endpoint.reply({type: "LoginFailed", request_id: screenItem.signInRequestId,
                        reason: "this reMarkable isn't on a Wi-Fi network yet"})
        shot("login-10-failed")
    }

    function test_11_failed_dark() {
        boot(true)
        var screenItem = showChallenge()
        endpoint.reply({type: "LoginFailed", request_id: screenItem.signInRequestId,
                        reason: "The sign-in code expired. Start again."})
        shot("login-11-failed-dark")
    }

    function test_12_cooldown() {
        boot(false)
        endpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests.",
                        retry_after_ms: 600000})
        findChild(screen.item, "differentSignInButton").clicked()
        shot("login-12-qr-cooldown")
    }

    function test_13_saved_sign_in_rejected() {
        boot(false)
        endpoint.reply({type: "TokenInvalid", reason: "Lichess rejected the current sign-in. Sign in again."})
        var screenItem = login()
        endpoint.reply({type: "LoginChallenge", request_id: screenItem.signInRequestId,
                        authorize_url: Sample.authorizeUrl, qr_size: Sample.qrSize,
                        qr_rows: Sample.qrRows, expires_in_secs: 300})
        shot("login-13-qr-saved-rejected")
    }

    function test_14_token_empty() {
        boot(false)
        openTokenForm(true)
        shot("login-14-token")
    }

    function test_15_token_dark() {
        boot(true)
        openTokenForm(true)
        shot("login-15-token-dark")
    }

    function test_16_token_editing() {
        boot(false)
        var screenItem = openTokenForm(true)
        var field = findChild(screenItem, "tokenField")
        field.forceActiveFocus()
        field.text = "lip_AbCdEfGhIjKlMnOp"
        shot("login-16-token-editing")
    }

    function test_17_token_missing() {
        boot(false)
        var screenItem = openTokenForm(true)
        screenItem.saveToken()
        shot("login-17-token-missing")
    }

    function test_18_token_rejected() {
        boot(false)
        var screenItem = openTokenForm(true)
        findChild(screenItem, "tokenField").text = "lip_AbCdEfGhIjKlMnOp"
        screenItem.saveToken()
        endpoint.reply({type: "LoginFailed", request_id: screenItem.signInRequestId,
                        reason: "Create a Lichess token with Board play (board:play) permission."})
        shot("login-18-token-rejected")
    }

    function test_19_token_verifying() {
        boot(false)
        var screenItem = openTokenForm(true)
        findChild(screenItem, "tokenField").text = "lip_AbCdEfGhIjKlMnOp"
        screenItem.saveToken()
        shot("login-19-token-verifying")
    }

    function test_20_token_cooldown() {
        boot(false)
        endpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests.",
                        retry_after_ms: 600000})
        findChild(screen.item, "differentSignInButton").clicked()
        login().showManualEntry()
        shot("login-20-token-cooldown")
    }

    function test_21_qr_unavailable() {
        boot(false)
        openTokenForm(false)
        shot("login-21-qr-unavailable")
    }

    function test_22_qr_unavailable_dark() {
        boot(true)
        openTokenForm(false)
        shot("login-22-qr-unavailable-dark")
    }

    // The tightest token form: the saved sign-in's notice above the steps
    // leaves the code its smallest modules.
    function test_23_token_saved_rejected() {
        boot(false)
        endpoint.reply({type: "TokenInvalid", reason: "Lichess rejected the current sign-in. Sign in again."})
        var screenItem = login()
        screenItem.showManualEntry()
        findChild(screenItem, "tokenField").forceActiveFocus()
        shot("login-23-token-saved-rejected")
    }

    function test_24_token_network_dark() {
        boot(true)
        var screenItem = openTokenForm(true)
        findChild(screenItem, "tokenField").text = "lip_AbCdEfGhIjKlMnOp"
        screenItem.saveToken()
        endpoint.reply({type: "LoginFailed", request_id: screenItem.signInRequestId,
                        reason: "Could not verify your sign-in. Check your connection and try again."})
        shot("login-24-token-network-dark")
    }

    function test_25_token_rejected_editing() {
        boot(false)
        var screenItem = openTokenForm(true)
        var field = findChild(screenItem, "tokenField")
        field.text = "lip_AbCdEfGhIjKlMnOp"
        screenItem.saveToken()
        endpoint.reply({type: "LoginFailed", request_id: screenItem.signInRequestId,
                        reason: "Lichess rejected this sign-in. Check the token and its permissions."})
        field.forceActiveFocus()
        shot("login-25-token-rejected-editing")
    }

    // In token-only mode the backend reports connectivity while the saved
    // sign-in is still being checked; the top bar waits for the check's
    // result, so startup looks as it does in login-00.
    function test_26_startup_top_bar() {
        boot(false)
        endpoint.reply({type: "SignInOptions", qr_available: false})
        endpoint.reply({type: "ConnectivityState", online: false, wifi_connected: true,
                        message: "Can't reach Lichess"})
        shot("login-26-startup-top-bar")
    }
}

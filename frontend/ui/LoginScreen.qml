import QtQuick 2.5
import "LoginText.js" as LoginText

Rectangle {
    id: loginScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: loginScreen.darkMode }
    property var backendSender
    property var nextRequestId
    property bool darkMode: false
    property bool qrSignInAvailable: true
    property bool signInCoolingDown: false
    property string signInCooldownMessage: ""

    property string phase: qrSignInAvailable ? "starting" : "idle"
    property int signInRequestId: 0
    property string authorizeUrl: ""
    property var qrRows: []
    property int qrModules: 0
    property int codeLifetimeSecs: 0
    property string errorMessage: ""
    property string savedSignInError: ""
    property bool manualEntry: !qrSignInAvailable
    // The full link is ~300 characters: shown inline it buried the code, so it
    // opens on request in an in-canvas dialog where it can be read at size.
    property bool linkRequested: false
    readonly property string waitMessage: loginScreen.signInCooldownMessage || "Lichess is limiting sign-in requests."

    // What the screen is showing, named once here instead of repeating the
    // phase comparisons inline on each `visible:` binding. Also the only
    // handle a test has on this: Qt reports every item's effective visibility
    // as false under the offscreen test runner, so asserting on `visible`
    // itself would prove nothing.
    readonly property bool showingQr: qrSignInAvailable && !manualEntry && phase === "ready" && qrModules > 0
    readonly property bool showingRetry: qrSignInAvailable && !manualEntry && (phase === "failed" || phase === "ready")
    // The link is offered whenever the code is; showingLink is the open dialog.
    readonly property bool showingUrl: showingQr && authorizeUrl.length > 0
    readonly property bool showingLink: showingUrl && linkRequested
    readonly property bool showingTokenEntry: manualEntry
    readonly property bool showingScanAlternative: manualEntry && qrSignInAvailable
    readonly property bool keyboardActive: tokenField.activeFocus
    readonly property bool manualPending: manualEntry && (phase === "verifying" || phase === "committing")
    readonly property bool signingIn: phase === "verifying" || phase === "committing"
    readonly property var tokenScopes: ["board:play", "challenge:read", "challenge:write", "preference:read"]

    // The code is the one thing on this screen that has to work from across a
    // desk: whole-pixel modules up to 8 px (~0.9 mm at 229 PPI) keep a typical
    // 73-module sign-in code near 70 mm wide. Below that it shrinks only as
    // far as the page needs, never under 5 px modules.
    readonly property int qrSlotMaximum: 648
    readonly property int qrSlotMinimum: 405
    readonly property real qrFixedHeight: header.height + theme.spacingSmall +
        (savedNotice.visible ? savedNotice.height + theme.spacingSmall : 0) +
        qrSteps.height + theme.spacingMedium + theme.spacingMedium + bottomGroup.height
    readonly property int qrSlotSize: Math.floor(Math.min(pager.width, Math.max(qrSlotMinimum,
        Math.min(qrSlotMaximum, pager.height - qrFixedHeight))))

    function dismissKeyboard() {
        tokenField.focus = false
        loginScreen.forceActiveFocus()
        Qt.inputMethod.hide()
    }

    function codeLifetimeText() {
        if (loginScreen.codeLifetimeSecs <= 0) return "The code appears below in a moment."
        var minutes = Math.round(loginScreen.codeLifetimeSecs / 60)
        if (minutes < 2) return "The code works for about a minute."
        return "The code works for " + minutes + " minutes."
    }

    function slotHeading() {
        if (loginScreen.signInCoolingDown && loginScreen.phase !== "ready") return "Lichess asked to wait"
        if (loginScreen.signingIn) return "Signing you in…"
        if (loginScreen.phase === "failed") return "Sign-in didn't finish"
        return ""
    }

    function slotBody() {
        if (loginScreen.signInCoolingDown) return LoginText.sentence(loginScreen.statusText())
        if (loginScreen.signingIn) return "Lichess approved this tablet. This takes a moment."
        if (loginScreen.phase === "failed") return LoginText.sentence(loginScreen.statusText())
        return "Preparing a sign-in code…"
    }

    // Not Component.onCompleted: backendSender isn't assigned yet at that point
    // (main.qml's Loader.onLoaded runs after the item is constructed -- see
    // GameHistoryScreen's note on the same hazard). This screen is the app's
    // entry point, so nothing else is around to kick the flow off for it.
    onBackendSenderChanged: {
        if (loginScreen.backendSender && loginScreen.nextRequestId && loginScreen.signInRequestId === 0) {
            loginScreen.startLogin()
        }
    }
    onNextRequestIdChanged: {
        if (loginScreen.backendSender && loginScreen.nextRequestId && loginScreen.signInRequestId === 0) {
            loginScreen.startLogin()
        }
    }
    onShowingUrlChanged: if (!loginScreen.showingUrl) loginScreen.linkRequested = false

    // Top bar (main.qml): the app name, in place of the header's old 26 px
    // "Welcome to Lichess" eyebrow. Sign-in has no Back.
    readonly property string navigationTitle: "Lichess"

    // One full-width page, not a card: the code and the steps are the whole
    // job of this screen. Secondary paths sit at the bottom edge where they
    // stay put between states, so only the code slot changes as sign-in
    // progresses. The pager only engages if a long error overflows.
    EinkPagedFlickable {
        id: pager
        objectName: "loginPager"
        anchors.fill: parent
        anchors.leftMargin: theme.pageSideMargin
        anchors.rightMargin: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        anchors.bottomMargin: theme.pageBottomMargin
        contentHeight: loginColumn.height
        onPageNavigationRequested: loginScreen.dismissKeyboard()

        Column {
            id: loginColumn
            width: parent.width

            Column {
                id: topGroup
                width: parent.width
                spacing: theme.spacingSmall

                AppPageHeader {
                    id: header
                    width: parent.width
                    darkMode: loginScreen.darkMode
                    // The mode lives in the title: a detail line would cost
                    // the code its 8 px modules on this canvas.
                    title: loginScreen.showingTokenEntry ? "Sign in with a token" : "Scan to sign in"
                    pieceSource: "../assets/pieces/cburnett/wK.png"
                }

                LoginNotice {
                    id: savedNotice
                    objectName: "savedSignInErrorText"
                    darkMode: loginScreen.darkMode
                    text: loginScreen.savedSignInError
                }

                Column {
                    objectName: "signInCard"
                    width: parent.width
                    spacing: theme.spacingMedium
                    visible: !loginScreen.showingTokenEntry

                    Column {
                        id: qrSteps
                        objectName: "qrSteps"
                        width: parent.width
                        spacing: theme.spacingSmall

                        LoginStep {
                            darkMode: loginScreen.darkMode
                            number: 1
                            title: "Put your phone on the same Wi-Fi"
                        }

                        LoginStep {
                            darkMode: loginScreen.darkMode
                            number: 2
                            title: "Scan this code with your phone"
                            detail: loginScreen.codeLifetimeText()
                        }

                        LoginStep {
                            darkMode: loginScreen.darkMode
                            number: 3
                            title: "Approve on lichess.org"
                            detail: "Lichess may warn that the link back here isn't secure. That's expected: it stays on your Wi-Fi."
                        }
                    }

                    // A fixed square that the code, its progress and its
                    // failures all share, so the page never reflows as the
                    // sign-in moves on -- only this region redraws.
                    Item {
                        id: qrSlot
                        objectName: "qrSlot"
                        width: parent.width
                        height: loginScreen.qrSlotSize

                        // Always black on white, never themed: scanners expect dark
                        // modules on a light field, and inverting it in dark mode is a
                        // decoding risk for no benefit on a screen that never glows.
                        // Whole-pixel position too, so module edges stay hard.
                        Rectangle {
                            objectName: "qrPlate"
                            // Hidden under the link dialog: the code's white
                            // corners would frame the dialog otherwise.
                            visible: loginScreen.showingQr && !loginScreen.showingLink
                            x: Math.floor((qrSlot.width - width) / 2)
                            y: Math.floor((qrSlot.height - height) / 2)
                            width: qrImage.width
                            height: qrImage.height
                            color: "#ffffff"

                            QrCode {
                                id: qrImage
                                objectName: "loginQrCode"
                                rows: loginScreen.qrRows
                                moduleCount: loginScreen.qrModules
                                targetSize: loginScreen.qrSlotSize
                            }
                        }

                        Rectangle {
                            id: statusPanel
                            objectName: "qrStatusPanel"
                            visible: !loginScreen.showingQr
                            x: Math.floor((qrSlot.width - width) / 2)
                            width: qrSlot.height
                            height: qrSlot.height
                            radius: theme.cardRadius
                            color: "transparent"
                            border.width: 2
                            border.color: loginScreen.phase === "failed" && !loginScreen.signInCoolingDown
                                ? theme.errorText : theme.cardBorder

                            Column {
                                anchors.centerIn: parent
                                width: parent.width - theme.spacingMedium * 2
                                spacing: theme.spacingSmall

                                Text {
                                    objectName: "qrStatusHeading"
                                    visible: text.length > 0
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: LoginText.keepHyphenated(loginScreen.slotHeading())
                                    font.pixelSize: theme.fontLarge
                                    font.bold: true
                                    color: theme.text
                                }

                                Text {
                                    objectName: "qrStatusText"
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    textFormat: Text.PlainText
                                    text: LoginText.keepHyphenated(loginScreen.slotBody())
                                    font.pixelSize: theme.fontBody
                                    color: loginScreen.phase === "failed" && !loginScreen.signInCoolingDown
                                        ? theme.errorText : theme.text
                                }

                                Text {
                                    visible: loginScreen.signInCoolingDown && loginScreen.phase === "failed"
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: "Try again unlocks when the wait is over."
                                    font.pixelSize: theme.fontSmall
                                    color: theme.textMuted
                                }

                                Item {
                                    width: 1
                                    height: theme.spacingXs
                                    visible: retryButton.visible
                                }

                                AppButton {
                                    id: retryButton
                                    objectName: "retryLoginButton"
                                    width: parent.width
                                    visible: loginScreen.showingRetry && loginScreen.phase === "failed"
                                    enabled: !loginScreen.signInCoolingDown
                                    text: "Try again"
                                    highlighted: true
                                    onClicked: loginScreen.startLogin()
                                }
                            }
                        }
                    }
                }

                Column {
                    objectName: "tokenCard"
                    width: parent.width
                    spacing: theme.spacingSmall
                    visible: loginScreen.showingTokenEntry

                    Column {
                        objectName: "tokenSteps"
                        width: parent.width
                        spacing: theme.spacingSmall

                        LoginStep {
                            darkMode: loginScreen.darkMode
                            number: 1
                            title: "On a computer or phone, open"
                            detail: "lichess.org/account/oauth/token/create"
                            detailIsLiteral: true
                        }

                        LoginStep {
                            objectName: "tokenScopes"
                            darkMode: loginScreen.darkMode
                            number: 2
                            title: "Tick these four permissions"
                            // Two per line, so no line starts with a separator.
                            detail: loginScreen.tokenScopes.slice(0, 2).join("  ·  ") + "\n" +
                                loginScreen.tokenScopes.slice(2).join("  ·  ")
                            detailIsLiteral: true
                        }

                        // The field's lip_ placeholder already says what a
                        // token looks like; one line less keeps Sign in clear
                        // of the on-screen keyboard.
                        LoginStep {
                            darkMode: loginScreen.darkMode
                            number: 3
                            title: "Create it, then type it below"
                        }
                    }

                    AppTextField {
                        id: tokenField
                        objectName: "tokenField"
                        width: parent.width
                        font.pixelSize: theme.fontLarge
                        placeholderText: "lip_..."
                        echoMode: TextInput.Password
                        inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                        readOnly: loginScreen.manualPending
                        Keys.onReturnPressed: loginScreen.saveToken()
                        Keys.onEnterPressed: loginScreen.saveToken()
                    }

                    KeyboardDismissButton {
                        objectName: "tokenKeyboardDoneButton"
                        width: parent.width
                        editing: tokenField.activeFocus
                        onDismissRequested: loginScreen.dismissKeyboard()
                    }

                    LoginNotice {
                        objectName: "tokenErrorText"
                        darkMode: loginScreen.darkMode
                        visible: loginScreen.manualEntry && text.length > 0
                        text: loginScreen.errorMessage || (loginScreen.signInCoolingDown ? loginScreen.waitMessage : "")
                    }

                    AppButton {
                        objectName: "saveTokenButton"
                        width: parent.width
                        text: loginScreen.manualPending ? "Verifying token…" : "Sign in"
                        enabled: !loginScreen.manualPending && !loginScreen.signInCoolingDown
                        highlighted: true
                        onClicked: loginScreen.saveToken()
                    }
                }
            }

            // Pushes the other sign-in method to the bottom edge when the page
            // has room, and collapses to a plain gap when it doesn't.
            Item {
                width: 1
                height: Math.max(theme.spacingMedium, pager.height - topGroup.height - bottomGroup.height)
            }

            Column {
                id: bottomGroup
                objectName: "loginAlternatives"
                width: parent.width
                spacing: theme.spacingSmall

                Row {
                    id: codeActions
                    width: parent.width
                    spacing: theme.spacingSmall
                    visible: loginScreen.showingQr

                    AppButton {
                        objectName: "showSignInLinkButton"
                        compact: true
                        width: (codeActions.width - codeActions.spacing) / 2
                        text: "No camera? Show link"
                        onClicked: loginScreen.linkRequested = true
                    }

                    AppButton {
                        objectName: "newCodeButton"
                        compact: true
                        width: (codeActions.width - codeActions.spacing) / 2
                        enabled: !loginScreen.signInCoolingDown
                        text: "Get a new code"
                        onClicked: loginScreen.startLogin()
                    }
                }

                AppButton {
                    objectName: "manualEntryButton"
                    width: parent.width
                    visible: !loginScreen.showingTokenEntry
                    text: "Enter a token instead"
                    enabled: loginScreen.phase !== "committing"
                    onClicked: loginScreen.showManualEntry()
                }

                AppButton {
                    objectName: "backToScanButton"
                    width: parent.width
                    text: "Scan a code instead"
                    visible: loginScreen.showingScanAlternative
                    enabled: loginScreen.phase !== "committing" && !loginScreen.signInCoolingDown
                    onClicked: loginScreen.startLogin()
                }
            }
        }
    }

    AppDialog {
        id: linkDialog
        objectName: "signInLinkDialog"
        anchors.fill: parent
        darkMode: loginScreen.darkMode
        visible: loginScreen.showingLink
        title: "Sign in without a camera"
        onDismissed: loginScreen.linkRequested = false

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: LoginText.keepHyphenated("On a computer or phone on the same Wi-Fi as this tablet, type this link into a browser and approve:")
            font.pixelSize: theme.fontLabel
            color: theme.text
        }

        Text {
            objectName: "authorizeUrlText"
            width: parent.width
            wrapMode: Text.WrapAnywhere
            textFormat: Text.PlainText
            text: loginScreen.authorizeUrl
            font.pixelSize: theme.fontLabel
            font.bold: true
            color: theme.text
        }

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: "That's a lot to type. A personal access token is shorter: close this and choose Enter a token instead."
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        footer: AppButton {
            objectName: "closeSignInLinkButton"
            width: parent.width
            text: "Close"
            onClicked: linkDialog.dismissed()
        }
    }

    function statusText() {
        if (loginScreen.signInCoolingDown) return loginScreen.errorMessage || loginScreen.waitMessage
        if (loginScreen.phase === "starting") return "Preparing a sign-in code…"
        if (loginScreen.phase === "verifying" || loginScreen.phase === "committing") return "Signing you in…"
        if (loginScreen.phase === "failed") return loginScreen.errorMessage || "Try signing in again."
        return "Scan to sign in"
    }

    function startLogin() {
        if (!loginScreen.qrSignInAvailable) return
        if (!loginScreen.backendSender || !loginScreen.nextRequestId || loginScreen.phase === "committing") return
        if (loginScreen.signInCoolingDown) {
            if (loginScreen.phase === "starting") loginScreen.phase = "failed"
            return
        }
        loginScreen.dismissKeyboard()
        loginScreen.manualEntry = false
        loginScreen.phase = "starting"
        loginScreen.errorMessage = ""
        loginScreen.savedSignInError = ""
        loginScreen.qrRows = []
        loginScreen.qrModules = 0
        loginScreen.codeLifetimeSecs = 0
        loginScreen.authorizeUrl = ""
        tokenField.text = ""
        loginScreen.signInRequestId = loginScreen.nextRequestId()
        loginScreen.backendSender({type: "StartLogin", request_id: loginScreen.signInRequestId})
    }

    // Stops the backend holding its callback port open for a sign-in nobody is
    // going to finish.
    function showManualEntry() {
        if (loginScreen.manualEntry || loginScreen.phase === "committing") return
        loginScreen.dismissKeyboard()
        var request = loginScreen.signInRequestId
        loginScreen.signInRequestId = 0
        loginScreen.phase = "idle"
        loginScreen.errorMessage = ""
        loginScreen.manualEntry = true
        if (request > 0) loginScreen.backendSender({type: "CancelLogin", request_id: request})
    }

    function saveToken() {
        if (!loginScreen.manualEntry || loginScreen.manualPending || loginScreen.signInCoolingDown) return
        loginScreen.dismissKeyboard()
        var token = tokenField.text.trim()
        if (token.length === 0) {
            loginScreen.errorMessage = "Enter a personal access token."
            return
        }
        loginScreen.errorMessage = ""
        loginScreen.savedSignInError = ""
        loginScreen.phase = "verifying"
        loginScreen.signInRequestId = loginScreen.nextRequestId()
        loginScreen.backendSender({type: "SaveToken", token: token, request_id: loginScreen.signInRequestId})
    }

    function acceptsCommittedSignIn(msg) {
        return loginScreen.phase === "committing" &&
            loginScreen.signInRequestId > 0 && msg.request_id === loginScreen.signInRequestId
    }

    function handleMessage(msg) {
        if (msg.type === "TokenInvalid") {
            // An automatic QR response can clear the current attempt error.
            // A separate message survives it without blocking either sign-in option.
            loginScreen.savedSignInError = msg.reason || "Lichess rejected the sign-in."
            return
        }
        if (loginScreen.signInRequestId === 0 || msg.request_id !== loginScreen.signInRequestId) return
        if (msg.type === "LoginChallenge") {
            if (loginScreen.manualEntry || loginScreen.phase !== "starting") return
            loginScreen.authorizeUrl = msg.authorize_url || ""
            loginScreen.qrRows = msg.qr_rows || []
            loginScreen.qrModules = msg.qr_size || 0
            loginScreen.codeLifetimeSecs = msg.expires_in_secs || 0
            loginScreen.errorMessage = ""
            loginScreen.phase = "ready"
        } else if (msg.type === "LoginVerifying") {
            if (loginScreen.manualEntry || loginScreen.phase !== "ready") return
            loginScreen.phase = "verifying"
        } else if (msg.type === "SignInReady") {
            if (loginScreen.phase !== "verifying") return
            loginScreen.phase = "committing"
            loginScreen.backendSender({type: "CompleteSignIn", request_id: loginScreen.signInRequestId})
        } else if (msg.type === "LoginFailed") {
            loginScreen.errorMessage = msg.reason || "Sign-in failed"
            loginScreen.phase = "failed"
            loginScreen.signInRequestId = 0
        }
    }
}

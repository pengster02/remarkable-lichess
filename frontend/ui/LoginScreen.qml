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
    // Settings' sign-out could not revoke the token. Still the player's to
    // do, so a new attempt keeps it; signing in closes this screen.
    property string signOutNote: ""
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
    // Red only while a failure is still something to fix: a spent wait leaves
    // "Try signing in again." in plain ink beside an enabled Try again.
    readonly property bool showingQrError: phase === "failed" && !signInCoolingDown && errorMessage.length > 0
    readonly property string tokenNoticeText: errorMessage || (signInCoolingDown ? waitMessage : "")
    readonly property bool showingTokenNotice: manualEntry && tokenNoticeText.length > 0
    readonly property bool keyboardActive: tokenField.activeFocus
    readonly property bool manualPending: manualEntry && (phase === "verifying" || phase === "committing")
    readonly property bool signingIn: phase === "verifying" || phase === "committing"
    readonly property var tokenScopes: LoginText.tokenScopes
    // What the token code opens: Lichess's token page with the scopes and a
    // name filled in, so the phone only has to confirm it.
    readonly property string tokenCreateUrl: LoginText.tokenCreateUrl()
    // Encoded the first time token entry shows; the link never changes.
    readonly property var tokenQr: showingTokenEntry ? LoginText.tokenQr() : null

    // The on-screen keyboard rises over the bottom of the canvas. Token entry
    // keeps its field and Sign in above this line without moving them when
    // the keyboard opens: the code beside the steps takes whatever height is
    // left, in whole-pixel modules (8 px at most, never under 4 px).
    readonly property real keyboardTop: height - theme.loginKeyboardHeight
    readonly property int tokenStepsMinWidth: 400
    // A landscape surface (a keyboard folio) is too short to stack the steps,
    // the code and the actions under the title. The scan code sits beside its
    // steps, with the other ways to sign in under them. On the token page the
    // field and Sign in sit beside the steps and code, under the link that
    // shares the code's slot in portrait, and the other sign-in moves under
    // the steps. Either code takes the height left on the page, so the whole
    // page shows at once.
    readonly property bool sideBySide: width > height
    // Beside the form the steps keep to one line each (a LoginStep's 60 px
    // badge, its gap and the widest title), the other sign-in under them
    // keeps its label whole, and the form keeps a usable width; the code
    // takes the width between them.
    readonly property int tokenFormMinWidth: 600
    readonly property real tokenStepsWidth: sideBySide
        ? Math.max(tokenStepsMinWidth, Math.ceil(backToScanButton.naturalWidth),
            60 + theme.spacingSmall + Math.ceil(Math.max(tokenStepMetrics1.advanceWidth,
                tokenStepMetrics2.advanceWidth, tokenStepMetrics3.advanceWidth)))
        : tokenStepsMinWidth
    // The form's width leaves room for the code at its largest and never
    // follows the code's size: the code follows the height the form shares,
    // so a form that followed the code fed back into its own width.
    readonly property real tokenFormWidth: Math.max(tokenFormMinWidth,
        tokenCard.width - tokenCard.spacing - tokenStepsWidth - tokenIntro.spacing -
            theme.loginQrModuleMax * tokenQrCode.totalModules)
    readonly property var tokenStepTitles: ["Scan with your phone", "Create the token",
        sideBySide ? "Type it on the right" : "Type it below"]
    TextMetrics { id: tokenStepMetrics1; font.family: theme.fontFamily; font.pixelSize: theme.fontBody; text: loginScreen.tokenStepTitles[0] }
    TextMetrics { id: tokenStepMetrics2; font.family: theme.fontFamily; font.pixelSize: theme.fontBody; text: loginScreen.tokenStepTitles[1] }
    TextMetrics { id: tokenStepMetrics3; font.family: theme.fontFamily; font.pixelSize: theme.fontBody; text: loginScreen.tokenStepTitles[2] }
    readonly property real tokenQrRoom: Math.min(
        sideBySide
            ? tokenCard.width - tokenCard.spacing - tokenFormWidth - tokenStepsWidth - tokenIntro.spacing
            : tokenCard.width - tokenStepsMinWidth - tokenIntro.spacing,
        sideBySide
            ? pager.height - topGroup.y - tokenCard.y - theme.spacingMedium - bottomGroup.height
            : keyboardTop - pager.y - topGroup.y - tokenCard.y - theme.spacingSmall * 3 -
                tokenHelp.height - tokenFieldRow.height - saveTokenButton.height)
    readonly property int tokenQrModuleSize: tokenQrCode.totalModules > 0
        ? Math.max(theme.loginQrModuleMin, Math.min(theme.loginQrModuleMax,
            Math.floor(tokenQrRoom / tokenQrCode.totalModules)))
        : 0

    // The code is the one thing on this screen that has to work from across a
    // desk: whole-pixel modules up to 8 px (~0.9 mm at 229 PPI) keep a typical
    // 73-module sign-in code near 70 mm wide. Below that it shrinks only as
    // far as the page needs, never under 5 px modules.
    readonly property int qrSlotMaximum: 648
    readonly property int qrSlotMinimum: 405
    // Beside the steps the code takes the page's height, less the title and
    // the gap at the bottom: the steps and actions beside it fit its height.
    readonly property bool noticeBesideHeader: sideBySide && savedNotice.text.length > 0
    readonly property real headerBlockHeight: noticeBesideHeader
        ? Math.max(header.height, savedNotice.height)
        : header.height + (savedNotice.visible ? savedNotice.height + theme.spacingSmall : 0)
    readonly property real qrFixedHeight: headerBlockHeight + theme.spacingSmall +
        (sideBySide ? 0 : qrSteps.height + theme.spacingMedium) + theme.spacingMedium + bottomGroup.height
    readonly property int qrSlotSize: Math.floor(Math.min(pager.width, Math.max(qrSlotMinimum,
        Math.min(qrSlotMaximum, pager.height - qrFixedHeight))))

    function dismissKeyboard() {
        tokenField.focus = false
        loginScreen.forceActiveFocus()
        Qt.inputMethod.hide()
    }

    // Something to type elsewhere, set apart from the muted sentence around
    // it at full contrast (StyledText; the values are fixed, never escaped).
    function literal(value) {
        return "<b><font color=\"" + theme.text + "\">" + value + "</font></b>"
    }

    function codeLifetimeText() {
        if (loginScreen.codeLifetimeSecs <= 0) return "The code appears below in a moment."
        var minutes = Math.round(loginScreen.codeLifetimeSecs / 60)
        if (minutes < 2) return "The code works for about a minute."
        return "The code works for " + minutes + " minutes."
    }

    // Step 2 under the code's slot. Once sign-in failed or Lichess asked to
    // wait, the slot says why, and "The code appears below in a moment." or
    // "The code works for 5 minutes." beside it would contradict it.
    function codeStepDetail() {
        if (loginScreen.phase === "failed" ||
                (loginScreen.signInCoolingDown && loginScreen.phase !== "ready"))
            return "Try again shows a new code."
        return loginScreen.codeLifetimeText()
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
    // A failure that only said "wait" is spent once the wait is over, on the
    // token page and the code page alike; leaving it up would read as a new
    // problem.
    onSignInCoolingDownChanged: {
        if (!loginScreen.signInCoolingDown && loginScreen.phase === "failed") {
            loginScreen.errorMessage = ""
        }
    }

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

                // Beside the title on a landscape surface, where the title
                // leaves half the width empty and the height is short.
                Grid {
                    id: headerRow
                    width: parent.width
                    columns: loginScreen.noticeBesideHeader ? 2 : 1
                    spacing: theme.spacingSmall

                    AppPageHeader {
                        id: header
                        objectName: "loginPageHeader"
                        width: loginScreen.noticeBesideHeader
                            ? headerRow.width - headerRow.spacing - savedNotice.width : headerRow.width
                        darkMode: loginScreen.darkMode
                        // The mode lives in the title: a detail line would cost
                        // the code its 8 px modules on this canvas.
                        title: loginScreen.showingTokenEntry ? "Sign in with a token" : "Scan to sign in"
                        pieceSource: "../assets/pieces/cburnett/wK.png"
                    }

                    // Token entry shows the sign-out note under its form instead:
                    // there the field and Sign in must stay above the keyboard.
                    LoginNotice {
                        id: savedNotice
                        objectName: "savedSignInErrorText"
                        width: loginScreen.noticeBesideHeader ? Math.floor(headerRow.width / 2) : headerRow.width
                        darkMode: loginScreen.darkMode
                        text: loginScreen.savedSignInError.length > 0 || loginScreen.showingTokenEntry
                            ? loginScreen.savedSignInError : loginScreen.signOutNote
                    }
                }

                Grid {
                    id: signInCard
                    objectName: "signInCard"
                    width: parent.width
                    columns: loginScreen.sideBySide ? 2 : 1
                    spacing: theme.spacingMedium
                    visible: !loginScreen.showingTokenEntry

                    // Beside the code, the steps and, under them, the other
                    // ways to sign in (from the bottom of the page).
                    Column {
                        id: qrLead
                        objectName: "qrLead"
                        width: loginScreen.sideBySide
                            ? signInCard.width - signInCard.spacing - loginScreen.qrSlotSize : signInCard.width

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
                                detail: loginScreen.codeStepDetail()
                            }

                            LoginStep {
                                darkMode: loginScreen.darkMode
                                number: 3
                                title: "Approve on lichess.org"
                                detail: "Lichess may warn that the link back here isn't secure. That's expected: it stays on your Wi-Fi."
                            }
                        }

                        // Keeps the actions level with the bottom of the code,
                        // where they stay as the code's slot changes state.
                        Item {
                            width: 1
                            visible: qrActions.parent === qrActionsBeside && qrActions.visible
                            height: Math.max(theme.spacingSmall,
                                loginScreen.qrSlotSize - qrSteps.height - qrActions.height)
                        }

                        // Holds the code's actions beside the code (see
                        // qrActionsUnder).
                        Item {
                            id: qrActionsBeside
                            width: parent.width
                            height: qrActions.parent === qrActionsBeside && qrActions.visible ? qrActions.height : 0
                        }
                    }

                    // A fixed square that the code, its progress and its
                    // failures all share, so the page never reflows as the
                    // sign-in moves on -- only this region redraws.
                    Item {
                        id: qrSlot
                        objectName: "qrSlot"
                        width: loginScreen.sideBySide ? loginScreen.qrSlotSize : signInCard.width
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
                            border.color: loginScreen.showingQrError ? theme.errorText : theme.cardBorder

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
                                    font.family: theme.fontFamily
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
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.fontBody
                                    color: loginScreen.showingQrError ? theme.errorText : theme.text
                                }

                                Text {
                                    objectName: "qrWaitHint"
                                    visible: loginScreen.signInCoolingDown && loginScreen.phase === "failed"
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: "Try again unlocks when the wait is over."
                                    font.family: theme.fontFamily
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

                // Token entry as short steps: scan, create, type, sign in. The
                // code sits beside the steps so the field and Sign in stay
                // above the on-screen keyboard; only the code's size gives way.
                // On a landscape surface the form takes a column of its own
                // beside the steps, and the other sign-in sits under them.
                Grid {
                    id: tokenCard
                    objectName: "tokenCard"
                    width: parent.width
                    columns: loginScreen.sideBySide ? 2 : 1
                    spacing: theme.spacingSmall
                    visible: loginScreen.showingTokenEntry

                    Row {
                        id: tokenIntro
                        objectName: "tokenIntro"
                        width: loginScreen.sideBySide
                            ? tokenCard.width - tokenCard.spacing - loginScreen.tokenFormWidth : tokenCard.width
                        spacing: theme.spacingSmall

                        Column {
                            id: tokenLead
                            objectName: "tokenLead"
                            width: tokenIntro.width - tokenQrPlate.width - tokenIntro.spacing

                            Column {
                                id: tokenSteps
                                objectName: "tokenSteps"
                                width: parent.width
                                spacing: theme.spacingSmall

                                // One line each where the column allows: at the
                                // smallest code these three are as tall as it is.
                                LoginStep {
                                    darkMode: loginScreen.darkMode
                                    number: 1
                                    title: loginScreen.tokenStepTitles[0]
                                }

                                LoginStep {
                                    darkMode: loginScreen.darkMode
                                    number: 2
                                    title: loginScreen.tokenStepTitles[1]
                                }

                                LoginStep {
                                    darkMode: loginScreen.darkMode
                                    number: 3
                                    title: loginScreen.tokenStepTitles[2]
                                }
                            }

                            // Keeps the other sign-in level with the bottom of
                            // the code when it sits under the steps.
                            Item {
                                width: 1
                                visible: backToScanButton.parent === backToScanBeside && backToScanButton.visible
                                height: Math.max(theme.spacingMedium,
                                    tokenQrPlate.height - tokenSteps.height - backToScanButton.height)
                            }

                            // Holds the other sign-in beside the form (see
                            // qrActionsUnder).
                            Item {
                                id: backToScanBeside
                                width: parent.width
                                height: backToScanButton.parent === backToScanBeside && backToScanButton.visible
                                    ? backToScanButton.height : 0
                            }
                        }

                        // Black on white in both themes, like the sign-in code:
                        // scanners expect dark modules on a light field.
                        Rectangle {
                            id: tokenQrPlate
                            objectName: "tokenQrPlate"
                            width: tokenQrCode.width
                            height: tokenQrCode.height
                            color: "#ffffff"

                            QrCode {
                                id: tokenQrCode
                                objectName: "tokenQrCode"
                                rows: loginScreen.tokenQr ? loginScreen.tokenQr.rows : []
                                moduleCount: loginScreen.tokenQr ? loginScreen.tokenQr.size : 0
                                targetSize: loginScreen.tokenQrModuleSize * totalModules
                            }
                        }
                    }

                    Column {
                        id: tokenForm
                        objectName: "tokenForm"
                        width: loginScreen.sideBySide ? loginScreen.tokenFormWidth : tokenCard.width
                        spacing: theme.spacingSmall

                        // One slot under the code: the link and the scopes for a
                        // device without a camera, or, once there is one, the
                        // problem with the token. Sharing it keeps the form from
                        // growing toward the keyboard.
                        Item {
                            id: tokenHelp
                            objectName: "tokenHelp"
                            width: parent.width
                            height: loginScreen.showingTokenNotice ? tokenNotice.height : tokenLink.height

                            Text {
                                id: tokenLink
                                objectName: "tokenLinkText"
                                visible: !loginScreen.showingTokenNotice
                                width: parent.width
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                textFormat: Text.StyledText
                                text: "No camera? Open " + loginScreen.literal(LoginText.keepWhole(LoginText.tokenCreatePath)) +
                                    " on a computer and tick " + LoginText.scopeList(loginScreen.literal) + "."
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                color: theme.textMuted
                            }

                            LoginNotice {
                                id: tokenNotice
                                objectName: "tokenErrorText"
                                darkMode: loginScreen.darkMode
                                visible: loginScreen.showingTokenNotice
                                text: loginScreen.tokenNoticeText
                                tone: loginScreen.signInCoolingDown ? "wait" : "error"
                                detail: loginScreen.signInCoolingDown ? "Sign in unlocks when the wait is over."
                                    : LoginText.tokenErrorHint(loginScreen.errorMessage)
                            }
                        }

                        // Done typing joins the field's row while the keyboard is
                        // up instead of taking a row of its own above Sign in.
                        Row {
                            id: tokenFieldRow
                            width: parent.width
                            spacing: theme.spacingXs

                            AppTextField {
                                id: tokenField
                                objectName: "tokenField"
                                width: tokenFieldRow.width -
                                    (tokenDoneButton.visible ? tokenDoneButton.width + tokenFieldRow.spacing : 0)
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontLarge
                                placeholderText: "lip_..."
                                echoMode: TextInput.Password
                                inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                                readOnly: loginScreen.manualPending
                                Keys.onReturnPressed: loginScreen.saveToken()
                                Keys.onEnterPressed: loginScreen.saveToken()
                            }

                            KeyboardDismissButton {
                                id: tokenDoneButton
                                objectName: "tokenKeyboardDoneButton"
                                editing: tokenField.activeFocus
                                onDismissRequested: loginScreen.dismissKeyboard()
                            }
                        }

                        AppButton {
                            id: saveTokenButton
                            objectName: "saveTokenButton"
                            width: parent.width
                            text: loginScreen.manualPending ? "Verifying token…" : "Sign in"
                            enabled: !loginScreen.manualPending && !loginScreen.signInCoolingDown
                            highlighted: true
                            onClicked: loginScreen.saveToken()
                        }

                        // Below Sign in, in the room the keyboard takes only
                        // while typing, so it never pushes the form under it.
                        LoginNotice {
                            objectName: "signOutNoteText"
                            width: parent.width
                            darkMode: loginScreen.darkMode
                            text: loginScreen.signOutNote
                        }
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

                // The code's actions and the other sign-in go under the steps
                // when the code sits beside them (`parent` bindings), so the
                // code keeps the page's height. Each moves between holders,
                // never between columns: from Qt 6.9 a column stops drawing a
                // hidden row and passes touches by it, and a row moved into
                // another column as it was shown stayed blank and dead. A
                // holder never moves, and its column shows it again once it
                // has a height.
                Item {
                    id: qrActionsUnder
                    width: parent.width
                    height: qrActions.parent === qrActionsUnder && qrActions.visible ? qrActions.height : 0

                    Column {
                        id: qrActions
                        objectName: "qrActions"
                        parent: loginScreen.sideBySide && !loginScreen.showingTokenEntry ? qrActionsBeside : qrActionsUnder
                        width: parent.width
                        spacing: theme.spacingSmall
                        visible: !loginScreen.showingTokenEntry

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
                            // Level with the code's actions under the steps.
                            compact: loginScreen.sideBySide
                            text: "Enter a token instead"
                            enabled: loginScreen.phase !== "committing"
                            onClicked: loginScreen.showManualEntry()
                        }
                    }
                }

                Item {
                    id: backToScanUnder
                    width: parent.width
                    height: backToScanButton.parent === backToScanUnder && backToScanButton.visible
                        ? backToScanButton.height : 0

                    AppButton {
                        id: backToScanButton
                        objectName: "backToScanButton"
                        // Under the steps when the form sits beside them, where
                        // the code leaves room, so the page keeps its height for
                        // the code and the form.
                        parent: loginScreen.sideBySide && loginScreen.showingTokenEntry ? backToScanBeside : backToScanUnder
                        width: parent.width
                        // Not "Scan a code": the token steps show a code too.
                        text: "Sign in without a token"
                        visible: loginScreen.showingScanAlternative
                        enabled: loginScreen.phase !== "committing" && !loginScreen.signInCoolingDown
                        onClicked: loginScreen.startLogin()
                    }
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
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            color: theme.text
        }

        Text {
            objectName: "authorizeUrlText"
            width: parent.width
            wrapMode: Text.WrapAnywhere
            textFormat: Text.PlainText
            text: loginScreen.authorizeUrl
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: true
            color: theme.text
        }

        Text {
            width: parent.width
            wrapMode: Text.WordWrap
            text: "That's a lot to type. A personal access token is shorter: close this and choose Enter a token instead."
            font.family: theme.fontFamily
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
            if (LoginText.isSignedOutReason(msg.reason)) return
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

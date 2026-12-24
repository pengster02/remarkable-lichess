import QtQuick 2.5
import QtTest 1.2
import "../ui"

// The one navigation bar above every screen (TopBar.qml): Back named after
// its destination, the screen title, and a connection dot with the account.
// The component cases drive TopBar directly; the app cases check what each
// screen declares through main.qml.
TestCase {
    id: testCase
    name: "TopBar"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    property var app
    property var endpoint
    property var screen
    property int backClicks: 0

    Theme { id: theme }

    Component {
        id: barComponent
        TopBar {
            width: 954
            title: "History"
            backLabel: "Home"
            account: "beezy93"
            connectivityKnown: true
            online: true
            connectivityText: "Online"
            onBackClicked: testCase.backClicks += 1

            Rectangle {
                objectName: "barAction"
                width: 240
                height: theme.touchTarget
                visible: parent.parent.actionsShown
            }
        }
    }

    function createBar(properties) {
        backClicks = 0
        var bar = createTemporaryObject(barComponent, testCase, properties || {})
        verify(bar)
        verify(waitForRendering(bar))
        return bar
    }

    function openApp() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
    }

    function signIn() {
        openApp()
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
    }

    function rightOf(item) {
        return item.x + item.width
    }

    function test_backIsATouchTargetNamedForItsDestination() {
        var bar = createBar()
        var back = findChild(bar, "topBarBackButton")
        var title = findChild(bar, "topBarTitle")
        verify(back.visible)
        compare(back.text, "Home")
        compare(findChild(back, "topBarBackLabel").text, "Home")
        verify(back.height >= theme.touchTarget && back.width >= theme.touchTarget)
        compare(bar.height, theme.topBarHeight)
        // The chevron lines up with the page content; the title follows Back.
        compare(back.x + back.leftPadding, theme.pageSideMargin)
        verify(title.visible && title.x >= rightOf(back))
        compare(title.text, "History")
        verify(title.font.pixelSize >= theme.fontLarge && title.font.bold)
        mouseClick(back, back.width / 2, back.height / 2)
        compare(backClicks, 1)

        bar.backLabel = ""
        verify(!back.visible)
        compare(title.x, theme.pageSideMargin)
        mouseClick(bar, theme.pageSideMargin + 10, bar.height / 2)
        compare(backClicks, 1)
    }

    function test_onlineShowsOnlyADotAndTheAccount() {
        var bar = createBar()
        var dot = findChild(bar, "topBarStatusDot")
        var account = findChild(bar, "topBarAccount")
        var label = findChild(bar, "connectivityLabel")
        var title = findChild(bar, "topBarTitle")
        verify(account.visible && !label.visible)
        compare(account.text, "beezy93")
        compare(dot.color, theme.text)
        compare(rightOf(account), bar.width - theme.pageSideMargin)
        verify(rightOf(dot) <= account.x)
        verify(rightOf(title) <= dot.x)
        verify(account.font.pixelSize >= theme.fontSmall)

        // Connecting: a hollow ring beside the account, still no text.
        bar.connectivityKnown = false
        bar.online = false
        bar.connectivityText = "Connecting…"
        verify(account.visible && !label.visible)
        compare(dot.color.a, 0)
        verify(dot.border.width > 0)
        // Without an account (sign-in), the ring is explained in words.
        bar.account = ""
        verify(label.visible)
        compare(label.text, "Connecting…")
        verify(!label.font.bold)
        compare(rightOf(label), bar.width - theme.pageSideMargin)
        verify(rightOf(dot) <= label.x)
    }

    function test_offlineWarningTakesTheTitlesPlace() {
        var bar = createBar({online: false, connectivityText: "Offline — Wi-Fi disconnected"})
        var back = findChild(bar, "topBarBackButton")
        var dot = findChild(bar, "topBarStatusDot")
        var account = findChild(bar, "topBarAccount")
        var label = findChild(bar, "connectivityLabel")
        var title = findChild(bar, "topBarTitle")
        verify(!title.visible && !account.visible)
        verify(label.visible && label.font.bold)
        compare(label.color, theme.errorText)
        compare(dot.border.color, theme.errorText)
        compare(dot.color.a, 0)
        // Back stays usable; the warning starts where the title did.
        verify(back.visible)
        verify(dot.x >= rightOf(back))
        verify(label.x >= rightOf(dot))
        verify(!label.truncated && rightOf(label) <= bar.width - theme.pageSideMargin)

        bar.backLabel = ""
        compare(dot.x, theme.pageSideMargin)
        bar.online = true
        verify(title.visible && account.visible && !label.visible)
    }

    function test_longTitleElidesBeforeTheAccount() {
        var bar = createBar({title: "Rated Correspondence 14 days per move, a very long description"})
        var title = findChild(bar, "topBarTitle")
        var dot = findChild(bar, "topBarStatusDot")
        var account = findChild(bar, "topBarAccount")
        verify(title.truncated)
        verify(rightOf(title) <= dot.x)
        verify(!account.truncated)
        // A long account name yields first, so the title keeps its room.
        bar.title = "Settings"
        bar.account = "a_very_long_lichess_username_x"
        verify(account.width <= bar.width * 0.4)
        verify(!title.truncated && rightOf(title) <= dot.x)
    }

    function test_shortcutsTakeTheAccountsPlace() {
        var bar = createBar()
        var action = findChild(bar, "barAction")
        var dot = findChild(bar, "topBarStatusDot")
        var title = findChild(bar, "topBarTitle")
        var account = findChild(bar, "topBarAccount")
        verify(!action.visible)
        bar.actionsShown = true
        verify(action.visible)
        verify(waitForRendering(bar))
        verify(!account.visible)
        var actionX = action.mapToItem(bar, 0, 0).x
        compare(actionX + action.width, bar.width - theme.pageSideMargin)
        verify(rightOf(dot) <= actionX)
        verify(rightOf(title) <= dot.x)

        // Offline still says so, beside the shortcut.
        bar.online = false
        bar.connectivityText = "Wi-Fi disconnected"
        var label = findChild(bar, "connectivityLabel")
        verify(label.visible && !title.visible)
        verify(rightOf(label) <= actionX)
    }

    Component {
        id: bareBarComponent
        TopBar { width: 954; title: "Home" }
    }

    // Until connectivity is known the bar is connecting, not offline.
    function test_aBareBarIsConnectingNotOffline() {
        var bar = createTemporaryObject(bareBarComponent, testCase)
        verify(waitForRendering(bar))
        verify(!bar.offline)
        verify(findChild(bar, "topBarTitle").visible)
        var dot = findChild(bar, "topBarStatusDot")
        compare(dot.color.a, 0)
        compare(dot.border.color, theme.textMuted)
    }

    function test_backAndDotLook() {
        var bar = createBar()
        // Back is a quiet, compact button as tall as the bar, inset a little
        // so its pressed inversion does not touch the rule.
        var back = findChild(bar, "topBarBackButton")
        verify(back.compact && back.quiet)
        compare(back.height, theme.topBarHeight)
        compare(back.background.border.width, 0)
        compare(back.background.color, Qt.rgba(0, 0, 0, 0))
        compare(back.background.height, back.height - theme.spacingXs)
        compare(back.background.y, theme.spacingXs / 2)
        // A round dot, filled without a ring while online.
        var dot = findChild(bar, "topBarStatusDot")
        verify(dot.width > 0)
        compare(dot.height, dot.width)
        compare(dot.radius, dot.width / 2)
        compare(dot.border.width, 0)
        bar.online = false
        compare(dot.border.width, theme.controlBorderWidth)
    }

    function test_eachScreenNamesItselfAndItsWayBack_data() {
        return [
            {tag: "home", screen: "HomeScreen.qml", title: "Lichess", back: ""},
            {tag: "new game", screen: "SeekScreen.qml", title: "New game", back: "Home"},
            {tag: "history", screen: "GameHistoryScreen.qml", title: "History", back: "Home"},
            {tag: "settings", screen: "SettingsScreen.qml", title: "Settings", back: "Home"}
        ]
    }

    function test_eachScreenNamesItselfAndItsWayBack(data) {
        signIn()
        app.navigateTo(data.screen)
        var bar = findChild(app, "connectivityBar")
        var back = findChild(app, "topBarBackButton")
        verify(bar.visible)
        compare(findChild(app, "topBarTitle").text, data.title)
        compare(back.visible, data.back.length > 0)
        // Screens start right under the bar; no page header repeats the title.
        compare(screen.y, bar.height)
        if (!data.back) return
        compare(back.text, data.back)
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(!back.visible)
    }

    function test_reviewGoesBackToHistoryAndClosesItsReplay() {
        signIn()
        app.navigateTo("GameHistoryScreen.qml")
        screen.item.selectGameForReview({game_id: "reviewed", opponent_name: "Rival"})
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, moves: [], fens: [startFen]})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        var back = findChild(app, "topBarBackButton")
        compare(findChild(app, "topBarTitle").text, "Review")
        verify(back.visible)
        compare(back.text, "History")
        // The game header stays in the screen, without a Back of its own.
        verify(findChild(screen.item, "reviewOpponentName").visible)
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        verify(endpoint.sentMessages.some(function(message) {
            return message.type === "CancelGameReview" && message.request_id === request.request_id
        }))
    }

    function test_liveGameHidesBackUntilItEnds() {
        signIn()
        app.openGame("live")
        var back = findChild(app, "topBarBackButton")
        var title = findChild(app, "topBarTitle")
        endpoint.reply({type: "BoardState", game_id: "live", fen: startFen, turn: "white", your_color: "white",
                        white_time_ms: 600000, black_time_ms: 600000, initial_clock_ms: 600000,
                        legal_moves: [{from: "e2", to: "e4", promotion: null}],
                        position_history: [startFen], move_history: [],
                        game_description: "Rated Rapid 10+5", game_stream_connected: true})
        var board = screen.item
        verify(!board.canNavigateHome)
        compare(title.text, "Rated Rapid 10+5")
        verify(!back.visible)
        // Nothing at the left edge of the bar reacts while the game runs.
        mouseClick(app, theme.pageSideMargin + 10, theme.topBarHeight / 2)
        verify(String(screen.source).endsWith("BoardScreen.qml"))

        endpoint.finishGame("live", "white", "Resignation")
        verify(board.canNavigateHome)
        verify(back.visible)
        compare(back.text, "Home")
        compare(title.text, "Rated Rapid 10+5")
        board.showGameOverDialog = false
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    readonly property string promotionFen: "7k/P7/8/8/8/8/5PPP/4K3 w - - 0 1"

    // A snapshot of game "corr" with White, the account, to move.
    function clockState(extra) {
        var state = {type: "BoardState", game_id: "corr", position_id: 1, fen: promotionFen, turn: "white",
                     your_color: "white", white_time_ms: 259200000, black_time_ms: 259200000,
                     legal_moves: [{from: "e1", to: "e2", promotion: null, san: "Ke2"},
                                   {from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                                   {from: "a7", to: "a8", promotion: "n", san: "a8=N"}],
                     position_history: [promotionFen], move_history: [],
                     game_description: "Casual Correspondence", game_stream_connected: true}
        for (var key in extra) {
            if (extra[key] === undefined) delete state[key]
            else state[key] = extra[key]
        }
        return state
    }

    // As in lichess mobile, only a real-time game that is still playable
    // keeps you on the board. A game with no starting clock (correspondence,
    // untimed) shows Back between moves.
    function test_backBetweenMovesWithoutARealtimeClock_data() {
        return [
            {tag: "correspondence", clock: null, deadline: 172800000, back: true},
            {tag: "untimed", clock: null, back: true},
            {tag: "timed", clock: 600000, back: false},
            // A snapshot without the field keeps the real-time rule.
            {tag: "no clock field", clock: undefined, back: false}
        ]
    }

    function test_backBetweenMovesWithoutARealtimeClock(data) {
        signIn()
        app.openGame("corr")
        endpoint.reply(clockState({initial_clock_ms: data.clock, correspondence_time_ms: data.deadline}))
        var board = screen.item
        var back = findChild(app, "topBarBackButton")
        verify(board.gameplayAvailable && !board.gameOver)
        compare(board.canNavigateHome, data.back)
        compare(back.visible, data.back)
        compare(findChild(app, "topBarTitle").text, "Casual Correspondence")
        if (!data.back) {
            // Nothing at the left edge of the bar reacts while the game runs.
            mouseClick(app, theme.pageSideMargin + 10, theme.topBarHeight / 2)
            verify(String(screen.source).endsWith("BoardScreen.qml"))
            return
        }
        compare(back.text, "Home")
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(endpoint.sentMessages.some(function(message) {
            return message.type === "LeaveGame" && message.game_id === "corr"
        }))
    }

    // Not with a move on its way: a promotion piece to pick, a move parked
    // for Confirm, or a submission Lichess has not settled yet.
    function test_backWaitsForAMoveOnItsWay() {
        signIn()
        app.setConfirmMoves("always")
        app.openGame("corr")
        var state = clockState({initial_clock_ms: null, correspondence_time_ms: 172800000})
        endpoint.reply(state)
        var board = screen.item
        var back = findChild(app, "topBarBackButton")
        verify(back.visible)

        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        verify(board.pendingPromotion !== null)
        verify(!board.canNavigateHome && !back.visible)
        board.navigateBack()
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        findChild(board, "promotionLoader").item.dismissed()
        compare(board.pendingPromotion, null)
        verify(back.visible)

        board.onSquareTapped("e1")
        board.onSquareTapped("e2")
        verify(board.pendingMoveConfirmation !== null)
        verify(!back.visible)
        board.cancelPendingMove()
        verify(back.visible)

        board.onSquareTapped("e1")
        board.onSquareTapped("e2")
        board.confirmPendingMove()
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        compare(board.topStatusText(), "Submitting Ke2")
        verify(!board.canNavigateHome && !back.visible)
        board.navigateBack()
        verify(String(screen.source).endsWith("BoardScreen.qml"))

        // The snapshot that settles it hands Back back.
        var after = "7k/P7/8/8/8/8/4KPPP/8 b - - 1 1"
        endpoint.reply(clockState({initial_clock_ms: null, correspondence_time_ms: 172800000, position_id: 2,
                                   fen: after, turn: "black", legal_moves: [], last_move: ["e1", "e2"],
                                   position_history: [promotionFen, after], move_history: ["Ke2"],
                                   resolved_move_request_id: move.request_id}))
        compare(board.topStatusText(), "Waiting for opponent")
        verify(board.canNavigateHome && back.visible)
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    function test_signInHasATitleButNoBack() {
        openApp()
        endpoint.reply({type: "AuthenticationRequired"})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        verify(findChild(app, "connectivityBar").visible)
        compare(findChild(app, "topBarTitle").text, "Lichess")
        verify(!findChild(app, "topBarBackButton").visible)
    }

    function test_startupCheckHoldsTheBarBack_data() {
        return [
            {tag: "token-only, signed in", qr: false, result: "home"},
            {tag: "token-only, sign-in needed", qr: false, result: "sign-in"},
            {tag: "token-only, check failed", qr: false, result: "failed"},
            {tag: "token-only, sign-in wait", qr: false, result: "wait"},
            {tag: "QR, signed in", qr: true, result: "home"},
            {tag: "QR, check failed", qr: true, result: "failed"}
        ]
    }

    function verifyBarHeldBack(bar, markY) {
        verify(String(screen.source).endsWith("StartupScreen.qml"))
        verify(!bar.visible)
        compare(bar.height, 0)
        compare(screen.y, 0)
        compare(findChild(screen.item, "startupMark").mapToItem(app, 0, 0).y, markY)
    }

    // Startup shows its own status until the saved sign-in has a result,
    // whatever the sign-in mode. In token-only mode the backend reports the
    // connection mid-check; that report waits for the bar instead of
    // popping it in over Startup, and the bar comes with Home or sign-in.
    function test_startupCheckHoldsTheBarBack(data) {
        openApp()
        var bar = findChild(app, "connectivityBar")
        var mark = findChild(screen.item, "startupMark")
        verify(waitForRendering(mark))
        var markY = mark.mapToItem(app, 0, 0).y
        verifyBarHeldBack(bar, markY)

        if (!data.qr) endpoint.reply({type: "SignInOptions", qr_available: false})
        endpoint.reply({type: "ConnectivityState", online: false, wifi_connected: true,
                        message: "Can't reach Lichess"})
        verifyBarHeldBack(bar, markY)

        if (data.result === "home") {
            endpoint.reply({type: "TokenVerified", username: "beezy93"})
            verify(String(screen.source).endsWith("HomeScreen.qml"))
        } else if (data.result === "sign-in") {
            endpoint.reply({type: "AuthenticationRequired"})
        } else {
            // A failed check is still Startup's to explain, with its own
            // ways on; it has nothing to go back to.
            var failure = {type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests."}
            if (data.result === "wait") failure.retry_after_ms = 600000
            endpoint.reply(failure)
            verifyBarHeldBack(bar, markY)
            verify(findChild(screen.item, "retryAuthenticationButton").visible)
            compare(findChild(screen.item, "startupWaitHint").visible, data.result === "wait")
            var again = findChild(screen.item, "differentSignInButton")
            verify(waitForRendering(again))
            mouseClick(again, again.width / 2, again.height / 2)
        }

        verify(bar.visible)
        compare(bar.height, theme.topBarHeight)
        compare(screen.y, bar.height)
        compare(findChild(app, "topBarTitle").text, "Lichess")
        verify(!findChild(app, "topBarBackButton").visible)
        if (data.result === "home") {
            compare(findChild(app, "topBarAccount").text, "beezy93")
        } else {
            verify(String(screen.source).endsWith("LoginScreen.qml"))
            // The probe that came in during the check is shown now.
            var label = findChild(app, "connectivityLabel")
            verify(label.visible)
            compare(label.text, "Offline — Lichess unreachable")
        }
    }

    function test_offlineWarningKeepsBackOnScreensThatHaveOne() {
        signIn()
        var home = screen.item
        endpoint.reply({type: "HomeLoadFailed", request_id: home.homeRequestId, wifi_connected: false,
                        message: "Wi-Fi is disconnected"})
        var label = findChild(app, "connectivityLabel")
        var title = findChild(app, "topBarTitle")
        var back = findChild(app, "topBarBackButton")
        compare(label.text, "Offline — Wi-Fi disconnected")
        verify(label.visible && !title.visible)

        app.navigateTo("SettingsScreen.qml")
        verify(label.visible && !title.visible && back.visible)
        verify(waitForRendering(label))
        verify(label.x >= back.x + back.width && !label.truncated)
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    function test_pgnDialogCoversTheBar() {
        signIn()
        app.navigateTo("GameHistoryScreen.qml")
        var back = findChild(app, "topBarBackButton")
        var bar = findChild(app, "connectivityBar")
        var dialog = findChild(app, "pgnExportDialog")
        app.openPgnExport("exported", false)
        verify(dialog.visible && dialog.z > bar.z)
        verify(waitForRendering(dialog))
        // A tap where Back sits lands on the dialog's scrim, not on Back.
        mouseClick(app, back.x + back.width / 2, back.y + back.height / 2)
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
    }

    // main.qml's refreshWindow, which screens receive like navigateTo: one
    // flashing Content refresh over the whole window, the bar included, that
    // takes no taps and leaves nothing behind.
    function test_refreshWindowCoversTheBarOnAnyScreen() {
        signIn()
        app.navigateTo("SettingsScreen.qml")
        var bar = findChild(app, "connectivityBar")
        var back = findChild(app, "topBarBackButton")
        var refresh = findChild(app, "windowRefresh")
        verify(back.visible && waitForRendering(back))
        verify(!refresh.refreshing)
        compare(findChild(app, "screenRefreshCover"), null)

        app.refreshWindow()
        verify(refresh.refreshing)
        verify(refresh.z > bar.z)
        var cover = findChild(refresh, "screenRefreshCover")
        var area = findChild(refresh, "screenRefreshArea")
        verify(cover && cover.visible)
        for (var item of [cover, area]) {
            var origin = item.mapToItem(app, 0, 0)
            compare([origin.x, origin.y, item.width, item.height], [0, 0, app.width, app.height])
        }
        compare(area.displayMethod, EinkRefreshArea.Content)
        // Opposite polarity to the page, so the flash clears residue.
        verify(String(cover.color) !== String(app.color))
        // Back is under the flash: the tap lands on the cover.
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("SettingsScreen.qml"))

        tryVerify(function() { return !cover.visible }, 3000)
        verify(refresh.refreshing && findChild(refresh, "screenRefreshArea"))
        tryVerify(function() { return !refresh.refreshing }, 3000)
        compare(findChild(app, "screenRefreshCover"), null)
        compare(findChild(app, "screenRefreshArea"), null)
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    Component {
        id: chipBarComponent
        TopBar {
            id: chipBar
            width: 954
            backLabel: "Home"
            account: "beezy93"
            connectivityKnown: true
            online: true
            property string chipText: ""
            actionsShown: chip.visible
            onBackClicked: testCase.backClicks += 1

            AppButton {
                id: chip
                objectName: "barChip"
                compact: true
                highlighted: true
                topInset: theme.spacingXs / 2
                bottomInset: theme.spacingXs / 2
                visible: text.length > 0
                text: chipBar.chipText
            }
        }
    }

    // A game's description on two lines breaks only after a " • ": the
    // first line fits, adding the next word would not, and the rest fits on
    // the second. A clock wider than what comes before it would be pulled
    // up a word ("Casual Classical • 30" / "min + 20 sec/move"); such a
    // title keeps one line, beside Back's chevron where it needs the room
    // (round 229's review).
    TextMetrics { id: titleLine }

    function test_aTwoLineTitleBreaksOnlyAfterAMark_data() {
        return [{tag: "954", width: 954}, {tag: "1404", width: 1404}, {tag: "1620", width: 1620},
                {tag: "1696", width: 1696}, {tag: "1872", width: 1872}, {tag: "2160", width: 2160}]
    }

    function test_aTwoLineTitleBreaksOnlyAfterAMark(data) {
        var titles = ["Casual Classical • 30 min + 20 sec/move",
                      "Rated Correspondence • King of the Hill • 14 days/move",
                      "Casual Classical • Horde • 180 min + 180 sec/move",
                      "Rated Blitz • 3 min + 2 sec/move",
                      "Casual Classical • From Position • 180 min + 180 sec/move",
                      "Rated Rapid • Chess960 • 15 min + 10 sec/move",
                      "Casual Correspondence • From Position • 14 days/move"]
        var chips = ["", "Unsaved variations · Reopen", "Draft retry available shortly", "Unsaved variations (3)"]
        var twoLines = 0
        for (var c = 0; c < chips.length; ++c) {
            for (var t = 0; t < titles.length; ++t) {
                var bar = createTemporaryObject(chipBarComponent, testCase,
                                                {width: data.width, title: titles[t], chipText: chips[c]})
                verify(bar && waitForRendering(bar))
                var title = findChild(bar, "topBarTitle")
                var back = findChild(bar, "topBarBackButton")
                var where = titles[t] + " beside '" + chips[c] + "' on " + data.width
                verify(title.x >= rightOf(back), where + " starts under Back")
                if (title.lineCount < 2) continue
                ++twoLines
                verify(!title.truncated, where + " is cut short on two lines")
                titleLine.font.family = title.font.family
                titleLine.font.pixelSize = title.font.pixelSize
                titleLine.font.bold = title.font.bold
                var parts = titles[t].split(" • ")
                var breaks = false
                for (var k = 1; k < parts.length && !breaks; ++k) {
                    var head = parts.slice(0, k).join(" • ") + " •"
                    titleLine.text = head
                    var headWidth = titleLine.advanceWidth
                    titleLine.text = head + " " + parts[k].split(" ")[0]
                    var withNextWord = titleLine.advanceWidth
                    titleLine.text = parts.slice(k).join(" • ")
                    var tailWidth = titleLine.advanceWidth
                    breaks = headWidth <= title.width && withNextWord > title.width && tailWidth <= title.width
                }
                verify(breaks, where + " breaks inside a part in " + title.width + " px")
            }
        }
        // The case the review found: on 1404 px beside the chip, the clock
        // is wider than "Casual Classical •", and the title keeps one line.
        if (data.width === 1404) {
            var kept = createTemporaryObject(chipBarComponent, testCase,
                                             {width: 1404, title: titles[0], chipText: chips[1]})
            verify(kept && waitForRendering(kept))
            var keptTitle = findChild(kept, "topBarTitle")
            compare(keptTitle.lineCount, 1)
            verify(!keptTitle.truncated, titles[0] + " is cut short in " + keptTitle.width + " px")
        }
        if (data.width === 954) verify(twoLines > 0, "no title took two lines on 954")
    }

    // The same break read off Text's own layout: a hidden copy of the
    // title reports each line's natural width, matched to the text up to a
    // space or a hyphen, as word wrap breaks after either ("Unlimited •
    // Three-" / "check"). A clock wider than what comes before it still
    // takes two lines where the first line plus the clock's first word is
    // wider again ("Blitz • Antichess •" / "3 min + 2 sec/move" beside
    // "Opening draft…" on 954 px, which 623b743 cut short).
    Text {
        id: laidOutTitle
        visible: false
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        property var naturalWidths: []
        onLineLaidOut: (line) => {
            var widths = line.number === 0 ? [] : naturalWidths.slice(0, line.number)
            widths.push(line.implicitWidth)
            naturalWidths = widths
        }
    }
    TextMetrics { id: laidOutPrefix }

    function test_aTwoLineTitleBreaksAtAMarkAsLaidOut_data() {
        return [{tag: "954", width: 954}, {tag: "1404", width: 1404}, {tag: "1620", width: 1620},
                {tag: "1696", width: 1696}, {tag: "1872", width: 1872}, {tag: "2160", width: 2160}]
    }

    function test_aTwoLineTitleBreaksAtAMarkAsLaidOut(data) {
        var titles = ["Unlimited • Three-check", "Rated Correspondence • Three-check • 14 days/move",
                      "Casual Correspondence • Three-check • 1 day/move", "Casual Classical • Three-check • 180 min + 180 sec/move",
                      "Blitz • Antichess • 3 min + 2 sec/move", "Rated UltraBullet • 15 sec + 0 sec/move",
                      "Classical • Atomic • 30 min + 20 sec/move", "Casual Classical • 30 min + 20 sec/move"]
        var chips = ["", "Unsaved variations · Reopen", "Draft retry available shortly", "Unsaved variations (3)", "Opening draft…"]
        for (var c = 0; c < chips.length; ++c) {
            for (var t = 0; t < titles.length; ++t) {
                var bar = createTemporaryObject(chipBarComponent, testCase,
                                                {width: data.width, title: titles[t], chipText: chips[c]})
                verify(bar && waitForRendering(bar))
                var title = findChild(bar, "topBarTitle")
                var where = titles[t] + " beside '" + chips[c] + "' on " + data.width
                if (data.width === 954 && chips[c] === "Opening draft…" && t >= 4 && t <= 5)
                    verify(!title.truncated, where + " is cut short in " + title.width + " px")
                if (title.lineCount < 2) continue
                verify(!title.truncated, where + " is cut short on two lines")
                laidOutTitle.font = title.font
                laidOutTitle.width = title.width
                laidOutTitle.text = ""
                laidOutTitle.text = titles[t]
                compare(laidOutTitle.naturalWidths.length, 2, where)
                laidOutPrefix.font = title.font
                var best = "", bestGap = 1e9
                for (var i = 1; i < titles[t].length; ++i) {
                    if (titles[t][i] !== " " && titles[t][i - 1] !== "-") continue
                    laidOutPrefix.text = titles[t].slice(0, i)
                    var gap = Math.abs(laidOutPrefix.advanceWidth - laidOutTitle.naturalWidths[0])
                    if (gap < bestGap) { bestGap = gap; best = laidOutPrefix.text }
                }
                verify(/ •$/.test(best), where + " breaks after '" + best + "'")
            }
        }
    }

    // Text lays some lines out wider than their font's measure: "Unlimited
    // • Three-check" needs 1.23 px more, and with room for its measure
    // rounded up it ended in "…" (round 231). Within 2 px of its measure a
    // title takes two lines instead, or shows whole on one.
    TextMetrics { id: edgeTitle }

    function test_aTitleAtTheEdgeOfItsRoomShowsWhole() {
        var titles = ["Unlimited • Three-check", "Rated Unlimited • Three-check", "Casual Unlimited • Three-check",
                      "Rated Blitz • 3 min + 2 sec/move"]
        for (var t = 0; t < titles.length; ++t) {
            for (var bold = 0; bold < 2; ++bold) {
                var bar = createBar({title: titles[t]})
                var title = findChild(bar, "topBarTitle")
                edgeTitle.font.family = title.font.family
                edgeTitle.font.pixelSize = theme.fontCaption
                edgeTitle.font.bold = bold === 1
                edgeTitle.text = titles[t]
                var spare = bar.width - bar.titleRoom
                var steps = [0, 0.25, 0.5, 1, 1.5, 2, 3]
                for (var s = 0; s < steps.length; ++s) {
                    bar.width = Math.ceil(edgeTitle.advanceWidth) + steps[s] + spare
                    verify(waitForRendering(bar))
                    verify(!title.truncated, "'" + titles[t] + "' is cut short in " + bar.titleRoom + " px (" +
                           (bold ? "bold" : "regular") + " measure " + edgeTitle.advanceWidth + ", " +
                           title.lineCount + " line(s), " + (title.font.bold ? "bold" : "regular") + ")")
                    verify(title.x + title.contentWidth <= bar.titleRoom + title.x + 0.5,
                           "'" + titles[t] + "' runs past its room")
                }
            }
        }
    }

    // Beside a long chip ("Unsaved variations · Reopen") a short title had
    // 94 px of a 954 px bar, too little for "History" even at the caption
    // size. Back then shows only its chevron, still a full touch target that
    // goes to the same place, so the title stays whole; where the title
    // fits beside the label, the label stays.
    function test_backGivesUpItsLabelBeforeTheTitleIsCut_data() {
        return [
            {tag: "history, reopen chip", title: "History", chip: "Unsaved variations · Reopen", labelled: false},
            {tag: "settings, retry chip", title: "Settings", chip: "Draft retry available shortly", labelled: false},
            {tag: "review, reopen chip", title: "Review", chip: "Unsaved variations · Reopen", labelled: false},
            {tag: "history, count chip", title: "History", chip: "Unsaved variations (3)", labelled: true},
            {tag: "game, reopen chip", title: "Game", chip: "Unsaved variations · Reopen", labelled: true},
            {tag: "history, no chip", title: "History", chip: "", labelled: true}
        ]
    }

    function test_backGivesUpItsLabelBeforeTheTitleIsCut(data) {
        backClicks = 0
        var bar = createTemporaryObject(chipBarComponent, testCase, {title: data.title, chipText: data.chip})
        verify(bar && waitForRendering(bar))
        var back = findChild(bar, "topBarBackButton")
        var label = findChild(bar, "topBarBackLabel")
        var title = findChild(bar, "topBarTitle")
        verify(back.visible)
        compare(back.text, "Home")
        compare(label.visible, data.labelled)
        verify(title.visible)
        compare(title.text, data.title)
        verify(!title.truncated, data.title + " is cut short in " + title.width + " px")
        verify(title.x >= rightOf(back))
        verify(back.width >= theme.touchTarget && back.height >= theme.touchTarget)
        mouseClick(back, back.width / 2, back.height / 2)
        compare(backClicks, 1)

        // Without the chip the label comes back.
        bar.chipText = ""
        verify(label.visible)
        verify(!title.truncated)
        verify(title.x >= rightOf(back))
    }

    // Back keeps its label wherever the title fits beside it, in regular if
    // not in bold: "Casual Blitz • Chess960 • 3 min + 2 sec/move" is 658 px
    // in regular and 666 in bold, and the 954 px bar leaves 666 beside
    // "Home" where the board names the account itself (round 232's review).
    function test_backKeepsItsLabelWhereTheTitleFitsInRegular() {
        var titles = ["Casual Blitz • Chess960 • 3 min + 2 sec/move",
                      "Rapid • King of the Hill • 15 min + 10 sec/move"]
        for (var t = 0; t < titles.length; ++t) {
            var bar = createBar({title: titles[t], showAccount: false})
            var back = findChild(bar, "topBarBackButton")
            var title = findChild(bar, "topBarTitle")
            verify(back.visible)
            verify(findChild(bar, "topBarBackLabel").visible, titles[t] + " takes Back's label")
            compare(title.lineCount, 1, titles[t])
            verify(!title.truncated, titles[t] + " is cut short in " + title.width + " px")
            verify(title.x >= rightOf(back), titles[t] + " starts under Back")
        }
    }

    // A title is bold wherever Text lays it out whole in bold at the caption
    // size, to the fraction of a pixel, and regular just short of that: a
    // 2 px margin for every title took the bold where it fit (round 232).
    Text { id: laidTitle; visible: false; textFormat: Text.PlainText }

    function test_aTitleIsBoldWhereverBoldFits() {
        var titles = ["Unlimited • Three-check", "Rated Blitz • 3 min + 2 sec/move",
                      "Casual Classical • From Position • 30 min + 20 sec/move"]
        for (var t = 0; t < titles.length; ++t) {
            var bar = createBar({title: titles[t]})
            var title = findChild(bar, "topBarTitle")
            laidTitle.font.family = title.font.family
            laidTitle.font.pixelSize = theme.fontCaption
            laidTitle.font.bold = true
            laidTitle.text = titles[t]
            var laid = laidTitle.implicitWidth
            var spare = bar.width - bar.titleRoom
            var steps = [0, 0.25, 1]
            for (var s = 0; s < steps.length; ++s) {
                bar.width = laid + steps[s] + spare
                verify(waitForRendering(bar))
                verify(title.font.bold, "'" + titles[t] + "' is regular in " + bar.titleRoom + " px (bold needs " + laid + ")")
                compare(title.lineCount, 1)
                verify(!title.truncated, "'" + titles[t] + "' is cut short in " + bar.titleRoom + " px")
            }
            bar.width = laid - 0.25 + spare
            verify(waitForRendering(bar))
            verify(!title.font.bold, "'" + titles[t] + "' is bold in " + bar.titleRoom + " px")
            verify(!title.truncated, "'" + titles[t] + "' is cut short in " + bar.titleRoom + " px")
        }
    }

    // Across every room from too narrow to wide, a title on two lines is
    // never cut, and it takes two lines only where one would not hold it:
    // each break is measured with the last glyph's overhang ("k" reaches
    // past its advance) and set midway, so Text's own layout keeps it. Where
    // both lines fit in bold the title is bold, and just short of that it
    // takes two regular lines rather than an elided one (round 250, from a
    // sweep of TopBar's mutations).
    function test_aTwoLineTitleIsWholeInEveryRoom() {
        var titles = ["Unlimited • Three-check", "Casual Unlimited • Three-check",
                      "Blitz • Antichess • 3 min + 2 sec/move",
                      "Rated Correspondence • Three-check • 14 days/move",
                      "Casual Classical • From Position • 30 min + 20 sec/move"]
        for (var t = 0; t < titles.length; ++t) {
            var bar = createBar({title: titles[t]})
            var title = findChild(bar, "topBarTitle")
            var spare = bar.width - bar.titleRoom
            var boldTwo = 0, regularTwo = 0
            for (var room = 120; room <= bar.captionBoldWidth + 2; room += 0.25) {
                bar.width = room + spare
                title.forceLayout()
                var where = "'" + titles[t] + "' in " + bar.titleRoom + " px"
                if (title.lineCount === 2) {
                    verify(!title.truncated, where + " is cut short on two lines")
                    verify(bar.captionRegularWidth > bar.titleRoom, where + " takes two lines where one fits")
                    if (title.font.bold) ++boldTwo
                    else ++regularTwo
                } else if (bar.captionRegularWidth <= bar.titleRoom) {
                    verify(!title.truncated, where + " is cut short on one line")
                }
            }
            verify(boldTwo > 0, "'" + titles[t] + "' never takes two bold lines")
            verify(regularTwo > 0, "'" + titles[t] + "' never takes two regular lines")
            // Room for exactly its regular width keeps it on one line.
            bar.width = bar.captionRegularWidth + spare
            title.forceLayout()
            compare(title.lineCount, 1, "'" + titles[t] + "' in exactly its regular width")
            verify(!title.truncated, "'" + titles[t] + "' is cut short in exactly its regular width")
        }
    }

    // Back keeps its label where the title has exactly its regular width
    // beside it, and gives it up a quarter pixel short of that.
    function test_backKeepsItsLabelWhereTheTitleFitsExactly() {
        var bar = createBar({title: "Settings"})
        var label = findChild(bar, "topBarBackLabel")
        var title = findChild(bar, "topBarTitle")
        var spare = bar.width - bar.labelledTitleRoom
        bar.width = bar.captionRegularWidth + spare
        verify(waitForRendering(bar))
        verify(label.visible, "Back gives up its label with exactly room for 'Settings'")
        verify(!title.truncated)
        bar.width = bar.captionRegularWidth - 0.25 + spare
        verify(waitForRendering(bar))
        verify(!label.visible, "Back keeps its label without room for 'Settings'")
        verify(!title.truncated)
    }

    // A title on two lines lays each line out at least half a pixel inside
    // its width, and its first line plus the next word would be at least
    // half a pixel too wide, so a rounding of the font cannot move the
    // break or push a word onto a third line (round 250).
    Text {
        id: twoLineCopy
        visible: false
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        property var lineWidths: []
        onLineLaidOut: (line) => {
            var widths = line.number === 0 ? [] : lineWidths.slice(0, line.number)
            widths.push(line.implicitWidth)
            lineWidths = widths
        }
    }
    TextMetrics { id: twoLineHead }

    function test_aTwoLineTitleKeepsHalfAPixelEitherSide() {
        var titles = ["Unlimited • Three-check", "Casual Unlimited • Three-check",
                      "Blitz • Antichess • 3 min + 2 sec/move",
                      "Rated Correspondence • Three-check • 14 days/move",
                      "Casual Classical • From Position • 30 min + 20 sec/move"]
        for (var t = 0; t < titles.length; ++t) {
            var bar = createBar({title: titles[t]})
            var title = findChild(bar, "topBarTitle")
            var spare = bar.width - bar.titleRoom
            var seen = 0
            for (var room = 120; room <= bar.captionRegularWidth; room += 0.25) {
                bar.width = room + spare
                title.forceLayout()
                if (title.lineCount !== 2) continue
                ++seen
                var where = "'" + titles[t] + "' in " + title.width + " px"
                twoLineCopy.font = title.font
                twoLineCopy.width = title.width
                twoLineCopy.text = ""
                twoLineCopy.text = titles[t]
                compare(twoLineCopy.lineWidths.length, 2, where)
                for (var i = 0; i < 2; ++i)
                    verify(twoLineCopy.lineWidths[i] + 0.5 <= title.width + 0.01,
                           where + ": line " + (i + 1) + " is " + twoLineCopy.lineWidths[i] + " px")
                var parts = titles[t].split(" • ")
                twoLineHead.font = title.font
                var head = ""
                for (var k = 1; k < parts.length; ++k) {
                    head = parts.slice(0, k).join(" • ") + " •"
                    twoLineHead.text = head
                    if (Math.abs(twoLineHead.advanceWidth - twoLineCopy.lineWidths[0]) < 0.75) break
                }
                twoLineHead.text = head + " " + parts[k].split(" ")[0].replace(/-.*/, "-")
                verify(twoLineHead.advanceWidth >= title.width + 0.5 - 0.01,
                       where + ": '" + twoLineHead.text + "' is " + twoLineHead.advanceWidth + " px")
            }
            verify(seen > 0, "'" + titles[t] + "' never takes two lines")
        }
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock
import "../ui/SwipeGesture.js" as SwipeGesture

// A double tap is one choice (DoubleTapGuard). A tablet's double taps come
// as touch, so these tap with touch events, whose times are real: the
// second tap comes a frame after the first and 20 px off it, as a finger
// lands, past Qt's own 10 px touch double-tap distance and inside the
// guard's radius. Tests whose first tap loads a screen widen the guard's
// window, so a slow machine cannot pull the two taps apart.
TestCase {
    id: testCase
    name: "DoubleTap"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app: null
    property var endpoint
    property var screen
    property var guard
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    function cleanup() {
        if (app) {
            app.destroy()
            app = null
            wait(0)
        }
    }

    function fresh() {
        cleanup()
        SeekMemory.reset()
        SteadyClock.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = component.createObject(testCase)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        guard = findChild(app, "doubleTapGuard")
        verify(guard)
        endpoint.reply({type: "TokenVerified", username: "player"})
    }

    function sent(type) {
        return endpoint.sentMessages.filter(function(m) { return m.type === type })
    }

    function lastOf(type) {
        var list = sent(type)
        return list.length ? list[list.length - 1] : null
    }

    function screenName() {
        return String(screen.source).split("/").pop()
    }

    function find(item, objectName, text) {
        if (!item) return null
        if (item.objectName === objectName && item.visible && (text === undefined || item.text === text))
            return item
        var kids = item.children
        for (var i = 0; kids && i < kids.length; i++) {
            var hit = find(kids[i], objectName, text)
            if (hit) return hit
        }
        return null
    }

    // Where `item` takes a tap, once its screen has settled: the press
    // there reaches it first.
    function centre(item) {
        verify(item, "no item to tap")
        tryVerify(function() {
            var p = item.mapToItem(app, item.width / 2, item.height / 2)
            var target = SwipeGesture.pressTarget(app, p.x, p.y)
            return target !== null && target.item === item
        }, 3000, (item.objectName || "item") + " takes a tap at its centre")
        return item.mapToItem(app, item.width / 2, item.height / 2)
    }

    function tapAt(x, y) {
        var touch = touchEvent(app)
        touch.press(0, app, x, y).commit()
        touch.release(0, app, x, y).commit()
    }

    function tap(item) {
        var p = centre(item)
        tapAt(p.x, p.y)
    }

    function doubleTap(item) {
        var p = centre(item)
        tapAt(p.x, p.y)
        wait(20)
        tapAt(p.x + 20, p.y)
    }

    function openHome() {
        fresh()
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: lastOf("RequestHome").request_id, wifi_connected: true,
                        ongoing_games: []})
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: []})
        compare(screenName(), "HomeScreen.qml")
    }

    function openBoardActions() {
        fresh()
        app.openGame("game0001")
        endpoint.reply({type: "BoardState", game_id: "game0001", fen: afterE5, turn: "white", your_color: "white",
                        white_time_ms: 600000, black_time_ms: 600000, initial_clock_ms: 600000,
                        legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
                        position_history: [startFen, afterE4, afterE5], move_history: ["e4", "e5"],
                        last_move: ["e7", "e5"], can_offer_draw: true, can_offer_takeback: true, rated: true,
                        speed: "rapid", game_stream_connected: true,
                        your_player: {id: "player", name: "player", rating: 1500},
                        opponent_player: {id: "kite", name: "Kite", rating: 1510}})
        screen.item.showGameActions = true
        wait(0)
    }

    function openReview() {
        fresh()
        app.navigateTo("GameHistoryScreen.qml")
        screen.item.selectGameForReview({game_id: "rev00001", opponent_name: "Kite", your_color: "white",
                                         result: "win", termination: "Resignation"})
        endpoint.reply({type: "GameMoves", game_id: "rev00001", request_id: lastOf("RequestGameMoves").request_id,
                        moves: ["e4", "e5"], fens: [startFen, afterE4, afterE5], line_hash: "h",
                        variation_storage: true, your_color: "white"})
        var variations = lastOf("RequestReviewVariations")
        if (variations)
            endpoint.reply({type: "ReviewVariations", review_id: variations.review_id, variations: {positions: []}})
        compare(screenName(), "GameReviewScreen.qml")
    }

    function test_theGuardTakesNoPressOfItsOwn() {
        openHome()
        // The platform's double-tap time, and no space: controls stay the
        // topmost press-takers for the swipes and the stress monkey.
        compare(guard.interval, Qt.styleHints.mouseDoubleClickInterval)
        compare(guard.width, 0)
        compare(guard.height, 0)
        compare(findChild(guard, "doubleTapGuardSwallow").enabled, false)
        var settings = findChild(app, "homeSettings")
        var p = centre(settings)
        var target = SwipeGesture.pressTarget(app, p.x, p.y)
        compare(target.item, settings)
        // A lone tap passes straight through.
        tap(settings)
        compare(screenName(), "SettingsScreen.qml")
        compare(guard.swallowedCount, 0)
    }

    function test_aDoubleTapOnSettingsOnlyOpensSettings() {
        openHome()
        guard.interval = 5000
        compare(app.darkMode, false)
        doubleTap(findChild(app, "homeSettings"))
        // The second tap landed on Settings' first row, Dark mode.
        compare(screenName(), "SettingsScreen.qml")
        compare(app.darkMode, false)
        compare(sent("SaveSettings").length, 0)
        compare(guard.swallowedCount, 1)
    }

    function test_aQuickTapElsewhereIsItsOwnChoice() {
        openHome()
        guard.interval = 5000
        tap(findChild(app, "homeSettings"))
        compare(screenName(), "SettingsScreen.qml")
        wait(20)
        // Dark mode's switch sits far from where Settings was tapped.
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        tap(darkMode)
        compare(app.darkMode, true)
        compare(sent("SaveSettings").length, 1)
        compare(guard.swallowedCount, 0)
    }

    function test_aDoubleTapOnAGameActionOnlyArmsIt_data() {
        return [
            {tag: "resign", action: "Resign", message: "Resign"},
            {tag: "draw", action: "Offer draw", message: "DrawAction"}
        ]
    }

    function test_aDoubleTapOnAGameActionOnlyArmsIt(data) {
        openBoardActions()
        guard.interval = 5000
        var primary = find(app, "confirmActionPrimary", data.action)
        doubleTap(primary)
        compare(sent(data.message).length, 0)
        verify(primary.text !== data.action, "the first tap arms the action")
        compare(screen.item.showGameActions, true)
        compare(guard.swallowedCount, 1)
        // A tap after the double-tap time is a choice: it confirms.
        guard.interval = Qt.styleHints.mouseDoubleClickInterval
        wait(guard.interval + 100)
        tap(primary)
        compare(sent(data.message).length, 1)
    }

    function test_aBurstOfTapsOnResignStillOnlyArmsIt() {
        openBoardActions()
        guard.interval = 5000
        var primary = find(app, "confirmActionPrimary", "Resign")
        var p = centre(primary)
        tapAt(p.x, p.y)
        wait(20)
        tapAt(p.x + 20, p.y)
        wait(20)
        tapAt(p.x - 20, p.y)
        compare(sent("Resign").length, 0)
        compare(guard.swallowedCount, 2)
    }

    function test_aDoubleTapOnBackStepsBackOnce() {
        openReview()
        guard.interval = 5000
        var back = findChild(app, "topBarBackButton")
        compare(back.text, "History")
        var homeReads = sent("RequestHome").length
        doubleTap(back)
        compare(screenName(), "GameHistoryScreen.qml")
        compare(sent("RequestHome").length, homeReads)
        compare(guard.swallowedCount, 1)
    }

    function test_aDoubleTapOnAToggleFlipsItOnce() {
        fresh()
        app.navigateTo("SettingsScreen.qml")
        guard.interval = 5000
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        doubleTap(darkMode)
        compare(app.darkMode, true)
        compare(sent("SaveSettings").length, 1)
        compare(guard.swallowedCount, 1)
    }

    function test_quickTapsOnTheSameControlStillCount() {
        openReview()
        guard.interval = 5000
        screen.item.goFirst()
        compare(screen.item.currentIndex, 0)
        doubleTap(findChild(app, "reviewNextButton"))
        compare(screen.item.currentIndex, 2)
        compare(guard.swallowedCount, 0)
    }

    // Event times that never move, as a platform might leave them, still
    // let a double tap be caught, and the wall clock lets a later tap count.
    function test_eventTimesThatNeverMoveFallBackToTheWallClock() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        guard.press(p.x, p.y, 0)
        guard.release(p.x, p.y, 0)
        app.navigateTo("SettingsScreen.qml")
        guard.press(p.x + 20, p.y, 0)
        verify(guard.swallowing)
        guard.release(p.x + 20, p.y, 0)
        wait(guard.wallLimit + 100)
        guard.press(p.x, p.y, 0)
        verify(!guard.swallowing)
        guard.release(p.x, p.y, 0)
    }

    // A slow tablet's screen: every load holds the app `ms` long, as
    // building a screen on the tablet's processor can.
    property int slowLoadMs: 0
    function holdTheLoad() {
        var until = Date.now() + testCase.slowLoadMs
        while (Date.now() < until) {}
    }

    function slowLoads(ms) {
        testCase.slowLoadMs = ms
        screen.loaded.connect(testCase.holdTheLoad)
    }

    function stopSlowLoads() {
        screen.loaded.disconnect(testCase.holdTheLoad)
        testCase.slowLoadMs = 0
    }

    // The double-tap time counts from when the first tap's screen was
    // drawn: a second tap made just after a slow Settings appeared is
    // still the first's, though it came well past the double-tap time
    // after the first tap.
    function test_aSlowAnswerStartsTheDoubleTapTimeWhenItShows() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        slowLoads(600)
        tapAt(p.x, p.y)
        stopSlowLoads()
        compare(screenName(), "SettingsScreen.qml")
        wait(100)
        tapAt(p.x + 20, p.y)
        compare(app.darkMode, false)
        compare(sent("SaveSettings").length, 0)
        compare(guard.swallowedCount, 1)
        // Past the double-tap time since Settings was drawn, a tap is a choice.
        wait(guard.interval + 100)
        tapAt(p.x, p.y)
        compare(app.darkMode, true)
        compare(sent("SaveSettings").length, 1)
        compare(guard.swallowedCount, 1)
    }

    // A tap made while the app still built the first tap's screen waits in
    // the queue and arrives before any frame: the first tap's too. A mouse,
    // whose times QtTest makes up, keeps the plain double-tap time, and so
    // does a window that never reports its frames.
    function test_aTapMadeWhileTheAppWasBusyIsTheFirstTaps_data() {
        return [
            {tag: "touch", realClock: true, frames: true, swallowed: true},
            {tag: "mouse", realClock: false, frames: true, swallowed: false},
            {tag: "touch, no frames reported", realClock: true, frames: false, swallowed: false}
        ]
    }

    function test_aTapMadeWhileTheAppWasBusyIsTheFirstTaps(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        verify(guard.framesReported)
        guard.framesReported = data.frames
        guard.press(p.x, p.y, 1000, data.realClock)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        testCase.slowLoadMs = 800
        holdTheLoad()
        testCase.slowLoadMs = 0
        // 700 ms after the first, past the double-tap time on its own.
        guard.press(p.x + 20, p.y, 1701, data.realClock)
        compare(guard.swallowing, data.swallowed)
        guard.release(p.x + 20, p.y, 1702)
    }

    // A render loop that only says it rendered (afterRendering, which Qt's
    // own scene-graph rendering sends whatever the loop) still reports its
    // frames, as one that only says it swapped does.
    function test_eitherFrameSignalReportsAFrame_data() {
        return [{tag: "rendered", signal: "afterRendering"}, {tag: "swapped", signal: "frameSwapped"}]
    }

    function test_eitherFrameSignalReportsAFrame(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        guard.framesReported = false
        compare(guard.tapShownAt, 0)
        app.Window.window[data.signal]()
        verify(guard.framesReported)
        verify(guard.tapShownAt > 0)
    }

    // A tap that changes nothing on screen brings no frame; its answer
    // counts as drawn soon after, so a screen that opens a second later
    // does not stretch the window over a tap aimed at it.
    function test_aTapThatChangesNothingLeavesNoLongWindow() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var start = Date.now()
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        tryVerify(function() { return guard.tapShownAt > 0 }, 2000)
        verify(guard.tapShownAt - guard.lastTap.wall <= guard.drawnWithin + 200,
               "drawn " + (guard.tapShownAt - guard.lastTap.wall) + " ms after the tap")
        wait(1000)
        app.navigateTo("SettingsScreen.qml")
        guard.press(p.x + 20, p.y, 1001 + Date.now() - start, true)
        verify(!guard.swallowing)
        guard.release(p.x + 20, p.y, 1002 + Date.now() - start)
    }

    function test_aDragLeavesNoTapBehind() {
        openBoardActions()
        guard.interval = 5000
        var primary = find(app, "confirmActionPrimary", "Resign")
        var p = centre(primary)
        var touch = touchEvent(app)
        touch.press(0, app, p.x, p.y).commit()
        touch.move(0, app, p.x, p.y - 200).commit()
        touch.release(0, app, p.x, p.y - 200).commit()
        compare(guard.lastTap, null)
        compare(primary.text, "Resign")
        wait(20)
        tap(primary)
        verify(primary.text !== "Resign", "a tap after a drag arms as usual")
        compare(guard.swallowedCount, 0)
    }

    // Whether `item` lies inside `part`.
    function within(item, part) {
        for (var at = item; at; at = at.parent)
            if (at === part) return true
        return false
    }

    // A far tap made while the app still built the first tap's screen
    // lands on that screen before anyone saw it, before even its layout
    // was done: a re-tap along a wide button, or a finger already on its
    // way to the next choice. It is the first tap's too, and so is the
    // next one made before any frame. A mouse keeps the plain rule, and so
    // does a window that never reports its frames.
    function test_aFarTapMadeWhileTheAppWasBusyIsTheFirstTaps_data() {
        return [
            {tag: "touch", realClock: true, frames: true, swallowed: true},
            {tag: "mouse", realClock: false, frames: true, swallowed: false},
            {tag: "touch, no frames reported", realClock: true, frames: false, swallowed: false}
        ]
    }

    function test_aFarTapMadeWhileTheAppWasBusyIsTheFirstTaps(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        wait(guard.wallLimit + 100)
        verify(guard.framesReported)
        guard.framesReported = data.frames
        guard.press(p.x, p.y, 1000, data.realClock)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        testCase.slowLoadMs = 800
        holdTheLoad()
        testCase.slowLoadMs = 0
        // Where Dark mode's switch is going, far from Settings on Home:
        // whatever of Settings stands there now takes the press.
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        var q = darkMode.mapToItem(app, darkMode.width / 2, darkMode.height / 2)
        verify(!guard.near(q.x, q.y, p.x, p.y))
        verify(within(guard.control(q.x, q.y).item, screen.item), "Settings takes the press")
        guard.press(q.x, q.y, 1701, data.realClock)
        compare(guard.swallowing, data.swallowed)
        guard.release(q.x, q.y, 1702)
        // Then where History was on Home, far from both.
        verify(!guard.near(history.x, history.y, q.x, q.y))
        verify(within(guard.control(history.x, history.y).item, screen.item), "Settings takes the press")
        guard.press(history.x, history.y, 1801, data.realClock)
        compare(guard.swallowing, data.swallowed)
        guard.release(history.x, history.y, 1802)
        compare(guard.swallowedCount, data.swallowed ? 2 : 0)
    }

    // Once the first tap's answer is drawn, a far tap is a choice, however
    // soon it comes.
    function test_aFarTapAfterTheAnswerWasDrawnIsItsOwnChoice() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var start = Date.now()
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        var q = centre(findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea"))
        tryVerify(function() { return guard.tapShownAt > 0 }, 2000)
        verify(!guard.near(q.x, q.y, p.x, p.y))
        guard.press(q.x, q.y, 1001 + Date.now() - start, true)
        verify(!guard.swallowing)
        guard.release(q.x, q.y, 1002 + Date.now() - start)
    }

    // A quick tap on what was already there counts, drawn or not: a
    // piece's square, then where it goes, before the tablet has shown the
    // piece picked up.
    function test_aQuickTapOnWhatWasAlreadyThereCounts() {
        openBoardActions()
        screen.item.showGameActions = false
        wait(guard.wallLimit + 100)
        var g1 = findChild(app, "boardSquare-g1")
        var f3 = findChild(app, "boardSquare-f3")
        var from = g1.mapToItem(app, g1.width / 2, g1.height / 2)
        var to = f3.mapToItem(app, f3.width / 2, f3.height / 2)
        // The board's own input takes a press on any of its squares.
        var board = guard.control(from.x, from.y).item
        verify(within(board, screen.item), "the board takes the press")
        guard.press(from.x, from.y, 1000, true)
        guard.release(from.x, from.y, 1001)
        screen.item.onSquareTapped("g1")
        testCase.slowLoadMs = 300
        holdTheLoad()
        testCase.slowLoadMs = 0
        verify(!guard.near(to.x, to.y, from.x, from.y))
        compare(guard.control(to.x, to.y).item, board)
        guard.press(to.x, to.y, 1101, true)
        verify(!guard.swallowing)
        guard.release(to.x, to.y, 1102)
    }

    // A sheet the first tap showed is a part it brought up: a far tap on
    // it before it was drawn is the first tap's.
    function test_aFarTapOnASheetNotYetDrawnIsTheFirstTaps() {
        openBoardActions()
        screen.item.showGameActions = false
        var p = centre(findChild(app, "boardGameActionsButton"))
        wait(guard.wallLimit + 100)
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        screen.item.showGameActions = true
        testCase.slowLoadMs = 300
        holdTheLoad()
        testCase.slowLoadMs = 0
        var resign = find(app, "confirmActionPrimary", "Resign")
        var q = resign.mapToItem(app, resign.width / 2, resign.height / 2)
        verify(!guard.near(q.x, q.y, p.x, p.y))
        verify(within(guard.control(q.x, q.y).item, findChild(app, "gameActionsLoader").item),
               "the sheet takes the press")
        guard.press(q.x, q.y, 1301, true)
        verify(guard.swallowing)
        guard.release(q.x, q.y, 1302)
        compare(guard.swallowedCount, 1)
    }

    // Taps made while the first tap's answer is still undrawn cannot make
    // what it brought up seen: not a blind tap on a spot where nothing
    // takes it (the top bar's title), not a slide the guard took, not a
    // touch that was cancelled. A tap on unseen Settings after any of them
    // is still the first tap's.
    function test_blindTapsLeaveAnUndrawnAnswerUnseen_data() {
        return [{tag: "a tap where nothing takes it"}, {tag: "a slide"}, {tag: "a cancelled touch"}]
    }

    function test_blindTapsLeaveAnUndrawnAnswerUnseen(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        verify(guard.framesReported)
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        testCase.slowLoadMs = 800
        holdTheLoad()
        testCase.slowLoadMs = 0
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        var q = darkMode.mapToItem(app, darkMode.width / 2, darkMode.height / 2)
        if (data.tag === "a slide") {
            guard.press(q.x, q.y, 1601, true)
            verify(guard.swallowing)
            guard.release(q.x, q.y + 200, 1650)
        } else {
            compare(guard.control(title.x, title.y).item, null)
            guard.press(title.x, title.y, 1601, true)
            verify(!guard.swallowing)
            if (data.tag === "a cancelled touch")
                guard.cancel()
            else
                guard.release(title.x, title.y, 1602)
        }
        verify(guard.lastTap !== null)
        verify(within(guard.control(history.x, history.y).item, screen.item), "Settings takes the press")
        guard.press(history.x, history.y, 1801, true)
        verify(guard.swallowing)
        guard.release(history.x, history.y, 1802)
    }

    // A frame drawn while a finger is still down shows that finger the
    // first tap's answer: after it lifts, a quick tap on what was drawn
    // counts.
    function test_aFrameDrawnWhileAFingerIsDownShowsTheAnswer() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        testCase.slowLoadMs = 800
        holdTheLoad()
        testCase.slowLoadMs = 0
        guard.press(title.x, title.y, 1601, true)
        verify(!guard.swallowing)
        var down = Date.now()
        tryVerify(function() { return guard.tapShownAt > 0 }, 2000, "Settings drawn")
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        var q = darkMode.mapToItem(app, darkMode.width / 2, darkMode.height / 2)
        compare(guard.control(q.x, q.y).item, darkMode)
        var lifted = 1601 + Date.now() - down
        guard.release(title.x, title.y, lifted)
        guard.press(q.x, q.y, lifted + 50, true)
        verify(!guard.swallowing)
        guard.release(q.x, q.y, lifted + 51)
    }

    // On a threaded render loop the window is synced with the app held and
    // drawn on another thread, whose word of each frame comes queued: a
    // frame synced before the tap's control answered can be reported after
    // the release, its sync's own word before the release or after it. It
    // is not the answer, and a far tap made after it, before the answer's
    // own frame, is still the first tap's.
    function test_aFrameSyncedBeforeTheTapIsNotItsAnswer_data() {
        return [{tag: "sync reported before the release", reportedBefore: true},
                {tag: "sync reported after the release", reportedBefore: false}]
    }

    function test_aFrameSyncedBeforeTheTapIsNotItsAnswer(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        window.afterAnimating()
        if (data.reportedBefore) window.afterSynchronizing()
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        if (!data.reportedBefore) window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        verify(guard.framesReported)
        compare(guard.tapShownAt, 0)
        verify(within(guard.control(history.x, history.y).item, screen.item), "Settings takes the press")
        guard.press(history.x, history.y, 1101, true)
        verify(guard.swallowing)
        guard.release(history.x, history.y, 1102)
        compare(guard.swallowedCount, 1)
        // The answer's own frame, synced after the release.
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        verify(guard.tapShownAt > 0)
    }

    // Nor does such a frame show the answer to a finger held down through
    // it: after that blind tap, a tap on unseen Settings is still the
    // first tap's.
    function test_aFrameSyncedBeforeTheTapShowsAHeldFingerNothing() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        window.afterAnimating()
        window.afterSynchronizing()
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        compare(guard.control(title.x, title.y).item, null)
        guard.press(title.x, title.y, 1101, true)
        verify(!guard.swallowing)
        window.afterRendering()
        guard.release(title.x, title.y, 1150)
        compare(guard.tapShownAt, 0)
        guard.press(history.x, history.y, 1201, true)
        verify(guard.swallowing)
        guard.release(history.x, history.y, 1202)
    }

    // Wall times come from SteadyClock: the tablet setting its clock back
    // between the taps of a double tap cannot make the second look older
    // than the first and slip past.
    function test_aClockSetBackBetweenTheTapsStillCatchesTheSecond() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var wall = Date.now()
        SteadyClock.reset(function() { return wall })
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        wall -= 60000
        guard.press(p.x + 20, p.y, 1021, true)
        verify(guard.swallowing)
        guard.release(p.x + 20, p.y, 1022)
        compare(guard.swallowedCount, 1)
        SteadyClock.reset()
    }

    // A clock set forward looks like a sleep, when the events' clock stands
    // still and the wall's runs on. After an hour asleep, a tap is a
    // choice, however near its event time is to the last tap's.
    function test_aTapAfterASleepIsItsOwnChoice() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var wall = Date.now()
        SteadyClock.reset(function() { return wall })
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        wall += 3600000
        guard.press(p.x + 20, p.y, 1021, true)
        verify(!guard.swallowing)
        guard.release(p.x + 20, p.y, 1022)
        compare(guard.swallowedCount, 0)
        SteadyClock.reset()
    }

    // The guard's settle timer, fired as its interval would: no wait, so
    // the window draws no frame of its own meanwhile.
    function fireAnswerSettle() {
        var kids = guard.resources
        for (var i = 0; i < kids.length; ++i) {
            var t = kids[i]
            if (t && typeof t.restart === "function" && t.interval === guard.drawnWithin) {
                t.triggered()
                return
            }
        }
        fail("no settle timer in the guard")
    }

    // A blind tap made while the answer's frame was being drawn (synced
    // after the first tap, its word not yet in) carries the first tap's
    // parts and leaves that frame to come: once it is in, Settings has
    // been seen and a tap on it is a choice.
    function test_aBlindTapBeforeTheAnswersFrameKeepsThatFrame() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        compare(guard.control(title.x, title.y).item, null)
        guard.press(title.x, title.y, 1101, true)
        verify(!guard.swallowing)
        guard.release(title.x, title.y, 1102)
        window.afterRendering()
        window.frameSwapped()
        verify(guard.tapShownAt > 0)
        verify(within(guard.control(history.x, history.y).item, screen.item), "Settings takes the press")
        guard.press(history.x, history.y, 1252, true)
        verify(!guard.swallowing)
        guard.release(history.x, history.y, 1253)
        compare(guard.swallowedCount, 0)
    }

    // A render thread can take longer than the settle time to draw the
    // answer's frame: the frame, not the timer, dates the answer, so a far
    // tap made before it is still the first tap's. A frame never reported
    // waits no longer than wallLimit.
    function test_aSlowAnswerFrameDatesTheAnswer_data() {
        return [{tag: "frame reported", reported: true}, {tag: "frame never reported", reported: false}]
    }

    function test_aSlowAnswerFrameDatesTheAnswer(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        wait(guard.wallLimit + 100)
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        wall += guard.drawnWithin
        fireAnswerSettle()
        compare(guard.tapShownAt, 0)
        if (data.reported) {
            wall += 100
            verify(within(guard.control(history.x, history.y).item, screen.item), "Settings takes the press")
            guard.press(history.x, history.y, 1001 + guard.drawnWithin + 100, true)
            verify(guard.swallowing)
            guard.release(history.x, history.y, 1002 + guard.drawnWithin + 100)
            compare(guard.swallowedCount, 1)
            window.afterRendering()
            compare(guard.tapShownAt, wall)
        } else {
            wall += guard.wallLimit
            fireAnswerSettle()
            compare(guard.tapShownAt, wall)
        }
        SteadyClock.reset()
    }

    // A loop that gives up on a frame after its afterAnimating (a failed
    // beginFrame) leaves a sync counted as pending that never comes. The
    // settle timer drops it, so it costs at most the next tap's frame,
    // not every later one.
    function test_aSyncNeverMadeCostsOneAnswerAtMost() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        window.afterAnimating()
        for (var i = 0; i < 2; ++i) {
            guard.press(p.x, p.y, 1000 + 5000 * i, true)
            guard.release(p.x, p.y, 1001 + 5000 * i)
            window.afterAnimating()
            window.afterSynchronizing()
            window.afterRendering()
            window.frameSwapped()
            if (i === 1) verify(guard.tapShownAt > 0, "the second tap's answer is dated at its frame")
            fireAnswerSettle()
            compare(guard.syncsPending, 0)
            verify(guard.tapShownAt > 0)
        }
    }

    // A threaded loop syncs a frame that changes nothing and draws none.
    // The settle timer waits on the first frame synced since the tap only
    // once, and not at all once a later sync shows it dropped, so such a
    // frame cannot stretch the double-tap time towards wallLimit and
    // swallow a deliberate second tap.
    function test_aDroppedFrameStretchesNoDoubleTap_data() {
        return [{tag: "a later sync", later: true}, {tag: "no later sync", later: false}]
    }

    function test_aDroppedFrameStretchesNoDoubleTap(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        if (data.later) {
            window.afterAnimating()
            window.afterSynchronizing()
        }
        wall += guard.drawnWithin
        fireAnswerSettle()
        if (!data.later) {
            compare(guard.tapShownAt, 0)
            wall += guard.drawnWithin
            fireAnswerSettle()
        }
        compare(guard.tapShownAt, wall)
        var gap = guard.interval + 2 * guard.drawnWithin + 100
        wall = 50000 + gap
        verify(guard.control(p.x, p.y).item !== null, "Settings has a control where Home's was")
        guard.press(p.x, p.y, 1001 + gap, true)
        verify(!guard.swallowing)
        guard.release(p.x, p.y, 1002 + gap)
        compare(guard.swallowedCount, 0)
        SteadyClock.reset()
    }

    // A tap on a control counted while the first tap's answer was undrawn
    // can bring up more of its own. The first tap's frame, synced before
    // the second tap's release and reported after it, shows the first
    // answer only: a tap on the second tap's sheet, not yet drawn, is
    // swallowed.
    function test_aCarriedTapsOwnAnswerIsNotShownByTheFirstTapsFrame_data() {
        return [{tag: "sync reported before tap 2", early: true},
                {tag: "sync pending at tap 2", early: false}]
    }

    function test_aCarriedTapsOwnAnswerIsNotShownByTheFirstTapsFrame(data) {
        openBoardActions()
        screen.item.showGameActions = false
        var actions = centre(findChild(app, "boardGameActionsButton"))
        wait(guard.wallLimit + 100)
        var g1 = findChild(app, "boardSquare-g1")
        var from = g1.mapToItem(app, g1.width / 2, g1.height / 2)
        verify(!guard.near(from.x, from.y, actions.x, actions.y))
        var window = app.Window.window
        guard.press(from.x, from.y, 1000, true)
        guard.release(from.x, from.y, 1001)
        screen.item.onSquareTapped("g1")
        window.afterAnimating()
        if (data.early) window.afterSynchronizing()
        guard.press(actions.x, actions.y, 1101, true)
        verify(!guard.swallowing)
        verify(guard.pressed.carried, "tap 2 carries tap 1's parts")
        guard.release(actions.x, actions.y, 1102)
        screen.item.showGameActions = true
        if (!data.early) window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        compare(guard.tapShownAt, 0, "tap 1's frame does not show tap 2's sheet")
        var resign = find(app, "confirmActionPrimary", "Resign")
        var q = resign.mapToItem(app, resign.width / 2, resign.height / 2)
        verify(!guard.near(q.x, q.y, actions.x, actions.y))
        verify(within(guard.control(q.x, q.y).item, findChild(app, "gameActionsLoader").item), "the sheet takes the press")
        guard.press(q.x, q.y, 1201, true)
        verify(guard.swallowing, "a tap on the undrawn sheet is swallowed")
        guard.release(q.x, q.y, 1202)
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        verify(guard.tapShownAt > 0, "the sheet's own frame dates it")
    }

    // Nor does that frame start a carried tap's double-tap time: Resign,
    // armed by the second tap, keeps its re-tap swallowed until its own
    // frame is drawn.
    function test_aCarriedTapsDoubleTapTimeRunsFromItsOwnFrame() {
        openBoardActions()
        var draw = find(app, "confirmActionPrimary", "Offer draw")
        var resign = find(app, "confirmActionPrimary", "Resign")
        var d = centre(draw)
        var r = centre(resign)
        verify(!guard.near(d.x, d.y, r.x, r.y))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(d.x, d.y, 1000, true)
        guard.release(d.x, d.y, 1001)
        draw.clicked()
        window.afterAnimating()
        window.afterSynchronizing()
        wall = 50100
        guard.press(r.x, r.y, 1101, true)
        verify(!guard.swallowing)
        verify(guard.pressed.carried)
        guard.release(r.x, r.y, 1102)
        resign.clicked()
        verify(resign.text !== "Resign", "armed")
        wall = 50170
        window.afterRendering()
        window.frameSwapped()
        window.afterAnimating()
        window.afterSynchronizing()
        wall = 50100 + guard.interval + 120
        guard.press(r.x + 20, r.y, 1102 + guard.interval + 120, true)
        var swallowed = guard.swallowing
        guard.release(r.x + 20, r.y, 1103 + guard.interval + 120)
        SteadyClock.reset()
        verify(swallowed, "a re-tap on Resign before its armed frame is drawn is swallowed")
    }

    function pendingSweep() {
        var kids = guard.resources
        for (var i = 0; i < kids.length; ++i)
            if (kids[i] && kids[i].objectName === "doubleTapGuardPendingSweep") return kids[i]
        return null
    }

    // A sync lost after its afterAnimating is dropped by a timer that
    // frames start and taps do not restart, so while taps come closer than
    // the settle time it still costs one answer, not every tap's.
    function test_aLostSyncIsDroppedWhileTapsComeQuickly() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var spot = centre(findChild(app, "homeGameHistory"))
        verify(!guard.near(p.x, p.y, spot.x, spot.y))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        window.afterAnimating()
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        for (var i = 0; i < 2; ++i) {
            window.afterAnimating()
            window.afterSynchronizing()
            window.afterRendering()
            window.frameSwapped()
        }
        verify(guard.tapShownAt > 0)
        var sweep = pendingSweep()
        verify(sweep !== null, "the guard has a timer for pending syncs")
        verify(sweep.running, "frames started it")
        sweep.triggered()
        compare(guard.syncsPending, 0)
        guard.press(spot.x, spot.y, 1151, true)
        verify(!guard.swallowing)
        verify(!guard.pressed.carried)
        guard.release(spot.x, spot.y, 1152)
        app.navigateTo("GameHistoryScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        verify(guard.tapShownAt > 0, "the second tap's answer is dated at its own frame")
    }

    // A carried tap on a control that brings nothing up: the first tap's
    // frame, synced before its release, still shows the first answer, so
    // a tap on the screen that answer opened is a choice even before the
    // second tap's own answer is dated.
    function test_aCarriedTapOnAControlSeesTheFirstAnswerAtItsFrame() {
        openHome()
        app.navigateTo("SettingsScreen.qml")
        var back = centre(findChild(app, "topBarBackButton"))
        var first = centre(findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea"))
        verify(!guard.near(back.x, back.y, first.x, first.y))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        guard.press(first.x, first.y, 1000, true)
        guard.release(first.x, first.y, 1001)
        app.navigateTo("GameHistoryScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        compare(guard.control(back.x, back.y).item, findChild(app, "topBarBackButton"))
        guard.press(back.x, back.y, 1101, true)
        verify(!guard.swallowing)
        verify(guard.pressed.carried, "tap 2 carries tap 1's parts")
        guard.release(back.x, back.y, 1102)
        window.afterRendering()
        window.frameSwapped()
        var h = null
        for (var y = 0; !h && y < app.height; y += 20)
            for (var x = 0; !h && x < app.width; x += 20)
                if (within(guard.control(x, y).item, screen.item) && !guard.near(x, y, back.x, back.y)) h = {x: x, y: y}
        verify(h !== null, "History takes a press somewhere")
        guard.press(h.x, h.y, 1252, true)
        verify(!guard.swallowing, "History was drawn by the first tap's frame")
        guard.release(h.x, h.y, 1253)
        compare(guard.swallowedCount, 0)
    }

    // Whether any of the guard's timers runs.
    function guardTimerRunning() {
        var kids = guard.resources
        for (var i = 0; i < kids.length; ++i)
            if (kids[i] && "triggeredOnStart" in kids[i] && kids[i].running) return true
        return false
    }

    // A timer's end asks the window for one more frame, so a timer that
    // every frame started would keep a threaded render loop drawing for
    // ever. Once the answer is drawn and the settle timer has run, a frame
    // starts none of the guard's timers.
    function test_aFrameStartsNoTimerOnceTheAnswerIsDrawn() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        tryVerify(function() { return guard.tapShownAt > 0 }, 2000, "Settings drawn")
        tryVerify(function() { return !guardTimerRunning() }, 2000, "the guard's timers ran out")
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        verify(!guardTimerRunning(), "a frame started a timer")
        wait(300)
        verify(!guardTimerRunning(), "a frame started a timer")
    }

    // A frame reported again with no sync of its own after a carried tap on
    // a control (a loop that reports no syncs) counts, as every frame does
    // on such a loop: it dates that tap's answer, and a tap on the sheet it
    // drew, made after it, is a choice.
    function test_aFrameWithNoSyncOfItsOwnDatesACarriedTapsAnswer() {
        openBoardActions()
        screen.item.showGameActions = false
        var actions = centre(findChild(app, "boardGameActionsButton"))
        wait(guard.wallLimit + 100)
        var g1 = findChild(app, "boardSquare-g1")
        var from = g1.mapToItem(app, g1.width / 2, g1.height / 2)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(from.x, from.y, 1000, true)
        guard.release(from.x, from.y, 1001)
        screen.item.onSquareTapped("g1")
        wall = 50100
        guard.press(actions.x, actions.y, 1101, true)
        verify(!guard.swallowing)
        verify(guard.pressed.carried, "the second tap carries the first's parts")
        guard.release(actions.x, actions.y, 1102)
        screen.item.showGameActions = true
        wall = 50150
        var reported = guard.syncsReported
        window.afterRendering()
        window.frameSwapped()
        compare(guard.syncsReported, reported, "no sync reported")
        compare(guard.tapShownAt, 50150)
        compare(guard.carriedAnswers.length, 0, "a dated answer leaves no carried tap waiting")
        var resign = find(app, "confirmActionPrimary", "Resign")
        var q = resign.mapToItem(app, resign.width / 2, resign.height / 2)
        verify(!guard.near(q.x, q.y, actions.x, actions.y))
        wall = 50250
        guard.press(q.x, q.y, 1202, true)
        var swallowed = guard.swallowing
        guard.release(q.x, q.y, 1203)
        SteadyClock.reset()
        verify(!swallowed, "a tap 50 ms after the sheet was drawn counts")
    }

    // An app busy drawing takes input after: a tap made before the first
    // tap's answer was drawn, on a spot nothing takes, can be taken in only
    // after that frame. Once drawn, the answer stays seen: a tap made on
    // it after the frame is a choice.
    function test_aBlindTapTakenInAfterTheFrameLeavesTheAnswerSeen() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        wall = 50150
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        compare(guard.tapShownAt, 50150)
        // Made 49 ms after the lift, before the frame; taken in at 50160.
        wall = 50160
        compare(guard.control(title.x, title.y).item, null)
        guard.press(title.x, title.y, 1050, true)
        verify(!guard.swallowing)
        guard.release(title.x, title.y, 1060)
        var darkMode = findChild(findChild(app, "darkModeSetting"), "settingsToggleTapArea")
        var q = darkMode.mapToItem(app, darkMode.width / 2, darkMode.height / 2)
        verify(!guard.near(q.x, q.y, title.x, title.y))
        verify(within(guard.control(q.x, q.y).item, screen.item), "Settings takes the press")
        wall = 50300
        guard.press(q.x, q.y, 1200, true)
        var swallowed = guard.swallowing
        guard.release(q.x, q.y, 1201)
        SteadyClock.reset()
        verify(!swallowed, "Settings was drawn before this tap was made")
        compare(guard.swallowedCount, 0)
    }

    // A re-tap a hand's width along a wide button, made before the button
    // it armed was drawn, aims at the button as it was: where it lands on
    // the armed button, however far along, it is the first tap's, a blind
    // tap elsewhere in between or not. Made after that frame, it is a
    // choice.
    function test_aFarReTapAlongTheButtonItArmedIsTheFirstTaps_data() {
        return [{tag: "made before the armed button was drawn", drawn: false, between: false},
                {tag: "made before, after a blind tap where nothing takes it", drawn: false, between: true},
                {tag: "made after", drawn: true, between: false}]
    }

    function test_aFarReTapAlongTheButtonItArmedIsTheFirstTaps(data) {
        openBoardActions()
        var resign = find(app, "confirmActionPrimary", "Resign")
        centre(resign)
        var a = resign.mapToItem(app, 10, resign.height / 2)
        wait(guard.wallLimit + 100)
        compare(guard.control(a.x, a.y).item, resign)
        // Spots along the button, out of a re-tap's reach from the first.
        var along = []
        for (var x = 0; x < app.width; x += 8)
            if (guard.control(x, a.y).item === resign && !guard.near(x, a.y, a.x, a.y)) along.push(x)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(a.x, a.y, 1000, true)
        guard.release(a.x, a.y, 1001)
        resign.clicked()
        verify(resign.text !== "Resign", "armed")
        // Laid out as before any frame: Keep playing goes below the button.
        resign.parent.forceLayout()
        // The farthest of them still on the button, armed.
        var b = null
        for (var i = along.length - 1; i >= 0 && !b; --i)
            if (guard.control(along[i], a.y).item === resign) b = {x: along[i], y: a.y}
        verify(b !== null, "the armed button reaches past a re-tap's reach")
        if (data.between) {
            var blank = null
            for (var y = 0; !blank && y < app.height; y += 16)
                for (var bx = 0; !blank && bx < app.width; bx += 16)
                    if (guard.control(bx, y).item === null && !guard.near(bx, y, a.x, a.y) &&
                            !guard.near(bx, y, b.x, b.y)) blank = {x: bx, y: y}
            verify(blank !== null, "a spot nothing takes")
            wall = 50100
            guard.press(blank.x, blank.y, 1100, true)
            verify(!guard.swallowing)
            verify(guard.pressed.carried, "a blind tap")
            guard.release(blank.x, blank.y, 1101)
        }
        if (data.drawn) {
            wall = 50150
            window.afterAnimating()
            window.afterSynchronizing()
            window.afterRendering()
            window.frameSwapped()
            compare(guard.tapShownAt, 50150)
        }
        wall = 50200
        guard.press(b.x, b.y, 1200, true)
        var swallowed = guard.swallowing
        guard.release(b.x, b.y, 1201)
        SteadyClock.reset()
        compare(swallowed, !data.drawn)
        compare(guard.swallowedCount, data.drawn ? 0 : 1)
    }

    // A tap that just misses a button changes nothing: a quick tap onto
    // the button, well within a re-tap's reach, is a choice, from a finger
    // or a mouse.
    function test_aQuickTapAfterAMissIsItsOwnChoice_data() {
        return [{tag: "touch", realClock: true}, {tag: "mouse", realClock: false}]
    }

    function test_aQuickTapAfterAMissIsItsOwnChoice(data) {
        openHome()
        var settings = findChild(app, "homeSettings")
        centre(settings)
        wait(guard.wallLimit + 100)
        // Just past one of the button's edges, where nothing takes a press,
        // and just inside it.
        var w = settings.width, h = settings.height
        var spots = [[-15, h / 2, 15, h / 2], [w + 15, h / 2, w - 15, h / 2],
                     [w / 2, -15, w / 2, 15], [w / 2, h + 15, w / 2, h - 15]]
        var miss = null, hit = null
        for (var i = 0; i < spots.length && !miss; ++i) {
            var m = settings.mapToItem(app, spots[i][0], spots[i][1])
            var k = settings.mapToItem(app, spots[i][2], spots[i][3])
            if (m.x >= 0 && m.y >= 0 && m.x < app.width && m.y < app.height &&
                    guard.control(m.x, m.y).item === null && guard.control(k.x, k.y).item === settings) {
                miss = m
                hit = k
            }
        }
        verify(miss !== null, "a blank spot beside Settings")
        verify(guard.near(miss.x, miss.y, hit.x, hit.y))
        guard.press(miss.x, miss.y, 1000, data.realClock)
        verify(!guard.swallowing)
        guard.release(miss.x, miss.y, 1001)
        guard.press(hit.x, hit.y, 1100, data.realClock)
        verify(!guard.swallowing, "Settings was there all along")
        guard.release(hit.x, hit.y, 1101)
        compare(guard.swallowedCount, 0)
    }

    // Settings with the account section shown and Sign out ready to tap.
    function openSignOut() {
        openHome()
        app.navigateTo("SettingsScreen.qml")
        compare(screenName(), "SettingsScreen.qml")
        var primary = findChild(findChild(app, "settingsLogOutAction"), "confirmActionPrimary")
        // The page's stops come with its layout: reveal the account section
        // until Sign out is on the screen and stands still.
        var at = null
        tryVerify(function() {
            screen.item.revealAccount()
            var p = primary.mapToItem(app, 0, 0)
            var still = at !== null && at.x === p.x && at.y === p.y &&
                p.y >= 0 && p.y + primary.height <= app.height
            at = p
            return still
        }, 3000, "Sign out is shown and still")
        centre(primary)
        return primary
    }

    // Tap 1 arms Sign out and its frame is drawn. The next tap just misses
    // the button, where nothing takes it, and a third, near the miss and
    // quick after it, lands on "Tap again to sign out". A miss made quickly
    // after tap 1 keeps what tap 1 pressed, so the three are one choice, as
    // they are when the middle tap lands on the button; a miss made after
    // the double-tap time, the armed button seen, leaves the third tap a
    // choice of its own.
    function test_aTripleTapWhoseMiddleTapMissedIsOneChoice_data() {
        return [
            {tag: "middle tap misses", mid: "miss", swallowed: true},
            {tag: "middle tap lands on the button", mid: "hit", swallowed: true},
            {tag: "middle tap misses after the double-tap time", mid: "slow miss", swallowed: false}
        ]
    }

    function test_aTripleTapWhoseMiddleTapMissedIsOneChoice(data) {
        var primary = openSignOut()
        var r = centre(primary)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(r.x, r.y, 1000, true)
        guard.release(r.x, r.y, 1001)
        primary.clicked()
        compare(primary.text, "Tap again to sign out")
        primary.parent.forceLayout()
        wall = 50050
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        window.frameSwapped()
        compare(guard.tapShownAt, 50050)
        var top = primary.mapToItem(app, 0, 0).y
        var miss = {x: r.x + 60, y: top - 12}
        var hit = {x: r.x + 70, y: top + 15}
        compare(guard.control(miss.x, miss.y).item, null)
        compare(guard.control(hit.x, hit.y).item, primary)
        verify(guard.near(miss.x, miss.y, hit.x, hit.y))
        var mid = data.mid === "hit" ? {x: r.x + 30, y: top + 30} : miss
        verify(guard.near(mid.x, mid.y, hit.x, hit.y))
        // Past the double-tap time, with the 50 ms the answer took.
        var at = data.mid === "slow miss" ? guard.interval + 100 : 150
        wall = 50000 + at
        guard.press(mid.x, mid.y, 1001 + at, true)
        compare(guard.swallowing, data.mid === "hit")
        guard.release(mid.x, mid.y, 1002 + at)
        wall = 50150 + at
        guard.press(hit.x, hit.y, 1151 + at, true)
        var swallowed = guard.swallowing
        guard.release(hit.x, hit.y, 1152 + at)
        SteadyClock.reset()
        compare(swallowed, data.swallowed)
    }

    // The same with touch taps through the app: nothing is sent.
    function test_aRealTripleTapWhoseMiddleTapMissedSignsNothingOut() {
        var primary = openSignOut()
        var r = centre(primary)
        var top = primary.mapToItem(app, 0, 0).y
        wait(guard.wallLimit + 100)
        guard.interval = 5000
        tapAt(r.x, r.y)
        compare(primary.text, "Tap again to sign out")
        tryVerify(function() { return guard.tapShownAt > 0 }, 2000, "the armed button is drawn")
        var miss = {x: r.x + 60, y: top - 12}
        var hit = {x: r.x + 70, y: top + 15}
        compare(guard.control(miss.x, miss.y).item, null)
        compare(guard.control(hit.x, hit.y).item, primary)
        tapAt(miss.x, miss.y)
        wait(20)
        tapAt(hit.x, hit.y)
        compare(sent("LogOut").length, 0, "a triple tap signed out")
        compare(guard.swallowedCount, 1)
    }

    // Tap 1 arms Offer draw and its frame is synced. Tap 2, made before
    // that frame was drawn, arms Resign. Tap 1's frame, synced before tap
    // 2's release, is drawn: it shows "Confirm draw offer", and tap 2's own
    // frame is still being drawn when the settle timer runs. A confirm far
    // along the armed draw button is a choice, as its armed face is drawn;
    // one far along Resign, whose armed face is not, is still tap 2's.
    function test_aConfirmOnAControlAnEarlierFrameShowedArmed_data() {
        return [
            {tag: "on the draw offer, drawn armed", target: "draw", swallowed: false},
            {tag: "on Resign, armed and undrawn", target: "resign", swallowed: true}
        ]
    }

    function test_aConfirmOnAControlAnEarlierFrameShowedArmed(data) {
        openBoardActions()
        var draw = find(app, "confirmActionPrimary", "Offer draw")
        var resign = find(app, "confirmActionPrimary", "Resign")
        var d = centre(draw)
        centre(resign)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        var wall = 50000
        SteadyClock.reset(function() { return wall })
        guard.press(d.x, d.y, 1000, true)
        guard.release(d.x, d.y, 1001)
        draw.clicked()
        verify(draw.text !== "Offer draw", "the draw offer is armed")
        draw.parent.forceLayout()
        resign.parent.forceLayout()
        window.afterAnimating()
        window.afterSynchronizing()
        var r = resign.mapToItem(app, resign.width / 2, resign.height / 2)
        compare(guard.control(r.x, r.y).item, resign)
        verify(!guard.near(d.x, d.y, r.x, r.y))
        wall = 50100
        guard.press(r.x, r.y, 1100, true)
        verify(!guard.swallowing)
        verify(guard.pressed.carried, "tap 2 is made before tap 1's answer is drawn")
        guard.release(r.x, r.y, 1101)
        resign.clicked()
        verify(resign.text !== "Resign", "Resign is armed")
        resign.parent.forceLayout()
        wall = 50170
        window.afterRendering()
        window.frameSwapped()
        compare(guard.tapShownAt, 0, "tap 2's answer is still undrawn")
        window.afterAnimating()
        window.afterSynchronizing()
        wall = 50101 + guard.drawnWithin
        fireAnswerSettle()
        compare(guard.tapShownAt, 0, "the settle timer waits on tap 2's frame")
        var target = data.target === "draw" ? draw : resign
        var q = target.mapToItem(app, target.width - 12, target.height / 2)
        compare(guard.control(q.x, q.y).item, target)
        verify(!guard.near(q.x, q.y, d.x, d.y))
        verify(!guard.near(q.x, q.y, r.x, r.y))
        wall = 50450
        guard.press(q.x, q.y, 1450, true)
        var swallowed = guard.swallowing
        guard.release(q.x, q.y, 1451)
        SteadyClock.reset()
        compare(swallowed, data.swallowed)
    }

    // A tablet whose scene graph reports no frames gives the guard no word
    // of when an answer was drawn, so it keeps the plain double-tap time: a
    // guard that has never heard of a frame does not take the wall clock's
    // wait for a slow answer, and a re-tap after the double-tap time counts.
    function test_aGuardThatHasHeardOfNoFrameKeepsThePlainDoubleTapTime_data() {
        return [{tag: "within the double-tap time", late: false, swallowed: true},
                {tag: "after it, the answer slow", late: true, swallowed: false}]
    }

    function test_aGuardThatHasHeardOfNoFrameKeepsThePlainDoubleTapTime(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var component = Qt.createComponent("../ui/DoubleTapGuard.qml")
        compare(component.status, Component.Ready, component.errorString())
        // Outside any window, so no frame reaches it.
        var lone = component.createObject(null, {scope: app})
        verify(lone)
        var wall = Date.now()
        SteadyClock.reset(function() { return wall })
        lone.press(p.x, p.y, 1000, true)
        lone.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        wall += 1000
        verify(within(lone.control(p.x + 20, p.y).item, screen.item), "Settings takes the press")
        var at = 1001 + (data.late ? lone.interval + 100 : 100)
        lone.press(p.x + 20, p.y, at, true)
        var swallowed = lone.swallowing
        lone.release(p.x + 20, p.y, at + 1)
        SteadyClock.reset()
        lone.destroy()
        compare(swallowed, data.swallowed)
    }

    // A drag is no tap: once the last tap's answer is drawn, a slide leaves
    // no tap behind, and a quick tap where it lifted is a choice.
    function test_aQuickTapWhereASlideLiftedIsAChoice() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        verify(!guard.near(p.x, p.y, history.x, history.y))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        verify(guard.tapShownAt > 0)
        // A slide from Settings to History, Home still shown.
        guard.press(p.x, p.y, 1040, true)
        verify(!guard.swallowing)
        guard.release(history.x, history.y, 1080)
        guard.press(history.x + 20, history.y, 1100, true)
        verify(!guard.swallowing)
        guard.release(history.x + 20, history.y, 1101)
        compare(guard.swallowedCount, 0)
    }

    // A press Qt cancels (something took the touch) is a slide's like: once
    // the answer is drawn it leaves no tap behind, so a quick tap after it
    // is a choice; but a cancelled press the guard swallowed leaves the
    // first tap standing, and a quick re-tap is still its.
    function test_aCancelledPressOnceTheAnswerIsDrawn_data() {
        return [{tag: "a press that counted", swallowedFirst: false, swallowed: false},
                {tag: "a press swallowed", swallowedFirst: true, swallowed: true}]
    }

    function test_aCancelledPressOnceTheAnswerIsDrawn(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var bar = findChild(app, "connectivityBar")
        var title = bar.mapToItem(app, bar.width / 2, bar.height / 2)
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        app.navigateTo("SettingsScreen.qml")
        window.afterAnimating()
        window.afterSynchronizing()
        window.afterRendering()
        verify(guard.tapShownAt > 0)
        verify(within(guard.control(p.x + 20, p.y).item, screen.item), "Settings takes the press")
        if (data.swallowedFirst) guard.press(p.x + 20, p.y, 1040, true)
        else guard.press(title.x, title.y, 1040, true)
        compare(guard.swallowing, data.swallowedFirst)
        guard.cancel()
        guard.press(p.x + 20, p.y, 1100, true)
        var swallowed = guard.swallowing
        guard.release(p.x + 20, p.y, 1101)
        compare(swallowed, data.swallowed)
    }

    // A control that shows its state as `checked` (a checkable button) has
    // changed once that flips, as a toggle now on: a quick re-tap on it is
    // swallowed then, and one on it unchanged counts.
    function test_aQuickReTapOnAControlNowCheckedIsSwallowed_data() {
        return [{tag: "now checked", flipped: true}, {tag: "unchanged", flipped: false}]
    }

    function test_aQuickReTapOnAControlNowCheckedIsSwallowed(data) {
        openHome()
        var option = Qt.createQmlObject('import QtQuick 2.5; import QtQuick.Templates 2.5 as T; ' +
            'T.Button { z: 1000; x: 100; y: 900; width: 300; height: 150; checkable: true; text: "Option" }', app)
        var p = centre(option)
        wait(guard.wallLimit + 100)
        guard.press(p.x, p.y, 1000, true)
        guard.release(p.x, p.y, 1001)
        if (data.flipped) option.checked = true
        guard.press(p.x + 20, p.y, 1021, true)
        var swallowed = guard.swallowing
        guard.release(p.x + 20, p.y, 1022)
        option.destroy()
        compare(swallowed, data.flipped)
    }

    // Should a platform leave its event times standing still, every later
    // press would look quick: past wallLimit of wall time a press is never
    // a double tap's second, and once the answer is drawn a far tap is
    // dated by when it came, so it counts.
    function test_eventTimesStandingStill_data() {
        var limit = Math.max(1500, 3 * Qt.styleHints.mouseDoubleClickInterval)
        return [{tag: "a re-tap just inside the wall limit", after: limit - 50, far: false, swallowed: true},
                {tag: "a re-tap just past it", after: limit + 50, far: false, swallowed: false},
                {tag: "a far tap after the answer's frame", after: 300, far: true, swallowed: false}]
    }

    function test_eventTimesStandingStill(data) {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        var history = centre(findChild(app, "homeGameHistory"))
        wait(guard.wallLimit + 100)
        var window = app.Window.window
        var wall = Date.now()
        SteadyClock.reset(function() { return wall })
        // A finger's times date a far tap; the re-taps keep the plain rule.
        guard.press(p.x, p.y, 1000, data.far)
        guard.release(p.x, p.y, 1000)
        app.navigateTo("SettingsScreen.qml")
        if (data.far) {
            wall += 50
            window.afterAnimating()
            window.afterSynchronizing()
            window.afterRendering()
            verify(guard.tapShownAt > 0)
            wall += data.after - 50
        } else {
            wall += data.after
        }
        var q = data.far ? history : Qt.point(p.x + 20, p.y)
        verify(within(guard.control(q.x, q.y).item, screen.item), "Settings takes the press")
        guard.press(q.x, q.y, 1000, data.far)
        var swallowed = guard.swallowing
        guard.release(q.x, q.y, 1000)
        SteadyClock.reset()
        compare(swallowed, data.swallowed)
    }

    // A mouse's event times are not the wall clock's (QtTest's clicks come
    // 501 ms apart whatever the clock says), so the guard tells a mouse from
    // a finger by its device and keeps the plain double-tap time for it,
    // however slow the answer.
    function test_aMouseKeepsThePlainDoubleTapTime() {
        openHome()
        var p = centre(findChild(app, "homeSettings"))
        wait(guard.wallLimit + 100)
        var wall = Date.now()
        SteadyClock.reset(function() { return wall })
        mouseClick(app, p.x, p.y)
        compare(screenName(), "SettingsScreen.qml")
        // The answer takes a second to be drawn.
        wall += 1000
        tryVerify(function() { return guard.tapShownAt > 0 }, 3000)
        verify(within(guard.control(p.x, p.y).item, screen.item), "Settings takes the press")
        mouseClick(app, p.x, p.y)
        SteadyClock.reset()
        compare(guard.swallowedCount, 0)
    }
}

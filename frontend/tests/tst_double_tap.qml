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
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// A board Lichess opens, not the reader, takes no finger's tap for a
// moment (round 321). A game's start can open one over whatever the
// reader was reaching for: the next arena pairing over the finished
// game's result card, a seek paired over New game's Cancel, a closed
// seek's late match over Home. Taps here are touch taps, as a finger's
// on the tablet are; a mouse's are not held back (the tablet has none).
TestCase {
    id: testCase
    name: "UnaskedBoard"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    Theme { id: theme }

    function init() {
        testCase.width = 954
        testCase.height = 1696
        SeekMemory.reset()
        SteadyClock.reset()
    }

    function openApp() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(onScreen("HomeScreen.qml"))
    }

    function onScreen(name) { return String(screen.source).endsWith(name) }
    function centre(item) { return item.mapToItem(app, item.width / 2, item.height / 2) }
    function fingerTap(at) {
        var touch = touchEvent(app)
        touch.press(0, app, at.x, at.y).commit()
        touch.release(0, app, at.x, at.y).commit()
        wait(20)
    }
    function guardRunning() {
        var timer = findChild(app, "unaskedBoardTimer")
        return !!timer && timer.running
    }
    function guardEnds() {
        tryVerify(function() { return !guardRunning() }, 3000, "the guard ends")
    }
    function sentSince(count) {
        return endpoint.sentMessages.slice(count).map(function(message) { return message.type })
    }
    function latestHomeRequest() {
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i)
            if (endpoint.sentMessages[i].type === "RequestHome") return endpoint.sentMessages[i].request_id
        return -1
    }

    // White to move from the start, with every first move a pawn or knight
    // has.
    function boardState(gameId, event) {
        var moves = []
        var files = "abcdefgh"
        for (var f = 0; f < 8; ++f)
            moves.push({from: files[f] + "2", to: files[f] + "3"}, {from: files[f] + "2", to: files[f] + "4"})
        moves.push({from: "b1", to: "a3"}, {from: "b1", to: "c3"}, {from: "g1", to: "f3"}, {from: "g1", to: "h3"})
        var state = {type: "BoardState", game_id: gameId, fen: startFen, turn: "white", your_color: "white",
                     white_time_ms: 180000, black_time_ms: 180000, legal_moves: moves,
                     position_history: [startFen], move_history: [],
                     opponent_player: {id: "rival", name: "Rival"}, can_abort: true}
        if (event) {
            state.paired_event = event
            state.can_berserk = true
        }
        return state
    }
    function drawnBoard(gameId, event) {
        verify(onScreen("BoardScreen.qml"))
        endpoint.reply(boardState(gameId, event))
        verify(waitForRendering(screen.item))
        return screen.item
    }
    function square(name) { return findChild(screen.item, "boardSquare-" + name) }

    // A finished arena game, its result card up and armed.
    function finishedArenaBoard() {
        app.openGame("event1")
        var board = drawnBoard("event1", "arena")
        endpoint.finishGame("event1", "black", "Checkmate")
        verify(board.showGameOverDialog)
        verify(waitForRendering(board))
        var card = findChild(board, "resultTapGuard")
        tryVerify(function() { return card.armed }, 3000, "the result card takes taps")
        return board
    }

    // On this canvas the result card's View final board stands over the
    // next game's Game actions button.
    function test_aTapMeantForTheResultCardOpensNothingOnTheNextArenaGame() {
        testCase.width = 1404
        testCase.height = 1872
        openApp()
        var finished = finishedArenaBoard()
        var view = findChild(finished, "viewFinalBoardButton")
        verify(view.visible)
        var at = centre(view)

        endpoint.reply({type: "GameStarted", game_id: "event2", speed: "blitz", board_supported: true,
                        paired_event: "arena"})
        verify(screen.item !== finished)
        compare(app.selectedGameId, "event2")
        var board = drawnBoard("event2", "arena")
        var sent = endpoint.sentMessages.length
        fingerTap(at)
        verify(!board.showGameActions, "the new game's Game actions stay shut")
        compare(sentSince(sent), [])
        verify(guardRunning())
        compare(findChild(app, "unaskedBoardTimer").interval, theme.liveDecisionArmDelay)

        guardEnds()
        fingerTap(at)
        verify(board.showGameActions, "the same tap a moment later opens Game actions")
    }

    // Paired before the finish showed: the pairing waits for it, then
    // opens as the finish is drawn.
    function test_aPairingHeldForTheFinishHoldsTheTapToo() {
        openApp()
        app.openGame("event1")
        var finished = drawnBoard("event1", "arena")
        endpoint.reply({type: "GameStarted", game_id: "event2", speed: "blitz", board_supported: true,
                        paired_event: "arena"})
        verify(screen.item === finished)
        verify(!guardRunning())
        endpoint.finishGame("event1", "black", "Checkmate")
        verify(screen.item !== finished)
        verify(guardRunning())
        drawnBoard("event2", "arena")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "")
        guardEnds()
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "e2")
    }

    function test_aClosedSeeksLateMatchOverHomeHoldsTheTap() {
        openApp()
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true, ongoing_games: []})
        SeekMemory.rememberClosedSeek({rated: true, color: "random", speed: "blitz"})
        endpoint.reply({type: "GameStarted", game_id: "lobby1", speed: "blitz", rated: true,
                        from_realtime_lobby: true, board_supported: true})
        verify(onScreen("BoardScreen.qml"))
        verify(guardRunning())
        drawnBoard("lobby1")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "", "a piece is not picked up")
        guardEnds()
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "e2")
    }

    function test_aSeekPairedWhileNewGameWaitsHoldsTheTap() {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        verify(seek.waiting)
        var cancel = findChild(seek, "cancelMatchButton")
        verify(cancel.visible)
        endpoint.reply({type: "GameStarted", game_id: "paired", from_realtime_lobby: true, board_supported: true})
        verify(onScreen("BoardScreen.qml"))
        verify(guardRunning())
        drawnBoard("paired")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "")
    }

    // Lichess can pair the seek before it acknowledges it: the board then
    // opens on the acknowledgement, as Posting seek… shows (round 322).
    function test_aPairingBeforeTheSeeksAcknowledgementHoldsTheTap() {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.submitSeek()
        endpoint.reply({type: "GameStarted", game_id: "early01", from_realtime_lobby: true, board_supported: true})
        verify(onScreen("SeekScreen.qml"))
        compare(seek.seekMatchBeforeAckId, "early01")
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        verify(onScreen("BoardScreen.qml"))
        drawnBoard("early01")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "")
        verify(guardRunning())
    }

    function test_aLostChallengesAcceptHoldsTheTap_data() {
        return [{tag: "accepted after the failure", before: false}, {tag: "accepted before it", before: true}]
    }

    // A challenge whose answer was lost: the friend's accept opens its board
    // on the failure, or on the game's start soon after (round 328).
    function test_aLostChallengesAcceptHoldsTheTap(data) {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        seek.submitChallenge()
        var start = {type: "GameStarted", game_id: "lost01", from_realtime_lobby: false, board_supported: true,
                     speed: seek.speedKey(seek.clockMinutes, seek.clockIncrement), rated: false,
                     home_game: {game_id: "lost01", opponent_name: "Opponent", is_my_turn: true}}
        if (data.before) endpoint.reply(start)
        verify(onScreen("SeekScreen.qml"))
        endpoint.reply({type: "ChallengeCreateFailed", request_id: seek.matchRequestId,
                        message: "The connection to Lichess failed. Try again."})
        if (!data.before) {
            verify(onScreen("SeekScreen.qml"))
            endpoint.reply(start)
        }
        verify(onScreen("BoardScreen.qml"))
        verify(guardRunning())
        drawnBoard("lost01")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "", "a piece is not picked up")
        guardEnds()
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "e2")
    }

    function test_aFriendsAcceptWhileNewGameWaitsHoldsTheTap() {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        seek.submitChallenge()
        var request = seek.matchRequestId
        endpoint.reply({type: "ChallengeCreated", game_id: "friend01", request_id: request})
        verify(seek.waiting)
        endpoint.reply({type: "ChallengeResolved", game_id: "friend01", request_id: request, error: null})
        verify(onScreen("BoardScreen.qml"))
        drawnBoard("friend01")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "")
        verify(guardRunning())
    }

    // A friend who declines leaves New game where it was: nothing to hold.
    function test_aDeclinedChallengeHoldsNothing() {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        seek.submitChallenge()
        var request = seek.matchRequestId
        endpoint.reply({type: "ChallengeCreated", game_id: "friend02", request_id: request})
        endpoint.reply({type: "ChallengeResolved", game_id: "friend02", request_id: request,
                        error: "Challenge declined."})
        verify(onScreen("SeekScreen.qml"))
        verify(!guardRunning())
    }

    // A start that opens no board (a game begun on another device, here
    // listed on Home) holds nothing.
    function test_aStartThatOpensNoBoardHoldsNothing() {
        openApp()
        endpoint.reply({type: "GameStarted", game_id: "elsewhere", from_realtime_lobby: false, board_supported: true})
        verify(onScreen("HomeScreen.qml"))
        verify(!guardRunning())
    }

    // The reader's own tap opened these.
    function test_aBoardOpenedByTheReadersTapIsNotHeld() {
        openApp()
        app.openGame("resumed")
        verify(!guardRunning())
        drawnBoard("resumed")
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "e2")

        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.submitComputerGame()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "ComputerGameCreated", game_id: "computer", request_id: request})
        verify(onScreen("BoardScreen.qml"))
        verify(!guardRunning(), "playing the computer was the reader's tap")
    }

    function test_aMouseClickIsNotHeldBack() {
        openApp()
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true, ongoing_games: []})
        SeekMemory.rememberClosedSeek({rated: true, color: "random", speed: "blitz"})
        endpoint.reply({type: "GameStarted", game_id: "lobby2", speed: "blitz", rated: true,
                        from_realtime_lobby: true, board_supported: true})
        drawnBoard("lobby2")
        verify(guardRunning())
        var e2 = square("e2")
        mouseClick(e2, e2.width / 2, e2.height / 2)
        compare(screen.item.selectedSquare, "e2")
    }

    // New game waiting, Cancel's seek posted and acknowledged.
    function waitingSeek() {
        openApp()
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        verify(seek.waiting)
        var cancel = findChild(seek, "cancelMatchButton")
        verify(waitForRendering(cancel))
        return cancel
    }

    // A finger already down on Cancel as Lichess pairs lifts on the board
    // (round 324).
    function test_aFingerDownOnCancelAsTheSeekPairsLiftsOnNothing() {
        var at = centre(waitingSeek())
        var touch = touchEvent(app)
        touch.press(0, app, at.x, at.y).commit()
        endpoint.reply({type: "GameStarted", game_id: "paired", from_realtime_lobby: true, board_supported: true})
        drawnBoard("paired")
        var sent = endpoint.sentMessages.length
        touch.release(0, app, at.x, at.y).commit()
        wait(50)
        compare(sentSince(sent), [], "the lift sends nothing")
        compare(screen.item.selectedSquare, "")
        verify(onScreen("BoardScreen.qml"))
        guardEnds()
        fingerTap(centre(square("e2")))
        compare(screen.item.selectedSquare, "e2")
    }

    // Pressed in the moment, lifted after it: still nothing.
    function test_aPressHeldPastTheMomentStillDoesNothing() {
        waitingSeek()
        endpoint.reply({type: "GameStarted", game_id: "paired", from_realtime_lobby: true, board_supported: true})
        drawnBoard("paired")
        var at = centre(square("e2"))
        var touch = touchEvent(app)
        touch.press(0, app, at.x, at.y).commit()
        guardEnds()
        touch.release(0, app, at.x, at.y).commit()
        wait(20)
        compare(screen.item.selectedSquare, "")
        fingerTap(at)
        compare(screen.item.selectedSquare, "e2")
    }

    // The tap held back pressed nothing, so the double-tap guard lets the
    // same square take the next tap however soon it comes: here, as soon as
    // the moment is over.
    function test_aHeldTapLeavesTheNextQuickTapItsOwn() {
        waitingSeek()
        endpoint.reply({type: "GameStarted", game_id: "paired", from_realtime_lobby: true, board_supported: true})
        drawnBoard("paired")
        var guard = findChild(app, "doubleTapGuard")
        var swallowed = guard.swallowedCount
        var at = centre(square("e2"))
        fingerTap(at)
        compare(screen.item.selectedSquare, "")
        findChild(app, "unaskedBoardTimer").stop()
        fingerTap(at)
        compare(guard.swallowedCount, swallowed, "the double-tap guard lets the quick tap through")
        // Qt 6.4 loses a second finger tap inside its double-click time
        // (round 144); later Qt, the tablet's, delivers it.
        if (screen.item.selectedSquare === "") {
            wait(guard.interval + 100)
            fingerTap(at)
        }
        compare(screen.item.selectedSquare, "e2", "the pawn is picked up")
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// An arena or Swiss pairs a Board API player's next game wherever the app
// is (round 341): Review of the game just over, History, Settings or New
// game have no board to follow it, and an arena game whose first move is
// not made in time is lost. The top bar offers the game there until a
// board opens it, it finishes, a games read made since leaves it out or
// the account goes.
TestCase {
    id: testCase
    name: "EventPairingShortcut"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen

    function init() {
        SeekMemory.reset()
        SteadyClock.reset()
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
    function shortcut() { return findChild(app, "eventPairingShortcut") }
    // A finger taps what is drawn: the bar lays its actions row out at the
    // next frame, and until then Qt 6.11+ drops a press outside the row.
    function tapShortcut() {
        verify(waitForRendering(app))
        mouseClick(shortcut())
    }
    function latestHomeRequest() {
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i)
            if (endpoint.sentMessages[i].type === "RequestHome") return endpoint.sentMessages[i].request_id
        return -1
    }
    function resumed(gameId) {
        return endpoint.sentMessages.filter(function(message) {
            return message.type === "ResumeGame" && message.game_id === gameId
        }).length
    }
    function pair(gameId, event, extra) {
        var start = {type: "GameStarted", game_id: gameId, speed: "rapid", board_supported: true,
                     paired_event: event}
        for (var key in extra || {}) start[key] = extra[key]
        endpoint.reply(start)
    }
    function openScreen(name) {
        if (name === "GameReviewScreen.qml") {
            app.openGameReview("event1", {game_id: "event1"})
            var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
            endpoint.reply({type: "GameMoves", request_id: endpoint.sentMessages.slice(-1)[0].request_id,
                            moves: ["e4"], fens: [start, start]})
        } else {
            app.navigateTo(name)
        }
        verify(onScreen(name))
    }

    function test_aPairingWhereNoBoardFollowsIsOffered_data() {
        return [
            {tag: "Review, arena", screen: "GameReviewScreen.qml", event: "arena", label: "Arena game started · Play"},
            {tag: "Review, Swiss", screen: "GameReviewScreen.qml", event: "swiss", label: "Swiss game started · Play"},
            {tag: "History", screen: "GameHistoryScreen.qml", event: "arena", label: "Arena game started · Play"},
            {tag: "Settings", screen: "SettingsScreen.qml", event: "swiss", label: "Swiss game started · Play"},
            {tag: "New game", screen: "SeekScreen.qml", event: "arena", label: "Arena game started · Play"}
        ]
    }

    function test_aPairingWhereNoBoardFollowsIsOffered(data) {
        openScreen(data.screen)
        verify(!shortcut().visible)
        pair("event2", data.event)
        verify(onScreen(data.screen), "the screen the reader chose stays")
        verify(shortcut().visible)
        compare(shortcut().text, data.label)
        compare(resumed("event2"), 0)
        tapShortcut()
        verify(onScreen("BoardScreen.qml"))
        compare(app.selectedGameId, "event2")
        compare(resumed("event2"), 1)
        compare(app.awayEventPairing, null)
        verify(!shortcut().visible)
        app.navigateTo("GameHistoryScreen.qml")
        verify(!shortcut().visible, "a game opened is no longer offered")
    }

    // Only an arena's or Swiss's pairing, of a game the tablet can play.
    function test_otherStartsAreNotOffered_data() {
        return [
            {tag: "a seek's game", extra: {paired_event: undefined, from_lobby: true}},
            {tag: "a simul's", extra: {paired_event: "simul"}},
            {tag: "a game the tablet cannot play", extra: {board_supported: false}}
        ]
    }

    function test_otherStartsAreNotOffered(data) {
        openScreen("GameHistoryScreen.qml")
        pair("game2", "arena", data.extra)
        verify(!shortcut().visible)
        compare(app.awayEventPairing, null)
    }

    function boardState(gameId, extra) {
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        var state = {type: "BoardState", game_id: gameId, fen: start, turn: "white", your_color: "white",
                     white_time_ms: 600000, black_time_ms: 600000, initial_clock_ms: 600000,
                     legal_moves: [], position_history: [start], move_history: [],
                     opponent_player: {id: "rival", name: "Rival"}}
        for (var key in extra || {}) state[key] = extra[key]
        return state
    }

    // Home lists the game itself, and a real-time board still in play
    // keeps the player (as it does for a draft); the offer waits for
    // another screen.
    function test_HomeAndALiveBoardLeaveItAlone() {
        pair("event2", "arena")
        verify(onScreen("HomeScreen.qml"))
        verify(!shortcut().visible)
        app.openGame("live1")
        endpoint.reply(boardState("live1"))
        verify(onScreen("BoardScreen.qml"))
        verify(app.screenKeepsPlayer)
        verify(!shortcut().visible)
        app.navigateTo("SettingsScreen.qml")
        verify(shortcut().visible)
    }

    // A board that won't follow the pairing offers it: a correspondence
    // game looked at between an arena's games (lila pairs the player all
    // the same), or another game's finished board. The tap opens a fresh
    // board, as Next game does.
    function test_aBoardOfAnotherGameOffersIt_data() {
        return [
            {tag: "correspondence", extra: {initial_clock_ms: null, correspondence_time_ms: 172800000,
                                            white_time_ms: 259200000, black_time_ms: 259200000}},
            {tag: "finished casual game", extra: {}, finish: true},
            {tag: "finished simul game", extra: {paired_event: "simul"}, finish: true}
        ]
    }

    function test_aBoardOfAnotherGameOffersIt(data) {
        app.openGame("other1")
        endpoint.reply(boardState("other1", data.extra))
        if (data.finish) endpoint.finishGame("other1", "white", "Checkmate")
        verify(!app.screenKeepsPlayer)
        var before = screen.item
        pair("event2", "swiss")
        compare(app.selectedGameId, "other1")
        verify(shortcut().visible)
        compare(shortcut().text, "Swiss game started · Play")
        tapShortcut()
        verify(onScreen("BoardScreen.qml"))
        compare(app.selectedGameId, "event2")
        verify(screen.item !== before)
        compare(resumed("event2"), 1)
        verify(!shortcut().visible)
    }

    // The event's last board follows a pairing once its finish shows, so it
    // is not offered meanwhile, even where that board lets the player go
    // (its stream failed before the finish came).
    function test_aPairingTheBoardHoldsIsNotOffered() {
        app.openGame("event1")
        endpoint.reply(boardState("event1", {paired_event: "arena"}))
        endpoint.reply({type: "GameStreamFailed", game_id: "event1", message: "Lichess closed the game stream."})
        verify(!app.screenKeepsPlayer)
        verify(!screen.item.finishedGameSelected)
        pair("event2", "arena")
        verify(app.heldEventPairing !== null)
        compare(app.awayEventPairing.gameId, "event2")
        verify(!shortcut().visible)
        // Another event's game meanwhile is not the board's to follow.
        pair("event3", "swiss")
        compare(app.heldEventPairing.msg.game_id, "event2")
        verify(shortcut().visible)
        compare(shortcut().text, "Swiss game started · Play")
    }

    // A board's own game announced after it opened is no other game.
    function test_aBoardsOwnStartIsNotOffered() {
        app.openGame("event1")
        pair("event1", "arena")
        compare(app.awayEventPairing, null)
        app.navigateTo("GameHistoryScreen.qml")
        verify(!shortcut().visible)
    }

    function test_theOfferEndsWithTheGame_data() {
        return [
            {tag: "the paired game finishes", finished: "event2", kept: false},
            {tag: "another game finishes", finished: "other9", kept: true}
        ]
    }

    function test_theOfferEndsWithTheGame(data) {
        openScreen("GameHistoryScreen.qml")
        pair("event2", "arena")
        endpoint.reply({type: "GameFinished", game_id: data.finished})
        compare(shortcut().visible, data.kept)
    }

    // A read requested before the pairing may not list it yet; one made
    // since that leaves it out means it ended while the stream was down.
    function test_aGamesReadMadeSinceThePairingDropsAGoneGame() {
        var before = latestHomeRequest()
        verify(before > 0)
        pair("event2", "arena")
        endpoint.reply({type: "HomeState", request_id: before, wifi_connected: true, ongoing_games: []})
        app.navigateTo("GameHistoryScreen.qml")
        verify(shortcut().visible, "the read in flight before the pairing could not list it")
        app.navigateTo("HomeScreen.qml")
        var since = latestHomeRequest()
        verify(since > before)
        endpoint.reply({type: "HomeState", request_id: since, wifi_connected: true,
                        ongoing_games: [{game_id: "event2", is_my_turn: true, speed: "rapid"}]})
        app.navigateTo("GameHistoryScreen.qml")
        verify(shortcut().visible, "still listed")
        app.navigateTo("HomeScreen.qml")
        var later = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: later, wifi_connected: true, ongoing_games: []})
        app.navigateTo("GameHistoryScreen.qml")
        verify(!shortcut().visible)
        compare(app.awayEventPairing, null)
    }

    function test_theOfferGoesWithTheAccount() {
        openScreen("GameHistoryScreen.qml")
        pair("event2", "swiss")
        verify(shortcut().visible)
        app.requireAuthentication()
        compare(app.awayEventPairing, null)
        verify(!shortcut().visible)
    }

    // The finished event game's board follows the pairing itself (the
    // round's redirect), so nothing is left to offer.
    function test_aFollowedPairingIsNotOfferedAfterwards() {
        app.openGame("event1")
        endpoint.reply({type: "BoardState", game_id: "event1",
                        fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                        turn: "white", your_color: "white", white_time_ms: 180000, black_time_ms: 180000,
                        legal_moves: [], position_history: ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"],
                        move_history: [], paired_event: "arena",
                        opponent_player: {id: "rival", name: "Rival"}})
        endpoint.finishGame("event1", "white", "Checkmate")
        pair("event2", "arena")
        compare(app.selectedGameId, "event2")
        compare(app.awayEventPairing, null)
        app.navigateTo("GameHistoryScreen.qml")
        verify(!shortcut().visible)
    }

    // Beside a standing draft's chip the button left the 954 px bar no
    // room: the chip began left of the screen over Back and "History" had
    // no width, and on 1404 px "Settings" was cut short. The event's game
    // waits for no one, so the chip steps aside until the offer ends.
    function standingDraft() {
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        app.reviewVariationDrafts = {"a:1": {gameId: "a", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: start, nodes: []}]}, game: null}}
    }

    function test_aDraftsChipStepsAsideForTheOffer() {
        openScreen("GameHistoryScreen.qml")
        standingDraft()
        var chip = findChild(app, "variationRecoveryButton")
        verify(chip.visible)
        pair("event2", "arena")
        verify(shortcut().visible)
        verify(!chip.visible)
        endpoint.reply({type: "GameFinished", game_id: "event2"})
        verify(!shortcut().visible)
        verify(chip.visible)
    }

    function test_theBarKeepsTheTitleWholeBesideTheOffer_data() {
        return [{tag: "954", width: 954, height: 1696}, {tag: "1404", width: 1404, height: 1872},
                {tag: "1620", width: 1620, height: 2160}, {tag: "1696", width: 1696, height: 954},
                {tag: "1872", width: 1872, height: 1404}, {tag: "2160", width: 2160, height: 1620}]
    }

    function test_theBarKeepsTheTitleWholeBesideTheOffer(data) {
        testCase.width = data.width
        testCase.height = data.height
        app.width = data.width
        app.height = data.height
        // A correspondence board's title is the game's description. On the
        // 954 px bar the longest are cut on one line beside the offer, as
        // beside a draft's chip (tst_top_bar checks only two-line titles
        // there); every other canvas shows them whole.
        var screens = ["GameHistoryScreen.qml", "SettingsScreen.qml", "SeekScreen.qml",
                       "Casual Correspondence • From Position • 14 days/move",
                       "Rated Correspondence • King of the Hill • 14 days/move"]
        for (var i = 0; i < screens.length; ++i) {
            if (screens[i].indexOf(".qml") > 0) {
                openScreen(screens[i])
            } else {
                app.openGame("corr" + i)
                endpoint.reply(boardState("corr" + i, {initial_clock_ms: null, correspondence_time_ms: 1209600000,
                                                       white_time_ms: 1209600000, black_time_ms: 1209600000,
                                                       game_description: screens[i]}))
                verify(!app.screenKeepsPlayer)
            }
            standingDraft()
            pair("event" + (i + 2), "swiss")
            verify(waitForRendering(app))
            var title = findChild(app, "topBarTitle")
            var back = findChild(app, "topBarBackButton")
            var where = screens[i] + " on " + data.width
            verify(shortcut().visible, where)
            if (data.width !== 954 || screens[i].indexOf(".qml") > 0)
                verify(!title.truncated, where + ": " + title.text + " is cut short in " + title.width + " px")
            verify(title.visible && title.width > 0, where + ": no room for the title")
            var titleAt = title.mapToItem(app, 0, 0)
            var backAt = back.mapToItem(app, 0, 0)
            var offerAt = shortcut().mapToItem(app, 0, 0)
            verify(backAt.x >= 0 && titleAt.x >= backAt.x + back.width, where + ": the title starts under Back")
            verify(offerAt.x >= titleAt.x + title.width, where + ": the offer starts under the title")
            verify(offerAt.x + shortcut().width <= app.width, where + ": the offer runs past the bar")
            app.awayEventPairing = null
            app.reviewVariationDrafts = {}
        }
        testCase.width = 954
        testCase.height = 1696
    }
}

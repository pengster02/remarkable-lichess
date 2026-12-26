import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// An invitation that comes while Review, History, Settings, New game or a
// board the player may leave shows (round 343): Lichess shows a challenge
// on every page, and a friend's challenge waits only while its sender does.
// Home lists invitations first, so the top bar offers the ones Home has not
// shown since they came, and a tap opens Home.
TestCase {
    id: testCase
    name: "AwayChallengeShortcut"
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
    function shortcut() { return findChild(app, "awayChallengeShortcut") }
    // A finger taps what is drawn: the bar lays its actions row out at the
    // next frame, and until then Qt 6.11+ drops a press outside the row.
    function tapShortcut() {
        verify(waitForRendering(app))
        mouseClick(shortcut())
    }
    function challenge(id, extra) {
        var invitation = {id: id, challenger: "Friend" + id, time_control: "clock", limit_seconds: 300,
                          increment_seconds: 0, your_color: "white", rated: false, board_supported: true}
        for (var key in extra || {}) invitation[key] = extra[key]
        return invitation
    }
    function list(challenges, cached) {
        var message = {type: "PendingChallenges", challenges: challenges}
        if (cached) message.cached = true
        endpoint.reply(message)
    }
    function openScreen(name) {
        if (name === "GameReviewScreen.qml") {
            app.openGameReview("done1", {game_id: "done1"})
            var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
            endpoint.reply({type: "GameMoves", request_id: endpoint.sentMessages.slice(-1)[0].request_id,
                            moves: ["e4"], fens: [start, start]})
        } else {
            app.navigateTo(name)
        }
        verify(onScreen(name))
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

    function test_anInvitationThatCameAwayIsOffered_data() {
        return [
            {tag: "Review", screen: "GameReviewScreen.qml"},
            {tag: "History", screen: "GameHistoryScreen.qml"},
            {tag: "Settings", screen: "SettingsScreen.qml"},
            {tag: "New game", screen: "SeekScreen.qml"}
        ]
    }

    function test_anInvitationThatCameAwayIsOffered(data) {
        openScreen(data.screen)
        verify(!shortcut().visible)
        list([challenge("c1")])
        verify(onScreen(data.screen), "the screen the reader chose stays")
        verify(shortcut().visible)
        compare(shortcut().text, "New challenge · View")
        tapShortcut()
        verify(onScreen("HomeScreen.qml"))
        verify(!shortcut().visible)
        compare(app.awayChallengeIds.length, 0)
        app.navigateTo("GameHistoryScreen.qml")
        verify(!shortcut().visible, "an invitation Home showed is no longer offered")
    }

    // The friend waits for an answer, even to a game the tablet cannot play
    // (Home offers Decline for it).
    function test_anInvitationTheBoardCannotPlayIsOfferedToo() {
        openScreen("SettingsScreen.qml")
        list([challenge("c1", {board_supported: false, variant: "crazyhouse"})])
        verify(shortcut().visible)
    }

    function test_severalAreCountedAndAnswersDropThem() {
        openScreen("GameHistoryScreen.qml")
        list([challenge("c1"), challenge("c2")])
        compare(shortcut().text, "2 new challenges · View")
        // One withdrawn by its sender, or declined on Lichess.
        list([challenge("c2")], true)
        compare(shortcut().text, "New challenge · View")
        list([])
        verify(!shortcut().visible)
    }

    // Home showed the list: a list repeated or read again adds nothing, and
    // only an invitation new since is offered.
    function test_onlyWhatHomeHasNotShownIsOffered() {
        list([challenge("c1")])
        verify(onScreen("HomeScreen.qml"))
        verify(!shortcut().visible)
        openScreen("SettingsScreen.qml")
        verify(!shortcut().visible)
        list([challenge("c1")], true)
        list([challenge("c1")])
        verify(!shortcut().visible)
        list([challenge("c1"), challenge("c2")])
        verify(shortcut().visible)
        compare(shortcut().text, "New challenge · View")
        compare(app.awayChallengeIds, ["c2"])
    }

    // A list that comes while Home shows settles what Home has shown: an
    // invitation offered elsewhere is not offered again once Home listed it.
    function test_aListOnHomeSettlesTheOffer() {
        openScreen("SettingsScreen.qml")
        list([challenge("c1")])
        verify(shortcut().visible)
        app.navigateTo("HomeScreen.qml")
        list([challenge("c1"), challenge("c2")])
        app.navigateTo("SettingsScreen.qml")
        verify(!shortcut().visible)
    }

    // A real-time board still in play keeps the player, as for drafts; once
    // its game is over the invitations that came meanwhile are offered.
    function test_aLiveBoardKeepsThePlayerUntilItsGameEnds() {
        app.openGame("live1")
        endpoint.reply(boardState("live1"))
        verify(app.screenKeepsPlayer)
        list([challenge("c1")])
        verify(!shortcut().visible)
        endpoint.finishGame("live1", "white", "Checkmate")
        verify(!app.screenKeepsPlayer)
        verify(shortcut().visible)
        tapShortcut()
        verify(onScreen("HomeScreen.qml"))
    }

    function test_aCorrespondenceBoardOffersIt() {
        app.openGame("corr1")
        endpoint.reply(boardState("corr1", {initial_clock_ms: null, correspondence_time_ms: 172800000,
                                            white_time_ms: 259200000, black_time_ms: 259200000}))
        verify(!app.screenKeepsPlayer)
        list([challenge("c1")])
        verify(shortcut().visible)
        tapShortcut()
        verify(onScreen("HomeScreen.qml"))
    }

    // The board shows its own game's rematch offer; another game's is an
    // invitation like any other.
    function test_aBoardsOwnRematchOfferIsNotOffered() {
        app.openGame("game1")
        endpoint.reply(boardState("game1"))
        endpoint.finishGame("game1", "white", "Checkmate")
        verify(!app.screenKeepsPlayer)
        list([challenge("r1", {rematch_of: "game1"})])
        verify(!shortcut().visible)
        list([challenge("r1", {rematch_of: "game1"}), challenge("r2", {rematch_of: "game0"})])
        verify(shortcut().visible)
        compare(app.awayChallengeIds, ["r2"])
    }

    // The finished board of game1 showing the opponent's rematch offer r1.
    function boardWithRematchOffer() {
        app.openGame("game1")
        endpoint.reply(boardState("game1"))
        endpoint.finishGame("game1", "white", "Checkmate")
        list([challenge("r1", {rematch_of: "game1"})])
        verify(!shortcut().visible)
    }
    function answer(action, id) {
        verify(app.respondToChallenge(action, id))
        return endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
    }

    // Once its board is left for another screen, the rematch offer it showed
    // is offered like any invitation Home has not shown: Lichess keeps it
    // open on every page, and its sender waits (round 346).
    function test_aRematchOfferIsOfferedOnceItsBoardIsLeft_data() {
        return [{tag: "Review", screen: "GameReviewScreen.qml"}, {tag: "New game", screen: "SeekScreen.qml"}]
    }

    function test_aRematchOfferIsOfferedOnceItsBoardIsLeft(data) {
        boardWithRematchOffer()
        openScreen(data.screen)
        verify(shortcut().visible)
        compare(app.awayChallengeIds, ["r1"])
        tapShortcut()
        verify(onScreen("HomeScreen.qml"))
        verify(!shortcut().visible)
    }

    // A board that moves on to another game no longer shows game1's offer.
    function test_aRematchOfferIsOfferedOnceItsBoardShowsAnotherGame() {
        boardWithRematchOffer()
        app.openGame("corr2")
        endpoint.reply(boardState("corr2", {initial_clock_ms: null, correspondence_time_ms: 172800000,
                                            white_time_ms: 259200000, black_time_ms: 259200000}))
        verify(onScreen("BoardScreen.qml"))
        verify(shortcut().visible)
        compare(app.awayChallengeIds, ["r1"])
    }

    // A list replayed after one that left it out lists it again: it is
    // still one invitation.
    function test_aRematchOfferListedAgainIsOfferedOnce() {
        boardWithRematchOffer()
        list([])
        list([challenge("r1", {rematch_of: "game1"})], true)
        verify(!shortcut().visible)
        openScreen("GameReviewScreen.qml")
        compare(app.awayChallengeIds, ["r1"])
        compare(shortcut().text, "New challenge · View")
    }

    // Home listed it, its sender withdrew it, or it was answered on the
    // board, before or as the board was left: it is not offered.
    function test_aRematchOfferHomeShowedIsNotOfferedAgain() {
        boardWithRematchOffer()
        app.navigateTo("HomeScreen.qml")
        openScreen("GameHistoryScreen.qml")
        verify(!shortcut().visible)
        list([challenge("r1", {rematch_of: "game1"})])
        verify(!shortcut().visible)
    }

    function test_aRematchOfferHomeShowedBeforeItsBoardOpenedIsNotOffered() {
        list([challenge("r1", {rematch_of: "game1"})])
        verify(onScreen("HomeScreen.qml"))
        app.openGame("game1")
        endpoint.reply(boardState("game1"))
        endpoint.finishGame("game1", "white", "Checkmate")
        openScreen("GameReviewScreen.qml")
        verify(!shortcut().visible)
    }

    function test_aWithdrawnRematchOfferIsNotOffered() {
        boardWithRematchOffer()
        list([])
        openScreen("GameReviewScreen.qml")
        verify(!shortcut().visible)
    }

    function test_aRematchOfferAnsweredOnItsBoardIsNotOffered_data() {
        return [{tag: "declined", action: "decline"}, {tag: "declining", action: "decline", late: true},
                {tag: "accepted", action: "accept"}]
    }

    function test_aRematchOfferAnsweredOnItsBoardIsNotOffered(data) {
        boardWithRematchOffer()
        var requestId = answer(data.action, "r1")
        var reply = data.action === "accept"
            ? {type: "ChallengeAccepted", game_id: "r1", request_id: requestId}
            : {type: "ChallengeDeclined", challenge_id: "r1", request_id: requestId}
        if (!data.late) endpoint.reply(reply)
        if (data.action === "accept") {
            verify(onScreen("BoardScreen.qml"))
            compare(app.selectedGameId, "r1")
            endpoint.reply(boardState("r1", {initial_clock_ms: null, correspondence_time_ms: 172800000,
                                             white_time_ms: 259200000, black_time_ms: 259200000}))
        } else {
            openScreen("GameReviewScreen.qml")
        }
        compare(app.awayChallengeIds, [])
        if (data.late) endpoint.reply(reply)
        list([challenge("r1", {rematch_of: "game1"})], true)
        compare(app.awayChallengeIds, [])
        verify(!shortcut().visible)
    }

    // An offer that came away and is shown by its board when that board
    // opens leaves the bar, and comes back to it once the board is left.
    function test_theBoardTakesItsOwnRematchOfferFromTheBar() {
        openScreen("GameHistoryScreen.qml")
        list([challenge("r1", {rematch_of: "game1"})])
        verify(shortcut().visible)
        app.openGame("game1")
        endpoint.reply(boardState("game1"))
        endpoint.finishGame("game1", "white", "Checkmate")
        compare(app.awayChallengeIds, [])
        verify(!shortcut().visible)
        openScreen("SeekScreen.qml")
        compare(app.awayChallengeIds, ["r1"])
        verify(shortcut().visible)
    }

    // Leaving New game while it waits would withdraw its own seek,
    // challenge or link.
    function test_NewGameWaitingKeepsIt_data() {
        return [{tag: "waiting", property: "waiting", value: true},
                {tag: "sending", property: "pendingAction", value: "seek"}]
    }

    function test_NewGameWaitingKeepsIt(data) {
        openScreen("SeekScreen.qml")
        screen.item[data.property] = data.value
        list([challenge("c1")])
        verify(app.newGameBusy)
        verify(!shortcut().visible)
        screen.item[data.property] = data.property === "waiting" ? false : ""
        verify(!app.newGameBusy)
        verify(shortcut().visible)
    }

    // An event's game has already started, its first move timed.
    function test_anEventsGameGoesFirst() {
        openScreen("GameHistoryScreen.qml")
        list([challenge("c1")])
        verify(shortcut().visible)
        endpoint.reply({type: "GameStarted", game_id: "event2", speed: "rapid", board_supported: true,
                        paired_event: "arena"})
        var event = findChild(app, "eventPairingShortcut")
        verify(event.visible)
        verify(!shortcut().visible)
        endpoint.reply({type: "GameFinished", game_id: "event2"})
        verify(!event.visible)
        verify(shortcut().visible)
    }

    function test_theOfferGoesWithTheAccount_data() {
        return [{tag: "sign-out"}, {tag: "another account", other: "other"}]
    }

    function test_theOfferGoesWithTheAccount(data) {
        openScreen("GameHistoryScreen.qml")
        list([challenge("c1")])
        verify(shortcut().visible)
        if (data.other) {
            endpoint.reply({type: "TokenVerified", username: data.other})
        } else {
            app.requireAuthentication()
        }
        compare(app.awayChallengeIds.length, 0)
        compare(app.knownChallengeIds.length, 0)
        verify(!shortcut().visible)
    }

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
        list([challenge("c1")])
        verify(shortcut().visible)
        verify(!chip.visible)
        list([])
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
        // As beside an event's offer (tst_event_pairing_shortcut): a
        // correspondence board's longest descriptions are cut on one line
        // on the 954 px bar and whole on every other canvas.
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
            list([challenge("a" + i), challenge("b" + i)])
            verify(waitForRendering(app))
            var title = findChild(app, "topBarTitle")
            var back = findChild(app, "topBarBackButton")
            var where = screens[i] + " on " + data.width
            verify(shortcut().visible, where)
            compare(shortcut().text, "2 new challenges · View")
            if (data.width !== 954 || screens[i].indexOf(".qml") > 0)
                verify(!title.truncated, where + ": " + title.text + " is cut short in " + title.width + " px")
            verify(title.visible && title.width > 0, where + ": no room for the title")
            var titleAt = title.mapToItem(app, 0, 0)
            var backAt = back.mapToItem(app, 0, 0)
            var offerAt = shortcut().mapToItem(app, 0, 0)
            verify(backAt.x >= 0 && titleAt.x >= backAt.x + back.width, where + ": the title starts under Back")
            verify(offerAt.x >= titleAt.x + title.width, where + ": the offer starts under the title")
            verify(offerAt.x + shortcut().width <= app.width, where + ": the offer runs past the bar")
            list([])
            app.reviewVariationDrafts = {}
        }
        testCase.width = 954
        testCase.height = 1696
    }
}

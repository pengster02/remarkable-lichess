import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory

// Rematch and New opponent on the result card. Personal tokens have no
// rematch offer, so each is an ordinary challenge or seek built from the
// finished game's terms (BoardState.rematch) and sent by New game's own flow.
TestCase {
    id: testCase
    name: "Rematch"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string odds: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBQR w KQkq - 0 1"
    readonly property var friendTerms: ({username: "Rival", minutes: 5, increment: 3, rated: true, color: "black"})

    property var sentMessages: []
    property int requestSequence: 0
    property var navigated: []
    property var app
    property var endpoint
    property var board

    Theme { id: theme }

    // The app's top bar takes the first 96 px; screens fill the rest.
    Item {
        id: screenArea
        width: 954
        height: 1600
    }

    Component {
        id: seekComponent
        SeekScreen {
            backendSender: function(message) { testCase.sentMessages.push(message) }
            nextRequestId: function() { return ++testCase.requestSequence }
            navigateTo: function(screen) { testCase.navigated.push(screen) }
        }
    }

    function init() {
        sentMessages = []
        navigated = []
        app = null
        endpoint = null
        board = null
        SeekMemory.reset()
    }

    function cleanup() {
        SeekMemory.reset()
    }

    // New game as a result card opens it: the request queued first, then
    // sent once the screen is connected, never while it is created.
    function openWith(request, properties) {
        if (request) SeekMemory.queueGame(request)
        var before = sentMessages.length
        var screen = createTemporaryObject(seekComponent, screenArea, properties || {})
        verify(screen)
        compare(sentMessages.length, before)
        tryVerify(function() { return screen.queuedGame === null })
        verify(waitForRendering(screen))
        return screen
    }

    // The message exactly as it leaves the screen, with the request ID it
    // was given.
    function compareSent(screen, expected) {
        compare(sentMessages.length, 1)
        var sent = sentMessages[0]
        verify(sent.request_id > 0)
        compare(sent.request_id, screen.matchRequestId)
        compare(JSON.stringify(sent), JSON.stringify(expected(sent.request_id)))
    }

    function test_rematchSendsTheFinishedGamesTerms_data() {
        return [
            {tag: "friend, real time",
             request: {kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true, color: "black"},
             mode: "challenge", summary: "Rival · 5+3 Blitz · Rated · Black",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 5, increment: 3,
                         rated: true, color: "black"}
             }},
            {tag: "friend, correspondence",
             request: {kind: "challenge", username: "Rival", days: 3, rated: false, color: "white"},
             mode: "challenge", summary: "Rival · 3 days per move · Casual · White",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", days: 3, rated: false,
                         color: "white"}
             }},
            {tag: "friend, from a position",
             request: {kind: "challenge", username: "Rival", minutes: 10, increment: 0, rated: false,
                       color: "black", fen: testCase.odds},
             mode: "challenge", summary: "Rival · 10+0 Rapid · Casual · Black · From position",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 10, increment: 0,
                         rated: false, color: "black", fen: testCase.odds}
             }},
            {tag: "computer",
             request: {kind: "computer", level: 3, minutes: 10, increment: 5, rated: false, color: "black"},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 3, minutes: 10, increment: 5, color: "black"}
             }},
            {tag: "computer, from a position by correspondence",
             request: {kind: "computer", level: 8, days: 14, color: "white", fen: testCase.odds},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 8, days: 14, color: "white", fen: testCase.odds}
             }},
            {tag: "new opponent, real time",
             request: {kind: "seek", minutes: 10, increment: 5, rated: true},
             mode: "seek", summary: "10+5 Rapid · Rated · Random color",
             expected: function(id) {
                 return {type: "CreateSeek", request_id: id, minutes: 10, increment: 5, rated: true, color: "random"}
             }}
        ]
    }

    function test_rematchSendsTheFinishedGamesTerms(data) {
        var screen = openWith(data.request)
        compareSent(screen, data.expected)
        compare(screen.mode, data.mode)
        if (data.summary) {
            verify(findChild(screen, "matchStatusPanel").visible)
            compare(findChild(screen, "matchSummary").text, data.summary)
        }
        screen.cancelWaiting()
    }

    // A correspondence seek is posted once and stays open on Lichess, so
    // New opponent goes Home with its notice, as New game's own seek does.
    function test_newCorrespondenceOpponentGoesHomeWithItsNotice() {
        var screen = openWith({kind: "seek", days: 3, rated: true, color: "black"})
        compareSent(screen, function(id) { return {type: "CreateSeek", request_id: id, days: 3, rated: true} })
        screen.handleMessage({type: "CorrespondenceSeekPosted", request_id: sentMessages[0].request_id,
                              seek_id: "seek0001", days: 3})
        compare(navigated, ["HomeScreen.qml"])
        compare(SeekMemory.postedSeeks(), [{id: "seek0001", days: 3}])
    }

    // A new pairing takes either side, as Lichess's pools do, whatever the
    // last setup chose.
    function test_newOpponentLeavesTheColorToLichess() {
        SeekMemory.remember({mode: "challenge", minutes: 3, increment: 2, rated: false, color: "white"})
        var screen = openWith({kind: "seek", minutes: 15, increment: 10, rated: false, color: "white"})
        compare(sentMessages[0].color, "random")
        compare(screen.selectedColor, "random")
        verify(findChild(screen, "timeControl_15+10").selected)
        screen.cancelWaiting()
    }

    // New opponent seeks with the remembered Opponents range, as Lichess
    // mobile re-seeks with the stored setup, and says so in the summary.
    function test_newOpponentKeepsTheRememberedRatingRange() {
        SeekMemory.remember({mode: "seek", minutes: 10, increment: 0, rated: true, ratingRangeDelta: 200})
        var screen = openWith({kind: "seek", minutes: 10, increment: 5, rated: true},
                              {speedRatings: [{speed: "rapid", rating: 1520}]})
        compareSent(screen, function(id) {
            return {type: "CreateSeek", request_id: id, minutes: 10, increment: 5, rated: true, color: "random",
                    rating_range: {min: 1320, max: 1720}}
        })
        compare(findChild(screen, "matchSummary").text,
                "10+5 Rapid · Rated · Random color · Opponents 1320–1720")
        screen.cancelWaiting()
    }

    // Values the form could not hold leave the setup as it was.
    function test_unusableTermsSendNothing_data() {
        return [
            {tag: "no opponent", request: {kind: "challenge", username: "", minutes: 5, increment: 3, color: "black"}},
            {tag: "no level", request: {kind: "computer", level: 9, minutes: 5, increment: 3, color: "black"}},
            {tag: "half minutes", request: {kind: "seek", minutes: 1.5, increment: 0, rated: false}},
            {tag: "no clock", request: {kind: "seek", rated: false}},
            {tag: "unknown kind", request: {kind: "tournament", minutes: 5, increment: 3}}
        ]
    }

    function test_unusableTermsSendNothing(data) {
        var screen = openWith(data.request)
        wait(50)
        compare(sentMessages, [])
        verify(screen.showingSetup)
        compare(screen.mode, "seek")
        compare(screen.startFen, "")
    }

    // The request is taken by the screen it opened; coming back to New
    // game later shows the setup instead of sending it again.
    function test_aQueuedGameIsSentOnce() {
        var first = openWith({kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true,
                              color: "black"})
        compare(sentMessages.length, 1)
        first.cancelWaiting()
        verify(!SeekMemory.hasQueuedGame())
        var again = openWith(null)
        wait(50)
        compare(sentMessages.filter(function(message) { return message.type === "CreateChallenge" }).length, 1)
        compare(again.mode, "challenge")
        compare(findChild(again, "usernameField").text, "Rival")
        // Signing out forgets a request that never reached New game.
        SeekMemory.queueGame({kind: "seek", minutes: 10, increment: 0, rated: false})
        SeekMemory.reset()
        verify(!SeekMemory.hasQueuedGame())
        compare(SeekMemory.takeQueuedGame(), null)
    }

    // A Rematch tapped while Lichess's game-creation cooldown runs used to be
    // taken from memory and dropped, leaving the last visit's setup to be
    // sent after the wait. The form now holds the rematch, and its docked
    // button sends it once the cooldown ends.
    function test_aRematchDuringTheCooldownWaitsInItsForm() {
        var screen = openWith({kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true,
                               color: "black"}, {matchCreationCoolingDown: true})
        compare(sentMessages.length, 0)
        verify(!SeekMemory.hasQueuedGame())
        compare(screen.mode, "challenge")
        compare(findChild(screen, "usernameField").text, "Rival")
        compare(screen.clockMinutes, 5)
        compare(screen.clockIncrement, 3)
        verify(screen.rated)
        compare(screen.selectedColor, "black")
        screen.matchCreationCoolingDown = false
        var send = findChild(screen, "challengePlayerButton")
        verify(send.visible && send.enabled)
        mouseClick(send, send.width / 2, send.height / 2)
        compareSent(screen, function(id) {
            return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 5, increment: 3,
                    rated: true, color: "black"}
        })
        screen.cancelWaiting()
    }

    // A declined rematch returns to its filled-in form. A position start
    // stays with it, said in a note, until another mode or Rated drops it.
    function test_aDeclinedRematchKeepsItsFormAndPosition() {
        var screen = openWith({kind: "challenge", username: "Rival", minutes: 10, increment: 0, rated: false,
                               color: "black", fen: odds})
        var id = sentMessages[0].request_id
        screen.handleMessage({type: "ChallengeCreated", request_id: id, game_id: "chal0001"})
        screen.handleMessage({type: "ChallengeResolved", request_id: id, game_id: "chal0001",
                              error: "Rival declined the challenge."})
        verify(screen.showingSetup)
        compare(screen.formError, "Rival declined the challenge.")
        compare(screen.mode, "challenge")
        compare(findChild(screen, "usernameField").text, "Rival")
        verify(findChild(screen, "timeControl_10+0").selected)
        compare(screen.selectedColor, "black")
        var note = findChild(screen, "seekStartPositionNote")
        verify(note.visible)
        compare(note.text, "Starts from the last game's position.")
        verify(note.font.pixelSize >= theme.fontSmall)

        screen.submitChallenge()
        var challenges = sentOfTypeHere("CreateChallenge")
        compare(challenges.length, 2)
        compare(challenges[1].fen, odds)
        screen.cancelWaiting()

        // Lichess refuses a rated game from a position.
        screen.rated = true
        verify(!note.visible)
        screen.submitChallenge()
        challenges = sentOfTypeHere("CreateChallenge")
        compare(challenges.length, 3)
        verify(!challenges[2].hasOwnProperty("fen"))
        compare(challenges[2].rated, true)
        screen.cancelWaiting()
    }

    // The fullest rematch form still fits one page: a clock no tile holds
    // (the steppers open), a rating line, the decline and the position note.
    function test_aDeclinedRematchFormFitsOnePage() {
        var screen = openWith({kind: "challenge", username: "a_very_long_username_123", minutes: 7, increment: 4,
                               rated: false, color: "white", fen: odds})
        screen.speedRatings = [{speed: "rapid", rating: 1520}, {speed: "blitz", rating: 1405}]
        var id = sentMessages[0].request_id
        screen.handleMessage({type: "ChallengeCreateFailed", request_id: id,
                              message: "a_very_long_username_123 does not accept challenges right now."})
        verify(waitForRendering(screen))
        verify(findChild(screen, "customClockEditor").visible)
        verify(findChild(screen, "seekSpeedRating").visible)
        verify(findChild(screen, "seekStartPositionNote").visible)
        verify(findChild(screen, "seekErrorText").visible)
        var pager = findChild(screen, "seekFlickable")
        compare(pager.pageCount, 1)
        var note = findChild(screen, "seekStartPositionNote")
        verify(note.mapToItem(pager, 0, 0).y + note.height <= pager.visiblePageHeight + 0.5)
        var send = findChild(screen, "challengePlayerButton")
        verify(send.visible && send.enabled)
        verify(send.mapToItem(screen, 0, 0).y >= pager.y + pager.height)
    }

    function test_anotherModeDropsThePosition() {
        var screen = openWith({kind: "computer", level: 2, minutes: 10, increment: 0, color: "white", fen: odds})
        compare(sentMessages[0].fen, odds)
        screen.handleMessage({type: "MatchCreationFailed", request_id: sentMessages[0].request_id,
                              message: "Lichess could not create that game."})
        verify(findChild(screen, "seekStartPositionNote").visible)
        screen.selectMode("challenge")
        verify(!findChild(screen, "seekStartPositionNote").visible)
        screen.selectMode("computer")
        screen.submitComputerGame()
        var games = sentOfTypeHere("ChallengeAi")
        compare(games.length, 2)
        verify(!games[1].hasOwnProperty("fen"))
        screen.cancelWaiting()
    }

    function sentOfTypeHere(type) {
        return sentMessages.filter(function(message) { return message.type === type })
    }

    // --- The result card, through the app ---

    function openApp() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("selected")
        board = findChild(app, "screenLoader").item
    }

    function finished(rematch) {
        var state = {
            type: "BoardState", game_id: "selected", fen: afterE5, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000, legal_moves: [],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"], last_move: ["e7", "e5"],
            rated: true, game_description: "Rated Blitz 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810},
            outcome: {result: "white", reason: "Resignation"}
        }
        if (rematch) state.rematch = rematch
        return state
    }

    function resultButton(name) {
        var loader = findChild(board, "gameOverLoader")
        verify(loader.item !== null)
        return findChild(loader.item, name)
    }

    function tapWhenDrawn(item) {
        verify(item && item.visible && waitForRendering(item))
        mouseClick(item, item.width / 2, item.height / 2)
    }

    function screenSource() {
        return findChild(app, "screenLoader").source.toString()
    }

    function sentOfType(type) {
        return endpoint.sentMessages.filter(function(message) { return message.type === type })
    }

    // Without terms (a game the challenge form cannot repeat) the card is
    // the one it always was.
    function test_noTermsNoReplayActions() {
        openApp()
        endpoint.reply(finished())
        verify(!resultButton("rematchButton").visible)
        verify(!resultButton("newOpponentButton").visible)
        board.showGameOverDialog = false
        board.showGameActions = true
        verify(findChild(board, "newGameActionButton").visible)
        verify(!findChild(board, "rematchActionButton").visible)
        verify(!findChild(board, "newOpponentActionButton").visible)
    }

    function test_replayActionsShowOnlyWhatTheTermsAllow_data() {
        return [
            {tag: "friend game", terms: {username: "Rival", minutes: 5, increment: 3, rated: true, color: "black"},
             rematch: true, newOpponent: false},
            {tag: "computer game", terms: {level: 4, minutes: 5, increment: 3, rated: false, color: "black"},
             rematch: true, newOpponent: false},
            {tag: "seek game", terms: {username: "Rival", minutes: 10, increment: 5, rated: true, color: "black",
                                       new_opponent: true},
             rematch: true, newOpponent: true},
            {tag: "seek game, anonymous opponent", terms: {minutes: 10, increment: 5, rated: true, color: "black",
                                                           new_opponent: true},
             rematch: false, newOpponent: true}
        ]
    }

    function test_replayActionsShowOnlyWhatTheTermsAllow(data) {
        openApp()
        endpoint.reply(finished(data.terms))
        compare(resultButton("rematchButton").visible, data.rematch)
        compare(resultButton("newOpponentButton").visible, data.newOpponent)
        // Every other action stays.
        for (var name of ["reviewFinishedGameButton", "gameOverNewGameButton", "viewFinalBoardButton",
                          "gameOverHomeButton"])
            verify(resultButton(name).visible, name)
        board.showGameOverDialog = false
        board.showGameActions = true
        compare(findChild(board, "rematchActionButton").visible, data.rematch)
        compare(findChild(board, "newOpponentActionButton").visible, data.newOpponent)
        verify(findChild(board, "newGameActionButton").visible)
    }

    // The card arrives under a pen aimed at the board: the new actions wait
    // out the same moment as the rest, then open New game, which sends the
    // finished game's terms.
    function test_replayActionsIgnoreTapsForAMomentThenSend_data() {
        return [
            {tag: "rematch", button: "rematchButton", type: "CreateChallenge",
             expected: {type: "CreateChallenge", username: "Rival", minutes: 10, increment: 5, rated: true,
                        color: "black"}},
            {tag: "new opponent", button: "newOpponentButton", type: "CreateSeek",
             expected: {type: "CreateSeek", minutes: 10, increment: 5, rated: true, color: "random"}}
        ]
    }

    function test_replayActionsIgnoreTapsForAMomentThenSend(data) {
        openApp()
        endpoint.reply(finished({username: "Rival", minutes: 10, increment: 5, rated: true, color: "black",
                                 new_opponent: true}))
        verify(!board.resultActionsArmed)
        var button = resultButton(data.button)
        var count = endpoint.sentMessages.length
        tapWhenDrawn(button)
        compare(findChild(app, "screenLoader").item, board)
        verify(board.showGameOverDialog)
        compare(endpoint.sentMessages.length, count)
        verify(!SeekMemory.hasQueuedGame())
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button, button.width / 2, button.height / 2)
        tryVerify(function() { return screenSource().indexOf("SeekScreen.qml") >= 0 })
        tryVerify(function() { return sentOfType(data.type).length === 1 })
        var sent = sentOfType(data.type)[0]
        var expected = Object.assign({}, data.expected)
        delete expected.type
        compare(JSON.stringify(sent), JSON.stringify(Object.assign({type: data.type, request_id: sent.request_id},
                                                                   expected)))
        verify(!SeekMemory.hasQueuedGame())
        findChild(app, "screenLoader").item.cancelWaiting()
    }

    function test_gameActionsOfferTheSameReplays() {
        openApp()
        endpoint.reply(finished({level: 4, minutes: 5, increment: 3, rated: false, color: "white",
                                 fen: odds}))
        board.showGameOverDialog = false
        board.showGameActions = true
        tapWhenDrawn(findChild(board, "rematchActionButton"))
        tryVerify(function() { return sentOfType("ChallengeAi").length === 1 })
        var sent = sentOfType("ChallengeAi")[0]
        compare(JSON.stringify(sent), JSON.stringify({type: "ChallengeAi", request_id: sent.request_id, level: 4,
                                                      minutes: 5, increment: 3, color: "white", fen: odds}))
    }

    // A later finished snapshot can correct the terms (a Casual finish)
    // while the card is up; a game in progress has none.
    function test_termsFollowTheLatestFinishedSnapshot() {
        openApp()
        var live = finished()
        delete live.outcome
        endpoint.reply(live)
        compare(board.rematchTerms, null)
        endpoint.reply(finished(friendTerms))
        compare(board.rematchTerms.rated, true)
        endpoint.reply(finished(Object.assign({}, friendTerms, {rated: false})))
        compare(board.rematchTerms.rated, false)
        verify(board.gameOver && board.rematchOffered)
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        tryVerify(function() { return sentOfType("CreateChallenge").length === 1 })
        compare(sentOfType("CreateChallenge")[0].rated, false)
        findChild(app, "screenLoader").item.cancelWaiting()
    }
}

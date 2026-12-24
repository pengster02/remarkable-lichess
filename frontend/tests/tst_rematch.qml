import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory

// Rematch and New opponent on the result card. Personal tokens cannot
// offer a rematch, so each is an ordinary challenge or seek built from the
// finished game's terms (BoardState.rematch) and sent by New game's own flow;
// the opponent's own offer, an invitation naming the game, is accepted.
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
    // One of the 960 starts, as Lichess reports a Chess960 game's.
    readonly property string start960: "nrbkqbrn/pppppppp/8/8/8/8/PPPPPPPP/NRBKQBRN w KQkq - 0 1"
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

    // Where main.qml shows a screen: one Loader, whose next screen discards
    // the last.
    Loader {
        id: screenSlot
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
            // Lichess takes increments up to 180 s (lila SetupForm.api).
            {tag: "friend, a long increment",
             request: {kind: "challenge", username: "Rival", minutes: 10, increment: 120, rated: true, color: "white"},
             mode: "challenge", summary: "Rival · 10+120 Classical · Rated · White",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 10, increment: 120,
                         rated: true, color: "white"}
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
             mode: "challenge", summary: "Rival · 10+0 Rapid · Casual · Black · From Position",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 10, increment: 0,
                         rated: false, color: "black", fen: testCase.odds}
             }},
            // A rated pairing from a position (a thematic Swiss): Lichess
            // plays positions casual only, so the rematch keeps the position.
            {tag: "friend, a rated game from a position",
             request: {kind: "challenge", username: "Rival", minutes: 10, increment: 0, rated: true,
                       color: "black", fen: testCase.odds},
             mode: "challenge", summary: "Rival · 10+0 Rapid · Casual · Black · From Position",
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
            // lila's correspondence choices start at one day per move.
            {tag: "friend, one day per move",
             request: {kind: "challenge", username: "Rival", days: 1, rated: true, color: "black"},
             mode: "challenge", summary: "Rival · 1 day per move · Rated · Black",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", days: 1, rated: true,
                         color: "black"}
             }},
            {tag: "computer, level 1",
             request: {kind: "computer", level: 1, minutes: 3, increment: 2, rated: false, color: "white"},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 1, minutes: 3, increment: 2, color: "white"}
             }},
            {tag: "computer, a long increment",
             request: {kind: "computer", level: 5, minutes: 5, increment: 180, rated: false, color: "white"},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 5, minutes: 5, increment: 180, color: "white"}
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
             }},
            // A Chess960 rematch keeps its start, as lila's Rematcher does
            // for a first rematch, and stays rated with a clock.
            {tag: "friend, Chess960",
             request: {kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true, color: "black",
                       fen: testCase.start960, variant: "chess960"},
             mode: "challenge", summary: "Rival · 5+3 Blitz · Rated · Chess960 · Black",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 5, increment: 3,
                         rated: true, color: "black", fen: testCase.start960, variant: "chess960"}
             }},
            // Lichess deals the computer's Chess960 start (lila
            // Config.fenGame): a start in the terms is not sent.
            {tag: "computer, Chess960",
             request: {kind: "computer", level: 4, minutes: 10, increment: 0, color: "white", fen: testCase.start960,
                       variant: "chess960"},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 4, minutes: 10, increment: 0, color: "white",
                         variant: "chess960"}
             }},
            // A 15, 30, 45 or 90 s start comes as limit_seconds and goes as
            // limit_seconds with minutes 0, written as Lichess writes it.
            {tag: "friend, a 90 s start",
             request: {kind: "challenge", username: "Rival", limit_seconds: 90, increment: 3, rated: true,
                       color: "black"},
             mode: "challenge", summary: "Rival · 1.5+3 Blitz · Rated · Black",
             expected: function(id) {
                 return {type: "CreateChallenge", request_id: id, username: "Rival", minutes: 0, limit_seconds: 90,
                         increment: 3, rated: true, color: "black"}
             }},
            {tag: "computer, a 30 s start",
             request: {kind: "computer", level: 2, limit_seconds: 30, increment: 5, color: "white"},
             mode: "computer",
             expected: function(id) {
                 return {type: "ChallengeAi", request_id: id, level: 2, minutes: 0, limit_seconds: 30, increment: 5,
                         color: "white"}
             }},
            {tag: "new opponent, a 90 s start",
             request: {kind: "seek", limit_seconds: 90, increment: 10, rated: true},
             mode: "seek", summary: "1.5+10 Rapid · Rated · Random color",
             expected: function(id) {
                 return {type: "CreateSeek", request_id: id, minutes: 0, limit_seconds: 90, increment: 10,
                         rated: true, color: "random"}
             }},
            // lila's New opponent seeks the game's variant again (hookLike).
            {tag: "new opponent, Chess960",
             request: {kind: "seek", minutes: 10, increment: 5, rated: true, variant: "chess960"},
             mode: "seek", summary: "10+5 Rapid · Rated · Chess960 · Random color",
             expected: function(id) {
                 return {type: "CreateSeek", request_id: id, minutes: 10, increment: 5, rated: true, color: "random",
                         variant: "chess960"}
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
            {tag: "level 0", request: {kind: "computer", level: 0, minutes: 5, increment: 3, color: "black"}},
            {tag: "days Lichess does not offer",
             request: {kind: "challenge", username: "Rival", days: 4, rated: false, color: "white"}},
            {tag: "half minutes", request: {kind: "seek", minutes: 1.5, increment: 0, rated: false}},
            {tag: "a start Lichess does not take",
             request: {kind: "challenge", username: "Rival", limit_seconds: 20, increment: 3, color: "black"}},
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

    // The app's first request is numbered 1. A replay sent with it holds
    // Cancel back for a moment like any other.
    function test_theFirstRequestsCancelWaitsAMoment() {
        requestSequence = 0
        var screen = openWith({kind: "seek", minutes: 10, increment: 0, rated: false})
        compare(sentMessages[0].request_id, 1)
        var guard = findChild(screen, "queuedSendGuard")
        verify(guard.running)
        var cancel = findChild(screen, "cancelMatchButton")
        cancel.clicked()
        compare(sentMessages.length, 1)
        tryVerify(function() { return !guard.running }, 3000)
        cancel.clicked()
        compare(sentMessages[1].type, "CancelMatch")
    }

    // New game opened with a replay and left in the same moment, as when a
    // game starts with the tap, sends nothing. Its queued send ran on the
    // discarded screen, and a challenge no screen showed or would cancel
    // went to Lichess.
    function test_aReplayLeftAsItOpensSendsNothing() {
        SeekMemory.queueGame({kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true,
                              color: "black"})
        screenSlot.sourceComponent = seekComponent
        verify(screenSlot.item)
        screenSlot.sourceComponent = null
        wait(50)
        compare(sentMessages.length, 0, JSON.stringify(sentMessages))
    }

    // A Rematch tapped while Lichess's game-creation cooldown runs used to be
    // taken from memory and dropped, leaving the last visit's setup to be
    // sent after the wait. The form now holds the rematch, and its docked
    // button sends it once the cooldown ends.
    function test_aRematchDuringTheCooldownWaitsInItsForm() {
        var screen = openWith({kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true,
                               color: "black"}, {matchCreationCoolingDown: true})
        compare(sentMessages.length, 0)
        // Nothing was sent, so there is no Cancel to hold back.
        verify(!findChild(screen, "queuedSendGuard").running)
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

    // The start note takes the variant's place and names the Chess960
    // start; choosing Standard drops it, and a plain game follows.
    function test_aChess960RematchKeepsItsStart() {
        var screen = openWith({kind: "challenge", username: "Rival", minutes: 5, increment: 3, rated: true,
                               color: "black", fen: start960, variant: "chess960"})
        compare(screen.variant, "chess960")
        verify(screen.rated)
        verify(!findChild(screen, "variantControl").visible)
        screen.handleMessage({type: "ChallengeCreateFailed", request_id: sentMessages[0].request_id,
                              message: "Rival does not accept challenges right now."})
        verify(waitForRendering(screen))
        var note = findChild(screen, "seekStartPositionNote")
        verify(note.visible)
        compare(note.text, "Same Chess960 start as the last game.")
        verify(!findChild(screen, "variantControl").visible)
        // Rated keeps the start: Lichess rates a Chess960 one.
        screen.rated = false
        screen.rated = true
        verify(screen.startFenApplies)
        // Another mode drops it, and the variant shows again.
        screen.selectMode("computer")
        screen.selectMode("challenge")
        verify(!screen.startFenApplies)
        var control = findChild(screen, "variantControl")
        verify(control.visible)
        compare(control.value, "chess960")
        // A Standard rematch from a position stays From Position.
        var other = openWith({kind: "challenge", username: "Rival", minutes: 10, increment: 0, rated: false,
                              color: "white", fen: odds})
        compare(other.variant, "standard")
        compare(findChild(other, "seekStartPositionNote").text, "Starts from the last game's position.")
        other.cancelWaiting()
    }

    // Lichess deals a new Chess960 start against Stockfish: a computer
    // rematch's start, if the terms carried one, is not sent or noted.
    function test_aComputerChess960RematchLeavesTheStartToLichess() {
        var screen = openWith({kind: "computer", level: 3, minutes: 10, increment: 5, color: "black",
                               fen: start960, variant: "chess960"})
        compare(screen.mode, "computer")
        compare(screen.variant, "chess960")
        verify(!screen.startFenApplies)
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "ChallengeAi")
        compare(sentMessages[0].variant, "chess960")
        verify(!sentMessages[0].hasOwnProperty("fen"))
        screen.handleMessage({type: "MatchCreationFailed", request_id: sentMessages[0].request_id,
                              message: "Lichess could not create that game."})
        verify(!findChild(screen, "seekStartPositionNote").visible)
        verify(findChild(screen, "variantControl").visible)
        // A computer rematch from a Standard position keeps it.
        var other = openWith({kind: "computer", level: 3, minutes: 10, increment: 5, color: "black", fen: odds})
        verify(other.startFenApplies)
        compare(sentMessages[sentMessages.length - 1].fen, odds)
        other.cancelWaiting()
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
            {tag: "computer game, level 1", terms: {level: 1, minutes: 5, increment: 3, rated: false, color: "black"},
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

    // A game that started at 15, 30, 45 or 90 s (lila's API challenges and
    // board seeks take them) is replayed at that start: its terms carry
    // limit_seconds in place of minutes.
    function test_aSecondsStartIsReplayed_data() {
        return [
            {tag: "rematch", button: "rematchButton", type: "CreateChallenge",
             expected: {username: "Rival", minutes: 0, limit_seconds: 90, increment: 10, rated: true, color: "black"}},
            {tag: "new opponent", button: "newOpponentButton", type: "CreateSeek",
             expected: {minutes: 0, limit_seconds: 90, increment: 10, rated: true, color: "random"}}
        ]
    }

    function test_aSecondsStartIsReplayed(data) {
        openApp()
        endpoint.reply(finished({username: "Rival", limit_seconds: 90, increment: 10, rated: true, color: "black",
                                 new_opponent: true}))
        var button = resultButton(data.button)
        verify(button.visible)
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button, button.width / 2, button.height / 2)
        tryVerify(function() { return screenSource().indexOf("SeekScreen.qml") >= 0 })
        tryVerify(function() { return sentOfType(data.type).length === 1 })
        var sent = sentOfType(data.type)[0]
        compare(JSON.stringify(sent), JSON.stringify(Object.assign({type: data.type, request_id: sent.request_id},
                                                                   data.expected)))
        var seek = findChild(app, "screenLoader").item
        compare(findChild(seek, "minutesField").text, "1.5")
        verify(findChild(seek, "matchSummary").text.indexOf("1.5+10 Rapid") >= 0)
        seek.cancelWaiting()
    }

    // A Chess960 game's result card replays Chess960: Rematch from its
    // start, New opponent as a fresh Chess960 seek.
    function test_aChess960GameIsReplayedAsChess960_data() {
        return [
            {tag: "rematch", button: "rematchButton", type: "CreateChallenge",
             expected: {username: "Rival", minutes: 10, increment: 5, rated: true, color: "black",
                        fen: testCase.start960, variant: "chess960"}},
            {tag: "new opponent", button: "newOpponentButton", type: "CreateSeek",
             expected: {minutes: 10, increment: 5, rated: true, color: "random", variant: "chess960"}},
            // Lichess rates no Chess960 challenge by days, so the terms say
            // casual, but a seek by days keeps a rated game rated.
            {tag: "new opponent by days after a rated game", button: "newOpponentButton", type: "CreateSeek",
             terms: {days: 3, rated: false}, gameRated: true,
             expected: {days: 3, rated: true, variant: "chess960"}},
            {tag: "new opponent by one day after a rated game", button: "newOpponentButton", type: "CreateSeek",
             terms: {days: 1, rated: false}, gameRated: true,
             expected: {days: 1, rated: true, variant: "chess960"}},
            {tag: "new opponent by days after a casual game", button: "newOpponentButton", type: "CreateSeek",
             terms: {days: 3, rated: false}, gameRated: false,
             expected: {days: 3, rated: false, variant: "chess960"}}
        ]
    }

    function test_aChess960GameIsReplayedAsChess960(data) {
        openApp()
        var terms = data.terms ? Object.assign({username: "Rival", color: "black", fen: start960,
                                                variant: "chess960", new_opponent: true}, data.terms)
            : {username: "Rival", minutes: 10, increment: 5, rated: true, color: "black",
               fen: start960, variant: "chess960", new_opponent: true}
        var state = finished(terms)
        if (data.gameRated !== undefined) {
            state.rated = data.gameRated
            // As the backend sends a game by days: no starting clock.
            state.initial_clock_ms = null
            state.speed = "correspondence"
            state.game_description = (data.gameRated ? "Rated" : "Casual") + " Correspondence"
        }
        endpoint.reply(state)
        var button = resultButton(data.button)
        verify(button.visible && waitForRendering(button))
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button, button.width / 2, button.height / 2)
        tryVerify(function() { return screenSource().indexOf("SeekScreen.qml") >= 0 })
        tryVerify(function() { return sentOfType(data.type).length === 1 })
        var sent = Object.assign({}, sentOfType(data.type)[0])
        delete sent.type
        delete sent.request_id
        compare(sent, data.expected)
        findChild(app, "screenLoader").item.cancelWaiting()
    }

    // Accepting again clears the last refusal, and a tap while the accept
    // is out neither sends another nor says to wait.
    function test_acceptingAgainClearsTheRefusalAndHoldsFurtherTaps() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var button = resultButton("rematchButton")
        mouseClick(button)
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "Lichess could not accept the rematch."})
        var notice = resultButton("rematchRefusalNotice")
        verify(notice.visible)
        compare(button.text, "Accept rematch")
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button)
        compare(sentOfType("AcceptChallenge").length, 2)
        compare(button.text, "Accepting…")
        verify(!notice.visible)
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button)
        compare(sentOfType("AcceptChallenge").length, 2)
        compare(button.text, "Accepting…")
        verify(!notice.visible)
    }

    function rematchOffer(extra) {
        var offer = {id: "next1234", challenger: "Rival", limit_seconds: 300, increment_seconds: 3,
                     time_control: "clock", rated: true, board_supported: true, rematch_of: "selected"}
        if (extra) for (var key in extra) offer[key] = extra[key]
        return offer
    }

    function test_anOpponentsRematchIsAcceptedFromTheBoard_data() {
        return [
            {tag: "with terms of our own", terms: true, menu: false},
            {tag: "without terms", terms: false, menu: false},
            {tag: "from Game actions", terms: true, menu: true}
        ]
    }

    // The opponent pressed Rematch: Lichess sends it to the account as an
    // invitation to the next game, naming the finished one. Rematch then
    // accepts it rather than challenging back, and the new game opens.
    function test_anOpponentsRematchIsAcceptedFromTheBoard(data) {
        openApp()
        endpoint.reply(finished(data.terms ? friendTerms : undefined))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var button
        if (data.menu) {
            board.showGameOverDialog = false
            board.showGameActions = true
            button = findChild(board, "rematchActionButton")
        } else {
            tryVerify(function() { return board.resultActionsArmed }, 3000)
            button = resultButton("rematchButton")
        }
        verify(button.visible)
        compare(button.text, "Accept rematch")
        if (data.menu) verify(waitForRendering(button))
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentOfType("AcceptChallenge").length, 1)
        var accept = sentOfType("AcceptChallenge")[0]
        compare(accept.id, "next1234")
        compare(sentOfType("CreateChallenge").length, 0)
        compare(button.text, "Accepting…")
        // Sent once, however often it is tapped.
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentOfType("AcceptChallenge").length, 1)
        verify(screenSource().indexOf("BoardScreen.qml") >= 0)
        endpoint.reply({type: "ChallengeAccepted", game_id: "next1234", request_id: accept.request_id})
        compare(app.selectedGameId, "next1234")
        verify(sentOfType("ResumeGame").some(function(message) { return message.game_id === "next1234" }))
        compare(app.rematchOffers, [])
        // The new game opens afresh: the old card and its replays go, so a
        // tap meant for it cannot challenge back.
        var next = findChild(app, "screenLoader").item
        verify(next !== board)
        verify(!next.gameOver && !next.rematchShown && !next.newOpponentOffered)
        compare(findChild(next, "gameOverLoader").item, null)
    }

    // Lichess answers the accept before the game exists, and the board
    // stream refuses it until then; the game's start brings it back.
    function test_anAcceptedRematchRefusedAtFirstLoadsOnItsStart() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "ChallengeAccepted", game_id: "next1234", request_id: accept.request_id})
        var next = findChild(app, "screenLoader").item
        endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "No such game"})
        compare(next.streamError, "No such game")
        var resumes = function() {
            return sentOfType("ResumeGame").filter(function(message) { return message.game_id === "next1234" }).length
        }
        compare(resumes(), 1)
        // Another game's start changes nothing.
        endpoint.reply({type: "GameStarted", game_id: "other001"})
        compare(resumes(), 1)
        endpoint.reply({type: "GameStarted", game_id: "next1234"})
        compare(resumes(), 2)
        compare(next.streamError, "")
        verify(next.awaitingBoard)
        // Once it loads, a repeated start asks for nothing more.
        endpoint.reply(Object.assign(finished(), {game_id: "next1234", outcome: undefined,
                                                  legal_moves: [{from: "g1", to: "f3", promotion: null}]}))
        compare(next.gameId, "next1234")
        endpoint.reply({type: "GameStarted", game_id: "next1234"})
        compare(resumes(), 2)
        // A later refusal of the loaded game is retried on its next start,
        // and not before.
        endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "Could not load this game."})
        compare(resumes(), 2)
        compare(next.streamError, "Could not load this game.")
        endpoint.reply({type: "GameStarted", game_id: "next1234"})
        compare(resumes(), 3)
    }

    // The accepted rematch's one retry is spent once used, once its stream
    // answers, or once another game is opened: a later refusal shows.
    function test_anAcceptedRematchsRetryIsSpentOnce_data() {
        return [{tag: "retried on its start", path: "start"},
                {tag: "its stream answered", path: "stream"},
                {tag: "another game opened", path: "away"}]
    }

    function test_anAcceptedRematchsRetryIsSpentOnce(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "ChallengeAccepted", game_id: "next1234", request_id: accept.request_id})
        var resumes = function() {
            return sentOfType("ResumeGame").filter(function(message) { return message.game_id === "next1234" }).length
        }
        if (data.path === "start") {
            endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "No such game"})
            endpoint.reply({type: "GameStarted", game_id: "next1234"})
            compare(resumes(), 2)
        } else if (data.path === "stream") {
            endpoint.reply({type: "GameStarted", game_id: "next1234"})
            endpoint.reply(Object.assign(finished(), {game_id: "next1234", outcome: undefined, from_game_stream: true,
                                                      legal_moves: [{from: "g1", to: "f3", promotion: null}]}))
        } else {
            endpoint.reply({type: "GameStarted", game_id: "next1234"})
            app.openGame("other001")
            app.openGame("next1234")
            compare(resumes(), 2)
        }
        var sent = resumes()
        endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "No such game"})
        compare(resumes(), sent)
        compare(findChild(app, "screenLoader").item.streamError, "No such game")
    }

    // Lichess can start the game, dropping its offer from the list, before
    // it answers the accept: the card keeps "Accepting…", and a tap then
    // cannot challenge back.
    function test_anAcceptHoldsItsOfferUntilLichessAnswers() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var button = resultButton("rematchButton")
        mouseClick(button)
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "PendingChallenges", challenges: [], cached: true})
        endpoint.reply({type: "GameStarted", game_id: "next1234"})
        compare(button.text, "Accepting…")
        mouseClick(button)
        compare(sentOfType("CreateChallenge").length, 0)
        compare(sentOfType("AcceptChallenge").length, 1)
        verify(screenSource().indexOf("BoardScreen.qml") >= 0)
        endpoint.reply({type: "ChallengeAccepted", game_id: "next1234", request_id: accept.request_id})
        compare(app.selectedGameId, "next1234")
        compare(app.rematchOffers, [])
    }

    // A newer offer while one is being accepted waits behind it, wherever
    // Lichess lists it; once Lichess refuses the first, the newer one is
    // there to accept.
    function test_aNewerOfferWaitsForTheAcceptInFlight_data() {
        return [{tag: "the first no longer listed", listed: ["next5678"]},
                {tag: "both listed, newer first", listed: ["next5678", "next1234"]}]
    }

    function test_aNewerOfferWaitsForTheAcceptInFlight(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var button = resultButton("rematchButton")
        mouseClick(button)
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "PendingChallenges", cached: true,
                        challenges: data.listed.map(function(id) { return rematchOffer({id: id}) })})
        compare(button.text, "Accepting…")
        compare(board.rematchOffer.id, "next1234")
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "This rematch offer is no longer available."})
        compare(button.text, "Accept rematch")
        compare(app.rematchOffers.map(function(offer) { return offer.id }), data.listed)
        compare(board.rematchOffer.id, "next5678")
        mouseClick(button)
        compare(sentOfType("AcceptChallenge")[1].id, "next5678")
    }

    // A tap that cannot be sent says why: another invitation's answer is
    // still on its way.
    function test_anAcceptThatCannotBeSentSaysWhy() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        app.respondToChallenge("decline", "other999")
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        compare(sentOfType("AcceptChallenge").length, 0)
        compare(resultButton("rematchRefusalNotice").text,
                "Lichess is still answering another invitation. Try again shortly.")
        verify(resultButton("rematchRefusalNotice").visible)
        // That answer ends the wait, and the message with it.
        var decline = sentOfType("DeclineChallenge")[0]
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "other999", request_id: decline.request_id})
        verify(!resultButton("rematchRefusalNotice").visible)
    }

    // A wait names what holds it as it stands: when the other answer comes
    // back held up by Lichess's challenge details, the notice says so, and
    // goes when that ends; in the status line too.
    function test_aWaitNamesItsCauseAsItStands_data() {
        return [{tag: "on the card", menu: false}, {tag: "in the status line", menu: true}]
    }

    function test_aWaitNamesItsCauseAsItStands(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        app.respondToChallenge("decline", "other999")
        var button
        if (data.menu) {
            board.showGameOverDialog = false
            board.showGameActions = true
            button = findChild(board, "rematchActionButton")
            verify(waitForRendering(button))
        } else {
            tryVerify(function() { return board.resultActionsArmed }, 3000)
            button = resultButton("rematchButton")
        }
        mouseClick(button, button.width / 2, button.height / 2)
        var shown = function() {
            return data.menu ? board.statusText : resultButton("rematchRefusalNotice").text
        }
        compare(shown(), "Lichess is still answering another invitation. Try again shortly.")
        var decline = sentOfType("DeclineChallenge")[0]
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "other999", request_id: decline.request_id,
                        message: "Lichess challenge details are temporarily unavailable. Try again in 1s.",
                        details_retry_after_ms: 700})
        verify(board.challengeRepliesWaiting)
        compare(shown(), "Lichess challenge details are temporarily unavailable. Try again shortly.")
        if (!data.menu) verify(resultButton("rematchRefusalNotice").visible)
        tryVerify(function() { return !board.challengeRepliesWaiting }, 5000)
        if (data.menu) verify(board.statusText !== "Lichess challenge details are temporarily unavailable. Try again shortly.")
        else verify(!resultButton("rematchRefusalNotice").visible)
    }

    // A refusal belongs to the offer it refused: a newer offer on the board
    // shows without it, on the card and in the status line.
    function test_aRefusalGoesWithItsOffer_data() {
        return [{tag: "a newer offer after the refusal", menu: false, before: false},
                {tag: "a newer offer already there", menu: false, before: true},
                {tag: "in the status line", menu: true, before: false},
                {tag: "in the status line, a newer offer already there", menu: true, before: true}]
    }

    function test_aRefusalGoesWithItsOffer(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var result = board.statusText
        if (data.menu) {
            board.showGameOverDialog = false
            board.showGameActions = true
        } else {
            tryVerify(function() { return board.resultActionsArmed }, 3000)
        }
        var button = data.menu ? findChild(board, "rematchActionButton") : resultButton("rematchButton")
        if (data.menu) verify(waitForRendering(button))
        mouseClick(button, button.width / 2, button.height / 2)
        var accept = sentOfType("AcceptChallenge")[0]
        if (data.before)
            endpoint.reply({type: "PendingChallenges", cached: true,
                            challenges: [rematchOffer({id: "next5678"}), rematchOffer()]})
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "This rematch offer is no longer available."})
        var shown = function() {
            return data.menu ? board.statusText === "This rematch offer is no longer available."
                             : resultButton("rematchRefusalNotice").visible
        }
        if (!data.before) {
            verify(shown())
            endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer({id: "next5678"})]})
        }
        compare(button.text, "Accept rematch")
        compare(board.rematchOffer.id, "next5678")
        verify(!shown())
        if (data.menu) compare(board.statusText, result)
        // It stays gone once the newer offer goes as well.
        endpoint.reply({type: "PendingChallenges", challenges: []})
        compare(board.rematchOffer, null)
        verify(!shown())
        if (data.menu) compare(board.statusText, result)
    }

    // An offer Lichess no longer has (gone: true) leaves the card with its
    // refusal: the card offers a rematch of its own again, and a list read
    // before Lichess dropped it does not bring it back. Without the mark the
    // offer stays until a read leaves it out.
    function test_aGoneRematchOfferLeavesTheCard_data() {
        return [{tag: "gone", gone: true}, {tag: "not marked gone", gone: false}]
    }

    function test_aGoneRematchOfferLeavesTheCard(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var button = resultButton("rematchButton")
        mouseClick(button)
        var accept = sentOfType("AcceptChallenge")[0]
        var failure = {type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                       message: "This rematch offer is no longer available."}
        if (data.gone) failure.gone = true
        endpoint.reply(failure)
        verify(resultButton("rematchRefusalNotice").visible)
        compare(resultButton("rematchRefusalNotice").text, "This rematch offer is no longer available.")
        compare(app.rematchOffers.map(function(offer) { return offer.id }), data.gone ? [] : ["next1234"])
        compare(board.rematchOffer === null, data.gone)
        compare(button.text, data.gone ? "Rematch" : "Accept rematch")
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()], cached: true})
        compare(board.rematchOffer === null, data.gone)
        verify(resultButton("rematchRefusalNotice").visible)
    }

    // A wait shows for as long as Lichess holds replies back, on the card
    // and in the status line, and the result comes back after it.
    function test_aWaitGoesWhenItEnds_data() {
        var limited = "Lichess is limiting challenge responses. Try again shortly."
        return [{tag: "on the card", menu: false, failure: null, shown: limited},
                {tag: "in the status line", menu: true, failure: null, shown: limited},
                {tag: "a refusal with a wait", menu: false, shown: limited,
                 failure: {message: "Lichess is limiting challenge responses. Try again in 1s.", retry_after_ms: 700}},
                {tag: "a refusal while details wait", menu: false,
                 shown: "Lichess challenge details are temporarily unavailable. Try again shortly.",
                 failure: {message: "Lichess challenge details are temporarily unavailable. Try again in 1s.",
                           details_retry_after_ms: 700}},
                {tag: "a details wait in the status line", menu: true,
                 shown: "Lichess challenge details are temporarily unavailable. Try again shortly.",
                 failure: {message: "Lichess challenge details are temporarily unavailable. Try again in 1s.",
                           details_retry_after_ms: 700}},
                {tag: "a limit on details", menu: false,
                 shown: "Lichess is limiting challenge details. Try again shortly.",
                 failure: {message: "Lichess is limiting challenge details. Try again in 1s.",
                           details_retry_after_ms: 700, wait_reason: "rate_limited"}},
                {tag: "a limit on details in the status line", menu: true,
                 shown: "Lichess is limiting challenge details. Try again shortly.",
                 failure: {message: "Lichess is limiting challenge details. Try again in 1s.",
                           details_retry_after_ms: 700, wait_reason: "rate_limited"}}]
    }

    function test_aWaitGoesWhenItEnds(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var result = board.statusText
        verify(result.length > 0)
        if (data.menu) {
            board.showGameOverDialog = false
            board.showGameActions = true
        } else {
            tryVerify(function() { return board.resultActionsArmed }, 3000)
        }
        var button = data.menu ? findChild(board, "rematchActionButton") : resultButton("rematchButton")
        if (data.menu) verify(waitForRendering(button))
        if (data.failure) {
            mouseClick(button, button.width / 2, button.height / 2)
            endpoint.reply(Object.assign({type: "ChallengeActionFailed", challenge_id: "next1234",
                                          request_id: sentOfType("AcceptChallenge")[0].request_id}, data.failure))
        } else {
            endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 700})
            mouseClick(button, button.width / 2, button.height / 2)
            compare(sentOfType("AcceptChallenge").length, 0)
        }
        var shown = function() {
            return data.menu ? board.statusText : resultButton("rematchRefusalNotice").text
        }
        compare(shown(), data.shown)
        tryVerify(function() { return shown() !== data.shown }, 5000)
        if (data.menu) compare(board.statusText, result)
        else verify(!resultButton("rematchRefusalNotice").visible)
    }

    // A wait for Lichess's maintenance says replies are unavailable, not
    // that Lichess is limiting them.
    function test_aMaintenanceWaitSaysResponsesAreUnavailable() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var button = resultButton("rematchButton")
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 700, wait_reason: "unavailable"})
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentOfType("AcceptChallenge").length, 0)
        verify(resultButton("rematchRefusalNotice").visible)
        compare(resultButton("rematchRefusalNotice").text,
                "Lichess challenge responses are temporarily unavailable. Try again shortly.")
    }

    // A refusal that names no wait stays when a wait it did not name ends.
    function test_aRefusalOutlastsAWaitItDidNotName_data() {
        return [{tag: "on the card", menu: false}, {tag: "in the status line", menu: true}]
    }

    function test_aRefusalOutlastsAWaitItDidNotName(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        if (data.menu) {
            board.showGameOverDialog = false
            board.showGameActions = true
        } else {
            tryVerify(function() { return board.resultActionsArmed }, 3000)
        }
        var button = data.menu ? findChild(board, "rematchActionButton") : resultButton("rematchButton")
        if (data.menu) verify(waitForRendering(button))
        mouseClick(button, button.width / 2, button.height / 2)
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 500})
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234",
                        request_id: sentOfType("AcceptChallenge")[0].request_id,
                        message: "This rematch offer is no longer available."})
        var shown = function() {
            return data.menu ? board.statusText : resultButton("rematchRefusalNotice").text
        }
        compare(shown(), "This rematch offer is no longer available.")
        verify(board.challengeRepliesWaiting)
        tryVerify(function() { return !board.challengeRepliesWaiting }, 5000)
        compare(shown(), "This rematch offer is no longer available.")
    }

    // Only the rematch's own notices go with Game actions or a wait.
    function test_otherNoticesStayInTheStatusLine() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        board.showGameOverDialog = false
        board.handleMessage({type: "ErrorMsg", message: "Something else went wrong."})
        compare(board.statusText, "Something else went wrong.")
        board.showGameActions = true
        compare(board.statusText, "Something else went wrong.")
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 300})
        verify(board.challengeRepliesWaiting)
        tryVerify(function() { return !board.challengeRepliesWaiting }, 5000)
        compare(board.statusText, "Something else went wrong.")
    }

    // In the status line, a refusal gives way to the next accept, and to
    // Game actions opening again.
    function test_aStatusLineRefusalGivesWay() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var result = board.statusText
        board.showGameOverDialog = false
        board.showGameActions = true
        var button = findChild(board, "rematchActionButton")
        verify(waitForRendering(button))
        mouseClick(button, button.width / 2, button.height / 2)
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234",
                        request_id: sentOfType("AcceptChallenge")[0].request_id, message: "Gone."})
        compare(board.statusText, "Gone.")
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer({id: "next5678"})]})
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentOfType("AcceptChallenge").length, 2)
        compare(board.statusText, result)
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next5678",
                        request_id: sentOfType("AcceptChallenge")[1].request_id, message: "Gone again."})
        compare(board.statusText, "Gone again.")
        board.showGameActions = false
        compare(board.statusText, "Gone again.")
        board.showGameActions = true
        compare(board.statusText, result)
    }

    // The start can reach the app before the board stream's refusal; that
    // refusal is then retried once, as the start's arrival would have. A
    // snapshot the backend made itself, not from the game's stream, is no
    // answer from that stream and spends nothing.
    function test_anAcceptedRematchRefusedAfterItsStartIsRetriedOnce_data() {
        return [{tag: "refused first"}, {tag: "a snapshot not from its stream first", snapshot: true}]
    }

    function test_anAcceptedRematchRefusedAfterItsStartIsRetriedOnce(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "ChallengeAccepted", game_id: "next1234", request_id: accept.request_id})
        var next = findChild(app, "screenLoader").item
        var resumes = function() {
            return sentOfType("ResumeGame").filter(function(message) { return message.game_id === "next1234" }).length
        }
        if (data.snapshot) {
            endpoint.reply(Object.assign(finished(), {game_id: "next1234", outcome: undefined,
                                                      awaiting_game_start: true}))
        }
        endpoint.reply({type: "GameStarted", game_id: "next1234"})
        compare(resumes(), 1)
        endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "No such game"})
        compare(resumes(), 2)
        compare(next.streamError, "")
        endpoint.reply({type: "GameStreamFailed", game_id: "next1234", message: "No such game"})
        compare(resumes(), 2)
        compare(next.streamError, "No such game")
    }

    // While Next game loads another game into this board, the card left
    // behind offers no replays: they would repeat the game being left.
    function test_anotherGameLoadingTakesTheReplaysAway() {
        openApp()
        endpoint.reply(finished({username: "Rival", minutes: 10, increment: 5, rated: true, color: "black",
                                 new_opponent: true}))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        verify(board.rematchShown && board.newOpponentOffered && board.rematchOffer !== null)
        app.openGame("second12")
        compare(findChild(app, "screenLoader").item, board)
        verify(board.gameOver)
        verify(!board.rematchShown)
        verify(!board.newOpponentOffered)
        compare(board.rematchOffer, null)
    }

    function test_onlyThisGamesPlayableOfferChangesRematch_data() {
        return [
            {tag: "another game's", offer: {rematch_of: "earlier1"}},
            {tag: "not playable here", offer: {board_supported: false}},
            {tag: "an ordinary invitation", offer: {rematch_of: undefined}}
        ]
    }

    function test_onlyThisGamesPlayableOfferChangesRematch(data) {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer(data.offer)]})
        compare(app.rematchOffers.length, "rematch_of" in data.offer && data.offer.rematch_of === undefined ? 0 : 1)
        compare(resultButton("rematchButton").text, "Rematch")
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(resultButton("rematchButton"))
        tryVerify(function() { return sentOfType("CreateChallenge").length === 1 })
        compare(sentOfType("AcceptChallenge").length, 0)
        findChild(app, "screenLoader").item.cancelWaiting()
    }

    // Withdrawn on Lichess, the offer leaves the list and Rematch goes back
    // to challenging; a refused accept leaves the board as it was.
    function test_aWithdrawnOrRefusedOfferLeavesTheBoard() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var button = resultButton("rematchButton")
        compare(button.text, "Accept rematch")
        endpoint.reply({type: "PendingChallenges", challenges: [], cached: true})
        compare(button.text, "Rematch")
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(button)
        var accept = sentOfType("AcceptChallenge")[0]
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "This challenge is no longer available."})
        verify(screenSource().indexOf("BoardScreen.qml") >= 0)
        compare(app.selectedGameId, "selected")
        compare(button.text, "Accept rematch")
        // The refusal shows on the card that asked, not later on Home.
        var refusal = resultButton("rematchRefusalNotice")
        verify(refusal.visible)
        compare(refusal.text, "This challenge is no longer available.")
        compare(app.invitationFailure, "")
        endpoint.reply({type: "PendingChallenges", challenges: [], cached: true})
        compare(button.text, "Rematch")
        verify(refusal.visible)
        // A newer offer accepted clears the old refusal while it is asked.
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer({id: "next5678"})]})
        mouseClick(button)
        compare(sentOfType("AcceptChallenge").length, 2)
        verify(!refusal.visible)
        // Another game loading into the board takes the refusal with it.
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next5678",
                        request_id: sentOfType("AcceptChallenge")[1].request_id, message: "Gone again."})
        compare(refusal.text, "Gone again.")
        app.openGame("second12")
        endpoint.reply(Object.assign(finished(friendTerms), {game_id: "second12"}))
        compare(board.gameId, "second12")
        compare(board.rematchRefusal, "")
    }

    // From Game actions the card is down: the refusal takes the status
    // line. While Lichess holds replies back, a tap says so and sends
    // nothing.
    function test_aRefusalOrAWaitShowsOnTheBoardThatAsked() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        board.showGameOverDialog = false
        board.showGameActions = true
        var button = findChild(board, "rematchActionButton")
        verify(waitForRendering(button))
        mouseClick(button, button.width / 2, button.height / 2)
        var accept = sentOfType("AcceptChallenge")[0]
        // A wait names its cause; its countdown would stand still.
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "Lichess is limiting challenge responses. Try again in 30s.", retry_after_ms: 30000})
        compare(board.boardNotice.text, "Lichess is limiting challenge responses. Try again shortly.")
        compare(app.invitationFailure, "")
        board.boardNotice = null
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentOfType("AcceptChallenge").length, 1)
        compare(board.boardNotice.text, "Lichess is limiting challenge responses. Try again shortly.")
    }

    // Home lists the offer with the other invitations, named as a rematch;
    // signing out forgets it.
    function test_homeNamesARematchOfferAndSignOutForgetsIt() {
        openApp()
        endpoint.reply(finished(friendTerms))
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        app.navigateTo("HomeScreen.qml")
        var home = findChild(app, "screenLoader").item
        endpoint.reply({type: "PendingChallenges", challenges: [rematchOffer()]})
        var details = findChild(home, "homeChallengeDetails")
        verify(details && waitForRendering(home))
        compare(details.text, "Rematch · 5+3 · Rated")
        compare(app.rematchOffers.length, 1)
        endpoint.reply({type: "TokenInvalid", message: "Signed out"})
        compare(app.rematchOffers, [])
    }

    // Game actions sends at once, and New game's Cancel opens where the
    // tap landed: a double tap's second tap must not cancel the request.
    function test_aDoubleTapOnAReplayKeepsItsRequest_data() {
        return [{tag: "New opponent", button: "newOpponentActionButton", type: "CreateSeek"},
                {tag: "Rematch", button: "rematchActionButton", type: "CreateChallenge"}]
    }

    function test_aDoubleTapOnAReplayKeepsItsRequest(data) {
        openApp()
        endpoint.reply(finished({username: "Rival", minutes: 10, increment: 5, rated: false, color: "black",
                                 new_opponent: true}))
        board.showGameOverDialog = false
        board.showGameActions = true
        var button = findChild(board, data.button)
        verify(button && button.visible)
        verify(waitForRendering(button))
        var point = button.mapToItem(app, button.width / 2, button.height / 2)
        mouseClick(app, point.x, point.y)
        verify(screenSource().indexOf("SeekScreen.qml") >= 0)
        var seek = findChild(app, "screenLoader").item
        tryVerify(function() { return sentOfType(data.type).length === 1 })
        verify(seek.canCancelMatch)
        mouseClick(app, point.x, point.y)
        compare(sentOfType("CancelMatch").length, 0)
        verify(seek.canCancelMatch)
        // A moment later, Cancel cancels.
        var cancel = findChild(seek, "cancelMatchButton")
        tryVerify(function() { return !findChild(seek, "queuedSendGuard").running }, 3000)
        mouseClick(cancel, cancel.width / 2, cancel.height / 2)
        compare(sentOfType("CancelMatch").length, 1)
        verify(!seek.canCancelMatch)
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

    // A finished game whose moves Lichess left out keeps its position, but
    // a later finished snapshot still corrects its terms and rating.
    function test_termsFollowALaterFinishWithoutItsMoves() {
        openApp()
        var first = finished(friendTerms)
        delete first.position_history
        delete first.move_history
        first.omitted_history_initial_fen = start
        endpoint.reply(first)
        verify(board.gameOver && board.moveHistoryIncomplete)
        compare(board.rematchTerms.rated, true)
        compare(board.gameRatingChange, null)
        endpoint.reply(Object.assign({}, first, {outcome: {result: "white", reason: "Resignation", rating_diff: 7}}))
        compare(board.gameRatingChange, {gameId: "selected", diff: 7})
        endpoint.reply(Object.assign({}, first, {rated: false,
            rematch: Object.assign({}, friendTerms, {rated: false})}))
        verify(board.moveHistoryIncomplete)
        compare(board.rematchTerms.rated, false)
        compare(board.gameRatingChange, null)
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

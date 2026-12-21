import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// The games a Home opened again starts from (HomeReadState.lastGames) as
// main.qml keeps them between Home's visits: a read that lands keeps the
// turns a board showed while it was out, as the account list does, games
// heard to finish stay out of it even when no list was kept yet, and the
// first page's mini boards are built in the chosen look, not built in the
// defaults and redrawn.
TestCase {
    name: "HomeLastGames"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property double clockNow: 1000000
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    function init() {
        SeekMemory.reset()
        clockNow = 1000000
        SteadyClock.reset(function() { return clockNow })
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
    }

    function cleanup() {
        SteadyClock.reset()
    }

    // Two correspondence games: yours to move, then theirs after 1. e4.
    function listedGames() {
        return [
            {game_id: "yours", is_my_turn: true, speed: "correspondence", fen: startFen, last_move: "",
             color: "white", opponent_name: "Ana", correspondence_seconds_left: 7200},
            {game_id: "theirs", is_my_turn: false, speed: "correspondence", fen: afterE4, last_move: "e2e4",
             color: "white", opponent_name: "Ben", correspondence_seconds_left: 3600}
        ]
    }

    function latestHomeRequest() {
        var requests = endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" })
        return requests[requests.length - 1]
    }

    function gameIds(home) {
        return home.ongoingGames.map(function(game) { return game.game_id })
    }

    function row(home, id) {
        return home.ongoingGames.filter(function(game) { return game.game_id === id })[0]
    }

    function signIn() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(String(screen.source).split("/").pop(), "HomeScreen.qml")
        return latestHomeRequest()
    }

    function answer(request, games) {
        endpoint.reply({type: "HomeState", request_id: request.request_id, wifi_connected: true,
                        ongoing_games: games || listedGames()})
    }

    function leave() {
        app.navigateTo("SettingsScreen.qml")
        verify(!screen.item.hasOwnProperty("ongoingGames"))
    }

    function comeBack() {
        app.navigateTo("HomeScreen.qml")
        verify(screen.item.hasOwnProperty("ongoingGames"))
        return screen.item
    }

    // Ben answers 1...e5 on the board.
    function benReplies() {
        endpoint.reply({type: "BoardState", game_id: "theirs", fen: afterE5, turn: "white", your_color: "white",
                        last_move: ["e7", "e5"], white_time_ms: 0, black_time_ms: 0, legal_moves: [],
                        position_history: [startFen, afterE4, afterE5], move_history: ["e2e4", "e7e5"]})
    }

    // The read asked for after a move answers with Lichess's list from
    // before the reply the board showed meanwhile: the return shows the
    // reply (its turn and position, no time left from the turn before) in
    // its first frame, as the account list and a cached list's replay do.
    function test_aTurnSeenWhileTheReadIsOutShowsOnTheReturn() {
        answer(signIn())
        app.openGame("theirs")
        app.rereadAccountGames()
        var request = latestHomeRequest()
        benReplies()
        answer(request)
        compare(app.accountOngoingGames.filter(function(game) { return game.game_id === "theirs" })[0].is_my_turn,
                true, "the account list keeps the turn")

        var home = comeBack()
        compare(gameIds(home), ["yours", "theirs"])
        var shown = row(home, "theirs")
        compare(shown.is_my_turn, true, "the first frame keeps the turn")
        compare(shown.fen, afterE5.split(" ")[0])
        compare(shown.last_move, "e7e5")
        compare(home.correspondenceRemainingMs("theirs"), null, "no time left from the turn before")
        verify(home.correspondenceRemainingMs("yours") > 0, "the other game keeps its time left")

        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest().request_id,
                        cached_games: {games: listedGames(), age_ms: 0}})
        compare(row(home, "theirs").is_my_turn, true, "and the cached list's replay keeps it too")
    }

    // A turn a board showed before the read was asked for is older than
    // the read: the read's own row is the one remembered.
    function test_aTurnSeenBeforeTheReadWasAskedForGivesWayToIt() {
        answer(signIn())
        app.openGame("theirs")
        benReplies()
        app.rereadAccountGames()
        var request = latestHomeRequest()
        var newer = listedGames()
        newer[1].is_my_turn = false
        answer(request, newer)

        var home = comeBack()
        compare(row(home, "theirs").is_my_turn, false, "the read outranks the older turn")
        compare(row(home, "theirs").fen, afterE4, "with the read's position")
        compare(row(home, "theirs").last_move, "e2e4")
    }

    // A game heard to finish before the first list landed: Lichess's list,
    // a moment behind, still has it. Home left it out, and so does the
    // next Home's first frame, and the cached list replayed after it.
    function test_aFinishHeardBeforeTheFirstListStaysOutOfTheReturn() {
        var request = signIn()
        endpoint.reply({type: "GameFinished", game_id: "yours", rated: false})
        answer(request)
        compare(gameIds(screen.item), ["theirs"], "Home leaves the finished game out")
        leave()

        var home = comeBack()
        compare(gameIds(home), ["theirs"], "and so does the first frame of the next")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest().request_id,
                        cached_games: {games: listedGames(), age_ms: 0}})
        compare(gameIds(home), ["theirs"])

        // Once a read no longer lists it, a later one that does is believed.
        answer(latestHomeRequest(), listedGames().slice(1))
        compare(gameIds(home), ["theirs"])
        leave()
        home = comeBack()
        answer(latestHomeRequest())
        compare(gameIds(home), ["yours", "theirs"])
        leave()
        compare(gameIds(comeBack()), ["yours", "theirs"])
    }

    // The same for a finish heard while only a cached list was kept.
    function test_aFinishHeardBeforeACachedListStaysOutOfTheReturn() {
        var request = signIn()
        endpoint.reply({type: "GameFinished", game_id: "theirs", rated: false})
        endpoint.reply({type: "HomeGamesCached", request_id: request.request_id,
                        cached_games: {games: listedGames(), age_ms: 0}})
        compare(gameIds(screen.item), ["yours"])
        leave()
        compare(gameIds(comeBack()), ["yours"])
    }

    // The return restores the games, and builds the first page's boards,
    // with the chosen colours, pieces and highlights already in place.
    function test_theReturnRestoresTheGamesInTheChosenLook() {
        app.darkMode = true
        app.boardTheme = "blue"
        app.pieceSet = "merida"
        app.highlightLastMove = false
        answer(signIn())
        var state = screen.item.readState
        verify(state && state.lastGames, "the games are remembered")
        leave()

        // Note the look the new Home has when it reads the remembered games.
        var looks = []
        var last = state.lastGames
        var watched = Object.assign({}, last)
        Object.defineProperty(watched, "games", {
            enumerable: true,
            get: function() {
                var home = screen.item
                if (home && home.hasOwnProperty("ongoingGames"))
                    looks.push([home.darkMode, home.boardTheme, home.pieceSet, home.highlightLastMove])
                return last.games
            }
        })
        state.lastGames = watched

        var home = comeBack()
        compare(gameIds(home), ["yours", "theirs"])
        verify(looks.length > 0, "the remembered games were read")
        compare(looks[0], [true, "blue", "merida", false])
        var board = findChild(home, "homeGameBoard")
        verify(board && board.drawn, "the first page's boards are built")
        compare(board.pieceSet, "merida")
        compare(board.boardTheme, "blue")
    }

    // A failed read that hands back the backend's cached list, as the first
    // list kept after a finish: the finished game stays out of the return.
    function test_aFinishHeardBeforeAFailedReadsCachedListStaysOutOfTheReturn() {
        var request = signIn()
        endpoint.reply({type: "GameFinished", game_id: "theirs", rated: false})
        endpoint.reply({type: "HomeLoadFailed", request_id: request.request_id, wifi_connected: true,
                        lichess_answered: true, message: "Lichess is busy",
                        cached_games: {games: listedGames(), age_ms: 0}})
        leave()
        compare(gameIds(comeBack()), ["yours"])
    }

    // The read asked for after a move already has the reply the board
    // showed while it was out: the same turn and position, the placement
    // alone as the backend lists it. The read's row is kept whole, its time
    // left with it.
    function test_aReadThatHasTheTurnSeenKeepsItsTimeLeft() {
        answer(signIn())
        app.openGame("theirs")
        app.rereadAccountGames()
        var request = latestHomeRequest()
        benReplies()
        var newer = listedGames()
        newer[1] = Object.assign({}, newer[1], {is_my_turn: true, fen: afterE5.split(" ")[0], last_move: "e7e5",
                                                correspondence_seconds_left: 5000})
        answer(request, newer)

        var home = comeBack()
        var shown = row(home, "theirs")
        compare(shown.is_my_turn, true)
        compare(shown.fen, afterE5.split(" ")[0])
        compare(shown.correspondence_seconds_left, 5000, "the read's row is kept")
        verify(home.correspondenceRemainingMs("theirs") > 0, "with its time left")
    }
}

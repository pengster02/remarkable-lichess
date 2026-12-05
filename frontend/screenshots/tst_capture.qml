import QtQuick 2.5
import QtTest 1.2
import "SampleGame.js" as Sample

// Offscreen screenshot harness. Drives the real main.qml through the stub
// AppLoad endpoint and saves one PNG per screen/state at the Paper Pro Move's
// 954x1696 portrait canvas. Not part of the regular test suite: run it with
// scripts/ui-screenshots.sh, which writes into ui-screenshots/ (gitignored).
TestCase {
    id: testCase
    name: "CaptureScreens"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"
    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    function boot(dark) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
    }

    function signIn() {
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
    }

    function settle() {
        wait(60)
    }

    function shot(name) {
        settle()
        var image = grabImage(app)
        image.save(outDir + "/" + name + ".png")
    }

    function lastRequest(type) {
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i) {
            if (endpoint.sentMessages[i].type === type) return endpoint.sentMessages[i]
        }
        return null
    }

    function fillHome() {
        var home = screen.item
        var request = home.homeRequestId
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [
                            {game_id: "g1", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
                             speed: "rapid", clock_seconds_left: 462, clock_running: true, color: "white",
                             fen: "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R", last_move: "a7a6"},
                            {game_id: "g2", opponent_name: "Stockfish level 3", is_my_turn: false,
                             speed: "classical", color: "black", last_move: "b1c3",
                             fen: "rnbqkb1r/pppp1ppp/4pn2/8/2PP4/2N5/PP2PPPP/R1BQKBNR"},
                            {game_id: "g3", opponent_name: "corr_player", opponent_rating: 1890, is_my_turn: true,
                             correspondence_seconds_left: 86400 * 2 + 3600, speed: "correspondence", color: "white",
                             fen: "8/5pk1/6p1/3R4/8/6P1/5PK1/3r4", last_move: "d8d1"}
                        ]})
        endpoint.reply({type: "HomeRatings", request_id: request,
                        ratings: [{speed: "bullet", rating: 2104}, {speed: "blitz", rating: 2220},
                                  {speed: "rapid", rating: 2284}, {speed: "classical", rating: 2150},
                                  {speed: "correspondence", rating: 1990}]})
    }

    function liveBoardState(extra) {
        var ply = Sample.fens.length - 1
        var state = {
            type: "BoardState", game_id: "live1", rated: true, position_id: 40,
            game_stream_connected: true, fen: Sample.fens[ply], turn: "white",
            white_time_ms: 412000, black_time_ms: 377000,
            legal_moves: Sample.finalLegal,
            last_move: [Sample.ucis[ply - 1].slice(0, 2), Sample.ucis[ply - 1].slice(2, 4)],
            your_color: "white", in_check: false,
            draw_offered_by_opponent: false, takeback_offered_by_opponent: false,
            draw_offered_by_you: false, takeback_offered_by_you: false,
            can_abort: false, can_berserk: false, can_offer_draw: true,
            can_offer_takeback: true, can_give_time: false,
            move_history: Sample.sans, position_history: Sample.fens,
            captured_by_white: ["bP", "bP"], captured_by_black: ["wP", "wP"],
            your_player: {id: "beezy93", name: "beezy93", title: null, rating: 2284, provisional: false},
            opponent_player: {id: "magnusfan", name: "MagnusFan", title: "FM", rating: 2241, provisional: false},
            game_description: "Rated Rapid 10+5", first_move_time_ms: null,
            main_clock_paused: false, initial_clock_ms: 600000
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function openLive(extra) {
        app.openGame("live1")
        endpoint.reply(liveBoardState(extra))
        return screen.item
    }

    function historyGames() {
        var now = 1785000000000
        return [
            {game_id: "h1", opponent_name: "MagnusFan", opponent_rating: 2241, your_color: "white",
             result: "win", termination: "Checkmate", rating_diff: 7, rated: true, speed: "blitz",
             clock_initial_seconds: 180, clock_increment_seconds: 2,
             opening_name: "Ruy Lopez: Closed", created_at_ms: now - 3600000, review_supported: true},
            {game_id: "h2", opponent_name: "Stockfish level 3", your_color: "black",
             result: "loss", termination: "Resignation", rated: false, speed: "rapid",
             clock_initial_seconds: 600, clock_increment_seconds: 5,
             opening_name: "Sicilian Defense: Najdorf", created_at_ms: now - 86400000, review_supported: true},
            {game_id: "h3", opponent_name: "a_very_long_username_indeed", opponent_rating: 1988, your_color: "white",
             result: "draw", termination: "Stalemate", rating_diff: -1, rated: true, speed: "classical",
             clock_initial_seconds: 1800, clock_increment_seconds: 0,
             opening_name: "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation",
             created_at_ms: now - 86400000 * 3, review_supported: true,
             your_analysis: {inaccuracy: 2, mistake: 1, blunder: 0, acpl: 31}},
            {game_id: "h4", opponent_name: "zh_lover", opponent_rating: 2010, your_color: "black",
             result: "win", termination: "Time forfeit", rating_diff: 6, rated: true, speed: "bullet",
             clock_initial_seconds: 30, clock_increment_seconds: 0,
             variant: "crazyhouse", review_supported: false, created_at_ms: now - 86400000 * 9}
        ]
    }

    function openHistory() {
        app.navigateTo("GameHistoryScreen.qml")
        var request = lastRequest("RequestGameHistory")
        if (request) endpoint.reply({type: "GameHistory", request_id: request.request_id, games: historyGames()})
        return screen.item
    }

    function openReview() {
        var history = openHistory()
        history.selectGameForReview(historyGames()[0])
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", game_id: "h1", request_id: request.request_id,
                        moves: Sample.sans, fens: Sample.fens,
                        clock_ms: Sample.sans.map(function(_, i) { return 300000 - i * 4100 })})
        return screen.item
    }

    function test_00_startup() {
        boot(false)
        shot("00-startup")
    }

    function test_01_login() {
        boot(false)
        endpoint.reply({type: "AuthenticationRequired"})
        shot("01-login")
    }

    function test_02_home() {
        boot(false)
        signIn()
        fillHome()
        shot("02-home")
    }

    function test_03_home_dark() {
        boot(true)
        signIn()
        fillHome()
        shot("03-home-dark")
    }

    function test_04_seek() {
        boot(false)
        signIn()
        app.navigateTo("SeekScreen.qml")
        shot("04-seek")
    }

    function test_05_live() {
        boot(false)
        signIn()
        openLive()
        shot("05-live")
    }

    function test_06_live_dark() {
        boot(true)
        signIn()
        openLive()
        shot("06-live-dark")
    }

    function test_07_live_actions() {
        boot(false)
        signIn()
        var board = openLive({draw_offered_by_opponent: true})
        board.showGameActions = true
        shot("07-live-actions")
    }

    function test_08_live_moves() {
        boot(false)
        signIn()
        var board = openLive()
        board.showMoves = true
        shot("08-live-moves")
    }

    function test_09_history() {
        boot(false)
        signIn()
        openHistory()
        shot("09-history")
    }

    function test_10_review() {
        boot(false)
        signIn()
        openReview()
        shot("10-review")
    }

    function test_11_review_dark() {
        boot(true)
        signIn()
        openReview()
        shot("11-review-dark")
    }

    function test_12_settings() {
        boot(false)
        signIn()
        app.navigateTo("SettingsScreen.qml")
        shot("12-settings")
    }

    function test_13_settings_dark() {
        boot(true)
        signIn()
        app.navigateTo("SettingsScreen.qml")
        shot("13-settings-dark")
    }
}

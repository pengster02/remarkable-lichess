import QtQuick 2.5
import QtTest 1.2

// Home-screen states for scripts/ui-screenshots.sh. Same boot/shot helpers as
// tst_capture.qml; every PNG is prefixed "home-" and rendered in light and dark.
TestCase {
    id: testCase
    name: "CaptureHome"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"

    function boot(dark, username) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
        endpoint.reply({type: "TokenVerified", username: username || "beezy93"})
        return screen.item
    }

    function shot(name) {
        wait(60)
        grabImage(app).save(outDir + "/" + name + ".png")
    }

    function both(name, setup, username) {
        boot(false, username)
        setup(screen.item)
        shot("home-" + name)
        boot(true, username)
        setup(screen.item)
        shot("home-" + name + "-dark")
    }

    // Positions as nowPlaying sends them: placement field only, the account's
    // side, and the last move's squares.
    readonly property var positions: ({
        ruyLopez: "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R",
        queensGambit: "rnbqkb1r/pppp1ppp/4pn2/8/2PP4/2N5/PP2PPPP/R1BQKBNR",
        sicilian: "rnbqkb1r/pp2pppp/3p1n2/8/3NP3/2N5/PPP2PPP/R1BQKB1R",
        rookEnding: "8/5pk1/6p1/3R4/8/6P1/5PK1/3r4",
        italian: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R"
    })

    function games() {
        return [
            {game_id: "g1", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
             correspondence_seconds_left: 86400 * 2 + 3600, speed: "correspondence",
             fen: positions.ruyLopez, color: "white", last_move: "a7a6"},
            {game_id: "g2", opponent_name: "corr_player", opponent_rating: 1890, is_my_turn: true,
             speed: "rapid", clock_seconds_left: 462, clock_running: true,
             fen: positions.queensGambit, color: "black", last_move: "b1c3"},
            {game_id: "g3", opponent_name: "Stockfish level 3", is_my_turn: false, speed: "classical",
             fen: positions.sicilian, color: "white", last_move: "b1c3"},
            {game_id: "g4", opponent_name: "a_very_long_username_x", opponent_rating: 1720, is_my_turn: false,
             variant: "fromPosition", speed: "correspondence",
             fen: positions.rookEnding, color: "black", last_move: "d8d1"},
            {game_id: "g5", opponent_name: "zh_lover", opponent_rating: 2010, is_my_turn: true,
             variant: "atomic", board_supported: false, speed: "blitz",
             fen: positions.italian, color: "white", last_move: "b8c6"}
        ]
    }

    function ratings() {
        return [{speed: "bullet", rating: 2104}, {speed: "blitz", rating: 2220},
                {speed: "rapid", rating: 2284}, {speed: "classical", rating: 2150, provisional: true},
                {speed: "correspondence", rating: 1990}]
    }

    function homeState(home, ongoing) {
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, wifi_connected: true,
                        ongoing_games: ongoing})
    }

    function homeRatings(home) {
        endpoint.reply({type: "HomeRatings", request_id: home.homeRequestId, ratings: ratings()})
    }

    function challenges() {
        return [
            {id: "c1", challenger: "EndgameStudy", challenger_title: "FM", challenger_rating: 2214,
             your_color: "black", rules: ["noAbort"], time_control: "correspondence", days_per_turn: 3,
             variant: "standard", rated: true, board_supported: true},
            {id: "c2", challenger: "FastPlayer", challenger_rating: 1500, challenger_provisional: true,
             your_color: "random", time_control: "clock", limit_seconds: 60, increment_seconds: 0,
             variant: "standard", rated: true, board_supported: false,
             board_unavailable_reason: "Lichess allows Blitz or slower for invitations played on the tablet."},
            {id: "c3", challenger: "Composer", challenger_rating: 1890, your_color: "black",
             variant: "fromPosition", initial_placement: "r3k2r/ppp2ppp/2n5/3qp3/3P4/2N2N2/PPP2PPP/R2QK2R",
             time_control: "correspondence", days_per_turn: 2, rated: false, board_supported: true}
        ]
    }

    function test_00_games() {
        both("00-games", function(home) {
            homeState(home, games().slice(0, 4))
            homeRatings(home)
        })
    }

    function test_01_unsupported() {
        both("01-unsupported", function(home) {
            homeState(home, games())
            homeRatings(home)
        })
    }

    function test_02_empty() {
        both("02-empty", function(home) {
            homeState(home, [])
            homeRatings(home)
        })
    }

    function test_03_challenges() {
        both("03-challenges", function(home) {
            homeState(home, games().slice(0, 2))
            homeRatings(home)
            endpoint.reply({type: "PendingChallenges", challenges: challenges()})
        })
    }

    function test_04_loading() {
        both("04-loading", function(home) {})
    }

    function test_05_offline() {
        both("05-offline", function(home) {
            endpoint.reply({type: "HomeLoadFailed", request_id: home.homeRequestId, wifi_connected: false,
                            message: "Wi-Fi is disconnected. Check your connection and retry."})
        })
    }

    function test_06_offline_cached() {
        both("06-offline-cached", function(home) {
            endpoint.reply({type: "HomeLoadFailed", request_id: home.homeRequestId, wifi_connected: false,
                            message: "Wi-Fi is disconnected. Check your connection and retry.",
                            cached_games: {games: games().slice(0, 3), age_ms: 60000}})
        })
    }

    function test_07_many() {
        both("07-many", function(home) {
            var many = []
            var boards = games()
            for (var i = 1; i <= 14; ++i) {
                var board = boards[i % boards.length]
                many.push({game_id: "m" + i, opponent_name: "Opponent " + i, opponent_rating: 1500 + i * 13,
                           is_my_turn: i % 3 !== 0, speed: "correspondence",
                           correspondence_seconds_left: i % 3 !== 0 ? 3600 * i * 5 : undefined,
                           fen: board.fen, color: board.color, last_move: board.last_move})
            }
            homeState(home, many)
            homeRatings(home)
        }, "twenty_char_username")
    }

    function test_08_notices() {
        both("08-notices", function(home) {
            homeState(home, games().slice(0, 2))
            endpoint.reply({type: "HomeRatings", request_id: home.homeRequestId, ratings: ratings().slice(0, 2),
                            message: "Lichess ratings are temporarily unavailable. Retrying automatically.",
                            retry_after_ms: 600000})
            endpoint.reply({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
            endpoint.reply({type: "ErrorMsg", message: "Challenge expired"})
        })
    }

    // Lichess's full playing list, with games on your move it left out.
    function test_09_unlisted() {
        both("09-unlisted", function(home) {
            var full = []
            var boards = games()
            for (var i = 1; i <= 50; ++i) {
                var board = boards[i % boards.length]
                full.push({game_id: "u" + i, opponent_name: "Opponent " + i, opponent_rating: 1500 + i * 7,
                           is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 3600 * i,
                           fen: board.fen, color: board.color, last_move: board.last_move})
            }
            endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: full,
                            more_on_lichess: true, unlisted_my_turn: 3})
            homeRatings(home)
        })
    }

    // The larger Paper Pro canvas, to check the header, grid and rows scale.
    function test_10_paper_pro() {
        width = 1620
        height = 2160
        boot(false)
        var home = screen.item
        homeState(home, games())
        homeRatings(home)
        endpoint.reply({type: "PendingChallenges", challenges: challenges().slice(0, 1)})
        shot("home-10-paper-pro")
        width = 954
        height = 1696
    }

    // Challenges the account sent, under one it was sent, and a withdrawal.
    function test_11_sent() {
        both("11-sent", function(home) {
            homeState(home, games().slice(0, 1))
            homeRatings(home)
            endpoint.reply({type: "PendingChallenges", challenges: challenges().slice(0, 1), outgoing: [
                {id: "s1", opponent: "EndgameStudy", opponent_rating: 1950, your_color: "white",
                 time_control: "correspondence", days_per_turn: 3, variant: "standard", rated: true},
                {id: "s2", opponent: "AnExceptionallyLongUsername", opponent_title: "GM", opponent_rating: 2650,
                 opponent_provisional: true, your_color: "random", time_control: "correspondence",
                 days_per_turn: 14, variant: "fromPosition", rated: false,
                 initial_placement: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR"},
                {id: "s3", open: true, your_color: "random", time_control: "clock", limit_seconds: 300,
                 increment_seconds: 3, variant: "standard", rated: false}]})
            home.submitChallengeAction("withdraw", "s1")
        })
    }

    function test_09_accepting() {
        both("09-accepting", function(home) {
            homeState(home, games().slice(0, 1))
            homeRatings(home)
            endpoint.reply({type: "PendingChallenges", challenges: challenges().slice(0, 1)})
            home.submitChallengeAction("accept", "c1")
        })
    }
}

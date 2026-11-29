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

    function games() {
        return [
            {game_id: "g1", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
             correspondence_seconds_left: 86400 * 2 + 3600},
            {game_id: "g2", opponent_name: "corr_player", opponent_rating: 1890, is_my_turn: true},
            {game_id: "g3", opponent_name: "Stockfish level 3", is_my_turn: false},
            {game_id: "g4", opponent_name: "a_very_long_username_x", opponent_rating: 1720, is_my_turn: false,
             variant: "fromPosition"},
            {game_id: "g5", opponent_name: "zh_lover", opponent_rating: 2010, is_my_turn: true,
             variant: "atomic", board_supported: false}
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
            {id: "c1", challenger: "EndgameStudy", time_control: "correspondence", days_per_turn: 3,
             variant: "standard", rated: true, board_supported: true},
            {id: "c2", challenger: "FastPlayer", time_control: "clock", limit_seconds: 60, increment_seconds: 0,
             variant: "standard", rated: true, board_supported: false,
             board_unavailable_reason: "Lichess allows Blitz or slower for invitations played on the tablet."}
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
            for (var i = 1; i <= 14; ++i) {
                many.push({game_id: "m" + i, opponent_name: "Opponent " + i, opponent_rating: 1500 + i * 13,
                           is_my_turn: i % 3 !== 0,
                           correspondence_seconds_left: i % 3 !== 0 ? 3600 * i * 5 : undefined})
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

    function test_09_accepting() {
        both("09-accepting", function(home) {
            homeState(home, games().slice(0, 1))
            homeRatings(home)
            endpoint.reply({type: "PendingChallenges", challenges: challenges().slice(0, 1)})
            home.submitChallengeAction("accept", "c1")
        })
    }
}

import QtQuick 2.5
import QtTest 1.2

// Game history captures: every archive state and the PGN export dialog, in
// light and dark. Run through scripts/ui-screenshots.sh (filter with
// "CaptureHistory::" to render only these); PNGs are prefixed "history-".
TestCase {
    id: testCase
    name: "CaptureHistory"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"

    function boot(dark) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
    }

    function shot(name) {
        wait(60)
        var image = grabImage(app)
        image.save(outDir + "/history-" + name + ".png")
    }

    function lastRequest(type) {
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i) {
            if (endpoint.sentMessages[i].type === type) return endpoint.sentMessages[i]
        }
        return null
    }

    // Relative to the capture run so the compact dates read naturally.
    function games(count) {
        var now = Date.now()
        var hour = 3600000
        var day = 24 * hour
        var base = [
            {game_id: "h1", opponent_name: "MagnusFan", opponent_rating: 2241, your_color: "white",
             result: "win", termination: "Checkmate", rating_diff: 7, rated: true, speed: "blitz",
             clock_initial_seconds: 180, clock_increment_seconds: 2,
             opening_name: "Ruy Lopez: Closed", created_at_ms: now - 2 * hour, review_supported: true,
             your_analysis: {accuracy: 91, blunders: 0, mistakes: 1}},
            {game_id: "h2", opponent_name: "Stockfish level 3", your_color: "black",
             result: "loss", termination: "Resignation", rated: false, speed: "rapid",
             clock_initial_seconds: 600, clock_increment_seconds: 5,
             opening_name: "Sicilian Defense: Najdorf Variation", created_at_ms: now - 26 * hour,
             review_supported: true},
            {game_id: "h3", opponent_name: "a_very_long_username_indeed", opponent_rating: 1988, your_color: "white",
             result: "draw", termination: "Stalemate", rating_diff: -1, rated: true, speed: "classical",
             clock_initial_seconds: 1800, clock_increment_seconds: 20,
             opening_name: "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation",
             created_at_ms: now - 3 * day, review_supported: true},
            {game_id: "h4", opponent_name: "zh_lover", opponent_rating: 2010, your_color: "black",
             result: "win", termination: "Time forfeit", rating_diff: 6, rated: true, speed: "bullet",
             clock_initial_seconds: 60, clock_increment_seconds: 0,
             variant: "crazyhouse", review_supported: false, created_at_ms: now - 9 * day},
            {game_id: "h5", opponent_name: "corr_player", opponent_rating: 1890, your_color: "white",
             result: "loss", termination: "Time forfeit", rating_diff: -12, rated: true,
             speed: "correspondence", days_per_turn: 3, opening_name: "French Defense: Winawer Variation",
             created_at_ms: now - 40 * day, review_supported: true},
            {game_id: "h6", opponent_name: "Owl", your_color: "black", result: "aborted",
             termination: "Aborted", rated: true, speed: "blitz", clock_initial_seconds: 300,
             clock_increment_seconds: 0, created_at_ms: now - 41 * day, review_supported: true},
            {game_id: "h7", opponent_name: "kingwalker", opponent_rating: 2302, your_color: "white",
             result: "win", termination: "Resignation", rating_diff: 0, rated: true, speed: "rapid",
             clock_initial_seconds: 900, clock_increment_seconds: 10,
             variant: "chess960", created_at_ms: now - 400 * day, review_supported: true}
        ]
        var result = []
        for (var i = 0; i < count; i++) {
            var game = Object.assign({}, base[i % base.length])
            game.game_id = "g" + i
            if (i >= base.length) game.created_at_ms -= i * day
            result.push(game)
        }
        return result
    }

    function openHistory(reply) {
        app.navigateTo("GameHistoryScreen.qml")
        var history = screen.item
        if (reply) endpoint.reply(Object.assign({request_id: history.pendingHistoryRequest}, reply))
        return history
    }

    function fullHistory(dark) {
        boot(dark)
        var history = openHistory({type: "GameHistory", games: games(16), next_cursor: {until_ms: 1765526400001}})
        var pager = findChild(history, "historyList")
        verify(waitForRendering(pager))
        tryVerify(function() { return pager.pageCount > 1 })
        return history
    }

    function test_01_page1() {
        fullHistory(false)
        shot("01-page1")
    }

    function test_02_page1_dark() {
        fullHistory(true)
        shot("02-page1-dark")
    }

    function test_03_page2() {
        var history = fullHistory(false)
        findChild(history, "historyList").pageDown()
        shot("03-page2")
    }

    function test_04_last_page_older() {
        var history = fullHistory(false)
        var pager = findChild(history, "historyList")
        for (var page = 1; page < pager.pageCount; page++) pager.pageDown()
        shot("04-last-page")
    }

    function test_05_last_page_older_dark() {
        var history = fullHistory(true)
        var pager = findChild(history, "historyList")
        for (var page = 1; page < pager.pageCount; page++) pager.pageDown()
        shot("05-last-page-dark")
    }

    function test_06_filters() {
        var history = fullHistory(false)
        history.openFilters()
        history.draftRated = "rated"
        history.draftSpeed = "blitz"
        shot("06-filters")
    }

    function test_07_filters_dark() {
        var history = fullHistory(true)
        history.openFilters()
        history.draftColor = "white"
        shot("07-filters-dark")
    }

    function test_08_filtered() {
        boot(false)
        var history = openHistory({type: "GameHistory", games: games(16)})
        history.openFilters()
        history.draftRated = "rated"
        history.draftSpeed = "blitz"
        history.draftColor = "white"
        history.applyFilters()
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                        games: games(3).map(function(game) {
                            return Object.assign(game, {speed: "blitz", rated: true, your_color: "white"})
                        })})
        shot("08-filtered")
    }

    function test_09_empty() {
        boot(false)
        openHistory({type: "GameHistory", games: []})
        shot("09-empty")
    }

    function filteredEmpty(dark) {
        boot(dark)
        var history = openHistory({type: "GameHistory", games: games(4)})
        history.openFilters()
        history.draftSpeed = "ultraBullet"
        history.draftColor = "black"
        history.applyFilters()
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: []})
    }

    function test_10_filtered_empty() {
        filteredEmpty(false)
        shot("10-filtered-empty")
    }

    function test_10b_filtered_empty_dark() {
        filteredEmpty(true)
        shot("10b-filtered-empty-dark")
    }

    function test_11_loading() {
        boot(false)
        openHistory(null)
        shot("11-loading")
    }

    function test_12_error() {
        boot(false)
        openHistory({type: "GameHistoryFailed", message: "Lichess could not load game history."})
        shot("12-error")
    }

    function test_13_error_cooldown_dark() {
        boot(true)
        openHistory({type: "GameHistoryFailed", message: "Lichess limited game history requests.",
                     retry_after_ms: 600000})
        shot("13-error-cooldown-dark")
    }

    function test_14_older_error() {
        var history = fullHistory(false)
        var pager = findChild(history, "historyList")
        for (var page = 1; page < pager.pageCount; page++) pager.pageDown()
        history.loadOlderGames()
        endpoint.reply({type: "GameHistoryFailed", request_id: history.pendingHistoryRequest,
                        message: "Lichess could not load older games."})
        shot("14-older-error")
    }

    function test_15_unavailable_notice() {
        boot(false)
        openHistory({type: "GameHistory", games: games(3), has_unavailable_games: true})
        shot("15-unavailable")
    }

    function reviewFallback(dark) {
        var history = fullHistory(dark)
        history.selectGameForReview(history.games[0])
        var request = lastRequest("RequestGameMoves")
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        pgn_fallback: true, message: "Could not replay this game. Try again or export its PGN."})
    }

    function test_16_review_failed_fallback() {
        reviewFallback(false)
        shot("16-review-fallback")
    }

    function test_16b_review_failed_fallback_dark() {
        reviewFallback(true)
        shot("16b-review-fallback-dark")
    }

    function test_17_opening_review() {
        var history = fullHistory(false)
        var card = findChild(history, "historyGameRow")
        mouseClick(card, card.width / 2, card.height / 2)
        verify(history.openingReview)
        shot("17-opening")
    }

    // Sparse and unusual rows: no side, neutral winner, first-move timeout,
    // no rating, casual, longest names and speed labels, no date, sub-minute
    // clocks, and an older backend without time-control terms.
    function edgeRows() {
        var now = Date.now()
        return [
            {game_id: "e1", opponent_name: "WWWWWWWWWWWWWWWWWWWW", opponent_rating: 2999, your_color: "black",
             result: "loss", termination: "Checkmate", rating_diff: -25, rated: true, speed: "correspondence",
             days_per_turn: 14, variant: "kingOfTheHill",
             opening_name: "Sicilian Defense: Najdorf Variation, English Attack, Anti-English",
             created_at_ms: now - 50 * 60000},
            {game_id: "e2", opponent_name: "Anonymous", result: "white", termination: "Resignation",
             speed: "blitz", created_at_ms: now - 20000},
            {game_id: "e3", opponent_name: "late_starter", opponent_rating: 1500, your_color: "white",
             result: "noStart", termination: "noStart", rated: true, speed: "rapid",
             clock_initial_seconds: 600, clock_increment_seconds: 0},
            {game_id: "e4", opponent_name: "friend", your_color: "white", result: "draw",
             termination: "Draw", rated: false, speed: "ultraBullet", clock_initial_seconds: 15,
             clock_increment_seconds: 0, opening_name: "Bongcloud Attack", created_at_ms: now - 6 * 86400000},
            {game_id: "e5", opponent_name: "a_very_long_username", opponent_rating: 1712, your_color: "black",
             result: "win", termination: "Time forfeit", rating_diff: 13, rated: true, speed: "bullet",
             clock_initial_seconds: 30, clock_increment_seconds: 0, created_at_ms: now - 30 * 3600000},
            {game_id: "e6", your_color: "white", result: "loss", termination: "Resignation", rating_diff: -6,
             rated: true, speed: "classical", clock_initial_seconds: 90, clock_increment_seconds: 30,
             opening_name: "Queen's Gambit Declined: Semi-Tarrasch Defense, Pillsbury Variation",
             created_at_ms: now - 4 * 86400000}
        ]
    }

    function test_18_edge_rows() {
        boot(false)
        openHistory({type: "GameHistory", games: edgeRows()})
        shot("18-edge-rows")
    }

    function test_18b_edge_rows_dark() {
        boot(true)
        openHistory({type: "GameHistory", games: edgeRows()})
        shot("18b-edge-rows-dark")
    }

    function test_20_pgn_ready() {
        fullHistory(false)
        app.openPgnExport("g3", false)
        shot("20-pgn-ready")
    }

    function test_21_pgn_saving() {
        fullHistory(false)
        app.openPgnExport("g3", true)
        shot("21-pgn-saving")
    }

    function test_22_pgn_saved() {
        fullHistory(false)
        app.openPgnExport("g3", true)
        endpoint.reply({type: "PgnExported", request_id: lastRequest("RequestPgnExport").request_id,
                        game_id: "g3", path: "/home/root/.local/share/remarkable-lichess/exports/g3.pgn"})
        shot("22-pgn-saved")
    }

    function test_23_pgn_saved_dark() {
        fullHistory(true)
        app.openPgnExport("g3", true)
        endpoint.reply({type: "PgnExported", request_id: lastRequest("RequestPgnExport").request_id,
                        game_id: "g3", path: "/home/root/.local/share/remarkable-lichess/exports/g3.pgn"})
        shot("23-pgn-saved-dark")
    }

    function test_24_pgn_failed() {
        fullHistory(false)
        app.openPgnExport("g3", true)
        endpoint.reply({type: "PgnExportFailed", request_id: lastRequest("RequestPgnExport").request_id,
                        game_id: "g3", message: "Could not save the PGN file."})
        shot("24-pgn-failed")
    }

    function test_25_pgn_paused() {
        fullHistory(false)
        app.openPgnExport("g3", true)
        endpoint.reply({type: "PgnExportFailed", request_id: lastRequest("RequestPgnExport").request_id,
                        game_id: "g3", message: "Lichess limited PGN export requests.", retry_after_ms: 600000})
        shot("25-pgn-paused")
    }
}

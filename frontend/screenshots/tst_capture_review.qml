import QtQuick 2.5
import QtTest 1.2
import "SampleGame.js" as Sample

// Review and analysis states for the offscreen screenshot harness (see
// tst_capture.qml for the shared approach). Run with scripts/ui-screenshots.sh;
// PNGs are prefixed "review-".
TestCase {
    id: testCase
    name: "CaptureReview"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"

    // 7...O-O and 8.c3 as an alternative to the game's 7...d6, plus 7...Bb7.
    readonly property string castledFen: "r1bq1rk1/2ppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w - - 2 8"
    readonly property string c3Fen: "r1bq1rk1/2ppbppp/p1n2n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 b - - 0 8"
    readonly property string bishopFen: "r2qk2r/1bppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w kq - 2 8"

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
        wait(250)
        var image = grabImage(app)
        image.save(outDir + "/review-" + name + ".png")
    }

    function lastRequest(type) {
        for (var i = endpoint.sentMessages.length - 1; i >= 0; --i) {
            if (endpoint.sentMessages[i].type === type) return endpoint.sentMessages[i]
        }
        return null
    }

    function analysis() {
        var evals = [18, 25, 20, 31, 24, 28, 26, 30, 22, 27, 25, 60, 55, 58, 52, 50, 48, 120,
                     115, 118, 70, 78, 74, 80, 76, 190, 185, 196]
        var entries = evals.map(function(cp) { return {eval_cp: cp} })
        entries[11] = {eval_cp: 60, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. d6 was best.",
                       best: "d7d6"}
        entries[17] = {eval_cp: 120, judgment: "Mistake", judgment_comment: "Mistake. Bb7 was best.",
                       best: "c8b7"}
        entries[20] = {eval_cp: 70, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. Nbd2 was best.",
                       best: "b1d2"}
        entries[25] = {eval_cp: 190, judgment: "Blunder", judgment_comment: "Blunder. b4 was best.",
                       best: "b5b4"}
        return entries
    }

    function openReview(options) {
        options = options || {}
        app.navigateTo("GameHistoryScreen.qml")
        var game = {game_id: "h1", opponent_name: "MagnusFan", opponent_rating: 2241, your_color: "white",
                    result: "win", termination: "Checkmate", rating_diff: 7, rated: true, speed: "blitz",
                    opening_name: "Ruy Lopez: Closed", created_at_ms: 1785000000000 - 3600000,
                    review_supported: true,
                    your_analysis: options.analysis === false ? null
                        : {accuracy: 91, inaccuracies: 1, mistakes: 0, blunders: 0, acpl: 18}}
        var history = lastRequest("RequestGameHistory")
        if (history) endpoint.reply({type: "GameHistory", request_id: history.request_id, games: [game]})
        screen.item.selectGameForReview(game)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", game_id: "h1", request_id: request.request_id,
                        moves: Sample.sans, fens: Sample.fens,
                        clock_ms: options.clocks === false ? []
                            : Sample.sans.map(function(_, i) { return 300000 - i * 4100 }),
                        analysis: options.analysis === false ? [] : analysis()})
        var review = screen.item
        if (options.index !== undefined) review.currentIndex = options.index
        return review
    }

    function loadCloud(review, bestLine, bestMove) {
        review.requestCloudEvaluation()
        var cloud = lastRequest("RequestCloudEvaluation")
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 38, knodes: 42100, eval_cp: 112, mate_in: null,
                                     best_line: bestLine, best_move: bestMove}})
    }

    function explorePosition(review, fen, legal) {
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: fen, legal_moves: legal,
                        in_check: false, status: "playing"})
    }

    function exploreMove(review, from, to, san, fen, legal) {
        verify(review.requestExplorationMove(from, to))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: review.exploreFen, fen: fen, san: san, legal_moves: legal,
                        in_check: false, status: "playing"})
    }

    function enterExplore(review) {
        review.currentIndex = 13
        review.beginExploration()
        explorePosition(review, Sample.fens[13], [{from: "e8", to: "g8"}, {from: "c8", to: "b7"}])
        exploreMove(review, "e8", "g8", "O-O", castledFen, [{from: "c2", to: "c3"}])
        exploreMove(review, "c2", "c3", "c3", c3Fen, [{from: "d7", to: "d6"}])
    }

    function test_01_start() {
        boot(false)
        openReview()
        shot("01-start")
    }

    function test_02_mid_judgment() {
        boot(false)
        openReview({index: 18})
        shot("02-mid-judgment")
    }

    function test_03_end() {
        boot(false)
        openReview({index: Sample.fens.length - 1})
        shot("03-end")
    }

    function test_04_cloud() {
        boot(false)
        var review = openReview({index: 26})
        loadCloud(review, ["Bxf6", "Bxf6", "Nd5", "Bd8", "a3", "c5", "axb4", "cxb4"], "g5f6")
        shot("04-cloud")
    }

    function test_05_cloud_line() {
        boot(false)
        var review = openReview({index: 26})
        loadCloud(review, ["Bxf6", "Bxf6", "Nd5", "Bd8", "a3", "c5", "axb4", "cxb4", "Qd3", "Nb6"], "g5f6")
        review.showCloudLine = true
        shot("05-cloud-line")
    }

    function test_06_opening_explorer() {
        boot(false)
        var review = openReview({index: 6})
        review.showOpeningExplorer = true
        review.requestOpeningStatistics()
        var request = lastRequest("RequestOpeningExplorer")
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 412883, draws: 361220, black: 251007,
                               opening: {eco: "C70", name: "Ruy Lopez: Morphy Defense"},
                               moves: [
                                   {uci: "b5a4", san: "Ba4", white: 352100, draws: 310544, black: 214400},
                                   {uci: "b5c6", san: "Bxc6", white: 51203, draws: 44012, black: 31544},
                                   {uci: "b5c4", san: "Bc4", white: 6012, draws: 4810, black: 3900},
                                   {uci: "b5e2", san: "Be2", white: 1540, draws: 1202, black: 900},
                                   {uci: "e1g1", san: "O-O", white: 7, draws: 2, black: 1}
                               ]}})
        shot("06-opening-explorer")
    }

    function test_07_explore() {
        boot(false)
        var review = openReview()
        enterExplore(review)
        review.selectedSquare = "d7"
        shot("07-explore")
    }

    function test_08_variations() {
        boot(false)
        var review = openReview()
        enterExplore(review)
        review.exploreLineStart()
        explorePosition(review, Sample.fens[13], [{from: "e8", to: "g8"}, {from: "c8", to: "b7"}])
        exploreMove(review, "c8", "b7", "Bb7", bishopFen, [])
        review.showVariations = true
        shot("08-variations")
    }

    function test_09_menu() {
        boot(false)
        var review = openReview({index: 18})
        review.showReviewOptions = true
        shot("09-menu")
    }

    function test_10_untimed_unanalysed() {
        boot(false)
        openReview({index: 9, clocks: false, analysis: false})
        shot("10-untimed")
    }

    function test_11_dark_mid() {
        boot(true)
        openReview({index: 26})
        shot("11-dark-mid")
    }

    function test_12_dark_cloud() {
        boot(true)
        var review = openReview({index: 26})
        loadCloud(review, ["Bxf6", "Bxf6", "Nd5", "Bd8", "a3", "c5"], "g5f6")
        shot("12-dark-cloud")
    }

    function test_13_dark_explore() {
        boot(true)
        var review = openReview()
        enterExplore(review)
        shot("13-dark-explore")
    }

    function test_14_dark_explorer() {
        boot(true)
        var review = openReview({index: 6})
        review.showOpeningExplorer = true
        review.requestOpeningStatistics()
        var request = lastRequest("RequestOpeningExplorer")
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 412883, draws: 361220, black: 251007,
                               opening: {eco: "C70", name: "Ruy Lopez: Morphy Defense"},
                               moves: [
                                   {uci: "b5a4", san: "Ba4", white: 352100, draws: 310544, black: 214400},
                                   {uci: "b5c6", san: "Bxc6", white: 51203, draws: 44012, black: 31544},
                                   {uci: "b5c4", san: "Bc4", white: 6012, draws: 4810, black: 3900}
                               ]}})
        shot("14-dark-explorer")
    }

    function test_15_dark_menu() {
        boot(true)
        var review = openReview({index: 18})
        review.showReviewOptions = true
        shot("15-dark-menu")
    }

    function test_16_dark_variations() {
        boot(true)
        var review = openReview()
        enterExplore(review)
        review.exploreLineStart()
        explorePosition(review, Sample.fens[13], [{from: "e8", to: "g8"}, {from: "c8", to: "b7"}])
        exploreMove(review, "c8", "b7", "Bb7", bishopFen, [])
        review.showVariations = true
        shot("16-dark-variations")
    }

    // A long game from a custom position with Black to move: "…" placeholder,
    // three-digit move numbers and long SAN with glyphs.
    function test_17_long_custom() {
        boot(false)
        app.navigateTo("GameHistoryScreen.qml")
        var game = {game_id: "c1", opponent_name: "Endgame_Studies", your_color: "black", result: "draw",
                    termination: "Stalemate", rated: false, speed: "correspondence", variant: "fromPosition",
                    review_supported: true}
        screen.item.selectGameForReview(game)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var start = "4k3/8/8/8/8/8/8/4K3 b - - 0 98"
        var moves = []
        var fens = [start]
        var analysis = []
        var pattern = ["Kd7", "Kd2", "Kc6", "Kc3", "Kxb5+", "exd8=Q+", "Nbxd7+", "Rxa8#"]
        for (var i = 0; i < 18; i++) {
            moves.push(pattern[i % pattern.length])
            fens.push(start)
            analysis.push(i === 6 ? {judgment: "Blunder"} : i === 5 ? {judgment: "Inaccuracy"} : {})
        }
        endpoint.reply({type: "GameMoves", game_id: "c1", request_id: request.request_id,
                        moves: moves, fens: fens, clock_ms: [], analysis: analysis})
        screen.item.currentIndex = 7
        shot("17-long-custom")
    }

    // Your own inaccuracy (11. c4?!): the badge on c4, Lichess's Nbd2 as the
    // arrow, and "Next ›" disabled as it is your only one.
    function test_19_judged_arrow() {
        boot(false)
        openReview({index: 21})
        shot("19-judged-arrow")
    }

    // The opponent's mistake (9… Nb8?) with Bb7 as the best-move arrow, and
    // the cloud line's first move (10. d4) in the engine blue beside it.
    function test_20_dark_judged_arrow() {
        boot(true)
        var review = openReview({index: 18})
        loadCloud(review, ["d4", "Nbd7", "c4", "c6"], "d2d4")
        shot("20-dark-judged-arrow")
    }

    // Review options with every jump row live: a game where you made one of
    // each, shown from the board's own position after a jump.
    function test_21_menu_jump_rows() {
        boot(false)
        var review = openReview({index: 18})
        var entries = analysis()
        entries[14] = {eval_cp: 52, judgment: "Mistake", judgment_comment: "Mistake. d4 was best.", best: "d2d4"}
        entries[24] = {eval_cp: 76, judgment: "Blunder", judgment_comment: "Blunder. Bg5 was best.", best: "c1g5"}
        review.analysis = entries
        review.showReviewOptions = true
        shot("21-menu-jump-rows")
    }

    function test_18_paper_pro() {
        testCase.width = 1620
        testCase.height = 2160
        boot(false)
        openReview({index: 18})
        shot("18-paper-pro")
        testCase.width = 954
        testCase.height = 1696
    }
}

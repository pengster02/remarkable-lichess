import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/ReviewMemory.js" as ReviewMemory

// Review's judged moves: Review options' jump rows and the panel's "Next ›"
// (lila's roundTraining/nodeFinder), and the board overlay (lila's
// autoShape): a judged move's badge, the better move than the one played,
// and the best move from the shown position (the cloud line's first move,
// or the analysis of the game's next move). Driven through main.qml like
// tst_game_review_layout.qml.
TestCase {
    id: testCase
    name: "ReviewJudgments"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    // Measures candidate judgment rows in the row's own font.
    FontMetrics { id: rowMetrics }

    property var app
    property var endpoint
    property var screen

    // 1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6
    // 8. c3 O-O 9. h3 Nb8 (the screenshot harness's sample game).
    readonly property var sans: ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7",
                                 "Re1", "b5", "Bb3", "d6", "c3", "O-O", "h3", "Nb8"]
    readonly property var fens: [
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
        "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
        "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3",
        "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 0 4",
        "r1bqkbnr/1ppp1ppp/p1n5/4p3/B3P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 1 4",
        "r1bqkb1r/1ppp1ppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 2 5",
        "r1bqkb1r/1ppp1ppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 3 5",
        "r1bqk2r/1pppbppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQ1RK1 w kq - 4 6",
        "r1bqk2r/1pppbppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQR1K1 b kq - 5 6",
        "r1bqk2r/2ppbppp/p1n2n2/1p2p3/B3P3/5N2/PPPP1PPP/RNBQR1K1 w kq - 0 7",
        "r1bqk2r/2ppbppp/p1n2n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 b kq - 1 7",
        "r1bqk2r/2p1bppp/p1np1n2/1p2p3/4P3/1B3N2/PPPP1PPP/RNBQR1K1 w kq - 0 8",
        "r1bqk2r/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 b kq - 0 8",
        "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N2/PP1P1PPP/RNBQR1K1 w - - 1 9",
        "r1bq1rk1/2p1bppp/p1np1n2/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 b - - 0 9",
        "rnbq1rk1/2p1bppp/p2p1n2/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 w - - 1 10"
    ]

    // White: 2. Nf3?! and 9. h3?!. Black: 8… O-O?! and 9… Nb8?.
    function sampleAnalysis() {
        var entries = sans.map(function(_, ply) { return {eval_cp: 20 + ply} })
        entries[2] = {eval_cp: -10, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. Nc3 was best.",
                      best: "b1c3"}
        entries[15] = {eval_cp: 60, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. d5 was best.",
                       best: "d6d5"}
        entries[16] = {eval_cp: 10, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. d4 was best.",
                       best: "d2d4"}
        entries[17] = {eval_cp: 120, judgment: "Mistake", judgment_comment: "Mistake. Bb7 was best.",
                       best: "c8b7"}
        return entries
    }

    function init() {
        ReviewMemory.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
    }

    function cleanup() {
        ReviewMemory.reset()
        width = 954
        height = 1696
    }

    function openReview(game, packet) {
        screen.item.selectGameForReview(game)
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply(Object.assign({type: "GameMoves", request_id: requestId}, packet))
        var review = screen.item
        verify(waitForRendering(review))
        return review
    }

    function openSample(side, extra) {
        var game = Object.assign({game_id: "judged", opponent_name: "Owl", result: "win",
                                  your_analysis: {accuracy: 88, inaccuracies: 2, mistakes: 0, blunders: 0, acpl: 25}},
                                 extra || {})
        if (side !== undefined) game.your_color = side
        return openReview(game, {moves: sans, fens: fens, analysis: sampleAnalysis()})
    }

    // Kings only, sides alternating from `firstSide`: enough to count moves
    // by side without a real line.
    function sideFens(plies, firstSide) {
        var out = []
        for (var i = 0; i <= plies; i++) {
            var black = (i % 2 === 0) === (firstSide === "black")
            out.push("4k3/8/8/8/8/8/8/4K3 " + (black ? "b" : "w") + " - - 0 " + (1 + Math.floor(i / 2)))
        }
        return out
    }

    // Taps the middle of `item` once any layout pending above it is done.
    // It asks for no frame: one comes only when something on screen
    // changed, and the wait after that change has already taken it, so a
    // second wait lived on stray frames and timed out under load.
    function click(item) {
        verify(item && item.visible && item.enabled)
        for (var above = item; above; above = above.parent) verify(waitForItemPolished(above))
        mouseClick(item, item.width / 2, item.height / 2)
    }

    function openMenu(review) {
        click(findChild(review, "reviewMenuButton"))
        verify(review.showReviewOptions)
        verify(waitForRendering(review))
    }

    function backToHistory() {
        findChild(app, "topBarBackButton").clicked()
        verify(screen.item.hasOwnProperty("selectGameForReview"))
    }

    function row(review, judgment) {
        return findChild(review, "reviewNext" + judgment)
    }

    function squareRect(review, square) {
        var item = findChild(review, "boardSquare-" + square)
        var arrows = findChild(review, "reviewBoardArrows")
        var corner = item.mapToItem(arrows, 0, 0)
        return {x: corner.x, y: corner.y, width: item.width, height: item.height}
    }

    function near(a, b) {
        return Math.abs(a - b) <= 1
    }

    // --- Review options: jump rows -----------------------------------------

    function test_jumpRowsCountOnlyYourMovesAndDisableAtZero() {
        var review = openSample("white")
        openMenu(review)
        var inaccuracy = row(review, "Inaccuracy")
        var mistake = row(review, "Mistake")
        var blunder = row(review, "Blunder")
        // White's 2. Nf3?! and 9. h3?! count; Black's 8… O-O?! and 9… Nb8? do not.
        compare(inaccuracy.title, "Next inaccuracy ?! (2)")
        compare(mistake.title, "Next mistake ? (0)")
        compare(blunder.title, "Next blunder ?? (0)")
        verify(inaccuracy.enabled)
        verify(!mistake.enabled && !blunder.enabled)
        // Whole-row targets at the touch minimum, in reading order.
        for (var item of [inaccuracy, mistake, blunder]) verify(item.height >= 96 && item.width >= 600)
        verify(inaccuracy.mapToItem(review, 0, 0).y < mistake.mapToItem(review, 0, 0).y)
        verify(mistake.mapToItem(review, 0, 0).y < blunder.mapToItem(review, 0, 0).y)
        // Accuracy and average loss stay as a caption at the 30 px floor.
        var caption = findChild(review, "reviewPlayerAnalysis")
        compare(caption.text, "Your accuracy: 88% · Average centipawn loss 25")
        verify(caption.font.pixelSize >= 30)

        // A row at zero ignores a tap; the dialog stays open.
        mouseClick(mistake, mistake.width / 2, mistake.height / 2)
        verify(review.showReviewOptions)
        compare(review.currentIndex, 0)
    }

    function test_jumpRowsFollowYourSide() {
        var review = openSample("black")
        openMenu(review)
        compare(row(review, "Inaccuracy").title, "Next inaccuracy ?! (1)")
        compare(row(review, "Mistake").title, "Next mistake ? (1)")
        compare(row(review, "Blunder").title, "Next blunder ?? (0)")
        verify(row(review, "Mistake").enabled)
    }

    // A game from a custom position with Black to move counts each ply for
    // the side that played it, not by parity from White.
    function test_jumpRowsReadTheMoverFromThePosition() {
        var analysis = [{judgment: "Blunder"}, {judgment: "Blunder"}, {judgment: "Mistake"}, {}]
        var review = openReview({game_id: "custom", opponent_name: "Owl", your_color: "black"},
                                {moves: ["Kd7", "Kd2", "Ke7", "Ke2"], fens: sideFens(4, "black"),
                                 analysis: analysis})
        openMenu(review)
        compare(row(review, "Blunder").title, "Next blunder ?? (1)")
        compare(row(review, "Mistake").title, "Next mistake ? (1)")
        click(row(review, "Blunder"))
        compare(review.currentIndex, 1)
    }

    function test_withoutASideOrPerMoveAnalysisTheCaptionKeepsTheCounts() {
        var review = openSample(null)
        openMenu(review)
        verify(!row(review, "Inaccuracy"))
        compare(findChild(review, "reviewPlayerAnalysis").text,
                "Your accuracy: 88% · 2 inaccuracies, 0 mistakes, 0 blunders · Average centipawn loss 25")

        backToHistory()
        var unanalysed = openReview({game_id: "plain", opponent_name: "Owl", your_color: "white",
                                     your_analysis: {accuracy: 90, mistakes: 1}},
                                    {moves: sans, fens: fens})
        openMenu(unanalysed)
        verify(!row(unanalysed, "Mistake"))
        compare(findChild(unanalysed, "reviewPlayerAnalysis").text, "Your accuracy: 90% · 1 mistake")
    }

    // lila's nextGlyphSymbol: after the shown move, wrapping round.
    function test_jumpsGoToTheNextMoveAndWrapRound() {
        var review = openSample("white")
        openMenu(review)
        click(row(review, "Inaccuracy"))
        verify(!review.showReviewOptions)
        compare(review.currentIndex, 3)
        compare(findChild(review, "reviewPositionStatus").text, "2. Nf3")
        openMenu(review)
        click(row(review, "Inaccuracy"))
        compare(review.currentIndex, 17)
        openMenu(review)
        click(row(review, "Inaccuracy"))
        compare(review.currentIndex, 3)
        // From between the two, the later one comes first.
        review.currentIndex = 10
        openMenu(review)
        click(row(review, "Inaccuracy"))
        compare(review.currentIndex, 17)
    }

    function test_aLoneJudgedMoveIsReachedFromItself() {
        var review = openSample("black")
        review.currentIndex = 18
        openMenu(review)
        click(row(review, "Mistake"))
        verify(!review.showReviewOptions)
        compare(review.currentIndex, 18)
    }

    function test_aJumpFromExploreReturnsToTheGame() {
        var review = openSample("white")
        review.currentIndex = 5
        review.beginExploration()
        verify(review.exploreMode)
        review.showReviewOptions = true
        verify(waitForRendering(review))
        click(row(review, "Inaccuracy"))
        verify(!review.exploreMode)
        compare(review.currentIndex, 17)
    }

    // The score sheet turns to the page holding the move it jumped to.
    function test_aJumpRevealsTheMoveOnTheScoreSheet() {
        var plies = 80
        var moves = []
        var analysis = []
        for (var i = 0; i < plies; i++) {
            moves.push(["Kd2", "Kd7", "Ke1", "Ke8"][i % 4])
            analysis.push(i === 74 ? {judgment: "Blunder", judgment_comment: "Blunder. Kf2 was best."} : {})
        }
        var review = openReview({game_id: "long", opponent_name: "Owl", your_color: "white"},
                                {moves: moves, fens: sideFens(plies, "white"), analysis: analysis})
        var pager = findChild(review, "reviewMoveList")
        verify(pager.pageCount > 2)
        compare(pager.currentPage, 1)
        openMenu(review)
        click(row(review, "Blunder"))
        verify(!review.showReviewOptions)
        compare(review.currentIndex, 75)
        var target = null
        tryVerify(function() {
            var rows = []
            function collect(item) {
                if (item.objectName === "archiveMoveRow") rows.push(item)
                for (var c = 0; c < item.children.length; c++) collect(item.children[c])
            }
            collect(pager)
            target = rows[Math.floor(74 / 2)]
            return pager.shows(target.y, target.height)
        })
        verify(pager.currentPage > 1)
        compare(target.whiteMove.fenIndex, 75)
    }

    // The lone blunder is already shown, but the sheet was paged away from
    // it: the jump lands on the same move and must still turn the sheet.
    function test_aJumpToTheShownMoveTurnsTheSheetBack() {
        var plies = 80
        var moves = []
        var analysis = []
        for (var i = 0; i < plies; i++) {
            moves.push(["Kd2", "Kd7", "Ke1", "Ke8"][i % 4])
            analysis.push(i === 74 ? {judgment: "Blunder", judgment_comment: "Blunder. Kf2 was best."} : {})
        }
        var review = openReview({game_id: "long", opponent_name: "Owl", your_color: "white"},
                                {moves: moves, fens: sideFens(plies, "white"), analysis: analysis})
        var pager = findChild(review, "reviewMoveList")
        review.currentIndex = 75
        tryVerify(function() { return pager.currentPage > 1 })
        var shownPage = pager.currentPage
        pager.firstPage()
        compare(pager.currentPage, 1)
        openMenu(review)
        click(row(review, "Blunder"))
        compare(review.currentIndex, 75)
        tryCompare(pager, "currentPage", shownPage)
    }

    // --- The panel's "Next ›" ----------------------------------------------

    function test_nextFollowsTheShownJudgmentBySide() {
        var review = openSample("white")
        var next = findChild(review, "reviewNextJudgmentButton")
        verify(!next.visible)
        review.currentIndex = 3
        verify(next.visible && next.enabled)
        compare(next.text, "Next ›")
        verify(next.height >= 96 && next.width >= 96)
        // It sits on the judgment's line, beside the cloud slot.
        var judgment = findChild(review, "reviewMoveJudgment")
        var cloud = findChild(review, "cloudEvaluationShortcut")
        verify(next.mapToItem(review, 0, 0).x >= judgment.mapToItem(review, 0, 0).x + judgment.width)
        verify(next.mapToItem(review, 0, 0).x + next.width <= cloud.mapToItem(review, 0, 0).x)
        click(next)
        compare(review.currentIndex, 17)
        click(next)
        compare(review.currentIndex, 3)
        // Black's lone mistake has nowhere else to go.
        review.currentIndex = 18
        verify(next.visible && !next.enabled)
        // Black's 8… O-O?! continues with Black's inaccuracies only.
        review.currentIndex = 16
        verify(next.visible && !next.enabled)
        review.currentIndex = 4
        verify(!next.visible)
        review.currentIndex = 3
        review.beginExploration()
        verify(!next.visible)
    }

    // Lichess's suggested line shows on the judged move's own row, which
    // stays one line; the opponent's summary sits under yours in the menu.
    function test_aJudgedMoveShowsLichessSuggestedLine() {
        var analysis = sampleAnalysis()
        analysis[2].best_line = ["Nc3", "Nf6", "Bc4", "Bc5", "d3", "d6", "Nf3", "O-O", "O-O", "Bg4", "h3", "Bh5"]
        analysis[17].best_line = ["Bb7", "d4"]
        var game = {game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white",
                    your_analysis: {accuracy: 88, inaccuracies: 2, mistakes: 0, blunders: 0, acpl: 25}}
        var review = openReview(game, {game_id: "judged", moves: sans, fens: fens, analysis: analysis, your_color: "white",
                                       opponent_analysis: {accuracy: 71, inaccuracies: 1, mistakes: 1, blunders: 0, acpl: 48}})
        var judgment = findChild(review, "reviewMoveJudgment")
        var pager = findChild(review, "reviewMoveList")
        review.currentIndex = 1
        var sheetTop = pager.mapToItem(review, 0, 0).y
        review.currentIndex = 3
        // Too long for the row: whole moves drop from its tail, marked, and
        // the row keeps every move that fits.
        var full = "Inaccuracy. Best: 2. Nc3 Nf6 3. Bc4 Bc5 4. d3 d6 5. Nf3 O-O 6. O-O Bg4 7. h3 Bh5"
        var shown = judgment.text
        verify(/ \u2026$/.test(shown), shown)
        var kept = shown.slice(0, -2)
        compare(full.indexOf(kept + " "), 0, "a whole-move start of the line")
        verify(kept.length > "Inaccuracy. Best: 2. Nc3".length - 1, kept)
        var rest = full.slice(kept.length + 1).split(" ")
        var next = /^[0-9]+\.$/.test(rest[0]) ? rest[0] + " " + rest[1] : rest[0]
        rowMetrics.font = judgment.font
        verify(rowMetrics.advanceWidth(kept + " " + next + " \u2026") > judgment.width, "the next move would not fit")
        verify(!judgment.truncated, "nothing left to elide")
        compare(judgment.lineCount, 1)
        compare(pager.mapToItem(review, 0, 0).y, sheetTop)
        review.currentIndex = 18
        compare(judgment.text, "Mistake. Best: 9\u2026 Bb7 10. d4")
        review.currentIndex = 17
        compare(judgment.text, "Inaccuracy. d4 was best.")
        openMenu(review)
        var opponent = findChild(review, "reviewOpponentAnalysis")
        verify(opponent.visible)
        compare(opponent.text, "Opponent's accuracy: 71% \u00b7 1 inaccuracy, 1 mistake, 0 blunders \u00b7 Average centipawn loss 48")
        var yours = findChild(review, "reviewPlayerAnalysis")
        verify(opponent.mapToItem(review, 0, 0).y > yours.mapToItem(review, 0, 0).y)
    }

    // The judgment keeps its single line beside "Next ›", so the score sheet
    // stays put while stepping on and off judged moves.
    function test_nextKeepsTheJudgmentOnOneLine() {
        var review = openSample("white")
        var pager = findChild(review, "reviewMoveList")
        var judgment = findChild(review, "reviewMoveJudgment")
        review.currentIndex = 1
        var sheetTop = pager.mapToItem(review, 0, 0).y
        for (var index of [3, 4, 16, 17, 18]) {
            review.currentIndex = index
            verify(waitForRendering(review))
            compare(pager.mapToItem(review, 0, 0).y, sheetTop)
            if (judgment.visible) compare(judgment.lineCount, 1)
        }
    }

    // --- Board overlay -------------------------------------------------------

    function test_judgedMoveGetsItsBadgeAndBestMoveArrow_data() {
        return [
            {tag: "9… Nb8? (Black's mistake)", index: 18, square: "b8", glyph: "?",
             arrow: {from: "c8", to: "b7"}, ink: "#8f5200"},
            {tag: "9. h3?! (White's inaccuracy)", index: 17, square: "h3", glyph: "?!",
             arrow: {from: "d2", to: "d4"}, ink: "#2a6487", next: {from: "c8", to: "b7"}},
            {tag: "8… O-O?! (castling lands on g8)", index: 16, square: "g8", glyph: "?!",
             arrow: {from: "d6", to: "d5"}, ink: "#2a6487", next: {from: "d2", to: "d4"}}
        ]
    }

    function test_judgedMoveGetsItsBadgeAndBestMoveArrow(data) {
        var review = openSample("white")
        var arrows = findChild(review, "reviewBoardArrows")
        var badge = findChild(review, "reviewJudgmentBadge")
        review.currentIndex = data.index
        verify(waitForRendering(review))
        // After a judged move whose reply was judged too, the reply's better
        // move shows as the best from here, in the second ink.
        var expected = [data.arrow].concat(data.next ? [Object.assign({innerInk: "#315f7c"}, data.next)] : [])
        compare(review.overlayArrows, expected)
        compare(arrows.arrows, expected)
        verify(badge.visible)
        compare(badge.square, data.square)
        var glyph = findChild(badge, "reviewJudgmentBadgeGlyph")
        compare(glyph.text, data.glyph)
        verify(glyph.font.bold)
        verify(glyph.font.pixelSize >= 30)
        verify(Qt.colorEqual(glyph.color, data.ink))
        verify(badge.border.width > 0)

        // The badge sits in the destination's top-right corner, on the board.
        var square = squareRect(review, data.square)
        var center = {x: badge.x + badge.width / 2, y: badge.y + badge.height / 2}
        verify(center.x > square.x + square.width / 2 && center.x <= square.x + square.width,
               "badge centre x " + center.x + " in the right half of " + data.square)
        verify(center.y >= square.y && center.y < square.y + square.height / 2,
               "badge centre y " + center.y + " in the top half of " + data.square)
        verify(badge.x >= 0 && badge.y >= 0)
        verify(badge.x + badge.width <= arrows.width && badge.y + badge.height <= arrows.height)

        // The arrow runs between the two squares' centres.
        var from = squareRect(review, data.arrow.from)
        var to = squareRect(review, data.arrow.to)
        var start = arrows.squareCenter(data.arrow.from)
        var end = arrows.squareCenter(data.arrow.to)
        verify(near(start.x, from.x + from.width / 2) && near(start.y, from.y + from.height / 2))
        verify(near(end.x, to.x + to.width / 2) && near(end.y, to.y + to.height / 2))
    }

    // On the larger canvases the disc grows with the square, a set share of
    // it, above the floor that keeps it legible on the smaller ones.
    function test_theBadgeDiscGrowsWithTheSquare() {
        width = 1620
        height = 2160
        var review = openSample("white")
        review.currentIndex = 18
        verify(waitForRendering(review))
        var badge = findChild(review, "reviewJudgmentBadge")
        var square = squareRect(review, "b8")
        verify(square.width * 0.46 > 52, "square " + square.width + " puts the disc above its floor")
        compare(badge.width, Math.round(square.width * 0.46))
        compare(badge.height, badge.width)
        compare(badge.radius, badge.width / 2, "a disc")
    }

    // A long diagonal's halo takes in the squares on both sides of its
    // shaft, so the arrow's going redraws them as well as the ones it
    // crosses.
    function test_aDiagonalArrowsHaloTakesInBothSides() {
        var analysis = sampleAnalysis()
        analysis[4] = {eval_cp: 24, best: "f1c4"}
        var review = openReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: analysis})
        review.currentIndex = 5
        compare(review.overlayArrows, [{from: "f1", to: "c4"}])
        compare(review.overlaySquareList.slice().sort(),
                ["c3", "c4", "d2", "d3", "d4", "e1", "e2", "e3", "f1", "f2"])
    }

    // The badge disc reaches over its square's top-right corner into the
    // squares beside and above it; every square under it is redrawn with
    // the overlay.
    function test_everySquareUnderTheBadgeJoinsTheOverlay() {
        var analysis = sampleAnalysis()
        analysis[5] = {eval_cp: 60, judgment: "Mistake", judgment_comment: "Mistake. a5 was best.", best: "a7a5"}
        var review = openReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: analysis})
        review.currentIndex = 6
        verify(waitForRendering(review))
        var badge = findChild(review, "reviewJudgmentBadge")
        var disc = badge.mapToItem(findChild(review, "reviewBoardArrows"), 0, 0)
        var covered = []
        for (var file of ["a", "b", "c", "d", "e", "f", "g", "h"]) {
            for (var rank = 1; rank <= 8; rank++) {
                var square = squareRect(review, file + rank)
                if (disc.x < square.x + square.width && square.x < disc.x + badge.width &&
                        disc.y < square.y + square.height && square.y < disc.y + badge.height)
                    covered.push(file + rank)
            }
        }
        compare(covered.sort(), ["a6", "a7", "b6", "b7"])
        compare(review.overlaySquareList.slice().sort(), ["a5", "a6", "a7", "b6", "b7"])
    }

    // The disc's centre sits reviewBadgeInset (0.3) of its diameter inside
    // its square's top-right corner; on the top rank it is kept flush with
    // the board's edge.
    function test_theBadgeSitsOverItsSquaresCorner() {
        var analysis = sampleAnalysis()
        analysis[5] = {eval_cp: 60, judgment: "Mistake", judgment_comment: "Mistake. a5 was best.", best: "a7a5"}
        var review = openReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: analysis})
        var badge = findChild(review, "reviewJudgmentBadge")
        var arrows = findChild(review, "reviewBoardArrows")
        review.currentIndex = 6
        verify(waitForRendering(review))
        var size = badge.width
        var square = squareRect(review, "a6")
        var disc = badge.mapToItem(arrows, 0, 0)
        verify(near(disc.x + size / 2, square.x + square.width - 0.3 * size), "x " + disc.x)
        verify(near(disc.y + size / 2, square.y + 0.3 * size), "y " + disc.y)
        review.currentIndex = 18
        verify(waitForRendering(review))
        compare(badge.square, "b8")
        square = squareRect(review, "b8")
        disc = badge.mapToItem(arrows, 0, 0)
        verify(near(disc.x + size / 2, square.x + square.width - 0.3 * size), "x " + disc.x)
        verify(Math.abs(disc.y - square.y) < 0.5, "top " + disc.y + " against " + square.y)
    }

    // Positions with no better move on either side have no overlay.
    function test_unjudgedMovesAndTheStartHaveNoOverlay() {
        var review = openSample("white")
        var badge = findChild(review, "reviewJudgmentBadge")
        for (var index of [0, 1, 4, 14]) {
            review.currentIndex = index
            compare(review.overlayArrows, [])
            verify(!badge.visible)
        }
    }

    // As on Lichess, a better move shows whether or not Lichess judged the
    // move: after it, in ink, and before it, as the best from that position.
    function test_aBetterMoveShowsWithoutAJudgment() {
        var analysis = sampleAnalysis()
        analysis[4] = {eval_cp: 24, best: "f1c4"}
        var review = openReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: analysis})
        var badge = findChild(review, "reviewJudgmentBadge")
        review.currentIndex = 5
        compare(review.overlayArrows, [{from: "f1", to: "c4"}])
        verify(!badge.visible)
        review.currentIndex = 4
        compare(review.overlayArrows, [{from: "f1", to: "c4", innerInk: "#315f7c"}])
        verify(!badge.visible)
        // Before 8… O-O?!, its better move is the best from that position.
        review.currentIndex = 15
        compare(review.overlayArrows, [{from: "d6", to: "d5", innerInk: "#315f7c"}])
        verify(!badge.visible)
    }

    // The window as shown, sampled at a point on the board overlay. The
    // whole window is grabbed: grabImage(item) crops at the item's own x and
    // y, which for the nested canvas are not its place in the window.
    function boardPixel(review, x, y) {
        var arrows = findChild(review, "reviewBoardArrows")
        var scene = arrows.mapToItem(null, x, y)
        return grabImage(testCase).pixel(Math.round(scene.x), Math.round(scene.y))
    }

    function shaftMiddle(review, from, to) {
        var arrows = findChild(review, "reviewBoardArrows")
        var start = arrows.squareCenter(from)
        var end = arrows.squareCenter(to)
        return {x: (start.x + end.x) / 2, y: (start.y + end.y) / 2}
    }

    // Once the step's clearing pulse is over and the canvas has painted (a
    // frame after the step that asked for it), `point` shows `ink`.
    function verifyPainted(review, point, ink, label) {
        tryVerify(function() { return review.flashSquares.length === 0 })
        tryVerify(function() { return Qt.colorEqual(boardPixel(review, point.x, point.y), ink) }, 5000,
                  label + " " + ink)
    }

    // The overlay on its own, over a grey field, 800 px square at the
    // window's corner: 100 px squares, a8's centre at (50, 50).
    Component {
        id: bareArrowsComponent
        Rectangle {
            property alias arrows: overlay.arrows
            property alias overlay: overlay
            x: 0; y: 0; z: 1000
            width: 800; height: 800
            color: "#808080"
            BoardArrows { id: overlay; anchors.fill: parent }
        }
    }

    function windowPixel(x, y) {
        return grabImage(testCase).pixel(x, y)
    }

    // Every file and rank has a centre, the edge ones too, in screen order;
    // a square off the board has none.
    function test_arrowSquaresReachEveryEdge() {
        var field = createTemporaryObject(bareArrowsComponent, testCase)
        var overlay = field.overlay
        compare(overlay.squareCenter("a8"), {x: 50, y: 50})
        compare(overlay.squareCenter("h1"), {x: 750, y: 750})
        compare(overlay.squareCenter("a1"), {x: 50, y: 750})
        overlay.displayOrder = {files: ["h", "g", "f", "e", "d", "c", "b", "a"],
                                ranks: ["1", "2", "3", "4", "5", "6", "7", "8"]}
        compare(overlay.squareCenter("h1"), {x: 50, y: 50})
        compare(overlay.squareCenter("a8"), {x: 750, y: 750})
        for (var name of ["i1", "a9", "i9", "a0", "", "e"]) compare(overlay.squareCenter(name), null, name)
    }

    // An arrow up the a-file is drawn like any other.
    function test_anArrowAlongTheEdgeFileIsDrawn() {
        var field = createTemporaryObject(bareArrowsComponent, testCase, {arrows: [{from: "a2", to: "a4"}]})
        verify(field)
        tryVerify(function() { return Qt.colorEqual(windowPixel(50, 550), field.overlay.innerInk) }, 5000,
                  "a3, mid-shaft")
        verify(Qt.colorEqual(windowPixel(250, 550), "#808080"), "c3 untouched")
    }

    // A mark from a square to itself is a ring around it: core ink on the
    // circle, a paper halo just outside it, and the square's middle bare.
    function test_aRingIsDrawnAroundItsSquare() {
        var field = createTemporaryObject(bareArrowsComponent, testCase, {arrows: [{from: "e4", to: "e4"}]})
        verify(field)
        // e4's centre is (450, 450); the ring's radius is 34 px.
        tryVerify(function() { return Qt.colorEqual(windowPixel(484, 450), field.overlay.innerInk) }, 5000,
                  "ring core, right")
        verify(Qt.colorEqual(windowPixel(450, 416), field.overlay.innerInk), "ring core, top")
        verify(Qt.colorEqual(windowPixel(489, 450), field.overlay.outerInk), "ring halo")
        verify(Qt.colorEqual(windowPixel(450, 450), "#808080"), "e4's middle bare")
    }

    // The promotion disc pass reads every arrow: a plain one before the
    // promotion leaves its disc in place.
    function test_aPromotionAfterAPlainArrowKeepsItsDisc() {
        var field = createTemporaryObject(bareArrowsComponent, testCase, {
            arrows: [{from: "e2", to: "e4"}, {from: "b7", to: "b8", promotion: "q"}]
        })
        verify(field)
        // b8's centre is (150, 50); inside the disc and clear of the letter and arrowhead.
        tryVerify(function() { return Qt.colorEqual(windowPixel(150 - 16, 50), field.overlay.outerInk) }, 5000,
                  "promotion disc")
        verify(Qt.colorEqual(windowPixel(450, 550), field.overlay.innerInk), "the plain arrow's shaft at e3")
    }

    // Drawn, not just listed: the shaft's middle is solid ink with a paper
    // halo, and a square away from the arrow keeps its own shade.
    function test_arrowIsPaintedInSolidInk() {
        var review = openSample("white")
        review.currentIndex = 17
        var mid = shaftMiddle(review, "d2", "d4")
        verifyPainted(review, mid, "#191817", "shaft core")
        var halo = boardPixel(review, mid.x + 7, mid.y)
        verify(Qt.colorEqual(halo, "#fffdf7"), "shaft halo " + halo)
        var bare = squareRect(review, "a5")
        var shade = boardPixel(review, bare.x + bare.width / 2, bare.y + bare.height / 2)
        verify(Qt.colorEqual(shade, findChild(review, "boardSquare-a5").color), "a5 " + shade)
    }

    // Flipped, the badge follows its square to the other corner of the board
    // and stays in that square's top-right.
    function test_badgeFollowsAFlippedBoard() {
        var review = openSample("white")
        review.currentIndex = 17
        review.manualFlip = true
        verify(waitForRendering(review))
        var badge = findChild(review, "reviewJudgmentBadge")
        var square = squareRect(review, "h3")
        compare(badge.square, "h3")
        verify(badge.x + badge.width / 2 > square.x + square.width / 2)
        verify(badge.y + badge.height / 2 < square.y + square.height / 2)
        verify(square.x < findChild(review, "reviewBoardArrows").width / 2, "h-file on the left when flipped")
    }

    // A step clears the old marks with the board's own pulse; a step that
    // leaves the overlay alone adds no squares.
    function test_stepsPulseTheSquaresTheOverlayLeaves() {
        var review = openSample("white")
        review.currentIndex = 18
        tryVerify(function() { return review.flashSquares.length === 0 })
        review.currentIndex = 15
        // c8 and b7 keep their pieces; only the Bb7 arrow left them.
        verify(review.flashSquares.indexOf("c8") >= 0)
        verify(review.flashSquares.indexOf("b7") >= 0)
        verify(review.flashSquares.indexOf("b8") >= 0)
        tryVerify(function() { return review.flashSquares.length === 0 })
        // The d6–d5 arrow (the best from 8… O-O's position) leaves d5 too.
        review.currentIndex = 14
        compare(review.flashSquares.slice().sort(), ["c2", "c3", "d5", "d6", "d7"])
        tryVerify(function() { return review.flashSquares.length === 0 })
        // Neither position has an overlay: only the two moves' marks pulse.
        review.currentIndex = 13
        compare(review.flashSquares.slice().sort(), ["a4", "b3", "d6", "d7"])
    }

    // The a-file is the board's first column: an arrow and badge there pulse
    // with the step that takes them away like any other square.
    function test_anAFileOverlayPulsesWhenItGoes() {
        var analysis = sampleAnalysis()
        analysis[5] = {eval_cp: 60, judgment: "Mistake", judgment_comment: "Mistake. a5 was best.", best: "a7a5"}
        var review = openReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: analysis})
        review.currentIndex = 6
        compare(review.overlayArrows, [{from: "a7", to: "a5"}])
        compare(findChild(review, "reviewJudgmentBadge").square, "a6")
        for (var square of ["a7", "a6", "a5"]) verify(review.overlaySquareList.indexOf(square) >= 0, square)
        tryVerify(function() { return review.flashSquares.length === 0 })
        // 4. Ba4 leaves a5 as it was; only the arrow's going marks it.
        review.currentIndex = 7
        verify(review.flashSquares.indexOf("a5") >= 0)
    }

    // Each square shows its piece, White's in white and Black's in black.
    function test_theBoardDrawsEachPieceInItsColour() {
        var review = openSample("white")
        review.currentIndex = 1
        var expected = {e4: "wP", e2: "", e7: "bP", d1: "wQ", e8: "bK", g8: "bN", a1: "wR", e5: ""}
        for (var square in expected) compare(findChild(review, "boardSquare-" + square).pieceCode, expected[square], square)
        review.currentIndex = 18
        compare(findChild(review, "boardSquare-b8").pieceCode, "bN")
        compare(findChild(review, "boardSquare-g1").pieceCode, "wK")
    }

    // Exploring from a judged position keeps its overlay as it was: nothing
    // on the board changes, so nothing pulses.
    function test_exploringFromAJudgedPositionPulsesNothing() {
        var review = openSample("white")
        review.currentIndex = 18
        tryVerify(function() { return review.flashSquares.length === 0 })
        review.beginExploration()
        compare(review.overlayArrows, [{from: "c8", to: "b7"}])
        compare(review.flashSquares, [])
    }

    function test_overlayStaysOffACandidateLine() {
        var review = openSample("white")
        review.currentIndex = 18
        review.beginExploration()
        var badge = findChild(review, "reviewJudgmentBadge")
        // At the game's position the judgment still shows.
        verify(badge.visible)
        compare(review.overlayArrows, [{from: "c8", to: "b7"}])
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: fens[18], fen: fens[18], legal_moves: [{from: "d2", to: "d4"}]})
        verify(review.requestExplorationMove("d2", "d4"))
        var afterD4 = "rnbq1rk1/2p1bppp/p2p1n2/1p2p3/3PP3/1BP2N1P/PP3PP1/RNBQR1K1 b - - 0 10"
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: fens[18], fen: afterD4, san: "d4", legal_moves: []})
        compare(review.variationMoves, ["d4"])
        verify(!badge.visible)
        compare(review.overlayArrows, [])
    }

    // The analysis's better move for the game's next move belongs to the
    // game's position, not to a candidate line from it.
    function test_theNextMoveArrowStaysOffACandidateLine() {
        var review = openSample("white")
        review.currentIndex = 17
        review.beginExploration()
        compare(review.overlayArrows.length, 2)
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: fens[17], fen: fens[17], legal_moves: [{from: "h7", to: "h6"}]})
        verify(review.requestExplorationMove("h7", "h6"))
        var afterH6 = "r1bq1rk1/2p1bpp1/p1np1n1p/1p2p3/4P3/1BP2N1P/PP1P1PP1/RNBQR1K1 w - - 0 10"
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: fens[17], fen: afterH6, san: "h6", legal_moves: []})
        compare(review.variationMoves, ["h6"])
        compare(review.overlayArrows, [])
    }

    // --- Ways on (lila's variation arrows) ------------------------------------

    readonly property string grey: "#6f6c66"
    readonly property string afterD6: "rnbqkbnr/ppp2ppp/3p4/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 3"
    readonly property string afterD6D4: "rnbqkbnr/ppp2ppp/3p4/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3"
    readonly property string afterD6Bc4: "rnbqkbnr/ppp2ppp/3p4/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 1 3"
    readonly property string afterNc3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/2N5/PPPP1PPP/R1BQKBNR b KQkq - 1 2"

    // The sample game with these lines saved, as a load delivers them.
    function openSampleWithLines(positions) {
        screen.item.selectGameForReview({game_id: "judged", opponent_name: "Owl", result: "win", your_color: "white"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: sans, fens: fens,
                        analysis: sampleAnalysis(), variation_storage: true})
        var review = screen.item
        verify(waitForRendering(review))
        review.currentIndex = 3
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestReviewVariations")
        // Before the load, 2… Nc6 is the one way on: no grey arrows.
        compare(review.overlayArrows, [{from: "b1", to: "c3"}])
        endpoint.reply({type: "ReviewVariations", review_id: request.review_id, variations: {positions: positions}})
        compare(review.variationStoreState, "ready")
        return review
    }

    // Where the game's move and a saved line part, each has a grey arrow,
    // under the move's analysis; a lone way on has none.
    function test_eachWayOnFromAPositionHasAnArrow() {
        var review = openSampleWithLines([{ply: 3, fen: fens[3], nodes: [
            {parent: null, san: "d6", fen: afterD6},
            {parent: 0, san: "d4", fen: afterD6D4},
            {parent: 0, san: "Bc4", fen: afterD6Bc4},
            // An older save's copy of the game's move draws no second arrow.
            {parent: null, san: "Nc6", fen: fens[4]}]}])
        compare(review.overlayArrows, [{from: "b8", to: "c6", innerInk: grey}, {from: "d7", to: "d6", innerInk: grey},
                                       {from: "b1", to: "c3"}])
        review.currentIndex = 4
        compare(review.overlayArrows, [])
        // In the line, its two continuations.
        review.currentIndex = 3
        review.beginExploration()
        review.selectVariationNode(0)
        compare(review.currentFen(), afterD6)
        compare(review.overlayArrows, [{from: "d2", to: "d4", innerInk: grey}, {from: "f1", to: "c4", innerInk: grey}])
        review.selectVariationNode(1)
        compare(review.overlayArrows, [])
        // Show arrows off takes them too.
        review.selectVariationNode(0)
        review.showArrows = false
        compare(review.overlayArrows, [])
    }

    // A way on that an analysis arrow already draws is not drawn twice.
    function test_aWayOnTheAnalysisDrawsIsNotDrawnAgain() {
        var review = openSampleWithLines([{ply: 2, fen: fens[2], nodes: [{parent: null, san: "Nc3", fen: afterNc3}]}])
        review.currentIndex = 2
        compare(review.overlayArrows, [{from: "g1", to: "f3", innerInk: grey},
                                       {from: "b1", to: "c3", innerInk: "#315f7c"}])
    }

    // A promotion shows its piece on the destination, as lila draws it.
    readonly property var promotionFens: ["4k3/1P6/8/8/8/8/8/4K3 w - - 0 1", "4k3/1P6/8/8/8/8/3K4/8 b - - 1 1",
                                          "8/1P1k4/8/8/8/8/3K4/8 w - - 2 2"]

    function test_aPromotionShowsItsPiece() {
        var review = openReview({game_id: "promo", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: ["Kd2", "Kd7"], fens: promotionFens,
                                 analysis: [{eval_cp: 900, judgment: "Mistake", judgment_comment: "Mistake. b8=Q was best.",
                                             best: "b7b8q"}, {eval_cp: 900}]})
        review.currentIndex = 1
        compare(review.overlayArrows, [{from: "b7", to: "b8", promotion: "q"}])
        var arrows = findChild(review, "reviewBoardArrows")
        var square = arrows.squareCenter("b8")
        var unit = arrows.width / 8
        // Inside the disc, clear of the letter and the arrowhead: paper.
        verifyPainted(review, {x: square.x - unit * 0.16, y: square.y}, "#fffdf7", "promotion disc")
        // The letter in core ink somewhere near the middle.
        var inked = false
        var image = grabImage(testCase)
        for (var dx = -0.08; dx <= 0.08 && !inked; dx += 0.02) {
            for (var dy = -0.08; dy <= 0.08 && !inked; dy += 0.02) {
                var scene = arrows.mapToItem(null, square.x + dx * unit, square.y + dy * unit)
                inked = Qt.colorEqual(image.pixel(Math.round(scene.x), Math.round(scene.y)), "#191817")
            }
        }
        verify(inked, "the piece letter")
        // Without a promotion, that point keeps the square's shade.
        review.currentIndex = 2
        var bare = findChild(review, "boardSquare-b8").color
        verifyPainted(review, {x: square.x - unit * 0.16, y: square.y}, bare, "b8 without the disc")
    }

    // A line's promotion shows its piece too.
    function test_aLinesPromotionShowsItsPiece() {
        screen.item.selectGameForReview({game_id: "promo", opponent_name: "Owl", result: "win", your_color: "white"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: ["Kd2", "Kd7"], fens: promotionFens,
                        variation_storage: true})
        var review = screen.item
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "ReviewVariations", review_id: request.review_id, variations: {positions: [
            {ply: 0, fen: promotionFens[0], nodes: [{parent: null, san: "b8=N", fen: "1N2k3/8/8/8/8/8/8/4K3 b - - 0 1"}]}]}})
        review.currentIndex = 0
        compare(review.overlayArrows, [{from: "e1", to: "d2", innerInk: grey},
                                       {from: "b7", to: "b8", innerInk: grey, promotion: "n"}])
    }

    // An underpromotion beside a queen arrow on the same squares is another
    // move (lila matches the whole UCI), so it keeps its own mark.
    function test_anUnderpromotionBesideAQueenArrowKeepsItsMark() {
        var pf = ["4k3/1P6/8/8/8/8/8/4K3 w - - 0 1", "1Q2k3/8/8/8/8/8/8/4K3 b - - 0 1",
                  "1Q6/3k4/8/8/8/8/8/4K3 w - - 1 2"]
        screen.item.selectGameForReview({game_id: "underpromotion", opponent_name: "Owl", result: "win",
                                         your_color: "white"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: ["b8=Q+", "Kd7"], fens: pf,
                        variation_storage: true,
                        analysis: [{eval_cp: 900, judgment: "Inaccuracy", best: "b7b8q"}, {eval_cp: 900}]})
        var review = screen.item
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "ReviewVariations", review_id: request.review_id, variations: {positions: [
            {ply: 0, fen: pf[0], nodes: [{parent: null, san: "b8=N", fen: "1N2k3/8/8/8/8/8/8/4K3 b - - 0 1"}]}]}})
        review.currentIndex = 0
        compare(review.overlayArrows, [{from: "b7", to: "b8", innerInk: grey, promotion: "n"},
                                       {from: "b7", to: "b8", promotion: "q", innerInk: "#315f7c"}])
    }

    // --- Cloud line ----------------------------------------------------------

    function cloudReply(review, evaluation) {
        review.requestCloudEvaluation()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestCloudEvaluation")
        endpoint.reply({type: "CloudEvaluation", request_id: request.request_id, requested_fen: request.fen,
                        evaluation: Object.assign({depth: 30, knodes: 9000, eval_cp: 40,
                                                   best_line: ["d4", "Nbd7"]}, evaluation)})
    }

    function test_cloudFirstMoveIsDrawnForItsPosition() {
        var review = openSample("white")
        var arrows = findChild(review, "reviewBoardArrows")
        review.currentIndex = 18
        cloudReply(review, {best_move: "d2d4"})
        var cloud = {from: "d2", to: "d4", innerInk: "#315f7c"}
        compare(review.overlayArrows, [{from: "c8", to: "b7"}, cloud])
        compare(arrows.arrows, review.overlayArrows)
        verifyPainted(review, shaftMiddle(review, "d2", "d4"), "#315f7c", "cloud arrow core")
        // Each position keeps its own cloud state, and its arrow; without
        // one, the game's next move's analysis gives the best from here.
        review.currentIndex = 15
        compare(review.overlayArrows, [{from: "d6", to: "d5", innerInk: "#315f7c"}])
        review.currentIndex = 18
        compare(review.overlayArrows, [{from: "c8", to: "b7"}, cloud])
    }

    function test_cloudLineWithoutAUsableFirstMoveDrawsNothing_data() {
        return [{tag: "no first move", evaluation: {}},
                {tag: "malformed", evaluation: {best_move: "d2d9"}},
                {tag: "not a string", evaluation: {best_move: 42}}]
    }

    function test_cloudLineWithoutAUsableFirstMoveDrawsNothing(data) {
        var review = openSample("white")
        review.currentIndex = 4
        cloudReply(review, data.evaluation)
        verify(review.currentCloudEvaluation() !== null)
        compare(review.overlayArrows, [])
    }

    // --- Show arrows -----------------------------------------------------------

    function test_showArrowsHidesBothArrowsAndIsRememberedForTheSession() {
        var review = openSample("white")
        review.currentIndex = 18
        cloudReply(review, {best_move: "d2d4"})
        compare(review.overlayArrows.length, 2)
        openMenu(review)
        var toggle = findChild(review, "reviewShowArrowsToggle")
        verify(toggle.visible && toggle.value)
        verify(toggle.height >= 96)
        compare(toggle.label, "Show arrows")
        click(toggle)
        verify(!review.showArrows && !toggle.value)
        compare(review.overlayArrows, [])
        compare(findChild(review, "reviewBoardArrows").arrows, [])
        // The badge is the move's annotation, not an arrow: it stays.
        verify(findChild(review, "reviewJudgmentBadge").visible)

        // The next review opens with arrows still off.
        backToHistory()
        var next = openSample("white")
        verify(next !== review)
        verify(!next.showArrows)
        next.currentIndex = 18
        compare(next.overlayArrows, [])
        next.showArrows = true
        compare(next.overlayArrows, [{from: "c8", to: "b7"}])
        compare(ReviewMemory.showArrows(), true)
    }

    function test_arrowsAreOnByDefault() {
        var review = openSample("white")
        verify(review.showArrows)
        openMenu(review)
        verify(findChild(review, "reviewShowArrowsToggle").value)
    }

    // lila's three mate comments ("Checkmate is now unavoidable. Nxg6 was
    // best.") wrapped beside Next › and pushed the score sheet down by a line
    // whenever such a move was shown. They are shortened to one line that
    // still names the best move, and the sheet stays where it was.
    function test_mateCommentsKeepTheJudgmentToOneLine_data() {
        return [{tag: "mate created", comment: "Checkmate is now unavoidable. Nxg6 was best.",
                 shown: "Allows mate. Nxg6 was best."},
                {tag: "mate lost", comment: "Lost forced checkmate sequence. Qxf7+ was best.",
                 shown: "Misses mate. Qxf7+ was best."},
                {tag: "mate delayed", comment: "Not the best checkmate sequence. Qh8# was best.",
                 shown: "Slower mate. Qh8# was best."}]
    }

    function test_mateCommentsKeepTheJudgmentToOneLine(data) {
        var entries = sans.map(function(_, ply) { return {eval_cp: 20 + ply} })
        entries[16] = {mate_in: 3, judgment: "Blunder", judgment_comment: data.comment, best: "d2d4"}
        var review = openReview({game_id: "mate-comment", opponent_name: "Owl", result: "win", your_color: "white"},
                                {moves: sans, fens: fens, analysis: entries})
        var sheet = findChild(review, "reviewMoveList")
        var judgment = findChild(review, "reviewMoveJudgment")
        review.currentIndex = 16
        verify(waitForRendering(review))
        var sheetTop = sheet.mapToItem(review, 0, 0).y
        review.currentIndex = 17
        verify(waitForRendering(review))
        compare(judgment.text, data.shown)
        compare(judgment.lineCount, 1)
        verify(!judgment.truncated)
        compare(sheet.mapToItem(review, 0, 0).y, sheetTop)
    }
}

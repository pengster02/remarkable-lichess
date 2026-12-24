import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/VariationTree.js" as VariationTree

// Review layout: the score sheet, navigation strip, position panel, cloud
// slot and Explore's candidate-line history. Driven through main.qml like
// tst_app_message_routing.qml.
TestCase {
    name: "GameReviewLayout"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    Theme { id: reviewTheme }
    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string e4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string e5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string nf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string c5: "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    function init() {
        width = 954
        height = 1696
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
    }

    function openReview(game, packet) {
        screen.item.selectGameForReview(game)
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply(Object.assign({type: "GameMoves", request_id: requestId}, packet))
        var review = screen.item
        verify(waitForRendering(review))
        return review
    }

    function longGame(plies, extra) {
        var moves = []
        var fens = [startFen]
        var clocks = []
        for (var i = 0; i < plies; i++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
            fens.push(startFen)
            clocks.push(600000 - i * 1000)
        }
        return Object.assign({moves: moves, fens: fens, clock_ms: clocks}, extra || {})
    }

    function rows(review, name) {
        var found = []
        function collect(item) {
            if (item.objectName === name) found.push(item)
            for (var i = 0; i < item.children.length; i++) collect(item.children[i])
        }
        collect(findChild(review, "reviewMoveList"))
        return found
    }

    function click(item) {
        verify(item && item.visible)
        mouseClick(item, item.width / 2, item.height / 2)
    }

    // How much of `item` the reader sees: its height inside every clipping
    // ancestor, so a page edge that cuts a line shows here as a sliver.
    function shownHeight(item) {
        if (!item.visible) return 0
        var top = item.mapToItem(null, 0, 0).y
        var bottom = top + item.height
        for (var ancestor = item.parent; ancestor; ancestor = ancestor.parent) {
            if (!ancestor.clip) continue
            var edge = ancestor.mapToItem(null, 0, 0).y
            top = Math.max(top, edge)
            bottom = Math.min(bottom, edge + ancestor.height)
        }
        return Math.max(0, bottom - top)
    }

    // The score sheet's move pairs and section headings, in reading order.
    function sheetItems(review) {
        var sheet = rows(review, "archiveMoveRow")[0].parent
        var items = []
        for (var i = 0; i < sheet.children.length; i++) {
            var child = sheet.children[i]
            if (child.visible && child.height > 0) items.push(child)
        }
        return items
    }

    // Pages through the sheet with the pager's Next button (P1): every pair
    // and heading shows whole or not at all, including on the short last
    // page; no page repeats one from the page before; together the pages
    // show each one. Returns the page each item showed on.
    function verifyWholeLinePages(review) {
        var pager = findChild(review, "reviewMoveList")
        var items = sheetItems(review)
        var next = findChild(pager, "pageDownButton")
        verify(pager.pageCount > 1)
        compare(pager.currentPage, 1)
        var pageOf = []
        var previousPage = {}
        for (var page = 1; page <= pager.pageCount; page++) {
            compare(pager.currentPage, page)
            var thisPage = {}
            for (var i = 0; i < items.length; i++) {
                var shown = shownHeight(items[i])
                if (shown < 0.5) continue
                verify(Math.abs(shown - items[i].height) < 0.5,
                       "page " + page + " shows " + shown + " of " + items[i].height + " px of sheet item " + i)
                verify(!previousPage[i], "page " + page + " repeats sheet item " + i + " from page " + (page - 1))
                verify(pageOf[i] === undefined, "sheet item " + i + " shows on pages " + pageOf[i] + " and " + page)
                thisPage[i] = true
                pageOf[i] = page
            }
            previousPage = thisPage
            if (page < pager.pageCount) click(next)
        }
        for (var item = 0; item < items.length; item++)
            verify(pageOf[item] !== undefined, "no page shows sheet item " + item)
        return {items: items, pageOf: pageOf}
    }

    function openTwoMoveGame(extraGame, extraPacket) {
        return openReview(Object.assign({game_id: "two-moves", opponent_name: "Owl"}, extraGame || {}),
                          Object.assign({moves: ["e4", "e5"], fens: [startFen, e4, e5]}, extraPacket || {}))
    }

    // A game of one move names that move once it is shown.
    function test_aOneMoveGameNamesItsMove() {
        var review = openReview({game_id: "one-move", opponent_name: "Owl"}, {moves: ["e4"], fens: [startFen, e4]})
        var status = findChild(review, "reviewPositionStatus")
        compare(status.text, "Starting position")
        review.currentIndex = 1
        compare(status.text, "1. e4")
    }

    // First and Previous step back from the first move too.
    function test_firstAndPreviousLeaveTheFirstMove() {
        var review = openTwoMoveGame()
        var first = findChild(review, "reviewFirstButton")
        var previous = findChild(review, "reviewPreviousButton")
        verify(!first.enabled && !previous.enabled)
        review.currentIndex = 1
        verify(first.enabled && previous.enabled)
        click(previous)
        compare(review.currentIndex, 0)
        review.currentIndex = 1
        click(first)
        compare(review.currentIndex, 0)
    }

    // Explore names the move a line grew from and counts the line's moves.
    function test_theLineOriginNamesItsMoveAndCountsTheLine() {
        var review = openTwoMoveGame()
        review.currentIndex = 1
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: e4, fen: e4, legal_moves: [{from: "c7", to: "c5"}]})
        var origin = findChild(review, "reviewExploreOrigin")
        verify(origin.visible)
        compare(origin.text, "Line from 1. e4")
        var lineStart = findChild(review, "variationLineStartButton")
        verify(!lineStart.enabled)
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: e4,
                        san: "c5", fen: c5, legal_moves: [{from: "g1", to: "f3"}]})
        compare(origin.text, "Line from 1. e4 · 1 move")
        verify(lineStart.enabled)
        verify(review.requestExplorationMove("g1", "f3"))
        var afterNf3 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: c5,
                        san: "Nf3", fen: afterNf3, legal_moves: []})
        compare(origin.text, "Line from 1. e4 · 2 moves")
    }

    // Outside Explore the panel shows the game's score and no line origin;
    // in Explore the origin shows only where no judgment speaks for the move.
    function test_thePanelSwapsTheScoreForTheLineOrigin() {
        var review = openTwoMoveGame({}, {analysis: [{eval_cp: 30, judgment: "Inaccuracy",
                                                      judgment_comment: "Inaccuracy. d4 was best.", best: "d2d4"}]})
        var score = findChild(review, "reviewArchiveEval")
        var origin = findChild(review, "reviewExploreOrigin")
        review.currentIndex = 1
        verify(score.visible)
        verify(!origin.visible)
        review.currentIndex = 2
        verify(!origin.visible)
        review.beginExploration()
        verify(!score.visible)
        verify(origin.visible)
        review.currentIndex = 1
        verify(!origin.visible, "the judged move's own row speaks for it")
    }

    // Explore waits for saved lines and says so on its button.
    function test_exploreSaysLoadingUntilSavedLinesArrive() {
        screen.item.selectGameForReview({game_id: "loading-lines", opponent_name: "Owl"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: ["e4"], fens: [startFen, e4],
                        variation_storage: true})
        var review = screen.item
        var explore = findChild(review, "beginExplorationButton")
        compare(explore.text, "Loading…")
        verify(!explore.enabled)
        endpoint.reply({type: "ReviewVariations", review_id: requestId, variations: {positions: []}})
        compare(explore.text, "Explore")
        verify(explore.enabled)
    }

    // Trouble with saved lines is told in Explore, where lines are drawn.
    function test_savedLineTroubleShowsInExplore() {
        screen.item.selectGameForReview({game_id: "unreadable-lines", opponent_name: "Owl"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: ["e4"], fens: [startFen, e4],
                        variation_storage: true})
        var review = screen.item
        endpoint.reply({type: "ReviewVariationsLoadFailed", review_id: requestId, message: "Saved lines could not be read."})
        var status = findChild(review, "reviewVariationStorageStatus")
        verify(review.variationStorageError.length > 0)
        verify(!status.visible)
        review.beginExploration()
        verify(status.visible)
        compare(status.text, review.variationStorageError)
    }

    // The result and your rating change wear the outcome's ink, as on History.
    function test_theHeaderInksTheResultAndRatingChange_data() {
        return [
            {tag: "win", result: "win", diff: 8, resultColor: "#256b2a", diffColor: "#256b2a"},
            {tag: "loss", result: "loss", diff: -8, resultColor: "#a03030", diffColor: "#a03030"},
            {tag: "draw", result: "draw", diff: 0, resultColor: "#4a453b", diffColor: "#4a453b"},
            {tag: "one point", result: "win", diff: 1, resultColor: "#256b2a", diffColor: "#256b2a"},
            {tag: "one point lost", result: "loss", diff: -1, resultColor: "#a03030", diffColor: "#a03030"}
        ]
    }

    function test_theHeaderInksTheResultAndRatingChange(data) {
        var review = openTwoMoveGame({result: data.result, rating_diff: data.diff, rated: true})
        compare(String(findChild(review, "reviewResult").color), data.resultColor)
        var change = findChild(review, "reviewRatingChange")
        verify(change.visible)
        compare(String(change.color), data.diffColor)
    }

    // The glyph after the shown move is drawn in its judgment's ink.
    function test_theJudgmentGlyphWearsItsJudgmentsInk_data() {
        return [
            {tag: "blunder", judgment: "Blunder", glyph: "??", ink: "#a03030"},
            {tag: "mistake", judgment: "Mistake", glyph: "?", ink: "#8f5200"},
            {tag: "inaccuracy", judgment: "Inaccuracy", glyph: "?!", ink: "#2a6487"}
        ]
    }

    function test_theJudgmentGlyphWearsItsJudgmentsInk(data) {
        var review = openTwoMoveGame({}, {analysis: [{eval_cp: 30, judgment: data.judgment,
                                                      judgment_comment: data.judgment + ". d4 was best.", best: "d2d4"}]})
        review.currentIndex = 1
        var glyph = findChild(review, "reviewPositionGlyph")
        verify(glyph.visible)
        compare(glyph.text, data.glyph)
        compare(String(glyph.color), data.ink)
    }

    // A cached evaluation stays shown, best move and all, while a later
    // lookup's wait holds the cloud back; a failed lookup reads in the error ink.
    function test_aCachedEvaluationOutlastsACloudPause() {
        var review = openTwoMoveGame()
        review.requestCloudEvaluation()
        var cached = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluation", request_id: cached.request_id, requested_fen: startFen,
                        evaluation: {depth: 24, knodes: 50, eval_cp: 10, best_line: ["e4", "e5"]}})
        compare(review.cloudEvaluationLabel(), "Cloud +0.1 · depth 24 · best 1. e4")
        var detail = findChild(review, "cloudSlotDetail")
        compare(detail.text, "best 1. e4")
        review.currentIndex = 1
        review.requestCloudEvaluation()
        var limited = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(String(detail.color), "#4a453b")
        endpoint.reply({type: "CloudEvaluationFailed", request_id: limited.request_id, requested_fen: e4,
                        message: "Lichess is limiting cloud evaluations.", retry_after_ms: 5000000})
        var notice = findChild(review, "reviewCloudNotice")
        compare(notice.text, "Lichess is limiting cloud evaluations.")
        compare(String(notice.color), "#a03030")
        review.currentIndex = 0
        compare(review.cloudEvaluationLabel(), "Cloud +0.1 · depth 24 · best 1. e4")
        verify(!notice.visible)
    }

    // A failed lookup that may be tried again leaves the cloud slot live.
    function test_aFailedCloudLookupCanBeTriedAgain() {
        var review = openTwoMoveGame()
        review.requestCloudEvaluation()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var detail = findChild(review, "cloudSlotDetail")
        compare(detail.text, "loading…")
        compare(String(detail.color), "#4a453b")
        endpoint.reply({type: "CloudEvaluationFailed", request_id: request.request_id, requested_fen: startFen,
                        message: "Cloud evaluation failed."})
        compare(detail.text, "try again")
        verify(findChild(review, "cloudEvaluationShortcut").enabled)
        compare(String(detail.color), "#1f1d19")
    }

    // A cloud reply for a position never asked about (one a review closed
    // since asked for) changes nothing, and throws nothing.
    function test_aCloudReplyForAPositionNeverAskedChangesNothing() {
        failOnWarning(/TypeError/)
        var review = openTwoMoveGame()
        for (var type of ["CloudEvaluation", "CloudEvaluationUnavailable", "CloudEvaluationFailed"]) {
            endpoint.reply({type: type, request_id: 99, requested_fen: e4, message: "Cloud evaluation failed.",
                            evaluation: {depth: 24, knodes: 50, eval_cp: 10, best_line: ["e5"]}})
            compare(review.cloudEvaluationByFen[e4], undefined)
        }
        review.currentIndex = 1
        compare(review.cloudEvaluationLabel(), "")
        verify(!findChild(review, "reviewCloudNotice").visible)
    }

    // A label with nothing to say takes no row.
    function test_emptyLabelsTakeNoRow() {
        var names = ["reviewOpponentRating", "reviewGameDetails", "reviewPositionGlyph", "reviewMoveJudgment",
                     "reviewOpeningName", "reviewCloudNotice", "variationRecoveryNotice", "variationSetAsideNotice",
                     "reviewVariationStorageStatus", "cloudSlotDetail", "reviewMenuDetails",
                     "reviewPlayerAnalysis", "reviewOpponentAnalysis"]
        function check(review, when) {
            for (var i = 0; i < names.length; i++) {
                var label = findChild(review, names[i])
                if (label && label.visible) verify(label.text.length > 0, names[i] + " " + when)
            }
        }
        var review = openReview({game_id: "bare", opponent_name: "Owl"}, {moves: ["e4", "e5"], fens: [startFen, e4, e5]})
        check(review, "at the start")
        review.showReviewOptions = true
        verify(waitForRendering(review))
        check(review, "in the options")
        review.showReviewOptions = false
        review.currentIndex = 1
        check(review, "after a move")
        review.beginExploration()
        check(review, "in Explore")
    }

    // The board's squares alternate as on a real board: a1 dark, h1 light.
    function test_theBoardSquaresAlternateFromADarkA1() {
        var review = openTwoMoveGame()
        var light = {a1: false, h1: true, a8: true, h8: false, e4: true, d4: false, e5: false, b2: false, c2: true}
        for (var square in light) compare(findChild(review, "boardSquare-" + square).isLight, light[square], square)
    }

    // A best line of a single move still opens in its dialog.
    function test_aOneMoveCloudLineOpens() {
        var review = openTwoMoveGame()
        review.requestCloudEvaluation()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluation", request_id: request.request_id, requested_fen: startFen,
                        evaluation: {depth: 30, knodes: 900, eval_cp: 20, best_line: ["e4"]}})
        var button = findChild(review, "cloudBestLineButton")
        verify(button.visible)
        button.clicked()
        tryVerify(function() { return findChild(review, "cloudBestLineDialog") !== null })
    }

    function sheetText(review, wanted) {
        var found = null
        function walk(item) {
            if (found) return
            if (item.text === wanted && item.hasOwnProperty("font")) { found = item; return }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(findChild(review, "reviewMoveList"))
        return found
    }

    // A one-move line already heads the sheet as "Candidate line", over "Game moves".
    function test_aOneMoveLineHeadsTheSheet() {
        var review = openTwoMoveGame()
        var candidate = sheetText(review, "Candidate line")
        var game = sheetText(review, "Game moves")
        verify(candidate && game)
        verify(!candidate.visible && !game.visible)
        review.currentIndex = 1
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: e4, fen: e4, legal_moves: [{from: "c7", to: "c5"}]})
        verify(!candidate.visible && !game.visible)
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: e4,
                        san: "c5", fen: c5, legal_moves: []})
        verify(candidate.visible)
        verify(game.visible)
    }

    // A game of no moves has no "Game moves" under its line.
    function test_aLineFromAMovelessGameHasNoGameMovesHeading() {
        var review = openReview({game_id: "no-moves", opponent_name: "Owl"}, {moves: [], fens: [startFen]})
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen, legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.requestExplorationMove("e2", "e4"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: startFen,
                        san: "e4", fen: e4, legal_moves: []})
        verify(sheetText(review, "Candidate line").visible)
        verify(!sheetText(review, "Game moves").visible)
    }

    // Each move shown is on the sheet's page, whichever side played it; a
    // one-move line from a later page turns the sheet back to the line.
    function test_theSheetShowsEachShownMove() {
        var blackToMove = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 1 1"
        var moves = []
        var fens = [startFen]
        for (var i = 0; i < 60; i++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
            fens.push(i % 2 === 0 ? blackToMove : startFen)
        }
        var review = openReview({game_id: "every-move", opponent_name: "Owl"}, {moves: moves, fens: fens})
        var pager = findChild(review, "reviewMoveList")
        verify(pager.pageCount > 2)
        function currentShown() {
            var found = rows(review, "archiveMoveRow").filter(function(row) {
                return findChild(row, "whiteMoveCell").isCurrent || findChild(row, "blackMoveCell").isCurrent
            })
            return found.length === 1 && shownHeight(found[0]) === found[0].height
        }
        for (var index = 1; index <= 60; index++) {
            review.currentIndex = index
            // The reveal runs once layout settles; look after it.
            wait(0)
            verify(currentShown(), "move " + index + " on the shown page")
        }
        review.currentIndex = 40
        tryVerify(function() { return pager.currentPage > 1 })
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: review.exploreFen, legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.requestExplorationMove("e2", "e4"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: review.exploreFen,
                        san: "e4", fen: e4, legal_moves: []})
        compare(review.variationMoves, ["e4"])
        tryCompare(pager, "currentPage", 1)
    }

    // The best line's node count is in the largest whole unit it reaches,
    // to one decimal.
    function test_theBestLineCountsItsNodes_data() {
        return [{tag: "999k", knodes: 999, text: "999k nodes"},
                {tag: "1.0M", knodes: 1000, text: "1.0M nodes"},
                {tag: "1.1M", knodes: 1051, text: "1.1M nodes"},
                {tag: "1.0B", knodes: 1000000, text: "1.0B nodes"},
                {tag: "1.1B", knodes: 1050001, text: "1.1B nodes"}]
    }

    function test_theBestLineCountsItsNodes(data) {
        var review = openReview({game_id: "nodes", opponent_name: "Owl"}, {moves: ["e4"], fens: [startFen, e4]})
        click(findChild(review, "cloudEvaluationShortcut"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestCloudEvaluation")
        endpoint.reply({type: "CloudEvaluation", request_id: request.request_id, requested_fen: startFen,
                        evaluation: {depth: 40, knodes: data.knodes, eval_cp: 18, best_line: ["e4"]}})
        click(findChild(review, "cloudBestLineButton"))
        var dialog = findChild(review, "cloudBestLineDialog")
        verify(dialog.visible)
        compare(findChild(dialog, "cloudBestLineDetails").text, "+0.2 · depth 40 · " + data.text)
    }

    // Choosing a Review option closes the options; the explorer it opens
    // closes when dismissed.
    function test_choosingAReviewOptionClosesTheOptions() {
        var review = openReview({game_id: "options", opponent_name: "Owl"}, {moves: ["e4"], fens: [startFen, e4]})
        var menu = findChild(review, "reviewMenuButton")
        click(menu)
        verify(review.showReviewOptions)
        click(findChild(review, "openOpeningExplorerButton"))
        verify(!review.showReviewOptions)
        verify(review.showOpeningExplorer)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestOpeningExplorer")
        findChild(review, "openingExplorerDialog").dismissed()
        verify(!review.showOpeningExplorer)

        click(menu)
        verify(review.showReviewOptions)
        click(findChild(review, "requestCloudEvaluationButton"))
        verify(!review.showReviewOptions)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestCloudEvaluation")

        click(menu)
        verify(review.showReviewOptions)
        click(findChild(review, "flipBoardButton"))
        verify(!review.showReviewOptions)
        verify(review.manualFlip)

        click(menu)
        verify(review.showReviewOptions)
        click(findChild(review, "openPgnExportButton"))
        verify(!review.showReviewOptions)
        compare(screen.item, review)
    }

    function test_scoreSheetPairsMovesAndKeepsTouchTargetRows() {
        var review = openReview({game_id: "sheet", opponent_name: "Owl"}, longGame(40))
        var sheet = rows(review, "archiveMoveRow")
        compare(sheet.length, 20)
        var pager = findChild(review, "reviewMoveList")
        compare(pager.pairsPerLine, 2)
        // Two numbered pairs per line, read left to right.
        var first = sheet[0].mapToItem(pager, 0, 0)
        var second = sheet[1].mapToItem(pager, 0, 0)
        var third = sheet[2].mapToItem(pager, 0, 0)
        compare(first.y, second.y)
        verify(second.x > first.x)
        verify(third.y > first.y)
        for (var i = 0; i < sheet.length; i++) {
            verify(sheet[i].hasClock)
            compare(sheet[i].height, 96)
            verify(findChild(sheet[i], "whiteMoveCell").width >= 96)
        }
        // Three lines of the sheet fit beside a board as large as the live
        // one (content width, whole-pixel squares).
        verify(pager.pageHeight >= 3 * 96)
        compare(findChild(review, "boardSquare-a8").width, 110)
    }

    // A rule stands between the pairs of a line, as on a printed score
    // sheet, and none before a line's first pair: in the game's moves and in
    // a candidate line alike.
    function test_aRuleSeparatesThePairsOfALine() {
        function ruled(row) {
            var rules = []
            for (var i = 0; i < row.children.length; i++) {
                var item = row.children[i]
                if (item.width === 2 && item.height === row.height) rules.push(item)
            }
            compare(rules.length, 1, "one column rule a pair")
            return rules[0].visible
        }
        var review = openReview({game_id: "rules", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4", "e5", "Nf3"], fens: [startFen, e4, e5, nf3]})
        compare(findChild(review, "reviewMoveList").pairsPerLine, 2)
        var sheet = rows(review, "archiveMoveRow")
        compare(sheet.length, 2)
        compare(sheet.map(ruled), [false, true])
        exploreC5Nf3(review)
        var candidate = rows(review, "candidateMoveRow")
        compare(candidate.length, 2)
        compare(candidate.map(ruled), [false, true])
    }

    // The menu offers PGN export only for a game Lichess named and with an
    // exporter to hand it to, and the opening explorer only while the review
    // is open with the backend.
    function test_theMenuOffersOnlyWhatCanBeDone() {
        var review = openReview({game_id: "menu-offers", opponent_name: "Owl"}, longGame(4))
        click(findChild(review, "reviewMenuButton"))
        verify(review.showReviewOptions)
        var exportButton = findChild(review, "openPgnExportButton")
        var explorer = findChild(review, "openOpeningExplorerButton")
        verify(exportButton.visible)
        verify(explorer.enabled)

        var exporter = review.openPgnExport
        review.openPgnExport = undefined
        verify(!exportButton.visible, "no exporter")
        review.openPgnExport = exporter
        var gameId = review.pgnGameId
        review.pgnGameId = ""
        verify(!exportButton.visible, "no game")
        review.pgnGameId = gameId
        verify(exportButton.visible)

        var reviewId = review.reviewRequestId
        verify(reviewId > 0)
        review.reviewRequestId = 1
        verify(explorer.enabled, "any review the backend opened")
        review.reviewRequestId = 0
        verify(!explorer.enabled, "a review the backend no longer holds")
        review.reviewRequestId = reviewId
        verify(explorer.enabled)
    }

    function test_stepsTurnWholeSheetPagesAndJumpToTheEnds() {
        var review = openReview({game_id: "pages", opponent_name: "Owl"}, longGame(60))
        var pager = findChild(review, "reviewMoveList")
        verify(pager.pageCount > 2)
        var last = findChild(review, "reviewLastButton")
        var first = findChild(review, "reviewFirstButton")
        var next = findChild(review, "reviewNextButton")
        var previous = findChild(review, "reviewPreviousButton")
        verify(!first.enabled && !previous.enabled && next.enabled && last.enabled)
        click(last)
        compare(review.currentIndex, 60)
        verify(first.enabled && previous.enabled && !next.enabled && !last.enabled)
        tryCompare(pager, "currentPage", pager.pageCount)
        click(first)
        compare(review.currentIndex, 0)
        tryCompare(pager, "contentY", 0)
        // Stepping past the page edge turns to a page start, never mid-line.
        for (var step = 0; step < 16; step++) click(next)
        compare(review.currentIndex, 16)
        tryVerify(function() { return pager.currentPage === 2 })
        verify(pager.effectivePageStops.indexOf(pager.contentY) >= 0)
        click(previous)
        compare(review.currentIndex, 15)
    }

    function test_sheetPagesShowWholeLinesOnce_data() {
        // Odd pair counts leave a half line and a short last page.
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696, plies: 54},
            {tag: "Paper Pro", width: 1620, height: 2160, plies: 90}
        ]
    }

    function test_sheetPagesShowWholeLinesOnce(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "whole-lines", opponent_name: "Owl"}, longGame(data.plies))
        var pager = findChild(review, "reviewMoveList")
        var paged = verifyWholeLinePages(review)
        // The short last page starts on a line and ends on the game's last pair.
        compare(pager.contentY, pager.effectivePageStops[pager.pageCount - 1])
        compare(paged.pageOf[paged.items.length - 1], pager.pageCount)
        var first = findChild(review, "reviewFirstButton")
        click(findChild(review, "reviewLastButton"))
        tryCompare(pager, "currentPage", pager.pageCount)
        verify(findChild(paged.items[paged.items.length - 1], "blackMoveCell").isCurrent)
        click(first)
        compare(findChild(review, "reviewPositionStatus").text, "Starting position")
        tryCompare(pager, "contentY", 0)
        verify(shownHeight(paged.items[0]) === paged.items[0].height)
    }

    // Explore puts a "Candidate line" and a "Game moves" section on the
    // sheet. Their headings are shorter than a line, so page breaks leave
    // the 96 px grid; two candidate lines bring "Game moves" to page 1's foot.
    function test_exploreSheetPagesShowWholeLinesAndKeepHeadingsWithMoves() {
        var review = openReview({game_id: "explore-lines", opponent_name: "Owl"}, longGame(40))
        review.beginExploration()
        var line = [["e2", "e4", "e4"], ["e7", "e5", "e5"], ["d2", "d4", "d4"],
                    ["d7", "d5", "d5"], ["c2", "c4", "c4"], ["c7", "c6", "c6"]]
        function legal(ply) {
            return ply < line.length ? [{from: line[ply][0], to: line[ply][1]}] : []
        }
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: review.exploreFen, legal_moves: legal(0)})
        for (var ply = 0; ply < line.length; ply++) {
            verify(review.requestExplorationMove(line[ply][0], line[ply][1]))
            // Distinct from every game position, so the move starts a line.
            var fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR " + (ply % 2 ? "w" : "b") +
                " KQkq - 0 " + (ply + 2)
            endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                            from_fen: review.exploreFen, san: line[ply][2], fen: fen, legal_moves: legal(ply + 1)})
        }
        compare(review.variationMoves.length, line.length)
        verify(waitForRendering(review))
        var pager = findChild(review, "reviewMoveList")
        // The current candidate move shows: the sheet opens on page 1.
        compare(pager.currentPage, 1)
        var paged = verifyWholeLinePages(review)
        var heading = -1
        for (var i = 0; i < paged.items.length; i++) {
            if (paged.items[i].text === "Game moves") heading = i
        }
        verify(heading > 0)
        compare(paged.items[heading + 1].objectName, "archiveMoveRow")
        // A heading never ends a page on its own: it shows with its first line.
        compare(paged.pageOf[heading], paged.pageOf[heading + 1])
        compare(paged.pageOf[0], 1)
        compare(paged.items[0].text, "Candidate line")
    }

    function test_boardStaysPutWhileThePanelChanges() {
        var analysis = [{eval_cp: 20},
                        {eval_cp: 90, judgment: "Mistake", judgment_comment: "Mistake. Nc6 was best."},
                        {eval_cp: 300, judgment: "Blunder", judgment_comment: "Blunder. Nc6 was best."}]
        var review = openReview({game_id: "panel", opponent_name: "Owl", your_color: "white", result: "win",
                                 opening_name: "King's Knight Opening", rated: true, speed: "blitz",
                                 your_analysis: {accuracy: 90, mistakes: 1, blunders: 0}},
                                longGame(30, {analysis: analysis}))
        var square = findChild(review, "boardSquare-a8")
        var origin = square.mapToItem(review, 0, 0)
        var size = square.width
        var pager = findChild(review, "reviewMoveList")
        var sheetTop = pager.mapToItem(review, 0, 0).y
        var status = findChild(review, "reviewPositionStatus")
        compare(status.text, "Starting position")
        compare(findChild(review, "reviewOpeningName").text, "King's Knight Opening")
        verify(findChild(review, "reviewOpeningName").visible)
        compare(findChild(review, "reviewArchiveEval").text, "Accuracy 90%")

        for (var index = 1; index <= 3; index++) {
            review.currentIndex = index
            compare(square.mapToItem(review, 0, 0), origin)
            compare(square.width, size)
            compare(pager.mapToItem(review, 0, 0).y, sheetTop)
        }
        compare(status.text, "2. Ng1")
        compare(findChild(review, "reviewPositionGlyph").text, "??")
        compare(findChild(review, "reviewArchiveEval").text, "+3.0")
        compare(findChild(review, "reviewMoveJudgment").text, "Blunder. Nc6 was best.")
        verify(!findChild(review, "reviewOpeningName").visible)
        review.currentIndex = 2
        compare(status.text, "1… Nf6")
        compare(findChild(review, "reviewPositionGlyph").text, "?")
        review.showCoordinates = false
        compare(square.mapToItem(review, 0, 0), origin)
        compare(pager.mapToItem(review, 0, 0).y, sheetTop)
    }

    // Lichess's longest opening names (chess-openings, 99 characters) run
    // past the panel's line on every canvas. The line is cut between words,
    // as History's cards cut it, never inside one; Review options keep the
    // whole name.
    function test_aLongOpeningIsCutBetweenWords_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro Move turned", width: 1696, height: 954}
        ]
    }

    function test_aLongOpeningIsCutBetweenWords(data) {
        width = data.width
        height = data.height
        var name = "Queen's Pawn Game: Accelerated London System, Steinitz Countergambit, Morris Countergambit Accepted"
        var review = openReview({game_id: "opening", opponent_name: "Owl", opening_name: name}, longGame(4))
        var line = findChild(review, "reviewOpeningName")
        verify(line.visible)
        verify(line.text !== name)
        compare(line.text.charAt(line.text.length - 1), "\u2026")
        var kept = line.text.slice(0, -1)
        compare(name.indexOf(kept), 0)
        verify(/[ ,]/.test(name.charAt(kept.length)), "cut at a word's end: " + line.text)
        verify(!line.truncated, "fits without Qt's own elide: " + line.text)
        compare(line.lineCount, 1)
        review.showReviewOptions = true
        var details = findChild(review, "reviewMenuDetails")
        verify(details.visible)
        verify(details.text.indexOf(name) !== -1)
    }

    // Text lays some names out a little wider than their font's measure:
    // "Alekhine Defense: Buckley Attack" ended in Qt's own "…" (inside a
    // word) with exactly its measured width (272 of Lichess's 7,108 names
    // and cuts do, none with a pixel more; round 231). At the edge of its
    // room the line is the whole name or a cut between words, never Qt's.
    TextMetrics { id: edgeOpening }

    function test_anOpeningAtTheEdgeOfItsLineIsNeverElidedByQt() {
        var names = ["Alekhine Defense: Buckley Attack", "Alekhine Defense: Four Pawns Attack", "Amazon Attack"]
        for (var n = 0; n < names.length; ++n) {
            if (n > 0) app.navigateTo("GameHistoryScreen.qml")
            var review = openReview({game_id: "edge" + n, opponent_name: "Owl", opening_name: names[n]}, longGame(4))
            var line = findChild(review, "reviewOpeningName")
            verify(line.visible)
            edgeOpening.font = line.font
            edgeOpening.text = names[n]
            var steps = [0, 0.25, 0.5, 1, 1.5, 2, 3]
            for (var s = 0; s < steps.length; ++s) {
                line.width = edgeOpening.advanceWidth + steps[s]
                verify(waitForRendering(line))
                verify(!line.truncated, "'" + line.text + "' elided by Qt in " + line.width + " px")
                if (line.text !== names[n]) {
                    compare(line.text.charAt(line.text.length - 1), "\u2026")
                    var kept = line.text.slice(0, -1)
                    compare(names[n].indexOf(kept), 0)
                    verify(/[ ,:]/.test(names[n].charAt(kept.length)), "cut at a word's end: " + line.text)
                }
            }
        }
    }

    // A landscape surface (the reMarkable UI turns with a Type Folio) puts
    // the board at the left and the header, navigation, position panel and
    // score sheet in a panel beside it; the sheet still pages whole lines.
    function test_aLandscapeReviewPutsTheBoardBesideThePanel_data() {
        return [
            {tag: "Paper Pro Move", width: 1696, height: 954},
            {tag: "Paper Pro", width: 2160, height: 1620},
            {tag: "reMarkable 2", width: 1872, height: 1404}
        ]
    }

    function test_aLandscapeReviewPutsTheBoardBesideThePanel(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "landscape", opponent_name: "Owl"}, longGame(54))
        verify(review.sideLayout)
        var theme = reviewTheme
        var a8 = findChild(review, "boardSquare-a8")
        var h1 = findChild(review, "boardSquare-h1")
        var origin = a8.mapToItem(review, 0, 0)
        var boardRight = h1.mapToItem(review, h1.width, 0).x
        var boardBottom = h1.mapToItem(review, 0, h1.height).y
        compare(a8.width, Math.floor(a8.width))
        compare(origin.x, theme.pageSideMargin)
        compare(origin.y, theme.spacingXs)
        verify(boardBottom <= review.height)
        verify(a8.width * 8 > review.stackedBoardRoom)
        // It takes the whole room beside the panel's narrowest width, in
        // whole-pixel squares.
        var room = Math.min(review.height - 2 * theme.spacingXs,
                            review.width - 3 * theme.pageSideMargin - theme.reviewSidePanelMinWidth)
        verify(a8.width * 8 > room - 8, "board " + a8.width * 8 + " in a room of " + room)
        verify(a8.coordinateFontSize >= theme.fontSmall)

        var pager = findChild(review, "reviewMoveList")
        var panel = [findChild(review, "reviewResult"), findChild(review, "reviewMenuButton"),
                     findChild(review, "reviewPositionPanel"), pager]
        for (var i = 0; i < panel.length; i++) {
            var x = panel[i].mapToItem(review, 0, 0).x
            verify(Math.abs(x - (boardRight + theme.pageSideMargin)) < 0.5, "panel item " + i + " at " + x)
        }
        var sheetRight = pager.mapToItem(review, pager.width, 0).x
        fuzzyCompare(sheetRight, review.width - theme.pageSideMargin, 0.5)
        verify(pager.width >= theme.reviewSidePanelMinWidth - 0.5)
        verify(pager.pairsPerLine >= 2)
        for (var name of ["reviewMenuButton", "beginExplorationButton", "reviewFirstButton",
                          "reviewPreviousButton", "reviewNextButton", "reviewLastButton"]) {
            var button = findChild(review, name)
            verify(button && button.visible, name)
            verify(button.width >= theme.touchTarget - 0.5, name + " is " + button.width + " px wide")
        }

        verifyWholeLinePages(review)
        for (var index = 1; index <= 3; index++) {
            review.currentIndex = index
            compare(a8.mapToItem(review, 0, 0), origin)
        }

        // The board still takes Explore's taps.
        review.currentIndex = 0
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: startFen, legal_moves: [{from: "e2", to: "e4"}]})
        var e2 = findChild(review, "boardSquare-e2")
        mouseClick(e2, e2.width / 2, e2.height / 2)
        compare(review.selectedSquare, "e2")
        verify(findChild(review, "boardSquare-e4").isLegalDestination)
    }

    // Whichever arrangement gives the larger board wins: the portrait
    // canvases keep the stack.
    function test_portraitReviewKeepsTheStack_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro", width: 1620, height: 2160},
            {tag: "reMarkable 2", width: 1404, height: 1872}
        ]
    }

    function test_portraitReviewKeepsTheStack(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "portrait", opponent_name: "Owl"}, longGame(30))
        verify(!review.sideLayout)
        var a8 = findChild(review, "boardSquare-a8").mapToItem(review, 0, 0)
        var pager = findChild(review, "reviewMoveList")
        verify(pager.mapToItem(review, 0, 0).y > a8.y + findChild(review, "boardSquare-a8").width * 8)
        compare(pager.mapToItem(review, 0, 0).x, reviewTheme.pageSideMargin)
        // The stack keeps the 22 px label floor its small squares can hold.
        var square = findChild(review, "boardSquare-a8")
        compare(square.coordinateFontSize, Math.max(22, Math.round(square.width * 0.28)))
    }

    // Where the height bounds the stacked board, the board takes every
    // whole step of it: the score sheet keeps its reserved lines and less
    // than one more board step (the board grows in eights).
    function test_aHeightBoundBoardLeavesTheSheetOnlyItsLines_data() {
        return [
            {tag: "Paper Pro", width: 1620, height: 2160},
            {tag: "reMarkable 2", width: 1404, height: 1872}
        ]
    }

    function test_aHeightBoundBoardLeavesTheSheetOnlyItsLines(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "bound", opponent_name: "Owl"}, longGame(30))
        verify(!review.sideLayout)
        var grid = findChild(review, "boardSquare-a8").parent
        verify(grid.width < review.width - 2 * reviewTheme.pageSideMargin - 8,
               "board " + grid.width + " is bound by the height")
        var pager = findChild(review, "reviewMoveList")
        verify(pager.height >= pager.reservedHeight, "sheet " + pager.height + " under " + pager.reservedHeight)
        verify(pager.height - pager.reservedHeight < 8,
               "sheet " + pager.height + " keeps a board step past its " + pager.reservedHeight)
    }

    // The navigation strip's slots run from edge to edge, in Explore as
    // out of it, and Exit is Explore's highlighted button.
    function test_theNavigationStripRunsEdgeToEdge_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro", width: 1620, height: 2160},
            {tag: "reMarkable 2", width: 1404, height: 1872},
            {tag: "Paper Pro Move turned", width: 1696, height: 954}
        ]
    }

    function test_theNavigationStripRunsEdgeToEdge(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "strip", opponent_name: "Owl"}, longGame(30))
        function checkRow(row, label) {
            var left = Infinity
            var right = -Infinity
            for (var i = 0; i < row.children.length; i++) {
                var item = row.children[i]
                if (!item.visible || item.width <= 0) continue
                left = Math.min(left, item.x)
                right = Math.max(right, item.x + item.width)
            }
            compare(left, 0, label + " starts at the strip's edge")
            verify(Math.abs(right - row.width) < 0.5, label + " ends at " + right + " of " + row.width)
        }
        // The arrows are icons alone; the buttons beside them keep their words.
        function checkArrows(names) {
            for (var name of names) {
                var arrow = findChild(review, name)
                verify(arrow.visible && arrow.hasIcon && !arrow.showsLabel, name + " shows only its icon")
            }
        }
        checkRow(findChild(review, "reviewMenuButton").parent, "review row")
        checkArrows(["reviewFirstButton", "reviewPreviousButton", "reviewNextButton", "reviewLastButton"])
        verify(findChild(review, "reviewMenuButton").showsLabel)
        click(findChild(review, "beginExplorationButton"))
        verify(review.exploreMode)
        var exit = findChild(review, "stopExplorationButton")
        checkRow(exit.parent, "Explore row")
        checkArrows(["variationLineStartButton", "previousVariationPositionButton",
                     "nextVariationPositionButton", "variationLineEndButton"])
        verify(exit.highlighted && exit.showsLabel)
    }

    // Turning the tablet with Review open moves the panel beside the board
    // and back, whichever side changes first. The panel's place once read
    // the stacked board's width, which follows the panel, and stayed over
    // the board after the turn.
    function test_turningAnOpenReviewMovesThePanelBesideTheBoard_data() {
        var rows = []
        var devices = [{name: "Paper Pro Move", w: 954, h: 1696}, {name: "reMarkable 2", w: 1404, h: 1872},
                       {name: "Paper Pro", w: 1620, h: 2160}]
        for (var d of devices) for (var toLandscape of [true, false]) for (var widthFirst of [true, false])
            rows.push({tag: d.name + (toLandscape ? " to landscape" : " to portrait") + (widthFirst ? ", width first" : ", height first"),
                       w: d.w, h: d.h, toLandscape: toLandscape, widthFirst: widthFirst})
        return rows
    }

    function test_turningAnOpenReviewMovesThePanelBesideTheBoard(data) {
        width = data.toLandscape ? data.w : data.h
        height = data.toLandscape ? data.h : data.w
        var review = openReview({game_id: "turning", opponent_name: "Owl"}, longGame(40))
        verify(review.sideLayout !== data.toLandscape)
        if (data.widthFirst) {
            width = data.toLandscape ? data.h : data.w
            height = data.toLandscape ? data.w : data.h
        } else {
            height = data.toLandscape ? data.w : data.h
            width = data.toLandscape ? data.h : data.w
        }
        compare(review.sideLayout, data.toLandscape)
        // The panel's column and the grid's squares are placed at the next
        // polish.
        verify(waitForRendering(review))
        var theme = reviewTheme
        var grid = findChild(review, "boardSquare-a8").parent
        var gridRect = grid.mapToItem(review, 0, 0)
        var panelLeft = data.toLandscape ? gridRect.x + grid.width + theme.pageSideMargin : theme.pageSideMargin
        for (var name of ["reviewResult", "reviewMenuButton", "reviewPositionPanel", "reviewMoveList"]) {
            var x = findChild(review, name).mapToItem(review, 0, 0).x
            verify(Math.abs(x - panelLeft) < 0.5, name + " at " + x + ", panel at " + panelLeft)
        }
        if (!data.toLandscape) {
            var pager = findChild(review, "reviewMoveList")
            verify(pager.mapToItem(review, 0, 0).y >= gridRect.y + grid.height - 0.5,
                   "score sheet at " + pager.mapToItem(review, 0, 0).y + ", board to " + (gridRect.y + grid.height))
        }
    }

    // The notice that earlier saved variations were kept aside wraps in the
    // position panel, shown whole, with the board in place and the sheet
    // still paging whole lines, upright and turned.
    function test_aSetAsideNoticeShowsWhole_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro Move turned", width: 1696, height: 954},
            {tag: "reMarkable 2 turned", width: 1872, height: 1404}
        ]
    }

    function test_aSetAsideNoticeShowsWhole(data) {
        width = data.width
        height = data.height
        var review = openReview({game_id: "aside", opponent_name: "Owl"}, longGame(80))
        var square = findChild(review, "boardSquare-a8")
        var origin = square.mapToItem(review, 0, 0)
        var size = square.width
        var notice = findChild(review, "variationSetAsideNotice")
        verify(!notice.visible)
        review.variationSetAsideNotice = review.crowdedSetAsideNotice
        verify(waitForRendering(review))
        verify(notice.visible && notice.lineCount >= 2)
        fuzzyCompare(shownHeight(notice), notice.height, 0.5)
        var bottom = notice.mapToItem(review, 0, notice.height).y
        verify(bottom <= review.height, "the notice ends at " + bottom)
        compare(square.mapToItem(review, 0, 0), origin)
        compare(square.width, size)
        var pager = findChild(review, "reviewMoveList")
        verify(pager.mapToItem(review, 0, 0).y >= bottom - 0.5)
        verify(pager.mapToItem(review, 0, pager.height).y <= review.height + 0.5)
        verifyWholeLinePages(review)
    }

    function test_headerSummarizesWithoutWrapping() {
        var review = openReview({game_id: "header", opponent_name: "a_very_long_username_indeed",
                                 opponent_rating: 1988, your_color: "white", result: "draw", rating_diff: -12,
                                 termination: "Stalemate", rated: true, speed: "classical",
                                 opening_name: "Italian Game: Giuoco Pianissimo, Italian Four Knights Variation",
                                 created_at_ms: 1795500619000}, {moves: [], fens: [startFen]})
        var details = findChild(review, "reviewGameDetails")
        compare(details.text, "Rated Classical · Stalemate · " +
            Qt.formatDate(new Date(1795500619000), "d MMM yyyy"))
        compare(details.lineCount, 1)
        verify(findChild(review, "reviewOpponentRating").visible)
        compare(findChild(review, "reviewRatingChange").text, "\u221212")
        var back = findChild(app, "topBarBackButton")
        verify(back.height >= 96 && back.width >= 96)
        // The complete label, opening included, stays available in the menu.
        compare(findChild(review, "reviewMenuDetails").text, review.gameDetailsLabel())
        verify(review.gameDetailsLabel().indexOf("Italian Game") >= 0)
    }

    function test_cloudSlotRequestsThenOpensTheBestLine() {
        var review = openReview({game_id: "cloud", opponent_name: "Owl"},
                                {moves: ["e4"], fens: [startFen, e4]})
        var shortcut = findChild(review, "cloudEvaluationShortcut")
        var bestLine = findChild(review, "cloudBestLineButton")
        var notice = findChild(review, "reviewCloudNotice")
        verify(shortcut.visible && shortcut.enabled && !bestLine.visible)
        compare(shortcut.text, "Cloud eval")
        compare(review.cloudSlotDetail(), "")
        click(shortcut)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestCloudEvaluation")
        compare(request.fen, startFen)
        compare(review.cloudSlotDetail(), "loading…")
        verify(!shortcut.enabled)
        // The slot reports progress; the panel row stays free for the judgment.
        verify(!notice.visible)
        endpoint.reply({type: "CloudEvaluation", request_id: request.request_id, requested_fen: startFen,
                        evaluation: {depth: 31, knodes: 9000, eval_cp: 18, best_line: ["e4", "e5", "Nf3"]}})
        verify(!shortcut.visible && bestLine.visible)
        compare(bestLine.text, "Cloud +0.2")
        compare(findChild(bestLine, "cloudBestLineDetail").text, "best 1. e4")
        verify(!notice.visible)
        click(bestLine)
        var dialog = findChild(review, "cloudBestLineDialog")
        verify(dialog && dialog.visible)
        compare(findChild(dialog, "cloudBestLineDetails").text, "+0.2 · depth 31 · 9.0M nodes")
        review.showCloudLine = false
        review.goNext()
        verify(shortcut.visible && shortcut.enabled)
        click(shortcut)
        request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluationUnavailable", request_id: request.request_id, requested_fen: e4})
        compare(shortcut.text, "Cloud eval")
        compare(review.cloudSlotDetail(), "not cached")
        verify(!shortcut.enabled)
        // Each position keeps its own cloud state.
        review.goPrev()
        verify(bestLine.visible && !shortcut.visible)
        review.goNext()
        verify(shortcut.visible && !shortcut.enabled)
        compare(review.cloudSlotDetail(), "not cached")
    }

    function test_exploreChevronsWalkTheCandidateLine() {
        var review = openReview({game_id: "explore", opponent_name: "Owl"}, {moves: [], fens: [startFen]})
        review.beginExploration()
        function position(fen, legal) {
            endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                            requested_fen: review.exploreFen, fen: fen, legal_moves: legal})
        }
        function move(from, to, san, fen, legal) {
            verify(review.requestExplorationMove(from, to))
            endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                            from_fen: review.exploreFen, san: san, fen: fen, legal_moves: legal})
        }
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4, [{from: "e7", to: "e5"}, {from: "c7", to: "c5"}])
        move("e7", "e5", "e5", e5, [{from: "g1", to: "f3"}])
        move("g1", "f3", "Nf3", nf3, [])
        compare(findChild(review, "reviewExploreOrigin").text, "Line from the starting position · 3 moves")

        var start = findChild(review, "variationLineStartButton")
        var previous = findChild(review, "previousVariationPositionButton")
        var next = findChild(review, "nextVariationPositionButton")
        verify(!next.enabled)
        click(previous)
        compare(review.variationMoves, ["e4", "e5"])
        position(e5, [{from: "g1", to: "f3"}])
        verify(next.enabled)
        click(next)
        compare(review.variationMoves, ["e4", "e5", "Nf3"])
        compare(review.currentFen(), nf3)
        position(nf3, [])
        verify(!next.enabled)

        click(start)
        compare(review.variationMoves, [])
        compare(review.currentFen(), startFen)
        position(startFen, [{from: "e2", to: "e4"}])
        click(next)
        compare(review.variationMoves, ["e4"])
        position(e4, [{from: "e7", to: "e5"}, {from: "c7", to: "c5"}])
        // Replaying the move ahead keeps the rest of the line...
        move("e7", "e5", "e5", e5, [{from: "g1", to: "f3"}])
        verify(next.enabled)
        click(previous)
        position(e4, [{from: "e7", to: "e5"}, {from: "c7", to: "c5"}])
        // ...while a different move starts a new history.
        move("c7", "c5", "c5", c5, [])
        verify(!next.enabled)
        compare(review.variationMoves, ["e4", "c5"])

        click(findChild(review, "showVariationsButton"))
        var dialog = findChild(review, "variationDialog")
        compare(findChild(dialog, "variationStartRow").title, "Starting position")
        compare(findChild(dialog, "variationLine-2").title, "1. e4 e5 2. Nf3")
        compare(findChild(dialog, "variationLine-3").title, "1. e4 c5")
    }

    function exploreC5Nf3(review) {
        var c5nf3 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        review.currentIndex = 1
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: e4,
                        legal_moves: [{from: "c7", to: "c5"}, {from: "e7", to: "e5"}]})
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: review.exploreFen, san: "c5", fen: c5, legal_moves: [{from: "g1", to: "f3"}]})
        verify(review.requestExplorationMove("g1", "f3"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: review.exploreFen, san: "Nf3", fen: c5nf3, legal_moves: []})
        compare(review.variationMoves, ["c5", "Nf3"])
    }

    // Inside a line, the game move the line grew from stays outlined; tapping
    // it goes back to that game position like any other game move, even
    // though the game's index does not change.
    function test_tappingTheOutlinedGameMoveLeavesTheLine() {
        var review = openReview({game_id: "explore-root-tap", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4", "e5", "Nf3"], fens: [startFen, e4, e5, nf3]})
        exploreC5Nf3(review)
        var root = findChild(rows(review, "archiveMoveRow")[0], "whiteMoveCell")
        verify(root.isCurrent)
        var sent = endpoint.sentMessages.length
        mouseClick(root, root.width / 2, root.height / 2)
        compare(review.currentIndex, 1)
        verify(review.exploreMode)
        compare(review.variationMoves, [])
        compare(review.exploreForwardNodes.length, 0)
        compare(review.currentFen(), e4)
        var request = endpoint.sentMessages.slice(sent).filter(function(message) {
            return message.type === "RequestAnalysisPosition"
        })
        compare(request.length, 1)
        compare(request[0].fen, e4)
    }

    // The steps Next would walk again show muted after the current move, so
    // a line's root says Next leads into the line, not the game's move.
    function test_aLinesRootShowsTheMovesNextWalksAgain() {
        var review = openReview({game_id: "explore-ahead", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4", "e5", "Nf3"], fens: [startFen, e4, e5, nf3]})
        exploreC5Nf3(review)
        function cells() {
            var candidate = rows(review, "candidateMoveRow")
            compare(candidate.length, 2)
            return {c5: findChild(candidate[0], "blackMoveCell"), nf3: findChild(candidate[1], "whiteMoveCell")}
        }
        var line = cells()
        verify(!line.c5.ahead && !line.nf3.ahead)
        verify(line.nf3.isCurrent)

        click(findChild(review, "variationLineStartButton"))
        compare(review.variationMoves, [])
        line = cells()
        compare(line.c5.moveData.san, "c5")
        compare(line.nf3.moveData.san, "Nf3")
        verify(line.c5.ahead && line.nf3.ahead)
        verify(!line.c5.isCurrent && !line.nf3.isCurrent)
        // Muted like the move numbers, which use the theme's muted ink.
        var muted = String(findChild(rows(review, "candidateMoveRow")[0], "moveNumberLabel").color)
        compare(String(findChild(line.c5, "moveSanText").color), muted)

        click(findChild(review, "nextVariationPositionButton"))
        line = cells()
        verify(line.c5.isCurrent && !line.c5.ahead)
        verify(line.nf3.ahead)
        verify(String(findChild(line.c5, "moveSanText").color) !== muted)
        compare(String(findChild(line.nf3, "moveSanText").color), muted)

        click(findChild(review, "variationLineEndButton"))
        line = cells()
        verify(!line.c5.ahead && !line.nf3.ahead)
        verify(line.nf3.isCurrent)

        // Taking a game move leaves the line: nothing ahead to show.
        var gameMove = findChild(rows(review, "archiveMoveRow")[0], "blackMoveCell")
        mouseClick(gameMove, gameMove.width / 2, gameMove.height / 2)
        tryVerify(function() { return rows(review, "candidateMoveRow").length === 0 })
    }

    // Stepped back out of a line at a game position, Explore's chevrons walk
    // the line again (Lichess resets to the game's move there). The game's
    // own move is one tap away in Game moves, and taking it keeps the line in Lines.
    function test_aGameMoveTapLeavesALineSteppedBackOutOf() {
        var review = openReview({game_id: "explore-fork", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4", "e5", "Nf3"], fens: [startFen, e4, e5, nf3]})
        review.currentIndex = 1
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: e4,
                        legal_moves: [{from: "c7", to: "c5"}, {from: "e7", to: "e5"}]})
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: review.exploreFen, san: "c5", fen: c5, legal_moves: []})
        click(findChild(review, "previousVariationPositionButton"))
        compare(review.variationMoves, [])
        compare(review.currentIndex, 1)
        compare(review.exploreForwardNodes.length, 1)
        verify(review.hasSavedLines)

        var gameMove = findChild(rows(review, "archiveMoveRow")[0], "blackMoveCell")
        verify(gameMove.visible && gameMove.width > 0 && gameMove.height > 0)
        mouseClick(gameMove, gameMove.width / 2, gameMove.height / 2)
        compare(review.currentIndex, 2)
        verify(review.exploreMode)
        compare(review.variationMoves, [])
        compare(review.exploreForwardNodes.length, 0)
        verify(review.hasSavedLines)
        verify(findChild(review, "showVariationsButton").enabled)
    }

    // From a position before the game's end, Line start or Previous back to
    // the archived position used to make Next take the game's move and Line
    // end jump to the game's end, rebasing Explore and dropping the line.
    // The move stepped back over comes first there too.
    function test_exploreChevronsReturnIntoALineFromAnEarlierGamePosition() {
        var c5nf3 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        var review = openReview({game_id: "explore-mid", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4", "e5", "Nf3"], fens: [startFen, e4, e5, nf3]})
        review.currentIndex = 1
        review.beginExploration()
        function position(fen) {
            endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                            requested_fen: review.exploreFen, fen: fen, legal_moves: []})
        }
        function move(from, to, san, fen) {
            verify(review.requestExplorationMove(from, to))
            endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                            from_fen: review.exploreFen, san: san, fen: fen, legal_moves: []})
        }
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: review.exploreFen, fen: e4,
                        legal_moves: [{from: "c7", to: "c5"}, {from: "e7", to: "e5"}]})
        move("c7", "c5", "c5", c5)
        review.exploreLegalMoves = [{from: "g1", to: "f3"}]
        move("g1", "f3", "Nf3", c5nf3)
        compare(review.variationMoves, ["c5", "Nf3"])

        var start = findChild(review, "variationLineStartButton")
        var previous = findChild(review, "previousVariationPositionButton")
        var next = findChild(review, "nextVariationPositionButton")
        var end = findChild(review, "variationLineEndButton")

        click(start)
        compare(review.variationMoves, [])
        position(e4)
        verify(next.enabled)
        click(next)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["c5"])
        position(c5)

        click(start)
        position(e4)
        click(end)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["c5", "Nf3"])
        position(c5nf3)

        click(previous)
        position(c5)
        click(previous)
        compare(review.variationMoves, [])
        position(e4)
        click(next)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["c5"])
        position(c5)

        // With nothing stepped back over, the archived position still
        // follows the game: Exit leaves the line saved, and a fresh Explore
        // at move 1 steps into 1… e5.
        review.stopExploration()
        review.currentIndex = 1
        review.beginExploration()
        position(e4)
        compare(review.exploreForwardNodes.length, 0)
        click(next)
        compare(review.currentIndex, 2)
    }

    // A review whose lines store answered with `saved`.
    function openWithLines(gameId, moves, fens, saved) {
        var review = openReview({game_id: gameId, opponent_name: "Owl", your_color: "white"},
                                {moves: moves, fens: fens, variation_storage: true})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestReviewVariations")
        endpoint.reply({type: "ReviewVariations", review_id: review.reviewRequestId,
                        variations: {positions: saved}})
        compare(review.variationStoreState, "ready")
        return review
    }

    // Line end in Explore, from a game position with no line under way,
    // goes to the game's last move, and then has nowhere further to go.
    function test_lineEndFromAGamePositionGoesToTheLastMove() {
        var review = openWithLines("end-game", ["e4", "e5"], [startFen, e4, e5], [])
        review.currentIndex = 0
        review.beginExploration()
        verify(review.exploreMode)
        var end = findChild(review, "variationLineEndButton")
        verify(end.enabled)
        click(end)
        compare(review.currentIndex, 2)
        verify(review.exploreMode)
        verify(!end.enabled)
    }

    // Line end inside a saved line goes to that line's end, not to the
    // game's last move.
    function test_lineEndInsideASavedLineGoesToItsEnd() {
        var review = openWithLines("end-inside", ["e4", "c5"], [startFen, e4, c5], [
            {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}, {parent: 0, san: "Nf3", fen: nf3}]}])
        review.beginExploration()
        click(findChild(review, "nextVariationPositionButton"))
        compare(review.currentIndex, 1)
        review.selectVariationNode(0)
        compare(review.variationMoves, ["e5"])
        var end = findChild(review, "variationLineEndButton")
        verify(end.enabled)
        click(end)
        compare(review.variationMoves, ["e5", "Nf3"])
        compare(review.currentIndex, 1)
        compare(review.currentFen(), nf3)
    }

    // At the game's last position, Line end walks the line saved there to
    // its end.
    function test_lineEndAtTheLastMoveWalksTheLineSavedThere() {
        var c5nf3 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        var review = openWithLines("end-last", ["e4"], [startFen, e4], [
            {ply: 1, fen: e4, nodes: [{parent: null, san: "c5", fen: c5}, {parent: 0, san: "Nf3", fen: c5nf3}]}])
        review.goLast()
        review.beginExploration()
        var end = findChild(review, "variationLineEndButton")
        verify(end.enabled)
        click(end)
        compare(review.variationMoves, ["c5", "Nf3"])
        compare(review.currentFen(), c5nf3)
    }

    // Flip board in the options turns the board over and back, and closes
    // the options.
    function test_reviewOptionsFlipTheBoard() {
        var review = openReview({game_id: "flip", opponent_name: "Owl", your_color: "white"},
                                {moves: ["e4"], fens: [startFen, e4]})
        verify(!review.manualFlip)
        for (var round = 0; round < 2; ++round) {
            review.showReviewOptions = true
            findChild(review, "flipBoardButton").clicked()
            compare(review.manualFlip, round === 0)
            verify(!review.showReviewOptions)
        }
    }

    // Explore's own Menu opens Review's options and their Close shuts them;
    // tapping outside Lines or the cloud's best line shuts that.
    function test_exploreMenuAndDialogsCloseAsAsked() {
        function shownButton(item, text) {
            if (!item || !item.visible) return null
            if (item.text === text && typeof item.clicked === "function") return item
            for (var i = 0; i < item.children.length; i++) {
                var found = shownButton(item.children[i], text)
                if (found) return found
            }
            return null
        }
        function titled(item, title) {
            if (!item) return null
            if (item.title === title && typeof item.dismissed === "function") return item
            for (var i = 0; i < item.children.length; i++) {
                var found = titled(item.children[i], title)
                if (found) return found
            }
            return null
        }
        var review = openWithLines("dialogs", ["e4", "e5"], [startFen, e4, e5], [
            {ply: 1, fen: e4, nodes: [{parent: null, san: "c5", fen: c5}]}])
        review.beginExploration()
        verify(!findChild(review, "reviewMenuButton").visible)
        click(shownButton(review, "Menu"))
        verify(review.showReviewOptions)
        click(shownButton(review, "Close"))
        verify(!review.showReviewOptions)
        click(shownButton(review, "Menu"))
        verify(review.showReviewOptions)
        titled(review, "Review options").dismissed()
        verify(!review.showReviewOptions)

        review.showVariations = true
        var lines = findChild(review, "variationDialog")
        verify(lines.visible)
        lines.dismissed()
        verify(!review.showVariations)

        review.stopExploration()
        review.requestCloudEvaluation()
        var cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(cloud.type, "RequestCloudEvaluation")
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 30, knodes: 900, eval_cp: 20, best_line: ["Nf3", "Nc6"]}})
        click(findChild(review, "cloudBestLineButton"))
        verify(review.showCloudLine)
        findChild(review, "cloudBestLineDialog").dismissed()
        verify(!review.showCloudLine)
    }

    function test_variationNotationNumbersFromTheRootPosition() {
        compare(VariationTree.notation(["O-O", "c3", "d6"], "r1bqk2r/8/8/8/8/8/8/R3K2R b kq - 1 7"),
                "7… O-O 8. c3 d6")
        compare(VariationTree.notation(["e4"], startFen), "1. e4")
        compare(VariationTree.notation([], startFen), "")
    }

    // Every canvas leaves an eight-character move its judgment mark at the
    // smallest font ("Nbxd7+??", "exd8=Q+?!"), and three-digit move numbers
    // their column: the mark is what the review is for.
    function test_longMovesAndNumbersFitTheSheet_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696, pairs: 2},
            {tag: "rM2", width: 1404, height: 1872, pairs: 3},
            {tag: "Paper Pro", width: 1620, height: 2160, pairs: 3}
        ]
    }

    function test_longMovesAndNumbersFitTheSheet(data) {
        width = data.width
        height = data.height
        var game = longGame(212)
        var analysis = game.moves.map(function() { return {eval_cp: 10} })
        var tail = ["e4", "e5", "Nbd2", "Nc6", "Nbxd7+", "Kxd7", "exd8=Q+", "Kxd8"]
        for (var i = 0; i < tail.length; i++) {
            game.moves.push(tail[i])
            game.fens.push(startFen)
            game.clock_ms.push(400000 - i * 1000)
            analysis.push(i === 4 ? {eval_cp: -300, judgment: "Blunder", judgment_comment: "Blunder. Nf3 was best."}
                : i === 6 ? {eval_cp: 50, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. Qe2 was best."}
                : {eval_cp: 10})
        }
        game.analysis = analysis
        var review = openReview({game_id: "longsan", opponent_name: "Owl"}, game)
        var pager = findChild(review, "reviewMoveList")
        compare(pager.pairsPerLine, data.pairs)
        var cut = []
        function collect(item) {
            if (item.objectName === "moveSanText" && item.truncated) cut.push(item.text)
            if (item.objectName === "moveNumberLabel" && item.contentWidth + item.rightPadding > item.width + 0.5)
                cut.push(item.text)
            for (var j = 0; j < item.children.length; j++) collect(item.children[j])
        }
        collect(pager)
        compare(cut.join(" | "), "")
    }

    // The Lichess database counts hundreds of millions of games for early
    // moves: abbreviated from ten million on, never rounded up, so the
    // column keeps its font. A narrow dialog names the bar instead of
    // eliding its three sides.
    function test_openingCountsAndCaptionFitTheTable_data() {
        return [{tag: "Paper Pro Move", width: 954, caption: "White · Draw · Black"},
                {tag: "narrow", width: 620, caption: "Results"}]
    }

    function test_openingCountsAndCaptionFitTheTable(data) {
        width = data.width
        var review = openReview({game_id: "counts", opponent_name: "Owl"}, {moves: ["e4"], fens: [startFen, e4]})
        review.showOpeningExplorer = true
        review.requestOpeningStatistics()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 900000000, draws: 100000000, black: 800000000, opening: null, moves: [
                            {uci: "e2e4", san: "e4", white: 200000000, draws: 20000000, black: 199999999},
                            {uci: "d2d4", san: "d4", white: 900000000, draws: 100000000, black: 899999999},
                            {uci: "g1f3", san: "Nf3", white: 9000000, draws: 999999, black: 0},
                            {uci: "c2c4", san: "c4", white: 6000000000, draws: 4000000000, black: 2000000000}
                        ]}})
        var dialog = findChild(review, "openingExplorerDialog")
        verify(waitForRendering(dialog))
        // English like the app's words, whatever the tablet's language.
        var expected = {"e2e4": "419M", "d2d4": "1.8B", "g1f3": "9,999,999", "c2c4": "12B"}
        for (var uci in expected) {
            var games = findChild(findChild(dialog, "openingMove-" + uci), "openingMoveGames")
            compare(games.text, expected[uci])
            verify(games.fontInfo.pixelSize >= 30, uci + " count at " + games.fontInfo.pixelSize + " px")
        }
        var caption = findChild(dialog, "openingResultsCaption")
        compare(caption.text, data.caption)
        verify(!caption.truncated)
    }

    function test_openingRowsShowASplitThatSumsToAHundred() {
        var review = openReview({game_id: "openings", opponent_name: "Owl"}, {moves: ["e4"], fens: [startFen, e4]})
        review.goNext()
        review.showOpeningExplorer = true
        review.requestOpeningStatistics()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 6, draws: 3, black: 3, opening: null, moves: [
                            {uci: "c7c5", san: "c5", white: 1, draws: 1, black: 1},
                            {uci: "e7e5", san: "e5", white: 1234567, draws: 0, black: 0}
                        ]}})
        var dialog = findChild(review, "openingExplorerDialog")
        var sicilian = findChild(dialog, "openingMove-c7c5")
        compare(sicilian.shares, [34, 33, 33])
        compare(findChild(sicilian, "openingMoveGames").text, "3")
        var open = findChild(dialog, "openingMove-e7e5")
        compare(open.shares, [100, 0, 0])
        compare(findChild(open, "openingMoveGames").text, "1,234,567")
        verify(open.height >= 96)
        verify(findChild(dialog, "openingMovesHeader").visible)
    }

    // A name that fits shows whole: Text needs more than the measure only
    // where the last glyph reaches past its advance, and a 2 px margin for
    // every name cut "Sicilian Defense: Najdorf Variation" to "Sicilian
    // Defense: Najdorf…" with room to spare (round 232's review). Just
    // short of the width Text needs, the name is cut between words.
    Text { id: laidOpening; visible: false; textFormat: Text.PlainText }

    function test_anOpeningThatFitsShowsWhole() {
        var names = ["Sicilian Defense: Najdorf Variation", "Queen's Gambit Declined", "Amazon Attack",
                     "Alekhine Defense: Buckley Attack"]
        for (var n = 0; n < names.length; ++n) {
            if (n > 0) app.navigateTo("GameHistoryScreen.qml")
            var review = openReview({game_id: "whole" + n, opponent_name: "Owl", opening_name: names[n]}, longGame(4))
            var line = findChild(review, "reviewOpeningName")
            verify(line.visible)
            laidOpening.font = line.font
            laidOpening.text = names[n]
            var laid = laidOpening.implicitWidth
            var steps = [0, 0.25, 0.5, 1, 1.5]
            for (var s = 0; s < steps.length; ++s) {
                line.width = laid + steps[s]
                verify(waitForRendering(line))
                compare(line.text, names[n], "in " + line.width + " px (Text needs " + laid + ")")
                verify(!line.truncated, "'" + line.text + "' elided by Qt in " + line.width + " px")
            }
            line.width = laid - 0.25
            verify(waitForRendering(line))
            verify(line.text !== names[n], names[n] + " shown whole in " + line.width + " px")
            compare(line.text.charAt(line.text.length - 1), "\u2026")
            verify(!line.truncated, "'" + line.text + "' elided by Qt in " + line.width + " px")
        }
    }

    // A row cut short ends in "…", and a suggested line cut to its first
    // move ends in a square, a piece or a mark: each lays out at its
    // advance, so GameReviewScreen gives only the whole row and the whole
    // name a layout of their own (round 232).
    Text { id: laidRow; visible: false; textFormat: Text.PlainText }
    FontMetrics { id: rowMetrics }

    function test_aCutRowEndsInAGlyphLaidOutAtItsAdvance() {
        var review = openReview({game_id: "glyphs", opponent_name: "Owl", opening_name: "Amazon Attack"}, longGame(4))
        var line = findChild(review, "reviewOpeningName")
        laidRow.font = line.font
        rowMetrics.font = line.font
        var ends = "\u2026abcdefgh12345678xNBRQKO+#=-"
        for (var i = 0; i < ends.length; ++i) {
            var row = "Blunder. Best: 17\u2026 Nx" + ends.charAt(i)
            laidRow.text = row
            verify(Math.abs(laidRow.implicitWidth - rowMetrics.advanceWidth(row)) < 0.01,
                   "'" + ends.charAt(i) + "' lays out " + (laidRow.implicitWidth - rowMetrics.advanceWidth(row)) +
                   " px past its advance")
        }
    }

    // The judged-move row and the opening name are each drawn once: the
    // copies that give the width Text lays them out in stay hidden
    // (round 261).
    function drawnTexts(item, text) {
        var found = []
        if (!item || !item.visible) return found
        if (item.text === text && item.width > 0 && item.height > 0) found.push(item)
        for (var i = 0; i < item.children.length; i++)
            found = found.concat(drawnTexts(item.children[i], text))
        return found
    }

    function test_theJudgmentAndTheOpeningAreDrawnOnce() {
        var analysis = [{eval_cp: 20},
                        {eval_cp: 90, judgment: "Mistake", judgment_comment: "Mistake. Nc6 was best."},
                        {eval_cp: 300, judgment: "Blunder", judgment_comment: "Blunder. Nc6 was best."}]
        var review = openReview({game_id: "drawn", opponent_name: "Owl", your_color: "white", result: "win",
                                 opening_name: "King's Knight Opening", rated: true, speed: "blitz",
                                 your_analysis: {accuracy: 90, mistakes: 1, blunders: 0}},
                                longGame(30, {analysis: analysis}))
        verify(waitForRendering(review))
        verify(findChild(review, "reviewOpeningName").visible)
        compare(drawnTexts(app, "King's Knight Opening").length, 1)
        review.currentIndex = 3
        verify(waitForRendering(review))
        compare(findChild(review, "reviewMoveJudgment").text, "Blunder. Nc6 was best.")
        compare(drawnTexts(app, "Blunder. Nc6 was best.").length, 1)
        compare(drawnTexts(app, "King's Knight Opening").length, 0)
    }
}

import QtQuick 2.5
import QtTest 1.2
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
        compare(findChild(review, "boardSquare-a8").width, 107)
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
        compare(findChild(review, "reviewArchiveEval").text, "+3.00")
        compare(findChild(review, "reviewMoveJudgment").text, "Blunder. Nc6 was best.")
        verify(!findChild(review, "reviewOpeningName").visible)
        review.currentIndex = 2
        compare(status.text, "1… Nf6")
        compare(findChild(review, "reviewPositionGlyph").text, "?")
        review.showCoordinates = false
        compare(square.mapToItem(review, 0, 0), origin)
        compare(pager.mapToItem(review, 0, 0).y, sheetTop)
    }

    function test_headerSummarizesWithoutWrapping() {
        var review = openReview({game_id: "header", opponent_name: "a_very_long_username_indeed",
                                 opponent_rating: 1988, your_color: "white", result: "draw", rating_diff: -12,
                                 termination: "Stalemate", rated: true, speed: "classical",
                                 opening_name: "Italian Game: Giuoco Pianissimo, Italian Four Knights Variation",
                                 created_at_ms: 1795500619000}, {moves: [], fens: [startFen]})
        var details = findChild(review, "reviewGameDetails")
        compare(details.text, "Rated Classical · Stalemate · " +
            new Date(1795500619000).toLocaleDateString(Qt.locale(), "d MMM yyyy"))
        compare(details.lineCount, 1)
        verify(findChild(review, "reviewOpponentRating").visible)
        compare(findChild(review, "reviewRatingChange").text, "\u221212")
        var back = findChild(review, "reviewBackButton")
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
        compare(bestLine.text, "Cloud +0.18")
        compare(findChild(bestLine, "cloudBestLineDetail").text, "best 1. e4")
        verify(!notice.visible)
        click(bestLine)
        var dialog = findChild(review, "cloudBestLineDialog")
        verify(dialog && dialog.visible)
        compare(findChild(dialog, "cloudBestLineDetails").text, "+0.18 · depth 31 · 9.0M nodes")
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
        compare(findChild(dialog, "variationStartRow").subtitle, "Starting position")
        compare(findChild(dialog, "variationLine-2").title, "1. e4 e5 2. Nf3")
        compare(findChild(dialog, "variationLine-3").title, "1. e4 c5")
    }

    function test_variationNotationNumbersFromTheRootPosition() {
        compare(VariationTree.notation(["O-O", "c3", "d6"], "r1bqk2r/8/8/8/8/8/8/R3K2R b kq - 1 7"),
                "7… O-O 8. c3 d6")
        compare(VariationTree.notation(["e4"], startFen), "1. e4")
        compare(VariationTree.notation([], startFen), "")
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
        compare(findChild(open, "openingMoveGames").text, (1234567).toLocaleString(Qt.locale(), "f", 0))
        verify(open.height >= 96)
        verify(findChild(dialog, "openingMovesHeader").visible)
    }
}

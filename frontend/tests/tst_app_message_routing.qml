import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

TestCase {
    name: "AppMessageRouting"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    function init() {
        // New game remembers its setup for the engine's lifetime; each test
        // is a fresh app session.
        SeekMemory.reset()
        SteadyClock.reset()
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

    function choose(gameId) {
        screen.item.selectGameForReview({game_id: gameId, opponent_name: gameId})
        return endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
    }

    function replyWithMoves(requestId, move) {
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        moves: [move], fens: [startFen, startFen]})
    }

    function boardState(gameId) {
        return {
            type: "BoardState", game_id: gameId, fen: startFen,
            turn: "white", your_color: "white",
            white_time_ms: 600000, black_time_ms: 600000,
            legal_moves: [], position_history: [startFen], move_history: []
        }
    }

    function firstCoordinateLabel(container) {
        for (var i = 0; i < container.children.length; i += 1) {
            var child = container.children[i]
            if (typeof child.text === "string") return child
        }
        return null
    }

    function test_boardWaitsForStartAndAcceptsAMoveFromTheSamePosition() {
        app.openGame("starting")
        var snapshot = boardState("starting")
        snapshot.position_id = 14
        snapshot.game_stream_connected = true
        snapshot.awaiting_game_start = true
        snapshot.initial_clock_ms = 600000
        snapshot.main_clock_paused = true
        endpoint.reply(snapshot)

        var board = screen.item
        verify(!board.gameOver)
        verify(!findChild(board, "gameOverLoader").active)
        compare(board.topStatusText(), "Waiting for game to start")
        compare(board.activeTurnColor, "")
        verify(findChild(app, "topBarBackButton").visible)
        compare(board.displayClockFor("white"), 600000)
        var before = endpoint.sentMessages.length
        board.requestGameAction({type: "Resign"}, "Resign")
        board.onSquareTapped("e2")
        board.onBoardGesture("e2", "e4")
        compare(board.selectedSquare, "")
        compare(endpoint.sentMessages.length, before)

        endpoint.reply({type: "GameStreamReconnecting", game_id: "starting"})
        compare(board.topStatusText(), "Waiting for game to start")
        delete snapshot.awaiting_game_start
        snapshot.main_clock_paused = false
        snapshot.can_abort = true
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        endpoint.reply(snapshot)
        compare(board.topStatusText(), "Your move")
        compare(board.activeTurnColor, "white")
        verify(!findChild(app, "topBarBackButton").visible)
        verify(board.canAbort)
        board.onBoardGesture("e2", "e4")
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        compare(move.expected_position_id, 14)
        compare(move.from, "e2")
        compare(move.to, "e4")
    }

    function test_accountFinishMakesOnlyItsBoardReadOnlyUntilFinalPosition() {
        app.openGame("selected")
        var board = screen.item
        var snapshot = boardState("selected")
        snapshot.position_id = 14
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        snapshot.can_give_time = true
        endpoint.reply(snapshot)
        endpoint.reply({type: "GameFinished", game_id: "other"})
        verify(board.moveInputAvailable)

        board.onBoardGesture("e2", "e4")
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        var preview = {type: "MovePreview", game_id: "selected", request_id: move.request_id,
                       fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
                       turn: "black", white_time_ms: 592000, black_time_ms: 600000}
        endpoint.reply(preview)
        compare(board.fen, preview.fen)
        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        verify(board.pendingActionRequest !== null)

        endpoint.reply({type: "GameFinished", game_id: "selected"})
        verify(board.awaitingFinalPosition)
        verify(!board.gameOver)
        verify(!board.moveInputAvailable)
        verify(findChild(app, "topBarBackButton").visible)
        compare(board.fen, startFen)
        compare(board.pendingActionRequest, null)
        compare(board.topStatusText(), "Game ended · waiting for the final position")
        endpoint.reply(preview)
        endpoint.reply(snapshot)
        verify(board.awaitingFinalPosition)
        compare(board.fen, startFen)
        compare(board.legalMoves, [])
        var sent = endpoint.sentMessages.length
        board.onBoardGesture("e2", "e4")
        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        compare(endpoint.sentMessages.length, sent)

        snapshot.fen = preview.fen
        snapshot.position_history = [startFen, preview.fen]
        snapshot.move_history = ["e4"]
        snapshot.outcome = {result: "black", reason: "Resignation"}
        endpoint.reply(snapshot)
        compare(board.fen, preview.fen)
        verify(board.gameOver)
        verify(!board.awaitingFinalPosition)
        verify(findChild(board, "gameOverLoader").active)

        app.openGame("another")
        endpoint.reply({type: "GameFinished", game_id: "another"})
        endpoint.reply(boardState("another"))
        verify(screen.item.awaitingFinalPosition)
        verify(!screen.item.gameOver)
        app.openGame("third")
        // Handed another game, the board waits for no final position of the
        // game it leaves, even before the new game's board comes.
        verify(!screen.item.awaitingFinalPosition)
        verify(screen.item.topStatusText().indexOf("Game ended") === -1, screen.item.topStatusText())
        endpoint.reply(boardState("third"))
        verify(!screen.item.awaitingFinalPosition)
        verify(screen.item.moveInputAvailable)
    }

    function verifyBoardLabels(board, flipped) {
        var corner = findChild(board, flipped ? "boardSquare-h1" : "boardSquare-a8")
        var origin = corner.mapToItem(board, 0, 0)
        var files = findChild(board, "boardFileLabels")
        var ranks = findChild(board, "boardRankLabels")
        verify(files.visible && ranks.visible)
        var firstFile = firstCoordinateLabel(files)
        var firstRank = firstCoordinateLabel(ranks)
        verify(firstFile && firstRank)
        compare(firstFile.text, flipped ? "h" : "a")
        compare(firstRank.text, flipped ? "1" : "8")
        fuzzyCompare(firstFile.mapToItem(board, 0, 0).x, origin.x, 0.5)
        fuzzyCompare(firstRank.mapToItem(board, 0, 0).y, origin.y, 0.5)
        fuzzyCompare(firstFile.width, corner.width, 0.5)
        fuzzyCompare(firstRank.height, corner.height, 0.5)
        return origin.x
    }

    // The live board draws coordinates inside its edge squares (BoardSquare's
    // rankLabel/fileLabel): ranks down the left file, files along the bottom.
    function verifyLiveSquareLabels(board, flipped, shown) {
        var topLeft = findChild(board, flipped ? "boardSquare-h1" : "boardSquare-a8")
        var bottomLeft = findChild(board, flipped ? "boardSquare-h8" : "boardSquare-a1")
        var bottomRight = findChild(board, flipped ? "boardSquare-a8" : "boardSquare-h1")
        var inner = findChild(board, "boardSquare-e4")
        compare(topLeft.rankLabel, shown ? (flipped ? "1" : "8") : "")
        compare(topLeft.fileLabel, "")
        compare(bottomLeft.rankLabel, shown ? (flipped ? "8" : "1") : "")
        compare(bottomLeft.fileLabel, shown ? (flipped ? "h" : "a") : "")
        compare(bottomRight.fileLabel, shown ? (flipped ? "a" : "h") : "")
        compare(bottomRight.rankLabel, "")
        compare(inner.rankLabel + inner.fileLabel, "")
        return topLeft.mapToItem(board, 0, 0).x
    }

    function test_liveBoardKeepsItsPositionAndHitTargetsWhenCoordinatesAreHidden_data() {
        return [
            {tag: "Paper Pro", width: 1620, height: 2160, flipped: false},
            {tag: "Paper Pro Move flipped", width: 954, height: 1696, flipped: true}
        ]
    }

    function test_liveBoardKeepsItsPositionAndHitTargetsWhenCoordinatesAreHidden(data) {
        width = data.width
        height = data.height
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        endpoint.reply(snapshot)
        var board = screen.item
        board.manualFlip = data.flipped
        verify(waitForRendering(board))
        var left = verifyLiveSquareLabels(board, data.flipped, true)
        var from = findChild(board, "boardSquare-e2")
        var to = findChild(board, "boardSquare-e4")
        var squareSize = from.width
        if (data.flipped) {
            // The live board spans the exit-safe width in whole-pixel squares:
            // 954 px less two 36 px page margins leaves 882, so 8 x 110 px.
            fuzzyCompare(left, 37, 0.5)
            compare(squareSize * 8, 880)
        } else {
            fuzzyCompare(left + squareSize * 4, width / 2, 0.5)
        }

        var start = from.mapToItem(board, from.width / 2, from.height / 2)
        var end = to.mapToItem(board, to.width / 2, to.height / 2)
        app.setShowCoordinates(false)
        verifyLiveSquareLabels(board, data.flipped, false)
        compare(from.mapToItem(board, from.width / 2, from.height / 2), start)
        compare(to.mapToItem(board, to.width / 2, to.height / 2), end)
        compare(from.width, squareSize)

        if (data.flipped) {
            mouseDrag(board, start.x, start.y, end.x - start.x, end.y - start.y)
        } else {
            mouseClick(board, start.x, start.y)
            compare(board.selectedSquare, "e2")
            mouseClick(board, end.x, end.y)
        }
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "MakeMove")
        compare(request.from, "e2")
        compare(request.to, "e4")
    }

    // Review draws coordinates inside the edge squares (rank top-left on the
    // left file, file bottom-right on the bottom rank) instead of in a gutter.
    function verifyReviewBoardLabels(board, flipped) {
        var topLeft = findChild(board, flipped ? "boardSquare-h1" : "boardSquare-a8")
        var bottomLeft = findChild(board, flipped ? "boardSquare-h8" : "boardSquare-a1")
        var bottomRight = findChild(board, flipped ? "boardSquare-a8" : "boardSquare-h1")
        compare(topLeft.rankLabel, flipped ? "1" : "8")
        compare(topLeft.fileLabel, "")
        compare(bottomLeft.rankLabel, flipped ? "8" : "1")
        compare(bottomLeft.fileLabel, flipped ? "h" : "a")
        compare(bottomRight.rankLabel, "")
        compare(bottomRight.fileLabel, flipped ? "a" : "h")
        compare(findChild(board, "boardSquare-e4").rankLabel + findChild(board, "boardSquare-e4").fileLabel, "")
        return topLeft.mapToItem(board, 0, 0).x
    }

    function reviewCoordinatesShown(board) {
        var corner = findChild(board, "boardSquare-a1") || findChild(board, "boardSquare-h8")
        return corner.rankLabel.length > 0 && corner.fileLabel.length > 0
    }

    function test_reviewAndExploreShareTheCenteredGrid() {
        width = 1620
        height = 2160
        var requestId = choose("geometry")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [startFen], moves: []})
        var review = screen.item
        verify(waitForRendering(review))
        var left = verifyReviewBoardLabels(review, false)
        var from = findChild(review, "boardSquare-e2")
        fuzzyCompare(left + from.width * 4, width / 2, 0.5)
        compare(from.width, Math.round(from.width))

        review.manualFlip = true
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen,
                        legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.exploreMode)
        fuzzyCompare(verifyReviewBoardLabels(review, true), left, 0.5)
        from = findChild(review, "boardSquare-e2")
        var to = findChild(review, "boardSquare-e4")
        mouseClick(from, from.width / 2, from.height / 2)
        compare(review.selectedSquare, "e2")
        mouseClick(to, to.width / 2, to.height / 2)
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeAnalysisMove")
        compare(move.from, "e2")
        compare(move.to, "e4")
    }

    function test_replayAndExploreApplyBoardDisplayPreferences_data() {
        return [{tag: "saved before opening replay", beforeLoad: true},
                {tag: "received during replay", beforeLoad: false}]
    }

    function test_replayAndExploreApplyBoardDisplayPreferences(data) {
        var settings = {type: "SettingsState", show_coordinates: false, highlight_last_move: false}
        if (data.beforeLoad) endpoint.reply(settings)

        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var requestId = choose("display-settings")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [startFen, afterE4], moves: ["e4"]})
        var review = screen.item
        verify(waitForRendering(review))
        var pawn = findChild(review, "boardSquare-e4")
        var squarePosition = pawn.mapToItem(review, 0, 0)
        review.goNext()
        verify(pawn.flashRefresh)
        if (!data.beforeLoad) {
            verify(reviewCoordinatesShown(review))
            verify(pawn.isLastMove)
            endpoint.reply(settings)
        }
        verify(!reviewCoordinatesShown(review))
        verify(!pawn.isLastMove)
        verify(pawn.flashRefresh)
        compare(pawn.mapToItem(review, 0, 0), squarePosition)

        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: afterE4, fen: afterE4,
                        legal_moves: [{from: "e7", to: "e5"}]})
        verify(review.requestExplorationMove("e7", "e5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: afterE4, fen: afterE5, san: "e5", legal_moves: []})
        var candidate = findChild(review, "boardSquare-e5")
        var candidatePosition = candidate.mapToItem(review, 0, 0)
        compare(review.variationMoves, ["e5"])
        verify(!candidate.isLastMove)
        verify(!reviewCoordinatesShown(review))

        endpoint.reply({type: "SettingsState", show_coordinates: true, highlight_last_move: true})
        verify(reviewCoordinatesShown(review))
        verify(candidate.isLastMove && findChild(review, "boardSquare-e7").isLastMove)
        compare(candidate.mapToItem(review, 0, 0), candidatePosition)
        compare(review.currentFen(), afterE5)
    }

    function test_exploreMinimalHighlightsOnlyChangesTheVisibleTargets() {
        endpoint.reply({type: "SettingsState", minimal_highlights: true})
        var requestId = choose("minimal-highlights")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [startFen], moves: []})
        var review = screen.item
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen,
                        legal_moves: [{from: "e2", to: "e4"}]})
        verify(waitForRendering(review))
        var source = findChild(review, "boardSquare-e2")
        var destination = findChild(review, "boardSquare-e4")
        mouseClick(source, source.width / 2, source.height / 2)
        verify(source.isSelected && source.isHighlighted)
        verify(!destination.isLegalDestination && !destination.isHighlighted)
        endpoint.reply({type: "SettingsState", minimal_highlights: false})
        verify(destination.isLegalDestination && destination.isHighlighted)
        endpoint.reply({type: "SettingsState", minimal_highlights: true})
        verify(!destination.isLegalDestination && !destination.isHighlighted)
        mouseClick(destination, destination.width / 2, destination.height / 2)
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeAnalysisMove")
        compare(move.from, "e2")
        compare(move.to, "e4")
    }

    function test_candidateNotationKeepsTheArchiveNavigationAndBaseMoveNumbers() {
        width = 1620
        height = 2160
        var base = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 37"
        var archiveFen = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 38"
        var candidateFen = "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 38"
        var requestId = choose("candidate-notation")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [base, archiveFen], moves: ["e5"]})
        var review = screen.item
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: base, fen: base, legal_moves: [{from: "c7", to: "c5"}]})
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: base, fen: candidateFen, san: "c5", legal_moves: []})
        verify(waitForRendering(review))

        var candidateRow = findChild(review, "candidateMoveRow")
        compare(candidateRow.moveNumber, 37)
        compare(candidateRow.whiteMove, null)
        compare(candidateRow.blackMove.san, "c5")
        verify(findChild(candidateRow, "blackMoveCell").isCurrent)
        verify(!findChild(candidateRow, "blackMoveMouseArea").enabled)

        var archiveRow = findChild(review, "archiveMoveRow")
        var archiveMove = findChild(archiveRow, "blackMoveCell")
        compare(archiveRow.moveNumber, 37)
        compare(archiveRow.blackMove.san, "e5")
        mouseClick(archiveMove, archiveMove.width / 2, archiveMove.height / 2)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, [])
        compare(review.currentFen(), archiveFen)
        var rebase = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(rebase.type, "RequestAnalysisPosition")
        compare(rebase.fen, archiveFen)
        tryVerify(function() { return findChild(review, "candidateMoveRow") === null })
    }

    // Moves turns to the page holding the move on the board. Its page plan
    // changes as the dialog opens (the page bar takes its room), and the
    // view used to stay at a page start of the first plan: between pages,
    // with the move cut by the bottom edge and the rows before it skipped.
    function test_movesOpensOnThePageHoldingTheShownMove_data() {
        return [
            {tag: "Paper Pro Move landscape", width: 1696, height: 954, plies: 28},
            {tag: "Paper Pro Move landscape, odd plies", width: 1696, height: 954, plies: 31},
            {tag: "short portrait", width: 954, height: 1100, plies: 40},
            {tag: "Paper Pro Move", width: 954, height: 1696, plies: 28}
        ]
    }

    function test_movesOpensOnThePageHoldingTheShownMove(data) {
        width = data.width
        height = data.height
        app.openGame("live-score-sheet")
        var snapshot = boardState("live-score-sheet")
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        for (var ply = 1; ply <= data.plies; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2)))
        }
        snapshot.fen = snapshot.position_history[data.plies]
        endpoint.reply(snapshot)
        var board = screen.item
        verify(waitForRendering(board))
        var open = findChild(board, "boardMovesButton")
        mouseClick(open, open.width / 2, open.height / 2)
        var dialog = findChild(board, "moveHistoryLoader").item
        var pager = findChild(dialog, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 })
        var rows = []
        function collectRows(item) {
            if (item.objectName === "liveMoveRow") rows.push(item)
            for (var i = 0; i < item.children.length; i++) collectRows(item.children[i])
        }
        collectRows(pager)
        compare(rows.length, Math.ceil(data.plies / 2))
        var current = rows[rows.length - 1]
        verify(findChild(current, data.plies % 2 === 0 ? "blackMoveCell" : "whiteMoveCell").isCurrent)
        tryVerify(function() {
            var y = current.mapToItem(pager, 0, 0).y
            return y >= -0.5 && y + current.height <= pager.visiblePageHeight + 0.5
        }, 1000, "the shown move is cut by the page edge")
        verify(pager.effectivePageStops.indexOf(pager.contentY) >= 0,
               "contentY " + pager.contentY + " is not a page start of " + JSON.stringify(pager.effectivePageStops))
        compare(pager.currentPage, pager.pageCount)
    }

    function test_liveMovesPagesWholeRowsWithActionsAlwaysAvailable_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro", width: 1620, height: 2160}
        ]
    }

    function test_liveMovesPagesWholeRowsWithActionsAlwaysAvailable(data) {
        width = data.width
        height = data.height
        app.openGame("live-score-sheet")
        var snapshot = boardState("live-score-sheet")
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        for (var ply = 1; ply <= 64; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2)))
        }
        snapshot.fen = snapshot.position_history[64]
        endpoint.reply(snapshot)
        var board = screen.item
        var open = findChild(board, "boardToolbar").children[1]
        var loader = findChild(board, "moveHistoryLoader")
        verify(waitForRendering(board))
        mouseClick(open, open.width / 2, open.height / 2)
        var dialog = loader.item
        var pager = findChild(dialog, "dialogPager")
        var close = findChild(dialog, "historyCloseButton")
        var goLive = findChild(dialog, "historyReturnToLiveButton")
        verify(!goLive.visible)
        tryVerify(function() { return pager.pageCount > 1 })
        var closeY = close.mapToItem(dialog, 0, 0).y
        verify(closeY >= 0 && closeY + close.height <= dialog.height)
        var rows = []
        function collectRows(item) {
            if (item.objectName === "liveMoveRow") rows.push(item)
            for (var i = 0; i < item.children.length; i++) collectRows(item.children[i])
        }
        collectRows(pager)
        compare(rows.length, 32)
        var previous = findChild(pager, "pageUpButton")
        var next = findChild(pager, "pageDownButton")
        tryCompare(pager, "currentPage", pager.pageCount)
        var lastY = rows[31].mapToItem(pager, 0, 0).y
        verify(lastY >= 0 && lastY + rows[31].height <= pager.pageHeight)
        var seen = {}
        for (var page = pager.pageCount; page >= 1; page--) {
            compare(pager.currentPage, page)
            compare(close.mapToItem(dialog, 0, 0).y, closeY)
            for (var row = 0; row < rows.length; row++) {
                var y = rows[row].mapToItem(pager, 0, 0).y
                if (y >= -0.5 && y + rows[row].height <= pager.pageHeight + 0.5)
                    seen[row] = true
            }
            if (page > 1) mouseClick(previous, previous.width / 2, previous.height / 2)
        }
        compare(Object.keys(seen).length, 32)
        var start = findChild(dialog, "historyStartingPositionButton")
        var startY = start.mapToItem(pager, 0, 0).y
        verify(startY >= 0 && startY + start.height <= pager.pageHeight)
        for (page = 1; page < pager.pageCount; page++) {
            mouseClick(next, next.width / 2, next.height / 2)
            compare(pager.currentPage, page + 1)
        }
        var lastWhite = findChild(rows[31], "whiteMoveCell")
        verify(findChild(rows[31], "blackMoveCell").isCurrent)
        mouseClick(lastWhite, lastWhite.width / 2, lastWhite.height / 2)
        tryCompare(loader, "item", null)
        verify(board.viewingHistory)
        compare(board.fen, snapshot.position_history[63])

        mouseClick(open, open.width / 2, open.height / 2)
        dialog = loader.item
        pager = findChild(dialog, "dialogPager")
        goLive = findChild(dialog, "historyReturnToLiveButton")
        verify(goLive.visible && !goLive.contentItem.truncated)
        previous = findChild(pager, "pageUpButton")
        tryVerify(function() { return previous.visible && previous.enabled })
        tryCompare(pager, "currentPage", pager.pageCount)
        mouseClick(previous, previous.width / 2, previous.height / 2)
        var manuallySelectedPage = pager.currentPage
        snapshot.white_time_ms -= 500
        endpoint.reply(snapshot)
        compare(loader.item, dialog)
        compare(pager.currentPage, manuallySelectedPage)
        compare(board.fen, snapshot.position_history[63])
        mouseClick(goLive, goLive.width / 2, goLive.height / 2)
        tryCompare(loader, "item", null)
        verify(!board.viewingHistory)
        compare(board.fen, snapshot.fen)

        mouseClick(open, open.width / 2, open.height / 2)
        dialog = loader.item
        pager = findChild(dialog, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 })
        tryCompare(pager, "currentPage", pager.pageCount)
        previous = findChild(pager, "pageUpButton")
        mouseClick(previous, previous.width / 2, previous.height / 2)
        var manualOffset = pager.contentY
        var nextFen = boards[0] + "65 33"
        endpoint.reply(Object.assign({}, snapshot, {
            fen: nextFen, turn: "black", last_move: ["g1", "f3"],
            move_history: null, position_history: null, appended_move: "Nf3"
        }))
        tryVerify(function() {
            rows = []
            collectRows(pager)
            return rows.length === 33
        })
        compare(board.fen, nextFen)
        compare(pager.contentY, manualOffset)
        verify(waitForRendering(pager))
        next = findChild(pager, "pageDownButton")
        for (page = pager.currentPage; page < pager.pageCount; page++) {
            mouseClick(next, next.width / 2, next.height / 2)
            compare(pager.currentPage, page + 1)
        }
        var latestTop = rows[32].mapToItem(pager, 0, 0).y
        verify(latestTop >= -0.5 && latestTop + rows[32].height <= pager.pageHeight + 0.5)
        var latestOffset = pager.contentY
        endpoint.reply(Object.assign({}, snapshot, {
            fen: boards[1] + "66 34", turn: "white",
            move_history: null, position_history: null, appended_move: "Nf6"
        }))
        compare(board.historyIndex, 66)
        compare(pager.contentY, latestOffset)
        nextFen = boards[2] + "67 34"
        endpoint.reply(Object.assign({}, snapshot, {
            fen: nextFen, turn: "black",
            move_history: null, position_history: null, appended_move: "Ng1"
        }))
        tryVerify(function() {
            rows = []
            collectRows(pager)
            if (rows.length !== 34) return false
            var top = rows[33].mapToItem(pager, 0, 0).y
            return top >= -0.5 && top + rows[33].height <= pager.pageHeight + 0.5
        })
        verify(findChild(rows[33], "whiteMoveCell").isCurrent)
        compare(board.fen, nextFen)
        close = findChild(dialog, "historyCloseButton")
        mouseClick(close, close.width / 2, close.height / 2)
        tryCompare(loader, "item", null)
        compare(board.fen, nextFen)
    }

    // A move fills in or adds one row of an open move list, and a takeback
    // takes back only its own rows: the other rows stay the same objects, so
    // a long game's list is neither rebuilt nor redrawn on each move.
    function test_anOpenMoveListChangesOnlyTheRowsAMoveTouches() {
        app.openGame("rows-in-place")
        var snapshot = boardState("rows-in-place")
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        for (var ply = 1; ply <= 8; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2)))
        }
        snapshot.fen = snapshot.position_history[8]
        endpoint.reply(snapshot)
        var board = screen.item
        var loader = findChild(board, "moveHistoryLoader")
        board.showMoves = true
        tryVerify(function() { return loader.item !== null })
        function rowsNow() {
            var rows = []
            function collect(item) {
                if (item.objectName === "liveMoveRow") rows.push(item)
                for (var i = 0; i < item.children.length; i++) collect(item.children[i])
            }
            collect(loader.item)
            rows.sort(function(a, b) { return a.moveNumber - b.moveNumber })
            return rows
        }
        var first = rowsNow()
        compare(first.length, 4)
        compare(first[3].blackMove.san, "Ng8")
        var firstRowUpdates = 0
        function countFirstRowUpdate() { firstRowUpdates += 1 }
        first[0].rowChanged.connect(countFirstRowUpdate)

        endpoint.reply(Object.assign({}, snapshot, {
            fen: boards[0] + "9 5", turn: "black",
            move_history: null, position_history: null, appended_move: "Nf3"
        }))
        var rows = rowsNow()
        compare(rows.length, 5)
        for (var i = 0; i < 4; i++) verify(rows[i] === first[i], "row " + (i + 1) + " was rebuilt")
        compare(rows[4].moveNumber, 5)
        compare(rows[4].whiteMove.san, "Nf3")
        compare(rows[4].blackMove, null)
        var added = rows[4]

        endpoint.reply(Object.assign({}, snapshot, {
            fen: boards[1] + "10 6", turn: "white",
            move_history: null, position_history: null, appended_move: "Nf6"
        }))
        rows = rowsNow()
        compare(rows.length, 5)
        verify(rows[4] === added, "the filled-in row was rebuilt")
        compare(rows[4].blackMove.san, "Nf6")
        verify(findChild(rows[4], "blackMoveCell").isCurrent)
        verify(!findChild(rows[4], "whiteMoveCell").isCurrent)
        for (i = 0; i < 4; i++) verify(rows[i] === first[i], "row " + (i + 1) + " was rebuilt")

        // Lichess takes back the last three plies.
        var back = Object.assign({}, snapshot, {
            fen: snapshot.position_history[7], turn: "black",
            move_history: snapshot.move_history.slice(0, 7),
            position_history: snapshot.position_history.slice(0, 8)
        })
        endpoint.reply(back)
        rows = rowsNow()
        compare(board.moveHistory.length, 7)
        compare(rows.length, 4)
        for (i = 0; i < 4; i++) verify(rows[i] === first[i], "row " + (i + 1) + " was rebuilt")
        compare(rows[3].whiteMove.san, "Ng1")
        compare(rows[3].blackMove, null)
        verify(findChild(rows[3], "whiteMoveCell").isCurrent)
        compare(firstRowUpdates, 0)
        first[0].rowChanged.disconnect(countFirstRowUpdate)
    }

    // An open move list on its last page follows the game: a move whose row
    // falls past the page turns to it, told as one more move or as the whole
    // game. A reader who paged back keeps the page they are reading.
    function test_anOpenMoveListOnItsLastPageFollowsNewMoves_data() {
        return [{tag: "told as one more move", full: false},
                {tag: "told with the whole game", full: true}]
    }

    function test_anOpenMoveListOnItsLastPageFollowsNewMoves(data) {
        app.openGame("follow-moves")
        var snapshot = boardState("follow-moves")
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        function positionAt(ply) {
            return boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2))
        }
        for (var ply = 1; ply <= 80; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(positionAt(ply))
        }
        snapshot.fen = snapshot.position_history[80]
        endpoint.reply(snapshot)
        var board = screen.item
        var loader = findChild(board, "moveHistoryLoader")
        board.showMoves = true
        tryVerify(function() { return loader.item !== null })
        var pager = findChild(loader.item, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 }, 5000, "the list needs more than one page")
        tryVerify(function() { return loader.item.atLastPage }, 5000, "Moves opens on the latest move")

        function play(next) {
            var turn = next % 2 === 1 ? "black" : "white"
            if (data.full) {
                snapshot.move_history.push(notation[(next - 1) % 4])
                snapshot.position_history.push(positionAt(next))
                endpoint.reply(Object.assign({}, snapshot, {fen: positionAt(next), turn: turn}))
            } else {
                endpoint.reply(Object.assign({}, snapshot, {
                    fen: positionAt(next), turn: turn,
                    move_history: null, position_history: null,
                    appended_move: notation[(next - 1) % 4]
                }))
            }
        }
        var pages = pager.pageCount
        var next = 81
        while (pager.pageCount === pages && next <= 200) {
            play(next)
            compare(board.moveHistory.length, next)
            next += 1
            tryVerify(function() { return loader.item.atLastPage }, 5000,
                      "the list follows ply " + (next - 1))
        }
        verify(pager.pageCount > pages, "a new move started another page")
        compare(pager.currentPage, pager.pageCount)

        // Paged back, the reader's page stays through a move.
        pager.pageUp()
        tryVerify(function() { return pager.currentPage === pager.pageCount - 1 })
        var reading = pager.currentPage
        play(next)
        compare(board.moveHistory.length, next)
        wait(50)
        compare(pager.currentPage, reading)
        verify(!loader.item.atLastPage)
    }

    // The strip of recent score-sheet lines holds the move the board shows:
    // the latest while live, the viewed one while browsing, the first lines
    // at the starting position.
    function test_theRecentMovesHoldTheShownMove() {
        app.openGame("recent-rows")
        var snapshot = boardState("recent-rows")
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        for (var ply = 1; ply <= 20; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2)))
        }
        snapshot.fen = snapshot.position_history[20]
        endpoint.reply(snapshot)
        var board = screen.item
        function numbers() {
            return board.recentMoveRows(4).map(function(row) { return row.number })
        }
        compare(numbers(), [7, 8, 9, 10])
        board.showHistoryPosition(0)
        verify(board.viewingHistory)
        compare(numbers(), [1, 2, 3, 4])
        board.showHistoryPosition(1)
        compare(numbers(), [1, 2, 3, 4])
        board.showHistoryPosition(12)
        compare(numbers(), [3, 4, 5, 6])
    }

    function test_liveMovesEmptyOrShortHistoryFitsWithoutPaging_data() {
        return [{tag: "empty", plies: 0}, {tag: "one move", plies: 1}]
    }

    function test_liveMovesEmptyOrShortHistoryFitsWithoutPaging(data) {
        app.openGame("short-score-sheet")
        var snapshot = boardState("short-score-sheet")
        if (data.plies > 0) {
            snapshot.fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
            snapshot.turn = "black"
            snapshot.move_history.push("e4")
            snapshot.position_history.push(snapshot.fen)
        }
        endpoint.reply(snapshot)
        var board = screen.item
        var open = findChild(board, "boardToolbar").children[1]
        var loader = findChild(board, "moveHistoryLoader")
        verify(waitForRendering(board))
        mouseClick(open, open.width / 2, open.height / 2)
        var pager = findChild(loader.item, "dialogPager")
        verify(waitForRendering(loader.item))
        compare(pager.pageCount, 1)
        verify(!pager.pagingNeeded)
        var row = findChild(pager, "liveMoveRow")
        var start = findChild(pager, "historyStartingPositionButton")
        compare(start.visible, data.plies > 0)
        if (data.plies > 0) {
            compare(row.whiteMove.san, "e4")
            verify(findChild(row, "whiteMoveCell").isCurrent)
        } else {
            compare(row, null)
        }
        var close = findChild(loader.item, "historyCloseButton")
        mouseClick(close, close.width / 2, close.height / 2)
        tryCompare(loader, "item", null)
    }

    function test_boardHistoryToolbarReturnsToTheCurrentPosition_data() {
        return [
            {tag: "narrow live", width: 620, height: 1100, label: "Return to live"},
            {tag: "narrow takeback pending", width: 620, height: 1100, offer: true, label: "Return to live"},
            {tag: "wide reconnecting", width: 954, height: 1696, reconnecting: true, label: "Return to live"},
            {tag: "waiting for a final position", width: 620, height: 1100, waiting: true, label: "Last position"},
            {tag: "finished game", width: 954, height: 1696, finished: true, label: "Final board"},
            {tag: "short board with connection details", width: 620, height: 900, failed: true, label: "Last position"}
        ]
    }

    function test_boardHistoryToolbarReturnsToTheCurrentPosition(data) {
        width = data.width
        height = data.height
        app.openGame("history-return")
        var snapshot = boardState("history-return")
        snapshot.fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        snapshot.position_history.push(snapshot.fen)
        snapshot.move_history.push("e4")
        snapshot.turn = "black"
        if (data.offer) snapshot.takeback_offered_by_you = true
        if (data.finished) snapshot.outcome = {result: "draw", reason: "Agreement"}
        endpoint.reply(snapshot)
        var board = screen.item
        if (data.finished) findChild(board, "viewFinalBoardButton").clicked()
        var toolbar = findChild(board, "boardToolbar")
        var actions = findChild(toolbar, "boardGameActionsButton")
        var moves = findChild(toolbar, "boardMovesButton")
        var current = findChild(toolbar, "boardReturnToLiveButton")
        verify(!current.visible)
        compare(actions.width, moves.width)
        var heightBeforeHistory = toolbar.height
        board.showHistoryPosition(0)
        if (data.failed) {
            endpoint.reply({type: "GameStreamFailed", game_id: snapshot.game_id,
                message: "Updates stopped. " + "Long reference ".repeat(16)})
            tryCompare(actions, "text", "Connection details")
        } else if (data.waiting) {
            endpoint.reply({type: "GameFinished", game_id: snapshot.game_id, rated: false})
            verify(board.awaitingFinalPosition)
        } else if (data.reconnecting) {
            endpoint.reply({type: "GameStreamReconnecting", game_id: snapshot.game_id})
            verify(board.streamReconnecting)
        }

        verify(current.visible && current.enabled && waitForRendering(current))
        compare(current.text, data.label)
        compare(toolbar.height, heightBeforeHistory)
        verify(actions.visible && actions.enabled && moves.visible && moves.enabled)
        for (var button of [actions, moves, current])
            verify(!button.contentItem.truncated, button.text + " clipped at " + button.width + "px")
        verify(actions.x + actions.width <= moves.x && moves.x + moves.width <= current.x)
        verify(current.x + current.width <= toolbar.width + 0.5)
        compare(board.fen, startFen)
        var sent = endpoint.sentMessages.length
        mouseClick(current, current.width / 2, current.height / 2)
        verify(!board.viewingHistory && !current.visible)
        compare(board.fen, snapshot.fen)
        compare(endpoint.sentMessages.length, sent)
        compare(actions.width, moves.width)
    }

    function test_liveMovesOpensTheCustomStartWithoutSubmittingAMove_data() {
        return [
            {tag: "Paper Pro Move black", width: 954, height: 1696, side: "black"},
            {tag: "Paper Pro white", width: 1620, height: 2160, side: "white"}
        ]
    }

    function test_liveMovesOpensTheCustomStartWithoutSubmittingAMove(data) {
        width = data.width
        height = data.height
        var base = "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2"
        var replyFen = "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3"
        var live = "rnbqkbnr/ppppp2p/5pp1/8/4P3/5Q2/PPPP1PPP/RNB1KBNR b KQkq - 1 3"
        app.openGame("live-custom-start")
        var snapshot = boardState("live-custom-start")
        snapshot.fen = live
        snapshot.turn = "black"
        snapshot.your_color = data.side
        snapshot.position_history = [base, replyFen, live]
        snapshot.move_history = ["g6", "Qf3"]
        snapshot.legal_moves = [{from: "b8", to: "c6"}]
        endpoint.reply(snapshot)
        var board = screen.item
        var open = findChild(board, "boardToolbar").children[1]
        var loader = findChild(board, "moveHistoryLoader")
        verify(waitForRendering(board))
        var requests = endpoint.sentMessages.length
        mouseClick(open, open.width / 2, open.height / 2)
        verify(waitForRendering(loader.item))
        var start = findChild(loader.item, "historyStartingPositionButton")
        verify(start.visible)
        mouseClick(start, start.width / 2, start.height / 2)
        tryCompare(loader, "item", null)
        compare(board.fen, base)
        compare(board.historyIndex, 0)
        compare(board.topStatusText(), "Viewing starting position")
        var king = findChild(board, "boardSquare-e8")
        verify(!king.isCheckSquare)
        tryVerify(function() { return board.flashSquares.length === 0 })
        snapshot.initial_in_check = true
        endpoint.reply(snapshot)
        compare(board.fen, base)
        verify(king.isCheckSquare && king.flashRefresh)

        var from = findChild(board, "boardSquare-b8")
        var to = findChild(board, "boardSquare-c6")
        var origin = from.mapToItem(board, from.width / 2, from.height / 2)
        var target = to.mapToItem(board, to.width / 2, to.height / 2)
        mouseDrag(board, origin.x, origin.y, target.x - origin.x, target.y - origin.y)
        compare(board.selectedSquare, "")
        compare(board.fen, base)

        mouseClick(open, open.width / 2, open.height / 2)
        verify(waitForRendering(loader.item))
        verify(findChild(loader.item, "historyStartingPositionButton").highlighted)
        var goLive = findChild(loader.item, "historyReturnToLiveButton")
        mouseClick(goLive, goLive.width / 2, goLive.height / 2)
        tryCompare(loader, "item", null)
        compare(board.fen, live)
        compare(board.historyIndex, 2)
        verify(!king.isCheckSquare && king.flashRefresh)
        mouseClick(open, open.width / 2, open.height / 2)
        verify(waitForRendering(loader.item))
        var firstRow = findChild(loader.item, "liveMoveRow")
        var firstBlack = findChild(firstRow, "blackMoveCell")
        mouseClick(firstBlack, firstBlack.width / 2, firstBlack.height / 2)
        tryCompare(loader, "item", null)
        compare(board.fen, replyFen)
        var status = findChild(findChild(board, "topPlayerBar"), "playerStatusText")
        compare(status.text, "Viewing 2… g6")
        verify(status.visible && !status.truncated)
        var returnButton = findChild(board, "boardReturnToLiveButton")
        verify(waitForRendering(returnButton))
        mouseClick(returnButton, returnButton.width / 2, returnButton.height / 2)
        compare(board.fen, live)
        compare(status.text, data.side === "black" ? "Your move" : "Waiting for opponent")
        compare(endpoint.sentMessages.length, requests)
    }

    // With move marks off, a step through the history refreshes only the
    // squares whose pieces change, the edge files' as any other.
    function test_aHistoryStepRefreshesTheEdgeFilesItChanges() {
        var fens = [
            startFen,
            "rnbqkbnr/pppppppp/8/8/P7/8/1PPPPPPP/RNBQKBNR b KQkq - 0 1",
            "rnbqkbnr/ppppppp1/8/7p/P7/8/1PPPPPPP/RNBQKBNR w KQkq - 0 2"
        ]
        endpoint.reply({type: "SettingsState", highlight_last_move: false})
        app.openGame("edge-files")
        var snapshot = boardState("edge-files")
        snapshot.fen = fens[2]
        snapshot.turn = "white"
        snapshot.position_history = fens
        snapshot.move_history = ["a4", "h5"]
        snapshot.last_move = ["h7", "h5"]
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.flashSquares, [])

        board.showHistoryPosition(1)
        compare(board.flashSquares.slice().sort(), ["h5", "h7"])
        tryVerify(function() { return board.flashSquares.length === 0 })
        board.showHistoryPosition(0)
        compare(board.flashSquares.slice().sort(), ["a2", "a4"])
    }

    // Showing the position the board already shows, as a tap on the last
    // move does, leaves what waits on it alone: a move on its way keeps its
    // preview, and a queued premove stays queued. Going back drops both.
    function test_showingTheLivePositionKeepsAMovesPreview() {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.position_id = 40
        endpoint.reply(snapshot)
        var board = screen.item
        var preview = showPendingMovePreview()
        compare(board.previewFen, preview.fen)
        board.showHistoryPosition(board.positionHistory.length - 1)
        compare(board.previewFen, preview.fen)
        compare(board.fen, preview.fen)
        board.returnToLive()
        compare(board.previewFen, preview.fen)
        compare(board.fen, preview.fen)
    }

    function test_showingTheLivePositionKeepsAQueuedPremove() {
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.fen = e4
        snapshot.turn = "black"
        snapshot.position_history = [startFen, e4]
        snapshot.move_history = ["e4"]
        endpoint.reply(snapshot)
        var board = screen.item
        board.premovesEnabled = true
        board.onBoardGesture("g1", "f3")
        compare(board.pendingPremove.to, "f3")
        board.showHistoryPosition(1)
        compare(board.pendingPremove.to, "f3")
        board.returnToLive()
        compare(board.pendingPremove.to, "f3")
        board.showHistoryPosition(0)
        compare(board.pendingPremove, null)
    }

    // A game that ends where it started still leaves the board as any other
    // end does: arrows drawn on it go with the game.
    function test_aGameEndedAtItsStartClearsTheDrawnArrows() {
        app.openGame("unplayed")
        var snapshot = boardState("unplayed")
        snapshot.legal_moves = [{from: "e2", to: "e4", uci: "e2e4", san: "e4"}]
        endpoint.reply(snapshot)
        var board = screen.item
        board.setAnnotationMode(true)
        board.toggleAnnotation("e2", "e4")
        compare(board.boardAnnotations.length, 1)
        endpoint.reply(Object.assign(boardState("unplayed"), {outcome: {result: "aborted", reason: "Aborted"}}))
        verify(board.gameOver)
        compare(board.positionHistory.length, 1)
        compare(board.boardAnnotations.length, 0)
    }

    function test_liveHistoryClearUsesTheVisiblePiecesAndMoveMarks_data() {
        return [
            {tag: "marks on", showMarks: true, expected: ["b8", "c6", "f3", "g1"]},
            {tag: "marks off", showMarks: false, expected: ["b8", "c6"]}
        ]
    }

    function test_liveHistoryCaptureTraysFollowAppendsAndTakebacks() {
        var fens = [
            "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2",
            "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3",
            "rnbqkbnr/ppppp2p/5pQ1/8/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 0 3",
            "rnbqkbnr/ppppp3/5pp1/8/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 4"
        ]
        app.openGame("capture-history")
        var snapshot = boardState("capture-history")
        snapshot.fen = fens[1]
        snapshot.position_history = fens.slice(0, 2)
        snapshot.move_history = ["g6"]
        snapshot.capture_history = []
        endpoint.reply(snapshot)

        var append = boardState("capture-history")
        append.position_history = null
        append.move_history = null
        append.fen = fens[2]
        append.turn = "black"
        append.in_check = true
        append.appended_move = "Qxg6+"
        append.appended_capture = "bP"
        append.captured_by_white = ["bP"]
        endpoint.reply(append)
        endpoint.reply(Object.assign({}, append, {
            fen: fens[3], turn: "white", in_check: false, appended_move: "hxg6",
            appended_capture: "wQ", captured_by_black: ["wQ"]
        }))
        var board = screen.item
        var top = findChild(board, "topPlayerBar")
        var bottom = findChild(board, "bottomPlayerBar")
        compare(bottom.capturedPieces, ["bP"])
        compare(top.capturedPieces, ["wQ"])
        board.showHistoryPosition(2)
        compare(bottom.capturedPieces, ["bP"])
        compare(top.capturedPieces, [])
        board.manualFlip = true
        compare(top.capturedPieces, ["bP"])
        compare(bottom.capturedPieces, [])
        endpoint.reply({type: "SettingsState", show_captured_pieces: false})
        compare(top.capturedPieces, [])
        // Nor is the material count shown on either bar.
        compare(top.materialAdvantage, 0)
        compare(bottom.materialAdvantage, 0)
        verify(!findChild(top, "playerMaterialText").visible)
        endpoint.reply({type: "SettingsState", show_captured_pieces: true})
        compare(top.materialAdvantage, 1)
        compare(top.capturedPieces, ["bP"])

        board.showHistoryPosition(0)
        compare(top.capturedPieces, [])
        compare(bottom.capturedPieces, [])
        board.returnToLive()
        compare(top.capturedPieces, ["bP"])
        compare(bottom.capturedPieces, ["wQ"])
        snapshot.fen = fens[2]
        snapshot.turn = "black"
        snapshot.position_history = fens.slice(0, 3)
        snapshot.move_history = ["g6", "Qxg6+"]
        snapshot.capture_history = [{ply: 2, piece: "bP"}]
        snapshot.captured_by_white = ["bP"]
        endpoint.reply(snapshot)
        compare(board.historyIndex, 2)
        compare(top.capturedPieces, ["bP"])
        compare(bottom.capturedPieces, [])
        board.showHistoryPosition(1)
        compare(top.capturedPieces, [])
    }

    function test_legacyHistoryLeavesUndatedCaptureTraysEmpty() {
        app.openGame("legacy-captures")
        var snapshot = boardState("legacy-captures")
        snapshot.fen = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        snapshot.turn = "black"
        snapshot.position_history = [
            "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
            snapshot.fen
        ]
        snapshot.move_history = ["exd5"]
        snapshot.captured_by_white = ["bP"]
        endpoint.reply(snapshot)
        var board = screen.item
        var bottom = findChild(board, "bottomPlayerBar")
        compare(bottom.capturedPieces, ["bP"])
        board.showHistoryPosition(0)
        compare(bottom.capturedPieces, [])
        board.returnToLive()
        compare(bottom.capturedPieces, ["bP"])
    }

    function test_liveHistoryClearUsesTheVisiblePiecesAndMoveMarks(data) {
        var fens = [
            startFen,
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
            "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
            "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
            "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
        ]
        endpoint.reply({type: "SettingsState", highlight_last_move: data.showMarks})
        app.openGame("live-history-clear")
        var snapshot = boardState("live-history-clear")
        snapshot.fen = fens[4]
        snapshot.position_history = fens
        snapshot.move_history = ["e4", "e5", "Nf3", "Nc6"]
        snapshot.last_move = ["b8", "c6"]
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.flashSquares, [])

        board.showHistoryPosition(3)
        compare(board.flashSquares.slice().sort(), data.expected)
        var previousMark = findChild(board, "boardSquare-g1")
        compare(previousMark.isLastMove, data.showMarks)
        compare(previousMark.flashRefresh, data.showMarks)
        board.returnToLive()
        compare(board.flashSquares.slice().sort(), data.expected)
        tryVerify(function() { return board.flashSquares.length === 0 })
        board.returnToLive()
        compare(board.flashSquares, [])

        board.showHistoryPosition(3)
        board.showHistoryPosition(2)
        compare(board.flashSquares.slice().sort(), data.showMarks
                ? ["b8", "c6", "e5", "e7", "f3", "g1"] : ["b8", "c6", "f3", "g1"])
        board.showHistoryPosition(1)
        tryVerify(function() { return board.flashSquares.length === 0 })
        var liveFen = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        var advance = boardState("live-history-clear")
        advance.fen = liveFen
        advance.turn = "black"
        advance.position_history = null
        advance.move_history = null
        advance.appended_move = "Bc4"
        advance.last_move = ["f1", "c4"]
        endpoint.reply(advance)
        compare(board.fen, liveFen)
        compare(board.historyIndex, 5)
        compare(board.flashSquares.slice().sort(), data.showMarks
                ? ["b8", "c4", "c6", "e2", "e4", "e5", "e7", "f1", "f3", "g1"]
                : ["b8", "c4", "c6", "e5", "e7", "f1", "f3", "g1"])
    }

    function test_liveHistoryClearsCheckMarksWithoutMovingAPiece() {
        var sameBoard = "4k3/8/8/8/8/8/4r3/4K3 w - - 1 2"
        app.openGame("live-history-check")
        var snapshot = boardState("live-history-check")
        snapshot.fen = sameBoard
        snapshot.position_history = [sameBoard, sameBoard]
        snapshot.move_history = ["Re2+"]
        snapshot.in_check = true
        endpoint.reply(snapshot)
        var board = screen.item
        var king = findChild(board, "boardSquare-e1")
        verify(king.isCheckSquare)
        board.showHistoryPosition(0)
        verify(!king.isCheckSquare && king.flashRefresh)
        compare(board.flashSquares, ["e1"])
        tryVerify(function() { return board.flashSquares.length === 0 })
        board.returnToLive()
        verify(king.isCheckSquare && king.flashRefresh)
        compare(board.flashSquares, ["e1"])
    }

    function test_historicalCheckUsesTheSideToMove_data() {
        return [{tag: "archive", live: false}, {tag: "live Move history", live: true}]
    }

    function test_historicalCheckUsesTheSideToMove(data) {
        var before = "rnbqkbnr/ppppp1pp/5p2/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var checked = "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2"
        var after = "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3"
        var fens = [before, checked, after]
        var moves = ["Qh5+", "g6"]
        endpoint.reply({type: "SettingsState", highlight_last_move: false})
        if (data.live) {
            app.openGame("historical-check")
            var snapshot = boardState("historical-check")
            snapshot.fen = after
            snapshot.position_history = fens
            snapshot.move_history = moves
            endpoint.reply(snapshot)
        } else {
            var requestId = choose("historical-check")
            endpoint.reply({type: "GameMoves", request_id: requestId, moves: moves, fens: fens,
                            analysis: [{judgment: "Inaccuracy"}]})
        }
        var board = screen.item
        board.manualFlip = true
        var whiteKing = findChild(board, "boardSquare-e1")
        var blackKing = findChild(board, "boardSquare-e8")
        verify(!whiteKing.isCheckSquare && !blackKing.isCheckSquare)
        if (data.live) board.showHistoryPosition(1)
        else board.goNext()
        verify(blackKing.isCheckSquare && blackKing.flashRefresh)
        verify(!whiteKing.isCheckSquare)
        tryVerify(function() { return board.flashSquares.length === 0 })

        if (data.live) {
            board.returnToLive()
            verify(!blackKing.isCheckSquare && blackKing.flashRefresh)
            return
        }

        board.beginExploration()
        verify(blackKing.isCheckSquare && !blackKing.flashRefresh)
        endpoint.reply({type: "AnalysisPosition", request_id: board.pendingAnalysisRequestId,
                        requested_fen: checked, fen: checked, in_check: true, status: "check",
                        legal_moves: [{from: "g7", to: "g6"}]})
        verify(blackKing.isCheckSquare && !blackKing.flashRefresh)
        verify(board.requestExplorationMove("g7", "g6"))
        endpoint.reply({type: "AnalysisMove", request_id: board.pendingAnalysisRequestId,
                        from_fen: checked, fen: after, san: "g6", in_check: false})
        verify(!blackKing.isCheckSquare && blackKing.flashRefresh)
        tryVerify(function() { return board.flashSquares.length === 0 })

        board.undoExplorationMove()
        verify(blackKing.isCheckSquare && blackKing.flashRefresh)
        board.stopExploration()
        verify(blackKing.isCheckSquare)
        tryVerify(function() { return board.flashSquares.length === 0 })
        board.goNext()
        verify(!blackKing.isCheckSquare && blackKing.flashRefresh)
    }

    function test_archiveCheckmateMarksTheKingInCheck() {
        var before = "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2"
        var after = "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3"
        var requestId = choose("archive-mate")
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: ["Qh4#"], fens: [before, after]})
        var review = screen.item
        var whiteKing = findChild(review, "boardSquare-e1")
        verify(!whiteKing.isCheckSquare)
        review.goNext()
        verify(whiteKing.isCheckSquare && whiteKing.flashRefresh)
        verify(!findChild(review, "boardSquare-e8").isCheckSquare)
    }

    function test_customArchiveStartsInCheckAndKeepsItScopedToThePosition() {
        var checked = "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2"
        var after = "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3"
        var requestId = choose("checked-custom-start")
        var reply = {type: "GameMoves", request_id: requestId, moves: ["g6"],
                     fens: [checked, after], initial_in_check: true}
        endpoint.reply(reply)
        var review = screen.item
        var king = findChild(review, "boardSquare-e8")
        compare(review.currentIndex, 0)
        verify(king.isCheckSquare && !king.flashRefresh)
        review.goNext()
        verify(!king.isCheckSquare && king.flashRefresh)
        tryVerify(function() { return review.flashSquares.length === 0 })
        review.goFirst()
        verify(king.isCheckSquare && king.flashRefresh)
        tryVerify(function() { return review.flashSquares.length === 0 })

        review.beginExploration()
        verify(king.isCheckSquare && !king.flashRefresh)
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: checked, fen: checked, in_check: true, status: "check",
                        legal_moves: [{from: "g7", to: "g6"}]})
        verify(king.isCheckSquare && !king.flashRefresh)
        verify(review.requestExplorationMove("g7", "g6"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: checked, fen: after, san: "g6", in_check: false})
        verify(!king.isCheckSquare && king.flashRefresh)
        review.undoExplorationMove()
        verify(king.isCheckSquare)
        review.stopExploration()
        verify(king.isCheckSquare)

        review.returnToGameHistory()
        var oldBackend = choose("older-review-payload")
        endpoint.reply(reply)
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        endpoint.reply({type: "GameMoves", request_id: oldBackend, moves: [], fens: [startFen]})
        compare(screen.item.currentFen(), startFen)
        verify(!findChild(screen.item, "boardSquare-e8").isCheckSquare)
    }

    function test_livePreviewConfirmationOnlyClearsAChangedBoard() {
        app.openGame("preview-refresh")
        var snapshot = boardState("preview-refresh")
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        endpoint.reply(snapshot)
        var board = screen.item
        board.requestMove("e2", "e4", null)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "MakeMove")
        var after = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "MovePreview", game_id: "preview-refresh", request_id: request.request_id,
                        fen: after, turn: "black", last_move: ["e2", "e4"],
                        white_time_ms: 100000, black_time_ms: 100000})
        compare(board.fen, after)
        compare(board.flashSquares.slice().sort(), ["e2", "e4"])
        tryVerify(function() { return board.flashSquares.length === 0 })

        snapshot.fen = after
        snapshot.turn = "black"
        snapshot.position_history = [startFen, after]
        snapshot.move_history = ["e4"]
        snapshot.last_move = ["e2", "e4"]
        snapshot.resolved_move_request_id = request.request_id
        endpoint.reply(snapshot)
        compare(board.fen, after)
        compare(board.previewFen, "")
        compare(board.flashSquares, [])
    }

    function test_liveCapturePreviewUsesOnlyTheDisplayedPosition_data() {
        return [{tag: "confirmation", action: "confirm"},
                {tag: "rejection", action: "reject"},
                {tag: "history", action: "history"},
                {tag: "game switch", action: "switch"}]
    }

    function test_liveCapturePreviewUsesOnlyTheDisplayedPosition(data) {
        var before = "rnbqkbnr/ppppp1pp/5p2/7Q/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 1 2"
        var live = "rnbqkbnr/ppppp2p/5pp1/7Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 0 3"
        var after = "rnbqkbnr/ppppp2p/5pQ1/8/4P3/8/PPPP1PPP/RNB1KBNR b KQkq - 0 3"
        var snapshot = boardState("capture-preview")
        snapshot.fen = live
        snapshot.position_history = [before, live]
        snapshot.move_history = ["g6"]
        snapshot.capture_history = []
        snapshot.legal_moves = [{from: "h5", to: "g6"}]
        app.openGame(snapshot.game_id)
        endpoint.reply(snapshot)
        var board = screen.item
        board.manualFlip = (data.action === "confirm")
        var white = findChild(board, board.manualFlip ? "topPlayerBar" : "bottomPlayerBar")
        var black = findChild(board, board.manualFlip ? "bottomPlayerBar" : "topPlayerBar")
        board.requestMove("h5", "g6", null)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "MakeMove")
        var preview = {type: "MovePreview", game_id: snapshot.game_id, request_id: request.request_id,
                       fen: after, turn: "black", last_move: ["h5", "g6"], in_check: true,
                       white_time_ms: 590000, black_time_ms: 600000, captured_piece: "bP"}
        var reject = {type: "MoveRejected", game_id: snapshot.game_id, request_id: request.request_id,
                      reason: "Capture refused"}
        endpoint.reply(preview)
        compare(white.capturedPieces, ["bP"])
        compare(black.capturedPieces, [])
        compare(white.materialText, "+1")
        tryVerify(function() { return board.flashSquares.length === 0 })

        endpoint.reply(Object.assign({}, reject, {request_id: request.request_id + 1}))
        endpoint.reply({type: "GameStreamReconnecting", game_id: snapshot.game_id})
        endpoint.reply(Object.assign({}, snapshot, {game_stream_connected: true, white_time_ms: 591000}))
        compare(board.fen, after)
        compare(white.capturedPieces, ["bP"])

        if (data.action === "confirm") {
            endpoint.reply(Object.assign({}, snapshot, {
                fen: after, turn: "black", last_move: ["h5", "g6"], in_check: true,
                position_history: null, move_history: null, capture_history: null,
                appended_move: "Qxg6+", appended_capture: "bP", captured_by_white: ["bP"],
                resolved_move_request_id: request.request_id
            }))
            endpoint.reply(reject)
            compare(board.fen, after)
            compare(board.flashSquares, [])
            compare(white.capturedPieces, ["bP"])
        } else if (data.action === "history") {
            board.showHistoryPosition(0)
            endpoint.reply(preview)
            endpoint.reply(reject)
            compare(board.fen, before)
            compare(white.capturedPieces, [])
            board.returnToLive()
            compare(board.fen, live)
            compare(white.capturedPieces, [])
        } else if (data.action === "switch") {
            app.openGame("next-game")
            endpoint.reply(boardState("next-game"))
            endpoint.reply(preview)
            endpoint.reply(reject)
            compare(screen.item.fen, startFen)
            compare(findChild(screen.item, "bottomPlayerBar").capturedPieces, [])
        } else {
            app.setShowCapturedPieces(false)
            compare(white.capturedPieces, [])
            app.setShowCapturedPieces(true)
            compare(white.capturedPieces, ["bP"])
            endpoint.reply(reject)
            compare(board.fen, live)
            compare(white.capturedPieces, [])
            compare(white.materialText, "")
        }
    }

    function test_liveHistoryClearsThePreviewWithoutReintroducingItOnRejection() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var afterNf3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        app.openGame("preview-history")
        var snapshot = boardState("preview-history")
        snapshot.fen = afterE5
        snapshot.position_history = [startFen, afterE4, afterE5]
        snapshot.move_history = ["e4", "e5"]
        snapshot.last_move = ["e7", "e5"]
        snapshot.legal_moves = [{from: "g1", to: "f3"}]
        endpoint.reply(snapshot)
        var board = screen.item
        board.requestMove("g1", "f3", null)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "MakeMove")
        endpoint.reply({type: "MovePreview", game_id: "preview-history", request_id: request.request_id,
                        fen: afterNf3, turn: "black", last_move: ["g1", "f3"],
                        white_time_ms: 100000, black_time_ms: 100000})
        compare(board.fen, afterNf3)
        tryVerify(function() { return board.flashSquares.length === 0 })

        board.showHistoryPosition(1)
        compare(board.fen, afterE4)
        compare(board.previewFen, "")
        compare(board.flashSquares.slice().sort(), ["e2", "e4", "e5", "e7", "f3", "g1"])
        tryVerify(function() { return board.flashSquares.length === 0 })
        endpoint.reply({type: "MoveRejected", game_id: "preview-history",
                        request_id: request.request_id, reason: "stale move"})
        compare(board.fen, afterE4)
        compare(board.flashSquares, [])
    }

    function test_archiveReplayPagesWholeMoveRows_data() {
        return [
            {tag: "Paper Pro Move timed", width: 954, height: 1696, timedPlies: 24, plies: 24},
            // The wide sheet holds three move pairs per line, so a longer game is needed to page.
            {tag: "Paper Pro timed", width: 1620, height: 2160, timedPlies: 24, plies: 48},
            {tag: "Paper Pro Move mixed", width: 954, height: 1696, timedPlies: 9, plies: 24},
            {tag: "Paper Pro Move untimed", width: 954, height: 1696, timedPlies: 0, plies: 24}
        ]
    }

    function test_archiveReplayPagesWholeMoveRows(data) {
        width = data.width
        height = data.height
        var requestId = choose("score-sheet")
        var moves = []
        var fens = [startFen]
        var clocks = []
        for (var i = 0; i < data.plies; i++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
            fens.push(startFen)
            if (i < data.timedPlies) clocks.push(600000 - i * 1000)
        }
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: moves, fens: fens, clock_ms: clocks})
        var review = screen.item
        verify(waitForRendering(review))
        var pager = findChild(review, "reviewMoveList")
        var rows = []
        function collectRows(item) {
            if (item.objectName === "archiveMoveRow") rows.push(item)
            for (var i = 0; i < item.children.length; i++) collectRows(item.children[i])
        }
        collectRows(pager)
        compare(rows.length, data.plies / 2)
        function rowFits(row) {
            var y = row.mapToItem(pager, 0, 0).y
            return y >= -0.5 && y + row.height <= pager.pageHeight + 0.5
        }
        var next = findChild(pager, "pageDownButton")
        var previous = findChild(pager, "pageUpButton")
        var seenRows = {}
        verify(pager.pageCount > 1)
        for (var page = 1; page <= pager.pageCount; page++) {
            compare(pager.currentPage, page)
            for (var row = 0; row < rows.length; row++) {
                if (!rowFits(rows[row])) continue
                compare(rows[row].hasClock, row * 2 < data.timedPlies)
                seenRows[row] = true
            }
            if (page < pager.pageCount) mouseClick(next, next.width / 2, next.height / 2)
        }
        compare(Object.keys(seenRows).length, rows.length)
        for (page = pager.pageCount - 1; page > 0; page--) {
            mouseClick(previous, previous.width / 2, previous.height / 2)
            compare(pager.currentPage, page)
        }

        review.goLast()
        var lastRow = rows[rows.length - 1]
        tryVerify(function() { return rowFits(lastRow) })
        verify(findChild(lastRow, "blackMoveCell").isCurrent)
        var white = findChild(lastRow, "whiteMoveCell")
        mouseClick(white, white.width / 2, white.height / 2)
        compare(review.currentIndex, data.plies - 1)
        verify(white.isCurrent)
        review.goFirst()
        tryCompare(pager, "contentY", 0)
    }

    function test_denseArchiveReplayKeepsATimedRowAndBothControlsUsable() {
        screen.item.selectGameForReview({game_id: "dense-sheet", opponent_name: "Opponent",
                                        opponent_rating: 1660, rating_diff: 6,
                                        result: "win", speed: "rapid", rated: true, termination: "mate",
                                        opening_name: "Italian Game: Giuoco Pianissimo, Italian Four Knights Variation",
                                        created_at_ms: 1795500619000, your_color: "white",
                                        your_analysis: {accuracy: 92, inaccuracies: 1, mistakes: 1, blunders: 0}})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        // Enough plies to need a second page now that the sheet holds several pairs per line.
        var moves = []
        var fens = [startFen]
        var clocks = []
        for (var ply = 0; ply < 30; ply++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][ply % 4])
            fens.push(startFen)
            clocks.push(600000 - Math.floor(ply / 2) * 10000)
        }
        endpoint.reply({type: "GameMoves", request_id: requestId, moves: moves,
                        fens: fens, clock_ms: clocks,
                        analysis: [{eval_cp: 12, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. d4 was best."}]})
        var review = screen.item
        review.goNext()
        review.requestCloudEvaluation()
        var cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 29, knodes: 22000, eval_cp: 12, best_line: ["e4"]}})
        verify(waitForRendering(review))
        var pager = findChild(review, "reviewMoveList")
        var row = findChild(pager, "archiveMoveRow")
        verify(row.hasClock)
        verify(pager.pageHeight >= row.height)
        verify(findChild(review, "cloudBestLineButton").visible)
        verify(findChild(review, "reviewMoveJudgment").visible)
        var next = findChild(pager, "pageDownButton")
        var previous = findChild(pager, "pageUpButton")
        mouseClick(next, next.width / 2, next.height / 2)
        compare(pager.currentPage, 2)
        mouseClick(previous, previous.width / 2, previous.height / 2)
        compare(pager.currentPage, 1)
        compare(review.currentIndex, 1)
    }

    function test_exploreStatusReportsFailuresAndCheckmateAlongsideTheCandidate() {
        var base = "7k/5Q2/6K1/8/8/8/8/8 w - - 0 1"
        var afterMate = "7k/6Q1/6K1/8/8/8/8/8 b - - 1 1"
        var requestId = choose("candidate-status")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [base], moves: []})
        var review = screen.item
        var status = findChild(review, "reviewPositionStatus")
        review.beginExploration()
        compare(status.text, "Loading legal moves…")
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: base, fen: base, legal_moves: [{from: "f7", to: "g7"}]})
        verify(review.requestExplorationMove("f7", "g7"))
        compare(status.text, "Applying move…")

        var firstAttempt = review.pendingAnalysisRequestId
        endpoint.reply({type: "AnalysisFailed", request_id: firstAttempt, message: "Retry this move"})
        compare(status.text, "Retry this move")
        verify(review.requestExplorationMove("f7", "g7"))
        endpoint.reply({type: "AnalysisFailed", request_id: firstAttempt, message: "stale error"})
        compare(status.text, "Applying move…")
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: base, fen: afterMate, san: "Qg7#", legal_moves: [],
                        status: "checkmate", in_check: true})
        compare(status.text, "Checkmate — candidate line ends.")
        compare(review.currentFen(), afterMate)
        var row = findChild(review, "candidateMoveRow")
        compare(row.whiteMove.san, "Qg7#")
        review.undoExplorationMove()
        compare(status.text, "Loading legal moves…")
        compare(review.variationMoves, [])
        compare(review.currentFen(), base)
    }

    // Evaluations read as on Lichess's analysis board (lila renderEval):
    // pawns rounded to one decimal and capped at 99, mates as "#N".
    function test_reviewWritesEvaluationsAsLichessDoes_data() {
        return [
            {tag: "rounds half up", entry: {eval_cp: 85}, label: "+0.9"},
            {tag: "black ahead", entry: {eval_cp: -120}, label: "-1.2"},
            {tag: "near zero", entry: {eval_cp: -4}, label: "0.0"},
            {tag: "capped", entry: {eval_cp: 15000}, label: "+99.0"},
            {tag: "capped for black", entry: {eval_cp: -15000}, label: "-99.0"},
            {tag: "white mates", entry: {mate_in: 3}, label: "#3"},
            {tag: "black mates", entry: {mate_in: -2}, label: "#-2"},
            {tag: "no evaluation", entry: {}, label: ""}
        ]
    }

    function test_reviewWritesEvaluationsAsLichessDoes(data) {
        var requestId = choose("eval-labels")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [startFen, startFen], moves: ["e4"]})
        compare(screen.item.evalLabel(data.entry), data.label)
    }

    function test_reviewKeepsSparseAnalysisWithItsMove() {
        var requestId = choose("sparse-analysis")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [startFen, startFen, startFen, startFen], moves: ["e4", "e5", "Nf3"],
                        analysis: [{eval_cp: 0}, {}, {mate_in: 0, judgment: "Mistake"}]})
        var review = screen.item
        var judgment = findChild(review, "reviewMoveJudgment")
        review.goNext()
        compare(review.evalLabel(review.displayedArchiveAnalysis), "0.0")
        verify(!judgment.visible)
        review.goNext()
        compare(review.evalLabel(review.displayedArchiveAnalysis), "")
        verify(!judgment.visible)
        review.goNext()
        compare(review.evalLabel(review.displayedArchiveAnalysis), "#0")
        compare(judgment.text, "Mistake")
        verify(judgment.visible)
    }

    function test_exploreJudgmentFollowsTheArchivedMove() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var archiveE4 = afterE4.replace(" - ", " e3 ")
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var e4Comment = "Inaccuracy. d4 was best."
        var e5Comment = "Mistake. c5 was best."
        var requestId = choose("archive-judgments")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [startFen, archiveE4, afterE5], moves: ["e4", "e5"],
                        analysis: [
                            {eval_cp: 0, judgment: "Inaccuracy", judgment_comment: e4Comment},
                            {eval_cp: 50, judgment: "Mistake", judgment_comment: e5Comment}
                        ]})
        var review = screen.item
        var judgment = findChild(review, "reviewMoveJudgment")
        verify(!judgment.visible)
        review.goNext()
        verify(judgment.visible)
        compare(judgment.text, e4Comment)

        var afterC5 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

        function loadBase(requestedFen) {
            endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                            requested_fen: requestedFen, fen: afterE4,
                            legal_moves: [{from: "e7", to: "e5"}, {from: "c7", to: "c5"}]})
            compare(review.currentFen(), afterE4)
            verify(judgment.visible)
            compare(judgment.text, e4Comment)
        }

        function playC5() {
            verify(review.requestExplorationMove("c7", "c5"))
            verify(judgment.visible)
            endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                            from_fen: afterE4, fen: afterC5, san: "c5"})
            compare(review.currentFen(), afterC5)
            compare(review.variationMoves, ["c5"])
            verify(!judgment.visible)
        }

        review.beginExploration()
        loadBase(archiveE4)
        playC5()
        review.requestCloudEvaluation()
        var cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(cloud.fen, afterC5)
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 24, knodes: 50, eval_cp: 10, best_line: ["Nf3"]}})
        compare(review.cloudBestMoves, ["Nf3"])
        verify(!judgment.visible)

        review.undoExplorationMove()
        loadBase(afterE4)
        compare(review.cloudBestMoves, [])
        playC5()
        review.rebaseExploration()
        loadBase(archiveE4)
        playC5()
        review.stopExploration()
        compare(review.currentFen(), archiveE4)
        verify(judgment.visible)
        compare(judgment.text, e4Comment)

        review.beginExploration()
        loadBase(archiveE4)
        playC5()
        var archiveRow = findChild(review, "archiveMoveRow")
        compare(archiveRow.whiteMove.judgment, "Inaccuracy")
        compare(archiveRow.blackMove.judgment, "Mistake")
        var archivedMove = findChild(archiveRow, "blackMoveCell")
        mouseClick(archivedMove, archivedMove.width / 2, archivedMove.height / 2)
        compare(review.currentIndex, 2)
        compare(review.variationMoves, [])
        verify(judgment.visible)
        compare(judgment.text, e5Comment)
        compare(review.cloudBestMoves, [])

        // Playing the game's own move follows the game, so its judgment stays visible.
        review.goPrev()
        loadBase(archiveE4)
        verify(review.requestExplorationMove("e7", "e5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: afterE4, fen: afterE5, san: "e5"})
        compare(review.currentIndex, 2)
        compare(review.variationMoves, [])
        verify(judgment.visible)
        compare(judgment.text, e5Comment)
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: afterE5, fen: afterE5, legal_moves: []})
        review.requestCloudEvaluation()
        cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(cloud.fen, afterE5)
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 24, knodes: 50, eval_cp: 10, best_line: ["Nf3"]}})
        review.stopExploration()
        compare(review.currentIndex, 2)
        compare(review.cloudBestMoves, ["Nf3"])
    }

    function test_exploreRefreshCoversFootprintAndOverlappingPulses_data() {
        return [
            {tag: "new move before the first pulse ends", highlights: false, settleFirst: false,
             squares: ["e2", "e4", "e5", "e7"]},
            {tag: "old last-move marks still need clearing", highlights: true, settleFirst: true,
             squares: ["e2", "e4", "e5", "e7"]},
            {tag: "hidden last-move marks do not expand the pulse", highlights: false, settleFirst: true,
             squares: ["e5", "e7"]}
        ]
    }

    function test_exploreRefreshCoversFootprintAndOverlappingPulses(data) {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply({type: "SettingsState", highlight_last_move: data.highlights})
        var requestId = choose("explore-refresh")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [startFen, afterE4], moves: ["e4"]})
        var review = screen.item
        review.beginExploration()
        compare(review.flashSquares, [])
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen, legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.requestExplorationMove("e2", "e4"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: startFen, fen: afterE4, san: "e4", legal_moves: [{from: "e7", to: "e5"}]})
        // The game's own move follows the game, which reloads the archived position.
        compare(review.currentIndex, 1)
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: afterE4, fen: afterE4, legal_moves: [{from: "e7", to: "e5"}]})
        compare(review.flashSquares.slice().sort(), ["e2", "e4"])
        if (data.settleFirst) tryVerify(function() { return review.flashSquares.length === 0 })

        verify(review.requestExplorationMove("e7", "e5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: afterE4, fen: afterE5, san: "e5", legal_moves: []})
        compare(review.flashSquares.slice().sort(), data.squares)
        var e5 = findChild(review, "boardSquare-e5")
        verify(findChild(e5, "refreshFlash").visible && e5.fastRefresh)
        tryVerify(function() { return review.flashSquares.length === 0 })

        review.undoExplorationMove()
        compare(review.currentFen(), afterE4)
        compare(review.variationMoves, [])
        compare(review.flashSquares.slice().sort(), data.highlights ? ["e2", "e4", "e5", "e7"] : ["e5", "e7"])
    }

    function test_specialMoveReplayHighlightsEndpointsAndRefreshesEveryChangedPiece() {
        var beforeCastle = "4k3/8/8/8/8/8/8/4K2R w K - 0 1"
        var afterCastle = "4k3/8/8/8/8/8/8/5RK1 b - - 1 1"
        var afterReply = "8/3k4/8/8/8/8/8/5RK1 w - - 2 2"
        app.openGame("castle-history")
        var snapshot = boardState("castle-history")
        snapshot.fen = afterReply
        snapshot.position_history = [beforeCastle, afterCastle, afterReply]
        snapshot.move_history = ["O-O", "Kd7"]
        snapshot.last_move = ["e8", "d7"]
        endpoint.reply(snapshot)
        var board = screen.item
        board.showHistoryPosition(0)
        tryVerify(function() { return board.flashSquares.length === 0 })
        board.showHistoryPosition(1)
        compare(board.flashSquares.slice().sort(), ["e1", "f1", "g1", "h1"])
        verify(findChild(board, "boardSquare-e1").isLastMove)
        verify(findChild(board, "boardSquare-g1").isLastMove)
        verify(!findChild(board, "boardSquare-f1").isLastMove)
        verify(!findChild(board, "boardSquare-h1").isLastMove)

        var beforeCapture = "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 4"
        var afterCapture = "4k3/8/3P4/8/8/8/8/4K3 b - - 0 4"
        app.navigateTo("GameHistoryScreen.qml")
        var requestId = choose("en-passant-history")
        endpoint.reply({type: "GameMoves", request_id: requestId,
                        fens: [beforeCapture, afterCapture], moves: ["exd6"]})
        var review = screen.item
        review.goNext()
        compare(review.flashSquares.slice().sort(), ["d5", "d6", "e5"])
        verify(findChild(review, "boardSquare-e5").isLastMove)
        verify(findChild(review, "boardSquare-d6").isLastMove)
        verify(!findChild(review, "boardSquare-d5").isLastMove)
    }

    // A Chess960 castle is marked as its UCI names it on Lichess, king onto
    // rook, wherever it is shown: live from the backend's last move, and the
    // same when the board steps back to it or Review shows it. Here O-O
    // leaves the king on g1 and takes the h1 rook to f1 (g1h1).
    function test_aChess960CastleIsMarkedKingOntoRookWhereverItIsShown() {
        var before = "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBB1KR w KQkq - 2 2"
        var castled = "qnrbb1kr/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBBRK1 b kq - 3 2"
        var replied = "qnrbbrk1/pppppppp/6n1/8/8/6N1/PPPPPPPP/QNRBBRK1 w - - 4 3"
        var marked = function(screenItem) {
            return ["f1", "g1", "h1", "f8", "g8", "h8"].filter(function(square) {
                return findChild(screenItem, "boardSquare-" + square).isLastMove
            })
        }
        app.openGame("castle-960")
        var snapshot = boardState("castle-960")
        snapshot.variant = "chess960"
        snapshot.fen = replied
        snapshot.position_history = [before, castled, replied]
        snapshot.move_history = ["O-O", "O-O"]
        snapshot.last_move = ["g8", "h8"]
        endpoint.reply(snapshot)
        var board = screen.item
        compare(marked(board), ["g8", "h8"])
        board.showHistoryPosition(1)
        compare(marked(board), ["g1", "h1"])

        app.navigateTo("GameHistoryScreen.qml")
        screen.item.selectGameForReview({game_id: "castle-960-review", opponent_name: "Opp", variant: "chess960"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [before, castled, replied], moves: ["O-O", "O-O"]})
        var review = screen.item
        review.goNext()
        compare(marked(review), ["g1", "h1"])
        review.goNext()
        compare(marked(review), ["g8", "h8"])
    }

    function test_exploreRefreshTracksTheCheckedKingWithoutPieceChanges() {
        var fen = "4k3/8/8/8/8/8/4r3/4K3 w - - 0 1"
        var requestId = choose("check-refresh")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [fen], moves: []})
        var review = screen.item
        var king = findChild(review, "boardSquare-e1")
        review.beginExploration()
        compare(review.flashSquares, [])
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: fen, fen: fen, legal_moves: [{from: "e1", to: "e2"}],
                        status: "check", in_check: true})
        compare(review.currentFen(), fen)
        verify(king.isCheckSquare && king.flashRefresh)
        compare(review.flashSquares, ["e1"])
        tryVerify(function() { return review.flashSquares.length === 0 })
        verify(king.isCheckSquare && !king.fastRefresh)

        review.stopExploration()
        compare(review.currentFen(), fen)
        verify(!king.isCheckSquare && king.flashRefresh)
        compare(review.flashSquares, ["e1"])
    }

    function test_exploreRefreshIgnoresNormalizationAndUnappliedMoves() {
        var archiveFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1"
        var normalized = archiveFen.replace(" e3 ", " - ")
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var requestId = choose("normalize-refresh")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [archiveFen], moves: []})
        var review = screen.item
        review.beginExploration()
        var initial = review.pendingAnalysisRequestId
        endpoint.reply({type: "AnalysisPosition", request_id: initial,
                        requested_fen: archiveFen, fen: normalized, legal_moves: [{from: "e7", to: "e5"}]})
        compare(review.currentFen(), normalized)
        compare(review.flashSquares, [])

        verify(review.requestExplorationMove("e7", "e5"))
        endpoint.reply({type: "AnalysisMove", request_id: initial,
                        from_fen: normalized, fen: afterE5, san: "e5", legal_moves: []})
        compare(review.currentFen(), normalized)
        compare(review.flashSquares, [])
        endpoint.reply({type: "AnalysisFailed", request_id: review.pendingAnalysisRequestId,
                        message: "Move rejected"})
        compare(review.currentFen(), normalized)
        compare(review.flashSquares, [])
    }

    function latestHomeRequest() {
        var messages = endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestHome"
        })
        return messages[messages.length - 1].request_id
    }

    function test_signInProbeCannotOverwriteAuthenticatedConnectivity() {
        endpoint.reply({type: "AuthenticationRequired"})
        var probe = {type: "ConnectivityState", online: false, wifi_connected: false,
                     message: "Wi-Fi is disconnected"}
        endpoint.reply(probe)
        compare(app.connectivityLabel(false), "Offline — Wi-Fi disconnected")
        compare(app.connectionMessage, probe.message)

        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(app.connectivityLabel(false), "Connecting…")
        compare(app.wifiConnected, null)
        compare(app.connectionMessage, "")
        endpoint.reply(probe)
        compare(app.connectivityLabel(false), "Connecting…")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "active", is_my_turn: true}]})
        compare(app.connectivityLabel(false), "Online")
        app.openGame("active")
        endpoint.reply(boardState("active"))
        endpoint.reply(probe)
        compare(app.connectivityLabel(false), "Online")
        compare(app.wifiConnected, true)
        compare(screen.item.gameId, "active")

        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: true,
                        message: "Can't reach Lichess. Check your connection and retry."})
        compare(app.connectivityLabel(false), "Offline — Lichess unreachable")
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "ConnectivityState", online: true, wifi_connected: null})
        compare(app.connectivityLabel(false), "Online")
    }

    // Lichess answering with an error is no connection problem: Home names
    // the reason and the bar stays online, even after an earlier offline read.
    function test_aLichessErrorOnHomeLeavesTheAppOnline() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: true,
                        message: "Can't reach Lichess. Check your connection and retry."})
        compare(app.connectivityLabel(false), "Offline — Lichess unreachable")
        verify(home.refreshGames(true))
        var reason = "Couldn't load your games. Lichess is having trouble. Try again shortly."
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: true,
                        lichess_answered: true, message: reason})
        compare(app.connectivityLabel(false), "Online")
        compare(app.connectionMessage, "")
        var notice = findChild(home, "homeGamesLoadStatus")
        verify(notice.visible)
        compare(notice.text, reason)
    }

    // Beside an action in the bar, the offline status takes its short form.
    function test_theBarShortensTheOfflineStatusBesideAnAction() {
        app.navigateTo("HomeScreen.qml")
        var bar = findChild(app, "connectivityBar")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: false,
                        message: "Wi-Fi is disconnected"})
        compare(bar.connectivityText, "Offline — Wi-Fi disconnected")
        app.reviewVariationDrafts = {"a:1": {gameId: "a", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: startFen, nodes: []}]}, game: null}}
        verify(findChild(app, "variationRecoveryButton").visible)
        compare(bar.connectivityText, "Wi-Fi disconnected")
        app.reviewVariationDrafts = {}
        compare(bar.connectivityText, "Offline — Wi-Fi disconnected")
    }

    function test_freshSelectedBoardFrameRecoversTheConnectionBadge() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "active", is_my_turn: true}]})
        verify(home.refreshGames(true))
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: false,
                        message: "Wi-Fi is disconnected"})
        compare(app.connectivityLabel(false), "Offline — Wi-Fi disconnected")
        findChild(home, "homeResumeButton").clicked()
        var cached = boardState("active")
        cached.game_stream_connected = true
        endpoint.reply(cached)
        var preview = showPendingMovePreview()
        verify(screen.item.previewFen.length > 0)
        compare(app.connectivityLabel(false), "Offline — Wi-Fi disconnected")

        var predicted = Object.assign({}, cached, {
            fen: preview.fen, turn: preview.turn, last_move: preview.last_move,
            position_history: [startFen, preview.fen], move_history: ["e4"],
            resolved_move_request_id: preview.request_id
        })
        endpoint.reply(predicted)
        compare(screen.item.fen, predicted.fen)
        verify(!app.online)
        endpoint.reply(Object.assign({}, predicted, {game_id: "previous", from_game_stream: true}))
        verify(!app.online)
        endpoint.reply(Object.assign({}, predicted, {from_game_stream: true}))
        compare(app.connectivityLabel(false), "Online")
        compare(app.wifiConnected, null)
        compare(app.connectionMessage, "")
        compare(screen.item.fen, predicted.fen)
    }

    function test_homeGamesAndRatingsAreScopedToTheCurrentVisit() {
        app.navigateTo("HomeScreen.qml")
        var previous = latestHomeRequest()
        verify(previous > 0)
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var current = latestHomeRequest()
        verify(current > previous)

        endpoint.reply({type: "HomeLoadFailed", request_id: previous,
                        wifi_connected: false, message: "Old failure"})
        endpoint.reply({type: "HomeRatings", request_id: previous,
                        ratings: [{speed: "rapid", rating: 900}]})
        compare(home.loadedOnce, false)
        compare(home.loadError, "")
        compare(home.ratings.length, 0)

        endpoint.reply({type: "HomeState", request_id: current, wifi_connected: true,
                        ongoing_games: [{game_id: "ongoing", is_my_turn: true}]})
        verify(home.loadedOnce)
        verify(app.online)
        compare(home.ratings.length, 0)
        var resume = findChild(home, "homeResumeButton")
        verify(resume && resume.enabled)
        resume.clicked()
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "ongoing"})

        endpoint.reply({type: "HomeLoadFailed", request_id: current,
                        wifi_connected: false, message: "Departed screen"})
        verify(app.online)
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "HomeRatings", request_id: current,
                        ratings: [{speed: "rapid", rating: 900}]})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        endpoint.reply({type: "TokenVerified", username: "new player"})
        home = screen.item
        compare(home.ratings.length, 0)
        var reopened = latestHomeRequest()
        verify(reopened > current)
        endpoint.reply({type: "HomeRatings", request_id: reopened,
                        ratings: [{speed: "rapid", rating: 1500}]})
        compare(home.ratings[0].rating, 1500)
        verify(!home.loadedOnce)
    }

    // New game shows the account's rating for the chosen speed. Home asks
    // for ratings, and the reply can land while New game is open; as on
    // Home, only the newest read that asks for ratings may set them.
    function test_ratingsReachNewGame() {
        app.navigateTo("HomeScreen.qml")
        var first = latestHomeRequest()
        endpoint.reply({type: "HomeRatings", request_id: first, ratings: [{speed: "rapid", rating: 1500}]})
        app.navigateTo("SeekScreen.qml")
        var line = findChild(screen.item, "seekSpeedRating")
        verify(line.visible)
        compare(line.text, "Your Rapid rating: 1500")

        // A newer read is still open when New game opens. A games-only
        // refresh after it leaves ratings to that read.
        app.navigateTo("HomeScreen.qml")
        var second = latestHomeRequest()
        verify(second > first)
        verify(screen.item.refreshGames(true))
        verify(latestHomeRequest() > second)
        app.navigateTo("SeekScreen.qml")
        line = findChild(screen.item, "seekSpeedRating")
        compare(line.text, "Your Rapid rating: 1500")
        endpoint.reply({type: "HomeRatingsCached", request_id: second,
                        ratings: [{speed: "rapid", rating: 1505, provisional: true}]})
        compare(line.text, "Your Rapid rating: 1505?")
        endpoint.reply({type: "HomeRatings", request_id: second, ratings: [{speed: "rapid", rating: 1512}]})
        compare(line.text, "Your Rapid rating: 1512")
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        // Replies to an older read, or a replay after the read settled, change nothing.
        endpoint.reply({type: "HomeRatings", request_id: first, ratings: [{speed: "rapid", rating: 900}]})
        endpoint.reply({type: "HomeRatingsCached", request_id: second, ratings: [{speed: "rapid", rating: 901}]})
        compare(line.text, "Your Rapid rating: 1512")

        // The next account starts without these.
        endpoint.reply({type: "AuthenticationRequired"})
        compare(app.speedRatings, [])
        endpoint.reply({type: "HomeRatings", request_id: second, ratings: [{speed: "rapid", rating: 1512}]})
        compare(app.speedRatings, [])
        endpoint.reply({type: "TokenVerified", username: "other player"})
        var third = latestHomeRequest()
        verify(third > second)
        app.navigateTo("SeekScreen.qml")
        line = findChild(screen.item, "seekSpeedRating")
        verify(!line.visible)
        endpoint.reply({type: "HomeRatings", request_id: second, ratings: [{speed: "rapid", rating: 1512}]})
        verify(!line.visible)
        endpoint.reply({type: "HomeRatings", request_id: third, ratings: [{speed: "rapid", rating: 1610}]})
        verify(line.visible)
        compare(line.text, "Your Rapid rating: 1610")
    }

    // A ratings wait restored at startup is what Home shows without asking
    // again; New game shows the same ratings.
    function test_restoredRatingsWaitReachesNewGame() {
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "HomeReadCooldowns", username: "player",
                        ratings: {message: "Lichess is limiting rating requests. Trying again shortly.",
                                  retry_after_ms: 5000000000, ratings: [{speed: "rapid", rating: 1582}]}})
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(screen.item.ratings.length, 1)
        app.navigateTo("SeekScreen.qml")
        compare(findChild(screen.item, "seekSpeedRating").text, "Your Rapid rating: 1582")
    }

    // The root's copy of the ongoing games, "id*" when it awaits your move.
    function accountGames() {
        return app.accountOngoingGames.map(function(game) { return game.game_id + (game.is_my_turn ? "*" : "") })
    }

    // The live board's Next game reads the account's ongoing games from the
    // root. Home asks for them and, as with ratings, only the newest games
    // read may set them, even once Home is gone. Sign-out clears them.
    function test_ongoingGamesFollowTheNewestHomeRead() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: first, ongoing_games: [
            {game_id: "a", is_my_turn: true, opponent_name: "Rival"}, {game_id: "b", is_my_turn: false}]})
        compare(accountGames(), ["a*", "b"])
        compare(Object.keys(app.accountOngoingGames[0]).sort(), ["board_supported", "game_id", "is_my_turn"])

        verify(home.refreshGames(true))
        var second = latestHomeRequest()
        verify(second > first)
        var cached = {games: [{game_id: "c", is_my_turn: true}], age_ms: 0}
        endpoint.reply({type: "HomeGamesCached", request_id: first, cached_games: cached})
        compare(accountGames(), ["a*", "b"])
        endpoint.reply({type: "HomeGamesCached", request_id: second, cached_games: cached})
        compare(accountGames(), ["c*"])

        // The read lands after Home is gone, on the board that shows them.
        app.openGame("c")
        var board = screen.item
        endpoint.reply({type: "HomeState", request_id: first, ongoing_games: [{game_id: "z", is_my_turn: true}]})
        compare(accountGames(), ["c*"])
        endpoint.reply({type: "HomeState", request_id: second, ongoing_games: [
            {game_id: "c", is_my_turn: true}, {game_id: "d", is_my_turn: true, board_supported: false}]})
        compare(accountGames(), ["c*", "d*"])
        compare(board.accountOngoingGames, app.accountOngoingGames)
        compare(board.accountOngoingGames[1].board_supported, false)
        // A replay after the read settled changes nothing.
        endpoint.reply({type: "HomeGamesCached", request_id: second, cached_games: cached})
        compare(accountGames(), ["c*", "d*"])

        // A failed read keeps the last games unless it brings a cache.
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is down"})
        compare(accountGames(), ["c*", "d*"])
        app.navigateTo("HomeScreen.qml")
        var failed = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: failed, message: "Lichess is down",
                        cached_games: {games: [{game_id: "e", is_my_turn: false}], age_ms: 0}})
        compare(accountGames(), ["e"])

        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(app.accountOngoingGames, [])
        endpoint.reply({type: "HomeState", request_id: failed, ongoing_games: [{game_id: "e", is_my_turn: true}]})
        compare(app.accountOngoingGames, [])
    }

    // A correspondence game ("days per move") with White, the account, to move.
    function correspondenceState(gameId, extra) {
        var state = boardState(gameId)
        state.legal_moves = [{from: "e2", to: "e4", promotion: null, san: "e4"}]
        state.initial_clock_ms = null
        state.correspondence_time_ms = 172800000
        state.white_time_ms = 259200000
        state.black_time_ms = 259200000
        state.game_description = "Casual Correspondence"
        state.game_stream_connected = true
        for (var key in extra) state[key] = extra[key]
        return state
    }

    // Correspondence from end to end: the board offers Back and Next game
    // between moves, Next game opens the next game awaiting your move as
    // Home's Resume does, and the list follows the boards and account events.
    function test_correspondenceBoardLeadsToTheNextGameAwaitingYou() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [
            {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800},
            {game_id: "corrB", is_my_turn: false, speed: "correspondence"},
            {game_id: "corrC", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 86400},
            {game_id: "corrD", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 3600}]})
        findChild(home, "homeResumeButton").clicked()
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "ResumeGame", game_id: "corrA"})
        var board = screen.item
        var back = findChild(app, "topBarBackButton")
        endpoint.reply(correspondenceState("corrA"))
        var next = findChild(board, "boardNextGameButton")
        verify(back.visible && next.visible)
        compare(next.text, "Next game (2)")

        board.onBoardGesture("e2", "e4")
        // Correspondence moves wait for Confirm by default, and neither way
        // off the board shows while one does.
        verify(board.pendingMoveConfirmation !== null)
        verify(!back.visible && !next.visible)
        board.confirmPendingMove()
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        verify(!back.visible && !next.visible)
        var afterE4 ="rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: [],
            last_move: ["e2", "e4"], position_history: [startFen, afterE4], move_history: ["e4"],
            resolved_move_request_id: move.request_id}))
        verify(back.visible && next.visible)
        // The board's own snapshot says this game no longer awaits you.
        compare(accountGames(), ["corrA", "corrB", "corrC*", "corrD*"])
        compare(next.text, "Next game (2)")
        compare(board.nextGameIds, ["corrC", "corrD"])

        var sent = endpoint.sentMessages.length
        tryVerify(function() { return findChild(board, "nextGameTapGuard").armed }, 3000)
        mouseClick(next, next.width / 2, next.height / 2)
        compare(endpoint.sentMessages.slice(sent), [{type: "LeaveGame", game_id: "corrA"},
                                                    {type: "ResumeGame", game_id: "corrC"}])
        var second = screen.item
        verify(second !== board)
        compare(second.requestedGameId, "corrC")
        verify(second.awaitingBoard && back.visible)
        next = findChild(second, "boardNextGameButton")
        verify(!next.visible)
        endpoint.reply(correspondenceState("corrC"))
        verify(back.visible && next.visible)
        compare(second.nextGameIds, ["corrD"])
        compare(next.text, "Next game (1)")

        // A finish elsewhere drops that game, and an account event brings
        // another round: after corrC the list wraps past corrA to corrB.
        endpoint.reply({type: "GameFinished", game_id: "corrD"})
        compare(accountGames(), ["corrA", "corrB", "corrC*"])
        verify(!next.visible)
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "corrB", is_my_turn: true}})
        compare(second.nextGameIds, ["corrB"])
        verify(next.visible)
        compare(next.text, "Next game (1)")

        // Back still leads Home, which reads the games afresh.
        verify(waitForRendering(back))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        compare(endpoint.sentMessages.filter(function(message) {
            return message.type === "LeaveGame"
        }).map(function(message) { return message.game_id }), ["corrA", "corrC"])
    }

    function test_ratingsCacheUsesThePendingRatingsRequest() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var gamesRequest = latestHomeRequest()
        endpoint.reply({type: "HomeRatings", request_id: gamesRequest, ratings: []})
        home.refreshRatings()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request, {type: "RequestHomeRatings", request_id: home.ratingsRequestId, replay_cached: true})
        var cached = [{speed: "rapid", rating: 1520, provisional: true}]
        endpoint.reply({type: "HomeRatingsCached", request_id: gamesRequest, ratings: cached})
        compare(home.ratings.length, 0)

        endpoint.reply({type: "HomeRatingsCached", request_id: request.request_id, ratings: cached})
        compare(home.ratings, cached)
        verify(home.ratingsLoadPending && home.gamesLoadPending && !app.connectivityKnown)
        var status = findChild(home, "homeRatingsStatus")
        compare(status.text, "Refreshing ratings…\nShowing the last loaded ratings.")
        compare(findChild(home, "homeRating_rapid").text, "1520?")

        var updated = [{speed: "rapid", rating: 1530}]
        endpoint.reply({type: "HomeRatings", request_id: request.request_id, ratings: updated})
        verify(!home.ratingsLoadPending && home.gamesLoadPending && !status.visible)
        endpoint.reply({type: "HomeRatingsCached", request_id: request.request_id, ratings: cached})
        compare(home.ratings, updated)
    }

    function test_refreshAllKeepsThePendingRatingsRequest() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var playing = [{game_id: "playing", is_my_turn: true}]
        var original = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: original, ongoing_games: playing})
        var refresh = findChild(home, "homeRefreshButton")
        verify(refresh.visible && refresh.enabled)
        var before = endpoint.sentMessages.length
        refresh.clicked()
        var newGames = latestHomeRequest()
        verify(newGames > original)
        compare(endpoint.sentMessages.slice(before), [
            {type: "RequestHome", request_id: newGames, games_only: true},
            {type: "RequestChallenges", replay_cached: true}
        ])
        home.refreshRatings()
        compare(endpoint.sentMessages.length, before + 2)
        compare(home.ratingsRequestId, original)
        endpoint.reply({type: "HomeRatings", request_id: original, ratings: [{speed: "rapid", rating: 1510}]})
        verify(!home.ratingsLoadPending && home.gamesLoadPending)
        compare(home.ratings[0].rating, 1510)

        endpoint.reply({type: "HomeState", request_id: newGames, ongoing_games: playing})
        refresh.clicked()
        compare(home.ratingsRequestId, latestHomeRequest())
        verify(home.ratingsRequestId > newGames && home.ratingsLoadPending)
        verify(endpoint.sentMessages[before + 2].games_only !== true)
    }

    function test_ratedFinishesQueueOneRatingsReadAfterTheCurrentRead() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var original = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: original, ongoing_games: []})
        var count = endpoint.sentMessages.length
        endpoint.reply({type: "GameFinished", game_id: "casual", rated: false})
        endpoint.reply({type: "GameFinished", game_id: "aborted", rated: true, aborted: true})
        endpoint.reply({type: "GameFinished", game_id: "unknown"})
        verify(!home.ratingsRefreshQueued)

        var finish = {type: "GameFinished", game_id: "rated01", rated: true}
        endpoint.reply(finish)
        endpoint.reply(finish)
        endpoint.reply({type: "GameFinished", game_id: "rated02", rated: true})
        verify(home.ratingsRefreshQueued && home.ratingsLoadPending)
        compare(endpoint.sentMessages.length, count)
        endpoint.reply({type: "HomeRatings", request_id: original, ratings: [{speed: "rapid", rating: 1500}]})
        tryCompare(endpoint.sentMessages, "length", count + 1)
        var request = home.ratingsRequestId
        compare(endpoint.sentMessages[count], {type: "RequestHomeRatings", request_id: request})
        verify(!home.ratingsRefreshQueued)
        compare(latestHomeRequest(), original)
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1510}]})
        endpoint.reply(finish)
        verify(!home.ratingsRefreshQueued)
        compare(home.ratings[0].rating, 1510)

        endpoint.reply({type: "GameFinished", game_id: "rated03", rated: true})
        tryCompare(endpoint.sentMessages, "length", count + 2)
        compare(endpoint.sentMessages[count + 1], {type: "RequestHomeRatings", request_id: home.ratingsRequestId})
    }

    function test_ratingDeltaWithUnknownModeSharesTheRatedFinishRefresh() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var original = latestHomeRequest()
        var ratings = [{speed: "rapid", rating: 1500}]
        endpoint.reply({type: "HomeState", request_id: original, ongoing_games: []})
        endpoint.reply({type: "HomeRatings", request_id: original, ratings: ratings})
        var count = endpoint.sentMessages.length
        var delta = {type: "RatingDiff", game_id: "legacy01", rating_diff: 8}
        endpoint.reply({type: "GameFinished", game_id: delta.game_id})
        endpoint.reply(delta)
        verify(home.ratingsRefreshQueued)
        compare(home.ratings, ratings)
        tryCompare(endpoint.sentMessages, "length", count + 1)
        var request = home.ratingsRequestId
        compare(endpoint.sentMessages[count], {type: "RequestHomeRatings", request_id: request})
        endpoint.reply({type: "GameFinished", game_id: delta.game_id, rated: true})
        endpoint.reply(delta)
        verify(!home.ratingsRefreshQueued)
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1508}]})
        compare(home.ratings[0].rating, 1508)
    }

    function test_casualAndAbortedFinishesSuppressLateRatingDeltasAcrossNavigation() {
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "GameFinished", game_id: "casual01", rated: false})
        endpoint.reply({type: "GameFinished", game_id: "aborted1", rated: true, aborted: true})
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "RatingDiff", game_id: "casual01", rating_diff: 8})
        endpoint.reply({type: "RatingDiff", game_id: "aborted1", rating_diff: 8})
        verify(!home.ratingsRefreshQueued)
    }

    // A casual finish while Review's read is out marks its game casual and
    // keeps the rest of what was known of it.
    function test_aCasualFinishKeepsThePendingReviewsGame() {
        var request = choose("casual01")
        endpoint.reply({type: "GameFinished", game_id: "casual01", rated: false})
        replyWithMoves(request, "e4")
        var review = screen.item
        compare(review.pgnGameId, "casual01")
        compare(review.game.opponent_name, "casual01")
        compare(review.game.rated, false)
    }

    // A casual finish settles only the Review of its own game.
    function test_aFinishReachesOnlyItsOwnOpenReview() {
        var request = choose("rated001")
        replyWithMoves(request, "e4")
        var review = screen.item
        compare(review.pgnGameId, "rated001")
        endpoint.reply({type: "GameFinished", game_id: "other001", rated: false})
        compare(review.game, {game_id: "rated001", opponent_name: "rated001"})
        endpoint.reply({type: "GameFinished", game_id: "rated001", rated: false})
        compare(review.game, {game_id: "rated001", opponent_name: "rated001", rated: false, rating_diff: null})
        compare(app.reviewGame, review.game)
    }

    // A draft reopened with nothing known of its game shows only what the
    // export brings: with only moves, no result or side it never learned.
    function test_aBareDraftReviewInventsNoResultOrSide_data() {
        return [{tag: "moves only"}, {tag: "with the export's outcome", outcome: true}]
    }

    function test_aBareDraftReviewInventsNoResultOrSide(data) {
        app.reviewVariationDrafts = {"bare0001:1": {gameId: "bare0001", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: startFen, nodes: []}]}, game: null}}
        findChild(app, "variationRecoveryButton").clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.game_id, "bare0001")
        var replay = {type: "GameMoves", request_id: request.request_id, game_id: "bare0001",
                      moves: ["e4"], fens: [startFen, startFen]}
        if (data.outcome) replay.archive_outcome = {result: "draw", termination: "Stalemate"}
        endpoint.reply(replay)
        var review = screen.item
        compare(review.pgnGameId, "bare0001")
        var result = findChild(review, "reviewResult")
        if (data.outcome) {
            compare(review.game, {game_id: "bare0001", result: "draw", termination: "Stalemate"})
            verify(result.visible)
            return
        }
        compare(review.game, null)
        verify(!result || !result.visible)
        var side = findChild(review, "reviewOpponentName")
        verify(!side || !side.visible)
    }

    // A draft whose game History does not list reopens with what the draft
    // knew of it, and waits for no board's finish.
    function test_aReopenedDraftKeepsWhatItKnewOfItsGame() {
        var game = {game_id: "kept0001", opponent_name: "Kite", your_color: "black", result: "win",
                    termination: "Resignation"}
        app.reviewVariationDrafts = {"kept0001:1": {gameId: "kept0001", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: startFen, nodes: []}]}, game: game}}
        findChild(app, "variationRecoveryButton").clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.game_id, "kept0001")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "kept0001",
                        moves: ["e4"], fens: [startFen, startFen]})
        var review = screen.item
        compare(review.pgnGameId, "kept0001")
        compare(review.game.opponent_name, "Kite")
        compare(review.game.your_color, "black")
        compare(review.game.result, "win")
        compare(review.pendingBoardOutcome, null)
    }

    // A finished board opens its own game's draft in place; another game's
    // draft opens through History.
    function test_aFinishedBoardLeavesAnotherGamesDraftToHistory() {
        app.openGame("board001")
        var snapshot = boardState("board001")
        snapshot.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(snapshot)
        verify(screen.item.gameOver)
        app.reviewVariationDrafts = {"draft001:1": {gameId: "draft001", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: startFen, nodes: []}]}, game: {game_id: "draft001"}}}
        app.reopenVariationDraft("draft001")
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        compare(gameMoveRequests().slice(-1)[0].game_id, "draft001")
    }

    // The export's stand-in name (the account ID) names an opponent the
    // summary left unnamed, and never replaces a name it has.
    function test_anExportsFallbackNameFillsOnlyAMissingName_data() {
        return [{tag: "no name known"}, {tag: "a blank name", prior: "  "}, {tag: "a name known", prior: "Kite", kept: true}]
    }

    function test_anExportsFallbackNameFillsOnlyAMissingName(data) {
        var game = {game_id: "fallback1", your_color: "white"}
        if (data.prior !== undefined) game.opponent_name = data.prior
        screen.item.selectGameForReview(game)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.game_id, "fallback1")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "fallback1", moves: [],
                        fens: [startFen], your_color: "white", archive_opponent: {name: "owl", name_is_fallback: true}})
        compare(screen.item.pgnGameId, "fallback1")
        compare(screen.item.game.opponent_name, data.kept ? "Kite" : "owl")
    }

    // An export that confirms the game rated, without a rating change of its
    // own, keeps the one History showed.
    function test_aRatedExportKeepsHistorysRatingChange() {
        screen.item.selectGameForReview({game_id: "rated002", opponent_name: "Kite", your_color: "white",
                                         result: "win", termination: "Resignation", rated: true, rating_diff: 8})
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "rated002",
                        moves: ["e4"], fens: [startFen, startFen], archive_rated: true})
        var review = screen.item
        compare(review.pgnGameId, "rated002")
        compare(review.game.rated, true)
        compare(review.game.rating_diff, 8)
        verify(findChild(review, "reviewRatingChange").visible)
    }

    // The sign-in Home read is the app's first request: its ratings are kept
    // once Home is gone, and a cache replay after the fresh answer gives way.
    function test_theFirstRequestsRatingsAreKept() {
        var first = endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestHome" && !message.games_only
        })[0]
        compare(first.request_id, 1, "the app's first request")
        endpoint.reply({type: "HomeRatings", request_id: 1, ratings: [{speed: "rapid", rating: 1500}]})
        compare(app.speedRatings, [{speed: "rapid", rating: 1500}])
        endpoint.reply({type: "HomeRatingsCached", request_id: 1, ratings: [{speed: "rapid", rating: 1400}]})
        compare(app.speedRatings, [{speed: "rapid", rating: 1500}])
    }

    // An aborted game changes no rating, whatever it says of rated.
    function test_anAbortedFinishReadsNoRatings() {
        var before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "abort001", rated: true, aborted: true})
        compare(ratingsReads().length, before)
        endpoint.reply({type: "GameFinished", game_id: "rated001", rated: true, aborted: false})
        compare(ratingsReads().length, before + 1)
    }

    // A rating change that lands while a finished board's Review is on its
    // way reaches it, for a game known rated or not said either way.
    function test_aRatingChangeReachesAnAlreadyPendingReview_data() {
        return [{tag: "rated", rated: true}, {tag: "not said"}]
    }

    function test_aRatingChangeReachesAnAlreadyPendingReview(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("rated003")
        var snapshot = boardState("rated003")
        snapshot.outcome = {result: "white", reason: "Resignation"}
        if (data.rated !== undefined) snapshot.rated = data.rated
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, "rated003")
        endpoint.reply({type: "RatingDiff", game_id: "rated003", rating_diff: 15})
        endpoint.reply({type: "GameMoves", game_id: "rated003", request_id: request.request_id,
                        moves: [], fens: [startFen]})
        compare(screen.item.pgnGameId, "rated003")
        compare(screen.item.game.rating_diff, 15)
    }

    function test_finishModeUpdateRefreshesRatingsWithoutReschedulingGames() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var original = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: original,
                        ongoing_games: [{game_id: "finished1", is_my_turn: true}]})
        endpoint.reply({type: "HomeRatings", request_id: original, ratings: [{speed: "rapid", rating: 1500}]})
        endpoint.reply({type: "GameFinished", game_id: "finished1"})
        tryVerify(function() { return latestHomeRequest() > original })
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: []})
        verify(home.refreshGames(true))
        var games = latestHomeRequest()
        var count = endpoint.sentMessages.length
        var correction = {type: "GameFinished", game_id: "finished1", rated: true, metadata_only: true}
        endpoint.reply(correction)
        endpoint.reply(correction)
        verify(home.gamesLoadPending && !home.gamesRefreshQueued)
        tryCompare(endpoint.sentMessages, "length", count + 1)
        var ratings = home.ratingsRequestId
        compare(endpoint.sentMessages[count], {type: "RequestHomeRatings", request_id: ratings})
        endpoint.reply({type: "HomeRatings", request_id: ratings, ratings: [{speed: "rapid", rating: 1508}]})
        endpoint.reply({type: "HomeState", request_id: games, ongoing_games: []})
        compare(home.ratings[0].rating, 1508)
        verify(!home.gamesRefreshQueued && !home.ratingsRefreshQueued)
    }

    function test_ratedFinishWaitsForTheScheduledRatingsRetry() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var original = latestHomeRequest()
        var ratings = [{speed: "rapid", rating: 1500}]
        endpoint.reply({type: "HomeState", request_id: original, ongoing_games: []})
        endpoint.reply({type: "HomeRatings", request_id: original, ratings: ratings,
                        message: "Ratings paused.", retry_after_ms: 5000000000})
        var count = endpoint.sentMessages.length
        endpoint.reply({type: "GameFinished", game_id: "rated04", rated: true})
        verify(home.ratingsRefreshQueued && !home.ratingsLoadPending)
        compare(home.ratings, ratings)
        compare(endpoint.sentMessages.length, count)
        findChild(home, "homeRatingsCooldown").retryAt = Date.now() + 25
        tryCompare(endpoint.sentMessages, "length", count + 1)
        compare(endpoint.sentMessages[count], {type: "RequestHomeRatings", request_id: home.ratingsRequestId})
        verify(home.ratingsLoadPending && !home.ratingsRefreshQueued)
        endpoint.reply({type: "HomeRatings", request_id: home.ratingsRequestId, ratings: ratings})
        compare(endpoint.sentMessages.length, count + 1)
    }

    function test_homeRatingsDoNotMoveTheResumeButton() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "ongoing", is_my_turn: true}]})
        var resume = findChild(home, "homeResumeButton")
        verify(resume && resume.enabled)
        waitForRendering(resume)
        var before = resume.mapToItem(home, 0, 0).y
        endpoint.reply({type: "HomeRatings", request_id: request,
                        ratings: [{speed: "rapid", rating: 1500}]})
        verify(waitForRendering(resume))
        compare(resume.mapToItem(home, 0, 0).y, before)
        compare(home.ratings[0].rating, 1500)
    }

    function test_homeWaitsRestoreBeforeTheFirstRequest_data() {
        return [
            {tag: "games", games: true, ratings: false},
            {tag: "ratings", games: false, ratings: true},
            {tag: "both", games: true, ratings: true}
        ]
    }

    function test_homeWaitsRestoreBeforeTheFirstRequest(data) {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        var gameNotice = "Lichess game-list updates are temporarily unavailable. Retrying automatically."
        var ratingsNotice = "Lichess is limiting rating requests. Trying again shortly."
        var packet = {type: "HomeReadCooldowns", username: "player"}
        if (data.games) packet.games = {message: gameNotice, retry_after_ms: 5000000000,
                                       cached_games: {games: [], age_ms: 1400}}
        if (data.ratings) packet.ratings = {message: ratingsNotice, retry_after_ms: 5000001000,
                                           ratings: [{speed: "rapid", rating: 1582}]}
        endpoint.reply(packet)
        verify(!app.hasToken)
        endpoint.reply({type: "TokenVerified", username: "player"})
        var home = screen.item
        var gameTimer = findChild(home, "homeGamesCooldown")
        var ratingTimer = findChild(home, "homeRatingsCooldown")
        compare(home.loadError, data.games ? gameNotice : "")
        compare(home.loadedOnce, data.games)
        compare(home.gamesLoadPending, !data.games)
        compare(home.ratingsNotice, data.ratings ? ratingsNotice : "")
        compare(home.ratings.length, data.ratings ? 1 : 0)
        compare(gameTimer.running, data.games)
        compare(ratingTimer.running, data.ratings)
        var requests = endpoint.sentMessages.filter(function(msg) {
            return msg.type === "RequestHome" || msg.type === "RequestHomeRatings"
        })
        compare(requests.length, data.games && data.ratings ? 0 : 1)
        if (!data.games) {
            compare(requests[0].type, "RequestHome")
            compare(requests[0].games_only, true)
        } else if (!data.ratings) {
            compare(requests[0].type, "RequestHomeRatings")
        }
        verify(endpoint.sentMessages.some(function(msg) {
            return msg.type === "RequestChallenges" && msg.replay_cached === true
        }))

        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply(packet)
        endpoint.reply({type: "TokenVerified", username: "other player"})
        home = screen.item
        verify(home.gamesLoadPending && !home.loadedOnce)
        compare(home.loadError, "")
        compare(home.ratings.length, 0)
        verify(!findChild(home, "homeRatingsCooldown").running)
    }

    function test_homeWaitsKeepTheirClockAndApplyEventsWhileAway() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var request = latestHomeRequest()
        var game = {game_id: "continuing", is_my_turn: true, correspondence_seconds_left: 180}
        var finished = {game_id: "finished", is_my_turn: true}
        var cachedRatings = [{speed: "rapid", rating: 1582}]
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 5000,
                        message: "Games paused", cached_games: {games: [game, finished], age_ms: 17000}})
        endpoint.reply({type: "HomeRatings", request_id: request, retry_after_ms: 6000,
                        ratings: cachedRatings, message: "Ratings paused"})
        var gamesDeadline = findChild(home, "homeGamesCooldown").retryAt
        var ratingsDeadline = findChild(home, "homeRatingsCooldown").retryAt
        var originalClock = home.correspondenceClocks.continuing
        app.navigateTo("GameHistoryScreen.qml")
        endpoint.reply({type: "GameFinished", game_id: "finished"})
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "finished"}})
        var preview = {game_id: "new", is_my_turn: true, correspondence_seconds_left: 40}
        endpoint.reply({type: "GameStarted", game_id: "new", home_game: preview})
        app.navigateTo("HomeScreen.qml")
        home = screen.item
        // The new game leads its group, as Lichess lists a game not yet moved in.
        compare(home.ongoingGames, [preview, game])
        compare(home.correspondenceClocks.continuing, originalClock)
        compare(home.correspondenceClocks.new.remainingMs, 40000)
        compare(home.ratings, cachedRatings)
        // Restored, each wait ends no earlier than it would have.
        verify(findChild(home, "homeGamesCooldown").retryAt >= gamesDeadline)
        verify(findChild(home, "homeRatingsCooldown").retryAt >= ratingsDeadline)
        compare(home.loadError, "Games paused")
        compare(home.ratingsNotice, "Ratings paused")
        compare(latestHomeRequest(), request)

        var count = endpoint.sentMessages.length
        findChild(home, "homeGamesCooldown").retryAt = Date.now() + 50
        tryCompare(endpoint.sentMessages, "length", count + 1)
        var gamesRetry = endpoint.sentMessages[count]
        compare(gamesRetry.type, "RequestHome")
        compare(gamesRetry.games_only, true)
        endpoint.reply({type: "HomeState", request_id: gamesRetry.request_id,
                        ongoing_games: [game, preview]})
        verify(!home.loadError && home.ratingsNotice === "Ratings paused")
        findChild(home, "homeRatingsCooldown").retryAt = Date.now() + 50
        tryCompare(endpoint.sentMessages, "length", count + 2)
        var ratingsRetry = endpoint.sentMessages[count + 1]
        compare(ratingsRetry.type, "RequestHomeRatings")
        endpoint.reply({type: "HomeRatings", request_id: ratingsRetry.request_id, ratings: []})
        compare(home.ratingsNotice, "")
    }

    function test_ratingsFailureOffersAnIndependentRetryWhileGamesLoad() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var games = latestHomeRequest()
        var cached = [{speed: "rapid", rating: 1510}]
        var failure = {type: "HomeRatings", request_id: games, ratings: cached,
                       message: "Couldn't refresh ratings."}
        endpoint.reply(failure)
        var button = findChild(home, "homeRatingsRetryButton")
        var status = findChild(home, "homeRatingsStatus")
        verify(button.visible && button.enabled && home.gamesLoadPending)
        var before = endpoint.sentMessages.length
        button.clicked()
        verify(button.visible && !button.enabled && home.ratingsLoadPending)
        button.clicked()
        var retry = home.ratingsRequestId
        compare(endpoint.sentMessages.slice(before), [{type: "RequestHomeRatings", request_id: retry}])
        compare(latestHomeRequest(), games)
        compare(home.ratings, cached)
        compare(status.text, failure.message + "\nShowing the last loaded ratings.")

        endpoint.reply({type: "HomeRatings", request_id: games, ratings: []})
        verify(!button.enabled && home.ratingsLoadPending)
        endpoint.reply(Object.assign({}, failure, {request_id: retry}))
        verify(button.visible && button.enabled)
        button.clicked()
        endpoint.reply({type: "HomeRatings", request_id: home.ratingsRequestId, ratings: []})
        verify(!button.visible && !home.ratingsLoadPending)
        verify(home.gamesLoadPending && !app.connectivityKnown)
    }

    function test_homeRatingsCooldownReplaysRowsAndRetriesOnlyRatings() {
        width = 620
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var request = latestHomeRequest()
        var cached = [{speed: "ultraBullet", rating: 1688, provisional: true},
                      {speed: "rapid", rating: 1510},
                      {speed: "correspondence", rating: 1960, provisional: false}]
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "ongoing", is_my_turn: true}]})
        var resume = findChild(home, "homeResumeButton")
        var refresh = findChild(home, "homeRefreshButton")
        verify(resume && resume.enabled && refresh.enabled)
        var before = endpoint.sentMessages.length
        var maintenance = "Lichess ratings are temporarily unavailable. Retrying automatically."
        endpoint.reply({type: "HomeRatings", request_id: request,
                        ratings: cached, message: maintenance, retry_after_ms: 150})
        compare(home.ratings, cached)
        compare(findChild(home, "homeRatingLabel_ultraBullet").text, "UltraBullet")
        compare(findChild(home, "homeRating_ultraBullet").text, "1688?")
        compare(findChild(home, "homeRatingLabel_rapid").text, "Rapid")
        compare(findChild(home, "homeRating_rapid").text, "1510")
        compare(findChild(home, "homeRatingLabel_correspondence").text, "Correspondence")
        compare(findChild(home, "homeRating_correspondence").text, "1960")
        verify(app.online && resume.enabled && refresh.enabled)
        var status = findChild(home, "homeRatingsStatus")
        var retryButton = findChild(home, "homeRatingsRetryButton")
        verify(status.visible)
        verify(!retryButton.visible)
        verify(status.text.indexOf(maintenance) !== -1)
        verify(status.text.indexOf("Showing the last loaded ratings.") !== -1)
        compare(endpoint.sentMessages.length, before)
        tryCompare(endpoint.sentMessages, "length", before + 1)
        var retry = endpoint.sentMessages[before]
        verify(retry.request_id > request)
        compare(retry.type, "RequestHomeRatings")
        compare(home.homeRequestId, request)
        verify(!retryButton.visible && home.ratingsLoadPending)

        endpoint.reply({type: "HomeRatings", request_id: request, ratings: []})
        compare(home.ratings, cached)
        endpoint.reply({type: "HomeRatings", request_id: retry.request_id,
                        ratings: [{speed: "ultraBullet", rating: 1550}]})
        compare(home.ratings[0].rating, 1550)
        compare(findChild(home, "homeRating_ultraBullet").text, "1550")
        verify(!status.visible && app.online)
        compare(findChild(home, "homeResumeButton"), resume)
    }

    function test_leavingHomeCancelsTheScheduledRatingsRetry() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeRatings", request_id: latestHomeRequest(), ratings: [],
                        message: "Trying ratings again shortly.", retry_after_ms: 180})
        verify(findChild(screen.item, "homeRatingsStatus").visible)
        app.navigateTo("SettingsScreen.qml")
        var before = endpoint.sentMessages.length
        wait(300)
        compare(endpoint.sentMessages.length, before)
    }

    function test_longRatingsWaitStillAllowsGameRefreshAndRetriesOnlyRatings() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var request = latestHomeRequest()
        var ratings = [{speed: "rapid", rating: 1582}]
        endpoint.reply({type: "HomeState", request_id: request, ongoing_games: []})
        endpoint.reply({type: "HomeRatings", request_id: request, retry_after_ms: 5000000000,
                        ratings: ratings, message: "Lichess limited rating requests."})
        var timer = findChild(home, "homeRatingsCooldown")
        var before = endpoint.sentMessages.length
        compare(timer.interval, 2147483647)
        var deadline = timer.retryAt
        // As when it fires at Qt's limit, that long after it was armed.
        timer.sampledAt -= timer.interval
        timer.triggered()
        verify(timer.running)
        compare(timer.retryAt, deadline)
        compare(endpoint.sentMessages.length, before)
        verify(home.canRefreshGames && home.refreshGames(true))
        var latest = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: latest, ongoing_games: []})
        compare(home.ratings, ratings)
        verify(timer.running)

        timer.retryAt = Date.now() + 50
        tryCompare(timer, "running", false)
        var retry = endpoint.sentMessages.slice(-1)[0]
        compare(retry.type, "RequestHomeRatings")
        compare(latestHomeRequest(), latest)
        endpoint.reply({type: "HomeRatings", request_id: retry.request_id, ratings: ratings})
        compare(home.ratingsNotice, "")
    }

    function test_manualHomeGamesRefreshKeepsOtherHomeData() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var initial = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: initial, ongoing_games: []})
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite", challenger: "Friend"}]})
        endpoint.reply({type: "ErrorMsg", message: "Challenge expired"})
        var refresh = findChild(home, "homeGamesRefreshButton")
        verify(refresh && refresh.visible && refresh.enabled && waitForRendering(refresh))
        var sent = endpoint.sentMessages.length
        mouseClick(refresh, refresh.width / 2, refresh.height / 2)
        verify(!refresh.enabled)
        tryVerify(function() { return latestHomeRequest() > initial })
        var first = latestHomeRequest()
        compare(endpoint.sentMessages.length, sent + 1)
        compare(endpoint.sentMessages[sent], {type: "RequestHome", request_id: first, games_only: true})
        compare(refresh.text, "Refreshing games…")
        verify(home.loadedOnce)
        compare(home.actionError, "Challenge expired")
        compare(home.pendingChallenges[0].id, "invite")
        endpoint.reply({type: "HomeRatings", request_id: initial, ratings: [{speed: "rapid", rating: 1500}]})
        compare(home.ratings[0].rating, 1500)
        endpoint.reply({type: "HomeState", request_id: first,
                        ongoing_games: [{game_id: "corresp1", opponent_name: "Opponent", is_my_turn: false}]})
        var summary = findChild(home, "homeGameSummary")
        compare(findChild(home, "homeGameOpponent").text, "Opponent")
        compare(summary.text, "Their move")
        verify(refresh.enabled && waitForRendering(refresh))

        mouseClick(refresh, refresh.width / 2, refresh.height / 2)
        tryVerify(function() { return latestHomeRequest() > first })
        var second = latestHomeRequest()
        mouseClick(refresh, refresh.width / 2, refresh.height / 2)
        compare(latestHomeRequest(), second)
        compare(summary.text, "Their move")
        endpoint.reply({type: "GameStarted", game_id: "other", from_realtime_lobby: false})
        endpoint.reply({type: "HomeState", request_id: second, ongoing_games: [
            {game_id: "corresp1", opponent_name: "Opponent", is_my_turn: true, correspondence_seconds_left: 90061}
        ]})
        compare(findChild(home, "homeGameSummary").text, "Your move ·\u00a01d\u00a01h\u00a0left")
        tryVerify(function() { return latestHomeRequest() > second })
        compare(endpoint.sentMessages.length, sent + 3)
        compare(endpoint.sentMessages[sent + 2],
                {type: "RequestHome", request_id: latestHomeRequest(), games_only: true})
    }

    function test_accountStartsRefreshOnlyTheVisibleGamesList() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: first, ongoing_games: [], wifi_connected: true})
        var before = endpoint.sentMessages.length
        endpoint.reply({type: "GameStarted", game_id: "other-client", from_realtime_lobby: false, board_supported: false})
        endpoint.reply({type: "GameStarted", game_id: "also-elsewhere", from_realtime_lobby: true, board_supported: false})
        tryVerify(function() { return latestHomeRequest() > first })
        var current = latestHomeRequest()
        compare(endpoint.sentMessages.length, before + 1)
        compare(endpoint.sentMessages[before], {type: "RequestHome", request_id: current, games_only: true})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(home.loadedOnce)
        verify(app.online)
        endpoint.reply({type: "HomeRatings", request_id: first,
                        ratings: [{speed: "rapid", rating: 1600}]})
        compare(home.ratings[0].rating, 1600)
        endpoint.reply({type: "HomeRatings", request_id: current,
                        ratings: [{speed: "rapid", rating: 900}]})
        compare(home.ratings[0].rating, 1600)
        endpoint.reply({type: "HomeState", request_id: current,
                        ongoing_games: [{game_id: "other-client", is_my_turn: true}]})
        compare(home.ongoingGames[0].game_id, "other-client")

        endpoint.reply({type: "GameStarted", game_id: "other-client", from_realtime_lobby: false})
        verify(!home.gamesRefreshQueued)
        var resume = findChild(home, "homeResumeButton")
        verify(resume !== null)
        endpoint.reply({type: "AccountEventsResumed"})
        tryVerify(function() { return latestHomeRequest() > current })
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(),
                        ongoing_games: [{game_id: "other-client", is_my_turn: true}]})
        compare(findChild(home, "homeResumeButton"), resume)
        app.navigateTo("SettingsScreen.qml")
        var away = latestHomeRequest()
        endpoint.reply({type: "GameStarted", game_id: "away", from_realtime_lobby: false})
        endpoint.reply({type: "GameFinished", game_id: "other-client"})
        endpoint.reply({type: "AccountEventsResumed"})
        compare(latestHomeRequest(), away)
        verify(String(screen.source).endsWith("SettingsScreen.qml"))
    }

    function test_aReconnectReadsTheRatingsALostConnectionLeftUnread() {
        // Lichess went quiet while Home showed, and its reads failed for want
        // of an answer. Once the account's stream is back the games are read
        // again, and the ratings with them, with no Retry to tap.
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = latestHomeRequest()
        var unreachable = "Can't reach Lichess. Check your connection and retry."
        endpoint.reply({type: "HomeRatings", request_id: first, ratings: [{speed: "rapid", rating: 1605}],
                        message: "Couldn't refresh ratings."})
        endpoint.reply({type: "HomeLoadFailed", request_id: first, message: unreachable})
        verify(!app.online)
        compare(home.ongoingGames.length, 0)
        var ratingsReads = function(from) {
            return endpoint.sentMessages.slice(from).filter(function(msg) { return msg.type === "RequestHomeRatings" })
        }
        var before = endpoint.sentMessages.length
        endpoint.reply({type: "AccountEventsResumed"})
        verify(app.online)
        tryVerify(function() { return latestHomeRequest() > first && ratingsReads(before).length === 1 })
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: []})
        endpoint.reply({type: "HomeRatings", request_id: ratingsReads(before)[0].request_id,
                        ratings: [{speed: "rapid", rating: 1610}]})
        compare(home.ratingsNotice, "")
        compare(home.ratings[0].rating, 1610)

        // A wait Lichess asked for is no lost connection: it still holds them.
        var refresh = findChild(home, "homeRefreshButton")
        mouseClick(refresh, refresh.width / 2, refresh.height / 2)
        var limited = latestHomeRequest()
        endpoint.reply({type: "HomeRatings", request_id: limited, ratings: [{speed: "rapid", rating: 1610}],
                        message: "Lichess is limiting rating requests.", retry_after_ms: 60000})
        endpoint.reply({type: "HomeState", request_id: limited, ongoing_games: []})
        before = endpoint.sentMessages.length
        endpoint.reply({type: "AccountEventsResumed"})
        tryVerify(function() { return latestHomeRequest() > limited })
        wait(350)
        compare(ratingsReads(before).length, 0)
    }

    function test_gameFinishesCannotBeRestoredByAnOlderGamesSnapshot() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = latestHomeRequest()
        var finished = {game_id: "completed", is_my_turn: true}
        var active = {game_id: "continues", is_my_turn: false}
        endpoint.reply({type: "HomeState", request_id: first, ongoing_games: [finished, active], wifi_connected: true})
        endpoint.reply({type: "AccountEventsResumed"})
        tryVerify(function() { return latestHomeRequest() > first })
        var inFlight = latestHomeRequest()
        endpoint.reply({type: "GameFinished", game_id: "completed"})
        endpoint.reply({type: "GameFinished", game_id: "completed"})
        endpoint.reply({type: "GameStarted", game_id: "arriving", from_realtime_lobby: false})
        verify(home.gamesRefreshQueued)
        compare(home.ongoingGames, [active])
        compare(latestHomeRequest(), inFlight)

        endpoint.reply({type: "HomeState", request_id: inFlight, ongoing_games: [finished, active]})
        compare(home.ongoingGames, [active])
        tryVerify(function() { return latestHomeRequest() > inFlight })
        var latest = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: inFlight, ongoing_games: [finished]})
        compare(home.ongoingGames, [active])
        var arriving = {game_id: "arriving", is_my_turn: true}
        endpoint.reply({type: "HomeState", request_id: latest, ongoing_games: [active, arriving]})
        compare(home.ongoingGames, [active, arriving])
        compare(home.finishedGameIds.length, 0)
        verify(!home.gamesRefreshQueued)
    }

    function test_eventRefreshWaitsForTheGamesRateLimit() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = latestHomeRequest()
        var active = {game_id: "existing", is_my_turn: true}
        endpoint.reply({type: "HomeState", request_id: first, ongoing_games: [active], wifi_connected: true})
        endpoint.reply({type: "AccountEventsResumed"})
        tryVerify(function() { return latestHomeRequest() > first })
        var limited = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: limited,
                        message: "Lichess is limiting game-list requests.", retry_after_ms: 600})
        var refresh = findChild(home, "homeGamesRefreshButton")
        var refreshHome = findChild(home, "homeRefreshButton")
        verify(refresh && refresh.visible && !refresh.enabled)
        verify(refreshHome && !refreshHome.enabled)
        mouseClick(refresh, refresh.width / 2, refresh.height / 2)
        endpoint.reply({type: "GameStarted", game_id: "arriving", from_realtime_lobby: false})
        compare(home.ongoingGames, [active])
        verify(app.online)
        wait(350)
        compare(latestHomeRequest(), limited)
        tryVerify(function() { return latestHomeRequest() > limited })
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].games_only, true)
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [active]})
        verify(refresh.enabled && refreshHome.enabled)
        compare(home.loadError, "")
    }

    function test_remountedHomeRestoresCachedGamesAndTheirClockDuringCooldown() {
        app.navigateTo("HomeScreen.qml")
        var previous = latestHomeRequest()
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var current = latestHomeRequest()
        verify(current > previous)
        var game = {game_id: "corresp1", opponent_name: "Opponent", is_my_turn: true,
                    correspondence_seconds_left: 80}
        var limited = {type: "HomeLoadFailed", request_id: previous, retry_after_ms: 600,
                       message: "Lichess is limiting game-list requests.",
                       cached_games: {games: [game], age_ms: 21250}}
        endpoint.reply(limited)
        compare(home.ongoingGames, [])
        verify(home.gamesLoadPending)

        app.setLiveClockEnabled(false)
        limited.request_id = current
        endpoint.reply(limited)
        compare(home.ongoingGames, [game])
        compare(home.correspondenceTimeLeftMs(game.game_id), 59000)
        var status = findChild(home, "homeGamesLoadStatus")
        verify(status.visible)
        verify(status.text.indexOf("Showing the last loaded games.") !== -1)
        var resume = findChild(home, "homeResumeButton")
        verify(resume && resume.enabled)
        var refresh = findChild(home, "homeGamesRefreshButton")
        verify(!refresh.enabled)
        endpoint.reply({type: "GameFinished", game_id: game.game_id})
        compare(home.ongoingGames, [])
        compare(status.text, limited.message)

        tryVerify(function() { return latestHomeRequest() > current })
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: []})
        verify(!status.visible)
        verify(refresh.enabled)
        app.setLiveClockEnabled(true)
    }

    function test_homeGameListLongWaitDoesNotRefreshAtTheQtIntervalLimit() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var request = latestHomeRequest()
        var game = {game_id: "ongoing", is_my_turn: true}
        var delay = 5000000000
        var before = Date.now()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: delay,
                        cached_games: {games: [game], age_ms: 0}})
        var timer = findChild(home, "homeGamesCooldown")
        verify(timer.retryAt >= before + delay)
        compare(timer.interval, 2147483647)
        var deadline = timer.retryAt
        // As when it fires at Qt's limit, that long after it was armed.
        timer.sampledAt -= timer.interval
        timer.triggered()
        compare(timer.retryAt, deadline)
        endpoint.reply({type: "AccountEventsResumed"})
        endpoint.reply({type: "HomeRatings", request_id: request,
                        ratings: [{speed: "rapid", rating: 1500}]})
        compare(home.ratings[0].rating, 1500)
        verify(!home.refreshGames(true))
        wait(300)
        compare(latestHomeRequest(), request)
        compare(home.ongoingGames, [game])
        verify(!home.canRefreshGames && findChild(home, "homeResumeButton").enabled)

        timer.retryAt = Date.now() + 50
        tryVerify(function() { return latestHomeRequest() > request })
        var retry = endpoint.sentMessages.slice(-1)[0]
        compare(retry.type, "RequestHome")
        compare(retry.games_only, true)
        endpoint.reply({type: "HomeState", request_id: retry.request_id, ongoing_games: [game]})
        verify(home.canRefreshGames)
        compare(home.ratings[0].rating, 1500)
    }

    function test_remountedHomeShowsOnlyTheMatchingGameCacheWhileLoading() {
        app.navigateTo("HomeScreen.qml")
        var previous = latestHomeRequest()
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var current = latestHomeRequest()
        verify(current > previous)
        var request = endpoint.sentMessages.filter(function(msg) { return msg.request_id === current })[0]
        compare(request, {type: "RequestHome", request_id: current, replay_cached: true})
        var game = {game_id: "cached01", opponent_name: "Opponent", is_my_turn: true,
                    correspondence_seconds_left: 80}
        var packet = {type: "HomeGamesCached", request_id: previous, cached_games: {games: [game], age_ms: 21250}}
        endpoint.reply(packet)
        compare(home.ongoingGames.length, 0)

        packet.request_id = current
        endpoint.reply(packet)
        verify(home.gamesLoadPending && !home.loadedOnce && !app.connectivityKnown)
        compare(home.ongoingGames, [game])
        compare(home.correspondenceTimeLeftMs(game.game_id), 59000)
        verify(findChild(home, "homeResumeButton").enabled)
        verify(findChild(home, "cachedHomeGamesStatus").visible)

        var preview = {game_id: "other001", is_my_turn: true}
        endpoint.reply({type: "HomeGameUpdated", game: preview})
        endpoint.reply({type: "GameFinished", game_id: game.game_id})
        compare(home.ongoingGames, [preview])
        endpoint.reply({type: "HomeState", request_id: current, ongoing_games: [game, preview]})
        verify(home.loadedOnce && !home.gamesLoadPending && app.online)
        verify(!findChild(home, "cachedHomeGamesStatus").visible)
        endpoint.reply(packet)
        compare(home.ongoingGames, [preview])
        app.setLiveClockEnabled(true)
    }

    function test_remountedHomeRestoresCachedGamesDuringAnOutage() {
        app.navigateTo("HomeScreen.qml")
        var previous = latestHomeRequest()
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var current = latestHomeRequest()
        verify(current > previous)
        var game = {game_id: "cached01", opponent_name: "Opponent", is_my_turn: true,
                    correspondence_seconds_left: 80}
        var failed = {type: "HomeLoadFailed", request_id: previous, wifi_connected: false,
                      message: "Wi-Fi is disconnected. Check your connection and retry.",
                      cached_games: {games: [game], age_ms: 22000}}
        endpoint.reply(failed)
        compare(home.ongoingGames, [])
        verify(home.gamesLoadPending)

        app.setLiveClockEnabled(false)
        failed.request_id = current
        endpoint.reply(failed)
        compare(home.ongoingGames, [game])
        compare(home.correspondenceTimeLeftMs(game.game_id), 58000)
        verify(app.connectivityKnown && !app.online)
        var status = findChild(home, "homeGamesLoadStatus")
        verify(status.visible)
        compare(status.text, failed.message + "\nShowing the last loaded games.")
        var refresh = findChild(home, "homeGamesRefreshButton")
        verify(refresh && refresh.enabled)
        compare(refresh.text, "Retry games")
        var resume = findChild(home, "homeResumeButton")
        verify(resume && resume.enabled)

        refresh.clicked()
        tryVerify(function() { return latestHomeRequest() > current })
        var retry = latestHomeRequest()
        var request = endpoint.sentMessages.find(function(msg) {
            return msg.type === "RequestHome" && msg.request_id === retry
        })
        verify(request.games_only)
        verify(status.visible)
        failed.request_id = request.request_id
        endpoint.reply(failed)

        var refreshHome = findChild(home, "homeRefreshButton")
        verify(refreshHome && refreshHome.enabled)
        refreshHome.clicked()
        tryVerify(function() { return latestHomeRequest() > failed.request_id })
        compare(home.ongoingGames, [game])
        verify(status.visible)
        var fresh = {game_id: "fresh001", opponent_name: "Fresh opponent", is_my_turn: false}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [fresh]})
        compare(home.ongoingGames, [fresh])
        verify(app.online)
        verify(!status.visible)
        app.setLiveClockEnabled(true)
    }

    // Waits read before the wall clock was set back (their counts read on a
    // clock that far ahead) keep only what was left of them when Home reopens.
    function test_savedHomeWaitsAreNotStretchedByAClockSetBack() {
        app.navigateTo("HomeScreen.qml")
        var readState = screen.item.readState
        var holds = [readState.gamesHold, readState.ratingsHold]
        var setBack = 600000
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() + setBack } })
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 60000,
                        message: "Lichess is limiting requests.", cached_games: {games: [], age_ms: 0}})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [], retry_after_ms: 60000,
                        message: "Ratings will refresh shortly."})
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() } })
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        var limit = Date.now() + 60000
        ;["homeGamesCooldown", "homeRatingsCooldown"].forEach(function(name) {
            var cooldown = findChild(screen.item, name)
            verify(cooldown.running, name)
            verify(cooldown.retryAt <= limit, name)
            verify(cooldown.retryAt > limit - 5000, name)
        })
    }

    // A saved wait runs its own time, which a clock set back since it began
    // does not stretch: once it has, a board makes the reread it put off, and
    // Home reopens without the wait.
    function test_aSavedHomeWaitEndsOnTimeAfterAClockSetBack() {
        app.navigateTo("HomeScreen.qml")
        var readState = screen.item.readState
        var holds = [readState.gamesHold, readState.ratingsHold]
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() + 600000 } })
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 1500,
                        message: "Lichess is limiting requests.",
                        cached_games: {games: [{game_id: "corrA", is_my_turn: true}], age_ms: 0}})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [], retry_after_ms: 1500,
                        message: "Ratings will refresh shortly."})
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() } })
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var reads = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" }).length
        }
        var waiting = reads()
        endpoint.reply({type: "AccountEventsResumed"})
        compare(reads(), waiting)
        endpoint.reply({type: "AccountEventsResumed"})
        compare(reads(), waiting)
        tryVerify(function() { return !readState.gamesHold.running && !readState.ratingsHold.running }, 3000)
        compare(reads(), waiting + 1)
        verify(endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" }).pop().games_only)
        // With a game listed, the reconnect also reads the ratings a missed
        // finish may have changed, once the ratings wait is over.
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "RequestHomeRatings" }).length, 1)
        wait(300)
        compare(reads(), waiting + 1)

        app.navigateTo("HomeScreen.qml")
        verify(!findChild(screen.item, "homeGamesCooldown").running)
        verify(!findChild(screen.item, "homeRatingsCooldown").running)
    }

    // Waits saved on a clock that has since run far ahead are not read as
    // over from their deadlines when Home reopens: Home's runs for what the
    // saved ones can have left, and Home reads again once they end, not
    // before. (These end on their own counts before their watches look.)
    function test_aRestoredHomeWaitOutlastsSleepUntilTheSavedOneEnds() {
        app.navigateTo("HomeScreen.qml")
        var readState = screen.item.readState
        var holds = [readState.gamesHold, readState.ratingsHold]
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() - 600000 } })
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 1500,
                        message: "Lichess is limiting requests.", cached_games: {games: [], age_ms: 0}})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [], retry_after_ms: 1500,
                        message: "Ratings will refresh shortly."})
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() } })
        app.navigateTo("SettingsScreen.qml")
        var before = endpoint.sentMessages.length
        var reads = function(type) {
            return endpoint.sentMessages.slice(before).filter(function(message) { return message.type === type }).length
        }
        app.navigateTo("HomeScreen.qml")
        var games = findChild(screen.item, "homeGamesCooldown")
        var ratings = findChild(screen.item, "homeRatingsCooldown")
        wait(500)
        verify(games.running)
        verify(ratings.running)
        compare(reads("RequestHome"), 0)
        compare(reads("RequestHomeRatings"), 0)
        tryVerify(function() { return !games.running && !ratings.running }, 3000)
        verify(!readState.gamesHold.running && !readState.ratingsHold.running)
        tryVerify(function() { return reads("RequestHome") === 1 && reads("RequestHomeRatings") === 1 }, 1000)
        wait(300)
        compare(reads("RequestHome"), 1)
        compare(reads("RequestHomeRatings"), 1)
    }

    // Saved waits the tablet slept through end soon after it wakes, when
    // their watches see the sleep, and Home reads again then.
    function test_aSavedHomeWaitSleptThroughEndsOnWaking() {
        app.navigateTo("HomeScreen.qml")
        var readState = screen.item.readState
        var holds = [readState.gamesHold, readState.ratingsHold]
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 60000,
                        message: "Lichess is limiting requests.", cached_games: {games: [], age_ms: 0}})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [], retry_after_ms: 60000,
                        message: "Ratings will refresh shortly."})
        holds.forEach(function(hold) { verify(hold.running) })
        app.navigateTo("SettingsScreen.qml")
        var before = endpoint.sentMessages.length
        var reads = function(type) {
            return endpoint.sentMessages.slice(before).filter(function(message) { return message.type === type }).length
        }
        // Two minutes asleep, as the wall clock tells it.
        holds.forEach(function(hold) { hold.wallClock = function() { return Date.now() + 120000 } })
        app.navigateTo("HomeScreen.qml")
        var games = findChild(screen.item, "homeGamesCooldown")
        var ratings = findChild(screen.item, "homeRatingsCooldown")
        verify(games.running)
        verify(ratings.running)
        compare(reads("RequestHome"), 0)
        tryVerify(function() { return !games.running && !ratings.running }, 4000)
        verify(!readState.gamesHold.running && !readState.ratingsHold.running)
        tryVerify(function() { return reads("RequestHome") === 1 && reads("RequestHomeRatings") === 1 }, 1000)
    }

    // A board's reread put off by a saved games wait stays due until a games
    // read answers. Starting with a wait on Home, a reconnect on a board.
    function putOffBoardReread(waitMs) {
        app.navigateTo("HomeScreen.qml")
        var readState = screen.item.readState
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: waitMs,
                        message: "Lichess is limiting requests.", cached_games: dueRereadCache})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: []})
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var before = homeReads()
        endpoint.reply({type: "AccountEventsResumed"})
        compare(homeReads(), before)
        return {before: before, readState: readState}
    }

    property var dueRereadCache: ({games: [{game_id: "corrA", is_my_turn: true},
                                           {game_id: "corrB", is_my_turn: true}], age_ms: 0})

    function homeReads() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" }).length
    }

    function lastHomeRead() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" }).pop()
    }

    // The wait ends on New game; the next board made reads the list.
    function test_aPutOffRereadIsMadeWhenABoardNextShows() {
        var putOff = putOffBoardReread(1000)
        var before = putOff.before
        var readState = putOff.readState
        app.navigateTo("SeekScreen.qml")
        tryVerify(function() { return !readState.gamesHold.running }, 3000)
        wait(300)
        compare(homeReads(), before)
        app.openGame("newGame")
        endpoint.reply(boardState("newGame"))
        compare(homeReads(), before + 1)
        var reread = lastHomeRead()
        verify(reread.games_only)
        // A board shown while that read is open does not ask again; its
        // answer settles the reread for good.
        var board = screen.item
        app.navigateTo("SeekScreen.qml")
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        verify(screen.item !== board)
        compare(homeReads(), before + 1)
        endpoint.reply({type: "HomeState", request_id: reread.request_id,
                        ongoing_games: [{game_id: "corrA", is_my_turn: true}]})
        compare(app.accountOngoingGames.map(function(game) { return game.game_id }), ["corrA"])
        app.navigateTo("SeekScreen.qml")
        app.openGame("newGame")
        endpoint.reply(boardState("newGame"))
        compare(homeReads(), before + 1)
    }

    // The reread at the wait's end is refused with another wait: it is made
    // again once that one is over.
    function test_aRefusedRereadIsMadeAgainAfterItsWait() {
        var putOff = putOffBoardReread(800)
        var before = putOff.before
        tryVerify(function() { return homeReads() === before + 1 }, 3000)
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 800,
                        message: "Lichess is limiting requests.", cached_games: dueRereadCache})
        verify(putOff.readState.gamesHold.running)
        wait(300)
        compare(homeReads(), before + 1)
        tryVerify(function() { return homeReads() === before + 2 }, 3000)
        verify(lastHomeRead().games_only)
    }

    // Home is visited meanwhile, and its own read is refused with another
    // wait: back on a board, the reread is made when that one ends.
    function test_aDueRereadOutlastsARefusedHomeRead() {
        putOffBoardReread(800)
        app.navigateTo("HomeScreen.qml")
        var onHome = homeReads()
        tryVerify(function() { return homeReads() === onHome + 1 }, 3000)
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 800,
                        message: "Lichess is limiting requests.", cached_games: dueRereadCache})
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var onBoard = homeReads()
        tryVerify(function() { return homeReads() === onBoard + 1 }, 3000)
        verify(lastHomeRead().games_only)
    }

    // Home's saved list is older than a board's later answers: a fresh one
    // or a refusal with another wait. Home then reads on opening and shows
    // the list as it is now, not the saved one for the new wait.
    function test_aBoardsLaterReadsSupersedeHomesSavedList() {
        var putOff = putOffBoardReread(300)
        var readState = putOff.readState
        tryVerify(function() { return homeReads() === putOff.before + 1 }, 3000)
        endpoint.reply({type: "HomeState", request_id: lastHomeRead().request_id,
                        ongoing_games: [{game_id: "corrA", is_my_turn: true}]})
        verify(!readState.gamesWait)
        endpoint.reply({type: "AccountEventsResumed"})
        var refused = lastHomeRead()
        endpoint.reply({type: "HomeLoadFailed", request_id: refused.request_id, retry_after_ms: 20000,
                        message: "Lichess game-list updates are temporarily unavailable.",
                        cached_games: {games: [{game_id: "corrA", is_my_turn: true}], age_ms: 0}})
        verify(readState.gamesHold.running)
        verify(!readState.gamesWait)
        var before = homeReads()
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        compare(homeReads(), before + 1)
        endpoint.reply({type: "HomeLoadFailed", request_id: lastHomeRead().request_id, retry_after_ms: 19000,
                        message: "Lichess game-list updates are temporarily unavailable.",
                        cached_games: {games: [{game_id: "corrA", is_my_turn: true}], age_ms: 0}})
        compare(home.ongoingGames.map(function(game) { return game.game_id }), ["corrA"])
        compare(home.loadError, "Lichess game-list updates are temporarily unavailable.")
        verify(readState.gamesWait)
    }

    // The same with no answer between: the board's reread at the wait's end
    // is refused with another, and Home reads rather than restore its list.
    function test_aRefusedBoardRereadSupersedesHomesSavedList() {
        var putOff = putOffBoardReread(300)
        var readState = putOff.readState
        tryVerify(function() { return homeReads() === putOff.before + 1 }, 3000)
        verify(readState.gamesWait)
        endpoint.reply({type: "HomeLoadFailed", request_id: lastHomeRead().request_id, retry_after_ms: 20000,
                        message: "Lichess game-list updates are temporarily unavailable.",
                        cached_games: {games: [{game_id: "corrA", is_my_turn: true}], age_ms: 0}})
        verify(!readState.gamesWait)
        var before = homeReads()
        app.navigateTo("HomeScreen.qml")
        compare(homeReads(), before + 1)
        verify(!findChild(screen.item, "homeGamesCooldown").running)
    }

    // Home's restored waits end with the saved ones, even shown as ending
    // later, and then read again.
    function test_aRestoredHomeWaitEndsWithTheSavedOne() {
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 1500,
                        message: "Lichess is limiting requests.", cached_games: {games: [], age_ms: 0}})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [], retry_after_ms: 1500,
                        message: "Ratings will refresh shortly."})
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        var games = findChild(screen.item, "homeGamesCooldown")
        var ratings = findChild(screen.item, "homeRatingsCooldown")
        verify(games.running)
        verify(ratings.running)
        // As a deadline read late would show them.
        games.retryAt = Date.now() + 600000
        ratings.retryAt = Date.now() + 600000
        var before = endpoint.sentMessages.length
        tryVerify(function() { return !games.running && !ratings.running }, 3000)
        tryVerify(function() {
            var sent = endpoint.sentMessages.slice(before)
            return sent.some(function(message) { return message.type === "RequestHome" && message.games_only }) &&
                sent.some(function(message) { return message.type === "RequestHomeRatings" })
        }, 1000)
    }

    function test_homeShowsAStartedGameDuringCooldownWithItsOwnClock() {
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var request = latestHomeRequest()
        var oldGame = {game_id: "cached01", is_my_turn: true, correspondence_seconds_left: 80}
        var start = {game_id: "started1", is_my_turn: true, correspondence_seconds_left: 62,
                     opponent_name: "New opponent", board_supported: true}
        var maintenance = "Lichess game-list updates are temporarily unavailable. Retrying automatically."
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 5000, message: maintenance,
                        cached_games: {games: [oldGame], age_ms: 21250}})
        endpoint.reply({type: "GameStarted", game_id: start.game_id, home_game: start})
        // Where Lichess would list it: both moved in, on your turn, so less
        // time left first (lila Pov.priority).
        compare(home.ongoingGames, [oldGame, start])
        compare(home.correspondenceTimeLeftMs(oldGame.game_id), 59000)
        compare(home.correspondenceTimeLeftMs(start.game_id), 62000)
        var previewClock = home.correspondenceClocks[start.game_id]
        compare(previewClock, home.readState.gamesWait.clocks[start.game_id])
        var banner = findChild(home, "homeGamesLoadStatus")
        verify(banner.visible)
        compare(banner.text, maintenance + "\nShowing the last loaded games.")
        verify(!findChild(home, "homeGamesRefreshButton").enabled)
        wait(350)
        compare(latestHomeRequest(), request)

        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        home = screen.item
        compare(latestHomeRequest(), request)
        compare(home.ongoingGames, [oldGame, start])
        compare(findChild(home, "homeGamesLoadStatus").text, maintenance + "\nShowing the last loaded games.")
        compare(home.correspondenceTimeLeftMs(oldGame.game_id), 59000)
        compare(home.correspondenceTimeLeftMs(start.game_id), 62000)
        compare(home.correspondenceClocks[start.game_id], previewClock)

        endpoint.reply({type: "GameFinished", game_id: start.game_id})
        endpoint.reply({type: "GameStarted", game_id: start.game_id, home_game: start})
        compare(home.ongoingGames, [oldGame])
        app.setLiveClockEnabled(true)
    }

    function test_reconnectedHomeUpdatesKnownTurnsAndClocksDuringCooldown() {
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var request = latestHomeRequest()
        var waiting = {game_id: "replay01", opponent_name: "Replay", is_my_turn: false}
        var other = {game_id: "other001", opponent_name: "Other", is_my_turn: true,
                     correspondence_seconds_left: 300}
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 5000,
                        cached_games: {games: [waiting, other], age_ms: 21750}})
        endpoint.reply({type: "AccountEventsResumed"})
        var nowPlaying = Object.assign({}, waiting, {is_my_turn: true, correspondence_seconds_left: 100})
        endpoint.reply({type: "HomeGameUpdated", game: nowPlaying})
        compare(home.ongoingGames.map(function(game) { return game.game_id }), ["replay01", "other001"])
        verify(home.ongoingGames[0].is_my_turn)
        compare(home.correspondenceTimeLeftMs(waiting.game_id), 100000)
        compare(home.correspondenceTimeLeftMs(other.game_id), 279000)
        verify(findChild(home, "homeGameSummary").text.indexOf("Your move") !== -1)

        var resume = findChild(home, "homeResumeButton")
        endpoint.reply({type: "HomeGameUpdated", game: Object.assign({}, nowPlaying, {correspondence_seconds_left: 80})})
        compare(findChild(home, "homeResumeButton"), resume)
        compare(home.correspondenceTimeLeftMs(waiting.game_id), 80000)
        compare(home.correspondenceClocks[waiting.game_id], home.readState.gamesWait.clocks[waiting.game_id])
        endpoint.reply({type: "HomeGameUpdated", game: waiting})
        verify(!home.ongoingGames[0].is_my_turn)
        compare(home.correspondenceTimeLeftMs(waiting.game_id), null)
        compare(home.correspondenceTimeLeftMs(other.game_id), 279000)
        wait(350)
        compare(latestHomeRequest(), request)
        verify(!findChild(home, "homeGamesRefreshButton").enabled)

        endpoint.reply({type: "GameFinished", game_id: waiting.game_id})
        endpoint.reply({type: "HomeGameUpdated", game: nowPlaying})
        compare(home.ongoingGames, [other])
        app.setLiveClockEnabled(true)
    }

    function test_reconnectedHomeShowsTheNewTurnBeforeTheListReturns_data() {
        return [{tag: "replay before refresh", pending: false, firstStart: false},
                {tag: "replay during refresh", pending: true, firstStart: false},
                {tag: "first start for a listed game", pending: true, firstStart: true}]
    }

    function test_reconnectedHomeShowsTheNewTurnBeforeTheListReturns(data) {
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var waiting = {game_id: "replay01", opponent_name: "Replay", opponent_rating: 1525,
                       is_my_turn: false, board_supported: true}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [waiting]})
        verify(!home.displayingGamesCache && !home.loadError && !home.gamesLoadPending)
        verify(findChild(home, "homeGameSummary").text.indexOf("Their move") !== -1)
        if (data.pending) verify(home.refreshGames(true))
        endpoint.reply({type: "AccountEventsResumed"})
        var count = endpoint.sentMessages.length
        var nowPlaying = Object.assign({}, waiting, {is_my_turn: true, correspondence_seconds_left: 100})
        endpoint.reply(data.firstStart
            ? {type: "GameStarted", game_id: waiting.game_id, home_game: nowPlaying}
            : {type: "HomeGameUpdated", game: nowPlaying})
        verify(home.gamesRefreshQueued)
        compare(home.gamesLoadPending, data.pending)
        compare(endpoint.sentMessages.length, count)
        verify(findChild(home, "homeGameSummary").text.indexOf("Your move") !== -1)
        compare(home.correspondenceTimeLeftMs(waiting.game_id), 100000)

        endpoint.reply({type: "HomeGameUpdated", game: waiting})
        verify(findChild(home, "homeGameSummary").text.indexOf("Their move") !== -1)
        compare(home.correspondenceTimeLeftMs(waiting.game_id), null)
        tryVerify(function() { return home.gamesLoadPending })
        endpoint.reply({type: "GameFinished", game_id: waiting.game_id})
        endpoint.reply({type: "HomeGameUpdated", game: nowPlaying})
        compare(home.ongoingGames, [])
        compare(home.correspondenceTimeLeftMs(waiting.game_id), null)
        app.setLiveClockEnabled(true)
    }

    function test_homeThumbnailsFollowSettingsAndPreviewsWithoutRebuildingTheRow() {
        app.setPieceSet("merida")
        app.setBoardTheme("green")
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var waiting = {game_id: "thumb001", opponent_name: "Opponent", is_my_turn: false, speed: "rapid",
                       fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", color: "white", last_move: "e2e4"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [waiting]})
        var resume = findChild(home, "homeResumeButton")
        var board = findChild(home, "homeGameBoard")
        verify(board && board.visible)
        compare(board.pieceSet, "merida")
        compare(board.boardTheme, "green")
        verify(board.highlightLastMove)
        compare(board.lastMove, "e2e4")
        compare(findChild(home, "homeGameSummary").text, "Their move · Rapid")

        // The reply arrives as a preview: the same row redraws its position and clock.
        var reply = Object.assign({}, waiting, {
            is_my_turn: true, fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR", last_move: "e7e5",
            clock_seconds_left: 300, clock_running: true})
        endpoint.reply({type: "HomeGameUpdated", game: reply})
        compare(findChild(home, "homeResumeButton"), resume)
        compare(findChild(home, "homeGameBoard"), board)
        compare(board.fen, reply.fen)
        compare(board.lastMove, "e7e5")
        compare(findChild(home, "homeGameSummary").text, "Your move · Rapid · 5:00 left")

        app.setHighlightLastMove(false)
        app.setPieceSet("cburnett")
        verify(!board.highlightLastMove)
        compare(board.pieceSet, "cburnett")
        app.setHighlightLastMove(true)
        app.setBoardTheme("brown")
        app.setLiveClockEnabled(true)
    }

    function test_homeCachedRealTimeClockAgesOnlyWhileRunning() {
        app.navigateTo("HomeScreen.qml")
        app.setLiveClockEnabled(false)
        var home = screen.item
        var running = {game_id: "running1", is_my_turn: true, speed: "blitz",
                       clock_seconds_left: 100, clock_running: true}
        var waiting = {game_id: "waiting1", is_my_turn: true, speed: "blitz", clock_seconds_left: 100}
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 5000,
                        message: "Games paused", cached_games: {games: [running, waiting], age_ms: 20000}})
        compare(home.realtimeClockMs(running.game_id), 80000)
        compare(home.realtimeClockMs(waiting.game_id), 100000)
        compare(home.correspondenceTimeLeftMs(running.game_id), null)

        // The cooldown keeps both clocks for a remounted Home.
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        home = screen.item
        compare(home.ongoingGames, [running, waiting])
        compare(home.realtimeClockMs(running.game_id), 80000)
        compare(home.realtimeClockMs(waiting.game_id), 100000)
        app.setLiveClockEnabled(true)
    }

    function test_latestSelectionGetsItsOwnReplayAndHeader() {
        var first = choose("first")
        var messageCount = endpoint.sentMessages.length
        screen.item.selectGameForReview({game_id: "unavailable", review_supported: false})
        compare(endpoint.sentMessages.length, messageCount)
        verify(screen.item.openingReview)
        compare(choose("first"), first)
        compare(endpoint.sentMessages.length, messageCount)
        var second = choose("second")
        verify(first !== second)
        verify(screen.item.openingReview)

        replyWithMoves(first, "d4")
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        verify(screen.item.openingReview)
        replyWithMoves(second, "e4")
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        compare(screen.item.game.game_id, "second")
        compare(screen.item.moves, ["e4"])
    }

    function applyHistoryFilters(speed) {
        screen.item.openFilters()
        screen.item.draftRated = "rated"
        screen.item.draftSpeed = speed
        screen.item.draftColor = "black"
        screen.item.applyFilters()
        return screen.item.pendingHistoryRequest
    }

    function historyRequests() {
        return endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestGameHistory"
        })
    }

    function archiveRows(history) {
        var firstRow = findChild(history, "historyGameRow")
        return Array.prototype.filter.call(firstRow.parent.children, function(child) {
            return child.objectName === "historyGameRow"
        })
    }

    function pgnRequests() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "RequestPgnExport" })
    }

    function gameMoveRequests() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "RequestGameMoves" })
    }

    function test_reviewCooldownBlocksTheArchiveAndPgnUntilItExpires() {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "white", reason: "Checkmate", rating_diff: 5}
        endpoint.reply(snapshot)
        var board = screen.item
        var review = findChild(board, "reviewFinishedGameButton")
        review.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        message: "Lichess limited game export requests.", retry_after_ms: 60000})
        verify(!review.enabled)
        compare(review.text, "Retry available shortly")
        compare(board.statusText, "You won · Checkmate · +5 rating")
        var deadline = app.gameExportRetryAt

        app.navigateTo("HomeScreen.qml")
        app.navigateTo("GameHistoryScreen.qml")
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                        games: [{game_id: "normal01"},
                                {game_id: "var00001", variant: "crazyhouse", review_supported: false}]})
        compare(findChild(history, "historyHeader").detail, "Game exports available shortly")
        var rows = archiveRows(history)
        compare(rows.length, 2)
        verify(waitForRendering(history))
        mouseClick(rows[0], rows[0].width / 2, rows[0].height / 2)
        compare(gameMoveRequests().length, 1)
        mouseClick(rows[1], rows[1].width / 2, rows[1].height / 2)
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(dialog.gameId, "var00001")
        var save = findChild(dialog, "savePgnButton")
        verify(!save.enabled)
        compare(save.text, "Saving available shortly")
        dialog.requestSave()
        compare(pgnRequests().length, 0)
        endpoint.reply({type: "PgnExportFailed", request_id: 0, game_id: "older001",
                        message: "Old result", retry_after_ms: 20})
        compare(app.gameExportRetryAt, deadline)
        compare(dialog.errorMessage, "")

        app.gameExportRetryAt = Date.now() + 50
        tryCompare(save, "enabled", true)
        compare(pgnRequests().length, 0)
        save.clicked()
        compare(pgnRequests().length, 1)
        findChild(dialog, "closePgnExportButton").clicked()
        mouseClick(rows[0], rows[0].width / 2, rows[0].height / 2)
        compare(gameMoveRequests().length, 2)
    }

    function test_gameExportCooldownKeepsWaitsLongerThanOneQtTimerInterval() {
        var timer = findChild(app, "gameExportCooldown")
        var before = Date.now()
        endpoint.reply({type: "PgnExportFailed", request_id: 1, game_id: "archive1", retry_after_ms: 3000000000})
        verify(app.gameExportRetryAt >= before + 3000000000)
        compare(timer.interval, 2147483647)
        var deadline = timer.retryAt
        // As when it fires at Qt's limit, that long after it was armed.
        timer.sampledAt -= timer.interval
        timer.triggered()
        verify(timer.running)
        compare(timer.retryAt, deadline)
        compare(gameMoveRequests().length, 0)
        choose("archive1")
        compare(gameMoveRequests().length, 0)
        app.gameExportRetryAt = Date.now() + 50
        tryCompare(timer, "running", false)
        choose("archive1")
        compare(gameMoveRequests().length, 1)
    }

    function test_gameExportCooldownRestoresBeforeAuthentication() {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        var game = "archive1"
        endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})
        verify(!app.hasToken)
        var deadline = app.gameExportRetryAt
        verify(deadline > Date.now())
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(app.gameExportRetryAt, deadline)
        app.navigateTo("GameHistoryScreen.qml")
        compare(historyRequests().length, 1)
        choose(game)
        compare(gameMoveRequests().length, 0)

        app.rememberVariationDraft(game, {gameId: game, revision: 1, requestId: null, error: "",
            variations: {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4",
                fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"}]}]}})
        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible && !recover.enabled)
        app.openPgnExport(game, true)
        var dialog = findChild(app, "pgnExportDialog")
        var save = findChild(dialog, "savePgnButton")
        verify(dialog.visible && !save.enabled && !dialog.saving)
        compare(pgnRequests().length, 0)

        app.gameExportRetryAt = Date.now() + 50
        tryCompare(save, "enabled", true)
        compare(pgnRequests().length, 0)
        compare(gameMoveRequests().length, 0)
        save.clicked()
        compare(pgnRequests().length, 1)
    }

    // Before a save the dialog names the file it writes, the game's ID with
    // .pgn (the backend saves exports/<game id>.pgn), rather than opening on
    // "Save game abc12345 as a PGN file." (round 201).
    function test_exportNamesTheFileBeforeTheSave() {
        app.openPgnExport("arch0002", false)
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(pgnRequests().length, 0)
        compare(findChild(dialog, "pgnExportStatus").text, "Save this game as a PGN file.")
        compare(findChild(dialog, "pgnExportDetail").text, "It is saved on this tablet as arch0002.pgn.")
        dialog.dismissed()
    }

    function test_exportOutageKeepsItsReasonAndUsesNeutralSharedFeedback() {
        var game = "archive1"
        app.openPgnExport(game, true)
        var request = pgnRequests().slice(-1)[0]
        var message = "Lichess game exports are temporarily unavailable. Try again shortly."
        endpoint.reply({type: "PgnExportFailed", request_id: request.request_id, game_id: game,
                        message: message, retry_after_ms: 20000})
        var dialog = findChild(app, "pgnExportDialog")
        compare(findChild(dialog, "pgnExportStatus").text, message)
        verify(!findChild(dialog, "savePgnButton").enabled)
        dialog.dismissed()
        app.openPgnExport("archive2", false)
        compare(findChild(dialog, "pgnExportStatus").text, "Game exports are paused. Try again shortly.")
        verify(!findChild(dialog, "savePgnButton").enabled)
    }

    function test_pgnCooldownBlocksNewReviewsWithoutClearingSavedPaths() {
        app.openPgnExport("arch0001", true)
        var dialog = findChild(app, "pgnExportDialog")
        var saved = pgnRequests().slice(-1)[0]
        var path = "/home/root/.config/remarkable-lichess/exports/arch0001.pgn"
        endpoint.reply({type: "PgnExported", request_id: saved.request_id,
                        game_id: saved.game_id, path: path})
        findChild(dialog, "savePgnButton").clicked()
        var limited = pgnRequests().slice(-1)[0]
        endpoint.reply({type: "PgnExportFailed", request_id: limited.request_id,
                        game_id: limited.game_id, message: "Rate limited", retry_after_ms: 60000})
        compare(dialog.savedPath, path)
        var close = findChild(dialog, "closePgnExportButton")
        close.clicked()
        app.openGame("another1")
        var snapshot = boardState("another1")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        var board = screen.item
        var review = findChild(board, "reviewFinishedGameButton")
        verify(!review.enabled)
        app.openGameReview("another1", null)
        compare(gameMoveRequests().length, 0)
        compare(board.statusText, "Draw")

        app.gameExportRetryAt = Date.now() + 50
        tryCompare(review, "enabled", true)
        compare(gameMoveRequests().length, 0)
        review.clicked()
        compare(gameMoveRequests().length, 1)
        compare(gameMoveRequests()[0].game_id, "another1")
        // The closed export kept its file through the other board's visit.
        app.openPgnExport("arch0001", false)
        compare(dialog.savedPath, path)
    }

    function test_reviewPgnExportTracksRetryReceiptAndCancellation() {
        app.openGameReview("arch0001", null)
        var request = endpoint.sentMessages.slice(-1)[0]
        replyWithMoves(request.request_id, "e4")
        var review = screen.item
        review.goNext()
        review.showReviewOptions = true
        var action = findChild(review, "openPgnExportButton")
        verify(action && waitForRendering(action))
        compare(pgnRequests().length, 0)
        mouseClick(action, action.width / 2, action.height / 2)
        var dialog = findChild(app, "pgnExportDialog")
        var status = findChild(dialog, "pgnExportStatus")
        var file = findChild(dialog, "pgnExportPath")
        verify(dialog.visible && dialog.saving)
        compare(status.text, "Saving PGN…")
        var first = pgnRequests().slice(-1)[0]
        compare(first.game_id, "arch0001")
        endpoint.reply({type: "PgnExported", request_id: first.request_id, game_id: "wrong001", path: "/wrong"})
        verify(dialog.saving && !file.visible)

        endpoint.reply({type: "PgnExportFailed", request_id: first.request_id, game_id: "arch0001",
                        retry_after_ms: 400, message: "Lichess limited PGN export requests."})
        var retry = findChild(dialog, "savePgnButton")
        verify(retry.visible && !retry.enabled)
        compare(retry.text, "Retry available shortly")
        dialog.requestSave()
        compare(pgnRequests().length, 1)
        tryCompare(retry, "enabled", true)
        compare(pgnRequests().length, 1)
        retry.clicked()
        var retried = pgnRequests().slice(-1)[0]
        verify(retried.request_id > first.request_id)
        var path = "/home/root/.config/remarkable-lichess/exports/arch0001.pgn"
        endpoint.reply({type: "PgnExported", request_id: retried.request_id, game_id: "arch0001", path: path})
        compare(status.text, "PGN saved")
        compare(file.text, path)
        verify(file.visible)
        compare(review.currentIndex, 1)

        compare(retry.text, "Save again")
        retry.clicked()
        var canceled = pgnRequests().slice(-1)[0]
        var close = findChild(dialog, "closePgnExportButton")
        compare(close.text, "Cancel")
        close.clicked()
        compare(endpoint.sentMessages.slice(-1)[0],
                {type: "CancelPgnExport", request_id: canceled.request_id})
        endpoint.reply({type: "PgnExported", request_id: canceled.request_id,
                        game_id: "arch0001", path: "/unexpected"})
        verify(!dialog.visible && !dialog.saving)
        compare(file.text, path)
        compare(pgnRequests().length, 3)
        compare(screen.item, review)
    }

    function test_historyCanExportAVariantWithoutOpeningReview() {
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                        games: [{game_id: "var00001", variant: "crazyhouse", review_supported: false}]})
        var card = findChild(history, "historyGameRow")
        verify(card && waitForRendering(card))
        compare(findChild(card, "historyReviewUnavailable").text, "Review unavailable · Export PGN")
        var before = endpoint.sentMessages.length
        mouseClick(card, card.width / 2, card.height / 2)
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(dialog.gameId, "var00001")
        compare(endpoint.sentMessages.length, before)
        findChild(dialog, "savePgnButton").clicked()
        var saved = pgnRequests().slice(-1)[0]
        compare(saved.game_id, "var00001")
        verify(dialog.saving)
        compare(screen.item, history)

        endpoint.reply({type: "AuthenticationRequired"})
        verify(!dialog.visible && !dialog.saving)
        endpoint.reply({type: "PgnExported", request_id: saved.request_id,
                        game_id: "var00001", path: "/unexpected"})
        compare(dialog.savedPath, "")
        verify(String(screen.source).endsWith("LoginScreen.qml"))
    }

    function test_historyPgnSelectionCancelsPendingReview() {
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: [
            {game_id: "replay01", review_supported: true},
            {game_id: "variant1", variant: "atomic", review_supported: false}
        ]})
        var cards = archiveRows(history)
        verify(waitForRendering(history))
        verify(cards[0].headingOnPage && cards[1].headingOnPage)
        mouseClick(cards[0])
        var abandoned = gameMoveRequests().slice(-1)[0]
        mouseClick(cards[1])
        compare(endpoint.sentMessages.slice(-1)[0],
                {type: "CancelGameReview", request_id: abandoned.request_id})
        var dialog = findChild(app, "pgnExportDialog")
        var save = findChild(dialog, "savePgnButton")
        verify(dialog.visible && !dialog.saving && !history.openingReview)
        compare(dialog.gameId, "variant1")
        compare(pgnRequests().length, 0)

        replyWithMoves(abandoned.request_id, "d4")
        endpoint.reply({type: "GameMovesFailed", request_id: abandoned.request_id,
                        pgn_fallback: true, message: "Old Review error"})
        compare(screen.item, history)
        verify(dialog.visible)
        compare(history.errorMessage, "")
        compare(history.games[0].pgn_fallback, undefined)
        save.clicked()
        var exportRequest = pgnRequests().slice(-1)[0]
        compare(exportRequest.game_id, "variant1")

        endpoint.reply({type: "PgnExportFailed", request_id: exportRequest.request_id,
                        game_id: "replay01", message: "Wrong game"})
        verify(dialog.saving)
        endpoint.reply({type: "PgnExportFailed", request_id: exportRequest.request_id,
                        game_id: "variant1", message: "Selected game could not be saved"})
        compare(dialog.errorMessage, "Selected game could not be saved")
        save.clicked()
        var retry = pgnRequests().slice(-1)[0]
        compare(retry.game_id, "variant1")
        verify(retry.request_id > exportRequest.request_id)
        findChild(dialog, "closePgnExportButton").clicked()
        compare(endpoint.sentMessages.slice(-1)[0], {type: "CancelPgnExport", request_id: retry.request_id})
        endpoint.reply({type: "PgnExported", request_id: retry.request_id, game_id: "variant1", path: "/late"})
        verify(!dialog.visible && !dialog.saving)
        compare(dialog.savedPath, "")

        mouseClick(cards[0])
        var deliberate = gameMoveRequests().slice(-1)[0]
        compare(deliberate.game_id, "replay01")
        verify(deliberate.request_id > abandoned.request_id)
        replyWithMoves(deliberate.request_id, "e4")
        compare(screen.item.pgnGameId, "replay01")
    }

    function test_historyOffersPgnForOnlyTheReplayThatExceededTheLimit() {
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: [
            {game_id: "large001", review_supported: true},
            {game_id: "small001", review_supported: true}
        ]})
        history.selectGameForReview(history.games[0])
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id, game_id: "small001",
                        review_supported: false, message: "Wrong game"})
        verify(history.openingReview)
        verify(history.games[0].review_supported)
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        review_supported: false, message: "This game is too large for Review."})
        verify(!history.openingReview)
        compare(history.games[0].review_supported, false)
        verify(history.games[1].review_supported)
        var card = findChild(history, "historyGameRow")
        verify(card && waitForRendering(card))
        mouseClick(card, card.width / 2, card.height / 2)
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(dialog.gameId, "large001")
        compare(gameMoveRequests().length, 1)
    }

    function test_historyOffersPgnAndRetryAfterReplayValidationFails_data() {
        return [{tag: "legacy archive", variant: null, setup: undefined},
                {tag: "custom setup", variant: "fromPosition", setup: true}]
    }

    function test_historyOffersPgnAndRetryAfterReplayValidationFails(data) {
        width = 620
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: [
            {game_id: "broken01", opponent_name: "Opponent 1", variant: data.variant},
            {game_id: "other001", opponent_name: "Opponent 2"}
        ]})
        var card = findChild(history, "historyGameRow")
        verify(card && waitForRendering(card))
        mouseClick(card, card.width / 2, card.height / 2)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.requires_initial_fen, data.setup)
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id, game_id: "other001",
                        pgn_fallback: true, message: "Wrong game"})
        verify(!findChild(card, "historyFallbackExportPgn").visible)
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        pgn_fallback: true, message: "Could not replay this game."})
        var exportButton = findChild(card, "historyFallbackExportPgn")
        var retryButton = findChild(card, "historyRetryReview")
        verify(exportButton.visible && retryButton.visible && waitForRendering(exportButton))
        compare(history.games[0].pgn_fallback, true)
        compare(history.games[1].pgn_fallback, undefined)
        mouseClick(exportButton)
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(dialog.gameId, "broken01")
        compare(pgnRequests().length, 0)
        findChild(dialog, "savePgnButton").clicked()
        var save = pgnRequests().slice(-1)[0]
        compare(save.game_id, "broken01")
        endpoint.reply({type: "PgnExported", request_id: save.request_id, game_id: save.game_id,
                        path: "/tmp/broken01.pgn"})
        verify(waitForRendering(dialog))
        dialog.dismissed()
        verify(waitForRendering(retryButton))
        mouseClick(retryButton)
        var retry = gameMoveRequests().slice(-1)[0]
        compare(gameMoveRequests().length, 2)
        compare(retry.game_id, "broken01")
        compare(retry.requires_initial_fen, data.setup)
        verify(retry.request_id !== request.request_id)
        replyWithMoves(retry.request_id, "broken01")
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        findChild(app, "topBarBackButton").clicked()
        var restoredCard = findChild(screen.item, "historyGameRow")
        verify(restoredCard && waitForRendering(restoredCard))
        compare(restoredCard.modelData.game_id, "broken01")
        verify(!findChild(restoredCard, "historyFallbackExportPgn").visible)
    }

    function test_reviewFailureKeepsTheHistoryActionReachable_data() {
        return [
            {tag: "retry after returning to History", restored: true},
            {tag: "retry and export", fallback: true},
            {tag: "large game export", tooLarge: true},
            {tag: "paged away while pending", pagedAway: true}
        ]
    }

    function test_reviewFailureKeepsTheHistoryActionReachable(data) {
        width = 620
        var history = screen.item
        var games = []
        for (var i = 0; i < 20; i++) {
            games.push({game_id: "archive-" + i, opponent_name: "Opponent " + i, speed: "rapid"})
        }
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: games})
        if (data.restored) {
            replyWithMoves(choose(games[0].game_id), "e4")
            findChild(app, "topBarBackButton").clicked()
            history = screen.item
        }
        var pager = findChild(history, "historyList")
        verify(waitForRendering(pager))
        var cards = archiveRows(history)
        var card = cards[7]
        var cardBottom = card.y + card.height
        height += cardBottom + 1 - pager.pageHeight
        tryVerify(function() { return cardBottom <= pager.pageHeight && pager.pageHeight <= cardBottom + 2 })
        verify(card.headingOnPage)
        mouseClick(card, card.width / 2, card.height / 2)
        var initial = gameMoveRequests().slice(-1)[0]
        compare(initial.game_id, games[7].game_id)

        var currentCard = card
        if (data.pagedAway) {
            var next = findChild(pager, "pageDownButton")
            mouseClick(next)
            mouseClick(next)
            verify(!card.headingOnPage)
            currentCard = cards.find(function(row) { return row.headingOnPage })
        }
        var heightBefore = pager.pageHeight
        var failure = {type: "GameMovesFailed", request_id: initial.request_id,
                       message: "Could not open this game. Try again."}
        if (data.fallback) failure.pgn_fallback = true
        if (data.tooLarge) failure.review_supported = false
        endpoint.reply(failure)
        tryVerify(function() { return pager.pageHeight < heightBefore && currentCard.headingOnPage })
        if (data.pagedAway) {
            verify(!card.headingOnPage)
            return
        }

        if (data.tooLarge) {
            mouseClick(card, card.width / 2, card.height / 2)
            compare(findChild(app, "pgnExportDialog").gameId, games[7].game_id)
            return
        }
        var retry = data.fallback ? findChild(card, "historyRetryReview") : card
        mouseClick(retry, retry.width / 2, retry.height / 2)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, games[7].game_id)
        verify(request.request_id > initial.request_id)
    }

    function test_finishedBoardExportsUnsupportedVariantAndCancelsOnSelectionChange() {
        app.openGame("atomic01")
        var board = screen.item
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "atomic01", review_supported: false,
                        outcome: {result: "black", reason: "Variant ending"}})
        verify(board.gameOver)
        compare(findChild(board, "gameOverSummary").text, "Black won · Variant ending")
        verify(!findChild(board, "reviewFinishedGameButton"))
        var exportButton = findChild(board, "exportFinishedGameButton")
        verify(exportButton && waitForRendering(exportButton))
        compare(pgnRequests().length, 0)
        compare(gameMoveRequests().length, 0)
        // Result buttons take taps once their arming delay has passed.
        tryVerify(function() { return board.resultActionsArmed })
        mouseClick(exportButton, exportButton.width / 2, exportButton.height / 2)

        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible && !dialog.saving)
        compare(dialog.gameId, "atomic01")
        compare(pgnRequests().length, 0)
        var save = findChild(dialog, "savePgnButton")
        var file = findChild(dialog, "pgnExportPath")
        verify(save && waitForRendering(save))
        mouseClick(save, save.width / 2, save.height / 2)
        var first = pgnRequests().slice(-1)[0]
        compare(first.game_id, "atomic01")
        endpoint.reply({type: "PgnExported", request_id: first.request_id, game_id: "wrong001", path: "/wrong"})
        verify(dialog.saving && !file.visible)
        endpoint.reply({type: "PgnExportFailed", request_id: first.request_id, game_id: "atomic01",
                        message: "Could not download the game's PGN from Lichess."})
        compare(save.text, "Retry")
        save.clicked()
        var retry = pgnRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        endpoint.reply({type: "PgnExported", request_id: first.request_id, game_id: "atomic01", path: "/late"})
        verify(dialog.saving && !file.visible)
        var savedPath = "/home/root/.config/remarkable-lichess/exports/atomic01.pgn"
        endpoint.reply({type: "PgnExported", request_id: retry.request_id, game_id: "atomic01", path: savedPath})
        compare(file.text, savedPath)
        compare(save.text, "Save again")

        save.clicked()
        var canceled = pgnRequests().slice(-1)[0]
        app.openGame("standard")
        verify(!dialog.visible && !dialog.saving)
        verify(endpoint.sentMessages.some(function(msg) {
            return msg.type === "CancelPgnExport" && msg.request_id === canceled.request_id
        }))
        verify(!exportButton.visible)
        endpoint.reply({type: "PgnExported", request_id: canceled.request_id, game_id: "atomic01", path: "/late"})
        compare(file.text, "")
        var finalBoard = boardState("standard")
        finalBoard.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(finalBoard)
        verify(findChild(board, "reviewFinishedGameButton").visible)
        compare(gameMoveRequests().length, 0)
        compare(pgnRequests().length, 3)
    }

    function test_historyCooldownSurvivesReturningThroughHome() {
        var request = historyRequests().slice(-1)[0]
        var delay = 5000000000
        var beforeReply = Date.now()
        endpoint.reply({type: "GameHistoryFailed", request_id: request.request_id,
                        message: "Lichess limited game history requests.", retry_after_ms: delay})
        var count = historyRequests().length
        var deadline = screen.item.historyRetryAt
        verify(deadline >= beforeReply + delay && deadline <= Date.now() + delay)
        app.navigateTo("HomeScreen.qml")
        app.navigateTo("GameHistoryScreen.qml")
        compare(historyRequests().length, count, "opening history again should keep waiting")

        var history = screen.item
        var retry = findChild(history, "retryGameHistoryButton")
        compare(history.historyRetryAt, deadline)
        verify(!history.loading && retry.visible && !retry.enabled)
        compare(history.loadError, "Lichess limited game history requests.")
        endpoint.reply({type: "GameHistoryFailed", request_id: request.request_id,
                        message: "Old reply", retry_after_ms: 1})
        compare(history.historyRetryAt, deadline)
        history.requestFiltered()
        compare(historyRequests().length, count)

        app.historyRetryAt = Date.now() + 50
        tryCompare(retry, "enabled", true)
        retry.clicked()
        compare(historyRequests().length, count + 1)
        var resumed = historyRequests().slice(-1)[0]
        endpoint.reply({type: "GameHistory", request_id: resumed.request_id, games: [{game_id: "new"}]})
        compare(history.games.length, 1)
        compare(history.games[0].game_id, "new")
    }

    function test_historyCooldownRestoresBeforeOpeningHistory_data() {
        return [
            {tag: "rate limit", message: "Lichess limited game history requests."},
            {tag: "maintenance", message: "Lichess game history is temporarily unavailable."}
        ]
    }

    function test_historyCooldownRestoresBeforeOpeningHistory(data) {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "GameHistoryCooldown", retry_after_ms: 5000000000, message: data.message})
        verify(!app.hasToken)
        var deadline = app.historyRetryAt
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
        var history = screen.item
        var retry = findChild(history, "retryGameHistoryButton")
        verify(!history.loading && retry.visible && !retry.enabled)
        compare(history.loadError, data.message)
        compare(historyRequests().length, 0)
        endpoint.reply({type: "GameHistoryCooldown", retry_after_ms: 10, message: "Older wait"})
        history.requestFiltered()
        compare(app.historyRetryAt, deadline)
        compare(history.loadError, data.message)
        compare(historyRequests().length, 0)

        app.openPgnExport("archive1", true)
        compare(pgnRequests().length, 1)
        findChild(app, "pgnExportDialog").dismissed()
        app.historyRetryAt = Date.now() + 50
        tryCompare(retry, "enabled", true)
        compare(historyRequests().length, 0)
        retry.clicked()
        compare(historyRequests().length, 1)
    }

    function test_historyRateLimitHoldsInitialRetryAcrossFilterChanges() {
        var requestId = applyHistoryFilters("rapid")
        var history = screen.item
        var retry = findChild(history, "retryGameHistoryButton")
        var message = "Lichess limited game history requests."
        endpoint.reply({type: "GameHistoryFailed", request_id: requestId,
                        message: message, retry_after_ms: 1200})
        var requestCount = historyRequests().length
        compare(applyHistoryFilters("blitz"), 0)
        verify(retry.visible && !retry.enabled)
        compare(retry.text, "Retry available shortly")
        compare(findChild(history, "historyHeader").detail, "")
        verify(waitForRendering(retry))
        mouseClick(retry, retry.width / 2, retry.height / 2)
        compare(history.filterSummary(), "Rated · Blitz · Played Black")
        compare(history.loadError, message)
        verify(!history.loading && !retry.enabled)
        compare(historyRequests().length, requestCount)

        tryCompare(retry, "enabled", true)
        compare(retry.text, "Retry")
        compare(historyRequests().length, requestCount)
        mouseClick(retry, retry.width / 2, retry.height / 2)
        compare(historyRequests().length, requestCount + 1)
        var retried = historyRequests().slice(-1)[0]
        compare(retried, {type: "RequestGameHistory", request_id: retried.request_id,
                          rated: true, speed: "blitz", color: "black"})
        endpoint.reply({type: "GameHistory", request_id: retried.request_id,
                        games: [{game_id: "blitz"}]})
        compare(history.loadError, "")
        compare(history.games[0].game_id, "blitz")
        compare(findChild(history, "historyHeader").detail, "1 game loaded")
    }

    function test_historyMaintenanceReasonSurvivesFiltersAndReentry() {
        var id = applyHistoryFilters("rapid")
        var message = "Lichess game history is temporarily unavailable."
        endpoint.reply({type: "GameHistoryFailed", request_id: id, message: message, retry_after_ms: 20000})
        var count = historyRequests().length
        var deadline = screen.item.historyRetryAt

        endpoint.reply({type: "GameHistoryFailed", request_id: id - 1,
                        message: "Old rate limit", retry_after_ms: 1})
        compare(applyHistoryFilters("blitz"), 0)
        compare(screen.item.loadError, message)
        app.navigateTo("HomeScreen.qml")
        app.navigateTo("GameHistoryScreen.qml")
        compare(screen.item.historyRetryAt, deadline)
        compare(findChild(screen.item, "historyErrorNotice").text, message)
        var retry = findChild(screen.item, "retryGameHistoryButton")
        verify(retry.visible && !retry.enabled)
        compare(historyRequests().length, count)

        app.historyRetryAt = Date.now() + 50
        tryCompare(retry, "enabled", true)
        retry.clicked()
        compare(historyRequests().length, count + 1)
        var resumed = historyRequests().slice(-1)[0]
        endpoint.reply({type: "GameHistory", request_id: resumed.request_id, games: []})
        compare(screen.item.loadError, "")
    }

    function test_historyRateLimitPreservesTheOlderPageThroughReview() {
        var requestId = applyHistoryFilters("rapid")
        var games = []
        for (var index = 0; index < 20; index++) {
            games.push({game_id: "limited-" + index, opponent_name: "Opponent " + index, result: "draw"})
        }
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: requestId, games: games, next_cursor: cursor})
        var history = screen.item
        var pager = findChild(history, "historyList")
        var older = findChild(history, "loadOlderGamesButton")
        var next = findChild(pager, "pageDownButton")
        verify(waitForRendering(pager))
        for (var page = 1; page < pager.pageCount; page++) next.clicked()
        verify(!next.enabled)
        var offset = pager.contentY
        verify(waitForRendering(older))
        mouseClick(older, older.width / 2, older.height / 2)
        var limited = historyRequests().slice(-1)[0]
        compare(limited.cursor, cursor)
        var requestCount = historyRequests().length
        var message = "Lichess limited game history requests."
        endpoint.reply({type: "GameHistoryFailed", request_id: limited.request_id,
                        message: message, retry_after_ms: 1500})
        verify(!older.enabled)
        compare(older.title, "Retry available shortly")
        compare(older.subtitle, message)
        compare(pager.contentY, offset)
        history.loadOlderGames()
        compare(historyRequests().length, requestCount)
        var deadline = history.historyRetryAt

        var reviewRequest = choose(games[19].game_id)
        replyWithMoves(reviewRequest, "e4")
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        var returnedPager = findChild(returned, "historyList")
        var returnedOlder = findChild(returned, "loadOlderGamesButton")
        compare(returned.historyRetryAt, deadline)
        compare(returned.nextHistoryCursor, cursor)
        compare(returned.games.length, 20)
        compare(returnedOlder.subtitle, message)
        verify(!returnedOlder.enabled)
        tryCompare(returnedPager, "contentY", offset)

        tryCompare(returnedOlder, "enabled", true)
        compare(returnedOlder.title, "Retry loading older games")
        compare(historyRequests().length, requestCount)
        verify(returnedOlder.mapToItem(returnedPager, 0, returnedOlder.height).y <= returnedPager.pageHeight + 0.5)
        mouseClick(returnedOlder, returnedOlder.width / 2, returnedOlder.height / 2)
        compare(historyRequests().length, requestCount + 1)
        var retried = historyRequests().slice(-1)[0]
        compare(retried, Object.assign({}, limited, {request_id: retried.request_id}))
        endpoint.reply({type: "GameHistory", request_id: retried.request_id,
                        games: [{game_id: "oldest"}]})
        compare(returned.games.length, 21)
        compare(returned.games[20].game_id, "oldest")
        verify(!returnedOlder.visible)
    }

    function test_olderHistoryRetryStaysReachableWhenTheFooterGrows() {
        width = 620
        var requestId = applyHistoryFilters("rapid")
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: requestId, next_cursor: cursor, games: [
            {game_id: "recent", opponent_name: "Opponent", speed: "rapid", result: "draw"}
        ]})
        var history = screen.item
        var pager = findChild(history, "historyList")
        var older = findChild(history, "loadOlderGamesButton")
        verify(waitForRendering(older))
        height += Math.ceil(older.y + older.height + 16 - pager.pageHeight)
        verify(waitForRendering(older))
        compare(pager.pageCount, 1)
        var originalHeight = older.height

        mouseClick(older, older.width / 2, older.height / 2)
        var request = historyRequests().slice(-1)[0]
        compare(request.cursor, cursor)
        var message = "Could not load games.\nYour games are still here.\nTry loading this page."
        endpoint.reply({type: "GameHistoryFailed", request_id: request.request_id, message: message})
        tryVerify(function() {
            var top = older.mapToItem(pager, 0, 0).y
            return older.height > originalHeight && pager.currentPage > 1 &&
                top >= 0 && top + older.height <= pager.pageHeight + 0.5
        })
        var subtitle = findChild(older, "menuRowSubtitle")
        compare(subtitle.text, message)
        verify(!subtitle.truncated)
        compare(history.games.length, 1)

        mouseClick(older, older.width / 2, older.height / 2)
        var retry = historyRequests().slice(-1)[0]
        verify(retry.request_id > request.request_id)
        compare(retry.cursor, cursor)
        endpoint.reply({type: "GameHistoryFailed", request_id: request.request_id, message: "Late failure"})
        verify(history.loadingOlder)
        endpoint.reply({type: "GameHistory", request_id: retry.request_id, games: [{game_id: "older"}]})
        compare(history.games.map(function(game) { return game.game_id }), ["recent", "older"])
        compare(history.olderLoadError, "")
    }

    function test_loadOlderGamesPreservesFiltersAndTheArchiveVisit() {
        var requestId = applyHistoryFilters("rapid")
        var games = []
        for (var i = 0; i < 20; i++) {
            games.push({game_id: "archive-" + i, opponent_name: "Opponent " + i,
                        result: "draw", speed: "rapid", rated: true})
        }
        var cursor = {until_ms: 1765526400001, seen_at_cutoff: ["archive-19"]}
        endpoint.reply({type: "GameHistory", request_id: requestId, games: games, next_cursor: cursor})
        var history = screen.item
        var pager = findChild(history, "historyList")
        var next = findChild(pager, "pageDownButton")
        var older = findChild(history, "loadOlderGamesButton")
        verify(waitForRendering(pager))
        var initialCards = archiveRows(history)
        compare(initialCards.length, 20)
        for (var page = 1; page < pager.pageCount; page++) mouseClick(next, next.width / 2, next.height / 2)
        verify(!next.enabled)
        var oldOffset = pager.contentY
        var rowBottom = older.mapToItem(pager, 0, older.height).y
        verify(rowBottom >= older.height && rowBottom <= pager.pageHeight + 0.5)

        mouseClick(older, older.width / 2, older.height / 2)
        var first = historyRequests().slice(-1)[0]
        compare(first, {type: "RequestGameHistory", request_id: first.request_id,
                        rated: true, speed: "rapid", color: "black", cursor: cursor})
        compare(older.title, "Loading older games…")
        verify(history.loadingOlder && !older.enabled)
        history.loadOlderGames()
        compare(historyRequests().slice(-1)[0].request_id, first.request_id)
        endpoint.reply({type: "GameHistoryFailed", request_id: first.request_id, message: "Try again later"})
        compare(history.games.length, 20)
        compare(history.olderLoadError, "Try again later")
        compare(older.title, "Retry loading older games")
        compare(older.subtitle, "Try again later")
        verify(!next.enabled)
        compare(pager.contentY, oldOffset)
        verify(waitForRendering(older))
        mouseClick(older, older.width / 2, older.height / 2)
        var retry = historyRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        compare(retry, Object.assign({}, first, {request_id: retry.request_id}))

        var olderGame = {game_id: "older-0", opponent_name: "Earlier opponent", review_supported: true,
                         your_analysis: {accuracy: 95, blunders: 1, mistakes: 2}}
        var nextCursor = {until_ms: 1765526398001}
        endpoint.reply({type: "GameHistory", request_id: first.request_id, games: [{game_id: "stale"}]})
        verify(history.loadingOlder)
        endpoint.reply({type: "GameHistory", request_id: retry.request_id,
                        games: [games[19], olderGame], next_cursor: nextCursor})
        compare(history.games.length, 21)
        compare(history.games[20].game_id, "older-0")
        compare(history.olderLoadError, "")
        tryCompare(pager, "contentY", oldOffset)

        var appendedCards = archiveRows(history)
        compare(appendedCards.length, 21)
        for (var rowIndex = 0; rowIndex < initialCards.length; rowIndex++) {
            verify(initialCards[rowIndex] === appendedCards[rowIndex], "Recreated archive card " + rowIndex)
        }
        var card = appendedCards[20]
        compare(findChild(card, "historyAnalysis").text, "Accuracy 95% · 1 blunder, 2 mistakes")
        pager.showPageContaining(card.y, card.height)
        verify(waitForRendering(card))
        mouseClick(card, card.width / 2, card.height / 2)
        var review = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(review.type, "RequestGameMoves")
        compare(review.game_id, olderGame.game_id)
        var requestCount = historyRequests().length
        replyWithMoves(review.request_id, "e4")
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(historyRequests().length, requestCount)
        compare(returned.games.length, 21)
        compare(returned.nextHistoryCursor, nextCursor)
        compare(returned.filterSummary(), "Rated · Rapid · Played Black")
        var restoredCards = archiveRows(returned)
        compare(restoredCards.length, 21)
        compare(findChild(restoredCards[20], "historyAnalysis").text,
                "Accuracy 95% · 1 blunder, 2 mistakes")
        returned.loadOlderGames()
        var last = historyRequests().slice(-1)[0]
        compare(last.cursor, nextCursor)
        endpoint.reply({type: "GameHistory", request_id: last.request_id, games: [{game_id: "oldest"}]})
        compare(returned.games.length, 22)
        var finalCards = archiveRows(returned)
        compare(finalCards.length, 22)
        verify(finalCards[20] === restoredCards[20])
        compare(finalCards[21].modelData.game_id, "oldest")
        verify(!findChild(returned, "loadOlderGamesButton").visible)
    }

    function test_emptyOlderPageNoticeFollowsTheArchiveVisit() {
        var first = applyHistoryFilters("rapid")
        var initialCursor = {until_ms: 1765526400001}
        var nextCursor = {until_ms: 1765526380001}
        var game = {game_id: "rapid-1", opponent_name: "Opponent"}
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: first, games: [game], next_cursor: initialCursor})
        var older = findChild(history, "loadOlderGamesButton")
        verify(waitForRendering(older))
        mouseClick(older, older.width / 2, older.height / 2)
        var scan = historyRequests().slice(-1)[0]
        compare(scan.cursor, initialCursor)
        endpoint.reply({type: "GameHistory", request_id: scan.request_id, games: [game], next_cursor: nextCursor})
        compare(history.games, [game])
        compare(older.subtitle, "No new games on that page.")
        compare(history.nextHistoryCursor, nextCursor)
        endpoint.reply({type: "GameHistoryFailed", request_id: scan.request_id, message: "Stale failure"})
        compare(older.subtitle, "No new games on that page.")

        var count = historyRequests().length
        replyWithMoves(choose(game.game_id), "e4")
        width = 620
        findChild(app, "topBarBackButton").clicked()
        history = screen.item
        older = findChild(history, "loadOlderGamesButton")
        compare(historyRequests().length, count)
        compare(history.nextHistoryCursor, nextCursor)
        compare(older.subtitle, "No new games on that page.")
        verify(waitForRendering(older))
        verify(!findChild(older, "menuRowSubtitle").truncated)
        mouseClick(older, older.width / 2, older.height / 2)
        var continued = historyRequests().slice(-1)[0]
        compare(continued.cursor, nextCursor)
        compare(older.subtitle, "")
        var limited = "Lichess limited game history requests."
        endpoint.reply({type: "GameHistoryFailed", request_id: continued.request_id,
                        message: limited, retry_after_ms: 60000})
        compare(older.subtitle, limited)
        verify(!older.enabled)

        app.historyRetryAt = Date.now() + 50
        tryCompare(older, "enabled", true)
        older.clicked()
        var retry = historyRequests().slice(-1)[0]
        compare(retry.cursor, nextCursor)
        endpoint.reply({type: "GameHistory", request_id: retry.request_id,
                        games: [{game_id: "older-1"}], next_cursor: {until_ms: 1765526360001}})
        compare(history.games.length, 2)
        compare(older.subtitle, "")
    }

    function test_filterChangesSupersedeAnOlderGamesRequest() {
        var first = applyHistoryFilters("rapid")
        var cursor = {until_ms: 1765526400001}
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: first,
                        games: [{game_id: "rapid"}], next_cursor: cursor})
        history.loadOlderGames()
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                        games: [], next_cursor: {until_ms: 1765526380001}})
        verify(history.olderPageEmpty)
        history.loadOlderGames()
        var older = history.pendingHistoryRequest
        verify(older > first)
        var filtered = applyHistoryFilters("blitz")
        verify(filtered > older)
        verify(historyRequests().slice(-1)[0].cursor === undefined)
        endpoint.reply({type: "GameHistoryFailed", request_id: older, message: "Stale error"})
        endpoint.reply({type: "GameHistory", request_id: older,
                        games: [{game_id: "stale"}], next_cursor: cursor})
        verify(history.loading)
        compare(history.games.length, 0)
        compare(history.olderLoadError, "")
        verify(!history.olderPageEmpty)
        endpoint.reply({type: "GameHistory", request_id: filtered, games: [{game_id: "blitz"}]})
        compare(history.games[0].game_id, "blitz")
        verify(!findChild(history, "loadOlderGamesButton").visible)
    }

    function test_filtersCancelPendingReview_data() {
        return [
            {tag: "changed filter", action: "apply"},
            {tag: "unchanged filter", action: "unchanged"},
            {tag: "dismissed draft", action: "dismiss"}
        ]
    }

    function test_filtersCancelPendingReview(data) {
        var history = screen.item
        var game = {game_id: "samegame", opponent_name: "Opponent", rated: true}
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                        games: [game], next_cursor: cursor})
        var historyCount = historyRequests().length
        var abandoned = choose(game.game_id)
        history.openFilters()
        compare(endpoint.sentMessages.slice(-1)[0], {type: "CancelGameReview", request_id: abandoned})
        verify(history.showFilters && !history.openingReview)
        replyWithMoves(abandoned, "d4")
        verify(screen.item === history && history.showFilters)

        if (data.action === "apply") {
            history.draftRated = "rated"
            history.applyFilters()
            compare(historyRequests().length, historyCount + 1)
            var request = historyRequests().slice(-1)[0]
            compare(request.rated, true)
            endpoint.reply({type: "GameHistory", request_id: request.request_id,
                            games: [game], next_cursor: cursor})
        } else {
            if (data.action === "dismiss") {
                history.draftRated = "casual"
                history.showFilters = false
            } else {
                history.applyFilters()
            }
            compare(history.filterRated, "all")
            compare(historyRequests().length, historyCount)
        }
        verify(!history.showFilters)
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "CancelGameReview" }),
                [{type: "CancelGameReview", request_id: abandoned}])
        endpoint.reply({type: "GameMovesFailed", request_id: abandoned, retry_after_ms: 60000,
                        message: "A late rate limit", pgn_fallback: true})
        verify(history.gameExportCoolingDown)
        compare(history.errorMessage, "")
        compare(history.games[0].pgn_fallback, undefined)

        app.gameExportRetryAt = 0
        var current = choose(game.game_id)
        verify(current > abandoned && history.openingReview)
        replyWithMoves(abandoned, "d4")
        verify(screen.item === history && history.openingReview)
        endpoint.reply({type: "GameMoves", request_id: current, game_id: "another1",
                        moves: ["d4"], fens: [startFen, startFen]})
        verify(screen.item === history && history.openingReview)
        replyWithMoves(current, "e4")
        compare(screen.item.game.game_id, game.game_id)
        compare(screen.item.moves, ["e4"])
        findChild(app, "topBarBackButton").clicked()
        compare(screen.item.filterRated, data.action === "apply" ? "rated" : "all")
        compare(screen.item.games, [game])
        compare(screen.item.nextHistoryCursor, cursor)
    }

    function openReviewFromPagedArchive(lastPage, nearBottom) {
        var requestId = applyHistoryFilters("rapid")
        var games = []
        for (var i = 0; i < 30; i++) {
            games.push({game_id: "archive-" + i, opponent_name: "WWWWWWWWWWWWWWWWWWWW",
                        opponent_rating: 1800, rating_diff: 0, result: "win", speed: "rapid",
                        termination: "Checkmate", rated: true,
                        opening_name: "Queen's Gambit Declined: Orthodox Defense, Rubinstein Variation"})
        }
        endpoint.reply({type: "GameHistory", request_id: requestId, games: games})
        var history = screen.item
        var pager = findChild(history, "historyList")
        var next = findChild(pager, "pageDownButton")
        tryVerify(function() { return next.visible && next.enabled })
        next.clicked()
        if (lastPage) {
            for (var page = 1; page < pager.pageCount && next.enabled; page++) next.clicked()
            verify(!next.enabled)
        }
        var visibleRows = archiveRows(history).filter(function(card) {
            return card.y >= pager.contentY &&
                card.y + card.height <= pager.contentY + pager.visiblePageHeight
        })
        var row = nearBottom ? visibleRows[visibleRows.length - 1] : visibleRows[0]
        verify(row && waitForRendering(row))
        mouseClick(row, row.width / 2, row.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")
        compare(request.game_id, row.modelData.game_id)
        return request.request_id
    }

    function test_backFromArchiveReviewRestoresTheLoadedPage_data() {
        return [{tag: "same tablet size", width: 954, lastPage: false},
                {tag: "narrower and shorter on return", width: 620, height: 1500, lastPage: false},
                {tag: "same tablet size on the last page", width: 954, lastPage: true}]
    }

    function test_backFromArchiveReviewRestoresTheLoadedPage(data) {
        var request = openReviewFromPagedArchive(data.lastPage, data.width !== 954)
        var selected = endpoint.sentMessages[endpoint.sentMessages.length - 1].game_id
        var archive = screen.item
        var pager = findChild(archive, "historyList")
        var before = pager.contentY
        var anchorIndex = archiveRows(archive).findIndex(function(row) {
            return row.y + row.height > before
        })
        verify(anchorIndex > 0)
        var requestsBefore = historyRequests().length
        replyWithMoves(request, "e4")
        width = data.width
        // History rows no longer wrap, so a narrower tablet alone keeps the same page breaks.
        if (data.height) height = data.height
        findChild(app, "topBarBackButton").clicked()

        var returned = screen.item
        compare(returned.filterSummary(), "Rated · Rapid · Played Black")
        compare(returned.games.length, 30)
        compare(returned.games[anchorIndex].game_id, "archive-" + anchorIndex)
        verify(!returned.loading)
        compare(historyRequests().length, requestsBefore)
        var restoredPager = findChild(returned, "historyList")
        var selectedRow = archiveRows(returned).find(function(row) { return row.modelData.game_id === selected })
        tryVerify(function() {
            return restoredPager.contentY > 0 && selectedRow.y >= restoredPager.contentY &&
                selectedRow.y + selectedRow.height <= restoredPager.contentY + restoredPager.visiblePageHeight
        })
        var restoredOffset = restoredPager.contentY
        fuzzyCompare(restoredOffset, restoredPager.effectivePageStops[restoredPager.currentPage - 1], 0.01)
        if (data.width === 954) fuzzyCompare(restoredPager.contentY, before, 0.01)
        else verify(Math.abs(restoredOffset - before) > 0.01)

        var previous = findChild(restoredPager, "pageUpButton")
        verify(previous.enabled)
        previous.clicked()
        verify(restoredPager.contentY < restoredOffset)
    }

    function test_backFromReviewCanRetryAnInterruptedOlderPage() {
        var requestId = applyHistoryFilters("blitz")
        var history = screen.item
        var game = {game_id: "current"}
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: requestId, games: [game], next_cursor: cursor})
        history.loadOlderGames()
        var interrupted = history.pendingHistoryRequest
        verify(history.loadingOlder)
        var count = historyRequests().length
        var review = choose(game.game_id)
        replyWithMoves(review, "e4")
        tryVerify(function() {
            return endpoint.sentMessages.some(function(message) {
                return message.type === "CancelGameHistory" && message.request_id === interrupted
            })
        })
        findChild(app, "topBarBackButton").clicked()

        var returned = screen.item
        compare(historyRequests().length, count)
        compare(returned.games, [game])
        compare(returned.nextHistoryCursor, cursor)
        returned.loadOlderGames()
        var requests = historyRequests()
        compare(requests.length, count + 1)
        var resumed = requests[count]
        verify(resumed.request_id > interrupted)
        compare(resumed, {type: "RequestGameHistory", request_id: resumed.request_id,
                          rated: true, speed: "blitz", color: "black", cursor: cursor})
        endpoint.reply({type: "GameHistory", request_id: interrupted, games: [{game_id: "stale"}]})
        verify(returned.loadingOlder)
        compare(returned.games, [game])
        endpoint.reply({type: "GameHistory", request_id: resumed.request_id, games: [{game_id: "older"}]})
        compare(returned.games.map(function(row) { return row.game_id }), ["current", "older"])
    }

    function test_backFromReviewKeepsTheVerifiedArchiveFields_data() {
        return [
            {tag: "corrected result and rating", exact: true, outcome: {result: "loss", termination: "Resignation"},
             rating: 0, result: "Loss", reason: "Resignation", change: "±0"},
            {tag: "reason only", exact: true, outcome: {termination: "Time forfeit"},
             rating: null, result: "Win", reason: "Time forfeit", change: "+6"},
            {tag: "decisive reason cannot replace draw detail", exact: true, priorResult: "draw",
             priorReason: "Time expired", outcome: {termination: "Resignation", draw_compatible: false},
             rating: null, result: "Draw", reason: "Time expired", change: "+6"},
            {tag: "legacy partial reason cannot replace draw detail", exact: true, priorResult: "draw",
             priorReason: "Stalemate", outcome: {termination: "Resignation"},
             rating: null, result: "Draw", reason: "Stalemate", change: "+6"},
            {tag: "compatible partial reason enriches draw", exact: true, priorResult: "draw",
             priorReason: "", outcome: {termination: "Variant ending", draw_compatible: true},
             rating: null, result: "Draw", reason: "Variant ending", change: "+6"},
            {tag: "unspecified partial reason preserves checkmate", exact: true,
             outcome: {termination: "Unknown finish", termination_unspecified: true, draw_compatible: true},
             rating: 0, result: "Win", reason: "Checkmate", change: "±0"},
            {tag: "unspecified partial reason preserves draw detail", exact: true, priorResult: "draw",
             priorReason: "Stalemate",
             outcome: {termination: "Unknown finish", termination_unspecified: true, draw_compatible: true},
             rating: null, result: "Draw", reason: "Stalemate", change: "+6"},
            {tag: "unspecified reason fills an empty detail", exact: true, priorReason: " ",
             outcome: {termination: "Unknown finish", termination_unspecified: true, draw_compatible: true},
             rating: null, result: "Win", reason: "Unknown finish", change: "+6"},
            {tag: "verified replacement clears unmatched prior reason", exact: true, priorResult: "draw",
             priorReason: "Stalemate", outcome: {result: "loss", termination: " "}, expectedTermination: "",
             rating: 0, result: "Loss", reason: "", change: "±0"},
            {tag: "verified equivalent outcome keeps the reason", exact: true, priorResult: "black", side: "black",
             archiveSide: "black", outcome: {result: "win"},
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "exact opponent and rating update the matching row", exact: true, side: "black", archiveSide: "black",
             archiveOpponent: {name: "Archive Owl", rating: 1611}, expectedOpponent: "Archive Owl", expectedOpponentRating: 1611,
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive rating without a name keeps the prior opponent", exact: true, side: "black", archiveSide: "black",
             archiveOpponent: {rating: 1611}, expectedOpponentRating: 1611,
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive ID does not replace a display name", exact: true, side: "black", archiveSide: "black",
             archiveOpponent: {name: "owl", name_is_fallback: true, rating: 1611}, expectedOpponentRating: 1611,
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "corrected side clears old rating and uses the exact name", exact: true, side: "white", archiveSide: "black",
             priorOpponentRating: 1495, archiveOpponent: {name: "Archive Owl"},
             expectedOpponent: "Archive Owl", expectedOpponentRating: null,
             outcome: {result: "loss", termination: "Resignation"}, rating: 0, result: "Loss", reason: "Resignation", change: "±0"},
            {tag: "archive opponent needs exact scope", exact: false, side: "black", archiveSide: "black",
             priorOpponentRating: 1495, archiveOpponent: {name: "Wrong reply", rating: 2000}, expectedOpponentRating: 1495,
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive opponent needs a verified archive side", exact: true, side: "black",
             archiveOpponent: {name: "Unverified name", rating: 2000}, priorOpponentRating: 1495, expectedOpponentRating: 1495,
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive analysis updates the matching row", exact: true, side: "black", archiveSide: "black",
             priorAnalysis: {accuracy: 93, inaccuracies: 7, mistakes: 3, acpl: 31},
             priorOpponentAnalysis: {accuracy: 70, mistakes: 1}, archiveOpponentAnalysis: {accuracy: 71, blunders: 2},
             expectedOpponentAnalysis: {accuracy: 71, mistakes: 1, blunders: 2},
             archiveAnalysis: {accuracy: 0, inaccuracies: null, mistakes: 0, acpl: 4294967296, blunders: 1.25},
             expectedAnalysis: {accuracy: 0, inaccuracies: 7, mistakes: 0, acpl: 31},
             reviewAnalysis: "Your accuracy: 0% · 7 inaccuracies, 0 mistakes · Average centipawn loss 31",
             historyAnalysis: "Accuracy 0% · 0 mistakes", rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "corrected side replaces the other seat analysis", exact: true, side: "white", archiveSide: "black",
             expectedOpponent: null, priorAnalysis: {accuracy: 93, mistakes: 3}, archiveAnalysis: {acpl: 0},
             priorOpponentAnalysis: {accuracy: 70}, expectedOpponentAnalysis: null,
             expectedAnalysis: {acpl: 0}, reviewAnalysis: "Average centipawn loss 0", historyAnalysis: "",
             outcome: {result: "loss", termination: "Resignation"}, rating: 0, result: "Loss", reason: "Resignation", change: "±0"},
            {tag: "corrected side takes only the export's opponent analysis", exact: true, side: "white", archiveSide: "black",
             expectedOpponent: null, priorOpponentAnalysis: {accuracy: 70, mistakes: 1}, archiveOpponentAnalysis: {blunders: 2},
             expectedOpponentAnalysis: {blunders: 2},
             outcome: {result: "loss", termination: "Resignation"}, rating: 0, result: "Loss", reason: "Resignation", change: "±0"},
            {tag: "corrected side keeps a draw", exact: true, side: "white", archiveSide: "black",
             priorResult: "draw", priorReason: "Stalemate", expectedOpponent: null,
             rating: 0, result: "Draw", reason: "Stalemate", change: "±0"},
            {tag: "sparse same-seat export retains prior analysis", exact: true, side: "black", archiveSide: "black",
             priorAnalysis: {accuracy: 87}, expectedAnalysis: {accuracy: 87},
             reviewAnalysis: "Your accuracy: 87%", historyAnalysis: "Accuracy 87%",
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "invalid summary cannot erase prior analysis", exact: true, side: "black", archiveSide: "black",
             priorAnalysis: {accuracy: 87}, archiveAnalysis: {accuracy: 101, blunders: -1, mistakes: "2", acpl: false},
             expectedAnalysis: {accuracy: 87}, reviewAnalysis: "Your accuracy: 87%", historyAnalysis: "Accuracy 87%",
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive analysis needs exact scope", exact: false, side: "black", archiveSide: "black",
             priorAnalysis: {mistakes: 2}, archiveAnalysis: {accuracy: 99},
             expectedAnalysis: {mistakes: 2}, reviewAnalysis: "Your accuracy: n/a · 2 mistakes",
             historyAnalysis: "Accuracy n/a · 2 mistakes", rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "archive analysis needs a verified archive side", exact: true, side: "black",
             archiveAnalysis: {accuracy: 99}, reviewAnalysis: "", historyAnalysis: "",
             rating: null, result: "Win", reason: "Checkmate", change: "+6"},
            {tag: "verified clock draw revises its reason", exact: true, priorResult: "draw",
             priorReason: "Stalemate", outcome: {result: "draw", termination: "Time expired"},
             rating: 0, result: "Draw", reason: "Time expired", change: "±0"},
            {tag: "verified winner can replace a draw", exact: true, priorResult: "draw",
             priorReason: "Time expired", outcome: {result: "loss", termination: "Resignation"},
             rating: 0, result: "Loss", reason: "Resignation", change: "±0"},
            {tag: "aborted", exact: true, outcome: {result: "aborted", termination: "Aborted"},
             rating: null, result: "Aborted", reason: "", change: ""},
            {tag: "verified Black with omitted ID", exact: true, side: "black",
             outcome: {result: "black", termination: "Resignation", unidentified_sides: "black"},
             rating: null, result: "Win", reason: "Resignation", change: "+6"},
            {tag: "verified Black with both IDs omitted", exact: true, side: "black",
             outcome: {result: "white", termination: "Resignation", unidentified_sides: "both"},
             rating: null, result: "Loss", reason: "Resignation", change: "+6"},
            {tag: "verified Black with the other ID omitted", exact: true, side: "black",
             outcome: {result: "white", termination: "Resignation", unidentified_sides: "white"},
             rating: null, result: "White won", reason: "Resignation", change: "+6"},
            {tag: "legacy neutral winner", exact: true, side: "black",
             outcome: {result: "black", termination: "Resignation"},
             rating: null, result: "Black won", reason: "Resignation", change: "+6"},
            {tag: "unknown side with IDs omitted", exact: true, side: null,
             outcome: {result: "black", termination: "Resignation", unidentified_sides: "both"},
             rating: null, result: "Black won", reason: "Resignation", change: "+6"},
            {tag: "legacy unscoped metadata", exact: false, outcome: {result: "loss", termination: "Resignation"},
             rating: 0, result: "Win", reason: "Checkmate", change: "+6"}
        ]
    }

    function test_backFromReviewKeepsTheVerifiedArchiveFields(data) {
        var historyRequest = applyHistoryFilters("rapid")
        var history = screen.item
        var game = {game_id: "updated1", opponent_name: "Owl", result: data.priorResult || "win",
                    termination: data.priorReason !== undefined ? data.priorReason : "Checkmate",
                    rating_diff: 6, pgn_fallback: true}
        if (data.side !== undefined) game.your_color = data.side
        if (data.priorOpponentRating !== undefined) game.opponent_rating = data.priorOpponentRating
        if (data.priorAnalysis !== undefined) game.your_analysis = data.priorAnalysis
        if (data.priorOpponentAnalysis !== undefined) game.opponent_analysis = data.priorOpponentAnalysis
        var peer = {game_id: "peer0001", opponent_name: "Fox", result: "draw", pgn_fallback: true}
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: historyRequest, games: [game, peer], next_cursor: cursor})
        var card = archiveRows(history)[0]
        var retry = findChild(card, "historyRetryReview")
        verify(retry.visible && waitForRendering(history))
        mouseClick(retry)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, game.game_id)
        var packet = {type: "GameMoves", request_id: request.request_id, moves: [], fens: [startFen],
                      archive_outcome: data.outcome, rating_diff: data.rating}
        if (data.archiveSide) packet.your_color = data.archiveSide
        if (data.archiveOpponent) packet.archive_opponent = data.archiveOpponent
        if (data.archiveAnalysis) packet.archive_analysis = data.archiveAnalysis
        if (data.archiveOpponentAnalysis) packet.opponent_analysis = data.archiveOpponentAnalysis
        endpoint.reply(Object.assign({}, packet, {game_id: peer.game_id}))
        endpoint.reply(Object.assign({}, packet, {game_id: game.game_id, request_id: historyRequest}))
        compare(screen.item, history)

        if (data.exact) packet.game_id = game.game_id
        endpoint.reply(packet)
        var review = screen.item
        compare(review.pgnGameId, game.game_id)
        var opponent = data.expectedOpponent !== undefined ? data.expectedOpponent : game.opponent_name
        compare(review.game.opponent_name, opponent)
        if (data.expectedOpponentRating !== undefined) compare(review.game.opponent_rating, data.expectedOpponentRating)
        // The opponent's summary follows the same seat as yours.
        if (data.expectedOpponentAnalysis !== undefined)
            compare(review.game.opponent_analysis, data.expectedOpponentAnalysis)
        if (data.reviewAnalysis !== undefined) {
            compare(review.game.your_analysis, data.expectedAnalysis)
            compare(findChild(review, "reviewPlayerAnalysis").text, data.reviewAnalysis)
        }
        compare(findChild(review, "reviewResult").text, data.result)
        if (data.reason) verify(review.gameDetailsLabel().indexOf(data.reason) >= 0)
        if (data.expectedTermination !== undefined) compare(review.game.termination, data.expectedTermination)
        if (!data.reason) {
            verify(review.gameDetailsLabel().indexOf(data.result) < 0)
            if (!data.change) verify(!findChild(review, "reviewRatingChange").visible)
        }
        var requestsBefore = historyRequests().length
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(returned.filterSummary(), "Rated · Rapid · Played Black")
        compare(returned.nextHistoryCursor, cursor)
        compare(historyRequests().length, requestsBefore)
        compare(returned.games[0].opponent_name, opponent)
        if (data.expectedOpponentRating !== undefined) compare(returned.games[0].opponent_rating, data.expectedOpponentRating)
        verify(returned.games[0].pgn_fallback === false)
        compare(returned.games[1], peer)
        var restoredCard = archiveRows(returned)[0]
        if (data.historyAnalysis !== undefined) {
            compare(returned.games[0].your_analysis, data.expectedAnalysis)
            compare(findChild(restoredCard, "historyAnalysis").text, data.historyAnalysis)
        }
        compare(findChild(restoredCard, "historyResult").text, data.result)
        var details = findChild(restoredCard, "historyGameDetails").text
        if (data.reason) verify(details.indexOf(data.reason) >= 0)
        else verify(details.indexOf(data.result) < 0)
        if (data.expectedTermination !== undefined) compare(returned.games[0].termination, data.expectedTermination)
        compare(findChild(restoredCard, "historyRatingChange").text, data.change)
    }

    function test_reviewArchiveDetailsFollowTheExactGame_data() {
        return [
            {tag: "same speed replaces details without a player seat", exact: true,
             details: {speed: "rapid", opening_name: "King's Pawn Game", created_at_ms: 0, variant: "fromPosition",
                       opponent_name: "Wrong seat"},
             opening: "King's Pawn Game", date: 0, variant: "fromPosition", speed: "rapid"},
            {tag: "corrected speed excludes the reviewed row on return", exact: true,
             details: {speed: "blitz"}, opening: "Earlier opening", date: 1760000000000, variant: "standard", speed: "blitz"},
            {tag: "malformed and omitted details retain History fields", exact: true,
             details: {speed: " ", opening_name: false, created_at_ms: 8640000000000001},
             opening: "Earlier opening", date: 1760000000000, variant: "standard", speed: "rapid"},
            {tag: "unscoped reply cannot overwrite the game details", exact: false,
             details: {speed: "blitz", opening_name: "Wrong opening", created_at_ms: 0},
             opening: "Earlier opening", date: 1760000000000, variant: "standard", speed: "rapid"}
        ]
    }

    function test_reviewArchiveDetailsFollowTheExactGame(data) {
        var historyRequest = applyHistoryFilters("rapid")
        var history = screen.item
        var selected = {game_id: "archive1", opponent_name: "Owl", your_color: "black", rated: true,
                        speed: "rapid", variant: "standard", opening_name: "Earlier opening",
                        created_at_ms: 1760000000000, pgn_fallback: true}
        var peer = {game_id: "peer0001", your_color: "black", rated: true, speed: "rapid"}
        var cursor = {until_ms: 1760000000000, seen_at_cutoff: ["archive1", "peer0001"]}
        endpoint.reply({type: "GameHistory", request_id: historyRequest, games: [selected, peer], next_cursor: cursor})
        var button = findChild(archiveRows(history)[0], "historyRetryReview")
        verify(button.visible && waitForRendering(history))
        mouseClick(button)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, selected.game_id)
        var message = {type: "GameMoves", request_id: request.request_id, moves: [], fens: [startFen],
                       archive_details: data.details}
        endpoint.reply(Object.assign({}, message, {game_id: peer.game_id}))
        compare(screen.item, history)
        if (data.exact) message.game_id = selected.game_id
        endpoint.reply(message)
        var review = screen.item
        var expected = Object.assign({}, selected, {speed: data.speed, variant: data.variant,
            opening_name: data.opening, created_at_ms: data.date})
        var labels = ["Rated", data.speed === "rapid" ? "Rapid" : "Blitz"]
        if (data.variant === "fromPosition") labels.push("From Position")
        var longDate = Qt.formatDate(new Date(data.date), "dddd, d MMMM yyyy")
        verify(/^[A-Z][a-z]+day, \d{1,2} [A-Z][a-z]+ \d{4}$/.test(longDate), longDate)
        labels.push(data.opening, longDate)
        compare(review.game, expected)
        compare(review.gameDetailsLabel(), labels.join(" · "))

        var requestsBefore = historyRequests().length
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(returned.nextHistoryCursor, cursor)
        compare(returned.filterSummary(), "Rated · Rapid · Played Black")
        compare(historyRequests().length, requestsBefore)
        if (data.speed === "rapid") {
            compare(returned.games, [Object.assign({}, expected, {pgn_fallback: false}), peer])
        } else {
            compare(returned.games, [peer])
        }
    }

    function test_reviewUsesTheSideVerifiedByTheExactExport_data() {
        return [
            {tag: "new side with outcome", prior: null, result: "black", filter: "all", exact: true,
             outcome: {result: "win", termination: "Resignation"}, restored: true, label: "Win"},
            {tag: "side alone resolves a neutral result", prior: null, result: "white", filter: "black", exact: true,
             outcome: null, restored: true, label: "Loss"},
            {tag: "correction removes a mismatch from the filtered visit", prior: "white", result: "loss",
             filter: "white", exact: true, outcome: {result: "win", termination: "Resignation"},
             restored: false, label: "Win"},
            {tag: "correction invalidates prior seat metadata", prior: "white", result: "loss", filter: "all",
             exact: true, outcome: null, restored: true, label: "Unknown"},
            {tag: "unscoped reply cannot set the side", prior: "white", result: "loss", filter: "white",
             exact: false, outcome: null, restored: true, label: "Loss"}
        ]
    }

    function test_reviewUsesTheSideVerifiedByTheExactExport(data) {
        var history = screen.item
        if (data.filter !== "all") {
            history.openFilters()
            history.draftColor = data.filter
            history.applyFilters()
        }
        var selected = {game_id: "seat0001", your_color: data.prior, result: data.result, termination: "Resignation"}
        if (data.prior) Object.assign(selected, {opponent_name: "Stale seat", opponent_rating: 1500, rating_diff: -6})
        var peer = {game_id: "peer0001", your_color: data.filter, result: "draw"}
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: [selected, peer],
                        next_cursor: cursor})
        var card = archiveRows(history)[0]
        verify(card && waitForRendering(history))
        mouseClick(card, card.width / 2, card.height / 2)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, selected.game_id)
        var packet = {type: "GameMoves", request_id: request.request_id, moves: [], fens: [startFen],
                      your_color: "black", archive_outcome: data.outcome}
        if (data.exact) packet.game_id = selected.game_id
        endpoint.reply(packet)

        var review = screen.item
        var side = data.exact ? "black" : data.prior
        compare(review.game.your_color, side)
        compare(review.filesRanks().files[0], side === "black" ? "h" : "a")
        compare(findChild(review, "reviewResult").text, data.label)
        if (data.exact) {
            verify(findChild(review, "reviewOpponentName").text.indexOf("Side unavailable") < 0)
            verify(!findChild(review, "reviewRatingChange").visible)
        }
        review.manualFlip = true
        compare(review.filesRanks().files[0], side === "black" ? "a" : "h")

        var count = historyRequests().length
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(historyRequests().length, count)
        compare(returned.filterColor, data.filter)
        compare(returned.nextHistoryCursor, cursor)
        compare(returned.games.length, data.restored ? 2 : 1)
        compare(returned.games[returned.games.length - 1], peer)
        if (data.restored) {
            compare(returned.games[0].your_color, side)
            compare(findChild(archiveRows(returned)[0], "historyResult").text, data.label)
        }
    }

    function test_reviewAppliesVerifiedArchiveRatingMode_data() {
        return [
            {tag: "casual clears old rating", prior: true, exact: false, delta: 9,
             mode: false, change: null, filter: "all", restored: true},
            {tag: "casual correction excludes rated row", prior: true, exact: false,
             mode: false, change: null, filter: "rated", restored: false},
            {tag: "rated correction excludes casual row", prior: false, exact: true, delta: 0,
             mode: true, change: 0, filter: "casual", restored: false},
            {tag: "known casual suppresses legacy delta", prior: false, delta: 9,
             mode: false, change: null, filter: "all", restored: true},
            {tag: "rated correction discards contradictory earlier delta", prior: false, exact: true,
             mode: true, change: null, filter: "all", restored: true},
            {tag: "legacy mode keeps verified zero", prior: null, delta: 0,
             mode: null, change: 0, filter: "all", restored: true}
        ]
    }

    function test_reviewAppliesVerifiedArchiveRatingMode(data) {
        var history = screen.item
        if (data.filter !== "all") {
            history.openFilters()
            history.draftRated = data.filter
            history.applyFilters()
        }
        var game = {game_id: "rating01", result: "win", your_color: "white", rated: data.prior, rating_diff: 6}
        var peer = {game_id: "peer0001", result: "draw"}
        var cursor = {until_ms: 1765526400001}
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: [game, peer],
                        next_cursor: cursor})
        var card = archiveRows(history)[0]
        compare(findChild(card, "historyRatingChange").visible, data.prior !== false)
        history.selectGameForReview(game)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, game.game_id)
        endpoint.reply({type: "RatingDiff", game_id: game.game_id, rating_diff: 19})
        var packet = {type: "GameMoves", request_id: request.request_id, game_id: game.game_id,
                      moves: [], fens: [startFen], archive_rated: data.exact, rating_diff: data.delta}
        endpoint.reply(packet)
        var review = screen.item
        compare(review.game.rated, data.mode)
        compare(review.game.rating_diff, data.change)
        if (data.mode === false) {
            endpoint.reply({type: "RatingDiff", game_id: game.game_id, rating_diff: 22})
            compare(review.game.rating_diff, null)
        }
        compare(findChild(review, "reviewRatingChange").visible, data.change !== null)
        var count = historyRequests().length
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(returned.filterRated, data.filter)
        compare(returned.nextHistoryCursor, cursor)
        compare(historyRequests().length, count)
        compare(returned.games.length, data.restored ? 2 : 1)
        compare(returned.games[returned.games.length - 1], peer)
        if (data.restored) {
            compare(returned.games[0].rated, data.mode)
            compare(returned.games[0].rating_diff, data.change)
            compare(findChild(archiveRows(returned)[0], "historyRatingChange").visible, data.change !== null)
        }
    }

    function test_removingACorrectedSideKeepsTheRestoredArchivePage() {
        var requestId = openReviewFromPagedArchive(true, false)
        var requested = gameMoveRequests().slice(-1)[0].game_id
        var archive = screen.item
        verify(findChild(archive, "historyList").contentY > 0)
        var count = historyRequests().length
        endpoint.reply({type: "GameMoves", request_id: requestId, game_id: requested,
                        moves: [], fens: [startFen], your_color: "white"})
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(historyRequests().length, count)
        compare(returned.filterColor, "black")
        compare(returned.games.length, 29)
        verify(!returned.games.some(function(game) { return game.game_id === requested }))
        var pager = findChild(returned, "historyList")
        tryVerify(function() { return pager.contentY > 0 })
        verify(findChild(pager, "pageUpButton").enabled)
    }

    function test_backFromFinishedBoardReviewStartsAFreshArchive_data() {
        return [{tag: "same account", signOut: false}, {tag: "new account", signOut: true}]
    }

    function test_backFromFinishedBoardReviewStartsAFreshArchive(data) {
        replyWithMoves(openReviewFromPagedArchive(), "e4")
        if (data.signOut) {
            endpoint.reply({type: "AuthenticationRequired"})
            verify(String(screen.source).endsWith("LoginScreen.qml"))
            endpoint.reply({type: "TokenVerified", username: "other-account"})
        } else {
            app.navigateTo("HomeScreen.qml")
        }
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "finished",
                        moves: ["e4"], fens: [startFen, startFen], your_color: "black"})
        compare(screen.item.game.your_color, "black")
        compare(screen.item.filesRanks().files[0], "h")
        var leaves = endpoint.sentMessages.filter(function(message) {
            return message.type === "LeaveGame"
        })
        compare(leaves, [{type: "LeaveGame", game_id: "finished"}])

        var count = historyRequests().length
        findChild(app, "topBarBackButton").clicked()
        compare(historyRequests().length, count + 1)
        compare(screen.item.filterSummary(), "All games · All speeds · Both sides")
        compare(screen.item.games.length, 0)
        verify(screen.item.loading)
        compare(findChild(screen.item, "historyList").contentY, 0)
    }

    function test_finishedBoardReviewCanRetryInPlace_data() {
        return [{tag: "result dialog", fromActions: false, setup: undefined},
                {tag: "final board actions", fromActions: true, setup: undefined},
                {tag: "custom setup", fromActions: false, setup: true}]
    }

    function test_finishedBoardReviewCanRetryInPlace(data) {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "white", reason: "Checkmate", rating_diff: 5}
        if (data.setup) snapshot.review_requires_initial_fen = true
        endpoint.reply(snapshot)
        var board = screen.item
        var buttonName = "reviewFinishedGameButton"
        var loaderName = "gameOverLoader"
        if (data.fromActions) {
            board.showGameOverDialog = false
            board.showGameActions = true
            buttonName = "reviewFinishedActionButton"
            loaderName = "gameActionsLoader"
        }
        var dialog = findChild(board, loaderName)
        var reviewButton = findChild(dialog, buttonName)
        verify(reviewButton && reviewButton.visible)
        reviewButton.clicked()
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(first.type, "RequestGameMoves")
        compare(first.game_id, "finished")
        compare(first.requires_initial_fen, data.setup)
        verify(dialog.active)
        verify(!reviewButton.enabled)
        compare(reviewButton.text, "Opening game…")
        endpoint.reply({type: "GameMoves", game_id: "wrong123", request_id: first.request_id,
                        moves: ["d4"], fens: [startFen, startFen], rating_diff: 99})
        compare(screen.item, board)
        verify(dialog.active && !reviewButton.enabled)
        var failure = {type: "GameMovesFailed", request_id: first.request_id,
                       message: "Lichess returned a different game. Try again."}
        endpoint.reply(failure)

        verify(dialog.active)
        compare(board.statusText, "You won · Checkmate · +5 rating")
        var error = findChild(dialog, "finishedReviewError")
        verify(error && error.visible)
        compare(error.text, failure.message)
        verify(reviewButton.enabled)
        compare(reviewButton.text, "Retry review")
        reviewButton.clicked()
        var retry = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(retry.type, "RequestGameMoves")
        compare(retry.game_id, first.game_id)
        compare(retry.requires_initial_fen, data.setup)
        verify(retry.request_id > first.request_id)
        verify(!error.visible)
        endpoint.reply(failure)
        verify(!error.visible && !reviewButton.enabled)
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: retry.request_id,
                        moves: ["e4"], fens: [startFen, startFen]})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        compare(screen.item.game.rating_diff, 5)
    }

    function test_selectingAnotherBoardCancelsTheOldReview() {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var first = gameMoveRequests().slice(-1)[0]
        app.openGame("nextgame")
        verify(endpoint.sentMessages.some(function(message) {
            return message.type === "CancelGameReview" && message.request_id === first.request_id
        }))
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: first.request_id,
                        moves: [], fens: [startFen]})
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        endpoint.reply(boardState("nextgame"))
        compare(screen.item.gameId, "nextgame")
        verify(!screen.item.openingReview)
    }

    function test_dismissingFinishedReviewCancelsThePendingRequest_data() {
        return [{tag: "view final board", fromActions: false},
                {tag: "close game actions", fromActions: true}]
    }

    function test_dismissingFinishedReviewCancelsThePendingRequest(data) {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        var board = screen.item
        var reviewButtonName = "reviewFinishedGameButton"
        var dismissButtonName = "viewFinalBoardButton"
        if (data.fromActions) {
            board.showGameOverDialog = false
            board.showGameActions = true
            reviewButtonName = "reviewFinishedActionButton"
            dismissButtonName = "closeGameActionsButton"
        }
        findChild(board, reviewButtonName).clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")
        findChild(board, dismissButtonName).clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CancelGameReview", request_id: request.request_id})
        replyWithMoves(request.request_id, "e4")
        compare(screen.item, board)
        verify(!board.openingReview && !board.showGameOverDialog && !board.showGameActions)
        compare(board.statusText, "Draw")
    }

    function test_leavingHistoryCancelsThePendingFilter() {
        var request = screen.item.pendingHistoryRequest
        verify(request > 0)
        app.navigateTo("HomeScreen.qml")
        tryVerify(function() {
            return endpoint.sentMessages.some(function(message) {
                return message.type === "CancelGameHistory" && message.request_id === request
            })
        })
        app.navigateTo("GameHistoryScreen.qml")
        var current = screen.item.pendingHistoryRequest
        verify(current > request)
        endpoint.reply({type: "GameHistory", request_id: request, games: [{game_id: "old"}]})
        verify(screen.item.loading)
        endpoint.reply({type: "GameHistory", request_id: current, games: []})
        verify(!screen.item.loading)
    }

    function test_backCancelsAndReopeningSameGameUsesADifferentRequest() {
        var abandoned = choose("same")
        app.navigateTo("HomeScreen.qml")
        var cancellations = endpoint.sentMessages.filter(function(message) {
            return message.type === "CancelGameReview"
        })
        compare(cancellations, [{type: "CancelGameReview", request_id: abandoned}])
        replyWithMoves(abandoned, "d4")
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        app.navigateTo("GameHistoryScreen.qml")
        var current = choose("same")
        verify(abandoned !== current)
        endpoint.reply({type: "GameMovesFailed", request_id: abandoned, message: "old error"})
        compare(screen.item.errorMessage, "")

        endpoint.reply({type: "GameMovesFailed", request_id: current, message: "Game unavailable"})
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        compare(screen.item.errorMessage, "Game unavailable")
        verify(!screen.item.openingReview)
    }

    function test_terminalNoticeCannotNavAwayFromHistory() {
        endpoint.finishGame("other", "draw", "Draw")
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
    }

    function test_reviewErrorWrapsAnUnbrokenDiagnostic() {
        width = 620
        var requestId = choose("review-failure")
        var diagnostic = "Lichess could not load this game. " + "GameExportTemporarilyUnavailable_".repeat(6)
        endpoint.reply({type: "GameMovesFailed", request_id: requestId, message: diagnostic})
        var notice = findChild(screen.item, "historyErrorNotice")
        verify(notice.visible)
        compare(notice.text, diagnostic)
        verify(notice.lineCount > 1)
        verify(!notice.truncated)
        verify(notice.contentWidth <= notice.width)
        verify(choose("review-failure") > requestId)
    }

    function test_customReviewStartsFromTheExportedPosition() {
        endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest,
                        games: [{game_id: "custom-start", variant: "fromPosition",
                                 review_supported: true, rated: false, speed: "rapid"}]})
        var card = findChild(screen.item, "historyGameRow")
        verify(card && waitForRendering(card))
        mouseClick(card, card.width / 2, card.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")
        compare(request.game_id, "custom-start")
        var base = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
        var afterBlack = "4k3/8/8/4p3/8/8/P7/4K3 w - - 0 18"
        var afterWhite = "4k3/8/8/4p3/P7/8/8/4K3 b - - 0 18"
        endpoint.reply({type: "GameMoves", request_id: request.request_id,
                        moves: ["e5", "a4"], fens: [base, afterBlack, afterWhite]})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        compare(screen.item.gameDetailsLabel(), "Casual · Rapid · From Position")
        compare(screen.item.fens[0], base)
        var rows = screen.item.moveRows()
        compare(rows[0].number, 17)
        compare(rows[0].black.san, "e5")
        compare(rows[1].number, 18)
        compare(rows[1].white.san, "a4")
        screen.item.goNext()
        compare(screen.item.fens[screen.item.currentIndex], afterBlack)
    }

    function test_exploreResetRejectsALateMoveFromTheSamePosition() {
        var reviewId = choose("explore-game")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen]})
        var review = screen.item
        var legal = [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}]
        review.beginExploration()
        var initial = review.pendingAnalysisRequestId
        endpoint.reply({type: "AnalysisPosition", request_id: initial, requested_fen: startFen,
                        fen: startFen, legal_moves: legal})
        verify(review.requestExplorationMove("e2", "e4"))
        var delayedMove = review.pendingAnalysisRequestId
        verify(!review.requestExplorationMove("d2", "d4"))

        review.rebaseExploration()
        var reset = review.pendingAnalysisRequestId
        verify(reset !== delayedMove)
        endpoint.reply({type: "AnalysisMove", request_id: delayedMove, from_fen: startFen,
                        fen: "stale position", san: "e4"})
        compare(review.exploreFen, startFen)
        compare(review.variationMoves.length, 0)
        compare(review.pendingAnalysisRequestId, reset)

        endpoint.reply({type: "AnalysisPosition", request_id: reset, requested_fen: startFen,
                        fen: startFen, legal_moves: legal})
        verify(review.requestExplorationMove("d2", "d4"))
        var currentMove = review.pendingAnalysisRequestId
        endpoint.reply({type: "AnalysisFailed", request_id: delayedMove, message: "old failure"})
        compare(review.pendingAnalysisRequestId, currentMove)
        endpoint.reply({type: "AnalysisFailed", request_id: currentMove, message: "Retry this move"})
        compare(review.pendingAnalysisRequestId, 0)
        compare(review.exploreStatus, "Retry this move")
        verify(review.requestExplorationMove("d2", "d4"))
    }

    function test_explorePreservesSiblingLinesAndReopensTheSavedTree() {
        var reviewId = choose("saved-branches")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        var review = screen.item
        var explore = findChild(review, "beginExplorationButton")
        compare(endpoint.sentMessages.slice(-1)[0], {type: "RequestReviewVariations", review_id: reviewId})
        verify(!explore.enabled)
        endpoint.reply({type: "ReviewVariations", review_id: reviewId + 1, variations: {positions: []}})
        verify(!explore.enabled)
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: []}})
        verify(explore.enabled)
        explore.clicked()

        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var d4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
        var firstMoves = [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}]
        function position(fen, legal) {
            endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                            requested_fen: fen, fen: fen, legal_moves: legal})
        }
        function move(from, to, san, fen, legal) {
            verify(review.requestExplorationMove(from, to))
            endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                            from_fen: review.exploreFen, san: san, fen: fen, legal_moves: legal})
            var saved = endpoint.sentMessages.slice(-1)[0]
            compare(saved.type, "SaveReviewVariations")
            return saved
        }
        position(startFen, firstMoves)
        var first = move("e2", "e4", "e4", e4, [{from: "e7", to: "e5"}])
        move("e7", "e5", "e5", e5, [])
        var previous = findChild(review, "previousVariationPositionButton")
        previous.clicked()
        compare(review.variationMoves, ["e4"])
        previous.clicked()
        position(startFen, firstMoves)
        var fork = move("d2", "d4", "d4", d4, [])
        var snapshot = {positions: [{ply: 0, fen: startFen, nodes: [
            {parent: null, san: "e4", fen: e4},
            {parent: 0, san: "e5", fen: e5},
            {parent: null, san: "d4", fen: d4}
        ]}]}
        compare(fork.variations, snapshot)
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: reviewId,
                        request_id: fork.request_id, message: "Could not save variations."})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: first.request_id})
        compare(review.variationSaveError, "Could not save variations.")

        var lines = findChild(review, "showVariationsButton")
        verify(waitForRendering(lines))
        mouseClick(lines, lines.width / 2, lines.height / 2)
        var dialog = findChild(review, "variationDialog")
        verify(dialog.visible)
        var retry = findChild(dialog, "retrySavingVariationsButton")
        verify(retry.visible && retry.enabled)
        retry.clicked()
        var retried = endpoint.sentMessages.slice(-1)[0]
        compare(retried.variations, snapshot)
        verify(retried.request_id > fork.request_id)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: retried.request_id})
        compare(review.variationSaveError, "")
        var originalLine = findChild(dialog, "variationLine-1")
        compare(originalLine.title, "1. e4 e5")
        compare(findChild(dialog, "variationLine-2").title, "1. d4")
        verify(waitForRendering(originalLine))
        mouseClick(originalLine, originalLine.width / 2, originalLine.height / 2)
        verify(!dialog.visible)
        compare(review.currentFen(), e5)
        compare(review.variationMoves, ["e4", "e5"])
        compare(endpoint.sentMessages.slice(-1)[0].fen, e5)

        review.stopExploration()
        review.beginExploration()
        position(startFen, firstMoves)
        compare(review.currentFen(), startFen)
        lines.clicked()
        compare(findChild(dialog, "variationLine-1").title, "1. e4 e5")
        compare(findChild(dialog, "variationLine-2").title, "1. d4")

        var back = findChild(app, "topBarBackButton")
        back.clicked()
        reviewId = choose("saved-branches")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        review = screen.item
        compare(endpoint.sentMessages.slice(-1)[0], {type: "RequestReviewVariations", review_id: reviewId})
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: snapshot})
        review.beginExploration()
        position(startFen, firstMoves)
        findChild(review, "showVariationsButton").clicked()
        var secondLine = findChild(review, "variationLine-2")
        compare(secondLine.title, "1. d4")
        secondLine.clicked()
        compare(review.variationMoves, ["d4"])
        compare(review.currentFen(), d4)
    }

    // Saved lines Review cannot read leave new lines in the app's drafts,
    // and the note says how long they are kept.
    function test_unreadableSavedLinesSayNewLinesAreKeptUntilSignOut() {
        var reviewId = choose("kept-drafts")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        var review = screen.item
        verify(typeof review.rememberVariationDraft === "function")
        endpoint.reply({type: "ReviewVariationsLoadFailed", review_id: reviewId,
                        message: "Could not load saved variations."})
        compare(review.variationStorageError,
                "Could not load saved variations. New lines are kept until you close the app or sign out.")
        review.beginExploration()
        var status = findChild(review, "reviewVariationStorageStatus")
        verify(status.visible)
        compare(status.text, review.variationStorageError)
    }

    function test_exploreRecoversSavedLinesWithoutLosingLocalMoves() {
        var reviewId = choose("recover-branches")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        var review = screen.item
        var failure = {type: "ReviewVariationsLoadFailed", review_id: reviewId,
                       message: "Could not load saved variations."}
        endpoint.reply(failure)
        review.beginExploration()

        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var c5 = "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var d4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen, legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.requestExplorationMove("e2", "e4"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: startFen, san: "e4", fen: e4, legal_moves: [{from: "c7", to: "c5"}]})
        verify(review.requestExplorationMove("c7", "c5"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: e4, san: "c5", fen: c5, legal_moves: []})
        compare(review.variationMoves, ["e4", "c5"])
        compare(endpoint.sentMessages.slice(-1)[0].type, "MakeAnalysisMove")

        findChild(review, "showVariationsButton").clicked()
        var dialog = findChild(review, "variationDialog")
        var retry = findChild(dialog, "retryLoadingVariationsButton")
        verify(retry && retry.visible && retry.enabled, "failed loading should offer a retry")
        verify(waitForRendering(retry))
        mouseClick(retry, retry.width / 2, retry.height / 2)
        compare(endpoint.sentMessages.slice(-1)[0], {type: "RequestReviewVariations", review_id: reviewId})
        verify(!retry.enabled)
        endpoint.reply(failure)
        verify(retry.visible && retry.enabled)
        compare(review.variationMoves, ["e4", "c5"])
        retry.clicked()

        endpoint.reply({type: "ReviewVariations", review_id: reviewId + 1, variations: {positions: []}})
        verify(!retry.enabled)
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: [
            {ply: 0, fen: startFen, nodes: [
                {parent: null, san: "d4", fen: d4},
                {parent: null, san: "e4", fen: e4},
                {parent: 1, san: "e5", fen: e5}
            ]},
            {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}]}
        ]}})
        verify(!retry.visible)
        compare(review.variationLoadError, "")
        compare(review.currentFen(), c5)
        compare(review.variationMoves, ["e4", "c5"])
        var saved = endpoint.sentMessages.slice(-1)[0]
        compare(saved.type, "SaveReviewVariations")
        compare(saved.review_id, reviewId)
        compare(saved.variations, {positions: [
            {ply: 0, fen: startFen, nodes: [
                {parent: null, san: "e4", fen: e4},
                {parent: 0, san: "c5", fen: c5},
                {parent: null, san: "d4", fen: d4},
                {parent: 0, san: "e5", fen: e5}
            ]},
            {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}]}
        ]})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: saved.request_id})
        var recovered = findChild(dialog, "variationLine-3")
        compare(recovered.title, "1. e4 e5")
        recovered.clicked()
        compare(review.variationMoves, ["e4", "e5"])
        compare(review.currentFen(), e5)
    }

    function test_openingExplorerShowsMovesWithoutACompleteLabel_data() {
        return [{tag: "no label", opening: null, label: ""},
                {tag: "literal name without ECO", opening: {name: "<b>Slav Defense</b>", eco: null},
                 label: "<b>Slav Defense</b>"}]
    }

    function test_openingExplorerShowsMovesWithoutACompleteLabel(data) {
        var reviewId = choose("opening1")
        replyWithMoves(reviewId, "e4")
        var review = screen.item
        findChild(review, "openOpeningExplorerButton").clicked()
        var request = endpoint.sentMessages.slice(-1)[0]
        compare(request.type, "RequestOpeningExplorer")
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: reviewId,
                        database: request.database, fen: request.fen,
                        data: {white: 5, draws: 2, black: 3, opening: data.opening, moves: [
                            {uci: "e7e5", san: "e5", white: 4, draws: 2, black: 2}
                        ]}})
        var dialog = findChild(review, "openingExplorerDialog")
        var name = findChild(dialog, "openingName")
        compare(name.text, data.label)
        compare(name.textFormat, Text.PlainText)
        compare(name.visible, data.label.length > 0)
        compare(findChild(dialog, "openingExplorerStatus").text, "10 games")
        compare(findChild(dialog, "openingMove-e7e5").title, "e5")
        verify(!findChild(dialog, "openingExplorerRetry").visible)
    }

    // Lichess's explorer keeps Chess960 games apart and Masters has none
    // (lila offers it for Standard only): a Chess960 review asks Lichess's
    // own games and offers no Masters, whether History or the archive named
    // the variant. Other reviews keep the choice made for them.
    function test_aChess960ReviewReadsLichessGames_data() {
        return [
            {tag: "named by History", summary: "chess960", lichess: true},
            {tag: "named by the archive", details: "chess960", lichess: true},
            {tag: "a standard game", summary: "standard"},
            {tag: "a From Position game", details: "fromPosition"}
        ]
    }

    function test_aChess960ReviewReadsLichessGames(row) {
        var summary = {game_id: "variant-review", opponent_name: "Opponent"}
        if (row.summary) summary.variant = row.summary
        screen.item.selectGameForReview(summary)
        var reviewId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        var moves = {type: "GameMoves", request_id: reviewId, game_id: "variant-review",
                     moves: ["e4"], fens: [startFen, startFen]}
        if (row.details) moves.archive_details = {variant: row.details}
        endpoint.reply(moves)
        var review = screen.item
        findChild(review, "openOpeningExplorerButton").clicked()
        var request = endpoint.sentMessages.slice(-1)[0]
        compare(request.type, "RequestOpeningExplorer")
        compare(request.database, row.lichess ? "lichess" : "masters")
        var dialog = findChild(review, "openingExplorerDialog")
        compare(findChild(dialog, "openingDatabaseSelector").visible, !row.lichess)
        compare(findChild(dialog, "openingDatabaseNote").visible, row.lichess === true)
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 6, draws: 2, black: 2, moves: [
                            {uci: "e7e5", san: "e5", white: 6, draws: 2, black: 2}]}})
        compare(findChild(dialog, "openingExplorerStatus").text, "10 games")
        compare(review.openingDatabase, "masters", "the choice for other reviews is kept")
    }

    function test_openingExplorerCooldownSurvivesAnotherReview_data() {
        return [
            {tag: "rate limit", message: "Lichess limited opening statistics requests."},
            {tag: "maintenance", message: "Lichess opening statistics are temporarily unavailable."}
        ]
    }

    function test_openingExplorerCooldownSurvivesAnotherReview(data) {
        var reviewId = choose("limited-opening")
        replyWithMoves(reviewId, "e4")
        var review = screen.item
        findChild(review, "openOpeningExplorerButton").clicked()
        var request = endpoint.sentMessages.slice(-1)[0]
        compare(request.type, "RequestOpeningExplorer")
        var before = Date.now()
        var delay = 5000000000
        endpoint.reply({type: "OpeningExplorerFailed", request_id: request.request_id,
                        review_id: request.review_id, database: request.database, fen: request.fen,
                        message: data.message, retry_after_ms: delay})
        var deadline = app.openingExplorerRetryAt
        verify(deadline >= before + delay && deadline <= Date.now() + delay)
        findChild(app, "topBarBackButton").clicked()
        reviewId = choose("new-opening")
        replyWithMoves(reviewId, "d4")
        review = screen.item
        var count = endpoint.sentMessages.length
        findChild(review, "openOpeningExplorerButton").clicked()
        compare(endpoint.sentMessages.length, count, "another review should keep waiting")

        var dialog = findChild(review, "openingExplorerDialog")
        var retry = findChild(dialog, "openingExplorerRetry")
        verify(dialog.visible && retry.visible && !retry.enabled)
        compare(findChild(dialog, "openingExplorerStatus").text, data.message)
        // This review asked for nothing yet: the wait names the statistics.
        compare(retry.text, "Statistics available shortly")
        verify(review.canRequestCloudEvaluation)
        findChild(dialog, "openingDatabaseSelector").selected("lichess")
        compare(endpoint.sentMessages.length, count)
        review.requestCloudEvaluation()
        compare(endpoint.sentMessages.slice(-1)[0].type, "RequestCloudEvaluation")
        endpoint.reply({type: "OpeningExplorerFailed", request_id: request.request_id,
                        review_id: request.review_id, database: request.database, fen: request.fen,
                        message: "Old reply.", retry_after_ms: 1})
        compare(app.openingExplorerRetryAt, deadline)
        compare(findChild(dialog, "openingExplorerStatus").text, data.message)

        app.openingExplorerRetryAt = Date.now() + 50
        tryCompare(retry, "enabled", true)
        compare(retry.text, "Load statistics")
        retry.clicked()
        var resumed = endpoint.sentMessages.slice(-1)[0]
        compare(resumed.type, "RequestOpeningExplorer")
        compare(resumed.review_id, reviewId)
        compare(resumed.database, "lichess")
    }

    function test_reviewLookupWaitsRestoreBeforeAuthentication_data() {
        return [
            {tag: "cloud first", cloudFirst: true,
             cloud: "Lichess cloud evaluations are temporarily unavailable.",
             opening: "Lichess limited opening statistics requests."},
            {tag: "explorer first", cloudFirst: false,
             cloud: "Lichess is limiting cloud evaluations.",
             opening: "Lichess opening statistics are temporarily unavailable."}
        ]
    }

    function test_reviewLookupWaitsRestoreBeforeAuthentication(data) {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "CloudEvaluationCooldown", retry_after_ms: 5000000000, message: data.cloud})
        endpoint.reply({type: "OpeningExplorerCooldown", retry_after_ms: 5000001000, message: data.opening})
        verify(!app.hasToken)
        var cloudDeadline = app.cloudEvaluationRetryAt
        var openingDeadline = app.openingExplorerRetryAt
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.openGameReview("archive1", {game_id: "archive1"})
        var reviewId = endpoint.sentMessages.slice(-1)[0].request_id
        replyWithMoves(reviewId, "e4")
        var review = screen.item
        review.showReviewOptions = true
        var cloudButton = findChild(review, "requestCloudEvaluationButton")
        verify(cloudButton.visible && !cloudButton.enabled)
        compare(review.cloudEvaluationLabel(), data.cloud)
        var count = endpoint.sentMessages.length
        review.requestCloudEvaluation()
        findChild(review, "openOpeningExplorerButton").clicked()
        var dialog = findChild(review, "openingExplorerDialog")
        var retry = findChild(dialog, "openingExplorerRetry")
        verify(dialog.visible && retry.visible && !retry.enabled)
        compare(findChild(dialog, "openingExplorerStatus").text, data.opening)
        compare(endpoint.sentMessages.length, count)

        endpoint.reply({type: "CloudEvaluationCooldown", retry_after_ms: 10, message: "Old Cloud wait"})
        endpoint.reply({type: "OpeningExplorerCooldown", retry_after_ms: 10, message: "Old Explorer wait"})
        compare(app.cloudEvaluationRetryAt, cloudDeadline)
        compare(app.openingExplorerRetryAt, openingDeadline)
        compare(review.cloudEvaluationLabel(), data.cloud)
        compare(findChild(dialog, "openingExplorerStatus").text, data.opening)

        if (data.cloudFirst) {
            app.cloudEvaluationRetryAt = Date.now() + 50
            tryCompare(review, "canRequestCloudEvaluation", true)
            verify(!retry.enabled)
            compare(endpoint.sentMessages.length, count)
            review.requestCloudEvaluation()
        } else {
            app.openingExplorerRetryAt = Date.now() + 50
            tryCompare(retry, "enabled", true)
            verify(!review.canRequestCloudEvaluation)
            compare(endpoint.sentMessages.length, count)
            retry.clicked()
        }
        var resumed = endpoint.sentMessages.slice(-1)[0]
        compare(endpoint.sentMessages.length, count + 1)
        compare(resumed.type, data.cloudFirst ? "RequestCloudEvaluation" : "RequestOpeningExplorer")
        compare(resumed.review_id, reviewId)
        compare(resumed.fen, startFen)
    }

    function test_openingExplorerLoadsOnDemandAndTriesAContinuation() {
        var reviewId = choose("openings")
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: ["e4"], fens: [startFen, e4]})
        var review = screen.item
        function requests() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "RequestOpeningExplorer" })
        }
        function openingReply(request, type, fields) {
            endpoint.reply(Object.assign({type: type, request_id: request.request_id, review_id: request.review_id,
                                          database: request.database, fen: request.fen}, fields))
        }
        review.goNext()
        compare(requests().length, 0)
        review.showReviewOptions = true
        var open = findChild(review, "openOpeningExplorerButton")
        verify(open && waitForRendering(open))
        mouseClick(open, open.width / 2, open.height / 2)
        var dialog = findChild(review, "openingExplorerDialog")
        var selector = findChild(dialog, "openingDatabaseSelector")
        var status = findChild(dialog, "openingExplorerStatus")
        verify(dialog.visible)
        compare(status.text, "Loading opening statistics…")
        var first = requests()[0]
        compare(first, {type: "RequestOpeningExplorer", request_id: first.request_id, review_id: reviewId,
                        database: "masters", fen: e4, root_fen: startFen, played_san: ["e4"]})

        selector.selected("lichess")
        var rated = requests()[1]
        compare(rated.database, "lichess")
        var data = {white: 5, draws: 2, black: 3, opening: {eco: "B00", name: "King's Pawn Game"},
                    moves: [{uci: "e7e5", san: "e5", white: 4, draws: 2, black: 2}]}
        openingReply(first, "OpeningExplorer", {data: data})
        compare(status.text, "Loading opening statistics…")
        openingReply(rated, "OpeningExplorerFailed",
                     {message: "Lichess limited opening statistics requests.", retry_after_ms: 400})
        var retry = findChild(dialog, "openingExplorerRetry")
        verify(retry.visible && !retry.enabled)
        compare(retry.text, "Retry available shortly")
        selector.selected("masters")
        compare(requests().length, 2)
        selector.selected("lichess")
        compare(requests().length, 2)
        tryCompare(retry, "enabled", true)
        compare(requests().length, 2)
        retry.clicked()
        compare(requests().length, 3)
        var retried = requests()[2]
        compare(retried.database, "lichess")
        openingReply(retried, "OpeningExplorer", {data: data})
        compare(findChild(dialog, "openingName").text, "B00 · King's Pawn Game")
        compare(status.text, "10 games")
        var move = findChild(dialog, "openingMove-e7e5")
        compare(move.subtitle, "8 games\n50% White · 25% Draw · 25% Black")
        compare(findChild(move, "openingMoveGames").text, "8")
        compare(move.shares, [50, 25, 25])
        verify(!findChild(move, "openingMoveGames").truncated)

        findChild(dialog, "closeOpeningExplorerButton").clicked()
        open.clicked()
        compare(requests().length, 3)
        verify(dialog.visible)
        verify(waitForRendering(move))
        mouseClick(move, move.width / 2, move.height / 2)
        verify(!dialog.visible && review.exploreMode)
        var position = endpoint.sentMessages.slice(-1)[0]
        compare(position.type, "RequestAnalysisPosition")
        compare(position.fen, e4)
        endpoint.reply({type: "AnalysisPosition", request_id: position.request_id,
                        requested_fen: e4, fen: e4, legal_moves: [{from: "e7", to: "e5"}]})
        var continuation = endpoint.sentMessages.slice(-1)[0]
        compare(continuation, {type: "MakeAnalysisMove", request_id: continuation.request_id,
                               fen: e4, from: "e7", to: "e5", promotion: null})
        endpoint.reply({type: "AnalysisMove", request_id: continuation.request_id,
                        from_fen: e4, fen: e5, san: "e5", legal_moves: []})
        compare(review.variationMoves, ["e5"])
        compare(review.currentFen(), e5)
        compare(requests().length, 3)

        open.clicked()
        var next = requests()[3]
        compare(next.played_san, ["e4", "e5"])
        compare(next.fen, e5)
        findChild(app, "topBarBackButton").clicked()
        tryVerify(function() {
            return endpoint.sentMessages.some(function(message) {
                return message.type === "CancelGameReview" && message.request_id === reviewId
            })
        })
    }

    function test_cancelExplorePromotionKeepsTheVariation() {
        var reviewId = choose("promotion-game")
        var fen = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [fen]})
        var review = screen.item
        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: fen, fen: fen, legal_moves: [
                            {from: "a7", to: "a8", promotion: "n"},
                            {from: "a7", to: "a8", promotion: "q"}
                        ]})
        review.onExplorationGesture("a7", "a8")
        var cancel = findChild(review, "promotionCancelButton")
        verify(cancel && waitForRendering(cancel))
        var before = endpoint.sentMessages.length
        mouseClick(cancel, cancel.width / 2, cancel.height / 2)
        verify(!cancel.visible)
        compare(review.pendingPromotion, null)
        compare(review.pendingAnalysisRequestId, 0)
        compare(review.exploreFen, fen)
        compare(review.variationFens, [fen])
        compare(review.variationMoves, [])
        compare(endpoint.sentMessages.length, before)

        review.onExplorationGesture("a7", "a8")
        verify(cancel.visible)
        findChild(review, "promotionDialog").chosen("n")
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeAnalysisMove")
        compare(move.fen, fen)
        compare(move.promotion, "n")
        endpoint.reply({type: "AnalysisMove", request_id: move.request_id, from_fen: fen,
                        fen: "N6k/8/8/8/8/8/8/4K3 b - - 0 1", san: "a8=N"})
        compare(review.variationMoves, ["a8=N"])
    }

    function test_leavingReviewCancelsCloudEvaluationForThatReview() {
        var reviewId = choose("cloud-game")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen]})
        screen.item.requestCloudEvaluation()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.review_id, reviewId)
        app.navigateTo("HomeScreen.qml")
        tryVerify(function() {
            return endpoint.sentMessages.some(function(message) {
                return message.type === "CancelGameReview" && message.request_id === reviewId
            })
        })
    }

    function test_reviewSessionClosesAfterSubmittedSaves_data() {
        return [{tag: "Back", exit: "back"}, {tag: "navigate away", exit: "home"},
                {tag: "account expires", exit: "expired"}]
    }

    function test_reviewSessionClosesAfterSubmittedSaves(data) {
        var reviewId = choose("saved-branches")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        var review = screen.item
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: []}})
        review.saveVariations()
        var save = endpoint.sentMessages.slice(-1)[0]
        compare(save.type, "SaveReviewVariations")
        compare(save.review_id, reviewId)
        var afterSave = endpoint.sentMessages.length
        if (data.exit === "back") findChild(app, "topBarBackButton").clicked()
        else if (data.exit === "home") app.navigateTo("HomeScreen.qml")
        else endpoint.reply({type: "TokenInvalid", reason: "Session expired"})

        function closes() {
            return endpoint.sentMessages.slice(afterSave).filter(function(message) {
                return message.type === "CancelGameReview"
            })
        }
        tryVerify(function() { return closes().length === 1 })
        compare(closes()[0], {type: "CancelGameReview", request_id: reviewId})
        if (data.exit === "expired") {
            verify(String(screen.source).endsWith("LoginScreen.qml"))
            return
        }
        verify(String(screen.source).endsWith(data.exit === "back" ? "GameHistoryScreen.qml" : "HomeScreen.qml"))
        app.navigateTo("GameHistoryScreen.qml")
        app.openGameReview("newgame1", null)
        var newer = gameMoveRequests().slice(-1)[0]
        verify(newer.request_id > reviewId)
        endpoint.reply({type: "GameMoves", game_id: "newgame1", request_id: newer.request_id,
                        moves: [], fens: [startFen], variation_storage: true})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: save.request_id})
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: []}})
        compare(screen.item.reviewRequestId, newer.request_id)
        compare(screen.item.variationStoreState, "loading")
        compare(closes().length, 1)
    }

    // Nothing probes connectivity once signed in. A reply only Lichess could
    // have sent shows it is reachable again, on whichever screen it lands.
    function test_aSuccessfulReplyOffHomeBringsTheBarBackOnline_data() {
        return [{tag: "history page"}, {tag: "seek posted"}]
    }

    function test_aSuccessfulReplyOffHomeBringsTheBarBackOnline(data) {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: false,
                        message: "Wi-Fi is disconnected. Check your connection and retry."})
        compare(app.connectivityLabel(false), "Offline — Wi-Fi disconnected")
        if (data.tag === "history page") {
            app.navigateTo("GameHistoryScreen.qml")
            var history = screen.item
            endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest,
                            games: [{game_id: "done0001", opponent_name: "Owl"}]})
            compare(history.games.length, 1)
        } else {
            app.navigateTo("SeekScreen.qml")
            var seek = screen.item
            verify(waitForRendering(seek))
            seek.selectMode("seek")
            findChild(seek, "findOpponentButton").clicked()
            var create = endpoint.sentMessages.filter(function(m) { return m.type === "CreateSeek" }).slice(-1)[0]
            endpoint.reply({type: "SeekCreated", request_id: create.request_id})
            verify(seek.waiting)
        }
        compare(app.connectivityLabel(false), "Online")
        compare(app.connectionMessage, "")
    }

    // Answering an invitation or withdrawing a sent challenge reached
    // Lichess too, even when its answer is that the challenge is gone.
    function test_aChallengeAnswerBringsTheBarBackOnline_data() {
        return [{tag: "declined", action: "decline", id: "invite01", reply: "ChallengeDeclined"},
                {tag: "withdrawn", action: "withdraw", id: "sent0001", reply: "ChallengeCancelled"}]
    }

    function test_aChallengeAnswerBringsTheBarBackOnline(data) {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: true,
                        message: "Can't reach Lichess. Check your connection and retry."})
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Owl"}],
                        outgoing: [{id: "sent0001", opponent: "Owl", time_control: "correspondence", days_per_turn: 2}]})
        compare(app.connectivityLabel(false), "Offline — Lichess unreachable")
        verify(app.respondToChallenge(data.action, data.id))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.id, data.id)
        endpoint.reply({type: data.reply, challenge_id: data.id, request_id: request.request_id})
        compare(app.pendingInvitation, null)
        compare(app.connectivityLabel(false), "Online")
        compare(app.connectionMessage, "")
    }

    // A cached replay is not an answer from Lichess.
    function test_aCachedReplayLeavesTheBarOffline() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: true,
                        message: "Can't reach Lichess. Check your connection and retry."})
        endpoint.reply({type: "PendingChallenges", challenges: []})
        endpoint.reply({type: "HomeRatingsCached", ratings: [], age_ms: 1000})
        compare(app.connectivityLabel(false), "Offline — Lichess unreachable")
    }

    // The board's "Reconnecting…" and the bar agree; a stream frame or a
    // rate-limit wait does not read as a lost connection.
    function test_aDroppedGameStreamShowsConnectingInTheBar() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "active", is_my_turn: true}]})
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.from_game_stream = true
        endpoint.reply(snapshot)
        compare(app.connectivityLabel(false), "Online")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "active", retry_after_ms: 30000,
                        wait_reason: "rate_limited"})
        compare(app.connectivityLabel(false), "Online")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "other"})
        compare(app.connectivityLabel(false), "Online")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "active"})
        compare(app.connectivityLabel(false), "Connecting…")
        endpoint.reply(snapshot)
        compare(app.connectivityLabel(false), "Online")
        // A wait of 0 ms is no wait.
        endpoint.reply({type: "GameStreamReconnecting", game_id: "active", retry_after_ms: 0})
        compare(app.connectivityLabel(false), "Connecting…")
        compare(screen.item.topStatusText(), "Reconnecting…")
        endpoint.reply(snapshot)
        compare(app.connectivityLabel(false), "Online")
        // The backend rounds a wait up to whole milliseconds: 1 ms is a wait.
        endpoint.reply({type: "GameStreamReconnecting", game_id: "active", retry_after_ms: 1})
        compare(app.connectivityLabel(false), "Online")
        compare(screen.item.topStatusText(), "Lichess is limiting game updates")
        endpoint.reply(snapshot)
    }

    // The bar draws the same "connecting" ring the board's "Reconnecting…"
    // implies. Other Lichess replies do not bring Online back while the
    // board's own stream is down; once that board is left, they may.
    function test_aDroppedStreamDrawsTheRingUntilItsOwnFrame() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "active", is_my_turn: true}]})
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.from_game_stream = true
        endpoint.reply(snapshot)
        var dot = findChild(app, "topBarStatusDot")
        compare(dot.color.a, 1, "the filled dot reads Online")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "active"})
        compare(app.connectivityLabel(false), "Connecting…")
        compare(dot.color.a, 0, "a hollow ring reads Connecting")
        endpoint.reply({type: "GameHistory", request_id: 999, games: []})
        compare(app.connectivityLabel(false), "Connecting…", "another reply is not the board's stream")
        endpoint.reply(snapshot)
        compare(app.connectivityLabel(false), "Online")
        compare(dot.color.a, 1)

        endpoint.reply({type: "GameStreamReconnecting", game_id: "active"})
        app.navigateTo("GameHistoryScreen.qml")
        var history = endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestGameHistory"
        }).pop()
        endpoint.reply({type: "GameHistory", request_id: history.request_id, games: []})
        compare(app.connectivityLabel(false), "Online", "with the board gone, History's reply settles it")
    }

    // Home's games read decides the bar after sign-in, but a read put off by
    // a wait answers nothing, so another Lichess reply settles it instead.
    function test_aHomeReadPutOffByAWaitLeavesTheBarToOtherReplies() {
        compare(app.connectivityLabel(false), "Connecting…")
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeLoadFailed", request_id: request, retry_after_ms: 60000,
                        message: "Lichess is limiting requests."})
        compare(app.connectivityLabel(false), "Connecting…")
        app.navigateTo("GameHistoryScreen.qml")
        var history = endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestGameHistory"
        }).pop()
        endpoint.reply({type: "GameHistoryCached", request_id: history.request_id, games: [], age_ms: 0})
        compare(app.connectivityLabel(false), "Connecting…", "a cached replay proves nothing")
        endpoint.reply({type: "GameHistory", request_id: history.request_id, games: []})
        compare(app.connectivityLabel(false), "Online")
        compare(findChild(app, "topBarStatusDot").color.a, 1)
    }

    function ratingsReads() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "RequestHomeRatings" })
    }

    // A rated finish changes the rating New game shows and seeks around, and
    // the result card goes there without passing Home: the ratings are read
    // again once per game, and on Home only by Home itself.
    function test_aRatedFinishReadsTheRatingsAgain() {
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "rated1", is_my_turn: true}, {game_id: "rated2", is_my_turn: true}]})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1500}]})
        app.openGame("rated1")
        endpoint.reply(boardState("rated1"))
        var before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "rated1", rated: true})
        compare(ratingsReads().length, before + 1, "the finish reads them")
        endpoint.reply({type: "RatingDiff", game_id: "rated1", rating_diff: 40})
        compare(ratingsReads().length, before + 1, "one read for the game, not one per message")
        endpoint.reply({type: "HomeRatings", request_id: ratingsReads().pop().request_id,
                        ratings: [{speed: "rapid", rating: 1540}]})
        compare(app.speedRatings, [{speed: "rapid", rating: 1540}])
        app.navigateTo("SeekScreen.qml")
        compare(screen.item.speedRatingText, "Your Rapid rating: 1540")

        // A casual or aborted game changes nothing; a finish that does not
        // say leaves it to the rating change.
        before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "casual", rated: false})
        endpoint.reply({type: "GameFinished", game_id: "aborted", rated: true, aborted: true})
        endpoint.reply({type: "GameFinished", game_id: "late"})
        compare(ratingsReads().length, before)
        endpoint.reply({type: "RatingDiff", game_id: "late", rating_diff: 6})
        compare(ratingsReads().length, before + 1, "a rating change alone reads them too")

        // On Home, Home reads them again itself, once.
        app.navigateTo("HomeScreen.qml")
        request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "rated2", is_my_turn: true}]})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1540}]})
        before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "rated2", rated: true})
        endpoint.reply({type: "RatingDiff", game_id: "rated2", rating_diff: -8})
        compare(ratingsReads().length, before)
        tryVerify(function() { return ratingsReads().length === before + 1 }, 2000)
        wait(400)
        compare(ratingsReads().length, before + 1)

        // During a ratings wait the read is left to Home.
        endpoint.reply({type: "HomeRatings", request_id: ratingsReads().pop().request_id,
                        ratings: [{speed: "rapid", rating: 1532}], retry_after_ms: 60000,
                        message: "Lichess is limiting requests."})
        verify(findChild(app, "savedRatingsWait").running)
        app.navigateTo("SeekScreen.qml")
        before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "rated3", rated: true})
        compare(ratingsReads().length, before)
    }

    // A board whose stream drops before the bar was settled (Home's first
    // read put off) still waits for that stream, not for any other reply.
    function test_aStreamDroppedBeforeTheBarWasSettledWaitsForItsFrame() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 60000,
                        message: "Lichess is limiting requests."})
        app.openGame("early")
        endpoint.reply(boardState("early"))
        endpoint.reply({type: "GameStreamReconnecting", game_id: "early"})
        endpoint.reply({type: "AccountEventsResumed"})
        wait(50)
        compare(app.connectivityLabel(false), "Connecting…", "the board's own stream is still down")
        compare(findChild(app, "topBarStatusDot").color.a, 0)
        var snapshot = boardState("early")
        snapshot.from_game_stream = true
        endpoint.reply(snapshot)
        compare(app.connectivityLabel(false), "Online")
    }

    function test_aRatingsReadHomeHadQueuedIsMadeWhenHomeCloses_data() {
        return [{tag: "while Home's read is open", answered: false},
                {tag: "within the queue's moment", answered: true}]
    }

    // Home queues its read after a rated finish; closing Home first still
    // makes it, once, and the older read's reply no longer stands.
    function test_aRatingsReadHomeHadQueuedIsMadeWhenHomeCloses(data) {
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "q1", is_my_turn: true}, {game_id: "q2", is_my_turn: true}]})
        var old = [{speed: "rapid", rating: 1500}]
        if (data.answered) endpoint.reply({type: "HomeRatings", request_id: request, ratings: old})
        var before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "q1", rated: true})
        compare(ratingsReads().length, before, "Home makes it after a moment")
        app.openGame("q2")
        compare(ratingsReads().length, before + 1, "made as Home closes")
        var read = ratingsReads().pop()
        endpoint.reply(boardState("q2"))
        if (!data.answered) endpoint.reply({type: "HomeRatings", request_id: request, ratings: old})
        endpoint.reply({type: "RatingDiff", game_id: "q1", rating_diff: 12})
        endpoint.reply({type: "HomeRatings", request_id: read.request_id, ratings: [{speed: "rapid", rating: 1512}]})
        compare(app.speedRatings, [{speed: "rapid", rating: 1512}])
        wait(400)
        compare(ratingsReads().length, before + 1)
    }

    // A read Home made itself leaves nothing due for the next screen.
    function test_aRatingsReadHomeMadeIsNotMadeAgainOnLeaving() {
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "m1", is_my_turn: true}]})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1500}]})
        var before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "m1", rated: true})
        tryVerify(function() { return ratingsReads().length === before + 1 }, 2000)
        app.navigateTo("SeekScreen.qml")
        compare(ratingsReads().length, before + 1)
    }

    // A rated finish during a ratings wait is read when the wait ends, by
    // whichever screen shows then: Home itself, or main elsewhere. Once.
    function test_aRatedFinishDuringARatingsWaitIsReadWhenItEnds_data() {
        return [{tag: "away from Home", home: false}, {tag: "back on Home", home: true}]
    }

    function test_aRatedFinishDuringARatingsWaitIsReadWhenItEnds(data) {
        app.navigateTo("HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request, wifi_connected: true,
                        ongoing_games: [{game_id: "w1", is_my_turn: true}]})
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [{speed: "rapid", rating: 1500}],
                        retry_after_ms: 800, message: "Lichess is limiting requests."})
        var ratingsWait = findChild(app, "savedRatingsWait")
        verify(ratingsWait.running)
        app.openGame("w1")
        endpoint.reply(boardState("w1"))
        var before = ratingsReads().length
        endpoint.reply({type: "GameFinished", game_id: "w1", rated: true})
        endpoint.reply({type: "RatingDiff", game_id: "w1", rating_diff: 9})
        compare(ratingsReads().length, before, "that read would only be refused")
        app.navigateTo(data.home ? "HomeScreen.qml" : "SeekScreen.qml")
        var arrived = ratingsReads().length
        tryVerify(function() { return !ratingsWait.running }, 3000)
        tryVerify(function() { return ratingsReads().length === arrived + 1 }, 2000)
        wait(400)
        compare(ratingsReads().length, arrived + 1, "one read for the wait's end")
        if (!data.home) compare(arrived, before, "nothing during the wait")
    }

    // A game that ends while Game actions opens its Review: the final
    // position arriving first closes nothing that would cancel that Review.
    function test_aReviewAskedFromGameActionsSurvivesTheFinalPosition_data() {
        return [{tag: "Review opens"}, {tag: "Show board while it opens", showBoard: true},
                {tag: "Review fails, then Show board", fails: true}]
    }

    // The finish closes Game actions under the result card, so Show board
    // shows the board, while the Review it asked for carries on.
    function test_aReviewAskedFromGameActionsSurvivesTheFinalPosition(data) {
        app.openGame("ended")
        endpoint.reply(boardState("ended"))
        var board = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "ended", finish: {aborted: false, rated: true}})
        verify(board.awaitingFinalPosition)
        board.showGameActions = true
        var review = findChild(findChild(board, "gameActionsLoader"), "reviewFinishedActionButton")
        verify(review && review.visible)
        review.clicked()
        var request = gameMoveRequests().pop()
        verify(board.openingReview)
        var terminal = boardState("ended")
        terminal.outcome = {result: "white", reason: "Resignation"}
        terminal.from_game_stream = true
        endpoint.reply(terminal)
        verify(!endpoint.sentMessages.some(function(message) {
            return message.type === "CancelGameReview" && message.request_id === request.request_id
        }), "the Review asked for is not cancelled by the finish")
        verify(board.openingReview)
        verify(findChild(board, "gameOverLoader").active, "the result card shows")
        verify(!findChild(board, "gameActionsLoader").active, "Game actions closed under the result card")
        if (data.fails) {
            endpoint.reply({type: "GameMovesFailed", request_id: request.request_id, game_id: "ended",
                            message: "Lichess is still updating this game's replay. Try again shortly."})
            verify(!board.openingReview)
        }
        if (data.showBoard || data.fails) {
            findChild(board, "viewFinalBoardButton").clicked()
            verify(!findChild(board, "gameOverLoader").active)
            verify(!findChild(board, "gameActionsLoader").active, "Show board shows the board")
            if (data.showBoard) verify(endpoint.sentMessages.some(function(message) {
                return message.type === "CancelGameReview" && message.request_id === request.request_id
            }), "Show board cancels the Review as for one asked from the card")
            return
        }
        endpoint.reply({type: "GameMoves", game_id: "ended", request_id: request.request_id,
                        moves: ["e4"], fens: [startFen, startFen]})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
    }

    function test_theReplyThatLeavesADroppedBoardSettlesTheBar_data() {
        return [{tag: "bar not yet settled", settled: false}, {tag: "bar online", settled: true}]
    }

    // Review's moves are a fresh Lichess reply. They arrive while the dropped
    // board still shows, and the board they replace is gone once handled.
    function test_theReplyThatLeavesADroppedBoardSettlesTheBar(data) {
        app.openGame("dropped")
        var snapshot = boardState("dropped")
        snapshot.from_game_stream = true
        endpoint.reply(data.settled ? snapshot : boardState("dropped"))
        compare(app.connectivityLabel(false), data.settled ? "Online" : "Connecting…")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "dropped"})
        compare(app.connectivityLabel(false), "Connecting…")
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "dropped",
                        your_color: "white", outcome: {result: "white", reason: "Resignation"}})
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().pop()
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "dropped",
                        moves: ["e4"], fens: [startFen, startFen], your_color: "white"})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        tryCompare(app, "online", true)
        compare(app.connectivityLabel(false), "Online")
    }

    // Signing out holds the player on Settings: the top bar's draft Reopen
    // would open History under the account being signed out.
    function test_signingOutHidesTheDraftReopen() {
        app.rememberVariationDraft("line", {gameId: "g1", revision: 1, requestId: null, error: "",
            game: {game_id: "g1", variant: "standard"},
            variations: {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4",
                fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"}]}]}})
        app.navigateTo("SettingsScreen.qml")
        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible)
        signOutFromSettings()
        verify(!recover.visible)
        verify(!app.canReopenVariationDraft)
        endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        verify(recover.visible)
    }

    // An account stream that reconnects away from a board may have missed
    // finishes, so the next board reads the game list; on Home, Home's own
    // read answers it.
    function test_aReconnectAwayFromABoardIsReadOnTheNextBoard() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "corrH", is_my_turn: true, speed: "correspondence"}]})
        app.navigateTo("SeekScreen.qml")
        var before = homeReads()
        endpoint.reply({type: "AccountEventsResumed"})
        compare(homeReads(), before, "nothing reads the list on New game itself")
        app.openGame("corrN")
        endpoint.reply(boardState("corrN"))
        compare(homeReads(), before + 1)
        var reread = lastHomeRead()
        verify(reread.games_only)
        endpoint.reply({type: "HomeState", request_id: reread.request_id, ongoing_games: [
            {game_id: "corrN", is_my_turn: true, speed: "correspondence"}]})
        compare(screen.item.nextGameIds, [], "the game that finished meanwhile is not offered")

        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "corrN", is_my_turn: true, speed: "correspondence"}]})
        var onHome = homeReads()
        endpoint.reply({type: "AccountEventsResumed"})
        tryVerify(function() { return homeReads() === onHome + 1 }, 2000)
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "corrN", is_my_turn: true, speed: "correspondence"}]})
        var settled = homeReads()
        app.openGame("corrN")
        endpoint.reply(boardState("corrN"))
        compare(homeReads(), settled, "Home's read already answered the reconnect")
    }

    // An arena or Swiss pairs the next game while the last result shows, and
    // Lichess takes its players there; so does a finished event game's board.
    // Event games also have no players' chat.
    function test_aFinishedEventBoardFollowsTheNextPairing_data() {
        return [
            {tag: "arena", event: "arena", next: "arena", follows: true},
            {tag: "swiss", event: "swiss", next: "swiss", follows: true},
            {tag: "another kind of event", event: "swiss", next: "arena", follows: false},
            {tag: "not an event game", event: "", next: "arena", follows: false},
            // A start naming no event kind, after a game from none.
            {tag: "neither an event game nor an event start", event: "", next: "", emptyKind: true, follows: false},
            {tag: "a start outside events", event: "arena", next: "", follows: false},
            {tag: "still playing", event: "arena", next: "arena", follows: false, playing: true},
            {tag: "a game the tablet cannot play", event: "arena", next: "arena", follows: false, unsupported: true},
            {tag: "the finished game's own start", event: "arena", next: "arena", follows: false, sameGame: true}
        ]
    }

    function test_aFinishedEventBoardFollowsTheNextPairing(data) {
        app.openGame("event1")
        var state = boardState("event1")
        state.opponent_player = {id: "rival", name: "Rival"}
        if (data.event) state.paired_event = data.event
        endpoint.reply(state)
        var board = screen.item
        compare(board.pairedEvent, data.event)
        compare(findChild(board, "gameChat").available, !data.event)
        if (!data.playing) endpoint.finishGame("event1", "white", "Checkmate")
        var start = {type: "GameStarted", game_id: data.sameGame ? "event1" : "event2", speed: "blitz",
                     board_supported: !data.unsupported}
        if (data.next) start.paired_event = data.next
        if (data.emptyKind) start.paired_event = ""
        endpoint.reply(start)
        var resumed = endpoint.sentMessages.filter(function(message) {
            return message.type === "ResumeGame" && message.game_id === start.game_id
        })
        compare(resumed.length, data.follows || data.sameGame ? 1 : 0, "the board's own ResumeGame only")
        compare(screen.item === board, !data.follows)
        compare(app.selectedGameId, data.follows ? "event2" : "event1")
        // A start already seen is not followed again.
        if (data.follows) {
            app.openGame("event1")
            endpoint.reply(state)
            endpoint.finishGame("event1", "white", "Checkmate")
            endpoint.reply(start)
            compare(app.selectedGameId, "event1")
        }
    }

    // A pairing can come before the board shows its game over (the final
    // position on its way, or the board's stream reconnecting): an arena or
    // Swiss board follows it once the finish shows.
    function test_aPairingBeforeTheFinishFollowsIt_data() {
        return [
            {tag: "arena", event: "arena", follows: true},
            {tag: "swiss", event: "swiss", follows: true},
            // A simul host's other boards started with this one.
            {tag: "simul", event: "simul", follows: false},
            {tag: "left for Home first", event: "arena", follows: false, leave: true},
            {tag: "the board moved to another game", event: "arena", follows: false, otherGame: true},
            {tag: "another kind of event", event: "arena", next: "swiss", follows: false},
            // Aborted for no first move, say, before the board's finish shows.
            {tag: "the pairing finished first", event: "arena", follows: false, finishedFirst: "event2"},
            {tag: "another game finished first", event: "arena", follows: true, finishedFirst: "other9"}
        ]
    }

    function test_aPairingBeforeTheFinishFollowsIt(data) {
        app.openGame("event1")
        var state = boardState("event1")
        state.opponent_player = {id: "rival", name: "Rival"}
        state.paired_event = data.event
        endpoint.reply(state)
        var board = screen.item
        verify(!board.finishedGameSelected)
        endpoint.reply({type: "GameStarted", game_id: "event2", speed: "blitz", board_supported: true,
                        paired_event: data.next || data.event})
        compare(app.selectedGameId, "event1")
        verify(screen.item === board)
        if (data.leave) {
            app.navigateTo("HomeScreen.qml")
            app.openGame("event1")
            endpoint.reply(state)
            board = screen.item
        }
        if (data.otherGame) {
            // The same board, opened on another game of the event.
            app.openGame("event3")
            verify(screen.item === board)
            var other = boardState("event3")
            other.opponent_player = {id: "rival", name: "Rival"}
            other.paired_event = data.event
            endpoint.reply(other)
        }
        if (data.finishedFirst) {
            endpoint.reply({type: "GameFinished", game_id: data.finishedFirst})
            compare(app.heldEventPairing === null, data.finishedFirst === "event2")
        }
        endpoint.finishGame(data.otherGame ? "event3" : "event1", "white", "Checkmate")
        if (!data.follows) verify(board.finishedGameSelected)
        compare(app.selectedGameId, data.follows ? "event2" : (data.otherGame ? "event3" : "event1"))
        compare(screen.item === board, !data.follows)
        compare(app.heldEventPairing, null)
    }

    // Next game moves between boards without passing Home, so a game that
    // starts meanwhile must join its list.
    function test_aGameStartedOnABoardJoinsNextGame() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "corrA", is_my_turn: true, speed: "correspondence"}]})
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var board = screen.item
        compare(board.nextGameIds, [])
        endpoint.reply({type: "GameStarted", game_id: "corrB", board_supported: true, speed: "correspondence",
                        home_game: {game_id: "corrB", is_my_turn: true, speed: "correspondence"}})
        compare(board.nextGameIds, ["corrB"])
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "corrB", is_my_turn: false, speed: "correspondence"}})
        compare(board.nextGameIds, [])
        compare(app.accountOngoingGames.length, 2)
        // A game already reported finished does not come back.
        endpoint.reply({type: "GameFinished", game_id: "corrC"})
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "corrC", is_my_turn: true}})
        compare(app.accountOngoingGames.length, 2)
    }

    // A games wait keeps what its read said of Lichess's full list: Home
    // reopened during the wait shows the note with the rows it restores.
    function test_aGamesWaitKeepsTheNoteOnGamesLeftOut() {
        app.navigateTo("HomeScreen.qml")
        var list = []
        for (var i = 0; i < 50; ++i)
            list.push({game_id: "full" + ("000" + i).slice(-4), is_my_turn: true, speed: "correspondence"})
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: list, more_on_lichess: true, unlisted_my_turn: 3})
        var text = "Lichess lists 50 games at a time: 3 more games on your move are not shown."
        compare(findChild(screen.item, "unlistedGamesNotice").text, text)
        var sent = endpoint.sentMessages.length
        findChild(screen.item, "homeGamesRefreshButton").clicked()
        tryVerify(function() {
            return endpoint.sentMessages.slice(sent).some(function(message) { return message.type === "RequestHome" })
        }, 3000)
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 60000,
                        message: "Lichess is limiting requests.", cached_games: {games: list, age_ms: 0}})
        verify(screen.item.readState.gamesWait)
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        compare(screen.item.ongoingGames.length, 50)
        var notice = findChild(screen.item, "unlistedGamesNotice")
        verify(notice.visible)
        compare(notice.text, text)
    }

    // A game that finished while the account stream was down (the tablet
    // asleep) is not replayed on reconnect. On a board the app reads the list
    // again, so Next game stops offering it; Home and a saved wait read
    // on their own schedule.
    function test_aReconnectOnABoardDropsGamesThatFinishedMeanwhile() {
        app.navigateTo("HomeScreen.qml")
        var reads = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" })
        }
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "corrA", is_my_turn: true, speed: "correspondence"},
                                        {game_id: "corrB", is_my_turn: true, speed: "correspondence"}]})
        var onHome = reads().length
        endpoint.reply({type: "AccountEventsResumed"})
        compare(reads().length, onHome)
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var board = screen.item
        compare(board.nextGameIds, ["corrB"])
        var before = reads().length
        endpoint.reply({type: "AccountEventsResumed"})
        compare(reads().length, before + 1)
        var reread = reads()[before]
        compare(reread.games_only, true)
        verify(!reread.replay_cached)
        endpoint.reply({type: "HomeState", request_id: reread.request_id, wifi_connected: true,
                        ongoing_games: [{game_id: "corrA", is_my_turn: true, speed: "correspondence"}]})
        compare(board.nextGameIds, [])

        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), retry_after_ms: 60000,
                        message: "Lichess is limiting requests.",
                        cached_games: {games: [{game_id: "corrA", is_my_turn: true}], age_ms: 0}})
        verify(screen.item.readState.gamesWait)
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var waiting = reads().length
        endpoint.reply({type: "AccountEventsResumed"})
        compare(reads().length, waiting)
    }

    // The chooser for several drafts closes with its button when a real-time
    // game starts under it.
    function test_theDraftChooserClosesWhenALiveGameStarts() {
        var draft = function(gameId, revision) {
            return {gameId: gameId, revision: revision, requestId: null, error: "",
                    variations: {positions: [{fen: startFen, nodes: []}]}, game: null}
        }
        app.reviewVariationDrafts = {"a:1": draft("a", 1), "b:1": draft("b", 2)}
        app.openGame("live")
        var snapshot = boardState("live")
        snapshot.awaiting_game_start = true
        snapshot.initial_clock_ms = 180000
        snapshot.main_clock_paused = true
        endpoint.reply(snapshot)
        var button = findChild(app, "variationRecoveryButton")
        verify(button.visible && button.enabled)
        button.clicked()
        var dialog = findChild(app, "variationRecoveryDialog")
        verify(dialog.visible)
        delete snapshot.awaiting_game_start
        snapshot.main_clock_paused = false
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        endpoint.reply(snapshot)
        verify(!button.visible)
        verify(!dialog.visible)
    }

    // The chooser covers the top bar: its Back would leave the screen
    // beneath a dialog that outlives navigation.
    function test_theDraftChooserCoversTheBar() {
        var draft = function(gameId, revision) {
            return {gameId: gameId, revision: revision, requestId: null, error: "",
                    variations: {positions: [{fen: startFen, nodes: []}]}, game: null}
        }
        app.navigateTo("SettingsScreen.qml")
        var settings = screen.item
        app.reviewVariationDrafts = {"a:1": draft("a", 1), "b:1": draft("b", 2)}
        var button = findChild(app, "variationRecoveryButton")
        verify(button.visible && button.enabled)
        button.clicked()
        var dialog = findChild(app, "variationRecoveryDialog")
        verify(dialog.visible)
        var back = findChild(app, "topBarBackButton")
        verify(back.visible)
        mouseClick(back)
        compare(screen.item, settings)
    }

    // The chooser stays open while a game is left in it and closes with
    // the last one.
    function test_theDraftChooserClosesWithItsLastGame() {
        var draft = function(gameId, revision) {
            return {gameId: gameId, revision: revision, requestId: null, error: "",
                    variations: {positions: [{fen: startFen, nodes: []}]}, game: null}
        }
        app.reviewVariationDrafts = {"a:1": draft("a", 1), "b:1": draft("b", 2)}
        findChild(app, "variationRecoveryButton").clicked()
        var dialog = findChild(app, "variationRecoveryDialog")
        verify(dialog.visible)
        app.reviewVariationDrafts = {"b:1": draft("b", 2)}
        verify(dialog.visible)
        verify(findChild(dialog, "recoverVariationGame-b").visible)
        app.reviewVariationDrafts = {}
        verify(!dialog.visible)
    }

    // Before any connection check, the first sign-in page says Connecting…
    // with the hollow dot, not Online.
    function test_theFirstSignInPageStartsItsConnectionUnknown() {
        var component = Qt.createComponent("../ui/main.qml")
        var fresh = createTemporaryObject(component, this)
        verify(fresh)
        findChild(fresh, "testAppLoadEndpoint").reply({type: "AuthenticationRequired"})
        var bar = findChild(fresh, "connectivityBar")
        verify(bar.visible)
        verify(!fresh.online)
        compare(fresh.connectivityLabel(false), "Connecting…")
        verify(findChild(fresh, "topBarStatusDot").border.width > 0)
    }

    // An accept Lichess refused after the player left Home is named when
    // Home opens again; a wait is not, since the cooldown shows itself.
    function test_aRefusedAcceptWaitsForHome_data() {
        return [{tag: "refused", wait: false}, {tag: "rate limited", wait: true}]
    }

    function test_aRefusedAcceptWaitsForHome(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "c1", challenger: "Owl"}]})
        home.submitChallengeAction("accept", "c1")
        var accept = endpoint.sentMessages.filter(function(m) { return m.type === "AcceptChallenge" }).slice(-1)[0]
        verify(accept)
        app.navigateTo("SettingsScreen.qml")
        var failure = {type: "ChallengeActionFailed", challenge_id: "c1", request_id: accept.request_id,
                       message: "The challenge was cancelled."}
        if (data.wait) failure.retry_after_ms = 60000
        endpoint.reply(failure)
        compare(app.pendingInvitation, null)
        app.navigateTo("HomeScreen.qml")
        compare(screen.item.actionError, data.wait ? "" : "The challenge was cancelled.")
        // Shown once: the next visit starts clean.
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        compare(screen.item.actionError, "")
    }

    // Back is hidden while a real-time game is playable; the draft's shortcut
    // in the top bar must not be a second way off the board.
    function test_anUnsavedDraftWaitsUntilALiveGameCanBeLeft() {
        var game = "archive1"
        var first = choose(game)
        endpoint.reply({type: "GameMoves", request_id: first, game_id: game,
                        moves: [], fens: [startFen], variation_storage: true, line_hash: "first-line"})
        var review = screen.item
        endpoint.reply({type: "ReviewVariations", review_id: first, variations: {positions: []}})
        review.reviewVariations = {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen:
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"}]}]}
        review.saveVariations()
        var unsaved = endpoint.sentMessages.slice(-1)[0]
        findChild(app, "topBarBackButton").clicked()
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: first, request_id: unsaved.request_id,
                        message: "Could not save variations."})
        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible && recover.enabled)

        app.openGame("live")
        var snapshot = boardState("live")
        snapshot.position_id = 3
        snapshot.game_stream_connected = true
        snapshot.awaiting_game_start = true
        snapshot.initial_clock_ms = 600000
        snapshot.main_clock_paused = true
        endpoint.reply(snapshot)
        var board = screen.item
        // Before the game starts the board can be left, and so can the draft.
        verify(findChild(app, "topBarBackButton").visible)
        verify(recover.visible && recover.enabled)

        delete snapshot.awaiting_game_start
        snapshot.main_clock_paused = false
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        endpoint.reply(snapshot)
        verify(!findChild(app, "topBarBackButton").visible)
        verify(!recover.visible)
        verify(!app.canReopenVariationDraft)
        var sent = endpoint.sentMessages.length
        app.reopenVariationDraft(game)
        compare(screen.item, board)
        compare(endpoint.sentMessages.length, sent)

        endpoint.reply({type: "GameFinished", game_id: "live"})
        verify(board.canNavigateHome)
        verify(recover.visible && recover.enabled)
    }

    function test_variationSaveRecoveryKeepsTheLatestMatchingDraft_data() {
        return [{tag: "retry from History", path: "history"}, {tag: "retry from Home", path: "home"},
                {tag: "corrected replay with matching position", path: "changed"},
                {tag: "corrected replay with different position", path: "different"},
                {tag: "sign-out", path: "signout"}]
    }

    function test_variationSaveRecoveryKeepsTheLatestMatchingDraft(data) {
        var game = "archive1"
        var first = choose(game)
        var archive = {type: "GameMoves", request_id: first, game_id: game,
                       moves: [], fens: [startFen], variation_storage: true, line_hash: "first-line"}
        endpoint.reply(archive)
        var review = screen.item
        var saved = {positions: []}
        endpoint.reply({type: "ReviewVariations", review_id: first, variations: saved})
        review.saveVariations()
        var previous = endpoint.sentMessages.slice(-1)[0]
        var draft = {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen:
            "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"}]}]}
        review.reviewVariations = draft
        review.saveVariations()
        var unsaved = endpoint.sentMessages.slice(-1)[0]
        verify(previous.request_id < unsaved.request_id)
        findChild(app, "topBarBackButton").clicked()
        if (data.path === "home") app.navigateTo("HomeScreen.qml")

        var recover = findChild(app, "variationRecoveryButton")
        var fail = {type: "ReviewVariationsSaveFailed", review_id: first, request_id: unsaved.request_id,
                    message: "Could not save variations."}
        endpoint.reply(Object.assign({}, fail, {request_id: previous.request_id}))
        verify(!recover.visible)
        endpoint.reply(fail)
        verify(recover.visible && recover.enabled)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: first, request_id: previous.request_id})
        verify(recover.visible)
        if (data.path === "signout") {
            endpoint.reply({type: "TokenInvalid", reason: "Signed out"})
            endpoint.reply({type: "TokenVerified", username: "other"})
            endpoint.reply(fail)
            verify(!recover.visible)
            compare(Object.keys(app.reviewVariationDrafts), [])
            return
        }

        recover.clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        compare(retry.game_id, game)
        endpoint.reply(Object.assign({}, archive, {request_id: retry.request_id,
                       fens: data.path === "different" ? [draft.positions[0].nodes[0].fen] : archive.fens,
                       line_hash: data.path === "changed" || data.path === "different" ? "changed-line" : archive.line_hash}))
        var reopened = screen.item
        if (data.path === "different") {
            compare(reopened.reviewVariations, saved)
            verify(findChild(reopened, "variationRecoveryNotice").visible)
            findChild(app, "topBarBackButton").clicked()
            verify(recover.visible)
            return
        }
        compare(reopened.reviewVariations, draft)
        endpoint.reply({type: "ReviewVariations", review_id: retry.request_id, variations: saved})
        var resave = endpoint.sentMessages.slice(-1)[0]
        compare(resave.type, "SaveReviewVariations")
        compare(resave.review_id, retry.request_id)
        compare(resave.variations, draft)
        endpoint.reply(fail)
        verify(!findChild(reopened, "variationRecoveryNotice").visible)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: retry.request_id, request_id: resave.request_id})
        findChild(app, "topBarBackButton").clicked()
        verify(!recover.visible)
    }

    // The backend renames an unusable ledger aside, never deleting it, and
    // says so: a damaged file on load, or other replays' lines that left no
    // room on save. The board says what became of the earlier lines.
    function test_aLedgerSetAsideIsSaidOnTheBoard_data() {
        return [{tag: "unreadable on load", on: "load"}, {tag: "crowded on save", on: "save"},
                {tag: "kept aside by another replay", on: "kept"}]
    }

    function test_aLedgerSetAsideIsSaidOnTheBoard(data) {
        var game = "aside-" + data.on
        var reviewId = choose(game)
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply({type: "GameMoves", request_id: reviewId, game_id: game,
                        moves: ["e4"], fens: [startFen, e4], variation_storage: true})
        var review = screen.item
        var notice = findChild(review, "variationSetAsideNotice")
        var unreadable = "Earlier saved variations for this game could not be read. " +
            "They were kept aside in another file, and new lines save afresh."
        var crowded = "Saved variations from other replays of this game left no room. " +
            "They were kept aside in another file, and this replay's lines are saved."
        var kept = "Saved variations for this replay were kept aside in another file " +
            "when another replay of this game needed the room."
        var said = data.on === "load" ? unreadable : data.on === "kept" ? kept : crowded
        verify(!notice.visible)
        endpoint.reply({type: "ReviewVariations", review_id: reviewId + 1, variations: {positions: []},
                        set_aside: true})
        verify(!notice.visible, "another review's ledger says nothing here")
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: []},
                        set_aside: data.on === "load", kept_aside: data.on === "kept"})
        compare(review.variationStoreState, "ready")
        compare(notice.visible, data.on !== "save")
        if (data.on !== "save") compare(notice.text, said)

        var e6 = "rnbqkbnr/pppp1ppp/4p3/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var root = {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}]}
        var grown = {ply: 1, fen: e4, nodes: root.nodes.concat([{parent: null, san: "e6", fen: e6}])}
        review.reviewVariations = {positions: [root]}
        review.saveVariations()
        var first = endpoint.sentMessages.slice(-1)[0]
        compare(first.type, "SaveReviewVariations")
        // A second save leaves before the first's reply.
        review.reviewVariations = {positions: [grown]}
        review.saveVariations()
        var save = endpoint.sentMessages.slice(-1)[0]
        verify(save.request_id !== first.request_id)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId + 1, request_id: first.request_id,
                        set_aside: true})
        compare(notice.visible, data.on !== "save", "another review's save says nothing here")
        // The superseded save is the one that moved the file: only its
        // reply says so, and the board still does.
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: first.request_id,
                        set_aside: data.on === "save"})
        compare(notice.visible, true)
        compare(review.pendingVariationSaveId, save.request_id, "the later save still waits")
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: save.request_id})
        // A later save with nothing set aside keeps the notice: the earlier
        // lines are still in that other file.
        verify(notice.visible)
        compare(notice.text, data.on === "save" ? crowded : said)
        compare(review.savedReviewVariations, {positions: [grown]})
        compare(review.variationStorageError, "")
        verify(waitForRendering(review))
        verify(notice.height > 0 && notice.lineCount >= 1)
    }

    // A saved draft takes the positions it saved out of the game's other
    // drafts: one left with others keeps only those, one left with none goes.
    function test_aSavedDraftTrimsTheGamesOtherDrafts() {
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var first = {ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: e4}]}
        var second = {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}]}
        var game = {game_id: "trim0001", variant: "standard"}
        app.rememberVariationDraft("saving", {gameId: "trim0001", revision: 1, requestId: 7, reviewId: 70,
            error: "", game: game, variations: {positions: [first]}, submitted: {positions: [first]}})
        app.rememberVariationDraft("both", {gameId: "trim0001", revision: 1, requestId: null, error: "",
            game: game, variations: {positions: [first, second]}})
        app.rememberVariationDraft("same", {gameId: "trim0001", revision: 1, requestId: null, error: "",
            game: game, variations: {positions: [first]}})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: 70, request_id: 7})
        compare(Object.keys(app.reviewVariationDrafts), ["trim0001:both"])
        compare(app.reviewVariationDrafts["trim0001:both"].variations, {positions: [second]})
    }

    function test_variationRecoveryAcknowledgesOnlyMatchingDraftPositions() {
        var game = "archive1"
        var reviewId = choose(game)
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var d4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
        var started = {type: "GameMoves", request_id: reviewId, game_id: game,
                       moves: ["e4"], fens: [startFen, e4], variation_storage: true, line_hash: "original"}
        endpoint.reply(started)
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var e6 = "rnbqkbnr/pppp1ppp/4p3/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var savedRoot = {ply: 1, fen: e4, nodes: [{parent: null, san: "e5", fen: e5}]}
        var restoredRoot = {ply: 1, fen: e4, nodes: savedRoot.nodes.concat([{parent: null, san: "e6", fen: e6}])}
        var matchingRoot = {ply: 0, fen: startFen, nodes: [{parent: null, san: "d4", fen: d4}]}
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: [savedRoot]}})
        var review = screen.item
        review.reviewVariations = {positions: [savedRoot, matchingRoot]}
        review.saveVariations()
        var older = endpoint.sentMessages.slice(-1)[0]
        review.reviewVariations = {positions: [restoredRoot, matchingRoot]}
        review.saveVariations()
        var latest = endpoint.sentMessages.slice(-1)[0]
        findChild(app, "topBarBackButton").clicked()
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: reviewId, request_id: latest.request_id})

        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible)
        recover.clicked()
        var corrected = gameMoveRequests().slice(-1)[0]
        endpoint.reply(Object.assign({}, started, {request_id: corrected.request_id,
            moves: ["d4"], fens: [startFen, d4], line_hash: "corrected"}))
        var visibleDraft = {positions: [matchingRoot]}
        compare(screen.item.reviewVariations, visibleDraft)
        verify(findChild(screen.item, "variationRecoveryNotice").visible)
        endpoint.reply({type: "ReviewVariations", review_id: corrected.request_id, variations: {positions: []}})
        var sent = endpoint.sentMessages.slice(-1)[0]
        compare(sent.variations, visibleDraft)
        // The corrected replay's draft stands for the root it took in.
        compare(app.recoverableVariationDraft.variations, {positions: [restoredRoot]})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: older.request_id})
        compare(app.recoverableVariationDraft.variations, {positions: [restoredRoot]},
                "a superseded save acknowledges nothing")
        endpoint.reply({type: "ReviewVariationsSaved", review_id: corrected.request_id, request_id: sent.request_id})
        compare(app.recoverableVariationDraft.variations, {positions: [restoredRoot]})
    }

    function test_variationRecoveryChooser_data() {
        return [{tag: "group and reopen", action: "choose"}, {tag: "account changes", action: "signout"},
                {tag: "short viewport", action: "page"}, {tag: "dismiss during cooldown", action: "dismiss"}]
    }

    function test_variationRecoveryChooser(data) {
        width = 620
        if (data.action === "page") height = 900
        var count = data.action === "page" ? 17 : 2
        var oldest = "archive1"
        var fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var tree = {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: fen}]}]}
        for (var index = 1; index <= count; index++) {
            var game = "archive" + index
            app.rememberVariationDraft("line", {gameId: game,
                game: {game_id: game, opponent_name: "Opponent " + index, variant: "fromPosition"},
                revision: index, requestId: null, variations: tree, error: ""})
        }
        app.rememberVariationDraft("other-line", {gameId: "archive2", revision: count + 1,
            requestId: null, variations: tree, error: ""})
        var recover = findChild(app, "variationRecoveryButton")
        compare(recover.text, "Unsaved variations (" + count + ")")
        var before = gameMoveRequests().length
        recover.clicked()
        var chooser = findChild(app, "variationRecoveryDialog")
        verify(chooser.visible)
        compare(gameMoveRequests().length, before)
        var row = findChild(chooser, "recoverVariationGame-" + oldest)
        verify(row && row.visible)
        compare(row.title, "vs Opponent 1")
        compare(row.subtitle, "Game " + oldest)
        if (data.action === "signout") {
            endpoint.reply({type: "TokenInvalid", reason: "Signed out"})
            endpoint.reply({type: "TokenVerified", username: "other"})
            verify(!chooser.visible && !recover.visible)
            compare(gameMoveRequests().length, before)
            return
        }
        if (data.action === "page") {
            var pager = findChild(chooser, "dialogPager")
            verify(waitForRendering(pager))
            verify(pager.pageCount > 1)
            var next = findChild(pager, "pageDownButton")
            for (var page = 1; page < pager.pageCount; page++) next.clicked()
            compare(pager.currentPage, pager.pageCount)
        }
        if (data.action === "page" || data.action === "dismiss") {
            var notice = findChild(chooser, "variationRecoveryCooldownNotice")
            verify(!notice.visible)
            var pageBefore = data.action === "page" ? pager.currentPage : 1
            endpoint.reply({type: "PgnExportFailed", request_id: 1, game_id: oldest, retry_after_ms: 5000})
            verify(notice.visible && !row.enabled)
            compare(recover.text, "Draft retry available shortly")
            if (data.action === "dismiss") {
                var close = findChild(chooser, "closeVariationRecoveryButton")
                verify(close.enabled && waitForRendering(close))
                mouseClick(close, close.width / 2, close.height / 2)
                verify(!chooser.visible)
                compare(gameMoveRequests().length, before)
                return
            }
            verify(waitForRendering(notice))
            verify(!notice.truncated && notice.contentWidth <= notice.width)
            compare(pager.currentPage, pageBefore)
            app.gameExportRetryAt = 0
            verify(!notice.visible && row.enabled)
            compare(pager.currentPage, pageBefore)
        }
        verify(waitForRendering(row))
        mouseClick(row, row.width / 2, row.height / 2)
        verify(!chooser.visible)
        compare(gameMoveRequests().length, before + 1)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, oldest)
        verify(request.requires_initial_fen)
        verify(recover.visible && !recover.enabled)
        compare(recover.text, "Opening draft…")
    }

    function test_finishedBoardDraftRecoveryRechecksExactReplay_data() {
        return [{tag: "supported exact replay", outcome: "supported"},
                {tag: "unsupported exact replay", outcome: "unsupported"},
                {tag: "draft needs explicit setup", outcome: "setup"},
                {tag: "late terminal evidence", outcome: "terminal"}]
    }

    function test_finishedBoardDraftRecoveryRechecksExactReplay(data) {
        var gameId = "finished"
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var tree = {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: afterE4}]}]}
        app.rememberVariationDraft("line", {gameId: gameId, revision: 1, requestId: null,
            game: {game_id: gameId, variant: data.outcome === "setup" ? "fromPosition" : "standard"},
            variations: tree, error: ""})
        app.openGame(gameId)
        endpoint.reply({type: "FinalPositionUnavailable", game_id: gameId, review_supported: false,
                        your_color: "white", outcome: {result: "black", reason: "Resignation"}})
        var board = screen.item
        var exportButton = findChild(board, "exportFinishedGameButton")
        verify(exportButton.visible)
        var before = gameMoveRequests().length
        exportButton.clicked()
        var pgn = findChild(app, "pgnExportDialog")
        verify(pgn.visible)
        compare(pgn.gameId, gameId)
        compare(gameMoveRequests().length, before)
        pgn.dismissed()

        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible && recover.enabled)
        recover.clicked()
        compare(gameMoveRequests().length, before + 1)
        verify(!pgn.visible && board.openingReview)
        compare(recover.text, "Opening draft…")
        verify(recover.visible && !recover.enabled && exportButton.enabled)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, gameId)
        compare(request.requires_initial_fen === true, data.outcome === "setup")
        if (data.outcome === "terminal") {
            var snapshot = boardState(gameId)
            snapshot.fen = afterE4
            snapshot.position_history = [startFen, afterE4]
            snapshot.outcome = {result: "black", reason: "Resignation"}
            snapshot.terminal_line_hash = "verified"
            endpoint.reply(snapshot)
        }
        var archive = {type: "GameMoves", request_id: request.request_id, game_id: gameId, moves: [],
                       fens: [startFen], variation_storage: true, line_hash: "line",
                       initial_fen_inferred: data.outcome === "setup"}
        endpoint.reply(Object.assign({}, archive, {request_id: request.request_id - 1}))
        compare(screen.item, board)
        compare(recover.text, "Opening draft…")
        if (data.outcome === "unsupported") {
            endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                            message: "Could not replay this game. Try again or export its PGN.", pgn_fallback: true})
        } else {
            endpoint.reply(archive)
        }
        if (data.outcome === "supported") {
            verify(screen.item.boardOrigin)
            compare(screen.item.reviewVariations, tree)
            verify(!recover.visible)
        } else {
            compare(screen.item, board)
            verify(board.reviewOpenError.length > 0 && !board.openingReview)
            if (data.outcome === "setup") verify(board.reviewOpenError.indexOf("starting position") >= 0)
            if (data.outcome === "terminal") verify(board.reviewOpenError.indexOf("has different moves than this game") >= 0)
            verify(exportButton.visible && recover.visible)
            compare(recover.text, "Unsaved variations · Reopen")
            verify(!endpoint.sentMessages.some(function(msg) { return msg.type === "RequestReviewVariations" }))
        }
    }

    function test_draftOpeningStatusFollowsTheSelectedRequest_data() {
        return [{tag: "navigation cancels", finish: "cancel"},
                {tag: "account expires", finish: "signout"},
                {tag: "save clears draft during reopen", finish: "saved"},
                {tag: "shared cooldown", finish: "cooldown"},
                {tag: "ordinary review", finish: "normal"}]
    }

    function test_draftOpeningStatusFollowsTheSelectedRequest(data) {
        var game = "archive1"
        var first = choose(game)
        endpoint.reply({type: "GameMoves", request_id: first, game_id: game, moves: [],
                        fens: [startFen], line_hash: "line", variation_storage: true})
        endpoint.reply({type: "ReviewVariations", review_id: first, variations: {positions: []}})
        var review = screen.item
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        review.reviewVariations = {positions: [{ply: 0, fen: startFen,
            nodes: [{parent: null, san: "e4", fen: afterE4}]}]}
        review.saveVariations()
        var save = endpoint.sentMessages.slice(-1)[0]
        findChild(app, "topBarBackButton").clicked()
        if (data.finish === "saved") {
            app.rememberVariationDraft("older-line", {gameId: game, revision: first, requestId: null,
                variations: save.variations, error: ""})
        } else {
            endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: first, request_id: save.request_id})
        }
        var recover = findChild(app, "variationRecoveryButton")
        if (data.finish === "normal") {
            choose("archive2")
            verify(recover.visible && !recover.enabled)
            compare(recover.text, "Unsaved variations · Reopen")
            return
        }
        recover.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        verify(recover.visible && !recover.enabled)
        compare(recover.text, "Opening draft…")

        if (data.finish === "cooldown") {
            endpoint.reply({type: "PgnExportFailed", request_id: 1, game_id: game, retry_after_ms: 5000})
            compare(recover.text, "Opening draft…")
        }
        if (data.finish === "saved") {
            endpoint.reply({type: "ReviewVariationsSaved", review_id: first, request_id: save.request_id})
            verify(!app.recoverableVariationDraft)
            verify(recover.visible && !recover.enabled)
            compare(recover.text, "Opening draft…")
        } else if (data.finish === "signout") {
            endpoint.reply({type: "TokenInvalid", reason: "Signed out"})
            endpoint.reply({type: "TokenVerified", username: "other"})
        } else if (data.finish === "cancel") {
            app.navigateTo("HomeScreen.qml")
            verify(endpoint.sentMessages.some(function(msg) {
                return msg.type === "CancelGameReview" && msg.request_id === request.request_id
            }))
        }
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        message: "Could not open this game. Try again.",
                        retry_after_ms: data.finish === "cooldown" ? 5000 : 0})
        compare(recover.text, data.finish === "cooldown" ? "Draft retry available shortly" : "Unsaved variations · Reopen")
        compare(recover.visible, data.finish === "cancel" || data.finish === "cooldown")
        if (data.finish === "cooldown") {
            verify(!recover.enabled)
            app.gameExportRetryAt = 0
            verify(recover.enabled)
            compare(recover.text, "Unsaved variations · Reopen")
        }
    }

    function test_aReplayErrorOffersTheDraftsPgnOnlyWhileRecoveringIt_data() {
        return [{tag: "recovering a saved line", recovering: true}, {tag: "opened from History", recovering: false}]
    }

    // Lichess's export of a From Position game without its starting position
    // cannot be replayed. Recovering a saved line, History offers that
    // game's PGN beside the error, as the game is not on the list; opened
    // from a card, the card offers it, so History adds no button.
    function test_aReplayErrorOffersTheDraftsPgnOnlyWhileRecoveringIt(data) {
        var gameId = "setup001"
        var history = screen.item
        endpoint.reply({type: "GameHistory", request_id: history.pendingHistoryRequest, games: []})
        if (data.recovering) {
            var fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
            app.rememberVariationDraft("line", {gameId: gameId, revision: 1, requestId: null,
                game: {game_id: gameId, variant: "fromPosition"},
                variations: {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: fen}]}]},
                error: ""})
            findChild(app, "variationRecoveryButton").clicked()
        } else {
            history.selectGameForReview({game_id: gameId, opponent_name: "Opponent", variant: "fromPosition"})
        }
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, gameId)
        compare(request.requires_initial_fen, true)
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: gameId, moves: [],
                        fens: [startFen], initial_fen_inferred: true, variation_storage: true})
        compare(screen.item, history)
        verify(history.errorMessage.indexOf("starting position") >= 0, history.errorMessage)
        compare(history.draftPgnGameId, data.recovering ? gameId : "")
        compare(findChild(history, "historyDraftExportPgn").visible, data.recovering)
    }

    function test_draftRecoveryRechecksStaleHistoryAndKeepsExactFallback_data() {
        return [{tag: "verified standard", outcome: "standard"}, {tag: "missing variant", outcome: "inferred"},
                {tag: "missing custom setup", outcome: "setup"}, {tag: "unsupported offscreen", outcome: "unsupported"}]
    }

    function test_draftRecoveryRechecksStaleHistoryAndKeepsExactFallback(data) {
        var gameId = "archive1"
        var history = screen.item
        var historyId = history.pendingHistoryRequest
        var row = {game_id: gameId, opponent_name: "Opponent", variant: "atomic", review_supported: false}
        if (data.outcome !== "unsupported")
            endpoint.reply({type: "GameHistory", request_id: historyId, games: [row]})
        var fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var tree = {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: fen}]}]}
        app.rememberVariationDraft("line", {gameId: gameId, revision: 1, requestId: null,
            game: {game_id: gameId, variant: data.outcome === "setup" ? "fromPosition" : "standard"},
            variations: tree, error: ""})
        var recover = findChild(app, "variationRecoveryButton")
        var before = gameMoveRequests().length
        app.gameExportRetryAt = Date.now() + 5000
        verify(!recover.enabled)
        app.reopenVariationDraft(gameId)
        compare(gameMoveRequests().length, before)
        app.gameExportRetryAt = 0
        verify(recover.visible && recover.enabled)
        recover.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, gameId)
        compare(request.requires_initial_fen === true, data.outcome === "setup")
        var archive = {type: "GameMoves", request_id: request.request_id, game_id: gameId, moves: [],
                       fens: [startFen], variation_storage: true, line_hash: "line"}
        endpoint.reply(Object.assign({}, archive, {game_id: "another1"}))
        compare(screen.item, history)
        if (data.outcome === "setup") {
            endpoint.reply(Object.assign({}, archive, {initial_fen_inferred: true}))
            compare(screen.item, history)
            verify(history.errorMessage.indexOf("starting position") >= 0)
            verify(recover.visible)
            return
        }
        if (data.outcome === "unsupported") {
            endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                            message: "Could not replay this game. Try again or export its PGN.", pgn_fallback: true})
            var exportAction = findChild(history, "historyDraftExportPgn")
            verify(exportAction.visible && exportAction.enabled)
            compare(exportAction.text, "Export PGN")
            // Nothing was exported yet, so the wait names the export.
            app.gameExportRetryAt = Date.now() + 60000
            verify(!exportAction.enabled)
            compare(exportAction.text, "Export available shortly")
            app.gameExportRetryAt = Date.now() + 50
            tryCompare(exportAction, "enabled", true)
            endpoint.reply({type: "GameHistory", request_id: historyId, games: [
                Object.assign({}, row, {variant: "standard", review_supported: true})]})
            verify(exportAction.visible)
            exportAction.clicked()
            var exportDialog = findChild(app, "pgnExportDialog")
            verify(exportDialog.visible)
            compare(exportDialog.gameId, gameId)
            verify(recover.visible)
            return
        }
        if (data.outcome === "standard") archive.archive_details = {variant: "standard"}
        endpoint.reply(archive)
        compare(screen.item.reviewVariations, tree)
        findChild(app, "topBarBackButton").clicked()
        compare(screen.item.games[0].review_supported, true)
        compare(screen.item.games[0].variant, data.outcome === "standard" ? "standard" : null)
    }

    function test_variationDraftWhileStorageIsUnavailable_data() {
        return [{tag: "after failure", retry: false, legacy: false, signout: false},
                {tag: "during retry", retry: true, legacy: false, signout: false},
                {tag: "sign-out", retry: false, legacy: false, signout: true},
                {tag: "legacy replay", retry: false, legacy: true, signout: false}]
    }

    function test_variationDraftWhileStorageIsUnavailable(data) {
        var game = "archive1"
        var reviewId = choose(game)
        var archive = {type: "GameMoves", request_id: reviewId, game_id: game,
                       moves: [], fens: [startFen], line_hash: "archive-line"}
        if (!data.legacy) archive.variation_storage = true
        endpoint.reply(archive)
        var review = screen.item
        var failure = {type: "ReviewVariationsLoadFailed", review_id: reviewId,
                       message: "Could not load saved variations."}
        if (!data.legacy) endpoint.reply(failure)
        compare(Object.keys(app.reviewVariationDrafts), [])

        review.beginExploration()
        endpoint.reply({type: "AnalysisPosition", request_id: review.pendingAnalysisRequestId,
                        requested_fen: startFen, fen: startFen, legal_moves: [{from: "e2", to: "e4"}]})
        verify(review.requestExplorationMove("e2", "e4"))
        var move = review.pendingAnalysisRequestId
        if (data.retry) review.loadSavedVariations()
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "AnalysisMove", request_id: move, from_fen: startFen, fen: afterE4,
                        san: "e4", legal_moves: []})
        compare(review.variationMoves, ["e4"])
        verify(!endpoint.sentMessages.some(function(msg) { return msg.type === "SaveReviewVariations" }))
        findChild(app, "topBarBackButton").clicked()

        var recover = findChild(app, "variationRecoveryButton")
        if (data.legacy) {
            verify(!recover.visible)
            compare(Object.keys(app.reviewVariationDrafts), [])
            return
        }
        verify(recover.visible)
        var draft = app.recoverableVariationDraft
        compare(draft.requestId, null)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: draft.revision})
        endpoint.reply(failure)
        compare(app.recoverableVariationDraft, draft)
        if (data.signout) {
            endpoint.reply({type: "TokenInvalid", reason: "Signed out"})
            endpoint.reply({type: "TokenVerified", username: "other"})
            verify(!recover.visible)
            compare(Object.keys(app.reviewVariationDrafts), [])
            return
        }

        recover.clicked()
        var reopened = gameMoveRequests().slice(-1)[0]
        endpoint.reply(Object.assign({}, archive, {request_id: reopened.request_id}))
        compare(screen.item.reviewVariations, draft.variations)
        endpoint.reply({type: "ReviewVariations", review_id: reopened.request_id,
                        variations: {positions: []}})
        var saved = endpoint.sentMessages.slice(-1)[0]
        compare(saved.type, "SaveReviewVariations")
        compare(saved.variations, draft.variations)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reopened.request_id, request_id: saved.request_id})
        compare(Object.keys(app.reviewVariationDrafts), [])
    }

    function test_cloudEvaluationKeepsEachPositionsRequestAndError_data() {
        return [{tag: "compact", viewport: 620}, {tag: "large", viewport: 954}]
    }

    function test_cloudEvaluationKeepsEachPositionsRequestAndError(data) {
        width = data.viewport
        var reviewId = choose("cloud-game")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: ["e4"], fens: [startFen, afterE4]})
        var review = screen.item
        review.requestCloudEvaluation()
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        review.goNext()
        review.requestCloudEvaluation()
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        verify(first.request_id !== second.request_id)
        var count = endpoint.sentMessages.length
        review.goPrev()
        compare(review.cloudEvaluationPhase, "pending")
        review.requestCloudEvaluation()
        compare(endpoint.sentMessages.length, count)

        var message = "Lichess returned a cloud evaluation for a different position. Try this position again."
        endpoint.reply({type: "CloudEvaluationFailed", requested_fen: afterE4,
                        request_id: second.request_id, message: message})
        endpoint.reply({type: "CloudEvaluation", requested_fen: startFen,
                        request_id: first.request_id, evaluation: {depth: 24, knodes: 50, eval_cp: 10}})
        compare(review.currentCloudEvaluation().depth, 24)
        review.goNext()
        var notice = findChild(review, "reviewCloudNotice")
        verify(notice.visible)
        compare(notice.text, message)
        compare(notice.textFormat, Text.PlainText)
        verify(!notice.truncated)
        verify(notice.contentWidth <= notice.width)
        verify(review.canRequestCloudEvaluation)

        review.requestCloudEvaluation()
        var retry = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluationUnavailable", requested_fen: afterE4, request_id: second.request_id})
        compare(review.cloudEvaluationPhase, "pending")
        endpoint.reply({type: "CloudEvaluationUnavailable", requested_fen: afterE4, request_id: retry.request_id})
        compare(review.cloudEvaluationPhase, "unavailable")
    }

    function test_cloudCooldownBlocksRetriesAcrossPositionsAndReviews_data() {
        return [
            {tag: "rate limit", message: "Lichess is limiting cloud evaluations."},
            {tag: "maintenance", message: "Lichess cloud evaluations are temporarily unavailable."}
        ]
    }

    function test_cloudCooldownBlocksRetriesAcrossPositionsAndReviews(data) {
        var reviewId = choose("rate-limited-cloud")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: ["e4"], fens: [startFen, afterE4]})
        var review = screen.item
        review.requestCloudEvaluation()
        var cached = endpoint.sentMessages.slice(-1)[0]
        endpoint.reply({type: "CloudEvaluation", request_id: cached.request_id, requested_fen: startFen,
                        evaluation: {depth: 24, knodes: 50, eval_cp: 10}})
        review.goNext()
        review.requestCloudEvaluation()
        var limited = endpoint.sentMessages.slice(-1)[0]
        var waitStarted = Date.now()
        var delay = 5000000000
        endpoint.reply({type: "CloudEvaluationFailed", request_id: limited.request_id,
                        requested_fen: afterE4, message: data.message,
                        retry_after_ms: delay})
        verify(!review.canRequestCloudEvaluation)
        compare(review.cloudEvaluationLabel(), data.message)
        var deadline = app.cloudEvaluationRetryAt
        verify(deadline >= waitStarted + delay && deadline <= Date.now() + delay)
        review.goPrev()
        endpoint.reply({type: "CloudEvaluationFailed", request_id: limited.request_id,
                        requested_fen: afterE4, message: "Try again later.", retry_after_ms: 1})
        compare(app.cloudEvaluationRetryAt, deadline)
        compare(review.currentCloudEvaluation().depth, 24)

        var count = endpoint.sentMessages.length
        review.requestCloudEvaluation()
        compare(endpoint.sentMessages.length, count)
        review.requestOpeningStatistics()
        compare(endpoint.sentMessages.slice(-1)[0].type, "RequestOpeningExplorer")

        findChild(app, "topBarBackButton").clicked()
        reviewId = choose("another-cloud-review")
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen]})
        review = screen.item
        verify(!review.canRequestCloudEvaluation)
        compare(review.cloudEvaluationLabel(), data.message)
        review.showReviewOptions = true
        var button = findChild(review, "requestCloudEvaluationButton")
        verify(button.visible && !button.enabled)
        compare(button.text, "Cloud evaluation paused")
        count = endpoint.sentMessages.length
        review.requestCloudEvaluation()
        compare(endpoint.sentMessages.length, count)

        app.cloudEvaluationRetryAt = Date.now() + 50
        tryVerify(function() { return button.enabled })
        compare(review.cloudEvaluationLabel(), "")
        verify(button.visible)
        button.clicked()
        var resumed = endpoint.sentMessages.slice(-1)[0]
        compare(resumed.type, "RequestCloudEvaluation")
        compare(resumed.review_id, reviewId)
        compare(resumed.fen, startFen)
    }

    function test_cloudLinePagesEveryMoveWithoutChangingTheBoard_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro", width: 1620, height: 2160}
        ]
    }

    function test_cloudLinePagesEveryMoveWithoutChangingTheBoard(data) {
        width = data.width
        height = data.height
        var base = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 37"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 38"
        var requestId = choose("paged-cloud-line")
        endpoint.reply({type: "GameMoves", request_id: requestId, fens: [base, afterE5], moves: ["e5"]})
        var review = screen.item
        var open = findChild(review, "cloudBestLineButton")
        verify(!open.visible)
        review.requestCloudEvaluation()
        var cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var moves = []
        for (var index = 0; index < 12; index++) moves = moves.concat(["Nc6", "Nf3", "Nb8", "Ng1"])
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 38, knodes: 42000, eval_cp: 55, best_line: moves}})
        verify(open.visible)
        verify(waitForRendering(review))
        var square = findChild(review, "boardSquare-a8")
        var boardOrigin = square.mapToItem(review, 0, 0)
        mouseClick(open, open.width / 2, open.height / 2)
        var dialog = findChild(review, "cloudBestLineDialog")
        verify(dialog && dialog.visible)
        var pager = findChild(dialog, "dialogPager")
        var close = findChild(dialog, "closeCloudBestLineButton")
        tryVerify(function() { return pager.pageCount > 1 })
        compare(pager.currentPage, 1)
        var seen = {}
        var rows = []
        function collectRows(item) {
            if (item.objectName === "cloudMoveRow") rows.push(item)
            for (var i = 0; i < item.children.length; i++) collectRows(item.children[i])
        }
        collectRows(pager)
        compare(rows.length, 25)
        var next = findChild(pager, "pageDownButton")
        for (var page = 1; page <= pager.pageCount; page++) {
            verify(close.visible)
            var closeY = close.mapToItem(review, 0, 0).y
            verify(closeY >= 0 && closeY + close.height <= review.height)
            for (var row = 0; row < rows.length; row++) {
                var item = rows[row]
                var y = item.mapToItem(pager, 0, 0).y
                if (y < -0.5 || y + item.height > pager.pageHeight + 0.5) continue
                compare(item.moveNumber, 37 + row)
                var white = moves[row * 2 - 1]
                var black = moves[row * 2]
                if (white) compare(item.whiteMove.san, white)
                else compare(item.whiteMove, null)
                if (black) compare(item.blackMove.san, black)
                else compare(item.blackMove, null)
                verify(!item.selectionEnabled)
                seen[row] = true
            }
            if (page < pager.pageCount) mouseClick(next, next.width / 2, next.height / 2)
        }
        compare(Object.keys(seen).length, rows.length)
        compare(pager.currentPage, pager.pageCount)
        mouseClick(close, close.width / 2, close.height / 2)
        tryVerify(function() { return findChild(review, "cloudBestLineDialog") === null })
        compare(review.currentFen(), base)
        compare(square.mapToItem(review, 0, 0), boardOrigin)

        mouseClick(open, open.width / 2, open.height / 2)
        dialog = findChild(review, "cloudBestLineDialog")
        compare(findChild(dialog, "dialogPager").currentPage, 1)
        review.goNext()
        compare(review.currentFen(), afterE5)
        verify(!open.visible)
        tryVerify(function() { return findChild(review, "cloudBestLineDialog") === null })
        review.requestCloudEvaluation()
        cloud = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "CloudEvaluation", request_id: cloud.request_id, requested_fen: cloud.fen,
                        evaluation: {depth: 19, knodes: 50, eval_cp: 10, best_line: []}})
        compare(review.cloudEvaluationPhase, "ready")
        verify(!open.visible)
        review.goPrev()
        verify(open.visible)
        verify(!review.showCloudLine)
    }

    function test_boardOnlyOpensFromAScreenThatExpectsPlay() {
        choose("selected-review")
        endpoint.reply({type: "GameStarted", game_id: "background", from_realtime_lobby: true})
        endpoint.reply(boardState("background"))
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        verify(screen.item.openingReview)

        app.navigateTo("SeekScreen.qml")
        endpoint.reply({type: "GameStarted", game_id: "background", from_realtime_lobby: true})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        screen.item.submitComputerGame()
        var computerRequest = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameStarted", game_id: "external-ai", from_realtime_lobby: false})
        endpoint.reply(boardState("external-ai"))
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply({type: "ComputerGameCreated", game_id: "requested", request_id: computerRequest})
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "requested"})
        endpoint.reply(boardState("previous"))
        compare(screen.item.gameId, "")
        endpoint.reply(boardState("requested"))
        compare(screen.item.gameId, "requested")
    }

    function test_onlyAnActionReplyForThisBoardChangesItsState() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("active")
        endpoint.reply(boardState("active"))
        screen.item.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.expected_game_id, "active")
        verify(request.request_id > 0)

        endpoint.reply({type: "GameActionCompleted", game_id: "previous", action: "AddTime",
                        request_id: request.request_id, seconds: 15})
        compare(screen.item.pendingGameAction, "AddTime")
        compare(screen.item.statusText, "")
        endpoint.reply({type: "OpponentGone", game_id: "previous", gone: true})
        verify(!screen.item.opponentGone)
        endpoint.reply({type: "MoveRejected", game_id: "previous", reason: "old move"})
        compare(screen.item.statusText, "")

        endpoint.reply({type: "GameActionFailed", game_id: "active", action: "AddTime",
                        request_id: request.request_id, message: "try again"})
        compare(screen.item.pendingGameAction, "")
        compare(screen.item.statusText, "try again")
    }

    function test_gameActionCooldownSurvivesAnotherBoardAndLeavesMovesAvailable_data() {
        return [
            {tag: "rate limit", notice: "Lichess is limiting game actions. Try again shortly."},
            {tag: "maintenance", wait_reason: "unavailable",
             notice: "Lichess game actions are temporarily unavailable. Try again shortly."}
        ]
    }

    function test_gameActionCooldownSurvivesAnotherBoardAndLeavesMovesAvailable(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.position_id = 20
        snapshot.legal_moves = [{from: "e2", to: "e4"}]
        snapshot.can_offer_draw = true
        endpoint.reply(snapshot)
        var board = screen.item
        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var cooldown = findChild(app, "gameActionCooldown")
        var waitMs = 5000000000
        var before = Date.now()
        endpoint.reply({type: "GameActionCooldown", retry_after_ms: waitMs, wait_reason: data.wait_reason})
        compare(board.pendingGameAction, "AddTime")
        endpoint.reply({type: "GameActionFailed", game_id: "active", action: "AddTime",
                        request_id: request.request_id, message: data.notice,
                        retry_after_ms: waitMs, wait_reason: data.wait_reason})
        verify(cooldown.retryAt >= before + waitMs)
        verify(cooldown.retryAt <= Date.now() + waitMs)
        compare(cooldown.interval, 2147483647)
        compare(board.pendingGameAction, "")
        compare(board.gameActionsLabel(), "Actions paused")
        verify(findChild(app, "topBarBackButton").visible)
        board.showGameActions = true
        var notice = findChild(board, "gameActionCooldownNotice")
        verify(notice && notice.visible)
        compare(notice.text, data.notice)
        var draw = findChild(board, "drawOfferAction")
        verify(draw && draw.visible && !draw.enabled)
        var sent = endpoint.sentMessages.length
        board.requestOfferAction("Draw", "offer")
        compare(endpoint.sentMessages.length, sent)
        board.showGameActions = false
        board.onBoardGesture("e2", "e4")
        compare(endpoint.sentMessages[sent].type, "MakeMove")

        app.navigateTo("HomeScreen.qml")
        app.openGame("next")
        snapshot.game_id = "next"
        snapshot.position_id = 30
        endpoint.reply(snapshot)
        board = screen.item
        verify(board.gameActionCoolingDown)
        endpoint.reply({type: "GameActionCooldown", retry_after_ms: 5000,
                        wait_reason: data.wait_reason ? undefined : "unavailable"})
        board.showGameActions = true
        compare(findChild(board, "gameActionCooldownNotice").text, data.notice)
        sent = endpoint.sentMessages.length
        cooldown.retryAt = Date.now() + 50
        tryCompare(board, "gameActionCoolingDown", false)
        compare(endpoint.sentMessages.length, sent)
        compare(board.gameActionsLabel(), "Actions")
        board.requestOfferAction("Draw", "offer")
        var fresh = endpoint.sentMessages[sent]
        compare(fresh.type, "DrawAction")
        compare(fresh.expected_game_id, "next")
        compare(fresh.expected_position_id, 30)
    }

    function test_gameActionCooldownDisarmsConfirmationAndKeepsBoardTools_data() {
        return test_gameActionCooldownSurvivesAnotherBoardAndLeavesMovesAvailable_data()
    }

    function test_gameActionCooldownDisarmsConfirmationAndKeepsBoardTools(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.can_offer_draw = true
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        var draw = findChild(board, "drawOfferAction")
        var primary = findChild(draw, "confirmActionPrimary")
        verify(primary && primary.enabled)
        primary.clicked()
        verify(draw.armed)

        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "GameActionFailed", game_id: "previous", action: "Draw", request_id: 90,
                        message: data.notice, retry_after_ms: 265, wait_reason: data.wait_reason})
        verify(!draw.armed && !primary.enabled)
        verify(findChild(board, "closeGameActionsButton").enabled)
        compare(findChild(board, "gameActionCooldownNotice").text, data.notice)
        tryCompare(board, "gameActionCoolingDown", false)
        verify(primary.enabled && !draw.armed)
        compare(endpoint.sentMessages.length, sent)
    }

    // In correspondence, Lichess's Give time restarts the opponent's turn with
    // the game's full days per move (lila Moretimer); the action and its
    // result say so instead of 15 seconds, also for a gift still posting when
    // the board reopens. Reopened after the opponent has moved, the board no
    // longer knows the days but still never speaks of seconds. A clock game
    // keeps the 15 s gift.
    function test_aCorrespondenceGiftResetsTheOpponentsDays_data() {
        return [{tag: "three days", days: 3, label: "3 days", notice: "Opponent's clock reset to 3 days"},
                {tag: "one day", days: 1, label: "1 day", notice: "Opponent's clock reset to 1 day"},
                {tag: "posting when the board reopens", days: 3, label: "3 days", reopen: true,
                 notice: "Opponent's clock reset to 3 days"},
                {tag: "posting when a one-day board reopens", days: 1, label: "1 day", reopen: true,
                 notice: "Opponent's clock reset to 1 day"},
                {tag: "reopened after the opponent moved", days: 3, label: "3 days", reopen: true,
                 opponentMoved: true, notice: "Opponent's clock reset"},
                {tag: "a clock game", days: 0, notice: "15 seconds added to opponent"}]
    }

    function test_aCorrespondenceGiftResetsTheOpponentsDays(data) {
        app.openGame("corrA")
        var state = data.days ? correspondenceState("corrA", {turn: "black", legal_moves: [], can_give_time: true,
                                                              give_time_resets_days: data.days})
                              : Object.assign(boardState("corrA"), {can_give_time: true, game_stream_connected: true})
        endpoint.reply(state)
        var board = screen.item
        board.showGameActions = true
        var gift = findChild(board, "giveTimeAction")
        verify(gift && gift.visible)
        compare(gift.actionText, data.days ? "Reset opponent's clock to " + data.label : "Give opponent 15s")
        compare(gift.confirmText, data.days ? "Confirm reset to " + data.label : "Confirm 15s gift")
        gift.confirmed()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "AddTime")
        compare(request.seconds, 15)
        if (data.reopen) {
            app.navigateTo("HomeScreen.qml")
            app.openGame("corrA")
            // Once the opponent has moved it is our turn: no gift, no days.
            if (data.opponentMoved) state = correspondenceState("corrA", {turn: "white", can_give_time: false})
            state.pending_game_action = {action: "AddTime", request_id: request.request_id, seconds: 15}
            endpoint.reply(state)
            board = screen.item
            compare(board.pendingGameAction, "AddTime")
        }
        endpoint.reply({type: "GameActionCompleted", game_id: "corrA", action: "AddTime",
                        request_id: request.request_id, seconds: 15})
        compare(board.boardNotice.text, data.notice)
        // The gift is told after the live line, and through a board at the
        // same position.
        verify(board.topStatusText().indexOf(" · " + data.notice) > 0, board.topStatusText())
        var again = Object.assign({}, state)
        delete again.pending_game_action
        endpoint.reply(again)
        compare(board.boardNotice === null ? "" : board.boardNotice.text, data.notice)
    }

    // Lichess gives nothing until the opponent has used an hour of their turn,
    // and no board marks the hour: when the backend's give_time_available_in_ms
    // lapses the board asks for the backend's own board, which brings the gift
    // back. A newer board restarts or ends the wait.
    function test_aCorrespondenceGiftReturnsOnceTheOpponentHasUsedAnHour_data() {
        return [{tag: "the wait lapses", next: null, shown: true},
                {tag: "the wait lapses in a one-day game", next: null, shown: true, days: 1},
                {tag: "a wait of a millisecond lapses", next: null, shown: true, waitMs: 1},
                {tag: "a newer board restarts it", shown: false, waiting: true,
                 next: {turn: "black", legal_moves: [], can_give_time: false, give_time_resets_days: 3,
                        give_time_available_in_ms: 600000}},
                {tag: "a newer board without the wait", shown: false,
                 next: {turn: "black", legal_moves: [], can_give_time: false, give_time_resets_days: 3}},
                {tag: "the opponent moves first", shown: false, next: {turn: "white", can_give_time: false}},
                {tag: "the game ends first", shown: false,
                 next: {turn: "black", legal_moves: [], can_give_time: false, outcome: {result: "black", reason: "Resignation"}}},
                {tag: "an unavailable final position ends it", shown: false,
                 finish: {type: "FinalPositionUnavailable", game_id: "corrA", review_supported: true,
                          your_color: "white", outcome: {result: "white", reason: "Resignation"}}},
                // Nothing to give in a finished game: the lapse asks for no board.
                {tag: "it lapses while the final position is awaited", shown: false, finished: true}]
    }

    function test_aCorrespondenceGiftReturnsOnceTheOpponentHasUsedAnHour(data) {
        var days = data.days || 3
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA", {turn: "black", legal_moves: [], can_give_time: false,
                                                     give_time_resets_days: days,
                                                     give_time_available_in_ms: data.waitMs || 200}))
        var board = screen.item
        board.showGameActions = true
        var gift = findChild(board, "giveTimeAction")
        verify(gift && !gift.visible)
        function snapshotRequests() {
            return Array.prototype.filter.call(endpoint.sentMessages, function(message) {
                return message.type === "RequestBoardSnapshot" && message.game_id === "corrA"
            }).length
        }
        if (data.next) endpoint.reply(correspondenceState("corrA", data.next))
        if (data.finish) {
            endpoint.reply(data.finish)
            verify(board.gameOver && !findChild(board, "giveTimeWait").running)
        }
        if (data.finished) {
            endpoint.reply({type: "GameFinished", game_id: "corrA"})
            verify(board.awaitingFinalPosition && !board.gameplayAvailable)
        }
        if (data.shown) {
            tryVerify(function() { return snapshotRequests() === 1 })
            verify(!gift.visible)
            endpoint.reply(correspondenceState("corrA", {turn: "black", legal_moves: [], can_give_time: true,
                                                         give_time_resets_days: days}))
            verify(gift.visible)
            compare(gift.actionText, "Reset opponent's clock to " + (days === 1 ? "1 day" : days + " days"))
        } else {
            wait(400)
            verify(!gift.visible)
            compare(snapshotRequests(), 0)
            compare(findChild(board, "giveTimeWait").running, data.waiting === true)
        }
    }

    // The opponent's hour runs while the tablet sleeps, which Qt's timers do
    // not count: the first look after waking finds it over by the clock and
    // asks for the backend's board, and a look before the hour waits on. A
    // clock set forward looks the same here; the backend's board, on a clock
    // that counts sleep and no setting, gives the rest of the wait.
    // The wait's timer runs at most a minute at a time, and a clock set back
    // holds the steady time still: a timer that fires with time left counts
    // on rather than stopping, and asks for the board once the wait is over.
    function test_aGiftWaitFiredWithTimeLeftCountsOn() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA", {turn: "black", legal_moves: [], can_give_time: false,
                                                     give_time_resets_days: 3, give_time_available_in_ms: 200}))
        var giftWait = findChild(screen.item, "giveTimeWait")
        verify(giftWait.running)
        compare(giftWait.interval, 200)
        function snapshotRequests() {
            return Array.prototype.filter.call(endpoint.sentMessages, function(message) {
                return message.type === "RequestBoardSnapshot" && message.game_id === "corrA"
            }).length
        }
        wait(500)
        verify(giftWait.running)
        compare(snapshotRequests(), 0)
        wall += 200
        tryCompare(giftWait, "running", false)
        compare(snapshotRequests(), 1)
    }

    function test_theGiftWaitCountsTheTabletsSleep_data() {
        return [{tag: "slept past the hour", sleptMs: 3000001, lapsed: true, leftMs: 0},
                {tag: "slept part of it", sleptMs: 1200000, lapsed: false, leftMs: 0},
                {tag: "the clock was set forward", sleptMs: 7200000, lapsed: true, leftMs: 2940000}]
    }

    function test_theGiftWaitCountsTheTabletsSleep(data) {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA", {turn: "black", legal_moves: [], can_give_time: false,
                                                     give_time_resets_days: 3, give_time_available_in_ms: 3000000}))
        var board = screen.item
        board.showGameActions = true
        var gift = findChild(board, "giveTimeAction")
        var giftWait = findChild(board, "giveTimeWait")
        verify(giftWait.running && !gift.visible)
        compare(giftWait.interval, 60000)
        function snapshotRequests() {
            return Array.prototype.filter.call(endpoint.sentMessages, function(message) {
                return message.type === "RequestBoardSnapshot" && message.game_id === "corrA"
            }).length
        }
        // Asleep: the wall clock moves on, and the minute's count runs out
        // only after waking.
        wall += data.sleptMs
        giftWait.triggered()
        verify(!gift.visible)
        compare(snapshotRequests(), data.lapsed ? 1 : 0)
        compare(giftWait.running, !data.lapsed)
        if (!data.lapsed) {
            compare(giftWait.interval, 60000)
            wall += 3000000 - data.sleptMs - 30000
            giftWait.triggered()
            compare(snapshotRequests(), 0)
            compare(giftWait.interval, 30000)
            wall += 30000
            giftWait.triggered()
            compare(snapshotRequests(), 1)
            verify(!giftWait.running)
        }
        var reply = {turn: "black", legal_moves: [], can_give_time: data.leftMs === 0, give_time_resets_days: 3}
        if (data.leftMs > 0) reply.give_time_available_in_ms = data.leftMs
        endpoint.reply(correspondenceState("corrA", reply))
        compare(gift.visible, data.leftMs === 0)
        compare(giftWait.running, data.leftMs > 0)
        if (data.leftMs > 0) {
            compare(giftWait.interval, 60000)
            wall += data.leftMs
            giftWait.triggered()
            compare(snapshotRequests(), 2)
        } else {
            compare(gift.actionText, "Reset opponent's clock to 3 days")
        }
    }

    function test_pendingBoardActionSurvivesReopenAndRejectsOldReplies() {
        app.openGame("active")
        var snapshot = boardState("active")
        endpoint.reply(snapshot)
        screen.item.requestGameAction({type: "AddTime", seconds: 30}, "AddTime")
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(first > 0)
        app.navigateTo("HomeScreen.qml")
        app.openGame("active")
        snapshot.pending_game_action = {action: "AddTime", request_id: first, seconds: 30}
        endpoint.reply(snapshot)
        compare(screen.item.gameActionsLabel(), "Working…")
        var messageCount = endpoint.sentMessages.length
        screen.item.requestGameAction({type: "AddTime", seconds: 30}, "AddTime")
        compare(endpoint.sentMessages.length, messageCount)

        endpoint.reply({type: "GameActionCompleted", game_id: "active", action: "AddTime",
                        request_id: first, seconds: 30})
        compare(screen.item.gameActionsLabel(), "Actions")
        compare(screen.item.statusText, "30 seconds added to opponent")
        screen.item.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(second > first)
        endpoint.reply({type: "GameActionFailed", game_id: "active", action: "AddTime",
                        request_id: first, message: "old error"})
        endpoint.reply({type: "GameActionCompleted", game_id: "active", action: "Berserk",
                        request_id: second})
        compare(screen.item.gameActionsLabel(), "Working…")
        compare(screen.item.statusText, "")

        endpoint.finishGame("active", "draw", "Agreement")
        compare(screen.item.gameActionsLabel(), "Game over")
        endpoint.reply({type: "GameActionCompleted", game_id: "active", action: "AddTime",
                        request_id: second, seconds: 15})
        compare(screen.item.statusText, "Draw · Agreement")
    }

    // The Actions button stands out only when it has something to say: an
    // action on its way, the opponent's offer, the opponent gone, or the
    // game over. A plain live game leaves it plain.
    function test_theActionsButtonStandsOutOnlyWithSomethingToSay_data() {
        return [{tag: "a plain live game", highlighted: false},
                {tag: "an action on its way", sendAction: true, highlighted: true},
                {tag: "the opponent's draw offer", flag: "draw_offered_by_opponent", highlighted: true},
                {tag: "the opponent's takeback offer", flag: "takeback_offered_by_opponent", highlighted: true},
                {tag: "the opponent gone", departure: true, highlighted: true},
                {tag: "the game over", finish: true, highlighted: true}]
    }

    function test_theActionsButtonStandsOutOnlyWithSomethingToSay(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.game_stream_connected = true
        if (data.flag) snapshot[data.flag] = true
        if (data.departure) snapshot.opponent_departure = {claim_win_in_seconds: 12}
        endpoint.reply(snapshot)
        var board = screen.item
        if (data.sendAction) {
            board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
            compare(board.gameActionsLabel(), "Working…")
        }
        if (data.finish) {
            endpoint.finishGame("active", "draw", "Agreement")
            board.showGameOverDialog = false
        }
        var actions = findChild(board, "boardGameActionsButton")
        verify(actions.visible)
        compare(actions.highlighted, data.highlighted)
    }

    // Berserk is in Actions only where Lichess says it can be had
    // (can_berserk: an arena game before your first move), and goes once
    // it is had.
    function test_berserkIsOfferedOnlyWhereLichessAllowsIt_data() {
        return [{tag: "allowed", canBerserk: true}, {tag: "not said", canBerserk: undefined},
                {tag: "refused", canBerserk: false}]
    }

    function test_berserkIsOfferedOnlyWhereLichessAllowsIt(data) {
        app.openGame("arena")
        var snapshot = boardState("arena")
        snapshot.game_stream_connected = true
        if (data.canBerserk !== undefined) snapshot.can_berserk = data.canBerserk
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        function berserkAction(item) {
            if (item.actionText === "Berserk (halve clock)") return item
            for (var i = 0; i < item.children.length; i++) {
                var found = berserkAction(item.children[i])
                if (found) return found
            }
            return null
        }
        var berserk = berserkAction(findChild(board, "gameActionsLoader").item)
        verify(berserk !== null)
        compare(berserk.visible, data.canBerserk === true)
        compare(board.canBerserk, data.canBerserk === true)
        if (!data.canBerserk) return
        board.requestGameAction({type: "Berserk"}, "Berserk")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "Berserk")
        endpoint.reply({type: "GameActionCompleted", game_id: "arena", action: "Berserk",
                        request_id: request.request_id})
        verify(!berserk.visible)
        // Once had it is no longer offered, and it is told after the live
        // line, through a board at the same position.
        verify(!board.canBerserk)
        compare(board.boardNotice.text, "Berserk activated")
        verify(board.topStatusText().indexOf(" · Berserk activated") > 0, board.topStatusText())
        endpoint.reply(Object.assign({}, snapshot, {can_berserk: false}))
        compare(board.boardNotice === null ? "" : board.boardNotice.text, "Berserk activated")
    }

    // lila refuses a Berserk once both players have moved, in bare words
    // ("Cannot berserk"): a reply that crossed the request is the usual
    // cause, and the board says so; with a move still to come it says only
    // that Lichess did not allow it.
    function test_aBerserkRefusedSaysWhy_data() {
        return [{tag: "reply crossed", replied: true, text: "Too late to Berserk: both players have moved."},
                {tag: "before a reply", replied: false, text: "Lichess didn't allow Berserk in this game."}]
    }

    function test_aBerserkRefusedSaysWhy(data) {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame("arena")
        var snapshot = boardState("arena")
        snapshot.game_stream_connected = true
        snapshot.fen = afterE4
        snapshot.turn = "black"
        snapshot.position_history = [startFen, afterE4]
        snapshot.move_history = ["e4"]
        snapshot.can_berserk = true
        endpoint.reply(snapshot)
        var board = screen.item
        verify(board.canBerserk)
        board.requestGameAction({type: "Berserk"}, "Berserk")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "Berserk")
        if (data.replied) {
            endpoint.reply(Object.assign({}, snapshot, {
                fen: afterE5, turn: "white", position_history: [startFen, afterE4, afterE5],
                move_history: ["e4", "e5"], can_berserk: false}))
            compare(board.moveHistory.length, 2)
        }
        endpoint.reply({type: "GameActionFailed", game_id: "arena", action: "Berserk",
                        request_id: request.request_id, message: "Cannot berserk"})
        compare(board.boardNotice.text, data.text)
        verify(board.topStatusText().indexOf(data.text) >= 0, board.topStatusText())
    }

    // Any other refused action keeps Lichess's own words.
    function test_anotherRefusedActionKeepsLichessWords() {
        app.openGame("arena")
        var snapshot = boardState("arena")
        snapshot.game_stream_connected = true
        snapshot.can_berserk = true
        endpoint.reply(snapshot)
        var board = screen.item
        board.requestGameAction({type: "Berserk"}, "Berserk")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameActionFailed", game_id: "arena", action: "Berserk",
                        request_id: request.request_id, message: "Not your game"})
        compare(board.boardNotice.text, "Not your game")
    }

    // Each game action Lichess gates is in Actions only where the board
    // says it may be used: a missing or false field leaves it out.
    function test_eachGatedActionShowsOnlyWhereLichessAllowsIt_data() {
        var actions = [{name: "Offer draw", flag: "can_offer_draw", control: "drawOfferAction"},
                       {name: "Offer takeback", flag: "can_offer_takeback", control: "offerTakebackButton"},
                       {name: "Give time", flag: "can_give_time", control: "giveTimeAction"},
                       {name: "Abort", flag: "can_abort", actionText: "Abort"}]
        var rows = []
        actions.forEach(function(action) {
            rows.push(Object.assign({tag: action.name + ", allowed", allowed: true}, action))
            rows.push(Object.assign({tag: action.name + ", not said"}, action))
            rows.push(Object.assign({tag: action.name + ", refused", allowed: false}, action))
        })
        return rows
    }

    function test_eachGatedActionShowsOnlyWhereLichessAllowsIt(data) {
        app.openGame("gated")
        var snapshot = boardState("gated")
        snapshot.game_stream_connected = true
        if (data.allowed !== undefined) snapshot[data.flag] = data.allowed
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        var menu = findChild(board, "gameActionsLoader").item
        function byText(item) {
            if (item.actionText === data.actionText) return item
            for (var i = 0; i < item.children.length; i++) {
                var found = byText(item.children[i])
                if (found) return found
            }
            return null
        }
        var control = data.control ? findChild(menu, data.control) : byText(menu)
        verify(control !== null)
        compare(control.visible, data.allowed === true)
    }

    // No board says a declined takeback may be offered again: the board's
    // own timer brings the offer back when Lichess's wait runs out, even a
    // wait of a millisecond, or the 0 the backend sends for less. A newer
    // board's wait replaces the one running.
    function test_theTakebackOfferReturnsWhenItsWaitRunsOut_data() {
        return [{tag: "a wait of 200 ms", waitMs: 200, back: true},
                {tag: "a wait of a millisecond", waitMs: 1, back: true},
                {tag: "a wait under a millisecond, sent as 0", waitMs: 0, back: true},
                {tag: "a newer board's longer wait", waitMs: 200, nextWaitMs: 600000, back: false}]
    }

    function test_theTakebackOfferReturnsWhenItsWaitRunsOut(data) {
        app.openGame("gated")
        var snapshot = boardState("gated")
        snapshot.game_stream_connected = true
        snapshot.can_offer_takeback = false
        snapshot.takeback_available_in_ms = data.waitMs
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        var offer = findChild(findChild(board, "gameActionsLoader").item, "offerTakebackButton")
        verify(offer !== null && !offer.visible)
        if (data.nextWaitMs)
            endpoint.reply(Object.assign({}, snapshot, {takeback_available_in_ms: data.nextWaitMs}))
        if (data.back) {
            tryVerify(function() { return offer.visible })
        } else {
            wait(400)
            verify(!offer.visible)
        }
    }

    // A refused game action with a wait says why where waits are shown, even
    // a wait the backend rounded up to a millisecond; one without a wait is
    // told on the status line. An answer naming another game is not this
    // request's.
    function test_aRefusedGameActionWithAWaitLeavesTheStatusLine_data() {
        return [{tag: "without a wait", notice: "Gift refused."},
                {tag: "with a wait of a millisecond", retry: 1, notice: ""},
                {tag: "with a wait of 0 ms, which is no wait", retry: 0, notice: "Gift refused."},
                {tag: "with a long wait", retry: 30000, notice: ""},
                {tag: "for another game", otherGame: true, notice: ""}]
    }

    function test_aRefusedGameActionWithAWaitLeavesTheStatusLine(data) {
        app.openGame("active")
        endpoint.reply(boardState("active"))
        var board = screen.item
        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "AddTime")
        var failure = {type: "GameActionFailed", game_id: data.otherGame ? "other001" : "active", action: "AddTime",
                       request_id: request.request_id, message: "Gift refused."}
        if (data.retry !== undefined) failure.retry_after_ms = data.retry
        endpoint.reply(failure)
        compare(board.pendingActionRequest === null, !data.otherGame)
        compare(board.boardNotice === null ? "" : board.boardNotice.text, data.notice)
    }

    // Stream words for a finished board's own game no longer reach it, but
    // those for a game being opened over it do: its reconnecting, then its
    // refusal, which ends the reconnecting.
    function test_streamWordsReachTheGameBeingOpenedOverAFinishedBoard() {
        app.openGame("over0001")
        var finished = boardState("over0001")
        finished.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(finished)
        var board = screen.item
        verify(board.gameOver)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "over0001"})
        verify(!board.streamReconnecting)
        endpoint.reply({type: "GameStreamFailed", game_id: "over0001", message: "Gone"})
        compare(board.streamFailure, null)
        app.openGame("next0001")
        compare(screen.item, board)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "next0001"})
        verify(board.streamReconnecting)
        endpoint.reply({type: "GameStreamFailed", game_id: "next0001", message: "Game unavailable"})
        verify(board.streamFailure !== null)
        compare(board.streamFailure.gameId, "next0001")
        verify(!board.streamReconnecting)
    }

    // A board after a gap keeps no history before it: its own position is
    // the start, and its check is the start's.
    function test_aBoardAfterAGapTakesItsOwnCheckAsTheStarts_data() {
        return [{tag: "in check", fen: "4k3/8/8/8/8/8/8/4K2r w - - 0 3", inCheck: true},
                {tag: "not in check", fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 3", inCheck: false}]
    }

    function test_aBoardAfterAGapTakesItsOwnCheckAsTheStarts(data) {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        app.openGame("gapped01")
        var snapshot = Object.assign(boardState("gapped01"), {
            position_id: 10, fen: afterE4, turn: "black", position_history: [startFen, afterE4],
            move_history: ["e4"], capture_history: [], initial_in_check: false
        })
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.initialInCheck, false)
        endpoint.reply(Object.assign({}, snapshot, {
            position_id: 12, previous_position_id: 11, fen: data.fen, turn: "white", in_check: data.inCheck,
            position_history: null, move_history: null, capture_history: null, initial_in_check: undefined
        }))
        verify(board.moveHistoryIncomplete)
        compare(board.positionHistory, [data.fen])
        compare(board.initialInCheck, data.inCheck)
    }

    // After a gap, Moves says the earlier moves are missing rather than
    // that there are none.
    function test_movesSaysEarlierMovesAreUnavailableAfterAGap() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame("gapped02")
        var snapshot = Object.assign(boardState("gapped02"), {
            position_id: 10, fen: afterE4, turn: "black", position_history: [startFen, afterE4],
            move_history: ["e4"], capture_history: []
        })
        endpoint.reply(snapshot)
        var board = screen.item
        board.showMoves = true
        var empty = findChild(findChild(board, "moveHistoryLoader").item, "boardMoveHistoryEmpty")
        verify(!empty.visible)
        endpoint.reply(Object.assign({}, snapshot, {
            position_id: 12, previous_position_id: 11, fen: afterE5, turn: "white",
            position_history: null, move_history: null, capture_history: null
        }))
        verify(board.moveHistoryIncomplete)
        verify(empty.visible)
        compare(empty.text, "Earlier moves unavailable")
    }

    // A live board dates each capture by its ply for Review, from the
    // history's own captures on; a move that takes nothing adds none.
    function test_aLiveBoardDatesItsCapturesForReview() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterD5 = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var afterCapture = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        var afterNf6 = "rnbqkb1r/ppp1pppp/5n2/3P4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 1 3"
        app.openGame("captures1")
        var snapshot = Object.assign(boardState("captures1"), {
            position_id: 10, fen: afterE4, turn: "black", position_history: [startFen, afterE4],
            move_history: ["e4"], capture_history: []
        })
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.captureHistory, [])
        function append(id, fen, turn, san, capture) {
            var next = Object.assign({}, snapshot, {
                position_id: id, previous_position_id: id - 1, fen: fen, turn: turn,
                position_history: null, move_history: null, capture_history: null, appended_move: san
            })
            if (capture) next.appended_capture = capture
            endpoint.reply(next)
        }
        append(11, afterD5, "white", "d5")
        compare(board.captureHistory, [])
        append(12, afterCapture, "black", "exd5", "bP")
        compare(board.captureHistory, [{ply: 3, piece: "bP"}])
        append(13, afterNf6, "white", "Nf6")
        compare(board.moveHistory, ["e4", "d5", "exd5", "Nf6"])
        compare(board.captureHistory, [{ply: 3, piece: "bP"}])
    }

    // A preview names its game: one for another game is not this board's,
    // even without a request to match.
    function test_aPreviewForAnotherGameIsIgnored() {
        app.openGame("active")
        endpoint.reply(boardState("active"))
        var board = screen.item
        verify(board.submitMove("e2", "e4", null))
        endpoint.reply({type: "MovePreview", game_id: "other001", turn: "black", last_move: ["d2", "d4"],
                        fen: "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1",
                        white_time_ms: 600000, black_time_ms: 600000, in_check: false})
        compare(board.previewFen, "")
        compare(board.fen, startFen)
    }

    // A backend that sends no initial_in_check still marks a start in
    // check: with only the start in the history, the shown position's
    // check is the start's.
    function test_aStartInCheckIsReadFromAnOlderBackendsBoard_data() {
        return [{tag: "in check", fen: "4k3/8/8/8/8/8/8/4K2r w - - 0 1", inCheck: true},
                {tag: "not in check", fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1", inCheck: false}]
    }

    function test_aStartInCheckIsReadFromAnOlderBackendsBoard(data) {
        app.openGame("olderBackend")
        var snapshot = boardState("olderBackend")
        snapshot.fen = data.fen
        snapshot.position_history = [data.fen]
        snapshot.in_check = data.inCheck
        endpoint.reply(snapshot)
        compare(screen.item.initialInCheck, data.inCheck)
    }

    // A move the backend appends carries no history, so the board keeps
    // what it knew of the start: stepping back to it shows the start's
    // check, or none.
    function test_anAppendedMoveKeepsTheStartsCheck_data() {
        return [{tag: "a start in check", fen: "4k3/8/8/8/8/8/8/4K2r w - - 0 1",
                 moved: "4k3/8/8/8/8/8/4K3/7r b - - 1 1", inCheck: true},
                {tag: "a start not in check", fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1",
                 moved: "4k3/8/8/8/8/8/4K3/R7 b - - 1 1", inCheck: false}]
    }

    function test_anAppendedMoveKeepsTheStartsCheck(data) {
        app.openGame("appended")
        var snapshot = boardState("appended")
        snapshot.fen = data.fen
        snapshot.position_history = [data.fen]
        snapshot.in_check = data.inCheck
        snapshot.initial_in_check = data.inCheck
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.initialInCheck, data.inCheck)
        endpoint.reply(Object.assign({}, snapshot, {
            fen: data.moved, turn: "black", in_check: false, initial_in_check: undefined, last_move: ["e1", "e2"],
            move_history: null, position_history: null, appended_move: "Ke2"
        }))
        compare(board.positionHistory, [data.fen, data.moved])
        compare(board.initialInCheck, data.inCheck)
        compare(board.checkedKingSquare(), "")
        board.showHistoryPosition(0)
        verify(board.viewingHistory)
        compare(board.checkedKingSquare(), data.inCheck ? "e1" : "")
    }

    function test_timeGiftConfirmationSurvivesClockAndOfferUpdates() {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.can_give_time = true
        endpoint.reply(snapshot)
        var board = screen.item
        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "GameActionCompleted", game_id: "active", action: "AddTime",
                        request_id: request.request_id, seconds: 15})
        snapshot.black_time_ms += 15000
        snapshot.draw_offered_by_opponent = true
        endpoint.reply(snapshot)
        compare(board.blackTimeMs, 615000)
        // The notice stays, after the offer its Accept/Decline pair answers.
        compare(board.topStatusText(), "Draw offered · 15 seconds added to opponent")
        compare(board.gameActionsLabel(), "Draw offer")

        snapshot.fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        snapshot.turn = "black"
        snapshot.position_history = [startFen, snapshot.fen]
        snapshot.move_history = ["e4"]
        endpoint.reply(snapshot)
        // The move clears the gift notice; the open offer names its
        // Accept/Decline pair on the status line until it is answered.
        compare(board.topStatusText(), "Draw offered")

        endpoint.reply({type: "ErrorMsg", message: "Temporary board error"})
        compare(board.topStatusText(), "Draw offered · Temporary board error")
        endpoint.reply(snapshot)
        compare(board.topStatusText(), "Draw offered")
        delete snapshot.draw_offered_by_opponent
        endpoint.reply(snapshot)
        compare(board.topStatusText(), "Waiting for opponent")
    }

    function showPendingMovePreview(whiteClock) {
        verify(screen.item.submitMove("e2", "e4", null))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var preview = {
            type: "MovePreview", game_id: "active", request_id: request.request_id,
            fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
            turn: "black", last_move: ["e2", "e4"],
            white_time_ms: whiteClock === undefined ? 597000 : whiteClock, black_time_ms: 600000
        }
        endpoint.reply(preview)
        return preview
    }

    function test_previewAndRollbackEachUseTheirOwnClockAge_data() {
        return [{tag: "running main clock", paused: false},
                {tag: "paused main clock with first move deadline", paused: true}]
    }

    function test_previewAndRollbackEachUseTheirOwnClockAge(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        if (data.paused) snapshot.first_move_time_ms = 14000
        snapshot.initial_clock_ms = 600000
        endpoint.reply(snapshot)
        var board = screen.item
        var predictedWhite = data.paused ? 600000 : 597000
        var preview = showPendingMovePreview(predictedWhite)
        var previewAt = board.previewClock.receivedAt
        compare(board.displayFirstMoveTimeMs(), null)

        endpoint.reply({type: "GameStreamReconnecting", game_id: "active"})
        snapshot.white_time_ms = data.paused ? 600000 : 599000
        if (data.paused) snapshot.first_move_time_ms = 13000
        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        var liveAt = board.liveClock.receivedAt
        board.clockNowMs = Math.max(previewAt, liveAt) + 2000
        compare(board.fen, preview.fen)
        compare(board.whiteTimeMs, predictedWhite)
        var previewAge = Math.floor((board.clockNowMs - previewAt) / 1000) * 1000
        compare(board.displayClockFor("black"), 600000 - (data.paused ? 0 : previewAge))
        compare(board.displayFirstMoveTimeMs(), null)
        compare(board.topStatusText(), "Submitting e2–e4")

        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: preview.request_id,
                        reason: "try again"})
        compare(board.fen, startFen)
        compare(board.whiteTimeMs, snapshot.white_time_ms)
        compare(board.displayClockFor("white"), data.paused ? 600000 : 597000)
        compare(board.displayFirstMoveTimeMs(), data.paused ? 11000 : null)
        endpoint.reply(snapshot)
        compare(board.topStatusText(), "Move rejected: try again")
    }

    // A refusal the backend made itself (`held`) never reached Lichess, so it
    // reads "not sent"; Lichess's own still reads "rejected". A held wait
    // already running says why where waits are shown.
    function test_aHeldMoveSaysItWasNotSent_data() {
        return [
            {tag: "held before the preview", held: true, preview: false,
                reason: "Wait for your move to be sent.", status: "Move not sent: Wait for your move to be sent."},
            {tag: "held after the preview", held: true, preview: true,
                reason: "Board changed.", status: "Move not sent: Board changed."},
            {tag: "refused by Lichess", held: false, preview: true,
                reason: "Not your turn, or game already over",
                status: "Move rejected: Not your turn, or game already over"},
            {tag: "a held wait", held: true, preview: false, retry: 5000,
                reason: "Too many moves. Wait before trying again.", status: ""},
            {tag: "a held wait of a millisecond", held: true, preview: false, retry: 1,
                reason: "Too many moves. Wait before trying again.", status: ""},
            {tag: "a wait of 0 ms is no wait", held: true, preview: false, retry: 0,
                reason: "Wait for your move to be sent.", status: "Move not sent: Wait for your move to be sent."}
        ]
    }

    function test_aHeldMoveSaysItWasNotSent(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        endpoint.reply(snapshot)
        var board = screen.item
        var requestId
        if (data.preview) {
            requestId = showPendingMovePreview().request_id
        } else {
            verify(board.submitMove("e2", "e4", null))
            requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        }
        var rejection = {type: "MoveRejected", game_id: "active", request_id: requestId, reason: data.reason}
        if (data.held) rejection.held = true
        if (data.retry !== undefined) rejection.retry_after_ms = data.retry
        endpoint.reply(rejection)
        compare(board.fen, startFen)
        compare(board.boardNotice === null ? "" : board.boardNotice.text, data.status)
        if (data.status.length > 0) compare(board.statusText, data.status)
        // A wait holds the next move until it ends; anything else lets it go.
        compare(board.submitMove("e2", "e4", null), !data.retry)
    }

    // lila answers a move that lost a race in its log's words, naming the
    // game (GameIsFinishedError; MovePlayer's "<game>/<colour> ..."): the
    // board says what they mean, and keeps Lichess's own sentences.
    function test_aMoveRefusedInLichessLogWordsSaysWhatTheyMean_data() {
        return [
            {tag: "game over", reason: "game abcd1234 is finished", text: "Move rejected: The game is over."},
            {tag: "aborted", reason: "abcd1234/white game is aborted", text: "Move rejected: The game was aborted."},
            {tag: "turn passed", reason: "abcd1234/white not your turn", text: "Move rejected: Not your turn."},
            {tag: "no reason", reason: "abcd1234/black move refused for some reason",
             text: "Move rejected: Lichess gave no reason."},
            {tag: "Lichess's sentence", reason: "Not your turn, or game already over",
             text: "Move rejected: Not your turn, or game already over"}
        ]
    }

    function test_aMoveRefusedInLichessLogWordsSaysWhatTheyMean(data) {
        app.openGame("active")
        endpoint.reply(boardState("active"))
        var board = screen.item
        verify(board.submitMove("e2", "e4", null))
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: requestId, reason: data.reason})
        compare(board.fen, startFen)
        compare(board.boardNotice.text, data.text)
        compare(board.statusText, data.text)
    }

    function test_correspondenceDeadlineTracksTheConfirmedTurn() {
        app.openGame("corresp1")
        var snapshot = boardState("corresp1")
        snapshot.correspondence_time_ms = 90061000
        endpoint.reply(snapshot)
        var board = screen.item
        var top = findChild(findChild(board, "topPlayerBar"), "playerClockText")
        var bottom = findChild(findChild(board, "bottomPlayerBar"), "playerClockText")
        verify(!top.visible && bottom.visible)
        compare(bottom.text, "1d 1h")
        board.clockNowMs = board.liveClock.receivedAt + 30500
        compare(board.clockRefreshIntervalMs(), 31500)

        var nextFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply({type: "MovePreview", game_id: "corresp1", turn: "black",
                        fen: nextFen, white_time_ms: 90061000, black_time_ms: 259200000})
        verify(!top.visible && !bottom.visible)
        endpoint.reply({type: "MoveRejected", game_id: "corresp1", reason: "Try again"})
        verify(!top.visible && bottom.visible)
        compare(bottom.text, "1d 1h")

        snapshot.position_history = [startFen, nextFen]
        snapshot.move_history = ["e4"]
        snapshot.fen = nextFen
        snapshot.turn = "black"
        snapshot.correspondence_time_ms = 3689000
        endpoint.reply(snapshot)
        board.clockNowMs = board.liveClock.receivedAt
        verify(top.visible && !bottom.visible)
        compare(top.text, "1h 1m")
        board.manualFlip = true
        verify(!top.visible && bottom.visible)
        compare(bottom.text, "1h 1m")
        app.setLiveClockEnabled(false)
        board.clockNowMs = board.liveClock.receivedAt + 3600000
        compare(bottom.text, "1h 1m")

        delete snapshot.correspondence_time_ms
        snapshot.outcome = {result: "white", reason: "Time forfeit"}
        endpoint.reply(snapshot)
        verify(!top.visible && !bottom.visible)
        verify(board.gameOver)
    }

    // The clock counts the time passed, not its own ticks: ticks with no
    // time passed leave it where it was.
    function test_theClockCountsTimeNotTicks() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        app.openGame("ticks")
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply(Object.assign(boardState("ticks"), {
            fen: e5, position_history: [startFen, e4, e5], move_history: ["e4", "e5"],
            initial_clock_ms: 600000, main_clock_paused: false
        }))
        var board = screen.item
        var clock = findChild(findChild(board, "bottomPlayerBar"), "playerClockText")
        board.clockPulse += 1
        compare(board.displayClockFor("white"), 600000)
        var shown = clock.text
        for (var i = 0; i < 1500; i++) board.clockPulse += 1
        compare(board.displayClockFor("white"), 600000)
        compare(clock.text, shown)
        wall += 2000
        board.clockPulse += 1
        compare(board.displayClockFor("white"), 598000)
        verify(clock.text !== shown)
    }

    function test_correspondenceDeadlineTicksThroughZeroWithoutEndingTheGame() {
        app.openGame("corresp1")
        var snapshot = boardState("corresp1")
        snapshot.correspondence_time_ms = 60000
        endpoint.reply(snapshot)
        var board = screen.item
        var clock = findChild(findChild(board, "bottomPlayerBar"), "playerClockText")
        verify(clock.visible)
        compare(clock.text, "1m")
        tryCompare(clock, "text", "<1m", 3500)
        snapshot.correspondence_time_ms = 1000
        endpoint.reply(snapshot)
        tryCompare(clock, "text", "0m", 3500)
        verify(!board.gameOver)

        snapshot.correspondence_time_ms = 60000
        endpoint.reply(snapshot)
        compare(clock.text, "1m")
        board.visible = false
        wait(1100)
        board.visible = true
        compare(clock.text, "<1m")

        app.openGame("untimed1")
        snapshot = boardState("untimed1")
        snapshot.white_time_ms = 2147483647
        snapshot.black_time_ms = 2147483647
        endpoint.reply(snapshot)
        verify(!clock.visible)
    }

    // Lichess starts a Swiss game's clock at the first-move deadline instead
    // of aborting it (lila RoundAsyncActor NoStart), and the stream says
    // nothing then: the board asks the backend once, at the deadline. Any
    // other game is aborted, which the stream reports itself.
    function test_aSwissFirstMoveDeadlineAsksForTheRunningClock_data() {
        return [
            {tag: "Swiss", event: "swiss", asks: true},
            {tag: "arena", event: "arena", asks: false},
            {tag: "casual", event: "", asks: false}
        ]
    }

    function test_aSwissFirstMoveDeadlineAsksForTheRunningClock(data) {
        app.openGame("deadline")
        var snapshot = boardState("deadline")
        snapshot.initial_clock_ms = 180000
        snapshot.white_time_ms = 180000
        snapshot.black_time_ms = 180000
        snapshot.first_move_time_ms = 15400
        snapshot.main_clock_paused = true
        if (data.event) snapshot.paired_event = data.event
        endpoint.reply(snapshot)
        var board = screen.item
        var receivedAt = board.liveClock.receivedAt
        function snapshotRequests() {
            return endpoint.sentMessages.filter(function(sent) {
                return sent.type === "RequestBoardSnapshot" && sent.game_id === "deadline"
            }).length
        }
        var before = snapshotRequests()
        board.clockNowMs = receivedAt + 15000
        compare(board.topStatusText(), "Move in ~1s")
        compare(snapshotRequests(), before)
        board.clockNowMs = receivedAt + 16000
        compare(board.displayFirstMoveTimeMs(), 0)
        compare(snapshotRequests(), before + (data.asks ? 1 : 0))
        board.clockNowMs = receivedAt + 17000
        compare(snapshotRequests(), before + (data.asks ? 1 : 0))
        if (!data.asks) return

        // A backend that cannot say more answers with the same lapsed deadline:
        // the board does not ask again.
        var lapsed = Object.assign({}, snapshot, {first_move_time_ms: 0})
        endpoint.reply(lapsed)
        board.clockNowMs = board.liveClock.receivedAt + 5000
        compare(snapshotRequests(), before + 1)
        // The answer with the clock running ends the countdown.
        endpoint.reply(Object.assign({}, snapshot, {
            first_move_time_ms: null, main_clock_paused: false, white_time_ms: 178400
        }))
        board.clockNowMs = board.liveClock.receivedAt + 2000
        verify(board.topStatusText().indexOf("Move in") < 0)
        compare(board.displayClockFor("white"), 176400)
        compare(snapshotRequests(), before + 1)
        // A new deadline in the same game would ask again (a rematch opens
        // as a new game; this keeps one request per lapse).
        endpoint.reply(Object.assign({}, snapshot, {first_move_time_ms: 3000}))
        board.clockNowMs = board.liveClock.receivedAt + 3000
        compare(snapshotRequests(), before + 2)
    }

    // With the live clock off nothing counts the deadline down, so a timer
    // set from the board asks for it at the deadline.
    function test_aSwissDeadlineAsksWithTheLiveClockOff_data() {
        return [
            {tag: "Swiss", event: "swiss", asks: true},
            {tag: "arena", event: "arena", asks: false}
        ]
    }

    function test_aSwissDeadlineAsksWithTheLiveClockOff(data) {
        app.setLiveClockEnabled(false)
        app.openGame("deadline")
        var snapshot = boardState("deadline")
        snapshot.initial_clock_ms = 180000
        snapshot.white_time_ms = 180000
        snapshot.black_time_ms = 180000
        snapshot.first_move_time_ms = 400
        snapshot.main_clock_paused = true
        snapshot.paired_event = data.event
        function snapshotRequests() {
            return endpoint.sentMessages.filter(function(sent) {
                return sent.type === "RequestBoardSnapshot" && sent.game_id === "deadline"
            }).length
        }
        var before = snapshotRequests()
        endpoint.reply(snapshot)
        var board = screen.item
        var timer = findChild(board, "swissDeadlineTimer")
        compare(timer.running, data.asks)
        if (!data.asks) {
            wait(800)
            compare(snapshotRequests(), before)
            app.setLiveClockEnabled(true)
            return
        }
        // It asks at the deadline the board names, not before.
        compare(timer.interval, 400)
        compare(snapshotRequests(), before)
        tryCompare(timer, "running", false, 2000)
        compare(snapshotRequests(), before + 1)
        // An answer from before Lichess's deadline names it again.
        endpoint.reply(Object.assign({}, snapshot, {first_move_time_ms: 300}))
        verify(timer.running)
        compare(timer.interval, 300)
        tryVerify(function() { return snapshotRequests() === before + 2 }, 2000)
        // The answer with the clock running ends the wait.
        endpoint.reply(Object.assign({}, snapshot, {first_move_time_ms: null, main_clock_paused: false}))
        verify(!timer.running)
        wait(600)
        compare(snapshotRequests(), before + 2)
        // With the live clock on, its countdown asks instead.
        app.setLiveClockEnabled(true)
        endpoint.reply(Object.assign({}, snapshot, {first_move_time_ms: 3000}))
        verify(!timer.running)
    }

    function test_liveClockCadenceAtExactAges_data() {
        return [
            {tag: "main clock at one minute", mainMs: 60400, firstMoveMs: null,
             boundaryMs: 60000, afterInterval: 5000, before: "1:00", after: "0:59", late: "0:57"},
            {tag: "main clock at fifteen seconds", mainMs: 15400, firstMoveMs: null,
             boundaryMs: 15000, afterInterval: 1000, before: "0:15", after: "0:14", late: "0:12"},
            {tag: "first move at fifteen seconds", mainMs: 600000, firstMoveMs: 15400,
             boundaryMs: 15000, afterInterval: 1000, before: "Move in ~16s",
             after: "Move in ~15s", late: "Move in ~13s"}
        ]
    }

    function openClockCadenceGame(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.initial_clock_ms = 600000
        snapshot.white_time_ms = data.mainMs
        snapshot.first_move_time_ms = data.firstMoveMs
        endpoint.reply(snapshot)
        var board = screen.item
        var mainClock = data.firstMoveMs === null
        var bar = findChild(board, mainClock ? "bottomPlayerBar" : "topPlayerBar")
        var label = findChild(bar, mainClock ? "playerClockText" : "playerStatusText")
        verify(label.visible)
        return {board: board, snapshot: snapshot, label: label}
    }

    function test_liveClockCadenceAtExactAges(data) {
        var game = openClockCadenceGame(data)
        var board = game.board
        var receivedAt = board.liveClock.receivedAt

        // Controlled ages cover exact boundaries that fixed waits can skip and a broad deadline can't distinguish.
        board.clockNowMs = receivedAt
        compare(board.clockRefreshIntervalMs(), 1000)
        compare(game.label.text, data.before)
        board.clockNowMs = receivedAt + 999
        compare(board.clockRefreshIntervalMs(), 1)
        compare(game.label.text, data.before)
        board.clockNowMs = receivedAt + 1000
        compare(board.clockRefreshIntervalMs(), data.afterInterval)
        compare(game.label.text, data.after)
        board.clockNowMs = receivedAt + 3000
        compare(game.label.text, data.late)
        compare(board.displayClockFor("black"), 600000)
    }

    function test_liveClockTimerResyncAndCatchUp_data() {
        return test_liveClockCadenceAtExactAges_data()
    }

    function test_liveClockTimerResyncAndCatchUp(data) {
        var game = openClockCadenceGame(data)
        var board = game.board
        var snapshot = game.snapshot
        wait(650)
        endpoint.reply(snapshot)
        compare(game.label.text, data.before)
        var firstPulseAge = null
        var recordPulseAge = function() {
            if (firstPulseAge === null) firstPulseAge = Date.now() - board.liveClock.receivedAt
        }
        board.clockPulseChanged.connect(recordPulseAge)
        tryVerify(function() { return board.activeCountdownMs <= data.boundaryMs }, 4500)
        board.clockPulseChanged.disconnect(recordPulseAge)
        verify(firstPulseAge !== null && firstPulseAge >= 850,
               "First timer pulse after the resync was at " + firstPulseAge + " ms")
        verify(game.label.text !== data.before)
        compare(board.displayClockFor("black"), 600000)

        snapshot.first_move_time_ms = null
        snapshot.white_time_ms = 10000
        snapshot.outcome = {result: "draw", reason: "Agreement"}
        endpoint.reply(snapshot)
        verify(board.gameOver)
        var pulse = board.clockPulse
        wait(1250)
        compare(board.clockPulse, pulse)
    }

    function test_finalFractionFitsTheRenderedClockChip_data() {
        return [
            {tag: "your turn on Paper Pro Move", width: 954, height: 1696, turn: "white", ms: 450},
            {tag: "opponent turn on Paper Pro", width: 1620, height: 2160, turn: "black", ms: 900}
        ]
    }

    function test_finalFractionFitsTheRenderedClockChip(data) {
        width = data.width
        height = data.height
        app.openGame("active")
        var yourTurn = data.turn === "white"
        var snapshot = boardState("active")
        snapshot.initial_clock_ms = 600000
        snapshot.turn = data.turn
        if (!yourTurn) {
            snapshot.fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
            snapshot.position_history = [startFen, snapshot.fen]
            snapshot.move_history = ["e4"]
        }
        var key = data.turn + "_time_ms"
        snapshot[key] = data.ms
        endpoint.reply(snapshot)
        compare(app.width, data.width)
        compare(app.height, data.height)
        var board = screen.item
        var bar = findChild(board, yourTurn ? "bottomPlayerBar" : "topPlayerBar")
        var label = findChild(bar, "playerClockText")
        verify(label.visible)
        verify(bar.active)
        compare(bar.clockMs, data.ms)
        compare(label.text, "<1s")
        verify(label.x >= 0 && label.x + label.width <= label.parent.width)
        verify(label.y >= 0 && label.y + label.height <= label.parent.height)

        snapshot[key] = 1000
        endpoint.reply(snapshot)
        compare(label.text, "0:01")
        snapshot[key] = 0
        endpoint.reply(snapshot)
        compare(label.text, "0:00")
    }

    function test_clockSleepsAtLocalZeroAndResumesOnNewSnapshot_data() {
        return [{tag: "main clock", firstMove: false},
                {tag: "first-move deadline", firstMove: true}]
    }

    function test_clockSleepsAtLocalZeroAndResumesOnNewSnapshot(data) {
        app.openGame("active")
        var board = screen.item
        var snapshot = boardState("active")
        snapshot.initial_clock_ms = 600000
        var key = data.firstMove ? "first_move_time_ms" : "white_time_ms"
        var remaining = function() {
            return data.firstMove ? board.displayFirstMoveTimeMs() : board.displayClockFor("white")
        }
        snapshot[key] = 400
        endpoint.reply(snapshot)
        compare(remaining(), 400)
        tryVerify(function() { return remaining() === 0 }, 2400)
        verify(!board.gameOver)
        var pulse = board.clockPulse
        wait(1250)
        compare(board.clockPulse, pulse)

        snapshot[key] = 900
        endpoint.reply(snapshot)
        compare(remaining(), 900)
        tryVerify(function() { return remaining() === 0 }, 2400)
        verify(!board.gameOver)
    }

    property double wallOffset: 0

    function shiftWallClock() {
        wallOffset = 0
        SteadyClock.reset(function() { return Date.now() + wallOffset })
    }

    // The wall clock set back mid-game (the tablet syncing its time): the
    // running clock keeps counting down instead of standing still until the
    // wall clock catches up.
    function test_aClockSetBackKeepsTheRunningClockGoing() {
        shiftWallClock()
        app.openGame("active")
        var board = screen.item
        var snapshot = boardState("active")
        snapshot.initial_clock_ms = 600000
        snapshot.white_time_ms = 10000
        endpoint.reply(snapshot)
        compare(board.displayClockFor("white"), 10000)
        verify(findChild(board, "boardClockTimer").running)
        wallOffset = -600000
        tryVerify(function() { return board.displayClockFor("white") <= 8000 }, 3500)
        verify(board.displayClockFor("white") >= 6000)
    }

    function test_mainClockStartsOnlyAfterTheAuthoritativeOpeningUpdate() {
        app.openGame("active")
        var board = screen.item
        var afterWhite = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterBlack = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var snapshot = Object.assign(boardState("active"), {
            fen: afterWhite, turn: "black", your_color: "black",
            position_history: [startFen, afterWhite], move_history: ["e4"],
            legal_moves: [{from: "e7", to: "e5"}], first_move_time_ms: 0, initial_clock_ms: 600000
        })
        endpoint.reply(snapshot)
        board.clockNowMs = board.liveClock.receivedAt + 3000
        compare(board.displayFirstMoveTimeMs(), 0)
        compare(board.displayClockFor("black"), 600000)
        verify(board.submitMove("e7", "e5", null))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var accepted = Object.assign({}, snapshot, {
            fen: afterBlack, turn: "white", position_history: [startFen, afterWhite, afterBlack],
            move_history: ["e4", "e5"], first_move_time_ms: null, main_clock_paused: true,
            last_move: ["e7", "e5"], resolved_move_request_id: request.request_id
        })
        endpoint.reply(accepted)
        board.clockNowMs = board.liveClock.receivedAt + 3000
        compare(board.fen, afterBlack)
        verify(board.mainClockPaused)
        compare(board.displayFirstMoveTimeMs(), null)
        compare(board.displayClockFor("white"), 600000)
        compare(board.displayClockFor("black"), 600000)

        endpoint.reply(Object.assign({}, accepted, {
            main_clock_paused: false, white_time_ms: 599000, resolved_move_request_id: null
        }))
        board.clockNowMs = board.liveClock.receivedAt + 2000
        verify(!board.mainClockPaused)
        compare(board.displayClockFor("white"), 597000)
        compare(board.displayClockFor("black"), 600000)
    }

    function test_authoritativeBoardAndOutcomeReplaceThePreviewClocks() {
        app.openGame("active")
        var snapshot = boardState("active")
        endpoint.reply(snapshot)
        var preview = showPendingMovePreview()
        snapshot.fen = preview.fen
        snapshot.turn = preview.turn
        snapshot.position_history = [startFen, snapshot.fen]
        snapshot.move_history = ["e4"]
        snapshot.white_time_ms = 598000
        snapshot.black_time_ms = 596000
        snapshot.resolved_move_request_id = preview.request_id
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.previewFen, "")
        compare(board.whiteTimeMs, 598000)
        compare(board.blackTimeMs, 596000)

        snapshot.outcome = {result: "draw", reason: "Agreement"}
        snapshot.black_time_ms = 591000
        endpoint.reply(snapshot)
        board.clockNowMs += 2000
        verify(board.gameOver)
        compare(board.displayClockFor("black"), 591000)
        compare(board.statusText, "Draw · Agreement")
    }

    function test_moveRepliesCannotAffectANewerSameGameSubmission() {
        app.openGame("active")
        endpoint.reply(boardState("active"))
        verify(screen.item.submitMove("e2", "e4", null))
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        var advanced = boardState("active")
        advanced.fen = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        advanced.last_move = ["e7", "e5"]
        advanced.position_history = [startFen, advanced.fen]
        advanced.move_history = ["e4", "e5"]
        advanced.resolved_move_request_id = first
        endpoint.reply(advanced)

        verify(screen.item.submitMove("g1", "f3", null))
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(second > first)
        var preview = {
            type: "MovePreview", game_id: "active", request_id: first,
            fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
            turn: "black", last_move: ["g1", "f3"], white_time_ms: 597000, black_time_ms: 598000
        }
        endpoint.reply(preview)
        compare(screen.item.previewFen, "")
        preview.request_id = second
        endpoint.reply(preview)
        compare(screen.item.fen, preview.fen)

        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: first, reason: "late failure"})
        compare(screen.item.fen, preview.fen)
        compare(screen.item.topStatusText(), "Submitting g1–f3")
        verify(!screen.item.submitMove("d2", "d4", null))
        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: second, reason: "try again"})
        compare(screen.item.fen, advanced.fen)
        compare(screen.item.statusText, "Move rejected: try again")

        app.navigateTo("HomeScreen.qml")
        app.openGame("active")
        endpoint.reply(advanced)
        verify(screen.item.submitMove("g1", "f3", null))
        var afterReopen = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(afterReopen > second)
        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: second, reason: "old visit"})
        compare(screen.item.topStatusText(), "Submitting g1–f3")
    }

    function test_moveCooldownRollsBackThePreviewAndSurvivesAnotherBoard_data() {
        return [
            {tag: "rate limit", notice: "Lichess is limiting moves"},
            {tag: "maintenance", wait_reason: "unavailable", notice: "Lichess move submission is temporarily unavailable"}
        ]
    }

    function test_moveCooldownRollsBackThePreviewAndSurvivesAnotherBoard(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        snapshot.position_id = 40
        endpoint.reply(snapshot)
        var board = screen.item
        var preview = showPendingMovePreview()
        verify(board.previewFen.length > 0)
        var before = Date.now()
        var delay = 5000000000
        var timer = findChild(app, "moveSubmissionCooldown")
        endpoint.reply({type: "MoveSubmissionCooldown", retry_after_ms: delay, wait_reason: data.wait_reason})
        endpoint.reply({type: "MoveRejected", game_id: "active", request_id: preview.request_id,
                        reason: data.notice, retry_after_ms: delay, wait_reason: data.wait_reason})
        verify(timer.retryAt >= before + delay && timer.retryAt <= Date.now() + delay)
        compare(timer.interval, 2147483647)
        compare(board.fen, snapshot.fen)
        compare(board.previewClock, null)
        compare(board.topStatusText(), data.notice)
        verify(findChild(app, "topBarBackButton").visible)
        var sent = endpoint.sentMessages.length
        board.onSquareTapped("e2")
        board.onBoardGesture("e2", "e4")
        verify(!board.submitMove("e2", "e4", null))
        compare(board.selectedSquare, "")
        compare(endpoint.sentMessages.length, sent)

        board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        var otherAction = endpoint.sentMessages[sent]
        compare(otherAction.type, "AddTime")
        compare(otherAction.expected_game_id, "active")
        app.navigateTo("HomeScreen.qml")
        app.openGame("other")
        var other = boardState("other")
        other.position_id = 50
        other.legal_moves = [{from: "g1", to: "f3"}]
        endpoint.reply(other)
        board = screen.item
        verify(board.moveSubmissionCoolingDown)
        endpoint.reply({type: "MoveSubmissionCooldown", retry_after_ms: 5000,
                        wait_reason: data.wait_reason ? undefined : "unavailable"})
        compare(board.topStatusText(), data.notice)
        other.white_time_ms = 570000
        endpoint.reply(other)
        compare(board.whiteTimeMs, 570000)
        sent = endpoint.sentMessages.length
        var sourceSquare = findChild(board, "boardSquare-g1")
        var targetSquare = findChild(board, "boardSquare-f3")
        verify(sourceSquare && targetSquare && waitForRendering(sourceSquare))
        mousePress(sourceSquare, sourceSquare.width / 2, sourceSquare.height / 2)
        timer.retryAt = Date.now() + 50
        tryCompare(board, "moveSubmissionCoolingDown", false)
        mouseRelease(targetSquare, targetSquare.width / 2, targetSquare.height / 2)
        compare(endpoint.sentMessages.length, sent)
        compare(board.topStatusText(), "Your move")
        board.onBoardGesture("g1", "f3")
        var move = endpoint.sentMessages[sent]
        compare(move.type, "MakeMove")
        compare(move.expected_game_id, "other")
        compare(move.expected_position_id, 50)
    }

    function test_moveCooldownClearsQueuedMovesAndConfirmationPrompts_data() {
        return test_moveCooldownRollsBackThePreviewAndSurvivesAnotherBoard_data()
    }

    function test_moveCooldownClearsQueuedMovesAndConfirmationPrompts(data) {
        app.openGame("active")
        var snapshot = boardState("active")
        var afterWhite = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        snapshot.fen = afterWhite
        snapshot.turn = "black"
        snapshot.position_history = [startFen, afterWhite]
        snapshot.move_history = ["e4"]
        endpoint.reply(snapshot)
        var board = screen.item
        board.premovesEnabled = true
        board.onBoardGesture("g1", "f3")
        verify(board.pendingPremove !== null)
        endpoint.reply({type: "MoveSubmissionCooldown", retry_after_ms: 240, wait_reason: data.wait_reason})
        compare(board.pendingPremove, null)
        compare(board.selectedSquare, "")
        var sent = endpoint.sentMessages.length
        snapshot.fen = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        snapshot.turn = "white"
        snapshot.position_history = [startFen, afterWhite, snapshot.fen]
        snapshot.move_history = ["e4", "e5"]
        snapshot.legal_moves = [{from: "g1", to: "f3"}]
        endpoint.reply(snapshot)
        tryCompare(board, "moveSubmissionCoolingDown", false)
        compare(endpoint.sentMessages.length, sent)

        board.moveConfirmation = true
        board.onBoardGesture("g1", "f3")
        verify(board.pendingMoveConfirmation !== null)
        // Parking the move asks only for its preview on the board.
        compare(endpoint.sentMessages.slice(sent).map(function(message) { return message.type }),
                ["MakeAnalysisMove"])
        sent = endpoint.sentMessages.length
        endpoint.reply({type: "MoveRejected", game_id: "old", request_id: 99,
                        reason: data.notice, retry_after_ms: 240, wait_reason: data.wait_reason})
        compare(board.pendingMoveConfirmation, null)
        board.confirmPendingMove()
        tryCompare(board, "moveSubmissionCoolingDown", false)
        compare(endpoint.sentMessages.length, sent)
    }

    function test_homeShowsAndUpdatesCorrespondenceTimeWithoutRebuildingTheButton() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var game = {game_id: "corresp1", opponent_name: "Opponent", is_my_turn: true,
                    correspondence_seconds_left: 90061}
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [game]})
        var resume = findChild(home, "homeResumeButton")
        var summary = findChild(resume.parent, "homeGameSummary")
        verify(summary && summary.visible)
        compare(findChild(resume.parent, "homeGameOpponent").text, "Opponent")
        var prefix = "Your move ·\u00a0"
        compare(summary.text, prefix + "1d\u00a01h\u00a0left")

        home.refreshGames(true)
        game.correspondence_seconds_left = 60
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [game]})
        compare(findChild(home, "homeResumeButton"), resume)
        compare(summary.text, prefix + "1m\u00a0left")
        var sent = endpoint.sentMessages.length
        tryCompare(summary, "text", prefix + "<1m\u00a0left", 3500)
        compare(endpoint.sentMessages.length, sent)
        app.setLiveClockEnabled(false)
        compare(summary.text, prefix + "1m\u00a0left")
        app.setLiveClockEnabled(true)
        compare(summary.text, prefix + "<1m\u00a0left")

        home.refreshGames(true)
        delete game.correspondence_seconds_left
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [game]})
        compare(findChild(home, "homeResumeButton"), resume)
        compare(summary.text, "Your move")
    }

    function test_homeKeepsResumePressedWhenAnotherGameUpdates_data() {
        return [{tag: "list reply", snapshot: true}, {tag: "reconnect event", snapshot: false}]
    }

    function test_homeKeepsResumePressedWhenAnotherGameUpdates(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = {game_id: "first", opponent_name: "First", is_my_turn: false}
        var second = {game_id: "second", opponent_name: "Second", is_my_turn: false}
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [first, second]})
        if (data.snapshot) verify(home.refreshGames(true))
        var resume = findChild(home, "homeResumeButton")
        verify(waitForRendering(home))
        var point = resume.mapToItem(home, resume.width / 2, resume.height / 2)
        mousePress(home, point.x, point.y)
        verify(resume.pressed)
        var updated = Object.assign({}, second, {is_my_turn: true, correspondence_seconds_left: 200})
        endpoint.reply(data.snapshot
            ? {type: "HomeState", request_id: home.homeRequestId, ongoing_games: [first, updated]}
            : {type: "HomeGameUpdated", game: updated})
        verify(home.ongoingGames[1].is_my_turn)
        verify(home.correspondenceTimeLeftMs(second.game_id) > 0)
        compare(findChild(home, "homeResumeButton"), resume)
        verify(resume.pressed)
        mouseRelease(home, point.x, point.y)
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" }),
                [{type: "ResumeGame", game_id: first.game_id}])
    }

    function test_homeDoesNotRetargetAPressedResumeAfterAListChange_data() {
        return [{tag: "finished"}, {tag: "unavailable"}, {tag: "reordered"}]
    }

    function test_homeDoesNotRetargetAPressedResumeAfterAListChange(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = {game_id: "first", opponent_name: "First", is_my_turn: false}
        var second = {game_id: "second", opponent_name: "Second", is_my_turn: false}
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [first, second]})
        verify(home.refreshGames(true))
        var resume = findChild(home, "homeResumeButton")
        var rows = resume.parent.parent
        var secondRow = Array.prototype.find.call(rows.children, function(row) {
            return row.modelData && row.modelData.game_id === second.game_id
        })
        var otherResume = findChild(secondRow, "homeResumeButton")
        verify(waitForRendering(home))
        var point = resume.mapToItem(home, resume.width / 2, resume.height / 2)
        mousePress(home, point.x, point.y)
        verify(resume.pressed)
        if (data.tag === "finished") {
            endpoint.reply({type: "GameFinished", game_id: first.game_id})
        } else {
            var games = data.tag === "unavailable"
                ? [Object.assign({}, first, {board_supported: false}), second]
                : [second, first]
            endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        }
        if (data.tag === "unavailable") {
            verify(!resume.visible && !resume.enabled)
        } else {
            tryVerify(function() {
                var otherPoint = otherResume.mapToItem(home, otherResume.width / 2, otherResume.height / 2)
                return otherPoint.y === point.y
            })
        }
        mouseRelease(home, point.x, point.y)
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" }), [])
        compare(screen.item, home)
        mouseClick(otherResume, otherResume.width / 2, otherResume.height / 2)
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" }),
                [{type: "ResumeGame", game_id: second.game_id}])
    }

    function test_homeOffersResumeForPlayableGames_data() {
        return [
            {tag: "standard", variant: "standard", supported: true, suffix: ""},
            {tag: "custom position", variant: "fromPosition", supported: true, suffix: " · From Position"},
            {tag: "older payload", suffix: ""}
        ]
    }

    function test_homeOffersResumeForPlayableGames(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var games = [
            {game_id: "atomic", opponent_name: "VariantPlayer", is_my_turn: true,
             variant: "atomic", correspondence_seconds_left: 90061},
            {game_id: "playable", opponent_name: "ClassicPlayer", is_my_turn: false,
             variant: data.variant, board_supported: data.supported}
        ]
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        var original = findChild(home, "homeResumeButton")
        verify(original && original.visible)

        home.refreshGames(true)
        games[0].board_supported = false
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        var unsupportedResume = findChild(home, "homeResumeButton")
        var unsupportedRow = unsupportedResume.parent
        var reason = findChild(unsupportedRow, "homeUnsupportedGame")
        var pager = findChild(home, "homePager")
        verify(pager && waitForRendering(pager))
        compare(findChild(unsupportedRow, "homeGameOpponent").text, "VariantPlayer")
        compare(findChild(unsupportedRow, "homeGameSummary").text,
                "Your move · Atomic ·\u00a01d\u00a01h\u00a0left")
        verify(!unsupportedResume.visible && reason.visible)
        var sent = endpoint.sentMessages.length
        mouseClick(reason, reason.width / 2, reason.height / 2)
        compare(endpoint.sentMessages.length, sent)
        compare(screen.item, home)

        var rows = Array.prototype.filter.call(unsupportedRow.parent.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
        compare(rows.length, 2)
        compare(findChild(rows[1], "homeGameOpponent").text, "ClassicPlayer")
        compare(findChild(rows[1], "homeGameSummary").text, "Their move" + data.suffix)
        var resume = findChild(rows[1], "homeResumeButton")
        verify(resume.visible && resume.enabled)
        mouseClick(resume, resume.width / 2, resume.height / 2)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "playable"})
        verify(String(screen.source).endsWith("BoardScreen.qml"))
    }

    function test_homeExplainsClockRestrictionsAndKeepsPlayableBlitz() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var games = [
            {game_id: "pool", opponent_name: "PoolPlayer", variant: "standard", is_my_turn: true,
             board_supported: false},
            {game_id: "friend", opponent_name: "Friend", variant: "standard", is_my_turn: true,
             board_supported: true}
        ]
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        compare(findChild(home, "homeUnsupportedGame").text, "This variant is unavailable on the tablet.")

        home.refreshGames(true)
        games[0].board_unavailable_reason = "Lichess requires Rapid or slower to play this Blitz game on the tablet."
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        var reason = findChild(home, "homeUnsupportedGame")
        var pager = findChild(home, "homePager")
        verify(reason && pager && waitForRendering(pager))
        verify(reason.visible && !reason.truncated)
        compare(reason.text, games[0].board_unavailable_reason)
        compare(findChild(reason.parent, "homeGameOpponent").text, "PoolPlayer")
        compare(findChild(reason.parent, "homeGameSummary").text, "Your move")
        verify(!findChild(reason.parent, "homeResumeButton").visible)
        var sent = endpoint.sentMessages.length
        mouseClick(reason, reason.width / 2, reason.height / 2)
        compare(endpoint.sentMessages.length, sent)
        compare(screen.item, home)

        var rows = Array.prototype.filter.call(reason.parent.parent.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
        compare(rows.length, 2)
        var resume = findChild(rows[1], "homeResumeButton")
        verify(resume.visible && resume.enabled)
        mouseClick(resume, resume.width / 2, resume.height / 2)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "ResumeGame", game_id: "friend"})
    }

    function openHomeWithFiftyGames(mixedRows) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var games = []
        for (var i = 1; i <= 50; ++i) {
            var timed = mixedRows && i % 2 === 1
            var game = {game_id: "game" + i, opponent_name: timed ? "TournamentPlayer" + i : "Opponent " + i,
                        opponent_rating: timed ? 1802 : undefined, is_my_turn: timed || i === 50,
                        correspondence_seconds_left: i === 50 ? 0 : timed ? 90061 : undefined}
            if (mixedRows && i % 3 === 0) {
                game.board_supported = false
                if (i % 2 === 0) {
                    game.variant = "standard"
                    game.board_unavailable_reason = "Lichess requires Rapid or slower to play this Blitz game on the tablet."
                } else {
                    game.variant = "atomic"
                }
            }
            games.push(game)
        }
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        return home
    }

    function test_homeNavigationWorksFromTheLastPage_data() {
        return [
            {tag: "new game on Paper Pro Move", width: 954, height: 1696, button: "homeNewGame", screen: "SeekScreen.qml"},
            {tag: "game history on Paper Pro Move", width: 954, height: 1696, button: "homeGameHistory", screen: "GameHistoryScreen.qml"},
            {tag: "settings on Paper Pro", width: 1620, height: 2160, button: "homeSettings", screen: "SettingsScreen.qml"}
        ]
    }

    function test_homeNavigationWorksFromTheLastPage(data) {
        width = data.width
        height = data.height
        var home = openHomeWithFiftyGames()
        var pager = findChild(home, "homePager")
        var button = findChild(home, data.button)
        verify(pager && button && waitForRendering(pager))
        var origin = button.mapToItem(home, 0, 0)
        verify(origin.y + button.height <= pager.y)
        verify(button.width >= button.height && !button.contentItem.truncated)

        verify(pager.pageCount > 1)
        for (var page = 1; page < pager.pageCount; ++page) pager.pageDown()
        compare(pager.currentPage, pager.pageCount)
        compare(button.mapToItem(home, 0, 0), origin)
        mouseClick(button, button.width / 2, button.height / 2)
        verify(String(screen.source).endsWith(data.screen))
    }

    function test_homeCanRespondToAnInvitationBeforePagingPastFiftyGames() {
        var home = openHomeWithFiftyGames()
        endpoint.reply({type: "PendingChallenges", challenges: [
            {id: "invited", challenger: "CorrespondencePlayer", limit_seconds: 600, increment_seconds: 5}
        ]})
        var pager = findChild(home, "homePager")
        var decline = findChild(home, "homeDeclineChallenge")
        verify(pager && decline && waitForRendering(pager))
        compare(pager.currentPage, 1)
        var top = decline.mapToItem(pager, 0, 0).y
        verify(top >= 0 && top + decline.height <= pager.pageHeight)
        mouseClick(decline, decline.width / 2, decline.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "DeclineChallenge")
        compare(request.id, "invited")
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "invited", request_id: request.request_id})
        compare(home.pendingChallenges.length, 0)
        compare(home.ongoingGames.length, 50)
    }

    function test_homeKeepsAChallengePressScopedToItsInvitation_data() {
        return [{tag: "accept while another arrives", action: "Accept", change: "append", send: true},
                {tag: "decline while another leaves", action: "Decline", change: "remove other", send: true},
                {tag: "invitation canceled", action: "Accept", change: "cancel", send: false},
                {tag: "invitation becomes unsupported", action: "Accept", change: "block", send: false},
                {tag: "invitation reordered", action: "Decline", change: "reorder", send: false},
                {tag: "invitation displaced by new content", action: "Accept", change: "layout", send: false}]
    }

    function test_homeKeepsAChallengePressScopedToItsInvitation(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var first = {id: "invite01", challenger: "First", board_supported: true}
        var other = {id: "invite02", challenger: "Second", board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: data.change === "append" ? [first] : [first, other]})
        var buttonName = "home" + data.action + "Challenge"
        var button = findChild(home, buttonName)
        verify(button && button.enabled && waitForRendering(home))
        var point = button.mapToItem(home, button.width / 2, button.height / 2)
        mousePress(home, point.x, point.y)
        verify(button.pressed)
        switch (data.change) {
            case "append":
                endpoint.reply({type: "PendingChallenges", challenges: [first, other]})
                break
            case "remove other":
                endpoint.reply({type: "PendingChallenges", challenges: [first]})
                break
            case "cancel":
                endpoint.reply({type: "PendingChallenges", challenges: [other]})
                break
            case "block":
                endpoint.reply({type: "PendingChallenges", challenges: [
                    Object.assign({}, first, {board_supported: false}), other
                ]})
                verify(!button.enabled)
                break
            case "reorder":
                endpoint.reply({type: "PendingChallenges", challenges: [other, first]})
                verify(button.pressed)
                break
            case "layout":
                endpoint.reply({type: "ErrorMsg", message: "The connection was interrupted."})
                tryVerify(function() {
                    return !button.contains(button.mapFromItem(home, point.x, point.y))
                })
                verify(button.pressed)
                break
        }
        if (data.send) {
            compare(findChild(home, buttonName), button)
            verify(button.pressed)
        }
        mouseRelease(home, point.x, point.y)
        var actions = endpoint.sentMessages.filter(function(message) {
            return message.type === "AcceptChallenge" || message.type === "DeclineChallenge"
        })
        compare(actions.length, data.send ? 1 : 0)
        if (data.send) {
            compare(actions[0].type, data.action + "Challenge")
            compare(actions[0].id, first.id)
        } else {
            compare(home.pendingInvitation, null)
        }
    }

    function test_homeShowsAndOpensAnOffscreenInvitation() {
        var home = openHomeWithFiftyGames()
        var pager = findChild(home, "homePager")
        var shortcut = findChild(app, "homeChallengeShortcut")
        verify(pager && waitForRendering(pager))
        pager.pageDown()
        pager.pageDown()
        compare(pager.currentPage, 3)
        var invitation = {id: "invited", challenger: "EndgameStudy", limit_seconds: 1200, increment_seconds: 15}
        endpoint.reply({type: "PendingChallenges", challenges: [invitation]})
        verify(shortcut && shortcut.visible && waitForRendering(shortcut))
        compare(shortcut.text, "1 challenge")
        verify(!shortcut.contentItem.truncated)
        compare(pager.currentPage, 3)

        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(!shortcut.visible)
        compare(pager.currentPage, 3)
        endpoint.reply({type: "PendingChallenges", challenges: [invitation]})
        tryVerify(function() { return shortcut.visible })
        var sent = endpoint.sentMessages.length
        mouseClick(shortcut, shortcut.width / 2, shortcut.height / 2)
        compare(pager.currentPage, 1)
        compare(endpoint.sentMessages.length, sent)
        verify(!shortcut.visible)

        var decline = findChild(home, "homeDeclineChallenge")
        verify(decline && waitForRendering(pager))
        var top = decline.mapToItem(pager, 0, 0).y
        verify(top >= 0 && top + decline.height <= pager.visiblePageHeight)
        mouseClick(decline, decline.width / 2, decline.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "DeclineChallenge")
        compare(request.id, invitation.id)
        endpoint.reply({type: "ChallengeDeclined", challenge_id: invitation.id, request_id: request.request_id})
        endpoint.reply({type: "PendingChallenges", challenges: [invitation]})
        compare(home.pendingChallenges.length, 0)
        verify(!shortcut.visible)
    }

    function test_homeShortcutFindsAnInvitationBeyondTheVisibleOnes() {
        var home = openHomeWithFiftyGames()
        var pager = findChild(home, "homePager")
        var invitations = []
        for (var i = 0; i < 8; ++i) {
            invitations.push({id: "invite-" + i, challenger: "Player " + i})
        }
        endpoint.reply({type: "PendingChallenges", challenges: invitations})
        var shortcut = findChild(app, "homeChallengeShortcut")
        verify(shortcut && waitForRendering(pager))
        tryVerify(function() { return shortcut.visible })
        compare(pager.currentPage, 1)
        compare(shortcut.text, "8 challenges")
        mouseClick(shortcut, shortcut.width / 2, shortcut.height / 2)
        compare(pager.currentPage, 2)

        var first = findChild(home, "homeDeclineChallenge")
        var rows = Array.prototype.filter.call(first.parent.parent.parent.children, function(row) {
            return row.modelData && row.modelData.id
        })
        var visible = rows.find(function(row) {
            var top = row.mapToItem(pager, 0, 0).y
            return top >= 0 && top + row.height <= pager.visiblePageHeight
        })
        verify(visible)
        var decline = findChild(visible, "homeDeclineChallenge")
        mouseClick(decline, decline.width / 2, decline.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "DeclineChallenge")
        compare(request.id, visible.modelData.id)

        app.navigateTo("SettingsScreen.qml")
        verify(!shortcut.visible)
    }

    // The bar's action buttons are compact, so they stay inside its one-row
    // height instead of hanging over the page below it, and filled, so they
    // stand out from its title and status.
    function test_theTopBarsActionsStayInsideTheBar() {
        var bar = findChild(app, "connectivityBar")
        openHomeWithFiftyGames()
        var invitations = []
        for (var i = 0; i < 8; ++i) invitations.push({id: "invite-" + i, challenger: "Player " + i})
        endpoint.reply({type: "PendingChallenges", challenges: invitations})
        var shortcut = findChild(app, "homeChallengeShortcut")
        tryVerify(function() { return shortcut.visible })
        app.reviewVariationDrafts = {"a:1": {gameId: "a", revision: 1, requestId: null, error: "",
            variations: {positions: [{fen: startFen, nodes: []}]}, game: null}}
        var recover = findChild(app, "variationRecoveryButton")
        verify(recover.visible)
        verify(waitForRendering(bar))
        ;[shortcut, recover].forEach(function(button) {
            var top = button.mapToItem(bar, 0, 0).y
            verify(top >= 0 && top + button.height <= bar.height,
                   button.objectName + " spans " + top + " to " + (top + button.height) + " of " + bar.height)
            verify(button.highlighted, button.objectName)
        })
    }

    function test_homeCanResumeTheFiftiethReturnedGame() {
        var home = openHomeWithFiftyGames()
        var first = findChild(home, "homeResumeButton")
        var rows = Array.prototype.filter.call(first.parent.parent.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
        compare(rows.length, 50)
        compare(findChild(rows[49], "homeGameOpponent").text, "Opponent 50")
        compare(findChild(rows[49], "homeGameSummary").text, "Your move ·\u00a00m\u00a0left")
        var pager = findChild(home, "homePager")
        verify(pager && waitForRendering(pager))
        var refresh = findChild(home, "homeGamesRefreshButton")
        verify(refresh && refresh.visible)
        var refreshBottom = refresh.mapToItem(pager, 0, refresh.height).y
        verify(refreshBottom >= refresh.height && refreshBottom < pager.pageHeight)
        var refreshAll = findChild(home, "homeRefreshButton")
        verify(!refresh.contentItem.truncated && !refreshAll.contentItem.truncated)
        verify(refreshAll.visible && refreshAll.mapToItem(rows[49], 0, 0).y >= rows[49].height)
        var resume
        for (var i = 0; i < rows.length; ++i) {
            resume = findChild(rows[i], "homeResumeButton")
            compare(rows[i].modelData.game_id, "game" + (i + 1))
            var y = resume.mapToItem(pager, 0, resume.height / 2).y
            // The viewport stops at the next page's first row, so a row can sit
            // inside pageHeight yet be clipped until the next page.
            while (y >= pager.visiblePageHeight && pager.currentPage < pager.pageCount) {
                pager.pageDown()
                y = resume.mapToItem(pager, 0, resume.height / 2).y
            }
            verify(y >= 0 && y < pager.visiblePageHeight, "Resume center is outside page for game " + (i + 1))
        }
        verify(pager.currentPage > 1)
        mouseClick(resume, resume.width / 2, resume.height / 2)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "game50"})
    }

    function test_homePagesKeepEveryGameRowWhole_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro", width: 1620, height: 2160}
        ]
    }

    function test_homePagesKeepEveryGameRowWhole(data) {
        width = data.width
        height = data.height
        var home = openHomeWithFiftyGames(true)
        var pager = findChild(home, "homePager")
        var first = findChild(home, "homeResumeButton")
        verify(pager && first && waitForRendering(pager))
        pager.pageDown()
        endpoint.reply({type: "PendingChallenges", challenges: [
            {id: "invite", challenger: "EndgameStudy", limit_seconds: 1200, increment_seconds: 15}
        ]})
        verify(waitForRendering(pager))
        compare(pager.currentPage, 2)
        fuzzyCompare(pager.contentY, pager.effectivePageStops[1], 0.01)
        pager.pageUp()
        compare(pager.currentPage, 1)

        var rows = Array.prototype.filter.call(first.parent.parent.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
        var viewport = findChild(pager, "pagedViewport")
        var seen = []
        for (var page = 1; page <= pager.pageCount; ++page) {
            compare(pager.currentPage, page)
            var bottom = viewport ? viewport.height : pager.pageHeight
            for (var index = 0; index < rows.length; ++index) {
                var row = rows[index]
                var y = row.mapToItem(pager, 0, 0).y
                if (y + row.height <= 0.01 || y >= bottom - 0.01) continue
                verify(y >= -0.01 && y + row.height <= bottom + 0.01,
                       row.modelData.game_id + " is split on page " + page)
                seen.push(row.modelData.game_id)
            }
            if (page < pager.pageCount) pager.pageDown()
        }
        compare(seen, home.ongoingGames.map(function(game) { return game.game_id }))

        home.refreshGames(true)
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: home.ongoingGames.slice(0, 2)})
        tryCompare(pager, "currentPage", 1)
        compare(pager.contentY, 0)
        compare(home.ongoingGames.length, 2)
    }

    function test_backgroundBoardStateDoesNotReplaceTheSelectedBoard() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("active")
        endpoint.reply(boardState("active"))
        compare(screen.item.gameId, "active")

        var before = endpoint.sentMessages.length
        endpoint.reply({type: "GameStarted", game_id: "background", from_realtime_lobby: true})
        compare(endpoint.sentMessages.length, before)
        endpoint.reply(boardState("background"))
        compare(screen.item.gameId, "active")
    }

    function test_boardLoadingHasScopedStatusAndCanReturnHome() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var back = findChild(app, "topBarBackButton")
        var loadingStatus = findChild(screen.item, "boardLoadingStatus")
        verify(back.visible)
        verify(loadingStatus.visible)
        compare(loadingStatus.text, "Loading game…")
        compare(screen.item.activeTurnColor, "")

        endpoint.reply({type: "GameStreamReconnecting", game_id: "old"})
        compare(loadingStatus.text, "Loading game…")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        compare(loadingStatus.text, "Reconnecting…")
        endpoint.reply({type: "GameStreamFailed", game_id: "old", message: "Wrong game"})
        compare(loadingStatus.text, "Reconnecting…")
        endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: "Game unavailable"})
        compare(loadingStatus.text, "Game unavailable")
        compare(loadingStatus.textFormat, Text.PlainText)
        verify(!findChild(screen.item, "boardStreamFailureNotice").visible)
        verify(back.enabled)
        back.clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply(boardState("selected"))
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    function test_loadedBoardKeepsReconnectFailureReadable_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696, shrinks: false},
            {tag: "inline notice with room left for the board", width: 620, height: 1260, shrinks: true}
        ]
    }

    function test_loadedBoardKeepsReconnectFailureReadable(data) {
        width = data.width
        height = data.height
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        var board = screen.item
        board.showCoordinates = true
        var notice = findChild(board, "boardStreamFailureNotice")
        var playerStatus = findChild(findChild(board, "topPlayerBar"), "playerStatusText")
        var square = findChild(board, "boardSquare-a8")
        verify(waitForRendering(board))
        var originalSquareSize = square.width
        verify(!notice.visible)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        compare(playerStatus.text, "Reconnecting…")
        verify(!notice.visible)

        var message = "Updates stopped. Reference <board>" +
            (data.shrinks ? "LongReference".repeat(10) : "") +
            ". Return to Home and reopen this game."
        endpoint.reply({type: "GameStreamFailed", game_id: "old", message: message})
        verify(!notice.visible)
        endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: message})
        verify(notice.visible)
        compare(notice.text, message)
        compare(notice.textFormat, Text.PlainText)
        verify(!notice.truncated && notice.contentWidth <= notice.width)
        verify(!playerStatus.visible)
        compare(board.liveFen, snapshot.fen)
        verify(!board.moveInputAvailable)

        var back = findChild(app, "topBarBackButton")
        var toolbar = findChild(board, "boardToolbar")
        tryVerify(function() {
            return notice.y >= toolbar.y + toolbar.height && notice.y + notice.height <= board.height
        })
        verify(square.width > 0)
        if (data.shrinks) verify(square.width < originalSquareSize)
        else compare(square.width, originalSquareSize)
        verify(back.visible && back.enabled)
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    // Tapping outside a board dialog closes it: the game menu, Moves and
    // the connection details a short board keeps in a dialog.
    function test_dismissingABoardDialogClosesIt() {
        width = 620
        height = 900
        app.openGame("selected")
        endpoint.reply(boardState("selected"))
        var board = screen.item
        verify(waitForRendering(board))
        findChild(board, "boardGameActionsButton").clicked()
        verify(board.showGameActions)
        findChild(board, "gameActionsLoader").item.dismissed()
        verify(!board.showGameActions)
        board.showMoves = true
        findChild(board, "moveHistoryLoader").item.dismissed()
        verify(!board.showMoves)

        endpoint.reply({type: "GameStreamFailed", game_id: "selected",
                        message: "Updates stopped. Reference " + "LongReference".repeat(10) + "."})
        verify(board.streamFailureNeedsDetails)
        findChild(board, "boardGameActionsButton").clicked()
        var details = findChild(board, "boardStreamFailureDialog")
        verify(details && details.visible)
        details.dismissed()
        verify(!board.showStreamFailureDetails)
        tryVerify(function() { return !findChild(board, "boardStreamFailureDialog") })
        // Room for the notice beside the board closes its details.
        findChild(board, "boardGameActionsButton").clicked()
        verify(board.showStreamFailureDetails)
        height = 2400
        tryVerify(function() { return !board.streamFailureNeedsDetails })
        verify(!board.showStreamFailureDetails)
    }

    function test_shortBoardKeepsAPositionAndMakesConnectionDetailsReachable_data() {
        // Short enough that the notice does not fit beside the board. Back moved to
        // the top bar, so 1100 px now leaves room for the inline notice.
        return [{tag: "900 pixels", height: 900}, {tag: "1000 pixels", height: 1000}]
    }

    function test_shortBoardKeepsAPositionAndMakesConnectionDetailsReachable(data) {
        width = 620
        height = data.height
        app.openGame("selected")
        endpoint.reply(boardState("selected"))
        var board = screen.item
        verify(waitForRendering(board))
        var message = "Updates stopped. Reference <board>" + "LongReference".repeat(10) +
            ". Return to Home and reopen this game."
        endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: message})

        var square = findChild(board, "boardSquare-a8")
        var toolbar = findChild(board, "boardToolbar")
        var detailButton = findChild(board, "boardGameActionsButton")
        var back = findChild(app, "topBarBackButton")
        var inlineNotice = findChild(board, "boardStreamFailureNotice")
        tryVerify(function() { return toolbar.y + toolbar.height <= board.height })
        verify(square.width > 0)
        verify(back.visible && detailButton.enabled && !inlineNotice.visible)
        compare(detailButton.text, "Connection details")
        compare(board.fen, startFen)
        verify(!board.moveInputAvailable)
        var sent = endpoint.sentMessages.length
        mouseClick(detailButton, detailButton.width / 2, detailButton.height / 2)
        var dialog = findChild(board, "boardStreamFailureDialog")
        verify(dialog && dialog.visible)
        var detail = findChild(dialog, "boardStreamFailureDetail")
        compare(detail.text, message)
        compare(detail.textFormat, Text.PlainText)
        verify(!detail.truncated && detail.contentWidth <= detail.width)
        var close = findChild(dialog, "boardStreamFailureClose")
        verify(close.visible && close.enabled)
        verify(waitForRendering(dialog))
        mouseClick(close, close.width / 2, close.height / 2)
        tryVerify(function() { return !findChild(board, "boardStreamFailureDialog") })
        compare(endpoint.sentMessages.length, sent)

        mouseClick(detailButton, detailButton.width / 2, detailButton.height / 2)
        verify(findChild(board, "boardStreamFailureDialog"))
        height = 1696
        tryVerify(function() { return inlineNotice.visible && !findChild(board, "boardStreamFailureDialog") })
        height = data.height
        tryCompare(detailButton, "text", "Connection details")
        verify(!findChild(board, "boardStreamFailureDialog"))
        verify(waitForRendering(board))
        mouseClick(back, back.width / 2, back.height / 2)
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    function test_leavingAndReopeningBoardReleasesItsSelection_data() {
        return [{tag: "loading", phase: "loading"},
                {tag: "waiting for start", phase: "starting"},
                {tag: "stream rejected", phase: "rejected"}]
    }

    function test_leavingAndReopeningBoardReleasesItsSelection(data) {
        var before = endpoint.sentMessages.length
        app.openGame("selected")
        if (data.phase === "starting") {
            var pending = boardState("selected")
            pending.awaiting_game_start = true
            endpoint.reply(pending)
        } else if (data.phase === "rejected") {
            endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: "Game unavailable"})
        }
        var back = findChild(app, "topBarBackButton")
        verify(back.visible && back.enabled)
        back.clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply(boardState("selected"))
        verify(String(screen.source).endsWith("HomeScreen.qml"))

        app.openGame("selected")
        verify(screen.item.awaitingBoard)
        var commands = endpoint.sentMessages.slice(before).filter(function(message) {
            return message.type === "ResumeGame" || message.type === "LeaveGame"
        })
        compare(commands, [
            {type: "ResumeGame", game_id: "selected"},
            {type: "LeaveGame", game_id: "selected"},
            {type: "ResumeGame", game_id: "selected"}
        ])
        endpoint.reply(boardState("selected"))
        verify(!screen.item.awaitingBoard)
    }

    function test_loadedBoardHidesBackUntilTheStreamIsRejected() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var back = findChild(app, "topBarBackButton")
        endpoint.reply(boardState("selected"))
        verify(!back.visible)
        var before = endpoint.sentMessages.length

        endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: "Game unavailable"})
        verify(back.visible)
        compare(screen.item.activeTurnColor, "")
        screen.item.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
        compare(endpoint.sentMessages.length, before)
    }

    function test_cachedBoardCanRestoreItsReconnectStatus() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = false
        endpoint.reply(snapshot)
        compare(screen.item.topStatusText(), "Reconnecting…")
        compare(screen.item.liveFen, snapshot.fen)

        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        compare(screen.item.topStatusText(), "Your move")
    }

    function test_boardShowsWaitReasonOnlyForTheSelectedGame_data() {
        return [
            {tag: "legacy rate limit", reason: undefined, text: "Lichess is limiting game updates"},
            {tag: "typed rate limit", reason: "rate_limited", text: "Lichess is limiting game updates"},
            {tag: "service unavailable", reason: "unavailable", text: "Lichess game updates temporarily unavailable"}
        ]
    }

    function test_boardShowsWaitReasonOnlyForTheSelectedGame(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var board = screen.item
        var back = findChild(app, "topBarBackButton")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "older",
                        retry_after_ms: 60000, wait_reason: data.reason})
        compare(board.topStatusText(), "Loading game…")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected",
                        retry_after_ms: 5000000000, wait_reason: data.reason})
        compare(board.topStatusText(), data.text)

        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        compare(board.topStatusText(), "Your move")
        verify(!back.visible)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected",
                        retry_after_ms: 60000, wait_reason: data.reason})
        compare(board.topStatusText(), data.text)
        verify(back.visible && back.enabled)
        snapshot.game_stream_connected = false
        endpoint.reply(snapshot)
        compare(board.topStatusText(), data.text)

        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        compare(board.topStatusText(), "Reconnecting…")
        verify(!back.visible)
    }

    // A Board API opponent who comes back streams no "gone: false"; Lichess
    // refusing the claim is how the backend learns it. In its order (the
    // departure ends, the claim fails, the board follows unchanged), the
    // claims go and Lichess's refusal stays on the board.
    function test_aRefusedClaimEndsTheDepartureAndKeepsLichessRefusal_data() {
        return [{tag: "victory", action: "ClaimVictory", message: "You cannot claim victory in this game"},
                {tag: "draw", action: "ClaimDraw", message: "You cannot claim draw in this game"}]
    }

    function test_aRefusedClaimEndsTheDepartureAndKeepsLichessRefusal(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        snapshot.position_id = 7
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        var board = screen.item
        verify(board.opponentGone)
        board.requestGameAction({type: data.action}, data.action)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, data.action)
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: false})
        endpoint.reply({type: "GameActionFailed", game_id: "selected", request_id: request.request_id,
                        action: data.action, message: data.message})
        snapshot.opponent_departure = null
        endpoint.reply(snapshot)
        verify(!board.opponentGone)
        board.showGameActions = true
        verify(!findChild(board, "claimVictoryButton").visible)
        verify(!findChild(board, "claimDrawAction").visible)
        verify(board.boardNotice !== null)
        compare(board.boardNotice.text, data.message)
        verify(board.pendingActionRequest === null)
    }

    function test_cachedOpponentDepartureRestoresClaimsAndRespectsTheServerCountdown() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        snapshot.opponent_departure = {claim_win_in_seconds: 12}
        endpoint.reply(snapshot)
        compare(screen.item.gameActionsLabel(), "Opponent left")
        screen.item.showGameActions = true
        var claim = findChild(screen.item, "claimVictoryButton")
        var draw = findChild(screen.item, "claimDrawAction")
        verify(claim.visible)
        verify(!claim.enabled)
        compare(claim.text, "Claim victory (~12s)")
        verify(!draw.visible)

        endpoint.reply({type: "OpponentGone", game_id: "other", gone: true,
                        claim_win_in_seconds: 0})
        verify(!claim.enabled)
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0})
        verify(claim.enabled)
        verify(draw.visible)
        // The status line says "you can claim victory"; the button it points
        // to says the same.
        compare(screen.item.gameActionsLabel(), "Claim victory")
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: false})
        verify(!claim.visible)
        verify(!draw.visible)

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0})
        verify(claim.enabled)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        verify(!claim.visible)
        verify(!draw.visible)
        snapshot.opponent_departure = null
        endpoint.reply(snapshot)
        verify(!claim.visible)
        verify(!draw.visible)

        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        verify(claim.enabled)
        snapshot.outcome = {result: "white", reason: "Opponent resigned"}
        endpoint.reply(snapshot)
        verify(!screen.item.opponentGone)
    }

    // Claim victory sends the claim for this game once Lichess allows it,
    // and Game actions closes on it; while the countdown runs a click on
    // it sends nothing.
    function test_claimVictorySendsTheClaimOnceAllowed() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        snapshot.opponent_departure = {claim_win_in_seconds: 12}
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        var dialog = findChild(board, "gameActionsLoader").item
        verify(dialog !== null && waitForRendering(dialog))
        var claim = findChild(board, "claimVictoryButton")
        verify(claim.visible && !claim.enabled)
        var sentBefore = endpoint.sentMessages.length
        claim.clicked()
        compare(endpoint.sentMessages.length, sentBefore)
        compare(board.pendingActionRequest, null)

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0})
        verify(claim.enabled)
        waitForRendering(dialog)
        mouseClick(claim)
        compare(endpoint.sentMessages.length, sentBefore + 1)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "ClaimVictory")
        compare(request.expected_game_id, "selected")
        compare(board.pendingActionRequest.action, "ClaimVictory")
        compare(board.pendingActionRequest.request_id, request.request_id)
        verify(!board.showGameActions)
    }

    // Claim draw, once confirmed, sends the draw claim for this game.
    function test_confirmingTheDrawClaimSendsIt() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.game_stream_connected = true
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        var board = screen.item
        board.showGameActions = true
        var dialog = findChild(board, "gameActionsLoader").item
        verify(dialog !== null && waitForRendering(dialog))
        var claim = findChild(board, "claimDrawAction")
        verify(claim.visible)
        var primary = findChild(claim, "confirmActionPrimary")
        var sentBefore = endpoint.sentMessages.length
        primary.clicked()
        compare(primary.text, "Confirm draw claim")
        compare(endpoint.sentMessages.length, sentBefore)
        primary.clicked()
        compare(endpoint.sentMessages.length, sentBefore + 1)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "ClaimDraw")
        compare(request.expected_game_id, "selected")
        compare(board.pendingActionRequest.action, "ClaimDraw")
        compare(board.pendingActionRequest.request_id, request.request_id)
    }

    function test_seekIgnoresAnUnrelatedChallengeAndOpensItsMatch() {
        app.navigateTo("SeekScreen.qml")
        screen.item.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: screen.item.matchRequestId})
        verify(screen.item.waiting)
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "previous", board_supported: true}})
        verify(screen.item.waiting)
        endpoint.reply({type: "GameStarted", game_id: "challenge", from_realtime_lobby: false})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply({type: "GameStarted", game_id: "pool-match", from_realtime_lobby: true})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "pool-match"})
        verify(String(screen.source).endsWith("BoardScreen.qml"))
    }

    function test_incompatibleGameLeavesTheSeekActive_data() {
        return [
            {tag: "before acknowledgement", phase: "connecting"},
            {tag: "waiting", phase: "waiting"},
            {tag: "after stream closes", phase: "settling"}
        ]
    }

    function test_incompatibleGameLeavesTheSeekActive(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.submitSeek()
        var requestId = seek.matchRequestId
        var created = {type: "SeekCreated", request_id: requestId}
        if (data.phase !== "connecting") endpoint.reply(created)
        if (data.phase === "settling") endpoint.reply({type: "SeekEnded", request_id: requestId})
        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "GameStarted", game_id: "unplayable",
                        from_realtime_lobby: true, board_supported: false})
        compare(endpoint.sentMessages.length, sent)
        compare(screen.item, seek)
        compare(seek.matchRequestId, requestId)
        compare(seek.seekMatchBeforeAckId, "")

        endpoint.reply({type: "GameStarted", game_id: "playable",
                        from_realtime_lobby: true, board_supported: true})
        if (data.phase === "connecting") {
            compare(seek.seekMatchBeforeAckId, "playable")
            compare(endpoint.sentMessages.length, sent)
            endpoint.reply(created)
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages.slice(sent), [
            {type: "CancelMatch", request_id: requestId},
            {type: "ResumeGame", game_id: "playable"}
        ])
    }

    function test_seekFiltersAgainstSubmittedPreferences_data() {
        return [
            {tag: "Rapid before acknowledgement", phase: "connecting",
             minutes: 24, increment: 1, speed: "rapid", otherSpeed: "classical", rated: false, color: "white"},
            {tag: "Classical while waiting", phase: "waiting",
             minutes: 23, increment: 3, speed: "classical", otherSpeed: "rapid", rated: true, color: "black"},
            {tag: "random color after seek closes", phase: "settling",
             minutes: 8, increment: 0, speed: "rapid", otherSpeed: "classical", rated: true, color: "random"}
        ]
    }

    function test_seekFiltersAgainstSubmittedPreferences(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var minutes = findChild(seek, "minutesField")
        var increment = findChild(seek, "incrementField")
        minutes.text = String(data.minutes)
        increment.text = String(data.increment)
        seek.rated = data.rated
        seek.selectedColor = data.color
        seek.submitSeek()
        var requestId = seek.matchRequestId
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {
            type: "CreateSeek", request_id: requestId, minutes: data.minutes, increment: data.increment,
            rated: data.rated, color: data.color
        })
        var created = {type: "SeekCreated", request_id: requestId}
        if (data.phase !== "connecting") endpoint.reply(created)
        if (data.phase === "settling") endpoint.reply({type: "SeekEnded", request_id: requestId})

        minutes.text = data.speed === "rapid" ? "25" : "10"
        increment.text = "0"
        seek.rated = !data.rated
        seek.selectedColor = data.color === "white" ? "black" : "white"
        var game = {type: "GameStarted", from_realtime_lobby: true, board_supported: true,
                    speed: data.speed, rated: data.rated, color: data.color === "random" ? "black" : data.color}
        var sent = endpoint.sentMessages.length
        endpoint.reply(Object.assign({}, game, {game_id: "different-mode", rated: !data.rated}))
        endpoint.reply(Object.assign({}, game, {game_id: "different-speed", speed: data.otherSpeed}))
        if (data.color !== "random")
            endpoint.reply(Object.assign({}, game, {game_id: "different-color", color: seek.selectedColor}))
        compare(endpoint.sentMessages.length, sent)
        compare(seek.matchRequestId, requestId)
        compare(seek.seekMatchBeforeAckId, "")
        compare(screen.item, seek)

        endpoint.reply(Object.assign({}, game, {game_id: "matching"}))
        if (data.phase === "connecting") {
            compare(seek.seekMatchBeforeAckId, "matching")
            endpoint.reply(created)
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages.slice(sent), [
            {type: "CancelMatch", request_id: requestId},
            {type: "ResumeGame", game_id: "matching"}
        ])
    }

    // New game docks its game-starting action below the paged form and the
    // form's feedback; it shows whole above Back (or the screen's bottom).
    function seekActionInView(seek, action) {
        var pager = findChild(seek, "seekFlickable")
        var error = findChild(seek, "seekErrorText")
        var back = findChild(seek, "matchBackButton")
        var top = action.mapToItem(seek, 0, 0).y
        return action.visible && top >= pager.y + pager.height - 0.5 &&
            (!error.visible || top >= error.y + error.height - 0.5) &&
            top + action.height <= (back && back.visible ? back.y : seek.height) + 0.5
    }

    function test_matchmakingCanBeCancelledBeforeAcknowledgement_data() {
        return [{tag: "seek", direct: false}, {tag: "direct challenge", direct: true}]
    }

    function test_matchmakingCanBeCancelledBeforeAcknowledgement(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        if (data.direct) pager.pageDown()
        function submit() {
            if (data.direct) {
                findChild(seek, "usernameField").text = "opponent"
                seek.submitChallenge()
            } else seek.submitSeek()
            return endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        }
        var first = submit()
        verify(first > 0)
        var cancel = findChild(seek, "cancelMatchButton")
        verify(cancel && cancel.visible && cancel.enabled)
        // The backend withdraws a real-time challenge left before Lichess
        // settles it, even one still being sent.
        compare(cancel.text, data.direct ? "Cancel challenge" : "Cancel")
        var hint = findChild(seek, "stopWaitingHint")
        compare(hint.visible, data.direct)
        if (data.direct) compare(hint.text, "Cancelling withdraws the challenge on Lichess.")
        verify(!findChild(seek, "findOpponentButton").visible)
        tryVerify(function() {
            return cancel.mapToItem(pager, 0, 0).y >= 0 &&
                cancel.mapToItem(pager, 0, cancel.height).y <= pager.pageHeight &&
                (!data.direct || hint.mapToItem(pager, 0, hint.height).y <= pager.pageHeight)
        })
        cancel.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CancelMatch", request_id: first})
        compare(seek.pendingAction, "")
        verify(seek.showingSetup)
        verify(!hint.visible)

        var second = submit()
        verify(first !== second)
        var createdType = data.direct ? "ChallengeCreated" : "SeekCreated"
        var failedType = data.direct ? "ChallengeCreateFailed" : "SeekFailed"
        endpoint.reply({type: createdType, game_id: "previous", request_id: first})
        endpoint.reply({type: failedType, request_id: first, message: "Old failure"})
        verify(!seek.waiting)
        compare(seek.formError, "")
        endpoint.reply({type: createdType, game_id: "current", request_id: second})
        verify(seek.waiting)
        compare(cancel.text, data.direct ? "Cancel challenge" : "Cancel")
        compare(hint.visible, data.direct)
    }

    function test_seekMatchBeforeTheAckWaitsForSuccess() {
        app.navigateTo("SeekScreen.qml")
        screen.item.submitSeek()
        endpoint.reply({type: "GameStarted", game_id: "old-match", from_realtime_lobby: true})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply({type: "SeekFailed", request_id: screen.item.matchRequestId,
                        message: "Could not create seek"})
        verify(String(screen.source).endsWith("SeekScreen.qml"))

        screen.item.submitSeek()
        endpoint.reply({type: "GameStarted", game_id: "new-match", from_realtime_lobby: true})
        endpoint.reply({type: "SeekCreated", request_id: screen.item.matchRequestId})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "new-match"})
    }

    function test_seekEndsAndCanBeRestartedWithoutAStaleReply() {
        app.navigateTo("SeekScreen.qml")
        screen.item.submitSeek()
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "SeekCreated", request_id: first})
        endpoint.reply({type: "SeekEnded", request_id: first})
        compare(screen.item.waitingLabel, "Checking for a match…")
        tryCompare(screen.item, "waiting", false, 6500)
        verify(findChild(screen.item, "seekEndedNotice").visible)
        var pager = findChild(screen.item, "seekFlickable")
        var retry = findChild(screen.item, "findOpponentButton")
        tryVerify(function() { return seekActionInView(screen.item, retry) })
        compare(retry.text, "Search again")
        verify(findChild(screen.item, "editSeekSetupButton").visible)

        retry.clicked()
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(first !== second)
        endpoint.reply({type: "SeekCreated", request_id: second})
        endpoint.reply({type: "SeekEnded", request_id: first})
        compare(screen.item.waitingLabel, "Waiting for an opponent…")
        verify(screen.item.waiting)
    }

    function test_seekCanOpenAMatchAnnouncedAfterTheConnectionCloses() {
        app.navigateTo("SeekScreen.qml")
        screen.item.submitSeek()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "SeekCreated", request_id: request})
        endpoint.reply({type: "SeekEnded", request_id: request})
        compare(screen.item.waitingLabel, "Checking for a match…")
        endpoint.reply({type: "GameStarted", game_id: "late-match", from_realtime_lobby: true})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "late-match"})
    }

    function test_directChallengeOpensOnlyItsAcceptedGame() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        var section = findChild(seek, "playerChallengeSection")
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        tryVerify(function() { return section.y > 0 })
        pager.moveTo(section.y)
        screen.item.submitChallenge()
        var first = screen.item.matchRequestId
        endpoint.reply({type: "ChallengeCreated", game_id: "outgoing", request_id: first})
        endpoint.reply({type: "GameStarted", game_id: "outgoing", from_realtime_lobby: false})
        endpoint.reply({type: "GameStarted", game_id: "unrelated", from_realtime_lobby: true})
        endpoint.reply({type: "ChallengeResolved", game_id: "previous", request_id: first,
                        error: "Old challenge"})
        verify(screen.item.waiting)
        endpoint.reply({type: "ChallengeResolved", game_id: "outgoing", request_id: first,
                        error: "Challenge declined."})
        compare(screen.item.formError, "Challenge declined.")
        verify(!screen.item.waiting)
        var retry = findChild(seek, "challengePlayerButton")
        tryVerify(function() { return seekActionInView(seek, retry) })
        // The declined challenge returns to its opponent field, shown whole.
        tryVerify(function() { return pager.shows(section.mapToItem(section.parent, 0, 0).y, section.height) })

        screen.item.submitChallenge()
        var second = screen.item.matchRequestId
        endpoint.reply({type: "ChallengeCreated", game_id: "accepted", request_id: second})
        endpoint.reply({type: "ChallengeResolved", game_id: "accepted", request_id: second, error: null})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "accepted"})
    }

    function test_directChallengeValidatesUsernameBeforeSubmitting() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var username = findChild(seek, "usernameField")
        var sent = endpoint.sentMessages.length
        for (var name of ["  ", "a", "two words", "José", "chess.example",
                          "abcdefghijklmnopqrstuvwxy123456"]) {
            username.text = name
            seek.submitChallenge()
            verify(seek.formError.indexOf("username") !== -1, name)
            verify(seek.showingSetup, name)
            compare(endpoint.sentMessages.length, sent, name)
        }
        username.text = " 1_Friend- "
        seek.submitChallenge()
        compare(seek.formError, "")
        compare(endpoint.sentMessages[sent].type, "CreateChallenge")
        compare(endpoint.sentMessages[sent].username, "1_Friend-")
    }

    function submitDirectChallenge() {
        findChild(screen.item, "usernameField").text = "opponent"
        screen.item.submitChallenge()
        return screen.item.matchRequestId
    }

    function test_directChallengeRecoversFromLostConnection_data() {
        return [{tag: "start before the challenge ID", phase: "connecting"},
                {tag: "start while waiting for acceptance", phase: "waiting"},
                {tag: "start after stream loss", phase: "settling"}]
    }

    function test_directChallengeRecoversFromLostConnection(data) {
        app.navigateTo("SeekScreen.qml")
        var request = submitDirectChallenge()
        var started = {type: "GameStarted", game_id: "direct01", board_supported: true}
        endpoint.reply({type: "GameStarted", game_id: "unrelated", board_supported: true})
        if (data.phase === "connecting") endpoint.reply(started)
        endpoint.reply({type: "ChallengeCreated", game_id: "direct01", request_id: request})
        if (data.phase === "waiting") endpoint.reply(started)
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply({type: "ChallengeResolved", game_id: "direct01", request_id: request,
                        error: "Lost the challenge connection.", connection_lost: true})
        if (data.phase === "settling") {
            compare(screen.item.waitingLabel, "Checking if the game started…")
            endpoint.reply(started)
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        endpoint.reply(started)
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" }),
                [{type: "ResumeGame", game_id: "direct01"}])
    }

    function test_directChallengeLostConnectionRequiresAPlayableExactMatch() {
        app.navigateTo("SeekScreen.qml")
        var request = submitDirectChallenge()
        endpoint.reply({type: "ChallengeCreated", game_id: "direct01", request_id: request})
        endpoint.reply({type: "GameStarted", game_id: "direct01", board_supported: false})
        endpoint.reply({type: "ChallengeResolved", game_id: "direct01", request_id: request,
                        error: "Lost the challenge connection.", connection_lost: true})
        endpoint.reply({type: "GameStarted", game_id: "unrelated", board_supported: true})
        compare(screen.item.waitingLabel, "Checking if the game started…")
        tryCompare(screen.item, "formError", "Lost the challenge connection.", 6500)
        verify(screen.item.showingSetup)
        endpoint.reply({type: "GameStarted", game_id: "direct01", board_supported: true})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
    }

    function test_directChallengeLostConnectionDoesNotSurviveCancellation() {
        app.navigateTo("SeekScreen.qml")
        var request = submitDirectChallenge()
        endpoint.reply({type: "ChallengeCreated", game_id: "direct01", request_id: request})
        var lost = {type: "ChallengeResolved", game_id: "direct01", request_id: request,
                    error: "Lost the challenge connection.", connection_lost: true}
        var stopWaiting = findChild(screen.item, "cancelMatchButton")
        compare(stopWaiting.text, "Cancel challenge")
        // A lost connection leaves the challenge open on Lichess, as its game
        // may have started: leaving now only stops waiting.
        endpoint.reply(lost)
        compare(stopWaiting.text, "Stop waiting")
        compare(findChild(screen.item, "stopWaitingHint").text,
                "The challenge is withdrawn as soon as Lichess can be reached, unless your opponent accepted first.")
        stopWaiting.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CancelMatch", request_id: request})
        endpoint.reply({type: "GameStarted", game_id: "direct01", board_supported: true})
        verify(screen.item.showingSetup)
        var nextRequest = submitDirectChallenge()
        endpoint.reply({type: "ChallengeCreated", game_id: "direct02", request_id: nextRequest})
        endpoint.reply(lost)
        compare(screen.item.waitingLabel, "Challenge sent, waiting for a reply…")
        compare(screen.item.formError, "")
    }

    function test_openChallengeMatchesTheShareableLink_data() {
        return [
            {tag: "compatible", supported: true},
            {tag: "legacy", supported: undefined},
            {tag: "incompatible", supported: false}
        ]
    }

    function test_openChallengeMatchesTheShareableLink(data) {
        app.navigateTo("SeekScreen.qml")
        screen.item.submitOpenChallenge()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "OpenChallengeCreated", game_id: "link",
                        request_id: request,
                        url: "https://lichess.org/game/link", url_white: "white", url_black: "black"})
        endpoint.reply({type: "GameStarted", game_id: "other", from_realtime_lobby: false})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "GameStarted", game_id: "link", from_realtime_lobby: false,
                        board_supported: data.supported})
        if (data.supported === false) {
            compare(endpoint.sentMessages.length, sent)
            verify(String(screen.source).endsWith("SeekScreen.qml"))
            compare(screen.item.formError, "This game cannot be played on the tablet.")
            return
        }
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "link"})
    }

    function test_openChallengeQrFollowsTheSelectedLink_data() {
        return [{tag: "Paper Pro Move", width: 954, height: 1696, nextPage: false},
                {tag: "Paper Pro in dark mode", width: 1620, height: 2160, darkMode: true, nextPage: false}]
    }

    function test_openChallengeQrFollowsTheSelectedLink(data) {
        width = data.width
        height = data.height
        app.darkMode = data.darkMode === true
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        var create = findChild(seek, "openChallengeButton")
        seek.selectMode("open")
        verify(waitForRendering(seek))
        pager.showPageContaining(create.y, create.height)
        mouseClick(create, create.width / 2, create.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "CreateOpenChallenge")

        var url = "https://lichess.org/ovdODEHx"
        var matrices = {
            join: {size: 2, rows: ["10", "10"]},
            white: {size: 2, rows: ["01", "01"]},
            black: {size: 2, rows: ["11", "00"]}
        }
        endpoint.reply({type: "OpenChallengeCreated", request_id: request.request_id,
                        game_id: "ovdODEHx", url: url, qr_codes: matrices,
                        url_white: url + "?color=white", url_black: url + "?color=black"})
        var share = findChild(seek, "openChallengeShare")
        var qr = findChild(share, "openChallengeQr")
        var sides = findChild(share, "openChallengeSide")
        var address = findChild(share, "openChallengeUrl")
        verify(waitForRendering(share))
        tryVerify(function() {
            var top = share.mapToItem(pager, 0, 0).y
            return top >= -0.5 && top + share.height <= pager.pageHeight + 0.5
        })
        verify(qr.visible)
        compare(findChild(pager, "pageDownButton").enabled, data.nextPage)
        compare(qr.lightColor, "#ffffff")
        compare(qr.darkColor, "#000000")
        compare(address.text, url)
        compare(qr.rows, matrices.join.rows)

        mouseClick(sides, sides.width / 2, sides.height / 2)
        compare(address.text, url + "?color=white")
        compare(qr.rows, matrices.white.rows)
        mouseClick(sides, sides.width * 5 / 6, sides.height / 2)
        compare(address.text, url + "?color=black")
        compare(qr.rows, matrices.black.rows)
        mouseClick(sides, sides.width / 6, sides.height / 2)
        compare(address.text, url)
        compare(qr.rows, matrices.join.rows)
    }

    function test_computerActionStatesItsModeWithRatedSelected_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696, color: "white", colorX: 1 / 6},
            {tag: "Paper Pro", width: 1620, height: 2160, color: "black", colorX: 1 / 2}
        ]
    }

    function test_computerActionStatesItsModeWithRatedSelected(data) {
        width = data.width
        height = data.height
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        verify(waitForRendering(seek))
        var rating = findChild(seek, "gameTypeControl")
        verify(rating.visible)
        mouseClick(rating, rating.width * 3 / 4, rating.height / 2)
        compare(rating.value, "rated")
        var color = findChild(seek, "colorControl")
        mouseClick(color, color.width * data.colorX, color.height / 2)
        compare(color.value, data.color)

        findChild(seek, "minutesField").text = "7"
        findChild(seek, "incrementField").text = "3"
        var computerTab = findChild(seek, "seekMode_computer")
        mouseClick(computerTab, computerTab.width / 2, computerTab.height / 2)
        verify(waitForRendering(seek))
        // Rated is a player-game choice; the computer form leaves it out.
        verify(!rating.visible)
        var levels = findChild(seek, "computerLevelControl")
        mouseClick(levels, levels.width * 5.5 / 8, levels.height / 2)
        var section = findChild(seek, "computerSection")
        pager.showPageContaining(section.y, section.height)
        var start = findChild(seek, "computerGameButton")
        verify(waitForRendering(start))
        compare(start.text, "Start casual computer game")
        verify(start.width >= start.naturalWidth)
        mouseClick(start, start.width / 2, start.height / 2)
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(first, {type: "ChallengeAi", request_id: seek.matchRequestId,
                        minutes: 7, increment: 3, level: 6, color: data.color})
        verify(!start.enabled)
        var pageOffset = pager.contentY
        endpoint.reply({type: "MatchCreationFailed", request_id: first.request_id, message: "Try again"})
        compare(rating.value, "rated")
        compare(start.text, "Start casual computer game")
        verify(start.enabled)
        verify(waitForRendering(start))
        compare(pager.contentY, pageOffset)
        mouseClick(start, start.width / 2, start.height / 2)
        var retry = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        verify(retry.request_id > first.request_id)
        compare(retry, Object.assign({}, first, {request_id: retry.request_id}))
    }

    function test_gameCreationCooldownBlocksAllActionsUntilExpiry_data() {
        var actions = [
            {tag: "seek", button: "findOpponentButton", request: "CreateSeek", failure: "SeekFailed"},
            {tag: "direct", button: "challengePlayerButton", request: "CreateChallenge", failure: "ChallengeCreateFailed"},
            {tag: "computer", button: "computerGameButton", request: "ChallengeAi", failure: "MatchCreationFailed"},
            {tag: "link", button: "openChallengeButton", request: "CreateOpenChallenge", failure: "MatchCreationFailed"}
        ]
        // An outage holds every route. A rate limit holds only its group
        // (test_aRateLimitHoldsOnlyItsGroupOfRoutes), and a challenge's is
        // the account's own (test_aChallengeRateLimitHoldsOnlyChallenges).
        return actions.map(function(action) {
            return Object.assign({}, action, {tag: action.tag + "-maintenance", wait_reason: "unavailable"})
        })
    }

    function test_gameCreationCooldownBlocksAllActionsUntilExpiry(data) {
        function creationRequests() {
            var types = ["CreateSeek", "CreateChallenge", "ChallengeAi", "CreateOpenChallenge"]
            return Array.prototype.filter.call(endpoint.sentMessages, function(msg) {
                return types.indexOf(msg.type) !== -1
            })
        }
        function verifyActionsDisabled(seek) {
            var buttons = ["findOpponentButton", "challengePlayerButton", "computerGameButton", "openChallengeButton"]
            for (var i = 0; i < buttons.length; i++) verify(!findChild(seek, buttons[i]).enabled)
        }
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        findChild(seek, "usernameField").text = "opponent"
        findChild(seek, data.button).clicked()
        var request = creationRequests()[0]
        compare(request.type, data.request)
        var before = Date.now()
        var delay = 5000000000
        endpoint.reply({type: data.failure, request_id: request.request_id, message: "Wait",
                        retry_after_ms: delay, wait_reason: data.wait_reason})
        verify(seek.showingSetup)
        verifyActionsDisabled(seek)
        var notice = data.wait_reason
            ? "Lichess game creation is temporarily unavailable. Try again shortly."
            : "Lichess is limiting game creation. Try again shortly."
        compare(findChild(seek, "seekErrorText").text, notice)
        var deadline = app.matchCreationRetryAt
        verify(deadline >= before + delay && deadline <= Date.now() + delay)

        app.navigateTo("HomeScreen.qml")
        app.navigateTo("SeekScreen.qml")
        seek = screen.item
        findChild(seek, "usernameField").text = "opponent"
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 59800,
                        wait_reason: data.wait_reason ? undefined : "unavailable"})
        compare(app.matchCreationRetryAt, deadline)
        compare(findChild(seek, "seekErrorText").text, notice)
        verifyActionsDisabled(seek)
        var action = findChild(seek, data.button)
        action.clicked()
        compare(creationRequests().length, 1)
        app.matchCreationRetryAt = Date.now() + 50
        tryCompare(action, "enabled", true)
        verify(!findChild(seek, "seekErrorText").visible)
        compare(creationRequests().length, 1)
        action.clicked()
        compare(creationRequests().length, 2)
        compare(creationRequests()[1].type, data.request)
        verify(creationRequests()[1].request_id > request.request_id)
    }

    function test_matchCreationCooldownIsRestoredBeforeOpeningSetup_data() {
        return [
            {tag: "rate limit", notice: "Lichess is limiting game creation. Try again shortly."},
            {tag: "maintenance", wait_reason: "unavailable",
             notice: "Lichess game creation is temporarily unavailable. Try again shortly."}
        ]
    }

    function test_matchCreationCooldownIsRestoredBeforeOpeningSetup(data) {
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 59800, wait_reason: data.wait_reason})
        app.navigateTo("SeekScreen.qml")
        verify(screen.item.matchCreationCoolingDown)
        verify(!findChild(screen.item, "computerGameButton").enabled)
        verify(findChild(screen.item, "seekErrorText").visible)
        compare(findChild(screen.item, "seekErrorText").text, data.notice)
    }

    // Lichess rate-limits game creation per address in two groups, seeks
    // with computer games (setupPost) and challenges with open links
    // (challenge.create.ip): a limit holds only its group, told by a
    // failure or replayed with the group it holds. A replayed wait that
    // names no group holds every route.
    function test_aRateLimitHoldsOnlyItsGroupOfRoutes_data() {
        var seeks = {held: ["seek", "computer"], free: ["challenge", "open"], cooldown: "seeksAndComputerCooldown",
                     notice: "Lichess is limiting seeks and computer games. Try again shortly."}
        var links = {held: ["challenge", "open"], free: ["seek", "computer"], cooldown: "challengesAndLinksCooldown",
                     notice: "Lichess is limiting challenges and open links. Try again shortly."}
        return [
            Object.assign({tag: "a seek's failure", mode: "seek", failure: "SeekFailed"}, seeks),
            Object.assign({tag: "a computer game's failure", mode: "computer", failure: "MatchCreationFailed"}, seeks),
            Object.assign({tag: "an open link's failure", mode: "open", failure: "MatchCreationFailed"}, links),
            Object.assign({tag: "a challenge refused for the links' wait", mode: "challenge",
                           failure: "ChallengeCreateFailed", failure_held_routes: "challenges_and_links"}, links),
            Object.assign({tag: "replayed for seeks and computer games", held_routes: "seeks_and_computer"}, seeks),
            Object.assign({tag: "replayed for challenges and links", held_routes: "challenges_and_links"}, links),
            {tag: "replayed for no named group", held_routes: null, held: ["seek", "computer", "challenge", "open"],
             free: [], notice: "Lichess is limiting game creation. Try again shortly."}
        ]
    }

    function test_aRateLimitHoldsOnlyItsGroupOfRoutes(data) {
        var buttons = {seek: "findOpponentButton", computer: "computerGameButton",
                       challenge: "challengePlayerButton", open: "openChallengeButton"}
        var requests = {seek: "CreateSeek", computer: "ChallengeAi", challenge: "CreateChallenge",
                        open: "CreateOpenChallenge"}
        function sent(mode) {
            return Array.prototype.filter.call(endpoint.sentMessages, function(msg) {
                return msg.type === requests[mode]
            })
        }
        if (data.held_routes !== undefined) {
            var replay = {type: "MatchCreationCooldown", retry_after_ms: 60000}
            if (data.held_routes) replay.held_routes = data.held_routes
            endpoint.reply(replay)
        }
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var error = findChild(seek, "seekErrorText")
        findChild(seek, "usernameField").text = "opponent"
        if (data.failure) {
            seek.selectMode(data.mode)
            findChild(seek, buttons[data.mode]).clicked()
            var request = sent(data.mode)[0]
            verify(request)
            var failure = {type: data.failure, request_id: request.request_id,
                           message: "Lichess is limiting game creation. Try again in 60s.", retry_after_ms: 60000}
            if (data.failure_held_routes) failure.held_routes = data.failure_held_routes
            endpoint.reply(failure)
        }
        verify(seek.showingSetup)
        compare(app.matchCreationRetryAt > 0, data.free.length === 0)
        verify(!findChild(app, "challengeCreationCooldown").running)
        function verifyHeld() {
            data.held.forEach(function(mode) {
                seek.selectMode(mode)
                var button = findChild(seek, buttons[mode])
                verify(!button.enabled, mode)
                compare(error.text, data.notice, mode)
                var before = sent(mode).length
                button.clicked()
                compare(sent(mode).length, before, mode)
            })
        }
        verifyHeld()

        // The other group starts meanwhile, without the notice; its own
        // refusal is its own.
        data.free.forEach(function(mode) {
            seek.selectMode(mode)
            verify(findChild(seek, buttons[mode]).enabled, mode)
            verify(!error.visible, mode)
        })
        if (data.free.length > 0) {
            var other = data.free[1]
            seek.selectMode(other)
            findChild(seek, buttons[other]).clicked()
            var otherRequest = sent(other)
            compare(otherRequest.length, 1)
            endpoint.reply({type: "MatchCreationFailed", request_id: otherRequest[0].request_id, message: "Not now"})
            verify(seek.showingSetup)
            compare(error.text, "Not now")
            verify(findChild(seek, buttons[other]).enabled)
            verifyHeld()
        }

        // The wait's end lets the group go.
        if (data.cooldown) findChild(app, data.cooldown).retryAt = Date.now() + 50
        else app.matchCreationRetryAt = Date.now() + 50
        var first = data.held[0]
        seek.selectMode(first)
        tryCompare(findChild(seek, buttons[first]), "enabled", true)
        verify(!error.visible)
        var sentBefore = sent(first).length
        findChild(seek, buttons[first]).clicked()
        compare(sent(first).length, sentBefore + 1)
    }

    // lila posts a correspondence seek without the setup limit that real-
    // time seeks share with computer games: the seeks' wait leaves it free,
    // computer games stay held (by days too), and a wait the post itself
    // meets names no group, so it holds every route.
    function test_aCorrespondenceSeekIsOutsideTheSeeksWait() {
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 60000, held_routes: "seeks_and_computer"})
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var error = findChild(seek, "seekErrorText")
        var find = findChild(seek, "findOpponentButton")
        var computer = findChild(seek, "computerGameButton")
        var notice = "Lichess is limiting seeks and computer games. Try again shortly."
        seek.selectMode("seek")
        verify(!find.enabled)
        compare(error.text, notice)

        seek.correspondence = true
        verify(seek.correspondenceActive)
        verify(find.enabled)
        verify(!error.visible)
        seek.selectMode("computer")
        verify(seek.correspondenceActive)
        verify(!computer.enabled)
        compare(error.text, notice)
        var sentBefore = endpoint.sentMessages.length
        seek.submitComputerGame()
        compare(endpoint.sentMessages.length, sentBefore)

        seek.selectMode("seek")
        verify(find.enabled)
        find.clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "CreateSeek")
        verify(request.days > 0)
        compare(app.matchCreationRetryAt, 0)
        endpoint.reply({type: "SeekFailed", request_id: request.request_id, retry_after_ms: 45000,
                        message: "Lichess is limiting game creation. Try again in 45s."})
        verify(seek.showingSetup)
        verify(app.matchCreationRetryAt > 0)
        verify(!find.enabled)
        compare(error.text, "Lichess is limiting game creation. Try again shortly.")
        findChild(seek, "usernameField").text = "opponent"
        ;["challenge", "open"].forEach(function(mode) {
            seek.selectMode(mode)
            verify(!findChild(seek, mode === "open" ? "openChallengeButton" : "challengePlayerButton").enabled, mode)
        })
    }

    // Lichess limits challenges to a player per account, and seeks, computer
    // games and open challenges per address: a rate-limited challenge holds
    // only challenges, told by its own failure or replayed to a reloaded app.
    function test_aChallengeRateLimitHoldsOnlyChallenges_data() {
        return [{tag: "its own failure", replayed: false},
                {tag: "replayed before New game opens", replayed: true}]
    }

    function test_aChallengeRateLimitHoldsOnlyChallenges(data) {
        function sent(type) {
            return Array.prototype.filter.call(endpoint.sentMessages, function(msg) { return msg.type === type })
        }
        var notice = "Lichess is limiting challenges from this account. Try again shortly."
        if (data.replayed) endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 60000, challenges_only: true})
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var challenge = findChild(seek, "challengePlayerButton")
        var error = findChild(seek, "seekErrorText")
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "opponent"
        if (!data.replayed) {
            challenge.clicked()
            var request = sent("CreateChallenge")[0]
            endpoint.reply({type: "ChallengeCreateFailed", request_id: request.request_id,
                            message: "Lichess is limiting game creation. Try again in 60s.", retry_after_ms: 60000})
        }
        var sentChallenges = sent("CreateChallenge").length
        compare(app.matchCreationRetryAt, 0)
        verify(!seek.matchCreationCoolingDown)
        verify(seek.challengeCreationCoolingDown)
        verify(!challenge.enabled)
        verify(error.visible)
        compare(error.text, notice)
        challenge.clicked()
        compare(sent("CreateChallenge").length, sentChallenges)

        // The other routes start meanwhile, without the notice.
        var others = [{mode: "seek", button: "findOpponentButton"}, {mode: "open", button: "openChallengeButton"},
                      {mode: "computer", button: "computerGameButton"}]
        others.forEach(function(other) {
            seek.selectMode(other.mode)
            verify(findChild(seek, other.button).enabled, other.mode)
            verify(!error.visible, other.mode)
        })
        findChild(seek, "computerGameButton").clicked()
        var computer = sent("ChallengeAi")
        compare(computer.length, 1)
        endpoint.reply({type: "MatchCreationFailed", request_id: computer[0].request_id, message: "No bots now"})
        compare(error.text, "No bots now")
        seek.selectMode("challenge")
        compare(error.text, notice)

        // The wait's end lets the challenge go.
        findChild(app, "challengeCreationCooldown").retryAt = Date.now() + 50
        tryCompare(challenge, "enabled", true)
        verify(!error.visible)
        challenge.clicked()
        compare(sent("CreateChallenge").length, sentChallenges + 1)
    }

    // The challenge wait is its account's, through a sign-out too, as the
    // backend keeps it; a wait for the address stays for any account. One
    // replayed before the sign-in that names its account is that account's.
    function test_theChallengeWaitIsItsAccountsOwn_data() {
        return [{tag: "the same account after a sign-out", signOut: true, account: "player", kept: true},
                {tag: "another account", signOut: false, account: "other", kept: false},
                {tag: "another account after a sign-out", signOut: true, account: "other", kept: false},
                {tag: "replayed before the sign-in", signOut: true, replayedSignedOut: true, account: "other",
                 kept: true}]
    }

    function test_theChallengeWaitIsItsAccountsOwn(data) {
        var challengeWait = findChild(app, "challengeCreationCooldown")
        if (!data.replayedSignedOut)
            endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 60000, challenges_only: true})
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 30000})
        if (data.signOut) endpoint.reply({type: "SignedOut", token_revoked: true})
        if (data.replayedSignedOut) {
            verify(!app.hasToken)
            endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 60000, challenges_only: true})
        }
        verify(challengeWait.running)
        endpoint.reply({type: "TokenVerified", username: data.account})
        compare(app.username, data.account)
        compare(challengeWait.running, data.kept)
        verify(app.matchCreationRetryAt > 0)
        app.navigateTo("SeekScreen.qml")
        compare(screen.item.challengeCreationCoolingDown, data.kept)
        verify(screen.item.matchCreationCoolingDown)
        // A later account change still goes by the account the wait is now.
        if (data.kept) {
            endpoint.reply({type: "TokenVerified", username: "third"})
            verify(!challengeWait.running)
        }
    }

    // The backend keeps a challenge's limit with the account that met it and
    // sends it again right after that account's next sign-in: the wait that
    // follows a TokenVerified is the account it named, so A, then B, then A
    // again holds A's challenges and never B's.
    function test_aReturningAccountGetsItsChallengeWaitBack() {
        var challengeWait = findChild(app, "challengeCreationCooldown")
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 60000, challenges_only: true})
        verify(challengeWait.running)
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(!challengeWait.running)
        app.navigateTo("SeekScreen.qml")
        verify(!screen.item.challengeCreationCoolingDown)
        endpoint.reply({type: "TokenVerified", username: "player"})
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 45000, challenges_only: true})
        verify(challengeWait.running)
        compare(challengeWait.account, "player")
        app.navigateTo("SeekScreen.qml")
        verify(screen.item.challengeCreationCoolingDown)
        verify(!screen.item.matchCreationCoolingDown)
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(!challengeWait.running)
    }

    // The backend keeps the chat and game-action waits with the account that
    // met them, as Lichess limits each user, and sends neither again at a
    // sign-in: another account signs in to neither, and one back again,
    // through a sign-out too, finds its own still counting. The move wait is
    // the tablet's, as the backend keeps it.
    function test_theChatAndActionWaitsAreEachAccountsOwn_data() {
        return [{tag: "straight to another account", signOut: false},
                {tag: "through a sign-out", signOut: true}]
    }

    function test_theChatAndActionWaitsAreEachAccountsOwn(data) {
        var chatWait = findChild(app, "chatCooldown")
        var actionWait = findChild(app, "gameActionCooldown")
        var moveWait = findChild(app, "moveSubmissionCooldown")
        function signIn(account) {
            if (data.signOut) endpoint.reply({type: "SignedOut", token_revoked: true})
            endpoint.reply({type: "TokenVerified", username: account})
            compare(app.username, account)
        }
        function openBoard() {
            app.openGame("active")
            endpoint.reply(boardState("active"))
            return screen.item
        }
        endpoint.reply({type: "ChatFailed", game_id: "active", text: "Hello", message: "Wait.",
                        retry_after_ms: 60000})
        endpoint.reply({type: "GameActionCooldown", retry_after_ms: 90000, wait_reason: "unavailable"})
        endpoint.reply({type: "MoveSubmissionCooldown", retry_after_ms: 120000})
        verify(chatWait.running && actionWait.running && actionWait.unavailable && moveWait.running)
        var chatAt = chatWait.retryAt
        var actionAt = actionWait.retryAt

        signIn("other")
        verify(!chatWait.running && !actionWait.running && !actionWait.unavailable)
        verify(moveWait.running)
        var board = openBoard()
        verify(!board.chatCoolingDown && !board.gameActionCoolingDown)
        verify(board.moveSubmissionCoolingDown)
        endpoint.reply({type: "ChatFailed", game_id: "active", text: "Hello", message: "Wait.",
                        retry_after_ms: 30000})
        verify(chatWait.running && board.chatCoolingDown)
        var otherChatAt = chatWait.retryAt

        // The first account's waits come back as they were, its cased name
        // the same account.
        signIn("Player")
        compare(chatWait.retryAt, chatAt)
        compare(actionWait.retryAt, actionAt)
        verify(actionWait.unavailable)
        board = openBoard()
        verify(board.chatCoolingDown && board.gameActionCoolingDown && board.gameActionUnavailable)

        // A wait that ran out while its account was signed in is not kept,
        // nor one that ran out while its account was away brought back.
        signIn("other")
        compare(chatWait.retryAt, otherChatAt)
        verify(!actionWait.running)
        chatWait.retryAt = Date.now() + 1
        tryCompare(chatWait, "running", false)
        var later = Date.now() + 100000
        chatWait.wallClock = function() { return later }
        actionWait.wallClock = function() { return later }
        signIn("player")
        verify(!chatWait.running && !actionWait.running && !actionWait.unavailable)
        signIn("other")
        verify(!chatWait.running && !actionWait.running)
    }

    function test_aClockSetBackNeverLengthensAnAccountsWait_data() {
        return [{tag: "no set-back", setBack: ""},
                {tag: "set back before the account leaves", setBack: "before"},
                {tag: "set back while the account is away", setBack: "away"}]
    }

    // Each wait keeps the time awake it had left as far as the clock can
    // tell. A clock set back leaves that unknown, and the wait goes rather
    // than outlasting itself: the backend still holds it and names the time
    // left at the next try.
    function test_aClockSetBackNeverLengthensAnAccountsWait(data) {
        var chatWait = findChild(app, "chatCooldown")
        var actionWait = findChild(app, "gameActionCooldown")
        var clock = Date.now()
        ;[chatWait, actionWait].forEach(function(wait) { wait.wallClock = function() { return clock } })
        endpoint.reply({type: "ChatFailed", game_id: "active", text: "Hello", message: "Wait.",
                        retry_after_ms: 60000})
        endpoint.reply({type: "GameActionCooldown", retry_after_ms: 90000, wait_reason: "unavailable"})
        compare(chatWait.retryAt, clock + 60000)
        compare(actionWait.retryAt, clock + 90000)

        // Time goes by before any count ticks again.
        clock += 1500
        if (data.setBack === "before") clock -= 3600000
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(!chatWait.running && !actionWait.running)
        clock += 20000
        if (data.setBack === "away") clock -= 120000
        endpoint.reply({type: "TokenVerified", username: "player"})
        if (data.setBack !== "") {
            verify(!chatWait.running && !actionWait.running)
            verify(!actionWait.unavailable)
            return
        }
        // The time each had left, less the time away.
        compare(chatWait.retryAt, clock + 38500)
        compare(actionWait.retryAt, clock + 68500)
        verify(actionWait.unavailable)

        // A clock set back while the waits run, found when the account
        // leaves, drops them as well.
        clock -= 3600000
        endpoint.reply({type: "TokenVerified", username: "other"})
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(!chatWait.running && !actionWait.running)
    }

    function test_aWaitReplayedToAReloadedScreenIsOnlyTheSignedInAccounts_data() {
        return [{tag: "signed in at the reload", signedIn: true, adopted: true},
                {tag: "signed out at the reload", signedIn: false, adopted: false},
                {tag: "signed out after a sign-in", signedIn: true, signOutAfter: true, adopted: true}]
    }

    function test_aWaitReplayedToAReloadedScreenIsOnlyTheSignedInAccounts(data) {
        var reopened = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        var reopenedEndpoint = findChild(reopened, "testAppLoadEndpoint")
        var actionWait = findChild(reopened, "gameActionCooldown")
        if (data.signOutAfter) reopenedEndpoint.reply({type: "TokenVerified", username: "player"})
        // The backend replays the action wait before it says who is signed in.
        reopenedEndpoint.reply({type: "GameActionCooldown", retry_after_ms: 90000, wait_reason: "unavailable"})
        verify(actionWait.running && actionWait.unavailable)
        if (!data.signedIn || data.signOutAfter) reopenedEndpoint.reply({type: "AuthenticationRequired"})
        var first = data.signedIn ? "player" : "other"
        reopenedEndpoint.reply({type: "TokenVerified", username: first})
        compare(actionWait.running, data.adopted)
        compare(actionWait.unavailable, data.adopted)
        reopenedEndpoint.reply({type: "TokenVerified", username: first === "player" ? "other" : "player"})
        verify(!actionWait.running && !actionWait.unavailable)
        reopenedEndpoint.reply({type: "TokenVerified", username: first})
        compare(actionWait.running, data.adopted)
        compare(actionWait.unavailable, data.adopted)
    }

    function test_setupErrorKeepsRetryVisible_data() {
        return [
            {tag: "computer rejection after a share link", width: 954, height: 1696, share: true,
             button: "computerGameButton", request: "ChallengeAi", failure: "MatchCreationFailed"},
            {tag: "computer level validation after a share link", width: 954, height: 1696, share: true,
             button: "computerGameButton", request: null},
            {tag: "open challenge rejection", width: 1620, height: 2160, mode: "open",
             button: "openChallengeButton", request: "CreateOpenChallenge", failure: "MatchCreationFailed"},
            {tag: "matchmaking rejection", width: 954, height: 1696, mode: "seek",
             button: "findOpponentButton", request: "CreateSeek", failure: "SeekFailed"}
        ]
    }

    function test_setupErrorKeepsRetryVisible(data) {
        width = data.width
        height = data.height
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        var action = findChild(seek, data.button)
        seek.selectMode(data.share ? "open" : data.mode)
        verify(waitForRendering(seek))
        if (data.share) {
            var create = findChild(seek, "openChallengeButton")
            pager.showPageContaining(create.y, create.height)
            mouseClick(create, create.width / 2, create.height / 2)
            var share = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(share.type, "CreateOpenChallenge")
            var url = "https://lichess.org/open0001"
            endpoint.reply({type: "OpenChallengeCreated", game_id: "open0001", request_id: share.request_id,
                            url: url, url_white: url + "?color=white", url_black: url + "?color=black",
                            qr_codes: {join: {size: 2, rows: ["10", "01"]}}})
            var computerTab = findChild(seek, "seekMode_computer")
            verify(waitForRendering(computerTab))
            mouseClick(computerTab, computerTab.width / 2, computerTab.height / 2)
            verify(waitForRendering(action))
        }
        if (!data.request) seek.computerLevel = 0

        function actionInView() {
            return seekActionInView(seek, action)
        }
        verify(actionInView())
        var sent = endpoint.sentMessages.length
        mouseClick(action, action.width / 2, action.height / 2)
        var reason = "Lichess could not create the game. The server is temporarily unable to accept " +
            "this request. Please try again after the service recovers."
        if (data.request) {
            var first = endpoint.sentMessages[sent]
            compare(first.type, data.request)
            endpoint.reply({type: data.failure, request_id: first.request_id + 100, message: reason})
            compare(seek.formError, "")
            endpoint.reply({type: data.failure, request_id: first.request_id, message: reason})
            sent += 1
        } else {
            reason = "Computer level must be a whole number from 1 to 8."
        }
        compare(endpoint.sentMessages.length, sent)
        var error = findChild(seek, "seekErrorText")
        verify(waitForRendering(error))
        verify(error.visible)
        compare(error.text, reason)
        verify(action.enabled)
        tryVerify(actionInView)
        if (!data.request) seek.computerLevel = 4
        mouseClick(action, action.width / 2, action.height / 2)
        compare(endpoint.sentMessages[sent].type, data.request || "ChallengeAi")
    }

    function test_computerFailureRespectsPaging_data() {
        return [{tag: "during request", beforeReply: true},
                {tag: "after reply", beforeReply: false}]
    }

    function test_computerFailureRespectsPaging(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        var pager = findChild(seek, "seekFlickable")
        verify(waitForRendering(seek))
        seek.selectMode("computer")
        var action = findChild(seek, "computerGameButton")
        verify(waitForRendering(action))
        mouseClick(action, action.width / 2, action.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "ChallengeAi")
        var failure = {type: "MatchCreationFailed", request_id: request.request_id, message: "Please retry"}
        if (!data.beforeReply) endpoint.reply(failure)
        for (var page = pager.pageCount; page > 0 && pager.contentY > 0; page--) pager.pageUp()
        compare(pager.contentY, 0)
        if (data.beforeReply) endpoint.reply(failure)
        var error = findChild(seek, "seekErrorText")
        verify(waitForRendering(error))
        compare(error.text, "Please retry")
        compare(pager.contentY, 0)
    }

    function test_aCreationFailureReturnsToItsOwnTab_data() {
        return [{tag: "computer", mode: "computer", button: "computerGameButton"},
                {tag: "link", mode: "open", button: "openChallengeButton"}]
    }

    function test_aCreationFailureReturnsToItsOwnTab(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.selectMode(data.mode)
        var action = findChild(seek, data.button)
        action.clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        // The player looks at Quick pairing while it is on its way.
        seek.selectMode("seek")
        endpoint.reply({type: "MatchCreationFailed", request_id: request.request_id, message: "Try again"})
        compare(seek.mode, data.mode)
        verify(action.visible && action.enabled)
        var error = findChild(seek, "seekErrorText")
        compare(error.text, "Try again")
        verify(!findChild(seek, "findOpponentButton").visible)
    }

    function test_matchCreationIsScopedAcrossVisits_data() {
        return [{tag: "computer", action: "computer", success: "ComputerGameCreated",
                 button: "computerGameButton", busyText: "Starting game…"},
                {tag: "open challenge", action: "open", success: "OpenChallengeCreated",
                 button: "openChallengeButton", busyText: "Creating link…"}]
    }

    function test_matchCreationIsScopedAcrossVisits(data) {
        function submit() {
            var seek = screen.item
            var button = findChild(seek, data.button)
            button.clicked()
            verify(!button.enabled)
            compare(button.text, data.busyText)
            var sent = endpoint.sentMessages.length
            seek.submitSeek()
            seek.submitComputerGame()
            seek.submitOpenChallenge()
            compare(endpoint.sentMessages.length, sent)
            return endpoint.sentMessages[sent - 1].request_id
        }
        app.navigateTo("SeekScreen.qml")
        var first = submit()
        var back = findChild(app, "topBarBackButton")
        verify(back.visible && back.enabled)
        verify(back.mapToItem(app, 0, back.height).y <= findChild(app, "connectivityBar").height)
        verify(!findChild(screen.item, "cancelMatchButton").visible)
        back.clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(endpoint.sentMessages.some(function(message) {
            return message.type === "CancelMatch" && message.request_id === first
        }))

        app.navigateTo("SeekScreen.qml")
        var second = submit()
        verify(second > first)
        endpoint.reply({type: data.success, game_id: "stale", request_id: first})
        endpoint.reply({type: "MatchCreationFailed", request_id: first, message: "old error"})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        compare(screen.item.pendingAction, data.action)
        compare(screen.item.formError, "")
        endpoint.reply({type: "MatchCreationFailed", request_id: second, message: "Try again"})
        compare(screen.item.formError, "Try again")
        compare(screen.item.pendingAction, "")
        var error = findChild(screen.item, "seekErrorText")
        verify(error.visible && error.text === "Try again")
        compare(error.mapToItem(screen.item, 0, error.height).y <= screen.item.height, true)
        var third = submit()
        verify(third > second)
        endpoint.reply({type: data.success, game_id: "current", request_id: third,
                        url: "https://lichess.org/current", url_white: "white", url_black: "black"})
        if (data.action === "computer") {
            compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                    {type: "ResumeGame", game_id: "current"})
        } else {
            compare(screen.item.openChallengeUrls.game_id, "current")
            compare(screen.item.formError, "")
            compare(screen.item.pendingAction, "")
        }
    }

    function test_newGameReopensOnTheLastSetup_data() {
        return [
            {tag: "computer, after Home", mode: "computer", clock: "5+3", level: 6, color: "black"},
            {tag: "challenge, after the game it started", mode: "challenge", clock: "3+2", rated: true,
             username: "Friend_1", playGame: true}
        ]
    }

    // The Loader recreates New game on every visit. Its setup comes back for
    // the rest of the app session, so a second game is one tap away.
    function test_newGameReopensOnTheLastSetup(data) {
        function tap(item, xFraction) {
            verify(item && item.visible)
            waitForRendering(item, 200)
            mouseClick(item, item.width * (xFraction === undefined ? 0.5 : xFraction), item.height / 2)
        }
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        compare(seek.mode, "seek")
        tap(findChild(seek, "seekMode_" + data.mode))
        tap(findChild(seek, "timeControl_" + data.clock))
        if (data.level) tap(findChild(seek, "computerLevelControl"), (data.level - 0.5) / 8)
        if (data.rated) tap(findChild(seek, "gameTypeControl"), 3 / 4)
        if (data.color) tap(findChild(seek, "colorControl"), data.color === "black" ? 1 / 2 : 1 / 6)
        if (data.username) findChild(seek, "usernameField").text = data.username

        if (data.playGame) {
            findChild(seek, "challengePlayerButton").clicked()
            var request = seek.matchRequestId
            endpoint.reply({type: "ChallengeCreated", game_id: "friendly", request_id: request})
            endpoint.reply({type: "ChallengeResolved", game_id: "friendly", request_id: request, error: null})
            compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                    {type: "ResumeGame", game_id: "friendly"})
        }
        app.navigateTo("HomeScreen.qml")
        verify(String(screen.source).endsWith("HomeScreen.qml"))

        app.navigateTo("SeekScreen.qml")
        seek = screen.item
        verify(waitForRendering(seek))
        compare(seek.mode, data.mode)
        verify(findChild(seek, "seekMode_" + data.mode).current)
        verify(findChild(seek, "timeControl_" + data.clock).selected)
        verify(!findChild(seek, "customClockEditor").visible)
        compare(seek.rated, data.rated === true)
        compare(seek.selectedColor, data.color || "random")
        compare(seek.computerLevel, data.level || 3)
        compare(findChild(seek, "usernameField").text, data.username || "")
        verify(seek.showingSetup)
        verify(!findChild(seek, "seekErrorText").visible)

        var clock = data.clock.split("+").map(Number)
        var action = findChild(seek, data.mode === "computer" ? "computerGameButton" : "challengePlayerButton")
        verify(seekActionInView(seek, action))
        mouseClick(action, action.width / 2, action.height / 2)
        var sent = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        if (data.mode === "computer") {
            compare(sent, {type: "ChallengeAi", request_id: seek.matchRequestId, level: data.level,
                           minutes: clock[0], increment: clock[1], color: data.color})
        } else {
            compare(sent, {type: "CreateChallenge", request_id: seek.matchRequestId, username: data.username,
                           minutes: clock[0], increment: clock[1], rated: true, color: "random"})
        }
    }

    function tapNewGame(item, xFraction) {
        verify(item && item.visible)
        waitForRendering(item, 200)
        mouseClick(item, item.width * (xFraction === undefined ? 0.5 : xFraction), item.height / 2)
    }

    function postedSeeksNotice() {
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        return findChild(screen.item, "postedSeeksNotice")
    }

    function test_postedSeeksTitleNamesEachLengthOnce_data() {
        return [
            {tag: "one day", days: [1], title: "Seek posted: 1 day per move"},
            {tag: "two one-day seeks", days: [1, 1], title: "2 seeks posted: 1 day per move"},
            {tag: "two lengths", days: [3, 1], title: "2 seeks posted: 1 and 3 days per move"},
            {tag: "a repeat among three lengths", days: [7, 3, 7, 1],
             title: "4 seeks posted: 1, 3 and 7 days per move"}
        ]
    }

    function test_postedSeeksTitleNamesEachLengthOnce(data) {
        app.navigateTo("HomeScreen.qml")
        var notice = postedSeeksNotice()
        notice.seeks = data.days.map(function(days, index) { return {id: "seek000" + index, days: days} })
        verify(notice.visible)
        compare(notice.title, data.title)
        notice.seeks = []
    }

    // A correspondence seek can wait days for an opponent, so nothing waits on
    // it here: once Lichess has it, New game hands over to Home, which says
    // where the game will appear until the note is dismissed.
    function test_correspondenceSeekGoesHomeWithALastingNotice() {
        app.navigateTo("HomeScreen.qml")
        verify(!postedSeeksNotice().visible)
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        compare(seek.mode, "seek")
        tapNewGame(findChild(seek, "timeControlDays"))
        tapNewGame(findChild(seek, "daysFieldIncrease"))
        compare(findChild(seek, "daysField").text, "5")
        tapNewGame(findChild(seek, "gameTypeControl"), 3 / 4)
        verify(!findChild(seek, "colorControl").visible)
        var action = findChild(seek, "findOpponentButton")
        verify(seekActionInView(seek, action))
        mouseClick(action, action.width / 2, action.height / 2)
        var request = seek.matchRequestId
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CreateSeek", request_id: request, days: 5, rated: true})
        verify(!seek.waiting)
        verify(!findChild(seek, "matchStatusPanel").visible)
        compare(action.text, "Posting seek…")

        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request + 1, seek_id: "other", days: 5})
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request, seek_id: "seek0001", days: 5})
        var notice = postedSeeksNotice()
        verify(notice.visible)
        compare(notice.title, "Seek posted: 5 days per move")
        compare(notice.text, "The game appears here when someone joins. Cancel it on lichess.org.")
        // The seek stays open on Lichess; leaving New game must not cancel it.
        var after = endpoint.sentMessages.slice(sent)
        verify(!after.some(function(message) { return message.type === "CancelMatch" }),
               JSON.stringify(after))
        verify(after.some(function(message) { return message.type === "RequestHome" }))

        // The note outlasts Home's refresh and a visit elsewhere.
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "active", is_my_turn: true}]})
        verify(postedSeeksNotice().visible)
        app.navigateTo("SeekScreen.qml")
        app.navigateTo("HomeScreen.qml")
        notice = postedSeeksNotice()
        verify(notice.visible)
        compare(notice.title, "Seek posted: 5 days per move")

        var dismiss = findChild(screen.item, "postedSeeksNoticeAction")
        compare(dismiss.text, "Dismiss")
        verify(dismiss.height >= 96)
        tapNewGame(dismiss)
        verify(!notice.visible)
        app.navigateTo("SeekScreen.qml")
        app.navigateTo("HomeScreen.qml")
        verify(!postedSeeksNotice().visible)
    }

    // Back while a correspondence seek is sent leaves it to finish: Lichess
    // may already have it, and only its answer gives Home something to name.
    function test_aSeekPostedAfterLeavingNewGameStillReachesHome() {
        app.navigateTo("HomeScreen.qml")
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "CreateSeek")
        var sent = endpoint.sentMessages.length
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(!postedSeeksNotice().visible)
        var after = endpoint.sentMessages.slice(sent)
        verify(!after.some(function(message) { return message.type === "CancelMatch" }), JSON.stringify(after))

        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request, seek_id: "late0001", days: 3})
        var notice = postedSeeksNotice()
        verify(notice.visible)
        compare(notice.title, "Seek posted: 3 days per move")
        compare(SeekMemory.postedSeeks(), [{id: "late0001", days: 3}])
        // An answer to no seek this session sent names nothing.
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request + 50, seek_id: "stray", days: 3})
        compare(SeekMemory.postedSeeks(), [{id: "late0001", days: 3}])
        compare(postedSeeksNotice().title, "Seek posted: 3 days per move")
    }

    // A correspondence seek still being posted when the app reloaded is told
    // to the new app after sign-in: it holds New game back, its answer names
    // it on Home, and the new app's own ids skip past it.
    function test_aSeekPostedAcrossAReloadReachesHome() {
        endpoint.reply({type: "CorrespondenceSeekPosting", request_id: 40, days: 5})
        verify(SeekMemory.hasPostingSeek())
        verify(app.nextRequestId() > 40)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: 40, seek_id: "kept0001", days: 5})
        verify(postedSeeksNotice().visible)
        compare(postedSeeksNotice().title, "Seek posted: 5 days per move")
        verify(!SeekMemory.hasPostingSeek())
    }

    function test_aReplayedSeekPostingNeedsAPositiveWholeId_data() {
        return [{tag: "id 1", id: 1, kept: true}, {tag: "id 0", id: 0, kept: false},
                {tag: "negative id", id: -1, kept: false}, {tag: "id as text", id: "7", kept: false},
                {tag: "no id", kept: false}]
    }

    // A post the backend replays after a reload carries the old app's id;
    // only a real one (counted from 1) holds New game back and moves the new
    // app's ids past it.
    function test_aReplayedSeekPostingNeedsAPositiveWholeId(data) {
        var before = app.requestSequence
        var message = {type: "CorrespondenceSeekPosting", days: 5}
        if (data.id !== undefined) message.request_id = data.id
        endpoint.reply(message)
        compare(SeekMemory.hasPostingSeek(), data.kept)
        compare(app.requestSequence, before)
        if (data.kept) compare(SeekMemory.takePostingSeek(1), {requestId: 1, days: 5})
    }

    // Heard before sign-in, which clears what New game remembers, the post
    // is recorded once signed in; a sign-out before it forgets it.
    function test_aSeekPostingHeardBeforeSignInIsKeptForIt() {
        var testCase = this
        var fresh = function() {
            SeekMemory.reset()
            app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), testCase)
            endpoint = findChild(app, "testAppLoadEndpoint")
            screen = findChild(app, "screenLoader")
        }
        fresh()
        endpoint.reply({type: "CorrespondenceSeekPosting", request_id: 12, days: 3})
        verify(!SeekMemory.hasPostingSeek())
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(SeekMemory.hasPostingSeek())
        endpoint.reply({type: "SeekFailed", request_id: 12, message: "Too many seeks."})
        var failed = findChild(screen.item, "failedSeekNotice")
        verify(failed.visible)
        compare(failed.title, "Seek not posted: 3 days per move")

        fresh()
        endpoint.reply({type: "CorrespondenceSeekPosting", request_id: 12, days: 3})
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(!SeekMemory.hasPostingSeek())
    }

    // A post that fails after New game closed is no posted seek: Home says
    // it was not posted, and its id cannot be answered again.
    function test_aSeekFailingAfterLeavingNewGameSaysSoOnHome() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        var failed = findChild(screen.item, "failedSeekNotice")
        verify(!failed.visible)
        endpoint.reply({type: "SeekFailed", request_id: request, message: "Too many seeks."})
        verify(!postedSeeksNotice().visible)
        verify(failed.visible)
        compare(failed.title, "Seek not posted: 3 days per move")
        compare(failed.text, "Too many seeks. Post it again from New game.")
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request, seek_id: "stale", days: 3})
        verify(!postedSeeksNotice().visible)
        compare(SeekMemory.postedSeeks(), [])

        // The note lasts across visits until dismissed.
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        failed = findChild(screen.item, "failedSeekNotice")
        verify(failed.visible)
        var dismiss = findChild(failed, "failedSeekNoticeAction")
        verify(dismiss && dismiss.height >= 96)
        tapNewGame(dismiss)
        verify(!failed.visible)
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        verify(!findChild(screen.item, "failedSeekNotice").visible)
    }

    // lila's bare refusal of a correspondence seek for too many games in
    // progress reaches Home in the app's words, with the way on.
    function test_aSeekRefusedForTooManyGamesAfterLeavingNewGameSaysWhyOnHome() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply({type: "SeekFailed", request_id: request, message: "Already playing too many games"})
        var failed = findChild(screen.item, "failedSeekNotice")
        verify(failed.visible)
        compare(failed.text, "This account is playing as many games as Lichess allows. Finish one first. " +
                "Post it again from New game.")
    }

    // lila's refusal of a seek while a game is in progress (NoCurrentGame)
    // reaches Home in the app's words too.
    function test_aSeekRefusedForAGameInProgressAfterLeavingNewGameSaysWhyOnHome() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply({type: "SeekFailed", request_id: request, message: "You are already playing Opp"})
        var failed = findChild(screen.item, "failedSeekNotice")
        verify(failed.visible)
        compare(failed.text, "Lichess won't pair you while your game against Opp is going on. Finish it first. " +
                "Post it again from New game.")
    }

    // An older post whose hold ran out, failing while New game sends
    // another, is not New game's to show: Home says it was not posted.
    function test_anOlderPostFailingWhileNewGameSendsAnotherSaysSoOnHome() {
        SeekMemory.rememberPostingSeek(90, 3, Date.now() - SeekMemory.postingLifetimeMs - 1000)
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        findChild(seek, "daysField").text = "5"
        seek.submitSeek()
        compare(seek.postingSeekDays, 5)
        verify(seek.matchRequestId !== 90)
        endpoint.reply({type: "SeekFailed", request_id: 90, message: "Too many seeks."})
        compare(seek.formError, "")
        compare(SeekMemory.lastFailedPost(), {days: 3, message: "Too many seeks."})
    }

    // New game shows its own failure, so Home gets no note for it; and a new
    // post replaces an older failure's note.
    function test_aSeekFailureNewGameShowsLeavesHomeClear() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        endpoint.reply({type: "SeekFailed", request_id: seek.matchRequestId, message: "Too many seeks."})
        compare(seek.formError, "Too many seeks.")
        compare(SeekMemory.lastFailedPost(), null)
        app.navigateTo("HomeScreen.qml")
        verify(!findChild(screen.item, "failedSeekNotice").visible)

        SeekMemory.rememberFailedPost(5, "Too many seeks.")
        app.navigateTo("SeekScreen.qml")
        seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        // A one-day seek's failure is New game's to show too.
        findChild(seek, "daysField").text = "1"
        seek.submitSeek()
        compare(SeekMemory.lastFailedPost(), null)
        compare(seek.postingSeekDays, 1)
        endpoint.reply({type: "SeekFailed", request_id: seek.matchRequestId, message: "Too many seeks."})
        compare(seek.formError, "Too many seeks.")
        compare(SeekMemory.lastFailedPost(), null)
    }

    // The note names a seek of this account; the next one to sign in must not see it.
    function test_signOutForgetsPostedSeeks() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: seek.matchRequestId,
                        seek_id: "seek0001", days: 3})
        verify(postedSeeksNotice().visible)
        signOutFromSettings()
        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(SeekMemory.postedSeeks(), [])
    }

    function lobbyStart(gameId, secondsLeft, extra) {
        var start = {type: "GameStarted", game_id: gameId, from_realtime_lobby: false, from_lobby: true,
                     speed: "correspondence",
                     home_game: {game_id: gameId, opponent_name: "Rival", is_my_turn: true}}
        if (secondsLeft !== undefined) start.home_game.correspondence_seconds_left = secondsLeft
        return Object.assign(start, extra || {})
    }

    // Someone joining a posted correspondence seek uses it up on Lichess, so
    // Home's note stops naming it. A reconnect's replay of an older game's
    // start, or a start not from the lobby, leaves the note as it was.
    function test_aJoinedSeekLeavesHomesNote() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(lobbyStart("old00001", 3 * 86400))
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request, seek_id: "seek0001", days: 3})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        var notice = postedSeeksNotice()
        verify(notice.visible)
        compare(notice.title, "Seek posted: 3 days per move")
        // A reconnect replays every ongoing game's start, old ones included.
        endpoint.reply({type: "AccountEventsResumed"})
        endpoint.reply(lobbyStart("old00001", 3 * 86400))
        verify(notice.visible)
        // An accepted challenge is not a lobby start.
        var challenge = lobbyStart("friend01", 3 * 86400)
        delete challenge.from_lobby
        endpoint.reply(challenge)
        verify(notice.visible)
        endpoint.reply(lobbyStart("joined01", 3 * 86400 - 40))
        verify(!notice.visible)
        compare(SeekMemory.postedSeeks(), [])
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    // Lichess's gameStart names no days per move; the new game's clock picks
    // the seek: the fewest days that hold it, and of those the oldest.
    function test_aJoinRetiresTheSeekItsClockFits() {
        SeekMemory.rememberPostedSeek({id: "one00001", days: 1})
        SeekMemory.rememberPostedSeek({id: "three001", days: 3})
        SeekMemory.rememberPostedSeek({id: "three002", days: 3})
        app.navigateTo("HomeScreen.qml")
        var notice = postedSeeksNotice()
        compare(notice.title, "3 seeks posted: 1 and 3 days per move")
        function ids() { return SeekMemory.postedSeeks().map(function(seek) { return seek.id }) }
        // Over a day left: only a 3-day seek holds it.
        endpoint.reply(lobbyStart("joined01", 2 * 86400 + 5))
        compare(ids(), ["one00001", "three002"])
        // A day fits both; the 1-day seek is the closer fit.
        endpoint.reply(lobbyStart("joined02", 86400))
        compare(ids(), ["three002"])
        compare(notice.title, "Seek posted: 3 days per move")
        // More time than any seek offers: not a join of these. (A start
        // without a clock: test_aJoinWithoutItsClockRetiresOnlyAnUnambiguousSeek.)
        endpoint.reply(lobbyStart("joined04", 5 * 86400))
        compare(ids(), ["three002"])
        verify(notice.visible)
    }

    // Either record keeps an old game's start from reading as a join: a
    // game the list showed before the stream replayed it, and a start seen
    // before a games read that began earlier left it out.
    function test_anOldGameKnownEitherWayRetiresNoSeek_data() {
        return [{tag: "listed before its start replays", listed: true},
                {tag: "seen before a read that left it out", listed: false}]
    }

    function test_anOldGameKnownEitherWayRetiresNoSeek(data) {
        app.navigateTo("HomeScreen.qml")
        var read = latestHomeRequest()
        if (!data.listed) endpoint.reply(lobbyStart("old00001", 3 * 86400))
        endpoint.reply({type: "HomeState", request_id: read, wifi_connected: true,
                        ongoing_games: data.listed ? [{game_id: "old00001", is_my_turn: true,
                                                       correspondence_seconds_left: 3 * 86400}] : []})
        compare(app.accountOngoingGames.some(function(game) { return game.game_id === "old00001" }), data.listed)
        SeekMemory.rememberPostedSeek({id: "seek0001", days: 3})
        var notice = postedSeeksNotice()
        notice.refresh()
        verify(notice.visible)
        endpoint.reply({type: "AccountEventsResumed"})
        endpoint.reply(lobbyStart("old00001", 3 * 86400))
        verify(notice.visible)
        compare(SeekMemory.postedSeeks().length, 1)
    }

    function test_aJoinWithoutItsClockRetiresOnlyAnUnambiguousSeek_data() {
        return [
            {tag: "one seek, the poster got Black", seeks: [3], expected: []},
            {tag: "two seeks of one length go oldest first", seeks: [3, 3], expected: ["seek0002"]},
            {tag: "seeks of two lengths stay", seeks: [1, 3], expected: ["seek0001", "seek0002"]},
            {tag: "the start's own clock picks among them", seeks: [1, 3], startClock: 3 * 86400,
             expected: ["seek0001"]}
        ]
    }

    // The Home row shows a correspondence clock only on the account's turn,
    // so a poster who got Black hears of the join without one. A seek is
    // then retired only when the seeks leave no doubt which was joined,
    // unless the start carries its own clock (seconds_left).
    function test_aJoinWithoutItsClockRetiresOnlyAnUnambiguousSeek(data) {
        data.seeks.forEach(function(days, index) {
            SeekMemory.rememberPostedSeek({id: "seek000" + (index + 1), days: days})
        })
        app.navigateTo("HomeScreen.qml")
        var start = lobbyStart("joined01", undefined)
        start.home_game.is_my_turn = false
        if (data.startClock !== undefined) start.seconds_left = data.startClock
        endpoint.reply(start)
        compare(SeekMemory.postedSeeks().map(function(seek) { return seek.id }), data.expected)
        compare(postedSeeksNotice().visible, data.expected.length > 0)
    }

    // A 1-day seek still being sent is the closer fit for a 1-day join than
    // a posted 3-day seek: the 3-day seek, still open, stays named.
    function test_aJoinBeforeTheAnswerRetiresTheSeekBeingSent() {
        SeekMemory.rememberPostedSeek({id: "three001", days: 3})
        SeekMemory.rememberPostingSeek(77, 1)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(lobbyStart("joined01", 86400 - 30))
        compare(SeekMemory.postedSeeks(), [{id: "three001", days: 3}])
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: 77, seek_id: "one00001", days: 1})
        compare(SeekMemory.postedSeeks(), [{id: "three001", days: 3}])
        compare(postedSeeksNotice().title, "Seek posted: 3 days per move")
    }

    // A join already matched to a post still being sent leaves that post
    // out of the next match: a clockless join then has one seek to fit.
    function test_aSecondJoinSkipsThePostAlreadyJoined() {
        SeekMemory.rememberPostedSeek({id: "three001", days: 3})
        SeekMemory.rememberPostingSeek(77, 1)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(lobbyStart("joined01", 86400 - 30))
        compare(SeekMemory.postedSeeks(), [{id: "three001", days: 3}])
        var start = lobbyStart("joined02", undefined)
        start.home_game.is_my_turn = false
        endpoint.reply(start)
        compare(SeekMemory.postedSeeks(), [])
        verify(!postedSeeksNotice().visible)
    }

    // Joined before Lichess's answer to the post arrived: the answer then
    // records nothing, so Home never names a seek that is already a game.
    function test_aSeekJoinedBeforeItsAnswerIsNeverNamed() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        endpoint.reply(lobbyStart("joined01", 3 * 86400))
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: request, seek_id: "seek0001", days: 3})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(!postedSeeksNotice().visible)
        compare(SeekMemory.postedSeeks(), [])
    }

    function realtimeStart(gameId, extra) {
        return Object.assign({type: "GameStarted", game_id: gameId, from_realtime_lobby: true, from_lobby: true,
                              board_supported: true, speed: "rapid", rated: false,
                              home_game: {game_id: gameId, opponent_name: "Rival", is_my_turn: true}}, extra || {})
    }

    // A seek still waiting when another account signs in belongs to the old
    // account: closing New game as it goes must not leave a closed seek that
    // opens the new account's matching lobby game from Home.
    function test_anotherAccountInheritsNoClosedSeek_data() {
        return [{tag: "directly", signOut: false}, {tag: "after a sign-out", signOut: true}]
    }

    function test_anotherAccountInheritsNoClosedSeek(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        verify(seek.waiting)
        if (data.signOut) endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply(realtimeStart("other001"))
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" }).length, 0)
    }

    function test_aMatchJustAfterTheSeekClosedOpensItsGame_data() {
        return [
            {tag: "cancelled on New game", close: "cancel", opens: true},
            {tag: "left for Home", close: "back", opens: true},
            {tag: "left without Back", close: "away", opens: true},
            {tag: "search ended", close: "ended", opens: true},
            {tag: "other terms", close: "cancel", start: {speed: "classical"}, opens: false},
            {tag: "not playable on the tablet", close: "cancel", start: {board_supported: false}, opens: false},
            {tag: "after the window", close: "cancel", late: true, opens: false},
            {tag: "a known game replayed", close: "cancel", known: true, opens: false},
            {tag: "New game busy with the computer", close: "cancel", then: "computer", opens: false},
            {tag: "New game sharing a link", close: "cancel", then: "link", opens: false},
            {tag: "a challenge left behind", close: "cancel", then: "challengeLeft", opens: true}
        ]
    }

    // Lichess can pair a real-time seek just before the cancel lands; the
    // game then waits on the first move, and Lichess's site opens it. So does
    // the app, for a matching start soon after the seek closed, wherever the
    // player went from New game; once, and not for other terms.
    function test_aMatchJustAfterTheSeekClosedOpensItsGame(data) {
        app.navigateTo("HomeScreen.qml")
        // A reconnect replays every ongoing game's start, this one's too.
        if (data.known) {
            endpoint.reply(realtimeStart("raced001", data.start))
            verify(String(screen.source).endsWith("HomeScreen.qml"))
        }
        if (data.then === "challengeLeft") SeekMemory.remember({mode: "seek", username: "Rival"})
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        var request = seek.matchRequestId
        endpoint.reply({type: "SeekCreated", request_id: request})
        verify(seek.waiting)
        if (data.close === "cancel") {
            findChild(seek, "cancelMatchButton").clicked()
        } else if (data.close === "back") {
            findChild(app, "topBarBackButton").clicked()
            verify(String(screen.source).endsWith("HomeScreen.qml"))
        } else if (data.close === "away") {
            app.navigateTo("HomeScreen.qml")
            verify(String(screen.source).endsWith("HomeScreen.qml"))
        } else {
            endpoint.reply({type: "SeekEnded", request_id: request})
            findChild(seek, "matchSettlement").triggered()
            verify(seek.seekEnded && !seek.waiting)
        }
        // A request of New game's own keeps its screen; one left behind
        // (it has no seek terms) leaves the closed seek's window open.
        if (data.then === "computer") {
            seek.selectMode("computer")
            seek.submitComputerGame()
            compare(seek.pendingAction, "computer")
        } else if (data.then === "link") {
            seek.selectMode("open")
            seek.submitOpenChallenge()
            var share = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(share.type, "CreateOpenChallenge")
            endpoint.reply({type: "OpenChallengeCreated", request_id: share.request_id, game_id: "link0001",
                            url: "https://lichess.org/link0001"})
            verify(seek.showingShare && seek.pendingAction === "")
        } else if (data.then === "challengeLeft") {
            seek.selectMode("challenge")
            seek.submitChallenge()
            verify(seek.matchRequestId > 0)
            findChild(app, "topBarBackButton").clicked()
            verify(String(screen.source).endsWith("HomeScreen.qml"))
        }
        var closedOn = String(screen.source)
        // The window is 20 s: a pairing raced against the cancel arrives
        // well within it, and a later start is a new pairing.
        verify(SeekMemory.closedSeek !== null)
        verify(SeekMemory.closedSeek.until - Date.now() > 19000)
        verify(SeekMemory.closedSeek.until - Date.now() <= 20000)
        if (data.late) SeekMemory.closedSeek.until = Date.now() - 1
        var sent = endpoint.sentMessages.length
        endpoint.reply(realtimeStart("raced001", data.start))
        var resumed = endpoint.sentMessages.slice(sent).filter(function(message) { return message.type === "ResumeGame" })
        if (!data.opens) {
            compare(String(screen.source), closedOn)
            compare(resumed, [])
            return
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(resumed, [{type: "ResumeGame", game_id: "raced001"}])
        // Taken once: a later start of the same terms is not that seek's.
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(realtimeStart("raced002"))
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    function test_aMatchBeforeTheSeeksAnswerOpensOnCancelOrBack_data() {
        return [{tag: "Cancel", back: false}, {tag: "Back", back: true}]
    }

    // Lichess paired the seek before acknowledging it, and the player gave
    // up waiting meanwhile: the match is a real game waiting on its first
    // move, so it opens, as on Lichess's site, and the seek is closed.
    function test_aMatchBeforeTheSeeksAnswerOpensOnCancelOrBack(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        var request = seek.matchRequestId
        compare(seek.waitingLabel, "Connecting to matchmaking…")
        endpoint.reply(realtimeStart("raced001"))
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        var sent = endpoint.sentMessages.length
        if (data.back) findChild(app, "topBarBackButton").clicked()
        else findChild(seek, "cancelMatchButton").clicked()
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(app.selectedGameId, "raced001")
        compare(endpoint.sentMessages.slice(sent).map(function(message) { return message.type }),
                ["CancelMatch", "ResumeGame"])
        compare(endpoint.sentMessages[sent].request_id, request)
        compare(SeekMemory.closedSeek, null)
    }

    // A new search replaces the closed one: its own match opens as usual,
    // and the closed seek's window does not open another game meanwhile.
    function test_aNewSearchForgetsTheClosedSeek() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        findChild(seek, "cancelMatchButton").clicked()
        verify(SeekMemory.closedSeek !== null)
        seek.submitSeek()
        compare(SeekMemory.closedSeek, null)
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        endpoint.reply(realtimeStart("found001"))
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(app.selectedGameId, "found001")
        compare(SeekMemory.closedSeek, null)
    }

    function test_aSeekWhoseAnswerWasLostOpensItsMatch_data() {
        return [
            {tag: "match after the failure", opens: true},
            {tag: "match before the failure", before: true, opens: false},
            {tag: "other terms", start: {speed: "classical"}, opens: false},
            {tag: "refused with a wait", wait: true, opens: false}
        ]
    }

    // A seek whose answer was lost may still have reached Lichess and been
    // paired before lila saw the hang-up (round 327). The game waits on its
    // first move, so a matching start just after the failure opens, as after
    // a seek that closed. A refusal that names a wait was never sent, and a
    // start announced before the failure is not the seek's (as in
    // test_seekMatchBeforeTheAckWaitsForSuccess).
    function test_aSeekWhoseAnswerWasLostOpensItsMatch(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        var request = seek.matchRequestId
        var sent = endpoint.sentMessages.length
        if (data.before) endpoint.reply(realtimeStart("raced001", data.start))
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply(data.wait
            ? {type: "SeekFailed", request_id: request, retry_after_ms: 60000,
               message: "Lichess is limiting game creation. Try again in 60s."}
            : {type: "SeekFailed", request_id: request, message: "The connection to Lichess failed. Try again."})
        if (!data.before) endpoint.reply(realtimeStart("raced001", data.start))
        var resumed = endpoint.sentMessages.slice(sent).filter(function(message) { return message.type === "ResumeGame" })
        if (!data.opens) {
            verify(String(screen.source).endsWith("SeekScreen.qml"))
            compare(resumed, [])
            verify(screen.item.formError.length > 0 || data.wait, "the failure stays on New game")
            return
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(app.selectedGameId, "raced001")
        compare(resumed, [{type: "ResumeGame", game_id: "raced001"}])
        // The request was answered: nothing is cancelled, and the closed
        // seek is spent.
        compare(endpoint.sentMessages.slice(sent).filter(function(message) { return message.type === "CancelMatch" }), [])
        compare(SeekMemory.closedSeek, null)
    }

    function friendStart(gameId, speed, extra) {
        return Object.assign({type: "GameStarted", game_id: gameId, from_realtime_lobby: false,
                              board_supported: true, speed: speed, rated: false,
                              home_game: {game_id: gameId, opponent_name: "Opponent", is_my_turn: true}}, extra || {})
    }

    function test_aChallengeWhoseAnswerWasLostOpensTheFriendsAccept_data() {
        return [
            {tag: "accepted after the failure", opens: true},
            {tag: "accepted before the failure", before: true, opens: true},
            {tag: "accepted once the player went Home", home: true, opens: true},
            {tag: "another player", start: {home_game: {game_id: "friend01", opponent_name: "Someone"}}, opens: false},
            {tag: "other terms", start: {rated: true}, opens: false},
            {tag: "a lobby pairing", start: {from_lobby: true, from_realtime_lobby: true}, opens: false},
            {tag: "after the window", late: true, opens: false},
            {tag: "refused with a wait", wait: true, opens: false},
            {tag: "by correspondence", days: true, opens: false}
        ]
    }

    // A real-time challenge whose answer was lost may still have reached
    // Lichess, which keeps it about 20 s after the request's stream stops
    // (round 328). The friend's accept starts a game waiting on the first
    // move, so a start against that player on the challenge's terms opens,
    // whether it came before the failure or soon after; once, and not for
    // another player, other terms, a refusal naming a wait or a
    // correspondence challenge, which waits on Home as any other game.
    function test_aChallengeWhoseAnswerWasLostOpensTheFriendsAccept(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        if (data.days) seek.correspondence = true
        var speed = data.days ? "correspondence" : seek.speedKey(seek.clockMinutes, seek.clockIncrement)
        seek.submitChallenge()
        var request = seek.matchRequestId
        compare(seek.pendingAction, "challenge")
        var sent = endpoint.sentMessages.length
        if (data.before) endpoint.reply(friendStart("friend01", speed, data.start))
        verify(String(screen.source).endsWith("SeekScreen.qml"))
        endpoint.reply(data.wait
            ? {type: "ChallengeCreateFailed", request_id: request, retry_after_ms: 60000,
               message: "Lichess is limiting challenges. Try again in 60s."}
            : {type: "ChallengeCreateFailed", request_id: request, message: "The connection to Lichess failed. Try again."})
        if (!data.before) {
            if (data.home) {
                app.navigateTo("HomeScreen.qml")
                verify(String(screen.source).endsWith("HomeScreen.qml"))
            }
            if (data.late) SeekMemory.lostChallenge.until = Date.now() - 1
            endpoint.reply(friendStart("friend01", speed, data.start))
        }
        var resumed = endpoint.sentMessages.slice(sent).filter(function(message) { return message.type === "ResumeGame" })
        if (!data.opens) {
            verify(!String(screen.source).endsWith("BoardScreen.qml"))
            compare(resumed, [])
            return
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(app.selectedGameId, "friend01")
        compare(resumed, [{type: "ResumeGame", game_id: "friend01"}])
        // Taken once: a later start against the same player is a new game.
        compare(SeekMemory.lostChallenge, null)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(friendStart("friend02", speed))
        verify(String(screen.source).endsWith("HomeScreen.qml"))
    }

    // A new challenge replaces the lost one: the old one's accept no longer
    // opens a board over the new request.
    function test_aNewChallengeForgetsTheLostOne() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        findChild(seek, "usernameField").text = "opponent"
        seek.selectMode("challenge")
        seek.submitChallenge()
        endpoint.reply({type: "ChallengeCreateFailed", request_id: seek.matchRequestId,
                        message: "The connection to Lichess failed. Try again."})
        verify(SeekMemory.lostChallenge !== null)
        seek.submitChallenge()
        compare(SeekMemory.lostChallenge, null)
        compare(seek.pendingAction, "challenge")
    }

    // A post with no answer stops holding New game back once its lifetime
    // runs out; the hold's message goes then, not at the next tap.
    function test_theHoldMessageGoesWhenTheHoldEnds() {
        SeekMemory.rememberPostingSeek(90, 3, Date.now() - SeekMemory.postingLifetimeMs + 400)
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.submitSeek()
        compare(seek.formError, seek.postHoldMessage)
        verify(SeekMemory.hasPostingSeek())
        tryCompare(seek, "formError", "", 1500)
        verify(!SeekMemory.hasPostingSeek())
        verify(!findChild(seek, "seekErrorText").visible)
    }

    function test_aWaitOnALeftSeekNamesOnlyItsCauseOnHome_data() {
        return [
            {tag: "rate limited", reason: undefined,
             message: "Lichess is limiting game creation. Try again in 60s.",
             expected: "Lichess was limiting game creation. Post it again from New game."},
            {tag: "unavailable", reason: "unavailable",
             message: "Lichess game creation is temporarily unavailable. Try again in 60s.",
             expected: "Lichess game creation was temporarily unavailable. Post it again from New game."},
            // A refusal's own "Try again." would read "Try again. Post it
            // again"; a reason without a period still ends its sentence.
            {tag: "refusal that says try again", retry: false,
             message: "Lichess did not accept the seek. Try again.",
             expected: "Lichess did not accept the seek. Post it again from New game."},
            {tag: "reason without a period", retry: false, message: "Too many seeks",
             expected: "Too many seeks. Post it again from New game."},
            {tag: "only try again", retry: false, message: "Try again later.",
             expected: "Lichess did not post it. Post it again from New game."}
        ]
    }

    // Home's note stays until dismissed, so a "Try again in 60s" would still
    // say 60s hours later. It names the cause; New game counts down itself.
    function test_aWaitOnALeftSeekNamesOnlyItsCauseOnHome(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        var failure = {type: "SeekFailed", request_id: request, message: data.message}
        if (data.retry !== false) failure.retry_after_ms = 60000
        if (data.reason) failure.wait_reason = data.reason
        endpoint.reply(failure)
        var failed = findChild(screen.item, "failedSeekNotice")
        verify(failed.visible)
        compare(failed.title, "Seek not posted: 3 days per move")
        compare(failed.text, data.expected)
    }

    // A sign-in that replaces another account without a sign-out between
    // them: the old account's post neither holds New game back nor reports
    // its failure to the new one, and its sent presets are forgotten.
    function test_anotherAccountSigningInForgetsTheOldOnesSeeksAndChat() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.chooseCorrespondence()
        seek.submitSeek()
        var request = seek.matchRequestId
        findChild(app, "topBarBackButton").clicked()
        verify(SeekMemory.hasPostingSeek())
        app.chatMemory.remember("oldgame1", "Good luck")
        SeekMemory.rememberPostedSeek({id: "oldseek1", days: 3})

        endpoint.reply({type: "TokenVerified", username: "other-account"})
        verify(!SeekMemory.hasPostingSeek())
        compare(SeekMemory.postedSeeks(), [])
        compare(app.chatMemory.sentIn("oldgame1"), [])
        endpoint.reply({type: "SeekFailed", request_id: request, message: "Too many seeks."})
        compare(SeekMemory.lastFailedPost(), null)
        // A fresh Home reads the notes again.
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        verify(!findChild(screen.item, "failedSeekNotice").visible)
        verify(!postedSeeksNotice().visible)

        // The same account verified again keeps what it has.
        app.chatMemory.remember("newgame1", "Hello")
        SeekMemory.remember({mode: "correspondence", days: 5})
        SeekMemory.rememberPostedSeek({id: "newseek1", days: 5})
        endpoint.reply({type: "TokenVerified", username: "other-account"})
        compare(app.chatMemory.sentIn("newgame1"), ["Hello"])
        compare(SeekMemory.recall(), {mode: "correspondence", days: 5})
        compare(SeekMemory.postedSeeks(), [{id: "newseek1", days: 5}])
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        verify(postedSeeksNotice().visible)
    }

    function test_correspondenceGameOpensOnceLichessStartsIt_data() {
        return [
            {tag: "challenge", mode: "challenge", button: "challengePlayerButton",
             expected: {type: "CreateChallenge", username: "Friend_1", days: 3, rated: false, color: "random"}},
            {tag: "computer", mode: "computer", button: "computerGameButton",
             expected: {type: "ChallengeAi", level: 3, days: 3, color: "random"}}
        ]
    }

    // A challenge or a computer game by correspondence starts like any other,
    // through its usual wait, and leaves no note on Home.
    function test_correspondenceGameOpensOnceLichessStartsIt(data) {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        tapNewGame(findChild(seek, "seekMode_" + data.mode))
        tapNewGame(findChild(seek, "timeControlDays"))
        findChild(seek, "usernameField").text = "Friend_1"
        verify(findChild(seek, "colorControl").visible)
        var action = findChild(seek, data.button)
        verify(seekActionInView(seek, action))
        mouseClick(action, action.width / 2, action.height / 2)
        var request = seek.matchRequestId
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                Object.assign({request_id: request}, data.expected))

        if (data.mode === "challenge") {
            endpoint.reply({type: "ChallengeCreated", game_id: "corr", request_id: request})
            verify(seek.waiting)
            compare(seek.waitingLabel, "Challenge sent, waiting for a reply…")
            compare(seek.matchSummary, "Friend_1 · 3 days per move · Casual · Random color")
            endpoint.reply({type: "ChallengeResolved", game_id: "corr", request_id: request, error: null})
        } else {
            endpoint.reply({type: "ComputerGameCreated", game_id: "corr", request_id: request})
        }
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "ResumeGame", game_id: "corr"})
        compare(SeekMemory.postedSeeks(), [])
    }

    function test_acceptChallengeWaitsForTheMatchingAcknowledgment() {
        app.navigateTo("HomeScreen.qml")
        screen.item.submitChallengeAction("accept", "incoming")
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameStarted", game_id: "incoming", from_realtime_lobby: false})
        endpoint.reply({type: "PendingChallenges", challenges: []})
        endpoint.reply({type: "ChallengeAccepted", game_id: "previous", request_id: requestId})
        compare(screen.item.pendingChallengeId, "incoming")
        endpoint.reply({type: "ChallengeAccepted", game_id: "incoming", request_id: requestId})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: "incoming"})
        verify(String(screen.source).endsWith("BoardScreen.qml"))
    }

    function test_homeShowsVariantAndOnlyEnablesSupportedAcceptance() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: []})
        var atomic = {id: "atomic", challenger: "VariantPlayer", limit_seconds: 600, increment_seconds: 5,
                      variant: "atomic", rated: true, board_supported: false}
        var standard = {id: "standard", challenger: "ClassicPlayer", limit_seconds: 600, increment_seconds: 5,
                        variant: "standard", rated: false, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [atomic, standard]})
        var first = findChild(home, "homeDeclineChallenge")
        verify(first && waitForRendering(home))
        var rows = Array.prototype.filter.call(first.parent.parent.parent.children, function(row) {
            return row.modelData && row.modelData.id
        })
        compare(rows.length, 2)
        compare(findChild(rows[0], "homeChallengeName").text, "VariantPlayer")
        compare(findChild(rows[0], "homeChallengeDetails").text, "10+5 · Rated · Atomic")
        compare(findChild(rows[1], "homeChallengeName").text, "ClassicPlayer")
        compare(findChild(rows[1], "homeChallengeDetails").text, "10+5 · Casual · Standard")
        verify(findChild(rows[0], "homeUnsupportedChallenge").visible)
        verify(!findChild(rows[1], "homeUnsupportedChallenge").visible)
        var accept = findChild(rows[0], "homeAcceptChallenge")
        verify(!accept.enabled)
        var sent = endpoint.sentMessages.length
        mouseClick(accept, accept.width / 2, accept.height / 2)
        compare(endpoint.sentMessages.length, sent)
        mouseClick(first, first.width / 2, first.height / 2)
        var decline = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(decline.type, "DeclineChallenge")
        compare(decline.id, atomic.id)
        endpoint.reply({type: "ChallengeDeclined", challenge_id: atomic.id, request_id: decline.request_id})

        var supported = findChild(home, "homeAcceptChallenge")
        verify(supported.enabled && waitForRendering(supported))
        mouseClick(supported, supported.width / 2, supported.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "AcceptChallenge")
        compare(request.id, standard.id)
        endpoint.reply({type: "ChallengeAccepted", game_id: standard.id, request_id: request.request_id})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "ResumeGame", game_id: standard.id})
    }

    function test_homeExplainsAnIncompatibleInvitationClock() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, ongoing_games: []})
        var reason = "Lichess allows Blitz or slower for invitations played on the tablet."
        var bullet = {id: "bullet", challenger: "FastPlayer", time_control: "clock",
                      limit_seconds: 60, increment_seconds: 0, variant: "standard", rated: true,
                      board_supported: false, board_unavailable_reason: reason}
        var blitz = {id: "blitz", challenger: "BlitzPlayer", time_control: "clock",
                     limit_seconds: 180, increment_seconds: 0, variant: "standard", board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [bullet, blitz]})
        var decline = findChild(home, "homeDeclineChallenge")
        verify(decline && waitForRendering(home))
        var row = decline.parent.parent
        var explanation = findChild(row, "homeUnsupportedChallenge")
        compare(findChild(row, "homeChallengeName").text, "FastPlayer")
        compare(findChild(row, "homeChallengeDetails").text, "1+0 · Rated · Standard")
        verify(explanation.visible && !explanation.truncated)
        compare(explanation.text, reason)
        var blocked = findChild(row, "homeAcceptChallenge")
        verify(!blocked.enabled)
        var sent = endpoint.sentMessages.length
        mouseClick(blocked, blocked.width / 2, blocked.height / 2)
        compare(endpoint.sentMessages.length, sent)
        mouseClick(decline, decline.width / 2, decline.height / 2)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "DeclineChallenge")
        compare(request.id, bullet.id)
        endpoint.reply({type: "ChallengeDeclined", challenge_id: bullet.id, request_id: request.request_id})

        var playable = findChild(home, "homeAcceptChallenge")
        verify(playable.enabled && waitForRendering(playable))
        mouseClick(playable, playable.width / 2, playable.height / 2)
        request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "AcceptChallenge")
        compare(request.id, blitz.id)
        endpoint.reply({type: "ChallengeAccepted", game_id: blitz.id, request_id: request.request_id})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "ResumeGame", game_id: blitz.id})
    }

    function test_declineWaitsForItsReplyAndStaleListsCannotRestoreTheRow() {
        app.navigateTo("HomeScreen.qml")
        var incoming = [{id: "target", challenger: "Target", limit_seconds: 600, increment_seconds: 0},
                        {id: "other", challenger: "Other", limit_seconds: 600, increment_seconds: 0}]
        var stale = {type: "PendingChallenges", challenges: incoming}
        endpoint.reply(stale)
        screen.item.submitChallengeAction("decline", "target")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply(stale)
        compare(screen.item.pendingChallengeId, "target")

        endpoint.reply({type: "ChallengeDeclined", challenge_id: "target", request_id: request.request_id})
        compare(screen.item.pendingChallengeId, "")
        compare(screen.item.pendingChallenges.length, 1)
        compare(screen.item.pendingChallenges[0].id, "other")
        // Other replies in between leave the answered invitation answered.
        endpoint.reply({type: "GameHistory", request_id: 999999, games: []})
        compare(app.resolvedChallengeIds, ["target"])

        app.navigateTo("GameHistoryScreen.qml")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(stale)
        compare(screen.item.pendingChallenges.length, 1)
        compare(screen.item.pendingChallenges[0].id, "other")
        endpoint.reply({type: "PendingChallenges", challenges: [incoming[1]]})
        compare(app.resolvedChallengeIds.length, 0)
    }

    function test_challengeFailureOnlyMatchesTheCurrentRequestForThatId() {
        app.navigateTo("HomeScreen.qml")
        screen.item.submitChallengeAction("accept", "same-id")
        var oldRequest = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "same-id", request_id: oldRequest,
                        message: "Try again"})
        compare(screen.item.actionError, "Try again")
        screen.item.submitChallengeAction("accept", "same-id")
        var currentRequest = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        verify(oldRequest !== currentRequest)

        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "same-id", request_id: oldRequest,
                        message: "Old error"})
        compare(screen.item.pendingChallengeId, "same-id")
        compare(screen.item.actionError, "")
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "same-id", request_id: currentRequest,
                        message: "Challenge expired"})
        compare(screen.item.pendingChallengeId, "")
        compare(screen.item.actionError, "Challenge expired")
    }

    function test_invitationCooldownPausesBothActionsAndSurvivesHomeRemount_data() {
        return [
            {tag: "rate limit", notice: "Lichess is limiting challenge responses. Try again shortly."},
            {tag: "maintenance", wait_reason: "unavailable",
             notice: "Lichess challenge responses are temporarily unavailable. Try again shortly."}
        ]
    }

    function test_invitationCooldownPausesBothActionsAndSurvivesHomeRemount(data) {
        var incoming = {type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Player"}]}
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(incoming)
        screen.item.submitChallengeAction("accept", "invite01")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var before = Date.now()
        var delay = 5000000000
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "invite01", request_id: request.request_id,
                        message: "Wait", retry_after_ms: delay, wait_reason: data.wait_reason})
        compare(screen.item.pendingChallengeId, "")
        compare(screen.item.actionError, "")
        var deadline = app.challengeActionRetryAt
        verify(deadline >= before + delay && deadline <= Date.now() + delay)

        app.navigateTo("SeekScreen.qml")
        verify(findChild(screen.item, "findOpponentButton").enabled)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(incoming)
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 59500,
                        wait_reason: data.wait_reason ? undefined : "unavailable"})
        compare(app.challengeActionRetryAt, deadline)
        var notice = findChild(screen.item, "challengeActionCooldownNotice")
        var accept = findChild(screen.item, "homeAcceptChallenge")
        var decline = findChild(screen.item, "homeDeclineChallenge")
        verify(notice.visible)
        compare(notice.text, data.notice)
        verify(!accept.enabled && !decline.enabled)
        var count = endpoint.sentMessages.length
        screen.item.submitChallengeAction("decline", "invite01")
        app.respondToChallenge("accept", "invite01")
        compare(endpoint.sentMessages.length, count)
        app.challengeActionRetryAt = Date.now() + 50
        tryCompare(accept, "enabled", true)
        verify(decline.enabled && !notice.visible)
        compare(endpoint.sentMessages.length, count)
        screen.item.submitChallengeAction("decline", "invite01")
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "DeclineChallenge")
    }

    // A details wait names its cause, on Home and in the reply a tapped
    // answer gets: Lichess's limit when it says so, else its unavailability.
    // A reloaded screen's replay keeps it, and the latest wait's cause wins.
    function test_aDetailsWaitNamesItsCause_data() {
        var unavailable = "Lichess challenge details are temporarily unavailable. Try again shortly."
        var limited = "Lichess is limiting challenge details. Try again shortly."
        return [{tag: "no reason", text: unavailable, other: "rate_limited", otherText: limited},
                {tag: "unavailable", reason: "unavailable", text: unavailable, other: "rate_limited",
                 otherText: limited},
                {tag: "rate limited", reason: "rate_limited", text: limited, other: "unavailable",
                 otherText: unavailable},
                {tag: "rate limited, from a refusal", reason: "rate_limited", refusal: true, text: limited,
                 other: "unavailable", otherText: unavailable}]
    }

    function test_aDetailsWaitNamesItsCause(row) {
        var unknown = {id: "unknown", challenger: "Opponent"}
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "PendingChallenges", challenges: [unknown]})
        var wait = row.refusal ? {type: "ChallengeActionFailed", challenge_id: unknown.id, message: "Wait",
                                  details_retry_after_ms: 60000}
                               : {type: "ChallengeDetailsCooldown", retry_after_ms: 60000}
        if (row.refusal) {
            screen.item.submitChallengeAction("accept", unknown.id)
            wait.request_id = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        }
        if (row.reason) wait.wait_reason = row.reason
        endpoint.reply(wait)
        var notice = findChild(screen.item, "challengeDetailsCooldownNotice")
        verify(notice.visible)
        compare(notice.text, row.text)
        compare(app.challengeReplyWait(), row.text)

        // A shorter wait leaves the cause; a longer one brings its own.
        endpoint.reply({type: "ChallengeDetailsCooldown", retry_after_ms: 1000, wait_reason: row.other})
        compare(notice.text, row.text)
        endpoint.reply({type: "ChallengeDetailsCooldown", retry_after_ms: 120000, wait_reason: row.other})
        compare(notice.text, row.otherText)
        compare(app.challengeReplyWait(), row.otherText)
    }

    function test_invitationDetailsWaitPausesOnlyAcceptsThatNeedDetails() {
        var unknown = {id: "unknown", challenger: "Opponent"}
        var known = {id: "known", challenger: "Opponent", board_supported: true}
        var pending = {type: "PendingChallenges", challenges: [unknown]}
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(pending)
        screen.item.submitChallengeAction("accept", unknown.id)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var delay = 5000000000
        var before = Date.now()
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: unknown.id, request_id: request.request_id,
                        message: "Invitation details unavailable", details_retry_after_ms: delay})
        compare(screen.item.pendingChallengeId, "")
        compare(screen.item.actionError, "")
        compare(app.challengeActionRetryAt, 0)
        var timer = findChild(app, "challengeDetailsCooldown")
        var deadline = timer.retryAt
        verify(deadline >= before + delay && deadline <= Date.now() + delay)
        compare(timer.interval, 2147483647)

        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(pending)
        var home = screen.item
        var notice = findChild(home, "challengeDetailsCooldownNotice")
        var accept = findChild(home, "homeAcceptChallenge")
        var decline = findChild(home, "homeDeclineChallenge")
        compare(timer.retryAt, deadline)
        verify(notice.visible && !accept.enabled && decline.enabled)
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 4000, wait_reason: "unavailable"})
        verify(findChild(home, "challengeActionCooldownNotice").visible)
        verify(!notice.visible && !accept.enabled && !decline.enabled)
        var beforeExpiry = endpoint.sentMessages.length
        app.challengeActionRetryAt = Date.now() + 50
        tryCompare(decline, "enabled", true)
        verify(notice.visible && !accept.enabled)
        compare(endpoint.sentMessages.length, beforeExpiry)
        var sent = endpoint.sentMessages.length
        home.submitChallengeAction("accept", unknown.id)
        compare(endpoint.sentMessages.length, sent)
        home.refreshChallenges()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestChallenges")

        endpoint.reply({type: "PendingChallenges", challenges: [known]})
        verify(!notice.visible && findChild(home, "homeAcceptChallenge").enabled)
        home.submitChallengeAction("decline", known.id)
        var response = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(response.type, "DeclineChallenge")
        endpoint.reply({type: "ChallengeDeclined", challenge_id: known.id, request_id: response.request_id})
        endpoint.reply(pending)
        accept = findChild(home, "homeAcceptChallenge")
        verify(notice.visible && !accept.enabled)
        sent = endpoint.sentMessages.length
        timer.retryAt = Date.now() + 50
        tryCompare(accept, "enabled", true)
        verify(!notice.visible)
        compare(endpoint.sentMessages.length, sent)
    }

    function test_challengeListCooldownKeepsInvitationsUsable_data() {
        return [
            {tag: "rate limit", message: "Lichess is limiting challenge updates. The list will refresh shortly."},
            {tag: "maintenance", message: "Lichess challenge updates are temporarily unavailable. The list will refresh automatically."}
        ]
    }

    function test_challengeListCooldownKeepsInvitationsUsable(data) {
        app.navigateTo("HomeScreen.qml")
        var incoming = {type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Player"}]}
        endpoint.reply(incoming)
        var beforeReply = Date.now()
        var delay = 5000000000
        endpoint.reply({type: "ChallengesLoadFailed", message: data.message, retry_after_ms: delay})
        var home = screen.item
        var card = findChild(home, "challengeListStatusCard")
        verify(card.visible && home.challengeRefreshPaused)
        compare(card.title, "Challenge updates paused")
        compare(findChild(card, "challengeListWaitMessage").text, data.message)
        verify(findChild(home, "homeAcceptChallenge").enabled)
        verify(!findChild(home, "retryChallengesButton").visible)
        compare(home.pendingChallenges[0].id, "invite01")
        var before = endpoint.sentMessages.length
        home.refreshChallenges()
        compare(endpoint.sentMessages.length, before)

        var deadline = app.challengeListRetryAt
        verify(deadline >= beforeReply + delay && deadline <= Date.now() + delay)
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply(incoming)
        compare(app.challengeListRetryAt, deadline)
        verify(screen.item.challengeRefreshPaused)
        compare(findChild(screen.item, "challengeListWaitMessage").text, data.message)
        compare(screen.item.pendingChallenges[0].id, "invite01")
        app.challengeListRetryAt = Date.now() + 50
        tryCompare(screen.item, "challengeRefreshPaused", false)
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite02", challenger: "Next"}]})
        compare(screen.item.pendingChallenges[0].id, "invite02")
        verify(!findChild(screen.item, "challengeListStatusCard").visible)
    }

    function test_automaticChallengeRetryKeepsItsStatusAcrossHomeNavigation() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var cached = [{id: "invite01", challenger: "Clock Owl"}]
        endpoint.reply({type: "PendingChallenges", challenges: cached})
        endpoint.reply({type: "ChallengesLoadFailed", retry_after_ms: 4000, message: "Challenge updates paused."})
        endpoint.reply({type: "ChallengeRetryPending", pending: true})
        var status = findChild(home, "challengeListStatusCard")
        compare(status.title, "Challenge updates paused")
        app.challengeListRetryAt = Date.now() + 50
        tryCompare(status, "title", "Refreshing challenges")
        verify(status.visible)
        compare(findChild(status, "challengeListWaitMessage").text, "Showing the last loaded challenges.")
        var before = endpoint.sentMessages.length
        home.refreshChallenges()
        compare(endpoint.sentMessages.length, before)

        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        home = screen.item
        status = findChild(home, "challengeListStatusCard")
        compare(status.title, "Refreshing challenges")
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(status.visible && !findChild(status, "retryChallengesButton").visible)
        endpoint.reply({type: "PendingChallenges", challenges: cached})
        endpoint.reply({type: "ChallengeRetryPending", pending: false})
        compare(home.pendingChallenges, cached)
        verify(!status.visible)
    }

    function gamesOnlyReads() {
        return endpoint.sentMessages.filter(function(m) { return m.type === "RequestHome" && m.games_only === true })
    }

    function test_aCorrespondenceMoveReadsTheGamesAgainForNextGame_data() {
        return [{tag: "correspondence"}, {tag: "real-time", realtime: true}]
    }

    // The account stream never reports an opponent's move in another game,
    // so the player's own move on a correspondence board reads the list
    // again (at most once a minute; the last move in a minute is read when
    // it ends), and Next game offers the game that became theirs meanwhile.
    function test_aCorrespondenceMoveReadsTheGamesAgainForNextGame(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [
            {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800},
            {game_id: "corrB", is_my_turn: false, speed: "correspondence"}]})
        findChild(home, "homeResumeButton").clicked()
        var board = screen.item
        var extra = data.realtime ? {white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
                                     correspondence_time_ms: null, game_description: "Casual Blitz"} : {}
        endpoint.reply(correspondenceState("corrA", extra))
        compare(board.noRealtimeClock, !data.realtime)
        var before = gamesOnlyReads().length
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var nf3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        function move(from, to, positions, history) {
            board.onBoardGesture(from, to)
            if (board.pendingMoveConfirmation) board.confirmPendingMove()
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(request.type, "MakeMove")
            endpoint.reply(correspondenceState("corrA", Object.assign({}, extra, {
                fen: positions[positions.length - 1], turn: "black", legal_moves: [], last_move: [from, to],
                position_history: positions, move_history: history, resolved_move_request_id: request.request_id})))
            endpoint.reply({type: "MoveSubmitted", game_id: "corrA", request_id: request.request_id})
        }
        move("e2", "e4", [startFen, e4], ["e4"])
        if (data.realtime) {
            compare(gamesOnlyReads().length, before, "a real-time board leaves the list to Home")
            return
        }
        compare(gamesOnlyReads().length, before + 1)
        endpoint.reply({type: "HomeState", request_id: gamesOnlyReads().pop().request_id, ongoing_games: [
            {game_id: "corrA", is_my_turn: false, speed: "correspondence"},
            {game_id: "corrB", is_my_turn: true, speed: "correspondence"}]})
        compare(board.nextGameIds, ["corrB"])
        verify(findChild(board, "boardNextGameButton").visible)
        // The opponent answers and the player moves again within the minute:
        // read once it ends.
        endpoint.reply(correspondenceState("corrA", {fen: e5, last_move: ["e7", "e5"],
            legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
            position_history: [startFen, e4, e5], move_history: ["e4", "e5"]}))
        move("g1", "f3", [startFen, e4, e5, nf3], ["e4", "e5", "Nf3"])
        compare(gamesOnlyReads().length, before + 1, "at most one read a minute")
        var spacing = findChild(app, "accountRereadSpacing")
        verify(spacing.running)
        spacing.stop()
        spacing.triggered()
        compare(gamesOnlyReads().length, before + 2, "the last move in the minute is read when it ends")
        // That read spent the queue: the next minute's end reads nothing.
        verify(spacing.running)
        spacing.stop()
        spacing.triggered()
        compare(gamesOnlyReads().length, before + 2, "a minute with no move reads nothing")
    }

    // One move's read is all the minute owes: with no second move, its end
    // reads nothing more.
    function test_aSingleMoveLeavesNoGamesReadQueued() {
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA", {}))
        var board = screen.item
        var before = gamesOnlyReads().length
        board.onBoardGesture("e2", "e4")
        if (board.pendingMoveConfirmation) board.confirmPendingMove()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "MakeMove")
        endpoint.reply(correspondenceState("corrA", {fen: e4, turn: "black", legal_moves: [], last_move: ["e2", "e4"],
            position_history: [startFen, e4], move_history: ["e4"], resolved_move_request_id: request.request_id}))
        endpoint.reply({type: "MoveSubmitted", game_id: "corrA", request_id: request.request_id})
        compare(gamesOnlyReads().length, before + 1)
        var spacing = findChild(app, "accountRereadSpacing")
        verify(spacing.running)
        spacing.stop()
        spacing.triggered()
        compare(gamesOnlyReads().length, before + 1)
    }

    // The minute's last move is read when it ends only while a board still
    // shows the list: History shows none, and Home reads on its own.
    function test_aQueuedGamesReadIsLeftWhenNoBoardShowsTheList() {
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var nf3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA", {}))
        var board = screen.item
        function move(from, to, positions, history) {
            board.onBoardGesture(from, to)
            if (board.pendingMoveConfirmation) board.confirmPendingMove()
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(request.type, "MakeMove")
            endpoint.reply(correspondenceState("corrA", {
                fen: positions[positions.length - 1], turn: "black", legal_moves: [], last_move: [from, to],
                position_history: positions, move_history: history, resolved_move_request_id: request.request_id}))
            endpoint.reply({type: "MoveSubmitted", game_id: "corrA", request_id: request.request_id})
        }
        var before = gamesOnlyReads().length
        move("e2", "e4", [startFen, e4], ["e4"])
        compare(gamesOnlyReads().length, before + 1)
        endpoint.reply({type: "HomeState", request_id: gamesOnlyReads().pop().request_id,
                        ongoing_games: [{game_id: "corrA", is_my_turn: false, speed: "correspondence"}]})
        endpoint.reply(correspondenceState("corrA", {fen: e5, last_move: ["e7", "e5"],
            legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
            position_history: [startFen, e4, e5], move_history: ["e4", "e5"]}))
        move("g1", "f3", [startFen, e4, e5, nf3], ["e4", "e5", "Nf3"])
        compare(gamesOnlyReads().length, before + 1, "the second move's read waits for the minute")
        app.navigateTo("GameHistoryScreen.qml")
        var spacing = findChild(app, "accountRereadSpacing")
        var reads = gamesOnlyReads().length
        spacing.stop()
        spacing.triggered()
        compare(gamesOnlyReads().length, reads, "History shows no list to read for")
    }

    // Lichess can list a finished game for a while: Next game keeps it out
    // through every read that still lists it.
    function test_aFinishStaysOutOfNextGameWhileLichessListsIt() {
        var listed = [{game_id: "corrA", is_my_turn: true, speed: "correspondence"},
                      {game_id: "corrB", is_my_turn: true, speed: "correspondence"}]
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true, ongoing_games: listed})
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var board = screen.item
        compare(board.nextGameIds, ["corrB"])
        endpoint.reply({type: "GameFinished", game_id: "corrB"})
        compare(board.nextGameIds, [])
        for (var read = 1; read <= 2; ++read) {
            var before = gamesOnlyReads().length
            endpoint.reply({type: "AccountEventsResumed"})
            compare(gamesOnlyReads().length, before + 1)
            endpoint.reply({type: "HomeState", request_id: gamesOnlyReads().pop().request_id, wifi_connected: true,
                            ongoing_games: listed})
            compare(board.nextGameIds, [], "read " + read + " still lists the finished game")
        }
    }

    // A cached list is the backend's last games read: a turn a board showed
    // once that read was answered outranks it in Next game.
    function test_aCachedListGivesWayToATurnSeenSinceItsRead() {
        var listed = [{game_id: "corrA", is_my_turn: true, speed: "correspondence"},
                      {game_id: "corrB", is_my_turn: true, speed: "correspondence"}]
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true, ongoing_games: listed})
        app.openGame("corrB")
        var theirs = boardState("corrB")
        theirs.turn = "black"
        endpoint.reply(theirs)
        app.openGame("corrA")
        endpoint.reply(boardState("corrA"))
        var board = screen.item
        compare(board.nextGameIds, [])
        var before = gamesOnlyReads().length
        endpoint.reply({type: "AccountEventsResumed"})
        compare(gamesOnlyReads().length, before + 1)
        endpoint.reply({type: "HomeGamesCached", request_id: gamesOnlyReads().pop().request_id,
                        cached_games: {games: listed, age_ms: 1000}})
        compare(board.nextGameIds, [], "corrB's turn passed after the read the cache holds")
    }

    // Another account's invitations are read afresh: the old account's
    // read under way, or its retry, is not this one's.
    function test_anotherAccountStartsWithNoChallengeReadUnderWay() {
        endpoint.reply({type: "ChallengesLoading", loading: true})
        endpoint.reply({type: "ChallengeRetryPending", pending: true})
        verify(app.challengesLoading && app.challengeRetryPending)
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(!app.challengesLoading)
        verify(!app.challengeRetryPending)
    }

    // A sign-in check's failure that lands once an account is signed in
    // answers nothing open: no sign-in wait starts.
    function test_aLateSignInCheckFailureLeavesTheSignedInAppAlone() {
        var timer = findChild(app, "signInCooldown")
        verify(!timer.running)
        var history = screen.item
        endpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess limited sign-in checks.",
                        retry_after_ms: 60000})
        verify(!timer.running)
        compare(screen.item, history)
        verify(app.hasToken)
    }

    // A correspondence move rereads the games list at most once a minute;
    // a read the old account queued does not run for the next account.
    function test_aQueuedGamesReadStaysWithItsAccount() {
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var nf3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        function openBoard() {
            app.openGame("corrA")
            endpoint.reply(correspondenceState("corrA", {}))
            return screen.item
        }
        function move(board, from, to, positions, history) {
            board.onBoardGesture(from, to)
            if (board.pendingMoveConfirmation) board.confirmPendingMove()
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(request.type, "MakeMove")
            endpoint.reply(correspondenceState("corrA", {
                fen: positions[positions.length - 1], turn: "black", legal_moves: [], last_move: [from, to],
                position_history: positions, move_history: history, resolved_move_request_id: request.request_id}))
            endpoint.reply({type: "MoveSubmitted", game_id: "corrA", request_id: request.request_id})
        }
        var spacing = findChild(app, "accountRereadSpacing")
        var board = openBoard()
        var before = gamesOnlyReads().length
        move(board, "e2", "e4", [startFen, e4], ["e4"])
        compare(gamesOnlyReads().length, before + 1)
        endpoint.reply(correspondenceState("corrA", {fen: e5, last_move: ["e7", "e5"],
            legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
            position_history: [startFen, e4, e5], move_history: ["e4", "e5"]}))
        move(board, "g1", "f3", [startFen, e4, e5, nf3], ["e4", "e5", "Nf3"])
        compare(gamesOnlyReads().length, before + 1, "the second move's read waits for the minute")
        verify(spacing.running)

        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(!spacing.running)
        board = openBoard()
        before = gamesOnlyReads().length
        move(board, "e2", "e4", [startFen, e4], ["e4"])
        compare(gamesOnlyReads().length, before + 1, "the new account's move reads the list")
        verify(spacing.running)
        spacing.stop()
        spacing.triggered()
        compare(gamesOnlyReads().length, before + 1, "nothing of the new account's was queued")
    }

    function test_aReconnectReadsTheRatingsAMissedFinishChanged_data() {
        return [{tag: "on Home"}, {tag: "on a board", board: true},
                {tag: "on Home, no games listed", noGames: true},
                {tag: "on a board, no games listed", board: true, noGames: true}]
    }

    // Lichess replays starts, not finishes, on reconnect: a rated game that
    // ended while the tablet slept is never announced. With games listed,
    // the ratings are read again, so Home and New game show the new rating.
    function test_aReconnectReadsTheRatingsAMissedFinishChanged(data) {
        app.navigateTo("HomeScreen.qml")
        var first = latestHomeRequest()
        var games = data.noGames ? [] : [
            {game_id: "corrB", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 3600},
            {game_id: "corrC", is_my_turn: false, speed: "correspondence"}]
        endpoint.reply({type: "HomeState", request_id: first, wifi_connected: true, ongoing_games: games})
        endpoint.reply({type: "HomeRatings", request_id: first, ratings: [{speed: "correspondence", rating: 1500}]})
        if (data.board) {
            app.openGame("corrC")
            endpoint.reply(correspondenceState("corrC", {turn: "black", legal_moves: []}))
        }
        var before = ratingsReads().length
        endpoint.reply({type: "AccountEventsResumed"})
        if (data.noGames) {
            wait(400)
            compare(ratingsReads().length, before, "no game could have ended")
            return
        }
        tryVerify(function() { return ratingsReads().length > before }, 2000, "the ratings are read again")
        endpoint.reply({type: "HomeRatings", request_id: ratingsReads().pop().request_id,
                        ratings: [{speed: "correspondence", rating: 1488}]})
        app.navigateTo("SeekScreen.qml")
        screen.item.chooseCorrespondence()
        verify(screen.item.speedRatingText.indexOf("1488") !== -1, screen.item.speedRatingText)
    }

    function homeRowSummaries(home) {
        var out = []
        var section = findChild(home, "homeGamesSection")
        for (var i = 0; i < section.children.length; ++i) {
            var row = section.children[i]
            if (!row.modelData || !row.modelData.game_id || !row.visible) continue
            out.push(row.modelData.game_id + ": " + findChild(row, "homeGameSummary").text.replace(/\s+/g, " "))
        }
        return out
    }

    // The backend's cached list is its last games read, which a move on the
    // board does not change: Back to Home shows the game just played as the
    // opponent's, in the cache, through a games wait and in the list saved
    // for it.
    function test_backHomeAfterAMoveShowsTheGameAsTheOpponents() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     opponent_name: "Rival"}
        var listB = {game_id: "corrB", is_my_turn: false, speed: "correspondence", opponent_name: "Other"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA, listB]})
        findChild(home, "homeResumeButton").clicked()
        var board = screen.item
        endpoint.reply(correspondenceState("corrA"))
        board.onBoardGesture("e2", "e4")
        board.confirmPendingMove()
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: [],
            last_move: ["e2", "e4"], position_history: [startFen, afterE4], move_history: ["e4"],
            resolved_move_request_id: move.request_id}))
        findChild(app, "topBarBackButton").clicked()
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        home = screen.item
        var reread = latestHomeRequest()
        endpoint.reply({type: "HomeGamesCached", request_id: reread,
                        cached_games: {games: [listA, listB], age_ms: 60000}})
        compare(homeRowSummaries(home)[0], "corrA: Their move")
        endpoint.reply({type: "HomeLoadFailed", request_id: reread, message: "Lichess is limiting requests.",
                        retry_after_ms: 60000, cached_games: {games: [listA, listB], age_ms: 60000}})
        compare(homeRowSummaries(home)[0], "corrA: Their move")
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        compare(homeRowSummaries(screen.item)[0], "corrA: Their move", "the list saved for the wait")
    }

    // A read answered after the turn was seen outranks it, and so does the
    // cache it leaves: the opponent may have answered meanwhile.
    function test_aCacheNewerThanTheMoveKeepsItsTurn() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: []}))
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 2d 0h left")
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        verify(homeRowSummaries(screen.item)[0].indexOf("corrA: Your move") === 0, homeRowSummaries(screen.item)[0])
    }

    // An older read answered while a newer one is open still ages the turn
    // seen before it: the newer read's cache replays that answer.
    function test_aCacheAfterAnOverlappedReadKeepsItsTurn() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: []}))
        // Two reconnects on the board: two rereads, the older answered late.
        endpoint.reply({type: "AccountEventsResumed"})
        var older = latestHomeRequest()
        endpoint.reply({type: "AccountEventsResumed"})
        verify(latestHomeRequest() > older)
        endpoint.reply({type: "HomeState", request_id: older, ongoing_games: [listA]})
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        verify(homeRowSummaries(screen.item)[0].indexOf("corrA: Your move") === 0, homeRowSummaries(screen.item)[0])
    }

    // A cached row's time left belongs to the turn it was read on. A board
    // that only shows that turn again keeps it; a move and the reply, back
    // to the same side, take it and bring the newest position.
    function test_aTurnThatComesBackDropsTheCachedTimeLeft_data() {
        return [{tag: "a row with a thumbnail", thumbnail: true}, {tag: "a row without one", thumbnail: false}]
    }

    function test_aTurnThatComesBackDropsTheCachedTimeLeft(data) {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 176400}
        if (data.thumbnail) Object.assign(listA, {fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"})
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA"))
        endpoint.reply(correspondenceState("corrA"))
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 2d 0h left", "aged by the cache's second")
        compare(screen.item.ongoingGames[0].fen, listA.fen)

        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: [],
            last_move: ["e2", "e4"], position_history: [startFen, afterE4], move_history: ["e4"]}))
        var replied = correspondenceState("corrA", {fen: afterE5, last_move: ["e7", "e5"],
            position_history: [startFen, afterE4, afterE5], move_history: ["e4", "e5"]})
        endpoint.reply(replied)
        // Shown again after, the turn still counts as having moved on.
        endpoint.reply(replied)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move")
        var row = screen.item.ongoingGames[0]
        compare(row.correspondence_seconds_left, undefined)
        compare(row.fen, data.thumbnail ? "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR" : undefined)
        compare(row.last_move, data.thumbnail ? "e7e5" : undefined)
        compare(row.color, data.thumbnail ? "white" : undefined)
        // A read that answers puts the time back.
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 2d 1h left")
    }

    // A turn that went over to the opponent brings the board's position to
    // the cached row.
    function test_aTurnTheOpponentNowHasBringsTheBoardPosition() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: [],
            last_move: ["e2", "e4"], position_history: [startFen, afterE4], move_history: ["e4"]}))
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is down",
                        cached_games: {games: [listA], age_ms: 1000}})
        var row = screen.item.ongoingGames[0]
        compare(row.is_my_turn, false)
        compare(homeRowSummaries(screen.item)[0], "corrA: Their move")
        compare(row.fen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        compare(row.last_move, "e2e4")
    }

    // An account event's position and last move reach an older cached
    // row as a board's do.
    function test_anAccountEventBringsItsPositionToAnOlderCachedRow() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "corrA", is_my_turn: false, speed: "correspondence",
            fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", color: "white", last_move: "e2e4"}})
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is down",
                        cached_games: {games: [listA], age_ms: 1000}})
        var row = screen.item.ongoingGames[0]
        compare(row.is_my_turn, false)
        compare(row.fen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        compare(row.last_move, "e2e4")
    }

    // A move and the reply seen with no read sent since the last answered
    // one: that read's cache cannot have them.
    function test_aTurnBackWithNoReadSinceDropsTheCachedTimeLeft() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 176400}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        var answered = latestHomeRequest()
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA"))
        endpoint.reply(afterE4State())
        endpoint.reply(afterE5State())
        compare(latestHomeRequest(), answered, "no read sent from the board")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move")
    }

    // Lichess sends a blindfold player's games with a blank board: it is
    // nothing to compare a board with, and it stays blank.
    function test_aBlindfoldRowKeepsItsBlankBoardAndTimeLeft() {
        app.navigateTo("HomeScreen.qml")
        var blank = "8/8/8/8/8/8/8/8"
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 176400,
                     fen: blank, color: "white"}
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is limiting requests.",
                        retry_after_ms: 600000, cached_games: {games: [listA], age_ms: 1000}})
        var readState = screen.item.readState
        compare(readState.gamesWait.games[0].correspondence_seconds_left, 176400)
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA"))
        compare(readState.gamesWait.games[0].correspondence_seconds_left, 176400, "the list saved for the wait")
        compare(readState.gamesWait.games[0].fen, blank)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 2d 0h left")
        compare(screen.item.ongoingGames[0].fen, blank)
        // A turn that moved on takes the time, and the board stays blank.
        app.openGame("corrA")
        endpoint.reply(afterE4State())
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Their move")
        compare(screen.item.ongoingGames[0].fen, blank)
    }

    // lila blanks a blindfold player's board but keeps its last move, so a
    // board at the same turn with another last move (moves made elsewhere)
    // takes the cached time left, in the list shown and the list saved for a
    // wait. The same last move keeps it, castling written either way.
    function bothCastledState() {
        var line = ["rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
                    "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
                    "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
                    "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
                    "rnbqkb1r/pppp1ppp/5n2/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
                    "rnbqkb1r/pppp1ppp/5n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3",
                    "rnbqk2r/ppppbppp/5n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4",
                    "rnbqk2r/ppppbppp/5n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1 b kq - 5 4",
                    "rnbq1rk1/ppppbppp/5n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1 w - - 6 5"]
        return correspondenceState("corrA", {fen: line[8], last_move: ["e8", "g8"], position_history: line,
            move_history: ["e4", "e5", "Nf3", "Nf6", "Bc4", "Be7", "O-O", "O-O"]})
    }

    function test_aBlindfoldRowFollowsItsLastMove_data() {
        return [
            {tag: "moves elsewhere", wait: false, last: undefined, castled: false, kept: false},
            {tag: "moves elsewhere, saved for a wait", wait: true, last: undefined, castled: false, kept: false},
            {tag: "another last move", wait: false, last: "g8f6", castled: false, kept: false},
            {tag: "the same last move", wait: false, last: "e7e5", castled: false, kept: true},
            {tag: "the same last move, saved for a wait", wait: true, last: "e7e5", castled: false, kept: true},
            {tag: "castled, king to rook", wait: false, last: "e8h8", castled: true, kept: true},
            {tag: "castled, king to rook, saved for a wait", wait: true, last: "e8h8", castled: true, kept: true},
            {tag: "castled, king to its square", wait: false, last: "e8g8", castled: true, kept: true}
        ]
    }

    function test_aBlindfoldRowFollowsItsLastMove(data) {
        app.navigateTo("HomeScreen.qml")
        var blank = "8/8/8/8/8/8/8/8"
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 176400,
                     fen: blank, color: "white"}
        if (data.last) listA.last_move = data.last
        var readState = screen.item.readState
        if (data.wait) {
            endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is limiting requests.",
                            retry_after_ms: 600000, cached_games: {games: [listA], age_ms: 1000}})
            compare(readState.gamesWait.games[0].correspondence_seconds_left, 176400)
        } else {
            endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        }
        app.openGame("corrA")
        endpoint.reply(data.castled ? bothCastledState() : afterE5State())
        if (data.wait) {
            var saved = readState.gamesWait.games[0]
            compare(saved.correspondence_seconds_left, data.kept ? 176400 : undefined, "the list saved for the wait")
            compare(saved.is_my_turn, true)
            compare(saved.fen, blank)
            return
        }
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], data.kept ? "corrA: Your move · 2d 0h left" : "corrA: Your move")
        compare(screen.item.ongoingGames[0].fen, blank)
    }

    // A turn that moves on takes the board's last move onto the blank board,
    // whose squares the row outlines.
    function test_aBlindfoldRowTakesTheNewLastMove() {
        app.navigateTo("HomeScreen.qml")
        var blank = "8/8/8/8/8/8/8/8"
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 176400,
                     fen: blank, color: "white", last_move: "e7e5"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var afterNf3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
        endpoint.reply(correspondenceState("corrA", {fen: afterNf3, turn: "black", legal_moves: [],
            last_move: ["g1", "f3"], position_history: [startFen, afterE4, afterE5, afterNf3],
            move_history: ["e4", "e5", "Nf3"]}))
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Their move")
        compare(screen.item.ongoingGames[0].fen, blank)
        compare(screen.item.ongoingGames[0].last_move, "g1f3")
    }

    // An accept Lichess answers with "not found" (gone: true) is for an
    // invitation it no longer has: it leaves Home at once, a list read before
    // that brings it no more, and Home reads no list again for it, even when
    // a read left it out during the answer. Other failures leave it listed.
    function test_anInvitationLichessNoLongerHasGoesAtOnce_data() {
        return [{tag: "gone, still listed", gone: true, leftDuringAnswer: false},
                {tag: "gone, left during the answer", gone: true, leftDuringAnswer: true},
                {tag: "not gone, still listed", gone: false, leftDuringAnswer: false}]
    }

    function test_anInvitationLichessNoLongerHasGoesAtOnce(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        verify(app.respondToChallenge("accept", "blitz001"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "AcceptChallenge")
        if (data.leftDuringAnswer) endpoint.reply({type: "PendingChallenges", challenges: []})
        var failure = {type: "ChallengeActionFailed", challenge_id: "blitz001", request_id: request.request_id,
                       message: "This challenge is no longer available."}
        if (data.gone) failure.gone = true
        endpoint.reply(failure)
        compare(home.actionError, "This challenge is no longer available.")
        var listed = function() { return home.pendingChallenges.map(function(challenge) { return challenge.id }) }
        compare(listed(), data.gone || data.leftDuringAnswer ? [] : ["blitz001"])
        compare(app.resolvedChallengeIds.indexOf("blitz001") !== -1, data.gone)
        verify(!home.readState.challengeSweepLinger.running)
        compare(home.readState.leftWhileAnsweringId, "")
        // A read made before Lichess dropped it still lists it.
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        compare(listed(), data.gone ? [] : ["blitz001"])
        // A read that leaves it out ends the hold on it; one Lichess still
        // had then left unanswered, and Home reads the list again for a
        // while, as its challenger can come back to it.
        endpoint.reply({type: "PendingChallenges", challenges: []})
        compare(home.readState.challengeSweepLinger.running, !data.gone)
        compare(app.resolvedChallengeIds, [])
    }

    // A challenge the account sent shows on Home with Withdraw, which sends
    // CancelChallenge (lila's cancel). Only the matching ChallengeCancelled
    // ends it; a list read before Lichess cancelled it brings it no more,
    // until a list leaves it out. A failure Lichess calls gone drops it too.
    function test_homeWithdrawsASentChallenge_data() {
        return [{tag: "withdrawn", reply: "cancelled"},
                {tag: "already gone", reply: "gone"},
                {tag: "refused", reply: "refused"}]
    }

    function test_homeWithdrawsASentChallenge(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var sent = {id: "sent0001", opponent: "Owl", time_control: "correspondence", days_per_turn: 2}
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [sent]})
        var withdraw = findChild(home, "homeWithdrawChallenge")
        verify(withdraw && withdraw.visible && withdraw.enabled && waitForRendering(home))
        mouseClick(withdraw, withdraw.width / 2, withdraw.height / 2)
        var cancels = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "CancelChallenge" })
        }
        compare(cancels().length, 1)
        var request = cancels()[0]
        compare(request.id, "sent0001")
        verify(request.request_id > 0)
        compare(app.pendingInvitation.action, "withdraw")
        compare(withdraw.text, "Withdrawing…")
        mouseClick(withdraw, withdraw.width / 2, withdraw.height / 2)
        compare(cancels().length, 1)
        // Another answer's reply for this request is not this one's.
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "sent0001", request_id: request.request_id})
        verify(app.pendingInvitation !== null)
        compare(home.sentChallenges.length, 1)

        var listed = function() { return home.sentChallenges.map(function(challenge) { return challenge.id }) }
        if (data.reply === "cancelled") {
            endpoint.reply({type: "ChallengeCancelled", challenge_id: "sent0001", request_id: request.request_id})
        } else {
            var failure = {type: "ChallengeActionFailed", challenge_id: "sent0001", request_id: request.request_id,
                           message: data.reply === "gone" ? "That challenge is no longer open on Lichess."
                                                          : "Lichess could not withdraw the challenge."}
            if (data.reply === "gone") failure.gone = true
            endpoint.reply(failure)
            compare(home.actionError, failure.message)
        }
        compare(app.pendingInvitation, null)
        var stays = data.reply === "refused"
        compare(listed(), stays ? ["sent0001"] : [])
        compare(app.resolvedChallengeIds, stays ? [] : ["sent0001"])
        verify(findChild(home, "homeSentChallengesSection").visible === stays)
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [sent]})
        compare(listed(), stays ? ["sent0001"] : [])
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: []})
        compare(app.resolvedChallengeIds, [])
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [sent]})
        compare(listed(), ["sent0001"])
        if (stays) verify(findChild(home, "homeWithdrawChallenge").enabled)
    }

    // An answer or withdrawal whose reply was lost may still have been
    // carried out: lila then tells the account stream, and the backend's
    // list leaves the challenge out. "Try again" then has nothing to try:
    // the failure shows no card once its challenge has left Home's lists,
    // whichever comes first. A refusal for one still listed stays, and a
    // gone one's message says why its row went.
    function test_aFailedAnswerLichessCarriedOutLeavesNoCard_data() {
        return [{tag: "decline, event first", action: "decline", eventFirst: true, shown: false},
                {tag: "decline, failure first", action: "decline", eventFirst: false, shown: false},
                {tag: "withdraw, event first", action: "withdraw", eventFirst: true, shown: false},
                {tag: "withdraw, failure first", action: "withdraw", eventFirst: false, shown: false},
                {tag: "still listed", action: "decline", eventFirst: false, listedAfter: true, shown: true},
                {tag: "gone", action: "withdraw", eventFirst: false, gone: true, shown: true}]
    }

    function test_aFailedAnswerLichessCarriedOutLeavesNoCard(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        var invite = {id: "invite01", challenger: "Player"}
        var sent = {id: "sent0001", opponent: "Owl", time_control: "correspondence", days_per_turn: 2}
        endpoint.reply({type: "PendingChallenges", challenges: [invite], outgoing: [sent]})
        var id = data.action === "withdraw" ? "sent0001" : "invite01"
        home.submitChallengeAction(data.action, id)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.id, id)
        var left = {type: "PendingChallenges", cached: true,
                    challenges: data.action === "withdraw" ? [invite] : [],
                    outgoing: data.action === "withdraw" ? [] : [sent]}
        var card = findChild(home, "homeActionErrorCard")
        var failure = {type: "ChallengeActionFailed", challenge_id: id, request_id: request.request_id,
                       message: data.gone ? "That challenge is no longer open on Lichess."
                                          : "The connection to Lichess failed. Try again."}
        if (data.gone) failure.gone = true
        if (data.eventFirst) endpoint.reply(left)
        endpoint.reply(failure)
        compare(app.pendingInvitation, null)
        compare(home.actionError, data.eventFirst ? "" : failure.message)
        compare(card.visible, !data.eventFirst)
        endpoint.reply(data.listedAfter ? {type: "PendingChallenges", challenges: [invite], outgoing: [sent]} : left)
        compare(home.actionError, data.shown ? failure.message : "")
        compare(card.visible, data.shown)
        // The other row's list changing ends nothing.
        if (data.shown) {
            endpoint.reply({type: "PendingChallenges", challenges: [invite], outgoing: []})
            compare(home.actionError, failure.message)
        }
        // A card dismissed, then a later failure Home raised itself, ties to nothing.
        findChild(home, "homeDismissActionError").clicked()
        compare(home.actionErrorChallengeId, "")
        endpoint.reply({type: "ErrorMsg", message: "Something else failed."})
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: []})
        compare(home.actionError, "Something else failed.")
    }

    // A failure that came while another screen showed is named when Home
    // opens again, tied to its challenge as on Home: a list that leaves the
    // challenge out, as after Lichess carried the answer out, takes it.
    function test_aFailureNamedOnReturnGoesWhenItsChallengeLeaves_data() {
        return [{tag: "carried out", listed: false}, {tag: "still waiting", listed: true}]
    }

    function test_aFailureNamedOnReturnGoesWhenItsChallengeLeaves(data) {
        app.navigateTo("HomeScreen.qml")
        var invite = {id: "invite01", challenger: "Player"}
        endpoint.reply({type: "PendingChallenges", challenges: [invite], outgoing: []})
        screen.item.submitChallengeAction("decline", "invite01")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        app.navigateTo("SeekScreen.qml")
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "invite01", request_id: request.request_id,
                        message: "The connection to Lichess failed. Try again."})
        compare(app.invitationFailure, "The connection to Lichess failed. Try again.")
        compare(app.invitationFailureId, "invite01")
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        compare(home.actionError, "The connection to Lichess failed. Try again.")
        compare(home.actionErrorChallengeId, "invite01")
        compare(app.invitationFailureId, "")
        endpoint.reply({type: "PendingChallenges", cached: true, challenges: data.listed ? [invite] : [], outgoing: []})
        compare(home.actionError, data.listed ? "The connection to Lichess failed. Try again." : "")
        verify(findChild(home, "homeActionErrorCard").visible === data.listed)
    }

    // The whole way round: a correspondence challenge sent from New game,
    // left waiting there, is listed on Home as Lichess lists it and
    // withdrawn from there. What New game said it would do, it does.
    function test_aCorrespondenceChallengeLeftWaitingIsWithdrawnFromHome() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        seek.selectMode("challenge")
        seek.correspondence = true
        findChild(seek, "usernameField").text = "Friend_1"
        seek.submitChallenge()
        var create = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(create.type, "CreateChallenge")
        verify(create.days > 0)
        endpoint.reply({type: "ChallengeCreated", game_id: "corr0001", request_id: create.request_id})
        compare(findChild(seek, "stopWaitingHint").text,
                "If you stop waiting, the challenge stays on Home, where you can withdraw it.")
        var stop = findChild(seek, "cancelMatchButton")
        compare(stop.text, "Stop waiting")
        stop.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CancelMatch", request_id: create.request_id})
        verify(endpoint.sentMessages.every(function(message) { return message.type !== "CancelChallenge" }))

        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: [
            {id: "corr0001", opponent: "Friend_1", your_color: "random", time_control: "correspondence",
             days_per_turn: create.days, rated: create.rated, variant: "standard",
             limit_seconds: null, increment_seconds: null}]})
        var section = findChild(home, "homeSentChallengesSection")
        verify(section.visible && waitForRendering(home))
        var withdraw = findChild(section, "homeWithdrawChallenge")
        compare(findChild(withdraw.parent, "homeChallengeName").text, "Friend_1")
        verify(findChild(withdraw.parent, "homeChallengeDetails").text.indexOf("per move") !== -1)
        mouseClick(withdraw, withdraw.width / 2, withdraw.height / 2)
        var cancel = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(cancel.type, "CancelChallenge")
        compare(cancel.id, "corr0001")
        endpoint.reply({type: "ChallengeCancelled", challenge_id: "corr0001", request_id: cancel.request_id})
        verify(!section.visible)
        // The backend's re-read after the cancel no longer lists it.
        endpoint.reply({type: "PendingChallenges", challenges: []})
        compare(home.sentChallenges.length, 0)
        compare(app.resolvedChallengeIds, [])
        compare(home.actionError, "")
    }

    // Only a refusal Lichess will not lift marks the list unreadable; one
    // that is retried leaves it readable.
    function test_aRetriedChallengeFailureLeavesTheListReadable() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "ChallengesLoadFailed", message: "Lichess is down", retryable: true})
        verify(!app.challengeListUnreadable)
        endpoint.reply({type: "ChallengesLoadFailed", message: "Lichess is down"})
        verify(!app.challengeListUnreadable)
        endpoint.reply({type: "ChallengesLoadFailed", retryable: false,
                        message: "To see incoming challenges, sign in with a token with Read challenges "
                            + "(challenge:read) permission."})
        verify(app.challengeListUnreadable)
    }

    // A token without challenge:read can still challenge (lila's apiCreate
    // and apiCancel take board:play), but Home lists nothing it sent: New
    // game sends the player to lichess.org for a correspondence challenge
    // instead of a Home row that will not come. A list the backend replays
    // after the refusal (the stream's rematch offers) proves nothing; a read
    // does, and the next account starts unrefused.
    function test_aTokenThatCannotReadChallengesIsNotSentToHome_data() {
        return [{tag: "after a read", end: "read"},
                {tag: "after a sign-out", end: "signOut"},
                {tag: "another account", end: "switch"}]
    }

    function test_aTokenThatCannotReadChallengesIsNotSentToHome(data) {
        var home = "If you stop waiting, the challenge stays on Home, where you can withdraw it."
        var lichess = "If you stop waiting, the challenge stays open on lichess.org, where you can withdraw it."
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "ChallengesLoadFailed", retryable: false,
                        message: "To see incoming challenges, sign in with a token with Read challenges "
                            + "(challenge:read) permission."})
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "rematch1", challenger: "Kite", rematch_of: "game0001"}],
                        cached: true})
        verify(app.challengeListUnreadable)

        function waitOnACorrespondenceChallenge(gameId) {
            app.navigateTo("SeekScreen.qml")
            var seek = screen.item
            seek.selectMode("challenge")
            seek.correspondence = true
            findChild(seek, "usernameField").text = "Friend_1"
            seek.submitChallenge()
            var create = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(create.type, "CreateChallenge")
            endpoint.reply({type: "ChallengeCreated", game_id: gameId, request_id: create.request_id})
            return findChild(seek, "stopWaitingHint")
        }
        var hint = waitOnACorrespondenceChallenge("corr0001")
        compare(hint.text, lichess)
        // A replayed list, as after a lost challenge connection, keeps it.
        endpoint.reply({type: "PendingChallenges", challenges: [], cached: true})
        compare(hint.text, lichess)

        if (data.end === "read") {
            endpoint.reply({type: "PendingChallenges", challenges: [], outgoing: []})
            compare(hint.text, home)
        } else {
            if (data.end === "signOut") endpoint.reply({type: "SignedOut", token_revoked: true})
            endpoint.reply({type: "TokenVerified", username: data.end === "signOut" ? "player" : "other"})
            verify(!app.challengeListUnreadable)
            compare(waitOnACorrespondenceChallenge("corr0002").text, home)
        }
        verify(!app.challengeListUnreadable)
    }

    // Replies that share the invitation list's handling list no challenges
    // of their own: a listed rematch offer outlives them.
    function test_aListedRematchOfferOutlivesOtherChallengeReplies() {
        function offerIds() { return app.rematchOffers.map(function(offer) { return offer.id }) }
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "rematch1", challenger: "Kite", rematch_of: "game0001"}]})
        compare(offerIds(), ["rematch1"])
        endpoint.reply({type: "GameHistory", request_id: 999999, games: []})
        endpoint.reply({type: "ChallengesLoadFailed", retryable: true, message: "Lichess did not answer."})
        compare(offerIds(), ["rematch1"])
        compare(app.listedRematchOffers.length, 1)
    }

    // A withdrawal holds invitation answers back as another answer does; its
    // reply ends only it, and a list read before the cancel brings back the
    // sent row but leaves the invitation beside it.
    function test_aWithdrawalInFlightHoldsInvitationAnswers() {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Kite", board_supported: true}],
                        outgoing: [{id: "sent0001", opponent: "Owl"}]})
        var before = endpoint.sentMessages.length
        verify(!app.respondToChallenge("unknown", "sent0001"))
        compare(endpoint.sentMessages.length, before)
        compare(app.pendingInvitation, null)
        verify(app.respondToChallenge("withdraw", "sent0001"))
        verify(!app.respondToChallenge("accept", "invite01"))
        verify(!findChild(home, "homeAcceptChallenge").enabled)
        verify(!findChild(home, "pendingInvitationStatus").visible)
        compare(app.challengeReplyWait(), "Lichess is still withdrawing a challenge. Try again shortly.")
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "CancelChallenge")
        endpoint.reply({type: "ChallengeCancelled", challenge_id: "sent0001", request_id: request.request_id})
        compare(home.pendingChallenges.map(function(challenge) { return challenge.id }), ["invite01"])
        verify(findChild(home, "homeAcceptChallenge").enabled)
        // A list read before the cancel still has it beside the invitation.
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Kite", board_supported: true}],
                        outgoing: [{id: "sent0001", opponent: "Owl"}]})
        compare(home.sentChallenges.length, 0)
        compare(home.pendingChallenges.length, 1)
    }

    // An answer from here whose event the backend's cached list brings
    // before the reply starts no challenge reads.
    function test_anAnswerFromHereWhoseEventComesFirstStartsNoReads_data() {
        return [{tag: "decline", action: "decline"}, {tag: "accept", action: "accept"}]
    }

    function test_anAnswerFromHereWhoseEventComesFirstStartsNoReads(data) {
        app.navigateTo("HomeScreen.qml")
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        verify(app.respondToChallenge(data.action, "blitz001"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var readState = screen.item.readState
        endpoint.reply({type: "PendingChallenges", challenges: [], cached: true})
        verify(!readState.challengeSweepLinger.running)
        if (data.action === "decline") {
            endpoint.reply({type: "ChallengeDeclined", challenge_id: "blitz001", request_id: request.request_id})
            endpoint.reply({type: "PendingChallenges", challenges: []})
            verify(!readState.challengeSweepLinger.running)
        }
    }

    // An invitation that a read from Lichess leaves out while its answer is
    // under way (its challenger went away) was never answered if the answer
    // fails, so the reads linger; an answer that succeeds ends them.
    function test_aFailedAnswerToAnInvitationThatLeftLingers_data() {
        return [{tag: "decline, rate limited", action: "decline", retry: 30000, fails: true},
                {tag: "decline, no connection", action: "decline", retry: 0, fails: true},
                {tag: "accept, no connection", action: "accept", retry: 0, fails: true},
                {tag: "decline succeeds", action: "decline", retry: 0, fails: false}]
    }

    function test_aFailedAnswerToAnInvitationThatLeftLingers(data) {
        app.navigateTo("HomeScreen.qml")
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        var readState = screen.item.readState
        var sweep = findChild(screen.item, "challengeSweepTimer")
        verify(app.respondToChallenge(data.action, "blitz001"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(!readState.challengeSweepLinger.running, "not while the answer is under way")
        if (data.fails) {
            var failure = {type: "ChallengeActionFailed", challenge_id: "blitz001", request_id: request.request_id,
                           message: data.retry > 0 ? "Lichess is limiting requests." : "Couldn't reach Lichess."}
            if (data.retry > 0) failure.retry_after_ms = data.retry
            endpoint.reply(failure)
        } else {
            endpoint.reply({type: "ChallengeDeclined", challenge_id: "blitz001", request_id: request.request_id})
        }
        endpoint.reply({type: "PendingChallenges", challenges: []})
        compare(readState.challengeSweepLinger.running, data.fails)
        compare(sweep.running, data.fails)
        // The answer's end settles it: a later answer that fails lingers
        // only if a read leaves the invitation out again during it.
        compare(readState.leftWhileAnsweringId, "")
    }

    // The answer can end, or Home open again, on another screen: the
    // invitation waits on its answer in the state Home keeps between
    // visits, and a failure on any screen starts the reads. A read that
    // lists it again during the answer settles it.
    function test_aFailedAnswerAwayFromHomeStillLingers_data() {
        return [{tag: "Home opened again before the failure", failsAway: false, relisted: false},
                {tag: "the failure on another screen", failsAway: true, relisted: false},
                {tag: "listed again before the failure", failsAway: false, relisted: true}]
    }

    function test_aFailedAnswerAwayFromHomeStillLingers(data) {
        app.navigateTo("HomeScreen.qml")
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        verify(app.respondToChallenge("decline", "blitz001"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(!screen.item.readState.challengeSweepLinger.running)
        app.navigateTo("SettingsScreen.qml")
        var failure = {type: "ChallengeActionFailed", challenge_id: "blitz001", request_id: request.request_id,
                       message: "Couldn't reach Lichess."}
        if (data.failsAway) endpoint.reply(failure)
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "PendingChallenges", challenges: data.relisted ? [blitz] : [], cached: !data.relisted})
        if (!data.failsAway) endpoint.reply(failure)
        var linger = screen.item.readState.challengeSweepLinger
        var sweep = findChild(screen.item, "challengeSweepTimer")
        if (data.relisted) {
            // Listed again, it is swept as listed, and its leaving later
            // starts the linger as any listed invitation's does.
            verify(!linger.running)
            verify(sweep.running)
            return
        }
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(linger.running)
        verify(sweep.running)
    }

    // Signing out forgets the answer an invitation left a read during: a
    // late failure starts no linger, nor does the next account's failed answer.
    function test_signingOutForgetsTheInvitationThatLeftDuringItsAnswer() {
        app.navigateTo("HomeScreen.qml")
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        verify(app.respondToChallenge("decline", "blitz001"))
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "PendingChallenges", challenges: []})
        var readState = screen.item.readState
        compare(readState.leftWhileAnsweringId, "blitz001")
        endpoint.reply({type: "SignedOut", token_revoked: true})
        compare(readState.leftWhileAnsweringId, "")
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "blitz001", request_id: request.request_id,
                        message: "Couldn't reach Lichess."})
        verify(!readState.challengeSweepLinger.running)
        endpoint.reply({type: "TokenVerified", username: "player"})
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        verify(app.respondToChallenge("decline", "blitz001"))
        request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "blitz001", request_id: request.request_id,
                        message: "Couldn't reach Lichess."})
        verify(!readState.challengeSweepLinger.running)
    }

    // Another account signing in while Home is open gets a Home of its own:
    // the old account's invitations are neither shown nor taken as left.
    function test_anotherAccountsHomeStartsAfresh() {
        app.navigateTo("HomeScreen.qml")
        var oldHome = screen.item
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        compare(oldHome.realTimeInvitationIds, ["blitz001"])
        endpoint.reply({type: "TokenVerified", username: "other"})
        var home = screen.item
        verify(home !== oldHome)
        compare(home.pendingChallenges.length, 0)
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(!home.readState.challengeSweepLinger.running)
        verify(!findChild(home, "challengeSweepTimer").running)
        // The same account verified again keeps its open Home.
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        endpoint.reply({type: "TokenVerified", username: "other"})
        verify(screen.item === home)
        compare(home.realTimeInvitationIds, ["blitz001"])
    }

    // A correspondence board after 1.e4 (Black to move) and after 1...e5.
    function afterE4State() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        return correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: [],
            last_move: ["e2", "e4"], position_history: [startFen, afterE4], move_history: ["e4"]})
    }
    function afterE5State() {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        return correspondenceState("corrA", {fen: afterE5, last_move: ["e7", "e5"],
            position_history: [startFen, afterE4, afterE5], move_history: ["e4", "e5"]})
    }

    // A read sent after the turn moved on has it, so its cache keeps its
    // time left, through the board's reread on a reconnect, a snapshot the
    // game stream sends again, or an account event while Home reads.
    function test_aReadAfterTheTurnMovedOnKeepsItsTimeLeft_data() {
        return [{tag: "a reconnect on the board", board: true}, {tag: "an event while Home reads", board: false}]
    }

    function test_aReadAfterTheTurnMovedOnKeepsItsTimeLeft(data) {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA"))
        endpoint.reply(afterE4State())
        endpoint.reply(afterE5State())
        var fresh = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 262800,
                     fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR", color: "white", last_move: "e7e5"}
        if (data.board) {
            var before = latestHomeRequest()
            endpoint.reply({type: "AccountEventsResumed"})
            verify(latestHomeRequest() > before, "the board reads the list again")
            endpoint.reply(afterE5State())
            endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [fresh]})
            app.navigateTo("HomeScreen.qml")
        } else {
            app.navigateTo("HomeScreen.qml")
            endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                            cached_games: {games: [listA], age_ms: 1000}})
            endpoint.reply({type: "HomeGameUpdated", game: fresh})
            endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [fresh]})
            compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 3d 1h left")
            app.navigateTo("SettingsScreen.qml")
            app.navigateTo("HomeScreen.qml")
        }
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is down",
                        cached_games: {games: [fresh], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 3d 0h left")
    }

    // An account event's row joins the backend's cached list with its own
    // age, newer than any turn seen on the board before it.
    function test_aCachedRowFromAnAccountEventKeepsItsTimeLeft() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        endpoint.reply(correspondenceState("corrA"))
        endpoint.reply(afterE4State())
        endpoint.reply(afterE5State())
        app.navigateTo("SettingsScreen.qml")
        var fresh = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 262800,
                     fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR", color: "white", last_move: "e7e5"}
        endpoint.reply({type: "HomeGameUpdated", game: fresh})
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [Object.assign({}, fresh, {correspondence_age_ms: 1000})], age_ms: 60000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move · 3d 0h left")
    }

    // A board whose side is unverified, or that awaits its final position,
    // says nothing of whose move it is in the account's games.
    function test_aBoardWithoutAKnownTurnLeavesTheAccountsTurn_data() {
        return [{tag: "side unverified", listed: true, extra: {your_color_unverified: true, turn: "black"}},
                {tag: "awaiting its final position", listed: false, extra: {awaiting_final_position: true}}]
    }

    function test_aBoardWithoutAKnownTurnLeavesTheAccountsTurn(data) {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(),
                        ongoing_games: [{game_id: "a", is_my_turn: data.listed}]})
        app.openGame("a")
        endpoint.reply(Object.assign(boardState("a"), data.extra))
        compare(accountGames(), [data.listed ? "a*" : "a"])
    }

    // An account event without a position at the same turn keeps the one
    // a board showed, which still moves an older cached row on.
    function test_anEventWithoutAPositionKeepsTheBoardsPosition() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        endpoint.reply(afterE5State())
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "corrA", is_my_turn: true, speed: "correspondence"}})
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest(),
                        cached_games: {games: [listA], age_ms: 1000}})
        var row = screen.item.ongoingGames[0]
        compare(row.fen, "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR")
        compare(row.last_move, "e7e5")
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move")
    }

    // Moves made elsewhere can bring the turn back before the board shows
    // any: its newer position moves the cached row on all the same.
    function test_aNewerPositionAtTheSameTurnDropsTheCachedTimeLeft() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800,
                     fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white"}
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [listA]})
        app.openGame("corrA")
        endpoint.reply(afterE5State())
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is limiting requests.",
                        retry_after_ms: 60000, cached_games: {games: [listA], age_ms: 1000}})
        compare(homeRowSummaries(screen.item)[0], "corrA: Your move")
        compare(screen.item.ongoingGames[0].fen, "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR")
        // The list saved for that wait takes a board's newer position too.
        var readState = screen.item.readState
        readState.gamesWait = Object.assign({}, readState.gamesWait, {games: [listA]})
        app.openGame("corrA")
        endpoint.reply(afterE5State())
        compare(readState.gamesWait.games[0].correspondence_seconds_left, undefined)
        compare(readState.gamesWait.games[0].fen, "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR")
    }

    // The few minutes of challenge reads after a real-time invitation leaves
    // go on in a Home opened again.
    function test_challengeReadsAfterAnInvitationLeftOutliveHome() {
        app.navigateTo("HomeScreen.qml")
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        endpoint.reply({type: "PendingChallenges", challenges: [blitz]})
        endpoint.reply({type: "PendingChallenges", challenges: []})
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "PendingChallenges", challenges: []})
        verify(findChild(screen.item, "challengeSweepTimer").running)
        var readState = screen.item.readState
        verify(readState.challengeSweepLinger.running)
        // Signing out ends it with the account's other saved state.
        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(!readState.challengeSweepLinger.running)
    }

    // A board's turn reaches the list saved for a wait while Home is closed.
    function test_aMoveOnTheBoardReachesTheListSavedForAWait() {
        app.navigateTo("HomeScreen.qml")
        var listA = {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800}
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), message: "Lichess is limiting requests.",
                        retry_after_ms: 60000, cached_games: {games: [listA], age_ms: 1000}})
        var readState = screen.item.readState
        verify(readState.gamesWait)
        compare(readState.gamesWait.games[0].is_my_turn, true)
        app.openGame("corrA")
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        endpoint.reply(correspondenceState("corrA", {fen: afterE4, turn: "black", legal_moves: []}))
        compare(readState.gamesWait.games[0].is_my_turn, false)
        app.navigateTo("HomeScreen.qml")
        compare(homeRowSummaries(screen.item)[0], "corrA: Their move")
    }

    function test_refreshAllKeepsTheChallengeFailureCardThroughItsRead_data() {
        return [{tag: "no invitations cached", cached: []},
                {tag: "one invitation cached", cached: [{id: "inv1", challenger: "Owl", board_supported: true}]},
                {tag: "a read already running", cached: [], inFlight: true}]
    }

    // In the backend's order: the kept list is replayed (cached) before a
    // read and before its failure. Neither proves a read succeeded, so the
    // failure's card stays and the rows hold still; a read's own list clears it.
    function test_refreshAllKeepsTheChallengeFailureCardThroughItsRead(data) {
        app.navigateTo("HomeScreen.qml")
        var home = screen.item
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: [{game_id: "steady01", opponent_name: "Steady Owl", is_my_turn: true}]})
        endpoint.reply({type: "ChallengesLoading", loading: true})
        endpoint.reply({type: "PendingChallenges", challenges: data.cached})
        endpoint.reply({type: "ChallengesLoading", loading: false})
        endpoint.reply({type: "ChallengesLoading", loading: true})
        endpoint.reply({type: "PendingChallenges", challenges: data.cached, cached: true})
        endpoint.reply({type: "ChallengesLoadFailed", message: "Couldn't load challenges. Retry when connected."})
        endpoint.reply({type: "ChallengesLoading", loading: false})
        var status = findChild(home, "challengeListStatusCard")
        verify(status.visible, "the failure shows its card")
        if (data.inFlight) endpoint.reply({type: "ChallengesLoading", loading: true})
        var before = endpoint.sentMessages.length
        findChild(home, "homeRefreshButton").clicked()
        var sent = endpoint.sentMessages.slice(before).filter(function(m) { return m.type === "RequestChallenges" })
        compare(sent.length, 1)
        if (data.inFlight || sent[0].replay_cached === true)
            endpoint.reply({type: "PendingChallenges", challenges: data.cached, cached: true})
        endpoint.reply({type: "ChallengesLoading", loading: true})
        verify(status.visible, "the failure's card stays through the read")
        endpoint.reply({type: "PendingChallenges", challenges: data.cached, cached: true})
        endpoint.reply({type: "ChallengesLoadFailed", message: "Couldn't load challenges. Retry when connected."})
        endpoint.reply({type: "ChallengesLoading", loading: false})
        verify(status.visible)
        // The next read answers: its list clears the failure.
        endpoint.reply({type: "ChallengesLoading", loading: true})
        endpoint.reply({type: "PendingChallenges", challenges: data.cached})
        endpoint.reply({type: "ChallengesLoading", loading: false})
        verify(!status.visible, "a read's own list clears the failure")
    }

    function test_ordinaryChallengeReadKeepsLoadingAcrossSnapshotAndNavigation() {
        app.navigateTo("HomeScreen.qml")
        var cached = [{id: "invite01", challenger: "Clock Owl"}]
        endpoint.reply({type: "PendingChallenges", challenges: cached})
        endpoint.reply({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
        var home = screen.item
        var status = findChild(home, "challengeListStatusCard")
        var retry = findChild(status, "retryChallengesButton")
        verify(retry.visible)
        retry.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "RequestChallenges"})
        endpoint.reply({type: "ChallengesLoading", loading: true})
        compare(status.title, "Refreshing challenges")
        compare(findChild(status, "challengeListWaitMessage").text, "Showing the last loaded challenges.")
        verify(findChild(home, "homeDeclineChallenge").enabled)
        var sent = endpoint.sentMessages.length
        home.refreshChallenges()
        compare(endpoint.sentMessages.length, sent)

        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        home = screen.item
        status = findChild(home, "challengeListStatusCard")
        compare(status.title, "Refreshing challenges")
        endpoint.reply({type: "PendingChallenges", challenges: []})
        // The answer settles the card; the read's end changes nothing more.
        verify(!status.visible)
        endpoint.reply({type: "ChallengesLoading", loading: false})
        verify(!status.visible)
        // An ordinary read, with nothing wrong, shows no card at all: one
        // runs on every Home visit and challenge event.
        endpoint.reply({type: "ChallengesLoading", loading: true})
        verify(!status.visible)
        endpoint.reply({type: "ChallengesLoading", loading: false})

        endpoint.reply({type: "ChallengesLoading", loading: true})
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "TokenVerified", username: "other-account"})
        verify(!app.challengesLoading)
        verify(!findChild(screen.item, "challengeListStatusCard").visible)
    }

    function test_invitationCooldownRestoresBeforeHomeLoads_data() {
        return test_invitationCooldownPausesBothActionsAndSurvivesHomeRemount_data()
    }

    function test_invitationCooldownRestoresBeforeHomeLoads(data) {
        endpoint.reply({type: "ChallengeActionCooldown", retry_after_ms: 59500, wait_reason: data.wait_reason})
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "invite01", challenger: "Player"}]})
        var notice = findChild(screen.item, "challengeActionCooldownNotice")
        verify(notice.visible)
        compare(notice.text, data.notice)
        verify(!findChild(screen.item, "homeAcceptChallenge").enabled)
    }

    function test_pendingAcceptSurvivesHomeRemountWithoutOpeningTheBoard() {
        app.navigateTo("HomeScreen.qml")
        var incoming = {id: "accepted-later", challenger: "Player"}
        endpoint.reply({type: "PendingChallenges", challenges: [incoming]})
        screen.item.submitChallengeAction("accept", incoming.id)
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        app.navigateTo("SettingsScreen.qml")
        app.navigateTo("HomeScreen.qml")
        compare(screen.item.pendingChallengeId, incoming.id)
        verify(findChild(screen.item, "pendingInvitationStatus").visible)
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: []})
        endpoint.reply({type: "PendingChallenges", challenges: [incoming]})
        var sent = endpoint.sentMessages.length
        screen.item.submitChallengeAction("decline", incoming.id)
        compare(endpoint.sentMessages.length, sent)

        endpoint.reply({type: "ChallengeDeclined", challenge_id: incoming.id, request_id: request})
        compare(screen.item.pendingChallengeId, incoming.id)
        compare(screen.item.pendingChallenges.length, 1)
        endpoint.reply({type: "ChallengeAccepted", game_id: incoming.id, request_id: request})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        compare(screen.item.pendingChallengeId, "")
        compare(screen.item.pendingChallenges.length, 0)
        tryVerify(function() { return endpoint.sentMessages.length === sent + 1 })
        compare(endpoint.sentMessages[sent].type, "RequestHome")
        verify(endpoint.sentMessages[sent].games_only)
        endpoint.reply({type: "HomeState", request_id: endpoint.sentMessages[sent].request_id,
                        ongoing_games: [{game_id: incoming.id, is_my_turn: true}]})
        compare(screen.item.ongoingGames[0].game_id, incoming.id)
        endpoint.reply({type: "PendingChallenges", challenges: [incoming]})
        compare(screen.item.pendingChallenges.length, 0)
    }

    function test_lateInvitationReplyRespectsSettingsAndSignOut() {
        app.navigateTo("HomeScreen.qml")
        screen.item.submitChallengeAction("accept", "background")
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "ChallengeAccepted", game_id: "background", request_id: first})
        verify(String(screen.source).endsWith("SettingsScreen.qml"))
        compare(app.pendingInvitation, null)

        app.navigateTo("HomeScreen.qml")
        screen.item.submitChallengeAction("decline", "prior-account")
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "prior-account", request_id: second})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        endpoint.reply({type: "TokenVerified", username: "different"})
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "prior-account", request_id: second})
        compare(screen.item.pendingChallengeId, "")
        compare(app.resolvedChallengeIds.length, 0)
    }

    function test_inputFieldPlaceholderTracksEditing_data() {
        return [
            {tag: "username light", dark: false, password: false},
            {tag: "username dark", dark: true, password: false},
            {tag: "token light", dark: false, password: true},
            {tag: "token dark", dark: true, password: true}
        ]
    }

    function test_inputFieldPlaceholderTracksEditing(data) {
        app.darkMode = data.dark
        if (data.password) {
            endpoint.reply({type: "AuthenticationRequired"})
            var login = screen.item
            verify(waitForRendering(login))
            var manual = findChild(login, "manualEntryButton")
            mouseClick(manual, manual.width / 2, manual.height / 2)
        } else {
            app.navigateTo("SeekScreen.qml")
            var seek = screen.item
            verify(waitForRendering(seek))
            seek.selectMode("challenge")
            verify(waitForRendering(seek))
        }
        var field = findChild(screen.item, data.password ? "tokenField" : "usernameField")
        var done = findChild(screen.item, data.password ? "tokenKeyboardDoneButton" : "usernameKeyboardDoneButton")
        var hint = findChild(field, "textFieldPlaceholder")
        verify(hint)
        // The click's frame can already be out, and nothing else changes, so
        // waiting for another one is best-effort (as in tapNewGame).
        waitForRendering(field, 500)
        tryVerify(function() { return hint.visible })
        compare(hint.text, data.password ? "lip_..." : "Lichess username")
        compare(hint.color, field.placeholderTextColor)
        compare(hint.mapToItem(field, 0, 0), Qt.point(field.leftPadding, field.topPadding))
        compare(hint.width, field.width - field.leftPadding - field.rightPadding)
        verify(!hint.truncated)

        mouseClick(field, field.width / 2, field.height / 2)
        verify(field.activeFocus && hint.visible)
        keyClick(Qt.Key_A)
        compare(field.text, "a")
        verify(!hint.visible)
        keyClick(Qt.Key_Backspace)
        compare(field.text, "")
        verify(hint.visible)

        keyClick(Qt.Key_A)
        tryVerify(function() { return done.visible && done.enabled })
        waitForRendering(done, 500)
        mouseClick(done, done.width / 2, done.height / 2)
        verify(!field.activeFocus && !hint.visible)
        compare(field.text, "a")
        if (data.password) verify(field.displayText !== field.text)
        field.clear()
        verify(hint.visible)
    }

    function test_startupRetryKeepsTheSavedSignInFlow() {
        var unverified = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(unverified)
        var authEndpoint = findChild(unverified, "testAppLoadEndpoint")
        var startup = findChild(unverified, "screenLoader")
        var connectivityBar = findChild(unverified, "connectivityBar")
        verify(!connectivityBar.visible)
        compare(connectivityBar.height, 0)
        authEndpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess is unavailable"})
        verify(String(startup.source).endsWith("StartupScreen.qml"))
        compare(startup.item.checkError, "Lichess is unavailable")
        verify(!connectivityBar.visible)
        compare(authEndpoint.sentMessages.length, 0)

        var retry = findChild(startup.item, "retryAuthenticationButton")
        verify(retry.visible)
        retry.clicked()
        compare(authEndpoint.sentMessages.length, 1)
        compare(authEndpoint.sentMessages[0].type, "RetryAuthentication")
        compare(startup.item.checkError, "")
        verify(!retry.visible)

        authEndpoint.reply({type: "TokenVerified", username: "player"})
        verify(String(startup.source).endsWith("HomeScreen.qml"))
        verify(connectivityBar.visible)
        compare(authEndpoint.sentMessages.filter(function(message) {
            return message.type === "RequestSettings"
        }).length, 1)
        authEndpoint.reply({type: "AuthenticationCheckFailed", message: "old error"})
        verify(String(startup.source).endsWith("HomeScreen.qml"))
    }

    function test_startupRestoresDarkModeBeforeSignInAndAcrossScreens() {
        var reopened = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        var reopenedEndpoint = findChild(reopened, "testAppLoadEndpoint")
        var reopenedScreen = findChild(reopened, "screenLoader")
        reopenedEndpoint.reply({type: "SettingsState", dark_mode: true, board_theme: "green", piece_set: "merida"})
        verify(reopenedScreen.item.darkMode)
        reopenedEndpoint.reply({type: "AuthenticationRequired"})
        verify(String(reopenedScreen.source).endsWith("LoginScreen.qml"))
        verify(reopenedScreen.item.darkMode)
        reopenedEndpoint.reply({type: "TokenVerified", username: "player"})
        verify(String(reopenedScreen.source).endsWith("HomeScreen.qml"))
        verify(reopenedScreen.item.darkMode)
        verify(!reopenedEndpoint.sentMessages.some(function(message) {
            return message.type === "RequestSettings"
        }))

        reopened.openGame("dark-game")
        reopenedEndpoint.reply(boardState("dark-game"))
        verify(reopenedScreen.item.darkMode)
        compare(reopenedScreen.item.boardTheme, "green")
        compare(reopenedScreen.item.pieceSet, "merida")
        reopened.openGameReview("dark-game", {game_id: "dark-game"})
        var request = reopenedEndpoint.sentMessages[reopenedEndpoint.sentMessages.length - 1]
        reopenedEndpoint.reply({type: "GameMoves", request_id: request.request_id,
                               fens: [startFen], moves: []})
        verify(reopenedScreen.item.darkMode)
        compare(reopenedScreen.item.boardTheme, "green")
        compare(reopenedScreen.item.pieceSet, "merida")
    }

    function test_profileWaitSurvivesChangingSignInMethodsWithoutAutomaticRetry_data() {
        return [
            {tag: "rate limit", message: "Lichess limited sign-in requests."},
            {tag: "maintenance", message: "Lichess sign-in is temporarily unavailable."}
        ]
    }

    function test_profileWaitSurvivesChangingSignInMethodsWithoutAutomaticRetry(data) {
        var checking = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        verify(checking)
        var auth = findChild(checking, "testAppLoadEndpoint")
        var loader = findChild(checking, "screenLoader")
        var timer = findChild(checking, "signInCooldown")
        var message = data.message
        auth.reply({type: "AuthenticationCheckFailed", message: message, retry_after_ms: 5000000000})
        compare(loader.item.checkError, message)
        compare(timer.interval, 2147483647)
        var deadline = timer.retryAt
        // As when it fires at Qt's limit, that long after it was armed.
        timer.sampledAt -= timer.interval
        timer.triggered()
        verify(timer.running)
        compare(timer.retryAt, deadline)
        var retry = findChild(loader.item, "retryAuthenticationButton")
        verify(retry.visible && !retry.enabled)
        retry.clicked()
        compare(auth.sentMessages.length, 0)

        findChild(loader.item, "differentSignInButton").clicked()
        var login = loader.item
        verify(login.signInCoolingDown)
        compare(login.statusText(), message)
        compare(auth.sentMessages.length, 0)
        login.showManualEntry()
        var token = findChild(login, "tokenField")
        var save = findChild(login, "saveTokenButton")
        token.text = "synthetic-test-token"
        verify(!save.enabled)
        compare(findChild(login, "tokenErrorText").text, message)
        login.saveToken()
        compare(auth.sentMessages.length, 0)

        timer.retryAt = Date.now() + 50
        tryCompare(save, "enabled", true)
        compare(auth.sentMessages.length, 0)
        save.clicked()
        var attempt = auth.sentMessages.slice(-1)[0]
        compare(attempt.type, "SaveToken")
        auth.reply({type: "LoginFailed", request_id: attempt.request_id + 1,
                    reason: message, retry_after_ms: 120000})
        verify(!timer.running && login.manualPending)
        auth.reply({type: "LoginFailed", request_id: attempt.request_id,
                    reason: message, retry_after_ms: 120000})
        verify(timer.running && !save.enabled)
        compare(timer.message, message, "a sign-in screen opened during the wait says why")
        compare(token.text, "synthetic-test-token")

        timer.retryAt = Date.now() + 50
        tryCompare(save, "enabled", true)
        compare(auth.sentMessages.length, 1)
    }

    function test_darkModeToggleSavesAndUsesPersistedAppearanceOnFailure() {
        endpoint.reply({type: "SettingsState", dark_mode: false, board_theme: "green", piece_set: "merida"})
        app.navigateTo("SettingsScreen.qml")
        var settings = screen.item
        var toggle = findChild(settings, "darkModeSetting")
        var button = findChild(toggle, "settingsToggleButton")
        verify(waitForRendering(settings))
        var sent = endpoint.sentMessages.length
        mouseClick(button, button.width / 2, button.height / 2)
        verify(toggle.value)
        compare(endpoint.sentMessages.length, sent + 1)
        var save = endpoint.sentMessages[sent]
        compare(save.type, "SaveSettings")
        compare(save.dark_mode, true)
        compare(save.board_theme, "green")
        compare(save.piece_set, "merida")

        app.openGame("settings-save-board")
        endpoint.reply(boardState("settings-save-board"))
        verify(screen.item.darkMode)
        sent = endpoint.sentMessages.length
        endpoint.reply({type: "SettingsSaveFailed", request_id: save.request_id,
                        message: "Storage unavailable", dark_mode: false,
                        board_theme: "green", piece_set: "merida"})
        compare(endpoint.sentMessages.length, sent)
        verify(!screen.item.darkMode)
        app.navigateTo("SettingsScreen.qml")
        settings = screen.item
        verify(!findChild(settings, "darkModeSetting").value)
        compare(settings.boardTheme, "green")
        compare(settings.pieceSet, "merida")
        compare(settings.saveError, "Storage unavailable")
        findChild(settings, "dismissSettingsSaveErrorButton").clicked()
        compare(settings.saveError, "")
    }

    // Every switch on Settings changes its own setting, saves the whole set
    // with only that field changed, and shows the change when Settings opens
    // again.
    function test_eachSettingsSwitchSavesItsOwnSetting_data() {
        return [
            {tag: "minimal highlights", control: "minimalHighlightsSetting", property: "minimalHighlights", field: "minimal_highlights"},
            {tag: "coordinates", control: "coordinatesSetting", property: "showCoordinates", field: "show_coordinates"},
            {tag: "captured pieces", control: "capturedPiecesSetting", property: "showCapturedPieces", field: "show_captured_pieces"},
            {tag: "last move", control: "lastMoveSetting", property: "highlightLastMove", field: "highlight_last_move"},
            {tag: "premoves", control: "premovesSetting", property: "premovesEnabled", field: "premoves_enabled"},
            {tag: "live clock", control: "liveClockSetting", property: "liveClockEnabled", field: "live_clock_enabled"},
            {tag: "confirm resign", control: "confirmResignSetting", property: "confirmResign", field: "confirm_resign"},
        ]
    }

    function test_eachSettingsSwitchSavesItsOwnSetting(data) {
        app.navigateTo("SettingsScreen.qml")
        var toggle = findChild(screen.item, data.control)
        verify(toggle)
        var before = app[data.property]
        compare(toggle.value, before)
        var sent = endpoint.sentMessages.length
        toggle.toggled()
        compare(app[data.property], !before)
        compare(toggle.value, !before)
        compare(endpoint.sentMessages.length, sent + 1)
        var save = endpoint.sentMessages[sent]
        compare(save.type, "SaveSettings")
        var fields = ["minimal_highlights", "show_coordinates", "show_captured_pieces", "highlight_last_move",
                      "premoves_enabled", "live_clock_enabled", "confirm_resign"]
        var properties = ["minimalHighlights", "showCoordinates", "showCapturedPieces", "highlightLastMove",
                          "premovesEnabled", "liveClockEnabled", "confirmResign"]
        for (var i = 0; i < fields.length; ++i)
            compare(save[fields[i]], app[properties[i]], fields[i])
        compare(save[data.field], !before)
        // Back the other way.
        toggle.toggled()
        compare(app[data.property], before)
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1][data.field], before)
        toggle.toggled()
        app.navigateTo("GameHistoryScreen.qml")
        app.navigateTo("SettingsScreen.qml")
        compare(findChild(screen.item, data.control).value, !before)
    }

    // Premoves and resign confirmation from Lichess reach a board whenever
    // they arrive: before it opens (History holds neither) and while it is
    // showing.
    function test_premoveAndResignSettingsReachTheBoardWheneverTheyArrive() {
        endpoint.reply({type: "SettingsState", premoves_enabled: false, confirm_resign: true})
        compare(app.premovesEnabled, false)
        compare(app.confirmResign, true)
        app.openGame("selected")
        endpoint.reply(boardState("selected"))
        var board = screen.item
        compare(board.premovesEnabled, false)
        compare(board.confirmResign, true)
        endpoint.reply({type: "SettingsState", premoves_enabled: true, confirm_resign: false})
        compare(board.premovesEnabled, true)
        compare(board.confirmResign, false)
        endpoint.reply({type: "SettingsState", premoves_enabled: false, confirm_resign: true})
        compare(board.premovesEnabled, false)
        compare(board.confirmResign, true)
    }

    function test_settingsRepliesCannotEraseNewerEdits_data() {
        return [{tag: "request IDs", scoped: true}, {tag: "legacy ordered replies", scoped: false}]
    }

    function test_settingsRepliesCannotEraseNewerEdits(data) {
        endpoint.reply({type: "SettingsState", board_theme: "brown", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        app.setBoardTheme("green")
        var first = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        app.setPieceSet("merida")
        var second = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        verify(first.request_id < second.request_id)

        function acknowledge(save) {
            var packet = Object.assign({}, save, {type: "SettingsState"})
            if (!data.scoped) {
                delete packet.request_id
                delete packet.dark_mode
            }
            endpoint.reply(packet)
        }

        acknowledge(first)
        compare(screen.item.pieceSet, "merida")
        app.setShowCoordinates(false)
        var third = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(third.piece_set, "merida")
        compare(third.show_coordinates, false)
        if (data.scoped) {
            endpoint.reply({type: "SettingsState", board_theme: "brown", piece_set: "cburnett"})
            endpoint.reply(Object.assign({}, first, {
                type: "SettingsSaveFailed", request_id: second.request_id, message: "Stale failure"
            }))
        } else {
            endpoint.reply({type: "ErrorMsg", message: "failed to save settings: stale failure"})
        }
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)
        compare(screen.item.saveError, "")
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], third)
        acknowledge(third)
        if (data.scoped) acknowledge(second)
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)
    }

    // Before any settings reply nothing is being saved, so settings from
    // Lichess that come first show at once.
    function test_settingsFromLichessBeforeAnyReplyShow() {
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "SettingsState", from_lichess: true, board_theme: "blue", piece_set: "merida"})
        compare(screen.item.boardTheme, "blue")
        compare(screen.item.pieceSet, "merida")
    }

    // Settings that arrive while a screen without the board's choices shows
    // (History here) change the app's choices and touch no property the
    // screen lacks.
    function test_settingsOnAnotherScreenTouchOnlyItsOwnChoices() {
        failOnWarning(/non-existent property|TypeError/)
        verify(!screen.item.hasOwnProperty("autoQueen"))
        endpoint.reply({type: "SettingsState", from_lichess: true, auto_queen: "always", confirm_moves: "always"})
        compare(app.autoQueen, "always")
        compare(app.confirmMoves, "always")
    }

    // Until settings load, the app holds the backend's own defaults: a save
    // made first changes nothing the user did not touch.
    function test_aSaveBeforeSettingsLoadKeepsTheDefaults() {
        app.setBoardTheme("green")
        var save = Object.assign({}, endpoint.sentMessages[endpoint.sentMessages.length - 1])
        compare(save.type, "SaveSettings")
        delete save.request_id
        compare(save, {type: "SaveSettings", dark_mode: false, auto_queen: "premove", confirm_moves: "correspondence",
                       minimal_highlights: false, premoves_enabled: true, live_clock_enabled: true,
                       board_theme: "green", piece_set: "cburnett", show_coordinates: true,
                       show_captured_pieces: true, highlight_last_move: true, confirm_resign: false})
    }

    // Settings a first sign-in starts from the account's Lichess preferences
    // answer no request: they show when nothing is being saved, and a save on
    // its way, which replaces them on disk, keeps its own reply.
    function test_settingsFromLichessYieldToASaveOnItsWay_data() {
        return [{tag: "request IDs", scoped: true}, {tag: "legacy ordered replies", scoped: false}]
    }

    function test_settingsFromLichessYieldToASaveOnItsWay(data) {
        endpoint.reply({type: "SettingsState", board_theme: "brown", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "SettingsState", from_lichess: true, board_theme: "blue", piece_set: "merida",
                        show_coordinates: false})
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)

        app.setBoardTheme("green")
        var save = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        endpoint.reply({type: "SettingsState", from_lichess: true, board_theme: "mono", piece_set: "chessnut",
                        show_coordinates: true})
        compare(screen.item.boardTheme, "green")
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)
        var reply = Object.assign({}, save, {type: "SettingsState"})
        if (!data.scoped) delete reply.request_id
        endpoint.reply(reply)
        compare(screen.item.boardTheme, "green")
        compare(screen.item.pieceSet, "merida")
        // The save's reply was taken as its own: a later read applies.
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "chessnut"})
        compare(screen.item.pieceSet, "chessnut")
    }

    // An older backend's failed save stays said once its readback shows
    // what was kept.
    function test_aFailedLegacySaveIsStillSaidAfterItsReadback() {
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        app.setPieceSet("merida")
        endpoint.reply({type: "ErrorMsg", message: "failed to save settings: storage unavailable"})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestSettings")
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        compare(screen.item.pieceSet, "cburnett", "the readback shows what was kept")
        compare(screen.item.saveError, "failed to save settings: storage unavailable")
    }

    // An older backend's save failure with no save on its way (a repeat
    // of one already said) asks for no readback.
    function test_aLegacySaveFailureWithNoSaveOnItsWayAsksForNoReadback() {
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "ErrorMsg", message: "failed to save settings: storage unavailable"})
        compare(endpoint.sentMessages.length, sent)
        compare(app.settingsSaveError, "")
    }

    // An untagged reply nothing asked for (a startup snapshot that lands
    // after the sign-in read went) leaves the count of replies owed whole,
    // so a later stale readback is still not taken as an edit's.
    function test_anUnaskedSettingsReplyLeavesTheRepliesOwedWhole() {
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        app.setPieceSet("merida")
        endpoint.reply({type: "ErrorMsg", message: "failed to save settings: storage unavailable"})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestSettings")
        app.setShowCoordinates(false)
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        compare(screen.item.pieceSet, "merida", "the readback is older than the edit")
        verify(!screen.item.showCoordinates)
    }

    // A reply without a setting (an older backend's) takes that setting's
    // default, not the value it had.
    function test_aSettingAReplyLeavesOutTakesItsDefault() {
        endpoint.reply({type: "SettingsState", minimal_highlights: true, live_clock_enabled: false,
                        show_coordinates: false, show_captured_pieces: false, highlight_last_move: false})
        verify(app.minimalHighlights)
        verify(!app.liveClockEnabled)
        verify(!app.showCoordinates)
        verify(!app.showCapturedPieces)
        verify(!app.highlightLastMove)
        endpoint.reply({type: "SettingsState", board_theme: "brown"})
        verify(!app.minimalHighlights)
        verify(app.liveClockEnabled)
        verify(app.showCoordinates)
        verify(app.showCapturedPieces)
        verify(app.highlightLastMove)
    }

    function test_legacySettingsReadbackYieldsToANewerEdit() {
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        app.navigateTo("SettingsScreen.qml")
        app.setPieceSet("merida")
        // Another backend error is not the save's.
        var sent = endpoint.sentMessages.length
        endpoint.reply({type: "ErrorMsg", message: "Lichess closed the game stream."})
        compare(endpoint.sentMessages.length, sent)
        compare(screen.item.saveError, "")
        endpoint.reply({type: "ErrorMsg", message: "failed to save settings: storage unavailable"})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestSettings")
        compare(screen.item.saveError, "failed to save settings: storage unavailable")
        app.setShowCoordinates(false)
        var next = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        endpoint.reply({type: "SettingsState", board_theme: "green", piece_set: "cburnett"})
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)
        var acknowledged = Object.assign({}, next, {type: "SettingsState"})
        delete acknowledged.request_id
        endpoint.reply(acknowledged)
        compare(screen.item.pieceSet, "merida")
        verify(!screen.item.showCoordinates)
        compare(screen.item.saveError, "")
    }

    function test_onlyTheCurrentSignInCanBeCommitted() {
        endpoint.reply({type: "AuthenticationRequired"})
        var login = screen.item
        var qr = login.signInRequestId
        verify(qr > 0)
        endpoint.reply({type: "LoginChallenge", request_id: qr, qr_size: 1, qr_rows: ["1"]})
        endpoint.reply({type: "LoginVerifying", request_id: qr})
        login.showManualEntry()
        var count = endpoint.sentMessages.length
        endpoint.reply({type: "LoginCompleted"})
        endpoint.reply({type: "SignInReady", request_id: qr})
        compare(endpoint.sentMessages.length, count)
        verify(login.manualEntry)

        findChild(login, "tokenField").text = "synthetic-fixture-token"
        login.saveToken()
        var manual = login.signInRequestId
        verify(manual > qr)
        endpoint.reply({type: "SignInReady", request_id: manual})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CompleteSignIn", request_id: manual})
        endpoint.reply({type: "TokenVerified", username: "old", request_id: qr})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        endpoint.reply({type: "TokenVerified", username: "player", request_id: manual})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        compare(app.username, "player")
    }

    function test_savedTokenErrorSurvivesQrPreparation() {
        var reason = "Create a Lichess token with Board play (board:play) permission."
        endpoint.reply({type: "TokenInvalid", reason: reason})
        var login = screen.item
        var qr = login.signInRequestId
        verify(qr > 0)
        endpoint.reply({type: "LoginChallenge", request_id: qr, qr_size: 1, qr_rows: ["1"]})
        verify(login.showingQr)
        var notice = findChild(login, "savedSignInErrorText")
        verify(notice.visible)
        compare(notice.text, reason)

        login.showManualEntry()
        verify(notice.visible)
        findChild(login, "tokenField").text = "synthetic-fixture-token"
        login.saveToken()
        verify(!notice.visible)
        var request = login.signInRequestId
        endpoint.reply({type: "LoginFailed", request_id: request, reason: reason})
        var tokenError = findChild(login, "tokenErrorText")
        verify(tokenError.visible)
        compare(tokenError.text, reason)
        verify(!app.hasToken)
    }

    // A reloaded app is told of the sign-in wait its last run was given,
    // before the sign-in screen opens: the token page waits it out and says
    // why, then lets the player sign in.
    function test_aReloadedTokenPageWaitsOutTheSignInWait() {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "SignInOptions", qr_available: false})
        endpoint.reply({type: "SignInCooldown", retry_after_ms: 800, message: "Lichess limited sign-in requests."})
        endpoint.reply({type: "AuthenticationRequired"})
        var login = screen.item
        verify(login.showingTokenEntry)
        verify(login.signInCoolingDown)
        verify(!findChild(login, "saveTokenButton").enabled)
        compare(login.tokenNoticeText, "Lichess limited sign-in requests.")
        var sent = endpoint.sentMessages.length
        findChild(login, "tokenField").text = "synthetic-fixture-token"
        login.saveToken()
        compare(endpoint.sentMessages.length, sent)
        tryVerify(function() { return !login.signInCoolingDown }, 3000)
        verify(findChild(login, "saveTokenButton").enabled)
        compare(login.tokenNoticeText, "")
    }

    // On the tablet, the code page waits too, rather than ask for a code
    // Lichess would refuse; the reason names an outage as one.
    function test_aReloadedCodePageWaitsOutTheSignInWait() {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "SignInCooldown", retry_after_ms: 60000,
                        message: "Lichess sign-in is temporarily unavailable."})
        endpoint.reply({type: "AuthenticationRequired"})
        var login = screen.item
        verify(login.signInCoolingDown)
        verify(!endpoint.sentMessages.some(function(message) { return message.type === "StartLogin" }))
        compare(login.slotHeading(), "Lichess asked to wait")
        compare(login.statusText(), "Lichess sign-in is temporarily unavailable.")
    }

    // A replayed sign-in checks no network: the bar's dot starts hollow,
    // whatever the signed-out session last knew.
    function test_aReplayedSignInStartsItsConnectionUnknown() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: []})
        verify(app.online)
        endpoint.reply({type: "AuthenticationRequired"})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(app.hasToken)
        verify(!app.online)
        compare(app.connectivityLabel(false), "Connecting…")
        verify(findChild(app, "topBarStatusDot").border.width > 0, "a hollow ring")
    }

    // Sign-in replies are the sign-in screen's alone: one that turns up
    // while signed in, even with no request number, holds no next sign-in.
    function test_aSignInReplyWhileSignedInHoldsNoNextSignIn() {
        app.navigateTo("HomeScreen.qml")
        verify(app.hasToken)
        var timer = findChild(app, "signInCooldown")
        endpoint.reply({type: "LoginFailed", reason: "Lichess limited sign-in requests.", retry_after_ms: 60000})
        verify(!timer.running)
        compare(timer.message, "")
    }

    // A wait that holds only the account that met it leaves sign-in open:
    // a reloaded app asks for a code and takes a token, and that account's
    // refusal says why without holding the next try, another account's.
    function test_anAccountsOwnSignInWaitLeavesSignInOpen() {
        app = createTemporaryObject(Qt.createComponent("../ui/main.qml"), this)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        var timer = findChild(app, "signInCooldown")
        var reason = "Lichess limited requests for this account."
        endpoint.reply({type: "SignInCooldown", retry_after_ms: 60000, account_only: true, message: reason})
        endpoint.reply({type: "AuthenticationRequired"})
        var login = screen.item
        verify(!timer.running && !login.signInCoolingDown)
        verify(endpoint.sentMessages.some(function(message) { return message.type === "StartLogin" }))

        login.showManualEntry()
        var token = findChild(login, "tokenField")
        var save = findChild(login, "saveTokenButton")
        token.text = "synthetic-fixture-token"
        login.saveToken()
        var attempt = endpoint.sentMessages.slice(-1)[0]
        compare(attempt.type, "SaveToken")
        endpoint.reply({type: "LoginFailed", request_id: attempt.request_id, account_only: true,
                        reason: reason, retry_after_ms: 60000})
        verify(!timer.running && !login.signInCoolingDown)
        compare(findChild(login, "tokenErrorText").text, reason)
        token.text = "synthetic-other-fixture-token"
        verify(save.enabled)
        save.clicked()
        var next = endpoint.sentMessages.slice(-1)[0]
        compare(next.type, "SaveToken")
        verify(next.request_id !== attempt.request_id)
    }

    function test_tokenOnlyAuthStaysInTokenModeAfterSignOut() {
        function qrRequests() {
            return Array.prototype.filter.call(endpoint.sentMessages, function(message) {
                return message.type === "StartLogin"
            }).length
        }
        endpoint.reply({type: "SignInOptions", qr_available: false})
        var first = qrRequests()
        endpoint.reply({type: "AuthenticationRequired"})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(qrRequests(), first)
        verify(screen.item.showingTokenEntry && !screen.item.showingScanAlternative)

        findChild(screen.item, "tokenField").text = "synthetic-fixture-token"
        screen.item.saveToken()
        var request = screen.item.signInRequestId
        endpoint.reply({type: "SignInReady", request_id: request})
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1],
                {type: "CompleteSignIn", request_id: request})
        endpoint.reply({type: "TokenVerified", username: "player", request_id: request})
        verify(String(screen.source).endsWith("HomeScreen.qml"))

        endpoint.reply({type: "AuthenticationRequired"})
        compare(qrRequests(), first)
        verify(screen.item.showingTokenEntry && !screen.item.showingScanAlternative)
    }

    function test_logoutDiscardsOldGameRepliesAndClearsAccountData() {
        var abandoned = choose("private-game")
        app.username = "previous-player"
        app.reviewGame = {game_id: "previous-review"}
        app.reviewMoves = ["d4"]
        app.reviewFens = [startFen]

        endpoint.reply({type: "AuthenticationRequired"})
        endpoint.reply(boardState("private-game"))
        replyWithMoves(abandoned, "e4")
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(app.username, "")
        compare(app.reviewGame, null)
        compare(app.reviewMoves.length, 0)
        compare(app.reviewFens.length, 0)
        compare(screen.item.errorMessage, "")
    }

    function test_revokedSessionReturnsFromBoardToSignIn() {
        endpoint.reply({type: "SignInOptions", qr_available: false})
        app.openGame("old-game")
        endpoint.reply(boardState("old-game"))
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        var reason = "Lichess rejected the current sign-in. Sign in again."

        endpoint.reply({type: "TokenInvalid", reason: reason})
        endpoint.reply(boardState("old-game"))
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(app.selectedGameId, "")
        compare(app.username, "")
        verify(!app.hasToken)
        var notice = findChild(screen.item, "savedSignInErrorText")
        verify(notice.visible)
        compare(notice.text, reason)

        findChild(screen.item, "tokenField").text = "replacement_fixture_token"
        screen.item.saveToken()
        var request = screen.item.signInRequestId
        endpoint.reply({type: "SignInReady", request_id: request})
        endpoint.reply({type: "TokenVerified", request_id: request, username: "replacement"})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        compare(app.username, "replacement")
    }

    function signOutFromSettings() {
        app.navigateTo("SettingsScreen.qml")
        var settings = screen.item
        var primary = findChild(findChild(settings, "settingsLogOutAction"), "confirmActionPrimary")
        primary.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "RequestAppInfo")
        primary.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "LogOut"})
        verify(settings.logOutPending)
        // Revocation runs before the reply; Settings stays until then.
        verify(String(screen.source).endsWith("SettingsScreen.qml"))
    }

    // Back is offered only where the screen names somewhere to go: on
    // Settings while a sign-out is under way, or on a live board, it does
    // nothing, even if asked for.
    function test_backDoesNothingWhereTheScreenOffersNone() {
        app.navigateTo("SettingsScreen.qml")
        var settings = screen.item
        settings.logOutPending = true
        compare(settings.navigationBackLabel, "")
        app.navigateBack()
        compare(screen.item, settings)
        settings.logOutPending = false
        compare(settings.navigationBackLabel, "Home")
        app.navigateBack()
        verify(String(screen.source).endsWith("HomeScreen.qml"))

        app.openGame("live0001")
        var live = boardState("live0001")
        live.legal_moves = [{from: "e2", to: "e4", promotion: null, san: "e4"}]
        live.game_stream_connected = true
        endpoint.reply(live)
        var board = screen.item
        compare(board.navigationBackLabel, "")
        app.navigateBack()
        compare(screen.item, board)
    }

    function test_signOutReturnsToSignInOnceTheTokenIsRevoked() {
        signOutFromSettings()
        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        verify(!app.hasToken)
        compare(app.username, "")
        compare(app.authenticationState, "required")
        verify(!findChild(screen.item, "savedSignInErrorText").visible)
        compare(screen.item.savedSignInError, "")
    }

    // New game's remembered setup names the last challenged player; it must
    // not follow the session to the next account that signs in.
    function test_signOutForgetsTheLastNewGameSetup() {
        app.navigateTo("SeekScreen.qml")
        var seek = screen.item
        verify(waitForRendering(seek))
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        app.navigateTo("HomeScreen.qml")
        compare(SeekMemory.recall().username, "Friend_1")
        signOutFromSettings()
        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        compare(SeekMemory.recall(), null)
    }

    function test_unrevokedTokenIsANoteOnSignInNotABlock() {
        endpoint.reply({type: "SignInOptions", qr_available: false})
        signOutFromSettings()
        endpoint.reply({type: "SignedOut", token_revoked: false})
        verify(String(screen.source).endsWith("LoginScreen.qml"))
        verify(!app.hasToken)
        // On the token page the note sits under the form, clear of the keyboard.
        var notice = findChild(screen.item, "signOutNoteText")
        verify(notice.visible)
        verify(!findChild(screen.item, "savedSignInErrorText").visible)
        compare(notice.text, unrevokedNote)
        // Signing in again stays available beside the note, which an
        // attempt keeps: the token is still the player's to revoke.
        verify(screen.item.showingTokenEntry)
        findChild(screen.item, "tokenField").text = "replacement_fixture_token"
        screen.item.saveToken()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "SaveToken")
        compare(notice.text, unrevokedNote)
    }

    readonly property string unrevokedNote: "Signed out. Lichess did not confirm the token was revoked — " +
        "revoke it at lichess.org/account/oauth/token."

    // With a code to scan, the note heads the page; a new code keeps it.
    function test_anUnrevokedNoteOutlastsANewCode() {
        signOutFromSettings()
        endpoint.reply({type: "SignedOut", token_revoked: false})
        var login = screen.item
        verify(!login.showingTokenEntry)
        var notice = findChild(login, "savedSignInErrorText")
        compare(notice.text, unrevokedNote)
        var start = endpoint.sentMessages.filter(function(message) { return message.type === "StartLogin" }).pop()
        endpoint.reply({type: "LoginFailed", request_id: start.request_id,
                        reason: "This reMarkable isn't on a Wi-Fi network yet."})
        login.startLogin()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "StartLogin")
        verify(notice.visible)
        compare(notice.text, unrevokedNote)
        login.showManualEntry()
        verify(!notice.visible)
        compare(findChild(login, "signOutNoteText").text, unrevokedNote)
    }

    // While it signs out the account is already gone: no way back to Home,
    // until a refusal leaves the player signed in.
    function test_backWaitsWhileSigningOut() {
        signOutFromSettings()
        compare(screen.item.navigationBackLabel, "")
        verify(!findChild(app, "topBarBackButton").visible)
        endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        compare(screen.item.navigationBackLabel, "Home")
        verify(findChild(app, "topBarBackButton").visible)
    }

    function test_appInfoReachesOnlyTheScreenShowing() {
        app.navigateTo("SettingsScreen.qml")
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1], {type: "RequestAppInfo"})
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        compare(screen.item.appVersion, "0.1.0")
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.2.0"})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        app.navigateTo("SettingsScreen.qml")
        compare(screen.item.appVersion, "")
    }

    function test_finalBoardOpensWithTheLastMoveAndFrozenClocks() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("g1")
        var finalFen = "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3"
        var finalBoard = {
            type: "BoardState", game_id: "g1", fen: finalFen,
            turn: "white", your_color: "white", in_check: true,
            white_time_ms: 597000, black_time_ms: 598240, initial_clock_ms: 600000,
            last_move: ["d8", "h4"], legal_moves: [],
            move_history: ["f3", "e5", "g4", "Qh4#"],
            position_history: [startFen,
                "rnbqkbnr/pppppppp/8/8/8/5P2/PPPPP1PP/RNBQKBNR b KQkq - 0 1",
                "rnbqkbnr/pppp1ppp/8/4p3/8/5P2/PPPPP1PP/RNBQKBNR w KQkq - 0 2",
                "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2", finalFen],
            outcome: {result: "black", reason: "Checkmate"}
        }
        endpoint.reply(finalBoard)
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        verify(screen.item.gameOver)
        compare(screen.item.fen, finalFen)
        compare(screen.item.lastMove, ["d8", "h4"])
        compare(screen.item.moveHistory[3], "Qh4#")
        compare(screen.item.displayClockFor("white"), 597000)
        compare(screen.item.displayClockFor("black"), 598240)
        verify(!findChild(screen.item, "topPlayerBar").active)
        verify(!findChild(screen.item, "bottomPlayerBar").active)
        verify(screen.item.canNavigateHome)

        endpoint.reply({type: "RatingDiff", game_id: "other", rating_diff: -12})
        compare(screen.item.statusText, "You lost · Checkmate")
        endpoint.reply({type: "RatingDiff", game_id: "g1", rating_diff: -5})
        compare(screen.item.statusText, "You lost · Checkmate · \u22125 rating")
        compare(findChild(screen.item, "gameOverSummary").text,
                "You lost · Checkmate · \u22125 rating")
        endpoint.reply({type: "RatingDiff", game_id: "g1", rating_diff: -5})
        compare(screen.item.statusText, "You lost · Checkmate · \u22125 rating")
        endpoint.reply(boardState("g1"))
        endpoint.reply({type: "MoveRejected", game_id: "g1", reason: "late HTTP reply"})
        verify(screen.item.gameOver)
        compare(screen.item.fen, finalFen)
        compare(screen.item.statusText, "You lost · Checkmate · \u22125 rating")
    }

    function test_terminalResultAndReasonReachGameOverAndReview_data() {
        return [
            {tag: "clock draw on first snapshot", route: "first", result: "draw",
                reason: "Time expired", summary: "Draw", reviewResult: "draw"},
            {tag: "disconnect draw during a game", route: "update", result: "draw",
                reason: "Disconnection", summary: "Draw", reviewResult: "draw"},
            {tag: "insufficient material draw in fallback", route: "fallback", result: "draw",
                reason: "Insufficient material", summary: "Draw", reviewResult: "draw"},
            {tag: "local missed-first-move loss", route: "first", result: "black",
                reason: "First move deadline missed", summary: "You lost", reviewResult: "loss"}
        ]
    }

    function test_terminalResultAndReasonReachGameOverAndReview(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        if (data.route !== "first") endpoint.reply(boardState("finished"))
        if (data.route === "fallback") {
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "finished", review_supported: true,
                            your_color: "white", outcome: {result: data.result, reason: data.reason}})
        } else {
            var finalBoard = boardState("finished")
            finalBoard.outcome = {result: data.result, reason: data.reason}
            endpoint.reply(finalBoard)
        }
        verify(screen.item.gameOver)
        compare(findChild(screen.item, "gameOverSummary").text, data.summary + " · " + data.reason)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var review = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(review.type, "RequestGameMoves")
        endpoint.reply({type: "GameMoves", request_id: review.request_id, moves: [], fens: [startFen]})
        compare(screen.item.game.result, data.reviewResult)
        compare(screen.item.gameDetailsLabel(), data.reason)
    }

    // A final-position notice for a game whose board already shows its end
    // keeps that board, and takes only its rated flag: a Casual game drops
    // the rating line.
    function test_aLateFinalPositionNoticeKeepsTheShownEnd() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        var finalBoard = boardState("finished")
        finalBoard.outcome = {result: "white", reason: "Checkmate", rating_diff: 5}
        endpoint.reply(finalBoard)
        var board = screen.item
        verify(board.gameOver)
        compare(board.statusText, "You won · Checkmate · +5 rating")
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "finished", review_supported: true,
                        your_color: "white", rated: false,
                        outcome: {result: "white", reason: "Checkmate"}})
        verify(board.gameOver)
        verify(!board.finalPositionUnavailable)
        compare(board.fen, startFen)
        compare(board.statusText, "You won · Checkmate")
        compare(findChild(board, "gameOverSummary").text, "You won · Checkmate")
    }

    function test_unavailableFinalPositionKeepsKnownResultAndReview_data() {
        return [{tag: "last loaded position", loaded: true}, {tag: "no position", loaded: false}]
    }

    function test_unavailableFinalPositionKeepsKnownResultAndReview(data) {
        app.openGame(data.loaded ? "finished" : "previous")
        endpoint.reply(boardState(data.loaded ? "finished" : "previous"))
        if (!data.loaded) app.openGame("finished")
        var board = screen.item
        var reply = {type: "FinalPositionUnavailable", game_id: "finished",
                     outcome: {result: "black", reason: "Checkmate"}}
        if (data.loaded) {
            reply.your_color = "white"
            reply.opponent = {name: "Owl", rating: 1750}
            reply.outcome.rating_diff = -5
        }
        endpoint.reply(Object.assign({}, reply, {game_id: "wrong"}))
        verify(!board.gameOver)
        endpoint.reply(reply)
        verify(board.gameOver && board.finalPositionUnavailable)
        verify(!board.awaitingFinalPosition && !board.moveInputAvailable)
        var status = findChild(board, "gameOverSummary")
        var notice = findChild(board, "gameOverFinalPositionNotice")
        verify(notice && notice.visible)
        var view = findChild(board, "viewFinalBoardButton")
        if (data.loaded) {
            compare(status.text, "You lost · Checkmate · \u22125 rating")
            compare(notice.text, "Final position unavailable · showing last loaded position")
            verify(view.visible)
            compare(view.text, "Show last position")
            view.clicked()
            compare(board.fen, startFen)
            var boardNotice = findChild(board, "finalPositionNoticeText")
            verify(boardNotice.visible)
            compare(boardNotice.text, notice.text)
            board.showGameOverDialog = true
        } else {
            compare(status.text, "Black won · Checkmate")
            compare(notice.text, "Final position unavailable")
            compare(board.fen, "")
            compare(board.moveHistory, [])
            verify(!view.visible)
        }

        endpoint.reply(boardState("finished"))
        verify(board.gameOver && board.finalPositionUnavailable)
        compare(board.fen, data.loaded ? startFen : "")
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")
        compare(request.game_id, "finished")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, moves: [], fens: [startFen]})
        compare(screen.item.game.result, data.loaded ? "loss" : "black")
        compare(screen.item.game.your_color, data.loaded ? "white" : null)
        compare(screen.item.game.opponent_name, data.loaded ? "Owl" : null)
        compare(screen.item.gameDetailsLabel(), "Checkmate")
    }

    function test_terminalStreamRefusalStillLetsYouReviewTheFinishedGame_data() {
        return [
            {tag: "finish first", finishFirst: true, loaded: true},
            {tag: "refusal first", finishFirst: false, loaded: true},
            {tag: "previous board was refused", finishFirst: true, loaded: false}
        ]
    }

    function test_terminalStreamRefusalStillLetsYouReviewTheFinishedGame(data) {
        if (!data.loaded) {
            app.openGame("older")
            var older = boardState("older")
            older.your_color = "black"
            older.opponent_player = {name: "Old opponent"}
            endpoint.reply(older)
            endpoint.reply({type: "GameStreamFailed", game_id: "older", message: "Old refusal"})
        }
        app.openGame("finished")
        var board = screen.item
        if (data.loaded) {
            var snapshot = boardState("finished")
            snapshot.opponent_player = {name: "Owl", rating: 1750}
            endpoint.reply(snapshot)
        }
        var finish = {type: "GameFinished", game_id: "finished"}
        var refused = {type: "GameStreamFailed", game_id: "finished", message: "Board unavailable"}
        endpoint.reply(Object.assign({}, data.finishFirst ? refused : finish, {game_id: "older"}))
        endpoint.reply(data.finishFirst ? finish : refused)
        verify(!board.gameOver)
        compare(board.awaitingFinalPosition, data.finishFirst)
        compare(gameMoveRequests().length, 0)
        endpoint.reply(data.finishFirst ? refused : finish)

        verify(board.gameOver && board.finalPositionUnavailable && board.finishedGameSelected)
        verify(!board.awaitingFinalPosition && !board.moveInputAvailable)
        compare(board.gameResult, "")
        compare(findChild(board, "gameOverSummary").text, "Game ended")
        compare(board.liveFen, data.loaded ? startFen : "")
        compare(findChild(board, "viewFinalBoardButton").visible, data.loaded)
        compare(gameMoveRequests().length, 0)
        var review = findChild(board, "reviewFinishedGameButton")
        verify(review.visible && waitForRendering(review))
        // Result buttons take taps once their arming delay has passed.
        tryVerify(function() { return board.resultActionsArmed })
        mouseClick(review, review.width / 2, review.height / 2)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, "finished")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "finished",
                        moves: [], fens: [startFen]})
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, "")
        compare(screen.item.game.your_color, data.loaded ? "white" : null)
        compare(screen.item.game.opponent_name, data.loaded ? "Owl" : null)
    }

    function test_coldRefusedFinishOpensReviewWithoutGuessingTheResult() {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "older",
                        outcome: {result: "unknown", reason: "Result unavailable"}, review_supported: true})
        verify(!board.gameOver)
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "finished",
                        outcome: {result: "unknown", reason: "Result unavailable"}, review_supported: true})
        verify(board.gameOver && board.finalPositionUnavailable && board.finishedGameSelected)
        compare(board.resultRated, null)
        compare(board.resultRatingDiff, null)
        compare(board.resultPerspective, "")
        compare(board.liveFen, "")
        compare(findChild(board, "gameOverSummary").text, "Result unavailable")
        verify(!findChild(board, "viewFinalBoardButton").visible)
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, "finished")
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "finished",
                        moves: [], fens: [startFen], archive_rated: false, your_color: "white",
                        archive_outcome: {result: "win", termination: "Resignation"},
                        opponent_analysis: {accuracy: 64, blunders: 1}})
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, "win")
        compare(screen.item.game.rated, false)
        compare(screen.item.game.opponent_analysis, {accuracy: 64, blunders: 1})
        // The board's final state arriving later keeps the archive's summaries.
        verify(screen.item.pendingBoardOutcome !== null)
        var finalState = boardState("finished")
        finalState.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(finalState)
        compare(screen.item.pendingBoardOutcome, null)
        compare(screen.item.game.opponent_analysis, {accuracy: 64, blunders: 1})
    }

    // A reply that fills in a row of the open move list leaves the row count
    // as it was, and the list is asked to remove nothing: Qt warns of an
    // empty range.
    function test_aReplyFillingARowOfTheOpenMoveListRemovesNothing() {
        failOnWarning(/ListModel/)
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame("rows0001")
        endpoint.reply(Object.assign(boardState("rows0001"), {fen: afterE4, turn: "black",
            position_history: [startFen, afterE4], move_history: ["e4"]}))
        var board = screen.item
        var loader = findChild(board, "moveHistoryLoader")
        board.showMoves = true
        tryVerify(function() { return loader.item !== null })
        endpoint.reply(Object.assign(boardState("rows0001"), {fen: afterE5,
            position_history: [startFen, afterE4, afterE5], move_history: ["e4", "e5"]}))
        compare(board.moveHistory, ["e4", "e5"])
    }

    // A board waiting for its first snapshot offers no Next game, whatever
    // games await you: Next game's guard arms from when the button first
    // shows, however long the board took to come, so a tap aimed at Moves
    // as it shows opens nothing.
    function test_nextGameIsGuardedFromWhenItFirstShows() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), ongoing_games: [
            {game_id: "corrA", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 172800},
            {game_id: "corrC", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 86400}]})
        findChild(screen.item, "homeResumeButton").clicked()
        var board = screen.item
        board.decisionArmDelay = 50
        verify(board.awaitingBoard && !board.nextGameOffered)
        wait(150)
        endpoint.reply(correspondenceState("corrA"))
        var next = findChild(board, "boardNextGameButton")
        verify(next.visible)
        compare(next.text, "Next game (1)")
        verify(!findChild(board, "nextGameTapGuard").armed)
    }

    // A board being opened has no finish to speak of, so its status line
    // says nothing of a final position. Once a finish comes without one,
    // the result card says so, and once the card is put away the status
    // line's notice takes room and draws: read only once it had text, its
    // width stayed 0 and it never showed.
    function test_anUnavailableFinishSaysSoOnTheStatusLine() {
        app.openGame("second1")
        var board = screen.item
        var notice = findChild(board, "finalPositionNoticeText")
        verify(board.awaitingBoard && !board.finalPositionUnavailable)
        compare(notice.text, "")
        endpoint.reply(boardState("second1"))
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "second1", your_color: "white",
                        outcome: {result: "black", reason: "Checkmate"}})
        verify(board.gameOver && board.finalPositionUnavailable)
        // The result card says so, and the band under the opponent's card
        // stays blank while the card is up.
        verify(findChild(board, "gameOverFinalPositionNotice").visible)
        var detail = findChild(board, "statusDetail")
        verify(!detail.visible)
        findChild(board, "viewFinalBoardButton").clicked()
        verify(waitForRendering(board))
        compare(notice.text, "Final position unavailable · showing last loaded position")
        verify(notice.implicitWidth > 0)
        verify(detail.visible && detail.width > 0 && notice.width > 0)
    }

    // The notice is 784 px and beside the status has about 430 on the 954
    // px canvas. The band holds two lines, so it wraps whole rather than
    // losing what the board shows, and stays clear of the status.
    function test_theUnavailableFinishNoticeShowsWhole() {
        app.openGame("second1")
        var board = screen.item
        var notice = findChild(board, "finalPositionNoticeText")
        endpoint.reply(boardState("second1"))
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "second1", your_color: "white",
                        outcome: {result: "black", reason: "Checkmate"}})
        findChild(board, "viewFinalBoardButton").clicked()
        verify(waitForRendering(board))
        compare(notice.text, "Final position unavailable · showing last loaded position")
        var detail = findChild(board, "statusDetail")
        verify(detail.visible && notice.width > 0)
        verify(notice.width < notice.implicitWidth, "the notice has less than a line's room")
        verify(!notice.truncated, notice.text + " is cut short in " + notice.width + " px")
        verify(notice.contentHeight <= notice.height)
        var status = findChild(board, "playerStatusText")
        verify(status.visible)
        verify(status.mapToItem(board, status.width, 0).x <= detail.mapToItem(board, 0, 0).x + 0.5)
    }

    // A replay opened without its game's summary takes no summary from a
    // lone rating change: with no side, result or seats to read it by,
    // Review shows no game card rather than "Side unavailable".
    function test_aLoneRatingChangeGivesASummarylessReplayNoCard() {
        app.openGameReview("bare0001", null)
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "bare0001",
                        moves: [], fens: [startFen], rating_diff: 6})
        compare(screen.item.pgnGameId, "bare0001")
        compare(app.reviewGame, null)
        compare(screen.item.game, null)
    }

    // A game opens only for a signed-in account: one asked for once the
    // account has signed out (a start or an accepted challenge already on
    // its way) leaves the sign-in page and asks the backend for nothing.
    function test_noBoardOpensOnceSignedOut() {
        endpoint.reply({type: "SignedOut", token_revoked: true})
        verify(!app.hasToken)
        var source = String(screen.source)
        var selected = app.selectedGameId
        var sentBefore = endpoint.sentMessages.length
        app.openGame("aftersignout")
        compare(String(screen.source), source)
        compare(app.selectedGameId, selected)
        compare(endpoint.sentMessages.slice(sentBefore).filter(function(message) {
            return message.type === "ResumeGame" }).length, 0)
    }

    // A board that has its result opens Review on it, waiting for no later board.
    function test_aSettledFinishOpensReviewWaitingForNoBoard() {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "white", reason: "Checkmate"}
        endpoint.reply(snapshot)
        var board = screen.item
        verify(board.finishedGameSelected && !board.finalPositionUnavailable)
        compare(board.gameResult, "win")
        findChild(board, "reviewFinishedGameButton").clicked()
        compare(app.pendingReview.awaitingBoardOutcome, false)
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "finished",
                        moves: [], fens: [startFen]})
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.pendingBoardOutcome, null)
        compare(screen.item.game.result, "win")
    }

    function test_boardDescriptionFollowsConfirmedMode_data() {
        return [
            {tag: "account finish", type: "GameFinished"},
            {tag: "reconnect finish on narrow Board", type: "GameStreamReconnecting", narrow: true},
            {tag: "late correction", type: "GameFinished", metadata_only: true}
        ]
    }

    function test_boardDescriptionFollowsConfirmedMode(data) {
        if (data.narrow) {
            width = 620
            height = 1100
        }
        app.openGame("finished")
        var board = screen.item
        var snapshot = Object.assign(boardState("finished"), {
            rated: true, game_details: "Rapid • 10 min + 0 sec/move",
            game_description: "Rated Rapid • 10 min + 0 sec/move",
            game_stream_connected: true
        })
        endpoint.reply(snapshot)
        // The time control is the top bar's title; the screen does not repeat it.
        var description = findChild(app, "topBarTitle")
        compare(description.text, snapshot.game_description)
        board.showGameActions = true
        var menuDescription = findChild(board, "gameActionsDescription")
        verify(menuDescription.visible)
        compare(menuDescription.text, description.text)

        endpoint.reply({type: "GameFinished", game_id: "other", rated: false})
        compare(description.text, snapshot.game_description)
        endpoint.reply({type: "GameFinished", game_id: "finished", aborted: true})
        verify(!board.gameOver && board.awaitingFinalPosition)
        compare(description.text, snapshot.game_description)
        var correction = {type: data.type, game_id: "finished"}
        if (data.type === "GameStreamReconnecting") correction.finish = {aborted: true, rated: false}
        else {
            correction.rated = false
            correction.metadata_only = data.metadata_only === true
        }
        endpoint.reply(correction)
        var casualDescription = "Casual Rapid • 10 min + 0 sec/move"
        compare(description.text, casualDescription)
        compare(menuDescription.text, casualDescription)
        endpoint.reply(snapshot)
        verify(!board.gameOver && board.awaitingFinalPosition)
        compare(description.text, casualDescription)
        compare(menuDescription.text, casualDescription)
        var actions = findChild(board, "boardGameActionsButton")
        var back = findChild(app, "topBarBackButton")
        var waitingReview = findChild(board, "reviewWaitingGameButton")
        verify(back.visible)
        tryVerify(function() {
            var bottom = actions.mapToItem(board, 0, actions.height).y
            return bottom <= board.height && (!waitingReview || !waitingReview.visible ||
                bottom <= waitingReview.mapToItem(board, 0, 0).y)
        })

        app.openGame("other")
        compare(screen.item.gameDescription, "")
        var other = Object.assign(boardState("other"), {
            game_details: "Correspondence • 3 days/move",
            game_description: "Rated Correspondence • 3 days/move"
        })
        endpoint.reply(other)
        compare(findChild(app, "topBarTitle").text, "Correspondence • 3 days/move")
        verify(screen.item.moveInputAvailable)
        delete other.game_details
        endpoint.reply(other)
        compare(findChild(app, "topBarTitle").text, other.game_description)
    }

    function test_retainedBoardReviewDuringExportCooldown_data() {
        return [
            {tag: "manual verified", retained: true, complete: true},
            {tag: "manual stale archive", retained: true, complete: true, stale: true},
            {tag: "manual without terminal proof", retained: true},
            {tag: "manual without retained archive", complete: true},
            {tag: "automatic missing setup", retained: true, complete: true, automatic: true},
            {tag: "automatic inferred setup", retained: true, complete: true, automatic: true, inferred: true},
            {tag: "automatic legacy failure", complete: true, automatic: true}
        ]
    }

    function test_retainedBoardReviewDuringExportCooldown(data) {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        findChild(board, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        verify(first.local_archive_only === undefined)
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var terminal = Object.assign(boardState("finished"), {
            fen: customStart, position_history: [customStart], review_requires_initial_fen: true,
            outcome: {result: "white", reason: "Resignation"}, terminal_line_hash: "terminal"
        })
        var firstReply = data.inferred
            ? {type: "GameMoves", game_id: "finished", moves: [], fens: [startFen], initial_fen_inferred: true}
            : {type: "GameMovesFailed", message: "Missing setup", pgn_fallback: true, missing_initial_fen: true}
        firstReply.request_id = first.request_id
        if (data.retained) firstReply.archive_retained = true
        endpoint.reply({type: "PgnExportFailed", game_id: "another1", request_id: 100, retry_after_ms: 60000})
        var deadline = app.gameExportRetryAt
        if (data.automatic && data.complete) endpoint.reply(terminal)
        endpoint.reply(firstReply)
        if (!data.automatic && data.complete) endpoint.reply(terminal)
        var button = findChild(board, data.complete ? "reviewFinishedGameButton" : "reviewWaitingGameButton")
        var canRetry = data.retained === true && data.complete === true
        verify(board.gameExportCoolingDown)
        if (!data.automatic) {
            compare(button.enabled, canRetry)
            compare(button.text, canRetry ? "Retry review" : "Retry available shortly")
            if (canRetry) button.clicked()
        }
        if (!canRetry) {
            verify(!button.enabled)
            compare(gameMoveRequests().length, 1)
            compare(app.pendingReview, null)
            return
        }
        compare(gameMoveRequests().length, 2)
        var retry = gameMoveRequests()[1]
        compare(retry.retry_from_request_id, first.request_id)
        compare(retry.local_archive_only, true)
        compare(retry.expected_initial_fen, customStart)
        compare(retry.expected_line_hash, "terminal")
        compare(app.gameExportRetryAt, deadline)
        verify(board.openingReview)
        if (data.stale) {
            endpoint.reply({type: "GameMovesFailed", request_id: retry.request_id,
                            retry_after_ms: 50000, message: "Lichess is limiting game exports."})
            verify(!button.enabled)
            compare(button.text, "Retry available shortly")
            compare(app.gameExportRetryAt, deadline)
            compare(app.pendingReview, null)
            compare(screen.item, board)
        } else {
            endpoint.reply({type: "GameMoves", request_id: retry.request_id, game_id: "finished",
                            moves: [], fens: [customStart], line_hash: "terminal"})
            compare(screen.item.pgnGameId, "finished")
            compare(screen.item.game.result, "win")
            compare(app.gameExportRetryAt, deadline)
        }
    }

    function test_manualReviewRetryKeepsTheArchiveWhileWaitingForProof_data() {
        return [
            {tag: "missing starting position", mode: "missing", reuse: true},
            {tag: "inferred replay is discarded", mode: "inferred", reuse: false},
            {tag: "newer attempt replaces the first", mode: "superseded", reuse: true},
            {tag: "proof still incomplete", mode: "unchanged", reuse: false},
            {tag: "another failure", mode: "other error", reuse: false},
            {tag: "changing Board", mode: "another game", reuse: false},
            {tag: "export cancels the retry", mode: "export", reuse: false},
            {tag: "sign-in changes", mode: "sign out", reuse: false},
            {tag: "independent History open", mode: "history", reuse: false}
        ]
    }

    function test_manualReviewRetryKeepsTheArchiveWhileWaitingForProof(data) {
        app.openGame("finished")
        var board = screen.item
        var reconnect = {type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}}
        endpoint.reply(reconnect)
        findChild(board, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var snapshot = Object.assign(boardState("finished"), {
            fen: customStart, position_history: [customStart], review_requires_initial_fen: true
        })
        var failure = {type: "GameMovesFailed", request_id: first.request_id, message: "Review unavailable",
                       pgn_fallback: true, missing_initial_fen: data.mode !== "other error"}
        if (data.mode === "inferred") {
            endpoint.reply(snapshot)
            endpoint.reply({type: "GameMoves", game_id: "finished", request_id: first.request_id,
                            moves: [], fens: [startFen], initial_fen_inferred: true})
        } else {
            endpoint.reply(failure)
        }
        compare(app.pendingReview, null)
        compare(screen.item, board)
        compare(gameMoveRequests().length, 1)
        verify(board.reviewOpenError.length > 0)
        if (data.mode === "superseded") {
            findChild(board, "reviewWaitingGameButton").clicked()
            first = gameMoveRequests()[1]
            compare(first.retry_from_request_id, undefined)
            endpoint.reply(Object.assign({}, failure, {request_id: first.request_id}))
        }

        if (data.mode === "another game") {
            app.openGame("different")
            app.openGame("finished")
        } else if (data.mode === "export") {
            app.openPgnExport("finished", false)
            findChild(app, "pgnExportDialog").dismissed()
        } else if (data.mode === "sign out") {
            endpoint.reply({type: "AuthenticationRequired"})
            endpoint.reply({type: "TokenVerified", username: "replacement"})
            app.openGame("finished")
        } else if (data.mode === "history") {
            app.navigateTo("GameHistoryScreen.qml")
            choose("finished")
            compare(gameMoveRequests().slice(-1)[0].retry_from_request_id, undefined)
            verify(endpoint.sentMessages.some(function(packet) {
                return packet.type === "CancelGameReview" && packet.request_id === first.request_id
            }))
            return
        }
        board = screen.item
        if (data.mode === "unchanged") {
            findChild(board, "reviewWaitingGameButton").clicked()
        } else {
            endpoint.reply(Object.assign({}, snapshot, {outcome: {result: "white", reason: "Resignation"},
                                                        terminal_line_hash: "terminal"}))
            findChild(board, "reviewFinishedGameButton").clicked()
        }
        var retry = gameMoveRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        compare(retry.expected_line_hash, data.mode === "unchanged" ? undefined : "terminal")
        compare(retry.retry_from_request_id, data.reuse ? first.request_id : undefined)
        if (data.mode === "another game" || data.mode === "export" || data.mode === "inferred") {
            verify(endpoint.sentMessages.some(function(packet) {
                return packet.type === "CancelGameReview" && packet.request_id === first.request_id
            }))
        }
        if (data.reuse) {
            endpoint.reply({type: "GameMoves", request_id: retry.request_id, game_id: "finished",
                            moves: [], fens: [customStart], line_hash: "terminal"})
            compare(screen.item.pgnGameId, "finished")
            compare(screen.item.game.result, "win")
        }
    }

    function test_reviewRetriesWithNewTerminalSetup_data() {
        return [
            {tag: "empty Board", loaded: false},
            {tag: "stale Board", loaded: true},
            {tag: "archive inferred the start", inferred: true},
            {tag: "second failure stays manual", repeatFailure: true}
        ]
    }

    function test_reviewRetriesWithNewTerminalSetup(data) {
        app.openGame("finished")
        var board = screen.item
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var snapshot = Object.assign(boardState("finished"), {
            fen: customStart, position_history: [customStart],
            review_requires_initial_fen: true, awaiting_final_position: true
        })
        if (data.loaded) endpoint.reply(snapshot)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        findChild(board, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        compare(first.expected_initial_fen, data.loaded ? customStart : undefined)
        compare(first.expected_line_hash, undefined)
        compare(first.retry_from_request_id, undefined)
        endpoint.reply(Object.assign({}, snapshot, {outcome: {result: "white", reason: "Resignation"},
                                                    terminal_line_hash: "terminal"}))
        var reply = data.inferred
            ? {type: "GameMoves", game_id: "finished", moves: [], fens: [startFen], initial_fen_inferred: true}
            : {type: "GameMovesFailed", message: "Missing setup", pgn_fallback: true, missing_initial_fen: true}
        reply.request_id = first.request_id
        endpoint.reply(Object.assign({}, reply, {game_id: "unrelated"}))
        compare(gameMoveRequests().length, 1)
        endpoint.reply(reply)
        compare(screen.item, board)
        verify(board.openingReview)
        compare(board.reviewOpenError, "")
        verify(!board.finishedPgnFallback)
        compare(gameMoveRequests().length, 2)
        var second = gameMoveRequests()[1]
        verify(second.request_id > first.request_id)
        compare(second.retry_from_request_id, first.request_id)
        compare(second.game_id, "finished")
        compare(second.requires_initial_fen, true)
        compare(second.expected_initial_fen, customStart)
        compare(second.expected_line_hash, "terminal")
        endpoint.reply(reply)
        compare(app.pendingReview.id, second.request_id)
        if (data.repeatFailure) {
            endpoint.reply(Object.assign({}, reply, {request_id: second.request_id}))
            compare(gameMoveRequests().length, 2)
            compare(app.pendingReview, null)
            compare(board.reviewOpenError, reply.message)
            verify(board.finishedPgnFallback)
        } else {
            endpoint.reply({type: "GameMoves", request_id: second.request_id, game_id: "finished",
                            moves: [], fens: [customStart], line_hash: "terminal"})
            compare(screen.item.pgnGameId, "finished")
            compare(screen.item.game.result, "win")
        }
    }

    function test_reviewMissingSetupKeepsExistingFailureHandling_data() {
        return [
            {tag: "no new line", mode: "no proof"},
            {tag: "terminal proof for another game", mode: "other game"},
            {tag: "full proof already sent", mode: "already sent"},
            {tag: "cooldown", mode: "cooldown"},
            {tag: "unrelated error", mode: "unrelated error"},
            {tag: "sign out", mode: "sign out"},
            {tag: "different selection", mode: "selection"},
            {tag: "history", mode: "history"}
        ]
    }

    function test_reviewMissingSetupKeepsExistingFailureHandling(data) {
        var terminal = Object.assign(boardState("finished"), {
            review_requires_initial_fen: true, outcome: {result: "draw", reason: "Draw"},
            terminal_line_hash: "terminal"
        })
        if (data.mode === "history") {
            var id = choose("finished")
            endpoint.reply({type: "GameMovesFailed", request_id: id, missing_initial_fen: true, message: "Missing setup"})
            compare(gameMoveRequests().length, 1)
            compare(screen.item.errorMessage, "Missing setup")
            return
        }
        app.openGame("finished")
        var board = screen.item
        if (data.mode === "already sent") endpoint.reply(terminal)
        else endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        var review = findChild(board, board.gameOver ? "reviewFinishedGameButton" : "reviewWaitingGameButton")
        review.clicked()
        var first = gameMoveRequests()[0]
        if (data.mode === "other game") endpoint.reply(Object.assign({}, terminal, {game_id: "unrelated"}))
        if (data.mode === "cooldown" || data.mode === "unrelated error") endpoint.reply(terminal)
        if (data.mode === "sign out") endpoint.reply({type: "AuthenticationRequired"})
        if (data.mode === "selection") app.openGame("different")
        var reply = {type: "GameMovesFailed", request_id: first.request_id, message: "Open failed",
                     pgn_fallback: true, missing_initial_fen: data.mode !== "unrelated error"}
        if (data.mode === "cooldown") reply.retry_after_ms = 60000
        endpoint.reply(reply)
        compare(gameMoveRequests().length, 1)
        compare(app.pendingReview, null)
        if (data.mode === "sign out") verify(!app.hasToken)
        else if (data.mode === "selection") compare(screen.item.reviewOpenError, "")
        else {
            compare(screen.item, board)
            compare(board.reviewOpenError, reply.message)
            verify(board.finishedPgnFallback)
            // The PGN fallback opens Export for a choice; it saves nothing yet.
            var pgn = findChild(board, board.gameOver ? "exportFinishedGameButton" : "exportWaitingGameButton")
            verify(pgn && pgn.visible)
            // On the result card Review and Export stack, each the cell's width.
            if (board.gameOver) compare(pgn.width, findChild(board, "reviewFinishedGameButton").width)
            pgn.clicked()
            var dialog = findChild(app, "pgnExportDialog")
            verify(dialog.visible && !dialog.saving)
            compare(dialog.gameId, "finished")
            verify(!endpoint.sentMessages.some(function(message) { return message.type === "RequestPgnExport" }))
        }
    }

    function test_boardReviewWaitsForTheArchiveOrAVerifiedTerminalLine_data() {
        return [
            {tag: "archive still active while Board waits", proof: "none"},
            {tag: "verified terminal line differs", proof: "different"},
            {tag: "verified terminal line matches", proof: "matching"},
            {tag: "known outcome without a final line", proof: "unavailable"}
        ]
    }

    function test_boardReviewWaitsForTheArchiveOrAVerifiedTerminalLine(data) {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        var waiting = findChild(board, "reviewWaitingGameButton")
        verify(waiting.visible && waiting.enabled)
        waiting.clicked()
        var first = gameMoveRequests().slice(-1)[0]
        var archive = {type: "GameMoves", request_id: first.request_id, game_id: "finished",
                       moves: [], fens: [startFen], line_hash: "old-line", archive_in_progress: true}
        endpoint.reply(Object.assign({}, archive, {game_id: "other"}))
        verify(app.pendingReview && screen.item === board)
        var terminal = Object.assign(boardState("finished"), {
            outcome: {result: "black", reason: "Resignation"}, terminal_line_hash: "final-line"
        })
        if (data.proof === "different" || data.proof === "matching") endpoint.reply(terminal)
        if (data.proof === "unavailable") {
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "finished",
                            your_color: "white", outcome: terminal.outcome})
        }
        if (data.proof === "matching") archive.line_hash = "final-line"
        endpoint.reply(archive)
        var cancels = endpoint.sentMessages.filter(function(packet) { return packet.type === "CancelGameReview" })
        if (data.proof === "matching") {
            compare(screen.item.pgnGameId, "finished")
            compare(screen.item.game.result, "loss")
            compare(cancels.length, 0)
            return
        }

        compare(cancels, [{type: "CancelGameReview", request_id: first.request_id}])
        compare(screen.item, board)
        compare(app.pendingReview, null)
        compare(app.selectedGameId, "finished")
        verify(!endpoint.sentMessages.some(function(packet) { return packet.type === "LeaveGame" }))
        compare(board.reviewOpenError, "Lichess is still updating this game's replay. Try again shortly.")
        verify(!board.finishedPgnFallback)
        if (data.proof === "none") endpoint.reply(terminal)
        var retryButton = findChild(board, "reviewFinishedGameButton")
        verify(retryButton.visible && retryButton.enabled)
        compare(retryButton.text, "Retry review")
        retryButton.clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        compare(retry.expected_line_hash, data.proof === "unavailable" ? undefined : "final-line")
        endpoint.reply(archive)
        compare(app.pendingReview.id, retry.request_id)
        endpoint.reply({type: "GameMoves", request_id: retry.request_id, game_id: "finished",
                        moves: [], fens: [startFen], line_hash: "final-line",
                        archive_outcome: {termination: "Resignation"}})
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, "loss")
    }

    function test_archiveStatusDoesNotBlockLegacyBoardOrIndependentHistoryReview() {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        findChild(board, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: first.request_id, game_id: "finished",
                        moves: [], fens: [startFen], line_hash: "no-status"})
        compare(screen.item.pgnGameId, "finished")

        app.navigateTo("GameHistoryScreen.qml")
        var history = choose("archived")
        endpoint.reply({type: "GameMoves", request_id: history, game_id: "archived",
                        moves: [], fens: [startFen], line_hash: "active", archive_in_progress: true})
        compare(screen.item.pgnGameId, "archived")
    }

    function test_waitingBoardReviewUsesTheSelectedFinish() {
        app.openGame("finished")
        var board = screen.item
        var review = findChild(board, "reviewWaitingGameButton")
        var reconnect = {type: "GameStreamReconnecting", game_id: "finished"}
        endpoint.reply(reconnect)
        endpoint.reply(Object.assign({}, reconnect, {game_id: "other", finish: {aborted: true}}))
        endpoint.reply({type: "GameFinished", game_id: "finished", rated: true, metadata_only: true})
        verify(!review.visible)
        endpoint.reply(Object.assign({}, reconnect, {finish: {aborted: true, rated: false}}))
        verify(board.awaitingFinalPosition && !board.gameOver)
        compare(board.liveFen, "")
        compare(board.resultPerspective, "")
        compare(gameMoveRequests().length, 0)
        verify(review.visible && waitForRendering(review))
        mouseClick(review, review.width / 2, review.height / 2)
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.game_id, "finished")
        compare(request.expected_initial_fen, undefined)
        compare(request.expected_line_hash, undefined)
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "finished",
                        moves: [], fens: [startFen], archive_rated: false, rating_diff: 6,
                        your_color: "black", archive_outcome: {result: "draw", termination: "Draw"}})
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, "aborted")
        compare(screen.item.game.rated, false)
        compare(screen.item.game.rating_diff, null)
        compare(screen.item.game.your_color, "black")
        app.openGame("other")
        endpoint.reply(boardState("other"))
        endpoint.reply(reconnect)
        verify(!findChild(screen.item, "reviewWaitingGameButton").visible)
        verify(screen.item.moveInputAvailable)
    }

    function test_waitingBoardReviewKeepsProofAndChecksTheFinalLine_data() {
        return [
            {tag: "final board before click", phase: "before"},
            {tag: "final board during request", phase: "pending"},
            {tag: "final board after archive", phase: "open"}
        ]
    }

    function test_waitingBoardReviewKeepsProofAndChecksTheFinalLine(data) {
        app.openGame("finished")
        var board = screen.item
        var snapshot = boardState("finished")
        snapshot.review_requires_initial_fen = true
        snapshot.game_stream_connected = true
        var waitingReview = findChild(board, "reviewWaitingGameButton")
        snapshot.rated = true
        endpoint.reply(Object.assign({}, snapshot, {awaiting_final_position: true}))
        verify(board.awaitingFinalPosition && !waitingReview.visible)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false, rated: false}})
        verify(waitingReview.visible && !board.gameOver)
        endpoint.reply(snapshot)
        verify(waitingReview.visible && !board.streamReconnecting)
        var terminal = Object.assign({}, snapshot, {outcome: {result: "black", reason: "Resignation"},
                                                    terminal_line_hash: "terminal"})
        if (data.phase === "before") {
            endpoint.reply(terminal)
            verify(!waitingReview.visible)
        }
        var review = data.phase === "before" ? findChild(board, "reviewFinishedGameButton") : waitingReview
        review.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(app.pendingReview.game.rated, false)
        compare(request.game_id, "finished")
        compare(request.requires_initial_fen, true)
        compare(request.expected_initial_fen, startFen)
        compare(request.expected_line_hash, data.phase === "before" ? "terminal" : undefined)
        var replay = {type: "GameMoves", request_id: request.request_id, game_id: "finished",
                      moves: [], fens: [startFen], line_hash: "different",
                      archive_rated: false, your_color: "white", archive_outcome: {result: "win"}}
        if (data.phase === "pending") endpoint.reply(terminal)
        endpoint.reply(replay)
        if (data.phase === "open") {
            compare(screen.item.pgnGameId, "finished")
            compare(screen.item.game.result, "win")
            endpoint.reply(terminal)
        }
        board = screen.item
        verify(board.gameOver)
        compare(board.reviewOpenError, "Lichess's export has different moves than this game. Try again or export its PGN.")
        verify(findChild(board, "exportFinishedGameButton").visible)
        findChild(board, "reviewFinishedGameButton").clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        compare(retry.expected_line_hash, "terminal")
        endpoint.reply(Object.assign({}, replay, {request_id: retry.request_id, line_hash: "terminal"}))
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, "win")
    }

    function test_waitingBoardReviewSharesExportCooldownAndKeepsPgnFallback() {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false}})
        var review = findChild(board, "reviewWaitingGameButton")
        review.clicked()
        var first = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: first.request_id, retry_after_ms: 60000,
                        message: "Lichess limited game export requests."})
        verify(!review.enabled)
        compare(review.text, "Retry available shortly")
        endpoint.reply(boardState("finished"))
        verify(!review.enabled && review.visible)
        compare(board.reviewOpenError, "Lichess limited game export requests.")
        app.gameExportRetryAt = Date.now() + 50
        tryVerify(function() { return review.enabled })
        review.clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        endpoint.reply({type: "GameMovesFailed", request_id: retry.request_id, review_supported: false,
                        message: "This game is too large for Review. Export its PGN instead."})
        verify(findChild(board, "exportWaitingGameButton").visible)
        var terminal = boardState("finished")
        terminal.outcome = {result: "black", reason: "Resignation"}
        endpoint.reply(terminal)
        verify(board.gameOver)
        var exportButton = findChild(board, "exportFinishedGameButton")
        verify(exportButton.visible)
        exportButton.clicked()
        compare(findChild(app, "pgnExportDialog").gameId, "finished")
    }

    function test_finishedStreamRefusalKeepsExportCooldownAndLateResult_data() {
        return [
            {tag: "final snapshot", type: "BoardState"},
            {tag: "known outcome without board", type: "FinalPositionUnavailable"}
        ]
    }

    function test_finishedStreamRefusalKeepsExportCooldownAndLateResult(data) {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply(boardState("finished"))
        endpoint.reply({type: "GameFinished", game_id: "finished"})
        endpoint.reply({type: "GameStreamFailed", game_id: "finished", message: "Board unavailable"})
        var review = findChild(board, "reviewFinishedGameButton")
        review.clicked()
        var first = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: first.request_id, retry_after_ms: 60000,
                        message: "Lichess limited game export requests."})
        verify(!review.enabled)
        compare(review.text, "Retry available shortly")
        endpoint.reply(boardState("finished"))
        verify(board.gameOver && board.finalPositionUnavailable)
        compare(board.gameResult, "")

        app.gameExportRetryAt = Date.now() + 50
        tryVerify(function() { return review.enabled })
        review.clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        verify(retry.request_id > first.request_id)
        endpoint.reply({type: "GameMovesFailed", request_id: retry.request_id, review_supported: false,
                        message: "This game is too large for Review. Export its PGN instead."})
        var outcome = {result: "black", reason: "Resignation"}
        var actualFinal = data.type === "BoardState" ? boardState("finished")
            : {type: data.type, game_id: "finished", your_color: "white"}
        actualFinal.outcome = outcome
        endpoint.reply(actualFinal)
        verify(board.gameOver)
        compare(board.finalPositionUnavailable, data.type !== "BoardState")
        compare(board.gameResult, "loss")
        compare(findChild(board, "gameOverSummary").text, "You lost · Resignation")
        var exportButton = findChild(board, "exportFinishedGameButton")
        verify(exportButton.visible && exportButton.enabled)
        exportButton.clicked()
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible)
        compare(dialog.gameId, "finished")
    }

    function test_finishedStreamRefusalOffersPgnAndRetryWhenTheArchiveCannotReplay() {
        app.openGame("finished")
        var board = screen.item
        endpoint.reply({type: "GameStreamFailed", game_id: "finished", message: "Board unavailable"})
        endpoint.reply({type: "GameFinished", game_id: "finished"})
        var review = findChild(board, "reviewFinishedGameButton")
        review.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id, pgn_fallback: true,
                        message: "Could not replay this game. Try again or export its PGN."})
        var exportButton = findChild(board, "exportFinishedGameButton")
        verify(review.visible && review.enabled)
        verify(exportButton.visible && exportButton.enabled)
        exportButton.clicked()
        var dialog = findChild(app, "pgnExportDialog")
        verify(dialog.visible)
        compare(dialog.gameId, "finished")
        findChild(dialog, "savePgnButton").clicked()
        var exported = pgnRequests().slice(-1)[0]
        compare(exported.game_id, request.game_id)
    }

    function test_lateBoardSetupRejectsAConflictingReplay_data() {
        return [
            {tag: "terminal snapshot before replay", loaded: false, type: "BoardState", inferred: true},
            {tag: "terminal snapshot after replay", loaded: true, type: "BoardState", inferred: true},
            {tag: "retained inferred replay with terminal proof", loaded: true, type: "BoardState",
                inferred: true, retained: true, digest: true, retains: true},
            {tag: "retained inferred replay without a terminal line", loaded: true, type: "BoardState",
                inferred: true, retained: true},
            {tag: "retained inferred replay without a terminal result", loaded: true, type: "BoardState",
                inferred: true, retained: true, digest: true, noOutcome: true},
            {tag: "legacy inferred replay with terminal proof", loaded: true, type: "BoardState",
                inferred: true, digest: true},
            {tag: "unavailable position before replay", loaded: false, type: "FinalPositionUnavailable", inferred: true},
            {tag: "unavailable position after replay", loaded: true, type: "FinalPositionUnavailable", inferred: true},
            {tag: "snapshot without a result after replay", loaded: true, type: "BoardState", inferred: true, noOutcome: true},
            {tag: "snapshot without a result from an unverified side", loaded: true, type: "BoardState", inferred: true,
                noOutcome: true, unverified: true},
            {tag: "explicit start after late custom proof", loaded: false, type: "BoardState", inferred: false},
            {tag: "explicit start before late custom proof", loaded: true, type: "BoardState", inferred: false},
            {tag: "explicit start with unavailable Board position", loaded: true, type: "FinalPositionUnavailable", inferred: false},
            {tag: "explicit conflict before archive", loaded: false, type: "BoardState", conflict: true},
            {tag: "explicit conflict after archive", loaded: true, type: "BoardState",
                conflict: true, retained: true, digest: true}
        ]
    }

    function test_lateBoardSetupRejectsAConflictingReplay(data) {
        app.openGame("finished")
        endpoint.reply({type: "GameStreamFailed", game_id: "finished"})
        endpoint.reply({type: "GameFinished", game_id: "finished", rated: false})
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.requires_initial_fen, undefined)
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var replay = {type: "GameMoves", game_id: "finished", request_id: request.request_id, moves: [],
                      fens: [data.inferred || data.conflict ? startFen : customStart], variation_storage: true}
        if (data.inferred) replay.initial_fen_inferred = true
        if (data.retained) replay.archive_retained = true
        if (data.loaded) endpoint.reply(replay)

        var view = screen.item
        var snapshot = boardState("finished")
        snapshot.type = data.type
        snapshot.fen = customStart
        snapshot.position_history = [customStart]
        snapshot.review_requires_initial_fen = true
        snapshot.rated = false
        if (!data.noOutcome) snapshot.outcome = {result: "black", reason: "Resignation"}
        if (data.digest) snapshot.terminal_line_hash = "terminal"
        if (data.unverified) snapshot.your_color_unverified = true
        endpoint.reply(Object.assign({}, snapshot, {game_id: "other001"}))
        compare(screen.item, view)
        endpoint.reply(snapshot)
        if (!data.loaded) endpoint.reply(replay)
        var cancellations = endpoint.sentMessages.filter(function(message) { return message.type === "CancelGameReview" })
        if (!data.inferred && !data.conflict) {
            compare(cancellations.length, 0)
            compare(screen.item.fens[0], customStart)
            compare(screen.item.game.result, "loss")
            return
        }

        var cancel = {type: "CancelGameReview", request_id: request.request_id}
        if (data.retains) cancel.retain_archive = true
        compare(cancellations, [cancel])
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        var board = screen.item
        verify(board.gameOver && !board.openingReview)
        if (data.noOutcome) compare(board.yourColorUnverified, data.unverified === true, "the side the snapshot vouched for")
        compare(board.gameResult, data.noOutcome ? "" : "loss")
        if (!data.conflict) verify(findChild(board, "finishedReviewError").text.indexOf("starting position") >= 0)
        if (data.conflict) verify(findChild(board, "finishedReviewError").text.indexOf("starts from a different position than this game") >= 0)
        verify(findChild(board, "exportFinishedGameButton").visible)
        if (!data.loaded)
            verify(!endpoint.sentMessages.some(function(message) { return message.type === "RequestReviewVariations" }))
        var attaches = endpoint.sentMessages.filter(function(message) { return message.type === "ResumeGame" })
        compare(attaches, [{type: "ResumeGame", game_id: "finished"}])
        compare(board.retainedReviewAvailable, data.retains === true)
        if (data.retains) endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})
        var retryButton = findChild(board, "reviewFinishedGameButton")
        verify(retryButton.enabled)
        retryButton.clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        verify(retry.request_id > request.request_id)
        compare(retry.requires_initial_fen, true)
        compare(retry.expected_initial_fen, data.type === "BoardState" ? customStart : undefined)
        compare(retry.expected_line_hash, data.digest && !data.noOutcome ? "terminal" : undefined)
        compare(retry.retry_from_request_id, data.retains ? request.request_id : undefined)
        compare(retry.local_archive_only, data.retains ? true : undefined)
        endpoint.reply(replay)
        compare(screen.item, board)
        endpoint.reply(Object.assign({}, replay, {request_id: retry.request_id, initial_fen_inferred: false,
                                                  line_hash: retry.expected_line_hash,
                                                  fens: [customStart]}))
        compare(screen.item.fens[0], customStart)
    }

    function test_reviewKeepsOnlyItsWaitingBoard_data() {
        return [
            {tag: "matching terminal replay", mode: "matching", inferred: true},
            {tag: "terminal replay needs another start", mode: "restore", inferred: true},
            {tag: "split proof returns attachment to Board", mode: "split", inferred: true},
            {tag: "known final position unavailable", mode: "unavailable", inferred: true},
            {tag: "permanent read failure", mode: "failed", inferred: true},
            {tag: "back to History", mode: "back", inferred: true},
            {tag: "switch boards", mode: "switch", inferred: true},
            {tag: "sign out", mode: "signout", inferred: true},
            {tag: "replace the account", mode: "replacement", inferred: true},
            {tag: "explicit replay matches the terminal Board", mode: "matching"},
            {tag: "explicit replay misses the final move", mode: "short"},
            {tag: "explicit replay conflicts with the frozen start", mode: "split"},
            {tag: "inferred replay against the frozen start", mode: "split", inferred: true},
            {tag: "inferred replay against the frozen start, final line unsent", mode: "split", inferred: true, noLine: true},
            {tag: "legacy replay without a game ID releases on entry", mode: "legacy"},
            {tag: "already terminal Board releases on entry", mode: "settled", inferred: true},
            {tag: "initial permanent refusal has no pending frame", mode: "refused", inferred: true}
        ]
    }

    function test_reviewKeepsOnlyItsWaitingBoard(data) {
        var gameId = "finished"
        app.openGame(gameId)
        endpoint.reply({type: "GameStreamReconnecting", game_id: gameId, finish: {aborted: false, rated: false}})
        var start = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var terminal = Object.assign(boardState(gameId), {
            position_id: 10, rated: false, terminal_line_hash: "same",
            outcome: {result: "white", reason: "Resignation"}
        })
        if (data.mode === "settled") endpoint.reply(terminal)
        if (data.mode === "refused") endpoint.reply({type: "GameStreamFailed", game_id: gameId})
        var waiting = data.mode !== "settled" && data.mode !== "refused"
        findChild(screen.item, waiting ? "reviewWaitingGameButton" : "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests()[0]
        var archive = {type: "GameMoves", request_id: request.request_id, moves: [],
                       fens: [startFen], line_hash: data.mode === "short" ? "short" : "same",
                       initial_fen_inferred: data.inferred === true, archive_retained: data.inferred === true}
        if (data.mode !== "legacy") archive.game_id = gameId
        endpoint.reply(archive)
        var review = screen.item
        compare(review.pgnGameId, gameId)
        var attachment = function() {
            return endpoint.sentMessages.filter(function(message) {
                return message.type === "ResumeGame" || message.type === "LeaveGame"
            })
        }
        var resumed = {type: "ResumeGame", game_id: gameId}
        var left = {type: "LeaveGame", game_id: gameId}
        if (!waiting || data.mode === "legacy") {
            compare(attachment(), [resumed, left])
            return
        }
        compare(attachment(), [resumed])
        endpoint.reply(Object.assign({}, terminal, {game_id: "other001"}))
        endpoint.reply({type: "GameStreamFailed", game_id: "other001"})
        endpoint.reply({type: "GameStreamReconnecting", game_id: gameId, finish: {aborted: false, rated: false}})
        compare(attachment(), [resumed])
        compare(screen.item, review)

        if (data.mode === "matching") {
            endpoint.reply(terminal)
            compare(screen.item, review)
            compare(review.game.result, "win")
        } else if (data.mode === "short") {
            var lastFen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
            endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})
            endpoint.reply(Object.assign({}, terminal, {fen: lastFen,
                position_history: [startFen, lastFen], move_history: ["e4"]}))
            var finished = screen.item
            verify(String(screen.source).endsWith("BoardScreen.qml"))
            compare(finished.moveHistory, ["e4"])
            verify(finished.reviewOpenError.indexOf("has different moves than this game") >= 0)
            verify(!finished.retainedReviewAvailable)
            verify(!findChild(finished, "reviewFinishedGameButton").enabled)
            verify(findChild(finished, "exportFinishedGameButton").visible)
        } else if (data.mode === "restore") {
            endpoint.reply(Object.assign({}, terminal, {
                fen: start, position_history: [start], review_requires_initial_fen: true
            }))
            verify(String(screen.source).endsWith("BoardScreen.qml"))
            compare(screen.item.reviewInitialFen, start)
            verify(screen.item.retainedReviewAvailable)
        } else if (data.mode === "split") {
            endpoint.reply(Object.assign(boardState(gameId), {
                fen: start, position_history: [start], rated: false, position_id: 10,
                awaiting_final_position: true, review_requires_initial_fen: true
            }))
            var board = screen.item
            verify(board.awaitingFinalPosition && !board.moveInputAvailable)
            compare(attachment(), [resumed])
            var finalPacket = Object.assign({}, terminal, {fen: start, position_history: null, move_history: null})
            if (data.noLine) delete finalPacket.terminal_line_hash
            endpoint.reply(finalPacket)
            verify(board.gameOver)
            compare(board.retainedReviewAvailable, data.inferred === true)
            if (data.inferred) {
                // The kept export is checked against the final line: without
                // one, an export wait holds Review back.
                endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})
                compare(findChild(board, "reviewFinishedGameButton").enabled, !data.noLine)
            }
            compare(attachment(), [resumed])
            app.navigateTo("HomeScreen.qml")
        } else if (data.mode === "unavailable" || data.mode === "failed") {
            endpoint.reply({type: data.mode === "unavailable" ? "FinalPositionUnavailable" : "GameStreamFailed",
                            game_id: gameId})
            compare(screen.item, review)
            compare(attachment(), [resumed, left])
            findChild(app, "topBarBackButton").clicked()
        } else if (data.mode === "back") {
            findChild(app, "topBarBackButton").clicked()
        } else if (data.mode === "switch") {
            app.openGame("other001")
            endpoint.reply(terminal)
            compare(attachment(), [resumed, left, {type: "ResumeGame", game_id: "other001"}])
            compare(app.selectedGameId, "other001")
            verify(!screen.item.gameOver)
            return
        } else if (data.mode === "signout") {
            endpoint.reply({type: "AuthenticationRequired"})
            endpoint.reply(terminal)
            verify(String(screen.source).endsWith("LoginScreen.qml"))
            compare(app.reviewBoardGameId, "")
            compare(attachment(), [resumed])
            return
        } else if (data.mode === "replacement") {
            endpoint.reply({type: "TokenVerified", username: "other-account"})
            endpoint.reply(terminal)
            verify(String(screen.source).endsWith("HomeScreen.qml"))
            compare(app.username, "other-account")
        }
        compare(attachment(), [resumed, left])
        compare(app.reviewBoardGameId, "")
    }

    function test_splitBoardProofKeepsTheFrozenHistory_data() {
        return [
            {tag: "terminal appends a move", retained: true, append: true},
            {tag: "terminal leaves the position unchanged", retained: true},
            {tag: "frozen history is too large to send", retained: true, append: true, omitted: true},
            {tag: "legacy archive has no retained moves"},
            {tag: "explicit archive conflicts", retained: true, explicit: true},
            {tag: "selection changes before terminal proof", retained: true, abandon: true}
        ]
    }

    function test_splitBoardProofKeepsTheFrozenHistory(data) {
        if (data.append) {
            width = 620
            height = 1100
        }
        app.openGame("finished")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "finished", finish: {aborted: false, rated: false}})
        findChild(screen.item, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: first.request_id,
                        fens: [startFen], moves: [], line_hash: "inaccurate",
                        initial_fen_inferred: !data.explicit, archive_retained: data.retained === true})
        compare(screen.item.pgnGameId, "finished")
        endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})

        var initial = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var afterFirst = "4k3/4p3/8/8/4P3/8/8/4K3 b - - 0 17"
        var finalFen = data.append ? "4k3/8/8/4p3/4P3/8/8/4K3 w - - 0 18" : afterFirst
        var frozen = Object.assign(boardState("finished"), {
            fen: afterFirst, position_id: 15, rated: false, last_move: ["e2", "e4"],
            position_history: [initial, afterFirst], move_history: ["e4"],
            awaiting_final_position: true, review_requires_initial_fen: true,
            initial_clock_ms: 600000, game_details: "From Position"
        })
        if (data.omitted) {
            delete frozen.position_history
            delete frozen.move_history
            frozen.omitted_history_initial_fen = initial
        }
        endpoint.reply(frozen)
        var board = screen.item
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        verify(board.awaitingFinalPosition && !board.gameOver && !board.moveInputAvailable)
        compare(board.liveFen, afterFirst)
        compare(board.positionHistory, data.omitted ? [afterFirst] : [initial, afterFirst])
        compare(board.moveHistory, data.omitted ? [] : ["e4"])
        compare(board.reviewInitialFen, initial)
        compare(board.reviewTerminalLineHash, "")
        var waiting = findChild(board, "reviewWaitingGameButton")
        verify(waiting.visible && !waiting.enabled)
        verify(waitForRendering(waiting))
        var pgn = findChild(board, "exportWaitingGameButton")
        verify(pgn.visible && pgn.enabled && findChild(board, "boardSquare-e4").width > 0)
        verify(waiting.width >= waiting.naturalWidth && pgn.width >= pgn.naturalWidth)
        compare(waiting.mapToItem(board, 0, 0).y, pgn.mapToItem(board, 0, 0).y)
        var cancel = {type: "CancelGameReview", request_id: first.request_id}
        var retain = data.retained === true && !data.explicit
        var expectedCancel = retain ? Object.assign({}, cancel, {retain_archive: true}) : cancel
        var cancellations = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "CancelGameReview" })
        }
        compare(cancellations(), [expectedCancel])

        var terminal = Object.assign(boardState("finished"), {
            fen: finalFen, position_id: data.append ? 16 : 15, position_history: null, move_history: null,
            rated: false, review_requires_initial_fen: true,
            terminal_line_hash: "terminal", outcome: {result: "white", reason: "Resignation"}
        })
        if (data.append) terminal.appended_move = "e5"
        if (data.abandon) {
            app.openGame("other001")
            endpoint.reply(terminal)
            compare(app.selectedGameId, "other001")
            compare(app.reviewRetryCandidate, null)
            compare(cancellations(), [expectedCancel, cancel])
            return
        }
        endpoint.reply(Object.assign({}, terminal, {game_id: "other001"}))
        verify(board.awaitingFinalPosition)
        compare(board.moveHistory, data.omitted ? [] : ["e4"])
        endpoint.reply(terminal)
        verify(board.gameOver && !board.awaitingFinalPosition && !board.moveInputAvailable)
        compare(board.gameResult, "win")
        compare(board.moveHistory, data.omitted ? [] : data.append ? ["e4", "e5"] : ["e4"])
        compare(board.positionHistory, data.omitted ? [finalFen] :
                data.append ? [initial, afterFirst, finalFen] : [initial, afterFirst])
        compare(gameMoveRequests().length, 1)
        var retry = findChild(board, "reviewFinishedGameButton")
        verify(retry.visible)
        compare(retry.enabled, retain)
        if (!retain) return
        retry.clicked()
        var second = gameMoveRequests()[1]
        compare(second.retry_from_request_id, first.request_id)
        compare(second.local_archive_only, true)
        compare(second.expected_initial_fen, initial)
        compare(second.expected_line_hash, "terminal")
        compare(cancellations(), [expectedCancel])
    }

    function test_reviewStartComparesOnlyAFullBoardHistory_data() {
        return [{tag: "full position history", full: true}, {tag: "only the terminal position", full: false}]
    }

    function test_reviewStartComparesOnlyAFullBoardHistory(data) {
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        snapshot.review_requires_initial_fen = true
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var finalPosition = "4k3/8/8/4p3/4P3/8/8/4K3 w - - 0 18"
        snapshot.fen = finalPosition
        snapshot.position_history = data.full ? [customStart, finalPosition] : null
        endpoint.reply(snapshot)
        var board = screen.item
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.requires_initial_fen, true)
        compare(request.expected_initial_fen, data.full ? customStart : undefined)
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: request.request_id,
                        moves: [], fens: [data.full ? startFen : customStart]})
        if (data.full) {
            compare(screen.item, board)
            verify(findChild(board, "finishedReviewError").text.indexOf("starts from a different position than this game") >= 0)
        } else {
            compare(screen.item.fens[0], customStart)
        }
    }

    // A full history that lands while Review's read is out holds the
    // replay to its start, though the read went without one.
    function test_aLateFullHistoryHoldsAPendingReviewToItsStart() {
        app.openGame("finished")
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var middle = "4k3/4p3/8/8/4P3/8/8/4K3 b - - 0 17"
        var finalPosition = "4k3/8/8/4p3/4P3/8/8/4K3 w - - 0 18"
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        snapshot.fen = finalPosition
        snapshot.position_history = null
        snapshot.move_history = null
        endpoint.reply(snapshot)
        var board = screen.item
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        compare(request.expected_initial_fen, undefined)
        endpoint.reply(Object.assign({}, snapshot, {position_history: [customStart, middle, finalPosition],
                                                    move_history: ["e4", "e5"]}))
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: request.request_id,
                        moves: ["e4", "e5"], fens: [startFen, startFen, startFen]})
        compare(screen.item, board)
        verify(findChild(board, "finishedReviewError").text.indexOf("starts from a different position than this game") >= 0)
    }

    function test_terminalBoardLineConstrainsReview_data() {
        return [
            {tag: "late full line before archive", loaded: false},
            {tag: "late full line after archive", loaded: true},
            {tag: "late terminal delta after archive", loaded: true, delta: true},
            {tag: "matching full line", loaded: true, matching: true},
            {tag: "outcome without a verified line", loaded: false, unavailable: true}
        ]
    }

    function test_terminalBoardLineConstrainsReview(data) {
        app.openGame("finished")
        if (data.delta) endpoint.reply(boardState("finished"))
        endpoint.reply({type: "GameFinished", game_id: "finished", rated: false})
        endpoint.reply({type: "GameStreamFailed", game_id: "finished"})
        var board = screen.item
        findChild(board, "reviewFinishedGameButton").clicked()
        var first = gameMoveRequests().slice(-1)[0]
        compare(first.expected_line_hash, undefined)
        var archive = {type: "GameMoves", game_id: "finished", request_id: first.request_id,
                       moves: [], fens: [startFen], line_hash: data.matching ? "terminal" : "different",
                       variation_storage: true}
        if (data.loaded) endpoint.reply(archive)

        var late = boardState("finished")
        late.rated = false
        late.outcome = {result: "black", reason: "Resignation"}
        late.terminal_line_hash = "terminal"
        if (data.delta) {
            late.move_history = null
            late.position_history = null
        }
        if (data.unavailable) late.type = "FinalPositionUnavailable"
        var view = screen.item
        endpoint.reply(Object.assign({}, late, {game_id: "other001"}))
        compare(screen.item, view)
        endpoint.reply(late)
        if (!data.loaded) endpoint.reply(archive)
        var cancels = endpoint.sentMessages.filter(function(message) { return message.type === "CancelGameReview" })
        if (data.matching || data.unavailable) {
            compare(cancels.length, 0)
            compare(screen.item.pgnGameId, "finished")
            return
        }

        compare(cancels, [{type: "CancelGameReview", request_id: first.request_id}])
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        board = screen.item
        verify(!board.finalPositionUnavailable)
        compare(board.liveFen, late.fen)
        if (data.delta) {
            compare(board.positionHistory, [late.fen])
            compare(board.moveHistory, [])
        }
        verify(findChild(board, "finishedReviewError").text.indexOf("has different moves than this game") >= 0)
        verify(findChild(board, "exportFinishedGameButton").visible)
        findChild(board, "reviewFinishedGameButton").clicked()
        var retry = gameMoveRequests().slice(-1)[0]
        compare(retry.expected_line_hash, "terminal")
        endpoint.reply(archive)
        compare(screen.item, board)
        endpoint.reply(Object.assign({}, archive, {request_id: retry.request_id, line_hash: "terminal"}))
        compare(screen.item.archiveLineHash, "terminal")
    }

    function test_boardMoveHistoryWaitsForACompleteLine_data() {
        return [
            {tag: "terminal gap with cached repair", terminal: true, cached: true},
            {tag: "terminal gap without a cached reply", terminal: true},
            {tag: "terminal gap after an earlier live request", terminal: true, cached: true, priorGap: true},
            {tag: "live gap with recovery"},
            {tag: "cold compact snapshot skips a known unavailable repair", omitted: true},
            {tag: "legacy gap recovers once a predecessor is available", legacyGap: true},
            {tag: "legacy adjacent update still appends", legacyAdjacent: true},
            {tag: "legacy update past a skipped position id", legacyAdjacent: true, skipped: true},
            {tag: "another Board replaces the incomplete line", switchGame: true}
        ]
    }

    function test_boardMoveHistoryWaitsForACompleteLine(data) {
        var gameId = "linked01"
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var d5 = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var capture = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        var knight = "rnbqkb1r/ppp1pppp/5n2/3P4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 1 3"
        app.openGame(gameId)
        var board = screen.item
        var initial = Object.assign(boardState(gameId), {
            position_id: 10, fen: e4, position_history: [startFen, e4], move_history: ["e4"], capture_history: []
        })
        if (data.omitted) {
            endpoint.reply(Object.assign({}, initial, {position_history: null, move_history: null,
                capture_history: null, omitted_history_initial_fen: startFen}))
            verify(board.moveHistoryIncomplete && board.moveInputAvailable)
            compare(board.reviewInitialFen, startFen)
        } else {
            endpoint.reply(initial)
            board.showHistoryPosition(0)
            verify(board.viewingHistory)
        }
        var snapshots = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "RequestBoardSnapshot" })
        }
        if (data.legacyAdjacent) {
            endpoint.reply(Object.assign({}, initial, {position_id: data.skipped ? 13 : 11, fen: d5,
                position_history: null, move_history: null, appended_move: "d5"}))
            compare(board.moveHistory, ["e4", "d5"])
            verify(!board.moveHistoryIncomplete)
            // The next position id continues the line: the history Review
            // would replay stays whole. Past a skipped id a move may be
            // missing, so Review waits for the whole line instead.
            compare(board.reviewHistoryComplete, !data.skipped)
            compare(snapshots(), [])
            return
        }
        var missed = Object.assign({}, initial, {
            position_id: 12, previous_position_id: 11, fen: capture, turn: "black",
            position_history: null, move_history: null, capture_history: null,
            appended_move: "exd5", appended_capture: "bP", captured_by_white: ["bP"],
            legal_moves: [{from: "g8", to: "f6"}]
        })
        if (data.legacyGap) {
            delete missed.previous_position_id
            delete missed.appended_move
        }
        if (data.terminal) {
            if (data.priorGap) {
                endpoint.reply(missed)
                compare(snapshots(), [{type: "RequestBoardSnapshot", game_id: gameId}])
            }
            missed.outcome = {result: "white", reason: "Resignation"}
            missed.terminal_line_hash = "terminal"
            missed.terminal_snapshot_available = data.cached === true
        }
        endpoint.reply(missed)
        compare(board.liveFen, capture)
        compare(board.fen, capture)
        compare(board.positionHistory, [capture])
        compare(board.moveHistory, [])
        compare(board.captureHistory, null)
        compare(board.reviewInitialFen, startFen)
        verify(board.moveHistoryIncomplete && !board.viewingHistory && !board.reviewHistoryComplete)
        compare(board.gameOver, data.terminal === true)
        var snapshotCount = data.terminal ? (data.cached ? 1 : 0) + (data.priorGap ? 1 : 0) :
            (data.legacyGap || data.omitted ? 0 : 1)
        compare(snapshots().length, snapshotCount)

        if (data.switchGame) {
            app.openGame("other001")
            endpoint.reply(Object.assign({}, initial, {game_id: "other001"}))
            verify(!board.moveHistoryIncomplete && board.reviewHistoryComplete)
            compare(board.moveHistory, ["e4"])
            return
        }
        var positions = [startFen, e4, d5, capture]
        var moves = ["e4", "d5", "exd5"]
        if (data.terminal) {
            compare(board.reviewTerminalLineHash, "terminal")
            findChild(board, "viewFinalBoardButton").clicked()
            verify(!board.showGameOverDialog)
        } else {
            verify(board.moveInputAvailable)
            compare(board.legalMoves, [{from: "g8", to: "f6"}])
            missed = Object.assign({}, missed, {position_id: 13, previous_position_id: 12, fen: knight,
                turn: "white", appended_move: "Nf6", appended_capture: null})
            endpoint.reply(missed)
            endpoint.reply(missed)
            compare(snapshots(), data.omitted ? [] : [{type: "RequestBoardSnapshot", game_id: gameId}])
            compare(board.positionHistory, [knight])
            positions.push(knight)
            moves.push("Nf6")
        }
        var repaired = Object.assign({}, missed, {position_history: positions, move_history: moves,
            appended_move: null, capture_history: [{ply: 3, piece: "bP"}]})
        if (data.terminal) {
            endpoint.reply(missed)
            compare(snapshots().length, snapshotCount)
            endpoint.reply(Object.assign({}, repaired, {terminal_line_hash: "other"}))
            compare(board.reviewTerminalLineHash, "terminal")
            endpoint.reply(Object.assign({}, repaired, {outcome: {result: "black", reason: "Checkmate"}}))
            verify(board.moveHistoryIncomplete && !board.showGameOverDialog)
            compare(board.reviewTerminalLineHash, "terminal")
            compare(board.gameResult, "win")
        }
        var dialogChanges = 0
        if (data.terminal) board.showGameOverDialogChanged.connect(function() { dialogChanges += 1 })
        endpoint.reply(repaired)
        verify(!board.moveHistoryIncomplete && board.reviewHistoryComplete)
        compare(board.moveHistory, moves)
        compare(board.positionHistory, positions)
        compare(board.captureHistory, [{ply: 3, piece: "bP"}])
        if (data.terminal) {
            verify(!board.showGameOverDialog)
            compare(dialogChanges, 0)
            compare(snapshots().length, snapshotCount)
        } else {
            // Made whole, the line asks again at its next gap.
            var asked = snapshots().length
            endpoint.reply(Object.assign({}, missed, {position_id: 15, previous_position_id: 14,
                fen: "rnbqkb1r/ppp1pppp/5n2/3P4/8/2N5/PPPP1PPP/R1BQKBNR b KQkq - 2 3", turn: "black",
                appended_move: "Nc3", legal_moves: []}))
            verify(board.moveHistoryIncomplete)
            compare(snapshots().length, asked + 1)
        }
    }

    // A finish whose moves had a gap and whose final position Lichess could
    // not give still takes the finished board that comes later: only a
    // finish whose position is shown keeps it.
    // A finish with no final position stops a running clock where it stands
    // at the finish, not where the board's last tick left it: the tick runs
    // once a second at most, and not at all while the tablet sleeps.
    // Turning the live clock back on shows the time as it stands at once,
    // not as it stood when the clock last ticked.
    function test_turningTheLiveClockOnShowsTheTimeAtOnce() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        var gameId = "running2"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame(gameId)
        var board = screen.item
        endpoint.reply(Object.assign(boardState(gameId), {
            fen: e5, position_history: [startFen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1", e5],
            move_history: ["e4", "e5"], initial_clock_ms: 600000, white_time_ms: 60000, black_time_ms: 50000
        }))
        endpoint.reply({type: "SettingsState", live_clock_enabled: false})
        verify(!board.liveClockEnabled)
        compare(board.displayClockFor("white"), 60000)
        wall += 7300
        endpoint.reply({type: "SettingsState", live_clock_enabled: true})
        verify(board.liveClockEnabled)
        compare(board.displayClockFor("white"), 53000)
    }

    function test_anUnavailableFinishStopsTheClockAsOfTheFinish() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        var gameId = "running1"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame(gameId)
        var board = screen.item
        endpoint.reply(Object.assign(boardState(gameId), {
            fen: e5, position_history: [startFen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1", e5],
            move_history: ["e4", "e5"], initial_clock_ms: 600000, white_time_ms: 60000, black_time_ms: 50000
        }))
        verify(findChild(board, "boardClockTimer").running)
        compare(board.displayClockFor("white"), 60000)
        wall += 5400
        endpoint.reply({type: "FinalPositionUnavailable", game_id: gameId, your_color: "white",
                        outcome: {result: "black", reason: "Time forfeit"}})
        verify(board.gameOver && board.finalPositionUnavailable)
        // With the last board still shown, the notice goes beside it, not
        // on the status line.
        verify(board.finalPositionNotice.length > 0)
        board.showGameOverDialog = false
        verify(board.topStatusText().length > 0)
        verify(board.topStatusText().indexOf(board.finalPositionNotice) < 0, board.topStatusText())
        verify(board.topStatusText().indexOf("\n") < 0, board.topStatusText())
        compare(board.displayClockFor("white"), 55000)
        compare(board.displayClockFor("black"), 50000)
        wall += 3000
        compare(board.displayClockFor("white"), 55000)
    }

    // A move's preview rolled back shows the live clock as of now, not as of
    // the preview.
    function test_aRolledBackMoveShowsTheClockAsOfNow() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        var gameId = "running4"
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        app.openGame(gameId)
        var board = screen.item
        endpoint.reply(Object.assign(boardState(gameId), {
            initial_clock_ms: 600000, white_time_ms: 60000, black_time_ms: 50000,
            legal_moves: [{from: "e2", to: "e4", promotion: null}]
        }))
        compare(board.displayClockFor("white"), 60000)
        board.onBoardGesture("e2", "e4")
        var moves = Array.prototype.filter.call(endpoint.sentMessages, function(message) {
            return message.type === "MakeMove"
        })
        compare(moves.length, 1)
        endpoint.reply({type: "MovePreview", game_id: gameId, request_id: moves[0].request_id, fen: e4,
                        turn: "black", last_move: ["e2", "e4"], white_time_ms: 60000, black_time_ms: 50000})
        compare(board.fen, e4)
        wall += 5000
        endpoint.reply({type: "MoveRejected", game_id: gameId, request_id: moves[0].request_id,
                        reason: "Not your turn"})
        compare(board.fen, startFen)
        compare(board.displayClockFor("white"), 55000)
    }

    // The stream's end stops the clock as of the finish: the board waits for
    // the final position with the time each side had left, and once that
    // position shows, a repeated end waits for nothing.
    function test_aStreamEndStopsTheClockAsOfTheFinish() {
        var wall = 1800000000000
        SteadyClock.reset(function() { return wall })
        var gameId = "running3"
        var e5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        app.openGame(gameId)
        var board = screen.item
        var running = Object.assign(boardState(gameId), {
            fen: e5, position_history: [startFen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1", e5],
            move_history: ["e4", "e5"], initial_clock_ms: 600000, white_time_ms: 60000, black_time_ms: 50000
        })
        endpoint.reply(running)
        compare(board.displayClockFor("white"), 60000)
        wall += 5400
        endpoint.reply({type: "GameFinished", game_id: gameId, rated: true, aborted: false})
        verify(board.awaitingFinalPosition && !board.gameOver)
        compare(board.displayClockFor("white"), 55000)
        compare(board.displayClockFor("black"), 50000)
        wall += 3000
        board.clockPulse += 1
        compare(board.displayClockFor("white"), 55000)

        endpoint.reply(Object.assign({}, running, {outcome: {result: "black", reason: "Time forfeit"}}))
        verify(board.gameOver && !board.awaitingFinalPosition)
        board.showGameOverDialog = false
        endpoint.reply({type: "GameFinished", game_id: gameId, rated: true, aborted: false})
        verify(board.gameOver && !board.awaitingFinalPosition)
        verify(board.topStatusText().indexOf("waiting for the final position") < 0, board.topStatusText())
    }

    // An abort the account's finish event names stands over the final
    // board's own outcome, whether the event came before the board opened
    // or while it waited for its final position.
    function test_aNamedAbortStandsOverTheFinalBoardsOutcome_data() {
        return [{tag: "before the first board", early: true}, {tag: "while the board waits", early: false}]
    }

    function test_aNamedAbortStandsOverTheFinalBoardsOutcome(data) {
        var gameId = "abrt0003"
        app.openGame(gameId)
        var board = screen.item
        var finish = {type: "GameFinished", game_id: gameId, rated: true, aborted: true}
        if (data.early) endpoint.reply(finish)
        else {
            endpoint.reply(boardState(gameId))
            endpoint.reply(finish)
            verify(board.awaitingFinalPosition)
        }
        var terminal = boardState(gameId)
        terminal.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(terminal)
        verify(board.gameOver)
        compare(board.gameResult, "aborted")
        compare(findChild(board, "gameOverSummary").text, "Aborted")
    }

    // An unavailable finish for the game being opened over a finished board
    // shows that game's outcome, with none of the old game's facts.
    function test_anUnavailableFinishForTheGameBeingOpenedDropsTheOldGamesFacts() {
        app.openGame("first02")
        var first = boardState("first02")
        first.variant = "chess960"
        first.opponent_player = {name: "Stockfish", ai_level: 5}
        first.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(first)
        var board = screen.item
        verify(board.gameOver && board.chess960 && board.reviewHistoryComplete)
        compare(board.opponentAiLevel, 5)
        app.openGame("second2")
        compare(screen.item, board)
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "second2", your_color: "white",
                        outcome: {result: "black", reason: "Checkmate"}})
        compare(board.gameId, "second2")
        compare(board.gameResult, "loss")
        verify(board.finalPositionUnavailable)
        verify(!board.chess960)
        compare(board.opponentAiLevel, 0)
        verify(!board.reviewHistoryComplete)
        verify(!board.moveHistoryIncomplete)
        verify(!board.skipHistorySnapshotRequest)
    }

    function test_anUnavailableFinishAfterAGapTakesTheLateFinalBoard() {
        var gameId = "linked01"
        var e4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var d5 = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var capture = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        var knight = "rnbqkb1r/ppp1pppp/5n2/3P4/8/8/PPPP1PPP/RNBQKBNR w KQkq - 1 3"
        app.openGame(gameId)
        var board = screen.item
        var initial = Object.assign(boardState(gameId), {
            position_id: 10, fen: e4, position_history: [startFen, e4], move_history: ["e4"], capture_history: []
        })
        endpoint.reply(initial)
        endpoint.reply(Object.assign({}, initial, {
            position_id: 12, previous_position_id: 11, fen: capture, turn: "black",
            position_history: null, move_history: null, capture_history: null, appended_move: "exd5"
        }))
        verify(board.moveHistoryIncomplete)
        endpoint.reply({type: "FinalPositionUnavailable", game_id: gameId, your_color: "white",
                        outcome: {result: "white", reason: "Resignation"}})
        verify(board.gameOver && board.finalPositionUnavailable && board.moveHistoryIncomplete)

        var positions = [startFen, e4, d5, capture, knight]
        var moves = ["e4", "d5", "exd5", "Nf6"]
        endpoint.reply(Object.assign({}, initial, {
            position_id: 13, fen: knight, turn: "white", legal_moves: [],
            position_history: positions, move_history: moves, capture_history: [{ply: 3, piece: "bP"}],
            outcome: {result: "white", reason: "Resignation"}, terminal_line_hash: "terminal"
        }))
        verify(board.gameOver && !board.finalPositionUnavailable && !board.moveHistoryIncomplete)
        compare(board.liveFen, knight)
        compare(board.moveHistory, moves)
        compare(board.positionHistory, positions)
        compare(board.reviewTerminalLineHash, "terminal")
        compare(board.gameResult, "win")
    }

    function test_rejectedReviewRestoresAuthoritativeBoardHistory_data() {
        return [
            {tag: "prefix arrived on Board", before: true, verified: true},
            {tag: "prefix arrived in Review", verified: true},
            {tag: "intermediate move and terminal capture", intermediate: true, verified: true},
            {tag: "terminal result at the same position", unchanged: true, verified: true},
            {tag: "final full snapshot replaces the prefix", replacement: true, verified: true},
            {tag: "legacy adjacent terminal delta", legacy: true, verified: true},
            {tag: "missing intermediate position", gap: true},
            {tag: "explicit wrong predecessor", wrong: true},
            {tag: "full prefix for another game", other: true},
            {tag: "terminal after incomplete history", incomplete: true},
            // The board read the start from its own board, though not the moves.
            {tag: "terminal after incomplete history on Board", before: true, incomplete: true, boardStart: true}
        ]
    }

    function test_rejectedReviewRestoresAuthoritativeBoardHistory(data) {
        var gameId = "finished"
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var afterD5 = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        var afterCapture = "rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2"
        var afterD4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
        var prefix = Object.assign(boardState(data.other ? "other001" : gameId), {
            fen: afterE4, position_id: 24, awaiting_final_position: true,
            position_history: [startFen, afterE4], move_history: data.incomplete ? [] : ["e4"],
            capture_history: [], initial_in_check: false
        })
        app.openGame(gameId)
        endpoint.reply({type: "GameStreamReconnecting", game_id: gameId, finish: {aborted: false, rated: false}})
        if (data.before) endpoint.reply(prefix)
        findChild(screen.item, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        endpoint.reply({type: "GameMoves", request_id: first.request_id, game_id: gameId,
                        moves: ["e4"], fens: [startFen, afterE4], line_hash: "old"})
        var review = screen.item
        compare(review.pgnGameId, gameId)
        if (!data.before) endpoint.reply(prefix)
        var delta = Object.assign(boardState(gameId), {
            position_id: 25, previous_position_id: 24, fen: afterD5,
            position_history: null, move_history: null, appended_move: "d5", awaiting_final_position: true
        })
        if (data.intermediate) endpoint.reply(delta)
        compare(screen.item, review)
        var finalFen = data.unchanged ? afterE4 : data.intermediate ? afterCapture : data.replacement ? afterD4 : afterE5
        var finalId = data.unchanged ? 24 : (data.legacy || data.wrong ? 25 : 27)
        var terminal = Object.assign({}, delta, {
            position_id: finalId, fen: finalFen, awaiting_final_position: false,
            terminal_line_hash: "terminal", outcome: {result: "white", reason: "Resignation"}
        })
        terminal.previous_position_id = data.intermediate ? 25 : data.wrong ? 21 : 24
        terminal.appended_move = data.unchanged ? null : data.intermediate ? "exd5" : "e5"
        if (data.legacy || data.gap || data.unchanged) delete terminal.previous_position_id
        if (data.gap) terminal.terminal_snapshot_available = true
        if (data.intermediate) terminal.appended_capture = "bP"
        if (data.replacement) {
            terminal.position_history = [startFen, afterD4]
            terminal.move_history = ["d4"]
            terminal.appended_move = null
            terminal.capture_history = []
        }
        endpoint.reply(terminal)
        var board = screen.item
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        verify(board.gameOver && !board.finalPositionUnavailable && !board.moveInputAvailable)
        compare(board.liveFen, finalFen)
        compare(board.reviewTerminalLineHash, "terminal")
        compare(board.reviewInitialFen, data.verified || data.boardStart ? startFen : "")
        var positions = data.intermediate ? [startFen, afterE4, afterD5, afterCapture]
            : data.unchanged ? [startFen, afterE4] : data.replacement ? [startFen, afterD4] : [startFen, afterE4, afterE5]
        var moves = data.intermediate ? ["e4", "d5", "exd5"]
            : data.unchanged ? ["e4"] : data.replacement ? ["d4"] : ["e4", "e5"]
        compare(board.positionHistory, data.verified ? positions : [finalFen])
        compare(board.moveHistory, data.verified ? moves : [])
        if (data.intermediate) compare(board.captureHistory, [{ply: 3, piece: "bP"}])
        // A gap the backend kept a snapshot for asks for it; otherwise the
        // finished board has all it can get and leaves the game's stream.
        var attachment = endpoint.sentMessages.filter(function(message) {
            return message.type === "LeaveGame" || message.type === "RequestBoardSnapshot"
        })
        compare(attachment, [{type: data.gap ? "RequestBoardSnapshot" : "LeaveGame", game_id: gameId}])
        findChild(board, "reviewFinishedGameButton").clicked()
        var retry = gameMoveRequests()[1]
        compare(retry.expected_initial_fen, data.verified || data.boardStart ? startFen : undefined)
        compare(retry.expected_line_hash, "terminal")
    }

    // A packet with no outcome that rejects Review's replay restores the
    // board as one whose final position is unavailable, which leaves the
    // game's stream as any finished board does.
    function test_aRejectingPacketWithoutAnOutcomeLeavesTheStream_data() {
        return [{tag: "another start", awaiting: false},
                {tag: "awaiting its final position without a history", awaiting: true}]
    }

    function test_aRejectingPacketWithoutAnOutcomeLeavesTheStream(data) {
        var gameId = "finished"
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var customStart = "4k3/4p3/8/8/8/8/4P3/4K3 w - - 0 17"
        var middle = "4k3/4p3/8/8/4P3/8/8/4K3 b - - 0 17"
        app.openGame(gameId)
        endpoint.reply({type: "GameStreamReconnecting", game_id: gameId, finish: {aborted: false, rated: false}})
        findChild(screen.item, "reviewWaitingGameButton").clicked()
        var first = gameMoveRequests()[0]
        endpoint.reply({type: "GameMoves", request_id: first.request_id, game_id: gameId,
                        moves: ["e4"], fens: [startFen, afterE4], initial_fen_inferred: data.awaiting})
        compare(screen.item.pgnGameId, gameId)
        var sent = endpoint.sentMessages.length
        endpoint.reply(Object.assign(boardState(gameId), data.awaiting
            ? {position_id: 30, fen: middle, position_history: null, move_history: null,
               awaiting_final_position: true, review_requires_initial_fen: true}
            : {position_id: 30, fen: middle, position_history: [customStart, middle], move_history: ["e4"]}))
        var board = screen.item
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        verify(board.finalPositionUnavailable)
        var attachment = endpoint.sentMessages.slice(sent).filter(function(message) {
            return message.type === "LeaveGame" || message.type === "RequestBoardSnapshot"
        })
        compare(attachment, [{type: "LeaveGame", game_id: gameId}])
    }

    // A rejecting packet that brings no start of its own leaves the board
    // the start it had when Review opened, and the game stays rated or casual.
    function test_aRestoredBoardKeepsWhatItKnewOfTheGame_data() {
        return [{tag: "rated", rated: true}, {tag: "casual", rated: false}]
    }

    function test_aRestoredBoardKeepsWhatItKnewOfTheGame(data) {
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        app.openGame("finished")
        var snapshot = Object.assign(boardState("finished"), {position_id: 5, fen: afterE4, rated: data.rated,
            position_history: [startFen, afterE4], move_history: ["e4"], outcome: {result: "white", reason: "Resignation"}})
        endpoint.reply(snapshot)
        var board = screen.item
        compare(board.reviewInitialFen, startFen)
        compare(board.resultRated, data.rated)
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", game_id: "finished", request_id: request.request_id,
                        moves: ["e4"], fens: [startFen, afterE4], line_hash: "archive"})
        compare(screen.item.pgnGameId, "finished")
        endpoint.reply(Object.assign({}, snapshot, {position_id: 6, position_history: null, move_history: null,
                                                    terminal_line_hash: "other"}))
        board = screen.item
        verify(String(screen.source).endsWith("BoardScreen.qml"))
        compare(board.reviewInitialFen, startFen)
        compare(board.resultRated, data.rated)
    }

    function test_lateFinalBoardKeepsThePendingFinishedGameReview_data() {
        return [
            {tag: "snapshot before replay", loaded: false, fallback: false, archiveResult: false},
            {tag: "snapshot after replay", loaded: true, fallback: false, archiveResult: false},
            {tag: "unavailable position before replay", loaded: false, fallback: true, archiveResult: false},
            {tag: "unavailable position after replay", loaded: true, fallback: true, archiveResult: false},
            {tag: "verified archive wins over late snapshot", loaded: true, fallback: false, archiveResult: true},
            {tag: "verified archive wins over earlier snapshot", loaded: false, fallback: false, archiveResult: true},
            {tag: "export already says rated", loaded: true, fallback: false, archiveResult: false, archiveRated: true},
            {tag: "export says casual", loaded: true, fallback: false, archiveResult: false, archiveRated: false},
            {tag: "unverified side", loaded: true, fallback: false, archiveResult: false, unverified: true},
            {tag: "unavailable position with a side", loaded: true, fallback: true, archiveResult: false, keepSide: true}
        ]
    }

    function test_lateFinalBoardKeepsThePendingFinishedGameReview(data) {
        app.openGame("finished")
        endpoint.reply(boardState("finished"))
        endpoint.reply({type: "GameFinished", game_id: "finished"})
        endpoint.reply({type: "GameStreamFailed", game_id: "finished"})
        var board = screen.item
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        verify(board.openingReview)
        var replay = {type: "GameMoves", request_id: request.request_id, game_id: "finished",
                      moves: [], fens: [startFen],
                      archive_outcome: data.archiveResult ? {result: "draw", termination: "Time expired"} :
                          {termination: "Unknown finish", termination_unspecified: true, draw_compatible: true}}
        if (data.archiveRated !== undefined) replay.archive_rated = data.archiveRated
        if (data.loaded) endpoint.reply(replay)

        var snapshot = boardState("finished")
        snapshot.rated = true
        snapshot.outcome = {result: "black", reason: "Resignation", rating_diff: 0}
        snapshot.opponent_player = {name: "Rival", rating: 1500, provisional: true}
        if (data.unverified) snapshot.your_color_unverified = true
        if (data.fallback) {
            snapshot.type = "FinalPositionUnavailable"
            if (!data.keepSide) snapshot.your_color = null
        }
        endpoint.reply(Object.assign({}, snapshot, {game_id: "unrelated"}))
        if (data.loaded) compare(screen.item.game.result, data.archiveResult ? "draw" : "")
        else compare(board.gameResult, "")
        endpoint.reply(snapshot)
        if (!data.loaded) {
            verify(board.openingReview)
            compare(board.gameResult, data.fallback ? "black" : "loss")
            endpoint.reply(replay)
        }
        var casual = data.archiveRated === false
        var sideless = (data.fallback && !data.keepSide) || data.unverified === true
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game.result, data.archiveResult ? "draw" : (sideless ? "black" : "loss"))
        compare(screen.item.game.termination, data.archiveResult ? "Time expired" : "Resignation")
        compare(screen.item.game.your_color, sideless ? null : "white")
        compare(screen.item.game.opponent_name, sideless ? null : "Rival")
        if (!sideless) {
            compare(screen.item.game.opponent_rating, 1500)
            compare(screen.item.game.opponent_provisional, true)
        }
        compare(screen.item.game.rating_diff, casual ? null : 0)
        compare(screen.item.game.rated, !casual)
        // A repeat of the final packet once Review has settled changes nothing.
        var settled = screen.item.game
        endpoint.reply(snapshot)
        compare(screen.item.pgnGameId, "finished")
        compare(screen.item.game, settled)
    }

    function test_finishedBoardReviewUsesVerifiedPerspective_data() {
        return [
            {tag: "orientation fallback", omitted: false, archiveSide: null},
            {tag: "omitted board side", omitted: true, archiveSide: null},
            {tag: "exact archive establishes a side", omitted: false, archiveSide: "black"}
        ]
    }

    function test_finishedBoardReviewUsesVerifiedPerspective(data) {
        app.openGame("neutral1")
        var snapshot = boardState("neutral1")
        snapshot.rated = true
        snapshot.opponent_player = {name: "Unverified seat", rating: 1510}
        snapshot.outcome = {result: "black", reason: "Resignation"}
        if (data.omitted) delete snapshot.your_color
        else snapshot.your_color_unverified = true
        endpoint.reply(snapshot)
        compare(screen.item.yourColor, "white")
        compare(screen.item.statusText, "Black won · Resignation")
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "neutral1",
                        moves: [], fens: [startFen], your_color: data.archiveSide})
        var review = screen.item
        compare(review.game.your_color, data.archiveSide)
        compare(review.game.result, data.archiveSide ? "win" : "black")
        compare(review.game.opponent_name, null)
        compare(review.game.opponent_rating, null)
        compare(review.game.rating_diff, null)
        compare(findChild(review, "reviewOpponentName").text, data.archiveSide ? "vs Opponent" : "Side unavailable")
    }

    function test_reviewKeepsTheOpponentsProvisionalMark_data() {
        return [
            {tag: "from the History row", rowProvisional: true, archiveOpponent: null, text: "(1555?)"},
            {tag: "the archive marks it", rowProvisional: false,
             archiveOpponent: {name: "Owl", rating: 1555, provisional: true}, text: "(1555?)"},
            {tag: "an established archive rating clears it", rowProvisional: true,
             archiveOpponent: {name: "Owl", rating: 1600}, text: "(1600)"}
        ]
    }

    // Lichess writes a provisional rating "1555?" in its game list and on the
    // analysis board; Review and the History row it returns to keep the mark.
    function test_reviewKeepsTheOpponentsProvisionalMark(data) {
        var historyRequest = applyHistoryFilters("rapid")
        var history = screen.item
        var game = {game_id: "provis01", opponent_name: "Owl", opponent_rating: 1555, your_color: "black",
                    result: "win", termination: "Checkmate", rating_diff: 6, rated: true, pgn_fallback: true,
                    opponent_provisional: data.rowProvisional}
        endpoint.reply({type: "GameHistory", request_id: historyRequest, games: [game], next_cursor: null})
        var card = archiveRows(history)[0]
        compare(findChild(card, "historyOpponentRating").text, data.rowProvisional ? "(1555?)" : "(1555)")
        var retry = findChild(card, "historyRetryReview")
        verify(retry.visible && waitForRendering(history))
        mouseClick(retry)
        var request = gameMoveRequests().slice(-1)[0]
        var packet = {type: "GameMoves", request_id: request.request_id, game_id: game.game_id,
                      moves: [], fens: [startFen], your_color: "black"}
        if (data.archiveOpponent) packet.archive_opponent = data.archiveOpponent
        endpoint.reply(packet)
        var review = screen.item
        compare(review.pgnGameId, game.game_id)
        compare(findChild(review, "reviewOpponentRating").text, data.text)
        findChild(app, "topBarBackButton").clicked()
        var returned = screen.item
        compare(findChild(archiveRows(returned)[0], "historyOpponentRating").text, data.text)
    }

    // Found by a random-input run: a finish without its final position on a
    // second board, after the same on a first, cleared the status while the
    // notice filled the details beside it. The status width followed its own
    // Fit-sized implicitWidth, which the details' room followed in turn, and
    // Qt reported a binding loop on PlayerBar's status text.
    function test_aSecondUnavailableFinishLaysOutTheStatusInOnePass() {
        failOnWarning(/Binding loop/)
        app.openGame("first01")
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "first01",
                        outcome: {result: "black", reason: "Checkmate"}})
        app.openGame("second1")
        endpoint.reply({type: "BoardState", game_id: "second1",
                        fen: "r3k2r/1ppppppp/p7/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 2", your_color: "white",
                        turn: "white", white_time_ms: 300000, black_time_ms: 300000,
                        legal_moves: [{from: "e1", to: "g1", promotion: null}, {from: "e1", to: "c1", promotion: null}],
                        position_history: ["r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1",
                                           "r3k2r/1ppppppp/p7/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 2"],
                        move_history: ["a6"]})
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "second1", your_color: "white",
                        outcome: {result: "black", reason: "Checkmate", rating_diff: -5},
                        opponent: {name: "Owl", rating: 1750}})
        var board = screen.item
        verify(waitForRendering(board))
        compare(board.gameResult, "loss")
        var notice = findChild(board, "finalPositionNoticeText")
        compare(notice.text, "Final position unavailable · showing last loaded position")
        // The status keeps the line first, and the details never overlap it.
        var status = findChild(board, "playerStatusText")
        var detail = findChild(board, "statusDetail")
        if (status.visible && detail.width > 0)
            verify(status.mapToItem(board, status.width, 0).x <= detail.mapToItem(board, 0, 0).x + 0.5)
    }

    function test_aFinishedBoardsReviewKeepsTheProvisionalMark_data() {
        return [
            {tag: "provisional", provisional: true, text: "(1555?)"},
            {tag: "established", provisional: false, text: "(1555)"}
        ]
    }

    function test_aFinishedBoardsReviewKeepsTheProvisionalMark(data) {
        app.openGame("provis02")
        var snapshot = boardState("provis02")
        snapshot.rated = true
        snapshot.opponent_player = {name: "Owl", rating: 1555, provisional: data.provisional}
        snapshot.outcome = {result: "white", reason: "Resignation", rating_diff: 6}
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "provis02",
                        moves: [], fens: [startFen], your_color: "white"})
        var review = screen.item
        compare(review.pgnGameId, "provis02")
        compare(findChild(review, "reviewOpponentRating").text, data.text)
    }

    // A board built from FinalPositionUnavailable takes the opponent's whole
    // identity from it: the player bar shows the title and provisional mark,
    // and Review gets the mark when its reply has no archive opponent (the
    // backend drops it at AppLoad's size limit). Coming from another game's
    // board, nothing of that game's opponent stays: not its title, mark or
    // status, nor its id, which would open a chat for this game.
    // The app opens another game on a new board, but a board handed another
    // game anyway opens it as that new board would: Game actions and Moves
    // close, as a Resign armed there was the old game's; drawing stops, as
    // the first taps are meant as moves; and your side is at the bottom. In
    // the same game, a flip stays.
    function test_aGameThatReplacesAnotherOpensAsNew_data() {
        return [
            {tag: "game actions open", state: "actions"},
            {tag: "moves open", state: "moves"},
            {tag: "drawing", state: "drawing"},
            {tag: "flipped", state: "flip"},
            {tag: "flipped, then an unavailable final position", state: "flip", unavailable: true},
            {tag: "drawing, then an unavailable final position", state: "drawing", unavailable: true},
            {tag: "flipped, same game", state: "flip", sameGame: true}
        ]
    }

    function test_aGameThatReplacesAnotherOpensAsNew(data) {
        app.openGame("first001")
        var first = boardState("first001")
        first.legal_moves = [{from: "e2", to: "e4", uci: "e2e4", san: "e4"}]
        endpoint.reply(first)
        var board = screen.item
        if (data.state === "actions") {
            findChild(board, "boardGameActionsButton").clicked()
            verify(findChild(board, "gameActionsLoader").active)
        } else if (data.state === "moves") {
            findChild(board, "boardMovesButton").clicked()
            verify(findChild(board, "moveHistoryLoader").active)
        } else if (data.state === "drawing") {
            board.setAnnotationMode(true)
            board.toggleAnnotation("e2", "e4")
            compare(board.boardAnnotations.length, 1)
        } else {
            board.manualFlip = true
            compare(board.bottomColor, "black")
        }
        var next = data.sameGame ? "first001" : "second01"
        if (!data.sameGame) app.openGame(next)
        if (data.unavailable) {
            endpoint.reply({type: "FinalPositionUnavailable", game_id: next, review_supported: true,
                            your_color: "white", opponent: {name: "Owl", rating: 1750},
                            outcome: {result: "white", reason: "Resignation"}})
        } else {
            var later = boardState(next)
            later.position_id = 2
            later.legal_moves = [{from: "d2", to: "d4", uci: "d2d4", san: "d4"}]
            endpoint.reply(later)
        }
        compare(screen.item, board)
        compare(board.gameId, next)
        verify(!findChild(board, "gameActionsLoader").active)
        verify(!findChild(board, "moveHistoryLoader").active)
        verify(!board.annotationMode)
        compare(board.boardAnnotations.length, 0)
        compare(board.manualFlip, data.sameGame === true)
        compare(board.bottomColor, data.sameGame ? "black" : "white")
        if (data.state === "drawing" && !data.unavailable)
            compare(findChild(findChild(board, "topPlayerBar"), "playerStatusText").text, "Your move")
    }

    function test_anUnavailableFinalPositionCarriesTheOpponentsIdentity_data() {
        return [
            {tag: "provisional and titled", before: false, provisional: true, title: "FM", text: "(1750?)"},
            {tag: "after another game's titled, provisional opponent", before: true, provisional: false, title: "",
             text: "(1750)"}
        ]
    }

    function test_anUnavailableFinalPositionCarriesTheOpponentsIdentity(data) {
        if (data.before) {
            app.openGame("other001")
            var earlier = boardState("other001")
            earlier.opponent_player = {id: "gm1", name: "Magnus", title: "GM", rating: 2800, provisional: true}
            endpoint.reply(earlier)
            endpoint.reply({type: "PlayerStatuses", game_id: "other001",
                            players: [{id: "gm1", title: "GM", online: true, patron: true}]})
            verify(screen.item.opponentStatusKnown)
            compare(screen.item.opponentId, "gm1")
        }
        app.openGame("fpu00001")
        var opponent = {name: "Owl", rating: 1750, provisional: data.provisional}
        if (data.title) opponent.title = data.title
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "fpu00001", review_supported: true,
                        your_color: "white", opponent: opponent,
                        outcome: {result: "white", reason: "Resignation"}})
        var board = screen.item
        verify(board.gameOver && board.finalPositionUnavailable)
        compare(board.opponentName, "Owl")
        compare(board.opponentTitle, data.title)
        compare(board.opponentProvisional, data.provisional)
        compare(board.opponentId, "")
        verify(!board.opponentStatusKnown)
        compare(board.opponentStatusTitle, "")
        verify(!findChild(board, "gameChat").available)
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: "fpu00001",
                        moves: [], fens: [startFen], your_color: "white"})
        compare(screen.item.pgnGameId, "fpu00001")
        compare(findChild(screen.item, "reviewOpponentRating").text, data.text)
    }

    // A board handed another game's unavailable finish keeps nothing the old
    // game said of itself: an arena game's event no longer takes the casual
    // game's result to the next arena pairing, as a new board's would not.
    function test_anUnavailableFinishOfAnotherGameForgetsTheOldGame() {
        app.openGame("event001")
        var state = boardState("event001")
        state.your_player = {id: "player", name: "player", rating: 1500, title: "CM", provisional: true}
        state.opponent_player = {id: "rival", name: "Rival", ai_level: 0}
        state.paired_event = "arena"
        state.initial_clock_ms = 180000
        state.speed = "blitz"
        state.position_id = 3
        state.fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        state.turn = "black"
        state.position_history = [startFen, state.fen]
        state.move_history = ["e4"]
        state.last_move = "e2e4"
        endpoint.reply(state)
        var board = screen.item
        compare(board.pairedEvent, "arena")
        compare(board.initialClockMs, 180000)
        compare(board.gameSpeed, "blitz")
        compare(board.yourName, "player")
        verify(board.lastMove !== null)
        compare(board.livePositionId, 3)
        app.openGame("casual01")
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "casual01", review_supported: true,
                        your_color: "white", opponent: {id: "owl", name: "Owl", rating: 1750},
                        outcome: {result: "white", reason: "Resignation"}})
        compare(screen.item, board)
        verify(board.finishedGameSelected)
        compare(board.pairedEvent, "")
        compare(board.yourName, "")
        compare(board.yourRating, null)
        compare(board.yourTitle, "")
        verify(!board.yourProvisional)
        compare(board.initialClockMs, null)
        compare(board.gameSpeed, "")
        compare(board.lastMove, null)
        verify(!board.inCheck)
        verify(!Number.isInteger(board.livePositionId))
        compare(board.captureHistory, null)
        endpoint.reply({type: "GameStarted", game_id: "event002", speed: "blitz", board_supported: true,
                        paired_event: "arena"})
        compare(app.selectedGameId, "casual01")
    }

    // An unavailable finish of the same game that cannot name a side clears
    // the opponent's name, and with it what Lichess said of their account:
    // no title, patron wings or flair stand on an unnamed player.
    function test_aSidelessUnavailableFinishClearsTheWholeOpponent() {
        app.openGame("same0001")
        var state = boardState("same0001")
        state.opponent_player = {id: "gm1", name: "Magnus", title: "GM", rating: 2800, provisional: true}
        endpoint.reply(state)
        endpoint.reply({type: "PlayerStatuses", game_id: "same0001",
                        players: [{id: "gm1", title: "GM", online: true, patron: true, flair: "activity.lichess"}]})
        var board = screen.item
        var top = findChild(board, "topPlayerBar")
        verify(top.patron && top.playerTitle === "GM")
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "same0001", review_supported: true,
                        outcome: {result: "white", reason: "Resignation"}})
        verify(board.gameOver && board.finalPositionUnavailable && top.visible)
        compare(top.playerName, "Opponent")
        compare(top.playerTitle, "")
        verify(!top.patron)
        compare(top.flair, "")
        compare(board.opponentId, "")
        verify(!board.opponentStatusKnown)
        endpoint.reply({type: "PlayerStatuses", game_id: "same0001",
                        players: [{id: "gm1", title: "GM", online: true, patron: true}]})
        verify(!top.patron)
    }

    function test_archiveOutcomeEnrichesOnlyTheRequestedReview() {
        app.openGameReview("archive1", null)
        var first = gameMoveRequests().slice(-1)[0]
        var packet = {type: "GameMoves", request_id: first.request_id, game_id: "other001",
                      moves: [], fens: [startFen], rating_diff: 0,
                      archive_outcome: {result: "black", termination: "Resignation"}}
        endpoint.reply(packet)
        verify(String(screen.source).endsWith("GameHistoryScreen.qml"))
        endpoint.reply(Object.assign({}, packet, {game_id: "archive1"}))
        compare(screen.item.game.result, "black")
        compare(screen.item.game.rating_diff, 0)
        compare(screen.item.gameDetailsLabel(), "Resignation")

        app.navigateTo("GameHistoryScreen.qml")
        app.openGameReview("archive2", {game_id: "archive2", opponent_name: "Owl", result: "loss"})
        var second = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", request_id: second.request_id, game_id: "archive2",
                        moves: [], fens: [startFen], archive_outcome: {termination: "Resignation"}})
        compare(screen.item.game.result, "loss")
        compare(screen.item.game.opponent_name, "Owl")
        compare(screen.item.gameDetailsLabel(), "Resignation")
    }

    function test_ratingBeforeFirstBoardSnapshot_data() {
        return [{tag: "first snapshot terminal", firstSnapshotFinished: true},
                {tag: "first snapshot active", firstSnapshotFinished: false}]
    }

    function test_ratingBeforeFirstBoardSnapshot(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        verify(screen.item.awaitingBoard)
        endpoint.reply({type: "RatingDiff", game_id: "selected", rating_diff: 7})
        endpoint.reply({type: "RatingDiff", game_id: "other", rating_diff: 90})
        compare(screen.item.topStatusText(), "Loading game…")

        var snapshot = boardState("selected")
        if (data.firstSnapshotFinished)
            snapshot.outcome = {result: "white", reason: "Opponent resigned"}
        endpoint.reply(snapshot)
        if (!data.firstSnapshotFinished) {
            compare(screen.item.statusText, "")
            endpoint.finishGame("selected", "white", "Opponent resigned")
        }
        verify(screen.item.gameOver)
        compare(screen.item.statusText, "You won · Opponent resigned · +7 rating")
        compare(findChild(screen.item, "gameOverSummary").text,
                "You won · Opponent resigned · +7 rating")

        app.navigateTo("HomeScreen.qml")
        app.openGame("different")
        endpoint.reply({type: "RatingDiff", game_id: "selected", rating_diff: 7})
        var nextSnapshot = boardState("different")
        nextSnapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(nextSnapshot)
        compare(screen.item.statusText, "Draw")
    }

    function test_finishedSnapshotSuppliesRatingWhenTheAccountEventWasMissed() {
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "RatingDiff", game_id: "finished", rating_diff: -7})
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.your_color = "black"
        snapshot.outcome = {result: "white", reason: "Resignation", rating_diff: -7}
        endpoint.reply(snapshot)
        compare(screen.item.statusText, "You lost · Resignation · \u22127 rating")
        endpoint.reply({type: "RatingDiff", game_id: "finished", rating_diff: -7})
        compare(screen.item.statusText, "You lost · Resignation · \u22127 rating")
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var review = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(review.type, "RequestGameMoves")
        endpoint.reply({type: "GameMoves", request_id: review.request_id, moves: [],
                        fens: [startFen]})
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        compare(screen.item.game.rating_diff, -7)
    }

    function test_casualBoardClearsBufferedAndLateRatingChanges_data() {
        return [{tag: "terminal snapshot", source: "snapshot"},
                {tag: "unavailable position", source: "fallback"},
                {tag: "account finish before mode-less snapshot", source: "finish"},
                {tag: "late casual mode", source: "late-finish"}]
    }

    function test_casualBoardClearsBufferedAndLateRatingChanges(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("casual01")
        var board = screen.item
        var delta = {type: "RatingDiff", game_id: "casual01", rating_diff: 14}
        endpoint.reply(delta)
        endpoint.reply({type: "GameFinished", game_id: "different", rated: false})
        compare(board.gameRatingChange.diff, 14)

        var result = {result: "white", reason: "Resignation", rating_diff: 14}
        var snapshot = boardState("casual01")
        snapshot.outcome = result
        if (data.source === "finish") endpoint.reply({type: "GameFinished", game_id: "casual01", rated: false})
        else if (data.source === "late-finish") {
            endpoint.reply({type: "GameFinished", game_id: "casual01"})
            endpoint.reply({type: "GameFinished", game_id: "casual01", rated: false, metadata_only: true})
        } else snapshot.rated = false
        if (data.source === "fallback") {
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "casual01", rated: false,
                            your_color: "white", outcome: result, review_supported: true})
        } else endpoint.reply(snapshot)

        verify(board.gameOver)
        compare(board.resultRated, false)
        compare(board.resultRatingDiff, null)
        compare(board.statusText, "You won · Resignation")
        endpoint.reply(delta)
        compare(board.gameRatingChange, null)
        findChild(board, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMoves", game_id: "casual01", request_id: request.request_id,
                        moves: [], fens: [startFen], rating_diff: 14})
        compare(screen.item.game.rated, false)
        compare(screen.item.game.rating_diff, null)
    }

    function test_casualSnapshotClearsTheRatingInAnAlreadyPendingReview() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("casual01")
        var snapshot = boardState("casual01")
        snapshot.outcome = {result: "white", reason: "Resignation", rating_diff: 14}
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply(Object.assign({}, snapshot, {rated: false}))
        compare(screen.item.resultRatingDiff, null)
        endpoint.reply({type: "RatingDiff", game_id: "casual01", rating_diff: 15})
        endpoint.reply({type: "GameMoves", game_id: "casual01", request_id: request.request_id,
                        moves: [], fens: [startFen]})
        compare(screen.item.game.rated, false)
        compare(screen.item.game.rating_diff, null)
    }

    function test_terminalSnapshotCanFillInAZeroRatingChange() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        compare(screen.item.statusText, "Draw")
        snapshot.outcome.rating_diff = 0
        endpoint.reply(snapshot)
        compare(screen.item.statusText, "Draw · \u00b10 rating")
    }

    function test_aReasonThatNamesTheOutcomeStandsAlone_data() {
        return [
            {tag: "agreement", result: "draw", reason: "Draw by agreement", expected: "Draw by agreement"},
            {tag: "agreement with rating", result: "draw", reason: "Draw by agreement", diff: -3,
             expected: "Draw by agreement · \u22123 rating"},
            {tag: "repetition", result: "draw", reason: "Threefold repetition",
             expected: "Draw · Threefold repetition"},
            {tag: "bare draw", result: "draw", reason: "Draw", expected: "Draw"},
            {tag: "a word that only starts alike", result: "draw", reason: "Drawn by the arbiter",
             expected: "Draw · Drawn by the arbiter"},
            {tag: "win", result: "white", reason: "Checkmate", expected: "You won · Checkmate"}
        ]
    }

    // "Draw · Draw by agreement" says the outcome twice; the reason that
    // already names it stands alone, on the status line and the result card.
    function test_aReasonThatNamesTheOutcomeStandsAlone(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: data.result, reason: data.reason}
        if (data.diff !== undefined) snapshot.outcome.rating_diff = data.diff
        endpoint.reply(snapshot)
        compare(screen.item.statusText, data.expected)
        compare(findChild(screen.item, "gameOverSummary").text, data.expected)
    }

    // Another game's refused export holds every review back. A game whose
    // review was never asked for says when its review comes, not "Retry";
    // the game that was refused says Retry, then "Retry review".
    function test_aFirstReviewDuringAnotherGamesWaitIsNotARetry() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "white", reason: "Checkmate"}
        endpoint.reply(snapshot)
        var review = findChild(screen.item, "reviewFinishedGameButton")
        review.clicked()
        var request = gameMoveRequests().slice(-1)[0]
        endpoint.reply({type: "GameMovesFailed", request_id: request.request_id,
                        message: "Lichess limited game export requests.", retry_after_ms: 60000})
        compare(review.text, "Retry available shortly")

        app.navigateTo("HomeScreen.qml")
        app.openGame("second01")
        var second = boardState("second01")
        second.outcome = {result: "black", reason: "Resignation"}
        endpoint.reply(second)
        compare(screen.item.gameId, "second01")
        review = findChild(screen.item, "reviewFinishedGameButton")
        verify(review.visible && !review.enabled)
        compare(review.text, "Review available soon")
        app.gameExportRetryAt = Date.now() + 50
        tryCompare(review, "enabled", true)
        compare(review.text, "Review game")
    }

    function test_lateAbortCorrectsTheBoardAndReview_data() {
        return [{tag: "pending replay", pending: true}, {tag: "open replay", pending: false},
                {tag: "pending replay, stream's finish", pending: true, stream: true},
                {tag: "open replay, stream's finish", pending: false, stream: true}]
    }

    function test_lateAbortCorrectsTheBoardAndReview(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("abrt0001")
        var snapshot = boardState("abrt0001")
        snapshot.rated = true
        snapshot.outcome = {result: "white", reason: "Resignation", rating_diff: 14}
        endpoint.reply(snapshot)
        compare(screen.item.statusText, "You won · Resignation · +14 rating")
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = gameMoveRequests().slice(-1)[0]
        var replay = {type: "GameMoves", game_id: "abrt0001", request_id: request.request_id,
                      moves: [], fens: [startFen], archive_rated: true, rating_diff: 14,
                      archive_outcome: {result: "win", termination: "Resignation"}}
        if (!data.pending) {
            endpoint.reply(replay)
            compare(screen.item.game.result, "win")
            compare(screen.item.game.rating_diff, 14)
        }

        endpoint.reply({type: "GameFinished", game_id: "another", aborted: true})
        if (data.stream) {
            endpoint.reply({type: "GameStreamReconnecting", game_id: "another", finish: {rated: true, aborted: true}})
            endpoint.reply({type: "GameStreamReconnecting", game_id: "abrt0001", finish: {rated: true, aborted: true}})
        } else endpoint.reply({type: "GameFinished", game_id: "abrt0001", rated: true, aborted: true})
        // A finished board leaves reconnects alone; the account's own finish
        // event, which the stream's finish repeats, corrects its card.
        if (data.pending && !data.stream) compare(screen.item.statusText, "Aborted")
        var delta = {type: "RatingDiff", game_id: "abrt0001", rating_diff: 14}
        endpoint.reply(delta)
        if (data.pending) endpoint.reply(replay)
        endpoint.reply(delta)
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        compare(screen.item.game.result, "aborted")
        compare(screen.item.game.termination, "Aborted")
        compare(screen.item.game.rated, true)
        compare(screen.item.game.rating_diff, null)
        compare(findChild(screen.item, "reviewResult").text, "Aborted")
        verify(!findChild(screen.item, "reviewRatingChange").visible)
    }

    function test_reviewRating_data() {
        return [{tag: "event during export", source: "pending", expected: 0},
                {tag: "event after export", source: "loaded", expected: -7},
                {tag: "export only", source: "export", expected: 6}]
    }

    function test_reviewRating(data) {
        app.navigateTo("HomeScreen.qml")
        app.openGame("finished")
        var snapshot = boardState("finished")
        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        findChild(screen.item, "reviewFinishedGameButton").clicked()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestGameMoves")

        var rating = {type: "RatingDiff", game_id: "finished", rating_diff: data.expected}
        if (data.source === "pending") endpoint.reply(rating)
        endpoint.reply({type: "RatingDiff", game_id: "other", rating_diff: 90})
        var reply = {type: "GameMoves", request_id: request.request_id,
                     moves: ["e4"], fens: [startFen, startFen]}
        if (data.source === "export") reply.rating_diff = data.expected
        endpoint.reply(reply)
        verify(String(screen.source).endsWith("GameReviewScreen.qml"))
        var review = screen.item
        review.goNext()
        if (data.source === "loaded") {
            compare(review.game.rating_diff, null)
            endpoint.reply(rating)
        }
        endpoint.reply({type: "RatingDiff", game_id: "other", rating_diff: 91})
        compare(review.game.rating_diff, data.expected)
        compare(review.currentIndex, 1)
    }

    function test_playerStatusesReachOnlyTheSelectedBoardAndSurviveAnUpdate() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.opponent_player = {id: "bob", name: "Bob"}
        endpoint.reply(snapshot)
        var playerBar = findChild(screen.item, "topPlayerBar")
        var title = findChild(playerBar, "playerTitleText")
        var profile = findChild(playerBar, "playerProfileText")
        var statuses = {type: "PlayerStatuses", game_id: "other",
                        players: [{id: "bob", title: "GM", online: true, patron: true}]}
        endpoint.reply(statuses)
        compare(title.text, "")
        verify(profile.text.indexOf("Patron") === -1)

        statuses.game_id = "selected"
        endpoint.reply(statuses)
        compare(title.text, "GM")
        verify(profile.text.indexOf("Patron") !== -1)
        endpoint.reply(snapshot)
        compare(title.text, "GM")
        verify(profile.text.indexOf("Patron") !== -1)
    }

    // Lichess's status of the account's own player (whatever the case of
    // its id) shows on the account's bar, as the opponent's does on theirs,
    // and a later status that leaves something out clears it. A board says
    // nothing of either player before Lichess's status, nor after another
    // game takes it.
    function test_yourOwnStatusShowsOnYourBar() {
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.your_player = {id: "player", name: "Player", rating: 1800}
        snapshot.opponent_player = {id: "rival", name: "Rival", rating: 1810}
        endpoint.reply(snapshot)
        var mine = findChild(screen.item, "bottomPlayerBar")
        var theirs = findChild(screen.item, "topPlayerBar")
        compare(mine.presenceText, "")
        compare(findChild(mine, "playerProfileText").text, "")
        compare(findChild(theirs, "playerProfileText").text, "")
        endpoint.reply({type: "PlayerStatuses", game_id: "selected", players: [
            {id: "Player", online: true, playing: false, streaming: true, patron: true,
             flair: "symbols.white-heart", title: "FM"},
            {id: "rival", online: true, playing: true}]})
        compare(mine.presenceText, "Online")
        compare(findChild(mine, "playerTitleText").text, "FM")
        compare(findChild(mine, "playerProfileText").text, "Online · Live · Patron · White heart")
        compare(theirs.presenceText, "Playing")
        compare(findChild(theirs, "playerTitleText").text, "")
        endpoint.reply({type: "PlayerStatuses", game_id: "selected", players: [{id: "player"}]})
        compare(mine.presenceText, "Offline")
        compare(findChild(mine, "playerTitleText").text, "")
        compare(findChild(mine, "playerProfileText").text, "Offline")
        // The opponent's flags fall back the same way.
        endpoint.reply({type: "PlayerStatuses", game_id: "selected", players: [{id: "rival", online: true}]})
        compare(theirs.presenceText, "Online")
        compare(findChild(theirs, "playerProfileText").text, "Online")
        endpoint.reply({type: "PlayerStatuses", game_id: "selected", players: [{id: "rival"}]})
        compare(theirs.presenceText, "Offline")
        compare(findChild(theirs, "playerProfileText").text, "Offline")

        endpoint.reply({type: "PlayerStatuses", game_id: "selected", players: [
            {id: "player", online: true, streaming: true, patron: true, flair: "symbols.white-heart", title: "FM"},
            {id: "rival", online: true, playing: true, streaming: true, patron: true}]})
        compare(findChild(mine, "playerProfileText").text, "Online · Live · Patron · White heart")
        app.openGame("next")
        var next = boardState("next")
        next.your_player = snapshot.your_player
        next.opponent_player = snapshot.opponent_player
        endpoint.reply(next)
        compare(screen.item.gameId, "next")
        compare(findChild(screen.item, "bottomPlayerBar"), mine)
        compare(findChild(mine, "playerTitleText").text, "")
        compare(findChild(mine, "playerProfileText").text, "")
        compare(findChild(theirs, "playerProfileText").text, "")
    }

    function test_tabletPlayerBarKeepsTheRatingVisibleWhenTheNameIsWide() {
        app.navigateTo("HomeScreen.qml")
        app.openGame("selected")
        var snapshot = boardState("selected")
        snapshot.your_player = {id: "player", rating: 1800}
        snapshot.opponent_player = {id: "bob", name: "WWWWWWWWWWWWWWWWWWWW",
                                    title: "GM", rating: 2700, provisional: true}
        snapshot.captured_by_black = ["wQ", "wR"]
        snapshot.initial_clock_ms = 600000
        endpoint.reply(snapshot)
        endpoint.reply({type: "PlayerStatuses", game_id: "selected",
                        players: [{id: "bob", online: true, playing: true,
                                   streaming: true, patron: true}]})

        var board = screen.item
        var bar = findChild(board, "topPlayerBar")
        var name = findChild(bar, "playerNameText")
        var rating = findChild(bar, "playerRatingText")
        var profile = findChild(bar, "playerProfileText")
        verify(rating !== null)
        tryCompare(name, "truncated", true)
        compare(rating.text, "(2700?)")
        verify(!rating.truncated)
        verify(rating.x + rating.width <= rating.parent.width)
        verify(!profile.truncated)
        verify(profile.text.indexOf("Patron") !== -1)

        board.manualFlip = true
        var bottomBar = findChild(board, "bottomPlayerBar")
        compare(findChild(bottomBar, "playerRatingText").text, "(2700?)")
        compare(rating.text, "(1800)")

        snapshot.outcome = {result: "draw", reason: "Draw"}
        endpoint.reply(snapshot)
        var finalProfile = findChild(bottomBar, "playerProfileText")
        verify(finalProfile.text.indexOf("Playing") === -1)
        verify(finalProfile.text.indexOf("Patron") !== -1)
    }

    // The backend can verify the same account again (a fresh check after a
    // reconnect). Its chat and action waits are the ones counting, not a
    // copy to save and restore: right after the clock went back, before the
    // waits' watch looked, a restored copy knew no time left and ended them.
    function test_theSameAccountVerifiedAgainKeepsItsWaitsCounting() {
        var chatWait = findChild(app, "chatCooldown")
        var actionWait = findChild(app, "gameActionCooldown")
        endpoint.reply({type: "ChatFailed", game_id: "active", text: "Hello", message: "Wait.",
                        retry_after_ms: 60000})
        endpoint.reply({type: "GameActionCooldown", retry_after_ms: 90000, wait_reason: "unavailable"})
        verify(chatWait.running && actionWait.running && actionWait.unavailable)
        var chatAt = chatWait.retryAt
        var actionAt = actionWait.retryAt
        var waits = [chatWait, actionWait]
        try {
            waits.forEach(function(wait) { wait.wallClock = function() { return Date.now() - 600000 } })
            endpoint.reply({type: "TokenVerified", username: "player"})
            compare(app.username, "player")
            compare(chatWait.retryAt, chatAt)
            compare(actionWait.retryAt, actionAt)
            verify(actionWait.unavailable)
        } finally {
            waits.forEach(function(wait) { wait.wallClock = function() { return Date.now() } })
        }
        verify(chatWait.running && actionWait.running)
    }

    // An open challenge or a computer game asked for keeps the routes it
    // holds, for an answer that names a wait without its group. Its answer,
    // a game or a refusal, ends the request and its routes go; another
    // request's stay until its own answer.
    function test_anAnsweredCreationForgetsItsRoutes_data() {
        return [{tag: "computer game made", send: "ChallengeAi", answer: "ComputerGameCreated"},
                {tag: "open challenge made", send: "CreateOpenChallenge", answer: "OpenChallengeCreated"},
                {tag: "refused", send: "ChallengeAi", answer: "MatchCreationFailed"}]
    }

    function test_anAnsweredCreationForgetsItsRoutes(data) {
        var waiting = app.nextRequestId()
        app.sendToBackend({type: "CreateOpenChallenge", request_id: waiting})
        var request = app.nextRequestId()
        app.sendToBackend({type: data.send, request_id: request})
        compare(Object.keys(app.creationRoutesByRequest).sort(), [String(waiting), String(request)].sort())
        var url = "https://lichess.org/ovdODEHx"
        endpoint.reply({type: data.answer, request_id: request, game_id: "ovdODEHx", message: "No bots now",
                        url: url, qr_codes: {}, url_white: url + "?color=white", url_black: url + "?color=black"})
        compare(Object.keys(app.creationRoutesByRequest), [String(waiting)])
    }
}

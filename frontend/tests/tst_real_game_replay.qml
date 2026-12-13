import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock
import "RealGames.js" as RealGames

// Real games, replayed move by move through the screens a player watches
// them on: the live board, its history view and Review. Every position's
// marks are compared with python-chess's reading of the same position
// (RealGames.js): the last move's squares, the checked king, the material
// balance and trays, the side to move, the move label and the score sheet.
// Games Lichess analysed check Review's judgment counts and jumps against
// the counts Lichess gave each player.
TestCase {
    name: "RealGameReplay"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property var problems: []

    function init() {
        SeekMemory.reset()
        SteadyClock.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        problems = []
    }

    function same(a, b) { return JSON.stringify(a) === JSON.stringify(b) }

    // Collects every mismatch, so one failure reports the whole replay.
    function expect(game, ply, what, got, want) {
        if (same(got, want)) return
        problems.push(game.id + " ply " + ply + " " + what + ": got " + JSON.stringify(got) +
                      ", want " + JSON.stringify(want))
    }

    function verifyNoProblems() {
        compare(problems.length, 0, problems.slice(0, 12).join("\n"))
    }

    // Python-chess's last-move squares as Lichess would mark them: the king's
    // own squares for castling.
    function lastMoveFor(game, ply) {
        return ply === 0 ? [] : game.last[ply]
    }

    // "12. Nf3" or "12… Nc6": the move number and mover of the position the
    // move was played from, as python-chess wrote them into its FEN.
    function moveLabelFor(game, ply) {
        var before = game.fens[ply - 1].split(" ")
        return before[5] + (before[1] === "b" ? "… " : ". ") + game.sans[ply - 1]
    }

    function rowsShown(rows) {
        return rows.map(function(row) {
            return [row.number, row.white ? row.white.baseSan : null, row.black ? row.black.baseSan : null]
        })
    }

    function boardState(game, ply) {
        return {
            type: "BoardState", game_id: game.id, fen: game.fens[ply], turn: game.exp[ply].turn,
            your_color: "white", white_time_ms: 600000, black_time_ms: 600000, legal_moves: [],
            last_move: ply === 0 ? null : game.last[ply], in_check: game.checks[ply],
            initial_in_check: game.checks[0], move_history: game.sans.slice(0, ply),
            position_history: game.fens.slice(0, ply + 1), position_id: ply + 1,
            game_stream_connected: true, rated: false, captured_by_white: [], captured_by_black: [],
            game_description: "Casual Blitz"
        }
    }

    function checkBoard(game, ply, board, view) {
        var exp = game.exp[ply]
        expect(game, ply, view + " fen", board.fen, game.fens[ply])
        expect(game, ply, view + " last move", board.displayedLastMoveSquares(), lastMoveFor(game, ply))
        expect(game, ply, view + " checked king", board.checkedKingSquare(), exp.check)
        expect(game, ply, view + " material balance", board.materialBalance, exp.bal)
        expect(game, ply, view + " White's tray", board.materialDiffPiecesFor("white"), exp.w)
        expect(game, ply, view + " Black's tray", board.materialDiffPiecesFor("black"), exp.b)
    }

    function test_theLiveBoardAndItsHistoryMarkEachRealPosition() {
        var games = RealGames.games
        verify(games.length >= 7)
        for (var g = 0; g < games.length; g++) {
            var game = games[g]
            app.openGame(game.id)
            var board = null
            for (var ply = 0; ply < game.fens.length; ply++) {
                endpoint.reply(boardState(game, ply))
                board = screen.item
                compare(board.gameId, game.id)
                checkBoard(game, ply, board, "live")
            }
            expect(game, game.fens.length - 1, "live score sheet", rowsShown(board.moveRows()), game.rows)
            for (var shown = 0; shown < game.fens.length; shown++) {
                board.showHistoryPosition(shown)
                checkBoard(game, shown, board, "history")
            }
            board.returnToLive()
            checkBoard(game, game.fens.length - 1, board, "back to live")
        }
        verifyNoProblems()
    }

    function test_reviewMarksEachRealPosition() {
        var games = RealGames.games
        for (var g = 0; g < games.length; g++) {
            var game = games[g]
            app.navigateTo("GameHistoryScreen.qml")
            screen.item.selectGameForReview({game_id: game.id, opponent_name: "opponent"})
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            compare(request.type, "RequestGameMoves")
            endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: game.id,
                            moves: game.sans, fens: game.fens, initial_in_check: game.checks[0],
                            line_hash: "line-" + game.id, clock_ms: [], analysis: []})
            var review = screen.item
            compare(review.pgnGameId, game.id)
            compare(review.fens.length, game.fens.length)
            expect(game, -1, "Review score sheet", rowsShown(review.moveRows()), game.rows)
            for (var ply = 0; ply < game.fens.length; ply++) {
                review.currentIndex = ply
                var exp = game.exp[ply]
                expect(game, ply, "Review fen", review.currentFen(), game.fens[ply])
                expect(game, ply, "Review last move", review.boardAppearance.moveSquares, lastMoveFor(game, ply))
                expect(game, ply, "Review checked king", review.checkedSquare, exp.check)
                expect(game, ply, "Review side to move", review.sideToMove(), exp.turn)
                expect(game, ply, "Review move label", review.positionLabel(),
                       ply === 0 ? "Starting position" : moveLabelFor(game, ply))
            }
        }
        verifyNoProblems()
    }

    // Lichess counts each player's judged moves itself; Review must reach the
    // same counts from the per-move analysis, and its "Next" jumps must visit
    // each judged move of that side and kind once before wrapping round.
    function test_reviewCountsEachSidesJudgmentsAsLichessDid() {
        var games = RealGames.analysedGames
        var kinds = ["Inaccuracy", "Mistake", "Blunder"]
        verify(games.length >= 4)
        for (var g = 0; g < games.length; g++) {
            var game = games[g]
            app.navigateTo("GameHistoryScreen.qml")
            screen.item.selectGameForReview({game_id: game.id, opponent_name: "opponent", your_color: "black"})
            var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            endpoint.reply({type: "GameMoves", request_id: request.request_id, game_id: game.id,
                            moves: game.sans, fens: game.fens, initial_in_check: false,
                            line_hash: "line-" + game.id, clock_ms: [], analysis: game.analysis})
            var review = screen.item
            compare(review.pgnGameId, game.id)
            var sides = ["white", "black"]
            for (var s = 0; s < sides.length; s++) {
                for (var k = 0; k < kinds.length; k++) {
                    var side = sides[s], kind = kinds[k]
                    expect(game, -1, side + " " + kind + " count", review.judgmentCount(kind, side), game.counts[side][k])
                    // Starting mid-game, the jumps must wrap round past the end.
                    var visited = []
                    var index = review.nextJudgedIndex(kind, side, Math.floor(game.fens.length / 2))
                    while (index > 0 && visited.indexOf(index) === -1) {
                        visited.push(index)
                        var played = game.fens[index - 1].split(" ")[1] === "w" ? "white" : "black"
                        expect(game, index, side + " " + kind + " jump",
                               [game.analysis[index - 1].judgment, played], [kind, side])
                        index = review.nextJudgedIndex(kind, side, index)
                    }
                    expect(game, -1, side + " " + kind + " jumps", visited.length, game.counts[side][k])
                }
            }
            expect(game, -1, "your judgment rows", review.yourJudgmentRows.map(function(row) { return row.count }),
                   game.counts.black)
        }
        verifyNoProblems()
    }
}

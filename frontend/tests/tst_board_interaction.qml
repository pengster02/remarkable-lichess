import QtQuick 2.5
import QtTest 1.2

TestCase {
    name: "BoardInteraction"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
    readonly property string castles: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"

    property var endpoint
    property var board

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("selected")
        board = findChild(app, "screenLoader").item
    }

    function state(positions, moves, turn) {
        return {
            type: "BoardState", game_id: "selected", fen: positions[positions.length - 1],
            your_color: "white", turn: turn, white_time_ms: 300000, black_time_ms: 300000,
            legal_moves: [], position_history: positions, move_history: moves
        }
    }

    function appended(snapshot, san) {
        delete snapshot.position_history
        delete snapshot.move_history
        snapshot.appended_move = san
        return snapshot
    }

    function sentMoves() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "MakeMove" })
    }

    function castlingState(legal) {
        var snapshot = state([castles], [], "white")
        snapshot.legal_moves = legal.map(function(uci) {
            return {from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: null}
        })
        return snapshot
    }

    // The backend lists castling as the king's two-square move; lichess also
    // castles when the king is put on its own rook (chessground's rookCastle).
    function test_kingOntoItsRookCastles_data() {
        return [
            {tag: "tap kingside", drag: false, rook: "h1", to: "g1"},
            {tag: "tap queenside", drag: false, rook: "a1", to: "c1"},
            {tag: "drag kingside", drag: true, rook: "h1", to: "g1"},
            {tag: "drag queenside", drag: true, rook: "a1", to: "c1"}
        ]
    }

    function test_kingOntoItsRookCastles(row) {
        endpoint.reply(castlingState(["e1g1", "e1c1", "e1f1", "e1d1"]))
        board.minimalHighlights = false
        if (row.drag) {
            board.onBoardGesture("e1", row.rook)
        } else {
            board.onSquareTapped("e1")
            verify(findChild(board, "boardSquare-" + row.rook).isLegalDestination)
            verify(findChild(board, "boardSquare-" + row.to).isLegalDestination)
            board.onSquareTapped(row.rook)
        }
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].from, "e1")
        compare(sentMoves()[0].to, row.to)
    }

    // A Chess960 castle is listed as king onto rook, even from e1 with rooks
    // on a and h; a tap or drag there sends that move, and the king's
    // two-square squares are no destination. A backend that names no
    // variant still lists it so, and the board reads the list.
    function test_chess960KingOntoItsRookCastles_data() {
        return [
            {tag: "tap kingside", drag: false, rook: "h1", variant: "chess960"},
            {tag: "tap queenside", drag: false, rook: "a1", variant: "chess960"},
            {tag: "drag kingside", drag: true, rook: "h1", variant: "chess960"},
            {tag: "drag queenside, no variant named", drag: true, rook: "a1", variant: undefined}
        ]
    }

    function test_chess960KingOntoItsRookCastles(row) {
        var snapshot = castlingState(["e1h1", "e1a1", "e1f1", "e1d1"])
        if (row.variant) snapshot.variant = row.variant
        endpoint.reply(snapshot)
        board.minimalHighlights = false
        if (row.drag) {
            board.onBoardGesture("e1", row.rook)
        } else {
            board.onSquareTapped("e1")
            verify(findChild(board, "boardSquare-h1").isLegalDestination)
            verify(findChild(board, "boardSquare-a1").isLegalDestination)
            verify(!findChild(board, "boardSquare-g1").isLegalDestination)
            verify(!findChild(board, "boardSquare-c1").isLegalDestination)
            board.onSquareTapped("g1")
            compare(sentMoves().length, 0)
            board.onSquareTapped("e1")
            board.onSquareTapped(row.rook)
        }
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["e1", row.rook])
    }

    function test_kingOntoItsRookUsesMoveConfirmation() {
        endpoint.reply(castlingState(["e1g1", "e1f1"]))
        board.moveConfirmation = true
        board.onSquareTapped("e1")
        board.onSquareTapped("h1")
        compare(board.pendingMoveConfirmation.to, "g1")
        compare(sentMoves().length, 0)
        board.confirmPendingMove()
        compare(sentMoves()[0].to, "g1")
    }

    function test_rookTapReselectsWhenThatCastleIsIllegal() {
        endpoint.reply(castlingState(["e1f1", "e1c1", "h1h2"]))
        board.minimalHighlights = false
        board.onSquareTapped("e1")
        verify(!findChild(board, "boardSquare-h1").isLegalDestination)
        verify(findChild(board, "boardSquare-a1").isLegalDestination)
        board.onSquareTapped("h1")
        compare(sentMoves().length, 0)
        compare(board.selectedSquare, "h1")
        board.onBoardGesture("e1", "h1")
        compare(sentMoves().length, 0)
        compare(board.selectedSquare, "")
    }

    function test_selectionSurvivesTheOpponentsMove() {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        endpoint.reply(state(line, moves, "black"))
        board.premovesEnabled = true
        board.onSquareTapped("f1")
        compare(board.selectedSquare, "f1")

        var reply = appended(state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white"), "Nc6")
        reply.legal_moves = [{from: "f1", to: "c4", promotion: null}, {from: "f1", to: "b5", promotion: null}]
        endpoint.reply(reply)
        compare(board.selectedSquare, "f1")
        compare(board.selectedDestinations.slice().sort(), ["b5", "c4"])
        board.onSquareTapped("c4")
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].from, "f1")
        compare(sentMoves()[0].to, "c4")
    }

    function test_takebackClearsTheSelection() {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        endpoint.reply(state(line, moves, "black"))
        board.premovesEnabled = true
        board.onSquareTapped("f1")
        compare(board.selectedSquare, "f1")
        var takeback = state(line.slice(0, -1), moves.slice(0, -1), "white")
        takeback.legal_moves = [{from: "f1", to: "c4", promotion: null}]
        endpoint.reply(takeback)
        compare(board.selectedSquare, "")
    }

    // Playing Black, a tap takes Black's pieces and leaves White's alone, on
    // your turn and, with premoves on, on the opponent's.
    function test_blackSelectsOnlyBlacksPieces() {
        var yours = state([start, afterE4], ["e4"], "black")
        yours.your_color = "black"
        yours.legal_moves = [{from: "e7", to: "e5", promotion: null}]
        endpoint.reply(yours)
        board.onSquareTapped("d2")
        compare(board.selectedSquare, "")
        board.onSquareTapped("e7")
        compare(board.selectedSquare, "e7")
        board.onSquareTapped("e4")
        compare(board.selectedSquare, "")
        board.onSquareTapped("g8")
        compare(board.selectedSquare, "g8")

        var theirs = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        theirs.your_color = "black"
        endpoint.reply(theirs)
        board.premovesEnabled = true
        board.selectedSquare = ""
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")
        board.onSquareTapped("g8")
        compare(board.selectedSquare, "g8")
    }

    function test_capturedSelectionClears() {
        var before = "4k3/8/5n2/8/4P3/8/8/4K3 b - - 0 1"
        var after = "4k3/8/8/8/4n3/8/8/4K3 w - - 0 2"
        endpoint.reply(state([before], [], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("e4")
        compare(board.selectedSquare, "e4")
        var capture = appended(state([before, after], ["Nxe4"], "white"), "Nxe4")
        capture.legal_moves = [{from: "e1", to: "e2", promotion: null}]
        endpoint.reply(capture)
        compare(board.selectedSquare, "")
    }

    // A point off any edge of the board names no square.
    function test_pointsOffTheBoardNameNoSquare() {
        endpoint.reply(state([start], [], "white"))
        compare(board.squareAtBoardPoint(1, 1), "a8")
        compare(board.squareAtBoardPoint(-1, 1), "")
        compare(board.squareAtBoardPoint(1, -1), "")
        compare(board.squareAtBoardPoint(100000, 1), "")
        compare(board.squareAtBoardPoint(1, 100000), "")
    }

    // A gesture with one end off the board does nothing: the selection and a
    // queued premove stay.
    function test_aGestureWithAnEndOffTheBoardDoesNothing() {
        var yours = state([start], [], "white")
        yours.legal_moves = [{from: "e2", to: "e4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(yours)
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        board.onBoardGesture("e2", "")
        board.onBoardGesture("", "e4")
        compare(board.selectedSquare, "g1")
        compare(sentMoves().length, 0)

        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onBoardGesture("d2", "d4")
        verify(board.pendingPremove !== null)
        board.onBoardGesture("", "e5")
        board.onBoardGesture("d2", "")
        verify(board.pendingPremove !== null)
        compare([board.pendingPremove.from, board.pendingPremove.to], ["d2", "d4"])
    }

    // While a move waits for Confirm, a drag parks nothing else.
    function test_aDragWhileAMoveWaitsForConfirmIsIgnored() {
        var yours = state([start], [], "white")
        yours.legal_moves = [{from: "e2", to: "e4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(yours)
        board.moveConfirmation = true
        board.onBoardGesture("e2", "e4")
        verify(board.pendingMoveConfirmation !== null)
        compare([board.pendingMoveConfirmation.from, board.pendingMoveConfirmation.to], ["e2", "e4"])
        board.onBoardGesture("g1", "f3")
        compare([board.pendingMoveConfirmation.from, board.pendingMoveConfirmation.to], ["e2", "e4"])
        compare(sentMoves().length, 0)
    }

    // A premove drag the piece cannot make leaves nothing selected.
    function test_aFailedPremoveDragClearsTheSelection() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        board.onBoardGesture("d2", "d5")
        compare(board.pendingPremove, null)
        compare(board.selectedSquare, "")
    }

    function test_historyStatusUsesScoreSheetNumbering() {
        var custom = "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
        var afterBlack = "4k3/8/8/4p3/8/8/P7/4K3 w - - 0 18"
        var afterWhite = "4k3/8/8/4p3/P7/8/8/4K3 b - - 0 18"
        var live = "8/3k4/8/4p3/P7/8/8/4K3 w - - 1 19"
        endpoint.reply(state([custom, afterBlack, afterWhite, live], ["e5", "a4", "Kd7"], "white"))
        board.showHistoryPosition(1)
        compare(board.topStatusText(), "Viewing 17… e5")
        board.showHistoryPosition(2)
        compare(board.topStatusText(), "Viewing 18. a4")
        board.showHistoryPosition(0)
        compare(board.topStatusText(), "Viewing starting position")
        board.returnToLive()
        compare(board.topStatusText(), "Your move")
    }

    // A second tap on the chosen piece lets it go, on your turn and, with
    // premoves on, on the opponent's; a press and release on that square
    // reads as the same tap.
    function test_aSecondTapOnTheChosenPieceLetsItGo() {
        var yours = state([start], [], "white")
        yours.legal_moves = [{from: "e2", to: "e4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(yours)
        board.onSquareTapped("e2")
        compare(board.selectedSquare, "e2")
        board.onSquareTapped("e2")
        compare(board.selectedSquare, "")
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        board.onBoardGesture("g1", "g1")
        compare(board.selectedSquare, "")
        compare(sentMoves().length, 0)

        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("d2")
        compare(board.selectedSquare, "d2")
        board.onSquareTapped("d2")
        compare(board.selectedSquare, "")
        compare(board.pendingPremove, null)
    }

    // With premoves off, the opponent's turn takes no piece: neither a tap
    // nor a drag leaves one chosen or queues a move.
    function test_premovesOffTheOpponentsTurnChoosesNothing() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = false
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")
        board.onBoardGesture("g1", "f3")
        compare(board.selectedSquare, "")
        compare(board.pendingPremove, null)
        compare(sentMoves().length, 0)
    }
}

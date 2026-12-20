import QtQuick 2.5
import QtTest 1.2
import "../ui/Premove.js" as Premove

TestCase {
    name: "Premove"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterD4: "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterD4E5: "rnbqkbnr/pppp1ppp/8/4p3/3P4/8/PPP1PPPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
    // Black's Bg4 attacks the knight on f3, so g2, e2 and Qd1 can premove a recapture there.
    readonly property string pinned: "rn1qkbnr/ppp1pppp/8/3p4/6b1/5N2/PPPPPPPP/RNBQKB1R b KQkq - 2 3"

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

    function sentMoves() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "MakeMove" })
    }

    function pieces(fen) {
        return board.buildPieceMap(fen)
    }

    function sorted(squares) {
        return squares.slice().sort()
    }

    // Geometry from chessground's premove.ts and the lichess mobile vectors
    // (flutter-chessground test/premove_test.dart), narrowed where an own piece
    // stands on the target: lila only premoves there as a recapture.
    function test_premoveTargets_data() {
        var s = start.split(" ")[0]
        return [
            {tag: "pawn double push from its start rank", fen: s, castling: "KQkq", from: "e2",
                targets: "d3 e3 e4 f3"},
            {tag: "pawn single push off its start rank", fen: "8/8/8/8/8/4P3/8/8", castling: "-", from: "e3",
                targets: "d4 e4 f4"},
            {tag: "black pawn double push", fen: s, castling: "KQkq", from: "e7", targets: "d6 e5 e6 f6"},
            {tag: "black pawn single push", fen: "8/8/4p3/8/8/8/8/8", castling: "-", from: "e6",
                targets: "d5 e5 f5"},
            {tag: "knight skips an unattacked own pawn", fen: s, castling: "KQkq", from: "b1", targets: "a3 c3"},
            {tag: "bishop ignores blockers", fen: s, castling: "KQkq", from: "c1", targets: "a3 e3 f4 g5 h6"},
            {tag: "rook ignores blockers", fen: s, castling: "KQkq", from: "a1",
                targets: "a3 a4 a5 a6 a7 a8"},
            {tag: "queen ignores blockers", fen: s, castling: "KQkq", from: "d1",
                targets: "a4 b3 d3 d4 d5 d6 d7 d8 f3 g4 h5"},
            {tag: "king castles both ways", fen: "r3k2r/8/8/8/8/8/8/R3K2R", castling: "KQkq", from: "e1",
                targets: "a1 c1 d1 d2 e2 f2 f1 g1 h1"},
            {tag: "black king castles both ways", fen: "r3k2r/8/8/8/8/8/8/8", castling: "kq", from: "e8",
                targets: "a8 c8 d7 d8 e7 f7 f8 g8 h8"},
            {tag: "no castling without the right", fen: "r3k2r/8/8/8/8/8/8/R3K2R", castling: "kq", from: "e1",
                targets: "d1 d2 e2 f2 f1"},
            {tag: "castling only on the side that kept its right", fen: "r3k2r/8/8/8/8/8/8/R3K2R",
                castling: "Kkq", from: "e1", targets: "d1 d2 e2 f2 f1 g1 h1"},
            {tag: "own piece between king and rook blocks that castle", fen: "4k3/8/8/8/8/8/8/RN2K2R",
                castling: "KQ", from: "e1", targets: "d1 d2 e2 f2 f1 g1 h1"},
            {tag: "an opponent piece between can still leave", fen: "4k3/8/8/8/8/8/8/R3K1nR",
                castling: "KQ", from: "e1", targets: "a1 c1 d1 d2 e2 f2 f1 g1 h1"},
            // A From Position king off e1 still castles, onto its rook, as
            // scalachess genCastling and the backend's legal list allow.
            {tag: "a king off the e-file castles onto its rook", fen: "8/8/8/8/8/8/8/R2K4", castling: "Q",
                from: "d1", targets: "a1 c1 c2 d2 e1 e2"},
            {tag: "no castling for a king off its back rank", fen: "8/8/8/8/8/8/3K4/R7", castling: "Q",
                from: "d2", targets: "c1 c2 c3 d1 d3 e1 e2 e3"},
            {tag: "Chess960 castles only onto the rooks", fen: "r3k2r/8/8/8/8/8/8/R3K2R", castling: "KQkq",
                from: "e1", chess960: true, targets: "a1 d1 d2 e2 f2 f1 h1"},
            {tag: "Chess960 king beside its rook", fen: "4k3/8/8/8/8/8/8/5KR1", castling: "K", from: "f1",
                chess960: true, targets: "e1 e2 f2 g2 g1"},
            {tag: "an inner rook castles by its file letter", fen: "4k3/8/8/8/8/8/8/R1R1K3", castling: "C",
                from: "e1", chess960: true, targets: "c1 d1 d2 e2 f2 f1"},
            {tag: "Q names the outermost rook, here blocked", fen: "4k3/8/8/8/8/8/8/R1R1K3", castling: "Q",
                from: "e1", chess960: true, targets: "d1 d2 e2 f2 f1"},
            {tag: "an own piece on the king's landing square blocks", fen: "4k3/8/8/8/8/8/8/RKB5",
                castling: "Q", from: "b1", chess960: true, targets: "a2 b2 c2"},
            {tag: "black Chess960 king castles onto its rook", fen: "rk6/8/8/8/8/8/8/4K3", castling: "q",
                from: "b8", chess960: true, targets: "a8 a7 b7 c7 c8"},
            {tag: "king beside its own pieces after e4", fen: afterE4.split(" ")[0], castling: "KQkq",
                from: "e1", targets: "e2"},
            {tag: "pawn recaptures on an attacked own knight", fen: pinned.split(" ")[0], castling: "KQkq",
                from: "g2", targets: "f3 g3 g4 h3"},
            {tag: "queen recaptures through an own pawn", fen: pinned.split(" ")[0], castling: "KQkq",
                from: "d1", targets: "a4 b3 d3 d4 d5 d6 d7 d8 f3 g1 g4 h5"},
            {tag: "line attack blocked by an own piece", fen: pinned.split(" ")[0], castling: "KQkq",
                from: "f1", targets: "a6 b5 c4 d3 h3"},
            {tag: "pawn push never lands on an own piece", fen: "4k3/8/8/2b5/8/4N3/4P3/4K3", castling: "-",
                from: "e2", targets: "d3 e4 f3"},
            {tag: "pawn diagonal recaptures on an attacked own piece", fen: "4k3/8/8/2b5/8/4N3/3P4/4K3",
                castling: "-", from: "d2", targets: "c3 d3 d4 e3"},
            {tag: "black recaptures against a white pawn", fen: "4k3/8/2p5/3n4/4P3/8/8/4K3", castling: "-",
                from: "c6", targets: "b5 c5 d5"},
            {tag: "rook on an open board", fen: "8/8/8/8/3R4/8/8/8", castling: "-", from: "d4",
                targets: "a4 b4 c4 e4 f4 g4 h4 d1 d2 d3 d5 d6 d7 d8"},
            {tag: "an own piece between black's king and rook blocks that castle", fen: "rn2k2r/8/8/8/8/8/8/4K3",
                castling: "kq", from: "e8", targets: "d7 d8 e7 f7 f8 g8 h8"},
            {tag: "a black inner rook castles by its file letter", fen: "r1r1k3/8/8/8/8/8/8/4K3", castling: "c",
                from: "e8", chess960: true, targets: "c8 d8 d7 e7 f7 f8"},
            {tag: "q names black's outermost rook, here blocked", fen: "r1r1k3/8/8/8/8/8/8/4K3", castling: "q",
                from: "e8", chess960: true, targets: "d8 d7 e7 f7 f8"},
            {tag: "Q names the outermost rook, here the only one", fen: "4k3/8/8/8/8/8/8/1R2K3", castling: "Q",
                from: "e1", chess960: true, targets: "b1 d1 d2 e2 f2 f1"},
            // The way is every square the king and the rook cross or land on.
            {tag: "an own piece on the rook's landing square blocks", fen: "4k3/8/8/8/8/8/8/RK1B4", castling: "Q",
                from: "b1", chess960: true, targets: "a2 b2 c1 c2"},
            {tag: "an own piece past both landing squares does not block", fen: "4k3/8/8/8/8/8/8/RK2N3",
                castling: "Q", from: "b1", chess960: true, targets: "a1 a2 b2 c1 c2"},
            {tag: "the king's landing square past its rook blocks", fen: "4k3/8/8/8/8/8/8/2B1RK2", castling: "Q",
                from: "f1", chess960: true, targets: "e2 f2 g1 g2"},
            {tag: "an own piece past the king's kingside landing does not block", fen: "4k3/8/8/8/8/8/8/1KR4N",
                castling: "K", from: "b1", chess960: true, targets: "a1 a2 b2 c1 c2"},
            {tag: "the rook's landing square before the king blocks", fen: "4k3/8/8/8/8/8/8/5BKR", castling: "K",
                from: "g1", chess960: true, targets: "f2 g2 h2"},
            // An anticipated recapture needs the square attacked now, by any piece.
            {tag: "recapture where a black pawn attacks", fen: "4k3/8/8/8/8/3p4/4P3/4K1N1", castling: "-",
                from: "g1", targets: "e2 f3 h3"},
            {tag: "recapture where a knight attacks", fen: "4k3/8/8/8/8/4n3/6P1/4KB2", castling: "-",
                from: "f1", targets: "a6 b5 c4 d3 e2 g2 h3"},
            {tag: "recapture where the king attacks", fen: "8/8/8/8/8/7k/6P1/K5R1", castling: "-",
                from: "g1", targets: "b1 c1 d1 e1 f1 g2 g3 g4 g5 g6 g7 g8 h1"},
            {tag: "a far king attacks nothing", fen: "6k1/8/8/8/8/8/6P1/K5R1", castling: "-",
                from: "g1", targets: "b1 c1 d1 e1 f1 g3 g4 g5 g6 g7 g8 h1"},
            {tag: "recapture along a file where a far rook attacks", fen: "4k3/8/8/8/8/8/r5P1/4K1R1", castling: "-",
                from: "g1", targets: "a1 b1 c1 d1 f1 g2 g3 g4 g5 g6 g7 g8 h1"}
        ]
    }

    function test_premoveTargets(row) {
        var chess960 = row.chess960 === true
        var targets = Premove.premoveTargets(pieces(row.fen), row.castling, row.from, chess960)
        compare(sorted(targets), sorted(row.targets.split(" ")))
        for (var i = 0; i < targets.length; i++)
            verify(Premove.canPremove(pieces(row.fen), row.castling, row.from, targets[i], chess960), targets[i])
    }

    function test_canPremoveNeedsAPieceAndAMove() {
        var map = pieces(start)
        verify(!Premove.canPremove(map, "KQkq", "e4", "e5"))
        verify(!Premove.canPremove(map, "KQkq", "e2", "e2"))
        verify(!Premove.canPremove(map, "KQkq", "g1", "g3"))
        verify(Premove.canPremove(map, "KQkq", "g1", "h3"))
    }

    function test_castlingDestination() {
        var map = pieces("r3k2r/8/8/8/8/8/8/R3K2R")
        compare(Premove.castlingDestination(map, "e1", "h1"), "g1")
        compare(Premove.castlingDestination(map, "e1", "a1"), "c1")
        compare(Premove.castlingDestination(map, "e8", "h8"), "g8")
        compare(Premove.castlingDestination(map, "e8", "a8"), "c8")
        compare(Premove.castlingDestination(map, "e1", "f1"), "f1")
        compare(Premove.castlingDestination(map, "e1", "h8"), "h8")
        compare(Premove.castlingDestination(map, "a1", "e1"), "e1")
        compare(Premove.castlingDestination(pieces("r3k2r/8/8/8/8/8/8/R2K3R"), "d1", "h1"), "h1")
        // Chess960 posts every castle as king onto rook.
        compare(Premove.castlingDestination(map, "e1", "h1", true), "h1")
        compare(Premove.castlingDestination(map, "e8", "a8", true), "a8")
    }

    function test_impossiblePremoveIsRefused() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("b1")
        board.onSquareTapped("h8")
        compare(board.pendingPremove, null)
        compare(board.selectedSquare, "")
        board.onBoardGesture("c1", "c4")
        compare(board.pendingPremove, null)
        board.onBoardGesture("g1", "f3")
        compare(board.pendingPremove.to, "f3")
    }

    // The game menu offers Cancel premove only while one is queued; it
    // takes the premove back and closes the menu.
    function test_theGameMenuCancelsAQueuedPremove() {
        function cancelButton() {
            function find(item) {
                if (item.text === "Cancel premove" && typeof item.clicked === "function") return item
                for (var i = 0; i < item.children.length; ++i) {
                    var found = find(item.children[i])
                    if (found) return found
                }
                return null
            }
            return find(findChild(board, "gameActionsLoader").item)
        }
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        findChild(board, "boardGameActionsButton").clicked()
        verify(!cancelButton().visible, "no premove, nothing to cancel")
        board.showGameActions = false
        board.onBoardGesture("g1", "f3")
        compare(board.pendingPremove.to, "f3")
        findChild(board, "boardGameActionsButton").clicked()
        var cancel = cancelButton()
        verify(cancel.visible)
        cancel.clicked()
        compare(board.pendingPremove, null)
        verify(!board.showGameActions)
    }

    function test_pawnOnlyPromotesFromTheSeventhRank() {
        endpoint.reply(state(["7k/8/8/8/8/8/P7/4K3 b - - 0 1"], [], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("a2")
        board.onSquareTapped("a8")
        compare(board.pendingPromotion, null)
        compare(board.pendingPremove, null)
    }

    // Black promotes on the first rank: a pawn premove there asks for the
    // piece, drawn in Black's colours on White's turn; any other pawn
    // premove queues as it is.
    function test_blackPremovesPromoteOnlyOnTheFirstRank() {
        var fen = "4k3/4p3/8/8/8/8/p7/4K3 w - - 0 1"
        var snapshot = state([fen], [], "white")
        snapshot.your_color = "black"
        endpoint.reply(snapshot)
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("a2")
        board.onSquareTapped("a1")
        verify(board.pendingPromotion !== null && board.pendingPromotion.premove)
        var picker = findChild(board, "promotionLoader").item
        verify(picker !== null)
        compare(picker.pieceCodeFor("q"), "bQ")
        compare(picker.pieceCodeFor("n"), "bN")
        board.clearMovePrompts()
        compare(board.pendingPromotion, null)
        board.onSquareTapped("e7")
        board.onSquareTapped("e5")
        compare(board.pendingPromotion, null)
        verify(board.pendingPremove !== null)
        compare([board.pendingPremove.from, board.pendingPremove.to, board.pendingPremove.promotion || null],
                ["e7", "e5", null])
    }

    function test_recapturePremoveOntoAnOwnPieceExecutes() {
        var after = "rn1qkbnr/ppp1pppp/8/3p4/8/5b2/PPPPPPPP/RNBQKB1R w KQkq - 0 4"
        endpoint.reply(state([pinned], [], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("g2")
        board.onSquareTapped("f3")
        compare(board.pendingPremove.from, "g2")
        compare(board.pendingPremove.to, "f3")
        var next = state([pinned, after], ["Bxf3"], "white")
        next.legal_moves = [{from: "g2", to: "f3", promotion: null}, {from: "d1", to: "f3", promotion: null}]
        endpoint.reply(next)
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].from, "g2")
        compare(sentMoves()[0].to, "f3")
    }

    function test_tappingAnUnattackedOwnPieceReselects() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("b1")
        board.onSquareTapped("d2")
        compare(board.pendingPremove, null)
        compare(board.selectedSquare, "d2")
    }

    function test_premoveTargetsAreHintedLikeLegalTargets() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.minimalHighlights = true
        board.onSquareTapped("g1")
        compare(sorted(board.selectedDestinations), ["e2", "f3", "h3"])
        verify(!findChild(board, "boardSquare-f3").isLegalDestination)

        board.minimalHighlights = false
        verify(findChild(board, "boardSquare-f3").isLegalDestination)
        verify(findChild(board, "boardSquare-e2").isLegalDestination)
        verify(!findChild(board, "boardSquare-g3").isLegalDestination)

        board.premovesEnabled = false
        compare(board.selectedDestinations, [])
    }

    // A queued premove marks its own two squares, and only those: its
    // origin as the source, its target as the destination.
    function test_aQueuedPremoveMarksOnlyItsOwnSquares() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onBoardGesture("g1", "f3")
        verify(board.pendingPremove !== null)
        compare([board.pendingPremove.from, board.pendingPremove.to], ["g1", "f3"])
        function square(name) { return findChild(board, "boardSquare-" + name) }
        verify(square("g1").isPremoveSource && !square("g1").isPremoveDestination)
        verify(square("f3").isPremoveDestination && !square("f3").isPremoveSource)
        for (var name of ["e2", "e4", "h3", "b1", "a8"]) {
            verify(!square(name).isPremoveSource, name)
            verify(!square(name).isPremoveDestination, name)
        }
        board.cancelPremove()
        verify(!square("g1").isPremoveSource && !square("f3").isPremoveDestination)
    }

    function test_castlingPremove_data() {
        var both = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1"
        return [
            {tag: "king onto the h-rook", fen: both, to: "h1", queued: "g1", selected: ""},
            {tag: "king two squares", fen: both, to: "g1", queued: "g1", selected: ""},
            {tag: "king onto the a-rook", fen: both, to: "a1", queued: "c1", selected: ""},
            {tag: "lost right reselects the rook", fen: both.replace("KQkq", "Qkq"), to: "h1", queued: "",
                selected: "h1"},
            {tag: "own piece in the way reselects the rook", fen: both.replace("R3K2R", "R3KB1R"), to: "h1",
                queued: "", selected: "h1"}
        ]
    }

    function test_castlingPremove(row) {
        endpoint.reply(state([row.fen], [], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("e1")
        board.onSquareTapped(row.to)
        if (row.queued) {
            compare(board.pendingPremove.from, "e1")
            compare(board.pendingPremove.to, row.queued)
        } else {
            compare(board.pendingPremove, null)
        }
        compare(board.selectedSquare, row.selected)
    }

    // Lichess takes a Chess960 castle only as king onto rook, even from e1
    // with rooks on a and h, so the premove keeps that form and fires as the
    // move the backend lists; king two squares is no castle there.
    function test_chess960CastlingPremove_data() {
        return [
            {tag: "drag onto the h-rook", gesture: true, to: "h1"},
            {tag: "tap onto the a-rook", gesture: false, to: "a1"}
        ]
    }

    function test_chess960CastlingPremove(row) {
        var fen = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1"
        var snapshot = state([fen], [], "black")
        snapshot.variant = "chess960"
        endpoint.reply(snapshot)
        board.premovesEnabled = true
        compare(board.chess960, true)
        board.onSquareTapped("e1")
        compare(sorted(board.targetsFrom("e1")), ["a1", "d1", "f1", "h1"])
        board.onSquareTapped("e1")
        board.onSquareTapped("e1")
        board.onSquareTapped("g1")
        compare(board.pendingPremove, null)
        if (row.gesture) {
            board.onBoardGesture("e1", row.to)
        } else {
            board.onSquareTapped("e1")
            board.onSquareTapped(row.to)
        }
        compare([board.pendingPremove.from, board.pendingPremove.to], ["e1", row.to])
        var after = state([fen, "r3k2r/1ppppppp/p7/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 2"], ["a6"], "white")
        after.variant = "chess960"
        after.legal_moves = [{from: "e1", to: "h1", promotion: null}, {from: "e1", to: "a1", promotion: null}]
        endpoint.reply(after)
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["e1", row.to])
    }

    // Every BoardState names the variant: one that names none is a
    // Standard or From Position game, whose castles premove as before.
    function test_theVariantFollowsEachBoardState() {
        var fen = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1"
        var snapshot = state([fen], [], "black")
        snapshot.variant = "chess960"
        endpoint.reply(snapshot)
        compare(board.chess960, true)
        endpoint.reply(state([fen], [], "black"))
        compare(board.chess960, false)
        board.premovesEnabled = true
        board.onBoardGesture("e1", "h1")
        compare(board.pendingPremove.to, "g1")
    }

    function test_castlingPremoveFiresAsTheLegalKingMove() {
        var fen = "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R b KQkq - 0 1"
        endpoint.reply(state([fen], [], "black"))
        board.premovesEnabled = true
        board.onBoardGesture("e1", "h1")
        compare(board.pendingPremove.to, "g1")
        var after = state([fen, "r3k2r/1ppppppp/p7/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 2"], ["a6"], "white")
        after.legal_moves = [{from: "e1", to: "g1", promotion: null}, {from: "e1", to: "c1", promotion: null}]
        endpoint.reply(after)
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].from, "e1")
        compare(sentMoves()[0].to, "g1")
    }

    // With move confirmation on, a firing premove is still sent at once, as
    // lila's round ctrl sends a premove without asking (sendMove's
    // !meta.premove) and lichess mobile does: waiting for Confirm on your own
    // clock would defeat it. A move tapped on your turn still waits.
    function test_aFiredPremoveIsSentWithoutConfirmation() {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        endpoint.reply(state(line, moves, "black"))
        board.premovesEnabled = true
        board.moveConfirmation = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        compare(board.pendingMoveConfirmation, null)
        var after = state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
        after.legal_moves = [{from: "d2", to: "d4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(after)
        compare(board.pendingMoveConfirmation, null)
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
    }

    // As chessground's press: anything but one of your pieces drops the
    // queued premove, with or without a piece selected.
    function test_tapCancelsThePremove_data() {
        return [{tag: "empty square", square: "c5"}, {tag: "opponent piece", square: "g8"},
                {tag: "empty square with a piece selected", select: "g1", square: "c5"},
                {tag: "opponent piece with a piece selected", select: "g1", square: "g8"}]
    }

    function test_tapCancelsThePremove(row) {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        verify(board.pendingPremove !== null)
        compare(board.selectedSquare, "")
        if (row.select) {
            board.onSquareTapped(row.select)
            compare(board.selectedSquare, row.select)
            verify(board.pendingPremove !== null)
        }
        board.onSquareTapped(row.square)
        compare(board.pendingPremove, null)
        compare(board.selectedSquare, "")
    }

    // The premove's own piece is one of yours: a tap selects it and keeps the
    // premove, and a move from it replaces the premove, as in chessground.
    function test_tappingThePremovesPieceSelectsIt() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        var queued = board.pendingPremove
        board.onSquareTapped("d2")
        compare(board.selectedSquare, "d2")
        verify(board.pendingPremove === queued)
        board.onSquareTapped("d2")
        compare(board.selectedSquare, "")
        verify(board.pendingPremove === queued)
        board.onSquareTapped("d2")
        board.onSquareTapped("d3")
        compare([board.pendingPremove.from, board.pendingPremove.to], ["d2", "d3"])
    }

    function test_dragOffYourPiecesCancelsThePremove() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onBoardGesture("d2", "d4")
        verify(board.pendingPremove !== null)
        board.onBoardGesture("c5", "c4")
        compare(board.pendingPremove, null)
    }

    function test_selectingAnotherOwnPieceKeepsThePremove() {
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        var queued = board.pendingPremove
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        verify(board.pendingPremove === queued)
        board.onSquareTapped("f3")
        compare(board.pendingPremove.from, "g1")
        compare(board.pendingPremove.to, "f3")
    }

    function test_premoveWhileTheOwnMoveIsSent_data() {
        return [
            {tag: "separate updates", accepted: true},
            // The move's answer may come only with a later board.
            {tag: "separate updates, the answer with the reply", accepted: true, lateRelease: true},
            {tag: "combined update", combined: true, send: true},
            {tag: "combined update while the preview is hidden", combined: true, hidden: true, send: true},
            {tag: "combined update with move confirmation", combined: true, confirm: true, send: true},
            {tag: "combined update with a changed preview", combined: true, otherPreview: true},
            {tag: "combined update with an unrelated request", combined: true, wrongRequest: true},
            {tag: "combined update with a rewritten prefix", combined: true, rewrite: true},
            {tag: "combined update with an illegal premove", combined: true, illegal: true},
            {tag: "combined update plus another move pair", combined: true, extraPlies: true},
            {tag: "combined terminal update", combined: true, terminal: true},
            {tag: "different own move reaches the stream instead", replacement: true},
            {tag: "move rejected"},
            {tag: "move settled without landing", settled: true},
            {tag: "move settled without landing while the preview is hidden", settled: true, hidden: true}
        ]
    }

    function test_premoveWhileTheOwnMoveIsSent(row) {
        var opening = state([start], [], "white")
        opening.position_id = 1
        opening.legal_moves = [{from: "e2", to: "e4", promotion: null}]
        endpoint.reply(opening)
        board.premovesEnabled = true
        board.onSquareTapped("e2")
        board.onSquareTapped("e4")
        var request = sentMoves()[0]
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")

        endpoint.reply({type: "MovePreview", game_id: "selected", request_id: request.request_id,
                        fen: afterE4, turn: "black", last_move: ["e2", "e4"],
                        white_time_ms: 300000, black_time_ms: 300000})
        board.onSquareTapped("g1")
        compare(sorted(board.selectedDestinations), ["e2", "f3", "h3"])
        board.onSquareTapped("f3")
        compare(board.pendingPremove.to, "f3")
        compare(sentMoves().length, 1)
        if (row.hidden) {
            board.rollbackMovePreview()
            compare(board.fen, start)
        }

        if (row.combined) {
            var first = row.rewrite ? start.replace("0 1", "1 1") : start
            var positions = [first, row.otherPreview ? afterD4 : afterE4, row.otherPreview ? afterD4E5 : afterE5]
            var moves = [row.otherPreview ? "d4" : "e4", "e5"]
            if (row.extraPlies) {
                positions.push("rnbqkbnr/pppp1ppp/8/4p3/4P3/2P5/PP1P1PPP/RNBQKBNR b KQkq - 0 2",
                               "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/2P5/PP1P1PPP/RNBQKBNR w KQkq - 1 3")
                moves.push("c3", "Nc6")
            }
            var combined = state(positions, moves, "white")
            combined.position_id = 4
            combined.resolved_move_request_id = row.wrongRequest ? request.request_id + 1 : request.request_id
            combined.legal_moves = row.illegal || row.terminal ? [] : [{from: "g1", to: "f3", promotion: null}]
            if (row.terminal) combined.outcome = {result: "draw", reason: "Agreement"}
            board.moveConfirmation = row.confirm === true
            endpoint.reply(combined)
            compare(board.fen, combined.fen)
            compare(board.pendingPremove, null)
            // A firing premove is sent unconfirmed, as lila sends it.
            if (row.confirm) compare(board.pendingMoveConfirmation, null)
            if (row.illegal) verify(board.boardNotice.text.indexOf("no longer legal") >= 0)
            endpoint.reply(combined)
            compare(sentMoves().length, row.send ? 2 : 1)
            if (row.send) compare(sentMoves()[1].expected_position_id, 4)
            return
        }

        if (row.replacement) {
            var substitute = state([start, afterD4], ["d4"], "black")
            substitute.position_id = 2
            substitute.resolved_move_request_id = request.request_id
            endpoint.reply(substitute)
            compare(board.pendingPremove, null)
            var opponentReply = state([start, afterD4, afterD4E5], ["d4", "e5"], "white")
            opponentReply.position_id = 3
            opponentReply.legal_moves = [{from: "g1", to: "f3", promotion: null}]
            endpoint.reply(opponentReply)
            compare(sentMoves().length, 1)
            return
        }

        if (row.settled) {
            // The request settles on the unchanged position: the move never
            // landed, so the premove must not fire on the old board.
            opening.legal_moves = [{from: "g1", to: "f3", promotion: null}]
            opening.resolved_move_request_id = request.request_id
            endpoint.reply(opening)
            compare(board.fen, start)
            compare(board.pendingPremove, null)
            // It goes quietly: it is never tried against the old board's moves.
            compare(board.boardNotice, null)
            compare(sentMoves().length, 1)
            return
        }
        if (!row.accepted) {
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: request.request_id,
                            reason: "Not your turn"})
            compare(board.fen, start)
            compare(board.pendingPremove, null)
            compare(sentMoves().length, 1)
            return
        }
        var accepted = state([start, afterE4], ["e4"], "black")
        delete accepted.position_history
        delete accepted.move_history
        accepted.appended_move = "e4"
        accepted.position_id = 2
        if (!row.lateRelease) accepted.resolved_move_request_id = request.request_id
        endpoint.reply(accepted)
        compare(board.pendingPremove.to, "f3")
        compare(sentMoves().length, 1)

        var reply = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        delete reply.position_history
        delete reply.move_history
        reply.appended_move = "e5"
        reply.position_id = 3
        reply.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        if (row.lateRelease) reply.resolved_move_request_id = request.request_id
        endpoint.reply(reply)
        compare(sentMoves().length, 2)
        compare(sentMoves()[1].from, "g1")
        compare(sentMoves()[1].to, "f3")
        compare(sentMoves()[1].expected_position_id, 3)
    }

    // A premove's piece picker opened on your move's preview goes as a queued
    // premove would: with a rejected or unlanded move (choosing would play the
    // promotion as the move, unconfirmed), and kept through the preview and
    // the opponent's reply landing, together or one by one.
    function test_aPremovePickerPlannedOnThePreview_data() {
        return [
            {tag: "move rejected", rejected: true},
            {tag: "move settled without landing", settled: true},
            {tag: "preview then reply", stepwise: true, keeps: true},
            {tag: "preview then reply, the answer with the reply", stepwise: true, lateRelease: true, keeps: true},
            {tag: "preview and reply together", keeps: true},
            // Only a known side tells the reply's board as ours.
            {tag: "preview and reply together, its side unverified", unverified: true},
            {tag: "another move landed with a reply", otherMove: true},
            {tag: "another move landed alone", otherAlone: true}
        ]
    }

    function test_aPremovePickerPlannedOnThePreview(row) {
        var opening = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var afterKe2 = "7k/P7/8/8/8/8/4K3/8 b - - 1 1"
        var afterKd2 = "7k/P7/8/8/8/8/3K4/8 b - - 1 1"
        var promotions = [{from: "a7", to: "a8", promotion: "q"}, {from: "a7", to: "a8", promotion: "n"},
                          {from: "a7", to: "a8", promotion: "r"}, {from: "a7", to: "a8", promotion: "b"}]
        var first = state([opening], [], "white")
        first.position_id = 1
        first.legal_moves = [{from: "e1", to: "e2", promotion: null}].concat(promotions)
        endpoint.reply(first)
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("e1")
        board.onSquareTapped("e2")
        compare(sentMoves().length, 1)
        var request = sentMoves()[0]
        endpoint.reply({type: "MovePreview", game_id: "selected", request_id: request.request_id,
                        fen: afterKe2, turn: "black", last_move: ["e1", "e2"],
                        white_time_ms: 300000, black_time_ms: 300000})
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        verify(loader.item !== null && board.pendingPromotion.premove)
        // Confirm moves is on: a premove still goes unconfirmed, a move would not.
        board.moveConfirmation = true

        if (row.rejected) {
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: request.request_id,
                            reason: "Not your turn"})
        } else if (row.settled) {
            first.resolved_move_request_id = request.request_id
            endpoint.reply(first)
        } else if (row.otherAlone) {
            var elsewhere = state([opening, afterKd2], ["Kd2"], "black")
            elsewhere.position_id = 2
            elsewhere.resolved_move_request_id = request.request_id
            endpoint.reply(elsewhere)
        } else {
            if (row.stepwise) {
                var landed = state([opening, afterKe2], ["Ke2"], "black")
                landed.position_id = 2
                if (!row.lateRelease) landed.resolved_move_request_id = request.request_id
                endpoint.reply(landed)
                verify(loader.item !== null, "kept through the preview landing")
            }
            var own = row.otherMove ? afterKd2 : afterKe2
            var reply = state([opening, own, own.replace("7k/", "6k1/").replace(" b - - 1 1", " w - - 2 2")],
                              [row.otherMove ? "Kd2" : "Ke2", "Kg8"], "white")
            reply.position_id = 3
            if (!row.stepwise || row.lateRelease) reply.resolved_move_request_id = request.request_id
            if (row.unverified) reply.your_color_unverified = true
            reply.legal_moves = promotions
            endpoint.reply(reply)
        }
        compare(board.pendingPremove, null)
        if (!row.keeps) {
            compare(loader.item, null)
            compare(board.pendingPromotion, null)
            compare(sentMoves().length, 1)
            return
        }
        verify(loader.item !== null, "kept through the opponent's reply")
        loader.item.chosen("n")
        compare(board.pendingMoveConfirmation, null)
        compare(sentMoves().length, 2)
        var fired = sentMoves()[1]
        compare([fired.from, fired.to, fired.promotion, fired.expected_position_id], ["a7", "a8", "n", 3])
    }
}

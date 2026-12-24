import QtQuick 2.5
import QtTest 1.2
import "../ui"

// A move waiting for Confirm is shown played (lichess mobile draws the
// position after the parked move), the "Confirm moves" choice (never,
// correspondence only, always), and Explore in a correspondence game. None of
// it may reach MoveRequestGate or send MakeMove before the user confirms.
TestCase {
    id: testCase
    name: "LiveConfirmExplore"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterC5: "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
    // The screenshot sample's last position: White to play Rxe4.
    readonly property string rookTakes: "r2q1rk1/4bppp/2b5/8/4n3/1BP4P/P4PP1/R2QR1K1 w - - 0 20"
    readonly property string rookTook: "r2q1rk1/4bppp/2b5/8/4R3/1BP4P/P4PP1/R2Q2K1 b - - 0 20"

    property var app
    property var endpoint
    property var board

    Theme { id: theme }

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("game")
        board = findChild(app, "screenLoader").item
    }

    // A real-time game, White (you) to play Rxe4 after ...Nxe4.
    function realtime(extra) {
        var state = {
            type: "BoardState", game_id: "game", position_id: 7, fen: rookTakes, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
            legal_moves: [{from: "e1", to: "e4", promotion: null, san: "Rxe4"},
                          {from: "e1", to: "e3", promotion: null, san: "Re3"},
                          {from: "g1", to: "h1", promotion: null, san: "Kh1"}],
            position_history: [rookTakes], move_history: [], last_move: ["f6", "e4"],
            captured_by_white: ["bP"], captured_by_black: ["wP"],
            game_description: "Rated Rapid 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810}
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    // A correspondence game after 1. e4 e5, White (you) to move.
    function correspondence(extra) {
        var state = realtime({
            fen: afterE5, legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"], last_move: ["e7", "e5"],
            captured_by_white: [], captured_by_black: [],
            initial_clock_ms: null, correspondence_time_ms: 172800000,
            white_time_ms: 259200000, black_time_ms: 259200000, game_description: "Casual Correspondence"
        })
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function open(state) {
        endpoint.reply(state)
        verify(waitForRendering(board))
        settle()
    }

    // The board's partial-refresh marks from the last change have cleared.
    function settle() {
        tryVerify(function() { return board.flashSquares.length === 0 }, 1000)
    }

    function piece(square) {
        return findChild(board, "boardSquare-" + square).pieceCode
    }

    // The pieces each side's card shows it is ahead by.
    function whiteTray() { return findChild(board, "bottomPlayerBar").capturedPieces }
    function blackTray() { return findChild(board, "topPlayerBar").capturedPieces }

    function marked(square) {
        return findChild(board, "boardSquare-" + square).isLastMove
    }

    function sent(type) {
        return endpoint.sentMessages.filter(function(message) { return message.type === type })
    }

    function last(type) {
        var messages = sent(type)
        return messages.length > 0 ? messages[messages.length - 1] : null
    }

    function gate() {
        return findChild(board, "moveRequestGate")
    }

    function sorted(squares) {
        return squares.slice().sort()
    }

    // What the backend answers a MakeAnalysisMove with.
    function analysisMove(request, fen, san, extra) {
        var reply = {type: "AnalysisMove", request_id: request.request_id, from_fen: request.fen, fen: fen, san: san,
                     legal_moves: [], in_check: false, status: "playing"}
        if (extra) for (var key in extra) reply[key] = extra[key]
        return reply
    }

    // --- The parked move is shown played ---

    function test_parkedMoveShowsOnTheBoardUntilConfirm() {
        app.setConfirmMoves("always")
        open(realtime())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        verify(board.pendingMoveConfirmation !== null)
        var request = last("MakeAnalysisMove")
        compare([request.fen, request.from, request.to, request.promotion], [rookTakes, "e1", "e4", null])
        compare(sent("MakeMove").length, 0)
        compare(gate().pending, null)
        // Until the position comes back the board is the game's.
        compare([piece("e1"), piece("e4")], ["wR", "bN"])

        endpoint.reply(analysisMove(request, rookTook, "Rxe4", {captured_piece: "bN"}))
        compare([piece("e1"), piece("e4")], ["", "wR"])
        verify(marked("e1") && marked("e4") && !marked("f6"))
        // The moved piece and its marks show the move; no source frame or
        // target mark is left on top of them.
        compare(board.selectedSquare, "")
        verify(!findChild(board, "boardSquare-e4").isLegalDestination)
        compare(blackTray(), ["wB"])
        compare(findChild(board, "moveConfirmationLoader").item.title, "Confirm Rxe4")
        // Only the squares that changed refresh.
        compare(sorted(board.flashSquares), ["e1", "e4", "f6"])
        compare(sent("MakeMove").length, 0)
        compare(gate().pending, null)
        compare(board.liveFen, rookTakes)

        // Cancel puts the game's position back, refreshing the same squares.
        settle()
        mouseClick(findChild(board, "cancelMoveButton"))
        compare(board.pendingMoveConfirmation, null)
        compare([piece("e1"), piece("e4")], ["wR", "bN"])
        verify(marked("f6") && marked("e4") && !marked("e1"))
        compare(blackTray(), ["wB", "wN"])
        compare(sorted(board.flashSquares), ["e1", "e4", "f6"])
        compare(sent("MakeMove").length, 0)
        compare(gate().pending, null)
    }

    // While a move waits for Confirm, a tap on the board chooses nothing:
    // Confirm or Cancel is the only way on.
    function test_aParkedMoveTakesNoOtherTap() {
        app.setConfirmMoves("always")
        open(realtime())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        var request = last("MakeAnalysisMove")
        endpoint.reply(analysisMove(request, rookTook, "Rxe4", {captured_piece: "bN"}))
        var parked = board.pendingMoveConfirmation
        verify(parked !== null)
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")
        board.onSquareTapped("h1")
        compare(board.selectedSquare, "")
        compare(board.pendingMoveConfirmation, parked)
        compare(sent("MakeAnalysisMove").length, 1)
        compare(sent("MakeMove").length, 0)
    }

    function test_confirmSendsTheMoveWithoutRepaintingIt() {
        app.setConfirmMoves("always")
        open(realtime())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        var first = last("MakeAnalysisMove")
        // A reply to an earlier park does not show.
        board.cancelPendingMove()
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        var request = last("MakeAnalysisMove")
        verify(request.request_id !== first.request_id)
        endpoint.reply(analysisMove(first, rookTook, "Rxe4", {captured_piece: "bN"}))
        compare(piece("e4"), "bN")
        endpoint.reply(analysisMove(request, rookTook, "Rxe4", {captured_piece: "bN"}))
        compare(piece("e4"), "wR")
        settle()

        mouseClick(findChild(board, "confirmMoveButton"))
        var move = last("MakeMove")
        compare([move.from, move.to], ["e1", "e4"])
        compare(gate().pending.id, move.request_id)
        // Still the played position, its marks and captures: nothing to repaint.
        compare([piece("e1"), piece("e4")], ["", "wR"])
        verify(marked("e1") && marked("e4"))
        compare(blackTray(), ["wB"])
        compare(board.flashSquares, [])
        // The backend's own preview repeats it.
        endpoint.reply({type: "MovePreview", game_id: "game", request_id: move.request_id, fen: rookTook,
                        turn: "black", white_time_ms: 299000, black_time_ms: 300000, last_move: ["e1", "e4"],
                        in_check: false, captured_piece: "bN"})
        compare(board.flashSquares, [])
        compare(board.confirmationPreview, null)
        compare(board.topStatusText(), "Submitting Rxe4")
    }

    function test_aRejectedConfirmRestoresTheGame() {
        app.setConfirmMoves("always")
        open(realtime())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), rookTook, "Rxe4", {captured_piece: "bN"}))
        board.confirmPendingMove()
        var move = last("MakeMove")
        // Lichess can refuse before the backend's preview arrives.
        endpoint.reply({type: "MoveRejected", game_id: "game", request_id: move.request_id, reason: "Board changed."})
        compare([piece("e1"), piece("e4")], ["wR", "bN"])
        verify(marked("f6") && !marked("e1"))
        compare(blackTray(), ["wB", "wN"])
        compare(board.confirmationPreview, null)
        compare(gate().pending, null)
    }

    // Confirm and Cancel split their row edge to edge, so a tap anywhere
    // across the dialog's buttons hits one.
    function test_confirmAndCancelSplitTheirRow() {
        app.setConfirmMoves("always")
        open(realtime())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        // The row places its buttons when a frame is drawn.
        verify(waitForRendering(findChild(board, "moveConfirmationLoader").item))
        var confirm = findChild(board, "confirmMoveButton")
        var cancel = findChild(board, "cancelMoveButton")
        var row = confirm.parent
        verify(confirm.visible && cancel.visible && row.width > 0)
        compare(cancel.parent, row)
        compare(confirm.y, cancel.y)
        compare(confirm.x, 0)
        compare(cancel.x, confirm.width + row.spacing)
        compare(cancel.x + cancel.width, row.width)
        compare(confirm.width, cancel.width)
        // Confirm is the answer drawn out; Cancel stays plain.
        verify(confirm.highlighted && !cancel.highlighted)
    }

    function test_previewShowsCastlingPromotionAndCheck_data() {
        return [
            {tag: "castling onto the rook", fen: "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1",
                legal: [{from: "e1", to: "g1", promotion: null, san: "O-O"}],
                taps: ["e1", "h1"], from: "e1", to: "g1", promotion: null, title: "Confirm O-O",
                after: "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 b kq - 1 1", san: "O-O",
                pieces: {e1: "", f1: "wR", g1: "wK", h1: ""}, trays: [[], []]},
            // Chess960 lists and posts the castle as king onto rook.
            {tag: "Chess960 castling onto the rook", fen: "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1",
                legal: [{from: "e1", to: "h1", promotion: null, san: "O-O"}], variant: "chess960",
                taps: ["e1", "h1"], from: "e1", to: "h1", promotion: null, title: "Confirm O-O",
                after: "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R4RK1 b kq - 1 1", san: "O-O",
                pieces: {e1: "", f1: "wR", g1: "wK", h1: ""}, trays: [[], []]},
            {tag: "promotion to the chosen piece", fen: "3r3k/4P3/8/8/8/8/8/K7 w - - 0 1",
                legal: [{from: "e7", to: "d8", promotion: "q", san: "exd8=Q+"},
                        {from: "e7", to: "d8", promotion: "n", san: "exd8=N"}],
                taps: ["e7", "d8"], choose: "n", from: "e7", to: "d8", promotion: "n", title: "Confirm exd8=N",
                after: "3N3k/8/8/8/8/8/8/K7 b - - 0 1", san: "exd8=N", captured: "bR",
                pieces: {e7: "", d8: "wN"}, trays: [["bN"], []]},
            {tag: "check on the other king", fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1",
                legal: [{from: "a1", to: "a8", promotion: null, san: "Ra8+"}],
                taps: ["a1", "a8"], from: "a1", to: "a8", promotion: null, title: "Confirm Ra8+",
                after: "R3k3/8/8/8/8/8/8/4K3 b - - 1 1", san: "Ra8+", check: "e8",
                pieces: {a1: "", a8: "wR"}, trays: [["bR"], []]}
        ]
    }

    function test_previewShowsCastlingPromotionAndCheck(data) {
        app.setConfirmMoves("always")
        open(realtime({fen: data.fen, legal_moves: data.legal, position_history: [data.fen], last_move: null,
                       captured_by_white: [], captured_by_black: [], variant: data.variant}))
        board.onSquareTapped(data.taps[0])
        board.onSquareTapped(data.taps[1])
        if (data.choose) findChild(board, "promotionLoader").item.chosen(data.choose)
        var request = last("MakeAnalysisMove")
        compare([request.from, request.to, request.promotion], [data.from, data.to, data.promotion])
        endpoint.reply(analysisMove(request, data.after, data.san,
                                    {in_check: !!data.check, captured_piece: data.captured || null}))
        for (var square in data.pieces) compare(piece(square), data.pieces[square], square)
        verify(marked(data.from) && marked(data.to))
        compare(board.checkedSquare, data.check || "")
        compare(findChild(board, "moveConfirmationLoader").item.title, data.title)
        compare([whiteTray(), blackTray()], data.trays)
        compare(sent("MakeMove").length, 0)

        board.cancelPendingMove()
        compare(board.fen, data.fen)
        compare(board.checkedSquare, "")
        compare(sent("MakeMove").length, 0)
    }

    // The parked move is marked even with last-move highlights off.
    function test_parkedMoveIsMarkedWithHighlightsOff() {
        endpoint.reply({type: "SettingsState", confirm_moves: "always", highlight_last_move: false})
        compare(app.confirmMoves, "always")
        open(realtime())
        verify(!marked("e4") && !marked("f6"))
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), rookTook, "Rxe4", {captured_piece: "bN"}))
        verify(marked("e1") && marked("e4"))
        board.cancelPendingMove()
        verify(!marked("e1") && !marked("e4"))
    }

    // --- Never, correspondence only, always ---

    function test_confirmMovesChoiceDecidesWhichGamesConfirm_data() {
        return [
            {tag: "never, real-time", choice: "never", corr: false, parks: false},
            {tag: "never, correspondence", choice: "never", corr: true, parks: false},
            {tag: "correspondence only, real-time", choice: "correspondence", corr: false, parks: false},
            {tag: "correspondence only, correspondence", choice: "correspondence", corr: true, parks: true},
            {tag: "always, real-time", choice: "always", corr: false, parks: true},
            {tag: "always, correspondence", choice: "always", corr: true, parks: true},
            {tag: "correspondence and unlimited, real-time", choice: "correspondence_unlimited", corr: false,
                parks: false},
            {tag: "correspondence and unlimited, correspondence", choice: "correspondence_unlimited", corr: true,
                parks: true}
        ]
    }

    function test_confirmMovesChoiceDecidesWhichGamesConfirm(data) {
        app.setConfirmMoves(data.choice)
        compare(last("SaveSettings").confirm_moves, data.choice)
        open(data.corr ? correspondence() : realtime({fen: afterE5, position_history: [afterE5],
            legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}]}))
        compare(board.confirmMoves, data.choice)
        compare(board.moveConfirmation, data.parks)
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(board.pendingMoveConfirmation !== null, data.parks)
        compare(sent("MakeMove").length, data.parks ? 0 : 1)
        compare(sent("MakeAnalysisMove").length, data.parks ? 1 : 0)
    }

    // Each choice covers the speeds lila's submitMovePref reads from it:
    // correspondence is days per move, unlimited no clock at all, Always
    // leaves out bullet (lichess has no bit for it), and no choice confirms
    // against the computer.
    function test_eachChoiceConfirmsTheGamesLichessDoes_data() {
        var rows = []
        var expected = {
            never: [],
            correspondence: ["correspondence"],
            correspondence_unlimited: ["correspondence", "unlimited"],
            always: ["correspondence", "unlimited", "classical", "rapid", "blitz"]
        }
        var speeds = ["correspondence", "unlimited", "classical", "rapid", "blitz", "bullet", "ultraBullet"]
        for (var choice in expected) {
            for (var i = 0; i < speeds.length; ++i) {
                var parks = expected[choice].indexOf(speeds[i]) !== -1
                rows.push({tag: choice + ", " + speeds[i], choice: choice, speed: speeds[i], parks: parks})
                if (parks) rows.push({tag: choice + ", " + speeds[i] + " against the computer", choice: choice,
                                      speed: speeds[i], ai: 3, parks: false})
            }
        }
        return rows
    }

    function test_eachChoiceConfirmsTheGamesLichessDoes(data) {
        app.setConfirmMoves(data.choice)
        var clocked = data.speed !== "correspondence" && data.speed !== "unlimited"
        var extra = {speed: data.speed, fen: afterE5, position_history: [afterE5], position_id: 8,
                     legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}]}
        if (!clocked) {
            extra.initial_clock_ms = null
            if (data.speed === "correspondence") extra.correspondence_time_ms = 172800000
        }
        if (data.ai) extra.opponent_player = {name: "Stockfish level 3", ai_level: data.ai}
        open(realtime(extra))
        compare(board.gameSpeed, data.speed)
        compare(board.moveConfirmation, data.parks)
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(board.pendingMoveConfirmation !== null, data.parks)
        compare(sent("MakeMove").length, data.parks ? 0 : 1)
    }

    // A backend without the speed key reads a game with no real-time clock
    // as correspondence, as before.
    function test_aBoardWithoutTheSpeedReadsNoClockAsCorrespondence() {
        open(correspondence())
        compare(board.gameSpeed, "correspondence")
        verify(board.moveConfirmation)
        open(realtime({position_id: 8}))
        compare(board.gameSpeed, "")
        verify(!board.moveConfirmation)
        app.setConfirmMoves("always")
        verify(board.moveConfirmation)
    }

    function test_newUsersConfirmCorrespondenceMovesOnly() {
        compare(app.confirmMoves, "correspondence")
        open(correspondence())
        verify(board.moveConfirmation)
        open(realtime({position_id: 8}))
        verify(!board.moveConfirmation)
    }

    // Read like settings.rs: a saved choice, else the old switch (on: always,
    // off: never), else the default. Saving writes the choice only.
    function test_settingsReadTheChoiceOrTheOldSwitch_data() {
        return [
            {tag: "choice", reply: {confirm_moves: "always"}, choice: "always"},
            {tag: "correspondence and unlimited", reply: {confirm_moves: "correspondence_unlimited"},
                choice: "correspondence_unlimited"},
            {tag: "choice wins over the switch", reply: {confirm_moves: "never", move_confirmation: true},
                choice: "never"},
            {tag: "old switch on", reply: {move_confirmation: true}, choice: "always"},
            {tag: "old switch off", reply: {move_confirmation: false}, choice: "never"},
            {tag: "unknown choice, switch on", reply: {confirm_moves: "sometimes", move_confirmation: true},
                choice: "always"},
            {tag: "unknown choice", reply: {confirm_moves: "sometimes"}, choice: "correspondence"},
            {tag: "neither", reply: {}, choice: "correspondence"}
        ]
    }

    function test_settingsReadTheChoiceOrTheOldSwitch(data) {
        open(correspondence())
        app.setConfirmMoves(data.choice === "never" ? "always" : "never")
        var reply = {type: "SettingsState", request_id: last("SaveSettings").request_id}
        for (var key in data.reply) reply[key] = data.reply[key]
        endpoint.reply(reply)
        compare(app.confirmMoves, data.choice)
        compare(board.confirmMoves, data.choice)
        compare(board.moveConfirmation, data.choice !== "never")

        app.setConfirmMoves(data.choice)
        var save = last("SaveSettings")
        compare(save.confirm_moves, data.choice)
        verify(!save.hasOwnProperty("move_confirmation"))
        // Settings receives the choice and its setter.
        app.navigateTo("SettingsScreen.qml")
        var settings = findChild(app, "screenLoader").item
        compare(settings.confirmMoves, data.choice)
        settings.setConfirmMoves("always")
        compare(last("SaveSettings").confirm_moves, "always")
        compare(settings.confirmMoves, "always")
    }

    // --- Explore in a correspondence game ---

    function openActions() {
        board.showGameActions = true
        var dialog = findChild(board, "gameActionsLoader").item
        verify(dialog !== null && waitForRendering(dialog))
        return findChild(dialog, "exploreGameButton")
    }

    function startExploring(legal) {
        var button = openActions()
        verify(button.visible)
        mouseClick(button)
        verify(board.exploring)
        verify(!board.showGameActions)
        var request = last("RequestAnalysisPosition")
        compare(request.fen, board.liveFen)
        endpoint.reply({type: "AnalysisPosition", request_id: request.request_id, requested_fen: request.fen,
                        fen: request.fen, legal_moves: legal, in_check: false, status: "playing"})
        settle()
    }

    // In Explore a second tap on the chosen piece lets it go, and a press
    // and release on one square is a tap: it chooses the piece, then lets
    // it go.
    function test_exploreLetsGoOfAPieceTappedAgain() {
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"},
                        {from: "b1", to: "c3", promotion: null, san: "Nc3"}])
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")
        board.onBoardGesture("b1", "b1")
        compare(board.selectedSquare, "b1")
        board.onBoardGesture("b1", "b1")
        compare(board.selectedSquare, "")
        compare(sent("MakeAnalysisMove").length, 0)
    }

    // Opening another game while exploring refreshes what the screen showed,
    // the explored position and its move, against the next game's board.
    function test_aGameChangeWhileExploringRefreshesTheExploredSquares() {
        app.setConfirmMoves("never")
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"}])
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNf3, "Nf3"))
        settle()
        compare(board.fen, afterNf3)
        app.openGame("other")
        endpoint.reply(correspondence({game_id: "other"}))
        verify(!board.exploring)
        compare(board.fen, afterE5)
        compare(board.flashSquares.slice().sort(), ["e5", "e7", "f3", "g1"])
    }

    function test_exploreIsOfferedOnlyInGamesWithoutARealtimeClock() {
        open(realtime({fen: afterE5, position_history: [afterE5]}))
        verify(!openActions().visible)
        board.showGameActions = false
        open(correspondence())
        verify(openActions().visible)
        board.showGameActions = false
        // Not with a move on its way.
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        verify(board.pendingMoveConfirmation !== null)
        verify(!board.exploreOffered)
        board.cancelPendingMove()
        verify(board.exploreOffered)
        endpoint.finishGame("game", "white", "Resignation")
        verify(!board.exploreOffered)
    }

    function test_exploreTriesMovesWithoutSubmittingThem() {
        // Never confirm: a live tap would send at once, so any leak shows.
        app.setConfirmMoves("never")
        open(correspondence())
        var liveMarks = [marked("e7"), marked("e5")]
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"},
                        {from: "b1", to: "c3", promotion: null, san: "Nc3"}])
        // Entering repaints no square: same position, same marks.
        compare(board.fen, afterE5)
        compare([marked("e7"), marked("e5")], liveMarks)
        compare(board.topStatusText(), "Exploring · moves are not sent")
        // Back to game is the way out, drawn out from the row.
        var back = findChild(board, "boardBackToGameButton")
        verify(back.visible && back.highlighted)
        verify(!findChild(board, "boardGameActionsButton").visible)
        verify(!findChild(board, "boardMovesButton").visible)
        // Previous and Next step along the line tried, not while a move
        // tried is on its way.
        var previous = findChild(board, "boardExplorePreviousButton")
        var next = findChild(board, "boardExploreNextButton")
        verify(previous.visible && next.visible)
        // A touch target each, so they show their arrows, not their names.
        verify(previous.iconOnly && next.iconOnly)
        verify(!previous.enabled && !next.enabled)

        board.onSquareTapped("g1")
        verify(findChild(board, "boardSquare-f3").isLegalDestination)
        board.onSquareTapped("f3")
        var white = last("MakeAnalysisMove")
        compare([white.fen, white.from, white.to], [afterE5, "g1", "f3"])
        endpoint.reply(analysisMove(white, afterNf3, "Nf3", {legal_moves: [{from: "b8", to: "c6", promotion: null, san: "Nc6"}]}))
        compare([piece("g1"), piece("f3")], ["", "wN"])
        verify(marked("g1") && marked("f3"))
        compare(sorted(board.flashSquares), ["e5", "e7", "f3", "g1"])
        verify(previous.enabled && !next.enabled)
        // Either side moves in Explore, as on an analysis board.
        board.onBoardGesture("b8", "c6")
        var black = last("MakeAnalysisMove")
        compare([black.fen, black.from, black.to], [afterNf3, "b8", "c6"])
        verify(!previous.enabled && !next.enabled)
        endpoint.reply(analysisMove(black, afterNc6, "Nc6"))
        compare(piece("c6"), "bN")
        compare(board.exploreIndex, 2)
        verify(previous.enabled && !next.enabled)
        var lines = findChild(board, "recentMovesStrip")
        verify(lines.visible)
        compare(board.recentMoveRows(4).length, 1)
        compare(board.recentMoveRows(4)[0].number, 2)
        compare(board.recentMoveRows(4)[0].white.san, "Nf3")
        compare(board.recentMoveRows(4)[0].black.san, "Nc6")

        previous.clicked()
        compare(board.fen, afterNf3)
        verify(previous.enabled && next.enabled)
        next.clicked()
        compare(board.fen, afterNc6)
        board.showExploreStep(0)
        compare(board.fen, afterE5)
        verify(!previous.enabled && next.enabled)

        // Nothing reached the game: no MakeMove, no gate, same game position.
        board.requestMove("g1", "f3", null)
        verify(!board.submitMove("g1", "f3", null))
        compare(sent("MakeMove").length, 0)
        compare(gate().pending, null)
        compare(board.liveFen, afterE5)
        verify(!board.moveUnsettled)

        board.showExploreStep(2)
        settle()
        mouseClick(findChild(board, "boardBackToGameButton"))
        verify(!board.exploring)
        compare(board.fen, afterE5)
        compare([piece("g1"), piece("f3"), piece("c6"), piece("b8")], ["wN", "", "", "bN"])
        compare([marked("e7"), marked("e5")], liveMarks)
        verify(findChild(board, "boardGameActionsButton").visible)
        compare(board.topStatusText(), "Your move")
        compare(sent("MakeMove").length, 0)
        // The game's own move goes through as before.
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(sent("MakeMove").length, 1)
    }

    // A line that ends the game says how, as Review's Explore does; going
    // back along the line puts "Exploring" back.
    function test_anExploredLineThatEndsTheGameSaysHow_data() {
        return [
            {tag: "checkmate", fen: "7k/8/5KQ1/8/8/8/8/8 w - - 0 60", to: "g7", san: "Qg7#",
                after: "7k/6Q1/5K2/8/8/8/8/8 b - - 1 60", check: true, text: "Exploring · checkmate, line ends"},
            {tag: "stalemate", fen: "7k/8/5KQ1/8/8/8/8/8 w - - 0 60", to: "f7", san: "Qf7",
                after: "7k/5Q2/5K2/8/8/8/8/8 b - - 1 60", check: false, text: "Exploring · stalemate, line ends"},
            {tag: "insufficient material", fen: "7k/8/5K2/8/8/8/6q1/4N3 w - - 0 60", from: "e1", to: "g2",
                san: "Nxg2", after: "7k/8/5K2/8/8/8/6N1/8 b - - 0 60", check: false,
                status: "insufficient_material", text: "Exploring · drawn, insufficient material"},
            {tag: "fifty-move rule", fen: "7k/8/5KQ1/8/8/8/8/8 w - - 99 60", to: "e8", san: "Qe8+",
                after: "4Q2k/8/5K2/8/8/8/8/8 b - - 100 60", check: true,
                status: "fifty_moves", text: "Exploring · drawn, fifty-move rule"}
        ]
    }

    function test_anExploredLineThatEndsTheGameSaysHow(data) {
        var from = data.from || "g6"
        open(correspondence({fen: data.fen, position_history: [data.fen], move_history: [], last_move: null,
                             legal_moves: [{from: from, to: data.to, promotion: null, san: data.san}]}))
        startExploring([{from: from, to: data.to, promotion: null, san: data.san}])
        compare(board.topStatusText(), "Exploring · moves are not sent")
        board.onSquareTapped(from)
        board.onSquareTapped(data.to)
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), data.after, data.san,
                                    {in_check: data.check, status: data.status || data.tag}))
        compare(board.fen, data.after)
        compare(board.topStatusText(), data.text)
        board.showExploreStep(0)
        compare(board.topStatusText(), "Exploring · moves are not sent")
        board.showExploreStep(1)
        compare(board.topStatusText(), data.text)
        // What the game did meanwhile comes first.
        board.exploreGameChange = "Opponent played 60… Kh7"
        compare(board.topStatusText(), "Opponent played 60… Kh7")
    }

    // The game moves on while you explore: the board stays on your line, the
    // status line names the move and the clocks follow the game.
    function test_anOpponentMoveWhileExploringIsNamed() {
        open(correspondence({fen: afterE4, turn: "black", legal_moves: [], last_move: ["e2", "e4"],
                             position_history: [start, afterE4], move_history: ["e4"]}))
        startExploring([{from: "e7", to: "e5", promotion: null, san: "e5"}])
        compare(board.activeTurnColor, "black")
        board.onSquareTapped("e7")
        board.onSquareTapped("e5")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterE5, "e5"))
        compare(board.fen, afterE5)
        settle()

        endpoint.reply(correspondence({position_id: 8, fen: afterC5, last_move: ["c7", "c5"],
                                       position_history: [start, afterE4, afterC5], move_history: ["e4", "c5"]}))
        verify(board.exploring)
        compare(board.fen, afterE5)
        compare(board.flashSquares, [])
        compare(board.topStatusText(), "Opponent played 1… c5")
        compare(board.liveFen, afterC5)
        compare(board.activeTurnColor, "white")
        verify(board.statusNeedsYou())
        verify(findChild(board, "bottomPlayerBar").active)

        mouseClick(findChild(board, "boardBackToGameButton"))
        compare(board.fen, afterC5)
        compare(piece("c5"), "bP")
        compare(board.topStatusText(), "Your move")
        compare(sent("MakeMove").length, 0)
    }

    function test_exploreEndsWithTheGame() {
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"}])
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNf3, "Nf3"))
        compare(board.fen, afterNf3)
        endpoint.finishGame("game", "black", "Resignation")
        verify(!board.exploring)
        compare(board.fen, afterE5)
        verify(board.showGameOverDialog)
        compare(sent("MakeMove").length, 0)
    }

    // Explore chooses only pieces of the side to move: an empty square or
    // the other side's piece chooses nothing, another piece of the side to
    // move takes the choice over, a drag from a square that cannot move
    // changes nothing, and a drag that cannot go leaves nothing chosen.
    function test_exploreChoosesOnlyPiecesOfTheSideToMove() {
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"},
                        {from: "b1", to: "c3", promotion: null, san: "Nc3"}])
        board.onSquareTapped("e3")
        compare(board.selectedSquare, "")
        board.onSquareTapped("b8")
        compare(board.selectedSquare, "")
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "g1")
        board.onSquareTapped("b1")
        compare(board.selectedSquare, "b1")
        board.onBoardGesture("e3", "e4")
        compare(board.selectedSquare, "b1")
        board.onBoardGesture("g1", "g4")
        compare(board.selectedSquare, "")
        compare(sent("MakeAnalysisMove").length, 0)
    }

    // While a move tried is on its way its square stays chosen and a reply
    // for another request is no answer to it. A failure's notice outlasts a
    // board of the same position, and a later answer clears it.
    // A tap on the move strip while a move tried is on its way stays put:
    // stepping away would drop that move's answer.
    function test_theMoveStripWaitsForAnExploreAnswer() {
        var afterBc4 = "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"}])
        board.onBoardGesture("g1", "f3")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNf3, "Nf3",
                                    {legal_moves: [{from: "b8", to: "c6", promotion: null, san: "Nc6"}]}))
        board.onBoardGesture("b8", "c6")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNc6, "Nc6",
                                    {legal_moves: [{from: "f1", to: "c4", promotion: null, san: "Bc4"}]}))
        board.onBoardGesture("f1", "c4")
        var pending = last("MakeAnalysisMove")
        compare(pending.fen, afterNc6)
        settle()
        var row = findChild(board, "recentMoveLine")
        compare(row.whiteMove.san, "Nf3")
        var cell = findChild(row, "whiteMoveMouseArea")
        verify(waitForRendering(row))
        mouseClick(cell, cell.width / 2, cell.height / 2)
        compare(board.exploreIndex, 2)
        compare(board.fen, afterNc6)
        endpoint.reply(analysisMove(pending, afterBc4, "Bc4"))
        compare(board.exploreIndex, 3)
        compare(board.fen, afterBc4)
        // Once answered, the strip steps along the line again.
        settle()
        row = findChild(board, "recentMoveLine")
        compare(row.whiteMove.san, "Nf3")
        cell = findChild(row, "whiteMoveMouseArea")
        verify(waitForRendering(row))
        mouseClick(cell, cell.width / 2, cell.height / 2)
        compare(board.exploreIndex, 1)
        compare(board.fen, afterNf3)
    }

    function test_exploreKeepsItsMoveUntilItsOwnAnswer() {
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"},
                        {from: "b1", to: "c3", promotion: null, san: "Nc3"}])
        board.onSquareTapped("b1")
        board.onSquareTapped("c3")
        var failed = last("MakeAnalysisMove")
        compare([failed.from, failed.to], ["b1", "c3"])
        compare(board.selectedSquare, "b1")
        endpoint.reply({type: "AnalysisFailed", request_id: failed.request_id, message: "Could not explore Nc3."})
        compare(board.topStatusText(), "Could not explore Nc3.")
        endpoint.reply(correspondence())
        verify(board.exploring)
        compare(board.topStatusText(), "Could not explore Nc3.")
        board.onBoardGesture("g1", "f3")
        var request = last("MakeAnalysisMove")
        verify(request.request_id > failed.request_id)
        compare(board.selectedSquare, "g1")
        endpoint.reply(analysisMove({request_id: request.request_id + 100, fen: afterE5}, afterNf3, "Nf3"))
        compare(board.fen, afterE5)
        compare(board.selectedSquare, "g1")
        endpoint.reply(analysisMove(request, afterNf3, "Nf3"))
        compare(board.fen, afterNf3)
        compare(board.topStatusText(), "Exploring · moves are not sent")
    }

    // While an explored move waits for its answer, a tap chooses nothing
    // and sends nothing: the move tried stays chosen until it is answered.
    function test_exploreTakesNoTapWhileAMoveIsAnswered() {
        var afterNc3 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/2N5/PPPP1PPP/R1BQKBNR b KQkq - 1 2"
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"},
                        {from: "b1", to: "c3", promotion: null, san: "Nc3"}])
        board.onSquareTapped("b1")
        board.onSquareTapped("c3")
        var request = last("MakeAnalysisMove")
        compare(board.selectedSquare, "b1")
        board.onSquareTapped("b1")
        compare(board.selectedSquare, "b1")
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "b1")
        board.onSquareTapped("f3")
        board.onBoardGesture("g1", "g1")
        compare(board.selectedSquare, "b1")
        compare(sent("MakeAnalysisMove").length, 1)
        endpoint.reply(analysisMove(request, afterNc3, "Nc3"))
        compare(board.fen, afterNc3)
        compare(board.selectedSquare, "")
    }

    // Only Explore's own failure gives way to its next answer: a notice
    // about the game stays on the status line.
    function test_anExploreAnswerLeavesAGameNoticeStanding() {
        open(correspondence())
        startExploring([{from: "g1", to: "f3", promotion: null, san: "Nf3"}])
        endpoint.reply({type: "ErrorMsg", message: "Lichess did not answer."})
        compare(board.topStatusText(), "Lichess did not answer.")
        board.onBoardGesture("g1", "f3")
        var request = last("MakeAnalysisMove")
        endpoint.reply(analysisMove(request, afterNf3, "Nf3"))
        compare(board.fen, afterNf3)
        compare(board.topStatusText(), "Lichess did not answer.")
    }

    // The game's first move while exploring is named; a takeback while
    // exploring is only reported.
    function test_theGamesMovesWhileExploringAreNamedOrReported() {
        open(correspondence({fen: start, turn: "white", your_color: "black", legal_moves: [], last_move: null,
                             position_history: [start], move_history: []}))
        startExploring([{from: "e2", to: "e4", promotion: null, san: "e4"}])
        endpoint.reply(correspondence({position_id: 8, fen: afterE4, turn: "black", your_color: "black",
                                       last_move: ["e2", "e4"], position_history: [start, afterE4],
                                       move_history: ["e4"]}))
        verify(board.exploring)
        compare(board.topStatusText(), "Opponent played 1. e4")
        endpoint.reply(correspondence({position_id: 9, fen: afterE5, turn: "white", your_color: "black",
                                       legal_moves: [], last_move: ["e7", "e5"],
                                       position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"]}))
        compare(board.topStatusText(), "You played 1… e5")
        endpoint.reply(correspondence({position_id: 10, fen: afterE4, turn: "black", your_color: "black",
                                       last_move: ["e2", "e4"], position_history: [start, afterE4],
                                       move_history: ["e4"]}))
        verify(board.exploring)
        compare(board.topStatusText(), "The game's position changed")
    }

    // With Lichess's queen promotion set to always, Explore promotes to a
    // queen at once, as a move on your turn does.
    function test_exploreQueensAtOnceWhenAutoQueenIsAlways() {
        var promotion = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        open(correspondence({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
                             legal_moves: []}))
        board.autoQueen = "always"
        startExploring([{from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                        {from: "a7", to: "a8", promotion: "r", san: "a8=R+"},
                        {from: "a7", to: "a8", promotion: "b", san: "a8=B"},
                        {from: "a7", to: "a8", promotion: "n", san: "a8=N"}])
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        compare(board.pendingPromotion, null)
        var request = last("MakeAnalysisMove")
        compare([request.from, request.to, request.promotion], ["a7", "a8", "q"])
    }

    function test_explorePromotionUsesThePicker() {
        var promotion = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        open(correspondence({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
                             legal_moves: []}))
        startExploring([{from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                        {from: "a7", to: "a8", promotion: "n", san: "a8=N"}])
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var picker = findChild(board, "promotionLoader").item
        verify(picker !== null)
        compare(picker.moveLabel, "a8")
        picker.chosen("n")
        var request = last("MakeAnalysisMove")
        compare([request.from, request.to, request.promotion], ["a7", "a8", "n"])
        endpoint.reply(analysisMove(request, "N6k/8/8/8/8/8/8/K7 b - - 0 1", "a8=N"))
        compare(piece("a8"), "wN")
        compare(sent("MakeMove").length, 0)
        compare(gate().pending, null)
    }

    // An Explore failure names the explored position. It used to stay on the
    // status line after Back to game, standing in for "Your move" until the
    // game changed (possibly days in a correspondence game).
    function test_anExploreFailureNoticeEndsWithItsExplore() {
        open(correspondence())
        compare(board.topStatusText(), "Your move")
        board.startExploring()
        var request = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(request.type, "RequestAnalysisPosition")
        endpoint.reply({type: "AnalysisFailed", request_id: request.request_id, message: "Invalid analysis position: x"})
        compare(board.topStatusText(), "Invalid analysis position: x")
        board.stopExploring()
        verify(!board.exploring)
        compare(board.topStatusText(), "Your move")
    }

    // A piece choice open in Explore closes when Explore steps to another of
    // its positions or ends: no picker stays up for a move not on the board.
    function test_explorePiecePickerClosesOnAStepOrTheEnd() {
        var promotion = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        var afterKb1 = "7k/P7/8/8/8/8/8/1K6 b - - 1 1"
        open(correspondence({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
                             legal_moves: []}))
        startExploring([{from: "a1", to: "b1", promotion: null, san: "Kb1"},
                        {from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                        {from: "a7", to: "a8", promotion: "n", san: "a8=N"}])
        board.onSquareTapped("a1")
        board.onSquareTapped("b1")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterKb1, "Kb1",
                                    {legal_moves: [{from: "h8", to: "g8", promotion: null, san: "Kg8"}]}))
        compare(board.exploreIndex, 1)
        board.showExploreStep(0)
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        verify(board.pendingPromotion && board.pendingPromotion.explore)
        board.showExploreStep(1)
        compare(board.exploreIndex, 1)
        compare(board.pendingPromotion, null)

        board.showExploreStep(0)
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        verify(board.pendingPromotion && board.pendingPromotion.explore)
        board.stopExploring()
        verify(!board.exploring)
        compare(board.pendingPromotion, null)
        compare(sent("MakeAnalysisMove").length, 1)
    }

    // With more lines than the strip holds, it shows the line of the step
    // Explore shows, numbered from where Explore began.
    function test_recentMovesFollowTheStepExploreShows() {
        app.setConfirmMoves("never")
        open(correspondence({fen: afterE4, turn: "black", position_history: [start, afterE4], move_history: ["e4"],
                             last_move: ["e2", "e4"], legal_moves: []}))
        startExploring([{from: "e7", to: "e5", promotion: null, san: "e5"}])
        board.onSquareTapped("e7")
        board.onSquareTapped("e5")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterE5, "e5",
                                    {legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}]}))
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNf3, "Nf3",
                                    {legal_moves: [{from: "b8", to: "c6", promotion: null, san: "Nc6"}]}))
        board.onSquareTapped("b8")
        board.onSquareTapped("c6")
        endpoint.reply(analysisMove(last("MakeAnalysisMove"), afterNc6, "Nc6"))
        compare(board.exploreIndex, 3)
        function numbers(count) { return board.recentMoveRows(count).map(function(row) { return row.number }) }
        compare(numbers(1), [2])
        compare(board.recentMoveRows(1)[0].black.san, "Nc6")
        board.showExploreStep(2)
        compare(numbers(1), [2])
        compare(board.recentMoveRows(1)[0].white.san, "Nf3")
        board.showExploreStep(1)
        compare(numbers(1), [1])
        compare(board.recentMoveRows(1)[0].black.san, "e5")
        compare(numbers(4), [1, 2])
    }

    // Answering the game's takeback offer from Explore keeps Explore's own
    // piece choice: only the game's picker goes, as lila's takebackYes's.
    function test_answeringATakebackKeepsExploresPicker() {
        var promotion = "7k/P7/8/8/8/8/8/K7 w - - 0 1"
        open(correspondence({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
                             legal_moves: [], takeback_offered_by_opponent: true}))
        startExploring([{from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                        {from: "a7", to: "a8", promotion: "n", san: "a8=N"}])
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        verify(board.pendingPromotion && board.pendingPromotion.explore)
        board.respondToOffer("accept")
        compare(sent("TakebackAction").length, 1)
        verify(board.pendingPromotion && board.pendingPromotion.explore)
        var picker = findChild(board, "promotionLoader").item
        verify(picker.choicesEnabled)
        picker.chosen("n")
        compare([last("MakeAnalysisMove").from, last("MakeAnalysisMove").promotion], ["a7", "n"])
    }
}

import QtQuick 2.5
import QtTest 1.2
import "LiveSampleGame.js" as Sample

// Live-game screenshot harness: every in-game state the board screen can show,
// rendered through the real main.qml and the stub AppLoad endpoint at the
// Paper Pro Move's 954x1696 canvas. Run with scripts/ui-screenshots.sh (or
// pass "CaptureLive" as its filter); PNGs land in ui-screenshots/live-*.png.
TestCase {
    id: testCase
    name: "CaptureLive"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string promotionFen: "7k/P7/8/8/8/8/5PPP/4K3 w - - 0 1"
    // 1. e4 e5 2. f4 Qh4+ -- White to move and in check.
    readonly property string checkFen: "rnb1kbnr/pppp1ppp/8/4p3/4PP1q/8/PPPP2PP/RNBQKBNR w KQkq - 1 3"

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
        image.save(outDir + "/live-" + name + ".png")
    }

    function capturedBy(color, plies) {
        var prefix = color === "white" ? "b" : "w"
        var out = []
        for (var i = 0; i < Sample.captures.length; i++) {
            var capture = Sample.captures[i]
            if (capture.ply <= plies && capture.piece.charAt(0) === prefix) out.push(capture.piece)
        }
        return out
    }

    // A full snapshot at `plies` half-moves into the sample game.
    function snapshot(plies, extra) {
        var ply = plies === undefined ? Sample.fens.length - 1 : plies
        var state = {
            type: "BoardState", game_id: "live1", rated: true, position_id: 40 + ply,
            from_game_stream: true, game_stream_connected: true,
            fen: Sample.fens[ply], turn: ply % 2 === 0 ? "white" : "black",
            white_time_ms: 412000, black_time_ms: 377000,
            legal_moves: ply === Sample.fens.length - 1 ? Sample.finalLegal : [],
            last_move: ply > 0 ? [Sample.ucis[ply - 1].slice(0, 2), Sample.ucis[ply - 1].slice(2, 4)] : null,
            your_color: "white", in_check: false,
            draw_offered_by_opponent: false, takeback_offered_by_opponent: false,
            draw_offered_by_you: false, takeback_offered_by_you: false,
            can_abort: false, can_berserk: false, can_offer_draw: true,
            can_offer_takeback: true, can_give_time: true,
            move_history: Sample.sans.slice(0, ply), position_history: Sample.fens.slice(0, ply + 1),
            capture_history: Sample.captures.filter(function(c) { return c.ply <= ply }),
            captured_by_white: capturedBy("white", ply), captured_by_black: capturedBy("black", ply),
            your_player: {id: "beezy93", name: "beezy93", title: null, rating: 2284, provisional: false},
            opponent_player: {id: "magnusfan", name: "MagnusFan", title: "FM", rating: 2241, provisional: false},
            game_description: "Rated Rapid 10+5", first_move_time_ms: null,
            main_clock_paused: false, initial_clock_ms: 600000
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function openLive(state) {
        app.openGame(state.game_id)
        endpoint.reply(state)
        var board = screen.item
        endpoint.reply({type: "PlayerStatuses", game_id: state.game_id, players: [
            {id: "magnusfan", online: true, playing: true},
            {id: "beezy93", online: true, playing: true, patron: true}
        ]})
        return board
    }

    function test_01_your_move() {
        boot(false)
        openLive(snapshot())
        shot("01-your-move")
    }

    function test_02_your_move_dark() {
        boot(true)
        openLive(snapshot())
        shot("02-your-move-dark")
    }

    function test_03_selected() {
        boot(false)
        var board = openLive(snapshot())
        board.onSquareTapped("e1")
        shot("03-selected")
    }

    function test_04_opponent_to_move() {
        boot(false)
        openLive(snapshot(Sample.fens.length - 2))
        shot("04-opponent-to-move")
    }

    function test_05_opponent_to_move_dark() {
        boot(true)
        openLive(snapshot(Sample.fens.length - 2))
        shot("05-opponent-to-move-dark")
    }

    function checkState(extra) {
        var state = snapshot(0, {
            fen: checkFen, turn: "white", in_check: true, last_move: ["d8", "h4"],
            move_history: ["e4", "e5", "f4", "Qh4+"],
            position_history: [startFen,
                "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
                "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2",
                "rnbqkbnr/pppp1ppp/8/4p3/4PP2/8/PPPP2PP/RNBQKBNR b KQkq - 0 2", checkFen],
            capture_history: [], captured_by_white: [], captured_by_black: [],
            legal_moves: [{from: "e1", to: "e2", promotion: null}, {from: "g2", to: "g3", promotion: null}],
            white_time_ms: 588000, black_time_ms: 594000, game_description: "Casual Blitz 3+2",
            initial_clock_ms: 180000
        })
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function test_06_in_check() {
        boot(false)
        openLive(checkState({white_time_ms: 154000, black_time_ms: 171000}))
        shot("06-in-check")
    }

    function test_07_low_time_dark() {
        boot(true)
        openLive(snapshot(undefined, {white_time_ms: 9000, black_time_ms: 64000}))
        shot("07-low-time-dark")
    }

    function test_08_draw_offered() {
        boot(false)
        openLive(snapshot(undefined, {draw_offered_by_opponent: true}))
        shot("08-draw-offered")
    }

    function test_09_draw_offered_actions() {
        boot(false)
        var board = openLive(snapshot(undefined, {draw_offered_by_opponent: true}))
        board.showGameActions = true
        shot("09-draw-offered-actions")
    }

    function test_10_takeback_offered_actions_dark() {
        boot(true)
        var board = openLive(snapshot(Sample.fens.length - 2, {takeback_offered_by_opponent: true}))
        board.showGameActions = true
        shot("10-takeback-offered-actions-dark")
    }

    function test_11_opponent_gone_claim() {
        boot(false)
        var board = openLive(snapshot(Sample.fens.length - 2, {opponent_departure: {claim_win_in_seconds: 0}}))
        shot("11-opponent-gone")
        board.showGameActions = true
        shot("12-opponent-gone-actions")
    }

    // The parked move is shown played (gap 7 in docs/ui-gap-research.md):
    // the rook on e4, the knight in White's tray, e1 and e4 marked.
    function answerPreview(fen, san, extra) {
        var request = endpoint.sentMessages.filter(function(message) {
            return message.type === "MakeAnalysisMove"
        }).pop()
        var reply = {type: "AnalysisMove", request_id: request.request_id, from_fen: request.fen, fen: fen,
                     san: san, legal_moves: [], in_check: false, status: "playing"}
        if (extra) for (var key in extra) reply[key] = extra[key]
        endpoint.reply(reply)
        settle()
    }

    // The changed squares' refresh flash is over, so the shot shows pieces.
    function settle() {
        tryVerify(function() { return screen.item.flashSquares.length === 0 }, 1000)
    }

    function test_13_move_confirmation() {
        boot(false)
        app.setConfirmMoves("always")
        var board = openLive(snapshot())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        answerPreview("r2q1rk1/4bppp/2b5/8/4R3/1BP4P/P4PP1/R2Q2K1 b - - 0 20", "Rxe4", {captured_piece: "bN"})
        shot("13-move-confirmation")
    }

    function test_14_promotion() {
        boot(false)
        var board = openLive(snapshot(0, {
            fen: promotionFen, turn: "white", move_history: [], position_history: [promotionFen],
            capture_history: [], captured_by_white: ["bQ", "bR", "bR", "bB", "bB", "bN", "bN",
                                                     "bP", "bP", "bP", "bP", "bP", "bP", "bP", "bP"],
            captured_by_black: ["wQ", "wR", "wR", "wB", "wB", "wN", "wN", "wP", "wP", "wP", "wP"],
            legal_moves: [{from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                          {from: "a7", to: "a8", promotion: "r", san: "a8=R+"},
                          {from: "a7", to: "a8", promotion: "b", san: "a8=B"},
                          {from: "a7", to: "a8", promotion: "n", san: "a8=N"}],
            last_move: null, white_time_ms: 41000, black_time_ms: 23000
        }))
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        shot("14-promotion")
    }

    function test_15_premove_queued() {
        boot(false)
        app.setPremovesEnabled(true)
        var board = openLive(snapshot(Sample.fens.length - 2))
        board.onSquareTapped("e4")
        board.onSquareTapped("e5")
        verify(board.pendingPremove !== null)
        shot("15-premove-queued")
    }

    function test_16_reconnecting() {
        boot(false)
        var board = openLive(snapshot())
        endpoint.reply({type: "GameStreamReconnecting", game_id: "live1"})
        shot("16-reconnecting")
    }

    function test_17_waiting_for_start() {
        boot(false)
        openLive(snapshot(0, {awaiting_game_start: true, first_move_time_ms: 24000,
                              white_time_ms: 600000, black_time_ms: 600000, legal_moves: [],
                              can_abort: true, can_offer_draw: false, can_offer_takeback: false,
                              can_berserk: false, can_give_time: false}))
        shot("17-waiting-for-start")
    }

    function test_18_first_move_deadline() {
        boot(false)
        var state = snapshot(0, {first_move_time_ms: 18000, white_time_ms: 600000, black_time_ms: 600000,
                                 legal_moves: [{from: "e2", to: "e4", promotion: null}],
                                 can_abort: true, can_offer_draw: false, can_offer_takeback: false})
        openLive(state)
        shot("18-first-move-deadline")
    }

    function test_19_game_over() {
        boot(false)
        var board = openLive(snapshot())
        endpoint.reply({type: "GameOver", game_id: "live1", result: "black", reason: "Time forfeit"})
        endpoint.reply({type: "RatingDiff", game_id: "live1", rating_diff: -7})
        shot("19-game-over")
        board.showGameOverDialog = false
        shot("20-game-over-board")
    }

    function test_21_game_over_dark() {
        boot(true)
        openLive(snapshot())
        endpoint.reply({type: "GameOver", game_id: "live1", result: "white", reason: "Checkmate"})
        endpoint.reply({type: "RatingDiff", game_id: "live1", rating_diff: 6})
        shot("21-game-over-dark")
    }

    function test_22_actions() {
        boot(false)
        var board = openLive(snapshot())
        board.showGameActions = true
        shot("22-actions")
    }

    function test_23_actions_dark() {
        boot(true)
        var board = openLive(snapshot())
        board.showGameActions = true
        shot("23-actions-dark")
    }

    function test_24_moves() {
        boot(false)
        var board = openLive(snapshot())
        board.showMoves = true
        shot("24-moves")
    }

    function test_25_moves_dark_history() {
        boot(true)
        var board = openLive(snapshot())
        board.showHistoryPosition(12)
        shot("25-history-board-dark")
        board.showMoves = true
        shot("26-moves-dark-history")
    }

    function test_27_stream_failed() {
        boot(false)
        openLive(snapshot())
        endpoint.reply({type: "GameStreamFailed", game_id: "live1",
                        message: "Updates stopped. Return to Home and reopen this game."})
        shot("27-stream-failed")
    }

    function test_28_loading() {
        boot(false)
        app.openGame("live1")
        shot("28-loading")
    }

    function test_29_black_flipped_no_coords() {
        boot(false)
        app.setShowCoordinates(false)
        var state = snapshot(Sample.fens.length - 2, {
            your_color: "black",
            your_player: {id: "beezy93", name: "beezy93", rating: 2284},
            opponent_player: {id: "stockfish", name: "Stockfish level 3"},
            game_description: "Casual Correspondence", initial_clock_ms: null,
            correspondence_time_ms: 86400000 * 2 + 3600000
        })
        openLive(state)
        shot("29-black-correspondence")
    }

    function test_30_annotations_and_takeback_pending() {
        boot(false)
        var board = openLive(snapshot(undefined, {takeback_offered_by_you: true}))
        board.toggleAnnotation("f3", "e5")
        board.toggleAnnotation("c3", "c3")
        board.annotationMode = true
        shot("30-annotating")
    }

    // The opponent's offers are answered on their card's status line.
    function test_31_takeback_offered() {
        boot(false)
        openLive(snapshot(Sample.fens.length - 2, {takeback_offered_by_opponent: true}))
        shot("31-takeback-offered")
    }

    function test_32_draw_offered_dark() {
        boot(true)
        openLive(snapshot(undefined, {draw_offered_by_opponent: true}))
        shot("32-draw-offered-dark")
    }

    function test_33_promotion_confirmation() {
        boot(false)
        app.setConfirmMoves("always")
        var board = openLive(snapshot(0, {
            fen: promotionFen, turn: "white", move_history: [], position_history: [promotionFen],
            capture_history: [], captured_by_white: [], captured_by_black: [],
            legal_moves: [{from: "a7", to: "a8", promotion: "q", san: "a8=Q+"},
                          {from: "a7", to: "a8", promotion: "n", san: "a8=N"}],
            last_move: null, white_time_ms: 41000, black_time_ms: 23000
        }))
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        findChild(board, "promotionLoader").item.chosen("n")
        answerPreview("N6k/8/8/8/8/8/5PPP/4K3 b - - 0 1", "a8=N")
        shot("33-promotion-confirmation")
    }

    function test_34_game_over_draw_dark() {
        boot(true)
        var board = openLive(snapshot())
        endpoint.reply({type: "GameOver", game_id: "live1", result: "draw", reason: "Agreement"})
        shot("34-game-over-draw-dark")
    }

    // Correspondence after your move: the top bar's Back and the strip's Next
    // game lead on to the two other games awaiting your move (gap 1 in
    // docs/ui-gap-research.md).
    function test_36_correspondence_next_game() {
        boot(false)
        var reads = endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" })
        endpoint.reply({type: "HomeState", request_id: reads[reads.length - 1].request_id, ongoing_games: [
            {game_id: "corr0", is_my_turn: false, speed: "correspondence"},
            {game_id: "live1", is_my_turn: true, speed: "correspondence"},
            {game_id: "corr2", is_my_turn: true, speed: "correspondence"},
            {game_id: "corr3", is_my_turn: true, speed: "correspondence"}
        ]})
        var board = openLive(snapshot(Sample.fens.length - 2, {
            game_description: "Rated Correspondence", game_details: "Correspondence • 3 days/move",
            initial_clock_ms: null, correspondence_time_ms: 86400000 * 2 + 3600000,
            white_time_ms: 259200000, black_time_ms: 259200000, can_give_time: false
        }))
        verify(findChild(app, "topBarBackButton").visible)
        verify(findChild(board, "boardNextGameButton").visible)
        shot("36-correspondence-next-game")
    }

    // Rematch and New opponent on the result card (gap 4 in
    // docs/ui-gap-research.md): a game from a seek offers both, and Rematch
    // waits for the opponent's answer in New game.
    function test_40_game_over_rematch() {
        boot(false)
        var board = openLive(snapshot(undefined, {
            legal_moves: [], outcome: {result: "white", reason: "Resignation", rating_diff: 6},
            rematch: {username: "MagnusFan", minutes: 10, increment: 5, rated: true, color: "black",
                      new_opponent: true}
        }))
        verify(board.rematchOffered && board.newOpponentOffered)
        shot("40-game-over-rematch")
        board.startRematch()
        var challenges = function() {
            return endpoint.sentMessages.filter(function(message) { return message.type === "CreateChallenge" })
        }
        tryVerify(function() { return challenges().length === 1 })
        endpoint.reply({type: "ChallengeCreated", request_id: challenges()[0].request_id, game_id: "rematch1"})
        shot("41-rematch-waiting")
    }

    // Against the computer: the same level, the other side.
    function test_42_game_over_rematch_dark() {
        boot(true)
        var board = openLive(snapshot(undefined, {
            legal_moves: [], rated: false, game_description: "Casual Rapid 10+5",
            opponent_player: {name: "Stockfish level 5", rating: null},
            outcome: {result: "black", reason: "Checkmate"},
            rematch: {level: 5, minutes: 10, increment: 5, rated: false, color: "black"}
        }))
        verify(board.rematchOffered && !board.newOpponentOffered)
        shot("42-game-over-rematch-dark")
    }

    function correspondenceGame(extra) {
        var state = snapshot(Sample.fens.length - 1, {
            game_description: "Rated Correspondence", game_details: "Correspondence • 3 days/move",
            initial_clock_ms: null, correspondence_time_ms: 86400000 * 2 + 3600000,
            white_time_ms: 259200000, black_time_ms: 259200000, can_give_time: false
        })
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    // Correspondence confirms by default ("Correspondence only"), with the
    // move shown played under the dock.
    function test_43_correspondence_confirmation() {
        boot(false)
        var board = openLive(correspondenceGame())
        board.onSquareTapped("e1")
        board.onSquareTapped("e4")
        answerPreview("r2q1rk1/4bppp/2b5/8/4R3/1BP4P/P4PP1/R2Q2K1 b - - 0 20", "Rxe4", {captured_piece: "bN"})
        shot("43-correspondence-confirmation")
    }

    // Explore in a correspondence game (gap 6): the Actions entry while the
    // opponent is to move, two tried moves with the line in the strip, and
    // the opponent's real move named while you keep exploring.
    function test_44_correspondence_explore() {
        var waiting = Sample.fens.length - 2
        for (var dark = 0; dark < 2; ++dark) {
            boot(dark === 1)
            var suffix = dark ? "-dark" : ""
            var board = openLive(correspondenceGame({
                position_id: 40 + waiting, fen: Sample.fens[waiting], turn: "black", legal_moves: [],
                last_move: ["b2", "c3"], move_history: Sample.sans.slice(0, waiting),
                position_history: Sample.fens.slice(0, waiting + 1),
                capture_history: Sample.captures.filter(function(c) { return c.ply <= waiting }),
                captured_by_white: capturedBy("white", waiting), captured_by_black: capturedBy("black", waiting)
            }))
            board.showGameActions = true
            if (!dark) shot("44-explore-entry")
            findChild(findChild(board, "gameActionsLoader").item, "exploreGameButton").clicked()
            var position = endpoint.sentMessages.filter(function(message) {
                return message.type === "RequestAnalysisPosition"
            }).pop()
            endpoint.reply({type: "AnalysisPosition", request_id: position.request_id, requested_fen: position.fen,
                            fen: position.fen, in_check: false, status: "playing",
                            legal_moves: [{from: "f6", to: "e4", promotion: null, san: "Nxe4"},
                                          {from: "f6", to: "d5", promotion: null, san: "Nd5"}]})
            board.onSquareTapped("f6")
            board.onSquareTapped("e4")
            answerPreview(Sample.fens[waiting + 1], "Nxe4", {captured_piece: "wP", legal_moves: Sample.finalLegal})
            board.onSquareTapped("b3")
            board.onSquareTapped("f7")
            answerPreview("r2q1rk1/4bBpp/2b5/8/4n3/2P4P/P4PP1/R2QR1K1 b - - 0 20", "Bxf7+",
                          {captured_piece: "bP", in_check: true})
            shot("44-explore" + suffix)
        }
        // The opponent really plays 19... Nxe4: named, the board stays put.
        endpoint.reply(snapshot(undefined, {
            game_description: "Rated Correspondence", game_details: "Correspondence • 3 days/move",
            initial_clock_ms: null, correspondence_time_ms: 86400000 * 3,
            white_time_ms: 259200000, black_time_ms: 259200000, can_give_time: false}))
        settle()
        shot("44-explore-opponent-moved-dark")
    }

    // Resign armed into its confirm/cancel pair (README "Confirming a resignation").
    function test_35_resign_armed() {
        boot(false)
        var board = openLive(snapshot())
        board.showGameActions = true
        var resign = findChild(board, "resignAction")
        verify(resign && resign.visible)
        var primary = findChild(resign, "confirmActionPrimary")
        primary.clicked()
        tryVerify(function() { return resign.armed })
        shot("35-resign-armed")
    }

    // The opponent's newest chat line on the status line, until your next
    // move (gap 9 in docs/ui-gap-research.md).
    function test_37_chat_line() {
        boot(false)
        var board = openLive(snapshot())
        endpoint.reply({type: "ChatLine", game_id: "live1", username: "MagnusFan", text: "Good luck!"})
        compare(findChild(board, "chatLineText").text, "MagnusFan: Good luck!")
        shot("37-chat-line")
    }

    // The start presets in Actions, before your second move: "Hello" sent.
    function test_38_chat_start_presets() {
        boot(false)
        var board = openLive(snapshot(2))
        endpoint.reply({type: "ChatLine", game_id: "live1", username: "MagnusFan", text: "Hi, have fun!"})
        board.showGameActions = true
        var hello = findChild(board, "chatPreset:Hello")
        verify(hello && hello.visible)
        hello.clicked()
        endpoint.reply({type: "ChatSent", game_id: "live1", text: "Hello"})
        shot("38-chat-start-presets")
    }

    // The end presets in the status band beside the result: "Good game" sent.
    function test_39_chat_end_presets() {
        boot(false)
        var board = openLive(snapshot())
        endpoint.reply({type: "GameOver", game_id: "live1", result: "black", reason: "Time forfeit"})
        endpoint.reply({type: "RatingDiff", game_id: "live1", rating_diff: -7})
        var goodGame = findChild(board, "chatPreset:Good game")
        verify(goodGame && goodGame.visible)
        goodGame.clicked()
        endpoint.reply({type: "ChatSent", game_id: "live1", text: "Good game"})
        shot("39-chat-end-presets")
    }
}

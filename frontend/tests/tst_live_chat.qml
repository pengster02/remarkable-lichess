import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Player chat in a live game (gap 9 in docs/ui-gap-research.md): the
// opponent's newest line on the status line until your next move, and
// lila's one-tap presets, each sent once per game. Never a keyboard, a
// history, spectator lines or any text but the presets.
TestCase {
    id: testCase
    name: "LiveChat"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
    readonly property string afterBb5: "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"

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
        app.openGame("chat")
        board = findChild(app, "screenLoader").item
    }

    // 1. e4 e5, White (you) to move: one move made, so the start presets show.
    function snapshot(extra) {
        var state = {
            type: "BoardState", game_id: "chat", fen: afterE5, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
            legal_moves: [{from: "g1", to: "f3", promotion: null}],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"],
            last_move: ["e7", "e5"], game_description: "Rated Rapid 5+3", game_stream_connected: true,
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810}
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function open(extra) {
        endpoint.reply(snapshot(extra))
        verify(waitForRendering(board))
    }

    // A one-move advance, as the game stream sends it.
    function advance(fen, turn, san, from, to) {
        endpoint.reply(snapshot({fen: fen, turn: turn, appended_move: san, last_move: [from, to],
                                 position_history: undefined, move_history: undefined}))
    }

    function rectIn(item, ancestor) {
        var p = item.mapToItem(ancestor, 0, 0)
        return {x: p.x, y: p.y, w: item.width, h: item.height}
    }

    function boardGeometry() {
        return [rectIn(findChild(board, "boardSquare-a8"), board), rectIn(findChild(board, "boardSquare-h1"), board),
                rectIn(findChild(board, "boardToolbar"), board), rectIn(findChild(board, "bottomPlayerBar"), board)]
    }

    function sentChat() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "SendChat" })
    }

    // A preset button in Actions (the default) or in the result's band.
    function preset(text, place) {
        return findChild(findChild(board, place || "actionsChatPresets"), "chatPreset:" + text)
    }

    function chatLine(text, extra) {
        var msg = {type: "ChatLine", game_id: "chat", username: "Rival", text: text}
        if (extra) for (var key in extra) msg[key] = extra[key]
        endpoint.reply(msg)
    }

    // The line sits on the status line, right of the status, one plain
    // 30 px line in full ink, and repaints only its own slot.
    function test_opponentLineSitsOnTheStatusLine() {
        open()
        var geometry = boardGeometry()
        var top = findChild(board, "topPlayerBar")
        var status = findChild(top, "playerStatusText")
        var line = findChild(board, "chatLineText")
        compare(line.text, "")

        chatLine("Good luck!")
        verify(waitForRendering(line))
        compare(line.text, "Rival: Good luck!")
        verify(line.visible && line.width >= line.implicitWidth)
        verify(!line.truncated)
        compare(line.textFormat, Text.PlainText)
        compare(line.elide, Text.ElideRight)
        compare(line.lineCount, 1)
        verify(line.font.pixelSize >= theme.fontSmall)
        compare(line.color, theme.text)
        // Beside the whole status, inside the status line, and the board stays put.
        compare(status.text, "Your move")
        verify(!status.truncated)
        var band = rectIn(findChild(top, "playerStatusLine"), board)
        var shown = rectIn(line, board)
        verify(shown.x >= rectIn(status, board).x + status.width)
        verify(shown.y >= band.y && shown.y + shown.h <= band.y + band.h)
        verify(shown.x + shown.w <= band.x + band.w)
        compare(boardGeometry(), geometry)
        var area = findChild(board, "chatLineRefreshArea")
        compare(area.displayMethod, EinkRefreshArea.UI)
        compare(rectIn(area, board), shown)
    }

    // A line of one character ("?", "k") is a line like any other.
    function test_aOneCharacterLineShows() {
        open()
        chatLine("?")
        compare(findChild(board, "chatLineText").text, "Rival: ?")
    }

    // Untrusted text stays text: markup is not rendered, and a long line
    // elides on one line instead of growing or pushing the status aside.
    function test_untrustedLineIsPlainAndElided() {
        open()
        var line = findChild(board, "chatLineText")
        var status = findChild(findChild(board, "topPlayerBar"), "playerStatusText")
        chatLine("<b>bold</b> <a href=\"https://example.org\">link</a> " + "very long words ".repeat(12))
        verify(waitForRendering(line))
        verify(line.text.indexOf("Rival: <b>bold</b> <a href=") === 0)
        compare(line.textFormat, Text.PlainText)
        verify(line.truncated)
        compare(line.lineCount, 1)
        compare(status.text, "Your move")
        verify(!status.truncated)
        var band = rectIn(findChild(findChild(board, "topPlayerBar"), "playerStatusLine"), board)
        var shown = rectIn(line, board)
        verify(shown.x + shown.w <= band.x + band.w && shown.h <= band.h)
    }

    // "Until the next move": the line outlasts the opponent's move and goes
    // when yours lands; a newer line replaces it.
    function test_lineStaysUntilYourNextMove() {
        open()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck!")
        compare(line.text, "Rival: Good luck!")
        // A clock-only update changes nothing.
        endpoint.reply(snapshot({white_time_ms: 290000}))
        compare(line.text, "Rival: Good luck!")
        advance(afterNf3, "black", "Nf3", "g1", "f3")
        compare(board.liveFen, afterNf3)
        compare(line.text, "")

        chatLine("Nice opening")
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(board.liveFen, afterNc6)
        compare(line.text, "Rival: Nice opening")
        chatLine("Thanks for the game so far")
        compare(line.text, "Rival: Thanks for the game so far")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // An accepted takeback is no move of yours. A line the opponent sent
    // with their proposal waits behind its Accept and Decline, and shows
    // once the board goes back, one ply or two, until your move lands
    // (round 275).
    function test_lineOutlastsAnAcceptedTakeback() {
        open({takeback_offered_by_opponent: true})
        var line = findChild(board, "chatLineText")
        var answer = findChild(board, "offerResponse")
        chatLine("Good luck")
        compare(line.text, "Rival: Good luck")
        verify(answer.visible)
        verify(!line.visible)
        // Accepted on your turn: Lichess goes back over the opponent's e5.
        endpoint.reply(snapshot({fen: afterE4, turn: "black", legal_moves: [], last_move: ["e2", "e4"],
                                 position_history: [start, afterE4], move_history: ["e4"]}))
        compare(board.liveFen, afterE4)
        verify(!answer.visible)
        compare(line.text, "Rival: Good luck")
        verify(line.visible)
        verify(waitForRendering(line))
        verify(!line.truncated)
        // The opponent plays again, and the line goes when your move lands.
        open()
        compare(line.text, "Rival: Good luck")
        advance(afterNf3, "black", "Nf3", "g1", "f3")
        compare(line.text, "")

        // Accepted on their turn: back over your move too, two plies, and
        // it is their turn again.
        chatLine("Sorry, wrong square")
        endpoint.reply(snapshot({fen: afterNf3, turn: "black", legal_moves: [], last_move: ["g1", "f3"],
                                 position_history: [start, afterE4, afterE5, afterNf3],
                                 move_history: ["e4", "e5", "Nf3"], takeback_offered_by_opponent: true}))
        verify(answer.visible)
        endpoint.reply(snapshot({fen: afterE4, turn: "black", legal_moves: [], last_move: ["e2", "e4"],
                                 position_history: [start, afterE4], move_history: ["e4"]}))
        compare(board.liveFen, afterE4)
        verify(!answer.visible)
        compare(line.text, "Rival: Sorry, wrong square")
        verify(line.visible)
    }

    // Back to the start: with Black you accept White's takeback of 1. e4
    // e5, proposed on their turn, and the board is at its first position.
    function test_lineOutlastsATakebackToTheStart() {
        open({your_color: "black", turn: "white", legal_moves: [], takeback_offered_by_opponent: true})
        var line = findChild(board, "chatLineText")
        chatLine("Sorry, misclick")
        compare(line.text, "Rival: Sorry, misclick")
        endpoint.reply(snapshot({your_color: "black", fen: start, turn: "white", legal_moves: [], last_move: null,
                                 position_history: [start], move_history: []}))
        compare(board.liveFen, start)
        verify(!findChild(board, "offerResponse").visible)
        compare(line.text, "Rival: Sorry, misclick")
        verify(line.visible)
        // White plays again, and the line goes when your reply lands.
        endpoint.reply(snapshot({your_color: "black", fen: afterE4, turn: "black", legal_moves: [],
                                 last_move: ["e2", "e4"], position_history: [start, afterE4], move_history: ["e4"]}))
        compare(line.text, "Rival: Sorry, misclick")
        endpoint.reply(snapshot({your_color: "black", turn: "white", legal_moves: []}))
        compare(board.liveFen, afterE5)
        compare(line.text, "")
    }

    // A takeback whose proposal the board never showed, answered on
    // another device or lost in a reconnect, is no move of yours either:
    // the line in view as it lands stays (round 282).
    function test_lineOutlastsATakebackNoOfferShowedFor() {
        open()
        var line = findChild(board, "chatLineText")
        chatLine("Oops")
        compare(line.text, "Rival: Oops")
        verify(line.visible)
        verify(line.width > 0)
        // Accepted elsewhere: Lichess goes back over the opponent's e5.
        endpoint.reply(snapshot({fen: afterE4, turn: "black", legal_moves: [], last_move: ["e2", "e4"],
                                 position_history: [start, afterE4], move_history: ["e4"]}))
        compare(board.liveFen, afterE4)
        compare(line.text, "Rival: Oops")
        verify(line.visible)
        // The opponent plays again, and the line goes when your move lands.
        open()
        compare(line.text, "Rival: Oops")
        advance(afterNf3, "black", "Nf3", "g1", "f3")
        compare(line.text, "")
    }

    // A line the opponent sends with an offer sits behind its Accept and
    // Decline. Your move made without answering ends the offer, not the
    // line, which then shows until your next move lands (round 276).
    function test_lineOutlastsAnOfferItCameWith_data() {
        return [{tag: "draw", offer: {draw_offered_by_opponent: true}},
                {tag: "takeback", offer: {takeback_offered_by_opponent: true}}]
    }

    function test_lineOutlastsAnOfferItCameWith(data) {
        open(data.offer)
        var line = findChild(board, "chatLineText")
        var answer = findChild(board, "offerResponse")
        chatLine("Shall we?")
        compare(line.text, "Rival: Shall we?")
        verify(answer.visible)
        verify(!line.visible)
        // You play on; your move declines the offer, and the line shows.
        advance(afterNf3, "black", "Nf3", "g1", "f3")
        compare(board.liveFen, afterNf3)
        verify(!answer.visible)
        compare(line.text, "Rival: Shall we?")
        verify(line.visible)
        verify(waitForRendering(line))
        verify(!line.truncated)
        // It outlasts the opponent's move and goes when yours lands.
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Shall we?")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // A status too long beside the line leaves it no room. Your move made
    // while it was hidden takes the notice away, not the line (round 276).
    function test_lineOutlastsANoticeThatHidIt() {
        open()
        var line = findChild(board, "chatLineText")
        endpoint.reply({type: "ErrorMsg", message: "Lichess could not take that move just now. Try it again shortly."})
        chatLine("Good luck")
        compare(line.text, "Rival: Good luck")
        verify(waitForRendering(board))
        compare(line.width, 0)
        advance(afterNf3, "black", "Nf3", "g1", "f3")
        compare(line.text, "Rival: Good luck")
        verify(line.visible && line.width >= line.implicitWidth)
        verify(waitForRendering(line))
        verify(!line.truncated)
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Good luck")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // Nf3 played here (confirmed where the settings ask), and the MakeMove
    // it sent.
    function sendNf3() {
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        if (board.pendingMoveConfirmation !== null) board.confirmPendingMove()
        var moves = endpoint.sentMessages.filter(function(message) { return message.type === "MakeMove" })
        compare(moves.length, 1)
        return moves[0]
    }

    // Lichess's board for that move, as the backend sends it.
    function landNf3(move, extra) {
        var state = {fen: afterNf3, turn: "black", appended_move: "Nf3", last_move: ["g1", "f3"],
                     position_history: undefined, move_history: undefined,
                     resolved_move_request_id: move.request_id}
        if (extra) for (var key in extra) state[key] = extra[key]
        endpoint.reply(snapshot(state))
    }

    // A line in view as you send a move from here goes with its board.
    function test_lineGoesWithTheMoveYouSendHere() {
        open()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck")
        verify(line.visible && line.width > 0)
        landNf3(sendNf3())
        compare(line.text, "")
    }

    // Sending a move from here takes a notice away at once, so a line it
    // hid shows while the move travels. You had not seen it when you
    // moved: the move's board leaves it, and your next move takes it.
    function test_lineOutlastsANoticeThatHidItWhenYouMoveHere() {
        open()
        var line = findChild(board, "chatLineText")
        endpoint.reply({type: "ErrorMsg", message: "Lichess could not take that move just now. Try it again shortly."})
        chatLine("Good luck")
        verify(waitForRendering(board))
        compare(line.width, 0)
        var move = sendNf3()
        verify(line.visible && line.width > 0)
        landNf3(move)
        compare(line.text, "Rival: Good luck")
        verify(line.visible && line.width >= line.implicitWidth)
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Good luck")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // A line that comes while your move travels was not there when you
    // moved: the move's board leaves it, and your next move takes it.
    function test_lineThatCameWhileYourMoveTravelledOutlastsIt() {
        open()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck")
        var move = sendNf3()
        chatLine("Nice opening")
        landNf3(move)
        compare(line.text, "Rival: Nice opening")
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Nice opening")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // A reconnection hides an offer's Accept and Decline, and the line they
    // covered shows. Seen as you moved, it goes with the move's board, even
    // one that reconnects: the board before it still holds the offer.
    function test_lineSeenWhileReconnectingGoesWithYourMove() {
        open({draw_offered_by_opponent: true})
        var line = findChild(board, "chatLineText")
        chatLine("Draw?")
        verify(waitForRendering(board))
        verify(!(line.visible && line.width > 0))
        endpoint.reply(snapshot({draw_offered_by_opponent: true, game_stream_connected: false}))
        verify(line.visible && line.width > 0)
        landNf3(sendNf3(), {game_stream_connected: true})
        compare(line.text, "")
    }

    // 1. e4 with Black to move, and Nf3 queued as a premove.
    function openWithNf3Premoved(extra) {
        var state = {fen: afterE4, turn: "black", last_move: ["e2", "e4"], legal_moves: [],
                     position_history: [start, afterE4], move_history: ["e4"]}
        if (extra) for (var key in extra) state[key] = extra[key]
        endpoint.reply(snapshot(state))
        verify(waitForRendering(board))
        board.premovesEnabled = true
        board.onBoardGesture("g1", "f3")
        compare(board.pendingPremove.to, "f3")
    }

    // Black's e5, which sets the premove off, and the MakeMove it sent.
    function replyE5(extra) {
        var state = {fen: afterE5, turn: "white", appended_move: "e5", last_move: ["e7", "e5"],
                     position_history: undefined, move_history: undefined}
        if (extra) for (var key in extra) state[key] = extra[key]
        endpoint.reply(snapshot(state))
        var moves = endpoint.sentMessages.filter(function(message) { return message.type === "MakeMove" })
        compare(moves.length, 1)
        return moves[0]
    }

    // A premove goes as the opponent's board comes, before it is drawn: an
    // offer that board brings hid a line you could see only after the
    // premove went, so the premove's board takes the line.
    function test_aPremoveTakesALineSeenBeforeTheirMoveBroughtAnOffer() {
        openWithNf3Premoved()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck")
        verify(waitForRendering(board))
        verify(line.visible && line.width > 0)
        var move = replyE5({draw_offered_by_opponent: true})
        verify(!(line.visible && line.width > 0))
        landNf3(move)
        compare(line.text, "")
    }

    // And a line an offer hid until that board, which shows it (here by
    // reconnecting, which sets the offer aside), had not been seen as the
    // premove went: its board leaves the line, and your next move takes it.
    function test_aPremoveLeavesALineTheirMoveUncovered() {
        openWithNf3Premoved({draw_offered_by_opponent: true})
        var line = findChild(board, "chatLineText")
        chatLine("Draw?")
        verify(waitForRendering(board))
        verify(!(line.visible && line.width > 0))
        var move = replyE5({draw_offered_by_opponent: true, game_stream_connected: false})
        verify(line.visible && line.width > 0)
        landNf3(move, {game_stream_connected: true})
        compare(line.text, "Rival: Draw?")
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Draw?")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // Moves and Game actions cover the whole board screen, the status band
    // with it. A line that came while one was open was not seen, and a
    // premove that goes meanwhile leaves it for when the band shows
    // (round 285).
    function test_aPremoveLeavesALineAnOverlayCovered_data() {
        return [{tag: "moves", flag: "showMoves"},
                {tag: "game actions", flag: "showGameActions"}]
    }

    function test_aPremoveLeavesALineAnOverlayCovered(data) {
        openWithNf3Premoved()
        var line = findChild(board, "chatLineText")
        board[data.flag] = true
        chatLine("Good luck")
        compare(line.text, "Rival: Good luck")
        landNf3(replyE5())
        compare(board.pendingPremove, null)
        compare(line.text, "Rival: Good luck")
        board[data.flag] = false
        verify(line.visible)
        verify(line.width > 0)
        // Your next move after it showed takes it.
        advance(afterNc6, "white", "Nc6", "b8", "c6")
        compare(line.text, "Rival: Good luck")
        advance(afterBb5, "black", "Bb5", "f1", "b5")
        compare(line.text, "")
    }

    // A line in view as Moves or Game actions opened was seen: a premove
    // that goes behind them takes it, as it would with the band in view
    // (round 285).
    function test_aPremoveTakesALineSeenBeforeAnOverlayOpened_data() {
        return [{tag: "moves", flag: "showMoves"},
                {tag: "game actions", flag: "showGameActions"}]
    }

    function test_aPremoveTakesALineSeenBeforeAnOverlayOpened(data) {
        openWithNf3Premoved()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck")
        verify(line.visible && line.width > 0)
        board[data.flag] = true
        landNf3(replyE5())
        compare(line.text, "")
    }

    // A line that replaced the one in view while Moves or Game actions
    // were open was not seen, and outlasts a premove that goes behind them.
    function test_aPremoveLeavesALineThatReplacedASeenOneBehindAnOverlay_data() {
        return [{tag: "moves", flag: "showMoves"},
                {tag: "game actions", flag: "showGameActions"}]
    }

    function test_aPremoveLeavesALineThatReplacedASeenOneBehindAnOverlay(data) {
        openWithNf3Premoved()
        var line = findChild(board, "chatLineText")
        chatLine("Good luck")
        verify(line.visible && line.width > 0)
        board[data.flag] = true
        chatLine("Have fun")
        landNf3(replyE5())
        compare(line.text, "Rival: Have fun")
        board[data.flag] = false
        verify(line.visible && line.width > 0)
    }

    // Only the open game's chat reaches the board; another game starts clean.
    function test_otherGamesChatIsIgnored() {
        open()
        var line = findChild(board, "chatLineText")
        chatLine("wrong board", {game_id: "other"})
        compare(line.text, "")
        // The board drops it too, not only the app's router: a board can
        // still be on its game while the app has moved on to the next.
        board.handleMessage({type: "ChatLine", game_id: "other", username: "Rival", text: "wrong board"})
        compare(line.text, "")
        chatLine("Hello")
        compare(line.text, "Rival: Hello")
        board.showGameActions = true
        preset("Hello").clicked()
        compare(sentChat().length, 1)

        endpoint.reply({type: "ChatSent", game_id: "other", text: "Good luck"})
        verify(preset("Good luck").enabled)
        // The board moves on to another game: no line, no sent presets.
        app.openGame("next")
        board = findChild(app, "screenLoader").item
        endpoint.reply(snapshot({game_id: "next"}))
        compare(findChild(board, "chatLineText").text, "")
        board.showGameActions = true
        verify(preset("Hello").enabled)
    }

    // Each visit is a new board (Next game, Back then Resume), but a preset
    // goes once per game: back in the first game it still shows as sent.
    function test_aPresetStaysSentAfterVisitingAnotherGame() {
        open()
        board.showGameActions = true
        preset("Hello").clicked()
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        compare(preset("Hello").icon.name, "check")

        app.openGame("next")
        board = findChild(app, "screenLoader").item
        endpoint.reply(snapshot({game_id: "next"}))
        board.showGameActions = true
        verify(preset("Hello").enabled)
        preset("Hello").clicked()
        endpoint.reply({type: "ChatSent", game_id: "next", text: "Hello"})

        app.openGame("chat")
        board = findChild(app, "screenLoader").item
        endpoint.reply(snapshot())
        board.showGameActions = true
        var hello = preset("Hello")
        verify(!hello.enabled)
        compare(hello.icon.name, "check")
        verify(preset("Good luck").enabled)
        var count = sentChat().length
        hello.clicked()
        compare(sentChat().length, count)
    }

    // Lichess's answer can land after the player moved on: the game still
    // keeps the preset, so its next board shows it sent.
    function test_aPresetAnsweredAfterLeavingTheGameStaysSent() {
        open()
        board.showGameActions = true
        preset("Hello").clicked()
        app.openGame("next")
        board = findChild(app, "screenLoader").item
        endpoint.reply(snapshot({game_id: "next"}))
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        compare(app.chatMemory.sentIn("chat"), ["Hello"])
        board.showGameActions = true
        verify(preset("Hello").enabled)

        app.openGame("chat")
        board = findChild(app, "screenLoader").item
        endpoint.reply(snapshot())
        board.showGameActions = true
        verify(!preset("Hello").enabled)
        compare(preset("Hello").icon.name, "check")
    }

    // Lichess echoes the player's own lines on the game stream, so a preset
    // sent from the website, or one whose answer was lost, comes as a
    // ChatSent with no SendChat before it. It is kept once, a late failure
    // leaves it sent, and pressing it sends nothing.
    function test_aPresetSentElsewhereShowsSent() {
        open()
        board.showGameActions = true
        var count = sentChat().length
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        compare(app.chatMemory.sentIn("chat"), ["Hello"])
        verify(!preset("Hello").enabled)
        compare(preset("Hello").icon.name, "check")
        verify(preset("Good luck").enabled)

        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: "late"})
        compare(preset("Hello").icon.name, "check")
        preset("Hello").clicked()
        compare(sentChat().length, count)
    }

    // A send whose answer was lost fails at once, and Lichess's echo of the
    // line comes a moment later as ChatSent: the preset shows sent, and its
    // "Not sent" goes with it, in Actions and in the result's band. Another
    // preset's failure stays, since that one did not go.
    function test_aLostPresetTheStreamShowsIsNoFailure() {
        open()
        board.showGameActions = true
        var caption = findChild(board, "chatPresetCaption")
        var lost = "The connection to Lichess failed. Try again."
        preset("Hello").clicked()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: lost})
        compare(caption.text, "Not sent · " + lost)
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        compare(preset("Hello").icon.name, "check")
        compare(caption.text, "Say to Rival")
        verify(Qt.colorEqual(caption.color, theme.textMuted))

        preset("Good luck").clicked()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good luck", message: lost})
        preset("Have fun!").clicked()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Have fun!", message: "Lichess is limiting requests."})
        // Good luck's echo: Have fun!'s failure is the one shown, and stays.
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Good luck"})
        compare(preset("Good luck").icon.name, "check")
        compare(caption.text, "Not sent · Lichess is limiting requests.")
        verify(preset("Have fun!").enabled)

        board.showGameActions = false
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        var goodGame = preset("Good game", "resultChatPresets")
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good game", message: lost})
        var label = findChild(board, "resultChatLabel")
        compare(label.text, "Not sent")
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Good game"})
        compare(label.text, "Say")
        verify(!goodGame.enabled)
    }

    // Every reason a preset can fail with reads in full under "Not sent ·"
    // (the backend's admit_chat refusals and user_facing_reason texts), in
    // two lines at most; the caption is one line otherwise.
    function test_everyChatFailureReadsInFull_data() {
        return [
            "Couldn't reach Lichess. Check the connection.", "Lichess couldn't find it.",
            "Lichess denied this request.", "Lichess didn't answer in time. Try again.",
            "Lichess is having trouble. Try again shortly.",
            "Lichess is limiting requests. Wait before trying again.",
            "Lichess refused this request (HTTP 503).",
            "Lichess sent a reply this app couldn't read. Try again shortly.",
            "Not your turn, or game already over", "The connection to Lichess failed. Try again.",
            "Only the preset messages can be sent.", "Not connected to Lichess",
            "This game is no longer open.", "Lichess has no player chat in this game."
        ].map(function(message) { return {tag: message, message: message} })
    }

    function test_everyChatFailureReadsInFull(data) {
        open({opponent_player: {id: "abcdefghijklmnopqrstuvwxyz1234", name: "Abcdefghijklmnopqrstuvwxyz1234",
                                rating: 1810}})
        board.showGameActions = true
        var caption = findChild(board, "chatPresetCaption")
        verify(!caption.truncated, caption.text)
        compare(caption.lineCount, 1)
        preset("Hello").clicked()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: data.message})
        compare(caption.text, "Not sent · " + data.message)
        verify(!caption.truncated, caption.text)
        verify(caption.lineCount <= 2, caption.text)
    }

    // The backend holds chat for the wait a 429 (or a 503 naming one) asks
    // for, as it holds moves and game actions. Every preset waits with it,
    // on this board and the next, while moves and game actions go on; the
    // reason goes when the wait runs.
    function test_aChatWaitHoldsEveryPresetUntilItRuns_data() {
        return [
            {tag: "rate limit", message: "Lichess is limiting chat. Wait before trying again.",
             paused: "Chat paused · Lichess is limiting chat. Try again shortly."},
            {tag: "maintenance", wait_reason: "unavailable",
             message: "Lichess chat is temporarily unavailable. Wait before trying again.",
             paused: "Chat paused · Lichess chat is temporarily unavailable. Try again shortly."}
        ]
    }

    function test_aChatWaitHoldsEveryPresetUntilItRuns(data) {
        open({can_offer_draw: true})
        board.showGameActions = true
        var caption = findChild(board, "chatPresetCaption")
        preset("Hello").clicked()
        var waitMs = 5000000000
        var before = Date.now()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: data.message,
                        retry_after_ms: waitMs, wait_reason: data.wait_reason})
        var cooldown = findChild(app, "chatCooldown")
        verify(cooldown && cooldown.running)
        verify(cooldown.retryAt >= before + waitMs)
        compare(caption.text, "Not sent · " + data.message)
        verify(!caption.truncated && caption.lineCount <= 2, caption.text)
        for (var text of ["Hello", "Good luck", "Have fun!", "You too!"])
            verify(!preset(text).enabled, text)
        var sent = endpoint.sentMessages.length
        compare(findChild(board, "gameChat").send("Good luck"), false)
        compare(endpoint.sentMessages.length, sent)
        // Only chat waits.
        verify(findChild(board, "drawOfferAction").enabled)
        board.showGameActions = false
        board.onBoardGesture("g1", "f3")
        compare(endpoint.sentMessages[sent].type, "MakeMove")

        // The reason the wait named goes with it. (Actions was closed: its
        // page is made again.)
        board.showGameActions = true
        caption = findChild(board, "chatPresetCaption")
        compare(caption.text, "Not sent · " + data.message)
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        compare(caption.text, "Say to Rival")
        for (text of ["Hello", "Good luck", "Have fun!", "You too!"])
            verify(preset(text).enabled, text)

        // The next board waits too, saying why with no preset of its own failed.
        preset("Good luck").clicked()
        compare(sentChat()[sentChat().length - 1].text, "Good luck")
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good luck", message: data.message,
                        retry_after_ms: waitMs, wait_reason: data.wait_reason})
        app.navigateTo("HomeScreen.qml")
        app.openGame("chat")
        board = findChild(app, "screenLoader").item
        open()
        board.showGameActions = true
        caption = findChild(board, "chatPresetCaption")
        compare(caption.text, data.paused)
        verify(!caption.truncated && caption.lineCount <= 2, caption.text)
        verify(Qt.colorEqual(caption.color, theme.textMuted))
        sent = sentChat().length
        preset("Hello").clicked()
        compare(sentChat().length, sent)
        verify(!preset("Hello").enabled)
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        compare(caption.text, "Say to Rival")
        verify(preset("Hello").enabled)
        preset("Hello").clicked()
        compare(sentChat()[sentChat().length - 1].text, "Hello")
    }

    // A failure of its own outlasts a wait that came after it.
    function test_aChatWaitEndingLeavesAnotherFailure() {
        open()
        board.showGameActions = true
        var caption = findChild(board, "chatPresetCaption")
        var lost = "The connection to Lichess failed. Try again."
        preset("Hello").clicked()
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: lost})
        // Another game's limit holds this board's chat too: the wait is the account's.
        endpoint.reply({type: "ChatFailed", game_id: "other", text: "Hello",
                        message: "Lichess is limiting chat. Wait before trying again.", retry_after_ms: 2000})
        var cooldown = findChild(app, "chatCooldown")
        verify(cooldown.running)
        verify(!preset("Hello").enabled)
        compare(caption.text, "Not sent · " + lost)
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        compare(caption.text, "Not sent · " + lost)
        verify(preset("Hello").enabled)
    }

    // The result's band has no room for the reason: its label says the
    // presets wait, and Actions' caption says why.
    function test_aChatWaitPausesTheEndPresets() {
        open()
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        endpoint.reply({type: "ChatFailed", game_id: "other", text: "Hello",
                        message: "Lichess is limiting chat. Wait before trying again.", retry_after_ms: 2000})
        var label = findChild(board, "resultChatLabel")
        compare(label.text, "Paused")
        verify(Qt.colorEqual(label.color, theme.textMuted))
        for (var text of ["Good game", "Well played", "Thank you"]) {
            var button = preset(text, "resultChatPresets")
            verify(!button.enabled, text)
            verify(!button.contentItem.truncated, text)
        }
        verify(label.x + label.width <= preset("Good game", "resultChatPresets").mapToItem(row, 0, 0).x)
        var cooldown = findChild(app, "chatCooldown")
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        compare(label.text, "Say")
        verify(preset("Good game", "resultChatPresets").enabled)
    }

    // A preset sent before signing out names nothing for the next account.
    function test_signingOutForgetsSentPresets() {
        open()
        board.showGameActions = true
        preset("Hello").clicked()
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        compare(app.chatMemory.sentIn("chat"), ["Hello"])
        app.requireAuthentication()
        compare(app.chatMemory.sentIn("chat"), [])
    }

    // Each account keeps its own sent presets, as the backend's log does
    // (backend/src/chat.rs): another account sees none of them, and back on
    // the first account, after a sign-out too, a preset it sent shows sent
    // rather than ready.
    function test_anAccountsSentPresetsComeBackWithIt() {
        open()
        board.showGameActions = true
        preset("Hello").clicked()
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        endpoint.reply({type: "TokenVerified", username: "Other"})
        compare(app.chatMemory.sentIn("chat"), [])
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Good luck"})
        compare(app.chatMemory.sentIn("chat"), ["Good luck"])
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(app.chatMemory.sentIn("chat"), ["Hello"])
        app.requireAuthentication()
        compare(app.chatMemory.sentIn("chat"), [])
        endpoint.reply({type: "TokenVerified", username: "Player"})
        compare(app.chatMemory.sentIn("chat"), ["Hello"])

        app.openGame("chat")
        board = findChild(app, "screenLoader").item
        open()
        board.showGameActions = true
        verify(!preset("Hello").enabled)
        compare(preset("Hello").icon.name, "check")
        verify(preset("Good luck").enabled)
    }

    // Start presets live in Actions, so the board and the move strip keep
    // their places; each sends its exact text once, then stays disabled.
    function test_startPresetsSendOncePerGame() {
        open()
        var strip = findChild(board, "recentMovesStrip")
        verify(strip.visible)
        var geometry = boardGeometry()
        board.showGameActions = true
        var section = findChild(board, "chatPresetSection")
        verify(section && section.visible)
        compare(findChild(board, "chatPresetCaption").text, "Say to Rival")
        var texts = ["Hello", "Good luck", "Have fun!", "You too!"]
        for (var text of texts) {
            var button = preset(text)
            verify(button && button.visible && button.enabled, text)
            verify(button.height >= theme.touchTarget && button.width >= theme.touchTarget, text)
            verify(!button.contentItem.truncated, text)
            verify(button.font.pixelSize >= theme.fontSmall, text)
        }
        verify(!preset("Good game"))
        verify(!findChild(board, "resultChatPresets").visible)
        verify(waitForRendering(findChild(board, "gameActionsLoader").item))
        // Two to a row, edge to edge across the section.
        var grid = findChild(board, "actionsChatPresets")
        for (var i = 0; i < texts.length; ++i) {
            var cell = preset(texts[i])
            var left = cell.mapToItem(grid, 0, 0)
            fuzzyCompare(left.x, i % 2 === 0 ? 0 : grid.width - cell.width, 0.5)
            fuzzyCompare(left.y, Math.floor(i / 2) * (cell.height + grid.spacing), 0.5)
        }
        var hello = preset("Hello")
        mouseClick(hello, hello.width / 2, hello.height / 2)
        compare(sentChat(), [{type: "SendChat", game_id: "chat", text: "Hello"}])
        verify(!hello.enabled)
        compare(hello.icon.name, "")
        // A second tap while it is on its way sends nothing.
        hello.clicked()
        compare(sentChat().length, 1)
        // The page stays open for the result.
        verify(board.showGameActions)
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Hello"})
        verify(!hello.enabled)
        compare(hello.icon.name, "check")
        hello.clicked()
        compare(sentChat().length, 1)

        // A failure frees the preset and says why.
        preset("Good luck").clicked()
        compare(sentChat().length, 2)
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good luck", message: "Not connected to Lichess"})
        verify(preset("Good luck").enabled)
        var caption = findChild(board, "chatPresetCaption")
        compare(caption.text, "Not sent · Not connected to Lichess")
        compare(caption.color, theme.errorText)
        // A late failure cannot undo a send Lichess took.
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Hello", message: "late"})
        verify(!hello.enabled)
        compare(hello.icon.name, "check")
        preset("Good luck").clicked()
        compare(sentChat().length, 3)
        compare(caption.text, "Say to Rival")

        board.showGameActions = false
        verify(strip.visible)
        compare(boardGeometry(), geometry)
    }

    // lila offers the start group early in the game: here, until your second
    // move, for either colour.
    // As lila's getPresetGroup: the start presets while fewer than five plies
    // have been played since the game's start, whichever side you play.
    function test_startPresetsLastFourPlies_data() {
        var game = [start, afterE4, afterE5, afterNf3, afterNc6, afterBb5]
        var gameSans = ["e4", "e5", "Nf3", "Nc6", "Bb5"]
        // From a position at move 20, kings walking.
        var kings = ["4k3/8/8/8/8/8/8/4K3 w - - 0 20", "4k3/8/8/8/8/8/4K3/8 b - - 1 20",
                     "8/4k3/8/8/8/8/4K3/8 w - - 2 21", "8/4k3/8/8/8/8/8/4K3 b - - 3 21",
                     "4k3/8/8/8/8/8/8/4K3 w - - 4 22", "4k3/8/8/8/8/8/4K3/8 b - - 5 22"]
        var kingSans = ["Ke2", "Ke7", "Ke1", "Ke8", "Ke2"]
        // From move 8, across move 10: the count goes by the move numbers,
        // whatever their digits.
        var eight = ["4k3/8/8/8/8/8/8/4K3 w - - 0 8", "4k3/8/8/8/8/8/4K3/8 b - - 1 8",
                     "8/4k3/8/8/8/8/4K3/8 w - - 2 9", "8/4k3/8/8/8/8/8/4K3 b - - 3 9",
                     "4k3/8/8/8/8/8/8/4K3 w - - 4 10", "4k3/8/8/8/8/8/4K3/8 b - - 5 10"]
        // From a position with Black to move at move 1.
        var blackFirst = ["4k3/8/8/8/8/8/8/4K3 b - - 0 1", "8/4k3/8/8/8/8/8/4K3 w - - 1 2",
                          "8/4k3/8/8/8/8/4K3/8 b - - 2 2", "4k3/8/8/8/8/8/4K3/8 w - - 3 3",
                          "4k3/8/8/8/8/8/8/4K3 b - - 4 3", "8/4k3/8/8/8/8/8/4K3 w - - 5 4"]
        var blackFirstSans = ["Ke7", "Ke2", "Ke8", "Ke1", "Ke7"]
        var rows = []
        var add = function(tag, positions, sans, plies, color) {
            var whiteToMove = positions[plies].split(" ")[1] === "w"
            rows.push({tag: tag, history: positions.slice(0, plies + 1), sans: sans.slice(0, plies),
                       turn: whiteToMove ? "white" : "black", color: color, shown: plies < 5})
        }
        add("white, before the first move", game, gameSans, 0, "white")
        add("black, before the first move", game, gameSans, 1, "black")
        add("white, two moves each", game, gameSans, 4, "white")
        add("black, two moves each", game, gameSans, 4, "black")
        add("white, the fifth ply played", game, gameSans, 5, "white")
        add("black, the fifth ply played", game, gameSans, 5, "black")
        add("from a position, four plies", kings, kingSans, 4, "white")
        add("from a position, five plies", kings, kingSans, 5, "black")
        add("from move 8, four plies", eight, kingSans, 4, "white")
        add("from move 8, five plies", eight, kingSans, 5, "black")
        add("Black first, four plies", blackFirst, blackFirstSans, 4, "black")
        add("Black first, five plies", blackFirst, blackFirstSans, 5, "white")
        return rows
    }

    function test_startPresetsLastFourPlies(data) {
        var last = data.history.length - 1
        open({fen: data.history[last], turn: data.turn, your_color: data.color, position_history: data.history,
              move_history: data.sans, last_move: null})
        compare(board.chatPresetGroup, data.shown ? "start" : "")
        board.showGameActions = true
        compare(findChild(board, "chatPresetSection").visible, data.shown)
    }

    // No one to talk to (an AI, or a seat the app could not verify): no presets.
    function test_noPresetsWithoutAHumanOpponentAndYourSeat_data() {
        return [
            {tag: "AI", extra: {opponent_player: {name: "Stockfish level 3"}}},
            {tag: "unverified seat", extra: {your_color_unverified: true}}
        ]
    }

    function test_noPresetsWithoutAHumanOpponentAndYourSeat(data) {
        open(data.extra)
        compare(board.chatPresetGroup, "")
        board.showGameActions = true
        verify(!findChild(board, "chatPresetSection").visible)
        endpoint.finishGame("chat", "white", "Checkmate")
        compare(board.chatPresetGroup, "")
        verify(!findChild(board, "resultChatPresets").visible)
        // Nor a line kept on the result card for what no one will say.
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null)
        verify(!findChild(result.item, "gameOverChatLine").visible)
    }

    // The end presets take the status band beside the result card: the card
    // keeps its two rows and the final position stays uncovered.
    function test_endPresetsSitInTheStatusBandBesideTheResult() {
        open()
        var geometry = boardGeometry()
        endpoint.finishGame("chat", "white", "Checkmate")
        compare(board.chatPresetGroup, "end")
        var row = findChild(board, "resultChatPresets")
        verify(row.visible)
        // Armed like the card: a tap aimed at the board as the result lands
        // sends nothing.
        var guard = findChild(row, "resultChatTapGuard")
        var goodGame = preset("Good game", "resultChatPresets")
        verify(!guard.armed)
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        compare(sentChat().length, 0)
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var top = findChild(board, "topPlayerBar")
        compare(rectIn(row, board), rectIn(findChild(top, "playerStatusLine"), board))
        verify(row.z > findChild(board, "boardResultDock").z)
        var a8 = rectIn(findChild(board, "boardSquare-a8"), board)
        verify(rectIn(row, board).y + row.height <= a8.y)
        compare(findChild(board, "resultChatLabel").text, "Say")
        for (var text of ["Good game", "Well played", "Thank you"]) {
            var button = preset(text, "resultChatPresets")
            verify(button && button.visible && button.enabled, text)
            var shown = rectIn(button, board)
            verify(button.height >= theme.touchTarget, text)
            verify(shown.y >= rectIn(row, board).y && shown.y + shown.h <= rectIn(row, board).y + row.height, text)
            verify(!button.contentItem.truncated, text)
            verify(button.contentItem.font.pixelSize >= theme.fontSmall, text)
        }
        verify(!preset("Hello", "resultChatPresets"))
        // The card is unchanged: still under the board, on one page.
        var h1 = findChild(board, "boardSquare-h1")
        verify(result.y >= h1.mapToItem(board, 0, h1.height).y)
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
        compare(boardGeometry(), geometry)

        tryVerify(function() { return guard.armed }, 3000)
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        compare(sentChat(), [{type: "SendChat", game_id: "chat", text: "Good game"}])
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Good game"})
        verify(!goodGame.enabled)
        compare(goodGame.icon.name, "check")
        verify(!goodGame.contentItem.truncated)

        // Show board hands the band back; Actions keeps the same presets.
        board.showGameOverDialog = false
        verify(!row.visible)
        board.showGameActions = true
        verify(findChild(board, "chatPresetSection").visible)
        verify(!preset("Good game").enabled)
        verify(preset("Well played").enabled)
    }

    // The end presets cover the status band while the result card shows,
    // so the opponent's line, said as the game ends or after it, reads on
    // the card: one plain elided line in full ink, uncovered, on one page,
    // on every canvas, with a notice on it too. Where the dock has room, the
    // card kept the line for it, so the card neither moves nor grows; a kept
    // line never moves the dock. Show board hands the line back to the
    // status band.
    function test_theOpponentsLineAtTheEndReadsOnTheResultCard_data() {
        var rows = []
        for (var size of [[954, 1696], [1404, 1872], [1620, 2160], [1696, 954], [1872, 1404], [2160, 1620]]) {
            for (var before of [true, false])
                rows.push({tag: size[0] + "x" + size[1] + (before ? " before" : " after"),
                           width: size[0], height: size[1], before: before})
            rows.push({tag: size[0] + "x" + size[1] + " after, with notices", width: size[0], height: size[1],
                       before: false, notices: true})
        }
        return rows
    }

    function test_theOpponentsLineAtTheEndReadsOnTheResultCard(data) {
        testCase.width = data.width
        testCase.height = data.height
        open()
        var geometry = boardGeometry()
        var status = findChild(board, "chatLineText")
        if (data.before) {
            chatLine("gg")
            compare(status.text, "Rival: gg")
        }
        endpoint.finishGame("chat", "black", "Resignation")
        if (data.notices) board.finalPositionUnavailable = true
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var shown = findChild(result.item, "gameOverChatLine")
        var cardTop = result.y
        var panel = findChild(result.item, "dialogPanel")
        var cardRect = rectIn(panel, board)
        var pages = findChild(result.item, "dialogPager").pageCount
        var kept = board.resultChatLineFits
        // A plain card has room for the line on every canvas: only notices
        // can take it.
        if (!data.notices) verify(kept, "a plain result card keeps room for the line")
        if (!data.before) {
            compare(shown.text, "")
            compare(shown.visible, kept)
            if (kept) verify(shown.height > 0, "the line is kept before anything is said")
            // The card docks where it would with no line kept.
            compare(cardTop, board.resultDockTopFor(result.item.heightWithoutChatLine))
            chatLine("gg")
            // Only a line said now changes the card; with nothing changed
            // since the wait above, a frame would come only by chance.
            verify(waitForRendering(result.item))
        }
        if (data.before || kept) {
            compare(rectIn(panel, board), cardRect)
        } else {
            cardTop = result.y
            cardRect = rectIn(panel, board)
        }
        compare(shown.text, "Rival: gg")
        verify(shown.visible && !shown.truncated)
        compare(shown.textFormat, Text.PlainText)
        compare(shown.lineCount, 1)
        compare(shown.elide, Text.ElideRight)
        verify(shown.font.pixelSize >= theme.fontSmall)
        verify(Qt.colorEqual(shown.color, theme.text))
        // Not twice: the status band's slot stays empty under the presets.
        compare(status.text, "")
        compare(result.y, cardTop)
        compare(findChild(result.item, "dialogPager").pageCount, pages)
        compare(pages, 1)
        var line = rectIn(shown, board)
        var card = rectIn(findChild(result.item, "dialogPanel"), board)
        verify(line.y >= card.y && line.y + line.h <= card.y + card.h)
        verify(line.x >= card.x && line.x + line.w <= card.x + card.w)
        var presets = findChild(board, "resultChatPresets")
        if (presets.visible) {
            var band = rectIn(presets, board)
            verify(line.y >= band.y + band.h || line.y + line.h <= band.y,
                   "line " + line.y + " under the presets " + band.y + "-" + (band.y + band.h))
        }
        compare(boardGeometry(), geometry)

        // A long line keeps to its one line, and the card stays put.
        chatLine("Thanks for the game, " + "that was a very close one ".repeat(6))
        verify(shown.truncated)
        compare(shown.lineCount, 1)
        compare(result.y, cardTop)
        compare(rectIn(panel, board), cardRect)

        board.finalPositionUnavailable = false
        board.showGameOverDialog = false
        compare(status.text, "Rival: Thanks for the game, " + "that was a very close one ".repeat(6))
        testCase.width = 954
        testCase.height = 1696
    }

    // A blank line kept for the opponent never moves the result card: not
    // up over the board under it, nor beside it onto the cards' place, which
    // would take the end presets' band, nor onto a second page where the
    // dock can move no further. A line that comes still reads there, and
    // where it moves the card, the card's buttons wait again before taking
    // taps, as a tap aimed before the move would land on another button.
    function test_aKeptChatLineNeverMovesTheResultDock_data() {
        return [{tag: "Move landscape, two notices", width: 1696, height: 954, finalPosition: true, refusal: true},
                {tag: "Move portrait, final position notice", width: 954, height: 1696, finalPosition: true,
                 refusal: false},
                {tag: "short landscape, rematch refusal", width: 1696, height: 620, finalPosition: false,
                 refusal: true}]
    }

    function test_aKeptChatLineNeverMovesTheResultDock(data) {
        testCase.width = data.width
        testCase.height = data.height
        open()
        endpoint.finishGame("chat", "black", "Resignation")
        board.finalPositionUnavailable = data.finalPosition
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        if (data.refusal) {
            board.showRematchRefusal("Lichess is limiting challenge responses. Try again shortly.", false, "")
            verify(waitForRendering(result.item))
        }
        compare(result.y, board.resultDockTopFor(result.item.heightWithoutChatLine))
        var pager = findChild(result.item, "dialogPager")
        compare(pager.pageCount, 1)
        var presets = findChild(board, "resultChatPresets")
        if (board.sideLayout) {
            if (data.height === 954) verify(presets.visible, "the end presets keep their band")
        } else {
            var square = rectIn(findChild(board, "boardSquare-h1"), board)
            verify(result.y >= square.y + square.h - 0.5,
                   "dock " + result.y + " over the board, which ends at " + (square.y + square.h))
        }
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        var cardTop = result.y
        chatLine("gg")
        verify(waitForRendering(result.item))
        var shown = findChild(result.item, "gameOverChatLine")
        verify(shown.visible && !shown.truncated)
        compare(shown.text, "Rival: gg")
        // Where no device's screen is as short, a line that comes may still
        // page the card, as any line did before one was kept for it.
        if (data.height !== 620) compare(pager.pageCount, 1)
        if (result.y !== cardTop) {
            verify(!board.resultActionsArmed, "the moved card took taps at once")
            tryVerify(function() { return board.resultActionsArmed }, 3000)
        }
        testCase.width = 954
        testCase.height = 1696
    }

    // A preset tapped in the band that Lichess refuses says so there, not
    // only on the Actions page the player never opened.
    function test_aFailedEndPresetSaysSoInTheBand() {
        open()
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        var goodGame = preset("Good game", "resultChatPresets")
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good game",
                        message: "Lichess is limiting requests. Wait before trying again."})
        var label = findChild(board, "resultChatLabel")
        compare(label.text, "Not sent")
        verify(Qt.colorEqual(label.color, theme.errorText))
        verify(goodGame.enabled)
        for (var text of ["Good game", "Well played", "Thank you"])
            verify(!preset(text, "resultChatPresets").contentItem.truncated, text)
        board.showGameOverDialog = false
        board.showGameActions = true
        compare(findChild(board, "chatPresetCaption").text,
                "Not sent · Lichess is limiting requests. Wait before trying again.")

        // Trying again clears it.
        board.showGameActions = false
        board.showGameOverDialog = true
        tryVerify(function() { return guard.armed }, 3000)
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        compare(label.text, "Say")
    }

    // An aborted game has no result to remark on.
    function test_abortedGameOffersNoEndPresets() {
        open({fen: start, turn: "white", position_history: [start], move_history: [], last_move: null})
        endpoint.finishGame("chat", "aborted", "Aborted")
        verify(board.gameOver)
        compare(board.chatPresetGroup, "")
        verify(!findChild(board, "resultChatPresets").visible)
    }

    // An abort told only by the final-position notice, the board's own
    // snapshot never coming, is still an abort: no end presets.
    function test_anAbortToldByTheFinalPositionNoticeOffersNoEndPresets() {
        open({fen: start, turn: "white", position_history: [start], move_history: [], last_move: null})
        endpoint.reply({type: "FinalPositionUnavailable", game_id: "chat", your_color: "white",
                        outcome: {result: "aborted", reason: "Aborted"}})
        verify(board.gameOver)
        compare(board.abortedGameId, "chat")
        compare(board.chatPresetGroup, "")
        verify(!findChild(board, "resultChatPresets").visible)
    }

    // The final-position notice outranks chat in the shared slot.
    function test_finalPositionNoticeOutranksTheLine() {
        open()
        chatLine("gg")
        var line = findChild(board, "chatLineText")
        compare(line.text, "Rival: gg")
        board.finalPositionUnavailable = true
        verify(findChild(board, "finalPositionNoticeText").text.length > 0)
        compare(line.text, "")
        board.finalPositionUnavailable = false
        compare(line.text, "Rival: gg")
    }

    // "Paused" or "Not sent" in place of "Say" was wider and moved the
    // presets beside it: Good game came under a finger on its way to Well
    // played (round 223). The label keeps its widest word's room.
    function test_theEndPresetsStayPutWhenTheirLabelChanges() {
        open()
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        var label = findChild(board, "resultChatLabel")
        var names = ["Good game", "Well played", "Thank you"]
        var places = names.map(function(text) { return rectIn(preset(text, "resultChatPresets"), row) })
        function stayPut(state) {
            for (var i = 0; i < names.length; i++) {
                var now = rectIn(preset(names[i], "resultChatPresets"), row)
                compare(now.x, places[i].x, names[i] + " moved as the label read " + state)
                compare(now.w, places[i].w, names[i] + " changed width as the label read " + state)
            }
            verify(label.x + label.width <= places[0].x)
        }
        compare(label.text, "Say")
        endpoint.reply({type: "ChatFailed", game_id: "other", text: "Hello",
                        message: "Lichess is limiting chat. Wait before trying again.", retry_after_ms: 2000})
        compare(label.text, "Paused")
        stayPut("Paused")
        var cooldown = findChild(app, "chatCooldown")
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        compare(label.text, "Say")
        stayPut("Say")
        var goodGame = preset("Good game", "resultChatPresets")
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good game",
                        message: "Lichess is limiting requests. Wait before trying again."})
        compare(label.text, "Not sent")
        stayPut("Not sent")
    }

    // A sent preset takes a check beside its words. Where its cell is too
    // narrow for both on one line (the band beside the board on landscape,
    // or here beside "Not sent") its words take two lines, inside the same
    // button, rather than lose their end (round 223).
    function test_sentEndPresetsKeepTheirWordsWhole() {
        open()
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        var goodGame = preset("Good game", "resultChatPresets")
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Well played"})
        endpoint.reply({type: "ChatSent", game_id: "chat", text: "Thank you"})
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good game",
                        message: "Lichess is limiting requests. Wait before trying again."})
        compare(findChild(board, "resultChatLabel").text, "Not sent")
        verify(waitForRendering(board))
        for (var text of ["Good game", "Well played", "Thank you"]) {
            var button = preset(text, "resultChatPresets")
            compare(button.icon.name, text === "Good game" ? "" : "check", text)
            verify(!button.contentItem.truncated, text + " lost its end")
            verify(button.contentItem.contentHeight <= button.contentItem.height + 0.5, text + " overflows its button")
            compare(button.height, theme.touchTarget, text)
        }
    }

    // The label is as wide as its widest word so the presets stay put
    // (round 223), and each word it reads shows within that room rather
    // than running under Good game.
    function test_theEndPresetsLabelShowsEachWordInItsRoom() {
        open()
        endpoint.finishGame("chat", "white", "Checkmate")
        var row = findChild(board, "resultChatPresets")
        var guard = findChild(row, "resultChatTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        var label = findChild(board, "resultChatLabel")
        var first = rectIn(preset("Good game", "resultChatPresets"), row)
        function inItsRoom(word) {
            compare(label.text, word)
            verify(label.contentWidth <= label.width + 0.5, word + " is " + label.contentWidth + " px in " + label.width)
            verify(label.x + label.contentWidth <= first.x, word + " runs under Good game")
        }
        inItsRoom("Say")
        endpoint.reply({type: "ChatFailed", game_id: "other", text: "Hello",
                        message: "Lichess is limiting chat. Wait before trying again.", retry_after_ms: 2000})
        inItsRoom("Paused")
        var cooldown = findChild(app, "chatCooldown")
        cooldown.retryAt = Date.now() + 50
        tryCompare(cooldown, "running", false)
        var goodGame = preset("Good game", "resultChatPresets")
        mouseClick(goodGame, goodGame.width / 2, goodGame.height / 2)
        endpoint.reply({type: "ChatFailed", game_id: "chat", text: "Good game",
                        message: "Lichess is limiting requests. Wait before trying again."})
        inItsRoom("Not sent")
    }
}

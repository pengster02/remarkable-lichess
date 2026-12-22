import QtQuick 2.5
import QtTest 1.2

// An answer from Lichess can move a dialog's rows while the reader's finger
// is on its way: the opponent's takeback or draw offer puts its answers at
// the top of Game actions, so a tap aimed at Offer takeback accepted their
// takeback and one aimed at Flip board declined it (round 217). Rows that
// moved, or came, without the reader's own tap take no finger or pen press
// for a moment (AppDialog.noteRowMoves); the reader's own changes, the rows
// that stayed and the mouse are left alone.
TestCase {
    id: host
    name: "DialogMovedRows"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    property var app
    property var endpoint
    property var board

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, host)
        verify(app)
        app.width = host.width
        app.height = host.height
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("selected")
        board = findChild(app, "screenLoader").item
    }

    function state(extra) {
        var snapshot = {
            type: "BoardState", game_id: "selected", fen: afterE5, your_color: "white", turn: "white",
            white_time_ms: 300000, black_time_ms: 300000, legal_moves: [], position_id: 42,
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"],
            can_offer_draw: true, can_offer_takeback: true
        }
        for (var key in extra) snapshot[key] = extra[key]
        return snapshot
    }

    function centre(item) { return item.mapToItem(host, item.width / 2, item.height / 2) }

    function fingerTap(at) {
        var touch = touchEvent(host)
        touch.press(0, host, at.x, at.y).commit()
        touch.release(0, host, at.x, at.y).commit()
        wait(20)
    }

    function control(name) {
        var item = findChild(board, name)
        verify(item && item.visible, name)
        return item
    }

    function sent(type) {
        return endpoint.sentMessages.filter(function(m) { return m.type === type })
    }

    function dialog() { return findChild(board, "gameActionsLoader").item }

    // Game actions opened by the reader's finger, drawn, and a moment later.
    function openActions() {
        endpoint.reply(state({}))
        verify(waitForRendering(board))
        wait(board.decisionArmDelay + 100)
        fingerTap(centre(findChild(board, "boardGameActionsButton")))
        verify(board.showGameActions)
        verify(waitForRendering(dialog()))
        wait(100)
        verify(!dialog().moveGuarded, "opening the dialog moves nothing under the reader")
    }

    // The reply is laid out and drawn before the finger comes down.
    function replyAndDraw(snapshot) {
        endpoint.reply(snapshot)
        wait(50)
    }

    function guardEnds() {
        tryVerify(function() { return !dialog().moveGuarded }, 3000)
    }

    function test_aTakebackRequestArrivingTakesNoFingerTapOnWhatMovedIntoPlace() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        var aimedAtFlip = centre(control("flipBoardButton"))
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        var accept = control("acceptTakebackButton")
        var decline = control("declineTakebackButton")
        verify(accept.contains(accept.mapFromItem(host, aimedAtOffer.x, aimedAtOffer.y)),
               "Accept takeback came to where Offer takeback stood")
        verify(decline.contains(decline.mapFromItem(host, aimedAtFlip.x, aimedAtFlip.y)),
               "Decline takeback came to where Flip board stood")
        fingerTap(aimedAtOffer)
        fingerTap(aimedAtFlip)
        compare(sent("TakebackAction").length, 0, "neither answer was taken")
        verify(board.showGameActions)
        verify(dialog().moveGuarded)
        guardEnds()
        fingerTap(centre(accept))
        compare(sent("TakebackAction").length, 1, "Accept takeback answers once the moment is over")
        verify(sent("TakebackAction")[0].accept)
    }

    function test_aDrawOfferArrivingTakesNoFingerTapOnWhatMovedIntoPlace() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        var aimedAtFlip = centre(control("flipBoardButton"))
        replyAndDraw(state({draw_offered_by_opponent: true}))
        verify(control("declineDrawButton").contains(
            control("declineDrawButton").mapFromItem(host, aimedAtOffer.x, aimedAtOffer.y)))
        fingerTap(aimedAtOffer)
        fingerTap(aimedAtFlip)
        compare(sent("DrawAction").length, 0, "the draw offer is not declined")
        compare(sent("TakebackAction").length, 0, "no takeback is offered")
        guardEnds()
        fingerTap(centre(control("declineDrawButton")))
        compare(sent("DrawAction").length, 1)
        verify(!sent("DrawAction")[0].accept)
    }

    // A row the answer left in place answers at once.
    function test_aRowThatStayedTakesTheTapAtOnce() {
        openActions()
        var offerDraw = findChild(control("drawOfferAction"), "confirmActionPrimary")
        var before = centre(offerDraw)
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        verify(dialog().moveGuarded)
        compare(centre(offerDraw).y, before.y, "Offer draw stays above the new answers")
        fingerTap(before)
        compare(offerDraw.text, "Confirm draw offer", "the tap arms Offer draw")
    }

    // Arming adds Cancel under the button: the reader's own change, so
    // Cancel and the confirming tap answer straight away (past the double-tap
    // time, which DoubleTapGuard keeps for a re-tap on the same button).
    function test_theReadersOwnArmingLeavesItsConfirmAnswering() {
        openActions()
        var offerDraw = findChild(control("drawOfferAction"), "confirmActionPrimary")
        fingerTap(centre(offerDraw))
        compare(offerDraw.text, "Confirm draw offer")
        wait(50)
        verify(!dialog().moveGuarded, "arming moved rows by the reader's own tap")
        var cancel = findChild(control("drawOfferAction"), "confirmActionCancel")
        verify(cancel.visible)
        fingerTap(centre(cancel))
        compare(offerDraw.text, "Offer draw", "Cancel answers at once")
        wait(600)
        fingerTap(centre(offerDraw))
        compare(offerDraw.text, "Confirm draw offer")
        wait(600)
        fingerTap(centre(offerDraw))
        compare(sent("DrawAction").length, 1, "the confirming tap answers within the moment")
    }

    // The tablet has no mouse; the tests' clicks land as before.
    function test_theMouseIsNotHeldBack() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        verify(dialog().moveGuarded)
        mouseClick(host, aimedAtOffer.x, aimedAtOffer.y)
        compare(sent("TakebackAction").length, 1)
    }

    // A press acts on its release, so rows an answer moves while the finger
    // is down are not the reader's doing: the next tap there is held back.
    function test_anAnswerArrivingWhileTheFingerIsDownStillGuardsTheNextTap() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(20)
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        touch.release(0, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(20)
        compare(sent("TakebackAction").length, 0, "the held press answers nothing")
        // Along Accept takeback, past the double-tap guard's reach of the
        // press, and well inside the moment.
        wait(300)
        var accept = control("acceptTakebackButton")
        var along = accept.mapToItem(host, accept.width * 0.2, accept.height / 2)
        verify(Math.abs(along.x - aimedAtOffer.x) > 150, "well away from the press")
        fingerTap(along)
        compare(sent("TakebackAction").length, 0, "the next tap does not accept the takeback")
        verify(dialog().moveGuarded, "rows moved under a held finger are guarded")
    }

    // A tap that changed nothing leaves no mark for the answer that follows.
    function test_aTapThatChangedNothingLeavesAnArrivingAnswerGuarded() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        fingerTap(centre(findChild(dialog(), "dialogTitle")))
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        fingerTap(aimedAtOffer)
        compare(sent("TakebackAction").length, 0, "the tap after it does not accept the takeback")
        verify(dialog().moveGuarded, "the answer's rows are guarded")
    }

    // The reader's own page turn moves every row: nothing is held back.
    function test_aPageTheReaderTurnsTakesTheNextTapAtOnce() {
        var snapshot = state({})
        var boards = [
            "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - ",
            "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - ",
            "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - "
        ]
        var notation = ["Nf3", "Nf6", "Ng1", "Ng8"]
        snapshot.position_history = [start]
        snapshot.move_history = []
        for (var ply = 1; ply <= 64; ply++) {
            snapshot.move_history.push(notation[(ply - 1) % 4])
            snapshot.position_history.push(boards[(ply - 1) % 4] + ply + " " + (1 + Math.floor(ply / 2)))
        }
        snapshot.fen = snapshot.position_history[64]
        endpoint.reply(snapshot)
        verify(waitForRendering(board))
        wait(board.decisionArmDelay + 100)
        fingerTap(centre(findChild(board, "boardMovesButton")))
        var moves = findChild(board, "moveHistoryLoader").item
        verify(moves)
        var pager = findChild(moves, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 && pager.currentPage === pager.pageCount })
        verify(waitForRendering(moves))
        wait(100)
        var back = findChild(moves, "pageUpButton")
        verify(back.enabled)
        fingerTap(centre(back))
        tryVerify(function() { return pager.currentPage === pager.pageCount - 1 })
        wait(50)
        verify(!moves.moveGuarded, "the reader turned the page")
        var rows = []
        function collect(item) {
            if (item.objectName === "liveMoveRow" && item.visible) {
                var y = item.mapToItem(pager, 0, 0).y
                if (y >= 0 && y + item.height <= pager.height) rows.push(item)
            }
            for (var i = 0; i < item.children.length; i++) collect(item.children[i])
        }
        collect(pager)
        verify(rows.length > 0)
        wait(400)
        fingerTap(centre(findChild(rows[0], "whiteMoveCell")))
        verify(!board.showMoves, "the move tapped on the turned page opens")
        verify(board.viewingHistory)
    }

    // The game's end closes Game actions; the result card has its own
    // guard (BoardScreen's TapGuard).
    function test_aNewDialogMovesNothing() {
        endpoint.reply(state({takeback_offered_by_opponent: true}))
        verify(waitForRendering(board))
        board.showGameActions = true
        verify(waitForRendering(dialog()))
        wait(50)
        verify(!dialog().moveGuarded)
        fingerTap(centre(control("acceptTakebackButton")))
        compare(sent("TakebackAction").length, 1)
    }

    // Round 218. A press can come before the frame that lays out an answer:
    // the opponent's second takeback request put Accept back where it had
    // stood, over Offer takeback, and a finger aimed at Offer takeback
    // accepted it.
    function test_anAnswerPressedBeforeItsFrameTakesNoFingerTap() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        guardEnds()
        replyAndDraw(state({}))
        guardEnds()
        wait(100)
        compare(centre(control("offerTakebackButton")).y, aimedAtOffer.y, "the withdrawal put Offer takeback back")
        endpoint.reply(state({takeback_offered_by_opponent: true}))
        var touch = touchEvent(host)
        touch.press(0, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(60)
        touch.release(0, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(20)
        compare(sent("TakebackAction").length, 0, "a press before the answer's frame took an answer")
        verify(board.showGameActions)
        verify(dialog().moveGuarded)
    }

    // A thumb resting on the card holds one finger: a second finger's press
    // on what moved is judged too.
    function test_aSecondFingerOnWhatMovedTakesNoTap() {
        openActions()
        var aimedAtOffer = centre(control("offerTakebackButton"))
        var rest = centre(findChild(dialog(), "dialogTitle"))
        var touch = touchEvent(host)
        touch.press(0, host, rest.x, rest.y).commit()
        wait(30)
        replyAndDraw(state({takeback_offered_by_opponent: true}))
        verify(dialog().moveGuarded)
        touch.stationary(0).press(1, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(30)
        touch.stationary(0).release(1, host, aimedAtOffer.x, aimedAtOffer.y).commit()
        wait(30)
        touch.release(0, host, rest.x, rest.y).commit()
        wait(30)
        compare(sent("TakebackAction").length, 0, "the second finger accepted the takeback")
        guardEnds()
        wait(400)
        fingerTap(centre(control("acceptTakebackButton")))
        compare(sent("TakebackAction").length, 1, "Accept takeback answers once the moment is over")
    }

    function finished() {
        return {
            type: "BoardState", game_id: "selected", fen: afterE5, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000, legal_moves: [],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"], last_move: ["e7", "e5"],
            rated: true, game_description: "Rated Blitz 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810},
            outcome: {result: "white", reason: "Resignation"}
        }
    }

    // The opponent's rematch puts Accept rematch between Review game and New
    // game on the result card: the row keeps its place, its buttons move
    // sideways, and a finger aimed at New game accepted the rematch.
    function test_theOpponentsRematchTakesNoFingerAimedAtNewGame() {
        endpoint.reply(finished())
        var loader = findChild(board, "gameOverLoader")
        tryVerify(function() { return loader.item !== null })
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        wait(200)
        verify(!loader.item.moveGuarded, "the card as it opened moves nothing")
        var newGame = findChild(loader.item, "gameOverNewGameButton")
        var rematch = findChild(loader.item, "rematchButton")
        verify(!rematch.visible)
        var aimed = newGame.mapToItem(host, newGame.width * 0.15, newGame.height / 2)
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "next1234", challenger: "Rival",
            limit_seconds: 300, increment_seconds: 3, time_control: "clock", rated: true,
            board_supported: true, rematch_of: "selected"}]})
        wait(50)
        verify(rematch.visible, "Accept rematch shows")
        verify(rematch.contains(rematch.mapFromItem(host, aimed.x, aimed.y)),
               "Accept rematch came under the finger aimed at New game")
        verify(board.resultActionsArmed, "the card's own guard is not held again")
        verify(loader.item.moveGuarded)
        fingerTap(aimed)
        compare(sent("AcceptChallenge").length, 0, "a finger aimed at New game accepted the rematch")
        tryVerify(function() { return !loader.item.moveGuarded }, 3000)
        wait(400)
        fingerTap(centre(rematch))
        compare(sent("AcceptChallenge").length, 1, "Accept rematch answers once the moment is over")
    }
}

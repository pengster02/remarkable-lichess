import QtQuick 2.5
import QtTest 1.2

TestCase {
    name: "BoardPrompts"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"

    property var endpoint
    property var board
    property var appRoot

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, this)
        verify(app)
        appRoot = app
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

    // A real tap at the item's centre, so anything stacked above it (a tap
    // guard, a page cover) gets the event first. The first tap waits for the
    // item's frame; tapAgain() re-taps an item whose frame is already out.
    function clickItem(item) {
        verify(item && item.visible && waitForRendering(item))
        tapAgain(item)
    }

    function tapAgain(item) {
        verify(item && item.visible && item.width > 0 && item.height > 0)
        mouseClick(item, item.width / 2, item.height / 2)
    }

    // The game ends under Game actions or Moves: the result card docks over
    // the board, and its Show board shows the board, not the page.
    function test_theResultCardsShowBoardShowsTheBoardOverAnOpenPage_data() {
        return [{tag: "Game actions", page: "showGameActions", loader: "gameActionsLoader"},
                {tag: "Moves", page: "showMoves", loader: "moveHistoryLoader"}]
    }

    function test_theResultCardsShowBoardShowsTheBoardOverAnOpenPage(row) {
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        board[row.page] = true
        verify(findChild(board, row.loader).active)
        var finished = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        finished.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(finished)
        verify(!findChild(board, row.loader).active, "the page closes as the game ends")
        // The card's frame is out by the end of its tap guard.
        wait(board.decisionArmDelay + 100)
        tapAgain(findChild(findChild(board, "gameOverLoader").item, "viewFinalBoardButton"))
        verify(!board.showGameOverDialog)
        verify(!board.showGameActions && !board.showMoves)
    }

    // A premove that fires while a page is open is sent unconfirmed, as lila
    // sends a premove: no dock comes up, so the page stays where it was.
    function test_aPremoveFiringUnderAPageIsSentAndLeavesThePage_data() {
        return [{tag: "Game actions", page: "showGameActions", loader: "gameActionsLoader"},
                {tag: "Moves", page: "showMoves", loader: "moveHistoryLoader"}]
    }

    function test_aPremoveFiringUnderAPageIsSentAndLeavesThePage(row) {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        endpoint.reply(state(line, moves, "black"))
        board.premovesEnabled = true
        board.moveConfirmation = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        verify(board.pendingPremove !== null)
        board[row.page] = true
        verify(findChild(board, row.loader).active)
        var after = state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
        after.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        endpoint.reply(after)
        compare(board.pendingMoveConfirmation, null)
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
        verify(board[row.page])
        verify(findChild(board, row.loader).active)
    }

    // One-tap Accept answers the offer its line names first, never a
    // notice standing there: a premove canceled by the same update, or an
    // earlier action's result. The notice comes back once the offer goes.
    function test_anOfferIsNamedAheadOfAStandingNotice_data() {
        return [{tag: "premove canceled by the offering move", premove: true, alone: true},
                {tag: "an earlier action's result", premove: false, alone: false}]
    }

    function test_anOfferIsNamedAheadOfAStandingNotice(row) {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        var offer
        if (row.premove) {
            endpoint.reply(state(line, moves, "black"))
            board.premovesEnabled = true
            board.onSquareTapped("f1")
            board.onSquareTapped("b5")
            verify(board.pendingPremove !== null)
            offer = state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
            offer.legal_moves = [{from: "f1", to: "c4", promotion: null}]
        } else {
            var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            snapshot.can_give_time = true
            endpoint.reply(snapshot)
            board.requestGameAction({type: "AddTime", seconds: 15}, "AddTime")
            var sent = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            endpoint.reply({type: "GameActionCompleted", game_id: "selected", request_id: sent.request_id,
                            action: "AddTime", seconds: 15})
            offer = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        }
        var notice = board.statusText
        offer.draw_offered_by_opponent = true
        endpoint.reply(offer)
        notice = board.statusText
        verify(notice.length > 0, "a notice still stands")
        verify(findChild(board, "offerResponse").visible)
        var bar = findChild(board, "topPlayerBar")
        compare(bar.statusText, "Draw offered · " + notice)
        var withdrawn = JSON.parse(JSON.stringify(offer))
        withdrawn.draw_offered_by_opponent = false
        endpoint.reply(withdrawn)
        verify(!findChild(board, "offerResponse").visible)
        // A confirmation (the time gift) follows the live line; a notice
        // that something failed stands alone.
        compare(bar.statusText, row.alone ? notice : "Your move · " + notice)
    }

    function test_aConfirmationKeepsTheLiveLine_data() {
        return [{tag: "Berserk keeps the first-move countdown", berserk: true},
                {tag: "a time gift keeps Your move", berserk: false}]
    }

    // Berserk comes at the start, while the first-move countdown matters
    // most: its confirmation follows the countdown instead of hiding it.
    function test_aConfirmationKeepsTheLiveLine(row) {
        var snapshot = state([start], [], "white")
        if (row.berserk) {
            snapshot.can_berserk = true
            snapshot.first_move_time_ms = 25000
        } else {
            snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            snapshot.can_give_time = true
        }
        endpoint.reply(snapshot)
        var action = row.berserk ? {type: "Berserk"} : {type: "AddTime", seconds: 15}
        board.requestGameAction(action, action.type)
        var sent = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        var done = {type: "GameActionCompleted", game_id: "selected", request_id: sent.request_id, action: action.type}
        if (!row.berserk) done.seconds = 15
        endpoint.reply(done)
        var text = findChild(board, "topPlayerBar").statusText
        if (row.berserk) verify(/^Move in ~2[45]s · Berserk activated$/.test(text), text)
        else compare(text, "Your move · 15 seconds added to opponent")
    }

    function test_confirmationNamesTheMoveInSan_data() {
        return [
            {tag: "knight", from: "g1", to: "f3", san: "Nf3", title: "Confirm Nf3"},
            {tag: "bishop", from: "f1", to: "b5", san: "Bb5", title: "Confirm Bb5"},
            {tag: "legacy snapshot without SAN", from: "g1", to: "f3", title: "Confirm g1–f3"}
        ]
    }

    function test_confirmationNamesTheMoveInSan(row) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.legal_moves = [{from: row.from, to: row.to, promotion: null}]
        if (row.san) snapshot.legal_moves[0].san = row.san
        endpoint.reply(snapshot)
        board.moveConfirmation = true
        board.onSquareTapped(row.from)
        board.onSquareTapped(row.to)
        var loader = findChild(board, "moveConfirmationLoader")
        verify(loader.item !== null)
        compare(findChild(loader.item, "dialogTitle").text, row.title)
        clickItem(findChild(loader.item, "confirmMoveButton"))
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].from + sentMoves()[0].to, row.from + row.to)
        verify(!sentMoves()[0].hasOwnProperty("label"))
        // The status line names the submitted move the same way.
        compare(board.topStatusText(), "Submitting " + (row.san || row.from + "–" + row.to))
    }

    function test_promotionPickerAndConfirmationNameTheMove_data() {
        return [
            {tag: "push", fen: "7k/P7/8/8/8/8/8/4K3 w - - 0 1", to: "a8",
                moves: {q: "a8=Q+", n: "a8=N"}, title: "Promote a8", confirm: "Confirm a8=N"},
            {tag: "capture", fen: "1r5k/P7/8/8/8/8/8/4K3 w - - 0 1", to: "b8",
                moves: {q: "axb8=Q+", n: "axb8=N"}, title: "Promote axb8", confirm: "Confirm axb8=N"},
            {tag: "legacy snapshot without SAN", fen: "7k/P7/8/8/8/8/8/4K3 w - - 0 1", to: "a8",
                moves: {q: "", n: ""}, title: "Promote a7–a8", confirm: "Confirm a7–a8=N"}
        ]
    }

    function test_promotionPickerAndConfirmationNameTheMove(row) {
        var snapshot = state([row.fen], [], "white")
        snapshot.legal_moves = []
        for (var piece of ["q", "n"]) {
            var move = {from: "a7", to: row.to, promotion: piece}
            if (row.moves[piece]) move.san = row.moves[piece]
            snapshot.legal_moves.push(move)
        }
        endpoint.reply(snapshot)
        board.moveConfirmation = true
        board.onSquareTapped("a7")
        board.onSquareTapped(row.to)
        var picker = findChild(board, "promotionLoader").item
        verify(picker !== null)
        compare(JSON.stringify(picker.options), JSON.stringify(["q", "n"]))
        compare(findChild(picker, "dialogTitle").text, row.title)
        clickItem(findChild(picker, "promotionOption-n"))
        var confirmation = findChild(board, "moveConfirmationLoader").item
        compare(findChild(confirmation, "dialogTitle").text, row.confirm)
    }

    function test_premovePromotionNamesItsSquares() {
        var fen = "7k/P7/8/8/8/8/8/4K3 b - - 0 1"
        endpoint.reply(state([fen], [], "black"))
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var picker = findChild(board, "promotionLoader").item
        compare(findChild(picker, "dialogTitle").text, "Promote a7–a8")
        // White's pawn, drawn in White's colours on Black's turn.
        compare(picker.pieceCodeFor("q"), "wQ")
    }

    function test_offerOnTheStatusLineAnswersInOneTapOnceArmed_data() {
        return [
            {tag: "accept draw", flag: "draw_offered_by_opponent", button: "offerAcceptButton",
                action: "Draw", intent: "accept", accept: true},
            {tag: "decline draw", flag: "draw_offered_by_opponent", button: "offerDeclineButton",
                action: "Draw", intent: "decline", accept: false},
            {tag: "accept takeback", flag: "takeback_offered_by_opponent", button: "offerAcceptButton",
                action: "Takeback", intent: "accept", accept: true},
            {tag: "decline takeback", flag: "takeback_offered_by_opponent", button: "offerDeclineButton",
                action: "Takeback", intent: "decline", accept: false}
        ]
    }

    function test_offerOnTheStatusLineAnswersInOneTapOnceArmed(row) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        endpoint.reply(snapshot)
        snapshot[row.flag] = true
        endpoint.reply(snapshot)
        var button = findChild(board, row.button)
        var guard = findChild(board, "offerTapGuard")
        verify(!guard.armed)
        // A tap as the offer appears is swallowed: nothing sent, no change.
        var count = endpoint.sentMessages.length
        clickItem(button)
        compare(endpoint.sentMessages.length, count)
        tryVerify(function() { return guard.armed }, 3000)
        tapAgain(button)
        compare(endpoint.sentMessages.length, count + 1)
        var request = endpoint.sentMessages[count]
        compare(request.type, row.action + "Action")
        compare(request.offer_intent, row.intent)
        compare(request.accept, row.accept)
        compare(request.expected_position_id, 42)
        compare(board.pendingGameAction, row.action)
        // One request at a time: the pair waits for the reply.
        verify(!button.enabled && !findChild(board, "offerDeclineButton").enabled)
        tapAgain(button)
        compare(endpoint.sentMessages.length, count + 1)
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: row.action,
                        request_id: request.request_id})
        delete snapshot[row.flag]
        snapshot.white_time_ms = 299000
        endpoint.reply(snapshot)
        verify(!findChild(board, "offerResponse").visible)
        if (row.action === "Takeback" && row.accept) {
            // Accepted, the move goes back: moves wait for the board to show it.
            compare(board.topStatusText(), "Waiting for the takeback…")
            endpoint.reply(state([start, afterE4], ["e4"], "black"))
            compare(board.topStatusText(), "Waiting for opponent")
            return
        }
        compare(board.topStatusText(), "Your move")
    }

    function test_offerResponseHidesWhileOffersCannotBeAnswered() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.draw_offered_by_opponent = true
        endpoint.reply(snapshot)
        var response = findChild(board, "offerResponse")
        verify(response.visible)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        verify(!response.visible)
        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        verify(response.visible)
        // A new offer kind re-arms the guard.
        var guard = findChild(board, "offerTapGuard")
        tryVerify(function() { return guard.armed }, 3000)
        delete snapshot.draw_offered_by_opponent
        snapshot.takeback_offered_by_opponent = true
        endpoint.reply(snapshot)
        compare(board.incomingOffer, "takeback")
        verify(!guard.armed)
        endpoint.finishGame("selected", "draw", "Agreement")
        verify(!response.visible)
    }

    // Game actions lists the takeback entries the offers out call for: an
    // answer to the opponent's, a withdrawal of yours, an offer where one is
    // allowed, and none while the game's stream is reconnecting.
    function test_takebackEntriesFollowTheOffersOut_data() {
        return [
            {tag: "none out", can: true, offer: true},
            {tag: "none out, none allowed"},
            {tag: "the opponent's", theirs: true, can: true, accept: true, decline: true},
            {tag: "yours", yours: true, cancel: true},
            {tag: "both", theirs: true, yours: true, accept: true, cancel: true},
            {tag: "none out, reconnecting", can: true, reconnecting: true},
            {tag: "the opponent's, reconnecting", theirs: true, can: true, reconnecting: true},
            {tag: "yours, reconnecting", yours: true, reconnecting: true}
        ]
    }

    function test_takebackEntriesFollowTheOffersOut(data) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot.can_offer_takeback = data.can === true
        snapshot.takeback_offered_by_opponent = data.theirs === true
        snapshot.takeback_offered_by_you = data.yours === true
        endpoint.reply(snapshot)
        if (data.reconnecting) {
            endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
            verify(board.streamReconnecting)
        }
        board.showGameActions = true
        verify(findChild(board, "gameActionsLoader").active)
        var expected = {acceptTakebackButton: data.accept === true, declineTakebackButton: data.decline === true,
                        offerTakebackButton: data.offer === true, cancelTakebackButton: data.cancel === true}
        for (var name in expected) compare(findChild(board, name).visible, expected[name], name)
        // Accepting is the answer the entries lead with.
        if (data.accept) {
            verify(findChild(board, "acceptTakebackButton").highlighted)
            verify(!findChild(board, "declineTakebackButton").highlighted)
        }
    }

    function test_actionsDialogKeepsItsOfferEntries() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.draw_offered_by_opponent = true
        endpoint.reply(snapshot)
        verify(findChild(board, "offerResponse").visible)
        board.showGameActions = true
        // Accept draw leads the dialog, drawn out as its main answer.
        var accept = findChild(board, "acceptDrawAction")
        verify(accept.visible && accept.prominent)
        verify(findChild(board, "declineDrawButton").visible)
    }

    // A game action wait rests Resign with the other game actions, and its
    // end brings Resign back.
    function test_aGameActionWaitRestsResign() {
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        board.showGameActions = true
        var resign = findChild(board, "resignAction")
        var primary = findChild(resign, "confirmActionPrimary")
        verify(resign.visible && primary.enabled)
        board.gameActionCoolingDown = true
        verify(resign.visible && !primary.enabled)
        board.gameActionCoolingDown = false
        verify(primary.enabled)
    }

    // A Game actions entry by what it says: Abort and Berserk carry no
    // object name.
    function actionEntry(label) {
        var stack = [findChild(board, "gameActionsLoader").item]
        while (stack.length > 0) {
            var item = stack.pop()
            if (item.actionText === label || (item.actionText === undefined && item.text === label)) return item
            for (var i = 0; i < item.children.length; i++) stack.push(item.children[i])
        }
        return null
    }

    // Each Game actions entry shows only with the flag that allows it, and
    // the description and the wait notice only with something to say.
    function test_gameActionEntriesShowOnlyWithTheirFlags() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        endpoint.reply(snapshot)
        board.showGameActions = true
        verify(findChild(board, "resignAction").visible)
        compare(board.gameDescription, "")
        verify(!findChild(board, "gameActionsDescription").visible)
        var notice = findChild(board, "gameActionCooldownNotice")
        verify(!notice.visible)
        board.gameActionCoolingDown = true
        verify(notice.visible)
        board.gameActionCoolingDown = false
        verify(!notice.visible)

        var flags = [
            {field: "draw_offered_by_opponent", shown: ["acceptDrawAction", "declineDrawButton"]},
            {field: "can_offer_draw", shown: ["drawOfferAction"]},
            {field: "draw_offered_by_you", shown: ["Draw offer sent"]},
            {field: "takeback_offered_by_opponent", shown: ["acceptTakebackButton"]},
            {field: "can_abort", shown: ["Abort"]},
            {field: "can_berserk", shown: ["Berserk (halve clock)"]}
        ]
        function entry(name) { return findChild(board, name) || actionEntry(name) }
        var all = []
        flags.forEach(function(flag) { all = all.concat(flag.shown) })
        all.forEach(function(name) { verify(entry(name) && !entry(name).visible, name) })
        flags.forEach(function(flag) {
            var next = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            next[flag.field] = true
            endpoint.reply(next)
            all.forEach(function(name) {
                compare(entry(name).visible, flag.shown.indexOf(name) >= 0, flag.field + ": " + name)
            })
        })
    }

    // A game action wait rests every entry that sends a game action, and
    // Claim victory leads while the opponent is gone.
    function test_gameActionEntriesRestWhileActionsWait() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.draw_offered_by_opponent = true
        snapshot.can_abort = true
        snapshot.can_berserk = true
        snapshot.can_give_time = true
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var victory = findChild(board, "claimVictoryButton")
        verify(victory.visible && victory.highlighted)
        var entries = [findChild(board, "acceptDrawAction"), findChild(board, "declineDrawButton"),
                       actionEntry("Abort"), actionEntry("Berserk (halve clock)"),
                       findChild(board, "giveTimeAction"), findChild(board, "claimDrawAction")]
        entries.forEach(function(entry, i) { verify(entry.visible && entry.enabled, "entry " + i) })
        board.gameActionCoolingDown = true
        entries.forEach(function(entry, i) { verify(entry.visible && !entry.enabled, "entry " + i) })
        board.gameActionCoolingDown = false
        entries.forEach(function(entry, i) { verify(entry.enabled, "entry " + i) })
    }

    // An entry says it is busy only for its own action, and the entries
    // that end the game or accept its end arm in the critical style. Abort
    // stands in for Resign until Lichess allows Resign.
    function test_gameActionEntriesShowTheirOwnBusyAndCriticalStates_data() {
        return [{tag: "abort", abort: true}, {tag: "resign", abort: false}]
    }

    function test_gameActionEntriesShowTheirOwnBusyAndCriticalStates(data) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.draw_offered_by_opponent = true
        snapshot.can_abort = data.abort
        snapshot.can_berserk = true
        snapshot.can_give_time = true
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var rows = [
            {entry: findChild(board, "acceptDrawAction"), action: "Draw", critical: true},
            data.abort ? {entry: actionEntry("Abort"), action: "Abort", critical: true}
                       : {entry: findChild(board, "resignAction"), action: "Resign", critical: true},
            {entry: actionEntry("Berserk (halve clock)"), action: "Berserk", critical: false},
            {entry: findChild(board, "giveTimeAction"), action: "AddTime", critical: false},
            {entry: findChild(board, "claimDrawAction"), action: "ClaimDraw", critical: true}
        ]
        rows.forEach(function(row) {
            var primary = findChild(row.entry, "confirmActionPrimary")
            verify(row.entry.visible, row.action)
            compare(primary.text, row.entry.actionText, row.action)
            primary.clicked()
            compare(primary.text, row.entry.confirmText, row.action)
            compare(primary.critical, row.critical, row.action)
            compare(primary.highlighted, !row.critical, row.action)
            row.entry.reset()
        })
        rows.forEach(function(row) {
            board.pendingActionRequest = {action: row.action, request_id: 900}
            rows.forEach(function(other) {
                compare(findChild(other.entry, "confirmActionPrimary").text,
                        other === row ? other.entry.busyText : other.entry.actionText,
                        row.action + " pending: " + other.action)
            })
        })
        board.pendingActionRequest = null
    }

    // While the game waits for its final position, Game actions leads with
    // Review game.
    function test_gameActionsLeadWithReviewOnceTheGameEnds() {
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected", finish: {aborted: false}})
        verify(board.awaitingFinalPosition)
        board.showGameActions = true
        var review = findChild(findChild(board, "gameActionsLoader"), "reviewFinishedActionButton")
        verify(review && review.visible && review.highlighted)
    }

    function test_resultButtonsIgnoreTapsForAMoment_data() {
        return [
            {tag: "new game", button: "gameOverNewGameButton", screen: "SeekScreen.qml"},
            {tag: "home", button: "gameOverHomeButton", screen: "HomeScreen.qml"},
            {tag: "review", button: "reviewFinishedGameButton", request: "RequestGameMoves"},
            {tag: "show board", button: "viewFinalBoardButton"}
        ]
    }

    function test_resultButtonsIgnoreTapsForAMoment(row) {
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        endpoint.finishGame("selected", "white", "Resignation")
        verify(!board.resultActionsArmed)
        var loader = findChild(board, "gameOverLoader")
        var button = findChild(loader.item, row.button)
        var count = endpoint.sentMessages.length
        clickItem(button)
        // A late board tap neither leaves the board nor closes the result.
        compare(findChild(appRoot, "screenLoader").item, board)
        verify(board.showGameOverDialog)
        compare(endpoint.sentMessages.length, count)
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        tapAgain(button)
        if (row.screen) {
            tryVerify(function() {
                return findChild(appRoot, "screenLoader").source.toString().indexOf(row.screen) >= 0
            })
        } else if (row.request) {
            verify(endpoint.sentMessages.slice(count).some(function(message) {
                return message.type === row.request
            }))
        } else {
            verify(!board.showGameOverDialog)
        }
    }

    function test_refreshScreenFlashesOnceAndLeavesTheGameAlone() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.legal_moves = [{from: "g1", to: "f3", promotion: null, san: "Nf3"}]
        endpoint.reply(snapshot)
        board.onSquareTapped("g1")
        board.showGameActions = true
        var count = endpoint.sentMessages.length
        var windowRefresh = findChild(appRoot, "windowRefresh")
        clickItem(findChild(board, "refreshScreenButton"))
        verify(!board.showGameActions)
        verify(windowRefresh.refreshing)
        var cover = findChild(windowRefresh, "screenRefreshCover")
        verify(cover && cover.visible)
        // The whole window, top bar included, not only the board screen.
        var origin = cover.mapToItem(appRoot, 0, 0)
        compare([origin.x, origin.y, cover.width, cover.height], [0, 0, appRoot.width, appRoot.height])
        var bar = findChild(appRoot, "connectivityBar")
        verify(bar.visible && bar.height > 0)
        verify(windowRefresh.z > bar.z)
        var area = findChild(windowRefresh, "screenRefreshArea")
        compare([area.width, area.height], [appRoot.width, appRoot.height])
        // One flash: the screen's own fallback stays idle under main.qml.
        verify(!findChild(board, "boardScreenRefresh").refreshing)
        verify(!findChild(board, "screenRefreshCover"))
        // Opposite polarity to the page, so the flash clears residue.
        verify(String(cover.color) !== String(board.color))
        tryVerify(function() { return !cover.visible }, 3000)
        // The repaint itself still runs under the full-window area.
        verify(windowRefresh.refreshing)
        verify(findChild(windowRefresh, "screenRefreshArea"))
        tryVerify(function() { return !windowRefresh.refreshing }, 3000)
        verify(!findChild(appRoot, "screenRefreshCover"))
        verify(!findChild(appRoot, "screenRefreshArea"))
        compare(endpoint.sentMessages.length, count)
        compare(board.fen, afterE5)
        compare(board.selectedSquare, "g1")
    }

    function test_takebackClosesAStagedMoveButClockFramesKeepIt() {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        board.moveConfirmation = true
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        var loader = findChild(board, "moveConfirmationLoader")
        verify(loader.item !== null)
        before.white_time_ms = 299000
        endpoint.reply(before)
        verify(loader.item !== null)

        var after = state([start], [], "white")
        after.legal_moves = before.legal_moves
        endpoint.reply(after)
        compare(board.fen, start)
        compare(loader.item, null)
        compare(board.selectedSquare, "")
        board.confirmPendingMove()
        compare(sentMoves().length, 0)

        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        board.confirmPendingMove()
        compare(sentMoves().length, 1)
    }

    function test_drawClaimConfirmationFollowsEligibility() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, "claimDrawAction")
        var button = findChild(control, "confirmActionPrimary")
        verify(control.visible)
        button.clicked()
        compare(button.text, "Confirm draw claim")
        snapshot.black_time_ms = 298000
        endpoint.reply(snapshot)
        compare(button.text, "Confirm draw claim")

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: false})
        verify(!control.visible)
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0})
        verify(control.visible)
        compare(button.text, "Claim draw")
        button.clicked()
        endpoint.finishGame("selected", "draw", "Agreement")
        verify(!control.visible)
        compare(control.armLevel, 0)
    }

    // lila's claimDraw needs a drawable game, which a noEarlyDraw game is not
    // before ply 60, while the win claim stands. The backend says which in
    // draw_claimable, on BoardState's departure and on OpponentGone alike;
    // a notice without it offers both claims.
    function test_aDepartureWithoutADrawableGameOffersOnlyTheWinClaim() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.opponent_departure = {claim_win_in_seconds: 0, draw_claimable: false}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var victory = findChild(board, "claimVictoryButton")
        var control = findChild(board, "claimDrawAction")
        verify(victory.visible)
        verify(victory.enabled)
        verify(!control.visible)
        compare(board.gameActionsLabel(), "Claim victory")

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0, draw_claimable: false})
        verify(victory.enabled)
        verify(!control.visible)
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0, draw_claimable: true})
        verify(control.visible)
        var button = findChild(control, "confirmActionPrimary")
        button.clicked()
        compare(button.text, "Confirm draw claim")
        // A takeback below ply 60 makes the game undrawable again: the armed
        // claim goes, and a confirmation already on its way sends nothing.
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0, draw_claimable: false})
        verify(!control.visible)
        var sent = endpoint.sentMessages.length
        control.confirmed()
        compare(endpoint.sentMessages.length, sent)
        verify(board.pendingActionRequest === null)

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true,
                        claim_win_in_seconds: 0})
        verify(control.visible)
        snapshot.opponent_departure = {claim_win_in_seconds: 0}
        endpoint.reply(snapshot)
        verify(control.visible)
        snapshot.opponent_departure = {claim_win_in_seconds: 0, draw_claimable: false}
        endpoint.reply(snapshot)
        verify(!control.visible)
        verify(victory.enabled)
    }

    // lila sends claimWinInSeconds with every departure, but the protocol
    // leaves it optional: without it the board says only that the opponent
    // left, and no number.
    function test_aDepartureWithoutACountdownNamesNoNumber() {
        var snapshot = state([start, afterE4], ["e4"], "black")
        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true})
        compare(board.liveStatusText(), "Opponent left")
        compare(board.gameActionsLabel(), "Opponent left")
        board.showGameActions = true
        var victory = findChild(board, "claimVictoryButton")
        compare(victory.text, "Claim victory")
        verify(!victory.enabled)
        snapshot.opponent_departure = {claim_win_in_seconds: null}
        endpoint.reply(snapshot)
        compare(board.liveStatusText(), "Opponent left")
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true, claim_win_in_seconds: 9})
        compare(board.liveStatusText(), "Opponent left · claim in ~9s")
        compare(victory.text, "Claim victory (~9s)")
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true, claim_win_in_seconds: 1})
        compare(board.liveStatusText(), "Opponent left · claim in ~1s")
        compare(victory.text, "Claim victory (~1s)")
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true, claim_win_in_seconds: 0})
        compare(board.liveStatusText(), "Opponent left · you can claim victory")
        compare(victory.text, "Claim victory")
    }

    // In check, the status line says whose king it is.
    function test_checkSaysWhoseKingItIs() {
        var theirs = state([start, afterE4], ["e4"], "black")
        theirs.in_check = true
        endpoint.reply(theirs)
        compare(board.liveStatusText(), "Opponent is in check")
        var mine = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        mine.in_check = true
        endpoint.reply(mine)
        compare(board.liveStatusText(), "Check — your move")
    }

    // The first-move countdown rounds its seconds up, as lila's does.
    function test_theFirstMoveCountdownRoundsUp() {
        var snapshot = state([start], [], "white")
        snapshot.first_move_time_ms = 25010
        endpoint.reply(snapshot)
        board.clockNowMs = board.liveClock.receivedAt
        compare(board.liveStatusText(), "Move in ~26s")
    }

    // Moves says when there are none, and marks Starting position only while
    // the board shows it; the way back to the game leads its footer.
    function test_movesSaysWhenThereAreNoneAndMarksTheStart() {
        endpoint.reply(state([start], [], "white"))
        board.showMoves = true
        var page = findChild(board, "moveHistoryLoader").item
        var empty = findChild(page, "boardMoveHistoryEmpty")
        verify(empty.visible)
        compare(empty.text, "No moves yet")
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        verify(!empty.visible)
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        verify(!empty.visible)
        var first = findChild(page, "historyStartingPositionButton")
        verify(first.visible && !first.highlighted)
        board.showHistoryPosition(1)
        verify(board.viewingHistory)
        verify(!first.highlighted)
        var back = findChild(page, "historyReturnToLiveButton")
        verify(back.visible && back.highlighted)
        board.showHistoryPosition(0)
        verify(first.highlighted)
    }

    // Viewing an earlier move, Return to live and Close split Moves' footer
    // edge to edge; at the game's move Close takes it whole.
    function test_movesFooterSplitsEdgeToEdge() {
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        board.showMoves = true
        var page = findChild(board, "moveHistoryLoader").item
        var close = findChild(page, "historyCloseButton")
        var back = findChild(page, "historyReturnToLiveButton")
        var footer = close.parent
        verify(waitForRendering(page))
        verify(!back.visible && footer.width > 0)
        compare(close.x, 0)
        compare(close.width, footer.width)

        board.showHistoryPosition(1)
        verify(waitForRendering(page))
        verify(back.visible)
        compare(back.parent, footer)
        compare(back.y, close.y)
        compare(back.x, 0)
        compare(close.x, back.width + footer.spacing)
        compare(close.x + close.width, footer.width)
        compare(back.width, close.width)
    }

    function test_threefoldClaimRelabelsTheSameDrawRequest() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot.can_offer_draw = true
        snapshot.draw_claim = "threefold"
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, "drawOfferAction")
        var button = findChild(control, "confirmActionPrimary")
        verify(control.visible && control.critical)
        compare(button.text, "Claim threefold repetition")
        button.clicked()
        compare(button.text, "Confirm draw claim")
        var count = endpoint.sentMessages.length
        button.clicked()
        compare(endpoint.sentMessages.length, count + 1)
        var request = endpoint.sentMessages[count]
        compare(request.type, "DrawAction")
        compare(request.offer_intent, "offer")
        compare(request.accept, true)
        compare(request.expected_position_id, 42)
        compare(button.text, "Claiming draw…")

        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Draw",
                        request_id: request.request_id, message: "Offer changed."})
        delete snapshot.draw_claim
        snapshot.white_time_ms = 299000
        endpoint.reply(snapshot)
        board.showGameActions = true
        control = findChild(board, "drawOfferAction")
        verify(control.visible && !control.critical)
        compare(findChild(control, "confirmActionPrimary").text, "Offer draw")
    }

    // lila (RoundGame.cannotLose) ends the game as a drawn insufficient
    // material claim when a player the opponent cannot mate resigns or asks
    // for a draw (scalachess InsufficientMatingMaterial on the opponent).
    function test_drawAndResignSayLichessDrawsWhenTheOpponentCannotMate_data() {
        return [
            {tag: "lone king", fen: "8/8/8/4k3/8/8/4K3/7Q w - - 0 60", color: "white", draws: true},
            {tag: "knight against queen", fen: "8/8/8/4k3/3n4/8/4K3/7Q w - - 0 60", color: "white", draws: true},
            {tag: "bishop against rook", fen: "8/8/2b5/4k3/8/8/4K3/7R b - - 0 60", color: "white", draws: true},
            {tag: "as Black", fen: "8/8/8/4k3/8/8/4K3/8 b - - 0 60", color: "black", draws: true},
            {tag: "knight against rook", fen: "8/8/8/4k3/3n4/8/4K3/7R w - - 0 60", color: "white", draws: false},
            {tag: "bishops on both colours", fen: "8/8/2b5/4k3/8/8/4K3/4B3 w - - 0 60", color: "white", draws: false},
            {tag: "a pawn left", fen: "8/8/8/4k3/8/8/p3K3/7Q w - - 0 60", color: "white", draws: false},
            {tag: "your own lone king", fen: "8/8/8/4k3/8/8/4K3/7q w - - 0 60", color: "white", draws: false}
        ]
    }

    function test_drawAndResignSayLichessDrawsWhenTheOpponentCannotMate(data) {
        var snapshot = state([data.fen], [], data.fen.split(" ")[1] === "w" ? "white" : "black")
        snapshot.your_color = data.color
        snapshot.position_id = 7
        snapshot.can_offer_draw = true
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, "drawOfferAction")
        var button = findChild(control, "confirmActionPrimary")
        var notice = findChild(board, "cannotLoseNotice")
        verify(control.visible && findChild(board, "resignAction").visible)
        compare(button.text, data.draws ? "Claim a draw" : "Offer draw")
        compare(control.critical, data.draws)
        compare(notice.visible, data.draws)
        if (!data.draws) return
        compare(notice.text, "Your opponent can't checkmate you, so claiming a draw or resigning ends the game in a draw.")
        verify(waitForRendering(notice) && notice.truncated === false)
        button.clicked()
        compare(button.text, "Confirm draw claim")
        var count = endpoint.sentMessages.length
        button.clicked()
        compare(endpoint.sentMessages.length, count + 1)
        compare(endpoint.sentMessages[count].type, "DrawAction")
        compare(endpoint.sentMessages[count].offer_intent, "offer")
        compare(button.text, "Claiming draw…")

        // Where Lichess takes no draw request, resigning still draws.
        snapshot.can_offer_draw = false
        snapshot.white_time_ms = 299000
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Draw",
                        request_id: endpoint.sentMessages[count].request_id, message: "Offer changed."})
        endpoint.reply(snapshot)
        board.showGameActions = true
        verify(!findChild(board, "drawOfferAction").visible)
        notice = findChild(board, "cannotLoseNotice")
        verify(notice.visible)
        compare(notice.text, "Your opponent can't checkmate you, so resigning ends the game in a draw.")
    }

    // The other way round from the test above: the claim on an opponent who
    // left (lila's ResignForce) is scored a draw when the claimer has no
    // mating material. The board words it as the draw it is and sends the
    // draw claim, which Lichess answers as done.
    function test_aClaimOnALeftOpponentSaysItDrawsWhenThePlayerCannotMate_data() {
        return [
            {tag: "lone king", fen: "8/8/8/4k3/8/8/4K3/7q b - - 0 60", color: "white", draws: true},
            {tag: "bishop against queen", fen: "8/8/8/4k3/8/8/4K3/2B4q b - - 0 60", color: "white", draws: true},
            {tag: "knight against queen", fen: "8/8/8/4k3/8/8/4K3/1N5q b - - 0 60", color: "white", draws: true},
            {tag: "as Black", fen: "8/8/8/4k3/8/8/4K3/7R w - - 0 60", color: "black", draws: true},
            {tag: "knight against rook", fen: "8/8/8/4k3/8/8/4K3/1N5r b - - 0 60", color: "white", draws: false},
            {tag: "a pawn left", fen: "8/8/8/4k3/8/8/P3K3/7q b - - 0 60", color: "white", draws: false},
            {tag: "the opponent's lone king", fen: "8/8/8/4k3/8/8/4K3/7Q b - - 0 60", color: "white", draws: false}
        ]
    }

    function test_aClaimOnALeftOpponentSaysItDrawsWhenThePlayerCannotMate(data) {
        var snapshot = state([data.fen], [], data.fen.split(" ")[1] === "w" ? "white" : "black")
        snapshot.your_color = data.color
        snapshot.game_stream_connected = true
        snapshot.position_id = 7
        snapshot.opponent_departure = {claim_win_in_seconds: 9}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var victory = findChild(board, "claimVictoryButton")
        var control = findChild(board, "claimDrawAction")
        var notice = findChild(board, "cannotMateNotice")
        compare(victory.text, (data.draws ? "Claim a draw" : "Claim victory") + " (~9s)")
        verify(!victory.enabled)
        compare(notice.visible, data.draws)

        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: true, claim_win_in_seconds: 0})
        compare(board.liveStatusText(), data.draws ? "Opponent left · you can claim a draw"
                                                   : "Opponent left · you can claim victory")
        board.showGameActions = false
        compare(board.gameActionsLabel(), data.draws ? "Claim draw" : "Claim victory")
        board.showGameActions = true
        victory = findChild(board, "claimVictoryButton")
        control = findChild(board, "claimDrawAction")
        notice = findChild(board, "cannotMateNotice")
        compare(victory.text, data.draws ? "Claim a draw" : "Claim victory")
        verify(victory.enabled)
        compare(control.visible, !data.draws)
        compare(notice.visible, data.draws)
        if (data.draws) {
            compare(notice.text, "You can't checkmate with the pieces you have left, so Lichess scores the claim as a draw.")
            verify(waitForRendering(notice) && notice.truncated === false)
        }
        var count = endpoint.sentMessages.length
        victory.clicked()
        compare(endpoint.sentMessages.length, count + 1)
        compare(endpoint.sentMessages[count].type, data.draws ? "ClaimDraw" : "ClaimVictory")
        compare(endpoint.sentMessages[count].expected_game_id, "selected")
        compare(board.pendingActionRequest.action, data.draws ? "ClaimDraw" : "ClaimVictory")
    }

    // A noEarlyDraw game before ply 60 takes no draw claim, so the board
    // sends the win claim, which Lichess also scores a draw and then refuses
    // as "You cannot claim victory in this game". The board says why there
    // is no win until the drawn end replaces it; a player who could mate
    // keeps Lichess's words.
    function test_aWinClaimThatCanOnlyDrawExplainsLichessRefusal_data() {
        return [
            {tag: "cannot mate", fen: "8/8/8/4k3/8/8/4K3/7q b - - 0 40",
                text: "Lichess gives no win here: you can't checkmate with the pieces you have left."},
            {tag: "can mate", fen: "8/8/8/4k3/8/8/4K3/7Q b - - 0 40",
                text: "You cannot claim victory in this game"}
        ]
    }

    function test_aWinClaimThatCanOnlyDrawExplainsLichessRefusal(data) {
        var snapshot = state([data.fen], [], "black")
        snapshot.game_stream_connected = true
        snapshot.position_id = 7
        snapshot.opponent_departure = {claim_win_in_seconds: 0, draw_claimable: false}
        endpoint.reply(snapshot)
        board.showGameActions = true
        verify(!findChild(board, "claimDrawAction").visible)
        var victory = findChild(board, "claimVictoryButton")
        var count = endpoint.sentMessages.length
        victory.clicked()
        compare(endpoint.sentMessages.length, count + 1)
        var request = endpoint.sentMessages[count]
        compare(request.type, "ClaimVictory")
        endpoint.reply({type: "OpponentGone", game_id: "selected", gone: false})
        endpoint.reply({type: "GameActionFailed", game_id: "selected", request_id: request.request_id,
                        action: "ClaimVictory", message: "You cannot claim victory in this game"})
        snapshot.opponent_departure = null
        endpoint.reply(snapshot)
        compare(board.statusText, data.text)
        snapshot.outcome = {result: "draw", reason: "Black left the game"}
        endpoint.reply(snapshot)
        compare(board.statusText, "Draw · Black left the game")
    }

    function test_offerButtonsSendTheDisplayedIntent_data() {
        return [
            {tag: "offer draw", action: "Draw", intent: "offer", flag: "can_offer_draw",
                control: "drawOfferAction", confirm: true, accept: true},
            {tag: "accept draw", action: "Draw", intent: "accept", flag: "draw_offered_by_opponent",
                control: "acceptDrawAction", confirm: true, accept: true},
            {tag: "decline draw", action: "Draw", intent: "decline", flag: "draw_offered_by_opponent",
                control: "declineDrawButton", confirm: false, accept: false},
            {tag: "offer takeback", action: "Takeback", intent: "offer", flag: "can_offer_takeback",
                control: "offerTakebackButton", confirm: false, accept: true},
            {tag: "accept takeback", action: "Takeback", intent: "accept", flag: "takeback_offered_by_opponent",
                control: "acceptTakebackButton", confirm: false, accept: true},
            {tag: "decline takeback", action: "Takeback", intent: "decline", flag: "takeback_offered_by_opponent",
                control: "declineTakebackButton", confirm: false, accept: false},
            {tag: "cancel own takeback", action: "Takeback", intent: "cancel", flag: "takeback_offered_by_you",
                control: "cancelTakebackButton", confirm: false, accept: false}
        ]
    }

    function test_offerButtonsSendTheDisplayedIntent(row) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot[row.flag] = true
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, row.control)
        verify(control && control.visible)
        var button = row.confirm ? findChild(control, "confirmActionPrimary") : control
        var count = endpoint.sentMessages.length
        button.clicked()
        if (row.confirm) {
            compare(endpoint.sentMessages.length, count)
            button.clicked()
        }
        compare(endpoint.sentMessages.length, count + 1)
        var request = endpoint.sentMessages[count]
        compare(request.type, row.action + "Action")
        compare(request.expected_game_id, "selected")
        compare(request.expected_position_id, 42)
        compare(request.offer_intent, row.intent)
        compare(request.accept, row.accept)
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: row.action,
                        request_id: request.request_id, message: "Offer changed."})
        compare(board.pendingGameAction, "")
        // An offer still open is named first; the refusal follows it.
        var open = row.flag === "draw_offered_by_opponent" ? "Draw offered · "
            : row.flag === "takeback_offered_by_opponent" ? "Takeback offered · " : ""
        compare(board.topStatusText(), open + "Offer changed.")
    }

    // A draw offer or decline whose answer was lost may have gone: a board
    // that shows it went takes the failure back, and one that showed it
    // already leaves none.
    function test_aLostDrawAnswerThatWentIsNoFailure_data() {
        var offer = {intent: "offer", flag: "can_offer_draw", control: "drawOfferAction", confirm: true}
        var decline = {intent: "decline", flag: "draw_offered_by_opponent", control: "declineDrawButton", confirm: false}
        return [
            Object.assign({tag: "offer shown after", when: "after"}, offer),
            Object.assign({tag: "offer shown before", when: "before"}, offer),
            Object.assign({tag: "offer never shown", when: "never"}, offer),
            Object.assign({tag: "decline shown after", when: "after"}, decline),
            Object.assign({tag: "decline shown before", when: "before"}, decline),
            Object.assign({tag: "decline never shown", when: "never"}, decline)
        ]
    }

    function test_aLostDrawAnswerThatWentIsNoFailure(row) {
        var lost = "The connection to Lichess failed. Try again."
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot[row.flag] = true
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, row.control)
        var button = row.confirm ? findChild(control, "confirmActionPrimary") : control
        var count = endpoint.sentMessages.length
        button.clicked()
        if (row.confirm) button.clicked()
        var request = endpoint.sentMessages[count]
        compare(request.offer_intent, row.intent)
        var later = Object.assign({}, snapshot, {white_time_ms: 299000})
        if (row.intent === "offer") later.draw_offered_by_you = true
        else later.draw_offered_by_opponent = false
        if (row.when === "before") endpoint.reply(later)
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Draw",
                        request_id: request.request_id, message: lost, outcome_unknown: true})
        if (row.when === "before") {
            compare(board.boardNotice, null)
            return
        }
        compare(board.boardNotice.text, lost)
        if (row.when === "never") {
            endpoint.reply(Object.assign({}, snapshot, {white_time_ms: 299000}))
            compare(board.boardNotice.text, lost, "it did not go: try again")
            return
        }
        endpoint.reply(later)
        compare(board.boardNotice, null)
    }

    // A failure beside an open offer is named after the offer, and Accept
    // and Decline keep their width at the right, leaving the status 364 px
    // on the 954 px canvas. Its end says what to do, so it shows whole, at
    // the caption size at least.
    function test_aFailureBesideAnOpenOfferShowsWhole_data() {
        return [
            {tag: "draw", action: "Draw", flag: "draw_offered_by_opponent", control: "declineDrawButton", offer: "Draw offered"},
            {tag: "takeback", action: "Takeback", flag: "takeback_offered_by_opponent", control: "declineTakebackButton", offer: "Takeback offered"}
        ]
    }

    function test_aFailureBesideAnOpenOfferShowsWhole(row) {
        var lost = "The connection to Lichess failed. Try again."
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot[row.flag] = true
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, row.control)
        verify(control && control.visible)
        var count = endpoint.sentMessages.length
        control.clicked()
        var request = endpoint.sentMessages[count]
        compare(request.offer_intent, "decline")
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: row.action,
                        request_id: request.request_id, message: lost})
        board.showGameActions = false
        var bar = findChild(board, "topPlayerBar")
        compare(bar.statusText, row.offer + " · " + lost)
        verify(findChild(board, "offerResponse").visible)
        var status = findChild(bar, "playerStatusText")
        verify(waitForRendering(status))
        verify(!status.truncated, status.text + " is cut short in " + status.width + " px")
        verify(status.fontInfo.pixelSize >= status.minimumPixelSize)
        verify(status.contentHeight <= status.height, status.contentHeight + " > " + status.height)
    }

    // Lichess takes a move back against Stockfish at once, so the button
    // says what happens rather than offering; the request is the same.
    function test_aComputerOpponentsTakebackSaysItTakesTheMoveBack() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot.can_offer_takeback = true
        snapshot.opponent_player = {name: "Stockfish level 3", ai_level: 3}
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, "offerTakebackButton")
        verify(control && control.visible)
        compare(control.text, "Take back move")
        var count = endpoint.sentMessages.length
        control.clicked()
        compare(endpoint.sentMessages[count].type, "TakebackAction")
        compare(endpoint.sentMessages[count].offer_intent, "offer")
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                        request_id: endpoint.sentMessages[count].request_id, message: "Offer changed."})
        board.showGameActions = false

        snapshot.opponent_player = {id: "rival", name: "Rival"}
        endpoint.reply(snapshot)
        board.showGameActions = true
        compare(findChild(board, "offerTakebackButton").text, "Offer takeback")

        // Lichess's weakest computer is level 1: it takes the move back too.
        snapshot.opponent_player = {name: "Stockfish level 1", ai_level: 1}
        endpoint.reply(snapshot)
        compare(findChild(board, "offerTakebackButton").text, "Take back move")
    }

    function test_reconnectDisarmsAnOldDrawConfirmation() {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 42
        snapshot.draw_offered_by_opponent = true
        endpoint.reply(snapshot)
        board.showGameActions = true
        var control = findChild(board, "acceptDrawAction")
        var button = findChild(control, "confirmActionPrimary")
        button.clicked()
        compare(button.text, "Confirm draw")

        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        verify(!control.visible)
        compare(control.armLevel, 0)
        var count = endpoint.sentMessages.length
        board.requestOfferAction("Draw", "accept")
        compare(endpoint.sentMessages.length, count)

        snapshot.game_stream_connected = true
        endpoint.reply(snapshot)
        verify(control.visible)
        compare(button.text, "Accept draw")
    }

    function test_newPositionIdForTheSameLineClosesAnOldDraft() {
        var snapshot = state([start], [], "white")
        snapshot.position_id = 4294967293
        snapshot.legal_moves = [{from: "e2", to: "e4", promotion: null}]
        endpoint.reply(snapshot)
        board.moveConfirmation = true
        board.onSquareTapped("e2")
        board.onSquareTapped("e4")
        verify(board.pendingMoveConfirmation !== null)
        var history = board.positionHistory
        endpoint.reply(snapshot)
        verify(board.pendingMoveConfirmation !== null)

        snapshot.position_id += 1
        endpoint.reply(snapshot)
        compare(board.pendingMoveConfirmation, null)
        verify(board.positionHistory === history)
        board.confirmPendingMove()
        compare(sentMoves().length, 0)

        board.onSquareTapped("e2")
        board.onSquareTapped("e4")
        board.confirmPendingMove()
        compare(sentMoves().length, 1)
        compare(sentMoves()[0].expected_position_id, 4294967294)
    }

    // The notice names the squares with an en dash, the app's move range.
    function test_aBlockedPremoveSaysWhichMoveWasCanceled() {
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        endpoint.reply(state([start, afterE4], ["e4"], "black"))
        board.premovesEnabled = true
        board.onBoardGesture("e4", "e5")
        verify(board.pendingPremove !== null)
        var blocked = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        blocked.legal_moves = [{from: "g1", to: "f3"}, {from: "d2", to: "d4"}]
        endpoint.reply(blocked)
        compare(board.pendingPremove, null)
        compare(sentMoves().length, 0)
        compare(board.statusText, "Premove canceled: e4\u2013e5 is no longer legal.")
    }

    // A premove's piece picker stays open through the opponent's move, as
    // lichess's does, and the piece chosen then plays the move if it is still
    // legal; otherwise the premove is canceled like any other.
    function test_aPremovePromotionPickerOutlastsTheOpponentsMove_data() {
        return [{tag: "still legal", legal: true},
                {tag: "no longer legal", legal: false}]
    }

    function test_aPremovePromotionPickerOutlastsTheOpponentsMove(row) {
        var promotion = "7k/P7/8/8/8/8/8/4K3 b - - 0 1"
        var before = state([promotion], [], "black")
        before.position_id = 30
        endpoint.reply(before)
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        verify(loader.item !== null)
        verify(board.pendingPromotion.premove)

        var advanced = state([promotion, "6k1/P7/8/8/8/8/8/4K3 w - - 1 2"], ["Kg8"], "white")
        advanced.position_id = 31
        advanced.legal_moves = row.legal ? [{from: "a7", to: "a8", promotion: "n"},
                                            {from: "a7", to: "a8", promotion: "q"}]
                                         : [{from: "e1", to: "e2", promotion: null}]
        endpoint.reply(advanced)
        verify(loader.item !== null)
        compare(board.pendingPremove, null)
        compare(sentMoves().length, 0)

        loader.item.chosen("n")
        compare(loader.item, null)
        compare(board.pendingPremove, null)
        if (row.legal) {
            compare(sentMoves().length, 1)
            compare([sentMoves()[0].from, sentMoves()[0].to, sentMoves()[0].promotion], ["a7", "a8", "n"])
            compare(sentMoves()[0].expected_position_id, 31)
        } else {
            compare(sentMoves().length, 0)
            compare(board.statusText, "Premove canceled: a7\u2013a8 is no longer legal.")
        }
    }

    // After a declined takeback Lichess takes no other proposal for a while.
    // The backend hides the action and sends no board when the wait lapses,
    // so the board brings it back then, unless a newer board has spoken.
    function test_aTakebackWaitLapsesOnTheBoard_data() {
        return [{tag: "the wait lapses", back: true},
                {tag: "the opponent moves meanwhile", moved: true},
                {tag: "the same position says no again", again: true},
                {tag: "the game ends meanwhile", ended: true}]
    }

    function test_aTakebackWaitLapsesOnTheBoard(row) {
        var waiting = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        waiting.position_id = 5
        waiting.can_offer_takeback = false
        waiting.takeback_available_in_ms = 150
        endpoint.reply(waiting)
        verify(!board.canOfferTakeback)
        if (row.moved) {
            var moved = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
            moved.position_id = 7
            endpoint.reply(moved)
        } else if (row.again) {
            var refused = Object.assign({}, waiting)
            delete refused.takeback_available_in_ms
            endpoint.reply(refused)
        } else if (row.ended) {
            endpoint.finishGame("selected", "draw", "Agreement")
        }
        if (row.back) {
            tryCompare(board, "canOfferTakeback", true, 3000)
        } else {
            wait(400)
            verify(!board.canOfferTakeback)
        }
    }

    // Lichess tells the proposer their takeback was declined (lila
    // Takebacker.no). The board reads it from our proposal giving way to the
    // wait Lichess starts only after a decline, and keeps the live line first.
    // The opponent's move declines it too (lila MovePlayer); our own move
    // leaves it standing. Lichess starts that wait when we cancel it too: no
    // decline then.
    function test_aDeclinedTakebackIsSaidOnTheStatusLine_data() {
        return [{tag: "declined", said: true},
                // The backend rounds the wait down: 0 is its last millisecond.
                {tag: "declined, the wait in its last millisecond", said: true, lastMillisecond: true},
                // A proposal made elsewhere (lichess.org, another device)
                // after this board showed none is ours all the same.
                {tag: "declined, proposed elsewhere after a board without it", said: true, before: true},
                {tag: "declined, seen with the opponent's next move on a reconnect", said: true, moved: true},
                // Offered from Game actions: Cancel is offered once its board
                // shows it, and the decline is still the opponent's.
                {tag: "declined, offered from Game actions", said: true, button: true},
                {tag: "accepted", accepted: true},
                {tag: "still standing", standing: true},
                {tag: "withdrawn, with no wait", withdrawn: true},
                {tag: "the game ends with it", ended: true},
                {tag: "your own move and the reply, on a reconnect", said: true, ownMove: true},
                {tag: "it stands through your own move; the reply declines it", said: true, ownMove: true,
                 stands: true},
                {tag: "the reply's own frame still shows it; Lichess's decline frame follows", said: true,
                 ownMove: true, stands: true, replyFrame: true},
                {tag: "you cancel it, its answer first", cancel: "answerFirst"},
                {tag: "you cancel it, the board first", cancel: "boardFirst"},
                {tag: "your cancel refused, then declined", cancel: "refused", said: true},
                // The decline's board comes first; the backend then refuses
                // the cancel, which had nothing left to cancel.
                {tag: "declined, then your cancel refused", cancel: "boardFirstRefused", said: true}]
    }

    function test_aDeclinedTakebackIsSaidOnTheStatusLine(row) {
        var proposing = row.moved
            ? state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
            : state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        if (row.before) {
            endpoint.reply(Object.assign({}, proposing, {position_id: 4}))
            verify(!board.takebackOfferedByYou)
        }
        if (row.button) {
            endpoint.reply(Object.assign({}, proposing, {position_id: 4, can_offer_takeback: true}))
            board.requestOfferAction("Takeback", "offer")
            compare(sentTakebacks().length, 1)
            compare(sentTakebacks()[0].offer_intent, "offer")
            answerTakeback(false)
        }
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        verify(board.takebackOfferedByYou)
        if (row.button) {
            var cancelButton = openCancelButton()
            verify(cancelButton.visible && cancelButton.enabled)
            board.showGameActions = false
        }
        if (row.cancel) {
            board.requestOfferAction("Takeback", "cancel")
            compare(sentTakebacks().length, 1)
            compare(sentTakebacks()[0].offer_intent, "cancel")
            if (row.cancel === "answerFirst" || row.cancel === "refused") answerTakeback(row.cancel === "refused")
        }
        var next = Object.assign({}, proposing, {takeback_offered_by_you: false})
        if (row.moved) {
            next = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
            next.position_id = 7
        } else if (row.ownMove) {
            if (row.stands) {
                // The backend's board for the move it played, then Lichess's
                // echo, both with the proposal on.
                var played = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
                played.position_id = 6
                played.takeback_offered_by_you = true
                endpoint.reply(played)
                endpoint.reply(Object.assign({}, played, {from_game_stream: true}))
                verify(board.takebackOfferedByYou)
                compare(board.topStatusText(), "Waiting for opponent")
            }
            next = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
            next.position_id = 7
            next.from_game_stream = true
        } else if (row.accepted) {
            next = state([start, afterE4], ["e4"], "black")
            next.position_id = 6
        } else if (row.standing) {
            next.takeback_offered_by_you = true
        } else if (row.ended) {
            next.outcome = {result: "0-1", reason: "Resignation"}
        }
        if (!row.accepted && !row.standing && !row.withdrawn) next.takeback_available_in_ms = 10000
        if (row.lastMillisecond) next.takeback_available_in_ms = 0
        if (row.replyFrame) {
            // lila builds the move's frame before declining (MovePlayer).
            var replied = Object.assign({}, next, {takeback_offered_by_you: true})
            delete replied.takeback_available_in_ms
            endpoint.reply(replied)
            verify(board.takebackOfferedByYou)
            verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
        }
        endpoint.reply(next)
        if (row.cancel === "boardFirst") answerTakeback(false)
        if (row.cancel === "boardFirstRefused") {
            verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
            answerTakeback(true)
        }
        if (!row.said) {
            verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
            return
        }
        compare(board.topStatusText(), "Your move · Takeback declined")
        // A later board of the same position keeps it; the remaining wait
        // alone does not say it again once the position moves on.
        var later = Object.assign({}, next, {takeback_available_in_ms: 9000})
        endpoint.reply(later)
        compare(board.topStatusText(), "Your move · Takeback declined")
        var moved = state([start, afterE4, afterE5, afterNf3, afterNc6, afterNc6.replace(" w ", " b ")],
                          ["e4", "e5", "Nf3", "Nc6", "Bb5"], "black")
        moved.fen = "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"
        moved.position_history = [start, afterE4, afterE5, afterNf3, afterNc6, moved.fen]
        moved.position_id = 9
        moved.takeback_available_in_ms = 8000
        endpoint.reply(moved)
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // The opponent's move declines our proposal, and a premove fires on
    // that board: the decline is drawn with our move and stays until the
    // opponent's next move, rather than going before it is ever shown.
    function test_aDeclineStaysThroughAPremove() {
        var proposing = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.premovesEnabled = true
        board.onBoardGesture("d2", "d4")
        verify(board.pendingPremove !== null)

        var declined = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        declined.position_id = 6
        declined.takeback_available_in_ms = 10000
        declined.legal_moves = [{from: "d2", to: "d4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(declined)
        compare(sentMoves().length, 1)
        verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())

        var afterD4 = "r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3"
        var played = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4], ["e4", "e5", "Nf3", "Nc6", "d4"],
                           "black")
        played.position_id = 7
        played.takeback_available_in_ms = 9000
        played.resolved_move_request_id = sentMoves()[0].request_id
        endpoint.reply(played)
        compare(board.topStatusText(), "Waiting for opponent · Takeback declined")
        // The backend's echo of the same position keeps it.
        endpoint.reply(Object.assign({}, played, {from_game_stream: true, resolved_move_request_id: undefined}))
        compare(board.topStatusText(), "Waiting for opponent · Takeback declined")

        var afterExd4 = "r1bqkbnr/pppp1ppp/2n5/8/3pP3/5N2/PPP2PPP/RNBQKB1R w KQkq - 0 4"
        var replied = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4, afterExd4],
                            ["e4", "e5", "Nf3", "Nc6", "d4", "exd4"], "white")
        replied.position_id = 8
        replied.takeback_available_in_ms = 8000
        endpoint.reply(replied)
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // The premove's first board already has the opponent's reply (a
    // reconnect's snapshot with both moves): the decline goes with it.
    function test_aDeclineGoesWhenThePremovesFirstBoardIsTheirReply() {
        var proposing = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.premovesEnabled = true
        board.onBoardGesture("d2", "d4")
        var declined = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        declined.position_id = 6
        declined.takeback_available_in_ms = 10000
        declined.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        endpoint.reply(declined)
        compare(sentMoves().length, 1)
        verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())
        var afterD4 = "r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3"
        var afterExd4 = "r1bqkbnr/pppp1ppp/2n5/8/3pP3/5N2/PPP2PPP/RNBQKB1R w KQkq - 0 4"
        var replied = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4, afterExd4],
                            ["e4", "e5", "Nf3", "Nc6", "d4", "exd4"], "white")
        replied.position_id = 8
        replied.takeback_available_in_ms = 8000
        replied.from_game_stream = true
        replied.resolved_move_request_id = sentMoves()[0].request_id
        endpoint.reply(replied)
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // A move made by hand after the decline was shown ends it, as before.
    function test_aDeclineGoesWithAMoveMadeByHand() {
        var proposing = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        var declined = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        declined.position_id = 6
        declined.takeback_available_in_ms = 10000
        declined.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        endpoint.reply(declined)
        verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())
        verify(board.submitMove("d2", "d4", null))
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // A decline told while a move of ours is still out stays through that
    // move's own board, until the opponent's reply: lila sends the declining
    // move's frame first and its decline frame after it, a premove can go on
    // the first; a cancel refused after the opponent's no settles (and fires
    // a held premove) before the decline is told; a move made by hand can go
    // before the decline frame. Told on our move's own board, it goes with
    // their reply.
    function test_aDeclineToldWhileOurMoveIsOutStaysThroughIt_data() {
        return [{tag: "decline frame after the premove went", premove: true},
                {tag: "cancel refused after the opponent's no", premove: true, cancel: true},
                {tag: "decline frame after a move made by hand"},
                {tag: "decline told on our move's own board", onOwnBoard: true},
                {tag: "decline frame after the premove went, then a reconnect", premove: true, reconnect: true}]
    }

    function test_aDeclineToldWhileOurMoveIsOutStaysThroughIt(row) {
        var afterD4 = "r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3"
        var afterExd4 = "r1bqkbnr/pppp1ppp/2n5/8/3pP3/5N2/PPP2PPP/RNBQKB1R w KQkq - 0 4"
        var proposing = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        if (row.premove) {
            board.premovesEnabled = true
            board.onBoardGesture("d2", "d4")
            verify(board.pendingPremove !== null)
        }
        if (row.cancel) {
            board.requestOfferAction("Takeback", "cancel")
            compare(sentTakebacks().length, 1)
        }
        var moveFrame = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        moveFrame.position_id = 6
        moveFrame.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        if (row.cancel) {
            // The opponent's move declined ours; the cancel is still out.
            moveFrame.takeback_available_in_ms = 10000
            endpoint.reply(moveFrame)
            compare(sentMoves().length, 0)
            endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                            request_id: sentTakebacks()[0].request_id, message: "Board changed."})
            compare(sentMoves().length, 1)
        } else {
            moveFrame.takeback_offered_by_you = true
            endpoint.reply(moveFrame)
            if (!row.premove) verify(board.submitMove("d2", "d4", null))
            compare(sentMoves().length, 1)
            verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
            if (!row.onOwnBoard)
                endpoint.reply(Object.assign({}, moveFrame, {takeback_offered_by_you: false,
                                                             takeback_available_in_ms: 10000}))
        }
        if (!row.onOwnBoard)
            verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())

        var played = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4], ["e4", "e5", "Nf3", "Nc6", "d4"],
                           "black")
        played.position_id = 7
        played.takeback_available_in_ms = row.onOwnBoard ? 10000 : 9000
        played.resolved_move_request_id = sentMoves()[0].request_id
        endpoint.reply(played)
        compare(board.topStatusText(), "Waiting for opponent · Takeback declined")
        if (row.onOwnBoard || row.reconnect) {
            // Bound to that position as any notice: a new identity for it
            // (a reconnect's snapshot) takes it, once our move's own board
            // has been drawn.
            endpoint.reply(Object.assign({}, played, {position_id: 8, resolved_move_request_id: undefined}))
            verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
            return
        }

        var replied = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4, afterExd4],
                            ["e4", "e5", "Nf3", "Nc6", "d4", "exd4"], "white")
        replied.position_id = 8
        replied.takeback_available_in_ms = 8000
        endpoint.reply(replied)
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // A snapshot that names no side of ours cannot tell our move's board
    // from the opponent's: a decline kept through our move goes with it.
    function test_aKeptDeclineGoesWithABoardOfNoKnownSide() {
        var afterD4 = "r1bqkbnr/pppp1ppp/2n5/4p3/3PP3/5N2/PPP2PPP/RNBQKB1R b KQkq - 0 3"
        var afterExd4 = "r1bqkbnr/pppp1ppp/2n5/8/3pP3/5N2/PPP2PPP/RNBQKB1R w KQkq - 0 4"
        var proposing = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.premovesEnabled = true
        board.onBoardGesture("d2", "d4")
        var declined = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        declined.position_id = 6
        declined.takeback_available_in_ms = 10000
        declined.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        endpoint.reply(declined)
        compare(sentMoves().length, 1)
        verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())
        var snapshot = state([start, afterE4, afterE5, afterNf3, afterNc6, afterD4, afterExd4],
                             ["e4", "e5", "Nf3", "Nc6", "d4", "exd4"], "black")
        snapshot.position_id = 8
        snapshot.your_color = undefined
        snapshot.takeback_available_in_ms = 8000
        snapshot.resolved_move_request_id = sentMoves()[0].request_id
        endpoint.reply(snapshot)
        compare(board.boardNotice, null)
    }

    // A cancel answered as done: Lichess has withdrawn our proposal, and
    // only its board is still to come. Cancel is not offered again (a
    // second one has nothing to cancel), and that board is no decline.
    function test_aDoneCancelIsNotOfferedAgainBeforeItsBoard() {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        var cancelButton = openCancelButton()
        verify(cancelButton.visible && cancelButton.enabled)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback",
                        request_id: sentTakebacks()[0].request_id})
        compare(board.pendingActionRequest, null)
        cancelButton = openCancelButton()
        verify(cancelButton.visible)
        verify(!cancelButton.enabled)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        // A board from before the cancel landed still shows ours.
        endpoint.reply(Object.assign({}, proposing, {takeback_available_in_ms: undefined}))
        verify(!cancelButton.enabled)
        endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false, takeback_available_in_ms: 10000}))
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
        compare(board.takebackGoneBeforeCancel, null)
        verify(!board.takebackWithdrawalAnswered)
        // A new proposal can be canceled again.
        endpoint.reply(Object.assign({}, proposing, {position_id: 6, takeback_offered_by_you: true}))
        verify(cancelButton.visible && cancelButton.enabled)
        board.showGameActions = false
    }

    // Our cancel answers no offer of the opponent's: one they make on its
    // board takes an answer at once.
    function test_anOfferAfterOurCancelTakesAnAnswer() {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback",
                        request_id: sentTakebacks()[0].request_id})
        endpoint.reply(Object.assign({}, proposing, {position_id: 6, takeback_offered_by_you: false,
                                                     takeback_offered_by_opponent: true}))
        verify(board.takebackOfferedByOpponent)
        verify(!board.takebackOfferStale)
        var accept = findChild(board, "offerAcceptButton")
        verify(accept.visible && accept.enabled)
        verify(findChild(board, "offerDeclineButton").enabled)
        board.respondToOffer("accept")
        compare(sentTakebacks().length, 2)
    }

    // A cancel whose answer was lost may not have reached Lichess: while the
    // board still shows our proposal, Cancel is offered again.
    function test_aLostCancelIsOfferedAgain() {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                        request_id: sentTakebacks()[0].request_id, message: "Lichess didn't answer in time.",
                        outcome_unknown: true})
        compare(board.pendingActionRequest, null)
        endpoint.reply(Object.assign({}, proposing, {position_id: 6}))
        var cancelButton = openCancelButton()
        verify(cancelButton.visible && cancelButton.enabled)
        cancelButton.clicked()
        compare(sentTakebacks().length, 2)
        compare(sentTakebacks()[1].offer_intent, "cancel")
        board.showGameActions = false
    }

    // Another offer sent while our takeback stands withdraws nothing: the
    // opponent's no to the takeback is still said.
    function test_aDrawOfferLeavesTheTakebacksDeclineSaid() {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        proposing.can_offer_draw = true
        endpoint.reply(proposing)
        board.showGameActions = true
        board.requestOfferAction("Draw", "offer")
        verify(!board.showGameActions, "Game actions closes once an action is sent")
        var draws = endpoint.sentMessages.filter(function(message) { return message.type === "DrawAction" })
        compare(draws.length, 1)
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Draw",
                        request_id: draws[0].request_id})
        verify(!board.takebackWithdrawnByYou)
        endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false, can_offer_draw: false,
                                                     draw_offered_by_you: true, takeback_available_in_ms: 10000}))
        verify(board.topStatusText().indexOf("Takeback declined") >= 0, board.topStatusText())
    }

    function openCancelButton() {
        board.showGameActions = true
        var loader = findChild(board, "gameActionsLoader")
        tryVerify(function() { return loader.item !== null })
        return findChild(loader.item, "cancelTakebackButton")
    }

    // A cancel resumed on a board opened while it was out (no intent told,
    // `accept: false`) withdraws our proposal: its board is no decline. If
    // Lichess then refuses it, the opponent's no came first, as for a cancel
    // sent from this board.
    function test_aResumedCancelIsNoDecline_data() {
        return [{tag: "its board"}, {tag: "refused after the opponent's no", refused: true}]
    }

    function test_aResumedCancelIsNoDecline(row) {
        var resumed = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        resumed.position_id = 5
        resumed.takeback_offered_by_you = true
        resumed.pending_game_action = {action: "Takeback", request_id: 4, accept: false}
        endpoint.reply(resumed)
        verify(board.takebackWithdrawnByYou)
        endpoint.reply(Object.assign({}, resumed, {pending_game_action: undefined, takeback_offered_by_you: false,
                                                   takeback_available_in_ms: 10000}))
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
        if (!row.refused) return
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback", request_id: 4,
                        message: "Offer changed."})
        compare(board.topStatusText(), "Your move · Takeback declined")
    }

    // Our cancel's answer comes first (completed, or lost), then Lichess's
    // board for it: ours gone, with the wait it starts. A later Takeback
    // request at that position, refused for its own reason, says no decline.
    function test_aLaterTakebackRefusalSaysNoDecline_data() {
        return [{tag: "cancel completed; a later decline of theirs refused", first: "completed", later: "decline"},
                {tag: "cancel lost; a later decline of theirs refused", first: "lost", later: "decline"},
                {tag: "cancel completed; a later offer held by a wait", first: "completed", later: "offer"}]
    }

    function test_aLaterTakebackRefusalSaysNoDecline(row) {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        endpoint.reply({type: row.first === "completed" ? "GameActionCompleted" : "GameActionFailed",
                        game_id: "selected", action: "Takeback", request_id: sentTakebacks()[0].request_id,
                        message: "Lichess didn't answer in time.", outcome_unknown: row.first === "lost"})
        compare(board.pendingActionRequest, null)
        endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false, takeback_available_in_ms: 10000}))
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
        compare(board.takebackGoneBeforeCancel, null)
        if (row.later === "decline") {
            endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false,
                                                         takeback_offered_by_opponent: true,
                                                         takeback_available_in_ms: 9000}))
            verify(board.takebackOfferedByOpponent)
            board.requestOfferAction("Takeback", "decline")
        } else {
            endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false, can_offer_takeback: true}))
            board.requestOfferAction("Takeback", "offer")
        }
        compare(sentTakebacks().length, 2)
        var failure = {type: "GameActionFailed", game_id: "selected", action: "Takeback",
                       request_id: sentTakebacks()[1].request_id, message: "Offer changed."}
        if (row.later === "offer") {
            failure.message = "Lichess is limiting game actions."
            failure.retry_after_ms = 30000
            failure.wait_reason = "rate_limited"
        }
        endpoint.reply(failure)
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
    }

    // A cancel refused once the position has moved on, or one whose answer
    // was lost, says no decline: the refusal's own words stand.
    function test_aLateCancelRefusalSaysNoDecline_data() {
        return [{tag: "after the position moved", moved: true, notice: "Offer changed."},
                {tag: "its answer lost", lost: true, notice: "Lichess didn't answer in time."}]
    }

    function test_aLateCancelRefusalSaysNoDecline(row) {
        var proposing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        proposing.position_id = 5
        proposing.takeback_offered_by_you = true
        endpoint.reply(proposing)
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        endpoint.reply(Object.assign({}, proposing, {takeback_offered_by_you: false, takeback_available_in_ms: 10000}))
        verify(!board.takebackOfferedByYou)
        if (row.moved) {
            var moved = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
            moved.position_id = 6
            moved.takeback_available_in_ms = 9000
            endpoint.reply(moved)
        }
        var sent = sentTakebacks()
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                        request_id: sent[0].request_id, message: row.notice, outcome_unknown: row.lost === true})
        verify(board.topStatusText().indexOf("Takeback declined") === -1, board.topStatusText())
        compare(board.takebackGoneBeforeCancel, null)
    }

    // A move the opponent's reply does not continue closes the picker.
    function test_aPremovePromotionPickerClosesOnARewrite() {
        var promotion = "7k/P7/8/8/8/8/8/4K3 b - - 0 1"
        endpoint.reply(state([promotion], [], "black"))
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        verify(loader.item !== null)
        var other = "6k1/8/8/8/8/8/8/4K3 w - - 1 2"
        endpoint.reply(state([other], [], "white"))
        compare(loader.item, null)
        compare(sentMoves().length, 0)
    }

    // The piece picker for a premove replaces the queued premove as it opens,
    // as chessground sets the premove before lila's picker shows, so Cancel
    // leaves nothing queued.
    function test_aPremovePromotionReplacesThePreviousPremove() {
        var fen = "7k/P7/8/8/8/8/8/4K3 b - - 0 1"
        endpoint.reply(state([fen], [], "black"))
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("e1")
        board.onSquareTapped("f1")
        verify(board.pendingPremove !== null)

        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        compare(board.pendingPremove, null)
        var cancel = findChild(loader.item, "promotionCancelButton")
        verify(cancel && waitForRendering(cancel))
        mouseClick(cancel, cancel.width / 2, cancel.height / 2)
        compare(loader.item, null)
        compare(board.selectedSquare, "")
        compare(board.pendingPremove, null)

        var after = state([fen, "6k1/P7/8/8/8/8/8/4K3 w - - 1 2"], ["Kg8"], "white")
        after.legal_moves = [{from: "e1", to: "f1", promotion: null}]
        endpoint.reply(after)
        compare(sentMoves().length, 0)
    }

    // lichess's autoQueen choices: a premove promotes to a queen under "When
    // premoving" and "Always"; a move on your turn only under "Always".
    function test_autoQueenFollowsLichesssChoice_data() {
        return [
            {tag: "never, premove", choice: "never", premove: true, picker: true},
            {tag: "when premoving, premove", choice: "premove", premove: true, picker: false},
            {tag: "always, premove", choice: "always", premove: true, picker: false},
            {tag: "never, your turn", choice: "never", premove: false, picker: true},
            {tag: "when premoving, your turn", choice: "premove", premove: false, picker: true},
            {tag: "always, your turn", choice: "always", premove: false, picker: false}
        ]
    }

    function test_autoQueenFollowsLichesssChoice(row) {
        var fen = row.premove ? "7k/P7/8/8/8/8/8/4K3 b - - 0 1" : "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var snapshot = state([fen], [], row.premove ? "black" : "white")
        if (!row.premove) snapshot.legal_moves = [{from: "a7", to: "a8", promotion: "n"},
                                                  {from: "a7", to: "a8", promotion: "q"}]
        endpoint.reply(snapshot)
        board.premovesEnabled = true
        board.autoQueen = row.choice
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        compare(board.pendingPromotion !== null, row.picker)
        if (row.picker) return
        if (row.premove) {
            compare([board.pendingPremove.from, board.pendingPremove.to, board.pendingPremove.promotion],
                    ["a7", "a8", "q"])
        } else {
            compare(sentMoves().length, 1)
            compare(sentMoves()[0].promotion, "q")
        }
    }

    // Saved from Settings, the choice reaches the board. Lichess's defaults
    // (auto-queen when premoving, premoves on) hold until a choice is saved.
    function test_theAutoQueenChoiceReachesTheBoard() {
        compare(appRoot.autoQueen, "premove")
        compare(board.autoQueen, "premove")
        compare(board.premovesEnabled, true)
        appRoot.setAutoQueen("always")
        var save = endpoint.sentMessages.filter(function(message) { return message.type === "SaveSettings" }).pop()
        compare(save.auto_queen, "always")
        verify(!save.hasOwnProperty("auto_queen_promotion"))
        compare(board.autoQueen, "always")
        endpoint.reply({type: "SettingsState", request_id: save.request_id, auto_queen: "never"})
        compare(board.autoQueen, "never")
        compare(board.premovesEnabled, true, "a backend that names no premove choice keeps them on")
        // An older backend's switch reads as its choice.
        appRoot.setAutoQueen("premove")
        save = endpoint.sentMessages.filter(function(message) { return message.type === "SaveSettings" }).pop()
        endpoint.reply({type: "SettingsState", request_id: save.request_id, auto_queen_promotion: true})
        compare(board.autoQueen, "always")
        appRoot.setAutoQueen("never")
        save = endpoint.sentMessages.filter(function(message) { return message.type === "SaveSettings" }).pop()
        endpoint.reply({type: "SettingsState", request_id: save.request_id, auto_queen: "sometimes"})
        compare(board.autoQueen, "premove")
    }

    function test_promotionClosesWhenItsMoveBecomesUnavailable_data() {
        return [{tag: "end of game", gameOver: true},
                {tag: "premoves disabled", gameOver: false}]
    }

    function test_promotionClosesWhenItsMoveBecomesUnavailable(row) {
        var fen = "7k/P7/8/8/8/8/8/4K3 b - - 0 1"
        endpoint.reply(state([fen], [], "black"))
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        verify(loader.item !== null)
        if (row.gameOver) {
            endpoint.finishGame("selected", "draw", "Agreement")
        } else {
            board.premovesEnabled = false
        }
        compare(loader.item, null)
        compare(board.pendingPremove, null)
        compare(sentMoves().length, 0)
    }

    function test_premoveNeedsTheNextPlyOnTheSameLine_data() {
        return [
            {tag: "incremental advance", append: true, full: false, send: true},
            // Going back drops the premove, as lila's jump does.
            {tag: "linked premove dropped by viewing history", append: true, historical: true,
                predecessor: 100},
            {tag: "linked advance with omitted history", append: true, omitted: true, predecessor: 100, send: true},
            // A firing premove is sent unconfirmed, as lila sends it.
            {tag: "linked advance under move confirmation", append: true, omitted: true,
                predecessor: 100, confirm: true, send: true},
            {tag: "linked advance with an illegal premove", append: true, omitted: true, predecessor: 100, illegal: true},
            {tag: "linked terminal position", append: true, omitted: true, predecessor: 100, terminal: true},
            {tag: "unlinked advance with omitted history", append: true, omitted: true, predecessor: 101},
            {tag: "legacy advance with omitted history", append: true, omitted: true},
            {tag: "full reconnect advances one ply", append: false, full: true, send: true},
            {tag: "full takeback still permits same move", append: false, full: true, send: false}
        ]
    }

    function test_premoveNeedsTheNextPlyOnTheSameLine(row) {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        var before = state(line, moves, "black")
        before.position_id = 100
        if (row.omitted) {
            delete before.position_history
            delete before.move_history
            before.omitted_history_initial_fen = start
        }
        endpoint.reply(before)
        compare(board.moveHistoryIncomplete, row.omitted === true)
        board.premovesEnabled = true
        board.moveConfirmation = row.confirm === true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        verify(board.pendingPremove !== null)
        before.black_time_ms = 299000
        endpoint.reply(before)
        verify(board.pendingPremove !== null)
        compare(sentMoves().length, 0)
        if (row.historical) {
            board.showHistoryPosition(1)
            verify(board.viewingHistory)
            compare(board.pendingPremove, null)
        }

        if (row.full) endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        var after = (row.append || row.send)
            ? state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
            : state(line.slice(0, -1), moves.slice(0, -1), "white")
        after.position_id = row.omitted && row.predecessor === undefined ? 101 : 104
        after.legal_moves = row.illegal || row.terminal ? [] : [{from: "d2", to: "d4", promotion: null}]
        if (row.append) {
            delete after.position_history
            delete after.move_history
            after.appended_move = "Nc6"
            if (row.predecessor !== undefined) after.previous_position_id = row.predecessor
        } else {
            after.game_stream_connected = true
        }
        if (row.terminal) after.outcome = {result: "white", reason: "Resignation"}
        endpoint.reply(after)
        compare(board.pendingPremove, null)
        compare(board.moveHistoryIncomplete, row.omitted === true)
        if (row.omitted) compare(board.moveHistory, [])
        if (row.terminal) verify(board.gameOver && !board.moveInputAvailable)
        if (row.illegal) verify(board.boardNotice.text.indexOf("no longer legal") >= 0)
        if (row.historical) {
            verify(board.viewingHistory)
            compare(board.fen, afterE4)
        }
        if (row.confirm) compare(board.pendingMoveConfirmation, null)
        compare(sentMoves().length, row.send ? 1 : 0)
        if (row.send) {
            compare(sentMoves()[0].to, "d4")
            compare(sentMoves()[0].expected_position_id, 104)
        }
    }

    function test_liveUpdatesRespectTheViewedPrefix_data() {
        return [
            {tag: "verified append", append: true, keep: true},
            {tag: "full snapshot extends the line", keep: true},
            {tag: "takeback leaves the selected prefix", takeback: true, keep: true},
            {tag: "full rewrite changes the selected move", rewrite: true},
            {tag: "unlinked append invalidates the old line", append: true, gap: true},
            {tag: "terminal result shows the final position", append: true, terminal: true}
        ]
    }

    function test_liveUpdatesRespectTheViewedPrefix(row) {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        var before = state(line, moves, "black")
        before.position_id = 100
        endpoint.reply(before)
        board.showHistoryPosition(1)
        verify(board.viewingHistory)
        board.toggleAnnotation("e2", "e4")

        var after = state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
        if (row.takeback) {
            after = state(line.slice(0, 3), moves.slice(0, 2), "white")
        } else if (row.rewrite) {
            var afterD4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
            var afterD5 = "rnbqkbnr/ppp1pppp/8/3p4/3P4/8/PPP1PPPP/RNBQKBNR w KQkq - 0 2"
            after = state([start, afterD4, afterD5], ["d4", "d5"], "white")
        }
        if (row.append) {
            delete after.position_history
            delete after.move_history
            after.appended_move = "Nc6"
            after.previous_position_id = row.gap ? 101 : 100
        }
        if (row.terminal) after.outcome = {result: "white", reason: "Resignation"}
        after.position_id = 104
        after.white_time_ms = 280000
        after.legal_moves = row.terminal ? [] : [{from: "g1", to: "h3"}]
        endpoint.reply(after)

        compare(board.viewingHistory, row.keep === true)
        compare(board.fen, row.keep ? afterE4 : after.fen)
        compare(board.liveFen, after.fen)
        compare(board.liveClock.whiteMs, 280000)
        compare(board.legalMoves, after.legal_moves)
        compare(board.boardAnnotations.length, row.keep ? 1 : 0)
        compare(board.moveHistoryIncomplete, row.gap === true)
        compare(board.gameOver, row.terminal === true)
        if (row.keep) {
            compare(board.historyIndex, 1)
            board.onSquareTapped("g1")
            board.onSquareTapped("h3")
            compare(board.selectedSquare, "")
            compare(sentMoves().length, 0)
            board.returnToLive()
            compare(board.fen, after.fen)
            verify(!board.viewingHistory)
        }
    }

    // An answer to no request of ours (one cleared since it went) changes
    // nothing on a live board, and throws nothing.
    function test_anAnswerToNoRequestOfOursChangesNothing() {
        failOnWarning(/TypeError/)
        endpoint.reply(state([start, afterE4, afterE5], ["e4", "e5"], "white"))
        verify(!board.awaitingBoard && !board.gameOver && board.pendingActionRequest === null)
        for (var type of ["GameActionFailed", "GameActionCompleted"]) {
            endpoint.reply({type: type, game_id: "selected", action: "Draw", request_id: 7,
                            message: "Offer changed."})
            compare(board.boardNotice, null)
            verify(!board.gameOver && board.pendingActionRequest === null)
        }
    }

    function sentTakebacks() {
        return endpoint.sentMessages.filter(function(message) { return message.type === "TakebackAction" })
    }

    function answerTakeback(failed) {
        var sent = sentTakebacks()
        endpoint.reply({type: failed ? "GameActionFailed" : "GameActionCompleted", game_id: "selected",
                        action: "Takeback", request_id: sent[sent.length - 1].request_id,
                        message: "Offer changed."})
    }

    readonly property string promotionWhite: "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
    readonly property var promotionMoves: [{from: "e1", to: "e2", promotion: null},
                                           {from: "a7", to: "a8", promotion: "q"},
                                           {from: "a7", to: "a8", promotion: "n"}]

    // Lichess's move and takeback endpoints name no ply, and the backend
    // refuses either beside the other. So your move waits for a takeback
    // request on its way: a tap or a drag on your turn does nothing, as while
    // your own move is sent, and nothing reaches the backend.
    function test_yourMoveWaitsForATakebackRequest_data() {
        return [{tag: "decline", intent: "decline", flag: "takeback_offered_by_opponent"},
                {tag: "cancel", intent: "cancel", flag: "takeback_offered_by_you"},
                {tag: "offer", intent: "offer", flag: "can_offer_takeback", shows: true},
                {tag: "a failed decline", intent: "decline", flag: "takeback_offered_by_opponent", failed: true}]
    }

    function test_yourMoveWaitsForATakebackRequest(row) {
        var snapshot = state([promotionWhite], [], "white")
        snapshot.position_id = 50
        snapshot[row.flag] = true
        snapshot.legal_moves = promotionMoves
        endpoint.reply(snapshot)
        board.requestOfferAction("Takeback", row.intent)
        compare(sentTakebacks().length, 1)
        verify(board.takebackPosting)

        board.onSquareTapped("e1")
        compare(board.selectedSquare, "")
        board.onBoardGesture("e1", "e2")
        compare(board.selectedSquare, "")
        board.requestMove("e1", "e2", null)
        verify(!board.submitMove("e1", "e2", null))
        compare(sentMoves().length, 0)

        answerTakeback(row.failed)
        if (row.shows) {
            // An answered offer waits on for the board that shows it.
            verify(board.takebackPosting)
            snapshot.takeback_offered_by_you = true
            endpoint.reply(snapshot)
        }
        verify(!board.takebackPosting)
        board.onSquareTapped("e1")
        board.onSquareTapped("e2")
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["e1", "e2"])
    }

    // A move parked for Confirm, or a move's piece picker, open as the
    // request goes: Confirm and the choice wait for it, then play the move.
    function test_aParkedMoveOrPickerWaitsForATakebackRequest_data() {
        return [{tag: "parked for Confirm", confirm: true},
                {tag: "piece picker", picker: true}]
    }

    function test_aParkedMoveOrPickerWaitsForATakebackRequest(row) {
        var snapshot = state([promotionWhite], [], "white")
        snapshot.position_id = 51
        snapshot.takeback_offered_by_opponent = true
        snapshot.legal_moves = promotionMoves
        endpoint.reply(snapshot)
        board.autoQueen = "never"
        board.moveConfirmation = row.confirm === true
        board.onSquareTapped(row.confirm ? "e1" : "a7")
        board.onSquareTapped(row.confirm ? "e2" : "a8")
        verify(row.confirm ? board.pendingMoveConfirmation !== null : board.pendingPromotion !== null)
        board.respondToOffer("decline")
        compare(sentTakebacks().length, 1)

        var loader = findChild(board, "promotionLoader")
        var button = row.confirm
            ? findChild(findChild(board, "moveConfirmationLoader").item, "confirmMoveButton") : null
        if (row.confirm) {
            verify(!button.enabled)
            board.confirmPendingMove()
            verify(board.pendingMoveConfirmation !== null)
        } else {
            // The pieces show they take no tap, as Confirm does.
            verify(!loader.item.choicesEnabled)
            verify(!findChild(findChild(loader.item, "promotionOption-n"), "promotionOptionTap").enabled)
            loader.item.chosen("n")
            verify(loader.item !== null)
            verify(board.pendingPromotion !== null)
        }
        compare(sentMoves().length, 0)

        answerTakeback(false)
        if (row.confirm) {
            verify(button.enabled)
            board.confirmPendingMove()
        } else {
            verify(loader.item.choicesEnabled)
            loader.item.chosen("n")
        }
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to, sentMoves()[0].promotion],
                row.confirm ? ["e1", "e2", null] : ["a7", "a8", "n"])
    }

    // A premove that comes due while a takeback request is on its way waits
    // for the answer, then plays as it would have.
    function test_aPremoveWaitsForATakebackRequest_data() {
        return [{tag: "completed"}, {tag: "failed", failed: true}]
    }

    function test_aPremoveWaitsForATakebackRequest(row) {
        var line = [start, afterE4, afterE5, afterNf3]
        var moves = ["e4", "e5", "Nf3"]
        var before = state(line, moves, "black")
        before.position_id = 60
        before.takeback_offered_by_opponent = true
        endpoint.reply(before)
        board.premovesEnabled = true
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        compare(board.pendingPremove.to, "d4")
        board.respondToOffer("decline")
        compare(sentTakebacks().length, 1)
        compare(board.pendingPremove.to, "d4", "declining keeps the premove")

        var after = state(line.concat([afterNc6]), moves.concat(["Nc6"]), "white")
        after.position_id = 61
        after.legal_moves = [{from: "d2", to: "d4", promotion: null}]
        endpoint.reply(after)
        compare(sentMoves().length, 0)
        compare(board.pendingPremove.to, "d4")

        answerTakeback(row.failed)
        compare(sentMoves().length, 1)
        compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
        compare(sentMoves()[0].expected_position_id, 61)
        compare(board.pendingPremove, null)
    }

    // As lila's takebackYes, which proposes and accepts: the premove, or the
    // premove's piece picker, planned on the move going back is dropped.
    function test_askingForATakebackDropsThePremove_data() {
        return [{tag: "an offer", intent: "offer", flag: "can_offer_takeback"},
                {tag: "an accept", intent: "accept", flag: "takeback_offered_by_opponent"},
                {tag: "an offer with the premove's picker open", intent: "offer", flag: "can_offer_takeback",
                 picker: true},
                {tag: "a cancel keeps it", intent: "cancel", flag: "takeback_offered_by_you", keeps: true},
                {tag: "an offer not sent keeps it", intent: "offer", flag: "can_offer_takeback", unsent: true,
                 keeps: true}]
    }

    function test_askingForATakebackDropsThePremove(row) {
        var before = state([promotionWhite.replace(" w ", " b ")], [], "black")
        before.position_id = 70
        before[row.flag] = true
        endpoint.reply(before)
        board.premovesEnabled = true
        board.autoQueen = "never"
        board.onSquareTapped(row.picker ? "a7" : "e1")
        board.onSquareTapped(row.picker ? "a8" : "e2")
        if (row.picker) verify(board.pendingPromotion.premove)
        else compare(board.pendingPremove.to, "e2")
        if (row.unsent) board.gameActionCoolingDown = true

        board.requestOfferAction("Takeback", row.intent)
        compare(sentTakebacks().length, row.unsent ? 0 : 1)
        if (row.keeps) {
            compare(board.pendingPremove.to, "e2")
        } else {
            compare(board.pendingPremove, null)
            compare(board.pendingPromotion, null)
            compare(findChild(board, "promotionLoader").item, null)
        }
    }

    // While your move is sent, offering or accepting a takeback waits for it:
    // its buttons are off and nothing is sent. Declining, canceling and a
    // draw's answer go as before.
    function test_yourMoveBeingSentHoldsATakebackRequest_data() {
        return [{tag: "offer", flag: "can_offer_takeback", button: "offerTakebackButton", intent: "offer",
                 held: true},
                {tag: "accept", flag: "takeback_offered_by_opponent", button: "acceptTakebackButton",
                 intent: "accept", held: true, line: true},
                {tag: "decline", flag: "takeback_offered_by_opponent", button: "declineTakebackButton",
                 intent: "decline", line: true},
                {tag: "cancel", flag: "takeback_offered_by_you", button: "cancelTakebackButton", intent: "cancel"},
                {tag: "a draw's accept", flag: "draw_offered_by_opponent", draw: true, line: true}]
    }

    function test_yourMoveBeingSentHoldsATakebackRequest(row) {
        var snapshot = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = 80
        snapshot[row.flag] = true
        snapshot.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(snapshot)
        if (row.button) {
            board.showGameActions = true
            verify(findChild(board, row.button).enabled)
            board.showGameActions = false
        }
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(sentMoves().length, 1)
        var request = sentMoves()[0]
        verify(board.moveSending)

        // The status line's Accept answers the takeback (held) or the draw.
        if (row.line) {
            compare(findChild(board, "offerAcceptButton").enabled, row.draw === true)
            verify(findChild(board, "offerDeclineButton").enabled)
        }
        if (row.button) {
            board.showGameActions = true
            var button = findChild(board, row.button)
            verify(button && button.visible)
            compare(button.enabled, !row.held)
        }
        var count = endpoint.sentMessages.length
        if (row.draw) board.respondToOffer("accept")
        else board.requestOfferAction("Takeback", row.intent)
        compare(endpoint.sentMessages.length, row.held ? count : count + 1)
        if (!row.held) return

        var settled = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        settled.position_id = 81
        settled[row.flag] = true
        settled.resolved_move_request_id = request.request_id
        endpoint.reply(settled)
        verify(!board.moveSending)
        if (row.line) verify(findChild(board, "offerAcceptButton").enabled)
        board.showGameActions = true
        verify(findChild(board, row.button).enabled)
        board.requestOfferAction("Takeback", row.intent)
        compare(sentTakebacks().length, 1)
    }

    // Lichess answers a takeback request once its round is told, before it
    // goes back (BotPlayer.setTakeback). So an answered offer or accept holds
    // your move and a premove that came due until a board shows it: fewer
    // plies (a computer's takeback, an accept) or the offer standing. An
    // offer Lichess drops shows nothing, and the hold ends after a while.
    function test_anAnsweredTakebackWaitsForTheBoardToShowIt_data() {
        return [{tag: "a computer goes back", ai: true, rewind: true},
                {tag: "the offer stands", stands: true},
                {tag: "nothing shows", lapses: true},
                {tag: "the board shows it before the answer", ai: true, rewind: true, early: true},
                {tag: "a refused offer", failed: true}]
    }

    function test_anAnsweredTakebackWaitsForTheBoardToShowIt(row) {
        var before = state([start, afterE4], ["e4"], "black")
        before.position_id = 90
        before.can_offer_takeback = true
        if (row.ai) before.opponent_player = {name: "Stockfish level 3", ai_level: 3}
        endpoint.reply(before)
        board.premovesEnabled = true
        board.requestOfferAction("Takeback", "offer")
        compare(sentTakebacks().length, 1)
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        compare(board.pendingPremove.to, "d4", "a premove can still be queued")

        var replied = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        replied.position_id = 91
        replied.legal_moves = [{from: "d2", to: "d4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        endpoint.reply(replied)
        compare(sentMoves().length, 0)

        var rewound = state([start], [], "white")
        rewound.position_id = 92
        rewound.legal_moves = [{from: "d2", to: "d4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        if (row.early) endpoint.reply(rewound)
        if (row.failed) {
            answerTakeback(true)
            compare(sentMoves().length, 1, "a refusal moves nothing, so the premove goes")
            compare(sentMoves()[0].expected_position_id, 91)
            compare(board.boardNotice.text, "Offer changed.", "and the refusal is still said")
            return
        }
        answerTakeback(false)
        if (row.early) {
            verify(!board.takebackPosting)
            compare(board.pendingPremove, null)
            board.onSquareTapped("g1")
            board.onSquareTapped("f3")
            compare(sentMoves().length, 1)
            compare(sentMoves()[0].expected_position_id, 92)
            return
        }
        verify(board.takebackPosting)
        compare(sentMoves().length, 0, "the premove waits for the board")
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "", "and so does your move")

        if (row.rewind) {
            endpoint.reply(rewound)
            verify(!board.takebackPosting)
            compare(board.pendingPremove, null, "the takeback drops it")
            compare(sentMoves().length, 0)
        } else if (row.stands) {
            replied.takeback_offered_by_you = true
            endpoint.reply(replied)
            verify(!board.takebackPosting)
            compare(sentMoves().length, 1)
            compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
            compare(sentMoves()[0].expected_position_id, 91)
        } else {
            tryCompare(board, "takebackPosting", false, 4000)
            compare(sentMoves().length, 1)
            compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
        }
    }

    // An accept goes back to the opponent's turn: your move waits for it.
    function test_anAnsweredAcceptWaitsForTheBoardToGoBack() {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 95
        before.takeback_offered_by_opponent = true
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        board.respondToOffer("accept")
        compare(sentTakebacks().length, 1)
        answerTakeback(false)
        verify(board.takebackPosting)
        board.onSquareTapped("g1")
        compare(board.selectedSquare, "")
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, 0)

        var rewound = state([start, afterE4], ["e4"], "black")
        rewound.position_id = 96
        endpoint.reply(rewound)
        verify(!board.takebackPosting)
        compare(findChild(board, "takebackLandingWait").running, false)
    }

    // While an answered offer or accept waits for its board, the takeback
    // controls wait too: a second offer would take the first one's board for
    // its own, and a decline (of an offer that crossed it, or of the offer
    // just accepted) would end the wait with the move not yet back.
    function test_takebackControlsWaitForTheBoardToShowATakeback_data() {
        return [
            {tag: "a second offer", ai: true},
            {tag: "a decline of a crossing offer", crossing: true},
            {tag: "a decline on the status line after an accept", accepts: true}
        ]
    }

    function test_takebackControlsWaitForTheBoardToShowATakeback(row) {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 90
        before.can_offer_takeback = !row.accepts
        before.takeback_offered_by_opponent = row.accepts === true
        if (row.ai) before.opponent_player = {name: "Stockfish level 3", ai_level: 3}
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        if (row.accepts) board.respondToOffer("accept")
        else board.requestOfferAction("Takeback", "offer")
        compare(sentTakebacks().length, 1)
        if (!row.accepts) compare(board.topStatusText(), "Waiting for the takeback…", "while it is sent")
        answerTakeback(false)
        verify(board.takebackAwaitingBoard)
        // The accepted offer stands on the status line, its answers held,
        // until the board shows the move gone back.
        compare(board.topStatusText(), row.accepts ? "Takeback offered" : "Waiting for the takeback…")
        if (row.crossing) {
            var crossing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            crossing.position_id = 90
            crossing.takeback_offered_by_opponent = true
            crossing.legal_moves = [{from: "g1", to: "f3", promotion: null}]
            endpoint.reply(crossing)
            verify(board.takebackAwaitingBoard)
        }

        board.showGameActions = true
        if (row.ai) {
            var offer = findChild(board, "offerTakebackButton")
            tryVerify(function() { return offer !== null && offer.visible })
            verify(!offer.enabled)
        } else {
            var accept = findChild(board, "acceptTakebackButton")
            var decline = findChild(board, "declineTakebackButton")
            tryVerify(function() { return accept !== null && accept.visible && decline.visible })
            verify(!accept.enabled && !decline.enabled)
            verify(!findChild(board, "offerAcceptButton").enabled)
            verify(!findChild(board, "offerDeclineButton").enabled)
            board.respondToOffer("decline")
            board.respondToOffer("accept")
        }
        board.requestOfferAction("Takeback", row.ai ? "offer" : "decline")
        compare(sentTakebacks().length, 1, "nothing more is sent while the board waits")
        board.showGameActions = false
        verify(board.takebackAwaitingBoard)
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, 0)

        var rewound = row.ai ? state([start], [], "white") : state([start, afterE4], ["e4"], "black")
        rewound.position_id = 91
        rewound.can_offer_takeback = false
        endpoint.reply(rewound)
        verify(!board.takebackAwaitingBoard)
        compare(board.topStatusText(), row.ai ? "Your move" : "Waiting for opponent")
    }

    // A takeback answered as the game stream drops: the board shown may
    // already be gone at Lichess (a computer's takeback leaves your turn on an
    // earlier position), so the wait goes on through the reconnect, whose line
    // says so, and no move is made on that board. The snapshot decides: a
    // takeback drops a premove planned on the old board; a standing offer or
    // the same board lets it play on its line.
    function test_aTakebackWaitHoldsThroughAReconnect_data() {
        return [
            {tag: "a computer's takeback in the snapshot", ai: true, due: true},
            {tag: "the offer standing in the snapshot", stands: true},
            {tag: "the same board in the snapshot", due: true, unavailable: true}
        ]
    }

    function test_aTakebackWaitHoldsThroughAReconnect(row) {
        var ai = {name: "Stockfish level 3", ai_level: 3}
        var before = state([start, afterE4], ["e4"], "black")
        before.position_id = 90
        before.can_offer_takeback = true
        if (row.ai) before.opponent_player = ai
        endpoint.reply(before)
        board.premovesEnabled = true
        board.requestOfferAction("Takeback", "offer")
        board.onSquareTapped("d2")
        board.onSquareTapped("d4")
        verify(board.pendingPremove !== null)
        var replied = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        replied.position_id = 91
        if (row.ai) replied.opponent_player = ai
        replied.legal_moves = [{from: "d2", to: "d4", promotion: null}, {from: "g1", to: "f3", promotion: null}]
        if (row.due) endpoint.reply(replied)
        answerTakeback(false)
        endpoint.reply(row.unavailable
            ? {type: "GameStreamReconnecting", game_id: "selected", retry_after_ms: 30000, wait_reason: "unavailable"}
            : {type: "GameStreamReconnecting", game_id: "selected"})
        verify(board.streamReconnecting)
        var wait = findChild(board, "takebackLandingWait")
        wait.triggered()
        verify(board.takebackAwaitingBoard, "the wait goes on through the reconnect")
        verify(wait.running)
        compare(board.topStatusText(), row.unavailable
            ? "Lichess game updates temporarily unavailable · Waiting for the takeback…"
            : "Reconnecting · Waiting for the takeback…")
        verify(board.pendingPremove !== null, "the premove waits for the snapshot")
        if (row.due) board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, 0, "no move on a board the takeback may have replaced")

        if (row.ai) {
            var rewound = state([start], [], "white")
            rewound.position_id = 92
            rewound.opponent_player = ai
            rewound.game_stream_connected = true
            rewound.legal_moves = [{from: "d2", to: "d4", promotion: null}]
            endpoint.reply(rewound)
            verify(!board.takebackAwaitingBoard)
            compare(board.pendingPremove, null, "the takeback drops it")
            compare(sentMoves().length, 0)
            compare(board.topStatusText(), "Your move")
            return
        }
        var snapshot = row.stands ? state([start, afterE4], ["e4"], "black") : replied
        snapshot.game_stream_connected = true
        if (row.stands) {
            snapshot.position_id = 90
            snapshot.takeback_offered_by_you = true
        }
        endpoint.reply(snapshot)
        verify(!board.streamReconnecting)
        if (row.stands) {
            verify(!board.takebackAwaitingBoard)
            verify(board.pendingPremove !== null, "a premove not yet due stays")
            replied.takeback_offered_by_you = true
            endpoint.reply(replied)
        } else {
            verify(board.takebackAwaitingBoard)
            wait.triggered()
            verify(!board.takebackAwaitingBoard)
        }
        compare(sentMoves().length, 1, "the premove plays on the line it was planned on")
        compare([sentMoves()[0].from, sentMoves()[0].to], ["d2", "d4"])
    }

    // When the wait ends with no board showing the takeback, the controls it
    // held come back.
    function test_takebackControlsComeBackWhenTheWaitEnds() {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 90
        before.can_offer_takeback = true
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        board.requestOfferAction("Takeback", "offer")
        answerTakeback(false)
        verify(board.takebackAwaitingBoard)
        board.showGameActions = true
        var offer = findChild(board, "offerTakebackButton")
        tryVerify(function() { return offer !== null && offer.visible })
        verify(!offer.enabled)
        findChild(board, "takebackLandingWait").triggered()
        verify(!board.takebackAwaitingBoard)
        verify(offer.enabled)
        compare(board.boardNotice, null, "nothing was lost, so nothing is told")
        compare(board.topStatusText(), "Your move")
    }

    // An accept or a decline answered while the board still shows the
    // opponent's offer: that offer is gone at Lichess, so its Accept and
    // Decline wait for a board without it, past the landing wait's end. A
    // board with fewer plies shows the takeback, so an offer on it is a new
    // one to answer. A refused answer holds nothing.
    function test_anAnsweredOfferHoldsItsAnswersUntilABoardDropsIt_data() {
        return [
            {tag: "an accept, until a board drops it"},
            {tag: "an accept, until the game changes", change: true},
            {tag: "a decline, until a board drops it", decline: true},
            {tag: "a resumed request, until a board drops it", resumed: true},
            {tag: "an accept, not when the board dropped it first", early: true},
            {tag: "an accept, not past a new offer on the rewound board", newOffer: true},
            {tag: "an accept, not past a new offer in a reconnect's snapshot", newOffer: true, reconnect: true},
            {tag: "a refused accept, not at all", refused: true}
        ]
    }

    function test_anAnsweredOfferHoldsItsAnswersUntilABoardDropsIt(row) {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 95
        before.takeback_offered_by_opponent = true
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        if (row.resumed) before.pending_game_action = {action: "Takeback", request_id: 4}
        endpoint.reply(before)
        var accept = findChild(board, "offerAcceptButton")
        var decline = findChild(board, "offerDeclineButton")
        if (!row.resumed) board.respondToOffer(row.decline ? "decline" : "accept")
        var count = sentTakebacks().length
        compare(count, row.resumed ? 0 : 1)
        var rewound = state([start, afterE4], ["e4"], "black")
        rewound.position_id = 96
        var reoffered = state([start, afterE4], ["e4"], "black")
        reoffered.position_id = 96
        reoffered.takeback_offered_by_opponent = true
        if (row.early || (row.newOffer && !row.reconnect)) endpoint.reply(rewound)
        if (row.newOffer && !row.reconnect) endpoint.reply(reoffered)
        if (row.reconnect) endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        if (row.resumed)
            endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback", request_id: 4})
        else
            answerTakeback(row.refused === true)
        if (row.reconnect) {
            reoffered.game_stream_connected = true
            endpoint.reply(reoffered)
        }
        if (row.early || row.newOffer || row.refused) {
            verify(!board.takebackOfferStale && !board.takebackAwaitingBoard)
            if (row.early) return
            verify(accept.visible && accept.enabled && decline.enabled)
            board.respondToOffer("accept")
            compare(sentTakebacks().length, count + 1, "the offer standing is answered")
            return
        }
        findChild(board, "takebackLandingWait").triggered()
        verify(!board.takebackAwaitingBoard)
        verify(board.takebackOfferStale)
        verify(accept.visible && !accept.enabled && !decline.enabled)
        board.showGameActions = true
        var listed = findChild(board, "acceptTakebackButton")
        tryVerify(function() { return listed !== null && listed.visible })
        verify(!listed.enabled && !findChild(board, "declineTakebackButton").enabled)
        board.showGameActions = false
        board.respondToOffer("accept")
        board.respondToOffer("decline")
        compare(sentTakebacks().length, count, "the stale offer is not answered again")

        var ticking = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        ticking.position_id = 95
        ticking.takeback_offered_by_opponent = true
        ticking.white_time_ms = 290000
        ticking.game_stream_connected = true
        ticking.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(ticking)
        verify(board.takebackOfferStale, "a board still showing it holds on")
        if (row.change) {
            appRoot.openGame("other")
            var other = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            other.game_id = "other"
            other.position_id = 1
            endpoint.reply(other)
            verify(!board.takebackOfferStale)
            return
        }
        var dropped = row.decline ? state([start, afterE4, afterE5], ["e4", "e5"], "white") : rewound
        if (row.decline) dropped.position_id = 95
        endpoint.reply(dropped)
        verify(!board.takebackOfferStale)
        var again = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        again.position_id = 97
        again.takeback_offered_by_opponent = true
        again.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(again)
        verify(accept.enabled && decline.enabled, "a new offer can be answered")
    }

    // A reconnect's snapshot may skip the board that dropped an answered
    // offer, so an offer it shows is a new one to answer, whatever its ply. An
    // answer completed after the snapshot still holds the offer it shows.
    function test_aReconnectSnapshotsOfferIsANewOne_data() {
        return [
            {tag: "a decline, re-offered at its ply", decline: true},
            {tag: "a decline on their turn, re-offered after their move", decline: true, theirTurn: true},
            {tag: "an accept, re-offered after another move at its ply", replay: true},
            {tag: "an accept on their turn, re-offered after their move", theirTurn: true},
            {tag: "an accept answered after the snapshot", late: true}
        ]
    }

    function test_aReconnectSnapshotsOfferIsANewOne(row) {
        var afterD5 = "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 2"
        var before = row.theirTurn ? state([start, afterE4], ["e4"], "black")
                                   : state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 95
        before.takeback_offered_by_opponent = true
        before.legal_moves = row.theirTurn ? [] : [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        var accept = findChild(board, "offerAcceptButton")
        var decline = findChild(board, "offerDeclineButton")
        board.requestOfferAction("Takeback", row.decline ? "decline" : "accept")
        compare(sentTakebacks().length, 1)
        if (!row.late) answerTakeback(false)
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected", retry_after_ms: 30000,
                        wait_reason: "unavailable"})
        if (!row.late) {
            // The backend's own board while the stream is down is no snapshot.
            before.game_stream_connected = false
            before.white_time_ms = 295000
            endpoint.reply(before)
            verify(board.takebackOfferStale, "held until the snapshot")
        }
        var snapshot = row.replay ? state([start, afterE4, afterD5], ["e4", "d5"], "white")
                                  : state([start, afterE4, afterE5], ["e4", "e5"], "white")
        snapshot.position_id = row.replay ? 98 : (row.theirTurn ? 97 : 95)
        snapshot.takeback_offered_by_opponent = true
        snapshot.game_stream_connected = true
        snapshot.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(snapshot)
        verify(!board.streamReconnecting)
        if (row.late) answerTakeback(false)
        findChild(board, "takebackLandingWait").triggered()
        verify(!board.takebackAwaitingBoard)
        compare(board.incomingOffer, "takeback")
        snapshot.white_time_ms = 280000
        delete snapshot.game_stream_connected
        endpoint.reply(snapshot)
        var count = sentTakebacks().length
        if (row.late) {
            verify(board.takebackOfferStale, "the offer the snapshot showed was answered")
            verify(!accept.enabled && !decline.enabled)
            return
        }
        verify(!board.takebackOfferStale)
        verify(accept.enabled && decline.enabled, "the new offer can be answered")
        board.respondToOffer("decline")
        compare(sentTakebacks().length, count + 1)
    }

    // A resumed request from a backend that names no intent is watched as an
    // offer would be: its controls wait with it, and the status line names no
    // takeback, as it may be a decline or a cancel. Over an offer of ours the
    // resumed board shows, there is nothing left to wait for.
    function test_aResumedRequestWithNoIntentWaitsWithoutNamingATakeback_data() {
        return [{tag: "no offer shown"}, {tag: "our offer shown", standing: true}]
    }

    function test_aResumedRequestWithNoIntentWaitsWithoutNamingATakeback(row) {
        var resumed = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        resumed.position_id = 97
        resumed.takeback_offered_by_you = row.standing === true
        resumed.can_offer_takeback = !row.standing
        resumed.pending_game_action = {action: "Takeback", request_id: 4}
        resumed.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(resumed)
        compare(board.topStatusText(), "Waiting for Lichess…", "while it is out")
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback", request_id: 4})
        if (row.standing) {
            verify(!board.takebackAwaitingBoard)
            board.onBoardGesture("g1", "f3")
            compare(sentMoves().length, 1)
            return
        }
        verify(board.takebackAwaitingBoard)
        compare(board.topStatusText(), "Waiting for Lichess…")
        board.showGameActions = true
        var offer = findChild(board, "offerTakebackButton")
        tryVerify(function() { return offer !== null && offer.visible })
        verify(!offer.enabled)
        var count = sentTakebacks().length
        board.requestOfferAction("Takeback", "offer")
        compare(sentTakebacks().length, count)
        board.showGameActions = false
        findChild(board, "takebackLandingWait").triggered()
        verify(!board.takebackAwaitingBoard)
        compare(board.topStatusText(), "Your move")
    }

    // A takeback whose answer was lost (outcome_unknown: it may have reached
    // Lichess) holds moves as an answered one does. Its line says it waits,
    // and its message is told only if the wait ends with nothing shown: a
    // board showing the takeback means it landed. The offer an accept or a
    // decline was lost to may still stand, so its answers come back with the
    // board; a lost decline and a plain failure hold nothing and say so.
    function test_aLostTakebackAnswerHoldsLikeAnAnswer_data() {
        return [
            {tag: "an offer", intent: "offer", holds: true},
            {tag: "an offer that shows during the wait", intent: "offer", holds: true, lands: true},
            {tag: "an offer that showed before its failure", intent: "offer", landedFirst: true},
            {tag: "an accept, its offer answerable again", intent: "accept", holds: true},
            {tag: "a decline", intent: "decline"},
            {tag: "an offer's plain failure", intent: "offer", plain: true}
        ]
    }

    function test_aLostTakebackAnswerHoldsLikeAnAnswer(row) {
        var lostText = "Lichess didn't answer in time. Try again."
        var answers = row.intent !== "offer"
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 90
        before.can_offer_takeback = !answers
        before.takeback_offered_by_opponent = answers
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        board.requestOfferAction("Takeback", row.intent)
        compare(sentTakebacks().length, 1)
        var standing = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        standing.position_id = 90
        standing.takeback_offered_by_you = true
        standing.game_stream_connected = true
        standing.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        if (row.landedFirst) endpoint.reply(standing)
        var failure = {type: "GameActionFailed", game_id: "selected", action: "Takeback",
                       request_id: sentTakebacks()[0].request_id, message: lostText}
        if (!row.plain) failure.outcome_unknown = true
        endpoint.reply(failure)
        compare(board.takebackAwaitingBoard, row.holds === true)
        if (row.landedFirst)
            verify(board.boardNotice === null || board.boardNotice.text !== lostText, "it reached Lichess")
        else if (!row.holds)
            compare(board.boardNotice.text, lostText)
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, row.holds ? 0 : 1)
        if (!row.holds) {
            verify(!board.takebackOfferStale)
            return
        }
        verify(board.boardNotice === null || board.boardNotice.text !== lostText, "not yet: it may land")
        compare(board.topStatusText(), answers ? "Takeback offered" : "Waiting for the takeback…")
        if (row.lands) {
            endpoint.reply(standing)
            verify(!board.takebackAwaitingBoard)
            verify(board.boardNotice === null || board.boardNotice.text !== lostText, "it landed")
            // Declined, then asked again: that wait's end tells nothing of the first.
            var declined = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            declined.position_id = 90
            declined.can_offer_takeback = true
            declined.game_stream_connected = true
            declined.legal_moves = [{from: "g1", to: "f3", promotion: null}]
            endpoint.reply(declined)
            board.requestOfferAction("Takeback", "offer")
            compare(sentTakebacks().length, 2)
            answerTakeback(false)
            verify(board.takebackAwaitingBoard)
            findChild(board, "takebackLandingWait").triggered()
            verify(board.boardNotice === null || board.boardNotice.text !== lostText, "the first one landed")
            return
        }
        findChild(board, "takebackLandingWait").triggered()
        verify(!board.takebackAwaitingBoard)
        compare(board.boardNotice.text, lostText, "told once the wait ends with nothing shown")
        // Bound to the position: a later board of it keeps the message.
        endpoint.reply(Object.assign({}, before, {white_time_ms: 290000}))
        compare(board.boardNotice.text, lostText)
        verify(!board.takebackOfferStale, "nothing says the offer is gone")
        if (answers) verify(findChild(board, "offerAcceptButton").enabled)
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, 1)
    }

    // A move whose answer was lost (outcome_unknown) may have been played:
    // it is rolled back, and your moves wait until a board shows whether it
    // was, or the connected stream stays silent past moveOutcomeWait. A
    // move not played is told then; one played is not.
    function test_aMoveWhoseAnswerWasLostHoldsTheNextUntilABoardShows_data() {
        return [
            {tag: "a board shows it played", board: "played"},
            {tag: "a board shows it not played", board: "same", told: true},
            {tag: "the stream stays silent", told: true},
            {tag: "through a reconnect, its snapshot shows it played", reconnect: true, board: "played"},
            {tag: "through a reconnect, its snapshot shows it not played", reconnect: true, board: "same", told: true},
            {tag: "the stream fails", fails: true},
            {tag: "a board showed it played before its answer was lost", shownFirst: true},
            {tag: "a board from a game action is not Lichess showing the game", actionBoardFirst: true, board: "played"},
            {tag: "a plain refusal holds nothing", plain: true}
        ]
    }

    function test_aMoveWhoseAnswerWasLostHoldsTheNextUntilABoardShows(row) {
        var lostText = "Lichess didn't answer in time. Try again."
        var before = state([start], [], "white")
        before.position_id = 1
        before.game_stream_connected = true
        before.legal_moves = [{from: "e2", to: "e4", promotion: null, san: "e4"},
                              {from: "g1", to: "f3", promotion: null, san: "Nf3"}]
        endpoint.reply(before)
        board.onBoardGesture("e2", "e4")
        compare(sentMoves().length, 1)
        endpoint.reply({type: "MovePreview", game_id: "selected", request_id: sentMoves()[0].request_id,
                        fen: afterE4, turn: "black", last_move: ["e2", "e4"],
                        white_time_ms: 300000, black_time_ms: 300000})
        var failure = {type: "MoveRejected", game_id: "selected", request_id: sentMoves()[0].request_id,
                       reason: lostText}
        if (!row.plain) failure.outcome_unknown = true
        var played = state([start, afterE4], ["e4"], "black")
        played.position_id = 2
        played.game_stream_connected = true
        played.from_game_stream = true
        if (row.shownFirst) {
            endpoint.reply(played)
            endpoint.reply(failure)
            compare(board.fen, afterE4)
            verify(board.boardNotice === null, "it was played")
            verify(!findChild(board, "moveOutcomeWait").running)
            verify(board.topStatusText().indexOf("Checking") < 0, board.topStatusText())
            return
        }
        endpoint.reply(failure)
        compare(board.fen, start, "rolled back, as the backend rolls it back")
        if (row.plain) {
            compare(board.boardNotice.text, "Move rejected: " + lostText)
            board.onBoardGesture("g1", "f3")
            compare(sentMoves().length, 2)
            return
        }
        verify(board.boardNotice === null, "not refused: it may have been played")
        compare(board.topStatusText(), "Checking whether e4 was played…")
        board.onBoardGesture("g1", "f3")
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(sentMoves().length, 1, "the next move waits")
        var wait = findChild(board, "moveOutcomeWait")
        if (row.actionBoardFirst) {
            // The backend's own board (a game action's result, a resume)
            // ends neither its wait nor this one.
            var own = state([start], [], "white")
            own.position_id = 1
            own.game_stream_connected = true
            own.legal_moves = before.legal_moves
            endpoint.reply(own)
            verify(wait.running)
            compare(board.topStatusText(), "Checking whether e4 was played…")
            board.onBoardGesture("g1", "f3")
            compare(sentMoves().length, 1)
        }
        if (row.reconnect) {
            endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
            compare(board.topStatusText(), "Reconnecting · Checking whether e4 was played…")
            wait.triggered()
            verify(wait.running, "a stream down waits for its snapshot")
            board.onBoardGesture("g1", "f3")
            compare(sentMoves().length, 1)
        }
        if (row.fails) {
            endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: "Could not load this game."})
            verify(!wait.running)
            verify(board.topStatusText().indexOf("Checking") < 0, board.topStatusText())
            return
        }
        if (row.board === "played") {
            endpoint.reply(played)
            compare(board.fen, afterE4)
        } else if (row.board === "same") {
            var same = state([start], [], "white")
            same.position_id = 1
            same.game_stream_connected = true
            same.from_game_stream = true
            same.white_time_ms = 290000
            same.legal_moves = before.legal_moves
            endpoint.reply(same)
        } else {
            wait.triggered()
        }
        verify(!wait.running)
        verify(board.topStatusText().indexOf("Checking") < 0, board.topStatusText())
        if (row.told) {
            compare(board.boardNotice.text, "e4 wasn't played. " + lostText)
            board.onBoardGesture("g1", "f3")
            compare(sentMoves().length, 2, "a move goes once the board shows")
        } else {
            verify(board.boardNotice === null || board.boardNotice.text.indexOf("wasn't played") < 0,
                   "it was played")
        }
    }

    // A lost answer naming no move of ours still says a move may have been
    // played, and names it as yours.
    function test_aLostAnswerForNoKnownMoveNamesYourMove() {
        var lostText = "Lichess didn't answer in time. Try again."
        var before = state([start], [], "white")
        before.position_id = 1
        before.game_stream_connected = true
        before.legal_moves = [{from: "e2", to: "e4", promotion: null, san: "e4"}]
        endpoint.reply(before)
        endpoint.reply({type: "MoveRejected", game_id: "selected", reason: lostText, outcome_unknown: true})
        verify(board.boardNotice === null, "not refused: it may have been played")
        compare(board.topStatusText(), "Checking whether your move was played…")
        var wait = findChild(board, "moveOutcomeWait")
        verify(wait.running)
        wait.triggered()
        verify(!wait.running)
        compare(board.boardNotice.text, "Your move wasn't played. " + lostText)
    }

    // A move whose answer was lost may have been played, and if it was it
    // declined the opponent's proposal (lila MovePlayer): an accept would
    // then propose a takeback of ours, and an offer would take back from a
    // board not yet shown. Both wait for the board, as moves do; a decline
    // still goes.
    function test_aLostMoveHoldsTakebackAsksUntilTheBoardShows_data() {
        return [
            {tag: "an accept, until a stream board", accept: true},
            {tag: "an accept, until the wait passes", accept: true, waited: true},
            {tag: "an offer, until a stream board"},
            {tag: "a decline goes meanwhile", accept: true, decline: true}
        ]
    }

    function test_aLostMoveHoldsTakebackAsksUntilTheBoardShows(row) {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 95
        before.game_stream_connected = true
        before.takeback_offered_by_opponent = row.accept === true
        before.can_offer_takeback = row.accept !== true
        before.legal_moves = [{from: "g1", to: "f3", promotion: null, san: "Nf3"}]
        endpoint.reply(before)
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, 1)
        endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: sentMoves()[0].request_id,
                        reason: "Lichess didn't answer in time. Try again.", outcome_unknown: true})
        verify(board.takebackAsksHeld)
        if (row.decline) {
            board.respondToOffer("decline")
            compare(sentTakebacks().length, 1)
            compare(sentTakebacks()[0].offer_intent, "decline")
            return
        }
        var intent = row.accept ? "accept" : "offer"
        if (row.accept) verify(!findChild(board, "offerAcceptButton").enabled)
        board.showGameActions = true
        var listed = findChild(board, row.accept ? "acceptTakebackButton" : "offerTakebackButton")
        tryVerify(function() { return listed !== null && listed.visible })
        verify(!listed.enabled)
        board.requestOfferAction("Takeback", intent)
        board.respondToOffer("accept")
        compare(sentTakebacks().length, 0, "nothing asked while the move may have been played")

        if (row.waited) {
            findChild(board, "moveOutcomeWait").triggered()
        } else {
            var same = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            same.position_id = 95
            same.game_stream_connected = true
            same.from_game_stream = true
            same.takeback_offered_by_opponent = row.accept === true
            same.can_offer_takeback = row.accept !== true
            same.legal_moves = before.legal_moves
            endpoint.reply(same)
        }
        verify(!board.takebackAsksHeld)
        verify(listed.enabled)
        board.requestOfferAction("Takeback", intent)
        compare(sentTakebacks().length, 1, "the board shows the move unplayed: the " + intent + " goes")
    }

    // A takeback's wait or a lost move's can end with the stream up and no
    // board since. The backend's wait ends too, but only a board shows the
    // stream was up after it, so at a stream drop before one comes it holds
    // moves again until the reconnect's snapshot: the board holds them too,
    // and the reconnect's line says why. A stream board since, or your move
    // played since, ends that.
    function test_aWaitEndedWithNoBoardHoldsMovesThroughTheNextReconnect_data() {
        return [
            {tag: "a takeback the board never showed", takeback: true},
            {tag: "a lost move the board never showed"},
            {tag: "a takeback, then a stream board", takeback: true, streamBoard: true},
            {tag: "a takeback whose wait ran out in a reconnect, then its snapshot", takeback: true, overdue: true},
            // A stream board during the wait shows nothing of the stream after it.
            {tag: "a takeback with a stream board only during its wait", takeback: true, boardDuring: true},
            {tag: "a lost move, then a stream board", streamBoard: true},
            {tag: "a lost move, then your next move played", moved: true}
        ]
    }

    function test_aWaitEndedWithNoBoardHoldsMovesThroughTheNextReconnect(row) {
        var afterD4 = "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
        var moves = [{from: "e2", to: "e4", promotion: null, san: "e4"},
                     {from: "g1", to: "f3", promotion: null, san: "Nf3"},
                     {from: "d2", to: "d4", promotion: null, san: "d4"}]
        var before = state([start], [], "white")
        before.position_id = 1
        before.game_stream_connected = true
        before.can_offer_takeback = row.takeback === true
        before.legal_moves = moves
        endpoint.reply(before)
        if (row.takeback) {
            board.requestOfferAction("Takeback", "offer")
            answerTakeback(false)
            verify(board.takebackAwaitingBoard)
            var landing = findChild(board, "takebackLandingWait")
            if (row.overdue) {
                endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
                landing.triggered()
                verify(board.takebackAwaitingBoard, "the wait goes on through the reconnect")
                var back = state([start], [], "white")
                back.position_id = 1
                back.game_stream_connected = true
                back.from_game_stream = true
                back.legal_moves = moves
                endpoint.reply(back)
                verify(!board.streamReconnecting)
            }
            if (row.boardDuring) {
                var during = state([start], [], "white")
                during.position_id = 1
                during.game_stream_connected = true
                during.from_game_stream = true
                during.white_time_ms = 295000
                during.legal_moves = moves
                endpoint.reply(during)
                verify(board.takebackAwaitingBoard, "it shows no takeback")
            }
            landing.triggered()
            verify(!board.takebackAwaitingBoard)
        } else {
            board.onBoardGesture("e2", "e4")
            compare(sentMoves().length, 1)
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: sentMoves()[0].request_id,
                            reason: "Lichess didn't answer in time. Try again.", outcome_unknown: true})
            findChild(board, "moveOutcomeWait").triggered()
            verify(board.lostMoveWatch === null)
        }
        verify(!board.ownMovesHeld, "the stream up, moves go")
        var sent = sentMoves().length
        if (row.moved) {
            board.onBoardGesture("d2", "d4")
            compare(sentMoves().length, sent + 1)
            var played = state([start, afterD4], ["d4"], "black")
            played.position_id = 2
            played.game_stream_connected = true
            played.resolved_move_request_id = sentMoves()[sent].request_id
            endpoint.reply(played)
            sent += 1
        } else if (row.streamBoard) {
            var same = state([start], [], "white")
            same.position_id = 1
            same.game_stream_connected = true
            same.from_game_stream = true
            same.white_time_ms = 290000
            same.legal_moves = moves
            endpoint.reply(same)
        }
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
        verify(board.streamReconnecting)
        if (row.moved || row.streamBoard || row.overdue) {
            verify(!board.ownMovesHeld, "a board since showed the stream up")
            if (!row.moved) {
                board.onBoardGesture("g1", "f3")
                compare(sentMoves().length, sent + 1)
            }
            return
        }
        verify(board.ownMovesHeld)
        verify(board.topStatusText().indexOf("Reconnecting · ") === 0, board.topStatusText())
        verify(board.topStatusText().endsWith(row.takeback ? " · Waiting for the takeback…" : " · Waiting for the board…"),
               board.topStatusText())
        board.onBoardGesture("g1", "f3")
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        compare(sentMoves().length, sent, "no move while the backend would hold it")
        var snapshot = state([start], [], "white")
        snapshot.position_id = 1
        snapshot.game_stream_connected = true
        snapshot.from_game_stream = true
        snapshot.legal_moves = moves
        endpoint.reply(snapshot)
        verify(!board.streamReconnecting)
        verify(!board.ownMovesHeld, "the snapshot ends the hold")
        compare(board.topStatusText().indexOf("Waiting"), -1, board.topStatusText())
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, sent + 1)
        compare([sentMoves()[sent].from, sentMoves()[sent].to], ["g1", "f3"])
    }

    // A resumed takeback says whether it asks (`accept`): an offer or accept
    // is watched and named; a decline or a cancel holds nothing past its
    // answer.
    function test_aResumedTakebackSaysWhetherItAsks_data() {
        return [{tag: "an offer or accept", accept: true}, {tag: "a decline or a cancel", accept: false},
                {tag: "an offer already standing", accept: true, standing: true}]
    }

    function test_aResumedTakebackSaysWhetherItAsks(row) {
        var resumed = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        resumed.position_id = 97
        resumed.takeback_offered_by_you = !row.accept || row.standing === true
        resumed.can_offer_takeback = row.accept && !row.standing
        resumed.pending_game_action = {action: "Takeback", request_id: 4, accept: row.accept}
        resumed.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(resumed)
        if (row.accept) compare(board.topStatusText(), "Waiting for the takeback…")
        else verify(board.topStatusText().indexOf("Waiting for") < 0, board.topStatusText())
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback", request_id: 4})
        // An offer of ours the resumed board shows is the one waited for.
        var holds = row.accept && !row.standing
        compare(board.takebackAwaitingBoard, holds)
        board.onBoardGesture("g1", "f3")
        compare(sentMoves().length, holds ? 0 : 1)
    }

    // A refusal that names a wait leaves a notice the request's own answer
    // raised: a premove canceled as it came due.
    function test_aRefusalWithAWaitKeepsAPremoveNotice() {
        var before = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        before.position_id = 90
        before.takeback_offered_by_you = true
        before.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(before)
        board.premovesEnabled = true
        board.requestOfferAction("Takeback", "cancel")
        compare(sentTakebacks().length, 1)
        var moved = state([start, afterE4, afterE5, afterNf3], ["e4", "e5", "Nf3"], "black")
        moved.position_id = 91
        moved.takeback_offered_by_you = true
        moved.legal_moves = []
        endpoint.reply(moved)
        board.onSquareTapped("f1")
        board.onSquareTapped("a6")
        compare(board.pendingPremove.to, "a6")
        compare(board.topStatusText(), "Premove queued · f1–a6", "a cancel is no takeback to wait for")
        var replied = state([start, afterE4, afterE5, afterNf3, afterNc6], ["e4", "e5", "Nf3", "Nc6"], "white")
        replied.position_id = 92
        replied.takeback_offered_by_you = true
        replied.legal_moves = [{from: "f1", to: "c4", promotion: null}]
        endpoint.reply(replied)
        verify(board.pendingPremove !== null, "held while the request is out")
        var sent = sentTakebacks()
        endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                        request_id: sent[0].request_id, message: "Lichess is limiting actions.",
                        retry_after_ms: 5000})
        compare(board.pendingPremove, null)
        verify(board.boardNotice !== null && board.boardNotice.text.indexOf("Premove canceled") === 0,
               JSON.stringify(board.boardNotice))
        compare(sentMoves().length, 0)
    }

    // A resumed takeback request names no intent, so its answer is watched
    // as an offer's would be; a game change ends the watch.
    function test_aResumedTakebackRequestIsWatched_data() {
        return [{tag: "until the board goes back"}, {tag: "until the game changes", change: true},
                {tag: "until the game ends", ends: true}, {tag: "until the stream fails", fails: true}]
    }

    function test_aResumedTakebackRequestIsWatched(row) {
        var resumed = state([start, afterE4, afterE5], ["e4", "e5"], "white")
        resumed.position_id = 97
        resumed.pending_game_action = {action: "Takeback", request_id: 4}
        resumed.legal_moves = [{from: "g1", to: "f3", promotion: null}]
        endpoint.reply(resumed)
        verify(board.takebackPosting)
        endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback", request_id: 4})
        verify(board.takebackPosting)
        if (row.ends) {
            var finished = state([start, afterE4, afterE5], ["e4", "e5"], "white")
            finished.position_id = 97
            finished.outcome = {result: "black", reason: "Resignation"}
            endpoint.reply(finished)
        } else if (row.fails) {
            endpoint.reply({type: "GameStreamFailed", game_id: "selected", message: "Stream closed"})
        } else if (row.change) {
            appRoot.openGame("other")
            var other = state([start], [], "white")
            other.game_id = "other"
            other.position_id = 1
            endpoint.reply(other)
        } else {
            var rewound = state([start, afterE4], ["e4"], "black")
            rewound.position_id = 98
            endpoint.reply(rewound)
        }
        verify(!board.takebackPosting)
    }
}

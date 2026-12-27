import QtQuick 2.9
import "Premove.js" as Premove
import "SeekMemory.js" as SeekMemory
import "SteadyClock.js" as SteadyClock

Rectangle {
    id: boardScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: boardScreen.darkMode }
    ChessDisplay { id: chessDisplay }
    MoveRequestGate {
        id: moveRequestGate
        objectName: "moveRequestGate"
        gameId: boardScreen.gameId
        onSubmitRequested: (message) => boardScreen.backendSender(message)
    }
    property var backendSender
    property var nextRequestId
    property var navigateTo
    property var openGameReview: function() {}
    property var cancelGameReview: function() {}
    property var openPgnExport
    property bool openingReview: false
    // Set while the finish closes Game actions, which keeps a Review it asked for.
    property bool closingActionsAtFinish: false
    property bool gameExportCoolingDown: false
    property bool retainedReviewAvailable: false
    // Keep review errors by Retry. A board notice replaces the result, and a separate dialog hides the summary.
    property string reviewOpenError: ""
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"

    BoardStyle {
        id: boardStyle
        darkMode: boardScreen.darkMode
        boardTheme: boardScreen.boardTheme
        pieceSet: boardScreen.pieceSet
    }

    property string gameId: ""
    property string requestedGameId: ""
    onRequestedGameIdChanged: streamFailure = null

    // Player chat: the opponent's newest line on the status line, and lila's
    // one-tap presets (Actions, and the status band beside the result).
    // main.qml's record of presets sent per game, which outlives this board.
    property var chatMemory: null
    GameChat {
        id: gameChat
        objectName: "gameChat"
        memory: boardScreen.chatMemory
        gameId: boardScreen.gameId
        // An arena, Swiss or simul game has the event's chat, not the
        // players' (lila RoundGame.hasChat), and the backend refuses lines.
        available: boardScreen.opponentId.length > 0 && !boardScreen.yourColorUnverified &&
            boardScreen.pairedEvent.length === 0
        paused: boardScreen.chatCoolingDown
        onSendRequested: (message) => { if (boardScreen.backendSender) boardScreen.backendSender(message) }
    }
    // lila's two preset groups (ui/lib/src/chat/preset.ts), chosen as
    // ui/round's getPresetGroup does: the start group while fewer than five
    // plies have been played since the game's start (steps.length < 6), the
    // end group with a result. An aborted game, with no result to remark on,
    // gets neither, where lila (which counts abort as unfinished) leaves it
    // the start group's greetings.
    readonly property string chatPresetGroup: !gameChat.available || boardScreen.awaitingBoard ? ""
        : boardScreen.gameOver ? (boardScreen.abortedGameId === boardScreen.gameId ? "" : "end")
        : boardScreen.awaitingFinalPosition ? ""
        : boardScreen.pliesPlayed(boardScreen.liveFen) < 5 ? "start" : ""
    readonly property var chatPresets: boardScreen.chatPresetGroup === "start" ? gameChat.startPresets
        : boardScreen.chatPresetGroup === "end" ? gameChat.endPresets : []

    // Whether the opponent's chat line is on the status band: an offer's
    // Accept and Decline take its place, and a status too long beside it
    // leaves it no room (PlayerBar's accessory slot). Moves and Game
    // actions cover the whole board screen, the band with it, while a
    // premove can still go: behind them the line counts as seen if it was
    // in view as they opened and is still the line now.
    function chatLineInView() {
        var cover = boardScreen.chatLineAtCover
        if (cover !== null) return cover.inView && cover.line === gameChat.line
        return chatLineText.text.length > 0 && chatLineText.visible && chatLineText.width > 0
    }
    // The line, and whether it was in view, as Moves or Game actions
    // opened over the band; null while neither is open. One opening over
    // the other reads the record (chatLineInView), which keeps it.
    property var chatLineAtCover: null
    function noteChatLineCover() {
        boardScreen.chatLineAtCover = boardScreen.showMoves || boardScreen.showGameActions
            ? {line: gameChat.line, inView: boardScreen.chatLineInView()} : null
    }
    // The line as you sent the move now on its way, and whether it was in
    // view then (submitMove): sending takes a notice away, so the line can
    // show while the move travels, and a line can arrive meanwhile. That
    // move's board reads this, not the band as it lands.
    property var chatLineAtMove: null

    // The ply a position stands at, from its move number and side to move;
    // -1 for one without.
    function plyOf(fen) {
        var fields = (fen || "").split(" ")
        var fullmove = parseInt(fields[5], 10)
        if (!(fullmove >= 1)) return -1
        return (fullmove - 1) * 2 + (fields[1] === "b" ? 1 : 0)
    }

    // Plies played by `fen` since the game's start, from the positions' move
    // numbers: the history arrays can start mid-game after a reconnect. A
    // start not known is taken as the standard one.
    function pliesPlayed(fen) {
        var ply = boardScreen.plyOf(fen)
        if (ply < 0) return 0
        return Math.max(0, ply - Math.max(0, boardScreen.plyOf(boardScreen.reviewInitialFen)))
    }
    readonly property string reviewSelectionId: boardScreen.requestedGameId || boardScreen.gameId
    onReviewSelectionIdChanged: {
        boardScreen.reviewOpenError = ""
        boardScreen.finishedReviewSupported = true
        boardScreen.finishedPgnFallback = false
    }
    // A bare message can follow a new selection. Clearing on snapshots alone misses pre-snapshot failures.
    property var streamFailure: null
    readonly property string streamError: boardScreen.streamFailure &&
        boardScreen.streamFailure.gameId === (boardScreen.requestedGameId || boardScreen.gameId)
        ? boardScreen.streamFailure.message : ""
    readonly property string loadedStreamNotice: !boardScreen.awaitingBoard && boardScreen.streamError.length > 0
        ? boardScreen.topStatusText() : ""
    // Beside the board the notice takes the panel's room under the buttons;
    // the board keeps its size either way (sideLayout never reads it).
    readonly property bool streamFailureNeedsDetails: loadedStreamNotice.length > 0 &&
        (boardScreen.sideLayout
            ? streamFailureNotice.implicitHeight > boardScreen.panelRoomBelowToolbar
            : grid.heightWithNotice < Math.min(grid.widthWithoutNotice, grid.heightAboveBack, theme.touchTarget * 2))
    property bool showStreamFailureDetails: false
    onLoadedStreamNoticeChanged: showStreamFailureDetails = false
    onStreamFailureNeedsDetailsChanged: if (!streamFailureNeedsDetails) showStreamFailureDetails = false
    property bool streamReconnecting: false
    property string streamWaitReason: ""
    property bool moveSubmissionCoolingDown: false
    property bool moveSubmissionUnavailable: false
    onMoveSubmissionCoolingDownChanged: {
        if (boardScreen.moveSubmissionCoolingDown) {
            boardScreen.clearMovePrompts()
            boardScreen.cancelPremove()
        }
    }
    // The selection exists before its first snapshot. Using gameId would enable
    // an empty board, and a timer would guess when the user needs a way back.
    readonly property bool awaitingBoard: boardScreen.requestedGameId.length > 0 &&
        boardScreen.liveFen.length === 0
    property string fen: ""
    property string liveFen: ""
    property var livePositionId
    property string previewFen: ""
    property string turn: "white"
    property string liveTurn: "white"
    readonly property string activeTurnColor: !boardScreen.gameplayAvailable || boardScreen.awaitingBoard ||
        boardScreen.streamError.length > 0 ? "" : boardScreen.turn
    // Pushed from main.qml's root state (TokenVerified's username) -- shown
    // on your own player bar below the board, matching every reference
    // client's "your side is a real labeled player too" treatment.
    property string username: ""
    // Keep clock values with their receipt time so rollback restores their age.
    // Copying displayed values loses that age and a shared timestamp mixes turns.
    property var liveClock: ({whiteMs: 0, blackMs: 0, firstMoveMs: null, paused: false, receivedAt: 0})
    property var previewClock: null
    readonly property var displayedClock: boardScreen.previewClock || boardScreen.liveClock
    readonly property bool mainClockPaused: boardScreen.liveClock.paused === true ||
        boardScreen.liveClock.firstMoveMs !== null
    readonly property double whiteTimeMs: boardScreen.displayedClock.whiteMs
    readonly property double blackTimeMs: boardScreen.displayedClock.blackMs
    readonly property var correspondenceRemainingMs: {
        var remaining = boardScreen.displayedClock.correspondenceMs
        if (typeof remaining !== "number") return null
        return boardScreen.liveClockEnabled ? Math.max(0, remaining - boardScreen.clockElapsedMs()) : remaining
    }
    // Fixed for the game's lifetime (see game::session::GameSession) -- null
    // for an untimed/correspondence game, same Option-to-null convention as
    // opponentRating. Needed alongside the live whiteTimeMs/blackTimeMs
    // above to compute isLowTime()'s 1/8-of-total threshold correctly, since
    // the live values alone don't say what the total ever was.
    property var initialClockMs: null
    // Correspondence (days per move) or untimed: the snapshot names no
    // starting clock. The backend always sends initial_clock_ms, so only an
    // explicit null counts; a snapshot without the field keeps the real-time
    // rules (no Home while playing).
    property bool noRealtimeClock: false
    property var legalMoves: []
    property string selectedSquare: ""
    // Position feedback survives metadata updates. A timeout can race the e-ink
    // refresh, and keeping every message would leave recovered errors visible.
    property var boardNotice: null
    property string gameOutcomeText: ""
    property bool finalPositionUnavailable: false
    readonly property string finalPositionNotice: !boardScreen.finalPositionUnavailable ? "" :
        (boardScreen.liveFen.length > 0 ? "Final position unavailable · showing last loaded position" :
         "Final position unavailable")
    // The two streams can finish in either order. Appending text repeats
    // duplicate events, and a bare delta can leak across game selections.
    property var gameRatingChange: null
    property var gameRatingMode: null
    // An account abort can arrive before the Board. Using gameResult alone
    // loses that window, and an unscoped flag would affect another game.
    property string abortedGameId: ""
    readonly property var resultRated: boardScreen.gameRatingMode !== null &&
        boardScreen.gameRatingMode.gameId === boardScreen.gameId ? boardScreen.gameRatingMode.rated : null
    readonly property var resultRatingDiff: boardScreen.resultRated !== false &&
        boardScreen.abortedGameId !== boardScreen.gameId && boardScreen.gameRatingChange !== null &&
        boardScreen.gameRatingChange.gameId === boardScreen.gameId
        ? boardScreen.gameRatingChange.diff : null
    readonly property string statusText: {
        if (boardScreen.boardNotice !== null) return boardScreen.noticeText(boardScreen.boardNotice)
        if (!boardScreen.gameOver) return ""
        var diff = boardScreen.resultRatingDiff
        if (diff === null) return boardScreen.gameOutcomeText
        return boardScreen.gameOutcomeText + " · " + chessDisplay.ratingChangeLabel(diff) + " rating"
    }
    property var flashSquares: []
    Timer {
        id: boardFlashTimer
        interval: 60
        onTriggered: boardScreen.flashSquares = []
    }
    // The live board can orient to White before a side is confirmed.
    property string yourColor: "white"
    property bool yourColorUnverified: true
    // last_move and in_check were already computed and sent by the backend before
    // this change -- last_move was simply never read by this screen.
    property var lastMove: null
    property var liveLastMove: null
    property bool inCheck: false
    property bool liveInCheck: false
    property bool drawOfferedByOpponent: false
    property bool takebackOfferedByOpponent: false
    property bool drawOfferedByYou: false
    property bool takebackOfferedByYou: false
    property bool canAbort: false
    property bool canBerserk: false
    // A challenge's noAbort rule: Lichess takes neither abort nor resign
    // until both players have moved.
    property bool resignUnavailable: false
    // "arena", "swiss" or "simul" for a game an event paired (BoardState's
    // paired_event); main.qml follows such an event's next pairing.
    property string pairedEvent: ""
    property bool canOfferDraw: false
    // "threefold" while the draw action claims instead of offering (backend draw_claim).
    property string drawClaim: ""
    // lila (RoundGame.cannotLose) ends the game as "Draw claimed · Insufficient
    // material" when a player the opponent cannot mate resigns, or asks for a
    // draw it would let them offer (RoundAsyncActor's Resign, Drawer.yes),
    // whoever is to move. Read off the last position Lichess confirmed.
    readonly property bool opponentCannotMate: boardScreen.liveFen.length > 0 &&
        boardScreen.lacksMatingMaterial(boardScreen.liveFen, boardScreen.yourColor !== "white")
    // The other way round, a claim on an opponent who left (RoundAsyncActor's
    // ResignForce) is scored a draw when the claimer has no mating material,
    // and lila answers that win claim with "You cannot claim victory in this
    // game" though the game has ended. Its draw claim ends it the same way
    // (rageQuit with no winner) and answers that it did.
    readonly property bool cannotMateOpponent: boardScreen.liveFen.length > 0 &&
        boardScreen.lacksMatingMaterial(boardScreen.liveFen, boardScreen.yourColor === "white")
    // scalachess InsufficientMatingMaterial(board, colour): a lone king; king
    // and one knight against king and queens only; or king and bishops while
    // the board has no bishops on both colours and the other side no knight
    // or pawn.
    function lacksMatingMaterial(fen, white) {
        var own = "", other = "", light = false, dark = false
        var ranks = (fen || "").split(" ")[0].split("/")
        for (var rank = 0; rank < ranks.length; ++rank) {
            var file = 0
            for (var i = 0; i < ranks[rank].length; ++i) {
                var piece = ranks[rank][i]
                if (/[1-8]/.test(piece)) {
                    file += Number(piece)
                    continue
                }
                if (!/[pnbrqk]/i.test(piece)) continue
                // a8 is a light square.
                if (piece.toLowerCase() === "b") {
                    if ((file + rank) % 2 === 0) light = true
                    else dark = true
                }
                if (piece.toLowerCase() !== "k") {
                    if ((piece === piece.toUpperCase()) === white) own += piece.toLowerCase()
                    else other += piece.toLowerCase()
                }
                ++file
            }
        }
        if (own.length === 0) return true
        if (own === "n") return /^q*$/.test(other)
        return /^b+$/.test(own) && !(light && dark) && !/[np]/.test(other)
    }
    property bool canOfferTakeback: false
    // After a proposal Lichess saw declined it takes no other for a while
    // (lila TakebackState). The backend hides the action, says how long in
    // takeback_available_in_ms, and sends no board when the wait lapses: the
    // action comes back here. Each newer board stops the wait and speaks for
    // itself.
    Timer {
        id: takebackWait
        onTriggered: if (boardScreen.gameplayAvailable) boardScreen.canOfferTakeback = true
    }
    readonly property bool offerActionsAvailable: boardScreen.gameplayAvailable &&
        !boardScreen.streamReconnecting && boardScreen.streamError.length === 0
    // The opponent's open offer, answered on the status line: "draw" first,
    // as in the Actions label, then "takeback"; "" when there is none.
    readonly property string incomingOffer: !boardScreen.offerActionsAvailable ? ""
        : boardScreen.drawOfferedByOpponent ? "draw"
        : boardScreen.takebackOfferedByOpponent ? "takeback" : ""
    readonly property bool offerResponseEnabled: boardScreen.pendingGameAction.length === 0 &&
        !boardScreen.gameActionCoolingDown
    property bool canGiveTime: false
    // In correspondence Lichess gives nothing until the opponent has used an
    // hour of their turn (lila Moretimer), and no board marks that hour: the
    // backend says when in give_time_available_in_ms, with the days the gift
    // will restore. Each newer board stops the wait and speaks for itself,
    // as with the takeback wait. The hour runs through the tablet's sleep,
    // which Qt's count of time awake leaves out, so the wait keeps its
    // deadline on the clocks' time and looks at it at least once a minute
    // awake. That time also jumps when the clock is set, so a lapsed wait
    // asks the backend, whose clock counts sleep and no setting, for a board:
    // it brings the action back, or the rest of the wait.
    Timer {
        id: giveTimeWait
        objectName: "giveTimeWait"
        property double deadline: 0
        repeat: true
        onTriggered: boardScreen.checkGiveTimeWait()
    }

    function startGiveTimeWait(waitMs) {
        giveTimeWait.deadline = SteadyClock.now() + waitMs
        giveTimeWait.interval = Math.max(1, Math.min(waitMs, 60000))
        giveTimeWait.restart()
    }

    function checkGiveTimeWait() {
        var left = giveTimeWait.deadline - SteadyClock.now()
        if (left > 0) {
            giveTimeWait.interval = Math.max(1, Math.min(left, 60000))
            return
        }
        giveTimeWait.stop()
        if (boardScreen.gameplayAvailable && boardScreen.giveTimeResetsDays > 0 && boardScreen.backendSender)
            boardScreen.backendSender({type: "RequestBoardSnapshot", game_id: boardScreen.gameId})
    }
    // In correspondence, Give time restarts the opponent's turn with the
    // game's full days per move (lila Moretimer) instead of adding 15 s.
    property int giveTimeResetsDays: 0
    readonly property string giveTimeDaysText: boardScreen.giveTimeResetsDays === 1 ? "1 day"
        : boardScreen.giveTimeResetsDays + " days"
    property var opponentDeparture: null
    readonly property bool opponentGone: boardScreen.opponentDeparture !== null &&
        boardScreen.gameplayAvailable && !boardScreen.streamReconnecting && boardScreen.streamError.length === 0
    readonly property var claimWinInSeconds: boardScreen.opponentGone
        ? boardScreen.opponentDeparture.claim_win_in_seconds : null
    readonly property bool canClaimDeparture: boardScreen.claimWinInSeconds === 0
    // lila takes a draw claim only in a drawable game, which a noEarlyDraw
    // game is not before ply 60; the win claim has no such rule. A notice
    // without draw_claimable allows both.
    readonly property bool canClaimDepartureDraw: boardScreen.canClaimDeparture &&
        boardScreen.opponentDeparture.draw_claimable !== false
    // User-controlled override, independent of yourColor -- XORed with the
    // yourColor-based orientation below, same as every reference client's
    // "flip board" action.
    property bool manualFlip: false
    // {from, to, options: [promotion letters]} while a promotion piece choice is
    // pending, else null. Set instead of immediately sending MakeMove whenever a
    // pawn move has more than one legal promotion option.
    property var pendingPromotion: null
    property var pendingActionRequest: null
    readonly property string pendingGameAction: boardScreen.pendingActionRequest
        ? boardScreen.pendingActionRequest.action : ""
    // Lichess's move and takeback endpoints name no ply, so a move sent beside
    // a takeback could be played where the takeback goes back to. The backend
    // refuses either beside the other; the board sends no move while a
    // takeback request is on its way (a premove waits for it), and offers or
    // accepts no takeback while a move is.
    // Lichess answers a takeback request once its round has been told, not
    // once it has gone back (BotPlayer.setTakeback), so after an offer or an
    // accept is answered the board waits on until it shows the takeback: a
    // board with fewer plies than when it was sent, or the offer standing.
    // An offer Lichess drops shows nothing, so the wait ends after
    // takebackLandingWait whatever comes, unless the game stream is
    // reconnecting: the board shown may already be gone at Lichess (a
    // computer's takeback leaves your turn on an earlier position), so moves
    // wait for the reconnect's snapshot, and the reconnect's line says so.
    // Meanwhile the takeback controls hold too: a second request would take
    // the first one's board for its own, and a decline would end the wait.
    readonly property bool takebackPosting: boardScreen.pendingGameAction === "Takeback" ||
        boardScreen.takebackAwaitingBoard
    // The live position's ply when the offer or accept went (-1: none), and
    // whether a board has shown it since.
    property int takebackWatchPly: -1
    property bool takebackLanded: false
    property bool takebackAwaitingBoard: false
    // A request resumed from a backend that names no intent (no `accept`):
    // a decline or a cancel is watched as an ask would be, so the status line
    // names no takeback for it.
    property bool takebackWatchResumed: false
    // Our proposal withdrawn by a cancel we sent, until a board shows it
    // gone. Lichess starts the decline's wait for that too (lila
    // Takebacker.no), so the board does not call it declined.
    property bool takebackWithdrawnByYou: false
    // That withdrawal answered as done: Lichess has withdrawn our proposal,
    // so the board that shows it gone is the withdrawal's own, and a second
    // cancel has nothing to cancel. Until that board, as above.
    property bool takebackWithdrawalAnswered: false
    // The live position at which a board showed our proposal gone, with a
    // decline's wait, while our first cancel was still waiting for its
    // answer (not once a withdrawal's answer came: the board then is its
    // own); null otherwise. A refusal of that cancel shows Lichess never had
    // it, so the opponent's no came first (the backend refuses a cancel with
    // nothing to cancel).
    property var takebackGoneBeforeCancel: null
    // A lost answer's message (outcome_unknown), shown only if the wait ends
    // with no board showing the takeback: until then it may have landed.
    property string takebackLostMessage: ""
    // The opponent's takeback offer an accept or a decline went to, by the
    // live position's ply then, until a board shows it gone: no offer, fewer
    // plies or a reconnect's snapshot (an offer there is a new one). Once
    // answered that offer is gone at Lichess, so its Accept and Decline wait
    // for that board (or a game change), however long it takes: a second
    // accept would propose a takeback of your own (lila takebackYes with none
    // standing).
    property var answeredOfferWatch: null
    readonly property bool takebackOfferStale: boardScreen.answeredOfferWatch !== null &&
        boardScreen.answeredOfferWatch.answered === true
    readonly property bool takebackAnswersHeld: boardScreen.takebackAwaitingBoard || boardScreen.takebackOfferStale
    Timer {
        id: takebackLandingWait
        objectName: "takebackLandingWait"
        interval: 2500
        // The wait passed while the stream reconnected, and a stream board
        // came since: the backend's wait ended at that board (its snapshot).
        property bool overdue: false
        property bool boardSinceOverdue: false
        onTriggered: {
            if (boardScreen.streamReconnecting) {
                overdue = true
                restart()
                return
            }
            var lineInView = boardScreen.chatLineInView()
            var lost = boardScreen.takebackLostMessage
            var seen = boardSinceOverdue
            boardScreen.stopTakebackWatch()
            boardScreen.takebackUnconfirmed = !seen
            if (lost.length > 0) boardScreen.boardNotice = {text: lost, positionBound: true}
            boardScreen.executePendingPremove(lineInView)
        }
    }

    // A move whose answer was lost (MoveRejected with outcome_unknown: it
    // timed out, or lost its connection once sent) may have been played. It
    // is rolled back, as the backend rolls it back, but the next move names
    // no ply and could land after a reply not yet shown, so your moves wait
    // until Lichess shows the game (a board from a stream frame, or a
    // reconnect's snapshot: from_game_stream) or, the stream up,
    // moveOutcomeWait passes with none: Lichess streams a move it played at
    // once. The backend refuses a move meanwhile too, and the boards it
    // sends for other reasons (a game action's result, a resume) end its
    // wait no more than this one. {label, ply, reason} while waiting, else
    // null.
    property var lostMoveWatch: null
    // A takeback's wait or a lost move's that ended with no board from Lichess
    // since. The backend's ended too, but only a board shows the stream was up
    // after it, so at a stream drop it holds moves again until one comes: a
    // reconnect holds them here too, until its snapshot. Any stream board, or
    // one with your move played, ends this.
    property bool takebackUnconfirmed: false
    property bool lostMoveUnconfirmed: false
    readonly property bool unconfirmedWaitHeld: boardScreen.streamReconnecting &&
        (boardScreen.takebackUnconfirmed || boardScreen.lostMoveUnconfirmed)
    // What your own moves wait on: a takeback request or a lost move's answer.
    readonly property bool ownMovesHeld: boardScreen.takebackPosting || boardScreen.lostMoveWatch !== null ||
        boardScreen.unconfirmedWaitHeld
    // A takeback offered or accepted meanwhile could reach a board Lichess has
    // moved past: the lost move, if played, declined the opponent's proposal
    // (lila MovePlayer), and an accept with none standing proposes one of
    // ours. The backend refuses these too; a decline or a cancel goes.
    readonly property bool takebackAsksHeld: boardScreen.lostMoveWatch !== null
    Timer {
        id: moveOutcomeWait
        objectName: "moveOutcomeWait"
        interval: 5000
        onTriggered: {
            if (boardScreen.streamReconnecting) {
                restart()
                return
            }
            var lineInView = boardScreen.chatLineInView()
            boardScreen.settleLostMove(false)
            boardScreen.lostMoveUnconfirmed = true
            boardScreen.executePendingPremove(lineInView)
        }
    }

    function watchLostMove(label, reason) {
        boardScreen.lostMoveWatch = {label: label || "", ply: boardScreen.fenPly(boardScreen.liveFen), reason: reason || ""}
        moveOutcomeWait.restart()
    }

    function forgetLostMove() {
        boardScreen.lostMoveWatch = null
        boardScreen.lostMoveUnconfirmed = false
        moveOutcomeWait.stop()
    }

    // The wait ends; played: a board showed the move. A move not played is
    // told then, as a refusal would have been.
    function settleLostMove(played) {
        var watch = boardScreen.lostMoveWatch
        if (watch === null) return
        boardScreen.forgetLostMove()
        if (!played) {
            var text = (watch.label.length > 0 ? watch.label : "Your move") + " wasn't played."
            boardScreen.boardNotice = {text: watch.reason.length > 0 ? text + " " + watch.reason : text, positionBound: true}
        }
    }

    // Called with each board of this game, before it is applied; one from
    // Lichess's game stream settles the wait. It is your turn on the board
    // the move was rolled back to, so a later ply is the move.
    function noteLostMoveBoard(msg) {
        if (msg.from_game_stream === true || Number.isInteger(msg.resolved_move_request_id)) {
            boardScreen.takebackUnconfirmed = false
            boardScreen.lostMoveUnconfirmed = false
            if (takebackLandingWait.overdue) takebackLandingWait.boardSinceOverdue = true
        }
        if (boardScreen.lostMoveWatch !== null && msg.from_game_stream === true)
            boardScreen.settleLostMove(boardScreen.fenPly(msg.fen) > boardScreen.lostMoveWatch.ply)
    }

    // A draw offer or decline whose answer was lost, by what a board shows
    // once it went: "offer" or "decline"; else "". An accept ends the game.
    function lostDrawAction(pending) {
        if (pending.action !== "Draw") return ""
        return pending.intent === "offer" || pending.intent === "decline" ? pending.intent : ""
    }

    // Whether the board shows that lost draw answer went: our offer standing,
    // or theirs gone.
    function lostDrawWent(kind) {
        return kind === "offer" ? boardScreen.drawOfferedByYou
            : kind === "decline" ? !boardScreen.drawOfferedByOpponent : false
    }

    function lostMoveWaitText() {
        var watch = boardScreen.lostMoveWatch
        if (watch === null) return ""
        return "Checking whether " + (watch.label.length > 0 ? watch.label : "your move") + " was played…"
    }

    function fenPly(fen) {
        var fields = (fen || "").split(" ")
        var fullmove = parseInt(fields[5], 10)
        return Math.max(0, ((fullmove > 0 ? fullmove : 1) - 1) * 2 + (fields[1] === "b" ? 1 : 0))
    }

    function watchTakeback(fen, resumed) {
        boardScreen.takebackWithdrawnByYou = false
        boardScreen.takebackWithdrawalAnswered = false
        boardScreen.takebackWatchPly = boardScreen.fenPly(fen)
        boardScreen.takebackWatchResumed = resumed === true
        boardScreen.takebackLanded = false
        boardScreen.takebackAwaitingBoard = false
        takebackLandingWait.stop()
        takebackLandingWait.overdue = false
        takebackLandingWait.boardSinceOverdue = false
    }

    // A game change, a finished game or a failed stream ends every takeback
    // wait.
    function forgetTakebackRequest() {
        boardScreen.stopTakebackWatch()
        boardScreen.takebackUnconfirmed = false
        boardScreen.takebackWithdrawnByYou = false
        boardScreen.takebackWithdrawalAnswered = false
        boardScreen.takebackGoneBeforeCancel = null
        boardScreen.answeredOfferWatch = null
    }

    function watchAnsweredOffer(fen) {
        boardScreen.answeredOfferWatch = {ply: boardScreen.fenPly(fen), answered: false}
    }

    // What moves wait on while a takeback is asked for and until the board
    // shows it; "" when they do not.
    function takebackWaitText() {
        if (!boardScreen.takebackPosting || boardScreen.takebackWatchPly < 0) return ""
        return boardScreen.takebackWatchResumed ? "Waiting for Lichess…" : "Waiting for the takeback…"
    }

    function stopTakebackWatch() {
        boardScreen.takebackLostMessage = ""
        boardScreen.takebackWatchPly = -1
        boardScreen.takebackLanded = false
        boardScreen.takebackAwaitingBoard = false
        takebackLandingWait.stop()
        takebackLandingWait.overdue = false
        takebackLandingWait.boardSinceOverdue = false
    }

    // A takeback request answered. A refusal, a decline or a cancel moves
    // nothing, so a premove that came due meanwhile goes now; an answered
    // offer or accept (or one resumed with no intent told) holds moves until
    // a board shows it, and so does one whose answer was lost
    // (outcome_unknown: it may have reached Lichess). An offer its answer
    // was lost to may still stand, so its answers are not held past that.
    // Returns whether a lost answer's message is taken care of here: told
    // when the wait ends with nothing shown, never once the takeback showed.
    // lineInView: as executePendingPremove's.
    function settleTakebackRequest(msg, pending, lineInView) {
        var asks = pending.intent !== undefined ? boardScreen.asksTakeback("Takeback", pending.intent)
                                                : pending.accept !== false
        var completed = msg.type === "GameActionCompleted"
        var offer = boardScreen.answeredOfferWatch
        if (offer !== null)
            boardScreen.answeredOfferWatch = completed ? {ply: offer.ply, answered: true} : null
        var lost = !completed && msg.outcome_unknown === true && asks
        // A cancel Lichess refused left our proposal standing, unless an
        // earlier withdrawal was answered as done.
        if (!completed && msg.outcome_unknown !== true && !asks && !boardScreen.takebackWithdrawalAnswered)
            boardScreen.takebackWithdrawnByYou = false
        if (completed && !asks && boardScreen.takebackWithdrawnByYou) boardScreen.takebackWithdrawalAnswered = true
        if ((completed || lost) && !boardScreen.takebackLanded && asks) {
            boardScreen.takebackAwaitingBoard = true
            takebackLandingWait.restart()
            if (lost) boardScreen.takebackLostMessage = msg.message || ""
            return lost
        }
        boardScreen.stopTakebackWatch()
        boardScreen.executePendingPremove(lineInView)
        return lost
    }

    // Called with each board of this game, before it is applied (and before
    // streamReconnecting follows it).
    function noteTakebackLanding(msg) {
        var offer = boardScreen.answeredOfferWatch
        // A reconnect's snapshot may skip the board that dropped an offer
        // answered before it, so an offer it shows is a new one (lila lets the
        // opponent offer again after a decline).
        var reconnected = boardScreen.streamReconnecting && msg.game_stream_connected === true
        if (offer !== null && (msg.takeback_offered_by_opponent !== true || boardScreen.fenPly(msg.fen) < offer.ply ||
                (reconnected && offer.answered === true)))
            boardScreen.answeredOfferWatch = null
        if (boardScreen.takebackWatchPly < 0) return
        if (msg.takeback_offered_by_you !== true && boardScreen.fenPly(msg.fen) >= boardScreen.takebackWatchPly) return
        if (boardScreen.takebackAwaitingBoard) boardScreen.stopTakebackWatch()
        else boardScreen.takebackLanded = true
    }
    property bool gameActionCoolingDown: false
    property bool gameActionUnavailable: false
    // main.qml's chatCooldown: every preset waits it out (GameChat.paused).
    property bool chatCoolingDown: false
    property bool chatUnavailable: false
    onGameActionCoolingDownChanged: {
        if (boardScreen.gameActionCoolingDown) boardScreen.resetGameActionControls()
    }
    property bool showGameActions: false
    // Opening Game actions again puts the result back in the status line.
    onShowGameActionsChanged: {
        boardScreen.noteChatLineCover()
        if (showGameActions) boardScreen.clearRematchNotice(false)
    }
    property bool showMoves: false
    onShowMovesChanged: boardScreen.noteChatLineCover()
    // SAN per move, sent whole by the backend each BoardState (see
    // game::session::GameSession.move_history) -- only re-rendered when it
    // actually changes, same as everything else here.
    property var moveHistory: []
    // lila answers a move that lost a race (the game ended, or the turn
    // passed, as it went) in its log's words, naming the game: "game
    // abcd1234 is finished" (GameIsFinishedError) and MovePlayer's
    // "abcd1234/white not your turn". The board says what they mean; any
    // other reason is Lichess's own sentence and stays as it came.
    function moveRefusalText(reason) {
        var text = reason || ""
        if (/^game \w+ is finished$/i.test(text)) return "The game is over."
        var pov = /^\w+\/(?:white|black) (game is aborted|not your turn|move refused for some reason)$/i.exec(text)
        if (!pov) return reason
        var what = pov[1].toLowerCase()
        return what === "game is aborted" ? "The game was aborted."
             : what === "not your turn" ? "Not your turn."
             : "Lichess gave no reason."
    }

    // Lichess refuses a Berserk past its time in bare words: lila's
    // Game.berserkable lets it be had only until both players have moved
    // (PlayApi: "Cannot berserk"), so a reply that crossed the request is
    // the usual cause. Other refusals are Lichess's own sentences.
    function gameActionRefusalText(msg, request) {
        // A claim the board sent as one that can only draw: Lichess has drawn
        // the game, or the opponent came back first. No win either way, and
        // a drawn end replaces this.
        if (msg.action === "ClaimVictory" && request && request.cannotMate === true &&
                /^You cannot claim victory/i.test(msg.message || ""))
            return "Lichess gives no win here: you can't checkmate with the pieces you have left."
        if (msg.action !== "Berserk" || !/^Cannot berserk\.?$/i.test(msg.message || "")) return msg.message
        return boardScreen.moveHistory.length >= 2 ? "Too late to Berserk: both players have moved."
                                                   : "Lichess didn't allow Berserk in this game."
    }
    property var positionHistory: []
    property var captureHistory: null
    property bool moveHistoryIncomplete: false
    property bool skipHistorySnapshotRequest: false
    property bool initialInCheck: false
    property int historyIndex: -1
    property bool viewingHistory: boardScreen.isViewingHistory()
    readonly property string currentPositionLabel: {
        if (boardScreen.finalPositionUnavailable || boardScreen.awaitingFinalPosition || boardScreen.streamError.length > 0)
            return "Last position"
        return boardScreen.gameOver ? "Final board" : "Return to live"
    }
    // Fixed for the game's lifetime (see game::session::GameSession) -- an AI
    // opponent has no rating, only a name/level, hence the Option on the
    // backend and the "" / null fallback here.
    property string yourName: ""
    property var yourRating: null
    property string yourId: ""
    property string yourTitle: ""
    property string yourStatusTitle: ""
    property bool yourProvisional: false
    property bool yourStatusKnown: false
    property bool yourOnline: false
    property bool yourPlaying: false
    property bool yourStreaming: false
    property bool yourPatron: false
    property string yourFlair: ""
    property string opponentName: ""
    property var opponentRating: null
    property string opponentId: ""
    // Stockfish's level, 0 for a person: Lichess takes a move back at once
    // against the computer, so there is no offer to make or wait on.
    property int opponentAiLevel: 0
    property string opponentTitle: ""
    property string opponentStatusTitle: ""
    property bool opponentProvisional: false
    property bool opponentStatusKnown: false
    property bool opponentOnline: false
    property bool opponentPlaying: false
    property bool opponentStreaming: false
    property bool opponentPatron: false
    property string opponentFlair: ""
    property var gameDescriptionSource: null
    readonly property string gameDescription: {
        var source = boardScreen.gameDescriptionSource
        if (!source || source.gameId !== boardScreen.reviewSelectionId) return ""
        if (!source.details) return source.legacy
        var rated = boardScreen.resultRated
        return (rated === null ? "" : rated ? "Rated " : "Casual ") + source.details
    }
    readonly property bool hasGameDescription: gameDescription.length > 0
    // Pushed from main.qml's root state (see settings.rs / SettingsScreen.qml):
    // "never", "premove" or "always", lichess's autoQueen preference (lila
    // Pref.AutoQueen, ui/lib promotion.ts). A queen promotion skips the
    // picker below for a premove under "premove" or "always", and for a move
    // made on your turn or in Explore only under "always".
    property string autoQueen: "premove"
    // Pushed from main.qml's root state, same pattern as autoQueen above:
    // "never", "correspondence", "correspondence_unlimited" or "always",
    // lichess's submitMove preference (lila Pref.scala; lichess mobile's
    // moveToConfirm).
    property string confirmMoves: "correspondence"
    // The game's speed from the BoardState: lichess's key, or "unlimited" for
    // a game with neither a clock nor days per move.
    property string gameSpeed: ""
    // A Chess960 game, from the BoardState's variant key: Lichess takes its
    // castles only as king onto rook, even from e1 with rooks on a and h. A
    // premove needs it, as no legal list stands for your next turn; a board
    // whose backend names no variant premoves castles as in standard chess.
    property bool chess960: false
    // Whether this game gates every legal move behind an explicit Confirm/
    // Cancel step (see requestMove/pendingMoveConfirmation) instead of
    // sending MakeMove the instant a legal destination is tapped. As lila's
    // submitMovePref: never against the computer.
    property bool moveConfirmation: boardScreen.opponentAiLevel === 0 &&
        boardScreen.confirmsMovesAt(boardScreen.confirmMoves, boardScreen.gameSpeed)
    // {from, to, promotion, previewRequestId} while a move is pending the
    // user's explicit Confirm/Cancel (only when moveConfirmation is on), else
    // null. Applied as the *last* gate before any network call -- the
    // promotion picker above still resolves first if a promotion is
    // involved, matching the official app's own ordering.
    property var pendingMoveConfirmation: null
    // The parked move played on the board, as lichess mobile draws it:
    // {fen, from, to, inCheck} from the backend's stateless
    // MakeAnalysisMove (the rules stay in Rust: castling, en passant and the
    // chosen promotion piece come out right). It stays up after Confirm
    // until the backend's MovePreview or a rollback replaces it, so
    // confirming repaints nothing. Nothing in it reaches MoveRequestGate.
    property var confirmationPreview: null
    // Explore (correspondence and untimed games, lichess mobile's analysis
    // board with the engine off): moves tried on this board only, from the
    // game's position when Explore began. The backend checks each move with
    // the same stateless messages Review's Explore uses; MakeMove and
    // MoveRequestGate are never involved. Clocks, offers and the player bars
    // stay live; the game's own position returns on Back to game.
    property bool exploring: false
    // {fen, legalMoves, inCheck, lastMove}: the game's own position, which
    // an ongoing game cannot have ended.
    property var exploreRoot: null
    // Steps after the root: {fen, san, lastMove, inCheck, legalMoves, status}
    property var exploreLine: []
    property int exploreIndex: 0
    // {id, from, to} while the backend works out a position, else null.
    property var exploreRequest: null
    // What the game did while you explored ("Opponent played 12… Nf6").
    property string exploreGameChange: ""
    readonly property var exploreStep: !boardScreen.exploring || boardScreen.exploreRoot === null ? null
        : boardScreen.exploreIndex > 0 ? boardScreen.exploreLine[boardScreen.exploreIndex - 1] : boardScreen.exploreRoot
    // The moves the board accepts: the game's, or the explored position's.
    readonly property var activeLegalMoves: boardScreen.exploring
        ? (boardScreen.exploreStep && boardScreen.exploreStep.legalMoves ? boardScreen.exploreStep.legalMoves : [])
        : boardScreen.legalMoves
    // Pushed from main.qml's root state, same pattern as autoQueen/
    // moveConfirmation above -- when on, tap-to-select marks only the selected
    // square, without the legal-destination dots and capture wedges. Off by
    // default: the marks are small (about 0.3 squares of redraw per tap on
    // average, against 2.5 for the old full-square fills), so showing every
    // legal or premove target costs little.
    property bool minimalHighlights: false
    property bool premovesEnabled: false
    property bool showCoordinates: true
    property bool showCapturedPieces: true
    property bool highlightLastMove: true
    property bool confirmResign: false
    property var pendingPremove: null
    onPremovesEnabledChanged: {
        if (!boardScreen.premovesEnabled) {
            boardScreen.cancelPremove()
            if (boardScreen.pendingPromotion && boardScreen.pendingPromotion.premove) {
                boardScreen.pendingPromotion = null
            }
        }
    }
    property bool gameOver: false
    // What Rematch and New opponent send, from the finished BoardState
    // (protocol RematchTerms), or null. Personal tokens cannot offer a
    // rematch (Lichess keeps that for its own app), so Rematch challenges
    // the same opponent with the same terms and the sides swapped, unless
    // the opponent's own offer came (rematchOffer); New opponent seeks
    // again for a seek's game.
    property var rematchTerms: null
    // Another game being opened (Next game, an accepted rematch) takes the
    // replays away until it loads: they would repeat the game left.
    readonly property bool rematchOffered: boardScreen.finishedGameSelected && !!boardScreen.rematchTerms &&
        ((typeof boardScreen.rematchTerms.username === "string" && boardScreen.rematchTerms.username.length > 0) ||
         boardScreen.rematchTerms.level >= 1)
    readonly property bool newOpponentOffered: boardScreen.finishedGameSelected && !!boardScreen.rematchTerms &&
        boardScreen.rematchTerms.new_opponent === true
    // The opponent's own Rematch reaches the account as an invitation to
    // the next game (main.qml keeps those naming a finished game). Rematch
    // then accepts it: a challenge of our own would leave each side
    // waiting on the other.
    property var rematchOffers: []
    property var acceptRematchOffer: null
    property string acceptingInvitationId: ""
    // Why Lichess refused the accept, shown on the card that asked while
    // that offer, or none, is the one on the board. A wait (main.qml's
    // challengeReplyWait) goes when the wait ends.
    property string rematchRefusal: ""
    property bool rematchRefusalWaits: false
    property string rematchRefusalOfferId: ""
    readonly property bool rematchRefusalShown: boardScreen.rematchRefusal.length > 0
    property bool challengeRepliesWaiting: false
    onChallengeRepliesWaitingChanged: if (!challengeRepliesWaiting) boardScreen.clearRematchNotice(true)
    // What holds replies back now (main.qml's challengeReplyWait): a wait's
    // notice names it as it stands, since one cause can end while another
    // keeps the wait going.
    property string challengeReplyWaitText: ""
    readonly property string rematchRefusalText: boardScreen.rematchRefusalWaits &&
        boardScreen.challengeReplyWaitText.length > 0 ? boardScreen.challengeReplyWaitText : boardScreen.rematchRefusal
    onGameIdChanged: {
        rematchRefusal = ""
        rematchRefusalWaits = false
    }
    // The offer being accepted, if any, else the first for this game.
    readonly property var rematchOffer: {
        if (!boardScreen.finishedGameSelected) return null
        var offers = boardScreen.rematchOffers || []
        var found = null
        for (var i = 0; i < offers.length; i++) {
            if (offers[i].rematch_of !== boardScreen.gameId || offers[i].board_supported === false) continue
            if (offers[i].id === boardScreen.acceptingInvitationId) return offers[i]
            if (found === null) found = offers[i]
        }
        return found
    }
    // A newer offer takes the status line and the card back from an older
    // one's refusal, for good: that refusal is about an offer that is gone.
    onRematchOfferChanged: {
        var offer = boardScreen.rematchOffer
        if (offer === null) return
        var notice = boardScreen.boardNotice
        if (notice !== null && notice.rematch === true && offer.id !== notice.offerId)
            boardScreen.boardNotice = null
        if (boardScreen.rematchRefusal.length > 0 && offer.id !== boardScreen.rematchRefusalOfferId) {
            boardScreen.rematchRefusal = ""
            boardScreen.rematchRefusalWaits = false
        }
    }
    readonly property bool acceptingRematch: boardScreen.rematchOffer !== null &&
        boardScreen.acceptingInvitationId === boardScreen.rematchOffer.id
    readonly property bool rematchShown: boardScreen.rematchOffered || boardScreen.rematchOffer !== null
    readonly property string rematchLabel: boardScreen.rematchOffer === null ? "Rematch"
        : boardScreen.acceptingRematch ? "Accepting…" : "Accept rematch"
    readonly property bool replayActionsShown: boardScreen.rematchShown || boardScreen.newOpponentOffered
    property bool finishedReviewSupported: true
    property string reviewInitialFenGameId: ""
    property string reviewInitialFen: ""
    property string reviewTerminalLineHash: ""
    property bool reviewHistoryComplete: false
    property bool finishedPgnFallback: false
    readonly property bool finishedGameSelected: boardScreen.gameOver && boardScreen.gameId.length > 0 &&
        (!boardScreen.requestedGameId || boardScreen.requestedGameId === boardScreen.gameId)
    readonly property bool reviewBlockedByCooldown: boardScreen.gameExportCoolingDown &&
        !(boardScreen.retainedReviewAvailable && boardScreen.finishedGameSelected &&
          boardScreen.reviewInitialFen.length > 0 && boardScreen.reviewTerminalLineHash.length > 0)
    property bool awaitingGameStart: false
    property string finalPositionGameId: ""
    readonly property bool awaitingFinalPosition: boardScreen.finalPositionGameId.length > 0 &&
        boardScreen.finalPositionGameId === (boardScreen.requestedGameId || boardScreen.gameId)
    // A snapshot can freeze gameplay with stale mode. Checking only the stream
    // flag hides Review on reattachment, and requiring an outcome strands it.
    property string observedFinishGameId: ""
    readonly property string waitingReviewGameId: boardScreen.awaitingFinalPosition &&
        boardScreen.observedFinishGameId === boardScreen.finalPositionGameId &&
        !boardScreen.finishedGameSelected ? boardScreen.finalPositionGameId : ""
    readonly property string reviewableGameId: boardScreen.finishedGameSelected
        ? boardScreen.gameId : boardScreen.waitingReviewGameId
    readonly property bool gameplayAvailable: !boardScreen.gameOver &&
        !boardScreen.awaitingGameStart && !boardScreen.awaitingFinalPosition
    readonly property bool moveInputAvailable: boardScreen.gameplayAvailable &&
        !boardScreen.moveSubmissionCoolingDown && boardScreen.streamError.length === 0
    property bool showGameOverDialog: false
    // Submitted and not yet settled by a BoardState or a rejection.
    readonly property bool moveSending: moveRequestGate.pending !== null
    // A move on its way: parked for Confirm, waiting for its promotion piece,
    // or submitted and not yet settled by a BoardState.
    readonly property bool moveUnsettled: moveRequestGate.pending !== null ||
        boardScreen.pendingMoveConfirmation !== null || boardScreen.pendingPromotion !== null
    // As in lichess mobile, only a real-time game that is still playable keeps
    // you on the board. Correspondence and untimed games let you leave between
    // moves, but not with a move on its way.
    readonly property bool canNavigateHome: boardScreen.gameOver || boardScreen.awaitingBoard ||
        boardScreen.awaitingGameStart || boardScreen.awaitingFinalPosition ||
        boardScreen.streamWaitReason.length > 0 || boardScreen.moveSubmissionCoolingDown ||
        boardScreen.gameActionCoolingDown || boardScreen.streamError.length > 0 ||
        (boardScreen.noRealtimeClock && !boardScreen.moveUnsettled)
    // The account's ongoing games in Home's order ([{game_id, is_my_turn,
    // board_supported}]), kept on main.qml's root, and Home's way of opening one.
    property var accountOngoingGames: []
    property var openGame: function() {}
    // lichess mobile's "Go to the next game": the other ongoing games where it
    // is your move, starting after this one in Home's order and wrapping round.
    // Only games Home can resume count.
    readonly property var nextGameIds: {
        var games = boardScreen.accountOngoingGames || []
        var current = boardScreen.reviewSelectionId
        var start = games.findIndex(function(row) { return row.game_id === current })
        var ids = []
        for (var step = 1; step <= games.length; ++step) {
            var game = games[(start + step) % games.length]
            if (game && game.game_id && game.game_id !== current && game.is_my_turn === true &&
                    game.board_supported !== false && ids.indexOf(game.game_id) === -1) ids.push(game.game_id)
        }
        return ids
    }
    // Offered in the strip while this game is playable without a real-time
    // clock, not with a move on its way or an offer waiting for your answer.
    readonly property bool nextGameOffered: boardScreen.noRealtimeClock && boardScreen.gameplayAvailable &&
        boardScreen.streamError.length === 0 && !boardScreen.viewingHistory && !boardScreen.moveUnsettled &&
        !boardScreen.exploring &&
        !boardScreen.drawOfferedByOpponent && !boardScreen.takebackOfferedByOpponent &&
        boardScreen.nextGameIds.length > 0
    // Explore is offered where lichess mobile offers its analysis board in a
    // game: correspondence and untimed games, while playable, between moves.
    readonly property bool exploreOffered: boardScreen.noRealtimeClock && boardScreen.gameplayAvailable &&
        boardScreen.streamError.length === 0 && !boardScreen.moveUnsettled && !boardScreen.exploring &&
        boardScreen.liveFen.length > 0 && !!boardScreen.backendSender && !!boardScreen.nextRequestId
    property string gameResult: ""
    property string gameReason: ""
    property string resultPerspective: ""
    property bool annotationMode: false
    property var boardAnnotations: []
    property bool liveClockEnabled: true
    property int clockPulse: 0
    // From SteadyClock, like the clocks' receipt times.
    property double clockNowMs: SteadyClock.now() + boardScreen.clockPulse * 0
    onVisibleChanged: if (boardScreen.visible) boardScreen.clockPulse += 1
    onLiveClockEnabledChanged: if (boardScreen.liveClockEnabled) boardScreen.clockPulse += 1
    // Binding re-arms on a positive snapshot. Alternatives are polling zero or restarting on every message.
    readonly property double activeCountdownMs: {
        if (boardScreen.correspondenceRemainingMs !== null) return boardScreen.correspondenceRemainingMs
        var firstMoveMs = boardScreen.displayFirstMoveTimeMs()
        return firstMoveMs === null ? boardScreen.displayClockFor(boardScreen.turn) : firstMoveMs
    }
    onDisplayedClockChanged: {
        // A fresh snapshot shifts the tick phase even when the interval stays equal.
        if (clockTimer.running) clockTimer.rearm()
        if (swissDeadlineTimer.running) swissDeadlineTimer.restart()
    }
    ClockTickTimer {
        id: clockTimer
        objectName: "boardClockTimer"
        interval: boardScreen.clockRefreshIntervalMs()
        running: boardScreen.visible &&
            boardScreen.liveClockEnabled &&
            (boardScreen.correspondenceRemainingMs !== null || boardScreen.displayedClock.firstMoveMs !== null ||
                (boardScreen.initialClockMs !== null && !boardScreen.mainClockPaused)) &&
            boardScreen.activeCountdownMs > 0 &&
            !boardScreen.gameOver && !boardScreen.awaitingFinalPosition &&
            boardScreen.streamError.length === 0 &&
            boardScreen.fen.length > 0
        onTicked: boardScreen.clockPulse += 1
    }

    // Single choke point for "a move is fully resolved (including any
    // promotion piece) and ready to send" -- either sends it immediately, or
    // (when moveConfirmation is on) parks it in pendingMoveConfirmation for
    // confirmPendingMove/cancelPendingMove to resolve. Every move played on
    // the board goes through here rather than calling submitMove directly, so
    // the confirmation gate can't accidentally be bypassed by one call site
    // while another respects it. A firing premove is the one exception: lila
    // sends it unconfirmed (round ctrl.ts sendMove skips confirmation for a
    // premove), since waiting for Confirm on your own clock defeats it.
    // Which speeds each choice confirms, as lila's submitMovePref reads its
    // bits: correspondence is days per move and unlimited no clock at all
    // (lila hasCorrespondenceClock, isUnlimited), and Always leaves bullet
    // out, which lichess's choices have no bit for.
    function confirmsMovesAt(choice, speed) {
        if (choice === "always") return speed !== "bullet" && speed !== "ultraBullet"
        if (choice === "correspondence_unlimited") return speed === "correspondence" || speed === "unlimited"
        if (choice === "correspondence") return speed === "correspondence"
        return false
    }

    function requestMove(from, to, promotion) {
        if (!boardScreen.moveInputAvailable || moveRequestGate.pending !== null || boardScreen.exploring) return
        if (boardScreen.moveConfirmation) {
            // The dock confirms the board's move, which Moves or Game
            // actions would cover, and a tap there would act under the dock.
            if (boardScreen.viewingHistory) boardScreen.returnToLive()
            boardScreen.showMoves = false
            boardScreen.showGameActions = false
            var parked = {from: from, to: to, promotion: promotion, previewRequestId: null}
            var canPreview = !!boardScreen.backendSender && !!boardScreen.nextRequestId &&
                boardScreen.liveFen.length > 0
            if (canPreview) parked.previewRequestId = boardScreen.nextRequestId()
            boardScreen.pendingMoveConfirmation = parked
            // Asks for the position after the move; the dock names it at once
            // and the board shows it when the reply lands (showConfirmationPreview).
            if (canPreview) {
                boardScreen.backendSender({type: "MakeAnalysisMove", fen: boardScreen.liveFen, from: from, to: to,
                                           promotion: promotion || null, request_id: parked.previewRequestId})
            }
        } else {
            boardScreen.submitMove(from, to, promotion)
        }
    }

    function showConfirmationPreview(msg) {
        var move = boardScreen.pendingMoveConfirmation
        if (move === null || msg.request_id !== move.previewRequestId || msg.from_fen !== boardScreen.liveFen ||
                boardScreen.viewingHistory || boardScreen.fen !== boardScreen.liveFen ||
                boardScreen.confirmationPreview !== null) return
        var previous = boardScreen.captureBoardAppearance()
        boardScreen.confirmationPreview = {fen: msg.fen, from: move.from, to: move.to, inCheck: msg.in_check === true}
        // The moved piece and the last-move marks now show the move, so the
        // source frame and target mark go with the repaint of those squares.
        boardScreen.selectedSquare = ""
        boardScreen.fen = msg.fen
        boardScreen.refreshBoard(previous)
    }

    function submitMove(from, to, promotion) {
        if (!boardScreen.moveInputAvailable || !boardScreen.nextRequestId || moveRequestGate.pending !== null ||
                boardScreen.exploring || boardScreen.ownMovesHeld) return false
        if (!moveRequestGate.submit(from, to, promotion,
                boardScreen.nextRequestId(), boardScreen.livePositionId,
                boardScreen.moveLabel(from, to, promotion))) return false
        boardScreen.selectedSquare = ""
        boardScreen.chatLineAtMove = {fromFen: boardScreen.liveFen, line: gameChat.line,
                                      inView: boardScreen.chatLineInView()}
        boardScreen.boardNotice = null
        return true
    }

    function rollbackMovePreview(deferRefresh) {
        if (boardScreen.previewFen.length === 0) return
        var previous = deferRefresh ? null : boardScreen.captureBoardAppearance()
        // A premove's piece picker planned on this preview goes with it:
        // choosing would otherwise play the premove as the move instead.
        var picker = boardScreen.pendingPromotion
        if (picker && picker.premove === true && picker.previewFen === boardScreen.previewFen)
            boardScreen.pendingPromotion = null
        boardScreen.previewFen = ""
        boardScreen.confirmationPreview = null
        boardScreen.fen = boardScreen.liveFen
        boardScreen.turn = boardScreen.liveTurn
        boardScreen.previewClock = null
        boardScreen.clockPulse += 1
        boardScreen.lastMove = boardScreen.liveLastMove
        boardScreen.inCheck = boardScreen.liveInCheck
        if (previous) boardScreen.refreshBoard(previous)
    }

    function toggleAnnotation(from, to) {
        if (from.length === 0 || to.length === 0) return
        var next = []
        var removed = false
        for (var i = 0; i < boardScreen.boardAnnotations.length; i++) {
            var annotation = boardScreen.boardAnnotations[i]
            if (annotation.from === from && annotation.to === to) {
                removed = true
            } else {
                next.push(annotation)
            }
        }
        if (!removed) next.push({from: from, to: to})
        boardScreen.boardAnnotations = next
    }

    function clearAnnotations() {
        boardScreen.boardAnnotations = []
    }

    function setAnnotationMode(enabled) {
        boardScreen.annotationMode = enabled
        boardScreen.clearMovePrompts()
    }

    // The legal move's SAN ("Nf3", "O-O", "exd8=Q+"), else its squares. The
    // backend names every legal move; older snapshots and premoves (not yet
    // legal) have no name, and their squares stay unambiguous.
    function moveLabel(from, to, promotion) {
        var wanted = promotion || null
        for (var i = 0; i < boardScreen.legalMoves.length; i++) {
            var move = boardScreen.legalMoves[i]
            if (move.from === from && move.to === to && (move.promotion || null) === wanted && move.san)
                return move.san
        }
        return from + "–" + to + (wanted ? "=" + wanted.toUpperCase() : "")
    }

    // What a promotion lands as, without the piece: "a8" or "bxa8" from the
    // queen's SAN, else the squares. The picker then names the move it completes.
    function promotionMoveLabel(from, to) {
        for (var i = 0; i < boardScreen.activeLegalMoves.length; i++) {
            var move = boardScreen.activeLegalMoves[i]
            if (move.from === from && move.to === to && move.promotion && move.san) {
                var cut = move.san.indexOf("=")
                if (cut > 0) return move.san.substring(0, cut)
            }
        }
        return from + "–" + to
    }

    function confirmPendingMove() {
        // Kept parked while a takeback request is sent: Confirm then sends it.
        if (boardScreen.pendingMoveConfirmation === null || boardScreen.ownMovesHeld) return
        var move = boardScreen.pendingMoveConfirmation
        var preview = boardScreen.confirmationPreview
        boardScreen.pendingMoveConfirmation = null
        if (boardScreen.submitMove(move.from, move.to, move.promotion)) {
            // The played position stays up: the backend's MovePreview repeats
            // it, and MoveRejected rolls it back through previewFen.
            if (preview !== null) boardScreen.previewFen = preview.fen
        } else if (preview !== null) {
            boardScreen.restoreLiveFromConfirmation(false)
        }
    }

    // Puts the game's position back after a parked move's preview.
    function restoreLiveFromConfirmation(deferRefresh) {
        if (boardScreen.confirmationPreview === null) return
        var previous = deferRefresh ? null : boardScreen.captureBoardAppearance()
        boardScreen.confirmationPreview = null
        boardScreen.fen = boardScreen.liveFen
        if (previous) boardScreen.refreshBoard(previous)
    }

    // deferRefresh: the caller repaints the squares itself (see rollbackMovePreview).
    function cancelPendingMove(deferRefresh) {
        var parked = boardScreen.pendingMoveConfirmation !== null
        boardScreen.pendingMoveConfirmation = null
        // Only a parked move's preview: after Confirm it belongs to the
        // submitted move until MovePreview or a rollback replaces it.
        if (parked) boardScreen.restoreLiveFromConfirmation(deferRefresh)
        boardScreen.selectedSquare = ""
    }

    function clearMovePrompts(deferRefresh) {
        boardScreen.cancelPendingMove(deferRefresh)
        boardScreen.pendingPromotion = null
    }

    function moveRows() {
        return chessDisplay.moveRows(boardScreen.moveHistory, [], [], boardScreen.positionHistory[0])
    }

    // The last `count` score-sheet lines up to the displayed move: the latest
    // move while live, the viewed one while browsing, so the strip under the
    // toolbar always holds the move the board shows.
    function recentMoveRows(count) {
        // Explore lists its own line, numbered from the game's position.
        var exploring = boardScreen.exploring && boardScreen.exploreRoot !== null
        var rows = exploring ? boardScreen.exploreRows() : boardScreen.moveRows()
        if (rows.length <= count) return rows
        var shown = exploring ? boardScreen.exploreIndex
            : boardScreen.historyIndex < 0 ? boardScreen.moveHistory.length : boardScreen.historyIndex
        var initialFen = exploring ? boardScreen.exploreRoot.fen : boardScreen.positionHistory[0]
        var shownRow = shown > 0 ? chessDisplay.moveRowIndex(shown, initialFen) : 0
        var last = Math.min(rows.length - 1, Math.max(shownRow, count - 1))
        return rows.slice(last - count + 1, last + 1)
    }

    function sameHistory(incoming, current) {
        return incoming.length === current.length && incoming.every(function (entry, index) {
            return entry === current[index]
        })
    }

    // A queued premove belongs to the next ply on this line. Checking turn and
    // legality alone misses takebacks, and canceling all full snapshots loses
    // valid premoves when a reconnect delivers the opponent's next move.
    function extendsLiveHistory(msg, addedPlies) {
        var positions = msg.position_history
        var moves = msg.move_history
        return positions && moves &&
            positions.length === boardScreen.positionHistory.length + addedPlies &&
            moves.length === boardScreen.moveHistory.length + addedPlies &&
            positions[positions.length - 1] === msg.fen &&
            boardScreen.sameHistory(positions.slice(0, -addedPlies), boardScreen.positionHistory) &&
            boardScreen.sameHistory(moves.slice(0, -addedPlies), boardScreen.moveHistory)
    }

    function confirmsPreviewAndReply(msg, queued) {
        // The full line must confirm the exact preview and its next reply.
        // Legal moves alone can match a rewrite, and accepting any longer line can fire late.
        return queued.previewFen && queued.previewRequestId === msg.resolved_move_request_id &&
            moveRequestGate.matches(msg.game_id, msg.resolved_move_request_id) &&
            msg.turn === boardScreen.yourColor && msg.your_color === boardScreen.yourColor &&
            msg.your_color_unverified !== true && Number.isInteger(msg.position_id) &&
            boardScreen.extendsLiveHistory(msg, 2) &&
            msg.position_history[boardScreen.positionHistory.length] === queued.previewFen
    }

    function showHistoryPosition(index) {
        if (boardScreen.positionHistory.length === 0) return
        var previous = boardScreen.captureBoardAppearance()
        var latest = boardScreen.positionHistory.length - 1
        var bounded = Math.max(0, Math.min(index, latest))
        // A parked move's preview goes before the frame is chosen.
        boardScreen.clearMovePrompts(true)
        // Going back drops a queued premove, as lila's jump does
        // (chessground.cancelMove): it would otherwise fire while the board
        // shows another position.
        if (bounded < latest) boardScreen.cancelPremove()
        // Clear only the displayed preview when going back. Keeping it could
        // let a rejection replace a historical frame, while canceling the move
        // gate would let a second request overtake an in-flight POST.
        if (bounded < latest) boardScreen.rollbackMovePreview(true)
        boardScreen.historyIndex = bounded
        boardScreen.fen = boardScreen.previewFen || boardScreen.positionHistory[bounded]
        boardScreen.clearAnnotations()
        boardScreen.refreshBoard(previous)
    }

    function returnToLive() {
        if (boardScreen.positionHistory.length === 0) return
        boardScreen.showHistoryPosition(boardScreen.positionHistory.length - 1)
    }

    // Display-order files/ranks, flipped when playing black so the local player's
    // own pieces render at the bottom, matching standard chess-app convention.
    // Written as two plain literals rather than slice().reverse() -- qmllint
    // infers a QVariantList type for these array literals under Qt6's stricter
    // QML type system, which doesn't reliably expose Array.prototype methods.
    // Lichess's own low-time threshold (ui/lib clockCtrl.ts emergMs, also the
    // lichess-org/mobile app's, issue #785): 1/8 of the starting clock,
    // clamped to [10s, 60s] -- a 3-minute blitz game's "low time" kicks in a
    // lot sooner than a 2-hour classical game's does -- and for a clock that
    // starts under a minute a fifth of it, at least 2s. Returns false (not
    // low) for an untimed/correspondence game, where totalMs is null.
    function isLowTime(ms, totalMs) {
        if (totalMs === null || totalMs === undefined) return false
        var threshold = totalMs < 60000 ? Math.max(2000, totalMs * 0.2) : Math.max(10000, totalMs / 8)
        return ms < Math.min(60000, threshold)
    }

    function filesRanks() {
        var showBlackAtBottom = (boardScreen.yourColor === "black") !== boardScreen.manualFlip
        if (showBlackAtBottom) {
            return {files: ["h","g","f","e","d","c","b","a"], ranks: ["1","2","3","4","5","6","7","8"]}
        }
        return {files: ["a","b","c","d","e","f","g","h"], ranks: ["8","7","6","5","4","3","2","1"]}
    }

    function checkedKingSquare() {
        var fen = boardScreen.fen
        // A previewed or explored move gives check to the side it hands the move to.
        var shown = boardScreen.confirmationPreview || boardScreen.exploreStep
        if (shown) {
            return shown.inCheck
                ? chessDisplay.kingSquare(boardScreen.buildPieceMap(fen), chessDisplay.sideToMove(fen)) : ""
        }
        if (boardScreen.isViewingHistory()) {
            var inCheck = boardScreen.historyIndex === 0 ? boardScreen.initialInCheck :
                chessDisplay.moveGivesCheck(boardScreen.moveHistory[boardScreen.historyIndex - 1])
            return inCheck
                ? chessDisplay.kingSquare(boardScreen.buildPieceMap(fen), chessDisplay.sideToMove(fen)) : ""
        }
        return boardScreen.inCheck
            ? chessDisplay.kingSquare(boardScreen.buildPieceMap(fen), boardScreen.turn) : ""
    }

    // Cached once per redraw instead of recomputed by each of the 64 squares'
    // own bindings. Each of these is itself a full board-width scan (a legal-
    // move-list filter, or a king search) -- QML property bindings only
    // re-evaluate when a real dependency changes, so binding these here once
    // and having each BoardSquare do a cheap array/string comparison against
    // the result is strictly less JS work per redraw than before, with
    // identical visual output. This doesn't change *how many* e-ink refreshes
    // happen (Qt Quick already skips repainting a square whose computed color
    // didn't actually change either way) -- it only cuts redundant CPU work,
    // which matters for how quickly a frame is ready to hand to the display.
    property var selectedDestinations: boardScreen.targetsFrom(boardScreen.selectedSquare)
    property var selectedDestinationLookup: boardScreen.squareLookup(boardScreen.selectedDestinations)
    property string checkedSquare: boardScreen.checkedKingSquare()
    // Which color renders at the bottom of the board -- your side unless
    // manually flipped. The player bars below key off this so they follow
    // board orientation exactly (flip the board, the bars/clocks swap too),
    // the same behavior lichess mobile documents for its own Flip board.
    property string bottomColor: ((boardScreen.yourColor === "black") !== boardScreen.manualFlip) ? "black" : "white"
    property string topColor: bottomColor === "white" ? "black" : "white"

    function nameFor(color) {
        if (color === boardScreen.yourColor) {
            if (boardScreen.yourName.length > 0) return boardScreen.yourName
            return boardScreen.username.length > 0 ? boardScreen.username : "You"
        }
        return boardScreen.opponentName.length > 0 ? boardScreen.opponentName : "Opponent"
    }

    function ratingFor(color) {
        return color === boardScreen.yourColor
            ? boardScreen.yourRating
            : boardScreen.opponentRating
    }

    function titleFor(color) {
        return color === boardScreen.yourColor
            ? (boardScreen.yourStatusTitle || boardScreen.yourTitle)
            : (boardScreen.opponentStatusTitle || boardScreen.opponentTitle)
    }

    function provisionalFor(color) {
        return color === boardScreen.yourColor
            ? boardScreen.yourProvisional
            : boardScreen.opponentProvisional
    }

    function presenceFor(color) {
        if (boardScreen.gameOver) return ""
        var isOpponent = color !== boardScreen.yourColor
        if (isOpponent && boardScreen.opponentGone) return "Disconnected"
        var known = isOpponent
            ? boardScreen.opponentStatusKnown
            : boardScreen.yourStatusKnown
        if (!known) return ""
        var playing = isOpponent ? boardScreen.opponentPlaying : boardScreen.yourPlaying
        var online = isOpponent ? boardScreen.opponentOnline : boardScreen.yourOnline
        if (playing) return "Playing"
        return online ? "Online" : "Offline"
    }

    function streamingFor(color) {
        return color === boardScreen.yourColor
            ? boardScreen.yourStreaming
            : boardScreen.opponentStreaming
    }

    function patronFor(color) {
        return color === boardScreen.yourColor
            ? boardScreen.yourPatron
            : boardScreen.opponentPatron
    }

    function flairFor(color) {
        return color === boardScreen.yourColor
            ? boardScreen.yourFlair
            : boardScreen.opponentFlair
    }

    function clockAgeMs() {
        var receivedAt = boardScreen.displayedClock.receivedAt
        return receivedAt > 0 ? Math.max(0, boardScreen.clockNowMs - receivedAt) : 0
    }

    function clockElapsedMs() {
        return Math.floor(boardScreen.clockAgeMs() / 1000) * 1000
    }

    function displayClockFor(color) {
        var base = color === "white" ? boardScreen.whiteTimeMs : boardScreen.blackTimeMs
        if (!boardScreen.liveClockEnabled || boardScreen.mainClockPaused ||
                color !== boardScreen.turn || boardScreen.gameOver) {
            return base
        }
        return Math.max(0, base - boardScreen.clockElapsedMs())
    }

    // A Swiss game is not aborted for want of a first move: Lichess starts
    // the mover's clock at the deadline (lila RoundAsyncActor NoStart) and
    // sends the Board API stream nothing then. The backend, asked once the
    // countdown runs out, answers with the clock running.
    readonly property bool swissFirstMoveLapsed: boardScreen.pairedEvent === "swiss" &&
        boardScreen.gameplayAvailable && boardScreen.displayFirstMoveTimeMs() === 0
    onSwissFirstMoveLapsedChanged: {
        if (boardScreen.swissFirstMoveLapsed) boardScreen.askForSwissClock()
    }
    function askForSwissClock() {
        if (boardScreen.backendSender)
            boardScreen.backendSender({type: "RequestBoardSnapshot", game_id: boardScreen.gameId})
    }
    // With the live clock off nothing counts the deadline down, so a timer set
    // from each board asks at the deadline. An answer that comes too early
    // still names the deadline, and sets the timer again.
    Timer {
        id: swissDeadlineTimer
        objectName: "swissDeadlineTimer"
        running: boardScreen.pairedEvent === "swiss" && boardScreen.gameplayAvailable &&
            !boardScreen.liveClockEnabled && boardScreen.displayedClock.firstMoveMs > 0
        interval: Math.max(1, boardScreen.displayedClock.firstMoveMs || 0)
        onTriggered: boardScreen.askForSwissClock()
    }

    function displayFirstMoveTimeMs() {
        var remaining = boardScreen.displayedClock.firstMoveMs
        return remaining === null ? null : Math.max(0, remaining - boardScreen.clockElapsedMs())
    }

    function correspondenceClockLabel(color) {
        var remaining = boardScreen.correspondenceRemainingMs
        return remaining === null || color !== boardScreen.activeTurnColor
            ? "" : chessDisplay.formatCorrespondenceClock(remaining)
    }

    function clockRefreshIntervalMs() {
        var ms = boardScreen.activeCountdownMs
        if (boardScreen.correspondenceRemainingMs !== null) {
            return Math.max(1, chessDisplay.nextCorrespondenceTickMs(ms) - boardScreen.clockAgeMs() % 1000)
        }
        if (ms <= 15000) return 1000
        var boundary = ms <= 60000 ? 15000 : 60000
        var cadence = ms <= 60000 ? 5000 : 10000
        // Whole-second crossings preserve the e-ink cadence. Other options: raw millisecond aging or continuous one-second polling.
        var untilBoundary = Math.ceil((ms - boundary) / 1000) * 1000 - boardScreen.clockAgeMs() % 1000
        return Math.min(cadence, untilBoundary)
    }

    function gameActionsLabel() {
        if (boardScreen.pendingGameAction.length > 0) return "Working…"
        if (boardScreen.gameOver) return "Game over"
        if (boardScreen.gameActionCoolingDown) return "Actions paused"
        if (boardScreen.offerActionsAvailable && boardScreen.drawOfferedByOpponent) return "Draw offer"
        if (boardScreen.offerActionsAvailable && boardScreen.takebackOfferedByOpponent) return "Takeback offer"
        // Names what the button now does: the status line points to it.
        if (boardScreen.opponentGone) return !boardScreen.canClaimDeparture ? "Opponent left"
            : boardScreen.cannotMateOpponent ? "Claim draw" : "Claim victory"
        if (boardScreen.offerActionsAvailable && boardScreen.drawOfferedByYou) return "Draw pending"
        if (boardScreen.offerActionsAvailable && boardScreen.takebackOfferedByYou) return "Takeback pending"
        return "Actions"
    }

    // The narrowest width at which `text` wraps to `lines` lines at the
    // caption size, word by word as Text wraps it, with a pixel or two to
    // spare for Text's own layout.
    function captionWidthForLines(text, lines) {
        var words = text.split(" ")
        var linesAt = function(width) {
            var count = 1
            var line = ""
            for (var i = 0; i < words.length; i++) {
                var candidate = line.length > 0 ? line + " " + words[i] : words[i]
                if (line.length > 0 && captionMetrics.advanceWidth(candidate) > width) {
                    count++
                    line = words[i]
                } else {
                    line = candidate
                }
            }
            return count
        }
        var low = 0
        for (var i = 0; i < words.length; i++) low = Math.max(low, Math.ceil(captionMetrics.advanceWidth(words[i])))
        var high = Math.max(low, Math.ceil(captionMetrics.advanceWidth(text)))
        while (low < high) {
            var middle = Math.floor((low + high) / 2)
            if (linesAt(middle) <= lines) high = middle
            else low = middle + 1
        }
        return high + 2
    }

    FontMetrics {
        id: captionMetrics
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
    }

    function topStatusText() {
        if (boardScreen.gameOver && boardScreen.showGameOverDialog) return ""
        if (boardScreen.streamError.length > 0)
            return boardScreen.awaitingFinalPosition ? "Game ended · " + boardScreen.streamError : boardScreen.streamError
        if (boardScreen.awaitingFinalPosition) return "Game ended · waiting for the final position"
        // A takeback's wait, or a lost move's, goes on through a reconnect, so
        // its line says so.
        var takebackWait = !boardScreen.streamReconnecting ? ""
            : boardScreen.lostMoveWatch !== null ? boardScreen.lostMoveWaitText()
            : boardScreen.takebackWaitText().length > 0 ? boardScreen.takebackWaitText()
            : boardScreen.takebackUnconfirmed ? "Waiting for the takeback…"
            : boardScreen.lostMoveUnconfirmed ? "Waiting for the board…" : ""
        var withTakebackWait = function(line) { return takebackWait.length > 0 ? line + " · " + takebackWait : line }
        if (boardScreen.streamReconnecting && boardScreen.streamWaitReason === "unavailable")
            return withTakebackWait("Lichess game updates temporarily unavailable")
        if (boardScreen.streamReconnecting && boardScreen.streamWaitReason === "rate_limited")
            return withTakebackWait("Lichess is limiting game updates")
        if (boardScreen.awaitingGameStart) return "Waiting for game to start"
        if (boardScreen.streamReconnecting) {
            var detail = [boardScreen.statusText, takebackWait].filter(function(part) { return part.length > 0 })
            return detail.length > 0 ? "Reconnecting · " + detail.join(" · ") : "Reconnecting…"
        }
        // Names the decision its Accept/Decline pair answers on this line,
        // ahead of any notice still showing, so Accept never reads as an
        // answer to the notice.
        if (boardScreen.incomingOffer.length > 0) {
            var offer = boardScreen.incomingOffer === "draw" ? "Draw offered" : "Takeback offered"
            return boardScreen.statusText.length > 0 ? offer + " · " + boardScreen.statusText : offer
        }
        // A confirmation (Berserk, a time gift) follows the live line rather
        // than replacing it: Berserk comes at the start, while the first-move
        // countdown matters most.
        var confirmation = boardScreen.boardNotice !== null && boardScreen.boardNotice.confirmation === true
        if (boardScreen.statusText.length > 0 && !confirmation) {
            return boardScreen.awaitingBoard && boardScreen.finalPositionUnavailable
                ? boardScreen.statusText + "\n" + boardScreen.finalPositionNotice : boardScreen.statusText
        }
        var line = boardScreen.liveStatusText()
        return confirmation ? line + " · " + boardScreen.statusText : line
    }

    // How the explored position ends the line, as Review's Explore names it.
    function exploreEndText() {
        var status = boardScreen.exploreStep ? boardScreen.exploreStep.status : ""
        if (status === "checkmate") return "Exploring · checkmate, line ends"
        if (status === "stalemate") return "Exploring · stalemate, line ends"
        if (status === "insufficient_material") return "Exploring · drawn, insufficient material"
        if (status === "fifty_moves") return "Exploring · drawn, fifty-move rule"
        return ""
    }

    // The line for the game as it stands, when no notice takes it.
    function liveStatusText() {
        if (boardScreen.awaitingBoard) return "Loading game…"
        if (boardScreen.gameOver) return "Game over"
        // Says that nothing here is sent, and what the game did meanwhile.
        if (boardScreen.exploring)
            return boardScreen.exploreGameChange || boardScreen.exploreEndText() || "Exploring · moves are not sent"
        if (boardScreen.viewingHistory) {
            if (boardScreen.historyIndex === 0) return "Viewing starting position"
            // Numbered like the Moves sheet. A ply count contradicts it after
            // Black's moves and for custom starts.
            return "Viewing " + chessDisplay.plyLabel(boardScreen.historyIndex,
                boardScreen.positionHistory[0], boardScreen.moveHistory[boardScreen.historyIndex - 1] || "")
        }
        if (boardScreen.moveSubmissionCoolingDown) {
            return boardScreen.moveSubmissionUnavailable
                ? "Lichess move submission is temporarily unavailable"
                : "Lichess is limiting moves"
        }
        if (moveRequestGate.pending !== null) {
            var pending = moveRequestGate.pending
            return "Submitting " + (pending.label || pending.from + "–" + pending.to +
                (pending.promotion ? "=" + pending.promotion.toUpperCase() : ""))
        }
        if (boardScreen.lostMoveWatch !== null) return boardScreen.lostMoveWaitText()
        if (boardScreen.takebackWaitText().length > 0) return boardScreen.takebackWaitText()
        if (boardScreen.pendingPremove !== null) {
            return "Premove queued · " + boardScreen.pendingPremove.from + "–" +
                boardScreen.pendingPremove.to
        }
        if (boardScreen.annotationMode) return "Drawing · tap or drag"
        if (boardScreen.inCheck) {
            return boardScreen.turn === boardScreen.yourColor
                ? "Check — your move"
                : "Opponent is in check"
        }
        // Lichess counts the first move down for whichever side must make
        // it (ui/round view/expiration.ts); unmade, the game is aborted.
        if (boardScreen.displayFirstMoveTimeMs() !== null) {
            var firstMoveSeconds = Math.ceil(boardScreen.displayFirstMoveTimeMs() / 1000)
            return boardScreen.turn === boardScreen.yourColor
                ? "Move in ~" + firstMoveSeconds + "s"
                : "Opponent to move in ~" + firstMoveSeconds + "s"
        }
        // Waiting on a player who left is misleading; say what can happen next.
        if (boardScreen.opponentGone && boardScreen.turn !== boardScreen.yourColor) {
            // lila always counts down, but the protocol leaves the count optional.
            return boardScreen.canClaimDeparture
                ? (boardScreen.cannotMateOpponent ? "Opponent left · you can claim a draw"
                                                  : "Opponent left · you can claim victory")
                : boardScreen.claimWinInSeconds > 0
                ? "Opponent left · claim in ~" + boardScreen.claimWinInSeconds + "s"
                : "Opponent left"
        }
        return boardScreen.turn === boardScreen.yourColor
            ? "Your move"
            : "Waiting for opponent"
    }

    // The status marker fills while the player has to act. Same source as the
    // active clock, so the strip and the clock never disagree.
    function statusNeedsYou() {
        return boardScreen.incomingOffer.length > 0 || (boardScreen.activeTurnColor.length > 0 &&
            boardScreen.activeTurnColor === boardScreen.yourColor)
    }

    // One tap from the status line. Same scoped request as the Actions
    // dialog's buttons, so the backend checks the offer is still open.
    function respondToOffer(intent) {
        var action = boardScreen.incomingOffer === "draw" ? "Draw"
            : boardScreen.incomingOffer === "takeback" ? "Takeback" : ""
        if (action.length === 0 || !boardScreen.offerResponseEnabled) return
        boardScreen.requestOfferAction(action, intent)
    }

    // A staged move's target stays marked on the board while its prompt is
    // open, so the docked Confirm or promotion choice keeps its context.
    // Once the board shows the parked move played, its last-move marks do.
    readonly property string promptDestination: boardScreen.confirmationPreview !== null ? ""
        : boardScreen.pendingMoveConfirmation ? boardScreen.pendingMoveConfirmation.to
        : (boardScreen.pendingPromotion ? boardScreen.pendingPromotion.to : "")

    function requestGameAction(message, action, details) {
        if (boardScreen.gameId.length === 0 || boardScreen.awaitingBoard ||
                !boardScreen.gameplayAvailable || boardScreen.streamError.length > 0 ||
                boardScreen.gameActionCoolingDown || boardScreen.pendingActionRequest !== null ||
                !boardScreen.nextRequestId) return false
        message.request_id = boardScreen.nextRequestId()
        message.expected_game_id = boardScreen.gameId
        boardScreen.pendingActionRequest = Object.assign({}, details || {},
            {action: action, request_id: message.request_id})
        boardScreen.boardNotice = null
        boardScreen.backendSender(message)
        boardScreen.showGameActions = false
        return true
    }

    // Offering or accepting a takeback, as against declining or canceling one:
    // what the backend refuses while a move is sent.
    function asksTakeback(action, intent) {
        return action === "Takeback" && (intent === "offer" || intent === "accept")
    }

    // A cancel of ours (or a decline that withdraws ours) still waiting for
    // its answer.
    function withdrawalOut() {
        var pending = boardScreen.pendingActionRequest
        if (pending === null || pending.action !== "Takeback") return false
        // A request resumed on a board opened while it was out tells no
        // intent; `accept: false` is a cancel or a decline (as in
        // settleTakebackRequest).
        return pending.intent !== undefined ? !boardScreen.asksTakeback("Takeback", pending.intent)
                                            : pending.accept === false
    }

    function requestOfferAction(action, intent) {
        if (!boardScreen.offerActionsAvailable) return
        if (action === "Takeback" && boardScreen.takebackAnswersHeld) return
        // Lichess has withdrawn it already; only its board is still to come.
        if (action === "Takeback" && intent === "cancel" && boardScreen.takebackWithdrawalAnswered) return
        var asks = boardScreen.asksTakeback(action, intent)
        if (asks && (boardScreen.moveSending || boardScreen.takebackAsksHeld)) return
        var sent = boardScreen.requestGameAction({
            type: action + "Action",
            accept: intent === "offer" || intent === "accept",
            offer_intent: intent,
            expected_position_id: boardScreen.livePositionId
        }, action, {intent: intent})
        if (sent && action === "Takeback" && (intent === "accept" || intent === "decline") &&
                boardScreen.takebackOfferedByOpponent) boardScreen.watchAnsweredOffer(boardScreen.liveFen)
        // A cancel, or a decline while ours stands (Lichess cancels ours
        // first), withdraws our proposal: no opponent's no.
        if (sent && action === "Takeback" && !asks && boardScreen.takebackOfferedByYou)
            boardScreen.takebackWithdrawnByYou = true
        // As lila's takebackYes, which proposes and accepts: the premove and
        // the game's piece choice planned on the move going back are dropped.
        // Explore's own picker is not the game's.
        if (sent && asks) {
            boardScreen.watchTakeback(boardScreen.liveFen)
            boardScreen.cancelPremove()
            if (boardScreen.pendingPromotion !== null && boardScreen.pendingPromotion.explore !== true)
                boardScreen.pendingPromotion = null
        }
    }

    function resetGameActionControls() {
        if (gameActionsLoader.item) gameActionsLoader.item.resetActions()
    }
    // filesRanks() itself is cheap, but it's read by all 64 squares plus 16
    // rank/file labels every redraw, each call allocating two fresh arrays --
    // same "compute once, index many" reasoning as selectedDestinations above.
    property var fr: boardScreen.filesRanks()
    // Full FEN decode, done once per redraw here rather than once per square
    // (64 full string walks otherwise, since pieceAt() used to re-parse the
    // whole placement field on every single call -- checkedKingSquare() alone
    // was already calling it 64 times by itself).
    property var pieceMap: boardScreen.buildPieceMap(boardScreen.fen)
    property var lastMoveSquareLookup: boardScreen.squareLookup(boardScreen.displayedLastMoveSquares())
    property var flashSquareLookup: boardScreen.squareLookup(boardScreen.flashSquares)
    property int materialBalance: boardScreen.calculateMaterialBalance(boardScreen.pieceMap)

    function squareLookup(squares) {
        var lookup = {}
        for (var i = 0; i < squares.length; i++) lookup[squares[i]] = true
        return lookup
    }

    function buildPieceMap(fen) {
        var map = {}
        var placement = fen.split(" ")[0]
        var rows = placement.split("/")
        for (var rankIndex = 0; rankIndex < rows.length; rankIndex++) {
            var row = rows[rankIndex]
            if (row === undefined) continue
            var col = 0
            for (var i = 0; i < row.length; i++) {
                var c = row[i]
                if (c >= '1' && c <= '8') {
                    col += parseInt(c)
                } else {
                    map[String.fromCharCode(97 + col) + (8 - rankIndex)] = c
                    col += 1
                }
            }
        }
        return map
    }

    function isViewingHistory() {
        return boardScreen.historyIndex >= 0 &&
            boardScreen.historyIndex < boardScreen.positionHistory.length - 1
    }

    function displayedLastMoveSquares() {
        // The move waiting for Confirm is marked whatever the last-move
        // setting, so its from and to squares always show what will be sent.
        if (boardScreen.confirmationPreview !== null)
            return [boardScreen.confirmationPreview.from, boardScreen.confirmationPreview.to]
        if (!boardScreen.highlightLastMove) return []
        if (boardScreen.exploreStep) return boardScreen.exploreStep.lastMove || []
        if (!boardScreen.isViewingHistory()) return boardScreen.lastMove || []
        if (boardScreen.historyIndex === 0) return []
        var previousFen = boardScreen.positionHistory[boardScreen.historyIndex - 1]
        return chessDisplay.moveEndpoints(previousFen,
            boardScreen.buildPieceMap(previousFen),
            boardScreen.buildPieceMap(boardScreen.fen),
            boardScreen.chess960
        )
    }

    function changedSquaresBetweenFens(previousFen, currentFen) {
        var previous = boardScreen.buildPieceMap(previousFen)
        var current = boardScreen.buildPieceMap(currentFen)
        var files = ["a","b","c","d","e","f","g","h"]
        var ranks = ["1","2","3","4","5","6","7","8"]
        var out = []
        for (var r = 0; r < ranks.length; r++) {
            for (var f = 0; f < files.length; f++) {
                var square = files[f] + ranks[r]
                if ((previous[square] || "") !== (current[square] || "")) out.push(square)
            }
        }
        return out
    }

    function addRefreshSquare(squares, squareName) {
        if (squareName && squares.indexOf(squareName) === -1) squares.push(squareName)
    }

    // Compare the displayed positions. Diffing live FENs misses history jumps,
    // and reading derived bindings inside a transition can use the old marks.
    function captureBoardAppearance() {
        return {fen: boardScreen.fen, lastMove: boardScreen.displayedLastMoveSquares(),
                checkedKing: boardScreen.checkedKingSquare()}
    }

    function refreshBoard(previous) {
        var current = boardScreen.captureBoardAppearance()
        if (!previous.fen || !current.fen) return
        var dirty = previous.fen === current.fen ? [] :
            boardScreen.changedSquaresBetweenFens(previous.fen, current.fen)
        for (var i = 0; i < previous.lastMove.length; i++) {
            if (current.lastMove.indexOf(previous.lastMove[i]) === -1)
                boardScreen.addRefreshSquare(dirty, previous.lastMove[i])
        }
        for (var j = 0; j < current.lastMove.length; j++) {
            if (previous.lastMove.indexOf(current.lastMove[j]) === -1)
                boardScreen.addRefreshSquare(dirty, current.lastMove[j])
        }
        if (previous.checkedKing !== current.checkedKing) {
            boardScreen.addRefreshSquare(dirty, previous.checkedKing)
            boardScreen.addRefreshSquare(dirty, current.checkedKing)
        }
        if (dirty.length === 0) return
        for (var k = 0; k < boardScreen.flashSquares.length; k++)
            boardScreen.addRefreshSquare(dirty, boardScreen.flashSquares[k])
        boardScreen.flashSquares = dirty
        boardFlashTimer.restart()
    }

    // Deliberately keyed by the square name's own characters against
    // pieceMap (itself keyed the same way in buildPieceMap), not by indexing
    // into filesRanks()'s display-order arrays: FEN rows/columns are always
    // absolute (row0 = rank8, col0 = a-file) regardless of board
    // orientation. Indexing into filesRanks() instead only happened to work
    // for the unflipped (white) case, where display order and FEN order
    // coincide -- confirmed live via a real flipped (black) game: it showed
    // the wrong rank's/file's pieces entirely (e.g. Queen and King visibly
    // swapped on the back rank).
    function pieceAt(squareName) {
        return boardScreen.pieceMap[squareName] || ""
    }

    function isOwnPiece(piece) {
        if (piece === "") return false
        return boardScreen.yourColor === "white"
            ? piece === piece.toUpperCase()
            : piece === piece.toLowerCase()
    }

    function calculateMaterialBalance(map) {
        var values = {p: 1, n: 3, b: 3, r: 5, q: 9, k: 0}
        var balance = 0
        for (var squareName in map) {
            var piece = map[squareName]
            var value = values[piece.toLowerCase()] || 0
            balance += piece === piece.toUpperCase() ? value : -value
        }
        return balance
    }

    function materialAdvantageFor(color) {
        return Math.max(0, color === "white" ? boardScreen.materialBalance : -boardScreen.materialBalance)
    }

    // What this side is ahead by on the board shown, role by role, as on
    // Lichess: pieces the other side matches cancel out, a promoted queen
    // counts as a queen, and a piece missing from a custom start counts as
    // missing. The trays then agree with the score beside them, and follow
    // the board through history, previews and Explore.
    function materialDiffPiecesFor(color) {
        var counts = {w: {}, b: {}}
        var map = boardScreen.pieceMap
        for (var squareName in map) {
            var piece = map[squareName]
            var side = piece === piece.toUpperCase() ? "w" : "b"
            var role = piece.toUpperCase()
            counts[side][role] = (counts[side][role] || 0) + 1
        }
        var own = color === "white" ? "w" : "b"
        var other = own === "w" ? "b" : "w"
        var out = []
        for (var role of ["Q", "R", "B", "N", "P"]) {
            for (var surplus = (counts[own][role] || 0) - (counts[other][role] || 0); surplus > 0; surplus--)
                out.push(other + role)
        }
        return out
    }

    // FEN piece char -> cburnett filename code (e.g. "K" -> "wK", "q" -> "bQ"),
    // matching frontend/assets/pieces/<set>/<code>.png. Replaced the earlier
    // Unicode-glyph glyphFor() map now that real piece art is bundled.
    function pieceCodeFor(pieceChar) {
        if (pieceChar === "") return ""
        var isWhite = pieceChar === pieceChar.toUpperCase()
        return (isWhite ? "w" : "b") + pieceChar.toUpperCase()
    }

    // Promotion letters from legalMoves are always lowercase ("q","r","b","n")
    // regardless of side -- color comes from whose turn it is, same as the
    // popup's own logic before this change.
    function promotionPieceCode(letter) {
        var sourcePiece = boardScreen.pendingPromotion
            ? boardScreen.pieceAt(boardScreen.pendingPromotion.from)
            : ""
        var isWhite = sourcePiece !== ""
            ? sourcePiece === sourcePiece.toUpperCase()
            : boardScreen.turn === "white"
        return (isWhite ? "w" : "b") + letter.toUpperCase()
    }

    function destinationsFrom(square) {
        var out = []
        var moves = boardScreen.activeLegalMoves
        for (var i = 0; i < moves.length; i++) {
            if (moves[i].from === square) out.push(moves[i].to)
        }
        return out
    }

    function castlingRights() {
        return boardScreen.fen.split(" ")[2] || "-"
    }

    // The square a tap or drag of the king onto its own rook goes to: the
    // rook's own square when the legal moves list it, as a Chess960 castle
    // and any castle off e1/e8 or the a/h files are listed, else the king's
    // two-square move a castle from e1/e8 is listed as. Explore's list is
    // read the same way, whatever the game's variant.
    function moveDestination(from, to) {
        return boardScreen.destinationsFrom(from).indexOf(to) !== -1 ? to
            : Premove.castlingDestination(boardScreen.pieceMap, from, to)
    }

    // Hints for the selected piece: premove targets on the opponent's turn,
    // otherwise legal moves plus the rook square of each legal castle.
    function targetsFrom(square) {
        if (square === "") return []
        if (!boardScreen.exploring && boardScreen.turn !== boardScreen.yourColor) {
            return boardScreen.premovesEnabled && boardScreen.isOwnPiece(boardScreen.pieceAt(square))
                ? Premove.premoveTargets(boardScreen.pieceMap, boardScreen.castlingRights(), square,
                                         boardScreen.chess960) : []
        }
        var out = boardScreen.destinationsFrom(square)
        for (var rook of ["a" + square.charAt(1), "h" + square.charAt(1)]) {
            var kingTo = Premove.castlingDestination(boardScreen.pieceMap, square, rook)
            if (kingTo !== rook && out.indexOf(kingTo) !== -1) out.push(rook)
        }
        return out
    }

    // Distinct promotion letters legal for this exact from/to pair (queen, rook,
    // bishop, knight when this is a promoting pawn move; empty otherwise).
    // Previously the tap handler always auto-picked "q" here, silently making
    // underpromotion impossible -- every reference client offers a real choice.
    function promotionOptionsFor(from, to) {
        var opts = []
        for (var i = 0; i < boardScreen.activeLegalMoves.length; i++) {
            var m = boardScreen.activeLegalMoves[i]
            if (m.from === from && m.to === to && m.promotion) opts.push(m.promotion)
        }
        return opts
    }

    function beginMove(from, to) {
        if (!boardScreen.moveInputAvailable) return false
        to = boardScreen.moveDestination(from, to)
        if (boardScreen.destinationsFrom(from).indexOf(to) === -1) return false
        var promoOptions = boardScreen.promotionOptionsFor(from, to)
        if (promoOptions.length > 0 && boardScreen.autoQueen === "always" && promoOptions.indexOf("q") !== -1) {
            boardScreen.requestMove(from, to, "q")
        } else if (promoOptions.length > 0) {
            boardScreen.pendingPromotion = {from: from, to: to, options: promoOptions}
        } else {
            boardScreen.requestMove(from, to, null)
        }
        return true
    }

    function isPromotionPremove(from, to) {
        var piece = boardScreen.pieceAt(from)
        return (piece === "P" && to.charAt(1) === "8") ||
            (piece === "p" && to.charAt(1) === "1")
    }

    function queuePremove(from, to, promotion) {
        if (!boardScreen.moveInputAvailable) return
        var pending = moveRequestGate.pending
        boardScreen.pendingPremove = {
            from: from,
            to: to,
            promotion: promotion,
            previewFen: boardScreen.previewFen,
            previewRequestId: pending ? pending.id : null
        }
        boardScreen.selectedSquare = ""
    }

    function beginPremove(from, to) {
        // A move no piece could make by the next turn would only fail later as
        // "no longer legal"; refusing it lets the tap reselect instead.
        if (!boardScreen.moveInputAvailable || !boardScreen.isOwnPiece(boardScreen.pieceAt(from)) ||
                !Premove.canPremove(boardScreen.pieceMap, boardScreen.castlingRights(), from, to,
                                    boardScreen.chess960)) {
            return false
        }
        to = Premove.castlingDestination(boardScreen.pieceMap, from, to, boardScreen.chess960)
        if (boardScreen.isPromotionPremove(from, to)) {
            if (boardScreen.autoQueen === "premove" || boardScreen.autoQueen === "always") {
                boardScreen.queuePremove(from, to, "q")
            } else {
                // The new move replaces the queued one at once, as
                // chessground sets a premove before lila's picker opens, so
                // Cancel leaves none queued.
                // Planned on your move's preview, it goes as a queued
                // premove would: with a rejected preview, or kept through
                // the preview and reply landing together.
                var pending = moveRequestGate.pending
                boardScreen.pendingPremove = null
                boardScreen.pendingPromotion = {
                    from: from,
                    to: to,
                    options: ["q", "r", "b", "n"],
                    premove: true,
                    previewFen: boardScreen.previewFen,
                    previewRequestId: pending ? pending.id : null
                }
            }
        } else {
            boardScreen.queuePremove(from, to, null)
        }
        return true
    }

    function cancelPremove() {
        boardScreen.pendingPremove = null
        boardScreen.selectedSquare = ""
    }

    function selectionSurvives(nextFen) {
        var piece = boardScreen.pieceAt(boardScreen.selectedSquare)
        return boardScreen.isOwnPiece(piece) &&
            boardScreen.buildPieceMap(nextFen)[boardScreen.selectedSquare] === piece
    }

    // "Takeback declined". Told while a move of ours is still out (a premove
    // that went on the declining move, or one sent before the decline was
    // told), it stays through that move's own board, which would otherwise
    // take it before it is seen, and goes with the opponent's reply.
    function takebackDeclinedNotice(ownMoveOut) {
        return {text: "Takeback declined", positionBound: true, confirmation: true, takebackDeclined: true,
                throughOwnMove: ownMoveOut === true}
    }

    // Plays a queued premove that came due: from each board of this game,
    // once applied, and as a wait that held your moves ends. lineInView:
    // whether the opponent's chat line was in view before the caller changed
    // the screen (a board's offers or reconnection, a wait's notice). The
    // premove goes before any of that is drawn, so its board judges the line
    // by what you saw as it went (chatLineAtMove). Left out where nothing
    // changed since the last frame (a piece chosen for the premove).
    function executePendingPremove(lineInView) {
        if (boardScreen.pendingPremove === null || moveRequestGate.pending !== null ||
                boardScreen.turn !== boardScreen.yourColor || boardScreen.exploring ||
                boardScreen.ownMovesHeld) return
        var queued = boardScreen.pendingPremove
        boardScreen.pendingPremove = null
        boardScreen.selectedSquare = ""
        for (var i = 0; i < boardScreen.legalMoves.length; i++) {
            var move = boardScreen.legalMoves[i]
            if (move.from === queued.from && move.to === queued.to &&
                    (move.promotion || null) === queued.promotion) {
                // A decline the opponent's move just brought would go with
                // the premove before it is drawn: it stays through our move,
                // until theirs.
                var declined = boardScreen.boardNotice !== null && boardScreen.boardNotice.takebackDeclined === true
                    ? boardScreen.boardNotice : null
                // Sent as it stands, unconfirmed (see requestMove).
                if (!boardScreen.submitMove(queued.from, queued.to, queued.promotion)) return
                if (typeof lineInView === "boolean")
                    boardScreen.chatLineAtMove = Object.assign({}, boardScreen.chatLineAtMove, {inView: lineInView})
                if (declined) boardScreen.boardNotice = Object.assign({}, declined, {throughOwnMove: true})
                return
            }
        }
        boardScreen.boardNotice = {
            text: "Premove canceled: " + queued.from + "–" + queued.to + " is no longer legal.",
            positionBound: true
        }
    }

    // --- Explore ---
    function startExploring() {
        if (!boardScreen.exploreOffered) return
        boardScreen.showGameActions = false
        boardScreen.showMoves = false
        boardScreen.returnToLive()
        // A queued premove would fire into the game while you explore.
        boardScreen.cancelPremove()
        boardScreen.clearMovePrompts()
        boardScreen.annotationMode = false
        boardScreen.clearAnnotations()
        boardScreen.boardNotice = null
        // The game's own marks stay: entering Explore repaints no square.
        boardScreen.exploreRoot = {fen: boardScreen.liveFen, legalMoves: [], inCheck: boardScreen.liveInCheck,
                                   lastMove: boardScreen.liveLastMove}
        boardScreen.exploreLine = []
        boardScreen.exploreIndex = 0
        boardScreen.exploreGameChange = ""
        boardScreen.exploreRequest = {id: boardScreen.nextRequestId(), from: "", to: ""}
        boardScreen.exploring = true
        // Either side's moves, whoever is to move in the game: ask for them.
        boardScreen.backendSender({type: "RequestAnalysisPosition", fen: boardScreen.liveFen,
                                   request_id: boardScreen.exploreRequest.id})
    }

    // Back to the game's position. deferRefresh: the caller repaints.
    function stopExploring(deferRefresh) {
        if (!boardScreen.exploring) return
        var previous = deferRefresh ? null : boardScreen.captureBoardAppearance()
        if (boardScreen.pendingPromotion !== null && boardScreen.pendingPromotion.explore)
            boardScreen.pendingPromotion = null
        boardScreen.exploring = false
        boardScreen.exploreRoot = null
        boardScreen.exploreLine = []
        boardScreen.exploreIndex = 0
        boardScreen.exploreRequest = null
        boardScreen.exploreGameChange = ""
        boardScreen.selectedSquare = ""
        // An Explore failure is about the explored position, not the game:
        // left in place it would stand in for the game's status, possibly
        // for days in a correspondence game.
        if (boardScreen.boardNotice !== null && boardScreen.boardNotice.explore === true)
            boardScreen.boardNotice = null
        boardScreen.fen = boardScreen.liveFen
        if (previous) boardScreen.refreshBoard(previous)
    }

    function showExploreStep(index) {
        if (!boardScreen.exploring || boardScreen.exploreRequest !== null) return
        var bounded = Math.max(0, Math.min(index, boardScreen.exploreLine.length))
        if (bounded === boardScreen.exploreIndex) return
        var previous = boardScreen.captureBoardAppearance()
        if (boardScreen.pendingPromotion !== null && boardScreen.pendingPromotion.explore)
            boardScreen.pendingPromotion = null
        boardScreen.selectedSquare = ""
        boardScreen.exploreIndex = bounded
        boardScreen.fen = boardScreen.exploreStep.fen
        boardScreen.refreshBoard(previous)
    }

    // A piece of the side to move in the explored position.
    function exploreMovable(square) {
        var piece = boardScreen.pieceAt(square)
        return piece !== "" && (piece === piece.toUpperCase()) === (chessDisplay.sideToMove(boardScreen.fen) === "white")
    }

    function beginExploreMove(from, to) {
        if (boardScreen.exploreRequest !== null) return false
        to = boardScreen.moveDestination(from, to)
        if (boardScreen.destinationsFrom(from).indexOf(to) === -1) return false
        var options = boardScreen.promotionOptionsFor(from, to)
        if (options.length > 0 && boardScreen.autoQueen === "always" && options.indexOf("q") !== -1) {
            boardScreen.playExploreMove(from, to, "q")
        } else if (options.length > 0) {
            boardScreen.pendingPromotion = {from: from, to: to, options: options, explore: true}
        } else {
            boardScreen.playExploreMove(from, to, null)
        }
        return true
    }

    // Stateless: the backend answers with the next position and nothing else.
    function playExploreMove(from, to, promotion) {
        if (!boardScreen.exploring || boardScreen.exploreRequest !== null || !boardScreen.exploreStep) return
        boardScreen.exploreRequest = {id: boardScreen.nextRequestId(), from: from, to: to}
        boardScreen.backendSender({type: "MakeAnalysisMove", fen: boardScreen.exploreStep.fen, from: from, to: to,
                                   promotion: promotion || null, request_id: boardScreen.exploreRequest.id})
    }

    function exploreTap(squareName) {
        if (boardScreen.exploreRequest !== null) return
        var selected = boardScreen.selectedSquare
        if (selected === squareName) {
            boardScreen.selectedSquare = ""
        } else if (selected === "" || !boardScreen.beginExploreMove(selected, squareName)) {
            boardScreen.selectedSquare = boardScreen.exploreMovable(squareName) ? squareName : ""
        }
    }

    function exploreGesture(from, to) {
        if (from === to) {
            boardScreen.exploreTap(to)
        } else if (boardScreen.exploreRequest === null && boardScreen.exploreMovable(from)) {
            boardScreen.selectedSquare = from
            if (!boardScreen.beginExploreMove(from, to)) boardScreen.selectedSquare = ""
        }
    }

    // Replies to Explore's and the confirmation preview's stateless requests.
    function handleAnalysisReply(msg) {
        var request = boardScreen.exploreRequest
        if (!boardScreen.exploring || request === null || msg.request_id !== request.id) {
            if (msg.type === "AnalysisMove") boardScreen.showConfirmationPreview(msg)
            return
        }
        boardScreen.exploreRequest = null
        // A later answer replaces an earlier failure's notice, so the status
        // line goes back to "Exploring".
        if (msg.type !== "AnalysisFailed" && boardScreen.boardNotice !== null && boardScreen.boardNotice.explore === true)
            boardScreen.boardNotice = null
        if (msg.type === "AnalysisFailed") {
            boardScreen.selectedSquare = ""
            boardScreen.boardNotice = {text: msg.message || "Could not explore that move.", positionBound: true,
                                       explore: true}
        } else if (msg.type === "AnalysisPosition") {
            var root = Object.assign({}, boardScreen.exploreRoot)
            root.legalMoves = msg.legal_moves || []
            boardScreen.exploreRoot = root
        } else if (msg.type === "AnalysisMove" && msg.from_fen === boardScreen.fen) {
            var previous = boardScreen.captureBoardAppearance()
            boardScreen.exploreLine = boardScreen.exploreLine.slice(0, boardScreen.exploreIndex).concat([{
                fen: msg.fen, san: msg.san, lastMove: [request.from, request.to], inCheck: msg.in_check === true,
                legalMoves: msg.legal_moves || [], status: msg.status || ""
            }])
            boardScreen.selectedSquare = ""
            boardScreen.exploreIndex = boardScreen.exploreLine.length
            boardScreen.fen = msg.fen
            boardScreen.refreshBoard(previous)
        }
    }

    function exploreRows() {
        if (!boardScreen.exploring || boardScreen.exploreRoot === null) return []
        var sans = boardScreen.exploreLine.map(function(step) { return step.san })
        return chessDisplay.moveRows(sans, [], [], boardScreen.exploreRoot.fen)
    }

    function onSquareTapped(squareName) {
        if (boardScreen.exploring) {
            boardScreen.exploreTap(squareName)
            return
        }
        // A shown move preview passes the turn, so premoves can be queued while
        // the move is still being sent, as chessground allows after a move.
        // Your own move waits for a takeback request too, and for a lost
        // move's answer (ownMovesHeld).
        if (!boardScreen.moveInputAvailable || boardScreen.viewingHistory ||
                ((moveRequestGate.pending !== null || boardScreen.ownMovesHeld) &&
                    boardScreen.turn === boardScreen.yourColor)) return
        // Not a correctness fix (legalMoves is always keyed to whoever's turn it
        // actually is, per the current FEN, so a tap during the opponent's turn
        // could never produce an illegal MakeMove) -- it closes a UX gap: every
        // reference client disables input and shows whose turn it is rather
        // than letting a player
        // tap around pointlessly waiting for a reply that never comes.
        if (boardScreen.turn !== boardScreen.yourColor) {
            if (!boardScreen.premovesEnabled) return
            // As chessground's press: a tap on one of your pieces selects it
            // and keeps the queued premove (a move from it replaces that
            // premove); a tap anywhere else that sets no premove drops it.
            if (boardScreen.selectedSquare === "") {
                if (boardScreen.isOwnPiece(boardScreen.pieceAt(squareName))) {
                    boardScreen.selectedSquare = squareName
                } else if (boardScreen.pendingPremove !== null) {
                    boardScreen.cancelPremove()
                }
                return
            }
            if (boardScreen.selectedSquare === squareName) {
                boardScreen.selectedSquare = ""
                return
            }
            if (!boardScreen.beginPremove(boardScreen.selectedSquare, squareName)) {
                if (boardScreen.isOwnPiece(boardScreen.pieceAt(squareName))) boardScreen.selectedSquare = squareName
                else boardScreen.cancelPremove()
            }
            return
        }
        // A tap on the board can't do anything useful while a move is
        // already awaiting explicit Confirm/Cancel -- those buttons (or the
        // popup below) are the only way forward from here.
        if (boardScreen.pendingMoveConfirmation !== null) return
        if (boardScreen.selectedSquare === "") {
            if (boardScreen.isOwnPiece(boardScreen.pieceAt(squareName))) boardScreen.selectedSquare = squareName
            return
        }
        if (boardScreen.selectedSquare === squareName) {
            boardScreen.selectedSquare = ""
            return
        }
        if (boardScreen.beginMove(boardScreen.selectedSquare, squareName)) {
            return
        } else {
            boardScreen.selectedSquare = boardScreen.isOwnPiece(boardScreen.pieceAt(squareName)) ? squareName : ""
        }
    }

    function squareAtBoardPoint(x, y) {
        if (x < 0 || y < 0 || x >= grid.width || y >= grid.height) return ""
        var fileIndex = Math.floor(x / (grid.width / 8))
        var rankIndex = Math.floor(y / (grid.height / 8))
        return boardScreen.fr.files[fileIndex] + boardScreen.fr.ranks[rankIndex]
    }

    function onBoardGesture(from, to) {
        if (from === "" || to === "") return
        if (boardScreen.exploring) {
            boardScreen.exploreGesture(from, to)
            return
        }
        if (boardScreen.viewingHistory) return
        if (from === to) {
            boardScreen.onSquareTapped(to)
            return
        }
        if (!boardScreen.moveInputAvailable || boardScreen.pendingMoveConfirmation !== null ||
                ((moveRequestGate.pending !== null || boardScreen.ownMovesHeld) &&
                    boardScreen.turn === boardScreen.yourColor)) {
            return
        }
        if (!boardScreen.isOwnPiece(boardScreen.pieceAt(from))) {
            // A press off your pieces drops a queued premove, as in chessground.
            if (boardScreen.turn !== boardScreen.yourColor && boardScreen.premovesEnabled &&
                    boardScreen.pendingPremove !== null) boardScreen.cancelPremove()
            return
        }
        boardScreen.selectedSquare = from
        if (boardScreen.turn === boardScreen.yourColor) {
            if (!boardScreen.beginMove(from, to)) boardScreen.selectedSquare = ""
        } else if (boardScreen.premovesEnabled) {
            if (!boardScreen.beginPremove(from, to)) boardScreen.selectedSquare = ""
        } else {
            boardScreen.selectedSquare = ""
        }
    }

    Text {
        objectName: "boardLoadingStatus"
        anchors.centerIn: parent
        width: parent.width - 2 * theme.pageSideMargin
        visible: boardScreen.awaitingBoard
        text: visible ? boardScreen.topStatusText() : ""
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLarge
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        color: theme.text
    }

    // A landscape surface leaves the stacked board a strip: AppLoad sizes the
    // app to xochitl's view, which turns landscape with a Type Folio attached.
    // The board then takes the full height at the left, and the cards, the
    // buttons and the docked prompts stack in a panel beside it, the way
    // Lichess lays out a wide screen. Whichever arrangement gives the larger
    // board wins, so a short portrait screen keeps the stack. Neither room
    // reads the waiting Review or a notice, whose sizes follow the panel: the
    // stacked room counts the opponent's card with its full status band,
    // which a stopped-updates notice narrows, so a notice never turns the
    // layout.
    readonly property real stackedBoardRoom: Math.min(boardScreen.width - 2 * theme.pageSideMargin,
        boardScreen.height - theme.pageTopMargin - theme.pageBottomMargin -
        (topPlayerBar.height - topPlayerBar.statusLineHeight + theme.liveStatusBandHeight) -
        boardColumn.spacing - bottomPlayerBar.height -
        theme.spacingXs - theme.touchTarget - theme.spacingXs)
    readonly property real sideBoardRoom: Math.min(
        boardScreen.height - theme.pageTopMargin - theme.pageBottomMargin,
        boardScreen.width - 2 * theme.pageSideMargin - theme.pageSideMargin - theme.liveSidePanelMinWidth)
    readonly property bool sideLayout: boardScreen.sideBoardRoom > boardScreen.stackedBoardRoom
    // Whole-pixel squares beside the panel (grid.width in sideLayout).
    readonly property int sideBoardSize: Math.floor(Math.max(0, boardScreen.sideBoardRoom) / 8) * 8
    // The column the cards' controls take: under the board, or beside it with
    // a page margin between them so a docked prompt's backdrop starts at the
    // board's edge. From the rooms, not grid.width: the stacked grid sits
    // under the panel's controls, so reading it re-enters this binding while
    // the layout turns.
    readonly property real panelX: boardScreen.sideLayout
        ? 2 * theme.pageSideMargin + boardScreen.sideBoardSize : theme.pageSideMargin
    readonly property real panelWidth: boardScreen.width - boardScreen.panelX - theme.pageSideMargin
    // Under the panel's toolbar, from anchor margins and heights rather than
    // its y, which follows the stacked board while the layout turns.
    readonly property real panelRoomBelowToolbar: boardScreen.height - theme.pageBottomMargin -
        (waitingReviewAction.visible ? waitingReviewAction.height + theme.spacingXs : 0) -
        (boardColumn.anchors.topMargin + topPlayerBar.height + boardColumn.spacing + bottomPlayerBar.height +
         theme.spacingXs + boardToolbar.height + streamFailureNotice.anchors.topMargin)

    Item {
        // Fixed (non-scrolling) chess frame: opponent card with the game status
        // strip, board, your card -- the standard sides arrangement every
        // reference client uses. The board takes the whole exit-safe width;
        // BoardSquare draws coordinates inside the edge squares, not a gutter.
        // Beside the board (sideLayout) the two cards stack in the panel and
        // the board runs below them. The column still takes the board's
        // height: Qt 6.11+ can drop touches on the part of a child that hangs
        // out of its parent (see DEVELOPER_HANDOFF.md, newer Qt), and the
        // monkey checks that no touch area does.
        id: boardColumn
        objectName: "boardColumn"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        readonly property int spacing: theme.spacingXs
        // Where the cards end, under the board or beside it: the toolbar and
        // the prompts docked under the cards start here.
        readonly property real cardsBottom: bottomPlayerBar.y + bottomPlayerBar.height
        height: Math.max(cardsBottom, boardFrame.y + boardFrame.height)
        visible: !boardScreen.awaitingBoard

        PlayerBar {
            id: topPlayerBar
            objectName: "topPlayerBar"
            x: boardScreen.panelX - boardColumn.x
            width: boardScreen.sideLayout ? boardScreen.panelWidth : parent.width
            darkMode: boardScreen.darkMode
            playerName: boardScreen.nameFor(boardScreen.topColor)
            playerTitle: boardScreen.titleFor(boardScreen.topColor)
            rating: boardScreen.ratingFor(boardScreen.topColor)
            provisional: boardScreen.provisionalFor(boardScreen.topColor)
            presenceText: boardScreen.presenceFor(boardScreen.topColor)
            presenceAlert: boardScreen.opponentGone && boardScreen.topColor !== boardScreen.yourColor
            streaming: boardScreen.streamingFor(boardScreen.topColor)
            patron: boardScreen.patronFor(boardScreen.topColor)
            flair: boardScreen.flairFor(boardScreen.topColor)
            clockMs: boardScreen.displayClockFor(boardScreen.topColor)
            clockLabel: boardScreen.correspondenceClockLabel(boardScreen.topColor)
            showClock: boardScreen.initialClockMs !== null || clockLabel.length > 0
            active: boardScreen.activeTurnColor === boardScreen.topColor
            opponent: boardScreen.topColor !== boardScreen.yourColor
            lowTime: boardScreen.isLowTime(clockMs, boardScreen.initialClockMs)
            materialAdvantage: boardScreen.showCapturedPieces ? boardScreen.materialAdvantageFor(boardScreen.topColor) : 0
            capturedPieces: boardScreen.showCapturedPieces ? boardScreen.materialDiffPiecesFor(boardScreen.topColor) : []
            showStatusLine: true
            // Stopped updates are final for this screen (the line goes blank
            // and offers can't be answered), so the band hands its room to the
            // failure notice rather than shrinking the board.
            statusLineHeight: boardScreen.loadedStreamNotice.length > 0
                ? theme.liveStatusLineHeight : theme.liveStatusBandHeight
            statusText: boardScreen.loadedStreamNotice.length > 0 ? "" : boardScreen.topStatusText()
            // The final-position notice shows whole in three lines this wide,
            // and the status wraps to leave the room where it can.
            statusAccessoryMinimumWidth: boardScreen.finalPositionNotice.length > 0
                ? boardScreen.captionWidthForLines(boardScreen.finalPositionNotice, 3) : 0
            statusEmphasized: boardScreen.statusNeedsYou()
            pieceSet: boardScreen.pieceSet
            // The opponent's offer is answered where it is named, one tap
            // each, like lichess mobile's player table. The band is always
            // this tall, so the buttons appear without moving the board.
            statusActions: Item {
                id: offerResponse
                objectName: "offerResponse"
                visible: boardScreen.incomingOffer.length > 0
                width: offerButtons.width
                height: parent ? parent.height : 0

                Row {
                    id: offerButtons
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: theme.spacingXs

                    BoardToolButton {
                        objectName: "offerAcceptButton"
                        width: theme.liveOfferButtonWidth
                        text: "Accept"
                        highlighted: true
                        enabled: boardScreen.offerResponseEnabled &&
                            !(boardScreen.incomingOffer === "takeback" &&
                                (boardScreen.moveSending || boardScreen.takebackAnswersHeld ||
                                    boardScreen.takebackAsksHeld))
                        onClicked: boardScreen.respondToOffer("accept")
                    }
                    BoardToolButton {
                        objectName: "offerDeclineButton"
                        width: theme.liveOfferButtonWidth
                        text: "Decline"
                        enabled: boardScreen.offerResponseEnabled &&
                            !(boardScreen.incomingOffer === "takeback" && boardScreen.takebackAnswersHeld)
                        onClicked: boardScreen.respondToOffer("decline")
                    }
                }

                TapGuard {
                    objectName: "offerTapGuard"
                    anchors.fill: parent
                    armKey: boardScreen.incomingOffer
                }
            }
            // A finish without its final position says so beside the status,
            // right-aligned and yielding to it, without shrinking the board.
            // Otherwise the opponent's newest chat line sits there until your
            // next move. The time control is the top bar's title
            // (navigationTitle), so this line does not repeat it.
            statusAccessory: Item {
                objectName: "statusDetail"
                // The band is blank while the result card is up, as the
                // status is (topStatusText): the card says it all.
                visible: !gameOverLoader.active
                width: parent ? parent.width : 0
                height: parent ? parent.height : 0
                // The chat line's width is read every time: read only once
                // the line had text, a Text's implicitWidth stayed 0 (Qt 6.4
                // and 6.12) and the slot gave it no room. The notice's is the
                // whole notice's, measured apart: the notice picks its words
                // by the room it gets, so asking for the words it shows, or
                // its Text's width, looped (round 224).
                implicitWidth: {
                    var chat = chatLineText.implicitWidth
                    return boardScreen.finalPositionNotice.length > 0
                        ? Math.ceil(finalPositionNoticeMetrics.advanceWidth) : chat
                }

                TextMetrics {
                    id: finalPositionNoticeMetrics
                    font: finalPositionNoticeText.font
                    text: boardScreen.finalPositionNotice
                }

                // The notice wrapped at its width, to count its lines.
                Text {
                    id: finalPositionNoticeWrap
                    visible: false
                    width: finalPositionNoticeText.width
                    text: boardScreen.finalPositionNotice
                    font: finalPositionNoticeText.font
                    wrapMode: Text.WordWrap
                }
                Text {
                    id: finalPositionNoticeText
                    objectName: "finalPositionNoticeText"
                    anchors.fill: parent
                    // Whole it needs about 420 px for two lines, and a status
                    // longer than "You won · Resignation" leaves less ("Draw ·
                    // Threefold repetition" 337 px in portrait, a landscape
                    // panel 243-372), which cut it after "showing". It takes
                    // three lines from about 308 px, which the status leaves
                    // where it can (statusAccessoryMinimumWidth). Where it
                    // can't and the notice would need more, it keeps what the
                    // board can't show, which fits two lines in the slot's
                    // narrowest room: "Final position" is 188 px of 192
                    // (round 224). The result card and Show last position
                    // said the rest.
                    text: finalPositionNoticeWrap.lineCount > 3 ? "Final position unavailable"
                        : boardScreen.finalPositionNotice
                    // No visibility toggle: an elided Text that starts hidden keeps
                    // a zero implicitWidth in Qt 6.4. Empty text already measures 0.
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignVCenter
                    // "Final position unavailable · showing last loaded
                    // position" is 784 px; beside the status it has about
                    // 430. The band holds two lines, or three drawn a few
                    // percent closer as the status's are (PlayerBar: three
                    // caption-size lines are 111 px and the band 108), so it
                    // wraps rather than losing what the board shows.
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    lineHeight: finalPositionNoticeWrap.lineCount === 3
                        ? Math.max(0.95, Math.min(1, (height - 1.5) /
                            (3 * finalPositionNoticeWrap.contentHeight / finalPositionNoticeWrap.lineCount))) : 1
                    elide: Text.ElideRight
                    color: theme.textMuted
                }
                // Someone else's words: plain text on one elided line, in
                // full ink because the opponent is talking to you. The
                // result card shows the line while it is up.
                Text {
                    id: chatLineText
                    objectName: "chatLineText"
                    anchors.fill: parent
                    // The notice's source, not its shown words, which hang
                    // on this slot's width (round 224).
                    text: boardScreen.finalPositionNotice.length > 0 || gameOverLoader.active ? "" : gameChat.line
                    textFormat: Text.PlainText
                    maximumLineCount: 1
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    color: theme.text
                }
                // A line arriving or clearing repaints only this slot.
                EinkRefreshArea {
                    objectName: "chatLineRefreshArea"
                    anchors.fill: parent
                    displayMethod: EinkRefreshArea.UI
                }
            }
        }

        Item {
            id: boardFrame
            objectName: "boardFrame"
            y: boardScreen.sideLayout ? 0 : topPlayerBar.height
            width: boardScreen.sideLayout ? grid.width : parent.width
            height: grid.height

            Item {
                id: boardSurface
                x: Math.max(0, (parent.width - width) / 2)
                width: grid.width
                height: grid.height

                Grid {
                    id: grid
                    columns: 8
                    rows: 8
                    // Space for the board between the top card and the bottom
                    // stack. Back lives in the top bar, so the game ending adds
                    // nothing below and the board keeps its size.
                    // From anchor margins, not y: reading an anchored item's y
                    // here re-enters this binding while the column resizes.
                    // A finish that is still waiting for its final position
                    // docks Review at the bottom; the board yields that room.
                    readonly property real heightAboveBack: boardScreen.height -
                        theme.pageBottomMargin - boardColumn.anchors.topMargin -
                        (waitingReviewAction.visible ? waitingReviewAction.height + theme.spacingXs : 0) -
                        topPlayerBar.height - boardColumn.spacing - bottomPlayerBar.height -
                        boardToolbar.height - theme.spacingXs - theme.spacingXs
                    // From the screen's width, not boardColumn.width: the
                    // column follows a turn through its anchors, and the
                    // notice's wrapped height is laid out when first read, so
                    // reading both here re-entered this binding mid-turn.
                    readonly property real widthWithoutNotice: Math.min(
                        boardScreen.width - 2 * theme.pageSideMargin, heightAboveBack)
                    readonly property real heightWithNotice: heightAboveBack -
                        streamFailureNotice.implicitHeight - streamFailureNotice.anchors.topMargin
                    // Whole-pixel squares: fractional ones blur piece edges and
                    // mark strokes on e-ink.
                    width: boardScreen.sideLayout ? boardScreen.sideBoardSize : Math.floor(Math.max(0, Math.min(
                        widthWithoutNotice,
                        boardScreen.awaitingFinalPosition ? heightAboveBack :
                        !boardScreen.loadedStreamNotice ? Infinity :
                            (boardScreen.streamFailureNeedsDetails ? heightAboveBack : heightWithNotice)
                    )) / 8) * 8
                    height: width

                    Repeater {
                        // Direct cached-map bindings are reliable in AppLoad on the
                        // tablet. Alternatives were ListModel roles (blank pieces on
                        // hardware) or rebuilding all delegates for every move.
                        model: 64
                        BoardSquare {
                            required property int index
                            objectName: "boardSquare-" + squareName
                            width: grid.width / 8
                            height: grid.height / 8
                            property int fileIdx: index % 8
                            property int rankIdx: Math.floor(index / 8)
                            squareName: boardScreen.fr.files[fileIdx] + boardScreen.fr.ranks[rankIdx]
                            pieceCode: boardScreen.pieceCodeFor(boardScreen.pieceAt(squareName))
                            isLight: (fileIdx + rankIdx) % 2 === 0
                            darkMode: boardScreen.darkMode
                            lightSquareColor: boardStyle.lightSquare
                            darkSquareColor: boardStyle.darkSquare
                            checkSquareColor: boardStyle.checkSquare
                            lastMoveSquareColor: boardStyle.lastMoveSquare
                            inkColor: boardStyle.ink
                            pieceSet: boardScreen.pieceSet
                            // Lichess-style coordinates inside the edge squares
                            // free the gutter, so the board takes the full width.
                            rankLabel: boardScreen.showCoordinates && fileIdx === 0 ? boardScreen.fr.ranks[rankIdx] : ""
                            fileLabel: boardScreen.showCoordinates && rankIdx === 7 ? boardScreen.fr.files[fileIdx] : ""
                            // Beside the panel the squares are smaller than
                            // in portrait; labels keep the small-text floor.
                            coordinateMinimumSize: boardScreen.sideLayout ? theme.fontSmall : 22
                            property bool isDestination:
                                boardScreen.selectedDestinationLookup[squareName] === true
                            // While a move prompt is open, only its target keeps a
                            // target mark, next to the framed source square.
                            property bool isPromptTarget: boardScreen.promptDestination === squareName
                            property bool showsDestination: isPromptTarget ||
                                (!boardScreen.minimalHighlights && isDestination &&
                                 boardScreen.promptDestination.length === 0)
                            isHighlighted: boardScreen.selectedSquare === squareName || showsDestination
                            isSelected: boardScreen.selectedSquare === squareName
                            isLegalDestination: showsDestination
                            isLastMove: boardScreen.lastMoveSquareLookup[squareName] === true
                            isCheckSquare: squareName === boardScreen.checkedSquare
                            isPremoveSource: boardScreen.pendingPremove !== null &&
                                boardScreen.pendingPremove.from === squareName
                            isPremoveDestination: boardScreen.pendingPremove !== null &&
                                boardScreen.pendingPremove.to === squareName
                            flashRefresh: boardScreen.flashSquareLookup[squareName] === true
                        }
                    }
                }

                MouseArea {
                    id: boardInput
                    anchors.fill: grid
                    enabled: boardScreen.streamError.length === 0 &&
                        (!boardScreen.moveSubmissionCoolingDown || boardScreen.annotationMode || boardScreen.exploring)
                    property string pressSquare: ""
                    property real pressX: 0
                    property real pressY: 0
                    preventStealing: true
                    onPressed: (mouse) => {
                        pressSquare = boardScreen.squareAtBoardPoint(mouse.x, mouse.y)
                        pressX = mouse.x
                        pressY = mouse.y
                    }
                    onReleased: (mouse) => {
                        var releaseSquare = boardScreen.squareAtBoardPoint(mouse.x, mouse.y)
                        var dx = mouse.x - pressX
                        var dy = mouse.y - pressY
                        if (dx * dx + dy * dy < theme.boardDragThreshold * theme.boardDragThreshold) {
                            releaseSquare = pressSquare
                        }
                        if (boardScreen.annotationMode) {
                            boardScreen.toggleAnnotation(pressSquare, releaseSquare)
                        } else {
                            boardScreen.onBoardGesture(pressSquare, releaseSquare)
                        }
                        pressSquare = ""
                    }
                    onCanceled: pressSquare = ""
                }

                // "Draw on board" marks, drawn by the board overlay that
                // Review shares (BoardArrows.qml).
                BoardArrows {
                    id: annotationCanvas
                    anchors.fill: parent
                    arrows: boardScreen.boardAnnotations
                    displayOrder: boardScreen.fr
                    outerInk: theme.background
                    innerInk: theme.text
                }
            }
        }

        PlayerBar {
            id: bottomPlayerBar
            objectName: "bottomPlayerBar"
            x: topPlayerBar.x
            y: boardScreen.sideLayout ? topPlayerBar.height + boardColumn.spacing
                : boardFrame.y + boardFrame.height + boardColumn.spacing
            width: topPlayerBar.width
            darkMode: boardScreen.darkMode
            playerName: boardScreen.nameFor(boardScreen.bottomColor)
            playerTitle: boardScreen.titleFor(boardScreen.bottomColor)
            rating: boardScreen.ratingFor(boardScreen.bottomColor)
            provisional: boardScreen.provisionalFor(boardScreen.bottomColor)
            presenceText: boardScreen.presenceFor(boardScreen.bottomColor)
            presenceAlert: boardScreen.opponentGone && boardScreen.bottomColor !== boardScreen.yourColor
            streaming: boardScreen.streamingFor(boardScreen.bottomColor)
            patron: boardScreen.patronFor(boardScreen.bottomColor)
            flair: boardScreen.flairFor(boardScreen.bottomColor)
            clockMs: boardScreen.displayClockFor(boardScreen.bottomColor)
            clockLabel: boardScreen.correspondenceClockLabel(boardScreen.bottomColor)
            showClock: boardScreen.initialClockMs !== null || clockLabel.length > 0
            active: boardScreen.activeTurnColor === boardScreen.bottomColor
            opponent: boardScreen.bottomColor !== boardScreen.yourColor
            lowTime: boardScreen.isLowTime(clockMs, boardScreen.initialClockMs)
            materialAdvantage: boardScreen.showCapturedPieces ? boardScreen.materialAdvantageFor(boardScreen.bottomColor) : 0
            capturedPieces: boardScreen.showCapturedPieces ? boardScreen.materialDiffPiecesFor(boardScreen.bottomColor) : []
            pieceSet: boardScreen.pieceSet
        }
    }

    Row {
        id: boardToolbar
        objectName: "boardToolbar"
        y: boardColumn.y + boardColumn.cardsBottom + theme.spacingXs
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: boardScreen.panelX
        anchors.rightMargin: theme.pageSideMargin
        spacing: theme.spacingXs
        visible: !boardScreen.awaitingBoard
        // Reserve more width for longer labels. Equal thirds squeeze connection
        // details, and another row takes space from the board and notices.
        // While you look back through the game, Moves keeps the width of its
        // own label: at a finger's width (96 px) "Moves" (about 90 px at the
        // caption size) shrank against its outline.
        readonly property real historyMovesWidth: Math.max(theme.touchTarget,
            Math.ceil(movesLabelMetrics.advanceWidth) + 2 * theme.spacingXs)
        readonly property real sideActionWidth: boardScreen.viewingHistory
            ? width - 2 * spacing - historyMovesWidth : width - spacing
        readonly property real gameActionWidth: sideActionWidth / 2 +
            (boardScreen.viewingHistory ? theme.spacingSmall : 0)
        // Next game takes a third slot in the same row (never with the
        // connection details or Return to live), so the board stays put.
        readonly property real thirdWidth: (width - 2 * spacing) / 3

        // Explore takes the row: the way back, then its own move steps.
        readonly property real exploreBackWidth: width - 2 * (spacing + theme.touchTarget)

        BoardToolButton {
            objectName: "boardGameActionsButton"
            visible: !boardScreen.exploring
            width: boardScreen.nextGameOffered ? boardToolbar.thirdWidth : boardToolbar.gameActionWidth
            text: boardScreen.streamFailureNeedsDetails ? "Connection details" : boardScreen.gameActionsLabel()
            enabled: boardScreen.streamError.length === 0 || boardScreen.streamFailureNeedsDetails
            highlighted: boardScreen.pendingGameAction.length > 0 ||
                boardScreen.gameOver ||
                (boardScreen.offerActionsAvailable &&
                    (boardScreen.drawOfferedByOpponent || boardScreen.takebackOfferedByOpponent)) ||
                boardScreen.opponentGone
            onClicked: {
                if (boardScreen.streamFailureNeedsDetails) {
                    boardScreen.showStreamFailureDetails = true
                } else if (boardScreen.pendingGameAction.length === 0) {
                    boardScreen.showGameActions = true
                }
            }
        }
        TextMetrics {
            id: movesLabelMetrics
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            text: "Moves"
        }
        BoardToolButton {
            objectName: "boardMovesButton"
            visible: !boardScreen.exploring
            width: boardScreen.viewingHistory ? boardToolbar.historyMovesWidth
                : boardScreen.nextGameOffered ? boardToolbar.thirdWidth : boardToolbar.gameActionWidth
            text: "Moves"
            onClicked: boardScreen.showMoves = true
        }
        BoardToolButton {
            objectName: "boardReturnToLiveButton"
            width: boardToolbar.sideActionWidth - boardToolbar.gameActionWidth
            text: boardScreen.currentPositionLabel
            visible: boardScreen.viewingHistory
            highlighted: true
            onClicked: boardScreen.returnToLive()
        }
        // Correspondence and untimed games: the next game awaiting your move,
        // with how many do.
        BoardToolButton {
            objectName: "boardNextGameButton"
            width: boardToolbar.thirdWidth
            text: "Next game (" + boardScreen.nextGameIds.length + ")"
            visible: boardScreen.nextGameOffered
            onClicked: boardScreen.openNextGame()

            // It appears where Moves just was, so a tap aimed at Moves as
            // your move settles cannot open another game.
            TapGuard {
                objectName: "nextGameTapGuard"
                anchors.fill: parent
                armKey: boardScreen.nextGameOffered ? "next" : ""
            }
        }
        // Explore's controls come last so the game's own buttons keep their
        // places in the row; none of those shows while exploring.
        BoardToolButton {
            objectName: "boardBackToGameButton"
            width: boardToolbar.exploreBackWidth
            text: "Back to game"
            highlighted: true
            visible: boardScreen.exploring
            onClicked: boardScreen.stopExploring()
        }
        BoardToolButton {
            objectName: "boardExplorePreviousButton"
            width: theme.touchTarget
            text: "Previous"
            icon.name: "previous"
            icon.width: theme.iconSizeLarge
            iconOnly: true
            visible: boardScreen.exploring
            enabled: boardScreen.exploreIndex > 0 && boardScreen.exploreRequest === null
            onClicked: boardScreen.showExploreStep(boardScreen.exploreIndex - 1)
        }
        BoardToolButton {
            objectName: "boardExploreNextButton"
            width: theme.touchTarget
            text: "Next"
            icon.name: "next"
            icon.width: theme.iconSizeLarge
            iconOnly: true
            visible: boardScreen.exploring
            enabled: boardScreen.exploreIndex < boardScreen.exploreLine.length && boardScreen.exploreRequest === null
            onClicked: boardScreen.showExploreStep(boardScreen.exploreIndex + 1)
        }
    }

    // Always wrapping can erase the board, while always using a dialog hides a notice that fits.
    Text {
        id: streamFailureNotice
        objectName: "boardStreamFailureNotice"
        anchors.top: boardToolbar.bottom
        anchors.left: boardToolbar.left
        anchors.right: boardToolbar.right
        anchors.topMargin: theme.spacingXs
        visible: text.length > 0 && !boardScreen.streamFailureNeedsDetails
        text: boardScreen.loadedStreamNotice
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        horizontalAlignment: Text.AlignHCenter
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        color: theme.errorText
    }

    // Recent moves, like lichess mobile's move strip, so the game can be
    // followed without opening Moves: score-sheet lines side by side with the
    // displayed move outlined, and a tap on a move shows that position, as in
    // Moves. It takes only the room the board leaves under the toolbar, so it
    // never moves or shrinks the board, and steps aside when a short screen,
    // the stopped-updates notice or the waiting Review leaves too little.
    // Docked prompts cover it with the rest of their dock.
    Item {
        id: recentMoves
        objectName: "recentMovesStrip"
        anchors.top: streamFailureNotice.visible ? streamFailureNotice.bottom : boardToolbar.bottom
        anchors.topMargin: theme.spacingXs
        anchors.left: boardToolbar.left
        anchors.right: boardToolbar.right
        height: theme.touchTarget
        readonly property real floor: waitingReviewAction.visible
            ? waitingReviewAction.y - theme.spacingXs : boardScreen.height - theme.pageBottomMargin
        readonly property bool fits: recentMoves.y + recentMoves.height <= recentMoves.floor
        readonly property int lineCount: Math.max(1, Math.floor((recentMoves.width + theme.spacingXs) /
            (theme.liveMoveStripLineMinWidth + theme.spacingXs)))
        readonly property real lineWidth: (recentMoves.width - (recentMoves.lineCount - 1) * theme.spacingXs) /
            recentMoves.lineCount
        readonly property var lines: boardScreen.recentMoveRows(recentMoves.lineCount)
        visible: !boardScreen.awaitingBoard && recentMoves.lines.length > 0 && recentMoves.fits

        // Settled content refreshes as UI; a move cell turns Fast only while pressed.
        EinkRefreshArea {
            objectName: "recentMovesRefreshArea"
            anchors.fill: parent
            displayMethod: EinkRefreshArea.UI
        }

        Row {
            anchors.fill: parent
            spacing: theme.spacingXs

            Repeater {
                // Fixed slots: a new move rebinds the lines' text instead of
                // rebuilding their cells and refresh areas on every ply.
                model: recentMoves.lineCount

                MoveListRow {
                    required property int index
                    readonly property var line: recentMoves.lines[index] || null
                    objectName: "recentMoveLine"
                    visible: line !== null
                    width: recentMoves.lineWidth
                    darkMode: boardScreen.darkMode
                    moveNumber: line ? line.number : 0
                    whiteMove: line ? line.white : null
                    blackMove: line ? line.black : null
                    currentIndex: boardScreen.exploring ? boardScreen.exploreIndex : boardScreen.historyIndex
                    onMoveSelected: (fenIndex) => {
                        if (boardScreen.exploring) boardScreen.showExploreStep(fenIndex)
                        else boardScreen.showHistoryPosition(fenIndex)
                    }
                }
            }
        }
    }

    // Overlay composition. Menus and lists (Actions, Moves, connection details)
    // open as a page: AppDialog's "page" backdrop hides the board, so no
    // squares or buttons show around the card and closing it repaints the
    // board once. Board prompts (move confirmation, promotion, result) dock
    // below the board instead, so the position they are about stays in view --
    // the lichess mobile pattern of confirming in the player area rather than
    // over the board. Their page backdrop covers only the dock. Covers are flat
    // theme fills: translucency is flat gray on e-ink.
    // Docks grow upward over the board only when a short screen leaves less
    // than the minimum prompt height below it.
    readonly property real promptDockTop: Math.max(0, Math.min(
        boardColumn.y + boardFrame.y + boardFrame.height + boardColumn.spacing,
        boardScreen.height - theme.liveDockedPromptMinHeight))
    // Move confirmation keeps your clock in view: it docks under your card.
    readonly property real confirmDockTop: Math.max(0, Math.min(
        boardColumn.y + boardColumn.cardsBottom + boardColumn.spacing,
        boardScreen.height - theme.liveDockedPromptMinHeight * 2 / 3))
    // A docked prompt whose card needs more room than its dock (a long notice,
    // a narrow canvas) grows upward over the board instead of paging, because
    // whole-row paging would move its action buttons onto a hidden page.
    function dockTopFitting(top, loader) {
        var item = loader.item
        return boardScreen.dockTopFor(top, item && item.fitHeight !== undefined ? item.fitHeight : 0)
    }
    function dockTopFor(top, needed) {
        return Math.max(0, Math.min(top, boardScreen.height - needed))
    }
    // Beside the board a docked prompt takes the panel under the cards, or
    // your card's place as well when it needs more room (as promotion and the
    // result always do under the board), or both cards' on a short surface,
    // but never part of a card.
    function sideDockTop(minHeight, loader) {
        var item = loader.item
        return boardScreen.sideDockTopFor(Math.max(minHeight, item && item.fitHeight !== undefined ? item.fitHeight : 0))
    }
    function sideDockTopFor(needed) {
        var underCards = boardColumn.y + boardColumn.cardsBottom + boardColumn.spacing
        var yourCard = boardColumn.y + bottomPlayerBar.y
        var topCard = boardColumn.y + topPlayerBar.y
        if (boardScreen.height - underCards >= needed) return underCards
        if (boardScreen.height - yourCard >= needed) return yourCard
        return topCard
    }
    readonly property real promotionTop: boardScreen.sideLayout
        ? sideDockTop(theme.liveDockedPromptMinHeight, promotionLoader)
        : dockTopFitting(promptDockTop, promotionLoader)
    readonly property real confirmationTop: boardScreen.sideLayout
        ? sideDockTop(theme.liveDockedPromptMinHeight * 2 / 3, moveConfirmationLoader)
        : dockTopFitting(confirmDockTop, moveConfirmationLoader)
    readonly property real resultDockTop: boardScreen.resultDockTopFor(
        gameOverLoader.item && gameOverLoader.item.fitHeight !== undefined ? gameOverLoader.item.fitHeight : 0)
    function resultDockTopFor(needed) {
        return boardScreen.sideLayout
            ? boardScreen.sideDockTopFor(Math.max(theme.liveDockedPromptMinHeight, needed))
            : boardScreen.dockTopFor(boardScreen.promptDockTop, needed)
    }
    // The result card keeps a blank line for the opponent's chat only where
    // that line leaves the card's dock where it is: one that would move it up
    // over the board, or onto a card's place and so take the end presets'
    // band, is laid out only when a line comes. The card's height without
    // the line is read at each of its layouts, never from a binding to the
    // line's own visibility, which the layout follows a step later.
    readonly property bool resultChatLineFits: {
        var card = gameOverLoader.item
        if (!card || !(card.heightWithoutChatLine > 0)) return false
        var without = card.heightWithoutChatLine
        var withLine = without + card.chatLineSpace
        var top = boardScreen.resultDockTopFor(without)
        // Nor where the card would no longer fit under its dock, which a
        // dock already at its last place does not show by moving.
        return boardScreen.resultDockTopFor(withLine) === top && boardScreen.height - top >= withLine
    }

    // The docks span the panel and its margins, so a docked card lines up
    // with the cards above it: the whole width under the board, the panel's
    // column beside it.
    readonly property real dockX: boardScreen.panelX - theme.pageSideMargin
    readonly property real dockWidth: boardScreen.panelWidth + 2 * theme.pageSideMargin

    // A docked prompt's AppDialog paints the dock with its page backdrop;
    // the rest of the screen stays visible but inert, as with a full dialog.
    component PromptDock: MouseArea {
        anchors.fill: parent
    }

    // Swallows taps for a moment each time `armKey` turns to a new non-empty
    // value, so a tap aimed at the board as a decision appears cannot land on
    // its buttons (lichess mobile arms its result actions after one second).
    // Disabling the buttons instead would repaint them twice on e-ink.
    component TapGuard: MouseArea {
        id: guard
        property string armKey: ""
        property int delay: boardScreen.decisionArmDelay
        readonly property bool armed: !armTimer.running
        enabled: armTimer.running
        onArmKeyChanged: {
            if (guard.armKey.length > 0) armTimer.restart()
            else armTimer.stop()
        }
        Component.onCompleted: if (guard.armKey.length > 0) armTimer.restart()
        Timer {
            id: armTimer
            interval: guard.delay
        }
    }
    property int decisionArmDelay: theme.liveDecisionArmDelay

    PromptDock {
        objectName: "boardPromptDock"
        z: 99
        visible: boardScreen.pendingPromotion !== null || boardScreen.pendingMoveConfirmation !== null
    }

    PromptDock {
        objectName: "boardResultDock"
        z: 299
        visible: boardScreen.gameOver && boardScreen.showGameOverDialog
    }

    Loader {
        anchors.fill: parent
        active: boardScreen.streamFailureNeedsDetails && boardScreen.showStreamFailureDetails
        z: 200
        sourceComponent: AppDialog {
            objectName: "boardStreamFailureDialog"
            darkMode: boardScreen.darkMode
            title: "Connection lost"
            backdrop: "page"
            onDismissed: boardScreen.showStreamFailureDetails = false

            Text {
                objectName: "boardStreamFailureDetail"
                width: parent.width
                text: boardScreen.loadedStreamNotice
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.errorText
            }

            footer: AppButton {
                objectName: "boardStreamFailureClose"
                width: parent.width
                text: "Close"
                compact: true
                onClicked: boardScreen.showStreamFailureDetails = false
            }
        }
    }

    component FinishedGameAction: Column {
        id: finishedAction
        property string gameId: boardScreen.reviewableGameId
        property string reviewText
        property string reviewButtonName
        property string exportButtonName
        property bool pairActions: false
        readonly property bool paired: pairActions && exportAction.active
        // A third of the result card's width (ResultCardButton).
        property bool narrow: false
        property alias highlighted: actionButton.highlighted
        width: parent.width
        visible: gameId.length > 0 && (boardScreen.finishedReviewSupported || !!boardScreen.openPgnExport)
        spacing: theme.spacingXs

        Text {
            objectName: "finishedReviewError"
            width: parent.width
            visible: text.length > 0
            text: boardScreen.reviewOpenError
            color: theme.errorText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            wrapMode: Text.Wrap
            // Docked under a frozen board, each line comes out of the board's
            // room, so two lines stay. With no board drawn yet ("Game ended ·
            // waiting for the final position") nothing gives way, and a
            // longer reason shows whole: Lichess's "Lichess runs two game
            // downloads at a time per account, and two are running. Try
            // again shortly." needs three lines of the 660 px column.
            readonly property bool capped: finishedAction.pairActions && !boardScreen.awaitingBoard
            maximumLineCount: capped ? 2 : 2147483647
            elide: capped ? Text.ElideRight : Text.ElideNone
            textFormat: Text.PlainText
        }
        // Stacking both waiting actions can leave no room for the frozen board.
        // Moving Export into a menu would hide the available fallback.
        Flow {
            id: actions
            width: parent.width
            spacing: theme.spacingXs
            AppButton {
                id: actionButton
                objectName: boardScreen.finishedReviewSupported ? finishedAction.reviewButtonName : finishedAction.exportButtonName
                width: finishedAction.paired ? actions.width - exportAction.width - actions.spacing : actions.width
                font.family: theme.fontFamily
                font.pixelSize: finishedAction.paired ? theme.fontEyebrow
                    : finishedAction.narrow ? theme.fontSmall : compact ? theme.fontLabel : theme.fontButton
                leftPadding: finishedAction.paired || finishedAction.narrow ? theme.spacingXs
                    : compact ? theme.spacingSmall : theme.buttonPaddingH
                rightPadding: leftPadding
                text: !boardScreen.finishedReviewSupported ? "Export PGN"
                    : boardScreen.openingReview ? "Opening game…"
                    : boardScreen.reviewBlockedByCooldown
                        ? (boardScreen.reviewOpenError ? "Retry available shortly" : "Review available soon")
                    : boardScreen.reviewOpenError ? "Retry review" : finishedAction.reviewText
                // The cooldown labels need about 441 px on one line; a card
                // cell is 255-390 px, so they take two lines instead. A
                // three-up cell leaves 232 px for bold fontSmall: each line
                // ("Review" / "available soon") must fit that. The
                // label is centred, so dropping the vertical padding leaves
                // one-line labels where they were and gives two lines the
                // 96 px they need.
                maximumLabelLines: 2
                topPadding: 0
                bottomPadding: 0
                enabled: !boardScreen.finishedReviewSupported || (!boardScreen.openingReview && !boardScreen.reviewBlockedByCooldown)
                onClicked: boardScreen.openFinishedGame()
            }
            Loader {
                id: exportAction
                width: finishedAction.paired && item
                    ? Math.min(actions.width / 2, Math.max(item.naturalWidth, theme.touchTarget)) : actions.width
                active: finishedAction.visible && boardScreen.finishedReviewSupported &&
                    boardScreen.finishedPgnFallback && !!boardScreen.openPgnExport
                visible: active
                sourceComponent: AppButton {
                    objectName: finishedAction.exportButtonName
                    width: parent.width
                    font.family: theme.fontFamily
                    font.pixelSize: finishedAction.paired ? theme.fontEyebrow
                        : finishedAction.narrow ? theme.fontSmall : compact ? theme.fontLabel : theme.fontButton
                    leftPadding: finishedAction.paired || finishedAction.narrow ? theme.spacingXs
                        : compact ? theme.spacingSmall : theme.buttonPaddingH
                    rightPadding: leftPadding
                    text: "Export PGN"
                    onClicked: boardScreen.openPgnExport(finishedAction.gameId, false)
                }
            }
        }
    }

    // A result card button. Rematch and New opponent turn the card's two
    // rows three-up instead of adding a third, which would push the card
    // over the board; the labels take the smallest text size to fit.
    component ResultCardButton: AppButton {
        readonly property bool narrow: boardScreen.replayActionsShown
        font.family: theme.fontFamily
        font.pixelSize: narrow ? theme.fontSmall : compact ? theme.fontLabel : theme.fontButton
        leftPadding: narrow ? theme.spacingXs : compact ? theme.spacingSmall : theme.buttonPaddingH
        rightPadding: leftPadding
        // Like Review's cooldown labels beside it: "Accept rematch" needs
        // 225 px at the smallest size, and a landscape card's three-up cell
        // leaves 215-217, so it takes two lines. With no padding above and
        // below, a centred one-line label stays where it was and two lines
        // get the button's height (round 224).
        maximumLabelLines: 2
        topPadding: 0
        bottomPadding: 0
    }

    Loader {
        id: gameActionsLoader
        objectName: "gameActionsLoader"
        anchors.fill: parent
        z: 100
        active: boardScreen.showGameActions
        onActiveChanged: if (!active && boardScreen.openingReview && !boardScreen.closingActionsAtFinish)
            boardScreen.cancelGameReview()
        sourceComponent: Component {
        AppDialog {
            anchors.fill: parent
            darkMode: boardScreen.darkMode
            title: "Game actions"
            backdrop: "page"
            // Pinned to the top: arming Resign or Abort adds a row, and a
            // centred card would shift every row above it by half a row,
            // repainting the whole card on e-ink.
            verticalAlignment: Qt.AlignTop
            onDismissed: boardScreen.showGameActions = false

            function resetActions() {
                acceptDrawAction.reset()
                drawOfferAction.reset()
                abortAction.reset()
                berserkAction.reset()
                giveTimeAction.reset()
                claimDrawAction.reset()
                resignAction.reset()
            }

        // The longest ("Rated Classical • From Position • 180 min + 180
        // sec/move") is wider than the card, so it wraps, and only between
        // its parts: each line is narrowed to the whole parts that fit.
        Text {
            id: gameActionsDescription
            objectName: "gameActionsDescription"
            width: parent.width
            text: boardScreen.gameDescription
            visible: text.length > 0
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted

            property var partLineWidths: []
            // Each candidate line measured as Text lays it out: under full
            // hinting a line can lay out wider than its font's advance and
            // the card, and then wrapped inside the clock (round 234). Set
            // here, in the handler, so no binding reads its own width.
            readonly property Text partLine: Text {
                visible: false
                textFormat: Text.PlainText
                font: gameActionsDescription.font
            }
            onLineLaidOut: (line) => {
                if (line.number === 0)
                    partLineWidths = chessDisplay.partLineWidths(text, " • ", width, function(candidate) {
                        partLine.text = candidate
                        return partLine.implicitWidth
                    }, 2)
                if (line.number < partLineWidths.length) line.width = partLineWidths[line.number]
            }
        }
        Text {
            objectName: "gameActionCooldownNotice"
            width: parent.width
            visible: boardScreen.gameplayAvailable && boardScreen.gameActionCoolingDown
            text: boardScreen.gameActionUnavailable
                ? "Lichess game actions are temporarily unavailable. Try again shortly."
                : "Lichess is limiting game actions. Try again shortly."
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontBody
            color: theme.textMuted
        }

        FinishedGameAction {
            reviewButtonName: "reviewFinishedActionButton"
            exportButtonName: "exportFinishedActionButton"
            reviewText: "Review game"
            highlighted: true
        }
        AppButton {
            objectName: "rematchActionButton"
            width: parent.width
            text: boardScreen.rematchLabel
            visible: boardScreen.gameOver && boardScreen.rematchShown
            onClicked: boardScreen.startRematch()
        }
        AppButton {
            objectName: "newOpponentActionButton"
            width: parent.width
            text: "New opponent"
            visible: boardScreen.gameOver && boardScreen.newOpponentOffered
            onClicked: boardScreen.findNewOpponent()
        }
        AppButton {
            objectName: "newGameActionButton"
            width: parent.width
            text: "New game"
            visible: boardScreen.gameOver
            onClicked: boardScreen.navigateTo("SeekScreen.qml")
        }

        ConfirmAction {
            id: acceptDrawAction
            objectName: "acceptDrawAction"
            width: parent.width
            actionText: "Accept draw"
            confirmText: "Confirm draw"
            cancelText: "Keep playing"
            busyText: "Accepting draw…"
            busy: boardScreen.pendingGameAction === "Draw"
            prominent: true
            critical: true
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.offerActionsAvailable && boardScreen.drawOfferedByOpponent
            onConfirmed: boardScreen.requestOfferAction("Draw", "accept")
        }
        AppButton {
            objectName: "declineDrawButton"
            width: parent.width
            text: "Decline draw"
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.offerActionsAvailable && boardScreen.drawOfferedByOpponent
            onClicked: boardScreen.requestOfferAction("Draw", "decline")
        }
        ConfirmAction {
            id: drawOfferAction
            objectName: "drawOfferAction"
            width: parent.width
            // Lichess's draw request ends a threefold position at once, and
            // one where the opponent cannot mate the player.
            readonly property bool claimsThreefold: boardScreen.drawClaim === "threefold"
            readonly property bool claimsDraw: claimsThreefold || boardScreen.opponentCannotMate
            actionText: claimsThreefold ? "Claim threefold repetition" : claimsDraw ? "Claim a draw" : "Offer draw"
            confirmText: claimsDraw ? "Confirm draw claim" : "Confirm draw offer"
            cancelText: claimsDraw ? "Keep playing" : "Cancel"
            busyText: claimsDraw ? "Claiming draw…" : "Offering draw…"
            busy: boardScreen.pendingGameAction === "Draw"
            critical: claimsDraw
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.offerActionsAvailable && boardScreen.canOfferDraw &&
                !boardScreen.drawOfferedByOpponent
            onConfirmed: boardScreen.requestOfferAction("Draw", "offer")
        }
        Text {
            width: parent.width
            text: "Draw offer sent"
            visible: boardScreen.offerActionsAvailable && boardScreen.drawOfferedByYou
            font.family: theme.fontFamily
            font.pixelSize: theme.fontBody
            horizontalAlignment: Text.AlignHCenter
            color: theme.text
        }

        AppButton {
            objectName: "acceptTakebackButton"
            width: parent.width
            text: "Accept takeback"
            highlighted: true
            enabled: !boardScreen.gameActionCoolingDown && !boardScreen.moveSending &&
                !boardScreen.takebackAnswersHeld && !boardScreen.takebackAsksHeld
            visible: boardScreen.offerActionsAvailable && boardScreen.takebackOfferedByOpponent
            onClicked: boardScreen.requestOfferAction("Takeback", "accept")
        }
        AppButton {
            objectName: "declineTakebackButton"
            width: parent.width
            text: "Decline takeback"
            enabled: !boardScreen.gameActionCoolingDown && !boardScreen.takebackAnswersHeld
            visible: boardScreen.offerActionsAvailable && boardScreen.takebackOfferedByOpponent &&
                !boardScreen.takebackOfferedByYou
            onClicked: boardScreen.requestOfferAction("Takeback", "decline")
        }
        AppButton {
            objectName: "offerTakebackButton"
            width: parent.width
            text: boardScreen.opponentAiLevel > 0 ? "Take back move" : "Offer takeback"
            enabled: !boardScreen.gameActionCoolingDown && !boardScreen.moveSending &&
                !boardScreen.takebackAwaitingBoard && !boardScreen.takebackAsksHeld
            visible: boardScreen.offerActionsAvailable && boardScreen.canOfferTakeback &&
                !boardScreen.takebackOfferedByOpponent
            onClicked: boardScreen.requestOfferAction("Takeback", "offer")
        }
        AppButton {
            objectName: "cancelTakebackButton"
            width: parent.width
            text: "Cancel takeback offer"
            enabled: !boardScreen.gameActionCoolingDown && !boardScreen.takebackAwaitingBoard &&
                !boardScreen.takebackWithdrawalAnswered
            visible: boardScreen.offerActionsAvailable && boardScreen.takebackOfferedByYou
            onClicked: boardScreen.requestOfferAction("Takeback", "cancel")
        }

        ConfirmAction {
            id: abortAction
            width: parent.width
            actionText: "Abort"
            confirmText: "Confirm abort"
            finalConfirmText: "Tap again to abort"
            cancelText: "Keep playing"
            busyText: "Aborting…"
            busy: boardScreen.pendingGameAction === "Abort"
            critical: true
            extraConfirm: boardScreen.confirmResign
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.gameplayAvailable && boardScreen.canAbort
            onConfirmed: boardScreen.requestGameAction({type: "Abort"}, "Abort")
        }
        ConfirmAction {
            id: berserkAction
            width: parent.width
            actionText: "Berserk (halve clock)"
            confirmText: "Confirm Berserk"
            cancelText: "Cancel"
            busyText: "Going berserk…"
            busy: boardScreen.pendingGameAction === "Berserk"
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.gameplayAvailable && boardScreen.canBerserk
            onConfirmed: boardScreen.requestGameAction({type: "Berserk"}, "Berserk")
        }
        ConfirmAction {
            id: giveTimeAction
            objectName: "giveTimeAction"
            width: parent.width
            readonly property bool resetsDays: boardScreen.giveTimeResetsDays > 0
            actionText: resetsDays ? "Reset opponent's clock to " + boardScreen.giveTimeDaysText : "Give opponent 15s"
            confirmText: resetsDays ? "Confirm reset to " + boardScreen.giveTimeDaysText : "Confirm 15s gift"
            cancelText: "Cancel"
            busyText: resetsDays ? "Resetting their clock…" : "Adding time…"
            busy: boardScreen.pendingGameAction === "AddTime"
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.gameplayAvailable && boardScreen.canGiveTime
            // Lichess ignores the seconds in correspondence; the request is the same.
            onConfirmed: boardScreen.requestGameAction(
                {type: "AddTime", seconds: 15}, "AddTime",
                resetsDays ? {resetsDays: boardScreen.giveTimeResetsDays} : null)
        }
        AppButton {
            objectName: "claimVictoryButton"
            width: parent.width
            text: (boardScreen.cannotMateOpponent ? "Claim a draw" : "Claim victory") +
                (boardScreen.claimWinInSeconds > 0
                    ? " (~" + boardScreen.claimWinInSeconds + "s)"
                    : "")
            highlighted: true
            visible: boardScreen.opponentGone
            enabled: boardScreen.canClaimDeparture && !boardScreen.gameActionCoolingDown
            // Without mating material the claim can only draw. The draw
            // claim says so; the win claim, which a noEarlyDraw game before
            // ply 60 leaves as the only one, draws too.
            onClicked: {
                if (!boardScreen.canClaimDeparture) return
                if (boardScreen.cannotMateOpponent && boardScreen.canClaimDepartureDraw)
                    boardScreen.requestGameAction({type: "ClaimDraw"}, "ClaimDraw")
                else
                    boardScreen.requestGameAction({type: "ClaimVictory"}, "ClaimVictory",
                                                  {cannotMate: boardScreen.cannotMateOpponent})
            }
        }
        Text {
            objectName: "cannotMateNotice"
            width: parent.width
            visible: boardScreen.opponentGone && boardScreen.cannotMateOpponent
            text: "You can't checkmate with the pieces you have left, so Lichess scores the claim as a draw."
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
        ConfirmAction {
            id: claimDrawAction
            objectName: "claimDrawAction"
            width: parent.width
            actionText: "Claim draw"
            confirmText: "Confirm draw claim"
            cancelText: "Keep playing"
            busyText: "Claiming draw…"
            busy: boardScreen.pendingGameAction === "ClaimDraw"
            critical: true
            enabled: !boardScreen.gameActionCoolingDown
            // The claim above draws already.
            visible: boardScreen.canClaimDepartureDraw && !boardScreen.cannotMateOpponent
            onConfirmed: {
                if (boardScreen.canClaimDepartureDraw)
                    boardScreen.requestGameAction({type: "ClaimDraw"}, "ClaimDraw")
            }
        }
        AppButton {
            width: parent.width
            text: "Cancel premove"
            visible: !boardScreen.gameOver && boardScreen.pendingPremove !== null
            onClicked: {
                boardScreen.cancelPremove()
                boardScreen.showGameActions = false
            }
        }

        // Correspondence and untimed games: try moves on this board, as from
        // lichess mobile's game menu (analysis board, engine off). Nothing
        // tried there is sent; Back to game returns to the game's position.
        AppButton {
            objectName: "exploreGameButton"
            width: parent.width
            text: "Explore position"
            visible: boardScreen.exploreOffered
            onClicked: boardScreen.startExploring()
        }

        // lila's chat presets, one tap each and no keyboard. The page stays
        // open so the tapped preset shows it went (a check) or failed.
        Column {
            objectName: "chatPresetSection"
            width: parent.width
            spacing: theme.spacingXs
            visible: boardScreen.chatPresets.length > 0

            Text {
                objectName: "chatPresetCaption"
                width: parent.width
                text: gameChat.failure.length > 0 ? "Not sent · " + gameChat.failure
                    : gameChat.paused ? (boardScreen.chatUnavailable
                        ? "Chat paused · Lichess chat is temporarily unavailable. Try again shortly."
                        : "Chat paused · Lichess is limiting chat. Try again shortly.")
                    : "Say to " + (boardScreen.opponentName || "your opponent")
                textFormat: Text.PlainText
                // Reasons run longer than the page is wide ("Lichess is
                // limiting requests. Wait before trying again."): a second
                // line rather than a cut, as the cooldown notice above.
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: gameChat.failure.length > 0 ? theme.errorText : theme.textMuted
            }
            ChatPresetGrid {
                objectName: "actionsChatPresets"
                width: parent.width
                darkMode: boardScreen.darkMode
                chat: gameChat
                presets: boardScreen.chatPresets
            }
        }

        // Board tools share a row: they are short, frequent and non-committal.
        Row {
            id: boardTools
            width: parent.width
            spacing: theme.spacingXs

            AppButton {
                objectName: "flipBoardButton"
                width: (boardTools.width - boardTools.spacing) / 2
                text: "Flip board"
                onClicked: {
                    boardScreen.manualFlip = !boardScreen.manualFlip
                    boardScreen.showGameActions = false
                }
            }
            AppButton {
                objectName: "annotateBoardButton"
                width: (boardTools.width - boardTools.spacing) / 2
                text: boardScreen.annotationMode ? "Stop drawing" : "Draw on board"
                highlighted: boardScreen.annotationMode
                onClicked: {
                    boardScreen.setAnnotationMode(!boardScreen.annotationMode)
                    boardScreen.showGameActions = false
                }
            }
        }
        Row {
            id: screenTools
            width: parent.width
            spacing: theme.spacingXs
            readonly property real buttonWidth: clearDrawingsButton.visible
                ? (screenTools.width - screenTools.spacing) / 2 : screenTools.width

            AppButton {
                objectName: "clearDrawingsButton"
                id: clearDrawingsButton
                width: screenTools.buttonWidth
                text: "Clear drawings"
                visible: boardScreen.boardAnnotations.length > 0
                onClicked: {
                    boardScreen.clearAnnotations()
                    boardScreen.showGameActions = false
                }
            }
            // Ghost cleanup, as chessmarkable's full refresh: one flashing
            // repaint of the whole screen. Normal updates stay partial.
            AppButton {
                objectName: "refreshScreenButton"
                width: screenTools.buttonWidth
                text: "Refresh screen"
                onClicked: boardScreen.refreshScreen()
            }
        }

        // Resigning ends the game: a rule sets it apart from the board tools.
        Rectangle {
            objectName: "resignDivider"
            width: parent.width
            height: theme.ruleWidth
            color: theme.divider
            visible: resignAction.visible
        }
        ConfirmAction {
            id: resignAction
            objectName: "resignAction"
            width: parent.width
            actionText: "Resign"
            confirmText: "Confirm resignation"
            finalConfirmText: "Tap again to resign"
            cancelText: "Keep playing"
            busyText: "Resigning…"
            busy: boardScreen.pendingGameAction === "Resign"
            critical: true
            extraConfirm: boardScreen.confirmResign
            enabled: !boardScreen.gameActionCoolingDown
            visible: boardScreen.gameplayAvailable && !boardScreen.canAbort && !boardScreen.resignUnavailable
            onConfirmed: boardScreen.requestGameAction({type: "Resign"}, "Resign")
        }
        Text {
            objectName: "resignUnavailableNotice"
            width: parent.width
            visible: boardScreen.gameplayAvailable && !boardScreen.canAbort && boardScreen.resignUnavailable
            text: "This challenge allows no abort: Resign opens once both players have moved."
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }
        Text {
            objectName: "cannotLoseNotice"
            width: parent.width
            visible: resignAction.visible && boardScreen.opponentCannotMate
            text: drawOfferAction.visible
                ? "Your opponent can't checkmate you, so claiming a draw or resigning ends the game in a draw."
                : "Your opponent can't checkmate you, so resigning ends the game in a draw."
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

            // Pinned like the Moves footer, so Close never pages away.
            footer: AppButton {
                objectName: "closeGameActionsButton"
                width: parent.width
                text: "Close"
                compact: true
                onClicked: boardScreen.showGameActions = false
            }
        }
        }
    }

    Loader {
        id: moveHistoryLoader
        objectName: "moveHistoryLoader"
        anchors.fill: parent
        z: 100
        active: boardScreen.showMoves
        sourceComponent: Component {
            AppDialog {
                id: moveHistoryDialog
                anchors.fill: parent
                darkMode: boardScreen.darkMode
                title: "Moves"
                backdrop: "page"
                pageByRow: true
                onDismissed: boardScreen.showMoves = false

                // Closing Moves lets the dialog go, and a queued page move
                // then returns (SeekScreen.discarded).
                property bool discarded: false
                Component.onDestruction: discarded = true

                function focusDisplayedMove() {
                    if (moveHistoryDialog.discarded) return
                    var index = boardScreen.historyIndex
                    if (index <= 0) return
                    var rowIndex = chessDisplay.moveRowIndex(index, boardScreen.positionHistory[0])
                    moveHistoryDialog.showPageContaining(historyRows.itemAt(rowIndex))
                }

                // The rows change in place: a new move fills in or adds one
                // row. Rebuilding every row cost time in proportion to the
                // game's length on each move and redrew the whole page.
                readonly property var scoreRows: boardScreen.moveRows()
                property var shownRowKeys: []
                onScoreRowsChanged: syncRows()

                function syncRows() {
                    var rows = moveHistoryDialog.scoreRows
                    var next = []
                    if (historyRowModel.count > rows.length)
                        historyRowModel.remove(rows.length, historyRowModel.count - rows.length)
                    for (var i = 0; i < rows.length; ++i) {
                        var key = JSON.stringify(rows[i])
                        next.push(key)
                        if (i >= historyRowModel.count) historyRowModel.append({row: rows[i]})
                        else if (shownRowKeys[i] !== key) historyRowModel.set(i, {row: rows[i]})
                    }
                    shownRowKeys = next
                }

                Component.onCompleted: {
                    syncRows()
                    Qt.callLater(focusDisplayedMove)
                }

                Text {
                    objectName: "boardMoveHistoryEmpty"
                    width: parent.width
                    text: boardScreen.moveHistoryIncomplete ? "Earlier moves unavailable" : "No moves yet"
                    visible: boardScreen.moveHistory.length === 0
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontBody
                    horizontalAlignment: Text.AlignHCenter
                    color: theme.textMuted
                }
                AppButton {
                    objectName: "historyStartingPositionButton"
                    width: parent.width
                    text: "Starting position"
                    visible: boardScreen.positionHistory.length > 1
                    highlighted: boardScreen.viewingHistory && boardScreen.historyIndex === 0
                    onClicked: {
                        boardScreen.showHistoryPosition(0)
                        boardScreen.showMoves = false
                    }
                }
                Repeater {
                    id: historyRows
                    model: ListModel { id: historyRowModel }

                    MoveListRow {
                        required property var row
                        objectName: "liveMoveRow"
                        width: parent.width
                        darkMode: boardScreen.darkMode
                        moveNumber: row.number
                        whiteMove: row.white
                        blackMove: row.black
                        currentIndex: boardScreen.historyIndex
                        onMoveSelected: (fenIndex) => {
                            boardScreen.showHistoryPosition(fenIndex)
                            boardScreen.showMoves = false
                        }
                    }
                }

                // A pinned footer keeps the actions reachable. Inline actions
                // scroll away, and repeating them adds controls to every page.
                footer: Row {
                    spacing: theme.spacingXs
                    readonly property real buttonWidth: boardScreen.viewingHistory
                        ? (width - spacing) / 2 : width

                    AppButton {
                        objectName: "historyReturnToLiveButton"
                        width: parent.buttonWidth
                        text: boardScreen.currentPositionLabel
                        highlighted: true
                        visible: boardScreen.viewingHistory
                        onClicked: {
                            boardScreen.returnToLive()
                            boardScreen.showMoves = false
                        }
                    }
                    AppButton {
                        objectName: "historyCloseButton"
                        width: parent.buttonWidth
                        text: "Close"
                        onClicked: boardScreen.showMoves = false
                    }
                }
            }
        }
    }

    FinishedGameAction {
        id: waitingReviewAction
        property bool denseActions: true
        pairActions: true
        gameId: boardScreen.waitingReviewGameId
        reviewButtonName: "reviewWaitingGameButton"
        exportButtonName: "exportWaitingGameButton"
        reviewText: "Review game"
        width: Math.min(boardScreen.panelWidth, theme.textFieldWidthWide)
        x: boardScreen.panelX + (boardScreen.panelWidth - width) / 2
        anchors.bottom: parent.bottom
        anchors.bottomMargin: theme.pageBottomMargin
    }

    // Top bar (main.qml): the game is the title. Back appears only once
    // leaving cannot abandon a game in progress.
    readonly property string navigationTitle: boardScreen.gameDescription || "Game"
    // Your own player bar names the account, so the top bar gives the
    // title (the game's description) the account's room. Until the board
    // is drawn there is no player bar ("Loading game…", or a finished game
    // waiting for its final position), so the top bar names the account.
    readonly property bool navigationShowsAccount: boardScreen.awaitingBoard
    readonly property string navigationBackLabel: boardScreen.canNavigateHome ? "Home" : ""

    function navigateBack() {
        if (boardScreen.canNavigateHome) boardScreen.navigateTo("HomeScreen.qml")
    }

    // Opens the next game the way Home's Resume does, on a new board.
    function openNextGame() {
        if (boardScreen.nextGameOffered) boardScreen.openGame(boardScreen.nextGameIds[0], true)
    }

    Loader {
        id: promotionLoader
        objectName: "promotionLoader"
        x: boardScreen.dockX
        y: boardScreen.promotionTop
        width: boardScreen.dockWidth
        height: parent.height - y
        z: 100
        active: boardScreen.pendingPromotion !== null
        sourceComponent: Component {
            PromotionDialog {
                anchors.fill: parent
                darkMode: boardScreen.darkMode
                backdrop: "page"
                pieceSet: boardScreen.pieceSet
                moveLabel: boardScreen.pendingPromotion
                    ? boardScreen.promotionMoveLabel(boardScreen.pendingPromotion.from,
                                                     boardScreen.pendingPromotion.to)
                    : ""
                options: boardScreen.pendingPromotion
                    ? boardScreen.pendingPromotion.options
                    : []
                pieceCodeFor: function(piece) {
                    return boardScreen.promotionPieceCode(piece)
                }
                // A move's choice waits for a takeback request (see onChosen).
                choicesEnabled: !(boardScreen.ownMovesHeld && boardScreen.pendingPromotion !== null &&
                    !boardScreen.pendingPromotion.premove && !boardScreen.pendingPromotion.explore)
                onDismissed: boardScreen.clearMovePrompts()
                onChosen: (piece) => {
                    var move = boardScreen.pendingPromotion
                    // A move's picker stays open while a takeback request is sent.
                    if (move === null || (boardScreen.ownMovesHeld && !move.premove && !move.explore)) return
                    boardScreen.pendingPromotion = null
                    if (move.premove) {
                        // The opponent may have moved while it was open.
                        boardScreen.queuePremove(move.from, move.to, piece)
                        boardScreen.executePendingPremove()
                    } else if (move.explore) {
                        boardScreen.playExploreMove(move.from, move.to, piece)
                    } else {
                        boardScreen.requestMove(move.from, move.to, piece)
                    }
                }
            }
        }
    }

    Loader {
        id: moveConfirmationLoader
        objectName: "moveConfirmationLoader"
        x: boardScreen.dockX
        y: boardScreen.confirmationTop
        width: boardScreen.dockWidth
        height: parent.height - y
        z: 100
        active: boardScreen.pendingMoveConfirmation !== null
        sourceComponent: Component {
            AppDialog {
                objectName: "moveConfirmationDialog"
                anchors.fill: parent
                darkMode: boardScreen.darkMode
                dismissOnBackground: false
                backdrop: "page"
                // Named as the score sheet will show it ("Confirm Nf3").
                title: boardScreen.pendingMoveConfirmation
                    ? "Confirm " + boardScreen.moveLabel(boardScreen.pendingMoveConfirmation.from,
                        boardScreen.pendingMoveConfirmation.to, boardScreen.pendingMoveConfirmation.promotion)
                    : ""

                Row {
                    width: parent.width
                    spacing: theme.spacingXs

                    AppButton {
                        objectName: "confirmMoveButton"
                        width: (parent.width - parent.spacing) / 2
                        text: "Confirm"
                        highlighted: true
                        enabled: !boardScreen.ownMovesHeld
                        onClicked: boardScreen.confirmPendingMove()
                    }
                    AppButton {
                        objectName: "cancelMoveButton"
                        width: (parent.width - parent.spacing) / 2
                        text: "Cancel"
                        onClicked: boardScreen.cancelPendingMove()
                    }
                }
            }
        }
    }

    Loader {
        id: gameOverLoader
        objectName: "gameOverLoader"
        x: boardScreen.dockX
        y: boardScreen.resultDockTop
        width: boardScreen.dockWidth
        height: parent.height - y
        active: boardScreen.gameOver && boardScreen.showGameOverDialog
        onActiveChanged: if (!active && boardScreen.openingReview) boardScreen.cancelGameReview()
        z: 300
        sourceComponent: Component {
            AppDialog {
                anchors.fill: parent
                darkMode: boardScreen.darkMode
                dismissOnBackground: false
                backdrop: "page"
                // What a blank chat line would add, and the card's height
                // without one as its last layout showed, which sees the line
                // as it was then laid out.
                readonly property real chatLineSpace: resultChatLine.implicitHeight + theme.spacingXs
                property real heightWithoutChatLine: 0
                onFitHeightChanged: heightWithoutChatLine =
                    fitHeight - (resultChatLine.visible ? resultChatLine.height + theme.spacingXs : 0)

                // The result is the headline (no "Game over" title above it:
                // the result says so, and the card stays short enough to dock
                // under the board); the final position stays visible above.
                Text {
                    width: parent.width
                    objectName: "gameOverSummary"
                    text: boardScreen.statusText
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLarge
                    font.bold: true
                    color: theme.text
                }
                // The opponent's newest line. The status band that shows it
                // during play holds the end presets while this card is up,
                // so a "gg" typed as the game ended, or after, reads here:
                // plain, on one elided line, in full ink. Its line is kept
                // from the start whenever the opponent can write and the dock
                // has room for it (an empty Text is a line high), so a line
                // arriving later neither grows the card nor moves it.
                Text {
                    id: resultChatLine
                    objectName: "gameOverChatLine"
                    width: parent.width
                    visible: text.length > 0 || (gameChat.available && boardScreen.resultChatLineFits)
                    text: gameChat.line
                    textFormat: Text.PlainText
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    color: theme.text
                }
                Text {
                    objectName: "rematchRefusalNotice"
                    width: parent.width
                    visible: boardScreen.rematchRefusalShown
                    text: boardScreen.rematchRefusalText
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    color: theme.textMuted
                }
                Text {
                    objectName: "gameOverFinalPositionNotice"
                    width: parent.width
                    visible: boardScreen.finalPositionUnavailable
                    text: boardScreen.finalPositionNotice
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    color: theme.textMuted
                }
                // Two rows keep the card short enough to dock under the board:
                // what to do with this game, then where to go next. Rematch
                // and New opponent share the middle column, one per row.
                Row {
                    id: resultActions
                    width: parent.width
                    spacing: theme.spacingXs
                    readonly property int columns: 1 + (resultReview.visible ? 1 : 0) + (rematchButton.visible ? 1 : 0)
                    readonly property real cellWidth: (width - (columns - 1) * spacing) / columns

                    FinishedGameAction {
                        id: resultReview
                        width: resultActions.cellWidth
                        narrow: boardScreen.replayActionsShown
                        reviewButtonName: "reviewFinishedGameButton"
                        exportButtonName: "exportFinishedGameButton"
                        reviewText: "Review game"
                        highlighted: true
                    }
                    ResultCardButton {
                        id: rematchButton
                        objectName: "rematchButton"
                        width: resultActions.cellWidth
                        text: boardScreen.rematchLabel
                        visible: boardScreen.rematchShown
                        onClicked: boardScreen.startRematch()
                    }
                    ResultCardButton {
                        objectName: "gameOverNewGameButton"
                        width: resultActions.cellWidth
                        text: "New game"
                        onClicked: {
                            boardScreen.showGameOverDialog = false
                            boardScreen.navigateTo("SeekScreen.qml")
                        }
                    }
                }
                Row {
                    id: leaveActions
                    width: parent.width
                    spacing: theme.spacingXs
                    readonly property int columns: 1 + (showBoardButton.visible ? 1 : 0) + (newOpponentButton.visible ? 1 : 0)
                    readonly property real cellWidth: (width - (columns - 1) * spacing) / columns

                    ResultCardButton {
                        id: showBoardButton
                        objectName: "viewFinalBoardButton"
                        width: leaveActions.cellWidth
                        text: !boardScreen.finalPositionUnavailable ? "Show board"
                            : narrow ? "Last position" : "Show last position"
                        visible: !boardScreen.finalPositionUnavailable || boardScreen.liveFen.length > 0
                        onClicked: boardScreen.showGameOverDialog = false
                    }
                    ResultCardButton {
                        id: newOpponentButton
                        objectName: "newOpponentButton"
                        width: leaveActions.cellWidth
                        text: "New opponent"
                        visible: boardScreen.newOpponentOffered
                        onClicked: boardScreen.findNewOpponent()
                    }
                    ResultCardButton {
                        objectName: "gameOverHomeButton"
                        width: leaveActions.cellWidth
                        text: "Home"
                        onClicked: {
                            boardScreen.showGameOverDialog = false
                            boardScreen.navigateTo("HomeScreen.qml")
                        }
                    }
                }
            }
        }
    }

    // The result card arrives as the last move lands, often under a pen that
    // was aimed at the board; its buttons wait a moment before taking taps,
    // and again whenever the card moves while it shows (a turn, or a line or
    // notice it has no room for), so a tap aimed at one button cannot land
    // on another that moved under it.
    TapGuard {
        id: resultTapGuard
        objectName: "resultTapGuard"
        x: boardScreen.dockX
        y: boardScreen.resultDockTop
        width: boardScreen.dockWidth
        height: parent.height - y
        z: 301
        armKey: gameOverLoader.active ? "result@" + Math.round(boardScreen.resultDockTop) : ""
    }
    readonly property bool resultActionsArmed: resultTapGuard.armed

    // The end presets beside the result. Lichess takes player chat after
    // the end, and the status band under the opponent's card is blank while
    // the result card shows, so they take that band: the card keeps its
    // layout and the final position stays uncovered. Above the result dock's
    // tap catcher, opaque, and armed like the card's buttons. A surface too
    // short for the card below the band (the dock over both cards beside the
    // board, or up over the board under it) has none: they would cover the
    // card, and Actions still has them.
    Item {
        id: resultChat
        objectName: "resultChatPresets"
        x: boardColumn.x + topPlayerBar.x
        y: boardColumn.y + topPlayerBar.y + topPlayerBar.cardHeight
        width: topPlayerBar.width
        height: topPlayerBar.statusLineHeight
        z: 300
        visible: gameOverLoader.active && boardScreen.chatPresetGroup === "end" && boardColumn.visible &&
            height >= theme.touchTarget && boardScreen.resultDockTop >= y + height - 0.5
        // The board's buttons are 96 px tall, like the offer's Accept/Decline.
        readonly property bool denseActions: true

        Rectangle {
            anchors.fill: parent
            color: theme.background
        }
        EinkRefreshArea {
            anchors.fill: parent
            displayMethod: EinkRefreshArea.UI
        }
        // Names the buttons as chat, not as more result actions. A failed
        // preset says so here; the band has no room for the reason, which
        // Actions' chat caption gives. It is as wide as its widest word, so
        // the presets beside it stay where they are when a failure or a
        // wait renames it: "Not sent" pushed Good game under a finger on its
        // way to Well played (round 223).
        Text {
            id: resultChatLabel
            objectName: "resultChatLabel"
            anchors.left: parent.left
            anchors.leftMargin: theme.spacingSmall
            anchors.verticalCenter: parent.verticalCenter
            width: Math.ceil(Math.max(resultChatSay.advanceWidth, resultChatPaused.advanceWidth,
                                      resultChatNotSent.advanceWidth))
            text: gameChat.failure.length > 0 ? resultChatNotSent.text
                : gameChat.paused ? resultChatPaused.text : resultChatSay.text
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: gameChat.failure.length > 0 ? theme.errorText : theme.textMuted

            TextMetrics { id: resultChatSay; font: resultChatLabel.font; text: "Say" }
            TextMetrics { id: resultChatPaused; font: resultChatLabel.font; text: "Paused" }
            TextMetrics { id: resultChatNotSent; font: resultChatLabel.font; text: "Not sent" }
        }
        ChatPresetGrid {
            anchors.left: resultChatLabel.right
            anchors.leftMargin: theme.spacingSmall
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            columns: gameChat.endPresets.length
            darkMode: boardScreen.darkMode
            chat: gameChat
            presets: gameChat.endPresets
        }
        TapGuard {
            objectName: "resultChatTapGuard"
            anchors.fill: parent
            armKey: resultChat.visible ? "result" : ""
        }
    }

    // "Refresh screen" (ScreenRefresh.qml): main.qml supplies `refreshWindow`,
    // which refreshes the whole window, top bar included, the way it supplies
    // navigateTo. Used without main.qml, the screen refreshes its own area.
    property var refreshWindow: null

    function refreshScreen() {
        boardScreen.showGameActions = false
        if (typeof boardScreen.refreshWindow === "function") boardScreen.refreshWindow()
        else screenRefresh.start()
    }

    ScreenRefresh {
        id: screenRefresh
        objectName: "boardScreenRefresh"
        anchors.fill: parent
        z: 1000
        darkMode: boardScreen.darkMode
    }

    // How you were looking at the game you leave. The app opens another game
    // on a new board (openGame(id, true)); a board handed another game anyway
    // opens it as that new board would: Game actions and Moves were the old
    // game's, and a Resign armed there must not resign the new one; drawing
    // would take the first taps meant as moves; and your side is at the
    // bottom.
    function leaveGameView() {
        boardScreen.showGameActions = false
        boardScreen.showMoves = false
        boardScreen.annotationMode = false
        boardScreen.clearAnnotations()
        boardScreen.manualFlip = false
    }

    function resetPlayerStatuses() {
        boardScreen.yourStatusTitle = ""
        boardScreen.yourStatusKnown = false
        boardScreen.yourOnline = false
        boardScreen.yourPlaying = false
        boardScreen.yourStreaming = false
        boardScreen.yourPatron = false
        boardScreen.yourFlair = ""
        boardScreen.resetOpponentStatuses()
    }

    function resetOpponentStatuses() {
        boardScreen.opponentStatusTitle = ""
        boardScreen.opponentStatusKnown = false
        boardScreen.opponentOnline = false
        boardScreen.opponentPlaying = false
        boardScreen.opponentStreaming = false
        boardScreen.opponentPatron = false
        boardScreen.opponentFlair = ""
    }

    function applyPlayerStatus(player) {
        var playerId = (player.id || "").toLowerCase()
        if (playerId.length === 0) return
        if (playerId === boardScreen.yourId.toLowerCase()) {
            boardScreen.yourStatusKnown = true
            boardScreen.yourOnline = player.online || false
            boardScreen.yourPlaying = player.playing || false
            boardScreen.yourStreaming = player.streaming || false
            boardScreen.yourPatron = player.patron || false
            boardScreen.yourFlair = player.flair || ""
            boardScreen.yourStatusTitle = player.title || ""
        } else if (playerId === boardScreen.opponentId.toLowerCase()) {
            boardScreen.opponentStatusKnown = true
            boardScreen.opponentOnline = player.online || false
            boardScreen.opponentPlaying = player.playing || false
            boardScreen.opponentStreaming = player.streaming || false
            boardScreen.opponentPatron = player.patron || false
            boardScreen.opponentFlair = player.flair || ""
            boardScreen.opponentStatusTitle = player.title || ""
        }
    }

    function clearGameInput() {
        boardScreen.stopExploring()
        boardScreen.rollbackMovePreview()
        boardScreen.legalMoves = []
        boardScreen.clearMovePrompts()
        moveRequestGate.clear()
        boardScreen.pendingPremove = null
        boardScreen.resetGameActionControls()
        boardScreen.pendingActionRequest = null
        boardScreen.forgetTakebackRequest()
        boardScreen.forgetLostMove()
        boardScreen.boardNotice = null
    }

    function waitForFinalPosition(gameId) {
        if ((boardScreen.gameOver && boardScreen.gameId === gameId) ||
                boardScreen.finalPositionGameId === gameId) return
        boardScreen.clearGameInput()
        boardScreen.clockPulse += 1
        boardScreen.liveClock = {
            whiteMs: boardScreen.displayClockFor("white"),
            blackMs: boardScreen.displayClockFor("black"),
            firstMoveMs: null, paused: true, receivedAt: 0
        }
        boardScreen.awaitingGameStart = false
        boardScreen.opponentDeparture = null
        boardScreen.finalPositionGameId = gameId
    }

    function completeGame(result, reason, perspective) {
        if (boardScreen.abortedGameId && boardScreen.abortedGameId === boardScreen.gameId) {
            result = "aborted"
            reason = "Aborted"
        }
        boardScreen.clearGameInput()
        boardScreen.returnToLive()
        giveTimeWait.stop()
        // The result card docks over the board; Show board must show it. A
        // Review asked from Game actions carries on: the card's own action
        // shows it opening, and Show board cancels it as for one asked there.
        boardScreen.closingActionsAtFinish = true
        boardScreen.showGameActions = false
        boardScreen.closingActionsAtFinish = false
        boardScreen.showMoves = false
        boardScreen.clockPulse += 1
        boardScreen.liveClock = {
            whiteMs: boardScreen.displayClockFor("white"),
            blackMs: boardScreen.displayClockFor("black"),
            firstMoveMs: null,
            paused: false,
            receivedAt: 0
        }
        boardScreen.resultPerspective = perspective === undefined
            ? (boardScreen.yourColorUnverified ? "" : boardScreen.yourColor) : perspective
        boardScreen.gameResult = chessDisplay.resultForSide(result, boardScreen.resultPerspective)
        var outcome
        if (result === "draw") {
            outcome = "Draw"
        } else if (result === "white" || result === "black") {
            outcome = boardScreen.gameResult === "win" ? "You won" :
                (boardScreen.gameResult === "loss" ? "You lost" : chessDisplay.resultLabel(result))
        } else {
            outcome = reason || (result ? chessDisplay.resultLabel(result) : "Game ended")
        }
        boardScreen.gameOver = true
        boardScreen.awaitingGameStart = false
        boardScreen.finalPositionGameId = ""
        boardScreen.streamReconnecting = false
        boardScreen.streamWaitReason = ""
        boardScreen.gameReason = reason
        // A reason that already names the outcome ("Draw by agreement")
        // stands alone rather than reading "Draw · Draw by agreement".
        boardScreen.gameOutcomeText = !reason || reason === outcome ? outcome
            : reason.indexOf(outcome + " ") === 0 ? reason
            : outcome + " · " + reason
        boardScreen.showGameOverDialog = true
    }

    // New game opens with the finished game's terms queued and sends them
    // through its own flow: waiting, Stop waiting, a decline, a retry.
    function playAgain(request) {
        SeekMemory.queueGame(request)
        boardScreen.showGameOverDialog = false
        boardScreen.showGameActions = false
        boardScreen.navigateTo("SeekScreen.qml")
    }

    function startRematch() {
        var offer = boardScreen.rematchOffer
        if (offer !== null) {
            if (boardScreen.acceptingRematch || !boardScreen.acceptRematchOffer) return
            boardScreen.clearRematchNotice(false)
            var refusal = boardScreen.acceptRematchOffer(offer.id)
            if (refusal) boardScreen.showRematchRefusal(refusal.message, refusal.waits, offer.id)
            return
        }
        var terms = boardScreen.rematchTerms
        if (!boardScreen.rematchOffered) return
        boardScreen.playAgain({
            kind: terms.username ? "challenge" : "computer",
            username: terms.username || "", level: terms.level || 0,
            minutes: terms.minutes, limit_seconds: terms.limit_seconds, increment: terms.increment, days: terms.days,
            rated: terms.rated === true, color: terms.color, fen: terms.fen || "",
            variant: terms.variant || ""
        })
    }

    // On the result card when it is up, else in the status line until the
    // next accept, Game actions opens again or a newer offer comes; a wait,
    // until it ends. Not at all once a newer offer is on the board: the
    // refusal was of one that is no longer there.
    function showRematchRefusal(message, waits, offerId) {
        var offer = boardScreen.rematchOffer
        if (offerId && offer !== null && offer.id !== offerId) return
        var text = message || "Lichess could not accept the rematch."
        var bound = waits === true
        if (boardScreen.gameOver && boardScreen.showGameOverDialog) {
            boardScreen.rematchRefusal = text
            boardScreen.rematchRefusalWaits = bound
            boardScreen.rematchRefusalOfferId = offerId || ""
        } else {
            boardScreen.boardNotice = {text: text, positionBound: false, rematch: true, waits: bound,
                                       offerId: offerId || ""}
        }
    }

    function noticeText(notice) {
        return notice.rematch === true && notice.waits === true && boardScreen.challengeReplyWaitText.length > 0
            ? boardScreen.challengeReplyWaitText : notice.text
    }

    function clearRematchNotice(waitsOnly) {
        if (!waitsOnly || boardScreen.rematchRefusalWaits) {
            boardScreen.rematchRefusal = ""
            boardScreen.rematchRefusalWaits = false
        }
        var notice = boardScreen.boardNotice
        if (notice !== null && notice.rematch === true && (!waitsOnly || notice.waits === true))
            boardScreen.boardNotice = null
    }

    function findNewOpponent() {
        var terms = boardScreen.rematchTerms
        if (!boardScreen.newOpponentOffered) return
        // The terms' rated follows lila's challenge rule, under which a
        // Chess960 game by days is never rated. A seek has no such rule
        // (lila HookConfig.updateFrom keeps the game's rated, and Seek.make
        // takes it), so a rated Chess960 game by days pairs rated again.
        var chess960ByDays = terms.variant === "chess960" && terms.days > 0
        boardScreen.playAgain({
            kind: "seek", minutes: terms.minutes, limit_seconds: terms.limit_seconds, increment: terms.increment,
            days: terms.days,
            rated: terms.rated === true || (chess960ByDays && boardScreen.resultRated === true),
            variant: terms.variant || ""
        })
    }

    function showOutcomeWithoutFinalPosition(msg) {
        var gameChanged = boardScreen.gameId !== msg.game_id
        var outcome = msg.outcome || {}
        if (gameChanged) {
            // Another game's opponent: its statuses are not this one's, and
            // its id would open a chat this message cannot vouch for (it
            // names no event, whose chat the players do not have).
            boardScreen.leaveGameView()
            boardScreen.resetPlayerStatuses()
            boardScreen.opponentId = ""
            boardScreen.rematchTerms = null
            boardScreen.reviewInitialFen = ""
            boardScreen.reviewTerminalLineHash = ""
            boardScreen.reviewHistoryComplete = false
            boardScreen.moveHistoryIncomplete = false
            boardScreen.skipHistorySnapshotRequest = false
            boardScreen.clearGameInput()
            boardScreen.fen = ""
            boardScreen.liveFen = ""
            boardScreen.moveHistory = []
            boardScreen.positionHistory = []
            boardScreen.historyIndex = -1
            // Nor does it name the game's event, clock, players or last
            // move: the old game's go, as a new board has none.
            boardScreen.pairedEvent = ""
            boardScreen.yourName = ""
            boardScreen.yourRating = null
            boardScreen.yourId = ""
            boardScreen.yourTitle = ""
            boardScreen.yourProvisional = false
            boardScreen.opponentAiLevel = 0
            boardScreen.initialClockMs = null
            boardScreen.gameSpeed = ""
            boardScreen.chess960 = false
            boardScreen.liveClock = ({whiteMs: 0, blackMs: 0, firstMoveMs: null, paused: false, receivedAt: 0})
            boardScreen.turn = "white"
            boardScreen.liveTurn = "white"
            boardScreen.lastMove = null
            boardScreen.liveLastMove = null
            boardScreen.inCheck = false
            boardScreen.liveInCheck = false
            boardScreen.livePositionId = undefined
            boardScreen.captureHistory = null
            boardScreen.gameId = msg.game_id
        }
        var color = chessDisplay.verifiedSide(msg.your_color) || ""
        var opponent = color ? msg.opponent || {} : {}
        if (gameChanged || msg.opponent || !color) {
            boardScreen.opponentName = opponent.name || ""
            boardScreen.opponentRating = typeof opponent.rating === "number" ? opponent.rating : null
            // The rest of the identity goes with them: the player bar and
            // Review read the title and the provisional mark.
            boardScreen.opponentTitle = opponent.title || ""
            boardScreen.opponentProvisional = opponent.provisional === true
        }
        // With no side the board cannot say which player was the opponent:
        // what Lichess said of their account goes with the name.
        if (!color) {
            boardScreen.resetOpponentStatuses()
            boardScreen.opponentId = ""
        }
        if (color) boardScreen.yourColor = color
        boardScreen.yourColorUnverified = !color
        boardScreen.applyGameRating(msg.game_id, msg.rated, outcome.rating_diff)
        boardScreen.streamFailure = null
        boardScreen.finalPositionUnavailable = true
        if (msg.review_supported === false) boardScreen.finishedReviewSupported = false
        boardScreen.completeGame(outcome.result || "", outcome.reason || "", color)
    }

    function finishAfterStreamRefusal() {
        if (!boardScreen.awaitingFinalPosition || !boardScreen.streamError) return
        // Waiting on a refused stream hides Review. Guessing the outcome can show a false result.
        boardScreen.showOutcomeWithoutFinalPosition({
            game_id: boardScreen.finalPositionGameId,
            your_color: boardScreen.gameId === boardScreen.finalPositionGameId && boardScreen.liveFen.length > 0 &&
                    !boardScreen.yourColorUnverified
                ? boardScreen.yourColor : ""
        })
    }

    function openFinishedGame(draft) {
        var gameId = boardScreen.reviewableGameId
        if (!gameId) return
        // Keep Board proof on a draft retry. Switching to History loses it,
        // and rechecking the normal PGN action changes what that action opens.
        var recoveringDraft = draft && draft.gameId === gameId
        if (!boardScreen.finishedReviewSupported && !recoveringDraft) {
            if (boardScreen.openPgnExport) boardScreen.openPgnExport(gameId, false)
            return
        }
        if (boardScreen.openingReview || boardScreen.reviewBlockedByCooldown) return
        boardScreen.reviewOpenError = ""
        boardScreen.openGameReview(gameId, boardScreen.finishedReviewGame(),
                                   !boardScreen.finishedGameSelected || boardScreen.finalPositionUnavailable || !boardScreen.gameResult,
                                   recoveringDraft ? draft : null)
    }

    function finishedReviewGame() {
        var gameId = boardScreen.reviewableGameId
        var finished = boardScreen.finishedGameSelected
        var aborted = boardScreen.abortedGameId === gameId
        var mode = boardScreen.gameRatingMode
        var side = finished ? chessDisplay.verifiedSide(boardScreen.resultPerspective) : null
        return {
            game_id: gameId,
            review_requires_initial_fen: boardScreen.reviewInitialFenGameId === gameId,
            review_initial_fen: boardScreen.gameId === gameId ? boardScreen.reviewInitialFen : "",
            review_terminal_line_hash: finished ? boardScreen.reviewTerminalLineHash : "",
            opponent_name: side ? boardScreen.opponentName : null,
            opponent_rating: side ? boardScreen.opponentRating : null,
            opponent_provisional: side ? boardScreen.opponentProvisional : null,
            result: aborted ? "aborted" : finished ? boardScreen.gameResult : "",
            termination: aborted ? "Aborted" : finished ? boardScreen.gameReason : "",
            your_color: side,
            rated: mode && mode.gameId === gameId ? mode.rated : null,
            rating_diff: finished ? boardScreen.resultRatingDiff : null
        }
    }

    function reviewBoardHistory() {
        if (!boardScreen.reviewHistoryComplete || boardScreen.gameId !== boardScreen.waitingReviewGameId) return null
        return {
            game_id: boardScreen.gameId, position_id: boardScreen.livePositionId, fen: boardScreen.liveFen,
            move_history: boardScreen.moveHistory, position_history: boardScreen.positionHistory,
            capture_history: boardScreen.captureHistory, initial_in_check: boardScreen.initialInCheck
        }
    }

    function rememberAbort(gameId) {
        if (!gameId) return
        boardScreen.abortedGameId = gameId
        if (boardScreen.gameRatingChange && boardScreen.gameRatingChange.gameId === gameId)
            boardScreen.gameRatingChange = null
        if (boardScreen.gameId === gameId && boardScreen.gameOver) {
            boardScreen.gameResult = "aborted"
            boardScreen.gameReason = "Aborted"
            boardScreen.gameOutcomeText = "Aborted"
        }
    }

    function applyGameRating(gameId, rated, diff) {
        var mode = boardScreen.gameRatingMode
        // A late event cannot reverse a known Casual flag for the same game.
        if (typeof rated === "boolean" && (!mode || mode.gameId !== gameId || (mode.rated && !rated))) {
            mode = {gameId: gameId, rated: rated}
            boardScreen.gameRatingMode = mode
        }
        var previous = boardScreen.gameRatingChange
        if (boardScreen.abortedGameId === gameId || (mode && mode.gameId === gameId && mode.rated === false)) {
            if (previous && previous.gameId === gameId) boardScreen.gameRatingChange = null
        } else if (typeof diff === "number") {
            boardScreen.gameRatingChange = {gameId: gameId, diff: diff}
        }
    }

    function recordObservedFinish(gameId, rated, aborted) {
        if (aborted === true) boardScreen.rememberAbort(gameId)
        boardScreen.applyGameRating(gameId, rated)
        boardScreen.observedFinishGameId = gameId
    }

    // An abort, the rating and the replay terms from a snapshot. Only a
    // finished snapshot carries terms, and a later one can correct them (a
    // Casual finish) after the card is up.
    function applyFinishFacts(msg, gameId, gameChanged) {
        if (msg.outcome && msg.outcome.result === "aborted") boardScreen.rememberAbort(gameId)
        boardScreen.applyGameRating(gameId, msg.rated, msg.outcome ? msg.outcome.rating_diff : null)
        if (msg.outcome || gameChanged)
            boardScreen.rematchTerms = msg.outcome && msg.rematch && typeof msg.rematch === "object" ? msg.rematch : null
    }

    function handleMessage(msg) {
        if (msg.type === "BoardState") {
            // As drawn before this board: a premove it sets off goes before
            // the board's changes are (executePendingPremove).
            var lineInViewBefore = boardScreen.chatLineInView()
            var nextLastMove = msg.last_move || null
            var nextGameId = msg.game_id || ""
            var gameChanged = boardScreen.gameId !== nextGameId
            if (!gameChanged) {
                boardScreen.noteTakebackLanding(msg)
                boardScreen.noteLostMoveBoard(msg)
            }
            var hasFullHistory = chessDisplay.hasFullBoardHistory(msg)
            var terminalLineHash = chessDisplay.terminalBoardLineHash(msg)
            var repairsFinishedHistory = !gameChanged && boardScreen.gameOver &&
                boardScreen.moveHistoryIncomplete && hasFullHistory && msg.outcome &&
                msg.fen === boardScreen.liveFen && !!terminalLineHash && terminalLineHash === boardScreen.reviewTerminalLineHash &&
                chessDisplay.resultForSide(msg.outcome.result, boardScreen.resultPerspective) === boardScreen.gameResult &&
                msg.outcome.reason === boardScreen.gameReason
            // A finish whose moves Lichess left out keeps its position, but a
            // later finished snapshot still corrects its rating and terms.
            if (!gameChanged && boardScreen.gameOver && boardScreen.moveHistoryIncomplete &&
                    !boardScreen.finalPositionUnavailable && msg.outcome && !repairsFinishedHistory) {
                boardScreen.applyFinishFacts(msg, nextGameId, false)
                return
            }
            // positionHistory also grows from deltas, whose first retained
            // position need not be the start.
            var initialFen = chessDisplay.boardInitialFen(msg)
            if (gameChanged || initialFen) boardScreen.reviewInitialFen = initialFen || ""
            if (gameChanged || terminalLineHash) boardScreen.reviewTerminalLineHash = terminalLineHash || ""
            if (nextGameId && msg.review_requires_initial_fen === true)
                boardScreen.reviewInitialFenGameId = nextGameId
            var awaitingFinal = !msg.outcome && (msg.awaiting_final_position === true ||
                (boardScreen.finalPositionGameId.length > 0 && boardScreen.finalPositionGameId === nextGameId))
            var awaitingStart = !awaitingFinal && msg.awaiting_game_start === true
            var startChanged = boardScreen.awaitingGameStart !== awaitingStart
            boardScreen.applyFinishFacts(msg, nextGameId, gameChanged)
            if (!gameChanged && boardScreen.gameOver && !repairsFinishedHistory &&
                    (!boardScreen.finalPositionUnavailable || !msg.outcome)) return
            boardScreen.finalPositionUnavailable = false
            boardScreen.streamFailure = null
            if (typeof msg.game_stream_connected === "boolean") {
                boardScreen.streamReconnecting = !msg.game_stream_connected
                if (msg.game_stream_connected) boardScreen.streamWaitReason = ""
            }
            var positionChanged = boardScreen.liveFen !== msg.fen ||
                gameChanged
            var positionIdentityChanged = Number.isInteger(boardScreen.livePositionId) &&
                Number.isInteger(msg.position_id) && boardScreen.livePositionId !== msg.position_id
            var samePosition = !positionChanged && !positionIdentityChanged
            var fullPositions = msg.position_history
            var fullMoves = msg.move_history
            var continues = !gameChanged && chessDisplay.extendsBoardHistory(boardScreen.livePositionId, boardScreen.liveFen, msg)
            var hasHistoryArrays = fullPositions != null || fullMoves != null
            var hasAppend = typeof msg.appended_move === "string" && !!msg.appended_move
            var legacyAppend = !hasHistoryArrays && msg.previous_position_id == null
            var wasIncomplete = !gameChanged && boardScreen.moveHistoryIncomplete
            var append = !gameChanged && !wasIncomplete && hasAppend && (continues || legacyAppend)
            // The predecessor proves the next ply even with missing history.
            // Legality admits rewrites, and requiring the whole line drops valid premoves.
            var linkedAdvance = hasAppend && continues && msg.previous_position_id != null
            // Keep the confirmed position. Joining a delta across a gap mislabels moves,
            // and discarding the whole packet can hide a result or freeze legal play.
            var incomplete = !hasFullHistory && (wasIncomplete || (!append && !samePosition))
            var historyBroke = incomplete && !wasIncomplete
            boardScreen.moveHistoryIncomplete = incomplete
            if (hasFullHistory || gameChanged) boardScreen.skipHistorySnapshotRequest = false
            if (chessDisplay.omittedBoardHistoryStart(msg)) boardScreen.skipHistorySnapshotRequest = true
            boardScreen.reviewHistoryComplete = hasFullHistory ||
                (!incomplete && boardScreen.reviewHistoryComplete && (continues || samePosition))
            // A transposition can keep the FEN and change the line. Applying
            // every full snapshot interrupts browsing, while FEN alone misses it.
            var rewrittenHistory = !positionChanged && hasFullHistory &&
                (!boardScreen.sameHistory(fullMoves, boardScreen.moveHistory) ||
                 !boardScreen.sameHistory(fullPositions, boardScreen.positionHistory))
            var boardChanged = positionChanged || rewrittenHistory || historyBroke
            var promptScopeChanged = boardChanged || positionIdentityChanged
            // Check the old page before the rows grow. Always focusing would
            // interrupt reading, while focusing only on open leaves new moves clipped.
            var followNewestMove = boardChanged && !gameChanged && !boardScreen.viewingHistory &&
                (append || hasFullHistory) && moveHistoryLoader.item && moveHistoryLoader.item.atLastPage
            // Anchor the selected prefix. Jumping on every move interrupts browsing,
            // while keeping the index alone can show a different move after a takeback.
            var viewedPly = boardScreen.historyIndex
            var keepViewedPosition = !gameChanged && !msg.outcome && boardScreen.viewingHistory &&
                ((append && continues) || (hasFullHistory && viewedPly < fullMoves.length &&
                 boardScreen.sameHistory(fullMoves.slice(0, viewedPly), boardScreen.moveHistory.slice(0, viewedPly)) &&
                 boardScreen.sameHistory(fullPositions.slice(0, viewedPly + 1),
                                         boardScreen.positionHistory.slice(0, viewedPly + 1))))
            // Explore's position is what the screen shows until the next
            // game's board is drawn; stopExploring puts the old game's live
            // position back first, which the screen never showed.
            var shownBefore = gameChanged && boardScreen.exploring ? boardScreen.captureBoardAppearance() : null
            if (gameChanged) {
                boardScreen.stopExploring(true)
                boardScreen.leaveGameView()
                boardScreen.resetPlayerStatuses()
                if (boardScreen.gameRatingChange !== null &&
                        boardScreen.gameRatingChange.gameId !== nextGameId) {
                    boardScreen.gameRatingChange = null
                }
                if (boardScreen.gameRatingMode !== null && boardScreen.gameRatingMode.gameId !== nextGameId) {
                    boardScreen.gameRatingMode = null
                }
                if (boardScreen.abortedGameId !== nextGameId) boardScreen.abortedGameId = ""
                boardScreen.pendingActionRequest = null
                boardScreen.forgetTakebackRequest()
                boardScreen.forgetLostMove()
                boardScreen.captureHistory = null
            }
            boardScreen.gameId = nextGameId
            // The opponent's chat line stays until your next move lands. A
            // takeback that leaves them to move is no move of yours: the line
            // they sent with the proposal sat behind its Accept and Decline.
            // A move made while the line was out of view (an offer's Accept
            // and Decline in its place, or a notice leaving it no room)
            // takes the offer or the notice away, not the line, which shows
            // from this board on; so does a line that came after the move
            // was sent. A move sent from here is judged as it was sent
            // (chatLineAtMove); one from elsewhere by the band as it stands,
            // whose offers and notice are still the board before this one.
            var newPly = boardScreen.plyOf(msg.fen)
            var tookBack = newPly >= 0 && newPly < boardScreen.plyOf(boardScreen.liveFen)
            var atMove = boardScreen.chatLineAtMove
            var lineSeen = atMove !== null && atMove.fromFen === boardScreen.liveFen
                ? atMove.inView && atMove.line === gameChat.line : boardScreen.chatLineInView()
            if (!gameChanged && positionChanged && !tookBack && lineSeen &&
                    msg.turn !== chessDisplay.verifiedSide(msg.your_color))
                gameChat.clearLine()
            if (positionChanged) boardScreen.chatLineAtMove = null
            boardScreen.livePositionId = msg.position_id
            boardScreen.awaitingGameStart = awaitingStart
            boardScreen.opponentDeparture = msg.opponent_departure || null
            if (promptScopeChanged || startChanged) {
                var continuesLine = !startChanged && !gameChanged && boardChanged &&
                    (append || linkedAdvance || (hasFullHistory && boardScreen.extendsLiveHistory(msg, 1)))
                // A piece picked during the opponent's turn stays picked through
                // their move, as on lichess, so the next tap plays it. beginMove
                // still checks the new legal moves.
                var keptSelection = continuesLine && boardScreen.turn !== boardScreen.yourColor &&
                    boardScreen.pendingPromotion === null && boardScreen.pendingMoveConfirmation === null &&
                    boardScreen.selectionSurvives(msg.fen) ? boardScreen.selectedSquare : ""
                // Invalidate unsent prompts on the authoritative change. FEN
                // alone misses rewrites, and rechecking legality could still
                // submit a move selected on the old line. Explore's own
                // prompt and selection are about the explored board.
                // A premove's piece picker stays open through the opponent's
                // move, as lichess's does; the piece then chosen plays the
                // move if it is still legal (executePendingPremove).
                var premovePicker = !msg.outcome && boardScreen.pendingPromotion !== null &&
                    boardScreen.pendingPromotion.premove === true ? boardScreen.pendingPromotion : null
                if (premovePicker !== null) {
                    // Kept as a queued premove is (below): through the next
                    // position, or through the preview and reply together.
                    var keepsPicker = continuesLine
                    if (premovePicker.previewFen &&
                            moveRequestGate.matches(nextGameId, premovePicker.previewRequestId)) {
                        if (continuesLine && msg.fen === premovePicker.previewFen) {
                            premovePicker.previewFen = ""
                        } else {
                            keepsPicker = !startChanged && !gameChanged && !wasIncomplete && hasFullHistory &&
                                boardScreen.confirmsPreviewAndReply(msg, premovePicker)
                        }
                    }
                    if (!keepsPicker) premovePicker = null
                }
                if (!boardScreen.exploring) boardScreen.clearMovePrompts()
                if (premovePicker !== null) boardScreen.pendingPromotion = premovePicker
                if (promptScopeChanged && !keepViewedPosition) boardScreen.clearAnnotations()
                boardScreen.resetGameActionControls()
                var premove = boardScreen.pendingPremove
                if (premove !== null) {
                    var continuesPremove = continuesLine
                    if (premove.previewFen && moveRequestGate.matches(nextGameId, premove.previewRequestId)) {
                        if (continuesLine && msg.fen === premove.previewFen) {
                            premove.previewFen = ""
                        } else {
                            continuesPremove = !startChanged && !gameChanged && !wasIncomplete && hasFullHistory &&
                                boardScreen.confirmsPreviewAndReply(msg, premove)
                        }
                    }
                    if (!continuesPremove) boardScreen.cancelPremove()
                }
                if (!boardScreen.exploring) boardScreen.selectedSquare = keptSelection
            }
            var initialInCheck = !gameChanged && boardScreen.initialInCheck
            if (hasFullHistory) {
                initialInCheck = typeof msg.initial_in_check === "boolean" ? msg.initial_in_check :
                    fullPositions.length === 1 && msg.in_check === true
                // A legacy snapshot still supplies live totals, but cannot date those captures.
                boardScreen.captureHistory = msg.capture_history || null
            } else if (incomplete) {
                initialInCheck = msg.in_check === true
                boardScreen.captureHistory = null
            }
            var previous = shownBefore || (boardChanged || initialInCheck !== boardScreen.initialInCheck
                ? boardScreen.captureBoardAppearance() : null)
            boardScreen.initialInCheck = initialInCheck
            if (awaitingFinal) boardScreen.legalMoves = []
            else if (boardChanged || startChanged) boardScreen.legalMoves = msg.legal_moves
            if (boardChanged) {
                boardScreen.liveFen = msg.fen
                boardScreen.previewFen = ""
                boardScreen.confirmationPreview = null
                boardScreen.previewClock = null
                // Full sync (game load/resume/takeback) carries the whole line and
                // replaces our copy; a normal one-move advance sends neither array,
                // just appended_move, so we grow our own copy by this message's fen
                // and SAN (see backend protocol.rs BoardState).
                if (hasFullHistory) {
                    boardScreen.positionHistory = fullPositions
                    boardScreen.moveHistory = fullMoves || []
                } else if (append) {
                    boardScreen.positionHistory =
                        boardScreen.positionHistory.concat([msg.fen])
                    boardScreen.moveHistory =
                        boardScreen.moveHistory.concat([msg.appended_move])
                    if (boardScreen.captureHistory !== null && typeof msg.appended_capture === "string") {
                        boardScreen.captureHistory = boardScreen.captureHistory.concat([
                            {ply: boardScreen.moveHistory.length, piece: msg.appended_capture}
                        ])
                    }
                } else {
                    boardScreen.positionHistory = [msg.fen]
                    boardScreen.moveHistory = []
                }
                if (!keepViewedPosition) {
                    boardScreen.historyIndex = boardScreen.positionHistory.length - 1
                    // Explore keeps its board; the status line names the change.
                    if (!boardScreen.exploring) boardScreen.fen = msg.fen
                }
                if (boardScreen.exploring) {
                    // One more move on the same line is named; a takeback or a
                    // resync is only reported.
                    var played = continuesLine && boardScreen.moveHistory.length > 0
                    var moverIsYou = (msg.turn === "white" ? "black" : "white") === boardScreen.yourColor
                    boardScreen.exploreGameChange = played
                        ? (moverIsYou ? "You played " : "Opponent played ") +
                          chessDisplay.plyLabel(boardScreen.moveHistory.length, boardScreen.positionHistory[0],
                                                boardScreen.moveHistory[boardScreen.moveHistory.length - 1])
                        : "The game's position changed"
                }
                boardScreen.turn = msg.turn
                boardScreen.liveTurn = msg.turn
                boardScreen.lastMove = nextLastMove
                boardScreen.liveLastMove = nextLastMove
                boardScreen.inCheck = msg.in_check || false
                boardScreen.liveInCheck = msg.in_check || false
            }
            if (followNewestMove) moveHistoryLoader.item.focusDisplayedMove()
            if (previous) boardScreen.refreshBoard(previous)
            boardScreen.liveClock = {
                whiteMs: msg.white_time_ms,
                blackMs: msg.black_time_ms,
                firstMoveMs: !awaitingFinal && msg.first_move_time_ms !== undefined ? msg.first_move_time_ms : null,
                correspondenceMs: awaitingFinal ? null : msg.correspondence_time_ms,
                paused: awaitingFinal || msg.main_clock_paused === true,
                receivedAt: msg.outcome || awaitingFinal ? 0 : SteadyClock.now()
            }
            boardScreen.clockPulse += 1
            boardScreen.initialClockMs = msg.initial_clock_ms !== undefined ? msg.initial_clock_ms : null
            boardScreen.noRealtimeClock = msg.initial_clock_ms === null
            // Without the backend's key, no real-time clock reads as
            // correspondence, as it did before the key was sent.
            boardScreen.gameSpeed = typeof msg.speed === "string" && msg.speed.length > 0 ? msg.speed
                : boardScreen.noRealtimeClock ? "correspondence" : ""
            boardScreen.chess960 = msg.variant === "chess960"
            var side = chessDisplay.verifiedSide(msg.your_color)
            boardScreen.yourColor = side || "white"
            boardScreen.yourColorUnverified = msg.your_color_unverified === true || !side
            boardScreen.drawOfferedByOpponent = msg.draw_offered_by_opponent || false
            boardScreen.takebackOfferedByOpponent = msg.takeback_offered_by_opponent || false
            // Our proposal gone, with the wait Lichess starts only after a
            // decline (lila TakebackState), is the opponent's no: an explicit
            // one, or their move (lila MovePlayer declines the mover's
            // opponent's proposal). Our own move leaves it standing. Unless we
            // withdrew it by a cancel, which starts that wait too. The wait
            // comes only while it runs, in whole milliseconds rounded down, so
            // 0 is one in its last millisecond.
            var takebackGone = !gameChanged && boardScreen.takebackOfferedByYou &&
                msg.takeback_offered_by_you !== true && msg.can_offer_takeback !== true &&
                typeof msg.takeback_available_in_ms === "number" && msg.takeback_available_in_ms >= 0
            var takebackDeclined = takebackGone && !boardScreen.takebackWithdrawnByYou
            if (takebackGone && boardScreen.takebackWithdrawnByYou && boardScreen.withdrawalOut() &&
                    !boardScreen.takebackWithdrawalAnswered)
                boardScreen.takebackGoneBeforeCancel = boardScreen.livePositionId
            if (msg.takeback_offered_by_you !== true) {
                boardScreen.takebackWithdrawnByYou = false
                boardScreen.takebackWithdrawalAnswered = false
            }
            boardScreen.drawOfferedByYou = msg.draw_offered_by_you || false
            boardScreen.takebackOfferedByYou = msg.takeback_offered_by_you || false
            boardScreen.canAbort = msg.can_abort || false
            boardScreen.resignUnavailable = msg.resign_unavailable === true
            boardScreen.canBerserk = msg.can_berserk || false
            boardScreen.pairedEvent = typeof msg.paired_event === "string" ? msg.paired_event : ""
            boardScreen.canOfferDraw = msg.can_offer_draw || false
            boardScreen.drawClaim = msg.draw_claim || ""
            boardScreen.canOfferTakeback = msg.can_offer_takeback || false
            takebackWait.stop()
            // The backend counts the wait in whole milliseconds, rounded down:
            // the last part of one comes as 0, a wait that is all but over.
            if (!boardScreen.canOfferTakeback && typeof msg.takeback_available_in_ms === "number" &&
                    msg.takeback_available_in_ms >= 0) {
                takebackWait.interval = Math.max(1, Math.min(msg.takeback_available_in_ms, 2147483647))
                takebackWait.start()
            }
            giveTimeWait.stop()
            boardScreen.canGiveTime = msg.can_give_time || false
            boardScreen.giveTimeResetsDays = typeof msg.give_time_resets_days === "number" &&
                msg.give_time_resets_days > 0 ? Math.floor(msg.give_time_resets_days) : 0
            if (!boardScreen.canGiveTime && boardScreen.giveTimeResetsDays > 0 &&
                    typeof msg.give_time_available_in_ms === "number" && msg.give_time_available_in_ms > 0) {
                boardScreen.startGiveTimeWait(msg.give_time_available_in_ms)
            }
            var yourPlayer = msg.your_player || {}
            var opponentPlayer = msg.opponent_player || {}
            boardScreen.yourName = yourPlayer.name || ""
            boardScreen.yourRating = yourPlayer.rating !== undefined ? yourPlayer.rating : null
            boardScreen.yourId = yourPlayer.id || ""
            boardScreen.yourTitle = yourPlayer.title || ""
            boardScreen.yourProvisional = yourPlayer.provisional || false
            boardScreen.opponentName = opponentPlayer.name || ""
            boardScreen.opponentRating = opponentPlayer.rating !== undefined ? opponentPlayer.rating : null
            boardScreen.opponentId = opponentPlayer.id || ""
            boardScreen.opponentTitle = opponentPlayer.title || ""
            boardScreen.opponentProvisional = opponentPlayer.provisional || false
            boardScreen.opponentAiLevel = typeof opponentPlayer.ai_level === "number" ? opponentPlayer.ai_level : 0
            boardScreen.gameDescriptionSource = {
                gameId: nextGameId,
                details: typeof msg.game_details === "string" ? msg.game_details : "",
                legacy: msg.game_description || ""
            }
            var keptNotice = boardScreen.boardNotice
            // Only a known side tells our move's board from the opponent's.
            if (keptNotice !== null && keptNotice.throughOwnMove === true && promptScopeChanged && !gameChanged &&
                    !boardScreen.yourColorUnverified && msg.turn !== side) {
                // Our premove's own board: the decline stays until theirs.
                boardScreen.boardNotice = Object.assign({}, keptNotice, {throughOwnMove: false})
            } else if (promptScopeChanged || (keptNotice !== null && !keptNotice.positionBound)) {
                boardScreen.boardNotice = null
            }
            // A draw offer or decline whose answer was lost went after all:
            // its failure no longer stands.
            if (boardScreen.boardNotice !== null && boardScreen.lostDrawWent(boardScreen.boardNotice.lostDraw))
                boardScreen.boardNotice = null
            // Lichess tells the proposer (lila Takebacker.no); the line stays
            // beside the live one until the position changes.
            if (takebackDeclined && !msg.outcome) {
                boardScreen.boardNotice = boardScreen.takebackDeclinedNotice(moveRequestGate.pending !== null &&
                    !moveRequestGate.matches(boardScreen.gameId, msg.resolved_move_request_id))
            }
            if (msg.outcome) {
                if (!repairsFinishedHistory) boardScreen.completeGame(msg.outcome.result, msg.outcome.reason)
                if (incomplete && terminalLineHash && msg.terminal_snapshot_available === true && boardScreen.backendSender) {
                    boardScreen.backendSender({type: "RequestBoardSnapshot", game_id: nextGameId})
                }
                return
            }
            if (incomplete && !boardScreen.skipHistorySnapshotRequest && nextGameId &&
                    Number.isInteger(msg.previous_position_id) && boardScreen.backendSender) {
                boardScreen.skipHistorySnapshotRequest = true
                boardScreen.backendSender({type: "RequestBoardSnapshot", game_id: nextGameId})
            }
            boardScreen.gameOver = false
            boardScreen.showGameOverDialog = false
            boardScreen.gameResult = ""
            boardScreen.gameReason = ""
            if (awaitingFinal) {
                boardScreen.waitForFinalPosition(nextGameId)
                return
            }
            boardScreen.finalPositionGameId = ""
            if (msg.pending_game_action && boardScreen.pendingActionRequest === null) {
                // A gift still posting has not reset the clock yet, so this
                // board still says what it restores.
                boardScreen.pendingActionRequest = msg.pending_game_action.action === "AddTime" &&
                        boardScreen.giveTimeResetsDays > 0
                    ? Object.assign({}, msg.pending_game_action, {resetsDays: boardScreen.giveTimeResetsDays})
                    : msg.pending_game_action
                // An offer or accept is watched for its board, as is one whose
                // intent is not told (no `accept`).
                if (msg.pending_game_action.action === "Takeback") {
                    if (msg.pending_game_action.accept !== false) {
                        boardScreen.watchTakeback(msg.fen, msg.pending_game_action.accept !== true)
                        // This board is past noteTakebackLanding: an offer of
                        // ours it shows is already the one to wait for.
                        if (msg.takeback_offered_by_you === true) boardScreen.takebackLanded = true
                    } else if (msg.takeback_offered_by_you === true) {
                        // A cancel (or a decline, which cancels ours first)
                        // withdraws our proposal: its board is no decline.
                        boardScreen.takebackWithdrawnByYou = true
                    }
                    // Over the opponent's offer, it can only be an answer to it.
                    if (msg.takeback_offered_by_opponent === true) boardScreen.watchAnsweredOffer(msg.fen)
                }
            }
            if (moveRequestGate.resolve(boardScreen.gameId, msg.resolved_move_request_id)) {
                var queued = boardScreen.pendingPremove
                if (!boardChanged && (boardScreen.previewFen.length > 0 || (queued && queued.previewFen &&
                        queued.previewRequestId === msg.resolved_move_request_id))) boardScreen.cancelPremove()
                boardScreen.rollbackMovePreview()
            }
            boardScreen.executePendingPremove(lineInViewBefore)
        } else if (msg.type === "PlayerStatuses") {
            if (msg.game_id !== boardScreen.gameId) return
            var players = msg.players || []
            for (var playerIndex = 0; playerIndex < players.length; playerIndex++) {
                boardScreen.applyPlayerStatus(players[playerIndex])
            }
        } else if (msg.type === "GameFinished") {
            if (msg.game_id === (boardScreen.requestedGameId || boardScreen.gameId)) {
                boardScreen.recordObservedFinish(msg.game_id, msg.rated, msg.aborted)
                if (msg.metadata_only !== true) boardScreen.waitForFinalPosition(msg.game_id)
                boardScreen.finishAfterStreamRefusal()
            }
        } else if (msg.type === "FinalPositionUnavailable") {
            if (msg.game_id !== (boardScreen.requestedGameId || boardScreen.gameId)) return
            if (msg.review_requires_initial_fen === true) boardScreen.reviewInitialFenGameId = msg.game_id
            var hadOutcome = boardScreen.gameId === msg.game_id && boardScreen.gameOver && boardScreen.gameResult
            if (msg.outcome && msg.outcome.result === "aborted") boardScreen.rememberAbort(msg.game_id)
            if (hadOutcome) {
                boardScreen.applyGameRating(msg.game_id, msg.rated)
                return
            }
            boardScreen.showOutcomeWithoutFinalPosition(msg)
        } else if (msg.type === "RatingDiff") {
            if (msg.game_id !== (boardScreen.requestedGameId || boardScreen.gameId)) return
            boardScreen.applyGameRating(msg.game_id, undefined, msg.rating_diff)
        } else if (msg.type === "GameActionCompleted" || msg.type === "GameActionFailed") {
            var pendingAction = boardScreen.pendingActionRequest
            if (msg.game_id !== boardScreen.gameId || boardScreen.awaitingBoard ||
                    boardScreen.gameOver || pendingAction === null ||
                    msg.request_id !== pendingAction.request_id || msg.action !== pendingAction.action) return
            var lineInView = boardScreen.chatLineInView()
            boardScreen.pendingActionRequest = null
            var toldLater = msg.action === "Takeback" &&
                boardScreen.settleTakebackRequest(msg, pendingAction, lineInView)
            var declinedFirst = msg.type === "GameActionFailed" && msg.action === "Takeback" &&
                msg.outcome_unknown !== true && boardScreen.takebackGoneBeforeCancel !== null &&
                boardScreen.takebackGoneBeforeCancel === boardScreen.livePositionId
            if (msg.action === "Takeback") boardScreen.takebackGoneBeforeCancel = null
            if (declinedFirst) {
                // A premove may have gone as the cancel settled.
                boardScreen.boardNotice = boardScreen.takebackDeclinedNotice(moveRequestGate.pending !== null)
            } else if (msg.type === "GameActionFailed") {
                // A wait says why where it is shown; a notice set since the
                // request went (a premove canceled as it came due) stays. A
                // lost takeback answer is told when its wait ends, if at all.
                // A lost draw answer that a board shows went is no failure.
                var lostDraw = msg.outcome_unknown === true ? boardScreen.lostDrawAction(pendingAction) : ""
                if (!(msg.retry_after_ms > 0) && !toldLater && !boardScreen.lostDrawWent(lostDraw))
                    boardScreen.boardNotice = {text: boardScreen.gameActionRefusalText(msg, pendingAction),
                                               positionBound: true, lostDraw: lostDraw}
            } else if (msg.action === "Berserk") {
                boardScreen.canBerserk = false
                boardScreen.boardNotice = {text: "Berserk activated", positionBound: true, confirmation: true}
            } else if (msg.action === "AddTime" && pendingAction.resetsDays > 0) {
                boardScreen.boardNotice = {text: "Opponent's clock reset to " +
                    (pendingAction.resetsDays === 1 ? "1 day" : pendingAction.resetsDays + " days"),
                    positionBound: true, confirmation: true}
            } else if (msg.action === "AddTime" && boardScreen.noRealtimeClock) {
                // Only correspondence offers a gift without a clock. A board
                // reopened on our turn no longer has the days, never seconds.
                boardScreen.boardNotice = {text: "Opponent's clock reset", positionBound: true, confirmation: true}
            } else if (msg.action === "AddTime" && typeof msg.seconds === "number") {
                boardScreen.boardNotice = {text: msg.seconds + " seconds added to opponent", positionBound: true,
                                           confirmation: true}
            }
        } else if (msg.type === "MovePreview") {
            if (msg.game_id !== boardScreen.gameId || boardScreen.liveFen.length === 0 ||
                    boardScreen.viewingHistory || !boardScreen.moveInputAvailable || boardScreen.streamError.length > 0) return
            if (typeof msg.request_id === "number" && !moveRequestGate.matches(msg.game_id, msg.request_id)) return
            var previousPreview = boardScreen.captureBoardAppearance()
            boardScreen.confirmationPreview = null
            boardScreen.previewFen = msg.fen
            boardScreen.fen = msg.fen
            boardScreen.turn = msg.turn
            boardScreen.previewClock = {
                whiteMs: msg.white_time_ms,
                blackMs: msg.black_time_ms,
                firstMoveMs: null,
                receivedAt: SteadyClock.now()
            }
            boardScreen.clockPulse += 1
            boardScreen.lastMove = msg.last_move || null
            boardScreen.inCheck = msg.in_check || false
            boardScreen.refreshBoard(previousPreview)
        } else if (msg.type === "MoveRejected") {
            if (boardScreen.gameOver || boardScreen.awaitingFinalPosition ||
                    (msg.game_id && msg.game_id !== boardScreen.gameId)) return
            if (typeof msg.request_id === "number" && !moveRequestGate.matches(msg.game_id, msg.request_id)) return
            var sentMove = moveRequestGate.pending
            boardScreen.rollbackMovePreview()
            // `held`: the backend refused it itself, so nothing reached Lichess.
            boardScreen.boardNotice = msg.retry_after_ms > 0 || msg.outcome_unknown === true ? null
                : {text: (msg.held === true ? "Move not sent: " : "Move rejected: ") + boardScreen.moveRefusalText(msg.reason),
                   positionBound: true}
            // It may have been played: moves wait for the board (lostMoveWatch),
            // unless a board already showed it, passing the turn.
            if (msg.outcome_unknown === true && boardScreen.liveTurn === boardScreen.yourColor)
                boardScreen.watchLostMove(sentMove ? sentMove.label || sentMove.from + "–" + sentMove.to : "", msg.reason)
            // A premove queued behind this move was planned on its preview.
            boardScreen.cancelPremove()
            moveRequestGate.clear()
        } else if (msg.type === "GameStreamReconnecting") {
            if (msg.game_id !== (boardScreen.requestedGameId || boardScreen.gameId) ||
                    (boardScreen.gameOver && boardScreen.gameId === msg.game_id)) return
            // The move POST and game stream are independent connections. Rolling
            // back here made a valid optimistic move snap back whenever only the
            // stream dropped; MoveRejected or the next BoardState are authoritative.
            // Alternatives were disabling optimistic moves during reconnects, or
            // waiting for every POST before moving a piece, both making slow links
            // directly visible in gameplay.
            boardScreen.streamReconnecting = true
            boardScreen.streamWaitReason = msg.retry_after_ms > 0 ? (msg.wait_reason || "rate_limited") : ""
            boardScreen.opponentDeparture = null
            if (msg.finish) {
                boardScreen.recordObservedFinish(msg.game_id, msg.finish.rated, msg.finish.aborted)
                boardScreen.waitForFinalPosition(msg.game_id)
            }
        } else if (msg.type === "GameStreamFailed") {
            if (msg.game_id !== (boardScreen.requestedGameId || boardScreen.gameId) ||
                    (boardScreen.gameOver && boardScreen.gameId === msg.game_id)) return
            boardScreen.stopExploring()
            boardScreen.rollbackMovePreview()
            moveRequestGate.clear()
            boardScreen.cancelPremove()
            boardScreen.clearMovePrompts()
            boardScreen.pendingActionRequest = null
            boardScreen.forgetTakebackRequest()
            boardScreen.forgetLostMove()
            boardScreen.boardNotice = null
            boardScreen.showGameActions = false
            boardScreen.streamReconnecting = false
            boardScreen.streamWaitReason = ""
            boardScreen.streamFailure = {gameId: msg.game_id, message: msg.message || "Could not load this game."}
            boardScreen.finishAfterStreamRefusal()
        } else if (msg.type === "AnalysisPosition" || msg.type === "AnalysisMove" || msg.type === "AnalysisFailed") {
            boardScreen.handleAnalysisReply(msg)
        } else if (msg.type === "ChatLine" || msg.type === "ChatSent" || msg.type === "ChatFailed") {
            gameChat.handleMessage(msg)
        } else if (msg.type === "OpponentGone") {
            if (msg.game_id !== boardScreen.gameId || !boardScreen.gameplayAvailable) return
            boardScreen.opponentDeparture = msg.gone
                ? {claim_win_in_seconds: msg.claim_win_in_seconds, draw_claimable: msg.draw_claimable !== false}
                : null
        } else if (msg.type === "GameMovesFailed") {
            boardScreen.reviewOpenError = msg.message || "Could not open this game for review."
            if (msg.review_supported === false) boardScreen.finishedReviewSupported = false
            if (msg.pgn_fallback === true) boardScreen.finishedPgnFallback = true
        } else if (msg.type === "ErrorMsg") {
            boardScreen.boardNotice = {text: msg.message, positionBound: false}
        }
    }
}

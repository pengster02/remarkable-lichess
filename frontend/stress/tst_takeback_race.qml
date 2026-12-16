import QtQuick 2.5
import QtTest 1.2
import "TakebackRaceLine.js" as Line
import "TakebackRaceSeed.js" as Seed

// Model-based race test, outside the suite (scripts/takeback-race.sh writes
// TakebackRaceSeed.js and runs it). The real app plays against a model of
// Lichess and of the backend's hold rules (game/session.rs), with random
// interleavings of:
// - your moves, premoves, and takeback offers and answers;
// - Lichess's answers: completed, refused or lost;
// - the opponent's moves and offers;
// - stream frames, stream drops and reconnects (frames keep their order,
//   but an answer can overtake them: the backend then drops a frame with
//   the moves before its predicted move, as session.rs does);
// - time.
// Waits are scaled down tenfold on both sides. A seed fails when:
// - the app sends a request the backend would refuse by a hold rule;
// - it answers an offer Lichess already took;
// - it sends a move while holding moves;
// - once everything is answered, the board is out of step or stuck;
// - it accepts a proposal our move had declined once the board showed it.
// Lichess follows lila: a move declines its mover's opponent's proposal in a
// frame of its own (MovePlayer, Takebacker.no), and an accept goes back to
// where the proposal named (Takebacker.acceptedPlies). An accept that
// crosses the opponent's withdrawal, or a lost move's frame later than the
// backend waits, proposes your own takeback (lila takebackYes): a protocol
// race, counted only.
TestCase {
    id: tc
    name: "TakebackRace"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var endpoint
    property var board
    property var appRoot
    property int seen: 0
    property real rng: 1
    readonly property int landing: 250
    readonly property int moveWait: 500
    readonly property int lineEnd: Line.moves.length
    readonly property real offerRate: Seed.offerRate
    readonly property int answerBoost: Seed.answerBoost

    property var lx: ({})
    property var bk: ({})
    property var net: []
    property var frames: []
    property var stats: ({})
    property var trace: []

    function rand() {
        rng = (rng * 16807) % 2147483647
        return (rng - 1) / 2147483646
    }
    function pick(n) { return Math.floor(rand() * n) }
    function chance(p) { return rand() < p }
    function bump(key) { stats[key] = (stats[key] || 0) + 1 }
    function log(s) {
        trace.push(s + " | lx p" + lx.p + (lx.ourOffer ? " ours" : "") + (lx.oppOffer ? " theirs" : "") +
                   " bk p" + bk.p + (bk.pendingMove ? " mv" + bk.pendingMove.rid : "") +
                   (bk.pendingAction ? " act" + bk.pendingAction.rid : "") + (bk.takebackSent ? " tbSent" : "") +
                   (bk.moveUnseen !== null ? " mvUnseen" : "") + (bk.connected ? "" : " down") +
                   " F " + board.liveFen.split(" ").slice(1, 2) + "@" + Line.fens.indexOf(board.liveFen) +
                   (board.ownMovesHeld ? " held" : "") + (board.moveSending ? " sending" : "") +
                   (board.takebackAwaitingBoard ? " awaiting" : "") +
                   (board.pendingPremove ? " premove" : ""))
        if (trace.length > 60) trace.shift()
    }
    function flag(what) {
        bump(what)
        tc.failures.push(what + "\n  " + trace.join("\n  "))
    }
    property var failures: []

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        appRoot = createTemporaryObject(component, this)
        endpoint = findChild(appRoot, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        appRoot.openGame("selected")
        board = findChild(appRoot, "screenLoader").item
        findChild(board, "takebackLandingWait").interval = landing
        findChild(board, "moveOutcomeWait").interval = moveWait
        board.premovesEnabled = true
        seen = endpoint.sentMessages.length
    }

    // --- the backend's board -------------------------------------------------
    function canOffer(s) { return s.p >= 1 && !s.ourOffer && !s.oppOffer }
    function boardMsg(extra) {
        var p = bk.p
        var m = {
            type: "BoardState", game_id: "selected", fen: Line.fens[p], your_color: "white",
            turn: p % 2 === 0 ? "white" : "black", white_time_ms: 600000, black_time_ms: 600000,
            speed: "blitz", position_id: bk.positionId,
            legal_moves: p % 2 === 0 && p < lineEnd ? [Line.moves[p]] : [],
            position_history: Line.fens.slice(0, p + 1),
            move_history: Line.moves.slice(0, p).map(function(m) { return m.san }),
            game_stream_connected: bk.connected,
            can_offer_takeback: canOffer(bk),
            takeback_offered_by_you: bk.ourOffer,
            takeback_offered_by_opponent: bk.oppOffer
        }
        if (lx.ai) m.opponent_player = {name: "Stockfish level 3", ai_level: 3}
        for (var k in extra) m[k] = extra[k]
        return m
    }
    // Fewer plies than at the ask, or our offer standing.
    function takebackShows(plies) { return bk.p < plies || bk.ourOffer }
    function takebackUnseen() {
        return bk.takebackSent !== null && (!bk.connected || Date.now() - bk.takebackSent.at < landing)
    }
    // One the board never shows ends with its wait (session.rs release_seen_takeback).
    function releaseSeenTakeback() {
        if (bk.takebackSent !== null && (takebackShows(bk.takebackSent.plies) || !takebackUnseen())) bk.takebackSent = null
    }

    // The app's requests, as the backend takes them.
    function processSent() {
        var sent = endpoint.sentMessages
        while (seen < sent.length) {
            var msg = sent[seen++]
            if (msg.type === "MakeMove") backendMove(msg)
            else if (msg.type === "TakebackAction") backendAction(msg)
        }
    }

    function backendMove(msg) {
        var uci = msg.from + msg.to
        function refuse(reason, cat) {
            log("move " + uci + " refused: " + reason)
            if (cat.indexOf("BAD") === 0) flag(cat)
            else bump(cat)
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: msg.request_id, reason: reason})
        }
        if (msg.expected_position_id !== undefined && msg.expected_position_id !== bk.positionId)
            return refuse("Board changed.", "BAD_staleMove")
        if (bk.p % 2 !== 0) return refuse("It is not your turn.", "BAD_notYourTurn")
        if (bk.pendingAction !== null && bk.pendingAction.asks)
            return refuse("Wait for the takeback to be sent.", "BAD_moveBesideTakeback")
        if (bk.moveUnseen !== null && (!bk.connected || Date.now() - bk.moveUnseen < moveWait))
            return refuse("Wait for the board to show whether your move was played.", "BAD_moveBeforeLostMoveShown")
        if (takebackUnseen()) return refuse("Wait for the takeback to reach the board.", "BAD_moveBeforeTakebackShown")
        if (bk.p >= lineEnd || uci !== Line.moves[bk.p].from + Line.moves[bk.p].to)
            return refuse("Illegal move", "BAD_illegal")
        if (bk.pendingMove !== null) return refuse("A move is already being submitted.", "BAD_twoMoves")
        bk.pendingMove = {rid: msg.request_id, fromPly: bk.p, uci: uci}
        bump("movesSent")
        log("move " + uci + " sent #" + msg.request_id)
        endpoint.reply({type: "MovePreview", game_id: "selected", request_id: msg.request_id,
                        fen: Line.fens[bk.p + 1], turn: "black", last_move: [msg.from, msg.to],
                        white_time_ms: 600000, black_time_ms: 600000})
        net.push({kind: "move", rid: msg.request_id, fromPly: bk.p, uci: uci, from: msg.from, to: msg.to})
    }

    function backendAction(msg) {
        var intent = msg.offer_intent
        function refuse(reason, cat) {
            log("takeback " + intent + " refused: " + reason)
            if (cat.indexOf("BAD") === 0) flag(cat)
            else bump(cat)
            endpoint.reply({type: "GameActionFailed", game_id: "selected", action: "Takeback",
                            request_id: msg.request_id, message: reason})
        }
        if (msg.expected_position_id !== undefined && msg.expected_position_id !== bk.positionId)
            return refuse("Board changed.", "BAD_staleAction")
        if (!bk.connected) return refuse("Waiting for the game to reconnect.", "BAD_actionWhileReconnecting")
        var matching = intent === "offer" ? canOffer(bk) : intent === "accept" ? bk.oppOffer
            : intent === "decline" ? bk.oppOffer && !bk.ourOffer : bk.ourOffer
        if (!matching) return refuse("Offer changed.", "BAD_offerChanged")
        var asks = intent === "offer" || intent === "accept"
        if (asks && bk.pendingMove !== null) return refuse("Wait for your move to be sent.", "BAD_takebackBesideMove")
        if (asks && bk.moveUnseen !== null && (!bk.connected || Date.now() - bk.moveUnseen < moveWait))
            return refuse("Wait for the board to show whether your move was played.", "BAD_takebackBeforeLostMoveShown")
        if (bk.pendingAction !== null) return refuse("A board action is already in progress.", "BAD_twoActions")
        bk.pendingAction = {rid: msg.request_id, intent: intent, asks: asks, askedAt: bk.p}
        bk.tbSeen = false
        if (intent === "accept" || intent === "decline") {
            if (bk.answeredSeqs.indexOf(bk.oppSeq) >= 0) {
                log("a second answer to offer #" + bk.oppSeq + ", which Lichess already took")
                flag("BAD_answeredTwice")
            }
        }
        bump("takeback_" + intent)
        log("takeback " + intent + " sent #" + msg.request_id)
        net.push({kind: "action", rid: msg.request_id, intent: intent, asks: asks, askedAt: bk.p, seq: bk.oppSeq})
    }

    // --- Lichess -------------------------------------------------------------
    function emitFrame() {
        if (lx.streamUp) frames.push({p: lx.p, ourOffer: lx.ourOffer, oppOffer: lx.oppOffer, oppSeq: lx.oppSeq})
    }
    function rewindLichess(plies) {
        lx.p = Math.max(0, lx.p - plies)
        lx.ourOffer = false
        lx.oppOffer = false
        emitFrame()
    }
    // lila Takebacker.acceptedPlies: back to where the proposal named, one
    // ply if its proposer had just moved, two if it was their turn, however
    // many moves came since.
    function acceptAtLichess(accepter) {
        var at = accepter === "white" ? lx.oppAt : lx.ourAt
        var proposedPlies = (at % 2 === 0) === (accepter === "white") ? 1 : 2
        rewindLichess(Math.min(Math.max(lx.p - at + proposedPlies, 1), lx.p))
    }
    // lila MovePlayer: the move's frame keeps both flags, then the mover's
    // opponent's proposal is declined in a frame of its own (Takebacker.no
    // publishes it); the mover's own stands.
    function lichessPlays() {
        var ours = lx.p % 2 === 0
        lx.p += 1
        emitFrame()
        if (ours && lx.oppOffer) {
            lx.oppOffer = false
            lx.declinedSeq = lx.oppSeq
            lx.declinedAt = lx.p
            emitFrame()
        } else if (!ours && lx.ourOffer) {
            lx.ourOffer = false
            emitFrame()
        }
    }
    function lichessAction(a) {
        if (a.intent === "offer" || a.intent === "accept") {
            // lila takebackYes: accepts theirs, rewinds against Stockfish
            // (one ply on its turn, two on yours), else proposes ours.
            if (lx.oppOffer) acceptAtLichess("white")
            else if (lx.ai && lx.p >= 1) rewindLichess(lx.p % 2 === 0 ? 2 : 1)
            else if (canOffer(lx)) {
                if (a.intent === "accept") {
                    log("accept reached Lichess with no offer standing")
                    // Our move declined it, and the backend had shown that move.
                    if (a.seq === lx.declinedSeq && a.askedAt >= lx.declinedAt) flag("BAD_acceptOfferOurMoveDeclined")
                    else bump("race_acceptCrossedWithdrawal")
                }
                lx.ourOffer = true
                lx.ourAt = lx.p
                emitFrame()
            }
        } else if (lx.ourOffer) {
            // lila takebackNo withdraws ours first, else declines theirs.
            lx.ourOffer = false
            emitFrame()
        } else if (lx.oppOffer) {
            lx.oppOffer = false
            emitFrame()
        }
    }

    // A request reaches Lichess; its answer travels back later.
    function resolveAtLichess(i) {
        var a = net.splice(i, 1)[0]
        if (a.kind === "move") {
            var lost = chance(0.15)
            var legal = lx.p === a.fromPly && lx.p % 2 === 0
            var played = legal && (!lost || chance(0.5))
            if (played) lichessPlays()
            log("Lichess " + (played ? "plays" : "refuses") + " move #" + a.rid + (lost ? " (answer lost)" : ""))
            net.push({kind: "moveAnswer", rid: a.rid, fromPly: a.fromPly, from: a.from, to: a.to,
                      ok: played && !lost, lost: lost})
        } else if (a.kind === "action") {
            var fate = rand()
            var unknown = fate >= 0.85
            var applied = fate < 0.75 || (unknown && chance(0.5))
            if (applied) lichessAction(a)
            log("Lichess " + (applied ? "takes" : "refuses") + " takeback " + a.intent + " #" + a.rid +
                (unknown ? " (answer lost)" : ""))
            net.push({kind: "actionAnswer", rid: a.rid, intent: a.intent, asks: a.asks, askedAt: a.askedAt,
                      ok: fate < 0.75, unknown: unknown, seq: a.seq})
        } else if (a.kind === "moveAnswer") {
            backendMoveAnswer(a)
        } else if (a.kind === "actionAnswer") {
            backendActionAnswer(a)
        }
    }

    function backendMoveAnswer(a) {
        if (bk.pendingMove === null || bk.pendingMove.rid !== a.rid) return
        bk.pendingMove = null
        if (a.ok) {
            log("backend: move #" + a.rid + " submitted")
            endpoint.reply({type: "MoveSubmitted", game_id: "selected", from: a.from, to: a.to, promotion: null})
            if (bk.p === a.fromPly) {
                // Frames with the moves before ours are dropped until a
                // frame comes (prior_moves_before_prediction).
                bk.priorP = bk.p
                bk.p += 1
                // The prediction keeps the flags (session.rs apply_accepted_move):
                // ours stands through our move, theirs lapses until Lichess's
                // decline frame (lapsed_takeback_offer).
                bk.oppLapsedAt = bk.oppRaw ? bk.p : -1
                bk.oppOffer = false
                bk.positionId += 1
                releaseSeenTakeback()
                bk.moveUnseen = null
                endpoint.reply(boardMsg({resolved_move_request_id: a.rid}))
            }
        } else if (a.lost) {
            bk.moveUnseen = Date.now()
            log("backend: move #" + a.rid + " answer lost")
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: a.rid,
                            reason: "Lichess didn't answer in time. Try again.", outcome_unknown: true})
        } else {
            log("backend: move #" + a.rid + " refused by Lichess")
            endpoint.reply({type: "MoveRejected", game_id: "selected", request_id: a.rid, reason: "Not your turn, or game already over"})
        }
    }

    function backendActionAnswer(a) {
        if (bk.pendingAction === null || bk.pendingAction.rid !== a.rid) return
        bk.pendingAction = null
        // A board since the ask that showed the takeback counts: the
        // opponent's next move can clear it before the answer lands.
        if ((a.ok || a.unknown) && a.asks) {
            if (bk.tbSeen) bump("seenBeforeAnswer")
            else bk.takebackSent = {plies: a.askedAt, at: Date.now()}
            releaseSeenTakeback()
        }
        log("backend: takeback " + a.intent + " #" + a.rid + (a.ok ? " completed" : a.unknown ? " lost" : " failed"))
        if (a.ok && (a.intent === "accept" || a.intent === "decline")) bk.answeredSeqs.push(a.seq)
        if (a.ok) endpoint.reply({type: "GameActionCompleted", game_id: "selected", action: "Takeback", request_id: a.rid})
        else {
            var failure = {type: "GameActionFailed", game_id: "selected", action: "Takeback", request_id: a.rid,
                           message: a.unknown ? "Lichess didn't answer in time. Try again." : "Offer changed."}
            if (a.unknown) failure.outcome_unknown = true
            endpoint.reply(failure)
        }
    }

    function applyAtBackend(f, snapshot) {
        if (!snapshot && bk.priorP >= 0 && f.p === bk.priorP) {
            log("backend: frame p" + f.p + " held back by the prediction")
            bump("heldBack")
            return
        }
        var afterPrediction = !snapshot && bk.priorP >= 0
        bk.priorP = -1
        // The backend renews position_id when the moves change, not the offers.
        var changed = f.p !== bk.p
        var resolved = undefined
        // Any change of moves settles the move, a takeback's rewind included (session.rs update_state).
        if (bk.pendingMove !== null && changed) {
            resolved = bk.pendingMove.rid
            bk.pendingMove = null
            // The move's own answer, still on its way, is dropped.
        }
        // A move of ours declines the opponent's proposal, which its frame
        // still shows (session.rs lapsed_takeback_offer); a snapshot is a new
        // session's, with none.
        if (snapshot) bk.oppLapsedAt = -1
        else if (changed) bk.oppLapsedAt = f.p > bk.p && f.p % 2 === 1 && bk.oppRaw && f.oppOffer ? f.p : -1
        // Our predicted move's own frame lapses theirs too when the frame
        // that first showed it was held back (session.rs update_state).
        else if (afterPrediction && f.p % 2 === 1 && f.oppOffer) {
            if (bk.oppLapsedAt !== f.p) bump("lapsedAfterHeldBack")
            bk.oppLapsedAt = f.p
        }
        if (!f.oppOffer) bk.oppLapsedAt = -1
        bk.p = f.p
        bk.ourOffer = f.ourOffer
        bk.oppRaw = f.oppOffer
        bk.oppOffer = f.oppOffer && bk.oppLapsedAt !== f.p
        if (bk.pendingAction !== null && bk.pendingAction.asks && takebackShows(bk.pendingAction.askedAt))
            bk.tbSeen = true
        bk.oppSeq = f.oppSeq
        if (changed) bk.positionId += 1
        if (snapshot) bk.connected = true
        releaseSeenTakeback()
        bk.moveUnseen = null
        var extra = {from_game_stream: true}
        if (resolved !== undefined) extra.resolved_move_request_id = resolved
        endpoint.reply(boardMsg(extra))
    }

    function deliverFrame() {
        var f = frames.shift()
        log("frame p" + f.p + (f.ourOffer ? " ours" : "") + (f.oppOffer ? " theirs" : ""))
        applyAtBackend(f, false)
    }

    function dropStream() {
        lx.streamUp = false
        frames = []
        bk.connected = false
        log("stream drops")
        endpoint.reply({type: "GameStreamReconnecting", game_id: "selected"})
    }

    function reconnect() {
        lx.streamUp = true
        frames = []
        log("stream reconnects")
        applyAtBackend({p: lx.p, ourOffer: lx.ourOffer, oppOffer: lx.oppOffer, oppSeq: lx.oppSeq}, true)
    }

    function opponentActs() {
        if (lx.p % 2 === 1 && lx.p < lineEnd) {
            log("opponent moves")
            lichessPlays()
            return true
        }
        if (lx.ai) return false
        var r = rand()
        if (r < tc.offerRate && !lx.oppOffer && !lx.ourOffer && lx.p >= 2) {
            lx.oppOffer = true
            lx.oppAt = lx.p
            lx.oppSeq += 1
            log("opponent offers #" + lx.oppSeq)
            emitFrame()
            return true
        }
        if (r < tc.offerRate + 0.15 && lx.oppOffer) { lx.oppOffer = false; log("opponent cancels"); emitFrame(); return true }
        if (r < tc.offerRate + 0.45 && lx.ourOffer) { log("opponent accepts"); acceptAtLichess("black"); return true }
        if (lx.ourOffer) { lx.ourOffer = false; log("opponent declines"); emitFrame(); return true }
        return false
    }

    // --- you -----------------------------------------------------------------
    function livePly() { return Line.fens.indexOf(board.liveFen) }

    function tapMove(premove) {
        var p = livePly()
        if (p < 0) return
        var ply = premove ? p + 1 : p
        if ((p % 2 === 0) === premove || ply >= lineEnd) return
        var held = board.ownMovesHeld && !premove
        var before = seen
        var count = endpoint.sentMessages.length
        // A piece picked earlier stays picked through the opponent's move
        // (as on Lichess): the next tap plays it.
        if (board.selectedSquare !== Line.moves[ply].from) board.onSquareTapped(Line.moves[ply].from)
        board.onSquareTapped(Line.moves[ply].to)
        var sentNow = endpoint.sentMessages.slice(count).filter(function(m) { return m.type === "MakeMove" }).length
        log((premove ? "you premove " : "you move ") + Line.moves[ply].san + (sentNow ? " → sent" : " → not sent"))
        if (held && sentNow > 0) flag("BAD_sentWhileHeld")
    }

    function button(name) {
        board.showGameActions = true
        var b = findChild(board, name)
        var usable = b !== null && b.visible && b.enabled
        board.showGameActions = false
        return usable
    }

    function tapTakeback(intent) {
        var name = {offer: "offerTakebackButton", accept: "acceptTakebackButton",
                    decline: "declineTakebackButton", cancel: "cancelTakebackButton"}[intent]
        if (!button(name)) return
        log("you tap " + intent + " takeback")
        board.requestOfferAction("Takeback", intent)
    }

    function step() {
        var r = pick(100)
        if (r < 14) tapMove(false)
        else if (r < 19) tapMove(true)
        else if (r < 26) tapTakeback("offer")
        else if (r < 31 + tc.answerBoost) tapTakeback("accept")
        else if (r < 33 + 2 * tc.answerBoost) tapTakeback("decline")
        else if (r < 36 + 2 * tc.answerBoost) tapTakeback("cancel")
        else if (r < 56) { if (net.length) resolveAtLichess(chance(0.6) ? 0 : pick(net.length)) }
        else if (r < 70) { if (frames.length) deliverFrame() }
        else if (r < 80) opponentActs()
        else if (r < 82) { if (bk.connected) dropStream() }
        else if (r < 87) { if (!bk.connected) reconnect() }
        else { var ms = pick(landing * 1.6); wait(ms); log("time passes " + ms + " ms") }
        processSent()
    }

    function settle() {
        for (var round = 0; round < 6; round++) {
            for (var i = 0; i < 400; i++) {
                if (!bk.connected) reconnect()
                else if (frames.length) deliverFrame()
                else if (net.length) resolveAtLichess(0)
                else if (lx.p % 2 === 1 && lx.p < lineEnd) opponentActs()
                else break
                processSent()
            }
            wait(moveWait + 150)
            processSent()
        }
    }

    function check(seed) {
        var p = lx.p
        if (net.length || frames.length) flag("UNSETTLED")
        if (board.liveFen !== Line.fens[p]) { log("board out of step: shows ply " + livePly()); flag("STUCK_outOfStep") }
        if (board.ownMovesHeld) { log("own moves still held"); flag("STUCK_held") }
        if (board.topStatusText().indexOf("Waiting for") >= 0) { log("status: " + board.topStatusText()); flag("STUCK_status") }
        if (lx.oppOffer && !button("acceptTakebackButton")) { log("accept unavailable"); flag("STUCK_accept") }
        if (canOffer(lx) && !button("offerTakebackButton")) { log("offer unavailable"); flag("STUCK_offer") }
        if (lx.ourOffer && !button("cancelTakebackButton")) { log("cancel unavailable"); flag("STUCK_cancel") }
        if (p % 2 === 0 && p < lineEnd) {
            var count = stats.movesSent || 0
            board.boardNotice = null
            tapMove(false)
            processSent()
            if ((stats.movesSent || 0) !== count + 1) {
                log("your move does not go: selected '" + board.selectedSquare + "' input " + board.moveInputAvailable +
                    " confirm " + JSON.stringify(board.pendingMoveConfirmation) +
                    " premove " + JSON.stringify(board.pendingPremove) + " legal " + JSON.stringify(board.legalMoves) +
                    " notice " + JSON.stringify(board.boardNotice) + " status " + board.topStatusText())
                flag("STUCK_noMove")
            }
        }
    }

    function test_races_data() {
        var rows = []
        // Every fourth seed plays Stockfish, which takes a move back at once.
        for (var s = Seed.firstSeed; s <= Seed.lastSeed; s++) rows.push({tag: "seed " + s, seed: s, ai: s % 4 === 0})
        return rows
    }

    function test_races(row) {
        failOnWarning(/TypeError|ReferenceError|Binding loop/)
        rng = row.seed * 7919 + 13
        lx = {p: 0, ourOffer: false, oppOffer: false, ai: row.ai, streamUp: true, oppSeq: 0,
              ourAt: -1, oppAt: -1, declinedSeq: -1, declinedAt: -1}
        bk = {p: 0, ourOffer: false, oppOffer: false, oppRaw: false, oppLapsedAt: -1, priorP: -1, connected: true, positionId: 1,
             pendingMove: null, pendingAction: null, takebackSent: null, moveUnseen: null, tbSeen: false, oppSeq: 0, answeredSeqs: []}
        net = []
        frames = []
        stats = {}
        trace = []
        failures = []
        endpoint.reply(boardMsg({from_game_stream: true}))
        for (var i = 0; i < Seed.steps; i++) step()
        settle()
        check(row.seed)
        var keys = Object.keys(stats).sort()
        console.log("seed " + row.seed + (row.ai ? " ai" : "") + " " +
                    keys.map(function(k) { return k + "=" + stats[k] }).join(" "))
        if (failures.length) console.log("FAILURES seed " + row.seed + ":\n" + failures.slice(0, 2).join("\n"))
        compare(failures.length, 0, failures.length ? failures[0].split("\n")[0] : "")
    }
}

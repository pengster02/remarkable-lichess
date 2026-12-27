import QtQuick 2.5
import net.asivery.AppLoad 1.0
import "VariationTree.js" as VariationTree
import "SeekMemory.js" as SeekMemory
import "SteadyClock.js" as SteadyClock

Rectangle {
    id: root
    property bool qrSignInAvailable: true
    anchors.fill: parent
    // Dark backgrounds on e-ink are a real ghosting/refresh-cost tradeoff, not a free
    // win like on an OLED phone screen (see docs/remarkable-appload-platform-notes.md).
    // Deliberately using a dark warm gray rather than pure black/white for both ends
    // of the palette, everywhere in this app, to keep the pigment shift smaller.
    color: theme.background

    Theme { id: theme; darkMode: root.darkMode }
    ChessDisplay { id: chessDisplay }

    property bool hasToken: false
    // Explicitly models startup so LoginScreen never flashes while a saved token
    // is being verified. Alternatives: a timer-delayed login, or a blank Loader.
    property string authenticationState: "checking"
    property string username: ""
    // The account's ratings by speed ([{speed, rating, provisional}]) for New
    // game. Home asks for them, but a reply can land after Home is gone, so
    // the root keeps the newest. Only the newest read that asks for ratings
    // (a full RequestHome or a RequestHomeRatings) may set them, as on Home:
    // an older reply would replace newer ratings.
    property var speedRatings: []
    property int speedRatingsRequestId: 0
    property bool speedRatingsReadOpen: false
    // The account's ongoing games ([{game_id, is_my_turn, board_supported}])
    // in Home's order, for the live board's Next game. Kept the same way:
    // only the newest games read Home sends (RequestHome) may set them.
    // Finishes drop a row, and the board's own snapshots keep its turn current.
    property var accountOngoingGames: []
    // Games whose start this session has seen. The account stream replays
    // every ongoing game's start when it reconnects; only a start not seen
    // before can be the join of a seek posted since.
    property var accountStartsSeen: []
    // Chat presets Lichess took, per account and game, for this app session.
    // Every visit to a game is a new board (Next game, Back then Resume), and
    // each preset goes once per game: a revisited board shows it sent, not
    // ready again. The message router records every ChatSent here; the
    // backend refuses a second post either way and keeps each account's log
    // through sign-outs and switches (backend/src/chat.rs), so this keeps
    // each account's too: back on an account, its presets still show sent.
    readonly property QtObject chatMemory: QtObject {
        // Lichess user ID (the lower-cased username) -> game ID -> presets.
        property var sent: ({})
        readonly property string account: root.username.toLowerCase()
        function sentIn(gameId) {
            var games = sent[account] || {}
            return (games[gameId] || []).slice()
        }
        function remember(gameId, preset) {
            var games = sent[account] || {}
            var known = games[gameId] || []
            if (known.indexOf(preset) !== -1) return
            var nextGames = Object.assign({}, games)
            nextGames[gameId] = known.concat([preset])
            var next = Object.assign({}, sent)
            next[account] = nextGames
            sent = next
        }
    }
    property int accountGamesRequestId: 0
    property bool accountGamesReadOpen: false
    // A read lands after it was sent, so what happened in between is newer:
    // Lichess's playing list lags behind finishes (Home keeps its own
    // finished IDs for the same reason), and a turn seen on a board or an
    // account event after the request outranks the read's is_my_turn.
    // Turns are kept per game as {myTurn, request}: the games request that
    // was newest when the turn was seen. A fresh read outranks a turn seen
    // before it was requested; a cached list, an older read, never does.
    property var accountFinishedGameIds: []
    property var accountTurnsSinceRead: ({})
    // The newest games read the backend answered, even one a newer read had
    // replaced here: it records the list it answers before sending it, so
    // any cache it sends after that is at least as new as that read.
    property int accountGamesCachedThrough: 0
    property bool settingsReceived: false
    property int pendingSettingsSaveId: 0
    property bool settingsSavesScoped: false
    property int legacySettingsReplies: 0
    property string settingsSaveError: ""
    // Counts refused saves, so Settings shows each one's switch even when two
    // refusals read the same.
    property int settingsSaveRefusals: 0
    property bool darkMode: false
    // Persisted server-side (see backend/src/settings.rs) -- pushed into any
    // loaded screen that declares it, same pattern as darkMode below. When a
    // promotion becomes a queen without the picker: "never", "premove" (the
    // default) or "always" -- lichess's autoQueen preference. settings.rs
    // migrates the old on/off switch.
    property string autoQueen: "premove"
    // When a move waits for Confirm: "never", "correspondence" (days per
    // move, the default), "correspondence_unlimited" (no real-time clock) or
    // "always" -- lichess's submitMove preference. settings.rs migrates the
    // old on/off switch.
    property string confirmMoves: "correspondence"
    property bool minimalHighlights: false
    // On by default, as lichess's premove preference is.
    property bool premovesEnabled: true
    property bool liveClockEnabled: true
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property bool showCoordinates: true
    property bool showCapturedPieces: true
    property bool highlightLastMove: true
    property bool confirmResign: false
    // Set from GameMoves right before navigating to GameReviewScreen -- same
    // hand-off pattern as darkMode/autoQueen above, since a freshly
    // Loader-created screen has no other way to receive this reply's payload.
    property var reviewMoves: []
    property var reviewFens: []
    // The History visit Review's Back returns to, for onLoaded to hand over:
    // set just before GameReviewScreen loads and cleared just after, so no
    // later visit reads it. Functions in setSource's property map outlive the
    // screen on newer Qt (6.8.3, 6.9.3 and 6.12.1; not 6.4.2), with all their
    // scope: made in the GameMoves handler, each opening kept that reply's
    // moves and positions and the History screen, about 40 KB, without end.
    // Assigned once loaded, they go with the screen.
    property var reviewReturnVisit: null
    property bool reviewInitialInCheck: false
    // Aligned with reviewMoves (not reviewFens), and each may be shorter than
    // it or empty entirely -- Lichess only has clock data for timed games and
    // only has analysis for a game that's actually been through its computer
    // review (see protocol.rs's GameMoves comment).
    property var reviewClockMs: []
    property var reviewAnalysis: []
    // The tapped HistoryGameSummary itself (opponent/result/rated/speed/
    // opening/date) -- GameMoves only carries moves/fens, so this is the only
    // way GameReviewScreen's header gets to show who was played and how it
    // ended, not just a bare, contextless board.
    property var reviewGame: null
    property int reviewRequestId: 0
    // Keep bounded session drafts. Waiting on Back can trap the user, and a
    // second disk store would need its own recovery.
    property var reviewVariationDrafts: ({})
    readonly property var recoverableVariationGames: {
        var byGame = new Map()
        Object.values(reviewVariationDrafts).forEach(function(draft) {
            if (!draft.variations.positions.length || (draft.requestId !== null && !draft.error)) return
            var previous = byGame.get(draft.gameId)
            if (!previous || draft.revision > previous.revision) byGame.set(draft.gameId, draft)
        })
        return Array.from(byGame.values()).sort(function(a, b) { return b.revision - a.revision })
    }
    readonly property var recoverableVariationDraft: recoverableVariationGames[0] || null
    // Derive this from the scoped request. A timer can outlive cancellation,
    // and a shared Review flag would label ordinary archive opens as recovery.
    readonly property bool openingVariationDraft: pendingReview !== null && pendingReview.recoveringDraft
    readonly property bool canReopenVariationDraft: hasToken && recoverableVariationGames.length > 0 &&
        !gameExportCooldown.running && pendingReview === null && !screenKeepsPlayer
    // A real-time board that is still playable hides Back; reopening a draft
    // would leave it just the same, so the draft waits until it can.
    readonly property bool screenKeepsPlayer: !!screenLoader.item && screenLoader.item.canNavigateHome === false
    onScreenKeepsPlayerChanged: if (screenKeepsPlayer) variationRecoveryDialog.visible = false
    // Screen timers reset on navigation. A single shared deadline would pause unrelated features.
    RequestCooldown {
        id: cloudCooldown
        // A position-local error would disappear on navigation. The delay
        // alone cannot distinguish rate limiting from temporary unavailability.
        property string message: ""

        function record(reply) {
            if (extend(reply.retry_after_ms)) message = reply.message || ""
        }
    }
    // A per-screen wait can be bypassed by changing sign-in methods. Sharing
    // the ratings timer would also transfer its automatic retry to sign-in.
    RequestCooldown {
        id: signInCooldown
        objectName: "signInCooldown"
        // The reason must survive a method switch. Local errors are cleared on
        // switch, and deriving a reason from the delay would mislabel maintenance.
        property string message: ""
    }
    RequestCooldown {
        id: historyCooldown
        property string message: ""

        function record(reply) {
            if (extend(reply.retry_after_ms)) message = reply.message || ""
        }
    }
    RequestCooldown {
        id: openingCooldown
        // An individual lookup loses the notice on database changes. The
        // retry delay alone cannot distinguish maintenance from rate limiting.
        property string message: ""

        function record(reply) {
            if (extend(reply.retry_after_ms)) message = reply.message || ""
        }
    }
    // An outage holds every game-creation route, as does a wait whose
    // route is not known.
    RequestCooldown {
        id: matchCreationCooldown
        property bool unavailable: false
    }
    // Lichess rate-limits the routes per address in two groups: seeks and
    // computer games share setupPost, challenges and open links
    // challenge.create.ip. A limit holds only its group, as the backend does.
    RequestCooldown {
        id: seeksAndComputerCooldown
        objectName: "seeksAndComputerCooldown"
    }
    RequestCooldown {
        id: challengesAndLinksCooldown
        objectName: "challengesAndLinksCooldown"
    }
    // The group of each open-link and computer-game request in flight: their
    // failures are both MatchCreationFailed.
    property var creationRoutesByRequest: ({})
    // Lichess also limits challenges to a player per account: a rate-limited
    // challenge holds only challenges, for the account that met it ("" until
    // a sign-in names it), kept through a sign-out as the backend keeps it.
    RequestCooldown {
        id: challengeCreationCooldown
        objectName: "challengeCreationCooldown"
        property string account: ""

        function record(retryAfterMs) {
            if (extend(retryAfterMs)) account = root.hasToken ? root.username.toLowerCase() : ""
        }
    }
    RequestCooldown {
        id: challengeActionCooldown
        property bool unavailable: false

        function record(msg) {
            if (extend(msg.retry_after_ms)) unavailable = msg.wait_reason === "unavailable"
        }
    }
    RequestCooldown {
        id: challengeDetailsCooldown
        objectName: "challengeDetailsCooldown"
        // Unlike a response wait, a details wait is Lichess's unavailability
        // unless it says it is limiting the reads.
        property bool limited: false

        function record(delay, reason) {
            if (extend(delay)) limited = reason === "rate_limited"
        }
    }
    RequestCooldown {
        id: challengeListCooldown
        // Home can be rebuilt during a wait. Screen state loses the reason, and
        // deriving it from the delay would mislabel maintenance as rate limiting.
        property string message: ""
    }
    RequestCooldown {
        id: moveSubmissionCooldown
        objectName: "moveSubmissionCooldown"
        property bool unavailable: false

        function record(msg) {
            if (extend(msg.retry_after_ms)) unavailable = msg.wait_reason === "unavailable"
        }
    }
    RequestCooldown {
        id: gameActionCooldown
        objectName: "gameActionCooldown"
        property bool unavailable: false

        function record(msg) {
            if (extend(msg.retry_after_ms)) unavailable = msg.wait_reason === "unavailable"
        }
    }
    // The backend holds the account's chat for the wait a 429 (or a 503
    // naming one) asks for; a ChatFailed names it, whichever game it was in.
    RequestCooldown {
        id: chatCooldown
        objectName: "chatCooldown"
        property bool unavailable: false

        function record(msg) {
            if (extend(msg.retry_after_ms)) unavailable = msg.wait_reason === "unavailable"
        }
    }
    // The chat and game-action waits are each account's own, as the backend
    // keeps them (Lichess limits each user): another account signs in to
    // neither, and one back again, through a sign-out too, finds its own
    // with the time it had left, less the time since as the clock shows it.
    // A clock set back meanwhile leaves that time unknown, and the wait is
    // dropped rather than kept too long: the backend still holds it, and its
    // refusal names the time left. The backend sends neither again at a
    // sign-in, so a reloaded screen learns an account's own wait from its
    // next refusal. On a reload it replays the action wait before any
    // sign-in, signed in or not: one replayed to a screen that has named no
    // account is the account that signs in, unless a sign-in is asked for
    // first, as the account that met it is gone. The move wait stays, as the
    // backend keeps that one for the tablet.
    property string gameWaitsAccount: ""
    property var accountGameWaits: ({})

    function followGameWaits(account) {
        if (root.gameWaitsAccount === account) return
        // Waits met before any account was named are the first account's.
        if (root.gameWaitsAccount !== "") {
            // A copy: a key deleted from an object a property holds can
            // crash Qt 6.4 to 6.9's garbage collector (round 237).
            var kept = Object.assign({}, root.accountGameWaits)
            var waits = [chatCooldown, gameActionCooldown]
            kept[root.gameWaitsAccount] = waits.map(function(wait) {
                var now = wait.wallClock()
                // The time it has left as far as the clock can tell; its
                // deadline can read late on a clock set back since it was read.
                var left = wait.running ? wait.knownLeft(now) : 0
                return left > 0 ? {left: left, savedAt: now, unavailable: wait.unavailable} : null
            })
            var restored = kept[account] || []
            delete kept[account]
            root.accountGameWaits = kept
            waits.forEach(function(wait, index) {
                var held = restored[index]
                var now = wait.wallClock()
                var away = held ? now - held.savedAt : -1
                var left = away >= 0 ? held.left - away : 0
                // Written at once, so a wait that goes on is never seen ending.
                wait.retryAt = left > 0 ? now + left : 0
                wait.unavailable = left > 0 && held.unavailable === true
            })
        }
        root.gameWaitsAccount = account
    }

    // A sign-in asked for before this screen named any account: the waits
    // the backend replayed are an account's that is gone, not the next one's.
    function dropUnownedGameWaits() {
        if (root.gameWaitsAccount !== "") return
        ;[chatCooldown, gameActionCooldown].forEach(function(wait) {
            wait.retryAt = 0
            wait.unavailable = false
        })
    }
    // One timer covers both formats across navigation. Per-dialog timers miss
    // other entry points, while disabling all lookups would block the archive list.
    RequestCooldown { id: gameExportCooldown; objectName: "gameExportCooldown" }
    property alias cloudEvaluationRetryAt: cloudCooldown.retryAt
    property alias historyRetryAt: historyCooldown.retryAt
    property alias openingExplorerRetryAt: openingCooldown.retryAt
    property alias gameExportRetryAt: gameExportCooldown.retryAt
    property alias matchCreationRetryAt: matchCreationCooldown.retryAt
    property alias challengeActionRetryAt: challengeActionCooldown.retryAt
    property alias challengeListRetryAt: challengeListCooldown.retryAt

    // A shared sequence survives screen changes. Per-screen counters can repeat
    // IDs after navigation, and timestamps can collide across rapid requests.
    property int requestSequence: 0
    // A correspondence seek post the app's last run sent, heard before
    // sign-in, which clears what New game remembers: {requestId, days}.
    property var stagedSeekPosting: null
    property var pendingReview: null
    // Board-local feedback cannot cancel the backend request on navigation.
    // A game ID alone could reuse an archive from a superseded request.
    property var reviewRetryCandidate: null

    // Keep the last report across screens. The sign-in probe and authenticated
    // Home replies describe different phases of the connection.
    property bool connectivityKnown: false
    // The open board's stream dropped with nothing to explain it: until a
    // stream frame or a connectivity report, only those say Lichess is back.
    property bool gameStreamDown: false
    property bool online: false
    property var wifiConnected: null
    property string connectionMessage: ""
    // Bind replies to the selected board even while it loads. Trusting the next
    // snapshot or waiting to set the ID until the first frame both allow a stale board.
    property string selectedGameId: ""
    onSelectedGameIdChanged: {
        if (pgnExport.visible && pgnExport.gameId !== selectedGameId) pgnExport.reset()
        // An accepted rematch's one retry is for its board alone.
        if (selectedGameId !== root.acceptedRematchId) root.acceptedRematchId = ""
        root.settleBoardRematchOffers()
        var review = root.pendingReview || root.reviewRetryCandidate
        if (selectedGameId && review && review.gameId !== selectedGameId)
            root.cancelPendingReview()
    }
    // An explicit starting position still leaves the final move line unverified.
    // Leaving immediately loses Board proof, while retaining every Board keeps unrelated reads alive.
    property string reviewBoardGameId: ""
    // Keep resolved IDs across navigation until a newer list omits them. Waiting
    // for the list keeps old rows visible, while removing a row only on its page
    // lets an in-flight list restore it.
    property var resolvedChallengeIds: []
    property bool challengeRetryPending: false
    property bool challengesLoading: false
    // Lichess refused the account's last challenge read for want of
    // challenge:read, so Home lists no challenges it sent: New game then
    // points at lichess.org. Only a read clears it, not a replayed list.
    property bool challengeListUnreadable: false
    // A remounted Home still needs the pending response. Page-local state permits
    // another POST, while always opening on acceptance can replace a later screen.
    property var pendingInvitation: null
    // A refused accept or decline that came back while Home was closed.
    property string invitationFailure: ""
    // The challenge it was for: Home drops the failure once a list leaves
    // that challenge out, as Lichess may have carried the answer out.
    property string invitationFailureId: ""
    // The opponent's Rematch after a finished game, from the invitation
    // list (rematch_of names that game): its board offers to accept it.
    property var rematchOffers: []
    // Those Lichess listed last; rematchOffers adds the one being accepted.
    property var listedRematchOffers: []
    // A rematch accepted on its board, until its stream is retried once
    // after the game's start (see retryRefusedStream), its stream answers,
    // or another game is selected.
    property string acceptedRematchId: ""

    function connectivityLabel(compact) {
        if (!root.connectivityKnown) return "Connecting…"
        if (root.online) return "Online"
        if (root.wifiConnected === false) return compact ? "Wi-Fi disconnected" : "Offline — Wi-Fi disconnected"
        return compact ? "Lichess unreachable" : "Offline — Lichess unreachable"
    }

    // Bundles "remember which row was tapped" with "actually ask the backend
    // for its moves" into one call, mirroring setAutoQueenPromotion's own
    // local-state-plus-backend-send pattern -- GameHistoryScreen has no other
    // way to reach root's reviewGame property directly.
    function selectGameForReview(game) {
        root.openGameReview(game.game_id, game)
    }

    function rememberVariationDraft(lineHash, draft, fens) {
        if (!root.hasToken || !draft.gameId) return
        var key = draft.gameId + ":" + lineHash
        var drafts = Object.assign({}, root.reviewVariationDrafts)
        // An empty draft with no save to answer has nothing left to keep.
        if (draft.requestId === null && !draft.variations.positions.length) delete drafts[key]
        else drafts[key] = draft
        // The review took in the game's other drafts that fit its archive, so
        // its own draft stands for those positions now: a line deleted or
        // saved there must not come back from an earlier replay's draft.
        if (fens) Object.keys(drafts).forEach(function(candidate) {
            var other = drafts[candidate]
            if (candidate === key || other.gameId !== draft.gameId) return
            var kept = other.variations.positions.filter(function(entry) { return fens[entry.ply] !== entry.fen })
            if (kept.length === other.variations.positions.length) return
            if (kept.length) drafts[candidate] = Object.assign({}, other, {variations: {positions: kept}})
            else delete drafts[candidate]
        })
        root.reviewVariationDrafts = drafts
    }

    function variationRecoveryFor(gameId, fens) {
        var recovered = {positions: []}
        var saved = {positions: []}
        var error = ""
        var hasOtherPositions = false
        var drafts = Object.values(root.reviewVariationDrafts).filter(function(draft) {
            return draft.gameId === gameId
        }).sort(function(a, b) { return b.revision - a.revision })

        drafts.forEach(function(draft) {
            var matching = fens ? VariationTree.forArchive(draft.variations, fens) : {positions: []}
            if (matching.positions.length < draft.variations.positions.length) hasOtherPositions = true
            if (!matching.positions.length) return
            recovered = VariationTree.mergeSaved(recovered, matching)
            if (draft.saved) saved = VariationTree.mergeSaved(saved, VariationTree.forArchive(draft.saved, fens))
            error = error || draft.error
        })
        return {variations: recovered, saved: saved, error: error, hasOtherPositions: hasOtherPositions}
    }

    function handleVariationSaveReply(msg) {
        var drafts = root.reviewVariationDrafts
        var key = Object.keys(drafts).find(function(candidate) {
            var draft = drafts[candidate]
            return draft.requestId !== null && draft.reviewId === msg.review_id && draft.requestId === msg.request_id
        })
        if (key === undefined) return
        var updated = Object.assign({}, drafts)
        var saved = drafts[key]
        if (msg.type === "ReviewVariationsSaved") {
            delete updated[key]
            Object.keys(updated).forEach(function(candidate) {
                var draft = updated[candidate]
                if (draft.gameId !== saved.gameId) return
                var remaining = VariationTree.unsavedPositions(draft.variations, saved.submitted)
                if (!remaining.positions.length) delete updated[candidate]
                else if (remaining.positions.length < draft.variations.positions.length)
                    updated[candidate] = Object.assign({}, draft, {variations: remaining})
            })
        } else {
            updated[key] = Object.assign({}, saved, {error: msg.message || "Could not save variations."})
        }
        root.reviewVariationDrafts = updated
    }

    function reopenVariationDraft(gameId) {
        if (!root.canReopenVariationDraft) return
        var draft = root.recoverableVariationGames.find(function(candidate) { return candidate.gameId === gameId })
        if (!draft) return
        variationRecoveryDialog.visible = false
        var view = screenLoader.item
        if (view && view.reviewableGameId === draft.gameId && view.openFinishedGame) {
            view.openFinishedGame(draft)
            return
        }
        if (!view || !view.captureHistoryVisit) {
            screenLoader.source = "GameHistoryScreen.qml"
            view = screenLoader.item
        }
        var game = view.games.find(function(row) { return row.game_id === draft.gameId })
        view.errorMessage = ""
        root.openGameReview(draft.gameId, game || draft.game || null, false, draft)
    }

    function openGameReview(gameId, game, awaitingBoardOutcome, draft) {
        // Recheck an existing draft by exact ID. Trusting History can hide a
        // valid replay, and removing its guard would recheck every PGN-only row.
        var recoveringDraft = !!draft && draft.gameId === gameId
        if (!recoveringDraft && game && game.review_supported === false) return
        if (root.pendingReview && root.pendingReview.gameId === gameId) return
        var requiresInitialFen = [game, recoveringDraft ? draft.game : null].some(function(summary) {
            return summary && summary.game_id === gameId &&
                (summary.variant === "fromPosition" || summary.review_requires_initial_fen === true)
        })
        var boardOrigin = root.selectedGameId === gameId
        var boardGame = boardOrigin && game && game.game_id === gameId ? game : null
        var expectedInitialFen = boardGame ? boardGame.review_initial_fen : null
        var expectedLineHash = boardGame ? boardGame.review_terminal_line_hash : null
        var candidate = root.reviewRetryCandidate
        var retryFromRequestId = root.hasToken && boardOrigin && expectedInitialFen && expectedLineHash &&
            candidate && candidate.gameId === gameId ? candidate.id : undefined
        if (gameExportCooldown.running && !(retryFromRequestId !== undefined && candidate.archiveRetained)) return
        root.requestGameReview({gameId: gameId, game: game || null,
                                boardOrigin: boardOrigin, requiresInitialFen: requiresInitialFen || retryFromRequestId !== undefined,
                                expectedInitialFen: expectedInitialFen, expectedLineHash: expectedLineHash,
                                awaitingBoardOutcome: awaitingBoardOutcome === true, recoveringDraft: recoveringDraft}, retryFromRequestId)
    }

    function requestGameReview(request, retryFromRequestId) {
        var id = root.nextRequestId()
        var completeProof = !!(request.expectedInitialFen && request.expectedLineHash)
        root.reviewRetryCandidate = null
        root.pendingReview = Object.assign({}, request, {id: id, sentTerminalProof: completeProof})
        var message = {type: "RequestGameMoves", game_id: request.gameId, request_id: id}
        if (request.requiresInitialFen) message.requires_initial_fen = true
        if (request.expectedInitialFen) message.expected_initial_fen = request.expectedInitialFen
        if (request.expectedLineHash) message.expected_line_hash = request.expectedLineHash
        if (retryFromRequestId !== undefined) {
            message.retry_from_request_id = retryFromRequestId
            if (gameExportCooldown.running) message.local_archive_only = true
        }
        root.sendToBackend(message)
    }

    function reviewReplayError(evidence, inferred, initialFen, lineHash) {
        if (evidence.requiresInitialFen && inferred)
            return "Lichess's export is missing this game's starting position. Try again or export its PGN."
        if (evidence.expectedInitialFen && evidence.expectedInitialFen !== initialFen)
            return "Lichess's export starts from a different position than this game. Try again or export its PGN."
        if (evidence.expectedLineHash && evidence.expectedLineHash !== lineHash)
            return "Lichess's export has different moves than this game. Try again or export its PGN."
        return ""
    }

    function showReviewReplayError(gameId, message, recoveringDraft, pgnFallback) {
        screenLoader.item.handleMessage({type: "GameMovesFailed", game_id: gameId, pgn_fallback: pgnFallback !== false,
                                         message: message, draft_recovery: recoveringDraft === true})
    }

    function applyBoardReviewEvidence(msg) {
        if (!msg.game_id) return false
        var review = screenLoader.item
        var boardReview = review && review.boardOrigin && review.pgnGameId === msg.game_id
        var history = null
        if (boardReview && root.reviewBoardGameId === msg.game_id && msg.type === "BoardState") {
            history = chessDisplay.boardHistoryAfter(review.boardHistory, msg)
            review.boardHistory = history
        }
        var requiresInitialFen = msg.review_requires_initial_fen === true
        var initialFen = chessDisplay.boardInitialFen(msg)
        var terminalLineHash = chessDisplay.terminalBoardLineHash(msg)
        if (!requiresInitialFen && !initialFen && !terminalLineHash) return false
        var request = root.pendingReview
        if (request && request.boardOrigin && request.gameId === msg.game_id) {
            if (requiresInitialFen) request.requiresInitialFen = true
            if (initialFen) request.expectedInitialFen = initialFen
            if (terminalLineHash) request.expectedLineHash = terminalLineHash
        }
        if (!boardReview) return false
        var evidence = {requiresInitialFen: requiresInitialFen, expectedInitialFen: initialFen,
                        expectedLineHash: terminalLineHash}
        var message = root.reviewReplayError(evidence, review.initialFenInferred, review.fens[0], review.archiveLineHash)
        if (!message) return false

        var priorGame = review.game
        var fullHistory = chessDisplay.hasFullBoardHistory(msg)
        var omittedHistoryStart = chessDisplay.omittedBoardHistoryStart(msg)
        var finalPosition = msg.type === "BoardState" && !!msg.outcome && typeof msg.fen === "string" && !!msg.fen
        var restoredInitialFen = (history && history.position_history[0]) || (fullHistory && initialFen) || omittedHistoryStart ||
            (priorGame && priorGame.review_initial_fen) || ""
        var frozenSnapshot = msg.type === "BoardState" && !msg.outcome &&
            msg.awaiting_final_position === true && (fullHistory || (!!omittedHistoryStart && !!msg.fen))
        var retainedRetry = requiresInitialFen && review.initialFenInferred && review.archiveRetained &&
            review.reviewRequestId > 0 && restoredInitialFen && (terminalLineHash || frozenSnapshot)
            ? {id: review.reviewRequestId, gameId: msg.game_id, archiveRetained: true} : null
        var boardState = msg
        if (finalPosition && !fullHistory) {
            boardState = Object.assign({}, msg, history || {
                position_history: null, move_history: null, capture_history: null, initial_in_check: null
            }, {appended_move: null, appended_capture: null})
        } else if (msg.type === "BoardState" && !frozenSnapshot && !finalPosition) {
            boardState = Object.assign({}, msg, {type: "FinalPositionUnavailable",
                your_color: msg.your_color_unverified === true ? null : msg.your_color,
                opponent: msg.opponent_player})
        }
        if (review.game && review.game.rated === false)
            boardState = Object.assign({}, boardState, {rated: false})
        if (review.game && review.game.result === "aborted")
            boardState = Object.assign({}, boardState, {outcome: {result: "aborted", reason: "Aborted"}})
        // Restore from the packet in hand. Refetching can repeat a refusal, while
        // showing the disputed replay risks saving a wrong line.
        review.closeReviewSession(!!retainedRetry)
        root.clearReviewReplay()
        var needsTerminalHistory = finalPosition && !fullHistory && !history &&
            !!terminalLineHash && msg.terminal_snapshot_available === true
        if (((frozenSnapshot && !boardState.outcome) || needsTerminalHistory) && root.reviewBoardGameId === msg.game_id)
            root.reviewBoardGameId = ""
        screenLoader.source = "BoardScreen.qml"
        root.selectedGameId = msg.game_id
        screenLoader.item.handleMessage(boardState)
        if (frozenSnapshot) screenLoader.item.recordObservedFinish(msg.game_id, boardState.rated, false)
        screenLoader.item.reviewInitialFen = restoredInitialFen
        screenLoader.item.reviewTerminalLineHash = terminalLineHash || ""
        root.reviewRetryCandidate = retainedRetry
        root.showReviewReplayError(msg.game_id, message)
        return true
    }

    function reviewArchiveFields(gameId, game, msg) {
        var exactGame = msg.game_id === gameId
        var outcome = exactGame ? msg.archive_outcome : null
        var side = exactGame ? chessDisplay.verifiedSide(msg.your_color) : null
        var prior = game && game.game_id === gameId ? game : null
        var archiveRated = exactGame && typeof msg.archive_rated === "boolean" ? msg.archive_rated : null
        var rated = archiveRated !== null ? archiveRated : (prior ? prior.rated : null)
        var knownAbort = prior && prior.result === "aborted"
        var archiveFields = exactGame ? chessDisplay.archiveDetailsFields(msg.archive_details) : null
        if (archiveFields || outcome || side || knownAbort || rated === false || archiveRated !== null ||
                (game && typeof msg.rating_diff === "number")) {
            archiveFields = archiveFields || {}
            if (side) {
                archiveFields.your_color = side
                if (prior && (prior.your_color === "white" || prior.your_color === "black") &&
                        prior.your_color !== side) {
                    // These fields were taken from the seats in the earlier summary.
                    Object.assign(archiveFields, {opponent_name: null, opponent_rating: null, opponent_provisional: null,
                        your_analysis: null, opponent_analysis: null, rating_diff: null})
                    if (prior.result === "win" || prior.result === "loss") archiveFields.result = "unknown"
                }
                if (prior && (prior.result === "white" || prior.result === "black"))
                    archiveFields.result = prior.result === side ? "win" : "loss"
                var opponent = msg.archive_opponent
                if (opponent) {
                    var priorName = archiveFields.opponent_name !== undefined ? archiveFields.opponent_name :
                        (prior ? prior.opponent_name : null)
                    if (typeof opponent.name === "string" && opponent.name.trim() &&
                            (opponent.name_is_fallback !== true || typeof priorName !== "string" || !priorName.trim())) {
                        archiveFields.opponent_name = opponent.name
                    }
                    if (typeof opponent.rating === "number") {
                        archiveFields.opponent_rating = opponent.rating
                        // The export marks a provisional rating; without the mark it is established.
                        archiveFields.opponent_provisional = opponent.provisional === true
                    }
                }
                var analysis = chessDisplay.mergePlayerAnalysis(
                    prior && prior.your_color === side ? prior.your_analysis : null, msg.archive_analysis)
                if (analysis) archiveFields.your_analysis = analysis
                var opponentAnalysis = chessDisplay.mergePlayerAnalysis(
                    prior && prior.your_color === side ? prior.opponent_analysis : null, msg.opponent_analysis)
                if (opponentAnalysis) archiveFields.opponent_analysis = opponentAnalysis
            }
            if (outcome && !knownAbort) {
                var result = outcome.result
                var verifiedResult = typeof result === "string" && result.length > 0
                var resultChanged = false
                if (verifiedResult) {
                    var priorSide = prior ? prior.your_color : null
                    if ((result === "white" || result === "black") &&
                            (priorSide === "white" || priorSide === "black") &&
                            (outcome.unidentified_sides === priorSide || outcome.unidentified_sides === "both")) {
                        result = result === priorSide ? "win" : "loss"
                    }
                    resultChanged = prior !== null && result !== (archiveFields.result || prior.result)
                    archiveFields.result = result
                }
                // A partial reply keeps the prior draw. A legacy reason without
                // compatibility evidence cannot replace its verified explanation.
                var reasonApplies = verifiedResult || !prior || prior.result !== "draw" || outcome.draw_compatible === true
                var priorHasReason = prior && typeof prior.termination === "string" && prior.termination.trim().length > 0
                if (reasonApplies && typeof outcome.termination === "string" && outcome.termination.trim().length > 0 &&
                        (outcome.termination_unspecified !== true || !priorHasReason || resultChanged)) {
                    archiveFields.termination = outcome.termination
                } else if (resultChanged) {
                    // The previous reason belonged to an outcome the export just replaced.
                    archiveFields.termination = ""
                }
            }
            if (archiveRated !== null) archiveFields.rated = archiveRated
            if (rated === false || knownAbort || archiveFields.result === "aborted") archiveFields.rating_diff = null
            else if (typeof msg.rating_diff === "number") archiveFields.rating_diff = msg.rating_diff
            else if (archiveRated === true && prior && prior.rated === false) archiveFields.rating_diff = null
        }
        return archiveFields
    }

    function returnToGameHistory(visit) {
        root.clearReviewReplay()
        if (root.hasToken) screenLoader.setSource("GameHistoryScreen.qml", visit || {})
    }

    function applyFinishToReview(msg) {
        var aborted = msg.aborted === true || (msg.outcome && msg.outcome.result === "aborted")
        if (msg.rated !== false && !aborted) return
        var fields = {game_id: msg.game_id, rating_diff: null}
        if (msg.rated === false) fields.rated = false
        if (aborted) {
            fields.result = "aborted"
            fields.termination = "Aborted"
        }
        // Review releases the Board stream. Scope in-flight replies to the replay ID
        // because the selection is now empty and the screen may have changed again.
        var pending = root.pendingReview
        if (pending && pending.gameId === msg.game_id)
            pending.game = Object.assign({}, pending.game || {}, fields)
        var review = screenLoader.item
        if (review && review.hasOwnProperty("pgnGameId") && review.pgnGameId === msg.game_id) {
            review.game = Object.assign({}, review.game || {}, fields)
            root.reviewGame = review.game
        }
    }

    function updatePendingBoardReview(board, gameId) {
        var pending = root.pendingReview
        if (!pending || !pending.awaitingBoardOutcome || pending.gameId !== gameId ||
                !board || board.gameId !== gameId || !board.gameOver || !board.gameResult) return
        pending.game = board.finishedReviewGame()
        pending.awaitingBoardOutcome = board.finalPositionUnavailable
    }

    function updateOpenReviewFromBoard(msg) {
        var review = screenLoader.item
        if (!review || !review.hasOwnProperty("pendingBoardOutcome") || review.pgnGameId !== msg.game_id) return
        var pending = review.pendingBoardOutcome
        var outcome = msg.outcome
        if (!pending || !outcome || typeof outcome.result !== "string" || !outcome.result ||
                (review.game && review.game.result === "aborted")) return

        var fullBoard = msg.type === "BoardState"
        if (!fullBoard && pending.game.result) return
        var perspective = msg.your_color
        var side = msg.your_color_unverified === true ? null : chessDisplay.verifiedSide(perspective)
        var prior = Object.assign({}, pending.game, {
            result: chessDisplay.resultForSide(outcome.result, side),
            termination: outcome.reason || "",
            your_color: side,
            rated: typeof msg.rated === "boolean" ? msg.rated : pending.game.rated,
            rating_diff: typeof outcome.rating_diff === "number" ? outcome.rating_diff : pending.game.rating_diff
        })
        var opponent = side ? msg.opponent_player || msg.opponent : null
        if (opponent || fullBoard || !side) {
            prior.opponent_name = side ? (opponent && opponent.name || "") : null
            prior.opponent_rating = opponent && typeof opponent.rating === "number" ? opponent.rating : null
            prior.opponent_provisional = !!opponent && typeof opponent.rating === "number" && opponent.provisional === true
        }
        // The archive can settle a different result. Reusing the merge preserves
        // its priority, while keeping the current rating avoids replaying a stale delta.
        var game = Object.assign({}, prior, root.reviewArchiveFields(msg.game_id, prior, pending.archive))
        if (review.game && review.game.rated === false) game.rated = false
        if (game.rated === false || game.result === "aborted") game.rating_diff = null
        else if (review.game && typeof review.game.rating_diff === "number") game.rating_diff = review.game.rating_diff
        review.game = game
        root.reviewGame = game
        review.pendingBoardOutcome = fullBoard ? null : {game: prior, archive: pending.archive}
    }

    function openPgnExport(gameId, saveNow) {
        if (!root.hasToken || !gameId) return
        // A late Review can change the page under the PGN dialog. Hiding the
        // dialog loses the new selection, and disabling Export makes it wait.
        root.cancelPendingReview()
        pgnExport.openFor(gameId, saveNow)
    }

    function nextRequestId() {
        root.requestSequence += 1
        return root.requestSequence
    }

    // A correspondence seek the app's last run sent is still being posted
    // after a reload. It counts as New game's own: it holds New game back,
    // and its answer reaches Home. Ids start over with the app, so later
    // ones skip past it.
    function recordReplayedSeekPosting(msg) {
        if (typeof msg.request_id !== "number" || !(msg.request_id > 0)) return
        root.requestSequence = Math.max(root.requestSequence, msg.request_id)
        if (root.hasToken) SeekMemory.rememberPostingSeek(msg.request_id, msg.days)
        else root.stagedSeekPosting = {requestId: msg.request_id, days: msg.days}
    }

    // What each answer to a challenge sends, and the reply that confirms it.
    // Withdraw takes back a challenge the account sent (Home's sent list).
    readonly property var challengeActionRequests: ({
        accept: {send: "AcceptChallenge", reply: "ChallengeAccepted"},
        decline: {send: "DeclineChallenge", reply: "ChallengeDeclined"},
        withdraw: {send: "CancelChallenge", reply: "ChallengeCancelled"}
    })

    // Whether it sent the reply.
    function respondToChallenge(action, challengeId) {
        var kind = root.challengeActionRequests[action]
        if (!kind || !root.hasToken || root.pendingInvitation || challengeActionCooldown.running || !challengeId) return false
        var requestId = root.nextRequestId()
        root.pendingInvitation = {action: action, challengeId: challengeId,
                                  requestId: requestId, openOnSuccess: true}
        root.sendToBackend({type: kind.send, id: challengeId, request_id: requestId})
        return true
    }

    function handleChallengeResponse(msg) {
        var request = root.pendingInvitation
        var accepted = msg.type === "ChallengeAccepted"
        var succeeded = msg.type !== "ChallengeActionFailed"
        var id = accepted ? msg.game_id : msg.challenge_id
        // An invitation Lichess no longer has goes now, as an answered one
        // does: no later read brings it back.
        var resolved = succeeded || (msg.type === "ChallengeActionFailed" && msg.gone === true)
        if (!root.hasToken || !request || request.challengeId !== id ||
                request.requestId !== msg.request_id ||
                (succeeded && msg.type !== root.challengeActionRequests[request.action].reply)) return

        root.pendingInvitation = null
        if (resolved && root.resolvedChallengeIds.indexOf(id) === -1) {
            root.resolvedChallengeIds = root.resolvedChallengeIds.concat([id])
        }
        if (resolved) homeReadState.forgetChallenge(id)
        // An invitation a read left out during a failed answer was never
        // answered: Home reads its list again for a while, whatever shows now.
        if (homeReadState.leftWhileAnsweringId === id) {
            homeReadState.leftWhileAnsweringId = ""
            if (!resolved) homeReadState.lingerChallengeSweep()
        }
        // The answer ends the hold on its offer: what Lichess listed last
        // stands, less one that is now resolved.
        root.listedRematchOffers = root.listedRematchOffers.filter(function(offer) { return !resolved || offer.id !== id })
        root.rematchOffers = root.listedRematchOffers
        var home = screenLoader.item
        // A rematch accepted on its board opens there, afresh, so the old
        // result card goes with it; a refusal shows on that board. The
        // board is still the screen that asked: a screen change clears
        // openOnSuccess.
        if (request.openOnSuccess && home && home.hasOwnProperty("rematchOffers")) {
            if (accepted) {
                // After the open: the old board's going clears the selection.
                root.openGame(id, true)
                root.acceptedRematchId = id
            } else if (msg.type === "ChallengeActionFailed") {
                // A wait's "Try again in Ns" would stand still on the board,
                // so it names the cause, and goes when the wait ends.
                var waits = msg.retry_after_ms > 0 || msg.details_retry_after_ms > 0
                home.showRematchRefusal(waits && root.challengeReplyWait() ? root.challengeReplyWait() : msg.message,
                                        waits, id)
            }
            return
        }
        if (!home || !home.acceptsHomeReply) {
            // Home names a refusal when it opens again; a wait shows itself.
            if (msg.type === "ChallengeActionFailed" && !(msg.retry_after_ms > 0) && !(msg.details_retry_after_ms > 0)) {
                root.invitationFailure = msg.message || "Lichess could not complete that action."
                root.invitationFailureId = msg.gone === true ? "" : id
            }
            return
        }
        home.handleMessage(msg)
        if (accepted) {
            if (request.openOnSuccess) root.openGame(id)
            else home.queueGamesRefresh()
        }
    }

    function cancelPendingReview() {
        var request = root.pendingReview || root.reviewRetryCandidate
        root.pendingReview = null
        root.reviewRetryCandidate = null
        if (request) root.sendToBackend({type: "CancelGameReview", request_id: request.id})
    }

    function applyConnectivity(msg) {
        root.connectivityKnown = true
        root.gameStreamDown = false
        root.online = msg.online || false
        root.wifiConnected = msg.wifi_connected !== undefined ? msg.wifi_connected : null
        root.connectionMessage = msg.message || ""
        if (screenLoader.item && screenLoader.item.handleMessage) {
            screenLoader.item.handleMessage(msg)
        }
    }

    // `fresh` (the live board's Next game) closes the open board first, as
    // Back to Home and Resume would: its game is left and the next one
    // starts on a new board instead of switching in place.
    function openGame(gameId, fresh) {
        if (!root.hasToken || !gameId) return
        if (fresh === true) screenLoader.source = ""
        screenLoader.source = "BoardScreen.qml"
        root.selectedGameId = gameId
        root.forgetAwayEventPairing(gameId)
        root.sendToBackend({type: "ResumeGame", game_id: gameId})
    }

    function releaseReviewBoard(gameId) {
        if (!gameId || root.reviewBoardGameId !== gameId) return
        root.reviewBoardGameId = ""
        var review = screenLoader.item
        if (review && review.pgnGameId === gameId) review.boardHistory = null
        root.sendToBackend({type: "LeaveGame", game_id: gameId})
    }

    function clearReviewReplay() {
        root.reviewGame = null
        root.reviewRequestId = 0
        root.reviewMoves = []
        root.reviewFens = []
        root.reviewInitialInCheck = false
        root.reviewClockMs = []
        root.reviewAnalysis = []
    }

    // Home's ratings reads all leave through sendToBackend, so they are
    // noted there: a reply that lands after Home is gone is still scoped.
    function trackSpeedRatingsRequest(message) {
        if (message.type !== "RequestHomeRatings" && (message.type !== "RequestHome" || message.games_only)) return
        root.speedRatingsRequestId = message.request_id || 0
        root.speedRatingsReadOpen = true
        homeReadState.ratingsReadDue = false
    }

    // A cache replay only stands in while its read is open, as on Home.
    function applySpeedRatings(msg) {
        if (!root.hasToken || root.speedRatingsRequestId <= 0 || msg.request_id !== root.speedRatingsRequestId) return
        if (msg.type === "HomeRatingsCached" && !root.speedRatingsReadOpen) return
        if (msg.type === "HomeRatings") root.speedRatingsReadOpen = false
        root.speedRatings = msg.ratings || []
    }

    // A rated finish changes that speed's rating, and New game can open from
    // the result card without passing Home. Home notes and makes the read
    // itself; elsewhere it is noted here, once per game.
    function refreshRatingsAfterGame(msg) {
        var rated = msg.type === "RatingDiff" ? Number.isInteger(msg.rating_diff)
            : msg.rated === true && msg.aborted !== true
        var shown = screenLoader.item
        if (!root.hasToken || !rated || (shown && shown.readState === homeReadState) ||
                !homeReadState.rememberRatingGame(msg.game_id)) return
        homeReadState.ratingsReadDue = true
        root.readDueRatings()
    }

    // A noted ratings read stays due until one leaves. Home makes it on its
    // own; Home left first, another screen makes it as it opens. During a
    // ratings wait that read would only be refused, so it waits for the end.
    function readDueRatings() {
        var shown = screenLoader.item
        if (!root.hasToken || !homeReadState.ratingsReadDue || homeReadState.ratingsHold.running ||
                (shown && shown.readState === homeReadState)) return
        root.sendToBackend({type: "RequestHomeRatings", request_id: root.nextRequestId()})
    }

    function forgetSpeedRatings() {
        root.speedRatings = []
        root.speedRatingsRequestId = 0
        root.speedRatingsReadOpen = false
    }

    // A games-only read for the account list alone, due until a games read
    // answers. Not during a saved games wait: that read would only be
    // refused, so it is made once the wait is over.
    function rereadAccountGames() {
        if (!root.hasToken) return
        homeReadState.boardRereadDue = true
        if (homeReadState.gamesHold.running) return
        root.sendToBackend({type: "RequestHome", request_id: root.nextRequestId(), games_only: true})
    }

    // Lichess's account stream says nothing of an opponent's move in another
    // game, so a correspondence board reads the list again once the player's
    // move goes through, for Next game: at most once a minute, the last move
    // in a minute read when it ends if a board still shows the list.
    function rereadAccountGamesAfterMove() {
        if (accountRereadSpacing.running) {
            accountRereadSpacing.queued = true
            return
        }
        root.rereadAccountGames()
        accountRereadSpacing.start()
    }

    Timer {
        id: accountRereadSpacing
        objectName: "accountRereadSpacing"
        property bool queued: false
        interval: 60000
        onTriggered: {
            if (!queued) return
            queued = false
            var board = screenLoader.item
            if (board && board.hasOwnProperty("accountOngoingGames")) root.rereadAccountGamesAfterMove()
        }
    }

    function trackAccountGamesRequest(message) {
        if (message.type !== "RequestHome") return
        root.accountGamesRequestId = message.request_id || 0
        root.accountGamesReadOpen = true
    }

    // `fresh`: rows from the read just answered, which only turns seen since
    // it was requested outrank. A cached list is outranked by turns seen
    // since the newest read the backend answered was requested: it may hold
    // that read's list, and a turn seen before it is older than that.
    function accountGameRows(games, fresh) {
        return (games || []).filter(function(game) {
            return root.accountFinishedGameIds.indexOf(game.game_id) === -1
        }).map(function(game) {
            var seen = root.accountTurnsSinceRead[game.game_id]
            var applies = seen !== undefined && (fresh ? seen.request === root.accountGamesRequestId
                                                       : seen.request >= root.accountGamesCachedThrough)
            return {game_id: game.game_id, is_my_turn: applies ? seen.myTurn : game.is_my_turn === true,
                    board_supported: game.board_supported}
        })
    }

    // A cached list is the backend's last games read: turns seen on a board
    // or in an account event since that read was requested outrank it, as
    // for the account list, so Home does not offer a move already made. A
    // game seen to move on since, by its turn changing (even back again) or
    // by a newer position, also loses the row's time left and takes the
    // newest position seen.
    function cachedGamesWithTurns(cached) {
        if (!cached || !Array.isArray(cached.games)) return cached
        return Object.assign({}, cached, {games: root.gamesWithTurns(cached.games, false)})
    }

    // A games read's rows with the turns seen since outranking them, by the
    // account list's rule (accountGameRows): for a cached list as above, and
    // for the read just answered (`fresh`), turns seen while it was out, so
    // the list a Home opened next starts from keeps a turn a board showed
    // meanwhile and its position, not the read's older snapshot.
    function gamesWithTurns(games, fresh) {
        var since = fresh ? root.accountGamesRequestId : root.accountGamesCachedThrough
        return (games || []).map(function(game) {
            var seen = game && root.accountTurnsSinceRead[game.game_id]
            if (!seen || (fresh ? seen.request !== since : seen.request < since)) return game
            var movedOn = (game.is_my_turn === true) !== seen.myTurn ||
                (seen.changedAt >= 0 && seen.changedAt >= since) ||
                homeReadState.positionMovedOn(game, seen.thumbnail)
            return movedOn ? homeReadState.rowAfterTurn(game, seen.myTurn, seen.thumbnail) : game
        })
    }

    // As on Home: a cache replay only stands in while its read is open, and
    // a failed read keeps the last rows unless it carries a cache.
    function applyAccountGames(msg) {
        if (root.hasToken && msg.type === "HomeState" && typeof msg.request_id === "number" &&
                msg.request_id > root.accountGamesCachedThrough) {
            root.accountGamesCachedThrough = msg.request_id
        }
        if (!root.hasToken || root.accountGamesRequestId <= 0 || msg.request_id !== root.accountGamesRequestId) return
        // The list a Home opened next starts from: the backend's own, which
        // a read makes and a cached list replays (turns seen since applied),
        // less the games heard to finish (even before any list was kept).
        var receivedAtMs = SteadyClock.now()
        if (msg.type === "HomeGamesCached") {
            if (!root.accountGamesReadOpen) return
            root.accountOngoingGames = root.accountGameRows(msg.cached_games.games)
            homeReadState.rememberGames(msg.cached_games.games, msg.cached_games.age_ms, null, receivedAtMs,
                                        root.accountFinishedGameIds)
            return
        }
        root.accountGamesReadOpen = false
        if (msg.type === "HomeState") {
            homeReadState.rememberGames(root.gamesWithTurns(msg.ongoing_games, true), 0, msg, receivedAtMs,
                                        root.accountFinishedGameIds)
        } else if (msg.cached_games) {
            homeReadState.rememberGames(msg.cached_games.games, msg.cached_games.age_ms, null, receivedAtMs,
                                        root.accountFinishedGameIds)
        }
        // A refused read waits as Home's do, so a board's reread waits too.
        // The list Home saved is older than any answer here: Home reads on
        // opening (and is refused with the list as it is now), or saves
        // the answer itself when it is Home's.
        if (msg.type === "HomeLoadFailed" && msg.retry_after_ms > 0) {
            homeReadState.gamesHold.extend(msg.retry_after_ms)
            homeReadState.gamesWait = null
        }
        if (msg.type === "HomeState") {
            homeReadState.boardRereadDue = false
            homeReadState.gamesHold.retryAt = 0
            homeReadState.gamesWait = null
            root.accountOngoingGames = root.accountGameRows(msg.ongoing_games, true)
            // A read made since the pairing that leaves it out: it ended
            // while the account's stream was down.
            var away = root.awayEventPairing
            if (away && root.accountGamesRequestId > away.request &&
                    !root.accountOngoingGames.some(function(game) { return game.game_id === away.gameId }))
                root.awayEventPairing = null
            // The fresh read has the turns seen before it was requested.
            var newer = {}
            for (var id in root.accountTurnsSinceRead) {
                if (root.accountTurnsSinceRead[id].request === root.accountGamesRequestId)
                    newer[id] = root.accountTurnsSinceRead[id]
            }
            root.accountTurnsSinceRead = newer
            // As on Home: once Lichess stops listing a finished game, its ID
            // has done its job.
            var listed = (msg.ongoing_games || []).map(function(game) { return game.game_id })
            root.accountFinishedGameIds = root.accountFinishedGameIds.filter(function(id) {
                return listed.indexOf(id) !== -1
            })
        } else if (msg.cached_games) {
            root.accountOngoingGames = root.accountGameRows(msg.cached_games.games)
        }
    }

    // Account events and board snapshots between reads: a finish removes the
    // game, and a listed game's turn follows its newest state. A side the
    // backend could not verify says nothing about the turn.
    function applyAccountGameEvent(msg) {
        var summary = msg.type === "HomeGameUpdated" ? msg.game : msg.type === "GameStarted" ? msg.home_game : msg
        if (!summary || !summary.game_id || msg.metadata_only === true ||
                (msg.type === "BoardState" && msg.your_color_unverified === true)) return
        var gameId = summary.game_id
        var myTurn = false
        if (msg.type === "GameFinished") {
            if (root.accountFinishedGameIds.indexOf(gameId) === -1)
                root.accountFinishedGameIds = root.accountFinishedGameIds.concat([gameId])
        } else {
            myTurn = msg.type === "BoardState"
                ? !msg.outcome && msg.awaiting_final_position !== true && msg.turn === msg.your_color
                : summary.is_my_turn === true
            var seen = Object.assign({}, root.accountTurnsSinceRead)
            var before = seen[gameId]
            var thumbnail = msg.type === "BoardState" ? homeReadState.boardThumbnail(msg)
                : summary.fen ? {fen: summary.fen, last_move: summary.last_move || ""} : null
            // The read out when a board last showed the turn change: a
            // cached list from a read sent no later may not have it, even
            // once the turn is back where that read had it. An account
            // event's whole row joins the backend's cached list, so it
            // starts over.
            var changedAt = msg.type !== "BoardState" || before === undefined ? -1
                : before.myTurn !== myTurn ? root.accountGamesRequestId : before.changedAt
            seen[gameId] = {myTurn: myTurn, request: root.accountGamesRequestId, changedAt: changedAt,
                            thumbnail: thumbnail || (before !== undefined && before.myTurn === myTurn ? before.thumbnail : null)}
            root.accountTurnsSinceRead = seen
            // Home's saved list too, restored while a games wait runs.
            if (msg.type === "BoardState") homeReadState.applyBoardTurn(gameId, myTurn, thumbnail)
        }
        var index = root.accountOngoingGames.findIndex(function(game) { return game.game_id === gameId })
        if (index === -1) {
            // A game that started after the last read (Next game moves between
            // boards without passing Home) joins at the end until the next one.
            if (msg.type === "BoardState" || msg.type === "GameFinished" ||
                    root.accountFinishedGameIds.indexOf(gameId) !== -1) return
            root.accountOngoingGames = root.accountOngoingGames.concat(
                [Object.assign({}, summary, {is_my_turn: myTurn})])
            return
        }
        var rows = root.accountOngoingGames.slice()
        if (msg.type === "GameFinished") {
            rows.splice(index, 1)
        } else {
            if (rows[index].is_my_turn === myTurn) return
            rows[index] = Object.assign({}, rows[index], {is_my_turn: myTurn})
        }
        root.accountOngoingGames = rows
    }

    // Replies only a fresh Lichess request produces. Once signed in nothing
    // probes connectivity, so without them an earlier failed Home read would
    // leave the bar offline on every other screen, and a Home read put off by
    // a wait would leave it connecting. Home's own ratings are not here (its
    // games read decides), cached replays never count, and a dropped game
    // stream waits for its own frame.
    readonly property var lichessReachedTypes: [
        "GameHistory", "GameMoves", "SeekCreated", "CorrespondenceSeekPosted", "ChallengeCreated",
        "ComputerGameCreated", "OpenChallengeCreated", "ChallengeAccepted", "ChallengeDeclined",
        "ChallengeCancelled", "MoveSubmitted", "GameActionCompleted", "ChatSent", "AccountEventsResumed", "PgnExported"
    ]

    function noteLichessReached(msg) {
        if (!root.hasToken || root.lichessReachedTypes.indexOf(msg.type) === -1) return
        if (root.connectivityKnown ? root.online : root.gameStreamDown) {
            // The reply may be the one that leaves the board (Review's moves):
            // once its handling is over and the board is gone, it counts.
            if (!root.connectivityKnown) Qt.callLater(root.noteLichessReachedOffBoard)
            return
        }
        root.applyConnectivity({type: "ConnectivityState", online: true})
    }

    function noteLichessReachedOffBoard() {
        if (root.hasToken && !root.connectivityKnown && !root.gameStreamDown)
            root.applyConnectivity({type: "ConnectivityState", online: true})
    }

    // A correspondence game from the lobby that this session has not seen
    // start before, nor listed, is most likely the join of a seek posted
    // here. A seek joined on lichess.org with the same days retires one too:
    // the note is a reminder, and its Dismiss stays.
    function gameStartSeen(gameId) {
        return root.accountStartsSeen.indexOf(gameId) !== -1 ||
            root.accountOngoingGames.some(function(game) { return game.game_id === gameId })
    }

    function retireJoinedSeek(msg) {
        var seen = root.gameStartSeen(msg.game_id)
        if (root.accountStartsSeen.indexOf(msg.game_id) === -1)
            root.accountStartsSeen = root.accountStartsSeen.concat([msg.game_id]).slice(-200)
        if (seen || msg.from_lobby !== true || msg.speed !== "correspondence") return
        // The start's own clock, either turn; the Home row's shows only the
        // account's own turn.
        SeekMemory.retireJoinedSeek(typeof msg.seconds_left === "number" ? msg.seconds_left
            : msg.home_game ? msg.home_game.correspondence_seconds_left : undefined)
    }

    // A real-time seek closed a moment ago (cancelled, left or ended) that
    // Lichess paired first: its game waits on the first move, so it opens,
    // as on Lichess's site. New game busy with a request of its own (a
    // seek, the computer, a challenge or a link to share), or a board
    // already showing, keeps its screen; Home lists the game. A start
    // replayed for a game already known is no new pairing.
    function openClosedSeekMatch(msg) {
        if (msg.from_realtime_lobby !== true || msg.board_supported === false) return
        var item = screenLoader.item
        if (item && item.hasOwnProperty("seekPreferences") &&
                (item.waiting || item.pendingAction.length > 0 || item.showingShare)) return
        if (String(screenLoader.source).endsWith("BoardScreen.qml")) return
        if (SeekMemory.takeClosedSeekMatch(msg)) root.openGame(msg.game_id, true)
    }

    // The friend's accept of a real-time challenge whose answer was lost
    // (SeekMemory.lostChallenge), on the same terms as a closed seek's match.
    function openLostChallengeMatch(msg) {
        if (msg.board_supported === false) return
        var item = screenLoader.item
        if (item && item.hasOwnProperty("seekPreferences") &&
                (item.waiting || item.pendingAction.length > 0 || item.showingShare)) return
        if (String(screenLoader.source).endsWith("BoardScreen.qml")) return
        if (SeekMemory.takeLostChallengeMatch(msg)) root.openGame(msg.game_id, true)
    }

    // An arena, Swiss or simul pairs the next game while the last result
    // shows, and a player who does not move in time loses it (lila
    // Game.timeForFirstMove). Lichess takes its players from the finished
    // game to the next (the round's redirect); so does a board showing a
    // finished game of the same kind of event.
    function followEventPairing(msg) {
        if (msg.board_supported === false) return
        var board = screenLoader.item
        // Only from an event game, to the same kind of event.
        if (!board || !board.hasOwnProperty("pairedEvent") || board.pairedEvent.length === 0 ||
                board.pairedEvent !== msg.paired_event) return
        if (board.gameId === msg.game_id) return
        if (!board.finishedGameSelected) {
            // Paired before the board shows its game over (its final
            // position still on the way, or its stream reconnecting): an
            // arena or Swiss plays one game at a time, so this one follows
            // the finish. A simul host's other boards are not next.
            if (msg.paired_event === "arena" || msg.paired_event === "swiss")
                root.heldEventPairing = {msg: msg, board: board, fromGameId: board.gameId}
            return
        }
        root.openGame(msg.game_id, true)
    }

    // A pairing waiting on the board's finish; dropped once that board shows
    // another game, another screen opens (screenLoader's onSourceChanged) or
    // the paired game itself finishes first.
    property var heldEventPairing: null

    // An arena's or Swiss's next game, paired wherever the app is: lila
    // pairs a Board API player while its event stream is open, and the
    // first move has a deadline (Game.timeForFirstMove) that loses an arena
    // or Swiss game. Review of the last game, History, Settings, New game
    // and boards of other games have nothing to follow it, so the top bar
    // offers it ({gameId, event, request}: the games read then latest)
    // until a board opens it, it finishes, a games read made since leaves
    // it out or the account goes.
    property var awayEventPairing: null

    function noteAwayEventPairing(msg) {
        if (msg.board_supported === false) return
        if (msg.paired_event !== "arena" && msg.paired_event !== "swiss") return
        // A board's own game announced after it opened.
        if (msg.game_id === root.selectedGameId) return
        root.awayEventPairing = {gameId: msg.game_id, event: msg.paired_event,
                                 request: root.accountGamesRequestId}
    }

    function forgetAwayEventPairing(gameId) {
        if (root.awayEventPairing && root.awayEventPairing.gameId === gameId) root.awayEventPairing = null
    }

    // Invitations that came while another screen showed, which Home has not
    // shown since: Lichess shows a challenge on every page, and a friend's
    // challenge waits only while its sender does. The bar offers them; Home
    // lists invitations first. knownChallengeIds is the last incoming list,
    // so a list replayed or trimmed adds none.
    property var knownChallengeIds: []
    property var awayChallengeIds: []
    // The open board's own rematch offers, which it shows in place of the
    // bar, until that board shows another game or goes.
    property var boardRematchIds: []

    function noteIncomingChallenges(challenges) {
        var listed = challenges.filter(function(challenge) {
            return typeof challenge.id === "string" && challenge.id.length > 0
        })
        var ids = listed.map(function(challenge) { return challenge.id })
        var known = root.knownChallengeIds
        root.knownChallengeIds = ids
        if (String(screenLoader.source).endsWith("HomeScreen.qml")) {
            root.awayChallengeIds = []
            return
        }
        var away = root.awayChallengeIds.filter(function(id) { return ids.indexOf(id) !== -1 })
        listed.forEach(function(challenge) {
            if (known.indexOf(challenge.id) !== -1 || away.indexOf(challenge.id) !== -1) return
            // The open board shows its own game's rematch offer.
            if (challenge.rematch_of && challenge.rematch_of === root.selectedGameId) {
                if (root.boardRematchIds.indexOf(challenge.id) === -1)
                    root.boardRematchIds = root.boardRematchIds.concat([challenge.id])
                return
            }
            away.push(challenge.id)
        })
        root.awayChallengeIds = away
    }

    // As the selected game changes: an offer the open board now shows as its
    // own game's rematch leaves the bar, and one a board showed comes to it
    // once that board shows another game or goes, as Lichess keeps it open
    // on every page. Not one being answered or answered (an accepted one's
    // game is the board that follows), nor one gone from the list; and none
    // on Home, which lists them all.
    function settleBoardRematchOffers() {
        var answering = root.pendingInvitation ? root.pendingInvitation.challengeId : ""
        var away = root.awayChallengeIds.concat(root.boardRematchIds.filter(function(id) {
            return root.knownChallengeIds.indexOf(id) !== -1 && id !== answering &&
                root.resolvedChallengeIds.indexOf(id) === -1
        }))
        var gameId = root.selectedGameId
        var onBoard = root.listedRematchOffers.filter(function(offer) {
            return offer.rematch_of === gameId && away.indexOf(offer.id) !== -1
        }).map(function(offer) { return offer.id })
        root.boardRematchIds = onBoard
        root.awayChallengeIds = String(screenLoader.source).endsWith("HomeScreen.qml") ? []
            : away.filter(function(id) { return onBoard.indexOf(id) === -1 })
    }

    // New game waiting on its own seek, challenge or link, which leaving
    // would withdraw.
    readonly property bool newGameBusy: {
        var item = screenLoader.item
        return !!item && item.hasOwnProperty("seekPreferences") &&
            (item.waiting || item.pendingAction.length > 0 || item.showingShare)
    }
    Connections {
        target: root.heldEventPairing ? root.heldEventPairing.board : null
        ignoreUnknownSignals: true
        function onFinishedGameSelectedChanged() {
            var held = root.heldEventPairing
            if (held.board.gameId !== held.fromGameId) {
                root.heldEventPairing = null
            } else {
                // Opens as the finish is drawn, under a finger meant for the
                // last moves or the result card.
                root.followEventPairing(held.msg)
                root.holdTapsIfBoardTookOver(held.board)
            }
        }
    }

    // Lichess answers an accepted rematch before the game exists, and its
    // board stream refuses it until then ("No such game"). The game's
    // start says it is live now: the board showing that refusal asks again,
    // and so does an accepted rematch's board refused after its start.
    // Whether it asked again.
    function retryRefusedStream(gameId) {
        var board = screenLoader.item
        if (!gameId || root.selectedGameId !== gameId || !board || !board.hasOwnProperty("streamFailure") ||
                !board.streamError) return false
        board.streamFailure = null
        root.sendToBackend({type: "ResumeGame", game_id: gameId})
        return true
    }

    // Why an invitation's answer cannot go now, while it cannot: Lichess
    // holding replies back, its challenge details on hold, or another
    // answer on its way. Without the countdown, which would stand still.
    function challengeReplyWait() {
        if (challengeActionCooldown.running) {
            return challengeActionCooldown.unavailable
                ? "Lichess challenge responses are temporarily unavailable. Try again shortly."
                : "Lichess is limiting challenge responses. Try again shortly."
        }
        if (challengeDetailsCooldown.running) {
            return challengeDetailsCooldown.limited
                ? "Lichess is limiting challenge details. Try again shortly."
                : "Lichess challenge details are temporarily unavailable. Try again shortly."
        }
        if (root.pendingInvitation) return root.pendingInvitation.action === "withdraw"
            ? "Lichess is still withdrawing a challenge. Try again shortly."
            : "Lichess is still answering another invitation. Try again shortly."
        return ""
    }

    function forgetAccountGames() {
        root.awayEventPairing = null
        root.knownChallengeIds = []
        root.awayChallengeIds = []
        root.accountStartsSeen = []
        accountRereadSpacing.stop()
        accountRereadSpacing.queued = false
        root.accountOngoingGames = []
        root.accountGamesRequestId = 0
        root.accountGamesReadOpen = false
        root.accountFinishedGameIds = []
        root.accountTurnsSinceRead = ({})
        root.accountGamesCachedThrough = 0
    }

    function requireAuthentication() {
        root.dropUnownedGameWaits()
        pgnExport.reset()
        homeReadState.reset()
        // New game remembers its last setup, including a challenged username;
        // the next account to sign in starts from the defaults.
        SeekMemory.reset()
        root.stagedSeekPosting = null
        root.forgetSpeedRatings()
        root.forgetAccountGames()
        root.hasToken = false
        root.authenticationState = "required"
        root.username = ""
        root.selectedGameId = ""
        root.reviewBoardGameId = ""
        root.resolvedChallengeIds = []
        root.challengeRetryPending = false
        root.challengesLoading = false
        root.challengeListUnreadable = false
        root.pendingInvitation = null
        root.invitationFailure = ""
        root.invitationFailureId = ""
        root.rematchOffers = []
        root.listedRematchOffers = []
        root.acceptedRematchId = ""
        root.pendingReview = null
        root.reviewRetryCandidate = null
        root.reviewVariationDrafts = {}
        root.clearReviewReplay()
        screenLoader.source = "LoginScreen.qml"
    }

    function toggleDarkMode() {
        root.darkMode = !root.darkMode
        root.persistSettings()
    }

    function persistSettings() {
        root.pendingSettingsSaveId = root.nextRequestId()
        if (!root.settingsSavesScoped) root.legacySettingsReplies += 1
        root.sendToBackend({
            type: "SaveSettings",
            request_id: root.pendingSettingsSaveId,
            dark_mode: root.darkMode,
            auto_queen: root.autoQueen,
            confirm_moves: root.confirmMoves,
            minimal_highlights: root.minimalHighlights,
            premoves_enabled: root.premovesEnabled,
            live_clock_enabled: root.liveClockEnabled,
            board_theme: root.boardTheme,
            piece_set: root.pieceSet,
            show_coordinates: root.showCoordinates,
            show_captured_pieces: root.showCapturedPieces,
            highlight_last_move: root.highlightLastMove,
            confirm_resign: root.confirmResign
        })
    }

    function requestSettings() {
        if (!root.settingsSavesScoped) root.legacySettingsReplies += 1
        root.sendToBackend({type: "RequestSettings"})
    }

    function acceptSettingsReply(msg) {
        if (typeof msg.request_id === "number") {
            root.settingsSavesScoped = true
            root.legacySettingsReplies = 0
            if (msg.request_id !== root.pendingSettingsSaveId) return false
        } else {
            // Older backends reply to settings writes and reads in order. Applying every reply reverts edits, while dropping all untagged replies loses the final state.
            if (root.legacySettingsReplies > 0) root.legacySettingsReplies -= 1
            if (root.pendingSettingsSaveId !== 0 &&
                    (root.settingsSavesScoped || root.legacySettingsReplies > 0)) return false
        }
        root.pendingSettingsSaveId = 0
        return true
    }

    function applySettings(msg) {
        root.settingsReceived = true
        if (typeof msg.dark_mode === "boolean") root.darkMode = msg.dark_mode
        root.autoQueen = root.autoQueenChoice(msg.auto_queen, msg.auto_queen_promotion)
        root.confirmMoves = root.confirmMovesChoice(msg.confirm_moves, msg.move_confirmation)
        root.minimalHighlights = msg.minimal_highlights !== undefined ? msg.minimal_highlights : false
        root.premovesEnabled = typeof msg.premoves_enabled === "boolean" ? msg.premoves_enabled : true
        root.liveClockEnabled = msg.live_clock_enabled !== undefined ? msg.live_clock_enabled : true
        root.boardTheme = msg.board_theme || "brown"
        root.pieceSet = msg.piece_set || "cburnett"
        root.showCoordinates = msg.show_coordinates !== undefined ? msg.show_coordinates : true
        root.showCapturedPieces = msg.show_captured_pieces !== undefined ? msg.show_captured_pieces : true
        root.highlightLastMove = msg.highlight_last_move !== undefined ? msg.highlight_last_move : true
        root.confirmResign = msg.confirm_resign || false
    }

    // A saved choice, else an older backend's switch (on: always, off:
    // never), else the default -- the same reading as settings.rs.
    function autoQueenChoice(choice, legacySwitch) {
        if (choice === "never" || choice === "premove" || choice === "always") return choice
        if (typeof legacySwitch === "boolean") return legacySwitch ? "always" : "never"
        return "premove"
    }

    function setAutoQueen(value) {
        root.autoQueen = root.autoQueenChoice(value)
        root.persistSettings()
    }

    // A saved choice, else an older backend's switch (on: always, off:
    // never), else the default -- the same reading as settings.rs.
    function confirmMovesChoice(choice, legacySwitch) {
        if (choice === "never" || choice === "correspondence" || choice === "correspondence_unlimited" ||
                choice === "always") return choice
        if (typeof legacySwitch === "boolean") return legacySwitch ? "always" : "never"
        return "correspondence"
    }

    function setConfirmMoves(value) {
        root.confirmMoves = root.confirmMovesChoice(value)
        root.persistSettings()
    }

    function setMinimalHighlights(value) {
        root.minimalHighlights = value
        root.persistSettings()
    }

    function setPremovesEnabled(value) {
        root.premovesEnabled = value
        root.persistSettings()
    }

    function setLiveClockEnabled(value) {
        root.liveClockEnabled = value
        root.persistSettings()
    }

    function setBoardTheme(value) {
        root.boardTheme = value
        root.persistSettings()
    }

    function setPieceSet(value) {
        root.pieceSet = value
        root.persistSettings()
    }

    function setShowCoordinates(value) {
        root.showCoordinates = value
        root.persistSettings()
    }

    function setShowCapturedPieces(value) {
        root.showCapturedPieces = value
        root.persistSettings()
    }

    function setHighlightLastMove(value) {
        root.highlightLastMove = value
        root.persistSettings()
    }

    function setConfirmResign(value) {
        root.confirmResign = value
        root.persistSettings()
    }

    // Screens are re-created fresh by the Loader on every navigation (Task 10's
    // pattern), so a plain one-time property push in onLoaded is enough for normal
    // navigation. But toggling dark mode happens *from inside* the currently loaded
    // screen (see HomeScreen's toggle button), so the already-loaded item's local
    // `darkMode` copy needs to be re-synced by hand when this changes underneath it.
    onDarkModeChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("darkMode")) {
            screenLoader.item.darkMode = root.darkMode
        }
    }

    // Same re-sync-the-already-loaded-screen reasoning as onDarkModeChanged --
    // SettingsScreen toggles this from inside itself, so its own local copy
    // needs to be pushed back in by hand, same as dark mode.
    onAutoQueenChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("autoQueen")) {
            screenLoader.item.autoQueen = root.autoQueen
        }
    }

    onConfirmMovesChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("confirmMoves")) {
            screenLoader.item.confirmMoves = root.confirmMoves
        }
    }

    onMinimalHighlightsChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("minimalHighlights")) {
            screenLoader.item.minimalHighlights = root.minimalHighlights
        }
    }

    onPremovesEnabledChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("premovesEnabled")) {
            screenLoader.item.premovesEnabled = root.premovesEnabled
        }
    }

    onLiveClockEnabledChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("liveClockEnabled")) {
            screenLoader.item.liveClockEnabled = root.liveClockEnabled
        }
    }

    onBoardThemeChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("boardTheme")) {
            screenLoader.item.boardTheme = root.boardTheme
        }
    }

    onPieceSetChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("pieceSet")) {
            screenLoader.item.pieceSet = root.pieceSet
        }
    }

    onShowCoordinatesChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("showCoordinates")) {
            screenLoader.item.showCoordinates = root.showCoordinates
        }
    }

    onShowCapturedPiecesChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("showCapturedPieces")) {
            screenLoader.item.showCapturedPieces = root.showCapturedPieces
        }
    }

    onHighlightLastMoveChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("highlightLastMove")) {
            screenLoader.item.highlightLastMove = root.highlightLastMove
        }
    }

    onConfirmResignChanged: {
        if (screenLoader.item && screenLoader.item.hasOwnProperty("confirmResign")) {
            screenLoader.item.confirmResign = root.confirmResign
        }
    }

    // Required by the AppLoad host: it looks up `close`/`unloading` on the
    // root QML item (see rmpp-appload's window.qml Connections/onUnloading
    // wiring). `close` lets the app request that AppLoad tear down its
    // window; `unloading` is invoked right before AppLoad unloads this
    // frontend so it can release any resources.
    signal close
    function unloading() {
        // Nothing to release; the backend session ends when AppLoad kills
        // the backend process independently of this frontend.
    }

    HomeReadState { id: homeReadState }
    // A board's reread put off by a saved wait is made when it ends, if a
    // board shows the list then, or else when one does: Home reads on its
    // own, other screens leave it. A games read still open answers for it.
    Connections {
        target: homeReadState.gamesHold
        function onExpired() { root.makeDueReread() }
    }
    Connections {
        target: homeReadState.ratingsHold
        function onExpired() { root.readDueRatings() }
    }

    function makeDueReread() {
        var accountScreen = screenLoader.item
        if (homeReadState.boardRereadDue && !root.accountGamesReadOpen &&
                accountScreen && accountScreen.hasOwnProperty("accountOngoingGames"))
            root.rereadAccountGames()
    }

    AppLoad {
        id: endpoint
        applicationID: "remarkable-lichess"
        onMessageReceived: (type, contents) => {
            var msg = JSON.parse(contents)
            root.noteLichessReached(msg)
            if (msg.type === "SignInOptions") {
                root.qrSignInAvailable = msg.qr_available !== false
            } else if (msg.type === "CorrespondenceSeekPosting") {
                root.recordReplayedSeekPosting(msg)
            } else if (msg.type === "HomeReadCooldowns") {
                if (!root.hasToken) homeReadState.stageStartup(msg)
            } else if (msg.type === "ChallengeRetryPending") {
                root.challengeRetryPending = msg.pending === true
                if (!root.challengeRetryPending) challengeListCooldown.retryAt = 0
            } else if (msg.type === "ChallengesLoading") {
                root.challengesLoading = msg.loading === true
            } else if (msg.type === "TokenVerified") {
                var login = screenLoader.item
                if (typeof msg.request_id === "number" &&
                        (!login || !login.acceptsCommittedSignIn || !login.acceptsCommittedSignIn(msg))) return
                // Read before another account's sign-in clears the screen.
                var cameUnasked = !!login && login.offersWaysOn === true
                var otherAccount = root.username !== (msg.username || "")
                // The challenge wait is its account's, through a sign-out too.
                var verifiedAccount = (msg.username || "").toLowerCase()
                if (challengeCreationCooldown.account !== verifiedAccount) {
                    if (challengeCreationCooldown.account !== "") challengeCreationCooldown.retryAt = 0
                    challengeCreationCooldown.account = verifiedAccount
                }
                root.followGameWaits(verifiedAccount)
                if (otherAccount) {
                    // Another account's Home starts afresh: the open screen goes
                    // first, as its teardown can still record the old account's
                    // state (New game's closed seek), which the resets below
                    // then clear. Setting the same source would keep an open
                    // Home, with the old account's invitations and listed ids.
                    screenLoader.source = ""
                    if (root.hasToken) {
                        homeReadState.reset()
                        root.challengeRetryPending = false
                        root.challengesLoading = false
                    }
                    root.resolvedChallengeIds = []
                    root.challengeListUnreadable = false
                    root.pendingInvitation = null
                    root.invitationFailure = ""
                    root.invitationFailureId = ""
                    root.rematchOffers = []
                    root.listedRematchOffers = []
                    root.acceptedRematchId = ""
                    root.reviewVariationDrafts = {}
                    pgnExport.reset()
                    root.forgetSpeedRatings()
                    root.forgetAccountGames()
                    // The old account's posts and failures are not the new
                    // one's, even when no sign-out came between them.
                    SeekMemory.reset()
                }
                if (!root.hasToken) {
                    // A replayed sign-in does not check the network. Keeping the
                    // old probe or assuming Online can show the wrong startup state.
                    root.connectivityKnown = false
                    root.gameStreamDown = false
                    root.online = false
                    root.wifiConnected = null
                    root.connectionMessage = ""
                }
                root.hasToken = true
                root.authenticationState = "authenticated"
                root.username = msg.username || ""
                if (root.stagedSeekPosting) {
                    SeekMemory.rememberPostingSeek(root.stagedSeekPosting.requestId, root.stagedSeekPosting.days)
                    root.stagedSeekPosting = null
                }
                homeReadState.restoreStartup(root.username)
                // Home shows a restored ratings wait without asking again.
                if (homeReadState.ratingsWait) root.speedRatings = homeReadState.ratingsWait.ratings || []
                if (homeReadState.gamesWait) root.accountOngoingGames = root.accountGameRows(homeReadState.gamesWait.games)
                // Older backends don't send the startup snapshot. Always requesting duplicates it, while relying on it alone loses legacy settings.
                if (!root.settingsReceived) root.requestSettings()
                screenLoader.source = "HomeScreen.qml"
                if (cameUnasked) unaskedHomeTimer.restart()
                if (!root.warmScreens.length) screenWarmUp.start()
            } else if (msg.type === "AuthenticationRequired") {
                root.requireAuthentication()
            } else if (msg.type === "SignedOut") {
                // Settings' sign-out: the tablet no longer holds the token. A
                // revocation Lichess did not confirm is a note, not a blocking step.
                root.requireAuthentication()
                if (msg.token_revoked === false && screenLoader.item &&
                        screenLoader.item.hasOwnProperty("signOutNote")) {
                    // Lichess unreachable, or answering and keeping the
                    // token (a closed account): either way, unconfirmed.
                    screenLoader.item.signOutNote = "Signed out. Lichess did not confirm the token was " +
                        "revoked — revoke it at lichess.org/account/oauth/token."
                }
            } else if (msg.type === "AppInfo") {
                if (screenLoader.item && screenLoader.item.handleMessage) screenLoader.item.handleMessage(msg)
            } else if (msg.type === "SignInCooldown") {
                // A sign-in wait the app's last run was given, told to a
                // reloaded app before the sign-in screen opens: no token page
                // or code request shows as ready while it runs. One that holds
                // only the account that met it (account_only) leaves sign-in
                // open to every other account; that account's own try is
                // refused with the reason and what remains.
                if (msg.account_only !== true && signInCooldown.extend(msg.retry_after_ms))
                    signInCooldown.message = msg.message || ""
            } else if (msg.type === "AuthenticationCheckFailed") {
                if (root.authenticationState === "checking" && screenLoader.item) {
                    if (signInCooldown.extend(msg.retry_after_ms)) signInCooldown.message = msg.message || ""
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "SettingsState" && msg.from_lichess === true) {
                // Settings a first sign-in started from the account's Lichess
                // preferences (or the next start, when that sign-in's read got
                // no answer) answer no request: a save on its way replaces
                // them on disk and its own reply stands, so they apply only
                // without one, and count as no older backend's reply.
                if (root.pendingSettingsSaveId === 0) root.applySettings(msg)
            } else if (msg.type === "SettingsState" || msg.type === "SettingsSaveFailed") {
                var saving = root.pendingSettingsSaveId !== 0
                if (!root.acceptSettingsReply(msg)) return
                root.applySettings(msg)
                if (msg.type === "SettingsSaveFailed") {
                    root.settingsSaveError = msg.message
                    root.settingsSaveRefusals += 1
                } else if (saving) root.settingsSaveError = ""
            } else if (msg.type === "TokenInvalid") {
                root.requireAuthentication()
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "LoginChallenge" || msg.type === "LoginVerifying" ||
                       msg.type === "SignInReady" || msg.type === "LoginFailed") {
                if (root.authenticationState === "required" && screenLoader.item &&
                        screenLoader.item.handleMessage) {
                    // A refusal that holds only the account that tried says
                    // why on the sign-in screen and leaves it open to another.
                    if (msg.type === "LoginFailed" && msg.request_id === screenLoader.item.signInRequestId &&
                            msg.account_only !== true && signInCooldown.extend(msg.retry_after_ms)) {
                        signInCooldown.message = msg.reason || ""
                    }
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "ConnectivityState") {
                if (!root.hasToken) root.applyConnectivity(msg)
            } else if (msg.type === "HomeState" || msg.type === "HomeLoadFailed" ||
                       msg.type === "HomeRatings" || msg.type === "HomeGamesCached" ||
                       msg.type === "HomeRatingsCached") {
                if (msg.type === "HomeRatings" || msg.type === "HomeRatingsCached") root.applySpeedRatings(msg)
                else {
                    if (root.hasToken && msg.cached_games) msg.cached_games = root.cachedGamesWithTurns(msg.cached_games)
                    root.applyAccountGames(msg)
                }
                var home = screenLoader.item
                if (!root.hasToken || !home || !home.acceptsHomeReply || !home.acceptsHomeReply(msg)) return
                if (msg.type === "HomeState" || (msg.type === "HomeLoadFailed" && !msg.retry_after_ms)) {
                    // A Lichess that answered with an error was reached: Home
                    // says what went wrong, and the bar stays online.
                    var reached = msg.type === "HomeState" || msg.lichess_answered === true
                    root.applyConnectivity({type: "ConnectivityState", online: reached,
                                            wifi_connected: msg.wifi_connected, message: reached ? "" : msg.message})
                }
                home.handleMessage(msg)
            } else if (msg.type === "ChallengeActionCooldown") {
                challengeActionCooldown.record(msg)
            } else if (msg.type === "ChallengeDetailsCooldown") {
                challengeDetailsCooldown.record(msg.retry_after_ms, msg.wait_reason)
            } else if (msg.type === "ChallengeAccepted" || msg.type === "ChallengeDeclined" ||
                       msg.type === "ChallengeCancelled" || msg.type === "ChallengeActionFailed") {
                if (msg.type === "ChallengeActionFailed") {
                    challengeActionCooldown.record(msg)
                    challengeDetailsCooldown.record(msg.details_retry_after_ms, msg.wait_reason)
                }
                root.handleChallengeResponse(msg)
            } else if (msg.type === "GameFinished" || msg.type === "AccountEventsResumed" ||
                       msg.type === "HomeGameUpdated" || msg.type === "GameStarted") {
                if (!root.hasToken) return
                // Timestamp before either list applies the event. Two samples
                // drift on remount; replacing the visible list can lose newer rows.
                // In SteadyClock's frame, like every clock receipt.
                var receivedAtMs = SteadyClock.now()
                var accountScreen = screenLoader.item
                var newStart = msg.type === "GameStarted" && !root.gameStartSeen(msg.game_id)
                if (msg.type === "GameStarted") root.retireJoinedSeek(msg)
                if (msg.type !== "AccountEventsResumed") {
                    homeReadState.applyGameEvent(msg, receivedAtMs)
                    root.applyAccountGameEvent(msg)
                }
                if (msg.type === "GameFinished") {
                    root.forgetAwayEventPairing(msg.game_id)
                    root.applyFinishToReview(msg)
                    root.refreshRatingsAfterGame(msg)
                    // A held pairing that ended first (aborted for no first
                    // move, say) is no game to follow.
                    if (root.heldEventPairing && root.heldEventPairing.msg.game_id === msg.game_id)
                        root.heldEventPairing = null
                }
                // A reconnect replays game starts but not the finishes missed
                // while the stream was down. Home re-reads on its own; a board
                // reads the list again, or Next game would keep offering a
                // finished game. Other screens leave it to the next read.
                if (msg.type === "AccountEventsResumed") {
                    if (accountScreen && accountScreen.hasOwnProperty("accountOngoingGames"))
                        root.rereadAccountGames()
                    // Elsewhere the next board reads it, unless a games read
                    // (Home's own, say) answers first.
                    else homeReadState.boardRereadDue = true
                    // Nor are a missed finish's ratings: with games listed,
                    // one may have ended rated while the stream was down.
                    // Home reads them on its own.
                    if (root.accountOngoingGames.length > 0 &&
                            !(accountScreen && accountScreen.readState === homeReadState)) {
                        homeReadState.ratingsReadDue = true
                        root.readDueRatings()
                    }
                }
                if (accountScreen && accountScreen.handleMessage && (accountScreen.acceptsHomeReply ||
                        msg.type === "GameStarted" ||
                        (msg.type === "GameFinished" && msg.game_id === root.selectedGameId))) {
                    accountScreen.handleMessage(msg, receivedAtMs)
                }
                if (newStart) {
                    root.noteAwayEventPairing(msg)
                    root.openClosedSeekMatch(msg)
                    root.openLostChallengeMatch(msg)
                    root.followEventPairing(msg)
                }
                if (msg.type === "GameStarted") root.holdTapsIfBoardTookOver(accountScreen)
                // An accepted rematch retried on its start has had its one retry.
                if (msg.type === "GameStarted" && root.retryRefusedStream(msg.game_id) &&
                        msg.game_id === root.acceptedRematchId)
                    root.acceptedRematchId = ""
            } else if (msg.type === "MatchCreationCooldown" && msg.challenges_only === true) {
                challengeCreationCooldown.record(msg.retry_after_ms)
            } else if (msg.type === "MatchCreationCooldown") {
                root.recordCreationWait(msg, msg.held_routes)
            } else if (msg.type === "MoveSubmissionCooldown") {
                moveSubmissionCooldown.record(msg)
            } else if (msg.type === "GameActionCooldown") {
                gameActionCooldown.record(msg)
            } else if (msg.type === "GameHistoryCooldown") {
                historyCooldown.record(msg)
            } else if (msg.type === "CloudEvaluationCooldown") {
                cloudCooldown.record(msg)
            } else if (msg.type === "OpeningExplorerCooldown") {
                openingCooldown.record(msg)
            } else if (msg.type === "SeekCreated" || msg.type === "SeekFailed" ||
                       msg.type === "SeekEnded" || msg.type === "CorrespondenceSeekPosted" ||
                       msg.type === "ChallengeCreated" ||
                       msg.type === "ChallengeCreateFailed" ||
                       msg.type === "ComputerGameCreated" ||
                       msg.type === "MatchCreationFailed" ||
                       msg.type === "ChallengeResolved" ||
                       msg.type === "OpenChallengeCreated" ||
                       msg.type === "PendingChallenges" ||
                       msg.type === "ChallengesLoadFailed" ||
                       msg.type === "GameHistory" || msg.type === "GameHistoryFailed") {
                if (msg.type === "GameHistoryFailed") {
                    historyCooldown.record(msg)
                }
                // A correspondence seek is posted even if New game closed
                // while it was sent: Home's notice must still name it.
                if (msg.type === "CorrespondenceSeekPosted") {
                    SeekMemory.recordPostedSeek(msg.request_id, msg.seek_id, msg.days)
                } else if (msg.type === "SeekFailed") {
                    var failedPost = SeekMemory.takePostingSeek(msg.request_id)
                    var seekScreenTracks = !!screenLoader.item && screenLoader.item.postingSeekDays > 0 &&
                        screenLoader.item.matchRequestId === msg.request_id
                    // New game shows its own failure; once it has closed, Home says so.
                    // A wait's "Try again in Ns" would stand still on Home's note,
                    // so the note names only the cause; New game counts down.
                    if (failedPost && !seekScreenTracks) {
                        SeekMemory.rememberFailedPost(failedPost.days, msg.retry_after_ms > 0
                            ? (msg.wait_reason === "unavailable" ? "Lichess game creation was temporarily unavailable."
                                                                 : "Lichess was limiting game creation.")
                            : SeekMemory.seekRefusalText(msg.message))
                    }
                }
                if (msg.type === "ChallengesLoadFailed" && challengeListCooldown.extend(msg.retry_after_ms)) {
                    challengeListCooldown.message = msg.message || ""
                }
                if (msg.type === "ChallengesLoadFailed" && msg.retryable === false) {
                    root.challengeListUnreadable = true
                    // Home empties both lists: one opened next starts empty.
                    if (root.hasToken) homeReadState.lastChallenges = null
                } else if (msg.type === "PendingChallenges" && msg.cached !== true) {
                    root.challengeListUnreadable = false
                }
                // Only challenges to a player answer with ChallengeCreateFailed,
                // only seeks with SeekFailed; open links and computer games
                // share MatchCreationFailed, told apart by their requests. A
                // refusal for a group's wait names it in held_routes: a
                // challenge's otherwise is the account's own limit.
                if (msg.type === "ChallengeCreateFailed" && msg.wait_reason !== "unavailable" &&
                        !msg.held_routes) {
                    challengeCreationCooldown.record(msg.retry_after_ms)
                } else if (msg.type === "ChallengeCreateFailed") {
                    root.recordCreationWait(msg, msg.held_routes || "")
                } else if (msg.type === "SeekFailed") {
                    // A correspondence seek is outside the seeks' own limit,
                    // so a wait it met without a group holds every route.
                    root.recordCreationWait(msg, msg.held_routes || (failedPost ? "" : "seeks_and_computer"))
                } else if (msg.type === "MatchCreationFailed") {
                    root.recordCreationWait(msg, msg.held_routes || root.creationRoutesByRequest[msg.request_id] || "")
                }
                if (msg.type === "MatchCreationFailed" || msg.type === "OpenChallengeCreated" ||
                        msg.type === "ComputerGameCreated") {
                    var routes = Object.assign({}, root.creationRoutesByRequest)
                    delete routes[msg.request_id]
                    root.creationRoutesByRequest = routes
                }
                if (root.hasToken && msg.type === "PendingChallenges" && root.resolvedChallengeIds.length > 0) {
                    var pending = msg.challenges || []
                    var sent = Array.isArray(msg.outgoing) ? msg.outgoing : []
                    var ids = pending.concat(sent).map(function(challenge) { return challenge.id })
                    root.resolvedChallengeIds = root.resolvedChallengeIds.filter(function(id) {
                        return ids.indexOf(id) !== -1
                    })
                    var unresolved = function(challenge) {
                        return root.resolvedChallengeIds.indexOf(challenge.id) === -1
                    }
                    msg.challenges = pending.filter(unresolved)
                    if (Array.isArray(msg.outgoing)) msg.outgoing = sent.filter(unresolved)
                }
                if (root.hasToken && msg.type === "PendingChallenges") {
                    homeReadState.rememberChallenges(msg)
                    root.noteIncomingChallenges(msg.challenges || [])
                    var listedOffers = (msg.challenges || []).filter(function(challenge) {
                        return typeof challenge.rematch_of === "string" && challenge.rematch_of.length > 0
                    })
                    // An offer being accepted stays until Lichess answers: the
                    // game's start can drop it from the list first, and its
                    // board must not turn back into a challenge in between.
                    var accepting = root.pendingInvitation && root.pendingInvitation.action === "accept"
                        ? root.pendingInvitation.challengeId : ""
                    var keptOffers = root.rematchOffers.filter(function(offer) {
                        return offer.id === accepting && !listedOffers.some(function(listed) { return listed.id === offer.id })
                    })
                    root.listedRematchOffers = listedOffers
                    root.rematchOffers = keptOffers.concat(listedOffers)
                }
                var replyScreen = screenLoader.item
                if (replyScreen && replyScreen.handleMessage) {
                    replyScreen.handleMessage(msg)
                }
                // A friend's accept, also one announced before a challenge's
                // answer was lost, or a seek Lichess paired before saying it
                // was posted: a board under a finger meant for New game.
                if (msg.type === "ChallengeResolved" || msg.type === "SeekCreated" ||
                        msg.type === "ChallengeCreateFailed")
                    root.holdTapsIfBoardTookOver(replyScreen)
            } else if (msg.type === "GameExportCooldown") {
                gameExportCooldown.extend(msg.retry_after_ms)
            } else if (msg.type === "PgnExported" || msg.type === "PgnExportFailed") {
                if (msg.type === "PgnExportFailed") gameExportCooldown.extend(msg.retry_after_ms)
                pgnExport.handleMessage(msg)
            } else if (msg.type === "GameMoves" || msg.type === "GameMovesFailed") {
                if (msg.type === "GameMovesFailed") gameExportCooldown.extend(msg.retry_after_ms)
                var request = root.pendingReview
                if (!request || msg.request_id !== request.id ||
                        (msg.game_id !== undefined && msg.game_id !== request.gameId)) return
                var missingSetup = msg.type === "GameMovesFailed" ? msg.missing_initial_fen === true
                    : request.requiresInitialFen && msg.game_id === request.gameId && msg.initial_fen_inferred === true
                var setupRetry = missingSetup && request.boardOrigin && root.hasToken &&
                    root.selectedGameId === request.gameId && !request.sentTerminalProof
                // Retry on newly complete proof. Retrying the original request
                // can loop, and waiting for another tap discards new evidence.
                if (setupRetry && (!gameExportCooldown.running || msg.archive_retained === true) &&
                        request.expectedInitialFen && request.expectedLineHash) {
                    root.requestGameReview(Object.assign({}, request, {requiresInitialFen: true}), request.id)
                    return
                }
                root.pendingReview = null
                var replayError = msg.type === "GameMoves"
                    ? root.reviewReplayError(request, msg.initial_fen_inferred === true,
                        msg.fens && msg.fens[0], msg.line_hash) : ""
                // A terminal line can verify completeness even when export status lags.
                // Requiring an archive outcome loses legacy results; trusting all lines can leave Board too early.
                var archiveStillUpdating = request.boardOrigin && msg.game_id === request.gameId &&
                    msg.archive_in_progress === true && (!request.expectedLineHash || request.expectedLineHash !== msg.line_hash)
                if (msg.type === "GameMovesFailed") {
                    // A failed export has no variation roots. Rejecting a built replay still cancels them.
                    if (setupRetry) root.reviewRetryCandidate = {
                        id: request.id, gameId: request.gameId, archiveRetained: msg.archive_retained === true
                    }
                    screenLoader.item.handleMessage(Object.assign({game_id: request.gameId,
                        draft_recovery: request.recoveringDraft}, msg))
                } else if (archiveStillUpdating || replayError) {
                    root.sendToBackend({type: "CancelGameReview", request_id: request.id})
                    root.showReviewReplayError(request.gameId,
                        archiveStillUpdating ? "Lichess is still updating this game's replay. Try again shortly." : replayError,
                        request.recoveringDraft, !archiveStillUpdating)
                } else {
                    var exactGame = msg.game_id === request.gameId
                    var archiveFields = root.reviewArchiveFields(request.gameId, request.game, msg)
                    if (exactGame && request.recoveringDraft && request.game && request.game.review_supported === false) {
                        archiveFields = Object.assign({review_supported: true, variant: null}, archiveFields)
                    }
                    var game = archiveFields ? Object.assign({game_id: request.gameId}, request.game || {}, archiveFields)
                                             : request.game
                    root.reviewGame = game
                    root.reviewRequestId = request.id
                    root.reviewMoves = msg.moves || []
                    root.reviewFens = msg.fens || []
                    root.reviewInitialInCheck = msg.initial_in_check === true
                    root.reviewClockMs = msg.clock_ms || []
                    root.reviewAnalysis = msg.analysis || []
                    var sourceScreen = screenLoader.item
                    // Merge only verified fields. Reusing the tapped card can
                    // overwrite newer metadata, and refetching can reorder the visit.
                    var visit = sourceScreen && sourceScreen.captureHistoryVisit
                        ? sourceScreen.captureHistoryVisit(request.gameId, exactGame ? archiveFields : null) : null
                    var recovered = root.variationRecoveryFor(request.gameId,
                        msg.variation_storage === true ? root.reviewFens : null)
                    var keepBoard = exactGame && request.boardOrigin && !request.expectedLineHash &&
                            root.selectedGameId === request.gameId && sourceScreen &&
                            sourceScreen.waitingReviewGameId === request.gameId
                    if (keepBoard) root.reviewBoardGameId = request.gameId
                    // Scope the return data to this replay. A root cache can reach
                    // later visits, while saved settings would outlive sign-out.
                    var reviewProperties = {
                        pgnGameId: request.gameId,
                        boardOrigin: request.boardOrigin,
                        initialFenInferred: msg.initial_fen_inferred === true,
                        archiveRetained: exactGame && msg.archive_retained === true,
                        archiveLineHash: msg.line_hash || "",
                        boardHistory: keepBoard ? sourceScreen.reviewBoardHistory() : null,
                        rememberVariationDraft: root.rememberVariationDraft,
                        reviewVariations: recovered.variations,
                        savedReviewVariations: recovered.saved,
                        variationSaveError: recovered.error,
                        variationRecoveryNotice: !recovered.hasOtherPositions ? "" :
                            recovered.variations.positions.length ? "Some unsaved variations belong to a different replay."
                            : "Unsaved variations could not be restored to this replay.",
                        pendingBoardOutcome: request.awaitingBoardOutcome ? {
                            game: request.game,
                            archive: {game_id: msg.game_id, archive_outcome: msg.archive_outcome,
                                      archive_opponent: msg.archive_opponent,
                                      archive_analysis: msg.archive_analysis,
                                      opponent_analysis: msg.opponent_analysis,
                                      archive_details: msg.archive_details,
                                      archive_rated: msg.archive_rated, your_color: msg.your_color,
                                      rating_diff: msg.rating_diff}
                        } : null,
                        // No functions here: onLoaded hands them over (see reviewReturnVisit).
                    }
                    root.reviewReturnVisit = visit
                    screenLoader.setSource("GameReviewScreen.qml", reviewProperties)
                    root.reviewReturnVisit = null
                    if (msg.variation_storage === true && screenLoader.item) {
                        screenLoader.item.loadSavedVariations()
                    }
                }
            } else if (msg.type === "AnalysisPosition" || msg.type === "AnalysisMove" || msg.type === "AnalysisFailed" ||
                       msg.type === "ReviewVariations" || msg.type === "ReviewVariationsLoadFailed" ||
                       msg.type === "ReviewVariationsSaved" || msg.type === "ReviewVariationsSaveFailed" ||
                       msg.type === "OpeningExplorer" || msg.type === "OpeningExplorerFailed" ||
                       msg.type === "CloudEvaluation" ||
                       msg.type === "CloudEvaluationUnavailable" ||
                       msg.type === "CloudEvaluationFailed") {
                if (msg.type === "CloudEvaluationFailed") cloudCooldown.record(msg)
                if (msg.type === "OpeningExplorerFailed") openingCooldown.record(msg)
                if (msg.type === "ReviewVariationsSaved" || msg.type === "ReviewVariationsSaveFailed")
                    root.handleVariationSaveReply(msg)
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "BoardState" || msg.type === "FinalPositionUnavailable" ||
                       msg.type === "PlayerStatuses" ||
                       msg.type === "GameActionCompleted" || msg.type === "GameActionFailed") {
                if (msg.type === "GameActionFailed") gameActionCooldown.record(msg)
                if (!root.hasToken) return
                if (msg.type === "BoardState") root.applyAccountGameEvent(msg)
                var hasBoardOutcome = (msg.type === "BoardState" || msg.type === "FinalPositionUnavailable") && msg.outcome
                if (msg.type === "BoardState" || msg.type === "FinalPositionUnavailable") {
                    if (root.applyBoardReviewEvidence(msg)) return
                    root.applyFinishToReview(msg)
                }
                if (hasBoardOutcome) root.updateOpenReviewFromBoard(msg)
                if (hasBoardOutcome || msg.type === "FinalPositionUnavailable")
                    root.releaseReviewBoard(msg.game_id)
                if (!root.selectedGameId || msg.game_id !== root.selectedGameId) return
                // Its stream answered: a later refusal is a real one.
                if (msg.type === "BoardState" && msg.from_game_stream === true && msg.game_id === root.acceptedRematchId)
                    root.acceptedRematchId = ""
                if (msg.type === "BoardState" && msg.from_game_stream === true &&
                        (!root.connectivityKnown || !root.online)) {
                    root.applyConnectivity({type: "ConnectivityState", online: true})
                }
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                    if (hasBoardOutcome) root.updatePendingBoardReview(screenLoader.item, msg.game_id)
                }
                var moveBoard = screenLoader.item
                if (msg.type === "BoardState" && typeof msg.resolved_move_request_id === "number" &&
                        !msg.outcome && msg.turn !== msg.your_color && moveBoard &&
                        moveBoard.hasOwnProperty("accountOngoingGames") && moveBoard.noRealtimeClock === true)
                    root.rereadAccountGamesAfterMove()
            } else if (msg.type === "ChatLine" || msg.type === "ChatSent" || msg.type === "ChatFailed") {
                // A preset Lichess took is that game's, even when its answer
                // lands after the player moved on (Next game, Back): a later
                // board for the game must show it sent.
                if (root.hasToken && msg.type === "ChatSent" && typeof msg.game_id === "string" &&
                        msg.game_id.length > 0 && typeof msg.text === "string") {
                    root.chatMemory.remember(msg.game_id, msg.text)
                }
                if (root.hasToken && msg.type === "ChatFailed") chatCooldown.record(msg)
                // Otherwise chat belongs to the selected game's board and nowhere else.
                if (!root.hasToken || !root.selectedGameId || msg.game_id !== root.selectedGameId) return
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "RatingDiff") {
                if (!root.hasToken || typeof msg.rating_diff !== "number") return
                root.refreshRatingsAfterGame(msg)
                var pending = root.pendingReview
                if (pending && pending.game && pending.gameId === msg.game_id &&
                        pending.game.rated !== false && pending.game.result !== "aborted") {
                    pending.game = Object.assign({}, pending.game, {rating_diff: msg.rating_diff})
                }
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
            } else if (msg.type === "LogoutFailed" || msg.type === "MoveRejected" ||
                       msg.type === "GameStreamReconnecting" || msg.type === "GameStreamFailed" ||
                       msg.type === "OpponentGone" || msg.type === "MovePreview") {
                if (msg.type === "MoveRejected") moveSubmissionCooldown.record(msg)
                if (msg.type === "GameStreamReconnecting" && root.hasToken && msg.finish)
                    root.applyFinishToReview({game_id: msg.game_id, rated: msg.finish.rated, aborted: msg.finish.aborted})
                if (msg.type === "GameStreamFailed") root.releaseReviewBoard(msg.game_id)
                // The open board lost its stream with no wait or finish to
                // explain it: the bar says Connecting… like the board's
                // "Reconnecting…", and a stream frame brings Online back.
                if (msg.type === "GameStreamReconnecting" && root.hasToken && msg.game_id === root.selectedGameId &&
                        !(msg.retry_after_ms > 0) && !msg.finish) {
                    root.connectivityKnown = false
                    root.online = false
                    root.gameStreamDown = true
                }
                // Deliberately never navigates on its own (confirmed via the PC
                // emulator: a bare reconnect message with no real game yet threw the
                // user onto a genuinely empty, un-escapable Board screen). Only
                // ever forwarded to whichever screen is already showing.
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
                // Refused after its start was seen: no later start will retry it.
                if (msg.type === "GameStreamFailed" && root.hasToken && msg.game_id === root.acceptedRematchId &&
                        root.gameStartSeen(msg.game_id)) {
                    root.acceptedRematchId = ""
                    root.retryRefusedStream(msg.game_id)
                }
            } else if (msg.type === "ErrorMsg") {
                if (!root.settingsSavesScoped && root.pendingSettingsSaveId !== 0 &&
                        typeof msg.message === "string" && msg.message.indexOf("failed to save settings:") === 0) {
                    if (root.acceptSettingsReply(msg)) {
                        root.settingsSaveError = msg.message
                        root.settingsSaveRefusals += 1
                        root.requestSettings()
                    }
                    return
                }
                console.warn("Backend error: " + msg.message)
                if (screenLoader.item && screenLoader.item.handleMessage) {
                    screenLoader.item.handleMessage(msg)
                }
            }
        }
    }

    // A wait for one group of creation routes, or for every route: an outage
    // holds them all, and so does a wait whose group is not known.
    function recordCreationWait(msg, routes) {
        var unavailable = msg.wait_reason === "unavailable"
        if (!unavailable && routes === "seeks_and_computer") {
            seeksAndComputerCooldown.extend(msg.retry_after_ms)
        } else if (!unavailable && routes === "challenges_and_links") {
            challengesAndLinksCooldown.extend(msg.retry_after_ms)
        } else if (matchCreationCooldown.extend(msg.retry_after_ms)) {
            matchCreationCooldown.unavailable = unavailable
        }
    }

    function sendToBackend(obj) {
        root.trackSpeedRatingsRequest(obj)
        root.trackAccountGamesRequest(obj)
        if (obj.type === "CreateOpenChallenge" || obj.type === "ChallengeAi") {
            var routes = Object.assign({}, root.creationRoutesByRequest)
            routes[obj.request_id] = obj.type === "ChallengeAi" ? "seeks_and_computer" : "challenges_and_links"
            root.creationRoutesByRequest = routes
        }
        endpoint.sendMessage(1, JSON.stringify(obj))
    }

    function navigateTo(screenName) {
        screenLoader.source = screenName
    }

    // A screen's "Refresh screen" repaints the whole window, top bar
    // included. Screens reach it as `refreshWindow`, like navigateTo.
    function refreshWindow() {
        windowRefresh.start()
    }

    ScreenRefresh {
        id: windowRefresh
        objectName: "windowRefresh"
        anchors.fill: parent
        // Above the top bar and the dialogs that cover it.
        z: topBar.z + 2
        darkMode: root.darkMode
    }

    // Home that opens by itself comes under a finger meant for the start-up
    // screen: a quiet check of the saved sign-in (StartupScreen) can succeed
    // just as the reader reaches for Try again or Sign in again, and a tap
    // made while Home is built, or before its refresh is on the panel,
    // would land on whatever Home has there: an invitation's Accept, a game,
    // New game. So for a moment after Home takes over from a start-up screen
    // offering those, a finger's or the pen's press does nothing, as on a
    // card that moved (round 319). Not after Try again, which leaves nothing
    // to tap ("Checking…"), nor after the first check. A mouse's press is
    // let through: the tablet has none.
    //
    // A board Lichess opens, not the reader, comes the same way: a game's
    // start (a seek paired, a friend's accept, a shared link joined, an
    // arena's or Swiss's next pairing, a closed seek's late match) or a
    // challenge's resolution can open it as the reader reaches for Cancel,
    // the result card's View final board or a game on Home, and that tap
    // would open the new game's Game actions or pick up a piece (round
    // 321). So can a seek's acknowledgement, when Lichess paired the seek
    // before acknowledging it (round 322). A board opened on the reader's
    // own tap (Resume, Next game, Accept, Play the computer) is not held.
    MovedPressGuard {
        id: unaskedScreenGuard
        objectName: "unaskedScreenGuard"
        anchors.fill: parent
        z: topBar.z + 2
        guarded: unaskedHomeTimer.running || unaskedBoardTimer.running
        rects: [Qt.rect(0, 0, unaskedScreenGuard.width, unaskedScreenGuard.height)]
        Timer {
            id: unaskedHomeTimer
            objectName: "unaskedHomeTimer"
            interval: theme.liveDecisionArmDelay
        }
        Timer {
            id: unaskedBoardTimer
            objectName: "unaskedBoardTimer"
            interval: theme.liveDecisionArmDelay
        }
    }

    // After a message that can open a board on Lichess's word alone.
    function holdTapsIfBoardTookOver(screenBefore) {
        if (screenLoader.item !== screenBefore && String(screenLoader.source).endsWith("BoardScreen.qml"))
            unaskedBoardTimer.restart()
    }

    // A double tap is one choice: a second tap where the first landed,
    // inside the double-tap time, is swallowed when the control under it
    // changed in between. Above everything, so it judges each press first.
    DoubleTapGuard {
        objectName: "doubleTapGuard"
        z: topBar.z + 3
        scope: root
    }

    // A diagonal swipe also refreshes the window (KOReader). Beneath every
    // screen and inside the edge band, it only watches presses.
    RefreshSwipe {
        objectName: "refreshSwipe"
        anchors.fill: parent
        anchors.margins: theme.swipeEdgeMargin
        z: -1
        scope: root
        onTriggered: root.refreshWindow()
    }

    // Covers the top bar like the recovery dialog: its Back would otherwise
    // leave the screen under a dialog that outlives navigation.
    PgnExportDialog {
        id: pgnExport
        anchors.fill: parent
        z: topBar.z + 1
        darkMode: root.darkMode
        gameExportCoolingDown: gameExportCooldown.running
        backendSender: root.sendToBackend
        nextRequestId: root.nextRequestId
    }

    // Group drafts by game so a newer incompatible replay cannot hide another
    // game. Separate top-bar buttons crowd the layout, and cycling hides choices.
    AppDialog {
        id: variationRecoveryDialog
        objectName: "variationRecoveryDialog"
        anchors.fill: parent
        z: topBar.z + 1
        visible: false
        darkMode: root.darkMode
        title: "Unsaved variations"
        pageByRow: true
        property var games: root.recoverableVariationGames
        onGamesChanged: if (!games.length) visible = false
        onDismissed: visible = false

        Repeater {
            model: variationRecoveryDialog.visible ? variationRecoveryDialog.games : []
            MenuRow {
                required property var modelData
                objectName: "recoverVariationGame-" + modelData.gameId
                readonly property string opponent: modelData.game ? modelData.game.opponent_name || "" : ""
                darkMode: root.darkMode
                title: opponent ? "vs " + opponent : "Game " + modelData.gameId
                subtitle: opponent ? "Game " + modelData.gameId : ""
                enabled: root.canReopenVariationDraft
                onClicked: root.reopenVariationDraft(modelData.gameId)
            }
        }

        // Keep the reason visible on every page. A heading pages away, and
        // putting the message in each game row repeats it.
        footer: Item {
            readonly property real compactCloseWidth: Math.min(width, Math.max(closeRecovery.naturalWidth, theme.touchTarget * 2))
            height: Math.max(closeRecovery.height, recoveryCooldownNotice.implicitHeight)

            Text {
                id: recoveryCooldownNotice
                objectName: "variationRecoveryCooldownNotice"
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - parent.compactCloseWidth - theme.spacingSmall)
                visible: gameExportCooldown.running
                text: "Game exports are paused. Try again shortly."
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.textMuted
                wrapMode: Text.WordWrap
            }

            AppButton {
                id: closeRecovery
                objectName: "closeVariationRecoveryButton"
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: recoveryCooldownNotice.visible ? parent.compactCloseWidth : parent.width
                text: "Close"
                onClicked: variationRecoveryDialog.dismissed()
            }
        }
    }

    // The largest screens, compiled ahead on Qt's loader thread once Home is
    // up. After an install, an update or a reload of AppLoad's list (which
    // registers the app under a new qrc: prefix, and Qt names its disk cache
    // by path), and on every start if xochitl keeps no disk cache, the first
    // open of a screen compiles its QML from source: the board takes 160-240
    // ms on a 2.3 GHz Xeon core, several times that on the tablet's. Compiled
    // here, the open only creates it. One at a time, board first: Qt runs a
    // screen's own (synchronous) load on that same thread, so a screen opened
    // meanwhile waits for the compile in hand, and the board's never waits
    // for another. The held components keep the compiled types in the
    // engine's cache (Qt trims only types whose compiled unit nothing holds).
    // They are the app's children: closed mid-compile (AppLoad closes the app
    // when its backend stops, and xochitl's engine lives on), the app takes
    // them along, and a compile that finishes afterwards starts no other.
    readonly property var warmScreenFiles: ["BoardScreen.qml", "SeekScreen.qml", "GameReviewScreen.qml"]
    property var warmScreens: []
    function warmNextScreen() {
        if (root.warmScreens.length >= root.warmScreenFiles.length) return
        var component = Qt.createComponent(root.warmScreenFiles[root.warmScreens.length], Component.Asynchronous, root)
        root.warmScreens = root.warmScreens.concat([component])
        if (component.status !== Component.Loading) {
            root.warmNextScreen()
            return
        }
        component.statusChanged.connect(function() {
            if (component.status !== Component.Loading) root.warmNextScreen()
        })
    }
    Timer {
        id: screenWarmUp
        objectName: "screenWarmUp"
        // Home's own load and first frame go first.
        interval: 1500
        onTriggered: root.warmNextScreen()
    }
    // Home, compiled the same way before it is first wanted: while the saved
    // sign-in is checked (a request to Lichess, longer than Home's compile),
    // or while someone signs in. TokenVerified then only creates Home, and
    // its load waits at most for the rest of a compile in hand. With no saved
    // sign-in, AuthenticationRequired comes with the backend's first messages
    // (18 ms after the app in the AppLoad emulator), so by the time this runs
    // the sign-in screen has loaded and does not wait behind Home.
    property var warmHome: null
    Timer {
        id: homeWarmUp
        objectName: "homeWarmUp"
        interval: 100
        running: true
        onTriggered: {
            if (!root.hasToken && !root.warmHome)
                root.warmHome = Qt.createComponent("HomeScreen.qml", Component.Asynchronous, root)
        }
    }

    Loader {
        id: screenLoader
        objectName: "screenLoader"
        // Sits below the persistent top bar so no screen underlaps it.
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        source: "StartupScreen.qml"
        onSourceChanged: {
            variationRecoveryDialog.visible = false
            // The stream that dropped was the board's, which is gone now.
            root.gameStreamDown = false
            root.cancelPendingReview()
            root.heldEventPairing = null
            if (String(source).endsWith("HomeScreen.qml")) root.awayChallengeIds = []
            var previousGameId = root.selectedGameId
            root.selectedGameId = ""
            // A match here is the handoff from Board into Review.
            if (previousGameId !== root.reviewBoardGameId) {
                root.releaseReviewBoard(root.reviewBoardGameId)
                if (previousGameId) root.sendToBackend({type: "LeaveGame", game_id: previousGameId})
            }
            if (root.pendingInvitation && root.pendingInvitation.openOnSuccess) {
                root.pendingInvitation = Object.assign({}, root.pendingInvitation, {openOnSuccess: false})
            }
        }
        onLoaded: {
            if (item.hasOwnProperty("cloudEvaluationCoolingDown")) {
                item.cloudEvaluationCoolingDown = Qt.binding(function() { return cloudCooldown.running })
                item.cloudEvaluationCooldownMessage = Qt.binding(function() { return cloudCooldown.message })
                item.openingExplorerCoolingDown = Qt.binding(function() { return openingCooldown.running })
                item.openingExplorerCooldownMessage = Qt.binding(function() { return openingCooldown.message })
                var visit = root.reviewReturnVisit
                item.returnToGameHistory = function() { root.returnToGameHistory(visit) }
            }
            if (item.hasOwnProperty("qrSignInAvailable")) {
                item.qrSignInAvailable = root.qrSignInAvailable
            }
            if (item.hasOwnProperty("historyRetryAt")) {
                item.historyRetryAt = Qt.binding(function() { return root.historyRetryAt })
                item.historyCooldownMessage = Qt.binding(function() { return historyCooldown.message })
            }
            if (item.hasOwnProperty("signInCoolingDown")) {
                item.signInCoolingDown = Qt.binding(function() { return signInCooldown.running })
            }
            if (item.hasOwnProperty("signInCooldownMessage")) {
                item.signInCooldownMessage = Qt.binding(function() { return signInCooldown.message })
            }
            if (item.hasOwnProperty("readState")) {
                // The first page's mini boards are built as the games are
                // restored: in the chosen colours and pieces, not in the
                // defaults and then redrawn when these arrive below.
                ;["darkMode", "boardTheme", "pieceSet", "highlightLastMove"].forEach(function(name) {
                    if (item.hasOwnProperty(name)) item[name] = root[name]
                })
                item.readState = homeReadState
                item.restoreReadWaits(root.speedRatings, root.pendingInvitation ? root.pendingInvitation.challengeId : "")
            }
            root.readDueRatings()
            if (item.hasOwnProperty("backendSender")) {
                item.backendSender = root.sendToBackend
            }
            if (item.hasOwnProperty("showSignIn")) {
                item.showSignIn = root.requireAuthentication
            }
            if (item.hasOwnProperty("navigateTo")) {
                item.navigateTo = root.navigateTo
            }
            if (item.hasOwnProperty("refreshWindow")) {
                item.refreshWindow = root.refreshWindow
            }
            if (item.hasOwnProperty("darkMode")) {
                item.darkMode = root.darkMode
            }
            if (item.hasOwnProperty("username")) {
                item.username = root.username
            }
            if (item.hasOwnProperty("toggleDarkMode")) {
                item.toggleDarkMode = root.toggleDarkMode
            }
            if (item.hasOwnProperty("saveError")) {
                item.saveError = Qt.binding(function() { return root.settingsSaveError })
                if (item.hasOwnProperty("saveRefusals"))
                    item.saveRefusals = Qt.binding(function() { return root.settingsSaveRefusals })
                item.dismissSaveError = function() { root.settingsSaveError = "" }
            }
            if (item.hasOwnProperty("autoQueen")) {
                item.autoQueen = root.autoQueen
            }
            if (item.hasOwnProperty("setAutoQueen")) {
                item.setAutoQueen = root.setAutoQueen
            }
            if (item.hasOwnProperty("confirmMoves")) {
                item.confirmMoves = root.confirmMoves
            }
            if (item.hasOwnProperty("setConfirmMoves")) {
                item.setConfirmMoves = root.setConfirmMoves
            }
            if (item.hasOwnProperty("minimalHighlights")) {
                item.minimalHighlights = root.minimalHighlights
            }
            if (item.hasOwnProperty("setMinimalHighlights")) {
                item.setMinimalHighlights = root.setMinimalHighlights
            }
            if (item.hasOwnProperty("premovesEnabled")) {
                item.premovesEnabled = root.premovesEnabled
            }
            if (item.hasOwnProperty("setPremovesEnabled")) {
                item.setPremovesEnabled = root.setPremovesEnabled
            }
            if (item.hasOwnProperty("liveClockEnabled")) {
                item.liveClockEnabled = root.liveClockEnabled
            }
            if (item.hasOwnProperty("setLiveClockEnabled")) {
                item.setLiveClockEnabled = root.setLiveClockEnabled
            }
            if (item.hasOwnProperty("boardTheme")) {
                item.boardTheme = root.boardTheme
            }
            if (item.hasOwnProperty("setBoardTheme")) {
                item.setBoardTheme = root.setBoardTheme
            }
            if (item.hasOwnProperty("pieceSet")) {
                item.pieceSet = root.pieceSet
            }
            if (item.hasOwnProperty("setPieceSet")) {
                item.setPieceSet = root.setPieceSet
            }
            if (item.hasOwnProperty("showCoordinates")) {
                item.showCoordinates = root.showCoordinates
            }
            if (item.hasOwnProperty("setShowCoordinates")) {
                item.setShowCoordinates = root.setShowCoordinates
            }
            if (item.hasOwnProperty("showCapturedPieces")) {
                item.showCapturedPieces = root.showCapturedPieces
            }
            if (item.hasOwnProperty("setShowCapturedPieces")) {
                item.setShowCapturedPieces = root.setShowCapturedPieces
            }
            if (item.hasOwnProperty("highlightLastMove")) {
                item.highlightLastMove = root.highlightLastMove
            }
            if (item.hasOwnProperty("setHighlightLastMove")) {
                item.setHighlightLastMove = root.setHighlightLastMove
            }
            if (item.hasOwnProperty("confirmResign")) {
                item.confirmResign = root.confirmResign
            }
            if (item.hasOwnProperty("setConfirmResign")) {
                item.setConfirmResign = root.setConfirmResign
            }
            if (item.hasOwnProperty("moves")) {
                item.moves = root.reviewMoves
            }
            if (item.hasOwnProperty("initialInCheck")) {
                item.initialInCheck = root.reviewInitialInCheck
            }
            if (item.hasOwnProperty("fens")) {
                item.fens = root.reviewFens
            }
            if (item.hasOwnProperty("clockMs")) {
                item.clockMs = root.reviewClockMs
            }
            if (item.hasOwnProperty("analysis")) {
                item.analysis = root.reviewAnalysis
            }
            if (item.hasOwnProperty("game")) {
                item.game = root.reviewGame
            }
            if (item.hasOwnProperty("reviewRequestId")) {
                item.reviewRequestId = root.reviewRequestId
            }
            if (item.hasOwnProperty("selectGameForReview")) {
                item.selectGameForReview = root.selectGameForReview
            }
            if (item.hasOwnProperty("openGameReview")) {
                item.openGameReview = root.openGameReview
            }
            if (item.hasOwnProperty("cancelGameReview")) {
                item.cancelGameReview = root.cancelPendingReview
            }
            if (item.hasOwnProperty("openPgnExport")) {
                item.openPgnExport = root.openPgnExport
            }
            if (item.hasOwnProperty("nextRequestId")) {
                item.nextRequestId = root.nextRequestId
            }
            if (item.hasOwnProperty("openingReview")) {
                item.openingReview = Qt.binding(function() { return root.pendingReview !== null })
            }
            if (item.hasOwnProperty("gameExportCoolingDown")) {
                item.gameExportCoolingDown = Qt.binding(function() { return gameExportCooldown.running })
            }
            if (item.hasOwnProperty("retainedReviewAvailable")) {
                item.retainedReviewAvailable = Qt.binding(function() {
                    var candidate = root.reviewRetryCandidate
                    return root.hasToken && !!candidate && candidate.archiveRetained &&
                        candidate.gameId === root.selectedGameId
                })
            }
            if (item.hasOwnProperty("matchCreationCoolingDown")) {
                item.matchCreationCoolingDown = Qt.binding(function() { return matchCreationCooldown.running })
                item.matchCreationUnavailable = Qt.binding(function() { return matchCreationCooldown.unavailable })
                item.challengeCreationCoolingDown = Qt.binding(function() { return challengeCreationCooldown.running })
                item.seeksAndComputerCoolingDown = Qt.binding(function() { return seeksAndComputerCooldown.running })
                item.challengesAndLinksCoolingDown = Qt.binding(function() { return challengesAndLinksCooldown.running })
            }
            if (item.hasOwnProperty("challengeListUnreadable")) {
                item.challengeListUnreadable = Qt.binding(function() { return root.challengeListUnreadable })
            }
            if (item.hasOwnProperty("speedRatings")) {
                item.speedRatings = Qt.binding(function() { return root.speedRatings })
            }
            if (item.hasOwnProperty("accountOngoingGames")) {
                item.accountOngoingGames = Qt.binding(function() { return root.accountOngoingGames })
            }
            if (item.hasOwnProperty("chatMemory")) {
                item.chatMemory = root.chatMemory
            }
            if (item.hasOwnProperty("openGame")) {
                item.openGame = root.openGame
            }
            if (item.hasOwnProperty("rematchOffers")) {
                item.rematchOffers = Qt.binding(function() { return root.rematchOffers })
                item.acceptingInvitationId = Qt.binding(function() {
                    return root.pendingInvitation && root.pendingInvitation.action === "accept"
                        ? root.pendingInvitation.challengeId : ""
                })
                item.challengeRepliesWaiting = Qt.binding(function() { return root.challengeReplyWait().length > 0 })
                item.challengeReplyWaitText = Qt.binding(function() { return root.challengeReplyWait() })
                // Null once sent, else why not: {message, waits}, where a wait
                // lasts as long as challengeReplyWait names one.
                item.acceptRematchOffer = function(id) {
                    if (challengeActionCooldown.running || root.pendingInvitation)
                        return {waits: true, message: root.challengeReplyWait()}
                    if (!root.respondToChallenge("accept", id))
                        return {waits: false, message: "Lichess could not accept the rematch."}
                    return null
                }
            }
            if (item.hasOwnProperty("respondToChallenge")) {
                item.respondToChallenge = root.respondToChallenge
                item.pendingInvitation = Qt.binding(function() { return root.pendingInvitation })
                item.challengeActionCoolingDown = Qt.binding(function() { return challengeActionCooldown.running })
                item.challengeActionUnavailable = Qt.binding(function() { return challengeActionCooldown.unavailable })
                item.challengeDetailsCoolingDown = Qt.binding(function() { return challengeDetailsCooldown.running })
                item.challengeDetailsLimited = Qt.binding(function() { return challengeDetailsCooldown.limited })
                item.challengeListCoolingDown = Qt.binding(function() { return challengeListCooldown.running })
                item.challengeRetryPending = Qt.binding(function() { return root.challengeRetryPending })
                item.challengesLoading = Qt.binding(function() { return root.challengesLoading })
                item.challengeCooldownMessage = Qt.binding(function() { return challengeListCooldown.message })
            }
            if (item.hasOwnProperty("requestedGameId")) {
                item.requestedGameId = Qt.binding(function() { return root.selectedGameId })
            }
            if (item.hasOwnProperty("moveSubmissionCoolingDown")) {
                item.moveSubmissionCoolingDown = Qt.binding(function() { return moveSubmissionCooldown.running })
                item.moveSubmissionUnavailable = Qt.binding(function() { return moveSubmissionCooldown.unavailable })
            }
            if (item.hasOwnProperty("gameActionCoolingDown")) {
                item.gameActionCoolingDown = Qt.binding(function() { return gameActionCooldown.running })
                item.gameActionUnavailable = Qt.binding(function() { return gameActionCooldown.unavailable })
            }
            if (item.hasOwnProperty("chatCoolingDown")) {
                item.chatCoolingDown = Qt.binding(function() { return chatCooldown.running })
                item.chatUnavailable = Qt.binding(function() { return chatCooldown.unavailable })
            }
            // After backendSender: Home's opening refresh clears its notices.
            if (root.invitationFailure && item.hasOwnProperty("actionError")) {
                item.actionError = root.invitationFailure
                item.actionErrorChallengeId = root.invitationFailureId
                root.invitationFailure = ""
                root.invitationFailureId = ""
            }
            root.makeDueReread()
        }
    }

    // Screens declare what the top bar shows: `navigationTitle`, and for a
    // way out, `navigationBackLabel` (the destination) plus `navigateBack()`,
    // which runs the screen's own exit (Seek cancels its search, Review closes
    // its session). A shared target table would miss that cleanup.
    function navigateBack() {
        var view = screenLoader.item
        if (view && view.navigationBackLabel && typeof view.navigateBack === "function") view.navigateBack()
    }

    // Persistent bar above the Loader. The host closes any fullscreen AppLoad app
    // via its own swipe-down-from-top-edge gesture (see
    // docs/remarkable-appload-platform-notes.md); `close`/`unloading` above stay
    // because the host still looks them up on the root.
    TopBar {
        id: topBar
        objectName: "connectivityBar"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        // Held back until the saved sign-in has a result (Home or sign-in).
        // Startup carries its own status and ways on, even after a failed
        // check; a probe reporting the connection mid-check (token-only
        // sign-in) would only add a partial refresh over it.
        visible: root.authenticationState !== "checking"
        height: visible ? theme.topBarHeight : 0
        z: 1000
        darkMode: root.darkMode
        readonly property var currentScreen: screenLoader.item
        readonly property string challengeShortcutLabel: root.hasToken && currentScreen
            ? currentScreen.challengeShortcutLabel || "" : ""
        title: currentScreen && currentScreen.navigationTitle ? currentScreen.navigationTitle : ""
        backLabel: currentScreen && currentScreen.navigationBackLabel ? currentScreen.navigationBackLabel : ""
        account: root.hasToken ? root.username : ""
        showAccount: !currentScreen || currentScreen.navigationShowsAccount !== false
        connectivityKnown: root.connectivityKnown
        online: root.online
        connectivityText: root.connectivityLabel(actionsShown)
        actionsShown: challengeShortcut.visible || variationRecovery.visible || eventPairingShortcut.visible ||
            awayChallengeShortcut.visible
        onBackClicked: root.navigateBack()

        AppButton {
            id: variationRecovery
            objectName: "variationRecoveryButton"
            compact: true
            topInset: theme.spacingXs / 2
            bottomInset: theme.spacingXs / 2
            highlighted: true
            // An event's game waits for no one (its first move is timed),
            // nor a challenger, and the bar has no room for two beside a
            // title on 954 px.
            visible: root.hasToken && (root.openingVariationDraft || !!root.recoverableVariationDraft) &&
                (!screenLoader.item || !screenLoader.item.hasOwnProperty("rememberVariationDraft")) &&
                !root.screenKeepsPlayer && !eventPairingShortcut.visible && !awayChallengeShortcut.visible
            enabled: root.canReopenVariationDraft
            text: root.openingVariationDraft ? "Opening draft…"
                : gameExportCooldown.running ? "Draft retry available shortly"
                : root.recoverableVariationGames.length > 1
                ? "Unsaved variations (" + root.recoverableVariationGames.length + ")"
                : "Unsaved variations · Reopen"
            onClicked: {
                if (root.recoverableVariationGames.length > 1) variationRecoveryDialog.visible = true
                else if (root.recoverableVariationDraft) root.reopenVariationDraft(root.recoverableVariationDraft.gameId)
            }
        }

        // Use the fixed bar to keep Home's page in view. A new row would
        // resize the pager, and opening the invitation automatically would move it.
        AppButton {
            id: challengeShortcut
            objectName: "homeChallengeShortcut"
            compact: true
            topInset: theme.spacingXs / 2
            bottomInset: theme.spacingXs / 2
            highlighted: true
            visible: text.length > 0
            text: topBar.challengeShortcutLabel
            onClicked: if (visible) screenLoader.item.showOffscreenChallenge()
        }

        // An event's game paired while another screen shows (see
        // noteAwayEventPairing). Home lists it; the event's last board
        // follows it, at once or once its finish shows (heldEventPairing);
        // a real-time board still in play keeps the player, as for drafts.
        // A correspondence board or another game's finished board offers it.
        AppButton {
            id: eventPairingShortcut
            objectName: "eventPairingShortcut"
            compact: true
            topInset: theme.spacingXs / 2
            bottomInset: theme.spacingXs / 2
            highlighted: true
            visible: root.hasToken && !!root.awayEventPairing &&
                !String(screenLoader.source).endsWith("HomeScreen.qml") && !root.screenKeepsPlayer &&
                !(root.heldEventPairing && root.heldEventPairing.msg.game_id === root.awayEventPairing.gameId)
            text: root.awayEventPairing && root.awayEventPairing.event === "swiss"
                ? "Swiss game started · Play" : "Arena game started · Play"
            // Fresh from a board, as Next game and a followed pairing open theirs.
            onClicked: if (visible) root.openGame(root.awayEventPairing.gameId, true)
        }

        // Invitations that came while another screen showed (see
        // noteIncomingChallenges), shown by Home. Not on a real-time board
        // still in play, nor while New game waits on its own; an event's
        // game, already started, goes first.
        AppButton {
            id: awayChallengeShortcut
            objectName: "awayChallengeShortcut"
            compact: true
            topInset: theme.spacingXs / 2
            bottomInset: theme.spacingXs / 2
            highlighted: true
            // Home holds none: opening it, or a list read while it shows,
            // empties awayChallengeIds.
            visible: root.hasToken && root.awayChallengeIds.length > 0 && !root.screenKeepsPlayer &&
                !root.newGameBusy && !eventPairingShortcut.visible
            text: root.awayChallengeIds.length === 1 ? "New challenge · View"
                : root.awayChallengeIds.length + " new challenges · View"
            onClicked: if (visible) root.navigateTo("HomeScreen.qml")
        }
    }
}

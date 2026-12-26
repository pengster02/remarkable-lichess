import QtQuick 2.9
import "SeekMemory.js" as SeekMemory
import "SteadyClock.js" as SteadyClock

Rectangle {
    id: homeScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: homeScreen.darkMode }
    ChessDisplay { id: chessDisplay }
    property var backendSender
    property var navigateTo
    property var nextRequestId
    property var openGame: function() {}
    property var respondToChallenge
    property bool darkMode: false
    property bool liveClockEnabled: true
    // Board settings, pushed by main.qml like on every board screen, so game
    // thumbnails match the live board's palette, pieces and last-move marking.
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    property bool highlightLastMove: true
    readonly property var navigationActions: [
        {name: "homeNewGame", label: "New game", screen: "SeekScreen.qml", primary: true},
        {name: "homeGameHistory", label: "History", screen: "GameHistoryScreen.qml", primary: false},
        {name: "homeSettings", label: "Settings", screen: "SettingsScreen.qml", primary: false}
    ]
    // Every now-playing game, not just one -- replaces the old singular
    // resumableGameId, which silently dropped every game past the first for
    // anyone with more than one correspondence game going (see protocol.rs's
    // HomeState/OngoingGameSummary).
    property var ongoingGames: []
    CardIds { id: gameCardIds; rows: homeScreen.ongoingGames; idField: "game_id" }
    // Update deadlines separately from the rows. Recreating buttons interrupts
    // taps, while one timer per row wakes independently for the same snapshot.
    // Real-time clocks share the map (marked realtime) and the one timer.
    property var correspondenceClocks: ({})
    // Clock times come from SteadyClock: readings and receipts alike.
    property double correspondenceNowMs: SteadyClock.now()
    readonly property double nextCorrespondenceRefreshMs: {
        var next = Infinity
        for (var i = 0; i < homeScreen.ongoingGames.length; ++i) {
            var gameId = homeScreen.ongoingGames[i].game_id
            var clock = homeScreen.correspondenceClocks[gameId]
            var remaining = homeScreen.clockRemainingMs(gameId)
            if (!clock || clock.running === false || !(remaining > 0)) continue
            if (clock.realtime) {
                next = Math.min(next, homeScreen.nextRealtimeTickMs(remaining))
            } else {
                var displayMs = Math.ceil(remaining / 1000) * 1000
                next = Math.min(next, chessDisplay.nextCorrespondenceTickMs(displayMs) - (displayMs - remaining))
            }
        }
        return isFinite(next) ? Math.max(1, next) : 0
    }
    property var ratings: []
    property var pendingChallenges: []
    CardIds { id: challengeCardIds; rows: homeScreen.pendingChallenges; idField: "id" }
    // Challenges the account sent that are still open on Lichess, which
    // Withdraw takes back (lila's cancel, as its challenge menu's Cancel).
    property var sentChallenges: []
    CardIds { id: sentChallengeCardIds; rows: homeScreen.sentChallenges; idField: "id" }
    readonly property bool withdrawingChallenge: pendingChallengeAction === "withdraw"
    readonly property real offscreenChallengeY: {
        if (pendingChallenges.length === 0) return -1
        var top = homePager.contentY
        var bottom = top + homePager.visiblePageHeight
        var tolerance = homePager.positionTolerance
        for (var index = 0; index < challengesSection.children.length; ++index) {
            var row = challengesSection.children[index]
            if (!row.modelData || !row.visible || row.height <= 0) continue
            var y = challengesSection.y + row.y
            if (y < top - tolerance || y + row.height > bottom + tolerance) return y
        }
        return -1
    }
    readonly property string challengeShortcutLabel: offscreenChallengeY < 0 ? ""
        : pendingChallenges.length === 1 ? "1 challenge" : pendingChallenges.length + " challenges"
    // Pushed down from main.qml's root state, same pattern as darkMode --
    // set once from TokenVerified's own username field, which used to be
    // parsed there and then never stored or shown anywhere in the UI at all.
    property string username: ""
    // First HomeState hasn't arrived yet -- without this, a fresh login shows a
    // fully empty Home (no ratings/games/challenges rendered, nothing telling
    // the user anything is even happening) indistinguishable from "you have
    // nothing going on", which isn't true, it just hasn't loaded yet.
    property bool loadedOnce: false
    property int homeRequestId: 0
    property int ratingsRequestId: 0
    property string ratingsNotice: ""
    property bool ratingsLoadPending: false
    property bool ratingsRefreshQueued: false
    // The saved wait lasts through automatic recovery. The timer stops early,
    // and parsing notice text would couple retry behavior to copy.
    readonly property bool ratingsRetryOffered: ratingsNotice.length > 0 && !readState.ratingsWait
    readonly property bool ratingsRefreshBlocked: ratingsLoadPending || ratingsRetryDelay.running
    readonly property bool canRetryRatings: ratingsRetryOffered && !ratingsRefreshBlocked &&
        !!homeScreen.backendSender && !!homeScreen.nextRequestId
    property bool gamesLoadPending: false
    property bool displayingGamesCache: false
    property bool gamesRefreshQueued: false
    property HomeReadState readState: localReadState
    readonly property bool canRefreshGames: !!homeScreen.backendSender && !!homeScreen.nextRequestId &&
        !homeScreen.gamesLoadPending && !homeScreen.gamesRefreshQueued && !gameRetryDelay.running
    // Hide finished IDs until a later read confirms removal. Waiting for GET
    // keeps a dead Resume button, and removing only the row lets GET restore it.
    property var finishedGameIds: []
    property bool connectivityKnown: false
    property bool online: false
    property var wifiConnected: null
    property string connectionMessage: ""
    property string loadError: ""
    // A failed read makes the remaining cards stale. A cooldown misses
    // ordinary outages, and a separate flag can outlive a successful refresh.
    readonly property bool showingLastLoadedGames: loadError.length > 0 && ongoingGames.length > 0
    // Lichess lists at most 50 ongoing games (lila's apiNowPlaying caps "nb",
    // and the backend asks for that many), so a full list counts as "50+".
    readonly property int lichessPlayingLimit: 50
    readonly property string gamesCount: ongoingGames.length >= lichessPlayingLimit ? lichessPlayingLimit + "+" :
        ongoingGames.length > 0 ? String(ongoingGames.length) : ""
    // From the newest read (HomeState.more_on_lichess, unlisted_my_turn): a
    // full list may leave games out, and the backend counts those on your
    // move from Lichess's own count over every game. A games wait keeps both
    // with its rows, as does the list last read that a Home opened again
    // starts from; a cached list says neither, so leaves them as they are.
    property bool moreGamesOnLichess: false
    property int unlistedMyTurn: 0
    // A game row's thumbnail squares and pieces, three quarters of the row's
    // cost, are built only once the row reaches the page shown (and then
    // kept, see HomeGameRow.boardBuilt): a list of 50 games (Lichess's most)
    // fills in about what its first page costs, a read and a Home opened
    // again alike (that one builds its rows before its first frame, see
    // restoreReadWaits), and a page turn builds what it shows. An unbuilt
    // thumbnail keeps its size, so no page moves when one is built. As many
    // rows as a page could hold are built with the row; the others wait for
    // their place (a new row sits at 0 until its column places it). False
    // builds every board with its row.
    property bool boardsByPage: true
    readonly property real boardsDueThrough: boardsByPage ? homePager.contentY + homePager.pageHeight : Infinity
    readonly property int boardsOnAPage: Math.ceil(homePager.pageHeight / (theme.homeMiniBoardSize + theme.spacingXs * 3)) + 1
    readonly property string unlistedGamesText: unlistedMyTurn > 0
        ? "Lichess lists " + lichessPlayingLimit + " games at a time: " + unlistedMyTurn +
          (unlistedMyTurn === 1 ? " more game on your move is" : " more games on your move are") + " not shown."
        : moreGamesOnLichess ? "Lichess lists " + lichessPlayingLimit + " games at a time, so some may not be shown."
        : ""
    property string challengesError: ""
    // Either list, invitations or what the account sent, still on screen.
    readonly property bool listingChallenges: pendingChallenges.length > 0 || sentChallenges.length > 0
    readonly property bool showingLastLoadedChallenges: challengesError.length > 0 && listingChallenges
    property bool challengesRetryable: true
    property bool challengeListCoolingDown: false
    property bool challengeRetryPending: false
    property bool challengesLoading: false
    property string challengeCooldownMessage: ""
    readonly property bool challengeRefreshPaused: challengesRetryable && challengeListCoolingDown
    readonly property bool challengeRefreshInFlight: challengeRetryPending || challengesLoading
    property string actionError: ""
    // The challenge a failed answer or withdrawal was for. Lichess may have
    // carried it out though its reply was lost: its own event then takes the
    // row, and with it the card's "Try again".
    property string actionErrorChallengeId: ""
    onActionErrorChanged: if (actionError.length === 0) actionErrorChallengeId = ""
    // The challenge answered from a row Home listed, until its reply.
    property string answeredListedId: ""
    property var pendingInvitation: null
    property bool challengeActionCoolingDown: false
    property bool challengeActionUnavailable: false
    property bool challengeDetailsCoolingDown: false
    property bool challengeDetailsLimited: false
    readonly property bool canRespondToChallenge: !pendingInvitation && !challengeActionCoolingDown
    readonly property string pendingChallengeId: pendingInvitation ? pendingInvitation.challengeId : ""
    readonly property string pendingChallengeAction: pendingInvitation ? pendingInvitation.action : ""

    onBackendSenderChanged: homeScreen.refresh(true)
    onNextRequestIdChanged: homeScreen.refresh(true)
    onVisibleChanged: if (homeScreen.visible) homeScreen.correspondenceNowMs = SteadyClock.now()
    onLiveClockEnabledChanged: if (homeScreen.liveClockEnabled) homeScreen.correspondenceNowMs = SteadyClock.now()

    HomeReadState { id: localReadState }

    // Coalesce events while a list is loading. Restarting every read can starve
    // the list, and a queue of every event repeats reads for the same snapshot.
    Timer {
        id: gameRefreshDelay
        objectName: "homeGamesRefreshDelay"
        interval: 250
        onTriggered: homeScreen.refreshGames(true)
    }
    // A read already in flight can predate the finish. Restarting it or
    // refreshing once per game would repeat profile reads during a burst.
    Timer {
        interval: 250
        running: homeScreen.ratingsRefreshQueued && !homeScreen.ratingsRefreshBlocked
        onTriggered: homeScreen.refreshRatings()
    }
    // Lichess marks a real-time invitation Offline once its challenger has
    // been away for 20 s (ChallengeApi.sweep) and leaves it out of its list
    // until they are back (setSeenAgain, for up to 3 hours), with nothing on
    // the event stream either way; accepting it anyway starts a game they
    // may never see. While one is listed, and for a few minutes after one
    // leaves without an answer from here (readState.challengeSweepLinger),
    // Home reads the list again now and then, as Lichess's own page
    // refreshes; an ordinary read shows nothing while it runs. An
    // opponent's rematch offer is left out: Lichess makes it up for the
    // event stream from the finished game, so the list never has it.
    readonly property var realTimeInvitationIds: homeScreen.pendingChallenges.filter(function(challenge) {
        return challenge.time_control === "clock" && !challenge.rematch_of
    }).map(function(challenge) { return challenge.id })
    readonly property bool realTimeInvitationListed: homeScreen.realTimeInvitationIds.length > 0
    // The real-time invitations listed before the last change, and the
    // invitations Lichess confirmed answering from here, which do not come
    // back. Only a list read from Lichess can show it leaving one out: a
    // cached list replays the backend's own removal after an event (a
    // cancel, a start, an answer from here arriving first).
    // One a read leaves out while its answer is under way waits on that
    // answer (readState.leftWhileAnsweringId), unless a read lists it again.
    property var listedRealTimeInvitationIds: []
    property var answeredInvitationIds: []
    property bool applyingReadChallengeList: false
    onRealTimeInvitationIdsChanged: {
        var listed = homeScreen.realTimeInvitationIds
        var answered = homeScreen.answeredInvitationIds
        var answering = homeScreen.pendingChallengeId
        var readState = homeScreen.readState
        var left = homeScreen.applyingReadChallengeList ? homeScreen.listedRealTimeInvitationIds.filter(function(id) {
            return listed.indexOf(id) === -1 && answered.indexOf(id) === -1
        }) : []
        homeScreen.listedRealTimeInvitationIds = listed
        if (homeScreen.applyingReadChallengeList && listed.indexOf(readState.leftWhileAnsweringId) !== -1)
            readState.leftWhileAnsweringId = ""
        if (answering && left.indexOf(answering) !== -1) readState.leftWhileAnsweringId = answering
        if (left.some(function(id) { return id !== answering })) readState.lingerChallengeSweep()
    }
    function noteAnsweredInvitation(id) {
        if (typeof id !== "string" || !id || answeredInvitationIds.indexOf(id) !== -1) return
        answeredInvitationIds = answeredInvitationIds.concat([id]).slice(-32)
    }
    Timer {
        objectName: "challengeSweepTimer"
        interval: 25000
        repeat: true
        running: homeScreen.visible && !homeScreen.challengeRefreshPaused &&
            homeScreen.challengesError.length === 0 && !homeScreen.pendingInvitation &&
            (homeScreen.realTimeInvitationListed || homeScreen.readState.challengeSweepLinger.running)
        onTriggered: homeScreen.refreshChallenges()
    }
    RequestCooldown {
        id: gameRetryDelay
        objectName: "homeGamesCooldown"
        onExpired: homeScreen.queueGamesRefresh()
    }
    RequestCooldown {
        id: ratingsRetryDelay
        objectName: "homeRatingsCooldown"
        onExpired: homeScreen.refreshRatings()
    }
    // The saved waits end Home's when their counts run out, which they
    // count alongside Home's own. A restored wait runs for as long as the
    // saved one can have left, so it ends with it, not before.
    Connections {
        target: homeScreen.readState.gamesHold
        function onExpired() {
            if (!gameRetryDelay.running) return
            gameRetryDelay.retryAt = 0
            homeScreen.queueGamesRefresh()
        }
    }
    Connections {
        target: homeScreen.readState.ratingsHold
        function onExpired() {
            if (!ratingsRetryDelay.running) return
            ratingsRetryDelay.retryAt = 0
            homeScreen.refreshRatings()
        }
    }
    ClockTickTimer {
        objectName: "homeClockTimer"
        interval: Math.max(1, homeScreen.nextCorrespondenceRefreshMs)
        running: homeScreen.visible && homeScreen.liveClockEnabled && homeScreen.nextCorrespondenceRefreshMs > 0
        onTicked: homeScreen.correspondenceNowMs = SteadyClock.now()
    }

    function clockRemainingMs(gameId) {
        var clock = homeScreen.correspondenceClocks[gameId]
        // An unmoved deadline orders games only: Lichess shows none.
        if (!clock || clock.unmoved) return null
        var elapsed = homeScreen.liveClockEnabled && clock.running !== false
            ? Math.max(0, homeScreen.correspondenceNowMs - clock.receivedAtMs) : 0
        return Math.max(0, clock.remainingMs - elapsed)
    }

    function correspondenceRemainingMs(gameId) {
        var clock = homeScreen.correspondenceClocks[gameId]
        return clock && !clock.realtime ? homeScreen.clockRemainingMs(gameId) : null
    }

    function correspondenceTimeLeftMs(gameId) {
        var remaining = homeScreen.correspondenceRemainingMs(gameId)
        return remaining === null ? null : Math.ceil(remaining / 1000) * 1000
    }

    // The account's real-time clock, in whole seconds like the deadline.
    function realtimeClockMs(gameId) {
        var clock = homeScreen.correspondenceClocks[gameId]
        return clock && clock.realtime ? Math.ceil(homeScreen.clockRemainingMs(gameId) / 1000) * 1000 : null
    }

    // The live board's cadence (every 10 s above a minute, every 5 s down to
    // 15 s, then every second), each wake landing where the shown second
    // changes. A per-second timer would repaint Home all game long.
    function nextRealtimeTickMs(remainingMs) {
        var toNextSecond = remainingMs % 1000 || 1000
        if (remainingMs <= 15000) return toNextSecond
        var boundary = remainingMs <= 60000 ? 15000 : 60000
        var cadence = remainingMs <= 60000 ? 5000 : 10000
        var toBoundary = toNextSecond + Math.max(0, Math.ceil((remainingMs - boundary) / 1000) - 1) * 1000
        return Math.min(toNextSecond + cadence - 1000, toBoundary)
    }

    function acceptsHomeReply(msg) {
        var expected = (msg.type === "HomeRatings" || msg.type === "HomeRatingsCached")
            ? homeScreen.ratingsRequestId : homeScreen.homeRequestId
        return expected > 0 && msg.request_id === expected
    }

    // A saved wait is shown until the saved one ends (see the Connections
    // above), which its own watch sees soon after a sleep. Home's runs for
    // the longest the saved one can have left: a deadline read on the wall
    // clock reads late after a set-back.
    // Otherwise Home starts from the games, ratings and challenges last
    // read (readState.lastGames and lastChallenges, main.qml's ratings),
    // shown as the backend's cached lists are until the reads land: those
    // lists, asked for as before (see refresh), would otherwise follow a
    // first frame that says "Loading your games…" and shows neither
    // ratings nor challenges. The games seen to finish come along even
    // with no game left, so a read that still lists one leaves it out.
    // A challenge whose answer is still on its way (answering, its id) is
    // left for Lichess's next list: until then the line under its section
    // says what was asked, as before the list was kept.
    function restoreReadWaits(lastRatings, answering) {
        var games = readState.gamesWait
        var last = readState.lastGames
        if (!games && last) {
            displayingGamesCache = true
            ongoingGames = last.games
            moreGamesOnLichess = last.moreOnLichess === true
            unlistedMyTurn = last.unlistedMyTurn > 0 ? last.unlistedMyTurn : 0
            correspondenceClocks = last.clocks
            correspondenceNowMs = SteadyClock.now()
            finishedGameIds = last.finished
        }
        if (games) {
            loadedOnce = true
            loadError = games.message
            ongoingGames = games.games
            moreGamesOnLichess = games.moreOnLichess === true
            unlistedMyTurn = games.unlistedMyTurn > 0 ? games.unlistedMyTurn : 0
            correspondenceClocks = games.clocks
            correspondenceNowMs = SteadyClock.now()
            finishedGameIds = games.finished
            if (readState.gamesHold.running) {
                gameRetryDelay.extend(Math.max(1, readState.gamesHold.longestLeft()))
                gamesRefreshQueued = true
            }
        }
        var savedRatings = readState.ratingsWait
        if (savedRatings) {
            ratings = savedRatings.ratings
            ratingsNotice = savedRatings.message
            if (readState.ratingsHold.running) ratingsRetryDelay.extend(Math.max(1, readState.ratingsHold.longestLeft()))
        } else if (Array.isArray(lastRatings) && lastRatings.length > 0) {
            ratings = lastRatings
        }
        var challenges = readState.lastChallenges
        if (challenges) {
            var notAnswered = function(challenge) { return !answering || !challenge || challenge.id !== answering }
            pendingChallenges = challenges.incoming.filter(notAnswered)
            sentChallenges = challenges.outgoing.filter(notAnswered)
        }
    }

    // The cause, then the one way on. A cause's own "Try again" would
    // double it, and Lichess's reasons may end without a period.
    function failedPostText(message) {
        var cause = (message || "Lichess did not post it.").replace(/\s*Try again[^.]*\.?\s*$/, "").trim()
        if (cause.length === 0) cause = "Lichess did not post it."
        if (!/[.!?]$/.test(cause)) cause += "."
        return cause + " Post it again from New game."
    }

    // opening: Home has just opened, rather than Refresh all asking.
    function refresh(opening) {
        if (!homeScreen.backendSender || !homeScreen.nextRequestId) return
        homeScreen.actionError = ""
        var skipRatings = opening === true && homeScreen.openingSkipsRatings()
        if (opening === true && !skipRatings && !homeScreen.ratingsRefreshBlocked)
            homeScreen.readState.noteOpeningRatingsRead(SteadyClock.now())
        // Restarting ratings wastes a profile read. Blocking Refresh all
        // would also delay games and invitations.
        // Games shown before a first read are a cached list (or the list
        // last read, which stands in for it): the backend's own replaces them.
        if (gameRetryDelay.running) {
            if (!skipRatings) homeScreen.refreshRatings()
        } else {
            homeScreen.refreshGames(homeScreen.ratingsRefreshBlocked || skipRatings, !homeScreen.loadedOnce &&
                                    (homeScreen.ongoingGames.length === 0 || homeScreen.displayingGamesCache))
        }
        if (homeScreen.challengesRetryable)
            homeScreen.backendSender({type: "RequestChallenges", replay_cached: true})
    }

    // Past the ratings reads its openings may make (HomeReadState), an
    // opening keeps the ratings last read, unless there are none to show,
    // their read failed, or a rated finish has been heard since.
    function openingSkipsRatings() {
        if (homeScreen.readState.openingRatingsReadAllowed(SteadyClock.now())) return false
        return homeScreen.ratings.length > 0 && homeScreen.ratingsNotice.length === 0 &&
            !homeScreen.readState.ratingsReadDue
    }

    function refreshRatings() {
        if (!homeScreen.nextRequestId || !homeScreen.backendSender || homeScreen.ratingsRefreshBlocked) return
        homeScreen.beginRatingsRead(homeScreen.nextRequestId())
        var request = {type: "RequestHomeRatings", request_id: homeScreen.ratingsRequestId}
        if (homeScreen.ratings.length === 0 && !homeScreen.ratingsNotice) request.replay_cached = true
        homeScreen.backendSender(request)
    }

    // Noted as due too, so the read is still made if Home closes first.
    function queueRatingsRefresh() {
        homeScreen.ratingsRefreshQueued = true
        homeScreen.readState.ratingsReadDue = true
    }

    function beginRatingsRead(requestId) {
        homeScreen.ratingsRefreshQueued = false
        homeScreen.ratingsRequestId = requestId
        homeScreen.ratingsLoadPending = true
    }

    function refreshGames(gamesOnly, replayCached) {
        if (!homeScreen.backendSender || !homeScreen.nextRequestId) return false
        if (gameRetryDelay.running) return false
        gameRefreshDelay.stop()
        homeScreen.gamesRefreshQueued = false
        homeScreen.gamesLoadPending = true
        homeScreen.homeRequestId = homeScreen.nextRequestId()
        var request = {type: "RequestHome", request_id: homeScreen.homeRequestId}
        if (replayCached) request.replay_cached = true
        if (gamesOnly) {
            request.games_only = true
        } else {
            if (!homeScreen.readState.gamesWait) homeScreen.loadedOnce = false
            homeScreen.connectivityKnown = false
            if (!homeScreen.showingLastLoadedGames && !homeScreen.readState.gamesWait) homeScreen.loadError = ""
            homeScreen.beginRatingsRead(homeScreen.homeRequestId)
        }
        homeScreen.backendSender(request)
        return true
    }

    function queueGamesRefresh() {
        homeScreen.gamesRefreshQueued = true
        if (!homeScreen.gamesLoadPending && !gameRetryDelay.running) gameRefreshDelay.start()
    }

    function refreshChallenges() {
        if (!homeScreen.challengesRetryable || homeScreen.challengeRefreshPaused || homeScreen.challengeRefreshInFlight) return
        homeScreen.backendSender({type: "RequestChallenges"})
    }

    function canAcceptChallenge(challenge) {
        var support = challenge ? challenge.board_supported : undefined
        return support !== false && (!homeScreen.challengeDetailsCoolingDown || support === true)
    }

    function listsChallenge(id) {
        var listed = function(challenge) { return challenge && challenge.id === id }
        return homeScreen.pendingChallenges.some(listed) || homeScreen.sentChallenges.some(listed)
    }

    function submitChallengeAction(action, challengeId) {
        if (!homeScreen.canRespondToChallenge || !homeScreen.respondToChallenge) return
        if (action === "accept" && !homeScreen.canAcceptChallenge(challengeCardIds.rowsById.get(challengeId))) return
        homeScreen.actionError = ""
        homeScreen.answeredListedId = homeScreen.listsChallenge(challengeId) ? challengeId : ""
        homeScreen.respondToChallenge(action, challengeId)
    }

    function showOffscreenChallenge() {
        if (homeScreen.offscreenChallengeY >= 0) homePager.moveTo(homeScreen.offscreenChallengeY)
    }

    function invitationTimeText(challenge) {
        var kind = challenge.time_control
        // Lichess's word, as on its challenge page and in Settings.
        if (kind === "unlimited") return "Unlimited"
        if (kind === "correspondence") {
            var days = challenge.days_per_turn
            if (typeof days !== "number" || days <= 0) return "Correspondence"
            return days === 1 ? "1 day per move" : days + " days per move"
        }
        if (kind !== "clock" && kind !== undefined && kind !== null) return "Time control unavailable"

        var limit = challenge.limit_seconds
        var increment = challenge.increment_seconds
        if (typeof limit !== "number" || limit < 0 || typeof increment !== "number" || increment < 0) {
            return kind === "clock" ? "Real-time" : "Time control unavailable"
        }
        // As Lichess's challenge page writes it ("1.5+3"), and as History
        // and New game do.
        return chessDisplay.clockLimitLabel(limit) + "+" + increment
    }

    // lila GameRule keys a challenger can set.
    readonly property var invitationRuleLabels: ({
        noAbort: "No abort",
        noRematch: "No rematch",
        noGiveTime: "No extra time",
        noClaimWin: "No win claims",
        noEarlyDraw: "No early draw"
    })

    function invitationDetails(challenge) {
        var details = [homeScreen.invitationTimeText(challenge)]
        // The side accepting gives you leads, as on Lichess.
        if (challenge.your_color === "white") details.unshift("You play White")
        else if (challenge.your_color === "black") details.unshift("You play Black")
        else if (challenge.your_color === "random") details.unshift("Random side")
        // The opponent's Rematch after a game reaches the account as an
        // invitation to the next one.
        if (typeof challenge.rematch_of === "string" && challenge.rematch_of.length > 0) details.unshift("Rematch")
        if (typeof challenge.rated === "boolean") details.push(challenge.rated ? "Rated" : "Casual")
        if (challenge.variant) details.push(chessDisplay.variantLabel(challenge.variant) || "Standard")
        // The rules the challenger set, which accepting agrees to.
        var rules = Array.isArray(challenge.rules) ? challenge.rules : []
        for (var i = 0; i < rules.length; ++i) {
            var label = homeScreen.invitationRuleLabels[rules[i]]
            if (typeof label === "string") details.push(label)
        }
        return details.join(" · ")
    }

    function connectivityLabel() {
        if (!homeScreen.connectivityKnown) return "Checking connection…"
        if (homeScreen.online) return "Online"
        if (homeScreen.wifiConnected === false) return "Offline — Wi-Fi disconnected"
        return "Offline — Lichess unreachable"
    }

    // A look queued as Home is let go still runs on Qt 6.12, up to its first
    // method call, which fails there (round 218): it returns first
    // (SeekScreen.discarded).
    property bool discarded: false
    Component.onDestruction: discarded = true

    // Where each card sat in the list after the last layout, keyed by its
    // section and card ID, as [top, height] (see noteCardMoves).
    property var cardPlaces: ({})
    // Where cards that left the list stood, kept from one look to the next
    // only while a card just made waits to be placed (see noteCardMoves).
    property var leftPlaces: []
    // Where Home's own controls outside the cards stood after the last
    // layout, keyed by name, as [top, height] (see noteCardMoves).
    property var controlPlaces: ({})
    function controlBlocks() {
        return [challengeListStatusCard, actionErrorCard, postedSeeksNotice, failedSeekNotice,
                ratingsRetryButton, refreshAllButton]
    }

    // After each layout, a card that moved or changed height (its Accept and
    // Decline sit at its foot) is guarded for a moment, and so is a card new
    // to the list that stands where another card was: in a layout that moved
    // one, or on a place a card left in the same change of the list. An
    // invitation arriving above, one its challenger cancelled, one replaced
    // by another, or a reordered game list would otherwise hand a finger's
    // tap aimed at one card to the next: Accept on a challenge from someone
    // else, or the wrong game opened. A first fill, a page turn, or a card
    // added below the others moves no card, so those cards take taps at
    // once, unless one reaches into where a control below it stood (below).
    // A control of Home's own that went or moved counts as a card that
    // left: the challenge list's failure card goes as the list answers, and
    // a sent challenge's Withdraw stood where its Retry had (round 221); the
    // failure card going moves a failed action's note up, and a sent
    // challenge listed in that answer stood where its Dismiss had; sent
    // challenges listed above New game's failed-seek notice push it down,
    // and one's Withdraw stood where its Dismiss had (round 222). Only a
    // card on such a place is guarded, however little of it: a finger on
    // the place's edge lands on the card. Cards arriving above Refresh all
    // push it down, so a first invitation, a first game or the first fill
    // of the games list that reaches into where it stood (on the landscape
    // canvas, and wherever a game card is taller than the gap) takes no tap
    // for a moment; one that stops short of it answers at once.
    // A card left in one read and another arriving in a later one are two
    // changes the panel shows in turn: the second is not guarded. Each press
    // on a card runs this first too: queued after a layout, the look could
    // otherwise come after a press Qt handles before it (round 215).
    // (HomeChallengeRow's moveGuarded says which presses it voids.)
    function noteCardMoves() {
        if (homeScreen.discarded) return
        var places = {}
        var moved = false
        var fresh = []
        var unplaced = false
        var sections = [challengesSection, sentChallengesSection, gamesSection]
        for (var s = 0; s < sections.length; ++s) {
            var section = sections[s]
            for (var i = 0; i < section.children.length; ++i) {
                var card = section.children[i]
                if (card.cardId === undefined || card.armMoveGuard === undefined || !card.visible) continue
                // Each section opens with its heading, so a card at its top
                // is one the section has yet to place (newer Qt can report
                // a layout before it places a card just made): it counts
                // once placed.
                if (card.y < 0.5) {
                    unplaced = true
                    continue
                }
                var key = section.objectName + "/" + card.cardId
                var place = [section.y + card.y, card.height]
                places[key] = place
                var was = homeScreen.cardPlaces[key]
                if (was === undefined) fresh.push({card: card, place: place})
                else if (Math.abs(was[0] - place[0]) > 0.5 || Math.abs(was[1] - place[1]) > 0.5) {
                    card.armMoveGuard()
                    moved = true
                }
            }
        }
        // A card that left, and one just made that stands, or will stand,
        // where it was: the new one may be placed only at a later look.
        var left = homeScreen.leftPlaces.slice()
        for (var gone in homeScreen.cardPlaces)
            if (places[gone] === undefined) left.push(homeScreen.cardPlaces[gone])
        var controls = homeScreen.controlBlocks()
        var controlPlaces = {}
        for (var c = 0; c < controls.length; ++c) {
            var block = controls[c]
            if (block.visible && block.height > 0)
                controlPlaces[block.objectName] = [block.mapToItem(contentColumn, 0, 0).y, block.height]
        }
        for (var name in homeScreen.controlPlaces)
            if (controlPlaces[name] === undefined) left.push(homeScreen.controlPlaces[name])
        for (var kept in homeScreen.controlPlaces) {
            var then = homeScreen.controlPlaces[kept]
            var now = controlPlaces[kept]
            if (now !== undefined && (Math.abs(then[0] - now[0]) > 0.5 || Math.abs(then[1] - now[1]) > 0.5))
                left.push(then)
        }
        homeScreen.controlPlaces = controlPlaces
        homeScreen.leftPlaces = unplaced ? left : []
        for (var f = 0; f < fresh.length; ++f) {
            var at = fresh[f].place
            var onALeftPlace = left.some(function(spot) {
                return at[0] < spot[0] + spot[1] - 0.5 && spot[0] < at[0] + at[1] - 0.5
            })
            if (moved || onALeftPlace) fresh[f].card.armMoveGuard()
        }
        homeScreen.cardPlaces = places
    }
    // Run once the layout under way has settled: a section's own layout can
    // move the list's, and the list's comes in the same pass.
    function scheduleCardMoveCheck() { Qt.callLater(homeScreen.noteCardMoves) }

    function pageRows() {
        var rows = []
        for (var index = 0; index < contentColumn.children.length; ++index) {
            var item = contentColumn.children[index]
            if (!item.visible || item.height <= 0) continue
            if (!item.pagedSection) {
                rows.push(item)
                continue
            }

            // Keep the heading with the first entry and page every entry on its
            // own. Whole-section or fixed-count paging splits long lists.
            var first = rows.length
            var headingSeen = false
            for (var childIndex = 0; childIndex < item.children.length; ++childIndex) {
                var child = item.children[childIndex]
                if (!child.visible || child.height <= 0) continue
                if (!headingSeen) {
                    headingSeen = true
                    continue
                }
                var childTop = item.y + child.y
                var top = rows.length > first ? childTop : item.y
                rows.push({y: top, height: childTop + child.height - top, visible: true})
            }
            if (rows.length === first) rows.push(item)
        }
        return rows
    }

    // The top bar names the app and the account, so Home opens on its
    // actions: one row with New game first and widest, filled, then the two
    // secondary destinations. Keeping all three outside the pager keeps them
    // reachable from every page; a first-page menu requires paging back. A
    // second row for History and Settings would cost the games list a row.
    readonly property string navigationTitle: "Lichess"

    Item {
        id: homeHeader
        objectName: "homeHeader"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: theme.pageTopMargin
        anchors.leftMargin: theme.pageSideMargin
        anchors.rightMargin: theme.pageSideMargin
        height: Math.max(newGameButton.height, secondaryNavigation.height)

        AppButton {
            id: newGameButton
            readonly property var destination: homeScreen.navigationActions.find(function(action) { return action.primary })
            objectName: destination.name
            anchors.left: parent.left
            anchors.right: secondaryNavigation.left
            anchors.rightMargin: theme.spacingXs
            anchors.verticalCenter: parent.verticalCenter
            text: destination.label
            highlighted: true
            enabled: !!homeScreen.navigateTo
            onClicked: homeScreen.navigateTo(destination.screen)
        }

        Row {
            id: secondaryNavigation
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: theme.spacingXs

            Repeater {
                model: homeScreen.navigationActions.filter(function(action) { return !action.primary })
                AppButton {
                    required property var modelData
                    objectName: modelData.name
                    width: naturalWidth
                    text: modelData.label
                    enabled: !!homeScreen.navigateTo
                    onClicked: homeScreen.navigateTo(modelData.screen)
                }
            }
        }
    }

    // The score-sheet rule from AppPageHeader, here marking where the fixed
    // actions end and the paged content begins.
    Row {
        id: headerRule
        anchors.top: homeHeader.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: theme.spacingSmall
        anchors.leftMargin: theme.pageSideMargin
        anchors.rightMargin: theme.pageSideMargin
        height: 6

        Rectangle {
            width: parent.width * 0.18
            height: parent.height
            color: theme.accentBackground
        }

        Rectangle {
            width: parent.width * 0.82
            height: 2
            anchors.verticalCenter: parent.verticalCenter
            color: theme.divider
        }
    }

    EinkPagedFlickable {
        id: homePager
        objectName: "homePager"
        anchors.top: headerRule.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.topMargin: theme.spacingSmall
        anchors.leftMargin: theme.pageSideMargin
        anchors.rightMargin: theme.pageSideMargin
        anchors.bottomMargin: theme.pageBottomMargin
        contentHeight: contentColumn.height
        keepRowsTogether: true
        pageStops: rowPageStops(homeScreen.pageRows())

        Column {
            id: contentColumn
            width: parent.width
            spacing: theme.spacingMedium
            // Each layout of the list or of a section in it (see noteCardMoves).
            onPositioningComplete: homeScreen.scheduleCardMoveCheck()

            SectionCard {
                id: challengeListStatusCard
                objectName: "challengeListStatusCard"
                darkMode: homeScreen.darkMode
                title: homeScreen.challengeRefreshPaused ? "Challenge updates paused"
                    : homeScreen.challengeRefreshInFlight ? "Refreshing challenges"
                    : homeScreen.showingLastLoadedChallenges ? "Challenge refresh failed" : "Challenges unavailable"
                // Not for an ordinary read: one runs on every Home visit and
                // challenge event, and the card would push the rows down and
                // back. A retry keeps the error until the list answers.
                visible: homeScreen.challengeRefreshPaused || homeScreen.challengeRetryPending ||
                    homeScreen.challengesError.length > 0

                // Message and its one action share a line, so a notice costs one
                // row of the page rather than three stacked blocks.
                Item {
                    width: parent.width
                    height: Math.max(challengeListMessage.visible ? challengeListMessage.height : 0,
                        retryChallengesButton.visible ? retryChallengesButton.height : 0)

                    Text {
                        id: challengeListMessage
                        objectName: "challengeListWaitMessage"
                        anchors.left: parent.left
                        anchors.right: retryChallengesButton.visible ? retryChallengesButton.left : parent.right
                        anchors.rightMargin: retryChallengesButton.visible ? theme.spacingSmall : 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: homeScreen.challengeRefreshPaused
                            ? (homeScreen.challengeCooldownMessage || "Challenge updates will resume automatically.")
                            : homeScreen.challengeRefreshInFlight
                                ? (homeScreen.listingChallenges ? "Showing the last loaded challenges." : "")
                            : homeScreen.challengesError + (homeScreen.showingLastLoadedChallenges
                                ? "\nShowing the last loaded challenges." : "")
                        visible: text.length > 0
                        wrapMode: Text.WordWrap
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontLabel
                        color: theme.text
                    }
                    AppButton {
                        id: retryChallengesButton
                        objectName: "retryChallengesButton"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        compact: true
                        text: "Retry"
                        visible: homeScreen.challengesRetryable && !homeScreen.challengeRefreshPaused &&
                            !homeScreen.challengeRefreshInFlight
                        onClicked: homeScreen.refreshChallenges()
                    }
                }
            }

            SectionCard {
                id: actionErrorCard
                objectName: "homeActionErrorCard"
                darkMode: homeScreen.darkMode
                title: "Action not completed"
                visible: homeScreen.actionError.length > 0

                Item {
                    width: parent.width
                    height: Math.max(actionErrorMessage.height, dismissActionError.height)

                    Text {
                        id: actionErrorMessage
                        objectName: "homeActionErrorMessage"
                        anchors.left: parent.left
                        anchors.right: dismissActionError.left
                        anchors.rightMargin: theme.spacingSmall
                        anchors.verticalCenter: parent.verticalCenter
                        text: homeScreen.actionError
                        wrapMode: Text.WordWrap
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontLabel
                        color: theme.text
                    }
                    AppButton {
                        id: dismissActionError
                        objectName: "homeDismissActionError"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        compact: true
                        text: "Dismiss"
                        onClicked: homeScreen.actionError = ""
                    }
                }
            }

            // Show invitations before the long game list so their actions are reachable
            // immediately. A banner or a separate screen would add another step.
            Column {
                id: challengesSection
                onPositioningComplete: homeScreen.scheduleCardMoveCheck()
                objectName: "homeChallengesSection"
                readonly property bool pagedSection: true
                width: parent.width
                spacing: theme.spacingXs
                visible: homeScreen.pendingChallenges.length > 0 ||
                    (homeScreen.pendingInvitation !== null && !homeScreen.withdrawingChallenge)

                HomeSectionHeader {
                    darkMode: homeScreen.darkMode
                    title: "Challenges"
                    count: homeScreen.pendingChallenges.length > 0 ? String(homeScreen.pendingChallenges.length) : ""
                }
                Text {
                    objectName: "challengeActionCooldownNotice"
                    width: parent.width
                    visible: homeScreen.challengeActionCoolingDown
                    text: homeScreen.challengeActionUnavailable
                        ? "Lichess challenge responses are temporarily unavailable. Try again shortly."
                        : "Lichess is limiting challenge responses. Try again shortly."
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                Text {
                    objectName: "challengeDetailsCooldownNotice"
                    width: parent.width
                    visible: !homeScreen.challengeActionCoolingDown && homeScreen.challengeDetailsCoolingDown &&
                        homeScreen.pendingChallenges.some(function(challenge) {
                            return challenge.board_supported !== true && challenge.board_supported !== false
                        })
                    text: homeScreen.challengeDetailsLimited
                        ? "Lichess is limiting challenge details. Try again shortly."
                        : "Lichess challenge details are temporarily unavailable. Try again shortly."
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                Text {
                    objectName: "pendingInvitationStatus"
                    width: parent.width
                    visible: homeScreen.pendingInvitation !== null && !homeScreen.withdrawingChallenge &&
                        !homeScreen.pendingChallenges.some(function(challenge) {
                            return challenge.id === homeScreen.pendingChallengeId
                        })
                    text: homeScreen.pendingChallengeAction === "accept"
                        ? "Accepting challenge…" : "Declining challenge…"
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                Repeater {
                    model: challengeCardIds
                    HomeChallengeRow {
                        onPressStarting: homeScreen.noteCardMoves()
                        modelData: challengeCardIds.rowsById.get(cardId) || ({})
                        darkMode: homeScreen.darkMode
                        boardTheme: homeScreen.boardTheme
                        pieceSet: homeScreen.pieceSet
                        details: homeScreen.invitationDetails(modelData)
                        canRespond: homeScreen.canRespondToChallenge
                        canAccept: homeScreen.canAcceptChallenge(modelData)
                        accepting: homeScreen.pendingChallengeId === modelData.id &&
                            homeScreen.pendingChallengeAction === "accept"
                        declining: homeScreen.pendingChallengeId === modelData.id &&
                            homeScreen.pendingChallengeAction === "decline"
                        onAcceptRequested: function(challengeId) {
                            homeScreen.submitChallengeAction("accept", challengeId)
                        }
                        onDeclineRequested: function(challengeId) {
                            homeScreen.submitChallengeAction("decline", challengeId)
                        }
                    }
                }
            }

            // Lichess's challenge list keeps what the account sent beside what
            // it was sent: a correspondence challenge waits there for days, and
            // New game's Stop waiting leaves one open.
            Column {
                id: sentChallengesSection
                onPositioningComplete: homeScreen.scheduleCardMoveCheck()
                objectName: "homeSentChallengesSection"
                readonly property bool pagedSection: true
                width: parent.width
                spacing: theme.spacingXs
                visible: homeScreen.sentChallenges.length > 0 || homeScreen.withdrawingChallenge

                HomeSectionHeader {
                    darkMode: homeScreen.darkMode
                    title: "Sent challenges"
                    count: homeScreen.sentChallenges.length > 0 ? String(homeScreen.sentChallenges.length) : ""
                }
                // The invitations' section names a wait when it shows.
                Text {
                    objectName: "sentChallengeCooldownNotice"
                    width: parent.width
                    visible: homeScreen.challengeActionCoolingDown && !challengesSection.visible
                    text: homeScreen.challengeActionUnavailable
                        ? "Lichess challenge actions are temporarily unavailable. Try again shortly."
                        : "Lichess is limiting challenge actions. Try again shortly."
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                Text {
                    objectName: "pendingWithdrawalStatus"
                    width: parent.width
                    visible: homeScreen.withdrawingChallenge &&
                        !homeScreen.sentChallenges.some(function(challenge) {
                            return challenge.id === homeScreen.pendingChallengeId
                        })
                    text: "Withdrawing challenge…"
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                Repeater {
                    model: sentChallengeCardIds
                    HomeChallengeRow {
                        onPressStarting: homeScreen.noteCardMoves()
                        objectName: "homeSentChallengeRow"
                        sent: true
                        modelData: sentChallengeCardIds.rowsById.get(cardId) || ({})
                        darkMode: homeScreen.darkMode
                        boardTheme: homeScreen.boardTheme
                        pieceSet: homeScreen.pieceSet
                        details: homeScreen.invitationDetails(modelData)
                        canRespond: homeScreen.canRespondToChallenge
                        withdrawing: homeScreen.withdrawingChallenge && homeScreen.pendingChallengeId === modelData.id
                        onWithdrawRequested: function(challengeId) {
                            homeScreen.submitChallengeAction("withdraw", challengeId)
                        }
                    }
                }
            }

            Column {
                id: gamesSection
                onPositioningComplete: homeScreen.scheduleCardMoveCheck()
                objectName: "homeGamesSection"
                readonly property bool pagedSection: true
                width: parent.width
                spacing: theme.spacingXs

                HomeSectionHeader {
                    darkMode: homeScreen.darkMode
                    title: "Your games"
                    count: homeScreen.gamesCount

                    // Account events omit moves. Polling adds recurring HTTP reads and per-game
                    // streams keep sockets open, so refresh the visible list on demand.
                    AppButton {
                        objectName: "homeGamesRefreshButton"
                        compact: true
                        // The first load already says so in the list itself.
                        text: homeScreen.gamesLoadPending && !gamesLoading.visible ? "Refreshing games…" :
                            homeScreen.loadError ? "Retry games" : "Refresh games"
                        enabled: homeScreen.canRefreshGames
                        onClicked: homeScreen.queueGamesRefresh()
                    }
                }
                // A correspondence seek from New game waits on Lichess, not on a screen.
                PostedSeeksNotice {
                    id: postedSeeksNotice
                    objectName: "postedSeeksNotice"
                    darkMode: homeScreen.darkMode
                }
                // A seek New game was still sending when it closed, which
                // Lichess then refused: nothing waits for an opponent.
                HomeNotice {
                    id: failedSeekNotice
                    objectName: "failedSeekNotice"
                    property var failure: SeekMemory.lastFailedPost()
                    darkMode: homeScreen.darkMode
                    error: true
                    visible: failure !== null
                    title: failure ? "Seek not posted: " + (failure.days === 1 ? "1 day" : failure.days + " days") +
                        " per move" : ""
                    text: failure ? homeScreen.failedPostText(failure.message) : ""
                    actionText: "Dismiss"
                    onActionClicked: {
                        SeekMemory.forgetFailedPost()
                        failedSeekNotice.failure = null
                    }
                }
                // Hold the rows' place while the first list loads. A bare line of
                // text looked like an empty account and let the rows jump in.
                HomeNotice {
                    id: gamesLoading
                    objectName: "homeGamesLoading"
                    darkMode: homeScreen.darkMode
                    visible: !homeScreen.loadedOnce && homeScreen.ongoingGames.length === 0
                    text: "Loading your games…"
                    bodyColor: theme.textMuted
                }
                HomeNotice {
                    objectName: "homeGamesLoadStatus"
                    darkMode: homeScreen.darkMode
                    error: true
                    visible: homeScreen.loadError.length > 0
                    text: homeScreen.loadError + (homeScreen.showingLastLoadedGames
                        ? "\nShowing the last loaded games." : "")
                }
                HomeNotice {
                    objectName: "cachedHomeGamesStatus"
                    darkMode: homeScreen.darkMode
                    visible: homeScreen.displayingGamesCache && homeScreen.ongoingGames.length > 0 && !homeScreen.loadError
                    text: "Showing the last loaded games."
                    bodyColor: theme.textMuted
                }
                HomeNotice {
                    objectName: "unlistedGamesNotice"
                    darkMode: homeScreen.darkMode
                    visible: text.length > 0 && homeScreen.ongoingGames.length > 0
                    text: homeScreen.unlistedGamesText
                    bodyColor: homeScreen.unlistedMyTurn > 0 ? theme.text : theme.textMuted
                }
                HomeNotice {
                    objectName: "homeGamesEmpty"
                    darkMode: homeScreen.darkMode
                    visible: homeScreen.loadedOnce && !homeScreen.loadError && homeScreen.ongoingGames.length === 0
                    title: "No games in progress"
                    text: "Start one with New game: find an opponent, challenge a friend, or play the computer."
                }
                Repeater {
                    model: gameCardIds
                    HomeGameRow {
                        onPressStarting: homeScreen.noteCardMoves()
                        modelData: gameCardIds.rowsById.get(cardId) || ({})
                        boardDue: !homeScreen.boardsByPage || index < homeScreen.boardsOnAPage ||
                            (y > 0 && gamesSection.y + y < homeScreen.boardsDueThrough)
                        darkMode: homeScreen.darkMode
                        boardTheme: homeScreen.boardTheme
                        pieceSet: homeScreen.pieceSet
                        highlightLastMove: homeScreen.highlightLastMove
                        correspondenceMs: homeScreen.correspondenceTimeLeftMs(modelData.game_id)
                        clockMs: homeScreen.realtimeClockMs(modelData.game_id)
                        onResumeRequested: function(gameId) { homeScreen.openGame(gameId) }
                    }
                }
            }

            Column {
                id: ratingsSection
                objectName: "homeRatingsSection"
                readonly property bool pagedSection: true
                width: parent.width
                spacing: theme.spacingSmall
                visible: homeScreen.ratings.length > 0 || homeScreen.ratingsNotice.length > 0

                HomeSectionHeader {
                    darkMode: homeScreen.darkMode
                    title: "Your ratings"
                }
                Text {
                    objectName: "homeRatingsStatus"
                    width: parent.width
                    visible: text.length > 0
                    text: homeScreen.ratingsNotice
                        ? homeScreen.ratingsNotice + (homeScreen.ratings.length > 0 ? "\nShowing the last loaded ratings." : "")
                        : homeScreen.ratingsLoadPending && homeScreen.ratings.length > 0
                            ? "Refreshing ratings…\nShowing the last loaded ratings." : ""
                    wrapMode: Text.WordWrap
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.text
                }
                // Fixed columns keep every speed in the same place. A flowing line
                // wrapped five speeds into a ragged second row.
                Grid {
                    id: ratingsGrid
                    readonly property real minimumCellWidth: theme.touchTarget * 2.5
                    readonly property real cellWidth: (width - columnSpacing * (columns - 1)) / columns
                    visible: homeScreen.ratings.length > 0
                    width: parent.width
                    columnSpacing: theme.spacingSmall
                    rowSpacing: theme.spacingSmall
                    columns: Math.max(1, Math.min(homeScreen.ratings.length,
                        Math.floor((width + columnSpacing) / (minimumCellWidth + columnSpacing))))

                    Repeater {
                        model: homeScreen.ratings
                        Column {
                            required property var modelData
                            width: ratingsGrid.cellWidth

                            Text {
                                objectName: "homeRatingLabel_" + modelData.speed
                                width: parent.width
                                text: chessDisplay.speedLabel(modelData.speed)
                                elide: Text.ElideRight
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                color: theme.textMuted
                            }
                            Text {
                                objectName: "homeRating_" + modelData.speed
                                width: parent.width
                                text: modelData.rating + (modelData.provisional === true ? "?" : "")
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontLarge
                                font.bold: true
                                color: theme.text
                            }
                        }
                    }
                }
                AppButton {
                    id: ratingsRetryButton
                    objectName: "homeRatingsRetryButton"
                    width: parent.width
                    compact: true
                    visible: homeScreen.ratingsRetryOffered
                    enabled: homeScreen.canRetryRatings
                    text: homeScreen.ratingsLoadPending ? "Retrying ratings…" : "Retry ratings"
                    onClicked: {
                        if (homeScreen.canRetryRatings) homeScreen.refreshRatings()
                    }
                }
            }

            // A full reload also re-reads ratings and challenges. It sits after
            // everything it refreshes; next to Refresh games the pair read as
            // two names for one action.
            AppButton {
                id: refreshAllButton
                objectName: "homeRefreshButton"
                anchors.horizontalCenter: parent.horizontalCenter
                compact: true
                text: "Refresh all of Home"
                enabled: homeScreen.canRefreshGames
                onClicked: homeScreen.refresh()
            }
        }
    }

    function updateGames(games, ageMs) {
        var next = games.filter(function(game) {
            return homeScreen.finishedGameIds.indexOf(game.game_id) === -1
        })
        var clocks = {}
        var receivedAtMs = SteadyClock.now()
        for (var i = 0; i < next.length; ++i) {
            homeScreen.readState.recordGameClock(clocks, next[i], ageMs, receivedAtMs)
        }
        homeScreen.correspondenceNowMs = receivedAtMs
        homeScreen.correspondenceClocks = clocks
        homeScreen.ongoingGames = next
    }

    // IDs keep presses tied to records. Array resets discard them, while index
    // roles can retarget a pressed button when the order changes.
    component CardIds: ListModel {
        required property var rows
        required property string idField
        readonly property var rowsById: {
            var items = new Map()
            for (var i = 0; i < rows.length; ++i) items.set(rows[i][idField], rows[i])
            return items
        }
        onRowsByIdChanged: {
            for (var i = count - 1; i >= 0; --i) {
                if (!rowsById.has(get(i).cardId)) remove(i)
            }
            for (var index = 0; index < rows.length; ++index) {
                var cardId = rows[index][idField]
                var existing = index
                while (existing < count && get(existing).cardId !== cardId) ++existing
                if (existing === count) insert(index, {cardId: cardId})
                else if (existing !== index) move(existing, index, 1)
            }
        }
    }

    function showGamePreview(game, receivedAtMs) {
        if (homeScreen.finishedGameIds.indexOf(game.game_id) !== -1) return
        homeScreen.correspondenceNowMs = receivedAtMs
        var preview = homeScreen.readState.mergePreview(homeScreen.ongoingGames, homeScreen.correspondenceClocks,
                                                       game, receivedAtMs)
        homeScreen.correspondenceClocks = preview.clocks
        homeScreen.ongoingGames = preview.games
    }

    function handleMessage(msg, receivedAtMs) {
        if (msg.type === "CorrespondenceSeekPosted") {
            // A seek New game was still sending when it closed.
            postedSeeksNotice.refresh()
            failedSeekNotice.failure = SeekMemory.lastFailedPost()
        } else if (msg.type === "SeekFailed") {
            failedSeekNotice.failure = SeekMemory.lastFailedPost()
        } else if (msg.type === "HomeGamesCached") {
            if (!homeScreen.gamesLoadPending || !homeScreen.acceptsHomeReply(msg)) return
            homeScreen.displayingGamesCache = true
            homeScreen.updateGames(msg.cached_games.games, msg.cached_games.age_ms)
        } else if (msg.type === "HomeState") {
            if (!homeScreen.acceptsHomeReply(msg)) return
            homeScreen.gamesLoadPending = false
            homeScreen.displayingGamesCache = false
            homeScreen.loadedOnce = true
            homeScreen.loadError = ""
            gameRetryDelay.retryAt = 0
            homeScreen.readState.gamesHold.retryAt = 0
            homeScreen.readState.gamesWait = null
            var games = msg.ongoing_games || []
            homeScreen.moreGamesOnLichess = msg.more_on_lichess === true
            homeScreen.unlistedMyTurn = Number.isInteger(msg.unlisted_my_turn) && msg.unlisted_my_turn > 0
                ? msg.unlisted_my_turn : 0
            homeScreen.updateGames(games, 0)
            if (homeScreen.gamesRefreshQueued) {
                homeScreen.queueGamesRefresh()
            } else {
                var listedIds = games.map(function(game) { return game.game_id })
                homeScreen.finishedGameIds = homeScreen.finishedGameIds.filter(function(id) {
                    return listedIds.indexOf(id) !== -1
                })
            }
        } else if (msg.type === "HomeRatingsCached") {
            if (!homeScreen.ratingsLoadPending || !homeScreen.acceptsHomeReply(msg)) return
            homeScreen.ratings = msg.ratings || []
        } else if (msg.type === "HomeRatings") {
            if (!homeScreen.acceptsHomeReply(msg)) return
            homeScreen.ratings = msg.ratings || []
            homeScreen.ratingsNotice = msg.message || ""
            if (msg.retry_after_ms > 0) {
                ratingsRetryDelay.extend(msg.retry_after_ms)
                homeScreen.readState.ratingsHold.extend(msg.retry_after_ms)
            } else {
                ratingsRetryDelay.retryAt = 0
            }
            if (!ratingsRetryDelay.running) homeScreen.readState.ratingsHold.retryAt = 0
            homeScreen.readState.ratingsWait = ratingsRetryDelay.running
                ? {message: homeScreen.ratingsNotice, ratings: homeScreen.ratings}
                : null
            homeScreen.ratingsLoadPending = false
        } else if (msg.type === "GameStarted") {
            // main.qml retires a joined seek before Home hears the start.
            postedSeeksNotice.refresh()
            var alreadyListed = homeScreen.ongoingGames.some(function(game) { return game.game_id === msg.game_id })
            // A known game can first be announced on reconnect. Waiting for the list delays
            // its turn; inserting every new start would change the normal list order.
            if (msg.home_game && (alreadyListed || homeScreen.displayingGamesCache || homeScreen.loadError.length > 0))
                homeScreen.showGamePreview(msg.home_game, receivedAtMs)
            if (!alreadyListed && homeScreen.finishedGameIds.indexOf(msg.game_id) === -1) {
                homeScreen.queueGamesRefresh()
            }
        } else if (msg.type === "HomeGameUpdated") {
            homeScreen.showGamePreview(msg.game, receivedAtMs)
        } else if (msg.type === "RatingDiff") {
            // The delta can arrive without mode or speed. Applying it directly
            // can use a stale base; requiring finish metadata loses that update.
            if (Number.isInteger(msg.rating_diff) && homeScreen.readState.rememberRatingGame(msg.game_id))
                homeScreen.queueRatingsRefresh()
        } else if (msg.type === "GameFinished") {
            if (msg.rated === true && msg.aborted !== true && homeScreen.readState.rememberRatingGame(msg.game_id))
                homeScreen.queueRatingsRefresh()
            if (msg.metadata_only === true) return
            if (homeScreen.finishedGameIds.indexOf(msg.game_id) !== -1) return
            var remaining = homeScreen.ongoingGames.filter(function(game) { return game.game_id !== msg.game_id })
            var removed = remaining.length !== homeScreen.ongoingGames.length
            if (!removed && !homeScreen.gamesLoadPending && !homeScreen.gamesRefreshQueued) return
            homeScreen.finishedGameIds = homeScreen.finishedGameIds.concat([msg.game_id])
            if (removed) homeScreen.ongoingGames = remaining
            homeScreen.queueGamesRefresh()
        } else if (msg.type === "AccountEventsResumed") {
            homeScreen.queueGamesRefresh()
            // A reconnect replays starts, not finishes: with games listed,
            // one may have ended rated while the stream was down. Ratings
            // a lost connection left unread are read again too, as the
            // games are; a wait Lichess asked for still holds them.
            if (homeScreen.ongoingGames.length > 0 || homeScreen.ratingsRetryOffered) homeScreen.queueRatingsRefresh()
        } else if (msg.type === "PendingChallenges") {
            // Only a read shows the token may read challenges: after a
            // refused one the backend still replays the rematch offers the
            // account stream announced, and Retry would be refused again.
            if (msg.cached !== true) homeScreen.challengesRetryable = true
            // A list kept from an earlier read, replayed before a read or a
            // failure, proves nothing: the failure's card stays through it.
            if (msg.cached !== true) homeScreen.challengesError = ""
            homeScreen.applyingReadChallengeList = msg.cached !== true
            homeScreen.pendingChallenges = msg.challenges || []
            homeScreen.applyingReadChallengeList = false
            homeScreen.sentChallenges = (Array.isArray(msg.outgoing) ? msg.outgoing : []).filter(function(challenge) {
                return challenge && typeof challenge.id === "string" && challenge.id.length > 0
            })
            if (homeScreen.actionErrorChallengeId && !homeScreen.listsChallenge(homeScreen.actionErrorChallengeId))
                homeScreen.actionError = ""
        } else if (msg.type === "ChallengeAccepted" || msg.type === "ChallengeDeclined") {
            var id = msg.game_id || msg.challenge_id
            homeScreen.noteAnsweredInvitation(id)
            homeScreen.pendingChallenges = homeScreen.pendingChallenges.filter(function(challenge) {
                return challenge.id !== id
            })
        } else if (msg.type === "ChallengeCancelled") {
            homeScreen.sentChallenges = homeScreen.sentChallenges.filter(function(challenge) {
                return challenge.id !== msg.challenge_id
            })
        } else if (msg.type === "ChallengeActionFailed") {
            // Lichess no longer has it: it goes now, and no read brings it back.
            if (msg.gone === true) {
                var keep = function(challenge) { return challenge.id !== msg.challenge_id }
                homeScreen.pendingChallenges = homeScreen.pendingChallenges.filter(keep)
                homeScreen.sentChallenges = homeScreen.sentChallenges.filter(keep)
            }
            // A row Lichess's own event has taken since it was answered (an
            // answer Lichess carried out, its reply lost) leaves nothing to
            // try again. A gone one's message says why its row went.
            var tied = msg.gone !== true && typeof msg.challenge_id === "string" && msg.challenge_id.length > 0
            var settled = tied && homeScreen.answeredListedId === msg.challenge_id &&
                !homeScreen.listsChallenge(msg.challenge_id)
            homeScreen.answeredListedId = ""
            homeScreen.actionError = settled || msg.retry_after_ms > 0 || msg.details_retry_after_ms > 0
                ? ""
                : msg.message || "Lichess could not complete that action."
            homeScreen.actionErrorChallengeId = tied && homeScreen.actionError.length > 0 ? msg.challenge_id : ""
        } else if (msg.type === "ConnectivityState") {
            homeScreen.connectivityKnown = true
            homeScreen.online = msg.online || false
            homeScreen.wifiConnected = msg.wifi_connected !== undefined
                ? msg.wifi_connected
                : null
            homeScreen.connectionMessage = msg.message || ""
        } else if (msg.type === "HomeLoadFailed") {
            if (!homeScreen.acceptsHomeReply(msg)) return
            homeScreen.gamesLoadPending = false
            homeScreen.displayingGamesCache = false
            homeScreen.loadedOnce = true
            homeScreen.loadError = msg.message ||
                "Couldn't load your games. Check Wi-Fi and retry."
            if (msg.cached_games) homeScreen.updateGames(msg.cached_games.games, msg.cached_games.age_ms)
            if (msg.retry_after_ms > 0) {
                gameRetryDelay.extend(msg.retry_after_ms)
                homeScreen.readState.gamesHold.extend(msg.retry_after_ms)
                homeScreen.gamesRefreshQueued = true
            } else if (homeScreen.gamesRefreshQueued) {
                homeScreen.queueGamesRefresh()
            }
            if (!gameRetryDelay.running) homeScreen.readState.gamesHold.retryAt = 0
            homeScreen.readState.gamesWait = gameRetryDelay.running
                ? {message: homeScreen.loadError,
                   games: homeScreen.ongoingGames,
                   moreOnLichess: homeScreen.moreGamesOnLichess, unlistedMyTurn: homeScreen.unlistedMyTurn,
                   clocks: homeScreen.correspondenceClocks, finished: homeScreen.finishedGameIds}
                : null
        } else if (msg.type === "ChallengesLoadFailed") {
            homeScreen.challengesRetryable = msg.retryable !== false
            // A read Lichess refuses (no challenge permission) leaves the
            // backend no list, and Home none to act on.
            if (!homeScreen.challengesRetryable) {
                homeScreen.pendingChallenges = []
                homeScreen.sentChallenges = []
            }
            homeScreen.challengesError = msg.retry_after_ms > 0
                ? ""
                : msg.message || "Couldn't load challenges."
        } else if (msg.type === "ErrorMsg") {
            homeScreen.actionError = msg.message || "Lichess could not complete that action."
            homeScreen.actionErrorChallengeId = ""
        }
    }
}

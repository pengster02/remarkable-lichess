import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SteadyClock.js" as SteadyClock
import "../ui/SeekMemory.js" as SeekMemory

TestCase {
    id: testCase
    name: "HomeScreen"
    when: windowShown
    visible: true
    width: 1696
    height: 2384
    property var sentMessages: []
    property var invitationResponses: []
    property int requestSequence: 0

    HomeScreen {
        id: home
        width: 1696
        height: 2384
        backendSender: function(message) { testCase.sentMessages.push(message) }
        nextRequestId: function() { return ++testCase.requestSequence }
        navigateTo: function() {}
        respondToChallenge: function(action, challengeId) {
            var request = {action: action, challengeId: challengeId}
            testCase.invitationResponses.push(request)
            home.pendingInvitation = request
        }
    }

    property double wallOffset: 0

    function init() {
        SteadyClock.reset()
        sentMessages = []
        invitationResponses = []
        home.loadedOnce = false
        home.connectivityKnown = false
        home.online = false
        home.wifiConnected = null
        home.connectionMessage = ""
        home.loadError = ""
        home.challengesError = ""
        home.challengesRetryable = true
        home.challengesLoading = false
        home.challengeRetryPending = false
        home.actionError = ""
        home.pendingInvitation = null
        home.pendingChallenges = []
        home.sentChallenges = []
        home.ongoingGames = []
        home.ratings = []
        home.ratingsLoadPending = false
        home.readState.challengeSweepLinger.retryAt = 0
    }

    function test_homeFailureStopsLoadingAndOffersRetry() {
        home.refresh()
        home.handleMessage({
            type: "ConnectivityState",
            online: false,
            wifi_connected: false,
            message: "Wi-Fi is disconnected"
        })
        home.handleMessage({
            type: "HomeLoadFailed",
            request_id: home.homeRequestId,
            message: "Wi-Fi is disconnected. Check your connection and retry."
        })
        compare(home.loadedOnce, true)
        compare(home.online, false)
        compare(home.wifiConnected, false)
        compare(home.connectivityLabel(), "Offline — Wi-Fi disconnected")
        verify(home.loadError.indexOf("Wi-Fi is disconnected") !== -1)
    }

    function test_challengeFailureDoesNotRelabelHomeAsOffline() {
        home.loadedOnce = true
        home.online = true
        home.handleMessage({
            type: "ChallengesLoadFailed",
            message: "Couldn't load challenges."
        })
        compare(home.loadedOnce, true)
        compare(home.loadError, "")
        compare(home.challengesError, "Couldn't load challenges.")
        verify(findChild(home, "retryChallengesButton").visible)
    }

    function test_cachedInvitationsStayVisibleUntilManualRetrySucceeds() {
        var cached = [{id: "invite01", challenger: "Clock Owl", board_supported: true}]
        home.handleMessage({type: "PendingChallenges", challenges: cached})
        var error = "Couldn't load challenges. Retry when connected."
        home.handleMessage({type: "ChallengesLoadFailed", message: error})
        var status = findChild(home, "challengeListStatusCard")
        var message = findChild(status, "challengeListWaitMessage")
        compare(status.title, "Challenge refresh failed")
        compare(message.text, error + "\nShowing the last loaded challenges.")
        verify(findChild(home, "homeDeclineChallenge").enabled)
        findChild(status, "retryChallengesButton").clicked()
        compare(sentMessages, [{type: "RequestChallenges"}])
        compare(home.pendingChallenges, cached)
        verify(status.visible)

        var updated = [{id: "newinv01", challenger: "Other Owl"}]
        home.handleMessage({type: "PendingChallenges", challenges: updated})
        compare(home.pendingChallenges, updated)
        verify(!status.visible)
    }

    // A challenge read runs on every Home visit and challenge event: with
    // nothing wrong it shows no card, so the rows below never jump on e-ink.
    // A retry the backend is making, or a failure, does show it.
    function test_anOrdinaryChallengeReadLeavesTheRowsWhereTheyAre() {
        home.loadedOnce = true
        home.online = true
        home.ongoingGames = [{game_id: "steady01", opponent_name: "Steady Owl", is_my_turn: true}]
        var status = findChild(home, "challengeListStatusCard")
        var resume = findChild(home, "homeResumeButton")
        verify(waitForRendering(home))
        var before = resume.mapToItem(home, 0, 0).y
        home.challengesLoading = true
        verify(!status.visible)
        compare(resume.mapToItem(home, 0, 0).y, before)
        home.challengesLoading = false
        home.challengeRetryPending = true
        verify(status.visible)
        compare(status.title, "Refreshing challenges")
        home.challengeRetryPending = false
        verify(!status.visible)
    }

    function resumeButtonFor(item, gameId) {
        for (var i = 0; i < item.children.length; ++i) {
            var child = item.children[i]
            if (child.objectName === "homeResumeButton" && child.parent.cardId === gameId) return child
            var found = resumeButtonFor(child, gameId)
            if (found) return found
        }
        return null
    }

    // A game row keeps its delegate when the list reorders. One pressed on a
    // game and moved by a list change before the release opens nothing; a
    // press that stays put opens its own game.
    function test_aGameRowMovedMidPressOpensNothing() {
        var opened = []
        home.openGame = function(gameId) { opened.push(gameId) }
        home.loadedOnce = true
        home.online = true
        var first = {game_id: "first001", opponent_name: "First Owl", is_my_turn: true}
        var second = {game_id: "second01", opponent_name: "Second Owl", is_my_turn: true}
        home.ongoingGames = [first, second]
        verify(waitForRendering(home))
        var button = resumeButtonFor(home, "second01")
        verify(button !== null)
        mousePress(button, button.width / 2, button.height / 2)
        verify(button.pressed)
        home.ongoingGames = [second, first]
        compare(resumeButtonFor(home, "second01"), button)
        mouseRelease(button, button.width / 2, button.height / 2)
        compare(opened, [])

        mouseClick(button, button.width / 2, button.height / 2)
        compare(opened, ["second01"])
        home.openGame = function() {}

        // A playable game is outlined, heavier on your move, and its text
        // block sits level with the middle of the row.
        home.ongoingGames = [first, {game_id: "waiting1", opponent_name: "Waiting Owl", is_my_turn: false}]
        verify(waitForRendering(home))
        var yours = resumeButtonFor(home, "first001").parent
        var theirs = resumeButtonFor(home, "waiting1").parent
        compare(yours.border.width, 2)
        compare(theirs.border.width, 1)
        var rows = [yours, theirs]
        for (var r = 0; r < rows.length; ++r) {
            var copy = findChild(rows[r], "homeGameOpponent").parent.parent
            verify(Math.abs(copy.y + rows[r].textHeight / 2 - rows[r].height / 2) <= 1,
                   "text block at " + copy.y + " in a " + rows[r].height + " px row")
        }
    }

    // A real-time clock stands still until the account's first move, so
    // the turn order ages only a running one.
    function test_onlyARunningClockAgesInTheTurnOrder() {
        var clocks = {stopped: {remainingMs: 60000, receivedAtMs: 1000, running: false, realtime: true},
                      running: {remainingMs: 60000, receivedAtMs: 1000, running: true, realtime: true}}
        compare(home.readState.turnTime({game_id: "stopped"}, clocks, 21000).leftMs, 60000)
        compare(home.readState.turnTime({game_id: "running"}, clocks, 21000).leftMs, 40000)
    }

    // A board's snapshot settles a listed game's turn in the list saved for
    // a wait. The row's time and whether you had moved describe the turn
    // before, so they go with it: back on your turn after moving, the game
    // reads as moved, with no stale clock.
    function test_aBoardTurnDropsWhatTheRowSaidAboutTheTurnBefore() {
        var state = home.readState
        state.gamesWait = {message: "", finished: [], games: [
            {game_id: "turned01", is_my_turn: true, speed: "blitz", unstarted_seconds_left: 180, unmoved: true},
            {game_id: "running1", is_my_turn: true, speed: "rapid", clock_seconds_left: 300, clock_running: true},
            {game_id: "deadline", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 3600,
             fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "black"},
            {game_id: "theirs01", is_my_turn: false, speed: "blitz"}
        ], clocks: {running1: {remainingMs: 300000, receivedAtMs: 0, running: true, realtime: true},
                    deadline: {remainingMs: 3600000, receivedAtMs: 0}}}
        function row(id) { return state.gamesWait.games.find(function(game) { return game.game_id === id }) }
        var fields = ["correspondence_seconds_left", "clock_seconds_left", "clock_running", "unstarted_seconds_left", "unmoved"]
        state.applyBoardTurn("turned01", false)
        state.applyBoardTurn("turned01", true)
        compare(row("turned01").is_my_turn, true)
        fields.forEach(function(field) { compare(row("turned01")[field], undefined, field) })
        compare(state.turnTime(row("turned01"), state.gamesWait.clocks, 0).moved, true)
        state.applyBoardTurn("running1", false)
        fields.forEach(function(field) { compare(row("running1")[field], undefined, field) })
        compare(state.gamesWait.clocks.running1, undefined)
        state.applyBoardTurn("deadline", false)
        compare(row("deadline").correspondence_seconds_left, undefined)
        compare(state.gamesWait.clocks.deadline, undefined)
        // The board's position reaches the row's thumbnail.
        var afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        state.applyBoardTurn("deadline", true, state.boardThumbnail({fen: afterE4, last_move: ["e2", "e4"]}))
        compare(row("deadline").fen, "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        compare(row("deadline").last_move, "e2e4")
        state.applyBoardTurn("deadline", false, state.boardThumbnail({fen: afterE4}))
        compare(row("deadline").last_move, undefined)
        compare(state.boardThumbnail({fen: "startpos"}), null)
        compare(state.boardThumbnail({}), null)
        // A row drawn without a board does not gain one: it knows no side.
        state.applyBoardTurn("running1", true, state.boardThumbnail({fen: afterE4, last_move: ["e2", "e4"]}))
        compare(row("running1").fen, undefined)
        compare(row("running1").is_my_turn, true)
        // The same turn at a newer position moves a drawn row on too.
        var afterE5 = "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
        state.gamesWait = Object.assign({}, state.gamesWait, {games: state.gamesWait.games.map(function(game) {
            return game.game_id === "deadline" ? Object.assign({}, game, {correspondence_seconds_left: 7200}) : game
        })})
        state.applyBoardTurn("deadline", false, state.boardThumbnail({fen: afterE5, last_move: ["e7", "e5"]}))
        compare(row("deadline").correspondence_seconds_left, undefined)
        compare(row("deadline").fen, "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR")
        compare(row("deadline").color, "black")
        // A turn that stands keeps its row as it was.
        var before = row("theirs01")
        state.applyBoardTurn("theirs01", false)
        compare(row("theirs01"), before)
        state.gamesWait = null
    }

    // Lichess drops a real-time invitation from its list, with no event,
    // once the challenger has been away 20 s, so Home reads the list again
    // while one is listed. Correspondence and untimed ones are never swept.
    function test_aRealTimeInvitationIsReadAgainUntilItGoes() {
        var sweep = findChild(home, "challengeSweepTimer")
        verify(sweep.interval <= 30000)
        verify(sweep.repeat)
        var linger = home.readState.challengeSweepLinger
        // A rematch offer is never in Lichess's list, so a read cannot drop it.
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "corr0001", challenger: "Slow Owl", time_control: "correspondence", days_per_turn: 3},
            {id: "untimed1", challenger: "Calm Owl", time_control: "unlimited"},
            {id: "rematch1", challenger: "Old Owl", time_control: "clock", limit_seconds: 600,
             increment_seconds: 0, rematch_of: "game1234", board_supported: true}
        ]})
        verify(!sweep.running)
        verify(!linger.running)
        var blitz = {id: "blitz001", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        verify(sweep.running)
        sentMessages = []
        sweep.triggered()
        compare(sentMessages, [{type: "RequestChallenges"}])
        // Never on top of a read already under way.
        home.challengesLoading = true
        sentMessages = []
        sweep.triggered()
        compare(sentMessages, [])
        home.challengesLoading = false
        // Not while an answer to one is being sent, a failure is shown, or
        // Lichess has asked for a pause.
        home.pendingInvitation = {challengeId: "blitz001", action: "accept"}
        verify(!sweep.running)
        home.pendingInvitation = null
        verify(sweep.running)
        home.handleMessage({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
        verify(!sweep.running)
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        home.challengesError = ""
        verify(sweep.running)
        home.challengeListCoolingDown = true
        verify(!sweep.running)
        home.challengeListCoolingDown = false
        // Once Lichess leaves it out, the reads go on a few minutes, since
        // its challenger can come back to it, and then stop.
        home.handleMessage({type: "PendingChallenges", challenges: []})
        verify(linger.running)
        verify(linger.interval >= 60000 && linger.interval <= 600000)
        verify(sweep.running)
        // Those reads hold off as the others do.
        home.visible = false
        verify(!sweep.running)
        home.visible = true
        home.challengeListCoolingDown = true
        verify(!sweep.running)
        home.challengeListCoolingDown = false
        home.handleMessage({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
        verify(!sweep.running)
        home.challengesError = ""
        verify(sweep.running)
        sentMessages = []
        sweep.triggered()
        compare(sentMessages, [{type: "RequestChallenges"}])
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        verify(sweep.running)
        home.handleMessage({type: "PendingChallenges", challenges: []})
        verify(linger.running)
        linger.triggered()
        verify(!linger.running)
        verify(!sweep.running)

        // One answered here does not come back, so its going starts no reads.
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        home.pendingInvitation = {challengeId: "blitz001", action: "decline"}
        home.handleMessage({type: "ChallengeDeclined", challenge_id: "blitz001"})
        home.pendingInvitation = null
        verify(!linger.running)
        verify(!sweep.running)
        var rapid = Object.assign({}, blitz, {id: "rapid001", limit_seconds: 600})
        home.handleMessage({type: "PendingChallenges", challenges: [rapid]})
        home.handleMessage({type: "ChallengeAccepted", game_id: "rapid001"})
        verify(!linger.running)
        verify(!sweep.running)
        // Nor does its answer's event, which the backend's cached list can
        // bring before the reply; nor a challenger's cancel, nor a read
        // that lands while an answer to it is under way.
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        home.pendingInvitation = {challengeId: "blitz001", action: "decline"}
        home.handleMessage({type: "PendingChallenges", challenges: [], cached: true})
        home.handleMessage({type: "ChallengeDeclined", challenge_id: "blitz001"})
        home.pendingInvitation = null
        home.handleMessage({type: "PendingChallenges", challenges: []})
        verify(!linger.running)
        var cancelled = Object.assign({}, blitz, {id: "cancel01"})
        home.handleMessage({type: "PendingChallenges", challenges: [cancelled]})
        home.handleMessage({type: "PendingChallenges", challenges: [], cached: true})
        verify(!linger.running)
        var answering = Object.assign({}, blitz, {id: "answer01"})
        home.handleMessage({type: "PendingChallenges", challenges: [answering]})
        home.pendingInvitation = {challengeId: "answer01", action: "accept"}
        home.handleMessage({type: "PendingChallenges", challenges: []})
        home.pendingInvitation = null
        verify(!linger.running)
        verify(!sweep.running)
        // One of two going unanswered starts it, though the other still runs the reads.
        var bullet = Object.assign({}, blitz, {id: "bullet01", limit_seconds: 60})
        var third = Object.assign({}, blitz, {id: "blitz003"})
        home.handleMessage({type: "PendingChallenges", challenges: [bullet, third]})
        home.handleMessage({type: "PendingChallenges", challenges: [third]})
        verify(linger.running)
        verify(sweep.running)
    }

    // Which reads start the few minutes of rereads: only one that leaves out
    // an invitation it listed before, never answered here.
    function test_onlyAnUnansweredInvitationLeavingStartsRereads() {
        var linger = home.readState.challengeSweepLinger
        var blitz = {id: "listed01", challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                     increment_seconds: 3, board_supported: true}
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        // A read that lists it again starts none.
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        verify(!linger.running)
        // Once answered here it never comes back: a read lagging behind the
        // answer that lists it again, and the next that leaves it out,
        // start none.
        home.handleMessage({type: "ChallengeDeclined", challenge_id: "listed01"})
        home.handleMessage({type: "PendingChallenges", challenges: [blitz]})
        home.handleMessage({type: "PendingChallenges", challenges: []})
        verify(!linger.running)
        // One a read leaves out while its answer is under way waits on that
        // answer, through further reads that leave it out too.
        var waiting = Object.assign({}, blitz, {id: "waiting1"})
        home.handleMessage({type: "PendingChallenges", challenges: [waiting]})
        home.pendingInvitation = {challengeId: "waiting1", action: "accept"}
        home.handleMessage({type: "PendingChallenges", challenges: []})
        compare(home.readState.leftWhileAnsweringId, "waiting1")
        home.handleMessage({type: "PendingChallenges", challenges: []})
        compare(home.readState.leftWhileAnsweringId, "waiting1")
        verify(!linger.running)
        home.pendingInvitation = null
        home.readState.leftWhileAnsweringId = ""
        // One left unanswered starts them, and says nothing of another whose
        // answer is under way.
        var unanswered = Object.assign({}, blitz, {id: "unanswd1"})
        var stillListed = Object.assign({}, blitz, {id: "waiting2"})
        home.handleMessage({type: "PendingChallenges", challenges: [stillListed, unanswered]})
        home.pendingInvitation = {challengeId: "waiting2", action: "decline"}
        home.handleMessage({type: "PendingChallenges", challenges: [stillListed]})
        verify(linger.running)
        compare(home.readState.leftWhileAnsweringId, "")
        home.pendingInvitation = null
    }

    // Home opened again during a games wait shows what that read said of
    // Lichess's full list, and owes the read once the wait ends.
    function test_homeOpenedDuringAGamesWaitRestoresWhatItSaid_data() {
        return [
            {tag: "some left out, none on your move", more: true, unlisted: 0},
            {tag: "one on your move left out", more: true, unlisted: 1},
            {tag: "all listed", more: false, unlisted: 0}
        ]
    }
    function test_homeOpenedDuringAGamesWaitRestoresWhatItSaid(data) {
        var state = home.readState
        var wait = findChild(home, "homeGamesCooldown")
        state.gamesWait = {message: "Lichess is limiting requests.", games: [], clocks: {}, finished: [],
                           moreOnLichess: data.more, unlistedMyTurn: data.unlisted}
        state.gamesHold.extend(60000)
        home.moreGamesOnLichess = !data.more
        home.unlistedMyTurn = 2
        home.gamesRefreshQueued = false
        home.restoreReadWaits()
        compare(home.moreGamesOnLichess, data.more)
        compare(home.unlistedMyTurn, data.unlisted)
        compare(home.loadError, "Lichess is limiting requests.")
        verify(wait.running)
        verify(home.gamesRefreshQueued)
        wait.retryAt = 0
        state.gamesHold.retryAt = 0
        state.gamesWait = null
        home.gamesRefreshQueued = false
        home.moreGamesOnLichess = false
        home.unlistedMyTurn = 0
    }

    // A full refresh asks for the backend's saved copy only while Home has
    // never had a list. It checks the connection again and clears the last
    // failure, unless that failure's card stands over games it keeps: the
    // list last loaded, or the one a games wait saved.
    function test_aFullRefreshStartsOverUnlessAFailureKeepsGames() {
        function lastRead() {
            var reads = sentMessages.filter(function(message) { return message.type === "RequestHome" })
            return reads[reads.length - 1]
        }
        function refreshAll() {
            home.ratingsLoadPending = false
            home.refresh()
            verify(!lastRead().games_only)
        }
        refreshAll()
        compare(lastRead().replay_cached, true)
        home.handleMessage({type: "ConnectivityState", online: true, wifi_connected: true, message: ""})
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: []})
        verify(home.connectivityKnown)
        // An empty list is a list: the next refresh reads Lichess.
        refreshAll()
        verify(!lastRead().replay_cached)
        verify(!home.connectivityKnown)
        verify(!home.loadedOnce)
        home.handleMessage({type: "HomeLoadFailed", request_id: home.homeRequestId, message: "Couldn't load."})
        refreshAll()
        compare(home.loadError, "")

        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "kept0001", is_my_turn: true, speed: "blitz"}
        ]})
        refreshAll()
        home.handleMessage({type: "HomeLoadFailed", request_id: home.homeRequestId, message: "Couldn't load."})
        verify(home.showingLastLoadedGames)
        refreshAll()
        compare(home.loadError, "Couldn't load.")

        home.ongoingGames = []
        home.loadedOnce = true
        home.loadError = "Lichess is limiting requests."
        home.readState.gamesWait = {message: home.loadError, games: [], clocks: {}, finished: []}
        refreshAll()
        compare(home.loadError, "Lichess is limiting requests.")
        verify(home.loadedOnce)
        home.readState.gamesWait = null
    }

    // A reply to a read that a newer read replaced is dropped: an older
    // list, ratings or failure does not stand in for the newer read's.
    function test_aReplyToAReplacedReadIsDropped() {
        home.refresh()
        var older = home.homeRequestId
        var olderRatings = home.ratingsRequestId
        verify(older > 0 && olderRatings > 0)
        home.ratingsLoadPending = false
        home.refresh()
        verify(home.homeRequestId > older)
        verify(home.ratingsRequestId > olderRatings)
        home.handleMessage({type: "HomeState", request_id: older, ongoing_games: [
            {game_id: "stale001", is_my_turn: true, speed: "blitz"}
        ]})
        compare(home.ongoingGames.length, 0)
        verify(home.gamesLoadPending)
        home.handleMessage({type: "HomeRatings", request_id: olderRatings,
                            ratings: [{perf: "blitz", rating: 1500}]})
        compare(home.ratings.length, 0)
        home.handleMessage({type: "HomeLoadFailed", request_id: older, message: "Couldn't load."})
        compare(home.loadError, "")
        verify(home.gamesLoadPending)
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "fresh001", is_my_turn: true, speed: "blitz"}
        ]})
        compare(home.ongoingGames.length, 1)
        compare(home.ongoingGames[0].game_id, "fresh001")
    }

    // A seek told twice as posted is named once.
    function test_aSeekToldTwiceIsNamedOnce() {
        SeekMemory.forgetPostedSeeks()
        SeekMemory.rememberPostedSeek({id: "twice001", days: 3})
        SeekMemory.rememberPostedSeek({id: "twice001", days: 3})
        compare(SeekMemory.postedSeeks(), [{id: "twice001", days: 3}])
        SeekMemory.forgetPostedSeeks()
    }

    // Asked for while a read runs, a games read waits for that one's answer
    // rather than starting another over it.
    function test_aReadQueuedDuringAReadWaitsForItsAnswer() {
        home.refresh()
        verify(home.gamesLoadPending)
        home.queueGamesRefresh()
        verify(home.gamesRefreshQueued)
        verify(!findChild(home, "homeGamesRefreshDelay").running)
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: []})
        verify(!home.gamesLoadPending)
        home.queueGamesRefresh()
        verify(findChild(home, "homeGamesRefreshDelay").running)
        findChild(home, "homeGamesRefreshDelay").stop()
        home.gamesRefreshQueued = false
    }

    function listRows(sectionName) {
        return Array.prototype.filter.call(findChild(home, sectionName).children, function(row) {
            return row.modelData && row.modelData.id
        })
    }

    function invitationNamed(id) {
        return {id: id, challenger: "Quick Owl", time_control: "clock", limit_seconds: 300,
                increment_seconds: 3, board_supported: true}
    }

    // Only the row being answered shows the answer under way. Once a read
    // leaves that invitation out, the status line says it instead.
    function test_onlyTheRowBeingAnsweredShowsItsAnswer() {
        home.handleMessage({type: "PendingChallenges",
                            challenges: [invitationNamed("answer01"), invitationNamed("answer02")],
                            outgoing: [invitationNamed("sent0001"), invitationNamed("sent0002")]})
        var rows = listRows("homeChallengesSection")
        var sent = listRows("homeSentChallengesSection")
        compare(rows.length, 2)
        compare(sent.length, 2)
        function answers() {
            return rows.map(function(row) { return [row.accepting, row.declining] })
                .concat([sent.map(function(row) { return row.withdrawing })])
        }
        var status = findChild(home, "pendingInvitationStatus")
        home.pendingInvitation = {challengeId: "answer01", action: "accept"}
        compare(answers(), [[true, false], [false, false], [false, false]])
        verify(!status.visible)
        home.pendingInvitation = {challengeId: "answer02", action: "decline"}
        compare(answers(), [[false, false], [false, true], [false, false]])
        home.pendingInvitation = {challengeId: "sent0002", action: "withdraw"}
        compare(answers(), [[false, false], [false, false], [false, true]])
        home.pendingInvitation = {challengeId: "answer01", action: "accept"}
        home.handleMessage({type: "PendingChallenges", challenges: [invitationNamed("answer02")]})
        verify(status.visible)
        compare(status.text, "Accepting challenge…")
        home.pendingInvitation = null
        home.readState.leftWhileAnsweringId = ""
    }

    // Each challenge heading counts its entries, one too. A section that
    // stays only for an answer under way counts nothing.
    function test_challengeHeadingsCountTheirEntries() {
        var received = findChild(home, "homeChallengesSection")
        var sent = findChild(home, "homeSentChallengesSection")
        home.handleMessage({type: "PendingChallenges", challenges: [invitationNamed("count001")],
                            outgoing: [invitationNamed("count002")]})
        compare(received.children[0].count, "1")
        compare(sent.children[0].count, "1")
        home.pendingInvitation = {challengeId: "count001", action: "decline"}
        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: []})
        verify(received.visible)
        compare(received.children[0].count, "")
        home.pendingInvitation = {challengeId: "count002", action: "withdraw"}
        verify(sent.visible)
        compare(sent.children[0].count, "")
        home.pendingInvitation = null
        home.readState.leftWhileAnsweringId = ""
    }

    // The details wait is named only while an invitation lacks the details
    // it holds back: one known unplayable on the board has them.
    function test_theDetailsWaitShowsOnlyForInvitationsMissingDetails() {
        var notice = findChild(home, "challengeDetailsCooldownNotice")
        home.challengeDetailsCoolingDown = true
        var unplayable = invitationNamed("unplay01")
        unplayable.board_supported = false
        home.handleMessage({type: "PendingChallenges", challenges: [unplayable, invitationNamed("playab01")]})
        verify(!notice.visible)
        var unknown = invitationNamed("nodetail")
        delete unknown.board_supported
        home.handleMessage({type: "PendingChallenges", challenges: [unplayable, unknown]})
        verify(notice.visible)
        home.challengeDetailsCoolingDown = false
    }

    function test_aFailedSeekNamesItsDaysPerMove() {
        var notice = findChild(home, "failedSeekNotice")
        SeekMemory.rememberFailedPost(1, "Too many seeks.")
        home.handleMessage({type: "SeekFailed"})
        verify(notice.visible)
        compare(notice.title, "Seek not posted: 1 day per move")
        SeekMemory.rememberFailedPost(14, "")
        home.handleMessage({type: "SeekFailed"})
        compare(notice.title, "Seek not posted: 14 days per move")
        SeekMemory.forgetFailedPost()
        home.handleMessage({type: "SeekFailed"})
        verify(!notice.visible)
    }

    // The ratings card shows only what it has: nothing at all, a failure
    // with no ratings kept, one rating, and columns that span the card.
    function test_theRatingsCardShowsOnlyWhatItHas() {
        var section = findChild(home, "homeRatingsSection")
        var status = findChild(home, "homeRatingsStatus")
        home.ratingsNotice = ""
        verify(!section.visible)
        home.ratingsNotice = "Lichess is limiting requests."
        verify(section.visible)
        compare(status.text, "Lichess is limiting requests.")
        home.ratingsNotice = ""
        home.ratings = [{speed: "blitz", rating: 1500}]
        verify(section.visible)
        verify(findChild(home, "homeRating_blitz").parent.parent.visible)
        verify(!status.visible)
        home.ratings = [{speed: "bullet", rating: 1400}, {speed: "blitz", rating: 1500},
                        {speed: "rapid", rating: 1600}]
        var cell = findChild(home, "homeRating_rapid").parent
        var grid = cell.parent
        verify(waitForItemPolished(grid))
        compare(grid.columns, 3)
        fuzzyCompare(cell.x + cell.width, grid.width, 0.5)
        home.ratings = []
    }

    // A start Home's list does not hold yet waits for the read it queues
    // when that list is fresh, to keep the list in Lichess's order.
    function test_aStartWithAFreshListWaitsForTheRead() {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "listed01", is_my_turn: true, speed: "correspondence"}
        ]})
        home.handleMessage({type: "GameStarted", game_id: "started1",
                            home_game: {game_id: "started1", is_my_turn: true, speed: "blitz"}}, SteadyClock.now())
        compare(home.ongoingGames.length, 1)
        verify(home.gamesRefreshQueued)
        findChild(home, "homeGamesRefreshDelay").stop()
        home.gamesRefreshQueued = false
    }

    // Ratings are read again after a rated game ends, not an aborted one,
    // and after a reconnect while a game is listed: one may have ended
    // rated while the stream was down.
    function test_ratingsAreReadAgainAfterARatedFinishOrAReconnect() {
        home.handleMessage({type: "GameFinished", game_id: "abortrat", rated: true, aborted: true})
        verify(!home.ratingsRefreshQueued)
        home.handleMessage({type: "GameFinished", game_id: "ratedfin", rated: true})
        verify(home.ratingsRefreshQueued)
        home.ratingsRefreshQueued = false
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "listed01", is_my_turn: true, speed: "blitz"}
        ]})
        home.ratingsRefreshQueued = false
        verify(!home.ratingsRetryOffered)
        home.handleMessage({type: "AccountEventsResumed"})
        verify(home.ratingsRefreshQueued)
        home.ratingsRefreshQueued = false
        home.readState.ratingsReadDue = false
        findChild(home, "homeGamesRefreshDelay").stop()
        home.gamesRefreshQueued = false
    }

    // Home pages each list entry by entry, its heading kept with the first
    // entry, so a heading never ends a page alone.
    function test_pageRowsKeepEachHeadingWithItsFirstEntry() {
        home.handleMessage({type: "PendingChallenges",
                            challenges: [invitationNamed("paged001"), invitationNamed("paged002")],
                            outgoing: [invitationNamed("paged003"), invitationNamed("paged004")]})
        home.ratings = [{speed: "blitz", rating: 1500}]
        home.ratingsNotice = "Lichess is limiting requests."
        var sections = ["homeChallengesSection", "homeSentChallengesSection"].map(function(name) {
            return findChild(home, name)
        })
        var ratings = findChild(home, "homeRatingsSection")
        verify(waitForItemPolished(ratings.parent))
        sections.concat([ratings]).forEach(function(section) { verify(waitForItemPolished(section)) })
        var rows = home.pageRows()
        function startingAt(y) { return rows.filter(function(row) { return row.y === y }) }
        ;["homeChallengesSection", "homeSentChallengesSection"].forEach(function(name, index) {
            var section = sections[index]
            var cards = listRows(name)
            compare(cards.length, 2, name)
            var head = startingAt(section.y)
            compare(head.length, 1, name)
            compare(head[0].height, cards[0].y + cards[0].height, name)
            compare(startingAt(section.y + cards[0].y).length, 0, name)
            var next = startingAt(section.y + cards[1].y)
            compare(next.length, 1, name)
            compare(next[0].height, cards[1].height, name)
            compare(rows.indexOf(section), -1, name)
        })
        var status = findChild(home, "homeRatingsStatus")
        compare(rows.indexOf(ratings), -1)
        compare(startingAt(ratings.y)[0].height, status.y + status.height)
        home.ratings = []
        home.ratingsNotice = ""
    }

    function test_invitationTimeText_data() {
        return [
            {tag: "clock", challenge: {time_control: "clock", limit_seconds: 300, increment_seconds: 3},
             text: "5+3"},
            {tag: "clock without its limit", challenge: {time_control: "clock", increment_seconds: 3},
             text: "Real-time"},
            {tag: "clock without its increment", challenge: {time_control: "clock", limit_seconds: 300},
             text: "Real-time"},
            {tag: "no kind and half a clock", challenge: {increment_seconds: 3}, text: "Time control unavailable"},
            {tag: "one day", challenge: {time_control: "correspondence", days_per_turn: 1}, text: "1 day per move"},
            {tag: "no days", challenge: {time_control: "correspondence"}, text: "Correspondence"}
        ]
    }
    function test_invitationTimeText(data) {
        compare(home.invitationTimeText(data.challenge), data.text)
    }

    // A wait Lichess asks for owes the read it put off, so a game that ends
    // meanwhile is kept off the list that read brings, though Lichess's
    // list still lags with it.
    function test_aGameThatEndsDuringAGamesWaitStaysOffTheList() {
        var wait = findChild(home, "homeGamesCooldown")
        home.refresh()
        home.handleMessage({type: "HomeLoadFailed", request_id: home.homeRequestId, retry_after_ms: 60000,
                            message: "Lichess is limiting requests."})
        verify(wait.running)
        verify(home.gamesRefreshQueued)
        home.handleMessage({type: "GameFinished", game_id: "endedwt1"})
        verify(home.finishedGameIds.indexOf("endedwt1") !== -1)
        wait.retryAt = 0
        home.readState.gamesHold.retryAt = 0
        findChild(home, "homeGamesRefreshDelay").stop()
        home.refreshGames(true)
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "endedwt1", is_my_turn: true, speed: "blitz"}
        ]})
        compare(home.ongoingGames.length, 0)
        findChild(home, "homeGamesRefreshDelay").stop()
        home.gamesRefreshQueued = false
        home.readState.gamesWait = null
    }

    // The note on a saved copy shows only over games it shows.
    function test_aSavedCopyWithNoGamesShowsNoNoteOnIt() {
        var note = findChild(home, "cachedHomeGamesStatus")
        home.refresh()
        home.handleMessage({type: "HomeGamesCached", request_id: home.homeRequestId,
                            cached_games: {games: [], age_ms: 0}})
        verify(home.displayingGamesCache)
        verify(!note.visible)
        home.handleMessage({type: "HomeGamesCached", request_id: home.homeRequestId, cached_games: {
            games: [{game_id: "cached01", is_my_turn: true, speed: "blitz"}], age_ms: 0}})
        verify(note.visible)
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: []})
        verify(!home.displayingGamesCache)
    }

    // A retry with nothing cached keeps the failure's card through its read,
    // so the rows do not jump up and back down while it runs.
    function test_aRetryKeepsItsCardUntilTheListAnswers_data() {
        return [{tag: "Retry", retry: true}, {tag: "Refresh all of Home", retry: false}]
    }

    function test_aRetryKeepsItsCardUntilTheListAnswers(data) {
        home.loadedOnce = true
        home.online = true
        home.handleMessage({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
        var status = findChild(home, "challengeListStatusCard")
        verify(status.visible)
        if (data.retry) findChild(status, "retryChallengesButton").clicked()
        else home.refresh()
        verify(sentMessages.some(function(message) { return message.type === "RequestChallenges" }))
        verify(status.visible, "the card stays until the list answers")
        home.challengesLoading = true
        compare(status.title, "Refreshing challenges")
        home.handleMessage({type: "PendingChallenges", challenges: []})
        home.challengesLoading = false
        verify(!status.visible)
    }

    // Challenges the account sent are a listed challenge too: a failed read
    // keeps them with the note, and a refused one takes them away.
    function test_sentChallengesFollowTheChallengeReads() {
        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: [{id: "sent01", opponent: "Owl"}]})
        var error = "Couldn't load challenges. Retry when connected."
        home.handleMessage({type: "ChallengesLoadFailed", message: error})
        var status = findChild(home, "challengeListStatusCard")
        var message = findChild(status, "challengeListWaitMessage")
        compare(status.title, "Challenge refresh failed")
        compare(message.text, error + "\nShowing the last loaded challenges.")
        home.challengeRetryPending = true
        compare(status.title, "Refreshing challenges")
        compare(message.text, "Showing the last loaded challenges.")
        home.challengeRetryPending = false
        verify(findChild(home, "homeWithdrawChallenge").enabled)
        home.handleMessage({type: "ChallengesLoadFailed", retryable: false,
                            message: "Sign in with Read challenges permission."})
        compare(home.sentChallenges.length, 0)
        verify(!findChild(home, "homeSentChallengesSection").visible)
        compare(status.title, "Challenges unavailable")
    }

    function test_missingChallengePermissionKeepsGameRefreshAvailable() {
        home.online = true
        home.pendingChallenges = [{id: "old", challenger: "Opponent"}]
        var message = "Sign in with Read challenges permission."
        home.handleMessage({type: "ChallengesLoadFailed", retryable: false, message: message})
        verify(!findChild(home, "retryChallengesButton").visible)
        compare(home.pendingChallenges.length, 0)
        home.refreshChallenges()
        compare(sentMessages.length, 0)
        home.refresh()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "RequestHome")
        compare(home.challengesError, message)
        verify(home.online)
    }

    // After a refused read the backend replays the rematch offers the
    // account stream announced, marked cached. They show, but Lichess would
    // refuse a retry as before: only a read that succeeds offers it again.
    function test_aReplayedListAfterARefusedReadOffersNoRetry() {
        home.online = true
        var message = "Sign in with Read challenges permission."
        home.handleMessage({type: "ChallengesLoadFailed", retryable: false, message: message})
        home.handleMessage({type: "PendingChallenges", cached: true,
                            challenges: [{id: "rematch1", challenger: "Kite", rematch_of: "game0001"}]})
        compare(home.pendingChallenges.length, 1)
        compare(home.challengesError, message)
        verify(!home.challengesRetryable)
        verify(!findChild(home, "retryChallengesButton").visible)
        home.refreshChallenges()
        home.refresh()
        compare(sentMessages.filter(function(sent) { return sent.type === "RequestChallenges" }).length, 0)
        home.handleMessage({type: "PendingChallenges", challenges: []})
        verify(home.challengesRetryable)
        compare(home.challengesError, "")
    }

    function test_genericActionErrorIsVisibleWithoutChangingLoadState() {
        home.loadedOnce = false
        home.handleMessage({type: "ErrorMsg", message: "Challenge expired"})
        compare(home.loadedOnce, false)
        compare(home.loadError, "")
        compare(home.challengesError, "")
        compare(home.actionError, "Challenge expired")
    }

    function test_pendingChallengeStaysVisibleWhenTheRowIsGone() {
        home.submitChallengeAction("accept", "abc123")
        home.submitChallengeAction("decline", "abc123")
        compare(invitationResponses, [{action: "accept", challengeId: "abc123"}])
        compare(home.pendingChallengeId, "abc123")
        home.handleMessage({type: "PendingChallenges", challenges: []})
        compare(home.pendingChallengeId, "abc123")
        var status = findChild(home, "pendingInvitationStatus")
        verify(status.visible)
        compare(status.text, "Accepting challenge…")
        home.pendingInvitation = null
        compare(home.pendingChallengeId, "")
        verify(!status.visible)
    }

    function test_invitationTimeControl_data() {
        return [
            {tag: "legacy clock", fields: {limit_seconds: 600, increment_seconds: 0}, label: "10+0"},
            // Lichess's notation (Clock.Config.limitString), as History and
            // New game write it.
            {tag: "sub-minute base", fields: {time_control: "clock", limit_seconds: 30, increment_seconds: 2},
                label: "½+2"},
            {tag: "quarter-minute base", fields: {time_control: "clock", limit_seconds: 15, increment_seconds: 0},
                label: "¼+0"},
            {tag: "three-quarter-minute base", fields: {time_control: "clock", limit_seconds: 45, increment_seconds: 1},
                label: "¾+1"},
            {tag: "fractional minute base", fields: {time_control: "clock", limit_seconds: 90, increment_seconds: 15},
                label: "1.5+15"},
            {tag: "increment only", fields: {time_control: "clock", limit_seconds: 0, increment_seconds: 5},
                label: "0+5"},
            {tag: "missing increment", fields: {time_control: "clock", limit_seconds: 600}, label: "Real-time"},
            {tag: "one day", fields: {time_control: "correspondence", days_per_turn: 1}, label: "1 day per move"},
            {tag: "three days", fields: {time_control: "correspondence", days_per_turn: 3}, label: "3 days per move"},
            {tag: "missing days", fields: {time_control: "correspondence"}, label: "Correspondence"},
            {tag: "unlimited", fields: {time_control: "unlimited"}, label: "Unlimited"},
            {tag: "unknown typed control", fields: {time_control: "future", limit_seconds: 600, increment_seconds: 0},
                label: "Time control unavailable"},
            {tag: "missing legacy control", fields: {limit_seconds: null, increment_seconds: null},
                label: "Time control unavailable"}
        ]
    }

    function test_invitationTimeControl(data) {
        home.handleMessage({type: "PendingChallenges", challenges: [
            Object.assign({id: "incoming", challenger: "Opponent"}, data.fields)
        ]})
        var decline = findChild(home, "homeDeclineChallenge")
        verify(decline)
        var row = decline.parent.parent
        compare(findChild(row, "homeChallengeName").text, "Opponent")
        compare(findChild(row, "homeChallengeDetails").text, data.label)
    }

    function test_successClearsAnEarlierConnectionError() {
        home.refresh()
        home.loadError = "offline"
        home.handleMessage({
            type: "ConnectivityState",
            online: true,
            wifi_connected: true,
            message: null
        })
        home.handleMessage({
            type: "HomeState",
            request_id: home.homeRequestId,
            ongoing_games: []
        })
        compare(home.ratings.length, 0)
        home.handleMessage({
            type: "HomeRatings",
            request_id: home.homeRequestId,
            ratings: [{speed: "rapid", rating: 1800}]
        })
        compare(home.loadedOnce, true)
        compare(home.loadError, "")
        compare(home.connectivityLabel(), "Online")
        compare(home.ratings.length, 1)
    }

    // The wall clock set back (the tablet syncing its time), then an update
    // for another game before the next tick: the running clock keeps counting
    // down instead of standing still until the wall clock catches up.
    // A game the list does not have yet (a start the backend announced)
    // goes where Lichess would list it; listed rows keep their order.
    function test_aStartedGameJoinsWhereLichessListsIt_data() {
        return [
            {tag: "real-time, your turn", game: {game_id: "newrtmin", is_my_turn: true, speed: "blitz"},
             order: ["newrtmin", "rtmine01", "rttheirs", "comine01", "cotheirs"]},
            {tag: "real-time, their turn", game: {game_id: "newrtthr", is_my_turn: false, speed: "rapid"},
             order: ["rtmine01", "newrtthr", "rttheirs", "comine01", "cotheirs"]},
            {tag: "correspondence, your turn", game: {game_id: "newcomin", is_my_turn: true, speed: "correspondence"},
             order: ["rtmine01", "rttheirs", "newcomin", "comine01", "cotheirs"]},
            {tag: "correspondence, their turn", game: {game_id: "newcothr", is_my_turn: false, speed: "correspondence"},
             order: ["rtmine01", "rttheirs", "comine01", "newcothr", "cotheirs"]},
            {tag: "no speed reads as correspondence", game: {game_id: "nospeed1", is_my_turn: true},
             order: ["rtmine01", "rttheirs", "nospeed1", "comine01", "cotheirs"]}
        ]
    }

    function test_aStartedGameJoinsWhereLichessListsIt(data) {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "rtmine01", is_my_turn: true, speed: "rapid"},
            {game_id: "rttheirs", is_my_turn: false, speed: "classical"},
            {game_id: "comine01", is_my_turn: true, speed: "correspondence"},
            {game_id: "cotheirs", is_my_turn: false, speed: "correspondence"}
        ]})
        home.handleMessage({type: "HomeGameUpdated", game: data.game}, SteadyClock.now())
        compare(home.ongoingGames.map(function(game) { return game.game_id }), data.order)
        // An update to a listed game keeps its place.
        home.handleMessage({type: "HomeGameUpdated", game: {game_id: "cotheirs", is_my_turn: true,
                                                           speed: "correspondence"}}, SteadyClock.now())
        compare(home.ongoingGames.map(function(game) { return game.game_id }), data.order)
    }

    // lila's Pov.priority on your turn: under 30 seconds before over, then
    // a game you have not moved in, then less time. Before the first move
    // Home has the time the clock starts from (never shown).
    function test_aStartedGameWaitsBehindYourGamesUnder30Seconds_data() {
        var listed = ["lowclock", "unmoved1", "highclck", "rttheirs", "colow001", "counmovd"]
        function placed(id, at) { var order = listed.slice(); order.splice(at, 0, id); return order }
        function unmoved(id, speed, seconds) {
            return {game_id: id, is_my_turn: true, speed: speed, unstarted_seconds_left: seconds}
        }
        function moved(id, seconds) {
            return {game_id: id, is_my_turn: true, speed: "rapid", clock_seconds_left: seconds, clock_running: true}
        }
        return [
            {tag: "an unmoved game after one under 30 seconds, the listed one first at equal time",
             game: unmoved("newblitz", "blitz", 180), order: placed("newblitz", 2)},
            {tag: "an unmoved game with less time first", game: unmoved("newfast1", "blitz", 120),
             order: placed("newfast1", 1)},
            {tag: "an UltraBullet clock starts under 30 seconds", game: unmoved("newultra", "ultraBullet", 15),
             order: placed("newultra", 0)},
            {tag: "so does a 0+2 bullet clock", game: unmoved("newzero2", "bullet", 3),
             order: placed("newzero2", 0)},
            // A ½+0 clock starts at 30 seconds, which is neither under nor
            // over: not moved in, it goes before a moved game under 30.
            {tag: "a half-minute clock is neither under nor over 30 seconds", game: unmoved("newhalf0", "bullet", 30),
             order: placed("newhalf0", 0)},
            {tag: "two under 30 seconds, more time", game: moved("moved025", 25), order: placed("moved025", 1)},
            {tag: "two under 30 seconds, less time", game: moved("moved010", 10), order: placed("moved010", 0)},
            {tag: "a moved game over 30 seconds follows the unmoved ones", game: moved("moved100", 100),
             order: placed("moved100", 2)},
            {tag: "the listed game first at equal time", game: moved("moved200", 200), order: placed("moved200", 3)},
            {tag: "the freshest first on the opponent's turn",
             game: {game_id: "newthrbl", is_my_turn: false, speed: "blitz"}, order: placed("newthrbl", 3)},
            {tag: "correspondence deadlines", game: unmoved("newcorr1", "correspondence", 86400),
             order: placed("newcorr1", 5)}
        ]
    }

    function test_aStartedGameWaitsBehindYourGamesUnder30Seconds(data) {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "lowclock", is_my_turn: true, speed: "blitz", clock_seconds_left: 20, clock_running: true},
            {game_id: "unmoved1", is_my_turn: true, speed: "blitz", unstarted_seconds_left: 180},
            {game_id: "highclck", is_my_turn: true, speed: "rapid", clock_seconds_left: 200, clock_running: true},
            {game_id: "rttheirs", is_my_turn: false, speed: "ultraBullet"},
            {game_id: "colow001", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 20},
            {game_id: "counmovd", is_my_turn: true, speed: "correspondence", unstarted_seconds_left: 259200}
        ]})
        home.handleMessage({type: "HomeGameUpdated", game: data.game}, home.correspondenceClocks.lowclock.receivedAtMs)
        compare(home.ongoingGames.map(function(game) { return game.game_id }), data.order)
        // The time before the first move orders rows; Home shows none.
        compare(home.correspondenceClocks.unmoved1, undefined)
        compare(home.correspondenceTimeLeftMs("counmovd"), null)
        compare(home.realtimeClockMs("unmoved1"), null)
    }

    // A game with no clock (unlimited) counts as endless time; with none on
    // either side the new game goes first. It still counts as moved or not.
    function test_aStartedGameWithoutAClockCountsAsEndlessTime_data() {
        var unlimited = {game_id: "unlimitd", is_my_turn: true, speed: "correspondence", unmoved: true}
        var timed = {game_id: "counmovd", is_my_turn: true, speed: "correspondence", unstarted_seconds_left: 259200}
        var newTimed = {game_id: "newcorr1", is_my_turn: true, speed: "correspondence", unstarted_seconds_left: 86400}
        var newUnlimited = {game_id: "newunlim", is_my_turn: true, speed: "correspondence", unmoved: true}
        var movedDeadline = {game_id: "cormoved", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 86400}
        var movedUnlimited = {game_id: "unlimmvd", is_my_turn: true, speed: "correspondence"}
        return [
            {tag: "a timed game before an unlimited one", listed: unlimited, game: newTimed,
             order: ["newcorr1", "unlimitd"]},
            {tag: "two unlimited games", listed: unlimited, game: newUnlimited, order: ["newunlim", "unlimitd"]},
            {tag: "an unlimited game after a timed one", listed: timed, game: newUnlimited,
             order: ["counmovd", "newunlim"]},
            // Endless time is over 30 seconds: a deadline under it goes first.
            {tag: "an unlimited game after a deadline under 30 seconds",
             listed: {game_id: "colow001", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 20},
             game: newUnlimited, order: ["colow001", "newunlim"]},
            // Both moved: the deadline is less than endless time (Pov.priority).
            {tag: "a moved deadline before a moved game with no clock", listed: movedDeadline, game: movedUnlimited,
             order: ["cormoved", "unlimmvd"]},
            {tag: "a moved game with no clock after a moved deadline", listed: movedUnlimited, game: movedDeadline,
             order: ["cormoved", "unlimmvd"]},
            {tag: "an unmoved game with no clock before a moved deadline", listed: movedDeadline, game: newUnlimited,
             order: ["newunlim", "cormoved"]}
        ]
    }

    function test_aStartedGameWithoutAClockCountsAsEndlessTime(data) {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [data.listed]})
        home.handleMessage({type: "HomeGameUpdated", game: data.game}, SteadyClock.now())
        compare(home.ongoingGames.map(function(game) { return game.game_id }), data.order)
    }

    function test_aStartedGameWeighsListedTimeLeftNow_data() {
        return [
            {tag: "exactly 30 seconds is not under", seconds: 30, waitMs: 0, first: "newblitz"},
            {tag: "35 seconds just read", seconds: 35, waitMs: 0, first: "newblitz"},
            {tag: "35 seconds read 10 seconds ago", seconds: 35, waitMs: 10000, first: "listed01"},
            // Home's clocks may stand still (Live clock off); time still runs.
            {tag: "with Live clock off", seconds: 35, waitMs: 10000, first: "listed01", liveClockOff: true},
            // The started game's own time dates from its event, not the list.
            {tag: "a moved game's time from its event", seconds: 35, waitMs: 10000, first: "listed01", newSeconds: 28},
            {tag: "a deadline just read", seconds: 35, waitMs: 0, first: "newblitz", correspondence: true},
            {tag: "a deadline read 10 seconds ago", seconds: 35, waitMs: 10000, first: "listed01", correspondence: true},
            // An unmoved game's clock stands still at its start.
            {tag: "an unmoved UltraBullet game", seconds: 15, waitMs: 0, first: "listed01", ultraBullet: true},
            // 45 seconds unmoved a minute ago is still over 30, behind a moved 20.
            {tag: "an unmoved game read long ago", seconds: 45, waitMs: 60000, first: "moved028", unmoved: true,
             newSeconds: 20},
            // An unmoved deadline runs all the same (lila's CorrespondenceClock
            // counts from the game's start): three days read two and a half
            // days ago leave half a day, under the new game's whole day.
            {tag: "an unmoved deadline just read", seconds: 259200, waitMs: 0, first: "newblitz",
             correspondence: true, unmoved: true},
            {tag: "an unmoved deadline read days ago", seconds: 259200, waitMs: 216000000, first: "listed01",
             correspondence: true, unmoved: true},
            // Two days read a day ago leave the new game's whole day: the
            // listed one first at equal time.
            {tag: "an unmoved deadline aged to the new one's", seconds: 172800, waitMs: 86400000, first: "listed01",
             correspondence: true, unmoved: true},
            // A cached list's age counts as well.
            {tag: "an unmoved deadline cached days ago", seconds: 259200, waitMs: 0, cachedAgeMs: 216000000,
             first: "listed01", correspondence: true, unmoved: true}
        ]
    }

    function test_aStartedGameWeighsListedTimeLeftNow(data) {
        home.refresh()
        home.liveClockEnabled = !data.liveClockOff
        var speed = data.correspondence ? "correspondence" : "blitz"
        var listed = {game_id: "listed01", is_my_turn: true, speed: data.ultraBullet ? "ultraBullet" : speed}
        if (data.ultraBullet || data.unmoved) listed.unstarted_seconds_left = data.seconds
        else if (data.correspondence) listed.correspondence_seconds_left = data.seconds
        else { listed.clock_seconds_left = data.seconds; listed.clock_running = true }
        var listedAt = SteadyClock.now()
        var rows = [listed, {game_id: "rttheirs", is_my_turn: false, speed: "blitz"}]
        if (data.cachedAgeMs)
            home.handleMessage({type: "HomeGamesCached", request_id: home.homeRequestId,
                                cached_games: {games: rows, age_ms: data.cachedAgeMs}})
        else
            home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: rows})
        if (home.correspondenceClocks.listed01) listedAt = home.correspondenceClocks.listed01.receivedAtMs
        var started = {game_id: data.newSeconds ? "moved028" : "newblitz", is_my_turn: true, speed: speed}
        if (data.newSeconds) { started.clock_seconds_left = data.newSeconds; started.clock_running = true }
        else started.unstarted_seconds_left = data.correspondence ? 86400 : 180
        home.handleMessage({type: "HomeGameUpdated", game: started}, listedAt + data.waitMs)
        home.liveClockEnabled = true
        compare(home.ongoingGames[0].game_id, data.first)
        compare(home.ongoingGames.length, 3)
        // Neither shows a time before its first move.
        if (data.unmoved) compare(home.correspondenceTimeLeftMs("listed01"), null)
    }

    function test_aClockSetBackKeepsHomeClocksGoing() {
        wallOffset = 0
        SteadyClock.reset(function() { return Date.now() + wallOffset })
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "running", is_my_turn: true, speed: "blitz", clock_seconds_left: 12, clock_running: true},
            {game_id: "other", is_my_turn: false, speed: "blitz"}
        ]})
        compare(home.realtimeClockMs("running"), 12000)
        verify(findChild(home, "homeClockTimer").running)
        wallOffset = -600000
        home.handleMessage({type: "HomeGameUpdated", game: {game_id: "other", is_my_turn: false, speed: "blitz"}},
                           SteadyClock.now())
        tryVerify(function() { return home.realtimeClockMs("running") <= 10000 }, 3500)
        verify(home.realtimeClockMs("running") >= 8000)
        SteadyClock.reset()
    }

    function test_realTimeClockTicksOnlyOnceRunning() {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "running", is_my_turn: true, speed: "blitz", clock_seconds_left: 151, clock_running: true},
            {game_id: "waiting", is_my_turn: true, speed: "blitz", clock_seconds_left: 180},
            {game_id: "theirs", is_my_turn: false, speed: "blitz"}
        ]})
        var receivedAt = home.correspondenceClocks.running.receivedAtMs
        home.correspondenceNowMs = receivedAt
        compare(home.realtimeClockMs("running"), 151000)
        compare(home.realtimeClockMs("waiting"), 180000)
        compare(home.realtimeClockMs("theirs"), null)
        // A clock is not a deadline: the row formats it as m:ss.
        compare(home.correspondenceTimeLeftMs("running"), null)
        var summary = findChild(home, "homeGameSummary")
        compare(summary.text, "Your move · Blitz · 2:31 left")
        // The live board's 10 s cadence above a minute, not a per-second timer.
        compare(home.nextCorrespondenceRefreshMs, 10000)

        home.correspondenceNowMs = receivedAt + 10000
        compare(home.realtimeClockMs("running"), 141000)
        compare(summary.text, "Your move · Blitz · 2:21 left")
        // Before the account's first move Lichess counts the first-move timer.
        compare(home.realtimeClockMs("waiting"), 180000)

        home.liveClockEnabled = false
        compare(home.realtimeClockMs("running"), 151000)
        // With clocks off, or Home out of sight, nothing wakes Home.
        verify(!findChild(home, "homeClockTimer").running)
        home.liveClockEnabled = true
        verify(findChild(home, "homeClockTimer").running)
        home.visible = false
        verify(!findChild(home, "homeClockTimer").running)
        home.visible = true

        home.refreshGames(true)
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            {game_id: "waiting", is_my_turn: true, speed: "blitz", clock_seconds_left: 180}
        ]})
        // A clock that stands still never wakes Home.
        compare(home.nextCorrespondenceRefreshMs, 0)
    }

    function test_realTimeClockCadence_data() {
        return [
            {tag: "minutes on a whole second", remaining: 151000, next: 10000},
            {tag: "minutes mid-second", remaining: 151400, next: 9400},
            {tag: "just above a minute", remaining: 60500, next: 500},
            {tag: "one second above a minute", remaining: 61000, next: 1000},
            {tag: "one minute", remaining: 60000, next: 5000},
            {tag: "just above 15 s", remaining: 16000, next: 1000},
            {tag: "15 s", remaining: 15000, next: 1000},
            {tag: "last seconds mid-second", remaining: 14300, next: 300}
        ]
    }

    function test_realTimeClockCadence(data) {
        compare(home.nextRealtimeTickMs(data.remaining), data.next)
    }

    // A deadline wakes Home where its label next changes: on the hour past a
    // day, on the minute below one. A clock that has run out never wakes it.
    function test_homeWakesWhereAClocksLabelNextChanges_data() {
        return [
            // 51 h 1 min 40.4 s: the label changes at 51 h, 101.4 s away.
            {tag: "days, just past the hour", game: {speed: "correspondence", correspondence_seconds_left: 183701},
             elapsed: 600, next: 101400},
            // 5 h 7 min 20.25 s: the label changes at 5 h 7 min.
            {tag: "hours, mid-minute", game: {speed: "correspondence", correspondence_seconds_left: 18441},
             elapsed: 750, next: 21250},
            {tag: "deadline run out", game: {speed: "correspondence", correspondence_seconds_left: 5},
             elapsed: 6000, next: 0},
            {tag: "real-time clock run out", game: {speed: "blitz", clock_seconds_left: 5, clock_running: true},
             elapsed: 6000, next: 0}
        ]
    }

    function test_homeWakesWhereAClocksLabelNextChanges(data) {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: [
            Object.assign({game_id: "timed", is_my_turn: true}, data.game)
        ]})
        home.correspondenceNowMs = home.correspondenceClocks.timed.receivedAtMs + data.elapsed
        compare(home.nextCorrespondenceRefreshMs, data.next)
        compare(findChild(home, "homeClockTimer").running, data.next > 0)
    }

    function test_darkModeDefaultsOff() {
        compare(home.darkMode, false)
    }

    Component {
        id: readStateComponent
        HomeReadState {}
    }

    // A fresh read state, and one reset at a sign-out or an account
    // switch, has nothing due and no wait running: the next account's
    // first board reads nothing extra, and its Home reads at once.
    function test_aReadStateStartsAndResetsWithNothingDue() {
        var state = createTemporaryObject(readStateComponent, testCase)
        function idle(when) {
            verify(!state.boardRereadDue, when)
            verify(!state.ratingsReadDue, when)
            verify(!state.gamesHold.running, when)
            verify(!state.ratingsHold.running, when)
            verify(!state.challengeSweepLinger.running, when)
        }
        idle("fresh")
        state.boardRereadDue = true
        state.ratingsReadDue = true
        state.gamesHold.extend(60000)
        state.ratingsHold.extend(60000)
        state.lingerChallengeSweep()
        state.reset()
        idle("after a reset")
    }

    // The waits a restart replays (HomeReadCooldowns): a games wait alone,
    // as the backend leaves out a ratings key with no wait; a wait of 1 ms,
    // which is still a wait; one of no time, which is none; and another
    // account's sign-in, which drops them.
    function test_startupWaitsAreKeptToTheMillisecond() {
        var state = createTemporaryObject(readStateComponent, testCase)
        function games(ms) { return {retry_after_ms: ms, message: "", cached_games: {games: [], age_ms: 0}} }
        function ratings(ms) { return {retry_after_ms: ms, message: "", ratings: []} }
        state.stageStartup({username: "player", games: games(60000)})
        verify(state.gamesHold.running)
        verify(!state.ratingsHold.running)
        state.restoreStartup("player")
        verify(state.gamesWait)
        compare(state.ratingsWait, null)
        state.reset()
        state.stageStartup({username: "player", games: games(1), ratings: ratings(1)})
        verify(state.gamesHold.running)
        verify(state.ratingsHold.running)
        state.restoreStartup("player")
        verify(state.gamesWait)
        verify(state.ratingsWait)
        state.reset()
        state.stageStartup({username: "player", games: games(0), ratings: ratings(0)})
        verify(!state.gamesHold.running)
        verify(!state.ratingsHold.running)
        state.restoreStartup("player")
        compare(state.gamesWait, null)
        compare(state.ratingsWait, null)
        state.stageStartup({username: "player", games: games(60000), ratings: ratings(60000)})
        state.restoreStartup("someone")
        verify(!state.gamesHold.running)
        verify(!state.ratingsHold.running)
        compare(state.gamesWait, null)
        compare(state.ratingsWait, null)
    }

    // A games wait replayed at a restart keeps the saved games, and each one
    // on your move keeps its time left, aged by the saved list's age and
    // counted from when the waits arrived.
    function test_aStartupWaitKeepsTheSavedGamesAndTheirClocks() {
        var state = createTemporaryObject(readStateComponent, testCase)
        state.stageStartup({username: "player", games: {retry_after_ms: 60000, message: "Paused",
            cached_games: {age_ms: 5000, games: [
                {game_id: "mine", is_my_turn: true, correspondence_seconds_left: 3600},
                {game_id: "theirs", is_my_turn: false, correspondence_seconds_left: 7200}]}}})
        var received = state.startup.clocksReceivedAt
        state.restoreStartup("player")
        compare(state.gamesWait.message, "Paused")
        compare(state.gamesWait.games.map(function(game) { return game.game_id }), ["mine", "theirs"])
        compare(Object.keys(state.gamesWait.clocks), ["mine"])
        compare(state.gamesWait.clocks.mine.remainingMs, 3600000 - 5000)
        compare(state.gamesWait.clocks.mine.receivedAtMs, received)
    }

    // A finish is noted once per game; an id that is no string, or empty,
    // never. The last 128 are kept, as the backend keeps its finished games.
    function test_finishesAreNotedOnceAndTheLast128Kept() {
        var state = createTemporaryObject(readStateComponent, testCase)
        verify(!state.rememberRatingGame(""))
        verify(!state.rememberRatingGame(5))
        verify(state.rememberRatingGame("game0000"))
        verify(!state.rememberRatingGame("game0000"))
        for (var i = 1; i <= 128; ++i) verify(state.rememberRatingGame("game" + i))
        compare(state.ratingsSeenGameIds.length, 128)
        verify(state.rememberRatingGame("game0000"), "the oldest was let go")
        state.gamesWait = {message: "", games: [], clocks: {}, finished: []}
        for (var j = 0; j < 129; ++j) state.applyGameEvent({type: "GameFinished", game_id: "done" + j}, 0)
        compare(state.gamesWait.finished.length, 128)
        compare(state.gamesWait.finished[0], "done1")
    }

    // In the list saved for a wait: a finish takes its game off unless it
    // only says more about one already heard; a board's turn with no
    // position to compare, at the turn the row shows, leaves the row and
    // its clock; and an empty FEN shows no position.
    function test_theSavedListTakesFinishesAndLeavesUnchangedTurns() {
        var state = createTemporaryObject(readStateComponent, testCase)
        state.gamesWait = {message: "", finished: [], games: [
            {game_id: "first001", is_my_turn: false, speed: "blitz"},
            {game_id: "deadline", is_my_turn: true, speed: "correspondence", correspondence_seconds_left: 3600},
            {game_id: "theirs01", is_my_turn: false, speed: "blitz"}
        ], clocks: {deadline: {remainingMs: 3600000, receivedAtMs: 0}}}
        function ids() { return state.gamesWait.games.map(function(game) { return game.game_id }) }
        state.applyGameEvent({type: "GameFinished", game_id: "first001", metadata_only: false}, 0)
        compare(ids(), ["deadline", "theirs01"])
        state.applyGameEvent({type: "GameFinished", game_id: "theirs01", metadata_only: true}, 0)
        compare(ids(), ["deadline", "theirs01"])
        state.applyBoardTurn("deadline", true, null)
        compare(state.gamesWait.games[0].correspondence_seconds_left, 3600)
        compare(state.gamesWait.clocks.deadline.remainingMs, 3600000)
        verify(!state.showsPosition(""))
    }
}

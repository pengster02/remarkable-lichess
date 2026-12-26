import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// A Home opened again starts from the games and ratings last read
// (HomeReadState.lastGames, main.qml's ratings), so its first frame shows
// them rather than "Loading your games…" a moment before the backend's
// cached lists land. Those lists are still asked for and still replace it.
TestCase {
    name: "HomeReturn"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property double clockNow: 1000000
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"

    function init() {
        SeekMemory.reset()
        clockNow = 1000000
        SteadyClock.reset(function() { return clockNow })
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
    }

    function cleanup() {
        SteadyClock.reset()
    }

    // Two correspondence games, yours to move first.
    function listedGames() {
        return [
            {game_id: "yours", is_my_turn: true, speed: "correspondence", fen: startFen, last_move: "",
             color: "white", opponent_name: "Ana", correspondence_seconds_left: 7200},
            {game_id: "theirs", is_my_turn: false, speed: "correspondence", fen: afterE4, last_move: "e2e4",
             color: "white", opponent_name: "Ben"}
        ]
    }

    function listedRatings() {
        return [{speed: "blitz", rating: 1500}, {speed: "correspondence", rating: 1620}]
    }

    function sent(type) {
        return endpoint.sentMessages.filter(function(message) { return message.type === type })
    }

    function latestHomeRequest() {
        var requests = sent("RequestHome")
        return requests[requests.length - 1]
    }

    function gameIds(home) {
        return home.ongoingGames.map(function(game) { return game.game_id })
    }

    function shown(home, name) {
        var item = findChild(home, name)
        verify(item, name)
        return item.visible
    }

    // Signed in, with Home's first reads answered.
    function signInAndRead(read) {
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(String(screen.source).split("/").pop(), "HomeScreen.qml")
        var request = latestHomeRequest()
        endpoint.reply(Object.assign({type: "HomeState", request_id: request.request_id, wifi_connected: true,
                                      ongoing_games: listedGames()}, read || {}))
        endpoint.reply({type: "HomeRatings", request_id: request.request_id, ratings: listedRatings()})
        compare(gameIds(screen.item), ["yours", "theirs"])
        compare(screen.item.ratings.length, 2)
    }

    function leave() {
        app.navigateTo("SettingsScreen.qml")
        verify(!screen.item.hasOwnProperty("ongoingGames"))
    }

    function comeBack() {
        app.navigateTo("HomeScreen.qml")
        verify(screen.item.hasOwnProperty("ongoingGames"))
        return screen.item
    }

    // The first frame after a return holds the games and ratings last read,
    // shown as the backend's cached lists are, and Home still asks for those
    // lists: the backend's own replace them, then the reads.
    function test_aReturnShowsTheLastGamesAndRatingsBeforeAnyReply() {
        signInAndRead({more_on_lichess: true, unlisted_my_turn: 3})
        leave()
        var asked = sent("RequestHome").length
        var home = comeBack()
        compare(gameIds(home), ["yours", "theirs"])
        verify(!shown(home, "homeGamesLoading"), "no \"Loading your games…\"")
        verify(shown(home, "cachedHomeGamesStatus"), "shown as a cached list")
        verify(!home.loadedOnce)
        compare(home.ratings, listedRatings())
        verify(shown(home, "homeRatingsSection"))
        verify(shown(home, "unlistedGamesNotice"), "the counts of the last read")
        compare(home.unlistedMyTurn, 3)
        verify(findChild(home, "homeGameOpponent"), "the rows are built")

        compare(sent("RequestHome").length, asked + 1)
        var request = latestHomeRequest()
        compare(request.replay_cached, true, "the backend's cached lists are still asked for")
        verify(!request.games_only)

        // The backend's cached list stands in its place, then the read.
        var cached = listedGames().slice(1)
        endpoint.reply({type: "HomeGamesCached", request_id: request.request_id,
                        cached_games: {games: cached, age_ms: 0}})
        compare(gameIds(home), ["theirs"])
        verify(shown(home, "cachedHomeGamesStatus"))
        endpoint.reply({type: "HomeRatingsCached", request_id: request.request_id,
                        ratings: [{speed: "blitz", rating: 1510}]})
        compare(home.ratings.length, 1)
        endpoint.reply({type: "HomeState", request_id: request.request_id, wifi_connected: true,
                        ongoing_games: listedGames()})
        compare(gameIds(home), ["yours", "theirs"])
        verify(!shown(home, "cachedHomeGamesStatus"))
        verify(home.loadedOnce)
        compare(home.unlistedMyTurn, 0)
    }

    // No list has been read yet: Home says it is loading, as before.
    function test_theFirstHomeAfterSignInSaysItIsLoading() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        var home = screen.item
        compare(home.ongoingGames.length, 0)
        verify(shown(home, "homeGamesLoading"))
        verify(!shown(home, "cachedHomeGamesStatus"))
        verify(!shown(home, "homeRatingsSection"))
        compare(latestHomeRequest().replay_cached, true)
    }

    // A move made on a board turns its row, as a cached list's would be,
    // and the row's time left goes with the turn it described.
    function test_aMoveMadeOnTheBoardShowsOnTheReturn() {
        signInAndRead()
        app.openGame("yours")
        endpoint.reply({type: "BoardState", game_id: "yours", fen: afterE4, turn: "black", your_color: "white",
                        last_move: ["e2", "e4"], white_time_ms: 0, black_time_ms: 0, legal_moves: [],
                        position_history: [startFen, afterE4], move_history: ["e2e4"]})
        var home = comeBack()
        compare(gameIds(home), ["yours", "theirs"])
        var row = home.ongoingGames[0]
        compare(row.is_my_turn, false)
        compare(row.fen, afterE4.split(" ")[0])
        compare(row.last_move, "e2e4")
        compare(home.correspondenceRemainingMs("yours"), null, "no time left from the turn before")
    }

    // A game that ended while Home was closed stays out, even once a cached
    // list that predates the finish lists it again.
    function test_aGameFinishedAwayStaysOut() {
        signInAndRead()
        leave()
        endpoint.reply({type: "GameFinished", game_id: "yours", rated: false})
        var home = comeBack()
        compare(gameIds(home), ["theirs"])
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest().request_id,
                        cached_games: {games: listedGames(), age_ms: 1000}})
        compare(gameIds(home), ["theirs"], "the finish outranks the older list")
    }

    // An account event's row while Home was closed is the row shown.
    function test_anAccountEventAwayShowsOnTheReturn() {
        signInAndRead()
        leave()
        endpoint.reply({type: "HomeGameUpdated", game: Object.assign({}, listedGames()[1],
                        {is_my_turn: true, fen: startFen, last_move: "e7e5", correspondence_seconds_left: 3600})})
        var home = comeBack()
        var theirs = home.ongoingGames.filter(function(game) { return game.game_id === "theirs" })[0]
        compare(theirs.is_my_turn, true)
        compare(theirs.last_move, "e7e5")
        compare(home.correspondenceRemainingMs("theirs"), 3600000)
    }

    // A read a board made while Home was closed replaces the list, as it
    // replaces the backend's.
    function test_aReadMadeAwayReplacesTheList() {
        signInAndRead()
        app.openGame("yours")
        app.rereadAccountGames()
        var request = latestHomeRequest()
        compare(request.games_only, true)
        endpoint.reply({type: "HomeState", request_id: request.request_id, wifi_connected: true,
                        ongoing_games: [listedGames()[1],
                                        {game_id: "new", is_my_turn: true, speed: "correspondence", fen: startFen,
                                         color: "black", opponent_name: "Cy"}]})
        var home = comeBack()
        compare(gameIds(home), ["theirs", "new"])
    }

    // Left before its read landed, Home comes back with the backend's cached
    // list it had, which keeps the last read's counts.
    function test_aCachedListIsWhatTheNextReturnShows() {
        signInAndRead({more_on_lichess: true})
        leave()
        comeBack()
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest().request_id,
                        cached_games: {games: listedGames().slice(1), age_ms: 0}})
        leave()
        var home = comeBack()
        compare(gameIds(home), ["theirs"])
        verify(home.moreGamesOnLichess)
    }

    // A failed read's cached list is what the next return shows.
    function test_aFailedReadsListIsWhatTheNextReturnShows() {
        signInAndRead()
        leave()
        comeBack()
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest().request_id, wifi_connected: false,
                        message: "Can't reach Lichess. Check your connection and retry.",
                        cached_games: {games: listedGames().slice(1), age_ms: 0}})
        leave()
        compare(gameIds(comeBack()), ["theirs"])
    }

    // A read made before Lichess caught up with a finish still lists the
    // game: it stays out.
    function test_aReadStillListingAFinishedGameLeavesItOut() {
        signInAndRead()
        app.openGame("yours")
        endpoint.reply({type: "GameFinished", game_id: "yours", rated: false})
        app.navigateTo("SettingsScreen.qml")
        app.rereadAccountGames()
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest().request_id, wifi_connected: true,
                        ongoing_games: listedGames()})
        var home = comeBack()
        compare(gameIds(home), ["theirs"])
        endpoint.reply({type: "HomeGamesCached", request_id: latestHomeRequest().request_id,
                        cached_games: {games: listedGames(), age_ms: 0}})
        compare(gameIds(home), ["theirs"], "nor does the cached list bring it back")
    }

    // With no game left the return still says it is loading, and a read
    // that still lists the games seen to finish leaves them out.
    function test_gamesFinishedAwayStayOutWithNoGameLeft() {
        signInAndRead()
        leave()
        endpoint.reply({type: "GameFinished", game_id: "yours", rated: false})
        endpoint.reply({type: "GameFinished", game_id: "theirs", rated: false})
        var home = comeBack()
        compare(home.ongoingGames.length, 0)
        verify(shown(home, "homeGamesLoading"))
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest().request_id, wifi_connected: true,
                        ongoing_games: listedGames()})
        compare(home.ongoingGames.length, 0)
        verify(shown(home, "homeGamesEmpty"))
    }

    function invitation(id) {
        return {id: id, challenger: "Dee", time_control: "correspondence", days_per_turn: 3}
    }

    // The challenge lists last sent are in the first frame too, and the
    // backend's are still asked for.
    function test_aReturnShowsTheLastChallenges() {
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", cached: false, challenges: [invitation("invite")],
                        outgoing: [{id: "sent", destination: "Eve", time_control: "correspondence", days_per_turn: 1},
                                   {destination: "No id"}]})
        leave()
        var asked = sent("RequestChallenges").length
        var home = comeBack()
        compare(home.pendingChallenges.map(function(c) { return c.id }), ["invite"])
        compare(home.sentChallenges.map(function(c) { return c.id }), ["sent"])
        verify(shown(home, "homeChallengesSection"))
        verify(shown(home, "homeSentChallengesSection"))
        compare(sent("RequestChallenges").length, asked + 1)
        compare(sent("RequestChallenges")[asked].replay_cached, true)
        endpoint.reply({type: "PendingChallenges", cached: true, challenges: [], outgoing: []})
        compare(home.pendingChallenges.length, 0, "the backend's list replaces them")
    }

    // An invitation answered since, or one withdrawn, is not shown again.
    function test_anAnsweredChallengeIsLeftOutOfTheReturn() {
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", challenges: [invitation("invite"), invitation("other")],
                        outgoing: [{id: "sent", destination: "Eve", time_control: "correspondence"}]})
        verify(app.respondToChallenge("decline", "invite"))
        var request = sent("DeclineChallenge")[0]
        endpoint.reply({type: "ChallengeDeclined", challenge_id: "invite", request_id: request.request_id})
        verify(app.respondToChallenge("withdraw", "sent"))
        endpoint.reply({type: "ChallengeCancelled", challenge_id: "sent",
                        request_id: sent("CancelChallenge")[0].request_id})
        leave()
        var home = comeBack()
        compare(home.pendingChallenges.map(function(c) { return c.id }), ["other"])
        compare(home.sentChallenges.length, 0)
    }

    // A challenge whose answer is still on its way is told by the line
    // under its section until Lichess lists it again; the rest show at once.
    function test_aChallengeStillBeingAnsweredIsToldByItsLine_data() {
        return [
            {tag: "accept", action: "accept", id: "invite", line: "pendingInvitationStatus",
             incoming: ["other"], outgoing: ["sent", "later"], text: "Accepting challenge…"},
            {tag: "decline", action: "decline", id: "invite", line: "pendingInvitationStatus",
             incoming: ["other"], outgoing: ["sent", "later"], text: "Declining challenge…"},
            {tag: "withdraw", action: "withdraw", id: "sent", line: "pendingWithdrawalStatus",
             incoming: ["invite", "other"], outgoing: ["later"], text: "Withdrawing challenge…"}
        ]
    }

    function test_aChallengeStillBeingAnsweredIsToldByItsLine(data) {
        signInAndRead()
        var list = {type: "PendingChallenges", challenges: [invitation("invite"), invitation("other")],
                    outgoing: [{id: "sent", destination: "Eve", time_control: "correspondence"},
                               {id: "later", destination: "Fay", time_control: "correspondence"}]}
        endpoint.reply(list)
        verify(app.respondToChallenge(data.action, data.id))
        leave()
        var home = comeBack()
        compare(home.pendingChallengeId, data.id)
        compare(home.pendingChallenges.map(function(c) { return c.id }), data.incoming)
        compare(home.sentChallenges.map(function(c) { return c.id }), data.outgoing)
        verify(shown(home, data.line))
        compare(findChild(home, data.line).text, data.text)
        endpoint.reply(list)
        verify(!shown(home, data.line), "Lichess's list shows it again, with its answer on the way")
        compare(home.pendingChallenges.length + home.sentChallenges.length, 4)
        leave()
        home = comeBack()
        compare(home.pendingChallenges.length + home.sentChallenges.length, 3, "until the answer lands")
    }

    // A token that may not read challenges leaves both lists empty.
    function test_anUnreadableListLeavesTheReturnWithoutChallenges() {
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", challenges: [invitation("invite")]})
        endpoint.reply({type: "ChallengesLoadFailed", retryable: false, message: "No permission to read challenges."})
        leave()
        var home = comeBack()
        compare(home.pendingChallenges.length, 0)
        compare(home.sentChallenges.length, 0)
    }

    // A clock shown on the return has run while Home was closed.
    function test_aClockShownOnTheReturnHasRunMeanwhile() {
        signInAndRead()
        compare(screen.item.correspondenceRemainingMs("yours"), 7200000)
        leave()
        clockNow += 1800000
        var home = comeBack()
        compare(home.correspondenceRemainingMs("yours"), 5400000)
    }

    // A wait Lichess asked for still shows its own list and message, and
    // asks for nothing until it ends.
    function test_aWaitIsStillShownAsAWait() {
        signInAndRead()
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest().request_id, wifi_connected: true,
                        lichess_answered: true, retry_after_ms: 60000,
                        message: "Lichess is limiting requests. Try again in 1 minute.",
                        cached_games: {games: listedGames().slice(0, 1), age_ms: 0}})
        leave()
        var asked = sent("RequestHome").length
        var home = comeBack()
        compare(gameIds(home), ["yours"])
        verify(!home.displayingGamesCache)
        verify(home.loadError.indexOf("limiting") !== -1)
        compare(sent("RequestHome").length, asked)
    }

    // Signing out forgets the account's games and ratings: the next
    // account's first Home is loading, not showing them.
    function test_signingOutForgetsTheGamesAndRatings() {
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", challenges: [invitation("invite")]})
        endpoint.reply({type: "SignedOut"})
        compare(String(screen.source).split("/").pop(), "LoginScreen.qml")
        endpoint.reply({type: "TokenVerified", username: "someone else"})
        var home = screen.item
        compare(home.ongoingGames.length, 0)
        compare(home.ratings.length, 0)
        verify(shown(home, "homeGamesLoading"))
        compare(home.pendingChallenges.length, 0)
        compare(home.readState.lastGames, null)
    }

    // So does another account signed in straight over this one.
    function test_anotherAccountStartsWithoutTheGamesAndRatings() {
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", challenges: [invitation("invite")]})
        leave()
        endpoint.reply({type: "TokenVerified", username: "someone else"})
        var home = screen.item
        compare(home.ongoingGames.length, 0)
        compare(home.ratings.length, 0)
        compare(home.pendingChallenges.length, 0)
        verify(shown(home, "homeGamesLoading"))
    }

    // The same account signed in again keeps its list.
    function test_theSameAccountAgainKeepsItsList() {
        signInAndRead()
        leave()
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(gameIds(screen.item), ["yours", "theirs"])
    }

    // A Home left in the moment it opened runs nothing of its own once it
    // is let go: the look at where its cards stand, queued as its lists
    // are laid out, returns (round 218). Qt 6.12 warned "attempted to
    // evaluate a function in an invalid context" each time.
    function test_aHomeLeftAsItOpensRunsNothingAfterward() {
        failOnWarning(/invalid context/)
        signInAndRead()
        endpoint.reply({type: "PendingChallenges", challenges: [invitation("invite")]})
        for (var round = 0; round < 3; ++round) {
            leave()
            comeBack()
            leave()
            wait(50)
        }
        var home = comeBack()
        wait(50)
        compare(gameIds(home), ["yours", "theirs"])
        compare(home.pendingChallenges.length, 1)
    }

    // Each Home read asked as Home opens is answered, as the backend would.
    function answerLatestRead() {
        var request = latestHomeRequest()
        endpoint.reply({type: "HomeState", request_id: request.request_id, wifi_connected: true,
                        ongoing_games: listedGames()})
        if (!request.games_only)
            endpoint.reply({type: "HomeRatings", request_id: request.request_id, ratings: listedRatings()})
        return request
    }

    // lila lets an account read its profile 30 times in 5 minutes, the
    // sign-in check's read among them. Home's openings read the ratings ten
    // times in that window at most; past that an opening reads the games
    // alone and shows the ratings last read, until the window moves on.
    // Refresh all still reads them.
    function test_quickReturnsKeepWithinLilasProfileReads() {
        signInAndRead()
        var home
        for (var opening = 2; opening <= 10; ++opening) {
            leave()
            home = comeBack()
            clockNow += 1000
            verify(!answerLatestRead().games_only, "opening " + opening + " reads the ratings")
        }
        leave()
        var asked = sent("RequestHomeRatings").length
        home = comeBack()
        var request = latestHomeRequest()
        compare(request.games_only, true, "the eleventh opening in the window reads the games alone")
        compare(sent("RequestHomeRatings").length, asked, "and no ratings read on its own")
        compare(home.ratings, listedRatings(), "the ratings last read stay shown")
        verify(!home.ratingsLoadPending)
        answerLatestRead()
        compare(home.ratings, listedRatings())
        compare(home.ratingsNotice, "")

        findChild(home, "homeRefreshButton").clicked()
        verify(!latestHomeRequest().games_only, "Refresh all still reads the ratings")
        answerLatestRead()

        // Five minutes after the first opening's read, an opening reads them again.
        clockNow += 300000 - 9000
        leave()
        home = comeBack()
        verify(!answerLatestRead().games_only)
    }
}

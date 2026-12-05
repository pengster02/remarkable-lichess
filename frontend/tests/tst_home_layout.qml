import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Layout and hierarchy of the Home screen on the Paper Pro Move canvas.
// Message handling is covered by tst_home_screen.qml and the Home cases in
// tst_app_message_routing.qml.
TestCase {
    id: testCase
    name: "HomeLayout"
    when: windowShown
    visible: true
    width: 954
    height: 1696
    property var sentMessages: []
    property var opened: []
    property var destinations: []
    property int requestSequence: 0

    Theme { id: theme }

    HomeScreen {
        id: home
        width: 954
        height: 1696
        username: "beezy93"
        backendSender: function(message) { testCase.sentMessages.push(message) }
        nextRequestId: function() { return ++testCase.requestSequence }
        navigateTo: function(screen) { testCase.destinations.push(screen) }
        openGame: function(gameId) { testCase.opened.push(gameId) }
        respondToChallenge: function(action, challengeId) {
            home.pendingInvitation = {action: action, challengeId: challengeId}
        }
    }

    function init() {
        sentMessages = []
        opened = []
        destinations = []
        width = 954
        home.loadedOnce = false
        home.loadError = ""
        home.challengesError = ""
        home.challengesRetryable = true
        home.actionError = ""
        home.pendingInvitation = null
        home.pendingChallenges = []
        home.ongoingGames = []
        home.ratings = []
        home.ratingsNotice = ""
    }

    function topOf(item) {
        return item.mapToItem(home, 0, 0).y
    }

    function bottomOf(item) {
        return topOf(item) + item.height
    }

    function loadGames(games) {
        home.refresh()
        home.handleMessage({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games})
        verify(waitForRendering(home))
    }

    function gameRows() {
        var section = findChild(home, "homeGamesSection")
        return Array.prototype.filter.call(section.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
    }

    function test_primaryActionLeadsTheHeaderRow() {
        var header = findChild(home, "homeHeader")
        var newGame = findChild(home, "homeNewGame")
        var history = findChild(home, "homeGameHistory")
        var settings = findChild(home, "homeSettings")
        var pager = findChild(home, "homePager")
        verify(header && newGame && history && settings && pager)
        verify(waitForRendering(home))
        // The top bar names the app and the account, so Home repeats neither
        // and opens on one row: New game first, filled and widest, then the
        // secondary destinations. The paged content starts below the row.
        compare(home.navigationTitle, "Lichess")
        compare(findChild(home, "homeUsername"), null)
        for (var item of [newGame, history, settings]) {
            verify(topOf(item) >= topOf(header) && bottomOf(item) <= bottomOf(header))
            verify(item.height >= theme.touchTarget && !item.contentItem.truncated)
        }
        verify(newGame.highlighted && !history.highlighted && !settings.highlighted)
        function leftOf(item) { return item.mapToItem(home, 0, 0).x }
        verify(leftOf(newGame) < leftOf(history) && leftOf(history) < leftOf(settings))
        verify(newGame.width > history.width && newGame.width > settings.width)
        compare(history.text, "History")
        verify(bottomOf(header) <= topOf(pager))

        mouseClick(newGame, newGame.width / 2, newGame.height / 2)
        mouseClick(history, history.width / 2, history.height / 2)
        mouseClick(settings, settings.width / 2, settings.height / 2)
        compare(destinations, ["SeekScreen.qml", "GameHistoryScreen.qml", "SettingsScreen.qml"])
    }

    function test_gameRowIsOneTargetAndMarksYourMove() {
        loadGames([
            {game_id: "mine", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
             correspondence_seconds_left: 90061},
            {game_id: "theirs", opponent_name: "Stockfish level 3", is_my_turn: false},
            {game_id: "atomic", opponent_name: "VariantPlayer", is_my_turn: true, variant: "atomic",
             board_supported: false}
        ])
        var rows = gameRows()
        compare(rows.length, 3)

        var mine = rows[0]
        var resume = findChild(mine, "homeResumeButton")
        compare(resume.width, mine.width)
        compare(resume.height, mine.height)
        verify(mine.height >= theme.touchTarget)
        compare(findChild(mine, "homeGameOpponent").text, "MagnusFan")
        compare(findChild(mine, "homeGameRating").text, "2241")
        verify(findChild(mine, "homeGameRating").visible)
        compare(findChild(mine, "homeGameSummary").text, "Your move · 1d 1h left")
        verify(mine.attention)
        verify(findChild(mine, "homeGameOpponent").font.bold && findChild(mine, "homeGameSummary").font.bold)
        // State is outline and weight, never a filled row.
        compare(String(mine.color), String(theme.buttonBackground))

        var theirs = rows[1]
        verify(!theirs.attention)
        compare(findChild(theirs, "homeGameSummary").text, "Their move")
        verify(!findChild(theirs, "homeGameOpponent").font.bold)
        verify(!findChild(theirs, "homeGameRating").visible)
        compare(String(theirs.color), String(mine.color))
        compare(theirs.height, mine.height)

        var unsupported = rows[2]
        verify(!unsupported.attention)
        verify(!findChild(unsupported, "homeResumeButton").visible)
        verify(findChild(unsupported, "homeUnsupportedGame").visible)
        verify(unsupported.height > mine.height)

        mouseClick(mine, mine.width / 2, mine.height / 2)
        mouseClick(theirs, theirs.width - 4, 4)
        mouseClick(unsupported, unsupported.width / 2, unsupported.height / 2)
        compare(opened, ["mine", "theirs"])
    }

    function test_longOpponentNamesElideBeforeTheRating() {
        loadGames([{game_id: "long", opponent_name: "an_extremely_long_lichess_username_value",
                    opponent_rating: 1999, is_my_turn: true}])
        var row = gameRows()[0]
        var name = findChild(row, "homeGameOpponent")
        var rating = findChild(row, "homeGameRating")
        verify(name.truncated)
        verify(rating.mapToItem(row, rating.width, 0).x <= row.width)
        verify(rating.mapToItem(row, 0, 0).x >= name.mapToItem(row, name.width, 0).x)
    }

    function test_gamesSectionHoldsLoadingEmptyAndFailureWhereRowsGo() {
        var loading = findChild(home, "homeGamesLoading")
        var empty = findChild(home, "homeGamesEmpty")
        var failure = findChild(home, "homeGamesLoadStatus")
        verify(loading.visible && !empty.visible && !failure.visible)
        verify(loading.height >= theme.listRowHeight)
        var refreshGames = findChild(home, "homeGamesRefreshButton")
        home.refresh()
        verify(home.gamesLoadPending && !refreshGames.enabled)
        compare(refreshGames.text, "Refresh games")
        var header = refreshGames.parent.parent
        verify(topOf(loading) >= bottomOf(header))

        loadGames([])
        verify(!loading.visible && empty.visible && !failure.visible)
        verify(topOf(empty) >= bottomOf(header))

        home.refreshGames(true)
        home.handleMessage({type: "HomeLoadFailed", request_id: home.homeRequestId,
                            message: "Can't reach Lichess. Check your connection and retry."})
        verify(!loading.visible && !empty.visible && failure.visible)
        compare(failure.text, "Can't reach Lichess. Check your connection and retry.")
        compare(refreshGames.text, "Retry games")
    }

    function test_ratingsUseAlignedColumns() {
        home.ratings = [{speed: "bullet", rating: 2104}, {speed: "blitz", rating: 2220},
                        {speed: "rapid", rating: 2284}, {speed: "classical", rating: 2150, provisional: true},
                        {speed: "correspondence", rating: 1990}]
        verify(waitForRendering(home))
        var cells = home.ratings.map(function(rating) {
            return findChild(home, "homeRating_" + rating.speed)
        })
        compare(findChild(home, "homeRatingLabel_correspondence").text, "Correspondence")
        verify(!findChild(home, "homeRatingLabel_correspondence").truncated)
        compare(cells[3].text, "2150?")
        // Three columns on the Paper Pro Move: the second row starts under the first.
        compare(topOf(cells[1]), topOf(cells[0]))
        compare(topOf(cells[2]), topOf(cells[0]))
        verify(topOf(cells[3]) > bottomOf(cells[0]))
        compare(cells[3].mapToItem(home, 0, 0).x, cells[0].mapToItem(home, 0, 0).x)
        compare(cells[4].mapToItem(home, 0, 0).x, cells[1].mapToItem(home, 0, 0).x)

        width = 1620
        verify(waitForRendering(home))
        for (var i = 1; i < cells.length; ++i) compare(topOf(cells[i]), topOf(cells[0]))
    }

    function test_fullRefreshFollowsTheContentItReloads() {
        loadGames([{game_id: "mine", opponent_name: "MagnusFan", is_my_turn: true}])
        // Answer the ratings read too: Refresh all leaves one still in flight alone.
        home.handleMessage({type: "HomeRatings", request_id: home.ratingsRequestId,
                            ratings: [{speed: "rapid", rating: 1500}]})
        verify(waitForRendering(home))
        var refreshGames = findChild(home, "homeGamesRefreshButton")
        var refreshAll = findChild(home, "homeRefreshButton")
        var ratings = findChild(home, "homeRatingsSection")
        var row = gameRows()[0]
        verify(bottomOf(refreshGames) <= topOf(row))
        verify(topOf(refreshAll) >= bottomOf(ratings))
        verify(!refreshAll.contentItem.truncated && refreshAll.height >= theme.touchTarget)

        sentMessages = []
        mouseClick(refreshAll, refreshAll.width / 2, refreshAll.height / 2)
        compare(sentMessages.map(function(message) { return message.type }), ["RequestHome", "RequestChallenges"])
        verify(!sentMessages[0].games_only)
    }

    function test_challengesLeadWithTheChallengerAndPrecedeGames() {
        loadGames([{game_id: "mine", opponent_name: "MagnusFan", is_my_turn: true}])
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "c1", challenger: "EndgameStudy", time_control: "correspondence", days_per_turn: 3,
             variant: "standard", rated: true, board_supported: true}
        ]})
        verify(waitForRendering(home))
        var decline = findChild(home, "homeDeclineChallenge")
        var accept = findChild(home, "homeAcceptChallenge")
        var row = decline.parent.parent
        var name = findChild(row, "homeChallengeName")
        compare(name.text, "EndgameStudy")
        verify(name.font.bold)
        compare(findChild(row, "homeChallengeDetails").text, "3 days per move · Rated · Standard")
        verify(accept.highlighted && !decline.highlighted)
        compare(topOf(accept), topOf(decline))
        verify(accept.height >= theme.touchTarget && decline.height >= theme.touchTarget)
        verify(bottomOf(row) <= topOf(gameRows()[0]))

        mouseClick(accept, accept.width / 2, accept.height / 2)
        compare(home.pendingChallengeId, "c1")
        compare(accept.text, "Accepting…")
        verify(!accept.enabled && !decline.enabled)
    }

    function test_noticesKeepTheirActionOnTheMessageLine() {
        home.handleMessage({type: "ChallengesLoadFailed", message: "Couldn't load challenges."})
        home.handleMessage({type: "ErrorMsg", message: "Challenge expired"})
        verify(waitForRendering(home))
        var message = findChild(home, "challengeListWaitMessage")
        var retry = findChild(home, "retryChallengesButton")
        verify(retry.visible && retry.height >= theme.touchTarget)
        verify(topOf(message) >= topOf(retry) && bottomOf(message) <= bottomOf(retry))
        var dismiss = findChild(home, "homeDismissActionError")
        compare(findChild(home, "homeActionErrorMessage").text, "Challenge expired")
        mouseClick(dismiss, dismiss.width / 2, dismiss.height / 2)
        compare(home.actionError, "")
        verify(!findChild(home, "homeActionErrorCard").visible)
    }
}

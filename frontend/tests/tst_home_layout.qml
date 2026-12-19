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
        home.sentChallenges = []
        home.challengeActionCoolingDown = false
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

    function loadGames(games, extra) {
        home.refresh()
        home.handleMessage(Object.assign({type: "HomeState", request_id: home.homeRequestId, ongoing_games: games},
                                         extra || {}))
        verify(waitForRendering(home))
    }

    function gameRows() {
        var section = findChild(home, "homeGamesSection")
        return Array.prototype.filter.call(section.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
    }

    // Lichess lists at most 50 ongoing games, so a full list may not be all.
    function test_aFullGameListCountsAsFiftyPlus() {
        function games(count) {
            var list = []
            for (var i = 0; i < count; ++i) list.push({game_id: "g" + i, opponent: "P" + i, is_my_turn: false, color: "white"})
            return list
        }
        var section = findChild(home, "homeGamesSection")
        loadGames(games(1))
        compare(findChild(section, "homeSectionCount").text, "1")
        loadGames(games(49))
        compare(findChild(section, "homeSectionCount").text, "49")
        loadGames(games(50))
        compare(findChild(section, "homeSectionCount").text, "50+")
        // A started game Lichess has not listed yet joins a full list.
        loadGames(games(51))
        compare(findChild(section, "homeSectionCount").text, "50+")
        loadGames([])
        verify(!findChild(section, "homeSectionCount").visible)
    }

    // The backend says when Lichess's list was full, and counts the games on
    // your move it left out (lila's nbMyTurn counts every game). The note
    // sits above the rows, where a long list does not page it away.
    function test_gamesLichessLeftOutAreNamed_data() {
        return [
            {tag: "full list", extra: {more_on_lichess: true},
             text: "Lichess lists 50 games at a time, so some may not be shown."},
            {tag: "games on your move left out", extra: {more_on_lichess: true, unlisted_my_turn: 3},
             text: "Lichess lists 50 games at a time: 3 more games on your move are not shown."},
            {tag: "one game on your move left out", extra: {more_on_lichess: true, unlisted_my_turn: 1},
             text: "Lichess lists 50 games at a time: 1 more game on your move is not shown."},
            {tag: "count as text", extra: {more_on_lichess: true, unlisted_my_turn: "3"},
             text: "Lichess lists 50 games at a time, so some may not be shown."},
            {tag: "fractional count", extra: {more_on_lichess: true, unlisted_my_turn: 2.5},
             text: "Lichess lists 50 games at a time, so some may not be shown."},
            {tag: "negative count", extra: {more_on_lichess: true, unlisted_my_turn: -1},
             text: "Lichess lists 50 games at a time, so some may not be shown."},
            {tag: "flag as text", extra: {more_on_lichess: "true"}, text: ""},
            {tag: "nothing left out", extra: {}, text: ""}
        ]
    }

    function test_gamesLichessLeftOutAreNamed(data) {
        var list = []
        for (var i = 0; i < 50; ++i) list.push({game_id: "g" + i, opponent: "P" + i, is_my_turn: i < 2, color: "white"})
        var notice = findChild(home, "unlistedGamesNotice")
        loadGames(list, data.extra)
        compare(notice.visible, data.text.length > 0)
        compare(notice.text, data.text)
        if (notice.visible) {
            var rows = gameRows()
            verify(rows.length > 0)
            var section = findChild(home, "homeGamesSection")
            verify(notice.mapToItem(section, 0, notice.height).y <= rows[0].mapToItem(section, 0, 0).y + 0.5)
        }
        // The next read that lists everything takes the note away.
        loadGames(list.slice(0, 10))
        verify(!notice.visible)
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

    // Placement fields as nowPlaying sends them.
    readonly property string ruyLopez: "r1bqkbnr/1ppp1ppp/p1n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R"
    readonly property string queensGambit: "rnbqkb1r/pppp1ppp/4pn2/8/2PP4/2N5/PP2PPPP/R1BQKBNR"

    function boardPieces(board) {
        return Array.prototype.filter.call(findChild(board, "miniBoardSquares").children, function(item) {
            return item.objectName === "miniBoardPiece"
        })
    }

    function lastMoveMarks(board) {
        return Array.prototype.filter.call(findChild(board, "miniBoardSquares").children, function(item) {
            return item.objectName === "miniBoardLastMove" && item.visible
        })
    }

    function pieceAt(board, code, column, row) {
        var size = board.squareSize
        return boardPieces(board).some(function(piece) {
            return piece.code === code && Math.floor(piece.x / size) === column && Math.floor(piece.y / size) === row
        })
    }

    function hasText(item) {
        for (var i = 0; i < item.children.length; ++i) {
            var child = item.children[i]
            if (child.visible && (child.text !== undefined && typeof child.font === "object" || hasText(child)))
                return true
        }
        return false
    }

    function test_gameRowLeadsWithABoardFromTheAccountsSide() {
        loadGames([
            {game_id: "white", opponent_name: "MagnusFan", opponent_rating: 2241, is_my_turn: true,
             correspondence_seconds_left: 90061, speed: "correspondence",
             fen: ruyLopez, color: "white", last_move: "a7a6"},
            {game_id: "black", opponent_name: "Opponent", is_my_turn: false, speed: "correspondence",
             fen: queensGambit, color: "black", last_move: "b1c3"}
        ])
        var rows = gameRows()
        var white = findChild(rows[0], "homeGameBoard")
        var black = findChild(rows[1], "homeGameBoard")
        verify(white.visible && black.visible)
        compare(white.width, theme.homeMiniBoardSize)
        compare(white.boardSize, theme.homeMiniBoardSize)

        // The board sits inside the row, before the text, and the row is still
        // one target: tapping the thumbnail opens the game.
        var opponent = findChild(rows[0], "homeGameOpponent")
        verify(topOf(white) >= topOf(rows[0]) && bottomOf(white) <= bottomOf(rows[0]))
        verify(white.mapToItem(rows[0], white.width, 0).x < opponent.mapToItem(rows[0], 0, 0).x)
        verify(rows[0].height >= theme.touchTarget && rows[0].height >= white.height)
        var resume = findChild(rows[0], "homeResumeButton")
        compare(resume.width, rows[0].width)
        compare(resume.height, rows[0].height)
        mouseClick(white, white.width / 2, white.height / 2)
        compare(opened, ["white"])
        compare(findChild(rows[0], "homeGameSummary").text, "Your move · 1d 1h left")

        // White's view: White's king on e1 is bottom row, fifth column.
        compare(boardPieces(white).length, 32)
        verify(pieceAt(white, "wK", 4, 7) && pieceAt(white, "bK", 4, 0))
        verify(pieceAt(white, "wB", 1, 3))
        // Black's view turns the board: Black's king on e8 is bottom row, fourth column.
        verify(pieceAt(black, "bK", 3, 7) && pieceAt(black, "wK", 3, 0))
        verify(pieceAt(black, "wN", 5, 2))

        // The last move is outlined on both squares, in board orientation.
        var marks = lastMoveMarks(black).map(function(mark) {
            return [mark.x / black.squareSize, mark.y / black.squareSize]
        })
        compare(marks, [[6, 0], [5, 2]])
        // White's a7a6 lies further down its board: a7 on the second row, a6 on the third.
        compare(lastMoveMarks(white).map(function(mark) {
            return [mark.x / white.squareSize, mark.y / white.squareSize]
        }), [[0, 1], [0, 2]])
        verify(lastMoveMarks(black)[0].border.width >= 2)
        // The 32 dark squares, and only they, carry the dark shade: a8 is light.
        for (var board of [white, black]) {
            var cells = Array.prototype.filter.call(findChild(board, "miniBoardSquares").children, function(item) {
                return item.objectName === "miniBoardDarkSquare"
            }).map(function(square) {
                compare(square.width, board.squareSize)
                return (square.y / board.squareSize) * 8 + square.x / board.squareSize
            }).sort(function(a, b) { return a - b })
            var dark = []
            for (var cell = 0; cell < 64; ++cell) {
                if ((cell % 8 + Math.floor(cell / 8)) % 2 === 1) dark.push(cell)
            }
            compare(cells, dark)
        }
        // A thumbnail, not a board: no coordinates or other text inside it.
        verify(!hasText(white) && !hasText(black))
    }

    function test_thumbnailFollowsBoardSettings() {
        loadGames([{game_id: "mine", opponent_name: "MagnusFan", is_my_turn: true,
                    fen: ruyLopez, color: "white", last_move: "a7a6"}])
        var board = findChild(gameRows()[0], "homeGameBoard")
        compare(lastMoveMarks(board).length, 2)
        verify(String(boardPieces(board)[0].source).indexOf("/cburnett/") !== -1)
        var brownDark = String(findChild(board, "miniBoardDarkSquare").color)

        home.pieceSet = "merida"
        home.boardTheme = "blue"
        home.highlightLastMove = false
        verify(waitForRendering(home))
        verify(String(boardPieces(board)[0].source).indexOf("/merida/") !== -1)
        verify(String(findChild(board, "miniBoardDarkSquare").color) !== brownDark)
        compare(lastMoveMarks(board).length, 0)
        home.pieceSet = "cburnett"
        home.boardTheme = "brown"
        home.highlightLastMove = true
    }

    // An invitation that arrives during a press pushes the games down
    // without renumbering them: the row that slid away from the finger is
    // not opened, and the next tap opens the game under it.
    function test_aRowThatSlidAwayMidPressDoesNotOpen() {
        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: []})
        loadGames([{game_id: "first", opponent_name: "First", is_my_turn: true},
                   {game_id: "second", opponent_name: "Second", is_my_turn: false}])
        var row = gameRows()[0]
        var resume = findChild(row, "homeResumeButton")
        var point = resume.mapToItem(home, resume.width / 2, resume.height / 2)
        var index = row.index
        mousePress(home, point.x, point.y)
        verify(resume.pressed)
        home.handleMessage({type: "PendingChallenges", challenges: [{id: "c1", challenger: "Kite"}], outgoing: []})
        verify(waitForRendering(home))
        compare(row.index, index)
        verify(resume.mapToItem(home, 0, 0).y > point.y, "the row moved off the press")
        mouseRelease(home, point.x, point.y)
        compare(opened, [])
        mouseClick(resume, resume.width / 2, resume.height / 2)
        compare(opened, ["first"])
    }

    // A game nobody has moved in yet has no last move: Lichess sends "".
    // The board still shows; nothing is outlined.
    function test_aGameWithNoMoveYetOutlinesNothing() {
        loadGames([{game_id: "fresh", opponent_name: "MagnusFan", is_my_turn: true,
                    fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", color: "white", last_move: ""}])
        var board = findChild(gameRows()[0], "homeGameBoard")
        verify(board.visible)
        compare(boardPieces(board).length, 32)
        compare(board.lastMoveIndexes, [])
        compare(lastMoveMarks(board).length, 0)
    }

    function test_rowsWithoutADrawablePositionStayTextOnly_data() {
        return [
            {tag: "older payload", fields: {}},
            {tag: "short placement", fields: {fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP", color: "white"}},
            {tag: "overfull rank", fields: {fen: "rnbqkbnr/ppppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"}},
            {tag: "unknown piece", fields: {fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBXR"}}
        ]
    }

    function test_rowsWithoutADrawablePositionStayTextOnly(data) {
        loadGames([
            Object.assign({game_id: "text", opponent_name: "MagnusFan", is_my_turn: true}, data.fields),
            {game_id: "board", opponent_name: "Opponent", is_my_turn: true, fen: ruyLopez, color: "white"}
        ])
        var rows = gameRows()
        verify(!findChild(rows[0], "homeGameBoard").visible)
        verify(findChild(rows[1], "homeGameBoard").visible)
        // The text takes the board's place rather than leaving a gap.
        var name = findChild(rows[0], "homeGameOpponent")
        verify(name.mapToItem(rows[0], 0, 0).x < theme.homeMiniBoardSize / 2)
        verify(rows[0].height >= theme.touchTarget && rows[0].height < rows[1].height)
        mouseClick(rows[0], rows[0].width / 2, rows[0].height / 2)
        compare(opened, ["text"])
    }

    function test_realTimeGamesNameTheirSpeedAndClock() {
        loadGames([
            {game_id: "blitz", opponent_name: "Fast", is_my_turn: true, speed: "blitz",
             clock_seconds_left: 151, clock_running: true},
            {game_id: "rapid", opponent_name: "Steady", is_my_turn: false, speed: "rapid", variant: "chess960"},
            {game_id: "first", opponent_name: "Fresh", is_my_turn: true, speed: "classical",
             clock_seconds_left: 3723},
            {game_id: "corr", opponent_name: "Slow", is_my_turn: true, speed: "correspondence",
             correspondence_seconds_left: 90061}
        ])
        var rows = gameRows()
        var summaries = rows.map(function(row) { return findChild(row, "homeGameSummary").text })
        compare(summaries, [
            "Your move · Blitz · 2:31 left",
            "Their move · Rapid · Chess960",
            "Your move · Classical · 1:02:03 left",
            // Correspondence is Home's usual game; the deadline says so.
            "Your move · 1d 1h left"
        ])
    }

    function test_boardRowsPageWhole() {
        var games = []
        for (var i = 0; i < 9; ++i) {
            games.push({game_id: "g" + i, opponent_name: "Opponent " + i, is_my_turn: i % 2 === 0,
                        fen: i % 2 ? queensGambit : ruyLopez, color: i % 2 ? "black" : "white",
                        last_move: i % 2 ? "b1c3" : "a7a6"})
        }
        loadGames(games)
        var pager = findChild(home, "homePager")
        var section = findChild(home, "homeGamesSection")
        verify(pager.pageCount > 1)
        var seen = {}
        for (var page = 1; page <= pager.pageCount; ++page) {
            var top = pager.contentY
            var bottom = top + pager.visiblePageHeight
            for (var row of gameRows()) {
                var rowTop = section.y + row.y
                var rowBottom = rowTop + row.height
                if (rowBottom <= top + 1 || rowTop >= bottom - 1) continue
                // A row on a page is never cut by its edge.
                verify(rowTop >= top - 1 && rowBottom <= bottom + 1, row.cardId + " on page " + page)
                seen[row.cardId] = true
            }
            if (page === pager.pageCount) break
            pager.pageDown()
            verify(waitForRendering(home))
            compare(pager.currentPage, page + 1)
        }
        compare(Object.keys(seen).length, games.length)
        pager.moveTo(0)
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

    // The backend lists the Chess960 rating after correspondence once one is
    // played (lila rates Chess960 at every speed on one perf): it reads
    // "Chess960" in its own cell, in the same columns, on each width.
    function test_aChess960RatingTakesItsOwnCell_data() {
        return [{tag: "Paper Pro Move", width: 954}, {tag: "Paper Pro", width: 1620}]
    }

    function test_aChess960RatingTakesItsOwnCell(data) {
        width = data.width
        home.ratings = [{speed: "ultraBullet", rating: 1702}, {speed: "bullet", rating: 2104},
                        {speed: "blitz", rating: 2220}, {speed: "rapid", rating: 2284},
                        {speed: "classical", rating: 2150}, {speed: "correspondence", rating: 1990},
                        {speed: "chess960", rating: 1875, provisional: true}]
        verify(waitForRendering(home))
        var label = findChild(home, "homeRatingLabel_chess960")
        var cell = findChild(home, "homeRating_chess960")
        compare(label.text, "Chess960")
        verify(!label.truncated)
        compare(cell.text, "1875?")
        var first = findChild(home, "homeRating_ultraBullet")
        var columns = label.parent.parent.columns
        verify(columns >= 3)
        var index = 6
        compare(cell.mapToItem(home, 0, 0).x,
                findChild(home, "homeRating_" + home.ratings[index % columns].speed).mapToItem(home, 0, 0).x)
        verify(cell.mapToItem(home, cell.width, 0).x <= home.width + 0.5)
        verify(topOf(cell) >= topOf(first))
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

    function sentRows() {
        var section = findChild(home, "homeSentChallengesSection")
        return Array.prototype.filter.call(section.children, function(row) {
            return row.objectName === "homeSentChallengeRow" && row.visible
        })
    }

    // A challenge the account sent stays on Lichess until someone answers it;
    // Home lists it under the invitations, with the opponent and the terms as
    // an invitation's, and Withdraw in place of Accept and Decline.
    function test_sentChallengesFollowInvitationsAndOfferWithdraw() {
        loadGames([{game_id: "mine", opponent_name: "MagnusFan", is_my_turn: true}])
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "c1", challenger: "EndgameStudy", time_control: "clock", limit_seconds: 300, increment_seconds: 3}
        ], outgoing: [
            {id: "s1", opponent: "Owl", opponent_title: "IM", opponent_rating: 1500, opponent_provisional: true,
             your_color: "black", time_control: "correspondence", days_per_turn: 3, rated: false, variant: "standard"}
        ]})
        verify(waitForRendering(home))
        var incoming = findChild(home, "homeChallengesSection")
        var section = findChild(home, "homeSentChallengesSection")
        verify(incoming.visible && section.visible)
        compare(findChild(section, "homeSectionTitle").text, "Sent challenges")
        compare(findChild(section, "homeSectionCount").text, "1")
        compare(sentRows().length, 1)
        var row = sentRows()[0]
        compare(findChild(row, "homeChallengeName").text, "IM Owl")
        compare(findChild(row, "homeChallengeRating").text, "1500?")
        compare(findChild(row, "homeChallengeDetails").text, "You play Black · 3 days per move · Casual · Standard")
        verify(!findChild(row, "homeAcceptChallenge").visible && !findChild(row, "homeDeclineChallenge").visible)
        var withdraw = findChild(row, "homeWithdrawChallenge")
        verify(withdraw.visible && withdraw.enabled && !withdraw.highlighted)
        compare(withdraw.text, "Withdraw")
        verify(withdraw.height >= theme.touchTarget && !withdraw.contentItem.truncated)
        // Beside the text, inside the card, and shorter than an invitation's
        // row, whose actions take a line of their own.
        var details = findChild(row, "homeChallengeDetails")
        var withdrawLeft = withdraw.mapToItem(row, 0, 0).x
        verify(details.mapToItem(row, 0, 0).x + details.width <= withdrawLeft)
        verify(withdrawLeft + withdraw.width <= row.width)
        verify(topOf(withdraw) >= topOf(row) && bottomOf(withdraw) <= bottomOf(row))
        verify(row.height < findChild(incoming, "homeAcceptChallenge").parent.parent.height)
        var width = withdraw.width
        verify(bottomOf(incoming) <= topOf(section))
        verify(bottomOf(section) <= topOf(gameRows()[0]))

        mouseClick(withdraw, withdraw.width / 2, withdraw.height / 2)
        compare(home.pendingChallengeAction, "withdraw")
        compare(home.pendingChallengeId, "s1")
        compare(withdraw.text, "Withdrawing…")
        compare(withdraw.width, width)
        verify(!withdraw.contentItem.truncated)
        verify(!withdraw.enabled && !findChild(incoming, "homeAcceptChallenge").enabled)
        // A withdrawal is not an answer to the invitations above it.
        verify(!findChild(incoming, "pendingInvitationStatus").visible)
        verify(!findChild(section, "pendingWithdrawalStatus").visible)

        // A read that no longer lists it while Lichess answers names the wait.
        home.handleMessage({type: "PendingChallenges", challenges: home.pendingChallenges, outgoing: []})
        verify(section.visible && findChild(section, "pendingWithdrawalStatus").visible)
        compare(findChild(section, "pendingWithdrawalStatus").text, "Withdrawing challenge…")
        home.pendingInvitation = null
        verify(!section.visible)

        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: [
            {id: "s1", opponent: "Owl", time_control: "clock", limit_seconds: 600, increment_seconds: 0}
        ]})
        verify(!incoming.visible && section.visible)
        home.handleMessage({type: "ChallengeCancelled", challenge_id: "s1", request_id: 7})
        compare(home.sentChallenges.length, 0)
        verify(!section.visible)
    }

    function test_sentChallengeListReadsWhatTheBackendSent_data() {
        return [
            {tag: "no outgoing field", outgoing: undefined, ids: []},
            {tag: "not a list", outgoing: {id: "s1"}, ids: []},
            {tag: "a row without an id", outgoing: [{opponent: "Owl"}, {id: "", opponent: "Hawk"}, {id: "s2", opponent: "Kite"}], ids: ["s2"]},
            {tag: "a row without a name", outgoing: [{id: "s3"}], ids: ["s3"], name: "Opponent"},
            {tag: "an open link challenge", outgoing: [{id: "s4", open: true, opponent_rating: 1500}], ids: ["s4"],
             name: "Open challenge", rating: ""},
            // The row the backend keeps for a real-time challenge whose
            // connection dropped, from the request alone.
            {tag: "a lost real-time challenge", outgoing: [{id: "wd000006", opponent: "Friend", your_color: "black",
             limit_seconds: 300, increment_seconds: 3, time_control: "clock", variant: "standard", rated: true}],
             ids: ["wd000006"], name: "Friend", rating: "", details: "You play Black · 5+3 · Rated · Standard"}
        ]
    }

    function test_sentChallengeListReadsWhatTheBackendSent(data) {
        home.sentChallenges = [{id: "old", opponent: "Stale"}]
        var msg = {type: "PendingChallenges", challenges: []}
        if (data.outgoing !== undefined) msg.outgoing = data.outgoing
        home.handleMessage(msg)
        compare(home.sentChallenges.map(function(challenge) { return challenge.id }), data.ids)
        verify(waitForRendering(home))
        compare(sentRows().length, data.ids.length)
        if (data.name) compare(findChild(sentRows()[0], "homeChallengeName").text, data.name)
        if (data.rating !== undefined) compare(findChild(sentRows()[0], "homeChallengeRating").text, data.rating)
        if (data.details) compare(findChild(sentRows()[0], "homeChallengeDetails").text, data.details)
    }

    // Lichess names every challenger and sends a title or a rating only
    // when there is one; a field that comes empty still leaves a plain row:
    // no stray space before the name, no "0" for a rating.
    function test_aChallengeWithEmptyFieldsStillReads_data() {
        return [
            {tag: "an empty name", fields: {challenger: ""}, name: "Opponent", rating: ""},
            {tag: "an empty title", fields: {challenger: "Owl", challenger_title: "", challenger_rating: 1500},
             name: "Owl", rating: "1500"},
            {tag: "a zero rating", fields: {challenger: "Owl", challenger_rating: 0}, name: "Owl", rating: ""},
            {tag: "a sent challenge's empty name", sent: true, fields: {opponent: "", opponent_title: "",
             opponent_rating: 0}, name: "Opponent", rating: ""}
        ]
    }

    function test_aChallengeWithEmptyFieldsStillReads(data) {
        var challenge = Object.assign({id: "c1", time_control: "unlimited"}, data.fields)
        home.handleMessage({type: "PendingChallenges", challenges: data.sent ? [] : [challenge],
                            outgoing: data.sent ? [challenge] : []})
        verify(waitForRendering(home))
        var row = data.sent ? sentRows()[0] : findChild(home, "homeDeclineChallenge").parent.parent
        verify(row && row.visible)
        compare(findChild(row, "homeChallengeName").text, data.name)
        var rating = findChild(row, "homeChallengeRating")
        compare(rating.text, data.rating)
        compare(rating.visible, data.rating.length > 0)
    }

    // The card's outline and its gaps: the name, a short gap, the terms, a
    // wider gap before a note that it cannot be played. The text runs to the
    // card's padding, and a name too long for the line elides there. The
    // actions use the cards' smaller type.
    function test_aChallengeCardsOutlineAndGaps() {
        var longName = "AnExtraordinarilyLongUsernameThatRunsPastTheCardsEdge"
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "c1", challenger: longName, time_control: "unlimited", variant: "crazyhouse",
             board_supported: false, board_unavailable_reason: "Crazyhouse cannot be played on the tablet."}
        ], outgoing: [{id: "s1", opponent: "Owl", time_control: "unlimited"}]})
        verify(waitForRendering(home))
        var incoming = findChild(home, "homeDeclineChallenge").parent.parent
        var sent = sentRows()[0]
        var rows = [incoming, sent]
        for (var i = 0; i < rows.length; ++i) {
            compare(rows[i].border.width, 1)
            compare(rows[i].border.color, theme.cardBorder)
            var name = findChild(rows[i], "homeChallengeName")
            var details = findChild(rows[i], "homeChallengeDetails")
            fuzzyCompare(details.mapToItem(rows[i], 0, 0).y,
                         name.mapToItem(rows[i], 0, name.height).y + theme.spacingXs / 3, 0.5)
        }
        var name = findChild(incoming, "homeChallengeName")
        var details = findChild(incoming, "homeChallengeDetails")
        var reason = findChild(incoming, "homeUnsupportedChallenge")
        verify(reason.visible)
        fuzzyCompare(reason.mapToItem(incoming, 0, 0).y,
                     details.mapToItem(incoming, 0, details.height).y + theme.spacingXs, 0.5)
        fuzzyCompare(details.mapToItem(incoming, details.width, 0).x, incoming.width - theme.spacingSmall, 0.5)
        verify(name.truncated)
        fuzzyCompare(name.mapToItem(incoming, name.width, 0).x, incoming.width - theme.spacingSmall, 0.5)
        var actions = [findChild(incoming, "homeAcceptChallenge"), findChild(incoming, "homeDeclineChallenge"),
                       findChild(sent, "homeWithdrawChallenge")]
        for (i = 0; i < actions.length; ++i) {
            verify(actions[i].compact)
            compare(actions[i].font.pixelSize, theme.fontLabel)
        }
    }

    // A sent challenge's Withdraw sits level with the middle of the text
    // beside it, however many lines the terms take.
    function test_withdrawSitsBesideTheText_data() {
        return [
            {tag: "one line of terms", opponent: "Owl", variant: "standard"},
            {tag: "terms that wrap", opponent: "IM Owl", variant: "chess960", rules: ["noAbort", "noRematch",
             "noGiveTime", "noClaimWin", "noEarlyDraw"]}
        ]
    }

    function test_withdrawSitsBesideTheText(data) {
        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: [
            {id: "s1", opponent: data.opponent, time_control: "clock", limit_seconds: 600, increment_seconds: 5,
             variant: data.variant, rated: true, your_color: "white", rules: data.rules || []}
        ]})
        verify(waitForRendering(home))
        var row = sentRows()[0]
        var withdraw = findChild(row, "homeWithdrawChallenge")
        var name = findChild(row, "homeChallengeName")
        var details = findChild(row, "homeChallengeDetails")
        var textTop = name.mapToItem(row, 0, 0).y
        var textBottom = details.mapToItem(row, 0, details.height).y
        // A name line and a line of terms already stand taller than it.
        verify(textBottom - textTop > withdraw.height)
        fuzzyCompare(withdraw.y + withdraw.height / 2, (textTop + textBottom) / 2, 0.5)
    }

    // Lichess no longer has it: it goes from either list, and a wait on
    // challenge actions shows by the sent list when no invitation does.
    function test_aGoneSentChallengeGoesAndAWaitIsNamed() {
        home.handleMessage({type: "PendingChallenges", challenges: [], outgoing: [
            {id: "s1", opponent: "Owl"}, {id: "s2", opponent: "Hawk"}
        ]})
        home.handleMessage({type: "ChallengeActionFailed", challenge_id: "s1", gone: true,
                            message: "That challenge is no longer open on Lichess."})
        compare(home.sentChallenges.map(function(challenge) { return challenge.id }), ["s2"])
        compare(home.actionError, "That challenge is no longer open on Lichess.")
        var section = findChild(home, "homeSentChallengesSection")
        var notice = findChild(section, "sentChallengeCooldownNotice")
        verify(!notice.visible)
        home.challengeActionCoolingDown = true
        verify(notice.visible)
        compare(notice.text, "Lichess is limiting challenge actions. Try again shortly.")
        verify(!findChild(sentRows()[0], "homeWithdrawChallenge").enabled)
        // With invitations listed, their section names the wait once.
        home.handleMessage({type: "PendingChallenges", challenges: [{id: "c1", challenger: "Kite"}],
                            outgoing: home.sentChallenges})
        verify(findChild(home, "challengeActionCooldownNotice").visible && !notice.visible)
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

    // An invitation reads as Lichess shows one: "IM Owl 1500?", then the
    // side accepting gives you, the terms and any rules. A long name elides
    // and the rating keeps its place.
    function test_anInvitationNamesItsChallengerSideAndRules() {
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "c1", challenger: "Owl", challenger_title: "IM", challenger_rating: 1500,
             challenger_provisional: true, your_color: "black", rules: ["noAbort", "noEarlyDraw", "future"],
             time_control: "clock", limit_seconds: 300, increment_seconds: 3, variant: "standard", rated: true,
             board_supported: true},
            {id: "c2", challenger: "AnExtraordinarilyLongUsername30", challenger_title: "WGM",
             challenger_rating: 2412, your_color: "random", time_control: "unlimited", rated: false,
             board_supported: true}
        ]})
        verify(waitForRendering(home))
        var declines = []
        var collect = function(item) {
            for (var i = 0; i < item.children.length; ++i) {
                if (item.children[i].objectName === "homeDeclineChallenge") declines.push(item.children[i])
                collect(item.children[i])
            }
        }
        collect(home)
        compare(declines.length, 2)
        var rowOf = function(id) {
            for (var i = 0; i < declines.length; ++i)
                if (declines[i].parent.parent.cardId === id) return declines[i].parent.parent
            return null
        }
        var first = rowOf("c1")
        var name = findChild(first, "homeChallengeName")
        var rating = findChild(first, "homeChallengeRating")
        compare(name.text, "IM Owl")
        compare(rating.text, "1500?")
        verify(!name.truncated)
        fuzzyCompare(topOf(rating) + rating.baselineOffset, topOf(name) + name.baselineOffset, 0.5)
        verify(rating.mapToItem(home, 0, 0).x >= name.mapToItem(home, name.width, 0).x)
        compare(findChild(first, "homeChallengeDetails").text,
                "You play Black · 5+3 · Rated · Standard · No abort · No early draw")
        // Playable: no note that it cannot be played, and Accept and Decline
        // share the width under the text, edge to edge.
        verify(!findChild(first, "homeUnsupportedChallenge").visible)
        var accept = findChild(first, "homeAcceptChallenge")
        var decline = findChild(first, "homeDeclineChallenge")
        var details = findChild(first, "homeChallengeDetails")
        fuzzyCompare(accept.width, decline.width, 0.5)
        fuzzyCompare(accept.mapToItem(first, 0, 0).x, details.mapToItem(first, 0, 0).x, 0.5)
        fuzzyCompare(decline.mapToItem(first, decline.width, 0).x, details.mapToItem(first, details.width, 0).x, 0.5)
        verify(accept.mapToItem(first, accept.width, 0).x < decline.mapToItem(first, 0, 0).x)

        var second = rowOf("c2")
        name = findChild(second, "homeChallengeName")
        rating = findChild(second, "homeChallengeRating")
        compare(rating.text, "2412")
        verify(rating.visible)
        var rowRight = second.mapToItem(home, second.width, 0).x
        verify(rating.mapToItem(home, rating.width, 0).x <= rowRight)
        compare(findChild(second, "homeChallengeDetails").text, "Random side · Unlimited · Casual")
        // Without a rating, the name has the line. Without board_supported
        // (the backend leaves it out when it has no answer), it is playable.
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "c3", challenger: "Visitor", your_color: "white", time_control: "unlimited"}
        ]})
        verify(waitForRendering(home))
        var row = findChild(home, "homeDeclineChallenge").parent.parent
        verify(!findChild(row, "homeUnsupportedChallenge").visible)
        verify(findChild(row, "homeAcceptChallenge").enabled)
        verify(!findChild(row, "homeChallengeRating").visible)
        compare(findChild(row, "homeChallengeName").text, "Visitor")
        compare(findChild(row, "homeChallengeDetails").text, "You play White · Unlimited")
    }

    // A From Position invitation shows its start, turned to the side you
    // would play, beside the text; the actions span the row under both.
    function test_aFromPositionInvitationShowsItsStart() {
        failOnWarning(/Binding loop/)
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "pos1", challenger: "Composer", your_color: "black", variant: "fromPosition",
             initial_placement: "4k3/8/8/8/8/8/8/4K2R", time_control: "correspondence", days_per_turn: 2,
             rated: false, board_supported: true}
        ]})
        verify(waitForRendering(home))
        var row = findChild(home, "homeDeclineChallenge").parent.parent
        var board = findChild(row, "homeChallengeBoard")
        verify(board.visible)
        compare(board.orientation, "black")
        var name = findChild(row, "homeChallengeName")
        verify(name.mapToItem(row, 0, 0).x >= board.mapToItem(row, board.width, 0).x)
        var accept = findChild(row, "homeAcceptChallenge")
        var decline = findChild(row, "homeDeclineChallenge")
        verify(topOf(accept) >= bottomOf(board))
        verify(accept.mapToItem(row, 0, 0).x <= board.mapToItem(row, 0, 0).x + 0.5)
        verify(bottomOf(decline) <= bottomOf(row))
        verify(accept.height >= theme.touchTarget)
        // A random side shows White at the bottom; no position, no board.
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "pos2", challenger: "Composer", your_color: "random", variant: "fromPosition",
             initial_placement: "4k3/8/8/8/8/8/8/4K2R", time_control: "unlimited", board_supported: true},
            {id: "plain", challenger: "Visitor", time_control: "unlimited", board_supported: true}
        ]})
        verify(waitForRendering(home))
        var boards = []
        var collect = function(item) {
            for (var i = 0; i < item.children.length; ++i) {
                if (item.children[i].objectName === "homeChallengeBoard") boards.push(item.children[i])
                collect(item.children[i])
            }
        }
        collect(home)
        var shown = boards.filter(function(item) { return item.visible })
        compare(shown.length, 1)
        compare(shown[0].orientation, "white")
    }

    // A reason long enough to wrap used to sit in an anchor chain that the
    // row's own height read while the delegate was created, and Qt reported a
    // binding loop on HomeChallengeRow.height. The row must lay out in one
    // pass, keep the reason whole, and keep both actions under it.
    function test_wrappedUnsupportedReasonLaysOutWithoutABindingLoop() {
        failOnWarning(/Binding loop/)
        var reason = "Lichess allows Blitz or slower for invitations played on the tablet."
        home.handleMessage({type: "PendingChallenges", challenges: [
            {id: "bullet", challenger: "FastPlayer", time_control: "clock", limit_seconds: 60,
             increment_seconds: 0, variant: "standard", rated: true,
             board_supported: false, board_unavailable_reason: reason}
        ]})
        verify(waitForRendering(home))
        var decline = findChild(home, "homeDeclineChallenge")
        var row = decline.parent.parent
        var explanation = findChild(row, "homeUnsupportedChallenge")
        compare(explanation.text, reason)
        verify(explanation.visible && explanation.lineCount > 1 && !explanation.truncated)
        verify(bottomOf(explanation) <= topOf(decline))
        verify(bottomOf(findChild(row, "homeChallengeDetails")) <= topOf(explanation))
        verify(bottomOf(decline) <= bottomOf(row))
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

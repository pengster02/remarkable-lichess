import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// Home builds a game row's thumbnail squares and pieces only once the row is
// on a page shown so far (HomeScreen.boardsByPage): a list of many games
// fills in about what its first page costs. An unbuilt thumbnail keeps its
// size, so the pages are where they would be with every board built.
TestCase {
    name: "HomeBoards"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    readonly property var fens: [
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1",
        "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    ]

    function init() {
        SeekMemory.reset()
        SteadyClock.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(String(screen.source).split("/").pop(), "HomeScreen.qml")
    }

    function games(count, from) {
        var list = []
        for (var index = from || 0; index < count; ++index) {
            list.push({game_id: "game" + index, opponent_name: "Opponent " + index, is_my_turn: index % 3 === 0,
                       fen: fens[index % fens.length], color: index % 2 ? "black" : "white", last_move: "e2e4",
                       speed: "correspondence", board_supported: true})
        }
        return list
    }

    function read(list) {
        var asked = endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" })
        endpoint.reply({type: "HomeState", request_id: asked[asked.length - 1].request_id, wifi_connected: true,
                        ongoing_games: list})
    }

    function gameRows() {
        var section = findChild(screen.item, "homeGamesSection")
        return Array.prototype.filter.call(section.children, function(row) {
            return row.modelData && row.modelData.game_id
        })
    }

    function squares(row) {
        return findChild(findChild(row, "homeGameBoard"), "miniBoardSquares")
    }

    function built(row) {
        var board = squares(row)
        return board.visible && Array.prototype.filter.call(board.children, function(item) {
            return item.objectName === "miniBoardDarkSquare"
        }).length === 32
    }

    function builtIds() {
        return gameRows().filter(built).map(function(row) { return row.modelData.game_id })
    }

    // Where a row starts in the pager's content.
    function rowTop(row) {
        return findChild(screen.item, "homeGamesSection").y + row.y
    }

    function pager() {
        return findChild(screen.item, "homePager")
    }

    function shownBottom() {
        return pager().contentY + pager().pageHeight
    }

    function leaveAndComeBack() {
        app.navigateTo("SettingsScreen.qml")
        verify(!screen.item.hasOwnProperty("ongoingGames"))
        app.navigateTo("HomeScreen.qml")
        verify(screen.item.hasOwnProperty("ongoingGames"))
    }

    // Every row on the first page has its board by the first frame, the
    // rows past what a page could hold have none, and the pages are where
    // they are with every board built.
    function test_aLongListBuildsTheShownPagesBoards() {
        read(games(30))
        waitForRendering(screen.item)
        var rows = gameRows()
        compare(rows.length, 30)
        verify(pager().pageCount > 2)
        rows.forEach(function(row) {
            if (rowTop(row) < shownBottom()) verify(built(row), row.modelData.game_id + " is on the first page")
        })
        var limit = screen.item.boardsOnAPage
        verify(limit < 30)
        rows.slice(limit).forEach(function(row) {
            verify(!built(row), row.modelData.game_id + " is past the first page")
            verify(findChild(row, "homeGameBoard").visible, "its thumbnail still holds its place")
            verify(!squares(row).visible)
            compare(Array.prototype.filter.call(squares(row).children, function(item) {
                return /^miniBoard(DarkSquare|Piece|LastMove)$/.test(item.objectName)
            }).length, 0, "no squares, pieces or last move")
        })
        var stops = JSON.stringify(pager().effectivePageStops)
        var heights = rows.map(function(row) { return row.height })
        screen.item.boardsByPage = false
        waitForRendering(screen.item)
        compare(builtIds().length, 30)
        compare(JSON.stringify(pager().effectivePageStops), stops)
        compare(gameRows().map(function(row) { return row.height }), heights)
    }

    // A page turn builds the boards it shows in the change that shows them,
    // and a board once built stays.
    function test_aPageTurnBuildsTheBoardsItShows() {
        read(games(30))
        waitForRendering(screen.item)
        var before = builtIds()
        pager().pageDown()
        pager().pageDown()
        var rows = gameRows()
        var shown = rows.filter(function(row) {
            return rowTop(row) >= pager().contentY && rowTop(row) < shownBottom()
        })
        verify(shown.length > 0)
        shown.forEach(function(row) { verify(built(row), row.modelData.game_id + " is shown") })
        var later = rows.filter(function(row) { return rowTop(row) >= shownBottom() + pager().pageHeight })
        verify(later.length > 0)
        later.forEach(function(row) { verify(!built(row), row.modelData.game_id + " is not shown yet") })
        var after = builtIds()
        before.forEach(function(id) { verify(after.indexOf(id) !== -1, id + " stays built") })
        pager().firstPage()
        compare(builtIds(), after, "turning back builds and drops nothing")
        pager().lastPage()
        compare(builtIds().length, 30)
    }

    // A row is due by where it is on the page, sections above the games
    // included: challenges that push the list down leave the rows below the
    // page unbuilt.
    function test_rowsBelowThePageWaitWhateverIsAboveTheGames() {
        var challenges = []
        for (var index = 0; index < 6; ++index)
            challenges.push({id: "invite" + index, challenger: "Dee", time_control: "correspondence", days_per_turn: 3})
        endpoint.reply({type: "PendingChallenges", challenges: challenges})
        read(games(30))
        waitForRendering(screen.item)
        var section = findChild(screen.item, "homeGamesSection")
        verify(section.y > gameRows()[0].height * 2, section.y)
        pager().pageDown()
        pager().pageDown()
        var rows = gameRows()
        rows.forEach(function(row, index) {
            if (index >= screen.item.boardsOnAPage)
                compare(built(row), rowTop(row) < shownBottom(), row.modelData.game_id)
        })
        verify(rows.some(function(row) {
            return row.y < shownBottom() && rowTop(row) >= shownBottom()
        }), "a row the offset alone keeps below the page")
    }

    // Back to a long list builds the first page's boards before its first
    // frame and leaves the rest for page turns.
    function test_aHomeOpenedAgainBuildsOnlyItsFirstPage() {
        read(games(30))
        waitForRendering(screen.item)
        leaveAndComeBack()
        var rows = gameRows()
        compare(rows.length, 30)
        var built0 = builtIds().length
        verify(built0 > 0 && built0 <= screen.item.boardsOnAPage, built0)
        waitForRendering(screen.item)
        rows.forEach(function(row, index) {
            compare(built(row), rowTop(row) < shownBottom() || index < screen.item.boardsOnAPage,
                    row.modelData.game_id)
        })
        verify(!built(rows[29]))
        pager().pageDown()
        rows.forEach(function(row) {
            if (rowTop(row) < shownBottom()) verify(built(row), row.modelData.game_id + " was shown")
        })
    }

    // A row a later read adds builds its board once placed on a shown page,
    // and a row of a short list builds with it.
    function test_rowsAReadAddsBuildOncePlaced() {
        read(games(2))
        compare(builtIds(), ["game0", "game1"])
        read(games(30))
        waitForRendering(screen.item)
        gameRows().forEach(function(row) {
            compare(built(row), rowTop(row) < shownBottom() || gameRows().indexOf(row) < screen.item.boardsOnAPage,
                    row.modelData.game_id)
        })
        verify(!built(gameRows()[29]))
    }

    // A row moved off the pages shown so far (a game ahead of it in the list)
    // keeps its board.
    function test_aBuiltBoardStaysWhenItsRowMovesOn() {
        read(games(12))
        waitForRendering(screen.item)
        var first = gameRows()[0]
        verify(built(first))
        var moved = games(30, 12).concat(games(12))
        read(moved)
        waitForRendering(screen.item)
        verify(rowTop(first) >= shownBottom(), "pushed past the first page")
        verify(built(first))
    }

    // A position the thumbnail cannot draw keeps the row text-only, built or not.
    function test_anUndrawablePositionStaysTextOnly() {
        var list = games(30)
        list[29].fen = "not a position"
        read(list)
        waitForRendering(screen.item)
        var last = gameRows()[29]
        verify(!findChild(last, "homeGameBoard").visible)
        pager().lastPage()
        verify(!findChild(last, "homeGameBoard").visible)
        verify(!squares(last).visible)
    }
}

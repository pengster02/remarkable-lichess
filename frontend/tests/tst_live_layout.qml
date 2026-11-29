import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Live game screen layout on the Paper Pro Move canvas: board size and
// coordinates, player card stability, the status strip, and how prompts and
// menus are composed over the board.
TestCase {
    id: testCase
    name: "LiveLayout"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    readonly property string start: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    readonly property string afterE4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    readonly property string afterE5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"

    property var app
    property var endpoint
    property var board

    Theme { id: theme }

    Component {
        id: playerBarComponent
        PlayerBar {}
    }

    function init() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("layout")
        board = findChild(app, "screenLoader").item
    }

    function snapshot(extra) {
        var state = {
            type: "BoardState", game_id: "layout", fen: afterE5, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
            legal_moves: [{from: "g1", to: "f3", promotion: null}, {from: "b1", to: "c3", promotion: null}],
            position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"],
            last_move: ["e7", "e5"], game_description: "Rated Rapid 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810}
        }
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    function open(extra) {
        endpoint.reply(snapshot(extra))
        verify(waitForRendering(board))
    }

    function rectIn(item, ancestor) {
        var p = item.mapToItem(ancestor, 0, 0)
        return {x: p.x, y: p.y, w: item.width, h: item.height}
    }

    function test_boardSpansTheExitSafeWidth() {
        open()
        var topBar = findChild(board, "topPlayerBar")
        var a8 = rectIn(findChild(board, "boardSquare-a8"), board)
        var h1 = rectIn(findChild(board, "boardSquare-h1"), board)
        fuzzyCompare(a8.x, theme.pageSideMargin, 0.5)
        fuzzyCompare(h1.x + h1.w, board.width - theme.pageSideMargin, 0.5)
        fuzzyCompare(a8.w * 8, topBar.width, 0.5)
        // The board starts right under the status strip, inside the frame.
        fuzzyCompare(a8.y, rectIn(topBar, board).y + topBar.height, 0.5)
    }

    function test_coordinatesSitInsideTheEdgeSquares() {
        open()
        var ranks = findChild(board, "boardRankLabels")
        var files = findChild(board, "boardFileLabels")
        var h8 = rectIn(findChild(board, "boardSquare-h8"), board)
        var a1 = rectIn(findChild(board, "boardSquare-a1"), board)
        var rankBox = rectIn(ranks, board)
        var fileBox = rectIn(files, board)
        // Ranks over the right-hand file, files over the bottom rank.
        fuzzyCompare(rankBox.x, h8.x, 0.5)
        fuzzyCompare(rankBox.y, h8.y, 0.5)
        fuzzyCompare(fileBox.x, a1.x, 0.5)
        fuzzyCompare(fileBox.y, a1.y, 0.5)
        var firstRank = ranks.children[0]
        var firstFile = files.children[0]
        compare(firstRank.text, "8")
        compare(firstRank.horizontalAlignment, Text.AlignRight)
        compare(firstRank.verticalAlignment, Text.AlignTop)
        compare(firstFile.text, "a")
        compare(firstFile.horizontalAlignment, Text.AlignLeft)
        compare(firstFile.verticalAlignment, Text.AlignBottom)
        verify(firstRank.font.pixelSize >= theme.fontSmall)
        // h8 is a dark square: its label takes the light tone, a1's too (dark).
        compare(firstRank.color, board.coordinateColor(false))
        compare(firstFile.color, board.coordinateColor(false))
        verify(Qt.colorEqual(board.coordinateColor(true), board.coordinateColor(true)))
        verify(!Qt.colorEqual(board.coordinateColor(true), board.coordinateColor(false)))
    }

    function test_boardKeepsItsSizeWhenTheGameEnds() {
        open()
        var square = findChild(board, "boardSquare-e4")
        var size = square.width
        var back = findChild(board, "boardBackButton")
        verify(!back.visible)
        endpoint.reply({type: "GameOver", game_id: "layout", result: "white", reason: "Resignation"})
        board.showGameOverDialog = false
        verify(back.visible)
        compare(square.width, size)
        var toolbar = findChild(board, "boardToolbar")
        verify(toolbar.mapToItem(board, 0, toolbar.height).y <= back.mapToItem(board, 0, 0).y)
    }

    function test_turnChangeKeepsTextInPlace() {
        open()
        var bottom = findChild(board, "bottomPlayerBar")
        var top = findChild(board, "topPlayerBar")
        var name = findChild(bottom, "playerNameText")
        var nameX = name.mapToItem(bottom, 0, 0).x
        var nameY = name.mapToItem(bottom, 0, 0).y
        verify(bottom.active && !top.active)
        var activeCard = findChild(bottom, "playerCard")
        var idleCard = findChild(top, "playerCard")
        verify(activeCard.border.width > idleCard.border.width)
        var activeChip = findChild(bottom, "playerClockChip")
        var idleChip = findChild(top, "playerClockChip")
        verify(activeChip.color.a > 0)
        compare(idleChip.color.a, 0)
        verify(idleChip.border.width > 0)

        endpoint.reply(snapshot({fen: afterE4, turn: "black", position_history: [start, afterE4],
                                 move_history: ["e4"], last_move: ["e2", "e4"]}))
        verify(!bottom.active && top.active)
        compare(name.mapToItem(bottom, 0, 0).x, nameX)
        compare(name.mapToItem(bottom, 0, 0).y, nameY)
        compare(activeChip.color.a, 0)
        verify(idleChip.color.a > 0)
    }

    function test_statusStripMarksWhoActs() {
        open()
        var top = findChild(board, "topPlayerBar")
        var status = findChild(top, "playerStatusText")
        var marker = findChild(top, "playerStatusMarker")
        var description = findChild(board, "gameDescriptionText")
        var card = findChild(top, "playerCard")
        compare(status.text, "Your move")
        verify(status.font.bold)
        verify(marker.color.a > 0)
        // Strip sits under the card; the time control is right-aligned on it.
        verify(status.mapToItem(top, 0, 0).y >= card.height)
        compare(description.text, "Rated Rapid 5+3")
        verify(description.width >= description.implicitWidth - 0.5)
        verify(description.mapToItem(top, 0, 0).x >= status.mapToItem(top, status.width, 0).x)

        endpoint.reply(snapshot({fen: afterE4, turn: "black", position_history: [start, afterE4],
                                 move_history: ["e4"], last_move: ["e2", "e4"]}))
        compare(status.text, "Waiting for opponent")
        verify(!status.font.bold)
        compare(marker.color.a, 0)
        verify(marker.border.width > 0)
    }

    function test_longStatusKeepsPriorityOverTheDescription() {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 862, showStatusLine: true, statusEmphasized: true,
            statusText: "Lichess move submission is temporarily unavailable"
        })
        var detail = createTemporaryObject(textComponent, testCase)
        bar.statusAccessory = detail
        detail.text = "Rated Classical 30+20"
        var status = findChild(bar, "playerStatusText")
        tryVerify(function() { return status.width > 0 })
        // The longest real status fits by stepping down to fontSmall at most.
        verify(!status.truncated)
        verify(status.font.pixelSize >= theme.fontSmall)
        compare(detail.width, 0)
        bar.statusText = "Your move"
        tryVerify(function() { return detail.width > 0 })
        verify(!status.truncated)
        verify(detail.width >= detail.implicitWidth - 0.5)
    }

    Component {
        id: textComponent
        Text {
            width: parent ? parent.width : 0
            height: parent ? parent.height : 0
            font.pixelSize: 30
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignRight
        }
    }

    function test_materialIsGroupedByRoleInEachPlayersOwnCard() {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 862, playerName: "Player", materialAdvantage: 2,
            capturedPieces: ["bP", "bN", "bP", "bQ", "bB", "bR"]
        })
        var codes = bar.capturedDisplay.map(function(item) { return item.code })
        compare(codes, ["bQ", "bR", "bB", "bN", "bP", "bP"])
        // Same-role pieces overlap; roles keep a visible gap.
        var offsets = bar.capturedDisplay.map(function(item) { return item.offset })
        verify(offsets[5] - offsets[4] < 1)
        verify(offsets[1] - offsets[0] > 1)
        var tray = findChild(bar, "playerCapturedPieces")
        var score = findChild(bar, "playerMaterialText")
        var name = findChild(bar, "playerNameText")
        compare(score.text, "+2")
        tryVerify(function() { return tray.width > 0 })
        // "+N" follows the tray on the material row, under the name.
        tryVerify(function() { return score.mapToItem(bar, 0, 0).x >= tray.mapToItem(bar, tray.width, 0).x })
        compare(score.mapToItem(bar, 0, 0).y, tray.mapToItem(bar, 0, 0).y)
        verify(tray.mapToItem(bar, 0, 0).y >= name.mapToItem(bar, 0, name.height).y)

        // An empty tray keeps its row, so the first capture moves nothing.
        var nameY = name.mapToItem(bar, 0, 0).y
        bar.capturedPieces = []
        bar.materialAdvantage = 0
        compare(name.mapToItem(bar, 0, 0).y, nameY)
        compare(findChild(bar, "playerMaterialRow").height, theme.liveMaterialRowHeight)
    }

    function test_menusOpenOnAnOpaquePageCover() {
        open()
        var cover = findChild(board, "boardPageCover")
        verify(!cover.visible)
        board.showGameActions = true
        verify(cover.visible)
        compare(cover.width, board.width)
        compare(cover.height, board.height)
        compare(cover.color.a, 1)
        var actions = findChild(board, "gameActionsLoader")
        verify(actions.z > cover.z)
        // Close is pinned in the footer of the Actions card.
        var close = findChild(actions.item, "closeGameActionsButton")
        verify(close && close.visible)
        mouseClick(close, close.width / 2, close.height / 2)
        verify(!board.showGameActions)
        verify(!cover.visible)

        board.showMoves = true
        verify(cover.visible)
        board.showMoves = false
        verify(!cover.visible)
    }

    function test_moveConfirmationDocksBelowTheBoardAndMarksTheTarget() {
        app.setMoveConfirmation(true)
        open()
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        var loader = findChild(board, "moveConfirmationLoader")
        verify(loader.item !== null)
        var h1 = findChild(board, "boardSquare-h1")
        var boardBottom = h1.mapToItem(board, 0, h1.height).y
        verify(loader.y >= boardBottom)
        // Your clock stays visible above the prompt.
        var bottomBar = findChild(board, "bottomPlayerBar")
        verify(loader.y >= bottomBar.mapToItem(board, 0, bottomBar.height).y)
        compare(board.promptDestination, "f3")
        verify(findChild(board, "boardSquare-f3").isHighlighted)
        verify(findChild(board, "boardSquare-g1").isSelected)
        verify(findChild(board, "boardPromptDock").visible)
        // Taps on the visible board are swallowed while the prompt is open.
        var c3 = findChild(board, "boardSquare-c3")
        var center = c3.mapToItem(board, c3.width / 2, c3.height / 2)
        mouseClick(board, center.x, center.y)
        verify(board.pendingMoveConfirmation !== null)
        board.cancelPendingMove()
        compare(board.promptDestination, "")
        verify(!findChild(board, "boardSquare-f3").isHighlighted)
        verify(!findChild(board, "boardPromptDock").visible)
    }

    function test_promotionAndResultDockBelowTheBoard() {
        var promotion = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        open({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
              legal_moves: [{from: "a7", to: "a8", promotion: "q"}, {from: "a7", to: "a8", promotion: "n"}]})
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var loader = findChild(board, "promotionLoader")
        verify(loader.item !== null)
        var a1 = findChild(board, "boardSquare-a1")
        var boardBottom = a1.mapToItem(board, 0, a1.height).y
        verify(loader.y >= boardBottom)
        verify(loader.height >= theme.liveDockedPromptMinHeight)
        verify(findChild(board, "boardSquare-a8").isHighlighted)
        loader.item.dismissed()

        endpoint.reply({type: "GameOver", game_id: "layout", result: "white", reason: "Checkmate"})
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null)
        verify(result.y >= boardBottom)
        verify(findChild(board, "boardResultDock").visible)
        var summary = findChild(result.item, "gameOverSummary")
        compare(summary.text, "You won · Checkmate")
        verify(findChild(result.item, "gameOverHomeButton").visible)
    }

    function test_shortScreensGrowDocksUpward() {
        testCase.height = 900
        open()
        board.moveConfirmation = true
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        var loader = findChild(board, "moveConfirmationLoader")
        verify(loader.item !== null)
        verify(loader.height >= theme.liveDockedPromptMinHeight * 2 / 3 - 0.5)
        verify(loader.y + loader.height <= board.height + 0.5)
        board.cancelPendingMove()
        testCase.height = 1696
    }

    function test_departedOpponentIsExplicit() {
        open({fen: afterE4, turn: "black", position_history: [start, afterE4], move_history: ["e4"],
              last_move: ["e2", "e4"], game_stream_connected: true,
              opponent_departure: {claim_win_in_seconds: 12}})
        var top = findChild(board, "topPlayerBar")
        compare(findChild(top, "playerStatusText").text, "Opponent left · claim in ~12s")
        verify(top.presenceAlert)
        var profile = findChild(top, "playerProfileText")
        compare(profile.text, "Disconnected")
        verify(profile.font.bold)
        endpoint.reply({type: "OpponentGone", game_id: "layout", gone: true, claim_win_in_seconds: 0})
        compare(findChild(top, "playerStatusText").text, "Opponent left · claim in Actions")
        endpoint.reply({type: "OpponentGone", game_id: "layout", gone: false})
        compare(findChild(top, "playerStatusText").text, "Waiting for opponent")
        verify(!top.presenceAlert)
    }
}

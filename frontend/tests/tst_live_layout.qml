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

    // Visible Text items under `item` that read exactly `text`, or every
    // non-empty one when `text` is undefined.
    function visibleTexts(item, text) {
        var found = []
        if (!item || !item.visible) return found
        if (item.elide !== undefined && item.width > 0 &&
                (text === undefined ? item.text.length > 0 : item.text === text)) found.push(item)
        for (var i = 0; i < item.children.length; i++)
            found = found.concat(visibleTexts(item.children[i], text))
        return found
    }

    function namedDescendants(item, name) {
        var found = []
        for (var i = 0; item && i < item.children.length; i++) {
            var child = item.children[i]
            if (child.objectName === name) found.push(child)
            found = found.concat(namedDescendants(child, name))
        }
        return found
    }

    // The recent-moves strip's score-sheet lines that are showing, in order.
    function shownLines(strip) {
        return namedDescendants(strip, "recentMoveLine").filter(function(line) { return line.visible })
    }

    function test_boardSpansTheExitSafeWidth() {
        open()
        var topBar = findChild(board, "topPlayerBar")
        var a8 = rectIn(findChild(board, "boardSquare-a8"), board)
        var h1 = rectIn(findChild(board, "boardSquare-h1"), board)
        // Whole-pixel squares, centered, losing under one square-pixel per side.
        compare(a8.w, Math.floor(a8.w))
        verify(topBar.width - a8.w * 8 < 8)
        fuzzyCompare(a8.x - theme.pageSideMargin, board.width - theme.pageSideMargin - (h1.x + h1.w), 0.5)
        verify(a8.x >= theme.pageSideMargin)
        // The board starts right under the status strip, inside the frame.
        fuzzyCompare(a8.y, rectIn(topBar, board).y + topBar.height, 0.5)
    }

    function test_coordinatesSitInsideTheEdgeSquares() {
        open()
        // No gutter: ranks run down the left file, files along the bottom rank.
        compare(findChild(board, "boardSquare-a8").rankLabel, "8")
        compare(findChild(board, "boardSquare-a1").rankLabel, "1")
        compare(findChild(board, "boardSquare-a1").fileLabel, "a")
        compare(findChild(board, "boardSquare-h1").fileLabel, "h")
        compare(findChild(board, "boardSquare-h8").rankLabel + findChild(board, "boardSquare-h8").fileLabel, "")
        board.manualFlip = true
        compare(findChild(board, "boardSquare-h1").rankLabel, "1")
        compare(findChild(board, "boardSquare-a8").fileLabel, "a")
        board.manualFlip = false
        // A light square on each player's right: a1 dark, h1 light, either
        // way up.
        for (var flipped of [false, true]) {
            board.manualFlip = flipped
            for (var file = 0; file < 8; file++) {
                for (var rank = 1; rank <= 8; rank++) {
                    var name = "abcdefgh"[file] + rank
                    compare(findChild(board, "boardSquare-" + name).isLight, (file + rank) % 2 === 0, name)
                }
            }
        }
        board.manualFlip = false
        var square = findChild(board, "boardSquare-e4")
        var size = square.width
        board.showCoordinates = false
        compare(findChild(board, "boardSquare-a8").rankLabel, "")
        compare(findChild(board, "boardSquare-a1").fileLabel, "")
        compare(square.width, size)
    }

    function test_boardKeepsItsSizeWhenTheGameEnds() {
        open()
        var square = findChild(board, "boardSquare-e4")
        var size = square.width
        var back = findChild(app, "topBarBackButton")
        verify(!back.visible)
        endpoint.finishGame("layout", "white", "Resignation")
        board.showGameOverDialog = false
        verify(back.visible)
        compare(square.width, size)
        var toolbar = findChild(board, "boardToolbar")
        verify(toolbar.mapToItem(board, 0, toolbar.height).y <= board.height)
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
        var title = findChild(app, "topBarTitle")
        var card = findChild(top, "playerCard")
        compare(status.text, "Your move")
        verify(status.font.bold)
        verify(marker.color.a > 0)
        // Strip sits under the card. The time control is the top bar's title,
        // whole and above the strip, and the screen does not repeat it.
        verify(status.mapToItem(top, 0, 0).y >= card.height)
        compare(title.text, "Rated Rapid 5+3")
        verify(title.visible && waitForRendering(title))
        verify(!title.truncated)
        verify(title.mapToItem(app, 0, title.height).y <= status.mapToItem(app, 0, 0).y)
        var shown = visibleTexts(app, "Rated Rapid 5+3")
        compare(shown.length, 1)
        verify(shown[0] === title)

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

    function test_aLongNoticeWrapsInTheBandBeforeItElides_data() {
        return [
            {tag: "service notice", width: 862, fullSize: true,
             text: "Lichess move submission is temporarily unavailable. Check the connection."},
            {tag: "departure at a narrow width", width: 520, fullSize: true,
             text: "Opponent left · you can claim victory"},
            // Three lines at the label size: two only at fontSmall.
            {tag: "notice that needs the smaller size", width: 654,
             text: "Lichess move submission is temporarily unavailable. Check the connection."},
            {tag: "premove notice", width: 600, fullSize: true,
             text: "Premove canceled: e2–e4 is no longer legal."},
            // The backend holds a move while the account's own takeback
            // stands and the game stream is down; 722 px is the status's
            // width in the landscape panel, the narrowest it gets.
            {tag: "move held for a takeback while reconnecting", width: 722 + theme.liveStatusMarkerSize + theme.spacingSmall + theme.spacingXs,
             text: "Reconnecting · Move not sent: Wait for the board to show whether your takeback was accepted."}
        ]
    }

    // The board's band has room for two lines: a long notice wraps there,
    // whole, rather than losing its end (the part that says what to do).
    function test_aLongNoticeWrapsInTheBandBeforeItElides(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: data.width, showStatusLine: true, statusLineHeight: theme.liveStatusBandHeight,
            statusText: data.text
        })
        var status = findChild(bar, "playerStatusText")
        tryVerify(function() { return status.width > 0 })
        verify(status.twoLines)
        verify(!status.truncated, data.text)
        verify(status.lineCount <= 2)
        verify(status.contentHeight <= theme.liveStatusBandHeight)
        // Two lines that fit at the label size keep it; only a notice that
        // needs it steps down.
        if (data.fullSize) verify(status.contentHeight >= 2 * labelMetrics.height - 1, status.contentHeight)
        // A short status keeps the full size on one line.
        bar.statusText = "Your move"
        tryVerify(function() { return status.lineCount === 1 })
        verify(!status.truncated)
    }

    FontMetrics {
        id: labelMetrics
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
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
        compare(offsets[0], 0)
        // A rook taken before the queen still follows her.
        bar.capturedPieces = ["bR", "bP", "bQ"]
        compare(bar.capturedDisplay.map(function(item) { return item.code }), ["bQ", "bR", "bP"])
        bar.capturedPieces = ["bP", "bN", "bP", "bQ", "bB", "bR"]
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

    // Menus use AppDialog's own page backdrop, not a screen-local cover.
    function verifyPageCover(dialog) {
        var cover = findChild(dialog, "dialogScrim")
        verify(cover && cover.visible)
        var origin = cover.mapToItem(board, 0, 0)
        compare(origin.x, 0)
        compare(origin.y, 0)
        compare(cover.width, board.width)
        compare(cover.height, board.height)
        compare(cover.color, theme.background)
        compare(cover.color.a, 1)
    }

    function test_menusOpenOnAnOpaquePageCover() {
        open()
        verify(!findChild(board, "boardPageCover"))
        board.showGameActions = true
        var actions = findChild(board, "gameActionsLoader")
        verifyPageCover(actions.item)
        // Close is pinned in the footer of the Actions card.
        var close = findChild(actions.item, "closeGameActionsButton")
        verify(close && close.visible)
        mouseClick(close, close.width / 2, close.height / 2)
        verify(!board.showGameActions)
        compare(actions.item, null)

        board.showMoves = true
        var moves = findChild(board, "moveHistoryLoader")
        verifyPageCover(moves.item)
        board.showMoves = false
        compare(moves.item, null)
    }

    function test_dockedPromptsPaintOnlyTheirDockInPageColor() {
        app.setConfirmMoves("always")
        open()
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        var loader = findChild(board, "moveConfirmationLoader")
        var cover = findChild(loader.item, "dialogScrim")
        compare(cover.color, theme.background)
        // The board above the dock stays in view.
        var h1 = findChild(board, "boardSquare-h1")
        verify(cover.mapToItem(board, 0, 0).y >= h1.mapToItem(board, 0, h1.height).y)
        board.cancelPendingMove()
    }

    function test_moveConfirmationDocksBelowTheBoardAndMarksTheTarget() {
        app.setConfirmMoves("always")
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
        // Source keeps the selection frame; the target gets the target mark.
        var target = findChild(board, "boardSquare-f3")
        verify(target.isHighlighted && target.isLegalDestination)
        verify(findChild(board, "boardSquare-g1").isSelected)
        verify(findChild(board, "boardPromptDock").visible)
        // Taps on the visible board are swallowed while the prompt is open.
        var c3 = findChild(board, "boardSquare-c3")
        var center = c3.mapToItem(board, c3.width / 2, c3.height / 2)
        mouseClick(board, center.x, center.y)
        verify(board.pendingMoveConfirmation !== null)
        board.cancelPendingMove()
        compare(board.promptDestination, "")
        verify(!target.isHighlighted && !target.isLegalDestination)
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
        verify(findChild(board, "boardSquare-a8").isLegalDestination)
        loader.item.dismissed()

        endpoint.finishGame("layout", "white", "Checkmate")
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

    function test_offerResponseSitsOnTheStatusLineWithoutMovingTheBoard_data() {
        return [
            {tag: "draw", flag: "draw_offered_by_opponent", label: "Draw offered"},
            {tag: "takeback", flag: "takeback_offered_by_opponent", label: "Takeback offered"}
        ]
    }

    function test_offerResponseSitsOnTheStatusLineWithoutMovingTheBoard(data) {
        open()
        var top = findChild(board, "topPlayerBar")
        var a8 = findChild(board, "boardSquare-a8")
        var h1 = findChild(board, "boardSquare-h1")
        var before = [rectIn(a8, board), rectIn(h1, board), top.height]
        var response = findChild(board, "offerResponse")
        verify(!response.visible)
        var extra = {}
        extra[data.flag] = true
        endpoint.reply(snapshot(extra))
        verify(response.visible && waitForRendering(response))
        // Same squares, same card: the band was already reserved.
        compare([rectIn(a8, board), rectIn(h1, board), top.height], before)
        var status = findChild(top, "playerStatusText")
        compare(status.text, data.label)
        verify(status.font.bold)
        verify(!status.truncated)
        verify(findChild(top, "playerStatusMarker").color.a > 0)
        // The decision takes the line; the time control stays the top bar's title.
        var title = findChild(app, "topBarTitle")
        verify(title.visible)
        compare(title.text, "Rated Rapid 5+3")
        var line = findChild(top, "playerStatusLine")
        var lineRect = rectIn(line, board)
        for (var name of ["offerAcceptButton", "offerDeclineButton"]) {
            var button = findChild(board, name)
            var rect = rectIn(button, board)
            verify(button.visible && button.enabled)
            verify(rect.h >= theme.touchTarget && rect.w >= theme.touchTarget, name)
            verify(rect.y >= lineRect.y && rect.y + rect.h <= lineRect.y + lineRect.h, name)
            verify(rect.x + rect.w <= lineRect.x + lineRect.w + 0.5, name)
            verify(rect.y + rect.h <= rectIn(a8, board).y, name + " overlaps the board")
            verify(rect.x >= status.mapToItem(board, status.width, 0).x, name + " covers the status")
        }
        // Accept is the answer drawn out; Decline stays plain.
        verify(findChild(board, "offerAcceptButton").highlighted)
        verify(!findChild(board, "offerDeclineButton").highlighted)

        endpoint.reply(snapshot())
        verify(!response.visible)
        compare(status.text, "Your move")
        compare(title.text, "Rated Rapid 5+3")
        verify(title.visible)
        compare([rectIn(a8, board), rectIn(h1, board), top.height], before)
    }

    // Paired tools split their row edge to edge: together they are as wide
    // as Refresh screen alone, so a tap anywhere across the row hits one.
    function test_pairedToolsSplitTheirRow() {
        open({game_stream_connected: true})
        board.showGameActions = true
        verify(waitForRendering(findChild(board, "gameActionsLoader").item))
        function checkPair(leftName, rightName) {
            var full = rectIn(findChild(board, "resignAction"), board)
            var left = rectIn(findChild(board, leftName), board)
            var right = rectIn(findChild(board, rightName), board)
            compare(left.y, right.y, leftName)
            fuzzyCompare(left.x, full.x, 0.5)
            fuzzyCompare(right.x + right.w, full.x + full.w, 0.5)
            fuzzyCompare(left.w, right.w, 0.5)
            fuzzyCompare(right.x - (left.x + left.w), theme.spacingXs, 0.5)
        }
        compare(findChild(board, "refreshScreenButton").width, findChild(board, "resignAction").width)
        checkPair("flipBoardButton", "annotateBoardButton")

        findChild(board, "annotateBoardButton").clicked()
        board.toggleAnnotation("f3", "e5")
        board.showGameActions = true
        verify(waitForRendering(findChild(board, "gameActionsLoader").item))
        verify(findChild(board, "clearDrawingsButton").visible)
        checkPair("flipBoardButton", "annotateBoardButton")
        checkPair("clearDrawingsButton", "refreshScreenButton")
    }

    // The menu repeats the top bar's description in full, and the longest
    // the backend writes is wider than the card: it wraps, and only between
    // its parts ("Rated Classical • From Position •" / "180 min + 180
    // sec/move"), not inside the clock. Its text stays the top bar's.
    function test_theMenuDescriptionWrapsBetweenItsParts_data() {
        return [
            {tag: "long, portrait", width: 954, height: 1696, details: "Classical • From Position • 180 min + 180 sec/move", lines: 2},
            {tag: "long, 1404 portrait", width: 1404, height: 1872, details: "Classical • Chess960 • 172.5 min + 180 sec/move", lines: 2},
            {tag: "long, landscape", width: 1696, height: 954, details: "Rapid • King of the Hill • 172.5 min + 180 sec/move", lines: 2},
            {tag: "short, portrait", width: 954, height: 1696, details: "Correspondence • Chess960 • 14 days/move", lines: 1},
            {tag: "short, narrow", width: 620, height: 1100, details: "Correspondence • Chess960 • 14 days/move", lines: 2}
        ]
    }

    function test_theMenuDescriptionWrapsBetweenItsParts(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            var description = "Rated " + data.details
            open({game_details: data.details, game_description: description, rated: true})
            board.showGameActions = true
            verify(waitForRendering(findChild(board, "gameActionsLoader").item))
            var menu = findChild(board, "gameActionsDescription")
            compare(menu.text, description)
            compare(menu.text, findChild(app, "topBarTitle").text)
            descriptionMetrics.font = menu.font
            function check() {
                // Whole parts packed by width, the mark ending each line.
                var parts = description.split(" • ")
                var lines = []
                var line = ""
                for (var i = 0; i < parts.length; ++i) {
                    var piece = parts[i] + (i < parts.length - 1 ? " •" : "")
                    var next = line ? line + " " + piece : piece
                    if (descriptionMetrics.advanceWidth(next) <= menu.width) line = next
                    else { lines.push(line); line = piece }
                }
                lines.push(line)
                var widest = 0
                for (var j = 0; j < lines.length; ++j) widest = Math.max(widest, descriptionMetrics.advanceWidth(lines[j]))
                verify(menu.contentWidth <= menu.width + 0.5, menu.contentWidth + " > " + menu.width)
                compare(menu.lineCount, lines.length, JSON.stringify(lines))
                // A break inside a part leaves a line wider than any of these.
                fuzzyCompare(menu.contentWidth, widest, 2)
                verify(!menu.truncated)
                return lines.length
            }
            compare(check(), data.lines)

            // Turned with the menu open, it re-fits at the new width.
            testCase.width = data.height
            testCase.height = data.width
            verify(waitForRendering(findChild(board, "gameActionsLoader").item))
            check()
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    FontMetrics { id: descriptionMetrics }

    // During play the top bar shows the game's description whole: the board
    // names the account in its own player bar, so the bar gives the title
    // the account's room, and a description still wider steps down toward
    // the caption size rather than losing its end.
    function test_theBoardTitleShowsTheDescriptionWhole_data() {
        return [
            {tag: "portrait", width: 954, height: 1696},
            {tag: "1404 portrait", width: 1404, height: 1872},
            {tag: "landscape", width: 1696, height: 954}
        ]
    }

    function test_theBoardTitleShowsTheDescriptionWhole(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            var details = ["Blitz • 3 min + 2 sec/move", "Correspondence • 14 days/move",
                           "Classical • 30 min + 20 sec/move", "Blitz • Chess960 • 5 min + 3 sec/move",
                           "Classical • From Position • 180 min + 180 sec/move"]
            for (var i = 0; i < details.length; ++i) {
                var description = "Rated " + details[i]
                open({game_details: details[i], game_description: description, rated: true})
                var title = findChild(app, "topBarTitle")
                tryCompare(title, "text", description)
                verify(!title.truncated, description + " is cut short in " + title.width + " px")
                verify(!findChild(app, "topBarAccount").visible, "the account shows beside " + description)
            }
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // Lichess plays From Position games casual only, so the longest title a
    // live game has is "Casual Classical • From Position • 180 min + 180
    // sec/move": 851 px in bold at the caption size, where the 954 px bar
    // leaves the board's title 841 (round 227). It shows whole on every
    // canvas, keeps its weight wherever bold fits and gives it up only
    // where bold would be cut.
    TextMetrics { id: boldCaptionTitle; font.bold: true }

    function test_theLongestCasualTitleShowsWhole_data() {
        return [
            {tag: "portrait", width: 954, height: 1696},
            {tag: "1404 portrait", width: 1404, height: 1872},
            {tag: "1620 portrait", width: 1620, height: 2160},
            {tag: "landscape", width: 1696, height: 954},
            {tag: "1872 landscape", width: 1872, height: 1404},
            {tag: "2160 landscape", width: 2160, height: 1620}
        ]
    }

    function test_theLongestCasualTitleShowsWhole(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            var details = ["Classical • From Position • 180 min + 180 sec/move",
                           "Correspondence • From Position • 14 days/move", "Blitz • 3 min + 2 sec/move"]
            for (var i = 0; i < details.length; ++i) {
                var description = "Casual " + details[i]
                open({game_details: details[i], game_description: description, rated: false})
                var title = findChild(app, "topBarTitle")
                tryCompare(title, "text", description)
                verify(!title.truncated, description + " is cut short in " + title.width + " px")
                boldCaptionTitle.font.family = title.font.family
                boldCaptionTitle.font.pixelSize = title.minimumPixelSize
                boldCaptionTitle.text = description
                compare(title.font.bold, Math.ceil(boldCaptionTitle.advanceWidth) <= title.width,
                        description + " in " + title.width + " px")
            }
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // Once a game ends, Back shares the bar with the title, and a variant's
    // description is wider than one line at the caption size there: it
    // takes two, broken after a " • ", inside the bar and left of the
    // status dot, rather than losing its clock (round 229).
    TextMetrics { id: wrappedTitleHead }

    function test_aFinishedVariantsTitleShowsWholeBesideBack_data() {
        return test_theLongestCasualTitleShowsWhole_data()
    }

    function test_aFinishedVariantsTitleShowsWholeBesideBack(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            var descriptions = ["Casual Classical • From Position • 180 min + 180 sec/move",
                                "Casual Classical • From Position • 30 min + 20 sec/move",
                                "Casual Correspondence • From Position • 14 days/move",
                                "Casual Classical • Chess960 • 180 min + 180 sec/move",
                                "Rated Classical • Chess960 • 180 min + 180 sec/move",
                                "Casual Classical • Chess960 • 90 min + 30 sec/move",
                                "Rated Blitz • 3 min + 2 sec/move"]
            for (var i = 0; i < descriptions.length; ++i) {
                var description = descriptions[i]
                var rated = description.indexOf("Rated ") === 0
                // A finished game keeps its description: each is a game of its own.
                app.openGame("finished" + i)
                board = findChild(app, "screenLoader").item
                open({game_id: "finished" + i, legal_moves: [], outcome: {result: "white", reason: "Resignation"},
                      game_details: description.slice(rated ? 6 : 7), game_description: description, rated: rated})
                var title = findChild(app, "topBarTitle")
                var back = findChild(app, "topBarBackButton")
                var dot = findChild(app, "topBarStatusDot")
                var bar = title.parent
                tryCompare(title, "text", description)
                verify(back.visible, "Back shows once " + description + " ends")
                verify(!title.truncated, description + " is cut short in " + title.width + " px")
                verify(title.lineCount <= 2, description + " takes " + title.lineCount + " lines")
                verify(title.x >= back.x + back.width, description + " starts under Back")
                verify(title.x + title.contentWidth <= dot.x, description + " runs under the status dot")
                verify(title.y >= 0 && title.y + title.contentHeight <= bar.height,
                       description + " leaves the bar: " + title.y + " + " + title.contentHeight)
                if (title.lineCount === 2) {
                    compare(title.font.pixelSize, title.minimumPixelSize, description + " on two lines")
                    // On two lines it fits beside Back's label, which stays.
                    verify(findChild(app, "topBarBackLabel").visible, description + " leaves Back its label")
                    // The first line ends at a bullet: the text up to the
                    // last " • " that fits is no wider than the title.
                    wrappedTitleHead.font.family = title.font.family
                    wrappedTitleHead.font.pixelSize = title.minimumPixelSize
                    wrappedTitleHead.font.bold = title.font.bold
                    var parts = description.split(" • ")
                    wrappedTitleHead.text = parts.slice(0, parts.length - 1).join(" • ") + " • " +
                        parts[parts.length - 1].split(" ")[0]
                    verify(Math.ceil(wrappedTitleHead.advanceWidth) > title.width,
                           description + ": its clock starts on the first line")
                }
            }
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // Actions copy is sentence case and verb first; drawing on the board is a
    // mode named by what you do; Resign sits apart from the benign tools.
    function test_actionsSpeakInVerbsAndSetResignApart() {
        open({game_stream_connected: true, can_offer_draw: true})
        board.showGameActions = true
        var annotate = findChild(board, "annotateBoardButton")
        compare(annotate.text, "Draw on board")
        var drawOffer = findChild(board, "drawOfferAction")
        compare(drawOffer.actionText, "Offer draw")
        compare(drawOffer.cancelText, "Cancel")
        var refresh = findChild(board, "refreshScreenButton")
        var clear = findChild(board, "clearDrawingsButton")
        verify(waitForRendering(findChild(board, "gameActionsLoader").item))
        verify(refresh.visible && !clear.visible)
        compare(refresh.width, findChild(board, "resignAction").width)
        var divider = findChild(board, "resignDivider")
        var resign = findChild(board, "resignAction")
        verify(divider.visible && divider.height > 0)
        verify(rectIn(divider, board).y >= rectIn(refresh, board).y + refresh.height)
        verify(rectIn(divider, board).y + divider.height <= rectIn(resign, board).y)

        annotate.clicked()
        verify(board.annotationMode)
        compare(board.topStatusText(), "Drawing · tap or drag")
        board.toggleAnnotation("f3", "e5")
        board.showGameActions = true
        annotate = findChild(board, "annotateBoardButton")
        compare(annotate.text, "Stop drawing")
        clear = findChild(board, "clearDrawingsButton")
        refresh = findChild(board, "refreshScreenButton")
        verify(clear.visible && refresh.visible)
        compare(clear.text, "Clear drawings")
        // The two screen tools share one row.
        compare(rectIn(clear, board).y, rectIn(refresh, board).y)
        verify(clear.width >= theme.touchTarget && refresh.width >= theme.touchTarget)
        clear.clicked()
        compare(board.boardAnnotations.length, 0)
        verify(!board.showGameActions)

        endpoint.finishGame("layout", "white", "Checkmate")
        board.showGameOverDialog = false
        board.showGameActions = true
        compare(findChild(board, "reviewFinishedActionButton").text, "Review game")
        verify(findChild(board, "newGameActionButton").visible)
        verify(!findChild(board, "resignDivider").visible)
    }

    // Flip board in the game menu turns the board over (and back), moving
    // each player's bar with their side, and closes the menu.
    function test_theGameMenuFlipsTheBoard() {
        open()
        compare(board.bottomColor, "white")
        compare(findChild(findChild(board, "bottomPlayerBar"), "playerNameText").text, "Player")
        for (var round = 0; round < 2; ++round) {
            findChild(board, "boardGameActionsButton").clicked()
            findChild(board, "flipBoardButton").clicked()
            verify(!board.showGameActions)
            var flipped = round === 0
            compare(board.manualFlip, flipped)
            compare(board.bottomColor, flipped ? "black" : "white")
            compare(findChild(findChild(board, "bottomPlayerBar"), "playerNameText").text,
                    flipped ? "Rival" : "Player")
        }
    }

    // Drawing the same arrow again rubs it out; arrows sharing only one
    // end with it stay, and a press or release off the board draws nothing.
    function test_drawingAnArrowAgainRemovesIt() {
        open()
        findChild(board, "boardGameActionsButton").clicked()
        findChild(board, "annotateBoardButton").clicked()
        verify(board.annotationMode)
        verify(!board.showGameActions)
        board.toggleAnnotation("e2", "e4")
        board.toggleAnnotation("e2", "e3")
        board.toggleAnnotation("d2", "e4")
        board.toggleAnnotation("g1", "g1")
        compare(board.boardAnnotations.length, 4)
        board.toggleAnnotation("e2", "e4")
        compare(board.boardAnnotations, [{from: "e2", to: "e3"}, {from: "d2", to: "e4"}, {from: "g1", to: "g1"}])
        board.toggleAnnotation("g1", "g1")
        compare(board.boardAnnotations, [{from: "e2", to: "e3"}, {from: "d2", to: "e4"}])
        board.toggleAnnotation("", "e4")
        board.toggleAnnotation("e2", "")
        compare(board.boardAnnotations.length, 2)
    }

    // In drawing mode the board's own taps and drags draw: a tap rings its
    // square, a drag draws an arrow, and a second tap takes the ring away.
    // Nothing is played.
    function test_drawingModeTapsRingAndDragsDrawArrows() {
        open()
        findChild(board, "boardGameActionsButton").clicked()
        findChild(board, "annotateBoardButton").clicked()
        verify(board.annotationMode)
        verify(waitForRendering(board))
        var e2 = findChild(board, "boardSquare-e2")
        var e4 = findChild(board, "boardSquare-e4")
        mouseClick(e4)
        compare(board.boardAnnotations, [{from: "e4", to: "e4"}])
        waitForRendering(board)
        var from = e2.mapToItem(board, e2.width / 2, e2.height / 2)
        var to = e4.mapToItem(board, e4.width / 2, e4.height / 2)
        mousePress(board, from.x, from.y)
        mouseMove(board, from.x, (from.y + to.y) / 2)
        mouseMove(board, to.x, to.y)
        mouseRelease(board, to.x, to.y)
        compare(board.boardAnnotations, [{from: "e4", to: "e4"}, {from: "e2", to: "e4"}])
        waitForRendering(board)
        mouseClick(e4)
        compare(board.boardAnnotations, [{from: "e2", to: "e4"}])
        compare(endpoint.sentMessages.filter(function(message) { return message.type === "MakeMove" }).length, 0)
        compare(board.selectedSquare, "")
    }

    // Arming Resign adds "Keep playing" under it. The card is pinned to the
    // top, so it grows downward: the rows above keep their place instead of
    // all moving up by half a row, which repaints the whole card on e-ink.
    function test_armingResignKeepsTheCardTop() {
        open({game_stream_connected: true, can_offer_draw: true})
        board.showGameActions = true
        var dialog = findChild(board, "gameActionsLoader").item
        verify(waitForRendering(dialog))
        var panel = findChild(dialog, "dialogPanel")
        var resign = findChild(board, "resignAction")
        var drawOffer = findChild(board, "drawOfferAction")
        var top = panel.y
        var drawTop = rectIn(drawOffer, board).y
        var height = panel.height
        findChild(resign, "confirmActionPrimary").clicked()
        verify(resign.armed)
        compare(findChild(resign, "confirmActionCancel").text, "Keep playing")
        verify(waitForRendering(dialog))
        verify(panel.height > height)
        compare(panel.y, top)
        compare(rectIn(drawOffer, board).y, drawTop)
    }

    // A challenge's noAbort rule: Lichess takes neither abort nor resign
    // until both players have moved, so the card offers neither and says why.
    function test_aNoAbortChallengeOffersNeitherAbortNorResign() {
        var unmoved = {game_stream_connected: true, fen: start, position_history: [start], move_history: [],
                       last_move: null, can_abort: false, resign_unavailable: true}
        open(unmoved)
        board.showGameActions = true
        verify(waitForRendering(findChild(board, "gameActionsLoader").item))
        var resign = findChild(board, "resignAction")
        var notice = findChild(board, "resignUnavailableNotice")
        verify(!resign.visible)
        verify(!findChild(board, "resignDivider").visible)
        verify(notice.visible)
        compare(notice.text, "This challenge allows no abort: Resign opens once both players have moved.")
        verify(notice.width > 0 && notice.height > 0)
        // Once both have moved, Resign returns.
        open({game_stream_connected: true})
        verify(resign.visible)
        verify(!notice.visible)
        // A game Lichess still lets you abort shows Abort, not the notice.
        unmoved.can_abort = true
        unmoved.resign_unavailable = false
        open(unmoved)
        verify(!resign.visible && !notice.visible)
    }

    // Each card lists what its side is ahead by on the board, role by role,
    // as on Lichess: a trade drops out of both trays, a promoted queen
    // counts as a queen, and a piece a custom start left out counts as
    // missing. The trays agree with the score beside them.
    function test_captureTraysShowOnlyTheMaterialDifference_data() {
        return [
            {tag: "white ahead", fen: "4k3/8/8/1b6/8/8/4P3/3NK3 w - - 0 1",
                bottom: ["bN", "bP"], top: ["wB"], bottomScore: "+1", topScore: ""},
            {tag: "even trades", fen: "rnbqkbnr/pppp1ppp/8/8/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3",
                bottom: [], top: [], bottomScore: "", topScore: ""},
            {tag: "black ahead", fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/1NBQKBNR w Kkq - 0 1",
                bottom: [], top: ["wR"], bottomScore: "", topScore: "+5"},
            {tag: "a promoted queen taken back", fen: "q3kbnr/2pppppp/2n5/8/8/8/1PPPPPPP/RNBQKBNR w KQk - 0 6",
                bottom: ["bR", "bB", "bP"], top: [], bottomScore: "+9", topScore: ""},
            {tag: "a promotion", fen: "Q3k3/8/8/8/8/8/8/4K3 b - - 0 1",
                bottom: ["bQ"], top: [], bottomScore: "+9", topScore: ""},
            {tag: "queen odds", fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNB1KBNR w KQkq - 0 1",
                bottom: [], top: ["wQ"], bottomScore: "", topScore: "+9"}
        ]
    }

    function test_captureTraysShowOnlyTheMaterialDifference(data) {
        open({fen: data.fen, position_history: [data.fen], move_history: [], last_move: null,
              turn: data.fen.split(" ")[1] === "w" ? "white" : "black"})
        var bottom = findChild(board, "bottomPlayerBar")
        var top = findChild(board, "topPlayerBar")
        compare(bottom.capturedPieces, data.bottom)
        compare(top.capturedPieces, data.top)
        compare(bottom.materialText, data.bottomScore)
        compare(top.materialText, data.topScore)
    }

    // An hour or more reads with hours, as Lichess shows it, and the chip
    // widens to hold it, running or waiting.
    function test_anHourOrMoreShowsHours_data() {
        return [
            {tag: "an hour and a half", ms: 5400000, text: "1:30:00", active: true},
            {tag: "an hour, waiting", ms: 3600000, text: "1:00:00", active: false},
            {tag: "ten hours", ms: 36000000, text: "10:00:00", active: true},
            {tag: "just under an hour", ms: 3599000, text: "59:59", active: true}
        ]
    }

    function test_anHourOrMoreShowsHours(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", clockMs: data.ms, showClock: true, active: data.active
        })
        verify(bar && waitForRendering(bar))
        var chip = findChild(bar, "playerClockChip")
        var text = findChild(bar, "playerClockText")
        compare(text.text, data.text)
        var r = rectIn(text, chip)
        verify(r.x >= theme.spacingXs - 1 && r.x + r.w <= chip.width - theme.spacingXs + 1, JSON.stringify(r))
        verify(chip.width >= theme.clockChipWidth)
        // The name keeps the rest of the card.
        verify(rectIn(chip, bar).x > bar.width / 2)
    }

    // An hour's chip keeps the usual width through every tick and turn, in
    // a smaller face (lila's .time.hour), so its edge and the name beside it
    // stay put and the two bars line up.
    function test_anHourClockKeepsItsChip() {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", clockMs: 3611000, showClock: true, active: true
        })
        var other = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Player", clockMs: 300000, showClock: true, active: false
        })
        verify(bar && other && waitForRendering(bar))
        var chip = findChild(bar, "playerClockChip")
        var text = findChild(bar, "playerClockText")
        var left = rectIn(chip, bar).x
        verify(text.font.pixelSize < theme.fontClock)
        var times = [3611000, 3610000, 3609000, 3608000, 3607000, 3606000, 3605000, 3604000, 3603000,
                     3602000, 3601000, 3600000, 5400000, 7199000, 4444000, 8888000]
        for (var i = 0; i < times.length; ++i) {
            for (var active = 0; active < 2; ++active) {
                bar.clockMs = times[i]
                bar.active = active === 1
                compare(chip.width, theme.clockChipWidth, text.text)
                fuzzyCompare(rectIn(chip, bar).x, left, 0.5)
                var r = rectIn(text, chip)
                verify(r.x >= theme.spacingXs - 1 && r.x + r.w <= chip.width - theme.spacingXs + 1,
                       text.text + " " + JSON.stringify(r))
            }
        }
        fuzzyCompare(rectIn(findChild(other, "playerClockChip"), other).x, left, 0.5)
        // Under an hour the full face comes back.
        bar.clockMs = 3599000
        compare(text.font.pixelSize, theme.fontClock)
        compare(chip.width, theme.clockChipWidth)
    }

    // The hour face is the largest whose widest reading ("0:00:00" in the
    // font's widest digit, bold) fits the chip between its margins: one
    // pixel larger would not.
    FontMetrics { id: hourMetrics; font.family: theme.fontFamily; font.bold: true }
    function hourTemplateWidth(pixelSize) {
        hourMetrics.font.pixelSize = pixelSize
        var widest = 0
        for (var digit = 0; digit < 10; ++digit) widest = Math.max(widest, hourMetrics.advanceWidth(String(digit)))
        return 5 * widest + 2 * hourMetrics.advanceWidth(":")
    }

    function test_theHourFaceIsTheLargestThatFits() {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", clockMs: 3611000, showClock: true, active: true
        })
        verify(bar && waitForRendering(bar))
        var size = bar.hourClockPixelSize
        var room = theme.clockChipWidth - theme.spacingXs * 2
        verify(size < theme.fontClock)
        compare(findChild(bar, "playerClockText").font.pixelSize, size)
        verify(hourTemplateWidth(size) <= room, size + " px: " + hourTemplateWidth(size) + " of " + room)
        verify(hourTemplateWidth(size + 1) > room, (size + 1) + " px: " + hourTemplateWidth(size + 1) + " of " + room)
    }

    // The clock's own text: a part second reads "<1s" from 1 ms up, and an
    // hour or more pads its minutes.
    function test_clockTextAtItsEdges_data() {
        return [
            {tag: "nothing left", ms: 0, text: "0:00"},
            {tag: "one millisecond", ms: 1, text: "<1s"},
            {tag: "just under a second", ms: 999, text: "<1s"},
            {tag: "one second", ms: 1000, text: "0:01"},
            {tag: "ten minutes", ms: 600000, text: "10:00"},
            {tag: "an hour and a minute", ms: 3660000, text: "1:01:00"},
            {tag: "an hour and nine minutes", ms: 4140000, text: "1:09:00"},
            {tag: "an hour and ten minutes", ms: 4200000, text: "1:10:00"},
            {tag: "an hour and eleven minutes", ms: 4260000, text: "1:11:00"}
        ]
    }

    function test_clockTextAtItsEdges(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", clockMs: data.ms, showClock: true
        })
        verify(bar)
        compare(bar.formatClock(data.ms), data.text)
        compare(findChild(bar, "playerClockText").text, data.text)
    }

    // The detail line under the name: each part once, joined by " · ", and a
    // flair named from its slug whether it has one word or several.
    function test_profileLineNamesEachDetail_data() {
        return [
            {tag: "nothing", fields: {}, text: ""},
            {tag: "streaming alone", fields: {streaming: true}, text: "Live"},
            {tag: "patron alone", fields: {patron: true}, text: "Patron"},
            {tag: "a one-word flair", fields: {flair: "activity.lichess"}, text: "Lichess"},
            {tag: "a hyphenated flair", fields: {flair: "nature.dog-face"}, text: "Dog face"},
            {tag: "presence and a flair", fields: {presenceText: "Away", flair: "smileys.alien"}, text: "Away · Alien"},
            {tag: "everything", fields: {presenceText: "Playing", streaming: true, patron: true, flair: "symbols.white-heart"},
             text: "Playing · Live · Patron · White heart"}
        ]
    }

    function test_profileLineNamesEachDetail(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase,
                                        Object.assign({width: 860, playerName: "Rival"}, data.fields))
        verify(bar)
        compare(bar.profileText, data.text)
    }

    // The card is its height alone unless it carries the status strip.
    function test_aBarIsItsCardUnlessItCarriesTheStatusLine() {
        var plain = createTemporaryObject(playerBarComponent, testCase, {width: 860, playerName: "Rival"})
        var withStatus = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", showStatusLine: true, statusText: "Your move"
        })
        verify(plain && withStatus)
        compare(plain.height, theme.playerBarHeight)
        compare(withStatus.height, theme.playerBarHeight + withStatus.statusLineHeight)
    }

    // Lichess's low-time threshold (clockCtrl.ts emergMs): 1/8 of the start
    // in [10s, 60s], and a fifth of a start under a minute, at least 2s.
    function test_lowTimeFollowsLichess_data() {
        return [
            {tag: "15s start, 9s left", ms: 9000, total: 15000, low: false},
            {tag: "15s start, 2.9s left", ms: 2900, total: 15000, low: true},
            {tag: "5s start, 1.9s left", ms: 1900, total: 5000, low: true},
            {tag: "5s start, 2.1s left", ms: 2100, total: 5000, low: false},
            {tag: "30s start, 8s left", ms: 8000, total: 30000, low: false},
            {tag: "30s start, 5s left", ms: 5000, total: 30000, low: true},
            {tag: "1 minute start, 9s left", ms: 9000, total: 60000, low: true},
            {tag: "1 minute start, 11s left", ms: 11000, total: 60000, low: false},
            {tag: "5 minute start, 37s left", ms: 37000, total: 300000, low: true},
            {tag: "5 minute start, 38s left", ms: 38000, total: 300000, low: false},
            {tag: "1 hour start, 59s left", ms: 59000, total: 3600000, low: true},
            {tag: "1 hour start, 61s left", ms: 61000, total: 3600000, low: false},
            // Low means under the threshold: on it is not yet low.
            {tag: "1 hour start, exactly 60s left", ms: 60000, total: 3600000, low: false},
            {tag: "5 minute start, exactly 37.5s left", ms: 37500, total: 300000, low: false},
            {tag: "15s start, exactly 3s left", ms: 3000, total: 15000, low: false},
            {tag: "5s start, exactly 2s left", ms: 2000, total: 5000, low: false},
            {tag: "1 minute start, exactly 10s left", ms: 10000, total: 60000, low: false},
            {tag: "no clock", ms: 1000, total: null, low: false}
        ]
    }

    function test_lowTimeFollowsLichess(data) {
        compare(board.isLowTime(data.ms, data.total), data.low)
    }

    // The first move counts down for whichever side must make it, as on
    // Lichess, where an unmade first move aborts the game.
    function test_theFirstMoveCountsDownForEitherSide() {
        open({fen: start, turn: "white", your_color: "black", position_history: [start], move_history: [],
              last_move: null, legal_moves: [], first_move_time_ms: 25400})
        verify(/^Opponent to move in ~2[56]s$/.test(board.topStatusText()), board.topStatusText())
    }

    function test_lowTimeClockCarriesANonColorCue_data() {
        return [
            {tag: "running", active: true, lowTime: true},
            {tag: "waiting", active: false, lowTime: true},
            {tag: "plenty of time", active: true, lowTime: false},
            {tag: "plenty of time, waiting", active: false, lowTime: false}
        ]
    }

    // Red alone dithers to a dull tone on the color panel, so low time also
    // gets a ring inside the chip, in the ink that contrasts with the chip.
    function test_lowTimeClockCarriesANonColorCue(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 860, playerName: "Rival", clockMs: 9000, showClock: true,
            active: data.active, lowTime: data.lowTime
        })
        verify(bar && waitForRendering(bar))
        var chip = findChild(bar, "playerClockChip")
        var ring = findChild(bar, "playerLowTimeRing")
        var text = findChild(bar, "playerClockText")
        compare(ring.visible, data.lowTime)
        // Bold digits mark the side to move, and low time on either side.
        compare(text.font.bold, data.active || data.lowTime)
        if (!data.lowTime) return
        verify(ring.border.width >= 3)
        if (data.active) {
            // A rim in the digits' ink inside the solid chip.
            compare(String(ring.border.color), String(text.color))
            verify(String(ring.border.color) !== String(chip.color))
        } else {
            // A second outline inside the chip's own.
            compare(String(ring.border.color), String(chip.border.color))
            verify(String(ring.border.color) !== String(theme.background))
        }
        var r = rectIn(ring, chip)
        verify(r.x > 0 && r.y > 0 && r.x + r.w < chip.width && r.y + r.h < chip.height)
        // The digits stay clear of the ring.
        var t = rectIn(text, chip)
        verify(t.x >= r.x + ring.border.width && t.x + text.contentWidth <= r.x + r.w - ring.border.width)
        compare(text.text, "0:09")
    }

    // The band is for answering offers; once updates stop for good no offer
    // can be answered, so it hands its room to the failure notice instead of
    // the board giving it up.
    function test_offerBandYieldsToAStoppedStreamNotice() {
        open({game_stream_connected: true, draw_offered_by_opponent: true})
        var top = findChild(board, "topPlayerBar")
        var a8 = findChild(board, "boardSquare-a8")
        var squareSize = a8.width
        compare(top.height, theme.playerBarHeight + theme.liveStatusBandHeight)
        verify(findChild(board, "offerResponse").visible)
        endpoint.reply({type: "GameStreamFailed", game_id: "layout",
                        message: "Updates stopped. Return to Home and reopen this game."})
        var notice = findChild(board, "boardStreamFailureNotice")
        verify(notice.visible && waitForRendering(notice))
        compare(top.height, theme.playerBarHeight + theme.liveStatusLineHeight)
        verify(!findChild(board, "offerResponse").visible)
        compare(a8.width, squareSize)
    }

    // The reserved offer band costs the docks below the board some height;
    // each docked prompt must still fit its dock once laid out, not grow over
    // the board.
    function test_dockedPromptsStillFitUnderTheBoard() {
        var promotion = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var legal = []
        for (var piece of ["q", "r", "b", "n"])
            legal.push({from: "a7", to: "a8", promotion: piece, san: "a8=" + piece.toUpperCase()})
        open({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
              legal_moves: legal})
        var a1 = findChild(board, "boardSquare-a1")
        var boardBottom = a1.mapToItem(board, 0, a1.height).y
        board.moveConfirmation = true
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var picker = findChild(board, "promotionLoader")
        verify(picker.item !== null && waitForRendering(picker.item))
        compare(picker.y, board.promptDockTop)
        verify(picker.y >= boardBottom)
        compare(findChild(picker.item, "dialogPager").pageCount, 1)
        picker.item.chosen("n")
        var confirmation = findChild(board, "moveConfirmationLoader")
        verify(confirmation.item !== null && waitForRendering(confirmation.item))
        compare(confirmation.y, board.confirmDockTop)
        var bottomBar = findChild(board, "bottomPlayerBar")
        verify(confirmation.y >= bottomBar.mapToItem(board, 0, bottomBar.height).y)
        compare(findChild(confirmation.item, "dialogPager").pageCount, 1)
    }

    function test_resultCardOffersNextStepsInTwoRows() {
        open()
        endpoint.finishGame("layout", "white", "Checkmate")
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var review = findChild(result.item, "reviewFinishedGameButton")
        var next = findChild(result.item, "gameOverNewGameButton")
        var show = findChild(result.item, "viewFinalBoardButton")
        var home = findChild(result.item, "gameOverHomeButton")
        compare([review.text, next.text, show.text, home.text], ["Review game", "New game", "Show board", "Home"])
        // The result itself is the headline: no "Game over" title above it.
        verify(!findChild(result.item, "dialogHeader").visible)
        compare(findChild(result.item, "gameOverSummary").text, "You won · Checkmate")
        verify(review.highlighted && !home.highlighted)
        compare(rectIn(review, board).y, rectIn(next, board).y)
        compare(rectIn(show, board).y, rectIn(home, board).y)
        verify(rectIn(show, board).y > rectIn(review, board).y)
        // Two to a row with no Rematch or New opponent: each row spans the
        // card, and its columns line up with the other's.
        compare(rectIn(review, board).x, rectIn(show, board).x)
        fuzzyCompare(review.width, show.width, 0.5)
        fuzzyCompare(rectIn(next, board).x + next.width, rectIn(home, board).x + home.width, 0.5)
        fuzzyCompare(next.width, home.width, 0.5)
        for (var button of [review, next, show, home]) {
            verify(button.height >= theme.touchTarget)
            verify(!button.contentItem.truncated, button.text)
        }
        // The whole card fits its dock without paging.
        var h1 = findChild(board, "boardSquare-h1")
        verify(result.y >= h1.mapToItem(board, 0, h1.height).y)
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
    }

    // Rematch and New opponent join the two rows three-up rather than adding
    // a third row, which would push the card over the board. They share the
    // middle column; nothing else moves or leaves.
    function test_resultCardFitsRematchAndNewOpponentThreeUp() {
        open()
        var geometry = [rectIn(findChild(board, "boardSquare-a8"), board),
                        rectIn(findChild(board, "boardSquare-h1"), board)]
        open({legal_moves: [], outcome: {result: "white", reason: "Resignation"},
              rematch: {username: "Rival", minutes: 5, increment: 3, rated: true, color: "black", new_opponent: true}})
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var top = ["reviewFinishedGameButton", "rematchButton", "gameOverNewGameButton"].map(function(name) {
            return findChild(result.item, name)
        })
        var bottom = ["viewFinalBoardButton", "newOpponentButton", "gameOverHomeButton"].map(function(name) {
            return findChild(result.item, name)
        })
        compare(top.map(function(button) { return button.text }), ["Review game", "Rematch", "New game"])
        compare(bottom.map(function(button) { return button.text }), ["Show board", "New opponent", "Home"])
        for (var column = 0; column < 3; column++) {
            var upper = rectIn(top[column], board)
            var lower = rectIn(bottom[column], board)
            compare(upper.y, rectIn(top[0], board).y)
            compare(lower.y, rectIn(bottom[0], board).y)
            compare(upper.x, lower.x)
            verify(lower.y >= upper.y + upper.h)
            if (column > 0) verify(upper.x >= rectIn(top[column - 1], board).x + top[column - 1].width)
        }
        for (var button of top.concat(bottom)) {
            verify(button.visible, button.text)
            verify(button.height >= theme.touchTarget, button.text)
            verify(button.width >= theme.touchTarget, button.text)
            verify(button.font.pixelSize >= theme.fontSmall, button.text)
            verify(!button.contentItem.truncated, button.text)
        }
        verify(top[0].highlighted && !top[1].highlighted)
        // The card stays docked under the board, unpaged, and the board stays put.
        var h1 = findChild(board, "boardSquare-h1")
        verify(result.y >= h1.mapToItem(board, 0, h1.height).y)
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
        compare([rectIn(findChild(board, "boardSquare-a8"), board), rectIn(h1, board)], geometry)
        // The export cooldown's label wraps in the narrow three-up cell
        // without losing words, first while waiting, then after a failed try.
        endpoint.reply({type: "GameExportCooldown", retry_after_ms: 60000})
        verify(waitForRendering(board))
        compare(top[0].text, "Review available soon")
        verify(!top[0].enabled)
        verify(top[0].contentItem.lineCount <= 2, top[0].text)
        verify(!top[0].contentItem.truncated, top[0].text)
        compare(rectIn(top[0], board).w, rectIn(top[1], board).w)
    }

    function test_aFailedReviewsCooldownFitsTheThreeUpCell() {
        open({legal_moves: [], outcome: {result: "white", reason: "Resignation"},
              rematch: {username: "Rival", minutes: 5, increment: 3, rated: true, color: "black", new_opponent: true}})
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var review = findChild(result.item, "reviewFinishedGameButton")
        review.clicked()
        var requests = endpoint.sentMessages.filter(function(m) { return m.type === "RequestGameMoves" })
        verify(requests.length > 0)
        endpoint.reply({type: "GameMovesFailed", request_id: requests[requests.length - 1].request_id,
                        message: "Lichess limited game export requests.", retry_after_ms: 60000})
        verify(waitForRendering(board))
        review = findChild(findChild(board, "gameOverLoader").item, "reviewFinishedGameButton")
        compare(review.text, "Retry available shortly")
        verify(!review.enabled)
        verify(review.contentItem.lineCount <= 2, review.text)
        verify(!review.contentItem.truncated, review.text)
    }

    // The opponent's Rematch turns the button into "Accept rematch", and
    // tapping it into "Accepting…": both fit the narrow three-up cell.
    function test_acceptingARematchFitsTheThreeUpCell() {
        open({legal_moves: [], outcome: {result: "white", reason: "Resignation"},
              rematch: {username: "Rival", minutes: 5, increment: 3, rated: true, color: "black", new_opponent: true}})
        endpoint.reply({type: "PendingChallenges", challenges: [{id: "next1234", challenger: "Rival",
            limit_seconds: 300, increment_seconds: 3, time_control: "clock", rated: true, board_supported: true,
            rematch_of: "layout"}]})
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        var rematch = findChild(result.item, "rematchButton")
        var review = findChild(result.item, "reviewFinishedGameButton")
        compare(rematch.text, "Accept rematch")
        compare(rematch.width, review.width)
        verify(!rematch.contentItem.truncated, rematch.text)
        verify(rematch.contentItem.lineCount <= 2, rematch.text)
        tryVerify(function() { return board.resultActionsArmed }, 3000)
        mouseClick(rematch, rematch.width / 2, rematch.height / 2)
        verify(waitForRendering(result.item))
        compare(rematch.text, "Accepting…")
        verify(!rematch.contentItem.truncated, rematch.text)
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
        // A refusal adds its line to the card, which still fits one page.
        var accept = endpoint.sentMessages.filter(function(message) { return message.type === "AcceptChallenge" })[0]
        endpoint.reply({type: "ChallengeActionFailed", challenge_id: "next1234", request_id: accept.request_id,
                        message: "Lichess challenge responses are temporarily unavailable. Try again shortly."})
        var refusal = findChild(result.item, "rematchRefusalNotice")
        verify(refusal.visible)
        verify(waitForRendering(result.item))
        verify(refusal.lineCount <= 2, refusal.lineCount)
        compare(rematch.text, "Accept rematch")
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
    }

    // With only one of them, that row alone goes three-up.
    function test_resultCardWithOnlyARematchKeepsTheLeaveRowInHalves() {
        open({legal_moves: [], outcome: {result: "black", reason: "Checkmate"},
              rematch: {level: 3, minutes: 5, increment: 3, rated: false, color: "black"}})
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        verify(findChild(result.item, "rematchButton").visible)
        verify(!findChild(result.item, "newOpponentButton").visible)
        var show = findChild(result.item, "viewFinalBoardButton")
        var home = findChild(result.item, "gameOverHomeButton")
        compare(show.width, home.width)
        verify(show.width > findChild(result.item, "rematchButton").width)
        for (var button of [show, home]) verify(!button.contentItem.truncated, button.text)
        // The top row is three-up: its labels take the smallest text size and
        // the narrow padding, Review game as Rematch beside it.
        var review = findChild(result.item, "reviewFinishedGameButton")
        var rematch = findChild(result.item, "rematchButton")
        compare(review.width, rematch.width)
        for (var button of [review, rematch]) {
            compare(button.font.pixelSize, theme.fontSmall, button.text)
            compare(button.leftPadding, theme.spacingXs, button.text)
        }
        verify(!review.contentItem.truncated, review.text)
        verify(findChild(result.item, "dialogPager").pageCount <= 1)
    }

    // While the board waits for the final position, its Review game button
    // takes the compact type and padding of the result card's buttons, a
    // full cell's rather than a three-up cell's, and stands centered under
    // the panel.
    function test_theWaitingReviewButtonIsCompact() {
        open()
        endpoint.reply({type: "GameFinished", game_id: "layout"})
        verify(board.awaitingFinalPosition)
        var review = findChild(board, "reviewWaitingGameButton")
        verify(review && review.visible)
        compare(review.font.pixelSize, theme.fontLabel)
        compare(review.leftPadding, theme.spacingSmall)
        verify(waitForRendering(review))
        var rect = rectIn(review, board)
        verify(rect.w < board.panelWidth, rect.w)
        fuzzyCompare(rect.x + rect.w / 2, board.panelX + board.panelWidth / 2, 0.5)
    }

    function test_departedOpponentIsExplicit() {
        open({fen: afterE4, turn: "black", position_history: [start, afterE4], move_history: ["e4"],
              last_move: ["e2", "e4"], game_stream_connected: true,
              opponent_departure: {claim_win_in_seconds: 12}})
        var top = findChild(board, "topPlayerBar")
        compare(findChild(top, "playerStatusText").text, "Opponent left · claim in ~12s")
        verify(top.presenceAlert)
        // The alert is on the opponent's bar alone, whichever way up.
        var bottom = findChild(board, "bottomPlayerBar")
        verify(!bottom.presenceAlert)
        board.manualFlip = true
        verify(bottom.presenceAlert && !top.presenceAlert)
        board.manualFlip = false
        verify(top.presenceAlert && !bottom.presenceAlert)
        var profile = findChild(top, "playerProfileText")
        compare(profile.text, "Disconnected")
        verify(profile.font.bold)
        endpoint.reply({type: "OpponentGone", game_id: "layout", gone: true, claim_win_in_seconds: 0})
        compare(findChild(top, "playerStatusText").text, "Opponent left · you can claim victory")
        endpoint.reply({type: "OpponentGone", game_id: "layout", gone: false})
        compare(findChild(top, "playerStatusText").text, "Waiting for opponent")
        verify(!top.presenceAlert)
    }

    readonly property string afterNf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    readonly property string afterNc6: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3"
    readonly property string afterBb5: "r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3"

    function boardGeometry() {
        return [rectIn(findChild(board, "boardSquare-a8"), board), rectIn(findChild(board, "boardSquare-h1"), board),
                rectIn(findChild(board, "boardToolbar"), board)]
    }

    // The room under Actions and Moves follows the game, like lichess
    // mobile's move strip: the score-sheet lines up to the displayed move,
    // which is outlined, so the last move reads without opening Moves.
    function test_recentMovesFollowTheGameUnderTheToolbar() {
        open({fen: start, position_history: [start], move_history: [], last_move: null})
        var strip = findChild(board, "recentMovesStrip")
        var toolbar = findChild(board, "boardToolbar")
        verify(!strip.visible)
        var geometry = boardGeometry()

        endpoint.reply(snapshot())
        verify(strip.visible && waitForRendering(strip))
        // Appearing moves neither the board nor the toolbar.
        compare(boardGeometry(), geometry)
        var stripRect = rectIn(strip, board)
        verify(stripRect.y >= rectIn(toolbar, board).y + toolbar.height)
        verify(stripRect.y + stripRect.h <= board.height - theme.pageBottomMargin)
        compare([stripRect.x, stripRect.w], [rectIn(toolbar, board).x, toolbar.width])
        var lines = shownLines(strip)
        compare(lines.length, 1)
        compare([lines[0].moveNumber, lines[0].whiteMove.san, lines[0].blackMove.san], [1, "e4", "e5"])
        var e4 = findChild(lines[0], "whiteMoveCell")
        var e5 = findChild(lines[0], "blackMoveCell")
        verify(e5.isCurrent && !e4.isCurrent)
        compare(e5.border.width, theme.currentMoveBorder)
        for (var cell of [e4, e5])
            verify(cell.width >= theme.touchTarget && cell.height >= theme.touchTarget, cell.objectName)
        var texts = visibleTexts(strip)
        verify(texts.length >= 3)
        for (var text of texts) verify(text.fontInfo.pixelSize >= theme.fontSmall, text.text)
        // Repaints settle as UI; only a pressed move flashes Fast.
        var area = findChild(strip, "recentMovesRefreshArea")
        compare(area.displayMethod, EinkRefreshArea.UI)
        compare([area.width, area.height], [strip.width, strip.height])

        // Two lines fit this width; the newest move is the outlined one.
        endpoint.reply(snapshot({fen: afterBb5, turn: "black", last_move: ["f1", "b5"],
                                 position_history: [start, afterE4, afterE5, afterNf3, afterNc6, afterBb5],
                                 move_history: ["e4", "e5", "Nf3", "Nc6", "Bb5"]}))
        verify(waitForRendering(strip))
        compare(boardGeometry(), geometry)
        lines = shownLines(strip)
        compare(lines.map(function(line) { return line.moveNumber }), [2, 3])
        verify(rectIn(lines[1], board).x >= rectIn(lines[0], board).x + lines[0].width)
        var bb5 = findChild(lines[1], "whiteMoveCell")
        compare(bb5.moveData.san, "Bb5")
        verify(bb5.isCurrent)
        verify(!findChild(lines[1], "blackMoveCell").hasMove)

        // A tapped move shows its position, as in Moves, and stays outlined.
        var nf3 = findChild(lines[0], "whiteMoveCell")
        compare(nf3.moveData.san, "Nf3")
        verify(waitForRendering(nf3))
        mouseClick(nf3, nf3.width / 2, nf3.height / 2)
        verify(board.viewingHistory)
        compare(board.fen, afterNf3)
        compare(findChild(findChild(board, "topPlayerBar"), "playerStatusText").text, "Viewing 2. Nf3")
        compare(boardGeometry().slice(0, 2), geometry.slice(0, 2))
        lines = shownLines(strip)
        compare(lines.map(function(line) { return line.moveNumber }), [1, 2])
        verify(findChild(lines[1], "whiteMoveCell").isCurrent)
        board.returnToLive()
        lines = shownLines(strip)
        compare(lines.map(function(line) { return line.moveNumber }), [2, 3])
        verify(findChild(lines[1], "whiteMoveCell").isCurrent)
    }

    // The strip only uses room the board leaves; a canvas without that room
    // drops it rather than shrinking or moving the board. Lines follow the
    // width: one on a narrow canvas, two on the Paper Pro Move.
    function test_recentMovesOnlyUseRoomTheBoardLeaves_data() {
        return [
            {tag: "954x1696", width: 954, height: 1696, lines: 2},
            {tag: "620x1400", width: 620, height: 1400, lines: 1},
            {tag: "954x1600", width: 954, height: 1600, lines: 0},
            {tag: "620x1100", width: 620, height: 1100, lines: 0},
            {tag: "954x900", width: 954, height: 900, lines: 0},
            // A height-limited board already takes the room.
            {tag: "1620x2160", width: 1620, height: 2160, lines: 0}
        ]
    }

    function test_recentMovesOnlyUseRoomTheBoardLeaves(data) {
        testCase.width = data.width
        testCase.height = data.height
        open({fen: start, position_history: [start], move_history: [], last_move: null})
        var strip = findChild(board, "recentMovesStrip")
        var toolbar = findChild(board, "boardToolbar")
        var geometry = boardGeometry()
        endpoint.reply(snapshot({fen: afterBb5, turn: "black", last_move: ["f1", "b5"],
                                 position_history: [start, afterE4, afterE5, afterNf3, afterNc6, afterBb5],
                                 move_history: ["e4", "e5", "Nf3", "Nc6", "Bb5"]}))
        compare(boardGeometry(), geometry)
        compare(strip.visible, data.lines > 0)
        var toolbarBottom = rectIn(toolbar, board).y + toolbar.height
        verify(toolbarBottom <= board.height)
        if (data.lines > 0) {
            verify(waitForRendering(strip))
            verify(rectIn(strip, board).y + strip.height <= board.height - theme.pageBottomMargin)
            var lines = shownLines(strip)
            compare(lines.length, data.lines)
            // The lines share the strip's width, a gap apart, edge to edge.
            compare(lines.length, strip.lineCount)
            compare(rectIn(lines[0], strip).x, 0)
            var lastLine = rectIn(lines[lines.length - 1], strip)
            fuzzyCompare(lastLine.x + lastLine.w, strip.width, 0.5)
            for (var line of lines) {
                for (var text of visibleTexts(line)) verify(!text.truncated, text.text)
                verify(findChild(line, "whiteMoveCell").width >= theme.touchTarget)
            }
        } else {
            verify(toolbarBottom + theme.spacingXs + strip.height > board.height - theme.pageBottomMargin)
        }
        testCase.width = 954
        testCase.height = 1696
    }

    // A correspondence game ("layout") after your 2. Nf3, Black to move.
    function correspondence(extra) {
        var state = snapshot({fen: afterNf3, turn: "black", last_move: ["g1", "f3"], legal_moves: [],
                              position_history: [start, afterE4, afterE5, afterNf3], move_history: ["e4", "e5", "Nf3"],
                              initial_clock_ms: null, correspondence_time_ms: 172800000,
                              white_time_ms: 259200000, black_time_ms: 259200000,
                              game_description: "Casual Correspondence", game_stream_connected: true})
        if (extra) for (var key in extra) state[key] = extra[key]
        return state
    }

    // The account's ongoing games as Home's newest read lists them.
    function listGames(rows) {
        var reads = endpoint.sentMessages.filter(function(message) { return message.type === "RequestHome" })
        endpoint.reply({type: "HomeState", request_id: reads[reads.length - 1].request_id, ongoing_games: rows})
    }

    function sentSince(count) {
        return endpoint.sentMessages.slice(count).filter(function(message) {
            return message.type === "ResumeGame" || message.type === "LeaveGame"
        })
    }

    // lichess mobile's "Go to the next game", as a third slot in the strip:
    // Actions, Moves and Next game share the row, the board and the recent
    // moves stay where they were, and the label keeps the type scale.
    function test_nextGameJoinsTheStripWithoutMovingTheBoard() {
        open(correspondence())
        var toolbar = findChild(board, "boardToolbar")
        var strip = findChild(board, "recentMovesStrip")
        var actions = findChild(board, "boardGameActionsButton")
        var moves = findChild(board, "boardMovesButton")
        var next = findChild(board, "boardNextGameButton")
        verify(!next.visible)
        verify(strip.visible)
        var geometry = boardGeometry()
        var stripRect = rectIn(strip, board)

        listGames([{game_id: "layout", is_my_turn: false}, {game_id: "waiting", is_my_turn: true},
                   {game_id: "theirs", is_my_turn: false}, {game_id: "later", is_my_turn: true}])
        verify(next.visible && waitForRendering(next))
        compare(next.text, "Next game (2)")
        compare(boardGeometry(), geometry)
        compare(rectIn(strip, board), stripRect)
        // One row: Actions | Moves | Next game, in equal 96 px slots.
        var slots = [actions, moves, next].map(function(button) { return rectIn(button, board) })
        for (var i = 0; i < slots.length; i++) {
            compare(slots[i].y, slots[0].y)
            compare(slots[i].h, theme.touchTarget)
            fuzzyCompare(slots[i].w, slots[0].w, 0.5)
            if (i > 0) verify(slots[i].x >= slots[i - 1].x + slots[i - 1].w)
        }
        fuzzyCompare(slots[2].x + slots[2].w, rectIn(toolbar, board).x + toolbar.width, 0.5)
        for (var button of [actions, moves, next]) {
            var label = button.contentItem
            verify(!label.truncated, label.text)
            compare(label.fontInfo.pixelSize, theme.fontSmall)
            compare(label.font.family, theme.fontFamily)
        }
        // Like every strip button, it flashes Fast only while pressed.
        var areas = namedDescendants(next, "").filter(function(item) { return item.displayMethod !== undefined })
        compare(areas.length, 1)
        compare(areas[0].displayMethod, EinkRefreshArea.UI)

        // A tap as it appears (aimed at Moves, which sat there) opens nothing.
        var guard = findChild(board, "nextGameTapGuard")
        verify(!guard.armed)
        var sent = endpoint.sentMessages.length
        mouseClick(next, next.width / 2, next.height / 2)
        verify(String(findChild(app, "screenLoader").source).endsWith("BoardScreen.qml"))
        compare(findChild(app, "screenLoader").item, board)
        compare(sentSince(sent), [])
        tryVerify(function() { return guard.armed }, 3000)
        mouseClick(next, next.width / 2, next.height / 2)
        compare(sentSince(sent), [{type: "LeaveGame", game_id: "layout"}, {type: "ResumeGame", game_id: "waiting"}])
    }

    function test_nextGamePicksTheNextGameAwaitingYourMove_data() {
        return [
            {tag: "after this one", rows: [["first", true], ["layout", false], ["theirs", false], ["mine", true]],
                next: "mine", count: 2},
            {tag: "wrapping round", rows: [["first", true], ["theirs", false], ["layout", false], ["other", false]],
                next: "first", count: 1},
            {tag: "skipping this one", rows: [["layout", true], ["theirs", false], ["mine", true]],
                next: "mine", count: 1},
            {tag: "this one unlisted", rows: [["theirs", false], ["mine", true], ["also", true]],
                next: "mine", count: 2},
            // Home cannot resume an unsupported variant, so neither can this.
            {tag: "resumable only", rows: [["layout", false], ["variant", true, false], ["mine", true]],
                next: "mine", count: 1},
            {tag: "none awaiting you", rows: [["layout", true], ["theirs", false]], next: "", count: 0},
            {tag: "no other games", rows: [["layout", false]], next: "", count: 0},
            {tag: "no list", rows: [], next: "", count: 0}
        ]
    }

    // A games read lands after it was sent. Lichess's playing list lags
    // behind finishes, and the board's own snapshots are newer than the read,
    // so a late read could offer a finished game, or one where you had just
    // moved, as Next game. What happened after the request stands.
    function test_aLateGamesReadKeepsNewerFinishesAndTurns() {
        open(correspondence())
        listGames([{game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true},
                   {game_id: "B", is_my_turn: true}])
        compare(board.nextGameIds, ["A", "B"])
        app.sendToBackend({type: "RequestHome", request_id: 9001, games_only: true})
        endpoint.reply({type: "GameFinished", game_id: "B"})
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "A", is_my_turn: false}})
        compare(board.nextGameIds, [])
        endpoint.reply({type: "HomeState", request_id: 9001, ongoing_games: [
            {game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true},
            {game_id: "B", is_my_turn: true}]})
        compare(board.nextGameIds, [])
        compare(app.accountOngoingGames.map(function(game) { return game.game_id }), ["layout", "A"])
        compare(app.accountOngoingGames[1].is_my_turn, false)

        // The next read is newer than that evidence: it decides A's turn, and
        // once Lichess stops listing B, B's ID is forgotten.
        app.sendToBackend({type: "RequestHome", request_id: 9002, games_only: true})
        endpoint.reply({type: "HomeState", request_id: 9002, ongoing_games: [
            {game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true}]})
        compare(board.nextGameIds, ["A"])
        compare(app.accountFinishedGameIds, [])
    }

    // A cached list is the last read Lichess answered, older than a turn seen
    // since: neither its replay nor a failed read carrying it may give the
    // turn back. Only a fresh read requested after the turn decides it.
    function test_aCachedGamesListKeepsATurnSeenBeforeItsRequest() {
        open(correspondence())
        listGames([{game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true}])
        compare(board.nextGameIds, ["A"])
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "A", is_my_turn: false}})
        compare(board.nextGameIds, [])
        var stale = {games: [{game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true}], age_ms: 5000}
        app.sendToBackend({type: "RequestHome", request_id: 9101, games_only: true})
        endpoint.reply({type: "HomeGamesCached", request_id: 9101, cached_games: stale})
        compare(board.nextGameIds, [])
        endpoint.reply({type: "HomeLoadFailed", request_id: 9101, message: "Lichess is limiting requests.",
                        cached_games: stale})
        compare(board.nextGameIds, [])
        compare(app.accountOngoingGames[1].is_my_turn, false)

        app.sendToBackend({type: "RequestHome", request_id: 9102, games_only: true})
        endpoint.reply({type: "HomeState", request_id: 9102, ongoing_games: [
            {game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true}]})
        compare(board.nextGameIds, ["A"])
        // The fresh read settled it: an older cache cannot take it back now.
        compare(Object.keys(app.accountTurnsSinceRead).indexOf("A"), -1)
    }

    // A read Home replaced can still finish in the backend, which then
    // caches its list: a newer read's cache may be that list. A turn seen
    // before the replaced read was sent is older than it; one seen after
    // the newer read was sent is not.
    function test_aCacheFromAReplacedReadOutranksOlderTurns() {
        open(correspondence())
        listGames([{game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true},
                   {game_id: "B", is_my_turn: false}])
        compare(board.nextGameIds, ["A"])
        // You moved in A; the opponent then answered.
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "A", is_my_turn: false}})
        compare(board.nextGameIds, [])
        app.sendToBackend({type: "RequestHome", request_id: 9201, games_only: true})
        app.sendToBackend({type: "RequestHome", request_id: 9202, games_only: true})
        // B's opponent moved after the newer read was sent.
        endpoint.reply({type: "HomeGameUpdated", game: {game_id: "B", is_my_turn: true}})
        compare(board.nextGameIds, ["B"])
        var listed = [{game_id: "layout", is_my_turn: false}, {game_id: "A", is_my_turn: true},
                      {game_id: "B", is_my_turn: false}]
        // The replaced read answers: its rows are not shown, but the backend has cached them.
        endpoint.reply({type: "HomeState", request_id: 9201, ongoing_games: listed})
        compare(board.nextGameIds, ["B"])
        endpoint.reply({type: "HomeLoadFailed", request_id: 9202, message: "Lichess is limiting requests.",
                        retry_after_ms: 60000, cached_games: {games: listed, age_ms: 50}})
        compare(board.nextGameIds, ["A", "B"])
        compare(app.accountOngoingGames[1].is_my_turn, true)
        compare(app.accountOngoingGames[2].is_my_turn, true)
    }

    function test_nextGamePicksTheNextGameAwaitingYourMove(data) {
        open(correspondence())
        listGames(data.rows.map(function(row) {
            var game = {game_id: row[0], is_my_turn: row[1]}
            if (row.length > 2) game.board_supported = row[2]
            return game
        }))
        var next = findChild(board, "boardNextGameButton")
        compare(board.nextGameIds.length, data.count)
        compare(next.visible, data.count > 0)
        if (!data.next) return
        compare(board.nextGameIds[0], data.next)
        compare(next.text, "Next game (" + data.count + ")")
        var sent = endpoint.sentMessages.length
        next.clicked()
        compare(sentSince(sent), [{type: "LeaveGame", game_id: "layout"}, {type: "ResumeGame", game_id: data.next}])
        // A fresh board, as from Home's Resume.
        var loader = findChild(app, "screenLoader")
        verify(String(loader.source).endsWith("BoardScreen.qml"))
        verify(loader.item !== board)
        compare(loader.item.requestedGameId, data.next)
        verify(loader.item.awaitingBoard)
    }

    // Shown only between moves of a game without a real-time clock: never
    // with a move on its way, an offer to answer, a past position on the
    // board, a timed game, or a game that has ended.
    function test_nextGameStepsAsideWhileTheGameNeedsYou() {
        app.setConfirmMoves("always")
        open(correspondence({fen: afterE5, turn: "white", last_move: ["e7", "e5"],
                             legal_moves: [{from: "g1", to: "f3", promotion: null, san: "Nf3"}],
                             position_history: [start, afterE4, afterE5], move_history: ["e4", "e5"]}))
        listGames([{game_id: "layout", is_my_turn: true}, {game_id: "waiting", is_my_turn: true}])
        var next = findChild(board, "boardNextGameButton")
        var back = findChild(app, "topBarBackButton")
        // Your move here too: the next game is still one tap away.
        verify(next.visible && back.visible)

        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        verify(board.pendingMoveConfirmation !== null)
        verify(!next.visible && !back.visible)
        board.confirmPendingMove()
        var move = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(move.type, "MakeMove")
        verify(!next.visible && !back.visible)
        endpoint.reply(correspondence({resolved_move_request_id: move.request_id}))
        verify(next.visible && back.visible)

        endpoint.reply(correspondence({draw_offered_by_opponent: true}))
        verify(findChild(board, "offerResponse").visible)
        verify(!next.visible && back.visible)
        endpoint.reply(correspondence({takeback_offered_by_opponent: true}))
        verify(!next.visible)
        endpoint.reply(correspondence())
        verify(next.visible)

        board.showHistoryPosition(1)
        verify(board.viewingHistory)
        var returnToLive = findChild(board, "boardReturnToLiveButton")
        verify(returnToLive.visible && !next.visible && waitForRendering(returnToLive))
        // The way back to the game is drawn out from the row.
        verify(returnToLive.highlighted)
        verify(!findChild(board, "boardMovesButton").highlighted)
        // Actions | Moves | Return to live take the row edge to edge, and
        // Actions, whose labels run longer ("Connection details"), keeps
        // the wider slot.
        var toolbar = findChild(board, "boardToolbar")
        var row = rectIn(toolbar, board)
        var slots = [findChild(board, "boardGameActionsButton"), findChild(board, "boardMovesButton"), returnToLive]
            .map(function(button) { return rectIn(button, board) })
        fuzzyCompare(slots[0].x, row.x, 0.5)
        for (var i = 1; i < slots.length; i++)
            fuzzyCompare(slots[i].x, slots[i - 1].x + slots[i - 1].w + toolbar.spacing, 0.5)
        fuzzyCompare(slots[2].x + slots[2].w, row.x + toolbar.width, 0.5)
        verify(slots[0].w > slots[2].w, slots[0].w + " " + slots[2].w)
        board.returnToLive()
        verify(next.visible)

        endpoint.reply(correspondence({initial_clock_ms: 300000, correspondence_time_ms: undefined,
                                       white_time_ms: 300000, black_time_ms: 300000}))
        verify(!next.visible && !back.visible)
        endpoint.reply(correspondence())
        verify(next.visible)
        endpoint.finishGame("layout", "white", "Resignation")
        board.showGameOverDialog = false
        verify(!next.visible && back.visible)
    }

    // Docked prompts cover the strip with the rest of their dock, so its moves
    // neither show through nor take taps while a decision is open.
    function verifyDockCovers(dock, loader, stripRect) {
        verify(loader.item !== null && waitForRendering(loader.item))
        var cover = rectIn(findChild(loader.item, "dialogScrim"), board)
        verify(cover.y <= stripRect.y && cover.y + cover.h >= stripRect.y + stripRect.h)
        verify(cover.x <= stripRect.x && cover.x + cover.w >= stripRect.x + stripRect.w)
        // The dock's tap catcher sits over the whole screen, above the strip.
        verify(dock.visible && dock.z > findChild(board, "recentMovesStrip").z)
        compare([rectIn(dock, board).y, dock.height], [0, board.height])
    }

    // While you look back through the game, Moves keeps its label at the
    // caption size: at a finger's width (96 px) "Moves" shrank against its
    // outline (round 201). Return to live still takes the rest of the row,
    // and its label ("Return to live" or "Back to move 3") fits whole too.
    function test_movesKeepsItsLabelWhileViewingHistory() {
        open(correspondence())
        board.showHistoryPosition(1)
        verify(board.viewingHistory)
        var moves = findChild(board, "boardMovesButton")
        var back = findChild(board, "boardReturnToLiveButton")
        verify(moves.visible && back.visible && waitForRendering(back))
        compare(moves.contentItem.fontInfo.pixelSize, theme.fontSmall)
        verify(!moves.contentItem.truncated)
        verify(moves.width >= theme.touchTarget)
        compare(back.contentItem.fontInfo.pixelSize, theme.fontSmall)
        verify(!back.contentItem.truncated)
        board.returnToLive()
        verify(!board.viewingHistory)
        compare(moves.contentItem.fontInfo.pixelSize, theme.fontSmall)
    }

    function test_dockedPromptsCoverTheRecentMoves() {
        app.setConfirmMoves("always")
        open()
        var strip = findChild(board, "recentMovesStrip")
        verify(strip.visible)
        var stripRect = rectIn(strip, board)
        board.onSquareTapped("g1")
        board.onSquareTapped("f3")
        verifyDockCovers(findChild(board, "boardPromptDock"), findChild(board, "moveConfirmationLoader"), stripRect)
        board.cancelPendingMove()

        endpoint.finishGame("layout", "white", "Resignation")
        verifyDockCovers(findChild(board, "boardResultDock"), findChild(board, "gameOverLoader"), stripRect)
        // Show board hands the room back to the final moves.
        board.showGameOverDialog = false
        verify(strip.visible)
        compare(rectIn(strip, board), stripRect)
    }

    // A landscape surface (the reMarkable UI turns with a Type Folio; AppLoad
    // sizes the app to it) puts the board at the left, full height, and the
    // cards and buttons in a panel beside it.
    function test_aLandscapeSurfacePutsTheBoardBesideTheCards_data() {
        return [
            {tag: "Paper Pro Move", width: 1696, height: 954},
            {tag: "Paper Pro", width: 2160, height: 1620},
            {tag: "reMarkable 2", width: 1872, height: 1404}
        ]
    }

    // Shown, enabled touch areas under `root` that reach past one of their
    // ancestors (up to `root`), as "name < parent" paths. Qt 6.11+ skips an
    // item's children for a touch outside it once it has seen them all
    // inside, and does not look again when the item shrinks or a grandchild
    // moves out, so a touch on the part that hangs out can go nowhere.
    function touchAreasHangingOut(root) {
        var found = []
        var walk = function(item) {
            if (!item.visible) return
            if (item.acceptedButtons !== undefined && item.enabled && item.width > 0 && item.height > 0) {
                for (var a = item.parent; a && a !== root; a = a.parent) {
                    var r = item.mapToItem(a, 0, 0)
                    if (r.x < -0.5 || r.y < -0.5 || r.x + item.width > a.width + 0.5 || r.y + item.height > a.height + 0.5) {
                        found.push((item.objectName || String(item).split("(")[0]) + " < " + (a.objectName || String(a).split("(")[0]))
                        break
                    }
                }
            }
            for (var i = 0; i < item.children.length; i++) walk(item.children[i])
        }
        walk(root)
        return found
    }

    // Visible text cut short (elided) under `item`, as the UI audit flags it.
    function truncatedTexts(item) {
        return visibleTexts(item).filter(function(text) { return text.truncated === true })
            .map(function(text) { return text.text })
    }

    function test_aLandscapeSurfacePutsTheBoardBesideTheCards(data) {
        testCase.width = data.width
        testCase.height = data.height
        open({opponent_player: {id: "magnusfan", name: "MagnusFan", title: "FM", rating: 2241}})
        verify(board.sideLayout)
        // The panel is wide enough for a titled name with its rating.
        compare(truncatedTexts(board), [])
        var a8 = rectIn(findChild(board, "boardSquare-a8"), board)
        var h1 = rectIn(findChild(board, "boardSquare-h1"), board)
        var boardRight = h1.x + h1.w
        compare(a8.w, Math.floor(a8.w))
        fuzzyCompare(a8.x, theme.pageSideMargin, 0.5)
        fuzzyCompare(a8.y, theme.pageTopMargin, 0.5)
        verify(h1.y + h1.h <= board.height - theme.pageBottomMargin + 0.5)
        verify(a8.w * 8 > board.stackedBoardRoom)
        // Coordinates stay at the small-text floor on the smaller squares.
        verify(findChild(board, "boardSquare-a8").coordinateFontSize >= theme.fontSmall)

        var top = rectIn(findChild(board, "topPlayerBar"), board)
        var bottom = rectIn(findChild(board, "bottomPlayerBar"), board)
        fuzzyCompare(top.x, boardRight + theme.pageSideMargin, 0.5)
        fuzzyCompare(top.x + top.w, board.width - theme.pageSideMargin, 0.5)
        verify(top.w >= theme.liveSidePanelMinWidth - 0.5)
        // The full height, or as much as the panel's minimum leaves, less
        // under a square-pixel per side.
        verify(board.height - theme.pageTopMargin - theme.pageBottomMargin - a8.w * 8 < 8 ||
               top.w - theme.liveSidePanelMinWidth < 8)
        fuzzyCompare(top.y, theme.pageTopMargin, 0.5)
        compare(bottom.x, top.x)
        compare(bottom.w, top.w)
        fuzzyCompare(bottom.y, top.y + top.h + theme.spacingXs, 0.5)

        var toolbar = rectIn(findChild(board, "boardToolbar"), board)
        compare(toolbar.x, top.x)
        compare(toolbar.w, top.w)
        fuzzyCompare(toolbar.y, bottom.y + bottom.h + theme.spacingXs, 0.5)
        // The board runs below the cards but not out of its column: Qt 6.11+
        // can drop touches on whatever hangs out of its parent.
        compare(touchAreasHangingOut(board), [])
        var moves = findChild(board, "boardMovesButton")
        var movesRect = rectIn(moves, board)
        verify(moves.visible && movesRect.x >= top.x - 0.5 && movesRect.x + movesRect.w <= top.x + top.w + 0.5)
        verify(movesRect.y + movesRect.h <= board.height)
        var strip = findChild(board, "recentMovesStrip")
        verify(strip.visible)
        compare(rectIn(strip, board).x, top.x)

        // A square still takes the tap under the pen.
        var g1 = findChild(board, "boardSquare-g1")
        var f3 = findChild(board, "boardSquare-f3")
        mouseClick(g1, g1.width / 2, g1.height / 2)
        compare(board.selectedSquare, "g1")
        verify(f3.isLegalDestination)

        // The result's chat presets and buttons fit the panel too.
        endpoint.finishGame("layout", "white", "Resignation")
        verify(findChild(board, "gameOverLoader").item !== null)
        verify(waitForRendering(board))
        compare(truncatedTexts(board), [])
        testCase.width = 954
        testCase.height = 1696
    }

    // Whichever arrangement gives the larger board wins, so a short or
    // square-ish portrait screen keeps the stack.
    function test_theStackStaysWhereItGivesTheLargerBoard_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "short screen", width: 954, height: 900},
            {tag: "square", width: 1200, height: 1200}
        ]
    }

    function test_theStackStaysWhereItGivesTheLargerBoard(data) {
        testCase.width = data.width
        testCase.height = data.height
        open()
        verify(!board.sideLayout)
        var top = rectIn(findChild(board, "topPlayerBar"), board)
        var a8 = rectIn(findChild(board, "boardSquare-a8"), board)
        fuzzyCompare(top.x, theme.pageSideMargin, 0.5)
        fuzzyCompare(a8.y, top.y + top.h, 0.5)
        // The stack keeps the 22 px label floor its small squares can hold.
        compare(findChild(board, "boardSquare-a8").coordinateFontSize, Math.max(22, Math.round(a8.w * 0.28)))
        testCase.width = 954
        testCase.height = 1696
    }

    // Turning the tablet with the board open moves the cards beside the
    // board and back, whichever side changes first, with no binding left on
    // the stacked board's width.
    function test_turningTheBoardMovesThePanelBesideIt_data() {
        var rows = []
        var devices = [{name: "Paper Pro Move", w: 954, h: 1696}, {name: "reMarkable 2", w: 1404, h: 1872},
                       {name: "Paper Pro", w: 1620, h: 2160}]
        for (var d of devices) for (var toLandscape of [true, false]) for (var widthFirst of [true, false])
            rows.push({tag: d.name + (toLandscape ? " to landscape" : " to portrait") + (widthFirst ? ", width first" : ", height first"),
                       w: d.w, h: d.h, toLandscape: toLandscape, widthFirst: widthFirst})
        return rows
    }

    function test_turningTheBoardMovesThePanelBesideIt(data) {
        testCase.width = data.toLandscape ? data.w : data.h
        testCase.height = data.toLandscape ? data.h : data.w
        open()
        verify(board.sideLayout !== data.toLandscape)
        if (data.widthFirst) {
            testCase.width = data.toLandscape ? data.h : data.w
            testCase.height = data.toLandscape ? data.w : data.h
        } else {
            testCase.height = data.toLandscape ? data.w : data.h
            testCase.width = data.toLandscape ? data.h : data.w
        }
        verify(waitForRendering(board))
        compare(board.sideLayout, data.toLandscape)
        var h1 = rectIn(findChild(board, "boardSquare-h1"), board)
        var top = rectIn(findChild(board, "topPlayerBar"), board)
        var toolbar = rectIn(findChild(board, "boardToolbar"), board)
        if (data.toLandscape) {
            fuzzyCompare(top.x, h1.x + h1.w + theme.pageSideMargin, 0.5)
            fuzzyCompare(top.x + top.w, board.width - theme.pageSideMargin, 0.5)
        } else {
            fuzzyCompare(top.x, theme.pageSideMargin, 0.5)
            verify(rectIn(findChild(board, "boardSquare-a8"), board).y >= top.y + top.h - 0.5)
        }
        compare(toolbar.x, top.x)
        compare(toolbar.w, top.w)
        testCase.width = 954
        testCase.height = 1696
    }

    // A stopped-updates notice never turns the layout or resizes the board
    // beside the panel, near the width where the side layout starts too.
    function test_aStreamFailureKeepsTheLayoutAndTheBoard() {
        testCase.height = 1000
        testCase.width = 1200
        open({game_stream_connected: true})
        var before = []
        for (var w = 1200; w <= 1300; w += 4) {
            testCase.width = w
            before.push({w: w, side: board.sideLayout, size: findChild(board, "boardSquare-a8").width * 8})
        }
        verify(before[0].side !== before[before.length - 1].side, "the sweep crosses the switch")
        endpoint.reply({type: "GameStreamFailed", game_id: "layout",
                        message: "Updates stopped. Return to Home and reopen this game."})
        verify(board.loadedStreamNotice.length > 0)
        for (var i = 0; i < before.length; i++) {
            testCase.width = before[i].w
            compare(board.sideLayout, before[i].side, "at " + before[i].w)
            if (before[i].side) {
                compare(findChild(board, "boardSquare-a8").width * 8, before[i].size, "at " + before[i].w)
                // The grid itself: its squares are placed at the next polish.
                var grid = rectIn(findChild(board, "boardSquare-a8").parent, board)
                fuzzyCompare(rectIn(findChild(board, "topPlayerBar"), board).x, grid.x + grid.w + theme.pageSideMargin, 0.5)
                // The notice shows in the panel when it fits there.
                var notice = findChild(board, "boardStreamFailureNotice")
                compare(board.streamFailureNeedsDetails, notice.implicitHeight > board.panelRoomBelowToolbar)
            }
        }
        testCase.width = 954
        testCase.height = 1696
    }

    // A stopped-updates notice long enough to wrap differently at the new
    // width used to re-enter the board's size binding as the tablet turned,
    // leaving the board its old size until the height changed too.
    function test_turningWithAWrappingNoticeKeepsTheBoardsSize_data() {
        return [{tag: "Move to Paper Pro", from: [954, 1696], to: [1620, 2160]},
                {tag: "Move to landscape", from: [954, 1696], to: [1696, 954]},
                {tag: "Paper Pro to rM2", from: [1620, 2160], to: [1404, 1872]},
                {tag: "rM2 to the Move", from: [1404, 1872], to: [954, 1696]},
                {tag: "landscape to Paper Pro", from: [1696, 954], to: [1620, 2160]},
                {tag: "only wider", from: [954, 1696], to: [1620, 1696]}]
    }

    function test_turningWithAWrappingNoticeKeepsTheBoardsSize(data) {
        failOnWarning(/Binding loop/)
        testCase.width = data.from[0]
        testCase.height = data.from[1]
        open({game_stream_connected: true})
        endpoint.reply({type: "GameStreamFailed", game_id: "layout",
                        message: "Updates stopped. Reference " + "LongReference".repeat(10) +
                                 ". Return to Home and reopen this game."})
        verify(board.loadedStreamNotice.length > 0)
        testCase.width = data.to[0]
        testCase.height = data.to[1]
        verify(waitForRendering(board))
        var grid = findChild(board, "boardSquare-a8").parent
        var expected = board.sideLayout ? board.sideBoardSize : Math.floor(Math.max(0, Math.min(
            testCase.width - 2 * theme.pageSideMargin, grid.heightAboveBack,
            board.streamFailureNeedsDetails ? Infinity : grid.heightWithNotice)) / 8) * 8
        compare(grid.width, expected)
        testCase.width = 954
        testCase.height = 1696
    }

    // On a short landscape surface a docked prompt that fits neither under
    // the cards nor over your card takes both cards' place: never part of one.
    function test_aShortSurfaceDockTakesWholeCards_data() {
        return [{tag: "Move", height: 954}, {tag: "shorter", height: 800}, {tag: "short", height: 700},
                {tag: "shortest", height: 620}]
    }

    function test_aShortSurfaceDockTakesWholeCards(data) {
        testCase.width = 1696
        testCase.height = data.height
        var promotion = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var legal = [{from: "e1", to: "e2", promotion: null}]
        for (var piece of ["q", "r", "b", "n"])
            legal.push({from: "a7", to: "a8", promotion: piece, san: "a8=" + piece.toUpperCase()})
        open({fen: promotion, position_history: [promotion], move_history: [], last_move: null, legal_moves: legal})
        verify(board.sideLayout)
        var top = rectIn(findChild(board, "topPlayerBar"), board)
        var bottom = rectIn(findChild(board, "bottomPlayerBar"), board)
        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var picker = findChild(board, "promotionLoader")
        verify(picker.item !== null)
        var y = picker.y
        verify(y >= bottom.y + bottom.h - 0.5 || Math.abs(y - bottom.y) < 0.5 || Math.abs(y - top.y) < 0.5,
               "dock at " + y + ": cards " + top.y + "-" + (top.y + top.h) + ", " + bottom.y + "-" + (bottom.y + bottom.h))
        // The place taken holds the whole picker.
        verify(board.height - y >= picker.item.fitHeight - 0.5,
               "room " + (board.height - y) + " for " + picker.item.fitHeight)
        picker.item.dismissed()

        // The result docks the same way. The end presets take the
        // opponent's status band only while the card leaves it clear: a
        // card over both cards would sit under them.
        endpoint.finishGame("layout", "white", "Resignation")
        compare(board.chatPresetGroup, "end")
        var result = findChild(board, "gameOverLoader")
        verify(result.item !== null && waitForRendering(result.item))
        y = result.y
        verify(y >= bottom.y + bottom.h - 0.5 || Math.abs(y - bottom.y) < 0.5 || Math.abs(y - top.y) < 0.5,
               "result at " + y)
        var card = rectIn(findChild(result.item, "dialogPanel"), board)
        var chat = findChild(board, "resultChatPresets")
        var band = rectIn(chat, board)
        if (chat.visible)
            verify(band.y + band.h <= card.y + 0.5 || band.y >= card.y + card.h - 0.5,
                   "presets " + band.y + "-" + (band.y + band.h) + " over the card " + card.y + "-" + (card.y + card.h))
        // The Move's landscape view keeps them.
        if (data.height === 954) verify(chat.visible)
        testCase.width = 954
        testCase.height = 1696
    }

    // Beside the board a docked prompt takes the panel under the cards, with
    // its card in the cards' column; one that needs more room takes your
    // card's place as well, never part of a card. The board stays in view.
    function test_landscapeDocksTakeThePanelBesideTheBoard() {
        testCase.width = 1696
        testCase.height = 954
        app.setConfirmMoves("always")
        var promotion = "7k/P7/8/8/8/8/8/4K3 w - - 0 1"
        var legal = [{from: "e1", to: "e2", promotion: null}]
        for (var piece of ["q", "r", "b", "n"])
            legal.push({from: "a7", to: "a8", promotion: piece, san: "a8=" + piece.toUpperCase()})
        open({fen: promotion, position_history: [promotion], move_history: [], last_move: null,
              legal_moves: legal})
        verify(board.sideLayout)
        var h1 = rectIn(findChild(board, "boardSquare-h1"), board)
        var boardRight = h1.x + h1.w
        var top = rectIn(findChild(board, "topPlayerBar"), board)
        var bottom = rectIn(findChild(board, "bottomPlayerBar"), board)
        function verifyDocked(loader, mayTakeYourCard) {
            verify(loader.item !== null && waitForRendering(loader.item))
            verify(loader.x >= boardRight - 0.5)
            fuzzyCompare(loader.x + loader.width, board.width, 0.5)
            verify(loader.y + loader.height <= board.height + 0.5)
            var underCards = loader.y >= bottom.y + bottom.h - 0.5
            var onYourCard = Math.abs(loader.y - bottom.y) < 0.5
            verify(underCards || (mayTakeYourCard && onYourCard))
            var card = rectIn(findChild(loader.item, "dialogPanel"), board)
            fuzzyCompare(card.x, top.x, 0.5)
            fuzzyCompare(card.w, top.w, 0.5)
            verify(card.y >= loader.y - 0.5)
            compare(findChild(loader.item, "dialogPager").pageCount, 1)
        }

        board.onSquareTapped("e1")
        board.onSquareTapped("e2")
        var confirmation = findChild(board, "moveConfirmationLoader")
        // Your clock stays in view above the confirmation.
        verifyDocked(confirmation, false)
        board.cancelPendingMove()

        board.onSquareTapped("a7")
        board.onSquareTapped("a8")
        var picker = findChild(board, "promotionLoader")
        verifyDocked(picker, true)
        verify(findChild(board, "boardSquare-a8").isLegalDestination)
        picker.item.dismissed()

        endpoint.finishGame("layout", "white", "Checkmate")
        var result = findChild(board, "gameOverLoader")
        verifyDocked(result, true)
        var guard = findChild(board, "resultTapGuard")
        compare(guard.x, result.x)
        compare(guard.width, result.width)
        testCase.width = 954
        testCase.height = 1696
    }

    // Beside the board the stopped-updates notice takes the panel's room
    // under the buttons and the board keeps its size.
    function test_landscapeStreamNoticeTakesThePanel() {
        testCase.width = 1696
        testCase.height = 954
        open({game_stream_connected: true})
        var a8 = findChild(board, "boardSquare-a8")
        var squareSize = a8.width
        endpoint.reply({type: "GameStreamFailed", game_id: "layout",
                        message: "Updates stopped. Return to Home and reopen this game."})
        var notice = findChild(board, "boardStreamFailureNotice")
        verify(notice.visible && waitForRendering(notice))
        verify(!board.streamFailureNeedsDetails)
        var toolbar = rectIn(findChild(board, "boardToolbar"), board)
        var noticeRect = rectIn(notice, board)
        compare(noticeRect.x, toolbar.x)
        compare(noticeRect.w, toolbar.w)
        verify(noticeRect.y >= toolbar.y + toolbar.h)
        verify(noticeRect.y + notice.implicitHeight <= board.height)
        compare(a8.width, squareSize)
        testCase.width = 954
        testCase.height = 1696
    }

    // The three-up card keeps every label whole on every canvas. "Accept
    // rematch" needs 225 px at the smallest size, and a landscape card's
    // cell leaves 215-217, so it takes two lines inside the same button,
    // as Review's cooldown labels beside it do (round 224). The rows keep
    // their heights, and the card stays one page.
    function test_theThreeUpCardsLabelsFitOnEveryCanvas_data() {
        return [
            {tag: "954x1696", width: 954, height: 1696},
            {tag: "1696x954", width: 1696, height: 954},
            {tag: "1620x2160", width: 1620, height: 2160},
            {tag: "2160x1620", width: 2160, height: 1620},
            {tag: "1404x1872", width: 1404, height: 1872},
            {tag: "1872x1404", width: 1872, height: 1404}
        ]
    }

    function test_theThreeUpCardsLabelsFitOnEveryCanvas(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            open({legal_moves: [], outcome: {result: "white", reason: "Resignation"},
                  rematch: {username: "Rival", minutes: 5, increment: 3, rated: true, color: "black", new_opponent: true}})
            var result = findChild(board, "gameOverLoader")
            verify(result.item !== null && waitForRendering(result.item))
            var names = ["reviewFinishedGameButton", "rematchButton", "gameOverNewGameButton",
                         "viewFinalBoardButton", "newOpponentButton", "gameOverHomeButton"]
            var buttons = names.map(function(name) { return findChild(result.item, name) })
            var heights = buttons.map(function(button) { return button.height })
            var checkWhole = function(state) {
                for (var i = 0; i < buttons.length; i++) {
                    var button = buttons[i]
                    var label = button.contentItem
                    var room = label.width - label.leftPadding - label.rightPadding
                    verify(button.visible, state + ": " + names[i])
                    verify(!label.truncated, state + ": " + button.text + " is cut in " + Math.round(room) + " px")
                    verify(label.lineCount <= 2, state + ": " + button.text + " takes " + label.lineCount + " lines")
                    verify(label.contentWidth <= room + 0.5, state + ": " + button.text + " runs past its button")
                    verify(label.contentHeight <= label.height + 0.5, state + ": " + button.text + " runs out of its button")
                    compare(button.height, heights[i], state + ": " + button.text + " changed the button's height")
                    verify(button.font.pixelSize >= theme.fontSmall, button.text)
                }
                compare(buttons[1].height, buttons[0].height, state)
                verify(findChild(result.item, "dialogPager").pageCount <= 1, state + ": the card pages")
            }
            checkWhole("Rematch")
            endpoint.reply({type: "PendingChallenges", challenges: [{id: "next1234", challenger: "Rival",
                limit_seconds: 300, increment_seconds: 3, time_control: "clock", rated: true, board_supported: true,
                rematch_of: "layout"}]})
            verify(waitForRendering(result.item))
            compare(buttons[1].text, "Accept rematch")
            checkWhole("Accept rematch")
            board.finalPositionUnavailable = true
            verify(waitForRendering(result.item))
            compare(buttons[3].text, "Last position")
            checkWhole("Last position")
            tryVerify(function() { return board.resultActionsArmed }, 3000)
            mouseClick(buttons[1], buttons[1].width / 2, buttons[1].height / 2)
            verify(waitForRendering(result.item))
            compare(buttons[1].text, "Accepting…")
            checkWhole("Accepting")
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    Component {
        id: noticeWrapComponent
        Text { wrapMode: Text.WordWrap }
    }

    // A finish without its final position says so beside the status once
    // the card is put away. A status longer than "You won · Resignation"
    // left the whole notice too little room for two lines, and it lost its
    // end after "showing". It now takes three lines, and the status wraps
    // to leave room for them where it still shows whole; where it can't and
    // the notice would need more, it says "Final position unavailable",
    // which fits the slot's narrowest room (round 224). Where the status
    // leaves no readable room, the notice steps aside as every detail does.
    function test_theUnavailableFinishNoticeIsNeverCut_data() {
        var canvases = [[954, 1696], [1696, 954], [1620, 2160], [2160, 1620], [1404, 1872], [1872, 1404]]
        var endings = [{result: "white", reason: "Resignation"}, {result: "black", reason: "Time forfeit"},
                       {result: "draw", reason: "Threefold repetition"}, {result: "draw", reason: "Draw by agreement"},
                       {result: "white", reason: "Opponent left the game"}]
        var rows = []
        for (var c = 0; c < canvases.length; c++)
            for (var e = 0; e < endings.length; e++)
                rows.push({tag: canvases[c][0] + "x" + canvases[c][1] + " " + endings[e].reason,
                           width: canvases[c][0], height: canvases[c][1], outcome: endings[e]})
        return rows
    }

    function test_theUnavailableFinishNoticeIsNeverCut(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            open()
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "layout", your_color: "white",
                            outcome: data.outcome})
            verify(board.gameOver && board.finalPositionUnavailable)
            var result = findChild(board, "gameOverLoader")
            verify(result.item !== null && waitForRendering(result.item))
            findChild(result.item, "viewFinalBoardButton").clicked()
            verify(waitForRendering(board))
            var whole = "Final position unavailable · showing last loaded position"
            var notice = findChild(board, "finalPositionNoticeText")
            var detail = findChild(board, "statusDetail")
            verify(detail.visible)
            if (detail.width === 0) return
            verify(notice.width >= theme.touchTarget * 2, notice.width)
            verify(!notice.truncated, notice.text + " is cut short in " + notice.width + " px")
            verify(notice.lineCount <= 3, notice.text)
            verify(notice.contentHeight <= notice.height + 0.5, notice.text + " is " + notice.contentHeight + " px tall")
            var copy = createTemporaryObject(noticeWrapComponent, testCase,
                                             {width: notice.width, text: whole, font: notice.font})
            if (copy.lineCount <= 3) compare(notice.text, whole)
            else compare(notice.text, "Final position unavailable")
            var status = findChild(board, "playerStatusText")
            verify(status.visible)
            verify(!status.truncated, status.text + " is cut beside the notice")
            verify(status.contentHeight <= status.height + 0.5, status.text)
            verify(status.mapToItem(board, status.width, 0).x <= detail.mapToItem(board, 0, 0).x + 0.5)
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // On the six canvases the notice always has its room: beside every
    // ending's status it shows whole, and where the status is too long to
    // leave its three-line room on one line ("You won · Opponent left the
    // game" in portrait, three endings in landscape) the status wraps to two
    // lines and leaves it (round 260).
    function test_theUnavailableFinishNoticeAlwaysHasItsRoom_data() {
        return test_theUnavailableFinishNoticeIsNeverCut_data()
    }

    function test_theUnavailableFinishNoticeAlwaysHasItsRoom(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            open()
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "layout", your_color: "white",
                            outcome: data.outcome})
            var result = findChild(board, "gameOverLoader")
            verify(result.item !== null && waitForRendering(result.item))
            findChild(result.item, "viewFinalBoardButton").clicked()
            verify(waitForRendering(board))
            var notice = findChild(board, "finalPositionNoticeText")
            var detail = findChild(board, "statusDetail")
            verify(detail.visible)
            verify(detail.width >= theme.touchTarget * 2, "the notice has " + detail.width + " px")
            compare(notice.text, "Final position unavailable · showing last loaded position")
            verify(!notice.truncated, notice.text + " is cut short in " + notice.width + " px")
            verify(notice.lineCount <= 3, notice.text)
            var status = findChild(board, "playerStatusText")
            verify(!status.truncated, status.text + " is cut beside the notice")
            verify(status.lineCount <= 2, status.text)
            verify(status.contentHeight <= status.height + 0.5, status.text)
            verify(status.mapToItem(board, status.width, 0).x <= detail.mapToItem(board, 0, 0).x + 0.5)
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // A detail keeps its whole width where it fits after the whole status,
    // shrinks with the room down to two touch targets, and below that steps
    // aside rather than show a stub, on one line and in the two-line band
    // alike: the status wraps to make room only for a minimum the bar was
    // given. The status shows once all the way down (round 260).
    function test_aDetailShrinksToTwoTouchTargetsThenStepsAside_data() {
        return [
            {tag: "one line", height: theme.liveStatusLineHeight},
            {tag: "two-line band", height: theme.liveStatusBandHeight}
        ]
    }

    function test_aDetailShrinksToTwoTouchTargetsThenStepsAside(data) {
        var bar = createTemporaryObject(playerBarComponent, testCase, {
            width: 862, showStatusLine: true, statusLineHeight: data.height,
            statusText: "Your move"
        })
        var detail = createTemporaryObject(textComponent, testCase)
        bar.statusAccessory = detail
        detail.text = "Rated Classical 30+20"
        var status = findChild(bar, "playerStatusText")
        tryVerify(function() { return status.width > 0 })
        var slot = detail.parent
        var wanted = Math.ceil(detail.implicitWidth)
        verify(wanted > theme.touchTarget * 2, wanted)
        var seen = {whole: 0, shrunk: 0, aside: 0}
        for (var w = 862; w >= 300; w -= 3) {
            bar.width = w
            var room = slot.room
            var at = w + " px wide, room " + room
            if (room >= wanted) {
                compare(detail.width, wanted, at)
                seen.whole++
            } else if (room >= theme.touchTarget * 2) {
                compare(detail.width, room, at)
                seen.shrunk++
            } else {
                compare(detail.width, 0, at)
                if (room >= theme.touchTarget) seen.aside++
            }
            compare(visibleTexts(bar, "Your move").length, 1, at)
        }
        verify(seen.whole > 0 && seen.shrunk > 0 && seen.aside > 0, JSON.stringify(seen))
    }

    // The notice's minimum width (statusAccessoryMinimumWidth) is the
    // narrowest at which a text lays out whole in so many lines, with a pixel
    // or two to spare: whole there and not 4 px narrower, whether its lines
    // or its longest word decide it, and with one-letter words counted with
    // their spaces (round 224).
    function test_theNoticesMinimumIsTheNarrowestWidthItShowsWhole_data() {
        var loaded = "Final position unavailable · showing last loaded position"
        return [
            {tag: "loaded position in three lines", text: loaded, lines: 3},
            {tag: "loaded position in two lines", text: loaded, lines: 2},
            {tag: "unavailable", text: "Final position unavailable", lines: 3},
            {tag: "longest word first", text: "Unavailable for now", lines: 3},
            {tag: "one-letter words", text: "a b c d e f g h i j k l m n o", lines: 3},
            {tag: "a one-letter word before a long one", text: "unavailable a unavailable", lines: 2},
            {tag: "unavailable in two lines", text: "Final position unavailable", lines: 2}
        ]
    }

    function test_theNoticesMinimumIsTheNarrowestWidthItShowsWhole(data) {
        var probe = Qt.createQmlObject(
            "import QtQuick 2.5; Text { wrapMode: Text.WordWrap; textFormat: Text.PlainText }", testCase)
        try {
            probe.font.family = theme.fontFamily
            probe.font.pixelSize = theme.fontSmall
            probe.text = data.text
            var whole = function(width) {
                probe.width = width
                return probe.lineCount <= data.lines && probe.contentWidth <= width + 0.5
            }
            var width = board.captionWidthForLines(data.text, data.lines)
            verify(whole(width), data.text + " is not whole in " + data.lines + " lines at " + width + " px")
            verify(!whole(width - 4), data.text + " is whole in " + data.lines + " lines at " + (width - 4) + " px")
        } finally {
            probe.destroy()
        }
    }

    // The notice is laid out on a hidden copy to count its lines (round 224);
    // only the shown notice is drawn in the status's slot.
    function test_theUnavailableFinishNoticeIsDrawnOnce_data() {
        return [{tag: "portrait", width: 954, height: 1696}, {tag: "landscape", width: 1696, height: 954}]
    }

    function test_theUnavailableFinishNoticeIsDrawnOnce(data) {
        testCase.width = data.width
        testCase.height = data.height
        try {
            open()
            endpoint.reply({type: "FinalPositionUnavailable", game_id: "layout", your_color: "white",
                            outcome: {result: "white", reason: "Resignation"}})
            var result = findChild(board, "gameOverLoader")
            verify(result.item !== null && waitForRendering(result.item))
            findChild(result.item, "viewFinalBoardButton").clicked()
            verify(waitForRendering(board))
            var detail = findChild(board, "statusDetail")
            verify(detail.visible)
            var drawn = []
            var collect = function(item) {
                if (!item.visible) return
                if (item.text !== undefined && String(item.text).length > 0) drawn.push(String(item.text))
                for (var i = 0; i < item.children.length; ++i) collect(item.children[i])
            }
            collect(detail)
            compare(drawn, ["Final position unavailable · showing last loaded position"])
        } finally {
            testCase.width = 954
            testCase.height = 1696
        }
    }

    // Each line of the description takes its part's width only where one
    // was measured; the lines after those keep the description's width, and
    // laying it out on any canvas logs no error (round 234).
    function test_theMenuDescriptionLaysOutWithoutAnError_data() {
        return test_theMenuDescriptionWrapsBetweenItsParts_data()
    }

    function test_theMenuDescriptionLaysOutWithoutAnError(data) {
        failOnWarning(/Error:/)
        test_theMenuDescriptionWrapsBetweenItsParts(data)
    }
}

import QtQuick 2.5
import QtTest 1.2

// Swipes and the manual refresh outside live games, driven through main.qml
// like tst_game_review_layout.qml: the score sheet pages by swipe while its
// move cells keep their taps, Review options offers "Refresh screen", and a
// diagonal swipe off the board refreshes the window.
TestCase {
    id: testCase
    name: "SwipeGestures"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    readonly property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    function init() {
        width = 954
        height = 1696
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
    }

    // The knights' shuffle: 1. Nf3 Nf6 2. Ng1 Ng8, over and over.
    readonly property var shuffleFens: [
        "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - 1 1",
        "rnbqkb1r/pppppppp/5n2/8/8/5N2/PPPPPPPP/RNBQKB1R w KQkq - 2 2",
        "rnbqkb1r/pppppppp/5n2/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 3 2",
        startFen
    ]

    function openReview(plies, analysis) {
        var moves = []
        var fens = [startFen]
        for (var i = 0; i < plies; i++) {
            moves.push(["Nf3", "Nf6", "Ng1", "Ng8"][i % 4])
            fens.push(shuffleFens[i % 4])
        }
        screen.item.selectGameForReview({game_id: "swipes", opponent_name: "Owl"})
        var requestId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        var packet = {type: "GameMoves", request_id: requestId, moves: moves, fens: fens}
        if (analysis) packet.analysis = analysis
        endpoint.reply(packet)
        var review = screen.item
        verify(waitForRendering(review))
        return review
    }

    function click(item) {
        verify(item && item.visible)
        mouseClick(item, item.width / 2, item.height / 2)
    }

    // Drags a mouse from one point of the window to another in ten steps.
    function swipe(x0, y0, x1, y1) {
        mousePress(testCase, x0, y0)
        for (var i = 1; i <= 10; i++)
            mouseMove(testCase, x0 + (x1 - x0) * i / 10, y0 + (y1 - y0) * i / 10)
        mouseRelease(testCase, x1, y1)
    }

    function sheetRows(review) {
        var found = []
        function collect(item) {
            if (item.objectName === "archiveMoveRow") found.push(item)
            for (var i = 0; i < item.children.length; i++) collect(item.children[i])
        }
        collect(findChild(review, "reviewMoveList"))
        return found
    }

    function test_reviewOptionsRefreshTheWindow() {
        var review = openReview(8)
        var windowRefresh = findChild(app, "windowRefresh")
        var ownRefresh = findChild(review, "reviewScreenRefresh")
        verify(windowRefresh && ownRefresh)
        verify(!windowRefresh.refreshing)
        click(findChild(review, "reviewMenuButton"))
        verify(review.showReviewOptions)
        var row = findChild(review, "reviewRefreshScreenButton")
        verify(row.visible)
        verify(row.height >= 96)
        compare(row.text, "Refresh screen")
        click(row)
        // The dialog closes and main.qml repaints the whole window.
        verify(!review.showReviewOptions)
        verify(windowRefresh.refreshing)
        verify(!ownRefresh.refreshing)
        tryVerify(function() { return !windowRefresh.refreshing }, 3000)

        // Without main.qml's hook the screen refreshes its own area.
        review.refreshWindow = null
        click(findChild(review, "reviewMenuButton"))
        click(findChild(review, "reviewRefreshScreenButton"))
        verify(!review.showReviewOptions)
        verify(ownRefresh.refreshing)
        verify(!windowRefresh.refreshing)
        tryVerify(function() { return !ownRefresh.refreshing }, 3000)
    }

    // The score sheet turns one page per swipe, and its move cells still
    // take taps.
    function test_scoreSheetSwipesTurnPagesAndCellsKeepTaps() {
        var review = openReview(60)
        var pager = findChild(review, "reviewMoveList")
        tryVerify(function() { return pager.pageCount > 2 })
        compare(pager.currentPage, 1)
        var index = review.currentIndex
        var rows = sheetRows(review)
        var top = rows[0].mapToItem(testCase, 0, 0).y
        var y = top + rows[0].height / 2
        verify(y > 100 && y < testCase.height - 100)
        swipe(700, y, 300, y)
        compare(pager.currentPage, 2)
        compare(pager.contentY, pager.effectivePageStops[1])
        // The swipe moved the sheet, not the game.
        compare(review.currentIndex, index)

        // A tap on a move shown on the new page selects it.
        var shown = null
        for (var i = 0; i < rows.length && !shown; i++) {
            if (pager.shows(rows[i].y, rows[i].height)) shown = rows[i]
        }
        verify(shown)
        var cell = findChild(shown, "whiteMoveCell")
        click(cell)
        verify(cell.isCurrent)
        verify(review.currentIndex !== index)
        compare(pager.currentPage, 2)

        swipe(300, y, 700, y)
        compare(pager.currentPage, 1)
        verify(cell.isCurrent)
    }

    function test_diagonalSwipeOffTheBoardRefreshesTheWindow() {
        var review = openReview(60)
        var windowRefresh = findChild(app, "windowRefresh")
        var pager = findChild(review, "reviewMoveList")
        tryVerify(function() { return pager.pageCount > 2 })
        var top = sheetRows(review)[0].mapToItem(testCase, 0, 0).y
        var index = review.currentIndex
        // Down and to the right across the score sheet.
        swipe(250, top + 20, 470, top + 220)
        verify(windowRefresh.refreshing)
        // It is neither a page swipe nor a tap on the move it started on.
        compare(pager.currentPage, 1)
        compare(review.currentIndex, index)
        tryVerify(function() { return !windowRefresh.refreshing }, 3000)

        // Up and to the left works as well.
        swipe(470, top + 220, 250, top + 20)
        verify(windowRefresh.refreshing)
        tryVerify(function() { return !windowRefresh.refreshing }, 3000)
    }

    function test_diagonalSwipeNeverStartsOnTheBoardOrAnEdge_data() {
        return [
            {tag: "on the board", square: "d5"},
            {tag: "from the top edge band", from: [300, 60], to: [500, 260]},
            {tag: "from the bottom edge band", from: [500, 1650], to: [300, 1450]},
            {tag: "too short", square: null, short: true}
        ]
    }

    function test_diagonalSwipeNeverStartsOnTheBoardOrAnEdge(data) {
        var review = openReview(60)
        var windowRefresh = findChild(app, "windowRefresh")
        var from = data.from
        var to = data.to
        if (data.square) {
            var square = findChild(review, "boardSquare-" + data.square)
            verify(square && square.visible)
            var center = square.mapToItem(testCase, square.width / 2, square.height / 2)
            from = [center.x, center.y]
            to = [center.x + 200, center.y + 200]
        } else if (data.short) {
            var top = sheetRows(review)[0].mapToItem(testCase, 0, 0).y
            from = [250, top + 20]
            to = [250 + 150, top + 20 + 150]
        }
        swipe(from[0], from[1], to[0], to[1])
        verify(!windowRefresh.refreshing)
        verify(!findChild(review, "reviewScreenRefresh").refreshing)
    }

    // The review's board overlay (best-move arrow and judgment badge) takes
    // no input, so a press on it is a press on the board: never a refresh.
    function test_diagonalSwipeNeverStartsOnTheReviewOverlay() {
        var analysis = []
        for (var i = 0; i < 60; i++) analysis.push({eval_cp: 20})
        analysis[2] = {eval_cp: -10, judgment: "Inaccuracy", judgment_comment: "Inaccuracy. Nc3 was best.",
                       best: "b1c3"}
        var review = openReview(60, analysis)
        review.showArrows = true
        review.currentIndex = 3
        verify(waitForRendering(review))
        var arrows = findChild(review, "reviewBoardArrows")
        var badge = findChild(review, "reviewJudgmentBadge")
        verify(arrows.visible)
        compare(arrows.arrows.length, 1)
        verify(badge.visible)
        var start = arrows.squareCenter(arrows.arrows[0].from)
        var end = arrows.squareCenter(arrows.arrows[0].to)
        var points = [
            badge.mapToItem(testCase, badge.width / 2, badge.height / 2),
            arrows.mapToItem(testCase, (start.x + end.x) / 2, (start.y + end.y) / 2)
        ]
        var windowRefresh = findChild(app, "windowRefresh")
        for (var p = 0; p < points.length; p++) {
            var at = points[p]
            verify(at.x > 100 && at.x < testCase.width - 100 && at.y > 100 && at.y < testCase.height - 100)
            swipe(at.x, at.y, at.x + (at.x < testCase.width / 2 ? 200 : -200), at.y + 200)
            verify(!windowRefresh.refreshing, "a diagonal from overlay point " + p + " refreshed")
            verify(!findChild(review, "reviewScreenRefresh").refreshing)
            compare(review.currentIndex, 3)
        }
    }
}

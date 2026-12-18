import QtQuick 2.5
import QtTest 1.2
import "../ui/SwipeGesture.js" as SwipeGesture
import "../ui"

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

    // The thresholds at their exact edges (Theme: a 100 px edge band, 160 px
    // of travel, a ratio of 2). A press on the band's inner line is inside the
    // screen; a page swipe needs more than twice as far across as down; a
    // diagonal swipe takes exactly twice either way.
    function test_swipeRulesAtTheirEdges() {
        var screen = {width: 1000, height: 2000}
        verify(!SwipeGesture.inEdgeBand(screen, 100, 1000, 100))
        verify(SwipeGesture.inEdgeBand(screen, 99.5, 1000, 100))
        verify(!SwipeGesture.inEdgeBand(screen, 500, 100, 100))
        verify(SwipeGesture.inEdgeBand(screen, 500, 99.5, 100))
        verify(!SwipeGesture.inEdgeBand(screen, 900, 1000, 100))
        verify(SwipeGesture.inEdgeBand(screen, 900.5, 1000, 100))
        verify(!SwipeGesture.inEdgeBand(screen, 500, 1900, 100))
        verify(SwipeGesture.inEdgeBand(screen, 500, 1900.5, 100))
        verify(SwipeGesture.inEdgeBand(null, 500, 1000, 100))

        compare(SwipeGesture.pageSwipeDirection(-160, 0, 160, 2), -1)
        compare(SwipeGesture.pageSwipeDirection(160, 0, 160, 2), 1)
        compare(SwipeGesture.pageSwipeDirection(159.5, 0, 160, 2), 0)
        compare(SwipeGesture.pageSwipeDirection(400, 200, 160, 2), 0)
        compare(SwipeGesture.pageSwipeDirection(-401, 200, 160, 2), -1)
        compare(SwipeGesture.pageSwipeDirection(100, 10, 160, 2), 0, "short, however straight")

        verify(SwipeGesture.isDiagonalSwipe(160, 160, 160, 2))
        verify(SwipeGesture.isDiagonalSwipe(-320, 160, 160, 2))
        verify(SwipeGesture.isDiagonalSwipe(160, -320, 160, 2))
        verify(!SwipeGesture.isDiagonalSwipe(159.5, 300, 160, 2))
        verify(!SwipeGesture.isDiagonalSwipe(300, 159.5, 160, 2))
        verify(!SwipeGesture.isDiagonalSwipe(321, 160, 160, 2))
        verify(!SwipeGesture.isDiagonalSwipe(160, 321, 160, 2))
    }

    // One row of 100 px cells, each a case of pressTarget's search.
    Component {
        id: pressTree

        Item {
            width: 1000
            height: 100

            // A disabled panel: its area takes no press, its board still blocks.
            Item {
                x: 0
                width: 200
                height: 100
                enabled: false
                MouseArea { objectName: "disabledArea"; width: 100; height: 100 }
                Item { objectName: "disabledBoard"; x: 100; width: 100; height: 100; readonly property bool blocksSwipes: true }
            }
            // An area below its parent (z < 0), the parent's first child.
            Item {
                x: 200
                width: 100
                height: 100
                MouseArea { objectName: "belowArea"; z: -1; anchors.fill: parent }
            }
            // Wrappers with no width or no height are searched, so their
            // children carry the geometry.
            Item {
                x: 300
                width: 0
                height: 100
                MouseArea { objectName: "narrowWrapped"; width: 100; height: 100 }
            }
            Item {
                x: 400
                width: 100
                height: 0
                MouseArea { objectName: "flatWrapped"; width: 100; height: 100 }
            }
            // An item with a size that misses the point is not searched,
            // however thin; nor is a clipped one, even with no size.
            Item {
                x: 500
                width: 1
                height: 100
                MouseArea { objectName: "pastThinItem"; x: 1; width: 99; height: 100 }
            }
            Item {
                x: 600
                width: 100
                height: 1
                MouseArea { objectName: "belowFlatItem"; y: 1; width: 100; height: 99 }
            }
            Item {
                x: 700
                width: 0
                height: 0
                clip: true
                MouseArea { objectName: "clippedAway"; width: 100; height: 100 }
            }
            Item {
                x: 800
                width: 50
                height: 50
                MouseArea { objectName: "overflowing"; y: 50; width: 100; height: 50 }
            }
        }
    }

    // Where items overlap: a child above its parent, z over declaration order,
    // a text field, and the item a pager's search stops at.
    Component {
        id: stackTree

        Item {
            width: 400
            height: 100

            // A control inside a control, at the same z: the inner one is on top.
            MouseArea {
                objectName: "outerArea"
                width: 100
                height: 100
                MouseArea { objectName: "innerArea"; anchors.fill: parent }
            }
            // A raised child declared first is still above a later sibling.
            Item {
                x: 100
                width: 100
                height: 100
                MouseArea { objectName: "raisedFirst"; z: 1; anchors.fill: parent }
                MouseArea { objectName: "plainSecond"; anchors.fill: parent }
            }
            TextInput { objectName: "textField"; x: 200; width: 100; height: 100 }
            // A pager (stopAt) above a control: the search ends at the pager.
            MouseArea { objectName: "underStop"; x: 300; width: 100; height: 100 }
            Item { objectName: "stopHere"; x: 300; width: 100; height: 100 }
        }
    }

    function test_pressTargetStacksAndStopsTheWayQtDoes() {
        var tree = createTemporaryObject(stackTree, testCase)
        verify(tree)
        var stop = null
        for (var i = 0; i < tree.children.length; ++i)
            if (tree.children[i].objectName === "stopHere") stop = tree.children[i]
        verify(stop)
        function target(x, y, stopAt) {
            var scene = tree.mapToItem(null, x, y)
            var found = SwipeGesture.pressTarget(tree, scene.x, scene.y, stopAt)
            return found ? found.kind + ":" + found.item.objectName : "none"
        }
        compare(target(50, 50), "input:innerArea", "a child is above its parent")
        compare(target(150, 50), "input:raisedFirst", "z before declaration order")
        compare(target(250, 50), "exempt:textField", "a text field keeps its drags")
        compare(target(350, 50, stop), "stop:stopHere", "nothing above the pager took the press")
        compare(target(350, 50), "input:underStop")
    }

    // A swipe may start on a pager's blank space, where nothing above it takes
    // the press, as on History's list below its rows.
    function test_aPageSwipeMayStartOnThePagersBlankSpace() {
        endpoint.reply({type: "GameHistory", request_id: screen.item.pendingHistoryRequest, games: [
            {game_id: "game0001", opponent_name: "MagnusFan", opponent_rating: 2241, result: "win", speed: "rapid"}]})
        var pager = findChild(screen.item, "historyList")
        verify(pager && pager.visible)
        var blank = pager.mapToItem(null, pager.width / 2, pager.height - 150)
        var found = SwipeGesture.pressTarget(SwipeGesture.sceneRoot(pager), blank.x, blank.y, pager)
        compare(found ? found.kind : "none", "stop")
        verify(pager.swipeMayStartAt(blank.x, blank.y))
    }

    function test_pressTargetSearchesTheWayItsRuleSays() {
        var tree = createTemporaryObject(pressTree, testCase)
        verify(tree)
        function target(x, y) {
            var scene = tree.mapToItem(null, x, y)
            var found = SwipeGesture.pressTarget(tree, scene.x, scene.y)
            return found ? found.kind + ":" + found.item.objectName : "none"
        }
        compare(target(50, 50), "none", "a disabled panel's area takes no press")
        compare(target(150, 50), "exempt:disabledBoard", "a board blocks swipes even when disabled")
        compare(target(250, 50), "input:belowArea", "the lowest child below its parent is searched")
        compare(target(350, 50), "input:narrowWrapped")
        compare(target(450, 50), "input:flatWrapped")
        compare(target(550, 50), "none")
        compare(target(650, 50), "none")
        compare(target(750, 50), "none")
        compare(target(825, 75), "none")
    }

    // A window-sized area with one large control and the diagonal-swipe
    // watch beneath it, as main.qml has one beneath every screen.
    Component {
        id: watchedArea

        Item {
            property alias watch: watch
            property alias control: control
            property int refreshes: 0
            width: 954
            height: 1696

            MouseArea { id: control; objectName: "largeControl"; x: 200; y: 300; width: 400; height: 400 }
            RefreshSwipe {
                id: watch
                anchors.fill: parent
                z: -1
                scope: parent
                onTriggered: ++parent.refreshes
            }
        }
    }

    // A stroke that starts and ends on the same control stays its tap; one
    // that leaves it, or starts on nothing, asks for the refresh. A release
    // with no press of its own before it asks for nothing.
    function test_aDiagonalStrokeLeftOnItsControlStaysItsTap() {
        app.visible = false
        var area = createTemporaryObject(watchedArea, testCase)
        verify(area)
        var watch = area.watch
        var on = area.control.mapToItem(null, 20, 20)
        verify(!watch.finish(200, 200, on.x + 200, on.y + 200), "a release before any press")
        compare(area.refreshes, 0)

        watch.begin(on.x, on.y)
        verify(!watch.finish(200, 200, on.x + 200, on.y + 200))
        compare(area.refreshes, 0)
        verify(!watch.finish(200, 200, on.x + 200, on.y + 200), "the same release again")
        compare(area.refreshes, 0)

        watch.begin(on.x, on.y)
        verify(watch.finish(400, 200, on.x + 400, on.y + 200))
        compare(area.refreshes, 1)

        var empty = area.mapToItem(null, 700, 900)
        watch.begin(empty.x, empty.y)
        verify(watch.finish(-200, 200, empty.x - 200, empty.y + 200))
        compare(area.refreshes, 2)
        watch.begin(empty.x, empty.y)
        verify(!watch.finish(150, 150, empty.x + 150, empty.y + 150), "too short")
        compare(area.refreshes, 2)
    }

    // The watch only watches: dragged across the screen it never becomes
    // the drag's owner, so nothing beneath a screen loses its drags.
    function test_theDiagonalWatchNeverTakesTheDrag() {
        app.visible = false
        var area = createTemporaryObject(watchedArea, testCase)
        verify(area)
        var handler = null
        for (var i = 0; i < area.watch.data.length; ++i) {
            if (area.watch.data[i].objectName === "refreshSwipeHandler") handler = area.watch.data[i]
        }
        verify(handler)
        mousePress(area, 700, 900)
        for (var step = 1; step <= 10; ++step) {
            mouseMove(area, 700 - 20 * step, 900 + 20 * step)
            verify(!handler.active, "active after step " + step)
        }
        mouseRelease(area, 500, 1100)
        compare(area.refreshes, 1)
    }
}

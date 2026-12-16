import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "EinkPagedFlickable"
    when: windowShown
    visible: true
    width: 600
    height: 400

    EinkPagedFlickable {
        id: pager
        anchors.fill: parent
        contentHeight: 1200
    }

    EinkPagedFlickable {
        id: logicalPager
        width: 600
        height: 400
        visible: false
        contentHeight: 800
        pageStops: [550, 275, 275, -5, 900, Infinity, 0]
    }

    EinkPagedFlickable {
        id: tallSectionPager
        width: 600
        height: 310
        contentHeight: 1140
        pageStops: [0, 400, 800]
    }

    EinkPagedFlickable {
        id: shortLogicalPager
        width: 600
        height: 400
        visible: false
        contentHeight: 350
        pageStops: [0, 100]
    }

    // Blocks: 0-200, 210-410, 420-570 (holds a button), an oversized stacked
    // card 580-1280 (seven 100 px rows), and 1290-1410.
    EinkPagedFlickable {
        id: blockPager
        width: 600
        height: 600
        contentHeight: blockColumn.height
        property int hiddenClicks: 0

        Column {
            id: blockColumn
            width: parent.width
            spacing: 10
            Rectangle { width: parent.width; height: 200; color: "#ddd" }
            Rectangle { width: parent.width; height: 200; color: "#ccc" }
            Rectangle {
                id: buttonBlock
                width: parent.width
                height: 150
                color: "#bbb"
                MouseArea {
                    objectName: "hiddenButton"
                    anchors.fill: parent
                    onClicked: blockPager.hiddenClicks++
                }
            }
            Rectangle {
                id: tallCard
                width: parent.width
                height: tallRows.height
                color: "#eee"
                Rectangle { width: 8; height: parent.height; color: "#555" }
                Column {
                    id: tallRows
                    width: parent.width
                    Repeater {
                        model: 7
                        Rectangle { width: tallRows.width; height: 100; color: "#aaa" }
                    }
                }
            }
            Rectangle { width: parent.width; height: 120; color: "#999" }
        }
    }

    // A tall block with no stacked children falls back to overlapping strides.
    EinkPagedFlickable {
        id: leafPager
        width: 600
        height: 600
        // Visible: block discovery ignores hidden content.
        contentHeight: leafColumn.height

        Column {
            id: leafColumn
            width: parent.width
            spacing: 10
            Rectangle { width: parent.width; height: 100 }
            Rectangle { width: parent.width; height: 1000 }
            Rectangle { width: parent.width; height: 100 }
        }
    }

    EinkPagedFlickable {
        id: rowPager
        width: 600
        height: 600
        // Visible: block discovery ignores hidden content.
        contentHeight: rowColumn.height

        Column {
            id: rowColumn
            width: parent.width
            Repeater {
                model: 12
                Rectangle { width: rowColumn.width; height: 90 }
            }
        }
    }

    // Blocks 0-480, 500-985 and 1005-1105: the second fits a page but starts
    // in the spacing just below the first page's bottom edge (492).
    EinkPagedFlickable {
        id: gapPager
        width: 600
        height: 600
        contentHeight: gapColumn.height

        Column {
            id: gapColumn
            width: parent.width
            spacing: 20
            Rectangle { width: parent.width; height: 480 }
            Rectangle { id: gapFittingBlock; width: parent.width; height: 485 }
            Rectangle { width: parent.width; height: 100 }
        }
    }

    // AppDialog's pageByRow pattern: rowPageStops(children, true) in the
    // default mode, with one card taller than a page whose 130 px rows do not
    // line up with page-height breaks.
    EinkPagedFlickable {
        id: dialogRowPager
        width: 600
        height: 600
        contentHeight: dialogRowColumn.height

        Column {
            id: dialogRowColumn
            width: parent.width
            spacing: 10
            Rectangle { width: parent.width; height: 100 }
            Rectangle {
                width: parent.width
                height: dialogCardRows.height
                Column {
                    id: dialogCardRows
                    width: parent.width
                    Repeater {
                        model: 9
                        Rectangle { width: dialogCardRows.width; height: 130 }
                    }
                }
            }
            Rectangle { width: parent.width; height: 100 }
        }
    }

    // keepRowsTogether with sparse stops: page 1 shows rows up to 300 even
    // though the viewport could reach further.
    EinkPagedFlickable {
        id: keptPager
        width: 600
        height: 600
        keepRowsTogether: true
        contentHeight: 1200
        pageStops: [300, 700]
    }

    EinkPagedFlickable {
        id: footerPager
        width: 600
        height: 600
        footerActionText: "Back to Home"
        footerActionObjectName: "testBackButton"
        contentHeight: 300
        property int backClicks: 0
        onFooterActionClicked: backClicks++
    }

    Component {
        id: widePager
        EinkPagedFlickable { width: 954; height: 400; contentHeight: 1200 }
    }

    // Labels sit beside the chevrons only where both fit; a dialog-width
    // pager shows the chevrons alone rather than "Previo…".
    function test_chevronLabelsShowOnlyWhenTheyFit() {
        var wide = createTemporaryObject(widePager, testCase)
        verify(wide)
        var cases = [{item: pager, labelled: false}, {item: wide, labelled: true}]
        for (var i = 0; i < cases.length; i++) {
            var up = findChild(cases[i].item, "pageUpButton")
            var down = findChild(cases[i].item, "pageDownButton")
            verify(waitForRendering(up))
            compare(up.showsLabel, cases[i].labelled)
            compare(down.showsLabel, cases[i].labelled)
            verify(!up.contentItem.truncated)
            verify(!down.contentItem.truncated)
            verify(up.hasIcon && down.hasIcon)
        }
    }

    function test_footerActionSharesThePageBar() {
        footerPager.contentHeight = 300
        var bar = findChild(footerPager, "pageBar")
        var back = findChild(footerPager, "testBackButton")
        var previous = findChild(footerPager, "pageUpButton")
        var next = findChild(footerPager, "pageDownButton")
        verify(!footerPager.pagingNeeded)
        verify(bar.visible && back.visible)
        verify(!previous.visible && !next.visible)
        verify(back.height >= theme.touchTarget && back.width >= back.naturalWidth)
        compare(back.mapToItem(footerPager, 0, 0).x, 0)
        mouseClick(back, back.width / 2, back.height / 2)
        compare(footerPager.backClicks, 1)

        // Content that fits the pager but not the space above the reserved
        // bar pages: the bar never toggles, so there is no layout loop.
        footerPager.contentHeight = footerPager.height - 10
        verify(footerPager.pagingNeeded)
        verify(previous.visible && next.visible)
        verify(previous.width >= theme.touchTarget && next.height >= theme.touchTarget)
        // The bar's Row positions on polish.
        tryVerify(function() {
            return Math.abs(next.mapToItem(footerPager, next.width, 0).x - footerPager.width) < 0.5
        })
        verify(back.mapToItem(footerPager, back.width, 0).x < previous.mapToItem(footerPager, 0, 0).x)
        footerPager.pageDown()
        compare(footerPager.currentPage, footerPager.pageCount)
        compare(findChild(footerPager, "pageNumber").text, "2 / 2")
        verify(!findChild(footerPager, "pageNumber").truncated)
    }

    Theme { id: theme }

    function test_keptRowsRevealOnThePageThatShowsThem() {
        keptPager.moveTo(0)
        compare(keptPager.effectivePageStops[1], 300)
        compare(keptPager.visiblePageHeight, 300)
        // A row at 320-400 fits within 0 + pageHeight, but page 1 is cut at
        // 300, so only page 2 actually shows it.
        keptPager.showPageContaining(320, 80)
        compare(keptPager.contentY, 300)
        compare(keptPager.currentPage, 2)
        verify(320 + 80 <= keptPager.contentY + keptPager.visiblePageHeight)
        keptPager.showPageContaining(100, 80)
        compare(keptPager.contentY, 0)
    }

    function init() {
        pager.contentHeight = 1200
        pager.moveTo(0)
        logicalPager.moveTo(0)
        tallSectionPager.moveTo(0)
        blockPager.moveTo(0)
        blockPager.hiddenClicks = 0
        blockPager.z = 0
        rowPager.pageStops = []
        rowPager.moveTo(0)
    }

    function test_pagesEndOnContentBoundaries() {
        compare(blockPager.pageHeight, 492)
        compare(blockPager.effectivePageStops, [0, 420, 880, 1290])
        compare(blockPager.pageBoundaries, [true, true, true, true])
        compare(blockPager.pageCount, 4)
        // The page ends where the next block starts: no sliver of it shows.
        compare(blockPager.visiblePageHeight, 420)
        blockPager.pageDown()
        compare(blockPager.contentY, 420)
        compare(blockPager.visiblePageHeight, 460)
        blockPager.pageDown()
        compare(blockPager.contentY, 880)
        blockPager.pageDown()
        // The last page starts on a block and keeps blank space below it.
        compare(blockPager.contentY, 1290)
        compare(blockPager.maximumContentY, 1290)
        compare(blockPager.currentPage, 4)
        compare(blockPager.visiblePageHeight, blockPager.pageHeight)
        verify(!findChild(blockPager, "pageDownButton").enabled)
        blockPager.pageUp()
        blockPager.pageUp()
        blockPager.pageUp()
        compare(blockPager.contentY, 0)
    }

    function test_blockStepsNeverSkipContent() {
        var stops = blockPager.effectivePageStops
        for (var i = 1; i < stops.length; i++) {
            verify(stops[i] - stops[i - 1] <= blockPager.pageHeight + blockPager.positionTolerance)
        }
        // A card taller than a page breaks between its own rows, and its
        // first page begins at the card's edge.
        verify(stops.indexOf(tallCard.y) < 0)
        compare(stops[2], tallCard.y + 300)
    }

    function test_hiddenRowsBelowTheBoundaryIgnoreTaps() {
        // The test pagers overlap, and a pager with pages takes presses on
        // its blank space (its swipe handler, like a Flickable): raise this
        // one so the taps below reach it.
        blockPager.z = 1
        compare(blockPager.contentY, 0)
        // The button block starts at 420, below this page's boundary.
        mouseClick(blockPager, blockPager.width / 2, 470)
        compare(blockPager.hiddenClicks, 0)
        blockPager.pageDown()
        mouseClick(blockPager, blockPager.width / 2, 50)
        compare(blockPager.hiddenClicks, 1)
    }

    function test_revealTurnsToThePageHidingARow() {
        compare(blockPager.reveal(buttonBlock.y + 10, 50), true)
        compare(blockPager.contentY, 420)
        compare(blockPager.freePosition, false)
        compare(blockPager.reveal(buttonBlock.y + 10, 50), false)
    }

    function test_revealBetweenPageStartsShowsTheWholeViewport() {
        compare(blockPager.reveal(1000, 50), true)
        compare(blockPager.contentY, 1050 - blockPager.pageHeight)
        verify(blockPager.freePosition)
        compare(blockPager.visiblePageHeight, blockPager.pageHeight)
        compare(blockPager.currentPage, 2)
        blockPager.pageDown()
        compare(blockPager.contentY, 880)
        verify(!blockPager.freePosition)
    }

    function test_oversizedLeafUsesOverlappingStrides() {
        compare(leafPager.effectivePageStops, [0, 110, 110 + leafPager.pageStep, 110 + leafPager.pageStep * 2])
        compare(leafPager.pageBoundaries, [true, true, false, false])
        leafPager.moveTo(110)
        // A stride start is not a boundary, so the page shows its full view.
        compare(leafPager.visiblePageHeight, leafPager.pageHeight)
        leafPager.moveTo(0)
        compare(leafPager.visiblePageHeight, 110)
    }

    function test_bottomClampFromRowStopsIsNotABoundary() {
        rowPager.pageStops = rowPager.rowPageStops(rowColumn.children)
        var stops = rowPager.effectivePageStops
        var origin = stops[stops.length - 2]
        compare(stops[stops.length - 1], rowPager.contentHeight - rowPager.pageHeight)
        compare(rowPager.pageBoundaries[stops.length - 1], false)
        rowPager.moveTo(origin)
        // The page above the clamp still ends on a whole row: the row its
        // bottom edge would cut is hidden rather than shown in part.
        var cut = Math.ceil((origin + rowPager.pageHeight) / 90) * 90 - 90
        compare(rowPager.visiblePageHeight, cut - origin)
        rowPager.moveTo(stops[stops.length - 1])
        compare(rowPager.visiblePageHeight, rowPager.pageHeight)
    }

    // Whether `top`-`bottom` (content coordinates) shows whole on some page.
    function shownWholeOnSomePage(flick, top, bottom) {
        for (var p = 0; p < flick.pageCount; ++p) {
            if (top >= flick.effectivePageStops[p] - 0.5 && bottom <= flick.pageVisibleBottom(p) + 0.5)
                return true
        }
        return false
    }

    function test_aBlockStartingInTheSpacingBelowAPageOpensTheNextPage() {
        compare(gapPager.pageHeight, 492)
        compare(gapFittingBlock.y, 500)
        // The second page starts on the block, not in the 8 px of spacing
        // above it, so it shows whole instead of being split by strides.
        compare(gapPager.effectivePageStops, [0, 500, 1005])
        compare(gapPager.pageBoundaries, [true, true, true])
        verify(shownWholeOnSomePage(gapPager, 500, 985))
        gapPager.pageDown()
        compare(gapPager.contentY, 500)
        compare(gapPager.visiblePageHeight, 492)
        gapPager.firstPage()
    }

    function test_dialogRowStopsBreakAnOversizedCardBetweenItsRows() {
        dialogRowPager.pageStops = dialogRowPager.rowPageStops(dialogRowColumn.children, true)
        // The card's own rows start every page inside it. Full-height breaks
        // at 602 and 1094 hid the rows they cut, and Next skipped them.
        compare(dialogRowPager.effectivePageStops, [0, 110, 500, 890, 1290])
        for (var i = 0; i < 9; ++i) {
            var top = 110 + i * 130
            verify(shownWholeOnSomePage(dialogRowPager, top, top + 130), "row " + i + " at " + top)
        }
        dialogRowPager.firstPage()
        var covered = 0
        for (var guard = 0; guard < 10; ++guard) {
            verify(dialogRowPager.contentY <= covered + 0.5, "Next skipped " + covered + "-" + dialogRowPager.contentY)
            covered = Math.max(covered, dialogRowPager.contentY + dialogRowPager.visiblePageHeight)
            if (dialogRowPager.currentPage >= dialogRowPager.pageCount) break
            dialogRowPager.pageDown()
        }
        verify(covered >= dialogRowColumn.height - 0.5)
        dialogRowPager.pageStops = []
        dialogRowPager.firstPage()
    }

    // A supplied page start does not hide a block that fits: on a tall
    // screen the next section can show whole on the current page.
    function test_suppliedStopShowsAWholeBlockThatFits() {
        blockPager.pageStops = [210]
        compare(blockPager.effectivePageStops[1], 210)
        compare(blockPager.visiblePageHeight, 420)
        blockPager.pageStops = []
    }

    function test_topAlignedRowStopsStartEveryPageOnARow() {
        rowPager.pageStops = rowPager.rowPageStops(rowColumn.children, true)
        var stops = rowPager.effectivePageStops
        for (var i = 0; i < stops.length; i++) compare(stops[i] % 90, 0)
        compare(rowPager.maximumContentY, stops[stops.length - 1])
        rowPager.moveTo(0)
        compare(rowPager.visiblePageHeight, stops[1])
    }

    // A page plan that changes after showPageContaining() (a dialog's page
    // bar taking its room as the dialog opens) turns to the page that now
    // holds the row: staying at a former page start left the view between
    // pages, with the row cut by the bottom edge. A page the reader turns
    // to, or any other move, ends that.
    function test_aReplannedPageKeepsTheRowItWasAskedToShow() {
        rowPager.height = 380
        rowPager.pageStops = rowPager.rowPageStops(rowColumn.children, true)
        compare(rowPager.effectivePageStops, [0, 270, 540, 810])
        rowPager.showPageContaining(990, 90)
        compare(rowPager.contentY, 810)
        rowPager.height = 340
        rowPager.pageStops = rowPager.rowPageStops(rowColumn.children, true)
        compare(rowPager.effectivePageStops, [0, 180, 360, 540, 720, 900])
        compare(rowPager.contentY, 900)
        verify(rowPager.shows(990, 90))
        rowPager.pageUp()
        compare(rowPager.contentY, 720)
        compare(rowPager.pageTarget, null)
        rowPager.showPageContaining(990, 90)
        verify(rowPager.pageTarget !== null)
        rowPager.moveTo(0)
        compare(rowPager.pageTarget, null)
        rowPager.height = 380
        rowPager.pageStops = rowPager.rowPageStops(rowColumn.children, true)
        compare(rowPager.contentY, 0)
        rowPager.height = 600
        rowPager.pageStops = []
        rowPager.firstPage()
    }

    // A row-kept plan that loses the page being shown (History's "Load older
    // games" alone on the last page, gone once the archive ends) shows the
    // new last page. The page count still held the old length when the plan
    // changed, so the move indexed past the new plan and fell to page 1.
    function test_aPlanThatLosesTheShownPageShowsTheNewLastPage() {
        keptPager.contentHeight = 1200
        keptPager.pageStops = [300, 700]
        keptPager.lastPage()
        verify(keptPager.pageCount >= 3)
        compare(keptPager.currentPage, keptPager.pageCount)
        // Each step drops the last page while it is shown.
        keptPager.pageStops = [300]
        compare(keptPager.pageCount, 3)
        compare(keptPager.currentPage, 3)
        keptPager.contentHeight = 650
        compare(keptPager.pageCount, 2)
        compare(keptPager.currentPage, 2)
        compare(keptPager.contentY, 300)
        keptPager.pageStops = [300, 700]
        keptPager.contentHeight = 1200
        keptPager.firstPage()
        compare(keptPager.contentY, 0)
    }

    function test_autoPageBreaksCanBeDisabled() {
        blockPager.autoPageBreaks = false
        compare(blockPager.pageBoundaries.indexOf(false) > 0, true)
        compare(blockPager.effectivePageStops[1], blockPager.pageStep)
        blockPager.autoPageBreaks = true
        compare(blockPager.effectivePageStops, [0, 420, 880, 1290])
    }

    function test_logicalPagesLandOnSectionStarts() {
        logicalPager.pageDown()
        compare(logicalPager.contentY, 275)
        compare(logicalPager.currentPage, 2)
        logicalPager.pageDown()
        compare(logicalPager.contentY, 550)
        compare(logicalPager.currentPage, 3)
        compare(logicalPager.pageCount, 3)
        logicalPager.pageDown()
        compare(logicalPager.contentY, 550)
        logicalPager.pageUp()
        compare(logicalPager.contentY, 275)
    }

    function test_longSectionsFillGapsAndReachTheEnd() {
        var visited = [0]
        var count = tallSectionPager.pageCount
        verify(count > 3)
        for (var i = 1; i < count; i++) {
            var previous = tallSectionPager.contentY
            tallSectionPager.pageDown()
            verify(tallSectionPager.contentY > previous)
            verify(tallSectionPager.contentY - previous <= tallSectionPager.pageHeight)
            compare(tallSectionPager.currentPage, i + 1)
            visited.push(tallSectionPager.contentY)
        }
        verify(visited.indexOf(400) !== -1)
        verify(visited.indexOf(800) !== -1)
        compare(tallSectionPager.contentY, tallSectionPager.maximumContentY)
        for (var j = visited.length - 2; j >= 0; j--) {
            tallSectionPager.pageUp()
            compare(tallSectionPager.contentY, visited[j])
        }
    }

    function test_continuousScrollingIsDisabled() {
        compare(pager.continuousScrollingEnabled, false)
        compare(pager.pagingNeeded, true)
        verify(pager.pageCount > 1)
        verify(pager.pageStep > 0)
        verify(pager.pageStep < pager.height)
    }

    function test_shortLogicalContentDoesNotCreatePhantomPages() {
        compare(shortLogicalPager.pagingNeeded, false)
        compare(shortLogicalPager.maximumContentY, 0)
        compare(shortLogicalPager.pageCount, 1)
    }

    function test_pageControlsJumpAndClamp_data() {
        return [{tag: "exact last page", extra: 0}, {tag: "partial last page", extra: 44}]
    }

    function test_pageControlsJumpAndClamp(data) {
        pager.contentHeight = pager.pageHeight + (pager.pageStep * 3) + data.extra
        var pageNumber = findChild(pager, "pageNumber")
        var next = findChild(pager, "pageDownButton")
        var previous = findChild(pager, "pageUpButton")
        var count = data.extra ? 5 : 4
        compare(pager.pageCount, count)
        for (var i = 1; i < count; i++) {
            verify(next.enabled)
            pager.pageDown()
            compare(pager.contentY, Math.min(pager.pageStep * i, pager.maximumContentY))
            compare(pageNumber.text, (i + 1) + " / " + count)
        }
        compare(pager.contentY, pager.maximumContentY)
        verify(!next.enabled)
        for (var j = count - 2; j >= 0; j--) {
            verify(previous.enabled)
            pager.pageUp()
            compare(pager.contentY, pager.pageStep * j)
        }
        verify(!previous.enabled)
    }

    function test_scrollIndicatorTracksPosition() {
        pager.moveTo(pager.maximumContentY / 2)
        fuzzyCompare(pager.scrollProgress, 0.5, 0.001)
    }

    function test_revealSkipsWhenAlreadyVisible() {
        pager.moveTo(0)
        compare(pager.reveal(10, 40), false)
        compare(pager.contentY, 0)
        compare(pager.reveal(pager.pageHeight + 50, 40), true)
        verify(pager.contentY > 0)
        pager.pageUp()
        compare(pager.contentY, 0)
    }

    function test_shorterContentClampsAnOldOffset() {
        pager.moveTo(pager.maximumContentY)
        verify(pager.currentPage > 1)
        pager.contentHeight = 180
        tryCompare(pager, "contentY", 0)
        compare(pager.pageCount, 1)
        verify(!pager.pagingNeeded)
        pager.contentHeight = 920
        compare(pager.currentPage, 1)
        verify(pager.pageCount > 1)
    }

    // --- Swipes (gap 8) ---
    // The window is this TestCase, 600x400, so a swipe may start only in
    // x 100..500, y 100..300 (theme.swipeEdgeMargin). Swipe pagers sit
    // above the overlapping fixtures. Rows are 100 px ListRows, two to a
    // page: page 1 shows rows 0 and 1 at y 0..200.
    Component {
        id: swipePagerComponent
        EinkPagedFlickable {
            id: swipeTarget
            width: 600
            height: 400
            z: 10
            contentHeight: swipeRows.height
            property int rowClicks: 0
            property int navigations: 0
            onPageNavigationRequested: navigations++

            Column {
                id: swipeRows
                width: parent.width
                Repeater {
                    model: 12
                    ListRow {
                        required property int index
                        objectName: "swipeRow-" + index
                        minimumHeight: 100
                        title: "Row " + index
                        onClicked: swipeTarget.rowClicks++
                    }
                }
            }
        }
    }

    // Exempt items stacked inside the swipe band on page 1: a text field,
    // a board square and a board-style input (preventStealing).
    Component {
        id: exemptPagerComponent
        EinkPagedFlickable {
            id: exemptTarget
            width: 600
            height: 400
            z: 10
            contentHeight: exemptRows.height
            property int boardPresses: 0

            Column {
                id: exemptRows
                width: parent.width
                Item { width: parent.width; height: 100 }
                AppTextField {
                    objectName: "exemptTextField"
                    width: parent.width
                    height: 60
                    text: "a username to select"
                }
                BoardSquare {
                    objectName: "exemptBoardSquare"
                    width: parent.width
                    height: 60
                    squareName: "e4"
                }
                Rectangle {
                    width: parent.width
                    height: 60
                    MouseArea {
                        objectName: "exemptBoardInput"
                        anchors.fill: parent
                        preventStealing: true
                        onPressed: exemptTarget.boardPresses++
                    }
                }
                Repeater {
                    model: 10
                    Rectangle { width: exemptRows.width; height: 100; color: "#ddd" }
                }
            }
        }
    }

    function createSwipePager(component) {
        var created = createTemporaryObject(component || swipePagerComponent, testCase)
        verify(created)
        verify(waitForRendering(created))
        tryVerify(function() { return created.pageCount > 2 })
        return created
    }

    // Press, move in steps, release: the way a finger swipes.
    function swipe(x0, y0, x1, y1) {
        mousePress(testCase, x0, y0)
        for (var i = 1; i <= 10; i++)
            mouseMove(testCase, x0 + (x1 - x0) * i / 10, y0 + (y1 - y0) * i / 10)
        mouseRelease(testCase, x1, y1)
    }

    function test_swipeIsJudgedOnReleaseAndTurnsOnePageEachWay() {
        var swiped = createSwipePager()
        var stops = swiped.effectivePageStops
        compare(swiped.currentPage, 1)
        // West across row 1: nothing moves while the finger does.
        mousePress(testCase, 450, 150)
        for (var i = 1; i <= 10; i++) {
            mouseMove(testCase, 450 - 30 * i, 150 + i)
            compare(swiped.contentY, 0)
            compare(swiped.navigations, 0)
        }
        mouseRelease(testCase, 150, 160)
        // One jump to the next page start, through pageDown().
        compare(swiped.currentPage, 2)
        compare(swiped.contentY, stops[1])
        compare(swiped.navigations, 1)
        // The row under the finger was not tapped: the swipe took its press.
        compare(swiped.rowClicks, 0)
        verify(!findChild(swiped, "swipeRow-1").pressed)

        // East: back exactly one page.
        swipe(150, 150, 450, 140)
        compare(swiped.currentPage, 1)
        compare(swiped.contentY, 0)
        compare(swiped.navigations, 2)
        compare(swiped.rowClicks, 0)

        // At either end a swipe that has no page to go to does nothing.
        swipe(150, 150, 450, 150)
        compare(swiped.currentPage, 1)
        compare(swiped.navigations, 2)
        swiped.lastPage()
        var last = swiped.currentPage
        swipe(450, 150, 150, 150)
        compare(swiped.currentPage, last)
        compare(swiped.navigations, 3)
    }

    function test_edgeStartsShortAndVerticalMovesDoNotTurn_data() {
        return [
            {tag: "from the right edge band", page: 1, from: [550, 150], to: [250, 150], clicks: 1},
            {tag: "from the left edge band", page: 2, from: [60, 150], to: [400, 150], clicks: 1},
            {tag: "from the top edge band", page: 1, from: [450, 60], to: [150, 60], clicks: 1},
            {tag: "from the bottom edge band", page: 1, from: [450, 350], to: [150, 350], clicks: 0},
            {tag: "shorter than the minimum", page: 1, from: [450, 150], to: [450 - 150, 150], clicks: 1},
            {tag: "mostly vertical", page: 1, from: [300, 120], to: [320, 290], clicks: 0},
            {tag: "too steep a diagonal", page: 1, from: [450, 110], to: [250, 290], clicks: 0}
        ]
    }

    function test_edgeStartsShortAndVerticalMovesDoNotTurn(data) {
        var swiped = createSwipePager()
        if (data.page === 2) swiped.pageDown()
        var before = swiped.contentY
        var navigations = swiped.navigations
        swipe(data.from[0], data.from[1], data.to[0], data.to[1])
        compare(swiped.currentPage, data.page)
        compare(swiped.contentY, before)
        compare(swiped.navigations, navigations)
        // A movement that is no swipe stays the row's own: released on the
        // row it pressed, it is that row's tap.
        compare(swiped.rowClicks, data.clicks)
    }

    function test_tapsStillReachRows() {
        var swiped = createSwipePager()
        var row = findChild(swiped, "swipeRow-1")
        mouseClick(row, row.width * 0.75, row.height / 2)
        compare(swiped.rowClicks, 1)
        // A tap with a little drift is still a tap.
        mousePress(testCase, 300, 150)
        mouseMove(testCase, 312, 156)
        mouseMove(testCase, 320, 158)
        mouseRelease(testCase, 320, 158)
        compare(swiped.rowClicks, 2)
        compare(swiped.currentPage, 1)
        compare(swiped.navigations, 0)
        // Page buttons still turn pages with a plain tap.
        var next = findChild(swiped, "pageDownButton")
        mouseClick(next, next.width / 2, next.height / 2)
        compare(swiped.currentPage, 2)
        compare(swiped.rowClicks, 2)
    }

    function test_swipesNeverStartOnTextFieldsOrBoards_data() {
        return [
            {tag: "text field", y: 130, name: "exemptTextField"},
            {tag: "board square", y: 190, name: "exemptBoardSquare"},
            // A board that takes no input still owns drags on it.
            {tag: "disabled board square", y: 190, name: "exemptBoardSquare", disabled: true},
            {tag: "board input", y: 250, name: "exemptBoardInput"}
        ]
    }

    function test_swipesNeverStartOnTextFieldsOrBoards(data) {
        var swiped = createSwipePager(exemptPagerComponent)
        var item = findChild(swiped, data.name)
        verify(item && item.visible)
        if (data.disabled) item.enabled = false
        var origin = item.mapToItem(testCase, 0, 0)
        verify(data.y > origin.y && data.y < origin.y + item.height)
        swipe(450, data.y, 150, data.y)
        compare(swiped.currentPage, 1)
        compare(swiped.contentY, 0)
        swiped.pageDown()
        compare(swiped.currentPage, 2)
        // East from page 2 on the same rows: the exempt item is gone, so
        // the same swipe turns back.
        swipe(150, 150, 450, 150)
        compare(swiped.currentPage, 1)
        if (data.name === "exemptBoardInput") verify(swiped.boardPresses >= 1)
    }

    // «/» join the bar only beyond four pages, as 96 px icon targets
    // outside Previous and Next.
    Component {
        id: jumpPagerComponent
        EinkPagedFlickable { width: 600; height: 400; z: 10; contentHeight: 1200 }
    }

    function test_firstAndLastButtonsOnlyBeyondFourPages() {
        var pager = createTemporaryObject(jumpPagerComponent, testCase)
        verify(pager)
        var first = findChild(pager, "pageFirstButton")
        var last = findChild(pager, "pageLastButton")
        var previous = findChild(pager, "pageUpButton")
        var next = findChild(pager, "pageDownButton")
        pager.contentHeight = pager.pageHeight + pager.pageStep * 3
        compare(pager.pageCount, 4)
        verify(!first.visible && !last.visible)

        pager.contentHeight = pager.pageHeight + pager.pageStep * 3 + 44
        compare(pager.pageCount, 5)
        verify(first.visible && last.visible)
        verify(waitForRendering(last))
        for (var button of [first, last]) {
            compare(button.width, theme.touchTarget)
            compare(button.height, theme.touchTarget)
            verify(button.hasIcon && !button.showsLabel)
        }
        // Order across the bar, all inside it, nothing overlapping.
        var edges = [first, previous, findChild(pager, "pageNumber"), next, last].map(function(item) {
            var at = item.mapToItem(pager, 0, 0)
            return {left: at.x, right: at.x + item.width}
        })
        verify(edges[0].left >= -0.5)
        verify(edges[4].right <= pager.width + 0.5)
        for (var i = 1; i < edges.length; i++) verify(edges[i].left >= edges[i - 1].right - 0.5)
        // The bar compacts as in a dialog: chevrons alone, never "Previo…".
        verify(!previous.showsLabel && !next.showsLabel)
        verify(previous.width >= theme.touchTarget && next.width >= theme.touchTarget)
        verify(!findChild(pager, "pageNumber").truncated)

        // A full-width bar keeps "Previous" and "Next" beside «/».
        var wide = createTemporaryObject(widePager, testCase)
        compare(wide.pageCount, 5)
        verify(findChild(wide, "pageFirstButton").visible && findChild(wide, "pageLastButton").visible)
        verify(findChild(wide, "pageUpButton").showsLabel && findChild(wide, "pageDownButton").showsLabel)
        verify(!findChild(wide, "pageUpButton").contentItem.truncated)

        verify(!first.enabled && last.enabled)
        mouseClick(last, last.width / 2, last.height / 2)
        compare(pager.currentPage, pager.pageCount)
        compare(pager.contentY, pager.maximumContentY)
        verify(first.enabled && !last.enabled)
        mouseClick(first, first.width / 2, first.height / 2)
        compare(pager.currentPage, 1)
        compare(pager.contentY, 0)
    }

    Component {
        id: wideFooterPagerComponent
        EinkPagedFlickable {
            width: 954
            height: 400
            z: 10
            footerActionText: "Back to Home"
            footerActionObjectName: "wideBackButton"
            contentHeight: 3000
        }
    }

    // Beside a footer action the bar keeps the action at least two targets
    // wide: «/» join only where that still fits.
    function test_firstAndLastSitBesideAFooterActionWhereTheyFit() {
        footerPager.contentHeight = 3000
        verify(footerPager.pageCount > 4)
        verify(!findChild(footerPager, "pageFirstButton").visible)
        verify(!findChild(footerPager, "pageLastButton").visible)
        tryVerify(function() {
            var next = findChild(footerPager, "pageDownButton")
            return Math.abs(next.mapToItem(footerPager, next.width, 0).x - footerPager.width) < 0.5
        })
        footerPager.contentHeight = 300

        var wide = createTemporaryObject(wideFooterPagerComponent, testCase)
        verify(wide)
        var back = findChild(wide, "wideBackButton")
        var first = findChild(wide, "pageFirstButton")
        var last = findChild(wide, "pageLastButton")
        verify(wide.pageCount > 4)
        verify(first.visible && last.visible)
        compare(first.width, theme.touchTarget)
        compare(last.width, theme.touchTarget)
        tryVerify(function() {
            return Math.abs(last.mapToItem(wide, last.width, 0).x - wide.width) < 0.5
        })
        verify(back.mapToItem(wide, back.width, 0).x < first.mapToItem(wide, 0, 0).x)
        verify(back.width >= theme.touchTarget * 2 && back.width >= back.naturalWidth)
    }
}

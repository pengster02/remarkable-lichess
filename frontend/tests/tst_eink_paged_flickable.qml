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
}

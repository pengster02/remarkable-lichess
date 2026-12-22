import QtQuick 2.15
import "SwipeGesture.js" as SwipeGesture

// Long pages on e-ink must not kinetic-scroll: every dragged frame damages a
// large region and forces repeated refreshes. This control has no touch
// scrolling at all and only changes contentY once per page action (Prev/Next,
// «/», or a swipe judged on release), asking for a slow Content waveform over
// the viewport.
//
// Pages end on content boundaries, the way KOReader's height-based menus pack
// whole items and leave the last page short. Blocks are the content's
// top-level items (the children of a Column, descending into an oversized
// Column or SectionCard). A page shows only whole blocks: one that the page
// bottom would cut is hidden (the space stays blank) and starts a later page.
// Supplied pageStops are kept as page starts; a gap between them that
// overflows a page breaks at blocks. Content without blocks keeps fixed
// overlapping strides, and a block taller than a page is split the same way.
Item {
    id: pager
    default property alias contentData: contentHost.data
    property alias contentHeight: contentHost.height
    property alias contentY: viewport.contentY
    property bool darkMode: nearestDarkMode(parent)
    property var pageStops: []
    property bool keepRowsTogether: false
    // Split overflowing gaps at content blocks instead of fixed strides.
    property bool autoPageBreaks: true
    // Set by reveal(): a row shown between page starts uses the whole
    // viewport, because hiding a cut block could hide the revealed row.
    property bool freePosition: false
    // With keepRowsTogether, a changed page plan keeps the page number by
    // default. A screen can instead pass a function from the old page top to
    // the content y that must stay in view; the pager shows the page holding it.
    property var replanAnchor: null
    signal pageNavigationRequested()
    // Optional screen action (e.g. "Back to Home") sharing the page bar's
    // row, as KOReader's menu footer puts its return arrow beside the page
    // controls: one footer row instead of a pager row plus a back button.
    // With an action the bar always shows, the action sits at the left, and
    // the page controls compact to chevrons at the right.
    property string footerActionText: ""
    property string footerActionObjectName: "pageFooterAction"
    property bool footerActionEnabled: true
    signal footerActionClicked()
    readonly property bool hasFooterAction: footerActionText.length > 0
    // Raw content height breaks the page-bar visibility loop. Always reserving
    // the bar and deferring the check were the alternatives, but each wastes
    // space or creates a second layout pass. A footer action reserves the bar
    // permanently, so the threshold excludes it without a loop.
    readonly property bool pagingNeeded: contentHost.height >
        pager.height - (hasFooterAction ? theme.touchTarget + theme.spacingXs : 0) + 1
    readonly property bool continuousScrollingEnabled: viewport.interactive
    readonly property real pageHeight: keepRowsTogether ? pageViewport.height : viewport.height
    // What the reader actually sees: a block the page bottom would cut is
    // hidden, so this can be shorter than pageHeight.
    readonly property real visiblePageHeight: keepRowsTogether ? viewport.height : pageClip.height
    readonly property real pageControlsHeight: pageBar.height + theme.spacingXs
    // The bar of page controls under the page. Settings guards it for a
    // moment when it moves under a finger (SettingsScreen.noteRowMoves).
    readonly property Item pageControls: pageBar
    readonly property real pageStep: Math.max(1, (keepRowsTogether ? pageHeight : viewport.height) - theme.spacingSmall)
    // Default mode reads the last page start straight from the plan: going
    // through viewport.contentHeight - height briefly mixed an old content
    // height with a new viewport height while the pager resized, and the
    // clamp below then pulled the reader off their page.
    // Row mode reads the same inputs as viewport.contentHeight, not that
    // property: when the page height changed, it could still hold the old
    // height's value, and a page move clamped against it lost the last page.
    readonly property real maximumContentY: keepRowsTogether
        ? Math.max(0, contentHost.height - pageHeight, pagingNeeded ? requestedLastStop : 0)
        : (pagingNeeded ? lastPageOrigin : Math.max(0, contentHost.height - viewport.height))
    readonly property real scrollProgress: maximumContentY > 0
        ? contentY / maximumContentY
        : 0
    readonly property real positionTolerance: 0.01
    readonly property var requestedPageStops: normalizedPageStops()
    readonly property real requestedLastStop: requestedPageStops[requestedPageStops.length - 1]
    // Content blocks ({top, bottom} in content coordinates) for the default
    // mode; empty when paging is off or keepRowsTogether supplies rows.
    readonly property var pageBlocks: !keepRowsTogether && autoPageBreaks && pagingNeeded
        ? contentBlocks() : []
    // One plan drives direction and numbering. Stride arithmetic misses a
    // partial last page, and section anchors alone can skip long content.
    readonly property var pagePlan: computePagePlan()
    readonly property var effectivePageStops: pagePlan.origins
    // Parallel to effectivePageStops: true where a page starts on a content
    // boundary (a supplied stop or a block), false for a stride or the
    // bottom-aligned clamp of rowPageStops.
    readonly property var pageBoundaries: pagePlan.boundaries
    readonly property real lastPageOrigin: effectivePageStops[effectivePageStops.length - 1]
    readonly property int currentPage: (keepRowsTogether ? pageViewport.rowPageIndex : pageIndexFor(contentY)) + 1
    readonly property int pageCount: effectivePageStops.length

    // The block showPageContaining() last turned to, kept until the reader
    // turns a page or something else moves the view. A page plan that
    // changes while the layout settles (the page bar taking its room as a
    // dialog opens, rows filling in) turns to the page that now holds it;
    // the view would otherwise stay at a former page start, between pages,
    // with the block cut by the bottom edge.
    property var pageTarget: null
    property bool turningToTarget: false

    // With replanAnchor: the page top the reader last chose (a page turn, a
    // reveal, any move outside a new plan). A save notice settles the plan in
    // several passes; anchoring each pass to wherever the one before left the
    // view drifted up a page, and dismissing the notice then missed the page
    // the reader had.
    property real replanOrigin: 0
    property bool replanning: false

    onMaximumContentYChanged: {
        if (!keepRowsTogether && pager.pageTarget !== null) turnToTarget()
        else if (!keepRowsTogether && contentY > maximumContentY) moveTo(maximumContentY)
    }
    onEffectivePageStopsChanged: {
        if (keepRowsTogether && viewport) {
            if (pager.replanAnchor) {
                pager.replanning = true
                moveTo(pager.replanAnchor(pager.replanOrigin))
                pager.replanning = false
            }
            // The new plan's own length: pageCount can still hold the old
            // count here, and a plan that lost the page being shown would
            // index past its end and fall back to the first page.
            else moveTo(effectivePageStops[Math.min(pageViewport.rowPageIndex, effectivePageStops.length - 1)])
        } else if (pager.pageTarget !== null && viewport) {
            turnToTarget()
        }
    }

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    function moveTo(y) {
        if (!pager.turningToTarget) pager.pageTarget = null
        pager.freePosition = false
        if (keepRowsTogether) {
            pageViewport.rowPageIndex = pageIndexFor(y)
            y = effectivePageStops[pageViewport.rowPageIndex]
        }
        viewport.contentY = Math.max(0, Math.min(pager.maximumContentY, y))
    }

    // Page starts at row boundaries. In the default mode the last page is
    // bottom-aligned unless `keepTogether` (default: keepRowsTogether) asks
    // for every page, the last included, to start on a row.
    function rowPageStops(items, keepTogether) {
        var together = keepTogether === undefined ? keepRowsTogether : keepTogether
        var lastOrigin = Math.max(0, pager.contentHeight - pager.pageHeight)
        var stops = []
        var origin = 0
        if (pager.pageHeight < 1) return stops
        // Fixed strides can split a row on both pages, and fixed row counts miss wrapped rows.
        for (var index = 0; index < items.length && origin < lastOrigin; index++) {
            var row = items[index]
            if (!row.visible || row.height <= 0 || row.y + row.height <= origin + pager.pageHeight) continue
            // A bottom-aligned last page can start inside a row. Keeping its start
            // may leave blank space, while overlapping pages can repeat actions.
            var nextOrigin = together ? row.y : Math.min(row.y, lastOrigin)
            if (nextOrigin > origin) {
                origin = nextOrigin
                stops.push(origin)
            }
            // Only an oversized row needs an internal page break. keepRowsTogether
            // splits it at full heights to retain its details without overlapping
            // or truncating them. The default mode leaves it to the page plan,
            // which breaks it between its own rows: a full-height break there
            // would hide the row it cuts and skip that row's content.
            while (keepRowsTogether && together && row.y + row.height > origin + pager.pageHeight + positionTolerance) {
                origin += pager.pageHeight
                stops.push(origin)
            }
        }
        return stops
    }

    function normalizedPageStops() {
        var stops = [0]
        var requested = pager.pageStops || []
        for (var i = 0; i < requested.length; ++i) {
            var candidate = Number(requested[i])
            if (candidate > 0 && candidate < contentHost.height) stops.push(candidate)
        }
        stops.sort(function(a, b) { return a - b })

        var unique = [0]
        for (var j = 1; j < stops.length; ++j) {
            if (stops[j] - unique[unique.length - 1] > pager.positionTolerance)
                unique.push(stops[j])
        }
        return unique
    }

    // A Column stacks its children vertically; Row, Flow, and Grid also have
    // `populate` but lay children out across, so they are not split.
    function isColumnLayout(item) {
        return ("populate" in item) && !("layoutDirection" in item)
    }

    function stackedChildren(item) {
        if (isColumnLayout(item)) return {items: item.children, offset: 0}
        // A card wraps its stacked content in exactly one Column; anything
        // more ambiguous stays a single block.
        var column = null
        for (var i = 0; i < item.children.length; ++i) {
            var child = item.children[i]
            if (!child.visible || !isColumnLayout(child)) continue
            if (column) return null
            column = child
        }
        return column ? {items: column.children, offset: column.y} : null
    }

    // A row marked keepWithNext (a heading) starts the block of the row after
    // it, so no page shows it without the first row it heads.
    function appendBlocks(items, offset, depth, blocks) {
        var heading = null
        for (var i = 0; i < items.length; ++i) {
            var item = items[i]
            if (!item.visible || item.height <= 0) continue
            var top = offset + item.y
            var bottom = top + item.height
            if (item.keepWithNext === true) {
                heading = {top: heading ? heading.top : top, bottom: bottom}
                continue
            }
            if (heading) {
                top = heading.top
                heading = null
            }
            if (item.height > pager.pageHeight + positionTolerance && depth < 6) {
                var inner = stackedChildren(item)
                if (inner) {
                    var parts = []
                    appendBlocks(inner.items, top + inner.offset, depth + 1, parts)
                    if (parts.length > 0) {
                        parts.sort(function(a, b) { return a.top - b.top })
                        // The block's own frame and padding stay with its first
                        // and last parts, so a split card starts at its edge.
                        parts[0].top = Math.min(parts[0].top, top)
                        parts[parts.length - 1].bottom = Math.max(parts[parts.length - 1].bottom, bottom)
                        for (var j = 0; j < parts.length; ++j) blocks.push(parts[j])
                        continue
                    }
                }
            }
            blocks.push({top: top, bottom: bottom})
        }
        if (heading) blocks.push(heading)
    }

    function contentBlocks() {
        var blocks = []
        appendBlocks(contentHost.children, 0, 0, blocks)
        blocks.sort(function(a, b) { return a.top - b.top })
        return blocks
    }

    function legacyPageOrigins() {
        // keepRowsTogether pages come only from the supplied row starts.
        var origins = [0]
        var boundaries = [true]
        var targets = pager.requestedPageStops.slice(1)
        var last = pager.maximumContentY
        if (last > pager.requestedLastStop) targets.push(last)
        var origin = 0
        for (var i = 0; i < targets.length; ++i) {
            var target = targets[i]
            if (target - origin > pager.positionTolerance) {
                origins.push(target)
                boundaries.push(true)
            } else if (origin > 0) {
                origins[origins.length - 1] = target
            }
            origin = target
        }
        return {origins: origins, boundaries: boundaries}
    }

    function computePagePlan() {
        var plan = {origins: [0], boundaries: [true]}
        if (!pager.pagingNeeded || pager.pageHeight < 1) return plan
        if (keepRowsTogether) return legacyPageOrigins()

        var origins = plan.origins
        var boundaries = plan.boundaries
        var tolerance = pager.positionTolerance
        var height = pager.pageHeight
        var step = pager.pageStep
        var end = contentHost.height
        var naturalLast = Math.max(0, end - height)
        var requested = pager.requestedPageStops
        // Preserve section starts when the gap fits. Fixed steps everywhere
        // would move those starts, while jumping straight there can miss rows.
        var maxGap = requested.length > 1 ? height : step
        var blocks = null

        function addOrigin(y, boundary) {
            var last = origins.length - 1
            if (y - origins[last] > tolerance) {
                origins.push(y)
                boundaries.push(boundary)
            } else if (last > 0) {
                origins[last] = y
                boundaries[last] = boundary
            }
        }

        function fillWithBlocks(start, segmentEnd) {
            var origin = start
            var first = 0
            for (var guard = 0; guard < 1000 && segmentEnd - origin > height + tolerance; ++guard) {
                var limit = origin + height
                var next = -1
                var boundary = true
                var contentBefore = false
                while (first < blocks.length && blocks[first].bottom <= origin + tolerance) first++
                for (var b = first; b < blocks.length; ++b) {
                    var block = blocks[b]
                    if (block.top >= segmentEnd - tolerance) break
                    var bottom = Math.min(block.bottom, segmentEnd)
                    if (bottom <= origin + tolerance) continue
                    if (bottom <= limit + tolerance) {
                        contentBefore = true
                        continue
                    }
                    // The first block that does not fit starts the next page,
                    // unless only blank space precedes it: then it is taller
                    // than a page and gets overlapping strides instead. Every
                    // earlier block ended on this page, so when this one starts
                    // below the bottom edge only spacing lies between: the next
                    // page starts at the block, not in that gap, or it would
                    // show the gap alone and split a block that fits a page.
                    if (block.top > origin + tolerance && contentBefore) {
                        next = block.top
                    } else {
                        next = origin + step
                        boundary = false
                    }
                    break
                }
                // Measured blocks already supply internal breaks. A larger gap
                // between their starts is spacing, where a page would be empty.
                if (next < 0) break
                addOrigin(next, boundary)
                origin = next
            }
        }

        function fillWithStrides(start, target) {
            var origin = start
            while (target - origin > maxGap + tolerance) {
                origin += step
                addOrigin(origin, false)
            }
        }

        for (var i = 0; i < requested.length; ++i) {
            var start = requested[i]
            var isLast = i === requested.length - 1
            // A bottom-aligned clamp (rowPageStops' last stop) is a scroll
            // limit, not a boundary: the page above it keeps its full view.
            if (i > 0) addOrigin(start, !(isLast && Math.abs(start - naturalLast) <= tolerance))
            var segmentEnd = isLast ? end : requested[i + 1]
            if (segmentEnd - start <= height + tolerance) continue
            // Read lazily: row-granular stops never need the block list.
            if (blocks === null) blocks = pager.pageBlocks
            if (blocks.length > 0) {
                fillWithBlocks(start, segmentEnd)
            } else if (!isLast) {
                fillWithStrides(start, segmentEnd)
            } else {
                fillWithStrides(start, naturalLast)
                addOrigin(naturalLast, false)
            }
        }
        return plan
    }

    function pageIndexFor(y) {
        var stops = effectivePageStops
        var index = 0
        for (var i = 1; i < stops.length; ++i) {
            if (stops[i] <= y + pager.positionTolerance) index = i
            else break
        }
        return index
    }

    // How much of a page starting at `origin` shows: up to the first block
    // that starts on the page but would be cut by its bottom edge. A block
    // that started above the page (one split by strides) keeps showing, and
    // so does a cut block with only blank space above it on the page: the
    // plan gives that one overlapping strides from this page rather than a
    // later page of its own, so hiding it here would hide its top on every page.
    function visibleHeightAt(origin) {
        var limit = origin + pageHeight
        var blocks = pager.pageBlocks
        var contentBefore = false
        for (var i = 0; i < blocks.length; ++i) {
            var block = blocks[i]
            if (block.bottom <= origin + positionTolerance) continue
            if (block.top <= origin + positionTolerance) {
                contentBefore = true
                continue
            }
            if (block.top >= limit - positionTolerance) break
            if (block.bottom > limit + positionTolerance) return contentBefore ? block.top - origin : pageHeight
            contentBefore = true
        }
        return pageHeight
    }

    // Bottom edge of what page `index` shows, in content coordinates.
    function pageVisibleBottom(index) {
        var stops = effectivePageStops
        var origin = stops[index]
        if (!keepRowsTogether) return origin + visibleHeightAt(origin)
        // keepRowsTogether cuts the viewport at the next row start, so an
        // earlier page never shows a row that begins on a later one.
        return index + 1 < stops.length
            ? Math.min(origin + pageHeight, stops[index + 1])
            : origin + pageHeight
    }

    function pageUp() {
        pager.pageNavigationRequested()
        var index = pageIndexFor(viewport.contentY)
        if (effectivePageStops[index] >= viewport.contentY - pager.positionTolerance) index--
        moveTo(effectivePageStops[Math.max(0, index)])
    }

    function pageDown() {
        pager.pageNavigationRequested()
        var index = pageIndexFor(viewport.contentY)
        moveTo(effectivePageStops[Math.min(effectivePageStops.length - 1, index + 1)])
    }

    function firstPage() {
        pager.pageNavigationRequested()
        moveTo(effectivePageStops[0])
    }

    function lastPage() {
        pager.pageNavigationRequested()
        moveTo(effectivePageStops[effectivePageStops.length - 1])
    }

    function showPageContaining(y, itemHeight) {
        pager.pageTarget = {y: y, height: itemHeight}
        turnToTarget()
    }

    function turnToTarget() {
        // Page origins keep Prev and Next aligned. Scrolling to the row can split adjacent rows, while a fixed row count misses layout changes.
        var y = pager.pageTarget.y
        var itemHeight = pager.pageTarget.height
        var stops = effectivePageStops
        var index = pageIndexFor(y)
        while (index > 0 && y + itemHeight <= pageVisibleBottom(index - 1) + positionTolerance) {
            index--
        }
        pager.turningToTarget = true
        moveTo(stops[index])
        pager.turningToTarget = false
    }

    function shows(y, itemHeight) {
        return y >= viewport.contentY - positionTolerance &&
            y + itemHeight <= viewport.contentY + pager.visiblePageHeight + positionTolerance
    }

    function reveal(y, itemHeight) {
        // No-op when the row is already fully on screen -- avoids a contentY
        // write (and a full Content refresh) on every Prev/Next in review.
        if (y >= viewport.contentY &&
                y + itemHeight <= viewport.contentY + pager.visiblePageHeight) {
            return false
        }
        // Hidden only by the boundary clip: turn to the page that holds it.
        if (!keepRowsTogether && y >= viewport.contentY &&
                y + itemHeight <= viewport.contentY + viewport.height) {
            showPageContaining(y, itemHeight)
            if (shows(y, itemHeight)) return true
        }
        if (y < viewport.contentY)
            moveTo(y)
        else
            moveTo(y + itemHeight - viewport.height)
        pager.freePosition = !keepRowsTogether
        return true
    }

    Theme { id: theme; darkMode: pager.darkMode }

    // --- Swipe to turn pages (KOReader's menus) ---
    // West turns to the next page and east to the previous one, through the
    // bar's own pageDown()/pageUp(): one page jump under the viewport's
    // Content refresh. A swipe is judged once, on release, from where it was
    // pressed and released, as in Oxide's gesture area; nothing follows the
    // finger. It must start theme.swipeEdgeMargin inside the screen's edges
    // (AppLoad and the system own edge swipes), never on a text field or a
    // board (SwipeGesture.ownsItsDrags), and never where something above the
    // pager took the press: Qt Quick shows a press to the handlers of every
    // item under the point, so a pager under a dialog sees the dialog's taps.
    property bool swipeEnabled: true
    // Set on each press: whether it may still turn this pager's page.
    property bool swipeArmed: false

    function swipeMayStartAt(x, y) {
        var root = SwipeGesture.sceneRoot(pager)
        if (SwipeGesture.inEdgeBand(root, x, y, theme.swipeEdgeMargin)) return false
        var target = SwipeGesture.pressTarget(root, x, y, pager)
        if (!target || target.kind === "exempt") return false
        if (target.kind === "stop") return true
        // A row of a pager nested in this one turns that pager's page.
        for (var item = target.item; item; item = item.parent) {
            if (item === pager) return true
            if (typeof item.swipeMayStartAt === "function") return false
        }
        return false
    }

    // Ends a press: turns at most one page, and only for a page swipe.
    function finishSwipe(dx, dy) {
        var armed = pager.swipeArmed
        pager.swipeArmed = false
        if (!armed || !pager.pagingNeeded) return false
        var direction = SwipeGesture.pageSwipeDirection(dx, dy,
            theme.swipeMinDistance, theme.swipeDirectionRatio)
        if (direction < 0 && pager.currentPage < pager.pageCount) pageDown()
        else if (direction > 0 && pager.contentY > pager.positionTolerance) pageUp()
        else return false
        return true
    }

    // Like a Flickable, a pager with pages takes presses on its blank space.
    DragHandler {
        id: pageSwipe
        objectName: "pageSwipeHandler"
        // Nothing follows the finger.
        target: null
        enabled: pager.swipeEnabled && pager.pagingNeeded
        yAxis.enabled: false
        // It takes the press from the row or button under the finger only
        // once the movement already reads as a page swipe, so a shorter or
        // mostly vertical movement stays that control's tap.
        xAxis.enabled: pager.swipeArmed && SwipeGesture.pageSwipeDirection(
            centroid.scenePosition.x - centroid.scenePressPosition.x,
            centroid.scenePosition.y - centroid.scenePressPosition.y,
            theme.swipeMinDistance, theme.swipeDirectionRatio) !== 0
        dragThreshold: theme.swipeMinDistance
        onGrabChanged: (transition, point) => {
            var press = point.scenePressPosition
            if (transition === PointerDevice.GrabPassive) {
                pager.swipeArmed = pager.swipeMayStartAt(press.x, press.y)
            } else if (transition === PointerDevice.UngrabPassive) {
                // The release: the handler watches every press to its end.
                pager.finishSwipe(point.scenePosition.x - press.x, point.scenePosition.y - press.y)
            } else if (transition === PointerDevice.CancelGrabPassive) {
                pager.swipeArmed = false
            }
        }
    }

    Item {
        id: pageViewport
        property int rowPageIndex: 0
        // Clip height in the default mode: on a page start, hide the block
        // that the bottom edge would cut. Between page starts (after reveal()
        // or an explicit moveTo) the whole viewport shows, as before.
        readonly property real boundaryClipHeight: {
            if (pager.keepRowsTogether || pager.freePosition || !pager.pagingNeeded) return height
            var stops = pager.effectivePageStops
            var index = pager.pageIndexFor(viewport.contentY)
            if (Math.abs(viewport.contentY - stops[index]) > pager.positionTolerance) return height
            return Math.max(0, Math.min(height, pager.visibleHeightAt(stops[index])))
        }
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: pageBar.visible ? pageBar.top : parent.bottom
        anchors.bottomMargin: pageBar.visible ? theme.spacingXs : 0

        // Behind the viewport so it never steals taps; still covers the
        // damaged region AppLoad uses for waveform selection.
        EinkRefreshArea {
            anchors.fill: parent
            displayMethod: EinkRefreshArea.Content
        }

        // Clips at a page boundary without resizing the viewport, so the
        // scroll range and page plan never depend on the clip. A clipping
        // parent also stops taps from reaching the hidden rows below it.
        Item {
            id: pageClip
            objectName: "pageClip"
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: pageViewport.boundaryClipHeight
            clip: !pager.keepRowsTogether
            z: 1

            // A plain Item, not a Flickable: the view never scrolls by touch,
            // and Flickable's own bounds fixup clamped contentY against a
            // stale contentHeight while the pager resized (a dismissed error
            // card pulled the reader off their page). It is also lighter.
            Item {
                id: viewport
                objectName: "pagedViewport"
                property real contentY: 0
                onContentYChanged: if (!pager.replanning) pager.replanOrigin = contentY
                readonly property real contentWidth: width
                readonly property real contentHeight: pager.keepRowsTogether
                    ? Math.max(contentHost.height, pager.pagingNeeded
                        ? pager.requestedLastStop + pager.pageHeight : contentHost.height)
                    : (pager.pagingNeeded ? pager.lastPageOrigin + height : contentHost.height)
                readonly property bool interactive: false
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                // Clip the next row at its start. Fixed-height clipping exposes an
                // incomplete action, and hiding delegates would change their layout.
                height: pager.keepRowsTogether
                    ? (pager.currentPage < pager.pageCount
                        ? Math.min(pager.pageHeight, pager.effectivePageStops[pager.currentPage] - pager.contentY)
                        : pager.pageHeight)
                    : pageViewport.height
                clip: pager.keepRowsTogether

                Item {
                    id: contentHost
                    y: -viewport.contentY
                    width: viewport.width
                }
            }
        }
    }

    // KOReader-style footer: a rule closes the page, then quiet chevron
    // controls around the page count. Outlined buttons repeated the weight of
    // the page's own actions, and a bare counter gave no tap affordance.
    Item {
        id: pageBar
        objectName: "pageBar"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: theme.touchTarget
        visible: pager.pagingNeeded || pager.hasFooterAction
        readonly property real spacing: pager.hasFooterAction ? theme.spacingXs : theme.spacingSmall
        // Long lists add « and » for the first and last page, as KOReader's
        // menus do: icon-only touch targets outside Previous and Next, where
        // the bar still leaves the counter, both chevrons and a footer action
        // their minimum widths.
        readonly property real minimumControlsWidth: theme.touchTarget * 2 +
            Math.ceil(pageNumberMetrics.advanceWidth) + spacing * 2
        readonly property real footerActionMinimumWidth: pager.hasFooterAction
            ? theme.touchTarget * 2 + spacing : 0
        readonly property bool showsJumpButtons: pager.pagingNeeded &&
            pager.pageCount >= theme.pagerJumpMinPages &&
            width - footerActionMinimumWidth - minimumControlsWidth >= (theme.touchTarget + spacing) * 2
        readonly property real jumpButtonsWidth: showsJumpButtons ? (theme.touchTarget + spacing) * 2 : 0
        readonly property real availableWidth: Math.max(0, width - spacing * 2 - jumpButtonsWidth)
        readonly property real buttonWidth: pager.hasFooterAction
            ? theme.touchTarget
            : (availableWidth - pageNumber.width) / 2
        // A dialog-width pager leaves each button too narrow for its chevron
        // plus "Previous"; there the chevrons stand alone, as they already
        // do beside a footer action, instead of eliding to "Previo…".
        TextMetrics {
            id: pageLabelMetrics
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            text: "Previous"
        }
        readonly property bool chevronLabelsFit: !pager.hasFooterAction && buttonWidth >=
            pageLabelMetrics.advanceWidth + theme.iconSize + theme.iconLabelGap + theme.spacingSmall * 2
        // What Previous needs for its chevron and label. Beside « and » the
        // counter leaves Previous and Next this much when the bar has it; when
        // it has not, they compact to chevrons as in a dialog.
        readonly property real labelledButtonWidth: Math.ceil(pageLabelMetrics.advanceWidth +
            theme.iconSize + theme.iconLabelGap + theme.spacingSmall * 2)
        // Width of the chevron group in footer-action mode.
        readonly property real controlsWidth: pager.pagingNeeded
            ? buttonWidth * 2 + pageNumber.width + spacing * 2 + jumpButtonsWidth : 0

        // Centered in the gap above the bar, clear of outlined footer actions.
        Rectangle {
            objectName: "pageBarRule"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.top
            anchors.bottomMargin: Math.max(0, (theme.spacingXs - theme.ruleWidth) / 2)
            height: theme.ruleWidth
            color: theme.divider
        }

        // The widest counter this pager can show. The bundled font's digits
        // differ in width ("4" is a pixel wider than "5"), so "4 / 5" would
        // not fit a counter sized by "5 / 5": every digit is measured as the
        // widest one.
        FontMetrics { id: pageDigitMetrics; font: pageNumber.font }
        TextMetrics {
            id: pageNumberMetrics
            // Reading the metrics' font ties this to it, so it is measured
            // again once the font is set.
            readonly property string widestDigit: {
                var metricsFont = pageDigitMetrics.font
                var widest = "0"
                for (var digit = 1; digit < 10; digit++)
                    if (pageDigitMetrics.advanceWidth(String(digit)) > pageDigitMetrics.advanceWidth(widest)) widest = String(digit)
                return widest
            }
            readonly property string widestCount: String(pager.pageCount).replace(/[0-9]/g, widestDigit)
            font: pageNumber.font
            text: widestCount + " / " + widestCount
        }

        Row {
            anchors.fill: parent
            spacing: pageBar.spacing

            AppButton {
                id: footerAction
                objectName: pager.footerActionObjectName
                darkMode: pager.darkMode
                compact: true
                visible: pager.hasFooterAction
                // Room left of the chevron group. A label too wide to leave the
                // spacer below a positive width takes all of it: Row skips a
                // zero-width spacer and its gap, which otherwise stopped the
                // chevrons up to one gap short of the right edge.
                readonly property real roomWidth: Math.max(theme.touchTarget,
                    pageBar.width - pageBar.controlsWidth - pageBar.spacing)
                readonly property real preferredWidth: Math.max(naturalWidth, theme.touchTarget * 2)
                width: visible ? (preferredWidth >= roomWidth - pageBar.spacing
                    ? roomWidth : preferredWidth) : 0
                height: parent.height
                enabled: pager.footerActionEnabled
                text: pager.footerActionText
                onClicked: pager.footerActionClicked()
            }

            Item {
                visible: pager.hasFooterAction
                // Zero-width items are skipped by Row, so no extra gap appears.
                width: visible ? Math.max(0, pageBar.width - footerAction.width - pageBar.spacing -
                    (pager.pagingNeeded ? pageBar.controlsWidth + pageBar.spacing : 0)) : 0
                height: 1
            }

            AppButton {
                objectName: "pageFirstButton"
                darkMode: pager.darkMode
                compact: true
                quiet: true
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                icon.name: "firstPage"
                iconOnly: true
                visible: pageBar.showsJumpButtons
                width: theme.touchTarget
                height: parent.height
                enabled: pager.contentY > pager.positionTolerance
                text: "First page"
                onClicked: pager.firstPage()
            }

            AppButton {
                objectName: "pageUpButton"
                darkMode: pager.darkMode
                compact: true
                quiet: true
                // Chevrons from the icon font, not the device font's ‹ ›:
                // the same crisp glyph everywhere, alone beside an action.
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                icon.name: "back"
                iconOnly: !pageBar.chevronLabelsFit
                visible: pager.pagingNeeded
                width: pageBar.buttonWidth
                height: parent.height
                textAlignment: !pageBar.chevronLabelsFit ? Text.AlignHCenter : Text.AlignLeft
                enabled: pager.contentY > pager.positionTolerance
                text: "Previous"
                onClicked: pager.pageUp()
            }

            Text {
                id: pageNumber
                objectName: "pageNumber"
                visible: pager.pagingNeeded
                // Share one width budget. Fixed minimums can overflow, and equal
                // thirds can clip the counter before the buttons need the space.
                width: pager.hasFooterAction ? Math.ceil(pageNumberMetrics.advanceWidth) : Math.min(Math.max(0, pageBar.availableWidth - theme.touchTarget * 2),
                    Math.max(Math.ceil(pageNumberMetrics.advanceWidth), Math.min(pageBar.availableWidth / 3,
                        pageBar.availableWidth - (pageBar.showsJumpButtons
                            ? pageBar.labelledButtonWidth : theme.touchTarget * 2) * 2)))
                height: parent.height
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                font.bold: true
                color: theme.text
                elide: Text.ElideRight
                text: pager.currentPage + " / " + pager.pageCount
            }

            AppButton {
                objectName: "pageDownButton"
                darkMode: pager.darkMode
                compact: true
                quiet: true
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                icon.name: "forward"
                iconOnly: !pageBar.chevronLabelsFit
                iconAfterLabel: true
                width: pageBar.buttonWidth
                height: parent.height
                visible: pager.pagingNeeded
                textAlignment: !pageBar.chevronLabelsFit ? Text.AlignHCenter : Text.AlignRight
                enabled: pager.currentPage < pager.pageCount
                text: "Next"
                onClicked: pager.pageDown()
            }

            AppButton {
                objectName: "pageLastButton"
                darkMode: pager.darkMode
                compact: true
                quiet: true
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                icon.name: "lastPage"
                iconOnly: true
                visible: pageBar.showsJumpButtons
                width: theme.touchTarget
                height: parent.height
                enabled: pager.currentPage < pager.pageCount
                text: "Last page"
                onClicked: pager.lastPage()
            }
        }
    }
}

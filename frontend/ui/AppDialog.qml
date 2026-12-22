import QtQuick 2.9
import "EinkFlash.js" as EinkFlash

// In-canvas modal (never a Qt Popup: AppLoad's host scaling can place one
// outside the scaled canvas). Anatomy follows Material/Kirigami dialogs --
// fixed title, content, pinned footer actions -- adapted to e-ink:
//  * an opaque scrim instead of a translucent dim (translucency is a flat
//    gray on this panel anyway) hides the busy screen behind the dialog;
//  * a heavy ink frame and a rule under the title separate the parts the way
//    KOReader's dialogs do, without shadows or tints;
//  * the title and footer stay put while long content pages beneath them.
Item {
    id: dialog
    property bool darkMode: false
    property string title: ""
    property bool dismissOnBackground: true
    property int maximumWidth: 840
    property bool denseActions: true
    // Rows always stay whole on a page now; this keeps every page start on
    // a row, the last page included (no bottom-aligned overlap).
    property bool pageByRow: false
    property Component footer: null
    // Optional line under the title (context such as "Rated Rapid 10+5").
    property string subtitle: ""
    // What covers the dialog's area behind the card: "scrim" (default, the
    // opaque scrim token), "page" (an opaque page-colored cover: the screen
    // behind is replaced, as by a full-screen sheet), or "none" (nothing
    // painted, so a docked prompt keeps the board beside it in view). Taps
    // outside the card are caught in every case.
    property string backdrop: "scrim"
    // Where the card sits: Qt.AlignVCenter (default), Qt.AlignTop, or
    // Qt.AlignBottom of its placement area -- the dialog's area minus
    // placementTopMargin/placementBottomMargin. The backdrop still covers the
    // whole dialog, so a card can dock right below a board.
    property int verticalAlignment: Qt.AlignVCenter
    property real placementTopMargin: 0
    property real placementBottomMargin: 0
    // Height this dialog's area needs to show every row on one page (content,
    // title, footer, padding and the area margins). A docked owner can grow its
    // area to this so a short prompt never pages its own action buttons away.
    readonly property real fitHeight: dialogContent.height + panel.chromeHeight +
        theme.pageTopMargin + theme.pageBottomMargin +
        dialog.placementTopMargin + dialog.placementBottomMargin
    readonly property bool atLastPage: dialogFlickable.currentPage === dialogFlickable.pageCount
    default property alias content: dialogContent.data
    signal dismissed()

    function showPageContaining(item) {
        if (!item) return
        dialogContent.forceLayout()
        dialogFlickable.updatePageStops()
        if (item.y >= dialogFlickable.contentY &&
                item.y + item.height <= dialogFlickable.contentY + dialogFlickable.pageHeight +
                    dialogFlickable.positionTolerance) return
        dialogFlickable.showPageContaining(item.y, item.height)
    }

    // --- Refresh discipline (KOReader's flashui) ---
    // Opening or closing a dialog that covers more than a third of the
    // screen asks for one flashing Content refresh over what it covers (the
    // whole area behind a scrim or page cover, only the card when there is
    // no backdrop), so the big change neither ghosts nor leaves the old
    // screen showing through. Smaller docked cards keep the controls' own
    // Fast/UI refreshes; page turns inside stay one Content refresh (the
    // pager's). The flash lives in the dialog's host, created by
    // EinkFlash.js, so a dialog that a Loader destroys still gets its flash.
    // Share of the screen the dialog covers while open.
    readonly property real overlayCoverage: dialog.overlayState.coverage
    readonly property bool flashesOnToggle: dialog.overlayCoverage > theme.overlayFlashCoverage
    // Flashes this dialog has asked for (opens plus closes); for tests.
    property int overlayRefreshCount: 0
    // Last open geometry: kept, because a closing Loader removes the
    // dialog's parent before it hides it.
    property var overlayState: ({shown: false, host: null, rect: null, coverage: 0})

    function overlayHostFor(item) {
        // A positioner would lay a flash area out like content.
        var host = item ? item.parent : null
        while (host && host.parent && ("populate" in host)) host = host.parent
        return host
    }

    function trackOverlayGeometry() {
        var host = overlayHostFor(dialog)
        if (!host) return
        var screen = host
        while (screen.parent) screen = screen.parent
        var cover = dialog.backdrop === "none"
            ? Qt.rect(panel.x, panel.y, panel.width, panel.height)
            : Qt.rect(0, 0, dialog.width, dialog.height)
        var onScreen = dialog.mapToItem(screen, cover.x, cover.y, cover.width, cover.height)
        var screenArea = screen.width * screen.height
        dialog.overlayState = {
            shown: dialog.overlayState.shown,
            host: host,
            rect: dialog.mapToItem(host, cover.x, cover.y, cover.width, cover.height),
            coverage: screenArea > 0 ? onScreen.width * onScreen.height / screenArea : 0
        }
    }

    function syncOverlay(destroying) {
        var shown = !destroying && dialog.visible && dialog.parent !== null &&
            dialog.width > 0 && dialog.height > 0
        if (shown) trackOverlayGeometry()
        var state = dialog.overlayState
        if (shown === state.shown) return
        dialog.overlayState = {shown: shown, host: state.host, rect: state.rect, coverage: state.coverage}
        if (state.coverage > theme.overlayFlashCoverage && state.host) {
            dialog.overlayRefreshCount++
            EinkFlash.flash(state.host, state.rect, theme.overlayFlashMs)
        }
    }

    function retrackOverlay() {
        if (dialog.overlayState.shown && dialog.parent) trackOverlayGeometry()
    }

    Theme { id: theme; darkMode: dialog.darkMode }
    z: 100

    // An answer from Lichess can move a card's rows while the reader's
    // finger is on its way: the opponent's takeback or draw offer puts its
    // answers at the top of Game actions, a list fills in above Close. A tap
    // aimed at Offer takeback then accepted the opponent's takeback, and one
    // aimed at Flip board declined it (round 217). As Settings' rows
    // (SettingsScreen.noteRowMoves), after each layout the rows shown, the
    // page bar and the footer are compared with the last look; rows that
    // moved or are new take no finger or pen press for
    // theme.liveDecisionArmDelay (MovedPressGuard), unless the reader's own
    // tap or page turn made the change, or the card was just made or turned.
    // Each row as last seen: [{item, top, height}], in this dialog's
    // coordinates, with the part of it shown.
    property var shownRows: []
    property real shownWidth: -1
    property var movedRects: []
    readonly property bool moveGuarded: moveGuardTimer.running
    Timer {
        id: moveGuardTimer
        interval: theme.liveDecisionArmDelay
        onTriggered: dialog.movedRects = []
    }

    // Where a row's own controls stand within it: one coming into a row of
    // buttons moves its neighbours sideways while the row keeps its place
    // (round 218: the opponent's rematch put Accept rematch between Review
    // game and New game on the result card).
    function takesTaps(item) {
        if (item.acceptedButtons !== undefined) return item.acceptedButtons !== Qt.NoButton
        if (item.down !== undefined && item.autoRepeat !== undefined) return true
        var data = item.data
        for (var i = 0; data && i < data.length; ++i)
            if (data[i] && data[i].tapCount !== undefined) return true
        return false
    }
    function controlLayout(row) {
        if (dialog.takesTaps(row)) return ""
        var parts = []
        function visit(item, depth) {
            var children = item.children
            for (var i = 0; i < children.length; ++i) {
                var child = children[i]
                if (!child.visible || child.width <= 0 || child.height <= 0) continue
                if (dialog.takesTaps(child)) {
                    var at = child.mapToItem(row, 0, 0)
                    parts.push(Math.round(at.x) + "," + Math.round(at.y) + "," +
                               Math.round(child.width) + "," + Math.round(child.height))
                } else if (depth < 6) {
                    visit(child, depth + 1)
                }
            }
        }
        visit(row, 0)
        return parts.join(";")
    }

    // `atPress`: a press can come before the frame that lays out what last
    // changed, while the column's rows still stand where they were drawn,
    // one stacked on another: the column is laid out first (round 218).
    function noteRowMoves(atPress) {
        if (!dialog.visible || dialog.width <= 0) return
        if (atPress === true) dialogContent.forceLayout()
        var top = dialogFlickable.mapToItem(dialog, 0, 0).y
        var bottom = top + dialogFlickable.visiblePageHeight
        var contentTop = dialogContent.mapToItem(dialog, 0, 0).y
        var rows = []
        var children = dialogContent.children
        for (var c = 0; c < children.length; ++c) {
            var item = children[c]
            if (!item.visible || item.height <= 0) continue
            var y = contentTop + item.y
            var shownTop = Math.max(y, top)
            var shownBottom = Math.min(y + item.height, bottom)
            if (shownBottom - shownTop <= 0.5) continue
            rows.push({item: item, top: y, height: item.height, shownTop: shownTop, shownBottom: shownBottom,
                       controls: dialog.controlLayout(item)})
        }
        // A layout under way stacks rows on one another: wait for the one
        // it settles into.
        for (var k = 1; k < rows.length; ++k)
            if (rows[k].top < rows[k - 1].top + rows[k - 1].height - 0.5) return
        var extras = [dialogFlickable.pageControls, footerArea]
        for (var e = 0; e < extras.length; ++e) {
            var extra = extras[e]
            if (!extra.visible || extra.height <= 0) continue
            var extraTop = extra.mapToItem(dialog, 0, 0).y
            rows.push({item: extra, top: extraTop, height: extra.height,
                       shownTop: extraTop, shownBottom: extraTop + extra.height,
                       controls: dialog.controlLayout(extra)})
        }
        var was = dialog.shownRows
        var turned = Math.abs(dialog.shownWidth - dialog.width) > 0.5
        dialog.shownRows = rows
        dialog.shownWidth = dialog.width
        if (turned || was.length === 0 || dialogMovedPressGuard.ownTap) return
        var moved = []
        for (var i = 0; i < rows.length; ++i) {
            var before = null
            for (var w = 0; w < was.length && !before; ++w)
                if (was[w].item === rows[i].item) before = was[w]
            if (!before || Math.abs(before.top - rows[i].top) > 0.5 ||
                    Math.abs(before.height - rows[i].height) > 0.5 ||
                    before.controls !== rows[i].controls)
                moved.push(rows[i])
        }
        if (moved.length === 0) return
        var rects = moveGuardTimer.running ? dialog.movedRects.slice() : []
        for (var m = 0; m < moved.length; ++m)
            rects.push(Qt.rect(panel.x, moved[m].shownTop, panel.width,
                               moved[m].shownBottom - moved[m].shownTop))
        dialog.movedRects = rects
        moveGuardTimer.restart()
    }
    function scheduleRowMoveCheck() { dialogMovedPressGuard.lookDue = true }

    onVisibleChanged: {
        if (visible) {
            dialogFlickable.moveTo(0)
        } else {
            // Shown again, the card is a new one: its first look only takes
            // note, as for a card just made (round 218).
            dialog.shownRows = []
            dialog.shownWidth = -1
            dialog.movedRects = []
            moveGuardTimer.stop()
        }
        syncOverlay(false)
    }
    onWidthChanged: syncOverlay(false)
    onHeightChanged: syncOverlay(false)
    onXChanged: retrackOverlay()
    onYChanged: retrackOverlay()
    onBackdropChanged: retrackOverlay()
    Component.onCompleted: syncOverlay(false)
    Component.onDestruction: syncOverlay(true)

    Rectangle {
        id: scrim
        objectName: "dialogScrim"
        anchors.fill: parent
        color: dialog.backdrop === "none" ? "transparent"
            : dialog.backdrop === "page" ? theme.background
            : theme.dialogScrim

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (dialog.dismissOnBackground) dialog.dismissed()
            }
        }
    }

    Rectangle {
        id: panel
        objectName: "dialogPanel"
        readonly property real padding: theme.spacingSmall
        readonly property real chromeHeight: (header.visible ? header.height : 0) +
            (footerArea.visible ? footerArea.height : 0) + panel.padding * 2
        readonly property real areaTop: dialog.placementTopMargin
        readonly property real areaHeight: Math.max(0,
            dialog.height - dialog.placementTopMargin - dialog.placementBottomMargin)
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - theme.pageSideMargin * 2, dialog.maximumWidth)
        height: Math.min(
            areaHeight - theme.pageTopMargin - theme.pageBottomMargin,
            dialogContent.height + chromeHeight
        )
        y: dialog.verticalAlignment === Qt.AlignTop
            ? areaTop + theme.pageTopMargin
            : dialog.verticalAlignment === Qt.AlignBottom
            ? areaTop + areaHeight - theme.pageBottomMargin - height
            : areaTop + (areaHeight - height) / 2
        color: theme.background
        border.width: theme.dialogBorderWidth
        border.color: theme.text
        radius: theme.dialogRadius
        // Without a backdrop the card alone is what a flash must cover.
        onYChanged: {
            dialog.retrackOverlay()
            dialog.scheduleRowMoveCheck()
        }
        onHeightChanged: {
            dialog.retrackOverlay()
            dialog.scheduleRowMoveCheck()
        }

        MouseArea {
            anchors.fill: parent
        }

        Column {
            id: header
            objectName: "dialogHeader"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: panel.padding
            spacing: theme.spacingXs
            visible: dialog.title.length > 0 || dialog.subtitle.length > 0
            // Bottom gap matches the title-to-rule gap so the rule sits
            // centered between the title and the first content row.
            height: visible ? implicitHeight + theme.spacingXs : 0

            Text {
                objectName: "dialogTitle"
                width: parent.width
                text: dialog.title
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLarge
                font.bold: true
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignLeft
                color: theme.text
                visible: text.length > 0
            }

            Text {
                objectName: "dialogSubtitle"
                width: parent.width
                text: dialog.subtitle
                textFormat: Text.PlainText
                visible: text.length > 0
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                elide: Text.ElideRight
                color: theme.textMuted
            }

            Rectangle {
                width: parent.width
                height: theme.ruleWidth
                color: theme.divider
            }
        }

        EinkPagedFlickable {
            id: dialogFlickable
            objectName: "dialogPager"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: header.visible ? header.bottom : parent.top
            anchors.bottom: footerArea.visible ? footerArea.top : parent.bottom
            anchors.leftMargin: panel.padding
            anchors.rightMargin: panel.padding
            anchors.topMargin: header.visible ? 0 : panel.padding
            anchors.bottomMargin: footerArea.visible ? 0 : panel.padding
            contentHeight: dialogContent.height
            onPageHeightChanged: updatePageStops()
            onContentYChanged: dialog.scheduleRowMoveCheck()

            function updatePageStops() {
                if (dialog.pageByRow && dialogContent) pageStops = rowPageStops(pageRows(), true)
            }

            // The content's rows, a heading marked keepWithNext joined to the
            // row after it, so no page ends on a heading alone.
            function pageRows() {
                var rows = []
                var children = dialogContent.children
                for (var i = 0; i < children.length; ++i) {
                    var item = children[i]
                    if (!item.visible || item.height <= 0) continue
                    var last = rows.length > 0 ? rows[rows.length - 1] : null
                    var row = {visible: true, y: item.y, height: item.height, keepWithNext: item.keepWithNext === true}
                    if (last && last.keepWithNext) {
                        row.y = last.y
                        row.height = item.y + item.height - last.y
                        rows[rows.length - 1] = row
                    } else {
                        rows.push(row)
                    }
                }
                return rows
            }

            Column {
                id: dialogContent
                width: dialogFlickable.width
                spacing: theme.spacingXs
                onPositioningComplete: {
                    dialogFlickable.updatePageStops()
                    dialog.scheduleRowMoveCheck()
                }
            }
        }

        Item {
            id: footerArea
            objectName: "dialogFooter"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: panel.padding
            visible: footerLoader.active
            height: visible ? footerLoader.height + theme.spacingXs : 0

            Loader {
                id: footerLoader
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                active: dialog.footer !== null
                sourceComponent: dialog.footer
            }
        }
    }

    // Over the card and its backdrop.
    MovedPressGuard {
        id: dialogMovedPressGuard
        objectName: "dialogMovedPressGuard"
        anchors.fill: parent
        tracksOwnTaps: true
        looksEveryFrame: true
        guarded: dialog.moveGuarded
        rects: dialog.movedRects
        onPressStarting: dialog.noteRowMoves(true)
        onLookAfterLayout: dialog.noteRowMoves(false)
    }
}

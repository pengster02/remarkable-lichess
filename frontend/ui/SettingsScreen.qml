import QtQuick 2.5

Rectangle {
    id: settingsScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: settingsScreen.darkMode }
    property var backendSender
    property var navigateTo
    property bool darkMode: false
    property var toggleDarkMode: function() {}
    // Pushed once by main.qml on load, like darkMode; it cannot change while
    // this screen is showing because signing out navigates away.
    property string username: ""
    // Pushed down from main.qml's root state (same pattern as darkMode) rather
    // than fetched fresh here. The root owns saves across navigation.
    // "never", "premove" or "always" (see settings.rs AutoQueen).
    property string autoQueen: "premove"
    property var setAutoQueen: function() {}
    // lila's autoQueen choices, named as Lichess names them.
    readonly property var autoQueenOptions: [
        {id: "never", label: "Never", detail: "Every promotion asks for its piece"},
        {id: "premove", label: "When premoving", detail: "A premove becomes a queen; a move on your turn asks"},
        {id: "always", label: "Always", detail: "Every promotion becomes a queen"}
    ]
    property bool showAutoQueenChoice: false
    // "never", "correspondence", "correspondence_unlimited" or "always" (see
    // settings.rs ConfirmMoves).
    property string confirmMoves: "correspondence"
    property var setConfirmMoves: function() {}
    // lila's submitMove choices, as Lichess's mobile app names them.
    readonly property var confirmMovesOptions: [
        {id: "never", label: "Never", detail: "Every move is sent as you play it"},
        {id: "correspondence", label: "Correspondence only", detail: "Games with days per move"},
        {id: "correspondence_unlimited", label: "Correspondence and unlimited",
            detail: "Games with days per move or no clock"},
        {id: "always", label: "Always", detail: "Every game but bullet"}
    ]
    property bool showConfirmMovesChoice: false
    property bool minimalHighlights: false
    property var setMinimalHighlights: function() {}
    property bool premovesEnabled: false
    property var setPremovesEnabled: function() {}
    property bool liveClockEnabled: true
    property var setLiveClockEnabled: function() {}
    property string boardTheme: "brown"
    property var setBoardTheme: function() {}
    property string pieceSet: "cburnett"
    property var setPieceSet: function() {}
    property bool showCoordinates: true
    property var setShowCoordinates: function() {}
    property bool showCapturedPieces: true
    property var setShowCapturedPieces: function() {}
    property bool highlightLastMove: true
    property var setHighlightLastMove: function() {}
    property bool confirmResign: false
    property var setConfirmResign: function() {}
    // Signing out clears the saved token and revokes it at Lichess (see
    // backend_app.rs's handle_log_out). Signing in again costs a QR round
    // trip, so it goes through the shared ConfirmAction: one tap arms it, a
    // second sends LogOut, and Cancel disarms. main.qml leaves this screen on
    // SignedOut; only a failure to clear the tablet comes back here.
    readonly property bool logOutArmed: logOutAction.armed
    property bool logOutPending: false
    property string logOutError: ""
    // The backend package version, asked for once the sender is connected.
    property string appVersion: ""
    readonly property string sourceLink: "github.com/pengster02/remarkable-lichess"
    // About rows: a name and a value on one line, or a name over a detail line
    // when the value is too long to share it. Unknown values drop their row.
    readonly property var aboutFacts: {
        var facts = []
        if (settingsScreen.username.length > 0)
            facts.push({id: "account", label: "Lichess account", value: settingsScreen.username, detail: ""})
        if (settingsScreen.appVersion.length > 0)
            facts.push({id: "version", label: "App version", value: settingsScreen.appVersion, detail: ""})
        facts.push({id: "source", label: "Source code", value: "", detail: settingsScreen.sourceLink})
        return facts
    }
    property string saveError: ""
    property var dismissSaveError: function() { settingsScreen.saveError = "" }
    // The row or tile the user changed last. A failed save restores the saved
    // value, so the notice brings this control back into view to show it.
    property var lastChangedControl: null
    // Queued reveals return once the screen is let go (SeekScreen.discarded).
    property bool discarded: false
    Component.onDestruction: discarded = true
    // Compact 96 px buttons for every AppButton on this screen, including the
    // shared ConfirmAction's, which defaults to the 144 px page action size.
    readonly property bool denseActions: true

    // Set while the page plan must keep the control a failed save put back in
    // view, from that save's reveal until the reader moves, Sign out is
    // revealed, or the notice goes. A flag, not the page top the reveal chose:
    // a reveal that found the control already shown left that top short of
    // where the pager last anchored, and the plan a screen turn brought then
    // missed the control (round 210).
    property bool keepChangedControlInView: false
    // Each refused save, counted by main.qml: a second refusal in the same
    // words leaves saveError as it was, and its switch still needs showing.
    property int saveRefusals: 0
    onSaveRefusalsChanged: if (settingsScreen.saveError.length > 0) Qt.callLater(settingsScreen.revealLastChange)
    // True while showControl moves the view, which is no move of the reader's.
    property bool revealing: false
    // Sign out has more to say than its name: armed, busy or failed.
    readonly property bool signOutSpeaks: logOutAction.armed || settingsScreen.logOutPending ||
                                          settingsScreen.logOutError.length > 0
    // Set while the page plan must keep Sign out in view, from revealAccount
    // until the reader turns a page, a failed save reveals its switch, or
    // Sign out says nothing more than its name. A flag, not a page top: the
    // reason is laid out after the reveal, so the page that shows Sign out is
    // known only once the plan settles, and a page top kept from the reveal
    // matched the page before it once the reader paged back (round 209).
    property bool keepSignOutInView: false
    onSignOutSpeaksChanged: {
        if (settingsScreen.signOutSpeaks || !settingsScreen.keepSignOutInView) return
        settingsScreen.keepSignOutInView = false
        settingsScreen.anchoredControl = signOutRow
    }

    // The reader moved (a page turn, a swipe): no earlier reveal holds the
    // plan to its control any more.
    function readerMoved() {
        settingsScreen.keepSignOutInView = false
        settingsScreen.keepChangedControlInView = false
        settingsScreen.anchoredControl = null
        // They see the new page whole: nothing on it moved under them.
        settingsScreen.readerTurned = true
        moveGuardTimer.stop()
        settingsScreen.movedRects = []
    }

    // A refused save turns the page to the switch it put back, and its
    // notice, and later Dismiss, plan the pages anew: rows move on screen
    // while the panel may still show the page before, so a second tap aimed
    // at one switch toggled the one moved into its place (round 215). After
    // each layout or move of the view, rows that moved on screen without the
    // reader turning a page are guarded for theme.liveDecisionArmDelay, with
    // rows new to the screen (the notice among them) and the page bar when
    // it moves (round 216). MovedPressGuard voids a finger's or the pen's
    // press there, and has this look run first, as Home's cards do
    // (HomeScreen).
    // Each row as last seen: [{item, top, height}], in this screen's
    // coordinates, wholly inside the page shown.
    property var shownRows: []
    property var movedRects: []
    property bool readerTurned: false
    readonly property bool moveGuarded: moveGuardTimer.running
    Timer {
        id: moveGuardTimer
        interval: theme.liveDecisionArmDelay
        onTriggered: settingsScreen.movedRects = []
    }

    function noteRowMoves() {
        if (settingsScreen.discarded) return
        // What the page shows: it is cut at the next page's start, above
        // the page height, and a new plan moving that cut let rows in
        // unguarded while they counted as already shown (round 216).
        var top = settingsPager.mapToItem(settingsScreen, 0, 0).y
        var bottom = top + settingsPager.visiblePageHeight
        var rows = []
        var groups = settingsScreen.pageGroups()
        for (var g = 0; g < groups.length; ++g) {
            for (var r = 0; r < groups[g].rows.length; ++r) {
                var row = groups[g].rows[r]
                var y = settingsColumn.mapToItem(settingsScreen, 0, row.y).y
                if (y < top - 0.5 || y + row.height > bottom + 0.5) continue
                rows.push({item: row.item, top: y, height: row.height})
            }
        }
        // A layout under way (the screen just made) stacks rows on one
        // another: wait for the one it settles into.
        for (var k = 1; k < rows.length; ++k)
            if (rows[k].top < rows[k - 1].top + rows[k - 1].height - 0.5) return
        if (saveErrorCard.visible)
            rows.push({item: saveErrorCard, top: saveErrorCard.y, height: saveErrorCard.height})
        // The page bar sits under the page, so the notice coming or going
        // moves it too: up onto the bottom row a finger was aimed at, or down
        // onto Dismiss (round 216).
        var bar = settingsPager.pageControls
        if (bar.visible)
            rows.push({item: bar, top: bar.mapToItem(settingsScreen, 0, 0).y, height: bar.height})
        var was = settingsScreen.shownRows
        var turned = settingsScreen.readerTurned
        settingsScreen.shownRows = rows
        settingsScreen.readerTurned = false
        if (turned || was.length === 0) return
        var moved = []
        var fresh = []
        for (var i = 0; i < rows.length; ++i) {
            var before = null
            for (var w = 0; w < was.length && !before; ++w)
                if (was[w].item === rows[i].item) before = was[w]
            if (!before) fresh.push(rows[i])
            else if (Math.abs(before.top - rows[i].top) > 0.5 || Math.abs(before.height - rows[i].height) > 0.5)
                moved.push(rows[i])
        }
        // Every row new to the screen, not only beside one that moved: a
        // second refusal turned to a page sharing no row with the one before,
        // and a new plan let rows in below the page's old foot, where nothing
        // had moved (round 216).
        moved = moved.concat(fresh)
        if (moved.length === 0) return
        var rects = moveGuardTimer.running ? settingsScreen.movedRects.slice() : []
        for (var m = 0; m < moved.length; ++m)
            rects.push(Qt.rect(0, moved[m].top, settingsScreen.width, moved[m].height))
        settingsScreen.movedRects = rects
        moveGuardTimer.restart()
    }
    function scheduleRowMoveCheck() { settingsMovedPressGuard.lookDue = true }

    // Where the reader's page starts: the page row there and how far into
    // it, with its section as a fallback; null before the view first moves.
    // Kept from each move of the view outside a new plan (a page turn, a
    // swipe, a reveal that moved it), never from where a plan or a hold left
    // the view: those land on a page stop at or above the place, and a later
    // plan anchored there lost the reader's row (round 212). A page top in
    // pixels named another section once a screen turn reflowed the column
    // (round 211); a section offset fell inside Appearance's board, whose
    // size follows the canvas (round 212).
    property var pageAnchor: null
    // The control the reader last touched (a switch, a tile, Sign out or its
    // Cancel) or a reveal last brought into view, until the reader moves.
    // The next plan (a screen turn, the notice going) keeps it in view, not
    // the row at the top of the page: when a hold ends (Dismiss, a later save
    // that succeeds, Cancel) the reader is still looking at it (round 212),
    // and a piece set picked after paging, saved, cleared the notice and went
    // to the next page under the reader's finger (round 213). The holds above
    // still win while they stand: an armed Sign out stays in view whatever
    // the reader changes beside it.
    property var anchoredControl: null

    function anchorAt(top) {
        var groups = settingsScreen.pageGroups()
        var tolerance = settingsPager.positionTolerance
        for (var g = 0; g < groups.length; ++g) {
            var group = groups[g]
            if (group.y + group.height <= top + tolerance) continue
            var rows = group.rows
            for (var r = 0; r < rows.length; ++r) {
                if (rows[r].y + rows[r].height > top + tolerance)
                    return {row: rows[r].item, offset: Math.max(0, top - rows[r].y),
                            group: group.item, groupOffset: Math.max(0, top - group.y)}
            }
            return {row: null, offset: 0, group: group.item, groupOffset: Math.max(0, top - group.y)}
        }
        return null
    }

    // The anchor's page top in the current layout, or fallback without one.
    function anchoredTop(fallback) {
        var anchor = settingsScreen.pageAnchor
        if (!anchor) return fallback
        var groups = settingsScreen.pageGroups()
        var inGroup = -1
        for (var g = 0; g < groups.length; ++g) {
            var rows = groups[g].rows
            for (var r = 0; anchor.row && r < rows.length; ++r) {
                if (rows[r].item === anchor.row)
                    return rows[r].y + Math.min(anchor.offset, Math.max(0, rows[r].height - 1))
            }
            if (groups[g].item === anchor.group)
                inGroup = groups[g].y + Math.min(anchor.groupOffset, Math.max(0, groups[g].height - 1))
        }
        return inGroup >= 0 ? inGroup : fallback
    }

    onSaveErrorChanged: {
        if (settingsScreen.saveError.length > 0) {
            Qt.callLater(settingsScreen.revealLastChange)
        } else if (settingsScreen.keepChangedControlInView) {
            settingsScreen.keepChangedControlInView = false
            if (settingsScreen.lastChangedControl)
                settingsScreen.anchoredControl = settingsScreen.lastChangedControl
        }
    }

    // Not Component.onCompleted: main.qml assigns the sender after loading.
    onBackendSenderChanged: if (settingsScreen.backendSender) settingsScreen.backendSender({type: "RequestAppInfo"})

    function change(control, apply, value) {
        settingsScreen.lastChangedControl = control
        settingsScreen.anchoredControl = control
        apply(value)
    }

    // The backend passes the system's own words on after its prefix, such as
    // "No space left on device (os error 28)". Those read as plain copy.
    function plainSaveError(message) {
        var reason = message.replace(/^failed to save settings: /, "")
        var code = /\(os error (\d+)\)\s*$/.exec(reason)
        if (!code) {
            // A failed random name for the new file, or a short write.
            if (/^OS Error: \d+$/.test(reason) || reason === "failed to write whole buffer")
                return "The change could not be saved on the tablet."
            return reason
        }
        switch (Number(code[1])) {
        case 28:
        case 122:
            return "The tablet's storage is full."
        case 1:
        case 13:
        case 30:
            return "The tablet would not let the app save its settings."
        default:
            return "The change could not be saved on the tablet."
        }
    }

    function choiceLabel(options, choice) {
        for (var i = 0; i < options.length; ++i) {
            if (options[i].id === choice) return options[i].label
        }
        return ""
    }

    function confirmMovesLabel(choice) {
        return settingsScreen.choiceLabel(settingsScreen.confirmMovesOptions, choice)
    }

    function chooseConfirmMoves(choice) {
        settingsScreen.showConfirmMovesChoice = false
        if (choice !== settingsScreen.confirmMoves)
            settingsScreen.change(confirmMovesSetting, settingsScreen.setConfirmMoves, choice)
    }

    function chooseAutoQueen(choice) {
        settingsScreen.showAutoQueenChoice = false
        if (choice !== settingsScreen.autoQueen)
            settingsScreen.change(autoQueenSetting, settingsScreen.setAutoQueen, choice)
    }

    function contentYOf(item) {
        return item.mapToItem(settingsColumn, 0, 0).y
    }

    // Pages never cut a control, so the page that starts at or above it shows
    // it whole. EinkPagedFlickable.showPageContaining() can pick an earlier
    // page whose viewport is clipped before the control in keepRowsTogether mode.
    function showControl(control) {
        if (!control || !control.visible) return
        var y = settingsScreen.contentYOf(control)
        var stops = settingsPager.effectivePageStops
        for (var i = stops.length - 1; i >= 0; --i) {
            if (stops[i] <= y + settingsPager.positionTolerance) {
                settingsScreen.revealing = true
                settingsPager.moveTo(stops[i])
                settingsScreen.revealing = false
                return
            }
        }
    }

    function revealLastChange() {
        if (settingsScreen.discarded) return
        settingsScreen.showControl(settingsScreen.lastChangedControl)
        if (settingsScreen.saveError.length === 0 || !settingsScreen.lastChangedControl) return
        settingsScreen.anchoredControl = settingsScreen.lastChangedControl
        // The latest reveal wins: the switch put back, not Sign out.
        settingsScreen.keepChangedControlInView = true
        settingsScreen.keepSignOutInView = false
    }

    // The new plan's page that shows the control whole, or -1.
    function stopShowing(control) {
        if (!control || !control.visible) return -1
        var y = settingsScreen.contentYOf(control)
        var stops = settingsPager.effectivePageStops
        for (var i = stops.length - 1; i >= 0; --i) {
            if (stops[i] <= y + settingsPager.positionTolerance) return stops[i]
        }
        return -1
    }

    // Shows Sign out with what it says (armed, busy or failed). Where About
    // and Sign out share a page that page is the account group's; where the
    // group pages between them (a failed sign-out's reason and note, or a
    // save notice, on the Paper Pro Move held sideways), the group's top page
    // showed About alone and left the button and its lines on the next one.
    function revealAccount() {
        if (settingsScreen.discarded) return
        settingsScreen.showControl(signOutRow)
        // Queued from a tap on Sign out or Cancel, or from a failed sign-out:
        // Cancel after a refused switch had been dismissed left that switch
        // as the control kept in view, and a turn lost Sign out (round 213).
        settingsScreen.anchoredControl = signOutRow
        if (!settingsScreen.signOutSpeaks) return
        // The latest reveal wins: Sign out, not a switch restored earlier.
        settingsScreen.keepSignOutInView = true
        settingsScreen.keepChangedControlInView = false
    }

    // Page rows in settingsColumn coordinates. Offsets are summed from y
    // reads rather than mapToItem so the pageStops binding tracks every move.
    // A child that reports expandPageRows and is taller than a page
    // contributes its own children, so a stacked picker that cannot fit
    // breaks between options; one that fits a page stays whole, its choices
    // shown together. A keepWithNext caption joins the row after it instead
    // of ending a page alone.
    function leafRows(items, offset, rows) {
        for (var i = 0; i < items.length; ++i) {
            var item = items[i]
            if (!item.visible || item.height <= 0 || item.width <= 0) continue
            var top = offset + item.y
            if (item.expandPageRows === true && item.height > settingsPager.pageHeight + 0.5) {
                settingsScreen.leafRows(item.children, top, rows)
                continue
            }
            var pending = rows.length > 0 && rows[rows.length - 1].keepWithNext
            if (pending) {
                var caption = rows.pop()
                rows.push({item: caption.item, y: caption.y, height: top + item.height - caption.y,
                           keepWithNext: item.keepWithNext === true})
            } else {
                rows.push({item: item, y: top, height: item.height, keepWithNext: item.keepWithNext === true})
            }
        }
        return rows
    }

    function pageGroups() {
        var groups = []
        var children = settingsColumn.children
        for (var i = 0; i < children.length; ++i) {
            var item = children[i]
            if (!item.visible || item.height <= 0) continue
            // A card pages by its content rows; a plain group by its children.
            var rows = item.content !== undefined
                ? settingsScreen.leafRows(item.content, item.y + item.contentTop, [])
                : settingsScreen.leafRows(item.children, item.y, [])
            if (rows.length === 0) rows.push({item: item, y: item.y, height: item.height})
            // The first row carries the card top and title, the last its padding.
            rows[0].height += rows[0].y - item.y
            rows[0].y = item.y
            var last = rows[rows.length - 1]
            last.height = item.y + item.height - last.y
            // Reserve the Cancel row an armed sign-out adds, so arming it never
            // pushes the account group onto a different page.
            if (item === accountGroup && !logOutAction.armed) last.height += theme.touchTarget + theme.spacingXs
            groups.push({item: item, y: item.y, height: last.y + last.height - item.y, rows: rows})
        }
        return groups
    }

    // A section starts a new page when it does not fit below the previous one,
    // so no card is cut at the page edge or repeated on the next page. Only a
    // section taller than a page breaks inside, and then between its rows.
    // The section after a broken one opens a page of its own: a save notice
    // shortens every page and can break the page-filling Appearance card, and
    // its last row must not slide in above the section the reader is on.
    // A break never advances more than one page height; when the spacing above
    // a section crosses the page edge, the next page begins inside that gap.
    function settingsPageStops() {
        var limit = settingsPager.pageHeight
        if (limit < theme.touchTarget) return []
        var tolerance = 0.5
        var stops = []
        var pageTop = 0
        var brokeAbove = false
        var groups = settingsScreen.pageGroups()
        for (var g = 0; g < groups.length; ++g) {
            var group = groups[g]
            if (!brokeAbove && group.y + group.height <= pageTop + limit + tolerance) continue
            if (group.y > pageTop + tolerance) {
                pageTop = Math.min(group.y, pageTop + limit)
                stops.push(pageTop)
            }
            var pagesBefore = stops.length
            for (var r = 0; r < group.rows.length; ++r) {
                var row = group.rows[r]
                if (row.y + row.height <= pageTop + limit + tolerance) continue
                if (row.y > pageTop + tolerance) {
                    pageTop = Math.min(row.y, pageTop + limit)
                    stops.push(pageTop)
                }
                while (row.y + row.height > pageTop + limit + tolerance) {
                    pageTop += limit
                    stops.push(pageTop)
                }
            }
            brokeAbove = stops.length > pagesBefore
        }
        return stops
    }

    // A new page plan keeps the reader on the row that was at the top of
    // their page, not on the same page number: a save notice can add a page
    // for the Appearance card's last row, which renumbers every page after it.
    // A page that began inside the gap above a section anchors to that section.
    // While a failed save's notice stands and the reader has not moved since
    // it revealed the restored control (keepChangedControlInView), every plan
    // keeps that control in view: the notice shortens every page, and keeping the row
    // at the top (Board display, on the 954 px canvas) pushed Premoves, the
    // switch just put back, onto the next page.
    function replanAnchor(oldTop) {
        if (settingsScreen.saveError.length > 0 && settingsScreen.keepChangedControlInView) {
            var shown = settingsScreen.stopShowing(settingsScreen.lastChangedControl)
            if (shown >= 0) return shown
        }
        // A failed sign-out's reason is laid out after the reveal: the plan it
        // brings can split the account group, and keeping About at the top
        // left Sign out, the reason and the note on the next page.
        if (settingsScreen.keepSignOutInView && settingsScreen.signOutSpeaks) {
            var signOutTop = settingsScreen.stopShowing(signOutRow)
            if (signOutTop >= 0) return signOutTop
        }
        var kept = settingsScreen.stopShowing(settingsScreen.anchoredControl)
        if (kept >= 0) return kept
        var top = settingsScreen.anchoredTop(oldTop)
        var groups = settingsScreen.pageGroups()
        for (var g = 0; g < groups.length; ++g) {
            var rows = groups[g].rows
            for (var r = 0; r < rows.length; ++r) {
                if (rows[r].y + rows[r].height > top + settingsPager.positionTolerance)
                    return Math.max(rows[r].y, top)
            }
        }
        return top
    }

    // The Settings preview is the live board at its real size. It spans the
    // Appearance card inside its border, and the card spans the page between
    // the live board's side margins, so on the Paper Pro Move both boards are
    // 880 px with 110 px squares, and their in-square coordinates follow
    // BoardSquare's 0.28 rule (31 px), not its 22 px floor.
    // On a canvas so large that a card-wide board would push the pickers off
    // page one (the Paper Pro), the board stops at the room page one leaves:
    // every choice then shares a page with the board that shows it. That room
    // includes the gap after the card, so page two still opens on the next
    // section rather than inside the gap. The board never shrinks below
    // Theme.settingsPreviewMinSquare for this: where both do not fit, the
    // card pages between its rows instead. The page height leaves out the
    // save notice, so a failed save never resizes the board.
    readonly property int previewSize: {
        var card = appearanceSection
        var inside = card.width - card.border.width * 2
        var page = settingsScreen.height - theme.pageTopMargin - theme.pageBottomMargin -
            settingsPager.pageControlsHeight
        // Four rows (dark mode, board, palettes, pieces), three gaps between them.
        var room = page - card.contentTop - card.verticalPadding - card.contentSpacing * 3 -
            darkModeSetting.height - boardThemeControl.height - pieceSetControl.height -
            settingsColumn.spacing
        var size = Math.min(inside, Math.max(room, theme.settingsPreviewMinSquare * 8))
        // Whole-pixel squares, as on the live board.
        return Math.max(0, Math.floor(size / 8) * 8)
    }

    // The widest of a picker's verticalMinWidth values (0 until its tiles exist).
    function verticalMinWidth(tiles) {
        var widest = 0
        for (var i = 0; i < tiles.count; ++i) {
            var tile = tiles.itemAt(i)
            if (tile) widest = Math.max(widest, tile.verticalMinWidth)
        }
        return widest
    }

    // A picker's tiles share one row when each still shows its label whole,
    // else split into equal rows (four as two by two), and at worst stack as
    // a list with each sample beside its label.
    function choiceColumns(width, spacing, count, minWidth) {
        for (var columns = count; columns > 1; --columns) {
            if (count % columns !== 0) continue
            if ((width - spacing * (columns - 1)) / columns >= minWidth) return columns
        }
        return 1
    }

    BoardStyle {
        id: appearanceStyle
        darkMode: settingsScreen.darkMode
        boardTheme: settingsScreen.boardTheme
        pieceSet: settingsScreen.pieceSet
    }

    // Top bar (main.qml): title and Back.
    readonly property string navigationTitle: "Settings"
    // The account is already gone while it signs out: Home would sit
    // loading under the old name until sign-in opens.
    readonly property string navigationBackLabel: logOutPending ? "" : "Home"
    // Holds the player like a live board does, so the top bar's draft
    // Reopen does not open History under the account being signed out.
    readonly property bool canNavigateHome: !logOutPending

    function navigateBack() {
        settingsScreen.navigateTo("HomeScreen.qml")
    }

    // Pinned to the bottom so it is visible from every page. Inline errors would
    // move page origins, while a modal would block the next edit.
    SectionCard {
        id: saveErrorCard
        objectName: "settingsSaveErrorCard"
        onVisibleChanged: settingsScreen.scheduleRowMoveCheck()
        onHeightChanged: settingsScreen.scheduleRowMoveCheck()
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: theme.pageSideMargin
        anchors.bottomMargin: theme.pageBottomMargin
        darkMode: settingsScreen.darkMode
        compact: true
        title: "Settings not saved"
        border.width: 2
        border.color: theme.text
        visible: settingsScreen.saveError.length > 0

        Row {
            width: parent.width
            height: Math.max(saveErrorCopy.height, dismissSaveError.height)
            spacing: theme.spacingSmall

            Column {
                id: saveErrorCopy
                width: parent.width - dismissSaveError.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Text {
                    id: saveErrorMessage
                    objectName: "settingsSaveErrorMessage"
                    width: parent.width
                    text: settingsScreen.plainSaveError(settingsScreen.saveError)
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    color: theme.errorText
                }

                Text {
                    objectName: "settingsSaveErrorDetail"
                    width: parent.width
                    text: "Your last saved settings are still in use."
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                    color: theme.textMuted
                }
            }

            AppButton {
                id: dismissSaveError
                objectName: "dismissSettingsSaveErrorButton"
                width: Math.max(theme.touchTarget, naturalWidth)
                anchors.verticalCenter: parent.verticalCenter
                compact: true
                text: "Dismiss"
                onClicked: settingsScreen.dismissSaveError()
            }
        }
    }

    EinkPagedFlickable {
        id: settingsPager
        objectName: "settingsFlickable"
        // Top-anchored like every other screen, wrapped in a pager because the
        // sections do not fit on one page.
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: saveErrorCard.visible ? saveErrorCard.top : parent.bottom
        anchors.margins: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        anchors.bottomMargin: saveErrorCard.visible ? theme.spacingSmall : theme.pageBottomMargin
        contentHeight: settingsColumn.height
        // Each page ends where the next section starts (see settingsPageStops);
        // the viewport clips there instead of showing half a card.
        keepRowsTogether: true
        pageStops: settingsScreen.settingsPageStops()
        // The plan follows every row's move and size: so does the look at
        // what moved on screen.
        onPageStopsChanged: settingsScreen.scheduleRowMoveCheck()
        onPageHeightChanged: settingsScreen.scheduleRowMoveCheck()
        replanAnchor: settingsScreen.replanAnchor
        // The view moves only by a page turn, a reveal of this screen's or a
        // new plan (replanning). Not replanOrigin: a held plan leaves it at
        // the reveal's page, and a page turn back onto that page left it
        // unchanged, so the hold outlived the turn (round 211).
        onContentYChanged: {
            settingsScreen.scheduleRowMoveCheck()
            if (settingsPager.replanning) return
            settingsScreen.pageAnchor = settingsScreen.anchorAt(settingsPager.contentY)
            if (!settingsScreen.revealing) settingsScreen.readerMoved()
        }

        Column {
            id: settingsColumn
            objectName: "settingsColumn"
            width: parent.width
            spacing: theme.spacingSmall

            SectionCard {
                id: appearanceSection
                objectName: "appearanceSection"
                darkMode: settingsScreen.darkMode
                compact: true
                title: "Appearance"
                width: parent.width

                SettingsToggle {
                    id: darkModeSetting
                    objectName: "darkModeSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    label: "Dark mode"
                    description: "Light text on a dark page"
                    value: settingsScreen.darkMode
                    onToggled: settingsScreen.change(darkModeSetting, settingsScreen.toggleDarkMode)
                }

                // The live board at its real size (see previewSize). It runs
                // past the card's side padding to the card's border; the card
                // spans the page between the live board's own side margins.
                BoardPreview {
                    objectName: "appearanceBoardPreview"
                    x: Math.round((parent.width - width) / 2)
                    width: settingsScreen.previewSize
                    height: width
                    darkMode: settingsScreen.darkMode
                    boardTheme: settingsScreen.boardTheme
                    pieceSet: settingsScreen.pieceSet
                    showCoordinates: settingsScreen.showCoordinates
                    highlightLastMove: settingsScreen.highlightLastMove
                    minimalHighlights: settingsScreen.minimalHighlights
                }

                // The palettes sit in one row of tiles under the board they
                // color, like the piece sets under them. Real samples name
                // each row, so neither needs a caption.
                Grid {
                    id: boardThemeControl
                    objectName: "boardThemeControl"
                    readonly property int optionCount: appearanceStyle.boardOptions.length
                    readonly property bool vertical: columns > 1
                    // Rows of tiles page one at a time, like a list, where
                    // the picker is taller than a page (see leafRows).
                    readonly property bool expandPageRows: columns < optionCount
                    readonly property real tileWidth: (width - columnSpacing * (columns - 1)) / columns
                    width: parent.width
                    columns: settingsScreen.choiceColumns(width, columnSpacing, optionCount,
                                                          settingsScreen.verticalMinWidth(boardThemeTiles))
                    columnSpacing: theme.spacingXs
                    rowSpacing: theme.spacingXs

                    Repeater {
                        id: boardThemeTiles
                        model: appearanceStyle.boardOptions

                        SettingsChoiceTile {
                            id: boardTile
                            required property var modelData
                            objectName: "boardThemeOption-" + modelData.id
                            width: boardThemeControl.tileWidth
                            vertical: boardThemeControl.vertical
                            darkMode: settingsScreen.darkMode
                            label: modelData.label
                            selected: settingsScreen.boardTheme === modelData.id
                            sampleWidth: theme.settingsChoiceSample
                            sampleHeight: theme.settingsChoiceSample
                            onClicked: settingsScreen.change(boardTile, settingsScreen.setBoardTheme, modelData.id)

                            BoardStyle {
                                id: optionStyle
                                darkMode: settingsScreen.darkMode
                                boardTheme: boardTile.modelData.id
                            }

                            Grid {
                                anchors.fill: parent
                                columns: 2

                                Repeater {
                                    model: 4
                                    BoardSquare {
                                        required property int index
                                        width: boardTile.sampleWidth / 2
                                        height: boardTile.sampleHeight / 2
                                        isLight: (index % 2 + Math.floor(index / 2)) % 2 === 0
                                        darkMode: settingsScreen.darkMode
                                        lightSquareColor: optionStyle.lightSquare
                                        darkSquareColor: optionStyle.darkSquare
                                        inkColor: optionStyle.ink
                                    }
                                }
                            }
                        }
                    }
                }

                Grid {
                    id: pieceSetControl
                    objectName: "pieceSetControl"
                    readonly property int optionCount: appearanceStyle.pieceOptions.length
                    readonly property bool vertical: columns > 1
                    readonly property bool expandPageRows: columns < optionCount
                    readonly property real tileWidth: (width - columnSpacing * (columns - 1)) / columns
                    // The same three pieces in every set, on the chosen board.
                    readonly property var samplePieces: ["wN", "bN", "wK"]
                    width: parent.width
                    columns: settingsScreen.choiceColumns(width, columnSpacing, optionCount,
                                                          settingsScreen.verticalMinWidth(pieceSetTiles))
                    columnSpacing: theme.spacingXs
                    rowSpacing: theme.spacingXs

                    Repeater {
                        id: pieceSetTiles
                        model: appearanceStyle.pieceOptions

                        SettingsChoiceTile {
                            id: pieceTile
                            required property var modelData
                            objectName: "pieceSetOption-" + modelData.id
                            width: pieceSetControl.tileWidth
                            vertical: pieceSetControl.vertical
                            darkMode: settingsScreen.darkMode
                            label: modelData.label
                            selected: settingsScreen.pieceSet === modelData.id
                            sampleWidth: theme.settingsChoiceSample * pieceSetControl.samplePieces.length
                            sampleHeight: theme.settingsChoiceSample
                            onClicked: settingsScreen.change(pieceTile, settingsScreen.setPieceSet, modelData.id)

                            Row {
                                anchors.fill: parent

                                Repeater {
                                    model: pieceSetControl.samplePieces
                                    BoardSquare {
                                        required property int index
                                        required property string modelData
                                        width: theme.settingsChoiceSample
                                        height: theme.settingsChoiceSample
                                        isLight: index % 2 === 0
                                        darkMode: settingsScreen.darkMode
                                        lightSquareColor: appearanceStyle.lightSquare
                                        darkSquareColor: appearanceStyle.darkSquare
                                        inkColor: appearanceStyle.ink
                                        pieceSet: pieceTile.modelData.id
                                        pieceCode: modelData
                                    }
                                }
                            }
                        }
                    }
                }
            }

            SectionCard {
                id: displaySection
                objectName: "displaySection"
                darkMode: settingsScreen.darkMode
                compact: true
                title: "Board display"
                width: parent.width

                SettingsToggle {
                    id: minimalHighlightsSetting
                    objectName: "minimalHighlightsSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    label: "Minimal highlights"
                    description: "Skip legal-move marks for faster redraws"
                    value: settingsScreen.minimalHighlights
                    onToggled: settingsScreen.change(minimalHighlightsSetting, settingsScreen.setMinimalHighlights,
                                                     !settingsScreen.minimalHighlights)
                }

                SettingsToggle {
                    id: coordinatesSetting
                    objectName: "coordinatesSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Board coordinates"
                    description: "Files and ranks along the board's edges"
                    value: settingsScreen.showCoordinates
                    onToggled: settingsScreen.change(coordinatesSetting, settingsScreen.setShowCoordinates,
                                                     !settingsScreen.showCoordinates)
                }

                SettingsToggle {
                    id: capturedPiecesSetting
                    objectName: "capturedPiecesSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Captured pieces"
                    description: "Captures and material lead by each player"
                    value: settingsScreen.showCapturedPieces
                    onToggled: settingsScreen.change(capturedPiecesSetting, settingsScreen.setShowCapturedPieces,
                                                     !settingsScreen.showCapturedPieces)
                }

                SettingsToggle {
                    id: lastMoveSetting
                    objectName: "lastMoveSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Highlight last move"
                    description: "Mark the two squares of the latest move"
                    value: settingsScreen.highlightLastMove
                    onToggled: settingsScreen.change(lastMoveSetting, settingsScreen.setHighlightLastMove,
                                                     !settingsScreen.highlightLastMove)
                }
            }

            SectionCard {
                id: gameplaySection
                objectName: "gameplaySection"
                darkMode: settingsScreen.darkMode
                compact: true
                title: "Gameplay"
                width: parent.width

                // Several choices each, so a row naming the current one that
                // opens them (ListRow's chooser pattern, the choice where the
                // switch rows explain themselves) rather than a switch; the
                // card keeps its height and its page.
                ListRow {
                    id: autoQueenSetting
                    objectName: "autoQueenSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    flat: true
                    divider: false
                    leftPadding: 0
                    rightPadding: 0
                    minimumHeight: theme.touchTarget
                    titlePixelSize: theme.fontLabel
                    title: "Auto-queen"
                    subtitle: settingsScreen.choiceLabel(settingsScreen.autoQueenOptions, settingsScreen.autoQueen)
                    chevron: true
                    onClicked: settingsScreen.showAutoQueenChoice = true
                }

                ListRow {
                    id: confirmMovesSetting
                    objectName: "confirmMovesSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    flat: true
                    divider: false
                    // Text lines up with the switch rows around it.
                    leftPadding: 0
                    rightPadding: 0
                    minimumHeight: theme.touchTarget
                    titlePixelSize: theme.fontLabel
                    title: "Confirm moves"
                    subtitle: settingsScreen.confirmMovesLabel(settingsScreen.confirmMoves)
                    chevron: true
                    onClicked: settingsScreen.showConfirmMovesChoice = true

                    // The switch rows' hairline above, for the same rhythm.
                    Rectangle {
                        objectName: "confirmMovesDivider"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 1
                        color: theme.divider
                    }
                }

                SettingsToggle {
                    id: premovesSetting
                    objectName: "premovesSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Premoves"
                    description: "Queue a move during your opponent's turn"
                    value: settingsScreen.premovesEnabled
                    onToggled: settingsScreen.change(premovesSetting, settingsScreen.setPremovesEnabled,
                                                     !settingsScreen.premovesEnabled)
                }

                SettingsToggle {
                    id: liveClockSetting
                    objectName: "liveClockSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Live clock"
                    description: "Tick the running clock between moves"
                    value: settingsScreen.liveClockEnabled
                    onToggled: settingsScreen.change(liveClockSetting, settingsScreen.setLiveClockEnabled,
                                                     !settingsScreen.liveClockEnabled)
                }

                SettingsToggle {
                    id: confirmResignSetting
                    objectName: "confirmResignSetting"
                    width: parent.width
                    darkMode: settingsScreen.darkMode
                    divider: true
                    label: "Extra resign confirmation"
                    description: "One more tap before resigning or aborting"
                    value: settingsScreen.confirmResign
                    onToggled: settingsScreen.change(confirmResignSetting, settingsScreen.setConfirmResign,
                                                     !settingsScreen.confirmResign)
                }
            }

            // Account and app facts share one card. Signing out is a single
            // action, so it is a plain button under that card rather than a
            // card of its own. They page as one group: only a canvas too short
            // for both breaks between the card and the button.
            Column {
                id: accountGroup
                objectName: "accountGroup"
                width: parent.width
                spacing: theme.spacingSmall

                SectionCard {
                    id: aboutSection
                    objectName: "aboutSection"
                    darkMode: settingsScreen.darkMode
                    compact: true
                    title: "About"
                    width: parent.width

                    Repeater {
                        model: settingsScreen.aboutFacts

                        Item {
                            id: factRow
                            required property var modelData
                            required property int index
                            objectName: "aboutRow-" + modelData.id
                            width: parent.width
                            height: Math.max(theme.settingsInfoRowHeight, factCopy.height + theme.spacingXs * 2)

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                height: 1
                                color: theme.divider
                                visible: factRow.index > 0
                            }

                            Column {
                                id: factCopy
                                anchors.left: parent.left
                                anchors.right: factValue.visible ? factValue.left : parent.right
                                anchors.rightMargin: factValue.visible ? theme.spacingSmall : 0
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 2

                                Text {
                                    objectName: "aboutLabel"
                                    width: parent.width
                                    text: factRow.modelData.label
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.fontLabel
                                    color: theme.text
                                    elide: Text.ElideRight
                                }

                                Text {
                                    objectName: "aboutDetail"
                                    width: parent.width
                                    visible: text.length > 0
                                    text: factRow.modelData.detail
                                    font.family: theme.fontFamily
                                    font.pixelSize: theme.fontSmall
                                    color: theme.textMuted
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                id: factValue
                                objectName: "aboutValue"
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, parent.width * 0.55)
                                visible: text.length > 0
                                text: factRow.modelData.value
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontLabel
                                font.bold: true
                                horizontalAlignment: Text.AlignRight
                                elide: Text.ElideRight
                                color: theme.text
                            }
                        }
                    }
                }

                // One page row: the explanation never pages away from its button.
                Column {
                    id: signOutRow
                    objectName: "settingsSignOut"
                    width: parent.width
                    spacing: theme.spacingXs

                    ConfirmAction {
                        id: logOutAction
                        objectName: "settingsLogOutAction"
                        width: parent.width
                        actionText: "Sign out"
                        confirmText: "Tap again to sign out"
                        busyText: "Signing out…"
                        busy: settingsScreen.logOutPending
                        critical: true
                        onArmedChanged: Qt.callLater(settingsScreen.revealAccount)
                        onConfirmed: {
                            settingsScreen.logOutError = ""
                            settingsScreen.logOutPending = true
                            settingsScreen.backendSender({type: "LogOut"})
                        }
                    }

                    Text {
                        objectName: "settingsSignOutDetail"
                        width: parent.width
                        text: "Removes this tablet's sign-in and revokes its Lichess token."
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontSmall
                        wrapMode: Text.WordWrap
                        color: theme.textMuted
                    }

                    Text {
                        objectName: "settingsLogOutError"
                        width: parent.width
                        visible: text.length > 0
                        text: settingsScreen.logOutError
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontLabel
                        color: theme.errorText
                        wrapMode: Text.WordWrap
                    }

                    // The backend removes the saved sign-in before anything
                    // else, so a failed sign-out leaves the account signed in
                    // and usable: the reason alone left that unsaid.
                    Text {
                        objectName: "settingsLogOutStillSignedIn"
                        width: parent.width
                        visible: settingsScreen.logOutError.length > 0
                        text: "This tablet is still signed in."
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontSmall
                        color: theme.textMuted
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }

    // The choices open over the page, in the canvas (never a Qt Popup).
    component ChoiceDialog: AppDialog {
        id: choiceDialog
        // Object names start with it: "<prefix>ChoiceDialog",
        // "<prefix>Option-<id>", "<prefix>ChoiceClose".
        property string prefix: ""
        property string description: ""
        property var options: []
        property string current: ""
        property var choose: function() {}
        signal closed()
        objectName: choiceDialog.prefix + "ChoiceDialog"
        anchors.fill: parent
        darkMode: settingsScreen.darkMode
        backdrop: "page"
        onDismissed: choiceDialog.closed()

        Text {
            objectName: choiceDialog.prefix + "ChoiceDescription"
            width: parent.width
            text: choiceDialog.description
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        Repeater {
            model: choiceDialog.options

            ListRow {
                required property var modelData
                objectName: choiceDialog.prefix + "Option-" + modelData.id
                width: parent.width
                darkMode: settingsScreen.darkMode
                flat: true
                title: modelData.label
                subtitle: modelData.detail
                wrapSubtitle: true
                checked: choiceDialog.current === modelData.id
                highlighted: choiceDialog.current === modelData.id
                onClicked: choiceDialog.choose(modelData.id)
            }
        }

        footer: Component {
            AppButton {
                objectName: choiceDialog.prefix + "ChoiceClose"
                width: parent.width
                text: "Close"
                compact: true
                onClicked: choiceDialog.closed()
            }
        }
    }

    // Over the pages and the notice, under the choice dialogs.
    MovedPressGuard {
        id: settingsMovedPressGuard
        objectName: "settingsMovedPressGuard"
        anchors.fill: parent
        z: 50
        guarded: settingsScreen.moveGuarded
        rects: settingsScreen.movedRects
        onPressStarting: settingsScreen.noteRowMoves()
        onLookAfterLayout: settingsScreen.noteRowMoves()
    }

    Loader {
        id: autoQueenChoiceLoader
        objectName: "autoQueenChoiceLoader"
        anchors.fill: parent
        z: 100
        active: settingsScreen.showAutoQueenChoice
        sourceComponent: ChoiceDialog {
            prefix: "autoQueen"
            title: "Auto-queen"
            description: "When a promotion becomes a queen without asking for its piece."
            options: settingsScreen.autoQueenOptions
            current: settingsScreen.autoQueen
            choose: settingsScreen.chooseAutoQueen
            onClosed: settingsScreen.showAutoQueenChoice = false
        }
    }

    Loader {
        id: confirmMovesChoiceLoader
        objectName: "confirmMovesChoiceLoader"
        anchors.fill: parent
        z: 100
        active: settingsScreen.showConfirmMovesChoice
        sourceComponent: ChoiceDialog {
            prefix: "confirmMoves"
            title: "Confirm moves"
            description: "The board shows your move until you tap Confirm. Nothing is sent before that. " +
                "Moves against the computer, and premoves, are sent at once, as on Lichess."
            options: settingsScreen.confirmMovesOptions
            current: settingsScreen.confirmMoves
            choose: settingsScreen.chooseConfirmMoves
            onClosed: settingsScreen.showConfirmMovesChoice = false
        }
    }

    function handleMessage(msg) {
        if (msg.type === "LogoutFailed") {
            settingsScreen.logOutPending = false
            settingsScreen.logOutError = msg.message
            Qt.callLater(settingsScreen.revealAccount)
        } else if (msg.type === "AppInfo") {
            settingsScreen.appVersion = msg.version || ""
        }
    }
}

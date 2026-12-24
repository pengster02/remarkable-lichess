import QtQuick 2.15
import QtTest 1.2

// A refused save turns the Settings page to the switch it put back, and the
// notice's Dismiss plans the pages anew: rows move on screen while the
// e-ink panel may still show the page before. For a moment a finger's or the
// pen's tap on a row that moved, or on the notice as it appears, does
// nothing; rows that stayed put, a page the reader turned to, and a mouse
// answer at once (round 215).
TestCase {
    id: testCase
    name: "SettingsMovedRows"
    when: windowShown
    visible: true
    width: 2160
    height: 2160

    Item { id: host; width: 954; height: 1696 }

    property var app
    property var endpoint
    property var screen
    property var pager

    function init() {
        host.width = 954
        host.height = 1696
    }

    function open(w, h) {
        host.width = w
        host.height = h
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, host)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        screen = findChild(app, "screenLoader").item
        pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        settle()
    }

    // Each layout and Settings' look at what it moved run before the next
    // press.
    function settle() {
        verify(waitForRendering(host))
        wait(20)
    }

    function control(name) {
        var item = findChild(screen, name)
        verify(item, name)
        return item
    }

    function centre(item) { return item.mapToItem(host, item.width / 2, item.height / 2) }

    function fingerTap(at) {
        var touch = touchEvent(host)
        touch.press(0, host, at.x, at.y).commit()
        touch.release(0, host, at.x, at.y).commit()
        wait(20)
    }

    function saves() {
        return endpoint.sentMessages.filter(function(m) { return m.type === "SaveSettings" })
    }

    // Toggles `name`, and the tablet refuses to save it: the switch is put
    // back and the notice says why.
    function refuse(name, key) {
        var before = saves().length
        mouseClick(control(name))
        compare(saves().length, before + 1)
        var save = saves()[saves().length - 1]
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply[key] = !save[key]
        endpoint.reply(reply)
        settle()
        verify(control("settingsSaveErrorCard").visible)
    }

    function guardEnds() {
        tryVerify(function() { return !screen.moveGuarded }, 3000)
    }

    function test_aSwitchMovedByARefusalTakesNoFingerTap() {
        open(954, 1696)
        pager.pageDown()
        settle()
        var premoves = control("premovesSetting")
        var captured = control("capturedPiecesSetting")
        var aimedAtCaptured = centre(captured)
        var premovesOn = premoves.value
        refuse("premovesSetting", "premoves_enabled")
        compare(premoves.value, premovesOn, "the switch is put back")
        // The page turned to Premoves: it stands where Captured pieces stood.
        verify(Math.abs(centre(premoves).y - aimedAtCaptured.y) < premoves.height / 2,
               "Premoves moved under the finger aimed at Captured pieces")
        verify(screen.moveGuarded)
        var sent = saves().length
        fingerTap(aimedAtCaptured)
        compare(saves().length, sent, "a finger aimed at Captured pieces toggled Premoves")
        compare(premoves.value, premovesOn)
        guardEnds()
        fingerTap(centre(premoves))
        compare(saves().length, sent + 1, "once shown, Premoves answers a finger")
        compare(saves()[saves().length - 1].premoves_enabled, !premovesOn)
    }

    function test_theNoticeTakesNoFingerTapAsItAppears() {
        open(954, 1696)
        pager.pageDown()
        settle()
        refuse("liveClockSetting", "live_clock_enabled")
        var dismiss = control("dismissSettingsSaveErrorButton")
        fingerTap(centre(dismiss))
        verify(control("settingsSaveErrorCard").visible, "the notice was dismissed before it was shown")
        guardEnds()
        fingerTap(centre(dismiss))
        tryVerify(function() { return !control("settingsSaveErrorCard").visible })
    }

    function test_dismissMovingThePageBackGuardsTheRows() {
        open(954, 1696)
        pager.pageDown()
        settle()
        refuse("confirmResignSetting", "confirm_resign")
        guardEnds()
        var live = control("liveClockSetting")
        var aimed = centre(live)
        control("dismissSettingsSaveErrorButton").clicked()
        settle()
        verify(!control("settingsSaveErrorCard").visible)
        verify(Math.abs(centre(live).y - aimed.y) > live.height, "Dismiss moved the page back")
        var sent = saves().length
        fingerTap(aimed)
        compare(saves().length, sent, "a finger aimed at Live clock changed what moved there")
        guardEnds()
        fingerTap(centre(live))
        compare(saves().length, sent + 1)
    }

    function test_rowsThatDidNotMoveAnswerAtOnce() {
        // On the 1404 x 1872 canvas the notice moves no row of the second
        // page: it only covers the last ones.
        open(1404, 1872)
        pager.pageDown()
        settle()
        var names = ["minimalHighlightsSetting", "coordinatesSetting", "capturedPiecesSetting",
                     "lastMoveSetting", "premovesSetting", "liveClockSetting", "confirmResignSetting"]
        var tops = {}
        for (var i = 0; i < names.length; ++i) tops[names[i]] = control(names[i]).mapToItem(host, 0, 0).y
        refuse("coordinatesSetting", "show_coordinates")
        var notice = control("settingsSaveErrorCard").mapToItem(host, 0, 0).y
        var viewport = findChild(pager, "pagedViewport")
        var shownTop = viewport.mapToItem(host, 0, 0).y
        var stayed = null
        for (var j = 0; j < names.length && !stayed; ++j) {
            if (names[j] === "coordinatesSetting") continue
            var row = control(names[j])
            var top = row.mapToItem(host, 0, 0).y
            if (top === tops[names[j]] && top >= shownTop && top + row.height <= notice) stayed = row
        }
        verify(stayed, "a switch stays where it was, in view")
        var sent = saves().length
        fingerTap(centre(stayed))
        compare(saves().length, sent + 1, "a row that stayed put answers at once")
    }

    function test_openingSettingsAndTurningAPageAnswerAtOnce() {
        open(954, 1696)
        verify(!screen.moveGuarded)
        var sent = saves().length
        fingerTap(centre(control("darkModeSetting")))
        compare(saves().length, sent + 1, "the first page answers a finger at once")
        endpoint.reply(Object.assign({}, saves()[saves().length - 1], {type: "SettingsState"}))
        wait(50)
        pager.pageDown()
        settle()
        verify(!screen.moveGuarded)
        sent = saves().length
        fingerTap(centre(control("premovesSetting")))
        compare(saves().length, sent + 1, "a page the reader turned to answers at once")
    }

    function test_aMouseClickIsNotHeldBack() {
        open(954, 1696)
        pager.pageDown()
        settle()
        var aimedAtCaptured = centre(control("capturedPiecesSetting"))
        refuse("premovesSetting", "premoves_enabled")
        verify(screen.moveGuarded)
        var sent = saves().length
        mouseClick(host, aimedAtCaptured.x, aimedAtCaptured.y)
        compare(saves().length, sent + 1, "the tablet has no mouse; a desktop shows the move at once")
    }

    // The look at what moved is queued after the layout, and Qt can hand on
    // a press made while the move is drawn before it runs: the press makes
    // Settings look first. A finger comes down where Captured pieces stood
    // in the frame that draws Premoves moving into its place.
    function test_aPressInTheFrameThatMovesThePageIsVoid() {
        open(954, 1696)
        pager.pageDown()
        settle()
        var premoves = control("premovesSetting")
        var aimed = centre(control("capturedPiecesSetting"))
        var premovesOn = premoves.value
        mouseClick(premoves)
        var save = saves()[saves().length - 1]
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply.premoves_enabled = !save.premoves_enabled
        var win = host.Window.window
        var touch = touchEvent(host)
        var state = {pressed: false}
        var onFrame = function() {
            if (state.pressed) return
            if (Math.abs(centre(premoves).y - aimed.y) > premoves.height / 2) return
            state.pressed = true
            touch.press(0, host, aimed.x, aimed.y).commit()
        }
        win.afterAnimating.connect(onFrame)
        var sent = saves().length
        endpoint.reply(reply)
        tryVerify(function() { return state.pressed }, 2000, "pressed in the frame of the move")
        win.afterAnimating.disconnect(onFrame)
        touch.release(0, host, aimed.x, aimed.y).commit()
        wait(20)
        compare(saves().length, sent, "the press in the frame of the move toggled Premoves")
        compare(premoves.value, premovesOn)
    }

    // The page bar sits under the page: the notice shortens the pages and
    // lifts it onto the bottom row, here the piece sets, as the page turns
    // to the tile put back. A finger aimed at a tile turned the page back
    // (round 216).
    function test_thePageBarLiftedByTheNoticeTakesNoFingerTap() {
        open(954, 1696)
        var aimed = centre(control("pieceSetOption-cburnett"))
        mouseClick(control("pieceSetOption-merida"))
        var save = saves()[saves().length - 1]
        compare(save.piece_set, "merida")
        var sent = saves().length
        endpoint.reply(Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)", piece_set: "cburnett"}))
        settle()
        var previous = findChild(pager, "pageUpButton")
        var onPrevious = previous.mapFromItem(host, aimed.x, aimed.y)
        verify(previous.enabled && previous.contains(onPrevious), "Previous moved under the finger aimed at a tile")
        var view = pager.contentY
        verify(screen.moveGuarded)
        fingerTap(aimed)
        compare(pager.contentY, view, "a finger aimed at a piece set turned the page")
        compare(saves().length, sent)
        guardEnds()
        fingerTap(aimed)
        verify(pager.contentY < view, "once shown, Previous answers a finger")
    }

    // Dismiss drops the page bar back down: the tiles come back where Next
    // stood. A finger aimed at Next picked a board or a piece set
    // (round 216).
    function test_nextAfterDismissTakesNoFingerTap() {
        open(954, 1696)
        refuse("darkModeSetting", "dark_mode")
        guardEnds()
        var next = findChild(pager, "pageDownButton")
        var aimed = centre(next)
        var page = pager.currentPage
        fingerTap(centre(control("dismissSettingsSaveErrorButton")))
        wait(50)
        verify(!control("settingsSaveErrorCard").visible)
        verify(centre(next).y > aimed.y + next.height / 2, "Dismiss moved Next down")
        wait(100)
        var sent = saves().length
        fingerTap(aimed)
        compare(saves().length, sent, "a finger aimed at Next changed a setting")
        compare(pager.currentPage, page)
        guardEnds()
        fingerTap(centre(next))
        compare(pager.currentPage, page + 1, "once shown, Next answers a finger")
    }

    // Arming Sign out moves nothing: its Cancel fills room the plan kept for
    // it. A look made before the column had laid Cancel out read the row
    // short, and guarded Cancel and "Tap again" for a moment (round 216).
    function test_armingSignOutLeavesCancelAndConfirmAnswering() {
        open(954, 1696)
        pager.lastPage()
        settle()
        var action = control("settingsLogOutAction")
        var primary = findChild(action, "confirmActionPrimary")
        var primaryTop = primary.mapToItem(host, 0, 0).y
        fingerTap(centre(primary))
        wait(50)
        verify(screen.logOutArmed)
        compare(primary.mapToItem(host, 0, 0).y, primaryTop, "Sign out did not move")
        verify(!screen.moveGuarded, "arming Sign out guarded the row")
        wait(600)
        fingerTap(centre(findChild(action, "confirmActionCancel")))
        verify(!screen.logOutArmed, "a finger's Cancel just after arming was voided")
        wait(600)
        fingerTap(centre(primary))
        wait(50)
        verify(screen.logOutArmed)
        wait(600)
        fingerTap(centre(primary))
        compare(endpoint.sentMessages.filter(function(m) { return m.type === "LogOut" }).length, 1,
                "a finger's \"Tap again to sign out\" just after arming was voided")
    }

    // A page is cut where the next one starts. A second refusal in other
    // words plans the pages anew and lets rows in below the old cut, though
    // no row moved: they counted as shown already and took a finger's tap at
    // once (round 216).
    function test_rowsANewPlanLetsInBelowThePageCutTakeNoFingerTap() {
        open(954, 1696)
        pager.pageDown()
        settle()
        refuse("minimalHighlightsSetting", "minimal_highlights")
        guardEnds()
        var viewport = findChild(pager, "pagedViewport")
        var cut = viewport.mapToItem(host, 0, viewport.height).y
        var premoves = control("premovesSetting")
        verify(premoves.mapToItem(host, 0, 0).y >= cut, "Premoves starts below the page's cut")
        var premovesTop = premoves.mapToItem(host, 0, 0).y
        mouseClick(control("coordinatesSetting"))
        var save = saves()[saves().length - 1]
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: No space left on device (os error 28)"})
        reply.show_coordinates = !save.show_coordinates
        endpoint.reply(reply)
        settle()
        compare(premoves.mapToItem(host, 0, 0).y, premovesTop, "Premoves did not move")
        verify(viewport.mapToItem(host, 0, viewport.height).y >= premovesTop + premoves.height,
               "the new plan shows Premoves")
        var sent = saves().length
        fingerTap(centre(premoves))
        compare(saves().length, sent, "a row let in below the old cut took a finger's tap at once")
        guardEnds()
        fingerTap(centre(premoves))
        compare(saves().length, sent + 1, "once shown, Premoves answers a finger")
    }

    // Every control a refusal or Dismiss moves on the shown page, or brings
    // onto it, is held back from a finger for the moment, whichever row it
    // is: a card's first row, the page's top row, the first that moved
    // (round 253). Switches save, Auto-queen and Confirm moves open their
    // choices, the tiles pick a board or a piece set. On each canvas, each of the first three pages has its
    // lowest switch refused, then the notice dismissed.
    readonly property var switchKeys: ({
        darkModeSetting: "dark_mode", minimalHighlightsSetting: "minimal_highlights",
        coordinatesSetting: "show_coordinates", capturedPiecesSetting: "show_captured_pieces",
        lastMoveSetting: "highlight_last_move", premovesSetting: "premoves_enabled",
        liveClockSetting: "live_clock_enabled", confirmResignSetting: "confirm_resign"})
    readonly property var heldControls: Object.keys(switchKeys).concat(
        ["autoQueenSetting", "confirmMovesSetting", "boardThemeControl", "pieceSetControl"])
    // Each control wholly on the shown page and clear of the notice, by its
    // top in the host.
    function shownControls() {
        var viewport = findChild(pager, "pagedViewport")
        var top = viewport.mapToItem(host, 0, 0).y
        var bottom = viewport.mapToItem(host, 0, viewport.height).y
        var card = findChild(screen, "settingsSaveErrorCard")
        var cardTop = card && card.visible ? card.mapToItem(host, 0, 0).y : Infinity
        var places = {}
        for (var i = 0; i < heldControls.length; ++i) {
            var name = heldControls[i]
            var item = findChild(screen, name)
            if (!item || !item.visible) continue
            var at = item.mapToItem(host, 0, 0).y
            if (at < top - 0.5 || at + item.height > Math.min(bottom, cardTop) + 0.5) continue
            places[name] = at
        }
        return places
    }
    function tapsOnMovedControlsTakeNothing(before, what) {
        var after = shownControls()
        var moved = []
        for (var name in after)
            if (before[name] === undefined || Math.abs(before[name] - after[name]) > 0.5) moved.push(name)
        if (moved.length === 0) return 0
        verify(screen.moveGuarded, what + " moved " + moved.join(", ") + " unguarded")
        var sent = saves().length
        for (var i = 0; i < moved.length; ++i) {
            fingerTap(centre(control(moved[i])))
            compare(saves().length, sent, what + ": a finger took " + moved[i] + " as it moved")
            verify(!control("autoQueenChoiceLoader").active && !control("confirmMovesChoiceLoader").active,
                   what + ": a finger opened the choices of " + moved[i] + " as it moved")
        }
        verify(screen.moveGuarded, "the moment lasted through the taps")
        return moved.length
    }

    function test_everyControlARefusalOrDismissMovesIsHeldBack_data() {
        // On four canvases the notice only covers the page's last rows, and
        // no control moves: there the check is that none moves unguarded.
        return [{tag: "954x1696", w: 954, h: 1696, moves: true},
                {tag: "1404x1872", w: 1404, h: 1872, moves: false},
                {tag: "1620x2160", w: 1620, h: 2160, moves: false},
                {tag: "1696x954", w: 1696, h: 954, moves: false},
                {tag: "1872x1404", w: 1872, h: 1404, moves: false},
                {tag: "2160x1620", w: 2160, h: 1620, moves: true}]
    }
    function test_everyControlARefusalOrDismissMovesIsHeldBack(data) {
        open(data.w, data.h)
        var held = 0
        var pages = Math.min(pager.pageCount, 3)
        for (var page = 0; page < pages; ++page) {
            // The first page is shown as Settings opens.
            if (page > 0) {
                pager.firstPage()
                for (var turn = 0; turn < page; ++turn) pager.pageDown()
                settle()
            }
            var before = shownControls()
            var lowest = null
            for (var name in before)
                if (switchKeys[name] !== undefined && (lowest === null || before[name] > before[lowest]))
                    lowest = name
            if (lowest === null) continue
            refuse(lowest, switchKeys[lowest])
            held += tapsOnMovedControlsTakeNothing(before, "page " + (page + 1) + ", refusing " + lowest)
            guardEnds()
            before = shownControls()
            control("dismissSettingsSaveErrorButton").clicked()
            settle()
            verify(!control("settingsSaveErrorCard").visible)
            held += tapsOnMovedControlsTakeNothing(before, "page " + (page + 1) + ", Dismiss")
            guardEnds()
        }
        if (data.moves) verify(held > 0, "a refusal or Dismiss moved a control")
    }

    // A refusal answered after the reader paged on from its switch turns the
    // page back to it. That turn is the app's, not the reader's: the rows it
    // brings take no finger tap for a moment (round 256).
    function test_aRefusalThatTurnsBackToItsSwitchHoldsThatPage() {
        open(954, 1696)
        pager.pageDown()
        settle()
        var captured = control("capturedPiecesSetting")
        var viewport = findChild(pager, "pagedViewport")
        function shown() {
            var y = captured.mapToItem(viewport, 0, 0).y
            return y >= -0.5 && y + captured.height <= viewport.height + 0.5
        }
        verify(shown())
        var before = saves().length
        mouseClick(captured)
        compare(saves().length, before + 1)
        var save = saves()[saves().length - 1]
        pager.pageDown()
        settle()
        verify(!shown())
        guardEnds()
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply.show_captured_pieces = !save.show_captured_pieces
        endpoint.reply(reply)
        settle()
        verify(control("settingsSaveErrorCard").visible)
        verify(shown(), "the refusal left the reader at " + pager.contentY)
        verify(screen.moveGuarded, "the page the refusal turned to is not held back")
        fingerTap(centre(captured))
        compare(saves().length, before + 1, "a finger toggled the switch the refusal turned to")
        guardEnds()
        fingerTap(centre(captured))
        compare(saves().length, before + 2, "once shown, the switch answers a finger")
    }
}

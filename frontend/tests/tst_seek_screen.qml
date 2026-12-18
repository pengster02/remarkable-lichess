import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory

TestCase {
    id: testCase
    name: "SeekScreen"
    when: windowShown
    visible: true
    width: 960
    height: 1696

    property var sentMessages: []
    property int requestSequence: 0

    // The app's persistent top bar takes the first 96 px of the Paper Pro
    // Move's 1696 px canvas; screens fill the rest.
    Item {
        id: screenArea
        width: 960
        height: 1600

        SeekScreen {
            id: seek
            backendSender: function(message) { testCase.sentMessages.push(message) }
            nextRequestId: function() { return ++testCase.requestSequence }
            navigateTo: function() {}
        }
    }

    Theme { id: theme }

    readonly property var sampleRatings: [
        {speed: "bullet", rating: 1310}, {speed: "blitz", rating: 1405},
        {speed: "rapid", rating: 1520}, {speed: "classical", rating: 1650, provisional: true},
        {speed: "correspondence", rating: 1700}
    ]

    function init() {
        sentMessages = []
        seek.speedRatings = []
        seek.pendingAction = ""
        seek.formError = ""
        seek.rated = false
        seek.selectedColor = "random"
        seek.openChallengeUrls = null
        seek.openChallengeSummary = ""
        seek.matchSummary = ""
        seek.clearWaiting()
        seek.seekEnded = false
        seek.challengeListUnreadable = false
        seek.mode = "seek"
        seek.customClock = false
        seek.correspondence = false
        seek.computerLevel = 3
        seek.ratingRangeDelta = 0
        seek.variant = "standard"
        findChild(seek, "minutesField").text = "10"
        findChild(seek, "incrementField").text = "0"
        findChild(seek, "daysField").text = "3"
        findChild(seek, "usernameField").text = ""
        seek.dismissKeyboard()
        // Resetting the form above writes it to the session memory; forget
        // it so a screen created by a test starts from the defaults.
        SeekMemory.reset()
        // An earlier test may have turned or resized the screen, and a
        // frame (when positioners lay out) comes only if something on screen
        // changed: lay the screen out now, so taps land on its controls.
        settleLayout(screenArea)
    }

    // Positioners place their children before the next frame; settle them
    // innermost first, as the app's settleLayout does for one retry.
    function settleLayout(item) {
        for (var i = 0; i < item.children.length; ++i) settleLayout(item.children[i])
        if (typeof item.forceLayout === "function") item.forceLayout()
    }

    function inPage(item) {
        var pager = findChild(seek, "seekFlickable")
        var y = item.mapToItem(pager, 0, 0).y
        return item.visible && y >= -0.5 && y + item.height <= pager.visiblePageHeight + 0.5
    }

    // Where Back ends the screen, or the screen's own bottom without it.
    function screenBottom(screen) {
        var back = findChild(screen, "matchBackButton")
        return back && back.visible ? back.y : screen.height
    }

    // A docked action shows whole below the page and its feedback, which
    // sits above it, or beside it on a turned screen.
    function docked(item, screen) {
        screen = screen || seek
        var pager = findChild(screen, "seekFlickable")
        var error = findChild(screen, "seekErrorText")
        var at = item.mapToItem(screen, 0, 0)
        return item.visible && at.y >= pager.y + pager.height - 0.5 &&
            (!error.visible || at.y >= error.y + error.height - 0.5 || at.x >= error.x + error.width - 0.5) &&
            at.y + item.height <= screenBottom(screen) + 0.5
    }

    function inView(item) {
        return seek.inSetupPager(item) ? inPage(item) : docked(item)
    }

    function primaryButton(mode) {
        return findChild(seek, {seek: "findOpponentButton", challenge: "challengePlayerButton",
                                open: "openChallengeButton", computer: "computerGameButton"}[mode])
    }

    function test_doneTypingClearsFieldFocus() {
        findChild(seek, "timeControlCustom").clicked()
        var minutes = findChild(seek, "minutesField")
        var done = findChild(seek, "timeKeyboardDoneButton")
        verify(minutes !== null)
        verify(done !== null)

        minutes.forceActiveFocus()
        verify(seek.keyboardActive)
        verify(done.editing)
        done.clicked()

        verify(!minutes.activeFocus)
        verify(!seek.keyboardActive)
        minutes.clear()
        verify(!findChild(minutes, "textFieldPlaceholder").visible)
    }

    // The clock's two fields take typing, unlike days; one left empty steps
    // up from the first start and has nothing below it.
    function test_clockFieldsTakeTypingAndAnEmptyOneStepsFromTheStart() {
        findChild(seek, "timeControlCustom").clicked()
        verify(waitForRendering(seek))
        var done = findChild(seek, "timeKeyboardDoneButton")
        ;["minutesField", "incrementField"].forEach(function(name) {
            var field = findChild(seek, name)
            verify(!field.readOnly, name)
            mouseClick(field, field.width / 2, field.height / 2)
            verify(field.activeFocus, name)
            verify(seek.keyboardActive, name)
            done.clicked()
            verify(!field.activeFocus, name)
        })
        var minutes = findChild(seek, "minutesField")
        var fewer = findChild(seek, "minutesFieldDecrease")
        var more = findChild(seek, "minutesFieldIncrease")
        minutes.text = ""
        verify(!fewer.enabled)
        verify(more.enabled)
        more.clicked()
        compare(minutes.text, "¼")
        var increment = findChild(seek, "incrementField")
        increment.text = ""
        verify(!findChild(seek, "incrementFieldDecrease").enabled)
        findChild(seek, "incrementFieldIncrease").clicked()
        compare(increment.text, "1")
    }

    function test_pageNavigationDismissesTheKeyboard() {
        seek.selectMode("challenge")
        var username = findChild(seek, "usernameField")
        var pager = findChild(seek, "seekFlickable")
        username.forceActiveFocus()
        verify(seek.keyboardActive)
        pager.pageUp()
        verify(!seek.keyboardActive)
    }

    function test_everyModeFitsOnOnePage_data() {
        return [
            {tag: "quick pairing", mode: "seek"},
            {tag: "challenge", mode: "challenge"},
            {tag: "link", mode: "open"},
            {tag: "computer", mode: "computer"},
            {tag: "challenge with custom clock", mode: "challenge", custom: true},
            {tag: "computer with custom clock", mode: "computer", custom: true},
            {tag: "link with its QR code", mode: "open", share: true},
            {tag: "quick pairing with a rating", mode: "seek", rating: true},
            {tag: "challenge with custom clock and a rating", mode: "challenge", custom: true, rating: true},
            {tag: "link with a rating", mode: "open", rating: true},
            {tag: "computer with custom clock and ratings known", mode: "computer", custom: true, rating: true}
        ]
    }

    function qrMatrix(size) {
        var rows = []
        for (var y = 0; y < size; ++y) rows.push(new Array(size + 1).join(y % 2 ? "10" : "01").slice(0, size))
        return {size: size, rows: rows}
    }

    // Each way to start a game is one page: its form and its action are
    // visible together, so nothing needs Previous/Next on the Paper Pro Move.
    function test_everyModeFitsOnOnePage(data) {
        var pager = findChild(seek, "seekFlickable")
        var picker = findChild(seek, "seekModePicker")
        var tab = findChild(picker, "seekMode_" + data.mode)
        mouseClick(tab, tab.width / 2, tab.height / 2)
        compare(seek.mode, data.mode)
        if (data.custom) findChild(seek, "timeControlCustom").clicked()
        if (data.rating) seek.speedRatings = sampleRatings
        if (data.share) {
            seek.submitOpenChallenge()
            // A real link is ~33 modules; the QR keeps whole-pixel modules.
            var url = "https://lichess.org/ovdODEHx"
            seek.handleMessage({type: "OpenChallengeCreated", request_id: sentMessages[0].request_id,
                                game_id: "ovdODEHx", url: url, url_white: url + "?color=white",
                                url_black: url + "?color=black",
                                qr_codes: {join: qrMatrix(33), white: qrMatrix(33), black: qrMatrix(33)}})
        }
        verify(waitForRendering(seek))
        compare(pager.pageCount, 1)
        verify(!findChild(pager, "pageBar").visible)
        if (data.share) {
            verify(inPage(findChild(seek, "openChallengeShare")))
            verify(findChild(seek, "openChallengeQr").width >= 400)
            return
        }
        verify(docked(primaryButton(data.mode)))
        verify(inPage(findChild(seek, "timeControlGrid")))
        if (data.custom) verify(inPage(findChild(seek, "customClockEditor")))
        var rating = findChild(seek, "seekSpeedRating")
        compare(rating.visible, data.rating === true && data.mode !== "computer")
        if (rating.visible) verify(inPage(rating))
    }

    // An error sits above the action in portrait and takes height from the
    // page, so each mode's fullest setup leaves room for the three lines an
    // error may take and still shows on one page.
    function test_theFullestSetupsFitOnePageWithAnError_data() {
        return [
            {tag: "quick pairing with a custom clock, a chosen side and a range", mode: "seek", custom: true,
                color: "white", range: 200},
            {tag: "quick pairing by days with a chosen side", mode: "seek", days: true, color: "black"},
            {tag: "challenge with a custom clock", mode: "challenge", custom: true},
            {tag: "challenge by days", mode: "challenge", days: true},
            {tag: "computer with a custom clock", mode: "computer", custom: true}
        ]
    }

    function test_theFullestSetupsFitOnePageWithAnError(data) {
        var pager = findChild(seek, "seekFlickable")
        var error = findChild(seek, "seekErrorText")
        seek.selectMode(data.mode)
        seek.speedRatings = sampleRatings
        if (data.custom) findChild(seek, "timeControlCustom").clicked()
        if (data.days) chooseDays()
        if (data.color) seek.selectedColor = data.color
        if (data.range) seek.ratingRangeDelta = data.range
        seek.formError = "Lichess could not create that game because something went wrong on the way, " +
            "so try again in a moment or check Home for the game."
        verify(waitForRendering(seek))
        verify(!seek.sideBySide)
        compare(error.lineCount, 3)
        compare(pager.pageCount, 1)
        verify(!findChild(pager, "pageBar").visible)
        verify(docked(primaryButton(data.mode)))
        verify(error.y >= pager.y + pager.height - 0.5)
        verify(inPage(findChild(seek, "gamePreferences")))
        verify(inPage(findChild(seek, "variantControl")))
        // The note on a chosen side's wait is for real-time pairing only.
        if (data.color && !data.days) verify(inPage(findChild(seek, "seekChosenColorNote")))
    }

    // Every visible text in item that is cut short.
    function truncatedTexts(item, out) {
        for (var i = 0; i < item.children.length; i++) {
            var child = item.children[i]
            if (!child.visible) continue
            if (child.truncated === true) out.push(child.text)
            truncatedTexts(child, out)
        }
        return out
    }

    function test_landscapeFitsEachModeOnOnePage_data() {
        var move = {w: 1696, h: 858}
        return [
            {tag: "Move, quick pairing with a chosen side", area: move, mode: "seek", color: "white", rating: true},
            {tag: "Move, quick pairing with a custom clock", area: move, mode: "seek", custom: true, rating: true},
            {tag: "Move, quick pairing with a custom clock and a chosen side", area: move, mode: "seek", custom: true,
                color: "white", rating: true},
            {tag: "Move, Chess960 challenge by days", area: move, mode: "challenge", days: true, chess960: true},
            {tag: "Move, quick pairing by days", area: move, mode: "seek", days: true, rating: true},
            {tag: "Move, challenge with a custom clock", area: move, mode: "challenge", custom: true, rating: true},
            {tag: "Move, challenge by days", area: move, mode: "challenge", days: true},
            {tag: "Move, link with a custom clock", area: move, mode: "open", custom: true},
            {tag: "Move, computer with a custom clock", area: move, mode: "computer", custom: true},
            {tag: "Move, rematch from a position", area: move, mode: "challenge", custom: true,
                startFen: "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"},
            {tag: "Paper Pro, challenge with a custom clock", area: {w: 2160, h: 1524}, mode: "challenge",
                custom: true, rating: true},
            {tag: "reMarkable 2, quick pairing with a chosen side", area: {w: 1872, h: 1308}, mode: "seek",
                color: "black", rating: true}
        ]
    }

    // A turned canvas (a Type Folio, or the Move set to landscape) is wide
    // and short. The mode picker runs four across and the form splits into
    // two columns, the time control tiles on the left and the rest on the
    // right, so each mode is still one page and no label is cut short.
    function test_landscapeFitsEachModeOnOnePage(data) {
        var pager = findChild(seek, "seekFlickable")
        try {
            screenArea.width = data.area.w
            screenArea.height = data.area.h
            seek.selectMode(data.mode)
            if (data.rating) seek.speedRatings = sampleRatings
            if (data.custom) findChild(seek, "timeControlCustom").clicked()
            if (data.days) chooseDays()
            if (data.color) seek.selectedColor = data.color
            if (data.startFen) seek.startFen = data.startFen
            if (data.chess960) seek.variant = "chess960"
            verify(waitForRendering(seek))
            compare(pager.pageCount, 1)
            verify(!findChild(pager, "pageBar").visible)
            verify(docked(primaryButton(data.mode)))
            var picker = findChild(seek, "seekModePicker")
            compare(picker.height, theme.touchTarget)
            verify(seek.sideBySide)
            compare(findChild(seek, "timeControlSection").parent, findChild(seek, "seekFormLeft"))
            verify(inPage(findChild(seek, "timeControlGrid")))
            var rightEdge = findChild(seek, "seekFormRight").mapToItem(seek, 0, 0).x
            var right = ["gamePreferences"]
            if (data.custom) right.push("customClockEditor")
            if (data.days) right.push("correspondenceEditor")
            if (data.mode === "challenge") right.push("playerChallengeSection")
            if (data.mode === "computer") right.push("computerSection")
            if (data.color) right.push("seekChosenColorNote")
            if (data.startFen) right.push("seekStartPositionNote")
            for (var i = 0; i < right.length; i++) {
                var item = findChild(seek, right[i])
                verify(inPage(item), right[i])
                verify(item.mapToItem(seek, 0, 0).x >= rightEdge - 0.5, right[i])
            }
            if (data.rating && data.mode !== "computer") verify(inPage(findChild(seek, "seekSpeedRating")))
            // The Opponents range sits under the rating line it is centred on.
            if (data.mode === "seek") {
                var range = findChild(seek, "seekRatingRange")
                verify(inPage(range))
                compare(range.parent, findChild(seek, "seekFormLeft"))
                var line = findChild(seek, "seekSpeedRating")
                verify(range.mapToItem(seek, 0, 0).y >= line.mapToItem(seek, 0, 0).y + line.height - 0.5)
            }
            // A Rematch's start note takes the variant's place.
            var variant = findChild(seek, "variantControl")
            if (data.startFen) verify(!variant.visible)
            else verify(inPage(variant))
            compare(truncatedTexts(pager, []), [])

            // An error sits beside the action, which keeps the right
            // column's width, so it costs the form no height: still one
            // page, even at the three lines the error may take.
            var button = primaryButton(data.mode)
            var dock = findChild(seek, "seekActionDock")
            var error = findChild(seek, "seekErrorText")
            seek.formError = "Lichess could not create that game because something went wrong on the way, " +
                "so try again in a moment or check Home for the game."
            verify(waitForRendering(seek))
            verify(error.visible && error.lineCount >= 2)
            compare(pager.pageCount, 1)
            verify(!findChild(pager, "pageBar").visible)
            verify(docked(button))
            var dockAt = dock.mapToItem(seek, 0, 0)
            fuzzyCompare(dockAt.x, rightEdge, 0.5)
            fuzzyCompare(dock.width, findChild(seek, "seekFormRight").width, 0.5)
            verify(error.x + error.width <= dockAt.x + 0.5)
            verify(error.y + error.height >= dockAt.y && error.y <= dockAt.y + dock.height)
            verify(error.y >= pager.y + pager.height - 0.5)
            verify(error.y + error.height <= screenBottom(seek) + 0.5)
        } finally {
            seek.formError = ""
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // From Qt 6.9 a column stops drawing a row it laid out hidden, and
    // passes touches by it, until it lays the row out shown. The form's rows
    // move between the portrait column and the turned screen's two, so a row
    // hidden in one and shown as the screen turns must still take a tap.
    function test_rowsShownAsTheScreenTurnsTakeTaps_data() {
        return [
            {tag: "back to portrait", from: {w: 1696, h: 858}, to: {w: 960, h: 1600}},
            {tag: "to landscape", from: {w: 960, h: 1600}, to: {w: 1696, h: 858}}
        ]
    }

    function test_rowsShownAsTheScreenTurnsTakeTaps(data) {
        try {
            screenArea.width = data.from.w
            screenArea.height = data.from.h
            seek.speedRatings = sampleRatings
            // A rematch from a position hides the variant and the Opponents range.
            seek.selectMode("challenge")
            seek.startFen = "4k3/8/8/8/8/8/4P3/4K3 w - - 0 1"
            verify(waitForRendering(seek))
            verify(!findChild(seek, "variantControl").visible)
            verify(!findChild(seek, "seekRatingRange").visible)
            // The screen turns and quick pairing opens in the same moment.
            screenArea.width = data.to.w
            screenArea.height = data.to.h
            seek.selectMode("seek")
            compare(seek.sideBySide, data.to.w > data.to.h)
            chooseRange(200)
            chooseVariant("chess960")
        } finally {
            seek.startFen = ""
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // A turn moves rows out of a column that may not have laid them out
    // since they were shown: Custom's clock steppers leave the time section
    // for the right column, and turning back takes every row out of the
    // portrait column and puts it back in order. A search started after an
    // error beside the action turns back with no binding loop: the pager's
    // height once read that error's y, whose other placement follows it.
    function test_rowsShownJustBeforeATurnTakeTaps_data() {
        return [
            {tag: "custom clock, to landscape", row: "custom", startLandscape: false},
            {tag: "edit setup after a seek ended, back to portrait", row: "edit", startLandscape: true},
            {tag: "cancel a search, back to portrait", row: "cancel", startLandscape: true}
        ]
    }

    function test_rowsShownJustBeforeATurnTakeTaps(data) {
        failOnWarning(/Binding loop/)
        try {
            if (data.startLandscape) {
                screenArea.width = 1696
                screenArea.height = 858
                settleLayout(screenArea)
            }
            compare(seek.sideBySide, data.startLandscape)
            var target
            if (data.row === "custom") {
                verify(!findChild(seek, "customClockEditor").visible)
                findChild(seek, "timeControlCustom").clicked()
                target = findChild(seek, "minutesFieldIncrease")
            } else if (data.row === "edit") {
                target = findChild(seek, "editSeekSetupButton")
                verify(!target.visible)
                seek.seekEnded = true
            } else {
                target = findChild(seek, "cancelMatchButton")
                verify(!target.visible)
                seek.formError = "Lichess could not create that game because something went wrong on the way, " +
                    "so try again in a moment or check Home for the game."
                verify(seek.errorBesideAction && findChild(seek, "seekErrorText").visible)
                seek.submitSeek()
                compare(seek.formError, "")
                sentMessages = []
            }
            // The screen turns before the next frame.
            screenArea.width = data.startLandscape ? 960 : 1696
            screenArea.height = data.startLandscape ? 1600 : 858
            compare(seek.sideBySide, !data.startLandscape)
            tap(target)
            if (data.row === "custom")
                verify(findChild(seek, "minutesField").text !== "10", "the minutes stepper took the tap")
            else if (data.row === "edit")
                verify(!seek.seekEnded, "Edit game setup took the tap")
            else
                compare(sentMessages.length > 0 ? sentMessages[0].type : "nothing sent", "CancelMatch")
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // New game opened on a turned tablet moves the time section to the left
    // column as it opens. The portrait column once laid it out before the
    // section had laid out its own rows, saw it empty and, from Qt 6.9,
    // stopped drawing it: every clock tile was blank and dead.
    function test_openedTurnedTakesEveryTap_data() {
        return [
            {tag: "the Move", w: 1696, h: 858},
            {tag: "Paper Pro", w: 2160, h: 1524},
            {tag: "reMarkable 2", w: 1872, h: 1308}
        ]
    }

    function test_openedTurnedTakesEveryTap(data) {
        try {
            screenArea.width = data.w
            screenArea.height = data.h
            var screen = openAgain()
            verify(screen.sideBySide)
            function firstMouseArea(item) {
                if (item.acceptedButtons !== undefined) return item
                for (var i = 0; i < item.children.length; i++) {
                    var found = firstMouseArea(item.children[i])
                    if (found) return found
                }
                return null
            }
            var names = ["timeControl_10+5", "timeControl_30+20", "timeControlCustom", "timeControlDays",
                         "variantControl", "gameTypeControl"]
            for (var i = 0; i < names.length; i++) {
                var control = findChild(screen, names[i])
                verify(control && control.visible, names[i] + " shown")
                var target = typeof control.clicked === "function" && control.acceptedButtons === undefined
                    && control.down !== undefined ? control : firstMouseArea(control)
                var fired = false
                var mark = function() { fired = true }
                target.clicked.connect(mark)
                tap(target)
                target.clicked.disconnect(mark)
                verify(fired, names[i] + " takes the tap")
            }
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    function formRects(names) {
        var section = findChild(seek, "timeControlSection")
        section.forceLayout()
        section.parent.forceLayout()
        var out = {}
        for (var i = 0; i < names.length; i++) {
            var item = findChild(seek, names[i])
            var at = item.mapToItem(seek, 0, 0)
            out[names[i]] = item.visible
                ? [Math.round(at.x), Math.round(at.y), Math.round(item.width), Math.round(item.height)] : "hidden"
        }
        return out
    }

    function childNames(item) {
        var out = []
        for (var i = 0; i < item.children.length; i++) out.push(item.children[i].objectName || "")
        return out
    }

    function test_turningPutsTheFormBack_data() {
        return [
            {tag: "quick pairing with a chosen side", mode: "seek", color: "white"},
            {tag: "challenge with a custom clock", mode: "challenge", custom: true},
            {tag: "computer by days", mode: "computer", days: true}
        ]
    }

    // Moving the form back appends each part to its old parent; turning back
    // to portrait puts every part where it was, in the file's order.
    function test_turningPutsTheFormBack(data) {
        failOnWarning(/Binding loop|TypeError/)
        seek.speedRatings = sampleRatings
        seek.selectMode(data.mode)
        if (data.custom) findChild(seek, "timeControlCustom").clicked()
        if (data.days) chooseDays()
        if (data.color) seek.selectedColor = data.color
        verify(waitForRendering(seek))
        var names = ["seekModePicker", "playerChallengeSection", "computerSection", "timeControlSection",
                     "timeControlGrid", "customClockEditor", "correspondenceEditor", "timeKeyboardDoneButton",
                     "seekSpeedNote", "seekSpeedRatingSlot", "seekRatingRange", "gamePreferences",
                     "seekChosenColorNote", "seekStartPositionNote", "matchStatusPanel"]
        var section = findChild(seek, "timeControlSection")
        var form = section.parent
        var before = formRects(names)
        var formOrder = childNames(form)
        var timeOrder = childNames(section)
        try {
            screenArea.width = 1696
            screenArea.height = 858
            verify(waitForRendering(seek))
            compare(section.parent, findChild(seek, "seekFormLeft"))
            screenArea.width = 2160
            screenArea.height = 1524
            verify(waitForRendering(seek))
            screenArea.width = 960
            screenArea.height = 1600
            verify(waitForRendering(seek))
            compare(section.parent, form)
            compare(childNames(form), formOrder)
            compare(childNames(section), timeOrder)
            compare(formRects(names), before)
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    function chooseClock(minutes, increment) {
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = String(minutes)
        findChild(seek, "incrementField").text = String(increment)
    }

    // Positioners lay out before the next frame; settle the form first.
    function placeOf(name) {
        var section = findChild(seek, "timeControlSection")
        section.forceLayout()
        section.parent.forceLayout()
        return findChild(seek, name).mapToItem(seek, 0, 0).y
    }

    // Lichess's own setup shows your rating at the chosen speed; New game
    // does too, as one quiet line in the time-control group.
    function test_showsYourRatingForTheChosenSpeed() {
        var line = findChild(seek, "seekSpeedRating")
        var slot = findChild(seek, "seekSpeedRatingSlot")
        verify(!line.visible && !slot.visible)
        seek.speedRatings = sampleRatings
        verify(waitForRendering(seek))
        verify(inPage(line))
        compare(line.text, "Your Rapid rating: 1520")
        compare(line.lineCount, 1)
        verify(!line.truncated)
        verify(line.font.pixelSize >= 30)
        compare(line.font.family, theme.fontFamily)
        verify(Qt.colorEqual(line.color, theme.textMuted))
        verify(slot.parent === findChild(seek, "timeControlSection"))
        var grid = findChild(seek, "timeControlGrid")
        verify(placeOf("seekSpeedRating") >= grid.mapToItem(seek, 0, 0).y + grid.height)
        verify(placeOf("seekSpeedRating") + line.height <= placeOf("gamePreferences"))

        // A provisional rating reads with "?", as on Home.
        findChild(seek, "timeControl_30+0").clicked()
        compare(line.text, "Your Classical rating: 1650?")
        seek.selectMode("challenge")
        findChild(seek, "timeControl_3+2").clicked()
        compare(line.text, "Your Blitz rating: 1405")
        // Matchmaking and opponents see the rating in casual games too.
        seek.rated = true
        compare(line.text, "Your Blitz rating: 1405")
        seek.rated = false
        verify(line.visible)
        seek.selectMode("open")
        compare(line.text, "Your Blitz rating: 1405")
        // Computer games are unrated.
        seek.selectMode("computer")
        verify(!line.visible && !slot.visible)
    }

    function test_ratingFollowsLichessSpeedBands_data() {
        // minutes × 60 + 40 × increment: below 180 s Bullet, below 480 s
        // Blitz, below 1500 s Rapid, otherwise Classical.
        return [
            {tag: "0+1", clock: [0, 1], text: "Your Bullet rating: 1310"},
            {tag: "2+0", clock: [2, 0], text: "Your Bullet rating: 1310"},
            {tag: "1+2", clock: [1, 2], text: "Your Bullet rating: 1310"},
            {tag: "3+0", clock: [3, 0], text: "Your Blitz rating: 1405"},
            {tag: "0+5", clock: [0, 5], text: "Your Blitz rating: 1405"},
            {tag: "7+1", clock: [7, 1], text: "Your Blitz rating: 1405"},
            {tag: "8+0", clock: [8, 0], text: "Your Rapid rating: 1520"},
            {tag: "7+2", clock: [7, 2], text: "Your Rapid rating: 1520"},
            {tag: "24+1", clock: [24, 1], text: "Your Rapid rating: 1520"},
            {tag: "25+0", clock: [25, 0], text: "Your Classical rating: 1650?"},
            {tag: "20+15", clock: [20, 15], text: "Your Classical rating: 1650?"},
            {tag: "180+60", clock: [180, 60], text: "Your Classical rating: 1650?"},
            {tag: "half-typed", clock: ["1x", 0], text: ""},
            {tag: "no time at all", clock: [0, 0], text: ""}
        ]
    }

    function test_ratingFollowsLichessSpeedBands(data) {
        seek.speedRatings = sampleRatings
        seek.selectMode("challenge")
        chooseClock(data.clock[0], data.clock[1])
        var line = findChild(seek, "seekSpeedRating")
        compare(line.text, data.text)
        compare(line.visible, data.text.length > 0)
    }

    // A speed without a rating hides the line but keeps its place, so
    // picking another tile never moves the controls below the tiles.
    function test_ratingLineHoldsItsPlace() {
        seek.speedRatings = [{speed: "rapid", rating: 1520}]
        var line = findChild(seek, "seekSpeedRating")
        var slot = findChild(seek, "seekSpeedRatingSlot")
        var place = placeOf("gamePreferences")
        verify(line.visible)
        findChild(seek, "timeControl_30+0").clicked()
        verify(!line.visible)
        verify(slot.visible)
        compare(placeOf("gamePreferences"), place)
        findChild(seek, "timeControl_10+5").clicked()
        verify(line.visible)
        compare(placeOf("gamePreferences"), place)
        // An account with no ratings at all keeps no empty line.
        seek.speedRatings = []
        verify(!slot.visible)
        verify(placeOf("gamePreferences") < place)
    }

    // Smaller canvases still page, but only between groups: a page never
    // starts inside the tiles, a form section, or an action, the last page
    // included (a bottom-aligned one opened on slivers of tappable controls).
    function test_overflowPagesBetweenGroups_data() {
        return [
            {tag: "computer, custom clock, 900", mode: "computer", custom: true, height: 900},
            {tag: "computer, 900", mode: "computer", custom: false, height: 900},
            {tag: "computer, custom clock, 1100", mode: "computer", custom: true, height: 1100},
            {tag: "challenge, custom clock, 900", mode: "challenge", custom: true, height: 900},
            {tag: "link, custom clock, 900", mode: "open", custom: true, height: 900},
            {tag: "quick pairing, custom clock, 900", mode: "seek", custom: true, height: 900}
        ]
    }

    function test_overflowPagesBetweenGroups(row) {
        var pager = findChild(seek, "seekFlickable")
        var column = findChild(seek, "timeControlSection").parent
        seek.selectMode(row.mode)
        if (row.custom) findChild(seek, "timeControlCustom").clicked()
        screenArea.height = row.height
        try {
            verify(waitForRendering(seek))
            verify(pager.pageCount > 1)
            // A group taller than a page breaks between its own rows.
            var starts = []
            for (var i = 0; i < column.children.length; ++i) {
                var group = column.children[i]
                if (!group.visible) continue
                starts.push(group.y)
                if (group.height <= pager.pageHeight) continue
                for (var j = 0; j < group.children.length; ++j) {
                    if (group.children[j].visible) starts.push(group.y + group.children[j].y)
                }
            }
            var stops = pager.effectivePageStops
            for (var page = 1; page < stops.length; ++page) {
                verify(starts.some(function(y) { return Math.abs(y - stops[page]) < 1 }),
                       "page " + (page + 1) + " starts at " + stops[page])
            }
            // The action is docked, so every page of the form can send it.
            if (row.mode === "computer") {
                var start = findChild(seek, "computerGameButton")
                verify(docked(start), "page 1")
                while (pager.currentPage < pager.pageCount) {
                    pager.pageDown()
                    verify(docked(start), "page " + pager.currentPage)
                }
            } else {
                while (pager.currentPage < pager.pageCount) pager.pageDown()
            }
            compare(pager.contentY, stops[stops.length - 1], "the last page opens on its group")
            seek.selectMode(row.mode === "challenge" ? "computer" : "challenge")
            compare(pager.contentY, 0)
        } finally {
            screenArea.height = 1600
        }
    }

    function test_modeShowsOnlyItsOwnControls_data() {
        return [
            {tag: "quick pairing", mode: "seek", rated: true, color: true, username: false, level: false},
            {tag: "challenge", mode: "challenge", rated: true, color: true, username: true, level: false},
            {tag: "link", mode: "open", rated: true, color: false, username: false, level: false},
            {tag: "computer", mode: "computer", rated: false, color: true, username: false, level: true}
        ]
    }

    function test_modeShowsOnlyItsOwnControls(data) {
        seek.selectMode(data.mode)
        compare(findChild(seek, "gameTypeControl").visible, data.rated)
        compare(findChild(seek, "colorControl").visible, data.color)
        compare(findChild(seek, "playerChallengeSection").visible, data.username)
        compare(findChild(seek, "computerSection").visible, data.level)
        var actions = ["seek", "challenge", "open", "computer"]
        for (var i = 0; i < actions.length; ++i)
            compare(primaryButton(actions[i]).visible, actions[i] === data.mode, actions[i])
    }

    function test_presetsAreLichessPoolsTheModeAccepts_data() {
        return [
            {tag: "quick pairing", mode: "seek", type: "CreateSeek",
             clocks: ["10+0", "10+5", "15+10", "30+0", "30+20"]},
            {tag: "challenge", mode: "challenge", type: "CreateChallenge",
             clocks: ["3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10", "30+0", "30+20"]},
            {tag: "link", mode: "open", type: "CreateOpenChallenge",
             clocks: ["3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10", "30+0", "30+20"]},
            {tag: "computer", mode: "computer", type: "ChallengeAi",
             clocks: ["3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10", "30+0", "30+20"]}
        ]
    }

    // Every tile must pass the same limits the backend enforces, and send the
    // unchanged minutes/increment fields.
    function test_presetsAreLichessPoolsTheModeAccepts(data) {
        seek.selectMode(data.mode)
        var grid = findChild(seek, "timeControlGrid")
        compare(grid.presets.map(function(p) { return p.minutes + "+" + p.increment }), data.clocks)
        verify(!findChild(seek, "timeControl_1+0"))
        verify(!findChild(seek, "timeControl_2+1"))
        findChild(seek, "usernameField").text = "opponent"
        for (var i = 0; i < data.clocks.length; ++i) {
            var tile = findChild(grid, "timeControl_" + data.clocks[i])
            verify(tile && tile.visible, data.clocks[i])
            verify(tile.height >= 96 && tile.width >= 96, data.clocks[i])
            verify(waitForRendering(grid))
            mouseClick(tile, tile.width / 2, tile.height / 2)
            verify(tile.selected, data.clocks[i])
            verify(!findChild(seek, "customClockEditor").visible, data.clocks[i])
            var parts = data.clocks[i].split("+").map(Number)
            sentMessages = []
            seek.openChallengeUrls = null
            primaryButton(data.mode).clicked()
            compare(seek.formError, "", data.clocks[i])
            compare(sentMessages.length, 1, data.clocks[i])
            compare(sentMessages[0].type, data.type)
            compare(sentMessages[0].minutes, parts[0])
            compare(sentMessages[0].increment, parts[1])
            seek.cancelWaiting()
            seek.mode = data.mode
        }
    }

    function test_tilesNameTheirSpeed_data() {
        return [
            {tag: "3+0", mode: "computer", caption: "Blitz"},
            {tag: "5+3", mode: "computer", caption: "Blitz"},
            {tag: "10+0", mode: "seek", caption: "Rapid"},
            {tag: "15+10", mode: "seek", caption: "Rapid"},
            {tag: "30+0", mode: "seek", caption: "Classical"},
            {tag: "30+20", mode: "challenge", caption: "Classical"}
        ]
    }

    function test_tilesNameTheirSpeed(data) {
        seek.selectMode(data.mode)
        var tile = findChild(seek, "timeControl_" + data.tag)
        verify(tile)
        compare(tile.caption, data.caption)
        compare(tile.clock, data.tag)
    }

    function test_defaultIsTenMinuteRapidWithoutTheKeyboard() {
        var tile = findChild(seek, "timeControl_10+0")
        verify(tile.selected)
        verify(!findChild(seek, "timeControlCustom").selected)
        verify(!findChild(seek, "customClockEditor").visible)
        seek.submitSeek()
        compare(sentMessages[0], {type: "CreateSeek", request_id: sentMessages[0].request_id,
                                  minutes: 10, increment: 0, rated: false, color: "random"})
    }

    function test_customKeepsTheTypedPath() {
        var custom = findChild(seek, "timeControlCustom")
        var editor = findChild(seek, "customClockEditor")
        var minutes = findChild(seek, "minutesField")
        var increment = findChild(seek, "incrementField")
        mouseClick(custom, custom.width / 2, custom.height / 2)
        verify(custom.selected)
        verify(!findChild(seek, "timeControl_10+0").selected)
        verify(editor.visible)
        verify(minutes.height >= 96)
        verify(increment.height >= 96)
        compare(minutes.text, "10")

        minutes.text = "1"
        increment.text = "1"
        compare(custom.caption, "Bullet")
        minutes.text = "12"
        increment.text = "8"
        compare(custom.caption, "Rapid")
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].minutes, 12)
        compare(sentMessages[0].increment, 8)
    }

    function test_steppersAvoidTheKeyboardAndStayInCustom() {
        findChild(seek, "timeControlCustom").clicked()
        verify(waitForRendering(seek))
        var minutes = findChild(seek, "minutesField")
        var fewer = findChild(seek, "minutesFieldDecrease")
        var more = findChild(seek, "minutesFieldIncrease")
        verify(fewer.width >= 96 && fewer.height >= 96)
        verify(more.width >= 96 && more.height >= 96)
        minutes.text = "9"
        mouseClick(more, more.width / 2, more.height / 2)
        compare(minutes.text, "10")
        verify(!minutes.activeFocus)
        // Reaching a preset's value keeps the editor open mid-adjustment.
        verify(findChild(seek, "customClockEditor").visible)
        verify(findChild(seek, "timeControlCustom").selected)
        mouseClick(more, more.width / 2, more.height / 2)
        compare(minutes.text, "11")
        minutes.text = "22"
        more.clicked()
        compare(minutes.text, "25")
        fewer.clicked()
        compare(minutes.text, "20")
        minutes.text = "180"
        verify(!more.enabled)
        minutes.text = "0"
        verify(!fewer.enabled)

        var preset = findChild(seek, "timeControl_15+10")
        verify(waitForRendering(seek))
        mouseClick(preset, preset.width / 2, preset.height / 2)
        verify(!findChild(seek, "customClockEditor").visible)
        compare(minutes.text, "15")
        compare(findChild(seek, "incrementField").text, "10")
    }

    // Below two minutes the steps are Lichess's own (lila's custom-game
    // slider): ¼, ½, ¾, 1 and 1.5, written as Lichess writes them.
    function test_minuteStepsTakeLichessSecondsStarts() {
        findChild(seek, "timeControlCustom").clicked()
        var minutes = findChild(seek, "minutesField")
        var fewer = findChild(seek, "minutesFieldDecrease")
        var more = findChild(seek, "minutesFieldIncrease")
        minutes.text = "0"
        var shown = []
        for (var i = 0; i < 6; ++i) {
            more.clicked()
            shown.push(minutes.text)
        }
        compare(shown, ["¼", "½", "¾", "1", "1.5", "2"])
        compare(seek.clockMinutes, 2)
        fewer.clicked()
        compare(minutes.text, "1.5")
        compare(seek.clockMinutes, 1.5)
        fewer.clicked()
        compare(minutes.text, "1")
        fewer.clicked()
        compare(minutes.text, "¾")
        compare(seek.clockMinutes, 0.75)
    }

    // Each action sends a seconds start as limit_seconds with minutes 0, as
    // the backend takes it, and its summary says it as Lichess does.
    function test_aSecondsStartIsSentAsLimitSeconds_data() {
        return [
            {tag: "public seek", mode: "seek", submit: "submitSeek", type: "CreateSeek", typed: "1.5",
             seconds: 90, increment: 10, summary: "1.5+10 Rapid · Casual · Random color"},
            {tag: "direct challenge", mode: "challenge", submit: "submitChallenge", type: "CreateChallenge",
             typed: "½", seconds: 30, increment: 5, summary: "opponent · ½+5 Blitz · Casual · Random color"},
            {tag: "share link", mode: "open", submit: "submitOpenChallenge", type: "CreateOpenChallenge",
             typed: ".75", seconds: 45, increment: 4, summary: "¾+4 Blitz · Casual"},
            {tag: "computer", mode: "computer", submit: "submitComputerGame", type: "ChallengeAi",
             typed: "0.25", seconds: 15, increment: 5}
        ]
    }

    function test_aSecondsStartIsSentAsLimitSeconds(data) {
        seek.selectMode(data.mode)
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = data.typed
        findChild(seek, "incrementField").text = String(data.increment)
        findChild(seek, "usernameField").text = "opponent"
        seek[data.submit]()
        compare(seek.formError, "")
        compare(sentMessages.length, 1)
        var sent = sentMessages[0]
        compare(sent.type, data.type)
        compare(sent.minutes, 0)
        compare(sent.limit_seconds, data.seconds)
        compare(sent.increment, data.increment)
        if (data.summary) compare(seek.matchSummary, data.summary)
        seek.cancelWaiting()
    }

    // Any other part of a minute is no start Lichess takes.
    function test_aFractionLichessDoesNotTakeSaysSo_data() {
        return [{tag: "2.5", typed: "2.5"}, {tag: "0.3", typed: "0.3"}, {tag: "1,5", typed: "1,5"}]
    }

    function test_aFractionLichessDoesNotTakeSaysSo(data) {
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "opponent"
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = data.typed
        findChild(seek, "incrementField").text = "5"
        seek.submitChallenge()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Minutes must be whole, or ¼, ½, ¾ or 1.5.")
    }

    // The next visit shows a seconds start as it was left.
    function test_aSecondsStartIsRemembered() {
        seek.selectMode("challenge")
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = "½"
        findChild(seek, "incrementField").text = "5"
        compare(SeekMemory.recall().minutes, 0.5)
        var next = openAgain()
        compare(findChild(next, "minutesField").text, "½")
        compare(next.clockMinutes, 0.5)
        verify(findChild(next, "timeControlCustom").selected)
        compare(findChild(next, "timeControlCustom").caption, "Blitz")
    }

    // Every Lichess form stops increments at 180 s (lila HookConfig).
    function test_incrementStepperStopsAtTheModeLimit_data() {
        return [{tag: "quick pairing", mode: "seek", limit: 180},
                {tag: "challenge", mode: "challenge", limit: 180},
                {tag: "share link", mode: "open", limit: 180},
                {tag: "computer", mode: "computer", limit: 180}]
    }

    function test_incrementStepperStopsAtTheModeLimit(data) {
        seek.selectMode(data.mode)
        findChild(seek, "timeControlCustom").clicked()
        var increment = findChild(seek, "incrementField")
        var more = findChild(seek, "incrementFieldIncrease")
        increment.text = "45"
        while (more.enabled) more.clicked()
        compare(increment.text, String(data.limit))
    }

    function test_tooFastClockForMatchmakingShowsAsCustom() {
        seek.selectMode("computer")
        findChild(seek, "timeControl_3+0").clicked()
        seek.selectMode("seek")
        verify(findChild(seek, "timeControlCustom").selected)
        compare(findChild(seek, "timeControlCustom").caption, "Blitz")
        verify(findChild(seek, "customClockEditor").visible)
        seek.submitSeek()
        compare(sentMessages.length, 0)
        verify(seek.formError.indexOf("Rapid or slower") >= 0)
    }

    function test_invalidTimeNeverLeavesTheDevice() {
        findChild(seek, "minutesField").text = "ten"
        seek.submitSeek()
        compare(sentMessages.length, 0)
        compare(seek.pendingAction, "")
        compare(seek.formError, "Minutes must be a whole number.")

        findChild(seek, "minutesField").text = "0"
        findChild(seek, "incrementField").text = "0"
        seek.submitSeek()
        compare(sentMessages.length, 0)
        verify(seek.formError.length > 0)
    }

    // Lichess's seek, challenge and computer forms all take increments up
    // to 180 s (lila SetupForm.api.clockMapping), so a rematch of a 10+120
    // game, say, is not turned down here.
    function test_incrementLimitMatchesLichess_data() {
        return [
            {tag: "public seek", mode: "seek", submit: "submitSeek", type: "CreateSeek"},
            {tag: "direct challenge", mode: "challenge", submit: "submitChallenge", type: "CreateChallenge"},
            {tag: "share link", mode: "open", submit: "submitOpenChallenge", type: "CreateOpenChallenge"},
            {tag: "computer", mode: "computer", submit: "submitComputerGame", type: "ChallengeAi"}
        ]
    }

    function test_incrementLimitMatchesLichess(data) {
        seek.selectMode(data.mode)
        findChild(seek, "minutesField").text = "10"
        findChild(seek, "usernameField").text = "opponent"
        findChild(seek, "incrementField").text = "181"
        seek[data.submit]()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Increment must be between 0 and 180.")

        findChild(seek, "incrementField").text = "180"
        seek[data.submit]()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, data.type)
        compare(sentMessages[0].increment, 180)
    }

    function test_clockMinimumMatchesTheChosenAction_data() {
        return [
            {tag: "public seek", mode: "seek", button: "findOpponentButton", type: "CreateSeek",
             minutes: 0, below: 11, valid: 12, speed: "Rapid"},
            {tag: "direct challenge", mode: "challenge", button: "challengePlayerButton", type: "CreateChallenge",
             minutes: 1, below: 2, valid: 3, speed: "Blitz"},
            {tag: "share link", mode: "open", button: "openChallengeButton", type: "CreateOpenChallenge",
             minutes: 2, below: 1, valid: 2, speed: "Blitz"},
            {tag: "computer", mode: "computer", button: "computerGameButton", type: "ChallengeAi",
             minutes: 0, below: 4, valid: 5, speed: "Blitz"}
        ]
    }

    function test_clockMinimumMatchesTheChosenAction(data) {
        var pager = findChild(seek, "seekFlickable")
        var button = findChild(seek, data.button)
        var error = findChild(seek, "seekErrorText")
        var increment = findChild(seek, "incrementField")
        // Docked actions never page; the error must leave them whole too.
        function revealButton() {
            tryVerify(function() { return docked(button) })
        }
        seek.selectMode(data.mode)
        findChild(seek, "minutesField").text = String(data.minutes)
        findChild(seek, "usernameField").text = "opponent"
        increment.text = String(data.below)
        verify(waitForRendering(seek))
        revealButton()
        var before = requestSequence
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentMessages.length, 0)
        compare(requestSequence, before)
        compare(seek.pendingAction, "")
        verify(error.visible && error.text.indexOf(data.speed + " or slower") >= 0)
        verify(!error.truncated)

        increment.text = String(data.valid)
        verify(!error.visible)
        revealButton()
        mouseClick(button, button.width / 2, button.height / 2)
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, data.type)
        compare(sentMessages[0].minutes, data.minutes)
        compare(sentMessages[0].increment, data.valid)
    }

    function test_challengeRequiresAUsername() {
        var pager = findChild(seek, "seekFlickable")
        var error = findChild(seek, "seekErrorText")
        var send = findChild(seek, "challengePlayerButton")
        seek.selectMode("challenge")
        verify(waitForRendering(seek))
        var offset = pager.contentY

        seek.submitChallenge()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Enter the Lichess username you want to challenge.")
        tryVerify(function() { return error.visible && error.y >= pager.y + pager.height })
        verify(error.y + error.height <= seek.height)
        compare(pager.contentY, offset)
        verify(waitForRendering(seek))
        // The message reads as feedback on the action right below it.
        verify(docked(send))
        var gap = send.mapToItem(seek, 0, 0).y - (error.y + error.height)
        verify(gap >= 0 && gap <= 96, "gap " + gap)

        var username = findChild(seek, "usernameField")
        username.forceActiveFocus()
        verify(seek.keyboardActive)
        username.text = "opponent"
        verify(!error.visible)
        seek.submitChallenge()
        verify(!seek.keyboardActive)
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "CreateChallenge")
        compare(sentMessages[0].username, "opponent")
    }

    function test_submittingAnActionShowsItsForm() {
        compare(seek.mode, "seek")
        findChild(seek, "usernameField").text = "x"
        seek.submitChallenge()
        compare(seek.mode, "challenge")
        verify(seek.formError.indexOf("username") >= 0)
        verify(findChild(seek, "challengePlayerButton").visible)

        seek.submitComputerGame()
        compare(seek.mode, "computer")
        compare(sentMessages[0].type, "ChallengeAi")
    }

    function test_switchingModesClearsTheOtherActionsError() {
        seek.selectMode("challenge")
        seek.submitChallenge()
        verify(seek.formError.length > 0)
        seek.selectMode("computer")
        compare(seek.formError, "")
    }

    function test_pendingRequestBlocksDuplicateSubmissionsAndRecovers() {
        seek.submitSeek()
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(seek.pendingAction, "seek")
        compare(findChild(seek, "findOpponentButton").enabled, false)

        seek.handleMessage({type: "SeekFailed", request_id: sentMessages[0].request_id,
                            message: "Rate limited"})
        compare(seek.pendingAction, "")
        compare(seek.formError, "Rate limited")
        compare(findChild(seek, "findOpponentButton").enabled, true)
    }

    function test_waitingPanelSummarizesTheRequest_data() {
        return [
            {tag: "seek", direct: false, title: "Quick pairing",
             summary: "15+10 Rapid · Rated · Black", status: "Waiting for an opponent…"},
            {tag: "challenge", direct: true, title: "Challenge",
             summary: "Friend_1 · 15+10 Rapid · Rated · Black", status: "Challenge sent, waiting for a reply…"}
        ]
    }

    function test_waitingPanelSummarizesTheRequest(data) {
        var panel = findChild(seek, "matchStatusPanel")
        verify(!panel.visible)
        findChild(seek, "timeControl_15+10").clicked()
        seek.rated = true
        seek.selectedColor = "black"
        findChild(seek, "usernameField").text = "Friend_1"
        if (data.direct) seek.submitChallenge()
        else seek.submitSeek()
        verify(panel.visible)
        verify(!findChild(seek, "seekModePicker").visible)
        verify(!findChild(seek, "timeControlGrid").visible)
        compare(panel.title, data.title)
        compare(findChild(panel, "matchSummary").text, data.summary)
        seek.handleMessage({type: data.direct ? "ChallengeCreated" : "SeekCreated",
                            game_id: "pending", request_id: seek.matchRequestId})
        compare(findChild(panel, "matchStatusText").text, data.status)
        compare(findChild(panel, "seekWaitingHint").visible, !data.direct)
        compare(findChild(panel, "stopWaitingHint").visible, data.direct)
        verify(inPage(findChild(seek, "cancelMatchButton")))
    }

    function test_endedSeekCanStartAgain() {
        seek.seekEnded = true
        verify(findChild(seek, "seekEndedNotice").visible)
        compare(findChild(seek, "matchStatusText").text, "Search ended")
        findChild(seek, "findOpponentButton").clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "CreateSeek")
        verify(!seek.seekEnded)
    }

    function test_openChallengeReplyClearsPendingAndShowsLinks() {
        seek.submitOpenChallenge()
        compare(seek.pendingAction, "open")
        seek.selectMode("computer")
        seek.handleMessage({
            type: "OpenChallengeCreated",
            request_id: sentMessages[0].request_id,
            url: "https://lichess.org/open",
            url_white: "https://lichess.org/white",
            url_black: "https://lichess.org/black"
        })
        compare(seek.pendingAction, "")
        compare(seek.formError, "")
        compare(seek.mode, "open")
        compare(seek.openChallengeUrls.url_white, "https://lichess.org/white")
        compare(findChild(seek, "openChallengeUrl").text, "https://lichess.org/open")
        compare(findChild(seek, "openChallengeSummary").text, "10+0 Rapid · Casual")
        verify(!findChild(seek, "openChallengeQr").visible)
        verify(!findChild(seek, "timeControlGrid").visible)
        verify(!findChild(seek, "openChallengeButton").visible)
        findChild(seek, "openChallengeSide").selected("black")
        compare(findChild(seek, "openChallengeUrl").text, "https://lichess.org/black")
    }

    // A friend may open the link while a quick pairing or a challenge is still
    // pending. Their game opens, and what was pending is called off.
    function test_aLinkJoinedWhileAnotherGameIsPendingOpens_data() {
        return [{tag: "seek waiting", pending: "seek"}, {tag: "challenge awaited", pending: "challenge"},
                {tag: "unplayable on the tablet", pending: "seek", unsupported: true}]
    }

    function test_aLinkJoinedWhileAnotherGameIsPendingOpens(data) {
        var opened = []
        seek.openGame = function(gameId) { opened.push(gameId) }
        seek.selectMode("open")
        seek.submitOpenChallenge()
        seek.handleMessage({type: "OpenChallengeCreated", request_id: seek.matchRequestId, game_id: "link1",
                            url: "https://lichess.org/link1", url_white: "https://lichess.org/link1?color=white",
                            url_black: "https://lichess.org/link1?color=black"})
        if (data.pending === "seek") {
            seek.selectMode("seek")
            seek.submitSeek()
            seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
            verify(seek.waiting)
        } else {
            seek.selectMode("player")
            findChild(seek, "usernameField").text = "friend"
            seek.submitChallenge()
            seek.handleMessage({type: "ChallengeCreated", request_id: seek.matchRequestId, game_id: "direct1"})
            verify(seek.trackingDirectChallenge)
        }
        var pendingId = seek.matchRequestId
        verify(pendingId > 0)
        seek.handleMessage({type: "GameStarted", game_id: "link1", board_supported: !data.unsupported,
                            from_realtime_lobby: false, rated: false})
        seek.openGame = function() {}
        if (data.unsupported) {
            compare(opened, [])
            verify(seek.waiting, "a game the tablet cannot play does not end the search")
            return
        }
        compare(opened, ["link1"], "the game the friend joined opens")
        compare(sentMessages[sentMessages.length - 1], {type: "CancelMatch", request_id: pendingId})
        compare(seek.pendingAction, "")
        verify(!seek.waiting && !seek.trackingDirectChallenge)
    }

    function test_computerLevelIsValidatedBeforeSending() {
        seek.computerLevel = 9
        seek.submitComputerGame()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Computer level must be a whole number from 1 to 8.")

        var levels = findChild(seek, "computerLevelControl")
        verify(levels.visible)
        verify(levels.width / 8 >= 96 && levels.height >= 96)
        tap(levels, 7.5 / 8)
        compare(seek.computerLevel, 8)
        seek.selectedColor = "black"
        seek.submitComputerGame()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "ChallengeAi")
        compare(sentMessages[0].level, 8)
        compare(sentMessages[0].color, "black")
    }

    // The game-starting action keeps one place: every mode, the custom clock
    // editor, an error, and an ended search leave it where it was.
    function test_primaryActionHasOnePlace() {
        verify(waitForRendering(seek))
        var pager = findChild(seek, "seekFlickable")
        var place = findChild(seek, "findOpponentButton").mapToItem(seek, 0, 0).y
        var modes = ["seek", "challenge", "open", "computer"]
        for (var i = 0; i < modes.length; ++i) {
            seek.selectMode(modes[i])
            var button = primaryButton(modes[i])
            verify(docked(button), modes[i])
            compare(button.mapToItem(seek, 0, 0).y, place, modes[i])
            compare(button.width, pager.width, modes[i])
            verify(button.highlighted, modes[i])
            findChild(seek, "timeControlCustom").clicked()
            verify(findChild(seek, "customClockEditor").visible, modes[i])
            compare(button.mapToItem(seek, 0, 0).y, place, modes[i] + " with custom clock")
            seek.customClock = false
        }

        seek.selectMode("challenge")
        seek.submitChallenge()
        verify(findChild(seek, "seekErrorText").visible)
        verify(docked(primaryButton("challenge")))
        compare(primaryButton("challenge").mapToItem(seek, 0, 0).y, place, "with an error")

        seek.selectMode("seek")
        seek.seekEnded = true
        var again = findChild(seek, "findOpponentButton")
        compare(again.text, "Search again")
        verify(docked(again))
        compare(again.mapToItem(seek, 0, 0).y, place, "search again")
        // Status actions stay with their status, away from the docked spot.
        verify(inPage(findChild(seek, "editSeekSetupButton")))
    }

    // A status or a link replaces the action, so no empty dock holds space.
    function test_dockEmptiesForStatusAndLink() {
        var dock = findChild(seek, "seekActionDock")
        verify(dock.visible)
        seek.submitSeek()
        verify(!dock.visible)
        verify(inPage(findChild(seek, "cancelMatchButton")))
        seek.cancelWaiting()
        verify(dock.visible)

        seek.selectMode("open")
        seek.submitOpenChallenge()
        verify(dock.visible)
        compare(findChild(seek, "openChallengeButton").text, "Creating link…")
        seek.handleMessage({type: "OpenChallengeCreated", request_id: seek.matchRequestId,
                            game_id: "link", url: "https://lichess.org/link",
                            url_white: "https://lichess.org/link?color=white",
                            url_black: "https://lichess.org/link?color=black"})
        verify(!dock.visible)
        seek.handleMessage({type: "GameStarted", game_id: "link", board_supported: false})
        var error = findChild(seek, "seekErrorText")
        verify(error.visible)
        var pager = findChild(seek, "seekFlickable")
        verify(error.y >= pager.y + pager.height)
        verify(error.y + error.height <= screenBottom(seek))
    }

    // setupRetryInView() reads the pager's visible page. A group that the
    // page's bottom edge would cut is hidden from its top, so an item inside
    // it is not in view even though it ends above pageHeight.
    function test_retryCutByThePageEdgeIsRevealed() {
        var pager = findChild(seek, "seekFlickable")
        var grid = findChild(seek, "timeControlGrid")
        var column = findChild(seek, "timeControlSection").parent
        findChild(seek, "timeControlCustom").clicked()
        // Settle the form once; below, only the canvas height changes.
        verify(waitForRendering(seek))
        try {
            var cut = false
            for (var height = 1500; height >= 700 && !cut; height -= 10) {
                screenArea.height = height
                pager.moveTo(0)
                var bottom = grid.mapToItem(column, 0, 0).y + grid.height
                cut =pager.pageCount > 1 && bottom <= pager.pageHeight && bottom > pager.visiblePageHeight
            }
            verify(cut, "no canvas cuts the time-control group below its tiles")
            verify(waitForRendering(seek))
            verify(!inPage(grid))
            verify(!seek.setupRetryInView(grid))
            verify(seek.setupRetryInView(findChild(seek, "findOpponentButton")))

            seek.showSetupError("Choose a clock again.", grid, true)
            tryVerify(function() { return inPage(grid) })
            verify(seek.setupRetryInView(grid))
            verify(docked(findChild(seek, "findOpponentButton")))
        } finally {
            screenArea.height = 1600
        }
    }

    function test_formMistakeTurnsToTheFieldToFix_data() {
        return [
            {tag: "missing username", mode: "challenge", target: "playerChallengeSection"},
            {tag: "too fast for matchmaking", mode: "seek", clock: [3, 0], target: "customClockEditor"},
            {tag: "too fast for the computer", mode: "computer", clock: [1, 0], target: "customClockEditor"},
            {tag: "computer level", mode: "computer", level: 0, target: "computerSection"}
        ]
    }

    // On a canvas that pages, the docked action stays in view, and a form
    // mistake turns to the page with what needs fixing.
    function test_formMistakeTurnsToTheFieldToFix(data) {
        var pager = findChild(seek, "seekFlickable")
        var target = findChild(seek, data.target)
        seek.selectMode(data.mode)
        if (data.clock) {
            findChild(seek, "timeControlCustom").clicked()
            findChild(seek, "minutesField").text = String(data.clock[0])
            findChild(seek, "incrementField").text = String(data.clock[1])
        }
        if (data.level !== undefined) seek.computerLevel = data.level
        // Short enough that the field to fix starts off the first page now
        // that the top bar holds the header and Back (about 230 px freed).
        screenArea.height = 670
        try {
            verify(waitForRendering(seek))
            pager.moveTo(0)
            verify(pager.pageCount > 1)
            verify(!inPage(target), "starts on another page")
            var action = primaryButton(data.mode)
            verify(docked(action))
            mouseClick(action, action.width / 2, action.height / 2)
            verify(findChild(seek, "seekErrorText").visible)
            tryVerify(function() { return inPage(target) })
            verify(docked(action))
            compare(sentMessages.length, 0)
        } finally {
            screenArea.height = 1600
        }
    }

    Component {
        id: nextVisit
        SeekScreen {
            backendSender: function(message) { testCase.sentMessages.push(message) }
            nextRequestId: function() { return ++testCase.requestSequence }
            navigateTo: function() {}
        }
    }

    // The Loader creates a new screen on every visit, as this does.
    function openAgain() {
        var screen = createTemporaryObject(nextVisit, screenArea)
        verify(screen)
        verify(waitForRendering(screen))
        return screen
    }

    // Positioners lay out before the next frame; tap what is drawn.
    function tap(item, xFraction) {
        verify(item && item.visible)
        waitForRendering(item, 200)
        mouseClick(item, item.width * (xFraction === undefined ? 0.5 : xFraction), item.height / 2)
    }

    // A tile's checked state, which assistive readers announce, is the
    // selection's and not the tile's own toggle: tapping one tile and then
    // another leaves only the second checked.
    function test_onlyTheChosenTimeTileReadsAsChecked() {
        seek.selectMode("challenge")
        verify(waitForRendering(seek))
        var first = findChild(seek, "timeControl_3+2")
        var second = findChild(seek, "timeControl_5+0")
        tap(first)
        verify(first.selected && first.checked)
        tap(second)
        verify(second.selected && second.checked)
        verify(!first.selected)
        verify(!first.checked, "the first tile let go of its check")
        // Tapping the chosen tile again keeps it chosen, and checked.
        tap(second)
        verify(second.selected)
        verify(second.checked, "a second tap is no toggle")
    }

    function test_nextVisitOpensTheLastSetup_data() {
        return [
            {tag: "computer", mode: "computer", clock: "5+3", level: 6, color: "black",
             button: "computerGameButton", type: "ChallengeAi"},
            {tag: "challenge", mode: "challenge", clock: "3+2", rated: true, color: "white",
             username: "Friend_1", button: "challengePlayerButton", type: "CreateChallenge"},
            {tag: "link", mode: "open", clock: "15+10", rated: true,
             button: "openChallengeButton", type: "CreateOpenChallenge"},
            {tag: "quick pairing with a custom clock", mode: "seek", custom: [12, 8], color: "black",
             button: "findOpponentButton", type: "CreateSeek"}
        ]
    }

    function test_nextVisitOpensTheLastSetup(data) {
        verify(waitForRendering(seek))
        tap(findChild(seek, "seekMode_" + data.mode))
        if (data.clock) tap(findChild(seek, "timeControl_" + data.clock))
        if (data.custom) {
            tap(findChild(seek, "timeControlCustom"))
            findChild(seek, "minutesField").text = String(data.custom[0])
            findChild(seek, "incrementField").text = String(data.custom[1])
        }
        if (data.level) tap(findChild(seek, "computerLevelControl"), (data.level - 0.5) / 8)
        if (data.rated) tap(findChild(seek, "gameTypeControl"), 3 / 4)
        if (data.color) seek.selectedColor = data.color
        if (data.username) findChild(seek, "usernameField").text = data.username

        var next = openAgain()
        compare(next.mode, data.mode)
        verify(findChild(next, "seekMode_" + data.mode).current)
        var editor = findChild(next, "customClockEditor")
        if (data.clock) {
            verify(findChild(next, "timeControl_" + data.clock).selected)
            verify(!editor.visible)
        } else {
            verify(findChild(next, "timeControlCustom").selected)
            verify(editor.visible)
            compare(findChild(next, "minutesField").text, String(data.custom[0]))
            compare(findChild(next, "incrementField").text, String(data.custom[1]))
        }
        compare(next.rated, data.rated === true)
        compare(next.selectedColor, data.color || "random")
        compare(next.computerLevel, data.level || 3)
        compare(findChild(next, "usernameField").text, data.username || "")

        // The restored setup is what the next visit sends.
        sentMessages = []
        var action = findChild(next, data.button)
        verify(docked(action, next))
        action.clicked()
        compare(next.formError, "")
        compare(sentMessages.length, 1)
        var sent = sentMessages[0]
        compare(sent.type, data.type)
        var clock = data.clock ? data.clock.split("+").map(Number) : data.custom
        compare(sent.minutes, clock[0])
        compare(sent.increment, clock[1])
        if (data.type !== "ChallengeAi") compare(sent.rated, data.rated === true)
        if (data.type !== "CreateOpenChallenge") compare(sent.color, data.color || "random")
        if (data.level) compare(sent.level, data.level)
        if (data.username) compare(sent.username, data.username)
        next.cancelWaiting()
    }

    function test_freshSessionOpensTheDefaults() {
        seek.selectMode("computer")
        findChild(seek, "timeControl_3+0").clicked()
        seek.selectedColor = "white"
        SeekMemory.reset()

        var next = openAgain()
        compare(next.mode, "seek")
        verify(findChild(next, "timeControl_10+0").selected)
        verify(!findChild(next, "customClockEditor").visible)
        compare(next.rated, false)
        compare(next.selectedColor, "random")
        compare(next.computerLevel, 3)
        compare(findChild(next, "usernameField").text, "")
    }

    function test_unusableMemoryKeepsTheDefaults() {
        SeekMemory.remember({mode: "bullet", minutes: 999, increment: 2, customClock: "yes",
                             rated: "true", color: "green", computerLevel: 9, username: 42})
        var next = openAgain()
        compare(next.mode, "seek")
        verify(findChild(next, "timeControl_10+0").selected)
        compare(next.customClock, false)
        compare(next.rated, false)
        compare(next.selectedColor, "random")
        compare(next.computerLevel, 3)
        compare(findChild(next, "usernameField").text, "")
    }

    // Leaving mid-entry keeps the last whole clock rather than the typo.
    function test_halfTypedClockKeepsTheLastWholeValue() {
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = "12"
        findChild(seek, "incrementField").text = "8"
        findChild(seek, "minutesField").text = "1x"
        var next = openAgain()
        verify(findChild(next, "timeControlCustom").selected)
        compare(findChild(next, "minutesField").text, "12")
        compare(findChild(next, "incrementField").text, "8")
    }

    // Errors and requests belong to the visit that made them.
    function test_nextVisitForgetsTheLastRequest() {
        seek.selectMode("challenge")
        seek.submitChallenge()
        verify(seek.formError.length > 0)
        var next = openAgain()
        compare(next.mode, "challenge")
        compare(next.formError, "")
        compare(next.pendingAction, "")
        verify(next.showingSetup)
        verify(!findChild(next, "seekErrorText").visible)
    }

    // --- Correspondence: days per move instead of a clock ---

    function chooseDays(screen) {
        screen = screen || seek
        var tile = findChild(screen, "timeControlDays")
        tap(tile)
        verify(screen.correspondence)
        return tile
    }

    function test_daysTileOnlyWhereTheActionTakesDays_data() {
        return [
            {tag: "quick pairing", mode: "seek", offered: true, inline: true},
            {tag: "challenge", mode: "challenge", offered: true},
            {tag: "computer", mode: "computer", offered: true},
            {tag: "link", mode: "open", offered: false}
        ]
    }

    // The grid's last choice, named like the other tiles: the choice large,
    // its speed underneath. Quick pairing's six tiles run four across, and
    // Days fills the rest of their second row beside Custom; the other
    // modes' last row is full, and Days takes a row of its own below it.
    function test_daysTileOnlyWhereTheActionTakesDays(data) {
        seek.selectMode(data.mode)
        verify(waitForRendering(seek))
        var grid = findChild(seek, "timeControlGrid")
        var tile = findChild(grid, "timeControlDays")
        compare(tile.visible, data.offered)
        // The grid is as tall as its rows of tiles, so nothing under it covers the last row.
        var tiles = []
        var findTiles = function(item) {
            for (var c = 0; c < item.children.length; ++c) {
                var child = item.children[c]
                if (child.visible && /^timeControl(_|Custom$|Days$)/.test(child.objectName)) tiles.push(child)
                else findTiles(child)
            }
        }
        findTiles(grid)
        compare(tiles.length, grid.presets.length + 1 + (data.offered ? 1 : 0))
        var lowest = 0
        for (var t = 0; t < tiles.length; ++t) lowest = Math.max(lowest, tiles[t].mapToItem(grid, 0, tiles[t].height).y)
        fuzzyCompare(grid.height, lowest, 0.5)
        if (!data.offered) return
        verify(inPage(tile))
        compare(tile.clock, "Days")
        compare(tile.caption, "Correspondence")
        verify(tile.height >= 96)
        var custom = findChild(grid, "timeControlCustom")
        var customAt = custom.mapToItem(grid, 0, 0)
        var at = tile.mapToItem(grid, 0, 0)
        if (data.inline) {
            compare(grid.columns, 4)
            compare(at.y, customAt.y)
            verify(at.x >= customAt.x + custom.width, "beside Custom")
            fuzzyCompare(at.x + tile.width, grid.rowWidth, 0.5)
            verify(tile.width >= custom.width * 2, "fills the row: " + tile.width)
        } else {
            verify(at.y >= customAt.y + custom.height)
            compare(at.x, 0)
            verify(tile.width >= grid.width - grid.columns, "spans the grid: " + tile.width)
        }
        var label = tile.contentItem.children[0]
        compare(label.children.length, 2)
        for (var i = 0; i < label.children.length; ++i) {
            var text = label.children[i]
            verify(!text.truncated, text.text)
            verify(text.font.pixelSize >= 30, text.text)
            compare(text.font.family, theme.fontFamily)
        }
        verify(!tile.selected)
    }

    // Days chosen for a challenge give way to the clock in Link or QR code,
    // whose request takes a clock only, and come back with the challenge.
    function test_linkKeepsTheClockWhileDaysAreChosen() {
        seek.selectMode("challenge")
        chooseDays()
        seek.selectMode("open")
        verify(!findChild(seek, "timeControlDays").visible)
        verify(findChild(seek, "timeControl_10+0").selected)
        verify(!findChild(seek, "correspondenceEditor").visible)
        seek.submitOpenChallenge()
        compare(sentMessages.length, 1)
        compare(sentMessages[0], {type: "CreateOpenChallenge", request_id: sentMessages[0].request_id,
                                  minutes: 10, increment: 0, rated: false})
        verify(!("days" in sentMessages[0]))
        seek.cancelWaiting()
        seek.selectMode("challenge")
        verify(findChild(seek, "timeControlDays").selected)
        verify(findChild(seek, "correspondenceEditor").visible)
    }

    // One stepper replaces minutes and seconds: Lichess's seven choices,
    // 96 px buttons, a large value and no keyboard.
    function test_daysReplaceTheClockSteppers() {
        var speedNote = findChild(seek, "seekSpeedNote")
        verify(speedNote.visible)
        var tile = chooseDays()
        verify(tile.selected)
        verify(!findChild(seek, "timeControlCustom").selected)
        verify(!findChild(seek, "timeControl_10+0").selected)
        verify(!findChild(seek, "customClockEditor").visible)
        // The Rapid-or-slower floor is about clocks; days have none.
        verify(!speedNote.visible)
        var editor = findChild(seek, "correspondenceEditor")
        verify(editor.visible)
        verify(waitForRendering(seek))
        verify(inPage(editor))
        var days = findChild(seek, "daysField")
        var fewer = findChild(seek, "daysFieldDecrease")
        var more = findChild(seek, "daysFieldIncrease")
        compare(days.text, "3")
        verify(fewer.width >= 96 && fewer.height >= 96)
        verify(more.width >= 96 && more.height >= 96)
        verify(days.height >= 96)
        verify(days.font.pixelSize >= 36)
        compare(days.font.family, theme.fontFamily)
        // The value is stepped, never typed: tapping it opens no keyboard.
        mouseClick(days, days.width / 2, days.height / 2)
        verify(days.readOnly)
        verify(!days.activeFocus)
        verify(!seek.keyboardActive)

        var seen = [days.text]
        while (more.enabled) {
            mouseClick(more, more.width / 2, more.height / 2)
            seen.push(days.text)
        }
        compare(seen, ["3", "5", "7", "10", "14"])
        seen = [days.text]
        while (fewer.enabled) {
            fewer.clicked()
            seen.push(days.text)
        }
        compare(seen, ["14", "10", "7", "5", "3", "2", "1"])
        verify(tile.selected)

        // A clock tile or Custom goes back to the clock; the days stay set.
        var preset = findChild(seek, "timeControl_15+10")
        tap(preset)
        verify(!seek.correspondence)
        verify(preset.selected)
        verify(!editor.visible)
        verify(speedNote.visible)
        chooseDays()
        compare(days.text, "1")
        tap(findChild(seek, "timeControlCustom"))
        verify(!seek.correspondence)
        verify(findChild(seek, "customClockEditor").visible)
        verify(!editor.visible)
    }

    function test_daysAreSentInPlaceOfTheClock_data() {
        return [
            {tag: "quick pairing", mode: "seek",
             expected: {type: "CreateSeek", days: 7, rated: true}, absent: ["minutes", "increment", "color"]},
            {tag: "challenge", mode: "challenge",
             expected: {type: "CreateChallenge", username: "Friend_1", days: 7, rated: true, color: "white"},
             absent: ["minutes", "increment"]},
            {tag: "computer", mode: "computer",
             expected: {type: "ChallengeAi", level: 3, days: 7, color: "white"}, absent: ["minutes", "increment"]}
        ]
    }

    // The API wants the clock left out with `days`, and a seek's color too.
    function test_daysAreSentInPlaceOfTheClock(data) {
        seek.selectMode(data.mode)
        seek.rated = true
        seek.selectedColor = "white"
        findChild(seek, "usernameField").text = "Friend_1"
        chooseDays()
        findChild(seek, "daysFieldIncrease").clicked()
        findChild(seek, "daysFieldIncrease").clicked()
        var action = primaryButton(data.mode)
        verify(waitForRendering(seek))
        verify(docked(action))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(seek.formError, "")
        compare(sentMessages.length, 1)
        var sent = sentMessages[0]
        compare(sent, Object.assign({request_id: sent.request_id}, data.expected))
        for (var i = 0; i < data.absent.length; ++i) verify(!(data.absent[i] in sent), data.absent[i])
    }

    // Only Lichess's own choices leave the device.
    function test_daysOutsideLichessChoicesNeverLeaveTheDevice() {
        chooseDays()
        findChild(seek, "daysField").text = "4"
        seek.submitSeek()
        compare(sentMessages.length, 0)
        compare(seek.pendingAction, "")
        compare(seek.formError, "Choose 1, 2, 3, 5, 7, 10 or 14 days per move.")
        findChild(seek, "daysField").text = "5"
        compare(seek.formError, "")
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].days, 5)
    }

    function test_correspondenceSeekLeavesTheColorToLichess_data() {
        return [
            {tag: "quick pairing", mode: "seek", color: false},
            {tag: "challenge", mode: "challenge", color: true},
            {tag: "computer", mode: "computer", color: true}
        ]
    }

    // The seek API offers a color to real-time seeks only. A challenge or a
    // computer game by correspondence still lets you pick a side.
    function test_correspondenceSeekLeavesTheColorToLichess(data) {
        seek.selectMode(data.mode)
        seek.selectedColor = "black"
        var color = findChild(seek, "colorControl")
        var note = findChild(seek, "seekColorNote")
        verify(color.visible)
        verify(!note.visible)
        chooseDays()
        compare(color.visible, data.color)
        compare(note.visible, !data.color)
        if (!data.color) {
            verify(waitForRendering(seek))
            verify(inPage(note))
            compare(note.text, "Lichess picks your color.")
            compare(note.lineCount, 1)
            verify(note.font.pixelSize >= 30)
            compare(note.font.family, theme.fontFamily)
            // Rated still applies, beside the note.
            var rated = findChild(seek, "gameTypeControl")
            verify(rated.visible)
            compare(rated.mapToItem(seek, 0, 0).y, note.mapToItem(seek, 0, 0).y)
            verify(rated.mapToItem(seek, 0, 0).x + rated.width <= note.mapToItem(seek, 0, 0).x)
        }
        // Back on a clock, the side chosen before is still there.
        tap(findChild(seek, "timeControl_10+0"))
        verify(color.visible)
        verify(!note.visible)
        compare(seek.selectedColor, "black")
    }

    // lila matches a real-time seek that chose a side only with the opposite
    // choice or a lobby pick, and keeps it out of the quick pools, so the
    // form says so.
    function test_aChosenSideSaysItCanWaitLonger() {
        var note = findChild(seek, "seekChosenColorNote")
        tap(findChild(seek, "timeControl_10+0"))
        seek.selectedColor = "random"
        verify(!note.visible)
        seek.selectedColor = "white"
        verify(note.visible)
        verify(waitForRendering(seek))
        verify(inPage(note))
        compare(note.text, "Lichess matches a chosen side only with the opposite choice or from its lobby, so the wait is often longer.")
        verify(!note.truncated)
        verify(note.font.pixelSize >= 30)
        compare(note.font.family, theme.fontFamily)
        verify(Qt.colorEqual(note.color, theme.textMuted))
        verify(note.mapToItem(seek, 0, 0).y >= findChild(seek, "gamePreferences").mapToItem(seek, 0, 0).y
               + findChild(seek, "gamePreferences").height)
        seek.selectedColor = "black"
        verify(note.visible)
        // Days leave the side to Lichess; other modes pair no strangers.
        chooseDays()
        verify(!note.visible)
        tap(findChild(seek, "timeControl_10+0"))
        verify(note.visible)
        seek.selectMode("challenge")
        verify(!note.visible)
        seek.selectMode("computer")
        verify(!note.visible)
        seek.selectMode("seek")
        verify(note.visible)
        // A search under way shows what was asked for instead of the form.
        seek.submitSeek()
        verify(!note.visible)
        seek.cancelWaiting()
        verify(note.visible)
    }

    // Lichess rates correspondence on its own; the line follows the choice.
    function test_correspondenceShowsTheCorrespondenceRating() {
        seek.speedRatings = sampleRatings
        var line = findChild(seek, "seekSpeedRating")
        var slot = findChild(seek, "seekSpeedRatingSlot")
        compare(line.text, "Your Rapid rating: 1520")
        chooseDays()
        compare(line.text, "Your Correspondence rating: 1700")
        verify(waitForRendering(seek))
        verify(inPage(line))
        verify(!line.truncated)
        seek.selectMode("challenge")
        compare(line.text, "Your Correspondence rating: 1700")
        // Links take a clock only, and computer games are unrated.
        seek.selectMode("open")
        compare(line.text, "Your Rapid rating: 1520")
        seek.selectMode("computer")
        verify(!line.visible && !slot.visible)
        seek.selectMode("seek")
        seek.speedRatings = [{speed: "correspondence", rating: 1500, provisional: true}]
        compare(line.text, "Your Correspondence rating: 1500?")
        // No correspondence rating yet: the line keeps its place, empty.
        seek.speedRatings = [{speed: "rapid", rating: 1520}]
        verify(!line.visible)
        verify(slot.visible)
    }

    function test_correspondenceFitsOnOnePage_data() {
        return [
            {tag: "quick pairing", mode: "seek"},
            {tag: "challenge", mode: "challenge"},
            {tag: "computer", mode: "computer"}
        ]
    }

    // The days stepper takes the clock steppers' place: on the Paper Pro
    // Move's 954 × 1600 screen area every mode with days chosen is one page.
    function test_correspondenceFitsOnOnePage(data) {
        var pager = findChild(seek, "seekFlickable")
        screenArea.width = 954
        try {
            seek.selectMode(data.mode)
            seek.speedRatings = sampleRatings
            chooseDays()
            verify(waitForRendering(seek))
            compare(pager.pageCount, 1)
            verify(!findChild(pager, "pageBar").visible)
            verify(docked(primaryButton(data.mode)))
            verify(inPage(findChild(seek, "timeControlGrid")))
            verify(inPage(findChild(seek, "correspondenceEditor")))
            verify(inPage(findChild(seek, "gamePreferences")))
            if (data.mode !== "computer") verify(inPage(findChild(seek, "seekSpeedRating")))
            if (data.mode === "challenge") verify(inPage(findChild(seek, "playerChallengeSection")))
            if (data.mode === "computer") verify(inPage(findChild(seek, "computerSection")))
        } finally {
            screenArea.width = 960
        }
    }

    // A correspondence seek is posted once and stays open on Lichess, so
    // New game never waits for an opponent: it goes Home, which says so.
    function test_correspondenceSeekGoesHomeInsteadOfWaiting() {
        var navigated = []
        seek.navigateTo = function(screen) { navigated.push(screen) }
        try {
            seek.rated = true
            chooseDays()
            findChild(seek, "daysFieldIncrease").clicked()
            seek.submitSeek()
            compare(sentMessages.length, 1)
            var requestId = sentMessages[0].request_id
            // While it is sent the form stays, its action saying so.
            verify(seek.showingSetup)
            verify(!findChild(seek, "matchStatusPanel").visible)
            verify(!findChild(seek, "cancelMatchButton").visible)
            var button = findChild(seek, "findOpponentButton")
            compare(button.text, "Posting seek…")
            verify(!button.enabled)
            seek.submitSeek()
            compare(sentMessages.length, 1)

            seek.handleMessage({type: "CorrespondenceSeekPosted", request_id: requestId + 1,
                                seek_id: "other", days: 5})
            compare(navigated, [])
            compare(SeekMemory.postedSeeks(), [])
            seek.handleMessage({type: "CorrespondenceSeekPosted", request_id: requestId,
                                seek_id: "seek0001", days: 5})
            compare(navigated, ["HomeScreen.qml"])
            compare(SeekMemory.postedSeeks(), [{id: "seek0001", days: 5}])
            compare(seek.pendingAction, "")
            // Nothing is left to cancel when the screen closes.
            compare(seek.matchRequestId, 0)
            verify(!seek.waiting)
            verify(findChild(seek, "matchStatusText").text !== "Waiting for an opponent…")
        } finally {
            seek.navigateTo = function() {}
        }
    }

    // Back while a correspondence seek is sent does not cancel it: Lichess
    // may already have it, and main.qml records its answer for Home.
    function test_leavingWhileASeekIsPostedLeavesItToFinish() {
        var navigated = []
        seek.navigateTo = function(screen) { navigated.push(screen) }
        try {
            chooseDays()
            seek.submitSeek()
            compare(sentMessages.length, 1)
            var requestId = sentMessages[0].request_id
            seek.navigateBack()
            compare(navigated, ["HomeScreen.qml"])
            compare(sentMessages.length, 1)
            compare(SeekMemory.recordPostedSeek(requestId, "seek0002", 3), true)
            compare(SeekMemory.postedSeeks(), [{id: "seek0002", days: 3}])
            // Taken once: a repeated answer records nothing more.
            compare(SeekMemory.recordPostedSeek(requestId, "seek0003", 3), false)
        } finally {
            seek.navigateTo = function() {}
        }
    }

    function test_aSeekStillBeingPostedHoldsBackEveryNewGame_data() {
        return [
            {tag: "quick pairing", mode: "seek"},
            {tag: "challenge", mode: "challenge"},
            {tag: "link", mode: "open"},
            {tag: "computer", mode: "computer"}
        ]
    }

    // Lichess takes no other game while a correspondence seek from an
    // earlier New game is still sent, so New game says so instead of
    // sending a request that fails with a generic reason.
    function test_aSeekStillBeingPostedHoldsBackEveryNewGame(data) {
        SeekMemory.rememberPostingSeek(9077, 3)
        seek.selectMode(data.mode)
        tap(findChild(seek, "timeControl_10+0"))
        findChild(seek, "usernameField").text = "Friend_1"
        var submit = {seek: seek.submitSeek, challenge: seek.submitChallenge,
                      open: seek.submitOpenChallenge, computer: seek.submitComputerGame}[data.mode]
        submit()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Your correspondence seek is still being posted. Try again in a moment.")
        compare(seek.pendingAction, "")
        // Once it is answered, the same tap goes through.
        SeekMemory.takePostingSeek(9077)
        submit()
        compare(sentMessages.length, 1)
    }

    // The backend gives up on the POST after 20 s; an entry far older has no
    // answer coming and must not hold New game back.
    function test_aLongUnansweredPostStopsHoldingBackNewGames() {
        SeekMemory.rememberPostingSeek(9078, 3, Date.now() - 60000)
        tap(findChild(seek, "timeControl_10+0"))
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "CreateSeek")
        verify(!SeekMemory.hasPostingSeek())
    }

    // The lifetime runs on the wall clock, which can jump forward while a
    // post is out: the post stops holding New game back, but its late
    // answer still names the seek on Home.
    function test_aPostPastItsLifetimeStillRecordsItsAnswer() {
        SeekMemory.rememberPostingSeek(9079, 5, Date.now() - 60000)
        verify(!SeekMemory.hasPostingSeek())
        compare(SeekMemory.recordPostedSeek(9079, "late0005", 5), true)
        compare(SeekMemory.postedSeeks(), [{id: "late0005", days: 5}])
    }

    // A clock set back while a post is out leaves its age unknown: it stops
    // holding New game back rather than holding until the clock catches up,
    // and its answer still records.
    function test_aClockSetBackReleasesTheHold() {
        var now = Date.now()
        SeekMemory.rememberPostingSeek(9080, 3, now + 3600000)
        verify(!SeekMemory.hasPostingSeek(now))
        compare(SeekMemory.takePostingSeek(9080), {requestId: 9080, days: 3})
    }

    // An expired post never holds again, even once the clock is set back
    // to before its lifetime ran out.
    function test_anExpiredPostStaysExpiredAfterTheClockGoesBack() {
        var now = Date.now()
        SeekMemory.rememberPostingSeek(9084, 3, now)
        verify(SeekMemory.hasPostingSeek(now + 1000))
        verify(!SeekMemory.hasPostingSeek(now + SeekMemory.postingLifetimeMs))
        verify(!SeekMemory.hasPostingSeek(now + 1000))
        verify(!SeekMemory.hasPostingSeek(now - 3600000))
    }

    // Posts kept for a late answer are few: the oldest go first.
    function test_unansweredPostsKeptForTheirAnswerAreBounded() {
        for (var i = 0; i < SeekMemory.postingLimit + 4; ++i) SeekMemory.rememberPostingSeek(9100 + i, 3, 0)
        compare(SeekMemory.posting.length, SeekMemory.postingLimit)
        compare(SeekMemory.takePostingSeek(9100), null)
        compare(SeekMemory.takePostingSeek(9100 + SeekMemory.postingLimit + 3), {requestId: 9100 + SeekMemory.postingLimit + 3, days: 3})
    }

    function test_theHoldsMessageGoesOnceThePostIsAnswered_data() {
        return [
            {tag: "posted", answer: {type: "CorrespondenceSeekPosted", request_id: 9081, seek_id: "seek9081", days: 3}},
            {tag: "failed", answer: {type: "SeekFailed", request_id: 9081, message: "Too many seeks."}}
        ]
    }

    // "Still being posted" stops being true once the post is answered;
    // main.qml has taken the answer before the screen sees it.
    function test_theHoldsMessageGoesOnceThePostIsAnswered(data) {
        SeekMemory.rememberPostingSeek(9081, 3)
        tap(findChild(seek, "timeControl_10+0"))
        seek.submitSeek()
        compare(seek.formError, seek.postHoldMessage)
        SeekMemory.takePostingSeek(9081)
        seek.handleMessage(data.answer)
        compare(seek.formError, "")
        compare(sentMessages.length, 0)
    }

    // Another post still out keeps the message; another error is not the hold's.
    function test_theHoldsMessageStaysWhileAnotherPostIsOut() {
        SeekMemory.rememberPostingSeek(9082, 3)
        SeekMemory.rememberPostingSeek(9083, 5)
        tap(findChild(seek, "timeControl_10+0"))
        seek.submitSeek()
        SeekMemory.takePostingSeek(9082)
        seek.handleMessage({type: "SeekFailed", request_id: 9082, message: "Too many seeks."})
        compare(seek.formError, seek.postHoldMessage)

        SeekMemory.takePostingSeek(9083)
        seek.formError = "Choose an opponent."
        seek.handleMessage({type: "CorrespondenceSeekPosted", request_id: 9083, seek_id: "seek9083", days: 5})
        compare(seek.formError, "Choose an opponent.")
    }

    // A real-time search still ends with the screen, as before.
    function test_leavingWhileSearchingStillCancelsTheSearch() {
        tap(findChild(seek, "timeControl_10+0"))
        seek.submitSeek()
        var requestId = sentMessages[0].request_id
        seek.navigateBack()
        compare(lastSent(), {type: "CancelMatch", request_id: requestId})
    }

    function test_correspondenceSeekFailureReturnsToItsSetup() {
        chooseDays()
        seek.submitSeek()
        seek.handleMessage({type: "SeekFailed", request_id: sentMessages[0].request_id, message: "Too many seeks"})
        compare(seek.formError, "Too many seeks")
        compare(seek.pendingAction, "")
        var button = findChild(seek, "findOpponentButton")
        compare(button.text, "Find an opponent")
        verify(button.enabled)
        verify(seek.correspondence)
        verify(findChild(seek, "correspondenceEditor").visible)
        compare(SeekMemory.postedSeeks(), [])
    }

    // A challenge by correspondence waits for the friend's answer like any
    // other, and says what was offered.
    function test_challengeByCorrespondenceWaitsForAReply() {
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        seek.rated = true
        seek.selectedColor = "black"
        chooseDays()
        findChild(seek, "daysFieldDecrease").clicked()
        findChild(seek, "daysFieldDecrease").clicked()
        seek.submitChallenge()
        var panel = findChild(seek, "matchStatusPanel")
        verify(panel.visible)
        compare(panel.title, "Challenge")
        compare(findChild(panel, "matchSummary").text, "Friend_1 · 1 day per move · Rated · Black")
        seek.handleMessage({type: "ChallengeCreated", game_id: "corr01", request_id: seek.matchRequestId})
        compare(findChild(panel, "matchStatusText").text, "Challenge sent, waiting for a reply…")
        verify(findChild(panel, "stopWaitingHint").visible)
        verify(findChild(seek, "cancelMatchButton").visible)
        // Lichess holds a correspondence challenge for two weeks and the
        // backend leaves it open: leaving only stops waiting, and Home lists
        // it with Withdraw.
        compare(findChild(panel, "stopWaitingHint").text,
                "If you stop waiting, the challenge stays on Home, where you can withdraw it.")
        compare(findChild(seek, "cancelMatchButton").text, "Stop waiting")
        // What was sent decides, not the hidden form changed since.
        seek.correspondence = false
        compare(findChild(seek, "cancelMatchButton").text, "Stop waiting")
        compare(findChild(panel, "stopWaitingHint").text,
                "If you stop waiting, the challenge stays on Home, where you can withdraw it.")
    }

    // After a lost connection the backend withdraws a real-time challenge
    // itself once Lichess can be reached; a correspondence one stays open,
    // listed on Home. Either way leaving only stops waiting. A token Lichess
    // refuses challenge reads has no such row: lichess.org shows it then,
    // while the real-time withdrawal needs no read.
    function test_aLostConnectionSaysWhatHappensToTheChallenge_data() {
        var realTime = "The challenge is withdrawn as soon as Lichess can be reached, unless your opponent accepted first."
        return [{tag: "real time", correspondence: false, hint: realTime},
                {tag: "correspondence", correspondence: true,
                 hint: "If you stop waiting, your opponent may still accept. The challenge stays on Home, where you can withdraw it."},
                {tag: "real time, challenges unreadable", correspondence: false, unreadable: true, hint: realTime},
                {tag: "correspondence, challenges unreadable", correspondence: true, unreadable: true,
                 hint: "If you stop waiting, your opponent may still accept. The challenge stays open on lichess.org, "
                     + "where you can withdraw it."}]
    }

    function test_aLostConnectionSaysWhatHappensToTheChallenge(data) {
        seek.challengeListUnreadable = !!data.unreadable
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        if (data.correspondence) chooseDays()
        else findChild(seek, "timeControl_15+10").clicked()
        seek.submitChallenge()
        var request = seek.matchRequestId
        seek.handleMessage({type: "ChallengeCreated", game_id: "lost0001", request_id: request})
        // What was sent decides, not the hidden form changed since.
        seek.correspondence = !data.correspondence
        seek.handleMessage({type: "ChallengeResolved", game_id: "lost0001", request_id: request,
                            error: "Lost the challenge connection.", connection_lost: true})
        var panel = findChild(seek, "matchStatusPanel")
        compare(findChild(panel, "matchStatusText").text, "Checking if the game started…")
        verify(findChild(panel, "stopWaitingHint").visible)
        compare(findChild(panel, "stopWaitingHint").text, data.hint)
        compare(findChild(seek, "cancelMatchButton").text, "Stop waiting")
        seek.correspondence = false
    }

    // The backend's message after a lost connection ends the wait and stays
    // as New game's error, which takes at most three lines: each fits whole
    // on every canvas, the narrowest being the 715 px column beside the
    // action on the Move turned sideways. The texts are the backend's
    // challenge_connection_lost_message, which keeps them to 100 characters.
    function test_lostConnectionMessagesFitTheError_data() {
        var messages = [
            {kind: "real time", text: "Lost the challenge connection. It is withdrawn once Lichess can be reached, "
                + "unless the game started."},
            {kind: "correspondence", text: "Lost the connection. The challenge stays open on Lichess; Home lists it, "
                + "where you can withdraw it."},
            // A token Lichess refuses challenge reads has no Home row.
            {kind: "correspondence, challenges unreadable",
             text: "Lost the connection. The challenge stays open on lichess.org, where you can withdraw it."}
        ]
        var areas = [{w: 954, h: 1600}, {w: 1404, h: 1776}, {w: 1620, h: 2064},
                     {w: 1696, h: 858}, {w: 1872, h: 1308}, {w: 2160, h: 1524}]
        var rows = []
        for (var i = 0; i < messages.length; i++) {
            for (var j = 0; j < areas.length; j++) {
                rows.push({tag: messages[i].kind + ", " + areas[j].w + "x" + areas[j].h,
                           text: messages[i].text, area: areas[j]})
            }
        }
        return rows
    }

    function test_lostConnectionMessagesFitTheError(data) {
        try {
            screenArea.width = data.area.w
            screenArea.height = data.area.h
            seek.selectMode("challenge")
            seek.formError = data.text
            verify(waitForRendering(seek))
            var error = findChild(seek, "seekErrorText")
            verify(error.visible)
            compare(error.text, data.text)
            verify(!error.truncated, "cut short at " + error.width + " px")
        } finally {
            seek.formError = ""
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // The account stream can announce the challenge's game before the
    // challenge stream's accept. Leaving then opens it: a cancel would abort
    // it, or leave it unopened once the backend has read the accept.
    function test_leavingAChallengeWhoseGameStartedOpensIt_data() {
        return [{tag: "cancel button", back: false}, {tag: "back", back: true}]
    }

    function test_leavingAChallengeWhoseGameStartedOpensIt(data) {
        var openedGames = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { openedGames.push(gameId) }
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        findChild(seek, "timeControl_15+10").clicked()
        seek.submitChallenge()
        var request = seek.matchRequestId
        seek.handleMessage({type: "ChallengeCreated", game_id: "live0001", request_id: request})
        // Another game's start says nothing about this challenge.
        seek.handleMessage({type: "GameStarted", game_id: "other001", board_supported: true})
        seek.handleMessage({type: "GameStarted", game_id: "live0001", board_supported: true})
        var sent = sentMessages.length
        if (data.back) seek.navigateBack()
        else {
            tryVerify(function() { return !findChild(seek, "queuedSendGuard").running }, 3000)
            findChild(seek, "cancelMatchButton").clicked()
        }
        compare(openedGames, ["live0001"])
        compare(sentMessages.slice(sent).filter(function(message) { return message.type === "CancelMatch" }), [])
        verify(!seek.waiting)
        // The accept that follows changes nothing.
        seek.handleMessage({type: "ChallengeResolved", game_id: "live0001", request_id: request})
        compare(openedGames, ["live0001"])
        seek.openGame = openGame
    }

    // The backend withdraws a real-time challenge left unsettled, which lila
    // would otherwise keep acceptable as Offline for three hours.
    function test_realTimeChallengeCancelWithdrawsIt() {
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        findChild(seek, "timeControl_15+10").clicked()
        seek.submitChallenge()
        var panel = findChild(seek, "matchStatusPanel")
        var hint = findChild(panel, "stopWaitingHint")
        var cancel = findChild(seek, "cancelMatchButton")
        compare(hint.text, "Cancelling withdraws the challenge on Lichess.")
        compare(cancel.text, "Cancel challenge")
        seek.handleMessage({type: "ChallengeCreated", game_id: "live01", request_id: seek.matchRequestId})
        verify(hint.visible)
        compare(hint.text, "Cancelling withdraws the challenge on Lichess.")
        compare(cancel.text, "Cancel challenge")
        seek.correspondence = true
        compare(cancel.text, "Cancel challenge")
        cancel.clicked()
        compare(sentMessages[sentMessages.length - 1].type, "CancelMatch")
        verify(seek.showingSetup)
        // A correspondence challenge sent next is worded as one.
        seek.submitChallenge()
        compare(sentMessages[sentMessages.length - 1].days, seek.clockDays)
        compare(cancel.text, "Stop waiting")
    }

    function test_nextVisitRemembersDaysPerMove() {
        seek.selectMode("challenge")
        chooseDays()
        findChild(seek, "daysFieldIncrease").clicked()
        findChild(seek, "daysFieldIncrease").clicked()
        findChild(seek, "usernameField").text = "Friend_1"
        var saved = SeekMemory.recall()
        compare(saved.correspondence, true)
        compare(saved.days, 7)

        var next = openAgain()
        compare(next.mode, "challenge")
        verify(next.correspondence)
        verify(findChild(next, "timeControlDays").selected)
        verify(findChild(next, "correspondenceEditor").visible)
        verify(!findChild(next, "customClockEditor").visible)
        compare(findChild(next, "daysField").text, "7")
        sentMessages = []
        var action = findChild(next, "challengePlayerButton")
        verify(docked(action, next))
        action.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].days, 7)
        verify(!("minutes" in sentMessages[0]))
        next.cancelWaiting()

        // A clock chosen later wins on the visit after, with the days kept.
        tap(findChild(next, "timeControl_5+3"))
        var last = openAgain()
        verify(!last.correspondence)
        verify(findChild(last, "timeControl_5+3").selected)
        compare(findChild(last, "daysField").text, "7")
    }

    function test_unusableDaysMemoryKeepsTheDefaults() {
        SeekMemory.remember({mode: "seek", minutes: 10, increment: 0, correspondence: "yes", days: 4})
        var next = openAgain()
        verify(!next.correspondence)
        verify(findChild(next, "timeControl_10+0").selected)
        compare(findChild(next, "daysField").text, "3")
        SeekMemory.remember({mode: "seek", minutes: 10, increment: 0, correspondence: true, days: "7"})
        next = openAgain()
        verify(next.correspondence)
        compare(findChild(next, "daysField").text, "3")
    }

    // --- Opponents: a rating range for Quick pairing ---

    // Tap a segment of the range control as a finger would: Near (Any for
    // days), ±200, ±400.
    function chooseRange(delta, screen) {
        screen = screen || seek
        var control = findChild(screen, "ratingRangeControl")
        tap(control, ([0, 200, 400].indexOf(delta) + 0.5) / 3)
        compare(screen.ratingRangeDelta, delta)
        return control
    }

    function lastSent() {
        return sentMessages[sentMessages.length - 1]
    }

    function test_opponentsOnlyForQuickPairing_data() {
        return [
            {tag: "quick pairing", mode: "seek", shown: true},
            {tag: "challenge", mode: "challenge", shown: false},
            {tag: "link", mode: "open", shown: false},
            {tag: "computer", mode: "computer", shown: false}
        ]
    }

    // A friend, a link or the computer is no pairing, so only Quick pairing
    // offers the range, by clock and by days alike.
    function test_opponentsOnlyForQuickPairing(data) {
        seek.speedRatings = sampleRatings
        seek.selectMode(data.mode)
        var row = findChild(seek, "seekRatingRange")
        compare(row.visible, data.shown)
        if (data.mode !== "open") {
            chooseDays()
            compare(row.visible, data.shown)
        }
        // A pending search shows what was asked for instead of the form.
        if (data.shown) {
            tap(findChild(seek, "timeControl_10+0"))
            seek.submitSeek()
            verify(!row.visible)
            seek.cancelWaiting()
            verify(row.visible)
        }
    }

    // It sits under the rating line it is centred on, in the columns of
    // Casual/Rated and the color below, as a segmented control like theirs.
    function test_opponentsSitUnderTheRatingLine() {
        seek.speedRatings = sampleRatings
        verify(waitForRendering(seek))
        var row = findChild(seek, "seekRatingRange")
        var label = findChild(seek, "seekRatingRangeLabel")
        var control = findChild(seek, "ratingRangeControl")
        var note = findChild(seek, "seekRatingRangeNote")
        verify(inPage(row))
        verify(control.visible)
        verify(!note.visible)
        verify(placeOf("seekSpeedRating") + findChild(seek, "seekSpeedRating").height <= placeOf("seekRatingRange"))
        verify(placeOf("seekRatingRange") + row.height <= placeOf("gamePreferences"))

        compare(label.text, "Opponents")
        verify(!label.truncated)
        verify(label.font.pixelSize >= 30)
        compare(label.font.family, theme.fontFamily)
        // Lichess pairs a real-time seek sent without a range near your
        // rating (RatingRange.defaultFor); only a correspondence one is open
        // to anyone.
        compare(control.options.map(function(option) { return option.label }), ["Near", "±200", "±400"])
        compare(control.value, "0")
        verify(control.height >= theme.touchTarget)
        compare(control.height, findChild(seek, "gameTypeControl").height)
        // The same two columns as Casual/Rated and the color choice.
        var rated = findChild(seek, "gameTypeControl")
        var color = findChild(seek, "colorControl")
        compare(label.mapToItem(seek, 0, 0).x, rated.mapToItem(seek, 0, 0).x)
        compare(label.width, rated.width)
        compare(control.mapToItem(seek, 0, 0).x, color.mapToItem(seek, 0, 0).x)
        compare(control.width, color.width)
        chooseDays()
        compare(control.options.map(function(option) { return option.label }), ["Any", "±200", "±400"])
    }

    // A segment inverts and refreshes Fast only while it is held, like
    // every other control; at rest the control refreshes as UI.
    function test_opponentsRefreshFastOnlyWhilePressed() {
        seek.speedRatings = sampleRatings
        verify(waitForRendering(seek))
        var control = findChild(seek, "ratingRangeControl")
        var area = null
        for (var i = 0; i < control.children.length; ++i) {
            if (control.children[i].hasOwnProperty("platformContentMethod")) area = control.children[i]
        }
        verify(area)
        compare(area.displayMethod, EinkRefreshArea.UI)
        mousePress(control, control.width / 2, control.height / 2)
        compare(area.displayMethod, EinkRefreshArea.Fast)
        mouseRelease(control, control.width / 2, control.height / 2)
        compare(area.displayMethod, EinkRefreshArea.UI)
        compare(seek.ratingRangeDelta, 200)
    }

    function test_rangeIsSentAroundYourRating_data() {
        // sampleRatings: Rapid 1520, Correspondence 1700.
        return [
            {tag: "rapid ±200", clock: "10+0", delta: 200, rated: true, color: "white",
             expected: {type: "CreateSeek", minutes: 10, increment: 0, rated: true, color: "white",
                        rating_range: {min: 1320, max: 1720}}},
            {tag: "rapid ±400", clock: "15+10", delta: 400, rated: false, color: "random",
             expected: {type: "CreateSeek", minutes: 15, increment: 10, rated: false, color: "random",
                        rating_range: {min: 1120, max: 1920}}},
            {tag: "correspondence ±200", days: true, delta: 200, rated: true,
             expected: {type: "CreateSeek", days: 3, rated: true, rating_range: {min: 1500, max: 1900}}},
            {tag: "correspondence ±400", days: true, delta: 400, rated: false,
             expected: {type: "CreateSeek", days: 3, rated: false, rating_range: {min: 1300, max: 2100}}}
        ]
    }

    // Your rating at the chosen speed ± the choice, as Lichess mobile works
    // it out; the API takes it for real-time and correspondence seeks alike.
    function test_rangeIsSentAroundYourRating(data) {
        seek.speedRatings = sampleRatings
        if (data.clock) tap(findChild(seek, "timeControl_" + data.clock))
        if (data.days) chooseDays()
        seek.rated = data.rated
        if (data.color) seek.selectedColor = data.color
        chooseRange(data.delta)
        var action = findChild(seek, "findOpponentButton")
        verify(waitForRendering(seek))
        verify(docked(action))
        mouseClick(action, action.width / 2, action.height / 2)
        compare(seek.formError, "")
        compare(sentMessages.length, 1)
        compare(lastSent(), Object.assign({request_id: lastSent().request_id}, data.expected))
    }

    function test_anyOpponentSendsNoRange_data() {
        return [
            {tag: "by clock", days: false,
             expected: {type: "CreateSeek", minutes: 10, increment: 0, rated: false, color: "random"}},
            {tag: "by days", days: true, expected: {type: "CreateSeek", days: 3, rated: false}}
        ]
    }

    // Near or Any leaves the range out, as the API advises ("Better left empty").
    function test_anyOpponentSendsNoRange(data) {
        seek.speedRatings = sampleRatings
        if (data.days) chooseDays()
        chooseRange(400)
        chooseRange(0)
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(lastSent(), Object.assign({request_id: lastSent().request_id}, data.expected))
        verify(!("rating_range" in lastSent()))
    }

    function test_onlyAnEstablishedRatingCentresARange_data() {
        return [
            {tag: "provisional rating", ratings: "sample", clock: "30+0",
             note: "Near: your rating is provisional."},
            {tag: "no rating at this speed", ratings: [{speed: "rapid", rating: 1520}], clock: "30+0",
             note: "Near: no Classical rating yet."},
            {tag: "ratings not known", ratings: [], clock: "10+0", note: "Near: no Rapid rating yet."},
            {tag: "provisional correspondence", days: true,
             ratings: [{speed: "rapid", rating: 1520}, {speed: "correspondence", rating: 1500, provisional: true}],
             note: "Any: your rating is provisional."},
            {tag: "no correspondence rating", days: true, ratings: [{speed: "rapid", rating: 1520}],
             note: "Any: no Correspondence rating yet."}
        ]
    }

    // As in Lichess mobile, a provisional rating or none at the chosen speed
    // offers any opponent only. A note holds the control's place and says
    // why; the choice is kept for a speed that has a settled rating.
    function test_onlyAnEstablishedRatingCentresARange(data) {
        seek.speedRatings = sampleRatings
        chooseRange(200)
        if (data.clock) tap(findChild(seek, "timeControl_" + data.clock))
        if (data.days) chooseDays()
        var control = findChild(seek, "ratingRangeControl")
        var note = findChild(seek, "seekRatingRangeNote")
        // Where the controls below sit while this speed offers a range.
        var speed = data.days ? "correspondence" : seek.speedKey(seek.clockMinutes, seek.clockIncrement)
        seek.speedRatings = [{speed: speed, rating: 1600}]
        verify(control.visible)
        var place = placeOf("gamePreferences")
        seek.speedRatings = data.ratings === "sample" ? sampleRatings : data.ratings
        verify(waitForRendering(seek))
        verify(!control.visible)
        verify(note.visible)
        verify(inPage(note))
        compare(note.text, data.note)
        verify(!note.truncated)
        verify(note.font.pixelSize >= 30)
        compare(note.font.family, theme.fontFamily)
        verify(Qt.colorEqual(note.color, theme.textMuted))
        compare(note.x, control.x)
        compare(note.height, control.height)
        // Swapping the control for the note never moves what is below.
        if (data.ratings.length > 0 || data.ratings === "sample") compare(placeOf("gamePreferences"), place)
        compare(seek.ratingRangeDelta, 200)

        seek.submitSeek()
        compare(sentMessages.length, 1)
        verify(!("rating_range" in lastSent()))
        seek.cancelWaiting()

        // Back at a speed with a settled rating, the choice is still there.
        seek.speedRatings = sampleRatings
        tap(findChild(seek, "timeControl_10+0"))
        verify(control.visible)
        verify(!note.visible)
        compare(control.value, "200")
    }

    function test_rangeStaysWithinLichessRatings_data() {
        return [
            {tag: "near the floor", rating: 520, delta: 400, range: {min: 400, max: 920}},
            {tag: "at the floor", rating: 400, delta: 200, range: {min: 400, max: 600}},
            {tag: "near the ceiling", rating: 3850, delta: 200, range: {min: 3650, max: 4000}},
            {tag: "an ordinary rating", rating: 2284, delta: 400, range: {min: 1884, max: 2684}}
        ]
    }

    // Lichess ratings run from 400 to 4000, so the range is clamped there
    // and never inverts.
    function test_rangeStaysWithinLichessRatings(data) {
        seek.speedRatings = [{speed: "rapid", rating: data.rating}]
        chooseRange(data.delta)
        compare(seek.seekRatingRange, data.range)
        seek.submitSeek()
        compare(lastSent().rating_range, data.range)
    }

    // lila reads a high end of 2900 or more as no upper limit, so the panel
    // names only the low end rather than a ceiling Lichess does not apply.
    function test_aRangeReachingLichessOpenCeilingNamesOnlyItsLowEnd() {
        seek.speedRatings = [{speed: "rapid", rating: 2800}]
        chooseRange(200)
        seek.submitSeek()
        compare(lastSent().rating_range, {min: 2600, max: 3000})
        compare(findChild(findChild(seek, "matchStatusPanel"), "matchSummary").text,
                "10+0 Rapid · Casual · Random color · Opponents\u00a02600+")
        seek.cancelWaiting()
        seek.speedRatings = [{speed: "rapid", rating: 2600}]
        seek.submitSeek()
        compare(findChild(findChild(seek, "matchStatusPanel"), "matchSummary").text,
                "10+0 Rapid · Casual · Random color · Opponents\u00a02400–2800")
    }

    // The waiting panel says which opponents were asked for.
    function test_waitingPanelNamesTheRange() {
        seek.speedRatings = sampleRatings
        seek.rated = true
        chooseRange(200)
        seek.submitSeek()
        var panel = findChild(seek, "matchStatusPanel")
        verify(panel.visible)
        // A no-break space keeps "Opponents" with its numbers on one line.
        compare(findChild(panel, "matchSummary").text, "10+0 Rapid · Rated · Random color · Opponents\u00a01320–1720")
        seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
        compare(findChild(panel, "matchStatusText").text, "Waiting for an opponent…")
        verify(inPage(findChild(seek, "cancelMatchButton")))
    }

    // Kept for the app session, like the rest of the setup; sign-out's
    // reset() starts from any opponent again.
    function test_nextVisitRemembersTheRange() {
        seek.speedRatings = sampleRatings
        chooseRange(400)
        compare(SeekMemory.recall().ratingRangeDelta, 400)

        var next = openAgain()
        next.speedRatings = sampleRatings
        compare(next.ratingRangeDelta, 400)
        verify(waitForRendering(next))
        compare(findChild(next, "ratingRangeControl").value, "400")
        sentMessages = []
        var action = findChild(next, "findOpponentButton")
        verify(docked(action, next))
        action.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].rating_range, {min: 1120, max: 1920})
        next.cancelWaiting()

        chooseRange(200, next)
        compare(openAgain().ratingRangeDelta, 200)
        SeekMemory.reset()
        compare(openAgain().ratingRangeDelta, 0)
    }

    function test_unusableRangeMemoryMeansAnyOpponent() {
        for (var i = 0; i < 4; ++i) {
            var saved = [300, "200", -200, null][i]
            SeekMemory.remember({mode: "seek", minutes: 10, increment: 0, ratingRangeDelta: saved})
            compare(openAgain().ratingRangeDelta, 0, String(saved))
        }
    }

    function test_opponentsFitOnOnePage_data() {
        return [
            {tag: "preset with a range", ratings: "sample", delta: 200},
            {tag: "custom clock with a range", ratings: "sample", custom: true, delta: 400},
            {tag: "custom clock while typing", ratings: "sample", custom: true, typing: true, delta: 200},
            {tag: "days with a range", ratings: "sample", days: true, delta: 200},
            {tag: "provisional note", ratings: "sample", clock: "30+0"},
            {tag: "no ratings", ratings: []},
            {tag: "days with an error", ratings: "sample", days: true, delta: 400,
             error: "Lichess could not create the seek. You already have a game in progress."}
        ]
    }

    // Quick pairing gains a row; on the Paper Pro Move's 954 × 1600 screen
    // area every variant of it is still one page with its action docked.
    function test_opponentsFitOnOnePage(data) {
        var pager = findChild(seek, "seekFlickable")
        screenArea.width = 954
        try {
            seek.speedRatings = data.ratings === "sample" ? sampleRatings : data.ratings
            if (data.delta) chooseRange(data.delta)
            if (data.clock) tap(findChild(seek, "timeControl_" + data.clock))
            if (data.custom) tap(findChild(seek, "timeControlCustom"))
            if (data.typing) findChild(seek, "minutesField").forceActiveFocus()
            if (data.days) chooseDays()
            if (data.error) seek.formError = data.error
            verify(waitForRendering(seek))
            compare(pager.pageCount, 1)
            verify(!findChild(pager, "pageBar").visible)
            verify(docked(findChild(seek, "findOpponentButton")))
            verify(inPage(findChild(seek, "timeControlGrid")))
            verify(inPage(findChild(seek, "seekRatingRange")))
            verify(inPage(findChild(seek, "gamePreferences")))
            if (data.custom) verify(inPage(findChild(seek, "customClockEditor")))
            if (data.typing) verify(inPage(findChild(seek, "timeKeyboardDoneButton")))
            if (data.days) verify(inPage(findChild(seek, "correspondenceEditor")))
        } finally {
            seek.dismissKeyboard()
            screenArea.width = 960
        }
    }

    // --- Chess960: a choice every route sends ---

    function chooseVariant(variant, screen) {
        screen = screen || seek
        tap(findChild(screen, "variantControl"), variant === "chess960" ? 0.75 : 0.25)
        compare(screen.variant, variant)
    }

    function test_aChess960GameNamesItsVariant_data() {
        return [
            {tag: "quick pairing", mode: "seek", button: "findOpponentButton",
             expected: {type: "CreateSeek", minutes: 10, increment: 0, rated: false, color: "random",
                        variant: "chess960"},
             summary: "10+0 Rapid · Casual · Chess960 · Random color"},
            {tag: "quick pairing by days", mode: "seek", days: true, button: "findOpponentButton",
             expected: {type: "CreateSeek", days: 3, rated: false, variant: "chess960"}},
            {tag: "challenge", mode: "challenge", username: "Friend_1", button: "challengePlayerButton",
             expected: {type: "CreateChallenge", username: "Friend_1", minutes: 10, increment: 0, rated: false,
                        color: "random", variant: "chess960"},
             summary: "Friend_1 · 10+0 Rapid · Casual · Chess960 · Random color"},
            {tag: "challenge by days", mode: "challenge", days: true, username: "Friend_1",
             button: "challengePlayerButton",
             expected: {type: "CreateChallenge", username: "Friend_1", days: 3, rated: false, color: "random",
                        variant: "chess960"},
             summary: "Friend_1 · 3 days per move · Casual · Chess960 · Random color"},
            {tag: "link", mode: "open", button: "openChallengeButton",
             expected: {type: "CreateOpenChallenge", minutes: 10, increment: 0, rated: false, variant: "chess960"},
             summary: "10+0 Rapid · Casual · Chess960"},
            {tag: "computer", mode: "computer", button: "computerGameButton",
             expected: {type: "ChallengeAi", level: 3, minutes: 10, increment: 0, color: "random",
                        variant: "chess960"}}
        ]
    }

    // lila's seek, challenge, open-challenge and computer forms all take a
    // variant; Standard is the default and goes unnamed (exact messages
    // elsewhere check that).
    function test_aChess960GameNamesItsVariant(data) {
        seek.selectMode(data.mode)
        if (data.username) findChild(seek, "usernameField").text = data.username
        if (data.days) chooseDays()
        seek.dismissKeyboard()
        chooseVariant("chess960")
        sentMessages = []
        var button = findChild(seek, data.button)
        verify(docked(button))
        button.clicked()
        compare(sentMessages.length, 1)
        var sent = Object.assign({}, sentMessages[0])
        verify(sent.request_id > 0)
        delete sent.request_id
        compare(sent, data.expected)
        if (data.summary) compare(seek.matchSummary, data.summary)
        seek.cancelWaiting()
    }

    // lila ApiConfig.validRated: a Chess960 challenge is rated only with a
    // clock, so a rated one by days is refused before it is sent, in the
    // backend's own words; casual, or a clock, sends.
    function test_aRatedChess960ChallengeNeedsAClock() {
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "Friend_1"
        seek.dismissKeyboard()
        chooseVariant("chess960")
        seek.rated = true
        chooseDays()
        sentMessages = []
        var send = findChild(seek, "challengePlayerButton")
        send.clicked()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Lichess rates a Chess960 challenge only with a clock.")
        verify(seek.showingSetup)
        verify(findChild(seek, "seekErrorText").visible)

        // Casual settles it, and the refusal goes.
        tap(findChild(seek, "gameTypeControl"), 0.25)
        compare(seek.rated, false)
        compare(seek.formError, "")
        send.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].rated, false)
        compare(sentMessages[0].days, 3)
        compare(sentMessages[0].variant, "chess960")
        seek.cancelWaiting()

        seek.rated = true
        tap(findChild(seek, "timeControl_10+5"))
        sentMessages = []
        send.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].rated, true)
        compare(sentMessages[0].minutes, 10)
        compare(sentMessages[0].variant, "chess960")
        seek.cancelWaiting()

        // Standard by days is rated as before.
        chooseVariant("standard")
        chooseDays()
        sentMessages = []
        send.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].rated, true)
        verify(!sentMessages[0].hasOwnProperty("variant"))
        seek.cancelWaiting()
    }

    // Kept with the rest of the setup for the app session.
    function test_nextVisitRemembersTheVariant() {
        chooseVariant("chess960")
        compare(SeekMemory.recall().variant, "chess960")
        var next = openAgain()
        compare(next.variant, "chess960")
        compare(findChild(next, "variantControl").value, "chess960")
        chooseVariant("standard", next)
        compare(openAgain().variant, "standard")
        SeekMemory.reset()
    }

    // Lichess pairs a Chess960 seek by its Chess960 rating, one rating for
    // every speed (lila PerfType), so the rating line and the Opponents
    // range follow it.
    function test_chess960ReadsItsOwnRating() {
        seek.speedRatings = sampleRatings.concat([{speed: "chess960", rating: 1480}])
        verify(waitForRendering(seek))
        var line = findChild(seek, "seekSpeedRating")
        compare(line.text, "Your Rapid rating: 1520")
        chooseVariant("chess960")
        compare(line.text, "Your Chess960 rating: 1480")
        chooseRange(200)
        sentMessages = []
        findChild(seek, "findOpponentButton").clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].rating_range, {min: 1280, max: 1680})
        compare(sentMessages[0].variant, "chess960")
        seek.cancelWaiting()

        chooseDays()
        compare(line.text, "Your Chess960 rating: 1480")
        // With none there is nothing to centre a range on.
        seek.speedRatings = sampleRatings
        verify(!seek.ratingRangeAvailable)
        compare(seek.ratingRangeNote, "Any: no Chess960 rating yet.")
        compare(line.text, "")
    }

    function postedIds() {
        return SeekMemory.postedSeeks().map(function(seek) { return seek.id })
    }

    // Lichess's gameStart names no days per move: the joined seek is the one
    // with the fewest days whose time, and a minute of slack, holds the new
    // game's clock; the oldest of those.
    function test_aJoinRetiresTheFewestDaysThatHoldTheClock() {
        SeekMemory.reset()
        compare(SeekMemory.retireJoinedSeek(86400), false, "nothing posted")
        SeekMemory.rememberPostedSeek({id: "seven", days: 7})
        SeekMemory.rememberPostedSeek({id: "one", days: 1})
        SeekMemory.rememberPostedSeek({id: "three", days: 3})
        compare(SeekMemory.retireJoinedSeek(86400 + 60), true, "a day and its minute")
        compare(postedIds(), ["seven", "three"])
        compare(SeekMemory.retireJoinedSeek(3 * 86400 + 61), true, "past three days and a minute")
        compare(postedIds(), ["three"])
        compare(SeekMemory.retireJoinedSeek(10 * 86400), false, "no seek holds ten days")
        compare(postedIds(), ["three"])
        SeekMemory.reset()
    }

    // Without a clock (the poster got Black and the joiner has not moved), a
    // join is matched only when every seek offers the same days.
    function test_aJoinWithoutAClockRetiresOnlyAmongEqualDays() {
        SeekMemory.reset()
        SeekMemory.rememberPostedSeek({id: "two", days: 2})
        SeekMemory.rememberPostedSeek({id: "three", days: 3})
        compare(SeekMemory.retireJoinedSeek(undefined), false)
        compare(SeekMemory.retireJoinedSeek(0), false)
        compare(SeekMemory.retireJoinedSeek(-5), false)
        compare(postedIds(), ["two", "three"])
        compare(SeekMemory.retireJoinedSeek(1), true, "a one-second clock is a clock")
        compare(postedIds(), ["three"])
        SeekMemory.rememberPostedSeek({id: "another three", days: 3})
        compare(SeekMemory.retireJoinedSeek(undefined), true, "every seek offers three days")
        compare(postedIds(), ["another three"], "the oldest goes")
        SeekMemory.reset()
    }

    // A seek joined while still being sent records nothing when Lichess's
    // answer comes; days Lichess does not offer keep the days sent.
    function test_aPostsAnswerRecordsItOnce() {
        SeekMemory.reset()
        SeekMemory.rememberPostingSeek(41, 3, 1000)
        compare(SeekMemory.retireJoinedSeek(3 * 86400), true)
        compare(SeekMemory.recordPostedSeek(41, "joined", 3), true)
        compare(SeekMemory.postedSeeks(), [])
        SeekMemory.rememberPostingSeek(42, 3, 1000)
        compare(SeekMemory.recordPostedSeek(42, "unoffered", 4), true)
        SeekMemory.rememberPostingSeek(43, 5, 1000)
        compare(SeekMemory.recordPostedSeek(43, "offered", 7), true)
        compare(SeekMemory.postedSeeks(), [{id: "unoffered", days: 3}, {id: "offered", days: 7}])
        compare(SeekMemory.recordPostedSeek(43, "again", 7), false, "taken once")
        compare(SeekMemory.recordPostedSeek(99, "unknown", 3), false)
        SeekMemory.reset()
    }

    // A post holds New game back for 45 s (the backend's 20 s POST timeout
    // and slack), and only the last eight posts are kept for their answers.
    function test_aPostHoldsNewGameForItsLifetime() {
        SeekMemory.reset()
        compare(SeekMemory.postingHoldRemainingMs(5000), 0)
        SeekMemory.rememberPostingSeek(1, 3, 10000)
        compare(SeekMemory.postingHoldRemainingMs(20000), 35000)
        compare(SeekMemory.postingHoldRemainingMs(10000 + 45000), 0)
        for (var id = 2; id <= 9; ++id) SeekMemory.rememberPostingSeek(id, 3, 10000)
        compare(SeekMemory.takePostingSeek(1), null, "the ninth post drops the first")
        compare(SeekMemory.takePostingSeek(2), {requestId: 2, days: 3})
        SeekMemory.reset()
    }

    // A stopped real-time seek's start is taken up to the end of its window.
    function test_aClosedSeeksWindowIncludesItsLastMoment() {
        SeekMemory.reset()
        var preferences = {rated: true, color: "random", speed: "blitz"}
        SeekMemory.rememberClosedSeek(preferences, 1000)
        verify(SeekMemory.takeClosedSeekMatch({rated: true, speed: "blitz"}, 1000 + 20000))
        SeekMemory.rememberClosedSeek(preferences, 1000)
        verify(!SeekMemory.takeClosedSeekMatch({rated: true, speed: "blitz"}, 1000 + 20001))
        SeekMemory.reset()
    }

    // ... and opens at the moment the seek stopped: its stream's end and the
    // pairing can be read in the same millisecond. A clock set back before
    // that moment leaves the window's age unknown, so it closes.
    function test_aClosedSeeksWindowOpensAtTheMomentItStopped() {
        SeekMemory.reset()
        var preferences = {rated: true, color: "random", speed: "blitz"}
        SeekMemory.rememberClosedSeek(preferences, 1000)
        verify(SeekMemory.takeClosedSeekMatch({rated: true, speed: "blitz"}, 1000))
        SeekMemory.rememberClosedSeek(preferences, 1000)
        verify(!SeekMemory.takeClosedSeekMatch({rated: true, speed: "blitz"}, 999))
        verify(!SeekMemory.takeClosedSeekMatch({rated: true, speed: "blitz"}, 1000), "the set-back closed it")
        SeekMemory.reset()
    }

    // A post holds New game back from the moment it is sent: only one sent
    // later than now reads as a clock set back.
    function test_aPostHoldsFromTheMomentItIsSent() {
        SeekMemory.reset()
        SeekMemory.rememberPostingSeek(1, 3, 10000)
        verify(SeekMemory.hasPostingSeek(10000))
        compare(SeekMemory.postingHoldRemainingMs(10000), 45000)
        verify(!SeekMemory.hasPostingSeek(9999))
        SeekMemory.reset()
    }
}

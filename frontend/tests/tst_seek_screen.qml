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
        seek.startFen = ""
        seek.matchCreationCoolingDown = false
        seek.matchCreationUnavailable = false
        seek.seeksAndComputerCoolingDown = false
        seek.challengesAndLinksCoolingDown = false
        seek.challengeCreationCoolingDown = false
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

    function test_anInvalidIncrementNeverLeavesTheDevice() {
        findChild(seek, "minutesField").text = "10"
        findChild(seek, "incrementField").text = "five"
        seek.submitSeek()
        compare(sentMessages.length, 0)
        compare(seek.pendingAction, "")
        compare(seek.formError, "Increment must be a whole number.")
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

    // Screens a test let go that are gone.
    property int closedScreens: 0

    Component {
        id: nextVisit
        SeekScreen {
            backendSender: function(message) { testCase.sentMessages.push(message) }
            nextRequestId: function() { return ++testCase.requestSequence }
            navigateTo: function() {}
            Component.onDestruction: ++testCase.closedScreens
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

    // A post sent "later than now" stops holding for good, so after the
    // clock went back only a newer post's own lifetime holds New game.
    function test_aPostFromBeforeTheClockWentBackAddsNoHold() {
        SeekMemory.reset()
        SeekMemory.rememberPostingSeek(1, 3, 100000)
        compare(SeekMemory.postingHoldRemainingMs(50000), 0)
        SeekMemory.rememberPostingSeek(2, 3, 50000)
        compare(SeekMemory.postingHoldRemainingMs(60000), 35000)
        compare(SeekMemory.takePostingSeek(1), {requestId: 1, days: 3})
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

    // --- Pinned after a mutation sweep of SeekScreen.qml ---

    // The steppers stop where Lichess's own custom-game sliders do (lila
    // setup/timeControl.ts: sliderTimes, incrementVToIncrement and
    // daysVToDays), one stop a tap, both ways, and no further.
    function test_steppersStopWhereLichessSlidersDo_data() {
        return [
            {tag: "minutes", field: "minutesField",
             stops: ["0", "¼", "½", "¾", "1", "1.5", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13",
                     "14", "15", "16", "17", "18", "19", "20", "25", "30", "35", "40", "45", "60", "75", "90", "105",
                     "120", "135", "150", "165", "180"]},
            {tag: "increment", field: "incrementField",
             stops: ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "17",
                     "18", "19", "20", "25", "30", "35", "40", "45", "60", "90", "120", "150", "180"]},
            {tag: "days", field: "daysField", days: true, stops: ["1", "2", "3", "5", "7", "10", "14"]}
        ]
    }

    function test_steppersStopWhereLichessSlidersDo(data) {
        if (data.days) chooseDays()
        else findChild(seek, "timeControlCustom").clicked()
        var field = findChild(seek, data.field)
        var more = findChild(seek, data.field + "Increase")
        var fewer = findChild(seek, data.field + "Decrease")
        field.text = data.stops[0]
        verify(!fewer.enabled)
        var up = [field.text]
        while (more.enabled && up.length <= data.stops.length) {
            more.clicked()
            up.push(field.text)
        }
        compare(up, data.stops)
        var down = [field.text]
        while (fewer.enabled && down.length <= data.stops.length) {
            fewer.clicked()
            down.push(field.text)
        }
        compare(down, data.stops.slice().reverse())
    }

    // Each of Lichess's waits holds back only the routes it covers and says
    // so on their tabs, leaving the others free: one on every route (or
    // creation being down), seeks with computer games but not a
    // correspondence seek, challenges with open links, and challenges from
    // this account.
    function test_eachWaitHoldsBackOnlyItsRoutes_data() {
        var every = "Lichess is limiting game creation. Try again shortly."
        var down = "Lichess game creation is temporarily unavailable. Try again shortly."
        var seeks = "Lichess is limiting seeks and computer games. Try again shortly."
        var links = "Lichess is limiting challenges and open links. Try again shortly."
        var account = "Lichess is limiting challenges from this account. Try again shortly."
        function everywhere(text) { return {seek: text, days: text, challenge: text, open: text, computer: text} }
        return [
            {tag: "no wait", waits: {}, notices: everywhere("")},
            {tag: "every route", waits: {matchCreationCoolingDown: true}, notices: everywhere(every)},
            {tag: "creation down", waits: {matchCreationCoolingDown: true, matchCreationUnavailable: true},
             notices: everywhere(down)},
            {tag: "down without a wait", waits: {matchCreationUnavailable: true}, notices: everywhere("")},
            {tag: "seeks and computer games", waits: {seeksAndComputerCoolingDown: true},
             notices: {seek: seeks, days: "", challenge: "", open: "", computer: seeks}},
            {tag: "challenges and links", waits: {challengesAndLinksCoolingDown: true},
             notices: {seek: "", days: "", challenge: links, open: links, computer: ""}},
            {tag: "challenges from this account", waits: {challengeCreationCoolingDown: true},
             notices: {seek: "", days: "", challenge: account, open: "", computer: ""}},
            {tag: "links and this account", waits: {challengesAndLinksCoolingDown: true, challengeCreationCoolingDown: true},
             notices: {seek: "", days: "", challenge: links, open: links, computer: ""}},
            {tag: "seeks and links", waits: {seeksAndComputerCoolingDown: true, challengesAndLinksCoolingDown: true},
             notices: {seek: seeks, days: "", challenge: links, open: links, computer: seeks}}
        ]
    }

    function test_eachWaitHoldsBackOnlyItsRoutes(data) {
        Object.keys(data.waits).forEach(function(name) { seek[name] = data.waits[name] })
        ;["seek", "days", "challenge", "open", "computer"].forEach(function(tab) {
            var mode = tab === "days" ? "seek" : tab
            seek.selectMode(mode)
            seek.correspondence = tab === "days"
            var free = data.notices[tab].length === 0
            compare(seek.setupNotice, data.notices[tab], tab)
            compare(findChild(seek, "seekErrorText").visible, !free, tab)
            compare(seek.canSubmitKind(mode), free, tab)
            compare(primaryButton(mode).enabled, free, tab)
        })
    }

    // Wait until a screen let go is gone, as main.qml's Loader does.
    function closeScreen(screen) {
        var closed = closedScreens
        screen.destroy()
        tryCompare(testCase, "closedScreens", closed + 1)
    }

    // A new screen has nothing to cancel: it finds an opponent, shows no
    // Cancel, and neither Back nor closing it sends anything. Its first
    // request, number 1, is cancelled like any other when it closes, and
    // a pairing that follows still opens (SeekMemory.closedSeek).
    function test_aNewScreenCancelsOnlyWhatItSent() {
        var screen = openAgain()
        compare(findChild(screen, "findOpponentButton").text, "Find an opponent")
        verify(!findChild(screen, "cancelMatchButton").visible)
        verify(!screen.cancelWaiting())
        closeScreen(screen)
        compare(sentMessages, [])

        screen = openAgain()
        var cancel = findChild(screen, "cancelMatchButton")
        ;["cancel", "close"].forEach(function(how) {
            requestSequence = 0
            tap(findChild(screen, "findOpponentButton"))
            compare(lastSent().request_id, 1, how)
            verify(cancel.visible, how)
            if (how === "cancel") cancel.clicked()
            else closeScreen(screen)
            compare(lastSent(), {type: "CancelMatch", request_id: 1}, how)
            verify(SeekMemory.takeClosedSeekMatch({rated: false, speed: "rapid"}), how)
        })
    }

    // A new screen reads a wait on every route as Lichess limiting creation
    // until told it is down, and offers Home for a challenge left open
    // until told the account's challenges cannot be read there.
    function test_aNewScreenAssumesTheUsualCase() {
        var screen = openAgain()
        screen.matchCreationCoolingDown = true
        compare(screen.setupNotice, "Lichess is limiting game creation. Try again shortly.")
        screen.matchCreationCoolingDown = false
        screen.selectMode("challenge")
        chooseDays(screen)
        findChild(screen, "usernameField").text = "Rival"
        screen.submitChallenge()
        screen.handleMessage({type: "ChallengeCreated", request_id: screen.matchRequestId, game_id: "chal0005"})
        compare(findChild(screen, "stopWaitingHint").text, "If you stop waiting, the challenge stays on Home, where you can withdraw it.")
    }

    // Cancel withdraws a real-time seek and still opens a pairing Lichess
    // made just before the cancel landed.
    function test_cancellingASeekKeepsItsPairingWindowOpen() {
        seek.submitSeek()
        var id = lastSent().request_id
        seek.handleMessage({type: "SeekCreated", request_id: id})
        findChild(seek, "cancelMatchButton").clicked()
        compare(lastSent(), {type: "CancelMatch", request_id: id})
        verify(SeekMemory.takeClosedSeekMatch({rated: false, speed: "rapid"}))
    }

    // A correspondence post is left to finish however few its days: neither
    // Back nor the screen closing cancels it.
    function test_aOneDayPostIsLeftToFinish() {
        chooseDays()
        findChild(seek, "daysField").text = "1"
        seek.submitSeek()
        compare(lastSent().days, 1)
        verify(!seek.cancelWaiting())
        compare(sentMessages.length, 1)

        SeekMemory.reset()
        var screen = openAgain()
        chooseDays(screen)
        findChild(screen, "daysField").text = "1"
        screen.submitSeek()
        compare(sentMessages.length, 2)
        compare(screen.postingSeekDays, 1)
        closeScreen(screen)
        compare(sentMessages.length, 2)
    }

    // Lichess's speed bands by estimated length (minutes × 60 + 40 ×
    // increment): under 30 s UltraBullet, under 180 s Bullet, under 480 s
    // Blitz, under 1500 s Rapid, otherwise Classical; no time at all has
    // no speed.
    function test_speedNamesFollowLichessBands_data() {
        return [
            {tag: "0+0", clock: [0, 0], name: ""},
            {tag: "¼+0", clock: [0.25, 0], name: "UltraBullet"},
            {tag: "½+0, 30 s", clock: [0.5, 0], name: "Bullet"},
            {tag: "1+0", clock: [1, 0], name: "Bullet"},
            {tag: "10+22, 1480 s", clock: [10, 22], name: "Rapid"},
            {tag: "25+0, 1500 s", clock: [25, 0], name: "Classical"},
            {tag: "half-typed", clock: [NaN, 0], name: ""}
        ]
    }

    function test_speedNamesFollowLichessBands(data) {
        compare(seek.speedName(data.clock[0], data.clock[1]), data.name)
    }

    // A seek keeps its speed for the pairing it waits for: Rapid below an
    // estimated 1500 s, Classical from there; a lobby start at another
    // speed is someone else's.
    function test_aSeekWaitsForAStartAtItsOwnSpeed_data() {
        return [
            {tag: "10+22 is Rapid", clock: [10, 22], speed: "rapid", other: "classical"},
            {tag: "25+0 is Classical", clock: [25, 0], speed: "classical", other: "rapid"}
        ]
    }

    function test_aSeekWaitsForAStartAtItsOwnSpeed(data) {
        var opened = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { opened.push(gameId) }
        try {
            chooseClock(data.clock[0], data.clock[1])
            seek.submitSeek()
            seek.handleMessage({type: "SeekCreated", request_id: lastSent().request_id})
            seek.handleMessage({type: "GameStarted", game_id: "other001", from_realtime_lobby: true,
                                rated: false, speed: data.other})
            compare(opened, [])
            seek.handleMessage({type: "GameStarted", game_id: "ours0001", from_realtime_lobby: true,
                                rated: false, speed: data.speed})
            compare(opened, ["ours0001"])
        } finally {
            seek.openGame = openGame
        }
    }

    // A range reaching exactly 2900 is open above (lila RatingRange.max),
    // and a rating at Lichess's 4000 ceiling still centres one.
    function test_aRangeAtLichessEdgesIsOffered() {
        seek.speedRatings = [{speed: "rapid", rating: 2700}]
        chooseRange(200)
        seek.submitSeek()
        compare(lastSent().rating_range, {min: 2500, max: 2900})
        compare(findChild(findChild(seek, "matchStatusPanel"), "matchSummary").text,
                "10+0 Rapid · Casual · Random color · Opponents\u00a02500+")
        seek.cancelWaiting()
        seek.speedRatings = [{speed: "rapid", rating: 4000}]
        verify(seek.ratingRangeAvailable)
        verify(findChild(seek, "ratingRangeControl").visible)
        seek.submitSeek()
        compare(lastSent().rating_range, {min: 3800, max: 4000})
        seek.cancelWaiting()
    }

    // A Rematch's start applies to a challenge, and to a computer game
    // unless it is Chess960 (Lichess deals that start itself); a seek or a
    // link never takes one. Where it applies a note replaces the variant
    // choice, and a challenge names a position it starts from.
    function test_aStartPositionAppliesOnlyWhereLichessTakesIt_data() {
        return [
            {tag: "seek", mode: "seek", variant: "standard", applies: false},
            {tag: "link", mode: "open", variant: "standard", applies: false},
            {tag: "challenge", mode: "challenge", variant: "standard", applies: true,
             summary: "Rival · 10+0 Rapid · Casual · Random color · From Position"},
            {tag: "Chess960 challenge", mode: "challenge", variant: "chess960", applies: true,
             summary: "Rival · 10+0 Rapid · Casual · Chess960 · Random color"},
            {tag: "computer", mode: "computer", variant: "standard", applies: true},
            {tag: "Chess960 computer", mode: "computer", variant: "chess960", applies: false}
        ]
    }

    function test_aStartPositionAppliesOnlyWhereLichessTakesIt(data) {
        var fen = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
        try {
            seek.variant = data.variant
            seek.startFen = fen
            seek.mode = data.mode
            compare(seek.startFenApplies, data.applies)
            compare(findChild(seek, "seekStartPositionNote").visible, data.applies)
            compare(findChild(seek, "variantControl").visible, !data.applies)
            if (data.summary) {
                findChild(seek, "usernameField").text = "Rival"
                seek.submitChallenge()
                compare(lastSent().fen, fen)
                compare(findChild(findChild(seek, "matchStatusPanel"), "matchSummary").text, data.summary)
                seek.cancelWaiting()
            }
        } finally {
            seek.startFen = ""
        }
    }

    // Rated drops a position Lichess plays casual only, but not a Chess960
    // start, which Lichess rates.
    function test_ratedDropsOnlyAStartLichessWillNotRate_data() {
        return [
            {tag: "From Position", variant: "standard", kept: false},
            {tag: "Chess960 start", variant: "chess960", kept: true}
        ]
    }

    function test_ratedDropsOnlyAStartLichessWillNotRate(data) {
        var fen = "bbqnnrkr/pppppppp/8/8/8/8/PPPPPPPP/BBQNNRKR w HFhf - 0 1"
        try {
            seek.mode = "challenge"
            seek.variant = data.variant
            seek.startFen = fen
            verify(seek.startFenApplies)
            seek.rated = true
            compare(seek.startFen, data.kept ? fen : "")
            compare(findChild(seek, "seekStartPositionNote").visible, data.kept)
        } finally {
            seek.startFen = ""
        }
    }

    // Going casual settles the Chess960 refusal only: another mistake, such
    // as a missing opponent, still shows.
    function test_casualClearsOnlyTheChess960Refusal() {
        seek.selectMode("challenge")
        seek.variant = "chess960"
        seek.rated = true
        chooseDays()
        verify(seek.chess960RatedWithoutClock)
        seek.submitChallenge()
        compare(seek.formError, "Enter the Lichess username you want to challenge.")
        seek.rated = false
        compare(seek.formError, "Enter the Lichess username you want to challenge.")

        findChild(seek, "usernameField").text = "Rival"
        seek.rated = true
        seek.submitChallenge()
        compare(seek.formError, seek.chess960RatedMessage)
        seek.rated = false
        compare(seek.formError, "")
        compare(sentMessages, [])
    }

    // A remembered setup is checked against Lichess's limits on the way
    // back: a 180-minute start and a 180 s increment come back, anything
    // past them keeps the default clock, and so does a level outside 1–8.
    function test_aRememberedSetupStopsAtLichessLimits_data() {
        return [
            {tag: "longest clock", saved: {minutes: 180, increment: 180}, clock: ["180", "180"], level: 3},
            {tag: "past the longest start", saved: {minutes: 181, increment: 0}, clock: ["10", "0"], level: 3},
            {tag: "past the longest increment", saved: {minutes: 5, increment: 181}, clock: ["10", "0"], level: 3},
            {tag: "no increment", saved: {minutes: 5, increment: 0}, clock: ["5", "0"], level: 3},
            {tag: "no start", saved: {minutes: 0, increment: 5}, clock: ["0", "5"], level: 3},
            {tag: "level 1", saved: {computerLevel: 1}, clock: ["10", "0"], level: 1},
            {tag: "level 8", saved: {computerLevel: 8}, clock: ["10", "0"], level: 8},
            {tag: "level 0", saved: {computerLevel: 0}, clock: ["10", "0"], level: 3},
            {tag: "level 9", saved: {computerLevel: 9}, clock: ["10", "0"], level: 3}
        ]
    }

    function test_aRememberedSetupStopsAtLichessLimits(data) {
        SeekMemory.remember(data.saved)
        var screen = openAgain()
        compare([findChild(screen, "minutesField").text, findChild(screen, "incrementField").text], data.clock)
        compare(screen.computerLevel, data.level)
    }

    // One day per move is remembered like any other choice.
    function test_oneDayPerMoveIsRemembered() {
        chooseDays()
        var days = findChild(seek, "daysField")
        days.text = "2"
        compare(SeekMemory.recall().days, 2)
        days.text = "1"
        compare(SeekMemory.recall().days, 1)
        compare(findChild(openAgain(), "daysField").text, "1")
    }

    // A search Lichess closes waits a moment for a game event that may
    // follow, then says it ended and keeps the window open for a late
    // pairing. An end for another search, or before Lichess took this one,
    // changes nothing.
    function test_aClosedSearchEndsAfterItsSettlingWait() {
        seek.submitSeek()
        var id = lastSent().request_id
        var status = findChild(seek, "matchStatusText")
        var settle = findChild(seek, "matchSettlement")
        seek.handleMessage({type: "SeekEnded", request_id: id})
        compare(status.text, "Connecting to matchmaking…")
        verify(!settle.running)
        seek.handleMessage({type: "SeekCreated", request_id: id})
        seek.handleMessage({type: "SeekEnded", request_id: id + 1})
        compare(status.text, "Waiting for an opponent…")
        verify(!settle.running)
        seek.handleMessage({type: "SeekEnded", request_id: id})
        compare(status.text, "Checking for a match…")
        verify(settle.running)
        settle.stop()
        settle.triggered()
        verify(seek.seekEnded)
        compare(status.text, "Search ended")
        compare(findChild(seek, "findOpponentButton").text, "Search again")
        verify(!findChild(seek, "cancelMatchButton").visible)
        verify(SeekMemory.takeClosedSeekMatch({rated: false, speed: "rapid"}))
    }

    // Typed clocks are held to Lichess's limits with a reason: up to 180
    // minutes, some time or an increment, and the action's own speed floor.
    function test_aTypedClockSaysWhatIsWrong_data() {
        return [
            {tag: "180+0", clock: [180, 0], error: ""},
            {tag: "181+0", clock: [181, 0], error: "Minutes must be between 0 and 180."},
            {tag: "0+0", clock: [0, 0], error: "Choose some starting time or an increment."},
            {tag: "0+1", clock: [0, 1], error: "Choose Blitz or slower for tablet play, such as 3+0 or 1+3."},
            {tag: "1+0", clock: [1, 0], error: "Choose Blitz or slower for tablet play, such as 3+0 or 1+3."}
        ]
    }

    function test_aTypedClockSaysWhatIsWrong(data) {
        seek.selectMode("computer")
        chooseClock(data.clock[0], data.clock[1])
        seek.submitComputerGame()
        compare(seek.formError, data.error)
        compare(sentMessages.length, data.error ? 0 : 1)
        if (!data.error) compare(lastSent().minutes, data.clock[0])
    }

    // Lichess usernames run from 2 to 30 characters.
    function test_usernameLengthMatchesLichess_data() {
        return [
            {tag: "two", name: "ab", sent: true},
            {tag: "thirty", name: "abcdefghijabcdefghijabcdefghij", sent: true},
            {tag: "one", name: "a", sent: false},
            {tag: "thirty-one", name: "abcdefghijabcdefghijabcdefghijk", sent: false}
        ]
    }

    function test_usernameLengthMatchesLichess(data) {
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = data.name
        seek.submitChallenge()
        compare(sentMessages.length, data.sent ? 1 : 0)
        compare(seek.formError, data.sent ? ""
                : "Enter a Lichess username with 2–30 letters, digits, underscores, or hyphens.")
        if (data.sent) {
            compare(lastSent().username, data.name)
            seek.cancelWaiting()
        }
    }

    // The computer's weakest and strongest levels are sent as chosen.
    function test_everyComputerLevelIsSent_data() {
        return [{tag: "1", level: 1}, {tag: "8", level: 8}]
    }

    function test_everyComputerLevelIsSent(data) {
        seek.selectMode("computer")
        seek.computerLevel = data.level
        seek.submitComputerGame()
        compare(lastSent().type, "ChallengeAi")
        compare(lastSent().level, data.level)
    }

    // Nothing is sent from behind a status or a link: an ended search's
    // panel hides the setup, and a link already made is the one to share.
    function test_nothingIsSentFromBehindAStatusOrALink() {
        findChild(seek, "usernameField").text = "Rival"
        seek.seekEnded = true
        verify(!seek.showingSetup)
        seek.submitChallenge()
        seek.submitOpenChallenge()
        seek.submitComputerGame()
        compare(sentMessages, [])
        seek.seekEnded = false
        seek.selectMode("open")
        seek.openChallengeUrls = {game_id: "link0001", url: "https://lichess.org/link0001",
                                  url_white: "https://lichess.org/link0001?color=white",
                                  url_black: "https://lichess.org/link0001?color=black"}
        verify(seek.showingSetup && seek.canSubmitOpen)
        seek.submitOpenChallenge()
        compare(sentMessages, [])
    }

    // Back opens a game already known to be ours instead of going Home: a
    // pairing announced before Lichess acknowledged the seek, or a friend's
    // accept announced before the challenge stream said so.
    function test_backOpensAGameAlreadyKnownToBeOurs_data() {
        return [{tag: "early pairing", mode: "seek"}, {tag: "early accept", mode: "challenge"}]
    }

    function test_backOpensAGameAlreadyKnownToBeOurs(data) {
        var opened = []
        var navigated = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { opened.push(gameId) }
        seek.navigateTo = function(screen) { navigated.push(screen) }
        try {
            if (data.mode === "seek") {
                seek.submitSeek()
                seek.handleMessage({type: "GameStarted", game_id: "early001", from_realtime_lobby: true,
                                    rated: false, speed: "rapid"})
                compare(opened, [])
            } else {
                seek.selectMode("challenge")
                findChild(seek, "usernameField").text = "Rival"
                seek.submitChallenge()
                seek.handleMessage({type: "ChallengeCreated", request_id: lastSent().request_id, game_id: "early001"})
                seek.handleMessage({type: "GameStarted", game_id: "early001"})
                compare(opened, [])
            }
            seek.navigateBack()
            compare(opened, ["early001"])
            compare(navigated, [])
        } finally {
            seek.openGame = openGame
            seek.navigateTo = function() {}
        }
    }

    // Two columns need a canvas wider than tall with room for sixteen touch
    // targets across (the Paper Pro Move's 1696 px turned is the narrowest
    // reMarkable that turns); a square canvas keeps one.
    function test_twoColumnsOnlyWhenWideEnough_data() {
        return [
            {tag: "square", w: 1600, h: 1600, side: false},
            {tag: "sixteen targets", w: 96 * 16, h: 1000, side: true},
            {tag: "a pixel short", w: 96 * 16 - 1, h: 1000, side: false}
        ]
    }

    function test_twoColumnsOnlyWhenWideEnough(data) {
        try {
            screenArea.width = data.w
            screenArea.height = data.h
            compare(seek.sideBySide, data.side)
            compare(findChild(seek, "seekFormColumns").visible, data.side)
            compare(findChild(seek, "timeControlSection").parent === findChild(seek, "seekFormLeft"), data.side)
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // On a canvas that pages, each refusal turns to what it is about, as a
    // form mistake does; one that carries only a wait leaves the page, as
    // the notice above the action explains it.
    function test_aRefusalTurnsToWhatItIsAbout_data() {
        return [
            {tag: "a username Lichess cannot hold", name: "a", target: "playerChallengeSection"},
            {tag: "rated Chess960 by days", name: "Rival", chess960Days: true, target: "gamePreferences"},
            {tag: "a post still being sent", name: "Rival", posting: true, target: "playerChallengeSection"},
            {tag: "challenge refused", name: "Rival", target: "playerChallengeSection",
             reply: {type: "ChallengeCreateFailed", message: "Rival does not accept challenges."}},
            {tag: "challenge declined", name: "Rival", created: true, target: "playerChallengeSection",
             reply: {type: "ChallengeResolved", error: "Rival declined the challenge."}},
            {tag: "refused with only a wait", name: "Rival", target: "playerChallengeSection", stays: true,
             reply: {type: "ChallengeCreateFailed", retry_after_ms: 5000, message: "Too many challenges."}}
        ]
    }

    function test_aRefusalTurnsToWhatItIsAbout(data) {
        var pager = findChild(seek, "seekFlickable")
        var target = findChild(seek, data.target)
        var send = findChild(seek, "challengePlayerButton")
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = data.name
        if (data.chess960Days) {
            seek.variant = "chess960"
            seek.rated = true
            chooseDays()
        }
        if (data.posting) SeekMemory.rememberPostingSeek(9100, 3)
        screenArea.height = 670
        try {
            verify(waitForRendering(seek))
            pager.moveTo(0)
            verify(pager.pageCount > 1)
            verify(!inPage(target), "starts on another page")
            mouseClick(send, send.width / 2, send.height / 2)
            if (data.reply) {
                var id = lastSent().request_id
                if (data.created) seek.handleMessage({type: "ChallengeCreated", request_id: id, game_id: "chal0001"})
                seek.handleMessage(Object.assign({request_id: id, game_id: "chal0001"}, data.reply))
                verify(seek.showingSetup)
            } else {
                compare(sentMessages.length, 0)
            }
            if (data.stays) {
                compare(seek.formError, "")
                wait(50)
                verify(!inPage(target))
            } else {
                verify(seek.formError.length > 0)
                tryVerify(function() { return inPage(target) })
            }
            verify(docked(send))
        } finally {
            screenArea.height = 1600
        }
    }

    // A page turned before the refusal's turn runs is the user's choice:
    // the turn is dropped and the page stays.
    function test_aPageTurnedFirstKeepsTheRefusalFromTurning() {
        var pager = findChild(seek, "seekFlickable")
        var target = findChild(seek, "playerChallengeSection")
        seek.selectMode("challenge")
        findChild(seek, "usernameField").text = "a"
        screenArea.height = 670
        try {
            verify(waitForRendering(seek))
            pager.moveTo(0)
            verify(!inPage(target))
            seek.submitChallenge()
            verify(seek.formError.length > 0)
            pager.firstPage()
            wait(50)
            compare(pager.contentY, 0)
            verify(!inPage(target))
            verify(seek.formError.length > 0)
        } finally {
            screenArea.height = 1600
        }
    }

    // A post with no answer stops holding New game back once its lifetime
    // runs out, and its message goes with it without another tap.
    function test_theHoldsMessageGoesWhenThePostRunsOut() {
        var check = findChild(seek, "postHoldCheck")
        SeekMemory.rememberPostingSeek(9101, 3, Date.now() - SeekMemory.postingLifetimeMs + 300)
        seek.submitSeek()
        compare(seek.formError, seek.postHoldMessage)
        compare(sentMessages, [])
        verify(check.running)
        tryCompare(seek, "formError", "", 3000)
        verify(!check.running)
        seek.submitSeek()
        compare(lastSent().type, "CreateSeek")
    }

    function submitKind(kind) {
        if (kind === "seek") {
            seek.submitSeek()
            return
        }
        seek.selectMode(kind)
        if (kind === "challenge") {
            findChild(seek, "usernameField").text = "Rival"
            seek.submitChallenge()
        } else if (kind === "open") {
            seek.submitOpenChallenge()
        } else {
            seek.submitComputerGame()
        }
    }

    // A reply changes the screen only when it answers the request it names
    // and the kind of game pending: a late or stray one is someone else's.
    function test_aReplyAnswersOnlyItsOwnRequest_data() {
        return [
            {tag: "seek taken", pending: "seek", reply: {type: "SeekCreated"}},
            {tag: "seek refused", pending: "seek", reply: {type: "SeekFailed", message: "No seek."}},
            {tag: "challenge sent", pending: "challenge", reply: {type: "ChallengeCreated", game_id: "chal0002"}},
            {tag: "challenge refused", pending: "challenge",
             reply: {type: "ChallengeCreateFailed", message: "No challenge."}},
            {tag: "challenge answered", pending: "challenge", created: true,
             reply: {type: "ChallengeResolved", game_id: "chal0002", error: "Rival declined the challenge."},
             stray: [{game_id: "chal0003"}]},
            {tag: "computer game", pending: "computer", reply: {type: "ComputerGameCreated", game_id: "ai000002"}},
            {tag: "link", pending: "open",
             reply: {type: "OpenChallengeCreated", game_id: "link0002", url: "https://lichess.org/link0002",
                     url_white: "https://lichess.org/link0002?color=white",
                     url_black: "https://lichess.org/link0002?color=black"}},
            {tag: "computer game refused", pending: "computer", reply: {type: "MatchCreationFailed", message: "No game."}},
            {tag: "link refused", pending: "open", reply: {type: "MatchCreationFailed", message: "No link."}}
        ]
    }

    function test_aReplyAnswersOnlyItsOwnRequest(data) {
        var opened = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { opened.push(gameId) }
        function state() {
            return JSON.stringify([seek.pendingAction, seek.waiting, seek.formError, seek.waitingLabel, seek.mode,
                                   seek.openChallengeUrls !== null, opened])
        }
        function reply(id, extra) {
            seek.handleMessage(Object.assign({}, data.reply, {request_id: id}, extra || {}))
        }
        try {
            // Another kind pending under the same number.
            submitKind(data.pending === "seek" ? "challenge" : "seek")
            var before = state()
            reply(seek.matchRequestId)
            compare(state(), before, "another kind")
            seek.cancelWaiting()

            submitKind(data.pending)
            var id = seek.matchRequestId
            if (data.created) seek.handleMessage({type: "ChallengeCreated", request_id: id, game_id: "chal0002"})
            before = state()
            reply(id + 100)
            compare(state(), before, "another request")
            ;(data.stray || []).forEach(function(extra) {
                reply(id, extra)
                compare(state(), before, JSON.stringify(extra))
            })
            reply(id)
            verify(state() !== before, "its own answer")
        } finally {
            seek.openGame = openGame
        }
    }

    // Lichess's own error, unasked, shows only while nothing is pending,
    // with a reason when it gives none; any other message leaves the form.
    function test_anErrorShowsOnlyWhenNothingIsPending() {
        seek.handleMessage({type: "SomethingElse", message: "Not for this screen."})
        compare(seek.formError, "")
        seek.handleMessage({type: "ErrorMsg", message: "Not signed in."})
        compare(seek.formError, "Not signed in.")
        seek.handleMessage({type: "ErrorMsg"})
        compare(seek.formError, "Lichess could not create that game.")
        seek.formError = ""
        requestSequence = 0
        seek.submitSeek()
        compare(seek.matchRequestId, 1)
        seek.handleMessage({type: "ErrorMsg", message: "Not signed in."})
        compare(seek.formError, "")
    }

    // A game that starts opens here only when this screen awaits it: a
    // lobby pairing that fits the seek (once Lichess took the seek, if it
    // came first), the link's game, or the challenged friend's game the
    // tablet can play. Anything else is left to Home.
    function test_aGameStartOpensOnlyWhatThisScreenAwaits() {
        var opened = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { opened.push(gameId) }
        function start(id, fields) {
            seek.handleMessage(Object.assign({type: "GameStarted", game_id: id}, fields || {}))
        }
        var lobby = {from_realtime_lobby: true, rated: false, speed: "rapid"}
        try {
            // Idle, with or without a link, other games are not ours.
            start("else0001", lobby)
            seek.selectMode("open")
            seek.openChallengeUrls = {game_id: "link0003", url: "https://lichess.org/link0003",
                                      url_white: "https://lichess.org/link0003?color=white",
                                      url_black: "https://lichess.org/link0003?color=black"}
            start("else0002", lobby)
            compare(opened, [])
            seek.openChallengeUrls = null
            seek.selectMode("seek")

            seek.submitSeek()
            start("early002", lobby)
            compare(opened, [], "before Lichess took the seek")
            seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
            compare(opened, ["early002"])

            seek.submitSeek()
            seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
            start("nolobby1", {from_realtime_lobby: false, rated: false, speed: "rapid"})
            start("unfit001", {from_realtime_lobby: true, rated: true, speed: "rapid"})
            start("unplay01", Object.assign({board_supported: false}, lobby))
            compare(opened, ["early002"])
            start("fits0001", Object.assign({board_supported: true}, lobby))
            compare(opened, ["early002", "fits0001"])

            seek.selectMode("challenge")
            findChild(seek, "usernameField").text = "Rival"
            seek.submitChallenge()
            seek.handleMessage({type: "ChallengeCreated", request_id: seek.matchRequestId, game_id: "chal0004"})
            start("chal0004", {board_supported: false})
            verify(!seek.cancelWaiting(), "an unplayable game is not opened on leaving")
            compare(opened, ["early002", "fits0001"])
        } finally {
            seek.openGame = openGame
        }
    }

    // A link made while another tab was looked at brings its own tab back,
    // on the page that shows it. A tab chosen before that turn runs keeps
    // its own first page.
    function test_aLinkMadeWhileAnotherTabIsOpenTurnsToIt_data() {
        return [
            {tag: "from the first page"},
            {tag: "from the last page", last: true},
            {tag: "another tab chosen at once", leave: true}
        ]
    }

    function test_aLinkMadeWhileAnotherTabIsOpenTurnsToIt(data) {
        var pager = findChild(seek, "seekFlickable")
        var share = findChild(seek, "openChallengeShare")
        seek.selectMode("open")
        seek.submitOpenChallenge()
        var id = seek.matchRequestId
        screenArea.height = 670
        try {
            seek.selectMode("computer")
            verify(waitForRendering(seek))
            verify(pager.pageCount > 1)
            if (data.last) {
                pager.lastPage()
                verify(pager.contentY > 0)
            } else {
                pager.moveTo(0)
                compare(pager.contentY, 0)
            }
            seek.handleMessage({type: "OpenChallengeCreated", request_id: id, game_id: "link0004",
                                url: "https://lichess.org/link0004", url_white: "https://lichess.org/link0004?color=white",
                                url_black: "https://lichess.org/link0004?color=black"})
            compare(seek.mode, "open")
            verify(share.visible)
            if (data.leave) {
                seek.selectMode("computer")
                verify(!share.visible)
                wait(50)
                compare(pager.contentY, 0)
                return
            }
            tryVerify(function() {
                var top = share.mapToItem(findChild(seek, "seekModePicker").parent, 0, 0).y
                return pager.pageIndexFor(top) > 0 &&
                    pager.contentY === pager.effectivePageStops[pager.pageIndexFor(top)]
            })
        } finally {
            screenArea.height = 1600
        }
    }

    // A refusal says what Lichess said, or, when it says nothing, which
    // request it refused.
    function test_aRefusalSaysWhatLichessSaid_data() {
        return [
            {tag: "seek", kind: "seek", type: "SeekFailed", fallback: "Lichess could not find an opponent."},
            {tag: "challenge", kind: "challenge", type: "ChallengeCreateFailed",
             fallback: "Lichess could not create the challenge."},
            {tag: "computer game", kind: "computer", type: "MatchCreationFailed",
             fallback: "Lichess could not create that game."},
            {tag: "link", kind: "open", type: "MatchCreationFailed", fallback: "Lichess could not create that game."}
        ]
    }

    function test_aRefusalSaysWhatLichessSaid(data) {
        submitKind(data.kind)
        seek.handleMessage({type: data.type, request_id: seek.matchRequestId, message: "Lichess's own reason."})
        compare(seek.formError, "Lichess's own reason.")
        compare(seek.mode, data.kind)
        seek.formError = ""
        submitKind(data.kind)
        seek.handleMessage({type: data.type, request_id: seek.matchRequestId})
        compare(seek.formError, data.fallback)
    }

    // A one-day correspondence post, once Lichess has it, goes Home like
    // any other.
    function test_aOneDayPostGoesHome() {
        var navigated = []
        seek.navigateTo = function(screen) { navigated.push(screen) }
        try {
            seek.rated = true
            chooseDays()
            findChild(seek, "daysFieldDecrease").clicked()
            findChild(seek, "daysFieldDecrease").clicked()
            compare(seek.clockDays, 1)
            seek.submitSeek()
            var requestId = lastSent().request_id
            compare(lastSent().days, 1)
            seek.handleMessage({type: "CorrespondenceSeekPosted", request_id: requestId, seek_id: "seek0002", days: 1})
            compare(navigated, ["HomeScreen.qml"])
            compare(SeekMemory.postedSeeks(), [{id: "seek0002", days: 1}])
            compare(seek.pendingAction, "")
        } finally {
            seek.navigateTo = function() {}
        }
    }

    // The first fitting pairing announced before Lichess took the seek is
    // the one that opens; a later one does not take its place.
    function test_theFirstEarlyPairingIsKept() {
        var opened = []
        var openGame = seek.openGame
        seek.openGame = function(gameId) { opened.push(gameId) }
        var lobby = {type: "GameStarted", from_realtime_lobby: true, rated: false, speed: "rapid"}
        try {
            seek.submitSeek()
            seek.handleMessage(Object.assign({game_id: "early004"}, lobby))
            seek.handleMessage(Object.assign({game_id: "early005"}, lobby))
            compare(opened, [])
            seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
            compare(opened, ["early004"])
        } finally {
            seek.openGame = openGame
        }
    }

    // The docked action names itself and, while a link or a computer game
    // is on its way, what it waits for; a one-day post reads as posting.
    function test_theDockedActionSaysWhatItIsDoing() {
        compare(findChild(seek, "findOpponentButton").text, "Find an opponent")
        seek.selectMode("challenge")
        compare(findChild(seek, "challengePlayerButton").text, "Send challenge")
        seek.selectMode("open")
        var link = findChild(seek, "openChallengeButton")
        compare(link.text, "Create link and QR code")
        seek.submitOpenChallenge()
        verify(link.visible)
        compare(link.text, "Creating link…")
        seek.cancelWaiting()
        seek.selectMode("computer")
        var computer = findChild(seek, "computerGameButton")
        compare(computer.text, "Start casual computer game")
        seek.submitComputerGame()
        verify(computer.visible)
        compare(computer.text, "Starting game…")
        seek.cancelWaiting()
        seek.selectMode("seek")
        chooseDays()
        findChild(seek, "daysField").text = "1"
        seek.submitSeek()
        compare(findChild(seek, "findOpponentButton").text, "Posting seek…")
    }

    // Lichess's eight computer levels, one tap each.
    function test_theComputerOffersLichessEightLevels() {
        var control = findChild(seek, "computerLevelControl")
        var levels = ["1", "2", "3", "4", "5", "6", "7", "8"]
        compare(control.options.map(function(option) { return option.id }), levels)
        compare(control.options.map(function(option) { return option.label }), levels)
    }

    // Custom stays open while its increment is stepped onto a preset's
    // values, as it does for its minutes.
    function test_steppingTheIncrementOntoAPresetKeepsCustomOpen() {
        seek.selectMode("challenge")
        findChild(seek, "timeControlCustom").clicked()
        findChild(seek, "minutesField").text = "5"
        findChild(seek, "incrementField").text = "2"
        findChild(seek, "incrementFieldIncrease").clicked()
        compare([seek.clockMinutes, seek.clockIncrement], [5, 3])
        verify(seek.customClock)
        verify(findChild(seek, "customClockEditor").visible)
    }

    // While a request waits, its status replaces the whole form.
    function test_aStatusReplacesTheWholeForm() {
        seek.submitSeek()
        verify(findChild(seek, "matchStatusPanel").visible)
        ;["seekModePicker", "timeControlSection", "seekRatingRange", "variantControl", "gamePreferences"]
            .forEach(function(name) { verify(!findChild(seek, name).visible, name) })
    }

    // Portrait lays the four ways to start a game out two by two.
    function test_portraitOffersTheFourWaysTwoByTwo() {
        var picker = findChild(seek, "seekModePicker")
        verify(waitForRendering(seek))
        var at = ["seek", "challenge", "open", "computer"].map(function(id) {
            return findChild(picker, "seekMode_" + id).mapToItem(picker, 0, 0)
        })
        compare([at[1].y, at[2].x, at[3].x, at[3].y], [at[0].y, at[0].x, at[1].x, at[2].y])
        verify(at[1].x > at[0].x && at[2].y > at[0].y)
    }

    // An error spans the page between its margins in portrait; turned, it
    // sits beside the action it is about, centred on it.
    function test_theErrorSpansThePageOrSitsBesideItsAction() {
        var error = findChild(seek, "seekErrorText")
        var dock = findChild(seek, "seekActionDock")
        seek.formError = "Choose a clock again."
        verify(error.visible)
        compare(error.width, seek.width - theme.pageSideMargin * 2)
        try {
            screenArea.width = 1696
            screenArea.height = 858
            verify(seek.errorBesideAction)
            verify(error.height < dock.height)
            verify(Math.abs(error.y + error.height / 2 - (dock.y + dock.height / 2)) < 0.5,
                   "error " + error.y + "+" + error.height + ", action " + dock.y + "+" + dock.height)
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // The clock's two steppers share their row evenly, and the days stepper
    // keeps a clock stepper's width; a note holding a control's place fills
    // that control's column.
    function test_stepperAndNoteWidthsMatchTheirColumns() {
        var colorWidth = findChild(seek, "colorControl").width
        compare(findChild(seek, "seekRatingRangeNote").width, colorWidth)
        findChild(seek, "timeControlCustom").clicked()
        var editor = findChild(seek, "customClockEditor")
        var half = (editor.width - editor.spacing) / 2
        compare(findChild(seek, "minutesField").parent.parent.width, half)
        compare(findChild(seek, "incrementField").parent.parent.width, half)
        chooseDays()
        compare(findChild(seek, "daysField").parent.parent.width, half)
        compare(findChild(seek, "seekColorNote").width, colorWidth)
    }

    // A tile shows its selection by border and weight alone: the selected
    // tile's border is thick, and its caption bold where the bold caption
    // fits inside that border, regular otherwise; every other tile keeps a
    // thin outline, a bold clock and a regular caption. On the Paper Pro
    // Move a challenge's five tiles leave "UltraBullet" 154 px inside the
    // border, where bold needs 154.3: it shows regular there, and bold where
    // four tiles leave more room (round 260).
    function test_aTileShowsItsSelectionByBorderAndWeightAlone_data() {
        return [
            {tag: "954x1696 challenge", w: 954, h: 1696, mode: "challenge", bold: false},
            {tag: "954x1696 seek", w: 954, h: 1696, mode: "seek", bold: true},
            {tag: "1696x954 challenge", w: 1696, h: 954, mode: "challenge", bold: true}
        ]
    }

    function test_aTileShowsItsSelectionByBorderAndWeightAlone(data) {
        try {
            screenArea.width = data.w
            screenArea.height = data.h
            var screen = openAgain()
            screen.mode = data.mode
            findChild(screen, "timeControlCustom").clicked()
            findChild(screen, "minutesField").text = "0.25"
            findChild(screen, "incrementField").text = "0"
            var custom = findChild(screen, "timeControlCustom")
            verify(custom.selected)
            var caption = custom.contentItem.children[0].children[1]
            compare(caption.text, "UltraBullet")
            compare(caption.font.bold, data.bold)
            compare(caption.font.pixelSize, theme.fontSmall)
            verify(caption.contentWidth <= caption.width + 0.5, caption.contentWidth + " > " + caption.width)
            var left = caption.mapToItem(custom, 0, 0).x + (caption.width - caption.contentWidth) / 2
            verify(left >= custom.selectedBorder + 0.5, "the caption reaches the border at " + left)
            verify(left + caption.contentWidth <= custom.width - custom.selectedBorder - 0.5,
                   "the caption reaches the border at " + (left + caption.contentWidth))
            var tiles = 0
            var flow = custom.parent
            for (var i = 0; i < flow.children.length; ++i) {
                var tile = flow.children[i]
                if (tile.selected === undefined || !tile.visible) continue
                tiles++
                var column = tile.contentItem.children[0]
                verify(column.children[0].font.bold, tile.objectName + " clock is bold")
                if (tile.selected) {
                    compare(tile.background.border.width, tile.selectedBorder)
                } else {
                    verify(tile.background.border.width >= 1, tile.objectName + " keeps its outline")
                    verify(tile.background.border.width < tile.selectedBorder, tile.objectName)
                    verify(!column.children[1].font.bold, tile.objectName + " caption is regular")
                }
            }
            verify(tiles >= 5, tiles + " tiles")
        } finally {
            screenArea.width = 960
            screenArea.height = 1600
        }
    }

    // lila refuses a real-time seek whose side goes against the account's
    // colour balance; New game says what Lichess asks and the way on, and
    // the refusal goes once that side or Random is chosen.
    function test_colorBalanceRefusalNamesTheWayOn() {
        seek.selectedColor = "white"
        seek.submitSeek()
        compare(sentMessages[0].color, "white")
        seek.handleMessage({type: "SeekFailed", request_id: sentMessages[0].request_id,
                            message: "You must also play some games as black"})
        compare(seek.pendingAction, "")
        compare(seek.formError, "Lichess asks you to play some games as Black too. Choose Black or Random.")
        verify(findChild(seek, "findOpponentButton").enabled)
        seek.selectedColor = "random"
        compare(seek.formError, "")

        seek.selectedColor = "black"
        seek.submitSeek()
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "You must also play some games as white."})
        compare(seek.formError, "Lichess asks you to play some games as White too. Choose White or Random.")
        seek.selectedColor = "black"
        compare(seek.formError, "Lichess asks you to play some games as White too. Choose White or Random.")
        seek.selectedColor = "white"
        compare(seek.formError, "")

        // lila names the side as scalachess's Color enum prints it: "Black".
        seek.submitSeek()
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "You must also play some games as Black"})
        compare(seek.formError, "Lichess asks you to play some games as Black too. Choose Black or Random.")
        seek.selectedColor = "black"
        compare(seek.formError, "")

        // Any other refusal is shown as Lichess gave it.
        seek.submitSeek()
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "You must also play some games as purple"})
        compare(seek.formError, "You must also play some games as purple")
    }

    // A seek by days sends no side (Lichess picks it), so the colour
    // refusal goes with it; a real-time clock again does not bring it back.
    function test_colorRefusalGoesWithADaysSeek() {
        seek.selectedColor = "white"
        seek.submitSeek()
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "You must also play some games as Black"})
        compare(seek.formError, "Lichess asks you to play some games as Black too. Choose Black or Random.")
        chooseDays()
        verify(seek.correspondenceActive)
        compare(seek.formError, "")
        seek.choosePreset(10, 0)
        verify(!seek.correspondenceActive)
        compare(seek.selectedColor, "white")
        compare(seek.formError, "")
    }

    // lila refuses a challenge to a name with no enabled account behind it
    // in bare words: New game names the player in a sentence and the way on,
    // and keeps the name to correct. Other refusals stay Lichess's own.
    function test_aChallengeToAnUnknownNameSaysWhy() {
        seek.selectMode("challenge")
        var field = findChild(seek, "usernameField")
        field.text = "nobody_here"
        seek.submitChallenge()
        compare(lastSent().type, "CreateChallenge")
        seek.handleMessage({type: "ChallengeCreateFailed", request_id: lastSent().request_id,
                            message: "No such user: nobody_here"})
        compare(seek.pendingAction, "")
        compare(seek.formError, "Lichess has no active account named nobody_here. Check the username.")
        compare(field.text, "nobody_here")
        var error = findChild(seek, "seekErrorText")
        verify(waitForRendering(seek))
        verify(error.visible && !error.truncated && error.lineCount <= 3)
        seek.submitChallenge()
        seek.handleMessage({type: "ChallengeCreateFailed", request_id: lastSent().request_id,
                            message: "nobody_here does not accept challenges."})
        compare(seek.formError, "nobody_here does not accept challenges.")
    }

    // lila refuses a correspondence seek while the account plays as many
    // games as it allows, in bare words: New game says what they mean.
    function test_aSeekRefusedForTooManyGamesSaysWhy() {
        chooseDays()
        seek.submitSeek()
        verify(lastSent().days > 0)
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "Already playing too many games"})
        compare(seek.pendingAction, "")
        compare(seek.formError, "This account is playing as many games as Lichess allows. Finish one first.")
        var error = findChild(seek, "seekErrorText")
        verify(waitForRendering(seek))
        verify(error.visible && !error.truncated && error.lineCount <= 3)
    }

    // lila refuses any seek while a game with a clock against a person is on
    // the account's move or was just moved (NoCurrentGame), with 403 "You are
    // already playing NAME", a title before the name, "Anon." for no account.
    // New game says it in a sentence with the way on, in three lines at most.
    function test_aSeekRefusedForAGameInProgressSaysWhy_data() {
        return [
            {tag: "real-time, titled", days: false, name: "GM Abcdefghijklmnopqrstu",
             text: "Lichess won't pair you while your game against GM Abcdefghijklmnopqrstu is going on. " +
                   "Finish it first."},
            {tag: "days, no account", days: true, name: "Anon.",
             text: "Lichess won't pair you while your game against an anonymous player is going on. " +
                   "Finish it first."}
        ]
    }

    function test_aSeekRefusedForAGameInProgressSaysWhy(data) {
        if (data.days) chooseDays()
        seek.submitSeek()
        compare(lastSent().days > 0, data.days)
        seek.handleMessage({type: "SeekFailed", request_id: lastSent().request_id,
                            message: "You are already playing " + data.name})
        compare(seek.pendingAction, "")
        compare(seek.formError, data.text)
        var error = findChild(seek, "seekErrorText")
        verify(waitForRendering(seek))
        verify(error.visible && !error.truncated && error.lineCount <= 3)
    }
}

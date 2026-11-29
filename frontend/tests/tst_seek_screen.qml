import QtQuick 2.5
import QtTest 1.2
import "../ui"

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

    function init() {
        sentMessages = []
        seek.pendingAction = ""
        seek.formError = ""
        seek.rated = false
        seek.selectedColor = "random"
        seek.openChallengeUrls = null
        seek.openChallengeSummary = ""
        seek.matchSummary = ""
        seek.clearWaiting()
        seek.seekEnded = false
        seek.mode = "seek"
        seek.customClock = false
        seek.computerLevel = 3
        findChild(seek, "minutesField").text = "10"
        findChild(seek, "incrementField").text = "0"
        findChild(seek, "usernameField").text = ""
        seek.dismissKeyboard()
    }

    function inPage(item) {
        var pager = findChild(seek, "seekFlickable")
        var y = item.mapToItem(pager, 0, 0).y
        return item.visible && y >= -0.5 && y + item.height <= pager.visiblePageHeight + 0.5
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
            {tag: "link with its QR code", mode: "open", share: true}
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
        verify(waitForRendering(seek))
        mouseClick(tab, tab.width / 2, tab.height / 2)
        compare(seek.mode, data.mode)
        if (data.custom) findChild(seek, "timeControlCustom").clicked()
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
        verify(inPage(primaryButton(data.mode)))
        verify(inPage(findChild(seek, "timeControlGrid")))
        if (data.custom) verify(inPage(findChild(seek, "customClockEditor")))
    }

    // Smaller canvases still page, but only between groups: a page never
    // starts inside the tiles, a form section, or an action.
    function test_overflowPagesBetweenGroups() {
        var pager = findChild(seek, "seekFlickable")
        var column = findChild(seek, "timeControlSection").parent
        seek.selectMode("computer")
        findChild(seek, "timeControlCustom").clicked()
        screenArea.height = 900
        try {
            verify(waitForRendering(seek))
            verify(pager.pageCount > 1)
            var starts = []
            for (var i = 0; i < column.children.length; ++i) {
                if (column.children[i].visible) starts.push(column.children[i].y)
            }
            var stops = pager.effectivePageStops
            for (var page = 1; page < stops.length - 1; ++page) {
                verify(starts.some(function(y) { return Math.abs(y - stops[page]) < 1 }),
                       "page " + (page + 1) + " starts at " + stops[page])
            }
            while (pager.currentPage < pager.pageCount) pager.pageDown()
            verify(inPage(findChild(seek, "computerGameButton")))
            seek.selectMode("challenge")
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

    function test_incrementStepperStopsAtTheModeLimit_data() {
        return [{tag: "quick pairing", mode: "seek", limit: 180},
                {tag: "challenge", mode: "challenge", limit: 60}]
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

    function test_incrementLimitMatchesTheChosenAction() {
        findChild(seek, "minutesField").text = "1"
        findChild(seek, "incrementField").text = "120"
        seek.submitSeek()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "CreateSeek")

        seek.pendingAction = ""
        sentMessages = []
        findChild(seek, "usernameField").text = "opponent"
        seek.submitChallenge()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Increment must be between 0 and 60.")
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
        function revealButton() {
            var top = button.mapToItem(pager, 0, 0).y + pager.contentY
            pager.showPageContaining(top, button.height)
            pager.reveal(top, button.height)
            tryVerify(function() { return inPage(button) })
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
        var back = findChild(seek, "matchBackButton")
        var send = findChild(seek, "challengePlayerButton")
        seek.selectMode("challenge")
        verify(waitForRendering(seek))
        var offset = pager.contentY

        seek.submitChallenge()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Enter the Lichess username you want to challenge.")
        tryVerify(function() { return error.visible && error.y >= pager.y + pager.height })
        verify(error.y + error.height <= back.y)
        compare(pager.contentY, offset)
        verify(waitForRendering(seek))
        // The message reads as feedback on the action right above it.
        verify(inPage(send))
        verify(error.y - send.mapToItem(seek, 0, send.height).y <= 96)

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
             summary: "15+10 Rapid · Rated · Black", status: "Waiting for an opponent..."},
            {tag: "challenge", direct: true, title: "Challenge",
             summary: "Friend_1 · 15+10 Rapid · Rated · Black", status: "Challenge sent, waiting for a reply..."}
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

    function test_computerLevelIsValidatedBeforeSending() {
        seek.computerLevel = 9
        seek.submitComputerGame()
        compare(sentMessages.length, 0)
        compare(seek.formError, "Computer level must be a whole number from 1 to 8.")

        var levels = findChild(seek, "computerLevelControl")
        verify(levels.visible)
        verify(levels.width / 8 >= 96 && levels.height >= 96)
        mouseClick(levels, levels.width * 7.5 / 8, levels.height / 2)
        compare(seek.computerLevel, 8)
        seek.selectedColor = "black"
        seek.submitComputerGame()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "ChallengeAi")
        compare(sentMessages[0].level, 8)
        compare(sentMessages[0].color, "black")
    }
}

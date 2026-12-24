import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "SettingsScreen"
    when: windowShown
    visible: true
    width: 960
    // The screen fills the case. In the app it sits under the 96 px top bar,
    // so this is its height on the Paper Pro Move.
    height: 1600
    property var sentMessages: []
    property var applied: []

    readonly property var toggleNames: [
        "darkModeSetting",
        "minimalHighlightsSetting",
        "coordinatesSetting",
        "capturedPiecesSetting",
        "lastMoveSetting",
        "premovesSetting",
        "liveClockSetting",
        "confirmResignSetting"
    ]

    Theme {
        id: theme
    }

    BoardStyle {
        id: optionList
    }

    Component {
        id: styleComponent
        BoardStyle {}
    }

    SettingsScreen {
        id: settings
        width: 960
        height: 1696
        backendSender: function(message) { testCase.sentMessages.push(message) }
        navigateTo: function() {}
        toggleDarkMode: function() { testCase.applied.push(["darkMode"]) }
        setMinimalHighlights: function(value) { testCase.applied.push(["minimalHighlights", value]) }
        setShowCoordinates: function(value) { testCase.applied.push(["showCoordinates", value]) }
        setShowCapturedPieces: function(value) { testCase.applied.push(["showCapturedPieces", value]) }
        setHighlightLastMove: function(value) { testCase.applied.push(["highlightLastMove", value]) }
        setAutoQueen: function(value) { testCase.applied.push(["autoQueen", value]) }
        setConfirmMoves: function(value) { testCase.applied.push(["confirmMoves", value]) }
        setPremovesEnabled: function(value) { testCase.applied.push(["premovesEnabled", value]) }
        setLiveClockEnabled: function(value) { testCase.applied.push(["liveClockEnabled", value]) }
        setConfirmResign: function(value) { testCase.applied.push(["confirmResign", value]) }
        setBoardTheme: function(value) { testCase.applied.push(["boardTheme", value]) }
        setPieceSet: function(value) { testCase.applied.push(["pieceSet", value]) }
    }

    Component {
        id: sizedViewport
        Item {
            SettingsScreen {
                anchors.fill: parent
                username: "someone"
            }
        }
    }

    function init() {
        sentMessages = []
        applied = []
        settings.saveError = ""
        settings.logOutPending = false
        settings.logOutError = ""
        settings.lastChangedControl = null
        settings.showConfirmMovesChoice = false
        settings.showAutoQueenChoice = false
        settings.confirmMoves = "correspondence"
        settings.autoQueen = "premove"
        findChild(settings, "settingsLogOutAction").reset()
        var pager = findChild(settings, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        pager.moveTo(0)
    }

    function contentY(screen, item) {
        return item.mapToItem(findChild(screen, "settingsColumn"), 0, 0).y
    }

    function showControl(screen, item) {
        screen.showControl(item)
        verify(fullyVisible(screen, item), item.objectName + " is not on the shown page")
    }

    function fullyVisible(screen, item) {
        var pager = findChild(screen, "settingsFlickable")
        var viewport = findChild(pager, "pagedViewport")
        var top = contentY(screen, item)
        return top >= pager.contentY - 0.5 &&
            top + item.height <= pager.contentY + viewport.height + 0.5
    }

    function controlsOf(screen) {
        var names = toggleNames.concat(["autoQueenSetting", "confirmMovesSetting", "appearanceBoardPreview", "settingsLogOutAction",
                                        "settingsSignOut", "aboutSection"])
        for (var b = 0; b < optionList.boardOptions.length; ++b)
            names.push("boardThemeOption-" + optionList.boardOptions[b].id)
        for (var p = 0; p < optionList.pieceOptions.length; ++p)
            names.push("pieceSetOption-" + optionList.pieceOptions[p].id)
        var controls = []
        for (var i = 0; i < names.length; ++i) {
            var control = findChild(screen, names[i])
            verify(control !== null, names[i] + " is missing")
            controls.push(control)
        }
        return controls
    }

    function squaresIn(item, found) {
        found = found || []
        for (var i = 0; i < item.children.length; ++i) {
            var child = item.children[i]
            if (child.lightSquareColor !== undefined && child.pieceCode !== undefined) found.push(child)
            else squaresIn(child, found)
        }
        return found
    }

    // A selected choice reads three ways at once: the heavy outline, a bold
    // label and a filled radio. An unselected one shows none of them.
    function verifySelectionMarks(tile) {
        var label = findChild(tile, "settingsChoiceLabel")
        compare(tile.border.width, tile.selected ? theme.settingsSelectedBorder : 1)
        compare(label.font.bold, tile.selected)
        verify(label.font.pixelSize >= theme.fontSmall)
        compare(findChild(tile, "settingsChoiceRadioDot").visible, tile.selected)
    }

    function previewSquares(screen) {
        return squaresIn(findChild(findChild(screen, "appearanceBoardPreview"), "previewSquares"))
    }

    // The preview's squares are large enough that BoardSquare's own 0.28 rule
    // draws every in-square coordinate at fontSmall or more. Its 22 px floor
    // is below fontSmall, so a label this large cannot come from the floor.
    function verifyPreviewCoordinatesReadable(screen) {
        var squares = previewSquares(screen)
        compare(squares.length, 64)
        var labels = 0
        for (var i = 0; i < squares.length; ++i) {
            verify(squares[i].width >= 107, "preview squares are only " + squares[i].width + " px")
            var texts = [findChild(squares[i], "rankLabel"), findChild(squares[i], "fileLabel")]
            for (var t = 0; t < texts.length; ++t) {
                if (!texts[t].visible) continue
                labels++
                verify(texts[t].font.pixelSize >= theme.fontSmall,
                       squares[i].squareName + " coordinate is " + texts[t].font.pixelSize + " px")
            }
        }
        // a8-a1 and a1-h1: the a1 corner carries both.
        compare(labels, 16)
    }

    // Every page shows whole controls and whole sections: nothing is cut at the
    // page edge, and every control is reachable on some page.
    function verifyPagesKeepControlsWhole(screen) {
        var pager = findChild(screen, "settingsFlickable")
        var viewport = findChild(pager, "pagedViewport")
        var controls = controlsOf(screen)
        var cards = ["appearanceSection", "boardThemeControl", "pieceSetControl", "displaySection",
                     "gameplaySection", "aboutSection", "accountGroup"]
        var seen = {}
        pager.moveTo(0)
        for (var page = 1; page <= pager.pageCount; ++page) {
            compare(pager.currentPage, page)
            var top = pager.contentY
            var bottom = top + viewport.height
            verify(viewport.height <= pager.pageHeight + 0.5)
            for (var i = 0; i < controls.length; ++i) {
                var y = contentY(screen, controls[i])
                var overlap = Math.min(bottom, y + controls[i].height) - Math.max(top, y)
                if (overlap <= 0.5) continue
                if (controls[i].height > pager.pageHeight + 0.5) {
                    // Taller than a page (the board in landscape): it opens
                    // a page of its own and runs on from there.
                    if (y < top - 0.5) continue
                    verify(Math.abs(y - top) <= 0.5, controls[i].objectName + " taller than a page starts inside page " + page)
                    seen[controls[i].objectName] = true
                    continue
                }
                verify(y >= top - 0.5 && y + controls[i].height <= bottom + 0.5,
                       controls[i].objectName + " is cut on page " + page)
                seen[controls[i].objectName] = true
            }
            for (var c = 0; c < cards.length; ++c) {
                var card = findChild(screen, cards[c])
                var cardY = contentY(screen, card)
                // The account group pages with room for the Cancel row an
                // armed sign-out adds; where that does not fit a page it
                // breaks between the About card and the button.
                var planned = card.height
                if (cards[c] === "accountGroup" && !screen.logOutArmed)
                    planned += theme.touchTarget + theme.spacingXs
                if (planned > pager.pageHeight + 0.5) continue
                var cardOverlap = Math.min(bottom, cardY + card.height) - Math.max(top, cardY)
                if (cardOverlap <= 0.5) continue
                verify(cardY >= top - 0.5 && cardY + card.height <= bottom + 0.5,
                       cards[c] + " is cut on page " + page)
            }
            if (page < pager.pageCount) {
                pager.pageDown()
                verify(pager.contentY - top <= pager.pageHeight + 0.5, "page " + page + " skips content")
            }
        }
        for (var j = 0; j < controls.length; ++j)
            verify(seen[controls[j].objectName], controls[j].objectName + " never appears whole")
        pager.moveTo(0)
    }

    function test_settingsRowsToggleFromAnywhere() {
        for (var i = 0; i < toggleNames.length; ++i) {
            var row = findChild(settings, toggleNames[i])
            verify(row !== null, toggleNames[i])
            verify(row.height >= theme.touchTarget)
            var button = findChild(row, "settingsToggleButton")
            verify(button !== null)
            compare(button.height, theme.settingsSwitchHeight)
            compare(button.width, theme.settingsSwitchWidth)
            compare(button.radius, button.height / 2)
            verify(button.x + button.width <= row.width + 0.5)
            var label = findChild(row, "settingsToggleLabel")
            var description = findChild(row, "settingsToggleDescription")
            verify(!label.truncated, toggleNames[i] + " label is truncated")
            verify(description.text.length > 0, toggleNames[i] + " has no explanation")
            verify(!description.truncated, toggleNames[i] + " explanation is truncated")
            verify(description.font.pixelSize >= theme.fontSmall)
            // The pill alone carries the state: knob side and track fill.
            verify(findChild(row, "settingsToggleState") === null, toggleNames[i] + " repeats the state as a word")
            var knob = findChild(row, "settingsToggleKnob")
            if (row.value) verify(knob.x > button.width / 2, toggleNames[i] + " knob is not on the right")
            else verify(knob.x + knob.width < button.width / 2, toggleNames[i] + " knob is not on the left")
            compare(button.color, row.value ? theme.accentBackground : theme.buttonBackground)

            // The label side of the row is as tappable as the switch.
            showControl(settings, row)
            applied = []
            mouseClick(row, theme.spacingXs, row.height / 2)
            compare(applied.length, 1, toggleNames[i] + " did not toggle from its label")
            mouseClick(button, button.width / 2, button.height / 2)
            compare(applied.length, 2, toggleNames[i] + " did not toggle from its switch")
        }
        compare(applied[0][0], "confirmResign")
        compare(applied[0][1], !settings.confirmResign)
    }

    function test_toggleRowsWriteTheInvertedValue_data() {
        return [
            {tag: "minimal highlights", row: "minimalHighlightsSetting", key: "minimalHighlights", property: "minimalHighlights"},
            {tag: "coordinates", row: "coordinatesSetting", key: "showCoordinates", property: "showCoordinates"},
            {tag: "captured pieces", row: "capturedPiecesSetting", key: "showCapturedPieces", property: "showCapturedPieces"},
            {tag: "last move", row: "lastMoveSetting", key: "highlightLastMove", property: "highlightLastMove"},
            {tag: "premoves", row: "premovesSetting", key: "premovesEnabled", property: "premovesEnabled"},
            {tag: "live clock", row: "liveClockSetting", key: "liveClockEnabled", property: "liveClockEnabled"},
            {tag: "resign guard", row: "confirmResignSetting", key: "confirmResign", property: "confirmResign"}
        ]
    }

    function test_toggleRowsWriteTheInvertedValue(data) {
        var row = findChild(settings, data.row)
        compare(row.value, settings[data.property])
        row.toggled()
        compare(applied.length, 1)
        compare(applied[0][0], data.key)
        compare(applied[0][1], !settings[data.property])
        compare(settings.lastChangedControl, row)
    }

    // lila's choices for autoQueen and submitMove: one row naming the current
    // choice opens them, each a 96 px row; a pick saves it and closes the list.
    function test_eachChoiceRowOpensItsChoices_data() {
        return [
            {tag: "auto-queen", row: "autoQueenSetting", prefix: "autoQueen", title: "Auto-queen",
                property: "autoQueen", current: "premove", key: "autoQueen",
                labels: {never: "Never", premove: "When premoving", always: "Always"}, pick: "always"},
            {tag: "confirm moves", row: "confirmMovesSetting", prefix: "confirmMoves", title: "Confirm moves",
                property: "confirmMoves", current: "correspondence", key: "confirmMoves",
                labels: {never: "Never", correspondence: "Correspondence only",
                         correspondence_unlimited: "Correspondence and unlimited", always: "Always"},
                pick: "correspondence_unlimited"}
        ]
    }

    function test_eachChoiceRowOpensItsChoices(data) {
        var row = findChild(settings, data.row)
        verify(row !== null)
        verify(row.height >= theme.touchTarget)
        compare(row.title, data.title)
        // The current choice is the row's second line, where switches explain.
        compare(row.subtitle, data.labels[data.current])
        for (var named in data.labels) {
            settings[data.property] = named
            compare(row.subtitle, data.labels[named], named)
        }
        // A value the list does not offer names nothing rather than failing.
        settings[data.property] = "later"
        compare(row.subtitle, "")
        settings[data.property] = data.current
        verify(row.chevron)
        verify(!findChild(row, "listRowTitle").truncated)
        verify(findChild(row, "listRowSubtitle").font.pixelSize >= theme.fontSmall)
        verify(!findChild(row, "listRowSubtitle").truncated)
        // Text lines up with the switch rows of the same card, at about their
        // height, so the card keeps its page.
        var neighbour = findChild(settings, "premovesSetting")
        verify(row.height <= neighbour.height + theme.spacingXs, row.height + " vs " + neighbour.height)
        fuzzyCompare(findChild(row, "listRowTitle").mapToItem(settings, 0, 0).x,
                     findChild(neighbour, "settingsToggleLabel").mapToItem(settings, 0, 0).x, 0.5)

        showControl(settings, row)
        mouseClick(row, row.width / 2, row.height / 2)
        var loader = findChild(settings, data.prefix + "ChoiceLoader")
        verify(loader.item !== null && waitForRendering(loader.item))
        compare(loader.item.title, data.title)
        verify(findChild(loader.item, data.prefix + "ChoiceDescription").text.length > 0)
        var count = 0
        for (var id in data.labels) {
            var option = findChild(loader.item, data.prefix + "Option-" + id)
            verify(option !== null, id)
            compare(option.title, data.labels[id])
            verify(option.height >= theme.touchTarget)
            verify(!findChild(option, "listRowTitle").truncated, id)
            verify(findChild(option, "listRowSubtitle").font.pixelSize >= theme.fontSmall)
            verify(option.subtitle.length > 0, id)
            verify(!findChild(option, "listRowSubtitle").truncated, id)
            compare(option.checked, id === data.current)
            compare(option.highlighted, id === data.current)
            count += 1
        }
        compare(findChild(loader.item, data.prefix + "Option-later"), null)
        compare(applied, [])

        var pick = findChild(loader.item, data.prefix + "Option-" + data.pick)
        mouseClick(pick, pick.width / 2, pick.height / 2)
        compare(applied, [[data.key, data.pick]])
        compare(settings.lastChangedControl, row)
        verify(loader.item === null)

        // The current choice closes the list without a save.
        settings[data.property] = data.pick
        compare(row.subtitle, data.labels[data.pick])
        row.clicked()
        verify(loader.item !== null)
        findChild(loader.item, data.prefix + "Option-" + data.pick).clicked()
        compare(applied.length, 1)
        verify(loader.item === null)
        row.clicked()
        findChild(loader.item, data.prefix + "ChoiceClose").clicked()
        verify(loader.item === null)
        compare(applied.length, 1)
    }

    function test_appearancePickersUseRealSamples() {
        var boardControl = findChild(settings, "boardThemeControl")
        var pieceControl = findChild(settings, "pieceSetControl")
        verify(boardControl !== null && pieceControl !== null)

        for (var b = 0; b < optionList.boardOptions.length; ++b) {
            var option = optionList.boardOptions[b]
            var tile = findChild(settings, "boardThemeOption-" + option.id)
            verify(tile !== null, option.id)
            compare(tile.radius, theme.compactControlRadius)
            verify(tile.height >= theme.touchTarget && tile.width >= theme.touchTarget)
            verify(!findChild(tile, "settingsChoiceLabel").truncated, option.id + " label is truncated")
            compare(tile.selected, option.id === settings.boardTheme)
            verifySelectionMarks(tile)
            var style = createTemporaryObject(styleComponent, testCase, {boardTheme: option.id})
            var sample = findChild(tile, "settingsChoiceSample")
            var squares = squaresIn(sample)
            compare(squares.length, 4)
            for (var s = 0; s < squares.length; ++s) {
                compare(squares[s].lightSquareColor, style.lightSquare)
                compare(squares[s].darkSquareColor, style.darkSquare)
                // A checker that starts light at the top left, as a8 does
                // from White's side.
                var at = squares[s].mapToItem(sample, 0, 0)
                var column = Math.round(at.x / squares[s].width)
                var rank = Math.round(at.y / squares[s].height)
                compare(squares[s].isLight, (column + rank) % 2 === 0, option.id + " square " + s)
                // Two by two, the squares fill the sample.
                fuzzyCompare(squares[s].width, sample.width / 2, 0.5)
                fuzzyCompare(squares[s].height, sample.height / 2, 0.5)
            }
            applied = []
            showControl(settings, tile)
            mouseClick(tile, tile.width / 2, tile.height / 2)
            compare(applied, [["boardTheme", option.id]])
            compare(settings.lastChangedControl, tile)
        }

        for (var p = 0; p < optionList.pieceOptions.length; ++p) {
            var pieces = optionList.pieceOptions[p]
            var pieceTile = findChild(settings, "pieceSetOption-" + pieces.id)
            verify(pieceTile !== null, pieces.id)
            compare(pieceTile.radius, theme.compactControlRadius)
            verify(pieceTile.height >= theme.touchTarget && pieceTile.width >= theme.touchTarget)
            verify(!findChild(pieceTile, "settingsChoiceLabel").truncated, pieces.id + " label is truncated")
            compare(pieceTile.selected, pieces.id === settings.pieceSet)
            verifySelectionMarks(pieceTile)
            var pieceSample = findChild(pieceTile, "settingsChoiceSample")
            var samples = squaresIn(pieceSample)
            verify(samples.length >= 3)
            for (var k = 0; k < samples.length; ++k) {
                compare(samples[k].pieceSet, pieces.id)
                verify(samples[k].pieceCode.length > 0)
                // The pieces stand on alternating squares, light first.
                var column2 = Math.round(samples[k].mapToItem(pieceSample, 0, 0).x / samples[k].width)
                compare(samples[k].isLight, column2 % 2 === 0, pieces.id + " sample " + k)
            }
            applied = []
            showControl(settings, pieceTile)
            mouseClick(pieceTile, pieceTile.width / 2, pieceTile.height / 2)
            compare(applied, [["pieceSet", pieces.id]])
        }
    }

    // Each picker's tiles share its width: the last tile in a row ends at the
    // picker's right edge, whatever the number of columns.
    function test_appearanceTilesFillTheirPicker_data() {
        return [
            {tag: "Paper Pro Move", width: 960, height: 1696},
            {tag: "reMarkable 2", width: 1404, height: 1776},
            {tag: "Paper Pro", width: 1620, height: 2064},
            {tag: "Move landscape", width: 1696, height: 864}
        ]
    }

    function test_appearanceTilesFillTheirPicker(data) {
        var screen = createTemporaryObject(sizedViewport, testCase, {width: data.width, height: data.height}).children[0]
        verify(waitForRendering(screen))
        var pickers = [["boardThemeControl", "boardThemeOption-", optionList.boardOptions],
                       ["pieceSetControl", "pieceSetOption-", optionList.pieceOptions]]
        for (var p = 0; p < pickers.length; ++p) {
            var control = findChild(screen, pickers[p][0])
            var right = 0
            for (var i = 0; i < pickers[p][2].length; ++i) {
                var tile = findChild(screen, pickers[p][1] + pickers[p][2][i].id)
                verify(tile.x >= -0.5, tile.objectName)
                right = Math.max(right, tile.x + tile.width)
            }
            fuzzyCompare(right, control.width, 0.5, pickers[p][0] + " with " + control.columns + " columns")
        }
    }

    // A new screen opens on its rows: no choice list open, no sign-out under way.
    function test_aNewScreenOpensOnItsRows() {
        var screen = createTemporaryObject(sizedViewport, testCase, {width: 960, height: 1696}).children[0]
        verify(waitForRendering(screen))
        compare(findChild(screen, "autoQueenChoiceLoader").item, null)
        compare(findChild(screen, "confirmMovesChoiceLoader").item, null)
        verify(!screen.logOutPending)
        verify(screen.canNavigateHome)
        compare(screen.navigationBackLabel, "Home")
        var primary = findChild(findChild(screen, "settingsLogOutAction"), "confirmActionPrimary")
        verify(primary.enabled)
        compare(primary.text, "Sign out")
    }

    // A failed save brings the restored control back into view, even from
    // the last page to the first. Dismissing the notice afterwards leaves the
    // reader where they are.
    function test_aFailedSaveOnTheFirstPageReturnsThere() {
        var pager = findChild(settings, "settingsFlickable")
        var row = findChild(settings, "darkModeSetting")
        var stops = pager.effectivePageStops
        verify(stops.length > 2)
        verify(contentY(settings, row) < stops[1])
        row.toggled()
        compare(settings.lastChangedControl, row)
        pager.moveTo(stops[stops.length - 1])
        verify(!fullyVisible(settings, row))

        settings.saveError = "failed to save settings: Storage unavailable"
        tryVerify(function() { return fullyVisible(settings, row) })
        compare(pager.contentY, 0)

        var account = findChild(settings, "accountGroup")
        var withNotice = pager.effectivePageStops
        pager.moveTo(withNotice[withNotice.length - 1])
        verify(fullyVisible(settings, account))
        findChild(settings, "dismissSettingsSaveErrorButton").clicked()
        compare(settings.saveError, "")
        wait(50)
        verify(fullyVisible(settings, account))
        verify(!fullyVisible(settings, row))
    }

    // The notice shortens every page, and the plan it brings used to keep
    // the row at the top of the page: on this canvas Board display and
    // Gameplay share a page, so a failed save of Premoves left the reader on
    // Board display with the switch just put back on the next page (round
    // 201). The restored switch stays in view once the plan settles, and
    // dismissing the notice afterwards still leaves the reader where they are.
    function test_aFailedSaveKeepsTheRestoredSwitchInViewAsTheNoticeReplans() {
        // The app on the Paper Pro Move, signed in, as a tap on Premoves from
        // the first page would leave it.
        var canvas = createTemporaryObject(paperProMoveCanvas, testCase)
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, canvas)
        var endpoint = findChild(app, "testAppLoadEndpoint")
        var loader = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        var screen = loader.item
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        var row = findChild(screen, "premovesSetting")
        row.toggled()
        compare(screen.lastChangedControl, row)
        var save = endpoint.sentMessages[endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        endpoint.reply({type: "SettingsSaveFailed", request_id: save.request_id,
                        message: "failed to save settings: Read-only file system (os error 30)",
                        premoves_enabled: false})
        compare(screen.saveError.length > 0, true)
        wait(200)
        verify(fullyVisible(screen, row), "Premoves is off the page at " + pager.contentY)
        var account = findChild(screen, "accountGroup")
        var withNotice = pager.effectivePageStops
        pager.moveTo(withNotice[withNotice.length - 1])
        verify(fullyVisible(screen, account))
        findChild(screen, "dismissSettingsSaveErrorButton").clicked()
        wait(50)
        verify(fullyVisible(screen, account))
    }

    function test_saveFailureCanBeDismissed() {
        var pager = findChild(settings, "settingsFlickable")
        var gameplay = findChild(settings, "gameplaySection")
        var card = findChild(settings, "settingsSaveErrorCard")
        pager.moveTo(gameplay.y)
        var position = pager.contentY

        settings.saveError = "failed to save settings: Storage unavailable"
        verify(card.visible)
        compare(findChild(card, "settingsSaveErrorMessage").text, "Storage unavailable")
        verify(findChild(card, "settingsSaveErrorDetail").visible)
        // The notice shortens the page, and pages never advance more than one
        // page height. The section at the top stays first on the page; at most
        // the spacing above it moves into view.
        verify(pager.contentY <= position + 0.5)
        verify(position - pager.contentY <= theme.spacingSmall + 0.5)
        verify(fullyVisible(settings, findChild(settings, "displaySection")))
        verify(card.y >= pager.y + pager.height)
        verify(card.y + card.height <= settings.height)
        findChild(settings, "dismissSettingsSaveErrorButton").clicked()
        compare(settings.saveError, "")
        verify(!card.visible)
        compare(pager.contentY, position)
        compare(sentMessages.length, 0)
    }

    // The notice shortens every page, so the page-filling Appearance card
    // breaks and the plan gains a page. The section that opens the reader's
    // page stays first on it (at most the gap above it shows), and dismissing
    // the notice returns the reader to the exact page they had.
    function test_saveNoticeKeepsEachPageOnItsSection() {
        var pager = findChild(settings, "settingsFlickable")
        var gap = findChild(settings, "settingsColumn").spacing
        var names = ["appearanceSection", "displaySection", "gameplaySection", "accountGroup"]
        var stops = pager.effectivePageStops.slice()
        function opensPage(section) {
            var offset = section.y - pager.contentY
            return offset >= -0.5 && offset <= gap + 0.5
        }
        for (var p = 0; p < stops.length; ++p) {
            pager.moveTo(stops[p])
            var position = pager.contentY
            var first = null
            for (var i = 0; i < names.length && !first; ++i) {
                var section = findChild(settings, names[i])
                if (opensPage(section)) first = section
            }
            verify(first !== null, "page " + (p + 1) + " does not open on a section")

            settings.saveError = "failed to save settings: Storage unavailable"
            verify(opensPage(first), first.objectName + " is not first on its page with the notice")
            settings.saveError = ""
            compare(pager.contentY, position, first.objectName + " page after dismissing")
        }
        pager.moveTo(0)
    }

    // On every canvas a notice and its dismissal bring the reader back to
    // the exact page they had. Meanwhile they see the page that holds the
    // row at the top of theirs. The notice re-plans the pages in several
    // passes; anchoring each pass to where the one before left the view
    // lost the last page on the reMarkable 2 and the first page break in
    // landscape.
    function test_dismissingTheNoticeReturnsToThePage_data() {
        return [[954, 1600], [1404, 1776], [1620, 2064], [1696, 858], [1872, 1308], [2160, 1524], [620, 980]].map(
            function(c) { return {tag: c[0] + "x" + c[1], width: c[0], height: c[1]} })
    }

    function test_dismissingTheNoticeReturnsToThePage(data) {
        var screen = createTemporaryObject(sizedViewport, testCase, {width: data.width, height: data.height}).children[0]
        verify(waitForRendering(screen))
        var pager = findChild(screen, "settingsFlickable")
        var stops = pager.effectivePageStops.slice()
        verify(stops.length > 1)
        for (var p = 0; p < stops.length; ++p) {
            pager.moveTo(stops[p])
            wait(20)
            var position = pager.contentY
            fuzzyCompare(position, stops[p], 0.5)
            screen.saveError = "failed to save settings: Storage unavailable"
            wait(50)
            var during = pager.contentY
            verify(during <= position + 0.5, "page " + (p + 1) + " moved down to " + during)
            verify(during + pager.pageHeight > position, "page " + (p + 1) + " lost its top row at " + during)
            screen.saveError = ""
            wait(50)
            fuzzyCompare(pager.contentY, position, 0.5, "page " + (p + 1) + " after dismissing")
        }
    }

    function test_saveFailureShowsTheRestoredSetting() {
        // The notice shortens the pages. The row that failed to save returns to
        // its saved value, so it must stay on screen to show that.
        var row = findChild(settings, "confirmResignSetting")
        showControl(settings, row)
        row.toggled()
        settings.saveError = "failed to save settings: Storage unavailable"
        tryVerify(function() { return fullyVisible(settings, row) })
        var pager = findChild(settings, "settingsFlickable")
        var card = findChild(settings, "settingsSaveErrorCard")
        verify(card.y >= pager.y + pager.height)
        verifyPagesKeepControlsWhole(settings)
    }

    function test_previewUsesTheBoardRendererAndDisplaySettings() {
        var preview = findChild(settings, "appearanceBoardPreview")
        var appearance = findChild(settings, "appearanceSection")
        verify(preview !== null)
        // The live board's real size, not a thumbnail: at least 107 px squares
        // (856 px), where the coordinates reach fontSmall by the square rule.
        // Earlier previews were capped at 400 px, then about 520 px.
        verify(preview.width >= 856, "preview is only " + preview.width + " px")
        verify(preview.width <= appearance.width)
        // It may run past the card's side padding, but never over its border.
        var left = preview.mapToItem(appearance, 0, 0).x
        verify(left >= appearance.border.width, "preview starts at x " + left)
        verify(left + preview.width <= appearance.width - appearance.border.width,
               "preview ends at x " + (left + preview.width))
        compare(preview.height, preview.width)

        var squares = squaresIn(findChild(preview, "previewSquares"))
        compare(squares.length, 64)
        var pieces = squares.filter(function(square) { return square.pieceCode.length > 0 })
        compare(pieces.length, 32)
        var style = createTemporaryObject(styleComponent, testCase, {boardTheme: settings.boardTheme})
        compare(squares[0].lightSquareColor, style.lightSquare)
        compare(squares[0].pieceSet, settings.pieceSet)

        // Coordinates sit inside the edge squares, as on the live board.
        function labelled() {
            return squares.filter(function(square) { return square.rankLabel + square.fileLabel !== "" }).length
        }
        function marked() {
            return squares.filter(function(square) { return square.isLastMove }).length
        }
        settings.showCoordinates = true
        settings.highlightLastMove = true
        compare(labelled(), 15)
        compare(marked(), 2)
        verifyPreviewCoordinatesReadable(settings)
        // Selection marks use BoardSquare's Fast waveform, which would redraw
        // the static preview in low fidelity.
        verify(squares.every(function(square) { return !square.fastRefresh }))

        settings.showCoordinates = false
        settings.highlightLastMove = false
        compare(labelled(), 0)
        compare(marked(), 0)
        compare(preview.width, preview.height)

        settings.boardTheme = "green"
        settings.pieceSet = "merida"
        var green = createTemporaryObject(styleComponent, testCase, {boardTheme: "green"})
        compare(squares[0].lightSquareColor, green.lightSquare)
        compare(squares[1].darkSquareColor, green.darkSquare)
        compare(squares[0].pieceSet, "merida")
        verify(findChild(settings, "boardThemeOption-green").selected)
        verify(!findChild(settings, "boardThemeOption-brown").selected)
        verify(findChild(settings, "pieceSetOption-merida").selected)

        settings.boardTheme = "brown"
        settings.pieceSet = "cburnett"
        settings.showCoordinates = true
        settings.highlightLastMove = true
    }

    function test_pagesBreakOnlyBetweenSections() {
        var pager = findChild(settings, "settingsFlickable")
        var display = findChild(settings, "displaySection")
        var gameplay = findChild(settings, "gameplaySection")
        var account = findChild(settings, "accountGroup")
        pager.moveTo(0)
        pager.pageDown()
        fuzzyCompare(pager.contentY, display.y, 1)
        // Board display and Gameplay share the second page here.
        verify(gameplay.y + gameplay.height <= pager.contentY + pager.pageHeight)
        pager.pageDown()
        fuzzyCompare(pager.contentY, account.y, 1)
        verify(!findChild(pager, "pageDownButton").enabled)
        verifyPagesKeepControlsWhole(settings)
    }

    function test_pagesKeepControlsWholeOnOtherCanvases_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1600},
            {tag: "Paper Pro", width: 1620, height: 2064},
            {tag: "compact", width: 620, height: 980}
        ]
    }

    function test_pagesKeepControlsWholeOnOtherCanvases(data) {
        var holder = createTemporaryObject(sizedViewport, testCase, {width: data.width, height: data.height})
        var screen = holder.children[0]
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pagingNeeded && pager.pageCount > 1 })
        verifyPagesKeepControlsWhole(screen)
        var wide = data.width >= 954
        // Wide canvases set each picker as one row of tiles under the preview.
        // The compact one splits the palettes two by two and lists the pieces.
        compare(findChild(screen, "boardThemeControl").columns, wide ? optionList.boardOptions.length : 2)
        compare(findChild(screen, "pieceSetControl").columns, wide ? optionList.pieceOptions.length : 1)
        if (wide) {
            // Page one holds the whole appearance section with its live-size
            // preview, so every choice shares a page with the board it changes.
            var appearance = findChild(screen, "appearanceSection")
            verify(appearance.y + appearance.height <= pager.pageHeight)
            verifyPreviewCoordinatesReadable(screen)
            // Page two opens on the next section, not in the gap above it.
            pager.moveTo(0)
            pager.pageDown()
            compare(pager.contentY, findChild(screen, "displaySection").y)
            pager.moveTo(0)
        }
    }

    // On a canvas so short that a stacked picker is taller than a page, the
    // picker breaks between its tiles: each page shows whole tiles.
    function test_aPickerTallerThanAPageBreaksBetweenItsTiles() {
        var holder = createTemporaryObject(sizedViewport, testCase, {width: 620, height: 440})
        var screen = holder.children[0]
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pagingNeeded && pager.pageCount > 1 })
        var pieces = findChild(screen, "pieceSetControl")
        verify(pieces.expandPageRows)
        verify(pieces.height > pager.pageHeight, "the piece list " + pieces.height + " fits a page " + pager.pageHeight)
        verifyPagesKeepControlsWhole(screen)
    }

    // On every canvas and in every state no control is cut at a page edge
    // (one taller than a page opens its own), arming sign-out keeps the page
    // plan, each picker's tiles stand upright only beside other tiles, and
    // the board is the live board's size on the Move and its smallest in
    // landscape on the Move.
    function test_pagesStayWholeInEveryState_data() {
        return [
            {tag: "Paper Pro Move", width: 954, height: 1600, preview: 880},
            {tag: "reMarkable 2", width: 1404, height: 1776},
            {tag: "Paper Pro", width: 1620, height: 2064},
            {tag: "Paper Pro Move landscape", width: 1696, height: 858, preview: "smallest"},
            {tag: "reMarkable 2 landscape", width: 1872, height: 1308},
            {tag: "Paper Pro landscape", width: 2160, height: 1524},
            {tag: "compact", width: 620, height: 980}
        ]
    }

    function test_pagesStayWholeInEveryState(data) {
        var screen = createTemporaryObject(sizedViewport, testCase, {width: data.width, height: data.height}).children[0]
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pagingNeeded && pager.pageCount > 1 })
        if (data.preview === "smallest") compare(screen.previewSize, theme.settingsPreviewMinSquare * 8)
        else if (data.preview) compare(screen.previewSize, data.preview)
        var pickers = [["boardThemeControl", "boardThemeOption-", optionList.boardOptions],
                       ["pieceSetControl", "pieceSetOption-", optionList.pieceOptions]]
        for (var p = 0; p < pickers.length; ++p) {
            var control = findChild(screen, pickers[p][0])
            for (var o = 0; o < pickers[p][2].length; ++o)
                compare(findChild(screen, pickers[p][1] + pickers[p][2][o].id).vertical, control.columns > 1,
                        pickers[p][0] + " with " + control.columns + " columns")
        }
        verifyPagesKeepControlsWhole(screen)

        var plan = pager.effectivePageStops.slice()
        var action = findChild(screen, "settingsLogOutAction")
        findChild(action, "confirmActionPrimary").clicked()
        verify(screen.logOutArmed)
        wait(20)
        compare(pager.effectivePageStops.length, plan.length, "arming sign-out changed the page count")
        for (var s = 0; s < plan.length; ++s)
            fuzzyCompare(pager.effectivePageStops[s], plan[s], 0.5, "arming sign-out moved page " + (s + 1))
        verifyPagesKeepControlsWhole(screen)
        action.reset()

        screen.saveError = "failed to save settings: Storage unavailable"
        wait(50)
        verifyPagesKeepControlsWhole(screen)
        screen.saveError = ""
    }

    Component {
        id: paperProMoveCanvas
        Item {
            width: 954
            height: 1696
        }
    }

    // Settings promises what you see is what you get. On the Paper Pro Move
    // the preview draws the live board's squares (within a few pixels) and
    // its coordinates at fontSmall or more.
    function test_previewMatchesTheLiveBoardOnThePaperProMove() {
        var canvas = createTemporaryObject(paperProMoveCanvas, testCase)
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, canvas)
        var endpoint = findChild(app, "testAppLoadEndpoint")
        var loader = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.openGame("preview")
        var start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        endpoint.reply({
            type: "BoardState", game_id: "preview", fen: start, turn: "white", your_color: "white",
            white_time_ms: 300000, black_time_ms: 300000, initial_clock_ms: 300000,
            legal_moves: [], position_history: [start], move_history: [], last_move: null,
            game_description: "Rated Rapid 5+3",
            your_player: {id: "player", name: "Player", rating: 1800},
            opponent_player: {id: "rival", name: "Rival", rating: 1810}
        })
        var liveSquare = findChild(loader.item, "boardSquare-a8")
        verify(liveSquare !== null)
        tryVerify(function() { return liveSquare.width > 0 })
        var live = liveSquare.width

        app.navigateTo("SettingsScreen.qml")
        var screen = loader.item
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        var squares = previewSquares(screen)
        verify(Math.abs(squares[0].width - live) <= 4,
               "preview squares are " + squares[0].width + " px, live squares " + live + " px")
        verifyPreviewCoordinatesReadable(screen)
        var appearance = findChild(screen, "appearanceSection")
        verify(appearance.y + appearance.height <= pager.pageHeight, "Appearance runs past page one")
    }

    function test_compactSettingsKeepEverySectionReachable() {
        var compact = createTemporaryObject(sizedViewport, testCase, {width: 620, height: 980})
        verify(compact)
        var pager = findChild(compact, "settingsFlickable")
        var display = findChild(compact, "displaySection")
        var gameplay = findChild(compact, "gameplaySection")
        var next = findChild(pager, "pageDownButton")
        verify(pager && display && gameplay && next)
        tryVerify(function() { return pager.pagingNeeded && pager.maximumContentY > gameplay.y })
        verify(pager.pageHeight > 0)
        verify(display.y > pager.pageHeight)
        verify(next.mapToItem(pager, next.width, 0).x <= pager.width + 0.01,
               "Next extends past the compact pager")
        verify(next.width >= theme.touchTarget && next.height >= theme.touchTarget)

        var origins = [0]
        var count = pager.pageCount
        for (var i = 1; i < count; i++) {
            verify(next.enabled)
            next.clicked()
            verify(pager.contentY > origins[i - 1])
            verify(pager.contentY - origins[i - 1] <= pager.pageHeight + 0.01)
            origins.push(pager.contentY)
        }
        // Each section opens a page. When a card fits a page but the column
        // gap after it does not, the planner starts the next page inside that
        // gap (a break never advances more than one page), so the next card's
        // top can sit up to one blank gap below the page origin.
        var gap = findChild(compact, "settingsColumn").spacing
        function opensAPage(section) {
            for (var k = 0; k < origins.length; ++k) {
                var offset = section.y - origins[k]
                if (offset >= -0.01 && offset <= gap + 0.01) return true
            }
            return false
        }
        verify(opensAPage(display), "no page opens at Board display")
        verify(opensAPage(gameplay), "no page opens at Gameplay")
        fuzzyCompare(pager.contentY, pager.maximumContentY, 0.01)
        verify(!next.enabled)
        verify(!findChild(pager, "pageNumber").truncated)

        compact.children[0].saveError = "Storage unavailable while writing the new preferences. " +
            "The previous settings are still saved. Try changing the setting again when storage is available."
        var card = findChild(compact, "settingsSaveErrorCard")
        var message = findChild(card, "settingsSaveErrorMessage")
        var dismiss = findChild(card, "dismissSettingsSaveErrorButton")
        verify(card.visible && card.y >= pager.y + pager.height)
        verify(message.lineCount > 1 && message.lineCount <= 3)
        verify(dismiss.height >= theme.touchTarget && !dismiss.contentItem.truncated)
        verify(pager.pageHeight >= theme.touchTarget)
    }

    function test_saveFailuresFromTheSystemReadPlainly_data() {
        return [
            {tag: "storage full", message: "failed to save settings: No space left on device (os error 28)",
             shown: "The tablet's storage is full."},
            {tag: "quota", message: "failed to save settings: Disk quota exceeded (os error 122)",
             shown: "The tablet's storage is full."},
            {tag: "read-only", message: "failed to save settings: Read-only file system (os error 30)",
             shown: "The tablet would not let the app save its settings."},
            {tag: "not permitted", message: "failed to save settings: Operation not permitted (os error 1)",
             shown: "The tablet would not let the app save its settings."},
            {tag: "permission denied", message: "failed to save settings: Permission denied (os error 13)",
             shown: "The tablet would not let the app save its settings."},
            {tag: "other", message: "failed to save settings: Is a directory (os error 21)",
             shown: "The change could not be saved on the tablet."},
            {tag: "no file name", message: "failed to save settings: OS Error: 38",
             shown: "The change could not be saved on the tablet."},
            {tag: "short write", message: "failed to save settings: failed to write whole buffer",
             shown: "The change could not be saved on the tablet."},
            {tag: "plain", message: "failed to save settings: Storage unavailable",
             shown: "Storage unavailable"}
        ]
    }

    function test_saveFailuresFromTheSystemReadPlainly(data) {
        settings.saveError = data.message
        var card = findChild(settings, "settingsSaveErrorCard")
        verify(card.visible)
        compare(findChild(card, "settingsSaveErrorMessage").text, data.shown)
        compare(findChild(card, "settingsSaveErrorDetail").text, "Your last saved settings are still in use.")
        settings.saveError = ""
    }

    function test_signOutNeedsASecondTapAndCanBeCancelled() {
        var action = findChild(settings, "settingsLogOutAction")
        var primary = findChild(action, "confirmActionPrimary")
        var cancel = findChild(action, "confirmActionCancel")
        var account = findChild(settings, "accountGroup")
        compare(primary.text, "Sign out")
        verify(!cancel.visible)
        // Every button on this screen is a compact 96 px one, the shared
        // sign-out action's included.
        compare(primary.height, theme.touchTarget)
        verify(!findChild(settings, "settingsLogOutError").visible)

        showControl(settings, primary)
        mouseClick(primary, primary.width / 2, primary.height / 2)
        verify(settings.logOutArmed)
        compare(primary.text, "Tap again to sign out")
        verify(primary.critical)
        verify(cancel.visible)
        compare(sentMessages.length, 0)
        // Arming grows the card; it must not move off the shown page.
        tryVerify(function() { return fullyVisible(settings, account) })

        cancel.clicked()
        verify(!settings.logOutArmed)
        compare(primary.text, "Sign out")
        compare(sentMessages.length, 0)

        primary.clicked()
        primary.clicked()
        compare(sentMessages.length, 1)
        compare(sentMessages[0].type, "LogOut")
        verify(settings.logOutPending)
        // The account is going: the top bar offers no way Home meanwhile.
        verify(!settings.canNavigateHome)
        compare(settings.navigationBackLabel, "")
        verify(!primary.enabled)
        compare(primary.text, "Signing out…")
        mouseClick(primary, primary.width / 2, primary.height / 2)
        compare(sentMessages.length, 1)
        verify(!settings.logOutArmed)

        settings.handleMessage({type: "LogoutFailed", message: "Could not remove the saved sign-in: denied"})
        verify(!settings.logOutPending)
        verify(settings.canNavigateHome)
        compare(settings.navigationBackLabel, "Home")
        verify(primary.enabled)
        compare(primary.text, "Sign out")
        var error = findChild(settings, "settingsLogOutError")
        verify(error.visible)
        compare(error.text, "Could not remove the saved sign-in: denied")
        tryVerify(function() { return fullyVisible(settings, account) })

        primary.clicked()
        primary.clicked()
        compare(sentMessages.length, 2)
        compare(settings.logOutError, "")
    }

    // A failed sign-out leaves the account signed in and usable (the backend
    // removes the saved sign-in first), and a line under the reason says so
    // (round 201). It goes with the reason when the next try starts.
    function test_aFailedSignOutSaysTheTabletIsStillSignedIn() {
        var note = findChild(settings, "settingsLogOutStillSignedIn")
        verify(note !== null)
        verify(!note.visible)
        settings.handleMessage({type: "LogoutFailed",
                                message: "The tablet would not let the app remove its saved sign-in."})
        var error = findChild(settings, "settingsLogOutError")
        verify(error.visible && note.visible)
        compare(note.text, "This tablet is still signed in.")
        tryVerify(function() {
            return note.mapToItem(settings, 0, 0).y >= error.mapToItem(settings, 0, 0).y + error.height
        })
        var account = findChild(settings, "accountGroup")
        tryVerify(function() { return fullyVisible(settings, account) })
        settings.logOutError = ""
        verify(!note.visible)
    }

    Component {
        id: signOutCanvas
        Item {}
    }

    // On the Paper Pro Move held sideways and the Paper Pro upright, the
    // reason a sign-out failed and the note under it make the account group
    // taller than the room left on its page, and on the Move a save notice
    // shortens every page, so the group pages between the About card and
    // Sign out. Revealing the group's top then showed About alone: the
    // reason, the note, or the button just armed went to the next page
    // (round 207). Sign out and what it says stay in view.
    function test_signOutStaysInViewWhenTheAccountGroupPages_data() {
        return [
            {tag: "Paper Pro Move landscape", width: 1696, height: 954},
            {tag: "Paper Pro", width: 1620, height: 2160}
        ]
    }

    function test_signOutStaysInViewWhenTheAccountGroupPages(data) {
        var canvas = createTemporaryObject(signOutCanvas, testCase, {width: data.width, height: data.height})
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, canvas)
        var endpoint = findChild(app, "testAppLoadEndpoint")
        var loader = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        var screen = loader.item
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        var signOut = findChild(screen, "settingsSignOut")
        var primary = findChild(findChild(screen, "settingsLogOutAction"), "confirmActionPrimary")
        var stops = pager.effectivePageStops
        pager.moveTo(stops[stops.length - 1])
        tryVerify(function() { return fullyVisible(screen, signOut) })

        primary.clicked()
        primary.clicked()
        compare(endpoint.sentMessages[endpoint.sentMessages.length - 1].type, "LogOut")
        endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        verify(findChild(screen, "settingsLogOutStillSignedIn").visible)
        wait(200)
        verify(fullyVisible(screen, signOut), "Sign out and its reason are off the page at " + pager.contentY)
        verify(fullyVisible(screen, findChild(screen, "settingsLogOutStillSignedIn")))

        screen.logOutError = ""
        screen.saveError = "failed to save settings: Read-only file system (os error 30)"
        wait(50)
        stops = pager.effectivePageStops
        pager.moveTo(stops[stops.length - 1])
        tryVerify(function() { return fullyVisible(screen, primary) })
        primary.clicked()
        verify(screen.logOutArmed)
        wait(200)
        verify(fullyVisible(screen, primary), "the armed Sign out is off the page at " + pager.contentY)
        verify(fullyVisible(screen, findChild(findChild(screen, "settingsLogOutAction"), "confirmActionCancel")))
    }

    // The whole app on a canvas, signed in, with Settings open (round 209).
    function openSettingsApp(width, height) {
        var canvas = createTemporaryObject(signOutCanvas, testCase, {width: width, height: height})
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, canvas)
        var endpoint = findChild(app, "testAppLoadEndpoint")
        endpoint.reply({type: "TokenVerified", username: "Player"})
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        var screen = findChild(app, "screenLoader").item
        var pager = findChild(screen, "settingsFlickable")
        tryVerify(function() { return pager.pageCount > 1 })
        var action = findChild(screen, "settingsLogOutAction")
        return {canvas: canvas, endpoint: endpoint, screen: screen, pager: pager,
                primary: findChild(action, "confirmActionPrimary"),
                cancel: findChild(action, "confirmActionCancel")}
    }

    function signOutAndItsLinesShown(o) {
        return fullyVisible(o.screen, o.primary) &&
            fullyVisible(o.screen, findChild(o.screen, "settingsLogOutError")) &&
            fullyVisible(o.screen, findChild(o.screen, "settingsLogOutStillSignedIn"))
    }

    // A failure answered while the reader looked at page one brings Sign out
    // back with its reason. Arming it again and cancelling then left the
    // reader on the page before it, About alone or Board display (round 209).
    function test_cancelKeepsSignOutInViewAfterAFailureAnsweredElsewhere_data() {
        return [
            {tag: "Paper Pro Move landscape", width: 1696, height: 954},
            {tag: "Paper Pro", width: 1620, height: 2160}
        ]
    }

    function test_cancelKeepsSignOutInViewAfterAFailureAnsweredElsewhere(data) {
        var o = openSettingsApp(data.width, data.height)
        o.pager.lastPage()
        tryVerify(function() { return fullyVisible(o.screen, o.primary) })
        o.primary.clicked()
        o.primary.clicked()
        compare(o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1].type, "LogOut")
        o.pager.firstPage()
        o.endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        wait(200)
        verify(signOutAndItsLinesShown(o), "the failure left the reader at " + o.pager.contentY)
        o.primary.clicked()
        verify(o.screen.logOutArmed)
        wait(200)
        verify(fullyVisible(o.screen, o.cancel), "the armed Sign out is off the page at " + o.pager.contentY)
        o.cancel.clicked()
        wait(200)
        verify(signOutAndItsLinesShown(o), "Cancel moved the reader to " + o.pager.contentY)
    }

    // Revealing a failed sign-out holds the page plan to Sign out only until
    // the reader turns a page. A page top kept from the reveal matched the page
    // before Sign out's, so after one Previous a dismissed notice or a screen
    // turn pulled the reader back to Sign out (round 209).
    function test_aPageTurnEndsTheHoldOnSignOut() {
        var o = openSettingsApp(1620, 2160)
        o.pager.lastPage()
        tryVerify(function() { return fullyVisible(o.screen, o.primary) })
        o.primary.clicked()
        o.primary.clicked()
        o.endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        wait(200)
        verify(signOutAndItsLinesShown(o))
        o.pager.pageUp()
        var chosen = o.pager.contentY
        var row = findChild(o.screen, "premovesSetting")
        verify(fullyVisible(o.screen, row))
        row.toggled()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        o.endpoint.reply({type: "SettingsSaveFailed", request_id: save.request_id,
                          message: "failed to save settings: Read-only file system (os error 30)",
                          premoves_enabled: !save.premoves_enabled})
        wait(200)
        compare(o.pager.contentY, chosen)
        findChild(o.screen, "dismissSettingsSaveErrorButton").clicked()
        wait(200)
        compare(o.pager.contentY, chosen, "dismissing the notice moved the reader")
        verify(fullyVisible(o.screen, row))

        // Turned sideways, the reader stays with the switches they were on.
        o.canvas.width = 2160
        o.canvas.height = 1620
        wait(300)
        verify(fullyVisible(o.screen, findChild(o.screen, "displaySection")) ||
               fullyVisible(o.screen, findChild(o.screen, "gameplaySection")),
               "the turn moved the reader to " + o.pager.contentY)
    }

    // Turns pages from the first until the control shows whole.
    function pageTo(o, control) {
        o.pager.firstPage()
        for (var i = 0; i < 20 && !fullyVisible(o.screen, control); ++i) o.pager.pageDown()
        verify(fullyVisible(o.screen, control), control.objectName + " is on no page")
    }

    // Changes a switch and has the tablet refuse the save, as it refused the
    // one before: the same words, so the notice's text does not change.
    function refuseSwitch(o, name, key) {
        findChild(o.screen, name).toggled()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply[key] = !save[key]
        o.endpoint.reply(reply)
        wait(200)
    }

    // A second refusal in the same words left the notice's text as it was, so
    // nothing revealed its switch. After a page turn had ended the first
    // reveal's hold, a screen turn left the switch just put back on another
    // page (round 210).
    function test_aSecondRefusalInTheSameWordsKeepsItsSwitchInView_data() {
        return [
            {tag: "reMarkable 2", width: 1404, height: 1872},
            {tag: "Paper Pro", width: 1620, height: 2160},
            {tag: "Paper Pro Move", width: 954, height: 1696}
        ]
    }

    function test_aSecondRefusalInTheSameWordsKeepsItsSwitchInView(data) {
        var o = openSettingsApp(data.width, data.height)
        var premoves = findChild(o.screen, "premovesSetting")
        var liveClock = findChild(o.screen, "liveClockSetting")
        pageTo(o, premoves)
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        verify(fullyVisible(o.screen, premoves))
        var revealed = o.pager.contentY
        o.pager.pageDown()
        o.pager.pageUp()
        compare(o.pager.contentY, revealed)
        verify(fullyVisible(o.screen, liveClock))
        refuseSwitch(o, "liveClockSetting", "live_clock_enabled")
        verify(fullyVisible(o.screen, liveClock), "the second refusal moved the reader to " + o.pager.contentY)
        o.canvas.width = data.height
        o.canvas.height = data.width
        wait(300)
        verify(fullyVisible(o.screen, liveClock), "the turn left Live clock off the page at " + o.pager.contentY)
    }

    function test_aSecondRefusalOnAnotherPageKeepsItsTileInView() {
        var o = openSettingsApp(1620, 2160)
        var premoves = findChild(o.screen, "premovesSetting")
        pageTo(o, premoves)
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        o.pager.pageUp()
        var tile = findChild(o.screen, "pieceSetOption-merida")
        verify(fullyVisible(o.screen, tile))
        tile.clicked()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.piece_set, "merida")
        o.endpoint.reply(Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)", piece_set: "cburnett"}))
        wait(200)
        verify(fullyVisible(o.screen, tile))
        o.canvas.width = 2160
        o.canvas.height = 1620
        wait(300)
        verify(fullyVisible(o.screen, tile), "the turn left the piece sets off the page at " + o.pager.contentY)
    }

    // The notice's own plan moved the view before the reveal ran, so the
    // reveal found the tile already shown and kept a page top short of where
    // the pager last anchored. The next screen turn then missed the tile
    // (round 210).
    function test_aRestoredPieceSetStaysInViewThroughATurn_data() {
        return [
            {tag: "Type Folio", width: 2160, height: 1620},
            {tag: "Paper Pro", width: 1620, height: 2160},
            {tag: "Paper Pro Move", width: 954, height: 1696},
            {tag: "Paper Pro Move landscape", width: 1696, height: 954},
            {tag: "reMarkable 2", width: 1404, height: 1872},
            {tag: "reMarkable 2 landscape", width: 1872, height: 1404}
        ]
    }

    function test_aRestoredPieceSetStaysInViewThroughATurn(data) {
        var o = openSettingsApp(data.width, data.height)
        var tile = findChild(o.screen, "pieceSetOption-merida")
        pageTo(o, tile)
        tile.clicked()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.piece_set, "merida")
        o.endpoint.reply(Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)", piece_set: "cburnett"}))
        wait(200)
        verify(fullyVisible(o.screen, tile))
        o.canvas.width = data.height
        o.canvas.height = data.width
        wait(300)
        verify(fullyVisible(o.screen, tile), "the turn left the piece sets off the page at " + o.pager.contentY)
    }

    // A held plan leaves the pager's origin on the reveal's page. One Previous
    // from the held page landed exactly there, changed nothing the hold
    // watched, and the next screen turn pulled the reader back to the switch
    // put back (round 211).
    function test_previousOntoTheRevealedPageEndsTheHold() {
        var o = openSettingsApp(954, 1696)
        var premoves = findChild(o.screen, "premovesSetting")
        pageTo(o, premoves)
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        verify(fullyVisible(o.screen, premoves))
        var revealed = o.pager.contentY
        o.pager.pageUp()
        verify(o.pager.contentY < revealed)
        var display = findChild(o.screen, "minimalHighlightsSetting")
        verify(fullyVisible(o.screen, display))
        o.canvas.width = 1696
        o.canvas.height = 954
        wait(300)
        verify(fullyVisible(o.screen, display), "the turn left Board display for " + o.pager.contentY)
    }

    // The same after a refused sign-out answered while the reader was on page
    // one: Previous from Sign out's page, then a turn, showed Sign out again.
    function test_previousFromAFailedSignOutThenATurnKeepsThePage() {
        var o = openSettingsApp(1620, 2160)
        o.pager.lastPage()
        tryVerify(function() { return fullyVisible(o.screen, o.primary) })
        o.primary.clicked()
        o.primary.clicked()
        o.pager.firstPage()
        o.endpoint.reply({type: "LogoutFailed", message: "The tablet would not let the app remove its saved sign-in."})
        wait(200)
        verify(signOutAndItsLinesShown(o))
        o.pager.pageUp()
        verify(!fullyVisible(o.screen, o.primary))
        var display = findChild(o.screen, "displaySection")
        var gameplay = findChild(o.screen, "gameplaySection")
        verify(fullyVisible(o.screen, display) || fullyVisible(o.screen, gameplay))
        o.canvas.width = 2160
        o.canvas.height = 1620
        wait(300)
        verify(fullyVisible(o.screen, display) || fullyVisible(o.screen, gameplay),
               "the turn moved the reader to " + o.pager.contentY)
    }

    // A screen turn reflows the column: the pager's origin, a y in the old
    // layout, named another section in the new one, and the reader on Board
    // display landed on Appearance (round 211).
    function test_aScreenTurnKeepsTheSectionAtThePageTop_data() {
        return [
            {tag: "Type Folio", width: 2160, height: 1620},
            {tag: "reMarkable 2 landscape", width: 1872, height: 1404}
        ]
    }

    function test_aScreenTurnKeepsTheSectionAtThePageTop(data) {
        var o = openSettingsApp(data.width, data.height)
        var display = findChild(o.screen, "displaySection")
        pageTo(o, display)
        o.canvas.width = data.height
        o.canvas.height = data.width
        wait(300)
        verify(fullyVisible(o.screen, display), "the turn moved the reader to " + o.pager.contentY)
    }

    // When a hold ends without the reader moving, they stay on the page it
    // kept them on: Dismiss after a held turn went back to the page the
    // reader had chosen before the refusal, and left Premoves off it.
    function test_dismissAfterAHeldTurnKeepsTheSwitch() {
        var o = openSettingsApp(954, 1696)
        var premoves = findChild(o.screen, "premovesSetting")
        pageTo(o, premoves)
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        verify(fullyVisible(o.screen, premoves))
        o.canvas.width = 1696
        o.canvas.height = 954
        wait(300)
        verify(fullyVisible(o.screen, premoves))
        findChild(o.screen, "dismissSettingsSaveErrorButton").clicked()
        wait(300)
        verify(fullyVisible(o.screen, premoves), "Dismiss moved the reader to " + o.pager.contentY)
    }

    function turnCanvas(o) {
        var width = o.canvas.width
        o.canvas.width = o.canvas.height
        o.canvas.height = width
        wait(300)
    }

    // Picks a tile (a palette or a piece set) and has the tablet refuse the
    // save, putting savedValue back.
    function refuseTile(o, name, key, savedValue) {
        findChild(o.screen, name).clicked()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply[key] = savedValue
        o.endpoint.reply(reply)
        wait(200)
    }

    function dismissNotice(o) {
        findChild(o.screen, "dismissSettingsSaveErrorButton").clicked()
        wait(300)
    }

    // A reveal that found its tile already shown recorded the page the plan
    // had left the view on (the palettes, on Type Folio) as the reader's
    // place, and the plan without the notice put that page above the piece
    // sets the reader had chosen (round 212).
    function test_dismissKeepsThePieceSetsTheReaderChoseFrom() {
        var o = openSettingsApp(2160, 1620)
        var merida = findChild(o.screen, "pieceSetOption-merida")
        pageTo(o, merida)
        refuseTile(o, "pieceSetOption-merida", "piece_set", "cburnett")
        verify(fullyVisible(o.screen, merida))
        dismissNotice(o)
        verify(fullyVisible(o.screen, merida), "Dismiss moved the reader to " + o.pager.contentY)
    }

    // The same when another piece set on that page saves and clears the
    // notice: the page went from under the reader's finger.
    function test_aSavedPieceSetAfterARefusalKeepsThePage() {
        var o = openSettingsApp(2160, 1620)
        var merida = findChild(o.screen, "pieceSetOption-merida")
        pageTo(o, merida)
        refuseTile(o, "pieceSetOption-merida", "piece_set", "cburnett")
        var chessnut = findChild(o.screen, "pieceSetOption-chessnut")
        verify(fullyVisible(o.screen, chessnut))
        chessnut.clicked()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        o.endpoint.reply(Object.assign({}, save, {type: "SettingsState"}))
        wait(300)
        verify(!findChild(o.screen, "settingsSaveErrorCard").visible)
        verify(fullyVisible(o.screen, chessnut), "the saved choice moved the reader to " + o.pager.contentY)
    }

    // When a hold ends the reader is still looking at its control. Dismiss
    // after a held turn recorded the page the hold had left them on, and
    // turning back showed the section that page opened with, not the switch
    // or palette put back (round 212).
    function test_turningBackAfterDismissKeepsTheControlPutBack_data() {
        return [
            {tag: "Premoves", name: "premovesSetting", key: "premoves_enabled"},
            {tag: "Live clock", name: "liveClockSetting", key: "live_clock_enabled"},
            {tag: "Extra resign confirmation", name: "confirmResignSetting", key: "confirm_resign"},
            {tag: "Blue board", name: "boardThemeOption-blue", key: "board_theme", saved: "brown"}
        ]
    }

    function test_turningBackAfterDismissKeepsTheControlPutBack(data) {
        var o = openSettingsApp(1872, 1404)
        var control = findChild(o.screen, data.name)
        pageTo(o, control)
        if (data.saved !== undefined) refuseTile(o, data.name, data.key, data.saved)
        else refuseSwitch(o, data.name, data.key)
        verify(fullyVisible(o.screen, control))
        turnCanvas(o)
        verify(fullyVisible(o.screen, control))
        dismissNotice(o)
        verify(fullyVisible(o.screen, control))
        turnCanvas(o)
        verify(fullyVisible(o.screen, control), "turning back moved the reader to " + o.pager.contentY)
    }

    // The same for Sign out: armed, turned, Cancel, turned back.
    function test_turningBackAfterCancelKeepsSignOut() {
        var o = openSettingsApp(1696, 954)
        pageTo(o, findChild(o.screen, "premovesSetting"))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        o.pager.lastPage()
        tryVerify(function() { return fullyVisible(o.screen, o.primary) })
        o.primary.clicked()
        wait(200)
        verify(fullyVisible(o.screen, o.primary) && fullyVisible(o.screen, o.cancel))
        turnCanvas(o)
        verify(fullyVisible(o.screen, o.primary) && fullyVisible(o.screen, o.cancel))
        o.cancel.clicked()
        wait(200)
        verify(fullyVisible(o.screen, o.primary))
        turnCanvas(o)
        verify(fullyVisible(o.screen, o.primary), "turning back moved the reader to " + o.pager.contentY)
    }

    // Dismiss after a held turn on the Paper Pro kept the palettes' page, not
    // the piece sets the hold was keeping in view (round 212).
    function test_dismissAfterAHeldTurnKeepsThePieceSets() {
        var o = openSettingsApp(1620, 2160)
        var merida = findChild(o.screen, "pieceSetOption-merida")
        pageTo(o, merida)
        refuseTile(o, "pieceSetOption-merida", "piece_set", "cburnett")
        verify(fullyVisible(o.screen, merida))
        turnCanvas(o)
        verify(fullyVisible(o.screen, merida))
        dismissNotice(o)
        verify(fullyVisible(o.screen, merida), "Dismiss moved the reader to " + o.pager.contentY)
    }

    // The reader's place inside Appearance was a pixel offset into the card.
    // Upright, the board on the Paper Pro Move is taller, so the offset of
    // the palettes' row fell inside the board and the palettes that topped
    // the page went to the next one (round 212).
    function test_aTurnKeepsThePalettesAtThePageTop() {
        var o = openSettingsApp(1696, 954)
        pageTo(o, findChild(o.screen, "premovesSetting"))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        var palettes = findChild(o.screen, "boardThemeControl")
        pageTo(o, palettes)
        compare(o.screen.contentYOf(palettes), o.pager.contentY)
        turnCanvas(o)
        verify(fullyVisible(o.screen, palettes), "the turn moved the reader to " + o.pager.contentY)
    }

    // Answers the reader's last change with the saved state, clearing any
    // notice that stood.
    function acceptLastSave(o) {
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        o.endpoint.reply(Object.assign({}, save, {type: "SettingsState"}))
        wait(300)
    }

    // A piece set picked after paging past a refused switch saved and cleared
    // the notice, and the plan without it kept the palettes' row at the top:
    // the piece set the reader had just tapped went to the next page
    // (round 213).
    function test_aPieceSetSavedAfterPagingStaysInView() {
        var o = openSettingsApp(2160, 1620)
        pageTo(o, findChild(o.screen, "premovesSetting"))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        var merida = findChild(o.screen, "pieceSetOption-merida")
        pageTo(o, merida)
        merida.clicked()
        acceptLastSave(o)
        verify(!findChild(o.screen, "settingsSaveErrorCard").visible)
        verify(fullyVisible(o.screen, merida), "the save moved the reader to " + o.pager.contentY)
    }

    // A switch the reader changes stays in view through a screen turn, as one
    // a reveal brought into view does.
    function test_aChangedSwitchStaysInViewThroughATurn() {
        var o = openSettingsApp(1404, 1872)
        var resign = findChild(o.screen, "confirmResignSetting")
        pageTo(o, resign)
        resign.toggled()
        acceptLastSave(o)
        turnCanvas(o)
        verify(fullyVisible(o.screen, resign), "the turn moved the reader to " + o.pager.contentY)
    }

    // Cancel after a refused switch on Sign out's page had been dismissed left
    // the switch as the control kept in view, so a turn showed it and left
    // Sign out, which the reader had just tapped, on another page (round 213).
    function test_cancelAfterADismissedRefusalKeepsSignOutThroughATurn() {
        var o = openSettingsApp(1620, 2160)
        pageTo(o, o.primary)
        o.primary.clicked()
        wait(200)
        verify(fullyVisible(o.screen, o.primary) && fullyVisible(o.screen, o.cancel))
        verify(fullyVisible(o.screen, findChild(o.screen, "premovesSetting")))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        dismissNotice(o)
        verify(fullyVisible(o.screen, o.primary) && fullyVisible(o.screen, o.cancel))
        o.cancel.clicked()
        wait(200)
        verify(fullyVisible(o.screen, o.primary))
        turnCanvas(o)
        verify(fullyVisible(o.screen, o.primary), "the turn moved the reader to " + o.pager.contentY)
    }

    function aboutRow(id) {
        return findChild(findChild(settings, "aboutSection"), "aboutRow-" + id)
    }

    function test_aboutNamesTheAccountVersionAndSource() {
        settings.username = ""
        settings.appVersion = ""
        verify(aboutRow("account") === null)
        verify(aboutRow("version") === null)
        // The source link alone still leaves the card a group of facts.
        verify(aboutRow("source") !== null)

        settings.username = "beezy93"
        settings.handleMessage({type: "AppInfo", version: "1.2.3"})
        compare(settings.appVersion, "1.2.3")
        var rows = ["account", "version", "source"].map(aboutRow)
        compare(findChild(rows[0], "aboutLabel").text, "Lichess account")
        compare(findChild(rows[0], "aboutValue").text, "beezy93")
        compare(findChild(rows[1], "aboutLabel").text, "App version")
        compare(findChild(rows[1], "aboutValue").text, "1.2.3")
        compare(findChild(rows[2], "aboutLabel").text, "Source code")
        compare(findChild(rows[2], "aboutDetail").text, "github.com/pengster02/remarkable-lichess")
        // A fact shows only the parts it has.
        verify(!findChild(rows[0], "aboutDetail").visible && !findChild(rows[1], "aboutDetail").visible)
        verify(!findChild(rows[2], "aboutValue").visible)
        // The card lays rows out on its next polish.
        tryVerify(function() { return rows[0].y < rows[1].y && rows[1].y < rows[2].y })
        for (var i = 0; i < rows.length; ++i) {
            verify(rows[i].height >= theme.settingsInfoRowHeight)
            // Facts, not controls: nothing in the card takes a tap.
            verify(findChild(rows[i], "settingsToggleTapArea") === null)
            var texts = [findChild(rows[i], "aboutLabel"), findChild(rows[i], "aboutValue"),
                         findChild(rows[i], "aboutDetail")]
            for (var t = 0; t < texts.length; ++t) {
                if (!texts[t] || !texts[t].visible || !texts[t].text) continue
                verify(!texts[t].truncated, rows[i].objectName + " text is cut: " + texts[t].text)
                verify(texts[t].font.pixelSize >= theme.fontSmall)
            }
        }
        var detail = findChild(rows[2], "aboutDetail")
        compare(detail.font.pixelSize, theme.fontSmall)
        compare(detail.lineCount, 1)

        // Sign out is one action: a plain button beside the card, not inside it.
        var action = findChild(settings, "settingsLogOutAction")
        verify(findChild(findChild(settings, "aboutSection"), "settingsLogOutAction") === null)
        compare(action.parent.parent, findChild(settings, "accountGroup"))
        var detailText = findChild(settings, "settingsSignOutDetail")
        compare(detailText.font.pixelSize, theme.fontSmall)
        compare(detailText.color, theme.textMuted)
        verify(detailText.text.indexOf("revokes") >= 0)

        // About and Sign out always share a page.
        showControl(settings, findChild(settings, "aboutSection"))
        verify(fullyVisible(settings, findChild(settings, "accountGroup")))
        settings.username = ""
        settings.appVersion = ""
    }

    function test_appVersionIsRequestedOnceTheSenderConnects() {
        var screen = createTemporaryObject(sizedViewport, testCase, {width: 954, height: 1600}).children[0]
        var sent = []
        screen.backendSender = function(message) { sent.push(message) }
        compare(sent, [{type: "RequestAppInfo"}])
        screen.handleMessage({type: "AppInfo", version: "0.1.0"})
        compare(findChild(findChild(screen, "aboutRow-version"), "aboutValue").text, "0.1.0")
        screen.handleMessage({type: "AppInfo"})
        verify(findChild(screen, "aboutRow-version") === null)
    }

    // An armed Sign out is held in view whatever the reader changes beside
    // it: a switch toggled and saved on its page does not take the page
    // through a turn (round 256).
    function test_anArmedSignOutOutlastsASwitchChangedBesideIt() {
        var o = openSettingsApp(1620, 2160)
        pageTo(o, o.primary)
        o.primary.clicked()
        wait(200)
        verify(o.screen.logOutArmed)
        var premoves = findChild(o.screen, "premovesSetting")
        verify(fullyVisible(o.screen, premoves))
        premoves.toggled()
        acceptLastSave(o)
        verify(o.screen.logOutArmed, "changing a switch beside it disarmed Sign out")
        turnCanvas(o)
        verify(fullyVisible(o.screen, o.primary) && fullyVisible(o.screen, o.cancel),
               "the turn moved the reader to " + o.pager.contentY)
    }

    // A switch refused beside an armed Sign out is the latest reveal: its
    // notice splits the two onto separate pages, and the page shown, then
    // and through a turn, is the switch's, not Sign out's (round 256).
    function test_aSwitchRefusedBesideAnArmedSignOutIsTheOneShown() {
        var o = openSettingsApp(1620, 2160)
        pageTo(o, o.primary)
        o.primary.clicked()
        wait(200)
        var premoves = findChild(o.screen, "premovesSetting")
        verify(fullyVisible(o.screen, premoves))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        verify(findChild(o.screen, "settingsSaveErrorCard").visible)
        verify(o.screen.logOutArmed)
        verify(fullyVisible(o.screen, premoves), "the notice's plan moved the reader to " + o.pager.contentY)
        verify(!fullyVisible(o.screen, o.primary), "the notice left Sign out beside Premoves")
        turnCanvas(o)
        verify(fullyVisible(o.screen, premoves), "the turn moved the reader to " + o.pager.contentY)
    }

    // A notice still standing from an earlier visit comes back with Settings
    // opened again, before any change there: it has no switch to show and
    // leaves the reader on the first page (round 256).
    function test_aNoticeFromAnEarlierVisitShowsNoSwitch() {
        failOnWarning(/TypeError|ReferenceError/)
        var o = openSettingsApp(954, 1696)
        pageTo(o, findChild(o.screen, "premovesSetting"))
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        var app = o.canvas.children[0]
        app.navigateTo("HomeScreen.qml")
        wait(100)
        app.navigateTo("SettingsScreen.qml")
        wait(300)
        var screen = findChild(app, "screenLoader").item
        verify(screen !== o.screen)
        verify(findChild(screen, "settingsSaveErrorCard").visible)
        compare(findChild(screen, "settingsFlickable").contentY, 0)
    }

    // A refusal in the same words as the notice already shown changes no
    // text, and its count still brings the switch back into view where the
    // reader turned away from it while the save was on its way (round 210).
    function test_aSameWordsRefusalAfterThePageTurnedShowsItsSwitch() {
        var o = openSettingsApp(1620, 2160)
        var premoves = findChild(o.screen, "premovesSetting")
        var liveClock = findChild(o.screen, "liveClockSetting")
        pageTo(o, premoves)
        refuseSwitch(o, "premovesSetting", "premoves_enabled")
        verify(o.screen.saveError.length > 0)
        pageTo(o, liveClock)
        liveClock.toggled()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        o.pager.firstPage()
        verify(!fullyVisible(o.screen, liveClock))
        var reply = Object.assign({}, save, {type: "SettingsSaveFailed",
            message: "failed to save settings: Read-only file system (os error 30)"})
        reply.live_clock_enabled = !save.live_clock_enabled
        o.endpoint.reply(reply)
        wait(200)
        verify(fullyVisible(o.screen, liveClock), "the refusal left Live clock off the page at " + o.pager.contentY)
    }

    // The same on an older backend, whose refusal is an untagged error and
    // whose readback then puts the switch back.
    function test_aSameWordsLegacyRefusalAfterThePageTurnedShowsItsSwitch() {
        var o = openSettingsApp(1620, 2160)
        o.endpoint.reply({type: "SettingsState"})
        var premoves = findChild(o.screen, "premovesSetting")
        var liveClock = findChild(o.screen, "liveClockSetting")
        var refusal = "failed to save settings: Read-only file system (os error 30)"
        function refuseLegacy(save, key) {
            o.endpoint.reply({type: "ErrorMsg", message: refusal})
            compare(o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1].type, "RequestSettings")
            var readback = Object.assign({}, save, {type: "SettingsState"})
            delete readback.request_id
            readback[key] = !save[key]
            o.endpoint.reply(readback)
            wait(200)
        }
        pageTo(o, premoves)
        premoves.toggled()
        refuseLegacy(o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1], "premoves_enabled")
        compare(o.screen.saveError, refusal)
        pageTo(o, liveClock)
        liveClock.toggled()
        var save = o.endpoint.sentMessages[o.endpoint.sentMessages.length - 1]
        compare(save.type, "SaveSettings")
        o.pager.firstPage()
        verify(!fullyVisible(o.screen, liveClock))
        refuseLegacy(save, "live_clock_enabled")
        compare(o.screen.saveError, refusal)
        verify(fullyVisible(o.screen, liveClock), "the refusal left Live clock off the page at " + o.pager.contentY)
    }
}

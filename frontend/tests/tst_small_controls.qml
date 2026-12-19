import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Small controls on their own, beside the screens that use them: Home's
// card buttons, New game's mode picker and challenge link card, and the
// Settings switch and appearance tile.
TestCase {
    id: testCase
    name: "SmallControls"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Theme { id: theme }

    function make(component, properties) {
        var made = createTemporaryObject(component, testCase, properties || {})
        verify(made)
        verify(waitForRendering(made))
        return made
    }

    // --- CardAction (Home's card buttons) ---------------------------------

    Component {
        id: cardActionComponent
        CardAction { width: 300; text: "Accept" }
    }

    SignalSpy { id: activatedSpy; signalName: "activated" }

    function test_aCardActionFiresOnlyForTheCardItWasPressedOn() {
        var action = make(cardActionComponent, {cardIndex: 0})
        activatedSpy.clear()
        activatedSpy.target = action
        var midX = action.width / 2
        var midY = action.height / 2
        // A click with no press before it (keyboard, accessibility) counts,
        // on a new button too.
        action.clicked()
        compare(activatedSpy.count, 1)
        mouseClick(action, midX, midY)
        compare(activatedSpy.count, 2)
        // The card moved in its list mid-press: the press is void.
        mousePress(action, midX, midY)
        action.cardIndex = 1
        mouseRelease(action, midX, midY)
        compare(activatedSpy.count, 2)
        // The next press starts clean.
        mouseClick(action, midX, midY)
        compare(activatedSpy.count, 3)
        // The button moved away from the press, and the release lands on it
        // where it now is: not the card the press was meant for.
        mousePress(action, midX, midY)
        action.y = 400
        mouseRelease(action, midX, midY)
        compare(activatedSpy.count, 3)
        // Disabled, even a direct click does nothing.
        action.enabled = false
        action.clicked()
        compare(activatedSpy.count, 3)
    }

    // --- AppTextField -------------------------------------------------------

    Component {
        id: fieldComponent
        AppTextField { placeholderText: "Lichess username" }
    }

    function hint(field) {
        return findChild(field, "textFieldPlaceholder")
    }

    function test_aFieldUsesTheLightPaletteOutsideADarkScreen() {
        var field = make(fieldComponent)
        verify(!field.darkMode)
        compare(field.color, theme.text)
    }

    function test_theHintShowsOnlyOverAnEmptyField() {
        var field = make(fieldComponent)
        verify(hint(field).visible)
        field.text = "a"
        verify(!hint(field).visible)
        field.text = ""
        verify(hint(field).visible)
        // Focused, a left-aligned hint stays beside the cursor...
        field.forceActiveFocus()
        verify(field.activeFocus)
        verify(hint(field).visible)
        // ...a centred one would sit under it, so it goes.
        field.horizontalAlignment = TextInput.AlignHCenter
        verify(!hint(field).visible)
        field.focus = false
        verify(!field.activeFocus)
        verify(hint(field).visible)
    }

    function test_enterPutsTheKeyboardAway() {
        var field = make(fieldComponent)
        field.forceActiveFocus()
        verify(field.activeFocus)
        // The static two-pixel cursor, shown only while editing.
        var cursor = null
        for (var i = 0; i < field.children.length; ++i) {
            var child = field.children[i]
            if (child.visible && child.color !== undefined && Qt.colorEqual(child.color, theme.text) &&
                    Math.abs(child.x - field.cursorRectangle.x) < 1) cursor = child
        }
        verify(cursor)
        compare(cursor.width, 2)
        keyClick(Qt.Key_A)
        compare(field.text, "a")
        keyClick(Qt.Key_Return)
        verify(!field.activeFocus)
        verify(!field.focus)
        // And when asked directly, as the numeric pad's own key does.
        field.forceActiveFocus()
        field.dismissKeyboard()
        verify(!field.focus)
    }

    // --- SegmentedControl ---------------------------------------------------

    Component {
        id: segmentsComponent
        SegmentedControl {
            width: 600
            options: [{id: "a", label: "A"}, {id: "b", label: "B"}, {id: "c", label: "C"}]
            value: "a"
        }
    }

    function test_segmentsAreTabsInsideOneFrame() {
        var control = make(segmentsComponent)
        verify(!control.pressing)
        compare(control.color, theme.buttonBackground)
        var segments = []
        var row = control.children[0]
        for (var i = 0; i < row.children.length; ++i)
            if (row.children[i].hasOwnProperty("isSelected")) segments.push(row.children[i])
        compare(segments.length, 3)
        // The hairline between the two plain tabs, two hairlines wide.
        var divider = segments[2].children[0]
        compare(divider.objectName, "segmentDivider")
        verify(divider.visible)
        compare(divider.width, theme.hairlineWidth * 2)
        // The selected tab is filled inside the frame, its corners following it.
        var fill = segments[0].children[1]
        compare(fill.x, 4)
        compare(fill.y, 4)
        compare(fill.width, segments[0].width - 8)
        compare(fill.radius, theme.compactControlRadius - 4)
        compare(fill.color, theme.accentBackground)
        // Held down, the control refreshes fast; let go, it settles.
        mousePress(segments[2], 10, 10)
        verify(control.pressing)
        mouseRelease(segments[2], 10, 10)
        verify(!control.pressing)
    }

    // --- SeekModePicker (New game's four ways) ------------------------------

    Component {
        id: modePickerComponent
        SeekModePicker {
            width: 900
            value: "computer"
            options: [{id: "quick", label: "Quick pairing"}, {id: "computer", label: "Computer"},
                      {id: "friend", label: "Challenge a friend"}, {id: "link", label: "Open challenge"}]
        }
    }

    function hairlines(picker) {
        var lines = {across: [], down: []}
        for (var i = 0; i < picker.children.length; ++i) {
            var child = picker.children[i]
            if (child.color === undefined || !Qt.colorEqual(child.color, theme.divider)) continue
            if (child.height > child.width) lines.down.push(child)
            else lines.across.push(child)
        }
        return lines
    }

    function test_theModePickerIsOneOutlinedBlock_data() {
        return [
            {tag: "two columns by default", columns: 2, rows: 2, byDefault: true},
            {tag: "two rows", columns: 2, rows: 2},
            {tag: "one row", columns: 4, rows: 1},
        ]
    }

    function test_theModePickerIsOneOutlinedBlock(data) {
        var picker = make(modePickerComponent, data.byDefault ? {} : {columns: data.columns})
        compare(picker.columns, data.columns)
        compare(picker.rows, data.rows)
        compare(picker.height, data.rows * theme.touchTarget)
        compare(picker.border.width, 1)
        compare(picker.color, theme.buttonBackground)
        // Hairlines between the cells, inset from the frame.
        var lines = hairlines(picker)
        compare(lines.down.length, data.columns - 1)
        for (var i = 0; i < lines.down.length; ++i) {
            compare(lines.down[i].x, (i + 1) * picker.width / data.columns)
            compare(lines.down[i].y, theme.spacingXs)
            compare(lines.down[i].width, 1)
            compare(lines.down[i].height, picker.height - theme.spacingXs * 2)
        }
        compare(lines.across.length, data.rows - 1)
        for (i = 0; i < lines.across.length; ++i) {
            compare(lines.across[i].y, (i + 1) * theme.touchTarget)
            compare(lines.across[i].x, theme.spacingXs)
            compare(lines.across[i].height, 1)
            compare(lines.across[i].width, picker.width - theme.spacingXs * 2)
        }
        // Each cell a column wide; the current one filled inside the frame.
        var ids = ["quick", "computer", "friend", "link"]
        for (i = 0; i < ids.length; ++i) {
            var cell = findChild(picker, "seekMode_" + ids[i])
            compare(cell.width, picker.width / data.columns)
            var at = cell.mapToItem(picker, 0, 0)
            compare(at.x, (i % data.columns) * picker.width / data.columns)
            compare(at.y, Math.floor(i / data.columns) * theme.touchTarget)
        }
        var fill = findChild(picker, "seekMode_computer").children[0]
        compare(fill.x, 4)
        compare(fill.y, 4)
        compare(fill.width, picker.width / data.columns - 8)
        compare(fill.radius, theme.compactControlRadius - 4)
        compare(fill.color, theme.accentBackground)
        compare(findChild(picker, "seekMode_quick").children[0].color, Qt.rgba(0, 0, 0, 0))
    }

    // --- OpenChallengeShare (the challenge link card) -----------------------

    Component {
        id: shareComponent
        OpenChallengeShare { width: 900 }
    }

    function matrix(size) {
        var rows = []
        for (var r = 0; r < size; ++r) {
            var row = ""
            for (var c = 0; c < size; ++c) row += (r + c) % 2 ? "1" : "0"
            rows.push(row)
        }
        return {size: size, rows: rows}
    }

    function test_theLinkCardShowsTheCodeOnlyWhenThereIsOne() {
        var share = make(shareComponent)
        verify(share.compact)
        compare(share.horizontalPadding, theme.cardPaddingCompact)
        var summary = findChild(share, "openChallengeSummary")
        verify(!summary.visible)
        share.summary = "10+0 Rapid · Casual"
        verify(summary.visible && summary.font.bold)
        var url = findChild(share, "openChallengeUrl")
        verify(url.readOnly && url.selectByMouse && url.font.bold)
        var qr = findChild(share, "openChallengeQr")
        // No code from the backend: nothing drawn, no empty frame.
        share.links = {url: "https://lichess.org/open", url_white: "https://lichess.org/white",
                       url_black: "https://lichess.org/black"}
        compare(url.text, "https://lichess.org/open")
        verify(!qr.parent.visible)
        compare(qr.moduleCount, 0)
        share.links = {url: "https://lichess.org/open", url_white: "https://lichess.org/white",
                       url_black: "https://lichess.org/black", qr_codes: {join: matrix(25)}}
        verify(qr.parent.visible)
        compare(qr.moduleCount, 25)
        // As large as scans well, and no larger.
        compare(qr.parent.width, 460)
        share.width = 400
        compare(qr.parent.width, 400 - share.horizontalPadding * 2)
    }

    // --- SettingsToggle -----------------------------------------------------

    Component {
        id: toggleComponent
        SettingsToggle { width: 900; label: "Sound"; description: "Play a sound for each move." }
    }

    function test_aToggleStartsOffWithoutADivider() {
        var toggle = make(toggleComponent)
        verify(!toggle.value)
        verify(!findChild(toggle, "settingsToggleDivider").visible)
        var knob = findChild(toggle, "settingsToggleKnob")
        compare(knob.x, knob.inset)
        compare(findChild(toggle, "settingsToggleButton").color, theme.buttonBackground)
    }

    function test_theSwitchShowsTheStateByPositionAndFill() {
        var toggle = make(toggleComponent, {divider: true})
        var divider = findChild(toggle, "settingsToggleDivider")
        verify(divider.visible)
        compare(divider.height, 1)
        compare(divider.y, 0)
        var track = findChild(toggle, "settingsToggleButton")
        var knob = findChild(toggle, "settingsToggleKnob")
        compare(track.border.width, 2)
        // Off: ink outline, hollow knob at the start.
        compare(track.border.color, theme.text)
        compare(knob.width, track.height - 16)
        compare(knob.height, knob.width)
        compare(knob.radius, knob.width / 2)
        compare(knob.inset, (track.height - knob.height) / 2)
        compare(knob.y, knob.inset)
        compare(knob.x, knob.inset)
        compare(knob.border.width, 3)
        // On: accent track, solid knob at the end.
        toggle.value = true
        compare(track.border.color, theme.accentBackground)
        compare(knob.x, track.width - knob.width - knob.inset)
        compare(knob.border.width, 0)
        // Pressed: ink outline whatever the state.
        mousePress(toggle, toggle.width / 2, toggle.height / 2)
        compare(track.border.color, theme.text)
        mouseRelease(toggle, toggle.width / 2, toggle.height / 2)
    }

    function test_longWordsWrapThenElide() {
        var words = "word "
        for (var i = 0; i < 6; ++i) words += words
        var toggle = make(toggleComponent, {width: 400, label: words, description: words})
        var label = findChild(toggle, "settingsToggleLabel")
        var description = findChild(toggle, "settingsToggleDescription")
        compare(label.lineCount, 2)
        verify(label.truncated)
        compare(description.lineCount, 3)
        verify(description.truncated)
        toggle.description = ""
        verify(!description.visible)
    }

    // --- SettingsChoiceTile -------------------------------------------------

    Component {
        id: tileComponent
        SettingsChoiceTile {
            width: 600
            label: "Brown"
            Rectangle { anchors.fill: parent; color: "brown" }
        }
    }

    function test_aTileStartsUnselectedWithItsSampleBeside() {
        var tile = make(tileComponent)
        verify(!tile.selected && !tile.vertical)
        compare(tile.border.width, 1)
        compare(tile.border.color, theme.buttonBorder)
        verify(!findChild(tile, "settingsChoiceRadioDot").visible)
        verify(!findChild(tile, "settingsChoiceLabel").font.bold)
        var sample = findChild(tile, "settingsChoiceSample")
        compare(sample.width, 0)
        compare(sample.height, 0)
        compare(tile.height, theme.touchTarget)
    }

    function test_aTileMarksTheChoiceInInkAndWeight() {
        var tile = make(tileComponent, {selected: true, sampleWidth: 64, sampleHeight: 120})
        compare(tile.border.width, theme.settingsSelectedBorder)
        compare(tile.border.color, theme.text)
        verify(findChild(tile, "settingsChoiceLabel").font.bold)
        var radio = findChild(tile, "settingsChoiceRadio")
        var dot = findChild(tile, "settingsChoiceRadioDot")
        compare(radio.radius, radio.width / 2)
        compare(radio.border.width, 3)
        verify(dot.visible)
        compare(dot.width, radio.width - 16)
        compare(dot.radius, dot.width / 2)
        // A tall sample sets the height, with the padding around it.
        compare(tile.height, 120 + tile.padding * 2)
        // Beside: the sample at the start, both centred down the tile.
        var sample = findChild(tile, "settingsChoiceSample")
        compare(sample.x, tile.padding)
        compare(sample.y, (tile.height - sample.height) / 2)
        var row = radio.parent
        compare(row.y, (tile.height - row.height) / 2)
        // Pressing an unselected tile outlines it in ink.
        tile.selected = false
        mousePress(tile, tile.width / 2, tile.height / 2)
        compare(tile.border.color, theme.text)
        mouseRelease(tile, tile.width / 2, tile.height / 2)
        compare(tile.border.color, theme.buttonBorder)
    }

    function test_aVerticalTileCentresSampleAndLabel() {
        var tile = make(tileComponent, {vertical: true, sampleWidth: 120, sampleHeight: 120, width: 300})
        var sample = findChild(tile, "settingsChoiceSample")
        compare(sample.x, (tile.width - sample.width) / 2)
        compare(sample.y, tile.padding)
        var row = findChild(tile, "settingsChoiceRadio").parent
        compare(row.x, (tile.width - row.width) / 2)
        compare(row.y, sample.y + sample.height + theme.spacingXs)
        // The narrowest tile still shows the label whole when it is bold, so
        // choosing never changes how many tiles share a row.
        tile.label = "Wooden board"
        tile.width = Math.ceil(tile.verticalMinWidth)
        tile.selected = true
        verify(!findChild(tile, "settingsChoiceLabel").truncated)
    }
}

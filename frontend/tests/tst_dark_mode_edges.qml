import QtQuick 2.5
import QtTest 1.2
import "../ui"

// A control's outline, and the frame or rail that marks a state, stands out
// from the page and the card under it by at least 3:1 in both modes. In
// dark mode the accent's deep blue is 2.7:1 on the page and 2.2:1 on a card,
// and the critical red 1.8:1 and 1.5:1, so a filled button's shape and a
// highlighted, focused, selected or switched-on control's frame were faint
// there (round 189). Their edges now take the theme's light edge tones; on
// paper they stay the fills, which are already well above 3:1.
TestCase {
    id: testCase
    name: "DarkModeEdges"
    when: windowShown
    visible: true
    width: 1000
    height: 1400

    Theme { id: theme; darkMode: true }
    Theme { id: lightTheme; darkMode: false }
    Theme { id: darkTheme; darkMode: true }

    Rectangle { anchors.fill: parent; color: theme.background }

    function luminance(c) {
        function channel(v) { return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    function contrast(a, b) {
        var la = luminance(a), lb = luminance(b)
        return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
    }

    function cleanup() {
        theme.darkMode = true
    }

    // The page, a card and a button are the surfaces a control's edge meets.
    function surfaces(t) {
        return {page: t.background, card: t.cardBackground, button: t.buttonBackground}
    }

    function standsOut(edge, t, label) {
        var all = surfaces(t)
        for (var name in all)
            verify(contrast(edge, all[name]) >= 3, label + " on the " + name + ": " + contrast(edge, all[name]).toFixed(2))
    }

    function test_edgeTonesStandOutFromEverySurface() {
        for (var t of [lightTheme, darkTheme]) {
            var mode = t.darkMode ? "dark" : "paper"
            standsOut(t.accentEdge, t, mode + " accent edge")
            standsOut(t.criticalEdge, t, mode + " critical edge")
            standsOut(t.buttonBorder, t, mode + " button outline")
        }
        // On paper the edges are the fills themselves.
        compare(lightTheme.accentEdge, lightTheme.accentBackground)
        compare(lightTheme.criticalEdge, lightTheme.criticalBackground)
        // In dark mode the fills alone would not do, which is why the edges differ.
        verify(contrast(darkTheme.accentBackground, darkTheme.cardBackground) < 3)
        verify(contrast(darkTheme.criticalBackground, darkTheme.background) < 3)
        // The labels on the fills keep their own contrast.
        verify(contrast(darkTheme.accentText, darkTheme.accentBackground) >= 4.5)
        verify(contrast(darkTheme.criticalText, darkTheme.criticalBackground) >= 4.5)
    }

    Component {
        id: buttonsComponent
        Column {
            property bool darkMode: theme.darkMode
            spacing: 10
            AppButton { objectName: "primary"; text: "Find an opponent"; highlighted: true }
            AppButton { objectName: "critical"; text: "Resign"; critical: true }
            AppButton { objectName: "secondary"; text: "Decline" }
            AppButton { objectName: "quietPrimary"; text: "Next"; highlighted: true; quiet: true }
            AppButton { objectName: "disabledPrimary"; text: "Accept"; highlighted: true; enabled: false }
            BoardToolButton { objectName: "tool"; width: 220; text: "Draw offer"; highlighted: true }
        }
    }

    function test_filledButtonsHaveAnOutlineInDarkMode() {
        var column = createTemporaryObject(buttonsComponent, testCase)
        verify(waitForRendering(column))
        var primary = findChild(column, "primary").background
        var critical = findChild(column, "critical").background
        compare(primary.border.width, theme.controlBorderWidth)
        compare(primary.border.color, theme.accentEdge)
        compare(critical.border.width, theme.controlBorderWidth)
        compare(critical.border.color, theme.criticalEdge)
        standsOut(primary.border.color, theme, "primary button outline")
        standsOut(critical.border.color, theme, "critical button outline")
        // The fill itself is what it was: the label's contrast is on it.
        compare(primary.color, theme.accentBackground)
        compare(critical.color, theme.criticalBackground)
        // A quiet one keeps no frame; a disabled one keeps its light outline.
        compare(findChild(column, "quietPrimary").background.border.width, 0)
        compare(findChild(column, "disabledPrimary").background.border.color, theme.disabledBorder)
        // The highlighted board button's frame takes the edge too.
        var tool = findChild(column, "tool").background
        compare(tool.border.color, theme.accentEdge)
        standsOut(tool.border.color, theme, "highlighted tool button")

        // Pressed is still the full inversion, edge and all.
        var button = findChild(column, "primary")
        mousePress(button, button.width / 2, button.height / 2)
        compare(primary.color, theme.text)
        compare(primary.border.color, theme.text)
        mouseRelease(button, button.width / 2, button.height / 2)

        // On paper a fill needs no outline, as before.
        theme.darkMode = false
        compare(primary.border.width, 0)
        compare(critical.border.width, 0)
        compare(tool.border.color, theme.accentBackground)
    }

    Component {
        id: fieldsComponent
        Column {
            property bool darkMode: theme.darkMode
            spacing: 10
            AppTextField { objectName: "focused"; width: 600; placeholderText: "Lichess username" }
            AppTextField { objectName: "unfocused"; width: 600; placeholderText: "Message" }
        }
    }

    function test_aFocusedFieldIsOutlinedMoreStronglyNotLess() {
        var column = createTemporaryObject(fieldsComponent, testCase)
        verify(waitForRendering(column))
        var field = findChild(column, "focused")
        field.forceActiveFocus()
        tryVerify(function() { return field.activeFocus })
        var focusedFrame = field.background
        var restingFrame = findChild(column, "unfocused").background
        for (var dark of [true, false]) {
            theme.darkMode = dark
            var mode = dark ? "dark" : "paper"
            compare(focusedFrame.border.color, theme.accentEdge, mode)
            verify(focusedFrame.border.width > restingFrame.border.width, mode)
            standsOut(focusedFrame.border.color, theme, mode + " focused field")
            var all = surfaces(theme)
            for (var name in all)
                verify(contrast(focusedFrame.border.color, all[name]) >= contrast(restingFrame.border.color, all[name]) * 0.75,
                       mode + " focus outline much fainter than the resting one on the " + name)
        }
    }

    Component {
        id: choicesComponent
        Column {
            spacing: 10
            SegmentedControl {
                objectName: "segments"
                darkMode: theme.darkMode
                width: 600
                options: [{id: "a", label: "Casual"}, {id: "b", label: "Rated"}]
                value: "a"
            }
            SeekModePicker {
                objectName: "modes"
                darkMode: theme.darkMode
                width: 900
                value: "quick"
                options: [{id: "quick", label: "Quick pairing"}, {id: "friend", label: "Challenge a friend"}]
            }
            SettingsToggle { objectName: "toggle"; darkMode: theme.darkMode; width: 900; label: "Dark mode"; value: true }
        }
    }

    // The rectangles inside `item` drawn with the accent fill.
    function accentFills(item) {
        var found = []
        function walk(i) {
            if (!i || !i.visible) return
            if (i.radius !== undefined && i.border !== undefined && Qt.colorEqual(i.color, theme.accentBackground)) found.push(i)
            for (var k = 0; k < i.children.length; k++) walk(i.children[k])
        }
        walk(item)
        return found
    }

    function test_aSelectedChoiceAndAnOnSwitchHaveAnEdge() {
        var column = createTemporaryObject(choicesComponent, testCase)
        verify(waitForRendering(column))
        for (var name of ["segments", "modes"]) {
            var fills = accentFills(findChild(column, name))
            compare(fills.length, 1, name + " shows one selected choice")
            verify(fills[0].border.width >= 2, name + " selected choice has no edge")
            compare(fills[0].border.color, theme.accentEdge)
            standsOut(fills[0].border.color, theme, name + " selected choice")
        }
        var track = findChild(findChild(column, "toggle"), "settingsToggleButton")
        compare(track.color, theme.accentBackground)
        compare(track.border.color, theme.accentEdge)
        standsOut(track.border.color, theme, "switched-on toggle")
    }

    Component {
        id: homeRowsComponent
        Column {
            spacing: 10
            width: 900
            HomeGameRow {
                objectName: "yourMove"
                width: 900
                cardId: "mine"
                index: 0
                darkMode: theme.darkMode
                modelData: ({game_id: "mine", opponent_name: "Rival", is_my_turn: true})
            }
            HomeChallengeRow {
                objectName: "invitation"
                width: 900
                cardId: "c1"
                index: 0
                darkMode: theme.darkMode
                modelData: ({id: "c1", challenger: "Rival", variant: "standard", board_supported: true})
            }
        }
    }

    // The visible rail: a narrow rounded bar down a row's left edge.
    function railOf(row) {
        for (var i = 0; i < row.children.length; i++) {
            var c = row.children[i]
            if (c.visible && c.radius !== undefined && c.width === theme.sectionRailWidth && c.height > c.width * 2) return c
        }
        return null
    }

    function test_aRowNeedingYouIsMarkedByAnEdgeThatShows() {
        var column = createTemporaryObject(homeRowsComponent, testCase)
        verify(waitForRendering(column))
        var row = findChild(column, "yourMove")
        verify(row.attention, "the row needs your move")
        compare(row.border.color, theme.accentEdge)
        standsOut(row.border.color, theme, "your-move row's frame")
        var rail = railOf(row)
        verify(rail, "your-move rail")
        verify(contrast(rail.color, row.color) >= 3, "rail on its row: " + contrast(rail.color, row.color).toFixed(2))
        var invitation = findChild(column, "invitation")
        var invitationRail = railOf(invitation)
        verify(invitationRail, "invitation rail")
        standsOut(invitationRail.color, theme, "invitation rail")
    }

    QtObject {
        id: historyStub
        property bool darkMode: theme.darkMode
        property var games: [{game_id: "g1", opponent_name: "Rival", result: "win", speed: "blitz"}]
        property bool openingReview: true
        property string openingGameId: "g1"
        property bool gameExportCoolingDown: false
        property real referenceTimeMs: 1766000000000
        function activateGame(game) {}
        function retryReview(game) {}
        function openPgnExport(id, now) {}
    }

    Component {
        id: historyCardComponent
        HistoryGameCard { width: 900; gameIndex: 0; history: historyStub }
    }

    function test_aGameBeingOpenedIsFramedByAnEdgeThatShows() {
        var card = createTemporaryObject(historyCardComponent, testCase)
        verify(waitForRendering(card))
        verify(card.opening)
        var frame = null
        for (var i = 0; i < card.children.length && !frame; i++) {
            var c = card.children[i]
            if (c.visible && c.border !== undefined && c.border.width === 4 && c.color.a === 0) frame = c
        }
        verify(frame, "the opening frame")
        compare(frame.border.color, theme.accentEdge)
        standsOut(frame.border.color, theme, "opening frame")
    }
}

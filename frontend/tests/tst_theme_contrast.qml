import QtQuick 2.5
import QtTest 1.2
import "../ui"

// WCAG 2 contrast floor for every text/background token pair the app draws,
// in light and dark mode. sRGB numbers overstate what the Gallery 3 panel
// shows, so body copy is held to AAA (7:1) where the palette allows it and
// nothing text-bearing may fall below AA (4.5:1).
TestCase {
    id: testCase
    name: "ThemeContrast"

    readonly property real aa: 4.5
    readonly property real aaa: 7.0

    Theme { id: lightTheme; darkMode: false }
    Theme { id: darkTheme; darkMode: true }

    function channel(value) {
        return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4)
    }

    function luminance(color) {
        return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
    }

    function contrast(foreground, background) {
        var a = luminance(foreground)
        var b = luminance(background)
        return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
    }

    // Surfaces text sits on: the page (also every dialog panel), cards, and
    // the paper fill of buttons, segments and text fields.
    readonly property var surfaces: ["background", "cardBackground", "buttonBackground"]

    function pairs() {
        var rows = []
        function add(foreground, backgrounds, minimum) {
            for (var i = 0; i < backgrounds.length; ++i)
                rows.push({foreground: foreground, background: backgrounds[i], minimum: minimum})
        }
        add("text", surfaces, aaa)
        add("cardTitleText", surfaces, aaa)
        add("textMuted", ["background", "cardBackground"], aaa)
        add("textMuted", ["buttonBackground"], aa)
        // Disabled buttons drop their fill, so their label sits on the page
        // or a card. WCAG exempts it; the app still keeps it readable.
        add("disabledText", ["background", "cardBackground"], aa)
        add("errorText", surfaces, aa)
        add("lossText", surfaces, aa)
        add("winText", surfaces, aa)
        add("drawText", surfaces, aa)
        add("judgmentInaccuracy", surfaces, aa)
        add("judgmentMistake", surfaces, aa)
        add("judgmentBlunder", surfaces, aa)
        // Filled controls. The accent label aims above bare AA because it is
        // every primary button's text.
        rows.push({foreground: "accentText", background: "accentBackground", minimum: 5.0})
        rows.push({foreground: "criticalText", background: "criticalBackground", minimum: aaa})
        // Pressed controls invert: page color on ink.
        rows.push({foreground: "background", background: "text", minimum: aaa})
        return rows
    }

    function test_textPairsMeetTheFloor_data() {
        var rows = []
        var base = pairs()
        for (var mode = 0; mode < 2; ++mode) {
            for (var i = 0; i < base.length; ++i) {
                var row = base[i]
                rows.push({
                    tag: (mode ? "dark " : "light ") + row.foreground + " on " + row.background,
                    dark: mode === 1,
                    foreground: row.foreground,
                    background: row.background,
                    minimum: row.minimum
                })
            }
        }
        return rows
    }

    function test_textPairsMeetTheFloor(data) {
        var theme = data.dark ? darkTheme : lightTheme
        var ratio = contrast(theme[data.foreground], theme[data.background])
        verify(ratio >= data.minimum,
            data.foreground + " " + theme[data.foreground] + " on " + data.background + " " +
            theme[data.background] + " is " + ratio.toFixed(2) + ":1, needs " + data.minimum + ":1")
    }

    // Disabled labels must still read as disabled next to secondary copy.
    function test_disabledTextStaysLighterThanMutedText_data() {
        return [{tag: "light", dark: false}, {tag: "dark", dark: true}]
    }

    function test_disabledTextStaysLighterThanMutedText(data) {
        var theme = data.dark ? darkTheme : lightTheme
        var muted = contrast(theme.textMuted, theme.background)
        var disabled = contrast(theme.disabledText, theme.background)
        verify(muted - disabled >= 1.5,
            "textMuted " + muted.toFixed(2) + ":1 vs disabledText " + disabled.toFixed(2) + ":1")
    }

    // Guards the helper itself against a silently wrong formula.
    function test_contrastMatchesWcagReferenceValues() {
        var black = Qt.rgba(0, 0, 0, 1)
        var white = Qt.rgba(1, 1, 1, 1)
        var grey = Qt.rgba(0x76 / 255, 0x76 / 255, 0x76 / 255, 1)
        fuzzyCompare(contrast(black, white), 21, 0.001)
        fuzzyCompare(contrast(white, white), 1, 0.001)
        // #767676 on white is the textbook "just passes AA" grey.
        fuzzyCompare(contrast(grey, white), 4.54, 0.01)
    }
}

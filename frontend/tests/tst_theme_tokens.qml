import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Type scale, spacing rhythm and the bundled typeface. Values are asserted
// structurally (five sizes, a 12 px base, one family) rather than as a copy
// of Theme.qml, so retuning a size keeps the suite green while drifting off
// the system does not.
TestCase {
    id: testCase
    name: "ThemeTokens"
    when: windowShown
    visible: true
    width: 954
    height: 400

    Theme { id: theme }

    Component {
        id: themeComponent
        Theme {}
    }

    Text {
        id: regularSample
        text: "Rated Rapid 10+5 · ‹ Previous … −1 ½"
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
    }

    Text {
        id: boldSample
        text: "Your move"
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
        font.bold: true
    }

    readonly property var scale: [theme.fontCaption, theme.fontBody, theme.fontTitle,
        theme.fontHeading, theme.fontDisplay]

    function test_typeScaleHasFiveClearlySeparatedSteps() {
        for (var i = 1; i < scale.length; ++i) {
            // A 4 px step is invisible on e-ink; each step is at least ~1.2x.
            verify(scale[i] >= scale[i - 1] * 1.2,
                scale[i - 1] + " -> " + scale[i] + " is too close a step")
        }
        verify(theme.fontCaption >= 30, "caption is the legibility floor")
    }

    function test_roleAliasesLandOnTheScale_data() {
        return [
            {tag: "fontSmall", value: theme.fontSmall, expected: theme.fontCaption},
            {tag: "fontEyebrow", value: theme.fontEyebrow, expected: theme.fontCaption},
            {tag: "fontLabel", value: theme.fontLabel, expected: theme.fontBody},
            {tag: "fontLarge", value: theme.fontLarge, expected: theme.fontTitle},
            {tag: "fontButton", value: theme.fontButton, expected: theme.fontTitle},
            {tag: "fontClock", value: theme.fontClock, expected: theme.fontDisplay}
        ]
    }

    function test_roleAliasesLandOnTheScale(data) {
        compare(data.value, data.expected)
        verify(scale.indexOf(data.value) >= 0)
    }

    function test_spacingSharesTheTwelvePixelUnit_data() {
        return [
            {tag: "spacingXs", value: theme.spacingXs},
            {tag: "spacingSmall", value: theme.spacingSmall},
            {tag: "spacingMedium", value: theme.spacingMedium},
            {tag: "spacingLarge", value: theme.spacingLarge},
            {tag: "pageSideMargin", value: theme.pageSideMargin},
            {tag: "boardPageSideMargin", value: theme.boardPageSideMargin},
            {tag: "pageTopMargin", value: theme.pageTopMargin},
            {tag: "pageBottomMargin", value: theme.pageBottomMargin},
            {tag: "buttonPaddingV", value: theme.buttonPaddingV},
            {tag: "buttonPaddingH", value: theme.buttonPaddingH},
            {tag: "textFieldWidthNarrow", value: theme.textFieldWidthNarrow},
            {tag: "textFieldWidthMedium", value: theme.textFieldWidthMedium},
            {tag: "textFieldWidthWide", value: theme.textFieldWidthWide}
        ]
    }

    function test_spacingSharesTheTwelvePixelUnit(data) {
        verify(data.value > 0)
        compare(data.value % theme.spacingUnit, 0)
    }

    function test_spacingStepsAscend() {
        verify(theme.spacingXs < theme.spacingSmall)
        verify(theme.spacingSmall < theme.spacingMedium)
        verify(theme.spacingMedium < theme.spacingLarge)
        verify(theme.boardPageSideMargin <= theme.pageSideMargin)
    }

    function test_bundledTypefaceLoads() {
        compare(theme.regularFontLoader.status, FontLoader.Ready)
        compare(theme.boldFontLoader.status, FontLoader.Ready)
        verify(theme.bundledFontReady)
        compare(theme.regularFontLoader.name, "Inter")
        compare(theme.boldFontLoader.name, "Inter")
        compare(theme.fontFamily, "Inter")
        // The resource URL is relative to Theme.qml (AppLoad namespaces the
        // app's qrc root, so an absolute qrc:/ path would not resolve there).
        verify(String(theme.regularFontLoader.source).indexOf("qrc:/") !== 0)
    }

    function test_textResolvesBothBundledFaces() {
        compare(regularSample.fontInfo.family, "Inter")
        verify(!regularSample.fontInfo.bold)
        compare(boldSample.fontInfo.family, "Inter")
        verify(boldSample.fontInfo.bold)
        verify(boldSample.fontInfo.weight >= Font.Bold)
    }

    // Theme is instantiated in nearly every component, so each instance must
    // reuse the process-wide FontLoader cache: the face is ready at creation,
    // with no asynchronous Loading phase for bindings to observe.
    function test_everyThemeInstanceIsReadyAtCreation() {
        var themes = []
        for (var i = 0; i < 50; ++i) {
            var instance = createTemporaryObject(themeComponent, testCase, {darkMode: i % 2 === 1})
            verify(instance)
            compare(instance.regularFontLoader.status, FontLoader.Ready)
            compare(instance.boldFontLoader.status, FontLoader.Ready)
            compare(instance.fontFamily, theme.fontFamily)
            themes.push(instance)
        }
    }

    function test_fallbackFamilyIsUsable() {
        // fontFamily falls back to the platform default while the bundle is
        // unavailable; that default must name a real family.
        verify(String(Qt.application.font.family).length > 0)
    }
}

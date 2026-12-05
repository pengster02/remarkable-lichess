import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Type scale and spacing rhythm. Values are asserted
// structurally (five sizes, a 12 px base) rather than as a copy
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

}

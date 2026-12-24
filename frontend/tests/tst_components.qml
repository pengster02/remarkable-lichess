import QtQuick 2.9
import QtTest 1.2
import "../ui"
import "../ui/EinkFlash.js" as EinkFlash

// Shared components added in the second UI pass: ListRow (and MenuRow on
// top of it), the bundled icon font, icon slots on buttons, and the
// overlay refresh rule (one flashing Content refresh on open and close).
TestCase {
    id: testCase
    name: "Components"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Theme { id: theme }

    // Every name Icon.qml documents.
    readonly property var iconNames: ["back", "forward", "first", "last", "expand", "menu", "more",
        "flip", "takeback", "draw", "resign", "berserk", "explore", "lines", "annotate", "share",
        "check", "close", "refresh", "dot", "ring", "offline", "add", "home", "history",
        "settings", "logout", "previous", "next", "chevron"]

    function refreshAreaIn(item) {
        for (var i = 0; i < item.children.length; ++i) {
            var child = item.children[i]
            if (child.hasOwnProperty("displayMethod") && child.hasOwnProperty("platformContentMethod"))
                return child
        }
        return null
    }

    function flashesIn(item) {
        var found = []
        for (var i = 0; i < item.children.length; ++i) {
            if (item.children[i].objectName === "overlayFlashRefresh") found.push(item.children[i])
        }
        return found
    }

    Component {
        id: rowsComponent
        Column {
            width: 800
            spacing: 12
            property int clicks: 0
            property string currentChoice: "b"
            ListRow { objectName: "plainRow"; title: "Board"; onClicked: parent.clicks++ }
            ListRow {
                objectName: "valueRow"
                title: "Piece set"
                value: "Merida"
                chevron: true
                icon.name: "settings"
            }
            ListRow {
                objectName: "subtitleRow"
                title: "Unsaved variations"
                subtitle: "2 games · tap to reopen"
            }
            ListRow {
                objectName: "choiceRow"
                title: "Choice B"
                checked: parent.currentChoice === "b"
                onClicked: parent.clicks++
            }
            ListRow { objectName: "currentRow"; title: "7… Bb7"; highlighted: true }
            ListRow {
                objectName: "disabledRow"
                title: "Unavailable"
                subtitle: "Sign in first"
                enabled: false
                onClicked: parent.clicks++
            }
            ListRow { objectName: "flatRow"; title: "Inside a card"; flat: true }
            MenuRow {
                objectName: "menuRow"
                title: "Filters"
                subtitle: "All games · All speeds"
                marker: "Change"
                onClicked: parent.clicks++
            }
        }
    }

    function test_listRowIsOneTallTapTarget() {
        var column = createTemporaryObject(rowsComponent, testCase)
        var row = findChild(column, "plainRow")
        compare(row.height, theme.listRowMinHeight)
        verify(row.height >= theme.touchTarget)
        compare(row.width, column.width)
        compare(row.text, "Board")
        // A plain row has nothing at its end, and its title runs to the
        // padding there; only a row that asks for one shows a chevron.
        verify(!findChild(row, "listRowChevron").visible)
        verify(!findChild(row, "listRowValue").visible)
        var plainTitle = findChild(row, "listRowTitle")
        fuzzyCompare(plainTitle.mapToItem(row, 0, 0).x + plainTitle.width, row.width - row.rightPadding, 0.5)
        fuzzyCompare(row.contentItem.implicitWidth, plainTitle.implicitWidth, 0.5)
        // Whole-row tap: both ends of the row count.
        mouseClick(row, 4, row.height / 2)
        mouseClick(row, row.width - 4, row.height - 4)
        compare(column.clicks, 2)
        // A value of one character, a count say, shows like any other.
        row.value = "3"
        verify(findChild(row, "listRowValue").visible)
        row.value = ""
        // A subtitle adds a second line; the row grows rather than clips.
        var subtitled = findChild(column, "subtitleRow")
        verify(subtitled.height >= theme.listRowMinHeight)
        var subtitle = findChild(subtitled, "listRowSubtitle")
        verify(subtitle.visible)
        verify(subtitle.mapToItem(subtitled, 0, 0).y + subtitle.height <= subtitled.height - theme.listRowPaddingV + 1)
        // Half a small gap under the title.
        var subtitledTitle = findChild(subtitled, "listRowTitle")
        fuzzyCompare(subtitle.mapToItem(subtitled, 0, 0).y,
                     subtitledTitle.mapToItem(subtitled, 0, subtitledTitle.height).y + theme.spacingXs / 2, 0.5)
        // One line unless the row asks to wrap, in the muted ink.
        compare(subtitle.wrapMode, Text.NoWrap)
        compare(subtitle.elide, Text.ElideRight)
        compare(subtitle.color, theme.textMuted)
    }

    function test_listRowTrailingValueCheckAndChevron() {
        var column = createTemporaryObject(rowsComponent, testCase)
        var row = findChild(column, "valueRow")
        var value = findChild(row, "listRowValue")
        var chevron = findChild(row, "listRowChevron")
        var title = findChild(row, "listRowTitle")
        var icon = findChild(row, "listRowIcon")
        verify(value.visible && chevron.visible && icon)
        compare(value.text, "Merida")
        compare(icon.name, "settings")
        // Leading icon, then the title, then value and chevron at the end.
        verify(icon.mapToItem(row, 0, 0).x < title.mapToItem(row, 0, 0).x)
        verify(title.mapToItem(row, 0, 0).x + title.width <= value.mapToItem(row, 0, 0).x)
        verify(value.mapToItem(row, 0, 0).x + value.width <= chevron.mapToItem(row, 0, 0).x)
        fuzzyCompare(chevron.mapToItem(row, 0, 0).x + chevron.width, row.width - row.rightPadding, 1)
        verify(!findChild(row, "listRowCheck").visible)

        // A bound check mark survives a tap: the row is not checkable.
        var choice = findChild(column, "choiceRow")
        verify(findChild(choice, "listRowCheck").visible)
        // With no value, the title stops one gap short of the check mark.
        var check = findChild(choice, "listRowCheck")
        var choiceTitle = findChild(choice, "listRowTitle")
        fuzzyCompare(choiceTitle.mapToItem(choice, 0, 0).x + choiceTitle.width,
                     check.mapToItem(choice, 0, 0).x - theme.spacingXs, 0.5)
        mouseClick(choice, choice.width / 2, choice.height / 2)
        verify(choice.checked)
        column.currentChoice = "a"
        verify(!choice.checked)
        verify(!findChild(choice, "listRowCheck").visible)
    }

    function test_listRowStatesUseOutlineAndWeight() {
        var column = createTemporaryObject(rowsComponent, testCase)
        var plain = findChild(column, "plainRow")
        var current = findChild(column, "currentRow")
        var disabled = findChild(column, "disabledRow")
        var flat = findChild(column, "flatRow")
        compare(plain.background.border.width, theme.controlBorderWidth)
        compare(plain.background.border.color, theme.buttonBorder)
        compare(plain.background.color, theme.buttonBackground)
        verify(!findChild(plain, "listRowTitle").font.bold)

        // Current row: heavy ink outline and bold title, same paper fill.
        compare(current.background.border.width, theme.listRowHighlightBorder)
        compare(current.background.border.color, theme.text)
        compare(current.background.color, theme.buttonBackground)
        verify(findChild(current, "listRowTitle").font.bold)

        // Disabled: no fill, light outline, legible muted text, no clicks.
        compare(disabled.background.color, Qt.rgba(0, 0, 0, 0))
        compare(disabled.background.border.color, theme.disabledBorder)
        compare(findChild(disabled, "listRowTitle").color, theme.disabledText)
        compare(findChild(disabled, "listRowSubtitle").color, theme.disabledText)
        mouseClick(disabled, disabled.width / 2, disabled.height / 2)
        compare(column.clicks, 0)

        // Flat rows (inside a card) drop the frame and keep a rule.
        compare(flat.background.border.width, 0)
        compare(flat.background.color, Qt.rgba(0, 0, 0, 0))
        verify(findChild(flat, "listRowDivider").visible)
        verify(!findChild(plain, "listRowDivider").visible)
    }

    function test_listRowInvertsAndRefreshesFastOnlyWhilePressed() {
        var column = createTemporaryObject(rowsComponent, testCase)
        var row = findChild(column, "plainRow")
        var area = refreshAreaIn(row)
        verify(area)
        compare(area.displayMethod, EinkRefreshArea.UI)
        mousePress(row, row.width / 2, row.height / 2)
        verify(row.pressed)
        compare(area.displayMethod, EinkRefreshArea.Fast)
        compare(row.background.color, theme.text)
        compare(findChild(row, "listRowTitle").color, theme.background)
        mouseRelease(row, row.width / 2, row.height / 2)
        compare(area.displayMethod, EinkRefreshArea.UI)
        compare(findChild(row, "listRowTitle").color, theme.text)
    }

    function test_menuRowKeepsItsApiOnListRow() {
        var column = createTemporaryObject(rowsComponent, testCase)
        var row = findChild(column, "menuRow")
        verify(row.hasOwnProperty("marker") && row.hasOwnProperty("wrapSubtitle") &&
               row.hasOwnProperty("minimumHeight"))
        compare(findChild(row, "menuRowSubtitle").text, "All games · All speeds")
        compare(findChild(row, "listRowValue").text, "Change")
        verify(row.height >= theme.listRowMinHeight)
        mouseClick(row, row.width / 2, row.height / 2)
        compare(column.clicks, 1)
        row.minimumHeight = 200
        compare(row.height, 200)
    }

    Component {
        id: iconComponent
        Icon {}
    }

    function test_iconFontCoversEveryName() {
        var icon = createTemporaryObject(iconComponent, testCase, {name: "flip"})
        verify(icon.fontReady)
        compare(icon.width, theme.iconSize)
        compare(icon.height, theme.iconSize)
        var glyph = findChild(icon, "iconGlyph")
        compare(glyph.font.family, "AppIconGlyphs")
        compare(glyph.text, "")
        // The font's line box is its em box: the glyph fills the square.
        compare(glyph.contentHeight, theme.iconSize)

        // Every documented name is a real glyph, not the empty-box one.
        var metrics = createTemporaryQmlObject("import QtQuick 2.9; TextMetrics {}", testCase)
        metrics.font.family = glyph.font.family
        metrics.font.pixelSize = 48
        metrics.text = ""
        // A copy: the property hands back a live value that follows `text`.
        var missing = JSON.stringify(metrics.tightBoundingRect)
        var seen = {}
        for (var name of iconNames) {
            icon.name = name
            verify(icon.glyph.length === 1, name)
            metrics.text = icon.glyph
            var box = metrics.tightBoundingRect
            verify(box.width > 0 && box.height > 0, name)
            verify(JSON.stringify(box) !== missing, name + " renders the missing-glyph box")
            fuzzyCompare(metrics.advanceWidth, 48, 0.1)
            seen[icon.glyph] = true
        }
        // Aliases aside, every icon is its own glyph.
        compare(Object.keys(seen).length, iconNames.length - 3)
    }

    function test_iconStrokesStayCrispAtTheStandardSizes() {
        // 48 and 72 are multiples of the 24-unit design grid, so the menu
        // glyph's bars are whole-pixel tall: 4 px and 6 px, all >= 3 px.
        verify(theme.iconSize % 24 === 0 && theme.iconSizeLarge % 24 === 0)
        verify(theme.iconSizeSmall * 2 / 24 >= 3)
        var icon = createTemporaryObject(iconComponent, testCase, {name: "dot", size: 30, color: "red"})
        compare(findChild(icon, "iconGlyph").color, Qt.color("red"))
        compare(icon.width, 30)
    }

    Component {
        id: buttonsComponent
        Column {
            width: 800
            spacing: 12
            AppButton { objectName: "plain"; text: "Flip board" }
            AppButton { objectName: "withIcon"; text: "Flip board"; icon.name: "flip" }
            AppButton { objectName: "leftIcon"; width: 600; text: "Offer draw"; icon.name: "draw"; textAlignment: Text.AlignLeft }
            BoardToolButton { objectName: "navNext"; width: 110; text: "Next"; icon.name: "next"; icon.width: theme.iconSizeLarge; iconOnly: true }
            BoardToolButton { objectName: "toolWithIcon"; width: 220; text: "Menu"; icon.name: "menu" }
            BoardToolButton { objectName: "toolDisabled"; width: 220; text: "Lines"; enabled: false; icon.name: "lines" }
            AppButton {
                objectName: "iconAfter"
                width: 300
                compact: true
                quiet: true
                text: "Next"
                icon.name: "forward"
                iconAfterLabel: true
                textAlignment: Text.AlignRight
            }
            ConfirmAction {
                objectName: "confirmWithIcon"
                width: 600
                actionText: "Resign"
                confirmText: "Confirm resign"
                critical: true
                icon: "resign"
            }
        }
    }

    function test_buttonsShowAnOptionalIconBeforeTheLabel() {
        var column = createTemporaryObject(buttonsComponent, testCase)
        var plain = findChild(column, "plain")
        var withIcon = findChild(column, "withIcon")
        verify(!plain.hasIcon)
        verify(!findChild(plain, "buttonIcon").item)
        verify(withIcon.hasIcon && withIcon.showsLabel)
        var loader = findChild(withIcon, "buttonIcon")
        var glyph = loader.item
        verify(glyph)
        compare(glyph.size, theme.iconSize)
        compare(glyph.color, withIcon.contentItem.color)
        // The icon widens the button's natural width by itself plus a gap.
        compare(withIcon.naturalWidth, plain.naturalWidth + theme.iconSize + theme.iconLabelGap)
        verify(!withIcon.contentItem.truncated)
        // Icon and label are centered together, the icon first.
        var label = withIcon.contentItem
        var iconLeft = loader.mapToItem(withIcon, 0, 0).x
        var textLeft = label.mapToItem(withIcon, 0, 0).x + label.leftPadding +
            (label.width - label.leftPadding - label.contentWidth) / 2
        fuzzyCompare(textLeft - (iconLeft + theme.iconSize), theme.iconLabelGap, 1)
        fuzzyCompare(iconLeft - withIcon.leftPadding,
                     withIcon.width - withIcon.rightPadding - (textLeft + label.contentWidth), 2)
        // Left-aligned labels put the icon at the start.
        var leftIcon = findChild(column, "leftIcon")
        compare(findChild(leftIcon, "buttonIcon").mapToItem(leftIcon, 0, 0).x, leftIcon.leftPadding)
        // "Next ›": after a right-aligned label, flush with the end.
        var after = findChild(column, "iconAfter")
        var afterIcon = findChild(after, "buttonIcon")
        var afterLabel = after.contentItem
        compare(afterLabel.leftPadding, 0)
        compare(afterLabel.rightPadding, theme.iconSize + theme.iconLabelGap)
        fuzzyCompare(afterIcon.mapToItem(after, 0, 0).x + theme.iconSize, after.width - after.rightPadding, 1)
        verify(!afterLabel.truncated)
        // A ConfirmAction passes its icon to the action in every state.
        var confirm = findChild(column, "confirmWithIcon")
        var primary = findChild(confirm, "confirmActionPrimary")
        compare(primary.icon.name, "resign")
        primary.clicked()
        verify(confirm.armed)
        compare(findChild(primary, "buttonIcon").item.name, "resign")

        // Pressed: the icon inverts with the label.
        mousePress(withIcon, withIcon.width / 2, withIcon.height / 2)
        compare(glyph.color, theme.background)
        mouseRelease(withIcon, withIcon.width / 2, withIcon.height / 2)
        compare(glyph.color, theme.text)
    }

    Component {
        id: variantButtonsComponent
        Column {
            width: 800
            spacing: 12
            AppButton { objectName: "vPlain"; text: "Go" }
            AppButton { objectName: "vHighlighted"; text: "Go"; highlighted: true }
            AppButton { objectName: "vCritical"; text: "Go"; critical: true }
            AppButton { objectName: "vHighlightedQuiet"; text: "Go"; highlighted: true; quiet: true }
            AppButton { objectName: "vCriticalQuiet"; text: "Go"; critical: true; quiet: true }
            AppButton { objectName: "vIconOnlyNoIcon"; text: "Go"; iconOnly: true }
            AppButton { objectName: "vIconOnly"; width: 300; text: "Go"; icon.name: "next"; iconOnly: true }
            AppButton { objectName: "vWideIcon"; width: 600; text: "Go"; icon.name: "flip" }
            AppButton { objectName: "vColoured"; text: "Go"; icon.name: "flip"; icon.color: "red" }
            AppButton { objectName: "vLong"; width: 300; text: "A label far too long to fit on one line here" }
            AppButton { objectName: "vTwoLines"; width: 300; maximumLabelLines: 2; text: "A label far too long to fit on one line here" }
        }
    }

    function test_buttonWeightOutlineAndSizeFollowTheVariant() {
        var column = createTemporaryObject(variantButtonsComponent, testCase)
        verify(waitForRendering(column))
        // Bold marks the filled actions; a quiet one stays regular.
        var bold = {vPlain: false, vHighlighted: true, vCritical: true,
                    vHighlightedQuiet: false, vCriticalQuiet: false}
        for (var name in bold)
            compare(findChild(column, name).font.bold, bold[name], name)
        // A fill needs no outline; the plain button keeps it.
        var plain = findChild(column, "vPlain")
        compare(plain.background.border.width, theme.controlBorderWidth)
        compare(findChild(column, "vHighlighted").background.border.width, 0)
        compare(findChild(column, "vCritical").background.border.width, 0)
        // Nothing dense around it: full size, and a short label still gets
        // a two-target-wide button.
        verify(!plain.compact)
        compare(plain.font.pixelSize, theme.fontButton)
        verify(plain.naturalWidth < theme.touchTarget * 2)
        compare(plain.width, theme.touchTarget * 2)
    }

    function test_buttonIconPlacementAndLabelLines() {
        var column = createTemporaryObject(variantButtonsComponent, testCase)
        verify(waitForRendering(column))
        // iconOnly without an icon still shows the words.
        var noIcon = findChild(column, "vIconOnlyNoIcon")
        verify(noIcon.showsLabel)
        compare(noIcon.contentItem.text, "Go")
        // An AppButton's icon alone: no gap reserved, centred both ways.
        var iconOnly = findChild(column, "vIconOnly")
        verify(!iconOnly.showsLabel)
        compare(iconOnly.contentItem.text, "")
        compare(iconOnly.iconSpace, theme.iconSize)
        var label = iconOnly.contentItem
        var loader = findChild(iconOnly, "buttonIcon")
        compare(loader.x, Math.round((label.width - loader.width) / 2))
        compare(loader.y, Math.round((label.height - loader.height) / 2))
        fuzzyCompare(loader.mapToItem(iconOnly, 0, 0).y + loader.height / 2, iconOnly.height / 2, 1)
        // In a wide centred button the icon and the words centre together;
        // the label's end keeps no padding.
        var wide = findChild(column, "vWideIcon")
        var wideLabel = wide.contentItem
        compare(wideLabel.rightPadding, 0)
        var wideIcon = findChild(wide, "buttonIcon")
        var iconLeft = wideIcon.mapToItem(wide, 0, 0).x
        var textEnd = wideLabel.mapToItem(wide, 0, 0).x + wideLabel.leftPadding +
            (wideLabel.width - wideLabel.leftPadding - wideLabel.contentWidth) / 2 + wideLabel.contentWidth
        verify(iconLeft - wide.leftPadding > 100)
        fuzzyCompare(iconLeft - wide.leftPadding, wide.width - wide.rightPadding - textEnd, 2)
        // An icon colour holds at rest and gives way to the inversion.
        var coloured = findChild(column, "vColoured")
        var glyph = findChild(coloured, "buttonIcon").item
        compare(glyph.color, Qt.color("red"))
        mousePress(coloured, coloured.width / 2, coloured.height / 2)
        compare(glyph.color, theme.background)
        mouseRelease(coloured, coloured.width / 2, coloured.height / 2)
        compare(glyph.color, Qt.color("red"))
        // One line by default, elided; two lines when asked.
        var longLabel = findChild(column, "vLong").contentItem
        compare(longLabel.wrapMode, Text.NoWrap)
        compare(longLabel.maximumLineCount, 1)
        compare(longLabel.lineCount, 1)
        verify(longLabel.truncated)
        var two = findChild(column, "vTwoLines").contentItem
        compare(two.wrapMode, Text.WordWrap)
        compare(two.lineCount, 2)
    }

    function test_toolButtonsCanShowTheIconAlone() {
        var column = createTemporaryObject(buttonsComponent, testCase)
        var nav = findChild(column, "navNext")
        verify(!nav.showsLabel)
        compare(nav.text, "Next")
        compare(nav.contentItem.text, "")
        var loader = findChild(nav, "buttonIcon")
        compare(loader.item.size, theme.iconSizeLarge)
        compare(loader.item.name, "next")
        // Centered on whole pixels.
        var x = loader.mapToItem(nav, 0, 0).x
        fuzzyCompare(x + theme.iconSizeLarge / 2, nav.width / 2, 1)
        compare(x, Math.round(x))
        compare(loader.mapToItem(nav, 0, 0).y, Math.round(loader.mapToItem(nav, 0, 0).y))

        var tool = findChild(column, "toolWithIcon")
        verify(tool.showsLabel && !tool.contentItem.truncated)
        compare(tool.contentItem.text, "Menu")
        // Disabled tool buttons match AppButton: no fill, light outline.
        var disabled = findChild(column, "toolDisabled")
        compare(disabled.background.color, Qt.rgba(0, 0, 0, 0))
        compare(disabled.background.border.color, theme.disabledBorder)
        compare(disabled.contentItem.color, theme.disabledText)
        compare(findChild(disabled, "buttonIcon").item.color, theme.disabledText)
    }

    Component {
        id: overlayComponent
        Item {
            id: host
            width: 954
            height: 1696
            property alias dialog: overlay
            property bool docked: false
            AppDialog {
                id: overlay
                anchors.fill: parent
                visible: false
                title: "Game actions"
                backdrop: host.docked ? "none" : "scrim"
                verticalAlignment: host.docked ? Qt.AlignBottom : Qt.AlignVCenter
                AppButton { width: parent.width; text: "Offer draw" }
                AppButton { width: parent.width; text: "Close" }
            }
        }
    }

    function test_largeOverlayFlashesOnceOnOpenAndOnClose() {
        var host = createTemporaryObject(overlayComponent, testCase)
        var dialog = host.dialog
        compare(dialog.overlayRefreshCount, 0)
        compare(flashesIn(host).length, 0)

        dialog.visible = true
        verify(dialog.flashesOnToggle)
        compare(dialog.overlayCoverage, 1)
        compare(dialog.overlayRefreshCount, 1)
        var flashes = flashesIn(host)
        compare(flashes.length, 1)
        var flash = flashes[0]
        compare(flash.displayMethod, EinkRefreshArea.Content)
        compare(Qt.rect(flash.x, flash.y, flash.width, flash.height), Qt.rect(0, 0, host.width, host.height))
        // Above the dialog, so it outranks the controls' own UI areas.
        verify(flash.z > dialog.z)
        // One-shot: it goes away by itself, leaving the controls' own areas.
        tryVerify(function() { return flashesIn(host).length === 0 }, 2000, "flash area removed")

        // Re-laying out an open dialog is not another flash, whichever way
        // it changes (a turn of the screen changes both).
        host.height = 1600
        compare(dialog.overlayRefreshCount, 1)
        host.width = 900
        compare(dialog.overlayRefreshCount, 1)
        verify(dialog.overlayState.shown)

        dialog.visible = false
        compare(dialog.overlayRefreshCount, 2)
        compare(flashesIn(host).length, 1)
        tryVerify(function() { return flashesIn(host).length === 0 }, 2000)
    }

    // Nothing to flash makes no area: no host, no region, or one with no
    // width or no height. The smallest region still gets one.
    function test_aFlashNeedsAHostAndAnArea() {
        var host = createTemporaryObject(overlayComponent, testCase)
        compare(EinkFlash.flash(null, Qt.rect(0, 0, 10, 10), 50), null)
        compare(EinkFlash.flash(host, null, 50), null)
        compare(EinkFlash.flash(host, Qt.rect(0, 0, 0, 10), 50), null)
        compare(EinkFlash.flash(host, Qt.rect(0, 0, 10, 0), 50), null)
        compare(flashesIn(host).length, 0)
        var area = EinkFlash.flash(host, Qt.rect(5, 6, 1, 1), 50)
        verify(area !== null)
        compare(Qt.rect(area.x, area.y, area.width, area.height), Qt.rect(5, 6, 1, 1))
        compare(flashesIn(host).length, 1)
        tryVerify(function() { return flashesIn(host).length === 0 }, 2000, "flash area removed")
    }

    function test_smallDockedCardKeepsControlRefreshes() {
        var host = createTemporaryObject(overlayComponent, testCase, {docked: true})
        var dialog = host.dialog
        dialog.visible = true
        verify(dialog.overlayCoverage > 0)
        verify(dialog.overlayCoverage < 1 / 3)
        verify(!dialog.flashesOnToggle)
        dialog.visible = false
        compare(dialog.overlayRefreshCount, 0)
        compare(flashesIn(host).length, 0)
    }

    Component {
        id: rowPagedDialogComponent
        Item {
            width: 954
            height: 900
            property alias dialog: rowDialog
            AppDialog {
                id: rowDialog
                anchors.fill: parent
                visible: false
                title: "Moves"
                pageByRow: true
                Repeater {
                    model: 40
                    Rectangle {
                        required property int index
                        // Every fifth row a heading, kept with the row after it.
                        readonly property bool keepWithNext: index % 5 === 0
                        objectName: "pagedRow-" + index
                        width: parent.width
                        height: keepWithNext ? 48 : 90 + (index % 3) * 30
                        color: "transparent"
                    }
                }
            }
        }
    }

    // A dialog that pages by row (Moves, a line's variations) starts every
    // page on a row, the last page too, keeps each row whole on its page,
    // and never leaves a heading last on one.
    function test_aRowPagedDialogBreaksOnlyBetweenRows() {
        var host = createTemporaryObject(rowPagedDialogComponent, testCase)
        host.dialog.visible = true
        var pager = findChild(host.dialog, "dialogPager")
        tryVerify(function() { return pager.pageCount > 2 })
        var rows = []
        for (var i = 0; i < 40; i++) rows.push(findChild(host.dialog, "pagedRow-" + i))
        var stops = pager.effectivePageStops
        var headingsBeforeABreak = 0
        for (var p = 0; p < stops.length; p++) {
            var startsOnRow = rows.some(function(row) { return Math.abs(row.y - stops[p]) < 0.5 })
            verify(startsOnRow, "page " + (p + 1) + " starts on a row")
            var end = stops[p] + pager.pageHeight
            var next = p + 1 < stops.length ? stops[p + 1] : Infinity
            for (var r = 0; r < rows.length; r++) {
                var row = rows[r]
                if (row.y < stops[p] - 0.5 || row.y >= next - 0.5) continue
                verify(row.y + row.height <= end + 0.5, "row " + r + " is whole on page " + (p + 1))
                if (row.keepWithNext && r + 1 < rows.length) {
                    verify(rows[r + 1].y < next - 0.5, "heading " + r + " ends page " + (p + 1))
                    // A heading whose row is the last that fits: the case
                    // the rule is for.
                    if (rows[r + 1].y + rows[r + 1].height > end - 150) headingsBeforeABreak++
                }
            }
        }
        verify(headingsBeforeABreak > 0, "a heading sat near a page's end")
    }

    Component {
        id: loadedOverlayComponent
        Item {
            width: 954
            height: 1696
            property alias loader: overlayLoader
            Loader {
                id: overlayLoader
                anchors.fill: parent
                active: false
                sourceComponent: AppDialog {
                    anchors.fill: parent
                    title: "Moves"
                    AppButton { width: parent.width; text: "Close" }
                }
            }
        }
    }

    // Most overlays are Loader-created: closing destroys the dialog, and
    // its flash must outlive it.
    function test_loaderClosedOverlayStillFlashes() {
        var host = createTemporaryObject(loadedOverlayComponent, testCase)
        var loader = host.loader
        loader.active = true
        verify(loader.item)
        tryVerify(function() { return loader.item.overlayRefreshCount === 1 })
        compare(flashesIn(loader).length, 1)
        tryVerify(function() { return flashesIn(loader).length === 0 }, 2000)

        loader.active = false
        var flashes = flashesIn(loader)
        compare(flashes.length, 1)
        compare(flashes[0].displayMethod, EinkRefreshArea.Content)
        compare(flashes[0].width, host.width)
        compare(flashes[0].height, host.height)
        // The dialog is gone; its flash still removes itself.
        tryVerify(function() { return flashesIn(loader).length === 0 }, 2000)
    }

    Component {
        id: pagedComponent
        Item {
            width: 954
            height: 900
            property alias pager: pagedList
            EinkPagedFlickable {
                id: pagedList
                anchors.fill: parent
                contentHeight: rows.height
                Column {
                    id: rows
                    width: parent.width
                    Repeater {
                        model: 30
                        ListRow { required property int index; title: "Row " + index }
                    }
                }
            }
        }
    }

    // Page turns stay one Content refresh: the viewport's own area, not a
    // flash per turn.
    function test_pageTurnsUseTheViewportContentArea() {
        var host = createTemporaryObject(pagedComponent, testCase)
        var pager = host.pager
        tryVerify(function() { return pager.pageCount > 1 })
        var viewport = findChild(pager, "pagedViewport")
        var area = refreshAreaIn(viewport.parent.parent)
        verify(area)
        compare(area.displayMethod, EinkRefreshArea.Content)
        compare(area.height, viewport.parent.parent.height)
        pager.pageDown()
        compare(pager.currentPage, 2)
        compare(area.displayMethod, EinkRefreshArea.Content)
        compare(flashesIn(host).length, 0)
        compare(flashesIn(pager).length, 0)
    }

    // Drags a mouse from one point of the window to another in ten steps.
    function swipe(x0, y0, x1, y1) {
        mousePress(testCase, x0, y0)
        for (var i = 1; i <= 10; i++)
            mouseMove(testCase, x0 + (x1 - x0) * i / 10, y0 + (y1 - y0) * i / 10)
        mouseRelease(testCase, x1, y1)
    }

    // A swipe is one more page action: the same single page jump under the
    // viewport's Content area, never a flash, and nothing while the finger
    // moves.
    function test_swipePageTurnsUseTheViewportContentArea() {
        var host = createTemporaryObject(pagedComponent, testCase)
        var pager = host.pager
        tryVerify(function() { return pager.pageCount > 1 })
        var viewport = findChild(pager, "pagedViewport")
        var area = refreshAreaIn(viewport.parent.parent)
        compare(area.displayMethod, EinkRefreshArea.Content)
        mousePress(testCase, 700, 400)
        for (var i = 1; i <= 10; i++) {
            mouseMove(testCase, 700 - 40 * i, 400)
            compare(pager.contentY, 0)
            compare(area.displayMethod, EinkRefreshArea.Content)
        }
        mouseRelease(testCase, 300, 400)
        compare(pager.currentPage, 2)
        compare(pager.contentY, pager.effectivePageStops[1])
        compare(area.displayMethod, EinkRefreshArea.Content)
        compare(flashesIn(host).length, 0)
        compare(flashesIn(pager).length, 0)
        swipe(300, 400, 700, 400)
        compare(pager.currentPage, 1)
        compare(area.displayMethod, EinkRefreshArea.Content)
        compare(flashesIn(host).length, 0)
    }

    Component {
        id: dialogOverPagerComponent
        Item {
            id: dialogHost
            width: 954
            height: 1696
            property alias pager: underPager
            property alias pagedDialog: optionsDialog
            property alias shortDialog: confirmDialog
            property int optionClicks: 0
            property int rowClicks: 0
            EinkPagedFlickable {
                id: underPager
                anchors.fill: parent
                contentHeight: underRows.height
                Column {
                    id: underRows
                    width: parent.width
                    Repeater {
                        model: 40
                        ListRow {
                            required property int index
                            title: "Row " + index
                            onClicked: dialogHost.rowClicks++
                        }
                    }
                }
            }
            AppDialog {
                id: optionsDialog
                anchors.fill: parent
                visible: false
                title: "Options"
                Repeater {
                    model: 30
                    AppButton {
                        required property int index
                        objectName: "option-" + index
                        width: parent.width
                        text: "Option " + index
                        onClicked: dialogHost.optionClicks++
                    }
                }
            }
            AppDialog {
                id: confirmDialog
                anchors.fill: parent
                visible: false
                dismissOnBackground: false
                title: "Resign?"
                AppButton { width: parent.width; text: "Resign" }
                AppButton { width: parent.width; text: "Close" }
            }
        }
    }

    // A dialog's own long list pages by swipe like any other, while the
    // pager under the dialog keeps its page: the dialog took the press.
    function test_swipesTurnTheDialogPageNotThePageBelow() {
        var host = createTemporaryObject(dialogOverPagerComponent, testCase)
        var under = host.pager
        tryVerify(function() { return under.pageCount > 1 })
        host.pagedDialog.visible = true
        var dialogPager = findChild(host.pagedDialog, "dialogPager")
        tryVerify(function() { return dialogPager.pageCount > 1 })
        var origin = dialogPager.mapToItem(testCase, 0, 0)
        var y = origin.y + 200
        swipe(700, y, 300, y)
        compare(dialogPager.currentPage, 2)
        compare(under.currentPage, 1)
        compare(host.optionClicks, 0)
        compare(host.rowClicks, 0)
        swipe(300, y, 700, y)
        compare(dialogPager.currentPage, 1)
        compare(under.currentPage, 1)
        // A tap on an option is still that option's.
        mouseClick(findChild(host.pagedDialog, "option-1"))
        compare(host.optionClicks, 1)
        compare(dialogPager.currentPage, 1)
        compare(under.currentPage, 1)
        // Closed on a later page, it opens again on its first.
        swipe(700, y, 300, y)
        compare(dialogPager.currentPage, 2)
        host.pagedDialog.visible = false
        host.pagedDialog.visible = true
        compare(dialogPager.currentPage, 1)
        compare(dialogPager.contentY, 0)
    }

    function test_swipesOnADialogLeaveThePagerBelow_data() {
        return [
            {tag: "on the scrim", y: 300},
            {tag: "on the card", y: -1}
        ]
    }

    function test_swipesOnADialogLeaveThePagerBelow(data) {
        var host = createTemporaryObject(dialogOverPagerComponent, testCase)
        var under = host.pager
        tryVerify(function() { return under.pageCount > 1 })
        host.shortDialog.visible = true
        var panel = findChild(host.shortDialog, "dialogPanel")
        verify(panel.mapToItem(testCase, 0, 0).y > 400)
        var y = data.y >= 0 ? data.y : panel.mapToItem(testCase, 0, panel.height / 2).y
        swipe(700, y, 300, y)
        compare(under.currentPage, 1)
        compare(host.rowClicks, 0)
        // With the dialog closed the same swipe turns the page.
        host.shortDialog.visible = false
        swipe(700, y, 300, y)
        compare(under.currentPage, 2)
        compare(host.rowClicks, 0)
    }

    // A card placed by x rather than anchors keeps its flash area where it
    // is: moved while open, it closes with a flash over where it now stands,
    // not where it opened (round 252).
    Component {
        id: placedOverlayComponent
        Item {
            id: placedHost
            width: 954
            height: 1696
            property alias dialog: placed
            property real cardX: 0
            AppDialog {
                id: placed
                x: placedHost.cardX
                width: 954
                height: 1696
                visible: false
                title: "Game actions"
                AppButton { width: parent.width; text: "Offer draw" }
            }
        }
    }

    function test_aCardMovedWhileOpenFlashesWhereItStands() {
        var host = createTemporaryObject(placedOverlayComponent, testCase)
        var dialog = host.dialog
        dialog.visible = true
        verify(dialog.flashesOnToggle)
        compare(dialog.overlayState.rect.x, 0)
        tryVerify(function() { return flashesIn(host).length === 0 }, 2000)
        host.cardX = 120
        compare(dialog.overlayState.rect.x, 120)
        dialog.visible = false
        var flashes = flashesIn(host)
        compare(flashes.length, 1)
        compare(flashes[0].x, 120)
        tryVerify(function() { return flashesIn(host).length === 0 }, 2000)
    }
}

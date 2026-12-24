import QtQuick 2.5
import QtTest 1.2
import "../ui"

TestCase {
    id: testCase
    name: "DesignSystem"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Theme { id: theme }

    Component {
        id: dialogComponent
        Item {
            id: host
            width: 954
            height: 1696
            property int dismissals: 0
            property alias dialog: dialog
            AppDialog {
                id: dialog
                anchors.fill: parent
                title: "Unsaved variations"
                onDismissed: host.dismissals++
                Repeater {
                    model: 20
                    MenuRow { required property int index; title: "Row " + index }
                }
                footer: AppButton { objectName: "dialogClose"; text: "Close" }
            }
        }
    }

    Component {
        id: buttonsComponent
        Column {
            width: 600
            AppButton { objectName: "secondary"; text: "Secondary" }
            AppButton { objectName: "quiet"; text: "Quiet"; quiet: true }
            AppButton { objectName: "disabled"; text: "Disabled"; enabled: false }
            AppButton { objectName: "disabledPrimary"; text: "Primary"; highlighted: true; enabled: false }
        }
    }

    Component {
        id: segmentsComponent
        SegmentedControl {
            width: 600
            options: [{id: "a", label: "A"}, {id: "b", label: "B"}, {id: "c", label: "C"}, {id: "d", label: "D"}]
            value: "b"
        }
    }

    Component {
        id: cardsComponent
        Column {
            width: 600
            SectionCard {
                objectName: "compactCard"
                compact: true
                title: "Compact"
                Text { objectName: "compactContent"; text: "Body" }
            }
            SectionCard {
                objectName: "regularCard"
                title: "Regular"
                Text { objectName: "regularContent"; text: "Body" }
            }
            SectionCard {
                objectName: "plainSection"
                framed: false
                title: "Plain"
                Text { objectName: "plainContent"; text: "Body" }
            }
        }
    }

    Component {
        id: headerComponent
        Column {
            width: 862
            AppPageHeader { objectName: "shortHeader"; title: "Settings" }
            AppPageHeader {
                objectName: "longHeader"
                title: "Personal access token sign-in"
                pieceSource: "../assets/pieces/cburnett/wK.png"
            }
        }
    }

    function test_dialogScrimDismissesOnlyOutsideThePanel() {
        var host = createTemporaryObject(dialogComponent, testCase)
        var scrim = findChild(host.dialog, "dialogScrim")
        var panel = findChild(host.dialog, "dialogPanel")
        verify(scrim && panel)
        compare(scrim.width, host.width)
        compare(scrim.height, host.height)
        compare(scrim.color, theme.dialogScrim)
        mouseClick(panel, panel.width / 2, panel.height / 2)
        compare(host.dismissals, 0)
        mouseClick(host, 10, 10)
        compare(host.dismissals, 1)
        host.dialog.dismissOnBackground = false
        mouseClick(host, 10, 10)
        compare(host.dismissals, 1)
    }

    function test_dialogTitleAndFooterStayWhileContentPages() {
        var host = createTemporaryObject(dialogComponent, testCase)
        var pager = findChild(host.dialog, "dialogPager")
        var title = findChild(host.dialog, "dialogTitle")
        var close = findChild(host.dialog, "dialogClose")
        tryVerify(function() { return pager.pageCount > 1 })
        var titleY = title.mapToItem(host, 0, 0).y
        var closeY = close.mapToItem(host, 0, 0).y
        // The title sits above the paged area, not inside it.
        verify(titleY + title.height <= pager.mapToItem(host, 0, 0).y)
        pager.pageDown()
        compare(pager.currentPage, 2)
        verify(title.visible)
        compare(title.mapToItem(host, 0, 0).y, titleY)
        compare(close.mapToItem(host, 0, 0).y, closeY)
        // Every page, the last included, starts on a whole row.
        verify(pager.pageBoundaries.indexOf(false) < 0)
        compare(pager.maximumContentY, pager.lastPageOrigin)
    }

    Component {
        id: dockedComponent
        Item {
            width: 954
            height: 1500
            property alias dialog: docked
            AppDialog {
                id: docked
                anchors.fill: parent
                title: "Confirm e2–e4"
                subtitle: "Rated Rapid 10+5"
                AppButton { width: parent.width; text: "Play move" }
            }
        }
    }

    function test_dialogDocksAndCoversOnRequest() {
        var host = createTemporaryObject(dockedComponent, testCase)
        var dialog = host.dialog
        var panel = findChild(dialog, "dialogPanel")
        var scrim = findChild(dialog, "dialogScrim")
        var subtitle = findChild(dialog, "dialogSubtitle")
        // Defaults: centered card on the scrim.
        fuzzyCompare(panel.y + panel.height / 2, dialog.height / 2, 0.5)
        compare(scrim.color, theme.dialogScrim)
        verify(subtitle.visible)
        compare(subtitle.text, "Rated Rapid 10+5")
        var title = findChild(dialog, "dialogTitle")
        // The header Column positions on polish.
        tryVerify(function() { return subtitle.y >= title.y + title.height })

        // Dock right below a 900 px board that stays in view.
        dialog.placementTopMargin = 900
        dialog.verticalAlignment = Qt.AlignTop
        dialog.backdrop = "none"
        compare(panel.y, 900 + theme.pageTopMargin)
        compare(scrim.color, Qt.rgba(0, 0, 0, 0))
        compare(scrim.height, dialog.height)
        dialog.verticalAlignment = Qt.AlignBottom
        compare(panel.y + panel.height, dialog.height - theme.pageBottomMargin)
        dialog.placementBottomMargin = 100
        compare(panel.y + panel.height, dialog.height - 100 - theme.pageBottomMargin)

        // A full page cover replaces the screen behind the card.
        dialog.backdrop = "page"
        compare(scrim.color, theme.background)
        compare(scrim.width, dialog.width)
    }

    Component {
        id: fittedComponent
        Item {
            width: 954
            height: 400
            property alias dialog: fitted
            AppDialog {
                id: fitted
                anchors.fill: parent
                title: "Game over"
                verticalAlignment: Qt.AlignBottom
                Text { width: parent.width; text: "Game ended"; font.pixelSize: 44; font.bold: true }
                Text { width: parent.width; text: "Final position unavailable"; font.pixelSize: 30 }
                AppButton { width: parent.width; text: "Review game" }
                AppButton { width: parent.width; text: "View last position" }
            }
        }
    }

    // A docked owner grows its area to fitHeight so short prompts never page
    // their own action buttons onto a hidden page.
    function test_fitHeightShowsEveryRowOnOnePage() {
        var host = createTemporaryObject(fittedComponent, testCase)
        var pager = findChild(host.dialog, "dialogPager")
        tryVerify(function() { return pager.pageCount > 1 })
        host.height = Math.ceil(host.dialog.fitHeight)
        tryCompare(pager, "pageCount", 1)
        host.height = Math.ceil(host.dialog.fitHeight) - 60
        tryVerify(function() { return pager.pageCount > 1 })
    }

    function test_buttonVariantsUseOutlineWeightNotFills() {
        var column = createTemporaryObject(buttonsComponent, testCase)
        var secondary = findChild(column, "secondary")
        var quiet = findChild(column, "quiet")
        var disabled = findChild(column, "disabled")
        var disabledPrimary = findChild(column, "disabledPrimary")
        compare(secondary.background.border.width, theme.controlBorderWidth)
        compare(quiet.background.border.width, 0)
        compare(quiet.background.color, Qt.rgba(0, 0, 0, 0))
        verify(quiet.height >= theme.touchTarget)
        for (var button of [disabled, disabledPrimary]) {
            compare(button.background.color, Qt.rgba(0, 0, 0, 0))
            compare(button.background.border.color, theme.disabledBorder)
            compare(button.contentItem.color, theme.disabledText)
        }
    }

    function test_segmentDividersSkipTheSelectedTab() {
        var control = createTemporaryObject(segmentsComponent, testCase)
        var visible = []
        function collect(item) {
            if (item.objectName === "segmentDivider" && item.visible) visible.push(item.mapToItem(control, 0, 0).x)
            for (var i = 0; i < item.children.length; i++) collect(item.children[i])
        }
        tryVerify(function() { visible = []; collect(control); return visible.length === 1 })
        // Options A|B*|C|D: only the divider between C and D remains.
        fuzzyCompare(visible[0], control.width * 3 / 4, 1)
        compare(control.selectedIndex, 1)
        function shownAt() {
            visible = []
            collect(control)
            return visible.map(function(x) { return Math.round(x * 4 / control.width) }).sort()
        }
        // The first option and the last chosen, and none.
        var cases = [{value: "a", index: 0, quarters: [2, 3]}, {value: "d", index: 3, quarters: [1, 2]},
                     {value: "", index: -1, quarters: [1, 2, 3]}]
        for (var i = 0; i < cases.length; i++) {
            control.value = cases[i].value
            compare(control.selectedIndex, cases[i].index, cases[i].value)
            compare(shownAt(), cases[i].quarters, cases[i].value)
        }
    }

    // The card's side rail is gone: content sits at one equal inset on both
    // sides, still clear of the rounded frame, and an unframed section
    // drops the frame and tint so framed rows are never framed twice.
    function test_cardContentHasEqualInsetsAndUnframedSectionsHaveNoFrame() {
        var column = createTemporaryObject(cardsComponent, testCase)
        var insets = {compact: theme.cardPaddingCompact, regular: theme.spacingSmall}
        for (var name of ["compact", "regular"]) {
            var card = findChild(column, name + "Card")
            var content = findChild(column, name + "Content")
            var left = content.mapToItem(card, 0, 0).x
            compare(left, insets[name])
            compare(card.width - (left + content.parent.width), insets[name])
            verify(left >= theme.spacingSmall * 0.6)
            compare(card.border.width, 1)
            compare(card.color, theme.cardBackground)
            compare(findChild(card, "sectionCardTitle").font.pixelSize, theme.fontSmall)
        }
        var section = findChild(column, "plainSection")
        var plain = findChild(column, "plainContent")
        compare(plain.mapToItem(section, 0, 0).x, 0)
        compare(section.border.width, 0)
        compare(section.color, Qt.rgba(0, 0, 0, 0))
        verify(findChild(section, "sectionCardTitle").visible)
    }

    function test_longHeaderTitleStepsDownBeforeWrapping() {
        var column = createTemporaryObject(headerComponent, testCase)
        compare(findChild(column, "shortHeader").titlePixelSize, theme.fontHeading)
        var longHeader = findChild(column, "longHeader")
        compare(longHeader.titlePixelSize, theme.fontTitle)
        compare(findChild(longHeader, "pageHeaderTitle").font.pixelSize, theme.fontTitle)
    }

    function test_topBarNamesTheAccountUnlessOffline() {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        var app = createTemporaryObject(component, testCase)
        var endpoint = findChild(app, "testAppLoadEndpoint")
        function latestHomeRequest() {
            var requests = endpoint.sentMessages.filter(function(message) {
                return message.type === "RequestHome"
            })
            return requests[requests.length - 1].request_id
        }
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
        var account = findChild(app, "topBarAccount")
        var label = findChild(app, "connectivityLabel")
        var dot = findChild(app, "topBarStatusDot")
        var title = findChild(app, "topBarTitle")
        // While connecting, a hollow ring beside the account says so.
        verify(account.visible)
        compare(account.text, "beezy93")
        verify(!label.visible)
        endpoint.reply({type: "HomeState", request_id: latestHomeRequest(), wifi_connected: true,
                        ongoing_games: []})
        // Online is a filled dot; the bar spells nothing out.
        verify(account.visible && !label.visible)
        verify(waitForRendering(account))
        verify(title.x + title.width <= dot.x)
        verify(dot.x + dot.width <= account.x)
        // An offline warning takes the title's place, and the account's.
        app.navigateTo("HomeScreen.qml")
        endpoint.reply({type: "HomeLoadFailed", request_id: latestHomeRequest(), wifi_connected: false,
                        message: "Wi-Fi is disconnected"})
        compare(label.text, "Offline — Wi-Fi disconnected")
        verify(label.visible && !account.visible && !title.visible)
        verify(!label.truncated)
    }

    // A header lays its title out on a hidden copy to choose the size
    // (round 232). Only the shown title is drawn, and a title too wide for
    // one line at fontHeading steps down to fontTitle rather than wrap at
    // fontHeading. Titles a character apart cross that step beside the piece
    // plate and on a bare header.
    function test_aHeaderTitleIsDrawnOnceAndWrapsOnlyAtTitleSize() {
        var column = createTemporaryObject(headerComponent, testCase)
        var full = "Sign in with a personal access token"
        var drawn = function(item, text) {
            if (!item.visible) return 0
            var count = item.text === text ? 1 : 0
            for (var i = 0; i < item.children.length; ++i) count += drawn(item.children[i], text)
            return count
        }
        for (var name of ["shortHeader", "longHeader"]) {
            var header = findChild(column, name)
            var shown = findChild(header, "pageHeaderTitle")
            var steps = 0
            var previous = theme.fontHeading
            for (var n = 1; n <= full.length; ++n) {
                header.title = full.slice(0, n)
                var label = name + " \"" + header.title + "\""
                compare(drawn(header, header.title), 1, label)
                verify(shown.font.pixelSize === theme.fontTitle || shown.lineCount === 1,
                       label + " wrapped at " + shown.font.pixelSize + " px")
                if (previous !== shown.font.pixelSize) steps++
                previous = shown.font.pixelSize
            }
            compare(steps, 1, name)
        }
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"

// Design-system gallery for scripts/ui-screenshots.sh: every shared control
// variant, the pager, and dialogs (short and paged, over a busy board-like
// backdrop) at the Paper Pro Move's 954x1696 canvas, light and dark.
TestCase {
    id: testCase
    name: "CaptureDesign"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property string outDir: "ui-screenshots"
    property var page

    function shot(name) {
        wait(60)
        var image = grabImage(page)
        image.save(outDir + "/design-" + name + ".png")
    }

    function open(component, dark) {
        page = createTemporaryObject(component, testCase, {darkMode: dark})
        verify(page)
        verify(waitForRendering(page))
        return page
    }

    Component {
        id: controlsPage
        Rectangle {
            id: gallery
            property bool darkMode: false
            width: 954
            height: 1696
            color: theme.background
            Theme { id: theme; darkMode: gallery.darkMode }

            Column {
                x: theme.pageSideMargin
                y: theme.pageTopMargin
                width: parent.width - theme.pageSideMargin * 2
                spacing: theme.spacingSmall

                AppPageHeader {
                    darkMode: gallery.darkMode
                    eyebrow: "Design system"
                    title: "Shared components"
                    detail: "Buttons, choices, rows, and fields"
                    pieceSource: "../assets/pieces/cburnett/wN.png"
                }

                SectionCard {
                    darkMode: gallery.darkMode
                    compact: true
                    title: "Buttons"

                    AppButton { width: parent.width; text: "Primary · Find an opponent"; highlighted: true }
                    Row {
                        width: parent.width
                        spacing: theme.spacingXs
                        AppButton { width: (parent.width - parent.spacing) / 2; text: "Secondary" }
                        AppButton { width: (parent.width - parent.spacing) / 2; text: "Critical"; critical: true }
                    }
                    Row {
                        width: parent.width
                        spacing: theme.spacingXs
                        AppButton { width: (parent.width - parent.spacing) / 2; text: "Disabled"; enabled: false }
                        AppButton { width: (parent.width - parent.spacing) / 2; text: "Disabled primary"; highlighted: true; enabled: false }
                    }
                    Row {
                        width: parent.width
                        spacing: theme.spacingXs
                        AppButton { width: (parent.width - parent.spacing * 2) / 3; compact: true; text: "Compact" }
                        AppButton { width: (parent.width - parent.spacing * 2) / 3; compact: true; quiet: true; text: "Quiet ›" }
                        AppButton { width: (parent.width - parent.spacing * 2) / 3; compact: true; quiet: true; enabled: false; text: "Quiet off" }
                    }
                }

                SectionCard {
                    darkMode: gallery.darkMode
                    compact: true
                    title: "Choices and fields"

                    SegmentedControl {
                        darkMode: gallery.darkMode
                        options: [{id: "w", label: "White"}, {id: "b", label: "Black"}, {id: "r", label: "Random"}]
                        value: "r"
                    }
                    SegmentedControl {
                        darkMode: gallery.darkMode
                        options: [{id: "1", label: "Brown"}, {id: "2", label: "Blue"}, {id: "3", label: "Green"}, {id: "4", label: "Mono"}]
                        value: "2"
                    }
                    Row {
                        width: parent.width
                        spacing: theme.spacingXs
                        AppTextField { width: (parent.width - parent.spacing) / 2; placeholderText: "Username" }
                        AppTextField { id: focusedField; width: (parent.width - parent.spacing) / 2; text: "10" }
                    }
                }

                MenuRow {
                    darkMode: gallery.darkMode
                    title: "Filters"
                    subtitle: "All games · All speeds · Both sides"
                    marker: "Change"
                }
                MenuRow {
                    darkMode: gallery.darkMode
                    title: "vs MagnusFan"
                    subtitle: "Highlighted row"
                    highlighted: true
                }
            }
            Component.onCompleted: focusedField.forceActiveFocus()
        }
    }

    Component {
        id: pagerPage
        Rectangle {
            id: pagerRoot
            property bool darkMode: false
            property alias pager: sectionsPager
            property string footerText: ""
            width: 954
            height: 1696
            color: theme.background
            Theme { id: theme; darkMode: pagerRoot.darkMode }

            EinkPagedFlickable {
                id: sectionsPager
                objectName: "galleryPager"
                anchors.fill: parent
                anchors.margins: theme.pageSideMargin
                anchors.topMargin: theme.topBarHeight + theme.pageTopMargin
                contentHeight: sections.height
                footerActionText: pagerRoot.footerText

                Column {
                    id: sections
                    width: parent.width
                    spacing: theme.spacingSmall

                    AppPageHeader {
                        darkMode: pagerRoot.darkMode
                        eyebrow: "Pager"
                        title: "Content boundaries"
                        detail: "Pages end between cards, never inside one"
                    }

                    Repeater {
                        model: [3, 5, 4, 6, 2, 5]
                        SectionCard {
                            required property int modelData
                            required property int index
                            darkMode: pagerRoot.darkMode
                            compact: true
                            title: "Section " + (index + 1)
                            Repeater {
                                model: modelData
                                Text {
                                    required property int index
                                    width: parent.width
                                    text: "Row " + (index + 1) + " of a card that must stay whole"
                                    font.pixelSize: theme.fontBody
                                    color: theme.text
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: dialogPage
        Rectangle {
            id: dialogRoot
            property bool darkMode: false
            property bool longContent: true
            property bool docked: false
            property alias dialog: galleryDialog
            width: 954
            height: 1696
            color: theme.background
            Theme { id: theme; darkMode: dialogRoot.darkMode }

            // Busy backdrop: a board-like checker the scrim must hide.
            Grid {
                y: theme.topBarHeight + theme.pageTopMargin
                x: theme.pageSideMargin
                columns: 8
                Repeater {
                    model: 64
                    Rectangle {
                        required property int index
                        width: 108; height: 108
                        color: (index + Math.floor(index / 8)) % 2 ? theme.boardDarkSquare : theme.boardLightSquare
                    }
                }
            }

            AppDialog {
                id: galleryDialog
                anchors.fill: parent
                darkMode: dialogRoot.darkMode
                title: dialogRoot.docked ? "Confirm e2–e4"
                    : dialogRoot.longContent ? "Unsaved variations" : "Game actions"
                subtitle: dialogRoot.longContent ? "" : "Rated Rapid 10+5"
                pageByRow: dialogRoot.longContent
                // Docked below the board, which stays in view.
                backdrop: dialogRoot.docked ? "none" : "scrim"
                verticalAlignment: dialogRoot.docked ? Qt.AlignTop : Qt.AlignVCenter
                placementTopMargin: dialogRoot.docked ? theme.topBarHeight + theme.pageTopMargin + 108 * 8 : 0

                AppButton { width: parent.width; visible: !dialogRoot.longContent; text: dialogRoot.docked ? "Play move" : "Accept draw"; highlighted: true }
                AppButton { width: parent.width; visible: !dialogRoot.longContent && !dialogRoot.docked; text: "Offer takeback" }
                AppButton { width: parent.width; visible: !dialogRoot.longContent && !dialogRoot.docked; text: "Flip board" }
                AppButton { width: parent.width; visible: !dialogRoot.longContent && !dialogRoot.docked; text: "Resign"; critical: true }
                AppButton { width: parent.width; visible: !dialogRoot.longContent; text: dialogRoot.docked ? "Cancel" : "Close" }

                Repeater {
                    model: dialogRoot.longContent ? 14 : 0
                    MenuRow {
                        required property int index
                        darkMode: dialogRoot.darkMode
                        title: "vs Opponent " + (index + 1)
                        subtitle: "Game " + (1000 + index)
                    }
                }

                footer: dialogRoot.longContent ? closeFooter : null
                Component { id: closeFooter; AppButton { text: "Close" } }
            }
        }
    }

    function test_01_controls() {
        open(controlsPage, false)
        shot("01-controls")
        open(controlsPage, true)
        shot("02-controls-dark")
    }

    function test_02_pager() {
        var root = open(pagerPage, false)
        verify(root.pager.pageCount > 1)
        shot("03-pager-page1")
        root.pager.pageDown()
        shot("04-pager-page2")
        root = open(pagerPage, true)
        root.pager.pageDown()
        shot("05-pager-page2-dark")
        // Proposed footer: the screen's Back action shares the pager row.
        page = createTemporaryObject(pagerPage, testCase, {darkMode: false, footerText: "Back to Home"})
        verify(waitForRendering(page))
        shot("11-footer-action")
        page = createTemporaryObject(pagerPage, testCase, {darkMode: true, footerText: "Back to Home"})
        verify(waitForRendering(page))
        page.pager.pageDown()
        shot("12-footer-action-dark")
    }

    function test_03_dialogs() {
        var root = open(dialogPage, false)
        shot("06-dialog-long")
        var pager = findChild(root.dialog, "dialogPager")
        verify(pager.pageCount > 1)
        pager.pageDown()
        shot("07-dialog-long-page2")
        root = open(dialogPage, true)
        shot("08-dialog-long-dark")
        root = createTemporaryObject(dialogPage, testCase, {darkMode: false, longContent: false})
        page = root
        shot("09-dialog-short")
        root = createTemporaryObject(dialogPage, testCase, {darkMode: true, longContent: false})
        page = root
        shot("10-dialog-short-dark")
        root = createTemporaryObject(dialogPage, testCase, {darkMode: false, longContent: false, docked: true})
        page = root
        shot("13-dialog-docked")
    }
}

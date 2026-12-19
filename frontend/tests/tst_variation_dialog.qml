import QtQuick 2.5
import QtTest 1.2
import "../ui"

// The variations dialog pages by row (AppDialog.pageByRow): its "Elsewhere
// in the game" heading pages with the first line it heads, never ending a
// page alone, whatever the count of lines above it.
TestCase {
    name: "VariationDialog"
    when: windowShown
    visible: true
    width: 954
    height: 1600

    VariationDialog {
        id: dialog
        anchors.fill: parent
        visible: true
    }

    function cleanup() {
        dialog.deleteLabel = ""
        dialog.deleteCount = 0
        dialog.storageError = ""
        dialog.showRetryLoad = false
        dialog.lines = []
        dialog.otherLines = []
        dialog.currentNode = null
        dialog.loadingSaved = false
    }

    Component {
        id: freshDialogComponent
        VariationDialog { anchors.fill: parent; visible: true }
    }

    // Nothing set: the game position alone, current, and no notices.
    function test_aNewDialogShowsOnlyTheStartRow() {
        var fresh = createTemporaryObject(freshDialogComponent, dialog.parent)
        var start = findChild(fresh, "variationStartRow")
        verify(start.visible && start.highlighted)
        for (var name of ["variationStorageError", "retryLoadingVariationsButton",
                          "retrySavingVariationsButton", "deleteVariationAction",
                          "otherVariationsHeading"])
            verify(!findChild(fresh, name).visible, name)
        compare(findChild(fresh, "deleteVariationAction").confirmText, "Delete 0 moves")
        // Shown, Retry loading is ready for a tap.
        fresh.showRetryLoad = true
        var retry = findChild(fresh, "retryLoadingVariationsButton")
        verify(retry.visible && retry.enabled)
        compare(retry.text, "Retry loading")
    }

    function test_rowsMarkTheCurrentLineAndActionsSayWhatTheyDo() {
        dialog.lines = [{nodeIndex: 4, label: "7. c3"}, {nodeIndex: 9, label: "7. d4"}]
        dialog.currentNode = 9
        wait(0)
        verify(!findChild(dialog, "variationStartRow").highlighted)
        verify(!findChild(dialog, "variationLine-4").highlighted)
        verify(findChild(dialog, "variationLine-9").highlighted)
        dialog.deleteLabel = "Delete from 7. d4"
        var action = findChild(dialog, "deleteVariationAction")
        verify(action.visible && action.critical)
        dialog.deleteCount = 1
        compare(action.confirmText, "Delete 1 move")
        dialog.deleteCount = 3
        compare(action.confirmText, "Delete 3 moves")
        dialog.showRetryLoad = true
        dialog.loadingSaved = true
        var retry = findChild(dialog, "retryLoadingVariationsButton")
        verify(retry.visible && !retry.enabled)
        compare(retry.text, "Loading…")
        dialog.storageError = "Saved variations could not be loaded."
        verify(findChild(dialog, "variationStorageError").visible)
        // One line elsewhere is enough for its heading.
        dialog.otherLines = [{ply: 30, nodeIndex: 99, label: "15… O-O"}]
        var heading = findChild(dialog, "otherVariationsHeading")
        verify(heading.visible && heading.font.bold)
    }

    // Paged by row, the last page starts on a row like the others rather
    // than ending flush with the last line.
    function test_everyPageStartsOnARow() {
        width = 954
        height = 1600
        // Twenty lines and two elsewhere: a count whose last page, aligned
        // to the content's end instead, would start inside a row.
        var lines = []
        for (var i = 0; i < 20; ++i)
            lines.push({nodeIndex: i, label: (i + 7) + ". c3 Nf6 " + (i + 8) + ". d4"})
        dialog.lines = lines
        dialog.otherLines = [{ply: 30, nodeIndex: 99, label: "15… O-O 16. Re1"},
                             {ply: 40, nodeIndex: 98, label: "20. h4"}]
        wait(30)
        var pager = findChild(dialog, "dialogPager")
        verify(pager.pageCount > 2)
        var rows = [findChild(dialog, "variationStartRow")]
        for (i = 0; i < 20; ++i) rows.push(findChild(dialog, "variationLine-" + i))
        rows.push(findChild(dialog, "otherVariationsHeading"))
        rows.push(findChild(dialog, "savedLine-30-99"))
        rows.push(findChild(dialog, "savedLine-40-98"))
        var stops = pager.effectivePageStops
        for (var p = 0; p < stops.length; ++p)
            verify(rows.some(function(row) { return Math.abs(row.y - stops[p]) < 0.5 }),
                   "page " + (p + 1) + " starts on a row")
    }

    function test_theHeadingPagesWithItsFirstLine_data() {
        return [
            {tag: "954x1600", width: 954, height: 1600},
            {tag: "1404x1776", width: 1404, height: 1776},
            {tag: "1620x2064", width: 1620, height: 2064},
            {tag: "954x1600 with delete and an error", width: 954, height: 1600, extras: true}
        ]
    }

    function test_theHeadingPagesWithItsFirstLine(data) {
        width = data.width
        height = data.height
        if (data.extras) {
            dialog.deleteLabel = "Delete from 7. c3"
            dialog.deleteCount = 3
            dialog.storageError = "Saved variations could not be loaded. New lines last until the app closes."
            dialog.showRetryLoad = true
        }
        var pager = findChild(dialog, "dialogPager")
        var heading = findChild(dialog, "otherVariationsHeading")
        var orphaned = []
        for (var count = 1; count <= 14; ++count) {
            var lines = []
            for (var i = 0; i < count; ++i)
                lines.push({nodeIndex: i, label: (i + 7) + ". c3 Nf6 " + (i + 8) + ". d4"})
            dialog.lines = lines
            dialog.otherLines = [{ply: 30, nodeIndex: 99, label: "15… O-O 16. Re1"},
                                 {ply: 40, nodeIndex: 98, label: "20. h4"}]
            wait(30)
            var first = findChild(dialog, "savedLine-30-99")
            if (pager.pageIndexFor(heading.y) !== pager.pageIndexFor(first.y)) orphaned.push(count + " lines")
            // What each page shows: the heading on one page only, with its line.
            var pagesShowingHeading = []
            for (var page = 0; page < pager.pageCount; ++page) {
                pager.moveTo(pager.effectivePageStops[page])
                wait(5)
                if (!pager.shows(heading.y, heading.height)) continue
                pagesShowingHeading.push(page + 1)
                if (!pager.shows(first.y, first.height))
                    orphaned.push(count + " lines: page " + (page + 1) + " shows the heading without its line")
            }
            if (pagesShowingHeading.length > 1)
                orphaned.push(count + " lines: heading on pages " + pagesShowingHeading.join(" and "))
            pager.moveTo(0)
        }
        compare(orphaned.join(", "), "")
    }

    // Arming Delete adds "Keep moves" below it. The card is pinned to the
    // top, so it grows downward: the title and Delete itself stay where they
    // were (the lines below Delete move down by the new row).
    function test_armingDeleteKeepsTheCardTop() {
        width = 954
        height = 1600
        dialog.lines = [{nodeIndex: 1, label: "7. c3 Nf6 8. d4"}]
        dialog.deleteLabel = "Delete from 7. c3"
        dialog.deleteCount = 3
        wait(30)
        var panel = findChild(dialog, "dialogPanel")
        var action = findChild(dialog, "deleteVariationAction")
        var title = findChild(dialog, "dialogTitle")
        var top = panel.y
        var titleTop = title.mapToItem(dialog, 0, 0).y
        var actionTop = action.mapToItem(dialog, 0, 0).y
        var panelHeight = panel.height
        findChild(action, "confirmActionPrimary").clicked()
        verify(action.armed)
        verify(findChild(action, "confirmActionCancel").visible)
        wait(30)
        verify(panel.height > panelHeight)
        compare(panel.y, top)
        compare(title.mapToItem(dialog, 0, 0).y, titleTop)
        compare(action.mapToItem(dialog, 0, 0).y, actionTop)
    }
}

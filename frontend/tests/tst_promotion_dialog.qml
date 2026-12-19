import QtQuick 2.5
import QtTest 1.2
import "../ui"

// The promotion picker on its own: its title, its tiles' sizes and look, and
// that only Cancel or a piece closes it. tst_board_prompts.qml covers it on
// the board.
TestCase {
    id: testCase
    name: "PromotionDialog"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Theme { id: theme }

    Component {
        id: dialogComponent
        PromotionDialog {
            anchors.fill: parent
            visible: true
            options: ["q", "r", "b", "n"]
            pieceCodeFor: function(piece) { return "w" + piece.toUpperCase() }
        }
    }

    SignalSpy { id: dismissedSpy; signalName: "dismissed" }
    SignalSpy { id: chosenSpy; signalName: "chosen" }

    function openDialog(properties) {
        var dialog = createTemporaryObject(dialogComponent, testCase, properties || {})
        verify(dialog)
        dismissedSpy.clear()
        dismissedSpy.target = dialog
        chosenSpy.clear()
        chosenSpy.target = dialog
        verify(waitForRendering(dialog))
        return dialog
    }

    function test_theTitleNamesTheMoveWhenItHasOne() {
        var dialog = openDialog()
        compare(findChild(dialog, "dialogTitle").text, "Choose promotion")
        dialog.moveLabel = "bxa8"
        compare(findChild(dialog, "dialogTitle").text, "Promote bxa8")
    }

    // The tiles share the row edge to edge, a gap between each.
    function test_tilesShareTheRow_data() {
        return [
            {tag: "four pieces", options: ["q", "r", "b", "n"]},
            {tag: "one piece", options: ["q"]},
        ]
    }

    function test_tilesShareTheRow(data) {
        var dialog = openDialog({options: data.options})
        var first = findChild(dialog, "promotionOption-" + data.options[0])
        var row = first.parent
        var count = data.options.length
        var expected = (row.width - row.spacing * (count - 1)) / count
        for (var i = 0; i < count; ++i) {
            var tile = findChild(dialog, "promotionOption-" + data.options[i])
            fuzzyCompare(tile.width, expected, 0.01)
            fuzzyCompare(tile.x, i * (expected + row.spacing), 0.5)
        }
        fuzzyCompare(tile.x + tile.width, row.width, 0.5)
    }

    function test_tilesAreOutlinedPiecesThatTakeATap() {
        var dialog = openDialog()
        var tile = findChild(dialog, "promotionOption-n")
        compare(tile.border.width, 1)
        compare(tile.border.color, theme.text)
        var piece = tile.children[0]
        compare(String(piece.source).split("/").pop(), "wN.png")
        verify(!piece.smooth)
        verify(findChild(tile, "promotionOptionTap").enabled)
        mouseClick(tile, tile.width / 2, tile.height / 2)
        compare(chosenSpy.count, 1)
        compare(chosenSpy.signalArguments[0][0], "n")
        // Off: a light outline and no tap.
        dialog.choicesEnabled = false
        compare(tile.border.color, theme.disabledBorder)
        mouseClick(tile, tile.width / 2, tile.height / 2)
        compare(chosenSpy.count, 1)
    }

    // A stray tap beside the panel would lose the move: only Cancel leaves.
    function test_onlyCancelCloses() {
        var dialog = openDialog()
        var panel = findChild(dialog, "dialogPanel")
        verify(panel.y > 10)
        mouseClick(findChild(dialog, "dialogScrim"), 5, 5)
        compare(dismissedSpy.count, 0)
        var cancel = findChild(dialog, "promotionCancelButton")
        mouseClick(cancel, cancel.width / 2, cancel.height / 2)
        compare(dismissedSpy.count, 1)
    }
}

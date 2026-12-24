import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/VariationTree.js" as VariationTree

// The variation chooser fits each line's title to the room its row lays out,
// measured on a Text in the rows' own font and weight, among every row it
// shows: the lines from the current position and those saved elsewhere.
TestCase {
    name: "VariationRows"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    property string afterNf6: "rnbqkb1r/pppp1ppp/4pn2/8/2P5/5N2/PP1PPPPP/RNBQKB1R w KQkq - 2 3"

    Theme { id: theme }

    Component {
        id: canvasComponent
        Item {
            property alias dialog: canvasDialog
            VariationDialog { id: canvasDialog; anchors.fill: parent; visible: true }
        }
    }

    // What a row of either weight lays out whole.
    Text {
        id: measure
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontBody
    }

    function chain(nodes, parent, sans) {
        sans.forEach(function(san) {
            nodes.push({parent: parent, san: san, fen: ""})
            parent = nodes.length - 1
        })
        return parent
    }

    // From the start: 1. c4 e6 2. Nf3 Nf6 … 7. Bh4 b6, then cxd5 or Rc1, and
    // 1. Nf3 e6 2. c4 Nf6 to the same cxd5. Saved after 2… Nf6: the same
    // moves on, to cxd5 or Rc1. Every line is longer than a row holds.
    readonly property var queensGambit: ["c4", "e6", "Nf3", "Nf6", "Nc3", "d5", "d4", "Be7", "Bg5", "O-O",
                                         "e3", "h6", "Bh4", "b6"]
    function fromStart() {
        var nodes = []
        var shared = chain(nodes, null, queensGambit)
        chain(nodes, shared, ["cxd5"])
        chain(nodes, shared, ["Rc1"])
        var swapped = queensGambit.slice()
        swapped[0] = "Nf3"
        swapped[2] = "c4"
        chain(nodes, chain(nodes, null, swapped), ["cxd5"])
        return {ply: 0, fen: startFen, nodes: nodes}
    }
    function savedLater() {
        var nodes = []
        var shared = chain(nodes, null, queensGambit.slice(4))
        chain(nodes, shared, ["cxd5"])
        chain(nodes, shared, ["Rc1"])
        return {ply: 4, fen: afterNf6, nodes: nodes}
    }

    function show(dialog) {
        dialog.linesPly = 0
        dialog.lines = VariationTree.tipRows(fromStart())
        dialog.otherLines = VariationTree.savedRows({positions: [savedLater()]})
        wait(0)
    }

    // Every row shown, with the line it shows and its row.
    function shownRows(dialog) {
        return dialog.lines.map(function(row) {
            return {row: Object.assign({ply: dialog.linesPly}, row), current: true,
                    item: findChild(dialog, "variationLine-" + row.nodeIndex)}
        }).concat(dialog.otherLines.map(function(row) {
            return {row: row, current: false, item: findChild(dialog, "savedLine-" + row.ply + "-" + row.nodeIndex)}
        }))
    }

    // The title a row shows, fitted as a Text at its weight lays it out.
    function expectedTitle(dialog, shown, bold) {
        var rows = shownRows(dialog).map(function(each) { return each.row })
        measure.font.bold = bold
        return VariationTree.fittedLine(shown.row, rows, function(text) {
            measure.text = text
            return measure.implicitWidth <= dialog.lineTitleWidth
        })
    }

    // Every row is fitted to the room the start row's title has, as each
    // row's title has the same on every canvas, with the start row shown or
    // not; none is cut by Qt.
    function test_everyRowsTitleHasTheRoomItIsFittedTo_data() {
        var data = []
        for (var size of [[954, 1696], [1404, 1872], [1620, 2160], [1696, 954], [1872, 1404], [2160, 1620]]) {
            for (var start of [true, false])
                data.push({tag: size[0] + "x" + size[1] + (start ? "" : " without the start row"),
                           width: size[0], height: size[1], start: start})
        }
        return data
    }

    function test_everyRowsTitleHasTheRoomItIsFittedTo(data) {
        var canvas = createTemporaryObject(canvasComponent, this, {width: data.width, height: data.height})
        var dialog = canvas.dialog
        dialog.showGamePosition = data.start
        show(dialog)
        verify(dialog.lineTitleWidth > 0)
        var rows = shownRows(dialog)
        compare(rows.length, 5)
        rows.forEach(function(shown) {
            verify(shown.item && shown.item.visible, shown.row.label)
            compare(shown.item.titleItem.width, dialog.lineTitleWidth, shown.row.label)
            verify(shown.item.title !== shown.row.label, shown.item.title + " is fitted")
            verify(!shown.item.titleItem.truncated, shown.item.title + " is whole")
            verify(shown.item.titleItem.implicitWidth <= shown.item.titleItem.width, shown.item.title)
        })
    }

    // 1. Nf3 e6 2. c4 Nf6 meets 1. c4 e6 2. Nf3 Nf6, and the lines saved
    // after 2… Nf6 go on as those from the start: each row still reads
    // apart, whole, in its own moves, with the current line bold.
    function test_linesThatMeetAgainReadApartAtEitherWeight() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        show(dialog)
        var rows = shownRows(dialog)
        for (var current of [null].concat(dialog.lines.map(function(row) { return row.nodeIndex }))) {
            dialog.currentNode = current
            var titles = rows.map(function(shown) {
                var bold = shown.current && shown.row.nodeIndex === current
                compare(shown.item.highlighted, bold)
                compare(shown.item.title, expectedTitle(dialog, shown, bold))
                verify(!shown.item.titleItem.truncated, shown.item.title + " is whole")
                return shown.item.title
            })
            compare(titles.filter(function(title, i) { return titles.indexOf(title) === i }).length, 5,
                    JSON.stringify(titles))
        }
        // The lines from the start show their first move against those saved
        // later, and every title shows only its line's moves, each at the
        // ply its number gives.
        rows.forEach(function(shown) {
            var title = shown.item.title
            verify(title.indexOf(shown.current ? "1. " : "… ") === 0, title)
            var ply = -1, gap = true, moves = 0
            title.split(" ").forEach(function(word) {
                var number = /^(\d+)(\.|…)$/.exec(word)
                if (word === "…") {
                    gap = true
                } else if (number) {
                    ply = (Number(number[1]) - 1) * 2 + (number[2] === "…" ? 1 : 0)
                    gap = false
                } else {
                    verify(!gap && ply >= 0, title + " numbers " + word)
                    compare(shown.row.moves[ply - shown.row.ply], word, title + " at ply " + ply)
                    ply++
                    moves++
                }
            })
            verify(moves > 0, title)
        })
    }

    // A new current line refits the rows that change weight; the others
    // keep their titles.
    function test_aNewCurrentLineRefitsOnlyTheRowsThatChangeWeight() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        show(dialog)
        var rows = shownRows(dialog)
        var before = rows.map(function(shown) { return shown.item.title })
        var first = dialog.lines[0].nodeIndex
        var second = dialog.lines[1].nodeIndex
        dialog.currentNode = first
        rows.forEach(function(shown, i) {
            if (shown.current && shown.row.nodeIndex === first) {
                compare(shown.item.title, expectedTitle(dialog, shown, true))
            } else {
                compare(shown.item.title, before[i])
            }
        })
        dialog.currentNode = second
        rows.forEach(function(shown, i) {
            var bold = shown.current && shown.row.nodeIndex === second
            compare(shown.item.title, bold ? expectedTitle(dialog, shown, true) : before[i])
        })
    }

    // Less room refits every title to it.
    function test_lessRoomRefitsEveryTitle() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        show(dialog)
        var wide = dialog.lineTitleWidth
        var titles = shownRows(dialog).map(function(shown) { return shown.item.title })
        canvas.width = 720
        wait(0)
        verify(dialog.lineTitleWidth < wide, dialog.lineTitleWidth + " < " + wide)
        var narrower = 0
        shownRows(dialog).forEach(function(shown, i) {
            compare(shown.item.titleItem.width, dialog.lineTitleWidth)
            compare(shown.item.title, expectedTitle(dialog, shown, false))
            verify(!shown.item.titleItem.truncated, shown.item.title + " is whole")
            if (shown.item.title.length < titles[i].length) narrower++
        })
        verify(narrower > 0, "some title is shorter")
    }

    // Lines saved at one ply from two positions (the tree keys its roots by
    // ply and position) each keep their own title, though their nodes are
    // numbered alike.
    function test_rowsFromTwoPositionsAtOnePlyKeepTheirOwnTitles() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        var afterE6 = "rnbqkb1r/pppp1ppp/4pn2/8/2PP4/8/PP2PPPP/RNBQKBNR w KQkq - 0 3"
        var one = [], other = []
        chain(one, null, queensGambit.slice(4).concat(["cxd5"]))
        chain(other, null, ["Nc3", "Bb4", "e3", "O-O", "Bd3", "d5", "Nf3", "c5", "O-O", "Nc6", "a3"])
        dialog.linesPly = 0
        dialog.lines = VariationTree.tipRows(fromStart())
        dialog.otherLines = VariationTree.savedRows({positions: [{ply: 4, fen: afterNf6, nodes: one},
                                                                 {ply: 4, fen: afterE6, nodes: other}]})
        wait(0)
        var saved = dialog.otherLines.filter(function(row) { return row.ply === 4 && row.nodeIndex === 10 })
        compare(saved.length, 2)
        var first = findChild(dialog, "savedLine-4-10")
        verify(first)
        var items = []
        for (var i = 0; i < first.parent.children.length; ++i) {
            var child = first.parent.children[i]
            if (child.objectName === "savedLine-4-10") items.push(child)
        }
        compare(items.length, 2)
        var rows = shownRows(dialog).map(function(shown) { return shown.row })
        saved.forEach(function(row) {
            var item = items.filter(function(each) { return each.modelData.fen === row.fen })[0]
            verify(item, row.label)
            verify(item.title !== row.label, item.title + " is fitted")
            compare(item.title, expectedTitle(dialog, {row: row}, false))
            verify(!item.titleItem.truncated, item.title + " is whole")
            compare(item.title.split(" ").slice(0, 3).join(" "), row.label.split(" ").slice(0, 3).join(" "))
        })
        verify(items[0].title !== items[1].title, items[0].title)
        compare(rows.filter(function(row) { return row.ply === 4 }).length, 2)
    }

    // Where the current line's bold title needs a shorter form than its
    // regular one (a 720 px dialog with these lines), choosing that line
    // refits it bold, and choosing another line, or none, gives it its
    // regular form back (round 259).
    function test_aLineThatNeedsLessRoomBoldTakesItsBoldFormAndBack() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 720, height: 1696})
        var dialog = canvas.dialog
        show(dialog)
        var rows = shownRows(dialog)
        var differs = rows.filter(function(shown) {
            return shown.current && expectedTitle(dialog, shown, true) !== expectedTitle(dialog, shown, false)
        })
        verify(differs.length > 0, "no line here needs a shorter form bold")
        var line = differs[0]
        var regular = expectedTitle(dialog, line, false)
        var bold = expectedTitle(dialog, line, true)
        compare(line.item.title, regular)
        dialog.currentNode = line.row.nodeIndex
        compare(line.item.title, bold)
        verify(!line.item.titleItem.truncated, line.item.title + " is whole")
        var other = rows.filter(function(shown) { return shown.current && shown !== line })[0]
        dialog.currentNode = other.row.nodeIndex
        compare(line.item.title, regular)
        dialog.currentNode = line.row.nodeIndex
        compare(line.item.title, bold)
        dialog.currentNode = null
        compare(line.item.title, regular)
    }

    // Lines that change while the chooser is shown are fitted among the rows
    // then shown, and so are lines given before the ply they start from, as
    // Review's bindings may give them (round 259).
    function test_linesGivenAfterTheChooserOpensAreFitted_data() {
        return [{tag: "new lines", plyLast: false}, {tag: "the ply after the lines", plyLast: true}]
    }

    function test_linesGivenAfterTheChooserOpensAreFitted(data) {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        if (data.plyLast) {
            dialog.linesPly = 4
            dialog.lines = VariationTree.tipRows(fromStart())
            dialog.otherLines = VariationTree.savedRows({positions: [savedLater()]})
            wait(0)
            dialog.linesPly = 0
        } else {
            show(dialog)
            var nodes = []
            var shared = chain(nodes, null, ["e4", "c5", "Nf3", "d6", "d4", "cxd4", "Nxd4", "Nf6", "Nc3", "a6",
                                             "Be3", "e5", "Nb3", "Be6", "f3", "Be7"])
            chain(nodes, shared, ["Qd2"])
            chain(nodes, shared, ["g4"])
            dialog.lines = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        }
        wait(0)
        var rows = shownRows(dialog)
        compare(rows.length, data.plyLast ? 5 : 4)
        rows.forEach(function(shown) {
            verify(shown.item && shown.item.visible, shown.row.label)
            verify(shown.item.title !== shown.row.label, shown.item.title + " is fitted")
            compare(shown.item.title, expectedTitle(dialog, shown, false))
            verify(!shown.item.titleItem.truncated, shown.item.title + " is whole")
        })
    }

    // Each text is measured once for each weight and room: choosing lines
    // already chosen lays out nothing anew, while new room measures again
    // (round 259).
    SignalSpy { id: probeSpy; signalName: "textChanged" }

    function test_aLineChosenAgainMeasuresNothingAnew() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        show(dialog)
        var choices = [dialog.lines[0].nodeIndex, dialog.lines[1].nodeIndex, null]
        choices.forEach(function(node) { dialog.currentNode = node })
        probeSpy.target = dialog.lineProbe
        probeSpy.clear()
        choices.forEach(function(node) { dialog.currentNode = node })
        compare(probeSpy.count, 0)
        canvas.width = 720
        wait(0)
        verify(probeSpy.count > 0, "new room is measured")
        probeSpy.target = null
    }

    // The measured texts are kept to 4000, so a long session of refits does
    // not grow them without end (round 259).
    function test_theMeasuredTextsAreKeptTo4000() {
        var canvas = createTemporaryObject(canvasComponent, this, {width: 954, height: 1696})
        var dialog = canvas.dialog
        for (var i = 0; i <= 4000; ++i) dialog.fitsRoom("1. e4 e5 " + i, false, 400)
        verify(dialog.fitsMeasured.size > 0)
        verify(dialog.fitsMeasured.size <= 4000, dialog.fitsMeasured.size + " texts kept")
        compare(dialog.fitsRoom("1. e4 e5 4000", false, 400), true)
    }
}

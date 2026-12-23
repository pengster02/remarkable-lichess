import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/VariationTree.js" as VariationTree
import "ChooserSoakSettings.js" as Settings

// Memory and stability soak of Review's saved-lines chooser, outside the
// suite (scripts/chooser-soak.sh writes ChooserSoakSettings.js and runs
// it). Each round gives the chooser one position's saved lines and up to
// five other positions' lines, made at random from the seed, then moves the
// current line four times, as stepping through a review with many saved
// lines does: the rows are made anew and every title is fitted again. One
// test keeps one chooser over every round; the other makes and drops one a
// round. The event loop runs for a moment between rounds, and no collection
// is forced. Resident memory is read every 50 rounds, and a test fails if
// it grows more than the allowed megabytes past its reading at round 50.
// Round 237 found with it that emptying the fit cache key by key crashed
// the collector of Qt 6.4 to 6.9.
TestCase {
    name: "ChooserSoak"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    Component {
        id: dialogComponent
        VariationDialog { anchors.fill: parent; visible: true }
    }

    function residentMegabytes() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "file:///proc/self/status", false)
        xhr.send()
        var match = /VmRSS:\s+(\d+)/.exec(xhr.responseText)
        verify(match, "QML_XHR_ALLOW_FILE_READ=1 lets the soak read /proc/self/status")
        return Math.round(Number(match[1]) / 1024)
    }

    property int seed: Settings.seed
    function rand(n) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff
        return seed % n
    }
    readonly property var pool: ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5",
        "Bb3", "d6", "c3", "h3", "Nb8", "d4", "Nbd7", "Bb7", "Re8", "Na5", "Bc2", "c5", "exd8=Q+", "Kxd8", "a4"]
    function randomLine(length) {
        var moves = []
        for (var i = 0; i < length; ++i) moves.push(pool[rand(pool.length)])
        return moves
    }
    function addLine(nodes, moves) {
        var parent = null
        moves.forEach(function(san) {
            var at = -1
            for (var i = 0; i < nodes.length && at < 0; ++i)
                if (nodes[i].parent === parent && nodes[i].san === san) at = i
            if (at < 0) {
                nodes.push({parent: parent, san: san, fen: "f" + nodes.length})
                at = nodes.length - 1
            }
            parent = at
        })
    }
    // Two to eleven lines that share a start of up to 45 moves, then go
    // their own way for up to 30.
    function position(ply) {
        var nodes = []
        var shared = randomLine(6 + rand(40))
        var count = 2 + rand(10)
        for (var i = 0; i < count; ++i)
            addLine(nodes, shared.slice(0, rand(shared.length)).concat(randomLine(1 + rand(30))))
        var side = ply % 2 ? "b" : "w"
        return {ply: ply, fen: "4k3/8/8/8/8/8/8/4K3 " + side + " - - 0 " + (1 + Math.floor(ply / 2)), nodes: nodes}
    }

    function round(dialog) {
        var here = position(rand(40))
        var others = []
        for (var k = rand(6); k > 0; --k) others.push(position(rand(60)))
        dialog.linesPly = here.ply
        dialog.lines = VariationTree.tipRows(here)
        dialog.otherLines = VariationTree.savedRows({positions: others})
        for (var c = 0; c < 4 && dialog.lines.length; ++c)
            dialog.currentNode = dialog.lines[rand(dialog.lines.length)].nodeIndex
        dialog.lines.forEach(function(row) {
            verify(dialog.lineTitles[dialog.lineKey(here.ply, row.fen, row.nodeIndex)], "a title for every line")
        })
        dialog.otherLines.forEach(function(row) {
            verify(dialog.lineTitles[dialog.lineKey(row.ply, row.fen, row.nodeIndex)], "a title for every line")
        })
    }

    function soak(label, step) {
        var readings = []
        var settled = -1
        for (var i = 0; i < Settings.cycles; ++i) {
            step()
            wait(Settings.pauseMilliseconds)
            if (i % 50 === 0 || i === Settings.cycles - 1) {
                readings.push(residentMegabytes())
                if (i === 50) settled = readings.length - 1
            }
        }
        console.log("readings " + label + " " + JSON.stringify(readings))
        verify(settled >= 0, "run at least 51 rounds")
        var peak = Math.max.apply(null, readings.slice(settled))
        verify(peak - readings[settled] <= Settings.allowedGrowthMegabytes,
               label + " grew " + (peak - readings[settled]) + " MB after round 50")
    }

    function test_aChooserKeptOverEveryRound() {
        var dialog = createTemporaryObject(dialogComponent, this)
        soak("kept", function() { round(dialog) })
    }

    function test_aChooserMadeAndDroppedEachRound() {
        var owner = this
        soak("fresh", function() {
            var dialog = dialogComponent.createObject(owner)
            round(dialog)
            dialog.destroy()
        })
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui/VariationTree.js" as VariationTree

TestCase {
    name: "VariationTree"

    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    property string e4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    property string e5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    property string d4: "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
    property string nf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    property string blackStart: "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"

    function node(parent, san, fen) {
        return {parent: parent, san: san, fen: fen || san}
    }

    function test_numberedLineFollowsTheRootPosition_data() {
        return [
            {tag: "white start", fen: startFen, moves: ["e4", "e5", "Nf3"], first: 0,
             label: "1. e4 e5 2. Nf3"},
            {tag: "black start", fen: blackStart, moves: ["e6", "a3"], first: 0, label: "17… e6 18. a3"},
            {tag: "later white start", fen: "8/8/8/8/8/8/8/K1k5 w - - 0 5", moves: ["Nf3"], first: 0,
             label: "5. Nf3"},
            {tag: "offset into a black start", fen: blackStart, moves: ["a4"], first: 1, label: "18. a4"},
            {tag: "offset to a black move", fen: startFen, moves: ["Nc6"], first: 3, label: "2… Nc6"},
            {tag: "missing counters", fen: "8/8/8/8/8/8/8/K1k5 b", moves: ["Kd1"], first: 0, label: "1… Kd1"}
        ]
    }

    function test_numberedLineFollowsTheRootPosition(data) {
        compare(VariationTree.numberedLine(data.fen, data.moves, data.first), data.label)
    }

    function test_aLineIsSavedOnlyMoveForMove() {
        var saved = {positions: [{ply: 0, fen: startFen, nodes: [node(null, "a"), node(null, "b"), node(1, "x")]}]}
        var local = {ply: 0, fen: startFen, nodes: [node(null, "a"), node(0, "x"), node(null, "c"), node(null, "b"),
                                                    node(3, "x")]}
        verify(!VariationTree.containsLine(saved, local, 1), "the same move after another one is not saved")
        verify(VariationTree.containsLine(saved, local, 0))
        verify(!VariationTree.containsLine(saved, local, 2))
        verify(VariationTree.containsLine(saved, local, 4), "a saved line found by its moves, not its indices")
        verify(!VariationTree.containsLine(saved, {ply: 1, fen: e4, nodes: [node(null, "a")]}, 0),
               "the line must start from the same position")
        verify(!VariationTree.containsLine(saved, local, 7), "an index from before the tree changed")
    }

    function test_aDraftKeepsTheSavedMovesOfItsOwnPositions() {
        var kept = {positions: [{ply: 0, fen: startFen, nodes: [node(null, "d4")]}]}
        var saved = {positions: [{ply: 0, fen: startFen, nodes: [node(null, "c4")]},
                                 {ply: 1, fen: e4, nodes: [node(null, "e5")]}]}
        compare(VariationTree.savedPart(kept, saved), {positions: [saved.positions[0]]})
        compare(VariationTree.savedPart({positions: []}, saved), {positions: []})
    }

    function test_tipsCarryMoveNumbersFromTheirRoot() {
        compare(VariationTree.tips({ply: 0, fen: blackStart, nodes: [
            node(null, "e6"), node(0, "a3"), node(null, "e5")
        ]}), [{nodeIndex: 1, label: "17… e6 18. a3"}, {nodeIndex: 2, label: "17… e5"}])
    }

    function test_firstChildFollowsTheEarliestBranch() {
        var root = {ply: 0, fen: startFen, nodes: [node(null, "e4"), node(0, "e5"), node(0, "c5"), node(null, "d4")]}
        compare(VariationTree.firstChild(root, null), 0)
        compare(VariationTree.firstChild(root, 0), 1)
        compare(VariationTree.firstChild(root, 2), -1)
        compare(VariationTree.firstChild({ply: 0, fen: startFen, nodes: []}, null), -1)
    }

    function test_removeNodeDropsTheSubtreeAndRemapsLaterNodes() {
        var other = {ply: 1, fen: e4, nodes: [node(null, "c5")]}
        var root = {ply: 0, fen: startFen, nodes: [
            node(null, "e4", e4), node(0, "e5", e5), node(null, "d4", d4), node(1, "Nf3", nf3), node(2, "d5")
        ]}
        var variations = {positions: [root, other]}
        var removed = VariationTree.removeNode(variations, root, 1)
        compare(removed.variations, {positions: [{ply: 0, fen: startFen, nodes: [
            node(null, "e4", e4), node(null, "d4", d4), node(1, "d5")
        ]}, other]})
        compare(removed.remap, [0, null, 1, null, 2])
        compare(variations.positions[0], root, "the original snapshot stays unchanged")
        compare(root.nodes.length, 5)

        var only = VariationTree.removeNode({positions: [other, root]}, other, 0)
        compare(only.variations, {positions: [root]})
        compare(only.remap, [null])
        compare(VariationTree.subtreeSize(root, 1), 2)
        compare(VariationTree.subtreeSize(root, 0), 3)
        compare(VariationTree.subtreeSize(root, 4), 1)
    }

    function test_savedLinesListEveryRootInGameOrder() {
        var later = {ply: 3, fen: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
                     nodes: [node(null, "Bc4")]}
        var afterE4 = {ply: 1, fen: e4, nodes: [node(null, "c5"), node(0, "Nf3"), node(null, "e6")]}
        var empty = {ply: 2, fen: e5, nodes: []}
        compare(VariationTree.savedLines({positions: [later, afterE4, empty]}), [
            {ply: 1, nodeIndex: 1, label: "1… c5 2. Nf3"},
            {ply: 1, nodeIndex: 2, label: "1… e6"},
            {ply: 3, nodeIndex: 0, label: "3. Bc4"}
        ])
        compare(VariationTree.savedLines({positions: []}), [])
    }
}

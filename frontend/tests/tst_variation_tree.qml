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
        var sharingPly = {positions: [{ply: 0, fen: blackStart, nodes: [node(null, "e6")]}]}
        compare(VariationTree.savedPart(kept, sharingPly), {positions: []}, "the same ply from another start")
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

        var samePly = {ply: 0, fen: blackStart, nodes: [node(null, "e6")]}
        compare(VariationTree.removeNode({positions: [samePly, root]}, root, 0).variations.positions[0], samePly,
                "a root at the same ply from another start stays")
    }

    // Explore reuses a move already in the tree only when it is the same move
    // (SAN and position) from the same parent.
    function test_addMoveReusesOnlyTheSameMoveFromTheSameParent() {
        var empty = {positions: []}
        var root = VariationTree.position(empty, 0, startFen)
        compare(root, {ply: 0, fen: startFen, nodes: []})
        var first = VariationTree.addMove(empty, root, null, "e4", e4)
        compare(first.nodeIndex, 0)
        compare(first.variations, {positions: [{ply: 0, fen: startFen, nodes: [node(null, "e4", e4)]}]})
        compare(empty.positions, [], "the original snapshot stays unchanged")

        root = VariationTree.position(first.variations, 0, startFen)
        var again = VariationTree.addMove(first.variations, root, null, "e4", e4)
        compare(again.nodeIndex, 0)
        verify(again.variations === first.variations, "the first move is found, not added again")

        var reply = VariationTree.addMove(first.variations, root, 0, "e5", e5)
        compare(reply.nodeIndex, 1)
        root = VariationTree.position(reply.variations, 0, startFen)
        compare(VariationTree.addMove(reply.variations, root, 0, "e5", e5).nodeIndex, 1)
        compare(VariationTree.addMove(reply.variations, root, null, "e5", e5).nodeIndex, 2, "another parent")
        compare(VariationTree.addMove(reply.variations, root, 0, "e6", e5).nodeIndex, 2, "another move")
        compare(VariationTree.addMove(reply.variations, root, 0, "e5", nf3).nodeIndex, 2, "another position")
    }

    // A root is its ply and its position: a custom start can reach a game's
    // position at another ply, and another start can share its ply.
    function test_rootsAreKeyedByPlyAndPosition() {
        var variations = {positions: [{ply: 1, fen: e4, nodes: [node(null, "e5", e5)]}]}
        compare(VariationTree.position(variations, 1, e4), variations.positions[0])
        compare(VariationTree.position(variations, 3, e4), {ply: 3, fen: e4, nodes: []})
        compare(VariationTree.position(variations, 1, d4), {ply: 1, fen: d4, nodes: []})
        var added = VariationTree.addMove(variations, VariationTree.position(variations, 3, e4), null, "d5", "x")
        compare(added.variations.positions, [variations.positions[0], {ply: 3, fen: e4, nodes: [node(null, "d5", "x")]}])
    }

    // Saved moves join the local tree by move, parents mapped to local
    // indices; local moves stay, and saved roots the tree lacks are added.
    function test_mergeSavedKeepsLocalMovesAndMapsSavedParents() {
        var local = {positions: [{ply: 0, fen: startFen, nodes: [node(null, "d4", d4)]},
                                 {ply: 1, fen: e4, nodes: [node(null, "c5")]}]}
        var saved = {positions: [{ply: 0, fen: startFen, nodes: [node(null, "e4", e4), node(0, "e5", e5),
                                                                   node(null, "d4", d4)]},
                                 {ply: 1, fen: d4, nodes: [node(null, "d5")]},
                                 {ply: 2, fen: e5, nodes: [node(null, "Nf3", nf3)]}]}
        compare(VariationTree.mergeSaved(local, saved), {positions: [
            {ply: 0, fen: startFen, nodes: [node(null, "d4", d4), node(null, "e4", e4), node(1, "e5", e5)]},
            {ply: 1, fen: e4, nodes: [node(null, "c5")]},
            {ply: 1, fen: d4, nodes: [node(null, "d5")]},
            {ply: 2, fen: e5, nodes: [node(null, "Nf3", nf3)]}
        ]})
        compare(VariationTree.mergeSaved({positions: []}, saved), saved)
    }

    function test_notationNumbersFromTheRootPosition() {
        compare(VariationTree.notation(["O-O", "c3"], "r1bqk2r/pppp1ppp/2n2n2/4p3/1bB1P3/2N2N2/PPPP1PPP/R1BQ1RK1 b kq - 7 7"),
                "7… O-O 8. c3")
        compare(VariationTree.notation(["e4", "e5"], undefined), "1. e4 e5")
    }

    // The backend refuses a variations snapshot over this many bytes
    // (MAX_SNAPSHOT_BYTES in backend/src/variations.rs).
    function test_theSavedBudgetMatchesTheBackend() {
        compare(VariationTree.maximumSavedBytes, 96 * 1024)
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

    // Rows for a chooser carry each line's moves and root; tips() and
    // savedLines() keep their shape (round 233).
    function test_chooserRowsCarryEachLinesMoves() {
        var root = {ply: 0, fen: blackStart, nodes: [node(null, "e6"), node(0, "a3"), node(null, "e5")]}
        compare(VariationTree.tipRows(root), [
            {nodeIndex: 1, label: "17… e6 18. a3", fen: blackStart, moves: ["e6", "a3"]},
            {nodeIndex: 2, label: "17… e5", fen: blackStart, moves: ["e5"]}
        ])
        var later = {ply: 3, fen: nf3, nodes: [node(null, "Nc6")]}
        compare(VariationTree.savedRows({positions: [later, root]}), [
            {ply: 0, nodeIndex: 1, label: "17… e6 18. a3", fen: blackStart, moves: ["e6", "a3"]},
            {ply: 0, nodeIndex: 2, label: "17… e5", fen: blackStart, moves: ["e5"]},
            {ply: 3, nodeIndex: 0, label: "2… Nc6", fen: nf3, moves: ["Nc6"]}
        ])
    }

    // Lines from one position share their first moves, so cut at the end
    // they can read alike. A line that does not fit shows from the move where
    // it leaves the others, with as many earlier moves as fit, and is cut
    // after a whole move when even that is too long (round 233).
    function test_aLongLineShowsFromWhereItLeavesTheOthers() {
        function chain(nodes, parent, sans) {
            sans.forEach(function(san) { nodes.push(node(parent, san)); parent = nodes.length - 1 })
            return parent
        }
        var nodes = []
        var shared = chain(nodes, null, ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"])
        chain(nodes, shared, ["Ba4", "Nf6"])
        chain(nodes, shared, ["Bxc6", "dxc6"])
        chain(nodes, null, ["d4", "d5", "c4", "e6", "Nc3", "Nf6"])
        var root = {ply: 0, fen: startFen, nodes: nodes}
        var rows = VariationTree.tipRows(root)
        function within(limit) { return function(text) { return text.length <= limit } }
        function fitted(limit) {
            return rows.map(function(row) { return VariationTree.fittedLine(row, rows, within(limit)) })
        }
        // Room for every line: each shows whole.
        compare(fitted(60), rows.map(function(row) { return row.label }))
        // 3. Bb5 a6 is shared: each Ruy Lopez line keeps the move where it
        // leaves the other and reaches its end; the Queen's Gambit, apart
        // from its first move, is cut after a whole move.
        compare(fitted(24), ["… 3. Bb5 a6 4. Ba4 Nf6", "… 3. Bb5 a6 4. Bxc6 dxc6", "1. d4 d5 2. c4 e6 …"])
        // Less room: the Ba4 line still reaches its end from the move where
        // it parts; the Bxc6 line cannot, so it is cut after that move.
        compare(fitted(12), ["… 4. Ba4 Nf6", "… 4. Bxc6 …", "1. d4 d5 …"])
        // A line no other shares cuts from its start; one row without
        // moves keeps its label.
        compare(VariationTree.fittedLine(rows[2], [rows[2]], within(18)), "1. d4 d5 2. c4 …")
        compare(VariationTree.fittedLine({nodeIndex: 0, label: "7. c3"}, [], within(1)), "7. c3")
        // The same root at another ply is another position's line.
        var elsewhere = Object.assign({}, rows[1], {ply: 5})
        compare(VariationTree.fittedLine(elsewhere, [rows[0], elsewhere], within(24)),
                "1. e4 e5 2. Nf3 Nc6 …")
    }
}

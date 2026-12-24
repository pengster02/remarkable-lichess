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

    // Lines that meet again after other moves (another move order, or a line
    // saved at a later move of the game) end alike. Each still shows a move
    // the others don't play there: from before they met, or with its own
    // first moves in front.
    function test_linesThatMeetAgainStillReadApart() {
        function chain(nodes, parent, sans) {
            sans.forEach(function(san) { nodes.push(node(parent, san)); parent = nodes.length - 1 })
            return parent
        }
        function within(limit) { return function(text) { return text.length <= limit } }
        function fitted(rows, limit) {
            return rows.map(function(row) { return VariationTree.fittedLine(row, rows, within(limit)) })
        }
        // 1. d4 Nf6 2. c4 and 1. c4 Nf6 2. d4 reach one position.
        var nodes = []
        var tail = ["e6", "Nc3", "Bb4", "e3", "O-O", "Bd3", "d5", "Nf3", "c5", "O-O"]
        var d4 = chain(nodes, null, ["d4", "Nf6", "c4"].concat(tail))
        chain(nodes, d4, ["Nc6"])
        chain(nodes, d4, ["dxc4"])
        var c4 = chain(nodes, null, ["c4", "Nf6", "d4"].concat(tail))
        chain(nodes, c4, ["Nc6"])
        chain(nodes, c4, ["dxc4"])
        var rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        compare(fitted(rows, 40), ["1. d4 … 5. Bd3 d5 6. Nf3 c5 7. O-O Nc6",
                                   "1. d4 … 5. Bd3 d5 6. Nf3 c5 7. O-O dxc4",
                                   "1. c4 … 5. Bd3 d5 6. Nf3 c5 7. O-O Nc6",
                                   "1. c4 … 5. Bd3 d5 6. Nf3 c5 7. O-O dxc4"])
        // The moves index, made once for all rows, changes nothing.
        var index = VariationTree.movesAt(rows)
        compare(rows.map(function(row) { return VariationTree.fittedLine(row, rows, within(40), index) }),
                fitted(rows, 40))

        // 1… Nc6 2. Nf3 e5 meets the Ruy Lopez's 1… e5 2. Nf3 Nc6: both show
        // their first moves; the other Ruy Lopez line ends its own way.
        nodes = []
        var ruy = ["Nf3", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5", "Bb3", "d6", "c3", "O-O", "h3"]
        var e4 = chain(nodes, null, ["e4"])
        var main = chain(nodes, e4, ["e5", "Nf3", "Nc6"].concat(ruy.slice(1)))
        chain(nodes, main, ["Nb8"])
        chain(nodes, main, ["Bb7"])
        chain(nodes, chain(nodes, e4, ["Nc6", "Nf3", "e5"].concat(ruy.slice(1))), ["Nb8"])
        rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        compare(fitted(rows, 24), ["1. e4 e5 … 9. h3 Nb8", "… 8. c3 O-O 9. h3 Bb7", "1. e4 Nc6 … 9. h3 Nb8"])

        // A line saved after 2… Nf6 goes on as one saved from the start: that
        // one shows its first move, the other where it starts.
        var line = ["c4", "e6", "Nf3", "Nf6", "Nc3", "d5", "d4", "Be7", "Bg5", "O-O", "e3", "h6", "Bh4", "b6"]
        var fromStart = []
        var shared = chain(fromStart, null, line)
        chain(fromStart, shared, ["cxd5"])
        chain(fromStart, shared, ["Rc1"])
        var later = []
        shared = chain(later, null, line.slice(4))
        chain(later, shared, ["cxd5"])
        chain(later, shared, ["Rc1"])
        var ply4 = "rnbqkb1r/pppp1ppp/4pn2/8/2P5/5N2/PP1PPPPP/RNBQKB1R w KQkq - 2 3"
        var all = VariationTree.savedRows({positions: [{ply: 4, fen: ply4, nodes: later},
                                                       {ply: 0, fen: startFen, nodes: fromStart}]})
        compare(fitted(all, 40), ["1. c4 … 6. e3 h6 7. Bh4 b6 8. cxd5",
                                  "1. c4 … 5… O-O 6. e3 h6 7. Bh4 b6 8. Rc1",
                                  "… 5. Bg5 O-O 6. e3 h6 7. Bh4 b6 8. cxd5",
                                  "… 5. Bg5 O-O 6. e3 h6 7. Bh4 b6 8. Rc1"])
    }

    // Random trees, with lines that meet again after another move order and
    // lines saved at other moves that go on alike: in any room every row
    // reads apart from the others and shows only its own moves at the plies
    // it plays them; a title that fits is whole exactly where its line fits.
    function test_fittedLinesReadApartAndShowOnlyTheirOwnMoves() {
        var pool = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5", "Bb3",
                    "d6", "c3", "h3", "Nb8", "d4", "Nbd7", "Bb7", "Re8", "Na5", "Bc2", "c5", "Qxd8+", "Kxd8",
                    "exd8=Q+", "O-O-O#", "Nbxd2", "Rxe8+", "Bxf7+", "Kh1", "g4", "Qh5", "fxg6", "Ng5"]
        var seed = 233
        function rand(n) {
            seed = (seed + 0x6D2B79F5) | 0
            var t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
            t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
            return Math.floor(((t ^ (t >>> 14)) >>> 0) / 4294967296 * n)
        }
        function fenAt(ply) {
            return ply === 0 ? startFen
                : "4k3/8/8/8/8/8/8/4K3 " + (ply % 2 ? "b" : "w") + " - - 0 " + (Math.floor(ply / 2) + 1)
        }
        function randomLine(length) {
            var sans = []
            for (var i = 0; i < length; ++i) sans.push(pool[rand(pool.length)])
            return sans
        }
        // Like addMove: one node per move from a parent.
        function addLine(nodes, sans) {
            var parent = null
            sans.forEach(function(san) {
                var at = nodes.findIndex(function(each) { return each.parent === parent && each.san === san })
                if (at < 0) {
                    nodes.push(node(parent, san))
                    at = nodes.length - 1
                }
                parent = at
            })
        }
        function tree(ply, goesOn) {
            var nodes = []
            var trunk = randomLine(rand(20))
            for (var b = 1 + rand(4); b > 0; --b)
                addLine(nodes, trunk.slice(0, rand(trunk.length + 1)).concat(randomLine(1 + rand(10))))
            var made = VariationTree.tipRows({ply: ply, fen: fenAt(ply), nodes: nodes})
            for (var s = rand(3); s > 0; --s) {
                var sans = made[rand(made.length)].moves.slice()
                if (sans.length < 4) continue
                var k = rand(2)
                var first = sans[k]
                sans[k] = sans[k + 2]
                sans[k + 2] = first
                addLine(nodes, sans)
                if (rand(2)) addLine(nodes, sans.slice(0, -1).concat(randomLine(1)))
            }
            if (goesOn && goesOn.length > 1) addLine(nodes, goesOn)
            return {ply: ply, fen: fenAt(ply), nodes: nodes}
        }
        // The plies and moves a title shows, read from its move numbers.
        function shown(title) {
            var pairs = [], ply = -1, gap = true
            for (var word of title.split(" ")) {
                var number = /^(\d+)(\.|…)$/.exec(word)
                if (word === "…") gap = true
                else if (number) {
                    ply = (Number(number[1]) - 1) * 2 + (number[2] === "…" ? 1 : 0)
                    gap = false
                } else if (gap || ply < 0) return null
                else pairs.push({ply: ply++, san: word})
            }
            return pairs
        }
        var rowsSeen = 0, overflow = {}
        for (var t = 0; t < 80; ++t) {
            var linesPly = rand(3) ? 0 : rand(30)
            var lines = VariationTree.tipRows(tree(linesPly)).map(function(row) {
                return Object.assign({ply: linesPly}, row)
            })
            var positions = []
            for (var e = rand(4); e > 0; --e) {
                var ply = linesPly + 1 + rand(12)
                if (positions.some(function(each) { return each.ply === ply })) continue
                var source = lines[rand(lines.length)]
                positions.push(tree(ply, source.moves.slice(ply - linesPly)))
            }
            var rows = lines.concat(VariationTree.savedRows({positions: positions}))
            for (var limit of [12, 20, 32, 48]) {
                var fits = function(text) { return text.length <= limit }
                var titles = rows.map(function(row) { return VariationTree.fittedLine(row, rows, fits) })
                titles.forEach(function(title, i) {
                    var row = rows[i]
                    var what = "tree " + t + " room " + limit + ": " + title + " for " + row.label
                    compare(titles.indexOf(title), i, what + " reads like another row")
                    if (fits(title)) compare(title === row.label, fits(row.label), what)
                    else overflow[limit] = (overflow[limit] || 0) + 1
                    var pairs = shown(title)
                    verify(pairs !== null && pairs.length > 0, what + " is read by its numbers")
                    pairs.forEach(function(pair) {
                        compare(row.moves[pair.ply - row.ply], pair.san, what + " at ply " + pair.ply)
                    })
                    rowsSeen++
                })
            }
        }
        verify(rowsSeen > 2000, rowsSeen + " rows")
        // A 740 px row holds about 40 characters: there every title fits. In
        // less room a row may need more moves than fit to read apart.
        compare(overflow[32], undefined, "titles too long for 32 characters")
        compare(overflow[48], undefined, "titles too long for 48 characters")
    }

    // A line that ends like another move order but parts from its own
    // siblings a few moves before its end: behind its first moves it shows
    // as much of its end as fits, not only the moves after the part.
    function test_aLineThatPartsBeforeItsEndShowsAsMuchOfItAsFits() {
        function chain(nodes, parent, sans) {
            sans.forEach(function(san) { nodes.push(node(parent, san)); parent = nodes.length - 1 })
            return parent
        }
        function fitted(rows, limit) {
            var fits = function(text) { return text.length <= limit }
            var index = VariationTree.movesAt(rows)
            var titles = rows.map(function(row) { return VariationTree.fittedLine(row, rows, fits) })
            compare(rows.map(function(row) { return VariationTree.fittedLine(row, rows, fits, index) }), titles)
            return titles
        }
        // 1. d4 Nf6 2. c4 and 1. c4 Nf6 2. d4, each going on two ways for two moves.
        var nodes = []
        var tail = ["e6", "Nc3", "Bb4", "e3", "O-O", "Bd3", "d5", "Nf3", "c5", "O-O"]
        var d4 = chain(nodes, null, ["d4", "Nf6", "c4"].concat(tail))
        chain(nodes, d4, ["Nc6", "a3"])
        chain(nodes, d4, ["dxc4", "Bxc4"])
        var c4 = chain(nodes, null, ["c4", "Nf6", "d4"].concat(tail))
        chain(nodes, c4, ["Nc6", "a3"])
        chain(nodes, c4, ["dxc4", "Bxc4"])
        var rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        compare(fitted(rows, 40), ["1. d4 … 5… d5 6. Nf3 c5 7. O-O Nc6 8. a3",
                                   "1. d4 … 6. Nf3 c5 7. O-O dxc4 8. Bxc4",
                                   "1. c4 … 5… d5 6. Nf3 c5 7. O-O Nc6 8. a3",
                                   "1. c4 … 6. Nf3 c5 7. O-O dxc4 8. Bxc4"])
        compare(fitted(rows, 24), ["1. d4 … 7. O-O Nc6 8. a3", "1. d4 … 7… dxc4 8. Bxc4",
                                   "1. c4 … 7. O-O Nc6 8. a3", "1. c4 … 7… dxc4 8. Bxc4"])

        // The Queen's Gambit Declined going on two ways after 8… Nxd5, and
        // one of those ends reached from 1. c4.
        nodes = []
        var qgd = ["d4", "Nf6", "c4", "e6", "Nc3", "d5", "Bg5", "Be7", "e3", "O-O", "Nf3", "h6", "Bh4", "b6",
                   "cxd5", "Nxd5"]
        var main = chain(nodes, null, qgd)
        chain(nodes, main, ["Bxe7", "Qxe7"])
        chain(nodes, main, ["Nxd5", "exd5"])
        chain(nodes, null, ["c4", "Nf6", "d4"].concat(qgd.slice(3), ["Bxe7", "Qxe7"]))
        rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        compare(fitted(rows, 40)[0], "1. d4 … 7… b6 8. cxd5 Nxd5 9. Bxe7 Qxe7")
        compare(fitted(rows, 36)[0], "1. d4 … 8. cxd5 Nxd5 9. Bxe7 Qxe7")

        // Lines saved after 2… Nf6 that end like the ones saved from the start.
        var line = ["c4", "e6", "Nf3", "Nf6", "Nc3", "d5", "d4", "Be7", "Bg5", "O-O", "e3", "h6", "Bh4", "b6"]
        var fromStart = [], later = []
        var shared = chain(fromStart, null, line)
        chain(fromStart, shared, ["cxd5", "exd5"])
        chain(fromStart, shared, ["Rc1", "c5"])
        shared = chain(later, null, line.slice(4))
        chain(later, shared, ["cxd5", "exd5"])
        chain(later, shared, ["Rc1", "c5"])
        var ply4 = "rnbqkb1r/pppp1ppp/4pn2/8/2P5/5N2/PP1PPPPP/RNBQKB1R w KQkq - 2 3"
        var all = VariationTree.savedRows({positions: [{ply: 4, fen: ply4, nodes: later},
                                                       {ply: 0, fen: startFen, nodes: fromStart}]})
        compare(fitted(all, 40), ["1. c4 … 6. e3 h6 7. Bh4 b6 8. cxd5 exd5",
                                  "1. c4 … 6. e3 h6 7. Bh4 b6 8. Rc1 c5",
                                  "… 5… O-O 6. e3 h6 7. Bh4 b6 8. cxd5 exd5",
                                  "… 5… O-O 6. e3 h6 7. Bh4 b6 8. Rc1 c5"])

        // The Closed Ruy Lopez from 6. Re1 three ways, and two lines saved
        // from the start: one goes on as the first of those.
        var ruy = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7"]
        var breyer = ["Re1", "b5", "Bb3", "d6", "c3", "O-O", "h3", "Nb8", "d4", "Nbd7", "Nbd2", "Bb7"]
        var current = []
        chain(current, chain(current, null, breyer.slice(0, 7)), ["Nb8", "d4", "Nbd7", "Nbd2", "Bb7"])
        chain(current, 6, ["Na5", "Bc2", "c5", "d4", "Qc7"])
        chain(current, 2, ["O-O", "c3", "d5", "exd5", "Nxd5", "Nxe5", "Nxe5", "Rxe5", "c6"])
        var fromStart = []
        chain(fromStart, chain(fromStart, null, ruy.concat(breyer.slice(0, 7))), ["Nb8", "d4", "Nbd7", "Nbd2", "Bb7"])
        chain(fromStart, ruy.length + 6, ["Bb7", "d4", "Re8", "Nbd2", "Bf8"])
        var ply10 = "r1bqk2r/1pppbppp/p1n2n2/4p3/B3P3/5N2/PPPP1PPP/RNBQ1RK1 w kq - 4 6"
        rows = VariationTree.tipRows({ply: 10, fen: ply10, nodes: current}).map(function(row) {
            return Object.assign({ply: 10}, row)
        }).concat(VariationTree.savedRows({positions: [{ply: 0, fen: startFen, nodes: fromStart}]}))
        compare(rows.length, 5)
        compare(rows[3].label.indexOf("1. e4 e5"), 0)
        compare(rows[3].moves[17], "Nb8")
        compare(fitted(rows, 40)[3], "1. e4 … 9… Nb8 10. d4 Nbd7 11. Nbd2 Bb7")
    }

    // Where a title needs moves from apart in a long line, each run of moves
    // reaches on as far as fits, not only the last one, and runs that meet
    // read as one ("2. c4 e6 3. Nc3", not "2. c4 … 3. Nc3").
    function test_runsOfMovesReachOnAndJoin() {
        var main = ["d4", "Nf6", "c4", "e6", "Nc3", "d5", "Bg5", "Be7", "e3", "O-O", "Nf3", "h6", "Bh4", "b6",
                    "Rc1"]
        // Three other move orders, each with two moves of the main line swapped.
        var nodes = []
        function addLine(sans) {
            var parent = null
            sans.forEach(function(san) {
                var at = nodes.findIndex(function(each) { return each.parent === parent && each.san === san })
                if (at < 0) {
                    nodes.push(node(parent, san))
                    at = nodes.length - 1
                }
                parent = at
            })
        }
        addLine(main)
        ;[0, 4, 7].forEach(function(at) {
            var sans = main.slice()
            sans[at] = main[at + 2]
            sans[at + 2] = main[at]
            addLine(sans)
        })
        var rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        function fitted(limit) {
            var fits = function(text) { return text.length <= limit }
            return rows.map(function(row) { return VariationTree.fittedLine(row, rows, fits) })
        }
        compare(fitted(28), ["… 2. c4 e6 3. Nc3 … 4… Be7 …", "1. c4 Nf6 2. d4 e6 3. Nc3 …",
                             "… 3. Bg5 d5 4. Nc3 Be7 …", "… 4… O-O 5. e3 Be7 6. Nf3 …"])
        // With less room the runs stay apart.
        compare(fitted(24)[0], "… 2. c4 … 3. Nc3 … 4… Be7 …")
        // With more, they meet.
        compare(fitted(36)[0], "… 2. c4 e6 3. Nc3 d5 4. Bg5 Be7 …")
    }
    // Past the move where a row parts its head grows, and can then show more
    // moves in fewer characters than an earlier start: of the starts that
    // fit, the one that shows the most wins, over a cut with no end. (Moves
    // as text: the tree reads them so.)
    function test_aLaterStartThatShowsMoreMovesWins() {
        var nodes = []
        function addLine(sans) {
            var parent = null
            sans.forEach(function(san) {
                var at = nodes.findIndex(function(each) { return each.parent === parent && each.san === san })
                if (at < 0) {
                    nodes.push(node(parent, san))
                    at = nodes.length - 1
                }
                parent = at
            })
        }
        var tail = ["exd8=Q+", "Kxd8", "Bc4", "Bc5", "d3", "d6", "Be3"]
        addLine(["e4", "a3", "h6", "Nf3", "Nc6"].concat(tail))
        addLine(["d4", "a3", "h6", "Nf3", "Nc6"].concat(tail))
        addLine(["e4", "a3", "h6", "Nf3", "Nf6"].concat(tail))
        var rows = VariationTree.tipRows({ply: 0, fen: startFen, nodes: nodes})
        var first = rows.filter(function(row) { return row.label.indexOf("1. e4 a3 2. h6 Nf3 3. Nc6") === 0 })[0]
        verify(first)
        function title(limit) {
            return VariationTree.fittedLine(first, rows, function(text) { return text.length <= limit },
                                            VariationTree.movesAt(rows))
        }
        compare(title(57), "1. e4 a3 2. h6 Nf3 3. Nc6 … 4… Bc4 5. Bc5 d3 6. d6 Be3")
        compare(title(61), "1. e4 a3 2. h6 Nf3 3. Nc6 … 4. Kxd8 Bc4 5. Bc5 d3 6. d6 Be3")
    }

    // Exact titles for small choosers that a sweep of fittedLine's mutations
    // found (round 249): each shows as much of its line as its form allows. A
    // change that shows fewer moves, takes a later start on a tie, or drops
    // the "… " before a cut that leaves out the first moves fails here. A line
    // is [ply, moves]; its position follows the fuzz above.
    function test_fittedLinesShowWhatTheyHaveRoomFor_data() {
        return [
            {tag: "room 24, 3 lines from ply 10", room: 24, lines: [
                    [10, "e5 Nf3 Re1 Bb5 e5"],
                    [10, "e5 Nb8"],
                    [10, "Re1 Nf3 e5 Bb5 e5"]
                ], titles: [
                    "6. e5 Nf3 … 7… Bb5 8. e5",
                    "6. e5 Nb8",
                    "6. Re1 Nf3 7. e5 Bb5 …"
                ]},
            {tag: "room 32, 3 lines from ply 0 and 3", room: 32, lines: [
                    [0, "Nc6 Nc6 d4 Nf3 e4 Nc6 d4 d5 d4 Nf3 Nc6"],
                    [3, "d4 Nc6 e5 Nc6 e5 e4 Nc6 Nc6 e5 d4"],
                    [3, "Nf3 e4 Nc6 d5 e5 d4 Nc6 Nc6"]
                ], titles: [
                    "1. Nc6 Nc6 2. d4 Nf3 3. e4 Nc6 …",
                    "2… d4 3. Nc6 e5 4. Nc6 e5 …",
                    "2… Nf3 3. e4 Nc6 4. d5 … 6. Nc6"
                ]},
            {tag: "room 48, 3 lines from ply 0", room: 48, lines: [
                    [0, "Nc6 Nc6 Nf3 Nf3 d5 e5 e5 Nc6 d4 Nf3 Nc6 d5 Nc6 d5 Nf3 Nf3 e5 Nc6 d4 d5 e5 Nc6"],
                    [0, "Nc6 Nc6 Nf3 Nf3 d5 e5 e5 Nc6 d4 Nf3 Nc6 d5 Nf3 Nc6 e5 d4 Nc6 Nc6 Nf3 Nc6 d4"],
                    [0, "Nc6 Nf3 Nf3 Nc6 d5 e5 e5 Nc6 d4 Nf3 Nc6 d5 Nf3 Nc6 e5 d4 Nc6 Nc6 Nf3 Nc6 d4"]
                ], titles: [
                    "… 7. Nc6 d5 8. Nf3 Nf3 9. e5 Nc6 10. d4 d5 …",
                    "1. Nc6 Nc6 2. Nf3 Nf3 … 7. Nf3 Nc6 8. e5 d4 …",
                    "1. Nc6 Nf3 … 8… d4 9. Nc6 Nc6 10. Nf3 Nc6 11. d4"
                ]},
            {tag: "room 24, 2 lines from ply 0 and 5", room: 24, lines: [
                    [0, "e4 Nf3 e4 d5 d5 Nf3 e4 Nf3 d5 d4"],
                    [5, "Nf3 e4 Nf3 d5 e5"]
                ], titles: [
                    "1. e4 Nf3 2. e4 d5 …",
                    "3… Nf3 4. e4 Nf3 … 5… e5"
                ]},
            {tag: "room 24, 4 lines from ply 5 and 6", room: 24, lines: [
                    [5, "e5 e4 e4 e4 Nf3 e4 e5 d4 e5 Nf3 e4 e4 e5 d5 e4 Nf3"],
                    [5, "e5 e4 e4 e4 Nf3 e4 d4 Nc6 Nf3 e5 d4 e5"],
                    [5, "e5 e4 e4 e4 Nf3 Nf3 Nc6 d5 Nf3 Nf3 Nc6 e5"],
                    [6, "e4 e4 e4 Nf3 e4 e5 d4 e5 Nf3 Nc6 Nc6 d5 d5 Nf3"]
                ], titles: [
                    "3… e5 … 6… e5 7. d4 e5 …",
                    "… 6… d4 7. Nc6 Nf3 …",
                    "… 6. Nf3 Nc6 7. d5 Nf3 …",
                    "4. e4 … 6… e5 … 8… Nc6 …"
                ]},
            {tag: "room 24, 4 lines from ply 0 and 3", room: 24, lines: [
                    [0, "e5 d4 e5 d4 Nf3 Nf3 e4 Nf3 d5 d4 e5"],
                    [0, "e5 d4 Nc6 d4 d4 Nc6 e5 d4 d4 Nf3 e5"],
                    [0, "e5 d4 Nc6 d4 d4 Nc6 e5 d4 d4 Nf3 d4"],
                    [3, "d4 d4 Nc6 e5 d4 d4 Nf3 e5"]
                ], titles: [
                    "1. e5 d4 2. e5 … 6. e5",
                    "1. e5 … 5. d4 Nf3 6. e5",
                    "… 4… d4 5. d4 Nf3 6. d4",
                    "2… d4 3. d4 … 6. e5"
                ]},
            {tag: "room 40, 2 lines from ply 0", room: 40, lines: [
                    [0, "Qh5 c5 Qh5 h3 Nbd7 Qh5 d6 O-O"],
                    [0, "Qh5 c5 Qh5 h3 Nbd7 Qh5 fxg6 b5 Ng5 a6"]
                ], titles: [
                    "… 1… c5 2. Qh5 h3 3. Nbd7 Qh5 4. d6 O-O",
                    "… 2… h3 3. Nbd7 Qh5 4. fxg6 b5 5. Ng5 a6"
                ]},
            {tag: "room 24, 3 lines from ply 0", room: 24, lines: [
                    [0, "Bb3 Qxd8+ O-O Bb5 Re1 Nf3 Ng5 Nbd7 Nbxd2 Nc6 h3"],
                    [0, "Bb3 Bb5 O-O Qxd8+ Re1 Nf3 Ng5 Nbd7 Nbxd2 Nc6 h3"],
                    [0, "Bb3 Bb5 O-O Qxd8+ Re1 Nf3 Ng5 Nbd7 Nbxd2 Nc6 b5"]
                ], titles: [
                    "1. Bb3 Qxd8+ … 6. h3",
                    "1. Bb3 Bb5 … 6. h3",
                    "… 5. Nbxd2 Nc6 6. b5"
                ]},
            {tag: "room 24, 3 lines from ply 0 and 3", room: 24, lines: [
                    [0, "e4 Nf3 Nf3 e5 Nf3 e4 e5 Nf3"],
                    [3, "e4 e4 e5 Nf3 Nf3 Nf3 Nf3 Nc6 Nc6 Nc6 e4 e5 e4"],
                    [3, "e5 Nf3 e4 e5 Nf3"]
                ], titles: [
                    "1. e4 … 3… e4 4. e5 Nf3",
                    "2… e4 3. e4 e5 4. Nf3 …",
                    "2… e5 3. Nf3 e4 4. e5 …"
                ]},
            {tag: "room 24, 4 lines from ply 0 and 6", room: 24, lines: [
                    [0, "e4 e4 e4 e5 d4 Nc6 Nf3 d4 d4 Nf3 e5 e5 Nf3 Nf3"],
                    [0, "e4 e4 e4 e5 d4 Nc6 Nf3 Nc6 Nc6 d5 e4 Nc6 d4 Nf3 d5 e4 e4 d4"],
                    [0, "e4 e4 e4 e5 d4 Nc6 Nf3 d4 d4 Nf3 e5 e5 Nf3 d5"],
                    [6, "Nf3 d4 d4 Nf3 e5 e5 Nf3 Nf3"]
                ], titles: [
                    "1. e4 … 6… e5 7. Nf3 Nf3",
                    "… 4… Nc6 5. Nc6 d5 …",
                    "… 6. e5 e5 7. Nf3 d5",
                    "4. Nf3 d4 … 7… Nf3"
                ]},
            {tag: "room 24, 4 lines from ply 17", room: 24, lines: [
                    [17, "b5 Re1 fxg6 Kh1 e4 b5 Ba4 e4 d4 Na5 Be7 b5 d6 Qxd8+ Kxd8 c3 d4"],
                    [17, "b5 Re1 fxg6 Kh1 Qh5 Nbxd2 Bb5 Kxd8 Kh1 O-O Be7 Rxe8+ d4"],
                    [17, "b5 Re1 fxg6 Kh1 e4 b5 Ba4 e4 d4 Na5 Re1 Re8 Nf6 g4"],
                    [17, "b5 Kh1 fxg6 Re1 e4 b5 Ba4 e4 d4 Na5 Be7 b5 d6 Qxd8+ Kxd8 c3 Qh5"]
                ], titles: [
                    "… 10. Re1 … 11… e4 … 14… Be7 …",
                    "… 11… Qh5 12. Nbxd2 …",
                    "… 14… Re1 15. Re8 Nf6 …",
                    "… 10. Kh1 fxg6 11. Re1 …"
                ]},
            {tag: "room 32, 4 lines from ply 20", room: 32, lines: [
                    [20, "Nf6 Nf6 c3 Nc6 Nc6 Bc2 Nf3 Re1 Nbd7 Ng5 Be7 e4 Re1 h3 e5"],
                    [20, "Nf6 Nf6 c3 Nc6 Nc6 Bc2 Nf3 c3 Nf3 Rxe8+"],
                    [20, "c3 Nf6 Nf6 Nc6 Nc6 Bc2 Nf3 Re1 Nbd7 Ng5 Be7 e4 Re1 h3 e5"],
                    [20, "Nf6 Nc6 c3 Nf6 Nc6 Bc2 Nf3 Re1 Nbd7 Ng5 Be7 e4 Re1 h3 e5"]
                ], titles: [
                    "11. Nf6 Nf6 12. c3 … 14… Re1 …",
                    "… 14. Nf3 c3 15. Nf3 Rxe8+",
                    "11. c3 Nf6 12. Nf6 Nc6 13. Nc6 …",
                    "11. Nf6 Nc6 … 17. Re1 h3 18. e5"
                ]},
            {tag: "room 32, 4 lines from ply 23 and 30", room: 32, lines: [
                    [23, "Nf3 d4 Nc6 e4 Nf3 e5 d5 Nc6 d4 Nc6 e5 d5 d5 Nf3 e4"],
                    [30, "d5 d4 Nc6 d5 Nf3 d4 d4 e4 Nc6 d4 Nf3 Nf3 Nc6 d5 d4"],
                    [30, "d5 d4 Nc6 d5 Nf3 d4 d4 e5 Nf3 d5"],
                    [30, "Nc6 d4 d5 d5 Nf3 d4 d4 e4 Nc6 d4 Nf3 Nf3 Nc6 d5 d4"]
                ], titles: [
                    "12… Nf3 13. d4 Nc6 14. e4 Nf3 …",
                    "16. d5 d4 17. Nc6 d5 … 19… e4 …",
                    "… 18… d4 19. d4 e5 20. Nf3 d5",
                    "16. Nc6 d4 17. d5 d5 18. Nf3 …"
                ]}
        ]
    }

    function test_fittedLinesShowWhatTheyHaveRoomFor(data) {
        var rows = data.lines.map(function(line, i) {
            var ply = line[0]
            var fen = ply === 0 ? startFen
                : "4k3/8/8/8/8/8/8/4K3 " + (ply % 2 ? "b" : "w") + " - - 0 " + (Math.floor(ply / 2) + 1)
            var moves = line[1].split(" ")
            return {ply: ply, fen: fen, moves: moves, nodeIndex: i, label: VariationTree.numberedLine(fen, moves)}
        })
        var fits = function(text) { return text.length <= data.room }
        compare(rows.map(function(row) { return VariationTree.fittedLine(row, rows, fits) }), data.titles)
    }

    // Each title holds, for every other row, a move that row does not play at
    // that ply, so any two rows read apart by their titles alone. A line wholly
    // inside another (a saved line at a later move) is excused from that one,
    // which reads apart from it instead. Trees as in the fuzz above, other
    // seeds, one in three from six moves only; rooms from 10 to 48 characters.
    function test_eachTitleHoldsAMoveNoOtherRowPlaysThere() {
        var pool = ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6", "Ba4", "Nf6", "O-O", "Be7", "Re1", "b5", "Bb3",
                    "d6", "c3", "h3", "Nb8", "d4", "Nbd7", "Bb7", "Re8", "Na5", "Bc2", "c5", "Qxd8+", "Kxd8",
                    "exd8=Q+", "O-O-O#", "Nbxd2", "Rxe8+", "Bxf7+", "Kh1", "g4", "Qh5", "fxg6", "Ng5"]
        var few = ["e4", "e5", "Nf3", "Nc6", "d4", "d5"]
        var sans = pool, seed = 0
        function rand(n) {
            seed = (seed + 0x6D2B79F5) | 0
            var t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
            t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
            return Math.floor(((t ^ (t >>> 14)) >>> 0) / 4294967296 * n)
        }
        function fenAt(ply) {
            return ply === 0 ? startFen
                : "4k3/8/8/8/8/8/8/4K3 " + (ply % 2 ? "b" : "w") + " - - 0 " + (Math.floor(ply / 2) + 1)
        }
        function randomLine(length) {
            var line = []
            for (var i = 0; i < length; ++i) line.push(sans[rand(sans.length)])
            return line
        }
        function addLine(nodes, line) {
            var parent = null
            line.forEach(function(san) {
                var at = nodes.findIndex(function(each) { return each.parent === parent && each.san === san })
                if (at < 0) {
                    nodes.push(node(parent, san))
                    at = nodes.length - 1
                }
                parent = at
            })
        }
        function tree(ply, goesOn) {
            var nodes = []
            var trunk = randomLine(rand(20))
            for (var b = 1 + rand(4); b > 0; --b)
                addLine(nodes, trunk.slice(0, rand(trunk.length + 1)).concat(randomLine(1 + rand(10))))
            var made = VariationTree.tipRows({ply: ply, fen: fenAt(ply), nodes: nodes})
            for (var s = rand(3); s > 0; --s) {
                var swapped = made[rand(made.length)].moves.slice()
                if (swapped.length < 4) continue
                var k = rand(2)
                var first = swapped[k]
                swapped[k] = swapped[k + 2]
                swapped[k + 2] = first
                addLine(nodes, swapped)
                if (rand(2)) addLine(nodes, swapped.slice(0, -1).concat(randomLine(1)))
            }
            if (goesOn && goesOn.length > 1) addLine(nodes, goesOn)
            return {ply: ply, fen: fenAt(ply), nodes: nodes}
        }
        // The plies and moves a title shows, read from its move numbers.
        function shown(title) {
            var pairs = [], ply = -1
            for (var word of title.split(" ")) {
                var number = /^(\d+)(\.|…)$/.exec(word)
                if (word === "…") continue
                if (number) ply = (Number(number[1]) - 1) * 2 + (number[2] === "…" ? 1 : 0)
                else pairs.push({ply: ply++, san: word})
            }
            return pairs
        }
        function plays(other, ply, san) {
            var j = ply - other.ply
            return j >= 0 && j < other.moves.length && other.moves[j] === san
        }
        var titlesSeen = 0, excused = 0
        for (var round = 1; round <= 6; ++round) {
            seed = round * 7919
            sans = round % 3 === 0 ? few : pool
            for (var t = 0; t < 40; ++t) {
                var linesPly = rand(3) ? 0 : rand(30)
                var lines = VariationTree.tipRows(tree(linesPly)).map(function(row) {
                    return Object.assign({ply: linesPly}, row)
                })
                var positions = []
                for (var e = rand(4); e > 0; --e) {
                    var ply = linesPly + 1 + rand(12)
                    if (positions.some(function(each) { return each.ply === ply })) continue
                    var source = lines[rand(lines.length)]
                    positions.push(tree(ply, source.moves.slice(ply - linesPly)))
                }
                var rows = lines.concat(VariationTree.savedRows({positions: positions}))
                for (var room of [10, 12, 16, 20, 24, 32, 40, 48]) {
                    var fits = function(text) { return text.length <= room }
                    rows.forEach(function(row) {
                        var title = VariationTree.fittedLine(row, rows, fits)
                        var pairs = shown(title)
                        rows.forEach(function(other) {
                            if (other === row) return
                            var inside = row.moves.every(function(san, m) { return plays(other, row.ply + m, san) })
                            if (inside) {
                                excused++
                                return
                            }
                            verify(pairs.some(function(pair) { return !plays(other, pair.ply, pair.san) }),
                                   "seed " + round + " tree " + t + " room " + room + ": " + title + " for "
                                   + row.label + " reads like " + other.label)
                        })
                        titlesSeen++
                    })
                }
            }
        }
        verify(titlesSeen > 15000, titlesSeen + " titles")
        verify(excused > 0, "no row lay wholly inside another")
    }
}

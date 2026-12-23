.pragma library

// Match the backend's single-packet snapshot budget. FEN and SAN are ASCII.
var maximumSavedBytes = 96 * 1024

function forArchive(variations, fens) {
    return {positions: variations.positions.filter(function(position) {
        return fens[position.ply] === position.fen
    })}
}

function position(variations, ply, fen) {
    return variations.positions.find(function(entry) {
        return entry.ply === ply && entry.fen === fen
    }) || {ply: ply, fen: fen, nodes: []}
}

function addMove(variations, root, parent, san, fen) {
    var existing = root.nodes.findIndex(function(node) {
        return node.parent === parent && node.san === san && node.fen === fen
    })
    if (existing >= 0) return {variations: variations, nodeIndex: existing}

    var updated = {ply: root.ply, fen: root.fen,
                   nodes: root.nodes.concat([{parent: parent, san: san, fen: fen}])}
    var positions = variations.positions.slice()
    var index = positions.findIndex(function(entry) {
        return entry.ply === root.ply && entry.fen === root.fen
    })
    if (index < 0) positions.push(updated)
    else positions[index] = updated
    return {variations: {positions: positions}, nodeIndex: root.nodes.length}
}

function moveKey(parent, node) {
    return JSON.stringify([parent, node.san, node.fen])
}

function mergeSavedNodes(localNodes, savedNodes) {
    var nodes = localNodes.slice()
    var indices = new Map()
    nodes.forEach(function(node, index) {
        indices.set(moveKey(node.parent, node), index)
    })
    var savedIndices = []
    savedNodes.forEach(function(node) {
        var parent = node.parent === null ? null : savedIndices[node.parent]
        var key = moveKey(parent, node)
        var index = indices.get(key)
        if (index === undefined) {
            index = nodes.length
            nodes.push({parent: parent, san: node.san, fen: node.fen})
            indices.set(key, index)
        }
        savedIndices.push(index)
    })
    return nodes
}

function unsavedPositions(variations, saved) {
    // Whole snapshots retain unrelated saved roots. Tracking edits by move
    // would require rebuilding their parent chains whenever a save completes.
    return {positions: variations.positions.filter(function(entry) {
        var known = position(saved, entry.ply, entry.fen)
        return entry !== known && mergeSavedNodes(known.nodes, entry.nodes).length > known.nodes.length
    })}
}

// The saved moves of the positions a draft keeps, so a later visit that
// cannot read the saved variations still knows which of its lines are saved.
function savedPart(variations, saved) {
    return {positions: saved.positions.filter(function(entry) {
        return variations.positions.some(function(kept) {
            return kept.ply === entry.ply && kept.fen === entry.fen
        })
    })}
}

// Whether the line from root to nodeIndex is in saved, move for move.
function containsLine(saved, root, nodeIndex) {
    var steps = []
    for (var index = nodeIndex; index !== null; index = root.nodes[index].parent) {
        // A binding can read a node index from before the tree changed.
        if (!root.nodes[index]) return false
        steps.unshift(root.nodes[index])
    }
    var known = position(saved, root.ply, root.fen)
    var parent = null
    return steps.every(function(step) {
        var found = known.nodes.findIndex(function(node) {
            return node.parent === parent && node.san === step.san && node.fen === step.fen
        })
        parent = found
        return found >= 0
    })
}

function mergeSaved(local, saved) {
    if (local.positions.length === 0) return saved

    // Replacing loses unsaved moves. Starting from saved indices can change the selected line.
    var positions = local.positions.slice()
    saved.positions.forEach(function(entry) {
        var index = positions.findIndex(function(position) {
            return position.ply === entry.ply && position.fen === entry.fen
        })
        if (index < 0) {
            positions.push(entry)
        } else {
            positions[index] = {ply: entry.ply, fen: entry.fen,
                                nodes: mergeSavedNodes(positions[index].nodes, entry.nodes)}
        }
    })
    return {positions: positions}
}

function line(root, nodeIndex, baseFen) {
    var moves = []
    var fens = []
    while (nodeIndex !== null) {
        var node = root.nodes[nodeIndex]
        moves.push(node.san)
        fens.push(node.fen)
        nodeIndex = node.parent
    }
    fens.push(baseFen)
    return {moves: moves.reverse(), fens: fens.reverse()}
}

// Number moves from the root's own FEN fields, like the score sheet. Counting
// from 1 mislabels custom starts and roots later in the game.
function numberedLine(rootFen, moves, firstPly) {
    var fields = String(rootFen).trim().split(/\s+/)
    var number = parseInt(fields[5], 10) || 1
    var offset = (firstPly || 0) + (fields[1] === "b" ? 1 : 0)
    return moves.map(function(san, index) {
        var ply = offset + index
        var moveNumber = number + Math.floor(ply / 2)
        var prefix = ply % 2 === 0 ? moveNumber + ". " : index === 0 ? moveNumber + "… " : ""
        return prefix + san
    }).join(" ")
}

// Score-sheet numbering from the root FEN: "7… O-O 8. c3".
function notation(moves, fen) {
    return numberedLine(fen || "", moves)
}

function tips(root) {
    var parents = new Set(root.nodes.map(function(node) { return node.parent }))
    var rows = []
    for (var index = 0; index < root.nodes.length; index++) {
        if (parents.has(index)) continue
        var moves = line(root, index, root.fen).moves
        rows.push({nodeIndex: index, label: numberedLine(root.fen, moves)})
    }
    return rows
}

// Every saved line in game order, so branches away from the displayed move stay reachable.
function savedLines(variations) {
    return variations.positions.slice().sort(function(a, b) { return a.ply - b.ply })
        .reduce(function(rows, root) {
            return rows.concat(tips(root).map(function(tip) {
                return {ply: root.ply, nodeIndex: tip.nodeIndex, label: tip.label}
            }))
        }, [])
}

// tips() and savedLines() with each line's moves and its root's FEN, for a
// chooser that fits a long line to its row (fittedLine).
function tipRows(root) {
    return tips(root).map(function(tip) {
        return {nodeIndex: tip.nodeIndex, label: tip.label, fen: root.fen,
                moves: line(root, tip.nodeIndex, root.fen).moves}
    })
}

function savedRows(variations) {
    return variations.positions.slice().sort(function(a, b) { return a.ply - b.ply })
        .reduce(function(rows, root) {
            return rows.concat(tipRows(root).map(function(tip) {
                return {ply: root.ply, nodeIndex: tip.nodeIndex, label: tip.label,
                        fen: tip.fen, moves: tip.moves}
            }))
        }, [])
}

// The rows that play each move at each ply ("<ply> <san>"), counting a
// row's ply as that of its root position (0 when it has none).
function movesAt(rows) {
    var index = {}
    rows.forEach(function(row) {
        if (!row.moves) return
        var base = row.ply || 0
        row.moves.forEach(function(san, i) {
            var key = (base + i) + " " + san
            if (!index[key]) index[key] = []
            index[key].push(row)
        })
    })
    return index
}

// A row's line in the room fits() allows, among the rows a chooser shows.
// Lines from one root share their first moves, so cutting each at the end
// can leave two rows reading alike. Whole where it fits; otherwise from the
// move where it leaves the other lines of its position ("… 15. Re1 b5"),
// with as many earlier moves as fit, and cut after a whole move (" …") if
// even that is too long. What it shows always holds a move no other row
// plays at that ply, so lines that meet again after other moves (another
// move order, or a line saved at a later move) still read apart: from
// before they met, or else with the line's first moves in front
// ("1. d4 … 7. O-O Nc6"). A row without moves keeps its label.
// index: movesAt(rows), when already made.
function fittedLine(row, rows, fits, index) {
    var moves = row.moves
    if (!moves || moves.length === 0 || fits(row.label)) return row.label
    index = index || movesAt(rows)
    var count = moves.length
    var base = row.ply || 0
    function playing(i) {
        return (index[(base + i) + " " + moves[i]] || []).filter(function(other) {
            return !(other.nodeIndex === row.nodeIndex && other.ply === row.ply && other.fen === row.fen)
        })
    }
    function agrees(other, i) {
        var j = base + i - (other.ply || 0)
        return j >= 0 && j < other.moves.length && other.moves[j] === moves[i]
    }
    function numbered(from, to) {
        return numberedLine(row.fen, moves.slice(from, to), from)
    }
    // Past the first moves it shares with the lines of its own position.
    var split = 0
    playing(0).forEach(function(other) {
        if (other.fen !== row.fen || other.ply !== row.ply) return
        var shared = 1
        while (shared < count && agrees(other, shared)) shared++
        split = Math.max(split, shared)
    })
    split = Math.min(split, count - 1)
    // Rows that end the same way, with the last and first moves where each
    // differs. (A row wholly inside another leaves that one to show more.)
    var sameEnd = []
    playing(count - 1).forEach(function(other) {
        var last = count - 1
        while (last >= 0 && agrees(other, last)) last--
        if (last < 0) return
        var first = 0
        while (agrees(other, first)) first++
        sameEnd.push({last: last, first: first})
    })
    var latest = sameEnd.reduce(function(at, other) { return Math.min(at, other.last) }, count - 1)
    // The earliest start in [low, high] whose text fits (shorter as the start
    // moves on), or -1.
    function earliest(low, high, text) {
        if (low > high || !fits(text(high))) return -1
        while (low < high) {
            var middle = (low + high) >> 1
            if (fits(text(middle))) high = middle
            else low = middle + 1
        }
        return low
    }
    // 1. The end, from a move before every row that ends the same way parts.
    function tail(from) { return "… " + numbered(from, count) }
    var from = earliest(1, Math.min(split, latest), tail)
    if (from >= 0) return tail(from)
    // 2. The end from later on, after the first moves that tell those rows
    // apart (and the move where it parts, when the end starts past it).
    function headOf(from) {
        var head = sameEnd.reduce(function(to, other) {
            return other.last < from ? Math.max(to, other.first + 1) : to
        }, 0)
        if (head > 0 && from > split) head = Math.max(head, split + 1)
        return head < from ? head : 0
    }
    function headed(from) {
        var head = headOf(from)
        return head > 0 ? numbered(0, head) + " … " + numbered(from, count) : null
    }
    // The head grows as the end starts past where another row parts, or past
    // the move where this one parts, so the text is shorter as the start
    // moves on only between those points: search each stretch. A later
    // stretch's longer head can show more moves in fewer characters, so of
    // the starts that fit take the one that shows the most (the earliest of
    // those that tie).
    var stops = [Math.max(1, latest + 1)]
    sameEnd.map(function(other) { return other.last + 1 }).concat([split + 1]).forEach(function(at) {
        if (at > stops[0] && at < count && stops.indexOf(at) < 0) stops.push(at)
    })
    stops.sort(function(a, b) { return a - b })
    from = -1
    var headedMoves = 0
    for (var stretch = 0; stretch < stops.length; stretch++) {
        var found = earliest(stops[stretch], stretch + 1 < stops.length ? stops[stretch + 1] - 1 : count - 1,
            function(at) { return headed(at) || row.label })
        if (found >= 0 && headed(found) && headOf(found) + count - found > headedMoves) {
            from = found
            headedMoves = headOf(found) + count - found
        }
    }
    // 3. From before they part, cut after a whole move once past every row
    // that plays the same moves from there. Of this and 2., the one that
    // shows more moves.
    var start = Math.min(split, latest)
    var lead = start > 0 ? "… " : ""
    function cut(end) { return lead + numbered(start, end) + " …" }
    var reach = start + 1
    playing(start).forEach(function(other) {
        var i = start
        while (i < count && agrees(other, i)) i++
        if (i < count) reach = Math.max(reach, i + 1)
    })
    var shortest = -1
    if (reach < count && fits(cut(reach))) {
        var longest = count - 1
        shortest = reach
        while (shortest < longest) {
            var end = (shortest + longest + 1) >> 1
            if (fits(cut(end))) shortest = end
            else longest = end - 1
        }
    }
    if (from >= 0 && headedMoves >= shortest - start) return headed(from)
    if (shortest >= 0) return cut(shortest)
    // 4. Single moves, apart: where it parts, then for each row still
    // reading the same a move that row does not play there (the earliest
    // that tells most of them apart), with the first moves or later ones
    // around them where they fit ("1. Bb5 O-O … 7. bxa4 …").
    var near = []
    for (var i = 0; i < count; i++) {
        playing(i).forEach(function(other) {
            if (near.indexOf(other) < 0) near.push(other)
        })
    }
    near = near.filter(function(other) {
        for (var at = 0; at < count; at++) {
            if (!agrees(other, at)) return true
        }
        return false
    })
    var shown = [start]
    function readsApart(other) {
        return shown.some(function(at) { return !agrees(other, at) })
    }
    var left = near.filter(function(other) { return !readsApart(other) })
    while (left.length > 0) {
        var best = -1, most = 0
        left.forEach(function(other) {
            for (var at = 0; at < count; at++) {
                if (agrees(other, at)) continue
                var apart = left.filter(function(each) { return !agrees(each, at) }).length
                if (apart > most || (apart === most && at < best)) { best = at; most = apart }
                break
            }
        })
        shown.push(best)
        left = left.filter(function(other) { return !readsApart(other) })
    }
    shown.sort(function(a, b) { return a - b })
    var runs = []
    shown.forEach(function(at) {
        var run = runs[runs.length - 1]
        if (run && run[1] >= at) run[1] = Math.max(run[1], at + 1)
        else runs.push([at, at + 1])
    })
    // Runs that meet read as one: " … " stands only for moves left out.
    function joined(runs) {
        return runs.reduce(function(all, run) {
            var last = all[all.length - 1]
            if (last && last[1] >= run[0]) last[1] = Math.max(last[1], run[1])
            else all.push([run[0], run[1]])
            return all
        }, [])
    }
    function spaced(runs) {
        runs = joined(runs)
        var last = runs[runs.length - 1]
        return (runs[0][0] > 0 ? "… " : "") + runs.map(function(run) {
            return numbered(run[0], run[1])
        }).join(" … ") + (last[1] < count ? " …" : "")
    }
    // The first moves ahead of an early run.
    if (runs[0][0] > 0) {
        var withHead = [[0, runs[0][1]]].concat(runs.slice(1))
        if (fits(spaced(withHead))) runs = joined(withHead)
    }
    // Each run reaches as far on as fits: the last one toward the end, then
    // each earlier one toward the next, joining it where the moves between
    // fit ("11. c4 c6 12. cxb5 axb5 … 14. Bg5 b4", not "11. c4 … 14. Bg5 b4").
    function widen(at, limit) {
        var run = runs[at]
        var low = run[1], high = limit
        if (at + 1 < runs.length) {
            run[1] = limit
            if (fits(spaced(runs))) { runs = joined(runs); return }
            high = limit - 1
        }
        while (low < high) {
            var to = (low + high + 1) >> 1
            run[1] = to
            if (fits(spaced(runs))) low = to
            else high = to - 1
        }
        run[1] = low
    }
    widen(runs.length - 1, count)
    for (var at = 0; at < runs.length - 1; at++) {
        var before = runs.length
        widen(at, runs[at + 1][0])
        if (runs.length < before) at--
    }
    return spaced(runs)
}

// The earliest child, as Lichess follows children[0]. Parents precede
// children, so array order is the order in which branches were added.
function firstChild(root, nodeIndex) {
    return root.nodes.findIndex(function(node) { return node.parent === nodeIndex })
}

function removedNodes(root, nodeIndex) {
    var removed = []
    root.nodes.forEach(function(node, index) {
        removed.push(index === nodeIndex || (node.parent !== null && removed[node.parent]))
    })
    return removed
}

function subtreeSize(root, nodeIndex) {
    return removedNodes(root, nodeIndex).filter(function(removed) { return removed }).length
}

// Whole-snapshot saves drop omitted nodes, so deleting needs no backend operation.
// Remapped parents still precede their children, as the backend requires.
function removeNode(variations, root, nodeIndex) {
    var removed = removedNodes(root, nodeIndex)
    var remap = []
    var nodes = []
    root.nodes.forEach(function(node, index) {
        if (removed[index]) {
            remap.push(null)
            return
        }
        remap.push(nodes.length)
        nodes.push({parent: node.parent === null ? null : remap[node.parent], san: node.san, fen: node.fen})
    })
    var positions = []
    variations.positions.forEach(function(entry) {
        if (entry.ply !== root.ply || entry.fen !== root.fen) positions.push(entry)
        else if (nodes.length > 0) positions.push({ply: root.ply, fen: root.fen, nodes: nodes})
    })
    return {variations: {positions: positions}, remap: remap}
}

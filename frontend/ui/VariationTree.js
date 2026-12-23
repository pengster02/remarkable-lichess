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

// A row's line in the room fits() allows. Lines from one root share their
// first moves, so cutting each at the end can leave two rows reading alike.
// Whole where it fits; otherwise from the move where it leaves the other
// rows' lines ("… 15. Re1 b5"), with as many earlier moves as fit, and cut
// after a whole move (" …") if even that is too long. A row without moves
// keeps its label.
function fittedLine(row, rows, fits) {
    var moves = row.moves
    if (!moves || moves.length === 0 || fits(row.label)) return row.label
    var split = 0
    rows.forEach(function(other) {
        // A Repeater's modelData is a copy, so a row is known by its node.
        if (other.nodeIndex === row.nodeIndex || !other.moves || other.fen !== row.fen ||
            other.ply !== row.ply) return
        var shared = 0
        while (shared < moves.length && shared < other.moves.length && moves[shared] === other.moves[shared])
            shared++
        split = Math.max(split, shared)
    })
    split = Math.min(split, moves.length - 1)
    for (var start = 1; start <= split; start++) {
        var tail = "… " + numberedLine(row.fen, moves.slice(start), start)
        if (fits(tail)) return tail
    }
    var lead = split > 0 ? "… " : ""
    for (var end = moves.length - 1; end > split + 1; end--) {
        var cut = lead + numberedLine(row.fen, moves.slice(split, end), split) + " …"
        if (fits(cut)) return cut
    }
    return lead + numberedLine(row.fen, moves.slice(split, split + 1), split) +
        (moves.length > split + 1 ? " …" : "")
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

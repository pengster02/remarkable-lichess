.pragma library

// Premove targets for standard chess. Piece geometry follows chessground's
// premove.ts (lichess mobile ships the same as premovesOf): other pieces are
// ignored because the opponent moves first, and BoardScreen rechecks the exact
// move against the new legal moves when the premove fires. Chess960 castling
// is left out because live play accepts only Standard and From Position.
//
// `pieces` maps square names to FEN letters (BoardScreen.pieceMap) and
// `castling` is the FEN castling field ("KQkq", "-").

function coords(square) {
    return {x: square.charCodeAt(0) - 97, y: square.charCodeAt(1) - 49}
}

function squareName(x, y) {
    return String.fromCharCode(97 + x) + (y + 1)
}

function isWhite(piece) {
    return piece === piece.toUpperCase()
}

// No piece strictly between a and b (on a shared line) that `blocks`.
function clearBetween(pieces, a, b, blocks) {
    var sx = Math.sign(b.x - a.x)
    var sy = Math.sign(b.y - a.y)
    for (var x = a.x + sx, y = a.y + sy; x !== b.x || y !== b.y; x += sx, y += sy) {
        var piece = pieces[squareName(x, y)]
        if (piece && blocks(piece)) return false
    }
    return true
}

function reaches(piece, a, b) {
    var dx = Math.abs(a.x - b.x)
    var dy = Math.abs(a.y - b.y)
    switch (piece.toLowerCase()) {
    case "p":
        var step = isWhite(piece) ? 1 : -1
        if (dx === 1) return b.y === a.y + step
        // Double push only from the first two ranks, as chessground does.
        return dx === 0 && (b.y === a.y + step ||
            (b.y === a.y + 2 * step && (step > 0 ? a.y <= 1 : a.y >= 6)))
    case "n":
        return dx * dy === 2
    case "b":
        return dx === dy
    case "r":
        return dx === 0 || dy === 0
    case "q":
        return dx === dy || dx === 0 || dy === 0
    case "k":
        return Math.max(dx, dy) === 1
    }
    return false
}

// The rook square of a castling premove (king to c/g or onto its own a/h rook,
// chessground's rookCastle), else "". The FEN must keep that right, and an own
// piece between king and rook rules it out because it cannot leave before the
// premove fires (lila's ui/round premove.ts checks the same).
function castlingRook(pieces, castling, from, to) {
    var king = pieces[from]
    if (king !== "K" && king !== "k") return ""
    var white = king === "K"
    var rank = white ? "1" : "8"
    if (from !== "e" + rank || to.charAt(1) !== rank) return ""
    var file = to.charAt(0)
    var kingside = file === "g" || file === "h"
    if (!kingside && file !== "c" && file !== "a") return ""
    var rook = (kingside ? "h" : "a") + rank
    var right = kingside ? "K" : "Q"
    if (pieces[rook] !== (white ? "R" : "r") ||
            String(castling || "").indexOf(white ? right : right.toLowerCase()) === -1) return ""
    var ownPiece = function(piece) { return isWhite(piece) === white }
    return clearBetween(pieces, coords(from), coords(rook), ownPiece) ? rook : ""
}

// Whether the side not playing `white` attacks `square` now (lila's
// isDestControlledByEnemy).
function attackedByOpponent(pieces, square, white) {
    var target = coords(square)
    var anyPiece = function() { return true }
    for (var from in pieces) {
        var piece = pieces[from]
        if (isWhite(piece) === white) continue
        var a = coords(from)
        var dx = Math.abs(a.x - target.x)
        var dy = Math.abs(a.y - target.y)
        var role = piece.toLowerCase()
        if (role === "p") {
            if (dx === 1 && target.y === a.y + (white ? -1 : 1)) return true
        } else if (role === "n") {
            if (dx * dy === 2) return true
        } else if (role === "k") {
            if (Math.max(dx, dy) === 1) return true
        } else if ((dx === dy ? role !== "r" : (dx === 0 || dy === 0) && role !== "b") &&
                clearBetween(pieces, a, target, anyPiece)) {
            return true
        }
    }
    return false
}

function canPremove(pieces, castling, from, to) {
    var piece = pieces[from]
    if (!piece || from === to) return false
    var a = coords(from)
    var b = coords(to)
    if (b.x < 0 || b.x > 7 || b.y < 0 || b.y > 7) return false
    if (castlingRook(pieces, castling, from, to) !== "") return true
    var occupant = pieces[to]
    if (occupant && isWhite(occupant) === isWhite(piece)) {
        // Only an anticipated recapture, as on lichess. Pure geometry would
        // turn tapping another own piece into a premove instead of selecting
        // it, and a pawn push never captures.
        if ((piece === "P" || piece === "p") && a.x === b.x) return false
        if (!attackedByOpponent(pieces, to, isWhite(piece))) return false
    }
    return reaches(piece, a, b)
}

function premoveTargets(pieces, castling, from) {
    var out = []
    for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 8; x++) {
            var to = squareName(x, y)
            if (canPremove(pieces, castling, from, to)) out.push(to)
        }
    }
    return out
}

// King onto its own rook means castling (chessground's rookCastle). The
// backend lists castling as the king's two-square move, so translate before
// any legality check; an illegal castle then simply fails that check.
function castlingDestination(pieces, from, to) {
    var king = pieces[from]
    var rank = king === "K" ? "1" : (king === "k" ? "8" : "")
    if (!rank || from !== "e" + rank || pieces[to] !== (king === "K" ? "R" : "r")) return to
    if (to === "h" + rank) return "g" + rank
    if (to === "a" + rank) return "c" + rank
    return to
}

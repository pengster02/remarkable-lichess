.pragma library

// Premove targets for standard chess. Piece geometry follows chessground's
// premove.ts (lichess mobile ships the same as premovesOf): other pieces are
// ignored because the opponent moves first, and BoardScreen rechecks the exact
// move against the new legal moves when the premove fires.
//
// `pieces` maps square names to FEN letters (BoardScreen.pieceMap) and
// `castling` is the FEN castling field: "KQkq", "-", or X-FEN's file letters
// for a rook that is not the outermost on its side ("Bb"), as shakmaty writes
// it. `chess960` marks a Chess960 game, where Lichess takes every castle as
// king onto its own rook (scalachess Position.castle).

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

// Whether the castling field keeps the right to castle with the own rook on
// rookFile: its file letter, or K/Q when it is the outermost own rook on that
// side of the king (X-FEN).
function hasCastlingRight(pieces, castling, white, kingFile, rookFile) {
    var field = String(castling || "")
    if (field.indexOf(String.fromCharCode((white ? 65 : 97) + rookFile)) !== -1) return true
    var kingside = rookFile > kingFile
    var side = kingside ? "K" : "Q"
    if (field.indexOf(white ? side : side.toLowerCase()) === -1) return false
    var rook = white ? "R" : "r"
    var y = white ? 0 : 7
    for (var x = kingside ? 7 : 0; x !== rookFile; x += kingside ? -1 : 1) {
        if (pieces[squareName(x, y)] === rook) return false
    }
    return true
}

// The rook square of a castling premove, else "": the king onto its own rook
// (chessground's rookCastle), or outside Chess960 the king two squares from
// e1/e8 towards its a/h rook. The FEN must keep that rook's right, and an own
// piece on the way rules it out because it cannot leave before the premove
// fires (lila's ui/round premove.ts checks the same). The way is every square
// the king and the rook cross or land on, c/d or f/g as in standard chess.
function castlingRook(pieces, castling, from, to, chess960) {
    var king = pieces[from]
    if (king !== "K" && king !== "k") return ""
    var white = king === "K"
    var rank = white ? "1" : "8"
    var ownRook = white ? "R" : "r"
    if (from === to || from.charAt(1) !== rank || to.charAt(1) !== rank) return ""
    var rook = to
    if (pieces[to] !== ownRook) {
        var file = to.charAt(0)
        if (chess960 || from.charAt(0) !== "e" || (file !== "g" && file !== "c")) return ""
        rook = (file === "g" ? "h" : "a") + rank
        if (pieces[rook] !== ownRook) return ""
    }
    var kingFile = coords(from).x
    var rookFile = coords(rook).x
    if (!hasCastlingRight(pieces, castling, white, kingFile, rookFile)) return ""
    var kingside = rookFile > kingFile
    var kingTo = kingside ? 6 : 2
    var rookTo = kingside ? 5 : 3
    var y = white ? 0 : 7
    for (var x = Math.min(kingFile, rookFile, kingTo, rookTo);
            x <= Math.max(kingFile, rookFile, kingTo, rookTo); x++) {
        var piece = x === kingFile || x === rookFile ? "" : pieces[squareName(x, y)]
        if (piece && isWhite(piece) === white) return ""
    }
    return rook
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

function canPremove(pieces, castling, from, to, chess960) {
    var piece = pieces[from]
    if (!piece || from === to) return false
    var a = coords(from)
    var b = coords(to)
    if (b.x < 0 || b.x > 7 || b.y < 0 || b.y > 7) return false
    if (castlingRook(pieces, castling, from, to, chess960) !== "") return true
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

function premoveTargets(pieces, castling, from, chess960) {
    var out = []
    for (var y = 0; y < 8; y++) {
        for (var x = 0; x < 8; x++) {
            var to = squareName(x, y)
            if (canPremove(pieces, castling, from, to, chess960)) out.push(to)
        }
    }
    return out
}

// The square a castle with the king onto its own rook is sent as. Outside
// Chess960 the backend lists a castle from e1/e8 with an a/h rook as the
// king's two-square move, as Lichess's UciDump writes it, so translate before
// any legality check; an illegal castle then simply fails that check. Any
// other castle, and every castle in Chess960, is king onto rook already.
function castlingDestination(pieces, from, to, chess960) {
    var king = pieces[from]
    var rank = king === "K" ? "1" : (king === "k" ? "8" : "")
    if (chess960 || !rank || from !== "e" + rank || pieces[to] !== (king === "K" ? "R" : "r")) return to
    if (to === "h" + rank) return "g" + rank
    if (to === "a" + rank) return "c" + rank
    return to
}

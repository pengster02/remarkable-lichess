import QtQuick 2.5

QtObject {
    function formatCorrespondenceClock(remainingMs) {
        if (remainingMs === 0) return "0m"
        var minutes = Math.floor(remainingMs / 60000)
        if (minutes === 0) return "<1m"
        var hours = Math.floor(minutes / 60)
        if (hours >= 24) return Math.floor(hours / 24) + "d " + hours % 24 + "h"
        if (hours > 0) return hours + "h " + minutes % 60 + "m"
        return minutes + "m"
    }

    function nextCorrespondenceTickMs(remainingMs) {
        // Wake at the next visible label change. Minute polling drifts,
        // while a seconds timer wakes continuously for multi-day clocks.
        var unit = remainingMs >= 86400000 ? 3600000 : 60000
        return remainingMs < 60000 ? Math.ceil(remainingMs / 1000) * 1000
            : (Math.floor((remainingMs % unit) / 1000) + 1) * 1000
    }

    function sideToMove(fen) {
        return fen.split(" ")[1] === "b" ? "black" : "white"
    }

    // SAN already carries check and mate. Attack generation would duplicate
    // the chess engine, and a separate flag per ply would duplicate this data.
    function moveGivesCheck(san) {
        return typeof san === "string" && /[+#]$/.test(san)
    }

    function kingSquare(pieces, side) {
        var king = side === "white" ? "K" : "k"
        for (var square in pieces) {
            if (pieces[square] === king) return square
        }
        return ""
    }

    function changedPiecesForSide(pieces, other, white) {
        var squares = []
        for (var square in pieces) {
            var piece = pieces[square]
            if (piece !== other[square] && (piece === piece.toUpperCase()) === white) {
                squares.push(square)
            }
        }
        return squares
    }

    // The squares Lichess marks for the move between two positions. A castle
    // is marked by the squares its UCI names, as the backend's last move
    // names them: the king's two squares for one off e1/e8 with the a- or
    // h-file rook outside Chess960, else the king's square and its rook's,
    // the only form Chess960 writes a castle in (g1h1 when the king stays
    // on g1 and the rook goes to f1).
    function moveEndpoints(previousFen, previousPieces, pieces, chess960) {
        if (!previousFen) return []
        // The validated positions identify the mover even on older packets. Wire coordinates grow the history, and SAN special cases duplicate notation rules.
        var white = sideToMove(previousFen) === "white"
        var origins = changedPiecesForSide(previousPieces, pieces, white)
        var destinations = changedPiecesForSide(pieces, previousPieces, white)
        var castle = castleSquares(previousPieces, pieces, white, origins, destinations)
        if (castle !== null) {
            return !chess960 && castle.kingFrom.charAt(0) === "e" && "ah".indexOf(castle.rookFrom.charAt(0)) !== -1
                ? [castle.kingFrom, castle.kingTo] : [castle.kingFrom, castle.rookFrom]
        }
        if (origins.length === 1 && destinations.length === 1) {
            return [origins[0], destinations[0]]
        }
        return []
    }

    // The king's squares and its rook's starting square when the move was a
    // castle, else null. A castle is the one move that changes two of the
    // mover's pieces, but in Chess960 one of them may already stand where it
    // ends: then only the rook moves, over its own king (no rook move can),
    // or only the king, toward its rook (no king step beside it can). Every
    // castle leaves the king on g and the rook from the h side on f, or the
    // king on c and the rook from the a side on d, so plies read at once
    // that leave them anywhere else are no castle.
    function castleSquares(previousPieces, pieces, white, origins, destinations) {
        var rank = white ? "1" : "8"
        var rook = white ? "R" : "r"
        var kingFrom = kingSquare(previousPieces, white ? "white" : "black")
        var kingTo = kingSquare(pieces, white ? "white" : "black")
        if (kingFrom.charAt(1) !== rank || kingTo.charAt(1) !== rank) return null
        var kingside = kingTo.charAt(0) === "g"
        if (!kingside && kingTo.charAt(0) !== "c") return null
        var rookEnd = (kingside ? "f" : "d") + rank
        var file = function(square) { return square.charCodeAt(0) }
        if (origins.length === 2 && destinations.length === 2) {
            var rookFrom = origins.find(function(square) { return previousPieces[square] === rook })
            var rookTo = destinations.find(function(square) { return pieces[square] === rook })
            return rookFrom && rookTo === rookEnd && rookFrom.charAt(1) === rank &&
                origins.indexOf(kingFrom) !== -1 && (file(rookFrom) > file(kingFrom)) === kingside
                ? {kingFrom: kingFrom, kingTo: kingTo, rookFrom: rookFrom} : null
        }
        if (origins.length !== 1 || destinations.length !== 1) return null
        var from = origins[0]
        var to = destinations[0]
        if (from === kingFrom && to === kingTo) {
            return (file(to) > file(from)) === kingside && pieces[rookEnd] === rook
                ? {kingFrom: kingFrom, kingTo: kingTo, rookFrom: rookEnd} : null
        }
        var crossesKing = (file(kingFrom) - file(from)) * (file(kingFrom) - file(to)) < 0
        return previousPieces[from] === rook && to === rookEnd && pieces[to] === rook &&
            from.charAt(1) === rank && kingFrom === kingTo && crossesKing
            ? {kingFrom: kingFrom, kingTo: kingTo, rookFrom: from} : null
    }

    function humanizeIdentifier(value) {
        if (value === null || value === undefined || String(value).length === 0) return "Unknown"
        var text = String(value)
        if (text.indexOf(" ") !== -1) return text
        text = text.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[_-]+/g, " ")
        return text.charAt(0).toUpperCase() + text.slice(1)
    }

    function verifiedSide(side) {
        return side === "white" || side === "black" ? side : null
    }

    function boardInitialFen(msg) {
        if (msg.type !== "BoardState") return null
        var positions = msg.position_history
        if (positions != null) return typeof positions[0] === "string" && positions[0] ? positions[0] : null
        return omittedBoardHistoryStart(msg)
    }

    function omittedBoardHistoryStart(msg) {
        return typeof msg.omitted_history_initial_fen === "string" && msg.omitted_history_initial_fen
            ? msg.omitted_history_initial_fen : null
    }

    function terminalBoardLineHash(msg) {
        return msg.type === "BoardState" && msg.outcome && typeof msg.terminal_line_hash === "string"
            ? msg.terminal_line_hash : null
    }

    function hasFullBoardHistory(msg) {
        return Array.isArray(msg.position_history) && Array.isArray(msg.move_history) &&
            !!boardInitialFen(msg) && msg.position_history.length === msg.move_history.length + 1 &&
            msg.position_history[msg.move_history.length] === msg.fen
    }

    function extendsBoardHistory(positionId, fen, msg) {
        if (msg.position_history != null || msg.move_history != null ||
                !Number.isInteger(positionId) || !Number.isInteger(msg.position_id)) return false
        if (msg.appended_move == null) return positionId === msg.position_id && fen === msg.fen
        return typeof msg.appended_move === "string" && !!msg.appended_move &&
            typeof msg.fen === "string" && !!msg.fen && msg.fen !== fen && msg.position_id > positionId &&
            (msg.previous_position_id == null ? msg.position_id === positionId + 1 : msg.previous_position_id === positionId)
    }

    function boardHistoryAfter(previous, msg) {
        if (hasFullBoardHistory(msg)) return {
            game_id: msg.game_id, position_id: msg.position_id, fen: msg.fen,
            position_history: msg.position_history, move_history: msg.move_history,
            capture_history: msg.capture_history || null,
            initial_in_check: typeof msg.initial_in_check === "boolean" ? msg.initial_in_check :
                msg.move_history.length === 0 && msg.in_check === true
        }
        if (!previous || previous.game_id !== msg.game_id ||
                !extendsBoardHistory(previous.position_id, previous.fen, msg)) return null
        if (msg.appended_move == null) return previous
        var captures = previous.capture_history
        if (captures !== null && typeof msg.appended_capture === "string") {
            captures = captures.concat([{ply: previous.move_history.length + 1, piece: msg.appended_capture}])
        }
        return Object.assign({}, previous, {
            position_id: msg.position_id, fen: msg.fen,
            position_history: previous.position_history.concat([msg.fen]),
            move_history: previous.move_history.concat([msg.appended_move]), capture_history: captures
        })
    }

    function resultForSide(result, side) {
        if ((result === "white" || result === "black") && verifiedSide(side))
            return result === side ? "win" : "loss"
        return result || ""
    }

    function resultLabel(result) {
        if (result === "win") return "Win"
        if (result === "loss") return "Loss"
        if (result === "draw") return "Draw"
        if (result === "white") return "White won"
        if (result === "black") return "Black won"
        return terminationLabel(result)
    }

    function archiveTerminationLabel(result, termination) {
        if (!termination) return ""
        var label = terminationLabel(termination)
        return (result === "aborted" || result === "draw") && label === resultLabel(result) ? "" : label
    }

    function archiveDetailsFields(details) {
        if (!details) return null
        var fields = {}
        for (var key of ["variant", "speed", "opening_name"]) {
            var value = details[key]
            if (typeof value === "string" && value.trim()) fields[key] = value
        }
        var date = details.created_at_ms
        if (Number.isInteger(date) && Number.isFinite(new Date(date).getTime())) fields.created_at_ms = date
        return Object.keys(fields).length ? fields : null
    }

    function archiveDetailsLabel(game) {
        if (!game) return ""
        var parts = []
        if (game.rated === true) parts.push("Rated")
        else if (game.rated === false) parts.push("Casual")
        if (game.speed) parts.push(speedLabel(game.speed))
        var variant = variantLabel(game.variant)
        if (variant) parts.push(variant)
        var finishReason = archiveTerminationLabel(game.result, game.termination)
        if (finishReason) parts.push(finishReason)
        if (game.opening_name) parts.push(game.opening_name)
        if (typeof game.created_at_ms === "number") parts.push(Qt.formatDate(new Date(game.created_at_ms), "dddd, d MMMM yyyy"))
        return parts.join(" · ")
    }

    function opponentLabel(game) {
        if (!game) return ""
        var name = typeof game.opponent_name === "string" ? game.opponent_name.trim() : ""
        // Older summaries can omit the side while carrying an opponent name.
        // Requiring a side would hide those names, while accepting every empty
        // side would suggest an opponent in a neutral replay.
        if (!verifiedSide(game.your_color) && (game.your_color !== undefined || !name))
            return "Side unavailable"
        return "vs " + (name || "Opponent")
    }

    function terminationLabel(status) {
        if (status === "created") return "Game created"
        if (status === "started") return "In progress"
        if (status === "aborted") return "Aborted"
        if (status === "mate") return "Checkmate"
        if (status === "resign") return "Resignation"
        if (status === "stalemate") return "Stalemate"
        if (status === "timeout") return "Disconnection"
        if (status === "draw") return "Draw"
        if (status === "outoftime") return "Time forfeit"
        if (status === "cheat") return "Cheat detected"
        if (status === "noStart") return "First move deadline missed"
        // As lila's gameEndStatus words them, and the backend's labels.
        if (status === "unknownFinish") return "Finished"
        if (status === "insufficientMaterialClaim") return "Draw claimed: insufficient material"
        if (status === "variantEnd") return "Variant ending"
        return humanizeIdentifier(status)
    }

    function speedLabel(speed) {
        if (speed === "ultraBullet") return "UltraBullet"
        if (speed === "bullet") return "Bullet"
        if (speed === "blitz") return "Blitz"
        if (speed === "rapid") return "Rapid"
        if (speed === "classical") return "Classical"
        if (speed === "correspondence") return "Correspondence"
        return variantLabel(speed) || humanizeIdentifier(speed)
    }

    function variantLabel(variant) {
        if (!variant || variant === "standard") return ""
        if (variant === "chess960") return "Chess960"
        if (variant === "kingOfTheHill") return "King of the Hill"
        if (variant === "racingKings") return "Racing Kings"
        if (variant === "threeCheck") return "Three-check"
        // Lichess's own name, as the board's game description gives it.
        if (variant === "fromPosition") return "From Position"
        return humanizeIdentifier(variant)
    }

    function playerAnalysisValue(analysis, field) {
        var value = analysis && analysis[field]
        return Number.isInteger(value) && value >= 0 && value <= (field === "accuracy" ? 100 : 4294967295)
            ? value : null
    }

    function mergePlayerAnalysis(prior, archive) {
        if (!archive) return null
        var merged = null
        // Replacing the whole summary erases omitted values. A blind merge
        // copies explicit nulls over verified measurements.
        for (var field of ["inaccuracies", "mistakes", "blunders", "acpl", "accuracy"]) {
            var value = playerAnalysisValue(archive, field)
            if (value === null) continue
            if (!merged) merged = Object.assign({}, prior)
            merged[field] = value
        }
        return merged
    }

    // `countsShownApart`: Review lists the counts as rows of their own, so
    // its caption keeps accuracy and average centipawn loss only.
    // `owner` names whose summary it is in the detailed form ("Your" unless given).
    function playerAnalysisLabel(analysis, detailed, countsShownApart, owner) {
        if (!analysis) return ""
        var accuracy = playerAnalysisValue(analysis, "accuracy")
        var fields = countsShownApart ? []
            : detailed ? ["inaccuracies", "mistakes", "blunders"] : ["blunders", "mistakes"]
        var counts = fields.filter(function(field) {
            return playerAnalysisValue(analysis, field) !== null
        }).map(function(field) {
            var singular = {inaccuracies: "inaccuracy", mistakes: "mistake", blunders: "blunder"}
            return analysis[field] + " " + (Number(analysis[field]) === 1 ? singular[field] : field)
        })
        var parts = []
        if (accuracy !== null || counts.length > 0)
            parts.push((detailed ? (owner || "Your") + " accuracy: " : "Accuracy ") + (accuracy === null ? "n/a" : accuracy + "%"))
        if (counts.length) parts.push(counts.join(", "))
        var acpl = detailed ? playerAnalysisValue(analysis, "acpl") : null
        if (acpl !== null) parts.push("Average centipawn loss " + acpl)
        return parts.join(" · ")
    }

    // A clock's starting time in Lichess's notation (scalachess
    // Clock.Config.limitString): whole minutes, a fraction glyph for the
    // sub-minute starts Lichess offers, and up to two decimals otherwise
    // ("1.5" for 90 s). History, Home's invitations and New game agree.
    function clockLimitLabel(seconds) {
        if (seconds % 60 === 0) return String(seconds / 60)
        if (seconds === 15) return "¼"
        if (seconds === 30) return "½"
        if (seconds === 45) return "¾"
        return String(Math.round(seconds / 60 * 100) / 100)
    }

    function formatClock(ms) {
        var totalSeconds = Math.max(0, Math.floor(ms / 1000))
        var hours = Math.floor(totalSeconds / 3600)
        var minutes = Math.floor((totalSeconds % 3600) / 60)
        var seconds = totalSeconds % 60
        var paddedSeconds = (seconds < 10 ? "0" : "") + seconds
        if (hours > 0) {
            return hours + ":" + (minutes < 10 ? "0" : "") + minutes + ":" + paddedSeconds
        }
        return minutes + ":" + paddedSeconds
    }

    // lila builds a judgment comment as "<description>. <best move> was
    // best." (Advice.scala). Its three mate descriptions run to ~720 px at
    // the 30 px floor and would wrap beside Review's Next ›, moving the score
    // sheet; these say the same in chess shorthand and fit even with
    // "exd8=Q+". Any other comment is shown as Lichess wrote it.
    readonly property var mateCommentLeads: [
        ["Checkmate is now unavoidable.", "Allows mate."],
        ["Lost forced checkmate sequence.", "Misses mate."],
        ["Not the best checkmate sequence.", "Slower mate."]
    ]

    function judgmentComment(comment) {
        var text = comment === null || comment === undefined ? "" : String(comment)
        for (var i = 0; i < mateCommentLeads.length; ++i) {
            var lead = mateCommentLeads[i][0]
            if (text.indexOf(lead) === 0) return mateCommentLeads[i][1] + text.slice(lead.length)
        }
        return text
    }

    // A judged move's row: Lichess's comment, whose closing "Nxg6 was best."
    // gives way to Lichess's suggested line from that move when there is
    // one, numbered as the score sheet numbers it ("Blunder. Best: 17… Nxg6
    // 18. hxg6 Qf3"). fenIndex is the judged move's, where the line starts.
    // `fits`, when given, measures a candidate row: a line too wide loses
    // whole moves from its tail, marked " …", never half a move.
    function judgmentText(entry, fenIndex, initialFen, fits) {
        if (!entry) return ""
        var text = judgmentComment(entry.judgment_comment) || entry.judgment || ""
        var line = Array.isArray(entry.best_line) ? entry.best_line : []
        if (line.length === 0) return text
        var start = moveListStart(initialFen)
        var moves = line.map(function(san, i) {
            var ply = fenIndex - 1 + i + start.blackOffset
            var number = start.number + Math.floor(ply / 2)
            if (ply % 2 === 0) return number + ". " + san
            return i === 0 ? number + "… " + san : String(san)
        })
        var lead = text.replace(/\s*\S+ was best\.$/, "")
        if (lead && !/[.!?]$/.test(lead)) lead += "."
        var prefix = (lead ? lead + " " : "") + "Best: "
        var result = prefix + moves.join(" ")
        if (typeof fits !== "function") return result
        for (var n = moves.length - 1; n >= 1 && !fits(result); --n)
            result = prefix + moves.slice(0, n).join(" ") + " \u2026"
        // Where only the mark is too wide, the first move alone beats
        // eliding through it.
        if (moves.length > 1 && !fits(result) && fits(prefix + moves[0])) result = prefix + moves[0]
        return result
    }

    // The width to give each line of `text` so that word wrap breaks it only
    // between its `separator`-joined parts, the mark ending the line: "Rated
    // Classical • From Position •" / "180 min + 180 sec/move", not a clock
    // split as "180 min + 180" / "sec/move". Each width falls between the
    // line and the line plus the next word, so the font's rounding cannot
    // move the break. A part wider than `width` wraps between its words from
    // there on. The last line needs no width. `measure(string)` gives a single
    // line's width. A line counts as fitting only `slack` short of `width`
    // (none if left out): Text can lay a line out a pixel wider than its
    // font's advance, and a line that fitted by a hair then wrapped inside a
    // part ("Casual Unlimited • Three-" / "check" at 455 px, round 230).
    // Under full hinting the gap reaches several pixels, so the Game actions
    // menu measures with a hidden Text (round 234).
    // Word wrap also breaks after a hyphen, so the next word ends there.
    function partLineWidths(text, separator, width, measure, slack) {
        var parts = String(text).split(separator)
        var mark = separator.replace(/\s+$/, "")
        var gap = separator.slice(mark.length)
        var room = width - (slack || 0)
        var widths = []
        var line = ""
        for (var index = 0; index < parts.length; index++) {
            var piece = parts[index] + (index < parts.length - 1 ? mark : "")
            var next = line ? line + gap + piece : piece
            if (measure(next) <= room) {
                line = next
                continue
            }
            if (line) {
                var nextWord = parts[index].split(" ")[0].replace(/-.*/, "-")
                widths.push(Math.min(width, (measure(line) + measure(line + gap + nextWord)) / 2))
            }
            if (measure(piece) > width) return widths
            line = piece
        }
        return widths
    }

    // The longest start of `text` that `fits`, cut between words and closed
    // with an ellipsis. A cut inside a word reads as a different opening
    // ("Orth…"), so the dangling separator goes too ("Defense,…" -> "Defense…").
    // Returns the text unchanged when it fits or no word boundary does.
    // History's details and Review's opening line both cut this way.
    function fitAtWordBoundary(text, fits) {
        if (!text || fits(text)) return text
        var words = String(text).split(" ")
        var cut = function(count) {
            return words.slice(0, count).join(" ").replace(/[\s,;:·–—-]+$/, "")
        }
        // Prefixes only grow, so the fitting ones form a run from the start.
        var low = 0
        var high = words.length - 1
        while (low < high) {
            var middle = Math.ceil((low + high) / 2)
            var candidate = cut(middle)
            if (candidate && fits(candidate + "…")) low = middle
            else high = middle - 1
        }
        var best = cut(low)
        return best ? best + "…" : text
    }

    function judgmentSuffix(judgment) {
        if (judgment === "Blunder") return "??"
        if (judgment === "Mistake") return "?"
        if (judgment === "Inaccuracy") return "?!"
        return ""
    }

    function moveEntry(moves, clocks, analysis, plyIndex) {
        if (!moves || plyIndex < 0 || plyIndex >= moves.length) return null
        var entry = analysis && plyIndex < analysis.length ? analysis[plyIndex] : null
        var judgment = entry && entry.judgment ? entry.judgment : null
        var clock = clocks && plyIndex < clocks.length ? clocks[plyIndex] : null
        return {
            san: String(moves[plyIndex]) + judgmentSuffix(judgment),
            // Split copies let notation draw the Lichess glyph in its own weight
            // and color. `san` keeps the combined text for existing readers.
            baseSan: String(moves[plyIndex]),
            glyph: judgmentSuffix(judgment),
            fenIndex: plyIndex + 1,
            clockLabel: clock === null || clock === undefined ? "" : formatClock(clock),
            judgment: judgment,
            judgmentComment: entry ? entry.judgment_comment : null
        }
    }

    // "+7", "−12" (U+2212: a hyphen is easy to lose on e-ink) or "±0".
    function ratingChangeLabel(diff) {
        if (typeof diff !== "number" || !Number.isFinite(diff)) return ""
        if (diff > 0) return "+" + diff
        if (diff < 0) return "\u2212" + Math.abs(diff)
        return "\u00b10"
    }

    // "14. Bg5" for White, "14… b4" for Black, numbered from the replay's own
    // starting FEN so custom positions keep their real move numbers.
    function moveLabel(moves, fenIndex, initialFen, analysis) {
        if (!moves || fenIndex < 1 || fenIndex > moves.length) return ""
        var start = moveListStart(initialFen)
        var number = start.number + moveRowIndex(fenIndex, initialFen)
        var blackMove = (fenIndex - 1 + start.blackOffset) % 2 === 1
        var entry = analysis && fenIndex - 1 < analysis.length ? analysis[fenIndex - 1] : null
        return number + (blackMove ? "… " : ". ") + moves[fenIndex - 1] +
            judgmentSuffix(entry && entry.judgment ? entry.judgment : null)
    }

    // Header-sized archive context: mode, speed, variant, finish, and a short
    // date. The opening is left to the caller, which has room to show it apart.
    function archiveSummaryLabel(game) {
        if (!game) return ""
        var parts = []
        var mode = game.rated === true ? "Rated" : game.rated === false ? "Casual" : ""
        var speed = game.speed ? speedLabel(game.speed) : ""
        if (mode || speed) parts.push([mode, speed].filter(function(part) { return part }).join(" "))
        var variant = variantLabel(game.variant)
        if (variant) parts.push(variant)
        var finishReason = archiveTerminationLabel(game.result, game.termination)
        if (finishReason) parts.push(finishReason)
        if (typeof game.created_at_ms === "number")
            parts.push(Qt.formatDate(new Date(game.created_at_ms), "d MMM yyyy"))
        return parts.join(" · ")
    }

    function moveListStart(initialFen) {
        // The starting snapshot already carries both values. Fixed numbering
        // mislabels custom games, and sending a second copy can drift from replay.
        var fields = String(initialFen || "").trim().split(/\s+/)
        return { number: parseInt(fields[5], 10) || 1, blackOffset: fields[1] === "b" ? 1 : 0 }
    }

    function moveRowIndex(fenIndex, initialFen) {
        return Math.floor((fenIndex - 1 + moveListStart(initialFen).blackOffset) / 2)
    }

    // The score-sheet name of the move reaching position fenIndex ("17… e5").
    function plyLabel(fenIndex, initialFen, san) {
        var start = moveListStart(initialFen)
        var ply = fenIndex - 1 + start.blackOffset
        return (start.number + Math.floor(ply / 2)) + (ply % 2 === 1 ? "… " : ". ") + san
    }

    function moveRows(moves, clocks, analysis, initialFen) {
        var rows = []
        if (!moves || moves.length === 0) return rows
        var start = moveListStart(initialFen)
        for (var plyIndex = -start.blackOffset; plyIndex < moves.length; plyIndex += 2) {
            rows.push({
                number: start.number + rows.length,
                white: moveEntry(moves, clocks, analysis, plyIndex),
                black: moveEntry(moves, clocks, analysis, plyIndex + 1)
            })
        }
        return rows
    }
}

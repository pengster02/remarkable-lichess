import QtQuick 2.5

// Game History row labels. Shared result, speed, and termination wording
// stays in ChessDisplay; this only arranges it into the archive row's lines.
QtObject {
    id: historyFormat
    readonly property ChessDisplay chessDisplay: ChessDisplay {}

    function verifiedSide(game) {
        return game ? chessDisplay.verifiedSide(game.your_color) : null
    }

    // Result marker shape, after the up/down arrows in Lichess's game list, so
    // the result stays readable on a monochrome waveform. Neutral winners and
    // other statuses have no perspective to mark.
    function resultMarker(result) {
        if (result === "win" || result === "loss" || result === "draw" || result === "aborted") return result
        return ""
    }

    // "+7", "±0", "−12", as Lichess writes them. A typographic minus keeps the
    // sign as wide as the plus; a hyphen is easy to miss on e-ink.
    function ratingChangeLabel(game) {
        if (!game || game.result === "aborted" || game.rated === false) return ""
        return chessDisplay.ratingChangeLabel(game.rating_diff)
    }

    function isWholeSeconds(value) {
        return typeof value === "number" && Number.isInteger(value) && value >= 0
    }

    // A clock's starting time in Lichess's notation (scalachess
    // Clock.Config.limitString): whole minutes, a fraction glyph for the
    // sub-minute starts Lichess offers, and up to two decimals otherwise.
    function clockLimitLabel(seconds) {
        if (seconds % 60 === 0) return String(seconds / 60)
        if (seconds === 15) return "¼"
        if (seconds === 30) return "½"
        if (seconds === 45) return "¾"
        return String(Math.round(seconds / 60 * 100) / 100)
    }

    // "3+2", "½+0", "1 day", "3 days", "Unlimited"; empty when the row has no
    // usable terms.
    function timeControlLabel(game) {
        if (!game) return ""
        var initial = game.clock_initial_seconds
        var increment = game.clock_increment_seconds
        if (isWholeSeconds(initial) && isWholeSeconds(increment))
            return clockLimitLabel(initial) + "+" + increment
        var days = game.days_per_turn
        if (typeof days === "number" && Number.isInteger(days) && days > 0)
            return days === 1 ? "1 day" : days + " days"
        // lila files a game with neither a clock nor days per move under
        // Correspondence, and its export then carries neither term (the
        // backend drops a zero). Lichess names it Unlimited.
        if (game.speed === "correspondence") return "Unlimited"
        return ""
    }

    // "Blitz 3+2", "Correspondence · 3 days", "Correspondence · Unlimited", or
    // the speed alone when the row's terms are unusable.
    function speedWithTimeControl(game) {
        if (!game) return ""
        var speed = game.speed ? chessDisplay.speedLabel(game.speed) : ""
        var terms = timeControlLabel(game)
        if (!speed || !terms) return speed || terms
        var clock = isWholeSeconds(game.clock_initial_seconds) && isWholeSeconds(game.clock_increment_seconds)
        return speed + (clock ? " " : " · ") + terms
    }

    // How the game was played: side, speed and clock, variant, rating mode.
    function metaLabel(game) {
        if (!game) return ""
        var parts = []
        var side = verifiedSide(game)
        if (side) parts.push(side === "white" ? "White" : "Black")
        var speed = speedWithTimeControl(game)
        if (speed) parts.push(speed)
        var variant = chessDisplay.variantLabel(game.variant)
        if (variant) parts.push(variant)
        if (game.rated === true) parts.push("Rated")
        else if (game.rated === false) parts.push("Casual")
        return parts.join(" · ")
    }

    // A " · " list that wraps only after a separator: no-break spaces hold
    // each part together ("King of the Hill", "Blitz 3+2") and keep the dot
    // off the start of a line.
    function wrapBetweenParts(label) {
        return String(label).split(" · ").map(function(part) {
            return part.replace(/ /g, "\u00a0")
        }).join("\u00a0· ")
    }

    // How the game went: termination, then opening.
    function detailsLabel(game) {
        if (!game) return ""
        var parts = []
        var finishReason = chessDisplay.archiveTerminationLabel(game.result, game.termination)
        if (finishReason) parts.push(finishReason)
        if (typeof game.opening_name === "string" && game.opening_name.trim()) parts.push(game.opening_name.trim())
        return parts.join(" · ")
    }

    // Whether word-wrapping `text` at spaces needs at most `maxLines` lines of
    // `width`, with `measure(string)` giving a single line's advance. Qt can
    // also break after hyphens, so this never accepts text Qt would cut.
    function fitsLines(text, width, maxLines, measure) {
        var words = String(text).split(" ")
        var lines = 1
        var line = ""
        for (var index = 0; index < words.length; index++) {
            var next = line ? line + " " + words[index] : words[index]
            if (measure(next) <= width) {
                line = next
                continue
            }
            if (!line || ++lines > maxLines) return false
            line = words[index]
            if (measure(line) > width) return false
        }
        return true
    }

    // The longest start of `text` that `fits`, cut between words and closed
    // with an ellipsis. A cut inside a word reads as a different opening
    // ("Orth…"), so the dangling separator goes too ("Defense,…" -> "Defense…").
    // Returns the text unchanged when it fits or no word boundary does.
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

    function startOfDay(date) {
        return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime()
    }

    // Compact age of a game, measured once per visit: "Just now", "12 min ago",
    // "5 hours ago", "Yesterday", "3 days ago", then "12 Oct" / "12 Oct 2025".
    function dateLabel(createdAtMs, nowMs) {
        if (typeof createdAtMs !== "number" || !Number.isFinite(createdAtMs)) return ""
        var date = new Date(createdAtMs)
        if (!Number.isFinite(date.getTime())) return ""
        var now = new Date(nowMs)
        var elapsed = nowMs - createdAtMs
        var minute = 60000
        var hour = 60 * minute
        if (Number.isFinite(now.getTime()) && elapsed > -minute) {
            if (elapsed < minute) return "Just now"
            if (elapsed < hour) return Math.floor(elapsed / minute) + " min ago"
            var days = Math.round((startOfDay(now) - startOfDay(date)) / (24 * hour))
            if (days === 0) {
                var hours = Math.floor(elapsed / hour)
                return hours + (hours === 1 ? " hour ago" : " hours ago")
            }
            if (days === 1) return "Yesterday"
            if (days < 7) return days + " days ago"
            if (date.getFullYear() === now.getFullYear()) return Qt.formatDate(date, "d MMM")
        }
        return Qt.formatDate(date, "d MMM yyyy")
    }
}

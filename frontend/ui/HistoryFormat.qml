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

    // "+7", "0", "−12". A typographic minus keeps the sign as wide as the plus;
    // a hyphen is easy to miss at reading distance on e-ink.
    function ratingChangeLabel(game) {
        if (!game || game.result === "aborted" || game.rated === false) return ""
        var diff = game.rating_diff
        if (diff === null || diff === undefined) return ""
        if (diff > 0) return "+" + diff
        if (diff < 0) return "−" + Math.abs(diff)
        return String(diff)
    }

    // How the game was played: side, speed, variant, rating mode.
    function metaLabel(game) {
        if (!game) return ""
        var parts = []
        var side = verifiedSide(game)
        if (side) parts.push(side === "white" ? "White" : "Black")
        if (game.speed) parts.push(chessDisplay.speedLabel(game.speed))
        var variant = chessDisplay.variantLabel(game.variant)
        if (variant) parts.push(variant)
        if (game.rated === true) parts.push("Rated")
        else if (game.rated === false) parts.push("Casual")
        return parts.join(" · ")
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

import QtQuick 2.9
import "VariationTree.js" as VariationTree
import "ReviewMemory.js" as ReviewMemory

// Read-only replay of a finished game's move list, opened from
// GameHistoryScreen.
// `moves`/`fens` arrive pre-computed from the backend's GameMoves reply
// (main.qml hands them in on load, same pattern as darkMode/username) -- this
// screen does no chess logic at all, just indexes into `fens`.
Rectangle {
    id: gameReviewScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: gameReviewScreen.darkMode }
    ChessDisplay { id: chessDisplay }
    // Measures the judged-move row, set as that row is.
    FontMetrics { id: judgmentMetrics; font.family: theme.fontFamily; font.pixelSize: theme.fontSmall }
    // Text lays a line out a pixel wider than its advance where the last
    // glyph reaches past it ("Amazon Attack" ends in "k"), and no font
    // metric predicts it, while a blanket 2 px margin cut words that fit
    // ("Sicilian Defense: Najdorf…", round 232). Hidden copies of the whole
    // judged-move row and the whole opening name give the width Text needs.
    // A row cut short ends in "…" and a suggested line's first move in a
    // square, piece or mark, which lay out at their advance
    // (tst_game_review_layout holds that).
    Text {
        id: wholeJudgment
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        text: chessDisplay.judgmentText(gameReviewScreen.displayedArchiveAnalysis,
                                        gameReviewScreen.currentIndex, gameReviewScreen.fens[0])
    }
    Text {
        id: wholeOpening
        visible: false
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontSmall
        text: gameReviewScreen.game && gameReviewScreen.game.opening_name
            ? String(gameReviewScreen.game.opening_name) : ""
    }
    function laidOutFits(candidate, whole, width) {
        return (candidate === whole.text ? whole.implicitWidth : judgmentMetrics.advanceWidth(candidate)) <= width
    }
    property var backendSender
    property var returnToGameHistory
    property var openPgnExport
    property string pgnGameId: ""
    property bool darkMode: false
    property string boardTheme: "brown"
    property string pieceSet: "cburnett"
    // Visual bindings preserve legal moves and clearing pulses. Alternatives are separate replay settings or filtering board state.
    property bool showCoordinates: true
    property bool highlightLastMove: true
    property bool minimalHighlights: false

    BoardStyle {
        id: boardStyle
        darkMode: gameReviewScreen.darkMode
        boardTheme: gameReviewScreen.boardTheme
        pieceSet: gameReviewScreen.pieceSet
    }

    // Replay-derived SAN keeps the move labels and king highlight in sync.
    property var moves: []
    // fens[0] is the starting position; fens[i] is the position after moves[i-1].
    property var fens: []
    property bool initialInCheck: false
    // Aligned with `moves` (ply index i describes moves[i]), each possibly
    // shorter than `moves` or empty entirely. A null clock leaves its move
    // visible without borrowing the next move's time.
    property var clockMs: []
    property var analysis: []
    onAnalysisChanged: gameReviewScreen.refreshOverlay()
    // The HistoryGameSummary the user actually tapped (see main.qml's
    // selectGameForReview) -- GameMoves itself only carries moves/fens, so
    // this is what lets the header below show who was played and how it
    // ended instead of a contextless board.
    property var game: null
    // A late terminal Board packet can complete this replay's context after navigation.
    // Holding the stream open costs a connection, while keeping this at root can affect another replay.
    property var pendingBoardOutcome: null
    property var boardHistory: null
    property bool boardOrigin: false
    property bool initialFenInferred: false
    property bool archiveRetained: false
    property string archiveLineHash: ""
    property int reviewRequestId: 0
    // Index into `fens` currently displayed -- 0 is the start, fens.length-1 is
    // the final position. Deliberately independent of `moves`' own indexing
    // (off by one from it) rather than tracking a "current ply" separately.
    property int currentIndex: 0
    property var flashSquares: []
    // Commit pieces and markers together. Separate bindings can lag during a transition,
    // and a full-board clear spends a refresh on unchanged squares.
    property var boardAppearance: ({fen: "", previousFen: "", pieces: {}, previousPieces: {},
                                    lastMove: {}, moveSquares: [], checkedKing: ""})
    // Board overlay (lila's autoShape): the judged move's badge and, with
    // Show arrows, its best alternative, the best move on from the shown
    // position and, where it goes on more than one way, each of them.
    // Committed only when its content changes, so the canvas never repaints
    // an unchanged overlay; a board step's clearing pulse covers its squares.
    property var overlayArrows: []
    property var overlayBadge: null
    property var overlaySquareList: []
    // Review options' Show arrows, kept for the app session (ReviewMemory.js).
    property bool showArrows: ReviewMemory.showArrows()
    onShowArrowsChanged: {
        ReviewMemory.setShowArrows(gameReviewScreen.showArrows)
        gameReviewScreen.refreshOverlay()
    }
    onFensChanged: {
        gameReviewScreen.boardAppearance = gameReviewScreen.buildBoardAppearance()
        gameReviewScreen.refreshOverlay()
    }
    onInitialInCheckChanged: gameReviewScreen.refreshBoard()
    onMovesChanged: gameReviewScreen.refreshBoard()
    onCurrentIndexChanged: {
        if (gameReviewScreen.exploreMode) gameReviewScreen.rebaseExploration()
        else gameReviewScreen.refreshBoard()
        if (moveReveal) moveReveal.restart()
    }
    // The screen-owned timer coalesces after layout and stops on teardown.
    // Queued callbacks can outlive the review, while immediate reveal can use stale rows.
    Timer {
        id: moveReveal
        interval: 0
        onTriggered: moveList.revealCurrentMove()
    }
    Timer {
        id: boardFlashTimer
        interval: 60
        onTriggered: gameReviewScreen.flashSquares = []
    }
    // Same flip-for-black-at-bottom convenience as BoardScreen's own manualFlip,
    // just with no yourColor to XOR against here -- a finished game has no
    // "your" side baked into GameMoves, so this is the only orientation control.
    property bool manualFlip: false
    property bool exploreMode: false
    property bool showReviewOptions: false
    property bool showVariations: false
    property string exploreFen: ""
    property var exploreLegalMoves: []
    property var variationFens: []
    property var variationMoves: []
    property var reviewVariations: ({positions: []})
    // Until a load answers, the saved moves the restored drafts knew of.
    property var savedReviewVariations: ({positions: []})
    property var pendingVariationSnapshot: null
    property var rememberVariationDraft
    property var activeVariationNode: null
    // Nodes stepped back over in Explore, nearest last, so the next chevron
    // can walk the same candidate line forward again (browser-style history).
    property var exploreForwardNodes: []
    property string exploreRootFen: ""
    readonly property var activeVariation: VariationTree.position(
        reviewVariations, currentIndex, fens[currentIndex] || "")
    readonly property bool hasSavedLines: reviewVariations.positions.some(function(entry) {
        return entry.nodes.length > 0
    })
    // Like Lichess, the game's move is the first child of an archived position.
    readonly property bool canExplorePrevious: activeVariationNode !== null || currentIndex > 0
    // A line stepped back over (exploreForwardNodes) is always ahead.
    readonly property bool canExploreNext: exploreForwardNodes.length > 0 || (activeVariationNode !== null
        ? VariationTree.firstChild(activeVariation, activeVariationNode) >= 0
        : currentIndex < fens.length - 1 || VariationTree.firstChild(activeVariation, null) >= 0)
    // A pending load can still merge the node back. After a failed load only
    // an unsaved line can go: it lives in the drafts alone, while a saved one
    // would come back with the next load.
    readonly property bool canDeleteVariation: exploreMode && activeVariationNode !== null &&
        variationStoreState !== "loading" && (variationStoreState !== "failed" ||
        !VariationTree.containsLine(savedReviewVariations, activeVariation, activeVariationNode))
    property string variationStoreState: ""
    property string variationLoadError: ""
    property string variationSaveError: ""
    property string variationRecoveryNotice: ""
    // Said once the backend moved an unusable ledger aside (renamed, never
    // deleted): a damaged file, or other replays' lines that left no room.
    property string variationSetAsideNotice: ""
    readonly property string unreadableSetAsideNotice:
        "Earlier saved variations for this game could not be read. They were kept aside in another file, and new lines save afresh."
    readonly property string crowdedSetAsideNotice:
        "Saved variations from other replays of this game left no room. They were kept aside in another file, and this replay's lines are saved."
    // Said on the replay whose lines went aside when another replay saved.
    readonly property string keptAsideNotice:
        "Saved variations for this replay were kept aside in another file when another replay of this game needed the room."
    property bool variationSnapshotFull: false
    readonly property string variationStorageError: variationStoreState === "loading"
        ? "" : variationSnapshotFull || !variationLoadError ? variationSaveError
        : variationLoadError + (rememberVariationDraft
            ? " New lines are kept until you close the app or sign out."
            : " New lines are lost when you leave this review.")
    property int pendingVariationSaveId: 0
    readonly property string variationStartFen: variationFens[0] || ""
    // The moves Next would step back through, in the order it takes them:
    // shown muted after the current move, so a line's root says where Next
    // leads (the line stepped back out of, not the game's own move).
    readonly property var exploreAheadMoves: {
        var moves = []
        for (var i = exploreForwardNodes.length - 1; i >= 0; --i) {
            var node = activeVariation && activeVariation.nodes ? activeVariation.nodes[exploreForwardNodes[i]] : null
            if (!node) break
            moves.push(node.san)
        }
        return moves
    }
    readonly property var candidateRows: chessDisplay.moveRows(variationMoves.concat(exploreAheadMoves), [], [],
                                                               variationStartFen)
    // A normalized FEN can still be the archived move, and hiding all Explore
    // annotations would also hide the judgment when Undo returns to that move.
    readonly property var displayedArchiveAnalysis: variationMoves.length === 0
        ? analysisAt(currentIndex - 1) : null
    onVariationMovesChanged: if (moveReveal) moveReveal.restart()
    property string selectedSquare: ""
    property var pendingPromotion: null
    property string exploreStatus: ""
    // Null keeps the SAN marker while loading. False would hide it, and
    // carrying the last reply forward can mark a different position.
    property var exploreInCheck: null
    property string exploreStatusCode: "playing"
    property var nextRequestId
    property int pendingAnalysisRequestId: 0
    property string openingMoveAfterPosition: ""
    // Keep each position's state. One pending FEN forgets earlier work, and a
    // global busy flag prevents requesting another position while browsing.
    property var cloudEvaluationByFen: ({})
    readonly property string cloudFen: currentFen()
    readonly property var currentCloudState: cloudEvaluationByFen[cloudFen] || null
    readonly property string cloudEvaluationPhase: currentCloudState ? currentCloudState.phase : ""
    property bool cloudEvaluationCoolingDown: false
    property string cloudEvaluationCooldownMessage: ""
    readonly property bool canRequestCloudEvaluation: !cloudEvaluationCoolingDown && cloudFen.length > 0 &&
        (cloudEvaluationPhase === "" || cloudEvaluationPhase === "failed")
    readonly property var cloudBestMoves: {
        var evaluation = currentCloudEvaluation()
        return evaluation && evaluation.best_line || []
    }
    property bool showCloudLine: false
    onCloudFenChanged: showCloudLine = false
    property bool showOpeningExplorer: false
    property string openingDatabase: "masters"
    // Lichess's opening explorer looks a position up exactly (it files
    // Chess960 under Standard), and Masters holds no Chess960 games (lila
    // offers it for Standard only), so a Chess960 review reads the Lichess
    // database whatever was chosen for others.
    readonly property bool chess960Review: !!game && game.variant === "chess960"
    readonly property string explorerDatabase: chess960Review ? "lichess" : openingDatabase
    property var openingLookups: ({})
    property var pendingOpeningLookup: null
    property bool openingExplorerCoolingDown: false
    property string openingExplorerCooldownMessage: ""
    readonly property string openingPositionKey: JSON.stringify(
        [currentIndex, currentFen(), exploreMode ? variationMoves : []])
    readonly property string openingLookupKey: explorerDatabase + openingPositionKey
    readonly property var currentOpeningLookup: openingLookups[openingLookupKey] || null
    readonly property bool canTryOpeningMove: pendingAnalysisRequestId === 0 && variationStoreState !== "loading"
    onOpeningPositionKeyChanged: showOpeningExplorer = false

    Component.onDestruction: gameReviewScreen.closeReviewSession()

    function closeReviewSession(retainArchive) {
        if (reviewRequestId <= 0 || !backendSender) return
        // This view owns the ID. A Back-only handler misses other exits,
        // and consulting the loader can pick up the replacement review.
        var closingId = reviewRequestId
        reviewRequestId = 0
        var message = {type: "CancelGameReview", request_id: closingId}
        if (retainArchive === true) message.retain_archive = true
        backendSender(message)
    }

    function currentFen() {
        if (gameReviewScreen.exploreMode && gameReviewScreen.exploreFen.length > 0) {
            return gameReviewScreen.exploreFen
        }
        if (gameReviewScreen.fens.length === 0) return ""
        var idx = Math.max(0, Math.min(gameReviewScreen.currentIndex, gameReviewScreen.fens.length - 1))
        return gameReviewScreen.fens[idx]
    }

    // Defaults to *your* own side at the bottom (via `game.your_color`, same
    // XOR-with-manualFlip pattern as BoardScreen's own yourColor) rather than
    // always white -- every reference client orients a game review around the
    // side you played, not a fixed white-at-bottom default.
    function filesRanks() {
        var youPlayedBlack = gameReviewScreen.game !== null && gameReviewScreen.game.your_color === "black"
        var showBlackAtBottom = youPlayedBlack !== gameReviewScreen.manualFlip
        if (showBlackAtBottom) {
            return {files: ["h","g","f","e","d","c","b","a"], ranks: ["1","2","3","4","5","6","7","8"]}
        }
        return {files: ["a","b","c","d","e","f","g","h"], ranks: ["8","7","6","5","4","3","2","1"]}
    }

    function squareAtBoardPoint(x, y) {
        var fileIndex = Math.floor(x / (grid.width / 8))
        var rankIndex = Math.floor(y / (grid.height / 8))
        if (fileIndex < 0 || fileIndex > 7 || rankIndex < 0 || rankIndex > 7) return ""
        return gameReviewScreen.fr.files[fileIndex] + gameReviewScreen.fr.ranks[rankIndex]
    }

    // The current and previous positions share decoded piece maps with the square delegates.
    function buildPieceMap(fen) {
        var map = {}
        if (!fen) return map
        var placement = fen.split(" ")[0]
        var rows = placement.split("/")
        for (var rankIndex = 0; rankIndex < rows.length; rankIndex++) {
            var row = rows[rankIndex]
            if (row === undefined) continue
            var col = 0
            for (var i = 0; i < row.length; i++) {
                var c = row[i]
                if (c >= '1' && c <= '8') {
                    col += parseInt(c)
                } else {
                    map[String.fromCharCode(97 + col) + (8 - rankIndex)] = c
                    col += 1
                }
            }
        }
        return map
    }

    function changedSquares(previous, current) {
        var changed = []
        for (var square in previous) {
            if (previous[square] !== current[square]) changed.push(square)
        }
        for (var newSquare in current) {
            if (previous[newSquare] === undefined) changed.push(newSquare)
        }
        return changed
    }

    function appendUniqueSquares(target, additions) {
        for (var i = 0; i < additions.length; i++) {
            if (target.indexOf(additions[i]) === -1) target.push(additions[i])
        }
    }

    function pieceMapFor(fen) {
        var appearance = gameReviewScreen.boardAppearance
        if (fen === appearance.fen) return appearance.pieces
        if (fen === appearance.previousFen) return appearance.previousPieces
        return gameReviewScreen.buildPieceMap(fen)
    }

    function buildBoardAppearance() {
        var fen = gameReviewScreen.currentFen()
        var previousFen = gameReviewScreen.previousFen()
        var pieces = gameReviewScreen.pieceMapFor(fen)
        var previousPieces = gameReviewScreen.pieceMapFor(previousFen)
        var moveSquares = chessDisplay.moveEndpoints(previousFen, previousPieces, pieces,
                                                     gameReviewScreen.chess960Review)
        return {
            fen: fen,
            previousFen: previousFen,
            pieces: pieces,
            previousPieces: previousPieces,
            lastMove: gameReviewScreen.squareLookup(moveSquares),
            moveSquares: moveSquares,
            checkedKing: gameReviewScreen.checkedKingSquare(fen, pieces)
        }
    }

    // A UCI move ("d5e4", "e7e8q") as an arrow's squares, with the piece a
    // promotion makes (lila draws it on the destination), or null.
    function uciArrow(uci) {
        if (typeof uci !== "string" || !/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(uci)) return null
        var arrow = {from: uci.slice(0, 2), to: uci.slice(2, 4)}
        if (uci.length === 5) arrow.promotion = uci.charAt(4)
        return arrow
    }

    // The moves on from the shown position, as lila's hiliteVariations draws
    // them where there is more than one: on the game line, the game's move
    // and the lines saved from that position; in a line, its continuations.
    // The position is read from currentIndex, not through activeVariation,
    // whose binding may not have caught up with a step yet.
    function continuationArrows(appearance) {
        var index = gameReviewScreen.currentIndex
        var node = gameReviewScreen.activeVariationNode
        var root = VariationTree.position(gameReviewScreen.reviewVariations, index, gameReviewScreen.fens[index] || "")
        var next = []
        if (node === null && index + 1 < gameReviewScreen.fens.length) next.push(gameReviewScreen.fens[index + 1])
        root.nodes.forEach(function(child) {
            if (child.parent === node && next.indexOf(child.fen) < 0) next.push(child.fen)
        })
        if (next.length < 2) return []
        var arrows = []
        next.forEach(function(fen) {
            var pieces = gameReviewScreen.buildPieceMap(fen)
            var squares = chessDisplay.moveEndpoints(appearance.fen, appearance.pieces, pieces,
                                                     gameReviewScreen.chess960Review)
            if (squares.length !== 2) return
            var arrow = {from: squares[0], to: squares[1], innerInk: String(theme.reviewVariationArrow)}
            var mover = appearance.pieces[squares[0]] || ""
            var made = pieces[squares[1]] || ""
            if (mover.toLowerCase() === "p" && made && made.toLowerCase() !== "p") arrow.promotion = made.toLowerCase()
            arrows.push(arrow)
        })
        return arrows
    }

    // As Lichess's analysis board draws them (ui/analyse autoShape.ts): a
    // judged move's glyph on its destination; in ink, the better move Lichess
    // found instead of the move just played, from the position before it,
    // judged or not; in the second ink the best move from the shown
    // position, which a cloud evaluation gives, or else Lichess's analysis of
    // the game's next move; and in grey each way on from a position that has
    // more than one. The cloud state is read by FEN, not through
    // cloudFen, whose binding may not have caught up with a step yet.
    function buildOverlay(appearance) {
        var arrows = []
        var badge = null
        var onGame = gameReviewScreen.variationMoves.length === 0
        var entry = onGame ? gameReviewScreen.analysisAt(gameReviewScreen.currentIndex - 1) : null
        var glyph = entry ? chessDisplay.judgmentSuffix(entry.judgment) : ""
        var squares = appearance.moveSquares || []
        if (glyph && squares.length === 2) badge = {square: squares[1], glyph: glyph, judgment: entry.judgment}
        if (gameReviewScreen.showArrows) {
            var best = entry ? gameReviewScreen.uciArrow(entry.best) : null
            if (best) arrows.push(best)
            var cloudState = appearance.fen ? gameReviewScreen.cloudEvaluationByFen[appearance.fen] : null
            var nextBest = cloudState && cloudState.phase === "ready"
                ? gameReviewScreen.uciArrow(cloudState.evaluation.best_move) : null
            if (!nextBest && onGame) {
                var next = gameReviewScreen.analysisAt(gameReviewScreen.currentIndex)
                nextBest = next ? gameReviewScreen.uciArrow(next.best) : null
            }
            if (nextBest) {
                nextBest.innerInk = String(theme.reviewNextBestArrow)
                arrows.push(nextBest)
            }
            // Under the others, and not again for a move they already draw.
            // A promotion to another piece is another move (lila matches
            // the whole UCI), so it keeps its own mark.
            var continuations = gameReviewScreen.continuationArrows(appearance).filter(function(line) {
                return !arrows.some(function(arrow) {
                    return arrow.from === line.from && arrow.to === line.to &&
                        (arrow.promotion || "") === (line.promotion || "")
                })
            })
            arrows = continuations.concat(arrows)
        }
        return {arrows: arrows, badge: badge}
    }

    // Commits an overlay and returns the squares its change touches (the
    // old marks and the new), or none when it is unchanged.
    function applyOverlay(overlay) {
        var changed = false
        if (JSON.stringify(overlay.arrows) !== JSON.stringify(gameReviewScreen.overlayArrows)) {
            gameReviewScreen.overlayArrows = overlay.arrows
            changed = true
        }
        if (JSON.stringify(overlay.badge) !== JSON.stringify(gameReviewScreen.overlayBadge)) {
            gameReviewScreen.overlayBadge = overlay.badge
            changed = true
        }
        if (!changed) return []
        var previous = gameReviewScreen.overlaySquareList
        gameReviewScreen.overlaySquareList = gameReviewScreen.overlaySquares(overlay.arrows, overlay.badge)
        return previous.concat(gameReviewScreen.overlaySquareList)
    }

    // Outside a board step (analysis or a cloud result arriving, the arrows
    // toggle): new ink on paper needs no clearing pulse, and the toggle's
    // dialog flashes the board as it closes.
    function refreshOverlay() {
        gameReviewScreen.applyOverlay(gameReviewScreen.buildOverlay(gameReviewScreen.boardAppearance))
    }

    // Display-grid cell of a square: column left to right, row top to bottom.
    function gridCell(square) {
        var col = gameReviewScreen.fr.files.indexOf(square.charAt(0))
        var row = gameReviewScreen.fr.ranks.indexOf(square.charAt(1))
        return col < 0 || row < 0 ? null : {col: col, row: row}
    }

    // Squares an overlay draws on: along each arrow, wide enough for its
    // halo and head, plus every square under the badge disc.
    function overlaySquares(arrows, badge) {
        var found = {}
        var files = gameReviewScreen.fr.files
        var ranks = gameReviewScreen.fr.ranks
        function add(col, row) {
            if (col >= 0 && col < 8 && row >= 0 && row < 8) found[files[col] + ranks[row]] = true
        }
        for (var i = 0; i < arrows.length; i++) {
            var from = gameReviewScreen.gridCell(arrows[i].from)
            var to = gameReviewScreen.gridCell(arrows[i].to)
            if (!from || !to) continue
            var dx = to.col - from.col
            var dy = to.row - from.row
            var length = Math.sqrt(dx * dx + dy * dy)
            var nx = length > 0 ? -dy / length : 0
            var ny = length > 0 ? dx / length : 0
            var steps = Math.max(1, Math.ceil(length * 8))
            for (var step = 0; step <= steps; step++) {
                for (var side = -1; side <= 1; side++) {
                    add(Math.floor(from.col + 0.5 + dx * step / steps + nx * side * 0.22),
                        Math.floor(from.row + 0.5 + dy * step / steps + ny * side * 0.22))
                }
            }
        }
        if (badge) {
            var cell = gameReviewScreen.gridCell(badge.square)
            var disc = gameReviewScreen.badgeRect(badge.square)
            var unit = grid.width / 8
            if (cell) add(cell.col, cell.row)
            if (disc && unit > 0) {
                for (var col = Math.floor(disc.x / unit); col <= Math.floor((disc.x + disc.width - 1) / unit); col++) {
                    for (var row = Math.floor(disc.y / unit); row <= Math.floor((disc.y + disc.height - 1) / unit); row++)
                        add(col, row)
                }
            }
        }
        return Object.keys(found)
    }

    // The badge disc in board pixels: its centre reviewBadgeInset of a disc
    // inside the square's top-right corner, kept on the board.
    readonly property int badgeDiameter: Math.max(theme.reviewBadgeMinSize,
        Math.round(grid.width / 8 * theme.reviewBadgeSquareShare))
    function badgeRect(square) {
        var cell = gameReviewScreen.gridCell(square)
        if (!cell || grid.width <= 0) return null
        var unit = grid.width / 8
        var size = gameReviewScreen.badgeDiameter
        var centerX = (cell.col + 1) * unit - size * theme.reviewBadgeInset
        var centerY = cell.row * unit + size * theme.reviewBadgeInset
        return {
            x: Math.max(0, Math.min(grid.width - size, Math.round(centerX - size / 2))),
            y: Math.max(0, Math.min(grid.height - size, Math.round(centerY - size / 2))),
            width: size,
            height: size
        }
    }

    function badgeInk(judgment) {
        if (judgment === "Blunder") return theme.reviewBadgeBlunder
        if (judgment === "Mistake") return theme.reviewBadgeMistake
        return theme.reviewBadgeInaccuracy
    }

    function refreshBoard() {
        var previous = gameReviewScreen.boardAppearance
        var current = gameReviewScreen.buildBoardAppearance()
        gameReviewScreen.boardAppearance = current
        var overlayDirty = gameReviewScreen.applyOverlay(gameReviewScreen.buildOverlay(current))
        if (previous.fen.length === 0 || current.fen.length === 0) return

        var dirty = gameReviewScreen.changedSquares(previous.pieces, current.pieces)
        if (gameReviewScreen.highlightLastMove) {
            gameReviewScreen.appendUniqueSquares(dirty,
                gameReviewScreen.changedSquares(previous.lastMove, current.lastMove))
        }
        if (previous.checkedKing !== current.checkedKing) {
            gameReviewScreen.appendUniqueSquares(dirty,
                [previous.checkedKing, current.checkedKing].filter(function(square) { return square.length > 0 }))
        }
        // The step that moves the overlay clears its old marks with the pieces.
        gameReviewScreen.appendUniqueSquares(dirty, overlayDirty)
        if (dirty.length === 0) return
        // Keep earlier squares active if a second transition arrives before the pulse ends.
        gameReviewScreen.appendUniqueSquares(dirty, gameReviewScreen.flashSquares)
        gameReviewScreen.flashSquares = dirty
        boardFlashTimer.restart()
    }

    readonly property var currentPieceMap: gameReviewScreen.boardAppearance.pieces

    function previousFen() {
        if (gameReviewScreen.exploreMode && gameReviewScreen.variationFens.length > 1) {
            return gameReviewScreen.variationFens[gameReviewScreen.variationFens.length - 2]
        }
        return gameReviewScreen.currentIndex > 0
            ? gameReviewScreen.fens[gameReviewScreen.currentIndex - 1]
            : ""
    }

    function pieceCodeFor(pieceChar) {
        if (pieceChar === "") return ""
        var isWhite = pieceChar === pieceChar.toUpperCase()
        return (isWhite ? "w" : "b") + pieceChar.toUpperCase()
    }

    readonly property var lastMoveSquareLookup: gameReviewScreen.boardAppearance.lastMove
    property var flashSquareLookup: gameReviewScreen.squareLookup(
        gameReviewScreen.flashSquares)
    // filesRanks() itself is cheap, but it's read by all 64 squares plus 16
    // rank/file labels every redraw, each call allocating two fresh arrays --
    // same "compute once, index many" reasoning as the piece maps above.
    property var fr: gameReviewScreen.filesRanks()
    onFrChanged: gameReviewScreen.overlaySquareList =
        gameReviewScreen.overlaySquares(gameReviewScreen.overlayArrows, gameReviewScreen.overlayBadge)

    function sideToMove() {
        return chessDisplay.sideToMove(gameReviewScreen.currentFen())
    }

    function isMovablePiece(piece) {
        if (piece === "") return false
        return gameReviewScreen.sideToMove() === "white"
            ? piece === piece.toUpperCase()
            : piece === piece.toLowerCase()
    }

    function destinationsFrom(square) {
        var out = []
        for (var i = 0; i < gameReviewScreen.exploreLegalMoves.length; i++) {
            if (gameReviewScreen.exploreLegalMoves[i].from === square) {
                out.push(gameReviewScreen.exploreLegalMoves[i].to)
            }
        }
        return out
    }

    property var selectedDestinations: gameReviewScreen.destinationsFrom(gameReviewScreen.selectedSquare)
    property var selectedDestinationLookup: gameReviewScreen.squareLookup(
        gameReviewScreen.selectedDestinations)
    readonly property string checkedSquare: gameReviewScreen.boardAppearance.checkedKing

    function squareLookup(squares) {
        var lookup = {}
        for (var i = 0; i < squares.length; i++) lookup[squares[i]] = true
        return lookup
    }

    function displayedPositionInCheck() {
        if (gameReviewScreen.exploreMode) {
            if (gameReviewScreen.exploreInCheck !== null) return gameReviewScreen.exploreInCheck
            var candidate = gameReviewScreen.variationMoves
            if (candidate.length > 0) return chessDisplay.moveGivesCheck(candidate[candidate.length - 1])
        }
        if (gameReviewScreen.currentIndex === 0) return gameReviewScreen.initialInCheck
        return chessDisplay.moveGivesCheck(gameReviewScreen.moves[gameReviewScreen.currentIndex - 1])
    }

    function checkedKingSquare(fen, pieces) {
        return gameReviewScreen.displayedPositionInCheck()
            ? chessDisplay.kingSquare(pieces, chessDisplay.sideToMove(fen)) : ""
    }

    function explorationPrompt() {
        if (gameReviewScreen.exploreStatusCode === "checkmate") return "Checkmate — candidate line ends."
        if (gameReviewScreen.exploreStatusCode === "stalemate") return "Stalemate — candidate line ends."
        if (gameReviewScreen.exploreStatusCode === "insufficient_material") {
            return "Draw by insufficient material."
        }
        if (gameReviewScreen.exploreStatusCode === "fifty_moves") return "Fifty moves without progress."
        if (gameReviewScreen.exploreStatusCode === "check") return "Check — choose a legal reply."
        return "Tap or drag to explore."
    }

    function promotionOptionsFor(from, to) {
        var out = []
        for (var i = 0; i < gameReviewScreen.exploreLegalMoves.length; i++) {
            var move = gameReviewScreen.exploreLegalMoves[i]
            if (move.from === from && move.to === to && move.promotion) out.push(move.promotion)
        }
        return out
    }

    function promotionPieceCode(letter) {
        var piece = gameReviewScreen.pendingPromotion
            ? (gameReviewScreen.currentPieceMap[gameReviewScreen.pendingPromotion.from] || "")
            : ""
        var isWhite = piece.length > 0
            ? piece === piece.toUpperCase()
            : gameReviewScreen.sideToMove() === "white"
        return (isWhite ? "w" : "b") + letter.toUpperCase()
    }

    function requestExplorationMove(from, to) {
        if (gameReviewScreen.pendingAnalysisRequestId !== 0) return false
        if (gameReviewScreen.destinationsFrom(from).indexOf(to) === -1) return false
        var promotions = gameReviewScreen.promotionOptionsFor(from, to)
        if (promotions.length > 0) {
            gameReviewScreen.pendingPromotion = {from: from, to: to, options: promotions}
        } else {
            gameReviewScreen.submitExplorationMove(from, to, null)
        }
        gameReviewScreen.selectedSquare = ""
        return true
    }

    function onExplorationGesture(from, to) {
        if (!gameReviewScreen.exploreMode || from.length === 0 || to.length === 0) return
        if (gameReviewScreen.pendingAnalysisRequestId !== 0) return
        if (from !== to && gameReviewScreen.requestExplorationMove(from, to)) return
        if (gameReviewScreen.selectedSquare.length > 0) {
            if (gameReviewScreen.selectedSquare === to) {
                gameReviewScreen.selectedSquare = ""
                return
            }
            if (gameReviewScreen.requestExplorationMove(gameReviewScreen.selectedSquare, to)) return
        }
        gameReviewScreen.selectedSquare = gameReviewScreen.isMovablePiece(
            gameReviewScreen.currentPieceMap[to] || ""
        ) ? to : ""
    }

    // A move tapped in Game moves. In Explore the outlined one is the line's
    // root: tapping it leaves the line for that game position, as any other
    // game move does, though currentIndex stays the same.
    function selectGameMove(fenIndex) {
        if (exploreMode && fenIndex === currentIndex) rebaseExploration()
        else currentIndex = fenIndex
    }

    function rebaseExploration(openingMove) {
        if (!gameReviewScreen.exploreMode || gameReviewScreen.fens.length === 0) return
        gameReviewScreen.showVariations = false
        gameReviewScreen.exploreRootFen = gameReviewScreen.fens[gameReviewScreen.currentIndex]
        gameReviewScreen.selectVariationNode(null, openingMove)
    }

    function applyVariationLine(nodeIndex) {
        var line = VariationTree.line(activeVariation, nodeIndex, exploreRootFen)
        activeVariationNode = nodeIndex
        variationFens = line.fens
        variationMoves = line.moves
        exploreFen = line.fens[line.fens.length - 1]
    }

    function selectVariationNode(nodeIndex, openingMove, keepForward) {
        if (!keepForward) exploreForwardNodes = []
        applyVariationLine(nodeIndex)
        gameReviewScreen.loadExplorationPosition(openingMove)
    }

    function loadSavedVariations() {
        if (variationStoreState === "loading") return
        variationStoreState = "loading"
        backendSender({type: "RequestReviewVariations", review_id: reviewRequestId})
    }

    // Stop resending a snapshot that cannot fit until a deletion frees room.
    // Retrying on every move would rewrite the same refused ledger.
    function markVariationsFull() {
        variationSnapshotFull = true
        variationSaveError = "Saved variations are full for this game. Delete a line to save new moves."
    }

    // The draft keeps what this review has not saved, and stands in for the
    // game's other drafts at this archive's positions.
    function recordVariationDraft(revision, sending) {
        if (!rememberVariationDraft) return
        var unsaved = VariationTree.unsavedPositions(reviewVariations, savedReviewVariations)
        rememberVariationDraft(archiveLineHash, {gameId: pgnGameId, reviewId: reviewRequestId,
            game: game && game.game_id === pgnGameId ? game : null,
            revision: revision, requestId: sending ? revision : null, variations: unsaved,
            saved: VariationTree.savedPart(unsaved, savedReviewVariations),
            submitted: sending ? reviewVariations : null,
            error: variationSnapshotFull ? variationSaveError : ""}, fens)
    }

    function saveVariations() {
        var ready = variationStoreState === "ready"
        if (!variationStoreState || !ready && !rememberVariationDraft) return
        if (ready && !variationSnapshotFull &&
                JSON.stringify(reviewVariations).length > VariationTree.maximumSavedBytes)
            markVariationsFull()
        // A snapshot that is not sent still becomes the draft, so lines drawn
        // while the store is full or unreadable survive leaving, and deleting
        // the last of them clears the draft.
        var sending = ready && !variationSnapshotFull
        var revision = nextRequestId()
        recordVariationDraft(revision, sending)
        if (!sending) return
        pendingVariationSaveId = revision
        pendingVariationSnapshot = reviewVariations
        backendSender({type: "SaveReviewVariations", review_id: reviewRequestId,
                       request_id: revision, variations: reviewVariations})
    }

    function loadExplorationPosition(openingMove) {
        gameReviewScreen.openingMoveAfterPosition = openingMove || ""
        gameReviewScreen.exploreLegalMoves = []
        gameReviewScreen.selectedSquare = ""
        gameReviewScreen.pendingPromotion = null
        gameReviewScreen.exploreInCheck = null
        gameReviewScreen.exploreStatusCode = "playing"
        gameReviewScreen.refreshBoard()
        gameReviewScreen.sendAnalysisRequest({type: "RequestAnalysisPosition", fen: gameReviewScreen.exploreFen},
                                              "Loading legal moves…")
    }

    function sendAnalysisRequest(message, status) {
        gameReviewScreen.pendingAnalysisRequestId = gameReviewScreen.nextRequestId()
        gameReviewScreen.exploreStatus = status
        message.request_id = gameReviewScreen.pendingAnalysisRequestId
        gameReviewScreen.backendSender(message)
    }

    function submitExplorationMove(from, to, promotion) {
        gameReviewScreen.sendAnalysisRequest({type: "MakeAnalysisMove", fen: gameReviewScreen.exploreFen,
                                              from: from, to: to, promotion: promotion}, "Applying move…")
    }

    function beginExploration(openingMove) {
        if (variationStoreState === "loading") return
        gameReviewScreen.exploreMode = true
        gameReviewScreen.rebaseExploration(openingMove)
    }

    function stopExploration() {
        gameReviewScreen.exploreMode = false
        gameReviewScreen.showVariations = false
        gameReviewScreen.activeVariationNode = null
        gameReviewScreen.exploreForwardNodes = []
        gameReviewScreen.pendingAnalysisRequestId = 0
        gameReviewScreen.openingMoveAfterPosition = ""
        gameReviewScreen.exploreFen = ""
        gameReviewScreen.exploreLegalMoves = []
        gameReviewScreen.variationFens = []
        gameReviewScreen.variationMoves = []
        gameReviewScreen.selectedSquare = ""
        gameReviewScreen.pendingPromotion = null
        gameReviewScreen.exploreStatus = ""
        gameReviewScreen.exploreInCheck = null
        gameReviewScreen.exploreStatusCode = "playing"
        gameReviewScreen.refreshBoard()
    }

    // At an archived position the game move is the parent and first child, as in
    // the Lichess tree. Stopping there would need Exit and archive arrows to continue.
    function undoExplorationMove() {
        if (activeVariationNode !== null) {
            exploreForwardNodes = exploreForwardNodes.concat([activeVariationNode])
            selectVariationNode(activeVariation.nodes[activeVariationNode].parent, "", true)
        } else if (currentIndex > 0) {
            currentIndex = currentIndex - 1
        }
    }

    // The move just stepped back over comes first, at the line's archived
    // position too, so Line start or Previous followed by Next walks the same
    // line again instead of dropping it for the game. Otherwise, at an
    // archived position the game's own move comes next, as on the score
    // sheet; inside a line, the earliest saved child, as Lichess follows
    // children[0].
    function redoExplorationMove() {
        if (exploreForwardNodes.length > 0) {
            var forward = exploreForwardNodes.slice()
            var nodeIndex = forward.pop()
            exploreForwardNodes = forward
            selectVariationNode(nodeIndex, "", true)
            return
        }
        if (activeVariationNode === null && currentIndex < fens.length - 1) {
            currentIndex = currentIndex + 1
            return
        }
        var child = VariationTree.firstChild(activeVariation, activeVariationNode)
        if (child >= 0) selectVariationNode(child)
    }

    // Back to the archived position the line grew from, keeping the whole
    // line available to step forward through again.
    function exploreLineStart() {
        var forward = exploreForwardNodes.slice()
        for (var node = activeVariationNode; node !== null; node = activeVariation.nodes[node].parent)
            forward.push(node)
        if (forward.length === exploreForwardNodes.length) return
        exploreForwardNodes = forward
        selectVariationNode(null, "", true)
    }

    // The far end of what "next" would walk through, in one step: the move
    // stepped back over, then earliest children; with nothing stepped back
    // over, from an archived position the game's last move.
    function exploreLineEnd() {
        if (!canExploreNext) return
        if (exploreForwardNodes.length === 0 && activeVariationNode === null && currentIndex < fens.length - 1) {
            currentIndex = fens.length - 1
            return
        }
        var node = exploreForwardNodes.length > 0 ? exploreForwardNodes[0] : activeVariationNode
        for (var child = VariationTree.firstChild(activeVariation, node); child >= 0;
                child = VariationTree.firstChild(activeVariation, node))
            node = child
        if (node === activeVariationNode) return
        selectVariationNode(node)
    }

    function openSavedLine(ply, nodeIndex) {
        if (variationStoreState === "loading" || ply < 0 || ply >= fens.length) return
        showVariations = false
        currentIndex = ply
        if (!exploreMode) beginExploration()
        selectVariationNode(nodeIndex)
    }

    function deleteVariationFrom(nodeIndex) {
        if (!canDeleteVariation || nodeIndex === null) return
        var parent = activeVariation.nodes[nodeIndex].parent
        var updated = VariationTree.removeNode(reviewVariations, activeVariation, nodeIndex)
        reviewVariations = updated.variations
        showVariations = false
        // The smaller snapshot may fit again. The backend still refuses it if
        // lines saved for another replay of this game fill the ledger.
        variationSnapshotFull = false
        saveVariations()
        selectVariationNode(parent === null ? null : updated.remap[parent])
    }

    // `analysis` may be shorter than `moves` or empty.
    function analysisAt(plyIndex) {
        return plyIndex >= 0 && plyIndex < gameReviewScreen.analysis.length ? gameReviewScreen.analysis[plyIndex] : null
    }

    // Lichess's judgments, lightest first, with their score-sheet glyphs.
    readonly property var judgmentKinds: [
        {judgment: "Inaccuracy", noun: "inaccuracy", glyph: "?!"},
        {judgment: "Mistake", noun: "mistake", glyph: "?"},
        {judgment: "Blunder", noun: "blunder", glyph: "??"}
    ]

    // The side that played ply `plyIndex`, read from the position it was
    // played in, so a game from a custom position counts the right moves.
    function moverAt(plyIndex) {
        var fen = gameReviewScreen.fens[plyIndex]
        return fen ? chessDisplay.sideToMove(fen) : ""
    }

    function isJudgedPly(plyIndex, judgment, side) {
        var entry = gameReviewScreen.analysisAt(plyIndex)
        return entry !== null && plyIndex < gameReviewScreen.moves.length &&
            entry.judgment === judgment && gameReviewScreen.moverAt(plyIndex) === side
    }

    function judgmentCount(judgment, side) {
        var count = 0
        for (var ply = 0; ply < gameReviewScreen.moves.length; ply++) {
            if (gameReviewScreen.isJudgedPly(ply, judgment, side)) count++
        }
        return count
    }

    // lila's nodeFinder.nextGlyphSymbol: the next game move by `side` with
    // this judgment after the position `fromIndex`, wrapping round. The shown
    // move itself comes last, so a lone match is still reached. -1 if none.
    function nextJudgedIndex(judgment, side, fromIndex) {
        var positions = gameReviewScreen.fens.length
        for (var step = 1; step <= positions; step++) {
            var index = (fromIndex + step) % positions
            if (index > 0 && gameReviewScreen.isJudgedPly(index - 1, judgment, side)) return index
        }
        return -1
    }

    // Closes Review options and shows that move; the score sheet turns to
    // its line (moveReveal). A jump from Explore returns to the game.
    function jumpToJudgment(judgment, side) {
        var target = gameReviewScreen.nextJudgedIndex(judgment, side, gameReviewScreen.currentIndex)
        if (target < 0) return false
        gameReviewScreen.showReviewOptions = false
        if (gameReviewScreen.exploreMode) gameReviewScreen.stopExploration()
        gameReviewScreen.currentIndex = target
        // A lone judged move wraps round to itself, which changes nothing;
        // the sheet may still be paged away from it.
        moveReveal.restart()
        return true
    }

    readonly property string yourSide: gameReviewScreen.game
        ? chessDisplay.verifiedSide(gameReviewScreen.game.your_color) || "" : ""
    // Review options' jump rows: your own judged moves by kind. Only with a
    // known side and per-move analysis; otherwise the caption keeps counts.
    readonly property var yourJudgmentRows: {
        var side = gameReviewScreen.yourSide
        if (!side || gameReviewScreen.analysis.length === 0) return []
        return gameReviewScreen.judgmentKinds.map(function(kind) {
            return {judgment: kind.judgment, noun: kind.noun, glyph: kind.glyph,
                    count: gameReviewScreen.judgmentCount(kind.judgment, side)}
        })
    }
    // The judged game move on the board, for the panel's "Next ›".
    readonly property var shownJudgment: {
        if (gameReviewScreen.exploreMode) return null
        var ply = gameReviewScreen.currentIndex - 1
        var entry = gameReviewScreen.analysisAt(ply)
        if (!entry || !chessDisplay.judgmentSuffix(entry.judgment) || ply >= gameReviewScreen.moves.length) return null
        var side = gameReviewScreen.moverAt(ply)
        return {judgment: entry.judgment, side: side,
                count: gameReviewScreen.judgmentCount(entry.judgment, side)}
    }

    function judgmentColor(judgment) {
        if (judgment === "Blunder") return theme.judgmentBlunder
        if (judgment === "Mistake") return theme.judgmentMistake
        if (judgment === "Inaccuracy") return theme.judgmentInaccuracy
        return theme.text
    }

    // Ink for icon or label content drawn inside a BoardToolButton, matching
    // its own text states (disabled, pressed inversion, highlighted).
    function toolInk(button) {
        if (!button.enabled) return theme.textMuted
        if (button.pressed) return theme.background
        return button.highlighted ? theme.accentText : theme.text
    }

    // "14… b4" for the displayed archive move; the judgment glyph is drawn
    // beside it in its own color.
    function positionLabel() {
        if (gameReviewScreen.currentIndex === 0 || gameReviewScreen.moves.length === 0) return "Starting position"
        return chessDisplay.moveLabel(gameReviewScreen.moves, gameReviewScreen.currentIndex, gameReviewScreen.fens[0])
    }

    function exploreOriginLabel() {
        var origin = gameReviewScreen.currentIndex === 0 ? "the starting position"
            : chessDisplay.moveLabel(gameReviewScreen.moves, gameReviewScreen.currentIndex, gameReviewScreen.fens[0])
        var count = gameReviewScreen.variationMoves.length
        return "Line from " + origin + (count === 0 ? "" : " · " + count + (count === 1 ? " move" : " moves"))
    }

    // From White's side, written as Lichess's analysis board writes it
    // (lila renderEval): pawns to one decimal, capped at 99 ("+0.9",
    // "-1.2"), or "#3"/"#-2" once one side has a forced mate.
    function evalLabel(entry) {
        if (!entry) return ""
        if (entry.mate_in !== null && entry.mate_in !== undefined) {
            // Lichess exports mate zero when the side to move is already mated.
            return "#" + entry.mate_in
        }
        if (entry.eval_cp === null || entry.eval_cp === undefined) return ""
        var pawns = Math.max(Math.min(Math.round(entry.eval_cp / 10) / 10, 99), -99)
        return (pawns > 0 ? "+" : "") + pawns.toFixed(1)
    }

    function currentCloudEvaluation() {
        return gameReviewScreen.cloudEvaluationPhase === "ready"
            ? gameReviewScreen.currentCloudState.evaluation : null
    }

    function formatCloudNodes(knodes) {
        if (knodes >= 1000000) return (knodes / 1000000).toFixed(1) + "B nodes"
        if (knodes >= 1000) return (knodes / 1000).toFixed(1) + "M nodes"
        return knodes + "k nodes"
    }

    function cloudEvaluationLabel() {
        if (gameReviewScreen.cloudEvaluationPhase === "pending") {
            return "Cloud evaluation: loading…"
        }
        if (gameReviewScreen.cloudEvaluationPhase === "unavailable") {
            return "No cached cloud evaluation for this position."
        }
        if (gameReviewScreen.cloudEvaluationCoolingDown &&
                (gameReviewScreen.cloudEvaluationPhase === "" || gameReviewScreen.cloudEvaluationPhase === "failed") &&
                gameReviewScreen.cloudEvaluationCooldownMessage) {
            return gameReviewScreen.cloudEvaluationCooldownMessage
        }
        if (gameReviewScreen.cloudEvaluationPhase === "failed") {
            return gameReviewScreen.currentCloudState.message
        }
        var evaluation = gameReviewScreen.currentCloudEvaluation()
        if (!evaluation) return ""
        // Lead with the score and the engine's first choice, as Lichess's
        // ceval line does; node counts stay in the best-line dialog.
        var first = chessDisplay.moveLabel(evaluation.best_line || [], 1, gameReviewScreen.cloudFen)
        return "Cloud " + gameReviewScreen.evalLabel(evaluation) +
            " · depth " + evaluation.depth + (first ? " · best " + first : "")
    }

    function cloudEvaluationDetails() {
        var evaluation = gameReviewScreen.currentCloudEvaluation()
        if (!evaluation) return ""
        return gameReviewScreen.evalLabel(evaluation) + " · depth " + evaluation.depth +
            " · " + gameReviewScreen.formatCloudNodes(evaluation.knodes)
    }

    function cloudSlotTitle() {
        var evaluation = gameReviewScreen.currentCloudEvaluation()
        return evaluation ? "Cloud " + gameReviewScreen.evalLabel(evaluation) : "Cloud eval"
    }

    function cloudSlotDetail() {
        var evaluation = gameReviewScreen.currentCloudEvaluation()
        if (evaluation) {
            var first = chessDisplay.moveLabel(evaluation.best_line || [], 1, gameReviewScreen.cloudFen)
            return first ? "best " + first : "depth " + evaluation.depth
        }
        if (gameReviewScreen.cloudEvaluationPhase === "pending") return "loading…"
        if (gameReviewScreen.cloudEvaluationPhase === "unavailable") return "not cached"
        if (gameReviewScreen.cloudEvaluationCoolingDown) return "paused"
        if (gameReviewScreen.cloudEvaluationPhase === "failed") return "try again"
        return ""
    }

    // Panel copy for cloud problems only: the slot already shows loading,
    // "not cached" and the result itself.
    function cloudNoticeText() {
        var phase = gameReviewScreen.cloudEvaluationPhase
        if (phase === "ready" || phase === "pending" || phase === "unavailable") return ""
        return gameReviewScreen.cloudEvaluationLabel()
    }

    function accuracyLabel() {
        var accuracy = chessDisplay.playerAnalysisValue(gameReviewScreen.game && gameReviewScreen.game.your_analysis,
                                                        "accuracy")
        return accuracy === null ? "" : "Accuracy " + accuracy + "%"
    }

    function requestCloudEvaluation() {
        if (!gameReviewScreen.canRequestCloudEvaluation) return
        var fen = gameReviewScreen.cloudFen
        var requestId = gameReviewScreen.nextRequestId()
        gameReviewScreen.setCloudState(fen, {phase: "pending", requestId: requestId})
        gameReviewScreen.backendSender({type: "RequestCloudEvaluation", fen: fen, request_id: requestId,
                                       review_id: gameReviewScreen.reviewRequestId || null})
    }

    function setCloudState(fen, state) {
        var states = Object.assign({}, gameReviewScreen.cloudEvaluationByFen)
        states[fen] = state
        gameReviewScreen.cloudEvaluationByFen = states
    }

    function handleCloudReply(msg) {
        var state = gameReviewScreen.cloudEvaluationByFen[msg.requested_fen]
        if (!state || state.phase !== "pending" || state.requestId !== msg.request_id) return
        if (msg.type === "CloudEvaluation") {
            gameReviewScreen.setCloudState(msg.requested_fen, {phase: "ready", evaluation: msg.evaluation})
            gameReviewScreen.refreshOverlay()
        } else if (msg.type === "CloudEvaluationUnavailable") {
            gameReviewScreen.setCloudState(msg.requested_fen, {phase: "unavailable"})
        } else {
            gameReviewScreen.setCloudState(msg.requested_fen, {
                phase: "failed", message: msg.message || "Could not load cloud evaluation. Try again."
            })
        }
    }

    function requestOpeningStatistics() {
        var fen = currentFen()
        if (!fen || !reviewRequestId || openingExplorerCoolingDown ||
                (currentOpeningLookup && currentOpeningLookup.phase !== "failed")) return
        var cache = Object.assign({}, openingLookups)
        if (pendingOpeningLookup) delete cache[pendingOpeningLookup.key]
        var requestId = nextRequestId()
        pendingOpeningLookup = {key: openingLookupKey, requestId: requestId, database: explorerDatabase, fen: fen}
        cache[openingLookupKey] = {phase: "pending"}
        openingLookups = cache
        // The path identifies transposed openings. FEN alone can omit their name,
        // while game ID alone cannot describe a position in a candidate line.
        var played = moves.slice(0, currentIndex)
        if (exploreMode) played = played.concat(variationMoves)
        backendSender({type: "RequestOpeningExplorer", request_id: requestId, review_id: reviewRequestId,
                       database: explorerDatabase, fen: fen, root_fen: fens[0], played_san: played})
    }

    function handleOpeningReply(msg) {
        var pending = pendingOpeningLookup
        if (!pending || msg.review_id !== reviewRequestId || msg.request_id !== pending.requestId ||
                msg.database !== pending.database || msg.fen !== pending.fen) return
        pendingOpeningLookup = null
        var cache = Object.assign({}, openingLookups)
        if (msg.type === "OpeningExplorer") cache[pending.key] = {phase: "ready", data: msg.data}
        else cache[pending.key] = {phase: "failed", message: msg.message || "Could not load opening statistics."}
        openingLookups = cache
    }

    function submitOpeningMove(uci) {
        submitExplorationMove(uci.slice(0, 2), uci.slice(2, 4), uci[4] || null)
    }

    function tryOpeningMove(uci) {
        if (!canTryOpeningMove || !currentOpeningLookup || currentOpeningLookup.phase !== "ready" ||
                !currentOpeningLookup.data.moves.some(function(move) { return move.uci === uci })) return
        showOpeningExplorer = false
        if (exploreMode) submitOpeningMove(uci)
        else beginExploration(uci)
    }

    // The score sheet's lines. A Repeater given this array rebuilt every
    // line whenever a line's text changed, and opening a replay sets its
    // moves, clocks and analysis in turn (main.qml's onLoaded): three builds
    // of the whole sheet, about two thirds of the time to open a long game.
    readonly property var sheetRows: moveRows()

    function moveRows() {
        return chessDisplay.moveRows(
            gameReviewScreen.moves,
            gameReviewScreen.clockMs,
            gameReviewScreen.analysis,
            gameReviewScreen.fens[0]
        )
    }

    function resultColor(result) {
        if (result === "win") return theme.winText
        if (result === "loss") return theme.lossText
        return theme.drawText
    }

    function gameDetailsLabel() {
        return chessDisplay.archiveDetailsLabel(gameReviewScreen.game)
    }

    // Top bar (main.qml): title and Back, which also closes this replay.
    readonly property string navigationTitle: "Review"
    readonly property string navigationBackLabel: "History"

    function navigateBack() {
        gameReviewScreen.closeReviewSession()
        gameReviewScreen.returnToGameHistory()
    }

    function goFirst() { gameReviewScreen.currentIndex = 0 }
    function goPrev() { gameReviewScreen.currentIndex = Math.max(0, gameReviewScreen.currentIndex - 1) }
    function goNext() { gameReviewScreen.currentIndex = Math.min(gameReviewScreen.fens.length - 1, gameReviewScreen.currentIndex + 1) }
    function goLast() { gameReviewScreen.currentIndex = gameReviewScreen.fens.length - 1 }

    // A landscape surface (the reMarkable UI turns with a Type Folio, and
    // AppLoad sizes the app to it) leaves the stacked board a strip, as on
    // the live board (BoardScreen.sideLayout): the board then takes the full
    // height at the left and the header, the navigation, the position panel
    // and the score sheet stack in a panel beside it. Whichever arrangement
    // gives the larger board wins. Neither room reads the board's own place.
    readonly property real stackedBoardRoom: Math.min(gameReviewScreen.width - 2 * theme.pageSideMargin,
        gameReviewScreen.height - theme.spacingXs -
        (reviewHeader.height > 0 ? reviewHeader.height + boardArea.spacing : 0) -
        boardArea.spacing * 2 - navigationStrip.height - positionPanel.minimumHeight -
        moveList.anchors.topMargin - moveList.anchors.bottomMargin - moveList.reservedHeight)
    readonly property real sideBoardRoom: Math.min(gameReviewScreen.height - 2 * theme.spacingXs,
        gameReviewScreen.width - 3 * theme.pageSideMargin - theme.reviewSidePanelMinWidth)
    readonly property bool sideLayout: sideBoardRoom > stackedBoardRoom
    // Whole-pixel squares beside the panel (grid.width in sideLayout).
    readonly property int sideBoardSize: Math.floor(Math.max(0, sideBoardRoom) / 8) * 8
    // From the rooms, not grid.width: the stacked grid follows boardArea,
    // which this places, so reading it re-enters this binding while the
    // layout turns and leaves the panel over the board.
    readonly property real panelX: sideLayout ? 2 * theme.pageSideMargin + sideBoardSize : theme.pageSideMargin

    Column {
        id: boardArea
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: theme.pageSideMargin
        anchors.leftMargin: gameReviewScreen.panelX
        anchors.topMargin: theme.spacingXs
        spacing: theme.spacingXs

        // Result, rating change and opponent over a single summary line; Back
        // lives in the top bar. The opening and full details live in the
        // position panel at the start and in Menu, so nothing wraps here.
        Item {
            id: reviewHeader
            width: parent.width
            height: headerCopy.height

            Column {
                id: headerCopy
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Row {
                    id: reviewHeading
                    width: parent.width
                    spacing: theme.spacingSmall
                    visible: gameReviewScreen.game !== null
                    Text {
                        id: reviewResult
                        objectName: "reviewResult"
                        text: gameReviewScreen.game ? chessDisplay.resultLabel(gameReviewScreen.game.result) : ""
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontBody
                        font.bold: true
                        color: gameReviewScreen.game ? gameReviewScreen.resultColor(gameReviewScreen.game.result) : theme.text
                    }
                    // Your own rating change from this one game (rated games only).
                    Text {
                        id: reviewRatingChange
                        objectName: "reviewRatingChange"
                        y: reviewResult.baselineOffset - baselineOffset
                        visible: gameReviewScreen.game !== null && gameReviewScreen.game.result !== "aborted" &&
                            gameReviewScreen.game.rated !== false &&
                            gameReviewScreen.game.rating_diff !== null && gameReviewScreen.game.rating_diff !== undefined
                        text: gameReviewScreen.game ? chessDisplay.ratingChangeLabel(gameReviewScreen.game.rating_diff) : ""
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontLabel
                        font.bold: true
                        color: !gameReviewScreen.game || !gameReviewScreen.game.rating_diff ? theme.textMuted
                            : gameReviewScreen.game.rating_diff > 0 ? theme.winText : theme.lossText
                    }
                    Row {
                        id: reviewOpponent
                        // A Row has no baseline of its own; line its text up with the result's.
                        y: reviewResult.baselineOffset - reviewOpponentName.baselineOffset
                        spacing: theme.spacingXs
                        width: Math.max(0, reviewHeading.width - reviewResult.width - reviewHeading.spacing -
                            (reviewRatingChange.visible ? reviewRatingChange.width + reviewHeading.spacing : 0))

                        Text {
                            id: reviewOpponentName
                            objectName: "reviewOpponentName"
                            // Eliding the combined label hides the rating, while wrapping pushes the board down.
                            width: Math.min(Math.ceil(implicitWidth), Math.max(0, reviewOpponent.width -
                                (reviewOpponentRating.visible ? reviewOpponentRating.width + reviewOpponent.spacing : 0)))
                            text: chessDisplay.opponentLabel(gameReviewScreen.game)
                            textFormat: Text.PlainText
                            maximumLineCount: 1
                            elide: Text.ElideRight
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontLabel
                            color: theme.text
                        }

                        Text {
                            id: reviewOpponentRating
                            objectName: "reviewOpponentRating"
                            visible: text.length > 0
                            text: gameReviewScreen.game && gameReviewScreen.game.opponent_rating
                                ? "(" + gameReviewScreen.game.opponent_rating +
                                  (gameReviewScreen.game.opponent_provisional === true ? "?" : "") + ")" : ""
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontLabel
                            color: theme.textMuted
                        }
                    }
                }

                Text {
                    objectName: "reviewGameDetails"
                    visible: text.length > 0
                    text: chessDisplay.archiveSummaryLabel(gameReviewScreen.game)
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    width: parent.width
                    color: theme.textMuted
                }
            }
        }

        // The board's place in the stack; beside the board (sideLayout) the
        // board sits at the left and the column is the panel.
        Item {
            id: boardSlot
            width: parent.width
            height: gameReviewScreen.sideLayout ? 0 : grid.height
            visible: !gameReviewScreen.sideLayout
        }

        // Navigation directly under the board (first, previous, next, last as
        // on Lichess's analysis board): icon-only glyphs from the bundled icon
        // font at 72 px, where the design grid lands on whole pixels.
        Item {
            id: navigationStrip
            width: parent.width
            height: theme.touchTarget
            // Seven shared slots, so the arrows and Lines stay put when Explore
            // toggles. The narrowest slot still clears the touch target.
            readonly property real unit: (width - theme.spacingXs * 6) / 7.95

            Row {
                anchors.fill: parent
                spacing: theme.spacingXs
                visible: !gameReviewScreen.exploreMode

                BoardToolButton {
                    objectName: "reviewMenuButton"
                    width: navigationStrip.unit * 1.1
                    text: "Menu"
                    onClicked: gameReviewScreen.showReviewOptions = true
                }
                BoardToolButton {
                    objectName: "beginExplorationButton"
                    width: navigationStrip.unit * 1.35
                    text: gameReviewScreen.variationStoreState === "loading" ? "Loading…" : "Explore"
                    enabled: gameReviewScreen.variationStoreState !== "loading"
                    onClicked: gameReviewScreen.beginExploration()
                }
                BoardToolButton {
                    id: firstButton
                    objectName: "reviewFirstButton"
                    width: navigationStrip.unit
                    text: "First"
                    enabled: gameReviewScreen.currentIndex > 0
                    icon.name: "first"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.goFirst()
                }
                BoardToolButton {
                    id: previousButton
                    objectName: "reviewPreviousButton"
                    width: navigationStrip.unit * 1.2
                    text: "Previous"
                    enabled: gameReviewScreen.currentIndex > 0
                    icon.name: "previous"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.goPrev()
                }
                BoardToolButton {
                    id: nextButton
                    objectName: "reviewNextButton"
                    width: navigationStrip.unit * 1.2
                    text: "Next"
                    enabled: gameReviewScreen.currentIndex < gameReviewScreen.fens.length - 1
                    icon.name: "next"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.goNext()
                }
                BoardToolButton {
                    id: lastButton
                    objectName: "reviewLastButton"
                    width: navigationStrip.unit
                    text: "Last"
                    enabled: gameReviewScreen.currentIndex < gameReviewScreen.fens.length - 1
                    icon.name: "last"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.goLast()
                }
                // Saved branches stay reachable from any move of the game.
                BoardToolButton {
                    objectName: "archiveVariationsButton"
                    width: navigationStrip.unit * 1.1
                    text: "Lines"
                    enabled: gameReviewScreen.variationStoreState !== "loading" &&
                             (gameReviewScreen.hasSavedLines || gameReviewScreen.variationLoadError.length > 0)
                    onClicked: gameReviewScreen.showVariations = true
                }
            }

            // Explore keeps the same slots: the chevrons walk the candidate
            // line (back to its root, one move back, forward, to its end). At
            // the game's own position they follow the game, as on Lichess.
            Row {
                anchors.fill: parent
                spacing: theme.spacingXs
                visible: gameReviewScreen.exploreMode

                BoardToolButton {
                    width: navigationStrip.unit * 1.1
                    text: "Menu"
                    onClicked: gameReviewScreen.showReviewOptions = true
                }
                BoardToolButton {
                    objectName: "stopExplorationButton"
                    width: navigationStrip.unit * 1.35
                    text: "Exit"
                    highlighted: true
                    onClicked: gameReviewScreen.stopExploration()
                }
                BoardToolButton {
                    id: lineStartButton
                    objectName: "variationLineStartButton"
                    width: navigationStrip.unit
                    text: "Line start"
                    enabled: gameReviewScreen.variationMoves.length > 0
                    icon.name: "first"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.exploreLineStart()
                }
                BoardToolButton {
                    id: variationPreviousButton
                    objectName: "previousVariationPositionButton"
                    width: navigationStrip.unit * 1.2
                    text: "Previous"
                    enabled: gameReviewScreen.canExplorePrevious
                    icon.name: "previous"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.undoExplorationMove()
                }
                BoardToolButton {
                    id: variationNextButton
                    objectName: "nextVariationPositionButton"
                    width: navigationStrip.unit * 1.2
                    text: "Next"
                    enabled: gameReviewScreen.canExploreNext
                    icon.name: "next"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.redoExplorationMove()
                }
                BoardToolButton {
                    id: lineEndButton
                    objectName: "variationLineEndButton"
                    width: navigationStrip.unit
                    text: "Line end"
                    enabled: gameReviewScreen.canExploreNext
                    icon.name: "last"
                    icon.width: theme.iconSizeLarge
                    iconOnly: true
                    onClicked: gameReviewScreen.exploreLineEnd()
                }
                BoardToolButton {
                    objectName: "showVariationsButton"
                    width: navigationStrip.unit * 1.1
                    text: "Lines"
                    enabled: gameReviewScreen.hasSavedLines ||
                             gameReviewScreen.variationLoadError.length > 0 ||
                             gameReviewScreen.variationSaveError.length > 0
                    onClicked: gameReviewScreen.showVariations = true
                }
            }
        }

        // What the displayed position means: the move and its stored engine
        // score, Lichess's judgment, then the cloud result. Fixed rows keep the
        // score sheet still while stepping; only rare notices add a line, and
        // they sit below the board so the board never moves.
        Item {
            id: positionPanel
            objectName: "reviewPositionPanel"
            width: parent.width
            readonly property real labelLine: Math.ceil(theme.fontLabel * 1.2)
            readonly property real smallLine: Math.ceil(theme.fontSmall * 1.2)
            // Two rows beside the cloud slot: what this position is, then what
            // the analysis says about it. The cloud result lives in its slot.
            readonly property real minimumHeight: Math.max(theme.touchTarget, labelLine + smallLine)
            readonly property bool atStart: !gameReviewScreen.exploreMode && gameReviewScreen.currentIndex === 0
            height: Math.max(minimumHeight, panelCopy.height)

            Column {
                id: panelCopy
                anchors.left: parent.left
                anchors.right: nextJudgmentButton.visible ? nextJudgmentButton.left : cloudActions.left
                anchors.rightMargin: theme.spacingSmall

                Item {
                    width: parent.width
                    height: positionPanel.labelLine

                    Row {
                        anchors.left: parent.left
                        anchors.right: archiveEval.left
                        anchors.rightMargin: theme.spacingSmall
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 0
                        Text {
                            id: positionStatus
                            objectName: "reviewPositionStatus"
                            width: Math.min(implicitWidth, parent.width - positionGlyph.width)
                            text: gameReviewScreen.exploreMode
                                ? gameReviewScreen.exploreStatus
                                : gameReviewScreen.positionLabel()
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontLabel
                            font.bold: true
                            textFormat: Text.PlainText
                            maximumLineCount: 1
                            elide: Text.ElideRight
                            color: theme.text
                        }
                        Text {
                            id: positionGlyph
                            objectName: "reviewPositionGlyph"
                            visible: text.length > 0
                            text: gameReviewScreen.exploreMode ? ""
                                : chessDisplay.judgmentSuffix(gameReviewScreen.displayedArchiveAnalysis
                                    ? gameReviewScreen.displayedArchiveAnalysis.judgment : null)
                            font.family: theme.fontFamily
                            font.pixelSize: theme.fontLabel
                            font.bold: true
                            color: gameReviewScreen.judgmentColor(gameReviewScreen.displayedArchiveAnalysis
                                ? gameReviewScreen.displayedArchiveAnalysis.judgment : null)
                        }
                    }

                    Text {
                        id: archiveEval
                        objectName: "reviewArchiveEval"
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !gameReviewScreen.exploreMode
                        text: positionPanel.atStart
                            ? gameReviewScreen.accuracyLabel()
                            : gameReviewScreen.evalLabel(gameReviewScreen.displayedArchiveAnalysis)
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontLabel
                        font.bold: !positionPanel.atStart
                        color: theme.text
                    }
                }

                // Explore names the archived position the candidate line grew
                // from, so the board never looks like an unexplained game move.
                Text {
                    objectName: "reviewExploreOrigin"
                    // At the archived position the judgment of the move there
                    // says more, and keeps the panel to two rows.
                    visible: gameReviewScreen.exploreMode && !gameReviewScreen.displayedArchiveAnalysis
                    text: gameReviewScreen.exploreOriginLabel()
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    width: parent.width
                    color: theme.textMuted
                }

                // One line, so stepping onto a judged move never moves the
                // score sheet. Lichess's long mate comments are shortened
                // (ChessDisplay.judgmentComment) and the suggested line
                // drops whole moves until the row fits; a first move still
                // too wide elides, and the badge and arrow keep the meaning.
                Text {
                    id: reviewMoveJudgment
                    objectName: "reviewMoveJudgment"
                    visible: text.length > 0
                    text: chessDisplay.judgmentText(gameReviewScreen.displayedArchiveAnalysis,
                                                    gameReviewScreen.currentIndex, gameReviewScreen.fens[0],
                                                    function(candidate) {
                                                        return gameReviewScreen.laidOutFits(candidate, wholeJudgment,
                                                                                            reviewMoveJudgment.width)
                                                    })
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    width: parent.width
                    color: gameReviewScreen.judgmentColor(
                        gameReviewScreen.displayedArchiveAnalysis
                            ? gameReviewScreen.displayedArchiveAnalysis.judgment : null
                    )
                }

                // At the start there is no move to describe, so the panel
                // summarizes the game instead: opening, then your accuracy.
                // Lichess's longest names run past the line; they are cut
                // between words, as History's cards cut them ("Accelerated
                // London System…", not "London Sy…"). Review options show the
                // whole name.
                Text {
                    id: reviewOpeningName
                    objectName: "reviewOpeningName"
                    visible: positionPanel.atStart && text.length > 0
                    text: {
                        // advanceWidth() is a call, so name the font to re-fit when it changes.
                        var metricsFont = judgmentMetrics.font
                        return chessDisplay.fitAtWordBoundary(wholeOpening.text, function(candidate) {
                            return gameReviewScreen.laidOutFits(candidate, wholeOpening, reviewOpeningName.width)
                        })
                    }
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    maximumLineCount: 1
                    elide: Text.ElideRight
                    width: parent.width
                    color: theme.text
                }

                Text {
                    objectName: "reviewCloudNotice"
                    visible: text.length > 0
                    text: gameReviewScreen.cloudNoticeText()
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    width: parent.width
                    wrapMode: Text.Wrap
                    color: gameReviewScreen.cloudEvaluationPhase === "failed"
                        ? theme.errorText
                        : theme.text
                }

                Text {
                    objectName: "variationRecoveryNotice"
                    width: parent.width
                    visible: text.length > 0
                    text: gameReviewScreen.variationRecoveryNotice
                    color: theme.errorText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                }

                Text {
                    objectName: "variationSetAsideNotice"
                    width: parent.width
                    visible: text.length > 0
                    text: gameReviewScreen.variationSetAsideNotice
                    color: theme.text
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                }

                Text {
                    objectName: "reviewVariationStorageStatus"
                    width: parent.width
                    visible: gameReviewScreen.exploreMode && text.length > 0
                    text: gameReviewScreen.variationStorageError
                    color: theme.errorText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                }
            }

            // lila's jump to the next move of this kind by the same side,
            // beside the judgment it continues. Disabled when this is the
            // side's only one.
            BoardToolButton {
                id: nextJudgmentButton
                objectName: "reviewNextJudgmentButton"
                anchors.right: cloudActions.left
                anchors.rightMargin: theme.spacingXs
                anchors.top: cloudActions.top
                width: theme.reviewNextJudgmentWidth
                visible: gameReviewScreen.shownJudgment !== null
                enabled: visible && gameReviewScreen.shownJudgment.count > 1
                text: "Next ›"
                Accessible.name: gameReviewScreen.shownJudgment
                    ? "Next " + gameReviewScreen.shownJudgment.judgment.toLowerCase() : "Next"
                onClicked: gameReviewScreen.jumpToJudgment(gameReviewScreen.shownJudgment.judgment,
                                                           gameReviewScreen.shownJudgment.side)
            }

            // One slot for the cloud: ask for this position's evaluation, then
            // show its score and first move and open the full best line.
            Item {
                id: cloudActions
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: Math.max(0, (positionPanel.minimumHeight - height) / 2)
                width: theme.touchTarget * 2.5
                height: theme.touchTarget

                BoardToolButton {
                    id: cloudShortcut
                    objectName: "cloudEvaluationShortcut"
                    anchors.fill: parent
                    visible: gameReviewScreen.cloudBestMoves.length === 0
                    text: gameReviewScreen.cloudSlotTitle()
                    enabled: gameReviewScreen.canRequestCloudEvaluation
                    contentItem: Item {
                        Column {
                            anchors.centerIn: parent
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: cloudShortcut.text
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                font.bold: gameReviewScreen.currentCloudEvaluation() !== null
                                color: gameReviewScreen.toolInk(cloudShortcut)
                            }
                            Text {
                                objectName: "cloudSlotDetail"
                                anchors.horizontalCenter: parent.horizontalCenter
                                visible: text.length > 0
                                text: gameReviewScreen.cloudSlotDetail()
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                color: gameReviewScreen.toolInk(cloudShortcut)
                            }
                        }
                    }
                    onClicked: gameReviewScreen.requestCloudEvaluation()
                }
                BoardToolButton {
                    id: cloudBestLine
                    objectName: "cloudBestLineButton"
                    anchors.fill: parent
                    visible: gameReviewScreen.cloudBestMoves.length > 0
                    text: gameReviewScreen.cloudSlotTitle()
                    contentItem: Item {
                        Column {
                            anchors.centerIn: parent
                            width: parent.width
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: cloudBestLine.text
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                font.bold: true
                                elide: Text.ElideRight
                                color: gameReviewScreen.toolInk(cloudBestLine)
                            }
                            Text {
                                objectName: "cloudBestLineDetail"
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                text: gameReviewScreen.cloudSlotDetail()
                                font.family: theme.fontFamily
                                font.pixelSize: theme.fontSmall
                                elide: Text.ElideRight
                                color: gameReviewScreen.toolInk(cloudBestLine)
                            }
                        }
                    }
                    onClicked: gameReviewScreen.showCloudLine = true
                }
            }
        }
    }

    Item {
        id: boardSection
        x: gameReviewScreen.sideLayout ? theme.pageSideMargin : boardArea.x
        y: boardArea.y + (gameReviewScreen.sideLayout ? 0 : boardSlot.y)
        width: gameReviewScreen.sideLayout ? grid.width : boardArea.width
        height: grid.height
        // Size the board from fixed reservations so neither coordinates,
        // notices, nor a judgment line can resize or move it; the score
        // sheet keeps at least `reservedLines` lines and absorbs the rest.
        readonly property real availableHeight: gameReviewScreen.height - boardArea.y - boardSlot.y -
            boardArea.spacing * 2 - navigationStrip.height -
            positionPanel.minimumHeight - moveList.anchors.topMargin -
            moveList.anchors.bottomMargin - moveList.reservedHeight

        Item {
            id: boardSurface
            // Coordinates sit inside the edge squares, so the board needs no
            // gutter and centers on the canvas.
            x: Math.round((parent.width - width) / 2)
            width: grid.width
            height: grid.height

        Grid {
            id: grid
            columns: 8
            rows: 8
            // A multiple of eight puts every square on whole pixels.
            // Same rule as the live board: content width or the room left,
            // so a finished game opens its review at the size it was played.
            width: gameReviewScreen.sideLayout ? gameReviewScreen.sideBoardSize : Math.max(0, Math.floor(Math.min(
                boardArea.width,
                boardSection.availableHeight
            ) / 8) * 8)
            height: width

            Repeater {
                model: 64
                BoardSquare {
                    required property int index
                    objectName: "boardSquare-" + squareName
                    width: grid.width / 8
                    height: grid.height / 8
                    property int fileIdx: index % 8
                    property int rankIdx: Math.floor(index / 8)
                    squareName: gameReviewScreen.fr.files[fileIdx] + gameReviewScreen.fr.ranks[rankIdx]
                    isLight: (fileIdx + rankIdx) % 2 === 0
                    darkMode: gameReviewScreen.darkMode
                    lightSquareColor: boardStyle.lightSquare
                    darkSquareColor: boardStyle.darkSquare
                    checkSquareColor: boardStyle.checkSquare
                    lastMoveSquareColor: boardStyle.lastMoveSquare
                    inkColor: boardStyle.ink
                    rankLabel: gameReviewScreen.showCoordinates && fileIdx === 0 ? gameReviewScreen.fr.ranks[rankIdx] : ""
                    fileLabel: gameReviewScreen.showCoordinates && rankIdx === 7 ? gameReviewScreen.fr.files[fileIdx] : ""
                    // Beside the panel, as on the live board, labels keep
                    // the small-text floor on the smaller squares.
                    coordinateMinimumSize: gameReviewScreen.sideLayout ? theme.fontSmall : 22
                    pieceSet: gameReviewScreen.pieceSet
                    pieceCode: gameReviewScreen.pieceCodeFor(gameReviewScreen.currentPieceMap[squareName] || "")
                    isHighlighted: isSelected || isLegalDestination
                    isSelected: gameReviewScreen.exploreMode &&
                        gameReviewScreen.selectedSquare === squareName
                    isLegalDestination: gameReviewScreen.exploreMode &&
                        !gameReviewScreen.minimalHighlights &&
                        gameReviewScreen.selectedDestinationLookup[squareName] === true
                    isLastMove: gameReviewScreen.highlightLastMove &&
                        gameReviewScreen.lastMoveSquareLookup[squareName] === true
                    isCheckSquare: squareName === gameReviewScreen.checkedSquare
                    flashRefresh: gameReviewScreen.flashSquareLookup[squareName] === true
                }
            }
        }

        MouseArea {
            anchors.fill: grid
            enabled: gameReviewScreen.exploreMode
            property string pressSquare: ""
            property real pressX: 0
            property real pressY: 0
            preventStealing: true
            onPressed: (mouse) => {
                pressSquare = gameReviewScreen.squareAtBoardPoint(mouse.x, mouse.y)
                pressX = mouse.x
                pressY = mouse.y
            }
            onReleased: (mouse) => {
                var releaseSquare = gameReviewScreen.squareAtBoardPoint(mouse.x, mouse.y)
                var dx = mouse.x - pressX
                var dy = mouse.y - pressY
                if (dx * dx + dy * dy < theme.boardDragThreshold * theme.boardDragThreshold) {
                    releaseSquare = pressSquare
                }
                gameReviewScreen.onExplorationGesture(pressSquare, releaseSquare)
                pressSquare = ""
            }
            onCanceled: pressSquare = ""
        }

        // Static marks over the squares, repainted only when the
        // overlay changes. No input: taps reach the board beneath.
        BoardArrows {
            id: reviewArrows
            objectName: "reviewBoardArrows"
            anchors.fill: grid
            arrows: gameReviewScreen.overlayArrows
            displayOrder: gameReviewScreen.fr
            outerInk: theme.reviewArrowHalo
            innerInk: theme.reviewBestArrow
        }

        // The judged move's glyph in its destination's top-right corner,
        // where no coordinate sits: a paper disc with an ink ring.
        Rectangle {
            id: judgmentBadge
            objectName: "reviewJudgmentBadge"
            readonly property var place: gameReviewScreen.overlayBadge
                ? gameReviewScreen.badgeRect(gameReviewScreen.overlayBadge.square) : null
            readonly property string square: gameReviewScreen.overlayBadge
                ? gameReviewScreen.overlayBadge.square : ""
            visible: place !== null
            x: place ? place.x : 0
            y: place ? place.y : 0
            width: gameReviewScreen.badgeDiameter
            height: width
            radius: width / 2
            color: theme.reviewBadgePaper
            border.width: theme.reviewBadgeRingWidth
            border.color: theme.reviewBadgeRing

            Text {
                objectName: "reviewJudgmentBadgeGlyph"
                anchors.fill: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: gameReviewScreen.overlayBadge ? gameReviewScreen.overlayBadge.glyph : ""
                font.family: theme.fontFamily
                font.pixelSize: Math.max(theme.fontCaption, Math.round(parent.width * 0.58))
                font.bold: true
                color: gameReviewScreen.badgeInk(gameReviewScreen.overlayBadge
                    ? gameReviewScreen.overlayBadge.judgment : "")
            }
        }

        }
    }

    // The paged dialog keeps the board fixed. Inline lines displace notation,
    // while a separate screen loses the position being explored.
    VariationDialog {
        anchors.fill: parent
        visible: gameReviewScreen.showVariations
        darkMode: gameReviewScreen.darkMode
        lines: visible ? VariationTree.tipRows(gameReviewScreen.activeVariation) : []
        linesPly: gameReviewScreen.currentIndex
        otherLines: visible ? VariationTree.savedRows(gameReviewScreen.reviewVariations).filter(function(line) {
            return line.ply !== gameReviewScreen.currentIndex
        }) : []
        currentNode: gameReviewScreen.activeVariationNode
        showGamePosition: gameReviewScreen.exploreMode
        gamePositionLabel: gameReviewScreen.currentIndex === 0
            ? "Starting position" : "Game position after " + gameReviewScreen.positionLabel()
        deleteLabel: visible && gameReviewScreen.canDeleteVariation
            ? "Delete from " + VariationTree.numberedLine(gameReviewScreen.variationStartFen,
                  gameReviewScreen.variationMoves.slice(-1), gameReviewScreen.variationMoves.length - 1)
            : ""
        deleteCount: visible && gameReviewScreen.canDeleteVariation
            ? VariationTree.subtreeSize(gameReviewScreen.activeVariation, gameReviewScreen.activeVariationNode) : 0
        storageError: gameReviewScreen.variationStorageError
        showRetryLoad: gameReviewScreen.variationLoadError.length > 0
        loadingSaved: gameReviewScreen.variationStoreState === "loading"
        canRetrySave: gameReviewScreen.variationStoreState === "ready" &&
                      gameReviewScreen.variationSaveError.length > 0 &&
                      !gameReviewScreen.variationSnapshotFull &&
                      gameReviewScreen.pendingVariationSaveId === 0
        onSelected: (nodeIndex) => gameReviewScreen.openSavedLine(gameReviewScreen.currentIndex, nodeIndex)
        onOpenedLine: (ply, nodeIndex) => gameReviewScreen.openSavedLine(ply, nodeIndex)
        onDeleteConfirmed: gameReviewScreen.deleteVariationFrom(gameReviewScreen.activeVariationNode)
        onRetryLoad: gameReviewScreen.loadSavedVariations()
        onRetrySave: gameReviewScreen.saveVariations()
        onDismissed: gameReviewScreen.showVariations = false
    }

    AppDialog {
        anchors.fill: parent
        visible: gameReviewScreen.showReviewOptions
        darkMode: gameReviewScreen.darkMode
        title: "Review options"
        onDismissed: gameReviewScreen.showReviewOptions = false

                // The header keeps one summary line; the complete details and
                // your full analysis stay one tap away here.
                Text {
                    objectName: "reviewMenuDetails"
                    width: parent.width
                    visible: text.length > 0
                    text: gameReviewScreen.gameDetailsLabel()
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                    color: theme.text
                }
                // Accuracy and average loss stay a caption; the counts become
                // rows that jump to your next such move (lila's summary).
                Text {
                    objectName: "reviewPlayerAnalysis"
                    width: parent.width
                    visible: text.length > 0
                    text: chessDisplay.playerAnalysisLabel(gameReviewScreen.game && gameReviewScreen.game.your_analysis,
                                                           true, gameReviewScreen.yourJudgmentRows.length > 0)
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                    color: theme.textMuted
                }
                Repeater {
                    model: gameReviewScreen.yourJudgmentRows
                    ListRow {
                        required property var modelData
                        objectName: "reviewNext" + modelData.judgment
                        darkMode: gameReviewScreen.darkMode
                        title: "Next " + modelData.noun + " " + modelData.glyph + " (" + modelData.count + ")"
                        enabled: modelData.count > 0
                        onClicked: gameReviewScreen.jumpToJudgment(modelData.judgment, gameReviewScreen.yourSide)
                    }
                }
                // Lichess's summary lists both players; the opponent's stays a caption.
                Text {
                    objectName: "reviewOpponentAnalysis"
                    width: parent.width
                    visible: text.length > 0
                    text: chessDisplay.playerAnalysisLabel(gameReviewScreen.game && gameReviewScreen.game.opponent_analysis,
                                                           true, false, "Opponent's")
                    textFormat: Text.PlainText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    wrapMode: Text.WordWrap
                    color: theme.textMuted
                }
                SettingsToggle {
                    objectName: "reviewShowArrowsToggle"
                    darkMode: gameReviewScreen.darkMode
                    label: "Show arrows"
                    description: "Best move and cloud line on the board"
                    value: gameReviewScreen.showArrows
                    onToggled: gameReviewScreen.showArrows = !gameReviewScreen.showArrows
                }
                AppButton {
                    objectName: "openOpeningExplorerButton"
                    width: parent.width
                    text: "Opening explorer"
                    enabled: gameReviewScreen.reviewRequestId > 0 && gameReviewScreen.currentFen().length > 0
                    onClicked: {
                        gameReviewScreen.showReviewOptions = false
                        gameReviewScreen.showOpeningExplorer = true
                        gameReviewScreen.requestOpeningStatistics()
                    }
                }
                AppButton {
                    objectName: "requestCloudEvaluationButton"
                    width: parent.width
                    text: gameReviewScreen.currentCloudEvaluation() !== null
                        ? "Cloud evaluation loaded"
                        : gameReviewScreen.cloudEvaluationPhase === "unavailable"
                            ? "No cloud evaluation cached"
                            : gameReviewScreen.cloudEvaluationPhase === "pending"
                                ? "Loading cloud evaluation…"
                                : gameReviewScreen.cloudEvaluationCoolingDown
                                    ? "Cloud evaluation paused" : "Cloud evaluation"
                    enabled: gameReviewScreen.canRequestCloudEvaluation
                    onClicked: {
                        gameReviewScreen.requestCloudEvaluation()
                        gameReviewScreen.showReviewOptions = false
                    }
                }
                AppButton {
                    objectName: "flipBoardButton"
                    width: parent.width
                    text: "Flip board"
                    onClicked: {
                        gameReviewScreen.manualFlip = !gameReviewScreen.manualFlip
                        gameReviewScreen.showReviewOptions = false
                    }
                }
                AppButton {
                    objectName: "openPgnExportButton"
                    width: parent.width
                    visible: gameReviewScreen.pgnGameId.length > 0 && !!gameReviewScreen.openPgnExport
                    text: "Export PGN"
                    onClicked: {
                        gameReviewScreen.showReviewOptions = false
                        gameReviewScreen.openPgnExport(gameReviewScreen.pgnGameId, true)
                    }
                }
                // Ghost cleanup outside live games too, as the live Actions'
                // "Refresh screen": one flashing repaint of the whole window.
                AppButton {
                    objectName: "reviewRefreshScreenButton"
                    width: parent.width
                    text: "Refresh screen"
                    onClicked: gameReviewScreen.refreshScreen()
                }
                AppButton {
                    width: parent.width
                    text: "Close"
                    onClicked: gameReviewScreen.showReviewOptions = false
                }
    }

    // main.qml supplies `refreshWindow` (the whole window, top bar included),
    // as it does for the live board; used without main.qml, the screen
    // refreshes its own area.
    property var refreshWindow: null

    function refreshScreen() {
        gameReviewScreen.showReviewOptions = false
        if (typeof gameReviewScreen.refreshWindow === "function") gameReviewScreen.refreshWindow()
        else reviewScreenRefresh.start()
    }

    ScreenRefresh {
        id: reviewScreenRefresh
        objectName: "reviewScreenRefresh"
        anchors.fill: parent
        z: 1000
        darkMode: gameReviewScreen.darkMode
    }

    OpeningExplorerDialog {
        anchors.fill: parent
        visible: gameReviewScreen.showOpeningExplorer
        darkMode: gameReviewScreen.darkMode
        database: gameReviewScreen.explorerDatabase
        mastersOffered: !gameReviewScreen.chess960Review
        lookup: gameReviewScreen.currentOpeningLookup
        coolingDown: gameReviewScreen.openingExplorerCoolingDown
        cooldownMessage: gameReviewScreen.openingExplorerCooldownMessage
        canTryMove: gameReviewScreen.canTryOpeningMove
        onDatabaseSelected: (database) => {
            gameReviewScreen.openingDatabase = database
            gameReviewScreen.requestOpeningStatistics()
        }
        onLookupRequested: gameReviewScreen.requestOpeningStatistics()
        onMoveSelected: (uci) => gameReviewScreen.tryOpeningMove(uci)
        onDismissed: gameReviewScreen.showOpeningExplorer = false
    }

    EinkPagedFlickable {
        id: moveList
        objectName: "reviewMoveList"
        // A paper-style score sheet: on a wide canvas each line holds two (or
        // more) numbered move pairs, read left to right, so a page holds a
        // dozen moves instead of two. Every cell stays one touch target tall.
        anchors.top: boardArea.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: gameReviewScreen.panelX
        anchors.rightMargin: theme.pageSideMargin
        anchors.bottomMargin: theme.spacingXs
        contentHeight: moveRowsColumn.height
        // Pages hold whole lines (P1): the viewport is cut at the next page's
        // first line, and every page starts on a line, the last one included,
        // which may be short. The sheet is a single Flow, so the default
        // mode's block breaks could not hide a line cut by the page bottom.
        keepRowsTogether: true
        // The board is sized so this many sheet lines and the page bar fit.
        readonly property int reservedLines: 3
        readonly property real reservedHeight: reservedLines * theme.touchTarget + pageControlsHeight
        // Four and a half targets a pair: wide enough for an eight-character
        // move with its judgment mark ("Nbxd7+??", "exd8=Q+?!") at the
        // smallest font, so the mark the review is for is never elided.
        readonly property int pairsPerLine: Math.max(1, Math.floor(width / (theme.touchTarget * 4.5)))
        readonly property real pairWidth: Math.floor(width / pairsPerLine)
        onPageHeightChanged: {
            updateMovePageStops()
            if (moveReveal) moveReveal.restart()
        }

        function updateMovePageStops() {
            if (moveRowsColumn) pageStops = rowPageStops(pageRows())
        }

        // Sheet items in reading order, for page breaks. A section heading
        // travels with the first line under it, so no page ends on "Game
        // moves" while its moves start the next one.
        function pageRows() {
            var rows = []
            var heading = null
            for (var i = 0; i < moveRowsColumn.children.length; ++i) {
                var item = moveRowsColumn.children[i]
                if (!item.visible || item.height <= 0) continue
                if (item === candidateHeading || item === gameMovesHeading) {
                    heading = item
                } else if (heading) {
                    rows.push({y: heading.y, height: item.y + item.height - heading.y, visible: true})
                    heading = null
                } else {
                    rows.push(item)
                }
            }
            if (heading) rows.push(heading)
            return rows
        }

        function revealCurrentMove() {
            var hasCandidate = candidateRepeater.count > 0
            var index = hasCandidate ? gameReviewScreen.variationMoves.length : gameReviewScreen.currentIndex
            if (index <= 0) {
                if (moveList.contentY !== 0) moveList.moveTo(0)
                return
            }
            var startFen = hasCandidate ? gameReviewScreen.variationStartFen : gameReviewScreen.fens[0]
            var rowIndex = chessDisplay.moveRowIndex(index, startFen)
            var item = (hasCandidate ? candidateRepeater : moveRowRepeater).itemAt(rowIndex)
            if (!item) return
            moveRowsColumn.forceLayout()
            // Turn whole pages, like the page buttons: scrolling by a row would
            // split lines and repaint the sheet on every step past an edge.
            if (moveList.shows(item.y, item.height)) return
            moveList.showPageContaining(item.y, item.height)
        }

        Flow {
            id: moveRowsColumn
            width: parent.width
            spacing: 0
            onPositioningComplete: moveList.updateMovePageStops()

            // One pager keeps archived moves reachable. A wrapping header shifts the board,
            // and separate panels need another way to switch between them.
            Text {
                id: candidateHeading
                width: parent.width
                height: theme.fontSmall + theme.spacingXs
                verticalAlignment: Text.AlignVCenter
                visible: candidateRepeater.count > 0
                text: "Candidate line"
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                font.bold: true
                color: theme.text
            }
            Repeater {
                id: candidateRepeater
                model: gameReviewScreen.candidateRows
                MoveListRow {
                    required property var modelData
                    required property int index
                    objectName: "candidateMoveRow"
                    selectionEnabled: false
                    muteAhead: true
                    width: moveList.pairWidth
                    darkMode: gameReviewScreen.darkMode
                    moveNumber: modelData.number
                    whiteMove: modelData.white
                    blackMove: modelData.black
                    currentIndex: gameReviewScreen.variationMoves.length
                    // Column rule between move pairs, as on a printed score sheet.
                    Rectangle {
                        visible: index % moveList.pairsPerLine > 0
                        width: 2
                        height: parent.height
                        color: theme.divider
                    }
                }
            }
            Text {
                id: gameMovesHeading
                width: parent.width
                height: theme.fontSmall + theme.spacingSmall
                verticalAlignment: Text.AlignBottom
                bottomPadding: theme.spacingXs / 2
                visible: candidateRepeater.count > 0 && moveRowRepeater.count > 0
                text: "Game moves"
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                font.bold: true
                color: theme.text
            }
            Repeater {
                id: moveRowRepeater
                // Keyed by the line count: the lines read their moves from
                // sheetRows, so clocks or analysis arriving refill them in place.
                model: gameReviewScreen.sheetRows.length
                MoveListRow {
                    required property int index
                    readonly property var sheetRow: gameReviewScreen.sheetRows[index]
                    objectName: "archiveMoveRow"
                    width: moveList.pairWidth
                    darkMode: gameReviewScreen.darkMode
                    moveNumber: sheetRow ? sheetRow.number : 0
                    whiteMove: sheetRow ? sheetRow.white : null
                    blackMove: sheetRow ? sheetRow.black : null
                    currentIndex: gameReviewScreen.currentIndex
                    onMoveSelected: (fenIndex) => gameReviewScreen.selectGameMove(fenIndex)
                    // Column rule between move pairs, as on a printed score sheet.
                    Rectangle {
                        visible: index % moveList.pairsPerLine > 0
                        width: 2
                        height: parent.height
                        color: theme.divider
                    }
                }
            }
        }
    }

    // A paged dialog keeps long lines off the board. A wrapped header moves
    // the board, and mixing cloud rows into the score sheet pushes game moves back.
    Loader {
        anchors.fill: parent
        active: gameReviewScreen.showCloudLine && gameReviewScreen.cloudBestMoves.length > 0
        z: 100
        sourceComponent: Component {
            AppDialog {
                objectName: "cloudBestLineDialog"
                darkMode: gameReviewScreen.darkMode
                title: "Cloud best line"
                pageByRow: true
                onDismissed: gameReviewScreen.showCloudLine = false

                Text {
                    objectName: "cloudBestLineDetails"
                    width: parent.width
                    text: gameReviewScreen.cloudEvaluationDetails()
                    visible: text.length > 0
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    font.bold: true
                    color: theme.text
                }

                Repeater {
                    model: chessDisplay.moveRows(gameReviewScreen.cloudBestMoves, [], [],
                                                 gameReviewScreen.cloudFen)
                    MoveListRow {
                        required property var modelData
                        objectName: "cloudMoveRow"
                        selectionEnabled: false
                        width: parent.width
                        darkMode: gameReviewScreen.darkMode
                        moveNumber: modelData.number
                        whiteMove: modelData.white
                        blackMove: modelData.black
                    }
                }

                footer: AppButton {
                    objectName: "closeCloudBestLineButton"
                    darkMode: gameReviewScreen.darkMode
                    compact: true
                    text: "Close"
                    onClicked: gameReviewScreen.showCloudLine = false
                }
            }
        }
    }

    PromotionDialog {
        anchors.fill: parent
        visible: gameReviewScreen.pendingPromotion !== null
        darkMode: gameReviewScreen.darkMode
        pieceSet: gameReviewScreen.pieceSet
        options: gameReviewScreen.pendingPromotion
            ? gameReviewScreen.pendingPromotion.options
            : []
        pieceCodeFor: function(piece) {
            return gameReviewScreen.promotionPieceCode(piece)
        }
        onDismissed: gameReviewScreen.pendingPromotion = null
        onChosen: (piece) => {
            var move = gameReviewScreen.pendingPromotion
            if (move === null) return
            gameReviewScreen.pendingPromotion = null
            gameReviewScreen.submitExplorationMove(move.from, move.to, piece)
        }
    }

    function handleMessage(msg) {
        if (msg.type === "RatingDiff") {
            if (gameReviewScreen.game && gameReviewScreen.game.game_id === msg.game_id &&
                    gameReviewScreen.game.rated !== false && gameReviewScreen.game.result !== "aborted") {
                gameReviewScreen.game = Object.assign({}, gameReviewScreen.game,
                    {rating_diff: msg.rating_diff})
            }
        } else if (msg.type === "ReviewVariations" || msg.type === "ReviewVariationsLoadFailed") {
            if (msg.review_id !== reviewRequestId || variationStoreState !== "loading") return
            if (msg.type === "ReviewVariations") {
                var restored = reviewVariations.positions.length > 0
                var hasUnsavedMoves = VariationTree.unsavedPositions(reviewVariations, msg.variations).positions.length > 0
                savedReviewVariations = msg.variations
                if (msg.set_aside === true) variationSetAsideNotice = unreadableSetAsideNotice
                else if (msg.kept_aside === true) variationSetAsideNotice = keptAsideNotice
                reviewVariations = VariationTree.mergeSaved(reviewVariations, msg.variations)
                // Saved lines from the shown position add their arrows.
                gameReviewScreen.refreshOverlay()
                variationStoreState = "ready"
                variationLoadError = ""
                if (hasUnsavedMoves) {
                    saveVariations()
                } else if (restored) {
                    // Restored lines that prove saved need no write, but their
                    // drafts and any save error they carried are spent.
                    variationSaveError = ""
                    recordVariationDraft(nextRequestId(), false)
                }
            } else {
                variationLoadError = msg.message
                variationStoreState = "failed"
            }
        } else if (msg.type === "ReviewVariationsSaved" || msg.type === "ReviewVariationsSaveFailed") {
            if (msg.review_id !== reviewRequestId) return
            // The file went aside whichever save moved it, even one a later
            // save has since superseded: only that save's reply says so.
            if (msg.type === "ReviewVariationsSaved" && msg.set_aside === true)
                variationSetAsideNotice = crowdedSetAsideNotice
            if (msg.request_id !== pendingVariationSaveId) return
            pendingVariationSaveId = 0
            if (msg.type === "ReviewVariationsSaved") savedReviewVariations = pendingVariationSnapshot
            pendingVariationSnapshot = null
            if (msg.type === "ReviewVariationsSaveFailed" && msg.full === true) {
                markVariationsFull()
            } else if (!variationSnapshotFull) {
                variationSaveError = msg.type === "ReviewVariationsSaveFailed" ? msg.message : ""
            }
        } else if (msg.type === "AnalysisPosition") {
            if (!gameReviewScreen.exploreMode ||
                    msg.request_id !== gameReviewScreen.pendingAnalysisRequestId ||
                    msg.requested_fen !== gameReviewScreen.exploreFen) return
            gameReviewScreen.pendingAnalysisRequestId = 0
            if (activeVariationNode === null) exploreRootFen = msg.fen
            var normalized = variationFens.slice()
            normalized[normalized.length - 1] = msg.fen
            gameReviewScreen.variationFens = normalized
            gameReviewScreen.exploreFen = msg.fen
            gameReviewScreen.exploreLegalMoves = msg.legal_moves || []
            gameReviewScreen.exploreInCheck = typeof msg.in_check === "boolean" ? msg.in_check : null
            gameReviewScreen.exploreStatusCode = msg.status || "playing"
            gameReviewScreen.exploreStatus = gameReviewScreen.explorationPrompt()
            gameReviewScreen.refreshBoard()
            var openingMove = openingMoveAfterPosition
            openingMoveAfterPosition = ""
            if (openingMove) submitOpeningMove(openingMove)
        } else if (msg.type === "AnalysisMove") {
            if (!gameReviewScreen.exploreMode ||
                    msg.request_id !== gameReviewScreen.pendingAnalysisRequestId ||
                    msg.from_fen !== gameReviewScreen.exploreFen) return
            gameReviewScreen.pendingAnalysisRequestId = 0
            // Lichess merges a played move into the existing child. A saved copy of the
            // game's move duplicates the score sheet and hides its judgment.
            if (activeVariationNode === null && currentIndex + 1 < fens.length &&
                    msg.fen === fens[currentIndex + 1]) {
                currentIndex = currentIndex + 1
                return
            }
            var updated = VariationTree.addMove(reviewVariations, activeVariation, activeVariationNode, msg.san, msg.fen)
            var added = updated.variations !== reviewVariations
            reviewVariations = updated.variations
            // Replaying the move that was stepped back over keeps the rest of
            // that line ahead; any other move starts a new forward history.
            var forward = exploreForwardNodes
            exploreForwardNodes = forward.length > 0 && forward[forward.length - 1] === updated.nodeIndex
                ? forward.slice(0, -1) : []
            applyVariationLine(updated.nodeIndex)
            gameReviewScreen.exploreLegalMoves = msg.legal_moves || []
            gameReviewScreen.exploreInCheck = typeof msg.in_check === "boolean" ? msg.in_check : null
            gameReviewScreen.exploreStatusCode = msg.status || "playing"
            gameReviewScreen.selectedSquare = ""
            gameReviewScreen.exploreStatus = gameReviewScreen.explorationPrompt()
            gameReviewScreen.refreshBoard()
            if (added) saveVariations()
        } else if (msg.type === "CloudEvaluation" || msg.type === "CloudEvaluationUnavailable" ||
                   msg.type === "CloudEvaluationFailed") {
            gameReviewScreen.handleCloudReply(msg)
        } else if (msg.type === "OpeningExplorer" || msg.type === "OpeningExplorerFailed") {
            gameReviewScreen.handleOpeningReply(msg)
        } else if (msg.type === "AnalysisFailed") {
            if (gameReviewScreen.exploreMode && msg.request_id === gameReviewScreen.pendingAnalysisRequestId) {
                gameReviewScreen.pendingAnalysisRequestId = 0
                gameReviewScreen.openingMoveAfterPosition = ""
                gameReviewScreen.exploreStatus = msg.message
            }
        }
    }
}

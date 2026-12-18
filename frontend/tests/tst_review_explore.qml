import QtQuick 2.5
import QtTest 1.2
import "../ui/VariationTree.js" as VariationTree

TestCase {
    name: "ReviewExplore"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string startFen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    property string e4: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1"
    property string e5: "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    property string c5: "rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2"
    property string d4: "rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq - 0 1"
    property string c4: "rnbqkbnr/pppppppp/8/8/2P5/8/PP1PPPPP/RNBQKBNR b KQkq - 0 1"
    property string nf3: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2"
    property string blackStart: "4k3/4p3/8/8/8/8/P7/4K3 b - - 0 17"
    property string afterBlackE5: "4k3/8/8/4p3/8/8/P7/4K3 w - - 0 18"
    property string afterWhiteA4: "4k3/8/8/4p3/P7/8/8/4K3 b - - 0 18"
    property var review

    function init() {
        VariationTree.maximumSavedBytes = 96 * 1024
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        endpoint.reply({type: "TokenVerified", username: "player"})
        app.navigateTo("GameHistoryScreen.qml")
    }

    function cleanup() {
        VariationTree.maximumSavedBytes = 96 * 1024
    }

    function openReview(gameId, moves, fens, saved) {
        screen.item.selectGameForReview({game_id: gameId, opponent_name: gameId})
        var reviewId = endpoint.sentMessages[endpoint.sentMessages.length - 1].request_id
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: moves, fens: fens,
                        variation_storage: true})
        review = screen.item
        compare(lastSent(), {type: "RequestReviewVariations", review_id: reviewId})
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: saved || []}})
        compare(review.variationStoreState, "ready")
        return reviewId
    }

    function lastSent() {
        return endpoint.sentMessages[endpoint.sentMessages.length - 1]
    }

    function sentOfType(type) {
        return endpoint.sentMessages.filter(function(message) { return message.type === type })
    }

    function position(fen, legal, status) {
        var request = lastSent()
        compare(request.type, "RequestAnalysisPosition")
        compare(request.fen, fen)
        endpoint.reply({type: "AnalysisPosition", request_id: request.request_id, requested_fen: fen,
                        fen: fen, legal_moves: legal || [], status: status || "playing"})
    }

    function move(from, to, san, fen, legal) {
        verify(review.requestExplorationMove(from, to))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId,
                        from_fen: review.exploreFen, san: san, fen: fen, legal_moves: legal || []})
    }

    // Taps the middle of `item` once any layout pending above it is done.
    // It asks for no frame: one comes only when something on screen
    // changed, and the wait after that change has already taken it, so a
    // second wait lived on stray frames and timed out under load.
    function click(item) {
        verify(item && item.visible && item.enabled)
        for (var above = item; above; above = above.parent) verify(waitForItemPolished(above))
        mouseClick(item, item.width / 2, item.height / 2)
    }

    function openLines(objectName) {
        click(findChild(review, objectName || "showVariationsButton"))
        var dialog = findChild(review, "variationDialog")
        verify(dialog.visible)
        return dialog
    }

    function test_playingTheGameMoveFollowsTheGameInsteadOfSavingACopy() {
        var reviewId = openReview("follow-game", ["e4", "e5"], [startFen, e4, e5])
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}])
        var saves = sentOfType("SaveReviewVariations").length
        move("e2", "e4", "e4", e4)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, [])
        compare(review.reviewVariations.positions.length, 0)
        compare(sentOfType("SaveReviewVariations").length, saves)
        verify(review.exploreMode)
        position(e4, [{from: "e7", to: "e5"}, {from: "c7", to: "c5"}])
        compare(review.currentFen(), e4)

        // A different move still branches, and the game move from the root follows the game again.
        move("c7", "c5", "c5", c5)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["c5"])
        var saved = lastSent()
        compare(saved.type, "SaveReviewVariations")
        compare(saved.variations, {positions: [{ply: 1, fen: e4, nodes: [{parent: null, san: "c5", fen: c5}]}]})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: saved.request_id})
        click(findChild(review, "previousVariationPositionButton"))
        position(e4, [{from: "e7", to: "e5"}])
        move("e7", "e5", "e5", e5)
        compare(review.currentIndex, 2)
        compare(review.variationMoves, [])
        compare(sentOfType("SaveReviewVariations").length, saves + 1)
        position(e5)
        compare(review.reviewVariations.positions[0].nodes.length, 1)
    }

    function test_openingExplorerTryOfTheGameMoveFollowsTheGame() {
        openReview("try-game-move", ["e4", "e5"], [startFen, e4, e5])
        findChild(review, "openOpeningExplorerButton").clicked()
        var request = lastSent()
        compare(request.type, "RequestOpeningExplorer")
        endpoint.reply({type: "OpeningExplorer", request_id: request.request_id, review_id: request.review_id,
                        database: request.database, fen: request.fen,
                        data: {white: 6, draws: 2, black: 2, opening: null, moves: [
                            {uci: "e2e4", san: "e4", white: 4, draws: 1, black: 1},
                            {uci: "d2d4", san: "d4", white: 2, draws: 1, black: 1}
                        ]}})
        var dialog = findChild(review, "openingExplorerDialog")
        click(findChild(dialog, "openingMove-e2e4"))
        verify(review.exploreMode)
        position(startFen, [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}])
        var tried = lastSent()
        compare(tried.type, "MakeAnalysisMove")
        endpoint.reply({type: "AnalysisMove", request_id: tried.request_id, from_fen: startFen,
                        san: "e4", fen: e4, legal_moves: []})
        compare(review.currentIndex, 1)
        compare(review.variationMoves, [])
        compare(review.reviewVariations.positions, [])
        compare(sentOfType("SaveReviewVariations").length, 0)
        compare(lastSent().type, "RequestAnalysisPosition")
        compare(lastSent().fen, e4)
    }

    function test_nextFollowsTheFirstChildAndPreviousCrossesIntoTheGame() {
        openReview("step-lines", ["e4", "c5"], [startFen, e4, c5], [
            {ply: 1, fen: e4, nodes: [
                {parent: null, san: "e5", fen: e5},
                {parent: 0, san: "Nf3", fen: nf3},
                {parent: 0, san: "d4", fen: "rnbqkbnr/pppp1ppp/8/4p3/3PP3/8/PPP2PPP/RNBQKBNR b KQkq - 0 2"}
            ]}
        ])
        var previous = findChild(review, "previousVariationPositionButton")
        var next = findChild(review, "nextVariationPositionButton")
        review.beginExploration()
        position(startFen)
        verify(!previous.enabled)
        verify(next.enabled)
        click(next)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, [])
        position(e4)

        review.selectVariationNode(1)
        position(nf3)
        compare(review.variationMoves, ["e5", "Nf3"])
        verify(!next.enabled)
        click(previous)
        position(e5)
        compare(review.variationMoves, ["e5"])
        click(next)
        position(nf3)
        compare(review.variationMoves, ["e5", "Nf3"])
        compare(review.currentFen(), nf3)
        click(previous)
        position(e5)
        click(previous)
        position(e4)
        compare(review.variationMoves, [])
        compare(review.currentIndex, 1)
        // The move stepped back over comes first, so Next walks the same line
        // again instead of rebasing onto the game (Line start keeps the same
        // promise). With nothing stepped back over, the game's own move comes
        // first, as on the score sheet: see the start of this test.
        click(next)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["e5"])
        position(e5)
        click(previous)
        compare(review.currentIndex, 1)
        position(e4)
        click(previous)
        compare(review.currentIndex, 0)
        position(startFen)
        verify(!previous.enabled)
    }

    function test_nextAtTheFinalPositionEntersItsFirstSavedLine() {
        openReview("final-lines", ["e4"], [startFen, e4], [
            {ply: 1, fen: e4, nodes: [{parent: null, san: "c5", fen: c5}]}
        ])
        review.goLast()
        review.beginExploration()
        position(e4)
        click(findChild(review, "nextVariationPositionButton"))
        position(c5)
        compare(review.variationMoves, ["c5"])
    }

    function test_deleteFromHereRemovesTheBranchAndSavesTheSnapshot() {
        var reviewId = openReview("delete-lines", [], [startFen], [
            {ply: 0, fen: startFen, nodes: [
                {parent: null, san: "e4", fen: e4},
                {parent: 0, san: "e5", fen: e5},
                {parent: null, san: "d4", fen: d4},
                {parent: 1, san: "Nf3", fen: nf3}
            ]}
        ])
        review.beginExploration()
        position(startFen)
        var dialog = openLines()
        verify(!findChild(dialog, "deleteVariationAction").visible, "the game position cannot be deleted")
        compare(findChild(dialog, "variationLine-3").title, "1. e4 e5 2. Nf3")
        click(findChild(dialog, "variationLine-3"))
        position(nf3)
        click(findChild(review, "previousVariationPositionButton"))
        position(e5)
        compare(review.variationMoves, ["e4", "e5"])

        dialog = openLines()
        var action = findChild(dialog, "deleteVariationAction")
        var primary = findChild(action, "confirmActionPrimary")
        compare(primary.text, "Delete from 1… e5")
        var saves = sentOfType("SaveReviewVariations").length
        click(primary)
        compare(primary.text, "Delete 2 moves")
        compare(sentOfType("SaveReviewVariations").length, saves, "the first tap only arms the action")
        click(primary)
        verify(!dialog.visible)
        compare(review.variationMoves, ["e4"])
        position(e4)
        var snapshot = {positions: [{ply: 0, fen: startFen, nodes: [
            {parent: null, san: "e4", fen: e4},
            {parent: null, san: "d4", fen: d4}
        ]}]}
        var saved = sentOfType("SaveReviewVariations").slice(-1)[0]
        compare(saved.variations, snapshot)
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: saved.request_id})
        compare(review.savedReviewVariations, snapshot)

        dialog = openLines()
        compare(findChild(dialog, "variationLine-0").title, "1. e4")
        compare(findChild(dialog, "variationLine-1").title, "1. d4")
        verify(!findChild(dialog, "variationLine-3"))
        click(findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary"))
        click(findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary"))
        compare(review.activeVariationNode, null)
        position(startFen)
        saved = sentOfType("SaveReviewVariations").slice(-1)[0]
        compare(saved.variations, {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "d4", fen: d4}]}]})
    }

    function openUnreadableReview(gameId) {
        screen.item.selectGameForReview({game_id: gameId, opponent_name: gameId})
        var reviewId = lastSent().request_id
        endpoint.reply({type: "GameMoves", request_id: reviewId, moves: [], fens: [startFen],
                        variation_storage: true})
        review = screen.item
        endpoint.reply({type: "ReviewVariationsLoadFailed", review_id: reviewId,
                        message: "Could not load saved variations."})
        compare(review.variationStoreState, "failed")
        return reviewId
    }

    function draftSans(gameId) {
        var draft = app.recoverableVariationGames.find(function(candidate) { return candidate.gameId === gameId })
        var sans = []
        if (draft) draft.variations.positions.forEach(function(entry) {
            entry.nodes.forEach(function(node) { sans.push(node.san) })
        })
        return sans
    }

    function test_deletingWaitsWhileSavedLinesLoad() {
        openUnreadableReview("unloaded")
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4)
        compare(review.variationMoves, ["e4"])
        verify(review.canDeleteVariation)
        review.loadSavedVariations()
        compare(review.variationStoreState, "loading")
        verify(!review.canDeleteVariation, "a pending load can still bring the line back")
        var dialog = openLines()
        verify(!findChild(dialog, "deleteVariationAction").visible)
    }

    // An unreadable store cannot save or delete saved lines, so the drafts
    // drawn here are discarded line by line, and the last one clears Reopen.
    function test_linesDrawnBesideAnUnreadableStoreCanBeDiscarded() {
        openUnreadableReview("unreadable")
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}])
        move("e2", "e4", "e4", e4)
        compare(findChild(review, "reviewVariationStorageStatus").text,
                "Could not load saved variations. New lines are kept until you close the app or sign out.")
        click(findChild(review, "previousVariationPositionButton"))
        position(startFen, [{from: "e2", to: "e4"}, {from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        compare(draftSans("unreadable"), ["e4", "d4"])

        var dialog = openLines()
        var primary = findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary")
        click(primary)
        click(primary)
        compare(draftSans("unreadable"), ["e4"], "a deleted line leaves the draft")
        verify(!sentOfType("SaveReviewVariations").length, "nothing is written beside an unreadable store")
        position(startFen, [{from: "e2", to: "e4"}])
        review.selectVariationNode(0)
        position(e4)
        dialog = openLines()
        primary = findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary")
        click(primary)
        click(primary)
        compare(app.recoverableVariationGames, [])
        app.navigateTo("HomeScreen.qml")
        verify(!findChild(app, "variationRecoveryButton").visible, "no empty draft is offered")
    }

    // Opens one replay of a game; `load` is "fail" or the saved positions.
    function openReplay(gameId, moves, fens, lineHash, load) {
        if (!screen.item.selectGameForReview) app.navigateTo("GameHistoryScreen.qml")
        screen.item.selectGameForReview({game_id: gameId, opponent_name: gameId})
        var reviewId = lastSent().request_id
        endpoint.reply({type: "GameMoves", game_id: gameId, request_id: reviewId, moves: moves, fens: fens,
                        line_hash: lineHash, variation_storage: true})
        review = screen.item
        compare(lastSent(), {type: "RequestReviewVariations", review_id: reviewId})
        if (load === "fail")
            endpoint.reply({type: "ReviewVariationsLoadFailed", review_id: reviewId,
                            message: "Could not load saved variations."})
        else
            endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: load}})
        return reviewId
    }

    function deleteActiveLine() {
        var dialog = openLines()
        var primary = findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary")
        click(primary)
        click(primary)
    }

    function selectRootMove(san, fen, legal) {
        var index = review.activeVariation.nodes.findIndex(function(node) { return node.san === san })
        verify(index >= 0, san + " is shown")
        review.selectVariationNode(index)
        position(fen, legal)
    }

    // The archive gained its last move between visits, so the game has two
    // replays. A line kept from the first and deleted in the second, while
    // saved lines cannot be read, does not come back from the first's draft.
    function test_aLineDeletedInALaterReplayLeavesTheEarlierDraft() {
        openReplay("two-replays", ["e4"], [startFen, e4], "shorter", "fail")
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        app.navigateTo("HomeScreen.qml")
        compare(draftSans("two-replays"), ["d4"])

        openReplay("two-replays", ["e4", "e5"], [startFen, e4, e5], "longer", "fail")
        compare(review.reviewVariations.positions.length, 1, "the first replay's line is restored")
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        selectRootMove("d4", d4)
        deleteActiveLine()
        app.navigateTo("HomeScreen.qml")
        compare(Object.keys(app.reviewVariationDrafts).filter(function(key) {
            return app.reviewVariationDrafts[key].variations.positions.length > 0
        }), [], "no replay's draft keeps the deleted line")
        verify(!findChild(app, "variationRecoveryButton").visible)
    }

    // Every standard game starts from the same position, so only drafts of
    // the same game are taken over by a review's own draft.
    function test_anotherGamesDraftAtTheSamePositionIsKept() {
        openReplay("first-game", [], [startFen], "line", "fail")
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        app.navigateTo("HomeScreen.qml")
        compare(draftSans("first-game"), ["d4"])

        openReplay("second-game", [], [startFen], "line", "fail")
        compare(review.reviewVariations.positions.length, 0)
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4)
        selectRootMove("e4", e4)
        deleteActiveLine()
        app.navigateTo("HomeScreen.qml")
        compare(draftSans("first-game"), ["d4"], "the other game's line is still offered")
        verify(findChild(app, "variationRecoveryButton").visible)
    }

    // With a working store too: the game's saved variations are full, the
    // line carried over from the first replay is deleted, and the save goes
    // through, so nothing is left to reopen.
    function test_aCarriedOverLineDeletedAndSavedIsNotOfferedAgain() {
        var saved = [{ply: 0, fen: startFen, nodes: [{parent: null, san: "c4", fen: c4}]}]
        var first = openReplay("carried", ["e4"], [startFen, e4], "shorter", saved)
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        var save = lastSent()
        compare(save.type, "SaveReviewVariations")
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: first, request_id: save.request_id,
                        message: "Saved variations are full for this game.", full: true})
        app.navigateTo("HomeScreen.qml")
        compare(draftSans("carried"), ["c4", "d4"])

        var second = openReplay("carried", ["e4", "e5"], [startFen, e4, e5], "longer", saved)
        save = lastSent()
        compare(save.type, "SaveReviewVariations")
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: second, request_id: save.request_id,
                        message: "Saved variations are full for this game.", full: true})
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        selectRootMove("d4", d4)
        deleteActiveLine()
        save = sentOfType("SaveReviewVariations").slice(-1)[0]
        compare(save.variations, {positions: saved})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: second, request_id: save.request_id})
        app.navigateTo("HomeScreen.qml")
        compare(app.recoverableVariationGames, [], "nothing is unsaved once the deletion is saved")
        verify(!findChild(app, "variationRecoveryButton").visible)
    }

    // A draft keeps whole positions, so a saved line beside an unsaved one is
    // shown when saved variations cannot be read. Only the unsaved line can be
    // deleted then, since the saved one would come back with the next load.
    function test_aSavedLineStaysWhileSavedVariationsAreUnreadable() {
        var saved = [{ply: 0, fen: startFen, nodes: [{parent: null, san: "c4", fen: c4}]}]
        var first = openReplay("unreadable-saved", ["e4"], [startFen, e4], "line", saved)
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        var save = lastSent()
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: first, request_id: save.request_id,
                        message: "Could not save variations.", full: false})
        app.navigateTo("HomeScreen.qml")
        verify(findChild(app, "variationRecoveryButton").visible)

        var second = openReplay("unreadable-saved", ["e4"], [startFen, e4], "line", "fail")
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        selectRootMove("c4", c4)
        verify(!review.canDeleteVariation, "a saved line is not deleted beside an unreadable store")
        var dialog = openLines()
        verify(!findChild(dialog, "deleteVariationAction").visible)
        review.showVariations = false
        selectRootMove("d4", d4)
        verify(review.canDeleteVariation)
        deleteActiveLine()
        compare(review.activeVariation.nodes.map(function(node) { return node.san }), ["c4"])
        compare(app.recoverableVariationGames, [], "the saved line alone is nothing to reopen")

        position(startFen)
        dialog = openLines()
        click(findChild(dialog, "retryLoadingVariationsButton"))
        endpoint.reply({type: "ReviewVariations", review_id: second, variations: {positions: saved}})
        compare(review.variationStoreState, "ready")
        compare(review.activeVariation.nodes.map(function(node) { return node.san }), ["c4"])
        compare(sentOfType("SaveReviewVariations").length, 1, "nothing unsaved is left to write")
    }

    // A saved line drawn again while saved variations cannot be read is a
    // draft until a load shows it saved: then Reopen goes away, with no write
    // and no save error left from the draft.
    function test_aLoadThatShowsTheDraftSavedClearsReopen_data() {
        return [{tag: "reopened", retry: false}, {tag: "retry in the same visit", retry: true}]
    }

    function test_aLoadThatShowsTheDraftSavedClearsReopen(data) {
        var saved = [{ply: 0, fen: startFen, nodes: [{parent: null, san: "d4", fen: d4}]}]
        var reviewId = openReplay("drawn-again", ["e4"], [startFen, e4], "line", "fail")
        review.beginExploration()
        position(startFen, [{from: "d2", to: "d4"}])
        move("d2", "d4", "d4", d4)
        if (data.retry) {
            review.loadSavedVariations()
        } else {
            app.navigateTo("HomeScreen.qml")
            var button = findChild(app, "variationRecoveryButton")
            verify(button.visible)
            app.reviewVariationDrafts = Object.keys(app.reviewVariationDrafts).reduce(function(drafts, key) {
                drafts[key] = Object.assign({}, app.reviewVariationDrafts[key], {error: "Could not save variations."})
                return drafts
            }, {})
            click(button)
            var request = lastSent()
            compare(request.type, "RequestGameMoves")
            endpoint.reply({type: "GameMoves", game_id: "drawn-again", request_id: request.request_id, moves: ["e4"],
                            fens: [startFen, e4], line_hash: "line", variation_storage: true})
            review = screen.item
            reviewId = request.request_id
            compare(review.variationSaveError, "Could not save variations.")
        }
        compare(lastSent(), {type: "RequestReviewVariations", review_id: reviewId})
        endpoint.reply({type: "ReviewVariations", review_id: reviewId, variations: {positions: saved}})
        compare(review.variationStoreState, "ready")
        compare(sentOfType("SaveReviewVariations").length, 0, "lines that prove saved are not written again")
        compare(review.variationSaveError, "", "no save error is left with nothing unsaved")
        compare(Object.keys(app.reviewVariationDrafts), [])
        app.navigateTo("HomeScreen.qml")
        verify(!findChild(app, "variationRecoveryButton").visible)
    }

    function test_linesDrawnAfterAFullRefusalSurviveLeaving() {
        var reviewId = openReview("full-draft", [], [startFen])
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4, [{from: "e7", to: "e5"}])
        var save = lastSent()
        compare(save.type, "SaveReviewVariations")
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: reviewId, request_id: save.request_id,
                        message: "Saved variations are full for this game.", full: true})
        move("e7", "e5", "e5", e5)
        compare(review.variationMoves, ["e4", "e5"])
        compare(sentOfType("SaveReviewVariations").length, 1)
        app.navigateTo("HomeScreen.qml")
        verify(findChild(app, "variationRecoveryButton").visible)
        compare(draftSans("full-draft"), ["e4", "e5"], "the move drawn after the refusal is kept")
    }

    function test_linesPastTheLocalLimitSurviveLeaving() {
        openReview("local-limit", [], [startFen])
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        VariationTree.maximumSavedBytes = 150
        move("e2", "e4", "e4", e4)
        verify(review.variationSnapshotFull)
        compare(sentOfType("SaveReviewVariations").length, 0, "a snapshot past the limit is not sent")
        compare(findChild(review, "reviewVariationStorageStatus").text,
                "Saved variations are full for this game. Delete a line to save new moves.")
        app.navigateTo("HomeScreen.qml")
        verify(findChild(app, "variationRecoveryButton").visible)
        compare(draftSans("local-limit"), ["e4"])
    }

    function test_backendFullRefusalStopsRetryingUntilALineIsDeleted() {
        var reviewId = openReview("full-ledger", [], [startFen])
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4, [{from: "e7", to: "e5"}])
        var save = lastSent()
        compare(save.type, "SaveReviewVariations")
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: reviewId, request_id: save.request_id,
                        message: "Saved variations are full for this game.", full: true})
        verify(review.variationSnapshotFull)
        var status = findChild(review, "reviewVariationStorageStatus")
        compare(status.text, "Saved variations are full for this game. Delete a line to save new moves.")
        var dialog = openLines()
        verify(!findChild(dialog, "retrySavingVariationsButton").visible)
        review.showVariations = false

        var saves = sentOfType("SaveReviewVariations").length
        move("e7", "e5", "e5", e5)
        compare(review.variationMoves, ["e4", "e5"])
        compare(sentOfType("SaveReviewVariations").length, saves, "a full ledger is not resent on every move")

        dialog = openLines()
        var primary = findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary")
        click(primary)
        click(primary)
        compare(review.variationMoves, ["e4"])
        save = sentOfType("SaveReviewVariations").slice(-1)[0]
        compare(sentOfType("SaveReviewVariations").length, saves + 1)
        compare(save.variations, {positions: [{ply: 0, fen: startFen, nodes: [{parent: null, san: "e4", fen: e4}]}]})
        endpoint.reply({type: "ReviewVariationsSaved", review_id: reviewId, request_id: save.request_id})
        verify(!review.variationSnapshotFull)
        compare(review.variationSaveError, "")
    }

    function test_ordinarySaveFailureStillOffersRetry() {
        var reviewId = openReview("retry-ledger", [], [startFen])
        review.beginExploration()
        position(startFen, [{from: "e2", to: "e4"}])
        move("e2", "e4", "e4", e4)
        var save = lastSent()
        endpoint.reply({type: "ReviewVariationsSaveFailed", review_id: reviewId, request_id: save.request_id,
                        message: "Could not save variations."})
        verify(!review.variationSnapshotFull)
        var dialog = openLines()
        verify(findChild(dialog, "retrySavingVariationsButton").visible)
    }

    function test_linesAreNumberedFromTheirRootAndNameTheGamePosition() {
        openReview("black-start", ["e5", "a4"], [blackStart, afterBlackE5, afterWhiteA4])
        review.beginExploration()
        position(blackStart, [{from: "e7", to: "e6"}])
        var e6 = "4k3/8/4p3/8/8/8/P7/4K3 w - - 0 18"
        move("e7", "e6", "e6", e6, [{from: "a2", to: "a3"}])
        move("a2", "a3", "a3", "4k3/8/4p3/8/8/P7/8/4K3 b - - 0 18")
        var dialog = openLines()
        compare(findChild(dialog, "variationStartRow").title, "Starting position")
        compare(findChild(dialog, "variationLine-1").title, "17… e6 18. a3")
        compare(findChild(findChild(dialog, "deleteVariationAction"), "confirmActionPrimary").text,
                "Delete from 18. a3")
        review.showVariations = false

        review.goNext()
        position(afterBlackE5)
        dialog = openLines()
        compare(findChild(dialog, "variationStartRow").title, "Game position after 17… e5")
        compare(findChild(dialog, "savedLine-0-1").title, "17… e6 18. a3")
    }

    function test_reviewStatusUsesScoreSheetNumbers() {
        openReview("numbered-status", ["e5", "a4"], [blackStart, afterBlackE5, afterWhiteA4])
        var status = findChild(review, "reviewPositionStatus")
        compare(status.text, "Starting position")
        review.goNext()
        compare(status.text, "17… e5")
        compare(review.moveRows()[0].number, 17)
        review.goNext()
        compare(status.text, "18. a4")

        findChild(app, "topBarBackButton").clicked()
        openReview("standard-status", ["e4", "e5", "Nf3"], [startFen, e4, e5, nf3])
        status = findChild(review, "reviewPositionStatus")
        review.goLast()
        compare(status.text, "2. Nf3")
        review.goPrev()
        compare(status.text, "1… e5")
    }

    function test_explorePromptsFiftyMovesWithoutProgress() {
        var fen = "8/8/4k3/8/8/4K3/8/7R w - - 100 80"
        openReview("fifty-moves", [], [fen])
        review.beginExploration()
        position(fen, [{from: "h1", to: "h2"}], "fifty_moves")
        var status = findChild(review, "reviewPositionStatus")
        compare(status.text, "Fifty moves without progress.")
        verify(review.requestExplorationMove("h1", "h2"))
        endpoint.reply({type: "AnalysisMove", request_id: review.pendingAnalysisRequestId, from_fen: fen,
                        san: "Rh2", fen: "8/8/4k3/8/8/4K3/7R/8 b - - 101 80", legal_moves: [],
                        status: "fifty_moves"})
        compare(status.text, "Fifty moves without progress.")
    }

    function test_archiveLinesListBranchesSavedAtOtherMoves() {
        openReview("hidden-roots", ["e4", "e5"], [startFen, e4, e5], [
            {ply: 1, fen: e4, nodes: [{parent: null, san: "c5", fen: c5}]}
        ])
        verify(!review.exploreMode)
        var dialog = openLines("archiveVariationsButton")
        verify(!findChild(dialog, "variationStartRow").visible)
        verify(findChild(dialog, "otherVariationsHeading").visible)
        var row = findChild(dialog, "savedLine-1-0")
        compare(row.title, "1… c5")
        click(row)
        verify(!dialog.visible)
        verify(review.exploreMode)
        compare(review.currentIndex, 1)
        compare(review.variationMoves, ["c5"])
        position(c5)
        compare(review.currentFen(), c5)
    }

    function test_archiveLinesStayDisabledWithoutSavedBranches() {
        openReview("no-roots", ["e4"], [startFen, e4])
        verify(!findChild(review, "archiveVariationsButton").enabled)
        verify(!findChild(review, "showVariationsButton").enabled)
    }
}

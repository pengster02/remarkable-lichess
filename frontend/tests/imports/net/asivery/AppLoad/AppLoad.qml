import QtQuick 2.5

QtObject {
    objectName: "testAppLoadEndpoint"
    property string applicationID
    property var sentMessages: []
    // The last BoardState replied for each game, for finishGame.
    property var lastBoards: ({})
    signal messageReceived(int type, string contents)

    function sendMessage(type, contents) {
        sentMessages.push(JSON.parse(contents))
    }

    function reply(message) {
        if (message && message.type === "BoardState" && message.game_id)
            lastBoards[message.game_id] = message
        messageReceived(1, JSON.stringify(message))
    }

    // Ends a game the way the backend does (session.rs to_board_state): the
    // game's last board again, now with its outcome and nothing left to play
    // or offer. With no board sent for the game, the outcome comes alone, as
    // FinalPositionUnavailable does when the final position can't be shown.
    function finishGame(gameId, result, reason, extra) {
        var outcome = {result: result, reason: reason}
        var board = lastBoards[gameId]
        var message = board
            ? Object.assign({}, board, {
                outcome: outcome, legal_moves: [], opponent_departure: null,
                draw_offered_by_opponent: false, takeback_offered_by_opponent: false,
                draw_offered_by_you: false, takeback_offered_by_you: false,
                can_abort: false, can_berserk: false, can_offer_draw: false, draw_claim: false,
                can_offer_takeback: false, can_give_time: false})
            : {type: "FinalPositionUnavailable", game_id: gameId, outcome: outcome, review_supported: true}
        for (var key in extra || {}) message[key] = extra[key]
        reply(message)
    }
}

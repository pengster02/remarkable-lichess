import QtQuick 2.5

QtObject {
    id: gate
    property string gameId: ""
    property var pending: null
    signal submitRequested(var message)

    // `label` names the move for the status line ("Nf3"). It stays local:
    // Lichess takes UCI, and the name is only display text.
    function submit(from, to, promotion, requestId, positionId, label) {
        if (gate.gameId.length === 0 || gate.pending !== null) return false
        gate.pending = {
            gameId: gate.gameId,
            id: requestId,
            from: from,
            to: to,
            promotion: promotion,
            label: label || ""
        }
        gate.submitRequested({
            type: "MakeMove",
            expected_game_id: gate.pending.gameId,
            expected_position_id: positionId,
            request_id: requestId,
            from: from,
            to: to,
            promotion: promotion
        })
        return true
    }

    function matches(gameId, requestId) {
        return gate.pending !== null &&
            gate.pending.gameId === gameId &&
            gate.pending.id === requestId
    }

    function resolve(boardGameId, requestId) {
        if (gate.pending === null) return false
        if (gate.pending.gameId !== boardGameId || gate.matches(boardGameId, requestId)) {
            gate.clear()
            return true
        }
        return false
    }

    function clear() {
        gate.pending = null
    }
}

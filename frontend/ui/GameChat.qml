import QtQuick 2.5

// The live game's player chat without a keyboard or a history screen: the
// opponent's newest line, shown until your next move, and lila's one-tap
// presets (ui/lib/src/chat/preset.ts), each sent once per game.
//
// Chat text is untrusted. The backend forwards only the opponent's
// player-room lines as one plain line (backend/src/chat.rs); every view shows
// it with Text.PlainText, elided. The backend also refuses any text that is
// not one of these presets.
QtObject {
    id: chat

    // The board's game. Another game starts with no line, and with only the
    // presets `memory` says were sent in it.
    property string gameId: ""
    // main.qml's chatMemory: presets Lichess took in each game this session,
    // recorded by its message router. A board is made per visit, so this one
    // alone would offer a preset again in a game it already went to.
    property var memory: null
    // A human opponent and your own seat: an AI has no one to read the chat,
    // and only the two players write in the player room.
    property bool available: false
    // A wait Lichess asked chat to keep (main.qml's chatCooldown): no preset
    // goes until it runs.
    property bool paused: false
    signal sendRequested(var message)

    readonly property var startPresets: ["Hello", "Good luck", "Have fun!", "You too!"]
    readonly property var endPresets: ["Good game", "Well played", "Thank you"]

    property string author: ""
    property string text: ""
    readonly property string line: chat.text.length > 0 ? chat.author + ": " + chat.text : ""
    // Preset text -> "sending" or "sent", for this game only.
    property var presets: ({})
    // Why the last preset was not sent; cleared by the next send, or by
    // Lichess's echo of that same preset, which shows it went after all.
    property string failure: ""
    property string failedPreset: ""
    // The failure was the wait's, and goes when the wait runs.
    property bool failureWaits: false

    onGameIdChanged: {
        chat.clearLine()
        chat.presets = ({})
        chat.clearFailure()
        chat.restoreSent()
    }
    onMemoryChanged: chat.restoreSent()
    onPausedChanged: if (!chat.paused && chat.failureWaits) chat.clearFailure()

    function restoreSent() {
        if (!chat.memory || chat.gameId.length === 0) return
        var sent = chat.memory.sentIn(chat.gameId)
        if (sent.length === 0) return
        var next = Object.assign({}, chat.presets)
        for (var i = 0; i < sent.length; ++i) next[sent[i]] = "sent"
        chat.presets = next
    }

    function stateOf(preset) {
        return chat.presets[preset] || ""
    }

    function canSend(preset) {
        return chat.available && !chat.paused && chat.gameId.length > 0 && chat.stateOf(preset) === ""
    }

    function send(preset) {
        if (!chat.canSend(preset)) return false
        if (chat.startPresets.indexOf(preset) < 0 && chat.endPresets.indexOf(preset) < 0) return false
        chat.setState(preset, "sending")
        chat.clearFailure()
        chat.sendRequested({type: "SendChat", game_id: chat.gameId, text: preset})
        return true
    }

    function setState(preset, state) {
        var next = Object.assign({}, chat.presets)
        if (state.length > 0) next[preset] = state
        else delete next[preset]
        chat.presets = next
    }

    function clearFailure() {
        chat.failure = ""
        chat.failedPreset = ""
        chat.failureWaits = false
    }

    function clearLine() {
        chat.author = ""
        chat.text = ""
    }

    // True when `msg` was this game's chat.
    function handleMessage(msg) {
        if (chat.gameId.length === 0 || msg.game_id !== chat.gameId) return false
        if (typeof msg.text !== "string") return msg.type.indexOf("Chat") === 0
        if (msg.type === "ChatLine") {
            if (typeof msg.username !== "string") return true
            chat.author = msg.username
            chat.text = msg.text
        } else if (msg.type === "ChatSent") {
            // main.qml has already recorded it in `memory`. A send whose
            // answer was lost failed first; this is Lichess's echo of it.
            chat.setState(msg.text, "sent")
            if (chat.failedPreset === msg.text) chat.clearFailure()
        } else if (msg.type === "ChatFailed") {
            // A late failure cannot undo a send Lichess already took.
            if (chat.stateOf(msg.text) === "sent") return true
            chat.setState(msg.text, "")
            chat.failure = msg.message || "Not sent"
            chat.failedPreset = msg.text
            chat.failureWaits = msg.retry_after_ms > 0
        } else {
            return false
        }
        return true
    }
}

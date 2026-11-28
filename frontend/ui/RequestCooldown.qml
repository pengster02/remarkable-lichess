import QtQuick 2.5

Timer {
    id: cooldown
    property double retryAt: 0
    property double sampledAt: 0
    signal expired()
    running: cooldown.retryAt > 0
    repeat: true
    // Qt's interval is a signed int. Clamping the deadline would unlock
    // early, while ticking every second would wake the app unnecessarily.
    interval: Math.max(0, Math.min(2147483647, cooldown.retryAt - cooldown.sampledAt))
    onRetryAtChanged: cooldown.sampledAt = Date.now()
    onTriggered: {
        cooldown.sampledAt = Date.now()
        if (cooldown.retryAt > 0 && cooldown.sampledAt >= cooldown.retryAt) {
            cooldown.retryAt = 0
            cooldown.expired()
        }
    }

    function extend(delay) {
        if (!(delay > 0)) return false
        var deadline = Math.min(Number.MAX_SAFE_INTEGER, Date.now() + delay)
        if (deadline <= cooldown.retryAt) return false
        cooldown.retryAt = deadline
        return true
    }
}

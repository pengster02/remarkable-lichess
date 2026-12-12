import QtQuick 2.5

// Manual full refresh ("Refresh screen" in the live Actions): cover the area
// in the opposite polarity for a moment, then repaint, both under the
// flashing Content waveform. That clears e-ink ghosting as chessmarkable's
// full refresh does. The area exists only during the refresh: a permanent
// Content area could override the Fast clock and status regions.
//
// main.qml fills the whole window with one, top bar included, and hands
// screens its start() as `refreshWindow`; a screen used without main.qml
// keeps one over its own area.
Item {
    id: screenRefresh
    property bool darkMode: false
    // 0 idle, 1 inverted cover, 2 repaint under the Content area.
    property int phase: 0
    readonly property bool refreshing: screenRefresh.phase > 0

    function start() {
        screenRefresh.phase = 1
        refreshTimer.interval = theme.liveScreenRefreshFlash
        refreshTimer.restart()
    }

    Theme { id: theme; darkMode: screenRefresh.darkMode }

    Timer {
        id: refreshTimer
        onTriggered: {
            if (screenRefresh.phase === 1) {
                screenRefresh.phase = 2
                refreshTimer.interval = theme.liveScreenRefreshSettle
                refreshTimer.restart()
            } else {
                screenRefresh.phase = 0
            }
        }
    }

    Loader {
        objectName: "screenRefreshLoader"
        anchors.fill: parent
        active: screenRefresh.refreshing
        sourceComponent: Item {
            // Taps during the flash would land on an unseen screen.
            MouseArea { anchors.fill: parent }
            Rectangle {
                objectName: "screenRefreshCover"
                anchors.fill: parent
                visible: screenRefresh.phase === 1
                color: theme.text
            }
            EinkRefreshArea {
                objectName: "screenRefreshArea"
                anchors.fill: parent
                displayMethod: EinkRefreshArea.Content
            }
        }
    }
}

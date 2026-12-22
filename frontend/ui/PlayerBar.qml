import QtQuick 2.5

// One side's identity, material and clock, shown as a card directly above or
// below the board -- the standard chess-client arrangement (lichess mobile,
// chess.com): opponent above, you below, both swapping with Flip board.
//
// Every row keeps a fixed slot, so a turn change, a capture or a presence
// update repaints only the part that changed instead of shifting the whole
// card. The side to move gets a heavy outline and a solid clock chip; the idle
// clock keeps a thin outline. Both read without color on e-ink.
//
// Material follows lichess-org/mobile's MaterialDifferenceDisplay: captured
// pieces grouped by role (queen first, pawns last) and the "+N" score after
// them, always in the same row of each player's own card. Same-role pieces
// overlap like the lichess.org web board to keep long trays short.
//
// The top bar can also carry the game's one-line status (turn, submission,
// check, premove, connection) in a strip under its card: `statusText` plus an
// optional `statusAccessory` item for right-aligned details. A visible
// `statusActions` item (an offer's Accept/Decline) takes the right side
// instead, so a decision sits on the line that names it.
Item {
    id: playerBar
    property bool darkMode: false
    property string playerName: ""
    property string playerTitle: ""
    // null when there's no rating to show (AI opponents, or your own bar).
    property var rating: null
    property bool provisional: false
    property string presenceText: ""
    // A departed opponent is actionable (claims), so it reads in full ink.
    property bool presenceAlert: false
    property bool streaming: false
    property bool patron: false
    property string flair: ""
    readonly property string ratingText: playerBar.rating === null
        ? "" : "(" + playerBar.rating + (playerBar.provisional ? "?" : "") + ")"
    readonly property string materialText: playerBar.materialAdvantage > 0
        ? "+" + playerBar.materialAdvantage : ""
    readonly property string profileText: playerBar.buildProfileText()
    property int clockMs: 0
    property string clockLabel: ""
    property bool showClock: true
    // This side is to move -- outlines the card and fills the clock chip.
    property bool active: false
    property bool opponent: false
    property bool lowTime: false
    property int materialAdvantage: 0
    property var capturedPieces: []
    readonly property var capturedDisplay: playerBar.groupCaptured(playerBar.capturedPieces)
    // Status strip under the card. Only the top bar uses it.
    property bool showStatusLine: false
    property string statusText: ""
    // Filled marker + bold text when the player has to act; hollow otherwise.
    property bool statusEmphasized: false
    property Item statusAccessory: null
    // Room the accessory needs to show whole. The status keeps the line
    // first, but where it still shows whole on two caption-size lines
    // beside this much room it wraps to leave it (the final-position
    // notice beside "You lost · Checkmate · −5 rating", round 224). 0: none.
    property real statusAccessoryMinimumWidth: 0
    property Item statusActions: null
    // The live screen reserves a touch-height band; the default fits one line.
    property real statusLineHeight: theme.liveStatusLineHeight
    property string pieceSet: "cburnett"
    readonly property real cardHeight: theme.playerBarHeight

    function adoptStatusAccessory() {
        if (playerBar.statusAccessory) playerBar.statusAccessory.parent = accessorySlot
    }
    function adoptStatusActions() {
        if (playerBar.statusActions) playerBar.statusActions.parent = actionsSlot
    }
    onStatusAccessoryChanged: playerBar.adoptStatusAccessory()
    onStatusActionsChanged: playerBar.adoptStatusActions()
    Component.onCompleted: {
        playerBar.adoptStatusAccessory()
        playerBar.adoptStatusActions()
    }

    function flairLabel(value) {
        if (!value || value.length === 0) return ""
        var slug = value.substring(value.lastIndexOf(".") + 1)
        var words = slug.split("-")
        if (words.length === 0) return ""
        words[0] = words[0].charAt(0).toUpperCase() + words[0].substring(1)
        return words.join(" ")
    }

    function buildProfileText() {
        var details = []
        if (playerBar.presenceText.length > 0) details.push(playerBar.presenceText)
        if (playerBar.streaming) details.push("Live")
        if (playerBar.patron) details.push("Patron")
        var flairName = playerBar.flairLabel(playerBar.flair)
        if (flairName.length > 0) details.push(flairName)
        return details.join(" · ")
    }

    // Stable sort by role value. Capture order changes every few moves, so
    // grouping keeps a tray from reshuffling between snapshots.
    function groupCaptured(pieces) {
        var order = {Q: 0, R: 1, B: 2, N: 3, P: 4, K: 5}
        var items = []
        for (var i = 0; i < pieces.length; i++) items.push({code: pieces[i], index: i})
        items.sort(function(a, b) {
            var roleA = order[a.code.charAt(1)]
            var roleB = order[b.code.charAt(1)]
            if (roleA === undefined) roleA = 6
            if (roleB === undefined) roleB = 6
            return roleA !== roleB ? roleA - roleB : a.index - b.index
        })
        // Offsets are in piece widths: 0.6 of a piece within a role, a piece
        // plus a small gap between roles.
        var out = []
        var offset = 0
        for (var j = 0; j < items.length; j++) {
            if (j > 0) {
                var sameRole = items[j].code.charAt(1) === items[j - 1].code.charAt(1)
                offset += sameRole ? 0.6 : 1.2
            }
            out.push({code: items[j].code, offset: offset})
        }
        return out
    }

    function formatClock(ms) {
        // A subsecond label keeps the one-second cadence. Alternatives are tenths or rounding up.
        if (ms > 0 && ms < 1000) return "<1s"
        var totalSeconds = Math.floor(ms / 1000)
        var hours = Math.floor(totalSeconds / 3600)
        var minutes = Math.floor((totalSeconds % 3600) / 60)
        var seconds = totalSeconds % 60
        var tail = (seconds < 10 ? "0" : "") + seconds
        // An hour or more shows its hours, as Lichess's clockView.ts does; the
        // hour drops lila's leading zero ("1:30:00", not "01:30:00") to fit
        // the chip.
        if (hours > 0) return hours + ":" + (minutes < 10 ? "0" : "") + minutes + ":" + tail
        return minutes + ":" + tail
    }

    Theme { id: theme; darkMode: playerBar.darkMode }

    // An hour or more takes a smaller face in the same chip, as lila's
    // `.time.hour` does (2.3em against 2.8em): sized so "0:00:00" in the
    // widest digits fits in bold. A chip that followed the text would move
    // its edge, and the name beside it, on every tick and every turn, since
    // the face's digits differ in width.
    FontMetrics {
        id: clockMetrics
        font.family: theme.fontFamily
        font.pixelSize: theme.fontClock
        font.bold: true
    }
    readonly property int hourClockPixelSize: {
        // advanceWidth() is a call, which a binding does not follow: reading
        // the metrics' font ties this to it.
        if (clockMetrics.font.family !== theme.fontFamily || clockMetrics.height <= 0) return theme.fontClock
        var widest = 0
        for (var digit = 0; digit < 10; ++digit) widest = Math.max(widest, clockMetrics.advanceWidth(String(digit)))
        var template = 5 * widest + 2 * clockMetrics.advanceWidth(":")
        var room = theme.clockChipWidth - theme.spacingXs * 2
        return template > 0 ? Math.min(theme.fontClock, Math.floor(theme.fontClock * room / template)) : theme.fontClock
    }
    readonly property bool showsHours: playerBar.clockLabel.length === 0 && playerBar.clockMs >= 3600000
    height: playerBar.cardHeight + (playerBar.showStatusLine ? playerBar.statusLineHeight : 0)

    Rectangle {
        id: card
        objectName: "playerCard"
        width: parent.width
        height: playerBar.cardHeight
        radius: theme.cardRadius
        color: theme.cardBackground
        // Weight, not color, marks the side to move; content keeps fixed
        // margins so the heavier outline never moves the text.
        border.width: playerBar.active ? theme.liveActiveCardBorder : 1
        border.color: playerBar.active
            ? (playerBar.lowTime ? theme.errorText : theme.text)
            : theme.cardBorder

        Column {
            id: identity
            anchors.left: parent.left
            anchors.leftMargin: theme.spacingSmall
            anchors.right: clockChip.visible ? clockChip.left : parent.right
            anchors.rightMargin: theme.spacingSmall
            anchors.top: parent.top
            anchors.topMargin: theme.liveCardPadding
            spacing: theme.liveCardRowSpacing

            Row {
                id: nameRow
                width: parent.width
                height: theme.fontLarge
                spacing: theme.spacingXs

                Rectangle {
                    id: titleBadge
                    visible: playerBar.playerTitle.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: visible ? Math.ceil(titleLabel.implicitWidth) + theme.spacingXs : 0
                    height: theme.fontLarge - 4
                    radius: theme.cardRadius / 2
                    color: "transparent"
                    border.width: 2
                    border.color: theme.text

                    Text {
                        id: titleLabel
                        objectName: "playerTitleText"
                        anchors.centerIn: parent
                        text: playerBar.playerTitle
                        font.family: theme.fontFamily
                        font.pixelSize: theme.fontSmall
                        font.bold: true
                        font.letterSpacing: 1
                        color: theme.text
                    }
                }

                Text {
                    objectName: "playerNameText"
                    // Round the natural width up before capping it. Rounding down
                    // truncates fitting names, while uncapped width hides ratings.
                    width: Math.min(Math.ceil(implicitWidth), Math.max(0, parent.width
                        - (titleBadge.visible ? titleBadge.width + parent.spacing : 0)
                        - (ratingLabel.visible ? ratingLabel.width + parent.spacing : 0)))
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    text: playerBar.playerName
                    // A 20-character name (Lichess's longest) is 370-436 px
                    // at the body size, more than the card leaves it beside
                    // a title and a rating (359 px in portrait, 265-350 px
                    // beside the landscape board). It steps down to the
                    // caption size before it elides. implicitWidth stays the
                    // full-size width, so the cap above is unchanged.
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: theme.fontCaption
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontBody
                    font.bold: playerBar.opponent
                    elide: Text.ElideRight
                    color: theme.text
                }

                Text {
                    id: ratingLabel
                    objectName: "playerRatingText"
                    visible: text.length > 0
                    width: Math.ceil(implicitWidth)
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    text: playerBar.ratingText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    color: theme.textMuted
                }
            }

            // Always reserved: the first capture must not push the name up.
            Row {
                id: materialRow
                objectName: "playerMaterialRow"
                width: parent.width
                height: theme.liveMaterialRowHeight
                spacing: theme.spacingXs

                Item {
                    id: capturedPiecesRow
                    objectName: "playerCapturedPieces"
                    readonly property int pieceCount: playerBar.capturedDisplay.length
                    readonly property real naturalUnits: pieceCount > 0
                        ? playerBar.capturedDisplay[pieceCount - 1].offset + 1 : 0
                    readonly property real basePiece: theme.liveCapturedPieceSize
                    readonly property real room: Math.max(0, materialRow.width
                        - (materialLabel.visible ? materialLabel.width + materialRow.spacing : 0))
                    readonly property real pieceWidth: pieceCount > 0
                        ? Math.min(basePiece, room / naturalUnits) : 0
                    visible: pieceCount > 0
                    width: naturalUnits * pieceWidth
                    height: parent.height

                    Repeater {
                        model: playerBar.capturedDisplay
                        Image {
                            required property var modelData
                            x: modelData.offset * capturedPiecesRow.pieceWidth
                            anchors.verticalCenter: parent.verticalCenter
                            width: capturedPiecesRow.pieceWidth
                            height: width
                            source: "../assets/pieces/" + playerBar.pieceSet + "/" + modelData.code + ".png"
                            fillMode: Image.PreserveAspectFit
                            smooth: false
                            sourceSize.width: theme.liveCapturedPieceSize
                            sourceSize.height: theme.liveCapturedPieceSize
                        }
                    }
                }

                Text {
                    id: materialLabel
                    objectName: "playerMaterialText"
                    visible: text.length > 0
                    width: Math.ceil(implicitWidth)
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    text: playerBar.materialText
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLabel
                    font.bold: true
                    color: theme.text
                }
            }

            Text {
                objectName: "playerProfileText"
                visible: text.length > 0
                width: parent.width
                height: theme.fontSmall
                verticalAlignment: Text.AlignVCenter
                text: playerBar.profileText
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                font.bold: playerBar.presenceAlert
                elide: Text.ElideRight
                color: playerBar.presenceAlert ? theme.text : theme.textMuted
            }
        }

        Rectangle {
            id: clockChip
            objectName: "playerClockChip"
            visible: playerBar.showClock
            anchors.right: parent.right
            anchors.rightMargin: theme.spacingXs
            anchors.verticalCenter: parent.verticalCenter
            // Wider only for what the usual width cannot hold: a label, or
            // ten hours or more.
            width: Math.max(theme.clockChipWidth, clockText.implicitWidth + theme.spacingXs * 2)
            height: parent.height - theme.spacingXs * 2
            radius: theme.compactControlRadius
            // Running clock = solid ink chip; idle clock = outlined chip, so both
            // still read as clocks and the difference survives grayscale.
            color: playerBar.active
                ? (playerBar.lowTime ? theme.errorText : theme.text)
                : "transparent"
            border.width: playerBar.active ? 0 : 2
            border.color: playerBar.lowTime ? theme.errorText : theme.cardBorder

            Text {
                id: clockText
                objectName: "playerClockText"
                anchors.centerIn: parent
                text: playerBar.clockLabel || playerBar.formatClock(playerBar.clockMs)
                font.family: theme.fontFamily
                font.pixelSize: playerBar.showsHours ? playerBar.hourClockPixelSize : theme.fontClock
                font.bold: playerBar.active || playerBar.lowTime
                color: playerBar.active
                    ? theme.background
                    : (playerBar.lowTime ? theme.errorText : theme.text)
            }

            // Low time needs a cue beyond red, which the color panel dithers
            // to a dull tone: an inner ring, in the chip's contrasting ink,
            // doubles the outline of a waiting clock and rims a running one.
            Rectangle {
                objectName: "playerLowTimeRing"
                anchors.fill: parent
                anchors.margins: theme.liveLowTimeRingInset
                visible: playerBar.lowTime && playerBar.clockLabel.length === 0
                color: "transparent"
                radius: Math.max(0, clockChip.radius - theme.liveLowTimeRingInset)
                border.width: theme.liveLowTimeRingWidth
                border.color: playerBar.active ? theme.background : theme.errorText
            }

            EinkRefreshArea {
                anchors.fill: parent
                // Only the side to move is ticking locally; keep the idle chip on
                // Content so turn swaps still look clean without Fast chatter.
                displayMethod: playerBar.active
                    ? EinkRefreshArea.Fast
                    : EinkRefreshArea.Content
            }
        }
    }

    Item {
        id: statusLine
        objectName: "playerStatusLine"
        visible: playerBar.showStatusLine
        y: card.height
        width: parent.width
        height: playerBar.statusLineHeight

        // Filled = you have to act, hollow = waiting or informational -- the
        // same solid-vs-open language as the connectivity dot in main.qml.
        Rectangle {
            id: statusMarker
            objectName: "playerStatusMarker"
            visible: playStatus.visible
            anchors.left: parent.left
            anchors.leftMargin: theme.spacingSmall
            anchors.verticalCenter: parent.verticalCenter
            width: theme.liveStatusMarkerSize
            height: width
            radius: width / 2
            color: playerBar.statusEmphasized ? theme.text : "transparent"
            border.width: playerBar.statusEmphasized ? 0 : 3
            border.color: theme.text
        }

        // The status's own one-line width at full size. Its implicitWidth
        // follows the Fit size, which follows its width, which the details
        // beside it take from what the status needs: a binding loop.
        TextMetrics {
            id: playStatusMetrics
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: playerBar.statusEmphasized
            text: playerBar.statusText
        }

        Text {
            id: playStatus
            objectName: "playerStatusText"
            visible: playerBar.statusText.length > 0
            anchors.left: statusMarker.right
            anchors.leftMargin: theme.spacingXs
            anchors.verticalCenter: parent.verticalCenter
            // The status gets the line first; it elides only if it alone overflows.
            width: Math.max(0, Math.min(Math.ceil(playStatusMetrics.advanceWidth),
                accessorySlot.x - x - (accessorySlot.width > 0 ? theme.spacingSmall : 0)))
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            text: playerBar.statusText
            font.family: theme.fontFamily
            font.pixelSize: theme.fontLabel
            font.bold: playerBar.statusEmphasized
            // A long notice wraps to a second line where the band has room,
            // stepping down to fontSmall, before it elides: the end of a
            // notice is what says what to do ("Check the connection."). A
            // one-line strip steps down to fontSmall on its one line.
            // No line cap when wrapping: Fit sizes against the band's height,
            // and a cap of 2 would let it measure only the lines it keeps,
            // so it never stepped down. Height elides what still overflows.
            readonly property bool twoLines: parent.height >= theme.fontSmall * 2.6
            wrapMode: twoLines ? Text.WordWrap : Text.NoWrap
            maximumLineCount: twoLines ? undefined : 1
            fontSizeMode: twoLines ? Text.Fit : Text.HorizontalFit
            minimumPixelSize: theme.fontSmall
            // Three caption-size lines are 111 px and the band 108, so a
            // failure beside an open offer's Accept and Decline ("Takeback
            // offered · Lichess sent a reply this app couldn't read. Try
            // again shortly.", 484 px wide in portrait) lost its last words.
            // A status that needs three lines at the caption size draws them
            // a few percent closer; one that fits in two keeps its size and
            // spacing.
            lineHeight: twoLines && captionWrap.lineCount > 2
                ? Math.max(0.95, Math.min(1, (height - 1.5) / (3 * captionWrap.contentHeight / captionWrap.lineCount))) : 1
            elide: Text.ElideRight
            color: theme.text

            // The status wrapped at the caption size, at its width: its line
            // count, and its lines as Text lays them out (a little taller
            // than FontMetrics' line spacing).
            Text {
                id: captionWrap
                visible: false
                width: playStatus.width
                text: playStatus.text
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                font.bold: playerBar.statusEmphasized
            }
        }

        // Marker and text change together on every turn: one Fast region.
        EinkRefreshArea {
            anchors.left: statusMarker.left
            anchors.right: playStatus.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            visible: playStatus.visible
            displayMethod: EinkRefreshArea.Fast
        }

        // Details yield to the status: they keep their full width when it fits
        // after the whole status, shrink down to a readable minimum, and
        // otherwise step aside instead of eliding both texts.
        Item {
            id: accessorySlot
            readonly property Item accessory: playerBar.statusAccessory
            readonly property real wanted: accessory && accessory.visible ? Math.ceil(accessory.implicitWidth) : 0
            readonly property real statusNeeds: playStatus.visible
                ? theme.spacingSmall + statusMarker.width + theme.spacingXs +
                    Math.ceil(playStatusMetrics.advanceWidth) + theme.spacingSmall
                : theme.spacingSmall
            readonly property real room: Math.max(0, statusLine.width - theme.spacingXs - statusNeeds)
            readonly property real minimum: Math.min(wanted, playerBar.statusAccessoryMinimumWidth)
            // The status's room beside a slot of `minimum`, and whether it
            // shows whole there: two lines at the caption size, no word
            // wider than the room.
            readonly property real statusRoomBesideMinimum: Math.max(0, statusLine.width - theme.spacingXs - minimum -
                (theme.spacingSmall + statusMarker.width + theme.spacingXs + theme.spacingSmall))
            readonly property bool statusYields: minimum > room && playStatus.visible && playStatus.twoLines &&
                statusBesideMinimum.width > 0 && statusBesideMinimum.lineCount <= 2 &&
                statusBesideMinimum.contentWidth <= statusBesideMinimum.width + 0.5
            anchors.right: actionsSlot.shown ? actionsSlot.left : parent.right
            anchors.rightMargin: theme.spacingXs
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            visible: !actionsSlot.shown
            width: actionsSlot.shown ? 0
                : statusYields ? minimum
                : room >= Math.min(wanted, theme.touchTarget * 2) ? Math.min(wanted, room) : 0

            Text {
                id: statusBesideMinimum
                visible: false
                width: accessorySlot.statusRoomBesideMinimum
                text: playerBar.statusText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                font.bold: playerBar.statusEmphasized
            }
        }

        // Decisions keep their full touch size at the right end; the status
        // text, not the buttons, gives way when the line is short.
        Item {
            id: actionsSlot
            objectName: "playerStatusActions"
            readonly property Item actions: playerBar.statusActions
            readonly property bool shown: actions !== null && actions.visible
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: shown ? Math.ceil(actions.width) : 0
        }
    }
}

import QtQuick 2.5
import "SeekMemory.js" as SeekMemory

Rectangle {
    id: seekScreen
    anchors.fill: parent
    color: theme.background
    Theme { id: theme; darkMode: seekScreen.darkMode }
    ChessDisplay { id: chessDisplay }
    property var backendSender
    property var navigateTo
    property var openGame: function() {}
    property bool darkMode: false
    property bool waiting: false
    property string waitingLabel: ""
    // One preference covers player matches. A global setting would imply rated
    // computer play, while per-action toggles would repeat the same choice.
    property bool rated: false
    // "white"/"black"/"random" -- same enum Lichess's own ChallengeColor.yaml
    // uses for seeks, direct challenges, and computer games.
    property string selectedColor: "random"
    // Which way to start a game is on screen: "seek", "challenge", "open" or
    // "computer" (the same names pendingAction uses). Each mode fits one page,
    // so a tab replaces paging past forms that do not apply.
    property string mode: "seek"
    // Custom stays open while its values are edited, even when they match a
    // preset; otherwise reaching 10+0 with the steppers would close the editor.
    property bool customClock: false
    // Days per move instead of a clock (correspondence). The link request
    // takes a clock only, so Link or QR code keeps the clock choice.
    property bool correspondence: false
    readonly property bool correspondenceAvailable: mode !== "open"
    readonly property bool correspondenceActive: correspondence && correspondenceAvailable
    // Days of a correspondence seek being posted, 0 otherwise. It is posted
    // once and stays open on Lichess, so it never waits here for an opponent.
    property int postingSeekDays: 0
    property int computerLevel: 3
    // The returned link remains usable after leaving this screen.
    property var openChallengeUrls: null
    property string openChallengeSummary: ""
    property var nextRequestId
    property string pendingAction: ""
    property string waitingChallengeGameId: ""
    // Account events can arrive before the challenge ID. Saving only the first
    // could miss the match, and an account-wide cache would outlive this request.
    property var directGameStartIds: []
    // Those starts themselves, and a real-time challenge's terms
    // {opponent, rated, color, speed}: a challenge whose answer was lost
    // opens its friend's accept (SeekMemory.lostChallenge).
    property var directGameStarts: []
    property var challengeTerms: null
    property string challengeConnectionError: ""
    property int matchRequestId: 0
    property string seekMatchBeforeAckId: ""
    // Retain the submitted preferences: reading the form can use later edits,
    // and waiting for the seek acknowledgement can lose an early game event.
    property var seekPreferences: null
    // What the pending request asked for, captured at submission for the
    // status panel. The form can change underneath, and it is hidden anyway.
    property string matchSummary: ""
    property bool seekEnded: false
    readonly property bool connectingMatch: (pendingAction === "seek" && postingSeekDays === 0) ||
        pendingAction === "challenge"
    readonly property bool trackingDirectChallenge: pendingAction === "challenge" || waitingChallengeGameId.length > 0
    // Whether the challenge waited on is by correspondence, captured at
    // submission: the hidden form can change underneath.
    property bool waitingChallengeByCorrespondence: false
    // Lichess refuses this token's challenge reads (no challenge:read), so
    // Home lists no challenges the account sent; set by main.qml.
    property bool challengeListUnreadable: false
    // The backend withdraws a real-time challenge the player leaves before
    // Lichess settles it: lila would keep it acceptable as Offline for three
    // hours. A correspondence challenge stays open for Lichess's two weeks,
    // and so does one whose connection was lost, as its game may have started.
    readonly property bool leavingWithdrawsChallenge: trackingDirectChallenge &&
        !waitingChallengeByCorrespondence && !challengeConnectionError
    readonly property bool creatingMatch: pendingAction === "open" || pendingAction === "computer"
    readonly property bool canCancelMatch: matchRequestId > 0 && (connectingMatch || waiting)
    readonly property bool showingSetup: !waiting && !connectingMatch && !seekEnded
    readonly property bool showingShare: mode === "open" && openChallengeUrls !== null
    // A wait on every game-creation route (an outage, or a route not known).
    property bool matchCreationCoolingDown: false
    property bool matchCreationUnavailable: false
    // Lichess rate-limits real-time seeks with computer games, and
    // challenges with open links: a limit on one group leaves the other
    // free. A correspondence seek is outside both (lila posts it without
    // the setup limit), so only a wait on every route holds it.
    property bool seeksAndComputerCoolingDown: false
    property bool challengesAndLinksCoolingDown: false
    // Lichess limits challenges to a player per account: seeks, open
    // challenges and computer games can still start meanwhile.
    property bool challengeCreationCoolingDown: false
    readonly property bool canSubmit: !waiting && pendingAction.length === 0 && !matchCreationCoolingDown
    readonly property bool canSubmitSeek: canSubmit && (correspondenceActive || !seeksAndComputerCoolingDown)
    readonly property bool canSubmitComputer: canSubmit && !seeksAndComputerCoolingDown
    readonly property bool canSubmitOpen: canSubmit && !challengesAndLinksCoolingDown
    readonly property bool canSubmitChallenge: canSubmitOpen && !challengeCreationCoolingDown
    // The game-starting action on screen, or "" while a status or a link
    // replaces the setup. It names the docked button that shows.
    readonly property string primaryAction: showingSetup ? (showingShare ? "" : mode)
        : (seekEnded ? "seek" : "")
    // Bottom edge of the area that the form, its feedback, and the docked
    // action share: the page's bottom margin (Back lives in the top bar).
    readonly property real setupAreaBottom: seekScreen.height - theme.pageBottomMargin
    // Memory is written only after the last visit's setup is restored, so
    // the defaults of a new screen never overwrite it.
    property bool choicesRestored: false
    property string formError: ""
    readonly property string setupNotice: matchCreationCoolingDown
        ? (matchCreationUnavailable
            ? "Lichess game creation is temporarily unavailable. Try again shortly."
            : "Lichess is limiting game creation. Try again shortly.")
        : (mode === "seek" && !correspondenceActive || mode === "computer") && seeksAndComputerCoolingDown
        ? "Lichess is limiting seeks and computer games. Try again shortly."
        : (mode === "challenge" || mode === "open") && challengesAndLinksCoolingDown
        ? "Lichess is limiting challenges and open links. Try again shortly."
        : mode === "challenge" && challengeCreationCoolingDown
        ? "Lichess is limiting challenges from this account. Try again shortly."
        : formError
    property Item setupRetryItem: null
    // Immediate feedback keeps the form in view. A shared floor rejects valid
    // direct games, while waiting for the backend would briefly hide the form.
    readonly property var seekClockLimits: ({
        maximumIncrement: 180,
        minimumEstimateSeconds: 480,
        classicalMinimumEstimateSeconds: 1500,
        speedError: "Choose Rapid or slower for matchmaking, such as 8+0 or 5+5."
    })
    readonly property var challengeClockLimits: ({
        maximumIncrement: 180,
        minimumEstimateSeconds: 180,
        speedError: "Choose Blitz or slower for tablet play, such as 3+0 or 1+3."
    })
    // Lichess's lobby pools (lila PoolList: 1+0 ... 30+20) that the Board API
    // accepts. Matchmaking starts at Rapid; other games start at Blitz. Bullet
    // pools are left out because neither path can play them on the tablet.
    readonly property var seekPresets: [
        {minutes: 10, increment: 0}, {minutes: 10, increment: 5}, {minutes: 15, increment: 10},
        {minutes: 30, increment: 0}, {minutes: 30, increment: 20}
    ]
    readonly property var playerPresets: [
        {minutes: 3, increment: 0}, {minutes: 3, increment: 2}, {minutes: 5, increment: 0},
        {minutes: 5, increment: 3}, {minutes: 10, increment: 0}, {minutes: 10, increment: 5},
        {minutes: 15, increment: 10}, {minutes: 30, increment: 0}, {minutes: 30, increment: 20}
    ]
    // Lichess's custom-game slider values (lila setup/timeControl.ts), with
    // the ¼, ½, ¾ and 1.5 starts below two minutes.
    readonly property var minuteSteps: [0, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13,
        14, 15, 16, 17, 18, 19, 20, 25, 30, 35, 40, 45, 60, 75, 90, 105, 120, 135, 150, 165, 180]
    // The starting times Lichess takes besides whole minutes, 15, 30, 45 and
    // 90 s (lila ApiConfig.clockLimitSeconds, HookConfig.validateTime),
    // written as Lichess writes them (scalachess Clock.Config.limitString).
    readonly property var secondsStarts: [
        {seconds: 15, text: "¼"}, {seconds: 30, text: "½"}, {seconds: 45, text: "¾"}, {seconds: 90, text: "1.5"}
    ]
    readonly property var incrementSteps: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
        18, 19, 20, 25, 30, 35, 40, 45, 60, 90, 120, 150, 180]
    // The API's `days` choices for seeks and challenges alike.
    readonly property var daySteps: SeekMemory.correspondenceDays
    readonly property var modeOptions: [
        {id: "seek", label: "Quick pairing"},
        {id: "challenge", label: "Challenge a friend"},
        {id: "open", label: "Link or QR code"},
        {id: "computer", label: "Play the computer"}
    ]
    readonly property Item minutesField: minutesStepper.field
    readonly property Item incrementField: incrementStepper.field
    readonly property var clockMinutes: clockMinutesFromText(minutesStepper.text)
    readonly property var clockIncrement: wholeNumber(incrementStepper.text)
    readonly property var clockDays: wholeNumber(daysStepper.text)
    readonly property bool keyboardActive: minutesField.activeFocus ||
        incrementField.activeFocus || usernameField.activeFocus
    // The account's ratings by speed, [{speed, rating, provisional}], as Home
    // last loaded them; main.qml keeps this current.
    property var speedRatings: []
    // Lichess's own setup shows your rating at the chosen clock's speed, or
    // in Chess960, whose one rating covers every speed (lila PerfType).
    // Computer games are unrated, so they show none.
    readonly property bool speedRatingApplies: mode !== "computer" && !!speedRatings && speedRatings.length > 0
    readonly property string ratingKey: chess960 ? "chess960"
        : correspondenceActive ? "correspondence" : speedKey(clockMinutes, clockIncrement)
    readonly property var selectedSpeedRating: {
        if (!speedRatingApplies) return null
        var key = ratingKey
        for (var i = 0; key && i < speedRatings.length; ++i) {
            var entry = speedRatings[i]
            if (entry && entry.speed === key && typeof entry.rating === "number") return entry
        }
        return null
    }
    // "?" marks a provisional rating, as on Home.
    readonly property string speedRatingText: selectedSpeedRating
        ? "Your " + chessDisplay.speedLabel(selectedSpeedRating.speed) + " rating: " +
          selectedSpeedRating.rating + (selectedSpeedRating.provisional === true ? "?" : "")
        : ""
    // Quick pairing can keep to opponents near your rating at the chosen
    // speed, as Lichess mobile's rating filter does: 0 sends no range,
    // otherwise this many points either side. Real-time and correspondence
    // seeks both take it (api-board-seek.yaml's shared `ratingRange`).
    property int ratingRangeDelta: 0
    // With no range a correspondence seek is open to anyone (lila
    // Seek.realRatingRange), but a real-time one still pairs near your
    // rating: lila's default band, the fifth of players around it
    // (RatingRange.defaultFor), or a pool's own rating gap.
    readonly property string openRangeLabel: correspondenceActive ? "Any" : "Near"
    readonly property var ratingRangeDeltas: [0, 200, 400]
    // Lichess ratings run from 400 to 4000 (lila's Glicko bounds), so a
    // range is clamped to them and never inverts. lila's seek range reads a
    // low end of 400 or less as no lower limit and a high end of 2900 or
    // more (RatingRange.min and .max) as no upper limit; the summary says so.
    readonly property int ratingRangeFloor: 400
    readonly property int ratingRangeCeiling: 4000
    readonly property int ratingRangeOpenAbove: 2900
    // Like Lichess mobile, only an established rating at the chosen speed
    // centres a range: a provisional one still moves fast, and with none
    // there is nothing to centre on. Choosing stays remembered meanwhile.
    readonly property bool ratingRangeAvailable: {
        var entry = selectedSpeedRating
        return mode === "seek" && !!entry && entry.provisional !== true &&
            entry.rating === Math.floor(entry.rating) &&
            entry.rating >= ratingRangeFloor && entry.rating <= ratingRangeCeiling
    }
    // What a seek sends: {min, max}, or null to leave the range to Lichess.
    readonly property var seekRatingRange: ratingRangeAvailable && ratingRangeDelta > 0
        ? ratingRangeAround(selectedSpeedRating.rating, ratingRangeDelta) : null
    // Holds the control's place when no range can be offered, saying why.
    readonly property string ratingRangeNote: {
        if (ratingRangeAvailable) return ""
        var lead = openRangeLabel + ": "
        if (selectedSpeedRating && selectedSpeedRating.provisional === true) return lead + "your rating is provisional."
        return lead + (ratingKey ? "no " + chessDisplay.speedLabel(ratingKey) + " rating yet." : "no clock chosen yet.")
    }

    // A result card's Rematch or New opponent: the finished game's terms
    // (BoardScreen.playAgain), taken at once so no later visit resends them.
    property var queuedGame: null
    // A Rematch of a From Position game starts from that position, in a
    // challenge or computer game. Another mode or Rated (which Lichess
    // refuses for a position) drops it, and a note says while it applies.
    // Lichess deals a computer game's Chess960 start itself (lila starts a
    // computer game from a position only in From Position), so a Chess960
    // start applies to a challenge only.
    property string startFen: ""
    readonly property bool startFenApplies: startFen.length > 0
        && (mode === "challenge" || mode === "computer" && !chess960)
    // Standard or Chess960, which every route takes (lila's seek, challenge,
    // computer and open-challenge forms): Lichess picks one of the 960
    // starts, or a Chess960 Rematch keeps its game's start (startFen).
    property string variant: "standard"
    readonly property bool chess960: variant === "chess960"
    // lila ApiConfig.validRated: Lichess rates a Chess960 challenge only
    // with a clock. (An open challenge always has one here.)
    readonly property bool chess960RatedWithoutClock: chess960 && rated && correspondenceActive && mode === "challenge"

    // Landscape (a Type Folio, or a turned canvas) is wide and short: the
    // mode picker runs four across, and the form splits into two columns
    // under it: the time control tiles (four across in every mode) with the
    // Opponents range on the left, the rest on the right, so each mode fits
    // one page on the Paper Pro Move. The two
    // columns need about sixteen touch targets across, four tiles and the
    // portrait form's rows; the Move's 1696 px is the narrowest reMarkable
    // that turns, and a narrower wide area keeps one column and pages.
    readonly property bool sideBySide: width > height && width >= theme.touchTarget * 16
    onSideBySideChanged: placeFormSections()
    // The portrait order of the form, taken once it exists. Moving an item
    // back appends it to its parent, so turning back to portrait puts every
    // child back in this order rather than at the end.
    property var portraitFormOrder: []
    property var portraitTimeOrder: []

    function placeFormSections() {
        if (portraitFormOrder.length === 0) return
        // The Opponents range stays under the rating line it is centred on.
        var left = [timeControlSection, ratingRangeRow]
        var right = [playerChallengeSection, computerLevelSection, customClockEditor, correspondenceEditor,
                     timeKeyboardDoneButton, variantControl, preferencesRow, seekChosenColorNote,
                     seekStartPositionNote]
        if (seekScreen.sideBySide) {
            seekScreen.settleColumns()
            for (var j = 0; j < left.length; j++) left[j].parent = formLeftPane
            for (var i = 0; i < right.length; i++) right[i].parent = formRightPane
            seekScreen.settleColumns()
        } else if (timeControlSection.parent !== seekColumn) {
            seekScreen.settleColumns()
            seekScreen.reappend(seekColumn, portraitFormOrder)
            seekScreen.reappend(timeControlSection, portraitTimeOrder)
            seekScreen.settleColumns()
        }
    }

    // From Qt 6.9 a column stops drawing a hidden or empty row and passes
    // touches by it, and undoes that only when the same column lays the row
    // out shown. A row hidden in one column and shown before the next one
    // lays it out stayed blank and dead: the variant choice after a turned
    // rematch from a position, Custom's clock steppers leaving the time
    // section, and Cancel or Edit game setup, which turning back takes out
    // of the portrait column and puts back in order. So lay out every column
    // of the form before rows move and after: one with nothing changed
    // since it last laid out does nothing. Inner columns go first: an outer
    // one laying out the time section before the section has laid out its
    // own rows sees it empty and hides it, and a New game opened turned
    // then carried it to the left pane blank and dead.
    function settleColumns() {
        var columns = [timeControlSection, formLeftPane, formRightPane, seekColumn]
        for (var i = 0; i < columns.length; i++) columns[i].forceLayout()
    }

    // Through a holder rather than null, whose missing width the
    // children's own bindings would read.
    function reappend(container, order) {
        for (var i = 0; i < order.length; i++) {
            order[i].parent = reorderHolder
            order[i].parent = container
        }
    }

    Item { id: reorderHolder; visible: false }

    Component.onCompleted: {
        portraitFormOrder = Array.prototype.slice.call(seekColumn.children)
        portraitTimeOrder = Array.prototype.slice.call(timeControlSection.children)
        placeFormSections()
        restoreChoices()
        queuedGame = SeekMemory.takeQueuedGame()
        // main.qml connects the backend just after the screen is created.
        if (queuedGame) Qt.callLater(seekScreen.startQueuedGame)
    }
    // A correspondence seek being posted is left to finish: Lichess may
    // already have it, and the app records its answer for Home's notice.
    // A real-time seek left this way may have been paired already: main.qml
    // opens a matching start that follows (SeekMemory.closedSeek).
    // Set once main.qml's Loader lets the screen go. A call queued with
    // Qt.callLater still runs after that, on Qt 6.4 to its end (a replay
    // sent from a screen no one sees) and on 6.12 to its first method call,
    // so queued work returns first.
    property bool discarded: false
    Component.onDestruction: {
        seekScreen.discarded = true
        if (seekScreen.matchRequestId > 0 && seekScreen.postingSeekDays === 0 && seekScreen.backendSender) {
            seekScreen.rememberClosedSeek()
            seekScreen.backendSender({type: "CancelMatch", request_id: seekScreen.matchRequestId})
        }
    }

    onModeChanged: rememberChoices()
    onRatedChanged: {
        rememberChoices()
        // A Chess960 start can be rated; any other position cannot.
        if (rated && !chess960) startFen = ""
    }
    // The refusal goes once casual, a clock or Standard settles it.
    onChess960RatedWithoutClockChanged: {
        if (!chess960RatedWithoutClock && formError === chess960RatedMessage) formError = ""
    }
    // A Rematch's start belongs to its variant.
    onVariantChanged: {
        rememberChoices()
        startFen = ""
    }
    onSelectedColorChanged: {
        rememberChoices()
        dropAnsweredColorRefusal()
    }
    onComputerLevelChanged: rememberChoices()
    onCustomClockChanged: rememberChoices()
    onClockMinutesChanged: rememberChoices()
    onClockIncrementChanged: rememberChoices()
    onCorrespondenceChanged: rememberChoices()
    onCorrespondenceActiveChanged: dropAnsweredColorRefusal()
    onClockDaysChanged: rememberChoices()
    onRatingRangeDeltaChanged: rememberChoices()

    function isClockValue(value) {
        return typeof value === "number" && value === Math.floor(value) && value >= 0 && value <= 180
    }

    // Your rating ± delta, kept within the ratings Lichess can hold.
    function ratingRangeAround(rating, delta) {
        var low = Math.max(ratingRangeFloor, rating - delta)
        var high = Math.min(ratingRangeCeiling, rating + delta)
        return low < high ? {min: low, max: high} : null
    }

    // A no-break space keeps the word with its numbers when the summary wraps.
    // Lichess pairs a range reaching 2900 with anyone above its low end.
    function ratingRangeDescription(range) {
        if (range.max >= ratingRangeOpenAbove) return "Opponents\u00a0" + range.min + "+"
        return "Opponents\u00a0" + range.min + "–" + range.max
    }

    // Reopening New game shows the setup it was left with in this session:
    // the same tab, clock, side, level and opponent, as Lichess's own setup
    // forms do. Every value is checked again, and anything unusable keeps
    // its default.
    function restoreChoices() {
        var saved = SeekMemory.recall()
        if (saved) {
            if (modeOptions.some(function(option) { return option.id === saved.mode })) mode = saved.mode
            if (isClockMinutes(saved.minutes) && isClockValue(saved.increment)) {
                minutesStepper.text = minutesText(saved.minutes)
                incrementStepper.text = String(saved.increment)
            }
            customClock = saved.customClock === true
            correspondence = saved.correspondence === true
            if (daySteps.indexOf(saved.days) !== -1) daysStepper.text = String(saved.days)
            if (typeof saved.rated === "boolean") rated = saved.rated
            if (saved.variant === "standard" || saved.variant === "chess960") variant = saved.variant
            if (["white", "black", "random"].indexOf(saved.color) !== -1) selectedColor = saved.color
            if (saved.computerLevel >= 1 && saved.computerLevel <= 8 &&
                    saved.computerLevel === Math.floor(saved.computerLevel)) {
                computerLevel = saved.computerLevel
            }
            if (typeof saved.username === "string") usernameField.text = saved.username
            if (ratingRangeDeltas.indexOf(saved.ratingRangeDelta) !== -1) ratingRangeDelta = saved.ratingRangeDelta
        }
        choicesRestored = true
    }

    function rememberChoices() {
        if (!choicesRestored) return
        var previous = SeekMemory.recall() || {}
        SeekMemory.remember({
            mode: mode,
            // A half-typed clock keeps the last whole values.
            minutes: isNaN(clockMinutes) ? previous.minutes : clockMinutes,
            increment: isNaN(clockIncrement) ? previous.increment : clockIncrement,
            customClock: customClock,
            correspondence: correspondence,
            days: daySteps.indexOf(clockDays) !== -1 ? clockDays : previous.days,
            rated: rated,
            variant: variant,
            color: selectedColor,
            computerLevel: computerLevel,
            username: usernameField.text,
            ratingRangeDelta: ratingRangeDelta
        })
    }

    Timer {
        id: matchSettlement
        objectName: "matchSettlement"
        // EOF can precede the separate game event. Ending immediately loses
        // that match, while waiting forever strands the expired seek.
        interval: 5000
        onTriggered: {
            if (seekScreen.challengeConnectionError) {
                seekScreen.finishChallenge("", seekScreen.challengeConnectionError)
                return
            }
            // A match announced later still opens (main.qml).
            seekScreen.rememberClosedSeek()
            seekScreen.clearWaiting()
            seekScreen.seekEnded = true
        }
    }

    function wholeNumber(text) {
        var trimmed = String(text).trim()
        return /^\d+$/.test(trimmed) ? Number(trimmed) : NaN
    }

    // Whole minutes, or one of the seconds starts as written or typed (½,
    // 0.5, .5): NaN for anything else.
    function clockMinutesFromText(text) {
        var trimmed = String(text).trim()
        if (/^\d+$/.test(trimmed)) return Number(trimmed)
        var decimal = /^\d*\.\d+$/.test(trimmed) ? Number(trimmed) * 60 : NaN
        for (var i = 0; i < secondsStarts.length; ++i) {
            if (trimmed === secondsStarts[i].text || decimal === secondsStarts[i].seconds)
                return secondsStarts[i].seconds / 60
        }
        return NaN
    }

    function minutesText(minutes) {
        for (var i = 0; i < secondsStarts.length; ++i) {
            if (minutes * 60 === secondsStarts[i].seconds) return secondsStarts[i].text
        }
        return String(minutes)
    }

    function isClockMinutes(value) {
        return isClockValue(value) || (typeof value === "number" &&
            secondsStarts.some(function(start) { return value * 60 === start.seconds }))
    }

    // The clock as a creation message names it: a seconds start goes as
    // limit_seconds with minutes 0, as the backend takes it.
    function clockFields(minutes, increment) {
        return minutes === Math.floor(minutes) ? {minutes: minutes, increment: increment}
            : {minutes: 0, limit_seconds: Math.round(minutes * 60), increment: increment}
    }

    function estimatedClockSeconds(minutes, increment) {
        return minutes * 60 + increment * 40
    }

    // Lichess's speed bands for an estimated game length, as the API names them.
    function speedKey(minutes, increment) {
        if (isNaN(minutes) || isNaN(increment) || (minutes === 0 && increment === 0)) return ""
        var estimate = estimatedClockSeconds(minutes, increment)
        if (estimate < 30) return "ultraBullet"
        if (estimate < 180) return "bullet"
        if (estimate < 480) return "blitz"
        if (estimate < 1500) return "rapid"
        return "classical"
    }

    function speedName(minutes, increment) {
        var key = speedKey(minutes, increment)
        return key ? chessDisplay.speedLabel(key) : ""
    }

    function clockDescription(minutes, increment) {
        var speed = speedName(minutes, increment)
        return minutesText(minutes) + "+" + increment + (speed ? " " + speed : "")
    }

    function daysDescription(days) {
        return (days === 1 ? "1 day" : days + " days") + " per move"
    }

    // What the chosen time control sends: the clock, or days per move with
    // the clock left out, as the API asks for correspondence.
    function timeControlFields() {
        return correspondenceActive ? {days: clockDays} : clockFields(clockMinutes, clockIncrement)
    }

    function timeControlDescription() {
        return correspondenceActive ? daysDescription(clockDays) : clockDescription(clockMinutes, clockIncrement)
    }

    function colorDescription(color) {
        return color === "white" ? "White" : color === "black" ? "Black" : "Random color"
    }

    function timeControlError(limits) {
        if (correspondenceActive)
            return daySteps.indexOf(clockDays) === -1 ? "Choose 1, 2, 3, 5, 7, 10 or 14 days per move." : ""
        var minutes = clockMinutes
        var increment = clockIncrement
        if (isNaN(minutes)) {
            return /^\s*\d*[.,]\d+\s*$/.test(minutesStepper.text)
                ? "Minutes must be whole, or ¼, ½, ¾ or 1.5." : "Minutes must be a whole number."
        }
        if (minutes < 0 || minutes > 180) return "Minutes must be between 0 and 180."
        if (isNaN(increment)) return "Increment must be a whole number."
        if (increment < 0 || increment > limits.maximumIncrement)
            return "Increment must be between 0 and " + limits.maximumIncrement + "."
        if (minutes === 0 && increment === 0) return "Choose some starting time or an increment."
        if (estimatedClockSeconds(minutes, increment) < limits.minimumEstimateSeconds) return limits.speedError
        return ""
    }

    // The action is docked and always in view, so a form mistake turns to
    // what needs fixing: the clock, the opponent or the level.
    function validateTimeControl(limits) {
        var message = timeControlError(limits)
        // The typed values when Custom is open, the days stepper for
        // correspondence, otherwise the tiles.
        if (message) showSetupError(message, timeGrid.correspondenceActive ? correspondenceEditor
                                    : timeGrid.customActive ? customClockEditor : timeGrid, true)
        else formError = ""
        return message.length === 0
    }

    function dismissKeyboard() {
        minutesField.focus = false
        incrementField.focus = false
        usernameField.focus = false
        seekScreen.forceActiveFocus()
        Qt.inputMethod.hide()
    }

    function selectMode(next) {
        if (mode === next) return
        dismissKeyboard()
        setupRetryItem = null
        // A rejection belongs to the action that caused it.
        formError = ""
        startFen = ""
        mode = next
        // A new form starts at its top on canvases where it still pages.
        seekPager.moveTo(0)
    }

    function choosePreset(minutes, increment) {
        dismissKeyboard()
        correspondence = false
        customClock = false
        minutesStepper.text = String(minutes)
        incrementStepper.text = String(increment)
    }

    function chooseCustomClock() {
        correspondence = false
        customClock = true
    }

    function chooseCorrespondence() {
        dismissKeyboard()
        correspondence = true
    }

    // Whether a game of this kind can be sent now: each waits only for the
    // limits on its own route.
    function canSubmitKind(kind) {
        return kind === "seek" ? canSubmitSeek
            : kind === "computer" ? canSubmitComputer
            : kind === "open" ? canSubmitOpen
            : kind === "challenge" ? canSubmitChallenge
            : canSubmit
    }

    function submitSeek() {
        if (!canSubmitSeek) return
        // A submitted action shows its own form, so a rejection lands next to its retry.
        mode = "seek"
        if (!validateTimeControl(seekClockLimits)) return
        if (postStillSending(findOpponentButton)) return
        if (correspondenceActive) {
            postCorrespondenceSeek()
            return
        }
        var minutes = clockMinutes
        var increment = clockIncrement
        var range = seekRatingRange
        seekPreferences = {
            rated: rated,
            color: selectedColor,
            // Eligible seeks start at Rapid. The form's maximum stays below Correspondence.
            speed: estimatedClockSeconds(minutes, increment) < seekClockLimits.classicalMinimumEstimateSeconds
                ? "rapid" : "classical"
        }
        dismissKeyboard()
        SeekMemory.rememberClosedSeek(null)
        matchRequestId = nextRequestId()
        seekMatchBeforeAckId = ""
        seekEnded = false
        matchSummary = clockDescription(minutes, increment) + " · " +
            (seekPreferences.rated ? "Rated" : "Casual") + variantSummary() + " · " +
            colorDescription(seekPreferences.color) + (range ? " · " + ratingRangeDescription(range) : "")
        waitingLabel = "Connecting to matchmaking…"
        formError = ""
        pendingAction = "seek"
        backendSender(withRatingRange(Object.assign({
            type: "CreateSeek",
            request_id: matchRequestId
        }, clockFields(minutes, increment), {
            rated: seekPreferences.rated,
            color: seekPreferences.color
        }, variantFields()), range))
    }

    // No range leaves the field out, as the API advises.
    function withRatingRange(message, range) {
        if (range) message.rating_range = {min: range.min, max: range.max}
        return message
    }

    // Sent once; CorrespondenceSeekPosted takes it to Home. No color: the
    // API offers it to real-time seeks only, and Lichess picks. Leaving
    // meanwhile does not cancel it (cancelWaiting): main.qml records a late
    // answer in SeekMemory instead.
    function postCorrespondenceSeek() {
        var range = seekRatingRange
        dismissKeyboard()
        matchRequestId = nextRequestId()
        seekMatchBeforeAckId = ""
        seekEnded = false
        postingSeekDays = clockDays
        formError = ""
        pendingAction = "seek"
        SeekMemory.rememberPostingSeek(matchRequestId, postingSeekDays)
        backendSender(withRatingRange(Object.assign({type: "CreateSeek", request_id: matchRequestId,
                                                     days: postingSeekDays, rated: rated}, variantFields()), range))
    }

    function clearWaiting() {
        matchSettlement.stop()
        postingSeekDays = 0
        waiting = false
        waitingChallengeGameId = ""
        directGameStartIds = []
        directGameStarts = []
        challengeTerms = null
        challengeConnectionError = ""
        matchRequestId = 0
        seekMatchBeforeAckId = ""
        seekPreferences = null
    }

    // A correspondence seek sent before New game last closed may still be on
    // its way, and Lichess takes no other game meanwhile: say so here
    // rather than send a request bound to fail. Its answer reaches Home.
    readonly property string postHoldMessage: "Your correspondence seek is still being posted. Try again in a moment."
    function postStillSending(retry) {
        if (!SeekMemory.hasPostingSeek()) return false
        showSetupError(postHoldMessage, retry, true)
        return true
    }

    // The post that held a submit back has its answer (main.qml took it and
    // records it for Home), so the hold's message no longer holds.
    function releasePostHold() {
        if (formError === postHoldMessage && !SeekMemory.hasPostingSeek()) formError = ""
    }

    // A post with no answer stops holding once its lifetime runs out; the
    // message goes with it rather than waiting for the next tap.
    Timer {
        id: postHoldCheck
        objectName: "postHoldCheck"
        readonly property bool holding: seekScreen.formError === seekScreen.postHoldMessage
        onHoldingChanged: if (holding) rearm(); else stop()
        function rearm() {
            interval = Math.max(1, SeekMemory.postingHoldRemainingMs()) + 50
            restart()
        }
        onTriggered: {
            seekScreen.releasePostHold()
            if (holding) rearm()
        }
    }

    // A real-time seek that closes may have been paired already: main.qml
    // opens a matching start that follows (SeekMemory.closedSeek). Only a
    // seek has terms to match; another request leaves the window alone.
    function rememberClosedSeek() {
        if (seekPreferences) SeekMemory.rememberClosedSeek(seekPreferences)
    }

    function stopWaiting() {
        var requestId = matchRequestId
        var posting = postingSeekDays > 0
        if (requestId > 0 && !posting) rememberClosedSeek()
        pendingAction = ""
        clearWaiting()
        if (requestId > 0 && !posting) backendSender({type: "CancelMatch", request_id: requestId})
    }

    // Cancel or Back. Lichess may pair a real-time seek before the cancel
    // lands, as on Lichess's site the game then opens: one announced before
    // the seek's acknowledgement opens now (it is already known, so the
    // closed seek's window would not take it); a later one, through
    // main.qml. Returns whether a game opened.
    function cancelWaiting() {
        var matched = postingSeekDays === 0 ? seekMatchBeforeAckId : ""
        if (matched) {
            openMatchedGame(matched)
            return true
        }
        // The account stream already announced the challenge's game: the
        // friend accepted before the challenge stream said so. A cancel
        // would abort that game (lila's cancel), or, once the backend has
        // read the accept, leave it unopened while saying it was withdrawn.
        // So it opens, and the request ends with the accept on its own.
        var accepted = waitingChallengeGameId.length > 0 &&
            directGameStartIds.indexOf(waitingChallengeGameId) !== -1 ? waitingChallengeGameId : ""
        if (accepted) {
            pendingAction = ""
            clearWaiting()
            openGame(accepted)
            return true
        }
        stopWaiting()
        return false
    }

    function openMatchedGame(gameId) {
        stopWaiting()
        SeekMemory.rememberClosedSeek(null)
        openGame(gameId)
    }

    function finishChallenge(gameId, error) {
        clearWaiting()
        if (error) showSetupError(error, playerChallengeSection, true)
        else openGame(gameId)
    }

    function matchesSeekPreferences(game) {
        return SeekMemory.seekMatches(seekScreen.seekPreferences, game)
    }

    function inSetupPager(item) {
        for (var parentItem = item; parentItem; parentItem = parentItem.parent) {
            if (parentItem === seekColumn) return true
        }
        return false
    }

    // Docked actions never page. A form item counts only when the page shows
    // all of it: the pager's visiblePageHeight leaves out the page bar and a
    // block cut by the page's bottom edge, which pageHeight still includes.
    function setupRetryInView(retry) {
        if (!retry || !retry.visible) return false
        if (!inSetupPager(retry)) return true
        return seekPager.shows(retry.mapToItem(seekColumn, 0, 0).y, retry.height)
    }

    function showSetupError(message, retry, returnToSetup) {
        // Measure before the error shrinks the page. Returning to page one
        // can hide the retry, and reserved error space would shrink every page.
        setupRetryItem = returnToSetup || setupRetryInView(retry) ? retry : null
        formError = message
        if (setupRetryItem) Qt.callLater(seekScreen.revealSetupRetry)
    }

    // Positioners lay out before the next frame. Settle the retry's own
    // groups, innermost first, so its position is current.
    function settleLayout(item) {
        for (var parentItem = item; parentItem; parentItem = parentItem.parent) {
            if (typeof parentItem.forceLayout === "function") parentItem.forceLayout()
            if (parentItem === seekColumn) return
        }
    }

    function revealSetupRetry() {
        if (seekScreen.discarded) return
        var retry = setupRetryItem
        setupRetryItem = null
        if (!retry || !seekScreen.showingSetup || !seekScreen.canSubmitKind(seekScreen.mode) || !seekScreen.formError ||
                !retry.visible) return
        settleLayout(retry)
        if (setupRetryInView(retry)) return
        var top = retry.mapToItem(seekColumn, 0, 0).y
        seekPager.showPageContaining(top, retry.height)
        seekPager.reveal(top, retry.height)
    }

    function revealOpenChallenge() {
        if (seekScreen.discarded || !openChallengeShare.visible) return
        seekColumn.forceLayout()
        seekPager.showPageContaining(openChallengeShare.y, openChallengeShare.height)
    }

    function submitChallenge() {
        if (!showingSetup || !canSubmitChallenge) return
        mode = "challenge"
        if (!validateTimeControl(challengeClockLimits)) return
        var username = usernameField.text.trim()
        if (username.length === 0) {
            showSetupError("Enter the Lichess username you want to challenge.", playerChallengeSection, true)
            return
        }
        if (!/^[A-Za-z0-9_-]{2,30}$/.test(username)) {
            showSetupError("Enter a Lichess username with 2–30 letters, digits, underscores, or hyphens.",
                           playerChallengeSection, true)
            return
        }
        if (chess960RatedWithoutClock) {
            showSetupError(chess960RatedMessage, preferencesRow, true)
            return
        }
        if (postStillSending(playerChallengeSection)) return
        dismissKeyboard()
        matchRequestId = nextRequestId()
        matchSummary = username + " · " + timeControlDescription() + " · " +
            (rated ? "Rated" : "Casual") + variantSummary() + " · " + colorDescription(selectedColor) +
            (startFenApplies && !chess960 ? " · From Position" : "")
        waitingLabel = "Sending challenge…"
        formError = ""
        waitingChallengeByCorrespondence = correspondenceActive
        challengeTerms = correspondenceActive ? null
            : {opponent: username, rated: rated, color: selectedColor, speed: speedKey(clockMinutes, clockIncrement)}
        SeekMemory.rememberLostChallenge(null)
        pendingAction = "challenge"
        backendSender(Object.assign({
            type: "CreateChallenge",
            request_id: matchRequestId,
            username: username
        }, timeControlFields(), {
            rated: rated,
            color: selectedColor
        }, startPositionFields(), variantFields()))
    }

    function startPositionFields() {
        return startFenApplies ? {fen: startFen} : {}
    }

    // Standard is Lichess's default and goes unnamed.
    function variantFields() {
        return chess960 ? {variant: "chess960"} : {}
    }

    // Named after the mode, as Lichess's game header does.
    function variantSummary() {
        return chess960 ? " · Chess960" : ""
    }

    readonly property string chess960RatedMessage: "Lichess rates a Chess960 challenge only with a clock."
    // lila refuses a real-time seek whose side goes against the account's
    // colour balance (BoardApiHookStream.mustPlayAsColor, three games more
    // as one side) with "You must also play some games as black": said
    // here with the way on.
    function colorBalanceSide(message) {
        var match = /^You must also play some games as (white|black)\.?$/i.exec(message || "")
        return match ? match[1].toLowerCase() : ""
    }

    // The colour refusal goes once its side or Random is chosen, or once the
    // seek is by days, where Lichess picks the side.
    function dropAnsweredColorRefusal() {
        var refused = formError === colorBalanceText("white") ? "black"
            : formError === colorBalanceText("black") ? "white" : ""
        if (refused && (correspondenceActive || selectedColor !== refused)) formError = ""
    }
    function colorBalanceText(side) {
        var name = side === "white" ? "White" : "Black"
        return "Lichess asks you to play some games as " + name + " too. Choose " + name + " or Random."
    }

    // Rematch and New opponent on a result card: the form takes the
    // finished game's terms and its own action sends them, so the status,
    // a decline and a retry all show what was asked. Values the form could
    // not hold leave the setup as it was, with nothing sent.
    // Fills the form with Rematch's or New opponent's terms, then sends them.
    // During a game-creation cooldown it only fills the form: the terms stay
    // on screen and the docked button sends them once Lichess allows it,
    // instead of the queued game being dropped for the last visit's setup.
    function startQueuedGame() {
        if (seekScreen.discarded) return
        var request = queuedGame
        queuedGame = null
        if (!request || !showingSetup) return
        var kind = request.kind
        var days = daySteps.indexOf(request.days) !== -1 ? request.days : 0
        // Whole minutes come as minutes, a 15, 30, 45 or 90 s start as
        // limit_seconds (the backend's RematchTerms).
        var minutes = typeof request.limit_seconds !== "number" ? (isClockValue(request.minutes) ? request.minutes : NaN)
            : secondsStarts.some(function(start) { return start.seconds === request.limit_seconds })
            ? request.limit_seconds / 60 : NaN
        if (!days && !(!isNaN(minutes) && isClockValue(request.increment))) return
        if (kind === "challenge" ? typeof request.username !== "string" || request.username.length === 0
                : kind === "computer" ? !(request.level >= 1 && request.level <= 8)
                : kind !== "seek") return
        selectMode(kind)
        customClock = false
        correspondence = days > 0
        if (days > 0) {
            daysStepper.text = String(days)
        } else {
            minutesStepper.text = minutesText(minutes)
            incrementStepper.text = String(request.increment)
        }
        // The variant first: changing it drops the start set below.
        variant = request.variant === "chess960" ? "chess960" : "standard"
        if (kind === "computer") computerLevel = request.level
        // Lichess plays a position casual only, but for a Chess960 start:
        // rated would drop it. (The board sends "" for no position.)
        else rated = request.rated === true && (!request.fen || variant === "chess960")
        if (kind === "challenge") usernameField.text = request.username
        // A new pairing takes either side, as Lichess's pools do; a rematch
        // takes the side not played.
        selectedColor = kind !== "seek" && (request.color === "white" || request.color === "black")
            ? request.color : "random"
        startFen = kind !== "seek" && typeof request.fen === "string" ? request.fen : ""
        if (!backendSender || !nextRequestId || !canSubmitKind(kind)) return
        // New opponent keeps the remembered Opponents range, as Lichess
        // mobile re-seeks with the stored setup; the summary names it.
        if (kind === "seek") submitSeek()
        else if (kind === "challenge") submitChallenge()
        else submitComputerGame()
        if (matchRequestId > 0) queuedSendGuard.restart()
    }

    // A replay opens New game and sends at once, and Cancel then sits
    // where the tap that sent it landed: a slow screen's second tap would
    // cancel the request. Cancel takes taps a moment later, like the
    // result card's buttons (BoardScreen's TapGuard).
    Timer {
        id: queuedSendGuard
        objectName: "queuedSendGuard"
        interval: theme.liveDecisionArmDelay
    }

    function submitOpenChallenge() {
        if (!showingSetup || !canSubmitOpen || openChallengeUrls !== null) return
        mode = "open"
        if (!validateTimeControl(challengeClockLimits)) return
        if (postStillSending(openChallengeButton)) return
        dismissKeyboard()
        matchRequestId = nextRequestId()
        matchSummary = clockDescription(clockMinutes, clockIncrement) + " · " + (rated ? "Rated" : "Casual") +
            variantSummary()
        pendingAction = "open"
        backendSender(Object.assign({
            type: "CreateOpenChallenge",
            request_id: matchRequestId
        }, clockFields(clockMinutes, clockIncrement), {
            rated: rated
        }, variantFields()))
    }

    function submitComputerGame() {
        if (!showingSetup || !canSubmitComputer) return
        mode = "computer"
        if (!validateTimeControl(challengeClockLimits)) return
        var level = computerLevel
        if (!(level >= 1 && level <= 8) || level !== Math.floor(level)) {
            showSetupError("Computer level must be a whole number from 1 to 8.", computerLevelSection, true)
            return
        }
        if (postStillSending(computerGameButton)) return
        dismissKeyboard()
        matchRequestId = nextRequestId()
        pendingAction = "computer"
        backendSender(Object.assign({
            type: "ChallengeAi",
            request_id: matchRequestId,
            level: level
        }, timeControlFields(), {
            color: selectedColor
        }, startPositionFields(), variantFields()))
    }

    // Small uppercase group headings. Card chrome around every group nested
    // tiles inside boxes and cost a page; spacing and these labels group instead.
    component GroupLabel: Text {
        id: groupLabel
        property bool darkMode: false
        // Not `style`: Text has one (outline or raised text).
        readonly property Theme labelTheme: Theme { darkMode: groupLabel.darkMode }
        width: parent ? parent.width : implicitWidth
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: labelTheme.fontFamily
        font.pixelSize: labelTheme.fontSmall
        font.bold: true
        font.capitalization: Font.AllUppercase
        font.letterSpacing: 1.5
        color: labelTheme.textMuted
    }

    // Top bar (main.qml): title and Back, which also ends a pending search.
    readonly property string navigationTitle: "New game"
    readonly property string navigationBackLabel: "Home"

    function navigateBack() {
        seekScreen.dismissKeyboard()
        if (!seekScreen.cancelWaiting()) seekScreen.navigateTo("HomeScreen.qml")
    }

    // Keep one error outside the pager. Inline feedback can be clipped, while a dialog blocks correction.
    // It sits directly above the docked action it refers to, or under the
    // page when a status or a link replaces the action; neither ever pages.
    // Turned, the action sits under the right column and the error beside
    // it, under the time tiles, so an error costs the form no height: the
    // fullest landscape setups fill the page without one.
    readonly property bool actionUnderRightColumn: sideBySide && showingSetup
    readonly property bool errorBesideAction: actionUnderRightColumn && actionDock.visible
    // The error's top beside the action: centred on it, or ending with it
    // when taller. From the action and the error's own height only, so the
    // pager's height, which ends above it, never reads the error's y, whose
    // other placement follows the pager's height.
    readonly property real errorBesideTop: actionDock.y + Math.max(0, (actionDock.height - setupError.height) / 2) -
        Math.max(0, setupError.height - actionDock.height)
    Text {
        id: setupError
        objectName: "seekErrorText"
        x: theme.pageSideMargin
        width: seekScreen.errorBesideAction ? formLeftPane.width : parent.width - theme.pageSideMargin * 2
        y: seekScreen.errorBesideAction ? seekScreen.errorBesideTop
            : actionDock.visible ? actionDock.y - theme.spacingSmall - height
            : seekPager.y + seekPager.height + theme.spacingSmall
        visible: seekScreen.setupNotice.length > 0
        text: seekScreen.setupNotice
        textFormat: Text.PlainText
        font.family: theme.fontFamily
        font.pixelSize: theme.fontLabel
        font.bold: true
        wrapMode: Text.Wrap
        maximumLineCount: 3
        elide: Text.ElideRight
        color: theme.errorText
    }

    // The game-starting action has one place in every mode: the bottom of
    // the setup area. Inline after each form it moved with the form's height
    // and the custom clock editor, and a paged form could leave it a page
    // away from the choices it sends. Status actions (Cancel, Edit game
    // setup) stay with their status, so a second tap on Find an opponent
    // never lands on Cancel.
    Column {
        id: actionDock
        objectName: "seekActionDock"
        anchors.right: parent.right
        anchors.rightMargin: theme.pageSideMargin
        width: seekScreen.actionUnderRightColumn ? formRightPane.width : parent.width - theme.pageSideMargin * 2
        y: seekScreen.setupAreaBottom - height
        visible: seekScreen.primaryAction.length > 0

        AppButton {
            id: findOpponentButton
            width: parent.width
            objectName: "findOpponentButton"
            text: seekScreen.postingSeekDays > 0 ? "Posting seek…"
                : seekScreen.seekEnded ? "Search again" : "Find an opponent"
            highlighted: true
            visible: seekScreen.primaryAction === "seek"
            enabled: seekScreen.canSubmitSeek
            onClicked: seekScreen.submitSeek()
        }

        AppButton {
            id: challengePlayerButton
            objectName: "challengePlayerButton"
            width: parent.width
            text: seekScreen.pendingAction === "challenge"
                ? "Sending challenge…"
                : "Send challenge"
            highlighted: true
            visible: seekScreen.primaryAction === "challenge"
            enabled: seekScreen.canSubmitChallenge
            onClicked: seekScreen.submitChallenge()
        }

        AppButton {
            id: openChallengeButton
            objectName: "openChallengeButton"
            width: parent.width
            text: seekScreen.pendingAction === "open"
                ? "Creating link…"
                : "Create link and QR code"
            highlighted: true
            visible: seekScreen.primaryAction === "open"
            enabled: seekScreen.canSubmitOpen
            onClicked: seekScreen.submitOpenChallenge()
        }

        AppButton {
            id: computerGameButton
            objectName: "computerGameButton"
            width: parent.width
            text: seekScreen.pendingAction === "computer"
                ? "Starting game…"
                : "Start casual computer game"
            highlighted: true
            visible: seekScreen.primaryAction === "computer"
            enabled: seekScreen.canSubmitComputer
            onClicked: seekScreen.submitComputerGame()
        }
    }

    EinkPagedFlickable {
        id: seekPager
        objectName: "seekFlickable"
        // Top-anchored so every mode starts at the same place. Each mode is
        // sized to fit one page on the Paper Pro Move, and the pager hugs
        // that content; feedback and the docked action stay below it.
        // Paging remains for the keyboard's Done button and smaller canvases.
        readonly property real availableHeight: seekScreen.errorBesideAction
            ? (setupError.visible ? Math.min(actionDock.y, seekScreen.errorBesideTop) : actionDock.y) - y - theme.spacingSmall
            : (actionDock.visible ? actionDock.y : seekScreen.setupAreaBottom) - y - theme.spacingSmall -
              (setupError.visible ? setupError.height + theme.spacingSmall : 0)
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: theme.pageSideMargin
        anchors.rightMargin: theme.pageSideMargin
        anchors.topMargin: theme.pageTopMargin
        height: Math.max(0, Math.min(availableHeight, seekColumn.height))
        contentHeight: seekColumn.height
        onPageNavigationRequested: {
            seekScreen.setupRetryItem = null
            seekScreen.dismissKeyboard()
        }
        // Break only between groups, so a page never ends inside the
        // time-control tiles or halfway through an action.
        // Every page starts on a group, the last one included: a bottom-aligned
        // last page would open on slivers of the controls above, still tappable.
        pageStops: seekScreen.showingSetup ? seekPager.rowPageStops(seekColumn.children, true) : [0]

    Column {
        id: seekColumn
        width: parent.width
        spacing: theme.spacingSmall

        SeekModePicker {
            id: modePicker
            objectName: "seekModePicker"
            width: parent.width
            darkMode: seekScreen.darkMode
            visible: seekScreen.showingSetup
            options: seekScreen.modeOptions
            columns: seekScreen.sideBySide ? 4 : 2
            value: seekScreen.mode
            onSelected: (value) => seekScreen.selectMode(value)
        }

        // Landscape's two columns (placeFormSections); empty, and so left
        // out, in portrait.
        Row {
            id: formColumns
            objectName: "seekFormColumns"
            width: parent.width
            spacing: theme.spacingMedium
            visible: seekScreen.sideBySide

            // The right column keeps about the portrait form's width on the
            // Move, so its rows read as they do there; the time tiles take
            // the rest, four across where portrait has five.
            Column {
                id: formLeftPane
                objectName: "seekFormLeft"
                width: parent.width - parent.spacing - formRightPane.width
                spacing: theme.spacingSmall
            }

            // Rows here sit as close as the time tiles beside them, so the
            // fullest challenge or computer setup still fits one page.
            Column {
                id: formRightPane
                objectName: "seekFormRight"
                width: Math.round((parent.width - parent.spacing) * 0.55)
                spacing: theme.spacingXs
            }
        }

        Column {
            id: playerChallengeSection
            objectName: "playerChallengeSection"
            width: parent.width
            spacing: theme.spacingXs
            visible: seekScreen.showingSetup && seekScreen.mode === "challenge"

            GroupLabel { darkMode: seekScreen.darkMode; text: "Opponent" }

            Row {
                width: parent.width
                spacing: theme.spacingXs

                AppTextField {
                    id: usernameField
                    objectName: "usernameField"
                    width: parent.width - (usernameDone.visible ? usernameDone.width + parent.spacing : 0)
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontLarge
                    placeholderText: "Lichess username"
                    inputMethodHints: Qt.ImhNoAutoUppercase | Qt.ImhNoPredictiveText | Qt.ImhPreferLowercase
                    onTextChanged: {
                        seekScreen.formError = ""
                        seekScreen.rememberChoices()
                    }
                }

                KeyboardDismissButton {
                    id: usernameDone
                    objectName: "usernameKeyboardDoneButton"
                    editing: usernameField.activeFocus
                    onDismissRequested: seekScreen.dismissKeyboard()
                }
            }
        }

        Column {
            id: computerLevelSection
            objectName: "computerSection"
            width: parent.width
            spacing: theme.spacingXs
            visible: seekScreen.showingSetup && seekScreen.mode === "computer"

            GroupLabel { darkMode: seekScreen.darkMode; text: "Strength" }

            // Lichess's own level picker: eight one-tap choices instead of a
            // typed number and a keyboard.
            SegmentedControl {
                objectName: "computerLevelControl"
                width: parent.width
                darkMode: seekScreen.darkMode
                options: [1, 2, 3, 4, 5, 6, 7, 8].map(function(level) {
                    return {id: String(level), label: String(level)}
                })
                value: String(seekScreen.computerLevel)
                onSelected: (value) => seekScreen.computerLevel = Number(value)
            }
        }

        Column {
            id: timeControlSection
            objectName: "timeControlSection"
            width: parent.width
            spacing: theme.spacingXs
            visible: seekScreen.showingSetup && !seekScreen.showingShare

            GroupLabel { darkMode: seekScreen.darkMode; text: "Time control" }

            TimeControlGrid {
                id: timeGrid
                objectName: "timeControlGrid"
                width: parent.width
                darkMode: seekScreen.darkMode
                presets: seekScreen.mode === "seek" ? seekScreen.seekPresets : seekScreen.playerPresets
                // Quick pairing's six tiles run four across in portrait too,
                // Days filling the second row, so its fullest setup keeps
                // one page with an error under it. Five across leave the
                // other modes no room on the row, and Days takes its own.
                columns: seekScreen.sideBySide || seekScreen.mode === "seek" ? 4 : 5
                daysInline: true
                minutes: seekScreen.clockMinutes
                increment: seekScreen.clockIncrement
                customSelected: seekScreen.customClock
                correspondenceAvailable: seekScreen.correspondenceAvailable
                correspondenceSelected: seekScreen.correspondence
                speedLabel: seekScreen.speedName
                onPresetChosen: (minutes, increment) => seekScreen.choosePreset(minutes, increment)
                onCustomChosen: seekScreen.chooseCustomClock()
                onCorrespondenceChosen: seekScreen.chooseCorrespondence()
            }

            Row {
                id: customClockEditor
                objectName: "customClockEditor"
                width: parent.width
                spacing: theme.spacingSmall
                visible: timeGrid.customActive

                ClockStepper {
                    id: minutesStepper
                    width: (parent.width - parent.spacing) / 2
                    darkMode: seekScreen.darkMode
                    label: "Minutes per side"
                    fieldName: "minutesField"
                    steps: seekScreen.minuteSteps
                    parseValue: seekScreen.clockMinutesFromText
                    formatValue: seekScreen.minutesText
                    maximum: 180
                    text: "10"
                    onTextChanged: seekScreen.formError = ""
                    onUserEdited: seekScreen.customClock = true
                }

                ClockStepper {
                    id: incrementStepper
                    width: (parent.width - parent.spacing) / 2
                    darkMode: seekScreen.darkMode
                    label: "Seconds per move"
                    fieldName: "incrementField"
                    steps: seekScreen.incrementSteps
                    maximum: seekScreen.mode === "seek" ? seekScreen.seekClockLimits.maximumIncrement
                        : seekScreen.challengeClockLimits.maximumIncrement
                    text: "0"
                    onTextChanged: seekScreen.formError = ""
                    onUserEdited: seekScreen.customClock = true
                }
            }

            // Correspondence replaces both clock steppers with one: days per
            // move, stepped through the API's choices without a keyboard.
            Row {
                id: correspondenceEditor
                objectName: "correspondenceEditor"
                width: parent.width
                spacing: theme.spacingSmall
                visible: timeGrid.correspondenceActive

                ClockStepper {
                    id: daysStepper
                    width: (parent.width - parent.spacing) / 2
                    darkMode: seekScreen.darkMode
                    label: "Days per move"
                    fieldName: "daysField"
                    steps: seekScreen.daySteps
                    maximum: 14
                    typingAllowed: false
                    text: "3"
                    onTextChanged: seekScreen.formError = ""
                }
            }

            KeyboardDismissButton {
                id: timeKeyboardDoneButton
                objectName: "timeKeyboardDoneButton"
                width: parent.width
                editing: minutesField.activeFocus || incrementField.activeFocus
                onDismissRequested: seekScreen.dismissKeyboard()
            }

            // Lichess's own pools start at Bullet; say why this grid does not.
            // Days per move have no such floor.
            Text {
                objectName: "seekSpeedNote"
                width: parent.width
                visible: seekScreen.mode === "seek" && !seekScreen.correspondenceActive
                text: "Matchmaking from the tablet is Rapid or slower."
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.textMuted
            }

            // The line keeps its place while the chosen speed has no rating,
            // once any rating is known: picking another tile, or Casual,
            // never moves the controls below it.
            Item {
                objectName: "seekSpeedRatingSlot"
                width: parent.width
                height: speedRatingLine.implicitHeight
                visible: seekScreen.speedRatingApplies

                Text {
                    id: speedRatingLine
                    objectName: "seekSpeedRating"
                    width: parent.width
                    visible: text.length > 0
                    text: seekScreen.speedRatingText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    font.family: theme.fontFamily
                    font.pixelSize: theme.fontSmall
                    color: theme.textMuted
                }
            }
        }

        // Quick pairing's opponents, under the rating line they are centred
        // on. The label and the choice share the columns of Casual/Rated and
        // the color below. Without an established rating a note holds the
        // control's place, as "Lichess picks your color" does, so nothing
        // below moves when another tile is chosen.
        Row {
            id: ratingRangeRow
            objectName: "seekRatingRange"
            width: parent.width
            spacing: theme.spacingSmall
            visible: seekScreen.showingSetup && seekScreen.mode === "seek"

            Text {
                objectName: "seekRatingRangeLabel"
                width: (parent.width - parent.spacing) * 2 / 5
                height: theme.touchTarget
                verticalAlignment: Text.AlignVCenter
                text: "Opponents"
                textFormat: Text.PlainText
                elide: Text.ElideRight
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: theme.text
            }

            SegmentedControl {
                objectName: "ratingRangeControl"
                visible: seekScreen.ratingRangeAvailable
                width: (parent.width - parent.spacing) * 3 / 5
                darkMode: seekScreen.darkMode
                options: seekScreen.ratingRangeDeltas.map(function(delta) {
                    return {id: String(delta), label: delta > 0 ? "±" + delta : seekScreen.openRangeLabel}
                })
                value: String(seekScreen.ratingRangeDelta)
                onSelected: (value) => seekScreen.ratingRangeDelta = Number(value)
            }

            Text {
                objectName: "seekRatingRangeNote"
                visible: !seekScreen.ratingRangeAvailable
                width: (parent.width - parent.spacing) * 3 / 5
                height: theme.touchTarget
                verticalAlignment: Text.AlignVCenter
                text: seekScreen.ratingRangeNote
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.textMuted
            }
        }

        // Every kind of game can be Chess960 (lila's forms all take it). A
        // Rematch's start note takes its place: that game is From Position
        // or keeps its Chess960 start, which the note names.
        SegmentedControl {
            id: variantControl
            objectName: "variantControl"
            width: parent.width
            visible: seekScreen.showingSetup && !seekScreen.showingShare && !seekScreen.startFenApplies
            darkMode: seekScreen.darkMode
            options: [
                {id: "standard", label: "Standard"},
                {id: "chess960", label: "Chess960"}
            ]
            value: seekScreen.variant
            onSelected: (value) => seekScreen.variant = value
        }

        // Rated applies to player games and color to games where you pick a
        // side, so each control appears only where Lichess uses it.
        Row {
            id: preferencesRow
            objectName: "gamePreferences"
            readonly property bool showRated: seekScreen.mode !== "computer"
            // The seek API takes a color for real-time seeks only. A note
            // holds the control's place, so the missing choice is explained.
            readonly property bool colorByLichess: seekScreen.mode === "seek" && seekScreen.correspondenceActive
            readonly property bool showColor: seekScreen.mode !== "open" && !colorByLichess
            width: parent.width
            spacing: theme.spacingSmall
            visible: seekScreen.showingSetup && !seekScreen.showingShare

            SegmentedControl {
                id: gameTypeControl
                objectName: "gameTypeControl"
                visible: preferencesRow.showRated
                width: preferencesRow.showColor || preferencesRow.colorByLichess
                    ? (parent.width - parent.spacing) * 2 / 5 : parent.width
                darkMode: seekScreen.darkMode
                options: [
                    {id: "casual", label: "Casual"},
                    {id: "rated", label: "Rated"}
                ]
                value: seekScreen.rated ? "rated" : "casual"
                onSelected: (value) => seekScreen.rated = value === "rated"
            }

            SegmentedControl {
                objectName: "colorControl"
                visible: preferencesRow.showColor
                width: preferencesRow.showRated ? (parent.width - parent.spacing) * 3 / 5 : parent.width
                darkMode: seekScreen.darkMode
                options: [
                    {id: "white", label: "White"},
                    {id: "black", label: "Black"},
                    {id: "random", label: "Random"}
                ]
                value: seekScreen.selectedColor
                onSelected: (value) => seekScreen.selectedColor = value
            }

            Text {
                objectName: "seekColorNote"
                visible: preferencesRow.colorByLichess
                width: (parent.width - parent.spacing) * 3 / 5
                height: gameTypeControl.height
                verticalAlignment: Text.AlignVCenter
                text: "Lichess picks your color."
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontSmall
                color: theme.textMuted
            }
        }

        // lila matches a real-time seek that chose a side only with one that
        // chose the other (TriColor.compatibleWith) or with a player who
        // picks it from its lobby list (Biter.canJoin ignores the side), and
        // keeps it out of the quick pools (Hook.seemsCompatibleWithPools).
        Text {
            id: seekChosenColorNote
            objectName: "seekChosenColorNote"
            width: parent.width
            visible: seekScreen.showingSetup && seekScreen.mode === "seek" && !seekScreen.correspondenceActive
                && seekScreen.selectedColor !== "random"
            text: "Lichess matches a chosen side only with the opposite choice or from its lobby, so the wait is often longer."
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        // A Rematch's position stays with the form after a decline, so a
        // retry says it starts there too.
        Text {
            id: seekStartPositionNote
            objectName: "seekStartPositionNote"
            width: parent.width
            visible: seekScreen.showingSetup && seekScreen.startFenApplies
            // A Chess960 Rematch keeps its game's start (lila's rematch).
            text: seekScreen.chess960 ? "Same Chess960 start as the last game."
                                      : "Starts from the last game's position."
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            font.family: theme.fontFamily
            font.pixelSize: theme.fontSmall
            color: theme.textMuted
        }

        // Waiting, connecting, and ended searches replace the form with what
        // was asked for. A bare status line left the rest of the page empty
        // and gave no sign of which clock or opponent was pending.
        SectionCard {
            id: statusPanel
            objectName: "matchStatusPanel"
            width: parent.width
            darkMode: seekScreen.darkMode
            visible: !seekScreen.showingSetup
            title: seekScreen.trackingDirectChallenge ? "Challenge" : "Quick pairing"

            Text {
                objectName: "matchStatusText"
                width: parent.width
                text: seekScreen.seekEnded ? "Search ended" : seekScreen.waitingLabel
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontTitle
                font.bold: true
                color: theme.text
            }

            Text {
                objectName: "matchSummary"
                width: parent.width
                visible: text.length > 0
                text: seekScreen.matchSummary
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontBody
                color: theme.text
            }

            Text {
                objectName: "seekWaitingHint"
                width: parent.width
                visible: seekScreen.canCancelMatch && !seekScreen.trackingDirectChallenge
                text: "The game opens here as soon as Lichess finds an opponent."
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: theme.textMuted
            }

            Text {
                objectName: "stopWaitingHint"
                width: parent.width
                visible: seekScreen.canCancelMatch && seekScreen.trackingDirectChallenge
                // A correspondence challenge stays open, and Home lists what
                // the account sent, unless Lichess refuses the token's
                // challenge reads: then only lichess.org shows it. After a
                // lost connection it may already have been taken; if not,
                // the backend withdraws a real-time one once Lichess can be
                // reached, which needs no read.
                text: seekScreen.leavingWithdrawsChallenge
                    ? "Cancelling withdraws the challenge on Lichess."
                    : seekScreen.challengeConnectionError && !seekScreen.waitingChallengeByCorrespondence
                    ? "The challenge is withdrawn as soon as Lichess can be reached, unless your opponent accepted first."
                    : (seekScreen.challengeConnectionError ? "If you stop waiting, your opponent may still accept. The challenge stays"
                                                           : "If you stop waiting, the challenge stays")
                      + (seekScreen.challengeListUnreadable ? " open on lichess.org, where you can withdraw it."
                                                            : " on Home, where you can withdraw it.")
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: theme.textMuted
            }

            Text {
                objectName: "seekEndedNotice"
                width: parent.width
                visible: seekScreen.seekEnded
                text: "Lichess closed the search. If it found a match, the game is on Home."
                textFormat: Text.PlainText
                wrapMode: Text.WordWrap
                font.family: theme.fontFamily
                font.pixelSize: theme.fontLabel
                color: theme.textMuted
            }
        }

        AppButton {
            width: parent.width
            objectName: "editSeekSetupButton"
            text: "Edit game setup"
            visible: seekScreen.seekEnded
            enabled: seekScreen.pendingAction.length === 0
            onClicked: seekScreen.seekEnded = false
        }

        OpenChallengeShare {
            id: openChallengeShare
            objectName: "openChallengeShare"
            width: parent.width
            visible: seekScreen.showingSetup && seekScreen.showingShare
            links: seekScreen.openChallengeUrls
            summary: seekScreen.openChallengeSummary
            darkMode: seekScreen.darkMode
        }

        AppButton {
            objectName: "cancelMatchButton"
            width: parent.width
            // Leaving a challenge Lichess keeps open only stops waiting; the
            // friend may still accept it.
            text: !seekScreen.trackingDirectChallenge ? "Cancel"
                : seekScreen.leavingWithdrawsChallenge ? "Cancel challenge" : "Stop waiting"
            visible: seekScreen.canCancelMatch
            onClicked: if (!queuedSendGuard.running) seekScreen.cancelWaiting()
        }
        }
    }

    function handleMessage(msg) {
        if (msg.type === "SeekCreated") {
            if (seekScreen.pendingAction !== "seek" || msg.request_id !== seekScreen.matchRequestId) return
            seekScreen.pendingAction = ""
            seekScreen.formError = ""
            seekScreen.seekEnded = false
            seekScreen.waiting = true
            seekScreen.waitingLabel = "Waiting for an opponent…"
            if (seekScreen.seekMatchBeforeAckId) seekScreen.openMatchedGame(seekScreen.seekMatchBeforeAckId)
        } else if (msg.type === "SeekFailed") {
            if (seekScreen.pendingAction !== "seek" || msg.request_id !== seekScreen.matchRequestId) {
                seekScreen.releasePostHold()
                return
            }
            // main.qml has usually taken it already; a post is answered once.
            SeekMemory.takePostingSeek(msg.request_id)
            // A real-time seek whose answer was lost may still have reached
            // Lichess and been paired before lila saw the hang-up: a matching
            // start that follows opens through main.qml, as after a seek that
            // closed. A refusal naming a wait was not sent. A start announced
            // before the failure is not taken for the seek's.
            if (seekScreen.postingSeekDays === 0 && !(msg.retry_after_ms > 0)) seekScreen.rememberClosedSeek()
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            seekScreen.seekEnded = false
            var balanceSide = seekScreen.colorBalanceSide(msg.message)
            seekScreen.showSetupError(msg.retry_after_ms > 0 ? ""
                                      : balanceSide ? seekScreen.colorBalanceText(balanceSide)
                                      : SeekMemory.seekRefusalText(msg.message) || "Lichess could not find an opponent.",
                                      findOpponentButton, true)
        } else if (msg.type === "CorrespondenceSeekPosted") {
            if (seekScreen.postingSeekDays === 0 || msg.request_id !== seekScreen.matchRequestId) {
                seekScreen.releasePostHold()
                return
            }
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            // Home says the seek is out there until someone joins. main.qml
            // may have recorded it already; recording it twice keeps one.
            SeekMemory.recordPostedSeek(msg.request_id, msg.seek_id, msg.days)
            seekScreen.navigateTo("HomeScreen.qml")
        } else if (msg.type === "SeekEnded") {
            if (!seekScreen.waiting || msg.request_id !== seekScreen.matchRequestId) return
            seekScreen.waitingLabel = "Checking for a match…"
            matchSettlement.start()
        } else if (msg.type === "ChallengeCreated") {
            if (seekScreen.pendingAction !== "challenge" || msg.request_id !== seekScreen.matchRequestId) return
            seekScreen.pendingAction = ""
            seekScreen.formError = ""
            seekScreen.waiting = true
            seekScreen.waitingChallengeGameId = msg.game_id
            seekScreen.waitingLabel = "Challenge sent, waiting for a reply…"
        } else if (msg.type === "ChallengeCreateFailed") {
            if (seekScreen.pendingAction !== "challenge" || msg.request_id !== seekScreen.matchRequestId) return
            // A real-time challenge whose answer was lost may still have
            // reached Lichess, which keeps it about 20 s after the request's
            // stream stops: the friend's accept then starts a game waiting on
            // the first move. One already announced opens now; a later one,
            // through main.qml. A refusal naming a wait was not sent.
            var lost = msg.retry_after_ms > 0 ? null : seekScreen.challengeTerms
            var accepted = lost ? seekScreen.directGameStarts.filter(function(start) {
                return start.board_supported !== false && SeekMemory.lostChallengeMatches(lost, start)
            }) : []
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            if (accepted.length > 0) {
                seekScreen.openGame(accepted[0].game_id)
                return
            }
            if (lost) SeekMemory.rememberLostChallenge(lost)
            seekScreen.showSetupError(msg.retry_after_ms > 0 ? ""
                                      : SeekMemory.challengeRefusalText(msg.message) || "Lichess could not create the challenge.",
                                      playerChallengeSection, true)
        } else if (msg.type === "ChallengeResolved") {
            if (!seekScreen.waiting || msg.game_id !== seekScreen.waitingChallengeGameId ||
                    msg.request_id !== seekScreen.matchRequestId) return
            if (msg.connection_lost === true && msg.error) {
                if (seekScreen.directGameStartIds.indexOf(msg.game_id) !== -1) {
                    seekScreen.finishChallenge(msg.game_id)
                } else {
                    seekScreen.challengeConnectionError = msg.error
                    seekScreen.waitingLabel = "Checking if the game started…"
                    matchSettlement.start()
                }
            } else {
                seekScreen.finishChallenge(msg.game_id, msg.error)
            }
        } else if (msg.type === "ComputerGameCreated") {
            if (seekScreen.pendingAction !== "computer" || msg.request_id !== seekScreen.matchRequestId) return
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            seekScreen.openGame(msg.game_id)
        } else if (msg.type === "OpenChallengeCreated") {
            if (seekScreen.pendingAction !== "open" || msg.request_id !== seekScreen.matchRequestId) return
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            seekScreen.formError = ""
            seekScreen.openChallengeSummary = seekScreen.matchSummary
            seekScreen.openChallengeUrls = msg
            // The link belongs to its own tab; bring it back if the user
            // looked at another mode while it was being created.
            seekScreen.mode = "open"
            Qt.callLater(seekScreen.revealOpenChallenge)
        } else if (msg.type === "MatchCreationFailed") {
            if (!seekScreen.creatingMatch || msg.request_id !== seekScreen.matchRequestId) return
            var failed = seekScreen.pendingAction
            var retry = failed === "computer" ? computerGameButton : openChallengeButton
            seekScreen.pendingAction = ""
            seekScreen.clearWaiting()
            // Like a created link, the refusal belongs to its own tab: shown
            // under another, it would read as that tab's failure.
            var moved = seekScreen.mode !== failed
            seekScreen.mode = failed
            seekScreen.showSetupError(msg.retry_after_ms > 0 ? "" : msg.message || "Lichess could not create that game.",
                                      retry, moved)
        } else if (msg.type === "GameStarted") {
            // The friend who opens the link may join while another game is
            // sought or awaited. The game they joined is the one to play, so
            // it opens and whatever was still pending is called off.
            var busy = seekScreen.pendingAction.length > 0 || seekScreen.waiting
            if (busy && msg.board_supported !== false && seekScreen.openChallengeUrls &&
                    msg.game_id === seekScreen.openChallengeUrls.game_id) {
                seekScreen.openMatchedGame(msg.game_id)
                return
            }
            if (seekScreen.trackingDirectChallenge) {
                if (msg.board_supported === false || !msg.game_id) return
                if (seekScreen.waitingChallengeGameId && msg.game_id !== seekScreen.waitingChallengeGameId) return
                if (seekScreen.challengeConnectionError) {
                    seekScreen.finishChallenge(msg.game_id)
                } else if (seekScreen.directGameStartIds.indexOf(msg.game_id) === -1) {
                    seekScreen.directGameStartIds.push(msg.game_id)
                    seekScreen.directGameStarts.push(msg)
                }
                return
            }
            var matchingLink = seekScreen.pendingAction.length === 0 && !seekScreen.waiting &&
                seekScreen.openChallengeUrls && msg.game_id === seekScreen.openChallengeUrls.game_id
            if (matchingLink) {
                if (msg.board_supported === false)
                    seekScreen.showSetupError("This game cannot be played on the tablet.", openChallengeShare)
                else
                    seekScreen.openGame(msg.game_id)
                return
            }
            if (msg.board_supported === false || !msg.from_realtime_lobby || !seekScreen.matchesSeekPreferences(msg)) return
            if (seekScreen.waiting && seekScreen.waitingChallengeGameId.length === 0)
                seekScreen.openMatchedGame(msg.game_id)
            else if (seekScreen.pendingAction === "seek" && !seekScreen.seekMatchBeforeAckId)
                seekScreen.seekMatchBeforeAckId = msg.game_id
        } else if (msg.type === "ErrorMsg") {
            if (seekScreen.matchRequestId > 0) return
            seekScreen.formError = msg.message || "Lichess could not create that game."
        }
    }
}

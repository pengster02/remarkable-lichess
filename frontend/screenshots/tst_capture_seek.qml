import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory

// New-game screen states for scripts/ui-screenshots.sh. Drives the real
// main.qml through the stub AppLoad endpoint like tst_capture.qml, and
// writes seek-*.png at the Paper Pro Move's 954x1696 canvas.
TestCase {
    id: testCase
    name: "CaptureSeek"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property var seek
    property string outDir: "ui-screenshots"

    function boot(dark) {
        // Each capture is a fresh app session, so New game opens on its defaults.
        SeekMemory.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
        app.navigateTo("SeekScreen.qml")
        seek = screen.item
        verify(seek)
        // Let the first layout settle so paging and positions are real.
        verify(waitForRendering(seek))
    }

    function shot(name) {
        wait(60)
        var image = grabImage(app)
        image.save(outDir + "/" + name + ".png")
    }

    function lastRequest() {
        return endpoint.sentMessages[endpoint.sentMessages.length - 1]
    }

    // Older layouts had no mode picker; page to the section instead so the
    // same file can capture before/after comparisons.
    function showMode(mode) {
        if (seek.selectMode) {
            seek.selectMode(mode)
            return
        }
        var pager = findChild(seek, "seekFlickable")
        pager.pageDown()
    }

    // A plausible QR-shaped matrix: three finder squares, timing lines and
    // deterministic noise. Screenshots only need the shape, not a real code.
    function sampleQr(seed) {
        var size = 33
        var cells = []
        var state = seed
        for (var y = 0; y < size; ++y) {
            cells.push([])
            for (var x = 0; x < size; ++x) {
                state = (state * 1103515245 + 12345) % 2147483648
                cells[y].push(state % 7 < 3 ? 1 : 0)
            }
        }
        function finder(ox, oy) {
            for (var dy = -1; dy <= 7; ++dy) {
                for (var dx = -1; dx <= 7; ++dx) {
                    var px = ox + dx, py = oy + dy
                    if (px < 0 || py < 0 || px >= size || py >= size) continue
                    var ring = Math.max(Math.abs(dx - 3), Math.abs(dy - 3))
                    cells[py][px] = ring === 2 || ring === 4 ? 0 : 1
                }
            }
        }
        finder(0, 0)
        finder(size - 7, 0)
        finder(0, size - 7)
        for (var i = 8; i < size - 8; ++i) {
            cells[6][i] = i % 2 === 0 ? 1 : 0
            cells[i][6] = i % 2 === 0 ? 1 : 0
        }
        return {size: size, rows: cells.map(function(row) { return row.join("") })}
    }

    function createLink() {
        showMode("open")
        seek.submitOpenChallenge()
        var request = lastRequest()
        var url = "https://lichess.org/ovdODEHx"
        endpoint.reply({type: "OpenChallengeCreated", request_id: request.request_id,
                        game_id: "ovdODEHx", url: url,
                        url_white: url + "?color=white", url_black: url + "?color=black",
                        qr_codes: {join: sampleQr(7), white: sampleQr(11), black: sampleQr(13)}})
    }

    function test_01_default() {
        boot(false)
        shot("seek-01-default")
    }

    function test_02_default_dark() {
        boot(true)
        shot("seek-02-default-dark")
    }

    function test_03_preset() {
        boot(false)
        seek.rated = true
        var tile = findChild(seek, "timeControl_15+10")
        if (tile) tile.clicked()
        else {
            findChild(seek, "minutesField").text = "15"
            findChild(seek, "incrementField").text = "10"
        }
        shot("seek-03-preset-rated")
    }

    function test_04_custom() {
        boot(false)
        var custom = findChild(seek, "timeControlCustom")
        if (custom) custom.clicked()
        findChild(seek, "minutesField").text = "12"
        findChild(seek, "incrementField").text = "8"
        shot("seek-04-custom")
    }

    function test_05_custom_dark() {
        boot(true)
        showMode("challenge")
        var custom = findChild(seek, "timeControlCustom")
        if (custom) custom.clicked()
        findChild(seek, "minutesField").text = "4"
        findChild(seek, "incrementField").text = "2"
        shot("seek-05-custom-challenge-dark")
    }

    function test_06_challenge() {
        boot(false)
        showMode("challenge")
        findChild(seek, "usernameField").text = "MagnusFan"
        var tile = findChild(seek, "timeControl_3+2")
        if (tile) tile.clicked()
        shot("seek-06-challenge")
    }

    function test_07_challenge_dark() {
        boot(true)
        showMode("challenge")
        shot("seek-07-challenge-dark")
    }

    function test_08_link() {
        boot(false)
        showMode("open")
        shot("seek-08-link")
    }

    function test_09_link_qr() {
        boot(false)
        createLink()
        shot("seek-09-link-qr")
    }

    function test_10_link_qr_dark() {
        boot(true)
        createLink()
        shot("seek-10-link-qr-dark")
    }

    function test_11_computer() {
        boot(false)
        showMode("computer")
        shot("seek-11-computer")
    }

    function test_12_computer_dark() {
        boot(true)
        showMode("computer")
        shot("seek-12-computer-dark")
    }

    function test_13_connecting() {
        boot(false)
        seek.submitSeek()
        shot("seek-13-connecting")
    }

    function test_14_seeking() {
        boot(false)
        seek.rated = true
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        shot("seek-14-seeking")
    }

    function test_15_seeking_dark() {
        boot(true)
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        shot("seek-15-seeking-dark")
    }

    function test_16_challenge_waiting() {
        boot(false)
        showMode("challenge")
        findChild(seek, "usernameField").text = "MagnusFan"
        seek.selectedColor = "white"
        seek.submitChallenge()
        endpoint.reply({type: "ChallengeCreated", game_id: "outgoing", request_id: seek.matchRequestId})
        shot("seek-16-challenge-waiting")
    }

    function test_17_seek_ended() {
        boot(false)
        seek.submitSeek()
        seek.handleMessage({type: "SeekCreated", request_id: seek.matchRequestId})
        seek.clearWaiting()
        seek.seekEnded = true
        shot("seek-17-seek-ended")
    }

    function test_18_failure() {
        boot(false)
        seek.submitSeek()
        endpoint.reply({type: "SeekFailed", request_id: seek.matchRequestId,
                        message: "Lichess could not create the seek. You already have a game in progress."})
        shot("seek-18-failure")
    }

    function test_19_cooldown_dark() {
        boot(true)
        endpoint.reply({type: "MatchCreationCooldown", retry_after_ms: 59800})
        shot("seek-19-cooldown-dark")
    }

    function test_20_validation() {
        boot(false)
        showMode("computer")
        var custom = findChild(seek, "timeControlCustom")
        if (custom) custom.clicked()
        findChild(seek, "minutesField").text = "1"
        findChild(seek, "incrementField").text = "0"
        seek.submitComputerGame()
        shot("seek-20-validation")
    }

    function test_21_creating_computer() {
        boot(false)
        showMode("computer")
        seek.submitComputerGame()
        shot("seek-21-creating-computer")
    }

    function test_22_typing_username() {
        boot(false)
        showMode("challenge")
        var field = findChild(seek, "usernameField")
        field.forceActiveFocus()
        field.text = "Magn"
        shot("seek-22-typing-username")
    }

    function test_23_typing_custom_dark() {
        boot(true)
        showMode("computer")
        var custom = findChild(seek, "timeControlCustom")
        if (custom) custom.clicked()
        var field = findChild(seek, "minutesField")
        field.forceActiveFocus()
        field.text = "25"
        shot("seek-23-typing-custom-dark")
    }

    // Leaving and reopening New game keeps the last setup.
    function test_24_reopened() {
        boot(false)
        showMode("computer")
        findChild(seek, "timeControl_5+3").clicked()
        seek.computerLevel = 6
        seek.selectedColor = "black"
        app.navigateTo("HomeScreen.qml")
        app.navigateTo("SeekScreen.qml")
        seek = screen.item
        verify(waitForRendering(seek))
        shot("seek-24-reopened")
    }

    // The account's rating for the chosen speed, from Home's ratings read.
    function sampleRatings(request) {
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [
            {speed: "blitz", rating: 1405}, {speed: "rapid", rating: 1520},
            {speed: "classical", rating: 1650, provisional: true}]})
    }

    function homeRatingsRequest() {
        var requests = endpoint.sentMessages.filter(function(message) {
            return message.type === "RequestHome" && !message.games_only
        })
        return requests[requests.length - 1].request_id
    }

    function test_25_rating() {
        boot(false)
        sampleRatings(homeRatingsRequest())
        seek.rated = true
        shot("seek-25-rating")
    }

    function test_26_rating_provisional_dark() {
        boot(true)
        sampleRatings(homeRatingsRequest())
        showMode("challenge")
        findChild(seek, "usernameField").text = "MagnusFan"
        findChild(seek, "timeControl_30+0").clicked()
        shot("seek-26-rating-provisional-dark")
    }

    // Days per move: Quick pairing leaves the color to Lichess, a challenge
    // keeps it, and a posted seek is noted on Home.
    function correspondenceRatings(request) {
        endpoint.reply({type: "HomeRatings", request_id: request, ratings: [
            {speed: "rapid", rating: 1520}, {speed: "correspondence", rating: 1712}]})
    }

    function chooseDays(steps) {
        var tile = findChild(seek, "timeControlDays")
        if (!tile) return
        tile.clicked()
        var more = findChild(seek, steps < 0 ? "daysFieldDecrease" : "daysFieldIncrease")
        for (var i = 0; i < Math.abs(steps); ++i) more.clicked()
    }

    function test_27_correspondence() {
        boot(false)
        correspondenceRatings(homeRatingsRequest())
        seek.rated = true
        chooseDays(0)
        shot("seek-27-correspondence")
    }

    function test_28_challenge_days() {
        boot(false)
        correspondenceRatings(homeRatingsRequest())
        showMode("challenge")
        findChild(seek, "usernameField").text = "MagnusFan"
        seek.selectedColor = "black"
        chooseDays(2)
        shot("seek-28-challenge-days")
    }

    function test_29_correspondence_dark() {
        boot(true)
        showMode("computer")
        chooseDays(-2)
        shot("seek-29-correspondence-dark")
    }

    function test_30_seek_posted_home() {
        boot(false)
        chooseDays(1)
        seek.submitSeek()
        endpoint.reply({type: "CorrespondenceSeekPosted", request_id: lastRequest().request_id,
                        seek_id: "Abc12345", days: 5})
        var home = screen.item
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        endpoint.reply({type: "HomeState", request_id: home.homeRequestId, wifi_connected: true,
                        ongoing_games: [
                            {game_id: "g3", opponent_name: "corr_player", opponent_rating: 1890, is_my_turn: true,
                             correspondence_seconds_left: 86400 * 2 + 3600, speed: "correspondence", color: "white",
                             fen: "8/5pk1/6p1/3R4/8/6P1/5PK1/3r4", last_move: "d8d1"}
                        ]})
        endpoint.reply({type: "HomeRatings", request_id: home.homeRequestId,
                        ratings: [{speed: "rapid", rating: 1520}, {speed: "correspondence", rating: 1712}]})
        verify(waitForRendering(home))
        shot("seek-30-seek-posted-home")
    }

    // Opponents: Quick pairing's rating range around your rating at the
    // chosen speed, and its note when that rating is provisional.
    function chooseRange(delta) {
        var control = findChild(seek, "ratingRangeControl")
        if (!control) return
        verify(waitForRendering(seek))
        mouseClick(control, control.width * ([0, 200, 400].indexOf(delta) + 0.5) / 3, control.height / 2)
    }

    function test_31_rating_range() {
        boot(false)
        sampleRatings(homeRatingsRequest())
        seek.rated = true
        chooseRange(200)
        shot("seek-31-rating-range")
    }

    function test_32_rating_range_provisional() {
        boot(false)
        sampleRatings(homeRatingsRequest())
        chooseRange(200)
        findChild(seek, "timeControl_30+0").clicked()
        shot("seek-32-rating-range-provisional")
    }

    function test_33_rating_range_provisional_dark() {
        boot(true)
        sampleRatings(homeRatingsRequest())
        findChild(seek, "timeControl_30+0").clicked()
        shot("seek-33-rating-range-provisional-dark")
    }

    function test_34_rating_range_correspondence_dark() {
        boot(true)
        correspondenceRatings(homeRatingsRequest())
        chooseDays(0)
        chooseRange(400)
        shot("seek-34-rating-range-correspondence-dark")
    }

    function test_35_rating_range_seeking() {
        boot(false)
        sampleRatings(homeRatingsRequest())
        seek.rated = true
        chooseRange(200)
        seek.submitSeek()
        endpoint.reply({type: "SeekCreated", request_id: seek.matchRequestId})
        shot("seek-35-rating-range-seeking")
    }

    // The challenge's connection dropped: New game checks whether the game
    // started, and the hint says the challenge is withdrawn.
    function test_36_challenge_connection_lost() {
        boot(false)
        showMode("challenge")
        findChild(seek, "usernameField").text = "MagnusFan"
        seek.submitChallenge()
        endpoint.reply({type: "ChallengeCreated", game_id: "outgoing", request_id: seek.matchRequestId})
        endpoint.reply({type: "ChallengeResolved", game_id: "outgoing", request_id: seek.matchRequestId,
                        error: "Lost the challenge connection. The challenge is withdrawn as soon as Lichess "
                               + "can be reached; if your friend accepted first, the game appears on Home.",
                        connection_lost: true})
        compare(seek.waitingLabel, "Checking if the game started…")
        verify(findChild(seek, "stopWaitingHint").visible)
        shot("seek-36-challenge-connection-lost")
        // No game after the check: the backend's message stays on the form.
        var settlement = findChild(seek, "matchSettlement")
        settlement.stop()
        settlement.triggered()
        verify(seek.showingSetup)
        compare(seek.formError.indexOf("Lost the challenge connection."), 0)
        shot("seek-37-challenge-connection-lost-settled")
    }
}

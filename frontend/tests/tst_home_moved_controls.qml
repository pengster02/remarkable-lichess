import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SteadyClock.js" as SteadyClock
import "../ui/SeekMemory.js" as SeekMemory

// One of Home's own controls that a change of the list moves, as cards
// arriving above it push it down, leaves its place to whatever card comes
// to stand there: a finger already on its way to the control lands on that
// card. On the landscape canvas, two sent challenges listed above New
// game's notices put the second one's Withdraw where the failed seek's
// Dismiss was (round 222). Taps here are touch taps, as a finger's on the
// tablet are.
TestCase {
    id: testCase
    name: "HomeMovedControls"
    when: windowShown
    visible: true
    width: 2160
    height: 1620
    property var responses: []
    property int requestSequence: 0

    Theme { id: theme }

    HomeScreen {
        id: home
        width: 2160
        height: 1620
        backendSender: function() {}
        nextRequestId: function() { return ++testCase.requestSequence }
        navigateTo: function() {}
        openGame: function() {}
        respondToChallenge: function(action, challengeId) { testCase.responses.push(action + " " + challengeId) }
    }

    function invitation(id, name) {
        return {id: id, challenger: name, time_control: "clock", limit_seconds: 300,
                increment_seconds: 3, board_supported: true}
    }
    function sent(id, name) {
        return {id: id, opponent: name, time_control: "clock", limit_seconds: 300,
                increment_seconds: 3, board_supported: true}
    }
    function challenges(incoming, outgoing) {
        home.handleMessage({type: "PendingChallenges", challenges: incoming, outgoing: outgoing || []})
    }
    function card(sectionName, id) {
        var section = findChild(home, sectionName)
        for (var i = 0; i < section.children.length; ++i)
            if (section.children[i].cardId === id) return section.children[i]
        return null
    }
    function centre(item) { return item.mapToItem(home, item.width / 2, item.height / 2) }
    function fingerTap(at) {
        var touch = touchEvent(home)
        touch.press(0, home, at.x, at.y).commit()
        touch.release(0, home, at.x, at.y).commit()
        wait(20)
    }
    function settle() {
        waitForRendering(home, 1000)
        wait(20)
    }
    function guardEnds(item) { tryVerify(function() { return !item.moveGuarded }, 3000, "the guard ends") }
    function failedSeekNotice() { return findChild(home, "failedSeekNotice") }
    function postedSeeksNotice() { return findChild(home, "postedSeeksNotice") }

    function init() {
        SteadyClock.reset()
        responses = []
        home.loadedOnce = true
        home.online = true
        home.connectivityKnown = true
        home.loadError = ""
        home.challengesError = ""
        home.challengeRetryPending = false
        home.pendingInvitation = null
        home.ongoingGames = []
        challenges([], [])
        settle()
    }

    function cleanup() {
        SeekMemory.forgetPostedSeeks()
        postedSeeksNotice().refresh()
        failedSeekNotice().failure = null
        challenges([], [])
    }

    // A correspondence seek waiting and one Lichess refused, then two sent
    // challenges listed: the notices move down, and the second challenge's
    // Withdraw comes to where the failed seek's Dismiss stood.
    function test_aSentChallengeWhereAPushedDownDismissStoodIsNotWithdrawn() {
        SeekMemory.rememberPostedSeek({id: "seek0001", days: 3})
        postedSeeksNotice().refresh()
        failedSeekNotice().failure = {days: 3, message: "Lichess refused the seek."}
        settle()
        wait(theme.liveDecisionArmDelay + 100)
        var aimed = centre(findChild(failedSeekNotice(), "failedSeekNoticeAction"))
        challenges([], [sent("sss00000", "Sam"), sent("sss00001", "Sid")])
        settle()
        verify(failedSeekNotice().visible)
        var row = card("homeSentChallengesSection", "sss00001")
        var withdraw = findChild(row, "homeWithdrawChallenge")
        verify(withdraw.contains(withdraw.mapFromItem(home, aimed.x, aimed.y)), "Withdraw stands where Dismiss did")
        verify(row.moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
        guardEnds(row)
        fingerTap(aimed)
        compare(responses, ["withdraw sss00001"])
    }

    // On this canvas the first invitation on an empty Home reaches into
    // where Refresh all stood: a finger on Refresh all's upper edge lands
    // on Accept, which takes no tap at once.
    function test_aFirstInvitationOverRefreshAllTakesNoTapAtOnce() {
        var refresh = findChild(home, "homeRefreshButton")
        var aimed = refresh.mapToItem(home, refresh.width / 4, 8)
        challenges([invitation("ann00001", "Ann")])
        settle()
        var row = card("homeChallengesSection", "ann00001")
        var accept = findChild(row, "homeAcceptChallenge")
        verify(accept.contains(accept.mapFromItem(home, aimed.x, aimed.y)), "Accept reaches where Refresh all stood")
        verify(row.moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
        guardEnds(row)
        fingerTap(aimed)
        compare(responses, ["accept ann00001"])
    }
}

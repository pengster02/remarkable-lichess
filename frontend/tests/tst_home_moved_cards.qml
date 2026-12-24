import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SteadyClock.js" as SteadyClock

// A card on Home that the list moved under a finger takes no tap for a
// moment. The e-ink panel shows a move only after its refresh, so a finger
// already on its way to one card's Accept or Decline, or to a game, would
// otherwise land on whatever now stands there: an invitation that arrived
// above, the next one after its challenger cancelled, another game after a
// reorder. Taps here are touch taps, as a finger's on the tablet are; a
// mouse's are not held back (the tablet has none).
TestCase {
    id: testCase
    name: "HomeMovedCards"
    when: windowShown
    visible: true
    width: 1404
    height: 1872
    property var responses: []
    property var opened: []
    property int requestSequence: 0

    Theme { id: theme }

    HomeScreen {
        id: home
        width: 1404
        height: 1872
        backendSender: function() {}
        nextRequestId: function() { return ++testCase.requestSequence }
        navigateTo: function() {}
        openGame: function(gameId) { testCase.opened.push(gameId) }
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
    function game(id, name) { return {game_id: id, opponent_name: name, is_my_turn: true} }
    function challenges(incoming, outgoing) {
        home.handleMessage({type: "PendingChallenges", challenges: incoming, outgoing: outgoing || []})
    }
    function card(sectionName, id) {
        var section = findChild(home, sectionName)
        for (var i = 0; i < section.children.length; ++i)
            if (section.children[i].cardId === id) return section.children[i]
        return null
    }
    function invitationCard(id) { return card("homeChallengesSection", id) }
    function gameCard(id) { return card("homeGamesSection", id) }
    function centre(item) { return item.mapToItem(home, item.width / 2, item.height / 2) }
    function fingerTap(at) {
        var touch = touchEvent(home)
        touch.press(0, home, at.x, at.y).commit()
        touch.release(0, home, at.x, at.y).commit()
        wait(20)
    }
    // The layout after a list change runs in the next frame, and Home's
    // look at what it moved runs right after, before any later press.
    function settle() {
        verify(waitForRendering(home))
        wait(20)
    }
    function guardEnds(item) { tryVerify(function() { return !item.moveGuarded }, 3000, "the guard ends") }

    function init() {
        SteadyClock.reset()
        responses = []
        opened = []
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

    // The challenger cancels the top invitation as the finger comes down
    // on its Decline: the next one, moved up into its place, is not
    // declined. Once the moment has passed, a tap there answers it.
    function test_aCancelledInvitationLeavesTheNextOneUnanswered() {
        challenges([invitation("ann00001", "Ann"), invitation("bob00002", "Bob")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeDeclineChallenge"))
        challenges([invitation("bob00002", "Bob")])
        settle()
        verify(invitationCard("bob00002").moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
        guardEnds(invitationCard("bob00002"))
        fingerTap(aimed)
        compare(responses, ["decline bob00002"])
    }

    // An invitation arriving above takes the place of the one the finger
    // was aimed at: neither the new one nor the moved one is accepted.
    function test_anInvitationArrivingAboveTakesNoTap() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeAcceptChallenge"))
        challenges([invitation("cat00003", "Cat"), invitation("ann00001", "Ann")])
        settle()
        verify(invitationCard("cat00003").moveGuarded)
        verify(invitationCard("ann00001").moveGuarded)
        fingerTap(aimed)
        fingerTap(centre(findChild(invitationCard("ann00001"), "homeAcceptChallenge")))
        compare(responses, [])
        guardEnds(invitationCard("cat00003"))
        fingerTap(aimed)
        compare(responses, ["accept cat00003"])
    }

    // A reordered game list opens nothing under the finger for a moment.
    function test_aReorderedGameListOpensNothingUnderTheFinger() {
        home.ongoingGames = [game("first001", "First Owl"), game("second02", "Second Owl")]
        settle()
        var aimed = centre(findChild(gameCard("first001"), "homeResumeButton"))
        home.ongoingGames = [game("second02", "Second Owl"), game("first001", "First Owl")]
        settle()
        verify(gameCard("second02").moveGuarded)
        fingerTap(aimed)
        compare(opened, [])
        guardEnds(gameCard("second02"))
        fingerTap(aimed)
        compare(opened, ["second02"])
    }

    // An invitation arriving above the sent challenges moves Withdraw.
    function test_aSentChallengeMovedUnderTheFingerIsNotWithdrawn() {
        challenges([], [sent("out00001", "Dee")])
        settle()
        var sentCard = card("homeSentChallengesSection", "out00001")
        var aimed = centre(findChild(sentCard, "homeWithdrawChallenge"))
        challenges([invitation("cat00003", "Cat")], [sent("out00001", "Dee")])
        settle()
        verify(sentCard.moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
    }

    // A notice appearing above the list moves every card under it.
    function test_aNoticeAboveTheListMovesTheCards() {
        home.ongoingGames = [game("first001", "First Owl")]
        settle()
        var aimed = centre(findChild(gameCard("first001"), "homeResumeButton"))
        home.challengeRetryPending = true
        settle()
        verify(findChild(home, "challengeListStatusCard").visible)
        verify(gameCard("first001").moveGuarded)
        fingerTap(aimed)
        compare(opened, [])
    }

    // What did not move answers at once: a first fill, a card added below
    // the others, and every card after page turns.
    function test_aCardThatDidNotMoveAnswersAtOnce() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        verify(!invitationCard("ann00001").moveGuarded)
        challenges([invitation("ann00001", "Ann"), invitation("dee00004", "Dee")])
        settle()
        verify(!invitationCard("ann00001").moveGuarded)
        verify(!invitationCard("dee00004").moveGuarded)
        fingerTap(centre(findChild(invitationCard("dee00004"), "homeAcceptChallenge")))
        compare(responses, ["accept dee00004"])

        challenges([])
        var games = []
        for (var i = 0; i < 30; ++i) games.push(game("page" + (1000 + i), "Owl " + i))
        home.ongoingGames = games
        settle()
        var section = findChild(home, "homeGamesSection")
        for (var c = 0; c < section.children.length; ++c)
            if (section.children[c].moveGuarded === true) guardEnds(section.children[c])
        var pager = findChild(home, "homePager")
        verify(pager.pageCount > 2)
        pager.pageDown()
        settle()
        pager.pageDown()
        settle()
        for (var r = 0; r < section.children.length; ++r)
            verify(section.children[r].moveGuarded !== true, "card " + r + " guarded after page turns")
        home.ongoingGames = []
    }

    // A mouse click is not held back: the tablet has no mouse, and a
    // desktop's screen shows the move at once.
    function test_aMouseClickIsNotHeldBack() {
        challenges([invitation("ann00001", "Ann"), invitation("bob00002", "Bob")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeDeclineChallenge"))
        challenges([invitation("bob00002", "Bob")])
        settle()
        verify(invitationCard("bob00002").moveGuarded)
        mouseClick(home, aimed.x, aimed.y)
        compare(responses, ["decline bob00002"])
    }

    // A card new to the list on the place a card has just left moved
    // nothing else, but stands where the finger was aimed (round 215).
    function test_anInvitationReplacedInPlaceTakesNoTap() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeAcceptChallenge"))
        challenges([invitation("cat00003", "Cat")])
        settle()
        var cat = invitationCard("cat00003")
        verify(cat.moveGuarded)
        fingerTap(aimed)
        compare(responses, [], "a finger aimed at Ann's Accept accepted Cat's challenge")
        guardEnds(cat)
        fingerTap(centre(findChild(cat, "homeAcceptChallenge")))
        compare(responses, ["accept cat00003"])
    }

    // A game ends as another starts: the new one takes its place.
    function test_aGameReplacedInPlaceOpensNothing() {
        challenges([invitation("bob00002", "Bob")])
        home.ongoingGames = [game("first001", "First Owl"), game("second02", "Second Owl")]
        settle()
        var aimed = centre(findChild(gameCard("first001"), "homeResumeButton"))
        home.ongoingGames = [game("third003", "Third Owl"), game("second02", "Second Owl")]
        settle()
        verify(gameCard("third003").moveGuarded)
        verify(!gameCard("second02").moveGuarded, "Second Owl's game did not move")
        fingerTap(aimed)
        compare(opened, [], "a finger aimed at First Owl's game opened Third Owl's")
    }

    // Ann's invitation goes as a sent challenge to Dee comes: Dee's card
    // stands where Ann's stood.
    function test_aSentChallengeOnAnInvitationsPlaceIsNotWithdrawn() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeDeclineChallenge"))
        challenges([], [sent("out00001", "Dee")])
        settle()
        verify(card("homeSentChallengesSection", "out00001").moveGuarded)
        fingerTap(aimed)
        compare(responses, [], "a finger aimed at Ann's Decline withdrew Dee's challenge")
    }

    // Home's look at what a layout moved is queued after it, and Qt can
    // hand on a press made while the move is drawn before that look runs
    // (its own event loop, without glib). The press makes Home look first.
    // Here a finger comes down on Ann's Decline in the frame that draws Bob's
    // card moving up into her place, before the queued look.
    function test_aPressInTheFrameThatMovesTheCardIsVoid() {
        challenges([invitation("ann00001", "Ann"), invitation("bob00002", "Bob")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeDeclineChallenge"))
        var win = home.Window.window
        var touch = touchEvent(home)
        var state = {pressed: false}
        var onFrame = function() {
            if (state.pressed) return
            var at = centre(findChild(invitationCard("bob00002"), "homeDeclineChallenge"))
            if (Math.abs(at.y - aimed.y) > 1) return
            state.pressed = true
            touch.press(0, home, aimed.x, aimed.y).commit()
        }
        win.afterAnimating.connect(onFrame)
        challenges([invitation("bob00002", "Bob")])
        tryVerify(function() { return state.pressed }, 2000, "pressed in the frame of the move")
        win.afterAnimating.disconnect(onFrame)
        touch.release(0, home, aimed.x, aimed.y).commit()
        wait(20)
        compare(responses, [], "the press in the frame of the move declined Bob's challenge")
    }

    // The same press on a game row in the frame of a reorder.
    function test_aPressInTheFrameThatReordersGamesIsVoid() {
        home.ongoingGames = [game("first001", "First Owl"), game("second02", "Second Owl")]
        settle()
        var aimed = centre(findChild(gameCard("first001"), "homeResumeButton"))
        var win = home.Window.window
        var touch = touchEvent(home)
        var state = {pressed: false}
        var onFrame = function() {
            if (state.pressed) return
            if (Math.abs(centre(gameCard("second02")).y - aimed.y) > 1) return
            state.pressed = true
            touch.press(0, home, aimed.x, aimed.y).commit()
        }
        win.afterAnimating.connect(onFrame)
        home.ongoingGames = [game("second02", "Second Owl"), game("first001", "First Owl")]
        tryVerify(function() { return state.pressed }, 2000, "pressed in the frame of the reorder")
        win.afterAnimating.disconnect(onFrame)
        touch.release(0, home, aimed.x, aimed.y).commit()
        wait(20)
        compare(opened, [], "the press in the frame of the reorder opened Second Owl's game")
    }

    // The challenge list failed and its card offers Retry. The read Home
    // makes next hides Retry while it runs, then its answer takes the card
    // away and lists a sent challenge, whose Withdraw now stands where Retry
    // did: a finger aimed at Retry withdraws nothing. Once the moment has
    // passed, a tap there withdraws it.
    function test_aSentChallengeWhereRetryStoodIsNotWithdrawn() {
        home.challengesError = "Lichess did not answer."
        settle()
        var retry = findChild(home, "retryChallengesButton")
        verify(retry.visible)
        var aimed = centre(retry)
        home.challengesLoading = true
        settle()
        verify(!retry.visible)
        home.challengesLoading = false
        challenges([], [sent("sss00001", "Sam")])
        settle()
        verify(!findChild(home, "challengeListStatusCard").visible)
        var row = card("homeSentChallengesSection", "sss00001")
        var withdraw = findChild(row, "homeWithdrawChallenge")
        verify(withdraw.contains(withdraw.mapFromItem(home, aimed.x, aimed.y)), "Withdraw stands where Retry did")
        verify(row.moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
        guardEnds(row)
        fingerTap(aimed)
        compare(responses, ["withdraw sss00001"])
    }

    // The same with Retry still shown as the list answers: an invitation
    // standing where the failure card was is guarded too.
    function test_anInvitationWhereTheFailureCardStoodTakesNoTap() {
        home.challengesError = "Lichess did not answer."
        settle()
        var aimed = centre(findChild(home, "retryChallengesButton"))
        challenges([invitation("ann00001", "Ann")])
        settle()
        verify(invitationCard("ann00001").moveGuarded)
        fingerTap(aimed)
        compare(responses, [])
    }

    // A failed action's note stays as the list answers after a failed read:
    // the failure card above it goes, the note moves up, and a sent
    // challenge listed in the same answer comes to stand where its Dismiss
    // was (round 222).
    function test_aSentChallengeWhereDismissStoodIsNotWithdrawn() {
        challenges([invitation("ann00001", "Ann")], [sent("old00001", "Ola")])
        settle()
        home.challengesError = "Lichess did not answer."
        settle()
        home.actionError = "Lichess refused that."
        settle()
        var aimed = centre(findChild(home, "homeDismissActionError"))
        challenges([], [sent("sss00001", "Sam")])
        settle()
        verify(!findChild(home, "challengeListStatusCard").visible)
        verify(findChild(home, "homeActionErrorCard").visible)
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

    // The test above leaves its note up if it fails part way.
    function cleanup() {
        home.actionError = ""
    }

    // Newer Qt can report a layout before it places a card just made, and
    // a press runs Home's look at once: a card at its section's top is not
    // yet placed, and the places cards left wait for it (round 215). Here
    // Home looks as Cat's invitation replaces Ann's, before Cat's card is
    // placed: once placed on Ann's place, it takes no tap for a moment
    // (round 254).
    function test_aReplacementLookedAtBeforeItIsPlacedTakesNoTap() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        var aimed = centre(findChild(invitationCard("ann00001"), "homeAcceptChallenge"))
        challenges([invitation("cat00003", "Cat")])
        var cat = invitationCard("cat00003")
        verify(cat.y < 0.5, "Cat's card is not yet placed")
        home.noteCardMoves()
        settle()
        verify(cat.y >= 0.5)
        verify(cat.moveGuarded, "Cat's card on Ann's place was not guarded")
        fingerTap(aimed)
        compare(responses, [], "a finger aimed at Ann's Accept accepted Cat's challenge")
        guardEnds(cat)
        fingerTap(aimed)
        compare(responses, ["accept cat00003"])
    }

    // A card added below the others, seen before it is placed, did not move
    // when it is: it answers at once (round 254).
    function test_aCardAddedBelowAndSeenBeforeItIsPlacedAnswersAtOnce() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        challenges([invitation("ann00001", "Ann"), invitation("dee00004", "Dee")])
        var dee = invitationCard("dee00004")
        verify(dee.y < 0.5, "Dee's card is not yet placed")
        home.noteCardMoves()
        settle()
        verify(dee.y >= 0.5)
        verify(!invitationCard("ann00001").moveGuarded)
        verify(!dee.moveGuarded, "Dee's card, added below, was guarded as it was placed")
        fingerTap(centre(findChild(dee, "homeAcceptChallenge")))
        compare(responses, ["accept dee00004"])
    }

    // A later read fills in an invitation's terms: its card grows where it
    // stands, and Accept, at its foot, moves down while still under the
    // finger. Accepting would agree to terms the panel has yet to show, so
    // it takes no tap for a moment (round 254).
    function test_anInvitationWhoseTermsGrowTakesNoTap() {
        challenges([invitation("ann00001", "Ann")])
        settle()
        var ann = invitationCard("ann00001")
        var top = ann.mapToItem(home, 0, 0).y
        var height = ann.height
        var accept = findChild(ann, "homeAcceptChallenge")
        var aimed = centre(accept)
        var full = invitation("ann00001", "Ann")
        full.your_color = "white"
        full.rated = true
        full.variant = "standard"
        full.rules = ["noAbort", "noRematch", "noGiveTime", "noClaimWin", "noEarlyDraw"]
        challenges([full])
        settle()
        verify(invitationCard("ann00001") === ann, "the same card")
        compare(ann.mapToItem(home, 0, 0).y, top, "the card stays where it stood")
        verify(ann.height > height + 0.5, "its terms take another line")
        verify(accept.mapToItem(home, 0, 0).y > aimed.y - accept.height / 2 + 0.5, "Accept moved down")
        verify(accept.contains(accept.mapFromItem(home, aimed.x, aimed.y)), "Accept is still under the finger")
        verify(ann.moveGuarded)
        fingerTap(aimed)
        compare(responses, [], "a finger accepted terms not yet shown")
        guardEnds(ann)
        fingerTap(centre(accept))
        compare(responses, ["accept ann00001"])
    }

    // A press can reach a card after the layout that moved it and before
    // Home's queued look at what that layout moved: Qt's own event loop
    // hands on input first. Each press on a card runs the look itself
    // (round 215). Here the section is laid out and a finger's tap made
    // before any queued call runs (round 255).
    function laidOutNow(sectionName) { findChild(home, sectionName).forceLayout() }
    function tapBeforeTheQueuedLook(at) {
        var touch = touchEvent(home)
        touch.press(0, home, at.x, at.y).commit()
        touch.release(0, home, at.x, at.y).commit()
    }
    function test_aPressBeforeTheQueuedLookOnAMovedInvitationIsVoid() {
        challenges([invitation("ann00001", "Ann"), invitation("bob00002", "Bob")])
        settle()
        // The first fill reaches into where Refresh all stood.
        wait(theme.liveDecisionArmDelay + 100)
        var aimed = centre(findChild(invitationCard("ann00001"), "homeDeclineChallenge"))
        challenges([invitation("bob00002", "Bob")])
        laidOutNow("homeChallengesSection")
        var bob = invitationCard("bob00002")
        var decline = findChild(bob, "homeDeclineChallenge")
        verify(decline.contains(decline.mapFromItem(home, aimed.x, aimed.y)), "Bob's Decline came under the finger")
        verify(!bob.moveGuarded, "no look has run yet")
        tapBeforeTheQueuedLook(aimed)
        compare(responses, [], "a finger aimed at Ann's Decline declined Bob's challenge")
        verify(bob.moveGuarded)
        guardEnds(bob)
        fingerTap(aimed)
        compare(responses, ["decline bob00002"])
    }
    function test_aPressBeforeTheQueuedLookOnAReorderedGameOpensNothing() {
        home.ongoingGames = [game("first001", "First Owl"), game("second02", "Second Owl")]
        settle()
        // The first fill reaches into where Refresh all stood.
        wait(theme.liveDecisionArmDelay + 100)
        var aimed = centre(findChild(gameCard("first001"), "homeResumeButton"))
        home.ongoingGames = [game("second02", "Second Owl"), game("first001", "First Owl")]
        laidOutNow("homeGamesSection")
        var second = gameCard("second02")
        var resume = findChild(second, "homeResumeButton")
        verify(resume.contains(resume.mapFromItem(home, aimed.x, aimed.y)), "Second Owl's game came under the finger")
        verify(!second.moveGuarded, "no look has run yet")
        tapBeforeTheQueuedLook(aimed)
        compare(opened, [], "a finger aimed at First Owl's game opened Second Owl's")
        guardEnds(second)
        fingerTap(aimed)
        compare(opened, ["second02"])
    }

    // A game whose row an invitation above moves mid-press keeps its place
    // in the games list, and the release lands on it where it now is: not
    // the game the press was on (round 255). A mouse's, so the moved-card
    // guard leaves it alone.
    function test_aGameMovedAwayMidPressOpensNothing() {
        home.ongoingGames = [game("first001", "First Owl")]
        settle()
        var resume = findChild(gameCard("first001"), "homeResumeButton")
        var at = centre(resume)
        mousePress(home, at.x, at.y)
        challenges([invitation("ann00001", "Ann")])
        settle()
        var now = centre(resume)
        verify(now.y - at.y > resume.height / 2, "the game moved away from the press")
        mouseRelease(home, now.x, now.y)
        compare(opened, [], "the press on one place opened the game moved under the release")
        mouseClick(home, now.x, now.y)
        compare(opened, ["first001"])
    }

    // Accept and Withdraw, like Decline, have Home look at what moved before
    // the press is judged: a press that comes before the queued look on a
    // card moved under the finger is void (round 261).
    function test_aPressBeforeTheQueuedLookOnAMovedAcceptIsVoid() {
        challenges([invitation("ann00001", "Ann"), invitation("bob00002", "Bob")])
        settle()
        wait(theme.liveDecisionArmDelay + 100)
        var aimed = centre(findChild(invitationCard("ann00001"), "homeAcceptChallenge"))
        challenges([invitation("bob00002", "Bob")])
        laidOutNow("homeChallengesSection")
        var bob = invitationCard("bob00002")
        var accept = findChild(bob, "homeAcceptChallenge")
        verify(accept.contains(accept.mapFromItem(home, aimed.x, aimed.y)), "Bob's Accept came under the finger")
        verify(!bob.moveGuarded, "no look has run yet")
        tapBeforeTheQueuedLook(aimed)
        compare(responses, [], "a finger aimed at Ann's Accept accepted Bob's challenge")
        verify(bob.moveGuarded)
        guardEnds(bob)
        fingerTap(aimed)
        compare(responses, ["accept bob00002"])
    }
    function test_aPressBeforeTheQueuedLookOnAMovedWithdrawIsVoid() {
        challenges([], [sent("dee00001", "Dee"), sent("eve00002", "Eve")])
        settle()
        wait(theme.liveDecisionArmDelay + 100)
        var aimed = centre(findChild(card("homeSentChallengesSection", "dee00001"), "homeWithdrawChallenge"))
        challenges([], [sent("eve00002", "Eve")])
        laidOutNow("homeSentChallengesSection")
        var eve = card("homeSentChallengesSection", "eve00002")
        var withdraw = findChild(eve, "homeWithdrawChallenge")
        verify(withdraw.contains(withdraw.mapFromItem(home, aimed.x, aimed.y)), "Eve's Withdraw came under the finger")
        verify(!eve.moveGuarded, "no look has run yet")
        tapBeforeTheQueuedLook(aimed)
        compare(responses, [], "a finger aimed at Dee's Withdraw withdrew Eve's challenge")
        verify(eve.moveGuarded)
        guardEnds(eve)
        fingerTap(aimed)
        compare(responses, ["withdraw eve00002"])
    }
}

import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// Home that opens by itself takes no finger's tap for a moment. A failed
// check of the saved sign-in is tried again quietly while the start-up
// screen shows its reason, Try again and Sign in again (round 318); when
// one succeeds, Home replaces those under a finger that may be on its way
// to them, and the e-ink panel shows Home only after its refresh. Taps
// here are touch taps, as a finger's on the tablet are; a mouse's are not
// held back (the tablet has none).
TestCase {
    id: testCase
    name: "UnaskedHome"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen

    Theme { id: theme }

    function init() {
        SeekMemory.reset()
        SteadyClock.reset()
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        verify(String(screen.source).endsWith("StartupScreen.qml"))
    }

    function failCheck() {
        endpoint.reply({type: "AuthenticationCheckFailed",
                        message: "Could not verify your saved Lichess sign-in. Check your connection and try again."})
        verify(findChild(screen.item, "retryAuthenticationButton").visible)
        verify(findChild(screen.item, "differentSignInButton").visible)
    }
    function signedIn() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(String(screen.source).endsWith("HomeScreen.qml"))
        verify(waitForRendering(screen.item))
    }
    function newGameButton() { return findChild(screen.item, "homeNewGame") }
    function centre(item) { return item.mapToItem(app, item.width / 2, item.height / 2) }
    function fingerTap(at) {
        var touch = touchEvent(app)
        touch.press(0, app, at.x, at.y).commit()
        touch.release(0, app, at.x, at.y).commit()
        wait(20)
    }
    function onHome() { return String(screen.source).endsWith("HomeScreen.qml") }
    function onNewGame() { return String(screen.source).endsWith("SeekScreen.qml") }
    function guardEnds() {
        tryVerify(function() { return !guardRunning() }, 3000, "the guard ends")
    }

    function guardRunning() {
        var timer = findChild(app, "unaskedHomeTimer")
        return !!timer && timer.running
    }
    // Home's games, as Lichess answers Home's first read. A tablet slow to
    // draw Home's first frame can have the answer before it: then the rows
    // are there from the start, and their own guard (a card that moved)
    // has nothing to go by. They fill the middle of the page, where Try
    // again and Sign in again stood.
    function answerHomeRead(count) {
        var request = null
        for (var i = endpoint.sentMessages.length - 1; i >= 0 && !request; --i)
            if (endpoint.sentMessages[i].type === "RequestHome") request = endpoint.sentMessages[i]
        verify(request)
        var games = []
        for (var n = 0; n < count; ++n)
            games.push({game_id: "game" + n, opponent_name: "rival" + n, is_my_turn: true,
                        fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"})
        endpoint.reply({type: "HomeState", request_id: request.request_id, ongoing_games: games})
    }
    function openedGames() {
        return endpoint.sentMessages.filter(function(m) { return m.type === "ResumeGame" })
    }

    function test_aTapAsHomeOpensByItselfDoesNothing() {
        failCheck()
        var startup = screen.item
        var quiet = findChild(startup, "startupQuietRetry")
        verify(quiet.running)
        var sentBefore = endpoint.sentMessages.length
        quiet.triggered()
        compare(endpoint.sentMessages[sentBefore].type, "RetryAuthentication")
        signedIn()

        var at = centre(newGameButton())
        fingerTap(at)
        verify(onHome())
        verify(guardRunning())
        compare(findChild(app, "unaskedHomeTimer").interval, theme.liveDecisionArmDelay)
        guardEnds()
        fingerTap(centre(newGameButton()))
        verify(onNewGame())
    }

    function test_aTapWhereTryAgainStoodOpensNoGame() {
        failCheck()
        var retry = findChild(screen.item, "retryAuthenticationButton")
        var signIn = findChild(screen.item, "differentSignInButton")
        var targets = [centre(retry), centre(signIn)]
        findChild(screen.item, "startupQuietRetry").triggered()
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(onHome())
        answerHomeRead(8)
        verify(waitForRendering(screen.item))
        var rows = findChild(screen.item, "homeGamesSection")
        function rowAt(at) {
            var local = rows.mapFromItem(app, at.x, at.y)
            return rows.childAt(local.x, local.y)
        }
        for (var t = 0; t < targets.length; ++t) {
            var row = rowAt(targets[t])
            verify(row && row.cardId, "a game's row stands where a start-up button stood")
            verify(!row.moveGuarded, "the row's own guard is not what holds the tap back")
        }
        for (var i = 0; i < targets.length; ++i) {
            fingerTap(targets[i])
            verify(onHome())
        }
        compare(openedGames().length, 0)
        guardEnds()
        fingerTap(targets[0])
        verify(!onHome(), "the row opens its game once the moment is over")
    }

    // The whole window is held back, not only where the start-up buttons
    // stood: a finger can be anywhere, and Home fills the page (round 320).
    function test_aTapLowOnHomeOpensNoGameEither() {
        failCheck()
        findChild(screen.item, "startupQuietRetry").triggered()
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(onHome())
        answerHomeRead(8)
        verify(waitForRendering(screen.item))
        var rows = findChild(screen.item, "homeGamesSection")
        var page = findChild(screen.item, "pagedViewport")
        var pageBottom = page.mapToItem(app, 0, page.height).y
        var low = null
        for (var i = 0; i < rows.children.length; ++i) {
            var row = rows.children[i]
            if (!row.cardId || !row.visible) continue
            var at = centre(row)
            // Shown whole on the page, not cut off below it.
            if (at.y + row.height / 2 <= pageBottom && (!low || at.y > low.y)) low = {row: row, x: at.x, y: at.y}
        }
        verify(low && low.y > app.height * 0.6, "a game's row stands low on the page")
        verify(!low.row.moveGuarded)
        fingerTap(low)
        verify(onHome())
        compare(openedGames().length, 0)
        guardEnds()
        fingerTap(low)
        verify(!onHome(), "the row opens its game once the moment is over")
    }

    function test_aPressHeldPastTheMomentStillDoesNothing() {
        failCheck()
        findChild(screen.item, "startupQuietRetry").triggered()
        signedIn()
        var at = centre(newGameButton())
        var touch = touchEvent(app)
        touch.press(0, app, at.x, at.y).commit()
        guardEnds()
        touch.release(0, app, at.x, at.y).commit()
        wait(20)
        verify(onHome())
        fingerTap(at)
        verify(onNewGame())
    }

    function test_homeAfterTryAgainTakesATapAtOnce() {
        failCheck()
        var retry = findChild(screen.item, "retryAuthenticationButton")
        verify(waitForRendering(retry))
        mouseClick(retry, retry.width / 2, retry.height / 2)
        verify(!findChild(screen.item, "retryAuthenticationButton").visible)
        signedIn()
        verify(!guardRunning())
        fingerTap(centre(newGameButton()))
        verify(onNewGame())
    }

    function test_homeAfterTheFirstCheckTakesATapAtOnce() {
        signedIn()
        verify(!guardRunning())
        fingerTap(centre(newGameButton()))
        verify(onNewGame())
    }

    function test_aMouseClickIsNotHeldBack() {
        failCheck()
        findChild(screen.item, "startupQuietRetry").triggered()
        signedIn()
        var button = newGameButton()
        mouseClick(button, button.width / 2, button.height / 2)
        verify(onNewGame())
        verify(guardRunning())
    }

    function test_aFailureNamingAWaitThenSignedInIsHeldBackToo() {
        // A sign-in that lands while the reason and both ways on show is
        // unasked whatever the failure said: the screen still offered them.
        endpoint.reply({type: "AuthenticationCheckFailed", message: "Lichess is limiting sign-in requests.",
                        retry_after_ms: 60000})
        verify(findChild(screen.item, "differentSignInButton").visible)
        signedIn()
        fingerTap(centre(newGameButton()))
        verify(onHome())
    }
}

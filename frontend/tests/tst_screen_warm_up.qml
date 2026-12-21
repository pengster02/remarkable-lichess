import QtQuick 2.5
import QtTest 1.2
import "../ui/SeekMemory.js" as SeekMemory
import "../ui/SteadyClock.js" as SteadyClock

// main.qml compiles the largest screens ahead once Home is up (see
// warmScreenFiles there): one at a time, board first, and only once per app.
TestCase {
    name: "ScreenWarmUp"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property var warmUp
    property var homeWarmUp
    // Screens asked for while one before them was still loading.
    property var overlaps: []
    // Whether a test here has warmed the screens up already.
    property bool warmedBefore: false

    function init() {
        SeekMemory.reset()
        SteadyClock.reset()
        overlaps = []
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, this)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        warmUp = findChild(app, "screenWarmUp")
        verify(warmUp)
        homeWarmUp = findChild(app, "homeWarmUp")
        verify(homeWarmUp)
    }

    function fileOf(url) {
        var text = String(url)
        return text.substring(text.lastIndexOf("/") + 1)
    }

    // The engine keeps a compiled type for its life, so only the first test
    // here to warm up sees a screen still loading; every test checks.
    function noteOverlaps() {
        var warm = app.warmScreens
        for (var i = 0; i + 1 < warm.length; ++i)
            if (warm[i].status === Component.Loading)
                overlaps = overlaps.concat([fileOf(warm[i + 1].url) + " while " + fileOf(warm[i].url)])
    }

    // As the timer firing (a single-shot timer stops as it triggers), then
    // until every screen has left Loading.
    function runWarmUp() {
        warmUp.stop()
        warmUp.triggered()
        // Asked for asynchronously, the board compiles on Qt's loader thread:
        // the first time, it is still loading when the call returns.
        if (!warmedBefore) compare(app.warmScreens[0].status, Component.Loading, "compiled off the main thread")
        warmedBefore = true
        noteOverlaps()
        tryVerify(function() {
            noteOverlaps()
            var warm = app.warmScreens
            return warm.length === app.warmScreenFiles.length
                && warm[warm.length - 1].status !== Component.Loading
        }, 5000, "every screen compiled")
        compare(overlaps, [], "one at a time")
    }

    // As the Home timer firing.
    function fireHomeWarmUp() {
        homeWarmUp.stop()
        homeWarmUp.triggered()
    }

    // Home compiles before sign-in, while the saved sign-in is checked, and
    // the Home that TokenVerified opens is the compiled one. Sorted first,
    // this is the file's first look at Home: it is still compiling.
    function test_aBeforeSignInHomeCompilesOffTheMainThread() {
        verify(homeWarmUp.running)
        compare(app.warmHome, null)
        fireHomeWarmUp()
        verify(app.warmHome)
        compare(fileOf(app.warmHome.url), "HomeScreen.qml")
        compare(app.warmHome.status, Component.Loading, "compiled off the main thread")
        var compiling = app.warmHome
        fireHomeWarmUp()
        verify(app.warmHome === compiling, "one compile")
        tryVerify(function() { return app.warmHome.status !== Component.Loading }, 5000, "Home compiled")
        compare(app.warmHome.status, Component.Ready, app.warmHome.errorString())
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(fileOf(screen.source), "HomeScreen.qml")
        compare(typeName(screen.item), typeName(app.warmHome))
        // The other screens still wait for Home's own load and first frame.
        compare(app.warmScreens.length, 0)
    }

    // Without a saved sign-in, AuthenticationRequired comes with the
    // backend's first messages: the sign-in screen loads first, and Home
    // compiles while someone signs in.
    function test_homeCompilesWhileTheSignInScreenIsUp() {
        endpoint.reply({type: "AuthenticationRequired"})
        compare(fileOf(screen.source), "LoginScreen.qml")
        compare(app.warmHome, null)
        verify(homeWarmUp.running)
        fireHomeWarmUp()
        verify(app.warmHome)
        compare(fileOf(app.warmHome.url), "HomeScreen.qml")
    }

    // A sign-in that came first has loaded Home already.
    function test_homeIsNotCompiledAheadOnceSignedIn() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        fireHomeWarmUp()
        compare(app.warmHome, null)
    }

    // AppLoad closes the app whenever its backend stops, and xochitl's engine
    // lives on, so a compile in hand finishes after the app has gone. It must
    // neither reach for the closed app nor start the next screen's compile.
    // Sorted first, this is the file's first warm-up: the board is compiling.
    function test_aClosedAppStartsNoFurtherCompile() {
        failOnWarning(/warmNextScreen|TypeError/)
        endpoint.reply({type: "TokenVerified", username: "player"})
        warmUp.stop()
        warmUp.triggered()
        compare(app.warmScreens[0].status, Component.Loading, "compiled off the main thread")
        warmedBefore = true
        app.destroy()
        // A load of the same file waits for the compile in hand.
        var board = Qt.createComponent("../ui/BoardScreen.qml", Component.Asynchronous)
        tryVerify(function() { return board.status !== Component.Loading }, 5000, "the board compiled")
        compare(board.status, Component.Ready, board.errorString())
        // Time enough for New game's compile (under 60 ms), had it started.
        wait(500)
        var seek = Qt.createComponent("../ui/SeekScreen.qml", Component.Asynchronous)
        compare(seek.status, Component.Loading, "New game was not compiled for the closed app")
        tryVerify(function() { return seek.status !== Component.Loading }, 5000, "New game compiled")
    }

    function typeName(itemOrComponent) {
        var item = itemOrComponent
        if (item.createObject) {
            item = item.createObject(null)
            var name = String(item).split("(")[0]
            item.destroy()
            return name
        }
        return String(item).split("(")[0]
    }

    function test_nothingIsCompiledAheadBeforeSignIn() {
        verify(!warmUp.running)
        endpoint.reply({type: "AuthenticationRequired"})
        verify(!warmUp.running)
        compare(app.warmScreens.length, 0)
    }

    function test_signInCompilesTheScreensOneAtATimeBoardFirst() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        compare(fileOf(screen.source), "HomeScreen.qml")
        verify(warmUp.running)
        // Home's load and first frame come first: nothing is compiled yet.
        compare(app.warmScreens.length, 0)
        runWarmUp()
        compare(app.warmScreens.map(function(c) { return fileOf(c.url) }),
                ["BoardScreen.qml", "SeekScreen.qml", "GameReviewScreen.qml"])
        for (var i = 0; i < app.warmScreens.length; ++i)
            compare(app.warmScreens[i].status, Component.Ready, app.warmScreens[i].errorString())
    }

    function test_theOpenedScreenIsTheCompiledOne() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        runWarmUp()
        // The Loader looks the compiled type up by URL. A type compiled again
        // gets a new generated name (BoardScreen_QMLTYPE_<n>), so the same
        // name means the opened screen is the warmed type.
        app.openGame("warm")
        compare(typeName(screen.item), typeName(app.warmScreens[0]))
        app.navigateTo("SeekScreen.qml")
        compare(typeName(screen.item), typeName(app.warmScreens[1]))
    }

    function test_aLaterSignInDoesNotStartAgain() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        runWarmUp()
        var held = app.warmScreens.map(function(c) { return String(c.url) })
        endpoint.reply({type: "SignedOut"})
        endpoint.reply({type: "TokenVerified", username: "other player"})
        verify(!warmUp.running)
        compare(app.warmScreens.map(function(c) { return String(c.url) }), held)
    }

    function test_aSignInBeforeTheWarmUpRunsKeepsOneWarmUp() {
        endpoint.reply({type: "TokenVerified", username: "player"})
        endpoint.reply({type: "SignedOut"})
        endpoint.reply({type: "TokenVerified", username: "player"})
        verify(warmUp.running)
        runWarmUp()
        compare(app.warmScreens.length, app.warmScreenFiles.length)
    }
}

import QtQuick 2.5
import QtTest 1.2

// Settings-only screenshot states for scripts/ui-screenshots.sh (see
// tst_capture.qml for the shared harness). Every page in light and dark, each
// board palette and piece set, the sign-out confirmation, the sign-in note
// after an unconfirmed token revocation, and a save failure.
TestCase {
    id: testCase
    name: "CaptureSettings"
    when: windowShown
    visible: true
    width: 954
    height: 1696

    property var app
    property var endpoint
    property var screen
    property string outDir: "ui-screenshots"

    function boot(dark) {
        var component = Qt.createComponent("../ui/main.qml")
        compare(component.status, Component.Ready, component.errorString())
        app = createTemporaryObject(component, testCase)
        verify(app)
        endpoint = findChild(app, "testAppLoadEndpoint")
        screen = findChild(app, "screenLoader")
        if (dark) app.darkMode = true
    }

    function signIn() {
        endpoint.reply({type: "TokenVerified", username: "beezy93"})
    }

    function shot(name) {
        wait(60)
        var image = grabImage(app)
        image.save(outDir + "/" + name + ".png")
    }

    function openSettings(dark) {
        boot(dark)
        signIn()
        app.navigateTo("SettingsScreen.qml")
        endpoint.reply({type: "AppInfo", version: "0.1.0"})
        // Page origins exist only after the first layout pass.
        tryVerify(function() { return findChild(screen.item, "settingsFlickable").pageCount > 1 })
        return screen.item
    }

    function pager() {
        return findChild(screen.item, "settingsFlickable")
    }

    function lastPage() {
        var flick = pager()
        while (flick.currentPage < flick.pageCount) flick.pageDown()
        return flick
    }

    function shootEveryPage(prefix) {
        var flick = pager()
        flick.moveTo(0)
        for (var page = 1; page <= flick.pageCount; ++page) {
            shot(prefix + "-p" + page)
            flick.pageDown()
        }
    }

    function logOutButton() {
        return findChild(findChild(screen.item, "settingsLogOutAction"), "confirmActionPrimary")
    }

    function test_00_pages_light() {
        openSettings(false)
        shootEveryPage("settings-light")
    }

    function test_01_pages_dark() {
        openSettings(true)
        shootEveryPage("settings-dark")
    }

    function test_02_board_palettes() {
        var themes = ["brown", "blue", "green", "mono"]
        for (var dark = 0; dark < 2; ++dark) {
            openSettings(dark === 1)
            for (var i = 0; i < themes.length; ++i) {
                app.setBoardTheme(themes[i])
                shot("settings-board-" + themes[i] + (dark ? "-dark" : ""))
            }
        }
    }

    function test_03_piece_sets() {
        var sets = ["cburnett", "merida", "chessnut"]
        for (var dark = 0; dark < 2; ++dark) {
            openSettings(dark === 1)
            for (var i = 0; i < sets.length; ++i) {
                app.setPieceSet(sets[i])
                shot("settings-pieces-" + sets[i] + (dark ? "-dark" : ""))
            }
        }
    }

    function test_04_preview_without_marks() {
        openSettings(false)
        app.setShowCoordinates(false)
        app.setHighlightLastMove(false)
        shot("settings-preview-plain")
    }

    function test_05_log_out() {
        for (var dark = 0; dark < 2; ++dark) {
            openSettings(dark === 1)
            lastPage()
            var suffix = dark ? "-dark" : ""
            logOutButton().clicked()
            shot("settings-logout-armed" + suffix)
            logOutButton().clicked()
            shot("settings-logout-pending" + suffix)
            endpoint.reply({type: "LogoutFailed",
                            message: "Could not remove the saved sign-in: Read-only file system (os error 30)"})
            shot("settings-logout-failed" + suffix)
            logOutButton().clicked()
            logOutButton().clicked()
            endpoint.reply({type: "SignedOut", token_revoked: false})
            shot("settings-signout-unrevoked" + suffix)
        }
    }

    function test_06_save_error() {
        for (var dark = 0; dark < 2; ++dark) {
            openSettings(dark === 1)
            // Through the row, as a tap would: the notice then brings the
            // restored switch back into view.
            findChild(screen.item, "premovesSetting").toggled()
            var save = endpoint.sentMessages[endpoint.sentMessages.length - 1]
            endpoint.reply({type: "SettingsSaveFailed", request_id: save.request_id,
                            message: "failed to save settings: Read-only file system (os error 30)",
                            dark_mode: dark === 1, premoves_enabled: false})
            shot("settings-save-error" + (dark ? "-dark" : ""))
        }
    }

    // "Confirm moves": the row with the current choice, then the three
    // choices it opens (lila's submitMove: never, correspondence, always).
    function test_09_confirm_moves_choice() {
        for (var dark = 0; dark < 2; ++dark) {
            var settings = openSettings(dark === 1)
            var row = findChild(settings, "confirmMovesSetting")
            settings.showControl(row)
            var suffix = dark ? "-dark" : ""
            shot("settings-confirm-moves" + suffix)
            row.clicked()
            shot("settings-confirm-moves-choice" + suffix)
        }
    }

    function test_07_compact_canvas() {
        // Narrow fallback: the palettes split two by two, the piece sets
        // stack as a list, and pages still break between whole rows.
        testCase.width = 620
        testCase.height = 980
        openSettings(false)
        shootEveryPage("settings-compact")
        testCase.width = 954
        testCase.height = 1696
    }

    function test_08_paper_pro() {
        // The larger Paper Pro canvas: the preview stops at the room page
        // one leaves, so the whole Appearance card stays on page one.
        testCase.width = 1620
        testCase.height = 2160
        openSettings(false)
        shootEveryPage("settings-paperpro")
        testCase.width = 954
        testCase.height = 1696
    }
}

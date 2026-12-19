import QtQuick 2.5
import QtTest 1.2
import "../ui"
import "../ui/QrEncode.js" as QrEncode

// The QR drawing itself: what the canvas paints, module for module, against
// the matrix it was given. tst_qr_encode.qml checks the matrix; the sign-in
// and New game tests check where the code sits on their screens.
TestCase {
    id: testCase
    name: "QrCode"
    when: windowShown
    // Shown: a hidden Canvas never paints.
    visible: true
    width: 700
    height: 700

    // Light and dark that differ from the window's own colours, so a corner
    // the canvas left unpainted cannot pass for the quiet zone.
    readonly property color dark: "#102030"
    readonly property color light: "#fff0e0"

    Component {
        id: qrComponent
        QrCode { darkColor: testCase.dark; lightColor: testCase.light }
    }

    function makeCode(properties) {
        var code = createTemporaryObject(qrComponent, testCase, properties || {})
        verify(code)
        return code
    }

    // Every module's centre, quiet zone included, and the image's corners.
    function paintedMismatches(code, rows) {
        verify(waitForRendering(code))
        // Qt 6.12 can show a new canvas's painting a frame after the first
        // frame that holds it: wait for the light corner, which every
        // painting starts with, so a canvas that never paints still fails.
        var image = grabImage(code)
        tryVerify(function() {
            image = grabImage(code)
            return Qt.colorEqual(image.pixel(0, 0), testCase.light)
        }, 2000, "the canvas painted")
        var m = code.moduleSize
        var size = code.moduleCount
        var quiet = code.quietZone
        var wrong = []
        for (var y = -quiet; y < size + quiet; ++y) {
            for (var x = -quiet; x < size + quiet; ++x) {
                var inside = x >= 0 && y >= 0 && x < size && y < size
                var expected = inside && rows[y] && rows[y].charAt(x) === "1" ? testCase.dark : testCase.light
                var px = (x + quiet) * m + Math.floor(m / 2)
                var py = (y + quiet) * m + Math.floor(m / 2)
                if (!Qt.colorEqual(image.pixel(px, py), expected)) wrong.push(x + "," + y)
            }
        }
        var w = code.width - 1
        var h = code.height - 1
        for (var corner of [[0, 0], [w, 0], [0, h], [w, h]])
            if (!Qt.colorEqual(image.pixel(corner[0], corner[1]), testCase.light)) wrong.push("corner " + corner)
        return wrong
    }

    function test_theCanvasPaintsTheMatrixModuleForModule_data() {
        return [
            {tag: "a challenge link", text: "https://lichess.org/abcdEFGH"},
            {tag: "a sign-in link", text: "https://lichess.org/oauth?response_type=code&client_id=remarkable-lichess&code_challenge=0123456789abcdef"},
        ]
    }

    function test_theCanvasPaintsTheMatrixModuleForModule(data) {
        var symbol = QrEncode.encode(data.text)
        verify(symbol !== null)
        var code = makeCode({moduleCount: symbol.size, rows: symbol.rows})
        compare(paintedMismatches(code, symbol.rows).join(" "), "")
    }

    // Runs of dark modules, at the edges and across the whole row. A row
    // past the size is not drawn: its place is the quiet zone.
    function test_runsAtTheEdgesArePaintedWhole() {
        var rows = ["1111", "0000", "1100", "1011", "0001"]
        var code = makeCode({moduleCount: 4, rows: rows})
        compare(paintedMismatches(code, rows.slice(0, 4)).join(" "), "")
        // One fill per run.
        compare(code.darkSpans().length, 4)
        // Rows longer than the size: what lies past the size is the quiet
        // zone, so a run stops at the edge and a module past it is not drawn.
        var wide = ["11111", "00001", "0111111", "0000"]
        var wideCode = makeCode({moduleCount: 4, rows: wide})
        compare(paintedMismatches(wideCode, wide).join(" "), "")
        compare(wideCode.darkSpans().length, 2)
        for (var span of wideCode.darkSpans())
            verify(span.x + span.width <= (wideCode.quietZone + 4) * wideCode.moduleSize)
    }

    function test_theSizeIsWholeModulesWithAFourModuleMargin() {
        var symbol = QrEncode.encode("https://lichess.org/abcdEFGH")
        var code = makeCode({moduleCount: symbol.size, rows: symbol.rows})
        compare(code.quietZone, 4)
        compare(code.targetSize, 460)
        compare(code.totalModules, symbol.size + 8)
        compare(code.moduleSize, Math.floor(460 / (symbol.size + 8)))
        compare(code.width, code.moduleSize * code.totalModules)
        compare(code.height, code.width)
        verify(code.visible)
        // Too small a target still draws a pixel per module.
        code.targetSize = 10
        compare(code.moduleSize, 1)
        compare(code.width, code.totalModules)
        // Sampled nearest, never blended, wherever it lands.
        var canvas = findChild(code, "qrCanvas")
        verify(!canvas.smooth)
        verify(!canvas.antialiasing)
    }

    // No matrix yet, or one that does not match its size: nothing drawn.
    function test_nothingIsDrawnWithoutAWholeMatrix() {
        var empty = makeCode()
        compare(empty.moduleCount, 0)
        compare(empty.totalModules, 0)
        compare(empty.moduleSize, 0)
        compare(empty.width, 0)
        verify(!empty.visible)
        compare(empty.darkSpans().length, 0)
        var tooFew = makeCode({moduleCount: 4, rows: ["1111", "1111", "1111"]})
        compare(tooFew.darkSpans().length, 0)
        // A size from a reply that carried no rows at all.
        for (var missing of [null, undefined]) {
            var bare = makeCode({moduleCount: 4})
            bare.rows = missing
            compare(bare.darkSpans().length, 0)
            compare(paintedMismatches(bare, []).join(" "), "")
        }
        // A missing row is left light; the rest still draw.
        var gap = makeCode({moduleCount: 3, rows: ["111", null, "101"]})
        compare(paintedMismatches(gap, ["111", "000", "101"]).join(" "), "")
    }
}

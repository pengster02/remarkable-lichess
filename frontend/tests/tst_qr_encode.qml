import QtQuick 2.5
import QtTest 1.2
import "../ui/QrEncode.js" as QrEncode
import "QrEncodeReference.js" as Reference

// The frontend's QR encoder against symbols from an independent encoder
// (Project Nayuki's qrcodegen): module for module, mask choice included.
TestCase {
    name: "QrEncode"

    function test_matchesTheReferenceEncoder_data() {
        return [
            {tag: "token link, version 9", reference: Reference.tokenLink},
            {tag: "short link, version 2", reference: Reference.shortLink},
            {tag: "16-bit length, version 10", reference: Reference.version10},
            {tag: "UTF-8 bytes", reference: Reference.utf8}
        ]
    }

    function test_matchesTheReferenceEncoder(data) {
        var expected = data.reference
        var actual = QrEncode.encode(expected.text)
        verify(actual !== null)
        compare(actual.version, expected.version)
        compare(actual.size, expected.size)
        compare(actual.mask, expected.mask)
        compare(actual.rows.length, expected.size)
        for (var y = 0; y < expected.size; ++y) compare(actual.rows[y], expected.rows[y], "row " + y)
    }

    function compareSymbol(actual, expected, label) {
        verify(actual !== null, label)
        compare(actual.version, expected.version, label)
        compare(actual.mask, expected.mask, label)
        for (var y = 0; y < expected.size; ++y) compare(actual.rows[y], expected.rows[y], label + ", row " + y)
    }

    // Each of the eight mask patterns, forced, module for module.
    function test_eachMaskMatchesTheReference() {
        for (var i = 0; i < Reference.forcedMasks.length; ++i) {
            var expected = Reference.forcedMasks[i]
            compareSymbol(QrEncode.encode(expected.text, "M", expected.mask), expected, "mask " + expected.mask)
        }
    }

    // The penalty rules pick the reference's mask, whichever of the eight it is.
    function test_theMaskChoiceMatchesTheReference() {
        for (var i = 0; i < Reference.automaticMasks.length; ++i) {
            var expected = Reference.automaticMasks[i]
            compareSymbol(QrEncode.encode(expected.text), expected, expected.text)
        }
    }

    // The shape QrCode.qml draws, same as the backend's qr::QrMatrix.
    function test_theTablesMatchTheReference() {
        var levels = ["L", "M", "Q", "H"]
        for (var i = 0; i < levels.length; ++i) {
            var level = levels[i]
            compare(QrEncode.eccCodewordsPerBlock[level], Reference.tables.eccCodewordsPerBlock[level], level)
            compare(QrEncode.errorCorrectionBlocks[level], Reference.tables.errorCorrectionBlocks[level], level)
        }
    }

    function test_theEdgesMatchTheReference() {
        for (var i = 0; i < Reference.edges.length; ++i) {
            var expected = Reference.edges[i]
            var label = expected.level + " version " + expected.version
            compareSymbol(QrEncode.encode(expected.text, expected.level), expected, label)
        }
    }

    // Texts where a detail of the penalty rules decides the mask: each run and
    // finder-like rule, the balance step and its weight, and ties (the lowest
    // mask wins). "73" and "8" are also shorter than any text above (7 bytes).
    function test_theMaskChoiceWhereThePenaltyDetailsDecide() {
        for (var i = 0; i < Reference.maskChoices.length; ++i) {
            var expected = Reference.maskChoices[i]
            var label = expected.level + " " + JSON.stringify(expected.text)
            compareSymbol(QrEncode.encode(expected.text, expected.level), expected, label)
        }
    }

    // Every version's alignment centres, including those (version 32) that
    // a rounding slip in the spacing formula would move.
    function test_alignmentPositionsMatchTheReference() {
        for (var version = 1; version <= 40; ++version) {
            compare(QrEncode.alignmentPositions(version, version * 4 + 17),
                    Reference.alignmentPositions[version], "version " + version)
        }
    }

    // Each UTF-8 length boundary, and code points in planes 4-16 where the
    // lead byte's bits above 0xf0 are not zero.
    function test_utf8AtEveryLengthAndPlane() {
        compare(QrEncode.utf8Bytes(Reference.utf8Boundaries.text), Reference.utf8Boundaries.bytes)
    }

    function test_rowsAreSquareStringsOfModules() {
        var matrix = QrEncode.encode("https://lichess.org")
        compare(matrix.rows.length, matrix.size)
        for (var y = 0; y < matrix.size; ++y) {
            compare(matrix.rows[y].length, matrix.size)
            verify(/^[01]+$/.test(matrix.rows[y]))
        }
        // Finder patterns in three corners: a dark 7-module ring.
        compare(matrix.rows[0].slice(0, 7), "1111111")
        compare(matrix.rows[0].slice(matrix.size - 7), "1111111")
        compare(matrix.rows[matrix.size - 1].slice(0, 7), "1111111")
        compare(matrix.rows[1].slice(0, 7), "1000001")
    }

    function test_smallestVersionThatFits() {
        // Version 1 at level M holds 14 bytes; one more needs version 2.
        compare(QrEncode.encode("aaaaaaaaaaaaaa").version, 1)
        compare(QrEncode.encode("aaaaaaaaaaaaaaa").version, 2)
        // Level H holds fewer: 7 bytes in version 1.
        compare(QrEncode.encode("aaaaaaa", "H").version, 1)
        compare(QrEncode.encode("aaaaaaaa", "H").version, 2)
    }

    function test_forcedMaskIsUsed() {
        for (var mask = 0; mask < 8; ++mask) compare(QrEncode.encode("https://lichess.org", "M", mask).mask, mask)
        verify(QrEncode.encode("https://lichess.org", "M", 0).rows.join("") !==
               QrEncode.encode("https://lichess.org", "M", 1).rows.join(""))
    }

    function test_tooLongForVersion40() {
        // Version 40 at level M holds 2331 bytes.
        var text = ""
        for (var i = 0; i < 2331; ++i) text += "a"
        compare(QrEncode.encode(text).version, 40)
        verify(QrEncode.encode(text + "a") === null)
    }
}

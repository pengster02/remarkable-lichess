.pragma library

// A QR Code Model 2 encoder for fixed text the frontend shows on its own,
// such as the token-creation link on the sign-in screen. It returns the same
// shape as the backend's qr::QrMatrix ({size, rows}, one '0'/'1' character
// per module), so QrCode.qml draws either. Codes tied to backend state (the
// OAuth sign-in, open challenges) stay encoded by the backend.
//
// Byte mode only, error correction level M by default (the backend's qrcode
// crate default), the smallest version that fits, and the mask with the
// lowest ISO/IEC 18004 penalty. The steps follow the standard and Project
// Nayuki's reference implementation; tst_qr_encode.qml checks the output
// module for module against independently generated codes.

// Error correction codewords per block and number of blocks, indexed by
// version (1-40) for each level. Index 0 is unused.
var eccCodewordsPerBlock = {
    L: [0, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28,
        28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    M: [0, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26,
        26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28],
    Q: [0, 13, 22, 18, 26, 18, 24, 18, 22, 20, 24, 28, 26, 24, 20, 30, 24, 28, 28, 26, 30,
        28, 30, 30, 30, 30, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    H: [0, 17, 28, 22, 16, 22, 28, 26, 26, 24, 28, 24, 28, 22, 24, 24, 30, 28, 28, 26, 28,
        30, 24, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30]
}
var errorCorrectionBlocks = {
    L: [0, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8,
        8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
    M: [0, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16,
        17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49],
    Q: [0, 1, 1, 2, 2, 4, 4, 6, 6, 8, 8, 8, 10, 12, 16, 12, 17, 16, 18, 21, 20,
        23, 23, 25, 27, 29, 34, 34, 35, 38, 40, 43, 45, 48, 51, 53, 56, 59, 62, 65, 68],
    H: [0, 1, 1, 2, 4, 4, 4, 5, 6, 8, 8, 11, 11, 16, 16, 18, 16, 19, 21, 25, 25,
        25, 34, 30, 32, 35, 37, 40, 42, 45, 48, 51, 54, 57, 60, 63, 66, 70, 74, 77, 81]
}
// The two format bits that name each level.
var levelBits = {L: 1, M: 0, Q: 3, H: 2}

function utf8Bytes(text) {
    var bytes = []
    var value = String(text)
    for (var i = 0; i < value.length; ++i) {
        var code = value.codePointAt(i)
        if (code > 0xffff) ++i
        if (code < 0x80) {
            bytes.push(code)
        } else if (code < 0x800) {
            bytes.push(0xc0 | code >> 6, 0x80 | code & 0x3f)
        } else if (code < 0x10000) {
            bytes.push(0xe0 | code >> 12, 0x80 | code >> 6 & 0x3f, 0x80 | code & 0x3f)
        } else {
            bytes.push(0xf0 | code >> 18, 0x80 | code >> 12 & 0x3f, 0x80 | code >> 6 & 0x3f, 0x80 | code & 0x3f)
        }
    }
    return bytes
}

// Modules left for data and error correction once the function patterns
// are drawn.
function rawDataModules(version) {
    var result = (16 * version + 128) * version + 64
    if (version >= 2) {
        var alignments = Math.floor(version / 7) + 2
        result -= (25 * alignments - 10) * alignments - 55
        if (version >= 7) result -= 36
    }
    return result
}

function dataCodewords(version, level) {
    return Math.floor(rawDataModules(version) / 8) -
        eccCodewordsPerBlock[level][version] * errorCorrectionBlocks[level][version]
}

// GF(2^8) multiplication modulo x^8 + x^4 + x^3 + x^2 + 1.
function gfMultiply(x, y) {
    var z = 0
    for (var i = 7; i >= 0; --i) {
        z = (z << 1) ^ ((z >>> 7) * 0x11d)
        z ^= ((y >>> i) & 1) * x
    }
    return z
}

function reedSolomonDivisor(degree) {
    var result = []
    for (var i = 0; i < degree - 1; ++i) result.push(0)
    result.push(1)
    var root = 1
    for (i = 0; i < degree; ++i) {
        for (var j = 0; j < result.length; ++j) {
            result[j] = gfMultiply(result[j], root)
            if (j + 1 < result.length) result[j] ^= result[j + 1]
        }
        root = gfMultiply(root, 0x02)
    }
    return result
}

function reedSolomonRemainder(data, divisor) {
    var result = divisor.map(function() { return 0 })
    for (var i = 0; i < data.length; ++i) {
        var factor = data[i] ^ result.shift()
        result.push(0)
        for (var j = 0; j < divisor.length; ++j) result[j] ^= gfMultiply(divisor[j], factor)
    }
    return result
}

// Mode indicator, character count, data, terminator and pad codewords.
function dataCodewordsFor(bytes, version, level) {
    var bits = []
    function append(value, length) {
        for (var i = length - 1; i >= 0; --i) bits.push((value >>> i) & 1)
    }
    append(0x4, 4)
    append(bytes.length, version <= 9 ? 8 : 16)
    for (var i = 0; i < bytes.length; ++i) append(bytes[i], 8)
    var capacity = dataCodewords(version, level) * 8
    append(0, Math.min(4, capacity - bits.length))
    append(0, (8 - bits.length % 8) % 8)
    for (var pad = 0xec; bits.length < capacity; pad ^= 0xec ^ 0x11) append(pad, 8)
    var codewords = []
    for (i = 0; i < bits.length; i += 8) {
        var value = 0
        for (var j = 0; j < 8; ++j) value = (value << 1) | bits[i + j]
        codewords.push(value)
    }
    return codewords
}

// Splits the data into blocks, appends each block's error correction and
// interleaves the result column by column.
function interleavedCodewords(data, version, level) {
    var blockCount = errorCorrectionBlocks[level][version]
    var eccLength = eccCodewordsPerBlock[level][version]
    var rawCodewords = Math.floor(rawDataModules(version) / 8)
    var shortBlocks = blockCount - rawCodewords % blockCount
    var shortBlockLength = Math.floor(rawCodewords / blockCount)
    var divisor = reedSolomonDivisor(eccLength)
    var blocks = []
    for (var i = 0, k = 0; i < blockCount; ++i) {
        var length = shortBlockLength - eccLength + (i < shortBlocks ? 0 : 1)
        var block = data.slice(k, k + length)
        k += length
        var ecc = reedSolomonRemainder(block, divisor)
        // A placeholder keeps short blocks aligned; it is skipped below.
        if (i < shortBlocks) block.push(0)
        blocks.push(block.concat(ecc))
    }
    var result = []
    for (i = 0; i < blocks[0].length; ++i) {
        for (var j = 0; j < blocks.length; ++j) {
            if (i !== shortBlockLength - eccLength || j >= shortBlocks) result.push(blocks[j][i])
        }
    }
    return result
}

function alignmentPositions(version, size) {
    if (version === 1) return []
    var count = Math.floor(version / 7) + 2
    var step = Math.floor((version * 8 + count * 3 + 5) / (count * 4 - 4)) * 2
    var result = [6]
    for (var position = size - 7; result.length < count; position -= step) result.splice(1, 0, position)
    return result
}

function masked(mask, x, y) {
    switch (mask) {
    case 0: return (x + y) % 2 === 0
    case 1: return y % 2 === 0
    case 2: return x % 3 === 0
    case 3: return (x + y) % 3 === 0
    case 4: return (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0
    case 5: return x * y % 2 + x * y % 3 === 0
    case 6: return (x * y % 2 + x * y % 3) % 2 === 0
    default: return ((x + y) % 2 + x * y % 3) % 2 === 0
    }
}

function QrSymbol(version, level) {
    this.version = version
    this.level = level
    this.size = version * 4 + 17
    this.modules = []
    this.reserved = []
    for (var y = 0; y < this.size; ++y) {
        var row = []
        var flags = []
        for (var x = 0; x < this.size; ++x) {
            row.push(false)
            flags.push(false)
        }
        this.modules.push(row)
        this.reserved.push(flags)
    }
}

QrSymbol.prototype.setFunction = function(x, y, dark) {
    this.modules[y][x] = dark
    this.reserved[y][x] = true
}

QrSymbol.prototype.drawFunctionPatterns = function() {
    var size = this.size
    for (var i = 0; i < size; ++i) {
        this.setFunction(6, i, i % 2 === 0)
        this.setFunction(i, 6, i % 2 === 0)
    }
    // Finders with their light separators.
    var corners = [[3, 3], [size - 4, 3], [3, size - 4]]
    for (var c = 0; c < corners.length; ++c) {
        for (var dy = -4; dy <= 4; ++dy) {
            for (var dx = -4; dx <= 4; ++dx) {
                var x = corners[c][0] + dx
                var y = corners[c][1] + dy
                var distance = Math.max(Math.abs(dx), Math.abs(dy))
                if (x >= 0 && x < size && y >= 0 && y < size) this.setFunction(x, y, distance !== 2 && distance !== 4)
            }
        }
    }
    var positions = alignmentPositions(this.version, size)
    var count = positions.length
    for (i = 0; i < count; ++i) {
        for (var j = 0; j < count; ++j) {
            // Skip the three that would overlap a finder.
            if ((i === 0 && j === 0) || (i === 0 && j === count - 1) || (i === count - 1 && j === 0)) continue
            for (dy = -2; dy <= 2; ++dy) {
                for (dx = -2; dx <= 2; ++dx) {
                    this.setFunction(positions[i] + dx, positions[j] + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
                }
            }
        }
    }
    // Reserve the format areas now; drawFormatBits fills them per mask.
    this.drawFormatBits(0)
    if (this.version >= 7) {
        var remainder = this.version
        for (i = 0; i < 12; ++i) remainder = (remainder << 1) ^ ((remainder >>> 11) * 0x1f25)
        var bits = this.version << 12 | remainder
        for (i = 0; i < 18; ++i) {
            var dark = ((bits >>> i) & 1) !== 0
            var a = size - 11 + i % 3
            var b = Math.floor(i / 3)
            this.setFunction(a, b, dark)
            this.setFunction(b, a, dark)
        }
    }
}

QrSymbol.prototype.drawFormatBits = function(mask) {
    var data = levelBits[this.level] << 3 | mask
    var remainder = data
    for (var i = 0; i < 10; ++i) remainder = (remainder << 1) ^ ((remainder >>> 9) * 0x537)
    var bits = (data << 10 | remainder) ^ 0x5412
    function bit(index) { return ((bits >>> index) & 1) !== 0 }
    var size = this.size
    for (i = 0; i <= 5; ++i) this.setFunction(8, i, bit(i))
    this.setFunction(8, 7, bit(6))
    this.setFunction(8, 8, bit(7))
    this.setFunction(7, 8, bit(8))
    for (i = 9; i < 15; ++i) this.setFunction(14 - i, 8, bit(i))
    for (i = 0; i < 8; ++i) this.setFunction(size - 1 - i, 8, bit(i))
    for (i = 8; i < 15; ++i) this.setFunction(8, size - 15 + i, bit(i))
    // The module that is always dark.
    this.setFunction(8, size - 8, true)
}

// Places codewords in the two-column zigzag from the bottom-right corner,
// skipping the vertical timing column.
QrSymbol.prototype.drawCodewords = function(codewords) {
    var size = this.size
    var index = 0
    for (var right = size - 1; right >= 1; right -= 2) {
        if (right === 6) right = 5
        for (var vertical = 0; vertical < size; ++vertical) {
            for (var j = 0; j < 2; ++j) {
                var x = right - j
                var upward = ((right + 1) & 2) === 0
                var y = upward ? size - 1 - vertical : vertical
                if (!this.reserved[y][x] && index < codewords.length * 8) {
                    this.modules[y][x] = ((codewords[index >>> 3] >>> (7 - (index & 7))) & 1) !== 0
                    ++index
                }
            }
        }
    }
}

// XOR, so applying the same mask twice undoes it.
QrSymbol.prototype.applyMask = function(mask) {
    for (var y = 0; y < this.size; ++y) {
        for (var x = 0; x < this.size; ++x) {
            if (!this.reserved[y][x] && masked(mask, x, y)) this.modules[y][x] = !this.modules[y][x]
        }
    }
}

// ISO/IEC 18004 penalty rules: runs of one color, 2x2 blocks, finder-like
// patterns and dark/light balance.
QrSymbol.prototype.penalty = function() {
    var size = this.size
    var modules = this.modules
    var result = 0

    function addHistory(runLength, history) {
        // The light border before the symbol counts toward the first run.
        if (history[0] === 0) runLength += size
        history.pop()
        history.unshift(runLength)
    }
    function finderLikeCount(history) {
        var n = history[1]
        var core = n > 0 && history[2] === n && history[3] === n * 3 && history[4] === n && history[5] === n
        return (core && history[0] >= n * 4 && history[6] >= n ? 1 : 0) +
            (core && history[6] >= n * 4 && history[0] >= n ? 1 : 0)
    }
    function terminateAndCount(runColor, runLength, history) {
        if (runColor) {
            addHistory(runLength, history)
            runLength = 0
        }
        addHistory(runLength + size, history)
        return finderLikeCount(history)
    }
    function scanLine(color) {
        var runColor = false
        var run = 0
        var history = [0, 0, 0, 0, 0, 0, 0]
        var lineScore = 0
        for (var i = 0; i < size; ++i) {
            if (color(i) === runColor) {
                ++run
                if (run === 5) lineScore += 3
                else if (run > 5) ++lineScore
            } else {
                addHistory(run, history)
                if (!runColor) lineScore += finderLikeCount(history) * 40
                runColor = color(i)
                run = 1
            }
        }
        return lineScore + terminateAndCount(runColor, run, history) * 40
    }

    for (var y = 0; y < size; ++y) result += scanLine(function(i) { return modules[y][i] })
    for (var x = 0; x < size; ++x) result += scanLine(function(i) { return modules[i][x] })

    var dark = 0
    for (y = 0; y < size; ++y) {
        for (x = 0; x < size; ++x) {
            if (modules[y][x]) ++dark
            if (y < size - 1 && x < size - 1) {
                var color = modules[y][x]
                if (color === modules[y][x + 1] && color === modules[y + 1][x] && color === modules[y + 1][x + 1]) result += 3
            }
        }
    }
    var total = size * size
    result += (Math.ceil(Math.abs(dark * 20 - total * 10) / total) - 1) * 10
    return result
}

QrSymbol.prototype.rows = function() {
    return this.modules.map(function(row) {
        return row.map(function(dark) { return dark ? "1" : "0" }).join("")
    })
}

// encode(text[, level[, mask]]) -> {size, rows, version, mask}, or null when
// the text does not fit a version 40 symbol. `mask` (0-7) forces a mask
// pattern; tests use it to compare against other encoders.
function encode(text, level, mask) {
    level = level || "M"
    var bytes = utf8Bytes(text)
    var version = 1
    for (; version <= 40; ++version) {
        var countBits = version <= 9 ? 8 : 16
        if (bytes.length < (1 << countBits) && 4 + countBits + bytes.length * 8 <= dataCodewords(version, level) * 8) break
    }
    if (version > 40) return null

    var symbol = new QrSymbol(version, level)
    symbol.drawFunctionPatterns()
    symbol.drawCodewords(interleavedCodewords(dataCodewordsFor(bytes, version, level), version, level))
    var chosen = mask
    if (chosen === undefined || chosen === null) {
        var lowest = Infinity
        for (var candidate = 0; candidate < 8; ++candidate) {
            symbol.applyMask(candidate)
            symbol.drawFormatBits(candidate)
            var score = symbol.penalty()
            if (score < lowest) {
                lowest = score
                chosen = candidate
            }
            symbol.applyMask(candidate)
        }
    }
    symbol.applyMask(chosen)
    symbol.drawFormatBits(chosen)
    return {size: symbol.size, rows: symbol.rows(), version: version, mask: chosen}
}

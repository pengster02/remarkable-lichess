.pragma library
.import "QrEncode.js" as QrEncode

// Qt offers a line break after every hyphen, so short centred copy split as
// "sign-" / "in…" and "Wi-" / "Fi". A word joiner (U+2060) after an in-word
// hyphen removes that break opportunity and nothing else: it is a
// default-ignorable code point, so there is no glyph a font could lack.
// Rewording around each hyphen or widening the column were the alternatives,
// but both break again as soon as a backend reason or a font size changes.
var wordJoiner = "⁠"

function keepHyphenated(text) {
    return String(text || "").replace(/(\w)-(?=\w)/g, "$1-" + wordJoiner)
}

// Display-only: backend reasons can start lower-case ("this reMarkable isn't
// on a Wi-Fi network yet") because they also read as sentence fragments.
function sentence(text) {
    var value = String(text || "")
    return value.length > 0 ? value.charAt(0).toUpperCase() + value.slice(1) : ""
}

// The token-creation page, prefilled. The scopes mirror the backend's
// oauth::SCOPES (backend/src/lichess/oauth.rs), which the QR sign-in requests,
// so a token made either way grants the same access: board:play for the Board
// API (the backend refuses a token without it), challenge:read for incoming
// challenges, challenge:write to create, accept and decline them and to give
// time, and preference:read as the QR sign-in asks. Keep the two lists equal.
var tokenScopes = ["board:play", "challenge:read", "challenge:write", "preference:read"]
// Prefills the token's name, which Lichess requires; it is how the token is
// recognised later in the account's token list.
var tokenDescription = "reMarkable"
// Short enough to type on a computer when the code can't be scanned.
var tokenCreatePath = "lichess.org/account/oauth/token/create"

// Lichess reads the scopes from repeated `scopes[]` keys. The brackets are
// percent-encoded because they are not valid unencoded in a query: lenient
// phone scanners pass them through, strict ones can refuse the link.
function tokenCreateUrl() {
    var query = tokenScopes.map(function(scope) { return "scopes%5B%5D=" + scope })
    query.push("description=" + encodeURIComponent(tokenDescription))
    return "https://" + tokenCreatePath + "?" + query.join("&")
}

// "a, b, c and d", each scope passed through `format` when one is given.
function scopeList(format) {
    var names = tokenScopes.map(function(scope) { return format ? format(scope) : scope })
    if (names.length < 2) return names.join("")
    return names.slice(0, -1).join(", ") + " and " + names[names.length - 1]
}

var cachedTokenQr = null

// Encoded once per run, on first use: the link never changes.
function tokenQr() {
    if (!cachedTokenQr) cachedTokenQr = QrEncode.encode(tokenCreateUrl())
    return cachedTokenQr
}

// A path or address stays on one line: a word joiner after each "/" removes
// the break Qt would otherwise take there ("lichess.org/account/" /
// "oauth/…"). Pair with Text.WrapAtWordBoundaryOrAnywhere so a link wider
// than its line still wraps instead of overflowing.
function keepWhole(text) {
    return keepHyphenated(text).replace(/\//g, "/" + wordJoiner)
}

// The next step after a token is refused, matched on the backend's reasons
// (backend_app.rs, SignInError). An unknown reason gets no hint: the reason
// itself is always shown.
function tokenErrorHint(reason) {
    var value = String(reason || "")
    if (value.indexOf("board:play") !== -1) return "The code above makes a new token with it ticked."
    if (value.indexOf("rejected this sign-in") !== -1) return "Check each character, or scan the code for a new token."
    return ""
}

// A rejected saved sign-in is worth a notice; "no token saved" is not: it is
// how the backend answers a stray request after sign-out, and the sign-in
// screen already says what to do.
function isSignedOutReason(reason) {
    return reason === "no token saved"
}

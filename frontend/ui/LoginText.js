.pragma library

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

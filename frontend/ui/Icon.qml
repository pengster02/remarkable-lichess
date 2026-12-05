import QtQuick 2.5

// One monochrome icon from the bundled AppIconGlyphs font, a 27-glyph subset
// of Material Symbols Rounded (Apache-2.0) built by scripts/build-icon-font.py.
// A font glyph is rasterized at the drawn size (no image scaling) and takes
// any color; the font's line box is its em box, so the glyph fills a
// size x size square.
// Sizes that are multiples of 24 (48, 72) put the 24-unit design grid on whole
// pixels: strokes are 4 px at 48 and 6 px at 72, never below 3 px at 36.
//
//   Icon { name: "flip"; color: theme.text }            // 48 px
//   Icon { name: "back"; size: theme.iconSizeLarge }    // 72 px
//
// Names (Material glyph in parentheses):
//   back (chevron_left) forward (chevron_right) first (first_page)
//   last (last_page) expand (expand_more) menu (menu) more (more_vert)
//   flip (swap_vert) takeback (undo) draw (handshake) resign (flag, solid)
//   berserk (bolt) explore (explore) lines (account_tree) annotate (edit)
//   share (ios_share) check (check) close (close) refresh (refresh)
//   dot (circle, solid) ring (radio_button_unchecked) offline (wifi_off)
//   add (add) home (home) history (history) settings (settings)
//   logout (logout); aliases: previous = back, next = chevron = forward.
Item {
    id: icon
    property string name: ""
    property int size: theme.iconSize
    property color color: theme.text
    property bool darkMode: nearestDarkMode(parent)
    readonly property string glyph: icon.codepoints[icon.name] || ""
    // False only if the font could not be loaded: the Unicode fallback shows.
    readonly property bool fontReady: glyphFont.status === FontLoader.Ready

    // Keep in step with ICONS in scripts/build-icon-font.py.
    readonly property var codepoints: ({
        "back": "", "previous": "",
        "forward": "", "next": "", "chevron": "",
        "first": "", "last": "", "expand": "",
        "firstPage": "", "lastPage": "",
        "menu": "", "more": "",
        "flip": "", "takeback": "", "draw": "",
        "resign": "", "berserk": "", "explore": "",
        "lines": "", "annotate": "", "share": "",
        "check": "", "close": "", "refresh": "",
        "dot": "", "ring": "", "offline": "",
        "add": "", "home": "", "history": "",
        "settings": "", "logout": ""
    })
    readonly property var fallbacks: ({
        "back": "‹", "previous": "‹", "forward": "›", "next": "›", "chevron": "›",
        "first": "«", "last": "»", "firstPage": "«", "lastPage": "»", "expand": "▾", "menu": "≡", "more": "⋮",
        "flip": "⇅", "takeback": "↶", "draw": "½", "resign": "⚑", "berserk": "⚡",
        "check": "✓", "close": "✕", "refresh": "⟳", "dot": "●", "ring": "○",
        "add": "+"
    })

    function nearestDarkMode(item) {
        while (item) {
            if (item.hasOwnProperty("darkMode")) return item.darkMode
            item = item.parent
        }
        return false
    }

    Theme { id: theme; darkMode: icon.darkMode }

    implicitWidth: icon.size
    implicitHeight: icon.size

    // Relative, not "qrc:/assets/...": AppLoad mounts the bundle under a
    // per-app namespace, and a relative URL resolves against this file's own.
    // FontLoader caches by URL, so every Icon shares one registered font.
    FontLoader {
        id: glyphFont
        source: "../assets/fonts/AppIconGlyphs.ttf"
    }

    Text {
        objectName: "iconGlyph"
        anchors.fill: parent
        text: icon.fontReady ? icon.glyph : (icon.fallbacks[icon.name] || "")
        font.family: icon.fontReady ? glyphFont.font.family : ""
        font.pixelSize: icon.size
        color: icon.color
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}

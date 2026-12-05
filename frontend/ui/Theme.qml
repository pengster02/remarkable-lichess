import QtQuick 2.5

// Single source of truth for color/spacing/type -- every screen reads from
// here instead of hand-copying its own hex codes/sizes. Colors are tuned for
// this device's e-ink panel (E Ink Gallery 3, warm yellow cast, shallower
// black depth than monochrome), still unverified against the real panel.
QtObject {
    id: theme
    property bool darkMode: false

    // Slate annotation keeps states distinct; pure monochrome hid selection,
    // while a green-led palette fought the warm paper and brown board.
    readonly property color background: darkMode ? "#282724" : "#f4f1e8"
    readonly property color text: darkMode ? "#f6f1e6" : "#1f1d19"
    readonly property color textMuted: darkMode ? "#c8c1b4" : "#5c564a"

    readonly property color cardBackground: darkMode ? "#37352f" : "#ebe6d8"
    readonly property color cardBorder: darkMode ? "#8f887a" : "#7d7463"
    readonly property color cardTitleText: darkMode ? "#f6f1e6" : "#27231d"
    readonly property color divider: darkMode ? "#777064" : "#9b9282"
    readonly property color sectionRail: darkMode ? "#7394a6" : "#5c4d3a"
    // Rounded rectangles preserve a hardware-control feel; full pills made long
    // chess actions toy-like, while the previous 2–4 px corners looked unfinished.
    readonly property int cardRadius: 22
    readonly property int controlRadius: 18
    readonly property int compactControlRadius: 16
    readonly property int dialogRadius: 28
    readonly property int pillRadius: 48
    readonly property int sectionRailWidth: 9

    // --- Design system: outlines, rules, and overlays -------------------
    // E-ink shows state best through line weight and inversion, so widths are
    // tokens too. One device pixel (0.11 mm at 229 PPI) is close to the
    // panel's resolving limit; interactive outlines use two, containers one.
    readonly property int hairlineWidth: 1
    readonly property int ruleWidth: 2
    readonly property int controlBorderWidth: 2
    readonly property int focusBorderWidth: 4
    readonly property int dialogBorderWidth: 3
    // Gap between a card's accent rail and its content.
    readonly property int sectionRailGap: 18
    // Opaque modal backdrop. Translucency renders as a flat gray on e-ink
    // anyway, so the scrim is an explicit solid tone that hides the busy
    // screen beneath (board squares, buttons) and reads as "inactive".
    readonly property color dialogScrim: darkMode ? "#161513" : "#cfc8b8"
    // Disabled controls drop their fill and keep a light outline: a filled
    // disabled button read as a pressed or selected one.
    readonly property color disabledBorder: darkMode ? "#5f5a50" : "#b4ab9a"
    readonly property color disabledText: darkMode ? "#9c9588" : "#6f685b"

    readonly property color buttonBackground: darkMode ? "#46433b" : "#f8f4e9"
    readonly property color buttonBorder: darkMode ? "#aaa191" : "#857b69"
    // Dark accent deepened from #648ba0 (3.5:1 under accentText) to clear
    // 4.5:1 for button labels while staying distinct from the dark page.
    readonly property color accentBackground: darkMode ? "#4b7690" : "#315f7c"
    readonly property color accentText: "#fffaf0"
    readonly property color criticalBackground: "#83382e"
    readonly property color criticalText: "#fffaf0"

    readonly property color errorText: darkMode ? "#f08076" : "#a03030"
    readonly property color winText: darkMode ? "#7dcc82" : "#2e7d32"
    readonly property color lossText: theme.errorText
    readonly property color drawText: theme.textMuted

    // Precedence when states overlap on one square: check > selection/legal-
    // destination > last-move > base color (see BoardSquare.qml).
    readonly property color boardLightSquare: darkMode ? "#b0a48e" : "#e8e0d0"
    readonly property color boardDarkSquare: darkMode ? "#776f60" : "#5c4d3a"
    readonly property color boardCheckSquare: darkMode ? "#b95b4f" : "#d1483f"
    readonly property color boardHighlightSquare: darkMode ? "#66946a" : "#4f9d55"
    readonly property color boardLastMoveSquare: darkMode ? "#6286a3" : "#4f86ad"
    readonly property color boardPremoveSquare: darkMode ? "#a48d43" : "#c9a227"

    // manifest.json sets "supportsScaling": false, so 1 QML pixel = 1 real
    // screen pixel on this ~229 PPI panel -- these are scaled up accordingly.
    readonly property int spacingXs: 12
    readonly property int spacingSmall: 26
    readonly property int spacingMedium: 46
    readonly property int spacingLarge: 66

    readonly property int fontEyebrow: 26
    readonly property int fontSmall: 30
    readonly property int fontLabel: 34
    readonly property int fontBody: 38
    readonly property int fontLarge: 44
    readonly property int fontTitle: 52
    readonly property int fontHeading: 64
    readonly property int fontDisplay: 76

    // Persistent top bar (main.qml): always-on connection status + Exit, spanning
    // the full width above every screen.
    readonly property int topBarHeight: touchTarget

    readonly property int fontButton: 44
    readonly property int buttonPaddingV: 24
    readonly property int buttonPaddingH: 36
    readonly property int buttonMinHeight: 128

    readonly property int pageSideMargin: spacingMedium
    // Gap below the persistent top bar, which every screen is anchored under.
    readonly property int pageTopMargin: spacingSmall
    readonly property int pageBottomMargin: spacingMedium

    // narrow: short numeric entry. medium: compact action. wide: a username.
    readonly property int textFieldWidthNarrow: spacingLarge * 4
    readonly property int textFieldWidthMedium: spacingLarge * 6
    readonly property int textFieldWidthWide: spacingLarge * 10

    // ~9mm minimum finger target (81px at this panel's 229 PPI).
    readonly property int touchTarget: 96
    readonly property int moveRowWithClockHeight: 128
    readonly property int listRowHeight: 120
    readonly property int boardDragThreshold: 12

    readonly property int playerBarHeight: 140
    readonly property int fontClock: 58
    readonly property int clockChipWidth: 240

    // --- settings ---
    // The whole settings row is the touch target, so the switch track can stay
    // visually lighter than a 96 px button without shrinking the tap area.
    readonly property int settingsSwitchWidth: 148
    readonly property int settingsSwitchHeight: 76
    // Selected picker tiles use a heavy ink outline rather than a flat color
    // fill: outlines survive e-ink ghosting and read in grayscale.
    readonly property int settingsSelectedBorder: 4
    readonly property int settingsRadioSize: 34

    // --- live ---
    // Live game screen (BoardScreen / PlayerBar). Status strip under the top
    // player card: one line of fontLabel text plus its turn marker.
    readonly property int liveStatusLineHeight: 56
    readonly property int liveStatusMarkerSize: 18
    // Heavy outline on the side to move; the idle card keeps a 1 px border.
    readonly property int liveActiveCardBorder: 3
    readonly property int liveCardPadding: 6
    readonly property int liveCardRowSpacing: 4
    readonly property int liveMaterialRowHeight: 44
    readonly property int liveCapturedPieceSize: 44
    // Smallest region a docked board prompt (move confirmation, promotion,
    // result) may use before it grows upward over the board on short screens.
    readonly property int liveDockedPromptMinHeight: 440

    // --- review ---
    // Lichess's annotation hues (inaccuracy blue, mistake amber, blunder red),
    // deepened for the warm paper and lifted for dark mode. The ?!/?/?? glyph
    // carries the meaning on its own; color only speeds up scanning.
    readonly property color judgmentInaccuracy: darkMode ? "#8cc3e0" : "#2a6487"
    readonly property color judgmentMistake: darkMode ? "#e6ad55" : "#8f5200"
    readonly property color judgmentBlunder: theme.errorText
    // Score-sheet cell outline for the displayed move: a weight change, not a
    // fill, so stepping through a game does not move a large flat block.
    readonly property int currentMoveBorder: 4
    // Chevron strokes in the review navigation strip.
    readonly property int navIconSize: 30
    readonly property int navIconStroke: 5

    // --- components2 ---
    // Icon glyph sizes (Icon.qml). Multiples of the 24-unit design grid land
    // every grid line on a whole pixel: 4 px strokes at 48, 6 px at 72.
    readonly property int iconSize: 48
    readonly property int iconSizeLarge: 72
    // Smallest icon with strokes: 3 px, the thinnest line kept crisp here.
    readonly property int iconSizeSmall: 36
    readonly property int iconLabelGap: 12
    // ListRow: one whole-row tap target. 96 px is the ~9 mm touch minimum.
    readonly property int listRowMinHeight: 96
    readonly property int listRowPaddingH: 26
    readonly property int listRowPaddingV: 12
    // Highlighted (current) rows carry the heavy outline, not a fill.
    readonly property int listRowHighlightBorder: 4
    // Side padding of a compact SectionCard, equal on both sides now that
    // the card has no rail (a regular card uses spacingSmall).
    readonly property int cardPaddingCompact: 18
    // KOReader's flashui: an overlay covering more than this fraction of
    // the screen gets one flashing Content refresh on open and on close.
    readonly property real overlayFlashCoverage: 1 / 3
    // How long the one-shot Content area stays: long enough for the frame
    // that shows or removes the overlay, short of a reaction-time tap.
    readonly property int overlayFlashMs: 250
}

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
    // Text colors aim for WCAG AAA (7:1) on every surface where they can and
    // never drop below AA (4.5:1): the Gallery 3 panel's real contrast is well
    // under these sRGB numbers. tst_theme_contrast.qml enforces the floor.
    readonly property color background: darkMode ? "#282724" : "#f4f1e8"
    readonly property color text: darkMode ? "#f6f1e6" : "#1f1d19"
    // 7.6:1 on light cards (was 5.8:1) and 8.0:1 on dark cards.
    readonly property color textMuted: darkMode ? "#d6d0c4" : "#4a453b"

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
    // disabled button read as a pressed or selected one. Disabled text stays
    // legible (≥ 4.5:1 on page and card) but clearly lighter than textMuted.
    readonly property color disabledBorder: darkMode ? "#5f5a50" : "#b4ab9a"
    readonly property color disabledText: darkMode ? "#a8a194" : "#6b6457"

    readonly property color buttonBackground: darkMode ? "#46433b" : "#f8f4e9"
    readonly property color buttonBorder: darkMode ? "#aaa191" : "#857b69"
    // Dark accent deepened from #648ba0 (3.5:1 under accentText) and #4b7690
    // (4.7:1) to 5.3:1 for button labels while staying distinct from the
    // dark page.
    readonly property color accentBackground: darkMode ? "#456d87" : "#315f7c"
    readonly property color accentText: "#fffaf0"
    readonly property color criticalBackground: "#83382e"
    readonly property color criticalText: "#fffaf0"
    // The accent and the critical red as an edge or a mark beside the page:
    // a filled button's outline, a highlighted or focused control's border,
    // a selected choice's frame, a row's attention rail. In dark mode the
    // fills are 2.7:1 and 1.8:1 on the page and 2.2:1 and 1.5:1 on a card,
    // under the 3:1 a control's outline needs, and no blue can be 3:1 on a
    // card and still keep accentText at 4.5:1 on itself. So there the edges
    // take light tones of the same hues (6.4:1 and 5.8:1 on a card, more on
    // the page); on paper they stay the fills, already 5.5:1 and more.
    readonly property color accentEdge: darkMode ? "#8cc3e0" : accentBackground
    readonly property color criticalEdge: darkMode ? errorText : criticalBackground

    // Dark error text is lifted so it also clears 4.5:1 inside a dark
    // button or text field (was 3.8:1).
    readonly property color errorText: darkMode ? "#f69a91" : "#a03030"
    // Light win green deepened from #2e7d32 (4.1:1 on cards) to 5.2:1.
    readonly property color winText: darkMode ? "#7dcc82" : "#256b2a"
    readonly property color lossText: theme.errorText
    readonly property color drawText: theme.textMuted

    // Only the design gallery's busy backdrop uses these; real boards take
    // their palette from BoardStyle.qml.
    readonly property color boardLightSquare: darkMode ? "#b0a48e" : "#e8e0d0"
    readonly property color boardDarkSquare: darkMode ? "#776f60" : "#5c4d3a"

    // manifest.json sets "supportsScaling": false, so 1 QML pixel = 1 real
    // screen pixel on this ~229 PPI panel -- these are scaled up accordingly.
    // One 12 px base unit (about 1.3 mm): every gap is a multiple of it, so
    // stacked cards, rows and margins line up instead of drifting by a few
    // pixels (the earlier 12/26/46/66 shared no base).
    readonly property int spacingUnit: 12
    readonly property int spacingXs: spacingUnit            // 12
    readonly property int spacingSmall: spacingUnit * 2     // 24
    readonly property int spacingMedium: spacingUnit * 3    // 36
    readonly property int spacingLarge: spacingUnit * 4     // 48

    // --- Type scale -------------------------------------------------------
    // Five sizes on a ~1.25 ratio; weight, not a 4 px step, carries emphasis.
    // The earlier 26/30/34/38/44/52/58/64 px steps were indistinguishable on
    // e-ink. These five are the source of truth:
    //   caption  meta lines, helper text, coordinates, page counter
    //   body     rows, labels, move tokens, secondary buttons
    //   title    primary buttons, card titles, dialog titles
    //   heading  the one screen title
    //   display  clocks, result headline
    readonly property int fontCaption: 30
    readonly property int fontBody: 36
    readonly property int fontTitle: 44
    readonly property int fontHeading: 56
    readonly property int fontDisplay: 72
    // Role aliases, so existing call sites follow the scale without edits.
    // fontCaption is also the legibility floor (the UI audit's small-font
    // check reads fontSmall).
    readonly property int fontSmall: fontCaption
    readonly property int fontEyebrow: fontCaption
    readonly property int fontLabel: fontBody
    readonly property int fontLarge: fontTitle
    readonly property int fontButton: fontTitle

    // --- Typeface ---------------------------------------------------------
    // Inter (OFL, assets/fonts/LICENSE-Inter.txt) is bundled so the tablet,
    // the emulator and offscreen captures share one set of metrics and glyphs
    // instead of the firmware's or host's default sans. Usage contract: set
    // `font.family: theme.fontFamily` and choose weight only with
    // `font.bold`; the bundle has Regular and Bold faces, nothing between.
    // The relative URLs resolve against this file, as the piece images do,
    // so they work inside AppLoad's per-app resource namespace. FontLoader
    // keeps a process-wide cache keyed by resolved URL and reads local/qrc
    // files synchronously, so the many Theme instances register each face
    // once and the family is ready by the time any binding reads it.
    readonly property FontLoader regularFontLoader: FontLoader {
        source: "../assets/fonts/Inter-Regular.otf"
    }
    readonly property FontLoader boldFontLoader: FontLoader {
        source: "../assets/fonts/Inter-Bold.otf"
    }
    readonly property bool bundledFontReady: regularFontLoader.status === FontLoader.Ready
        && boldFontLoader.status === FontLoader.Ready
    // Falls back to the platform default family if the bundle is missing or
    // still loading, so text never renders blank.
    readonly property string fontFamily: bundledFontReady
        ? regularFontLoader.name
        : Qt.application.font.family

    // Persistent top bar (main.qml): always-on connection status + Exit, spanning
    // the full width above every screen.
    readonly property int topBarHeight: touchTarget

    readonly property int buttonPaddingV: spacingSmall
    readonly property int buttonPaddingH: spacingMedium
    readonly property int buttonMinHeight: 128

    readonly property int pageSideMargin: spacingMedium
    // Board screens (live, review) may use the narrower margin so the board
    // gains width; nothing beside the board needs the extra air.
    readonly property int boardPageSideMargin: spacingSmall
    // Gap below the persistent top bar, which every screen is anchored under.
    readonly property int pageTopMargin: spacingSmall
    readonly property int pageBottomMargin: spacingMedium

    // narrow: short numeric entry. medium: compact action. wide: a username.
    // Fixed widths (multiples of the 12 px unit), not derived from a spacing
    // token, so retuning the gaps does not resize every text field.
    readonly property int textFieldWidthNarrow: spacingUnit * 22    // 264
    readonly property int textFieldWidthMedium: spacingUnit * 33    // 396
    readonly property int textFieldWidthWide: spacingUnit * 55      // 660

    // ~9mm minimum finger target (81px at this panel's 229 PPI).
    readonly property int touchTarget: 96
    readonly property int listRowHeight: 120
    readonly property int boardDragThreshold: 12
    // A second tap this close to the first, inside the double-tap time,
    // is the same finger again (DoubleTapGuard): half a finger target, ~5 mm.
    readonly property int doubleTapRadius: touchTarget / 2

    readonly property int playerBarHeight: 140
    // Display size, up from 58 px, so the clock reads at a glance.
    readonly property int fontClock: fontDisplay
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
    // Narrowest panel beside a landscape board (cards, buttons, docked
    // prompts): a titled name with its rating and clock, the result's chat
    // presets and its buttons fit uncut. The Move's landscape view leaves a
    // 796 px panel beside its full-height board, so this keeps that board;
    // larger surfaces give the board the rest.
    readonly property int liveSidePanelMinWidth: 784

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

    // --- history2 ---
    // Win marker and rating gain on Game History rows. The shared light win
    // green is 4.5:1 on the page, no margin for the panel's lower contrast;
    // this deeper green is 5.8:1. Dark mode keeps the shared value (7.7:1).
    readonly property color historyWinText: darkMode ? "#7dcc82" : "#256b2a"

    // --- settings2 ---
    // About rows only show facts, so they stay below the 96 px touch target
    // that makes a row read as tappable.
    readonly property int settingsInfoRowHeight: 72

    // --- home2 ---
    // Ongoing-game thumbnail on Home: 20 px squares (about 2.2 mm at 229 PPI)
    // keep pieces recognizable; at 16 px white pieces faded into the light
    // squares. A board row is 184 px, so a full page of games holds five.
    readonly property int homeMiniBoardSize: 160
    // Space between the thumbnail and the row's text.
    readonly property int homeMiniBoardGap: 22

    // --- login2 ---
    // The reMarkable on-screen keyboard covers about the bottom third of the
    // 1696 px canvas. Token entry keeps its field and Sign in above that line.
    readonly property int loginKeyboardHeight: 566
    // Whole-pixel QR modules. 8 px (~0.9 mm at 229 PPI) scans from across a
    // desk; 4 px (~0.45 mm) still scans with the phone held close, and is the
    // least a code shrinks to make room.
    readonly property int loginQrModuleMax: 8
    readonly property int loginQrModuleMin: 4
    // Startup mark, and where the identity block starts as a share of the
    // full canvas, so it holds still whether or not the top bar is showing.
    readonly property int loginStartupMarkSize: 160
    readonly property real loginStartupTop: 0.34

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

    // --- live2 ---
    // Status band under the top player card. Always tall enough for a 96 px
    // Accept/Decline pair, so an incoming offer never moves or shrinks the
    // board; growing it on demand would repaint every square twice per offer.
    readonly property int liveStatusBandHeight: touchTarget + spacingXs
    // Accept and Decline are 101-106 px at the caption size. At 220 px each
    // they left the status beside them 364 px in portrait and 270-280 px
    // beside the landscape board, where a failure named after the offer
    // ("Takeback offered · Lichess is having trouble. Try again shortly.")
    // lost its end; at 160 px the status has 484 and 390-400 px.
    readonly property int liveOfferButtonWidth: 160
    // Tallest promotion tile: with the band above, a four-piece picker still
    // docks under the board (its glyph stays larger than a board piece).
    readonly property int livePromotionTileMax: 144
    // Result and offer buttons ignore taps this long after they appear, so a
    // tap aimed at the board cannot land on them (lichess mobile uses 1 s).
    readonly property int liveDecisionArmDelay: 1000
    // Manual full refresh: an inverted cover this long, then the Content
    // waveform stays on the whole screen while the page repaints.
    readonly property int liveScreenRefreshFlash: 150
    readonly property int liveScreenRefreshSettle: 600
    // Low-time clock ring, inset inside the clock chip (a non-color cue).
    readonly property int liveLowTimeRingInset: 6
    readonly property int liveLowTimeRingWidth: 3

    // --- live3 ---
    // Recent-moves strip under the live toolbar: score-sheet lines side by
    // side, as many as fit at this width. At 400 px a line still gives each
    // move a 167 px cell, room for "exd8=Q+" at body size.
    readonly property int liveMoveStripLineMinWidth: 400

    // --- settings3 ---
    // Smallest square the Settings board preview keeps where the card is wide
    // enough: BoardSquare's 0.28 rule puts its in-square coordinates at 30 px
    // (fontSmall) there without the 22 px floor. An 856 px board; the live
    // board on the Paper Pro Move draws 110 px squares (880 px).
    readonly property int settingsPreviewMinSquare: 107
    // Inner padding of an Appearance choice tile.
    readonly property int settingsChoicePadding: 16
    // Sample height in every Appearance choice tile, in a row or a list: the
    // height a 96 px list tile leaves. The board preview shows the chosen
    // palette and pieces at full size, so the samples only compare them.
    readonly property int settingsChoiceSample: touchTarget - settingsChoicePadding * 2

    // --- review4 ---
    // Review board overlay: Lichess's best-move arrow and judgment badge.
    // The board stays light in both canvas modes (BoardStyle.qml), so these
    // stay paper-and-ink in dark mode too, and every one is opaque: alpha
    // brushes dither on the colour panel.
    // Arrow halo, as the board marks' paper keyline.
    readonly property color reviewArrowHalo: "#fffdf7"
    // The better move than the one just played: board ink, as the live
    // board draws.
    readonly property color reviewBestArrow: "#191817"
    // The best move from the shown position (the cloud line's first move, or
    // the analysis of the game's next move): Lichess's engine blue, deepened
    // to L* ~38 so it stays apart from the ink core and reads on both shades.
    readonly property color reviewNextBestArrow: "#315f7c"
    // Each way on from a position with more than one (lila's variation
    // arrows): a mid grey, L* ~46, under the others and apart from both.
    readonly property color reviewVariationArrow: "#6f6c66"
    // Badge: a paper disc with an ink ring, its glyph in the paper mode's
    // judgment hue (each over 6:1 on the disc). The glyph carries the meaning.
    readonly property color reviewBadgePaper: "#fffdf7"
    readonly property color reviewBadgeRing: "#191817"
    readonly property color reviewBadgeInaccuracy: "#2a6487"
    readonly property color reviewBadgeMistake: "#8f5200"
    readonly property color reviewBadgeBlunder: "#a03030"
    readonly property int reviewBadgeRingWidth: 3
    // Smallest disc that holds a bold "??" at the 30 px caption size; on a
    // larger board the disc is this share of a square.
    readonly property int reviewBadgeMinSize: 52
    readonly property real reviewBadgeSquareShare: 0.46
    // Narrowest panel beside a landscape Review board: two 4.5-target move
    // pairs to a score-sheet line, and every navigation slot a touch target.
    readonly property int reviewSidePanelMinWidth: touchTarget * 9
    // How far the disc's centre sits inside the square's top-right corner,
    // as a share of the disc: the rest overhangs the neighbours, so the
    // piece under it keeps most of its outline (chessground centres it on
    // the corner). Never toward the coordinates, which sit top-left and
    // bottom-right.
    readonly property real reviewBadgeInset: 0.3
    // "Next ›" beside the judgment line under the board.
    readonly property int reviewNextJudgmentWidth: 120

    // --- swipe4 ---
    // Release-judged swipes (SwipeGesture.js): west/east turns a pager's
    // page, a diagonal refreshes the window. A press this close to a screen
    // edge belongs to AppLoad and the system (Oxide leaves them 100 px).
    readonly property int swipeEdgeMargin: 100
    // Least travel: across for a page swipe, on both axes for a diagonal.
    // About 1.8 cm at 229 PPI: far past a tap's jitter (boardDragThreshold)
    // and taller than a list row, so no tap or row press reads as a swipe.
    readonly property int swipeMinDistance: 160
    // A page swipe travels more than this many times as far across as down;
    // a diagonal stays within it on both axes.
    readonly property real swipeDirectionRatio: 2
    // From this many pages the page bar adds « and » for the first and last
    // page, as KOReader's menus do for long lists.
    readonly property int pagerJumpMinPages: 5
}

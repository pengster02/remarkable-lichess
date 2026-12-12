#!/usr/bin/env python3
"""Build frontend/assets/fonts/AppIconGlyphs.ttf from Material Symbols Rounded.

The app's icons are glyphs of one tiny bundled font, rendered by QML `Text`
(frontend/ui/Icon.qml): monochrome, any size, no image scaling. This script
turns Google's variable Material Symbols Rounded font (Apache-2.0) into that
font, so the subset can be rebuilt or extended reproducibly:

  1. instance the variable font at FILL 0, GRAD 0, opsz 24, wght 400 -- the
     master drawn on the 24-unit grid, so at 48 px every grid line lands on a
     whole pixel and strokes are exactly 4 px (3 px at 36 px);
  2. take the FILL 1 outline for the few glyphs that read better solid
     (the resign flag, the status dot);
  3. keep only the glyphs in ICONS, drop ligatures and hinting programs;
  4. set the em box as the line box (ascent 960, descent 0), so a Text of
     pixelSize S is exactly S tall and the glyph fills it;
  5. rename the family to "AppIconGlyphs" and record the changes, as the
     Apache License asks of modified files.

Usage (needs `pip install fonttools`):

  curl -L -o MaterialSymbolsRounded.ttf \\
    'https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsRounded%5BFILL%2CGRAD%2Copsz%2Cwght%5D.ttf'
  python3 scripts/build-icon-font.py MaterialSymbolsRounded.ttf

Adding an icon: append (app name, Material name, codepoint, filled) to ICONS,
rebuild, and add the same name and codepoint to Icon.qml's `codepoints`.
"""

import argparse
import pathlib
import sys

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_OUTPUT = ROOT / "frontend" / "assets" / "fonts" / "AppIconGlyphs.ttf"
FAMILY = "AppIconGlyphs"

# (app name, Material Symbols name, codepoint, use the FILL 1 outline)
ICONS = [
    # Navigation: back/forward double as previous/next and the row chevron.
    ("back", "chevron_left", 0xE5CB, False),
    ("forward", "chevron_right", 0xE5CC, False),
    ("first", "first_page", 0xE5DC, False),
    ("last", "last_page", 0xE5DD, False),
    # Page jumps in pagers: distinct from first/last move on the board strip.
    ("firstPage", "keyboard_double_arrow_left", 0xEAC3, False),
    ("lastPage", "keyboard_double_arrow_right", 0xEAC9, False),
    ("expand", "expand_more", 0xE5CF, False),
    ("menu", "menu", 0xE5D2, False),
    ("more", "more_vert", 0xE5D4, False),
    # Board and game actions.
    ("flip", "swap_vert", 0xE8D5, False),
    ("takeback", "undo", 0xE166, False),
    ("draw", "handshake", 0xEBCB, False),
    ("resign", "flag", 0xF0C6, True),
    ("berserk", "bolt", 0xEA0B, False),
    ("explore", "explore", 0xE87A, False),
    ("lines", "account_tree", 0xE97A, False),
    ("annotate", "edit", 0xF097, False),
    ("share", "ios_share", 0xE6B8, False),
    # State.
    ("check", "check", 0xE5CA, False),
    ("close", "close", 0xE5CD, False),
    ("refresh", "refresh", 0xE5D5, False),
    ("dot", "circle", 0xEF4A, True),
    ("ring", "radio_button_unchecked", 0xE836, False),
    ("offline", "wifi_off", 0xE648, False),
    # Destinations.
    ("add", "add", 0xE145, False),
    ("home", "home", 0xE9B2, False),
    ("history", "history", 0xE8B3, False),
    ("settings", "settings", 0xE8B8, False),
    ("logout", "logout", 0xE9BA, False),
]

AXES = {"GRAD": 0, "opsz": 24, "wght": 400}


def instance(path, fill):
    return instancer.instantiateVariableFont(TTFont(path), dict(AXES, FILL=fill))


def build(source, output):
    outlined = instance(source, 0)
    filled = instance(source, 1)
    cmap = outlined.getBestCmap()
    for app_name, material_name, codepoint, _ in ICONS:
        if cmap.get(codepoint) != material_name:
            sys.exit(f"{app_name}: U+{codepoint:04X} is {cmap.get(codepoint)!r}, not {material_name!r}")

    # Same glyph order in both instances, so outlines swap by name.
    for _, material_name, _, solid in ICONS:
        if solid:
            outlined["glyf"][material_name] = filled["glyf"][material_name]
            outlined["hmtx"][material_name] = filled["hmtx"][material_name]

    options = subset.Options()
    options.layout_features = []
    options.hinting = False
    options.name_IDs = [0]
    options.name_languages = [0x409]
    options.notdef_outline = True
    options.glyph_names = True
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=[codepoint for _, _, codepoint, _ in ICONS])
    subsetter.subset(outlined)
    font = outlined
    # Codepoints only: no ligature table, and no axis labels left to name.
    for tag in ("GSUB", "GPOS", "GDEF", "STAT"):
        if tag in font:
            del font[tag]

    # The 960-unit em is the icon box: no space above or below it.
    glyf = font["glyf"]
    for name in font.getGlyphOrder():
        glyph = glyf[name]
        if glyph.numberOfContours and (glyph.yMin < 0 or glyph.yMax > 960):
            print(f"warning: {name} leaves the em box ({glyph.yMin}..{glyph.yMax})")
    hhea, os2 = font["hhea"], font["OS/2"]
    hhea.ascent, hhea.descent, hhea.lineGap = 960, 0, 0
    os2.sTypoAscender, os2.sTypoDescender, os2.sTypoLineGap = 960, 0, 0
    os2.usWinAscent, os2.usWinDescent = 960, 0
    os2.fsSelection |= 1 << 7  # USE_TYPO_METRICS
    os2.usWeightClass = 400

    solid = [material_name for _, material_name, _, filled_glyph in ICONS if filled_glyph]
    name = font["name"]
    copyright_notice = name.getDebugName(0) or "Copyright Google LLC."
    version = font["head"].fontRevision
    records = {
        0: copyright_notice,
        1: FAMILY,
        2: "Regular",
        3: f"{version:.3f};{FAMILY}-Regular",
        4: f"{FAMILY} Regular",
        5: f"Version {version:.3f}",
        6: f"{FAMILY}-Regular",
        10: ("Modified subset of Material Symbols Rounded by Google: instanced at "
             f"FILL 0 ({' and '.join(solid)} at FILL 1), GRAD 0, opsz 24, wght 400; "
             f"{len(ICONS)} glyphs; ligatures and hinting removed; em-box line metrics; renamed."),
        13: "Licensed under the Apache License, Version 2.0.",
        14: "https://www.apache.org/licenses/LICENSE-2.0",
    }
    name.names = []
    for name_id, value in records.items():
        name.setName(value, name_id, 3, 1, 0x409)

    output.parent.mkdir(parents=True, exist_ok=True)
    # Keep the source timestamp so a rebuild from the same source is byte-identical.
    font.recalcTimestamp = False
    font.save(output)
    print(f"wrote {output} ({output.stat().st_size} bytes, {len(font.getGlyphOrder())} glyphs)")
    for app_name, material_name, codepoint, solid in ICONS:
        print(f'    "{app_name}": "\\u{codepoint:04x}",  // {material_name}{" (filled)" if solid else ""}')


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source", type=pathlib.Path, help="MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf")
    parser.add_argument("-o", "--output", type=pathlib.Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    build(args.source, args.output)


if __name__ == "__main__":
    main()

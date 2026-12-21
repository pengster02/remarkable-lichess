"""The bundled fonts draw what the app shows, on a tablet with no other fonts.

The tablet has no Inter of its own, and its firmware fonts may not cover a
script, so a character missing from the bundled subset draws in another face
or as a box there. A host with Inter installed hides the gap (Qt falls back
to the system Inter, same family name), so the QML suite cannot see it: this
reads the fonts' character maps instead.
"""

import glob
import os
import re
import struct
import unittest
import unicodedata

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
FONTS = os.path.join(ROOT, "frontend", "assets", "fonts")


def character_map(path):
    """The code points a TrueType/OpenType font maps, from its cmap table."""
    data = open(path, "rb").read()
    tables = struct.unpack(">H", data[4:6])[0]
    cmap = None
    for i in range(tables):
        tag, _, offset, _ = struct.unpack(">4sIII", data[12 + 16 * i:28 + 16 * i])
        if tag == b"cmap":
            cmap = offset
    if cmap is None:
        raise ValueError("no cmap table in " + path)
    subtables = struct.unpack(">H", data[cmap + 2:cmap + 4])[0]
    found = {}
    for i in range(subtables):
        platform, encoding, offset = struct.unpack(">HHI", data[cmap + 4 + 8 * i:cmap + 12 + 8 * i])
        found[(platform, encoding)] = cmap + offset
    points = set()
    if (3, 10) in found or (0, 4) in found:
        at = found.get((3, 10), found.get((0, 4)))
        assert struct.unpack(">H", data[at:at + 2])[0] == 12
        groups = struct.unpack(">I", data[at + 12:at + 16])[0]
        for g in range(groups):
            start, end, glyph = struct.unpack(">III", data[at + 16 + 12 * g:at + 28 + 12 * g])
            points.update(c for c in range(start, end + 1) if glyph + c - start)
        return points
    at = found.get((3, 1), found.get((0, 3)))
    assert at is not None and struct.unpack(">H", data[at:at + 2])[0] == 4
    segments = struct.unpack(">H", data[at + 6:at + 8])[0] // 2
    ends = struct.unpack(">%dH" % segments, data[at + 14:at + 14 + 2 * segments])
    base = at + 16 + 2 * segments
    starts = struct.unpack(">%dH" % segments, data[base:base + 2 * segments])
    deltas = struct.unpack(">%dh" % segments, data[base + 2 * segments:base + 4 * segments])
    range_at = base + 4 * segments
    offsets = struct.unpack(">%dH" % segments, data[range_at:range_at + 2 * segments])
    for s in range(segments):
        for c in range(starts[s], ends[s] + 1):
            if c == 0xFFFF:
                continue
            if offsets[s] == 0:
                glyph = (c + deltas[s]) & 0xFFFF
            else:
                where = range_at + 2 * s + offsets[s] + 2 * (c - starts[s])
                glyph = struct.unpack(">H", data[where:where + 2])[0]
                glyph = (glyph + deltas[s]) & 0xFFFF if glyph else 0
            if glyph:
                points.add(c)
    return points


def ui_string_characters():
    """Non-ASCII characters in the frontend's string literals, by file."""
    found = {}
    files = glob.glob(os.path.join(ROOT, "frontend", "ui", "*.qml")) + \
        glob.glob(os.path.join(ROOT, "frontend", "ui", "*.js"))
    for path in files:
        for line in open(path, encoding="utf-8"):
            if line.strip().startswith(("//", "*", "/*")):
                continue
            line = re.sub(r"(^|\s)//\s.*$", "", line)
            for literal in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', line):
                text = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m.group(1), 16)), literal.group(1))
                for c in text:
                    if ord(c) > 0x7E:
                        found.setdefault(c, set()).add(os.path.basename(path))
    return found


class BundledFontsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.faces = {name: character_map(os.path.join(FONTS, name))
                     for name in ("Inter-Regular.otf", "Inter-Bold.otf")}
        cls.icons = character_map(os.path.join(FONTS, "AppIconGlyphs.ttf"))
        cls.icon_source = open(os.path.join(ROOT, "frontend", "ui", "Icon.qml"), encoding="utf-8").read()

    def assertFacesCover(self, text):
        for name, points in self.faces.items():
            missing = sorted({c for c in text if not c.isspace() and ord(c) not in points})
            self.assertEqual(missing, [], "%s lacks %s" % (name, " ".join("U+%04X" % ord(c) for c in missing)))

    # An opponent's chat line is the one text other people write. Lichess's
    # largest communities after English write these scripts.
    def test_chatScriptsDrawInInter(self):
        self.assertFacesCover("абвгдеёжзийклмнопрстуфхцчшщъыьэюя" "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ")
        self.assertFacesCover("ґєіїўҐЄІЇЎђјљњћџЂЈЉЊЋЏ")
        self.assertFacesCover("αβγδεζηθικλμνξοπρσςτυφχψω" "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ" "άέήίόύώΆΈΉΊΌΎΏϊϋ")
        self.assertFacesCover("ăâđêôơưĂÂĐÊÔƠƯ" "ạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ")
        self.assertFacesCover("ąćęłńóśźżĄĆĘŁŃÓŚŹŻ" "çğışöüÇĞİŞÖÜ" "äöüßÄÖÜ" "áčďéěíňřšťúůýž" "őűŐŰ")

    # The app's own words and symbols never fall back to a firmware face.
    # Icon.qml's Unicode fallbacks show only if the icon font fails to load,
    # and invisible format characters draw nothing.
    def test_everyUiStringCharacterDrawsInInter(self):
        fallbacks = self.icon_source[self.icon_source.index("fallbacks"):]
        fallbacks = fallbacks[:fallbacks.index("function ")]
        shown = {c: files for c, files in ui_string_characters().items()
                 if not 0xE000 <= ord(c) <= 0xF8FF and c not in fallbacks
                 and unicodedata.category(c) != "Cf"}
        self.assertGreater(len(shown), 5)
        self.assertFacesCover("".join(shown))

    def test_everyIconGlyphIsInTheIconFont(self):
        names = self.icon_source[self.icon_source.index("codepoints"):self.icon_source.index("fallbacks")]
        glyphs = {c for c in names if 0xE000 <= ord(c) <= 0xF8FF}
        self.assertGreater(len(glyphs), 20)
        missing = sorted("U+%04X" % ord(c) for c in glyphs if ord(c) not in self.icons)
        self.assertEqual(missing, [])


if __name__ == "__main__":
    unittest.main()

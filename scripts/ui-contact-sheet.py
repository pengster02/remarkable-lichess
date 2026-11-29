#!/usr/bin/env python3
"""Tile ui-screenshots/*.png into labelled contact sheets for quick review."""
import glob
import os
import sys

from PIL import Image, ImageDraw

src = sys.argv[1] if len(sys.argv) > 1 else "ui-screenshots"
cols = int(os.environ.get("SHEET_COLS", "4"))
scale = float(os.environ.get("SHEET_SCALE", "0.36"))
per_sheet = int(os.environ.get("SHEET_PER", "8"))
files = sorted(f for f in glob.glob(os.path.join(src, "*.png")) if "sheet-" not in os.path.basename(f))
if not files:
    sys.exit("no screenshots in " + src)
first = Image.open(files[0])
tw, th = int(first.width * scale), int(first.height * scale)
label_h = 26
for sheet_index in range(0, len(files), per_sheet):
    chunk = files[sheet_index:sheet_index + per_sheet]
    rows = (len(chunk) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (tw + 8) + 8, rows * (th + label_h + 8) + 8), "#808080")
    draw = ImageDraw.Draw(sheet)
    for i, path in enumerate(chunk):
        x = 8 + (i % cols) * (tw + 8)
        y = 8 + (i // cols) * (th + label_h + 8)
        draw.text((x + 2, y + 4), os.path.basename(path)[:-4], fill="white")
        sheet.paste(Image.open(path).convert("RGB").resize((tw, th)), (x, y + label_h))
    out = os.path.join(src, "sheet-%02d.png" % (sheet_index // per_sheet))
    sheet.save(out)
    print(out)

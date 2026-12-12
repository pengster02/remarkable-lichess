#!/bin/sh
# Render every screen offscreen at the Paper Pro Move's 954x1696 canvas and
# write PNGs plus contact sheets to ui-screenshots/ (gitignored).
#
# Needs Qt 6 QML tooling (qmltestrunner) and Python 3 with Pillow for the
# contact sheets. Inside the local emulator container both are available.
# Extra capture files: frontend/screenshots/tst_capture_*.qml are picked up too.
# Pass a capture function filter as $1, e.g. "CaptureScreens::test_05_live".
set -eu
cd "$(dirname "$0")/.."
QMLTESTRUNNER="${QMLTESTRUNNER:-/usr/lib/qt6/bin/qmltestrunner}"
OUT="${OUT:-ui-screenshots}"
rm -rf "$OUT"
mkdir -p "$OUT"
QT_QPA_PLATFORM="${QT_QPA_PLATFORM:-offscreen}" "$QMLTESTRUNNER" \
    -input frontend/screenshots -import frontend/ui -import frontend/tests/imports \
    ${1:+"$1"} 2>&1 | grep -v '^PASS' || true
if python3 -c 'import PIL' 2>/dev/null; then
    python3 scripts/ui-contact-sheet.py "$OUT"
fi
ls "$OUT"

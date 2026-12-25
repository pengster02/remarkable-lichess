#!/usr/bin/env bash
# Run the QML tests under another Qt release than the system's 6.4: the
# tablet's Qt is newer, and newer releases lay out and deliver touches
# differently (see "Newer Qt" in docs/DEVELOPER_HANDOFF.md). Qt's libraries,
# QML modules and plugins come from the PySide6-Essentials wheel for that
# release, and a three-line qmltestrunner is built against them.
#
#   scripts/newer-qt-tests.sh 6.12.1
#   scripts/newer-qt-tests.sh 6.9.3 -input frontend/tests/tst_seek_screen.qml
#
# Arguments after the version go to the runner (default: the whole suite).
# WORK (default /tmp/qt-wheel-VERSION) keeps the wheel and the runner, and
# WORK/run, the runner with that Qt's plugins and modules, for
# QMLTESTRUNNER=WORK/run scripts/qml-tests.sh.
# Needs python3 with pip, a C++ compiler and network access to PyPI once.
set -euo pipefail

version=${1:?usage: scripts/newer-qt-tests.sh QT_VERSION [qmltestrunner arguments]}
shift
repo=$(cd "$(dirname "$0")/.." && pwd)
work=${WORK:-/tmp/qt-wheel-$version}
qt=$work/wheel/PySide6/Qt

if [ ! -x "$work/qmltestrunner" ]; then
    mkdir -p "$work/dl" "$work/wheel"
    # The wheel's Qt libraries do not depend on Python, but pip refuses a
    # release whose Requires-Python leaves this interpreter out (6.6.0 to
    # 6.8.0 stop below 3.13, 6.4 and 6.5 below 3.12, 6.3 below 3.11): ask
    # for it as an older Python's wheel then.
    fetched=
    for python in "" 3.12 3.11 3.10; do
        if python3 -m pip download --quiet --no-deps --only-binary=:all: \
            ${python:+--python-version "$python"} \
            --dest "$work/dl" "PySide6-Essentials==$version" 2>"$work/pip.log"; then
            fetched=yes
            break
        fi
    done
    if [ -z "$fetched" ]; then cat "$work/pip.log" >&2; exit 1; fi
    python3 -m zipfile -e "$work"/dl/*.whl "$work/wheel"
    # Qt's own runner is QUICK_TEST_MAIN(qmltestrunner); the wheel has no
    # headers, so declare the one function it calls.
    cat > "$work/runner.cpp" <<'EOF'
int quick_test_main(int argc, char **argv, const char *name, const char *sourceDir);
int main(int argc, char **argv) { return quick_test_main(argc, argv, "qmltestrunner", nullptr); }
EOF
    "${CXX:-c++}" -o "$work/qmltestrunner" "$work/runner.cpp" \
        "$qt/lib/libQt6QuickTest.so.6" -Wl,-rpath,"$qt/lib"
fi

cat > "$work/run" <<EOF
#!/bin/sh
QT_PLUGIN_PATH='$qt/plugins' QML_IMPORT_PATH='$qt/qml' exec '$work/qmltestrunner' "\$@"
EOF
chmod +x "$work/run"

if [ $# -eq 0 ]; then set -- -input frontend/tests; fi
cd "$repo"
QT_QPA_PLATFORM=offscreen LANG=C.UTF-8 \
    exec "$work/run" "$@" -import frontend/ui -import frontend/tests/imports

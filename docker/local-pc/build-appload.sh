#!/usr/bin/env bash
# Builds the AppLoad PC emulator from a copy of its sources.
#
# Usage: build-appload.sh APPLOAD_SRC SOURCE_COPY BUILD_DIR
# XOVI_REPO must name the xovi checkout, as AppLoad's qmake project expects.
#
# The image ships Ubuntu 24.04's Qt 6.4. Current AppLoad calls
# QQuickItem::setFocusPolicy, which Qt 6.7 added, and its launcher walks a
# QML list property with for...of, which Qt 6.4 cannot iterate (launching an
# app by name then stops on a TypeError). Both lines are made safe for every
# Qt version in the copy, so the host checkout is never edited. Each edit
# applies only while the original line is there.
set -euo pipefail

APPLOAD_SRC="$1"
SOURCE_COPY="$2"
BUILD_DIR="$3"
: "${XOVI_REPO:?set XOVI_REPO to the xovi checkout}"

mkdir -p "${SOURCE_COPY}" "${BUILD_DIR}"
# An update-only copy keeps timestamps, so later builds stay incremental and
# an edited file stays edited until upstream changes it again.
cp -a -u "${APPLOAD_SRC}/." "${SOURCE_COPY}/"

FB_CONTROLLER="${SOURCE_COPY}/src/qtfb/FBController.h"
if grep -q ' setFocusPolicy(Qt::StrongFocus); }' "${FB_CONTROLLER}"; then
  sed -i 's/ setFocusPolicy(Qt::StrongFocus); }/\n#if QT_VERSION >= QT_VERSION_CHECK(6, 7, 0)\n        setFocusPolicy(Qt::StrongFocus);\n#endif\n    }/' \
    "${FB_CONTROLLER}"
fi
LAUNCHER="${SOURCE_COPY}/resources/qml/appload.qml"
if grep -q 'for(let i of library.applications) {' "${LAUNCHER}"; then
  sed -i 's/for(let i of library.applications) {/for(let n = 0; n < library.applications.length; n++) { const i = library.applications[n];/' \
    "${LAUNCHER}"
fi

cd "${BUILD_DIR}"
# An out-of-tree build keeps the copy free of build output.
qmake6 "${SOURCE_COPY}/appload.pro"
make -j"$(nproc)"
test -x "${BUILD_DIR}/appload"

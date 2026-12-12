.pragma library

// One-shot flashing refreshes: KOReader's `flashui`, asked for when a large
// overlay opens or closes (AppDialog). A flash is a short-lived
// EinkRefreshArea (default method Content) over the changed region, placed
// on top of its host so it wins over the controls' own UI areas, and
// removed after `lifetime` ms: long enough for the frame that shows or
// removes the overlay, short enough that the next tap refreshes Fast.
//
// The areas are created from this library on purpose. Objects created from
// an overlay's own context stop running their timers once that context is
// destroyed (a Loader closing the overlay), so the area for a close would
// stay forever. Library-created objects live in the engine's root context.

var areaComponent = null
var requestCount = 0

function flash(host, rect, lifetime) {
    if (!host || !rect || rect.width <= 0 || rect.height <= 0) return null
    if (areaComponent === null) areaComponent = Qt.createComponent("EinkRefreshArea.qml")
    // 1 is Component.Ready; component enums are not in scope in a library.
    if (areaComponent.status !== 1) {
        console.warn("EinkFlash: " + areaComponent.errorString())
        return null
    }
    var area = areaComponent.createObject(host, {
        objectName: "overlayFlashRefresh",
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        z: 1000000
    })
    if (!area) return null
    requestCount++
    var timer = Qt.createQmlObject("import QtQml 2.0; Timer { running: true; interval: " +
        Math.max(1, Math.round(lifetime)) + " }", area, "EinkFlash.js")
    timer.triggered.connect(function() { area.destroy() })
    return area
}

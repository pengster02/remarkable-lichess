.pragma library

// Read-only UI checks over a live Qt Quick item tree. Driven by
// tst_audit.qml (run it with scripts/ui-audit.sh; see docs/ui-audit.md).
// Everything here is duck-typed on properties rather than on objectNames or
// file names, so the checks survive screens being redesigned.

var CHECKS = {
    "off-canvas":     {rank: 1,  title: "Drawn outside the canvas"},
    "text-collision": {rank: 2,  title: "Text drawn over other text"},
    "covered-target": {rank: 3,  title: "Touch target hidden under another target"},
    "overlap":        {rank: 4,  title: "Overlapping touch targets"},
    "eink-rule":      {rank: 5,  title: "Breaks a handoff e-ink rule (kinetic scroll, Qt Popup, animation)"},
    "small-target":   {rank: 6,  title: "Touch target smaller than Theme.touchTarget"},
    "clipped-target": {rank: 7,  title: "Touch target cut by a page/viewport edge (sliver stays tappable)"},
    "page-overlap":   {rank: 8,  title: "Consecutive pages repeat or skip content"},
    "contrast":       {rank: 9,  title: "Text contrast below WCAG AA"},
    "small-font":     {rank: 10, title: "Text smaller than Theme.fontSmall"},
    "clipped-text":   {rank: 11, title: "Text cut off by a clipping container"},
    "overflow":       {rank: 12, title: "Text overflows its own width or its container"},
    "truncated":      {rank: 13, title: "Text elided / truncated"}
}

// Qt enum values (QML type namespaces are not reachable from a library).
var ALIGN_RIGHT = 2, ALIGN_HCENTER = 4, ALIGN_BOTTOM = 0x40, ALIGN_VCENTER = 0x80
var ELIDE_NONE = 3

// ---------------------------------------------------------------- geometry

function intersect(a, b) {
    if (!a) return b
    if (!b) return a
    var x = Math.max(a.x, b.x), y = Math.max(a.y, b.y)
    var r = Math.min(a.x + a.w, b.x + b.w), btm = Math.min(a.y + a.h, b.y + b.h)
    return {x: x, y: y, w: Math.max(0, r - x), h: Math.max(0, btm - y)}
}

function area(r) { return r ? Math.max(0, r.w) * Math.max(0, r.h) : 0 }

function center(r) { return {x: r.x + r.w / 2, y: r.y + r.h / 2} }

function containsPoint(r, p) {
    return p.x >= r.x && p.x <= r.x + r.w && p.y >= r.y && p.y <= r.y + r.h
}

function containsRect(outer, inner, slack) {
    var s = slack || 0.5
    return inner.x >= outer.x - s && inner.y >= outer.y - s &&
        inner.x + inner.w <= outer.x + outer.w + s && inner.y + inner.h <= outer.y + outer.h + s
}

function fmtRect(r) {
    return Math.round(r.x) + "," + Math.round(r.y) + " " + Math.round(r.w) + "x" + Math.round(r.h)
}

function roundRect(r) {
    return {x: Math.round(r.x), y: Math.round(r.y), w: Math.round(r.w), h: Math.round(r.h)}
}

// ------------------------------------------------------------------ colors

function channel(v) {
    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
}

// rgb: [r, g, b] in 0..255
function luminance(rgb) {
    return 0.2126 * channel(rgb[0] / 255) + 0.7152 * channel(rgb[1] / 255) + 0.0722 * channel(rgb[2] / 255)
}

function contrastRatio(a, b) {
    var la = luminance(a), lb = luminance(b)
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05)
}

function hex(rgb) {
    function two(v) { var s = Math.round(v).toString(16); return s.length < 2 ? "0" + s : s }
    return "#" + two(rgb[0]) + two(rgb[1]) + two(rgb[2])
}

function rgbOf(color) {
    return [Math.round(color.r * 255), Math.round(color.g * 255), Math.round(color.b * 255)]
}

function blend(fg, alpha, bg) {
    return [fg[0] * alpha + bg[0] * (1 - alpha), fg[1] * alpha + bg[1] * (1 - alpha),
            fg[2] * alpha + bg[2] * (1 - alpha)]
}

function distance(a, b) {
    var dr = a[0] - b[0], dg = a[1] - b[1], db = a[2] - b[2]
    return Math.sqrt(dr * dr + dg * dg + db * db)
}

// ------------------------------------------------------------ item typing

// "AppButton_QMLTYPE_12(0x..)" -> AppButton (custom); "QQuickText(0x..)" -> Text.
function typeInfo(obj) {
    var s = String(obj)
    var m = /^([A-Za-z0-9_]+)\(/.exec(s)
    var cls = m ? m[1] : s
    var custom = /^(.+?)_QMLTYPE_\d+/.exec(cls)
    if (custom) return {name: custom[1], custom: true}
    cls = cls.replace(/(_QML_\d+)+$/, "")
    return {name: cls.replace(/^QQuick/, ""), custom: false}
}

function has(item, prop) {
    try { return item[prop] !== undefined } catch (e) { return false }
}

function basename(url) {
    var s = String(url || "")
    var slash = s.lastIndexOf("/")
    return slash >= 0 ? s.slice(slash + 1) : s
}

function cleanText(s) {
    return String(s === undefined || s === null ? "" : s)
        .replace(/<[^>]*>/g, "").replace(/&nbsp;/g, " ").replace(/\s+/g, " ").trim()
}

function shortText(s, n) {
    var t = cleanText(s)
    var max = n || 42
    return t.length > max ? t.slice(0, max - 1) + "…" : t
}

// Non-visual children: tap handlers, and things the handoff rules out on
// e-ink (Qt Popup-family overlays, declared animations/behaviors).
function scanResources(node) {
    var res
    node.hasTap = false
    node.rules = []
    try { res = node.item.resources } catch (e) { return }
    if (!res || !res.length) return
    for (var i = 0; i < res.length; ++i) {
        var obj = res[i]
        var name = typeInfo(obj).name
        if (/TapHandler$/.test(name) && obj.enabled !== false) node.hasTap = true
        if (has(obj, "closePolicy") && has(obj, "modal"))
            node.rules.push("declares a Qt " + name + " (use an in-canvas AppDialog; Popup can land outside AppLoad's scaled canvas)")
        else if (/(Animation|Animator|Behavior|Transition)$/.test(name))
            node.rules.push("declares " + name + " (keep cosmetic animation out on e-ink)")
    }
}

function classify(node) {
    var it = node.item
    node.isText = has(it, "truncated") && has(it, "elide") && has(it, "lineCount") && typeof it.text === "string"
    node.isRect = !node.isText && has(it, "color") && has(it, "border") && has(it, "radius")
    node.isImage = has(it, "sourceSize") && has(it, "fillMode") && has(it, "status")
    node.isMouseArea = has(it, "acceptedButtons") && has(it, "pressAndHoldInterval")
    node.isButton = !node.isMouseArea && typeof it.clicked === "function" &&
        has(it, "checkable") && has(it, "pressed")
    node.isTextInput = has(it, "cursorPosition") && has(it, "echoMode")
    scanResources(node)
    if (has(it, "flickableDirection") && it.interactive === true &&
            (it.contentHeight > it.height + 1 || it.contentWidth > it.width + 1))
        node.rules.push("interactive (kinetic) " + node.type.name + " with " + Math.round(it.contentHeight) +
                        " px of content (use EinkPagedFlickable paging)")
    node.interactive = node.isMouseArea || node.isButton || node.isTextInput || node.hasTap
    node.enabled = it.enabled !== false
    node.acceptor = node.interactive && node.enabled
    node.isPager = typeof it.pageDown === "function" && typeof it.pageUp === "function" &&
        has(it, "pageCount") && has(it, "currentPage")
    var fillAlpha = 0
    if (node.isRect) {
        try { fillAlpha = it.color.a } catch (e) { fillAlpha = 0 }
    }
    node.fillAlpha = fillAlpha * node.opacity
    node.opaque = node.isRect && node.fillAlpha >= 0.9 && node.rect.w > 0 && node.rect.h > 0
    var borderWidth = 0
    if (node.isRect) {
        try { borderWidth = it.border.width } catch (e2) { borderWidth = 0 }
    }
    node.drawsBox = (node.isRect && (node.fillAlpha > 0.05 || borderWidth > 0)) || node.isButton || node.isTextInput
}

// --------------------------------------------------------------- the tree

// Pre-order walk in paint order (siblings sorted by z). For each node,
// nodes[node.index + 1 .. node.end - 1] are its descendants; every node after
// that range is painted later and is neither an ancestor nor a descendant.
function collect(root) {
    var nodes = []
    function visit(item, parent, clip, opacity) {
        if (!item || item.visible === false) return
        var op = opacity * (item.opacity === undefined ? 1 : item.opacity)
        if (op < 0.02) return
        var m = item.mapToItem(root, 0, 0, item.width, item.height)
        var rect = {x: m.x, y: m.y, w: m.width, h: m.height}
        var node = {
            index: nodes.length, item: item, parent: parent, rect: rect, clip: clip,
            vis: clip ? intersect(rect, clip) : rect, opacity: op, type: typeInfo(item), end: 0,
            depth: parent ? parent.depth + 1 : 0
        }
        classify(node)
        nodes.push(node)
        var childClip = item.clip ? intersect(clip, rect) : clip
        var kids = []
        var list = item.children
        for (var i = 0; i < list.length; ++i) kids.push({item: list[i], z: list[i].z || 0, i: i})
        kids.sort(function(a, b) { return (a.z - b.z) || (a.i - b.i) })
        for (var k = 0; k < kids.length; ++k) visit(kids[k].item, node, childClip, op)
        node.end = nodes.length
    }
    visit(root, null, null, 1)
    return nodes
}

function isDescendant(nodes, node, ofNode) {
    return node.index > ofNode.index && node.index < ofNode.end
}

// Hidden by an opaque fill painted later (a dialog panel, a sheet).
function visuallyCovered(nodes, node, rect) {
    var r = rect || node.vis
    if (area(r) <= 0) return null
    var c = center(r)
    for (var j = node.end; j < nodes.length; ++j) {
        var o = nodes[j]
        if (o.opaque && containsPoint(o.vis, c) && area(o.vis) >= area(r) * 0.5) return o
    }
    return null
}

// Unreachable because a modal-sized touch catcher was painted later.
function touchBlocked(nodes, node, canvasArea) {
    var c = center(node.vis)
    for (var j = node.end; j < nodes.length; ++j) {
        var o = nodes[j]
        if (o.acceptor && area(o.vis) >= canvasArea * 0.5 && containsPoint(o.vis, c)) return o
    }
    return null
}

// ------------------------------------------------------------- descriptions

function ownerPath(node) {
    var parts = []
    for (var p = node.parent; p; p = p.parent) {
        var name = null
        if (p.type.custom) name = p.type.name
        else if (p.type.name === "Loader" && p.item.source && String(p.item.source).length) name = basename(p.item.source)
        if (name && parts[parts.length - 1] !== name) parts.push(name)
    }
    if (!parts.length) return "main.qml"
    if (parts.length <= 3) return parts.join(" < ")
    return parts.slice(0, 2).join(" < ") + " < … < " + parts[parts.length - 1]
}

function selfName(node) {
    var name = node.type.name
    var obj = node.item.objectName
    return obj ? name + "#" + obj : name
}

function labelFor(nodes, node) {
    var it = node.item
    if (typeof it.text === "string" && cleanText(it.text)) return cleanText(it.text)
    if (typeof it.title === "string" && cleanText(it.title)) return cleanText(it.title)
    for (var i = node.index + 1; i < node.end; ++i) {
        if (nodes[i].isText && cleanText(nodes[i].item.text)) return cleanText(nodes[i].item.text)
    }
    var parent = node.parent
    if (parent) {
        for (var j = parent.index + 1; j < parent.end; ++j) {
            var t = nodes[j]
            if (t.isText && cleanText(t.item.text) && area(intersect(t.vis, node.vis)) > 0)
                return cleanText(t.item.text)
        }
    }
    if (typeof it.placeholderText === "string" && cleanText(it.placeholderText)) return cleanText(it.placeholderText)
    return ""
}

function describe(nodes, node) {
    var label = node.isText ? cleanText(node.item.text) : labelFor(nodes, node)
    return {
        label: label,
        what: selfName(node) + (label ? " \"" + shortText(label) + "\"" : ""),
        where: ownerPath(node)
    }
}

// -------------------------------------------------------------- text info

function paintedRect(node) {
    var it = node.item, r = node.rect
    var sx = it.width > 0 ? r.w / it.width : 1
    var sy = it.height > 0 ? r.h / it.height : 1
    var cw = it.contentWidth * sx, ch = it.contentHeight * sy
    var ha = has(it, "effectiveHorizontalAlignment") ? it.effectiveHorizontalAlignment : it.horizontalAlignment
    var va = it.verticalAlignment
    var x = r.x, y = r.y
    if (ha & ALIGN_RIGHT) x = r.x + r.w - cw
    else if (ha & ALIGN_HCENTER) x = r.x + (r.w - cw) / 2
    if (va & ALIGN_BOTTOM) y = r.y + r.h - ch
    else if (va & ALIGN_VCENTER) y = r.y + (r.h - ch) / 2
    return {x: x, y: y, w: cw, h: ch}
}

function fontPx(node) {
    var it = node.item
    var px = 0
    try {
        if (it.fontInfo && it.fontInfo.pixelSize > 0) px = it.fontInfo.pixelSize
    } catch (e) { px = 0 }
    if (!px) px = it.font.pixelSize > 0 ? it.font.pixelSize : it.font.pointSize * 96 / 72
    var scale = it.height > 0 ? node.rect.h / it.height : 1
    return px * scale
}

function isBold(node) {
    var it = node.item
    try {
        if (it.fontInfo && it.fontInfo.weight !== undefined) return it.fontInfo.weight >= 600
    } catch (e) {}
    return it.font.bold === true || it.font.weight >= 600
}

// Most common pixel color inside rect that is clearly not the text color.
function sampleBackdrop(image, rect, fg) {
    if (!image) return null
    var x0 = Math.max(0, Math.floor(rect.x)), y0 = Math.max(0, Math.floor(rect.y))
    var x1 = Math.min(image.width - 1, Math.ceil(rect.x + rect.w) - 1)
    var y1 = Math.min(image.height - 1, Math.ceil(rect.y + rect.h) - 1)
    if (x1 < x0 || y1 < y0) return null
    var cols = Math.max(1, Math.min(24, Math.floor((x1 - x0 + 1) / 3)))
    var rows = Math.max(1, Math.min(7, Math.floor((y1 - y0 + 1) / 4)))
    var hist = {}, best = null, bestCount = 0
    for (var r = 0; r < rows; ++r) {
        var y = Math.round(y0 + (r + 0.5) * (y1 - y0 + 1) / rows - 0.5)
        for (var c = 0; c < cols; ++c) {
            var x = Math.round(x0 + (c + 0.5) * (x1 - x0 + 1) / cols - 0.5)
            var p = image.pixel(x, y)
            var rgb = [Math.round(p.r * 255), Math.round(p.g * 255), Math.round(p.b * 255)]
            if (distance(rgb, fg) < 40) continue
            var key = rgb.join(",")
            var n = (hist[key] || 0) + 1
            hist[key] = n
            if (n > bestCount) { bestCount = n; best = rgb }
        }
    }
    return best
}

// Nearest opaque-ish fill painted before the text under its center.
function modelBackdrop(nodes, node) {
    var c = center(node.vis)
    for (var j = node.index - 1; j >= 0; --j) {
        var o = nodes[j]
        if (o.isRect && o.fillAlpha > 0.5 && containsPoint(o.vis, c)) return rgbOf(o.item.color)
    }
    return null
}

function nearestBox(node) {
    for (var p = node.parent; p; p = p.parent) {
        if (p.drawsBox && p.parent) return p
    }
    return null
}

// ------------------------------------------------------------------ checks

// opts: {touchTarget, fontSmall, largeText, boldLargeText, canvasW, canvasH}
// Returns {findings: [...], stats: {...}}.
function analyze(nodes, image, opts) {
    var W = opts.canvasW, H = opts.canvasH, canvasArea = W * H
    var canvas = {x: 0, y: 0, w: W, h: H}
    var findings = []
    var stats = {fonts: {}, targets: {}, squares: {}, pairs: {}, texts: 0, interactive: 0}

    function add(check, node, rect, detail, key, extra) {
        var d = describe(nodes, node)
        var f = {check: check, what: d.what, where: d.where, label: d.label, detail: detail,
                 rect: roundRect(rect), key: check + "|" + d.what + "|" + d.where + "|" + key}
        if (extra) for (var k in extra) f[k] = extra[k]
        findings.push(f)
    }

    // Pass 1: per-node visibility facts.
    var textNodes = [], targets = []
    for (var i = 0; i < nodes.length; ++i) {
        var n = nodes[i]
        if (n.type.custom && /Square$/.test(n.type.name) && area(n.vis) > 0 && !visuallyCovered(nodes, n)) {
            var sq = Math.round(Math.min(n.rect.w, n.rect.h))
            stats.squares[sq] = (stats.squares[sq] || 0) + 1
        }
        if (n.isText && cleanText(n.item.text) && area(n.vis) > 0) {
            n.painted = intersect(paintedRect(n), n.clip)
            if (area(n.painted) > 0 && !visuallyCovered(nodes, n, n.painted)) textNodes.push(n)
        }
        if (n.interactive && area(n.vis) > 0 && area(n.vis) < canvasArea * 0.5 &&
                !touchBlocked(nodes, n, canvasArea) && !visuallyCovered(nodes, n)) {
            targets.push(n)
        }
    }

    // Off-canvas: drawn things whose visible part leaves the canvas.
    var reported = {}
    for (var a = 0; a < nodes.length; ++a) {
        var o = nodes[a]
        if (!(o.drawsBox || o.isText || o.isImage) || area(o.vis) <= 0) continue
        var r = o.isText && o.painted ? o.painted : o.vis
        if (!o.isText && !o.isImage && !o.drawsBox) continue
        var out = Math.max(-r.x, -r.y, r.x + r.w - W, r.y + r.h - H)
        if (out <= 1) continue
        var skip = false
        for (var p = o.parent; p; p = p.parent) if (reported[p.index]) { skip = true; break }
        if (skip || (o.isText && textNodes.indexOf(o) < 0)) continue
        reported[o.index] = true
        add("off-canvas", o, r, "extends " + Math.round(out) + " px past the canvas edge", "")
    }

    // Handoff e-ink rules.
    for (var ri = 0; ri < nodes.length; ++ri) {
        var rn = nodes[ri]
        for (var rk = 0; rk < rn.rules.length; ++rk) add("eink-rule", rn, rn.vis, rn.rules[rk], rn.rules[rk])
    }

    // Text checks.
    for (var t = 0; t < textNodes.length; ++t) {
        var tn = textNodes[t], it = tn.item
        stats.texts++
        var px = fontPx(tn), bold = isBold(tn)
        var pxKey = Math.round(px) + (bold ? "b" : "")
        if (!stats.fonts[pxKey]) stats.fonts[pxKey] = {count: 0, sample: cleanText(it.text)}
        stats.fonts[pxKey].count++
        var full = paintedRect(tn)

        if (px < opts.fontSmall - 0.5) {
            add("small-font", tn, tn.painted, Math.round(px) + " px (min " + opts.fontSmall + ")", Math.round(px))
        }
        if (it.truncated === true) {
            add("truncated", tn, tn.painted, "elided to " + Math.round(tn.rect.w) + " px; full text \"" +
                shortText(it.text, 80) + "\"", Math.round(tn.rect.w))
        } else {
            // Horizontal only: a line box taller than the item is normal and
            // only matters when it leaves the container (checked below).
            var overW = it.contentWidth - it.width
            if (overW > 1.5 && it.width > 0) {
                add("overflow", tn, full, "content " + Math.round(it.contentWidth) + " px wide in a " +
                    Math.round(it.width) + " px box" + (it.elide === ELIDE_NONE ? " (no elide, no wrap)" : ""),
                    Math.round(overW))
            }
            var box = nearestBox(tn)
            if (box && !containsRect(box.rect, full, 1.5)) {
                var spill = Math.max(box.rect.x - full.x, box.rect.y - full.y,
                                     full.x + full.w - box.rect.x - box.rect.w,
                                     full.y + full.h - box.rect.y - box.rect.h)
                add("overflow", tn, full, "spills " + Math.round(spill) + " px outside its " +
                    box.type.name + " container", "box" + Math.round(spill))
            }
        }
        if (tn.clip) {
            var shown = area(intersect(full, tn.clip)) / Math.max(1, area(full))
            if (shown < 0.97 && shown > 0) {
                add("clipped-text", tn, tn.painted, Math.round(shown * 100) +
                    "% visible (cut by a clipping viewport/card)", Math.round(shown * 10))
            }
        }

        // Contrast against what is actually painted underneath.
        var fg = rgbOf(it.color)
        var alpha = it.color.a * tn.opacity
        var sampleRect = intersect(tn.painted, canvas)
        var bg = sampleBackdrop(image, sampleRect, fg) || modelBackdrop(nodes, tn)
        if (bg) {
            var eff = blend(fg, alpha, bg)
            var ratio = contrastRatio(eff, bg)
            var large = px >= opts.largeText - 0.5 || (bold && px >= opts.boldLargeText - 0.5)
            var need = large ? 3 : 4.5
            var pair = hex(eff) + " on " + hex(bg)
            if (!stats.pairs[pair]) stats.pairs[pair] = {ratio: ratio, count: 0, samples: [], minPx: px}
            var pr = stats.pairs[pair]
            pr.count++
            pr.minPx = Math.min(pr.minPx, px)
            if (pr.samples.length < 3 && pr.samples.indexOf(shortText(it.text, 24)) < 0) pr.samples.push(shortText(it.text, 24))
            var disabled = !tn.item.enabled
            if (disabled) pr.disabled = true
            if (!large) pr.small = true
            var detail = ratio.toFixed(2) + ":1 (needs " + need + ") " + pair + ", " + Math.round(px) + " px" +
                (bold ? " bold" : "")
            // Disabled controls are exempt in WCAG; the pair inventory still lists them.
            if (ratio < need - 0.005 && !disabled) {
                add("contrast", tn, tn.painted, detail, pair + Math.round(px), {ratio: ratio})
            }
        }
    }

    // Text drawn over other text.
    for (var u = 0; u < textNodes.length; ++u) {
        for (var v = u + 1; v < textNodes.length; ++v) {
            var tu = textNodes[u], tv = textNodes[v]
            if (isDescendant(nodes, tv, tu)) continue
            var ov = intersect(tu.painted, tv.painted)
            if (ov.w > 3 && ov.h > 3 && area(ov) > 0.08 * Math.min(area(tu.painted), area(tv.painted))) {
                add("text-collision", tv, ov, "overlaps \"" + shortText(tu.item.text, 30) + "\" by " +
                    Math.round(ov.w) + "x" + Math.round(ov.h) + " px", shortText(tu.item.text, 30))
            }
        }
    }

    // Touch targets.
    for (var g = 0; g < targets.length; ++g) {
        var tg = targets[g]
        stats.interactive++
        var hKey = Math.round(tg.vis.h)
        stats.targets[hKey] = (stats.targets[hKey] || 0) + 1
        var w = tg.rect.w, h = tg.rect.h
        if (w < opts.touchTarget - 0.5 || h < opts.touchTarget - 0.5) {
            add("small-target", tg, tg.vis, Math.round(w) + "x" + Math.round(h) + " px (min " + opts.touchTarget +
                ")" + (tg.enabled ? "" : ", disabled"), Math.round(w) + "x" + Math.round(h))
        }
        if (area(tg.vis) < area(tg.rect) * 0.97) {
            add("clipped-target", tg, tg.vis, "only " + Math.round(tg.vis.w) + "x" + Math.round(tg.vis.h) +
                " of " + Math.round(w) + "x" + Math.round(h) + " px shown", "")
        }
    }
    for (var x1 = 0; x1 < targets.length; ++x1) {
        var lo = targets[x1]
        if (!lo.acceptor) continue
        for (var x2 = x1 + 1; x2 < targets.length; ++x2) {
            var hi = targets[x2]
            if (!hi.acceptor || isDescendant(nodes, hi, lo)) continue
            var both = intersect(lo.vis, hi.vis)
            if (both.w <= 4 || both.h <= 4) continue
            if (containsRect(lo.vis, hi.vis, 1)) continue      // a small target on a larger catcher
            var dHi = describe(nodes, hi)
            if (containsRect(hi.vis, lo.vis, 1)) {
                add("covered-target", lo, lo.vis, "entirely under " + dHi.what + " (" + dHi.where +
                    "), which receives the taps", dHi.what)
            } else {
                add("overlap", lo, both, "overlaps " + dHi.what + " by " + Math.round(both.w) + "x" +
                    Math.round(both.h) + " px", dHi.what)
            }
        }
    }
    return {findings: findings, stats: stats}
}

function pagerNodes(nodes, canvasArea) {
    var out = []
    for (var i = 0; i < nodes.length; ++i) {
        var n = nodes[i]
        if (n.isPager && area(n.vis) > 0 && n.item.pageCount > 1 && !visuallyCovered(nodes, n) &&
                !touchBlocked(nodes, n, canvasArea)) out.push(n)
    }
    return out
}

// Share of the canvas that is near-black ink and that is saturated color,
// sampled every `step` px: a rough proxy for e-ink ghosting / color-dither cost.
function inkMetrics(image, step) {
    if (!image) return null
    var s = step || 8, dark = 0, colored = 0, total = 0
    for (var y = Math.floor(s / 2); y < image.height; y += s) {
        for (var x = Math.floor(s / 2); x < image.width; x += s) {
            var p = image.pixel(x, y)
            var mx = Math.max(p.r, p.g, p.b), mn = Math.min(p.r, p.g, p.b)
            if (luminance([p.r * 255, p.g * 255, p.b * 255]) < 0.05) dark++
            if (mx - mn > 0.22 && mx > 0.2) colored++
            total++
        }
    }
    return {dark: dark / total, colored: colored / total}
}

// --------------------------------------------------------------- reporting

// Merge one page's findings into the run-wide store, keyed per screen.
function addFinding(store, screen, stateId, f) {
    var key = screen + "|" + f.key
    var agg = store.findings[key]
    if (!agg) {
        agg = store.findings[key] = {check: f.check, screen: screen, what: f.what, where: f.where,
                                     detail: f.detail, ratio: f.ratio, states: [], occurrences: []}
    }
    if (agg.states.indexOf(stateId) < 0) agg.states.push(stateId)
    agg.occurrences.push({state: stateId, rect: f.rect})
}

// pages: {pageNumber: {y: contentY, h: visible viewport height, id: stateId}}
// for one pager; reports repeated or skipped content between neighbours.
// Overlaps up to one row (minRepeat, default 96 px) are deliberate context.
function mergePaging(store, screen, pages, pagerNode, minRepeat) {
    var d = {what: selfName(pagerNode), where: ownerPath(pagerNode)}
    var threshold = minRepeat || 96
    var numbers = Object.keys(pages).map(Number).sort(function(a, b) { return a - b })
    for (var i = 0; i + 1 < numbers.length; ++i) {
        var a = pages[numbers[i]], b = pages[numbers[i + 1]]
        if (numbers[i + 1] !== numbers[i] + 1) continue
        var overlap = a.y + a.h - b.y
        var detail = null, rect = null
        if (overlap > threshold) {
            detail = "page " + numbers[i + 1] + " repeats the last " + Math.round(overlap) + " px of page " +
                numbers[i] + " (" + Math.round(100 * overlap / Math.max(1, b.h)) + "% of the page)"
            rect = {x: pagerNode.vis.x, y: pagerNode.vis.y, w: pagerNode.vis.w, h: Math.min(overlap, b.h)}
        } else if (overlap < -4) {
            detail = "page " + numbers[i + 1] + " skips " + Math.round(-overlap) + " px after page " + numbers[i]
            rect = {x: pagerNode.vis.x, y: pagerNode.vis.y, w: pagerNode.vis.w, h: 8}
        }
        if (detail) {
            addFinding(store, screen, b.id, {check: "page-overlap", what: d.what, where: d.where, detail: detail,
                       rect: roundRect(rect), key: "page-overlap|" + d.what + "|" + d.where + "|" + numbers[i]})
        }
    }
}

function merge(store, screen, stateId, result) {
    for (var i = 0; i < result.findings.length; ++i) addFinding(store, screen, stateId, result.findings[i])
    var s = store.stats
    function bump(map, key, value) { map[key] = (map[key] || 0) + value }
    for (var px in result.stats.fonts) {
        if (!s.fonts[px]) s.fonts[px] = {count: 0, samples: []}
        s.fonts[px].count += result.stats.fonts[px].count
        var sample = shortText(result.stats.fonts[px].sample, 22)
        if (s.fonts[px].samples.length < 4 && s.fonts[px].samples.indexOf(sample) < 0) s.fonts[px].samples.push(sample)
    }
    for (var h in result.stats.targets) bump(s.targets, h, result.stats.targets[h])
    for (var pair in result.stats.pairs) {
        var src = result.stats.pairs[pair]
        if (!s.pairs[pair]) s.pairs[pair] = {ratio: src.ratio, count: 0, samples: [], minPx: src.minPx, screens: []}
        var dst = s.pairs[pair]
        dst.count += src.count
        if (src.small) dst.small = true
        if (src.disabled) dst.disabled = true
        dst.minPx = Math.min(dst.minPx, src.minPx)
        if (dst.screens.indexOf(screen) < 0) dst.screens.push(screen)
        for (var k = 0; k < src.samples.length && dst.samples.length < 4; ++k)
            if (dst.samples.indexOf(src.samples[k]) < 0) dst.samples.push(src.samples[k])
    }
    for (var sq in result.stats.squares) {
        if (!s.squares[screen]) s.squares[screen] = {}
        s.squares[screen][sq] = true
    }
}

function newStore() {
    return {findings: {}, states: [], skipped: [], screens: [],
            stats: {fonts: {}, targets: {}, pairs: {}, squares: {}}}
}

function sortedFindings(store) {
    var list = []
    for (var k in store.findings) list.push(store.findings[k])
    list.sort(function(a, b) {
        var sa = store.screens.indexOf(a.screen), sb = store.screens.indexOf(b.screen)
        if (sa !== sb) return sa - sb
        var ra = CHECKS[a.check].rank, rb = CHECKS[b.check].rank
        if (ra !== rb) return ra - rb
        if (a.ratio !== undefined && b.ratio !== undefined && a.ratio !== b.ratio) return a.ratio - b.ratio
        return b.occurrences.length - a.occurrences.length
    })
    for (var i = 0; i < list.length; ++i) {
        var id = String(i + 1)
        while (id.length < 3) id = "0" + id
        list[i].id = "F" + id
    }
    return list
}

function pad(s, n) {
    s = String(s)
    while (s.length < n) s += " "
    return s
}

function lpad(s, n) {
    s = String(s)
    while (s.length < n) s = " " + s
    return s
}

function formatReport(store, meta) {
    var lines = []
    var list = sortedFindings(store)
    var checkNames = Object.keys(CHECKS).sort(function(a, b) { return CHECKS[a].rank - CHECKS[b].rank })
    lines.push("UI AUDIT — remarkable-lichess — canvas " + meta.canvasW + "x" + meta.canvasH)
    lines.push("Thresholds: touch target >= " + meta.touchTarget + " px (Theme.touchTarget); text >= " +
               meta.fontSmall + " px (Theme.fontSmall); contrast AA 4.5:1, or 3:1 for text >= " +
               meta.largeText + " px or bold >= " + meta.boldLargeText + " px (AAA 7:1 / 4.5:1 in the color-pair inventory).")
    lines.push("Theme source: " + meta.themeSource + ". States audited: " + store.states.length +
               (store.skipped.length ? ", skipped: " + store.skipped.length : "") + ". Self-test: " +
               meta.selfTest + ".")
    lines.push("Contrast is measured against the rendered pixels under each text (mode color), so it")
    lines.push("covers images, siblings and overlays. Items hidden under an opaque overlay or behind a")
    lines.push("modal touch catcher are not audited in that state.")
    lines.push("")

    // Summary matrix.
    var head = pad("SCREEN", 14)
    var shortNames = {"off-canvas": "offcv", "text-collision": "txtcol", "covered-target": "covtgt",
                      "overlap": "ovlap", "eink-rule": "einkrl", "small-target": "smtgt", "clipped-target": "cuttgt", "page-overlap": "pgovl", "contrast": "contr",
                      "small-font": "smfont", "clipped-text": "cuttxt", "overflow": "ovflow", "truncated": "trunc"}
    for (var c = 0; c < checkNames.length; ++c) head += lpad(shortNames[checkNames[c]], 7)
    lines.push("SUMMARY (unique findings per screen; a finding can repeat across states/occurrences)")
    lines.push(head)
    var totals = {}
    for (var s = 0; s < store.screens.length; ++s) {
        var row = pad(store.screens[s], 14)
        for (var c2 = 0; c2 < checkNames.length; ++c2) {
            var n = 0
            for (var i = 0; i < list.length; ++i)
                if (list[i].screen === store.screens[s] && list[i].check === checkNames[c2]) n++
            totals[checkNames[c2]] = (totals[checkNames[c2]] || 0) + n
            row += lpad(n || ".", 7)
        }
        lines.push(row)
    }
    var tot = pad("TOTAL", 14)
    for (var c3 = 0; c3 < checkNames.length; ++c3) tot += lpad(totals[checkNames[c3]] || ".", 7)
    lines.push(tot)
    lines.push("Legend: " + checkNames.map(function(k) { return shortNames[k] + "=" + k }).join(", "))
    lines.push("")

    // Findings per screen.
    for (var s2 = 0; s2 < store.screens.length; ++s2) {
        var screen = store.screens[s2]
        var statesHere = store.states.filter(function(st) { return st.screen === screen })
        lines.push("=== " + screen + " — " + statesHere.map(function(st) { return st.id }).join(", "))
        var any = false
        var lastCheck = ""
        for (var j = 0; j < list.length; ++j) {
            var f = list[j]
            if (f.screen !== screen) continue
            any = true
            if (f.check !== lastCheck) {
                lines.push("  -- " + CHECKS[f.check].title)
                lastCheck = f.check
            }
            var occ = f.occurrences.length
            lines.push("  " + f.id + " " + f.what + " — " + f.detail)
            lines.push("       in " + f.where + " @ " + fmtRect(f.occurrences[0].rect) +
                       (occ > 1 ? " (" + occ + " occurrences)" : "") + "; seen: " + f.states.join(", "))
        }
        if (!any) lines.push("  (no findings)")
        lines.push("")
    }

    // Inventories that inform the design-system pass.
    lines.push("=== Inventory: text/background color pairs (all screens, lowest contrast first)")
    var pairs = Object.keys(store.stats.pairs).map(function(k) {
        var p = store.stats.pairs[k]; p.pair = k; return p
    }).sort(function(a, b) { return a.ratio - b.ratio })
    lines.push("  Status: AA = passes for every size used; AA-large = passes only for large/bold text;")
    lines.push("  FAIL = below 3:1. AAA (7:1 normal / 4.5:1 large) is the safer target on a color e-ink panel,")
    lines.push("  whose real contrast is well below these sRGB numbers.")
    for (var q = 0; q < pairs.length; ++q) {
        var pp = pairs[q]
        var status = pp.ratio < 3 ? "FAIL" : pp.ratio < 4.5 ? (pp.small ? "AA-large" : "AA") :
            pp.ratio < 7 ? "AA" : "AAA"
        lines.push("  " + lpad(pp.ratio.toFixed(2), 6) + ":1 " + pad(status, 9) + pad(pp.pair, 20) + lpad(pp.count, 4) +
                   " texts, min " + Math.round(pp.minPx) + " px" + (pp.disabled ? " (incl. disabled)" : "") +
                   " — e.g. " + pp.samples.map(function(x) {
                       return "\"" + x + "\"" }).join(", ") + " [" + pp.screens.join(", ") + "]")
    }
    lines.push("")
    lines.push("=== Inventory: rendered font sizes (px, b = bold) across all audited states")
    var fonts = Object.keys(store.stats.fonts).sort(function(a, b) {
        return parseInt(a, 10) - parseInt(b, 10) || (a < b ? -1 : 1) })
    for (var fz = 0; fz < fonts.length; ++fz) {
        var fe = store.stats.fonts[fonts[fz]]
        lines.push("  " + lpad(fonts[fz], 5) + " ×" + lpad(fe.count, 4) + "  e.g. " +
                   fe.samples.map(function(x) { return "\"" + x + "\"" }).join(", "))
    }
    lines.push("")
    lines.push("=== Inventory: touch-target heights (px) across all audited states")
    var heights = Object.keys(store.stats.targets).sort(function(a, b) { return a - b })
    lines.push("  " + heights.map(function(h) { return h + "px ×" + store.stats.targets[h] }).join(", "))
    lines.push("")
    var sqScreens = Object.keys(store.stats.squares)
    if (sqScreens.length) {
        lines.push("=== Inventory: board square sizes (px; board input is one MouseArea, so squares are the real targets)")
        for (var b = 0; b < sqScreens.length; ++b)
            lines.push("  " + pad(sqScreens[b], 14) + Object.keys(store.stats.squares[sqScreens[b]]).join(", "))
        lines.push("")
    }
    lines.push("=== Per-state metrics (dark = near-black share of canvas, color = saturated share; both")
    lines.push("    drive e-ink refresh cost: dark fills ghost, colored fills dither/refresh slowly on Gallery 3)")
    lines.push("  " + pad("state", 34) + lpad("texts", 6) + lpad("targets", 8) + lpad("issues", 7) +
               lpad("dark%", 7) + lpad("color%", 7))
    for (var st = 0; st < store.states.length; ++st) {
        var e = store.states[st]
        lines.push("  " + pad(e.id, 34) + lpad(e.texts, 6) + lpad(e.targets, 8) + lpad(e.findings, 7) +
                   lpad(e.ink ? Math.round(e.ink.dark * 100) : "-", 7) +
                   lpad(e.ink ? Math.round(e.ink.colored * 100) : "-", 7))
    }
    lines.push("")
    if (store.skipped.length) {
        lines.push("=== Skipped states")
        for (var k2 = 0; k2 < store.skipped.length; ++k2)
            lines.push("  " + store.skipped[k2].id + ": " + store.skipped[k2].reason)
        lines.push("")
    }
    return {lines: lines, list: list}
}

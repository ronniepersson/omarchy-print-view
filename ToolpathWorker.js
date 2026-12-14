// Turns G-code into line segments for the 3D view, off the shell's main thread.
//
// Keeps the outer walls when the slicer marks features (Orca, PrusaSlicer, SuperSlicer, Cura), and every
// extrusion when it does not. Each segment carries the byte offset of the line that ends it, so the view
// can split it at the printer's file position: what is printed and what is still to come.
//
// Returns bands for drawing (see `quads` below) in view axes: Y up, centred on X and Z, the model's middle
// height at 0.

var OUTER = /^(outer wall|external perimeter|wall-outer|perimeter-outer|ext[a-z ]*perimeter)$/i
// Top skins, drawn flat by the GPU so flat and gently sloped tops are closed rather than see-through.
var TOP = /^(top surface|top solid infill|top-solid-infill|ironing)$/i
// The width of a line, for the flat strips: about a 0.4 mm nozzle's.
var LINE_WIDTH = 0.45
var MAX_SEGMENTS = 80000

function utf8Length(line) {
  var n = line.length
  for (var i = 0; i < line.length; i++) {
    var c = line.charCodeAt(i)
    if (c > 0x7f) n += c > 0x7ff ? (c >= 0xd800 && c <= 0xdbff ? 1 : 2) : 1
  }
  return n
}

function parseGcode(text, maxBands) {
  var segs = { all: [], outer: [] } // [x0, y0, z0, x1, y1, z1, offset, top]
  var withTops = !(maxBands > 0)
  var x = 0, y = 0, z = 0, e = 0
  var absPos = true, absE = true
  var outer = false, top = false, typed = false
  var offset = 0
  var start = 0
  var len = text.length
  while (start < len) {
    var end = text.indexOf("\n", start)
    if (end < 0) end = len
    var line = text.substring(start, end)
    start = end + 1
    offset += utf8Length(line) + 1

    var c0 = line.charCodeAt(0)
    if (c0 === 59) { // ';'
      var m = /^;\s*(?:TYPE|FEATURE)\s*:\s*(.+?)\s*$/.exec(line)
      if (m) { typed = true; outer = OUTER.test(m[1]); top = withTops && TOP.test(m[1]) }
      continue
    }
    var semi = line.indexOf(";")
    var code = (semi >= 0 ? line.substring(0, semi) : line).trim().toUpperCase()
    if (code === "") continue
    var words = code.split(/\s+/)
    var cmd = words[0]
    if (cmd === "G90") { absPos = true; absE = true; continue }
    if (cmd === "G91") { absPos = false; absE = false; continue }
    if (cmd === "M82") { absE = true; continue }
    if (cmd === "M83") { absE = false; continue }
    var move = cmd === "G0" || cmd === "G1" || cmd === "G2" || cmd === "G3"
    if (!move && cmd !== "G92") continue

    var nx = x, ny = y, nz = z, ne = e, hasE = false, de = 0
    for (var w = 1; w < words.length; w++) {
      var axis = words[w].charAt(0)
      var v = parseFloat(words[w].substring(1))
      if (!isFinite(v)) continue
      if (cmd === "G92") {
        if (axis === "X") nx = v
        else if (axis === "Y") ny = v
        else if (axis === "Z") nz = v
        else if (axis === "E") ne = v
        continue
      }
      if (axis === "X") nx = absPos ? v : x + v
      else if (axis === "Y") ny = absPos ? v : y + v
      else if (axis === "Z") nz = absPos ? v : z + v
      else if (axis === "E") { hasE = true; de = absE ? v - e : v; ne = absE ? v : e + v }
    }
    if (move && hasE && de > 1e-5 && (nx !== x || ny !== y) && nz === z) {
      var seg = [x, y, z, nx, ny, nz, offset, top ? 1 : 0]
      segs.all.push(seg)
      if (outer || top) segs.outer.push(seg)
    }
    x = nx; y = ny; z = nz; e = ne
  }

  var list = typed && segs.outer.length > 0 ? segs.outer : segs.all
  // Joins short pieces that continue each other on the same layer, as arcs and curves come out.
  var merged = []
  for (var i = 0; i < list.length; i++) {
    var s = list[i]
    var p = merged.length ? merged[merged.length - 1] : null
    var dx = s[3] - s[0], dy = s[4] - s[1]
    if (p && p[3] === s[0] && p[4] === s[1] && p[5] === s[2] && p[7] === s[7] && dx * dx + dy * dy < 0.36) {
      p[3] = s[3]; p[4] = s[4]; p[6] = s[6]
    } else {
      merged.push(s.slice())
    }
  }
  if (merged.length > MAX_SEGMENTS) {
    var step = Math.ceil(merged.length / MAX_SEGMENTS)
    merged = merged.filter(function(_, i) { return i % step === 0 })
  }
  if (merged.length === 0) return { segments: 0, quads: [], layers: 0, size: [0, 0, 0] }

  var minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity, maxZ = 0
  for (i = 0; i < merged.length; i++) {
    s = merged[i]
    minX = Math.min(minX, s[0], s[3]); maxX = Math.max(maxX, s[0], s[3])
    minY = Math.min(minY, s[1], s[4]); maxY = Math.max(maxY, s[1], s[4])
    maxZ = Math.max(maxZ, s[2])
  }
  var cx = (minX + maxX) / 2, cy = (minY + maxY) / 2, mid = maxZ / 2

  // Layers, by the order Z values appear in.
  var layerOf = new Array(merged.length), layerZ = []
  for (i = 0; i < merged.length; i++) {
    if (!layerZ.length || merged[i][2] !== layerZ[layerZ.length - 1]) layerZ.push(merged[i][2])
    layerOf[i] = layerZ.length - 1
  }
  // Every `step`-th layer is drawn, as a band reaching down to the one drawn before it. The canvas asks
  // for about 70 bands, enough for a small card and few enough to draw without a GPU; the GPU for all.
  var step = maxBands > 0 ? Math.max(1, Math.ceil(layerZ.length / maxBands)) : 1
  // x0, z0, x1, z1, yBottom, yTop, nx, nz, offset, layer. A wall is an upright band from yBottom to yTop;
  // yBottom === yTop marks a flat strip LINE_WIDTH wide, centred on the line, at that height.
  var quads = []
  // Straight runs join into one band: within 15 degrees for the canvas, 3 for the GPU, so curves stay round.
  var joinCos = maxBands > 0 ? 0.966 : 0.9986
  var open = null
  function flush() { if (open) { quads.push.apply(quads, open); open = null } }
  for (i = 0; i < merged.length; i++) {
    var L = layerOf[i]
    if (L % step !== step - 1 && L !== layerZ.length - 1) { flush(); continue }
    s = merged[i]
    var below = L - step >= 0 ? layerZ[L - step] : 0
    var x0 = s[0] - cx, z0 = cy - s[1], x1 = s[3] - cx, z1 = cy - s[4]
    var dx = x1 - x0, dz = z1 - z0, len = Math.sqrt(dx * dx + dz * dz) || 1
    // Continues the open band if it starts where that ends, on the same layer, turning less than joinCos allows.
    var flat = s[7] === 1
    if (open && open[9] === L && open[2] === x0 && open[3] === z0 && (open[4] === open[5]) === flat) {
      var ox = open[2] - open[0], oz = open[3] - open[1], ol = Math.sqrt(ox * ox + oz * oz) || 1
      if ((ox * dx + oz * dz) / (ol * len) > joinCos) { open[2] = x1; open[3] = z1; open[8] = s[6]; continue }
    }
    flush()
    open = [x0, z0, x1, z1, flat ? s[2] - mid : below - mid, s[2] - mid, -dz / len, dx / len, s[6], L]
  }
  flush()
  // On the GPU a wall also gets its top, one line wide: on a slope the layers step sideways, and without
  // these treads the view looked through the gaps into the part.
  if (withTops) {
    var capped = []
    for (i = 0; i < quads.length; i += 10) {
      var q = quads.slice(i, i + 10)
      capped.push.apply(capped, q)
      if (q[4] !== q[5]) { q[4] = q[5]; capped.push.apply(capped, q) }
    }
    quads = capped
  }
  // Each layer's outlines, to tell which side of a wall is the part.
  var outlines = []
  for (i = 0; i < merged.length; i++) {
    if (merged[i][7] === 1) continue
    var o = outlines[layerOf[i]] || (outlines[layerOf[i]] = [])
    o.push(merged[i][0] - cx, cy - merged[i][1], merged[i][3] - cx, cy - merged[i][4])
  }
  // Even-odd: a point is inside the part when a ray from it crosses the layer's outlines an odd number of times.
  function inside(px, pz, edges) {
    var odd = false
    for (var k = 0; k + 3 < edges.length; k += 4) {
      var ax = edges[k], az = edges[k + 1], bx = edges[k + 2], bz = edges[k + 3]
      if ((az > pz) !== (bz > pz) && px < ax + (pz - az) * (bx - ax) / (bz - az)) odd = !odd
    }
    return odd
  }
  // The normal of a merged band, from its ends, pointing out of the part: a wall printed clockwise and one
  // printed anticlockwise would otherwise face opposite ways, and half the walls were lit from inside.
  for (i = 0; i < quads.length; i += 10) {
    var qx = quads[i + 2] - quads[i], qz = quads[i + 3] - quads[i + 1], ql = Math.sqrt(qx * qx + qz * qz) || 1
    var lx = -qz / ql, lz = qx / ql
    var edges = outlines[quads[i + 9]]
    if (edges && quads[i + 4] !== quads[i + 5]) {
      var mx = (quads[i] + quads[i + 2]) / 2, mz = (quads[i + 1] + quads[i + 3]) / 2
      if (inside(mx + lx * 0.3, mz + lz * 0.3, edges)) { lx = -lx; lz = -lz }
    }
    quads[i + 6] = lx; quads[i + 7] = lz
  }
  return { segments: merged.length, quads: quads, layers: layerZ.length, size: [maxX - minX, maxY - minY, maxZ] }
}

if (typeof WorkerScript !== "undefined") {
  WorkerScript.onMessage = function(msg) {
    var result
    try { result = parseGcode(String(msg.text || ""), Number(msg.maxBands) || 0) } catch (err) { result = { segments: 0, quads: [], layers: 0, size: [0, 0, 0] } }
    result.file = msg.file
    WorkerScript.sendMessage(result)
  }
}
if (typeof module !== "undefined") module.exports = { parseGcode: parseGcode }

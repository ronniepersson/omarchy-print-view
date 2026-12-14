import QtQuick
import qs.Commons

// The print in 3D, drawn on a 2D canvas: no Qt Quick 3D, so nothing a GPU driver or Quick 3D bug can
// take down, and nothing to install. Faces are projected, sorted far to near and shaded by a fixed light.
//
// faces: [{ v: [x, y, z, ...] (3 or 4 corners, Y up, mm), n: [nx, ny, nz] }]
// kinds: per face 0 printed, 1 just printed, 2 still to come
Canvas {
  id: canvas

  property var faces: []
  property var kinds: []
  property real modelSize: 1
  property real modelHeight: 1
  property bool spinning: false
  property color accent: "orange"
  property color highlight: "white"
  property color ghost: "white"

  property real angle: 0.6
  readonly property real tilt: 0.5   // radians the camera looks down

  renderStrategy: Canvas.Cooperative

  onFacesChanged: requestPaint()
  onKindsChanged: requestPaint()
  onAccentChanged: requestPaint()
  onWidthChanged: requestPaint()
  onVisibleChanged: if (visible) requestPaint()
  onHeightChanged: requestPaint()

  // Constant turning, so a plain step; about 30 s a turn at 15 frames a second. Still when animations are off.
  Timer {
    interval: 66
    repeat: true
    running: canvas.spinning && canvas.visible && Style.duration(1000) > 0
    onTriggered: { canvas.angle = (canvas.angle + 0.0138) % (Math.PI * 2); canvas.requestPaint() }
  }

  function shades(c) {
    var out = []
    for (var i = 0; i <= 15; i++) {
      var f = 0.3 + 0.7 * i / 15
      out.push(Qt.rgba(c.r * f, c.g * f, c.b * f, 1).toString())
    }
    return out
  }
  readonly property var accentShades: shades(accent)
  readonly property var highlightShades: shades(highlight)

  onPaint: draw(getContext("2d"))

  function draw(ctx) {
    ctx.reset()
    if (!faces || faces.length === 0 || width <= 0 || height <= 0) return

    var ca = Math.cos(angle), sa = Math.sin(angle), ct = Math.cos(tilt), st = Math.sin(tilt)
    var size = Math.max(1, modelSize)
    var scale = Math.min(width, height) * 0.62 / size
    var cx = width / 2, cy = height / 2 + height * 0.04
    var eye = size * 3.2
    // Light from the upper left, towards the viewer.
    var lx = -0.45, ly = 0.65, lz = 0.6

    function project(x, y, z, out) {
      var xr = x * ca - z * sa, zr = x * sa + z * ca
      var yv = y * ct - zr * st, depth = y * st + zr * ct
      var p = eye / (eye - depth)
      out.push(cx + xr * scale * p, cy - yv * scale * p, depth)
    }

    // The bed: a faint disc under the print.
    ctx.globalAlpha = 0.07
    ctx.fillStyle = ghost
    ctx.beginPath()
    for (var b = 0; b <= 40; b++) {
      var a = b / 40 * Math.PI * 2, pt = []
      project(Math.cos(a) * size * 0.6, -modelHeight / 2, Math.sin(a) * size * 0.6, pt)
      if (b === 0) ctx.moveTo(pt[0], pt[1]); else ctx.lineTo(pt[0], pt[1])
    }
    ctx.closePath()
    ctx.fill()

    var order = new Array(faces.length), screen = new Array(faces.length)
    for (var i = 0; i < faces.length; i++) {
      var v = faces[i].v, pts = [], depth = 0
      for (var k = 0; k < v.length; k += 3) {
        project(v[k], v[k + 1], v[k + 2], pts)
        depth += pts[pts.length - 1]
      }
      screen[i] = pts
      order[i] = { i: i, d: depth / (v.length / 3) }
    }
    order.sort(function(p, q) { return p.d - q.d })

    for (var o = 0; o < order.length; o++) {
      var f = order[o].i, kind = kinds[f] === undefined ? 2 : kinds[f], s = screen[f]
      if (kind === 2) {
        ctx.globalAlpha = 0.09
        ctx.fillStyle = ghost
      } else {
        var n = faces[f].n
        var nxr = n[0] * ca - n[2] * sa, nzr = n[0] * sa + n[2] * ca
        var nyv = n[1] * ct - nzr * st, nzv = n[1] * st + nzr * ct
        var lit = Math.abs(nxr * lx + nyv * ly + nzv * lz)
        ctx.globalAlpha = 1
        ctx.fillStyle = (kind === 1 ? highlightShades : accentShades)[Math.round(Math.min(1, lit) * 15)]
      }
      ctx.beginPath()
      ctx.moveTo(s[0], s[1])
      for (var c = 3; c < s.length; c += 3) ctx.lineTo(s[c], s[c + 1])
      ctx.closePath()
      ctx.fill()
    }
  }
}

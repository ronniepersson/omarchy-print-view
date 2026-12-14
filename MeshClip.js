.pragma library

// Splits a model's triangles at height `cut` (mm above the bed) into the part printed so far and the
// part still to come. `tris` is a flat array, nine numbers per triangle, in the model's own axes: X and Y
// on the bed, Z up, centred on X and Y, resting on Z = 0. Returns flat arrays of positions and normals
// in Qt Quick 3D's axes (Y up), the model's middle height at the origin.

function normalOf(a, b, c) {
  var ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2]
  var vx = c[0] - a[0], vy = c[1] - a[1], vz = c[2] - a[2]
  var nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
  var len = Math.sqrt(nx * nx + ny * ny + nz * nz) || 1
  return [nx / len, ny / len, nz / len]
}

// The part of polygon `poly` on one side of the plane z = cut: below when `below` is true.
function clipPolygon(poly, cut, below) {
  var out = []
  for (var i = 0; i < poly.length; i++) {
    var p = poly[i], q = poly[(i + 1) % poly.length]
    var pin = below ? p[2] <= cut : p[2] >= cut
    var qin = below ? q[2] <= cut : q[2] >= cut
    if (pin) out.push(p)
    if (pin !== qin) {
      var t = (cut - p[2]) / (q[2] - p[2])
      out.push([p[0] + t * (q[0] - p[0]), p[1] + t * (q[1] - p[1]), cut])
    }
  }
  return out
}

function emit(poly, n, mid, pos, nor) {
  // Fan from the first corner; Z up becomes Y up, and Y becomes -Z so the model keeps its handedness.
  for (var i = 1; i + 1 < poly.length; i++) {
    var corners = [poly[0], poly[i], poly[i + 1]]
    for (var k = 0; k < 3; k++) {
      var v = corners[k]
      pos.push(v[0], v[2] - mid, -v[1])
      nor.push(n[0], n[2], -n[1])
    }
  }
}

function split(tris, height, cut) {
  var printed = { positions: [], normals: [] }
  var rest = { positions: [], normals: [] }
  var mid = height / 2
  var count = Math.floor(tris.length / 9)
  for (var t = 0; t < count; t++) {
    var o = t * 9
    var a = [tris[o], tris[o + 1], tris[o + 2]]
    var b = [tris[o + 3], tris[o + 4], tris[o + 5]]
    var c = [tris[o + 6], tris[o + 7], tris[o + 8]]
    var n = normalOf(a, b, c)
    var lo = Math.min(a[2], b[2], c[2]), hi = Math.max(a[2], b[2], c[2])
    if (hi <= cut) {
      emit([a, b, c], n, mid, printed.positions, printed.normals)
    } else if (lo >= cut) {
      emit([a, b, c], n, mid, rest.positions, rest.normals)
    } else {
      emit(clipPolygon([a, b, c], cut, true), n, mid, printed.positions, printed.normals)
      emit(clipPolygon([a, b, c], cut, false), n, mid, rest.positions, rest.normals)
    }
  }
  return { printed: printed, rest: rest }
}

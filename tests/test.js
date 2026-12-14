// node tests/test.js — the widget's logic outside QML.
const fs = require("fs"), path = require("path"), assert = require("assert")
const dir = path.join(__dirname, "..")
const lib = (f, names) => new Function(fs.readFileSync(path.join(dir, f), "utf8").replace(".pragma library", "") +
  "\nreturn {" + names.join(",") + "}")()
const M = lib("Moonraker.js", ["baseUrl", "fileUrl", "metadataUrl", "normalize", "QUERY"]), C = lib("MeshClip.js", ["split"])
const { parseGcode } = require(path.join(dir, "ToolpathWorker.js"))

// URLs
assert.equal(M.baseUrl("http://voron.local/"), "http://voron.local")
assert.equal(M.baseUrl("https://10.0.0.5:7125"), "https://10.0.0.5:7125")
for (const bad of ["", "ftp://x", "javascript:alert(1)", "http://a b", "voron.local"]) assert.equal(M.baseUrl(bad), "")
assert.equal(M.fileUrl("http://p", "a b/c#d.gcode"), "http://p/server/files/gcodes/a%20b/c%23d.gcode")

// Moonraker status
const reply = s => ({ result: { status: s } })
let n = M.normalize(reply({ print_stats: { state: "printing", filename: "x.gcode", print_duration: 600, info: { current_layer: 10, total_layer: 100 } },
  virtual_sdcard: { progress: 0.25, file_position: 1234 }, extruder: { temperature: 210, target: 215 }, heater_bed: { temperature: 60, target: 60 } }), null)
assert.equal(n.state, "printing"); assert.equal(n.progress, 25); assert.equal(n.currentLayer, 10); assert.equal(n.minutesLeft, 30); assert.equal(n.filePosition, 1234)
n = M.normalize(reply({ print_stats: { state: "printing" }, toolhead: { position: [0, 0, 4.2, 0] } }), { layer_count: 50, layer_height: 0.2, first_layer_height: 0.2 })
assert.equal(n.currentLayer, 21)
assert.equal(M.normalize(reply({ print_stats: { state: "complete" } }), null).state, "finished")
assert.equal(M.normalize(reply({ print_stats: { state: "error", message: "<img src=x>" } }), null).error, "<img src=x>") // shown as plain text
assert.equal(M.normalize(null, null), null)
assert.equal(M.normalize(reply({ print_stats: { filename: "y".repeat(1000) } }), null).file.length, 240)

// G-code: outer walls only when features are marked, byte offsets exact, relative E
const g = ["M83", "G1 Z0.2", ";TYPE:Inner wall", "G1 X10 Y0 E1", ";TYPE:Outer wall", "G1 X10 Y10 E1", "G1 X0 Y10 E0", "G1 X0 Y0 E1", ";TYPE:Sparse infill", "G1 X5 Y5 E1", ""].join("\n")
const r = parseGcode(g, 70)
assert.equal(r.segments, 2)
assert.equal(r.quads.length, 20) // two bands, ten numbers each
assert.equal(g.slice(0, r.quads[8]).split("\n").at(-2), "G1 X10 Y10 E1") // byte offset of the band's last line
assert.equal(r.quads[4], -0.1); assert.equal(r.quads[5], 0.1) // one 0.2 mm layer, centred on its height
// Straight runs on one layer join into one band
assert.equal(parseGcode("M83\nG1 Z0.2\nG1 X1 Y0 E1\nG1 X2 Y0 E1\nG1 X3 Y0 E1\n", 70).quads.length, 10)
// The GPU gets each wall's top as a flat strip, and top skins as flat strips alone
{
  const r = parseGcode("M83\nG1 Z0.2\n;TYPE:Outer wall\nG1 X1 Y0 E1\n;TYPE:Top surface\nG1 X1 Y1 E1\n;TYPE:Sparse infill\nG1 X0 Y1 E1\n", 0)
  assert.equal(r.quads.length, 30)
  assert.ok(r.quads[4] < r.quads[5])            // the wall
  assert.equal(r.quads[14], r.quads[15])        // its top
  assert.equal(r.quads[24], r.quads[25])        // the top skin, and no infill
}
assert.equal(parseGcode("G1 X1 Y1 E1\nG1 X2 Y2 E2\nG1 X3 Y3 E2\n").segments, 2) // absolute E: the last move does not extrude

// Mesh split
const tri = [0, 0, 0, 10, 0, 0, 0, 0, 10]
const s = C.split(tri, 10, 5)
assert.ok(s.printed.positions.length > 0 && s.rest.positions.length > 0)
assert.equal(Math.max(...s.printed.positions.filter((_, i) => i % 3 === 1)), 0) // y = cut - height/2
// Walls face out of the part whichever way they were printed: a 10 mm square, once each way
{
  const sq = (pts) => "M83\nG1 Z0.2\n;TYPE:Outer wall\nG1 X" + pts[0][0] + " Y" + pts[0][1] + "\n" + pts.slice(1).map(p => "G1 X" + p[0] + " Y" + p[1] + " E1\n").join("")
  for (const pts of [[[0,0],[10,0],[10,10],[0,10],[0,0]], [[0,0],[0,10],[10,10],[10,0],[0,0]]]) {
    const r = parseGcode(sq(pts), 70)
    for (let i = 0; i < r.quads.length; i += 10) {
      const mx = (r.quads[i] + r.quads[i + 2]) / 2, mz = (r.quads[i + 1] + r.quads[i + 3]) / 2
      assert.ok(mx * r.quads[i + 6] + mz * r.quads[i + 7] > 0, "normal points out")
    }
  }
}
console.log("ok")

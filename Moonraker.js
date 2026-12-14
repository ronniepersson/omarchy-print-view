.pragma library

// Moonraker (Klipper) in the shape the widget uses for every printer source:
// { state, progress, currentLayer, totalLayers, minutesLeft, file, nozzle, nozzleTarget, bed, bedTarget,
//   error, filePosition }

var QUERY = "/printer/objects/query?print_stats&virtual_sdcard&extruder&heater_bed&toolhead&display_status"

// The base URL from a setting, or "" when it is no http(s) URL.
function baseUrl(setting) {
  var s = String(setting || "").trim()
  if (!/^https?:\/\/[^\s\/?#]+(:\d+)?(\/[^\s?#]*)?$/i.test(s)) return ""
  return s.replace(/\/+$/, "")
}

// The URL of a file in the gcodes root, each path part encoded.
function fileUrl(base, file) {
  return base + "/server/files/gcodes/" + String(file).split("/").map(encodeURIComponent).join("/")
}

function metadataUrl(base, file) {
  return base + "/server/files/metadata?filename=" + encodeURIComponent(file)
}

function num(v, max) {
  var n = Number(v)
  return isFinite(n) ? Math.max(-max, Math.min(max, n)) : 0
}

var STATES = { standby: "idle", printing: "printing", paused: "paused", complete: "finished", cancelled: "stopped", error: "error" }

// `reply` is the JSON of the objects query, `meta` the file's metadata result or null.
function normalize(reply, meta) {
  var st = reply && reply.result && reply.result.status
  if (!st || typeof st !== "object") return null
  var ps = st.print_stats || {}, sd = st.virtual_sdcard || {}, ex = st.extruder || {}, hb = st.heater_bed || {}
  var info = ps.info && typeof ps.info === "object" ? ps.info : {}
  meta = meta && typeof meta === "object" ? meta : {}

  var state = STATES[ps.state] || "unknown"
  var progress = num(sd.progress !== undefined ? sd.progress : (st.display_status || {}).progress, 1)
  var printed = num(ps.print_duration, 1e8)

  var total = Math.round(num(info.total_layer, 1e6)) || Math.round(num(meta.layer_count, 1e6))
  var layer = Math.round(num(info.current_layer, 1e6))
  if (!layer && total && (state === "printing" || state === "paused")) {
    // No SET_PRINT_STATS_INFO from the slicer: the layer from the toolhead's height.
    var z = num(st.toolhead && st.toolhead.position && st.toolhead.position[2], 1e4)
    var first = num(meta.first_layer_height, 10), lh = num(meta.layer_height, 10)
    if (lh > 0) layer = Math.max(1, Math.min(total, 1 + Math.round((z - (first || lh)) / lh)))
  }
  if (!total && num(meta.object_height, 1e4) > 0 && num(meta.layer_height, 10) > 0) {
    total = Math.round(num(meta.object_height, 1e4) / num(meta.layer_height, 10))
  }

  var left = 0
  if (progress > 0.02 && printed > 0) left = printed / progress - printed
  else if (num(meta.estimated_time, 1e8) > 0) left = num(meta.estimated_time, 1e8) - printed

  return {
    state: state,
    progress: progress * 100,
    currentLayer: layer,
    totalLayers: total,
    minutesLeft: Math.max(0, Math.round(left / 60)),
    file: typeof ps.filename === "string" ? ps.filename.slice(0, 240) : "",
    nozzle: num(ex.temperature, 500), nozzleTarget: num(ex.target, 500),
    bed: num(hb.temperature, 200), bedTarget: num(hb.target, 200),
    error: state === "error" && typeof ps.message === "string" ? ps.message.slice(0, 200) : "",
    filePosition: Math.round(num(sd.file_position, 1e12)),
    fileSize: Math.round(num(meta.size, 1e12))
  }
}

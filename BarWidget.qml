import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "MeshClip.js" as MeshClip
import "Moonraker.js" as Moonraker

// A 3D printer's progress in the bar; clicking opens the print in 3D.
//
// Sources, from the widget's settings in shell.json:
//   "moonrakerUrl": "http://voron.local"  Klipper through Moonraker. The view draws the real toolpaths
//                                          up to the byte the printer is at. "moonrakerApiKey" if needed.
//   otherwise spool (`spool printer view`) Creality K1-family printers on stock firmware. The view draws
//                                          the model filled up to the current layer. "spoolPath" to move it.
BarWidget {
  id: root
  moduleName: "ronnie.print-view"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Settings. Plain properties, so a preview can set them.
  property string moonrakerUrl: Moonraker.baseUrl(setting("moonrakerUrl", ""))
  property string moonrakerApiKey: String(setting("moonrakerApiKey", "")).slice(0, 200)
  property string spoolPath: String(setting("spoolPath", (Quickshell.env("HOME") || "") + "/.local/bin/spool"))

  property bool spoolFound: false
  readonly property string source: moonrakerUrl !== "" ? "moonraker" : (spoolFound ? "spool" : "none")

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // The printer, the same for every source. "offline" until it has answered once.
  property string printerState: "offline"
  property real progress: 0
  property int currentLayer: 0
  property int totalLayers: 0
  property int minutesLeft: 0
  property string jobFile: ""
  property real nozzle: 0
  property real nozzleTarget: 0
  property real bed: 0
  property real bedTarget: 0
  property string errorText: ""

  // What the 3D view draws: "toolpath" (Moonraker), "mesh" (spool) or "".
  property string viewKind: ""
  property bool modelMissing: false
  property real modelSize: 1
  property real modelHeight: 0
  property var triangles: []        // mesh: flat triangles from spool
  property string meshPath: ""
  property var pathWalls: []        // toolpath: six vertices a segment, an upright band one layer high
  property var pathNormals: []
  property var pathLines: []        // toolpath: two vertices a segment
  property var pathOffsets: []      // toolpath: byte offset ending each segment
  property var pathLayers: []       // toolpath: layer of each segment
  property real filePosition: 0
  property string loadedFile: ""    // the file the toolpath and metadata belong to
  property var fileMeta: null
  property bool popupOpen: false

  readonly property bool jobActive: printerState === "printing" || printerState === "paused"
  readonly property bool showsJob: jobActive || printerState === "finished"
  readonly property real cutHeight: totalLayers > 0 ? modelHeight * Math.min(1, currentLayer / totalLayers) : 0

  function close() { popupOpen = false }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function num(v, max) {
    var n = Number(v)
    return isFinite(n) ? Math.max(-max, Math.min(max, n)) : 0
  }

  function apply(s) {
    if (!s) { printerState = "offline"; return }
    var known = ["idle", "printing", "paused", "finished", "stopped", "error"]
    printerState = known.indexOf(s.state) >= 0 ? s.state : "unknown"
    progress = num(s.progress, 100)
    currentLayer = Math.round(num(s.currentLayer, 1e6))
    totalLayers = Math.round(num(s.totalLayers, 1e6))
    minutesLeft = Math.round(num(s.minutesLeft, 1e6))
    jobFile = typeof s.file === "string" ? s.file.slice(0, 240) : ""
    nozzle = num(s.nozzle, 500); nozzleTarget = num(s.nozzleTarget, 500)
    bed = num(s.bed, 200); bedTarget = num(s.bedTarget, 200)
    errorText = typeof s.error === "string" ? s.error.slice(0, 200) : ""
  }

  // ---- spool: Creality K1 family ------------------------------------------------------------------

  function readSpool(text) {
    var s
    try { s = JSON.parse(String(text || "")) } catch (e) { s = null }
    if (!s || typeof s !== "object") { apply(null); return }
    var job = s.job && typeof s.job === "object" ? s.job : {}
    var err = s.error && typeof s.error === "object" ? Math.round(num(s.error.errcode, 1e9)) : 0
    apply({
      state: s.state, progress: job.progress_pct, currentLayer: job.layer, totalLayers: job.total_layers,
      minutesLeft: job.left_min, file: job.file, nozzle: s.nozzle_c, nozzleTarget: s.nozzle_target_c,
      bed: s.bed_c, bedTarget: s.bed_target_c, error: err ? strings.t("error.code").arg(err) : ""
    })
    var model = s.model && typeof s.model === "object" ? s.model : null
    var mesh = model && typeof model.mesh === "string" && /^\/[^\n]*\.json$/.test(model.mesh) ? model.mesh : ""
    viewKind = "mesh"
    modelMissing = showsJob && !model
    if (mesh !== meshPath) { triangles = []; meshPath = mesh }
    if (model && model.size_mm && model.size_mm.length === 3) {
      modelHeight = num(model.size_mm[2], 1000)
      modelSize = Math.max(1, num(model.size_mm[0], 1000), num(model.size_mm[1], 1000), modelHeight)
    }
  }

  function readMesh(text) {
    var m
    try { m = JSON.parse(String(text || "")) } catch (e) { m = null }
    var t = m && m.triangles
    // Up to 200 000 triangles; a bar widget has no business with more.
    triangles = Array.isArray(t) && t.length % 9 === 0 && t.length <= 1800000 ? t : []
    rebuild()
  }

  Process {
    id: spoolProc
    command: [root.spoolPath, "printer", "view"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.readSpool(text)
    }
    onExited: function(code) { if (code !== 0) root.apply(null) }
  }

  // Whether spool is installed, asked at start and when its path changes.
  Process {
    id: spoolCheck
    command: ["sh", "-c", "test -x \"$1\"", "sh", root.spoolPath]
    onExited: function(code) { root.spoolFound = code === 0 }
  }
  onSpoolPathChanged: spoolCheck.running = true
  Component.onCompleted: spoolCheck.running = true

  FileView {
    path: root.viewKind === "mesh" ? root.meshPath : ""
    printErrors: false
    onLoaded: root.readMesh(text())
    onLoadFailed: root.readMesh("")
  }

  // ---- Moonraker: Klipper ---------------------------------------------------------------------------

  property bool requesting: false

  function get(url, onDone) {
    var xhr = new XMLHttpRequest()
    xhr.onreadystatechange = function() {
      if (xhr.readyState !== XMLHttpRequest.DONE) return
      onDone(xhr.status >= 200 && xhr.status < 300 ? xhr.responseText : null)
    }
    xhr.open("GET", url)
    if (moonrakerApiKey !== "") xhr.setRequestHeader("X-Api-Key", moonrakerApiKey)
    xhr.timeout = 10000
    xhr.send()
  }

  function pollMoonraker() {
    if (requesting) return
    requesting = true
    var base = moonrakerUrl
    get(base + Moonraker.QUERY, function(text) {
      requesting = false
      if (base !== root.moonrakerUrl) return
      var reply
      try { reply = text === null ? null : JSON.parse(text) } catch (e) { reply = null }
      var st = reply && reply.result && reply.result.status
      var file = st && st.print_stats ? String(st.print_stats.filename || "") : ""
      if (reply && file !== loadedFile) {
        // A new job: its metadata first, then its toolpath.
        loadedFile = file; fileMeta = null; clearToolpath()
        if (file !== "") {
          get(Moonraker.metadataUrl(base, file), function(metaText) {
            var meta
            try { meta = metaText === null ? null : JSON.parse(metaText).result } catch (e) { meta = null }
            if (file !== root.loadedFile) return
            root.fileMeta = meta || {}
            root.loadToolpath(base, file)
          })
        }
      }
      var s = Moonraker.normalize(reply, fileMeta)
      apply(s)
      viewKind = "toolpath"
      modelMissing = false
      if (s) { filePosition = s.filePosition; rebuild() }
    })
  }

  // G-code up to 64 MB is drawn; larger files show status only.
  function loadToolpath(base, file) {
    var size = num(fileMeta && fileMeta.size, 1e12)
    if (size <= 0 || size > 64 * 1024 * 1024) return
    get(Moonraker.fileUrl(base, file), function(text) {
      if (text !== null && file === root.loadedFile) worker.sendMessage({ text: text, file: file })
    })
  }

  function clearToolpath() { pathWalls = []; pathNormals = []; pathLines = []; pathOffsets = []; pathLayers = [] }

  WorkerScript {
    id: worker
    source: "ToolpathWorker.js"
    onMessage: function(result) {
      if (result.file !== root.loadedFile || !Array.isArray(result.walls)) return
      root.pathWalls = root.toVectors(result.walls)
      root.pathNormals = root.toVectors(result.normals)
      root.pathLines = root.toVectors(result.lines)
      root.pathOffsets = result.offsets
      root.pathLayers = result.layers
      var size = result.size || [0, 0, 0]
      root.modelHeight = root.num(size[2], 1e4)
      root.modelSize = Math.max(1, root.num(size[0], 1e4), root.num(size[1], 1e4), root.modelHeight)
      root.rebuild()
    }
  }

  // ---- drawing --------------------------------------------------------------------------------------

  function toVectors(flat) {
    var out = new Array(Math.floor(flat.length / 3))
    for (var i = 0, j = 0; j < out.length; i += 3, j++) out[j] = Qt.vector3d(flat[i], flat[i + 1], flat[i + 2])
    return out
  }

  // Segments whose line ends at or before the printer's position in the file.
  function printedSegments() {
    var lo = 0, hi = pathOffsets.length
    while (lo < hi) {
      var mid = (lo + hi) >> 1
      if (pathOffsets[mid] <= filePosition) lo = mid + 1
      else hi = mid
    }
    return lo
  }

  function rebuild() {
    var scene = sceneLoader.item
    if (!popupOpen || !scene) return
    if (viewKind === "toolpath") {
      var k = showsJob ? (printerState === "finished" ? pathOffsets.length : printedSegments()) : 0
      // The freshest layers, highlighted: the one being printed and the four below it, about a millimetre,
      // since a single layer is too thin to see.
      var layerStart = k
      if (jobActive && k > 0) {
        var lowest = pathLayers[k - 1] - 4
        while (layerStart > 0 && pathLayers[layerStart - 1] >= lowest) layerStart--
      }
      scene.restAsLines = true
      scene.printedPositions = pathWalls.slice(0, 6 * layerStart)
      scene.printedNormals = pathNormals.slice(0, 6 * layerStart)
      scene.currentPositions = pathWalls.slice(6 * layerStart, 6 * k)
      scene.currentNormals = pathNormals.slice(6 * layerStart, 6 * k)
      scene.restPositions = pathLines.slice(2 * k)
    } else if (viewKind === "mesh" && triangles.length > 0) {
      var parts = MeshClip.split(triangles, modelHeight, showsJob ? cutHeight : 0)
      scene.restAsLines = false
      scene.currentPositions = []
      scene.currentNormals = []
      scene.printedPositions = toVectors(parts.printed.positions)
      scene.printedNormals = toVectors(parts.printed.normals)
      scene.restPositions = toVectors(parts.rest.positions)
      scene.restNormals = toVectors(parts.rest.normals)
    }
  }

  readonly property bool hasGeometry: viewKind === "toolpath" ? pathWalls.length > 0 : triangles.length > 0

  onCutHeightChanged: if (viewKind === "mesh") rebuild()
  onPopupOpenChanged: if (popupOpen) { refresh(); rebuild() }
  onSourceChanged: { printerState = "offline"; loadedFile = ""; clearToolpath(); triangles = []; meshPath = ""; refresh() }

  function refresh() {
    if (source === "moonraker") pollMoonraker()
    else if (source === "spool" && !spoolProc.running) spoolProc.running = true
  }

  // Every minute while idle, every 20 s while printing, every 5 s while the view is open; never without a printer.
  Timer {
    interval: root.popupOpen ? 5000 : (root.jobActive ? 20000 : 60000)
    running: root.source !== "none"
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // ---- bar and card -----------------------------------------------------------------------------------

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.jobActive ? "󰐫 " + Commons.I18n.formatNumber(Math.round(root.progress)) + "%" : "󰐫"
    opacity: root.printerState === "offline" ? 0.5 : 1
    active: root.errorText !== ""
    tooltipText: root.source === "none" ? strings.t("tooltip.unconfigured")
      : root.printerState === "offline" ? strings.t("tooltip.offline")
      : root.jobActive ? strings.t("tooltip.printing").arg(root.jobFile)
          .arg(Commons.I18n.formatNumber(Math.round(root.progress))).arg(Commons.I18n.formatNumber(root.minutesLeft))
      : strings.t("tooltip.idle")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else root.popupOpen = !root.popupOpen
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(6)

      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
        text: root.showsJob ? root.jobFile
          : strings.t("state." + (["idle", "stopped", "error"].indexOf(root.printerState) >= 0 ? root.printerState : "unknown"))
        color: Commons.Color.popups.text
        font.family: root.fontFamily
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Loader {
        id: sceneLoader
        width: parent.width
        active: root.popupOpen
        visible: status === Loader.Ready && root.hasGeometry && root.printerState !== "offline"
        height: visible ? Style.space(240) : 0
        source: "PrintScene.qml"
        onLoaded: {
          item.accent = Qt.binding(function() { return Commons.Color.accent })
          item.ghost = Qt.binding(function() { return Commons.Color.popups.text })
          item.highlight = Qt.binding(function() { return Commons.Color.popups.text })
          item.modelSize = Qt.binding(function() { return root.modelSize })
          item.modelHeight = Qt.binding(function() { return root.modelHeight })
          item.spinning = Qt.binding(function() { return root.popupOpen && sceneLoader.visible })
          root.rebuild()
        }
      }

      Text {
        width: parent.width
        visible: text !== ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: root.source === "none" ? strings.t("unconfigured")
          : root.printerState === "offline" ? strings.t("offline")
          : !root.showsJob ? strings.t("no-job")
          : sceneLoader.status === Loader.Error ? strings.t("no-3d")
          : root.modelMissing ? strings.t("no-model")
          : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Text {
        width: parent.width
        visible: root.jobActive
        textFormat: Text.PlainText
        text: (root.totalLayers > 0
            ? strings.t("layer").arg(Commons.I18n.formatNumber(root.currentLayer)).arg(Commons.I18n.formatNumber(root.totalLayers)) + " · "
            : "")
          + strings.tn("left", root.minutesLeft).arg(Commons.I18n.formatNumber(root.minutesLeft))
        color: Commons.Color.popups.text
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Rectangle {
        visible: root.jobActive
        width: parent.width
        height: Style.space(4)
        radius: height / 2
        color: Qt.rgba(root.dim.r, root.dim.g, root.dim.b, 0.35)
        Rectangle {
          width: parent.width * root.progress / 100
          height: parent.height
          radius: parent.radius
          color: Commons.Color.accent
          Behavior on width { NumberAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }
        }
      }

      Text {
        width: parent.width
        visible: root.printerState !== "offline" && root.source !== "none"
        textFormat: Text.PlainText
        text: strings.t("nozzle").arg(Commons.I18n.formatNumber(Math.round(root.nozzle))).arg(Commons.I18n.formatNumber(Math.round(root.nozzleTarget)))
          + " · " + strings.t("bed").arg(Commons.I18n.formatNumber(Math.round(root.bed))).arg(Commons.I18n.formatNumber(Math.round(root.bedTarget)))
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      Text {
        width: parent.width
        visible: root.errorText !== ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: root.errorText
        color: Commons.Color.urgent
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
    }
  }
}

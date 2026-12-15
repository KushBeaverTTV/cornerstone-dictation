import QtQuick
import Quickshell
import Quickshell.Io
import "Keys.js" as Keys

// Single session-wide service for Cornerstone Dictation: watches the status,
// pid, transcript, API key, and config files with FileView (zero idle shell
// polling), streams live audio levels only while recording, hosts the screen
// visual overlay, and owns the single `cornerstone` IPC target across monitors.
Item {
  id: service

  property var shell: null
  readonly property string pluginId: "cornerstone.panel"

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state"))
    + "/omarchy-dictation-cornerstone"
  readonly property string configDir: (Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config"))
    + "/omarchy/dictation-cornerstone"
  readonly property string statusScript: Qt.resolvedUrl("cornerstone-status.sh").toString().replace(/^file:\/\//, "")
  readonly property string levelsScript: Qt.resolvedUrl("cornerstone-levels.py").toString().replace(/^file:\/\//, "")

  // idle | recording | processing | error | nokey
  property string state: "idle"
  property string lastText: ""
  property bool polishOn: true
  property bool soundsOn: true
  property string styleName: "natural"
  property string engineName: "local"
  property string pttKey: "right-alt"
  // True when omarchy-dictation-cornerstone (cornerstone-desktop) is not installed.
  property bool helperMissing: false
  readonly property string helperScript: Qt.resolvedUrl("dictation-helpers.sh").toString().replace(/^file:\/\//, "")
  property string micLabel: ""
  property string overlayStyle: "both" // both | glow | pill | off
  property bool hasApiKey: false
  property bool keyJustSaved: false

  // Live audio level (0..1) and 13 symmetrical bars, updated only while recording
  property real audioLevel: 0.0
  property var waveBars: [0.12, 0.14, 0.16, 0.18, 0.20, 0.22, 0.24, 0.22, 0.20, 0.18, 0.16, 0.14, 0.12]

  readonly property bool recording: state === "recording"
  readonly property bool processing: state === "processing"
  readonly property bool broken: state === "error" || state === "nokey"
  readonly property bool live: recording || processing

  property bool probePending: false

  onRecordingChanged: {
    if (!recording) {
      audioLevel = 0.0
    }
  }

  function probeStatus() {
    if (statusProc.running) {
      probePending = true
      return
    }
    probePending = false
    statusProc.running = true
  }

  function refreshConfig() {
    if (!configProc.running) configProc.running = true
  }

  function engineLabel() {
    if (engineName === "qwen") return "Qwen + Whisper check"
    if (engineName === "cpu") return "CPU local"
    if (engineName === "mistral") return "Mistral cloud"
    return "Whisper only"
  }

  function keyLabel() { return Keys.label(pttKey) }

  function overlayLabel() {
    if (overlayStyle === "glow") return "Edge glow"
    if (overlayStyle === "pill") return "HUD pill"
    if (overlayStyle === "off") return "Off"
    return "Glow + HUD"
  }

  // ---- event-driven file watchers (no idle polling)
  FileView {
    id: statusFile
    path: service.stateDir + "/status"
    watchChanges: true
    printErrors: false
    onLoaded: service.probeStatus()
    onFileChanged: { reload(); service.probeStatus() }
    onLoadFailed: service.probeStatus()
  }

  FileView {
    id: pidFile
    path: service.stateDir + "/record.pid"
    watchChanges: true
    printErrors: false
    onLoaded: service.probeStatus()
    onFileChanged: { reload(); service.probeStatus() }
    onLoadFailed: service.probeStatus()
  }

  FileView {
    id: lastTextView
    path: service.stateDir + "/last_text"
    watchChanges: true
    printErrors: false
    onLoaded: service.lastText = String(text() || "").trim()
    onFileChanged: reload()
  }

  FileView {
    id: configFile
    path: service.configDir + "/config.json"
    watchChanges: true
    printErrors: false
    onLoaded: { service.refreshConfig(); service.probeStatus() }
    onFileChanged: { reload(); service.refreshConfig(); service.probeStatus() }
  }

  FileView {
    id: keyFileView
    path: service.configDir + "/api_key"
    watchChanges: true
    printErrors: false
    onLoaded: {
      service.hasApiKey = String(text() || "").trim().length > 0
      service.probeStatus()
    }
    onFileChanged: reload()
    onLoadFailed: {
      service.hasApiKey = Boolean(Quickshell.env("MISTRAL_API_KEY"))
      service.probeStatus()
    }
  }

  Process {
    id: helperProc
    command: ["bash", service.helperScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: service.helperMissing = String(this.text || "").trim() !== "ok"
    }
  }

  // Safety-net liveness check only while recording or processing, so a dead
  // recorder PID cannot leave the widget stuck active.
  Timer {
    interval: 4000
    running: service.live
    repeat: true
    onTriggered: service.probeStatus()
  }

  Timer {
    id: configRefreshSoon
    interval: 400
    onTriggered: { service.refreshConfig(); service.probeStatus() }
  }

  Timer {
    id: keySavedTimer
    interval: 2500
    repeat: false
    onTriggered: service.keyJustSaved = false
  }

  Process {
    id: statusProc
    command: ["bash", service.statusScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = String(this.text || "").trim()
        if (s === "idle" || s === "recording" || s === "processing" || s === "error" || s === "nokey")
          service.state = s
      }
    }
    onExited: if (service.probePending) Qt.callLater(service.probeStatus)
  }

  Process {
    id: configProc
    command: ["omarchy-dictation-cornerstone", "config"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var d = JSON.parse(String(this.text || ""))
          service.polishOn = d.polish !== false
          service.soundsOn = d.sounds !== false
          service.styleName = String(d.style || "natural").slice(0, 32)
          service.engineName = String(d.stt_engine || "local").slice(0, 32)
          service.pttKey = String(d.ptt_key || "right-alt").slice(0, 32)
          service.micLabel = String(d.mic_label || "").slice(0, 80)
          var ov = String(d.overlay_style || "both")
          service.overlayStyle = (ov === "both" || ov === "glow" || ov === "pill" || ov === "off") ? ov : "both"
        } catch (e) {}
      }
    }
  }

  // Write API key over stdin (never in argv) with mode 0600.
  Process {
    id: saveKeyProc
    property string payload: ""
    command: ["bash", "-c", 'umask 077; mkdir -p "$1"; cat > "$1/api_key" && chmod 600 "$1/api_key"', "sh", service.configDir]
    stdinEnabled: true
    onStarted: {
      if (stdinEnabled) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        service.hasApiKey = true
        service.keyJustSaved = true
        keySavedTimer.restart()
        keyFileView.reload()
        service.probeStatus()
      }
    }
  }

  Process {
    id: clearKeyProc
    command: ["rm", "-f", service.configDir + "/api_key"]
    onExited: {
      service.hasApiKey = Boolean(Quickshell.env("MISTRAL_API_KEY"))
      service.keyJustSaved = false
      keyFileView.reload()
      service.probeStatus()
    }
  }

  // Live voice-level tailer: runs ONLY while actively recording and overlay is enabled.
  Process {
    id: levelsProc
    running: service.recording && service.overlayStyle !== "off"
    command: ["python3", service.levelsScript, service.stateDir + "/recording.wav"]
    stdout: SplitParser {
      onRead: function(line) {
        var parts = String(line || "").trim().split(/\s+/)
        if (parts.length < 14) return
        var lvl = parseFloat(parts[0])
        if (!isNaN(lvl)) service.audioLevel = Math.max(0, Math.min(1, lvl))
        var bars = []
        for (var i = 1; i <= 13; i++) {
          var v = parseFloat(parts[i])
          bars.push(isNaN(v) ? 0.12 : Math.max(0.08, Math.min(1, v)))
        }
        service.waveBars = bars
      }
    }
  }

  // Screen visual overlay (voice-reactive edge glow + bottom-center Cornerstone HUD)
  Overlay {
    id: dictationOverlay
    service: service
  }

  Component.onCompleted: Qt.callLater(function() {
    probeStatus()
    refreshConfig()
    helperProc.running = true
  })

  // ---- actions
  function exec(argv, refreshAfter) {
    Quickshell.execDetached(argv)
    if (refreshAfter) configRefreshSoon.restart()
  }

  function saveApiKey(rawKey) {
    var trimmed = String(rawKey || "").replace(/\s+/g, "")
    if (trimmed.length === 0 || saveKeyProc.running) return false
    saveKeyProc.payload = trimmed + "\n"
    saveKeyProc.stdinEnabled = true
    saveKeyProc.running = true
    return true
  }

  function clearApiKey() {
    if (clearKeyProc.running) return
    clearKeyProc.running = true
  }

  function previewOverlay() {
    dictationOverlay.startPreview()
  }

  function dictateStart() { exec(["omarchy-dictation", "start"], true) }
  function dictateStop() { exec(["omarchy-dictation", "stop"], true) }
  function dictateToggle() { exec(["omarchy-dictation", "toggle"], true) }
  function emergencyStop() { dictationOverlay.stopPreview(); exec(["omarchy-dictation-cornerstone", "panic"], true) }
  function retryLast() { exec(["omarchy-dictation-cornerstone", "retry"], true) }
  function copyLast() { if (lastText.length > 0) exec(["omarchy-dictation-cornerstone", "copy-last"], false) }
  function openKeyFile() { exec(["xdg-open", configDir + "/api_key"], false) }
  function openConfig() { exec(["xdg-open", configDir + "/config.json"], false) }
  function openLog() {
    exec(["omarchy-launch-tui", "sh", "-c", 'less +G "$1"', "sh", stateDir + "/last.log"], false)
  }

  function polishToggle() {
    exec(["omarchy-dictation-cornerstone", polishOn ? "polish-off" : "polish-on"], true)
  }

  function soundsToggle() {
    exec(["omarchy-dictation-cornerstone", soundsOn ? "sounds-off" : "sounds-on"], true)
  }

  function cycleStyle() {
    var order = ["natural", "chat", "email", "code"]
    var i = order.indexOf(styleName)
    var next = order[(i < 0 ? 0 : i + 1) % order.length]
    exec(["omarchy-dictation-cornerstone", "style", next], true)
  }

  function cycleEngine() {
    var order = ["qwen", "local", "cpu", "mistral"]
    var i = order.indexOf(engineName)
    var next = order[(i < 0 ? 0 : i + 1) % order.length]
    exec(["omarchy-dictation-cornerstone", "engine", next], true)
  }

  function cycleKey() {
    exec(["omarchy-dictation-cornerstone", "key", "next"], true)
  }

  function cycleOverlayStyle() {
    var order = ["both", "glow", "pill", "off"]
    var i = order.indexOf(overlayStyle)
    var next = order[(i < 0 ? 0 : i + 1) % order.length]
    overlayStyle = next
    exec([
      "bash", "-c",
      "mkdir -p \"$1\"; f=\"$1/config.json\"; [ -f \"$f\" ] || echo '{}' > \"$f\"; tmp=$(mktemp) && jq --arg v \"$2\" '.overlay_style = $v' \"$f\" > \"$tmp\" && mv \"$tmp\" \"$f\" && chmod 600 \"$f\"",
      "sh", configDir, next
    ], true)
  }

  // ---- single IPC handler per session
  IpcHandler {
    target: "cornerstone"

    function open(): string { if (service.shell) service.shell.summon(service.pluginId); return "open" }
    function toggle(): string { if (service.shell) service.shell.toggle(service.pluginId); return "ok" }
    function status(): string { return service.state }
    function dictate(): string { service.dictateToggle(); return "toggled" }
    function start(): string { service.dictateStart(); return "starting" }
    function stop(): string { service.dictateStop(); return "stopping" }
    function panic(): string { service.emergencyStop(); return "emergency stop" }
    function preview(): string { service.previewOverlay(); return "previewing" }
    function refresh(): string { service.probeStatus(); service.refreshConfig(); return "ok" }
  }
}

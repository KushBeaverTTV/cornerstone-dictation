import QtQuick
import Quickshell
import Quickshell.Io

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
  readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (home + "/.cache"))
    + "/wispr-flow"
  readonly property string statusScript: Qt.resolvedUrl("cornerstone-status.sh").toString().replace(/^file:\/\//, "")
  readonly property string levelsScript: Qt.resolvedUrl("cornerstone-levels.py").toString().replace(/^file:\/\//, "")

  // idle | recording | processing | error | nokey
  property string state: "idle"
  property string lastText: ""
  property bool polishOn: true
  property bool soundsOn: true
  property string styleName: "natural"
  property string engineName: "wispr"
  property string pttKey: "right-alt"
  property string micLabel: ""
  property string micTarget: ""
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

  // How the last dictation ended, shown briefly by the screen pill:
  // "" | typed | missed | failed, with a short line of detail.
  property string resultKind: ""
  property string resultDetail: ""
  property string _prevState: "idle"
  property bool _awaitingText: false

  onRecordingChanged: {
    if (!recording) {
      audioLevel = 0.0
    }
  }

  function showResult(kind, detail) {
    _awaitingText = false
    resultWait.stop()
    resultKind = kind
    resultDetail = String(detail || "").slice(0, 60)
    resultClear.restart()
  }

  function clearResult() {
    resultClear.stop()
    resultKind = ""
    resultDetail = ""
  }

  function wordCount(t) {
    var w = String(t || "").trim().split(/\s+/)
    return w.length === 1 && w[0] === "" ? 0 : w.length
  }

  onStateChanged: {
    var was = _prevState
    _prevState = state
    if (state === "recording") { clearResult(); return }
    if (state === "error" && (was === "recording" || was === "processing")) {
      showResult("failed", "Audio kept. Retry is in the menu.")
      return
    }
    // Cornerstone engines report through last_text; Wispr through its log.
    if (engineName !== "wispr" && state === "idle" && (was === "processing" || was === "recording")) {
      _awaitingText = true
      resultWait.restart()
    }
  }

  onLastTextChanged: {
    if (_awaitingText) {
      var n = wordCount(lastText)
      showResult("typed", n === 1 ? "1 word" : n + " words")
    }
  }

  // No new text shortly after a run ended: nothing was heard.
  Timer {
    id: resultWait
    interval: 900
    onTriggered: if (service._awaitingText) service.showResult("missed", "Nothing was typed")
  }

  Timer {
    id: resultClear
    interval: 1900
    onTriggered: service.clearResult()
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
    if (engineName === "wispr") return "Wispr Flow"
    if (engineName === "qwen") return "Qwen + Whisper check"
    if (engineName === "cpu") return "CPU local"
    if (engineName === "mistral") return "Mistral cloud"
    return "Cornerstone"
  }

  function keyLabel() {
    if (pttKey === "right-ctrl") return "Right Ctrl"
    if (pttKey === "right-super") return "Right Super"
    return "Right Alt"
  }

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

  // Instant event-driven Wispr Flow log tailer (zero memory, zero polling):
  // reacts within milliseconds whenever Wispr Flow logs updateDictationStatus.
  Process {
    id: wisprLogProc
    running: service.engineName === "wispr"
    command: ["tail", "-F", "-n", "0", service.cacheDir + "/launcher.log"]
    stdout: SplitParser {
      onRead: function(line) {
        var text = String(line || "")
        // "Paste initiated, text length: 76, html: no, app: kitty, chunking: none"
        var paste = text.match(/Paste initiated, text length: (\d+)[^,]*,[^,]*, app: ([^,{]{1,40})/)
        if (paste) {
          var app = paste[2].trim()
          service.showResult("typed", app.length > 0 && app !== "unknown" ? "Typed into " + app : "Typed")
          return
        }
        // "Text lengths - ASR: 0 chars, LLM: 0 chars, To paste: 0 chars"
        var lens = text.match(/Text lengths - ASR: (\d+) chars.*To paste: (\d+) chars/)
        if (lens) {
          if (Number(lens[2]) === 0) service.showResult("missed", "Nothing was typed")
          return
        }
        var m = text.match(/updateDictationStatus:\s+([a-z]+)/)
        if (!m) return
        var st = m[1]
        if (st === "listening") service.state = "recording"
        else if (st === "processing" || st === "starting" || st === "stopping") service.state = "processing"
        else if (st === "idle" || st === "dismissed") service.state = "idle"
      }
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
          service.engineName = String(d.stt_engine || "wispr").slice(0, 32)
          service.pttKey = String(d.ptt_key || "right-alt").slice(0, 32)
          service.micLabel = String(d.mic_label || "").slice(0, 80)
          service.micTarget = String(d.mic_target || "").slice(0, 160)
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
  // Under Wispr Flow (which doesn't write recording.wav), sample the live PipeWire mic.
  Process {
    id: levelsProc
    running: service.recording && service.overlayStyle !== "off"
    command: service.engineName === "wispr"
      ? (service.micTarget.length > 0
          ? ["python3", service.levelsScript, "--mic", service.micTarget]
          : ["python3", service.levelsScript, "--mic"])
      : ["python3", service.levelsScript, service.stateDir + "/recording.wav"]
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

  // A click is not a held key: "start" is the hold-to-talk press (Wispr ends
  // it as soon as it sees no key held), so the menu row goes through toggle,
  // which starts hands-free. The row only shows while nothing is recording.
  function dictateStart() { exec(["omarchy-dictation", "toggle"], true) }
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

  // Setters change the shown value at once; the config refresh confirms it.
  function polishToggle() {
    var on = !polishOn
    polishOn = on
    exec(["omarchy-dictation-cornerstone", on ? "polish-on" : "polish-off"], true)
  }

  function soundsToggle() {
    var on = !soundsOn
    soundsOn = on
    exec(["omarchy-dictation-cornerstone", on ? "sounds-on" : "sounds-off"], true)
  }

  function setStyle(v) {
    if (["natural", "chat", "email", "code"].indexOf(v) < 0 || v === styleName) return
    styleName = v
    exec(["omarchy-dictation-cornerstone", "style", v], true)
  }

  function setEngine(v) {
    if (v !== "wispr" && v !== "cornerstone") return
    if ((v === "wispr") === (engineName === "wispr")) return
    engineName = v === "wispr" ? "wispr" : "qwen"
    exec(["omarchy-dictation-cornerstone", "engine", v], true)
  }

  function setKey(v) {
    if (["right-alt", "right-ctrl", "right-super"].indexOf(v) < 0 || v === pttKey) return
    pttKey = v
    exec(["omarchy-dictation-cornerstone", "key", v], true)
  }

  function setOverlay(v) {
    if (["both", "glow", "pill", "off"].indexOf(v) < 0 || v === overlayStyle) return
    overlayStyle = v
    exec([
      "bash", "-c",
      "mkdir -p \"$1\"; f=\"$1/config.json\"; [ -f \"$f\" ] || echo '{}' > \"$f\"; tmp=$(mktemp) && jq --arg v \"$2\" '.overlay_style = $v' \"$f\" > \"$tmp\" && mv \"$tmp\" \"$f\" && chmod 600 \"$f\"",
      "sh", configDir, v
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
    function result(kind: string): string { service.showResult(kind, kind === "typed" ? "Preview" : kind === "failed" ? "Audio kept. Retry is in the menu." : "Nothing was typed"); return kind }
    function refresh(): string { service.probeStatus(); service.refreshConfig(); return "ok" }
  }
}

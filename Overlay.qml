import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Cornerstone dictation visual overlay:
// - Voice-reactive theme-colored edge glow along the bottom and lower sides
//   of the focused screen (with a sharp neon scanline and scanning sweep while
//   transcribing/polishing).
// - Compact Cornerstone HUD pill at bottom center with keystone mark, live
//   13-bar symmetrical waveform, and status / elapsed timer.
//
// Visual-only click-through layer-shell surface (never takes focus or blocks input).
Item {
  id: overlay

  required property var service

  // Preview mode allows testing the effect without starting a real recording.
  property string previewPhase: "" // "" | "recording" | "processing"
  property real previewLevel: 0.0
  property var previewBars: [0.12, 0.18, 0.28, 0.42, 0.55, 0.70, 0.82, 0.70, 0.55, 0.42, 0.28, 0.18, 0.12]
  property int previewSeconds: 0

  readonly property string styleMode: service ? service.overlayStyle : "both" // both | glow | pill | off
  readonly property bool enabledBySetting: styleMode !== "off"
  readonly property bool showGlow: styleMode === "both" || styleMode === "glow"
  readonly property bool showPill: styleMode === "both" || styleMode === "pill"

  readonly property string effectiveState: previewPhase !== "" ? previewPhase : (service ? service.state : "idle")
  readonly property bool isRecording: effectiveState === "recording"
  readonly property bool isProcessing: effectiveState === "processing"
  readonly property bool active: enabledBySetting && (isRecording || isProcessing)

  // Keep OverlayWindow mapped slightly past active -> false so exit fade completes.
  property bool windowMapped: false
  onActiveChanged: {
    if (active) {
      unmapTimer.stop()
      windowMapped = true
    } else {
      unmapTimer.restart()
    }
  }
  Timer {
    id: unmapTimer
    interval: Math.max(20, Style.duration(180))
    repeat: false
    onTriggered: if (!overlay.active) overlay.windowMapped = false
  }

  readonly property real rawLevel: previewPhase !== "" ? previewLevel : (service ? service.audioLevel : 0.0)
  property real smoothLevel: 0.0
  Behavior on smoothLevel {
    enabled: Style.duration(90) > 0
    NumberAnimation { duration: Style.duration(75); easing.type: Easing.OutCubic }
  }
  onRawLevelChanged: smoothLevel = Math.max(0, Math.min(1, rawLevel))

  readonly property var activeBars: previewPhase !== "" ? previewBars : (service ? service.waveBars : previewBars)

  // Live elapsed counter while recording
  property int elapsedSeconds: 0
  onIsRecordingChanged: {
    if (isRecording) elapsedSeconds = 0
  }
  Timer {
    interval: 1000
    running: overlay.isRecording && overlay.previewPhase === ""
    repeat: true
    onTriggered: overlay.elapsedSeconds += 1
  }

  function formatElapsed(sec) {
    var m = Math.floor(sec / 60)
    var s = sec % 60
    return m + ":" + (s < 10 ? "0" + s : String(s))
  }

  // Animated phase for processing scanner sweep & wave motion
  property real animPhase: 0.0
  Timer {
    interval: 33
    running: overlay.windowMapped && (overlay.isProcessing || overlay.previewPhase !== "") && Style.duration(33) > 0
    repeat: true
    onTriggered: {
      overlay.animPhase = (overlay.animPhase + 0.085) % (Math.PI * 2)
      if (overlay.previewPhase === "recording") {
        var lvl = 0.25 + 0.55 * (0.5 + 0.5 * Math.sin(overlay.animPhase * 2.1))
          * (0.65 + 0.35 * Math.cos(overlay.animPhase * 3.7))
        overlay.previewLevel = lvl
        var bars = []
        for (var i = 0; i < 13; i++) {
          var d = Math.abs(i - 6)
          var f = 1.0 - (d / 7.5) * 0.45
          var wave = 0.5 + 0.5 * Math.sin(overlay.animPhase * 3.2 - d * 0.65)
          bars.push(Math.max(0.12, Math.min(1.0, 0.14 + lvl * f * (0.55 + 0.45 * wave))))
        }
        overlay.previewBars = bars
      }
    }
  }

  // Preview sequence: 2.2s voice-reactive listening -> 1.8s transcribing sweep -> off
  function startPreview() {
    previewSeconds = 0
    previewPhase = "recording"
    previewStageTimer.interval = 2200
    previewStageTimer.restart()
    previewTickTimer.restart()
  }
  function stopPreview() {
    previewStageTimer.stop()
    previewTickTimer.stop()
    previewPhase = ""
    previewLevel = 0.0
  }
  Timer {
    id: previewTickTimer
    interval: 1000
    repeat: true
    onTriggered: overlay.previewSeconds += 1
  }
  Timer {
    id: previewStageTimer
    repeat: false
    onTriggered: {
      if (overlay.previewPhase === "recording") {
        overlay.previewPhase = "processing"
        overlay.previewLevel = 0.0
        interval = 1800
        restart()
      } else {
        overlay.stopPreview()
      }
    }
  }

  // Theme-driven Cornerstone palette:
  // On Cyberpunk 2077: accent = #fcee0a (electric yellow), secondary = #ff4d00 / urgent,
  // bg = #0b0b0d. On any other Omarchy theme it adapts live to Commons.Color.
  readonly property color accentColor: Commons.Color.accent
  readonly property color hotColor: Qt.tint(Commons.Color.accent, Util.alpha("#FF4D00", 0.55))
  readonly property color edgePrimary: isRecording ? accentColor : accentColor
  readonly property color edgeSecondary: isRecording ? hotColor : Commons.Color.accent
  readonly property color surfaceColor: Util.alpha(Commons.Color.background, 0.93)
  readonly property color fgColor: Commons.Color.foreground
  readonly property color mutedColor: Qt.darker(fgColor, 1.45)
  readonly property string iconPath: Qt.resolvedUrl("assets/cornerstone.png")

  PanelWindow {
    id: win
    readonly property var targetScreen: {
      var screens = Quickshell.screens.filter(function(s) { return s.name !== "" && s.name !== "FALLBACK" })
      if (screens.length === 0) return null
      var focused = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
      if (focused) {
        for (var i = 0; i < screens.length; i++) {
          if (screens[i].name === focused) return screens[i]
        }
      }
      return screens[0]
    }
    screen: targetScreen
    visible: overlay.windowMapped && targetScreen !== null
    anchors { top: true; left: true; bottom: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "cornerstone-dictation-overlay"
    mask: Region {}

    Item {
      id: scene
      anchors.fill: parent
      opacity: overlay.active ? 1.0 : 0.0
      Behavior on opacity {
        NumberAnimation {
          duration: Style.duration(overlay.active ? 180 : 140)
          easing.type: Easing.OutCubic
        }
      }

      // ---- 1. Voice-reactive Cyberpunk / Cornerstone edge glow ----
      Item {
        id: glowLayer
        anchors.fill: parent
        visible: overlay.showGlow

        // Glow intensity responds strongly to voice while recording, pulses gently while processing
        readonly property real energy: overlay.isRecording
          ? (0.38 + overlay.smoothLevel * 0.62)
          : (0.34 + 0.16 * (0.5 + 0.5 * Math.sin(overlay.animPhase * 1.4)))
        readonly property real bottomGlowHeight: Math.round(Style.space(96) + overlay.smoothLevel * Style.space(76))
        readonly property real sideGlowWidth: Math.round(Style.space(62) + overlay.smoothLevel * Style.space(52))
        readonly property real sideGlowHeight: Math.round(parent.height * (0.34 + overlay.smoothLevel * 0.22))

        // Bottom edge ambient bloom
        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: glowLayer.bottomGlowHeight
          Behavior on height {
            enabled: Style.duration(80) > 0
            NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic }
          }
          gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.55; color: Util.alpha(overlay.edgePrimary, 0.08 * glowLayer.energy) }
            GradientStop { position: 0.85; color: Util.alpha(overlay.edgeSecondary, 0.22 * glowLayer.energy) }
            GradientStop { position: 1.0; color: Util.alpha(overlay.edgePrimary, 0.44 * glowLayer.energy) }
          }
        }

        // Lower-left side edge glow (climbing up from the bottom-left corner)
        Item {
          anchors.left: parent.left
          anchors.bottom: parent.bottom
          width: glowLayer.sideGlowWidth
          height: glowLayer.sideGlowHeight
          Behavior on width {
            enabled: Style.duration(80) > 0
            NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic }
          }
          Behavior on height {
            enabled: Style.duration(80) > 0
            NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic }
          }
          Rectangle {
            anchors.fill: parent
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop { position: 0.0; color: Util.alpha(overlay.edgePrimary, 0.34 * glowLayer.energy) }
              GradientStop { position: 0.35; color: Util.alpha(overlay.edgeSecondary, 0.12 * glowLayer.energy) }
              GradientStop { position: 1.0; color: "transparent" }
            }
          }
          // Soft top feather so the side glow fades smoothly upward
          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: parent.height * 0.55
            gradient: Gradient {
              orientation: Gradient.Vertical
              GradientStop { position: 0.0; color: Util.alpha(Commons.Color.background, 0.0) }
              GradientStop { position: 1.0; color: "transparent" }
            }
            visible: false
          }
          // Vertical edge neon accent line (bottom-left)
          Rectangle {
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            width: Math.max(2, Style.space(2))
            height: parent.height * 0.72
            gradient: Gradient {
              orientation: Gradient.Vertical
              GradientStop { position: 0.0; color: "transparent" }
              GradientStop { position: 0.45; color: Util.alpha(overlay.edgeSecondary, 0.55 * glowLayer.energy) }
              GradientStop { position: 1.0; color: Util.alpha(overlay.edgePrimary, 0.92 * glowLayer.energy) }
            }
          }
        }

        // Lower-right side edge glow (climbing up from the bottom-right corner)
        Item {
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          width: glowLayer.sideGlowWidth
          height: glowLayer.sideGlowHeight
          Behavior on width {
            enabled: Style.duration(80) > 0
            NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic }
          }
          Behavior on height {
            enabled: Style.duration(80) > 0
            NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic }
          }
          Rectangle {
            anchors.fill: parent
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop { position: 0.0; color: "transparent" }
              GradientStop { position: 0.65; color: Util.alpha(overlay.edgeSecondary, 0.12 * glowLayer.energy) }
              GradientStop { position: 1.0; color: Util.alpha(overlay.edgePrimary, 0.34 * glowLayer.energy) }
            }
          }
          // Vertical edge neon accent line (bottom-right)
          Rectangle {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            width: Math.max(2, Style.space(2))
            height: parent.height * 0.72
            gradient: Gradient {
              orientation: Gradient.Vertical
              GradientStop { position: 0.0; color: "transparent" }
              GradientStop { position: 0.45; color: Util.alpha(overlay.edgeSecondary, 0.55 * glowLayer.energy) }
              GradientStop { position: 1.0; color: Util.alpha(overlay.edgePrimary, 0.92 * glowLayer.energy) }
            }
          }
        }

        // Razor-crisp bottom neon bar
        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: Math.max(2, Style.space(2))
          gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Util.alpha(overlay.edgePrimary, 0.85 * glowLayer.energy) }
            GradientStop { position: 0.25; color: Util.alpha(overlay.edgeSecondary, 0.65 * glowLayer.energy) }
            GradientStop { position: 0.5; color: Util.alpha(overlay.edgePrimary, 0.98 * glowLayer.energy) }
            GradientStop { position: 0.75; color: Util.alpha(overlay.edgeSecondary, 0.65 * glowLayer.energy) }
            GradientStop { position: 1.0; color: Util.alpha(overlay.edgePrimary, 0.85 * glowLayer.energy) }
          }
        }

        // Processing mode: sleek travelling Cyberpunk scanner beam along the bottom edge
        Item {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: Style.space(22)
          visible: overlay.isProcessing
          clip: true

          Rectangle {
            readonly property real sweepPos: 0.5 + 0.5 * Math.sin(overlay.animPhase * 1.15)
            width: Math.max(Style.space(220), parent.width * 0.32)
            height: parent.height
            x: sweepPos * (parent.width - width)
            anchors.bottom: parent.bottom
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop { position: 0.0; color: "transparent" }
              GradientStop { position: 0.5; color: Util.alpha(overlay.accentColor, 0.55) }
              GradientStop { position: 1.0; color: "transparent" }
            }
          }
        }
      }

      // ---- 2. Cornerstone bottom-center HUD pill ----
      Item {
        id: hudAnchor
        visible: overlay.showPill
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Style.space(28)
        width: hudCard.width
        height: hudCard.height

        scale: overlay.active ? 1.0 : 0.96
        Behavior on scale {
          NumberAnimation {
            duration: Style.duration(overlay.active ? 180 : 120)
            easing.type: Easing.Bezier
            easing.bezierCurve: Style.easeOut
          }
        }

        // Subtle outer halo behind the HUD pill
        Rectangle {
          anchors.centerIn: hudCard
          width: hudCard.width + Style.space(12)
          height: hudCard.height + Style.space(12)
          radius: hudCard.radius + Style.space(6)
          color: Util.alpha(overlay.accentColor, overlay.isRecording
            ? (0.10 + overlay.smoothLevel * 0.16)
            : 0.10)
        }

        Rectangle {
          id: hudCard
          width: hudRow.implicitWidth + Style.space(28)
          height: Style.space(46)
          radius: Math.max(Style.cornerRadius, Style.space(8))
          color: overlay.surfaceColor
          border.width: Math.max(1, Style.space(1.5))
          border.color: overlay.isRecording
            ? Util.alpha(overlay.accentColor, 0.72 + overlay.smoothLevel * 0.28)
            : Util.alpha(overlay.accentColor, 0.65)

          // Top razor highlight line (Cornerstone / Cyberpunk accent bar)
          Rectangle {
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * 0.55
            height: 2
            radius: 1
            color: overlay.isRecording ? overlay.edgeSecondary : overlay.accentColor
            opacity: 0.9
          }

          Row {
            id: hudRow
            anchors.centerIn: parent
            spacing: Style.space(12)

            // Keystone emblem + live ring
            Item {
              width: Style.space(26)
              height: Style.space(26)
              anchors.verticalCenter: parent.verticalCenter

              Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Util.alpha(overlay.isRecording ? overlay.edgeSecondary : overlay.accentColor, 0.16)
                border.width: 1.5
                border.color: overlay.isRecording ? overlay.edgeSecondary : overlay.accentColor
              }

              Image {
                anchors.centerIn: parent
                width: Style.space(18)
                height: Style.space(18)
                source: overlay.iconPath
                sourceSize.width: 48
                sourceSize.height: 48
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
              }
            }

            // 13-bar symmetrical voice-reactive waveform / processing wave
            Row {
              id: waveRow
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(3)
              height: Style.space(24)

              Repeater {
                model: 13
                Rectangle {
                  required property int index
                  readonly property real targetFraction: {
                    if (overlay.isRecording) {
                      var arr = overlay.activeBars
                      var v = (arr && index < arr.length) ? Number(arr[index]) : 0.15
                      return Math.max(0.14, Math.min(1.0, isNaN(v) ? 0.15 : v))
                    }
                    // Processing: sleek travelling neon pulse
                    var wave = 0.5 + 0.5 * Math.sin(overlay.animPhase * 2.4 - index * 0.55)
                    return 0.18 + wave * 0.68
                  }
                  width: Math.max(2, Style.space(3))
                  height: Math.max(Style.space(4), Math.round(waveRow.height * targetFraction))
                  radius: width / 2
                  anchors.verticalCenter: parent.verticalCenter
                  color: {
                    if (overlay.isProcessing) return overlay.accentColor
                    // Center bars glow hot orange-yellow on peaks; outer bars stay sharp theme yellow
                    var dist = Math.abs(index - 6)
                    return (dist <= 2 && targetFraction > 0.55) ? overlay.hotColor : overlay.accentColor
                  }
                  opacity: 0.72 + targetFraction * 0.28

                  Behavior on height {
                    enabled: Style.duration(55) > 0
                    NumberAnimation { duration: Style.duration(55); easing.type: Easing.OutCubic }
                  }
                }
              }
            }

            // Crisp monospace status label + timer
            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: 0

              Text {
                textFormat: Text.PlainText
                text: overlay.isRecording
                  ? "LISTENING"
                  : (overlay.service && overlay.service.polishOn ? "POLISHING" : "TRANSCRIBING")
                color: overlay.accentColor
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 0.8
              }

              Text {
                textFormat: Text.PlainText
                text: overlay.isRecording
                  ? overlay.formatElapsed(overlay.previewPhase !== "" ? overlay.previewSeconds : overlay.elapsedSeconds)
                  : (overlay.service ? overlay.service.engineLabel() : "Cornerstone")
                color: overlay.mutedColor
                font.family: Style.font.family
                font.pixelSize: Math.max(9, Style.font.caption - 1)
              }
            }
          }
        }
      }
    }
  }
}

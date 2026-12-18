import QtQuick
import QtQuick.Effects
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Cornerstone dictation: bar mark and menu. All watchers, commands, the
// screen overlay and IPC live in Service.qml (one per session).
Panel {
  id: root
  moduleName: "cornerstone"
  ipcTarget: "cornerstone"
  manageIpc: false

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("cornerstone.panel") : null

  // Cornerstone brand: black, pure yellow, white.
  readonly property color yellow: "#FFFF00"
  readonly property color ink: "#000000"
  readonly property color white: "#FFFFFF"
  readonly property color red: "#FF3B4E"
  readonly property color surface: "#0B0B0D"
  readonly property color raised: "#141418"
  readonly property color line: "#2A2A33"
  readonly property color muted: "#9A9AA6"
  readonly property color faint: "#5D5D68"
  readonly property color barForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property string dictState: service ? service.state : "idle"
  readonly property string lastText: service ? service.lastText : ""
  readonly property bool polishOn: service ? service.polishOn : true
  readonly property bool soundsOn: service ? service.soundsOn : false
  readonly property string styleName: service ? service.styleName : "natural"
  readonly property string engineName: service ? service.engineName : "wispr"
  readonly property string pttKey: service ? service.pttKey : "right-alt"
  readonly property string keyText: service ? service.keyLabel() : "Right Alt"
  readonly property string overlayStyle: service ? service.overlayStyle : "both"
  readonly property bool hasApiKey: service ? service.hasApiKey : false
  readonly property bool keyJustSaved: service ? service.keyJustSaved : false

  readonly property bool recording: dictState === "recording"
  readonly property bool processing: dictState === "processing"
  readonly property bool broken: dictState === "error" || dictState === "nokey"
  readonly property bool live: recording || processing
  readonly property bool usesWispr: engineName === "wispr"

  readonly property string chipText: recording ? "Listening" : processing ? "Working" : broken ? "Problem" : "Ready"

  readonly property string hintText: {
    if (recording) return "Talk now. Text goes where your cursor is."
    if (processing) return "Tidying your words…"
    if (dictState === "nokey") return "This engine needs a Mistral key. Add it below."
    if (dictState === "error") return "The last try failed. Retry is below."
    return "or hold " + keyText + " to talk"
  }

  readonly property string barTooltip: {
    if (recording) return "Dictation · listening"
    if (processing) return "Dictation · working"
    if (dictState === "error") return "Dictation · last try failed"
    if (dictState === "nokey") return "Dictation · Mistral key missing"
    return "Dictation · hold " + keyText + " or press Alt+Space"
  }

  // Keyboard cursor runs over these rows, top to bottom.
  readonly property var rows: ["go", "engine", "style", "polish", "key", "overlay", "sounds"]
  property int cursor: -1
  property bool showApiKey: false
  property bool editKey: false

  readonly property var engineOptions: [{ value: "wispr", label: "Wispr" }, { value: "cornerstone", label: "Cornerstone" }]
  readonly property var styleOptions: [{ value: "natural", label: "Natural" }, { value: "chat", label: "Chat" }, { value: "email", label: "Email" }, { value: "code", label: "Code" }]
  readonly property var keyOptions: [{ value: "right-alt", label: "R Alt" }, { value: "right-ctrl", label: "R Ctrl" }, { value: "right-super", label: "R Super" }]
  readonly property var overlayOptions: [{ value: "both", label: "Glow + HUD" }, { value: "pill", label: "HUD" }, { value: "glow", label: "Glow" }, { value: "off", label: "Off" }]

  onOpenedChanged: {
    cursor = -1
    showApiKey = false
    editKey = false
    if (opened && service) {
      service.probeStatus()
      service.refreshConfig()
    }
  }

  function goPressed() {
    if (!service) return
    if (recording) service.dictateStop()
    else if (!processing) { service.dictateStart(); root.close() }
  }

  function pick(id, value) {
    if (!service) return
    if (id === "engine") service.setEngine(value)
    else if (id === "style") service.setStyle(value)
    else if (id === "key") service.setKey(value)
    else if (id === "overlay") service.setOverlay(value)
  }

  function segFor(id) {
    if (id === "engine") return engineSeg
    if (id === "style") return styleSeg
    if (id === "key") return keySeg
    if (id === "overlay") return overlaySeg
    return null
  }

  function activate(id) {
    if (!service) return
    if (id === "go") goPressed()
    else if (id === "polish") service.polishToggle()
    else if (id === "sounds") service.soundsToggle()
    else { var s = segFor(id); if (s) s.step(1) }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    tooltipText: root.opened ? "" : root.barTooltip
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton && root.service) root.service.dictateToggle()
      else if (buttonCode === Qt.MiddleButton && root.service) root.service.emergencyStop()
      else root.toggle()
    }

    iconComponent: Component {
      Item {
        width: 24
        height: 24

        Keystone {
          id: barMark
          anchors.centerIn: parent
          width: 20
          height: 20
          filled: root.recording
          color: root.live ? root.yellow : root.broken ? root.red : root.barForeground
          barColor: root.ink

          layer.enabled: root.recording
          layer.effect: MultiEffect {
            shadowEnabled: true
            shadowColor: root.yellow
            shadowBlur: 0.7
            shadowOpacity: 0.9
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 0
            autoPaddingEnabled: true
          }

          // Working: a slow breathe (off when animations are off).
          SequentialAnimation on opacity {
            running: root.processing && Style.duration(500) > 0
            loops: Animation.Infinite
            NumberAnimation { to: 0.4; duration: Style.duration(500); easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: Style.duration(500); easing.type: Easing.InOutSine }
            onStopped: barMark.opacity = 1.0
          }
        }
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.white
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
  }

  component SectionTitle: Text {
    textFormat: Text.PlainText
    color: root.faint
    font.family: root.fontFamily
    font.pixelSize: Math.max(10, Style.font.caption - 2)
    font.letterSpacing: 2.4
    topPadding: Style.space(6)
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(372))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(720))

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      blocked: apiKeyField.activeFocus
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        var n = root.rows.length
        if (dy !== 0) {
          root.cursor = root.cursor < 0 ? (dy > 0 ? 0 : n - 1) : (root.cursor + dy + n) % n
          return
        }
        if (dx !== 0 && root.cursor >= 0) {
          var s = root.segFor(root.rows[root.cursor])
          if (s) s.step(dx)
        }
      }
      onActivateRequested: {
        if (root.cursor >= 0) root.activate(root.rows[root.cursor])
        else root.goPressed()
      }
      onTextKey: function(t) {
        if (!root.service) return
        if (t === "d" || t === "D") root.service.dictateToggle()
        else if (t === "l" || t === "L") { root.service.openLog(); root.close() }
        else if (t === "c" || t === "C") { root.service.copyLast(); root.close() }
        else if ((t === "k" || t === "K") && !root.usesWispr) { root.editKey = true; apiKeyField.forceActiveFocus() }
      }

      clip: true

      Column {
        id: column
        width: parent.width
        spacing: Style.space(10)

        // ---- Header: mark, name, engine, state chip
        Item {
          width: parent.width
          height: Math.round(Style.space(36))

          Keystone {
            id: headMark
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(Style.space(30))
            height: width
            filled: true
            color: root.broken ? root.red : root.yellow
            barColor: root.ink
          }

          Column {
            anchors.left: headMark.right
            anchors.leftMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)
            Label { text: "Dictation"; font.pixelSize: Style.font.body; font.bold: true }
            Label { text: root.service ? root.service.engineLabel() : "Wispr Flow"; color: root.muted }
          }

          Rectangle {
            id: chip
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: chipLabel.implicitWidth + Math.round(Style.space(18))
            height: Math.round(Style.space(22))
            color: root.recording ? root.yellow : "transparent"
            border.width: 1
            border.color: root.recording || root.processing ? root.yellow : root.broken ? root.red : root.faint
            Label {
              id: chipLabel
              anchors.centerIn: parent
              text: root.chipText.toUpperCase()
              font.pixelSize: Math.max(10, Style.font.caption - 2)
              font.letterSpacing: 2
              font.bold: root.live
              color: root.recording ? root.ink : root.processing ? root.yellow : root.broken ? root.red : root.muted
            }
          }
        }

        // ---- The one big button
        Item {
          id: goBtn
          width: parent.width
          height: Math.round(Style.space(46))
          readonly property bool hot: goArea.containsMouse || root.cursor === 0

          CutBox {
            anchors.fill: parent
            cut: Math.round(Style.space(9))
            fillColor: root.recording ? root.ink : root.processing ? root.raised : (goBtn.hot ? "#FFFF66" : root.yellow)
            strokeColor: root.yellow
            strokeWidth: root.recording || root.processing ? 1.5 : 0
          }

          Row {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(10)
            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: root.recording ? "\u{F04DB}" : "\u{F036C}"
              color: root.recording || root.processing ? root.yellow : root.ink
              font.pixelSize: Style.font.body
            }
            Label {
              anchors.verticalCenter: parent.verticalCenter
              text: (root.recording ? "Stop and type" : root.processing ? "Working…" : "Start dictation").toUpperCase()
              color: root.recording || root.processing ? root.yellow : root.ink
              font.pixelSize: Style.font.body
              font.bold: true
              font.letterSpacing: 1.6
            }
          }

          Label {
            anchors.right: parent.right
            anchors.rightMargin: Style.space(16)
            anchors.verticalCenter: parent.verticalCenter
            text: "Alt + Space"
            color: root.recording || root.processing ? root.muted : Qt.rgba(0, 0, 0, 0.62)
            font.pixelSize: Math.max(10, Style.font.caption - 1)
          }

          MouseArea {
            id: goArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.processing ? Qt.ArrowCursor : Qt.PointingHandCursor
            onEntered: root.cursor = 0
            onClicked: root.goPressed()
          }
        }

        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          text: root.hintText
          color: root.broken ? root.red : root.faint
          font.pixelSize: Math.max(10, Style.font.caption - 1)
          wrapMode: Text.WordWrap
        }

        // ---- Last thing said (Cornerstone engines only: Wispr keeps its
        // own history, so text here would be from an older run)
        Rectangle {
          visible: !root.usesWispr && root.lastText.length > 0
          width: parent.width
          height: lastCol.implicitHeight + Math.round(Style.space(18))
          color: root.raised

          Rectangle { width: 2; height: parent.height; color: root.yellow }

          Column {
            id: lastCol
            anchors.left: parent.left
            anchors.leftMargin: Style.space(12)
            anchors.right: copyBtn.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(3)
            Label { text: "LAST SAID"; color: root.muted; font.pixelSize: Math.max(10, Style.font.caption - 2); font.letterSpacing: 2 }
            Label {
              width: parent.width
              text: root.lastText.replace(/\s+/g, " ")
              color: "#D9D9E0"
              wrapMode: Text.WordWrap
              maximumLineCount: 2
              elide: Text.ElideRight
            }
          }

          Rectangle {
            id: copyBtn
            anchors.right: parent.right
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(Style.space(30))
            height: width
            color: "#1C1C22"
            border.width: 1
            border.color: copyArea.containsMouse ? root.yellow : root.line
            Label {
              anchors.centerIn: parent
              text: "\u{F018F}"
              color: copyArea.containsMouse ? root.yellow : root.muted
              font.pixelSize: Style.font.body
            }
            MouseArea {
              id: copyArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: { if (root.service) root.service.copyLast(); root.close() }
            }
          }
        }

        // ---- Voice
        SectionTitle { text: "VOICE" }

        Item {
          width: parent.width
          height: engineSeg.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "Engine"; color: "#CFCFD6" }
          Seg {
            id: engineSeg
            anchors.right: parent.right
            options: root.engineOptions
            value: root.usesWispr ? "wispr" : "cornerstone"
            hasCursor: root.cursor === 1
            fontFamily: root.fontFamily
            onPicked: function(v) { root.pick("engine", v) }
          }
        }

        Item {
          width: parent.width
          height: styleSeg.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "Style"; color: "#CFCFD6" }
          Seg {
            id: styleSeg
            anchors.right: parent.right
            options: root.styleOptions
            value: root.styleName
            hasCursor: root.cursor === 2
            fontFamily: root.fontFamily
            onPicked: function(v) { root.pick("style", v) }
          }
        }

        Item {
          width: parent.width
          height: polishSw.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "Polish text"; color: "#CFCFD6" }
          Switch {
            id: polishSw
            anchors.right: parent.right
            checked: root.polishOn
            hasCursor: root.cursor === 3
            onToggled: if (root.service) root.service.polishToggle()
          }
        }

        // Mistral key: only for the Cornerstone engines, which can use it.
        Rectangle {
          visible: !root.usesWispr
          width: parent.width
          height: keyCol.implicitHeight + Math.round(Style.space(16))
          color: root.raised
          border.width: root.dictState === "nokey" || apiKeyField.activeFocus ? 1 : 0
          border.color: apiKeyField.activeFocus ? root.yellow : root.red

          Column {
            id: keyCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(8)
            spacing: Style.space(6)

            Item {
              width: parent.width
              height: keyTitle.implicitHeight
              Label { id: keyTitle; text: "Mistral key"; color: "#CFCFD6" }
              Label {
                anchors.right: parent.right
                text: root.keyJustSaved ? "Saved" : root.hasApiKey ? (root.editKey ? "Cancel" : "Saved · change") : "Add key"
                color: root.hasApiKey || root.keyJustSaved ? root.yellow : root.red
                font.bold: true
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.editKey = !root.editKey
                    if (root.editKey) apiKeyField.forceActiveFocus()
                    else keyCatcher.forceActiveFocus()
                  }
                }
              }
            }

            Row {
              visible: root.editKey || !root.hasApiKey
              width: parent.width
              spacing: Style.space(6)

              TextField {
                id: apiKeyField
                width: parent.width - saveBtn.width - Style.space(6)
                height: Math.round(Style.space(28))
                verticalPadding: Style.space(3)
                font.pixelSize: Style.font.caption
                password: true
                revealed: root.showApiKey
                placeholderText: "Paste your Mistral key"

                function commitKey() {
                  if (!root.service) return
                  if (root.service.saveApiKey(apiKeyField.text)) {
                    apiKeyField.text = ""
                    root.editKey = false
                    keyCatcher.forceActiveFocus()
                  }
                }
                onAccepted: commitKey()
                Keys.onEscapePressed: function(event) {
                  apiKeyField.text = ""
                  root.editKey = false
                  keyCatcher.forceActiveFocus()
                  event.accepted = true
                }
              }

              Rectangle {
                id: saveBtn
                readonly property bool canSave: apiKeyField.text.trim().length > 0
                width: Math.round(Style.space(52))
                height: Math.round(Style.space(28))
                color: canSave ? root.yellow : "#1C1C22"
                Label {
                  anchors.centerIn: parent
                  text: "Save"
                  color: saveBtn.canSave ? root.ink : root.faint
                  font.bold: true
                }
                MouseArea {
                  anchors.fill: parent
                  enabled: saveBtn.canSave
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: apiKeyField.commitKey()
                }
              }
            }
          }
        }

        // ---- Feel
        SectionTitle { text: "FEEL" }

        Item {
          width: parent.width
          height: keySeg.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "Talk key"; color: "#CFCFD6" }
          Seg {
            id: keySeg
            anchors.right: parent.right
            options: root.keyOptions
            value: root.pttKey
            hasCursor: root.cursor === 4
            fontFamily: root.fontFamily
            onPicked: function(v) { root.pick("key", v) }
          }
        }

        Item {
          width: parent.width
          height: overlaySeg.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "On screen"; color: "#CFCFD6" }
          Seg {
            id: overlaySeg
            anchors.right: parent.right
            options: root.overlayOptions
            value: root.overlayStyle
            hasCursor: root.cursor === 5
            fontFamily: root.fontFamily
            onPicked: function(v) { root.pick("overlay", v) }
          }
        }

        Item {
          width: parent.width
          height: soundsSw.height
          Label { anchors.verticalCenter: parent.verticalCenter; text: "Sounds"; color: "#CFCFD6" }
          Switch {
            id: soundsSw
            anchors.right: parent.right
            checked: root.soundsOn
            hasCursor: root.cursor === 6
            onToggled: if (root.service) root.service.soundsToggle()
          }
        }

        // ---- Footer
        Rectangle { width: parent.width; height: 1; color: root.line }

        Item {
          width: parent.width
          height: footRow.implicitHeight

          Row {
            id: footRow
            spacing: Style.space(16)
            Repeater {
              model: [
                { id: "preview", label: "Preview" },
                { id: "retry", label: "Retry" },
                { id: "files", label: "Files" },
                { id: "log", label: "Log" }
              ]
              Label {
                required property var modelData
                visible: modelData.id !== "retry" || root.dictState === "error"
                text: modelData.label
                color: footArea.containsMouse ? root.white : (modelData.id === "retry" ? root.yellow : root.muted)
                MouseArea {
                  id: footArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (!root.service) return
                    var id = parent.modelData.id
                    root.close()
                    if (id === "preview") root.service.previewOverlay()
                    else if (id === "retry") root.service.retryLast()
                    else if (id === "files") root.service.openConfig()
                    else if (id === "log") root.service.openLog()
                  }
                }
              }
            }
          }

          Label {
            anchors.right: parent.right
            text: "Stop everything"
            color: stopArea.containsMouse ? "#FF8590" : root.red
            MouseArea {
              id: stopArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: { if (root.service) root.service.emergencyStop(); root.close() }
            }
          }
        }
      }
    }
  }
}

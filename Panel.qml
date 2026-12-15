import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Cornerstone dictation — bar mark is the Cornerstone keystone.
// Built once per monitor; all watchers, commands, overlay, and IPC live in Service.qml.
Panel {
  id: root
  moduleName: "cornerstone"
  ipcTarget: "cornerstone"
  manageIpc: false

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("cornerstone.panel") : null
  readonly property string iconPath: Qt.resolvedUrl("assets/cornerstone.png")

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color muted: Qt.darker(foreground, 1.55)
  readonly property color hairline: Qt.darker(foreground, 2.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Cornerstone status accents (follows live theme accent)
  readonly property color brandAccent: Commons.Color.accent
  readonly property color brandOrange: "#FF4D00"
  readonly property color recordColor: brandOrange
  readonly property color workColor: brandAccent
  readonly property color errorColor: Commons.Color.urgent

  readonly property string state: service ? service.state : "idle"
  readonly property string lastText: service ? service.lastText : ""
  readonly property bool polishOn: service ? service.polishOn : true
  readonly property bool soundsOn: service ? service.soundsOn : true
  readonly property string styleName: service ? service.styleName : "natural"
  readonly property string engineName: service ? service.engineName : "local"
  readonly property string micLabel: service ? service.micLabel : ""
  readonly property string overlayStyle: service ? service.overlayStyle : "both"
  readonly property string keyText: service ? service.keyLabel() : "Right Alt"
  readonly property bool helperMissing: service ? service.helperMissing : false
  readonly property bool hasApiKey: service ? service.hasApiKey : false
  readonly property bool keyJustSaved: service ? service.keyJustSaved : false

  readonly property bool recording: state === "recording"
  readonly property bool processing: state === "processing"
  readonly property bool broken: state === "error" || state === "nokey"
  readonly property bool live: recording || processing

  readonly property string engineText: service ? service.engineLabel() : "Whisper only"
  readonly property string overlayText: service ? service.overlayLabel() : "Glow + HUD"

  readonly property string subtitleText: {
    if (engineName === "mistral") return "Mistral cloud · Voxtral STT"
    if (engineName === "qwen") return "Local Qwen · Whisper check"
    if (engineName === "cpu") return "Local CPU Whisper · Mistral polish"
    return "Local Whisper · Mistral fallback"
  }

  readonly property string statusText: {
    if (helperMissing) return "Helper not installed — see the README"
    if (state === "recording") return "Listening…"
    if (state === "processing") return polishOn ? "Transcribing + polish…" : "Transcribing…"
    if (state === "error") return "Last run failed — audio kept, tap Retry"
    if (state === "nokey") return "Mistral API key missing — paste below"
    return "Idle — hold " + keyText + " or press Alt+Space"
  }

  readonly property string statusDetail: {
    if (state === "nokey")
      return "Enter your Mistral API key below and click Save."
    if (lastText.length > 0)
      return "Last: " + lastText
    return "Alt+Space toggles · " + keyText + " push-to-talk · click icon for menu"
  }

  readonly property string barTooltip: {
    if (recording) return "Cornerstone · Listening…"
    if (processing) return "Cornerstone · Transcribing…"
    if (state === "error") return "Cornerstone · Last run failed"
    if (state === "nokey") return "Cornerstone · API key missing"
    return "Cornerstone · " + engineText
  }

  readonly property var actionRows: {
    var rows = []
    if (recording) rows.push({ id: "stop", label: "Stop listening" })
    else if (processing) rows.push({ id: "busy", label: "Working… (wait)" })
    else rows.push({ id: "start", label: "Start dictation" })
    rows.push({ id: "polish", label: polishOn ? "Polish: ON (tap to disable)" : "Polish: OFF (tap to enable)" })
    rows.push({ id: "style", label: "Style: " + styleName + " (tap to cycle)" })
    rows.push({ id: "engine", label: "Engine: " + engineText + " (tap to cycle)" })
    rows.push({ id: "ptt", label: "Key: " + keyText + " (tap to cycle)" })
    rows.push({ id: "overlay", label: "Overlay: " + overlayText + " (tap to cycle)" })
    if (overlayStyle !== "off") rows.push({ id: "preview", label: "Preview screen overlay" })
    rows.push({ id: "sounds", label: soundsOn ? "Sounds: ON (tap to disable)" : "Sounds: OFF (tap to enable)" })
    if (micLabel.length > 0) rows.push({ id: "mic", label: "Mic: " + micLabel + " (tap for config)" })
    if (lastText.length > 0) rows.push({ id: "copy", label: "Copy last transcript" })
    if (state === "error") rows.push({ id: "retry", label: "Retry last recording" })
    rows.push({ id: "cfg", label: "Open config / vocab files" })
    rows.push({ id: "log", label: "Open last log" })
    return rows
  }

  property int cursor: -1
  property bool showApiKey: false

  onOpenedChanged: {
    cursor = -1
    showApiKey = false
    if (opened && service) {
      service.probeStatus()
      service.refreshConfig()
    }
  }

  function runAction(id) {
    if (!service || id === "busy") return
    if (id === "start") { service.dictateStart(); root.close() }
    else if (id === "stop") service.dictateStop()
    else if (id === "polish") service.polishToggle()
    else if (id === "style") service.cycleStyle()
    else if (id === "engine") service.cycleEngine()
    else if (id === "ptt") service.cycleKey()
    else if (id === "overlay") service.cycleOverlayStyle()
    else if (id === "preview") { root.close(); service.previewOverlay() }
    else if (id === "sounds") service.soundsToggle()
    else if (id === "mic") { service.openConfig(); root.close() }
    else if (id === "copy") { service.copyLast(); root.close() }
    else if (id === "retry") { service.retryLast(); root.close() }
    else if (id === "cfg") { service.openConfig(); root.close() }
    else if (id === "log") { service.openLog(); root.close() }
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
        clip: true

        // Cornerstone keystone mark
        Image {
          id: mark
          anchors.centerIn: parent
          width: 24
          height: 24
          source: root.iconPath
          sourceSize.width: 64
          sourceSize.height: 64
          fillMode: Image.PreserveAspectFit
          smooth: true
          mipmap: true
          asynchronous: true
          opacity: root.state === "nokey" ? 0.4 : 1.0
          Behavior on opacity {
            NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
          }
          // Pulse while listening / processing (respects reduceMotion)
          SequentialAnimation on opacity {
            running: root.live && Style.duration(320) > 0
            loops: Animation.Infinite
            NumberAnimation { to: 0.35; duration: Style.duration(320); easing.type: Easing.InOutQuad }
            NumberAnimation { to: 1.0; duration: Style.duration(320); easing.type: Easing.InOutQuad }
            onStopped: mark.opacity = root.state === "nokey" ? 0.4 : 1.0
          }
        }

        // Accent ring while live (orange listen / accent process)
        Rectangle {
          anchors.fill: parent
          radius: width / 2
          color: "transparent"
          border.width: root.live ? 1.5 : 0
          border.color: root.recording ? root.recordColor : root.workColor
          opacity: root.live ? 0.9 : 0
          Behavior on opacity {
            NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
          }
        }

        // Tiny error pip
        Rectangle {
          visible: root.broken
          width: 6
          height: 6
          radius: 3
          anchors.right: parent.right
          anchors.top: parent.top
          color: root.state === "nokey" ? root.muted : root.errorColor
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(356))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(680))

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      blocked: apiKeyField.activeFocus
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onMoveRequested: function(dx, dy) {
        if (dy === 0) return
        var n = root.actionRows.length
        if (n <= 0) return
        root.cursor = root.cursor < 0 ? (dy > 0 ? 0 : n - 1) : (root.cursor + dy + n) % n
      }
      onActivateRequested: {
        if (root.cursor >= 0 && root.cursor < root.actionRows.length)
          root.runAction(root.actionRows[root.cursor].id)
      }
      onTextKey: function(t) {
        if (!root.service) return
        if (t === "d" || t === "D") root.service.dictateToggle()
        else if (t === "l" || t === "L") { root.service.openLog(); root.close() }
        else if (t === "k" || t === "K") apiKeyField.forceActiveFocus()
        else if (t === "c" || t === "C") { root.service.copyLast(); root.close() }
      }

      clip: true

      Column {
        id: column
        anchors.fill: parent
        spacing: Style.space(10)

        Row {
          spacing: Style.space(10)
          Image {
            width: 36
            height: 36
            source: root.iconPath
            sourceSize.width: 72
            sourceSize.height: 72
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            anchors.verticalCenter: parent.verticalCenter
          }
          Column {
            spacing: Style.space(2)
            anchors.verticalCenter: parent.verticalCenter
            Text {
              textFormat: Text.PlainText
              text: "Cornerstone"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: root.subtitleText
              color: root.muted
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          text: root.statusText
          color: root.recording ? root.recordColor
               : root.processing ? root.workColor
               : root.broken ? root.errorColor
               : root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: root.live
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: root.statusDetail.replace(/\s+/g, " ")
          wrapMode: Text.WordWrap
          maximumLineCount: 3
          elide: Text.ElideRight
          color: root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        // ---- Inline masked Mistral API key box ----
        Rectangle {
          width: parent.width
          height: keyBoxCol.implicitHeight + Style.space(16)
          radius: Style.space(6)
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
          border.width: root.state === "nokey" || apiKeyField.activeFocus ? 1 : 0
          border.color: apiKeyField.activeFocus ? Commons.Color.accent : root.errorColor

          Column {
            id: keyBoxCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(8)
            spacing: Style.space(6)

            Item {
              width: parent.width
              height: keyTitle.implicitHeight

              Text {
                id: keyTitle
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Mistral API Key"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.keyJustSaved ? "Saved ✓" : (root.hasApiKey ? "Saved" : "Missing")
                color: root.keyJustSaved || root.hasApiKey ? Commons.Color.accent : root.errorColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              TextField {
                id: apiKeyField
                readonly property real buttonsWidth: eyeBtn.width + saveBtn.width + (clearBtn.visible ? clearBtn.width + Style.space(6) : 0) + Style.space(12)
                width: Math.max(Style.space(120), parent.width - buttonsWidth)
                height: Style.space(28)
                verticalPadding: Style.space(3)
                font.pixelSize: Style.font.caption
                password: true
                revealed: root.showApiKey
                placeholderText: root.hasApiKey ? "Paste new key to replace…" : "Paste Mistral API key…"

                function commitKey() {
                  if (!root.service) return
                  if (root.service.saveApiKey(apiKeyField.text)) {
                    apiKeyField.text = ""
                    root.showApiKey = false
                    keyCatcher.forceActiveFocus()
                  }
                }

                onAccepted: commitKey()
                Keys.onEscapePressed: function(event) {
                  apiKeyField.text = ""
                  keyCatcher.forceActiveFocus()
                  event.accepted = true
                }
              }

              // Show / hide eye toggle
              Rectangle {
                id: eyeBtn
                width: Style.space(28)
                height: Style.space(28)
                radius: Style.space(5)
                color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, eyeArea.containsMouse ? 0.22 : 0.12)
                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: root.showApiKey ? "\u{F0209}" : "\u{F0208}"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                }
                MouseArea {
                  id: eyeArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.showApiKey = !root.showApiKey
                }
              }

              // Save button
              Rectangle {
                id: saveBtn
                readonly property bool canSave: apiKeyField.text.trim().length > 0
                width: Style.space(48)
                height: Style.space(28)
                radius: Style.space(5)
                color: canSave
                  ? Util.alpha(Commons.Color.accent, saveArea.containsMouse ? 1.0 : 0.88)
                  : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10)
                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "Save"
                  color: saveBtn.canSave ? Commons.Color.background : root.muted
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                MouseArea {
                  id: saveArea
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: saveBtn.canSave
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: apiKeyField.commitKey()
                }
              }

              // Clear button (shown only when a key is saved)
              Rectangle {
                id: clearBtn
                visible: root.hasApiKey
                width: Style.space(44)
                height: Style.space(28)
                radius: Style.space(5)
                color: Util.alpha(root.errorColor, clearArea.containsMouse ? 0.35 : 0.18)
                Text {
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "Clear"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                MouseArea {
                  id: clearArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: if (root.service) root.service.clearApiKey()
                }
              }
            }
          }
        }

        // Emergency stop: always here, kills recorder + jobs, frees memory.
        Rectangle {
          width: parent.width
          height: Style.space(32)
          radius: Style.space(6)
          color: Util.alpha(root.errorColor, stopArea.containsMouse ? 0.95 : 0.78)
          Behavior on color { ColorAnimation { duration: Style.duration(120) } }
          Text {
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: "■  Emergency stop (kill dictation, free memory)"
            color: "#FFFFFF"
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          MouseArea {
            id: stopArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: { if (root.service) root.service.emergencyStop(); root.close() }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: root.hairline
        }

        Column {
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.actionRows
            Rectangle {
              required property var modelData
              required property int index
              readonly property bool busy: modelData.id === "busy"
              readonly property bool focused: root.cursor === index
              width: parent.width
              height: Style.space(28)
              radius: Style.space(6)
              color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b,
                             busy ? 0.08 : (rowArea.containsMouse || focused ? 0.2 : 0.12))
              border.width: focused ? 1 : 0
              border.color: Commons.Color.accent
              opacity: busy ? 0.55 : 1.0
              Behavior on color { ColorAnimation { duration: Style.duration(120) } }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                textFormat: Text.PlainText
                text: modelData.label
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                width: parent.width - Style.space(20)
              }
              MouseArea {
                id: rowArea
                anchors.fill: parent
                hoverEnabled: true
                enabled: !busy
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onEntered: root.cursor = index
                onClicked: root.runAction(modelData.id)
              }
            }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: root.hairline
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: "Hold " + root.keyText + " = talk · Alt+Space = toggle · Shift+K = API key · j/k + Enter navigate · Middle-click = stop"
          wrapMode: Text.WordWrap
          color: root.muted
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}

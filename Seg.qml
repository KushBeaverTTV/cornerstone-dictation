import QtQuick
import qs.Commons

// Segmented picker: one box, options side by side, the chosen one solid yellow.
Item {
  id: seg

  property var options: []          // [{ value, label }]
  property string value: ""
  property bool hasCursor: false
  property string fontFamily: Style.font.family
  property real fontSize: Style.font.caption
  property color accent: "#FFFF00"
  property color ink: "#000000"
  property color foreground: "#FFFFFF"
  property color muted: "#9A9AA6"
  property color line: "#2A2A33"

  signal picked(string value)

  implicitWidth: row.implicitWidth + 2
  implicitHeight: Math.round(Style.space(26))

  function step(delta) {
    var n = options.length
    if (n === 0) return
    var i = -1
    for (var k = 0; k < n; k++) if (options[k].value === value) i = k
    var next = i < 0 ? 0 : (i + delta + n) % n
    picked(options[next].value)
  }

  Rectangle {
    anchors.fill: parent
    color: "transparent"
    border.width: 1
    border.color: seg.hasCursor ? seg.accent : seg.line
  }

  Row {
    id: row
    x: 1
    y: 1
    height: seg.height - 2

    Repeater {
      model: seg.options
      Rectangle {
        id: cell
        required property var modelData
        required property int index
        readonly property bool chosen: modelData.value === seg.value
        width: label.implicitWidth + Math.round(Style.space(16))
        height: row.height
        color: chosen ? seg.accent : (area.containsMouse ? Qt.rgba(1, 1, 1, 0.07) : "transparent")
        Behavior on color { ColorAnimation { duration: Style.duration(120) } }

        Rectangle {
          visible: cell.index > 0 && !cell.chosen
          width: 1
          height: parent.height
          color: seg.line
        }

        Text {
          id: label
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: cell.modelData.label
          color: cell.chosen ? seg.ink : (area.containsMouse ? seg.foreground : seg.muted)
          font.family: seg.fontFamily
          font.pixelSize: seg.fontSize
          font.bold: cell.chosen
        }

        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: seg.picked(cell.modelData.value)
        }
      }
    }
  }
}

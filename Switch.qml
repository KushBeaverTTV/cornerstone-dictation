import QtQuick
import qs.Commons

// Square on/off switch: yellow knob on the right when on.
Item {
  id: sw

  property bool checked: false
  property bool hasCursor: false
  property color accent: "#FFFF00"
  property color off: "#5D5D68"

  signal toggled()

  implicitWidth: Math.round(Style.space(38))
  implicitHeight: Math.round(Style.space(20))

  Rectangle {
    anchors.fill: parent
    color: "#000000"
    border.width: 1
    border.color: sw.checked || sw.hasCursor || area.containsMouse ? sw.accent : sw.off
  }

  Rectangle {
    width: sw.height - Math.round(Style.space(8))
    height: width
    y: Math.round((sw.height - height) / 2)
    x: sw.checked ? sw.width - width - Math.round(Style.space(4)) : Math.round(Style.space(4))
    color: sw.checked ? sw.accent : sw.off
    Behavior on x { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: sw.toggled()
  }
}

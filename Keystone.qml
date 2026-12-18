import QtQuick
import QtQuick.Shapes

// Cornerstone keystone mark with three sound bars, drawn as vectors so it is
// sharp at any size. filled: solid wedge with dark bars (listening);
// otherwise an outlined wedge with bars in the same color.
Item {
  id: mark

  property color color: "#FFFFFF"
  property color barColor: "#000000"
  property bool filled: false
  property real stroke: Math.max(1.4, width * 0.075)

  implicitWidth: 24
  implicitHeight: 24

  // Wedge corners on a 32-unit grid.
  readonly property real u: width / 32
  readonly property real inset: filled ? 0 : stroke / 2

  Shape {
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      fillColor: mark.filled ? mark.color : "transparent"
      strokeColor: mark.filled ? "transparent" : mark.color
      strokeWidth: mark.filled ? 0 : mark.stroke
      joinStyle: ShapePath.MiterJoin
      startX: 5 * mark.u + mark.inset; startY: 4 * mark.u + mark.inset
      PathLine { x: 27 * mark.u - mark.inset; y: 4 * mark.u + mark.inset }
      PathLine { x: 23 * mark.u - mark.inset; y: 28 * mark.u - mark.inset }
      PathLine { x: 9 * mark.u + mark.inset; y: 28 * mark.u - mark.inset }
      PathLine { x: 5 * mark.u + mark.inset; y: 4 * mark.u + mark.inset }
    }
  }

  Repeater {
    model: [[11, 13, 7], [14.8, 9.5, 14], [18.6, 12, 9]]
    Rectangle {
      required property var modelData
      x: modelData[0] * mark.u
      y: modelData[1] * mark.u
      width: 2.4 * mark.u
      height: modelData[2] * mark.u
      color: mark.filled ? mark.barColor : mark.color
      antialiasing: true
    }
  }
}

import QtQuick
import QtQuick.Shapes

// A box with the Cornerstone cut corners (top-left and bottom-right).
Item {
  id: box

  property real cut: 8
  property color fillColor: "transparent"
  property color strokeColor: "transparent"
  property real strokeWidth: 0

  readonly property real h: strokeWidth / 2

  Shape {
    anchors.fill: parent
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      fillColor: box.fillColor
      strokeColor: box.strokeWidth > 0 ? box.strokeColor : "transparent"
      strokeWidth: box.strokeWidth
      joinStyle: ShapePath.MiterJoin
      startX: box.cut; startY: box.h
      PathLine { x: box.width - box.h; y: box.h }
      PathLine { x: box.width - box.h; y: box.height - box.cut }
      PathLine { x: box.width - box.cut; y: box.height - box.h }
      PathLine { x: box.h; y: box.height - box.h }
      PathLine { x: box.h; y: box.cut }
      PathLine { x: box.cut; y: box.h }
    }
  }
}

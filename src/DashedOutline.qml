import QtQuick
import QtQuick.Shapes

// Dotted rounded-rectangle outline, used to mark a message that will be sent later
// (the armed composer and pending scheduled bubbles).
Shape {
    id: outline
    property color color: "white"
    property real radius: 12
    property real lineWidth: 1.5
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        strokeColor: outline.color
        strokeWidth: outline.lineWidth
        strokeStyle: ShapePath.DashLine
        dashPattern: [2.5, 2.5]
        capStyle: ShapePath.RoundCap
        fillColor: "transparent"
        PathRectangle {
            x: outline.lineWidth / 2
            y: outline.lineWidth / 2
            width: Math.max(0, outline.width - outline.lineWidth)
            height: Math.max(0, outline.height - outline.lineWidth)
            radius: Math.max(0, Math.min(outline.radius, (outline.height - outline.lineWidth) / 2))
        }
    }
}

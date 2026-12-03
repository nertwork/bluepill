import QtQuick
import QtQuick.Shapes

// Dotted rounded-rectangle outline, used to mark a message that will be sent later
// (the armed composer and pending scheduled bubbles).
// Built from PathLine/PathArc so it loads on Qt 6.4 (PathRectangle needs Qt 6.8).
Shape {
    id: outline
    property color color: "white"
    property real radius: 12
    property real lineWidth: 1.5
    antialiasing: true

    readonly property real _l: lineWidth / 2
    readonly property real _t: lineWidth / 2
    readonly property real _r: Math.max(_l, width - lineWidth / 2)
    readonly property real _b: Math.max(_t, height - lineWidth / 2)
    readonly property real _rad: Math.max(0, Math.min(radius, (_r - _l) / 2, (_b - _t) / 2))

    ShapePath {
        strokeColor: outline.color
        strokeWidth: outline.lineWidth
        strokeStyle: ShapePath.DashLine
        dashPattern: [2.5, 2.5]
        capStyle: ShapePath.RoundCap
        fillColor: "transparent"
        startX: outline._l + outline._rad
        startY: outline._t
        PathLine { x: outline._r - outline._rad; y: outline._t }
        PathArc { x: outline._r; y: outline._t + outline._rad; radiusX: outline._rad; radiusY: outline._rad }
        PathLine { x: outline._r; y: outline._b - outline._rad }
        PathArc { x: outline._r - outline._rad; y: outline._b; radiusX: outline._rad; radiusY: outline._rad }
        PathLine { x: outline._l + outline._rad; y: outline._b }
        PathArc { x: outline._l; y: outline._b - outline._rad; radiusX: outline._rad; radiusY: outline._rad }
        PathLine { x: outline._l; y: outline._t + outline._rad }
        PathArc { x: outline._l + outline._rad; y: outline._t; radiusX: outline._rad; radiusY: outline._rad }
    }
}

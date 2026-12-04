import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Shapes

// Icon-only toolbar button: no border, see-through until hovered, glyph in the theme color,
// description on hover. `iconPath` is a 24×24 SVG path (Material Design Icons).
// variant: "plain" (default), "primary" (filled accent circle, like the composer's Send),
// "danger" (turns red on hover).
Controls.Button {
    id: control

    property string iconPath: ""
    property string variant: "plain"
    property bool active: false
    property string tip: ""
    property int iconSize: 18

    implicitWidth: 32
    implicitHeight: 32
    padding: 0
    opacity: enabled ? 1.0 : 0.4
    hoverEnabled: true
    focusPolicy: Qt.TabFocus
    Accessible.name: tip
    display: Controls.AbstractButton.IconOnly

    readonly property color glyphColor: {
        if (variant === "primary") return theme.onAccent  // readable on light and dark accents
        if (variant === "danger" && (hovered || down)) return theme.red
        if (active || hovered || down) return theme.accent
        return theme.foreground
    }

    background: Rectangle {
        radius: control.variant === "primary" ? width / 2 : 8
        color: {
            if (control.variant === "primary")
                return control.down ? Qt.darker(theme.accent, 1.15) : (control.hovered ? Qt.lighter(theme.accent, 1.1) : theme.accent)
            if (control.variant === "danger" && (control.hovered || control.down))
                return Qt.rgba(theme.red.r, theme.red.g, theme.red.b, control.down ? 0.28 : 0.18)
            if (control.down) return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
            if (control.hovered || control.active) return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.16)
            return "transparent"
        }
        border.width: control.visualFocus ? 1 : 0
        border.color: control.variant === "primary" ? theme.onAccent : theme.accent  // contrasts with the accent fill
    }

    contentItem: Item {
        Shape {
            anchors.centerIn: parent
            // MDI paths are drawn on a 24x24 grid; scale the item, not the ShapePath
            // (ShapePath.scale and Shape.preferredRendererType need Qt 6.6+; CI builds on 6.4)
            width: 24
            height: 24
            scale: control.iconSize / 24
            antialiasing: true
            ShapePath {
                strokeWidth: 0
                strokeColor: "transparent"
                fillColor: control.glyphColor
                PathSvg { path: control.iconPath }
            }
        }
    }

    HoverHandler {
        enabled: control.enabled
        cursorShape: Qt.PointingHandCursor
    }

    Controls.ToolTip.visible: hovered && tip.length > 0
    Controls.ToolTip.text: tip
    Controls.ToolTip.delay: 400
}

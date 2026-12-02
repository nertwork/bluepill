import QtQuick
import QtQuick.Controls as Controls

// Reusable themed button using app theme tokens (`theme` context property).
// Subclasses Controls.Button so Accessible, ToolTip, enabled, objectName,
// onClicked, and keyboard Space/Enter activation work identically to Qt Button.
Controls.Button {
    id: control

    property string variant: "secondary" // "secondary" | "primary" | "danger" | "close"
    property bool active: false
    property bool compact: false
    property int radius: 7

    implicitHeight: compact ? 30 : 32
    topPadding: 4
    bottomPadding: 4
    leftPadding: compact ? 10 : 12
    rightPadding: compact ? 10 : 12
    font.pixelSize: compact ? (theme.fontSize - 2) : (theme.fontSize - 1)
    font.bold: true
    opacity: enabled ? 1.0 : 0.45

    readonly property color resolvedBackgroundColor: {
        if (variant === "primary") {
            if (control.down) return Qt.darker(theme.accent, 1.12)
            return control.hovered ? Qt.lighter(theme.accent, 1.1) : theme.accent
        }
        if (variant === "danger") {
            if (control.down) return Qt.darker(theme.red, 1.28)
            return control.hovered ? theme.red : Qt.darker(theme.red, 1.18)
        }
        if (variant === "close") {
            if (control.down) return Qt.darker(theme.red, 1.2)
            return control.hovered ? theme.red : theme.lighterBackground
        }
        if (control.down) return Qt.darker(theme.selection, 1.12)
        return control.hovered ? theme.selection : theme.lighterBackground
    }

    readonly property color resolvedBorderColor: {
        if (variant === "primary") return theme.accent
        if (variant === "danger") return theme.red
        if (variant === "close") return (control.hovered || control.down) ? theme.red : theme.subtleBorder
        return (control.active || control.activeFocus) ? theme.accent : theme.subtleBorder
    }

    readonly property color resolvedTextColor: {
        if (variant === "primary") return theme.onAccent
        if (variant === "danger") return theme.onAccent
        if (variant === "close") return (control.hovered || control.down) ? theme.onAccent : theme.brightForeground
        return control.active ? theme.accent : theme.brightForeground
    }

    HoverHandler {
        enabled: control.enabled
        cursorShape: Qt.PointingHandCursor
    }

    contentItem: Text {
        text: control.text
        textFormat: Text.PlainText
        font: control.font
        color: control.resolvedTextColor
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        implicitWidth: 32
        implicitHeight: control.compact ? 30 : 32
        radius: control.radius
        color: control.resolvedBackgroundColor
        border.width: control.variant === "primary" ? 0 : 1
        border.color: control.resolvedBorderColor
    }
}

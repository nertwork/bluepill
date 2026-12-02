import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Layouts

// Reusable modal confirmation dialog rendered in Overlay.overlay (z: 1000) so
// it always appears above iCloud Popups and the Photo/Video Viewer.
Controls.Popup {
    id: confirmPopup

    property string title: ""
    property string message: ""
    property string confirmText: i18n.tr("Delete")
    property string cancelText: i18n.tr("Cancel")
    property string confirmVariant: "danger"
    property var onConfirmCallback: null

    signal confirmed()

    function ask(titleText, bodyText, confirmLabel, callback) {
        title = titleText || ""
        message = bodyText || ""
        confirmText = confirmLabel || i18n.tr("Delete")
        onConfirmCallback = callback || null
        open()
    }

    modal: true
    focus: true
    parent: Controls.Overlay.overlay
    anchors.centerIn: parent
    z: 1000
    padding: 22
    width: Math.min(460, Math.max(320, (Controls.Overlay.overlay ? Controls.Overlay.overlay.width : 500) - 32))
    closePolicy: Controls.Popup.CloseOnEscape | Controls.Popup.CloseOnPressOutside
    onClosed: onConfirmCallback = null

    Controls.Overlay.modal: Rectangle {
        color: theme.modalScrim
    }

    background: Rectangle {
        radius: theme.radius + 4
        color: theme.darkerBackground
        border.width: 1
        border.color: theme.red
    }

    contentItem: ColumnLayout {
        spacing: 14

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Text {
                objectName: "confirmPopupTitle"
                Layout.fillWidth: true
                text: confirmPopup.title
                textFormat: Text.PlainText
                font.pixelSize: theme.fontSize + 3
                font.bold: true
                color: theme.red
                elide: Text.ElideRight
            }
        }

        Text {
            objectName: "confirmPopupMessage"
            Layout.fillWidth: true
            wrapMode: Text.WordWrap
            text: confirmPopup.message
            textFormat: Text.PlainText
            font.pixelSize: theme.fontSize - 1
            color: theme.foreground
            opacity: 0.9
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 6
            spacing: 10

            Item { Layout.fillWidth: true }

            ThemedButton {
                id: cancelBtn
                objectName: "confirmPopupCancelBtn"
                variant: "secondary"
                text: confirmPopup.cancelText
                onClicked: {
                    confirmPopup.onConfirmCallback = null
                    confirmPopup.close()
                }
            }

            ThemedButton {
                id: confirmBtn
                objectName: "confirmPopupConfirmBtn"
                variant: confirmPopup.confirmVariant
                text: confirmPopup.confirmText
                onClicked: {
                    var cb = confirmPopup.onConfirmCallback
                    confirmPopup.onConfirmCallback = null
                    confirmPopup.close()
                    confirmPopup.confirmed()
                    if (typeof cb === "function") {
                        cb()
                    }
                }
            }
        }
    }
}

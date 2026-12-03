import QtQuick

// iMessage-style typing bubble: three dots that pulse in sequence.
// Used in the sidebar row and at the bottom of the open conversation.
Rectangle {
    id: typing
    property color bubbleColor: "#3a3a3c"
    property color dotColor: "#8e8e93"
    property real dotSize: 7
    readonly property real spacing: dotSize * 0.7

    implicitWidth: dotSize * 3 + spacing * 2 + dotSize * 2.4
    implicitHeight: dotSize * 2.6
    radius: height / 2
    color: bubbleColor
    Accessible.role: Accessible.StaticText
    Accessible.name: qsTr("Typing")

    Row {
        anchors.centerIn: parent
        spacing: typing.spacing
        Repeater {
            model: 3
            delegate: Rectangle {
                required property int index
                width: typing.dotSize
                height: typing.dotSize
                radius: width / 2
                color: typing.dotColor
                opacity: 0.35
                SequentialAnimation on opacity {
                    running: typing.visible
                    loops: Animation.Infinite
                    PauseAnimation { duration: index * 180 }
                    NumberAnimation { to: 1.0; duration: 300; easing.type: Easing.InOutQuad }
                    NumberAnimation { to: 0.35; duration: 300; easing.type: Easing.InOutQuad }
                    PauseAnimation { duration: (2 - index) * 180 + 240 }
                }
            }
        }
    }
}

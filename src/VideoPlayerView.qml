import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtMultimedia

// Optional QtMultimedia video player loaded dynamically from Main.qml so the app
// still starts cleanly on systems without qml6-module-qtmultimedia.
// Uses Qt 6.4+ compatible MediaPlayer API (playbackState === MediaPlayer.PlayingState).
Item {
    id: rootView
    objectName: "videoPlayerView"

    property url source: ""
    property string posterUrl: ""
    property string fileName: ""
    property string attachmentGuid: ""
    property bool autoPlay: true
    property bool muted: false
    property bool hasError: false
    property string errorText: ""

    readonly property bool isPlaying: player.playbackState === MediaPlayer.PlayingState

    signal openExternallyRequested()

    function formatTime(ms) {
        var totalSec = Math.max(0, Math.floor(Number(ms || 0) / 1000))
        var mins = Math.floor(totalSec / 60)
        var secs = totalSec % 60
        return (mins < 10 ? "0" : "") + mins + ":" + (secs < 10 ? "0" : "") + secs
    }

    function togglePlayPause() {
        if (rootView.hasError) return
        if (player.playbackState === MediaPlayer.PlayingState) {
            player.pause()
        } else {
            if (player.mediaStatus === MediaPlayer.EndOfMedia) {
                player.position = 0
            }
            player.play()
        }
    }

    function stopPlayback() {
        player.stop()
    }

    onSourceChanged: {
        hasError = false
        errorText = ""
        player.stop()
        if (String(source).length > 0 && autoPlay) {
            Qt.callLater(function() {
                if (String(rootView.source).length > 0 && !rootView.hasError) {
                    player.play()
                }
            })
        }
    }

    onVisibleChanged: {
        if (!visible) player.stop()
    }

    Component.onDestruction: {
        player.stop()
    }

    AudioOutput {
        id: audioOut
        muted: rootView.muted
        volume: rootView.muted ? 0.0 : 1.0
    }

    MediaPlayer {
        id: player
        source: rootView.source
        videoOutput: videoOut
        audioOutput: audioOut
        onErrorOccurred: function(error, errorString) {
            rootView.hasError = true
            rootView.errorText = errorString || i18n.tr("Unable to play video in-app.")
        }
    }

    Rectangle {
        anchors.fill: parent
        color: theme.darkerBackground

        VideoOutput {
            id: videoOut
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: controlsBar.top
            fillMode: VideoOutput.PreserveAspectFit
        }

        Image {
            id: posterImage
            anchors.fill: videoOut
            source: rootView.posterUrl
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: true
            autoTransform: true
            visible: rootView.posterUrl.length > 0
                     && status === Image.Ready
                     && (rootView.hasError
                         || player.mediaStatus === MediaPlayer.NoMedia
                         || player.mediaStatus === MediaPlayer.LoadingMedia
                         || (player.playbackState === MediaPlayer.StoppedState && player.position === 0))
        }

        MouseArea {
            anchors.fill: videoOut
            cursorShape: Qt.PointingHandCursor
            onClicked: rootView.togglePlayPause()
        }

        // Downloading / loading indicator while waiting for local video cache
        Rectangle {
            objectName: "videoPlayerLoadingOverlay"
            visible: !rootView.hasError && String(rootView.source).length === 0
            anchors.centerIn: videoOut
            width: Math.min(300, parent.width - 32)
            height: 76
            radius: theme.radius + 2
            color: theme.darkBackground
            border.width: 1
            border.color: theme.subtleBorder
            ColumnLayout {
                anchors.centerIn: parent
                spacing: 6
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "🎬 " + i18n.tr("Downloading video...")
                    textFormat: Text.PlainText
                    font.pixelSize: theme.fontSize
                    font.bold: true
                    color: theme.brightForeground
                }
                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: rootView.fileName || i18n.tr("Preparing playback...")
                    textFormat: Text.PlainText
                    font.pixelSize: theme.fontSize - 3
                    color: theme.darkForeground
                    elide: Text.ElideMiddle
                }
            }
        }

        // Centered play indicator when paused/stopped
        Rectangle {
            visible: !rootView.hasError && !rootView.isPlaying && String(rootView.source).length > 0
            anchors.centerIn: videoOut
            width: 64
            height: 64
            radius: 32
            color: theme.overlayBackground
            border.width: 2
            border.color: theme.accent
            Text {
                anchors.centerIn: parent
                anchors.horizontalCenterOffset: 2
                text: "▶"
                font.pixelSize: 24
                color: theme.brightForeground
            }
        }

        // Error fallback overlay
        Rectangle {
            visible: rootView.hasError
            anchors.centerIn: videoOut
            width: Math.min(380, parent.width - 32)
            height: errCol.implicitHeight + 36
            radius: theme.radius + 2
            color: theme.darkBackground
            border.width: 1
            border.color: theme.red

            ColumnLayout {
                id: errCol
                anchors.fill: parent
                anchors.margins: 18
                spacing: 10

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: "🎬 " + i18n.tr("Video Playback Unavailable")
                    textFormat: Text.PlainText
                    font.pixelSize: theme.fontSize + 1
                    font.bold: true
                    color: theme.brightForeground
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: rootView.errorText
                    textFormat: Text.PlainText
                    font.pixelSize: theme.fontSize - 2
                    color: theme.foreground
                }

                ThemedButton {
                    objectName: "videoPlayerErrorOpenExternallyBtn"
                    Layout.alignment: Qt.AlignHCenter
                    variant: "primary"
                    text: "↗ " + i18n.tr("Open Externally")
                    onClicked: rootView.openExternallyRequested()
                }
            }
        }

        // Bottom playback controls bar
        Rectangle {
            id: controlsBar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 50
            color: theme.overlayBackground
            border.width: 1
            border.color: theme.subtleBorder

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 10

                ThemedButton {
                    id: playPauseBtn
                    objectName: "videoPlayerPlayPauseBtn"
                    compact: true
                    variant: "primary"
                    implicitWidth: 36
                    text: rootView.isPlaying ? "⏸" : "▶"
                    enabled: !rootView.hasError && String(rootView.source).length > 0
                    onClicked: rootView.togglePlayPause()
                }

                Slider {
                    id: scrubSlider
                    objectName: "videoPlayerScrubSlider"
                    Layout.fillWidth: true
                    from: 0
                    to: Math.max(1, player.duration)
                    enabled: !rootView.hasError && player.seekable && player.duration > 0
                    Binding {
                        target: scrubSlider
                        property: "value"
                        value: player.position
                        when: !scrubSlider.pressed
                    }
                    onMoved: {
                        if (player.seekable) {
                            player.position = Math.round(value)
                        }
                    }
                    background: Rectangle {
                        x: scrubSlider.leftPadding
                        y: scrubSlider.topPadding + scrubSlider.availableHeight / 2 - height / 2
                        width: scrubSlider.availableWidth
                        height: 4
                        radius: 2
                        color: theme.lighterBackground
                        Rectangle {
                            width: scrubSlider.visualPosition * parent.width
                            height: parent.height
                            radius: 2
                            color: theme.accent
                        }
                    }
                    handle: Rectangle {
                        x: scrubSlider.leftPadding + scrubSlider.visualPosition * (scrubSlider.availableWidth - width)
                        y: scrubSlider.topPadding + scrubSlider.availableHeight / 2 - height / 2
                        width: 14
                        height: 14
                        radius: 7
                        color: scrubSlider.pressed ? Qt.lighter(theme.accent, 1.15) : theme.brightForeground
                        border.width: 2
                        border.color: theme.accent
                    }
                }

                Text {
                    id: timeLabel
                    objectName: "videoPlayerTimeLabel"
                    text: rootView.formatTime(player.position) + " / " + rootView.formatTime(player.duration)
                    textFormat: Text.PlainText
                    font.pixelSize: theme.fontSize - 3
                    font.family: "monospace"
                    color: theme.brightForeground
                }

                ThemedButton {
                    id: muteBtn
                    objectName: "videoPlayerMuteBtn"
                    compact: true
                    variant: "secondary"
                    implicitWidth: 36
                    text: rootView.muted ? "🔇" : "🔊"
                    ToolTip.visible: hovered
                    ToolTip.text: rootView.muted ? i18n.tr("Unmute") : i18n.tr("Mute")
                    onClicked: rootView.muted = !rootView.muted
                }

                ThemedButton {
                    id: openExtBtn
                    objectName: "videoPlayerOpenExternallyBtn"
                    compact: true
                    variant: "secondary"
                    text: "↗ " + i18n.tr("Open Externally")
                    onClicked: rootView.openExternallyRequested()
                }
            }
        }
    }
}

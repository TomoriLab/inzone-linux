import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

ColumnLayout {
    id: row
    required property var app
    required property string field
    required property string title
    property string playbackSink: ""
    readonly property bool playback: field === "playback_volume"
    readonly property var reported: app.hostLevels[field]
    readonly property bool available: typeof reported === "number" && (!playback || playbackSink.length > 0)
    function resetSlider() {
        commitTimer.stop();
        volume.value = Qt.binding(function() { return row.available ? row.reported : 0; });
    }
    onPlaybackSinkChanged: if (volume) resetSlider()
    Connections {
        target: row.app.backend
        function onBusyChanged() {
            if (!row.app.backend.busy) {
                row.resetSlider();
            }
        }
    }
    spacing: 8
    enabled: app.canChange && available
    RowLayout {
        Layout.fillWidth: true
        Text { textFormat: Text.PlainText; text: row.title; font.pixelSize: 14; color: row.enabled ? app.theme.text : app.theme.disabledText; Layout.fillWidth: true }
        Text { textFormat: Text.PlainText; text: available ? Math.round(volume.value) + "%" : "Unavailable"; font.pixelSize: 13; color: app.theme.secondaryText }
    }
    AudioSlider {
        theme: row.app.theme
        id: volume
        objectName: "hostVolume_" + row.field
        Layout.fillWidth: true
        from: 0; to: 100; stepSize: 1
        value: row.available ? row.reported : 0
        Accessible.name: row.title
        property string gestureSink: ""
        onMoved: {
            if (!pressed) {
                gestureSink = row.playbackSink;
                commitTimer.restart();
            }
        }
        onPressedChanged: {
            if (pressed) {
                commitTimer.stop();
                gestureSink = row.playbackSink;
            } else if (gestureSink === row.playbackSink) {
                commitTimer.restart();
            } else {
                row.resetSlider();
            }
        }
        Timer {
            id: commitTimer
            interval: 200
            onTriggered: {
                if (!row.enabled || !row.visible || volume.gestureSink !== row.playbackSink) {
                    row.resetSlider();
                    return;
                }
                if (row.playback)
                    row.app.invoke("SetPlaybackVolume", volume.gestureSink, "", Math.round(volume.value));
                else
                    row.app.invoke("SetHostField", row.field, "", Math.round(volume.value));
            }
        }
    }
}

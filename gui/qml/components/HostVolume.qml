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
    property bool applicable: true
    visible: applicable
    spacing: 8
    enabled: app.canChange && available && applicable
    RowLayout {
        Layout.fillWidth: true
        Text { textFormat: Text.PlainText; text: row.title; font.pixelSize: 14; color: row.enabled ? app.theme.text : app.theme.disabledText; Layout.fillWidth: true }
        Text { textFormat: Text.PlainText; text: available ? Math.round(volume.value) + "%" : "Unavailable"; font.pixelSize: 13; color: app.theme.secondaryText }
    }
    PendingSlider {
        theme: row.app.theme
        id: volume
        objectName: "hostVolume_" + row.field
        Layout.fillWidth: true
        from: 0; to: 100; stepSize: 1
        backend: row.app.backend
        reportedValue: row.available ? row.reported : 0
        targetId: !row.applicable || !row.available ? "" : row.playback
                  ? JSON.stringify([row.app.state.active_profile, row.playbackSink]) : row.field
        Accessible.name: row.title
        onCommitRequested: function(requested) {
            if (row.playback)
                row.app.invoke("SetPlaybackVolume", row.playbackSink, "", requested);
            else
                row.app.invoke("SetHostField", row.field, "", requested);
        }
    }
}

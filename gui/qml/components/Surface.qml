import QtQuick
import QtQuick.Controls.Basic

Pane {
    required property QtObject theme
    padding: 20
    background: Rectangle {
        color: theme.surface
        radius: 12
        border.color: theme.border
        border.width: 1
    }
}

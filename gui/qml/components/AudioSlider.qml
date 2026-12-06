import QtQuick
import QtQuick.Controls.Basic

Slider {
    id: control
    required property QtObject theme
    // Equalizer bands fill outward from zero, while volume fills from the minimum.
    property real fillOrigin: from
    readonly property real originFraction: to === from ? 0 : (fillOrigin - from) / (to - from)
    readonly property real visualOrigin: horizontal && !mirrored ? originFraction : 1 - originFraction
    readonly property real trackLength: (horizontal ? availableWidth : availableHeight) - 18
    implicitWidth: horizontal ? 140 : 30
    implicitHeight: horizontal ? 32 : 120
    padding: 1
    focusPolicy: Qt.StrongFocus
    background: Rectangle {
        x: control.horizontal ? control.leftPadding + 9 : (control.width - width) / 2
        y: control.horizontal ? (control.height - height) / 2 : control.topPadding + 9
        width: control.horizontal ? control.trackLength : 3
        height: control.horizontal ? 4 : control.trackLength
        radius: 2
        color: control.enabled ? control.theme.track : control.theme.border
        Rectangle {
            readonly property real start: Math.min(control.visualPosition, control.visualOrigin)
            readonly property real span: Math.abs(control.visualPosition - control.visualOrigin)
            x: control.horizontal ? parent.width * start : 0
            y: control.horizontal ? 0 : parent.height * start
            width: control.horizontal ? parent.width * span : parent.width
            height: control.horizontal ? parent.height : parent.height * span
            radius: 2; color: control.enabled ? control.theme.accent : control.theme.disabledText
        }
    }
    handle: Rectangle {
        x: control.horizontal ? control.leftPadding + control.visualPosition * control.trackLength : (control.width - width) / 2
        y: control.horizontal ? (control.height - height) / 2 : control.topPadding + control.visualPosition * control.trackLength
        implicitWidth: 18; implicitHeight: 18; radius: 9
        color: control.theme.surface
        border.color: control.visualFocus ? control.theme.focus : control.theme.controlBorder
        border.width: control.visualFocus ? 2 : 1
        Rectangle {
            anchors.centerIn: parent
            width: control.pressed || control.hovered ? 12 : 8; height: width; radius: width / 2
            color: control.enabled ? control.theme.accent : control.theme.disabledText
        }
    }
}

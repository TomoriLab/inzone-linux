import QtQuick
import QtQuick.Controls.Basic

Switch {
    id: control
    required property QtObject backend
    required property QtObject theme
    property bool reportedChecked: false
    checked: reportedChecked
    leftPadding: 0
    rightPadding: 0
    spacing: 8
    implicitWidth: Math.max(implicitIndicatorWidth, implicitContentWidth) + leftPadding + rightPadding
    indicator: Rectangle {
        implicitWidth: 42; implicitHeight: 24; radius: height / 2
        x: control.mirrored ? control.width - width - control.rightPadding : control.leftPadding
        y: (control.height - height) / 2
        color: !control.enabled ? control.theme.disabledSurface : control.checked ? control.theme.accent : control.theme.control
        border.color: control.visualFocus ? control.theme.focus : control.checked && control.enabled ? control.theme.accent : control.theme.controlBorder
        border.width: control.visualFocus ? 2 : 1
        Rectangle {
            width: 14; height: 14; radius: 7
            x: 5 + control.visualPosition * (parent.width - width - 10)
            y: (parent.height - height) / 2
            color: !control.enabled ? control.theme.disabledText : control.checked ? control.theme.accentForeground : control.theme.secondaryText
        }
    }
    contentItem: Text {
        text: control.text; textFormat: Text.PlainText; font: control.font
        color: control.enabled ? control.theme.text : control.theme.disabledText
        leftPadding: control.mirrored || !text ? 0 : control.indicator.width + control.spacing
        rightPadding: control.mirrored && text ? control.indicator.width + control.spacing : 0
        verticalAlignment: Text.AlignVCenter
    }
    Connections {
        target: control.backend
        function onBusyChanged() {
            if (!control.backend.busy) {
                control.checked = Qt.binding(function() { return control.reportedChecked; });
            }
        }
    }
}

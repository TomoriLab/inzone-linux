import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

Button {
    id: control
    required property QtObject theme
    property bool primary: false
    property bool subtle: false
    property bool destructive: false
    property string iconKind: ""
    property bool iconOnly: false
    implicitHeight: 36
    implicitWidth: iconOnly ? implicitHeight : Math.max(64, contentItem.implicitWidth + leftPadding + rightPadding)
    leftPadding: iconOnly ? 0 : 12
    rightPadding: leftPadding
    focusPolicy: Qt.StrongFocus
    Accessible.name: text
    ToolTip.text: text
    ToolTip.visible: iconOnly && hovered
    readonly property color foreground: !enabled ? theme.disabledText : primary ? theme.accentForeground : destructive ? theme.danger : theme.text
    contentItem: Item {
        implicitWidth: label.implicitWidth
        implicitHeight: label.implicitHeight
        RowLayout {
            id: label
            anchors.centerIn: parent
            spacing: 7
            LineIcon {
                visible: control.iconKind.length > 0; kind: control.iconKind; strokeColor: control.foreground
                Layout.preferredWidth: 17; Layout.preferredHeight: 17
            }
            Text {
                visible: !control.iconOnly
                text: control.text; textFormat: Text.PlainText; font: control.font; color: control.foreground
            }
        }
    }
    background: Rectangle {
        radius: 7
        color: !control.enabled ? (control.subtle ? "transparent" : theme.disabledSurface)
             : control.primary ? (control.down ? theme.accentPressed : control.hovered ? theme.accentHover : theme.accent)
             : control.down ? theme.pressed : control.hovered ? theme.hover : control.subtle ? "transparent" : theme.control
        border.color: control.visualFocus ? theme.focus : control.primary || control.subtle ? "transparent" : theme.controlBorder
        border.width: control.visualFocus ? 2 : 1
    }
}

import QtQuick
import QtQuick.Controls.Basic

Menu {
    id: menu
    required property var app
    required property Item backdrop
    objectName: "appearanceMenu"
    title: "Appearance"
    popupType: Popup.Item
    width: 212
    padding: 6

    background: AcrylicSurface {
        theme: menu.app.theme
        reduceTransparency: menu.app.reduceTransparency
        sourceItem: menu.backdrop
        // Mapping the popup background also accounts for Qt fitting it to the window.
        sourceRect: {
            if (!menu.visible) return Qt.rect(0, 0, width, height);
            let origin = menu.parent.mapToItem(menu.backdrop, menu.x, menu.y);
            return Qt.rect(origin.x, origin.y, width, height);
        }
        radius: 10
        Rectangle { anchors.fill: parent; radius: 10; color: "transparent"; border.color: menu.app.theme.controlBorder }
    }

    component AppearanceItem: MenuItem {
        id: option
        checkable: true
        implicitHeight: 38
        indicator: Item {}
        background: Rectangle {
            radius: 5
            color: option.highlighted ? menu.app.theme.accentSurface : "transparent"
            border.width: option.visualFocus ? 2 : 0
            border.color: menu.app.theme.focus
        }
        contentItem: Item {
            implicitWidth: caption.implicitWidth + 40
            implicitHeight: caption.implicitHeight
            LineIcon {
                anchors.left: parent.left; anchors.leftMargin: 5; anchors.verticalCenter: parent.verticalCenter
                width: 16; height: 16; visible: option.checked; kind: "check"; strokeColor: menu.app.theme.accentText
            }
            Text {
                id: caption
                anchors.left: parent.left; anchors.leftMargin: 32; anchors.verticalCenter: parent.verticalCenter
                text: option.text; textFormat: Text.PlainText; font: option.font; color: menu.app.theme.text
            }
        }
    }
    AppearanceItem {
        text: "Use system theme"
        checked: menu.app.appearanceMode === "system"
        onTriggered: menu.app.appearanceMode = "system"
    }
    AppearanceItem {
        text: "Light"
        checked: menu.app.appearanceMode === "light"
        onTriggered: menu.app.appearanceMode = "light"
    }
    AppearanceItem {
        text: "Dark"
        objectName: "darkAppearance"
        checked: menu.app.appearanceMode === "dark"
        onTriggered: menu.app.appearanceMode = "dark"
    }
    MenuSeparator { contentItem: Rectangle { implicitHeight: 1; color: menu.app.theme.border } }
    AppearanceItem {
        objectName: "reduceTransparencyAction"
        text: "Reduce transparency"
        checked: menu.app.reduceTransparency
        onTriggered: menu.app.reduceTransparency = checked
    }
}

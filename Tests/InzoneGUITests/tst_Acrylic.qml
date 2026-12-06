import QtQuick
import QtTest
import "../../gui/qml/components" as Gui

Item {
    id: scene
    width: 160; height: 80
    Item {
        id: backdrop
        anchors.fill: parent
        Rectangle { anchors.fill: parent; color: "red" }
        Rectangle { id: rightHalf; x: parent.width / 2; width: x; height: parent.height; color: "blue" }
    }
    Gui.ControlTheme { id: colors; dark: false; highContrast: false }
    Gui.AcrylicSurface {
        id: material
        anchors.fill: parent
        theme: colors; sourceItem: backdrop; sourceRect: Qt.rect(0, 0, width, height)
        reduceTransparency: false
    }
    TestCase {
        name: "InzoneAcrylic"
        when: windowShown

        function test_materialTracksItsBackdropAndFallsBackToSolidColor() {
            let accelerated = scene.GraphicsInfo.shaderType === GraphicsInfo.RhiShader;
            compare(material.effectEnabled, accelerated);
            if (accelerated) {
                let frame = grabImage(scene);
                let y = Math.floor(frame.height / 2);
                let left = Math.floor(frame.width * 0.25);
                let right = Math.floor(frame.width * 0.75);
                let nearEdge = Math.floor(frame.width * 0.48);
                verify(frame.red(left, y) - frame.red(right, y) > 25, "Backdrop colors must remain distinguishable.");
                verify(frame.blue(nearEdge, y) - frame.blue(left, y) > 3, "The blue side must bleed across the boundary.");
                rightHalf.color = "red";
                tryVerify(function() {
                    let updated = grabImage(scene);
                    return Math.abs(updated.red(right, y) - updated.red(left, y)) <= 2;
                });
            }
            material.reduceTransparency = true;
            compare(material.effectEnabled, false);
            let opaque = grabImage(scene);
            compare(opaque.pixel(Math.floor(opaque.width / 2), Math.floor(opaque.height / 2)), colors.materialFallback);
        }
    }
}

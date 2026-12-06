import QtQuick

Item {
    id: material
    required property QtObject theme
    required property Item sourceItem
    required property rect sourceRect
    required property bool reduceTransparency
    property real radius: 0
    property bool translucentBacking: false
    readonly property bool effectEnabled: !reduceTransparency && !theme.highContrast
        && GraphicsInfo.shaderType === GraphicsInfo.RhiShader

    Rectangle {
        anchors.fill: parent
        radius: material.radius
        visible: !material.translucentBacking || !material.effectEnabled
        color: material.theme.materialFallback
    }
    Loader {
        anchors.fill: parent
        active: material.visible && material.effectEnabled && width > 0 && height > 0
        sourceComponent: Component {
            Item {
                ShaderEffectSource {
                    id: backdrop
                    anchors.fill: parent
                    visible: false
                    sourceItem: material.sourceItem
                    sourceRect: material.sourceRect
                    textureSize: Qt.size(Math.max(1, Math.ceil(width / 4)), Math.max(1, Math.ceil(height / 4)))
                    smooth: true
                }
                ShaderEffect {
                    anchors.fill: parent
                    property variant source: backdrop
                    property vector2d dimensions: Qt.vector2d(width, height)
                    property real cornerRadius: material.radius
                    property color tint: material.theme.materialTint
                    fragmentShader: "../shaders/acrylic.frag.qsb"
                }
            }
        }
    }
}

import QtQuick

ChoiceBox {
    id: control
    required property QtObject backend
    property int reportedIndex: -1
    currentIndex: reportedIndex
    // Replacing a ComboBox model can select the first entry even when
    // the reported index is unchanged. Restore it after Qt loads the model.
    function restoreIndex() {
        currentIndex = Qt.binding(function() { return control.reportedIndex; });
    }
    onModelChanged: Qt.callLater(restoreIndex)
    Connections {
        target: control.backend
        function onBusyChanged() {
            if (!control.backend.busy) control.restoreIndex();
        }
    }
}

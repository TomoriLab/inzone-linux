import QtQuick

// Keep the user's value separate from refreshes until the backend acknowledges it.
AudioSlider {
    id: slider
    required property QtObject backend
    required property string targetId
    required property real reportedValue
    property int commitDelay: 200
    property string gestureTarget: ""
    property var pendingValue: null
    property bool submitting: false
    signal commitRequested(int requested)

    value: pendingValue === null ? reportedValue : pendingValue

    function reset() {
        commitTimer.stop();
        gestureTarget = "";
        pendingValue = null;
        submitting = false;
        value = Qt.binding(function() {
            return slider.pendingValue === null ? slider.reportedValue : slider.pendingValue;
        });
    }
    onTargetIdChanged: if (commitTimer) reset()
    onMoved: {
        if (!pressed) gestureTarget = targetId;
        if (!targetId || gestureTarget !== targetId) return;
        pendingValue = Math.round(value);
        if (!pressed) commitTimer.restart();
    }
    onPressedChanged: {
        if (pressed) {
            commitTimer.stop();
            gestureTarget = targetId;
        } else if (gestureTarget !== targetId) {
            reset();
        } else if (pendingValue !== null) {
            commitTimer.restart();
        }
    }
    Connections {
        target: slider.backend
        function onBusyChanged() {
            if (slider.backend.busy) return;
            if (slider.submitting) slider.reset();
            else if (!slider.pressed && slider.pendingValue !== null) commitTimer.restart();
        }
    }
    Timer {
        id: commitTimer
        interval: slider.commitDelay
        onTriggered: {
            if (slider.backend.busy) return;
            if (!slider.enabled || !slider.targetId || slider.gestureTarget !== slider.targetId
                    || slider.pendingValue === null || slider.pendingValue === Math.round(slider.reportedValue)) {
                slider.reset();
                return;
            }
            slider.submitting = true;
            slider.commitRequested(slider.pendingValue);
        }
    }
}

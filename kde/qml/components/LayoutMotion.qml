import QtQuick
import Harmony

// A layout mode that moves with a spring when it changes. [source] is the live mode (a size class, a pane count, a
// tab); [value] follows it, but only after [active] has turned on, so geometry bound to [value] (and Behaviors that
// are enabled while [active]) springs into its new place instead of jumping. [active] stays on for one spatial spring,
// then turns off again, so resizing the window by its edge within one mode follows the pointer without lag.
QtObject {
    id: m
    property var source
    property var value
    property bool active: false
    property int duration: Theme.spatial
    property bool _ready: false
    Component.onCompleted: { value = source; _ready = true }
    onSourceChanged: {
        if (!_ready) return
        if (source === value) return
        active = true
        settle.restart()
        value = source
    }
    readonly property Timer settle: Timer { interval: m.duration + 60; onTriggered: m.active = false }
}

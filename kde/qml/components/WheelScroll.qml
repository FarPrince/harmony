import QtQuick

// Mouse-wheel scrolling as the rest of the Plasma desktop does it (Kirigami's WheelHandler) instead of Qt Quick's
// fling: each notch moves 20 px × the system's "lines per wheel step" (3 by default) with a short glide; a touchpad's
// pixel deltas move the view directly. On Wayland a mouse wheel carries pixel deltas too (15 per notch), so only a
// touchpad's are used. Put it in the Flickable (or ListView, GridView) and set [flick].
WheelHandler {
    id: wh
    required property Flickable flick
    readonly property real step: 20 * Math.max(1, Qt.styleHints.wheelScrollLines)
    readonly property bool active: glide.running
    signal scrolled()
    target: null
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    property real goal: 0
    function clamp(y) {
        const min = flick.originY - flick.topMargin
        const max = Math.max(min, flick.originY + flick.contentHeight + flick.bottomMargin - flick.height)
        return Math.max(min, Math.min(max, y))
    }
    onWheel: (e) => {
        if (flick.contentHeight + flick.topMargin + flick.bottomMargin <= flick.height) { e.accepted = false; return }
        flick.cancelFlick()
        if (e.pixelDelta.y !== 0 && e.device && e.device.type === PointerDevice.TouchPad) {
            glide.stop()
            flick.contentY = clamp(flick.contentY - e.pixelDelta.y)
        } else {
            if (e.angleDelta.y === 0) { e.accepted = false; return }
            goal = clamp((glide.running ? goal : flick.contentY) - e.angleDelta.y / 120 * step)
            glide.to = goal
            glide.restart()
        }
        e.accepted = true
        scrolled()
    }
    property NumberAnimation glide: NumberAnimation { target: wh.flick; property: "contentY"; duration: 200; easing.type: Easing.OutCubic }
}

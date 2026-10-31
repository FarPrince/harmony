import QtQuick

// Mouse-wheel scrolling as the rest of the Plasma desktop does it (Kirigami's WheelHandler) instead of Qt Quick's
// fling: each notch moves 20 px × the system's "lines per wheel step" (3 by default) with a short glide. On Wayland
// a mouse wheel carries pixel deltas too (15 per notch), so only a touchpad's are followed, as the Flutter version
// does on Linux, where a touchpad scroll is a drag: 5.3 × the pixels (GTK 3 divides them by 10, Flutter's embedder
// multiplies by 53), nothing until they pass the touch slop, and on release Android's fling (ClampingScrollPhysics)
// at the speed a least-squares fit of the last 100 ms gives. Put it in the Flickable (or ListView, GridView) and set
// [flick].
WheelHandler {
    id: wh
    required property Flickable flick
    readonly property real step: 20 * Math.max(1, Qt.styleHints.wheelScrollLines)
    readonly property real padScale: 5.3
    readonly property real slop: 18 // kTouchSlop, also the least distance of a fling
    readonly property bool active: glide.running || fling.running
    signal scrolled()
    target: null
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    property real goal: 0
    property bool dragging: false // the touchpad's moves passed the slop
    property real moved: 0 // the gesture's distance so far, the position its samples are of
    property var samples: [] // the gesture's last 20 moves, [time, moved], for the fling's speed
    function clamp(y) {
        const min = flick.originY - flick.topMargin
        const max = Math.max(min, flick.originY + flick.contentHeight + flick.bottomMargin - flick.height)
        return Math.max(min, Math.min(max, y))
    }
    onWheel: (e) => handle(e)
    function handle(e) {
        if (flick.contentHeight + flick.topMargin + flick.bottomMargin <= flick.height) { e.accepted = false; return }
        const pad = (e.device && e.device.type === PointerDevice.TouchPad) || e.phase !== Qt.NoScrollPhase
        if (pad && e.phase === Qt.ScrollEnd) {
            release()
            e.accepted = true
            return
        }
        flick.cancelFlick()
        fling.stop()
        if (pad && e.pixelDelta.y !== 0) {
            glide.stop()
            const dy = -padScale * e.pixelDelta.y
            moved += dy
            samples = samples.concat([[Date.now(), moved]]).slice(-20)
            if (!dragging && Math.abs(moved) > slop) dragging = true // the slop itself is never scrolled
            else if (dragging) flick.contentY = clamp(flick.contentY + dy)
        } else {
            if (e.angleDelta.y === 0) { e.accepted = false; return }
            goal = clamp((glide.running ? goal : flick.contentY) - e.angleDelta.y / 120 * step)
            glide.to = goal
            glide.restart()
        }
        e.accepted = true
        scrolled()
    }
    /// The fingers left the touchpad: a fling if they were still moving fast enough (Flutter's VelocityTracker and
    /// isFlingGesture).
    function release() {
        const s = samples, now = Date.now()
        const v = dragging && s.length > 0 && now - s[s.length - 1][0] <= 40 ? velocity(s) : null
        dragging = false
        moved = 0
        samples = []
        if (v && Math.abs(v.speed) > 50 && Math.abs(v.offset) > slop) fling.go(Math.max(-8000, Math.min(8000, v.speed)))
    }
    /// The speed (px/s) at the newest sample, from a quadratic least-squares fit of the samples within 100 ms of it
    /// that follow each other by at most 40 ms; null without three of them at different times.
    function velocity(s) {
        const newest = s[s.length - 1]
        let ts = [], ys = [], prev = newest
        for (let i = s.length - 1; i >= 0; i--) {
            if (newest[0] - s[i][0] > 100 || prev[0] - s[i][0] > 40) break
            ts.push(s[i][0] - newest[0]); ys.push(s[i][1]); prev = s[i]
        }
        if (new Set(ts).size < 3) return null
        // the normal equations of y = a + b t + c t², solved for b by Cramer's rule
        let n = ts.length, t1 = 0, t2 = 0, t3 = 0, t4 = 0, y0 = 0, y1 = 0, y2 = 0
        for (let i = 0; i < n; i++) {
            const t = ts[i], y = ys[i]
            t1 += t; t2 += t * t; t3 += t * t * t; t4 += t * t * t * t
            y0 += y; y1 += t * y; y2 += t * t * y
        }
        const det3 = (a, b, c, d, e, f, g, h, k) => a * (e * k - f * h) - b * (d * k - f * g) + c * (d * h - e * g)
        const det = det3(n, t1, t2, t1, t2, t3, t2, t3, t4)
        if (Math.abs(det) < 1e-9) return null
        const b = det3(n, y0, t2, t1, y1, t3, t2, y2, t4) / det
        return { speed: b * 1000, offset: newest[1] - prev[1] }
    }
    property NumberAnimation glide: NumberAnimation { target: wh.flick; property: "contentY"; duration: 200; easing.type: Easing.OutCubic }
    // Flutter's ClampingScrollSimulation (Android's spline fling); it stops at either end
    property FrameAnimation fling: FrameAnimation {
        readonly property real decel: Math.log(0.78) / Math.log(0.9)
        property real from: 0
        property real distance: 0
        property real duration: 1
        function go(v) {
            const ref = 0.015 * 9.80665 * 39.37 * 160 * 0.84 / 0.35
            duration = decel * 0.35 * Math.pow(Math.abs(v) / ref, 1 / (decel - 1))
            distance = v * duration / decel
            from = wh.flick.contentY
            restart()
        }
        onTriggered: {
            const t = Math.min(1, elapsedTime / duration)
            const y = from + distance * (1 - Math.pow(1 - t, decel))
            wh.flick.contentY = wh.clamp(y)
            if (t >= 1 || wh.flick.contentY !== y) stop()
        }
    }
    property Connections drag: Connections {
        target: wh.flick
        function onDraggingChanged() { if (wh.flick.dragging) wh.fling.stop() }
    }
}

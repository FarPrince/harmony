import QtQuick
import Harmony

// The Seamless theme's seek bar: the track's loudness as upright bars (Backend.curWave, made once per track by the
// core), the played part bright. Without a waveform yet (it is decoded in the background, and some files cannot be)
// the bars stand at one low height, so the bar still seeks.
Item {
    id: s
    property QtObject cs: Theme.lib
    property real value: 0
    property real max: 1
    property bool enabled_: true
    property string wave: Backend.curWave
    signal moved(real v)
    signal released(real v)
    implicitHeight: 30

    readonly property real barW: 3
    readonly property real gap: 4
    readonly property int count: Math.max(8, Math.floor((width + gap) / (barW + gap)))
    /// One level (0..1) per bar: the loudest of the waveform's bars that fall on it.
    readonly property var levels: {
        const n = count, w = wave, total = Math.floor(w.length / 2)
        const out = []
        for (let i = 0; i < n; i++) {
            if (total === 0) { out.push(.12); continue }
            const a = Math.floor(i * total / n), b = Math.max(a + 1, Math.floor((i + 1) * total / n))
            let m = 0
            for (let j = a; j < b && j < total; j++) m = Math.max(m, parseInt(w.substr(j * 2, 2), 16))
            out.push(Math.max(.08, m / 255))
        }
        return out
    }

    property bool dragging: false
    property real dragFraction: 0
    readonly property real target: max > 0 ? Math.max(0, Math.min(1, value / max)) : 0
    property real fraction: 0
    /// Whether the last change of [target] was the next position report (a short step forward); a seek or a new track
    /// jumps instead, so the played part never glides backwards or across the bar.
    property bool glide: false
    property real lastTarget: 0
    onTargetChanged: {
        glide = !dragging && target > lastTarget && (target - lastTarget) * max < 3
        lastTarget = target
        if (!dragging) fraction = target
    }
    onDragFractionChanged: if (dragging) { glide = false; fraction = dragFraction }
    Component.onCompleted: { lastTarget = target; fraction = target }
    // between the position reports, one a second, the played part glides on instead of stepping
    Behavior on fraction {
        enabled: s.glide && s.visible && Backend.windowActive && Backend.playing
        NumberAnimation { duration: 1000; easing.type: Easing.Linear }
    }

    Row {
        id: base
        anchors.fill: parent
        spacing: s.gap
        Repeater {
            model: s.levels
            Rectangle {
                width: s.barW
                height: Math.max(4, s.height * modelData)
                anchors.verticalCenter: parent.verticalCenter
                radius: width / 2
                color: Theme.alpha(s.cs.fgSurface, .22)
            }
        }
    }
    Item {
        width: s.width * s.fraction
        height: s.height
        clip: true
        Row {
            height: s.height
            spacing: s.gap
            Repeater {
                model: s.levels
                Rectangle {
                    width: s.barW
                    height: Math.max(4, s.height * modelData)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: width / 2
                    color: s.cs.fgSurface
                }
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        enabled: s.enabled_
        cursorShape: Qt.PointingHandCursor
        function at(x) { return Math.max(0, Math.min(1, x / width)) }
        onPressed: (m) => { s.dragging = true; s.dragFraction = at(m.x); s.moved(s.dragFraction * s.max) }
        onPositionChanged: (m) => { if (pressed) { s.dragFraction = at(m.x); s.moved(s.dragFraction * s.max) } }
        onReleased: (m) => { const v = at(m.x) * s.max; s.dragging = false; s.released(v) }
        onCanceled: s.dragging = false
    }
}

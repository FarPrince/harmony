import QtQuick
import Harmony

// The 2024 Material slider: a thick rounded track, a narrow bar for a handle with a gap on both sides.
Item {
    id: s
    property QtObject cs: Theme.lib
    property real from: 0
    property real to: 1
    property real value: 0
    property real stepSize: 0
    // Seamless draws a thin line with a round dot, like its waveform; Material a thick track and a bar
    property real track: Theme.seamless ? 4 : 12
    property real handleH: Theme.seamless ? 14 : 28
    readonly property real gap: Theme.seamless ? 0 : 6
    signal moved(real v)
    implicitHeight: 36
    implicitWidth: 200
    readonly property real f: to > from ? Math.max(0, Math.min(1, (value - from) / (to - from))) : 0
    readonly property real hx: 2 + f * (width - 4)
    Rectangle {
        x: 0; width: Math.max(0, s.hx - s.gap); height: s.track; y: (parent.height - height) / 2
        radius: height / 2; color: s.cs.primary; visible: width > 2
    }
    Rectangle {
        x: s.hx + s.gap; width: Math.max(0, s.width - x); height: s.track; y: (parent.height - height) / 2
        radius: height / 2; color: s.cs.secondaryContainer; visible: width > 2
    }
    Rectangle { x: s.hx - width / 2; width: Theme.seamless ? s.handleH : 4; height: s.handleH; y: (parent.height - height) / 2; radius: width / 2; color: s.cs.primary }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        function at(x) {
            let v = s.from + Math.max(0, Math.min(1, x / s.width)) * (s.to - s.from)
            if (s.stepSize > 0) v = Math.round(v / s.stepSize) * s.stepSize
            return v
        }
        onPressed: (m) => s.moved(at(m.x))
        onPositionChanged: (m) => { if (pressed) s.moved(at(m.x)) }
        onWheel: (w) => {
            const step = s.stepSize > 0 ? s.stepSize : (s.to - s.from) / 20
            s.moved(Math.max(s.from, Math.min(s.to, s.value + (w.angleDelta.y > 0 ? step : -step))))
        }
    }
}

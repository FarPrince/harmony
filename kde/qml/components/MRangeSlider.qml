import QtQuick
import Harmony

// MSlider with two handles (a low and a high value): the press takes the nearer handle, which then follows the pointer.
Item {
    id: s
    property QtObject cs: Theme.lib
    property real from: 0
    property real to: 1
    property real first: 0
    property real second: 1
    property real stepSize: 0
    property real track: 12
    property real handleH: 28
    signal moved(real a, real b)
    implicitHeight: 36
    implicitWidth: 200
    function px(v) { return 2 + (to > from ? Math.max(0, Math.min(1, (v - from) / (to - from))) : 0) * (width - 4) }
    readonly property real ax: px(first)
    readonly property real bx: px(second)
    Rectangle { x: 0; width: Math.max(0, s.ax - 6); height: s.track; y: (parent.height - height) / 2; radius: height / 2; color: s.cs.secondaryContainer; visible: width > 2 }
    Rectangle { x: s.ax + 6; width: Math.max(0, s.bx - s.ax - 12); height: s.track; y: (parent.height - height) / 2; radius: height / 2; color: s.cs.primary; visible: width > 2 }
    Rectangle { x: s.bx + 6; width: Math.max(0, s.width - x); height: s.track; y: (parent.height - height) / 2; radius: height / 2; color: s.cs.secondaryContainer; visible: width > 2 }
    Rectangle { x: s.ax - 2; width: 4; height: s.handleH; y: (parent.height - height) / 2; radius: 2; color: s.cs.primary }
    Rectangle { x: s.bx - 2; width: 4; height: s.handleH; y: (parent.height - height) / 2; radius: 2; color: s.cs.primary }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        preventStealing: true
        property bool high: false
        function at(x) {
            let v = s.from + Math.max(0, Math.min(1, x / s.width)) * (s.to - s.from)
            if (s.stepSize > 0) v = Math.round(v / s.stepSize) * s.stepSize
            return v
        }
        function move(x) {
            const v = at(x)
            if (high) s.moved(s.first, Math.max(v, s.first))
            else s.moved(Math.min(v, s.second), s.second)
        }
        onPressed: (m) => { high = Math.abs(m.x - s.bx) < Math.abs(m.x - s.ax) || (s.ax === s.bx && m.x > s.bx); move(m.x) }
        onPositionChanged: (m) => { if (pressed) move(m.x) }
    }
}

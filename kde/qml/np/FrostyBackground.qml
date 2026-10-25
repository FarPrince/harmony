import QtQuick
import Harmony

// Slowly drifting, heavily blurred cover art: the "frosty" Now playing look. The blur is made once (by the backend,
// into a small file); one shader draws two copies of it drifting, turning and breathing at different speeds under a
// dark veil, in a single pass over the window. It steps on every other tick of the slow clock (12 fps).
Item {
    id: bg
    property bool running: true
    property string source: Backend.curBlurred
    readonly property bool usePalette: Theme.get("np.palette", true)
    property real t: 0

    readonly property bool active: running && visible && source !== ""
    onActiveChanged: Nav.clockUsers += active ? 1 : -1
    Component.onDestruction: if (active) Nav.clockUsers -= 1
    Connections {
        target: Nav
        enabled: bg.active
        function onTickChanged() { if (Nav.tick % 2 === 0) bg.t = Nav.elapsed / 1000 / 50 * 2 * Math.PI }
    }

    Rectangle { anchors.fill: parent; color: "#0E0E11"; visible: frost.opacity < 1 }
    Image {
        id: img
        visible: false
        source: bg.source
        asynchronous: true
        smooth: true
        sourceSize: Qt.size(480, 480)
    }
    ShaderEffect {
        id: frost
        anchors.fill: parent
        visible: img.status === Image.Ready
        opacity: img.status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 500 } }
        property variant source: img
        property size size: Qt.size(width, height)
        // inverse of "grow by s, turn by r" as a 2×2 matrix (column-major)
        function inv(sc, r) { const c = Math.cos(-r) / sc, si = Math.sin(-r) / sc; return Qt.vector4d(c, si, -si, c) }
        readonly property real tt: bg.t
        property vector4d m1: inv(1.8 + .12 * Math.sin(tt), .12 * Math.sin(tt * .5))
        property vector4d m2: inv(2.3 + .16 * Math.cos(tt * .7), -.22 * Math.cos(tt * .6))
        property vector4d off: Qt.vector4d(.06 * Math.cos(tt) * width, .05 * Math.sin(tt * .8) * height,
                                           -.09 * Math.sin(tt * .9) * width, .07 * Math.cos(tt) * height)
        readonly property real srcAspect: img.implicitHeight > 0 ? img.implicitWidth / img.implicitHeight : 1
        readonly property real itemAspect: width / Math.max(1, height)
        property size crop: srcAspect > itemAspect ? Qt.size(itemAspect / srcAspect, 1) : Qt.size(1, srcAspect / itemAspect)
        property real grey: bg.usePalette ? 0 : 1
        fragmentShader: "qrc:/harmony/frosty.frag.qsb"
    }
    Rectangle { // the veil alone while the cover loads
        anchors.fill: parent
        visible: frost.opacity < 1 && bg.source !== ""
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, .28) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, .58) }
        }
    }
    // no cover: the accent fading into near-black
    Rectangle {
        anchors.fill: parent
        visible: bg.source === ""
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.alpha(Theme.np.primary, .35) }
            GradientStop { position: 1; color: "#111114" }
        }
    }
}

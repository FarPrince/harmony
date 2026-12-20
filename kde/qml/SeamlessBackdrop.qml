import QtQuick
import QtQuick.Shapes
import Harmony

// The Seamless theme's window background: the playing cover itself, heavily blurred and stretched over the window, under
// a dark veil. So every cover gives its own picture (a family photo's blue on one side and its yellow on the other,
// a red peak on black), not one palette's gradient. In the library the veil is nearly opaque, leaving only a tint;
// on Now playing it lifts, so the cover blends into its own colors. The blur is the one the frosty background makes
// (once per cover, kept on disk); this is a static picture, redrawn only when the track changes.
Item {
    id: bd
    property QtObject cs: Theme.lib
    /// 0 in the library, 1 on Now playing (the veil lifts)
    readonly property real np: Theme.npProgress
    readonly property string source: Backend.curBlurred

    Rectangle { anchors.fill: parent; color: bd.cs.surface }

    // no cover yet (or none at all): the scheme's accent glowing from the top left
    Shape {
        anchors.fill: parent
        visible: bd.source === "" || !bd.front.ready
        ShapePath {
            strokeColor: "transparent"
            fillGradient: RadialGradient {
                centerX: bd.width * .28
                centerY: bd.height * .22
                centerRadius: Math.max(bd.width * .75, bd.height * .9)
                focalX: centerX
                focalY: centerY
                GradientStop { position: 0; color: Theme.alpha(bd.cs.primary, .5) }
                GradientStop { position: 1; color: "transparent" }
            }
            startX: 0; startY: 0
            PathLine { x: bd.width; y: 0 }
            PathLine { x: bd.width; y: bd.height }
            PathLine { x: 0; y: bd.height }
            PathLine { x: 0; y: 0 }
        }
    }

    // a new track's picture dissolves over the old one, which then unloads
    component Pic: Image {
        id: pic
        property string src: ""
        readonly property bool ready: status === Image.Ready
        anchors.fill: parent
        source: src
        asynchronous: true
        fillMode: Image.PreserveAspectCrop
        smooth: true
        opacity: 0
    }
    property Pic front: pa
    Pic { id: pa }
    Pic { id: pb }
    function swap(src) {
        if (front.src === src) return
        const back = front === pa ? pb : pa
        dissolve.stop()
        back.opacity = 0
        back.z = 1
        front.z = 0
        back.src = src
        front = back
        if (src === "") dissolve.start()
    }
    Connections {
        target: bd.front
        function onReadyChanged() { if (bd.front.ready && bd.front.opacity < 1) dissolve.restart() }
    }
    onSourceChanged: swap(source)
    Component.onCompleted: { pa.src = source; if (pa.ready) pa.opacity = 1 }
    ParallelAnimation {
        id: dissolve
        NumberAnimation { target: bd.front; property: "opacity"; to: 1; duration: 700 }
        NumberAnimation { target: bd.front === pa ? pb : pa; property: "opacity"; to: 0; duration: 700 }
        onFinished: (bd.front === pa ? pb : pa).src = ""
    }

    // the veil: dark in the library, lifting on Now playing, always darker toward the bottom where the controls sit
    Rectangle {
        anchors.fill: parent
        z: 2 // above the pictures, whose z flips between 0 and 1 as they dissolve; at the default 0 the veil sat under the front one
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, .80 - .26 * bd.np) }
            GradientStop { position: .5; color: Qt.rgba(0, 0, 0, .86 - .20 * bd.np) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, .94 - .04 * bd.np) }
        }
    }
}

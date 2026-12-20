import QtQuick
import Harmony

// Now playing's "Images" background: the chosen pictures, blurred (once, by the backend), one at a time under a dark
// veil, cross-fading to the next every 20 s from a random start. Until one is ready (or with none left on disk), the
// frosty cover.
Item {
    id: bg
    property bool running: true
    readonly property var paths: Theme.get("np.images", [])
    readonly property var ready: Backend.coversRev >= 0 ? paths.map(p => Backend.blurredImage(p)).filter(u => u !== "") : []
    property int i: Math.floor(Math.random() * 1000)
    readonly property string current: ready.length ? ready[i % ready.length] : ""

    Timer { interval: 20000; repeat: true; running: bg.running && bg.ready.length > 1; onTriggered: bg.i++ }

    FrostyBackground { anchors.fill: parent; visible: bg.ready.length === 0; running: bg.running && visible }
    Rectangle { anchors.fill: parent; color: "#0E0E11"; visible: bg.ready.length > 0 }
    // two layers: the new picture fades in over the old one
    property bool flip: false
    onCurrentChanged: { flip = !flip; (flip ? a : b).source = current }
    Image {
        id: a
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
        opacity: bg.flip && status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 1400 } }
    }
    Image {
        id: b
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        smooth: true
        opacity: !bg.flip && status === Image.Ready ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 1400 } }
    }
    // the veil; in Seamless the one its own backdrop has on Now playing, so the text sits on the same darkness
    Rectangle {
        anchors.fill: parent
        visible: bg.ready.length > 0
        gradient: Gradient {
            GradientStop { position: 0; color: Qt.rgba(0, 0, 0, Theme.seamless ? .70 : .5) }
            GradientStop { position: .5; color: Qt.rgba(0, 0, 0, Theme.seamless ? .78 : .5) }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, Theme.seamless ? .90 : .5) }
        }
    }
}

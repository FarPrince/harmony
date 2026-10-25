import QtQuick
import Harmony

// A floating snackbar at the bottom left, above the play bar, for two seconds.
Rectangle {
    id: t
    property QtObject cs: Theme.lib
    property string text: ""
    radius: Theme.lg
    color: cs.inverseSurface
    width: Math.min(360, label.implicitWidth + 32)
    height: label.implicitHeight + 28
    opacity: 0
    visible: opacity > 0
    function show(msg) { text = msg; opacity = 1; timer.restart() }
    Behavior on opacity { NumberAnimation { duration: Theme.effects } }
    Text {
        id: label
        anchors.centerIn: parent
        width: Math.min(implicitWidth, 328)
        text: t.text
        color: t.cs.fgInverseSurface
        font.pixelSize: Theme.body
        wrapMode: Text.Wrap
    }
    Timer { id: timer; interval: 2000; onTriggered: t.opacity = 0 }
}

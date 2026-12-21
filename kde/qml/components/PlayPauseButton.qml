import QtQuick
import Harmony

// The signature expressive media button: a circle while paused that morphs into a rounded square while playing,
// and squashes when pressed.
Item {
    id: b
    property QtObject cs: Theme.lib
    property bool playing: false
    property bool enabled_: true
    property real size: 56
    signal clicked()
    implicitWidth: size
    implicitHeight: size

    property real t: playing ? 1 : 0
    Behavior on t { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
    property real press: area.pressed ? 1 : 0
    Behavior on press { NumberAnimation { duration: Theme.fastEffects } }

    Rectangle {
        anchors.centerIn: parent
        width: b.size
        height: b.size
        // Seamless presses like its other buttons: a circle that turns into a rounded square, with a pressed layer
        scale: Theme.seamless ? 1 : 1 - 0.05 * b.press
        radius: Theme.seamless ? (area.pressed ? 12 : b.size / 2)
                               : Math.max(4, Math.min(b.size / 2, (b.size / 2 + (b.size * 0.3 - b.size / 2) * b.t) * (1 - 0.35 * b.press)))
        Behavior on radius { enabled: Theme.seamless; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        color: b.enabled_ ? (Theme.seamless ? "transparent" : b.cs.primary) : Theme.alpha(b.cs.fgSurface, 0.12)
        StateLayer { tint: Theme.seamless ? "white" : b.cs.fgPrimary; hovered: area.containsMouse && b.enabled_; pressed: Theme.seamless && area.pressed }
        Icon {
            anchors.centerIn: parent
            icon: b.playing ? Icons.pause : Icons.playArrow
            size: b.size * 0.5
            color: b.enabled_ ? (Theme.seamless ? "white" : b.cs.fgPrimary) : Theme.alpha(b.cs.fgSurface, 0.38)
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: b.enabled_
        cursorShape: Qt.PointingHandCursor
        onClicked: b.clicked()
    }
}

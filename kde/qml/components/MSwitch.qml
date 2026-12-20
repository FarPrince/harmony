import QtQuick
import Harmony

// Material 3 switch, with a check in the thumb while on.
Item {
    id: sw
    property QtObject cs: Theme.lib
    property bool checked: false
    signal toggled(bool on)
    implicitWidth: 52
    implicitHeight: 32
    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: sw.checked ? (Theme.seamless ? Theme.alpha(sw.cs.fgSurface, .9) : sw.cs.primary) : Theme.seamless ? "transparent" : sw.cs.surfaceContainerHighest
        border.width: sw.checked ? 0 : 2
        border.color: Theme.seamless ? Theme.alpha(sw.cs.fgSurface, .5) : sw.cs.outline
        Behavior on color { ColorAnimation { duration: Theme.effects } }
    }
    Rectangle {
        id: thumb
        property real d: sw.checked ? 24 : ma.pressed ? 28 : 16
        width: d; height: d; radius: d / 2
        y: (sw.height - d) / 2
        x: sw.checked ? sw.width - d - 4 : 8 - (d - 16) / 2
        color: sw.checked ? (Theme.seamless ? "black" : sw.cs.fgPrimary) : Theme.seamless ? Theme.alpha(sw.cs.fgSurface, .7) : sw.cs.outline
        Behavior on x { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
        Behavior on d { NumberAnimation { duration: Theme.fastEffects } }
        Icon { anchors.centerIn: parent; visible: sw.checked; icon: Icons.check; size: 16; color: Theme.seamless ? "white" : sw.cs.fgPrimaryContainer }
    }
    MouseArea { id: ma; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: sw.toggled(!sw.checked) }
}

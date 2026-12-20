import QtQuick
import Harmony

// Once something is picked: play, shuffle, play next or add to the queue all at once.
Rectangle {
    id: sb
    property QtObject cs: Theme.lib
    visible: opacity > 0
    opacity: Nav.selecting ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: Theme.fastSpatial } }
    // it springs up from below the edge, as Flutter's AnimatedSlide (1.4 of its height)
    transform: Translate {
        y: Nav.selecting ? 0 : sb.height * 1.4
        Behavior on y { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
    }
    radius: Theme.xl
    color: Theme.seamless ? Qt.rgba(0, 0, 0, .6) : cs.surfaceContainerHighest
    width: row.implicitWidth + 24
    height: 64
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8
        IconButton { cs: sb.cs; icon: Icons.close; tip: "Clear selection"; anchors.verticalCenter: parent.verticalCenter; onClicked: Nav.clearSelection() }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Nav.selection.length + " selected"
            color: sb.cs.fgSurface
            font.pixelSize: Theme.body
            font.weight: Font.DemiBold
            rightPadding: 8
        }
        PillButton { cs: sb.cs; kind: "filled"; icon: Icons.playArrow; text: "Play"; onClicked: { Nav.act("play", Nav.selectionTracks(), 0); Nav.clearSelection() } }
        PillButton { cs: sb.cs; kind: "tonal"; icon: Icons.shuffle; text: "Shuffle"; onClicked: { Nav.act("shuffle", Nav.selectionTracks(), 0); Nav.clearSelection() } }
        PillButton { cs: sb.cs; kind: "tonal"; icon: Icons.queuePlayNext; text: "Play next"; onClicked: { Nav.act("next", Nav.selectionTracks(), 0); Nav.clearSelection() } }
        PillButton { cs: sb.cs; kind: "tonal"; icon: Icons.queueMusic; text: "Add to queue"; onClicked: { Nav.act("queue", Nav.selectionTracks(), 0); Nav.clearSelection() } }
    }
}

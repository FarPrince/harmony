import QtQuick
import Harmony

// Album / artist / genre tile: the cover grows a little under the pointer, shrinks while picked, and offers a check
// box to pick it on hover or while something is picked.
Item {
    id: t
    property QtObject cs: Theme.lib
    property var scope: null
    property int index_: 0
    property string kind: "album"
    property string key: ""
    property string title: ""
    property string sub: ""
    property int coverTrack: -1
    property bool round: false
    property var itemAt: null      // (i) → {kind, key}, for Shift+click ranges
    signal open()
    signal menuRequested(real x, real y)
    readonly property bool selected: Nav.selecting && Nav.isSelected(kind, key)

    Rectangle {
        anchors.fill: parent
        radius: Theme.xl
        color: "transparent"
        StateLayer { tint: t.cs.fgSurface; hovered: ma.containsMouse; pressed: ma.pressed }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (m) => {
            if (m.button === Qt.RightButton) { t.menuRequested(m.x, m.y); return }
            if (!Nav.tap(m.modifiers, t.scope, t.index_, t.itemAt)) t.open()
        }
        onPressAndHold: Nav.toggleSelected({ kind: t.kind, key: t.key, label: t.title }, t.scope, t.index_)
    }
    Column {
        x: 8
        y: 8
        width: parent.width - 16
        spacing: 0
        Item {
            width: parent.width
            height: width
            CoverArt {
                id: art
                anchors.centerIn: parent
                cs: t.cs
                track: t.coverTrack
                artist: t.kind === "artist" ? t.key : ""
                size: parent.width
                radius: Theme.xl
                round: t.round
                selected: t.selected
                scale: t.selected ? .92 : ma.containsMouse ? 1.04 : 1
                Behavior on scale { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
            }
            Rectangle {
                visible: !t.selected && (ma.containsMouse || Nav.selecting)
                x: t.round ? parent.width * .1 : 8
                y: t.round ? parent.width * .1 : 8
                width: 34; height: 34; radius: 17
                color: Theme.alpha(t.cs.surface, .85)
                Icon { anchors.centerIn: parent; icon: Icons.checkCircleOutline; size: 22; color: t.cs.fgSurface }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Nav.toggleSelected({ kind: t.kind, key: t.key, label: t.title }, t.scope, t.index_)
                }
            }
        }
        Item { width: 1; height: 10 }
        Text {
            width: parent.width
            text: t.title
            elide: Text.ElideRight
            color: t.cs.fgSurface
            font.pixelSize: Theme.titleSmall
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            text: t.sub
            elide: Text.ElideRight
            color: t.cs.fgSurfaceVariant
            font.pixelSize: 12
        }
    }
}

import QtQuick
import Harmony

// One place in a chart: the rank (with how far it moved), the picture, the name, a bar of its plays against the top
// entry's, the plays, and the button for the ListenBrainz details. Clicking the row opens what the library has for it.
Item {
    id: t
    property QtObject cs: Theme.lib
    property string kind: "tracks" // artists, albums, tracks
    property var row: ({})
    property int peak: 0
    property bool showChange: false
    signal clicked()
    signal info()
    height: 60
    readonly property bool hasTrack: row.track !== undefined && row.track !== null

    Rectangle {
        y: 2
        width: parent.width
        height: parent.height - 4
        radius: Theme.lgPlus
        color: "transparent"
        StateLayer { tint: t.cs.fgSurface; hovered: ma.containsMouse; pressed: ma.pressed }
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: t.clicked() }

    Row {
        x: 4
        width: parent.width - 8
        height: parent.height
        Column {
            width: 40
            anchors.verticalCenter: parent.verticalCenter
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: t.row.rank
                color: t.cs.fgSurface
                font.pixelSize: Theme.body
                font.weight: Font.Bold
            }
            // how far it moved: NEW, an arrow and the places, or a dash for the same place
            Item {
                visible: t.showChange && (t.row.isNew || (t.row.change !== null && t.row.change !== undefined))
                anchors.horizontalCenter: parent.horizontalCenter
                width: childrenRect.width
                height: 16
                Text {
                    visible: t.row.isNew === true
                    anchors.verticalCenter: parent.verticalCenter
                    text: "NEW"
                    color: t.cs.primary
                    font.pixelSize: 9
                    font.weight: Font.ExtraBold
                    font.letterSpacing: .5
                }
                Icon {
                    visible: !t.row.isNew && t.row.change === 0
                    anchors.verticalCenter: parent.verticalCenter
                    icon: Icons.remove
                    size: 14
                    color: t.cs.fgSurfaceVariant
                }
                Row {
                    visible: !t.row.isNew && !!t.row.change
                    anchors.verticalCenter: parent.verticalCenter
                    readonly property color c: t.row.change > 0 ? "#3fb27f" : t.cs.error
                    Icon { icon: t.row.change > 0 ? Icons.arrowDropUp : Icons.arrowDropDown; size: 18; color: parent.c; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Math.abs(t.row.change || 0)
                        color: parent.c
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }
                }
            }
        }
        Item { width: 4; height: 1 }
        LbPicture {
            anchors.verticalCenter: parent.verticalCenter
            cs: t.cs
            size: 38
            kind: t.kind === "artists" ? "artist" : t.kind === "albums" ? "album" : "track"
            name: t.row.name || ""
            track: t.hasTrack ? t.row.track : -1
            url: t.row.image || ""
        }
        Item { width: 10; height: 1 }
        Column {
            width: parent.width - 40 - 4 - 38 - 10 - 8 - 56 - info.width
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width
                text: t.row.name || ""
                elide: Text.ElideRight
                color: t.cs.fgSurface
                font.pixelSize: Theme.body
                font.weight: Font.Medium
            }
            Text {
                visible: (t.row.artist || "") !== ""
                width: parent.width
                text: t.row.artist || ""
                elide: Text.ElideRight
                color: t.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
            Item { width: 1; height: 4 }
            Rectangle {
                width: parent.width
                height: 4
                radius: 2
                color: t.cs.surfaceContainerHighest
                Rectangle { width: t.peak > 0 ? parent.width * t.row.playcount / t.peak : 0; height: 4; radius: 2; color: t.cs.primary }
            }
        }
        Item { width: 8; height: 1 }
        Text {
            width: 56
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: Theme.fmtInt(t.row.playcount || 0)
            color: t.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
        IconButton {
            id: info
            anchors.verticalCenter: parent.verticalCenter
            cs: t.cs
            w: 32
            h: 32
            icon: Icons.infoOutline
            iconSize: 20
            tip: "ListenBrainz details"
            onClicked: t.info()
        }
    }
}

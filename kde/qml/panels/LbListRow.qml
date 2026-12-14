import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A row of the ListenBrainz lists popup: a top track (the library's cover when it has the track, else the picture
// ListenBrainz sent), a top album, or a track of an album (its number and length).
Rectangle {
    id: r
    required property var modelData
    property QtObject cs: Theme.lib
    property string kind: "topTracks"
    property string who: ""
    signal clicked()
    readonly property var it: modelData
    readonly property bool hasTrack: it.track !== undefined && it.track !== null
    height: 56
    radius: Theme.lg
    color: "transparent"
    StateLayer { tint: r.cs.fgSurface; hovered: ma.containsMouse; pressed: ma.pressed }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: r.clicked() }


    Row {
        x: 8
        width: parent.width - 16
        height: parent.height
        spacing: 12
        Item {
            width: 44
            height: 44
            anchors.verticalCenter: parent.verticalCenter
            LbPicture {
                visible: r.kind !== "trackList"
                cs: r.cs
                kind: r.kind === "topAlbums" ? "album" : "track"
                name: r.it.name
                track: r.hasTrack ? r.it.track : -1
                url: r.it.image || ""
            }
            Text {
                visible: r.kind === "trackList"
                anchors.centerIn: parent
                text: r.it.rank
                color: r.cs.fgSurfaceVariant
                font.pixelSize: Theme.body
                font.weight: Font.Bold
            }
        }
        Column {
            width: parent.width - 44 - trailing.width - 24
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width
                text: r.it.name
                elide: Text.ElideRight
                color: r.cs.fgSurface
                font.pixelSize: Theme.body
                font.weight: Font.Medium
            }
            Text {
                visible: r.kind === "topTracks" && r.it.listeners !== null && r.it.listeners !== undefined
                width: parent.width
                text: visible ? Theme.fmtInt(r.it.listeners) + " listeners" : ""
                elide: Text.ElideRight
                color: r.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
        }
        Text {
            id: trailing
            anchors.verticalCenter: parent.verticalCenter
            text: r.kind === "trackList" ? (r.it.seconds ? Theme.fmtTime(r.it.seconds) : "–")
                : (r.it.playcount === null || r.it.playcount === undefined ? "" : Theme.fmtInt(r.it.playcount) + " listens")
            color: r.cs.fgSurfaceVariant
            font.pixelSize: 12
        }
    }
}

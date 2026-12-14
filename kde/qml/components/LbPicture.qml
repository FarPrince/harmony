import QtQuick
import Harmony

// The picture of something ListenBrainz lists: an artist's round one (the library's or Deezer's, see Backend.artistImage),
// else the library's cover of the album or track when it has one ([track]), else the picture ListenBrainz sent ([url]).
Item {
    id: p
    property QtObject cs: Theme.lib
    property string kind: "album" // artist, album, track
    property string name: ""
    property int track: -1
    property string url: ""
    property real size: 44
    width: size
    height: size
    CoverArt {
        visible: p.kind === "artist" || p.track >= 0
        cs: p.cs
        size: p.size
        radius: Theme.md
        round: p.kind === "artist"
        artist: p.kind === "artist" ? p.name : ""
        track: p.kind === "artist" ? -1 : p.track
    }
    Rectangle {
        visible: p.kind !== "artist" && p.track < 0
        anchors.fill: parent
        radius: Theme.md
        color: p.cs.surfaceContainerHighest
        Icon { anchors.centerIn: parent; visible: pic.status !== Image.Ready; icon: Icons.musicNote; size: p.size * .45; color: Theme.alpha(p.cs.fgSurfaceVariant, .6) }
        RoundedImage {
            id: pic
            anchors.fill: parent
            radius: Theme.md
            sourceSize: Qt.size(p.size * 2, p.size * 2)
            source: parent.visible ? p.url : ""
        }
    }
}

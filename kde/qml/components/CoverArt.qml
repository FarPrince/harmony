import QtQuick
import Harmony

// A track's cover with rounded corners (or round), a note on a tinted square while there is none. Covers decode at
// a few fixed sizes, so a resize never decodes them again.
Item {
    id: c
    property QtObject cs: Theme.lib
    property int track: -1
    property string artist: ""     // set for an artist: their picture (see Backend.artistImage), else the track's cover
    property real size: 48
    property real radius: 12
    property bool round: false
    property bool selected: false
    width: size
    height: size
    // coversRev is read in the test (not in a comma expression, which newer Qt compiles away) so a cover found later shows
    readonly property string src: Backend.coversRev < 0 ? ""
        : (artist !== "" ? Backend.artistImage(artist) : "") || (track >= 0 ? Backend.cover(track) : "")
    readonly property int bucket: {
        const px = size * Screen.devicePixelRatio
        const b = [96, 160, 256, 384, 512, 768]
        for (let i = 0; i < b.length; i++) if (px <= b[i]) return b[i]
        return 1024
    }

    Rectangle {
        id: mask
        anchors.fill: parent
        radius: c.round ? width / 2 : c.radius
        color: c.cs.surfaceContainerHighest
        clip: false
        Icon {
            anchors.centerIn: parent
            visible: img.status !== Image.Ready
            icon: c.track < 0 && c.artist !== "" ? Icons.person : Icons.musicNote
            size: c.size * 0.45
            color: Theme.alpha(c.cs.fgSurfaceVariant, 0.6)
        }
    }
    RoundedImage {
        id: img
        anchors.fill: parent
        radius: c.round ? width / 2 : c.radius
        source: c.src
        sourceSize: Qt.size(c.bucket, c.bucket)
    }
    Rectangle {
        anchors.fill: parent
        visible: c.selected
        radius: c.round ? width / 2 : c.radius
        color: Theme.alpha(c.cs.primary, 0.72)
        Icon { anchors.centerIn: parent; icon: Icons.check; color: c.cs.fgPrimary }
    }
}

import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import QtQuick.Dialogs
import Harmony

// Edit tags: title, artist, album, album artist, genre, year, track, disc and the cover (replace or remove).
// For an album ([album] true) only the fields the tracks share, applied to every track.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property var tracks: []
    property bool album: false
    property var info: ({})
    property string cover: ""      // a new cover's file, "" to keep it, "-" to remove it
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(620, parent ? parent.width - 48 : 620)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }

    function edit(trackList, isAlbum) {
        tracks = trackList
        album = isAlbum
        info = JSON.parse(Backend.trackInfo(trackList[0]))
        cover = ""
        const v = (x) => x === null || x === undefined ? "" : String(x)
        fTitle.text = v(info.title); fArtist.text = v(info.artist); fAlbum.text = v(info.album)
        fAlbumArtist.text = v(info.albumArtist); fGenre.text = v(info.genre); fYear.text = v(info.year)
        fTrack.text = v(info.trackNo); fDisc.text = v(info.discNo)
        open()
    }
    function save() {
        const e = {}
        const put = (k, f, num) => { if (f.text !== String(d.info[k] === null || d.info[k] === undefined ? "" : d.info[k])) e[k] = num ? (parseInt(f.text) || null) : f.text }
        if (!d.album) { put("title", fTitle); put("artist", fArtist); put("trackNo", fTrack, true); put("discNo", fDisc, true) }
        put("album", fAlbum); put("albumArtist", fAlbumArtist); put("genre", fGenre); put("year", fYear, true)
        if (d.cover === "-") e.cover = ""
        else if (d.cover !== "") e.cover = d.cover.replace(/^file:\/\//, "")
        const err = Backend.editTags(JSON.stringify(d.tracks), JSON.stringify(e))
        Backend.toast(err === "" ? "Tags saved" : "Something went wrong: " + err)
        close()
    }
    FileDialog { id: pick; title: "Choose"; nameFilters: ["Images (*.jpg *.jpeg *.png *.webp)"]; onAccepted: d.cover = selectedFile.toString() }

    component Field: Column {
        property alias text: tf.text
        property string label: ""
        spacing: 4
        Text { text: parent.label; color: d.cs.fgSurfaceVariant; font.pixelSize: 12; font.weight: Font.DemiBold }
        TextField {
            id: tf
            width: parent.width
            color: d.cs.fgSurface
            font.pixelSize: Theme.body
            selectByMouse: true
            leftPadding: 14
            background: Rectangle { radius: Theme.lg; color: d.cs.surfaceContainerHighest; border.width: tf.activeFocus ? 2 : 0; border.color: d.cs.primary }
        }
    }

    contentItem: Column {
        spacing: 12
        Text {
            text: d.album ? "Edit album (" + d.tracks.length + (d.tracks.length === 1 ? " track)" : " tracks)") : "Edit tags"
            color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold
        }
        Text { text: "Writes to the audio file on disk."; color: d.cs.fgSurfaceVariant; font.pixelSize: Theme.bodySmall }
        Row {
            spacing: 16
            width: parent.width
            Item {
                width: 120; height: 120
                CoverArt { visible: d.cover === ""; cs: d.cs; track: d.tracks.length ? d.tracks[0] : -1; size: 120; radius: Theme.lg }
                RoundedImage { visible: d.cover !== "" && d.cover !== "-"; anchors.fill: parent; radius: Theme.lg; source: d.cover !== "-" ? d.cover : ""; sourceSize: Qt.size(256, 256) }
                Rectangle { visible: d.cover === "-"; anchors.fill: parent; radius: Theme.lg; color: d.cs.surfaceContainerHighest
                    Icon { anchors.centerIn: parent; icon: Icons.hideImageOutlined; color: d.cs.fgSurfaceVariant } }
            }
            Column {
                spacing: 8
                anchors.verticalCenter: parent.verticalCenter
                PillButton { cs: d.cs; kind: "tonal"; icon: Icons.addPhotoAlternateOutlined; text: "Replace cover"; onClicked: pick.open() }
                PillButton { cs: d.cs; kind: "text"; icon: Icons.hideImageOutlined; text: "Remove cover"; onClicked: d.cover = "-" }
            }
        }
        Grid {
            width: parent.width
            columns: 2
            columnSpacing: 12
            rowSpacing: 10
            readonly property real cw: (width - 12) / 2
            Field { id: fTitle; label: "Title"; width: parent.cw; visible: !d.album }
            Field { id: fArtist; label: "Artist"; width: parent.cw; visible: !d.album }
            Field { id: fAlbum; label: "Album"; width: parent.cw }
            Field { id: fAlbumArtist; label: "Album artist"; width: parent.cw }
            Field { id: fGenre; label: "Genre"; width: parent.cw }
            Field { id: fYear; label: "Year"; width: parent.cw }
            Field { id: fTrack; label: "Track"; width: parent.cw; visible: !d.album }
            Field { id: fDisc; label: "Disc"; width: parent.cw; visible: !d.album }
        }
        Row {
            anchors.right: parent.right
            spacing: 8
            PillButton { cs: d.cs; kind: "text"; text: "Cancel"; onClicked: d.close() }
            PillButton { cs: d.cs; kind: "filled"; text: "Save"; onClicked: d.save() }
        }
    }
}

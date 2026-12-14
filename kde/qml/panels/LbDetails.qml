import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// What ListenBrainz (with MusicBrainz) knows about a track, its artist and its album: a section each.
// Give [track] for a track, [album] for an album, or just an [artist]; a track's album is shown too once ListenBrainz has
// said which one it is on. Made for one showing and destroyed when it closes.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property string artist: ""
    property string track: ""
    property string album: ""
    readonly property bool connected: { try { return JSON.parse(Backend.listenbrainz).connected === true } catch (e) { return false } }
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    width: Math.min(560, parent ? parent.width - 48 : 560)
    readonly property real maxH: parent ? parent.height * .88 : 600
    height: Math.min(implicitHeight, maxH)
    padding: 0
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    onOpened: Nav.popups++
    onClosed: { Nav.popups--; destroy() }

    LbLookup { id: trackInfo; kind: "track"; artist: d.artist; name: d.track; active: d.track !== "" }
    LbLookup { id: artistInfo; kind: "artist"; artist: d.artist; name: d.track }
    // the album given, else the one ListenBrainz says the track is on
    readonly property bool knownAlbum: album !== ""
    readonly property string albumArtist: knownAlbum ? artist : trackInfo.data && trackInfo.data.artist ? trackInfo.data.artist : artist
    readonly property string albumName: knownAlbum ? album : trackInfo.data ? trackInfo.data.album : ""
    LbLookup { id: albumInfo; kind: "album"; artist: d.albumArtist; name: d.albumName; active: d.albumName !== "" }

    function search(q) { close(); Nav.searchFor(q) }
    function showLists(title, artist, lists) { listsComp.createObject(d.parent, { cs: d.cs, title: title, artist: artist, lists: lists }).open() }
    Component { id: listsComp; LbLists {} }

    contentItem: Column {
        Item {
            width: parent.width
            height: 60
            Text {
                x: 24
                width: parent.width - x - 56
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 6
                text: "ListenBrainz details"
                elide: Text.ElideRight
                color: d.cs.fgSurface
                font.pixelSize: Theme.titleLarge
            }
            IconButton {
                anchors.right: parent.right
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 6
                cs: d.cs
                icon: Icons.close
                tip: "Close"
                onClicked: d.close()
            }
        }
        Flickable {
            id: flick
            width: parent.width
            height: Math.min(sections.implicitHeight, d.maxH - 60)
            contentHeight: sections.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            WheelScroll { flick: flick }
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8 }
            Column {
                id: sections
                x: 16
                width: flick.width - 32
                bottomPadding: 20
                topPadding: 4
                LbSection {
                    visible: d.track !== ""
                    width: parent.width
                    cs: d.cs
                    kind: "track"
                    name: d.track
                    artist: d.artist
                    lookup: trackInfo
                    onSearched: (q) => d.search(q)
                }
                LbSection {
                    width: parent.width
                    cs: d.cs
                    kind: "artist"
                    name: d.artist
                    artist: d.artist
                    lookup: artistInfo
                    onSearched: (q) => d.search(q)
                    onListsRequested: (t, a, l) => d.showLists(t, a, l)
                }
                // nothing for a track ListenBrainz knows no album for, and a track's album only once it is known
                LbSection {
                    visible: d.albumName !== "" && (d.knownAlbum || !albumInfo.loading)
                    width: parent.width
                    cs: d.cs
                    kind: "album"
                    name: d.albumName
                    artist: d.albumArtist
                    lookup: albumInfo
                    onSearched: (q) => d.search(q)
                    onListsRequested: (t, a, l) => d.showLists(t, a, l)
                }
                Text {
                    visible: !d.connected
                    x: 8
                    width: parent.width - 16
                    topPadding: 4
                    text: "Connect ListenBrainz in Settings to look things up here."
                    wrapMode: Text.Wrap
                    color: d.cs.fgSurfaceVariant
                    font.pixelSize: 12
                }
            }
        }
    }
}

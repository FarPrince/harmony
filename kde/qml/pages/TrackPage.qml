import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A page of tracks: the header (with the album's, artist's or search's grids), the column heads, then the rows.
// kind: tracks, added, recent, most, album, artist, genre, search.
ListView {
    id: page
    WheelScroll { flick: page }
    property QtObject cs: Theme.lib
    property string kind: "tracks"
    property string arg: ""
    property bool wide: width > 700
    readonly property var info: Backend.rev >= 0 && Backend.listenbrainz !== undefined ? JSON.parse(Backend.pageInfo(kind, arg)) : ({})
    readonly property bool sortable: kind === "tracks"
    readonly property var parts: String(Theme.get("sort.tracks", "title:asc")).split(":")
    readonly property string sortKey: sortable ? parts[0] : ""
    readonly property bool asc: !sortable || parts.length < 2 || parts[1] !== "desc"
    readonly property bool showExtra: kind === "recent" || kind === "most"

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // the header grows once the page info is in; at the top, stay at the top instead of leaving it above the view
    property real topY: 0
    onOriginYChanged: { if (Math.abs(contentY - topY) < 1) contentY = originY; topY = originY }
    cacheBuffer: 240
    reuseItems: true
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8 }

    model: TrackList { id: tracks }
    function reload() { tracks.load(kind, arg, sortKey, asc) }
    Component.onCompleted: { reload(); visited() }
    onSortKeyChanged: reload()
    onAscChanged: reload()
    // the page loader keeps this page when only the kind or arg changes (Tracks to Recently played, album to album)
    onKindChanged: Qt.callLater(restart)
    onArgChanged: Qt.callLater(restart)
    function restart() { reload(); contentY = originY; visited() } // a new page starts at its top
    Connections { target: Backend; function onRevChanged() { page.reload() } }
    // Recently played and Most played from ListenBrainz: fetched again as they open when older than a little while, and
    // shown anew whenever the history changes
    function visited() { if (showExtra) Backend.lbRefreshHistory(kind, false) }
    Connections { target: Backend; enabled: page.showExtra; function onListenbrainzChanged() { page.reload() } }

    header: Column {
        width: page.width
        PageHeader {
            cs: page.cs
            title: page.info.title || ""
            subtitle: page.info.subtitle || ""
            badge: page.info.badge || ""
            coverTrack: page.info.coverTrack !== undefined && page.info.coverTrack !== null ? page.info.coverTrack : -1
            round: page.info.round === true
            artist: page.kind === "artist" ? page.arg : ""
            links: page.info.links || []
            plainArtist: page.info.artist || ""
            PillButton {
                cs: page.cs; kind: "filled"; icon: Icons.playArrow; text: "Play"
                visible: tracks.ids !== "[]" && tracks.ids !== ""
                onClicked: Nav.act("play", tracks.ids, 0)
            }
            PillButton {
                cs: page.cs; kind: "tonal"; icon: Icons.shuffle; text: "Shuffle"
                visible: tracks.ids !== "[]" && tracks.ids !== ""
                onClicked: Nav.act("shuffle", tracks.ids, 0)
            }
            SortButton {
                visible: page.sortable
                cs: page.cs
                pageKey: "tracks"
                options: [{ key: "title", label: "Title" }, { key: "artist", label: "Artist" }, { key: "album", label: "Album" },
                          { key: "year", label: "Year" }, { key: "time", label: "Duration" }, { key: "added", label: "Date added" },
                          { key: "plays", label: "Play count" }]
            }
            PillButton {
                visible: page.info.listenbrainz === true
                cs: page.cs; kind: "outlined"; icon: Icons.refresh; text: "Refresh from ListenBrainz"
                enabled_: !page.info.loading
                onClicked: Backend.lbRefreshHistory(page.kind, true)
            }
            PillButton {
                visible: page.kind === "album"
                cs: page.cs; kind: "outlined"; icon: Icons.edit; text: "Edit album tags"
                onClicked: Nav.editAlbum(page.arg)
            }
            PillButton {
                visible: Nav.lbLookups && (page.kind === "album" || page.kind === "artist") && !page.info.missing
                cs: page.cs; kind: "outlined"; icon: Icons.infoOutline; text: "ListenBrainz details"
                onClicked: {
                    if (page.kind === "artist") Nav.lbDetails(page.info.title, "", "")
                    else Nav.lbDetails(page.info.links && page.info.links.length ? page.info.links[0] : page.info.artist, "", page.info.title)
                }
            }
        }
        // the artist's albums, or the search's artists and albums
        Loader {
            active: page.kind === "artist" || page.kind === "search"
            width: page.width
            height: active && item ? item.implicitHeight : 0 // an unloaded Loader keeps its last height otherwise
            sourceComponent: Column {
                width: page.width
                TileSection {
                    view: page
                    cs: page.cs
                    title: page.kind === "search" ? "Artists" : ""
                    kind: page.kind === "search" ? "searchArtists" : ""
                    arg: page.arg
                    visible: page.kind === "search" && count > 0
                }
                TileSection {
                    view: page
                    cs: page.cs
                    title: "Albums"
                    kind: page.kind === "search" ? "searchAlbums" : "artistAlbums"
                    arg: page.arg
                    visible: count > 0
                }
                Text {
                    visible: tracks.count > 0
                    leftPadding: 24
                    topPadding: 12
                    bottomPadding: 8
                    text: page.kind === "search" ? "Tracks · " + tracks.count : "Tracks"
                    color: page.cs.fgSurface
                    font.pixelSize: Theme.titleLarge
                    font.weight: Font.DemiBold
                }
            }
        }
        // column heads of the Tracks page: click to sort, again to turn the order around
        Item {
            visible: page.sortable && tracks.count > 0
            width: page.width
            height: visible ? 32 : 0
            Row {
                x: 32 + 58
                width: page.width - 64 - 58 - 40
                anchors.verticalCenter: parent.verticalCenter
                readonly property real flexW: width - 52
                Repeater {
                    model: page.wide ? [["title", "TITLE", 3], ["artist", "ARTIST", 2], ["album", "ALBUM", 2]] : [["title", "TITLE", 7]]
                    delegate: Item {
                        required property var modelData
                        width: parent.flexW * modelData[2] / 7
                        height: 20
                        Text {
                            text: modelData[1] + (page.sortKey === modelData[0] ? (page.asc ? " ▲" : " ▼") : "")
                            color: page.sortKey === modelData[0] ? page.cs.primary : page.cs.fgSurfaceVariant
                            font.pixelSize: Theme.labelSmall
                            font.weight: Font.DemiBold
                            font.letterSpacing: .8
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Theme.set("sort.tracks", modelData[0] + ":" + (page.sortKey === modelData[0] ? (page.asc ? "desc" : "asc") : "asc"))
                            }
                        }
                    }
                }
                Text {
                    width: 52
                    horizontalAlignment: Text.AlignRight
                    text: "TIME" + (page.sortKey === "time" ? (page.asc ? " ▲" : " ▼") : "")
                    color: page.sortKey === "time" ? page.cs.primary : page.cs.fgSurfaceVariant
                    font.pixelSize: Theme.labelSmall
                    font.weight: Font.DemiBold
                    font.letterSpacing: .8
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Theme.set("sort.tracks", "time:" + (page.sortKey === "time" ? (page.asc ? "desc" : "asc") : "asc"))
                    }
                }
            }
        }
        EmptyState {
            visible: tracks.count === 0 && page.kind !== "search" && page.kind !== "artist"
            width: page.width
            height: visible ? Math.max(implicitHeight, page.height - 260) : 0
            cs: page.cs
            icon: Backend.trackCount === 0 ? Icons.libraryMusic : page.kind === "recent" ? Icons.history : page.kind === "most" ? Icons.queueMusic : Icons.newReleases
            title: Backend.trackCount === 0 ? "Your library is empty" : page.info.title || ""
            text: Backend.trackCount === 0 ? "Add a music folder to get started." : page.info.emptyText || "Songs you play will appear here."
            action: Backend.trackCount === 0 ? "Add music folder" : ""
            onActivated: Nav.go("settings")
        }
        EmptyState {
            visible: page.kind === "search" && tracks.count === 0
            width: page.width
            height: visible ? 280 : 0
            cs: page.cs
            icon: Icons.searchOff
            title: "Nothing found for “" + page.arg + "”"
        }
    }
    footer: Item { width: 1; height: 24 }

    delegate: Item {
        id: cell
        required property int index
        required property int track
        required property string title
        required property string artist
        required property var artists
        required property string album
        required property string albumKey
        required property string time
        required property string extra
        required property int slot
        required property bool local
        required property string image
        required property bool now
        width: page.width
        height: 60
        // a ListenBrainz entry with no file here
        LbRow {
            visible: !cell.local
            x: 16
            width: page.width - 32
            cs: page.cs
            title: cell.title
            artist: cell.artist
            album: cell.album
            image: cell.image
            time: cell.time
            extra: cell.extra
            bold: cell.now
            showExtra: page.showExtra
            wide: page.wide
            clickable: Nav.lbLookups
            onClicked: Nav.lbDetails(cell.artist, cell.title, cell.album)
        }
        TrackRow {
            visible: cell.local
            x: 16
            width: page.width - 32
            cs: page.cs
            list: tracks
            rowIndex: cell.slot
            track: cell.track
            title: cell.title
            artist: cell.artist
            artists: cell.artists
            album: cell.album
            albumKey: cell.albumKey
            time: cell.time
            extra: cell.extra
            showExtra: page.showExtra
            nowWhenPlaying: page.kind === "recent"
            wide: page.wide
            onMenuRequested: (item, x, y, atPointer) => Nav.trackMenu(item, x, y, atPointer, cell.track, tracks, cell.slot)
        }
    }
}

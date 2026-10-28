import QtQuick
import QtQuick.Controls.Basic
import Harmony

// Albums, Artists or Genres: a sortable grid of tiles.
GridView {
    id: grid
    WheelScroll { flick: grid }
    property QtObject cs: Theme.lib
    property string kind: "albums"
    readonly property string tileKind: kind === "albums" ? "album" : kind === "artists" ? "artist" : "genre"
    readonly property var info: Backend.rev >= 0 ? JSON.parse(Backend.pageInfo(kind, "")) : ({})
    readonly property var options: kind === "albums"
        ? [{ key: "name", label: "Name" }, { key: "artist", label: "Artist" }, { key: "year", label: "Year" },
           { key: "tracks", label: "Tracks" }, { key: "duration", label: "Duration" }, { key: "added", label: "Date added" }]
        : kind === "artists"
        ? [{ key: "name", label: "Name" }, { key: "tracks", label: "Tracks" }, { key: "albums", label: "Albums" }, { key: "duration", label: "Duration" }]
        : [{ key: "name", label: "Name" }, { key: "tracks", label: "Tracks" }, { key: "duration", label: "Duration" }]
    readonly property var parts: String(Theme.get("sort." + kind, "name:asc")).split(":")
    readonly property string sortKey: parts[0]
    readonly property bool asc: parts.length < 2 || parts[1] !== "desc"

    clip: true
    boundsBehavior: Flickable.StopAtBounds
    // the header grows once the page info is in; at the top, stay at the top instead of leaving it above the view
    property real topY: 0
    onOriginYChanged: { if (Math.abs(contentY - topY) < 1) contentY = originY; topY = originY }
    cacheBuffer: 400
    reuseItems: true
    leftMargin: 20
    rightMargin: 20
    readonly property real avail: width - 40
    readonly property int cols: Math.max(1, Math.ceil((avail + 12) / (210 + 12)))
    cellWidth: avail / cols
    cellHeight: cellWidth / .82 + 12 / .82
    ScrollBar.vertical: ScrollBar { width: 8 }

    model: TileList { id: tiles }
    function reload() { tiles.load(kind, "", sortKey, asc) }
    Component.onCompleted: reload()
    onSortKeyChanged: reload()
    onAscChanged: reload()
    // the page loader keeps this page when only the kind changes (Albums to Artists)
    onKindChanged: Qt.callLater(restart)
    function restart() { reload(); contentY = originY } // a new page starts at its top
    Connections { target: Backend; function onRevChanged() { grid.reload() } }

    header: Item {
        width: grid.avail
        height: ph.implicitHeight + 8
        PageHeader {
            id: ph
            x: -20
            width: grid.width
            cs: grid.cs
            title: grid.info.title || ""
            subtitle: grid.info.subtitle || ""
            SortButton { cs: grid.cs; pageKey: grid.kind; options: grid.options }
        }
    }
    footer: Item { width: 1; height: 24 }

    delegate: Item {
        id: cell
        required property int index
        required property string title
        required property string sub
        required property int coverTrack
        required property string key
        required property bool round
        width: grid.cellWidth
        height: grid.cellHeight
        TileCard {
            x: 6
            y: 6
            width: parent.width - 12
            height: parent.height - 12
            cs: grid.cs
            scope: tiles
            index_: cell.index
            kind: grid.tileKind
            key: cell.key
            title: cell.title
            sub: cell.sub
            coverTrack: cell.coverTrack
            round: cell.round
            itemAt: (i) => ({ kind: grid.tileKind, key: tiles.keyAt(i), label: "" })
            onOpen: Nav.go(grid.tileKind, cell.key)
            onMenuRequested: (x, y) => Nav.tileMenu(this, x, y, grid.tileKind, cell.key)
        }
    }
}

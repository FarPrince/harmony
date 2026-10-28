import QtQuick
import QtQml.Models
import Harmony

// A titled grid of tiles inside a scrolling page (an artist's albums, a search's artists and albums).
Column {
    id: sec
    property QtObject cs: Theme.lib
    property string title: ""
    property string kind: ""
    property string arg: ""
    property Flickable view: null
    readonly property int count: tiles.count
    width: parent ? parent.width : 800
    TileList { id: tiles }
    function reload() { if (kind !== "") { tiles.load(kind, arg, "", true); shown = 0; more.stop(); grow() } }
    // tiles are made as they come within half a screen of the view, two rows a frame (a one-letter search matches
    // hundreds, at a couple of ms each); the grid keeps its full height from the start, so what follows does not move
    property int shown: 0
    function grow() {
        const rowH = flow.tileW / .82 + 12
        const vh = view ? view.height : 1000
        const top = view ? flow.mapToItem(view.contentItem, 0, 0).y : 0
        const below = (view ? view.contentY - top : 0) + vh * 1.5
        const want = Math.min(tiles.count, Math.max(0, Math.ceil(below / rowH)) * flow.cols)
        if (want <= shown) return
        const from = shown
        shown = Math.min(want, from + 2 * flow.cols) // first: making the tiles moves the view, which calls this again
        dm.items.addGroups(from, shown - from, "shown")
        if (shown < want) more.restart()
    }
    Timer { id: more; interval: 16; onTriggered: sec.grow() }
    Connections {
        target: sec.view
        function onContentYChanged() { sec.grow() }
        function onHeightChanged() { sec.grow() }
    }
    Component.onCompleted: reload()
    onArgChanged: reload()
    Connections { target: Backend; function onRevChanged() { sec.reload() } }
    Text {
        visible: sec.title !== ""
        leftPadding: 24
        topPadding: 12
        bottomPadding: 8
        text: sec.title
        color: sec.cs.fgSurface
        font.pixelSize: Theme.titleLarge
        font.weight: Font.DemiBold
    }
    Flow {
        id: flow
        x: 20
        width: parent.width - 40
        readonly property int cols: Math.max(1, Math.ceil((width + 12) / (210 + 12)))
        readonly property real tileW: (width - (cols - 1) * 12) / cols
        onColsChanged: sec.grow()
        height: tiles.count > 0 ? Math.ceil(tiles.count / cols) * (tileW / .82 + 12) - 12 + bottomPadding : 0
        spacing: 12
        bottomPadding: 8
        Repeater {
            model: dm
        }
    }
    DelegateModel {
        id: dm
        model: tiles
        groups: DelegateModelGroup { name: "shown" }
        filterOnGroup: "shown"
        delegate: Item {
            id: cell
            required property int index
            required property string title
            required property string sub
            required property int coverTrack
            required property string key
            required property bool round
            readonly property string tileKind: sec.kind === "searchArtists" ? "artist" : "album"
            width: flow.tileW
            height: flow.tileW / .82
            TileCard {
                anchors.fill: parent
                cs: sec.cs
                scope: tiles
                index_: cell.index
                kind: cell.tileKind
                key: cell.key
                title: cell.title
                sub: cell.sub
                coverTrack: cell.coverTrack
                round: cell.round
                itemAt: (i) => ({ kind: cell.tileKind, key: tiles.keyAt(i), label: "" })
                onOpen: Nav.go(cell.tileKind, cell.key)
                onMenuRequested: (x, y) => Nav.tileMenu(this, x, y, cell.tileKind, cell.key)
            }
        }
    }
}

import QtQuick
import Harmony

// A titled grid of tiles inside a scrolling page (an artist's albums, a search's artists and albums).
Column {
    id: sec
    property QtObject cs: Theme.lib
    property string title: ""
    property string kind: ""
    property string arg: ""
    readonly property int count: tiles.count
    width: parent ? parent.width : 800
    TileList { id: tiles }
    function reload() { if (kind !== "") tiles.load(kind, arg, "", true) }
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
        spacing: 12
        bottomPadding: 8
        Repeater {
            model: tiles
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
}

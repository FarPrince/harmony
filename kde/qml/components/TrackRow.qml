import QtQuick
import Harmony

// One track in a list: cover, title, artists and album (links), the extra column (when / how often), the length and a
// menu button. Only the playing track's row looks different, and only the path decides that.
Item {
    id: row
    property QtObject cs: Theme.lib
    property var list: null       // the TrackList this row belongs to
    property int rowIndex: 0
    property int track: -1
    property string title: ""
    property string artist: ""
    property var artists: []
    property string album: ""
    property string albumKey: ""
    property string time: ""
    property string extra: ""
    property bool showExtra: false
    property bool wide: true
    property bool nowWhenPlaying: false
    signal menuRequested(var item, real x, real y, bool atPointer)
    height: 60

    readonly property bool playing: Backend.curIndex === track && track >= 0
    readonly property bool selected: Nav.selecting && Nav.isSelected("track", String(track))
    readonly property color fg: selected ? cs.fgPrimaryContainer : playing && !Theme.seamless ? cs.fgSecondaryContainer : cs.fgSurface
    readonly property color dim: selected ? Theme.alpha(cs.fgPrimaryContainer, .8)
                                 : playing && !Theme.seamless ? Theme.alpha(cs.fgSecondaryContainer, .8) : cs.fgSurfaceVariant

    Rectangle {
        anchors.fill: parent
        anchors.topMargin: 2
        anchors.bottomMargin: 2
        radius: Theme.lgPlus
        color: row.selected ? row.cs.primaryContainer : row.playing ? (Theme.seamless ? Theme.alpha(row.cs.fgSurface, .14) : row.cs.secondaryContainer) : "transparent"
        StateLayer { tint: row.fg; hovered: ma.containsMouse; pressed: ma.pressed }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: (m) => {
            if (m.button === Qt.RightButton) { row.menuRequested(row, m.x, m.y, true); return }
            const it = (i) => ({ kind: "track", key: String(row.list.trackAt(i)) })
            if (!Nav.tap(m.modifiers, row.list, row.rowIndex, it))
                Nav.act("playFrom", row.list.ids, row.rowIndex)
        }
        onPressAndHold: (m) => row.menuRequested(row, m.x, m.y, true)
    }
    Row {
        x: 8
        width: parent.width - 16
        height: parent.height
        spacing: 0
        CoverArt {
            cs: row.cs
            track: row.track
            size: 44
            radius: Theme.md
            selected: row.selected
            anchors.verticalCenter: parent.verticalCenter
        }
        Item { width: 14; height: 1 }
        readonly property real flexW: width - 44 - 14 - (row.showExtra ? 112 : 0) - 52 - 40
        Column {
            width: row.wide ? parent.flexW * 3 / 7 : parent.flexW
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width - 8
                text: row.title
                elide: Text.ElideRight
                color: row.fg
                font.pixelSize: Theme.body
                font.weight: row.playing ? Font.Bold : Font.Medium
            }
            ArtistLinks {
                visible: !row.wide
                width: parent.width - 8
                maxWidth: width
                artists: row.artists
                color: row.dim
                pixelSize: 12
            }
        }
        ArtistLinks {
            visible: row.wide
            width: row.wide ? parent.flexW * 2 / 7 : 0
            maxWidth: width
            artists: row.artists
            color: row.dim
            pixelSize: Theme.body
            anchors.verticalCenter: parent.verticalCenter
        }
        Item {
            visible: row.wide
            width: row.wide ? parent.flexW * 2 / 7 : 0
            height: parent.height
            LinkText {
                width: Math.min(implicitWidth, parent.width - 8)
                anchors.verticalCenter: parent.verticalCenter
                text: row.album
                color: row.dim
                font.pixelSize: Theme.body
                onActivated: Nav.go("album", row.albumKey)
            }
        }
        Text {
            visible: row.showExtra
            width: row.showExtra ? 112 : 0
            leftPadding: 8
            rightPadding: 8
            anchors.verticalCenter: parent.verticalCenter
            text: row.playing && row.nowWhenPlaying ? "Now" : row.extra
            elide: Text.ElideRight
            color: row.dim
            font.pixelSize: row.wide ? Theme.body : 12
            font.weight: row.playing && row.nowWhenPlaying ? Font.Bold : Font.Normal
        }
        Text {
            width: 52
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: row.time
            color: row.dim
            font.pixelSize: Theme.body
        }
        Item {
            width: 40
            height: parent.height
            Icon {
                id: more
                anchors.centerIn: parent
                icon: Icons.moreVert
                size: 20
                color: row.dim
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: row.menuRequested(more, 0, 0, false)
            }
        }
    }
}

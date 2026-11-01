import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// A second popup over the Last.fm details with the lists of an artist (top tracks, top albums, similar artists: a tab
// each) or of an album (its track list, no tabs). A list is fetched when its tab is first shown; a row opens the
// details of it. Made for one showing and destroyed when it closes.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property string title: ""
    property string artist: ""
    /// [{kind: topTracks | topAlbums | similar | trackList, label, artist, items (a track list's own)}]
    property var lists: []
    property int tab: 0
    readonly property bool tabs: lists.length > 1
    readonly property var sub: lists[tab] || ({})
    readonly property real maxH: parent ? parent.height * .88 : 600
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    width: Math.min(520, parent ? parent.width - 48 : 520)
    height: Math.min(implicitHeight, maxH)
    padding: 0
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    onOpened: Nav.popups++
    onClosed: { Nav.popups--; destroy() }

    FmLookup { id: lookup; kind: d.sub.kind === "trackList" ? "" : d.sub.kind || ""; artist: d.sub.artist || d.artist }
    readonly property bool own: sub.kind === "trackList"
    readonly property bool loading: !own && lookup.loading
    readonly property string error: own ? "" : lookup.error
    readonly property var items: own ? sub.items || [] : lookup.data || []

    /// Who made the track or album of a row (a track's own artist when Last.fm names one).
    function whoOf(it) { return it.artist || d.sub.artist || d.artist }
    function openRow(it) {
        const k = d.sub.kind
        if (k === "similar") Nav.fmDetails(it.name, "", "")
        else if (k === "topAlbums") Nav.fmDetails(whoOf(it), "", it.name)
        else Nav.fmDetails(whoOf(it), it.name, "")
    }

    contentItem: Column {
        Item {
            width: parent.width
            height: 60
            Text {
                x: 24
                width: parent.width - x - 56
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 6
                text: d.title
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
        Item {
            visible: d.tabs
            width: parent.width
            height: visible ? 52 : 0
            ConnectedButtonGroup {
                x: 24
                y: 4
                cs: d.cs
                h: 40
                segments: d.lists.map((l, i) => ({ value: String(i), label: l.label }))
                selected: String(d.tab)
                onChanged: (v) => { d.tab = Number(v); list.contentY = list.originY }
            }
        }
        // with tabs the popup keeps its size while the lists change, so the buttons do not jump
        Item {
            width: parent.width
            height: d.tabs ? Math.max(160, Math.min(520, d.maxH - 130))
                           : Math.min(list.contentHeight + 20, d.maxH - 60)
            LoadingShape {
                visible: d.loading
                anchors.horizontalCenter: parent.horizontalCenter
                y: 40
                cs: d.cs
                size: 36
            }
            Row {
                visible: !d.loading && d.error !== ""
                x: 24
                y: 16
                width: parent.width - 40
                Text {
                    width: parent.width - retry.width
                    anchors.verticalCenter: parent.verticalCenter
                    text: d.error
                    color: d.cs.error
                    font.pixelSize: Theme.body
                    wrapMode: Text.Wrap
                }
                PillButton { id: retry; cs: d.cs; kind: "text"; h: 40; text: "Try again"; onClicked: lookup.retry() }
            }
            Text {
                visible: !d.loading && d.error === "" && d.items.length === 0
                x: 32
                y: 32
                width: parent.width - 64
                horizontalAlignment: Text.AlignHCenter
                text: "Last.fm has nothing to show here."
                color: d.cs.fgSurfaceVariant
                font.pixelSize: Theme.body
            }
            ListView {
                id: list
                visible: !d.loading && d.error === ""
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                topMargin: 4
                bottomMargin: 16
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                WheelScroll { flick: list }
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8 }
                model: visible ? d.items : []
                delegate: FmListRow {
                    width: list.width
                    cs: d.cs
                    kind: d.sub.kind
                    who: d.whoOf(modelData)
                    onClicked: d.openRow(modelData)
                }
                footer: Item {
                    width: list.width
                    height: d.sub.kind === "trackList" ? foot.implicitHeight : 0
                    Text {
                        id: foot
                        visible: d.sub.kind === "trackList"
                        leftPadding: 12
                        topPadding: 10
                        readonly property int total: d.items.reduce((s, i) => s + (i.seconds || 0), 0)
                        text: Theme.count("track", d.items.length) + (total > 0 ? " · " + Theme.fmtLong(total) : "")
                        color: d.cs.fgSurfaceVariant
                        font.pixelSize: 12
                    }
                }
            }
        }
    }
}

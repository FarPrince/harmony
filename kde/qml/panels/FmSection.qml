import QtQuick
import QtQuick.Controls.Basic
import Harmony

// One part of the Last.fm details popup (a track, an artist or an album): a header that folds it, then what Last.fm
// knows: buttons to open it there, search the library for it and copy its name, its tags, the button to its lists,
// listeners and scrobbles (and the user's own), and its wiki text, cut to three lines until it is opened.
Column {
    id: sec
    property QtObject cs: Theme.lib
    property string kind: "artist" // track, artist, album
    property string name: ""
    property string artist: ""
    required property FmLookup lookup
    property bool open: true
    property bool textOpen: false
    signal searched(string q)
    signal listsRequested(string title, string artist, var lists)
    readonly property var d: lookup.data
    readonly property string title: d && d.name ? d.name : name
    readonly property string url: d && d.url ? d.url : fallbackUrl()
    topPadding: 10

    function enc(s) { return encodeURIComponent(s).replace(/%20/g, "+") }
    /// The Last.fm page of it, for when Last.fm did not send its address.
    function fallbackUrl() {
        const a = "https://www.last.fm/music/" + enc(artist)
        return kind === "artist" ? a : kind === "album" ? a + "/" + enc(title) : a + "/_/" + enc(title)
    }

    // ── the header ──
    Rectangle {
        width: parent.width
        height: 64
        radius: Theme.lg
        color: Theme.alpha(sec.cs.secondaryContainer, .55)
        StateLayer { tint: sec.cs.fgSecondaryContainer; hovered: head.containsMouse; pressed: head.pressed }
        MouseArea { id: head; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sec.open = !sec.open }
        Row {
            x: 8
            width: parent.width - 16
            height: parent.height
            spacing: 0
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: Icons.arrowRight
                color: sec.cs.primary
                rotation: sec.open ? 90 : 0
                Behavior on rotation { NumberAnimation { duration: 180 } }
            }
            Item { width: 4; height: 1 }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: sec.kind === "track" ? Icons.musicNote : sec.kind === "artist" ? Icons.mic : Icons.album
                size: 22
                color: sec.cs.primary
            }
            Item { width: 12; height: 1 }
            FmPicture {
                visible: sec.kind !== "track"
                anchors.verticalCenter: parent.verticalCenter
                cs: sec.cs
                kind: sec.kind
                name: sec.title
                track: sec.d && sec.d.track !== undefined && sec.d.track !== null ? sec.d.track : -1
                url: sec.d && sec.d.image ? sec.d.image : ""
            }
            Item { visible: sec.kind !== "track"; width: 12; height: 1 }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - (sec.lookup.loading ? 28 : 0)
                text: sec.title
                elide: Text.ElideRight
                color: sec.cs.primary
                font.pixelSize: Theme.titleMedium
                font.weight: Font.Bold
            }
            LoadingShape {
                visible: sec.lookup.loading
                anchors.verticalCenter: parent.verticalCenter
                cs: sec.cs
                size: 20
            }
        }
    }

    // ── the body, folding up with its content still in it ──
    Item {
        id: fold
        width: parent.width
        height: sec.open ? body.implicitHeight : 0
        opacity: sec.open ? 1 : 0
        visible: height > 0
        clip: true
        Behavior on height { NumberAnimation { duration: 240; easing.type: sec.open ? Easing.OutCubic : Easing.InCubic } }
        Behavior on opacity { NumberAnimation { duration: 240 } }
        Column {
            id: body
            width: parent.width
            // the error, with "Try again"
            Row {
                visible: sec.lookup.error !== ""
                x: 16
                width: parent.width - 24
                topPadding: 10
                Text {
                    width: parent.width - retry.width
                    anchors.verticalCenter: parent.verticalCenter
                    text: sec.lookup.error
                    color: sec.cs.error
                    font.pixelSize: Theme.body
                    wrapMode: Text.Wrap
                }
                PillButton { id: retry; cs: sec.cs; kind: "text"; h: 40; text: "Try again"; onClicked: sec.lookup.retry() }
            }
            Column {
                visible: sec.d !== null
                x: 8
                width: parent.width - 16
                topPadding: 8
                Item {
                    width: parent.width
                    height: 48
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        IconButton { cs: sec.cs; icon: Icons.openInNew; tip: "Open on Last.fm"; onClicked: Qt.openUrlExternally(sec.url) }
                        IconButton {
                            cs: sec.cs; icon: Icons.search; tip: "Search in your library"
                            onClicked: sec.searched(sec.kind === "track" ? sec.title + " " + sec.artist : sec.title)
                        }
                        IconButton {
                            cs: sec.cs; icon: Icons.copyOutlined; tip: "Copy name"
                            onClicked: { clip.text = sec.title; clip.selectAll(); clip.copy(); Backend.toast("Copied") }
                        }
                    }
                    Text {
                        visible: sec.d !== null && !!sec.d.duration
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: sec.d && sec.d.duration ? Theme.fmtTime(sec.d.duration) : ""
                        color: sec.cs.fgSurfaceVariant
                        font.pixelSize: Theme.body
                    }
                    TextEdit { id: clip; visible: false }
                }
                // the tags, each opening its Last.fm page
                Flow {
                    visible: sec.d !== null && sec.d.tags.length > 0
                    width: parent.width
                    spacing: 8
                    topPadding: 4
                    bottomPadding: 8
                    Repeater {
                        model: sec.d ? sec.d.tags : []
                        delegate: Rectangle {
                            required property string modelData
                            width: tag.implicitWidth + 32
                            height: 32
                            radius: Theme.sm
                            color: "transparent"
                            border.width: 1
                            border.color: sec.cs.outlineVariant
                            StateLayer { tint: sec.cs.fgSurfaceVariant; hovered: tagMa.containsMouse; pressed: tagMa.pressed }
                            Text { id: tag; anchors.centerIn: parent; text: modelData; color: sec.cs.fgSurfaceVariant; font.pixelSize: Theme.labelLarge; font.weight: Font.Medium }
                            MouseArea {
                                id: tagMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Qt.openUrlExternally("https://www.last.fm/tag/" + sec.enc(modelData))
                            }
                        }
                    }
                }
                // an artist's lists (one popup, a tab each), or an album's track list
                Item {
                    visible: sec.d !== null && (sec.kind === "artist" || (sec.kind === "album" && sec.d.tracks.length > 0))
                    width: parent.width
                    height: lists.height + 12
                    PillButton {
                        id: lists
                        y: 4
                        cs: sec.cs
                        kind: "outlined"
                        h: 40
                        icon: sec.kind === "artist" ? Icons.libraryMusicOutlined : Icons.formatListNumbered
                        text: sec.kind === "artist" ? "Top tracks, albums & similar" : "Track list"
                        onClicked: {
                            if (sec.kind === "artist")
                                sec.listsRequested(sec.title, sec.artist, [
                                    { kind: "topTracks", label: "Top tracks", artist: sec.title },
                                    { kind: "topAlbums", label: "Top albums", artist: sec.title },
                                    { kind: "similar", label: "Similar artists", artist: sec.title }])
                            else
                                sec.listsRequested(sec.title, sec.artist, [
                                    { kind: "trackList", label: "Track list", artist: sec.d.artist || sec.artist, items: sec.d.tracks }])
                        }
                    }
                }
                // listeners and scrobbles, and the user's own in a ring
                Row {
                    id: figures
                    width: parent.width
                    topPadding: 6
                    bottomPadding: 6
                    readonly property bool mine: sec.d !== null && sec.d.userPlaycount !== null && sec.d.userPlaycount !== undefined && user !== ""
                    readonly property string user: { try { return JSON.parse(Backend.lastfm).user || "" } catch (e) { return "" } }
                    readonly property real figW: (width - (mine ? 92 : 0)) / 2
                    Rectangle {
                        visible: figures.mine
                        width: 84
                        height: 84
                        radius: 42
                        color: "transparent"
                        border.width: 1
                        border.color: sec.cs.outline
                        Column {
                            anchors.centerIn: parent
                            spacing: 4
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: figures.mine ? Theme.fmtInt(sec.d.userPlaycount) : ""
                                color: sec.cs.fgSurface
                                font.pixelSize: Theme.titleMedium
                                font.weight: Font.DemiBold
                            }
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 24
                                height: 24
                                radius: 12
                                color: sec.cs.primaryContainer
                                Text {
                                    anchors.centerIn: parent
                                    text: figures.user.length ? String.fromCodePoint(figures.user.codePointAt(0)).toUpperCase() : ""
                                    color: sec.cs.fgPrimaryContainer
                                    font.pixelSize: 12
                                    font.weight: Font.Bold
                                }
                            }
                        }
                        MouseArea { id: mineMa; anchors.fill: parent; hoverEnabled: true }
                        ToolTip.visible: mineMa.containsMouse
                        ToolTip.delay: 600
                        ToolTip.text: "Your scrobbles"
                    }
                    Item { visible: figures.mine; width: 8; height: 1 }
                    Repeater {
                        model: [["Listeners", "listeners"], ["Scrobbles", "playcount"]]
                        delegate: Column {
                            required property var modelData
                            width: figures.figW
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                readonly property var n: sec.d ? sec.d[modelData[1]] : null
                                text: n === null || n === undefined ? "–" : Theme.fmtInt(n)
                                color: sec.cs.fgSurface
                                font.pixelSize: Theme.titleMedium
                                font.weight: Font.DemiBold
                            }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData[0]; color: sec.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
                        }
                    }
                }
                // the wiki text: three lines, or all of it
                Item {
                    visible: sec.d !== null && sec.d.text !== ""
                    width: parent.width
                    height: card.height + 6
                    Rectangle {
                        id: card
                        y: 6
                        width: parent.width
                        height: textCol.implicitHeight + 28
                        radius: Theme.lg
                        color: sec.cs.surfaceContainerHigh
                        clip: true
                        readonly property string s: sec.d ? sec.d.text : ""
                        readonly property bool isLong: s.length > 160 || s.indexOf("\n") >= 0
                        Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        StateLayer { visible: card.isLong; tint: sec.cs.fgSurface; hovered: cardMa.containsMouse; pressed: cardMa.pressed }
                        MouseArea {
                            id: cardMa
                            anchors.fill: parent
                            enabled: card.isLong
                            hoverEnabled: true
                            cursorShape: card.isLong ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: sec.textOpen = !sec.textOpen
                        }
                        Column {
                            id: textCol
                            x: 14
                            y: 14
                            width: parent.width - 28
                            Text {
                                width: parent.width
                                text: card.s
                                wrapMode: Text.Wrap
                                maximumLineCount: sec.textOpen ? 100000 : 3
                                elide: Text.ElideRight
                                color: sec.cs.fgSurface
                                font.pixelSize: Theme.body
                                lineHeight: 1.15
                            }
                            Icon {
                                visible: card.isLong
                                anchors.horizontalCenter: parent.horizontalCenter
                                icon: sec.textOpen ? Icons.expandLess : Icons.expandMore
                                color: sec.cs.primary
                                MouseArea { id: moreMa; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                                ToolTip.visible: moreMa.containsMouse
                                ToolTip.delay: 600
                                ToolTip.text: sec.textOpen ? "Show less" : "Show more"
                            }
                        }
                    }
                }
            }
            Item { width: 1; height: 4 }
        }
    }
}

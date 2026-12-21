import QtQuick
import QtQuick.Effects
import Harmony

// Now playing. From 840 px (Material 3's expanded width) two panes: the cover and its details on the left, lyrics or
// the queue on the right. Below that one pane at a time — Cover | Lyrics | Queue, picked beside the exit button —
// each with the whole area. A change of layout or of pane fades through (out, then the new one in and up); within a
// layout everything follows the window's size, and the cover and the split spring when the window crosses 1200 px.
// The background and the dark scheme come from the window, so the play bar below shares them.
Item {
    id: np
    property QtObject cs: Theme.np

    LayoutMotion { id: panes; source: Theme.twoPane }
    LayoutMotion { id: roomy; source: Theme.largeUp }
    readonly property bool large: roomy.value === undefined ? Theme.largeUp : roomy.value === true
    /// "two", or the one pane shown below 840 px
    readonly property string key: (panes.value === undefined ? Theme.twoPane : panes.value === true) ? "two" : Nav.npView
    FadeThrough { id: ft; target: stage; key: np.key }
    Component.onCompleted: ft.shown = np.key
    /// what is on screen: follows [key] once the old layout has faded out
    readonly property string view: ft.shown === "" ? key : ft.shown
    readonly property bool two: view === "two"
    readonly property string paneTab: two ? Nav.npTab : view

    // the layout's measures
    readonly property real side: two ? (large ? 40 : 24) : Theme.margin
    readonly property real gap: large ? 40 : 24
    readonly property real topY: two ? 56 : 72
    /// Seamless's two panes: the cover in the window's top left corner, as big as the details under it leave room
    readonly property bool corner: Theme.seamless && two

    Item {
        id: stage
        width: np.width
        height: np.height
        transform: Translate { y: ft.lift }

        // ── cover, title, clickable details, the audio format ──
        Item {
            id: left
            visible: np.two || np.view === "cover"
            x: np.corner ? 0 : np.side
            y: np.corner ? 0 : np.topY
            width: np.two ? (np.width - 2 * np.side - np.gap) * (np.large ? .5 : 5 / 11) : np.width - 2 * np.side
            height: np.height - y - (np.corner ? 12 : np.two ? 24 : 16)
            Behavior on width { enabled: roomy.active; Spring {} }
            /// the cover takes what the details leave; too small to be worth showing, it steps aside for them
            readonly property real room: height - reserve
            /// what the details under the cover take; kept from their last layout (not bound to it) because their
            /// width follows the cover's, and the cover's size follows their height
            property real reserve: 160
            /// the width the details center in: the cover's own in the corner layout, so they sit under it
            readonly property real textW: np.corner && art > 0 ? art : width
            readonly property real fit: np.corner ? Math.min(width, room) : Math.min(np.large ? 560 : 440, width, room)
            readonly property real art: fit < 96 ? 0 : fit
            Column {
                id: leftCol
                anchors.centerIn: np.corner ? null : parent
                anchors.top: np.corner ? parent.top : undefined
                anchors.left: np.corner ? parent.left : undefined
                width: left.width
                spacing: 0
                // a new track's details fade in and rise 5% of their height, as Flutter's AnimatedSwitcher
                transform: Translate { id: rise }
                Connections {
                    target: Backend
                    function onCurPathChanged() { if (Backend.windowActive) arrive.restart() }
                }
                ParallelAnimation {
                    id: arrive
                    NumberAnimation { target: leftCol; property: "opacity"; from: 0; to: 1; duration: Theme.spatial; easing.type: Easing.OutQuad }
                    NumberAnimation { target: rise; property: "y"; from: leftCol.height * .05; to: 0; duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot }
                }
                Item {
                    width: parent.width
                    height: left.art
                    visible: left.art > 0
                    opacity: Nav.flying ? 0 : 1
                    RectangularShadow { // Flutter's: black at 40%, blur 30, 12 px down
                        visible: !Theme.seamless
                        anchors.centerIn: parent
                        width: left.art
                        height: left.art
                        radius: Theme.xl
                        offset.y: 12
                        blur: 30
                        color: Qt.rgba(0, 0, 0, .4)
                    }
                    // Seamless: the cover has no edge of its own; it fades out into the backdrop
                    FadedItem {
                        x: np.corner ? 0 : (parent.width - width) / 2
                        y: (parent.height - height) / 2
                        width: left.art
                        height: left.art
                        corner: np.corner
                        CoverArt {
                            cs: np.cs
                            track: Backend.curIndex
                            size: left.art
                            radius: Theme.seamless ? 0 : Theme.xl
                            Component.onCompleted: Nav.probe("npCover", this)
                            Component.onDestruction: Nav.unprobe("npCover", this)
                        }
                    }
                }
                Item { width: 1; height: 20; visible: left.art > 0 }
                Column {
                    id: details
                    width: left.textW
                    onHeightChanged: if (Math.abs(left.reserve - (height + 20)) > .5) left.reserve = height + 20
                    spacing: 0
                    Bubble {
                        cs: np.cs
                        padH: 22
                        padV: 8
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, left.textW)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("npTitle", this)
                        Component.onDestruction: Nav.unprobe("npTitle", this)
                        Text {
                            width: Math.max(0, Math.min(implicitWidth, left.textW - 44))
                            text: Backend.curTitle
                            color: np.cs.fgSurface
                            font.pixelSize: Theme.compact ? Theme.headlineSmall - 2 : Theme.titleLarge
                            font.weight: Font.ExtraBold
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }
                    }
                    Item { width: 1; height: 8 }
                    Bubble {
                        cs: np.cs
                        padH: 18
                        padV: 8
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, left.textW)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("npMeta", this)
                        Component.onDestruction: Nav.unprobe("npMeta", this)
                        // the artists and the album share the pill's width: the album keeps up to 45% of it
                        Row {
                            id: metaRow
                            readonly property real room: Math.max(0, left.textW - 36)
                            readonly property real albumKeep: Math.min(album.implicitWidth, room * .45)
                            ArtistLinks {
                                id: artists
                                artists: Backend.curArtists
                                color: np.cs.fgSurfaceVariant
                                pixelSize: Theme.body
                                maxWidth: Math.max(0, metaRow.room - dot.implicitWidth - metaRow.albumKeep)
                            }
                            Text { id: dot; text: " • "; color: np.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
                            LinkText {
                                id: album
                                width: Math.max(0, Math.min(implicitWidth, metaRow.room - artists.width - dot.implicitWidth))
                                text: Backend.curAlbum
                                color: np.cs.fgSurfaceVariant
                                font.pixelSize: Theme.body
                                onActivated: Nav.go("album", Backend.curAlbumKey)
                            }
                        }
                    }
                    Item { width: 1; height: 6 }
                    Bubble {
                        cs: np.cs
                        padH: 18
                        padV: 8
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, left.textW)
                        Row {
                            Text { id: year; visible: Backend.curYear > 0; text: Backend.curYear + " • "; color: np.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
                            LinkText {
                                width: Math.max(0, Math.min(implicitWidth, left.textW - 36 - (year.visible ? year.implicitWidth : 0)))
                                text: Backend.curGenre
                                color: np.cs.fgSurfaceVariant
                                font.pixelSize: Theme.body
                                onActivated: Nav.go("genre", Backend.curGenre)
                            }
                        }
                    }
                    Item { width: 1; height: 8; visible: format.visible }
                    Bubble {
                        id: format
                        visible: Theme.get("np.audioFormat", true) && Backend.formatLine !== ""
                        cs: np.cs
                        alphaFill: .07
                        padH: 14
                        padV: 4
                        clickable: true
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, left.textW)
                        onClicked: Nav.dialog("audioInfo", format)
                        Text {
                            width: Math.max(0, Math.min(implicitWidth, left.textW - 28))
                            elide: Text.ElideRight
                            text: Backend.formatLine.toUpperCase()
                            color: np.cs.fgSurfaceVariant
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            font.letterSpacing: .6
                        }
                    }
                }
            }
        }

        // ── Lyrics | Queue: beside the cover, or the whole area ──
        Item {
            id: right
            visible: np.two || np.view === "lyrics" || np.view === "queue"
            // beside the cover; in the corner layout the cover can be narrower than its column, and the pane takes that room
            x: np.two ? left.x + (np.corner && left.art > 0 ? left.art : left.width) + np.gap : np.side
            // the pane starts level with the cover's top; the Lyrics | Queue buttons sit under it, with the count and Clear queue either side of them
            y: np.two ? (left.art > 0 ? left.y + leftCol.y : np.topY) : np.topY - 4
            width: np.width - x - np.side
            height: np.height - y - (np.two ? 24 : 8)
            readonly property bool footer: np.two && np.paneTab === "queue" && Backend.queueLen > 0
            // the room on each side of the Lyrics | Queue buttons, which the count and Clear queue share the row with
            readonly property real side: (width - tabs.width) / 2
            Item {
                id: queueFooter
                visible: right.footer
                x: 0
                y: parent.height - tabs.height
                width: parent.width
                height: tabs.height
                Text {
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    visible: right.side >= 96
                    text: Theme.count("track", Backend.queueLen)
                    color: np.cs.fgSurfaceVariant
                    font.pixelSize: Theme.bodySmall
                }
                PillButton {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    h: 40
                    cs: np.cs
                    kind: "text"
                    text: "Clear queue"
                    visible: right.side >= 140
                    onClicked: Backend.clearQueue()
                }
            }
            ConnectedButtonGroup {
                id: tabs
                visible: np.two
                cs: np.cs
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height - height
                maxWidth: right.width
                segments: [{ value: "lyrics", label: "Lyrics", icon: Icons.lyrics },
                           { value: "queue", label: Theme.seamless ? "Queue" : "Queue · " + Backend.queueLen, icon: Icons.queueMusic }]
                selected: Nav.npTab
                onChanged: (v) => { Nav.npTab = v; Nav.npView = v }
            }
            Item {
                id: paneBox
                width: parent.width
                height: parent.height - (np.two ? tabs.height + 8 : 0)
                LyricsPane {
                    anchors.fill: parent
                    cs: np.cs
                    showHeader: !np.two
                    visible: opacity > 0
                    opacity: np.paneTab === "lyrics" ? 1 : 0
                    Behavior on opacity { enabled: np.two; NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
                }
                Loader {
                    anchors.fill: parent
                    active: np.paneTab === "queue" || opacity > 0
                    visible: opacity > 0
                    opacity: np.paneTab === "queue" ? 1 : 0
                    Behavior on opacity { enabled: np.two; NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
                    sourceComponent: QueuePane { cs: np.cs; showHeader: !np.two }
                }
            }
        }
    }

    IconButton {
        id: exitBtn
        x: 12
        y: 12
        cs: np.cs
        tonal: true
        w: 48
        h: 48
        icon: Icons.keyboardArrowDown
        iconSize: 32
        tip: "Exit now playing"
        onClicked: Nav.npOpen = false
    }

    // one pane: which one, beside the exit button (centered in the window when there is room)
    ConnectedButtonGroup {
        id: views
        readonly property real room: np.width - exitBtn.x - exitBtn.width - 12 - 12
        cs: np.cs
        h: 44
        icons: !Theme.compact
        pad: Theme.compact ? 28 : 36
        maxWidth: room
        x: Math.max(exitBtn.x + exitBtn.width + 12, Math.min((np.width - width) / 2, np.width - 12 - width))
        y: exitBtn.y + (exitBtn.height - height) / 2
        opacity: np.key === "two" ? 0 : 1
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Theme.effects } }
        segments: [{ value: "cover", label: "Cover", icon: Icons.album },
                   { value: "lyrics", label: "Lyrics", icon: Icons.lyrics },
                   { value: "queue", label: Theme.seamless ? "Queue" : "Queue · " + Backend.queueLen, icon: Icons.queueMusic }]
        selected: Nav.npView
        onChanged: (v) => { Nav.npView = v; if (v !== "cover") Nav.npTab = v }
    }
}

import QtQuick
import Harmony

// Now playing: the cover and its details on the left, lyrics or the queue on the right. The background and the dark
// scheme come from the window, so the play bar below shares them.
Item {
    id: np
    property QtObject cs: Theme.np
    readonly property bool narrow: width < 900

    // ── left: cover, title, clickable details, the audio format ──
    Item {
        id: left
        x: 40
        y: 56
        width: np.narrow ? np.width - 80 : (np.width - 80 - 40) * 5 / 11
        height: np.narrow ? (np.height - 80) * 2 / 5 : np.height - 80
        readonly property real art: Math.max(0, Math.min(Math.max(96, Math.min(400, height - 130)), width))
        Column {
            id: leftCol
            anchors.centerIn: parent
            width: left.width
            spacing: 0
            opacity: 1
            Item {
                width: parent.width
                height: left.art
                opacity: Nav.flying ? 0 : 1
                Rectangle { // the shadow: a soft darker rounded square under the cover
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: 12
                    width: left.art + 20
                    height: left.art + 20
                    radius: Theme.xl + 10
                    color: Qt.rgba(0, 0, 0, .18)
                    Rectangle { anchors.fill: parent; anchors.margins: 8; radius: Theme.xl + 4; color: Qt.rgba(0, 0, 0, .2) }
                }
                CoverArt {
                    anchors.centerIn: parent
                    cs: np.cs
                    track: Backend.curIndex
                    size: left.art
                    radius: Theme.xl
                    Component.onCompleted: Nav.probe("npCover", this)
                    Component.onDestruction: Nav.unprobe("npCover", this)
                }
            }
            Item { width: 1; height: 16 }
            Bubble {
                cs: np.cs
                padH: 22
                padV: 8
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, left.width)
                opacity: Nav.flying ? 0 : 1
                Component.onCompleted: Nav.probe("npTitle", this)
                Component.onDestruction: Nav.unprobe("npTitle", this)
                Text {
                    width: Math.min(implicitWidth, left.width - 44)
                    text: Backend.curTitle
                    color: np.cs.fgSurface
                    font.pixelSize: Theme.titleLarge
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
                opacity: Nav.flying ? 0 : 1
                Component.onCompleted: Nav.probe("npMeta", this)
                Component.onDestruction: Nav.unprobe("npMeta", this)
                Row {
                    ArtistLinks { artists: Backend.curArtists; color: np.cs.fgSurfaceVariant; pixelSize: Theme.body }
                    Text { text: " • "; color: np.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
                    LinkText {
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
                Row {
                    Text { visible: Backend.curYear > 0; text: Backend.curYear + " • "; color: np.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
                    LinkText {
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
                onClicked: Nav.dialog("audioInfo", format)
                Text {
                    text: Backend.formatLine.toUpperCase()
                    color: np.cs.fgSurfaceVariant
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                    font.letterSpacing: .6
                }
            }
        }
    }

    // ── right: Lyrics | Queue ──
    Item {
        id: right
        x: np.narrow ? 40 : left.x + left.width + 40
        y: np.narrow ? left.y + left.height + 12 : 56
        width: np.narrow ? np.width - 80 : np.width - x - 40
        height: np.narrow ? np.height - y - 24 : np.height - 80
        ConnectedButtonGroup {
            id: tabs
            cs: np.cs
            anchors.horizontalCenter: parent.horizontalCenter
            segments: [{ value: "lyrics", label: "Lyrics", icon: Icons.lyrics },
                       { value: "queue", label: "Queue · " + Backend.queueLen, icon: Icons.queueMusic }]
            selected: Nav.npTab
            onChanged: (v) => Nav.npTab = v
        }
        Item {
            id: paneBox
            y: tabs.height + 8
            width: parent.width
            height: parent.height - y
            LyricsPane {
                anchors.fill: parent
                cs: np.cs
                visible: opacity > 0
                opacity: Nav.npTab === "lyrics" ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
            }
            Loader {
                anchors.fill: parent
                active: Nav.npTab === "queue" || opacity > 0
                visible: opacity > 0
                opacity: Nav.npTab === "queue" ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 350; easing.type: Easing.OutCubic } }
                sourceComponent: QueuePane { cs: np.cs }
            }
        }
    }

    IconButton {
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
}

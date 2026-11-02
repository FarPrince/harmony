import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The floating, rounded player dock. [blend] 0 = the dock, 1 = merged into the Now playing page (it drops the
// cover and title there, which Now playing shows above). Its form follows the window's size class:
//   full     (expanded and up): one row — the track, the transport and seek row centered, the tools;
//   stacked  (medium, or any narrow window while Now playing is open): the track and the tools above the transport;
//   mini     (compact library): the Material 3 mini player — the track, play/pause and next, a thin progress line.
// The tools never scale down: first the volume slider shortens, then the three panel buttons fold into a ⋮ menu.
Item {
    id: bar
    property QtObject cs: Theme.bar
    property real blend: Nav.npProgress
    readonly property string liveMode: Theme.twoPane ? "full" : Theme.compact && !Nav.npOpen ? "mini" : "stacked"
    LayoutMotion { id: lm; source: bar.liveMode + (Nav.npOpen ? "/np" : "") }
    readonly property string mode: String(lm.value || "full").split("/")[0]
    readonly property bool integrated: String(lm.value || "").endsWith("/np")
    readonly property bool mini: mode === "mini"
    readonly property bool stacked: mode === "stacked"
    // the panels open over the dock itself: right-aligned with it, just above its top
    signal openAudioInfo(var item)
    signal openAudioPanel(var item)
    signal openLyricsPanel(var item)
    height: (mini ? 72 : stacked ? (integrated ? 148 : 160) : 108) + 12
    Behavior on height { NumberAnimation { duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot } }

    component Spring: NumberAnimation { duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot }
    // a tool that folds into the ⋮ menu: its width and opacity go to nothing
    component Folding: Item {
        id: fo
        property bool shown: true
        default property alias content: holder.data
        width: shown ? 40 : 0
        height: 40
        opacity: shown ? 1 : 0
        visible: width > 0.5
        Behavior on width { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot } }
        Behavior on opacity { NumberAnimation { duration: Theme.fastEffects } }
        Item { id: holder; width: 40; height: 40; x: (fo.width - 40) / 2 }
    }

    Rectangle {
        id: dock
        x: 12
        width: parent.width - 24
        height: parent.height - 12
        radius: bar.mini ? Theme.xlPlus : Theme.xl
        color: Theme.alpha(bar.cs.surfaceContainerHigh, 1 - bar.blend)
        // stacked: a top row (the title, or nothing while Now playing shows it, then the tools at its end) above the
        // controls, the two centered together
        readonly property real topH: bar.integrated ? 48 : 64
        readonly property real topY: (height - topH - controls.height) / 2
        /// the room the tools have: beside the centered controls in a row, or what the track leaves them on top
        readonly property real toolsRoom: bar.stacked ? (bar.integrated ? width - 32 : width - 32 - 180)
                                                       : (width - controls.width) / 2 - 24

        // cover, title, artists • album: opens Now playing
        Item {
            id: info
            visible: opacity > 0
            opacity: (bar.stacked && bar.integrated) ? 0 : 1 - bar.blend
            x: bar.mini ? 12 : 16
            y: bar.stacked ? dock.topY : 0
            width: bar.mini ? miniCtl.x - 12 - 8
                 : bar.stacked ? dock.width - 32 - tools.width - 12
                 : Math.min(360, (dock.width - controls.width) / 2 - 24)
            height: bar.stacked ? dock.topH : dock.height
            readonly property real cover: bar.mini ? 48 : 64
            Behavior on x { enabled: lm.active; Spring {} }
            Behavior on y { enabled: lm.active; Spring {} }
            Behavior on width { enabled: lm.active; Spring {} }
            Behavior on height { enabled: lm.active; Spring {} }
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
                CoverArt {
                    cs: bar.cs; track: Backend.curIndex; size: info.cover; radius: bar.mini ? Theme.md : Theme.lg
                    opacity: Nav.flying ? 0 : 1
                    Component.onCompleted: Nav.probe("barCover", this)
                    Component.onDestruction: Nav.unprobe("barCover", this)
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: bar.mini ? 2 : 4
                    width: Math.max(0, info.width - info.cover - 12)
                    Bubble {
                        cs: bar.cs
                        padH: bar.mini ? 10 : 12
                        padV: bar.mini ? 2 : 4
                        width: Math.min(implicitWidth, parent.width)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("barTitle", this)
                        Component.onDestruction: Nav.unprobe("barTitle", this)
                        Text {
                            width: Math.max(0, Math.min(implicitWidth, info.width - info.cover - 12 - 24))
                            text: Backend.hasTrack ? Backend.curTitle : "Nothing playing"
                            elide: Text.ElideRight
                            color: bar.cs.fgSurface
                            font.pixelSize: Theme.body
                            font.weight: Font.Bold
                        }
                    }
                    Bubble {
                        visible: Backend.hasTrack
                        cs: bar.cs
                        padH: bar.mini ? 10 : 12
                        padV: 2
                        width: Math.min(implicitWidth, parent.width)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("barSub", this)
                        Component.onDestruction: Nav.unprobe("barSub", this)
                        Text {
                            width: Math.max(0, Math.min(implicitWidth, info.width - info.cover - 12 - 24))
                            text: Backend.curArtists.join(", ") + " • " + Backend.curAlbum
                            elide: Text.ElideRight
                            color: bar.cs.fgSurfaceVariant
                            font.pixelSize: 12
                        }
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                enabled: !bar.integrated
                cursorShape: Qt.PointingHandCursor
                onClicked: Nav.openNowPlaying()
            }
        }

        // transport and seek row, exactly centered in the window
        Column {
            id: controls
            width: bar.stacked || bar.mini ? Math.min(560, dock.width - 32) : Math.max(320, Math.min(560, dock.width * .44))
            x: (dock.width - width) / 2
            y: bar.stacked ? dock.topY + dock.topH : bar.mini ? dock.height : (dock.height - height) / 2 + 4
            opacity: bar.mini ? 0 : 1
            visible: opacity > 0
            spacing: 0
            Behavior on x { enabled: lm.active; Spring {} }
            Behavior on y { enabled: lm.active; Spring {} }
            Behavior on width { enabled: lm.active; Spring {} }
            Behavior on opacity { NumberAnimation { duration: Theme.effects } }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 4
                IconButton {
                    cs: bar.cs; icon: Icons.shuffle; toggled: Backend.shuffle; tip: "Shuffle"
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Backend.setShuffleOn(!Backend.shuffle)
                }
                IconButton {
                    cs: bar.cs; icon: Icons.skipPrevious; iconSize: 28; tonal: true; w: 52; h: 48; tip: "Previous"
                    enabled_: Backend.hasTrack
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Backend.prev()
                }
                Item { width: 2; height: 1 }
                PlayPauseButton {
                    cs: bar.cs
                    playing: Backend.playing
                    enabled_: Backend.hasTrack
                    size: 56
                    onClicked: Backend.toggle()
                }
                Item { width: 2; height: 1 }
                IconButton {
                    cs: bar.cs; icon: Icons.skipNext; iconSize: 28; tonal: true; w: 52; h: 48; tip: "Next"
                    enabled_: Backend.hasTrack
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Backend.next()
                }
                IconButton {
                    cs: bar.cs; icon: Backend.repeat === 2 ? Icons.repeatOne : Icons.repeat; toggled: Backend.repeat !== 0; tip: "Repeat"
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Backend.cycleRepeat()
                }
            }
            SeekRow { cs: bar.cs; width: parent.width }
        }

        // the mini player's own controls: play/pause and next
        Row {
            id: miniCtl
            x: dock.width - width - 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            opacity: bar.mini ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Theme.effects } }
            PlayPauseButton {
                cs: bar.cs
                playing: Backend.playing
                enabled_: Backend.hasTrack
                size: 48
                onClicked: Backend.toggle()
            }
            IconButton {
                cs: bar.cs; icon: Icons.skipNext; iconSize: 26; w: 44; h: 44; tip: "Next"
                enabled_: Backend.hasTrack
                anchors.verticalCenter: parent.verticalCenter
                onClicked: Backend.next()
            }
        }
        // ... and its progress, a thin line along the bottom
        Rectangle {
            x: 24
            y: dock.height - 6
            width: dock.width - 48
            height: 3
            radius: 1.5
            opacity: bar.mini ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Theme.effects } }
            color: Theme.alpha(bar.cs.fgSurface, .12)
            Rectangle {
                height: parent.height
                radius: parent.radius
                width: parent.width * (Backend.duration > 0 ? Math.max(0, Math.min(1, Backend.position / Backend.duration)) : 0)
                color: bar.cs.primary
            }
        }

        // the panels and the volume
        Rectangle {
            id: tools
            readonly property real fullW: 4 * 40 + 124 + 6 + 12
            readonly property real shortW: 4 * 40 + 72 + 6 + 12
            /// 0: as they are; 1: a shorter volume slider; 2: the panel buttons folded into ⋮ as well
            readonly property int fold: dock.toolsRoom >= fullW ? 0 : dock.toolsRoom >= shortW ? 1 : 2
            x: dock.width - 16 - width
            y: bar.stacked ? dock.topY + (dock.topH - height) / 2 : (dock.height - height) / 2
            radius: height / 2
            color: Theme.alpha(bar.cs.fgSurface, 0.07)
            width: toolsRow.implicitWidth + 12
            height: 44
            opacity: bar.mini ? 0 : 1
            visible: opacity > 0
            Behavior on y { enabled: lm.active; Spring {} }
            Behavior on opacity { NumberAnimation { duration: Theme.effects } }
            clip: true
            Row {
                id: toolsRow
                x: 6
                y: 2
                Folding { shown: tools.fold < 2; IconButton { cs: bar.cs; icon: Icons.graphicEq; tip: "Audio info"; onClicked: bar.openAudioInfo(dock) } }
                Folding { shown: tools.fold < 2; IconButton { cs: bar.cs; icon: Icons.tune; tip: "Control panel"; onClicked: bar.openAudioPanel(dock) } }
                Folding { shown: tools.fold < 2; IconButton { cs: bar.cs; icon: Icons.textFields; tip: "Lyrics settings"; onClicked: bar.openLyricsPanel(dock) } }
                Folding {
                    id: moreBtn
                    shown: tools.fold === 2
                    IconButton { cs: bar.cs; icon: Icons.moreVert; tip: "More"; onClicked: toolsMenu.openUnder(moreBtn) }
                }
                IconButton {
                    cs: bar.cs
                    icon: Backend.muted || Backend.volume === 0 ? Icons.volumeOff : Icons.volumeUp
                    tip: Backend.muted ? "Unmute" : "Mute"
                    onClicked: Backend.toggleMute()
                }
                MSlider {
                    cs: bar.cs
                    width: tools.fold === 0 ? 124 : 72
                    Behavior on width { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot } }
                    anchors.verticalCenter: parent.verticalCenter
                    value: Backend.muted ? 0 : Backend.volume
                    onMoved: (v) => Backend.setVolumeTo(v)
                }
                Item { width: 6; height: 1 }
            }
        }
    }

    HMenu {
        id: toolsMenu
        cs: bar.cs
        entries: [
            { label: "Audio info", icon: Icons.graphicEq, action: "info" },
            { label: "Control panel", icon: Icons.tune, action: "panel" },
            { label: "Lyrics settings", icon: Icons.textFields, action: "lyrics" },
        ]
        onPicked: (a) => {
            if (a === "info") bar.openAudioInfo(dock)
            else if (a === "panel") bar.openAudioPanel(dock)
            else bar.openLyricsPanel(dock)
        }
    }
}

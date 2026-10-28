import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The floating, rounded player dock. [blend] 0 = the dock, 1 = merged into the Now playing page (it drops the
// cover and title there, which Now playing shows above).
Item {
    id: bar
    property QtObject cs: Theme.bar
    property real blend: Nav.npProgress
    readonly property bool integrated: Nav.npOpen
    readonly property bool narrow: width < 900
    // the panels open over the dock itself: right-aligned with it, just above its top
    signal openAudioInfo(var item)
    signal openAudioPanel(var item)
    signal openLyricsPanel(var item)
    height: (narrow ? (integrated ? 148 : 160) : 108) + 12

    Rectangle {
        id: dock
        x: 12
        width: parent.width - 24
        height: parent.height - 12
        radius: Theme.xl
        color: Theme.alpha(bar.cs.surfaceContainerHigh, 1 - bar.blend)
        // narrow: a top row (the title, or nothing while Now playing shows it, then the panels and volume at its end)
        // above the controls, the two centered together
        readonly property real topH: bar.integrated ? 48 : 64
        readonly property real topY: (height - topH - controls.height) / 2
        readonly property real toolsSlot: Math.min(310, (width - 32) * .5)

        // cover, title, artists • album: opens Now playing
        Item {
            id: info
            visible: !(bar.narrow && bar.integrated)
            opacity: 1 - bar.blend
            x: 16
            y: bar.narrow ? dock.topY : 0
            width: bar.narrow ? dock.width - 32 - dock.toolsSlot : Math.min(360, (dock.width - controls.width) / 2 - 24)
            height: bar.narrow ? dock.topH : dock.height
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
                CoverArt {
                    cs: bar.cs; track: Backend.curIndex; size: 64; radius: Theme.lg
                    opacity: Nav.flying ? 0 : 1
                    Component.onCompleted: Nav.probe("barCover", this)
                    Component.onDestruction: Nav.unprobe("barCover", this)
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    width: info.width - 64 - 12
                    Bubble {
                        cs: bar.cs
                        padH: 12
                        padV: 4
                        width: Math.min(implicitWidth, parent.width)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("barTitle", this)
                        Component.onDestruction: Nav.unprobe("barTitle", this)
                        Text {
                            width: Math.min(implicitWidth, info.width - 64 - 12 - 24)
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
                        padH: 12
                        padV: 2
                        width: Math.min(implicitWidth, parent.width)
                        opacity: Nav.flying ? 0 : 1
                        Component.onCompleted: Nav.probe("barSub", this)
                        Component.onDestruction: Nav.unprobe("barSub", this)
                        Text {
                            width: Math.min(implicitWidth, info.width - 64 - 12 - 24)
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
            width: Math.max(320, Math.min(560, dock.width * .44))
            x: (dock.width - width) / 2
            y: bar.narrow ? dock.topY + dock.topH : (dock.height - height) / 2 + 4
            spacing: 0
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

        // the panels and the volume
        Rectangle {
            id: tools
            anchors.right: parent.right
            anchors.rightMargin: 16
            y: bar.narrow ? dock.topY + (dock.topH - height) / 2 : (dock.height - height) / 2
            radius: height / 2
            color: Theme.alpha(bar.cs.fgSurface, 0.07)
            width: toolsRow.implicitWidth + 12
            height: toolsRow.implicitHeight + 4
            scale: Math.min(1, (bar.narrow ? dock.toolsSlot : (dock.width - controls.width) / 2 - 24) / width)
            transformOrigin: Item.Right
            Row {
                id: toolsRow
                x: 6
                y: 2
                IconButton { id: infoBtn; cs: bar.cs; icon: Icons.graphicEq; tip: "Audio info"; onClicked: bar.openAudioInfo(dock) }
                IconButton { id: tuneBtn; cs: bar.cs; icon: Icons.tune; tip: "Control panel"; onClicked: bar.openAudioPanel(dock) }
                IconButton { id: lyrBtn; cs: bar.cs; icon: Icons.textFields; tip: "Lyrics settings"; onClicked: bar.openLyricsPanel(dock) }
                IconButton {
                    cs: bar.cs
                    icon: Backend.muted || Backend.volume === 0 ? Icons.volumeOff : Icons.volumeUp
                    tip: Backend.muted ? "Unmute" : "Mute"
                    onClicked: Backend.toggleMute()
                }
                MSlider {
                    cs: bar.cs
                    width: 124
                    anchors.verticalCenter: parent.verticalCenter
                    value: Backend.muted ? 0 : Backend.volume
                    onMoved: (v) => Backend.setVolumeTo(v)
                }
                Item { width: 6; height: 1 }
            }
        }
    }
}

import QtQuick
import QtQuick.Effects
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// Audio info: the signal path from the library to the output device, one step per row on a rail, then the quality
// and DSP badges. Read again every second while open (mpv's output facts and the device can change mid-track).
Popup {
    id: p
    property QtObject cs: Theme.lib
    property var info: ({ stages: [], quality: "—", dsp: "0" })
    parent: T.Overlay.overlay
    padding: 0
    width: 400
    height: Math.min(implicitHeight, (anchorY > 0 ? anchorY : (parent ? parent.height : 800)) - 20)
    // modal without a dim: a press outside closes it and goes no further, so pressing its own button or another
    // button in the bar only closes it (a non-modal popup never sees a press that a button under the pointer took)
    modal: true
    dim: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    function refresh() {
        const s = Backend.audioInfo()
        if (s !== "") info = JSON.parse(s)
    }
    /// Just above the item that opened it (the play bar's dock, or Now playing's format chip), right-aligned with it;
    /// taller than the room there, it scrolls.
    property real anchorY: 0
    y: Math.max(12, Math.min(anchorY - height - 8, (parent ? parent.height : 800) - height - 12))
    function openOver(item) {
        if (opened) { close(); return }
        refresh()
        const pt = item.mapToItem(null, item.width, 0)
        const w = parent ? parent.width : 1200
        x = Math.max(12, Math.min(w - width - 12, pt.x - width))
        anchorY = pt.y
        open()
    }
    Timer { interval: 1000; repeat: true; running: p.visible; onTriggered: p.refresh() }

    // Flutter's elevation 6: a wide soft shadow below and a tighter one close to the edge
    background: Item {
        RectangularShadow { anchors.fill: parent; radius: Theme.xl; offset.y: 6; blur: 22; color: Qt.rgba(0, 0, 0, .42) }
        RectangularShadow { anchors.fill: parent; radius: Theme.xl; offset.y: 2; blur: 6; color: Qt.rgba(0, 0, 0, .2) }
        Rectangle {
            anchors.fill: parent
            radius: Theme.xl
            color: Theme.seamless ? Qt.rgba(0, 0, 0, .78) : p.cs.surfaceContainerHigh
            border.width: 1
            border.color: Theme.seamless ? Theme.alpha(p.cs.fgSurface, .12) : Theme.alpha(p.cs.outlineVariant, .35)
        }
    }
    // as Flutter's popover: it grows from .86 out of its bottom-right corner on the spatial spring while it fades in
    transformOrigin: Popup.BottomRight
    enter: Transition {
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.effects }
        NumberAnimation { property: "scale"; from: .86; to: 1; duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot }
    }
    exit: Transition {
        NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.fastEffects }
        NumberAnimation { property: "scale"; from: 1; to: .86; duration: Theme.fastEffects; easing.type: Easing.InCubic }
    }

    contentItem: Flickable {
        id: fl
        WheelScroll { flick: fl }
        implicitHeight: col.height + 36
        contentHeight: col.height + 36
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 8 }
        Column {
            id: col
            x: 20
            y: 16
            width: p.width - 40
            Item {
                width: parent.width
                height: 48
                Icon { anchors.verticalCenter: parent.verticalCenter; icon: Icons.graphicEq; color: Theme.seamless ? p.cs.fgSurface : p.cs.primary }
                Text {
                    x: 36
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Audio info"
                    color: p.cs.fgSurface
                    font.pixelSize: Theme.titleLarge
                }
                IconButton { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; cs: p.cs; icon: Icons.close; tip: "Close"; onClicked: p.close() }
            }
            Item { width: 1; height: 8 }
            Repeater {
                model: p.info.stages
                delegate: Item {
                    id: stage
                    required property var modelData
                    required property int index
                    readonly property bool last: index === p.info.stages.length - 1
                    width: col.width
                    height: lines.height + 4 + (last ? 0 : 14)
                    // the rail: the step's icon, then a line and an arrow down to the next step
                    Rectangle {
                        x: 2
                        width: 36; height: 36; radius: Theme.md
                        color: Theme.seamless ? Theme.alpha(p.cs.fgSurface, .12) : p.cs.primaryContainer
                        Icon { anchors.centerIn: parent; icon: Icons[stage.modelData.icon] || ""; size: 20; color: Theme.seamless ? p.cs.fgSurface : p.cs.fgPrimaryContainer }
                    }
                    Rectangle {
                        visible: !stage.last
                        x: 19; y: 36
                        width: 2; height: Math.max(0, stage.height - 36 - 16)
                        color: p.cs.outlineVariant
                    }
                    Icon {
                        visible: !stage.last
                        x: 11; y: stage.height - 18
                        icon: Icons.arrowDropDown; size: 18; color: p.cs.outline
                    }
                    Column {
                        id: lines
                        x: 52
                        y: 4
                        width: parent.width - 52
                        Text { text: stage.modelData.title; color: p.cs.fgSurface; font.pixelSize: Theme.titleMedium; font.weight: Font.Bold }
                        Repeater {
                            model: stage.modelData.lines
                            delegate: Column {
                                required property var modelData
                                width: lines.width
                                Text {
                                    visible: modelData[0] !== null
                                    topPadding: 6
                                    text: modelData[0] || ""
                                    color: p.cs.fgSurfaceVariant
                                    font.pixelSize: Theme.bodySmall
                                    font.weight: Font.DemiBold
                                }
                                Text { width: parent.width; text: modelData[1]; color: p.cs.fgSurface; font.pixelSize: Theme.body; wrapMode: Text.Wrap }
                            }
                        }
                    }
                }
            }
            Item { width: 1; height: 14 }
            Row {
                width: parent.width
                spacing: 12
                Repeater {
                    model: [["Quality", p.info.quality], ["DSP", p.info.dsp]]
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        readonly property bool first: index === 0
                        width: (col.width - 12) / 2
                        height: badge.height + 28
                        radius: first ? Theme.xl : Theme.lgPlus
                        color: Theme.seamless ? Theme.alpha(p.cs.fgSurface, first ? .12 : .07) : first ? p.cs.primaryContainer : p.cs.tertiaryContainer
                        Column {
                            id: badge
                            x: 18
                            y: 14
                            spacing: 2
                            Text {
                                text: modelData[0]
                                color: Theme.seamless ? p.cs.fgSurfaceVariant : Theme.alpha(first ? p.cs.fgPrimaryContainer : p.cs.fgTertiaryContainer, .8)
                                font.pixelSize: Theme.bodySmall
                                font.weight: Font.Bold
                            }
                            Text {
                                text: modelData[1]
                                color: Theme.seamless ? p.cs.fgSurface : first ? p.cs.fgPrimaryContainer : p.cs.fgTertiaryContainer
                                font.pixelSize: Theme.headlineSmall
                            }
                        }
                    }
                }
            }
        }
    }
}

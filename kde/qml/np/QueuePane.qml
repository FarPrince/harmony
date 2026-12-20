import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The queue: the playing row's top sits where the lyrics keep the current line, a third of the way down; the list's
// edges fade out; drag a row by its handle to move it. Clear queue sits in a header row above the list (or under the
// pane, where Now playing puts it). A removed
// row folds away before it goes, so the ones below glide up. On a narrow pane the row numbers step aside.
Item {
    id: pane
    property QtObject cs: Theme.np
    readonly property real rowExtent: 72
    /// Where the playing row's top sits, in the list: a third of the way down the pane, as the lyrics' current line. Under the
    /// cover's top (no header) it sits two rows down, so the rows above it start where the cover does.
    readonly property real anchorY: (showHeader ? height / 3 : Math.min(height / 3, rowExtent * 2)) - list.y
    readonly property bool slim: width < 440
    /// The track count and Clear queue; Now playing draws them under the pane in its two-pane layout and turns this off.
    property bool showHeader: true

    QueueList { id: q }
    Component.onCompleted: { q.reload(); Qt.callLater(() => scrollTo(true)) }
    Connections {
        target: Backend
        // a reload resets the model, which would send the list back to the top: keep where it was
        function onQueueRevChanged() {
            const y = list.contentY
            q.reload()
            list.contentY = y
            Qt.callLater(() => { list.contentY = Math.min(y, Math.max(-list.topMargin, list.contentHeight + list.bottomMargin - list.height)) })
        }
        function onQueuePosChanged() { pane.scrollTo(false) }
    }

    function scrollTo(jump) {
        const i = Backend.queuePos
        if (i < 0) return
        const to = Math.max(0, Math.min(i * rowExtent, list.contentHeight - list.height + list.topMargin + list.bottomMargin))
        scroller.stop()
        if (jump || !Backend.windowActive) list.contentY = to - list.topMargin
        else { scroller.to = to - list.topMargin; scroller.start() }
    }

    EmptyState {
        anchors.fill: parent
        visible: q.count === 0
        cs: pane.cs
        icon: Icons.queueMusic
        title: "The queue is empty."
    }

    Item {
        id: header
        width: parent.width
        height: q.count > 0 && pane.showHeader ? Theme.npPaneHeader : 0
        visible: q.count > 0 && pane.showHeader
        Text {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: !Theme.seamless
            text: Theme.count("track", q.count)
            color: pane.cs.fgSurfaceVariant
            font.pixelSize: Theme.bodySmall
        }
        PillButton {
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            h: 40
            cs: pane.cs
            kind: "text"
            text: "Clear queue"
            onClicked: Backend.clearQueue()
        }
    }

    ListView {
        id: list
        WheelScroll { id: wheel; flick: list; onScrolled: scroller.stop() }
        y: header.height
        width: parent.width
        height: parent.height - y
        visible: q.count > 0
        clip: true
        // the edges fade out between the same lines as the lyrics' (the top fade starts from nothing at the header, so
        // a row going under it has no straight edge)
        layer.enabled: visible
        layer.effect: EdgeFade { edge: pane.height * (pane.showHeader ? .22 : .1); band: pane.showHeader ? Theme.npPaneHeader : 0; above: list.y }
        model: q
        topMargin: pane.anchorY - 2
        bottomMargin: list.height - pane.anchorY
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: 300
        // outside the layer, so the fade leaves it alone (in a box over the list: it places itself at the top of its parent)
        ScrollBar.vertical: ScrollBar { parent: barBox; width: 6; policy: list.moving || wheel.active ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
        NumberAnimation { id: scroller; target: list; property: "contentY"; duration: 450; easing.type: Easing.OutCubic }
        readonly property real numWidth: numMetrics.width + 1
        TextMetrics { id: numMetrics; font.pixelSize: 12; text: String(q.count) }

        delegate: Item {
            id: row
            required property int index
            required property int track
            required property string title
            required property string artist
            required property string time
            readonly property bool cur: index === Backend.queuePos
            readonly property color fg: cur && !Theme.seamless ? pane.cs.fgSecondaryContainer : pane.cs.fgSurface
            readonly property color dim: cur && !Theme.seamless ? Theme.alpha(pane.cs.fgSecondaryContainer, .75) : pane.cs.fgSurfaceVariant
            width: list.width
            height: pane.rowExtent * (1 - gone)
            z: handle.drag.active ? 10 : 0
            opacity: 1 - gone
            clip: gone > 0
            property real gone: 0
            NumberAnimation {
                id: leave
                target: row; property: "gone"; to: 1
                duration: Theme.fastSpatial; easing.type: Easing.InOutCubic
                onFinished: Backend.removeFromQueue(row.index)
            }

            Item {
                id: body
                width: row.width
                height: row.height
                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: 2
                    anchors.bottomMargin: 2
                    radius: Theme.lgPlus
                    color: row.cur ? (Theme.seamless ? Theme.alpha(pane.cs.fgSurface, .14) : pane.cs.secondaryContainer) : handle.drag.active ? pane.cs.surfaceContainerHigh : "transparent"
                    StateLayer { tint: row.fg; hovered: rma.containsMouse; pressed: rma.pressed }
                }
                MouseArea { id: rma; anchors.fill: parent; hoverEnabled: true; onClicked: Backend.playQueueIndex(row.index) }
                Row {
                    x: 12
                    width: parent.width - 16
                    height: parent.height
                    Icon {
                        icon: Icons.dragIndicator
                        size: 18
                        color: row.dim
                        anchors.verticalCenter: parent.verticalCenter
                        MouseArea {
                            id: handle
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.SizeVerCursor
                            drag.target: body
                            drag.axis: Drag.YAxis
                            onReleased: {
                                const to = Math.max(0, Math.min(q.count - 1, row.index + Math.round(body.y / pane.rowExtent)))
                                body.y = 0
                                if (to !== row.index) Backend.moveInQueue(row.index, to)
                            }
                        }
                    }
                    Item { width: 6; height: 1 }
                    Text {
                        visible: !pane.slim
                        width: list.numWidth
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignRight
                        text: row.index + 1
                        color: row.dim
                        font.pixelSize: 12
                        font.weight: row.cur ? Font.DemiBold : Font.Normal
                    }
                    Item { width: pane.slim ? 4 : 10; height: 1 }
                    CoverArt { cs: pane.cs; track: row.track; size: 44; radius: Theme.md; anchors.verticalCenter: parent.verticalCenter }
                    Item { width: 14; height: 1 }
                    Column {
                        width: parent.width - 18 - 6 - (pane.slim ? 4 : list.numWidth + 10) - 44 - 14 - timeText.width - 40
                        anchors.verticalCenter: parent.verticalCenter
                        Text { width: parent.width; text: row.title; elide: Text.ElideRight; color: row.fg; font.pixelSize: Theme.body; font.weight: Font.DemiBold }
                        Text { width: parent.width; text: row.artist; elide: Text.ElideRight; color: row.dim; font.pixelSize: 12 }
                    }
                    Text { id: timeText; text: row.time; color: row.dim; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
                    Item {
                        width: 40
                        height: parent.height
                        Icon { anchors.centerIn: parent; icon: Icons.close; size: 18; color: row.dim }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (!leave.running) leave.start() }
                    }
                }
            }
        }
    }
    Item { id: barBox; y: list.y; width: list.width; height: list.height }
}

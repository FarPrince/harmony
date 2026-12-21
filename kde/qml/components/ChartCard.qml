import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The card of one chart: its icon, name and what is in it, and the way to grow it to the whole page or shrink it back,
// over the rows. In a panel ([full] off) the rows scroll inside the card; on the whole page the card is as tall as its
// rows (at least [minHeight]) and the page scrolls. Both look alike, so one hands over to the other unseen.
Rectangle {
    id: c
    property QtObject cs: Theme.lib
    property string kind: "tracks"
    /// {rows, compared, unique, loading, error}
    property var chart: ({})
    property var rows: []
    /// What the header adds once the card is the whole page (what the arrows are compared with); [tailOpacity] fades it in.
    property string tail: ""
    property real tailOpacity: 0
    property bool expanded: false
    property bool full: false
    property real minHeight: 480
    readonly property alias list: list
    signal toggled()
    signal rowClicked(var row, int index)
    signal rowInfo(var row)
    color: cs.surfaceContainer
    border.width: Theme.seamless ? 1 : 0
    border.color: cs.outlineVariant
    radius: Theme.xl
    clip: true
    height: full ? Math.max(minHeight, 60 + rows.length * 60 + 8) : minHeight

    readonly property int peak: rows.reduce((m, r) => Math.max(m, r.playcount || 0), 0)
    readonly property string head: chart.unique !== null && chart.unique !== undefined
        ? Theme.fmtInt(chart.unique) + " " + (kind === "artists" ? "artist" : kind === "albums" ? "album" : "track") + (chart.unique === 1 ? "" : "s")
        : ""

    // the header
    Item {
        id: header
        width: parent.width
        height: 60
        Rectangle {
            anchors.fill: parent
            topLeftRadius: Theme.xl
            topRightRadius: Theme.xl
            color: "transparent"
            StateLayer { tint: c.cs.fgSurface; hovered: hma.containsMouse; pressed: hma.pressed }
        }
        MouseArea { id: hma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: c.toggled() }
        ToolTip.visible: hma.containsMouse
        ToolTip.delay: 600
        ToolTip.text: c.expanded ? "Back to the three charts" : "Open on the whole page"
        Row {
            x: 20
            width: parent.width - 34
            height: parent.height
            spacing: 10
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: c.kind === "artists" ? Icons.person : c.kind === "albums" ? Icons.album : Icons.musicNote
                size: 20
                color: c.cs.primary
            }
            Column {
                width: parent.width - 20 - 10 - 18 - 10
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: c.kind === "artists" ? "Artists" : c.kind === "albums" ? "Albums" : "Tracks"
                    color: c.cs.fgSurface
                    font.pixelSize: Theme.titleMedium
                    font.weight: Font.Medium
                }
                Text {
                    visible: text !== ""
                    width: parent.width
                    textFormat: Text.StyledText
                    text: c.head === "" && c.tail === "" ? ""
                        : c.tail === "" || c.tailOpacity <= 0 ? c.head
                        : c.head + "<font color=\"" + Theme.alpha(c.cs.fgSurfaceVariant, c.tailOpacity) + "\">"
                          + (c.head === "" ? "" : " · ") + c.tail + "</font>"
                    elide: Text.ElideRight
                    color: c.cs.fgSurfaceVariant
                    font.pixelSize: 12
                }
            }
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                icon: c.expanded ? Icons.closeFullscreen : Icons.openInFull
                size: 18
                color: c.cs.fgSurfaceVariant
            }
        }
    }

    // a spinner while it loads, else why it is empty
    Item {
        y: 60
        width: parent.width
        height: c.minHeight - 60
        visible: c.rows.length === 0
        LoadingShape { anchors.centerIn: parent; visible: c.chart.loading === true; cs: c.cs; size: 32 }
        Text {
            visible: c.chart.loading !== true
            anchors.centerIn: parent
            width: parent.width - 32
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: c.chart.error ? "Could not load the chart: " + c.chart.error : "Nothing in this period yet."
            color: c.chart.error ? c.cs.error : c.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
    }

    ListView {
        id: list
        visible: c.rows.length > 0
        y: 60
        x: 6
        width: parent.width - 12
        height: parent.height - 60
        interactive: !c.full
        clip: true
        bottomMargin: 8
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: c.full ? 100000 : 240
        model: c.rows
        WheelScroll { flick: list; enabled: !c.full }
        ScrollBar.vertical: ScrollBar { policy: c.full ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded; width: 8 }
        opacity: visible ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 220 } }
        delegate: ChartTile {
            required property var modelData
            required property int index
            width: list.width
            cs: c.cs
            kind: c.kind
            row: modelData
            peak: c.peak
            showChange: c.chart.compared === true
            onClicked: c.rowClicked(modelData, index)
            onInfo: c.rowInfo(modelData)
        }
    }
}

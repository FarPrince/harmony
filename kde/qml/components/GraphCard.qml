import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A card: the listens in the period as bars, the count above each and the time it covers under it, and the total
// with how it compares with the period before.
Rectangle {
    id: g
    property QtObject cs: Theme.lib
    /// {bars: [{from, to, count}] (Unix seconds), total, previousTotal, loading, error}
    property var graph: ({})
    readonly property var bars: graph.bars || []
    readonly property int peak: bars.reduce((m, b) => Math.max(m, b.count), 0)
    readonly property var change: graph.previousTotal ? Math.round((graph.total - graph.previousTotal) * 100 / graph.previousTotal) : null
    readonly property bool withYear: bars.length > 1 && date(bars[0].from).getFullYear() !== date(bars[bars.length - 1].from).getFullYear()
    color: cs.surfaceContainer
    border.width: Theme.seamless ? 1 : 0
    border.color: cs.outlineVariant
    radius: Theme.xl

    readonly property var days: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    readonly property var months: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    function date(s) { return new Date(s * 1000) }
    function dayNo(d) { return Math.round(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000) }
    function day(d) { return months[d.getMonth()] + " " + d.getDate() }
    function fmtDate(d) { return day(d) + ", " + d.getFullYear() }
    /// The bar's short name: "Mon 12" or "Oct 12" for a day, "Oct 12–14" for a few, "Oct" for a month (with the year
    /// when the graph spans years), "Oct–Dec" for a quarter, "2026" for a year.
    function label(b) {
        const f = date(b.from), t = date(b.to)
        const n = dayNo(t) - dayNo(f)
        const last = new Date(t.getFullYear(), t.getMonth(), t.getDate() - 1)
        if (n <= 1) return bars.length <= 8 ? days[f.getDay()] + " " + f.getDate() : day(f)
        if (f.getDate() === 1 && t.getDate() === 1) {
            const m = (t.getFullYear() - f.getFullYear()) * 12 + t.getMonth() - f.getMonth()
            if (m === 1) return withYear ? months[f.getMonth()] + " '" + String(f.getFullYear() % 100).padStart(2, "0") : months[f.getMonth()]
            if (m === 3) return months[f.getMonth()] + "–" + months[last.getMonth()]
            if (m === 12) return String(f.getFullYear())
        }
        return f.getMonth() === last.getMonth() ? day(f) + "–" + last.getDate() : day(f) + "–" + day(last)
    }
    /// What a bar covers, for its tooltip: "Mon, Oct 12, 2026" or "Sep 17 – Sep 19, 2026".
    function title(b) {
        const f = date(b.from), t = date(b.to)
        if (dayNo(t) - dayNo(f) <= 1) return days[f.getDay()] + ", " + fmtDate(f)
        const last = new Date(t.getFullYear(), t.getMonth(), t.getDate() - 1)
        return f.getFullYear() === last.getFullYear() ? day(f) + " – " + fmtDate(last) : fmtDate(f) + " – " + fmtDate(last)
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 14
        anchors.bottomMargin: 12
        Row {
            id: head
            width: parent.width
            spacing: 12
            Text {
                width: parent.width - (vs.visible ? vs.width + 12 : 0) - (total.visible ? total.width + 12 : 0)
                anchors.baseline: total.visible ? total.baseline : undefined
                text: "Listens"
                elide: Text.ElideRight
                color: g.cs.fgSurface
                font.pixelSize: Theme.titleMedium
                font.weight: Font.Medium
            }
            Text {
                id: vs
                visible: g.change !== null
                anchors.baseline: total.baseline
                text: (g.change > 0 ? "+" : "") + g.change + "% vs. before"
                color: g.change >= 0 ? "#3fb27f" : g.cs.error
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
            Text {
                id: total
                visible: g.graph.total !== null && g.graph.total !== undefined
                text: Theme.fmtInt(g.graph.total || 0)
                color: g.cs.primary
                font.pixelSize: Theme.headlineSmall
            }
        }
        Item {
            anchors.top: head.bottom
            anchors.topMargin: 8
            anchors.bottom: parent.bottom
            width: parent.width
            LoadingShape { anchors.centerIn: parent; visible: g.bars.length === 0 && g.graph.loading === true; cs: g.cs; size: 28 }
            Text {
                visible: g.bars.length === 0 && g.graph.loading !== true && !!g.graph.error
                anchors.centerIn: parent
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: "The listening graph could not be loaded: " + g.graph.error
                color: g.cs.error
                font.pixelSize: 12
            }
            Row {
                id: barsRow
                anchors.fill: parent
                Repeater {
                    model: g.bars
                    delegate: Item {
                        id: slot
                        required property var modelData
                        required property int index
                        readonly property bool best: modelData.count === g.peak && g.peak > 0
                        width: barsRow.width / g.bars.length
                        height: barsRow.height
                        // the count sits on its bar, which takes what height is left over it
                        readonly property real room: height - 20 - 20
                        readonly property real barH: g.peak === 0 ? 3 : Math.max(3, Math.min(room, modelData.count / g.peak * room))
                        Rectangle {
                            id: bar
                            x: 2
                            width: parent.width - 4
                            anchors.bottom: lab.top
                            anchors.bottomMargin: 4
                            height: 0
                            Component.onCompleted: height = Qt.binding(() => slot.barH)
                            Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                            topLeftRadius: Theme.sm
                            topRightRadius: Theme.sm
                            bottomLeftRadius: Theme.xs
                            bottomRightRadius: Theme.xs
                            color: slot.best ? g.cs.primary : Theme.alpha(g.cs.primary, .45)
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: bar.top
                            anchors.bottomMargin: 2
                            width: Math.min(implicitWidth, parent.width)
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 7
                            horizontalAlignment: Text.AlignHCenter
                            text: Theme.fmtInt(slot.modelData.count)
                            color: slot.best ? g.cs.primary : g.cs.fgSurface
                            font.pixelSize: 12
                            font.weight: slot.best ? Font.Bold : Font.Medium
                        }
                        Text {
                            id: lab
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(implicitWidth, parent.width)
                            height: 16
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 6
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: g.label(slot.modelData)
                            color: g.cs.fgSurfaceVariant
                            font.pixelSize: 11
                        }
                        MouseArea { id: bma; anchors.fill: parent; hoverEnabled: true }
                        ToolTip.visible: bma.containsMouse
                        ToolTip.delay: 300
                        ToolTip.text: g.title(modelData) + ": " + Theme.fmtInt(modelData.count)
                    }
                }
            }
        }
    }
}

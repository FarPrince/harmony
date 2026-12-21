import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The Insights of the period, made of what ListenBrainz's statistics say: the listens against the period before, when you
// listen (the hours of the week), the genres through the day, the era the music is from, how your favorite artists came
// and went, where the artists are from, and ListenBrainz's own Year in Music for a year. Last.fm exposed none of these.
Column {
    id: v
    property QtObject cs: Theme.lib
    /// What the backend says of the insights (see App::insights_json) and of the listening graph (see App::charts_json).
    property var r: ({})
    property var graph: ({})
    property string user: ""
    readonly property bool wide: width >= 900
    readonly property var graphBars: graph.bars ? graph.bars : []
    readonly property var barLabels: graphBars.map(b => barLabel(b))
    spacing: 12

    // ── words and numbers ──

    readonly property var months: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    readonly property var weekdayNames: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    readonly property var weekdayFull: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    function has(x) { return x !== null && x !== undefined }
    /// "40 days, 1 hour", "5 h 12 min" or "7 min".
    function fmtSpan(seconds) {
        const s = Math.round(seconds)
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60)
        const n = (x, one, many) => x + " " + (x === 1 ? one : many)
        if (d > 0) return n(d, "day", "days") + ", " + n(h, "hour", "hours")
        if (h > 0) return h + " h " + m + " min"
        return m + " min"
    }
    /// "5:00pm".
    function hourText(h) { return (h % 12 === 0 ? 12 : h % 12) + ":00" + (h < 12 ? "am" : "pm") }
    /// The short name of a bar of the listening graph, as the Charts page's.
    function barLabel(b) {
        const date = s => new Date(s * 1000)
        const dayNo = d => Math.round(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000)
        const day = d => months[d.getMonth()] + " " + d.getDate()
        const bars = graphBars
        const withYear = bars.length > 1 && date(bars[0].from).getFullYear() !== date(bars[bars.length - 1].from).getFullYear()
        const f = date(b.from), t = date(b.to)
        const n = dayNo(t) - dayNo(f)
        const last = new Date(t.getFullYear(), t.getMonth(), t.getDate() - 1)
        if (n <= 1) return bars.length <= 8 ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][f.getDay()] + " " + f.getDate() : day(f)
        if (f.getDate() === 1 && t.getDate() === 1) {
            const m = (t.getFullYear() - f.getFullYear()) * 12 + t.getMonth() - f.getMonth()
            if (m === 1) return withYear ? months[f.getMonth()] + " '" + String(f.getFullYear() % 100).padStart(2, "0") : months[f.getMonth()]
            if (m === 3) return months[f.getMonth()] + "–" + months[last.getMonth()]
            if (m === 12) return String(f.getFullYear())
        }
        return f.getMonth() === last.getMonth() ? day(f) + "–" + last.getDate() : day(f) + "–" + day(last)
    }
    /// How much [now] is more (or less) than [before], in whole percent; null when there is nothing to compare with.
    function pct(now, before) { return !has(now) || !has(before) || before === 0 ? null : Math.round((now - before) * 100 / before) }
    /// A unit of the artists' timeline ("March", "Thursday", "2026", "14") short enough for a column.
    function shortUnit(u) { return /^[A-Za-z]{4,}$/.test(u) ? u.slice(0, 3) : u }
    /// The parts that failed, as one line.
    readonly property string failure: {
        for (const k of ["week", "genres", "evolution", "era", "map", "year"]) {
            const p = r[k]
            if (p && p.error) return p.error
        }
        return ""
    }
    readonly property bool loading: ["week", "genres", "evolution", "era", "map", "year"].some(k => r[k] && r[k].loading === true)

    // ── the pieces ──

    /// "+12%" with an arrow, green when up and red when down; [label] replaces the number ("3" for a count).
    component Delta: Row {
        id: dl
        property QtObject cs: Theme.lib
        property real change: 0
        property string label: ""
        property color tint: "transparent"
        readonly property color c: tint.a > 0 ? tint : change === 0 ? cs.fgSurfaceVariant : change > 0 ? "#3fb27f" : cs.error
        spacing: 2
        Icon {
            anchors.verticalCenter: parent.verticalCenter
            icon: dl.change === 0 ? Icons.remove : dl.change > 0 ? Icons.arrowUpward : Icons.arrowDownward
            size: 14
            color: dl.c
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: dl.label !== "" ? dl.label : Math.abs(dl.change) + "%"
            color: dl.c
            font.pixelSize: 12
            font.weight: Font.Bold
        }
    }

    /// A spinner while it loads, else a dash (or [text]).
    component Wait: Item {
        id: w
        property QtObject cs: Theme.lib
        property bool loading: false
        property string text: "–"
        property color tint: cs.fgSurfaceVariant
        width: parent ? parent.width : 0
        height: 52
        LoadingShape { anchors.centerIn: parent; visible: w.loading; cs: w.cs; size: 28 }
        Text { anchors.centerIn: parent; visible: !w.loading; text: w.text; color: w.tint; font.pixelSize: Theme.body }
    }

    /// A card with a title (and a line under it saying what it shows).
    component Card: Rectangle {
        id: cd
        property QtObject cs: Theme.lib
        property string title: ""
        property string desc: ""
        default property alias content: body.data
        color: cs.surfaceContainer
        border.width: Theme.seamless ? 1 : 0
        border.color: cs.outlineVariant
        radius: Theme.xl
        height: inner.implicitHeight + 16 + 18
        Column {
            id: inner
            x: 20
            y: 16
            width: parent.width - 40
            Text { text: cd.title; color: cd.cs.fgSurface; font.pixelSize: Theme.titleMedium; font.weight: Font.Medium }
            Text {
                visible: cd.desc !== ""
                width: parent.width
                topPadding: 2
                text: cd.desc
                wrapMode: Text.Wrap
                color: cd.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
            Item { width: 1; height: 12 }
            Item { id: body; width: parent.width; height: childrenRect.height }
        }
    }

    component LegendDot: Row {
        id: ld
        property color dot
        property color tint
        property string label: ""
        spacing: 6
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 2; color: ld.dot }
        Text { anchors.verticalCenter: parent.verticalCenter; text: ld.label; color: ld.tint; font.pixelSize: 12 }
    }

    /// Bars with their labels under them and the count above each: one for each slice, with a second, fainter one next
    /// to it where [previous] has a figure (the period before). The bar at [highlight] stands out.
    component PairBars: Item {
        id: pb
        property var labels: []
        property var values: []
        property var previous: null
        property color tint
        property color textColor
        property int highlight: -1
        readonly property int peak: Math.max(0, ...values, ...(previous || []))
        Repeater {
            model: pb.values.length
            delegate: Item {
                id: slot
                required property int index
                readonly property real room: height - 20 - 18
                readonly property bool hot: pb.highlight === index
                readonly property bool paired: !!pb.previous && index < pb.previous.length
                readonly property real bw: Math.max(3, Math.min(22, (width - 4 - (paired ? 2 : 0)) / (paired ? 2 : 1)))
                function h(n) { return pb.peak === 0 ? 2 : Math.max(2, n / pb.peak * room) }
                x: index * width
                width: pb.width / pb.values.length
                height: pb.height
                Column {
                    anchors.bottom: lab.top
                    anchors.bottomMargin: 4
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 2
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.min(implicitWidth, slot.width - 2)
                        horizontalAlignment: Text.AlignHCenter
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: 6
                        text: Theme.fmtInt(pb.values[slot.index])
                        color: pb.textColor
                        font.pixelSize: 11
                        font.weight: slot.hot ? Font.ExtraBold : Font.Medium
                    }
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 2
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: slot.bw
                            height: slot.h(pb.values[slot.index])
                            topLeftRadius: Theme.xs
                            topRightRadius: Theme.xs
                            color: slot.hot ? pb.tint : Theme.alpha(pb.tint, slot.paired ? 1 : .75)
                            Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                        }
                        Rectangle {
                            visible: slot.paired
                            anchors.bottom: parent.bottom
                            width: slot.bw
                            height: slot.paired ? slot.h(pb.previous[slot.index]) : 0
                            topLeftRadius: Theme.xs
                            topRightRadius: Theme.xs
                            color: Theme.alpha(pb.tint, .35)
                            Behavior on height { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                        }
                    }
                }
                Text {
                    id: lab
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: slot.width - 2
                    height: 16
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 6
                    text: pb.labels[slot.index] || ""
                    color: Theme.alpha(pb.textColor, .75)
                    font.pixelSize: 11
                }
                MouseArea { id: hov; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                ToolTip.visible: hov.containsMouse
                ToolTip.delay: 300
                ToolTip.text: (pb.labels[index] || "") + ": " + Theme.fmtInt(pb.values[index])
                    + (paired ? " · vs. " + Theme.fmtInt(pb.previous[index]) + " before" : "")
            }
        }
    }

    component Stat: Column {
        id: sa
        property QtObject cs: Theme.lib
        property string label: ""
        property string value: ""
        Text { text: sa.label; color: sa.cs.fgSurfaceVariant; font.pixelSize: 12 }
        Text { text: sa.value; color: sa.cs.fgSurface; font.pixelSize: Theme.titleLarge; font.weight: Font.ExtraBold }
    }

    component Fact: Rectangle {
        id: ft
        property QtObject cs: Theme.lib
        property string factId: ""
        property string title: ""
        property var value: null
        property string unit: ""
        property var change: null
        /// [change] is a count (shown "3") rather than a percentage.
        property bool changeIsCount: false
        property string note: ""
        property string hint: ""
        color: cs.surfaceContainer
        border.width: Theme.seamless ? 1 : 0
        border.color: cs.outlineVariant
        radius: Theme.xl
        height: fc.implicitHeight + 28
        MouseArea { id: fh; anchors.fill: parent; hoverEnabled: ft.hint !== ""; acceptedButtons: Qt.NoButton }
        ToolTip.visible: fh.containsMouse
        ToolTip.delay: 500
        ToolTip.text: ft.hint
        Column {
            id: fc
            x: 18
            y: 14
            width: parent.width - 36
            spacing: 4
            Text { text: ft.title; width: parent.width; elide: Text.ElideRight; color: ft.cs.fgSurfaceVariant; font.pixelSize: 13 }
            Flow {
                width: parent.width
                spacing: 8
                Text {
                    id: fv
                    text: ft.value === null || ft.value === undefined ? "–" : ft.value
                    color: ft.cs.fgSurface
                    font.pixelSize: 28
                    font.weight: Font.ExtraBold
                }
                Text {
                    visible: ft.unit !== ""
                    height: fv.height
                    verticalAlignment: Text.AlignBottom
                    bottomPadding: 4
                    text: ft.unit
                    color: ft.cs.fgSurfaceVariant
                    font.pixelSize: Theme.body
                    font.weight: Font.DemiBold
                }
                Item {
                    visible: ft.change !== null && ft.change !== undefined
                    width: fd.width
                    height: fv.height
                    Delta {
                        id: fd
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 7
                        cs: ft.cs
                        change: ft.change || 0
                        label: ft.changeIsCount ? String(Math.abs(ft.change || 0)) : ""
                    }
                }
            }
            Text { visible: ft.note !== ""; text: ft.note; color: ft.cs.fgSurfaceVariant; font.pixelSize: 12 }
        }
    }

    /// A row of cells, each as strong as its number is against the peak: the hours of a day, the units of a timeline.
    /// [labels] sit under it when given.
    component HeatStrip: Item {
        id: hs
        property QtObject cs: Theme.lib
        property var values: []
        property var labels: []
        property var names: []
        property real peak: values.reduce((m, x) => Math.max(m, x), 0)
        property real cellH: 22
        property color tint: cs.primary
        implicitHeight: cellH + (labels.length > 0 ? 16 : 0)
        height: implicitHeight
        Repeater {
            model: hs.values.length
            delegate: Item {
                id: cell
                required property int index
                x: index * hs.width / hs.values.length
                width: hs.width / hs.values.length
                height: hs.cellH
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1
                    radius: 3
                    color: hs.peak > 0 && hs.values[cell.index] > 0 ? Theme.alpha(hs.tint, .12 + .88 * hs.values[cell.index] / hs.peak) : Theme.alpha(hs.cs.outlineVariant, .35)
                }
                MouseArea { id: cma; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.NoButton }
                ToolTip.visible: cma.containsMouse
                ToolTip.delay: 200
                ToolTip.text: (hs.names[index] || hs.labels[index] || "") + ": " + Theme.fmtInt(hs.values[index])
            }
        }
        Repeater {
            model: hs.labels.length
            delegate: Text {
                required property int index
                x: index * hs.width / hs.labels.length
                y: hs.cellH + 2
                width: hs.width / hs.labels.length
                horizontalAlignment: Text.AlignHCenter
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: 7
                text: hs.labels[index] || ""
                color: hs.cs.fgSurfaceVariant
                font.pixelSize: 10
            }
        }
    }

    /// A name, a bar as long as its share of the largest, and the figure.
    component RankBar: Item {
        id: rb
        property QtObject cs: Theme.lib
        property string name: ""
        property string detail: ""
        property real share: 0
        property string figure: ""
        property color tint: cs.primary
        width: parent ? parent.width : 0
        height: 34
        Text { id: rn; width: Math.min(180, rb.width * .3); anchors.verticalCenter: parent.verticalCenter; text: rb.name; elide: Text.ElideRight; color: rb.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
        Rectangle {
            x: rn.width + 12
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(4, (rb.width - rn.width - 12 - 96) * rb.share)
            height: 14
            radius: 4
            color: rb.tint
        }
        Text { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; text: rb.figure; color: rb.cs.fgSurfaceVariant; font.pixelSize: 12 }
        MouseArea { id: rma; anchors.fill: parent; hoverEnabled: rb.detail !== ""; acceptedButtons: Qt.NoButton }
        ToolTip.visible: rma.containsMouse
        ToolTip.delay: 300
        ToolTip.text: rb.detail
    }

    // ── the page ──

    Row {
        visible: v.loading
        spacing: 10
        LoadingShape { cs: v.cs; size: 18; anchors.verticalCenter: parent.verticalCenter }
        Text { anchors.verticalCenter: parent.verticalCenter; text: "Reading from ListenBrainz…"; color: v.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
    }
    Text {
        visible: v.failure !== ""
        width: v.width
        wrapMode: Text.Wrap
        text: "Some figures could not be loaded: " + v.failure
        color: v.cs.error
        font.pixelSize: 12
    }

    // the listens of the period as one big number and as bars, each slice next to the same slice of the period before
    Rectangle {
        id: overview
        width: v.width
        height: ov.height + 48
        color: Theme.seamless ? "transparent" : v.cs.primaryContainer
        border.width: Theme.seamless ? 1 : 0
        border.color: v.cs.outlineVariant
        radius: Theme.xl
        readonly property color on: v.cs.fgPrimaryContainer
        Column {
            id: ov
            x: 24
            y: 24
            width: parent.width - 48
            spacing: 10
            Text { text: "Listens · " + (v.r.label || ""); color: Theme.alpha(overview.on, .75); font.pixelSize: Theme.body }
            Row {
                spacing: 12
                Text {
                    id: big
                    text: v.has(v.graph.total) ? Theme.fmtInt(v.graph.total) : "–"
                    color: overview.on
                    font.pixelSize: 44
                    font.weight: Font.ExtraBold
                }
                Delta {
                    id: ovDelta
                    visible: v.pct(v.graph.total, v.graph.previousTotal) !== null
                    anchors.baseline: big.baseline
                    cs: v.cs
                    change: v.pct(v.graph.total, v.graph.previousTotal) || 0
                    tint: change === 0 ? Theme.alpha(overview.on, .7) : "transparent"
                }
                Text {
                    visible: ovDelta.visible
                    anchors.baseline: big.baseline
                    text: "vs. " + Theme.fmtInt(v.graph.previousTotal || 0) + " before"
                    color: Theme.alpha(overview.on, .7)
                    font.pixelSize: 12
                }
            }
            Item {
                width: parent.width
                height: 150
                visible: v.graphBars.length > 0
                PairBars {
                    anchors.fill: parent
                    labels: v.barLabels
                    values: v.graphBars.map(b => b.count)
                    previous: v.graph.previous || null
                    tint: overview.on
                    textColor: overview.on
                    highlight: { const m = Math.max(0, ...v.graphBars.map(b => b.count)); return m > 0 ? v.graphBars.findIndex(b => b.count === m) : -1 }
                }
            }
            Row {
                visible: !!v.graph.previous
                spacing: 16
                LegendDot { dot: overview.on; tint: Theme.alpha(overview.on, .75); label: v.r.label || "" }
                LegendDot { dot: Theme.alpha(overview.on, .35); tint: Theme.alpha(overview.on, .75); label: "The period before" }
            }
            Wait { cs: v.cs; loading: v.graph.loading === true; visible: v.graphBars.length === 0; text: v.graph.error ? v.graph.error : "–"; tint: overview.on }
        }
    }

    // ── when you listen: the hours of the week ──
    Card {
        id: whenCard
        width: v.width
        cs: v.cs
        title: "When you listen"
        desc: "Listens by weekday and hour, in the time zone set on your ListenBrainz account."
        readonly property var w: v.r.week || ({})
        readonly property var cells: w.cells || []
        readonly property real peak: cells.reduce((m, row) => Math.max(m, ...row), 0)
        Column {
            width: parent.width
            spacing: 2
            Repeater {
                model: whenCard.cells.length
                delegate: Row {
                    id: hrow
                    required property int index
                    width: parent.width
                    height: 22
                    Text { width: 40; height: parent.height; verticalAlignment: Text.AlignVCenter; text: v.weekdayNames[hrow.index]; color: v.cs.fgSurfaceVariant; font.pixelSize: 11 }
                    HeatStrip {
                        width: parent.width - 40
                        cs: v.cs
                        cellH: 22
                        values: whenCard.cells[hrow.index]
                        peak: whenCard.peak
                        names: whenCard.cells[hrow.index].map((_, h) => v.weekdayFull[hrow.index] + " " + v.hourText(h))
                    }
                }
            }
            Row {
                width: parent.width
                Item { width: 40; height: 14 }
                HeatStrip {
                    width: parent.width - 40
                    cs: v.cs
                    cellH: 0
                    values: whenCard.cells.length ? whenCard.cells[0] : []
                    peak: 0
                    labels: whenCard.cells.length ? whenCard.cells[0].map((_, h) => h % 3 === 0 ? String(h) : "") : []
                }
            }
            Item { width: 1; height: 10 }
            Row {
                spacing: 36
                Stat { cs: v.cs; label: "Busiest weekday"; value: v.has(whenCard.w.busiestWeekday) ? v.weekdayFull[whenCard.w.busiestWeekday] : "–" }
                Stat { cs: v.cs; label: "Busiest hour"; value: v.has(whenCard.w.busiestHour) ? v.hourText(whenCard.w.busiestHour) : "–" }
                Stat { cs: v.cs; label: "Listens counted"; value: v.has(whenCard.w.total) ? Theme.fmtInt(whenCard.w.total) : "–" }
            }
            Wait { cs: v.cs; visible: whenCard.cells.length === 0; loading: !!(v.r.week && v.r.week.loading) }
        }
    }

    // ── genres through the day ──
    Card {
        id: genreCard
        width: v.width
        cs: v.cs
        title: "Genres through the day"
        desc: "When each of your top genres plays: darker is more, left to right from midnight."
        readonly property var list: (v.r.genres && v.r.genres.list) || []
        Column {
            width: parent.width
            spacing: 4
            Repeater {
                model: genreCard.list
                delegate: Row {
                    id: grow
                    required property var modelData
                    width: parent.width
                    height: 24
                    Text { width: 130; height: parent.height; verticalAlignment: Text.AlignVCenter; text: grow.modelData.name; elide: Text.ElideRight; color: v.cs.fgSurface; font.pixelSize: 12; font.weight: Font.Medium }
                    HeatStrip {
                        width: parent.width - 130 - 70
                        cs: v.cs
                        cellH: 22
                        tint: v.cs.tertiary
                        values: grow.modelData.hours
                        names: grow.modelData.hours.map((_, h) => grow.modelData.name + " at " + v.hourText(h))
                    }
                    Text {
                        width: 70
                        height: parent.height
                        horizontalAlignment: Text.AlignRight
                        verticalAlignment: Text.AlignVCenter
                        text: { const h = grow.modelData.hours; const m = Math.max(...h); return m > 0 ? v.hourText(h.indexOf(m)) : "" }
                        color: v.cs.fgSurfaceVariant
                        font.pixelSize: 11
                    }
                }
            }
            Wait { cs: v.cs; visible: genreCard.list.length === 0; loading: !!(v.r.genres && v.r.genres.loading) }
        }
    }

    // ── the era: when the music was released ──
    Card {
        id: eraCard
        width: v.width
        cs: v.cs
        title: "The era of your music"
        desc: "Listens by the decade the music came out in."
        readonly property var years: (v.r.era && v.r.era.years) || []
        readonly property var decades: {
            const m = {}
            for (const y of years) { const d = Math.floor(y[0] / 10) * 10; m[d] = (m[d] || 0) + y[1] }
            return Object.keys(m).map(Number).sort((a, b) => a - b).map(d => [d, m[d]])
        }
        readonly property var bestYear: years.reduce((b, y) => !b || y[1] > b[1] ? y : b, null)
        Column {
            width: parent.width
            spacing: 8
            Item {
                visible: eraCard.decades.length > 0
                width: parent.width
                height: 150
                PairBars {
                    anchors.fill: parent
                    labels: eraCard.decades.map(d => d[0] + "s")
                    values: eraCard.decades.map(d => d[1])
                    tint: v.cs.primary
                    textColor: v.cs.fgSurface
                    highlight: { const m = Math.max(0, ...eraCard.decades.map(d => d[1])); return m > 0 ? eraCard.decades.findIndex(d => d[1] === m) : -1 }
                }
            }
            Text {
                visible: !!eraCard.bestYear
                text: eraCard.bestYear ? "Most played year: <b>" + eraCard.bestYear[0] + "</b> (" + Theme.fmtInt(eraCard.bestYear[1]) + " listens)" : ""
                textFormat: Text.StyledText
                color: v.cs.fgSurfaceVariant
                font.pixelSize: Theme.body
            }
            Wait { cs: v.cs; visible: eraCard.decades.length === 0; loading: !!(v.r.era && v.r.era.loading) }
        }
    }

    // ── how the favorite artists came and went ──
    Card {
        id: evoCard
        width: v.width
        cs: v.cs
        title: "Artists over time"
        desc: "How much each of your top artists played in every part of the period."
        readonly property var units: (v.r.evolution && v.r.evolution.units) || []
        readonly property var series: (v.r.evolution && v.r.evolution.series) || []
        Column {
            width: parent.width
            spacing: 4
            Repeater {
                model: evoCard.series
                delegate: Row {
                    id: erow
                    required property var modelData
                    required property int index
                    width: parent.width
                    height: 24
                    Text { width: 150; height: parent.height; verticalAlignment: Text.AlignVCenter; text: erow.modelData.name; elide: Text.ElideRight; color: v.cs.fgSurface; font.pixelSize: 12; font.weight: Font.Medium }
                    HeatStrip {
                        width: parent.width - 150
                        cs: v.cs
                        cellH: 22
                        tint: v.cs.primary
                        values: erow.modelData.values
                        names: evoCard.units.map(u => erow.modelData.name + ", " + u)
                    }
                }
            }
            Row {
                visible: evoCard.units.length > 0
                width: parent.width
                Item { width: 150; height: 14 }
                HeatStrip {
                    width: parent.width - 150
                    cs: v.cs
                    cellH: 0
                    values: evoCard.units.map(() => 0)
                    peak: 0
                    labels: evoCard.units.map(u => evoCard.units.length > 16 ? "" : v.shortUnit(u))
                }
            }
            Wait { cs: v.cs; visible: evoCard.series.length === 0; loading: !!(v.r.evolution && v.r.evolution.loading) }
        }
    }

    // ── where the artists are from ──
    Card {
        id: mapCard
        width: v.width
        cs: v.cs
        title: "Where your artists are from"
        desc: "The countries the artists you played are from, by listens."
        readonly property var countries: (v.r.map && v.r.map.countries) || []
        readonly property real mostListens: countries.reduce((m, c) => Math.max(m, c.listens), 0)
        Column {
            width: parent.width
            Repeater {
                model: mapCard.countries
                delegate: RankBar {
                    required property var modelData
                    cs: v.cs
                    name: modelData.name
                    share: mapCard.mostListens > 0 ? modelData.listens / mapCard.mostListens : 0
                    figure: Theme.fmtInt(modelData.listens) + " · " + modelData.artists + (modelData.artists === 1 ? " artist" : " artists")
                    detail: modelData.top.join(", ")
                    tint: v.cs.secondary
                }
            }
            Wait { cs: v.cs; visible: mapCard.countries.length === 0; loading: !!(v.r.map && v.r.map.loading) }
        }
    }

    // ── ListenBrainz's own Year in Music ──
    Card {
        id: yimCard
        visible: v.has(v.r.year) && !!v.r.year.wanted
        width: v.width
        cs: v.cs
        title: visible ? "Year in Music " + v.r.year.wanted : ""
        desc: "ListenBrainz's own summary of the year."
        readonly property var d: v.r.year ? v.r.year.data : null
        Column {
            width: parent.width
            spacing: 12
            Text {
                visible: !yimCard.d && !!v.r.year && v.r.year.known === true
                width: parent.width
                wrapMode: Text.Wrap
                text: "ListenBrainz has not made a Year in Music for this year. It makes them around the new year, for years since 2021."
                color: v.cs.fgSurfaceVariant
                font.pixelSize: Theme.body
            }
            Flow {
                visible: !!yimCard.d
                width: parent.width
                spacing: 12
                readonly property real w: (width - 24) / (v.wide ? 3 : 2)
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "Listening time"; value: yimCard.d ? v.fmtSpan(yimCard.d.seconds) : null }
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "Listens"; value: yimCard.d ? Theme.fmtInt(yimCard.d.listens) : null }
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "Artists"; value: yimCard.d ? Theme.fmtInt(yimCard.d.artists) : null }
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "New artists discovered"; value: yimCard.d ? Theme.fmtInt(yimCard.d.new_artists) : null }
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "Albums"; value: yimCard.d ? Theme.fmtInt(yimCard.d.albums) : null }
                Fact { width: parent.w; cs: v.cs; color: v.cs.surfaceContainerHigh; title: "Busiest weekday"; value: yimCard.d && yimCard.d.weekday ? yimCard.d.weekday : null }
            }
            Flow {
                visible: !!yimCard.d && yimCard.d.top_genres.length > 0
                width: parent.width
                spacing: 8
                Repeater {
                    model: yimCard.d ? yimCard.d.top_genres : []
                    delegate: Rectangle {
                        required property var modelData
                        width: gt.implicitWidth + 28
                        height: 30
                        radius: 8
                        color: v.cs.secondaryContainer
                        Text { id: gt; anchors.centerIn: parent; text: modelData[0] + " · " + modelData[1].toFixed(1) + "%"; color: v.cs.fgSecondaryContainer; font.pixelSize: 12; font.weight: Font.Medium }
                    }
                }
            }
            Column {
                visible: !!yimCard.d && yimCard.d.top_artists.length > 0
                width: parent.width
                Text { text: "Top artists"; color: v.cs.fgSurfaceVariant; font.pixelSize: 12; bottomPadding: 4 }
                Repeater {
                    model: yimCard.d ? yimCard.d.top_artists : []
                    delegate: RankBar {
                        required property var modelData
                        cs: v.cs
                        name: modelData[0]
                        share: yimCard.d.top_artists[0][1] > 0 ? modelData[1] / yimCard.d.top_artists[0][1] : 0
                        figure: Theme.fmtInt(modelData[1]) + " listens"
                        tint: v.cs.tertiary
                    }
                }
            }
            Column {
                visible: !!yimCard.d && yimCard.d.top_albums.length > 0
                width: parent.width
                Text { text: "Top albums"; color: v.cs.fgSurfaceVariant; font.pixelSize: 12; bottomPadding: 4 }
                Repeater {
                    model: yimCard.d ? yimCard.d.top_albums : []
                    delegate: RankBar {
                        required property var modelData
                        cs: v.cs
                        name: modelData[0]
                        detail: modelData[1]
                        share: yimCard.d.top_albums[0][2] > 0 ? modelData[2] / yimCard.d.top_albums[0][2] : 0
                        figure: Theme.fmtInt(modelData[2]) + " listens"
                        tint: v.cs.primary
                    }
                }
            }
            Wait { cs: v.cs; visible: !yimCard.d && !(v.r.year && v.r.year.known); loading: !!(v.r.year && v.r.year.loading) }
        }
    }

    Text {
        width: v.width
        wrapMode: Text.Wrap
        text: "Everything here is calculated by ListenBrainz from your listens, so it can be a day behind. Artist and album names are matched to MusicBrainz, which is why it shows nothing for listens it could not match."
        color: v.cs.fgSurfaceVariant
        font.pixelSize: 11
        topPadding: 4
        bottomPadding: 8
    }
}

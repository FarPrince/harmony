import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The report of the period in the manner of Last.fm's year in music, as the Flutter version's: the scrobbles over the
// period against the period before, the top and new artists, albums and tracks, when you listen, the tags over time, the
// listening fingerprint, quick facts. What the Last.fm API cannot tell is left out; see the note at the bottom.
Column {
    id: v
    property QtObject cs: Theme.lib
    /// What the backend says of the report (see App::report_json).
    property var r: ({})
    readonly property bool wide: width >= 900
    readonly property var kinds: ["artists", "albums", "tracks"]
    readonly property var graphBars: r.graph && r.graph.bars ? r.graph.bars : []
    readonly property var barLabels: graphBars.map(b => barLabel(b))
    spacing: 12

    // ── words and numbers ──

    readonly property var months: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    readonly property var weekdayNames: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    readonly property var weekdayFull: ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    function has(x) { return x !== null && x !== undefined }
    function esc(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    /// "40 days, 1 hour", "5 h 12 min" or "7 min".
    function fmtSpan(seconds) {
        const s = Math.round(seconds)
        const d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60)
        const n = (x, one, many) => x + " " + (x === 1 ? one : many)
        if (d > 0) return n(d, "day", "days") + ", " + n(h, "hour", "hours")
        if (h > 0) return h + " h " + m + " min"
        return m + " min"
    }
    /// "Oct 12, 2026" for a day number (days since 1970-01-01).
    function dayText(dn) {
        const d = new Date(Date.UTC(1970, 0, 1 + dn))
        return months[d.getUTCMonth()] + " " + d.getUTCDate() + ", " + d.getUTCFullYear()
    }
    /// "5:00pm".
    function hourText(h) { return (h % 12 === 0 ? 12 : h % 12) + ":00" + (h < 12 ? "am" : "pm") }
    /// The short name of a bar of the scrobble graph, as the Charts page's.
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
    function kindColor(k) { return k === "artists" ? cs.primaryContainer : k === "albums" ? cs.tertiaryContainer : cs.secondaryContainer }
    function onKindColor(k) { return k === "artists" ? cs.fgPrimaryContainer : k === "albums" ? cs.fgTertiaryContainer : cs.fgSecondaryContainer }
    function kindName(k) { return k === "artists" ? "Artists" : k === "albums" ? "Albums" : "Tracks" }
    function one(k) { return k === "artists" ? "artist" : k === "albums" ? "album" : "track" }
    /// How much [now] is more (or less) than [before], in whole percent; null when there is nothing to compare with.
    function pct(now, before) { return !has(now) || !has(before) || before === 0 ? null : Math.round((now - before) * 100 / before) }
    /// The name of a tag on a coloured band: white on a dark colour, black on a light one.
    function onColor(c) {
        const lin = x => x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4)
        const l = 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        return (l + 0.05) * (l + 0.05) > 0.15 ? "black" : "white"
    }
    readonly property var streamColors: [cs.primary, cs.tertiary, Qt.rgba(0x34 / 255, 0xb3 / 255, 0xc9 / 255, 1), Qt.rgba(0xe0 / 255, 0x5f / 255, 0xa0 / 255, 1), Qt.rgba(0x3f / 255, 0xb2 / 255, 0x7f / 255, 1)]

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

    // ── the page ──

    // what is being read now, and what could not be
    Row {
        visible: v.r.loading === true && v.has(v.r.stage)
        spacing: 10
        LoadingShape { cs: v.cs; size: 18; anchors.verticalCenter: parent.verticalCenter }
        Text { anchors.verticalCenter: parent.verticalCenter; text: "Reading " + v.r.stage + "…"; color: v.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
    }
    Text {
        visible: !!v.r.errors && v.r.errors.length > 0
        width: v.width
        wrapMode: Text.Wrap
        text: visible ? "Some figures could not be loaded: " + v.r.errors[0] : ""
        color: v.cs.error
        font.pixelSize: 12
    }

    // the scrobbles of the period as one big number and as bars, each slice next to the same slice of the period before
    Rectangle {
        id: overview
        width: v.width
        height: ov.height + 48
        color: v.cs.primaryContainer
        radius: Theme.xl
        readonly property color on: v.cs.fgPrimaryContainer
        readonly property bool side: width - 48 >= 640
        Item {
            id: ov
            x: 24
            y: 24
            width: parent.width - 48
            height: overview.side ? Math.max(head.height, chart.height) : head.height + 18 + chart.height
            Column {
                id: head
                width: overview.side ? (ov.width - 28) * 2 / 5 : ov.width
                y: overview.side ? (ov.height - height) / 2 : 0
                Delta {
                    visible: v.has(v.r.change)
                    cs: v.cs
                    change: v.r.change || 0
                    tint: overview.on
                    label: ((v.r.change || 0) > 0 ? "+" : "") + (v.r.change || 0) + "% vs. the period before"
                }
                Item { width: 1; height: 6 }
                Wait { visible: !v.has(v.r.scrobbles); cs: v.cs; loading: v.r.loading === true; tint: overview.on }
                Text {
                    visible: v.has(v.r.scrobbles)
                    width: parent.width
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 14
                    text: Theme.fmtInt(v.r.scrobbles || 0) + " scrobbles"
                    color: overview.on
                    font.pixelSize: Theme.displaySmall
                    font.weight: Font.ExtraBold
                }
                Text {
                    visible: v.has(v.r.scrobbles)
                    text: Math.round((v.r.scrobbles || 0) / Math.max(1, v.r.days || 1)) + " a day on average"
                    color: Theme.alpha(overview.on, .7)
                    font.pixelSize: 12
                }
            }
            Column {
                id: chart
                x: overview.side ? head.width + 28 : 0
                y: overview.side ? (ov.height - height) / 2 : head.height + 18
                width: overview.side ? ov.width - head.width - 28 : ov.width
                spacing: 8
                Wait { visible: v.graphBars.length === 0; height: 120; cs: v.cs; loading: v.r.loading === true; tint: overview.on }
                Row {
                    visible: v.graphBars.length > 0 && !!v.r.graph.previous
                    anchors.right: parent.right
                    spacing: 14
                    LegendDot { dot: overview.on; tint: overview.on; label: "This period" }
                    LegendDot { dot: Theme.alpha(overview.on, .35); tint: overview.on; label: "Period before" }
                }
                PairBars {
                    visible: v.graphBars.length > 0
                    width: parent.width
                    height: 150
                    labels: v.barLabels
                    values: v.graphBars.map(b => b.count)
                    previous: v.r.graph ? v.r.graph.previous || null : null
                    tint: overview.on
                    textColor: overview.on
                }
            }
        }
    }

    // artists, albums and tracks: how many, the most played, the four after it, and how much of it was new
    Grid {
        width: v.width
        columns: v.wide ? 3 : 1
        columnSpacing: 12
        rowSpacing: 12
        Repeater {
            model: v.kinds
            delegate: Column {
                id: kc
                required property string modelData
                readonly property string k: modelData
                readonly property var f: v.r.kinds ? v.r.kinds[k] || ({}) : ({})
                readonly property var rows: f.rows || []
                readonly property var best: rows.length > 0 ? rows[0] : null
                readonly property color on: v.onKindColor(k)
                readonly property var change: v.pct(f.unique, f.previousUnique)
                width: v.wide ? (v.width - 24) / 3 : v.width
                Rectangle {
                    width: parent.width
                    height: 72
                    color: v.kindColor(kc.k)
                    radius: Theme.xl
                    Column {
                        x: 18
                        width: parent.width - 36 - (spark.visible ? spark.width + 8 : 0)
                        anchors.verticalCenter: parent.verticalCenter
                        Text { text: v.kindName(kc.k); color: kc.on; font.pixelSize: Theme.body; font.weight: Font.DemiBold }
                        Item {
                            visible: !v.has(kc.f.unique)
                            width: 24
                            height: 30
                            LoadingShape { visible: v.r.loading === true; anchors.verticalCenter: parent.verticalCenter; cs: v.cs; size: 24 }
                            Text { visible: v.r.loading !== true; anchors.verticalCenter: parent.verticalCenter; text: "–"; color: kc.on }
                        }
                        Row {
                            visible: v.has(kc.f.unique)
                            width: parent.width
                            spacing: 10
                            Text {
                                id: kn
                                width: Math.min(implicitWidth, parent.width - (kd.visible ? kd.width + 10 : 0))
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: 12
                                text: Theme.fmtInt(kc.f.unique || 0)
                                color: kc.on
                                font.pixelSize: 28
                                font.weight: Font.ExtraBold
                            }
                            Delta {
                                id: kd
                                visible: kc.change !== null
                                anchors.baseline: kn.baseline
                                anchors.baselineOffset: -2
                                cs: v.cs
                                change: kc.change || 0
                                tint: kc.on
                            }
                        }
                    }
                    // the plays of the most played as little bars, the most played first
                    Row {
                        id: spark
                        visible: !!kc.f.spark && kc.f.spark.length > 0
                        readonly property int peak: Math.max(0, ...(kc.f.spark || []))
                        anchors.right: parent.right
                        anchors.rightMargin: 18
                        anchors.verticalCenter: parent.verticalCenter
                        height: 40
                        spacing: 2
                        Repeater {
                            model: kc.f.spark || []
                            delegate: Rectangle {
                                required property int modelData
                                anchors.bottom: parent.bottom
                                width: 3
                                height: spark.peak === 0 ? 3 : Math.max(3, modelData / spark.peak * 40)
                                color: Theme.alpha(kc.on, .8)
                            }
                        }
                    }
                }
                // the most played
                Item {
                    visible: kc.best !== null
                    width: parent.width
                    height: visible ? 14 + 88 + 4 : 0
                    FmPicture {
                        x: 4
                        y: 14 + 6
                        cs: v.cs
                        size: 76
                        kind: v.one(kc.k)
                        name: kc.best ? kc.best.name : ""
                        track: kc.best && v.has(kc.best.track) ? kc.best.track : -1
                        url: kc.best ? kc.best.image || "" : ""
                    }
                    Column {
                        x: 4 + 76 + 14
                        y: 14
                        width: parent.width - x - 4
                        height: 88
                        Item { width: 1; height: (88 - topCol.height) / 2 }
                        Column {
                            id: topCol
                            width: parent.width
                            Rectangle {
                                width: badge.implicitWidth + 16
                                height: badge.implicitHeight + 6
                                radius: Theme.sm
                                color: v.kindColor(kc.k)
                                Text {
                                    id: badge
                                    anchors.centerIn: parent
                                    text: "Top " + v.one(kc.k)
                                    color: kc.on
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }
                            }
                            Item { width: 1; height: 6 }
                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: kc.best ? "#1 " + kc.best.name : ""
                                color: v.cs.fgSurface
                                font.pixelSize: Theme.titleMedium
                                font.weight: Font.Medium
                            }
                            Text {
                                visible: !!kc.best && (kc.best.artist || "") !== ""
                                width: parent.width
                                elide: Text.ElideRight
                                text: kc.best ? kc.best.artist || "" : ""
                                color: v.cs.fgSurfaceVariant
                                font.pixelSize: 12
                            }
                            Text {
                                text: kc.best ? Theme.fmtInt(kc.best.playcount) + " scrobbles" : ""
                                color: v.cs.fgSurfaceVariant
                                font.pixelSize: 12
                            }
                        }
                    }
                }
                // the four after it
                Repeater {
                    model: kc.rows.slice(1, 5)
                    delegate: Row {
                        required property var modelData
                        x: 4
                        width: kc.width - 8
                        height: 28
                        Text { width: 26; anchors.verticalCenter: parent.verticalCenter; text: "#" + modelData.rank; color: v.cs.fgSurfaceVariant; font.pixelSize: 12 }
                        Text {
                            width: parent.width - 26 - 8 - pc.width
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            text: modelData.name
                            color: v.cs.fgSurface
                            font.pixelSize: Theme.body
                        }
                        Item { width: 8; height: 1 }
                        Text { id: pc; anchors.verticalCenter: parent.verticalCenter; text: Theme.fmtInt(modelData.playcount); color: v.cs.fgSurfaceVariant; font.pixelSize: 12 }
                    }
                }
                // how much was new
                Item { visible: newCard.visible; width: 1; height: 10 }
                Rectangle {
                    id: newCard
                    visible: v.has(kc.f.fresh) && v.has(kc.f.unique) && kc.f.unique > 0
                    width: parent.width
                    height: nc.implicitHeight + 28
                    color: v.cs.surfaceContainer
                    radius: Theme.xl
                    Column {
                        id: nc
                        x: 18
                        y: 14
                        width: parent.width - 36
                        Text { text: "New " + v.kindName(kc.k).toLowerCase(); color: v.cs.fgSurfaceVariant; font.pixelSize: Theme.body; font.weight: Font.DemiBold }
                        Row {
                            spacing: 10
                            Text {
                                id: np
                                text: newCard.visible ? Math.round(kc.f.fresh * 100 / kc.f.unique) + "%" : ""
                                color: v.cs.fgSurface
                                font.pixelSize: 28
                                font.weight: Font.ExtraBold
                            }
                            Text {
                                anchors.baseline: np.baseline
                                text: newCard.visible ? Theme.fmtInt(kc.f.fresh) + " of " + Theme.fmtInt(kc.f.unique) : ""
                                color: v.cs.fgSurfaceVariant
                                font.pixelSize: 12
                            }
                        }
                        Item { visible: !!kc.f.topNew; width: 1; height: 10 }
                        Row {
                            visible: !!kc.f.topNew
                            width: parent.width
                            spacing: 10
                            FmPicture {
                                anchors.verticalCenter: parent.verticalCenter
                                cs: v.cs
                                size: 38
                                kind: v.one(kc.k)
                                name: kc.f.topNew ? kc.f.topNew.name : ""
                                track: kc.f.topNew && v.has(kc.f.topNew.track) ? kc.f.topNew.track : -1
                                url: kc.f.topNew ? kc.f.topNew.image || "" : ""
                            }
                            Column {
                                width: parent.width - 48
                                anchors.verticalCenter: parent.verticalCenter
                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    text: kc.f.topNew ? "Top new: " + kc.f.topNew.name : ""
                                    color: v.cs.fgSurface
                                    font.pixelSize: Theme.body
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    text: kc.f.topNew ? Theme.fmtInt(kc.f.topNew.playcount) + " scrobbles" : ""
                                    color: v.cs.fgSurfaceVariant
                                    font.pixelSize: 12
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // did you know
    Rectangle {
        visible: !!v.r.first || v.has(v.r.word)
        width: v.width
        height: dyk.implicitHeight + 36
        color: v.cs.surfaceContainerHigh
        radius: Theme.xl
        Icon { x: 18; y: 18; icon: Icons.lightbulbOutline; size: 24; color: v.cs.primary }
        Column {
            id: dyk
            x: 18 + 24 + 14
            y: 18
            width: parent.width - x - 18
            spacing: 4
            Text { text: "Did you know?"; color: v.cs.fgSurface; font.pixelSize: Theme.titleSmall; font.weight: Font.Medium }
            Text {
                visible: !!v.r.first
                width: parent.width
                wrapMode: Text.Wrap
                textFormat: Text.StyledText
                text: v.r.first ? "The first track you scrobbled in this period was <b>" + v.esc(v.r.first.title) + "</b> by <b>" + v.esc(v.r.first.artist) + "</b>." : ""
                color: v.cs.fgSurface
                font.pixelSize: Theme.body
            }
            Text {
                visible: v.has(v.r.word)
                width: parent.width
                topPadding: 2
                wrapMode: Text.Wrap
                textFormat: Text.StyledText
                text: visible ? "You listened to <b>" + Theme.fmtInt(v.r.wordCount || 0) + "</b> tracks with the word \"<b>" + v.esc(v.r.word) + "</b>\" in the title." : ""
                color: v.cs.fgSurface
                font.pixelSize: Theme.body
            }
        }
    }

    // reading every scrobble: how far that is, or the way to start it
    Column {
        x: 4
        width: v.width - 8
        spacing: 6
        Column {
            visible: v.r.scanning === true
            width: parent.width
            spacing: 6
            Text { text: "Reading scrobbles… " + (v.r.scanDone || 0) + "/" + (v.r.scanPages || 0) + " requests"; color: v.cs.fgSurface; font.pixelSize: Theme.body }
            Rectangle {
                width: parent.width
                height: 4
                radius: 2
                color: v.cs.surfaceContainerHighest
                Rectangle {
                    width: !v.r.scanPages ? parent.width * .3 : parent.width * Math.min(1, (v.r.scanDone || 0) / v.r.scanPages)
                    height: 4
                    radius: 2
                    color: v.cs.primary
                    Behavior on width { NumberAnimation { duration: 200 } }
                }
            }
            PillButton {
                anchors.right: parent.right
                cs: v.cs
                kind: "text"
                text: "Cancel"
                h: 36
                onClicked: Backend.reportCancelScan()
            }
        }
        Row {
            visible: v.r.scanning !== true
            width: parent.width
            spacing: 12
            Text {
                width: parent.width - 12 - scanBtn.width
                anchors.verticalCenter: parent.verticalCenter
                wrapMode: Text.Wrap
                text: v.has(v.r.scanAt) ? "Last read: " + v.r.scanAt
                    : !v.has(v.r.pages) ? "Waiting for the scrobble count…"
                    : "The weekday and clock charts, streaks and the daily grid need every scrobble of this period and of the one before: about " + v.r.pages + " requests."
                color: v.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
            PillButton {
                id: scanBtn
                anchors.verticalCenter: parent.verticalCenter
                cs: v.cs
                readonly property bool again: v.has(v.r.scanAt)
                kind: again ? "text" : "tonal"
                text: again ? "Read again" : "Read the scrobbles"
                enabled_: (v.r.scrobbles || 0) > 0 && (again || v.has(v.r.pages))
                onClicked: if (enabled_) Backend.reportScan()
            }
        }
        Text {
            visible: v.has(v.r.scanError)
            width: parent.width
            wrapMode: Text.Wrap
            text: v.r.scanError || ""
            color: v.cs.error
            font.pixelSize: 12
        }
    }

    // when you listen: the weekdays and the hours
    Grid {
        width: v.width
        columns: v.wide ? 2 : 1
        columnSpacing: 12
        rowSpacing: 12
        Card {
            id: weekly
            width: v.wide ? (v.width - 12) / 2 : v.width
            cs: v.cs
            title: "Weekly scrobbles"
            desc: "Scrobbles on each weekday, against the period before."
            readonly property var scan: v.r.scan || null
            readonly property var day: scan ? scan.busiestWeekday : null
            Wait { visible: !weekly.scan; cs: v.cs; loading: v.r.scanning === true }
            Column {
                visible: !!weekly.scan
                width: parent.width
                PairBars {
                    width: parent.width
                    height: 170
                    labels: v.weekdayNames
                    values: weekly.scan ? weekly.scan.weekdays : []
                    previous: weekly.scan ? weekly.scan.prevWeekdays || null : null
                    tint: v.cs.primary
                    textColor: v.cs.fgSurface
                    highlight: v.has(weekly.day) ? weekly.day : -1
                }
                Item { visible: v.has(weekly.day); width: 1; height: 14 }
                Flow {
                    visible: v.has(weekly.day)
                    width: parent.width
                    spacing: 36
                    Stat { cs: v.cs; label: "Busiest day"; value: v.has(weekly.day) ? v.weekdayFull[weekly.day] : "" }
                    Stat { cs: v.cs; label: "Scrobbles in busiest day"; value: v.has(weekly.day) ? Theme.fmtInt(weekly.scan.weekdays[weekly.day]) : "" }
                }
            }
        }
        Card {
            id: clock
            width: v.wide ? (v.width - 12) / 2 : v.width
            cs: v.cs
            title: "Listening clock"
            desc: "Scrobbles by hour of the day; the longest bar is your busiest hour."
            readonly property var scan: v.r.scan || null
            readonly property var hour: scan ? scan.busiestHour : null
            Wait { visible: !clock.scan; cs: v.cs; loading: v.r.scanning === true }
            Row {
                visible: !!clock.scan
                width: parent.width
                spacing: 24
                // 24 wedges round a hollow centre, one for each hour with midnight at the top; the further a wedge
                // reaches out, the more scrobbles that hour had
                Canvas {
                    id: dial
                    readonly property var values: clock.scan ? clock.scan.hours : []
                    width: Math.min(170, parent.width * .5)
                    height: width
                    onValuesChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    Connections { target: v.cs; function onPrimaryChanged() { dial.requestPaint() } }
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const c = width / 2, r = width / 2, inner = r * .32
                        const peak = Math.max(0, ...values)
                        const step = 2 * Math.PI / 24
                        const wedge = (outer, a, sweep) => {
                            ctx.beginPath()
                            ctx.arc(c, c, outer, a, a + sweep, false)
                            ctx.arc(c, c, inner, a + sweep, a, true)
                            ctx.closePath()
                            ctx.fill()
                        }
                        for (let h = 0; h < 24; h++) {
                            const a = -Math.PI / 2 + h * step + .015
                            ctx.fillStyle = Theme.alpha(v.cs.surfaceContainerHighest, .5)
                            wedge(r, a, step - .03)
                            const n = h < values.length ? values[h] : 0
                            if (n <= 0 || peak === 0) continue
                            const t = n / peak
                            ctx.fillStyle = Theme.mix(Theme.alpha(v.cs.primary, .4), v.cs.primary, t)
                            wedge(inner + (r - inner) * Math.max(.06, t), a, step - .03)
                        }
                        ctx.fillStyle = v.cs.fgSurfaceVariant
                        ctx.font = "10px sans-serif"
                        ctx.textAlign = "center"
                        ctx.textBaseline = "middle"
                        for (const [h, label] of [[0, "00"], [6, "06"], [12, "12"], [18, "18"]]) {
                            const ang = -Math.PI / 2 + h * step
                            ctx.fillText(label, c + Math.cos(ang) * inner * .62, c + Math.sin(ang) * inner * .62)
                        }
                    }
                }
                Column {
                    visible: v.has(clock.hour)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 14
                    Stat { cs: v.cs; label: "Busiest hour"; value: v.has(clock.hour) ? v.hourText(clock.hour) : "" }
                    Stat { cs: v.cs; label: "Scrobbles in busiest hour"; value: v.has(clock.hour) ? Theme.fmtInt(clock.scan.hours[clock.hour]) : "" }
                }
            }
        }
    }

    // the tags over time: a stream graph
    Card {
        id: tagsCard
        width: v.width
        cs: v.cs
        title: "Top tags"
        desc: "The tags of the artists you played, by weight, over the period."
        readonly property var series: v.r.tags || null
        Wait { visible: !tagsCard.series; cs: v.cs; loading: v.r.loading === true; text: "No tags to draw yet." }
        Column {
            visible: !!tagsCard.series
            width: parent.width
            spacing: 10
            Canvas {
                id: stream
                readonly property var series: tagsCard.series
                width: parent.width
                height: 230
                onSeriesChanged: requestPaint()
                onWidthChanged: requestPaint()
                Connections { target: v.cs; function onPrimaryChanged() { stream.requestPaint() } }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const s = series
                    if (!s || s.names.length === 0) return
                    const n = v.graphBars.length
                    if (n === 0) return
                    // the bands stacked round a middle line (the first tag on top), thicker where the tag weighed more;
                    // the slices spread from edge to edge, one slice alone drawn across the middle two thirds
                    const plotH = height - 20, mid = plotH / 2
                    const xs = n <= 1 ? [width * .15, width * .85] : Array.from({ length: n }, (_, i) => width * i / (n - 1))
                    const cols = xs.map((_, i) => s.values.map(w => w.length === 0 ? 0 : w[n <= 1 ? 0 : i]))
                    const totals = cols.map(c => c.reduce((a, b) => a + b, 0))
                    const peak = Math.max(0, ...totals)
                    const scale = peak <= 0 ? 0 : (plotH - 6) / peak
                    if (scale === 0) return
                    const top = (k, i) => { let y = mid - totals[i] * scale / 2; for (let j = 0; j < k; j++) y += cols[i][j] * scale; return y }
                    const bottom = (k, i) => top(k, i) + cols[i][k] * scale
                    const colors = v.streamColors
                    for (let k = 0; k < s.names.length; k++) {
                        ctx.beginPath()
                        ctx.moveTo(xs[0], top(k, 0))
                        for (let i = 1; i < xs.length; i++) {
                            const cx = (xs[i - 1] + xs[i]) / 2
                            ctx.bezierCurveTo(cx, top(k, i - 1), cx, top(k, i), xs[i], top(k, i))
                        }
                        ctx.lineTo(xs[xs.length - 1], bottom(k, xs.length - 1))
                        for (let i = xs.length - 1; i > 0; i--) {
                            const cx = (xs[i - 1] + xs[i]) / 2
                            ctx.bezierCurveTo(cx, bottom(k, i), cx, bottom(k, i - 1), xs[i - 1], bottom(k, i - 1))
                        }
                        ctx.closePath()
                        ctx.fillStyle = Theme.alpha(colors[k % colors.length], .92)
                        ctx.fill()
                    }
                    // the name of a tag on its widest place, if it fits there
                    ctx.font = "bold 11px sans-serif"
                    ctx.textBaseline = "middle"
                    ctx.textAlign = "left"
                    for (let k = 0; k < s.names.length; k++) {
                        let at = 0
                        for (let i = 1; i < xs.length; i++) if (cols[i][k] > cols[at][k]) at = i
                        if (cols[at][k] * scale < 14) continue
                        let name = s.names[k]
                        const room = width / 4
                        if (ctx.measureText(name).width > room) {
                            while (name.length > 1 && ctx.measureText(name + "…").width > room) name = name.slice(0, -1)
                            name += "…"
                        }
                        const tw = ctx.measureText(name).width
                        const low = xs[0] + 4
                        const x = Math.min(Math.max(xs[at] - tw / 2, low), Math.max(low, xs[xs.length - 1] - tw - 4))
                        ctx.fillStyle = v.onColor(colors[k % colors.length])
                        ctx.fillText(name, x, (top(k, at) + bottom(k, at)) / 2)
                    }
                    // what each slice is
                    ctx.font = "11px sans-serif"
                    ctx.fillStyle = v.cs.fgSurfaceVariant
                    ctx.textBaseline = "bottom"
                    let lastRight = -1e9
                    for (let i = 0; i < v.barLabels.length && n > 1; i++) {
                        const tw = ctx.measureText(v.barLabels[i]).width
                        const x = Math.min(Math.max(xs[i] - tw / 2, 0), width - tw)
                        if (x < lastRight + 8) continue
                        ctx.fillText(v.barLabels[i], x, height - 2)
                        lastRight = x + tw
                    }
                }
            }
            Flow {
                width: parent.width
                spacing: 16
                Repeater {
                    model: tagsCard.series ? tagsCard.series.names : []
                    delegate: LegendDot {
                        required property string modelData
                        required property int index
                        dot: v.streamColors[index % v.streamColors.length]
                        tint: v.cs.fgSurface
                        label: modelData
                    }
                }
            }
        }
    }

    // how many of each, and the listening fingerprint
    Grid {
        width: v.width
        columns: v.wide ? 2 : 1
        columnSpacing: 12
        rowSpacing: 12
        Card {
            width: v.wide ? (v.width - 12) * 2 / 5 : v.width
            cs: v.cs
            title: "Music ratio"
            Column {
                width: parent.width
                Repeater {
                    model: ["tracks", "albums", "artists"]
                    delegate: Column {
                        required property string modelData
                        readonly property var f: v.r.ratio ? v.r.ratio[modelData] || ({}) : ({})
                        bottomPadding: 12
                        Text { text: v.kindName(modelData); color: v.cs.fgSurfaceVariant; font.pixelSize: 12 }
                        Text {
                            text: v.has(parent.f.unique) ? Theme.fmtInt(parent.f.unique) : "–"
                            color: v.cs.fgSurface
                            font.pixelSize: Theme.headlineSmall
                            font.weight: Font.ExtraBold
                        }
                        Text {
                            visible: v.has(parent.f.previousUnique)
                            text: "vs. " + Theme.fmtInt(parent.f.previousUnique || 0) + " before"
                            color: v.cs.fgSurfaceVariant
                            font.pixelSize: 12
                        }
                    }
                }
            }
        }
        Card {
            id: fpCard
            width: v.wide ? (v.width - 12) * 3 / 5 : v.width
            cs: v.cs
            title: "Listening fingerprint"
            readonly property var values: v.r.fingerprint || [null, null, null, null, null]
            readonly property var ids: ["consistency", "discovery", "variance", "concentration", "replay"]
            readonly property var labels: ["Consistency", "Discovery rate", "Variance", "Concentration", "Replay rate"]
            readonly property var descs: [
                "How regular your habits are: the share of days with scrobbles.",
                "How much new music you played: the share of artists you had never played before.",
                "How varied your tags are: the share of the tag weight that is not on your top tag.",
                "How much of your listening went to favorites: the share of scrobbles by your ten top artists.",
                "How often you came back to songs: the share of scrobbles that repeated a track."
            ]
            readonly property bool side: width - 40 >= 600
            Item {
                width: parent.width
                height: fpCard.side ? Math.max(radar.height, fpList.height) : radar.height + 8 + fpList.height
                // five axes from the middle, the first at the top and clockwise; a value is how far along its axis the
                // shape reaches
                Canvas {
                    id: radar
                    readonly property var values: fpCard.values
                    x: fpCard.side ? 0 : (parent.width - width) / 2
                    width: Math.min(330, parent.width)
                    height: 240
                    onValuesChanged: requestPaint()
                    onWidthChanged: requestPaint()
                    Connections { target: v.cs; function onPrimaryChanged() { radar.requestPaint() } }
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        const n = values.length, cx = width / 2, cy = height / 2
                        const r = Math.min(width / 2 - 64, height / 2 - 30)
                        const at = (i, t) => { const a = -Math.PI / 2 + i * 2 * Math.PI / n; return [cx + Math.cos(a) * r * t, cy + Math.sin(a) * r * t] }
                        const clamp = x => Math.max(0, Math.min(1, x || 0))
                        ctx.strokeStyle = v.cs.outlineVariant
                        ctx.lineWidth = 1
                        for (const ring of [.25, .5, .75, 1]) {
                            ctx.beginPath()
                            for (let i = 0; i < n; i++) { const p = at(i, ring); i === 0 ? ctx.moveTo(p[0], p[1]) : ctx.lineTo(p[0], p[1]) }
                            ctx.closePath()
                            ctx.stroke()
                        }
                        for (let i = 0; i < n; i++) { const p = at(i, 1); ctx.beginPath(); ctx.moveTo(cx, cy); ctx.lineTo(p[0], p[1]); ctx.stroke() }
                        ctx.beginPath()
                        for (let i = 0; i < n; i++) { const p = at(i, clamp(values[i])); i === 0 ? ctx.moveTo(p[0], p[1]) : ctx.lineTo(p[0], p[1]) }
                        ctx.closePath()
                        ctx.fillStyle = Theme.alpha(v.cs.primary, .28)
                        ctx.fill()
                        ctx.strokeStyle = v.cs.primary
                        ctx.lineWidth = 2
                        ctx.stroke()
                        ctx.font = "11px sans-serif"
                        ctx.textBaseline = "middle"
                        ctx.textAlign = "left"
                        for (let i = 0; i < n; i++) {
                            if (values[i] === null || values[i] === undefined) continue
                            const p = at(i, clamp(values[i]))
                            ctx.fillStyle = v.cs.primary
                            ctx.beginPath()
                            ctx.arc(p[0], p[1], 3.5, 0, 2 * Math.PI)
                            ctx.fill()
                            // a label sits outside its vertex: left of it on the left side, right on the right, centred
                            // above or below it
                            const e = at(i, 1), ang = -Math.PI / 2 + i * 2 * Math.PI / n
                            const dx = Math.cos(ang), dy = Math.sin(ang)
                            const tw = ctx.measureText(fpCard.labels[i]).width
                            const x = dx < -.3 ? e[0] + dx * 10 - tw : dx > .3 ? e[0] + dx * 10 : e[0] - tw / 2
                            ctx.fillStyle = v.cs.fgSurfaceVariant
                            ctx.fillText(fpCard.labels[i], Math.max(0, Math.min(width - tw, x)), e[1] + dy * 12)
                        }
                    }
                }
                Column {
                    id: fpList
                    x: fpCard.side ? radar.width + 20 : 0
                    y: fpCard.side ? 0 : radar.height + 8
                    width: parent.width - x
                    Repeater {
                        model: 5
                        delegate: Column {
                            required property int index
                            width: fpList.width
                            topPadding: 5
                            bottomPadding: 5
                            Item {
                                width: parent.width
                                height: fl.height
                                Text { id: fl; width: parent.width - fpv.width - 8; elide: Text.ElideRight; text: fpCard.labels[index]; color: v.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.DemiBold }
                                Text {
                                    id: fpv
                                    anchors.right: parent.right
                                    text: v.has(fpCard.values[index]) ? Math.round(fpCard.values[index] * 100) + "%" : "–"
                                    color: v.cs.primary
                                    font.pixelSize: Theme.body
                                    font.weight: Font.ExtraBold
                                }
                            }
                            Text { width: parent.width; wrapMode: Text.Wrap; text: fpCard.descs[index]; color: v.cs.fgSurfaceVariant; font.pixelSize: 11 }
                        }
                    }
                    Text {
                        width: parent.width
                        topPadding: 6
                        wrapMode: Text.Wrap
                        text: "Last.fm does not publish how it counts these, and its global average is not in the API: these are plain definitions, written under each."
                        color: v.cs.fgSurfaceVariant
                        font.pixelSize: 11
                    }
                }
            }
        }
    }

    // quick facts
    Column {
        id: facts
        width: v.width
        readonly property var f: v.r.facts || ({})
        readonly property int cols: width >= 900 ? 3 : width >= 520 ? 2 : 1
        readonly property real tileW: (width - 12 * (cols - 1)) / cols
        Text {
            leftPadding: 4
            topPadding: 4
            bottomPadding: 10
            text: "Quick facts"
            color: v.cs.fgSurface
            font.pixelSize: Theme.titleMedium
            font.weight: Font.Medium
        }
        Flow {
            width: parent.width
            spacing: 12
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "listening"
                title: "Listening time"
                value: v.has(facts.f.listening) ? v.fmtSpan(facts.f.listening) : null
                change: v.has(facts.f.listening) && v.has(facts.f.prevListening) ? v.pct(Math.round(facts.f.listening), Math.round(facts.f.prevListening)) : null
                note: v.has(facts.f.prevListening) ? "vs. " + v.fmtSpan(facts.f.prevListening) : ""
                hint: "An estimate: scrobbles times the average length of your top tracks."
            }
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "avg"
                title: "Average scrobbles"
                value: v.has(facts.f.perDay) ? String(facts.f.perDay) : null
                unit: "/day"
                change: v.pct(facts.f.perDay, facts.f.prevPerDay)
                note: v.has(facts.f.prevPerDay) ? "vs. " + facts.f.prevPerDay : ""
            }
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "streak"
                title: "Longest streak"
                value: v.has(facts.f.streak) ? String(facts.f.streak) : null
                unit: "days in a row"
                change: v.has(facts.f.streak) && v.has(facts.f.prevStreak) ? facts.f.streak - facts.f.prevStreak : null
                changeIsCount: true
                note: v.has(facts.f.prevStreak) ? "vs. " + facts.f.prevStreak : ""
            }
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "bestday"
                title: "Scrobbles in most active day"
                value: facts.f.bestDay ? Theme.fmtInt(facts.f.bestDay[1]) : null
                unit: facts.f.bestDay ? v.dayText(facts.f.bestDay[0]) : ""
                change: facts.f.bestDay && v.has(facts.f.prevBestDay) ? facts.f.bestDay[1] - facts.f.prevBestDay : null
                changeIsCount: true
                note: v.has(facts.f.prevBestDay) ? "vs. " + Theme.fmtInt(facts.f.prevBestDay) : ""
            }
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "loved"
                title: "Loved tracks"
                value: v.has(facts.f.loved) ? Theme.fmtInt(facts.f.loved) : null
                change: v.has(facts.f.loved) && v.has(facts.f.prevLoved) ? facts.f.loved - facts.f.prevLoved : null
                changeIsCount: true
                note: v.has(facts.f.prevLoved) ? "vs. " + Theme.fmtInt(facts.f.prevLoved) : ""
            }
            Fact {
                width: facts.tileW
                cs: v.cs
                factId: "active"
                title: "Days with scrobbles"
                value: v.has(facts.f.active) ? Theme.fmtInt(facts.f.active) : null
                unit: "of " + Theme.fmtInt(v.r.calendarDays || 0) + " days"
                change: v.has(facts.f.active) && v.has(facts.f.prevActive) ? facts.f.active - facts.f.prevActive : null
                changeIsCount: true
                note: v.has(facts.f.prevActive) ? "vs. " + Theme.fmtInt(facts.f.prevActive) : ""
            }
        }
    }

    // day by day: the days of the period as small squares, a column to a week, darker the more scrobbles that day had
    Card {
        id: daily
        visible: !!v.r.heat
        width: v.width
        cs: v.cs
        title: "Daily scrobbles"
        desc: "Every day of the period, darker the more scrobbles it had."
        readonly property var heat: v.r.heat || ({ a: 0, b: -1, lead: 0, counts: [] })
        readonly property int weeks: Math.ceil((heat.counts.length + heat.lead) / 7)
        readonly property int peak: Math.max(0, ...heat.counts)
        Flickable {
            id: heatFlick
            width: parent.width
            height: 7 * 14
            contentWidth: daily.weeks * 14
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded; height: 6 }
            Row {
                Repeater {
                    model: daily.weeks
                    delegate: Column {
                        id: week
                        required property int index
                        // a margin of 1 all round each day, as the Flutter grid's
                        width: 14
                        topPadding: 1
                        leftPadding: 1
                        spacing: 2
                        Repeater {
                            model: 7
                            delegate: Rectangle {
                                required property int index
                                readonly property int i: week.index * 7 + index - daily.heat.lead
                                readonly property bool inRange: i >= 0 && i < daily.heat.counts.length
                                readonly property int n: inRange ? daily.heat.counts[i] : 0
                                width: 12
                                height: 12
                                radius: 2
                                color: !inRange ? "transparent"
                                    : n === 0 ? v.cs.surfaceContainerHighest
                                    : Theme.mix(Theme.alpha(v.cs.primary, .3), v.cs.primary, daily.peak === 0 ? 0 : n / daily.peak)
                            }
                        }
                    }
                }
            }
            MouseArea {
                id: heatHover
                width: heatFlick.contentWidth
                height: heatFlick.height
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                readonly property int i: Math.floor(mouseX / 14) * 7 + Math.floor(mouseY / 14) - daily.heat.lead
                readonly property bool inRange: containsMouse && i >= 0 && i < daily.heat.counts.length
                ToolTip.visible: inRange
                ToolTip.delay: 200
                ToolTip.text: inRange ? v.dayText(daily.heat.a + i) + ": " + Theme.fmtInt(daily.heat.counts[i]) : ""
            }
        }
    }

    Text {
        x: 8
        width: v.width - 16
        topPadding: 4
        wrapMode: Text.Wrap
        text: "Not in the Last.fm API, so not here: the artist map, music by decade (it has no release dates or countries), events, the mainstream score and Last.fm's own global averages."
        color: v.cs.fgSurfaceVariant
        font.pixelSize: 12
    }
}

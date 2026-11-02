import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The Charts page, as the Flutter version's: your top tracks, albums and artists on Last.fm for a period or a range of
// days, side by side or one on the whole page, how far each moved since the period before, the scrobbles over the
// period as bars, and the tags of the music you played most.
Flickable {
    id: page
    property QtObject cs: Theme.lib
    clip: true
    contentHeight: col.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    WheelScroll { flick: page }
    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8 }

    /// What the backend says now (see App::charts_json), and the rows of each chart (only replaced when they change,
    /// so the lists are not built again for every step of a load).
    property var st: ({})
    property var rowsOf: ({ tracks: [], albums: [], artists: [] })
    property var seen: ({})
    /// What the content and the graph and tags show: the same, held while the old content fades out.
    property var view: ({})
    property var viewRows: ({ tracks: [], albums: [], artists: [] })
    property var oview: ({})
    /// The view changes because a chart's card grew or shrank (the content is swapped at once), and the card coming back.
    property bool quick: false
    property string returning: ""

    readonly property bool connected: st.connected === true
    readonly property string spanKey: st.period === "custom" ? "custom:" + st.from + ":" + st.to : (st.period || "")
    readonly property real cardH: Math.max(380, Math.min(640, (page.Window.height || 800) - 260))
    readonly property var periods: [["week", "1 week"], ["month", "1 month"], ["quarter", "3 months"], ["half", "6 months"],
                                    ["year", "1 year"], ["overall", "Overall"]]

    function refresh() {
        const s = JSON.parse(Backend.chartsJson())
        const r = Object.assign({}, rowsOf)
        let changed = false
        for (const k of ["tracks", "albums", "artists"]) {
            const rows = s.kinds && s.kinds[k] ? s.kinds[k].rows : []
            const j = JSON.stringify(rows)
            if (seen[k] !== j) { seen[k] = j; r[k] = rows; changed = true }
        }
        if (changed) rowsOf = r
        st = s
        if (contentFade.settled) { view = st; viewRows = rowsOf }
        if (overviewFade.settled) oview = st
    }
    Component.onCompleted: { Backend.chartsLoad(false); refresh() }
    Connections {
        target: Backend
        function onChartsRevChanged() { page.refresh() }
        function onRevChanged() { page.refresh() }
        function onLastfmChanged() { Backend.chartsLoad(false); page.refresh() }
    }
    FadeThrough {
        id: contentFade
        target: content
        key: page.connected ? (page.st.mode || "") + ":" + page.spanKey : ""
        instant: page.quick
        onSwap: { page.view = page.st; page.viewRows = page.rowsOf; page.quick = false }
    }
    FadeThrough {
        id: overviewFade
        target: overview
        key: !page.connected ? "" : page.st.mode === "report" ? "none" : page.spanKey
        onSwap: page.oview = page.st
    }

    function select(mode, period, quick) {
        page.quick = quick === true
        Backend.chartsSelect(mode, period)
    }
    function details(kind, row) {
        Nav.fmDetails(kind === "artists" ? row.name : row.artist, kind === "tracks" ? row.name : "", kind === "albums" ? row.name : "")
    }
    /// Opens what the library has for a row (a track plays with the chart's other tracks after it), else the details.
    function openRow(kind, row, rows) {
        const has = r => r.track !== undefined && r.track !== null
        if (kind === "tracks" && has(row)) {
            const ids = []
            for (const r of rows) if (has(r) && ids.indexOf(r.track) < 0) ids.push(r.track)
            Nav.act("playFrom", JSON.stringify(ids), ids.indexOf(row.track))
        } else if (kind === "albums" && row.album) Nav.go("album", row.album)
        else if (kind === "artists" && row.libArtist) Nav.go("artist", row.libArtist)
        else details(kind, row)
    }
    /// What a chart's header adds on the whole page.
    function tail(data) {
        if (!data || data.compared !== true) return ""
        const p = periods.find(x => x[0] === view.period)
        return "Arrows show how far an entry moved since " + (view.period === "custom" || !p ? "the period before" : "the " + p[1] + " before") + "."
    }
    readonly property var monthAbbr: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    function fmtRange(a, b) {
        const p = s => s.split("-").map(Number)
        const [ay, am, ad] = p(a), [by, bm, bd] = p(b)
        const d = (m, x) => monthAbbr[m - 1] + " " + x
        return ay === by ? d(am, ad) + " – " + d(bm, bd) + ", " + by : d(am, ad) + ", " + ay + " – " + d(bm, bd) + ", " + by
    }
    function pickRange() {
        const reg = page.st.registered
        rangeComp.createObject(page, {
            cs: page.cs,
            from: page.st.from || "",
            to: page.st.to || "",
            first: reg ? (t => new Date(t.getFullYear(), t.getMonth(), t.getDate()))(new Date(reg * 1000)) : new Date(2002, 2, 1)
        }).open()
    }
    Component { id: rangeComp; DateRangeDialog { onPicked: (a, b) => Backend.chartsCustom(a, b) } }

    EmptyState {
        visible: !page.connected
        width: page.width
        height: page.height
        cs: page.cs
        icon: Icons.barChart
        title: "Connect Last.fm to see your charts"
        text: "Charts are made from your Last.fm listening history. Connect your account in Settings."
        action: "Open Settings"
        onActivated: Nav.go("settings")
    }

    Column {
        id: col
        visible: page.connected
        width: page.width
        bottomPadding: 24
        PageHeader {
            cs: page.cs
            title: "Charts"
            subtitle: (page.st.user || "") + " on Last.fm"
            PillButton {
                cs: page.cs; kind: "outlined"; icon: Icons.refresh; text: "Refresh"
                enabled_: page.st.busy !== true
                onClicked: if (enabled_) Backend.chartsLoad(true)
            }
        }
        Flow {
            x: Theme.margin
            width: parent.width - 2 * Theme.margin
            topPadding: 4
            bottomPadding: 8
            spacing: 16
            ConnectedButtonGroup {
                cs: page.cs
                maxWidth: parent.width
                segments: page.periods.map(p => ({ value: p[0], label: p[1] })).concat([{
                    value: "custom",
                    label: page.st.period === "custom" ? page.fmtRange(page.st.from, page.st.to) : "Custom",
                    icon: Icons.dateRange
                }])
                selected: page.st.period || ""
                onChanged: (v) => { if (v === "custom") page.pickRange(); else page.select("", v) }
            }
            // one button, on while the report is shown; the artists, albums and tracks are opened from their own panels
            ConnectedButtonGroup {
                cs: page.cs
                segments: [{ value: "report", label: "Report", icon: Icons.insights }]
                selected: page.st.mode === "report" ? "report" : ""
                onChanged: page.select(page.st.mode === "report" ? "all" : "report", "")
            }
        }

        // the scrobbles and the tags of the period
        Item {
            id: overview
            visible: page.oview.mode !== "report"
            x: Theme.margin
            width: parent.width - 2 * Theme.margin
            height: visible ? 8 + (wide ? 250 : 250 + 12 + 200) : 0
            readonly property bool wide: width >= 1000
            transform: Translate { y: overviewFade.lift }
            GraphCard {
                y: 8
                width: overview.wide ? (overview.width - 12) * 3 / 5 : overview.width
                height: 250
                cs: page.cs
                graph: page.oview.graph || ({})
            }
            TagCloud {
                x: overview.wide ? (overview.width - 12) * 3 / 5 + 12 : 0
                y: overview.wide ? 8 : 8 + 250 + 12
                width: overview.wide ? (overview.width - 12) * 2 / 5 : overview.width
                height: overview.wide ? 250 : 200
                cs: page.cs
                tags: page.oview.tags || ({})
            }
        }

        Item {
            id: content
            x: Theme.margin
            width: parent.width - 2 * Theme.margin
            height: loader.item ? 12 + loader.item.height : 0
            transform: Translate { y: contentFade.lift }
            Loader {
                id: loader
                y: 12
                width: parent.width
                sourceComponent: page.view.mode === "all" ? panels : page.view.mode === "report" ? report
                    : ["artists", "albums", "tracks"].indexOf(page.view.mode) >= 0 ? fullChart : null
            }
        }
    }

    // ── the three charts side by side; a card's header grows it to the whole width while the others shrink away ──
    Component {
        id: panels
        Item {
            id: ps
            width: parent ? parent.width : 0
            readonly property bool wide: width >= 1000
            readonly property real normal: (width - 24) / 3
            readonly property var order: ["tracks", "albums", "artists"]
            property string grown: ""
            property real t: 0
            /// The size along the row (or column) of the card at [j]: they share it, until one grows over the others.
            function size(j) {
                const full = wide ? width : page.cardH, one = wide ? normal : page.cardH
                if (grown === "") return one
                return order[j] === grown ? one + (wide ? (full - one) * t : 0) : one * (1 - t)
            }
            function at(j) {
                let x = 0
                for (let i = 0; i < j; i++) x += size(i) + 12 * (1 - t)
                return x
            }
            height: wide ? page.cardH : at(3) - 12 * (1 - t)
            NumberAnimation { id: grow; target: ps; property: "t"; duration: 380; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.emphasized }
            function open(k) {
                if (grow.running) return
                grown = k
                const list = cards.itemAt(order.indexOf(k)).card.list
                scrollTop.target = list
                scrollTop.to = list.originY
                scrollTop.start()
                grow.from = 0
                grow.to = 1
                grow.start()
            }
            NumberAnimation { id: scrollTop; property: "contentY"; duration: 380; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.emphasized }
            Connections {
                target: grow
                function onFinished() { if (ps.t === 1) page.select(ps.grown, "", true) }
            }
            Component.onCompleted: {
                if (page.returning === "") return
                grown = page.returning
                page.returning = ""
                t = 1
                grow.from = 1
                grow.to = 0
                grow.start()
            }
            Repeater {
                id: cards
                model: ps.order
                delegate: Item {
                    id: slot
                    required property string modelData
                    required property int index
                    readonly property bool focused: modelData === ps.grown
                    x: ps.wide ? ps.at(index) : 0
                    y: ps.wide ? 0 : ps.at(index)
                    width: ps.wide ? ps.size(index) : ps.width
                    height: ps.wide ? page.cardH : ps.size(index)
                    clip: true
                    readonly property alias card: card
                    ChartCard {
                        id: card
                        // a card that goes away keeps its size and is cut off, and fades
                        width: slot.focused ? slot.width : (ps.wide ? ps.normal : ps.width)
                        minHeight: page.cardH
                        opacity: slot.focused || ps.grown === "" ? 1 : 1 - ps.t
                        cs: page.cs
                        kind: slot.modelData
                        chart: page.view.kinds ? page.view.kinds[slot.modelData] || ({}) : ({})
                        rows: page.viewRows[slot.modelData] || []
                        tail: page.tail(chart)
                        tailOpacity: slot.focused ? ps.t : 0
                        expanded: slot.focused && ps.t > .5
                        onToggled: ps.open(slot.modelData)
                        onRowClicked: (row) => page.openRow(slot.modelData, row, rows)
                        onRowInfo: (row) => page.details(slot.modelData, row)
                    }
                }
            }
        }
    }

    // ── the report of the period ──
    Component {
        id: report
        ReportView {
            width: parent ? parent.width : 0
            cs: page.cs
            r: page.view.report || ({})
        }
    }

    // ── one chart on the whole page, the card of its panel grown to the full width and as tall as its rows ──
    Component {
        id: fullChart
        ChartCard {
            readonly property string k: page.view.mode
            width: parent ? parent.width : 0
            full: true
            minHeight: page.cardH
            cs: page.cs
            kind: k
            chart: page.view.kinds ? page.view.kinds[k] || ({}) : ({})
            rows: page.viewRows[k] || []
            tail: page.tail(chart)
            tailOpacity: 1
            expanded: true
            onToggled: { page.returning = k; page.select("all", "", true) }
            onRowClicked: (row) => page.openRow(k, row, rows)
            onRowInfo: (row) => page.details(k, row)
        }
    }
}

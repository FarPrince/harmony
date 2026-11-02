import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// The two days of a custom range, as Flutter's date range picker: it opens ready for typing the dates (mm/dd/yyyy, the
// start date selected), and the calendar button switches to picking them on the months, which scroll; the pencil
// switches back. Days before [first] or after today can't be picked. Made for one showing and destroyed when it closes.
Popup {
    id: d
    property QtObject cs: Theme.lib
    /// "2026-10-01"; empty: the last 30 days.
    property string from: ""
    property string to: ""
    property date first: new Date(2002, 2, 1)
    signal picked(string from, string to)
    property bool calendar: false
    readonly property date today: { const n = new Date(); return new Date(n.getFullYear(), n.getMonth(), n.getDate()) }
    property var start: null
    property var end: null
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    width: Math.min(calendar ? 520 : 460, parent ? parent.width - 48 : 460)
    height: calendar ? Math.min(700, parent ? parent.height - 48 : 700) : implicitHeight
    padding: 0
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    onOpened: Nav.popups++
    onClosed: { Nav.popups--; destroy() }

    readonly property var months: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    readonly property var monthNames: ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    function parseYmd(s) { const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s || ""); return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null }
    function ymd(t) { return t.getFullYear() + "-" + String(t.getMonth() + 1).padStart(2, "0") + "-" + String(t.getDate()).padStart(2, "0") }
    function mdy(t) { return t ? String(t.getMonth() + 1).padStart(2, "0") + "/" + String(t.getDate()).padStart(2, "0") + "/" + t.getFullYear() : "" }
    function shortDate(t) { return months[t.getMonth()] + " " + t.getDate() + (t.getFullYear() === today.getFullYear() ? "" : ", " + t.getFullYear()) }
    function sameDay(a, b) { return !!a && !!b && a.getTime() === b.getTime() }
    /// A typed date, or why it isn't one.
    function read(text) {
        const m = /^\s*(\d{1,2})\/(\d{1,2})\/(\d{4})\s*$/.exec(text)
        if (!m) return { error: "Invalid format." }
        const t = new Date(+m[3], +m[1] - 1, +m[2])
        if (t.getMonth() !== +m[1] - 1) return { error: "Invalid format." }
        if (t < first || t > today) return { error: "Out of range." }
        return { date: t }
    }

    Component.onCompleted: {
        start = parseYmd(from) || new Date(today.getFullYear(), today.getMonth(), today.getDate() - 29)
        end = parseYmd(to) || today
        if (start < first) start = first
    }

    property string startError: ""
    property string endError: ""
    function save() {
        if (!calendar) {
            const a = read(startField.text), b = read(endField.text)
            startError = a.error || ""
            endError = b.error || (a.date && b.date && b.date < a.date ? "Invalid range." : "")
            if (startError !== "" || endError !== "") return
            start = a.date
            end = b.date
        }
        if (!start) return
        picked(ymd(start), ymd(end || start))
        close()
    }
    function switchMode() {
        if (!calendar) {
            const a = read(startField.text), b = read(endField.text)
            if (a.date) start = a.date
            if (b.date && (!a.date || b.date >= a.date)) end = b.date
        } else {
            startField.text = mdy(start)
            endField.text = mdy(end)
        }
        startError = endError = ""
        calendar = !calendar
    }
    /// A day picked on the calendar: the start, then the end (a day before the start starts again).
    function tap(t) {
        if (!start || end || t < start) { start = t; end = null }
        else end = t
    }

    contentItem: Column {
        // ── the header ──
        Item {
            visible: d.calendar
            width: parent.width
            height: visible ? 56 : 0
            IconButton { x: 8; anchors.verticalCenter: parent.verticalCenter; cs: d.cs; icon: Icons.close; tip: "Cancel"; onClicked: d.close() }
            PillButton {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                cs: d.cs
                kind: "text"
                text: "Show"
                enabled_: d.start !== null
                onClicked: d.save()
            }
        }
        Text {
            x: d.calendar ? 64 : 24
            topPadding: d.calendar ? 0 : 16
            text: "Date range"
            color: d.cs.fgSurfaceVariant
            font.pixelSize: Theme.labelLarge
            font.weight: Font.Medium
        }
        Item {
            width: parent.width
            height: 64
            Text {
                x: d.calendar ? 64 : 24
                width: parent.width - x - 64
                anchors.verticalCenter: parent.verticalCenter
                text: (d.start ? d.shortDate(d.start) : "Start date") + " – " + (d.end ? d.shortDate(d.end) : "End date")
                elide: Text.ElideRight
                color: d.cs.fgSurface
                font.pixelSize: d.calendar ? Theme.headlineSmall : Theme.titleLarge
            }
            IconButton {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                cs: d.cs
                icon: d.calendar ? Icons.edit : Icons.dateRange
                tip: d.calendar ? "Switch to input" : "Switch to calendar"
                onClicked: d.switchMode()
            }
        }
        Rectangle { width: parent.width; height: 1; color: d.cs.outlineVariant }

        // ── typing the dates ──
        Row {
            visible: !d.calendar
            x: 24
            topPadding: 20
            spacing: 12
            Repeater {
                model: 2
                delegate: Column {
                    id: fieldCol
                    required property int index
                    readonly property string error: index === 0 ? d.startError : d.endError
                    width: (d.width - 48 - 12) / 2
                    spacing: 4
                    TextField {
                        id: tf
                        width: parent.width
                        height: 56
                        text: d.mdy(fieldCol.index === 0 ? d.start : d.end)
                        placeholderText: "mm/dd/yyyy"
                        placeholderTextColor: d.cs.fgSurfaceVariant
                        color: d.cs.fgSurface
                        font.pixelSize: Theme.body
                        selectByMouse: true
                        leftPadding: 16
                        topPadding: 18
                        focus: fieldCol.index === 0
                        Component.onCompleted: {
                            if (fieldCol.index === 0) { d.startField = tf; forceActiveFocus(); selectAll() }
                            else d.endField = tf
                        }
                        Keys.onReturnPressed: d.save()
                        Keys.onEnterPressed: d.save()
                        background: Rectangle {
                            radius: Theme.xs
                            color: "transparent"
                            border.width: tf.activeFocus || fieldCol.error !== "" ? 2 : 1
                            border.color: fieldCol.error !== "" ? d.cs.error : tf.activeFocus ? d.cs.primary : d.cs.outline
                        }
                        Text {
                            x: 16
                            y: 6
                            text: fieldCol.index === 0 ? "Start Date" : "End Date"
                            color: fieldCol.error !== "" ? d.cs.error : tf.activeFocus ? d.cs.primary : d.cs.fgSurfaceVariant
                            font.pixelSize: 12
                        }
                    }
                    Text {
                        leftPadding: 16
                        height: 16
                        text: fieldCol.error
                        color: d.cs.error
                        font.pixelSize: 12
                    }
                }
            }
        }
        Row {
            visible: !d.calendar
            anchors.right: parent.right
            rightPadding: 12
            topPadding: 8
            bottomPadding: 12
            spacing: 8
            PillButton { cs: d.cs; kind: "text"; text: "Cancel"; onClicked: d.close() }
            PillButton { cs: d.cs; kind: "text"; text: "Show"; onClicked: d.save() }
        }

        // ── picking them on the calendar ──
        Row {
            visible: d.calendar
            x: 12
            height: visible ? 40 : 0
            Repeater {
                model: ["S", "M", "T", "W", "T", "F", "S"]
                delegate: Text {
                    required property string modelData
                    width: (d.width - 24) / 7
                    height: 40
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: modelData
                    color: d.cs.fgSurfaceVariant
                    font.pixelSize: 12
                }
            }
        }
        ListView {
            id: monthList
            visible: d.calendar
            x: 12
            width: d.width - 24
            height: visible ? d.height - 56 - 20 - 64 - 1 - 40 : 0
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            cacheBuffer: 400
            WheelScroll { flick: monthList }
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8 }
            readonly property int count0: (d.today.getFullYear() - d.first.getFullYear()) * 12 + d.today.getMonth() - d.first.getMonth() + 1
            model: visible ? count0 : 0
            onVisibleChanged: if (visible) Qt.callLater(() => positionViewAtIndex(Math.max(0, count0 - 1), ListView.End))
            delegate: Column {
                id: month
                required property int index
                readonly property date m0: new Date(d.first.getFullYear(), d.first.getMonth() + index, 1)
                readonly property int lead: m0.getDay()
                readonly property int days: new Date(m0.getFullYear(), m0.getMonth() + 1, 0).getDate()
                width: monthList.width
                Text {
                    leftPadding: 12
                    height: 48
                    verticalAlignment: Text.AlignVCenter
                    text: d.monthNames[month.m0.getMonth()] + " " + month.m0.getFullYear()
                    color: d.cs.fgSurfaceVariant
                    font.pixelSize: Theme.titleSmall
                    font.weight: Font.Medium
                }
                Grid {
                    columns: 7
                    Repeater {
                        model: Math.ceil((month.lead + month.days) / 7) * 7
                        delegate: Item {
                            id: cell
                            required property int index
                            readonly property int dayNo: index - month.lead + 1
                            readonly property bool real: dayNo >= 1 && dayNo <= month.days
                            readonly property date t: new Date(month.m0.getFullYear(), month.m0.getMonth(), dayNo)
                            readonly property bool can: real && t >= d.first && t <= d.today
                            readonly property bool isStart: real && d.sameDay(t, d.start)
                            readonly property bool isEnd: real && d.sameDay(t, d.end)
                            readonly property bool inside: real && d.start !== null && d.end !== null && t >= d.start && t <= d.end
                            width: monthList.width / 7
                            height: 48
                            // the band between the two days
                            Rectangle {
                                visible: cell.inside && !d.sameDay(d.start, d.end)
                                anchors.verticalCenter: parent.verticalCenter
                                x: cell.isStart ? parent.width / 2 : 0
                                width: cell.isStart || cell.isEnd ? parent.width / 2 : parent.width
                                height: 40
                                color: d.cs.primaryContainer
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 40
                                height: 40
                                radius: 20
                                color: cell.isStart || cell.isEnd ? d.cs.primary : "transparent"
                                border.width: cell.real && d.sameDay(cell.t, d.today) && !(cell.isStart || cell.isEnd) ? 1 : 0
                                border.color: d.cs.primary
                                StateLayer { tint: d.cs.fgSurface; hovered: dma.containsMouse && cell.can; pressed: dma.pressed && cell.can }
                            }
                            Text {
                                visible: cell.real
                                anchors.centerIn: parent
                                text: cell.dayNo
                                color: cell.isStart || cell.isEnd ? d.cs.fgPrimary
                                    : !cell.can ? Theme.alpha(d.cs.fgSurface, .38)
                                    : cell.inside ? d.cs.fgPrimaryContainer
                                    : d.sameDay(cell.t, d.today) ? d.cs.primary : d.cs.fgSurface
                                font.pixelSize: Theme.body
                            }
                            MouseArea {
                                id: dma
                                anchors.fill: parent
                                enabled: cell.can
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: d.tap(cell.t)
                            }
                        }
                    }
                }
            }
        }
    }
    property var startField: null
    property var endField: null
}

import QtQuick
import Harmony

// Material 3 Expressive connected button group: segments sit 2 dp apart, the outer ends are round and the inner
// corners small; the selected segment becomes a full pill (the shape morphs with a spring).
// Within [maxWidth] the segments that do not fit fold into a last "More" segment, which opens a menu of them (Material
// 3's overflow); when the selected one is folded, that segment shows its label, selected. [pad] is each segment's
// horizontal padding (both sides together), [icons] false leaves the icons out.
Row {
    id: g
    property QtObject cs: Theme.lib
    /// [{value, label, icon}]
    property var segments: []
    property string selected: ""
    property real h: 44
    property real pad: 36
    property bool icons: true
    property real maxWidth: Infinity
    signal changed(string value)
    spacing: 2
    // a fold or unfold rebuilds the segments: they fade in where they now are (not on the first build)
    property bool _built: false
    Component.onCompleted: _built = true

    FontMetrics { id: fm; font.pixelSize: Theme.labelLarge; font.weight: Font.DemiBold }
    function natural(s) { return (g.icons && (s.icon || "") !== "" ? 18 + 8 : 0) + Math.ceil(fm.advanceWidth(s.label)) + g.pad }
    /// how many segments stay out of the menu
    readonly property int keep: {
        const w = segments.map(natural)
        let total = 0
        for (let i = 0; i < w.length; i++) total += w[i] + (i > 0 ? spacing : 0)
        if (total <= maxWidth) return w.length
        for (let k = w.length - 1; k >= 1; k--) {
            const folded = segments.slice(k)
            const sel = folded.find(s => s.value === g.selected)
            const moreW = natural({ label: sel ? sel.label : "More", icon: "" }) + 18 + 8
            let t = moreW
            for (let i = 0; i < k; i++) t += w[i] + spacing
            if (t <= maxWidth) return k
        }
        return 0
    }
    readonly property var shown: {
        if (keep >= segments.length) return segments
        const folded = segments.slice(keep)
        const sel = folded.find(s => s.value === g.selected)
        return segments.slice(0, keep).concat([{ value: sel ? sel.value : "\u0001more", label: sel ? sel.label : "More",
                                                  icon: "", more: true }])
    }

    HMenu {
        id: overflowMenu
        cs: g.cs
        entries: g.segments.slice(g.keep).map(s => ({ label: s.label, icon: s.icon || "", checked: s.value === g.selected, action: s.value }))
        onPicked: (a) => g.changed(a)
    }

    Repeater {
        model: g.shown
        delegate: Item {
            id: seg
            required property var modelData
            required property int index
            readonly property bool more: modelData.more === true
            readonly property bool on: modelData.value === g.selected
            readonly property bool first: index === 0
            readonly property bool last: index === g.shown.length - 1
            property real t: on ? 1 : 0
            Behavior on t { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
            readonly property real outer: g.h / 2
            readonly property real inner: Math.max(0, Math.min(outer, Theme.sm + (outer - Theme.sm) * t))
            readonly property real c: Math.max(0, Math.min(1, t))
            readonly property color fg: Theme.seamless ? g.cs.fgSurface : Theme.mix(g.cs.fgSecondaryContainer, g.cs.fgPrimary, c)
            /// Seamless: the selected segment is a soft white wash, the others are nothing
            readonly property color fill: Theme.seamless ? Theme.alpha(g.cs.fgSurface, .16 * c) : Theme.mix(g.cs.secondaryContainer, g.cs.primary, c)
            width: content.implicitWidth + g.pad
            height: g.h
            Component.onCompleted: if (g._built) appear.start()
            NumberAnimation { id: appear; target: seg; property: "opacity"; from: 0; to: 1; duration: Theme.effects; easing.type: Easing.OutCubic }
            // a rectangle with different left and right radii: two halves
            Item {
                anchors.fill: parent
                clip: true
                Rectangle {
                    width: parent.width / 2 + seg.outer
                    height: parent.height
                    radius: seg.first ? seg.outer : seg.inner
                    color: seg.fill
                }
                Rectangle {
                    x: parent.width / 2 - seg.outer
                    width: parent.width / 2 + seg.outer
                    height: parent.height
                    radius: seg.last ? seg.outer : seg.inner
                    color: seg.fill
                }
                Rectangle {
                    x: seg.outer
                    width: parent.width - 2 * seg.outer
                    height: parent.height
                    color: seg.fill
                    visible: width > 0
                }
            }
            Rectangle { // the state layer, in the segment's own shape
                anchors.fill: parent
                topLeftRadius: seg.first ? seg.outer : seg.inner
                bottomLeftRadius: topLeftRadius
                topRightRadius: seg.last ? seg.outer : seg.inner
                bottomRightRadius: topRightRadius
                color: seg.fg
                opacity: ma.pressed ? 0.12 : ma.containsMouse ? 0.08 : 0
            }
            Row {
                id: content
                anchors.centerIn: parent
                spacing: 8
                Icon {
                    visible: g.icons && (seg.modelData.icon || "") !== ""
                    icon: seg.modelData.icon || ""
                    size: 18
                    color: seg.fg
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: seg.modelData.label
                    color: seg.fg
                    font.pixelSize: Theme.labelLarge
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
                Icon {
                    visible: seg.more
                    icon: Icons.arrowDropDown
                    size: 18
                    color: seg.fg
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            MouseArea {
                id: ma
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: seg.more ? overflowMenu.openUnder(seg) : g.changed(seg.modelData.value)
            }
        }
    }
}

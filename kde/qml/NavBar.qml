import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The Material 3 navigation bar of a compact window: up to five destinations, an icon over a label each, the selected
// one in a 64 × 32 pill that grows out of its center. With more tabs than fit, the last place is "More", a menu of
// the rest and Settings. [reveal] (0..1) slides it up from the bottom edge.
Item {
    id: nb
    property QtObject cs: Theme.lib
    property var meta: ({})
    property real reveal: 1
    readonly property real full: 80
    height: full * Math.max(0, Math.min(1, reveal))
    visible: height > 0.5
    clip: true

    readonly property var tabs: Nav.visibleTabs
    readonly property bool overflow: tabs.length > 4
    readonly property var shown: overflow ? tabs.slice(0, 4).concat(["more"]) : tabs.concat(["settings"])
    readonly property var rest: overflow ? tabs.slice(4).concat(["settings"]) : []
    readonly property string here: Nav.stack[0].kind

    Rectangle {
        y: nb.height - nb.full
        width: nb.width
        height: nb.full
        color: nb.cs.surfaceContainer

        Row {
            anchors.fill: parent
            Repeater {
                model: nb.shown
                delegate: Item {
                    id: it
                    required property string modelData
                    readonly property bool more: modelData === "more"
                    readonly property bool sel: more ? nb.rest.indexOf(nb.here) >= 0 : nb.here === modelData
                    readonly property color fg: sel ? nb.cs.fgSecondaryContainer : nb.cs.fgSurfaceVariant
                    width: nb.width / nb.shown.length
                    height: nb.full
                    // the active indicator: grows from the icon's center with a spring
                    Rectangle {
                        id: pill
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 12
                        height: 32
                        width: it.sel ? 64 : 0
                        radius: 16
                        opacity: it.sel ? 1 : 0
                        color: nb.cs.secondaryContainer
                        Behavior on width { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
                        Behavior on opacity { NumberAnimation { duration: Theme.fastEffects } }
                    }
                    Rectangle { // the state layer, in the indicator's shape
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 12
                        width: 64; height: 32; radius: 16
                        color: it.fg
                        opacity: ma.pressed ? 0.12 : ma.containsMouse ? 0.08 : 0
                    }
                    Icon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 12 + 4
                        icon: it.more ? Icons.moreVert : it.sel ? nb.meta[it.modelData][1] : nb.meta[it.modelData][0]
                        color: it.fg
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 12 + 32 + 4
                        width: parent.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: it.more ? "More" : nb.meta[it.modelData][2]
                        color: it.sel ? nb.cs.fgSurface : nb.cs.fgSurfaceVariant
                        font.pixelSize: 12
                        font.weight: it.sel ? Font.Bold : Font.Medium
                    }
                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: it.more ? moreMenu.openUnder(it) : Nav.go(it.modelData)
                    }
                }
            }
        }
    }

    HMenu {
        id: moreMenu
        cs: nb.cs
        entries: nb.rest.map(k => ({ label: nb.meta[k][2], icon: nb.here === k ? nb.meta[k][1] : nb.meta[k][0], action: k }))
        onPicked: (a) => Nav.go(a)
    }
}

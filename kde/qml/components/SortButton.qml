import QtQuick
import Harmony

// "Sort by: Name" with its own direction button next to it, as a connected pair. The choice (and direction) is
// remembered per page in the settings ("sort.<page>": "key:asc").
Row {
    id: sb
    property QtObject cs: Theme.lib
    property string pageKey: "tracks"
    /// [{key, label}]
    property var options: []
    spacing: 2
    readonly property color fill: cs.secondaryContainer
    readonly property color fg: cs.fgSecondaryContainer
    readonly property var parts: String(Theme.get("sort." + pageKey, options.length ? options[0].key + ":asc" : "")).split(":")
    readonly property string key: parts[0]
    readonly property bool asc: parts.length < 2 || parts[1] !== "desc"
    readonly property var current: {
        for (let i = 0; i < options.length; i++) if (options[i].key === key) return options[i]
        return options.length ? options[0] : { key: "", label: "" }
    }
    function set(k, a) { Theme.set("sort." + pageKey, k + ":" + (a ? "asc" : "desc")) }

    Item {
        id: left
        width: lrow.implicitWidth + 36
        height: 44
        Rectangle { anchors.fill: parent; radius: Theme.seamless ? Theme.md : 22; color: sb.fill
            Rectangle { anchors.right: parent.right; width: 22; height: parent.height; radius: Theme.sm; color: parent.color; visible: !Theme.seamless } }
        Rectangle { anchors.fill: parent; radius: Theme.seamless ? Theme.md : 22; color: sb.fg; opacity: lma.pressed ? .12 : lma.containsMouse ? .08 : 0 }
        Row {
            id: lrow
            anchors.centerIn: parent
            spacing: 8
            Icon { icon: Icons.sort; size: 20; color: sb.fg; anchors.verticalCenter: parent.verticalCenter }
            Text {
                text: "Sort by: " + sb.current.label
                color: sb.fg
                font.pixelSize: Theme.body
                font.weight: Font.DemiBold
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        MouseArea { id: lma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: menu.openUnder(left) }
        HMenu {
            id: menu
            cs: sb.cs
            entries: sb.options.map(o => ({ label: o.label, checked: o.key === sb.key, action: o.key }))
            onPicked: (k) => sb.set(k, sb.asc)
        }
    }
    Item {
        width: 52
        height: 44
        Rectangle { anchors.fill: parent; radius: Theme.seamless ? Theme.md : 22; color: sb.fill
            Rectangle { anchors.left: parent.left; width: 22; height: parent.height; radius: Theme.sm; color: parent.color; visible: !Theme.seamless } }
        Rectangle { anchors.fill: parent; radius: Theme.seamless ? Theme.md : 22; color: sb.fg; opacity: rma.pressed ? .12 : rma.containsMouse ? .08 : 0 }
        Icon {
            anchors.centerIn: parent
            icon: Icons.arrowUpward
            color: sb.fg
            rotation: sb.asc ? 0 : 180
            Behavior on rotation { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
        }
        MouseArea { id: rma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sb.set(sb.current.key, !sb.asc) }
    }
}

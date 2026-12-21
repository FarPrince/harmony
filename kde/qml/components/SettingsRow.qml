import QtQuick
import Harmony

// One item of a segmented list: items stack 2 dp apart, the first and last get large outer corners, the ones in
// between small ones. Holds a title, a subtitle and whatever goes at the end (a switch, a button…).
Item {
    id: r
    property QtObject cs: Theme.lib
    property string title: ""
    property string subtitle: ""
    property string icon: ""
    property bool first: false
    property bool last: false
    property bool clickable: false
    default property alias trailing: end.data
    signal clicked()
    width: parent ? parent.width : 400
    implicitHeight: Math.max(64, col.implicitHeight + 24)
    Rectangle {
        anchors.fill: parent
        topLeftRadius: r.first ? Theme.xl : Theme.xs + 1
        topRightRadius: topLeftRadius
        bottomLeftRadius: r.last ? Theme.xl : Theme.xs + 1
        bottomRightRadius: bottomLeftRadius
        color: r.cs.surfaceContainer
    }
    // Seamless draws a row as flat text with a divider under it, not as a card of its own
    Rectangle {
        visible: Theme.seamless && !r.last
        anchors.bottom: parent.bottom
        x: 16; width: parent.width - 32; height: 1
        color: r.cs.outlineVariant
    }
    Rectangle {
        anchors.fill: parent
        radius: Theme.xs + 1
        color: r.cs.fgSurface
        opacity: !r.clickable ? 0 : ma.pressed ? 0.12 : ma.containsMouse ? 0.08 : 0
    }
    MouseArea { id: ma; anchors.fill: parent; enabled: r.clickable; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: r.clicked() }
    Icon {
        id: ic
        visible: r.icon !== ""
        icon: r.icon
        color: r.cs.fgSurfaceVariant
        x: 20
        anchors.verticalCenter: parent.verticalCenter
    }
    Column {
        id: col
        x: r.icon !== "" ? 60 : 20
        width: parent.width - x - end.width - 36
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text { width: parent.width; text: r.title; color: r.cs.fgSurface; font.pixelSize: Theme.titleMedium; font.weight: Font.Medium; wrapMode: Text.Wrap }
        Text { width: parent.width; visible: r.subtitle !== ""; text: r.subtitle; color: r.cs.fgSurfaceVariant; font.pixelSize: Theme.body; wrapMode: Text.Wrap }
    }
    Row {
        id: end
        anchors.right: parent.right
        anchors.rightMargin: 16
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
    }
}

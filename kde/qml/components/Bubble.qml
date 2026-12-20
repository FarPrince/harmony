import QtQuick
import Harmony

// A soft pill behind a piece of text (the play bar's title, the seek row's times, Now playing's details).
Rectangle {
    id: b
    property QtObject cs: Theme.lib
    property real alphaFill: 0.10
    property real padH: 14
    property real padV: 6
    default property alias content: holder.data
    signal clicked()
    property bool clickable: false
    radius: height / 2
    color: Theme.seamless ? "transparent" : Theme.alpha(cs.fgSurface, alphaFill)
    implicitWidth: holder.childrenRect.width + 2 * padH
    implicitHeight: holder.childrenRect.height + 2 * padV
    Item {
        id: holder
        x: b.padH
        y: b.padV
        width: Math.max(0, b.width - 2 * b.padH)
        height: childrenRect.height
    }
    MouseArea {
        anchors.fill: parent
        enabled: b.clickable
        cursorShape: b.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: b.clicked()
    }
}

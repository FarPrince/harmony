import QtQuick
import Harmony

// Text that underlines under the pointer and opens something when clicked (an artist, an album, a genre).
Text {
    id: t
    signal activated()
    elide: Text.ElideRight
    font.underline: ma.containsMouse
    MouseArea {
        id: ma
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: t.activated()
    }
}

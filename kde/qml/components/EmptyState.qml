import QtQuick
import Harmony

// A big icon, a title, a line of help and maybe a button, in the middle of an empty page.
Item {
    id: e
    property QtObject cs: Theme.lib
    property string icon: Icons.libraryMusic
    property string title: ""
    property string text: ""
    property string action: ""
    signal activated()
    implicitHeight: col.implicitHeight + 64
    Column {
        id: col
        anchors.centerIn: parent
        spacing: 12
        width: Math.min(parent.width - 48, 420)
        Rectangle {
            width: 96; height: 96; radius: 32
            anchors.horizontalCenter: parent.horizontalCenter
            // Seamless has no tonal tiles: the icon stands bare on the backdrop
            color: Theme.seamless ? "transparent" : e.cs.secondaryContainer
            Icon { anchors.centerIn: parent; icon: e.icon; size: Theme.seamless ? 64 : 44; color: Theme.seamless ? e.cs.fgSurfaceVariant : e.cs.fgSecondaryContainer }
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: e.title
            color: e.cs.fgSurface
            font.pixelSize: Theme.titleLarge
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
        }
        Text {
            visible: e.text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: e.text
            color: e.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
            wrapMode: Text.Wrap
        }
        PillButton {
            visible: e.action !== ""
            cs: e.cs
            anchors.horizontalCenter: parent.horizontalCenter
            text: e.action
            onClicked: e.activated()
        }
    }
}

import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// A question with Cancel and one action.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property string title: ""
    property string text: ""
    property string accept: "OK"
    signal accepted()
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(460, parent ? parent.width - 48 : 460)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    contentItem: Column {
        spacing: 16
        Text { width: parent.width; text: d.title; color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold }
        Text { width: parent.width; text: d.text; color: d.cs.fgSurfaceVariant; font.pixelSize: Theme.body; wrapMode: Text.Wrap }
        Row {
            anchors.right: parent.right
            spacing: 8
            PillButton { cs: d.cs; kind: "text"; text: "Cancel"; onClicked: d.close() }
            PillButton { cs: d.cs; kind: "filled"; text: d.accept; onClicked: { d.close(); d.accepted() } }
        }
    }
}

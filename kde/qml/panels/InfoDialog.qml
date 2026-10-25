import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// A dialog of label / value rows: Track info, Audio info.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property string title: ""
    /// [[label, value]]
    property var rows: []
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(560, parent ? parent.width - 48 : 560)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    contentItem: Column {
        spacing: 14
        Text { text: d.title; color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold }
        Column {
            width: parent.width
            spacing: 2
            Repeater {
                model: d.rows
                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    cs: d.cs
                    implicitHeight: Math.max(52, v.implicitHeight + 24)
                    first: index === 0
                    last: index === d.rows.length - 1
                    title: modelData[0]
                    Text {
                        id: v
                        width: Math.min(implicitWidth, d.width * .6)
                        text: modelData[1]
                        color: d.cs.fgSurfaceVariant
                        font.pixelSize: Theme.body
                        wrapMode: Text.WrapAnywhere
                        horizontalAlignment: Text.AlignRight
                    }
                }
            }
        }
        PillButton { anchors.right: parent.right; cs: d.cs; kind: "text"; text: "Close"; onClicked: d.close() }
    }
}

import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// Edit lyrics: type or paste lyrics (LRC timestamps optional); saved with the library, not into the file.
Popup {
    id: d
    property QtObject cs: Theme.lib
    property int track: -1
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(620, parent ? parent.width - 48 : 620)
    height: Math.min(620, parent ? parent.height - 48 : 620)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    function edit(t) { track = t; area.text = Backend.lyricsText(t); open() }
    contentItem: Column {
        spacing: 12
        Text { text: "Edit lyrics"; color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold }
        Text { text: "Lyrics (LRC timestamps optional)"; color: d.cs.fgSurfaceVariant; font.pixelSize: 12 }
        ScrollView {
            width: parent.width
            height: d.height - 2 * d.padding - 150
            TextArea {
                id: area
                font.family: "monospace"
                font.pixelSize: 13
                color: d.cs.fgSurface
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                background: Rectangle { radius: Theme.lg; color: d.cs.surfaceContainerHighest }
            }
        }
        Row {
            anchors.right: parent.right
            spacing: 8
            PillButton { cs: d.cs; kind: "text"; text: "Cancel"; onClicked: d.close() }
            PillButton { cs: d.cs; kind: "filled"; text: "Save"; onClicked: { Backend.setLyrics(d.track, area.text); d.close() } }
        }
    }
}

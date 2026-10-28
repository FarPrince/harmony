import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// Lyrics font family: the fonts installed on the system, searchable, each shown in itself; "Default" clears it.
Popup {
    id: d
    property QtObject cs: Theme.lib
    readonly property string current: Theme.get("np.font", "") || ""
    property var fonts: []
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(428, parent ? parent.width - 48 : 428)
    height: Math.min(560, parent ? parent.height - 48 : 560)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    function pick() {
        // once per opening, so fonts installed since show up; a family two foundries make comes as "Name [foundry]" twice
        const seen = new Set()
        fonts = Qt.fontFamilies().map(f => f.replace(/ \[[^\]]*\]$/, ""))
                                 .filter(f => !seen.has(f.toLowerCase()) && seen.add(f.toLowerCase()))
                                 .sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()))
        search.text = ""
        open()
        search.forceActiveFocus()
    }
    function choose(f) { Theme.set("np.font", f === "" ? null : f); close() }
    contentItem: Column {
        spacing: 12
        Text { text: "Lyrics font family"; color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold }
        TextField {
            id: search
            width: parent.width
            placeholderText: "Search fonts"
            placeholderTextColor: d.cs.fgSurfaceVariant
            color: d.cs.fgSurface
            font.pixelSize: Theme.body
            selectByMouse: true
            leftPadding: 44
            background: Rectangle {
                radius: Theme.lg; color: d.cs.surfaceContainerHighest; border.width: search.activeFocus ? 2 : 0; border.color: d.cs.primary
                Icon { x: 12; anchors.verticalCenter: parent.verticalCenter; icon: Icons.search; size: 20; color: d.cs.fgSurfaceVariant }
            }
            Keys.onReturnPressed: if (text !== "" && list.count > 1) d.choose(list.model[1])
        }
        ListView {
            id: list
            WheelScroll { flick: list }
            width: parent.width
            height: d.availableHeight - y - 52
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { width: 8 }
            readonly property string q: search.text.toLowerCase()
            model: [""].concat(d.fonts.filter(f => f.toLowerCase().indexOf(q) >= 0))
            delegate: Rectangle {
                required property string modelData
                readonly property bool on: modelData === d.current
                width: list.width
                height: 44
                radius: Theme.md
                color: on ? d.cs.secondaryContainer : ma.containsMouse ? Theme.alpha(d.cs.fgSurface, .08) : "transparent"
                Text {
                    x: 16
                    width: parent.width - 32
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData === "" ? "Default" : modelData
                    elide: Text.ElideRight
                    color: on ? d.cs.fgSecondaryContainer : d.cs.fgSurface
                    font.family: modelData === "" ? Qt.application.font.family : modelData
                    font.pixelSize: 16
                }
                MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: d.choose(modelData) }
            }
        }
        PillButton { anchors.right: parent.right; cs: d.cs; kind: "text"; text: "Cancel"; onClicked: d.close() }
    }
}

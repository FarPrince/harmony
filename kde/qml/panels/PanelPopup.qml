import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// A floating panel that opens just above the item that opened it (the play bar's dock), right-aligned with it.
Popup {
    id: p
    property QtObject cs: Theme.lib
    property string title: ""
    property string subtitle: ""
    default property alias body: holder.data
    parent: T.Overlay.overlay
    padding: 20
    width: 380
    modal: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    function openOver(item) {
        const pt = item.mapToItem(null, item.width, 0)
        const w = parent ? parent.width : 1200
        x = Math.max(12, Math.min(w - width - 12, pt.x - width))
        y = Math.max(12, pt.y - height - 8)
        open()
        Qt.callLater(() => { y = Math.max(12, pt.y - height - 8) })
    }
    background: Rectangle { radius: Theme.xl; color: p.cs.surfaceContainerHigh; border.width: 1; border.color: Theme.alpha(p.cs.outlineVariant, .35) }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.effects } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.fastEffects } }
    contentItem: Column {
        spacing: 12
        Text { text: p.title; color: p.cs.fgSurface; font.pixelSize: Theme.titleLarge; font.weight: Font.DemiBold }
        Text { visible: p.subtitle !== ""; width: parent.width; text: p.subtitle; color: p.cs.fgSurfaceVariant; font.pixelSize: Theme.body; wrapMode: Text.Wrap }
        Column { id: holder; width: parent.width; spacing: 10 }
    }
}

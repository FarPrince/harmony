import QtQuick
import QtQuick.Effects
import QtQuick.Controls.Basic
import QtQuick.Templates as T
import Harmony

// A floating panel that opens just above the item that opened it (the play bar's dock), right-aligned with it: a
// title with a close button, then the body, which scrolls when the room above the bar is too short.
Popup {
    id: p
    property QtObject cs: Theme.lib
    property string title: ""
    property string subtitle: ""
    property bool headerDivider: false
    default property alias body: holder.data
    parent: T.Overlay.overlay
    padding: 0
    width: 380
    // modal without a dim: a press outside closes it and goes no further, so pressing its own button or another
    // button in the bar only closes it (a non-modal popup never sees a press that a button under the pointer took)
    modal: true
    dim: false
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    property real anchorY: 0
    height: Math.min(implicitHeight, Math.max(160, anchorY - 20))
    y: Math.max(12, anchorY - height - 8)
    function openOver(item) {
        if (opened) { close(); return }
        const pt = item.mapToItem(null, item.width, 0)
        const w = parent ? parent.width : 1200
        x = Math.max(12, Math.min(w - width - 12, pt.x - width))
        anchorY = pt.y
        open()
    }
    // Flutter's elevation 6: a wide soft shadow below and a tighter one close to the edge
    background: Item {
        RectangularShadow { anchors.fill: parent; radius: Theme.xl; offset.y: 6; blur: 22; color: Qt.rgba(0, 0, 0, .42) }
        RectangularShadow { anchors.fill: parent; radius: Theme.xl; offset.y: 2; blur: 6; color: Qt.rgba(0, 0, 0, .2) }
        Rectangle {
            anchors.fill: parent
            radius: Theme.xl
            color: Theme.seamless ? Qt.rgba(0, 0, 0, .78) : p.cs.surfaceContainerHigh
            border.width: 1
            border.color: Theme.seamless ? Theme.alpha(p.cs.fgSurface, .12) : Theme.alpha(p.cs.outlineVariant, .35)
        }
    }
    // as Flutter's popover: it grows from .86 out of its bottom-right corner on the spatial spring while it fades in
    transformOrigin: Popup.BottomRight
    enter: Transition {
        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.effects }
        NumberAnimation { property: "scale"; from: .86; to: 1; duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot }
    }
    exit: Transition {
        NumberAnimation { property: "opacity"; from: 1; to: 0; duration: Theme.fastEffects }
        NumberAnimation { property: "scale"; from: 1; to: .86; duration: Theme.fastEffects; easing.type: Easing.InCubic }
    }
    contentItem: Flickable {
        id: fl
        WheelScroll { flick: fl }
        implicitHeight: col.height
        contentHeight: col.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { width: 8 }
        Column {
            id: col
            width: p.width
            Item {
                width: parent.width
                height: 60
                Text {
                    x: 20
                    width: parent.width - 76
                    anchors.verticalCenter: parent.verticalCenter
                    text: p.title
                    color: p.cs.fgSurface
                    font.pixelSize: Theme.titleLarge
                    elide: Text.ElideRight
                }
                IconButton { x: parent.width - width - 8; anchors.verticalCenter: parent.verticalCenter; cs: p.cs; icon: Icons.close; tip: "Close"; onClicked: p.close() }
            }
            Text {
                visible: p.subtitle !== ""
                x: 20
                width: parent.width - 40
                bottomPadding: 14
                text: p.subtitle
                color: p.cs.fgSurfaceVariant
                font.pixelSize: Theme.bodySmall
                wrapMode: Text.Wrap
            }
            Rectangle { visible: p.headerDivider; width: parent.width; height: 1; color: Theme.alpha(p.cs.outlineVariant, .6) }
            Column { id: holder; x: 20; width: parent.width - 40; topPadding: 6; bottomPadding: 16; spacing: 8 }
        }
    }
}

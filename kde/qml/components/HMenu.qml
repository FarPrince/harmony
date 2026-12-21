import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A popup menu in the Expressive look: a large-cornered surface, 48 px rows, an icon and a label per row.
// Use [openAt] for a right click (to the pointer's right on the left half of the window, else its left) and
// [openUnder] for a button (right edges level, growing left; above it when there is no room below).
Menu {
    id: m
    property QtObject cs: Theme.lib
    /// [{label, icon, checked, action}]; a null entry is a separator.
    property var entries: []
    signal picked(var action)
    /// A row with `slider: true` is a volume-style slider (0..1, its value Backend.volume): this fires as it moves.
    signal slid(var action, real value)
    padding: 8
    implicitWidth: 260
    modal: false
    dim: false

    function openAt(item, x, y) {
        const win = item.Window.window
        const p = item.mapToItem(null, x, y)
        const right = p.x < (win ? win.width : 1000) / 2
        m.popup(item, right ? x : x - m.implicitWidth, y)
    }
    function openUnder(item) {
        const p = item.mapToItem(null, 0, item.height)
        const win = item.Window.window
        const below = !win || p.y + m.implicitHeight < win.height - 8
        m.popup(item, item.width - m.implicitWidth, below ? item.height + 4 : -m.implicitHeight - 4)
    }

    background: Rectangle {
        implicitWidth: m.implicitWidth
        radius: Theme.lgPlus
        color: Theme.seamless ? Qt.rgba(0, 0, 0, .9) : m.cs.surfaceContainerHigh
        border.width: 1
        border.color: Theme.seamless ? Theme.alpha(m.cs.fgSurface, .12) : Theme.alpha(m.cs.outlineVariant, 0.35)
        // Qt keeps window shortcuts from firing while a popup that closes on Escape is open, so the window's M does not
        // reach the player from here; one inside the popup does
        Shortcut { sequence: "M"; enabled: m.visible; onActivated: Backend.toggleMute() }
    }
    enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.fastEffects } }
    exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 90 } }

    Instantiator {
        model: m.entries
        delegate: MenuItem {
            id: it
            required property var modelData
            enabled: modelData !== null && modelData.enabled !== false
            height: modelData === null ? 9 : modelData.slider ? 56 : 48
            text: modelData ? modelData.label : ""
            onTriggered: if (modelData) m.picked(modelData.action)
            // Menu keeps the last hovered row current after the pointer leaves it; clear it, so no row looks focused.
            // Per row: a hover handler behind the rows never sees a pointer that went straight from a row to outside.
            onHoveredChanged: if (!hovered && m.itemAt(m.currentIndex) === it) m.currentIndex = -1
            contentItem: Item {
                Rectangle {
                    visible: it.modelData === null
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: 1
                    color: Theme.alpha(m.cs.outlineVariant, 0.5)
                }
                Row {
                    visible: it.modelData !== null && !it.modelData.slider
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 14
                    leftPadding: 4
                    Icon {
                        icon: it.modelData && it.modelData.checked !== undefined
                              ? (it.modelData.checked ? Icons.check : "")
                              : (it.modelData ? it.modelData.icon || "" : "")
                        size: 20
                        color: m.cs.fgSurfaceVariant
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        text: it.text
                        color: m.cs.fgSurface
                        opacity: it.enabled ? 1 : 0.38
                        font.pixelSize: Theme.labelLarge
                        font.weight: Font.Medium
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
            // the slider row keeps the menu open while it is dragged
            Row {
                parent: it.contentItem
                visible: it.modelData !== null && it.modelData.slider === true
                anchors.verticalCenter: parent.verticalCenter
                spacing: 14
                leftPadding: 4
                Icon {
                    icon: it.modelData && it.modelData.icon ? it.modelData.icon : ""
                    size: 20
                    color: m.cs.fgSurfaceVariant
                    anchors.verticalCenter: parent.verticalCenter
                }
                MSlider {
                    id: volume
                    cs: m.cs
                    width: Math.max(40, it.contentItem.width - 4 - 20 - 14 - 4) // what the row leaves: the item's own padding is already off contentItem, so this ends as far from the right edge as the icon starts from the left
                    anchors.verticalCenter: parent.verticalCenter
                    value: Backend.muted ? 0 : Backend.volume
                    onMoved: (v) => m.slid(it.modelData.action, v)
                }
                // keeps the slider on the volume while the menu is open (the M key mutes without touching it)
                Binding { target: volume; property: "value"; value: Backend.muted ? 0 : Backend.volume }
            }
            background: Rectangle {
                radius: Theme.md
                color: it.highlighted && it.modelData !== null ? Theme.alpha(m.cs.fgSurface, Theme.seamless ? .14 : 0.08) : "transparent"
            }
        }
        onObjectAdded: (i, o) => m.insertItem(i, o)
        onObjectRemoved: (i, o) => m.removeItem(o)
    }
}

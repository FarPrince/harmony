import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A small filled number box with an underline (the control panel's values): shows [value] while not being edited and
// commits a typed number once, on Enter or when focus leaves; the owner clamps it.
TextField {
    id: f
    property QtObject cs: Theme.lib
    property real value: 0
    property int decimals: 2
    signal submit(real v)
    width: 76
    horizontalAlignment: Text.AlignHCenter
    color: cs.fgSurface
    font.pixelSize: Theme.body
    selectByMouse: true
    topPadding: 10; bottomPadding: 10; leftPadding: 4; rightPadding: 4
    inputMethodHints: Qt.ImhFormattedNumbersOnly
    function fmt(v) { return Number(v).toFixed(decimals) }
    function commit() {
        const v = parseFloat(text.trim().replace(",", "."))
        if (!isNaN(v) && fmt(v) !== fmt(value)) submit(v)
        Qt.callLater(() => { if (!f.activeFocus) f.text = f.fmt(f.value) })
    }
    text: fmt(value)
    onValueChanged: if (!activeFocus) text = fmt(value)
    onAccepted: { commit(); focus = false }
    onActiveFocusChanged: if (!activeFocus) commit()
    background: Item {
        Rectangle { anchors.fill: parent; topLeftRadius: Theme.seamless ? Theme.md : Theme.xs; topRightRadius: topLeftRadius
                    bottomLeftRadius: Theme.seamless ? Theme.md : 0; bottomRightRadius: bottomLeftRadius; color: f.cs.surfaceContainerHighest }
        Rectangle {
            visible: !Theme.seamless
            anchors.bottom: parent.bottom
            width: parent.width
            height: f.activeFocus ? 2 : 1
            color: f.activeFocus ? f.cs.primary : f.cs.fgSurfaceVariant
        }
    }
}

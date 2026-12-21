import QtQuick
import Harmony

// Buttons are pills that squash into rounded squares while pressed. kind: filled, tonal, outlined, text.
Item {
    id: b
    property QtObject cs: Theme.lib
    property string kind: "filled"
    property string icon: ""
    property string text: ""
    property bool enabled_: true
    property real h: 44
    signal clicked()
    // Seamless has one tonal fill for both: a primary fill would be a solid white pill
    readonly property bool solid: kind === "filled" && !Theme.seamless
    readonly property color bgColor: solid ? cs.primary : kind === "filled" || kind === "tonal" ? cs.secondaryContainer : "transparent"
    readonly property color fg: solid ? cs.fgPrimary : kind === "filled" || kind === "tonal" ? cs.fgSecondaryContainer : cs.primary
    implicitHeight: h
    implicitWidth: row.implicitWidth + (icon !== "" ? 16 + 24 : 24 + 24)
    opacity: enabled_ ? 1 : 0.38

    Rectangle {
        anchors.fill: parent
        radius: Theme.seamless ? (area.pressed ? 6 : Theme.md) : area.pressed ? 14 : height / 2
        color: b.bgColor
        border.width: b.kind === "outlined" || Theme.seamless && b.kind !== "text" ? 1 : 0
        border.color: b.cs.outlineVariant
        Behavior on radius { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        StateLayer { tint: b.fg; hovered: area.containsMouse && b.enabled_; pressed: area.pressed }
    }
    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8
        Icon {
            visible: b.icon !== ""
            icon: b.icon
            size: 18
            color: b.fg
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            text: b.text
            color: b.fg
            font.pixelSize: 14
            font.weight: Font.DemiBold
            anchors.verticalCenter: parent.verticalCenter
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: b.enabled_
        cursorShape: Qt.PointingHandCursor
        onClicked: b.clicked()
    }
}

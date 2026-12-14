import QtQuick
import QtQuick.Controls.Basic
import Harmony

// A ListenBrainz history entry with no file in the library, laid out like a track row with what ListenBrainz knows about it
// (its cover picture, artist, album, length) and a cloud mark; it cannot be played, and a click opens its ListenBrainz
// details when they can be looked up ([clickable]).
Item {
    id: row
    property QtObject cs: Theme.lib
    property string title: ""
    property string artist: ""
    property string album: ""
    property string image: ""
    property string time: ""
    property string extra: ""
    property bool bold: false
    property bool showExtra: false
    property bool wide: true
    property bool clickable: false
    signal clicked()
    height: 60

    Rectangle {
        anchors.fill: parent
        anchors.topMargin: 2
        anchors.bottomMargin: 2
        radius: Theme.lgPlus
        color: "transparent"
        StateLayer { tint: row.cs.fgSurface; hovered: ma.containsMouse && row.clickable; pressed: ma.pressed && row.clickable }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        enabled: row.clickable
        hoverEnabled: true
        cursorShape: row.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: row.clicked()
    }

    Row {
        x: 8
        width: parent.width - 16
        height: parent.height
        spacing: 0
        Rectangle {
            width: 44
            height: 44
            radius: Theme.md
            anchors.verticalCenter: parent.verticalCenter
            color: row.cs.surfaceContainerHighest
            Icon { anchors.centerIn: parent; visible: pic.status !== Image.Ready; icon: Icons.musicNote; size: 20; color: Theme.alpha(row.cs.fgSurfaceVariant, .6) }
            RoundedImage {
                id: pic
                anchors.fill: parent
                radius: Theme.md
                sourceSize: Qt.size(88, 88)
                source: row.image
            }
        }
        Item { width: 14; height: 1 }
        readonly property real flexW: width - 44 - 14 - (row.showExtra ? 112 : 0) - 52 - 40
        Column {
            width: row.wide ? parent.flexW * 3 / 7 : parent.flexW
            anchors.verticalCenter: parent.verticalCenter
            Text {
                width: parent.width - 8
                text: row.title
                elide: Text.ElideRight
                color: row.cs.fgSurface
                font.pixelSize: Theme.body
                font.weight: Font.Medium
            }
            Text {
                visible: !row.wide
                width: parent.width - 8
                text: row.artist
                elide: Text.ElideRight
                color: row.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
        }
        Text {
            visible: row.wide
            width: row.wide ? parent.flexW * 2 / 7 : 0
            rightPadding: 8
            anchors.verticalCenter: parent.verticalCenter
            text: row.artist
            elide: Text.ElideRight
            color: row.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
        Text {
            visible: row.wide
            width: row.wide ? parent.flexW * 2 / 7 : 0
            rightPadding: 8
            anchors.verticalCenter: parent.verticalCenter
            text: row.album
            elide: Text.ElideRight
            color: row.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
        Text {
            visible: row.showExtra
            width: row.showExtra ? 112 : 0
            leftPadding: 8
            rightPadding: 8
            anchors.verticalCenter: parent.verticalCenter
            text: row.extra
            elide: Text.ElideRight
            color: row.cs.fgSurfaceVariant
            font.pixelSize: row.wide ? Theme.body : 12
            font.weight: row.bold ? Font.Bold : Font.Normal
        }
        Text {
            width: 52
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: row.time
            color: row.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
        Item {
            width: 40
            height: parent.height
            Icon { anchors.centerIn: parent; icon: Icons.cloudOutlined; size: 20; color: Theme.alpha(row.cs.fgSurfaceVariant, .7) }
            MouseArea { id: cloud; anchors.fill: parent; hoverEnabled: true }
            ToolTip.visible: cloud.containsMouse
            ToolTip.delay: 600
            ToolTip.text: "Not in your library"
        }
    }
}

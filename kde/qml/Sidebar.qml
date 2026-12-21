import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The navigation rail: open (labels) or collapsed (icons only); the width moves with a spring, the labels are only
// clipped and faded, never reflowed.
Item {
    id: side
    property QtObject cs: Theme.lib
    property bool extended: true
    /// False on a medium window, where the rail stays collapsed (Material 3): the toggle hides.
    property bool canExtend: true
    readonly property real openWidth: 236
    readonly property real closedWidth: 76
    property real w: extended ? openWidth : closedWidth
    Behavior on w { NumberAnimation { duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot } }
    width: Math.max(closedWidth, Math.min(openWidth + 6, w))
    readonly property real labelOpacity: Math.max(0, Math.min(1, (width - closedWidth) / (openWidth - closedWidth)))
    clip: true

    readonly property var meta: ({
        tracks: [Icons.musicNoteOutlined, Icons.musicNote, "Tracks"],
        albums: [Icons.albumOutlined, Icons.album, "Albums"],
        artists: [Icons.personOutline, Icons.person, "Artists"],
        genres: [Icons.sellOutlined, Icons.sell, "Genres"],
        added: [Icons.newReleasesOutlined, Icons.newReleases, "Recently added"],
        recent: [Icons.history, Icons.history, "Recently played"],
        most: [Icons.queueMusicOutlined, Icons.queueMusic, "Most played"],
        charts: [Icons.barChartOutlined, Icons.barChart, "Charts"],
        settings: [Icons.settingsOutlined, Icons.settings, "Settings"]
    })

    component NavItem: Item {
        id: ni
        property string kind: ""
        property int badge: 0
        readonly property bool sel: Nav.stack[0].kind === kind
        readonly property color fg: sel ? side.cs.fgSecondaryContainer : side.cs.fgSurfaceVariant
        width: side.width - 24
        height: 52 + 4
        Rectangle {
            y: 2
            width: parent.width
            height: 52
            radius: Theme.seamless ? Theme.md : height / 2
            // Seamless marks the current tab with a bar at the edge instead of a pill
            color: ni.sel && !Theme.seamless ? side.cs.secondaryContainer : "transparent"
            Behavior on color { ColorAnimation { duration: Theme.fastEffects } }
            StateLayer { tint: ni.fg; hovered: ma.containsMouse; pressed: ma.pressed }
            Rectangle {
                visible: Theme.seamless && ni.sel
                x: 2; width: 3; height: 24; radius: 1.5
                anchors.verticalCenter: parent.verticalCenter
                color: side.cs.fgSurface
            }
        }
        Icon {
            x: 14
            y: 2 + 14
            icon: ni.sel ? side.meta[ni.kind][1] : side.meta[ni.kind][0]
            color: ni.fg
        }
        Row {
            x: 14 + 24 + 14
            y: 2
            height: 52
            width: side.openWidth - 24 - 28 - 24 - 14
            opacity: side.labelOpacity
            visible: opacity > 0.01
            Text {
                width: parent.width - (ni.badge > 0 ? badgeText.implicitWidth : 0)
                anchors.verticalCenter: parent.verticalCenter
                text: side.meta[ni.kind][2]
                elide: Text.ElideRight
                color: ni.fg
                font.pixelSize: Theme.body
                font.weight: ni.sel ? Font.Bold : Font.Medium
            }
            Text {
                id: badgeText
                visible: ni.badge > 0
                anchors.verticalCenter: parent.verticalCenter
                text: ni.badge
                color: side.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
        }
        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Nav.go(ni.kind)
        }
        ToolTip.visible: side.labelOpacity < 0.5 && ma.containsMouse
        ToolTip.delay: 600
        ToolTip.text: side.meta[ni.kind][2]
    }

    Column {
        x: 12
        y: 12
        width: side.width - 24
        height: side.height - 24
        // collapse toggle, built like a nav item so it lines up exactly
        Item {
            width: 52
            height: 52 + 12
            opacity: side.canExtend ? 1 : 0
            enabled: side.canExtend
            Behavior on opacity { NumberAnimation { duration: Theme.effects } }
            Rectangle {
                width: 52; height: 52; radius: 26
                color: "transparent"
                StateLayer { tint: side.cs.fgSurfaceVariant; hovered: tma.containsMouse; pressed: tma.pressed }
            }
            Icon { x: 14; y: 14; icon: side.extended ? Icons.menuOpen : Icons.menu; color: side.cs.fgSurface }
            MouseArea {
                id: tma
                width: 52; height: 52
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Theme.set("sidebarCollapsed", side.extended)
            }
            ToolTip.visible: tma.containsMouse
            ToolTip.delay: 600
            ToolTip.text: side.extended ? "Collapse sidebar" : "Expand sidebar"
        }
        ListView {
            id: navList
            WheelScroll { flick: navList }
            width: parent.width
            height: parent.height - 64 - 56
            clip: true
            interactive: contentHeight > height
            model: Nav.visibleTabs
            delegate: NavItem {
                required property string modelData
                kind: modelData
                badge: modelData === "tracks" ? Backend.trackCount : 0
            }
        }
        NavItem { kind: "settings" }
    }
}

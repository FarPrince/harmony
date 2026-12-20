import QtQuick
import Harmony

// Lyrics settings: the size range (the other lines' size and the current line's), the alignment as a button group
// (like the background's), then tiles for the font and editing the current track's lyrics.
PanelPopup {
    id: lp
    title: "Lyrics settings"
    subtitle: "Configure behavior of the “Now playing”"
    width: 420
    signal editLyrics()
    signal pickFont()
    readonly property real small: Theme.get("np.lyricsSmall", 28)
    readonly property real big: Theme.get("np.lyricsBig", 64)
    readonly property string align: Theme.get("np.align", "start")
    readonly property var alignLabel: ({ start: "Start", center: "Center", end: "End" })
    readonly property var alignIcon: ({ start: Icons.formatAlignLeft, center: Icons.formatAlignCenter, end: Icons.formatAlignRight })

    // a full-width row: the icon on a rounded primary-container square, the title and the current choice
    component Tile: Item {
        id: tile
        property string icon: ""
        property string title: ""
        property string sub: ""
        signal clicked()
        x: -20
        width: lp.width
        height: 64
        StateLayer { tint: lp.cs.fgSurface; hovered: ma.containsMouse; pressed: ma.pressed }
        Rectangle {
            x: 20
            anchors.verticalCenter: parent.verticalCenter
            width: 48; height: 48
            radius: Theme.lgPlus
            color: Theme.seamless ? Theme.alpha(lp.cs.fgSurface, .12) : lp.cs.primaryContainer
            Icon { anchors.centerIn: parent; icon: tile.icon; color: Theme.seamless ? lp.cs.fgSurface : lp.cs.fgPrimaryContainer }
        }
        Column {
            x: 84
            width: parent.width - x - 20
            anchors.verticalCenter: parent.verticalCenter
            Text { width: parent.width; text: tile.title; color: lp.cs.fgSurface; font.pixelSize: Theme.body; elide: Text.ElideRight }
            Text { width: parent.width; text: tile.sub; color: lp.cs.fgSurfaceVariant; font.pixelSize: Theme.body; elide: Text.ElideRight }
        }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: tile.clicked() }
    }

    Text { text: "Lyrics size: " + Math.round(lp.small) + "/" + Math.round(lp.big); color: lp.cs.fgSurface; font.pixelSize: Theme.body }
    MRangeSlider {
        cs: lp.cs; width: parent.width; from: 12; to: 128; stepSize: 1
        first: Math.max(12, Math.min(128, lp.small)); second: Math.max(12, Math.min(128, lp.big))
        onMoved: (a, b) => { if (a !== lp.small) Theme.set("np.lyricsSmall", a); if (b !== lp.big) Theme.set("np.lyricsBig", b) }
    }
    Item {
        width: parent.width
        height: 18
        Text { text: "12"; color: lp.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
        Text { anchors.right: parent.right; text: "128"; color: lp.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
    }
    Text { topPadding: 6; text: "Lyrics alignment"; color: lp.cs.fgSurface; font.pixelSize: Theme.body }
    ConnectedButtonGroup {
        anchors.horizontalCenter: parent.horizontalCenter
        cs: lp.cs
        h: 40
        segments: ["start", "center", "end"].map(a => ({ value: a, label: lp.alignLabel[a], icon: lp.alignIcon[a] }))
        selected: lp.align
        onChanged: (v) => Theme.set("np.align", v)
    }
    Item { width: 1; height: 4 }
    Tile {
        icon: Icons.fontDownloadOutlined
        title: "Lyrics font family"
        sub: Theme.get("np.font", "") || "Default"
        onClicked: { lp.close(); lp.pickFont() }
    }
    Tile {
        visible: Backend.hasTrack
        icon: Icons.edit
        title: "Edit lyrics"
        sub: "Type or paste lyrics for the current track"
        onClicked: { lp.close(); lp.editLyrics() }
    }
}

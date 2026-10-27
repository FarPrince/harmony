import QtQuick
import Harmony

// Lyrics settings: the size range, alignment, font, and editing the current track's lyrics.
PanelPopup {
    id: lp
    title: "Lyrics settings"
    subtitle: "Configure behavior of the “Now playing”"
    signal editLyrics()
    signal pickFont()
    readonly property real small: Theme.get("np.lyricsSmall", 28)
    readonly property real big: Theme.get("np.lyricsBig", 64)
    Text { text: "Lyrics size: " + lp.small + "/" + lp.big; color: lp.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
    MSlider { cs: lp.cs; width: parent.width; from: 12; to: 96; stepSize: 1; value: lp.small; onMoved: (v) => Theme.set("np.lyricsSmall", Math.min(v, lp.big)) }
    MSlider { cs: lp.cs; width: parent.width; from: 12; to: 96; stepSize: 1; value: lp.big; onMoved: (v) => Theme.set("np.lyricsBig", Math.max(v, lp.small)) }
    Text { text: "Lyrics alignment"; color: lp.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
    ConnectedButtonGroup {
        cs: lp.cs
        h: 40
        segments: [{ value: "start", label: "Start", icon: Icons.formatAlignLeft }, { value: "center", label: "Center", icon: Icons.formatAlignCenter },
                   { value: "end", label: "End", icon: Icons.formatAlignRight }]
        selected: Theme.get("np.align", "start")
        onChanged: (v) => Theme.set("np.align", v)
    }
    SettingsRow {
        cs: lp.cs
        first: true
        last: true
        clickable: true
        icon: Icons.fontDownloadOutlined
        title: "Lyrics font family"
        subtitle: Theme.get("np.font", "") || "Default"
        onClicked: { lp.close(); lp.pickFont() }
    }
    PillButton {
        cs: lp.cs
        kind: "tonal"
        icon: Icons.edit
        text: "Edit lyrics"
        enabled_: Backend.hasTrack
        onClicked: { lp.close(); lp.editLyrics() }
    }
}

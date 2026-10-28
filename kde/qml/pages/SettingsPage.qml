import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import Harmony

// Settings, laid out as Flutter's: the library (folders, scanning, lyrics folders), visible tabs, appearance, Now
// playing, statistics tiles, the keyboard shortcuts and about. Every switch writes config.json straight away.
Flickable {
    id: page
    WheelScroll { flick: page }
    property QtObject cs: Theme.lib
    clip: true
    contentHeight: col.height + 48
    boundsBehavior: Flickable.StopAtBounds
    ScrollBar.vertical: ScrollBar { width: 8 }
    readonly property var folders: Backend.rev >= 0 && Backend.cfgRev >= 0 ? JSON.parse(Backend.folders()) : ({})
    readonly property var stats: Backend.rev >= 0 && Backend.scanning !== undefined ? JSON.parse(Backend.stats()) : ({})

    component Section: Text {
        topPadding: 28
        bottomPadding: 10
        leftPadding: 8
        color: page.cs.primary
        font.pixelSize: Theme.titleMedium
        font.weight: Font.Medium
    }
    // a segmented-list item with its own content (SettingsRow's end slot is a Row, which places its children itself)
    component Box: Rectangle {
        property bool first: false
        property bool last: false
        width: parent ? parent.width : 400
        color: page.cs.surfaceContainer
        topLeftRadius: first ? Theme.xl : Theme.xs + 1
        topRightRadius: topLeftRadius
        bottomLeftRadius: last ? Theme.xl : Theme.xs + 1
        bottomRightRadius: bottomLeftRadius
    }
    component Toggle: SettingsRow {
        id: tg
        property string key: ""
        property bool def: true
        cs: page.cs
        clickable: true
        onClicked: Theme.set(key, !sw.checked)
        MSwitch { id: sw; cs: page.cs; checked: Theme.get(tg.key, tg.def); onToggled: (on) => Theme.set(tg.key, on) }
    }

    // a library or lyrics folder: its icon, the path, a remove button
    component FolderRow: SettingsRow {
        id: fr
        required property string modelData
        signal remove()
        cs: page.cs
        implicitHeight: 52
        title: modelData
        icon: Icons.folder
        IconButton { cs: page.cs; icon: Icons.deleteOutline; tip: "Remove"; onClicked: fr.remove() }
    }
    // an accent choice: a circle that turns into a rounded square with a check when picked
    component Swatch: Rectangle {
        id: sw
        property bool selected: false
        property string icon: ""
        signal picked()
        readonly property color fg: Qt.color(color).hslLightness > .55 ? "black" : "white"
        width: 36; height: 36
        radius: selected ? 10 : 18
        Behavior on radius { NumberAnimation { duration: Theme.fastSpatial; easing.type: Easing.OutBack; easing.overshoot: Theme.fastOvershoot } }
        Icon {
            anchors.centerIn: parent
            visible: sw.selected || sw.icon !== ""
            icon: sw.selected ? Icons.check : sw.icon
            size: sw.selected ? 20 : 16
            color: sw.selected ? sw.fg : Theme.alpha(sw.fg, .8)
        }
        StateLayer { tint: sw.fg; hovered: sma.containsMouse; pressed: sma.pressed }
        MouseArea { id: sma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: sw.picked() }
    }

    FolderDialog { id: libDialog; title: "Add folder"; onAccepted: Backend.addFolder(selectedFolder.toString()) }
    FolderDialog { id: lyrDialog; title: "Add folder"; onAccepted: Backend.addLyricsFolder(selectedFolder.toString()) }

    Column {
        id: col
        x: 24
        y: 16
        width: Math.min(page.width - 48, 860)
        Text { text: "Settings"; color: page.cs.fgSurface; font.pixelSize: Theme.displaySmall }

        Section { text: "Library" }
        Column {
            width: parent.width
            spacing: 2
            SettingsRow {
                cs: page.cs
                first: true
                title: "Music folders"
                PillButton { cs: page.cs; icon: Icons.add; text: "Add folder"; onClicked: libDialog.open() }
            }
            SettingsRow { visible: page.folders.library.length === 0; cs: page.cs; title: "No folders added."; implicitHeight: 52 }
            Repeater {
                model: page.folders.library
                delegate: FolderRow { onRemove: Backend.removeFolder(modelData) }
            }
            SettingsRow {
                cs: page.cs
                title: "Refresh"
                subtitle: "Check for new & deleted files"
                PillButton { cs: page.cs; kind: "outlined"; icon: Icons.refresh; text: "Refresh"; enabled_: !Backend.scanning; onClicked: Backend.refresh() }
            }
            SettingsRow {
                cs: page.cs
                title: "Reindex"
                subtitle: "Build the media library database again"
                PillButton { cs: page.cs; kind: "outlined"; icon: Icons.restartAlt; text: "Reindex"; enabled_: !Backend.scanning; onClicked: reindexConfirm.open() }
            }
            Toggle { title: "Refresh on app launch"; key: "refreshOnStart" }
            Box {
                visible: Backend.scanning
                height: 72
                Row {
                    x: 16
                    width: parent.width - 32
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 16
                    LoadingShape { cs: page.cs; size: 40; anchors.verticalCenter: parent.verticalCenter }
                    Column {
                        width: parent.width - 56
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Text { text: "Scanning… " + Backend.scanDone + "/" + Backend.scanTotal; color: page.cs.fgSurface; font.pixelSize: Theme.body }
                        Rectangle {
                            width: parent.width; height: 8; radius: 4
                            color: page.cs.secondaryContainer
                            Rectangle { width: Backend.scanTotal > 0 ? parent.width * Backend.scanDone / Backend.scanTotal : 0; height: 8; radius: 4; color: page.cs.primary }
                        }
                    }
                }
            }
            Box {
                visible: !!page.stats.error
                height: err.implicitHeight + 28
                Text { id: err; x: 16; width: parent.width - 32; anchors.verticalCenter: parent.verticalCenter; text: page.stats.error || ""; color: page.cs.error; font.pixelSize: Theme.body; wrapMode: Text.Wrap }
            }
            SettingsRow {
                cs: page.cs
                title: "Extra lyrics folders"
                subtitle: "Lyrics are only ever searched locally: tags, files beside tracks, your library folders and these folders."
                PillButton { cs: page.cs; kind: "outlined"; icon: Icons.add; text: "Add folder"; onClicked: lyrDialog.open() }
            }
            Repeater {
                model: page.folders.lyrics
                delegate: FolderRow { icon: Icons.lyrics; onRemove: Backend.removeLyricsFolder(modelData) }
            }
            Toggle { title: "Look for lyrics files (.lrc / .txt) on this computer"; key: "lyricsFiles"; last: true }
        }

        Section { text: "Configure visible tabs" }
        Text { bottomPadding: 8; text: "Choose which tabs appear in the media library"; color: page.cs.fgSurfaceVariant; font.pixelSize: Theme.bodySmall }
        Column {
            width: parent.width
            spacing: 2
            Repeater {
                model: [["tracks", "Tracks"], ["albums", "Albums"], ["artists", "Artists"], ["genres", "Genres"],
                        ["added", "Recently added"], ["recent", "Recently played"], ["most", "Most played"]]
                delegate: SettingsRow {
                    id: tab
                    required property var modelData
                    required property int index
                    readonly property bool on: Nav.visibleTabs.indexOf(modelData[0]) >= 0
                    // the last visible tab can't be switched off
                    readonly property bool locked: on && Nav.visibleTabs.length === 1
                    function flip() {
                        if (locked) return
                        let v = Nav.visibleTabs.slice()
                        if (on) v = v.filter(t => t !== modelData[0])
                        else v.push(modelData[0])
                        Theme.set("tabs.known", Nav.tabs)
                        Theme.set("tabs", Nav.tabs.filter(t => v.indexOf(t) >= 0))
                    }
                    cs: page.cs
                    first: index === 0
                    last: index === 6
                    title: modelData[1]
                    clickable: !locked
                    onClicked: flip()
                    MSwitch { cs: page.cs; checked: tab.on; opacity: tab.locked ? .38 : 1; enabled: !tab.locked; onToggled: tab.flip() }
                }
            }
        }

        Section { text: "Appearance" }
        Column {
            width: parent.width
            spacing: 2
            SettingsRow {
                cs: page.cs
                first: true
                title: "Theme"
                ConnectedButtonGroup {
                    cs: page.cs
                    h: 40
                    segments: [{ value: "system", label: "System" }, { value: "dark", label: "Dark" }, { value: "light", label: "Light" }]
                    selected: Theme.get("theme", "system")
                    onChanged: (v) => Theme.set("theme", v)
                }
            }
            SettingsRow {
                cs: page.cs
                title: "Accent color"
                implicitHeight: 76
                Row {
                    id: swatches
                    spacing: 10
                    readonly property string desk: Backend.cfgRev >= 0 ? Backend.desktopAccent() : ""
                    readonly property bool follow: Theme.get("accentMode", "desktop") === "desktop"
                    Swatch {
                        color: swatches.desk || page.cs.surfaceContainerHighest
                        selected: swatches.follow
                        icon: Icons.desktopWindows
                        onPicked: Theme.set("accentMode", "desktop")
                    }
                    Repeater {
                        model: JSON.parse(Backend.accents())
                        delegate: Swatch {
                            required property string modelData
                            readonly property real argb: parseInt(modelData.slice(1), 16)
                            color: modelData
                            selected: !swatches.follow && Theme.get("accent", 0xFFE8A838) === argb
                            onPicked: { Theme.set("accent", argb); Theme.set("accentMode", "custom") }
                        }
                    }
                }
            }
            Toggle { title: "Dynamic color"; subtitle: "Tint the interface with the current cover art."; key: "dynamicColor"; last: true }
        }

        Section { text: "Now playing" }
        Column {
            width: parent.width
            spacing: 2
            Toggle { title: "Use color palette"; key: "np.palette"; first: true }
            Toggle { title: "Display upon playback"; key: "np.autoOpen"; def: false }
            Toggle { title: "Display audio format"; key: "np.audioFormat"; last: true }
        }

        Section { text: "Statistics" }
        Flow {
            width: parent.width
            spacing: 10
            Repeater {
                // the leading number of "1,234 tracks" and the like
                model: [[String(page.stats.tracks || "").split(" ")[0], "Tracks"], [String(page.stats.albums || "").split(" ")[0], "Albums"],
                        [String(page.stats.artists || "").split(" ")[0], "Artists"], [page.stats.duration || "", "Total length"],
                        [String(page.stats.plays || "").split(" ")[0], "Plays"]]
                // identical size and shape, alternating tones; a long value shrinks to fit instead of wrapping
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property color fg: index % 2 === 0 ? page.cs.fgPrimaryContainer : page.cs.fgTertiaryContainer
                    width: 168; height: 96
                    radius: Theme.xl
                    color: index % 2 === 0 ? page.cs.primaryContainer : page.cs.tertiaryContainer
                    Column {
                        x: 18
                        width: parent.width - 36
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            width: parent.width
                            text: modelData[0]
                            color: parent.parent.fg
                            font.pixelSize: Theme.headlineSmall
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: 10
                            maximumLineCount: 1
                        }
                        Text { width: parent.width; text: modelData[1]; color: Theme.alpha(parent.parent.fg, .8); font.pixelSize: Theme.bodySmall; elide: Text.ElideRight }
                    }
                }
            }
        }

        Section { text: "Keyboard shortcuts" }
        Column {
            width: parent.width
            spacing: 2
            Repeater {
                id: keys
                model: [["Space", "Play / pause"], ["← / →", "Seek ±5 s"], ["Shift + ← / →", "Previous / next"],
                        ["↑ / ↓", "Volume"], ["M", "Mute"], ["S", "Toggle shuffle"], ["R", "Cycle repeat"],
                        ["L", "Open lyrics"], ["Q", "Open queue"], ["Ctrl + ← / →", "Back / forward between pages"],
                        ["B", "Collapse / expand sidebar"], ["/  or  Ctrl + F", "Focus search"], ["Esc", "Clear the selection, else back"]]
                delegate: Box {
                    required property var modelData
                    required property int index
                    height: 48
                    first: index === 0
                    last: index === keys.count - 1
                    Text { x: 16; width: 168; anchors.verticalCenter: parent.verticalCenter; text: modelData[0]; color: page.cs.fgSurface; font.family: "monospace"; font.pixelSize: Theme.body }
                    Text { x: 192; anchors.verticalCenter: parent.verticalCenter; text: modelData[1]; color: page.cs.fgSurface; font.pixelSize: Theme.body }
                }
            }
        }

        Section { text: "About" }
        Text {
            width: parent.width
            text: "Harmony — a Linux music player modelled on Harmonoid v0.3.32, reconstructed from analysis of the installed binary."
            color: page.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
            wrapMode: Text.Wrap
        }
    }

    ConfirmDialog {
        id: reindexConfirm
        cs: page.cs
        title: "Reindex"
        text: "This clears the media library database and reads every file again. Use “Refresh” to check only for added or removed files."
        accept: "Reindex"
        onAccepted: Backend.reindex()
    }
}

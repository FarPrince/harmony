import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import Harmony

// Settings: library folders and scanning, lyrics folders, visible tabs, appearance, Now playing, statistics and the
// keyboard shortcuts. Every switch writes config.json straight away.
Flickable {
    id: page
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
        leftPadding: 4
        color: page.cs.primary
        font.pixelSize: Theme.titleSmall
        font.weight: Font.Bold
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

    FolderDialog { id: libDialog; title: "Add folder"; onAccepted: Backend.addFolder(selectedFolder.toString()) }
    FolderDialog { id: lyrDialog; title: "Add folder"; onAccepted: Backend.addLyricsFolder(selectedFolder.toString()) }

    Column {
        id: col
        x: 24
        y: 16
        width: Math.min(page.width - 48, 860)
        Text { text: "Settings"; color: page.cs.fgSurface; font.pixelSize: Theme.displaySmall; font.weight: Font.Bold }

        Section { text: "Library" }
        Column {
            width: parent.width
            spacing: 2
            SettingsRow {
                cs: page.cs
                first: true
                title: "Music folders"
                subtitle: page.folders.library.length === 0 ? "No folders added." : ""
                icon: Icons.folder
                PillButton { cs: page.cs; kind: "tonal"; icon: Icons.add; text: "Add folder"; onClicked: libDialog.open() }
            }
            Repeater {
                model: page.folders.library
                delegate: SettingsRow {
                    required property string modelData
                    cs: page.cs
                    title: modelData
                    icon: Icons.folderOpen
                    IconButton { cs: page.cs; icon: Icons.close; tip: "Remove"; onClicked: Backend.removeFolder(modelData) }
                }
            }
            SettingsRow {
                cs: page.cs
                title: Backend.scanning ? "Scanning… " + Backend.scanDone + "/" + Backend.scanTotal : "Refresh"
                subtitle: "Check for new & deleted files"
                icon: Icons.refresh
                clickable: !Backend.scanning
                onClicked: Backend.refresh()
                LoadingShape { visible: Backend.scanning; cs: page.cs; size: 30 }
            }
            SettingsRow {
                cs: page.cs
                title: "Reindex"
                subtitle: "Build the media library database again"
                icon: Icons.restartAlt
                clickable: !Backend.scanning
                onClicked: reindexConfirm.open()
            }
            Toggle { title: "Refresh on app launch"; key: "refreshOnStart"; last: true }
        }

        Section { text: "Lyrics" }
        Column {
            width: parent.width
            spacing: 2
            SettingsRow {
                cs: page.cs
                first: true
                title: "Extra lyrics folders"
                subtitle: "Lyrics are only ever searched locally: tags, files beside tracks, your library folders and these folders."
                icon: Icons.lyrics
                PillButton { cs: page.cs; kind: "tonal"; icon: Icons.add; text: "Add folder"; onClicked: lyrDialog.open() }
            }
            Repeater {
                model: page.folders.lyrics
                delegate: SettingsRow {
                    required property string modelData
                    cs: page.cs
                    title: modelData
                    icon: Icons.folderOpen
                    IconButton { cs: page.cs; icon: Icons.close; tip: "Remove"; onClicked: Backend.removeLyricsFolder(modelData) }
                }
            }
            Toggle { title: "Read .lrc and .txt files"; subtitle: "Beside tracks, in the library folders and in the folders above"; key: "lyricsFiles"; last: true }
        }

        Section { text: "Configure visible tabs" }
        Flow {
            width: parent.width
            spacing: 8
            Repeater {
                model: [["tracks", "Tracks"], ["albums", "Albums"], ["artists", "Artists"], ["genres", "Genres"],
                        ["added", "Recently added"], ["recent", "Recently played"], ["most", "Most played"]]
                delegate: PillButton {
                    required property var modelData
                    readonly property bool on: Nav.visibleTabs.indexOf(modelData[0]) >= 0
                    cs: page.cs
                    kind: on ? "filled" : "outlined"
                    icon: on ? Icons.check : ""
                    text: modelData[1]
                    onClicked: {
                        let v = Nav.visibleTabs.slice()
                        if (on) { if (v.length > 1) v = v.filter(t => t !== modelData[0]) }
                        else v.push(modelData[0])
                        Theme.set("tabs.known", Nav.tabs)
                        Theme.set("tabs", Nav.tabs.filter(t => v.indexOf(t) >= 0))
                    }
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
                icon: Icons.darkMode
                ConnectedButtonGroup {
                    cs: page.cs
                    h: 40
                    segments: [{ value: "system", label: "System" }, { value: "light", label: "Light" }, { value: "dark", label: "Dark" }]
                    selected: Theme.get("theme", "system")
                    onChanged: (v) => Theme.set("theme", v)
                }
            }
            SettingsRow {
                cs: page.cs
                title: "Accent color"
                icon: Icons.palette
                implicitHeight: 76
                Row {
                    spacing: 8
                    readonly property string desk: Backend.cfgRev >= 0 ? Backend.desktopAccent() : ""
                    readonly property bool follow: Theme.get("accentMode", "desktop") === "desktop"
                    Rectangle {
                        visible: parent.desk !== ""
                        width: 36; height: 36; radius: 18
                        color: parent.desk || "gray"
                        border.width: parent.follow ? 3 : 0
                        border.color: page.cs.fgSurface
                        Icon { anchors.centerIn: parent; icon: Icons.desktopWindows; size: 18; color: "white" }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Theme.set("accentMode", "desktop") }
                        ToolTip.visible: false
                    }
                    Repeater {
                        model: JSON.parse(Backend.accents())
                        delegate: Rectangle {
                            required property string modelData
                            readonly property real argb: parseInt(modelData.slice(1), 16)
                            readonly property bool on: !parent.follow && Theme.get("accent", 0xFFE8A838) === argb
                            width: 36; height: 36; radius: on ? 12 : 18
                            color: modelData
                            border.width: on ? 3 : 0
                            border.color: page.cs.fgSurface
                            Behavior on radius { NumberAnimation { duration: Theme.fastSpatial } }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { Theme.set("accent", parent.argb); Theme.set("accentMode", "custom") }
                            }
                        }
                    }
                }
            }
            Toggle { title: "Dynamic color"; subtitle: "Take the colors from the cover of the playing song"; key: "dynamicColor"; last: true }
        }

        Section { text: "Now playing" }
        Column {
            width: parent.width
            spacing: 2
            SettingsRow {
                cs: page.cs
                first: true
                title: "Background"
                icon: Icons.image
                ConnectedButtonGroup {
                    cs: page.cs
                    h: 40
                    segments: [{ value: "frosty", label: "Frosty (animated)" }, { value: "gradient", label: "Gradient" }, { value: "images", label: "Images" }]
                    selected: ["gradient", "images"].indexOf(Theme.get("np.background", "frosty")) >= 0 ? Theme.get("np.background", "frosty") : "frosty"
                    onChanged: (v) => Theme.set("np.background", v)
                }
            }
            SettingsRow {
                cs: page.cs
                title: "Modify background images"
                subtitle: { const n = Theme.get("np.images", []).length; return n === 0 ? "None added" : n === 1 ? "1 image" : n + " images" }
                icon: Icons.imageOutlined
                clickable: true
                onClicked: bgImages.open()
            }
            Toggle { title: "Use color palette"; key: "np.palette" }
            Toggle { title: "Display upon playback"; key: "np.autoOpen"; def: false }
            Toggle { title: "Display audio format"; key: "np.audioFormat"; last: true }
        }

        Section { text: "Statistics" }
        SettingsRow {
            cs: page.cs
            first: true
            last: true
            title: [page.stats.tracks, page.stats.albums, page.stats.artists, page.stats.genres].join(" · ")
            subtitle: page.stats.duration + " · " + page.stats.plays
            icon: Icons.insights
        }

        Section { text: "Keyboard shortcuts" }
        Column {
            width: parent.width
            spacing: 2
            Repeater {
                model: [["Space", "Play / pause"], ["← / →", "Seek 5 s"], ["Shift + ← / →", "Previous / next track"],
                        ["↑ / ↓", "Volume"], ["M, S, R", "Mute, shuffle, repeat"], ["L, Q", "Now playing on lyrics, or on the queue"],
                        ["B", "Collapse or expand the sidebar"], ["/ or Ctrl + F", "Focus search"],
                        ["Ctrl + ← / →", "Back / forward between pages"], ["Esc", "Clear the selection, else back"]]
                delegate: SettingsRow {
                    required property var modelData
                    required property int index
                    cs: page.cs
                    implicitHeight: 52
                    first: index === 0
                    last: index === 9
                    title: modelData[1]
                    Text { text: modelData[0]; color: page.cs.fgSurfaceVariant; font.pixelSize: Theme.body; font.weight: Font.DemiBold }
                }
            }
        }

        Section { text: "About" }
        SettingsRow {
            cs: page.cs
            first: true
            last: true
            title: "Harmony"
            subtitle: "A local music player for the Linux desktop. This build: Qt Quick UI on a Rust core (libmpv for playback)."
            icon: Icons.musicNote
        }
    }

    BgImagesDialog { id: bgImages; cs: page.cs }
    ConfirmDialog {
        id: reindexConfirm
        cs: page.cs
        title: "Reindex"
        text: "This clears the media library database and reads every file again. Use “Refresh” to check only for added or removed files."
        accept: "Reindex"
        onAccepted: Backend.reindex()
    }
}

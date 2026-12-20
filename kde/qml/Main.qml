import QtQuick
import QtQuick.Window
import QtQuick.Controls.Basic
import Harmony

// The window: the sidebar and the page, Now playing over them (it fades in over the whole area above the play bar,
// the sidebar sliding away), the play bar below both, and the menus, panels and dialogs.
ApplicationWindow {
    id: win
    width: 1280
    height: 820
    minimumWidth: 360
    minimumHeight: 480
    // shown from Component.onCompleted, once the size it was closed at is back (else it opened at 1280×820 and jumped)
    visible: false
    title: "Harmony"
    color: Theme.lib.surface

    // Material 3 window size classes: a navigation bar on a compact window, a collapsed rail on a medium one, the rail
    // the user chose (open or collapsed) from expanded up
    Binding { target: Theme; property: "windowWidth"; value: win.width }
    LayoutMotion { id: navMode; source: Theme.compact ? "bar" : Theme.medium ? "rail" : "open" }
    /// 1 while the navigation bar replaces the rail (the rail slides out, the bar rises in)
    property real barT: navMode.value === "bar" ? 1 : 0
    Behavior on barT { Spring {} }
    /// 0 while Now playing hides the navigation bar. It springs with the play bar's own height (the same curve,
    /// started in the same change), so the bar's top edge, which sits on the navigation bar, moves one way only.
    property real navShown: Nav.npOpen ? 0 : 1
    Behavior on navShown { Spring {} }
    readonly property bool np: Nav.npOpen && Backend.hasTrack
    /// On screen (focused or not): the live position, lyrics and animations run; minimized or hidden they rest.
    readonly property bool inUse: visible && visibility !== Window.Minimized && visibility !== Window.Hidden

    SystemPalette { id: sys; colorGroup: SystemPalette.Active }
    Component.onCompleted: {
        Backend.init()
        Backend.setSystemDark(sys.window.hslLightness < 0.5)
        Backend.setWindowInUse(inUse)
        Backend.setWindowFocused(active)
        // only now, so the first colors already know a dark desktop (else they faded from light to dark at startup)
        Theme.backend = Backend
        const size = Qt.application.arguments.indexOf("--size")
        if (size > 0) {
            const wh = Qt.application.arguments[size + 1].split("x")
            win.width = Number(wh[0]); win.height = Number(wh[1])
        } else {
            // the size it was closed at (the unmaximized one, so un-maximizing goes back to it)
            const saved = Theme.get("window", {})
            if (saved.width >= minimumWidth && saved.height >= minimumHeight) { win.width = saved.width; win.height = saved.height }
        }
        normalW = win.width; normalH = win.height
        if (size <= 0 && Theme.get("window", {}).maximized === true) win.showMaximized()
        else win.show()
    }
    // the size of the window while it is neither maximized nor full screen: what is saved, and restored next time
    property int normalW: 0
    property int normalH: 0
    // taken once the size has settled: maximizing may change the size a moment before the visibility says so
    Timer {
        id: keepNormal
        interval: 250
        onTriggered: if (win.visibility === Window.Windowed && win.width > 0 && win.height > 0) {
            win.normalW = win.width; win.normalH = win.height
        }
    }
    onWidthChanged: keepNormal.restart()
    onHeightChanged: keepNormal.restart()
    onInUseChanged: Backend.setWindowInUse(inUse)
    onActiveChanged: Backend.setWindowFocused(active)
    Connections {
        target: sys
        function onPaletteChanged() { Backend.setSystemDark(sys.window.hslLightness < 0.5) }
    }
    Connections {
        target: Backend
        function onRaiseRevChanged() { win.show(); win.raise(); win.requestActivate() }
        function onQuittingChanged() { if (Backend.quitting) win.close() }
        function onToastRevChanged() { toast.show(Backend.toastText) }
        function onHasTrackChanged() { if (!Backend.hasTrack) Nav.npOpen = false }
    }
    onClosing: {
        if (visibility === Window.Windowed) { normalW = width; normalH = height }
        // one setting, so closing sends the config through once
        if (normalW > 0 && normalH > 0)
            Theme.set("window", { width: normalW, height: normalH, maximized: visibility === Window.Maximized })
        Backend.flush()
    }

    // 0 = library, 1 = Now playing: everything that cross-fades between the two hangs off this one value.
    // As Flutter's: one linear clock over 420 ms (a reversal takes only the time already run); the cross-fades follow
    // it on the emphasized curve, the sidebar on easeInOutCubic over its first 70%.
    property real npLin: 0
    readonly property real npT: Theme.emphasize(npLin)
    readonly property real sideT: Theme.inOutCubic(Math.min(1, npLin / .7))
    NumberAnimation { id: npRun; target: win; property: "npLin" }
    onNpTChanged: { Nav.npProgress = npT; Theme.npProgress = npT }
    onNpChanged: {
        npRun.stop()
        npRun.to = np ? 1 : 0
        npRun.duration = 420 * Math.abs(npRun.to - npLin)
        npRun.start()
        flight.start(np)
    }

    // ── Seamless: one backdrop from the playing cover's colors, under the library and Now playing alike ──
    Loader { anchors.fill: parent; active: Theme.seamless; sourceComponent: SeamlessBackdrop {} }

    // ── Now playing's background, under everything; a new style fades in over the old one, which then unloads ──
    Item {
        id: npBg
        anchors.fill: parent
        visible: win.npT > 0
        opacity: win.npT
        // Seamless takes the Frosty look (the moving blur of the cover) unless Images or Gradient is picked in Settings
        readonly property string style: Theme.seamless ? (["images", "gradient"].indexOf(Theme.get("np.background", "frosty")) >= 0 ? Theme.get("np.background", "frosty") : "frosty") : Theme.get("np.background", "frosty")
        property Loader front: bgA
        function comp(s) { return ({ gradient: gradientBg, images: imagesBg })[s] || frostyBg }
        onStyleChanged: {
            const back = front === bgA ? bgB : bgA
            back.sourceComponent = comp(style)
            back.z = 1
            front.z = 0
            back.opacity = 0
            front = back
            styleFade.restart()
        }
        Component.onCompleted: bgA.sourceComponent = comp(style) // set once, not bound: the old layer stays as it is
        Loader { id: bgA; anchors.fill: parent; active: win.npT > 0; sourceComponent: null }
        Loader { id: bgB; anchors.fill: parent; active: win.npT > 0; sourceComponent: null }
        SequentialAnimation {
            id: styleFade
            NumberAnimation { target: npBg.front; property: "opacity"; to: 1; duration: 700; easing.type: Easing.InOutCubic }
            ScriptAction { script: (npBg.front === bgA ? bgB : bgA).sourceComponent = null }
        }
    }
    Component { id: frostyBg; FrostyBackground { running: win.np } }
    Component { id: imagesBg; ImagesBackground { running: win.np } }
    Component {
        id: gradientBg
        Rectangle {
            color: Theme.lib.surface
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.alpha(Theme.lib.primary, Theme.seamless ? .5 : .28) }
                    GradientStop { position: 0.7; color: "transparent" }
                }
            }
            // Seamless: a veil over the cover's glow, deeper toward the bottom, as on its other backgrounds
            Rectangle {
                anchors.fill: parent
                visible: Theme.seamless
                gradient: Gradient {
                    GradientStop { position: 0; color: Qt.rgba(0, 0, 0, .35) }
                    GradientStop { position: .5; color: Qt.rgba(0, 0, 0, .45) }
                    GradientStop { position: 1; color: Qt.rgba(0, 0, 0, .6) }
                }
            }
        }
    }

    Item {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: bar.top

        // the library: the sidebar slides away in the first part of the transition, the page fades
        Sidebar {
            id: sidebar
            height: parent.height
            extended: navMode.value === "open" && !Theme.get("sidebarCollapsed", false)
            canExtend: navMode.value === "open"
            x: -width * Math.min(1, win.sideT + win.barT)
            visible: win.npT < 1 && win.barT < 1
        }
        Item {
            id: library
            // the page follows the rail out twice as fast as it slides (as before), and fills the window once it is gone
            anchors.left: parent.left
            anchors.leftMargin: (1 - win.barT) * (sidebar.width - 2 * sidebar.width * win.sideT)
            anchors.right: parent.right
            height: parent.height
            opacity: 1 - win.npT
            visible: win.npT < 1
            enabled: !win.np

            // top bar: back, forward, search, the scan's progress
            Row {
                id: topBar
                x: Theme.margin
                y: 12
                height: 52
                spacing: 8
                IconButton {
                    visible: Nav.stack.length > 1
                    tonal: true; icon: Icons.arrowBack; tip: "Back"; w: 44; h: 44
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Nav.back()
                }
                IconButton {
                    visible: Nav.canGoForward
                    tonal: true; icon: Icons.arrowForward; tip: "Forward (Ctrl+→)"; w: 44; h: 44
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: Nav.historyForward()
                }
                TextField {
                    id: search
                    width: Math.min(560, library.width - 2 * Theme.margin - (Nav.stack.length > 1 ? 52 : 0) - (Nav.canGoForward ? 52 : 0) - (Backend.scanning ? 160 : 0))
                    height: 52
                    anchors.verticalCenter: parent.verticalCenter
                    placeholderText: "Search tracks, albums, artists"
                    placeholderTextColor: Theme.lib.fgSurfaceVariant
                    color: Theme.lib.fgSurface
                    font.pixelSize: Theme.body + 2
                    leftPadding: 52
                    rightPadding: 44
                    selectByMouse: true
                    // the results follow once typing pauses: each one costs a frame or more, so keys queued up behind them
                    onTextEdited: searchDelay.restart()
                    Timer { id: searchDelay; interval: 120; onTriggered: Nav.search(search.text) }
                    Keys.onEscapePressed: { focus = false; library.forceActiveFocus() }
                    background: Rectangle {
                        radius: height / 2
                        color: Theme.lib.surfaceContainerHigh
                        border.width: search.activeFocus ? 2 : 0
                        border.color: Theme.lib.primary
                    }
                    Icon { x: 16; anchors.verticalCenter: parent.verticalCenter; icon: Icons.search; color: Theme.lib.fgSurfaceVariant }
                    IconButton {
                        visible: search.text !== ""
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        icon: Icons.close
                        onClicked: { searchDelay.stop(); search.text = ""; Nav.search("") }
                    }
                    Connections {
                        target: Nav
                        function onStackChanged() { if (Nav.dest.kind !== "search" && search.text !== "") { searchDelay.stop(); search.text = "" } }
                    }
                }
                Row {
                    visible: Backend.scanning
                    spacing: 10
                    anchors.verticalCenter: parent.verticalCenter
                    Item { width: 8; height: 1 }
                    LoadingShape { size: 30 }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Backend.scanTotal === 0 ? "Scanning…" : Backend.scanDone + " / " + Backend.scanTotal
                        color: Theme.lib.fgSurfaceVariant
                    }
                }
            }

            // The page. As Flutter's AnimatedSwitcher: a new one (a fresh copy, even of the same kind) fades in and rises a
            // little over the old one, which fades out and then unloads.
            Item {
                id: pages
                anchors.top: topBar.bottom
                anchors.topMargin: 4
                width: parent.width
                height: parent.height - y
                // Seamless: the page fades out toward its top and bottom edges, as Now playing's lyrics and queue do
                layer.enabled: Theme.seamless
                layer.effect: EdgeFade { edge: 56 }
                property PageSlot front: pa
                property string lastKind: ""
                readonly property var dest: Nav.dest
                onDestChanged: {
                    // refining a search updates the results in place: fading them in again on every key felt slow
                    if (dest.kind === "search" && lastKind === "search") front.dest = dest
                    else show(dest)
                    lastKind = dest.kind
                }
                Component.onCompleted: { lastKind = dest.kind; pa.dest = dest; pa.active = true }
                function show(d) {
                    swap.stop() // a page still fading in becomes the old one from where it is
                    const back = front === pa ? pb : pa
                    back.active = false
                    back.dest = d
                    back.active = true
                    back.z = 1
                    front.z = 0
                    front = back
                    swap.start()
                }
                PageSlot { id: pa }
                PageSlot { id: pb }
                ParallelAnimation {
                    id: swap
                    readonly property PageSlot old: pages.front === pa ? pb : pa
                    NumberAnimation { target: pages.front; property: "opacity"; from: 0; to: 1; duration: 260; easing.type: Easing.OutCubic }
                    NumberAnimation { target: pages.front; property: "y"; from: pages.height * .025; to: 0; duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot }
                    NumberAnimation { target: swap.old; property: "opacity"; to: 0; duration: 260; easing.type: Easing.OutQuad }
                    NumberAnimation { target: swap.old; property: "y"; to: pages.height * .025; duration: 260; easing.type: Easing.InCubic }
                    onFinished: swap.old.active = false
                }
            }
            component PageSlot: Loader {
                id: slot
                property var dest: null
                width: pages.width
                height: pages.height
                enabled: pages.front === slot
                active: false
                sourceComponent: {
                    switch (dest ? dest.kind : "") {
                    case "albums": case "artists": case "genres": return gridPage
                    case "settings": return settingsPage
                    case "charts": return chartsPage
                    default: return trackPage
                    }
                }
                Component { id: trackPage; TrackPage { kind: slot.dest.kind; arg: slot.dest.arg } }
                Component { id: gridPage; GridPage { kind: slot.dest.kind } }
                Component { id: settingsPage; SettingsPage {} }
                Component { id: chartsPage; ChartsPage {} }
            }

            SelectionBar {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 8
            }
        }

        Loader {
            anchors.fill: parent
            active: Backend.hasTrack && win.npT > 0
            visible: win.npT > 0
            opacity: win.npT
            enabled: win.np
            sourceComponent: NowPlaying {}
        }
    }

    PlayerBar {
        id: bar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: navBar.top
        onClosePanels: { audioPanel.close(); lyricsPanel.close(); audioInfo.close() }
        onOpenAudioInfo: (item) => win.showAudioInfo(item)
        onOpenAudioPanel: (item) => audioPanel.openOver(item)
        onOpenLyricsPanel: (item) => lyricsPanel.openOver(item)
    }

    // a compact window's navigation bar, under the play bar; it slides away while Now playing is open
    NavBar {
        id: navBar
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        meta: sidebar.meta
        reveal: win.barT * win.navShown
    }

    // the cover, title and artists gliding between the play bar and Now playing, over both
    Flight { id: flight; anchors.fill: parent }

    // a press anywhere outside the search field takes the keyboard focus back from it (as Escape does), so Space
    // plays and pauses again instead of typing into the field; the press itself still reaches what is under it
    Item {
        anchors.fill: parent
        z: 1000
        PointHandler {
            acceptedButtons: Qt.AllButtons
            onActiveChanged: {
                if (!active || !search.activeFocus) return
                const p = search.mapFromItem(null, point.scenePressPosition.x, point.scenePressPosition.y)
                if (!search.contains(p)) { search.focus = false; library.forceActiveFocus() }
            }
        }
    }

    Toast {
        id: toast
        x: Theme.margin
        y: win.height - bar.height - navBar.height - height - 8
    }

    // ── menus, panels, dialogs ──
    AudioPanel { id: audioPanel; cs: Theme.bar; onEditImages: { bgImagesDialog.cs = Nav.npOpen ? Theme.np : Theme.lib; bgImagesDialog.open() } }
    BgImagesDialog { id: bgImagesDialog }
    LyricsPanel { id: lyricsPanel; cs: Theme.bar; onEditLyrics: lyricsEditor.edit(Backend.curIndex); onPickFont: { fontPicker.cs = Nav.npOpen ? Theme.np : Theme.lib; fontPicker.pick() } }
    FontPicker { id: fontPicker }
    AudioInfo { id: audioInfo }
    InfoDialog { id: infoDialog }
    TagEditor { id: tagEditor }
    LyricsEditor { id: lyricsEditor }
    Component { id: lbDetails; LbDetails {} }

    function showAudioInfo(item) {
        audioInfo.cs = Nav.npOpen ? Theme.np : Theme.bar
        audioInfo.openOver(item)
    }
    function showTrackInfo(track) {
        const t = JSON.parse(Backend.trackInfo(track))
        const rows = [["Title", t.title], ["Artist", t.artist], ["Album", t.album], ["Album artist", t.albumArtist], ["Genre", t.genre]]
        if (t.year) rows.push(["Year", String(t.year)])
        if (t.trackNo) rows.push(["Track", String(t.trackNo) + (t.discNo ? " · disc " + t.discNo : "")])
        rows.push(["Length", t.time])
        rows.push(["Format", t.format + (t.bitrate ? " · " + Math.round(t.bitrate / 1000) + " kb/s" : "") + (t.sampleRate ? " · " + (t.sampleRate / 1000) + " kHz" : "")])
        rows.push(["Plays", String(t.plays)])
        rows.push(["Lyrics", t.lyricsSource === "tag" ? "From the tags" : t.lyricsSource ? t.lyricsSource : "None"])
        rows.push(["Path", t.path])
        infoDialog.cs = Theme.lib
        infoDialog.title = "Track info"
        infoDialog.rows = rows
        infoDialog.open()
    }

    HMenu {
        id: trackMenu
        property int track: -1
        property var list: null
        property int row: 0
        property var info: ({})
        entries: [
            { label: "Play", icon: Icons.playArrow, action: "play" },
            { label: "Play next", icon: Icons.queuePlayNext, action: "next" },
            { label: "Add to queue", icon: Icons.queueMusic, action: "queue" },
            null,
            { label: "Go to album", icon: Icons.album, action: "album" },
        ].concat((trackMenu.info.artists || []).map(a => ({ label: "Go to " + a, icon: Icons.person, action: "artist:" + a })))
         .concat([
            { label: "Go to genre", icon: Icons.sell, action: "genre" },
            null,
            { label: "Edit tags", icon: Icons.edit, action: "tags" },
            { label: "Edit lyrics", icon: Icons.lyrics, action: "lyrics" },
            { label: "Track info", icon: Icons.infoOutline, action: "info" },
        ]).concat(Nav.lbLookups && trackMenu.info.artists && trackMenu.info.artists.length && !String(trackMenu.info.artists[0]).startsWith("Unknown")
            ? [{ label: "ListenBrainz details", icon: Icons.queryStats, action: "listenbrainz" }] : [])
         .concat([
            { label: "Select", icon: Icons.checkCircleOutline, action: "select" },
        ])
        onPicked: (a) => {
            const one = JSON.stringify([trackMenu.track])
            if (a === "play") Nav.act("playFrom", trackMenu.list ? trackMenu.list.ids : one, trackMenu.list ? trackMenu.row : 0)
            else if (a === "next") Nav.act("next", one, 0)
            else if (a === "queue") Nav.act("queue", one, 0)
            else if (a === "album") Nav.go("album", trackMenu.info.albumKey)
            else if (a.startsWith("artist:")) Nav.go("artist", a.slice(7))
            else if (a === "genre") Nav.go("genre", trackMenu.info.genre)
            else if (a === "tags") tagEditor.edit([trackMenu.track], false)
            else if (a === "lyrics") lyricsEditor.edit(trackMenu.track)
            else if (a === "info") win.showTrackInfo(trackMenu.track)
            else if (a === "listenbrainz") {
                const t = trackMenu.info
                Nav.lbDetails(t.artists[0], t.title, t.album && !String(t.album).startsWith("Unknown") ? t.album : "")
            }
            else if (a === "select") Nav.toggleSelected({ kind: "track", key: String(trackMenu.track), label: trackMenu.info.title }, trackMenu.list, trackMenu.row)
        }
    }
    HMenu {
        id: selMenu
        entries: [
            { label: "Play", icon: Icons.playArrow, action: "play" },
            { label: "Shuffle", icon: Icons.shuffle, action: "shuffle" },
            { label: "Play next", icon: Icons.queuePlayNext, action: "next" },
            { label: "Add to queue", icon: Icons.queueMusic, action: "queue" },
            null,
            { label: "Clear selection", icon: Icons.close, action: "clear" },
        ]
        onPicked: (a) => {
            if (a !== "clear") Nav.act(a, Nav.selectionTracks(), 0)
            Nav.clearSelection()
        }
    }
    HMenu {
        id: tileMenu
        property string kind: ""
        property string key: ""
        entries: [
            { label: "Play", icon: Icons.playArrow, action: "play" },
            { label: "Shuffle", icon: Icons.shuffle, action: "shuffle" },
            { label: "Play next", icon: Icons.queuePlayNext, action: "next" },
            { label: "Add to queue", icon: Icons.queueMusic, action: "queue" },
            null,
            { label: "Select", icon: Icons.checkCircleOutline, action: "select" },
        ].concat(tileMenu.kind === "album" ? [{ label: "Edit album tags", icon: Icons.edit, action: "tags" }] : [])
        onPicked: (a) => {
            const ids = Backend.tracksOf(JSON.stringify([{ kind: tileMenu.kind, key: tileMenu.key }]))
            if (a === "select") Nav.toggleSelected({ kind: tileMenu.kind, key: tileMenu.key, label: "" }, null, -1)
            else if (a === "tags") win.editAlbum(tileMenu.key)
            else Nav.act(a, ids, 0)
        }
    }
    function editAlbum(key) {
        const ids = JSON.parse(Backend.tracksOf(JSON.stringify([{ kind: "album", key: key }])))
        if (ids.length) tagEditor.edit(ids, true)
    }
    Connections {
        target: Nav
        function onTrackMenuRequested(item, x, y, atPointer, track, list, row) {
            if (Nav.selecting && Nav.isSelected("track", String(track))) {
                atPointer ? selMenu.openAt(item, x, y) : selMenu.openUnder(item)
                return
            }
            trackMenu.track = track
            trackMenu.list = list
            trackMenu.row = row
            trackMenu.info = JSON.parse(Backend.trackInfo(track))
            atPointer ? trackMenu.openAt(item, x, y) : trackMenu.openUnder(item)
        }
        function onTileMenuRequested(item, x, y, kind, key) {
            if (Nav.selecting && Nav.isSelected(kind, key)) { selMenu.openAt(item, x, y); return }
            tileMenu.kind = kind
            tileMenu.key = key
            tileMenu.openAt(item, x, y)
        }
        function onEditAlbumRequested(key) { win.editAlbum(key) }
        function onDialogRequested(name, arg) { if (name === "audioInfo") win.showAudioInfo(arg) }
        function onLbDetailsRequested(artist, track, album) {
            lbDetails.createObject(win.contentItem, { cs: Nav.npOpen ? Theme.np : Theme.lib, artist: artist, track: track, album: album }).open()
        }
        function onSearchRequested(q) { Nav.npOpen = false; search.text = q; searchDelay.stop(); Nav.search(q) }
    }

    // ── keyboard shortcuts (typing in a field never triggers them: the field takes its keys first) ──
    readonly property bool dialogOpen: infoDialog.opened || tagEditor.opened || lyricsEditor.opened || Nav.popups > 0
    Shortcut { sequence: "Space"; enabled: !win.dialogOpen; onActivated: Backend.toggle() }
    Shortcut { sequence: "Right"; enabled: !win.dialogOpen; onActivated: Backend.seekBy(5) }
    Shortcut { sequence: "Left"; enabled: !win.dialogOpen; onActivated: Backend.seekBy(-5) }
    Shortcut { sequence: "Shift+Right"; enabled: !win.dialogOpen; onActivated: Backend.next() }
    Shortcut { sequence: "Shift+Left"; enabled: !win.dialogOpen; onActivated: Backend.prev() }
    Shortcut { sequence: "Up"; enabled: !win.dialogOpen; onActivated: Backend.setVolumeTo(Backend.volume + .05) }
    Shortcut { sequence: "Down"; enabled: !win.dialogOpen; onActivated: Backend.setVolumeTo(Backend.volume - .05) }
    Shortcut { sequence: "M"; enabled: !win.dialogOpen; onActivated: Backend.toggleMute() }
    Shortcut { sequence: "S"; enabled: !win.dialogOpen; onActivated: Backend.setShuffleOn(!Backend.shuffle) }
    Shortcut { sequence: "R"; enabled: !win.dialogOpen; onActivated: Backend.cycleRepeat() }
    Shortcut { sequence: "L"; enabled: !win.dialogOpen; onActivated: Nav.openNowPlaying("lyrics") }
    Shortcut { sequence: "Q"; enabled: !win.dialogOpen; onActivated: Nav.openNowPlaying("queue") }
    Shortcut { sequence: "B"; enabled: !win.dialogOpen; onActivated: Theme.set("sidebarCollapsed", !Theme.get("sidebarCollapsed", false)) }
    Shortcut { sequences: ["/", "Ctrl+F"]; enabled: !win.dialogOpen; onActivated: { Nav.npOpen = false; search.forceActiveFocus(); search.selectAll() } }
    Shortcut { sequence: "Ctrl+Right"; enabled: !win.dialogOpen; onActivated: Nav.historyForward() }
    Shortcut { sequence: "Ctrl+Left"; enabled: !win.dialogOpen; onActivated: Nav.historyBack() }
    Shortcut { sequence: "Esc"; enabled: !win.dialogOpen; onActivated: (Nav.selecting && !Nav.npOpen) ? Nav.clearSelection() : Nav.back() }
}

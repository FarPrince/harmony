pragma Singleton
import QtQuick
import Harmony

// Where the app is: the page stack (a detail page such as an album sits on top of a tab), the page history for
// Ctrl+←/→, Now playing, the selection, and the slow clock the endless animations step on.
QtObject {
    id: nav

    readonly property var cfg: Backend.cfg === "" ? ({}) : JSON.parse(Backend.cfg)
    property var stack: [{ kind: "tracks", arg: "" }]
    readonly property var dest: stack[stack.length - 1]
    property var hist: [[{ kind: "tracks", arg: "" }]]
    property int hi: 0
    readonly property bool canGoBack: hi > 0
    readonly property bool canGoForward: hi < hist.length - 1

    property bool npOpen: false
    property string npTab: "lyrics"
    /// Below 840 px Now playing shows one pane at a time: "cover", "lyrics" or "queue" (lyrics and queue follow npTab).
    property string npView: "cover"
    /// 0 = library, 1 = Now playing; animated by the shell.
    property real npProgress: 0
    /// While the cover, title and artists fly between the play bar and Now playing (see Flight), the real ones hide.
    property bool flying: false
    property var probes: ({})
    function probe(slot, item) { probes[slot] = item }
    function unprobe(slot, item) { if (probes[slot] === item) delete probes[slot] }

    readonly property var tabs: ["tracks", "albums", "artists", "genres", "added", "recent", "most", "charts"]
    readonly property var details: ["album", "artist", "genre", "search"]

    function same(a, b) { return a.kind === b.kind && a.arg === b.arg }

    function record(replace) {
        const snap = stack.slice()
        const h = hist.slice(0, hi + 1)
        if (replace) h[hi] = snap
        else h.push(snap)
        hist = h
        hi = h.length - 1
    }

    function go(kind, arg) {
        const d = { kind: kind, arg: arg === undefined ? "" : String(arg) }
        if (details.indexOf(kind) >= 0) {
            if (!same(dest, d)) stack = stack.concat([d])
        } else {
            stack = [d]
        }
        const top = hist[hi]
        if (!(top.length === stack.length && same(top[top.length - 1], dest))) record(false)
        npOpen = false
        clearSelection()
    }

    /// Live search: the search page is replaced while typing instead of stacking one per keystroke.
    function search(q) {
        const t = q.trim()
        let replace = false
        if (t === "") {
            if (dest.kind === "search") stack = stack.slice(0, stack.length - 1)
        } else if (dest.kind === "search") {
            const s = stack.slice()
            s[s.length - 1] = { kind: "search", arg: t }
            stack = s
            const top = hist[hi]
            replace = top[top.length - 1].kind === "search"
        } else {
            stack = stack.concat([{ kind: "search", arg: t }])
        }
        record(replace)
        npOpen = false
        clearSelection()
    }

    function back() {
        if (npOpen) {
            npOpen = false
        } else if (stack.length > 1) {
            stack = stack.slice(0, stack.length - 1)
            record(false)
        }
        clearSelection()
    }

    function restore() {
        stack = hist[hi].slice()
        npOpen = false
        clearSelection()
    }
    function historyBack() { if (canGoBack) { hi--; restore() } }
    function historyForward() { if (canGoForward) { hi++; restore() } }

    /// Plays (or queues) tracks; "Display upon playback" opens Now playing when the user starts something.
    function act(action, ids, start) {
        Backend.act(action, ids, start)
        if (cfg["np.autoOpen"] === true && ["play", "shuffle", "playFrom"].indexOf(action) >= 0)
            Qt.callLater(() => openNowPlaying())
    }

    function openNowPlaying(tab) {
        if (!Backend.hasTrack) return
        if (tab) npTab = tab
        npView = tab ? tab : "cover"
        npOpen = true
    }

    // ── visible tabs (Settings → Tabs) ──
    // a tab that did not exist when the choice was saved is shown: the choice never said no to it (cfg "tabs.known")
    readonly property var visibleTabs: {
        const saved = cfg["tabs"]
        if (!Array.isArray(saved)) return tabs
        const known = cfg["tabs.known"]
        const knew = Array.isArray(known) ? known : ["tracks", "albums", "artists", "genres", "added", "recent", "most"]
        const v = tabs.filter(t => saved.indexOf(t) >= 0 || knew.indexOf(t) < 0)
        return v.length === 0 ? tabs : v
    }

    // ── selection: what is picked on the current page, in the order it was picked ──
    property var selection: []
    property var selScope: null
    property int selAnchor: -1
    readonly property bool selecting: selection.length > 0

    function selKey(it) { return it.kind + "\u0001" + it.key }
    function isSelected(kind, key) {
        const k = kind + "\u0001" + key
        for (let i = 0; i < selection.length; i++) if (selKey(selection[i]) === k) return true
        return false
    }
    function toggleSelected(item, scope, index) {
        const k = selKey(item)
        const s = selection.filter(x => selKey(x) !== k)
        if (s.length === selection.length) s.push(item)
        selection = s
        selScope = scope
        selAnchor = index
    }
    /// Ctrl+click toggles, Shift+click picks a range in the same list, and while anything is picked a plain click
    /// picks too. Returns false for a plain click with nothing picked (the caller then does its own thing).
    function tap(modifiers, scope, index, itemAt) {
        if ((modifiers & Qt.ShiftModifier) && selScope === scope && selAnchor >= 0) {
            const lo = Math.min(selAnchor, index), hi2 = Math.max(selAnchor, index)
            const s = selection.slice()
            for (let i = lo; i <= hi2; i++) {
                const it = itemAt(i)
                if (!isSelected(it.kind, it.key)) s.push(it)
            }
            selection = s
            return true
        }
        if ((modifiers & Qt.ControlModifier) || selecting) {
            toggleSelected(itemAt(index), scope, index)
            return true
        }
        return false
    }
    function clearSelection() {
        if (selection.length) selection = []
        selScope = null
        selAnchor = -1
    }
    /// The library tracks of the selection, in the pages' order, as JSON for Backend.act.
    function selectionTracks() { return Backend.tracksOf(JSON.stringify(selection)) }

    // ── menus and dialogs, shown by the window ──
    signal trackMenuRequested(var item, real x, real y, bool atPointer, int track, var list, int row)
    signal tileMenuRequested(var item, real x, real y, string kind, string key)
    signal editAlbumRequested(string key)
    signal dialogRequested(string name, var arg)
    function trackMenu(item, x, y, atPointer, track, list, row) { trackMenuRequested(item, x, y, atPointer, track, list, row) }
    function tileMenu(item, x, y, kind, key) { tileMenuRequested(item, x, y, kind, key) }
    function editAlbum(key) { editAlbumRequested(key) }
    function dialog(name, arg) { dialogRequested(name, arg) }
    /// ListenBrainz details of a track, an album or just an artist (an empty track / album leaves it out), and whether they
    /// can be looked up (a signed-in account is needed: its token goes with every call). [popups] counts the ListenBrainz popups open, which take the keys.
    readonly property bool lbLookups: { try { return JSON.parse(Backend.listenbrainz).connected === true } catch (e) { return false } }
    property int popups: 0
    signal lbDetailsRequested(string artist, string track, string album)
    signal searchRequested(string q)
    function lbDetails(artist, track, album) { lbDetailsRequested(artist, track || "", album || "") }
    function searchFor(q) { searchRequested(q) }

    // ── the slow clock: one 24 fps timer for the drifting background (it steps on every other tick) ──
    // It runs only while something uses it and the window is in use; [elapsed] stands still meanwhile, so nothing
    // jumps when the window comes back.
    property int clockUsers: 0
    property real elapsed: 0
    property int tick: 0
    property real _last: 0
    readonly property Timer clock: Timer {
        interval: 42
        repeat: true
        running: nav.clockUsers > 0 && Backend.windowActive
        onRunningChanged: nav._last = Date.now()
        onTriggered: {
            const now = Date.now()
            nav.elapsed += Math.min(now - nav._last, 200)
            nav._last = now
            nav.tick++
        }
    }

    // ── the frame clock: the travelling seek wave, one step per frame the display shows ──
    // The same rules as the slow clock: it runs only while a wave travels and the window is in use, and [waveElapsed]
    // stands still meanwhile.
    property int waveUsers: 0
    property real waveElapsed: 0
    readonly property FrameAnimation waveClock: FrameAnimation {
        running: nav.waveUsers > 0 && Backend.windowActive
        onTriggered: nav.waveElapsed += Math.min(frameTime, .2) * 1000
    }
}

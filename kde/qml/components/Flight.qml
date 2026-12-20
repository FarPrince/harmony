import QtQuick
import QtQuick.Effects
import Harmony

// Cover, title and artists • album gliding between the play bar and Now playing. The real pieces register under a
// slot (Nav.probe) and hide while Nav.flying; these copies are laid out once at their bigger (cover) or landing
// (text) size and only scaled on the way, so the cover never decodes again mid-flight and the text lands crisp.
Item {
    id: f
    property var from: null
    property var to: null
    property bool opening: true
    property real e: 0
    visible: Nav.flying && from !== null
    readonly property QtObject fromCs: opening ? Theme.bar : Theme.np
    readonly property QtObject toCs: opening ? Theme.np : Theme.bar

    function rect(slot) {
        const it = Nav.probes[slot]
        // a piece that is not on screen (Now playing's lyrics pane on a narrow window, a cover too small to show)
        // has nowhere to fly: the open then just fades
        if (!it || !it.visible || it.width <= 0 || it.height <= 0) return null
        const p = it.mapToItem(f, 0, 0)
        return Qt.rect(p.x, p.y, it.width, it.height)
    }
    function measure(np) {
        const r = np ? ["npCover", "npTitle", "npMeta"] : ["barCover", "barTitle", "barSub"]
        const out = r.map(rect)
        return out.indexOf(null) >= 0 ? null : out
    }
    /// Measures where the pieces are now, then (once the other side is laid out) where they land.
    function start(toNp) {
        anim.stop()
        Nav.flying = false
        from = measure(!toNp)
        if (from === null) return
        opening = toNp
        waitFrame.frames = 0
        waitFrame.enabled = true
    }
    Connections {
        id: waitFrame
        target: f.Window.window
        enabled: false
        property int frames: 0
        function onFrameSwapped() {
            // the landing spot can still move while the pieces fly (the play bar changes its form as Now playing opens
            // or closes): follow it
            if (anim.running) {
                const now = f.measure(f.opening)
                if (now !== null) f.to = now
                return
            }
            // Now playing loads once its fade has started, a frame or two after it opens
            f.to = f.measure(f.opening)
            if (f.to === null && ++waitFrame.frames < 10) return
            waitFrame.enabled = false
            if (f.to === null) { f.from = null; return }
            f.e = 0
            Nav.flying = true // the real pieces hide in the frame the copies first show
            anim.start()
            waitFrame.enabled = true
        }
    }
    NumberAnimation {
        id: anim
        target: f; property: "e"; from: 0; to: 1
        duration: Theme.spatial; easing.type: Easing.OutBack; easing.overshoot: Theme.overshoot
        onFinished: { waitFrame.enabled = false; Nav.flying = false; f.from = null }
    }

    function lerp(a, b) { return a + (b - a) * e }
    function at(i) {
        if (!from || !to) return Qt.rect(0, 0, 0, 0)
        const a = from[i], b = to[i]
        return Qt.rect(lerp(a.x, b.x), lerp(a.y, b.y), Math.max(0, lerp(a.width, b.width)), Math.max(0, lerp(a.height, b.height)))
    }
    function mix(a, b) { return Qt.rgba(lerp(a.r, b.r), lerp(a.g, b.g), lerp(a.b, b.b), lerp(a.a, b.a)) }

    // the cover: drawn at the bigger end's size, scaled to the rect. In Seamless Now playing's cover fades into the
    // backdrop at its edges; the flying one wears the same fade, its strength following the flight, so the edges
    // dissolve on the way and the cover never disappears. The mask is two plain gradients (one per axis, applied one
    // after the other, which multiplies them) because they draw at once, unlike a canvas that is painted late.
    Item {
        id: fly
        readonly property rect r: f.at(0)
        readonly property real big: f.from && f.to ? Math.max(f.from[0].width, f.to[0].width) : 1
        /// 0 as the cover leaves or arrives at the play bar, 1 at Now playing
        readonly property real fade: Math.max(0, Math.min(1, f.opening ? f.e : 1 - f.e))
        /// the mask's alpha at the cover's faded edges
        readonly property real edge: 1 - fade
        readonly property bool corner: Theme.twoPane
        readonly property real k: big > 0 ? r.width / big : 1
        x: r.x; y: r.y
        component Ramp: Item {
            id: ramp
            property int orientation: Gradient.Horizontal
            visible: false
            layer.enabled: true
            width: fly.big; height: fly.big
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: ramp.orientation
                    GradientStop { position: 0; color: Qt.rgba(1, 1, 1, fly.corner ? 1 : fly.edge) }
                    GradientStop { position: fly.corner ? 0.001 : .28; color: "white" }
                    GradientStop { position: ramp.orientation === Gradient.Horizontal && fly.corner ? .78 : .72; color: "white" }
                    GradientStop { position: 1; color: Qt.rgba(1, 1, 1, fly.edge) }
                }
            }
        }
        Ramp { id: rampX }
        Ramp { id: rampY; orientation: Gradient.Vertical }
        Item {
            width: fly.big; height: fly.big
            transformOrigin: Item.TopLeft
            scale: fly.k
            layer.enabled: Theme.seamless
            layer.effect: MultiEffect { maskEnabled: true; maskSource: rampY; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }
            Item {
                anchors.fill: parent
                layer.enabled: Theme.seamless
                layer.effect: MultiEffect { maskEnabled: true; maskSource: rampX; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }
                CoverArt {
                    cs: f.toCs
                    track: Backend.curIndex
                    size: fly.big
                    radius: (Theme.seamless ? (f.opening ? f.lerp(Theme.lg, 0) : f.lerp(0, Theme.lg))
                                            : (f.opening ? f.lerp(Theme.lg, Theme.xl) : f.lerp(Theme.xl, Theme.lg))) / Math.max(.01, fly.k)
                }
            }
        }
    }
    component Pill: Rectangle {
        id: pill
        property int i: 1
        property string text: ""
        property real fromSize: 14
        property real toSize: 14
        property int weight: Font.Normal
        property color fg: "white"
        readonly property rect r: f.at(i)
        readonly property real k: f.lerp(fromSize, toSize) / toSize
        x: r.x; y: r.y; width: r.width; height: r.height
        radius: height / 2
        color: f.mix(Theme.alpha(f.fromCs.fgSurface, .10), Theme.alpha(f.toCs.fgSurface, .10))
        clip: true
        Text {
            anchors.centerIn: parent
            width: pill.k > 0 ? pill.width / pill.k : pill.width
            scale: pill.k
            horizontalAlignment: Text.AlignHCenter
            text: pill.text
            color: pill.fg
            font.pixelSize: pill.toSize
            font.weight: pill.weight
            elide: Text.ElideNone
            maximumLineCount: 1
            clip: false
        }
    }
    Pill {
        i: 1
        text: Backend.curTitle
        fromSize: f.opening ? Theme.body : Theme.titleLarge
        toSize: f.opening ? Theme.titleLarge : Theme.body
        weight: Font.ExtraBold
        fg: f.mix(f.fromCs.fgSurface, f.toCs.fgSurface)
    }
    Pill {
        i: 2
        text: Backend.curArtists.join(", ") + " • " + Backend.curAlbum
        fromSize: f.opening ? 12 : Theme.body
        toSize: f.opening ? Theme.body : 12
        fg: f.mix(f.fromCs.fgSurfaceVariant, f.toCs.fgSurfaceVariant)
    }
}

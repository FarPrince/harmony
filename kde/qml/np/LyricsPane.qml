import QtQuick
import QtQuick.Controls.Basic
import Harmony

// Synced lyrics. Every line is laid out once, at the large size, and the others are scaled down (never re-flowed),
// so a line keeps its wrapping while it grows or shrinks. The current line's text sits a third of the way down; the
// view glides there with the same duration and curve as the scaling. The top and bottom edges fade out.
Item {
    id: pane
    property QtObject cs: Theme.np
    /// False beside the queue (two panes): the fade then is the queue's, with no header band to clear
    property bool showHeader: true
    readonly property real small: Theme.get("np.lyricsSmall", 28)
    // a narrow pane lays the lines out smaller, so the current one still has a few words per line
    readonly property real big: Math.max(small, Math.min(Theme.get("np.lyricsBig", 64), Math.floor(width / 36) * 4))
    readonly property real s: Math.max(0.05, Math.min(1, small / big))
    readonly property string align: Theme.get("np.align", "start")
    readonly property string family: Theme.get("np.font", "") || ""
    readonly property var times: Backend.lyricsTimes === "" ? [] : JSON.parse(Backend.lyricsTimes)
    readonly property int active: Backend.lyricLine
    readonly property bool synced: Backend.lyricsSynced
    readonly property int hAlign: align === "center" ? Text.AlignHCenter : align === "end" ? Text.AlignRight : Text.AlignLeft
    readonly property int origin: align === "center" ? Item.Top : align === "end" ? Item.TopRight : Item.TopLeft
    readonly property real anchorY: height / 3
    readonly property bool animate: Backend.windowActive
    property real userUntil: 0

    EmptyState {
        anchors.fill: parent
        visible: !Backend.hasLyrics || Backend.lyricsLines.length === 0
        cs: pane.cs
        icon: Icons.lyrics
        title: "No lyrics found for this track."
    }


    Flickable {
        id: flick
        WheelScroll { id: wheel; flick: flick; onScrolled: { pane.userUntil = Date.now() + 3000; glide.stop() } }
        anchors.fill: parent
        visible: Backend.hasLyrics && Backend.lyricsLines.length > 0
        clip: true
        // the edges fade out between the same lines as the queue's: clear over its header's height, then over 22% of
        // the pane's height
        layer.enabled: visible
        layer.effect: EdgeFade { edge: pane.height * (pane.showHeader ? .22 : .1); band: pane.showHeader ? Theme.npPaneHeader : 0 }
        contentWidth: width
        contentHeight: col.height
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        // outside the layer, so the fade leaves it alone
        ScrollBar.vertical: ScrollBar { parent: pane; width: 6; policy: flick.moving || wheel.active ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
        onMovementStarted: pane.userUntil = Date.now() + 3000
        onMovementEnded: pane.userUntil = Date.now() + 3000

        Column {
            id: col
            width: flick.width
            // unsynced lyrics start below the clear band at the top (see EdgeFade)
            topPadding: pane.synced ? pane.anchorY - 8 : (pane.showHeader ? Theme.npPaneHeader : 0) + 8
            bottomPadding: pane.synced ? pane.height - pane.anchorY : 8
            Repeater {
                id: lines
                model: Backend.lyricsLines
                delegate: Item {
                    id: line
                    required property string modelData
                    required property int index
                    readonly property bool current: pane.synced && index === pane.active
                    property real sc: !pane.synced ? 1 : current ? 1 : pane.s
                    Behavior on sc { enabled: pane.animate; NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    readonly property real naturalH: text.implicitHeight
                    width: col.width
                    height: naturalH * sc + 16
                    Text {
                        id: text
                        y: 8
                        width: line.width
                        text: line.modelData === "" ? " " : line.modelData
                        wrapMode: Text.Wrap
                        horizontalAlignment: pane.hAlign
                        font.pixelSize: pane.synced ? pane.big : pane.small
                        font.family: pane.family === "" ? Qt.application.font.family : pane.family
                        font.weight: pane.synced ? Font.Bold : Font.Medium
                        // 1.25 × the size, as Flutter's height: 1.25 (Qt's proportional mode multiplies the font's own
                        // line height, which already has its leading)
                        lineHeightMode: Text.FixedHeight
                        lineHeight: Math.round(font.pixelSize * 1.25)
                        scale: line.sc
                        transformOrigin: pane.origin
                        color: !pane.synced ? pane.cs.fgSurfaceVariant
                               : line.current ? pane.cs.fgSurface
                               : line.index < pane.active ? pane.cs.fgSurfaceVariant : Theme.alpha(pane.cs.fgSurfaceVariant, .5)
                        Behavior on color { enabled: pane.animate; ColorAnimation { duration: 320 } }
                    }
                    Rectangle {
                        anchors.fill: parent
                        radius: Theme.lgPlus
                        color: pane.cs.fgSurface
                        opacity: lma.containsMouse && pane.synced ? .06 : 0
                    }
                    MouseArea {
                        id: lma
                        anchors.fill: parent
                        hoverEnabled: pane.synced
                        enabled: pane.synced
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Backend.seek(pane.times[line.index])
                    }
                }
            }
        }

        NumberAnimation { id: appear; target: flick; property: "opacity"; from: 0; to: 1; duration: 300; easing.type: Easing.OutQuad }
        NumberAnimation { id: glide; target: flick; property: "contentY"; duration: 320; easing.type: Easing.OutCubic }
    }

    /// The offset that puts the current line's text at the anchor once the scaling has finished.
    function target() {
        if (!synced || active < 0) return 0
        let above = 0
        for (let j = 0; j < active && j < lines.count; j++) {
            const it = lines.itemAt(j)
            if (it) above += it.naturalH * s + 16
        }
        return Math.max(0, Math.min(above, flick.contentHeight - flick.height))
    }
    function follow(len) {
        if (Date.now() < userUntil) { backTimer.restart(); return }
        const to = pane.target()
        glide.stop()
        if (!animate) { flick.contentY = to; return }
        glide.duration = len || 320
        glide.to = to
        glide.start()
    }
    Timer { id: backTimer; interval: 3100; onTriggered: pane.follow(650) }
    onActiveChanged: Qt.callLater(pane.follow)
    onHeightChanged: Qt.callLater(() => { flick.contentY = pane.target() })
    onWidthChanged: Qt.callLater(() => { flick.contentY = pane.target() }) // lines wrap anew, so their heights change
    Connections {
        target: Backend
        function onLyricsLinesChanged() {
            Qt.callLater(() => { flick.contentY = pane.target() })
            if (pane.animate) appear.restart() // new lyrics fade in over 300 ms, as Flutter's
        }
    }
    Component.onCompleted: Qt.callLater(() => { flick.contentY = pane.target() })
}

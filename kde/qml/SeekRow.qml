import QtQuick
import Harmony

// Position, the wavy seek bar and the length. The position comes in whole seconds (and on a seek); the bar moves on
// in between on the wave's own steps. While the window is out of use it stands still, so a playing song draws nothing.
Row {
    id: r
    property QtObject cs: Theme.lib
    property real drag: -1
    spacing: 6
    readonly property real total: Backend.duration
    readonly property real cur: drag >= 0 ? drag : Math.max(0, Math.min(total, Backend.position))
    Bubble {
        cs: r.cs
        padH: 10
        padV: 3
        anchors.verticalCenter: parent.verticalCenter
        Text { text: Theme.fmtTime(r.cur); color: r.cs.fgSurfaceVariant; font.pixelSize: 12 }
    }
    // Seamless draws the track's waveform, on Now playing and in the library's play bar alike
    // built only in Seamless, so the other style does not carry its bars
    Loader {
        active: Theme.seamless
        visible: active
        width: r.width - 2 * 6 - left.width * 2
        height: item ? item.implicitHeight : 0
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: WaveSeek {
            cs: r.cs
            width: parent.width
            value: Math.max(0, Math.min(r.total, Backend.position))
            max: r.total > 0 ? r.total : 1
            enabled_: r.total > 0
            onMoved: (v) => r.drag = v
            onCanceled: r.drag = -1
            onReleased: (v) => { Backend.seek(v); r.drag = -1 }
        }
    }
    WavySlider {
        id: wave
        visible: !Theme.seamless
        cs: r.cs
        width: r.width - 2 * 6 - left.width * 2
        anchors.verticalCenter: parent.verticalCenter
        value: Math.max(0, Math.min(r.total, Backend.position))
        max: r.total > 0 ? r.total : 1
        playing: Backend.playing
        advance: Backend.speed
        enabled_: r.total > 0
        onMoved: (v) => r.drag = v
        onReleased: (v) => { Backend.seek(v); r.drag = -1 }
    }
    Bubble {
        id: left
        cs: r.cs
        padH: 10
        padV: 3
        width: Math.max(implicitWidth, 52)
        anchors.verticalCenter: parent.verticalCenter
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: Theme.fmtTime(r.total); color: r.cs.fgSurfaceVariant; font.pixelSize: 12 }
    }
}

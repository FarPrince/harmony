import QtQuick
import Harmony

// The audio control panel: speed, pitch, volume boost up to 300%, crossfade, ReplayGain with pre-amp, exclusive audio.
PanelPopup {
    id: ap
    title: "Control panel"
    component Labeled: Column {
        property string label: ""
        property string value: ""
        width: parent ? parent.width : 300
        spacing: 2
        Row {
            width: parent.width
            Text { width: parent.width - v.width; text: parent.parent.label; color: ap.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
            Text { id: v; text: parent.parent.value; color: ap.cs.fgSurfaceVariant; font.pixelSize: Theme.body }
        }
    }
    Labeled { label: "Speed"; value: Backend.speed.toFixed(2) + "×" }
    MSlider { cs: ap.cs; width: parent.width; from: .5; to: 2; stepSize: .05; value: Backend.speed; onMoved: (v) => Backend.setAudio("speed", v) }
    Labeled { label: "Pitch"; value: Backend.pitch.toFixed(2) + "×" }
    MSlider { cs: ap.cs; width: parent.width; from: .5; to: 2; stepSize: .05; value: Backend.pitch; onMoved: (v) => Backend.setAudio("pitch", v) }
    Labeled { label: "Volume boost"; value: Backend.boost + "%" }
    MSlider { cs: ap.cs; width: parent.width; from: 100; to: 300; stepSize: 5; value: Backend.boost; onMoved: (v) => Backend.setAudio("boost", v) }
    Row {
        width: parent.width
        Text { width: parent.width - cfs.width; anchors.verticalCenter: parent.verticalCenter; text: "Crossfade" + (Backend.crossfadeEnabled ? " · " + Backend.crossfadeSeconds + " s" : ""); color: ap.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
        MSwitch { id: cfs; cs: ap.cs; checked: Backend.crossfadeEnabled; onToggled: (on) => Backend.setAudio("crossfadeOn", on ? 1 : 0) }
    }
    MSlider {
        visible: Backend.crossfadeEnabled
        cs: ap.cs; width: parent.width; from: 2; to: 30; stepSize: 1
        value: Backend.crossfadeSeconds
        onMoved: (v) => Backend.setAudio("crossfade", v)
    }
    Labeled { label: "ReplayGain" }
    ConnectedButtonGroup {
        cs: ap.cs
        h: 40
        segments: [{ value: "0", label: "Off" }, { value: "1", label: "Track" }, { value: "2", label: "Album" }]
        selected: String(Backend.replayGain)
        onChanged: (v) => Backend.setAudio("replayGain", Number(v))
    }
    Labeled { visible: Backend.replayGain !== 0; label: "Pre-amp gain"; value: (Backend.preamp > 0 ? "+" : "") + Backend.preamp.toFixed(1) + " dB" }
    MSlider { visible: Backend.replayGain !== 0; cs: ap.cs; width: parent.width; from: -15; to: 15; stepSize: .5; value: Backend.preamp; onMoved: (v) => Backend.setAudio("preamp", v) }
    Row {
        width: parent.width
        Text { width: parent.width - exs.width; anchors.verticalCenter: parent.verticalCenter; text: "Exclusive audio"; color: ap.cs.fgSurface; font.pixelSize: Theme.body; font.weight: Font.Medium }
        MSwitch { id: exs; cs: ap.cs; checked: Backend.exclusive; onToggled: (on) => Backend.setAudio("exclusive", on ? 1 : 0) }
    }
}

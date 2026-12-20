import QtQuick
import Harmony

// The audio control panel, as Flutter's: speed, pitch and volume boost (up to 300%) as a slider with a value box,
// crossfade, ReplayGain with its pre-amp, exclusive audio, then Now playing's background.
PanelPopup {
    id: ap
    title: "Control panel"
    headerDivider: true
    signal editImages()
    component Label: Text { color: ap.cs.fgSurface; font.pixelSize: Theme.body }
    component Divider: Rectangle { x: -20; width: ap.width; height: 1; color: Theme.alpha(ap.cs.outlineVariant, .6) }
    component SliderRow: Row {
        id: sr
        property string icon: ""
        property real from: 0
        property real to: 1
        property real step: 0
        property real value: 0
        property int decimals: 2
        signal changed(real v)
        width: parent ? parent.width : 300
        spacing: 8
        Icon { anchors.verticalCenter: parent.verticalCenter; icon: sr.icon; size: 22; color: ap.cs.fgSurfaceVariant }
        MSlider {
            anchors.verticalCenter: parent.verticalCenter
            width: sr.width - 22 - 76 - 2 * sr.spacing
            cs: ap.cs; from: sr.from; to: sr.to; stepSize: sr.step; value: sr.value
            onMoved: (v) => sr.changed(v)
        }
        NumField { anchors.verticalCenter: parent.verticalCenter; cs: ap.cs; value: sr.value; decimals: sr.decimals; onSubmit: (v) => sr.changed(v) }
    }
    component SwitchRow: Item {
        property alias text: l.text
        property alias checked: sw.checked
        signal toggled(bool on)
        width: parent ? parent.width : 300
        height: 48
        Label { id: l; anchors.verticalCenter: parent.verticalCenter }
        MSwitch { id: sw; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; cs: ap.cs; onToggled: (on) => parent.toggled(on) }
    }

    Label { text: "Speed" }
    SliderRow { icon: Icons.speed; from: .5; to: 2; step: .01; value: Backend.speed; onChanged: (v) => Backend.setAudio("speed", v) }
    Label { text: "Pitch" }
    SliderRow { icon: Icons.graphicEq; from: .5; to: 2; step: .01; value: Backend.pitch; onChanged: (v) => Backend.setAudio("pitch", v) }
    Label { text: "Volume boost" }
    SliderRow { icon: Icons.speakerOutlined; from: 100; to: 300; step: 1; decimals: 0; value: Backend.boost; onChanged: (v) => Backend.setAudio("boost", v) }
    Divider {}
    SwitchRow { text: "Crossfade"; checked: Backend.crossfadeEnabled; onToggled: (on) => Backend.setAudio("crossfadeOn", on ? 1 : 0) }
    MSlider {
        enabled: Backend.crossfadeEnabled
        opacity: enabled ? 1 : .38
        cs: ap.cs; width: parent.width; from: 2; to: 30; stepSize: 1
        value: Backend.crossfadeSeconds
        onMoved: (v) => Backend.setAudio("crossfade", v)
    }
    Item {
        width: parent.width
        height: 20
        Text { text: "2s"; color: ap.cs.fgSurfaceVariant; font.pixelSize: Theme.bodySmall; anchors.verticalCenter: parent.verticalCenter }
        Text {
            visible: Backend.crossfadeEnabled
            anchors.centerIn: parent
            text: Backend.crossfadeSeconds + "s"
            color: Theme.seamless ? ap.cs.fgSurface : ap.cs.primary; font.pixelSize: Theme.body; font.weight: Font.DemiBold
        }
        Text { anchors.right: parent.right; text: "30s"; color: ap.cs.fgSurfaceVariant; font.pixelSize: Theme.bodySmall; anchors.verticalCenter: parent.verticalCenter }
    }
    Divider {}
    Item {
        width: parent.width
        height: 48
        Label { anchors.verticalCenter: parent.verticalCenter; text: "ReplayGain" }
        ConnectedButtonGroup {
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
            cs: ap.cs
            h: 40
            segments: [{ value: "0", label: "Off" }, { value: "1", label: "Track" }, { value: "2", label: "Album" }]
            selected: String(Backend.replayGain)
            onChanged: (v) => Backend.setAudio("replayGain", Number(v))
        }
    }
    Item {
        width: parent.width
        height: 48
        Label { anchors.verticalCenter: parent.verticalCenter; text: "Pre-amp gain" }
        NumField { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; cs: ap.cs; value: Backend.preamp; onSubmit: (v) => Backend.setAudio("preamp", v) }
    }
    Divider {}
    SwitchRow { text: "Exclusive audio"; checked: Backend.exclusive; onToggled: (on) => Backend.setAudio("exclusive", on ? 1 : 0) }
    Divider {}
    Label { text: "Background"; topPadding: 4 }
    ConnectedButtonGroup {
        cs: ap.cs
        h: 40
        // narrow panels shrink it, as Flutter's FittedBox
        scale: Math.min(1, parent.width / Math.max(1, implicitWidth))
        transformOrigin: Item.Left
        segments: [{ value: "frosty", label: "Frosty (animated)" }, { value: "gradient", label: "Gradient" }, { value: "images", label: "Images" }]
        selected: ["gradient", "images"].indexOf(Theme.get("np.background", "frosty")) >= 0 ? Theme.get("np.background", "frosty") : "frosty"
        onChanged: (v) => Theme.set("np.background", v)
    }
    LinkText {
        topPadding: 4
        text: "Modify background images"
        color: Theme.seamless ? ap.cs.fgSurface : ap.cs.primary
        font.pixelSize: Theme.labelLarge
        font.weight: Font.Medium
        onActivated: { ap.close(); ap.editImages() }
    }
}

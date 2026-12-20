import QtQuick
import QtQuick.Effects
import Harmony

// Seamless's cover has no edge of its own: its content dissolves into the backdrop, on every side, or only on the right
// and bottom with [corner] (the cover then sits in the window's corner). The fade is a mask of two plain gradients, one
// per axis, applied one after the other (which multiplies them). They are real items that draw at once, so a resize
// never leaves the mask empty for a frame, as a canvas that is painted later does. [edge] is the mask's alpha at the
// faded edges: 0 is the full fade, 1 none, so the cover gliding to Now playing can grow it on the way.
Item {
    id: fi
    property bool corner: false
    property real edge: 0
    default property alias content: inner.data
    layer.enabled: Theme.seamless
    layer.effect: MultiEffect { maskEnabled: true; maskSource: rampY; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }

    component Ramp: Item {
        id: ramp
        property int orientation: Gradient.Horizontal
        // the right edge's ramp starts a little later when the cover is in the corner, as it always has
        readonly property real rim: fi.corner && orientation === Gradient.Horizontal ? .78 : .72
        width: fi.width; height: fi.height
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: ramp.orientation
                GradientStop { position: 0; color: Qt.rgba(1, 1, 1, fi.corner ? 1 : fi.edge) }
                GradientStop { position: fi.corner ? .001 : .28; color: "white" }
                GradientStop { position: ramp.rim; color: "white" }
                GradientStop { position: 1; color: Qt.rgba(1, 1, 1, fi.edge) }
            }
        }
    }
    Ramp { id: rampX }
    Ramp { id: rampY; orientation: Gradient.Vertical }
    Item {
        id: inner
        anchors.fill: parent
        layer.enabled: Theme.seamless
        layer.effect: MultiEffect { maskEnabled: true; maskSource: rampX; maskThresholdMin: 0.5; maskSpreadAtMin: 1.0 }
    }
}

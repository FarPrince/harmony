import QtQuick
import QtQuick.Shapes
import Harmony

// The Seamless theme's window background: the playing cover's accent glowing from the top left and sinking into the
// scheme's dark surface toward the bottom. It is one static picture, redrawn only when the cover's colors change
// (they fade, as every scheme does), so it costs the idle window nothing.
Item {
    id: bd
    property QtObject cs: Theme.lib
    Rectangle { anchors.fill: parent; color: bd.cs.surface }
    Shape {
        anchors.fill: parent
        ShapePath {
            strokeColor: "transparent"
            fillGradient: RadialGradient {
                centerX: bd.width * .28
                centerY: bd.height * .22
                centerRadius: Math.max(bd.width * .75, bd.height * .9)
                focalX: centerX
                focalY: centerY
                GradientStop { position: 0; color: Theme.alpha(bd.cs.primary, .62) }
                GradientStop { position: .55; color: Theme.alpha(bd.cs.primaryContainer, .28) }
                GradientStop { position: 1; color: "transparent" }
            }
            startX: 0; startY: 0
            PathLine { x: bd.width; y: 0 }
            PathLine { x: bd.width; y: bd.height }
            PathLine { x: 0; y: bd.height }
            PathLine { x: 0; y: 0 }
        }
    }
    // the bottom sinks toward black, where the play bar and the waveform sit
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: .45; color: "transparent" }
            GradientStop { position: 1; color: Qt.rgba(0, 0, 0, .5) }
        }
    }
}

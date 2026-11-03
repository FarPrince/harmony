import QtQuick
import Harmony

// The Material 3 Expressive spatial spring: the standard one, or with [fast] the quicker, smaller one used by small
// pieces (a pill, a folding button).
NumberAnimation {
    property bool fast: false
    duration: fast ? Theme.fastSpatial : Theme.spatial
    easing.type: Easing.OutBack
    easing.overshoot: fast ? Theme.fastOvershoot : Theme.overshoot
}

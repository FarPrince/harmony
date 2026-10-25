import QtQuick
import Harmony

// An image that fills its item (cropped, never stretched) with rounded corners: one small shader, no offscreen pass.
Item {
    id: r
    property alias source: img.source
    property alias sourceSize: img.sourceSize
    property alias status: img.status
    property real radius: 12
    property real fade: img.status === Image.Ready ? 1 : 0
    Behavior on fade { NumberAnimation { duration: 180 } }

    Image {
        id: img
        visible: false
        asynchronous: true
        cache: true
        smooth: true
        mipmap: false
        fillMode: Image.Stretch
    }
    ShaderEffect {
        anchors.fill: parent
        visible: img.status === Image.Ready
        opacity: r.fade
        property variant source: img
        property size size: Qt.size(width, height)
        property real radius: Math.min(r.radius, width / 2, height / 2)
        property real srcAspect: img.implicitHeight > 0 ? img.implicitWidth / img.implicitHeight : 1
        fragmentShader: "qrc:/harmony/rounded.frag.qsb"
    }
}

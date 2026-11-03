import QtQuick

// The edge fade of Now playing's lyrics and queue, as a layer effect: the view is drawn into a layer and this fades
// its top and bottom [edge] pixels out, per pixel (so a tall lyric line fades across its height, as a short queue row
// does). Both panes use the same [edge], so the two fade alike.
//   layer.enabled: true; layer.effect: EdgeFade { edge: ... }
ShaderEffect {
    property real edge: 0
    readonly property real h: height
    fragmentShader: "qrc:/harmony/edgefade.frag.qsb"
}

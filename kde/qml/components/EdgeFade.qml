import QtQuick

// The edge fade of Now playing's lyrics and queue, as a layer effect: the view is drawn into a layer and this fades
// its top and bottom [edge] pixels out, per pixel (so a tall lyric line fades across its height, as a short queue row
// does). Both panes use the same [edge], measured from the pane's edges, so the two are fully opaque from the same
// line down. [above]: how far below the pane's top the view starts; its top fade then runs from its own top edge
// (transparent, so nothing shows a cut-off edge there) to that same line.
//   layer.enabled: true; layer.effect: EdgeFade { edge: ...; above: ... }
ShaderEffect {
    property real edge: 0
    property real above: 0
    readonly property real h: height
    fragmentShader: "qrc:/harmony/edgefade.frag.qsb"
}

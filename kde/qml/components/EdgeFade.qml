import QtQuick

// The edge fade of Now playing's lyrics and queue, as a layer effect: the view is drawn into a layer and this fades
// its edges out per pixel (so a tall lyric line fades across its height, as a short queue row does). Measured in the
// pane: clear above [band] (the queue's header height, so a row going under the header leaves no straight edge), the
// top fade from [band] to [edge], the bottom one over the last [edge] pixels. [above]: how far below the pane's top
// the view starts. Both panes pass the same [band] and [edge], so they fade between the same lines on screen.
//   layer.enabled: true; layer.effect: EdgeFade { edge: ...; band: ...; above: ... }
ShaderEffect {
    property real edge: 0
    property real band: 0
    property real above: 0
    readonly property real h: height
    fragmentShader: "qrc:/harmony/edgefade.frag.qsb"
}

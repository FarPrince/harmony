import QtQuick
import Harmony

// The mask that lets Seamless's cover dissolve into the backdrop: opaque in the middle, fading out toward the edges.
// With [corner] only the right and bottom edges fade, since the cover then sits in the window's corner. Hidden: it is
// only a mask source (a layer), for Now playing's cover and for the cover gliding there.
Item {
    id: m
    property bool corner: false
    visible: false
    layer.enabled: Theme.seamless
    Canvas {
        anchors.fill: parent
        onWidthChanged: requestPaint()
        property bool k: m.corner
        onKChanged: requestPaint()
        onPaint: {
            // a horizontal ramp times a vertical one
            var c = getContext("2d"), w = width, h = height
            c.clearRect(0, 0, w, h)
            var gx = c.createLinearGradient(0, 0, w, 0)
            if (k) gx.addColorStop(0, "rgba(255,255,255,1)")
            else { gx.addColorStop(0, "rgba(255,255,255,0)"); gx.addColorStop(.28, "rgba(255,255,255,1)") }
            gx.addColorStop(k ? .78 : .72, "rgba(255,255,255,1)")
            gx.addColorStop(1, "rgba(255,255,255,0)")
            c.fillStyle = gx
            c.fillRect(0, 0, w, h)
            c.globalCompositeOperation = "destination-in"
            var gy = c.createLinearGradient(0, 0, 0, h)
            if (k) gy.addColorStop(0, "rgba(255,255,255,1)")
            else { gy.addColorStop(0, "rgba(255,255,255,0)"); gy.addColorStop(.28, "rgba(255,255,255,1)") }
            gy.addColorStop(.72, "rgba(255,255,255,1)")
            gy.addColorStop(1, "rgba(255,255,255,0)")
            c.fillStyle = gy
            c.fillRect(0, 0, w, h)
        }
    }
}

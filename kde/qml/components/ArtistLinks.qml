import QtQuick
import Harmony

// The artists of a tag, each a link of its own ("RAYE, Al Green" → two links).
// Within maxWidth each name gets an equal share and elides on its own, as Flutter's Flexible links in a Row.
Row {
    id: al
    property var artists: []
    property color color: "black"
    property real pixelSize: 14
    property real maxWidth: Infinity
    readonly property real share: (maxWidth - Math.max(0, artists.length - 1) * comma.advanceWidth)
                                  / Math.max(1, artists.length)
    clip: true
    TextMetrics { id: comma; text: ", "; font.pixelSize: al.pixelSize }
    Repeater {
        model: al.artists
        delegate: Row {
            required property string modelData
            required property int index
            Text { visible: index > 0; text: ", "; color: al.color; font.pixelSize: al.pixelSize }
            LinkText {
                text: modelData
                color: al.color
                font.pixelSize: al.pixelSize
                width: Math.max(0, Math.min(implicitWidth, al.share))
                onActivated: Nav.go("artist", modelData)
            }
        }
    }
}

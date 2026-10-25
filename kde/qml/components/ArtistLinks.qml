import QtQuick
import Harmony

// The artists of a tag, each a link of its own ("RAYE, Al Green" → two links).
Row {
    id: al
    property var artists: []
    property color color: "black"
    property real pixelSize: 14
    clip: true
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
                onActivated: Nav.go("artist", modelData)
            }
        }
    }
}

import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Dialogs
import QtQuick.Templates as T
import Harmony

// Modify background images: the pictures Now playing shows (blurred) when its background is set to Images.
Popup {
    id: d
    property QtObject cs: Theme.lib
    readonly property var images: Theme.get("np.images", [])
    parent: T.Overlay.overlay
    anchors.centerIn: parent
    modal: true
    width: Math.min(468, parent ? parent.width - 48 : 468)
    padding: 24
    T.Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, .32) }
    background: Rectangle { radius: Theme.xl; color: d.cs.surfaceContainerHigh }
    FileDialog {
        id: pick
        title: "Add image…"
        nameFilters: ["Images (*.jpg *.jpeg *.png *.webp)"]
        onAccepted: {
            const p = decodeURIComponent(selectedFile.toString().replace(/^file:\/\//, ""))
            if (d.images.indexOf(p) < 0) Theme.set("np.images", d.images.concat([p]))
        }
    }
    contentItem: Column {
        spacing: 12
        Text { text: "Modify background images"; color: d.cs.fgSurface; font.pixelSize: Theme.headlineSmall; font.weight: Font.DemiBold }
        Text {
            visible: d.images.length === 0
            width: parent.width
            text: "No background images added. They are shown blurred behind the lyrics when the background is set to Images."
            color: d.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
            wrapMode: Text.Wrap
        }
        ListView {
            id: imgList
            WheelScroll { flick: imgList }
            visible: d.images.length > 0
            width: parent.width
            height: Math.min(contentHeight, (d.parent ? d.parent.height : 800) - 260)
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { width: 8 }
            model: d.images
            delegate: Item {
                required property string modelData
                width: ListView.view.width
                height: 60
                RoundedImage {
                    id: thumb
                    width: 48; height: 48
                    anchors.verticalCenter: parent.verticalCenter
                    radius: 6
                    source: "file://" + modelData
                    sourceSize: Qt.size(96, 96)
                }
                Icon {
                    visible: thumb.status === Image.Error
                    anchors.centerIn: thumb
                    icon: Icons.brokenImageOutlined
                    color: d.cs.fgSurfaceVariant
                }
                Text {
                    x: 64
                    width: parent.width - 64 - 48
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.split("/").pop()
                    elide: Text.ElideMiddle
                    color: d.cs.fgSurface
                    font.pixelSize: Theme.body
                }
                IconButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    cs: d.cs
                    icon: Icons.deleteOutline
                    tip: "Remove"
                    onClicked: Theme.set("np.images", d.images.filter(p => p !== modelData))
                }
            }
        }
        Row {
            anchors.right: parent.right
            spacing: 8
            PillButton { cs: d.cs; kind: "text"; icon: Icons.addPhotoAlternateOutlined; text: "Add image…"; onClicked: pick.open() }
            PillButton { cs: d.cs; kind: "filled"; text: "Close"; onClicked: d.close() }
        }
    }
}

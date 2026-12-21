import QtQuick
import QtQuick.Controls.Basic
import Harmony

// The tags of the music played most, as a cloud: the more weight a tag has, the bigger it is. A tag the library has as a
// genre opens that genre; the others open MusicBrainz's page for it.
Rectangle {
    id: c
    property QtObject cs: Theme.lib
    /// {list: [{name, count, genre}], loading, done, of}
    property var tags: ({})
    readonly property var list: tags.list || []
    readonly property int hi: list.reduce((m, t) => Math.max(m, t.count), 0)
    readonly property int lo: list.reduce((m, t) => Math.min(m, t.count), hi)
    readonly property var colors: [cs.primary, cs.secondary, cs.tertiary]
    color: cs.surfaceContainer
    border.width: Theme.seamless ? 1 : 0
    border.color: cs.outlineVariant
    radius: Theme.xl
    clip: true

    Item {
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        anchors.topMargin: 14
        anchors.bottomMargin: 12
        Column {
            id: head
            width: parent.width
            Item {
                width: parent.width
                height: title.implicitHeight
                Text {
                    id: title
                    text: "Genres"
                    color: c.cs.fgSurface
                    font.pixelSize: Theme.titleMedium
                    font.weight: Font.Medium
                }
                Text {
                    visible: c.tags.loading === true
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Loading from ListenBrainz…"
                    color: c.cs.fgSurfaceVariant
                    font.pixelSize: 12
                }
            }
            Text {
                width: parent.width
                text: "The genres of the music you played most"
                elide: Text.ElideRight
                color: c.cs.fgSurfaceVariant
                font.pixelSize: 12
            }
        }
        Item {
            anchors.top: head.bottom
            anchors.topMargin: 8
            anchors.bottom: parent.bottom
            width: parent.width
            LoadingShape { anchors.centerIn: parent; visible: c.list.length === 0 && c.tags.loading === true; cs: c.cs; size: 28 }
            Text {
                visible: c.list.length === 0 && c.tags.loading !== true
                anchors.centerIn: parent
                text: "No tags yet."
                color: c.cs.fgSurfaceVariant
                font.pixelSize: Theme.body
            }
            Flickable {
                id: fl
                anchors.fill: parent
                clip: true
                contentHeight: flow.implicitHeight
                boundsBehavior: Flickable.StopAtBounds
                WheelScroll { flick: fl }
                Flow {
                    id: flow
                    width: fl.width + 14
                    Repeater {
                        model: c.list
                        delegate: Item {
                            required property var modelData
                            required property int index
                            width: word.implicitWidth + 4 + 14
                            height: 38
                            Rectangle {
                                width: parent.width - 14
                                height: word.implicitHeight + 4
                                anchors.verticalCenter: parent.verticalCenter
                                radius: Theme.sm
                                color: "transparent"
                                StateLayer { tint: c.cs.fgSurface; hovered: tma.containsMouse; pressed: tma.pressed }
                            }
                            Text {
                                id: word
                                x: 2
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData.name
                                color: c.colors[index % 3]
                                font.pixelSize: c.hi === c.lo ? 16 : 12 + 14 * (modelData.count - c.lo) / (c.hi - c.lo)
                                font.weight: Font.DemiBold
                            }
                            MouseArea {
                                id: tma
                                width: parent.width - 14
                                height: parent.height
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (modelData.genre) Nav.go("genre", modelData.genre)
                                    else Qt.openUrlExternally("https://musicbrainz.org/tag/" + encodeURIComponent(modelData.name))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

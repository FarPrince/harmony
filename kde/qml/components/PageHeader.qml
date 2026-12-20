import QtQuick
import Harmony

// A page's title, subtitle and buttons; a detail page (album, artist, genre) also gets its cover and a badge.
Item {
    id: h
    property QtObject cs: Theme.lib
    property string title: ""
    property string subtitle: ""
    property string badge: ""
    property int coverTrack: -1
    property string artist: ""      // an artist's page: their picture instead of the cover
    property bool round: false
    property var links: []          // the album's artists, as links
    property string plainArtist: ""
    default property alias actions: actionRow.data
    width: parent ? parent.width : 800
    implicitHeight: col.implicitHeight + 24

    Column {
        id: col
        x: Theme.margin
        y: 16
        width: parent.width - 2 * Theme.margin
        spacing: 0
        Row {
            visible: h.coverTrack >= 0
            spacing: 24
            bottomPadding: 8
            CoverArt { cs: h.cs; track: h.coverTrack; artist: h.artist; size: Theme.compact ? 112 : 176; radius: Theme.xl; round: h.round }
            Column {
                anchors.bottom: parent.bottom
                width: col.width - (Theme.compact ? 112 : 176) - 24
                spacing: 6
                Rectangle {
                    visible: h.badge !== ""
                    radius: height / 2
                    color: Theme.seamless ? Theme.alpha(h.cs.fgSurface, .16) : h.cs.secondaryContainer
                    width: badgeText.implicitWidth + 24
                    height: badgeText.implicitHeight + 8
                    Text {
                        id: badgeText
                        anchors.centerIn: parent
                        text: h.badge.toUpperCase()
                        color: h.cs.fgSecondaryContainer
                        font.pixelSize: Theme.labelSmall
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1
                    }
                }
                Text {
                    width: parent.width
                    text: h.title
                    color: h.cs.fgSurface
                    font.pixelSize: Theme.displaySmall
                    font.weight: Font.Bold
                    font.letterSpacing: -0.25
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                }
                ArtistLinks {
                    visible: h.links.length > 0
                    artists: h.links
                    color: h.cs.fgSurfaceVariant
                    pixelSize: Theme.body
                }
                Text {
                    visible: h.links.length === 0 && h.plainArtist !== ""
                    text: h.plainArtist
                    color: h.cs.fgSurfaceVariant
                    font.pixelSize: Theme.body
                }
                Text {
                    visible: h.subtitle !== ""
                    text: h.subtitle
                    color: h.cs.fgSurfaceVariant
                    font.pixelSize: Theme.body
                }
            }
        }
        Text {
            visible: h.coverTrack < 0
            width: parent.width
            text: h.title
            color: h.cs.fgSurface
            font.pixelSize: Theme.displaySmall
            font.weight: Font.Bold
            font.letterSpacing: -0.25
            elide: Text.ElideRight
        }
        Text {
            visible: h.coverTrack < 0 && h.subtitle !== ""
            text: h.subtitle
            color: h.cs.fgSurfaceVariant
            font.pixelSize: Theme.body
        }
        Item { width: 1; height: actionRow.children.length > 0 ? 14 : 0 }
        Flow {
            id: actionRow
            width: parent.width
            spacing: 8
        }
    }
}

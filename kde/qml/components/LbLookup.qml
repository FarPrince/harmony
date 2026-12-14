import QtQuick
import Harmony

// One ListenBrainz lookup of the details popup (see Backend.lbInfo): [result] is {loading}, {data} or {error, code}, and
// changes only when the answer does, so lists built from it are not rebuilt by other lookups coming in.
QtObject {
    id: l
    property string kind: ""
    property string artist: ""
    property string name: ""
    property bool active: true
    property var result: ({ loading: true })
    property string raw: ""
    readonly property bool loading: result.loading === true
    readonly property var data: result.data === undefined ? null : result.data
    readonly property string error: result.error || ""
    function update(retry) {
        if (!active || kind === "") return
        const s = Backend.lbInfo(kind, artist, name, retry === true)
        if (s !== raw) { raw = s; result = JSON.parse(s) }
    }
    function retry() { update(true) }
    onKindChanged: Qt.callLater(update)
    onArtistChanged: Qt.callLater(update)
    onNameChanged: Qt.callLater(update)
    onActiveChanged: Qt.callLater(update)
    Component.onCompleted: update()
    property Connections watch: Connections {
        target: Backend
        function onLbInfoRevChanged() { l.update() }
    }
}

import QtQuick

// One Material color scheme: from the backend's JSON, or a blend of two schemes ([from] → [to] by [t]), as the play
// bar is while Now playing opens.
QtObject {
    id: s
    property string json: ""
    property QtObject from: null
    property QtObject to: null
    property real t: 0

    readonly property var raw: json === "" ? ({}) : JSON.parse(json)

    // Roles named on… in Material are fg… here: a QML property called onPrimary would read as a signal handler.
    function pick(name) {
        if (from && to) {
            const prop = name.startsWith("on") ? "fg" + name.slice(2) : name
            const a = from[prop], b = to[prop]
            if (t <= 0) return a
            if (t >= 1) return b
            return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)
        }
        return raw[name] !== undefined ? raw[name] : "#ff808080"
    }

    readonly property color primary: pick("primary")
    readonly property color fgPrimary: pick("onPrimary")
    readonly property color primaryContainer: pick("primaryContainer")
    readonly property color fgPrimaryContainer: pick("onPrimaryContainer")
    readonly property color inversePrimary: pick("inversePrimary")
    readonly property color secondary: pick("secondary")
    readonly property color fgSecondary: pick("onSecondary")
    readonly property color secondaryContainer: pick("secondaryContainer")
    readonly property color fgSecondaryContainer: pick("onSecondaryContainer")
    readonly property color tertiary: pick("tertiary")
    readonly property color fgTertiary: pick("onTertiary")
    readonly property color tertiaryContainer: pick("tertiaryContainer")
    readonly property color fgTertiaryContainer: pick("onTertiaryContainer")
    readonly property color error: pick("error")
    readonly property color fgError: pick("onError")
    readonly property color surface: pick("surface")
    readonly property color fgSurface: pick("onSurface")
    readonly property color fgSurfaceVariant: pick("onSurfaceVariant")
    readonly property color surfaceContainerLowest: pick("surfaceContainerLowest")
    readonly property color surfaceContainerLow: pick("surfaceContainerLow")
    readonly property color surfaceContainer: pick("surfaceContainer")
    readonly property color surfaceContainerHigh: pick("surfaceContainerHigh")
    readonly property color surfaceContainerHighest: pick("surfaceContainerHighest")
    readonly property color inverseSurface: pick("inverseSurface")
    readonly property color fgInverseSurface: pick("onInverseSurface")
    readonly property color outline: pick("outline")
    readonly property color outlineVariant: pick("outlineVariant")
}

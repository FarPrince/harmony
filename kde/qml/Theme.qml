pragma Singleton
import QtQuick

// Material 3 Expressive for Harmony: the colors (the library's scheme, Now playing's dark one, and the play bar's
// blend of the two), the shape scale, the type scale, motion and the settings.
QtObject {
    id: theme
    /// The Backend singleton, set by the window (a singleton of this module importing the module would be a cycle).
    property QtObject backend: null

    /// The Seamless style: no panel fills, and the whole window takes the playing cover's dark colors.
    readonly property bool seamless: get("theme.style", "material") === "seamless"
    readonly property Scheme lib: Scheme {
        // Seamless uses the cover's own dark scheme everywhere, so going into Now playing changes nothing but the page
        json: !theme.backend ? "" : theme.seamless && theme.backend.hasTrack && theme.backend.npScheme !== "" ? theme.backend.npScheme : theme.backend.scheme
        animate: true
        seamless: theme.seamless
    }
    readonly property Scheme np: Scheme { json: theme.backend ? theme.backend.npScheme : ""; seamless: theme.seamless }
    /// The play bar belongs to both worlds: its colors blend from the library theme to the Now playing one.
    readonly property Scheme bar: Scheme { from: theme.lib; to: theme.np; t: theme.npProgress }
    /// 0 = library, 1 = Now playing; set by the window while it animates between the two.
    property real npProgress: 0

    // ── settings (config.json, shared with the Flutter app) ──
    readonly property var cfg: !theme.backend || theme.backend.cfg === "" ? ({}) : JSON.parse(theme.backend.cfg)
    function get(k, d) {
        const v = cfg[k]
        return v === undefined || v === null ? d : v
    }
    function set(k, v) { theme.backend.writeCfg(k, JSON.stringify(v === undefined ? null : v)) }

    // ── window size classes (Material 3 adaptive layout); the window sets its width ──
    property real windowWidth: 1280
    /// compact < 600 ≤ medium < 840 ≤ expanded < 1200 ≤ large < 1600 ≤ xl
    readonly property string widthClass: windowWidth < 600 ? "compact" : windowWidth < 840 ? "medium"
                                         : windowWidth < 1200 ? "expanded" : windowWidth < 1600 ? "large" : "xl"
    readonly property bool compact: widthClass === "compact"
    readonly property bool medium: widthClass === "medium"
    /// Two panes side by side (list and detail, Now playing's cover and its lyrics or queue) from expanded up.
    readonly property bool twoPane: windowWidth >= 840
    readonly property bool largeUp: windowWidth >= 1200
    /// The window's side margins: 16 on a compact window, 24 from medium up.
    readonly property real margin: compact ? 16 : 24
    /// The queue's header (its track count and Clear queue); the lyrics keep the same band clear, so both fade alike.
    readonly property real npPaneHeader: 48

    // ── shapes (dp) ──
    readonly property real xs: 4
    readonly property real sm: 8
    readonly property real md: 12
    // Seamless is squarer: its panels and fields use tighter corners than Material's
    readonly property real lg: seamless ? 10 : 16
    readonly property real lgPlus: seamless ? 12 : 20
    readonly property real xl: seamless ? 14 : 28
    readonly property real xlPlus: seamless ? 16 : 32
    readonly property real xxl: 48

    // ── motion: Expressive springs, as durations and an overshooting ease (the spatial ones) ──
    readonly property int fastSpatial: 333
    readonly property int spatial: 383
    readonly property int slowSpatial: 529
    readonly property int fastEffects: 125
    readonly property int effects: 196
    readonly property int slowEffects: 275
    readonly property real fastOvershoot: 1.6
    readonly property real overshoot: 0.6
    // Flutter's easeInOutCubicEmphasized: two cubics joined at (1/6, .4), as a BezierSpline and as a function of t
    readonly property var emphasized: [.05, 0, .133333, .06, .166666, .4, .208333, .82, .25, 1, 1, 1]
    function cubic(x1, y1, x2, y2, t) {
        const at = (a, b, s) => 3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
        let lo = 0, hi = 1
        for (let i = 0; i < 24; i++) { const m = (lo + hi) / 2; if (at(x1, x2, m) < t) lo = m; else hi = m }
        return at(y1, y2, (lo + hi) / 2)
    }
    function emphasize(t) {
        const mx = .166666, my = .4
        if (t <= 0) return 0
        if (t >= 1) return 1
        if (t < mx) return my * cubic(.05 / mx, 0, .133333 / mx, .06 / my, t / mx)
        return my + (1 - my) * cubic((.208333 - mx) / (1 - mx), (.82 - my) / (1 - my), (.25 - mx) / (1 - mx), 1, (t - mx) / (1 - mx))
    }
    function inOutCubic(t) { return t < .5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2 }

    // ── type (Material 3 sizes, emphasized weights) ──
    readonly property int displaySmall: 36
    readonly property int headlineSmall: 24
    readonly property int titleLarge: 22
    readonly property int titleMedium: 16
    readonly property int titleSmall: 14
    readonly property int body: 14
    readonly property int bodySmall: 12
    readonly property int labelLarge: 14
    readonly property int labelSmall: 11

    readonly property FontLoader iconLoader: FontLoader { source: "qrc:/harmony/MaterialIcons-Regular.otf" }
    readonly property string iconFont: iconLoader.name

    function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }
    function mix(a, b, t) { return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t) }

    function fmtTime(sec) {
        const s = isFinite(sec) && sec > 0 ? Math.floor(sec) : 0
        const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60
        const rr = (r < 10 ? "0" : "") + r
        return h > 0 ? h + ":" + (m < 10 ? "0" : "") + m + ":" + rr : m + ":" + rr
    }

    function count(word, n) { return n + " " + word + (n === 1 ? "" : "s") }
    function fmtInt(n) { return Number(n).toLocaleString(Qt.locale("en_US"), "f", 0) }
    /// "1 h 5 min" / "42 min", as the Rust side's fmt_long.
    function fmtLong(sec) {
        const h = Math.floor(sec / 3600), m = Math.round((sec % 3600) / 60)
        return h > 0 ? h + " h " + m + " min" : m + " min"
    }
}

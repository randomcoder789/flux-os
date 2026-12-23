pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Flux shared theme, read from ~/.config/flux/theme.json.
// flux-theme and Flux Settings write that file; this singleton watches it so
// the shell repaints without logout.
QtObject {
    id: root
    property var data: ({})
    property bool loaded: false

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    readonly property string jsonPath: configHome + "/flux/theme.json"

    readonly property var _file: FileView {
        id: themeFile
        path: root.jsonPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._parse(themeFile.text())
    }

    // Flux feature settings from ~/.config/flux/prefs.json (flux-prefs).
    property var prefsData: ({})
    readonly property string prefsPath: configHome + "/flux/prefs.json"
    readonly property var _prefsFile: FileView {
        id: prefsFile
        path: root.prefsPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._parsePrefs(prefsFile.text())
    }

    function _parsePrefs(raw) {
        if (!raw || String(raw).trim() === "") return
        try {
            root.prefsData = JSON.parse(String(raw))
        } catch (e) {
            // Keep defaults while the file is mid-write.
        }
    }

    function pref(key, fallback) {
        const v = root.prefsData ? root.prefsData[key] : undefined
        return (v === undefined || v === null || v === "") ? fallback : v
    }

    readonly property string decoyMode: String(root.pref("decoy.mode", "decoy"))
    readonly property string decoySecret: String(root.pref("decoy.secret", "letmeout"))
    readonly property string radialAction: String(root.pref("radial.action", "snap"))
    readonly property string keyboardDevice: String(root.pref("keyboard.device", "microsoft-designer-compact-21Y-00063"))

    function _parse(raw) {
        if (!raw || String(raw).trim() === "") return
        try {
            root.data = JSON.parse(String(raw))
            root.loaded = true
        } catch (e) {
            // Keep defaults while the file is mid-write.
        }
    }

    function _c(key, fallback) {
        const cols = root.data && root.data.colors ? root.data.colors : {}
        return cols[key] ? String(cols[key]) : fallback
    }

    readonly property string mode: root.data.mode || "dark"
    readonly property string accent: root.data.accent || "#8b7cf6"
    readonly property string accent2: root.data.accent2 || "#2dd4bf"
    readonly property string panel: root.data.panel || "#141821"
    readonly property real panelOpacity: root.data.panel_opacity !== undefined ? Number(root.data.panel_opacity) : 0.94
    readonly property int blur: root.data.blur !== undefined ? Number(root.data.blur) : 0
    readonly property int radius: root.data.radius !== undefined ? Number(root.data.radius) : 14
    readonly property int barHeight: root.data.bar_height !== undefined ? Number(root.data.bar_height) : 44
    readonly property real fontScale: root.data.font_scale !== undefined ? Number(root.data.font_scale) : 1.0
    readonly property string wallpaper: root.data.wallpaper || "/usr/share/flux/wallpapers/flux-default.png"
    readonly property bool animation: root.data.animation === true
    readonly property bool touchMode: root.data.touch_mode === true
    readonly property bool widgets: root.data.widgets !== false
    readonly property string modeName: root.data.mode_name || "default"
    readonly property var barItems: {
        const items = root.data.bar_items
        if (items && items.length) return items
        return ["security", "ai", "clock", "battery", "network"]
    }
    readonly property var wheelActions: root.data.wheel_actions || ["explain", "fix", "summarise", "rewrite", "screenshot"]

    readonly property color background: _c("background", "#141821")
    readonly property color surface: _c("surface", "#1d222c")
    readonly property color surfaceHigh: _c("surface_high", "#252b36")
    readonly property color border: _c("border", "#353b47")
    readonly property color text: _c("text", "#f0e9dd")
    readonly property color subtext: _c("subtext", "#b9b1a5")
    readonly property color muted: _c("muted", "#8d877f")
    readonly property color accentColor: _c("accent", "#8b7cf6")
    readonly property color accent2Color: _c("accent2", "#2dd4bf")
    readonly property color onAccent: _c("on_accent", "#ffffff")
}

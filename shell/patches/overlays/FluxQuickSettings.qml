import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"

// Flux Quick settings panel (clock, RAM pill or the power chip in the taskbar
// tray, or SUPER+Q). Brightness, volume, Wi-Fi, Do Not Disturb, mode looks,
// battery care and the Trim RAM shortcut, all in one card above the taskbar.
PanelWindow {
    id: root
    property var screen
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "quick-settings"; open: Popups.quickSettingsOpen }
    visible: life.mapped
    Component.onCompleted: { Popups.quickSettingsOpen = true; root.refresh() }
    function close() { Popups.quickSettingsOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property int brightness: 60
    property int volume: 50
    property string wifiState: "checking"
    property string batteryText: "--"
    property string batteryState: ""
    property int brightnessPending: -1
    property int volumePending: -1

    function refresh() {
        if (!brightProc.running) brightProc.running = true
        if (!volProc.running) volProc.running = true
        if (!wifiProc.running) wifiProc.running = true
        if (!batProc.running) batProc.running = true
    }
    function setBrightness(v) {
        root.brightness = Math.max(5, Math.round(v))
        brightSet.debounce()
    }
    function setVolume(v) {
        root.volume = Math.max(0, Math.min(100, Math.round(v)))
        volSet.debounce()
    }
    function applyBrightness() {
        Quickshell.execDetached(["bash", "-c", "flux brightness " + root.brightness + "% >/dev/null 2>&1 || brightnessctl set " + root.brightness + "% >/dev/null 2>&1"])
    }
    function applyVolume() {
        Quickshell.execDetached(["bash", "-c", "wpctl set-volume @DEFAULT_AUDIO_SINK@ " + root.volume + "% >/dev/null 2>&1"])
    }
    function toggleWifi() {
        const on = root.wifiState === "enabled"
        Quickshell.execDetached(["/usr/local/bin/flux-wifi", "radio", on ? "off" : "on"])
        wifiTimer.restart()
    }
    function setMode(name) {
        Quickshell.execDetached(["/usr/local/bin/flux-mode", name])
    }
    function toggleDnd() {
        Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "flux-dnd", "toggle"])
    }
    function toggleSaver() {
        const on = String(FluxTheme.pref("battery.saver", "false")) !== "true"
        Quickshell.execDetached(["/usr/local/bin/flux-saver", on ? "on" : "off"])
    }

    Process {
        id: brightProc
        command: ["bash", "-c", "brightnessctl -m 2>/dev/null | awk -F, '{gsub(\"%\",\"\",$4); print $4}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(String(this.text || "").trim(), 10)
                if (!isNaN(n) && root.brightnessPending < 0) root.brightness = n
            }
        }
    }
    Process {
        id: volProc
        command: ["bash", "-c", "wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null | awk '{printf \"%d\", $2*100}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = parseInt(String(this.text || "").trim(), 10)
                if (!isNaN(n) && root.volumePending < 0) root.volume = n
            }
        }
    }
    Process {
        id: wifiProc
        command: ["/usr/local/bin/flux-wifi", "radio", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = String(this.text || "").trim()
                root.wifiState = t === "" ? "unknown" : t
            }
        }
    }
    Process {
        id: batProc
        command: ["bash", "-c", "cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -1; cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const l = String(this.text || "").split("\n")
                const cap = (l[0] || "").trim()
                root.batteryState = (l[1] || "").trim()
                root.batteryText = cap === "" ? "AC power" : cap + "%" + (root.batteryState !== "" ? " (" + root.batteryState + ")" : "")
            }
        }
    }
    Timer { id: wifiTimer; interval: 1200; repeat: false; onTriggered: if (!wifiProc.running) wifiProc.running = true }
    Timer {
        interval: 15000
        running: life.open
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
    Timer {
        id: brightSet
        interval: 90; repeat: false
        function debounce() { restart() }
        onTriggered: root.applyBrightness()
    }
    Timer {
        id: volSet
        interval: 90; repeat: false
        function debounce() { restart() }
        onTriggered: root.applyVolume()
    }

    component PanelSlider: Item {
        id: sl
        property string label: ""
        property string icon: ""
        property real value: 0
        property bool updating: false
        signal moved(real v)
        height: 54
        width: parent ? parent.width : 300
        Text {
            id: slIcon
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: 26
            text: sl.icon
            color: FluxTheme.accentColor
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 17
        }
        Text {
            id: slLabel
            anchors { left: slIcon.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
            text: sl.label
            color: FluxTheme.text
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 13
        }
        Rectangle {
            id: track
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 2 }
            height: 10
            radius: 5
            color: FluxTheme.surfaceHigh
            Rectangle {
                width: Math.round(track.width * Math.max(0, Math.min(100, sl.value)) / 100)
                height: parent.height
                radius: 5
                color: FluxTheme.accentColor
            }
            MouseArea {
                anchors.fill: parent
                preventStealing: true
                onPressed: function(m) { sl.moved((m.x / track.width) * 100); sl.updating = true }
                onPositionChanged: function(m) { if (pressed) sl.moved((m.x / track.width) * 100) }
                onReleased: sl.updating = false
                onWheel: function(w) { sl.moved(sl.value + (w.angleDelta.y > 0 ? 5 : -5)) }
            }
        }
        Text {
            anchors { right: parent.right; top: parent.top; topMargin: 4 }
            text: Math.round(sl.value) + "%"
            color: FluxTheme.subtext
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 12
        }
    }

    component ActionTile: Rectangle {
        id: tile
        property string label: ""
        property string detail: ""
        property bool active: false
        property color tone: FluxTheme.accentColor
        signal tapped()
        height: 62
        width: 150
        radius: 16
        color: tile.active ? Qt.rgba(tile.tone.r, tile.tone.g, tile.tone.b, 0.22) : FluxTheme.surface
        border.width: 1
        border.color: tile.active ? tile.tone : FluxTheme.border
        Column {
            anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            spacing: 3
            Text {
                text: tile.label
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 13
                font.weight: Font.DemiBold
            }
            Text {
                text: tile.detail
                color: tile.active ? FluxTheme.subtext : FluxTheme.muted
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 11
            }
        }
        HoverHandler { id: tileHov; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: tile.tapped() }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.30 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        id: card
        anchors { right: parent.right; rightMargin: root.theme.px(16); bottom: parent.bottom; bottomMargin: 84 }
        width: 372
        height: content.implicitHeight + 32
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Column {
            id: content
            anchors { left: parent.left; right: parent.right; top: parent.top }
            anchors.margins: 16
            spacing: 10
            Text {
                text: "Quick settings"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            PanelSlider {
                label: "Brightness"
                icon: "☀"
                value: root.brightness
                onMoved: function(v) { root.setBrightness(v) }
            }
            PanelSlider {
                label: "Volume"
                icon: "♪"
                value: root.volume
                onMoved: function(v) { root.setVolume(v) }
            }
            Flow {
                spacing: 8
                width: parent.width
                ActionTile {
                    label: "Wi-Fi"
                    detail: root.wifiState === "enabled" ? "On: tap to turn off" : root.wifiState === "disabled" ? "Off: tap to turn on" : root.wifiState
                    active: root.wifiState === "enabled"
                    width: 162
                    onTapped: root.toggleWifi()
                }
                ActionTile {
                    label: "Do Not Disturb"
                    detail: ShellState.dnd ? "On: toasts muted" : "Off"
                    active: ShellState.dnd
                    tone: FluxTheme.accent2Color
                    width: 162
                    onTapped: root.toggleDnd()
                }
                ActionTile {
                    label: "Battery"
                    detail: root.batteryText
                    active: root.batteryState === "Charging"
                    tone: "#7ee0a0"
                    width: 162
                    onTapped: Quickshell.execDetached(["/usr/local/bin/flux", "settings", "power"])
                }
                ActionTile {
                    label: "Saver mode"
                    detail: String(FluxTheme.pref("battery.saver", "false")) === "true" ? "On: dim, no anim, trim paused" : "Off"
                    active: String(FluxTheme.pref("battery.saver", "false")) === "true"
                    tone: "#ffd479"
                    width: 162
                    onTapped: root.toggleSaver()
                }
            }
            Text {
                text: "Mode look"
                color: FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
            }
            Flow {
                spacing: 8
                width: parent.width
                Repeater {
                    model: [
                        { key: "focus", label: "Focus" },
                        { key: "build", label: "Build" },
                        { key: "red", label: "Red" },
                        { key: "study", label: "Study" },
                        { key: "default", label: "Default" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: 62; height: 34; radius: 12
                        color: FluxTheme.modeName === modelData.key ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24) : FluxTheme.surface
                        border.width: 1
                        border.color: FluxTheme.modeName === modelData.key ? FluxTheme.accentColor : FluxTheme.border
                        Text {
                            anchors.centerIn: parent
                            text: modelData.label
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 12
                        }
                        TapHandler { onTapped: root.setMode(modelData.key) }
                    }
                }
            }
            Row {
                spacing: 8
                width: parent.width
                Rectangle {
                    width: 162; height: 46; radius: 14
                    color: trimHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.border
                    Text {
                        anchors.centerIn: parent
                        text: "Trim RAM now"
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 13
                    }
                    HoverHandler { id: trimHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: {
                            root.close()
                            Quickshell.execDetached(["bash", "-c", "if command -v pkexec >/dev/null 2>&1; then pkexec /usr/local/bin/flux-optimise trim; else /usr/local/bin/flux-optimise trim; fi"])
                        }
                    }
                }
                Rectangle {
                    width: 162; height: 46; radius: 14
                    color: monHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.border
                    Text {
                        anchors.centerIn: parent
                        text: "Open Flux Monitor"
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 13
                    }
                    HoverHandler { id: monHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: { root.close(); Quickshell.execDetached(["/usr/bin/flux-monitor"]) }
                    }
                }
            }
        }
    }
}

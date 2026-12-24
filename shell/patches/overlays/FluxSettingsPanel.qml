import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux Settings control centre (SUPER+,). One panel for:
// Appearance (6 theme presets, radius, soft border, taskbar style, wallpaper,
// widget gallery, bar layout, per-app themes), Keyboard + keybinds, Modes
// (mode looks), Touch, Panic, Network, Security, Displays, Sound,
// Power & memory (optimiser, charge limit, saver), Notifications (history,
// mute, snooze), Apps, System and Flux Link. Search on top filters every
// setting on every page. Changes apply at once through flux-theme/flux-prefs.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "settings-panel"; open: Popups.settingsOpen }
    visible: life.mapped
    Component.onCompleted: {
        Popups.settingsOpen = true
        if (Popups.settingsTab !== "") root.tab = Popups.settingsTab
    }
    function close() { Popups.settingsOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open && root.search === ""; onActivated: root.close() }

    property string tab: "appearance"
    property string search: ""
    property string status: ""
    property string output: ""
    property bool widgetsOn: false

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    readonly property var tabs: [
        { id: "appearance", label: "Appearance" },
        { id: "keyboard", label: "Keyboard" },
        { id: "modes", label: "Modes" },
        { id: "touch", label: "Touch" },
        { id: "panic", label: "Panic" },
        { id: "network", label: "Network" },
        { id: "security", label: "Security" },
        { id: "displays", label: "Displays" },
        { id: "sound", label: "Sound" },
        { id: "power", label: "Power & memory" },
        { id: "notifications", label: "Notifications" },
        { id: "apps", label: "Apps" },
        { id: "system", label: "System" },
        { id: "link", label: "Flux Link" }
    ]
    readonly property var presets: ["midnight-blue", "forest-night", "ocean-deep", "monochrome", "nord-frost", "terminal-green"]
    readonly property var appList: [
        ["browser", "Flux Browser"], ["office", "Flux Office"], ["files", "Flux Files"],
        ["ai", "Flux AI"], ["red", "Flux Red"], ["terminal", "Terminal"],
        ["settings", "Flux Settings"], ["camera", "Flux Camera"], ["monitor", "Flux Monitor"],
        ["shots", "Flux Shots"], ["code", "Flux Code"], ["link", "Flux Link"]
    ]
    readonly property var keyRows: [
        { id: "emoji", label: "Emoji key (AI wheel)" },
        { id: "snip", label: "Snipping key (screenshot)" },
        { id: "search", label: "Search key (palette)" },
        { id: "lock", label: "Lock key" },
        { id: "quicknote", label: "Quick note" }
    ]

    function exec(args) { Quickshell.execDetached(args) }
    function setPref(key, value) { exec(["/usr/local/bin/flux-prefs", "set", key, String(value)]) }
    function themeSet(key, value) { exec(["/usr/local/bin/flux-theme", "set", key, String(value)]) }
    function setPrefStatus(key, value) { setPref(key, value); root.status = key + ": " + value }
    function themeSetStatus(key, value) { themeSet(key, value); root.status = key + ": " + value }
    function runQuery(args) {
        root.output = ""
        queryProc.command = args
        queryProc.running = true
    }
    function opt(t, run) { return { t: t, run: run } }
    function prefOpt(t, key, val) { return { t: t, pref: key, val: String(val), run: ["/usr/local/bin/flux-prefs", "set", key, String(val)] } }
    function themeOpt(t, key, val) { return { t: t, val: String(val), themeKey: key, run: ["/usr/local/bin/flux-theme", "set", key, String(val)] } }
    function presetOpt(name) { return { t: name, val: name, check: "preset", run: ["/usr/local/bin/flux-theme", "preset", name] } }
    function isOn(o) {
        if (!o) return false
        if (o.check === "preset") return FluxTheme.presetName === o.val
        if (o.check === "accent") return String(FluxTheme.accent).toLowerCase() === String(o.val).toLowerCase()
        if (o.check === "taskbar") return FluxTheme.taskbarStyle === o.val
        if (o.check === "taskbarstyle") return FluxTheme.taskbarStyle === o.val
        if (o.themeKey === "taskbar") return FluxTheme.taskbarStyle === o.val
        if (o.themeKey === "radius") return FluxTheme.radius === Number(o.val)
        if (o.themeKey === "panel_opacity") return Math.abs(FluxTheme.panelOpacity - Number(o.val)) < 0.02
        if (o.themeKey === "border_softness") return Math.abs(FluxTheme.borderSoftness - Number(o.val)) < 0.02
        if (o.themeKey === "center_width") return FluxTheme.centerWidth === Number(o.val)
        if (o.themeKey === "font_scale") return Math.abs(FluxTheme.fontScale - Number(o.val)) < 0.02
        if (o.themeKey === "animation") return FluxTheme.animation === (o.val === "true")
        if (o.themeKey === "touch_mode") return FluxTheme.touchMode === (o.val === "true")
        if (o.themeKey === "mode") return FluxTheme.mode === o.val
        if (o.pref) {
            const v = FluxTheme.pref(o.pref, "")
            return String(v) === String(o.val)
        }
        return false
    }

    function row(label, note, opts) { return { label: label, note: note || "", opts: opts || [] } }
    function section(title, rows, desc) { return { title: title, desc: desc || "", rows: rows } }
    function widgetRow() {
        const out = []
        const names = [["clock", "Clock"], ["calendar", "Calendar"], ["music", "Music"], ["weather", "Weather"], ["ram", "RAM graph"], ["timer", "Focus timer"]]
        for (let i = 0; i < names.length; i++)
            out.push(row(names[i][1], "Toggle this desktop widget", [opt("Add / remove", ["/usr/local/bin/flux-widgets", "toggle", names[i][0]])]))
        return out
    }
    function appThemeRows() {
        const out = []
        for (let i = 0; i < root.appList.length; i++) {
            const id = root.appList[i][0]
            const opts = [opt("Follow system", ["/usr/local/bin/flux-theme", "app", id, "system"])]
            for (let j = 0; j < root.presets.length; j++)
                opts.push({ t: root.presets[j], val: root.presets[j], pref: "apptheme." + id, run: ["/usr/local/bin/flux-theme", "app", id, root.presets[j]] })
            out.push(row(root.appList[i][1], "Theme for this app (Follow system is the default)", opts))
        }
        return out
    }
    function buildPages() {
        return {
            appearance: {
                title: "Appearance",
                desc: "One theme for all of Flux. Six presets, midnight-blue is the default. Radius 20, flat taskbar and soft borders apply to every preset. Changes apply live, no logout.",
                sections: [
                    section("Theme preset", [row("Preset", "Palette, wallpaper and accents in one click", root.presets.map(function(p) { return presetOpt(p) }))]),
                    section("Shape and windows", [
                        row("Corner radius", "20 is the Flux default", [20, 12, 16, 24].map(function(v) { return themeOpt(String(v) + " px", "radius", v) })),
                        row("Border softness", "How much panel colour softens the outline", [
                            { t: "Soft (0.60)", val: "0.6", themeKey: "border_softness", run: ["/usr/local/bin/flux-theme", "set", "border_softness", "0.6"] },
                            { t: "Softer (0.75)", val: "0.75", themeKey: "border_softness", run: ["/usr/local/bin/flux-theme", "set", "border_softness", "0.75"] },
                            { t: "Faint (0.88)", val: "0.88", themeKey: "border_softness", run: ["/usr/local/bin/flux-theme", "set", "border_softness", "0.88"] },
                            { t: "Plain (0.40)", val: "0.4", themeKey: "border_softness", run: ["/usr/local/bin/flux-theme", "set", "border_softness", "0.4"] }
                        ]),
                        row("Taskbar", "Flat is the Flux default", [
                            { t: "Flat", val: "flat", themeKey: "taskbar", run: ["/usr/local/bin/flux-theme", "set", "taskbar", "flat"] },
                            { t: "Floating", val: "floating", themeKey: "taskbar", run: ["/usr/local/bin/flux-theme", "set", "taskbar", "floating"] },
                            { t: "Pill", val: "pill", themeKey: "taskbar", run: ["/usr/local/bin/flux-theme", "set", "taskbar", "pill"] }
                        ]),
                        row("Top centre bubble width", "Wide horizontal pill, 300 px by default", [300, 240, 360, 420].map(function(v) { return themeOpt(String(v) + " px", "center_width", v) })),
                        row("Panel opacity", "0.94 is the Flux default", ["0.86", "0.9", "0.94", "0.98"].map(function(v) { return themeOpt(v, "panel_opacity", v) })),
                        row("Font scale", "Text size across the shell and Flux apps", ["0.9", "1.0", "1.1", "1.2"].map(function(v) { return themeOpt(v + "x", "font_scale", v) })),
                        row("Colour mode", "Dark, light or follow the clock", ["dark", "light", "system"].map(function(v) { return themeOpt(v, "mode", v) })),
                        row("Animations", "Turn off for a still, lighter shell", [themeOpt("On", "animation", "true"), themeOpt("Off", "animation", "false")]),
                        row("Reduce motion", "Short, soft animations only", [themeOpt("Off", "reduce_motion", "false"), themeOpt("On", "reduce_motion", "true")]),
                        row("Touch density", "Bigger buttons for fingers", [themeOpt("Off", "touch_mode", "false"), themeOpt("On", "touch_mode", "true")])
                    ]),
                    section("Top bar layout", [
                        row("Bar items", "What sits on the right of the top bar", [
                            opt("Flux (security, AI, timer, clock)", ["/usr/local/bin/flux-theme", "bar", "security,ai,timer,clock"]),
                            opt("With RAM", ["/usr/local/bin/flux-theme", "bar", "security,ai,ram,timer,clock"]),
                            opt("Minimal (clock)", ["/usr/local/bin/flux-theme", "bar", "clock"]),
                            opt("Battery + clock", ["/usr/local/bin/flux-theme", "bar", "security,ai,battery,timer,clock"])
                        ])
                    ]),
                    section("Widget gallery", widgetRow(), "Add, remove and drag widgets on the desktop. Drag a widget on the desktop to move it; the position is saved."),
                    section("Per-app theme", appThemeRows(), "By default every Flux app follows the system theme live. Pin an app to its own preset here.")
                ]
            },
            keyboard: {
                title: "Keyboard",
                desc: "Default keyboard: Microsoft Designer Compact Keyboard (21Y-00063). Bind the Flux special keys below (niri/xkb key names, e.g. F20, Print, XF86Search, XF86Sleep, Mod+N). The Flux on-screen keyboard follows the theme and shows by itself when no USB, Type Cover or Bluetooth keyboard is attached.",
                sections: [
                    section("On-screen keyboard", [
                        row("Auto show", "Show when no keyboard is attached (including Bluetooth), hide when one connects", [prefOpt("On", "keyboard.auto", "true"), prefOpt("Off", "keyboard.auto", "false")]),
                        row("Mode", "Auto is the default", [prefOpt("Auto", "keyboard.mode", "auto"), prefOpt("Always show", "keyboard.mode", "always"), prefOpt("Never show", "keyboard.mode", "never")]),
                        row("Key size", "48 px keys at Medium", [prefOpt("Small", "keyboard.size", "small"), prefOpt("Medium", "keyboard.size", "medium"), prefOpt("Large", "keyboard.size", "large")]),
                        row("Key sound", "Soft click on each key", [prefOpt("On", "keyboard.sound", "true"), prefOpt("Off", "keyboard.sound", "false")]),
                        row("Try it", "Emoji key: tap for emoji, long press for the Flux AI wheel. Mic key: local dictation", [opt("Show / hide keyboard", ["/usr/local/bin/flux-keyboard", "toggle"]), opt("Keyboard status", ["/usr/local/bin/flux-keyboard", "status"]), opt("Attached keyboards", ["/usr/local/bin/flux-kbd-detect", "status"]), opt("Dictation status", ["/usr/local/bin/flux-dictate", "status"])])
                    ]),
                    section("Special keys", [
                        row("Emoji key (AI wheel)", "Opens the Flux AI wheel", [opt("Show current key", ["/usr/local/bin/flux-keys", "get", "emoji"])]),
                        row("Snipping key", "Screenshot", [opt("Show current key", ["/usr/local/bin/flux-keys", "get", "snip"])]),
                        row("Search key", "Command palette", [opt("Show current key", ["/usr/local/bin/flux-keys", "get", "search"])]),
                        row("Lock key", "Lock the screen", [opt("Show current key", ["/usr/local/bin/flux-keys", "get", "lock"])]),
                        row("Quick note", "", [opt("Show current key", ["/usr/local/bin/flux-keys", "get", "quicknote"])]),
                        row("Keybind file", "Written by flux-keys", [opt("Show keybind file", ["/usr/local/bin/flux-keys", "show"]), opt("Write keybinds again", ["/usr/local/bin/flux-keys", "apply"]), opt("Find a key code", ["/usr/local/bin/flux-terminal", "-e", "/usr/local/bin/flux-keycode"])])
                    ])
                ]
            },
            modes: {
                title: "Modes",
                desc: "Each mode turns on its full automation. Mode looks let a mode pick its own theme preset and wallpaper; Exit restores everything.",
                sections: [
                    section("Focus timer", [
                        row("Timer length", "Used by the top bar timer pill", [prefOpt("25 min", "focus.minutes", 25), prefOpt("50 min", "focus.minutes", 50)])
                    ]),
                    section("Mode looks (theme per mode)", [
                        row("Focus theme", "Empty = keep the current theme", [opt("Keep", ["/usr/local/bin/flux-prefs", "set", "mode.focus.theme", ""])].concat(root.presets.map(function(p) { return prefOpt(p, "mode.focus.theme", p) }))),
                        row("Build theme", "Empty = keep the current theme", [opt("Keep", ["/usr/local/bin/flux-prefs", "set", "mode.build.theme", ""])].concat(root.presets.map(function(p) { return prefOpt(p, "mode.build.theme", p) }))),
                        row("Red theme", "Empty = keep the current theme", [opt("Keep", ["/usr/local/bin/flux-prefs", "set", "mode.red.theme", ""])].concat(root.presets.map(function(p) { return prefOpt(p, "mode.red.theme", p) }))),
                        row("Study theme", "Empty = keep the current theme", [opt("Keep", ["/usr/local/bin/flux-prefs", "set", "mode.study.theme", ""])].concat(root.presets.map(function(p) { return prefOpt(p, "mode.study.theme", p) })))
                    ]),
                    section("Sounds and blocklist", [
                        row("Focus sound", "", [prefOpt("Off", "focus.ambient", "off"), prefOpt("Brown", "focus.ambient", "brown"), prefOpt("Rain", "focus.ambient", "rain"), prefOpt("Lo-fi", "focus.ambient", "lofi")]),
                        row("Study sound", "", [prefOpt("Off", "study.ambient", "off"), prefOpt("Brown", "study.ambient", "brown"), prefOpt("Rain", "study.ambient", "rain"), prefOpt("Lo-fi", "study.ambient", "lofi")]),
                        row("Start a mode now", "Study keeps night light and opens Office + AI. Build pre-warms zram and blocks sleep. Red checks IP/VPN and gives a scratch workspace.", [
                            opt("study", ["/usr/local/bin/flux-mode", "study"]), opt("build", ["/usr/local/bin/flux-mode", "build"]),
                            opt("red", ["/usr/local/bin/flux-mode", "red"]), opt("focus", ["/usr/local/bin/flux-mode", "focus"]),
                            opt("exit", ["/usr/local/bin/flux-mode", "exit"])
                        ])
                    ])
                ]
            },
            touch: {
                title: "Touch",
                desc: "Three-finger tap opens the radial pie menu with your chosen action first. Gestures: swipe from the right edge opens the network panel, bottom centre opens the keyboard, left edge opens the power menu.",
                sections: [
                    section("Radial menu", [
                        row("First action", "", ["snap", "copy", "paste", "screenshot", "screenshot-ai", "ai-wheel", "quick-note", "panic", "mode"].map(function(v) { return prefOpt(v, "radial.action", v) }))
                    ]),
                    section("Quick tools", [
                        row("Try them", "", [opt("Open radial menu", ["/usr/local/bin/flux-radial", "open"]), opt("Quick note", ["/usr/local/bin/flux-quicknote", "toggle"]), opt("On-screen keyboard", ["/usr/local/bin/flux-keyboard", "toggle"])])
                    ])
                ]
            },
            panic: {
                title: "Panic screen",
                desc: "Super+Shift+X stops AI control, then shows this screen and locks input until the secret word is typed.",
                sections: [
                    section("Panic screen", [
                        row("What it shows", "", [prefOpt("Decoy essay in Flux Office", "decoy.mode", "decoy"), prefOpt("Blank screen", "decoy.mode", "blank")])
                    ]),
                    section("Decoy essay", [
                        row("Essay file", "Written below (leave empty for the built-in essay)", [opt("Make sample essay", ["/usr/local/bin/flux-decoy", "make-essay"])])
                    ])
                ]
            },
            network: {
                title: "Network",
                desc: "Wi-Fi uses iwd. Ephemeral identity randomises the hostname and joins untrusted Wi-Fi with a random MAC address.",
                sections: [
                    section("Ephemeral identity", [
                        row("Ephemeral identity", "Random hostname + random Wi-Fi MAC", [
                            opt("Toggle on / off", ["/usr/local/bin/flux-ephemeral", "toggle"]),
                            opt("Show status", ["/usr/local/bin/flux-ephemeral", "status"]),
                            opt("Open Wi-Fi panel", ["/usr/local/bin/flux-wifi-menu"])
                        ])
                    ]),
                    section("Firewall", [
                        row("Firewall", "flux firewall (nftables)", [opt("Status", ["/usr/local/bin/flux-firewall", "status"]), opt("Block all incoming", ["/usr/local/bin/flux-firewall", "on"]), opt("Turn off", ["/usr/local/bin/flux-firewall", "off"])])
                    ])
                ]
            },
            security: {
                title: "Security",
                desc: "Locking, the top bar security dot, AI control and safe defaults. More tools live in the classic app (vault, firewall).",
                sections: [
                    section("Lock screen", [
                        row("Lock after idle (minutes)", "", ["1", "5", "10", "30", "60"].map(function(v) { return prefOpt(v + " min", "security.autolock", v) })),
                        row("Require login after boot", "", [prefOpt("On", "security.login_lock", "true"), prefOpt("Off", "security.login_lock", "false")]),
                        row("Lock now", "", [opt("Lock screen", ["loginctl", "lock-session"]), opt("Panic screen", ["/usr/local/bin/flux-panic", "trigger"])])
                    ]),
                    section("Flux AI control", [
                        row("AI may control mouse and keyboard", "Turn off to stop all AI control at once", [prefOpt("On", "security.ai_control", "true"), prefOpt("Off", "security.ai_control", "false")]),
                        row("Security dot checks", "Comma list: vpn, firewall, updates", [opt("All three (vpn,firewall,updates)", ["/usr/local/bin/flux-prefs", "set", "security.dot_rules", "vpn,firewall,updates"]), opt("Firewall + VPN", ["/usr/local/bin/flux-prefs", "set", "security.dot_rules", "vpn,firewall"]), opt("Off", ["/usr/local/bin/flux-prefs", "set", "security.dot_rules", ""])])
                    ]),
                    section("Sandboxing", [
                        row("App sandbox", "Flux Office and other apps run with reduced filesystem access. Check the report:", [opt("Red sandbox report", ["/usr/local/bin/flux-red-report"])])
                    ])
                ]
            },
            displays: {
                title: "Displays",
                desc: "Scale, refresh rate and night light. Multi-monitor layout is in the classic settings (niri).",
                sections: [
                    section("Display", [
                        row("Scale", "", [prefOpt("1.0x", "display.scale", "1.0"), prefOpt("1.25x", "display.scale", "1.25"), prefOpt("1.5x", "display.scale", "1.5"), prefOpt("2.0x", "display.scale", "2.0")]),
                        row("Refresh rate", "", ["auto", "60", "90", "120"].map(function(v) { return prefOpt(v + (v === "auto" ? "" : " Hz"), "display.refresh", v) })),
                        row("Night light", "Warm colours in the evening", [prefOpt("On", "display.night", "true"), prefOpt("Off", "display.night", "false")]),
                        row("Open display settings", "", [opt("Classic display settings", ["/usr/local/bin/flux", "settings", "display"])])
                    ])
                ]
            },
            sound: {
                title: "Sound",
                desc: "Master volume and the default output and input used by Flux apps.",
                sections: [
                    section("Sound", [
                        row("Master volume", "", ["0", "25", "50", "60", "75", "100"].map(function(v) { return prefOpt(v + "%", "sound.master", v) })),
                        row("Open sound panel", "", [opt("Volume and devices", ["/usr/local/bin/flux", "settings", "sound"])])
                    ])
                ]
            },
            power: {
                title: "Power & memory",
                desc: "Keep Flux light. flux-optimise runs every 15 seconds in the background: it trims clean cache and compacts memory when RAM passes the threshold, keeps zram and swappiness tuned, and never kills apps.",
                sections: [
                    section("Flux Optimise", [
                        row("Auto trim", "Safe trim above the threshold", [prefOpt("On", "optimise.auto", "true"), prefOpt("Off", "optimise.auto", "false")]),
                        row("RAM threshold", "Auto trim starts above this % used", ["60", "70", "75", "80", "85", "90"].map(function(v) { return prefOpt(v + "%", "optimise.threshold", v) })),
                        row("Pause auto trim", "Saver mode pauses it too", [prefOpt("Paused", "optimise.paused", "true"), prefOpt("Running", "optimise.paused", "false")]),
                        row("Do it now", "", [opt("Trim RAM now", ["bash", "-c", "if command -v pkexec >/dev/null 2>&1; then pkexec /usr/local/bin/flux-optimise trim; else /usr/local/bin/flux-optimise trim; fi"]), opt("Upkeep zram + swappiness", ["bash", "-c", "pkexec /usr/local/bin/flux-optimise upkeep 2>/dev/null || /usr/local/bin/flux-optimise upkeep"]), opt("Open Flux Monitor (task manager)", ["/usr/bin/flux-monitor"])])
                    ]),
                    section("Battery care", [
                        row("Charge limit", "Stop charging at this % when the battery supports it", ["60", "70", "80", "90", "100"].map(function(v) { return prefOpt(v + "%", "battery.limit", v) })),
                        row("Saver mode", "Dim to 35%, stop animations, pause auto trim", [opt("Saver on", ["/usr/local/bin/flux-saver", "on"]), opt("Saver off", ["/usr/local/bin/flux-saver", "off"])])
                    ])
                ]
            },
            notifications: {
                title: "Notifications",
                desc: "Do Not Disturb, history (last 200 kept in a small file), per-app mute and snooze. The History tab in the notification panel lists past toasts.",
                sections: [
                    section("Notifications", [
                        row("Do Not Disturb", "", [opt("Toggle DND", ["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "flux-dnd", "toggle"])]),
                        row("Keep history", "Small file in ~/.local/state/flux", [prefOpt("On", "notif.history", "true"), prefOpt("Off", "notif.history", "false")]),
                        row("Muted apps", "Comma list of app names", [prefOpt("Clear all", "notif.muted", "")]),
                        row("Snoozed apps", "Comma list of app=until", [prefOpt("Clear all", "notif.snooze", "")]),
                        row("Open history", "", [opt("Notification panel", ["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "notifications", "toggle"]), opt("Clear history now", ["/usr/local/bin/flux-notifs", "clear"])])
                    ])
                ]
            },
            apps: {
                title: "Apps",
                desc: "Default apps and autostart. Every Flux app follows the system theme live unless pinned in Appearance.",
                sections: [
                    section("Defaults", [
                        row("Default browser", "", ["flux-browser", "google-chrome", "firefox"].map(function(v) { return prefOpt(v, "apps.default_browser", v) })),
                        row("Default terminal", "", ["foot", "kitty", "alacritty"].map(function(v) { return prefOpt(v, "apps.default_terminal", v) })),
                        row("Autostart apps", "Command run at login (empty = none)", [opt("Clear autostart", ["/usr/local/bin/flux-prefs", "set", "apps.autostart", ""])])
                    ]),
                    section("Taskbar", [
                        row("Icons", "Drag icons on the taskbar to reorder; right click for Move left / Move right / Close", [opt("Reset taskbar order", ["/usr/local/bin/flux-taskbar", "reset"]), opt("Show current order", ["/usr/local/bin/flux-taskbar", "order"]), opt("App catalogue", ["/usr/local/bin/flux-taskbar", "catalog"])])
                    ])
                ]
            },
            system: {
                title: "System",
                desc: "Updates, identity and built-in tools. Flux keeps a 600 MiB idle memory target.",
                sections: [
                    section("System", [
                        row("Updates", "Flux checks Arch mirrors and packages", [opt("Check for updates", ["/usr/local/bin/flux-update-check"]), opt("Update now (terminal)", ["/usr/local/bin/flux-terminal", "-e", "/usr/local/bin/flux", "update"])]),
                        row("Panic and decoy", "", [opt("Panic screen", ["/usr/local/bin/flux-panic", "trigger"]), opt("Decoy screen", ["/usr/local/bin/flux-decoy", "show"])]),
                        row("Snapshots", "Save or restore a system snapshot", [opt("Take snapshot", ["/usr/local/bin/flux-snapshot", "create"]), opt("List snapshots", ["/usr/local/bin/flux-snapshot", "list"])]),
                        row("Flux tools", "", [opt("Classic settings app", ["/usr/bin/flux-settings"]), opt("Task manager", ["/usr/bin/flux-monitor"]), opt("Flux Shots editor", ["/usr/local/bin/flux-screenshot", "editor"]), opt("Flux Help handbook", ["/usr/local/bin/flux-terminal", "-e", "/usr/local/bin/flux-help", "list"])]),
                        row("Setup backup", "Theme, keybinds, taskbar order, app themes and mode looks in one file", [opt("Save a backup", ["/usr/local/bin/flux-backup", "export"]), opt("Backup status", ["/usr/local/bin/flux-backup", "status"]), opt("Restore (choose a file in the terminal)", ["/usr/local/bin/flux-terminal", "-e", "bash", "-c", "read -rp 'Backup file: ' f; /usr/local/bin/flux-backup import \"$f\"; read -rp 'Press Enter'"]), opt("Check for updates (never installs)", ["/usr/local/bin/flux-backup", "check"])]),
                        row("Welcome tour", "Theme, keyboard, touch, camera, mic and AI in one short walk", [opt("Run the tour again", ["/usr/local/bin/flux-tour", "--again"]), opt("Tour checks", ["/usr/local/bin/flux-tour", "--check"])]),
                        row("Reset an app", "Moves that app's saved settings aside (kept as a .reset backup)", [opt("Browser", ["/usr/local/bin/flux", "reset-app", "browser"]), opt("Office", ["/usr/local/bin/flux", "reset-app", "office"]), opt("Studio", ["/usr/local/bin/flux", "reset-app", "studio"]), opt("Flux Link", ["/usr/local/bin/flux", "reset-app", "link"]), opt("Keyboard settings", ["/usr/local/bin/flux", "reset-app", "keyboard"])])
                    ])
                ]
            },
            link: {
                title: "Flux Link",
                desc: "Pair your iPad and iPhone over the LAN. Jobs run on the device in its own memory; RAM is not shared. Full plan: docs/flux-link.md",
                sections: [
                    section("Flux Link", [
                        row("Pairing", "Shows a 6-digit code and a QR code for the iOS app", [opt("New pairing code", ["/usr/local/bin/flux-link", "pair"]), opt("Find devices on the network", ["/usr/local/bin/flux-link", "discover"]), opt("List / rename / revoke devices", ["/usr/local/bin/flux-link", "devices"]), opt("Start the LAN service", ["/usr/local/bin/flux-link", "serve"]), opt("Status", ["/usr/local/bin/flux-link", "status"])])
                    ]),
                    section("Share and clipboard", [
                        row("Send", "Pick a file in the terminal; if the device is away it waits in the queue", [opt("Send a file", ["/usr/local/bin/flux-terminal", "-e", "bash", "-c", "read -rp 'File to send: ' f; /usr/local/bin/flux-link send --file \"$f\"; read -rp 'Press Enter'"]), opt("Queue", ["/usr/local/bin/flux-link", "queue", "list"]), opt("Send queued items now", ["/usr/local/bin/flux-link", "queue", "flush"])]),
                        row("Shared clipboard", "Same text on the PC and the device", [opt("Show clipboard", ["/usr/local/bin/flux-link", "clipboard", "get"]), opt("Clear clipboard", ["/usr/local/bin/flux-link", "clipboard", "clear"])]),
                        row("Inbox", "Files and links from the device land in ~/FluxLink/inbox", [opt("List inbox", ["/usr/local/bin/flux-link", "inbox", "list"]), opt("Open inbox folder", ["/usr/local/bin/flux-link", "inbox", "open"])])
                    ])
                ]
            }
        }
    }
    readonly property var pages: buildPages()

    // Flat search index across every setting on every page.
    function searchIndex() {
        const out = []
        const p = root.pages
        for (let t = 0; t < root.tabs.length; t++) {
            const id = root.tabs[t].id
            const page = p[id]
            if (!page) continue
            for (let s = 0; s < page.sections.length; s++) {
                const sec = page.sections[s]
                for (let r = 0; r < sec.rows.length; r++) {
                    const rw = sec.rows[r]
                    for (let o = 0; o < rw.opts.length; o++) {
                        const op = rw.opts[o]
                        out.push({ tab: id, tabLabel: root.tabs[t].label, label: rw.label + " — " + op.t, run: op.run })
                    }
                    if (rw.opts.length === 0) out.push({ tab: id, tabLabel: root.tabs[t].label, label: rw.label, run: [] })
                }
            }
        }
        out.push({ tab: "keyboard", tabLabel: "Keyboard", label: "Keyboard special keys and keybinds", run: [] })
        out.push({ tab: "system", tabLabel: "System", label: "System version and memory target (600 MiB idle)", run: [] })
        return out
    }
    readonly property var index: searchIndex()
    readonly property var searchResults: {
        const q = root.search.trim().toLowerCase()
        if (q === "") return []
        const all = root.index
        const out = []
        for (let i = 0; i < all.length && out.length < 40; i++) {
            if (all[i].label.toLowerCase().indexOf(q) >= 0 || all[i].tabLabel.toLowerCase().indexOf(q) >= 0) out.push(all[i])
        }
        return out
    }
    readonly property var currentPage: root.pages[root.tab] || { title: "", desc: "", sections: [] }

    Process {
        id: queryProc
        command: []
        running: false
        stdout: StdioCollector { onStreamFinished: { root.output = String(this.text).trim() } }
        stderr: StdioCollector { onStreamFinished: { if (root.output === "") root.output = String(this.text).trim() } }
    }
    FileView {
        id: widgetsFile
        path: root.configHome + "/flux/widgets.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const o = JSON.parse(String(widgetsFile.text() || "{}"))
                let any = false
                if (o && Array.isArray(o.widgets)) for (let i = 0; i < o.widgets.length; i++) if (o.widgets[i].on === true) any = true
                root.widgetsOn = any
            } catch (e) {}
        }
    }

    component Chip: Rectangle {
        id: chip
        property string label: ""
        property bool active: false
        property var run: []
        signal tapped()
        height: 34
        width: chipLabel.implicitWidth + 24
        radius: 10
        color: chip.active ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.24) : FluxTheme.surface
        border.width: 1
        border.color: chip.active ? FluxTheme.accentColor : FluxTheme.border
        Text {
            id: chipLabel
            anchors.centerIn: parent
            text: chip.label
            color: chip.active ? FluxTheme.text : FluxTheme.subtext
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: root.theme.typeCaption
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        TapHandler {
            onTapped: {
                if (chip.run && chip.run.length) root.exec(chip.run)
                root.status = chip.label
                chip.tapped()
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.40 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        id: panel
        anchors.centerIn: parent
        width: Math.min(parent.width - root.theme.px(48), root.theme.px(980))
        height: Math.min(parent.height - root.theme.px(80), root.theme.px(700))
        radius: FluxTheme.radius + 4
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Row {
            anchors.fill: parent
            anchors.margins: root.theme.px(14)
            spacing: root.theme.px(12)

            // Left column: title, search, tabs.
            Rectangle {
                width: root.theme.px(188)
                height: parent.height
                radius: FluxTheme.radius
                color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.75)
                Column {
                    anchors.fill: parent
                    anchors.margins: root.theme.px(8)
                    spacing: 4
                    Text {
                        text: "Flux Settings"
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.fs(15)
                        font.weight: Font.DemiBold
                        leftPadding: 8
                        bottomPadding: 4
                    }
                    Rectangle {
                        width: parent.width
                        height: 36
                        radius: 10
                        color: FluxTheme.surface
                        border.width: 1
                        border.color: searchInput.activeFocus ? FluxTheme.accentColor : FluxTheme.border
                        TextInput {
                            id: searchInput
                            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                            verticalAlignment: TextInput.AlignVCenter
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.typeCaption
                            selectByMouse: true
                            clip: true
                            onTextEdited: root.search = text
                            Keys.onEscapePressed: { root.search = ""; text = "" }
                            Text {
                                anchors.fill: parent
                                verticalAlignment: Text.AlignVCenter
                                visible: searchInput.text === ""
                                text: "Search settings"
                                color: FluxTheme.muted
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeCaption
                            }
                        }
                    }
                    Item { width: 1; height: 4 }
                    Repeater {
                        model: root.tabs
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: root.theme.px(31)
                            radius: 10
                            color: root.tab === modelData.id && root.search === "" ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.25) : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                text: modelData.label
                                color: root.tab === modelData.id ? FluxTheme.text : FluxTheme.subtext
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeBody
                            }
                            TapHandler { onTapped: { root.search = ""; searchInput.text = ""; root.tab = modelData.id; root.output = ""; root.status = "" } }
                        }
                    }
                }
            }

            // Right column: page content or search results.
            Item {
                width: parent.width - root.theme.px(188) - root.theme.px(12)
                height: parent.height

                // ── Search results ──────────────────────────────────────────
                Flickable {
                    visible: root.search.trim() !== ""
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: searchCol.implicitHeight
                    clip: true
                    Column {
                        id: searchCol
                        width: parent.width
                        spacing: 6
                        Text {
                            text: "Settings matching \"" + root.search + "\" (" + root.searchResults.length + ")"
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.fs(16)
                            font.weight: Font.DemiBold
                        }
                        Repeater {
                            model: root.searchResults
                            delegate: Rectangle {
                                id: resRow
                                required property var modelData
                                width: searchCol.width
                                height: 40
                                radius: 10
                                color: resHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
                                border.width: 1
                                border.color: FluxTheme.border
                                Text {
                                    anchors { left: parent.left; leftMargin: 12; right: tabTag.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                    text: modelData.label
                                    color: FluxTheme.text
                                    elide: Text.ElideRight
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeCaption
                                }
                                Text {
                                    id: tabTag
                                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                    text: modelData.tabLabel + (modelData.run && modelData.run.length ? "  ▸ apply" : "  ▸ open")
                                    color: FluxTheme.accent2Color
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeCaption
                                }
                                HoverHandler { id: resHov; cursorShape: Qt.PointingHandCursor }
                                TapHandler {
                                    onTapped: {
                                        root.search = ""
                                        searchInput.text = ""
                                        root.tab = modelData.tab
                                        if (modelData.run && modelData.run.length) {
                                            root.exec(modelData.run)
                                            root.status = modelData.label
                                        }
                                    }
                                }
                            }
                        }
                        Text {
                            visible: root.searchResults.length === 0
                            text: "No setting matches. Try: theme, radius, taskbar, widget, security, battery, sound, display, notifications, keyboard, link."
                            color: FluxTheme.muted
                            wrapMode: Text.WordWrap
                            width: parent.width
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.typeCaption
                        }
                    }
                }

                // ── Page content ────────────────────────────────────────────
                Flickable {
                    visible: root.search.trim() === ""
                    anchors.fill: parent
                    contentWidth: width
                    contentHeight: pageCol.implicitHeight + 40
                    clip: true

                    Column {
                        id: pageCol
                        width: parent.width - 8
                        spacing: root.theme.px(10)
                        Text {
                            text: root.currentPage.title
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.fs(17)
                            font.weight: Font.DemiBold
                        }
                        Text {
                            text: root.currentPage.desc
                            color: FluxTheme.subtext
                            wrapMode: Text.WordWrap
                            width: parent.width
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.typeCaption
                        }
                        Repeater {
                            model: root.currentPage.sections
                            delegate: Column {
                                id: secCol
                                required property var modelData
                                width: pageCol.width
                                spacing: 6
                                topPadding: 2
                                Text {
                                    text: secCol.modelData.title
                                    color: FluxTheme.accent2Color
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeBody
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    visible: secCol.modelData.desc !== ""
                                    text: secCol.modelData.desc
                                    color: FluxTheme.muted
                                    wrapMode: Text.WordWrap
                                    width: secCol.width
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeCaption
                                }
                                Repeater {
                                    model: secCol.modelData.rows
                                    delegate: Column {
                                        id: rowCol
                                        required property var modelData
                                        width: secCol.width
                                        spacing: 4
                                        topPadding: 2
                                        bottomPadding: 2
                                        Text {
                                            text: rowCol.modelData.label
                                            color: FluxTheme.text
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: root.theme.typeBody
                                        }
                                        Text {
                                            visible: rowCol.modelData.note !== ""
                                            text: rowCol.modelData.note
                                            color: FluxTheme.muted
                                            wrapMode: Text.WordWrap
                                            width: rowCol.width
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: root.theme.typeCaption
                                        }
                                        Flow {
                                            width: rowCol.width
                                            spacing: 8
                                            Repeater {
                                                model: rowCol.modelData.opts
                                                delegate: Chip {
                                                    required property var modelData
                                                    label: modelData.t
                                                    active: root.isOn(modelData)
                                                    run: modelData.run || []
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Keyboard keybinds (special on the Keyboard tab).
                        Column {
                            visible: root.tab === "keyboard"
                            width: pageCol.width
                            spacing: 8
                            Text {
                                text: "Flux special keys"
                                color: FluxTheme.accent2Color
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeBody
                                font.weight: Font.DemiBold
                            }
                            Repeater {
                                model: root.keyRows
                                delegate: Row {
                                    id: keyRow
                                    required property var modelData
                                    spacing: 10
                                    width: pageCol.width
                                    Text {
                                        text: keyRow.modelData.label
                                        color: FluxTheme.text
                                        width: root.theme.px(230)
                                        anchors.verticalCenter: parent.verticalCenter
                                        font.family: "JetBrainsMono Nerd Font"
                                        font.pixelSize: root.theme.typeBody
                                    }
                                    Rectangle {
                                        width: 150; height: 36; radius: 10
                                        color: FluxTheme.surface
                                        border.width: 1; border.color: FluxTheme.border
                                        TextInput {
                                            id: keyInput
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            verticalAlignment: TextInput.AlignVCenter
                                            color: FluxTheme.text
                                            font.family: "JetBrainsMono Nerd Font"
                                            font.pixelSize: root.theme.typeBody
                                            text: String(FluxTheme.pref("key." + keyRow.modelData.id, ""))
                                            selectByMouse: true
                                        }
                                    }
                                    Rectangle {
                                        width: 78; height: 36; radius: 10
                                        color: FluxTheme.accentColor
                                        Text { anchors.centerIn: parent; text: "Apply"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                        TapHandler {
                                            onTapped: {
                                                const v = keyInput.text.trim()
                                                if (v === "") { root.status = "Key name is empty"; return }
                                                root.exec(["/usr/local/bin/flux-keys", "set", keyRow.modelData.id, v])
                                                root.status = "Saved " + keyRow.modelData.id + " = " + v
                                            }
                                        }
                                    }
                                }
                            }
                            Text {
                                width: pageCol.width
                                wrapMode: Text.WordWrap
                                text: "Show key codes: run flux-keycode, then press a key. Keys are saved to ~/.config/niri/flux-keys.kdl. Full keybind list: SUPER+/ (cheat sheet)."
                                color: FluxTheme.muted
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeCaption
                            }
                        }

                        // Modes: blocked domains text area.
                        Column {
                            visible: root.tab === "modes"
                            width: pageCol.width
                            spacing: 8
                            Text { text: "Blocked domains in Focus (comma separated, written to /etc/hosts)"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            Rectangle {
                                width: pageCol.width; height: 74; radius: 10
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.border
                                TextEdit {
                                    id: hostsEdit
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    color: FluxTheme.text
                                    wrapMode: TextEdit.Wrap
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeCaption
                                    text: String(FluxTheme.pref("focus.hosts", ""))
                                }
                            }
                            Chip {
                                label: "Save blocklist"
                                active: false
                                run: []
                                onTapped: { root.setPref("focus.hosts", hostsEdit.text.replace(/[\r\n]+/g, ",")); root.status = "Blocklist saved" }
                            }
                        }

                        // Panic: essay file and secret word inputs.
                        Column {
                            visible: root.tab === "panic"
                            width: pageCol.width
                            spacing: 8
                            Text { text: "Essay file (.docx): leave empty to use the built-in sample essay"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            Row {
                                spacing: 8
                                Rectangle {
                                    width: pageCol.width - 180; height: 36; radius: 10
                                    color: FluxTheme.surface
                                    border.width: 1; border.color: FluxTheme.border
                                    TextInput {
                                        id: essayEdit
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: FluxTheme.text
                                        font.family: "JetBrainsMono Nerd Font"
                                        font.pixelSize: root.theme.typeCaption
                                        text: String(FluxTheme.pref("decoy.file", ""))
                                        selectByMouse: true
                                    }
                                }
                                Chip {
                                    label: "Save essay file"
                                    active: false
                                    run: []
                                    onTapped: { root.setPref("decoy.file", essayEdit.text.trim()); root.status = "Decoy essay file saved" }
                                }
                            }
                            Text { text: "Secret word"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            Row {
                                spacing: 8
                                Rectangle {
                                    width: 230; height: 36; radius: 10
                                    color: FluxTheme.surface
                                    border.width: 1; border.color: FluxTheme.border
                                    TextInput {
                                        id: secretEdit
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: FluxTheme.text
                                        echoMode: TextInput.Password
                                        font.family: "JetBrainsMono Nerd Font"
                                        font.pixelSize: root.theme.typeBody
                                        text: String(FluxTheme.pref("decoy.secret", "letmeout"))
                                        selectByMouse: true
                                    }
                                }
                                Chip {
                                    label: "Save secret word"
                                    active: false
                                    run: []
                                    onTapped: { root.setPref("decoy.secret", secretEdit.text.trim()); root.status = "Secret word saved" }
                                }
                            }
                        }

                        // Notifications: mute an app by name.
                        Column {
                            visible: root.tab === "notifications"
                            width: pageCol.width
                            spacing: 8
                            Text { text: "Mute or snooze one app (type its name, e.g. flux-browser)"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            Row {
                                spacing: 8
                                Rectangle {
                                    width: 230; height: 36; radius: 10
                                    color: FluxTheme.surface
                                    border.width: 1; border.color: FluxTheme.border
                                    TextInput {
                                        id: notifApp
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: FluxTheme.text
                                        font.family: "JetBrainsMono Nerd Font"
                                        font.pixelSize: root.theme.typeCaption
                                        selectByMouse: true
                                        Text { anchors.fill: parent; verticalAlignment: Text.AlignVCenter; visible: notifApp.text === ""; text: "app name"; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                    }
                                }
                                Chip { label: "Mute"; on: false; run: []; onTapped: { if (notifApp.text.trim() !== "") { root.exec(["/usr/local/bin/flux-notifs", "mute", notifApp.text.trim()]); root.status = "Muted " + notifApp.text.trim() } } }
                                Chip { label: "Snooze 1h"; on: false; run: []; onTapped: { if (notifApp.text.trim() !== "") { root.exec(["/usr/local/bin/flux-notifs", "snooze", notifApp.text.trim(), "1h"]); root.status = "Snoozed " + notifApp.text.trim() } } }
                                Chip { label: "Unmute"; on: false; run: []; onTapped: { if (notifApp.text.trim() !== "") { root.exec(["/usr/local/bin/flux-notifs", "unmute", notifApp.text.trim()]); root.status = "Unmuted " + notifApp.text.trim() } } }
                            }
                        }

                        // Widget gallery status.
                        Row {
                            visible: root.tab === "appearance"
                            spacing: 8
                            Chip { label: "Widgets on"; on: root.widgetsOn; run: ["/usr/local/bin/flux-widgets", "on"] }
                            Chip { label: "Widgets off"; on: !root.widgetsOn; run: ["/usr/local/bin/flux-widgets", "off"] }
                            Chip { label: "Reset widget positions"; on: false; run: ["/usr/local/bin/flux-widgets", "reset"] }
                        }

                        // Shared output box.
                        Rectangle {
                            visible: root.output !== ""
                            width: pageCol.width
                            height: Math.min(root.theme.px(150), outText.implicitHeight + 20)
                            radius: FluxTheme.radius
                            color: FluxTheme.surface
                            border.width: 1
                            border.color: FluxTheme.border
                            Text {
                                id: outText
                                anchors.fill: parent
                                anchors.margins: 10
                                text: root.output
                                color: FluxTheme.text
                                wrapMode: Text.Wrap
                                elide: Text.ElideRight
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeCaption
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: root.status !== ""
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.theme.px(20)
            anchors.bottomMargin: root.theme.px(14)
            width: parent.width - root.theme.px(240)
            elide: Text.ElideRight
            text: root.status
            color: FluxTheme.accent2Color
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: root.theme.typeCaption
        }
        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: root.theme.px(16)
            width: 78; height: 30; radius: 10
            color: closeHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
            border.width: 1; border.color: FluxTheme.border
            Text { anchors.centerIn: parent; text: "Close"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
            HoverHandler { id: closeHov; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: root.close() }
        }
    }
}

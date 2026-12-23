import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux Settings: the same cozy, futuristic look as the desktop. One panel for
// appearance, keyboard and keybinds (Microsoft Designer Compact Keyboard by
// default), mode automation, touch, panic, ephemeral identity and Flux Link.
// Existing tools (firewall, vault, updates, AI) stay in the classic app.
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
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property string tab: "appearance"
    property string output: ""
    property string status: ""

    readonly property var tabs: [
        { id: "appearance", label: "Appearance" },
        { id: "keyboard", label: "Keyboard" },
        { id: "modes", label: "Modes" },
        { id: "touch", label: "Touch" },
        { id: "panic", label: "Panic" },
        { id: "network", label: "Network" },
        { id: "link", label: "Flux Link" }
    ]
    readonly property var accents: [
        { name: "Violet", hex: "#8b7cf6", hex2: "#2dd4bf" },
        { name: "Teal", hex: "#2dd4bf", hex2: "#8b7cf6" },
        { name: "Amber", hex: "#f5b971", hex2: "#e88b6a" },
        { name: "Rose", hex: "#ff5d6c", hex2: "#ffb86b" },
        { name: "Moss", hex: "#6fd6a8", hex2: "#4fb3c9" }
    ]
    readonly property var radialChoices: ["snap", "copy", "paste", "screenshot", "screenshot-ai", "ai-wheel", "quick-note", "panic", "mode"]
    readonly property var soundChoices: ["off", "brown", "rain", "lofi"]
    readonly property var keyRows: [
        { id: "emoji", label: "Emoji key (AI wheel)" },
        { id: "snip", label: "Snipping key (screenshot)" },
        { id: "search", label: "Search key (palette)" },
        { id: "lock", label: "Lock key" },
        { id: "quicknote", label: "Quick note" }
    ]

    function exec(args) { Quickshell.execDetached(args) }
    function setPref(key, value) { exec(["/usr/local/bin/flux-prefs", "set", key, String(value)]) }
    function runQuery(args) {
        root.output = ""
        queryProc.command = args
        queryProc.running = true
    }

    Process {
        id: queryProc
        command: []
        running: false
        stdout: StdioCollector { onStreamFinished: { root.output = String(this.text).trim() } }
        stderr: StdioCollector { onStreamFinished: { if (root.output === "") root.output = String(this.text).trim() } }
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
        width: Math.min(parent.width - root.theme.px(48), root.theme.px(900))
        height: Math.min(parent.height - root.theme.px(96), root.theme.px(640))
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

            // Left tab column.
            Rectangle {
                width: root.theme.px(168)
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
                        bottomPadding: 6
                    }
                    Repeater {
                        model: root.tabs
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width; height: root.theme.px(36); radius: 10
                            color: root.tab === modelData.id ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.25) : "transparent"
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left; anchors.leftMargin: 10
                                text: modelData.label
                                color: root.tab === modelData.id ? FluxTheme.text : FluxTheme.subtext
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeBody
                            }
                            TapHandler { onTapped: { root.tab = modelData.id; root.output = "" } }
                        }
                    }
                    Item { width: 1; height: parent.height - root.theme.px(36) * (root.tabs.length + 1) - 8 }
                    Rectangle {
                        width: parent.width; height: root.theme.px(32); radius: 10
                        color: FluxTheme.surface
                        border.width: 1; border.color: FluxTheme.border
                        Text { anchors.centerIn: parent; text: "Classic settings"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                        TapHandler { onTapped: root.exec(["/usr/bin/flux-settings"]) }
                    }
                }
            }

            // Right content column.
            Item {
                width: parent.width - root.theme.px(168) - root.theme.px(12)
                height: parent.height

                // ── Appearance ─────────────────────────────────────────────
                Column {
                    visible: root.tab === "appearance"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Appearance"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "One theme for the whole of Flux. Changes apply at once, no logout."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Text { text: "Accent preset"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Repeater {
                            model: root.accents
                            delegate: Rectangle {
                                required property var modelData
                                width: 92; height: 40; radius: 12
                                color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.9)
                                border.width: FluxTheme.accent === modelData.hex ? 2 : 1
                                border.color: modelData.hex
                                Text { anchors.centerIn: parent; text: modelData.name; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler {
                                    onTapped: {
                                        root.exec(["/usr/local/bin/flux-theme", "set", "accent", modelData.hex])
                                        root.exec(["/usr/local/bin/flux-theme", "set", "accent2", modelData.hex2])
                                        root.status = "Accent: " + modelData.name
                                    }
                                }
                            }
                        }
                    }
                    Text { text: "Colour mode"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Repeater {
                            model: ["dark", "light", "system"]
                            delegate: Rectangle {
                                required property string modelData
                                width: 92; height: 36; radius: 10
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.border
                                Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler { onTapped: { root.exec(["/usr/local/bin/flux-theme", "set", "mode", modelData]); root.status = "Colour mode: " + modelData } }
                            }
                        }
                    }
                    Text { text: "Modes (each turns on its full automation; Exit restores everything)"; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Repeater {
                            model: ["study", "build", "red", "focus", "exit"]
                            delegate: Rectangle {
                                required property string modelData
                                width: 86; height: 38; radius: 10
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.accent2Color
                                Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler { onTapped: { root.exec(["/usr/local/bin/flux-mode", modelData]); root.status = "Mode: " + modelData } }
                            }
                        }
                    }
                    Text { text: "Bar items include the live RAM and zram pill: add \"ram\" in Appearance -> Bar layout in classic settings."; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // ── Keyboard ───────────────────────────────────────────────
                Column {
                    visible: root.tab === "keyboard"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Keyboard"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Default keyboard: Microsoft Designer Compact Keyboard (black, 21Y-00063).\\nEmoji key opens the Flux AI wheel. Change any Flux special key below (niri/xkb key names, for example F20, Print, XF86Search, XF86Sleep, Mod+N)."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Repeater {
                        model: root.keyRows
                        delegate: Row {
                            required property var modelData
                            spacing: 10
                            width: parent.width
                            Text { text: modelData.label; color: FluxTheme.text; width: root.theme.px(230); anchors.verticalCenter: parent.verticalCenter; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeBody }
                            Rectangle {
                                width: 150; height: 36; radius: 10
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.border
                                TextInput {
                                    id: keyInput
                                    anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: FluxTheme.text
                                    font.family: "JetBrainsMono Nerd Font"
                                    font.pixelSize: root.theme.typeBody
                                    text: String(FluxTheme.pref("key." + modelData.id, ""))
                                    selectByMouse: true
                                }
                                TapHandler {
                                    onTapped: {
                                        var v = String(FluxTheme.pref("key." + modelData.id, ""))
                                        keyInput.text = v
                                    }
                                }
                            }
                            Rectangle {
                                width: 78; height: 36; radius: 10
                                color: FluxTheme.accentColor
                                Text { anchors.centerIn: parent; text: "Apply"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler {
                                    onTapped: {
                                        var v = keyInput.text.trim()
                                        if (v === "") { root.status = "Key name is empty"; return }
                                        root.exec(["/usr/local/bin/flux-keys", "set", modelData.id, v])
                                        root.status = "Saved " + modelData.id + " = " + v
                                    }
                                }
                            }
                        }
                    }
                    Text { text: "Show key codes: run flux-keycode, then press a key. Keys are saved to ~/.config/niri/flux-keys.kdl."; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // ── Modes ──────────────────────────────────────────────────
                Column {
                    visible: root.tab === "modes"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Mode automation"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Focus timer length"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Repeater {
                            model: [25, 50]
                            delegate: Rectangle {
                                required property int modelData
                                width: 86; height: 36; radius: 10
                                color: FluxTheme.surface
                                border.width: 1; border.color: String(FluxTheme.pref("focus.minutes", 25)) === String(modelData) ? FluxTheme.accentColor : FluxTheme.border
                                Text { anchors.centerIn: parent; text: modelData + " min"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler { onTapped: { root.setPref("focus.minutes", modelData); root.status = "Focus timer: " + modelData + " min" } }
                            }
                        }
                    }
                    Text { text: "Blocked domains in Focus (comma separated, written to /etc/hosts)"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Rectangle {
                        width: parent.width; height: 74; radius: 10
                        color: FluxTheme.surface
                        border.width: 1; border.color: FluxTheme.border
                        TextEdit {
                            id: hostsEdit
                            anchors.fill: parent; anchors.margins: 8
                            color: FluxTheme.text
                            wrapMode: TextEdit.Wrap
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.typeCaption
                            text: String(FluxTheme.pref("focus.hosts", ""))
                        }
                    }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 130; height: 34; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "Save blocklist"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: { root.setPref("focus.hosts", hostsEdit.text.replace(/[\\r\\n]+/g, ",")); root.status = "Blocklist saved" } }
                        }
                        Rectangle {
                            width: 110; height: 34; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Focus sound"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler {
                                onTapped: {
                                    var list = ["off", "brown", "rain", "lofi"]
                                    var cur = String(FluxTheme.pref("focus.ambient", "off"))
                                    var next = list[(list.indexOf(cur) + 1) % list.length]
                                    root.setPref("focus.ambient", next)
                                    root.status = "Focus sound: " + next
                                }
                            }
                        }
                        Rectangle {
                            width: 110; height: 34; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Study sound"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler {
                                onTapped: {
                                    var list = ["off", "brown", "rain", "lofi"]
                                    var cur = String(FluxTheme.pref("study.ambient", "rain"))
                                    var next = list[(list.indexOf(cur) + 1) % list.length]
                                    root.setPref("study.ambient", next)
                                    root.status = "Study sound: " + next
                                }
                            }
                        }
                    }
                    Text { text: "Study keeps night light and opens Flux Office + Flux AI. Build pre-warms zram, sets performance governor, opens terminal + editor + browser and blocks sleep. Red checks IP and Tor/VPN, gives a /tmp scratch workspace and logs session times."; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // ── Touch ──────────────────────────────────────────────────
                Column {
                    visible: root.tab === "touch"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Touch"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Three-finger tap opens the radial pie menu with your chosen action first."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Flow {
                        width: parent.width
                        spacing: 8
                        Repeater {
                            model: root.radialChoices
                            delegate: Rectangle {
                                required property string modelData
                                width: 104; height: 36; radius: 10
                                color: FluxTheme.surface
                                border.width: FluxTheme.radialAction === modelData ? 2 : 1
                                border.color: FluxTheme.radialAction === modelData ? FluxTheme.accentColor : FluxTheme.border
                                Text { anchors.centerIn: parent; text: modelData; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler { onTapped: { root.setPref("radial.action", modelData); root.status = "Radial action: " + modelData } }
                            }
                        }
                    }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 150; height: 36; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "Test radial menu"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.exec(["/usr/local/bin/flux-radial", "open"]) }
                        }
                        Rectangle {
                            width: 150; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Open quick note"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.exec(["/usr/local/bin/flux-quicknote", "toggle"]) }
                        }
                    }
                    Text { text: "Quick notes are saved as dated markdown files in ~/.local/share/flux/notes."; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // ── Panic ──────────────────────────────────────────────────
                Column {
                    visible: root.tab === "panic"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Panic screen"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Super+Shift+X stops AI control, then shows this screen and locks input until the secret word is typed."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Repeater {
                            model: [{ id: "decoy", label: "Decoy essay in Flux Office" }, { id: "blank", label: "Blank screen" }]
                            delegate: Rectangle {
                                required property var modelData
                                width: 200; height: 38; radius: 10
                                color: FluxTheme.surface
                                border.width: FluxTheme.decoyMode === modelData.id ? 2 : 1
                                border.color: FluxTheme.decoyMode === modelData.id ? FluxTheme.accentColor : FluxTheme.border
                                Text { anchors.centerIn: parent; text: modelData.label; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                                TapHandler { onTapped: { root.setPref("decoy.mode", modelData.id); root.status = "Panic screen: " + modelData.id } }
                            }
                        }
                    }
                    Text { text: "Essay file (.docx) - leave empty to use the built-in sample essay"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: parent.width - 190; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            TextInput {
                                id: essayEdit
                                anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: FluxTheme.text
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeCaption
                                text: String(FluxTheme.pref("decoy.file", ""))
                                selectByMouse: true
                            }
                        }
                        Rectangle {
                            width: 80; height: 36; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "Save"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: { root.setPref("decoy.file", essayEdit.text.trim()); root.status = "Decoy essay saved" } }
                        }
                        Rectangle {
                            width: 92; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Make essay"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: { root.exec(["/usr/local/bin/flux-decoy", "make-essay"]); root.status = "Sample essay written" } }
                        }
                    }
                    Text { text: "Secret word"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 220; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            TextInput {
                                id: secretEdit
                                anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: FluxTheme.text
                                echoMode: TextInput.Password
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: root.theme.typeBody
                                text: String(FluxTheme.pref("decoy.secret", "letmeout"))
                                selectByMouse: true
                            }
                        }
                        Rectangle {
                            width: 80; height: 36; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "Save"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: { root.setPref("decoy.secret", secretEdit.text.trim()); root.status = "Secret word saved" } }
                        }
                    }
                }

                // ── Network ────────────────────────────────────────────────
                Column {
                    visible: root.tab === "network"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Ephemeral identity"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Randomises the hostname and makes sure Wi-Fi uses a random MAC address before joining untrusted Wi-Fi."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 130; height: 38; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "Toggle on/off"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: { root.exec(["/usr/local/bin/flux-ephemeral", "toggle"]); root.runQuery(["/usr/local/bin/flux-ephemeral", "status"]) } }
                        }
                        Rectangle {
                            width: 100; height: 38; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Refresh"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.runQuery(["/usr/local/bin/flux-ephemeral", "status"]) }
                        }
                    }
                    Text { text: "Wi-Fi MAC randomisation is configured in /etc/systemd/network/99-flux-wifi-random.link."; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // ── Flux Link ──────────────────────────────────────────────
                Column {
                    visible: root.tab === "link"
                    anchors.fill: parent
                    spacing: root.theme.px(10)
                    Text { text: "Flux Link"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.fs(17); font.weight: Font.DemiBold }
                    Text { text: "Pair Matt's iPad and iPhone over the LAN. Jobs run on the device in its own memory; RAM is not shared. iOS limits each app's memory."; color: FluxTheme.subtext; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    Row {
                        spacing: 8
                        Rectangle {
                            width: 130; height: 36; radius: 10
                            color: FluxTheme.accentColor
                            Text { anchors.centerIn: parent; text: "New pairing code"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.runQuery(["/usr/local/bin/flux-link", "pair"]) }
                        }
                        Rectangle {
                            width: 120; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "List devices"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.runQuery(["/usr/local/bin/flux-link", "devices"]) }
                        }
                        Rectangle {
                            width: 110; height: 36; radius: 10
                            color: FluxTheme.surface
                            border.width: 1; border.color: FluxTheme.border
                            Text { anchors.centerIn: parent; text: "Status"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                            TapHandler { onTapped: root.runQuery(["/usr/local/bin/flux-link", "status"]) }
                        }
                    }
                    Text { text: "Start the LAN service: flux link serve (port 8765). Full plan: docs/flux-link.md"; color: FluxTheme.muted; wrapMode: Text.Wrap; width: parent.width; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                }

                // Shared output and status at the bottom right.
                Rectangle {
                    visible: root.output !== ""
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: Math.min(root.theme.px(130), outText.implicitHeight + 20)
                    radius: FluxTheme.radius
                    color: FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.border
                    Text {
                        id: outText
                        anchors.fill: parent; anchors.margins: 10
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

        Text {
            visible: root.status !== ""
            anchors.left: parent.left; anchors.bottom: parent.bottom
            anchors.leftMargin: root.theme.px(20); anchors.bottomMargin: root.theme.px(16)
            text: root.status
            color: FluxTheme.accent2Color
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: root.theme.typeCaption
        }
    }
}

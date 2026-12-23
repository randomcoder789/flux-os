import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../"
import "../components"

// Flux taskbar, docked to the bottom edge (flat by default, radius 20 when
// the theme asks for floating or pill). Start button opens Flux search;
// 64 px app icons sit on a 96 px step and can be dragged to reorder (the new
// order is saved to ~/.config/flux/taskbar.json by flux-taskbar); right click
// opens Move left / Move right / Close. The tray on the right holds Wi-Fi,
// sound, battery, notifications and the RAM pill: left click opens Quick
// settings, right click opens Flux Monitor (task manager).
PanelWindow {
    id: root
    property var screen
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    anchors { bottom: true; left: true; right: true }
    implicitHeight: 72
    color: "transparent"
    exclusionMode: ExclusionMode.Normal
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "flux-taskbar"

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")
    readonly property var defaultOrder: ["browser", "office", "files", "ai", "red", "terminal", "settings", "freebuff", "camera", "monitor", "shots"]
    property var order: defaultOrder
    property var running: ({})
    property int dragIndex: -1
    property real dragDx: 0
    property int dropIndex: -1
    property int menuIndex: -1
    property int ramPct: -1
    property string batteryText: ""
    property string wifiText: "Wi-Fi"
    property bool floating: FluxTheme.taskbarStyle !== "flat"
    readonly property int iconSize: 64
    readonly property int step: 96

    readonly property var titles: ({
        browser: "Flux Browser", office: "Flux Office", files: "Flux Files", ai: "Flux AI",
        red: "Flux Red", terminal: "Terminal", settings: "Flux Settings", freebuff: "Freebuff",
        camera: "Flux Camera", monitor: "Flux Monitor", shots: "Flux Shots", link: "Flux Link"
    })
    readonly property var launches: ({
        browser: ["/usr/local/bin/flux-browser-open"], office: ["/usr/local/bin/flux-office-sandbox"],
        files: ["/usr/bin/flux-files"], ai: ["/usr/local/bin/flux-ai-start"],
        red: ["/usr/bin/flux-red"], terminal: ["/usr/local/bin/flux-terminal"],
        settings: ["/usr/local/bin/flux", "settings"], camera: ["/usr/bin/flux-camera"],
        freebuff: ["/usr/local/bin/flux-ai-freebuff"],
        monitor: ["/usr/bin/flux-monitor"], shots: ["/usr/local/bin/flux-screenshot", "editor"],
        link: ["/usr/local/bin/flux-terminal", "-e", "/usr/local/bin/flux-link"]
    })
    readonly property var processNames: ({
        browser: "flux-browser", office: "flux-office", files: "flux-files", ai: "flux-ai",
        red: "flux-red", terminal: "foot", settings: "flux-settings", freebuff: "freebuff",
        camera: "flux-camera", monitor: "flux-monitor", shots: "flux-shot", link: "flux-link"
    })

    function iconSource(name) { return "/usr/share/flux/icons/flux-" + name + ".svg" }
    function titleFor(name) { return root.titles[name] || name }
    function launch(name) {
        const cmd = root.launches[name]
        if (cmd && cmd.length) Quickshell.execDetached(cmd)
        root.menuIndex = -1
    }
    function parseOrder(raw) {
        try {
            const o = JSON.parse(String(raw || "{}"))
            if (o && Array.isArray(o.order) && o.order.length)
                root.order = o.order.filter(function(x) { return typeof x === "string" })
        } catch (e) {}
    }
    function updateDrop(index) {
        root.dropIndex = Math.max(0, Math.min(root.order.length - 1, index + Math.round(root.dragDx / root.step)))
    }
    function finishDrag() {
        const from = root.dragIndex
        const to = root.dropIndex
        root.dragIndex = -1
        root.dragDx = 0
        root.dropIndex = -1
        if (from < 0 || to < 0 || from === to) return
        const arr = root.order.slice()
        const moved = arr.splice(from, 1)[0]
        arr.splice(to, 0, moved)
        root.order = arr
        Quickshell.execDetached(["/usr/local/bin/flux-taskbar", "order", arr.join(",")])
    }
    function moveApp(index, dir) {
        const j = index + dir
        if (index < 0 || j < 0 || j >= root.order.length) return
        const arr = root.order.slice()
        const tmp = arr[index]
        arr[index] = arr[j]
        arr[j] = tmp
        root.order = arr
        Quickshell.execDetached(["/usr/local/bin/flux-taskbar", "order", arr.join(",")])
        root.menuIndex = j
    }
    function closeApp(index) {
        const name = root.order[index]
        const proc = root.processNames[name]
        root.menuIndex = -1
        if (proc) Quickshell.execDetached(["pkill", "-x", proc])
    }
    function openQuickSettings() {
        Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "quick-settings", "toggle"])
    }
    function toggleNotifications() {
        Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "notifications", "toggle"])
    }

    FileView {
        id: orderFile
        path: root.configHome + "/flux/taskbar.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseOrder(orderFile.text())
    }
    Process {
        id: psProc
        command: ["bash", "-c", "ps -eo comm= 2>/dev/null | sort -u"]
        stdout: StdioCollector {
            onStreamFinished: {
                const set = {}
                const names = root.processNames
                const seen = String(this.text || "").split("\n")
                for (const key in names) {
                    for (const s of seen) {
                        if (s.trim() === names[key] || s.trim().indexOf(names[key]) === 0) { set[key] = true; break }
                    }
                }
                // Flux AI lives inside the shell process once started.
                if (seen.length > 0) set["ai"] = true
                root.running = set
            }
        }
    }
    Process {
        id: statProc
        command: ["bash", "-c",
            "awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{if(t>0) printf \"%d\", (t-a)*100/t}' /proc/meminfo; echo; " +
            "cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -1; echo; " +
            "cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -1; echo; " +
            "/usr/local/bin/flux-wifi radio status 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                const l = String(this.text || "").split("\n")
                const n = parseInt(l[0], 10)
                if (!isNaN(n)) root.ramPct = n
                const cap = (l[1] || "").trim()
                const st = (l[2] || "").trim()
                if (cap !== "") {
                    root.batteryText = (st === "Charging" ? "⚡ " : "") + cap + "%"
                } else {
                    root.batteryText = "AC"
                }
                const w = (l[3] || "").trim()
                root.wifiText = w === "disabled" ? "Wi-Fi off" : "Wi-Fi"
            }
        }
    }
    Timer {
        interval: 4000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!psProc.running) psProc.running = true
            if (!statProc.running) statProc.running = true
        }
    }
    Connections {
        target: Popups
        function onQuickSettingsOpenChanged() { if (Popups.quickSettingsOpen) root.menuIndex = -1 }
    }

    component TrayChip: Rectangle {
        id: chip
        property string label: ""
        property string tip: ""
        property color tint: FluxTheme.subtext
        signal tapped()
        signal rightTapped()
        height: 36
        width: Math.max(38, chipLabel.implicitWidth + 22)
        radius: 18
        color: chipHov.hovered ? FluxTheme.surfaceHigh : "transparent"
        border.width: 1
        border.color: FluxTheme.border
        Text {
            id: chipLabel
            anchors.centerIn: parent
            text: chip.label
            color: chip.tint
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 12
        }
        HoverHandler { id: chipHov; cursorShape: Qt.PointingHandCursor }
        TapHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onTapped: function(point, button) {
                if (button === Qt.RightButton) chip.rightTapped()
                else chip.tapped()
            }
        }
        BarTooltip { target: chip; text: chip.tip; shown: chipHov.hovered }
    }

    // The bar itself. Flat: full width, square corners, one soft top line.
    Rectangle {
        id: bar
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        anchors.leftMargin: root.floating ? 10 : 0
        anchors.rightMargin: root.floating ? 10 : 0
        anchors.bottomMargin: root.floating ? 8 : 0
        height: 72
        radius: root.floating ? FluxTheme.radius : 0
        color: Qt.rgba(FluxTheme.panel.r, FluxTheme.panel.g, FluxTheme.panel.b, FluxTheme.panelOpacity)
        border.width: root.floating || FluxTheme.taskbarStyle === "pill" ? 1 : 0
        border.color: FluxTheme.border

        // Flat taskbar: a single soft line along the top edge.
        Rectangle {
            visible: !root.floating
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 1
            color: FluxTheme.border
        }
        // Click anywhere empty closes the right-click menu.
        MouseArea {
            anchors.fill: parent
            onClicked: root.menuIndex = -1
            z: 0
        }

        // ── Start button ────────────────────────────────────────────────
        Rectangle {
            id: startBtn
            anchors { left: parent.left; leftMargin: root.theme.px(10); verticalCenter: parent.verticalCenter }
            width: 56; height: 56; radius: 16
            color: startHov.hovered || startTap.pressed ? FluxTheme.surfaceHigh : "transparent"
            z: 1
            Text {
                anchors.centerIn: parent
                text: "✦"
                color: FluxTheme.accentColor
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 26
            }
            HoverHandler { id: startHov; cursorShape: Qt.PointingHandCursor }
            TapHandler {
                id: startTap
                onTapped: Quickshell.execDetached(["quickshell", "-c", Quickshell.shellDir, "ipc", "call", "command-palette", "toggle"])
            }
            BarTooltip { target: startBtn; text: "Start: Flux search (apps, files, settings, chats, web, AI)"; shown: startHov.hovered }
        }

        // ── Centred app icons: 64 px on a 96 px step, drag to reorder ───
        Item {
            id: appsArea
            anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter }
            anchors.horizontalCenterOffset: 40
            width: root.order.length * root.step
            height: 64
            z: 2

            Repeater {
                model: root.order
                delegate: Item {
                    id: appItem
                    required property string modelData
                    required property int index
                    readonly property bool isDrag: root.dragIndex === index
                    readonly property int shift: {
                        if (root.dragIndex < 0 || root.dropIndex < 0 || root.dragIndex === index) return 0
                        if (root.dragIndex < root.dropIndex && index > root.dragIndex && index <= root.dropIndex) return -root.step
                        if (root.dragIndex > root.dropIndex && index < root.dragIndex && index >= root.dropIndex) return root.step
                        return 0
                    }
                    x: index * root.step + shift + (isDrag ? root.dragDx : 0)
                    y: 0
                    width: root.step
                    height: 64
                    z: isDrag ? 8 : 1
                    Behavior on x {
                        enabled: !appItem.isDrag
                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                    }

                    // Hover / active tile behind the icon.
                    Rectangle {
                        anchors.centerIn: parent
                        width: 76; height: 60; radius: 16
                        color: appItem.isDrag ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.18)
                             : appHov.hovered ? FluxTheme.surfaceHigh : "transparent"
                    }
                    // Drop slot outline where the icon will land.
                    Rectangle {
                        visible: root.dragIndex >= 0 && root.dropIndex === appItem.index && root.dragIndex !== appItem.index
                        anchors.centerIn: parent
                        width: 72; height: 58; radius: 16
                        color: "transparent"
                        border.width: 2
                        border.color: FluxTheme.accentColor
                    }
                    Image {
                        id: appIcon
                        anchors.centerIn: parent
                        width: root.iconSize; height: root.iconSize
                        source: root.iconSource(appItem.modelData)
                        sourceSize.width: 128; sourceSize.height: 128
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        scale: appItem.isDrag ? 1.12 : appHov.hovered ? 1.05 : 1.0
                        opacity: appItem.isDrag ? 0.92 : 1.0
                        Behavior on scale { NumberAnimation { duration: 110 } }
                    }
                    // Running mark.
                    Rectangle {
                        visible: root.running[appItem.modelData] === true || root.menuIndex === appItem.index
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: 14; height: 4; radius: 2
                        color: FluxTheme.accentColor
                    }
                    // Hover label above the icon.
                    Rectangle {
                        visible: appHov.hovered && !appItem.isDrag
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.top
                        anchors.bottomMargin: 2
                        width: tipText.implicitWidth + 18; height: 24; radius: 10
                        color: FluxTheme.surface
                        border.width: 1; border.color: FluxTheme.border
                        z: 12
                        Text {
                            id: tipText
                            anchors.centerIn: parent
                            text: root.titleFor(appItem.modelData)
                            color: FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 11
                        }
                    }
                    HoverHandler { id: appHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        id: appTap
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onTapped: function(point, button) {
                            if (button === Qt.RightButton) {
                                root.menuIndex = appItem.index
                            } else {
                                root.launch(appItem.modelData)
                            }
                        }
                    }
                    DragHandler {
                        id: appDrag
                        target: null
                        xAxis.enabled: true
                        yAxis.enabled: false
                        onActiveChanged: {
                            if (active) {
                                root.menuIndex = -1
                                root.dragIndex = appItem.index
                                root.dragDx = 0
                                root.dropIndex = appItem.index
                            } else if (root.dragIndex === appItem.index) {
                                root.finishDrag()
                            }
                        }
                        onActiveTranslationChanged: {
                            if (!active || root.dragIndex !== appItem.index) return
                            root.dragDx = activeTranslation.x
                            root.updateDrop(appItem.index)
                        }
                    }
                }
            }
        }

        // ── Right-click action strip (Move left / Move right / Close) ───
        Rectangle {
            id: ctx
            visible: root.menuIndex >= 0
            z: 20
            anchors { right: tray.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            width: ctxRow.implicitWidth + 12
            height: 44
            radius: 14
            color: FluxTheme.surface
            border.width: 1
            border.color: FluxTheme.border
            Row {
                id: ctxRow
                anchors.centerIn: parent
                spacing: 4
                Repeater {
                    model: [
                        { t: "◀ Left", act: "left" },
                        { t: "Right ▶", act: "right" },
                        { t: "Open", act: "open" },
                        { t: "Close", act: "close" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: ctxLabel.implicitWidth + 18
                        height: 32
                        radius: 10
                        color: ctxHov.hovered ? FluxTheme.surfaceHigh : "transparent"
                        Text {
                            id: ctxLabel
                            anchors.centerIn: parent
                            text: modelData.t
                            color: modelData.act === "close" ? "#ff8a8a" : FluxTheme.text
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 12
                        }
                        HoverHandler { id: ctxHov; cursorShape: Qt.PointingHandCursor }
                        TapHandler {
                            onTapped: {
                                const i = root.menuIndex
                                if (modelData.act === "left") root.moveApp(i, -1)
                                else if (modelData.act === "right") root.moveApp(i, 1)
                                else if (modelData.act === "open") root.launch(root.order[i])
                                else root.closeApp(i)
                            }
                        }
                    }
                }
            }
        }

        // ── Tray ────────────────────────────────────────────────────────
        Row {
            id: tray
            anchors { right: parent.right; rightMargin: root.theme.px(10); verticalCenter: parent.verticalCenter }
            spacing: 6
            z: 3
            TrayChip {
                label: root.wifiText
                tip: "Network (opens Quick settings)"
                onTapped: root.openQuickSettings()
            }
            TrayChip {
                label: "Sound"
                tip: "Volume (opens Quick settings)"
                onTapped: root.openQuickSettings()
            }
            TrayChip {
                label: root.batteryText === "" ? "Battery" : root.batteryText
                tint: root.batteryText.indexOf("⚡") >= 0 ? FluxTheme.accentColor : FluxTheme.subtext
                tip: "Battery and saver mode (opens Quick settings)"
                onTapped: root.openQuickSettings()
            }
            TrayChip {
                label: "Bell"
                tip: "Notifications and history"
                onTapped: root.toggleNotifications()
            }
            TrayChip {
                label: root.ramPct >= 0 ? "RAM " + root.ramPct + "%" : "RAM"
                tint: root.ramPct >= 85 ? "#ff8a8a" : root.ramPct >= 70 ? "#ffd479" : FluxTheme.accentColor
                tip: "RAM: left click Quick settings, right click Flux Monitor (task manager)"
                onTapped: root.openQuickSettings()
                onRightTapped: Quickshell.execDetached(["/usr/bin/flux-monitor"])
            }
            TrayChip {
                label: "⏻"
                tip: "Quick settings (brightness, volume, Wi-Fi, DND, modes, battery)"
                onTapped: root.openQuickSettings()
            }
        }

        // Thin accent progress line along the very bottom of the taskbar while
        // RAM is above 85 % (visual hint that Trim RAM is worth a click).
        Rectangle {
            visible: root.ramPct >= 85
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 2
            color: Qt.rgba(1.0, 0.54, 0.54, 0.75)
        }
    }
}

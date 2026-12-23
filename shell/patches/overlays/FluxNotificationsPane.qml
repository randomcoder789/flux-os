import QtQuick
import Quickshell
import Quickshell.Io
import "../services/"
import "../"
import "../components"

// Flux notification panel: Now (live toasts) and History (the last 200
// notifications from flux-notifs in ~/.local/state/flux/notifications.jsonl),
// plus the focus timer / Do Not Disturb row. History rows can snooze the app
// for an hour or mute it for good; Clear empties the history file.
Item {
    id: root
    required property ThemeSet theme
    readonly property int bodyHeight: col.implicitHeight + theme.popupPadding * 2
    readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")
    property string tab: "now"
    property var history: []

    function parseHistory(raw) {
        const out = []
        const lines = String(raw || "").split("\n")
        for (let i = lines.length - 1; i >= 0 && out.length < 200; i--) {
            const t = lines[i].trim()
            if (t === "") continue
            try {
                const o = JSON.parse(t)
                if (o && (o.text || o.app)) out.push(o)
            } catch (e) {}
        }
        root.history = out
    }
    function clockText(sec) {
        const d = new Date((sec || 0) * 1000)
        const h = d.getHours(), m = d.getMinutes()
        return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
    }

    FileView {
        id: historyFile
        path: root.stateHome + "/flux/notifications.jsonl"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseHistory(historyFile.text())
    }
    Connections {
        target: Popups
        function onNotificationsOpenChanged() { if (Popups.notificationsOpen) historyFile.reload() }
    }

    component TabBtn: Rectangle {
        id: tb
        property string label: ""
        property bool on: false
        signal tapped()
        width: tabLabel.implicitWidth + 28
        height: 30
        radius: 10
        color: tb.on ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.22) : "transparent"
        border.width: 1
        border.color: tb.on ? FluxTheme.accentColor : FluxTheme.border
        Text {
            id: tabLabel
            anchors.centerIn: parent
            text: tb.label
            color: tb.on ? FluxTheme.text : FluxTheme.subtext
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 12
        }
        TapHandler { onTapped: tb.tapped() }
    }

    Column {
        id: col
        width: parent.width
        spacing: root.theme.px(6)
        FluxFocusBar {
            id: focusBar
            width: parent.width
            theme: root.theme
        }
        Row {
            spacing: 8
            TabBtn { label: "Notifications"; on: root.tab === "now"; onTapped: root.tab = "now" }
            TabBtn { label: "History (" + root.history.length + ")"; on: root.tab === "history"; onTapped: { root.tab = "history"; historyFile.reload() } }
            Rectangle {
                visible: root.tab === "history"
                width: clearLabel.implicitWidth + 24
                height: 30
                radius: 10
                color: clearHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
                border.width: 1
                border.color: FluxTheme.border
                Text {
                    id: clearLabel
                    anchors.centerIn: parent
                    text: "Clear history"
                    color: "#ff8a8a"
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 12
                }
                HoverHandler { id: clearHov; cursorShape: Qt.PointingHandCursor }
                TapHandler {
                    onTapped: {
                        Quickshell.execDetached(["/usr/local/bin/flux-notifs", "clear"])
                        root.history = []
                    }
                }
            }
        }
        NotificationList {
            id: notifList
            width: parent.width
            visible: root.tab === "now"
        }
        Rectangle {
            visible: root.tab === "history"
            width: parent.width
            height: 340
            radius: FluxTheme.radius - 4
            color: FluxTheme.surface
            border.width: 1
            border.color: FluxTheme.border
            clip: true
            ListView {
                id: histList
                anchors { fill: parent; margins: 8 }
                spacing: 6
                model: root.history
                delegate: Rectangle {
                    required property var modelData
                    width: histList.width
                    height: histCol.implicitHeight + 16
                    radius: 12
                    color: FluxTheme.surfaceHigh
                    Column {
                        id: histCol
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10 }
                        spacing: 4
                        Row {
                            spacing: 8
                            width: parent.width
                            Text {
                                text: String(modelData.app || "app")
                                color: FluxTheme.accentColor
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }
                            Text {
                                text: root.clockText(modelData.time)
                                color: FluxTheme.muted
                                font.family: "JetBrainsMono Nerd Font"
                                font.pixelSize: 11
                            }
                        }
                        Text {
                            width: parent.width
                            text: String(modelData.text || "")
                            color: FluxTheme.text
                            wrapMode: Text.WordWrap
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: 12
                        }
                        Row {
                            spacing: 8
                            Rectangle {
                                width: 92; height: 26; radius: 9
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.border
                                Text { anchors.centerIn: parent; text: "Snooze 1h"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                                TapHandler {
                                    onTapped: Quickshell.execDetached(["/usr/local/bin/flux-notifs", "snooze", String(modelData.app || "app"), "1h"])
                                }
                            }
                            Rectangle {
                                width: 92; height: 26; radius: 9
                                color: FluxTheme.surface
                                border.width: 1; border.color: FluxTheme.border
                                Text { anchors.centerIn: parent; text: "Mute app"; color: FluxTheme.subtext; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 11 }
                                TapHandler {
                                    onTapped: Quickshell.execDetached(["/usr/local/bin/flux-notifs", "mute", String(modelData.app || "app")])
                                }
                            }
                        }
                    }
                }
                Text {
                    anchors.centerIn: parent
                    visible: root.history.length === 0
                    text: "No notification history yet"
                    color: FluxTheme.muted
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: 12
                }
            }
        }
    }
}

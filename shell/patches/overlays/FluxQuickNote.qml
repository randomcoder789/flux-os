import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux quick note (Super+N): small floating scratchpad. Save writes a dated
// markdown file under ~/.local/share/flux/notes; one tap sends the note to
// Flux AI for a short summary. Built only while open.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "quick-note"; open: Popups.quickNoteOpen }
    visible: life.mapped
    Component.onCompleted: { Popups.quickNoteOpen = true; noteText.forceActiveFocus() }
    function close() { Popups.quickNoteOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property string status: ""
    property string summary: ""
    property string savedPath: ""

    function saveNote() {
        if (noteText.text.trim() === "") { root.status = "Write something first."; return }
        saveProc.command = ["/usr/local/bin/flux-quicknote", "save", "--text", noteText.text]
        saveProc.running = true
    }
    function summariseNote() {
        root.summary = ""
        root.status = "Asking Flux AI..."
        const text = noteText.text
        if (text.trim() === "") { root.status = "Write something first."; return }
        aiProc.command = ["/usr/bin/flux-ai-client", "ask", "--action", "summarise",
            "--prompt", "Summarise this quick note in 3 short bullets. Keep names and dates.",
            "--context-text", text]
        aiProc.running = true
    }

    Process {
        id: saveProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "") { root.savedPath = t; root.status = "Saved: " + t }
            }
        }
    }
    Process {
        id: aiProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "") { root.summary = t; root.status = "" }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const t = String(this.text).trim()
                if (t !== "" && root.summary === "") { root.summary = t; root.status = "" }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.30 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        id: card
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: root.theme.px(110)
        width: Math.min(parent.width - root.theme.px(48), root.theme.px(520))
        height: Math.min(parent.height - root.theme.px(200), root.theme.px(430))
        radius: FluxTheme.radius + 4
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.accentColor
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Column {
            anchors.fill: parent
            anchors.margins: root.theme.px(14)
            spacing: root.theme.px(8)

            Row {
                width: parent.width
                spacing: root.theme.px(8)
                Text {
                    text: "Quick note"
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: root.theme.fs(17)
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
                Item { width: parent.width - parent.children[0].width - parent.children[2].width - parent.children[3].width - parent.children[4].width - 40; height: 1 }
                Rectangle {
                    width: saveText.implicitWidth + 24; height: root.theme.px(34); radius: 10
                    color: FluxTheme.accentColor
                    Text { id: saveText; anchors.centerIn: parent; text: "Save"; color: FluxTheme.onAccent; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    TapHandler { onTapped: root.saveNote() }
                }
                Rectangle {
                    width: aiText.implicitWidth + 24; height: root.theme.px(34); radius: 10
                    color: FluxTheme.surface
                    border.width: 1; border.color: FluxTheme.accent2Color
                    Text { id: aiText; anchors.centerIn: parent; text: "Send to Flux AI"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeCaption }
                    TapHandler { onTapped: root.summariseNote() }
                }
                Rectangle {
                    width: root.theme.px(34); height: root.theme.px(34); radius: 10
                    color: FluxTheme.surface
                    Text { anchors.centerIn: parent; text: "x"; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: root.theme.typeBody }
                    TapHandler { onTapped: root.close() }
                }
            }

            Rectangle {
                width: parent.width
                height: parent.height - root.theme.px(124)
                radius: FluxTheme.radius
                color: FluxTheme.surface
                border.width: 1
                border.color: noteText.activeFocus ? FluxTheme.accentColor : FluxTheme.border
                Flickable {
                    anchors.fill: parent
                    anchors.margins: root.theme.px(10)
                    clip: true
                    contentWidth: width
                    contentHeight: noteText.height
                    TextEdit {
                        id: noteText
                        width: parent.width
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.typeBody
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        focus: true
                        Text {
                            anchors.fill: parent
                            visible: noteText.text === ""
                            text: "Write a thought. Save writes a dated markdown file."
                            color: FluxTheme.muted
                            font.family: "JetBrainsMono Nerd Font"
                            font.pixelSize: root.theme.typeBody
                        }
                    }
                }
            }

            Text {
                visible: root.status !== ""
                width: parent.width
                text: root.status
                color: FluxTheme.accent2Color
                elide: Text.ElideMiddle
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
            Text {
                visible: root.summary !== ""
                width: parent.width
                height: Math.min(implicitHeight, root.theme.px(110))
                text: root.summary
                color: FluxTheme.text
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
        }
    }
}

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux AI side panel. Built only while open and destroyed on close.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "ai-panel"; open: Popups.aiPanelOpen }
    visible: life.mapped
    Component.onCompleted: Popups.aiPanelOpen = true
    function close() { Popups.aiPanelOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property string action: "explain"
    property string promptText: ""
    property string chatLog: ""
    property string contextJson: ""
    property string contextPreview: ""
    property string contextSource: "none"
    property string contextTitle: ""
    property string contextText: ""
    property string screenshotPath: ""
    property bool reading: false
    property bool asking: false
    property bool showPreview: false

    function readWindow() {
        if (root.reading) return
        root.reading = true
        root.showPreview = false
        contextProc.command = ["/usr/bin/flux-ai-context", "--screenshot"]
        contextProc.running = true
    }

    function sendAsk() {
        if (root.asking) return
        const q = root.promptText.trim()
        if (q === "" && root.action === "ask") return
        root.asking = true
        let cmd = ["/usr/bin/flux-ai-client", "ask", "--action", root.action, "--prompt", q === "" ? "Help me with what is open." : q]
        if (root.contextText !== "") cmd = cmd.concat(["--context-text", root.contextText])
        if (root.screenshotPath !== "") cmd = cmd.concat(["--image", root.screenshotPath])
        root.chatLog += "\n\nYou: " + (q === "" ? "[" + root.action + "]" : q) + "\n"
        Quickshell.execDetached(["/usr/local/bin/flux-chats", "add", "You: " + (q === "" ? "[" + root.action + "]" : q)])
        askProc.command = cmd
        askProc.running = true
    }

    Process {
        id: contextProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = String(this.text).trim()
                root.contextJson = raw
                root.reading = false
                try {
                    const j = JSON.parse(raw)
                    root.contextSource = String(j.source || "window-only")
                    root.contextTitle = String(j.app_id || "") + (j.title ? " - " + j.title : "")
                    root.screenshotPath = String(j.screenshot || "")
                    let preview = "Window: " + root.contextTitle + "\nSource: " + root.contextSource + "\n"
                    if (j.sensitive) preview += "Sensitive field: " + String(j.sensitive_kind || "yes") + "\n"
                    const body = String(j.text || "")
                    if (body !== "") preview += "\n" + body.slice(0, 4000) + (body.length > 4000 ? "\n[more is sent; preview stops here]" : "")
                    if (root.screenshotPath !== "") preview += "\n\nScreenshot: one image of the focused output is attached."
                    root.contextPreview = preview
                    root.contextText = preview + (body.length > 4000 ? "\n\n" + body.slice(4000) : "")
                    root.showPreview = true
                } catch (e) {
                    root.contextText = ""
                    root.contextPreview = "Could not read the focused window."
                    root.showPreview = true
                }
            }
        }
    }

    Process {
        id: askProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const text = String(this.text).trim()
                if (text !== "") root.chatLog += "AI: " + text + "\n"
                if (text !== "") Quickshell.execDetached(["/usr/local/bin/flux-chats", "add", "AI: " + text.slice(0, 1800)])
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const err = String(this.text).trim()
                if (err !== "") root.chatLog += "[error] " + err + "\n"
            }
        }
        onExited: { root.asking = false }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.28 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        id: panel
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: Math.min(parent.width - root.theme.px(60), Math.max(root.theme.px(380), parent.width * 0.40))
        color: Theme.background
        border.color: Theme.outlineSoft
        border.width: 1
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Column {
            anchors.fill: parent
            anchors.margins: root.theme.px(16)
            spacing: root.theme.px(10)

            Row {
                width: parent.width
                height: root.theme.px(40)
                Text {
                    text: "Flux AI"
                    color: Theme.textPrimary
                    font.pixelSize: root.theme.typePageTitle
                    font.weight: Font.DemiBold
                    anchors.verticalCenter: parent.verticalCenter
                }
                Item { width: parent.width - parent.children[0].width - closeBtn.width; height: 1 }
                RimeIconButton {
                    id: closeBtn
                    glyph: "󰅖"
                    label: "Close AI panel"
                    radius: height / 2
                    onActivated: root.close()
                }
            }

            Rectangle {
                width: parent.width
                height: root.theme.px(42)
                radius: root.theme.radiusM
                color: root.reading ? "#7a1f27" : Theme.surfaceHigh
                border.width: 1
                border.color: root.reading ? "#ff8b94" : Theme.outlineSoft
                Text {
                    anchors { left: parent.left; leftMargin: root.theme.px(12); right: readBtn.left; rightMargin: root.theme.px(8); verticalCenter: parent.verticalCenter }
                    text: root.reading ? "SCREEN READING ON - capture in progress" : (root.contextSource === "none" ? "No window read yet. Reading is opt-in." : "Read: " + root.contextSource)
                    color: root.reading ? "#ffffff" : Theme.textSecondary
                    font.pixelSize: root.theme.typeCaption
                    elide: Text.ElideRight
                }
                Rectangle {
                    id: readBtn
                    anchors { right: parent.right; rightMargin: root.theme.px(6); verticalCenter: parent.verticalCenter }
                    width: root.theme.px(128); height: root.theme.px(32); radius: root.theme.radiusM
                    color: readClick.pressed ? "#34505b" : Theme.surface
                    border.width: 1; border.color: Theme.outlineSoft
                    Text { anchors.centerIn: parent; text: "Read window"; color: Theme.textPrimary; font.pixelSize: root.theme.typeCaption }
                    TapHandler { id: readClick; onTapped: root.readWindow() }
                }
            }

            Text {
                width: parent.width
                text: root.contextTitle === "" ? "Opens over the focused app. The app keeps its focus target from when the panel opened." : root.contextTitle
                color: Theme.textTertiary
                font.pixelSize: root.theme.typeCaption
                elide: Text.ElideRight
            }

            Rectangle {
                width: parent.width
                height: visible ? root.theme.px(150) : 0
                visible: root.showPreview && root.contextPreview !== ""
                color: Theme.surfaceHigh
                radius: root.theme.radiusM
                border.width: 1; border.color: Theme.outlineSoft
                Flickable {
                    anchors.fill: parent; anchors.margins: root.theme.px(8)
                    clip: true
                    contentWidth: width
                    contentHeight: previewText.height
                    Text {
                        id: previewText
                        width: parent.width
                        text: root.contextPreview
                        color: Theme.textSecondary
                        font.family: Theme.fontMono
                        font.pixelSize: root.theme.typeCaption
                        wrapMode: Text.WrapAnywhere
                    }
                }
                Text {
                    anchors { right: parent.right; top: parent.top; margins: root.theme.px(6) }
                    text: "Send to OpenRouter only when you press Send"
                    color: Theme.textTertiary
                    font.pixelSize: root.theme.typeCaption
                    visible: false
                }
            }

            Flow {
                width: parent.width
                spacing: root.theme.px(6)
                Repeater {
                    model: [
                        { id: "explain", label: "Explain" },
                        { id: "summarise", label: "Summarise" },
                        { id: "draft", label: "Draft" },
                        { id: "fix", label: "Fix" },
                        { id: "ask", label: "Ask" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: root.theme.px(86); height: root.theme.px(34); radius: root.theme.radiusM
                        color: root.action === modelData.id ? "#27404a" : Theme.surface
                        border.width: 1; border.color: root.action === modelData.id ? "#7cc7b2" : Theme.outlineSoft
                        Text { anchors.centerIn: parent; text: modelData.label; color: Theme.textPrimary; font.pixelSize: root.theme.typeCaption }
                        TapHandler { onTapped: root.action = modelData.id }
                    }
                }
            }

            Rectangle {
                width: parent.width
                height: root.theme.px(44)
                radius: root.theme.radiusM
                color: Theme.surfaceHigh
                border.width: 1; border.color: promptInput.activeFocus ? Theme.accentText : Theme.outlineSoft
                TextInput {
                    id: promptInput
                    anchors { fill: parent; leftMargin: root.theme.px(10); rightMargin: sendBtn.width + root.theme.px(16) }
                    verticalAlignment: TextInput.AlignVCenter
                    color: Theme.textPrimary
                    font.pixelSize: root.theme.typeBody
                    clip: true
                    focus: true
                    selectByMouse: true
                    onTextEdited: root.promptText = text
                    onAccepted: root.sendAsk()
                    Text {
                        anchors.fill: parent; verticalAlignment: Text.AlignVCenter
                        visible: promptInput.text === ""
                        text: "Ask about the window or open file"
                        color: Theme.textTertiary
                        font: promptInput.font
                    }
                }
                Rectangle {
                    id: sendBtn
                    anchors { right: parent.right; rightMargin: root.theme.px(6); verticalCenter: parent.verticalCenter }
                    width: root.theme.px(70); height: root.theme.px(32); radius: root.theme.radiusM
                    color: root.asking ? "#2a343c" : "#27404a"
                    Text { anchors.centerIn: parent; text: root.asking ? "..." : "Send"; color: Theme.textPrimary; font.pixelSize: root.theme.typeCaption }
                    TapHandler { onTapped: root.sendAsk() }
                }
            }

            Flickable {
                id: chatFlick
                width: parent.width
                height: panel.height - y - root.theme.px(16)
                clip: true
                contentWidth: width
                contentHeight: chatText.height
                onContentHeightChanged: contentY = Math.max(0, contentHeight - height)
                Text {
                    id: chatText
                    width: chatFlick.width
                    text: root.chatLog === "" ? "Ask a question, or choose Explain, Summarise, Draft or Fix.\n\nRead window first if you want the panel to see the focused app. Nothing is read in the background." : root.chatLog
                    color: Theme.textSecondary
                    font.pixelSize: root.theme.typeBody
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                }
            }
        }
    }
}

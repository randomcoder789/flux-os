import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux panic screen. Super+Shift+X stops AI control, then opens this overlay
// on every screen. It takes all keyboard and pointer input and shows either a
// quiet fake essay page (with the real essay open in Flux Office behind it)
// or a blank screen. Input unlocks only when the secret word is typed
// (Settings -> Panic, default "letmeout").
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "decoy"; open: Popups.decoyOpen }
    visible: life.mapped
    Component.onCompleted: { keyCatcher.forceActiveFocus(); root.typed = "" }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: {} }

    property string typed: ""
    readonly property string mode: Popups.decoyMode !== "" ? Popups.decoyMode : FluxTheme.decoyMode
    readonly property string secret: FluxTheme.decoySecret

    function unlock() {
        Popups.decoyOpen = false
        root.typed = ""
        Quickshell.execDetached(["/usr/local/bin/flux-decoy", "off"])
    }

    Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.onPressed: (event) => {
            if (event.key === Qt.Key_Backspace) {
                root.typed = root.typed.slice(0, -1)
            } else if (event.text && event.text.length === 1) {
                root.typed += event.text.toLowerCase()
                if (root.typed.length > 64) root.typed = root.typed.slice(-64)
            }
            if (root.typed.endsWith(root.secret.toLowerCase())) root.unlock()
            event.accepted = true
        }
        MouseArea { anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.AllButtons }
    }

    Rectangle {
        anchors.fill: parent
        color: root.mode === "blank" ? "#000000" : "#f7f3ea"
        opacity: Math.min(1, life.content)
    }

    Item {
        anchors.fill: parent
        visible: root.mode !== "blank"
        opacity: Math.min(1, life.content)

        Rectangle {
            id: page
            anchors.centerIn: parent
            width: Math.min(parent.width - root.theme.px(60), root.theme.px(760))
            height: Math.min(parent.height - root.theme.px(80), root.theme.px(980))
            color: "#fffdf8"
            border.width: 1
            border.color: "#d9d2c3"

            Column {
                anchors.fill: parent
                anchors.margins: root.theme.px(34)
                spacing: root.theme.px(12)
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "The Quiet Economics of Attention"
                    color: "#231e18"
                    wrapMode: Text.Wrap
                    font.family: "DejaVu Serif"
                    font.pixelSize: root.theme.fs(22)
                    font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width
                    text: "Attention is the one resource a modern student never gets back. Every notification asks for a small loan of it, and the interest is paid in fragments of thought. This essay argues that the cost of a distraction is not the minute it takes, but the ten minutes needed to return to depth."
                    color: "#2d261e"
                    wrapMode: Text.Wrap
                    font.family: "DejaVu Serif"
                    font.pixelSize: root.theme.fs(13)
                    lineHeight: 1.25
                }
                Text {
                    width: parent.width
                    text: "Consider the lecture hall. A single open feed turns a room of listeners into a room of part-time readers. Studies of workplace switching find that a person who is interrupted needs several minutes to settle back into a difficult task. The same is true of reading: the page is still there, but the thread is gone."
                    color: "#2d261e"
                    wrapMode: Text.Wrap
                    font.family: "DejaVu Serif"
                    font.pixelSize: root.theme.fs(13)
                    lineHeight: 1.25
                }
                Text {
                    width: parent.width
                    text: "The remedy is not heroic willpower. It is design. Put the tools you need in front of you and the tools you do not need one door away. Let one mode of the day have one purpose. A timer helps because it turns an endless field of possibility into a small, finished room."
                    color: "#2d261e"
                    wrapMode: Text.Wrap
                    font.family: "DejaVu Serif"
                    font.pixelSize: root.theme.fs(13)
                    lineHeight: 1.25
                }
                Text {
                    width: parent.width
                    text: "The conclusion is modest. Protect a block of time, name what it is for, and let the rest of the world wait until the timer rings."
                    color: "#2d261e"
                    wrapMode: Text.Wrap
                    font.family: "DejaVu Serif"
                    font.pixelSize: root.theme.fs(13)
                    lineHeight: 1.25
                }
            }
        }
    }
}

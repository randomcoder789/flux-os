import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux command palette (SUPER+Space): one box for apps, files, settings,
// modes and AI actions. Built only while open and destroyed on close.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "command-palette"; open: Popups.commandPaletteOpen }
    visible: life.mapped
    Component.onCompleted: { Popups.commandPaletteOpen = true; runSearch() }
    function close() { Popups.commandPaletteOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    property string query: ""
    property var results: []
    property int selected: 0

    function search() {
        searchTimer.restart()
    }
    function runSearch() {
        if (searchProc.running) { searchProc.running = false }
        searchProc.command = ["/usr/local/bin/flux-palette-search", root.query]
        searchProc.running = true
    }
    function choose(i) {
        if (i < 0 || i >= root.results.length) return
        const item = root.results[i]
        if (item && item.run && item.run.length) Quickshell.execDetached(item.run)
        root.close()
    }
    // Tab runs the Flux AI action attached to the selected result.
    function chooseAi(i) {
        if (i < 0 || i >= root.results.length) return
        const item = root.results[i]
        if (item && item.ai && item.ai.run && item.ai.run.length) Quickshell.execDetached(item.ai.run)
        root.close()
    }
    function move(delta) {
        if (root.results.length === 0) return
        root.selected = (root.selected + delta + root.results.length) % root.results.length
        list.positionViewAtIndex(root.selected, ListView.Contain)
    }

    Timer { id: searchTimer; interval: 110; repeat: false; onTriggered: root.runSearch() }
    Process {
        id: searchProc
        command: []
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const out = []
                const lines = String(this.text).split("\n")
                for (let i = 0; i < lines.length; i++) {
                    const t = lines[i].trim()
                    if (t === "") continue
                    try { out.append(JSON.parse(t)) } catch (e) {}
                }
                root.results = out
                root.selected = 0
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.34 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        id: panel
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.topMargin: root.theme.px(84)
        width: Math.min(parent.width - root.theme.px(48), root.theme.px(680))
        height: Math.min(parent.height - root.theme.px(160), root.theme.px(520))
        radius: FluxTheme.radius + 4
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Column {
            anchors.fill: parent
            anchors.margins: root.theme.px(14)
            spacing: root.theme.px(10)

            Rectangle {
                width: parent.width
                height: root.theme.px(50)
                radius: FluxTheme.radius
                color: FluxTheme.surface
                border.width: 1
                border.color: queryInput.activeFocus ? FluxTheme.accentColor : FluxTheme.border
                TextInput {
                    id: queryInput
                    anchors { fill: parent; leftMargin: root.theme.px(14); rightMargin: root.theme.px(14) }
                    verticalAlignment: TextInput.AlignVCenter
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: root.theme.fs(17)
                    focus: true
                    selectByMouse: true
                    clip: true
                    onTextEdited: { root.query = text; root.search() }
                    Keys.onDownPressed: { root.move(1); event.accepted = true }
                    Keys.onUpPressed: { root.move(-1); event.accepted = true }
                    Keys.onReturnPressed: root.choose(root.selected)
                    Keys.onEnterPressed: root.choose(root.selected)
                    Keys.onTabPressed: { root.chooseAi(root.selected); event.accepted = true }
                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: queryInput.text === ""
                        text: "Search apps, files, settings, modes and AI actions"
                        color: FluxTheme.muted
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.fs(17)
                    }
                }
            }

            ListView {
                id: list
                width: parent.width
                height: parent.height - root.theme.px(86)
                clip: true
                spacing: 4
                model: root.results
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: list.width
                    height: root.theme.touchMode ? root.theme.px(58) : root.theme.px(48)
                    radius: FluxTheme.radius - 4
                    color: index === root.selected ? Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.22) : "transparent"
                    Text {
                        anchors { left: parent.left; leftMargin: root.theme.px(12); right: tag.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        text: modelData.title
                        color: FluxTheme.text
                        elide: Text.ElideRight
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.typeBody
                    }
                    Text {
                        id: tag
                        anchors { right: parent.right; rightMargin: root.theme.px(12); verticalCenter: parent.verticalCenter }
                        text: modelData.kind
                        color: FluxTheme.accent2Color
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.typeCaption
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: root.selected = index
                        onClicked: root.choose(index)
                    }
                }
            }
            Text {
                width: parent.width
                elide: Text.ElideRight
                text: "Enter opens  •  Tab = " + (root.results.length > 0 && root.results[root.selected] && root.results[root.selected].ai ? root.results[root.selected].ai.label : "Flux AI action")
                color: FluxTheme.muted
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: root.theme.typeCaption
            }
        }
    }
}

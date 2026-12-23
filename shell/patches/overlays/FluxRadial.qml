import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../"
import "../components"
import "../components/controls"

// Flux radial pie menu: three-finger tap on the Surface touchscreen, or
// `flux-radial open`. Matt picks the main action in Settings; every action
// stays one tap away on the ring.
PanelWindow {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "radial"; open: Popups.radialOpen }
    visible: life.mapped
    Component.onCompleted: Popups.radialOpen = true
    function close() { Popups.radialOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }

    readonly property var actions: [
        { id: "snap", label: "Snap", glyph: "<>" },
        { id: "copy", label: "Copy", glyph: "C" },
        { id: "paste", label: "Paste", glyph: "V" },
        { id: "screenshot", label: "Shot", glyph: "[]" },
        { id: "screenshot-ai", label: "AI Shot", glyph: "AI" },
        { id: "ai-wheel", label: "AI Wheel", glyph: "O" },
        { id: "quick-note", label: "Note", glyph: "N" },
        { id: "mode", label: "Modes", glyph: "M" }
    ]

    function run(id) {
        root.close()
        Quickshell.execDetached(["/usr/local/bin/flux-radial", "run", id])
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.40 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Item {
        id: pie
        anchors.centerIn: parent
        width: root.theme.px(430)
        height: root.theme.px(430)
        opacity: life.content * life.alpha

        Rectangle {
            anchors.centerIn: parent
            width: root.theme.px(132); height: width; radius: width / 2
            color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
            border.width: 2
            border.color: FluxTheme.accentColor
            Column {
                anchors.centerIn: parent
                spacing: 4
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "Flux"
                    color: FluxTheme.text
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: root.theme.fs(15)
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "tap a slice"
                    color: FluxTheme.subtext
                    font.family: "JetBrainsMono Nerd Font"
                    font.pixelSize: root.theme.typeCaption
                }
            }
        }
        Repeater {
            model: root.actions
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property real ang: (-90 + index * (360 / root.actions.length)) * Math.PI / 180
                readonly property bool chosen: modelData.id === FluxTheme.radialAction
                x: pie.width / 2 + Math.cos(ang) * root.theme.px(155) - width / 2
                y: pie.height / 2 + Math.sin(ang) * root.theme.px(155) - height / 2
                width: root.theme.touchMode ? root.theme.px(88) : root.theme.px(78)
                height: width
                radius: width / 2
                color: Qt.rgba(FluxTheme.surface.r, FluxTheme.surface.g, FluxTheme.surface.b, 0.96)
                border.width: chosen ? 2 : 1
                border.color: chosen ? FluxTheme.accent2Color : FluxTheme.border
                Column {
                    anchors.centerIn: parent
                    spacing: 2
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.glyph
                        color: FluxTheme.accentColor
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.fs(15)
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: modelData.label
                        color: FluxTheme.text
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: root.theme.typeCaption
                    }
                }
                TapHandler { onTapped: root.run(modelData.id) }
            }
        }
    }
}

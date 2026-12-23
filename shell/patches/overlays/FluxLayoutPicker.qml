import QtQuick
import Quickshell
import Quickshell.Wayland
import "../"
import "../components"

// Flux saved window layouts (two columns, three columns, big + small, full)
// plus a drag-to-edge snap preview. Layouts call `flux-snap apply`, which
// asks the niri compositor for the columns.
PanelWindow {
    id: root
    property var screen
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForScreen(root.screen) }
    color: "transparent"
    anchors { top: true; left: true; right: true; bottom: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: life.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    DialogLifecycle { id: life; name: "snap-layouts"; open: Popups.layoutsOpen }
    visible: life.mapped
    Component.onCompleted: Popups.layoutsOpen = true
    function close() { Popups.layoutsOpen = false }
    Shortcut { sequence: "Escape"; enabled: life.open; onActivated: root.close() }
    function apply(key) {
        Quickshell.execDetached(["/usr/local/bin/flux-snap", "apply", key])
        root.close()
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.32 * life.scrimK()
        MouseArea { anchors.fill: parent; onClicked: root.close() }
    }

    Rectangle {
        anchors.centerIn: parent
        width: 560
        height: layoutCol.implicitHeight + 40
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.background.r, FluxTheme.background.g, FluxTheme.background.b, FluxTheme.panelOpacity)
        border.width: 1
        border.color: FluxTheme.border
        opacity: life.content * life.alpha
        MouseArea { anchors.fill: parent }

        Column {
            id: layoutCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 20 }
            spacing: 12
            Text {
                text: "Window layouts"
                color: FluxTheme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 16
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "Arrange the windows on this screen. Drag a window to a screen edge to see the snap preview."
                color: FluxTheme.subtext
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 12
            }
            Grid {
                columns: 2
                spacing: 10
                Repeater {
                    model: [
                        { key: "columns2", label: "Two columns", hint: "Two windows side by side", split: [0.5, 0.5] },
                        { key: "columns3", label: "Three columns", hint: "Three windows in a row", split: [0.333, 0.333, 0.334] },
                        { key: "bigsmall", label: "Big + small", hint: "One wide window and one narrow", split: [0.66, 0.34] },
                        { key: "fullscreen", label: "Full screen", hint: "One window fills the screen", split: [1.0] }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        width: 250; height: 96; radius: 16
                        color: layHov.hovered ? FluxTheme.surfaceHigh : FluxTheme.surface
                        border.width: 1
                        border.color: layHov.hovered ? FluxTheme.accentColor : FluxTheme.border
                        Row {
                            x: 14; y: 14; spacing: 4
                            height: 34
                            Repeater {
                                model: modelData.split
                                delegate: Rectangle {
                                    required property real modelData
                                    width: Math.round(110 * modelData) - 4
                                    height: 34
                                    radius: 6
                                    color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.35)
                                    border.width: 1
                                    border.color: FluxTheme.accentColor
                                }
                            }
                        }
                        Column {
                            x: 14; y: 56
                            spacing: 2
                            Text { text: modelData.label; color: FluxTheme.text; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 13; font.weight: Font.DemiBold }
                            Text { text: modelData.hint; color: FluxTheme.muted; font.family: "JetBrainsMono Nerd Font"; font.pixelSize: 10 }
                        }
                        HoverHandler { id: layHov; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: root.apply(modelData.key) }
                    }
                }
            }
        }
    }
}

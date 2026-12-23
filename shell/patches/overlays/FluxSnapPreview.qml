import QtQuick
import Quickshell
import Quickshell.Wayland

// Translucent snap zone preview shown while a window is dragged to a screen
// edge (driven by `flux-snap preview left|right|top|max|off`). Takes no input
// and no keyboard focus; sits under the top bar and taskbar overlays.
PanelWindow {
    id: root
    property var screen
    anchors { top: true; left: true; right: true; bottom: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    WlrLayershell.namespace: "flux-snap-preview"
    visible: root.zone !== "" && root.zone !== "off"

    readonly property string zone: String(Popups.snapPreviewZone || "")
    readonly property var rect: {
        switch (root.zone) {
            case "left": return { x: 8, y: 52, w: Math.round(width / 2) - 12, h: height - 136 }
            case "right": return { x: Math.round(width / 2) + 4, y: 52, w: Math.round(width / 2) - 12, h: height - 136 }
            case "top": return { x: 8, y: 52, w: width - 16, h: Math.round((height - 136) / 2) }
            case "bottom": return { x: 8, y: 52 + Math.round((height - 136) / 2) + 4, w: width - 16, h: Math.round((height - 136) / 2) - 4 }
            case "max": return { x: 8, y: 52, w: width - 16, h: height - 136 }
            default: return { x: 0, y: 0, w: 0, h: 0 }
        }
    }

    Rectangle {
        x: root.rect.x
        y: root.rect.y
        width: root.rect.w
        height: root.rect.h
        radius: FluxTheme.radius
        color: Qt.rgba(FluxTheme.accentColor.r, FluxTheme.accentColor.g, FluxTheme.accentColor.b, 0.14)
        border.width: 3
        border.color: FluxTheme.accentColor
        Behavior on x { NumberAnimation { duration: 120 } }
        Behavior on y { NumberAnimation { duration: 120 } }
        Behavior on width { NumberAnimation { duration: 120 } }
        Behavior on height { NumberAnimation { duration: 120 } }
        Text {
            anchors.centerIn: parent
            text: "Release to snap: " + root.zone
            color: FluxTheme.text
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 16
            font.weight: Font.DemiBold
        }
    }
}

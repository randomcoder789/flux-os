import QtQuick
import Quickshell
import "../../components"
import "../../windows"
import "../../"

// Flux right bar cluster. Bar items and their order come from the shared
// theme file (Flux Settings -> Appearance -> Bar layout).
Item {
    id: root
    readonly property ThemeSet theme: ThemeSet { scale: Theme.factorForSize(Screen.width, Screen.height) }
    property string screenName: ""
    implicitWidth: contentRow.implicitWidth
    implicitHeight: contentRow.implicitHeight

    Row {
        id: contentRow
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: theme.spaceS

        PluginWidgets{}
        Updates { screenName: root.screenName }
        KeyboardLayout{}

        Repeater {
            model: FluxTheme.barItems
            delegate: Loader {
                required property string modelData
                sourceComponent: {
                    switch (modelData) {
                        case "ai": return aiComp
                        case "security": return securityComp
                        case "clock": return clockComp
                        case "battery": return batteryComp
                        case "network": return networkComp
                        case "ram": return ramComp
                        default: return null
                    }
                }
            }
        }
        Audio { showPercentage: SettingsService.showVolumePercent }
        Notifications{}
    }

    Component { id: aiComp; FluxAiButton {} }
    Component { id: securityComp; FluxSecurityDot {} }
    Component { id: clockComp; Clock { screenName: root.screenName } }
    Component { id: batteryComp; Battery { showPercentage: SettingsService.showBatteryPercent } }
    Component { id: networkComp; Network {} }
    Component { id: ramComp; FluxRamPill {} }
}

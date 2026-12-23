import QtQuick
import Quickshell
import "../../components"
import "../../windows"
import "../../"

// Flux right bar cluster. Bar items and their order come from the shared
// theme file (Flux Settings -> Appearance -> Bar layout). Battery, network,
// sound and notifications live in the bottom taskbar tray; the timer pill
// sits next to the clock.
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

        FluxRecPill {}
        Repeater {
            model: FluxTheme.barItems
            delegate: Loader {
                required property string modelData
                sourceComponent: {
                    switch (modelData) {
                        case "ai": return aiComp
                        case "security": return securityComp
                        case "clock": return clockComp
                        case "timer": return timerComp
                        case "battery": return batteryComp
                        case "network": return networkComp
                        case "ram": return ramComp
                        case "rec": return recComp
                        default: return null
                    }
                }
            }
        }
    }

    Component { id: aiComp; FluxAiButton {} }
    Component { id: securityComp; FluxSecurityDot {} }
    Component { id: clockComp; FluxClock { screenName: root.screenName } }
    Component { id: timerComp; FluxTimerPill {} }
    Component { id: batteryComp; Battery { showPercentage: SettingsService.showBatteryPercent } }
    Component { id: networkComp; Network {} }
    Component { id: ramComp; FluxRamPill {} }
    Component { id: recComp; FluxRecPill {} }
}
